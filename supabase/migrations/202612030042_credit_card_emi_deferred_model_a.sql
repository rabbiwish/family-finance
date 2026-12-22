-- Migration 0039: Credit Card EMI Model A (Deferred EMI Accounting + 4 Safeguards)
-- 1. Adds is_deferred_expense flag to public.credit_card_emis so newly converted card purchases
--    defer their expense across monthly installments while pre-existing opening-balance EMIs
--    never double-count prior expenses.
-- 2. Auto-creates a system-hidden EQUITY(SYSTEM_EQUITY) account 'Deferred EMI' per family:
--    - Excluded automatically from Net Worth, Accounts list, and Quick Entry pickers
--    - Keeps Assets = Liabilities + Equity balanced to the paisa
--    - Preserves full Credit Card Liability & Bank Available Limit from Day 1
-- 3. Reclassifies converted source EXPENSE entries to TRANSFER(Debit: Deferred EMI, Credit: Card)
--    so the purchase month's Expense & Category totals are NOT distorted by the lump sum.
-- 4. Releases exact monthly installment expense (Debit: Expense Category, Credit: Deferred EMI)
--    on post_credit_card_emi_installment (final installment settles exact remaining balance).
-- 5. Adds public.settle_credit_card_emi_early for 1-tap Early Settlement with full deferred cleanup.

ALTER TABLE public.credit_card_emis
  ADD COLUMN IF NOT EXISTS is_deferred_expense boolean NOT NULL DEFAULT false;

CREATE OR REPLACE FUNCTION public._get_or_create_deferred_emi_account(p_family_id uuid)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_acc_id uuid;
BEGIN
  SELECT id INTO v_acc_id
  FROM public.accounts
  WHERE family_id = p_family_id
    AND account_type = 'EQUITY'
    AND subtype = 'SYSTEM_EQUITY'
    AND is_system = true
    AND name = 'Deferred EMI'
  LIMIT 1;

  IF v_acc_id IS NULL THEN
    INSERT INTO public.accounts (
      family_id, name, account_type, subtype, is_system, is_archived, sort_order
    )
    VALUES (
      p_family_id, 'Deferred EMI', 'EQUITY', 'SYSTEM_EQUITY', true, false, 999
    )
    RETURNING id INTO v_acc_id;
  END IF;

  RETURN v_acc_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.create_credit_card_emi(
  p_family_id uuid,
  p_credit_card_id uuid,
  p_title text,
  p_principal_paisa bigint,
  p_monthly_installment_paisa bigint,
  p_total_installments integer,
  p_billed_installments integer DEFAULT 0,
  p_default_interest_paisa bigint DEFAULT 0,
  p_expense_account_id uuid DEFAULT NULL,
  p_interest_account_id uuid DEFAULT NULL,
  p_start_date date DEFAULT CURRENT_DATE,
  p_source_entry_id uuid DEFAULT NULL,
  p_reverse_from_bill boolean DEFAULT false,
  p_notes text DEFAULT ''
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_user_id uuid := auth.uid();
  v_role text;
  v_card record;
  v_status text;
  v_emi_id uuid;
  v_is_deferred boolean := false;
  v_deferred_acc_id uuid;
  v_resolved_expense_id uuid := p_expense_account_id;
  v_source_exp_line record;
BEGIN
  IF v_user_id IS NULL THEN
    RAISE EXCEPTION 'NOT_AUTHENTICATED';
  END IF;

  SELECT role INTO v_role
  FROM public.family_members
  WHERE family_id = p_family_id AND user_id = v_user_id AND is_active = true;

  IF v_role IS NULL OR v_role <> 'HEAD' THEN
    RAISE EXCEPTION 'FORBIDDEN_HEAD_ONLY';
  END IF;

  SELECT id, account_id INTO v_card
  FROM public.credit_cards
  WHERE id = p_credit_card_id AND family_id = p_family_id;

  IF v_card.id IS NULL THEN
    RAISE EXCEPTION 'CREDIT_CARD_NOT_FOUND';
  END IF;

  IF p_principal_paisa <= 0 OR p_monthly_installment_paisa <= 0 THEN
    RAISE EXCEPTION 'INVALID_AMOUNT';
  END IF;

  IF p_total_installments < 2 OR p_total_installments > 120 THEN
    RAISE EXCEPTION 'INVALID_INSTALLMENT_COUNT';
  END IF;

  IF p_billed_installments < 0 OR p_billed_installments > p_total_installments THEN
    RAISE EXCEPTION 'INVALID_BILLED_INSTALLMENTS';
  END IF;

  -- Model A (Deferred EMI): When converting an existing Credit Card EXPENSE entry,
  -- reclassify its EXPENSE debit line into system-hidden EQUITY('Deferred EMI') and
  -- mark entry as TRANSFER. Card liability & Bank Available Limit stay 100% intact,
  -- while the purchase month's Expense & Category totals exclude the lump sum!
  IF p_source_entry_id IS NOT NULL THEN
    SELECT jl.id AS line_id, jl.account_id
    INTO v_source_exp_line
    FROM public.journal_entries je
    JOIN public.journal_lines jl ON jl.journal_entry_id = je.id
    JOIN public.accounts a ON a.id = jl.account_id
    WHERE je.id = p_source_entry_id
      AND je.family_id = p_family_id
      AND je.status = 'POSTED'
      AND je.tx_kind = 'EXPENSE'
      AND a.account_type = 'EXPENSE'
      AND jl.debit_paisa > 0
    LIMIT 1;

    IF v_source_exp_line.line_id IS NOT NULL THEN
      v_deferred_acc_id := public._get_or_create_deferred_emi_account(p_family_id);
      v_resolved_expense_id := COALESCE(v_resolved_expense_id, v_source_exp_line.account_id);

      UPDATE public.journal_lines
      SET account_id = v_deferred_acc_id
      WHERE id = v_source_exp_line.line_id;

      UPDATE public.journal_entries
      SET tx_kind = 'TRANSFER'
      WHERE id = p_source_entry_id;

      v_is_deferred := true;
    END IF;
  END IF;

  v_status := CASE WHEN p_billed_installments >= p_total_installments THEN 'COMPLETED' ELSE 'ACTIVE' END;

  INSERT INTO public.credit_card_emis (
    family_id, credit_card_id, card_account_id, expense_account_id, interest_account_id,
    title, principal_paisa, monthly_installment_paisa, default_interest_paisa,
    total_installments, billed_installments, start_date, source_entry_id,
    is_deferred_expense, status, notes
  )
  VALUES (
    p_family_id, v_card.id, v_card.account_id, v_resolved_expense_id, p_interest_account_id,
    trim(p_title), p_principal_paisa, p_monthly_installment_paisa, COALESCE(p_default_interest_paisa, 0),
    p_total_installments, p_billed_installments, COALESCE(p_start_date, CURRENT_DATE),
    p_source_entry_id, v_is_deferred, v_status, COALESCE(trim(p_notes), '')
  )
  RETURNING id INTO v_emi_id;

  RETURN v_emi_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.post_credit_card_emi_installment(
  p_emi_id uuid,
  p_client_tx_id text,
  p_entry_date date DEFAULT CURRENT_DATE,
  p_installment_paisa bigint DEFAULT NULL,
  p_interest_paisa bigint DEFAULT 0,
  p_expense_account_id uuid DEFAULT NULL,
  p_interest_account_id uuid DEFAULT NULL,
  p_description text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_user_id uuid := auth.uid();
  v_member_id uuid;
  v_role text;
  v_emi record;
  v_next_billed integer;
  v_deferred_acc_id uuid;
  v_exp_acc_id uuid;
  v_interest_acc_id uuid;
  v_exp_entry_id uuid := NULL;
  v_interest_entry_id uuid := NULL;
  v_inst_amount bigint;
  v_prior_released bigint;
  v_interest bigint;
  v_exp_desc text;
  v_int_desc text;
BEGIN
  IF v_user_id IS NULL THEN
    RAISE EXCEPTION 'NOT_AUTHENTICATED';
  END IF;

  SELECT * INTO v_emi
  FROM public.credit_card_emis
  WHERE id = p_emi_id
  FOR UPDATE;

  IF v_emi.id IS NULL THEN
    RAISE EXCEPTION 'EMI_NOT_FOUND';
  END IF;

  SELECT id, role INTO v_member_id, v_role
  FROM public.family_members
  WHERE family_id = v_emi.family_id AND user_id = v_user_id AND is_active = true;

  IF v_role IS NULL OR v_role <> 'HEAD' THEN
    RAISE EXCEPTION 'FORBIDDEN_HEAD_ONLY';
  END IF;

  IF v_emi.status <> 'ACTIVE' OR v_emi.billed_installments >= v_emi.total_installments THEN
    RAISE EXCEPTION 'EMI_ALREADY_COMPLETED';
  END IF;

  v_next_billed := v_emi.billed_installments + 1;
  v_interest := COALESCE(p_interest_paisa, 0);

  -- Model A (Deferred EMI): For converted purchases, release this month's installment
  -- from Deferred EMI (EQUITY) into the original Expense Category without touching the
  -- Credit Card liability (zero double-counting of card debt!).
  IF v_emi.is_deferred_expense THEN
    v_deferred_acc_id := public._get_or_create_deferred_emi_account(v_emi.family_id);
    v_exp_acc_id := COALESCE(p_expense_account_id, v_emi.expense_account_id);
    IF v_exp_acc_id IS NULL THEN
      SELECT id INTO v_exp_acc_id
      FROM public.accounts
      WHERE family_id = v_emi.family_id AND account_type = 'EXPENSE' AND is_archived = false
      ORDER BY created_at ASC
      LIMIT 1;
    END IF;

    IF p_installment_paisa IS NOT NULL AND p_installment_paisa > 0 THEN
      v_inst_amount := p_installment_paisa;
    ELSIF v_next_billed >= v_emi.total_installments THEN
      v_prior_released := v_emi.billed_installments * v_emi.monthly_installment_paisa;
      v_inst_amount := GREATEST(1, v_emi.principal_paisa - v_prior_released);
    ELSE
      v_inst_amount := v_emi.monthly_installment_paisa;
    END IF;

    -- Idempotency check on client_tx_id
    SELECT id INTO v_exp_entry_id
    FROM public.journal_entries
    WHERE family_id = v_emi.family_id AND client_tx_id = p_client_tx_id
    LIMIT 1;

    IF v_exp_entry_id IS NULL THEN
      v_exp_desc := COALESCE(
        NULLIF(trim(p_description), ''),
        format('EMI (%s/%s): %s', v_next_billed, v_emi.total_installments, v_emi.title)
      );

      INSERT INTO public.journal_entries (
        family_id, client_tx_id, tx_kind, status, entry_date,
        description, created_by_member_id, attributed_member_id
      )
      VALUES (
        v_emi.family_id, p_client_tx_id, 'EXPENSE', 'POSTED',
        COALESCE(p_entry_date, CURRENT_DATE), v_exp_desc, v_member_id, v_member_id
      )
      RETURNING id INTO v_exp_entry_id;

      INSERT INTO public.journal_lines (journal_entry_id, account_id, debit_paisa, credit_paisa)
      VALUES
        (v_exp_entry_id, v_exp_acc_id, v_inst_amount, 0),
        (v_exp_entry_id, v_deferred_acc_id, 0, v_inst_amount);
    END IF;
  END IF;

  -- Separate reducing-balance EMI Interest Charge (always adds to Card Liability + Interest Expense)
  IF v_interest > 0 THEN
    v_interest_acc_id := COALESCE(p_interest_account_id, v_emi.interest_account_id);
    IF v_interest_acc_id IS NULL THEN
      SELECT id INTO v_interest_acc_id
      FROM public.accounts
      WHERE family_id = v_emi.family_id AND account_type = 'EXPENSE' AND is_archived = false
        AND (name ILIKE '%সুদ%' OR name ILIKE '%চার্জ%' OR name ILIKE '%interest%' OR name ILIKE '%bank%' OR name ILIKE '%card%')
      ORDER BY created_at ASC
      LIMIT 1;
    END IF;
    IF v_interest_acc_id IS NULL THEN
      SELECT id INTO v_interest_acc_id
      FROM public.accounts
      WHERE family_id = v_emi.family_id AND account_type = 'EXPENSE' AND is_archived = false
      ORDER BY created_at ASC
      LIMIT 1;
    END IF;

    v_int_desc := format('EMI Interest (%s/%s): %s', v_next_billed, v_emi.total_installments, v_emi.title);

    v_interest_entry_id := public.post_transaction(
      p_family_id => v_emi.family_id,
      p_tx_kind => 'EXPENSE',
      p_amount_paisa => v_interest,
      p_entry_date => COALESCE(p_entry_date, CURRENT_DATE),
      p_primary_account_id => v_emi.card_account_id,
      p_secondary_account_id => v_interest_acc_id,
      p_description => v_int_desc,
      p_client_tx_id => p_client_tx_id || '_int'
    );
  END IF;

  UPDATE public.credit_card_emis
  SET
    billed_installments = v_next_billed,
    default_interest_paisa = CASE WHEN v_interest > 0 THEN v_interest ELSE default_interest_paisa END,
    expense_account_id = COALESCE(v_exp_acc_id, expense_account_id),
    interest_account_id = COALESCE(v_interest_acc_id, interest_account_id),
    status = CASE WHEN v_next_billed >= total_installments THEN 'COMPLETED' ELSE 'ACTIVE' END,
    updated_at = now()
  WHERE id = p_emi_id;

  RETURN COALESCE(v_exp_entry_id, v_interest_entry_id);
END;
$$;

-- Safeguard 2: Early Settlement RPC — closes an active EMI early, releasing any remaining
-- Deferred EMI balance into the expense category and optionally booking an early closure fee.
CREATE OR REPLACE FUNCTION public.settle_credit_card_emi_early(
  p_emi_id uuid,
  p_client_tx_id text,
  p_entry_date date DEFAULT CURRENT_DATE,
  p_early_fee_paisa bigint DEFAULT 0
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_user_id uuid := auth.uid();
  v_member_id uuid;
  v_role text;
  v_emi record;
  v_deferred_acc_id uuid;
  v_exp_acc_id uuid;
  v_fee_acc_id uuid;
  v_remaining_paisa bigint;
  v_exp_entry_id uuid := NULL;
  v_fee_entry_id uuid := NULL;
BEGIN
  IF v_user_id IS NULL THEN
    RAISE EXCEPTION 'NOT_AUTHENTICATED';
  END IF;

  SELECT * INTO v_emi
  FROM public.credit_card_emis
  WHERE id = p_emi_id
  FOR UPDATE;

  IF v_emi.id IS NULL THEN
    RAISE EXCEPTION 'EMI_NOT_FOUND';
  END IF;

  SELECT id, role INTO v_member_id, v_role
  FROM public.family_members
  WHERE family_id = v_emi.family_id AND user_id = v_user_id AND is_active = true;

  IF v_role IS NULL OR v_role <> 'HEAD' THEN
    RAISE EXCEPTION 'FORBIDDEN_HEAD_ONLY';
  END IF;

  IF v_emi.status <> 'ACTIVE' OR v_emi.billed_installments >= v_emi.total_installments THEN
    RAISE EXCEPTION 'EMI_ALREADY_COMPLETED';
  END IF;

  v_remaining_paisa := GREATEST(
    0,
    v_emi.principal_paisa - (v_emi.billed_installments * v_emi.monthly_installment_paisa)
  );

  IF v_emi.is_deferred_expense AND v_remaining_paisa > 0 THEN
    v_deferred_acc_id := public._get_or_create_deferred_emi_account(v_emi.family_id);
    v_exp_acc_id := v_emi.expense_account_id;
    IF v_exp_acc_id IS NULL THEN
      SELECT id INTO v_exp_acc_id
      FROM public.accounts
      WHERE family_id = v_emi.family_id AND account_type = 'EXPENSE' AND is_archived = false
      ORDER BY created_at ASC
      LIMIT 1;
    END IF;

    INSERT INTO public.journal_entries (
      family_id, client_tx_id, tx_kind, status, entry_date,
      description, created_by_member_id, attributed_member_id
    )
    VALUES (
      v_emi.family_id, p_client_tx_id, 'EXPENSE', 'POSTED',
      COALESCE(p_entry_date, CURRENT_DATE),
      format('EMI Early Settlement: %s', v_emi.title),
      v_member_id, v_member_id
    )
    RETURNING id INTO v_exp_entry_id;

    INSERT INTO public.journal_lines (journal_entry_id, account_id, debit_paisa, credit_paisa)
    VALUES
      (v_exp_entry_id, v_exp_acc_id, v_remaining_paisa, 0),
      (v_exp_entry_id, v_deferred_acc_id, 0, v_remaining_paisa);
  END IF;

  IF COALESCE(p_early_fee_paisa, 0) > 0 THEN
    SELECT id INTO v_fee_acc_id
    FROM public.accounts
    WHERE family_id = v_emi.family_id AND account_type = 'EXPENSE' AND is_archived = false
      AND (name ILIKE '%সুদ%' OR name ILIKE '%চার্জ%' OR name ILIKE '%interest%' OR name ILIKE '%bank%' OR name ILIKE '%card%')
    ORDER BY created_at ASC
    LIMIT 1;
    IF v_fee_acc_id IS NULL THEN
      SELECT id INTO v_fee_acc_id
      FROM public.accounts
      WHERE family_id = v_emi.family_id AND account_type = 'EXPENSE' AND is_archived = false
      ORDER BY created_at ASC
      LIMIT 1;
    END IF;

    v_fee_entry_id := public.post_transaction(
      p_family_id => v_emi.family_id,
      p_tx_kind => 'EXPENSE',
      p_amount_paisa => p_early_fee_paisa,
      p_entry_date => COALESCE(p_entry_date, CURRENT_DATE),
      p_primary_account_id => v_emi.card_account_id,
      p_secondary_account_id => v_fee_acc_id,
      p_description => format('EMI Early Settlement Fee: %s', v_emi.title),
      p_client_tx_id => p_client_tx_id || '_fee'
    );
  END IF;

  UPDATE public.credit_card_emis
  SET
    billed_installments = total_installments,
    status = 'COMPLETED',
    updated_at = now()
  WHERE id = p_emi_id;

  RETURN COALESCE(v_exp_entry_id, v_fee_entry_id);
END;
$$;

GRANT EXECUTE ON FUNCTION public.settle_credit_card_emi_early(
  uuid, text, date, bigint
) TO authenticated;

-- Backfill any existing active EMIs that were converted from a POSTED EXPENSE entry (e.g. সুমি ওভেন)
DO $$
DECLARE
  r record;
  v_def_id uuid;
  v_line record;
BEGIN
  FOR r IN
    SELECT id, family_id, source_entry_id, expense_account_id
    FROM public.credit_card_emis
    WHERE source_entry_id IS NOT NULL AND is_deferred_expense = false
  LOOP
    SELECT jl.id AS line_id, jl.account_id
    INTO v_line
    FROM public.journal_entries je
    JOIN public.journal_lines jl ON jl.journal_entry_id = je.id
    JOIN public.accounts a ON a.id = jl.account_id
    WHERE je.id = r.source_entry_id
      AND je.status = 'POSTED'
      AND je.tx_kind = 'EXPENSE'
      AND a.account_type = 'EXPENSE'
      AND jl.debit_paisa > 0
    LIMIT 1;

    IF v_line.line_id IS NOT NULL THEN
      v_def_id := public._get_or_create_deferred_emi_account(r.family_id);

      UPDATE public.journal_lines
      SET account_id = v_def_id
      WHERE id = v_line.line_id;

      UPDATE public.journal_entries
      SET tx_kind = 'TRANSFER'
      WHERE id = r.source_entry_id;

      UPDATE public.credit_card_emis
      SET is_deferred_expense = true,
          expense_account_id = COALESCE(expense_account_id, v_line.account_id),
          updated_at = now()
      WHERE id = r.id;
    END IF;
  END LOOP;
END $$;
