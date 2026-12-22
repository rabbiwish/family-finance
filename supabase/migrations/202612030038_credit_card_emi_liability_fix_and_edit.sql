-- Migration 0038: Credit Card EMI Liability Fix (EMI as part of Card Liability, no double-counting) + Edit EMI RPC
-- Fixes:
-- 1. EMI principal is part of the Credit Card account's total liability (never reversed out or double-counted).
-- 2. Adds public.update_credit_card_emi so Family Head can edit any EMI plan (title, amounts, installments, default interest, notes).
-- 3. Updates public.post_credit_card_emi_installment so marking an installment billed shifts principal from Blocked EMI
--    to Regular/Current Bill without double-counting total liability, and ONLY posts a ledger entry when interest > 0.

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

  v_status := CASE WHEN p_billed_installments >= p_total_installments THEN 'COMPLETED' ELSE 'ACTIVE' END;

  INSERT INTO public.credit_card_emis (
    family_id, credit_card_id, card_account_id, expense_account_id, interest_account_id,
    title, principal_paisa, monthly_installment_paisa, default_interest_paisa,
    total_installments, billed_installments, start_date, source_entry_id, status, notes
  )
  VALUES (
    p_family_id, v_card.id, v_card.account_id, p_expense_account_id, p_interest_account_id,
    trim(p_title), p_principal_paisa, p_monthly_installment_paisa, COALESCE(p_default_interest_paisa, 0),
    p_total_installments, p_billed_installments, COALESCE(p_start_date, CURRENT_DATE),
    p_source_entry_id, v_status, COALESCE(trim(p_notes), '')
  )
  RETURNING id INTO v_emi_id;

  RETURN v_emi_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.update_credit_card_emi(
  p_emi_id uuid,
  p_title text,
  p_principal_paisa bigint,
  p_monthly_installment_paisa bigint,
  p_total_installments integer,
  p_billed_installments integer,
  p_default_interest_paisa bigint DEFAULT 0,
  p_expense_account_id uuid DEFAULT NULL,
  p_interest_account_id uuid DEFAULT NULL,
  p_notes text DEFAULT ''
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_user_id uuid := auth.uid();
  v_role text;
  v_family_id uuid;
  v_status text;
BEGIN
  IF v_user_id IS NULL THEN
    RAISE EXCEPTION 'NOT_AUTHENTICATED';
  END IF;

  SELECT family_id INTO v_family_id
  FROM public.credit_card_emis
  WHERE id = p_emi_id;

  IF v_family_id IS NULL THEN
    RAISE EXCEPTION 'EMI_NOT_FOUND';
  END IF;

  SELECT role INTO v_role
  FROM public.family_members
  WHERE family_id = v_family_id AND user_id = v_user_id AND is_active = true;

  IF v_role IS NULL OR v_role <> 'HEAD' THEN
    RAISE EXCEPTION 'FORBIDDEN_HEAD_ONLY';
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

  v_status := CASE WHEN p_billed_installments >= p_total_installments THEN 'COMPLETED' ELSE 'ACTIVE' END;

  UPDATE public.credit_card_emis
  SET
    title = trim(p_title),
    principal_paisa = p_principal_paisa,
    monthly_installment_paisa = p_monthly_installment_paisa,
    total_installments = p_total_installments,
    billed_installments = p_billed_installments,
    default_interest_paisa = COALESCE(p_default_interest_paisa, 0),
    expense_account_id = COALESCE(p_expense_account_id, expense_account_id),
    interest_account_id = COALESCE(p_interest_account_id, interest_account_id),
    notes = COALESCE(trim(p_notes), ''),
    status = v_status,
    updated_at = now()
  WHERE id = p_emi_id;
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
  v_role text;
  v_emi record;
  v_next_billed integer;
  v_interest_acc_id uuid;
  v_interest_entry_id uuid := NULL;
  v_int_desc text;
  v_interest bigint;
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

  SELECT role INTO v_role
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

  -- Principal is already part of the Credit Card account's total liability.
  -- Marking an installment billed moves that principal from Blocked EMI into Regular/Current Bill
  -- without double-counting liability. Only new EMI Interest Charge posts to the ledger.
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

    v_int_desc := COALESCE(
      NULLIF(trim(p_description), ''),
      format('EMI Interest (%s/%s): %s', v_next_billed, v_emi.total_installments, v_emi.title)
    );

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
    interest_account_id = COALESCE(v_interest_acc_id, interest_account_id),
    status = CASE WHEN v_next_billed >= total_installments THEN 'COMPLETED' ELSE 'ACTIVE' END,
    updated_at = now()
  WHERE id = p_emi_id;

  RETURN v_interest_entry_id;
END;
$$;

GRANT EXECUTE ON FUNCTION public.update_credit_card_emi(
  uuid, text, bigint, bigint, integer, integer, bigint, uuid, uuid, text
) TO authenticated;
