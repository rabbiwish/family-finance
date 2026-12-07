-- Split / partial payment support across EXPENSE, TRANSFER, LOAN_REPAYMENT,
-- post_shopping_list_to_ledger, pay_credit_card_bill, and get_dashboard_summary.
-- Preserves single-account defaults when p_funding_splits is NULL or empty.

-- Drop prior parameter signatures cleanly to prevent PostgREST PGRST203 overload ambiguity.
DROP FUNCTION IF EXISTS public._post_transaction_internal(
  public.family_members, uuid, uuid, date, public.tx_kind, bigint, uuid, uuid, text, bigint, uuid, uuid, uuid, boolean
);
DROP FUNCTION IF EXISTS public.post_transaction(
  uuid, uuid, date, public.tx_kind, bigint, uuid, uuid, text, bigint, uuid, uuid
);
DROP FUNCTION IF EXISTS public.post_shopping_list_to_ledger(
  uuid, uuid, uuid, date, uuid
);
DROP FUNCTION IF EXISTS public.pay_credit_card_bill(
  uuid, uuid, bigint, bigint, uuid, date, uuid, text
);

-- ---------------------------------------------------------------------------
-- 1. _post_transaction_internal (with optional p_funding_splits)
-- ---------------------------------------------------------------------------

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
  p_allow_idempotent boolean DEFAULT true,
  p_funding_splits jsonb DEFAULT NULL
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
  v_item_subtype         public.transfer_subtype;
  v_entry_id             uuid;
  v_description          text;
  v_lock_ids             uuid[];
  v_from_is_liquid       boolean;
  v_to_is_liquid         boolean;
  v_has_splits           boolean := false;
  v_split_elem           jsonb;
  v_split_acc_text       text;
  v_split_acc_id         uuid;
  v_split_amt_text       text;
  v_split_amt            bigint;
  v_split_account_ids    uuid[] := ARRAY[]::uuid[];
  v_split_amounts        bigint[] := ARRAY[]::bigint[];
  v_split_sum            bigint := 0;
  v_expected_total       bigint := 0;
  v_i                    int;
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

  IF p_funding_splits IS NOT NULL AND jsonb_typeof(p_funding_splits) <> 'null' THEN
    IF jsonb_typeof(p_funding_splits) <> 'array' THEN
      RAISE EXCEPTION 'INVALID_INPUT: p_funding_splits must be a JSON array';
    END IF;
    IF jsonb_array_length(p_funding_splits) > 0 THEN
      v_has_splits := true;
    END IF;
  END IF;

  IF p_entry_date IS NULL OR p_tx_kind IS NULL OR p_to_account_id IS NULL THEN
    RAISE EXCEPTION 'INVALID_INPUT: entry_date, tx_kind, and to_account_id are required';
  END IF;

  IF NOT v_has_splits AND p_from_account_id IS NULL THEN
    RAISE EXCEPTION 'INVALID_INPUT: from_account_id is required';
  END IF;

  IF p_tx_kind IN ('OPENING_BALANCE', 'REVALUATION') THEN
    RAISE EXCEPTION 'USE_DEDICATED_RPC: tx_kind % must use its dedicated RPC', p_tx_kind;
  END IF;

  IF v_has_splits AND p_tx_kind NOT IN ('EXPENSE', 'TRANSFER', 'LOAN_REPAYMENT') THEN
    RAISE EXCEPTION 'INVALID_INPUT: Split funding is only supported for EXPENSE, TRANSFER, and LOAN_REPAYMENT';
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

  v_expected_total := p_amount_paisa + CASE WHEN p_tx_kind = 'LOAN_REPAYMENT' THEN COALESCE(p_interest_paisa, 0) ELSE 0 END;

  IF v_has_splits THEN
    FOR v_split_elem IN
      SELECT value FROM jsonb_array_elements(p_funding_splits) AS t(value)
    LOOP
      IF jsonb_typeof(v_split_elem) <> 'object' THEN
        RAISE EXCEPTION 'INVALID_INPUT: Each split payment entry must be a JSON object';
      END IF;
      v_split_acc_text := NULLIF(btrim(v_split_elem->>'account_id', E' \t\r\n'), '');
      v_split_amt_text := NULLIF(btrim(v_split_elem->>'amount_paisa', E' \t\r\n'), '');
      IF v_split_acc_text IS NULL OR v_split_amt_text IS NULL THEN
        RAISE EXCEPTION 'INVALID_INPUT: Each split payment requires account_id and amount_paisa';
      END IF;
      v_split_acc_id := v_split_acc_text::uuid;
      v_split_amt := v_split_amt_text::bigint;

      IF v_split_amt <= 0 THEN
        RAISE EXCEPTION 'INVALID_AMOUNT: Every split payment amount must be greater than 0';
      END IF;
      IF v_split_acc_id = p_to_account_id THEN
        RAISE EXCEPTION 'SAME_ACCOUNT: Source and destination accounts must be different';
      END IF;
      IF v_split_acc_id = ANY(v_split_account_ids) THEN
        RAISE EXCEPTION 'DUPLICATE_SPLIT_ACCOUNT: Each split account may appear only once';
      END IF;

      v_split_account_ids := array_append(v_split_account_ids, v_split_acc_id);
      v_split_amounts := array_append(v_split_amounts, v_split_amt);
      v_split_sum := v_split_sum + v_split_amt;
    END LOOP;

    IF v_split_sum <> v_expected_total THEN
      RAISE EXCEPTION 'SPLIT_SUM_MISMATCH: Split payment total (%) must equal total payment (%)',
        v_split_sum, v_expected_total;
    END IF;
  ELSE
    IF p_from_account_id = p_to_account_id THEN
      RAISE EXCEPTION 'SAME_ACCOUNT: Source and destination accounts must be different';
    END IF;
    v_split_account_ids := ARRAY[p_from_account_id];
    v_split_amounts := ARRAY[v_expected_total];
  END IF;

  -- Enforce sequential month lock before reading/locking accounts.
  PERFORM public._assert_entry_date_unlocked(p_family_id, p_entry_date);

  -- Lock all involved accounts in ascending UUID order to prevent deadlocks with update_account.
  v_lock_ids := array_cat(ARRAY[p_to_account_id], v_split_account_ids);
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
    IF NOT (v_interest_acc.account_type = 'EXPENSE' AND v_interest_acc.subtype = 'CATEGORY') THEN
      RAISE EXCEPTION 'INVALID_ACCOUNT_PAIRING: Interest account must be an EXPENSE(CATEGORY) account';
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

  v_to_is_liquid := (v_to_acc.account_type = 'ASSET' AND v_to_acc.subtype IN ('CASH', 'BANK', 'MFS'));
  v_transfer_subtype := NULL;

  -- Validate every funding/source account uniformly.
  FOR v_i IN 1..array_length(v_split_account_ids, 1) LOOP
    SELECT * INTO v_from_acc FROM public.accounts WHERE id = v_split_account_ids[v_i];
    IF v_from_acc.id IS NULL OR v_from_acc.family_id IS DISTINCT FROM p_family_id THEN
      RAISE EXCEPTION 'ACCOUNT_NOT_IN_FAMILY: Source account does not belong to this family';
    END IF;
    IF v_from_acc.is_archived THEN
      RAISE EXCEPTION 'ACCOUNT_ARCHIVED: Source account is archived';
    END IF;

    v_from_is_liquid := (v_from_acc.account_type = 'ASSET' AND v_from_acc.subtype IN ('CASH', 'BANK', 'MFS'));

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
      v_item_subtype := NULL;
      IF v_from_is_liquid AND v_to_acc.account_type = 'LIABILITY' AND v_to_acc.subtype = 'CREDIT_CARD' THEN
        v_item_subtype := 'CREDIT_CARD_PAYMENT';
        IF p_caller.role <> 'HEAD' THEN
          RAISE EXCEPTION 'FORBIDDEN_ACCOUNT_OR_TX: Only family head can post credit card payments';
        END IF;

      ELSIF (v_from_is_liquid AND v_to_acc.account_type = 'ASSET' AND v_to_acc.subtype = 'SAVINGS')
         OR (v_from_acc.account_type = 'ASSET' AND v_from_acc.subtype = 'SAVINGS' AND v_to_is_liquid) THEN
        v_item_subtype := 'SAVINGS_CONTRIBUTION';
        IF p_caller.role <> 'HEAD' THEN
          RAISE EXCEPTION 'FORBIDDEN_ACCOUNT_OR_TX: Only family head can post savings contributions or maturity returns';
        END IF;

      ELSIF (v_from_is_liquid AND v_to_acc.account_type = 'ASSET' AND v_to_acc.subtype = 'FIXED_ASSET')
         OR (v_from_acc.account_type = 'ASSET' AND v_from_acc.subtype = 'FIXED_ASSET' AND v_to_is_liquid) THEN
        v_item_subtype := 'ASSET_PURCHASE';
        IF p_caller.role <> 'HEAD' THEN
          RAISE EXCEPTION 'FORBIDDEN_ACCOUNT_OR_TX: Only family head can post fixed asset purchases or disposals';
        END IF;

      ELSIF v_from_is_liquid AND v_to_is_liquid THEN
        IF v_from_acc.owner_member_id IS NOT DISTINCT FROM v_to_acc.owner_member_id THEN
          v_item_subtype := 'SELF_TRANSFER';
        ELSE
          v_item_subtype := 'MEMBER_TRANSFER';
        END IF;
        IF p_caller.role = 'MEMBER' AND (v_from_acc.owner_member_id IS NOT NULL AND v_from_acc.owner_member_id <> p_caller.id) THEN
          RAISE EXCEPTION 'FORBIDDEN_ACCOUNT_OR_TX: Members can only transfer from own or joint liquid accounts';
        END IF;

      ELSE
        RAISE EXCEPTION 'INVALID_ACCOUNT_PAIRING: Unsupported account pairing for TRANSFER';
      END IF;

      IF v_transfer_subtype IS NULL THEN
        v_transfer_subtype := v_item_subtype;
      ELSIF v_transfer_subtype IN ('SELF_TRANSFER', 'MEMBER_TRANSFER')
        AND v_item_subtype IN ('SELF_TRANSFER', 'MEMBER_TRANSFER') THEN
        IF v_item_subtype = 'MEMBER_TRANSFER' THEN
          v_transfer_subtype := 'MEMBER_TRANSFER';
        END IF;
      ELSIF v_transfer_subtype <> v_item_subtype THEN
        RAISE EXCEPTION 'INVALID_ACCOUNT_PAIRING: All split accounts in a transfer must share the same transfer type';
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
    END IF;
  END LOOP;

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

  -- Debit line(s)
  INSERT INTO public.journal_lines (journal_entry_id, account_id, debit_paisa, credit_paisa)
  VALUES (v_entry_id, p_to_account_id, p_amount_paisa, 0);

  IF p_tx_kind = 'LOAN_REPAYMENT' AND p_interest_paisa > 0 THEN
    INSERT INTO public.journal_lines (journal_entry_id, account_id, debit_paisa, credit_paisa)
    VALUES (v_entry_id, p_interest_expense_account_id, p_interest_paisa, 0);
  END IF;

  -- Credit line(s): 1 line for single source or N lines for split funding
  FOR v_i IN 1..array_length(v_split_account_ids, 1) LOOP
    INSERT INTO public.journal_lines (journal_entry_id, account_id, debit_paisa, credit_paisa)
    VALUES (v_entry_id, v_split_account_ids[v_i], 0, v_split_amounts[v_i]);
  END LOOP;

  RETURN v_entry_id;
END;
$$;

REVOKE ALL ON FUNCTION public._post_transaction_internal(
  public.family_members, uuid, uuid, date, public.tx_kind, bigint, uuid, uuid, text, bigint, uuid, uuid, uuid, boolean, jsonb
) FROM PUBLIC, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 2. post_transaction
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
  p_attributed_member_id uuid DEFAULT NULL,
  p_funding_splits jsonb DEFAULT NULL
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
    p_allow_idempotent => true,
    p_funding_splits => p_funding_splits
  );
END;
$$;

REVOKE ALL ON FUNCTION public.post_transaction(
  uuid, uuid, date, public.tx_kind, bigint, uuid, uuid, text, bigint, uuid, uuid, jsonb
) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.post_transaction(
  uuid, uuid, date, public.tx_kind, bigint, uuid, uuid, text, bigint, uuid, uuid, jsonb
) TO authenticated;

-- ---------------------------------------------------------------------------
-- 3. void_or_replace_transaction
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
  v_rep_funding_splits       jsonb;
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
  v_rep_funding_splits := CASE
    WHEN p_replacement ? 'funding_splits' AND jsonb_typeof(p_replacement->'funding_splits') = 'array'
    THEN p_replacement->'funding_splits'
    ELSE NULL
  END;

  IF v_rep_from_account_id IS NULL
     AND v_rep_funding_splits IS NOT NULL
     AND jsonb_array_length(v_rep_funding_splits) > 0 THEN
    v_rep_from_account_id := NULLIF(btrim((v_rep_funding_splits->0)->>'account_id', E' \t\r\n'), '')::uuid;
  END IF;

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
    p_allow_idempotent => false,
    p_funding_splits => v_rep_funding_splits
  );

  RETURN v_new_entry_id;
END;
$$;

REVOKE ALL ON FUNCTION public.void_or_replace_transaction(uuid, uuid, jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.void_or_replace_transaction(uuid, uuid, jsonb) TO authenticated;

-- ---------------------------------------------------------------------------
-- 4. post_shopping_list_to_ledger (with optional p_funding_splits)
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.post_shopping_list_to_ledger(
  p_shopping_list_id uuid,
  p_client_tx_id uuid,
  p_from_account_id uuid,
  p_entry_date date DEFAULT CURRENT_DATE,
  p_attributed_member_id uuid DEFAULT NULL,
  p_funding_splits jsonb DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_list                 public.shopping_lists;
  v_caller               public.family_members;
  v_from_acc             public.accounts;
  v_from_is_liquid       boolean;
  v_attributed_member_id uuid;
  v_entry_date           date;
  v_total_actual_paisa   bigint := 0;
  v_entry_id             uuid;
  v_has_splits           boolean := false;
  v_split_elem           jsonb;
  v_split_acc_text       text;
  v_split_acc_id         uuid;
  v_split_amt_text       text;
  v_split_amt            bigint;
  v_split_account_ids    uuid[] := ARRAY[]::uuid[];
  v_split_amounts        bigint[] := ARRAY[]::bigint[];
  v_split_sum            bigint := 0;
  v_i                    int;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;

  IF p_shopping_list_id IS NULL OR p_client_tx_id IS NULL THEN
    RAISE EXCEPTION 'INVALID_INPUT: p_shopping_list_id and p_client_tx_id are required';
  END IF;

  IF p_funding_splits IS NOT NULL AND jsonb_typeof(p_funding_splits) <> 'null' THEN
    IF jsonb_typeof(p_funding_splits) <> 'array' THEN
      RAISE EXCEPTION 'INVALID_INPUT: p_funding_splits must be a JSON array';
    END IF;
    IF jsonb_array_length(p_funding_splits) > 0 THEN
      v_has_splits := true;
    END IF;
  END IF;

  SELECT *
  INTO v_list
  FROM public.shopping_lists AS sl
  WHERE sl.id = p_shopping_list_id
  FOR UPDATE;

  IF v_list.id IS NULL THEN
    RAISE EXCEPTION 'SHOPPING_LIST_NOT_FOUND: Shopping list not found';
  END IF;

  v_caller := public.current_active_member(v_list.family_id);
  IF v_caller.id IS NULL THEN
    RAISE EXCEPTION 'FORBIDDEN_NOT_MEMBER: User is not an active member of this family';
  END IF;

  IF v_list.status = 'POSTED' THEN
    IF v_list.posted_journal_entry_id IS NOT NULL AND EXISTS (
      SELECT 1
      FROM public.journal_entries AS je
      WHERE je.id = v_list.posted_journal_entry_id
        AND je.family_id = v_list.family_id
        AND je.client_tx_id = p_client_tx_id
    ) THEN
      RETURN v_list.posted_journal_entry_id;
    END IF;
    RAISE EXCEPTION 'SHOPPING_LIST_ALREADY_POSTED: Shopping list has already been posted to the ledger';
  END IF;

  IF EXISTS (
    SELECT 1
    FROM public.journal_entries AS je
    WHERE je.family_id = v_list.family_id
      AND je.client_tx_id = p_client_tx_id
  ) THEN
    RAISE EXCEPTION 'DUPLICATE_CLIENT_TX_ID: client_tx_id % already exists in this family', p_client_tx_id;
  END IF;

  v_entry_date := COALESCE(p_entry_date, CURRENT_DATE);
  PERFORM public._assert_entry_date_unlocked(v_list.family_id, v_entry_date);

  SELECT COALESCE(SUM(sli.actual_paisa), 0)::bigint
  INTO v_total_actual_paisa
  FROM public.shopping_list_items AS sli
  WHERE sli.shopping_list_id = p_shopping_list_id
    AND sli.family_id = v_list.family_id
    AND sli.is_bought = true
    AND sli.actual_paisa > 0;

  IF v_total_actual_paisa <= 0 THEN
    RAISE EXCEPTION 'NO_BOUGHT_ITEMS_WITH_PRICE: At least one bought item with actual price > 0 is required';
  END IF;

  IF v_has_splits THEN
    FOR v_split_elem IN
      SELECT value FROM jsonb_array_elements(p_funding_splits) AS t(value)
    LOOP
      IF jsonb_typeof(v_split_elem) <> 'object' THEN
        RAISE EXCEPTION 'INVALID_INPUT: Each split payment entry must be a JSON object';
      END IF;
      v_split_acc_text := NULLIF(btrim(v_split_elem->>'account_id', E' \t\r\n'), '');
      v_split_amt_text := NULLIF(btrim(v_split_elem->>'amount_paisa', E' \t\r\n'), '');
      IF v_split_acc_text IS NULL OR v_split_amt_text IS NULL THEN
        RAISE EXCEPTION 'INVALID_INPUT: Each split payment requires account_id and amount_paisa';
      END IF;
      v_split_acc_id := v_split_acc_text::uuid;
      v_split_amt := v_split_amt_text::bigint;

      IF v_split_amt <= 0 THEN
        RAISE EXCEPTION 'INVALID_AMOUNT: Every split payment amount must be greater than 0';
      END IF;
      IF v_split_acc_id = ANY(v_split_account_ids) THEN
        RAISE EXCEPTION 'DUPLICATE_SPLIT_ACCOUNT: Each split account may appear only once';
      END IF;

      v_split_account_ids := array_append(v_split_account_ids, v_split_acc_id);
      v_split_amounts := array_append(v_split_amounts, v_split_amt);
      v_split_sum := v_split_sum + v_split_amt;
    END LOOP;

    IF v_split_sum <> v_total_actual_paisa THEN
      RAISE EXCEPTION 'SPLIT_SUM_MISMATCH: Split payment total (%) must equal shopping list total (%)',
        v_split_sum, v_total_actual_paisa;
    END IF;
  ELSE
    IF p_from_account_id IS NULL THEN
      RAISE EXCEPTION 'INVALID_INPUT: p_from_account_id is required';
    END IF;
    v_split_account_ids := ARRAY[p_from_account_id];
    v_split_amounts := ARRAY[v_total_actual_paisa];
  END IF;

  PERFORM 1
  FROM public.accounts AS a
  WHERE a.id = ANY(v_split_account_ids)
  ORDER BY a.id
  FOR SHARE;

  FOR v_i IN 1..array_length(v_split_account_ids, 1) LOOP
    SELECT *
    INTO v_from_acc
    FROM public.accounts AS a
    WHERE a.id = v_split_account_ids[v_i];

    IF v_from_acc.id IS NULL OR v_from_acc.family_id IS DISTINCT FROM v_list.family_id THEN
      RAISE EXCEPTION 'ACCOUNT_NOT_IN_FAMILY: Source account does not belong to this family';
    END IF;

    IF v_from_acc.is_archived THEN
      RAISE EXCEPTION 'ACCOUNT_ARCHIVED: Source account is archived';
    END IF;

    v_from_is_liquid := (v_from_acc.account_type = 'ASSET' AND v_from_acc.subtype IN ('CASH', 'BANK', 'MFS'));
    IF NOT (v_from_is_liquid OR (v_from_acc.account_type = 'LIABILITY' AND v_from_acc.subtype = 'CREDIT_CARD')) THEN
      RAISE EXCEPTION 'INVALID_ACCOUNT_PAIRING: Expense funding account must be liquid ASSET or CREDIT_CARD';
    END IF;

    IF v_caller.role = 'MEMBER' THEN
      IF NOT v_from_is_liquid OR (v_from_acc.owner_member_id IS NOT NULL AND v_from_acc.owner_member_id <> v_caller.id) THEN
        RAISE EXCEPTION 'FORBIDDEN_ACCOUNT_OR_TX: Members can only record expenses from own or joint liquid accounts';
      END IF;
    END IF;
  END LOOP;

  IF v_caller.role = 'MEMBER' THEN
    IF p_attributed_member_id IS NOT NULL AND p_attributed_member_id <> v_caller.id THEN
      RAISE EXCEPTION 'FORBIDDEN_ATTRIBUTION: Members cannot attribute entries to another member';
    END IF;
    v_attributed_member_id := v_caller.id;
  ELSE
    v_attributed_member_id := COALESCE(p_attributed_member_id, v_caller.id);
    IF NOT EXISTS (
      SELECT 1
      FROM public.family_members AS fm
      WHERE fm.id = v_attributed_member_id
        AND fm.family_id = v_list.family_id
    ) THEN
      RAISE EXCEPTION 'INVALID_ATTRIBUTED_MEMBER: Attributed member does not belong to this family';
    END IF;
  END IF;

  INSERT INTO public.journal_entries (
    family_id,
    client_tx_id,
    entry_date,
    tx_kind,
    transfer_subtype,
    description,
    created_by_member_id,
    attributed_member_id,
    project_id,
    project_task_id
  ) VALUES (
    v_list.family_id,
    p_client_tx_id,
    v_entry_date,
    'EXPENSE',
    NULL,
    'বাজারের লিস্ট: ' || v_list.title,
    v_caller.id,
    v_attributed_member_id,
    v_list.project_id,
    v_list.project_task_id
  )
  RETURNING id INTO v_entry_id;

  -- One Dr line per distinct EXPENSE category.
  INSERT INTO public.journal_lines (journal_entry_id, account_id, debit_paisa, credit_paisa)
  SELECT
    v_entry_id,
    sli.expense_account_id,
    SUM(sli.actual_paisa)::bigint,
    0::bigint
  FROM public.shopping_list_items AS sli
  WHERE sli.shopping_list_id = p_shopping_list_id
    AND sli.family_id = v_list.family_id
    AND sli.is_bought = true
    AND sli.actual_paisa > 0
  GROUP BY sli.expense_account_id;

  -- Credit line(s) across the funding account(s).
  FOR v_i IN 1..array_length(v_split_account_ids, 1) LOOP
    INSERT INTO public.journal_lines (journal_entry_id, account_id, debit_paisa, credit_paisa)
    VALUES (v_entry_id, v_split_account_ids[v_i], 0, v_split_amounts[v_i]);
  END LOOP;

  UPDATE public.shopping_lists
  SET
    status = 'POSTED',
    posted_journal_entry_id = v_entry_id,
    posted_by_member_id = v_caller.id,
    posted_at = now()
  WHERE id = p_shopping_list_id;

  RETURN v_entry_id;
END;
$$;

REVOKE ALL ON FUNCTION public.post_shopping_list_to_ledger(
  uuid, uuid, uuid, date, uuid, jsonb
) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.post_shopping_list_to_ledger(
  uuid, uuid, uuid, date, uuid, jsonb
) TO authenticated;

-- ---------------------------------------------------------------------------
-- 5. pay_credit_card_bill (with optional p_funding_splits)
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.pay_credit_card_bill(
  p_card_id uuid,
  p_from_account_id uuid,
  p_amount_paisa bigint,
  p_interest_paisa bigint,
  p_interest_account_id uuid,
  p_entry_date date,
  p_client_tx_id uuid,
  p_description text DEFAULT '',
  p_funding_splits jsonb DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_card              public.credit_cards;
  v_caller            public.family_members;
  v_acc               public.accounts;
  v_from              public.accounts;
  v_first_from        public.accounts;
  v_int_acc           public.accounts;
  v_amount            bigint;
  v_interest          bigint;
  v_owed              bigint;
  v_entry_id          uuid;
  v_existing          uuid;
  v_kind              public.tx_kind;
  v_subtype           public.transfer_subtype;
  v_desc              text;
  v_has_splits        boolean := false;
  v_split_elem        jsonb;
  v_split_acc_text    text;
  v_split_acc_id      uuid;
  v_split_amt_text    text;
  v_split_amt         bigint;
  v_split_account_ids uuid[] := ARRAY[]::uuid[];
  v_split_amounts     bigint[] := ARRAY[]::bigint[];
  v_split_sum         bigint := 0;
  v_lock_ids          uuid[];
  v_i                 int;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;
  IF p_card_id IS NULL OR p_client_tx_id IS NULL OR p_entry_date IS NULL THEN
    RAISE EXCEPTION 'INVALID_INPUT: card, date and client_tx_id are required';
  END IF;

  IF p_funding_splits IS NOT NULL AND jsonb_typeof(p_funding_splits) <> 'null' THEN
    IF jsonb_typeof(p_funding_splits) <> 'array' THEN
      RAISE EXCEPTION 'INVALID_INPUT: p_funding_splits must be a JSON array';
    END IF;
    IF jsonb_array_length(p_funding_splits) > 0 THEN
      v_has_splits := true;
    END IF;
  END IF;

  SELECT * INTO v_card FROM public.credit_cards WHERE id = p_card_id FOR UPDATE;
  IF v_card.id IS NULL THEN
    RAISE EXCEPTION 'CREDIT_CARD_NOT_FOUND: Credit card not found';
  END IF;

  v_caller := public.current_active_member(v_card.family_id);
  IF v_caller.id IS NULL OR v_caller.role IS DISTINCT FROM 'HEAD'::public.member_role THEN
    RAISE EXCEPTION 'FORBIDDEN_HEAD_ONLY: Only active family head can pay credit card bills';
  END IF;

  SELECT je.id INTO v_existing
  FROM public.journal_entries AS je
  WHERE je.family_id = v_card.family_id AND je.client_tx_id = p_client_tx_id;
  IF v_existing IS NOT NULL THEN
    RETURN v_existing;
  END IF;

  v_amount := COALESCE(p_amount_paisa, 0);
  v_interest := COALESCE(p_interest_paisa, 0);
  IF v_amount < 0 OR v_interest < 0 OR v_amount + v_interest = 0 THEN
    RAISE EXCEPTION 'INVALID_AMOUNT: Enter a bill amount and/or interest greater than zero';
  END IF;

  IF v_has_splits THEN
    FOR v_split_elem IN
      SELECT value FROM jsonb_array_elements(p_funding_splits) AS t(value)
    LOOP
      IF jsonb_typeof(v_split_elem) <> 'object' THEN
        RAISE EXCEPTION 'INVALID_INPUT: Each split payment entry must be a JSON object';
      END IF;
      v_split_acc_text := NULLIF(btrim(v_split_elem->>'account_id', E' \t\r\n'), '');
      v_split_amt_text := NULLIF(btrim(v_split_elem->>'amount_paisa', E' \t\r\n'), '');
      IF v_split_acc_text IS NULL OR v_split_amt_text IS NULL THEN
        RAISE EXCEPTION 'INVALID_INPUT: Each split payment requires account_id and amount_paisa';
      END IF;
      v_split_acc_id := v_split_acc_text::uuid;
      v_split_amt := v_split_amt_text::bigint;

      IF v_split_amt <= 0 THEN
        RAISE EXCEPTION 'INVALID_AMOUNT: Every split payment amount must be greater than 0';
      END IF;
      IF v_split_acc_id = v_card.account_id THEN
        RAISE EXCEPTION 'SAME_ACCOUNT: Cannot pay credit card bill from the card account itself';
      END IF;
      IF v_split_acc_id = ANY(v_split_account_ids) THEN
        RAISE EXCEPTION 'DUPLICATE_SPLIT_ACCOUNT: Each split account may appear only once';
      END IF;

      v_split_account_ids := array_append(v_split_account_ids, v_split_acc_id);
      v_split_amounts := array_append(v_split_amounts, v_split_amt);
      v_split_sum := v_split_sum + v_split_amt;
    END LOOP;

    IF v_split_sum <> (v_amount + v_interest) THEN
      RAISE EXCEPTION 'SPLIT_SUM_MISMATCH: Split payment total (%) must equal bill plus interest (%)',
        v_split_sum, v_amount + v_interest;
    END IF;
  ELSE
    IF p_from_account_id IS NULL THEN
      RAISE EXCEPTION 'INVALID_INPUT: source account is required';
    END IF;
    v_split_account_ids := ARRAY[p_from_account_id];
    v_split_amounts := ARRAY[v_amount + v_interest];
  END IF;

  v_lock_ids := array_cat(ARRAY[v_card.account_id], v_split_account_ids);
  PERFORM 1 FROM public.accounts WHERE id = ANY(v_lock_ids) ORDER BY id FOR UPDATE;

  FOR v_i IN 1..array_length(v_split_account_ids, 1) LOOP
    SELECT * INTO v_from FROM public.accounts WHERE id = v_split_account_ids[v_i];
    IF v_from.id IS NULL OR v_from.family_id <> v_card.family_id
       OR NOT (v_from.account_type = 'ASSET' AND v_from.subtype IN ('CASH', 'BANK', 'MFS')) THEN
      RAISE EXCEPTION 'INVALID_ACCOUNT_PAIRING: Pay from a cash, bank or MFS account of this family';
    END IF;
    IF v_from.is_archived THEN
      RAISE EXCEPTION 'ACCOUNT_ARCHIVED: Account is archived';
    END IF;
    IF v_i = 1 THEN
      v_first_from := v_from;
    END IF;
  END LOOP;

  SELECT * INTO v_acc FROM public.accounts WHERE id = v_card.account_id;

  IF v_interest > 0 THEN
    IF p_interest_account_id IS NULL THEN
      RAISE EXCEPTION 'INVALID_INPUT: An expense category is required for interest / fees';
    END IF;
    SELECT * INTO v_int_acc FROM public.accounts WHERE id = p_interest_account_id;
    IF v_int_acc.id IS NULL OR v_int_acc.family_id <> v_card.family_id
       OR NOT (v_int_acc.account_type = 'EXPENSE' AND v_int_acc.subtype = 'CATEGORY') THEN
      RAISE EXCEPTION 'INVALID_ACCOUNT_PAIRING: Interest account must be an expense category';
    END IF;
  END IF;

  IF v_amount > 0 THEN
    SELECT COALESCE(SUM(jl.credit_paisa - jl.debit_paisa), 0)::bigint
    INTO v_owed
    FROM public.journal_lines AS jl
    JOIN public.journal_entries AS je ON je.id = jl.journal_entry_id
    WHERE jl.account_id = v_card.account_id AND je.status = 'POSTED';
    IF v_amount > v_owed THEN
      RAISE EXCEPTION 'AMOUNT_EXCEEDS_OUTSTANDING: Payment is more than the amount owed on this card';
    END IF;
  END IF;

  PERFORM public._assert_entry_date_unlocked(v_card.family_id, p_entry_date);

  IF v_amount > 0 THEN
    v_kind := 'TRANSFER';
    v_subtype := 'CREDIT_CARD_PAYMENT';
  ELSE
    v_kind := 'EXPENSE';
    v_subtype := NULL;
  END IF;
  v_desc := COALESCE(NULLIF(btrim(p_description, E' \t\r\n'), ''), v_acc.name);

  INSERT INTO public.journal_entries (
    family_id, client_tx_id, entry_date, tx_kind, transfer_subtype, description,
    created_by_member_id, attributed_member_id
  ) VALUES (
    v_card.family_id, p_client_tx_id, p_entry_date, v_kind, v_subtype, v_desc,
    v_caller.id, COALESCE(v_acc.owner_member_id, v_first_from.owner_member_id, v_caller.id)
  )
  ON CONFLICT (family_id, client_tx_id) DO NOTHING
  RETURNING id INTO v_entry_id;

  IF v_entry_id IS NULL THEN
    SELECT je.id INTO v_existing
    FROM public.journal_entries AS je
    WHERE je.family_id = v_card.family_id AND je.client_tx_id = p_client_tx_id;
    RETURN v_existing;
  END IF;

  IF v_amount > 0 THEN
    INSERT INTO public.journal_lines (journal_entry_id, account_id, debit_paisa, credit_paisa)
    VALUES (v_entry_id, v_card.account_id, v_amount, 0);
  END IF;
  IF v_interest > 0 THEN
    INSERT INTO public.journal_lines (journal_entry_id, account_id, debit_paisa, credit_paisa)
    VALUES (v_entry_id, p_interest_account_id, v_interest, 0);
  END IF;
  FOR v_i IN 1..array_length(v_split_account_ids, 1) LOOP
    INSERT INTO public.journal_lines (journal_entry_id, account_id, debit_paisa, credit_paisa)
    VALUES (v_entry_id, v_split_account_ids[v_i], 0, v_split_amounts[v_i]);
  END LOOP;

  RETURN v_entry_id;
END;
$$;

REVOKE ALL ON FUNCTION public.pay_credit_card_bill(
  uuid, uuid, bigint, bigint, uuid, date, uuid, text, jsonb
) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.pay_credit_card_bill(
  uuid, uuid, bigint, bigint, uuid, date, uuid, text, jsonb
) TO authenticated;

-- ---------------------------------------------------------------------------
-- 6. get_dashboard_summary (include multi-account formatting + funding_splits)
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.get_dashboard_summary(
  p_family_id uuid,
  p_year_month text
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_caller               public.family_members;
  v_month_start          date;
  v_month_end            date;
  v_prev_month_end       date;
  v_total_assets_paisa   bigint := 0;
  v_total_liab_paisa     bigint := 0;
  v_net_worth_paisa      bigint := 0;
  v_prev_net_worth_paisa bigint := 0;
  v_month_income_paisa   bigint := 0;
  v_month_expense_paisa  bigint := 0;
  v_month_surplus_paisa  bigint := 0;
  v_accounts             jsonb;
  v_spending_by_category jsonb;
  v_recent_entries       jsonb;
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

  IF p_year_month IS NULL
    OR length(p_year_month) <> 7
    OR p_year_month !~ '^\d{4}-(0[1-9]|1[0-2])$' THEN
    RAISE EXCEPTION 'INVALID_YEAR_MONTH: year_month must match YYYY-MM';
  END IF;

  v_month_start    := to_date(p_year_month || '-01', 'YYYY-MM-DD');
  v_month_end      := (v_month_start + interval '1 month' - interval '1 day')::date;
  v_prev_month_end := (v_month_start - interval '1 day')::date;

  SELECT
    COALESCE(SUM(
      CASE
        WHEN a.account_type = 'ASSET' AND je.entry_date <= v_month_end
        THEN jl.debit_paisa - jl.credit_paisa
        ELSE 0
      END
    ), 0)::bigint,
    COALESCE(SUM(
      CASE
        WHEN a.account_type = 'LIABILITY' AND je.entry_date <= v_month_end
        THEN jl.credit_paisa - jl.debit_paisa
        ELSE 0
      END
    ), 0)::bigint,
    (
      COALESCE(SUM(
        CASE
          WHEN a.account_type = 'ASSET' AND je.entry_date <= v_prev_month_end
          THEN jl.debit_paisa - jl.credit_paisa
          ELSE 0
        END
      ), 0)
      - COALESCE(SUM(
        CASE
          WHEN a.account_type = 'LIABILITY' AND je.entry_date <= v_prev_month_end
          THEN jl.credit_paisa - jl.debit_paisa
          ELSE 0
        END
      ), 0)
    )::bigint,
    COALESCE(SUM(
      CASE
        WHEN a.account_type = 'INCOME'
         AND je.entry_date BETWEEN v_month_start AND v_month_end
        THEN jl.credit_paisa - jl.debit_paisa
        ELSE 0
      END
    ), 0)::bigint,
    COALESCE(SUM(
      CASE
        WHEN a.account_type = 'EXPENSE'
         AND je.entry_date BETWEEN v_month_start AND v_month_end
        THEN jl.debit_paisa - jl.credit_paisa
        ELSE 0
      END
    ), 0)::bigint
  INTO
    v_total_assets_paisa,
    v_total_liab_paisa,
    v_prev_net_worth_paisa,
    v_month_income_paisa,
    v_month_expense_paisa
  FROM public.journal_lines AS jl
  JOIN public.journal_entries AS je
    ON je.id = jl.journal_entry_id
  JOIN public.accounts AS a
    ON a.id = jl.account_id
  WHERE je.family_id = p_family_id
    AND je.status = 'POSTED'
    AND je.entry_date <= v_month_end;

  v_net_worth_paisa     := v_total_assets_paisa - v_total_liab_paisa;
  v_month_surplus_paisa := v_month_income_paisa - v_month_expense_paisa;

  WITH account_balances AS (
    SELECT
      jl.account_id,
      COALESCE(SUM(
        CASE
          WHEN a.account_type = 'ASSET' THEN jl.debit_paisa - jl.credit_paisa
          ELSE jl.credit_paisa - jl.debit_paisa
        END
      ), 0)::bigint AS balance_paisa
    FROM public.journal_lines AS jl
    JOIN public.journal_entries AS je
      ON je.id = jl.journal_entry_id
    JOIN public.accounts AS a
      ON a.id = jl.account_id
    WHERE je.family_id = p_family_id
      AND je.status = 'POSTED'
      AND je.entry_date <= v_month_end
      AND a.family_id = p_family_id
      AND a.account_type IN ('ASSET', 'LIABILITY')
    GROUP BY jl.account_id
  )
  SELECT COALESCE(
    jsonb_agg(
      jsonb_build_object(
        'id', a.id,
        'name', a.name,
        'account_type', a.account_type,
        'subtype', a.subtype,
        'owner_member_id', a.owner_member_id,
        'owner_display_name', fm.display_name,
        'owner_is_active', COALESCE(fm.is_active, true),
        'is_archived', a.is_archived,
        'balance_paisa', COALESCE(ab.balance_paisa, 0)::bigint
      )
      ORDER BY a.account_type ASC, a.subtype ASC, a.sort_order ASC, a.name ASC
    ),
    '[]'::jsonb
  )
  INTO v_accounts
  FROM public.accounts AS a
  LEFT JOIN account_balances AS ab
    ON ab.account_id = a.id
  LEFT JOIN public.family_members AS fm
    ON fm.id = a.owner_member_id
  WHERE a.family_id = p_family_id
    AND a.account_type IN ('ASSET', 'LIABILITY')
    AND (
      (a.is_archived = false AND COALESCE(fm.is_active, true) = true)
      OR COALESCE(ab.balance_paisa, 0) <> 0
    );

  SELECT COALESCE(
    jsonb_agg(
      jsonb_build_object(
        'account_id', cat.account_id,
        'name', cat.name,
        'amount_paisa', cat.amount_paisa
      )
      ORDER BY cat.amount_paisa DESC, cat.name ASC
    ),
    '[]'::jsonb
  )
  INTO v_spending_by_category
  FROM (
    SELECT
      a.id AS account_id,
      a.name,
      COALESCE(SUM(jl.debit_paisa - jl.credit_paisa), 0)::bigint AS amount_paisa
    FROM public.journal_lines AS jl
    JOIN public.journal_entries AS je
      ON je.id = jl.journal_entry_id
    JOIN public.accounts AS a
      ON a.id = jl.account_id
    WHERE je.family_id = p_family_id
      AND je.status = 'POSTED'
      AND je.entry_date BETWEEN v_month_start AND v_month_end
      AND a.family_id = p_family_id
      AND a.account_type = 'EXPENSE'
    GROUP BY a.id, a.name
    HAVING COALESCE(SUM(jl.debit_paisa - jl.credit_paisa), 0) > 0
  ) AS cat;

  SELECT COALESCE(
    jsonb_agg(
      jsonb_build_object(
        'id', re.id,
        'entry_date', to_char(re.entry_date, 'YYYY-MM-DD'),
        'tx_kind', re.tx_kind,
        'transfer_subtype', re.transfer_subtype,
        'description', re.description,
        'amount_paisa', re.amount_paisa,
        'primary_account_name', re.primary_account_name,
        'secondary_account_name', re.secondary_account_name,
        'attributed_member_id', re.attributed_member_id,
        'attributed_member_name', re.attributed_member_name,
        'created_by_member_id', re.created_by_member_id,
        'created_at', re.created_at,
        'funding_splits', re.funding_splits
      )
      ORDER BY re.entry_date DESC, re.created_at DESC, re.id DESC
    ),
    '[]'::jsonb
  )
  INTO v_recent_entries
  FROM (
    SELECT
      je.id,
      je.entry_date,
      je.tx_kind,
      je.transfer_subtype,
      je.description,
      COALESCE(SUM(jl.debit_paisa), 0)::bigint AS amount_paisa,
      COALESCE(
        CASE je.tx_kind
          WHEN 'INCOME' THEN (
            SELECT a2.name
            FROM public.journal_lines AS jl2
            JOIN public.accounts AS a2 ON a2.id = jl2.account_id
            WHERE jl2.journal_entry_id = je.id AND jl2.credit_paisa > 0
            ORDER BY (a2.account_type = 'INCOME') DESC, jl2.credit_paisa DESC, a2.name ASC
            LIMIT 1
          )
          WHEN 'EXPENSE' THEN (
            SELECT a2.name
            FROM public.journal_lines AS jl2
            JOIN public.accounts AS a2 ON a2.id = jl2.account_id
            WHERE jl2.journal_entry_id = je.id AND jl2.debit_paisa > 0
            ORDER BY (a2.account_type = 'EXPENSE') DESC, jl2.debit_paisa DESC, a2.name ASC
            LIMIT 1
          )
          WHEN 'TRANSFER' THEN (
            SELECT CASE
              WHEN COUNT(*) = 0 THEN ''
              WHEN COUNT(*) = 1 THEN (array_agg(a2.name ORDER BY jl2.credit_paisa DESC, a2.name ASC))[1]
              WHEN COUNT(*) = 2 THEN
                (array_agg(a2.name ORDER BY jl2.credit_paisa DESC, a2.name ASC))[1]
                || ' + '
                || (array_agg(a2.name ORDER BY jl2.credit_paisa DESC, a2.name ASC))[2]
              ELSE
                (array_agg(a2.name ORDER BY jl2.credit_paisa DESC, a2.name ASC))[1]
                || ' +' || (COUNT(*) - 1)::text
            END
            FROM public.journal_lines AS jl2
            JOIN public.accounts AS a2 ON a2.id = jl2.account_id
            WHERE jl2.journal_entry_id = je.id AND jl2.credit_paisa > 0
          )
          WHEN 'LOAN_BORROW' THEN (
            SELECT a2.name
            FROM public.journal_lines AS jl2
            JOIN public.accounts AS a2 ON a2.id = jl2.account_id
            WHERE jl2.journal_entry_id = je.id AND jl2.credit_paisa > 0
            ORDER BY (a2.account_type = 'LIABILITY') DESC, jl2.credit_paisa DESC, a2.name ASC
            LIMIT 1
          )
          WHEN 'LOAN_REPAYMENT' THEN (
            SELECT a2.name
            FROM public.journal_lines AS jl2
            JOIN public.accounts AS a2 ON a2.id = jl2.account_id
            WHERE jl2.journal_entry_id = je.id AND jl2.debit_paisa > 0
            ORDER BY (a2.account_type = 'LIABILITY') DESC, jl2.debit_paisa DESC, a2.name ASC
            LIMIT 1
          )
          ELSE (
            SELECT a2.name
            FROM public.journal_lines AS jl2
            JOIN public.accounts AS a2 ON a2.id = jl2.account_id
            WHERE jl2.journal_entry_id = je.id
            ORDER BY (a2.account_type <> 'EQUITY') DESC, jl2.debit_paisa DESC, jl2.credit_paisa DESC, a2.name ASC
            LIMIT 1
          )
        END,
        ''
      ) AS primary_account_name,
      COALESCE(
        CASE je.tx_kind
          WHEN 'INCOME' THEN (
            SELECT a2.name
            FROM public.journal_lines AS jl2
            JOIN public.accounts AS a2 ON a2.id = jl2.account_id
            WHERE jl2.journal_entry_id = je.id AND jl2.debit_paisa > 0
            ORDER BY (a2.account_type = 'ASSET') DESC, jl2.debit_paisa DESC, a2.name ASC
            LIMIT 1
          )
          WHEN 'EXPENSE' THEN (
            SELECT CASE
              WHEN COUNT(*) = 0 THEN ''
              WHEN COUNT(*) = 1 THEN (array_agg(a2.name ORDER BY jl2.credit_paisa DESC, a2.name ASC))[1]
              WHEN COUNT(*) = 2 THEN
                (array_agg(a2.name ORDER BY jl2.credit_paisa DESC, a2.name ASC))[1]
                || ' + '
                || (array_agg(a2.name ORDER BY jl2.credit_paisa DESC, a2.name ASC))[2]
              ELSE
                (array_agg(a2.name ORDER BY jl2.credit_paisa DESC, a2.name ASC))[1]
                || ' +' || (COUNT(*) - 1)::text
            END
            FROM public.journal_lines AS jl2
            JOIN public.accounts AS a2 ON a2.id = jl2.account_id
            WHERE jl2.journal_entry_id = je.id AND jl2.credit_paisa > 0
          )
          WHEN 'TRANSFER' THEN (
            SELECT a2.name
            FROM public.journal_lines AS jl2
            JOIN public.accounts AS a2 ON a2.id = jl2.account_id
            WHERE jl2.journal_entry_id = je.id AND jl2.debit_paisa > 0
            ORDER BY jl2.debit_paisa DESC, a2.name ASC
            LIMIT 1
          )
          WHEN 'LOAN_BORROW' THEN (
            SELECT a2.name
            FROM public.journal_lines AS jl2
            JOIN public.accounts AS a2 ON a2.id = jl2.account_id
            WHERE jl2.journal_entry_id = je.id AND jl2.debit_paisa > 0
            ORDER BY (a2.account_type = 'ASSET') DESC, jl2.debit_paisa DESC, a2.name ASC
            LIMIT 1
          )
          WHEN 'LOAN_REPAYMENT' THEN (
            SELECT CASE
              WHEN COUNT(*) = 0 THEN ''
              WHEN COUNT(*) = 1 THEN (array_agg(a2.name ORDER BY (a2.account_type = 'ASSET') DESC, jl2.credit_paisa DESC, a2.name ASC))[1]
              WHEN COUNT(*) = 2 THEN
                (array_agg(a2.name ORDER BY (a2.account_type = 'ASSET') DESC, jl2.credit_paisa DESC, a2.name ASC))[1]
                || ' + '
                || (array_agg(a2.name ORDER BY (a2.account_type = 'ASSET') DESC, jl2.credit_paisa DESC, a2.name ASC))[2]
              ELSE
                (array_agg(a2.name ORDER BY (a2.account_type = 'ASSET') DESC, jl2.credit_paisa DESC, a2.name ASC))[1]
                || ' +' || (COUNT(*) - 1)::text
            END
            FROM public.journal_lines AS jl2
            JOIN public.accounts AS a2 ON a2.id = jl2.account_id
            WHERE jl2.journal_entry_id = je.id AND jl2.credit_paisa > 0
          )
          ELSE (
            SELECT a2.name
            FROM public.journal_lines AS jl2
            JOIN public.accounts AS a2 ON a2.id = jl2.account_id
            WHERE jl2.journal_entry_id = je.id
            ORDER BY (a2.account_type = 'EQUITY') DESC, jl2.credit_paisa DESC, jl2.debit_paisa DESC, a2.name ASC
            LIMIT 1
          )
        END,
        ''
      ) AS secondary_account_name,
      je.attributed_member_id,
      am.display_name AS attributed_member_name,
      je.created_by_member_id,
      je.created_at,
      CASE
        WHEN je.tx_kind IN ('EXPENSE', 'TRANSFER', 'LOAN_REPAYMENT') THEN COALESCE(
          (
            SELECT jsonb_agg(
              jsonb_build_object(
                'account_id', a2.id,
                'account_name', a2.name,
                'amount_paisa', jl2.credit_paisa
              )
              ORDER BY jl2.credit_paisa DESC, a2.name ASC
            )
            FROM public.journal_lines AS jl2
            JOIN public.accounts AS a2 ON a2.id = jl2.account_id
            WHERE jl2.journal_entry_id = je.id
              AND jl2.credit_paisa > 0
          ),
          '[]'::jsonb
        )
        ELSE '[]'::jsonb
      END AS funding_splits
    FROM public.journal_entries AS je
    JOIN public.family_members AS am
      ON am.id = je.attributed_member_id
    JOIN public.journal_lines AS jl
      ON jl.journal_entry_id = je.id
    WHERE je.family_id = p_family_id
      AND je.status = 'POSTED'
    GROUP BY
      je.id,
      je.entry_date,
      je.tx_kind,
      je.transfer_subtype,
      je.description,
      je.attributed_member_id,
      am.display_name,
      je.created_by_member_id,
      je.created_at
    ORDER BY je.entry_date DESC, je.created_at DESC, je.id DESC
    LIMIT 10
  ) AS re;

  RETURN jsonb_build_object(
    'year_month', p_year_month,
    'total_assets_paisa', v_total_assets_paisa,
    'total_liabilities_paisa', v_total_liab_paisa,
    'net_worth_paisa', v_net_worth_paisa,
    'prev_month_net_worth_paisa', v_prev_net_worth_paisa,
    'month_income_paisa', v_month_income_paisa,
    'month_expense_paisa', v_month_expense_paisa,
    'month_surplus_paisa', v_month_surplus_paisa,
    'accounts', v_accounts,
    'spending_by_category', v_spending_by_category,
    'recent_entries', v_recent_entries
  );
END;
$$;

REVOKE ALL ON FUNCTION public.get_dashboard_summary(uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_dashboard_summary(uuid, text) TO authenticated;
