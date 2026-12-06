-- Investments: allow an opening balance when no funding account is chosen
-- (e.g. a DPS or FDR that is already running). Replaces save_investment.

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
  v_opening_id    uuid;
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
    ELSIF p_funding_account_id IS NULL AND v_principal > 0 THEN
      -- Already-running investment: record the amount as an opening balance.
      SELECT a.id INTO v_opening_id
      FROM public.accounts AS a
      WHERE a.family_id = p_family_id
        AND a.account_type = 'EQUITY'
        AND a.subtype = 'SYSTEM_EQUITY'
        AND a.name = 'Opening Balance Equity'
        AND a.is_system = true
      LIMIT 1;
      IF v_opening_id IS NULL THEN
        RAISE EXCEPTION 'SYSTEM_ACCOUNT_NOT_FOUND: Opening Balance Equity account not found for family';
      END IF;
      v_purchase_date := COALESCE(p_purchase_date, v_start);
      PERFORM public._assert_entry_date_unlocked(p_family_id, v_purchase_date);

      INSERT INTO public.journal_entries (
        family_id, client_tx_id, entry_date, tx_kind, description,
        created_by_member_id, attributed_member_id
      ) VALUES (
        p_family_id, COALESCE(p_client_tx_id, gen_random_uuid()), v_purchase_date,
        'OPENING_BALANCE', 'Opening balance: ' || v_name, v_caller.id, COALESCE(v_owner_id, v_caller.id)
      )
      RETURNING id INTO v_entry_id;

      INSERT INTO public.journal_lines (journal_entry_id, account_id, debit_paisa, credit_paisa)
      VALUES
        (v_entry_id, v_account_id, v_principal, 0),
        (v_entry_id, v_opening_id, 0, v_principal);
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
