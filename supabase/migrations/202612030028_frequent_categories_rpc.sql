-- Smart Frequent Categories RPC for QuickEntrySheet auto-selection and top-7
-- frequent category ranking (supports both EXPENSE and INCOME).

CREATE OR REPLACE FUNCTION public.get_frequent_categories(
  p_family_id uuid,
  p_tx_kind public.tx_kind DEFAULT 'EXPENSE'::public.tx_kind,
  p_limit int DEFAULT 12
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_member    public.family_members;
  v_acc_type  public.account_type;
  v_eff_limit int;
  v_result    jsonb := '[]'::jsonb;
BEGIN
  SELECT *
  INTO v_member
  FROM public.family_members AS fm
  WHERE fm.family_id = p_family_id
    AND fm.user_id = auth.uid()
    AND fm.is_active = true
  LIMIT 1;

  IF v_member.id IS NULL THEN
    RAISE EXCEPTION 'FORBIDDEN_NOT_MEMBER: Caller is not an active member of this family';
  END IF;

  IF p_tx_kind = 'INCOME' THEN
    v_acc_type := 'INCOME'::public.account_type;
  ELSE
    v_acc_type := 'EXPENSE'::public.account_type;
  END IF;

  v_eff_limit := GREATEST(1, LEAST(COALESCE(p_limit, 12), 50));

  WITH ranked AS (
    SELECT
      a.id AS account_id,
      COUNT(*)::int AS usage_count,
      MAX(je.entry_date) AS last_used_date,
      MAX(je.created_at) AS last_used_at
    FROM public.journal_lines AS jl
    JOIN public.journal_entries AS je ON je.id = jl.journal_entry_id
    JOIN public.accounts AS a ON a.id = jl.account_id
    WHERE je.family_id = p_family_id
      AND je.status = 'POSTED'
      AND je.tx_kind = p_tx_kind
      AND a.account_type = v_acc_type
      AND a.is_archived = false
      AND a.is_system = false
      AND (
        (v_acc_type = 'EXPENSE' AND jl.debit_paisa > 0)
        OR (v_acc_type = 'INCOME' AND jl.credit_paisa > 0)
      )
    GROUP BY a.id
    ORDER BY
      COUNT(*) DESC,
      MAX(je.entry_date) DESC,
      MAX(je.created_at) DESC
    LIMIT v_eff_limit
  )
  SELECT COALESCE(
    jsonb_agg(
      jsonb_build_object(
        'account_id', r.account_id,
        'usage_count', r.usage_count
      )
      ORDER BY r.usage_count DESC, r.last_used_date DESC, r.last_used_at DESC
    ),
    '[]'::jsonb
  )
  INTO v_result
  FROM ranked AS r;

  RETURN v_result;
END;
$$;

GRANT EXECUTE ON FUNCTION public.get_frequent_categories(uuid, public.tx_kind, int) TO authenticated;
