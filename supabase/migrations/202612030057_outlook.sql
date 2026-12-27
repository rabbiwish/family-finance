-- PLAN #35 (money left at month end) and #38 (emergency fund).
--  * family_outlook_settings: the few numbers only the family knows
--  * get_outlook_inputs: usual daily spending and this month's income
-- Bills, loans, cards and dues are combined in the app, which already has
-- the rules for their due dates.

CREATE TABLE IF NOT EXISTS public.family_outlook_settings (
  family_id             uuid PRIMARY KEY REFERENCES public.families(id) ON DELETE CASCADE,
  monthly_income_paisa  bigint CHECK (monthly_income_paisa > 0),
  target_months         smallint NOT NULL DEFAULT 3 CHECK (target_months BETWEEN 1 AND 24),
  monthly_need_paisa    bigint CHECK (monthly_need_paisa > 0),
  fund_account_ids      uuid[],
  updated_at            timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE public.family_outlook_settings ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.family_outlook_settings FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.family_outlook_settings TO authenticated;
DROP POLICY IF EXISTS family_outlook_settings_select ON public.family_outlook_settings;
CREATE POLICY family_outlook_settings_select ON public.family_outlook_settings
  FOR SELECT TO authenticated
  USING ((public.current_active_member(family_id)).id IS NOT NULL);

CREATE OR REPLACE FUNCTION public.save_outlook_settings(
  p_family_id uuid,
  p_monthly_income_paisa bigint,
  p_target_months integer,
  p_monthly_need_paisa bigint,
  p_fund_account_ids uuid[]
) RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
DECLARE
  v_caller public.family_members;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;
  v_caller := public.current_active_member(p_family_id);
  IF v_caller.id IS NULL OR v_caller.role <> 'HEAD' THEN
    RAISE EXCEPTION 'FORBIDDEN_HEAD_ONLY: Only the family head can change this';
  END IF;
  IF p_fund_account_ids IS NOT NULL AND EXISTS (
    SELECT 1 FROM unnest(p_fund_account_ids) AS x(id)
    LEFT JOIN public.accounts AS a ON a.id = x.id AND a.family_id = p_family_id
      AND a.account_type = 'ASSET' AND a.subtype IN ('CASH', 'BANK', 'MFS', 'SAVINGS')
    WHERE a.id IS NULL
  ) THEN
    RAISE EXCEPTION 'INVALID_INPUT: Choose cash, bank, wallet or savings accounts of this family';
  END IF;
  INSERT INTO public.family_outlook_settings AS s
    (family_id, monthly_income_paisa, target_months, monthly_need_paisa, fund_account_ids)
  VALUES (p_family_id, NULLIF(p_monthly_income_paisa, 0), COALESCE(p_target_months, 3),
          NULLIF(p_monthly_need_paisa, 0), p_fund_account_ids)
  ON CONFLICT (family_id) DO UPDATE SET
    monthly_income_paisa = EXCLUDED.monthly_income_paisa,
    target_months = EXCLUDED.target_months,
    monthly_need_paisa = EXCLUDED.monthly_need_paisa,
    fund_account_ids = EXCLUDED.fund_account_ids,
    updated_at = now();
END;
$$;

CREATE OR REPLACE FUNCTION public.get_outlook_inputs(p_family_id uuid, p_today date)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public'
AS $$
DECLARE
  v_from date;
  v_days integer;
  v_result jsonb;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;
  IF (public.current_active_member(p_family_id)).id IS NULL THEN
    RAISE EXCEPTION 'FORBIDDEN_NOT_MEMBER: User is not an active member of this family';
  END IF;

  -- The last 60 days, or since the first expense for a newer family.
  SELECT GREATEST(min(entry_date), p_today - 59) INTO v_from
  FROM public.journal_entries
  WHERE family_id = p_family_id AND status = 'POSTED' AND tx_kind = 'EXPENSE'
    AND entry_date <= p_today;
  v_days := COALESCE(p_today - v_from + 1, 0);

  WITH spent AS (
    -- Everyday expenses by the account that paid. Payments of recurring bills
    -- are left out: those are counted on their own dates.
    SELECT je.id, pay.id AS account_id, pay.subtype::text AS subtype, jl.credit_paisa AS paisa
    FROM public.journal_entries AS je
    JOIN public.journal_lines AS jl ON jl.journal_entry_id = je.id AND jl.credit_paisa > 0
    JOIN public.accounts AS pay ON pay.id = jl.account_id
      AND pay.subtype IN ('CASH', 'BANK', 'MFS', 'CREDIT_CARD')
    WHERE je.family_id = p_family_id AND je.status = 'POSTED'
      AND je.tx_kind = 'EXPENSE' AND je.transfer_subtype IS NULL
      AND je.entry_date BETWEEN v_from AND p_today
      AND NOT EXISTS (
        SELECT 1 FROM public.recurring_bills AS b
        JOIN public.journal_lines AS cat ON cat.journal_entry_id = je.id AND cat.account_id = b.category_account_id
        WHERE b.family_id = p_family_id
          AND (b.last_paid_entry_id = je.id OR cat.debit_paisa = b.amount_paisa
               OR btrim(je.description) IN (btrim(b.title), NULLIF(btrim(COALESCE(b.note, '')), '')))
      )
  ),
  kept AS (
    -- One purchase that is over a tenth of everything is not "usual".
    SELECT s.*, (count(*) OVER () >= 20 AND s.paisa * 10 > sum(s.paisa) OVER ()) AS one_off
    FROM spent AS s
  )
  SELECT jsonb_build_object(
    'sample_days', v_days,
    'liquid_paisa', COALESCE((SELECT sum(paisa) FROM kept WHERE NOT one_off AND subtype <> 'CREDIT_CARD'), 0),
    'card_paisa', COALESCE((SELECT jsonb_object_agg(account_id, p) FROM (
      SELECT account_id, sum(paisa) AS p FROM kept WHERE NOT one_off AND subtype = 'CREDIT_CARD' GROUP BY account_id
    ) AS c), '{}'::jsonb),
    'one_off_count', (SELECT count(*) FROM kept WHERE one_off),
    'one_off_paisa', COALESCE((SELECT sum(paisa) FROM kept WHERE one_off), 0),
    'month_income_paisa', COALESCE((
      SELECT sum(jl.credit_paisa - jl.debit_paisa)
      FROM public.journal_entries AS je
      JOIN public.journal_lines AS jl ON jl.journal_entry_id = je.id
      JOIN public.accounts AS a ON a.id = jl.account_id AND a.account_type = 'INCOME'
      WHERE je.family_id = p_family_id AND je.status = 'POSTED' AND je.tx_kind = 'INCOME'
        AND je.transfer_subtype IS NULL
        AND je.entry_date BETWEEN date_trunc('month', p_today)::date AND p_today
    ), 0),
    -- What a bill without a fixed amount cost last time.
    'bill_paisa', COALESCE((SELECT jsonb_object_agg(x.id, x.paisa) FROM (
      SELECT b.id, (
        SELECT cat.debit_paisa
        FROM public.journal_entries AS je
        JOIN public.journal_lines AS cat ON cat.journal_entry_id = je.id AND cat.account_id = b.category_account_id
        WHERE je.family_id = p_family_id AND je.status = 'POSTED' AND cat.debit_paisa > 0
          AND (je.id = b.last_paid_entry_id
               OR btrim(je.description) IN (btrim(b.title), NULLIF(btrim(COALESCE(b.note, '')), '')))
        ORDER BY je.entry_date DESC, je.created_at DESC LIMIT 1
      ) AS paisa
      FROM public.recurring_bills AS b
      WHERE b.family_id = p_family_id AND b.is_active AND COALESCE(b.amount_paisa, 0) <= 0
    ) AS x WHERE x.paisa IS NOT NULL), '{}'::jsonb),
    'settings', (SELECT to_jsonb(s) FROM public.family_outlook_settings AS s WHERE s.family_id = p_family_id)
  ) INTO v_result;
  RETURN v_result;
END;
$$;

REVOKE ALL ON FUNCTION public.save_outlook_settings(uuid, bigint, integer, bigint, uuid[]) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.get_outlook_inputs(uuid, date) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.save_outlook_settings(uuid, bigint, integer, bigint, uuid[]) TO authenticated;
GRANT EXECUTE ON FUNCTION public.get_outlook_inputs(uuid, date) TO authenticated;
