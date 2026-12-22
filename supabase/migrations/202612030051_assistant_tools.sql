-- AI assistant v2 (PLAN #20-#22): read-only ledger tools, health log, ratings.
-- Both tools check family membership and never write.

CREATE OR REPLACE FUNCTION public.assistant_search_entries(
  p_family_id uuid,
  p_from date DEFAULT NULL,
  p_to date DEFAULT NULL,
  p_text text DEFAULT NULL,
  p_account_ids uuid[] DEFAULT NULL,
  p_member_id uuid DEFAULT NULL,
  p_tx_kind text DEFAULT NULL,
  p_min_paisa bigint DEFAULT NULL,
  p_max_paisa bigint DEFAULT NULL,
  p_sort text DEFAULT 'DATE',
  p_limit int DEFAULT 20
) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_caller public.family_members;
  v_like   text;
  v_result jsonb;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;
  v_caller := public.current_active_member(p_family_id);
  IF v_caller.id IS NULL THEN
    RAISE EXCEPTION 'FORBIDDEN_NOT_MEMBER: User is not an active member of this family';
  END IF;
  IF NULLIF(btrim(COALESCE(p_text, '')), '') IS NOT NULL THEN
    v_like := '%' || replace(replace(replace(btrim(p_text), '\', '\\'), '%', '\%'), '_', '\_') || '%';
  END IF;

  WITH e AS (
    SELECT je.id, je.entry_date, je.created_at, je.tx_kind::text AS kind,
           je.transfer_subtype::text AS subtype, je.description,
           je.project_id, fm.display_name AS member, je.attributed_member_id,
           l.n_lines, l.from_id, l.to_id, l.from_name, l.to_name,
           CASE je.tx_kind::text
             WHEN 'EXPENSE' THEN l.expense
             WHEN 'INCOME' THEN l.income
             ELSE l.total END AS amount,
           l.expense, l.income
    FROM public.journal_entries je
    LEFT JOIN public.family_members fm ON fm.id = je.attributed_member_id
    CROSS JOIN LATERAL (
      SELECT count(*) AS n_lines,
             COALESCE(sum(jl.debit_paisa), 0)::bigint AS total,
             COALESCE(sum(jl.debit_paisa - jl.credit_paisa) FILTER (WHERE a.account_type = 'EXPENSE'), 0)::bigint AS expense,
             COALESCE(sum(jl.credit_paisa - jl.debit_paisa) FILTER (WHERE a.account_type = 'INCOME'), 0)::bigint AS income,
             (array_agg(a.id ORDER BY jl.credit_paisa DESC) FILTER (WHERE jl.credit_paisa > 0))[1] AS from_id,
             (array_agg(a.id ORDER BY jl.debit_paisa DESC) FILTER (WHERE jl.debit_paisa > 0))[1] AS to_id,
             string_agg(a.name, ' + ' ORDER BY jl.credit_paisa DESC) FILTER (WHERE jl.credit_paisa > 0) AS from_name,
             string_agg(a.name, ' + ' ORDER BY jl.debit_paisa DESC) FILTER (WHERE jl.debit_paisa > 0) AS to_name,
             array_agg(a.id) AS account_ids
      FROM public.journal_lines jl
      JOIN public.accounts a ON a.id = jl.account_id
      WHERE jl.journal_entry_id = je.id
    ) l
    WHERE je.family_id = p_family_id
      AND je.status = 'POSTED'
      AND (p_from IS NULL OR je.entry_date >= p_from)
      AND (p_to IS NULL OR je.entry_date <= p_to)
      AND (p_member_id IS NULL OR je.attributed_member_id = p_member_id)
      AND (p_tx_kind IS NULL OR je.tx_kind::text = p_tx_kind)
      AND (p_account_ids IS NULL OR l.account_ids && p_account_ids)
      AND (v_like IS NULL OR je.description ILIKE v_like OR l.from_name ILIKE v_like OR l.to_name ILIKE v_like)
  ),
  f AS (
    SELECT * FROM e
    WHERE (p_min_paisa IS NULL OR amount >= p_min_paisa)
      AND (p_max_paisa IS NULL OR amount <= p_max_paisa)
  ),
  top AS (
    SELECT f.*, row_number() OVER (
      ORDER BY CASE WHEN p_sort = 'AMOUNT' THEN amount END DESC NULLS LAST,
               entry_date DESC, created_at DESC, id) AS rn
    FROM f
  )
  SELECT jsonb_build_object(
    'count', (SELECT count(*) FROM f),
    'expense_paisa', (SELECT COALESCE(sum(expense), 0) FROM f),
    'income_paisa', (SELECT COALESCE(sum(income), 0) FROM f),
    'entries', COALESCE((
      SELECT jsonb_agg(jsonb_build_object(
        'id', id, 'date', entry_date, 'kind', kind, 'amount_paisa', amount,
        'from_id', from_id, 'to_id', to_id, 'from', from_name, 'to', to_name,
        'member', member, 'member_id', attributed_member_id, 'note', description,
        'simple', (n_lines = 2 AND kind IN ('EXPENSE', 'INCOME', 'TRANSFER')
                   AND subtype IS DISTINCT FROM 'PERSONAL_DUE' AND project_id IS NULL)
      ) ORDER BY rn)
      FROM top WHERE rn <= LEAST(GREATEST(COALESCE(p_limit, 20), 1), 50)
    ), '[]'::jsonb)
  ) INTO v_result;
  RETURN v_result;
END;
$$;

CREATE OR REPLACE FUNCTION public.assistant_totals(
  p_family_id uuid,
  p_from date,
  p_to date,
  p_group text DEFAULT 'CATEGORY',
  p_member_id uuid DEFAULT NULL,
  p_account_ids uuid[] DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_caller public.family_members;
  v_result jsonb;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;
  v_caller := public.current_active_member(p_family_id);
  IF v_caller.id IS NULL THEN
    RAISE EXCEPTION 'FORBIDDEN_NOT_MEMBER: User is not an active member of this family';
  END IF;
  IF p_from IS NULL OR p_to IS NULL OR p_from > p_to THEN
    RAISE EXCEPTION 'INVALID_RANGE: from must be on or before to';
  END IF;
  IF p_group IS NULL OR p_group NOT IN ('CATEGORY', 'MEMBER', 'MONTH') THEN
    RAISE EXCEPTION 'INVALID_GROUP: use CATEGORY, MEMBER or MONTH';
  END IF;

  WITH l AS (
    SELECT je.id AS entry_id,
           CASE p_group
             WHEN 'CATEGORY' THEN a.name
             WHEN 'MEMBER' THEN COALESCE(fm.display_name, '')
             ELSE to_char(je.entry_date, 'YYYY-MM') END AS label,
           CASE WHEN a.account_type = 'EXPENSE' THEN jl.debit_paisa - jl.credit_paisa ELSE 0 END AS expense,
           CASE WHEN a.account_type = 'INCOME' THEN jl.credit_paisa - jl.debit_paisa ELSE 0 END AS income
    FROM public.journal_lines jl
    JOIN public.journal_entries je ON je.id = jl.journal_entry_id
    JOIN public.accounts a ON a.id = jl.account_id
    LEFT JOIN public.family_members fm ON fm.id = je.attributed_member_id
    WHERE je.family_id = p_family_id AND je.status = 'POSTED'
      AND je.entry_date BETWEEN p_from AND p_to
      AND a.account_type IN ('INCOME', 'EXPENSE')
      AND (p_member_id IS NULL OR je.attributed_member_id = p_member_id)
      AND (p_account_ids IS NULL OR a.id = ANY (p_account_ids))
  ),
  g AS (
    SELECT label, sum(expense)::bigint AS expense, sum(income)::bigint AS income,
           count(DISTINCT entry_id) AS entries
    FROM l GROUP BY label
  )
  SELECT jsonb_build_object(
    'expense_paisa', (SELECT COALESCE(sum(expense), 0) FROM l),
    'income_paisa', (SELECT COALESCE(sum(income), 0) FROM l),
    'entry_count', (SELECT count(DISTINCT entry_id) FROM l),
    'groups', COALESCE((
      SELECT jsonb_agg(jsonb_build_object('label', label, 'expense_paisa', expense,
                                          'income_paisa', income, 'entries', entries)
             ORDER BY CASE WHEN p_group = 'MONTH' THEN label END, expense DESC, income DESC)
      FROM g), '[]'::jsonb)
  ) INTO v_result;
  RETURN v_result;
END;
$$;

REVOKE ALL ON FUNCTION public.assistant_search_entries(uuid, date, date, text, uuid[], uuid, text, bigint, bigint, text, int) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.assistant_totals(uuid, date, date, text, uuid, uuid[]) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.assistant_search_entries(uuid, date, date, text, uuid[], uuid, text, bigint, bigint, text, int) TO authenticated;
GRANT EXECUTE ON FUNCTION public.assistant_totals(uuid, date, date, text, uuid, uuid[]) TO authenticated;

-- Health log: timings and errors only. Questions and answers are never stored.
CREATE TABLE IF NOT EXISTS public.ai_assistant_events (
  id uuid PRIMARY KEY,
  family_id uuid REFERENCES public.families (id) ON DELETE CASCADE,
  user_id uuid REFERENCES auth.users (id) ON DELETE CASCADE,
  created_at timestamptz NOT NULL DEFAULT now(),
  input_kind text NOT NULL DEFAULT 'TEXT',
  ok boolean NOT NULL,
  model text,
  first_token_ms int,
  total_ms int,
  tools text[] NOT NULL DEFAULT '{}',
  attempts jsonb NOT NULL DEFAULT '[]'::jsonb,
  error_code text,
  rating smallint CHECK (rating IN (-1, 1))
);
CREATE INDEX IF NOT EXISTS ai_assistant_events_created_idx ON public.ai_assistant_events (created_at DESC);
ALTER TABLE public.ai_assistant_events ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.ai_assistant_events FROM anon, authenticated;

CREATE OR REPLACE FUNCTION public.rate_ai_answer(p_request_id uuid, p_rating int)
RETURNS void
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = public, extensions
AS $$
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;
  UPDATE public.ai_assistant_events
  SET rating = CASE WHEN p_rating IN (-1, 1) THEN p_rating::smallint END
  WHERE id = p_request_id AND user_id = auth.uid();
END;
$$;
REVOKE ALL ON FUNCTION public.rate_ai_answer(uuid, int) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.rate_ai_answer(uuid, int) TO authenticated;

SELECT cron.schedule('ai-assistant-events-cleanup', '20 21 * * *',
  $cron$DELETE FROM public.ai_assistant_events WHERE created_at < now() - interval '90 days'$cron$);
