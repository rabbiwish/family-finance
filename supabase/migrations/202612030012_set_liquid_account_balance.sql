-- Allow revalue_asset to also set the balance of liquid accounts (CASH/BANK/MFS).
-- Such adjustments post against 'Opening Balance Equity' as OPENING_BALANCE entries.

CREATE OR REPLACE FUNCTION public.revalue_asset(
  p_account_id uuid,
  p_client_tx_id uuid,
  p_entry_date date,
  p_new_value_paisa bigint,
  p_description text DEFAULT ''
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_account            public.accounts;
  v_caller             public.family_members;
  v_existing_entry_id  uuid;
  v_current_value      bigint;
  v_delta              bigint;
  v_abs_delta          bigint;
  v_reserve_account_id uuid;
  v_entry_id           uuid;
  v_description        text;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;

  SELECT *
  INTO v_account
  FROM public.accounts AS a
  WHERE a.id = p_account_id;

  IF v_account.id IS NULL THEN
    RAISE EXCEPTION 'ACCOUNT_NOT_FOUND: Account not found';
  END IF;

  v_caller := public.current_active_member(v_account.family_id);
  IF v_caller.id IS NULL OR v_caller.role IS DISTINCT FROM 'HEAD'::public.member_role THEN
    RAISE EXCEPTION 'FORBIDDEN_HEAD_ONLY: Only active family head can revalue assets';
  END IF;

  IF p_client_tx_id IS NULL THEN
    RAISE EXCEPTION 'INVALID_INPUT: p_client_tx_id is required';
  END IF;

  SELECT je.id
  INTO v_existing_entry_id
  FROM public.journal_entries AS je
  WHERE je.family_id = v_account.family_id
    AND je.client_tx_id = p_client_tx_id;

  IF v_existing_entry_id IS NOT NULL THEN
    RETURN v_existing_entry_id;
  END IF;

  IF NOT (v_account.account_type = 'ASSET' AND v_account.subtype IN ('SAVINGS', 'FIXED_ASSET', 'CASH', 'BANK', 'MFS')) THEN
    RAISE EXCEPTION 'INVALID_REVALUATION_ACCOUNT: Only asset accounts can have their value or balance set';
  END IF;

  IF p_new_value_paisa IS NULL OR p_new_value_paisa < 0 THEN
    RAISE EXCEPTION 'INVALID_AMOUNT: New asset value must be >= 0';
  END IF;

  PERFORM public._assert_entry_date_unlocked(v_account.family_id, p_entry_date);

  -- Lock target account after families FOR SHARE to preserve lock ordering.
  SELECT *
  INTO v_account
  FROM public.accounts AS a
  WHERE a.id = p_account_id
  FOR UPDATE;

  IF v_account.is_archived THEN
    RAISE EXCEPTION 'ACCOUNT_ARCHIVED: Cannot revalue an archived account';
  END IF;

  SELECT COALESCE(SUM(jl.debit_paisa - jl.credit_paisa), 0)::bigint
  INTO v_current_value
  FROM public.journal_lines AS jl
  JOIN public.journal_entries AS je
    ON je.id = jl.journal_entry_id
  WHERE jl.account_id = p_account_id
    AND je.family_id = v_account.family_id
    AND je.status = 'POSTED'
    AND je.entry_date <= p_entry_date;

  v_delta := p_new_value_paisa - v_current_value;
  IF v_delta = 0 THEN
    RAISE EXCEPTION 'NO_VALUE_CHANGE: Asset value is already % as of %', p_new_value_paisa, p_entry_date;
  END IF;

  SELECT a.id
  INTO v_reserve_account_id
  FROM public.accounts AS a
  WHERE a.family_id = v_account.family_id
    AND a.account_type = 'EQUITY'
    AND a.subtype = 'SYSTEM_EQUITY'
    AND a.name = CASE
      WHEN v_account.subtype IN ('CASH', 'BANK', 'MFS') THEN 'Opening Balance Equity'
      ELSE 'Asset Revaluation Reserve'
    END
    AND a.is_system = true
  LIMIT 1;

  IF v_reserve_account_id IS NULL THEN
    RAISE EXCEPTION 'SYSTEM_ACCOUNT_NOT_FOUND: Asset Revaluation Reserve account not found for family';
  END IF;

  v_description := COALESCE(btrim(p_description, E' \t\r\n'), '');

  INSERT INTO public.journal_entries (
    family_id,
    client_tx_id,
    entry_date,
    tx_kind,
    description,
    created_by_member_id,
    attributed_member_id
  ) VALUES (
    v_account.family_id,
    p_client_tx_id,
    p_entry_date,
    (CASE
      WHEN v_account.subtype IN ('CASH', 'BANK', 'MFS') THEN 'OPENING_BALANCE'
      ELSE 'REVALUATION'
    END)::public.tx_kind,
    v_description,
    v_caller.id,
    COALESCE(v_account.owner_member_id, v_caller.id)
  )
  ON CONFLICT (family_id, client_tx_id) DO NOTHING
  RETURNING id INTO v_entry_id;

  IF v_entry_id IS NULL THEN
    SELECT je.id
    INTO v_existing_entry_id
    FROM public.journal_entries AS je
    WHERE je.family_id = v_account.family_id
      AND je.client_tx_id = p_client_tx_id;
    RETURN v_existing_entry_id;
  END IF;

  v_abs_delta := abs(v_delta);
  IF v_delta > 0 THEN
    INSERT INTO public.journal_lines (journal_entry_id, account_id, debit_paisa, credit_paisa)
    VALUES
      (v_entry_id, p_account_id, v_abs_delta, 0),
      (v_entry_id, v_reserve_account_id, 0, v_abs_delta);
  ELSE
    INSERT INTO public.journal_lines (journal_entry_id, account_id, debit_paisa, credit_paisa)
    VALUES
      (v_entry_id, v_reserve_account_id, v_abs_delta, 0),
      (v_entry_id, p_account_id, 0, v_abs_delta);
  END IF;

  RETURN v_entry_id;
END;
$$;
