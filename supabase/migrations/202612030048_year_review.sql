-- Year in review (PLAN #18): one call returns the whole year's summary for
-- the "বছরের সারাংশ" screen. Posted entries only; transfers and loan
-- movements do not count (only INCOME / EXPENSE accounts are summed).

CREATE OR REPLACE FUNCTION public.get_year_review(p_family_id uuid, p_year int)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_caller public.family_members;
  v_from   date;
  v_to     date;
  v_result jsonb;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;
  v_caller := public.current_active_member(p_family_id);
  IF v_caller.id IS NULL THEN
    RAISE EXCEPTION 'FORBIDDEN_NOT_MEMBER: User is not an active member of this family';
  END IF;
  IF p_year IS NULL OR p_year < 2000 OR p_year > 2100 THEN
    RAISE EXCEPTION 'INVALID_YEAR: year must be between 2000 and 2100';
  END IF;
  v_from := make_date(p_year - 1, 1, 1);
  v_to   := make_date(p_year + 1, 1, 1);

  WITH lines AS (
    SELECT je.id AS entry_id,
           je.entry_date,
           extract(year FROM je.entry_date)::int AS yr,
           extract(month FROM je.entry_date)::int AS mo,
           je.description,
           je.attributed_member_id,
           a.id AS account_id,
           a.name AS account_name,
           a.account_type,
           CASE WHEN a.account_type = 'EXPENSE'
                THEN jl.debit_paisa - jl.credit_paisa
                ELSE jl.credit_paisa - jl.debit_paisa END AS amt
    FROM public.journal_lines jl
    JOIN public.journal_entries je ON je.id = jl.journal_entry_id
    JOIN public.accounts a ON a.id = jl.account_id
    WHERE je.family_id = p_family_id
      AND je.status = 'POSTED'
      AND je.entry_date >= v_from AND je.entry_date < v_to
      AND a.account_type IN ('INCOME', 'EXPENSE')
  ),
  cur AS (SELECT * FROM lines WHERE yr = p_year),
  months AS (
    SELECT m AS mo,
           COALESCE(SUM(c.amt) FILTER (WHERE c.account_type = 'INCOME'), 0)::bigint AS income,
           COALESCE(SUM(c.amt) FILTER (WHERE c.account_type = 'EXPENSE'), 0)::bigint AS expense
    FROM generate_series(1, 12) AS m
    LEFT JOIN cur c ON c.mo = m
    GROUP BY m
  ),
  cats AS (
    SELECT account_name, SUM(amt)::bigint AS spent
    FROM cur WHERE account_type = 'EXPENSE'
    GROUP BY account_id, account_name
    HAVING SUM(amt) > 0
    ORDER BY SUM(amt) DESC
    LIMIT 5
  ),
  biggest AS (
    SELECT entry_id, entry_date, description, account_name, SUM(amt)::bigint AS amt
    FROM cur WHERE account_type = 'EXPENSE'
    GROUP BY entry_id, entry_date, description, account_name
    ORDER BY SUM(amt) DESC
    LIMIT 1
  ),
  busiest AS (
    SELECT fm.display_name, COUNT(DISTINCT c.entry_id) AS entries, SUM(c.amt)::bigint AS spent
    FROM cur c JOIN public.family_members fm ON fm.id = c.attributed_member_id
    WHERE c.account_type = 'EXPENSE'
    GROUP BY fm.id, fm.display_name
    ORDER BY COUNT(DISTINCT c.entry_id) DESC, SUM(c.amt) DESC
    LIMIT 1
  )
  SELECT jsonb_build_object(
    'year', p_year,
    'income_paisa',  COALESCE((SELECT SUM(amt) FROM cur WHERE account_type = 'INCOME'), 0),
    'expense_paisa', COALESCE((SELECT SUM(amt) FROM cur WHERE account_type = 'EXPENSE'), 0),
    'prev_income_paisa',  COALESCE((SELECT SUM(amt) FROM lines WHERE yr = p_year - 1 AND account_type = 'INCOME'), 0),
    'prev_expense_paisa', COALESCE((SELECT SUM(amt) FROM lines WHERE yr = p_year - 1 AND account_type = 'EXPENSE'), 0),
    'entry_count', (SELECT COUNT(DISTINCT entry_id) FROM cur),
    'months', (SELECT jsonb_agg(jsonb_build_object('month', mo, 'income_paisa', income, 'expense_paisa', expense) ORDER BY mo) FROM months),
    'top_categories', COALESCE((SELECT jsonb_agg(jsonb_build_object('name', account_name, 'spent_paisa', spent) ORDER BY spent DESC) FROM cats), '[]'::jsonb),
    'biggest_expense', (SELECT jsonb_build_object('date', entry_date, 'description', description, 'category', account_name, 'amount_paisa', amt) FROM biggest),
    'busiest_member', (SELECT jsonb_build_object('name', display_name, 'entries', entries, 'spent_paisa', spent) FROM busiest)
  ) INTO v_result;
  RETURN v_result;
END;
$$;

REVOKE ALL ON FUNCTION public.get_year_review(uuid, int) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_year_review(uuid, int) TO authenticated;
