-- Double-entry ledger posting, account management, void/replace, asset revaluation,
-- and sequential month-lock RPCs.
-- Builds on 202612030001_core_schema_and_rls.sql and 202612030002_onboarding_rpcs.sql.

-- ---------------------------------------------------------------------------
-- 1. Internal Helpers (not callable by clients)
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public._assert_entry_date_unlocked(
  p_family_id uuid,
  p_entry_date date
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_max_locked_end date;
BEGIN
  IF p_family_id IS NULL OR p_entry_date IS NULL THEN
    RAISE EXCEPTION 'INVALID_INPUT: p_family_id and p_entry_date are required';
  END IF;

  -- Coordinate with toggle_month_lock (which takes FOR UPDATE on families).
  PERFORM 1
  FROM public.families AS f
  WHERE f.id = p_family_id
  FOR SHARE;

  SELECT max(ml.month_end_date)
  INTO v_max_locked_end
  FROM public.monthly_locks AS ml
  WHERE ml.family_id = p_family_id;

  IF v_max_locked_end IS NOT NULL AND p_entry_date <= v_max_locked_end THEN
    RAISE EXCEPTION 'MONTH_LOCKED: Entry date % is on or before locked month end %',
      p_entry_date, v_max_locked_end;
  END IF;
END;
$$;

REVOKE ALL ON FUNCTION public._assert_entry_date_unlocked(uuid, date) FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public._post_transaction_internal(
  p_caller public.family_members,
  p_family_id uuid,
  p_client_tx_id uuid,
  p_entry_date date,
  p_tx_kind public.tx_kind,
  p_amount_paisa bigint,
  p_from_account_id uuid,
  p_to_account_id uuid,
  p_description text DEFAULT '',
  p_interest_paisa bigint DEFAULT 0,
  p_interest_expense_account_id uuid DEFAULT NULL,
  p_attributed_member_id uuid DEFAULT NULL,
  p_replaces_entry_id uuid DEFAULT NULL,
  p_allow_idempotent boolean DEFAULT true
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_existing_entry_id    uuid;
  v_from_acc             public.accounts;
  v_to_acc               public.accounts;
  v_interest_acc         public.accounts;
  v_attributed_member_id uuid;
  v_transfer_subtype     public.transfer_subtype;
  v_entry_id             uuid;
  v_description          text;
  v_lock_ids             uuid[];
  v_from_is_liquid       boolean;
  v_to_is_liquid         boolean;
BEGIN
  IF p_caller.id IS NULL OR p_caller.family_id IS DISTINCT FROM p_family_id THEN
    RAISE EXCEPTION 'FORBIDDEN_NOT_MEMBER: Caller is not an active member of this family';
  END IF;

  IF p_client_tx_id IS NULL THEN
    RAISE EXCEPTION 'INVALID_INPUT: p_client_tx_id is required';
  END IF;

  -- Idempotency check before lock/validation so safe retries always return original entry id.
  SELECT je.id
  INTO v_existing_entry_id
  FROM public.journal_entries AS je
  WHERE je.family_id = p_family_id
    AND je.client_tx_id = p_client_tx_id;

  IF v_existing_entry_id IS NOT NULL THEN
    IF p_allow_idempotent THEN
      RETURN v_existing_entry_id;
    END IF;
    RAISE EXCEPTION 'DUPLICATE_CLIENT_TX_ID: client_tx_id % already exists in this family', p_client_tx_id;
  END IF;

  IF p_entry_date IS NULL OR p_tx_kind IS NULL OR p_from_account_id IS NULL OR p_to_account_id IS NULL THEN
    RAISE EXCEPTION 'INVALID_INPUT: entry_date, tx_kind, from_account_id, and to_account_id are required';
  END IF;

  IF p_tx_kind IN ('OPENING_BALANCE', 'REVALUATION') THEN
    RAISE EXCEPTION 'USE_DEDICATED_RPC: tx_kind % must use its dedicated RPC', p_tx_kind;
  END IF;

  IF p_amount_paisa IS NULL OR p_amount_paisa <= 0 THEN
    RAISE EXCEPTION 'INVALID_AMOUNT: p_amount_paisa must be greater than 0';
  END IF;

  IF p_interest_paisa IS NULL OR p_interest_paisa < 0 THEN
    RAISE EXCEPTION 'INVALID_AMOUNT: p_interest_paisa must be >= 0';
  END IF;

  IF p_tx_kind <> 'LOAN_REPAYMENT' AND p_interest_paisa > 0 THEN
    RAISE EXCEPTION 'INVALID_AMOUNT: p_interest_paisa is only valid for LOAN_REPAYMENT';
  END IF;

  IF p_from_account_id = p_to_account_id THEN
    RAISE EXCEPTION 'SAME_ACCOUNT: Source and destination accounts must be different';
  END IF;

  -- Enforce sequential month lock before reading/locking accounts.
  PERFORM public._assert_entry_date_unlocked(p_family_id, p_entry_date);

  -- Lock involved accounts in ascending UUID order to prevent deadlocks with update_account.
  v_lock_ids := ARRAY[p_from_account_id, p_to_account_id];
  IF p_tx_kind = 'LOAN_REPAYMENT' AND p_interest_paisa > 0 THEN
    IF p_interest_expense_account_id IS NULL THEN
      RAISE EXCEPTION 'INVALID_INPUT: p_interest_expense_account_id is required when p_interest_paisa > 0';
    END IF;
    v_lock_ids := array_append(v_lock_ids, p_interest_expense_account_id);
  END IF;

  PERFORM 1
  FROM public.accounts AS a
  WHERE a.id = ANY(v_lock_ids)
  ORDER BY a.id
  FOR SHARE;

  -- Cross-family and archived account checks (Review Focus #1).
  SELECT * INTO v_from_acc FROM public.accounts WHERE id = p_from_account_id;
  IF v_from_acc.id IS NULL OR v_from_acc.family_id IS DISTINCT FROM p_family_id THEN
    RAISE EXCEPTION 'ACCOUNT_NOT_IN_FAMILY: Source account does not belong to this family';
  END IF;
  IF v_from_acc.is_archived THEN
    RAISE EXCEPTION 'ACCOUNT_ARCHIVED: Source account is archived';
  END IF;

  SELECT * INTO v_to_acc FROM public.accounts WHERE id = p_to_account_id;
  IF v_to_acc.id IS NULL OR v_to_acc.family_id IS DISTINCT FROM p_family_id THEN
    RAISE EXCEPTION 'ACCOUNT_NOT_IN_FAMILY: Destination account does not belong to this family';
  END IF;
  IF v_to_acc.is_archived THEN
    RAISE EXCEPTION 'ACCOUNT_ARCHIVED: Destination account is archived';
  END IF;

  IF p_tx_kind = 'LOAN_REPAYMENT' AND p_interest_paisa > 0 THEN
    SELECT * INTO v_interest_acc FROM public.accounts WHERE id = p_interest_expense_account_id;
    IF v_interest_acc.id IS NULL OR v_interest_acc.family_id IS DISTINCT FROM p_family_id THEN
      RAISE EXCEPTION 'ACCOUNT_NOT_IN_FAMILY: Interest expense account does not belong to this family';
    END IF;
    IF v_interest_acc.is_archived THEN
      RAISE EXCEPTION 'ACCOUNT_ARCHIVED: Interest expense account is archived';
    END IF;
  END IF;

  -- Validate attributed_member_id based on caller role.
  IF p_caller.role = 'MEMBER' THEN
    IF p_attributed_member_id IS NOT NULL AND p_attributed_member_id <> p_caller.id THEN
      RAISE EXCEPTION 'FORBIDDEN_ATTRIBUTION: Members cannot attribute entries to another member';
    END IF;
    v_attributed_member_id := p_caller.id;
  ELSE
    v_attributed_member_id := COALESCE(p_attributed_member_id, p_caller.id);
    IF NOT EXISTS (
      SELECT 1
      FROM public.family_members AS fm
      WHERE fm.id = v_attributed_member_id
        AND fm.family_id = p_family_id
    ) THEN
      RAISE EXCEPTION 'INVALID_ATTRIBUTED_MEMBER: Attributed member does not belong to this family';
    END IF;
  END IF;

  -- Validate tx_kind account pairings, role authorization, and derive transfer_subtype.
  v_from_is_liquid := (v_from_acc.account_type = 'ASSET' AND v_from_acc.subtype IN ('CASH', 'BANK', 'MFS'));
  v_to_is_liquid   := (v_to_acc.account_type = 'ASSET' AND v_to_acc.subtype IN ('CASH', 'BANK', 'MFS'));
  v_transfer_subtype := NULL;

  IF p_tx_kind = 'INCOME' THEN
    IF NOT (v_from_acc.account_type = 'INCOME' AND v_from_acc.subtype = 'CATEGORY' AND v_to_is_liquid) THEN
      RAISE EXCEPTION 'INVALID_ACCOUNT_PAIRING: INCOME requires from=INCOME(CATEGORY) and to=liquid ASSET';
    END IF;
    IF p_caller.role = 'MEMBER' AND (v_to_acc.owner_member_id IS NOT NULL AND v_to_acc.owner_member_id <> p_caller.id) THEN
      RAISE EXCEPTION 'FORBIDDEN_ACCOUNT_OR_TX: Members can only record income into own or joint liquid accounts';
    END IF;

  ELSIF p_tx_kind = 'EXPENSE' THEN
    IF NOT (
      (v_from_is_liquid OR (v_from_acc.account_type = 'LIABILITY' AND v_from_acc.subtype = 'CREDIT_CARD'))
      AND v_to_acc.account_type = 'EXPENSE'
      AND v_to_acc.subtype = 'CATEGORY'
    ) THEN
      RAISE EXCEPTION 'INVALID_ACCOUNT_PAIRING: EXPENSE requires from=liquid ASSET or CREDIT_CARD and to=EXPENSE(CATEGORY)';
    END IF;
    IF p_caller.role = 'MEMBER' THEN
      IF NOT v_from_is_liquid OR (v_from_acc.owner_member_id IS NOT NULL AND v_from_acc.owner_member_id <> p_caller.id) THEN
        RAISE EXCEPTION 'FORBIDDEN_ACCOUNT_OR_TX: Members can only record expenses from own or joint liquid accounts';
      END IF;
    END IF;

  ELSIF p_tx_kind = 'TRANSFER' THEN
    IF v_from_is_liquid AND v_to_acc.account_type = 'LIABILITY' AND v_to_acc.subtype = 'CREDIT_CARD' THEN
      v_transfer_subtype := 'CREDIT_CARD_PAYMENT';
      IF p_caller.role <> 'HEAD' THEN
        RAISE EXCEPTION 'FORBIDDEN_ACCOUNT_OR_TX: Only family head can post credit card payments';
      END IF;

    ELSIF (v_from_is_liquid AND v_to_acc.account_type = 'ASSET' AND v_to_acc.subtype = 'SAVINGS')
       OR (v_from_acc.account_type = 'ASSET' AND v_from_acc.subtype = 'SAVINGS' AND v_to_is_liquid) THEN
      v_transfer_subtype := 'SAVINGS_CONTRIBUTION';
      IF p_caller.role <> 'HEAD' THEN
        RAISE EXCEPTION 'FORBIDDEN_ACCOUNT_OR_TX: Only family head can post savings contributions or maturity returns';
      END IF;

    ELSIF (v_from_is_liquid AND v_to_acc.account_type = 'ASSET' AND v_to_acc.subtype = 'FIXED_ASSET')
       OR (v_from_acc.account_type = 'ASSET' AND v_from_acc.subtype = 'FIXED_ASSET' AND v_to_is_liquid) THEN
      v_transfer_subtype := 'ASSET_PURCHASE';
      IF p_caller.role <> 'HEAD' THEN
        RAISE EXCEPTION 'FORBIDDEN_ACCOUNT_OR_TX: Only family head can post fixed asset purchases or disposals';
      END IF;

    ELSIF v_from_is_liquid AND v_to_is_liquid THEN
      IF v_from_acc.owner_member_id IS NOT DISTINCT FROM v_to_acc.owner_member_id THEN
        v_transfer_subtype := 'SELF_TRANSFER';
      ELSE
        v_transfer_subtype := 'MEMBER_TRANSFER';
      END IF;
      IF p_caller.role = 'MEMBER' AND (v_from_acc.owner_member_id IS NOT NULL AND v_from_acc.owner_member_id <> p_caller.id) THEN
        RAISE EXCEPTION 'FORBIDDEN_ACCOUNT_OR_TX: Members can only transfer from own or joint liquid accounts';
      END IF;

    ELSE
      RAISE EXCEPTION 'INVALID_ACCOUNT_PAIRING: Unsupported account pairing for TRANSFER';
    END IF;

  ELSIF p_tx_kind = 'LOAN_BORROW' THEN
    IF p_caller.role <> 'HEAD' THEN
      RAISE EXCEPTION 'FORBIDDEN_ACCOUNT_OR_TX: Only family head can record loan borrowings';
    END IF;
    IF NOT (v_from_acc.account_type = 'LIABILITY' AND v_from_acc.subtype = 'LOAN' AND v_to_is_liquid) THEN
      RAISE EXCEPTION 'INVALID_ACCOUNT_PAIRING: LOAN_BORROW requires from=LIABILITY(LOAN) and to=liquid ASSET';
    END IF;

  ELSIF p_tx_kind = 'LOAN_REPAYMENT' THEN
    IF p_caller.role <> 'HEAD' THEN
      RAISE EXCEPTION 'FORBIDDEN_ACCOUNT_OR_TX: Only family head can record loan repayments';
    END IF;
    IF NOT (v_from_is_liquid AND v_to_acc.account_type = 'LIABILITY' AND v_to_acc.subtype = 'LOAN') THEN
      RAISE EXCEPTION 'INVALID_ACCOUNT_PAIRING: LOAN_REPAYMENT requires from=liquid ASSET and to=LIABILITY(LOAN)';
    END IF;
    IF p_interest_paisa > 0 AND NOT (v_interest_acc.account_type = 'EXPENSE' AND v_interest_acc.subtype = 'CATEGORY') THEN
      RAISE EXCEPTION 'INVALID_ACCOUNT_PAIRING: Interest account must be an EXPENSE(CATEGORY) account';
    END IF;
  END IF;

  v_description := COALESCE(btrim(p_description, E' \t\r\n'), '');

  INSERT INTO public.journal_entries (
    family_id,
    client_tx_id,
    entry_date,
    tx_kind,
    transfer_subtype,
    description,
    created_by_member_id,
    attributed_member_id,
    replaces_entry_id
  ) VALUES (
    p_family_id,
    p_client_tx_id,
    p_entry_date,
    p_tx_kind,
    v_transfer_subtype,
    v_description,
    p_caller.id,
    v_attributed_member_id,
    p_replaces_entry_id
  )
  ON CONFLICT (family_id, client_tx_id) DO NOTHING
  RETURNING id INTO v_entry_id;

  -- Handle concurrent identical client_tx_id submission cleanly without duplicating lines.
  IF v_entry_id IS NULL THEN
    SELECT je.id
    INTO v_existing_entry_id
    FROM public.journal_entries AS je
    WHERE je.family_id = p_family_id
      AND je.client_tx_id = p_client_tx_id;

    IF p_allow_idempotent AND v_existing_entry_id IS NOT NULL THEN
      RETURN v_existing_entry_id;
    END IF;
    RAISE EXCEPTION 'DUPLICATE_CLIENT_TX_ID: client_tx_id % already exists in this family', p_client_tx_id;
  END IF;

  IF p_tx_kind = 'LOAN_REPAYMENT' THEN
    IF p_interest_paisa > 0 THEN
      INSERT INTO public.journal_lines (journal_entry_id, account_id, debit_paisa, credit_paisa)
      VALUES
        (v_entry_id, p_to_account_id, p_amount_paisa, 0),
        (v_entry_id, p_interest_expense_account_id, p_interest_paisa, 0),
        (v_entry_id, p_from_account_id, 0, p_amount_paisa + p_interest_paisa);
    ELSE
      INSERT INTO public.journal_lines (journal_entry_id, account_id, debit_paisa, credit_paisa)
      VALUES
        (v_entry_id, p_to_account_id, p_amount_paisa, 0),
        (v_entry_id, p_from_account_id, 0, p_amount_paisa);
    END IF;
  ELSE
    INSERT INTO public.journal_lines (journal_entry_id, account_id, debit_paisa, credit_paisa)
    VALUES
      (v_entry_id, p_to_account_id, p_amount_paisa, 0),
      (v_entry_id, p_from_account_id, 0, p_amount_paisa);
  END IF;

  RETURN v_entry_id;
END;
$$;

REVOKE ALL ON FUNCTION public._post_transaction_internal(
  public.family_members, uuid, uuid, date, public.tx_kind, bigint, uuid, uuid, text, bigint, uuid, uuid, uuid, boolean
) FROM PUBLIC, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 2. create_account
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.create_account(
  p_family_id uuid,
  p_name text,
  p_account_type public.account_type,
  p_subtype public.account_subtype,
  p_owner_member_id uuid DEFAULT NULL,
  p_opening_balance_paisa bigint DEFAULT 0,
  p_opening_date date DEFAULT CURRENT_DATE,
  p_client_tx_id uuid DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_caller            public.family_members;
  v_name              text;
  v_opening_date      date;
  v_account_id        uuid;
  v_opening_equity_id uuid;
  v_entry_id          uuid;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;

  IF p_family_id IS NULL THEN
    RAISE EXCEPTION 'INVALID_INPUT: p_family_id is required';
  END IF;

  v_caller := public.current_active_member(p_family_id);
  IF v_caller.id IS NULL OR v_caller.role IS DISTINCT FROM 'HEAD'::public.member_role THEN
    RAISE EXCEPTION 'FORBIDDEN_HEAD_ONLY: Only active family head can create accounts';
  END IF;

  IF p_account_type IS NULL OR p_subtype IS NULL THEN
    RAISE EXCEPTION 'INVALID_ACCOUNT_TYPE: Account type and subtype are required';
  END IF;

  IF p_account_type = 'EQUITY' OR p_subtype = 'SYSTEM_EQUITY' THEN
    RAISE EXCEPTION 'INVALID_ACCOUNT_TYPE: System equity accounts cannot be created by clients';
  END IF;

  IF NOT (
    (p_account_type = 'ASSET' AND p_subtype IN ('CASH', 'BANK', 'MFS', 'SAVINGS', 'FIXED_ASSET'))
    OR (p_account_type = 'LIABILITY' AND p_subtype IN ('LOAN', 'CREDIT_CARD'))
    OR (p_account_type IN ('INCOME', 'EXPENSE') AND p_subtype = 'CATEGORY')
  ) THEN
    RAISE EXCEPTION 'INVALID_ACCOUNT_TYPE: Invalid account_type (%) and subtype (%) combination',
      p_account_type, p_subtype;
  END IF;

  v_name := btrim(p_name, E' \t\r\n');
  IF v_name IS NULL OR v_name = '' THEN
    RAISE EXCEPTION 'INVALID_INPUT: Account name must be non-blank';
  END IF;

  IF p_opening_balance_paisa IS NULL OR p_opening_balance_paisa < 0 THEN
    RAISE EXCEPTION 'INVALID_AMOUNT: Opening balance must be >= 0';
  END IF;

  IF p_owner_member_id IS NOT NULL THEN
    IF NOT EXISTS (
      SELECT 1
      FROM public.family_members AS fm
      WHERE fm.id = p_owner_member_id
        AND fm.family_id = p_family_id
    ) THEN
      RAISE EXCEPTION 'INVALID_OWNER_MEMBER: Owner member does not belong to this family';
    END IF;
  END IF;

  IF p_opening_balance_paisa > 0 THEN
    IF p_account_type NOT IN ('ASSET', 'LIABILITY') THEN
      RAISE EXCEPTION 'OPENING_BALANCE_NOT_ALLOWED: Opening balance is only allowed for ASSET or LIABILITY accounts';
    END IF;

    v_opening_date := COALESCE(p_opening_date, CURRENT_DATE);
    PERFORM public._assert_entry_date_unlocked(p_family_id, v_opening_date);

    SELECT a.id
    INTO v_opening_equity_id
    FROM public.accounts AS a
    WHERE a.family_id = p_family_id
      AND a.account_type = 'EQUITY'
      AND a.subtype = 'SYSTEM_EQUITY'
      AND a.name = 'Opening Balance Equity'
      AND a.is_system = true
    LIMIT 1;

    IF v_opening_equity_id IS NULL THEN
      RAISE EXCEPTION 'SYSTEM_ACCOUNT_NOT_FOUND: Opening Balance Equity account not found for family';
    END IF;
  END IF;

  INSERT INTO public.accounts (
    family_id,
    name,
    account_type,
    subtype,
    owner_member_id,
    is_system
  ) VALUES (
    p_family_id,
    v_name,
    p_account_type,
    p_subtype,
    p_owner_member_id,
    false
  )
  RETURNING id INTO v_account_id;

  IF p_opening_balance_paisa > 0 THEN
    INSERT INTO public.journal_entries (
      family_id,
      client_tx_id,
      entry_date,
      tx_kind,
      description,
      created_by_member_id,
      attributed_member_id
    ) VALUES (
      p_family_id,
      COALESCE(p_client_tx_id, gen_random_uuid()),
      v_opening_date,
      'OPENING_BALANCE',
      'Opening balance: ' || v_name,
      v_caller.id,
      COALESCE(p_owner_member_id, v_caller.id)
    )
    RETURNING id INTO v_entry_id;

    IF p_account_type = 'ASSET' THEN
      INSERT INTO public.journal_lines (journal_entry_id, account_id, debit_paisa, credit_paisa)
      VALUES
        (v_entry_id, v_account_id, p_opening_balance_paisa, 0),
        (v_entry_id, v_opening_equity_id, 0, p_opening_balance_paisa);
    ELSE
      INSERT INTO public.journal_lines (journal_entry_id, account_id, debit_paisa, credit_paisa)
      VALUES
        (v_entry_id, v_opening_equity_id, p_opening_balance_paisa, 0),
        (v_entry_id, v_account_id, 0, p_opening_balance_paisa);
    END IF;
  END IF;

  RETURN v_account_id;
END;
$$;

REVOKE ALL ON FUNCTION public.create_account(
  uuid, text, public.account_type, public.account_subtype, uuid, bigint, date, uuid
) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.create_account(
  uuid, text, public.account_type, public.account_subtype, uuid, bigint, date, uuid
) TO authenticated;

-- ---------------------------------------------------------------------------
-- 3. update_account
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.update_account(
  p_account_id uuid,
  p_name text,
  p_is_archived boolean
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_account public.accounts;
  v_caller  public.family_members;
  v_name    text;
  v_balance numeric;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;

  SELECT *
  INTO v_account
  FROM public.accounts AS a
  WHERE a.id = p_account_id
  FOR UPDATE;

  IF v_account.id IS NULL THEN
    RAISE EXCEPTION 'ACCOUNT_NOT_FOUND: Account not found';
  END IF;

  v_caller := public.current_active_member(v_account.family_id);
  IF v_caller.id IS NULL OR v_caller.role IS DISTINCT FROM 'HEAD'::public.member_role THEN
    RAISE EXCEPTION 'FORBIDDEN_HEAD_ONLY: Only active family head can update accounts';
  END IF;

  v_name := btrim(p_name, E' \t\r\n');
  IF v_name IS NULL OR v_name = '' THEN
    RAISE EXCEPTION 'INVALID_INPUT: Account name must be non-blank';
  END IF;

  IF p_is_archived IS NULL THEN
    RAISE EXCEPTION 'INVALID_INPUT: p_is_archived must not be null';
  END IF;

  IF p_is_archived AND v_account.is_system THEN
    RAISE EXCEPTION 'CANNOT_ARCHIVE_SYSTEM_ACCOUNT: System equity accounts cannot be archived';
  END IF;

  IF v_account.is_system AND v_name <> v_account.name THEN
    RAISE EXCEPTION 'CANNOT_RENAME_SYSTEM_ACCOUNT: System equity accounts cannot be renamed';
  END IF;

  IF p_is_archived AND v_account.account_type IN ('ASSET', 'LIABILITY') THEN
    SELECT COALESCE(
      SUM(
        CASE
          WHEN v_account.account_type = 'ASSET' THEN jl.debit_paisa - jl.credit_paisa
          ELSE jl.credit_paisa - jl.debit_paisa
        END
      ),
      0
    )
    INTO v_balance
    FROM public.journal_lines AS jl
    JOIN public.journal_entries AS je
      ON je.id = jl.journal_entry_id
    WHERE jl.account_id = v_account.id
      AND je.status = 'POSTED';

    IF v_balance <> 0 THEN
      RAISE EXCEPTION 'CANNOT_ARCHIVE_NONZERO_ACCOUNT: Cannot archive account with non-zero balance (%)', v_balance;
    END IF;
  END IF;

  UPDATE public.accounts
  SET
    name = v_name,
    is_archived = p_is_archived
  WHERE id = p_account_id;
END;
$$;

REVOKE ALL ON FUNCTION public.update_account(uuid, text, boolean) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.update_account(uuid, text, boolean) TO authenticated;

-- ---------------------------------------------------------------------------
-- 4. post_transaction
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.post_transaction(
  p_family_id uuid,
  p_client_tx_id uuid,
  p_entry_date date,
  p_tx_kind public.tx_kind,
  p_amount_paisa bigint,
  p_from_account_id uuid,
  p_to_account_id uuid,
  p_description text DEFAULT '',
  p_interest_paisa bigint DEFAULT 0,
  p_interest_expense_account_id uuid DEFAULT NULL,
  p_attributed_member_id uuid DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_caller public.family_members;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;

  IF p_family_id IS NULL THEN
    RAISE EXCEPTION 'INVALID_INPUT: p_family_id is required';
  END IF;

  v_caller := public.current_active_member(p_family_id);
  IF v_caller.id IS NULL THEN
    RAISE EXCEPTION 'FORBIDDEN_NOT_MEMBER: User is not an active member of this family';
  END IF;

  RETURN public._post_transaction_internal(
    p_caller => v_caller,
    p_family_id => p_family_id,
    p_client_tx_id => p_client_tx_id,
    p_entry_date => p_entry_date,
    p_tx_kind => p_tx_kind,
    p_amount_paisa => p_amount_paisa,
    p_from_account_id => p_from_account_id,
    p_to_account_id => p_to_account_id,
    p_description => p_description,
    p_interest_paisa => p_interest_paisa,
    p_interest_expense_account_id => p_interest_expense_account_id,
    p_attributed_member_id => p_attributed_member_id,
    p_replaces_entry_id => NULL,
    p_allow_idempotent => true
  );
END;
$$;

REVOKE ALL ON FUNCTION public.post_transaction(
  uuid, uuid, date, public.tx_kind, bigint, uuid, uuid, text, bigint, uuid, uuid
) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.post_transaction(
  uuid, uuid, date, public.tx_kind, bigint, uuid, uuid, text, bigint, uuid, uuid
) TO authenticated;

-- ---------------------------------------------------------------------------
-- 5. void_or_replace_transaction
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.void_or_replace_transaction(
  p_entry_id uuid,
  p_new_client_tx_id uuid DEFAULT NULL,
  p_replacement jsonb DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_existing                 public.journal_entries;
  v_caller                   public.family_members;
  v_new_entry_id             uuid;
  v_new_client_tx_id         uuid;
  v_rep_entry_date           date;
  v_rep_tx_kind              public.tx_kind;
  v_rep_amount_paisa         bigint;
  v_rep_from_account_id      uuid;
  v_rep_to_account_id        uuid;
  v_rep_description          text;
  v_rep_interest_paisa       bigint;
  v_rep_interest_account_id  uuid;
  v_rep_attributed_member_id uuid;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;

  IF p_entry_id IS NULL THEN
    RAISE EXCEPTION 'INVALID_INPUT: p_entry_id is required';
  END IF;

  SELECT *
  INTO v_existing
  FROM public.journal_entries AS je
  WHERE je.id = p_entry_id
  FOR UPDATE;

  IF v_existing.id IS NULL THEN
    RAISE EXCEPTION 'ENTRY_NOT_FOUND: Journal entry not found';
  END IF;

  v_caller := public.current_active_member(v_existing.family_id);
  IF v_caller.id IS NULL THEN
    RAISE EXCEPTION 'FORBIDDEN_NOT_MEMBER: User is not an active member of this family';
  END IF;

  IF v_existing.status = 'VOIDED' THEN
    RAISE EXCEPTION 'ALREADY_VOIDED: Journal entry is already voided';
  END IF;

  -- Enforce sequential month lock on the existing entry being voided/replaced.
  PERFORM public._assert_entry_date_unlocked(v_existing.family_id, v_existing.entry_date);

  IF v_caller.role = 'MEMBER' THEN
    IF v_existing.created_by_member_id <> v_caller.id THEN
      RAISE EXCEPTION 'FORBIDDEN_OTHER_MEMBER_ENTRY: Members can only void or replace their own entries';
    END IF;
    IF now() - v_existing.created_at > interval '24 hours' THEN
      RAISE EXCEPTION 'EDIT_WINDOW_EXPIRED: Members can only void or replace entries within 24 hours of creation';
    END IF;
  END IF;

  UPDATE public.journal_entries
  SET
    status = 'VOIDED',
    voided_by_member_id = v_caller.id,
    voided_at = now()
  WHERE id = p_entry_id;

  IF p_replacement IS NULL OR jsonb_typeof(p_replacement) = 'null' THEN
    RETURN p_entry_id;
  END IF;

  IF jsonb_typeof(p_replacement) <> 'object' THEN
    RAISE EXCEPTION 'INVALID_INPUT: p_replacement must be a JSON object';
  END IF;

  v_new_client_tx_id := COALESCE(
    p_new_client_tx_id,
    NULLIF(btrim(p_replacement->>'client_tx_id', E' \t\r\n'), '')::uuid,
    gen_random_uuid()
  );
  v_rep_entry_date := COALESCE(
    NULLIF(btrim(p_replacement->>'entry_date', E' \t\r\n'), '')::date,
    v_existing.entry_date
  );
  v_rep_tx_kind := COALESCE(
    NULLIF(btrim(p_replacement->>'tx_kind', E' \t\r\n'), '')::public.tx_kind,
    v_existing.tx_kind
  );
  v_rep_amount_paisa := NULLIF(btrim(p_replacement->>'amount_paisa', E' \t\r\n'), '')::bigint;
  v_rep_from_account_id := NULLIF(btrim(p_replacement->>'from_account_id', E' \t\r\n'), '')::uuid;
  v_rep_to_account_id := NULLIF(btrim(p_replacement->>'to_account_id', E' \t\r\n'), '')::uuid;
  v_rep_description := COALESCE(p_replacement->>'description', '');
  v_rep_interest_paisa := COALESCE(
    NULLIF(btrim(p_replacement->>'interest_paisa', E' \t\r\n'), '')::bigint,
    0
  );
  v_rep_interest_account_id := NULLIF(btrim(p_replacement->>'interest_expense_account_id', E' \t\r\n'), '')::uuid;

  IF v_caller.role = 'MEMBER' THEN
    v_rep_attributed_member_id := COALESCE(
      NULLIF(btrim(p_replacement->>'attributed_member_id', E' \t\r\n'), '')::uuid,
      v_caller.id
    );
  ELSE
    v_rep_attributed_member_id := COALESCE(
      NULLIF(btrim(p_replacement->>'attributed_member_id', E' \t\r\n'), '')::uuid,
      v_existing.attributed_member_id
    );
  END IF;

  v_new_entry_id := public._post_transaction_internal(
    p_caller => v_caller,
    p_family_id => v_existing.family_id,
    p_client_tx_id => v_new_client_tx_id,
    p_entry_date => v_rep_entry_date,
    p_tx_kind => v_rep_tx_kind,
    p_amount_paisa => v_rep_amount_paisa,
    p_from_account_id => v_rep_from_account_id,
    p_to_account_id => v_rep_to_account_id,
    p_description => v_rep_description,
    p_interest_paisa => v_rep_interest_paisa,
    p_interest_expense_account_id => v_rep_interest_account_id,
    p_attributed_member_id => v_rep_attributed_member_id,
    p_replaces_entry_id => p_entry_id,
    p_allow_idempotent => false
  );

  RETURN v_new_entry_id;
END;
$$;

REVOKE ALL ON FUNCTION public.void_or_replace_transaction(uuid, uuid, jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.void_or_replace_transaction(uuid, uuid, jsonb) TO authenticated;

-- ---------------------------------------------------------------------------
-- 6. revalue_asset
-- ---------------------------------------------------------------------------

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

  IF NOT (v_account.account_type = 'ASSET' AND v_account.subtype IN ('SAVINGS', 'FIXED_ASSET')) THEN
    RAISE EXCEPTION 'INVALID_REVALUATION_ACCOUNT: Only SAVINGS or FIXED_ASSET accounts can be revalued';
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
    AND a.name = 'Asset Revaluation Reserve'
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
    'REVALUATION',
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

REVOKE ALL ON FUNCTION public.revalue_asset(uuid, uuid, date, bigint, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.revalue_asset(uuid, uuid, date, bigint, text) TO authenticated;

-- ---------------------------------------------------------------------------
-- 7. toggle_month_lock
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.toggle_month_lock(
  p_family_id uuid,
  p_year_month text,
  p_lock boolean
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_caller        public.family_members;
  v_month_start   date;
  v_month_end     date;
  v_latest_locked text;
  v_expected_next text;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;

  IF p_family_id IS NULL OR p_lock IS NULL THEN
    RAISE EXCEPTION 'INVALID_INPUT: p_family_id and p_lock are required';
  END IF;

  v_caller := public.current_active_member(p_family_id);
  IF v_caller.id IS NULL OR v_caller.role IS DISTINCT FROM 'HEAD'::public.member_role THEN
    RAISE EXCEPTION 'FORBIDDEN_HEAD_ONLY: Only active family head can toggle month locks';
  END IF;

  IF p_year_month IS NULL
    OR length(p_year_month) <> 7
    OR p_year_month !~ '^\d{4}-(0[1-9]|1[0-2])$' THEN
    RAISE EXCEPTION 'INVALID_YEAR_MONTH: year_month must match YYYY-MM';
  END IF;

  -- Serialize lock mutations against concurrent ledger writes and lock toggles.
  PERFORM 1
  FROM public.families AS f
  WHERE f.id = p_family_id
  FOR UPDATE;

  v_month_start := to_date(p_year_month || '-01', 'YYYY-MM-DD');
  v_month_end   := (v_month_start + interval '1 month' - interval '1 day')::date;

  IF p_lock THEN
    IF EXISTS (
      SELECT 1
      FROM public.monthly_locks AS ml
      WHERE ml.family_id = p_family_id
        AND ml.year_month = p_year_month
    ) THEN
      RETURN;
    END IF;

    SELECT max(ml.year_month)
    INTO v_latest_locked
    FROM public.monthly_locks AS ml
    WHERE ml.family_id = p_family_id;

    IF v_latest_locked IS NOT NULL THEN
      v_expected_next := to_char(
        to_date(v_latest_locked || '-01', 'YYYY-MM-DD') + interval '1 month',
        'YYYY-MM'
      );
      IF p_year_month <> v_expected_next THEN
        RAISE EXCEPTION 'NON_SEQUENTIAL_LOCK: Expected next lock month % instead of % (latest locked: %)',
          v_expected_next, p_year_month, v_latest_locked;
      END IF;
    END IF;

    INSERT INTO public.monthly_locks (
      family_id,
      year_month,
      month_end_date,
      locked_by_member_id
    ) VALUES (
      p_family_id,
      p_year_month,
      v_month_end,
      v_caller.id
    );
  ELSE
    SELECT max(ml.year_month)
    INTO v_latest_locked
    FROM public.monthly_locks AS ml
    WHERE ml.family_id = p_family_id;

    IF v_latest_locked IS NULL OR v_latest_locked <> p_year_month THEN
      RAISE EXCEPTION 'NON_SEQUENTIAL_UNLOCK: Can only unlock the latest locked month (%)',
        COALESCE(v_latest_locked, 'none');
    END IF;

    DELETE FROM public.monthly_locks
    WHERE family_id = p_family_id
      AND year_month = p_year_month;
  END IF;
END;
$$;

REVOKE ALL ON FUNCTION public.toggle_month_lock(uuid, text, boolean) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.toggle_month_lock(uuid, text, boolean) TO authenticated;
