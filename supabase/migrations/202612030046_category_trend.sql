-- 12-month trend for one expense category (PLAN #15): spent and budget per
-- month for the months ending with p_end_month (YYYY-MM).
CREATE OR REPLACE FUNCTION public.get_category_trend(
  p_family_id uuid,
  p_account_id uuid,
  p_end_month text,
  p_months int DEFAULT 12
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_end date;
  v_n int := GREATEST(1, LEAST(COALESCE(p_months, 12), 36));
  v_result jsonb;
BEGIN
  IF auth.uid() IS NULL OR public.current_active_member(p_family_id) IS NULL THEN
    RAISE EXCEPTION 'FORBIDDEN_NOT_MEMBER: User is not an active member of this family';
  END IF;
  IF p_end_month IS NULL OR p_end_month !~ '^\d{4}-(0[1-9]|1[0-2])$' THEN
    RAISE EXCEPTION 'INVALID_YEAR_MONTH: year_month must match YYYY-MM';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.accounts a
    WHERE a.id = p_account_id AND a.family_id = p_family_id AND a.account_type = 'EXPENSE'
  ) THEN
    RAISE EXCEPTION 'ACCOUNT_NOT_IN_FAMILY: Category not found';
  END IF;

  v_end := to_date(p_end_month || '-01', 'YYYY-MM-DD');

  WITH months AS (
    SELECT gs::date AS m
    FROM generate_series(v_end - (v_n - 1) * interval '1 month', v_end, interval '1 month') AS gs
  ),
  spend AS (
    SELECT date_trunc('month', je.entry_date)::date AS m,
           SUM(jl.debit_paisa - jl.credit_paisa)::bigint AS spent
    FROM public.journal_lines jl
    JOIN public.journal_entries je ON je.id = jl.journal_entry_id
    WHERE jl.account_id = p_account_id
      AND je.family_id = p_family_id
      AND je.status = 'POSTED'
      AND je.entry_date >= v_end - (v_n - 1) * interval '1 month'
      AND je.entry_date < v_end + interval '1 month'
    GROUP BY 1
  )
  SELECT COALESCE(jsonb_agg(jsonb_build_object(
           'year_month', to_char(months.m, 'YYYY-MM'),
           'spent_paisa', COALESCE(spend.spent, 0),
           'budget_paisa', COALESCE(mb.budget_paisa, 0)
         ) ORDER BY months.m), '[]'::jsonb)
  INTO v_result
  FROM months
  LEFT JOIN spend ON spend.m = months.m
  LEFT JOIN public.monthly_budgets mb
    ON mb.family_id = p_family_id AND mb.account_id = p_account_id
   AND mb.year_month = to_char(months.m, 'YYYY-MM');

  RETURN v_result;
END;
$$;

REVOKE ALL ON FUNCTION public.get_category_trend(uuid, uuid, text, int) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_category_trend(uuid, uuid, text, int) TO authenticated;
