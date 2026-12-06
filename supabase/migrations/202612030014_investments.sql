-- Investments: FDR, savings certificates (Sanchayapatra), DPS and similar.
-- An investment is a thin settings record attached to a SAVINGS asset account.
-- Interest, installments and maturity are posted as ordinary journal entries
-- (TDS is booked as an expense) and tracked in investment_payments.
-- All writes are Head-only via SECURITY DEFINER RPCs.

CREATE TABLE public.investments (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  family_id uuid NOT NULL REFERENCES public.families (id) ON DELETE CASCADE,
  account_id uuid NOT NULL UNIQUE REFERENCES public.accounts (id) ON DELETE CASCADE,
  kind text NOT NULL CHECK (kind IN ('FDR', 'SANCHAYAPATRA', 'DPS', 'OTHER')),
  name text NOT NULL,
  institution text NOT NULL DEFAULT '',
  reference_no text NOT NULL DEFAULT '',
  principal_paisa bigint NOT NULL DEFAULT 0 CHECK (principal_paisa >= 0),
  rate_percent numeric(7, 4) NOT NULL DEFAULT 0 CHECK (rate_percent >= 0 AND rate_percent <= 100),
  tds_percent numeric(5, 2) NOT NULL DEFAULT 0 CHECK (tds_percent >= 0 AND tds_percent <= 100),
  payout_frequency text NOT NULL DEFAULT 'QUARTERLY'
    CHECK (payout_frequency IN ('MONTHLY', 'QUARTERLY', 'HALF_YEARLY', 'YEARLY', 'AT_MATURITY')),
  start_date date NOT NULL,
  maturity_date date,
  installment_paisa bigint NOT NULL DEFAULT 0 CHECK (installment_paisa >= 0),
  expected_maturity_interest_paisa bigint NOT NULL DEFAULT 0 CHECK (expected_maturity_interest_paisa >= 0),
  payout_account_id uuid REFERENCES public.accounts (id) ON DELETE SET NULL,
  income_account_id uuid REFERENCES public.accounts (id) ON DELETE SET NULL,
  tds_account_id uuid REFERENCES public.accounts (id) ON DELETE SET NULL,
  status text NOT NULL DEFAULT 'ACTIVE' CHECK (status IN ('ACTIVE', 'MATURED', 'CLOSED')),
  notes text NOT NULL DEFAULT '',
  created_by_member_id uuid NOT NULL REFERENCES public.family_members (id),
  created_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT investments_dates_valid CHECK (maturity_date IS NULL OR maturity_date >= start_date)
);

CREATE INDEX idx_investments_family ON public.investments (family_id);

CREATE TABLE public.investment_payments (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  investment_id uuid NOT NULL REFERENCES public.investments (id) ON DELETE CASCADE,
  family_id uuid NOT NULL REFERENCES public.families (id) ON DELETE CASCADE,
  kind text NOT NULL CHECK (kind IN ('INTEREST', 'INSTALLMENT', 'MATURITY')),
  period_no int NOT NULL DEFAULT 0 CHECK (period_no >= 0),
  due_date date,
  entry_date date NOT NULL,
  gross_paisa bigint NOT NULL DEFAULT 0 CHECK (gross_paisa >= 0),
  tds_paisa bigint NOT NULL DEFAULT 0 CHECK (tds_paisa >= 0),
  principal_paisa bigint NOT NULL DEFAULT 0 CHECK (principal_paisa >= 0),
  journal_entry_id uuid NOT NULL REFERENCES public.journal_entries (id) ON DELETE CASCADE,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX idx_investment_payments_investment ON public.investment_payments (investment_id);
CREATE INDEX idx_investment_payments_family ON public.investment_payments (family_id);

ALTER TABLE public.investments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.investment_payments ENABLE ROW LEVEL SECURITY;

CREATE POLICY investments_select_active_member
  ON public.investments
  FOR SELECT
  TO authenticated
  USING (public.current_active_member(family_id) IS NOT NULL);

CREATE POLICY investment_payments_select_active_member
  ON public.investment_payments
  FOR SELECT
  TO authenticated
  USING (public.current_active_member(family_id) IS NOT NULL);

REVOKE ALL ON public.investments FROM anon;
REVOKE ALL ON public.investment_payments FROM anon;
REVOKE INSERT, UPDATE, DELETE ON public.investments FROM authenticated;
REVOKE INSERT, UPDATE, DELETE ON public.investment_payments FROM authenticated;

-- ---------------------------------------------------------------------------
-- save_investment: create (p_investment_id NULL) or fully edit an investment.
-- p_data keys: kind, name, institution, reference_no, account_id (create only,
-- link an existing SAVINGS account), owner_member_id (create only), principal_paisa,
-- rate_percent, tds_percent, payout_frequency, start_date, maturity_date,
-- installment_paisa, expected_maturity_interest_paisa, payout_account_id,
-- income_account_id, tds_account_id, status, notes.
-- On create without account_id a new SAVINGS account is made; when
-- p_funding_account_id is given the principal is moved from it on p_purchase_date.
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.save_investment(
  p_family_id uuid,
  p_investment_id uuid,
  p_data jsonb,
  p_funding_account_id uuid DEFAULT NULL,
  p_purchase_date date DEFAULT NULL,
  p_client_tx_id uuid DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_caller        public.family_members;
  v_existing      public.investments;
  v_kind          text;
  v_name          text;
  v_principal     bigint;
  v_account_id    uuid;
  v_owner_id      uuid;
  v_account       public.accounts;
  v_funding       public.accounts;
  v_payout_id     uuid;
  v_income_id     uuid;
  v_tds_id        uuid;
  v_start         date;
  v_maturity      date;
  v_status        text;
  v_investment_id uuid;
  v_entry_id      uuid;
  v_purchase_date date;
  v_check         public.accounts;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;

  IF p_family_id IS NULL OR p_data IS NULL OR jsonb_typeof(p_data) <> 'object' THEN
    RAISE EXCEPTION 'INVALID_INPUT: p_family_id and p_data object are required';
  END IF;

  v_caller := public.current_active_member(p_family_id);
  IF v_caller.id IS NULL OR v_caller.role IS DISTINCT FROM 'HEAD'::public.member_role THEN
    RAISE EXCEPTION 'FORBIDDEN_HEAD_ONLY: Only active family head can manage investments';
  END IF;

  IF p_investment_id IS NOT NULL THEN
    SELECT * INTO v_existing
    FROM public.investments AS i
    WHERE i.id = p_investment_id AND i.family_id = p_family_id
    FOR UPDATE;
    IF v_existing.id IS NULL THEN
      RAISE EXCEPTION 'INVESTMENT_NOT_FOUND: Investment not found';
    END IF;
  END IF;

  v_kind := COALESCE(NULLIF(btrim(p_data->>'kind'), ''), v_existing.kind);
  IF v_kind IS NULL OR v_kind NOT IN ('FDR', 'SANCHAYAPATRA', 'DPS', 'OTHER') THEN
    RAISE EXCEPTION 'INVALID_INPUT: Unknown investment kind';
  END IF;

  v_name := btrim(COALESCE(p_data->>'name', v_existing.name, ''), E' \t\r\n');
  IF v_name = '' THEN
    RAISE EXCEPTION 'INVALID_INPUT: Investment name must be non-blank';
  END IF;

  v_principal := COALESCE((p_data->>'principal_paisa')::bigint, v_existing.principal_paisa, 0);
  v_start := COALESCE(NULLIF(p_data->>'start_date', '')::date, v_existing.start_date);
  IF p_data ? 'maturity_date' THEN
    v_maturity := NULLIF(p_data->>'maturity_date', '')::date;
  ELSE
    v_maturity := v_existing.maturity_date;
  END IF;
  IF v_start IS NULL THEN
    RAISE EXCEPTION 'INVALID_INPUT: start_date is required';
  END IF;
  IF v_maturity IS NOT NULL AND v_maturity < v_start THEN
    RAISE EXCEPTION 'INVALID_INPUT: maturity_date must not be before start_date';
  END IF;

  v_status := COALESCE(NULLIF(p_data->>'status', ''), v_existing.status, 'ACTIVE');
  IF v_status NOT IN ('ACTIVE', 'MATURED', 'CLOSED') THEN
    RAISE EXCEPTION 'INVALID_INPUT: Unknown investment status';
  END IF;

  IF p_data ? 'payout_account_id' THEN
    v_payout_id := NULLIF(p_data->>'payout_account_id', '')::uuid;
  ELSE
    v_payout_id := v_existing.payout_account_id;
  END IF;
  IF p_data ? 'income_account_id' THEN
    v_income_id := NULLIF(p_data->>'income_account_id', '')::uuid;
  ELSE
    v_income_id := v_existing.income_account_id;
  END IF;
  IF p_data ? 'tds_account_id' THEN
    v_tds_id := NULLIF(p_data->>'tds_account_id', '')::uuid;
  ELSE
    v_tds_id := v_existing.tds_account_id;
  END IF;

  IF v_payout_id IS NOT NULL THEN
    SELECT * INTO v_check FROM public.accounts WHERE id = v_payout_id;
    IF v_check.id IS NULL OR v_check.family_id <> p_family_id
       OR NOT (v_check.account_type = 'ASSET' AND v_check.subtype IN ('CASH', 'BANK', 'MFS')) THEN
      RAISE EXCEPTION 'INVALID_ACCOUNT_PAIRING: Payout account must be a cash, bank or MFS account of this family';
    END IF;
  END IF;
  IF v_income_id IS NOT NULL THEN
    SELECT * INTO v_check FROM public.accounts WHERE id = v_income_id;
    IF v_check.id IS NULL OR v_check.family_id <> p_family_id
       OR NOT (v_check.account_type = 'INCOME' AND v_check.subtype = 'CATEGORY') THEN
      RAISE EXCEPTION 'INVALID_ACCOUNT_PAIRING: Income account must be an income category of this family';
    END IF;
  END IF;
  IF v_tds_id IS NOT NULL THEN
    SELECT * INTO v_check FROM public.accounts WHERE id = v_tds_id;
    IF v_check.id IS NULL OR v_check.family_id <> p_family_id
       OR NOT (v_check.account_type = 'EXPENSE' AND v_check.subtype = 'CATEGORY') THEN
      RAISE EXCEPTION 'INVALID_ACCOUNT_PAIRING: TDS account must be an expense category of this family';
    END IF;
  END IF;

  IF p_investment_id IS NOT NULL THEN
    UPDATE public.investments
    SET
      kind = v_kind,
      name = v_name,
      institution = COALESCE(btrim(p_data->>'institution'), institution),
      reference_no = COALESCE(btrim(p_data->>'reference_no'), reference_no),
      principal_paisa = v_principal,
      rate_percent = COALESCE((p_data->>'rate_percent')::numeric, rate_percent),
      tds_percent = COALESCE((p_data->>'tds_percent')::numeric, tds_percent),
      payout_frequency = COALESCE(NULLIF(p_data->>'payout_frequency', ''), payout_frequency),
      start_date = v_start,
      maturity_date = v_maturity,
      installment_paisa = COALESCE((p_data->>'installment_paisa')::bigint, installment_paisa),
      expected_maturity_interest_paisa = COALESCE(
        (p_data->>'expected_maturity_interest_paisa')::bigint,
        expected_maturity_interest_paisa
      ),
      payout_account_id = v_payout_id,
      income_account_id = v_income_id,
      tds_account_id = v_tds_id,
      status = v_status,
      notes = COALESCE(p_data->>'notes', notes)
    WHERE id = p_investment_id;
    RETURN p_investment_id;
  END IF;

  -- Create path -------------------------------------------------------------
  v_account_id := NULLIF(p_data->>'account_id', '')::uuid;
  v_owner_id := NULLIF(p_data->>'owner_member_id', '')::uuid;

  IF v_account_id IS NOT NULL THEN
    SELECT * INTO v_account FROM public.accounts WHERE id = v_account_id FOR UPDATE;
    IF v_account.id IS NULL OR v_account.family_id <> p_family_id THEN
      RAISE EXCEPTION 'ACCOUNT_NOT_IN_FAMILY: Account does not belong to this family';
    END IF;
    IF NOT (v_account.account_type = 'ASSET' AND v_account.subtype IN ('SAVINGS', 'FIXED_ASSET')) THEN
      RAISE EXCEPTION 'INVALID_ACCOUNT_PAIRING: Only a savings or fixed-asset account can hold an investment';
    END IF;
    IF EXISTS (SELECT 1 FROM public.investments AS i WHERE i.account_id = v_account_id) THEN
      RAISE EXCEPTION 'INVESTMENT_ALREADY_LINKED: This account already has investment details';
    END IF;
  ELSE
    IF v_owner_id IS NOT NULL AND NOT EXISTS (
      SELECT 1 FROM public.family_members AS fm
      WHERE fm.id = v_owner_id AND fm.family_id = p_family_id
    ) THEN
      RAISE EXCEPTION 'INVALID_OWNER_MEMBER: Owner member does not belong to this family';
    END IF;

    INSERT INTO public.accounts (family_id, name, account_type, subtype, owner_member_id, is_system)
    VALUES (p_family_id, v_name, 'ASSET', 'SAVINGS', v_owner_id, false)
    RETURNING id INTO v_account_id;

    IF p_funding_account_id IS NOT NULL AND v_principal > 0 THEN
      IF p_client_tx_id IS NULL THEN
        RAISE EXCEPTION 'INVALID_INPUT: p_client_tx_id is required when funding the purchase';
      END IF;
      SELECT * INTO v_funding FROM public.accounts WHERE id = p_funding_account_id FOR UPDATE;
      IF v_funding.id IS NULL OR v_funding.family_id <> p_family_id
         OR NOT (v_funding.account_type = 'ASSET' AND v_funding.subtype IN ('CASH', 'BANK', 'MFS')) THEN
        RAISE EXCEPTION 'INVALID_ACCOUNT_PAIRING: Funding account must be a cash, bank or MFS account of this family';
      END IF;
      v_purchase_date := COALESCE(p_purchase_date, v_start);
      PERFORM public._assert_entry_date_unlocked(p_family_id, v_purchase_date);

      INSERT INTO public.journal_entries (
        family_id, client_tx_id, entry_date, tx_kind, transfer_subtype, description,
        created_by_member_id, attributed_member_id
      ) VALUES (
        p_family_id, p_client_tx_id, v_purchase_date, 'TRANSFER', 'SAVINGS_CONTRIBUTION',
        'Investment purchase: ' || v_name, v_caller.id, COALESCE(v_owner_id, v_caller.id)
      )
      ON CONFLICT (family_id, client_tx_id) DO NOTHING
      RETURNING id INTO v_entry_id;

      IF v_entry_id IS NULL THEN
        RAISE EXCEPTION 'DUPLICATE_CLIENT_TX_ID: client_tx_id already exists in this family';
      END IF;

      INSERT INTO public.journal_lines (journal_entry_id, account_id, debit_paisa, credit_paisa)
      VALUES
        (v_entry_id, v_account_id, v_principal, 0),
        (v_entry_id, p_funding_account_id, 0, v_principal);
    END IF;
  END IF;

  INSERT INTO public.investments (
    family_id, account_id, kind, name, institution, reference_no, principal_paisa,
    rate_percent, tds_percent, payout_frequency, start_date, maturity_date,
    installment_paisa, expected_maturity_interest_paisa, payout_account_id,
    income_account_id, tds_account_id, status, notes, created_by_member_id
  ) VALUES (
    p_family_id, v_account_id, v_kind, v_name,
    COALESCE(btrim(p_data->>'institution'), ''),
    COALESCE(btrim(p_data->>'reference_no'), ''),
    v_principal,
    COALESCE((p_data->>'rate_percent')::numeric, 0),
    COALESCE((p_data->>'tds_percent')::numeric, 0),
    COALESCE(NULLIF(p_data->>'payout_frequency', ''), 'QUARTERLY'),
    v_start, v_maturity,
    COALESCE((p_data->>'installment_paisa')::bigint, 0),
    COALESCE((p_data->>'expected_maturity_interest_paisa')::bigint, 0),
    v_payout_id, v_income_id, v_tds_id, v_status,
    COALESCE(p_data->>'notes', ''),
    v_caller.id
  )
  RETURNING id INTO v_investment_id;

  RETURN v_investment_id;
END;
$$;

REVOKE ALL ON FUNCTION public.save_investment(uuid, uuid, jsonb, uuid, date, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.save_investment(uuid, uuid, jsonb, uuid, date, uuid) TO authenticated;

-- ---------------------------------------------------------------------------
-- record_investment_payment: INTEREST, INSTALLMENT (DPS deposit) or MATURITY.
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.record_investment_payment(
  p_investment_id uuid,
  p_kind text,
  p_period_no int,
  p_due_date date,
  p_entry_date date,
  p_gross_paisa bigint,
  p_tds_paisa bigint,
  p_principal_paisa bigint,
  p_cash_account_id uuid,
  p_client_tx_id uuid,
  p_description text DEFAULT ''
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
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

  -- Idempotent replay.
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

  SELECT * INTO v_cash FROM public.accounts WHERE id = p_cash_account_id FOR UPDATE;
  IF v_cash.id IS NULL OR v_cash.family_id <> v_inv.family_id
     OR NOT (v_cash.account_type = 'ASSET' AND v_cash.subtype IN ('CASH', 'BANK', 'MFS')) THEN
    RAISE EXCEPTION 'INVALID_ACCOUNT_PAIRING: Account must be a cash, bank or MFS account of this family';
  END IF;
  IF v_cash.is_archived THEN
    RAISE EXCEPTION 'ACCOUNT_ARCHIVED: Account is archived';
  END IF;

  SELECT * INTO v_account FROM public.accounts WHERE id = v_inv.account_id FOR UPDATE;

  PERFORM public._assert_entry_date_unlocked(v_inv.family_id, p_entry_date);

  -- Reject a second live payment for the same numbered period; drop stale (voided) rows.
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
$$;

REVOKE ALL ON FUNCTION public.record_investment_payment(
  uuid, text, int, date, date, bigint, bigint, bigint, uuid, uuid, text
) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.record_investment_payment(
  uuid, text, int, date, date, bigint, bigint, bigint, uuid, uuid, text
) TO authenticated;

-- ---------------------------------------------------------------------------
-- undo_investment_payment: voids the ledger entry and frees the period again.
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.undo_investment_payment(
  p_payment_id uuid
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_pay    public.investment_payments;
  v_caller public.family_members;
  v_entry  public.journal_entries;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;

  SELECT * INTO v_pay FROM public.investment_payments WHERE id = p_payment_id FOR UPDATE;
  IF v_pay.id IS NULL THEN
    RAISE EXCEPTION 'PAYMENT_NOT_FOUND: Payment not found';
  END IF;

  v_caller := public.current_active_member(v_pay.family_id);
  IF v_caller.id IS NULL OR v_caller.role IS DISTINCT FROM 'HEAD'::public.member_role THEN
    RAISE EXCEPTION 'FORBIDDEN_HEAD_ONLY: Only active family head can manage investments';
  END IF;

  SELECT * INTO v_entry FROM public.journal_entries WHERE id = v_pay.journal_entry_id FOR UPDATE;
  IF v_entry.id IS NOT NULL AND v_entry.status = 'POSTED' THEN
    PERFORM public._assert_entry_date_unlocked(v_entry.family_id, v_entry.entry_date);
    UPDATE public.journal_entries
    SET status = 'VOIDED', voided_by_member_id = v_caller.id, voided_at = now()
    WHERE id = v_entry.id;
  END IF;

  IF v_pay.kind = 'MATURITY' THEN
    UPDATE public.investments SET status = 'ACTIVE'
    WHERE id = v_pay.investment_id AND status = 'MATURED';
  END IF;

  DELETE FROM public.investment_payments WHERE id = v_pay.id;
END;
$$;

REVOKE ALL ON FUNCTION public.undo_investment_payment(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.undo_investment_payment(uuid) TO authenticated;

-- ---------------------------------------------------------------------------
-- delete_investment: removes only the investment settings and payment tracking.
-- The account and every ledger entry stay untouched.
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.delete_investment(
  p_investment_id uuid
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_inv    public.investments;
  v_caller public.family_members;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;

  SELECT * INTO v_inv FROM public.investments WHERE id = p_investment_id FOR UPDATE;
  IF v_inv.id IS NULL THEN
    RAISE EXCEPTION 'INVESTMENT_NOT_FOUND: Investment not found';
  END IF;

  v_caller := public.current_active_member(v_inv.family_id);
  IF v_caller.id IS NULL OR v_caller.role IS DISTINCT FROM 'HEAD'::public.member_role THEN
    RAISE EXCEPTION 'FORBIDDEN_HEAD_ONLY: Only active family head can manage investments';
  END IF;

  DELETE FROM public.investments WHERE id = v_inv.id;
END;
$$;

REVOKE ALL ON FUNCTION public.delete_investment(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.delete_investment(uuid) TO authenticated;
