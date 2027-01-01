-- Migration 0060: Support Reinvested / Capitalized Interest directly into DPS / FDR investment accounts
-- Allows `record_investment_payment(p_kind => 'INTEREST', p_cash_account_id => v_inv.account_id)`
-- so net interest (gross - TDS) debits the investment SAVINGS account itself, TDS debits the TDS
-- expense category, and gross interest credits the investment income category — keeping double-entry
-- balanced and growing the DPS/FDR balance until maturity cash-out.

CREATE OR REPLACE FUNCTION public.record_investment_payment(
  p_investment_id uuid,
  p_kind text,
  p_period_no integer,
  p_due_date date,
  p_entry_date date,
  p_gross_paisa bigint,
  p_tds_paisa bigint,
  p_principal_paisa bigint,
  p_cash_account_id uuid,
  p_client_tx_id uuid,
  p_description text DEFAULT ''::text
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'extensions'
AS $function$
DECLARE
  v_inv        public.investments;
  v_caller     public.family_members;
  v_account    public.accounts;
  v_cash       public.accounts;
  v_gross      bigint;
  v_tds        bigint;
  v_principal  bigint;
  v_net_cash   bigint;
  v_entry_id   uuid;
  v_existing   uuid;
  v_balance    bigint;
  v_kind       public.tx_kind;
  v_subtype    public.transfer_subtype;
  v_desc       text;
  v_period     int;
  v_is_reinvest boolean := false;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;

  IF p_investment_id IS NULL OR p_client_tx_id IS NULL OR p_entry_date IS NULL THEN
    RAISE EXCEPTION 'INVALID_INPUT: investment, entry date and client_tx_id are required';
  END IF;

  IF p_kind IS NULL OR p_kind NOT IN ('INTEREST', 'INSTALLMENT', 'MATURITY') THEN
    RAISE EXCEPTION 'INVALID_INPUT: Unknown payment kind';
  END IF;

  SELECT * INTO v_inv FROM public.investments WHERE id = p_investment_id FOR UPDATE;
  IF v_inv.id IS NULL THEN
    RAISE EXCEPTION 'INVESTMENT_NOT_FOUND: Investment not found';
  END IF;

  v_caller := public.current_active_member(v_inv.family_id);
  IF v_caller.id IS NULL OR v_caller.role IS DISTINCT FROM 'HEAD'::public.member_role THEN
    RAISE EXCEPTION 'FORBIDDEN_HEAD_ONLY: Only active family head can manage investments';
  END IF;

  SELECT je.id INTO v_existing
  FROM public.journal_entries AS je
  WHERE je.family_id = v_inv.family_id AND je.client_tx_id = p_client_tx_id;
  IF v_existing IS NOT NULL THEN
    RETURN v_existing;
  END IF;

  v_gross := COALESCE(p_gross_paisa, 0);
  v_tds := COALESCE(p_tds_paisa, 0);
  v_principal := COALESCE(p_principal_paisa, 0);
  v_period := COALESCE(p_period_no, 0);

  IF v_gross < 0 OR v_tds < 0 OR v_principal < 0 OR v_period < 0 THEN
    RAISE EXCEPTION 'INVALID_AMOUNT: Amounts must be >= 0';
  END IF;
  IF v_tds > v_gross THEN
    RAISE EXCEPTION 'INVALID_AMOUNT: TDS cannot exceed gross interest';
  END IF;

  IF p_cash_account_id IS NULL THEN
    p_cash_account_id := v_inv.payout_account_id;
  END IF;
  IF p_cash_account_id IS NULL THEN
    RAISE EXCEPTION 'INVALID_INPUT: A cash, bank or MFS account is required';
  END IF;

  SELECT * INTO v_account FROM public.accounts WHERE id = v_inv.account_id FOR UPDATE;

  -- Allow INTEREST to be reinvested/capitalized directly into the investment account itself (e.g. DPS / compounding FDR).
  IF p_kind = 'INTEREST' AND p_cash_account_id = v_inv.account_id THEN
    v_is_reinvest := true;
    v_cash := v_account;
  ELSE
    SELECT * INTO v_cash FROM public.accounts WHERE id = p_cash_account_id FOR UPDATE;
    IF v_cash.id IS NULL OR v_cash.family_id <> v_inv.family_id
       OR NOT (v_cash.account_type = 'ASSET' AND v_cash.subtype IN ('CASH', 'BANK', 'MFS')) THEN
      RAISE EXCEPTION 'INVALID_ACCOUNT_PAIRING: Account must be a cash, bank or MFS account of this family';
    END IF;
  END IF;

  IF v_cash.is_archived THEN
    RAISE EXCEPTION 'ACCOUNT_ARCHIVED: Account is archived';
  END IF;

  PERFORM public._assert_entry_date_unlocked(v_inv.family_id, p_entry_date);

  IF v_period > 0 OR p_kind = 'MATURITY' THEN
    DELETE FROM public.investment_payments AS ip
    USING public.journal_entries AS je
    WHERE ip.journal_entry_id = je.id
      AND je.status = 'VOIDED'
      AND ip.investment_id = v_inv.id
      AND ip.kind = p_kind
      AND ip.period_no = v_period;

    IF EXISTS (
      SELECT 1 FROM public.investment_payments AS ip
      WHERE ip.investment_id = v_inv.id AND ip.kind = p_kind AND ip.period_no = v_period
    ) THEN
      RAISE EXCEPTION 'DUPLICATE_PAYMENT: This period is already recorded';
    END IF;
  END IF;

  v_desc := COALESCE(NULLIF(btrim(p_description, E' \t\r\n'), ''), v_inv.name);

  IF p_kind = 'INTEREST' THEN
    IF v_gross = 0 THEN
      RAISE EXCEPTION 'INVALID_AMOUNT: Interest must be > 0';
    END IF;
    IF v_inv.income_account_id IS NULL THEN
      RAISE EXCEPTION 'INCOME_ACCOUNT_REQUIRED: Set an income category on this investment first';
    END IF;
    IF v_tds > 0 AND v_inv.tds_account_id IS NULL THEN
      RAISE EXCEPTION 'TDS_ACCOUNT_REQUIRED: Set a TDS expense category on this investment first';
    END IF;
    v_kind := 'INCOME';
    v_subtype := NULL;
    v_net_cash := v_gross - v_tds;
    v_principal := 0;
  ELSIF p_kind = 'INSTALLMENT' THEN
    IF v_principal = 0 THEN
      RAISE EXCEPTION 'INVALID_AMOUNT: Installment must be > 0';
    END IF;
    v_kind := 'TRANSFER';
    v_subtype := 'SAVINGS_CONTRIBUTION';
    v_gross := 0;
    v_tds := 0;
    v_net_cash := v_principal;
  ELSE
    IF v_principal + v_gross = 0 THEN
      RAISE EXCEPTION 'INVALID_AMOUNT: Maturity amount must be > 0';
    END IF;
    IF v_gross > 0 AND v_inv.income_account_id IS NULL THEN
      RAISE EXCEPTION 'INCOME_ACCOUNT_REQUIRED: Set an income category on this investment first';
    END IF;
    IF v_tds > 0 AND v_inv.tds_account_id IS NULL THEN
      RAISE EXCEPTION 'TDS_ACCOUNT_REQUIRED: Set a TDS expense category on this investment first';
    END IF;
    IF v_principal > 0 THEN
      SELECT COALESCE(SUM(jl.debit_paisa - jl.credit_paisa), 0)::bigint
      INTO v_balance
      FROM public.journal_lines AS jl
      JOIN public.journal_entries AS je ON je.id = jl.journal_entry_id
      WHERE jl.account_id = v_inv.account_id AND je.status = 'POSTED';
      IF v_principal > v_balance THEN
        RAISE EXCEPTION 'INSUFFICIENT_BALANCE: Principal returned exceeds the investment balance';
      END IF;
    END IF;
    IF v_gross > 0 THEN
      v_kind := 'INCOME';
      v_subtype := NULL;
    ELSE
      v_kind := 'TRANSFER';
      v_subtype := 'SAVINGS_CONTRIBUTION';
    END IF;
    v_net_cash := v_principal + v_gross - v_tds;
  END IF;

  INSERT INTO public.journal_entries (
    family_id, client_tx_id, entry_date, tx_kind, transfer_subtype, description,
    created_by_member_id, attributed_member_id
  ) VALUES (
    v_inv.family_id, p_client_tx_id, p_entry_date, v_kind, v_subtype, v_desc,
    v_caller.id, COALESCE(v_account.owner_member_id, v_caller.id)
  )
  ON CONFLICT (family_id, client_tx_id) DO NOTHING
  RETURNING id INTO v_entry_id;

  IF v_entry_id IS NULL THEN
    SELECT je.id INTO v_existing
    FROM public.journal_entries AS je
    WHERE je.family_id = v_inv.family_id AND je.client_tx_id = p_client_tx_id;
    RETURN v_existing;
  END IF;

  IF p_kind = 'INSTALLMENT' THEN
    INSERT INTO public.journal_lines (journal_entry_id, account_id, debit_paisa, credit_paisa)
    VALUES
      (v_entry_id, v_inv.account_id, v_principal, 0),
      (v_entry_id, p_cash_account_id, 0, v_principal);
  ELSE
    IF v_net_cash > 0 THEN
      INSERT INTO public.journal_lines (journal_entry_id, account_id, debit_paisa, credit_paisa)
      VALUES (v_entry_id, p_cash_account_id, v_net_cash, 0);
    END IF;
    IF v_tds > 0 THEN
      INSERT INTO public.journal_lines (journal_entry_id, account_id, debit_paisa, credit_paisa)
      VALUES (v_entry_id, v_inv.tds_account_id, v_tds, 0);
    END IF;
    IF v_principal > 0 THEN
      INSERT INTO public.journal_lines (journal_entry_id, account_id, debit_paisa, credit_paisa)
      VALUES (v_entry_id, v_inv.account_id, 0, v_principal);
    END IF;
    IF v_gross > 0 THEN
      INSERT INTO public.journal_lines (journal_entry_id, account_id, debit_paisa, credit_paisa)
      VALUES (v_entry_id, v_inv.income_account_id, 0, v_gross);
    END IF;
  END IF;

  INSERT INTO public.investment_payments (
    investment_id, family_id, kind, period_no, due_date, entry_date,
    gross_paisa, tds_paisa, principal_paisa, journal_entry_id
  ) VALUES (
    v_inv.id, v_inv.family_id, p_kind, v_period, p_due_date, p_entry_date,
    v_gross, v_tds, v_principal, v_entry_id
  );

  IF p_kind = 'MATURITY' THEN
    UPDATE public.investments SET status = 'MATURED' WHERE id = v_inv.id;
  END IF;

  RETURN v_entry_id;
END;
$function$;
