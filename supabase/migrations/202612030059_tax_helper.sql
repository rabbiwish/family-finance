-- PLAN #39: income-tax helper.
--  * app_tax_rules: rates per assessment year, changeable without an app update
--  * tax_worksheets: what a member typed for one income year (July-June)
--  * get_tax_inputs / save_tax_worksheet: the head for anyone, others for
--    themselves
-- Rates: NBR Income Tax Paripatra 2026-2027 (2 September 2026), parts 1.1-1.3,
-- and Income Tax Nirdeshika 2026-2027, pages 34, 56-61, 68-70 and 85-87.

CREATE TABLE IF NOT EXISTS public.app_tax_rules (
  income_year integer PRIMARY KEY, -- the year whose July it starts in
  rules       jsonb NOT NULL,
  updated_at  timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE public.app_tax_rules ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.app_tax_rules FROM PUBLIC, anon, authenticated;

INSERT INTO public.app_tax_rules (income_year, rules)
SELECT y, jsonb_build_object(
  'limits', jsonb_build_object('GENERAL', l, 'WOMAN_OR_65', l + 50000, 'DISABLED_OR_THIRD_GENDER', l + 125000, 'WAR_WOUNDED', l + 150000),
  'disabled_child_extra', 50000,
  'slabs', '[[300000,10],[400000,15],[500000,20],[2000000,25]]'::jsonb
    || CASE WHEN y >= 2027 THEN jsonb_build_array(jsonb_build_array(top, 30), '[null,35]'::jsonb) ELSE '[[null,30]]'::jsonb END,
  'min_tax', 5000, 'min_tax_new', 1000,
  'salary_exempt_cap', 500000,
  'rebate_income_pct', 3, 'rebate_investment_pct', 10, 'rebate_cap', 750000,
  'dps_cap', 120000, 'securities_cap', 500000,
  'agriculture_exempt', 500000,
  'rent_home_pct', 25, 'rent_shop_pct', 30,
  'it_exempt', y <= 2026
)
FROM (VALUES (2025, 400000, NULL::int), (2026, 400000, NULL), (2027, 450000, 26350000), (2028, 450000, 26350000), (2029, 500000, 26300000)) AS v(y, l, top)
ON CONFLICT (income_year) DO NOTHING;

CREATE TABLE IF NOT EXISTS public.tax_worksheets (
  family_id   uuid NOT NULL REFERENCES public.families(id) ON DELETE CASCADE,
  member_id   uuid NOT NULL REFERENCES public.family_members(id) ON DELETE CASCADE,
  income_year integer NOT NULL CHECK (income_year BETWEEN 2020 AND 2100),
  data        jsonb NOT NULL CHECK (jsonb_typeof(data) = 'object' AND octet_length(data::text) < 20000),
  updated_at  timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (member_id, income_year)
);
CREATE INDEX IF NOT EXISTS tax_worksheets_family_idx ON public.tax_worksheets (family_id);
ALTER TABLE public.tax_worksheets ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.tax_worksheets FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public._assert_tax_access(p_family_id uuid, p_member_id uuid)
RETURNS void
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public'
AS $$
DECLARE
  v_caller public.family_members;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;
  v_caller := public.current_active_member(p_family_id);
  IF v_caller.id IS NULL OR (v_caller.role <> 'HEAD' AND v_caller.id IS DISTINCT FROM p_member_id)
     OR NOT EXISTS (SELECT 1 FROM public.family_members WHERE id = p_member_id AND family_id = p_family_id) THEN
    RAISE EXCEPTION 'FORBIDDEN_TAX: You can only see your own tax page';
  END IF;
END;
$$;

CREATE OR REPLACE FUNCTION public.get_tax_inputs(p_family_id uuid, p_member_id uuid, p_income_year integer)
RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public'
AS $$
DECLARE
  v_from date := make_date(p_income_year, 7, 1);
  v_to date := make_date(p_income_year + 1, 6, 30);
BEGIN
  PERFORM public._assert_tax_access(p_family_id, p_member_id);
  RETURN jsonb_build_object(
    'income', COALESCE((
      SELECT jsonb_agg(jsonb_build_object('account_id', id, 'name', name, 'group', category_group, 'paisa', paisa) ORDER BY paisa DESC)
      FROM (
        SELECT a.id, a.name, a.category_group, sum(jl.credit_paisa - jl.debit_paisa) AS paisa
        FROM public.journal_entries AS je
        JOIN public.journal_lines AS jl ON jl.journal_entry_id = je.id
        JOIN public.accounts AS a ON a.id = jl.account_id AND a.account_type = 'INCOME'
        WHERE je.family_id = p_family_id AND je.attributed_member_id = p_member_id
          AND je.status = 'POSTED' AND je.tx_kind = 'INCOME' AND je.transfer_subtype IS NULL
          AND je.entry_date BETWEEN v_from AND v_to
        GROUP BY a.id HAVING sum(jl.credit_paisa - jl.debit_paisa) > 0
      ) AS i
    ), '[]'::jsonb),
    -- A joint investment counts for the member who added it.
    'dps_paisa', COALESCE((
      SELECT sum(p.principal_paisa) FROM public.investment_payments AS p
      JOIN public.investments AS i ON i.id = p.investment_id AND i.kind = 'DPS'
      JOIN public.accounts AS a ON a.id = i.account_id
      WHERE p.family_id = p_family_id AND p.kind = 'INSTALLMENT' AND p.entry_date BETWEEN v_from AND v_to
        AND COALESCE(a.owner_member_id, i.created_by_member_id) = p_member_id
    ), 0),
    'securities_paisa', COALESCE((
      SELECT sum(i.principal_paisa) FROM public.investments AS i
      JOIN public.accounts AS a ON a.id = i.account_id
      WHERE i.family_id = p_family_id AND i.kind = 'SANCHAYAPATRA' AND i.start_date BETWEEN v_from AND v_to
        AND COALESCE(a.owner_member_id, i.created_by_member_id) = p_member_id
    ), 0),
    'tds_paisa', COALESCE((
      SELECT sum(p.tds_paisa) FROM public.investment_payments AS p
      JOIN public.investments AS i ON i.id = p.investment_id
      JOIN public.accounts AS a ON a.id = i.account_id
      WHERE p.family_id = p_family_id AND p.entry_date BETWEEN v_from AND v_to
        AND COALESCE(a.owner_member_id, i.created_by_member_id) = p_member_id
    ), 0),
    'worksheet', (SELECT data FROM public.tax_worksheets WHERE member_id = p_member_id AND income_year = p_income_year),
    'rules', (SELECT rules FROM public.app_tax_rules WHERE income_year = p_income_year)
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.save_tax_worksheet(p_family_id uuid, p_member_id uuid, p_income_year integer, p_data jsonb)
RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public'
AS $$
BEGIN
  PERFORM public._assert_tax_access(p_family_id, p_member_id);
  INSERT INTO public.tax_worksheets (family_id, member_id, income_year, data)
  VALUES (p_family_id, p_member_id, p_income_year, p_data)
  ON CONFLICT (member_id, income_year) DO UPDATE SET data = EXCLUDED.data, updated_at = now();
END;
$$;

-- Part of every backup from now on.
CREATE OR REPLACE FUNCTION public._backup_tables()
RETURNS TABLE (ord integer, tbl text, pk text[], scope text)
LANGUAGE sql IMMUTABLE SET search_path TO 'public'
AS $$
  VALUES
    (1, 'accounts', ARRAY['id'], 'family'),
    (2, 'projects', ARRAY['id'], 'family'),
    (3, 'project_tasks', ARRAY['id'], 'family'),
    (4, 'journal_entries', ARRAY['id'], 'family'),
    (5, 'journal_lines', ARRAY['id'], 'lines'),
    (6, 'monthly_budgets', ARRAY['id'], 'family'),
    (7, 'monthly_locks', ARRAY['family_id', 'year_month'], 'family'),
    (8, 'credit_cards', ARRAY['id'], 'family'),
    (9, 'credit_card_emis', ARRAY['id'], 'family'),
    (10, 'loans', ARRAY['id'], 'family'),
    (11, 'investments', ARRAY['id'], 'family'),
    (12, 'investment_payments', ARRAY['id'], 'family'),
    (13, 'land_properties', ARRAY['id'], 'family'),
    (14, 'precious_metals', ARRAY['id'], 'family'),
    (15, 'dream_goals', ARRAY['id'], 'family'),
    (16, 'dream_goal_contributions', ARRAY['id'], 'family'),
    (17, 'personal_contacts', ARRAY['id'], 'family'),
    (18, 'recurring_bills', ARRAY['id'], 'family'),
    (19, 'shopping_lists', ARRAY['id'], 'family'),
    (20, 'shopping_list_items', ARRAY['id'], 'family'),
    (21, 'pending_sms_entries', ARRAY['id'], 'family'),
    (22, 'entry_receipts', ARRAY['id'], 'family'),
    (23, 'entry_comments', ARRAY['id'], 'family'),
    (24, 'family_outlook_settings', ARRAY['family_id'], 'family'),
    (25, 'member_monthly_limits', ARRAY['member_id'], 'member'),
    (26, 'budget_alert_log', ARRAY['family_id', 'year_month', 'account_id', 'threshold'], 'family'),
    (27, 'member_limit_alert_log', ARRAY['member_id', 'year_month', 'threshold'], 'member'),
    (28, 'tax_worksheets', ARRAY['member_id', 'income_year'], 'family')
$$;

REVOKE ALL ON FUNCTION public._assert_tax_access(uuid, uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.get_tax_inputs(uuid, uuid, integer) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.save_tax_worksheet(uuid, uuid, integer, jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_tax_inputs(uuid, uuid, integer) TO authenticated;
GRANT EXECUTE ON FUNCTION public.save_tax_worksheet(uuid, uuid, integer, jsonb) TO authenticated;
