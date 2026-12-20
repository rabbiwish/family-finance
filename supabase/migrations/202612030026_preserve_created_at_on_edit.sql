-- Preserve original created_at timestamp when editing (void + replace) a
-- transaction or personal due so edited entries stay in their exact original
-- chronological position instead of jumping to the top of the day.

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
  v_rep_fee_paisa            bigint;
  v_rep_fee_account_id       uuid;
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
  v_rep_fee_paisa := COALESCE(
    NULLIF(btrim(p_replacement->>'fee_paisa', E' \t\r\n'), '')::bigint,
    0
  );
  v_rep_fee_account_id := NULLIF(btrim(p_replacement->>'fee_expense_account_id', E' \t\r\n'), '')::uuid;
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
    p_funding_splits => v_rep_funding_splits,
    p_fee_paisa => v_rep_fee_paisa,
    p_fee_expense_account_id => v_rep_fee_account_id
  );

  -- Preserve the original entry timestamp so chronological ordering & running
  -- balances never shift when a transaction is edited.
  UPDATE public.journal_entries
  SET created_at = v_existing.created_at
  WHERE id = v_new_entry_id;

  RETURN v_new_entry_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.edit_personal_due(
  p_entry_id uuid,
  p_new_client_tx_id uuid,
  p_amount_paisa bigint,
  p_cash_account_id uuid,
  p_entry_date date,
  p_description text DEFAULT ''::text,
  p_due_date date DEFAULT NULL::date
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'extensions'
AS $function$
DECLARE
  v_entry public.journal_entries;
  v_contact public.personal_contacts;
  v_action text;
  v_new_id uuid;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;
  IF p_entry_id IS NULL OR p_new_client_tx_id IS NULL THEN
    RAISE EXCEPTION 'INVALID_INPUT: entry id and new client_tx_id are required';
  END IF;

  SELECT * INTO v_entry FROM public.journal_entries WHERE id = p_entry_id;
  IF v_entry.id IS NULL THEN
    RAISE EXCEPTION 'ENTRY_NOT_FOUND: Journal entry not found';
  END IF;
  IF v_entry.transfer_subtype IS DISTINCT FROM 'PERSONAL_DUE' THEN
    RAISE EXCEPTION 'INVALID_INPUT: Not a personal dues entry';
  END IF;

  SELECT c.* INTO v_contact
  FROM public.personal_contacts AS c
  WHERE c.family_id = v_entry.family_id
    AND EXISTS (
      SELECT 1 FROM public.journal_lines AS jl
      WHERE jl.journal_entry_id = v_entry.id
        AND jl.account_id IN (c.receivable_account_id, c.payable_account_id, c.deposit_held_account_id)
    )
  LIMIT 1;
  IF v_contact.id IS NULL THEN
    RAISE EXCEPTION 'CONTACT_NOT_FOUND: Person not found';
  END IF;

  SELECT
    CASE
      WHEN jl.account_id = v_contact.receivable_account_id AND jl.debit_paisa > 0 THEN 'LEND'
      WHEN jl.account_id = v_contact.receivable_account_id AND v_entry.tx_kind = 'EXPENSE' THEN 'WRITE_OFF'
      WHEN jl.account_id = v_contact.receivable_account_id THEN 'COLLECT'
      WHEN jl.account_id = v_contact.payable_account_id AND jl.credit_paisa > 0 THEN 'BORROW'
      WHEN jl.account_id = v_contact.payable_account_id AND v_entry.tx_kind = 'INCOME' THEN 'FORGIVEN'
      WHEN jl.account_id = v_contact.payable_account_id THEN 'REPAY'
      WHEN jl.credit_paisa > 0 THEN 'HOLD_IN'
      ELSE 'HOLD_OUT'
    END
  INTO v_action
  FROM public.journal_lines AS jl
  WHERE jl.journal_entry_id = v_entry.id
    AND jl.account_id IN (v_contact.receivable_account_id, v_contact.payable_account_id, v_contact.deposit_held_account_id)
  LIMIT 1;

  PERFORM public.void_or_replace_transaction(p_entry_id, NULL, NULL);

  v_new_id := public.record_personal_due(
    v_entry.family_id,
    p_new_client_tx_id,
    v_contact.id,
    v_action,
    p_amount_paisa,
    p_cash_account_id,
    p_entry_date,
    p_description,
    p_due_date,
    v_entry.attributed_member_id
  );

  -- Preserve both the replacement link and the original entry timestamp.
  UPDATE public.journal_entries
  SET
    replaces_entry_id = p_entry_id,
    created_at = v_entry.created_at
  WHERE id = v_new_id;

  RETURN v_new_id;
END;
$function$;
