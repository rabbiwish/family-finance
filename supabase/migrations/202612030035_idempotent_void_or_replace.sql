-- =============================================================================
-- Migration 0035: Idempotent Retry Guard for void_or_replace_transaction
-- =============================================================================
-- When a mobile client retries `void_or_replace_transaction` with the same
-- `p_new_client_tx_id` after a dropped HTTP response, the original entry is
-- already VOIDED and the replacement row already exists. Return the existing
-- replacement UUID idempotently instead of raising `ALREADY_VOIDED`.

CREATE OR REPLACE FUNCTION public.void_or_replace_transaction(
  p_entry_id uuid,
  p_new_client_tx_id uuid DEFAULT NULL::uuid,
  p_replacement jsonb DEFAULT NULL::jsonb
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'extensions'
AS $function$
DECLARE
  v_existing                 public.journal_entries;
  v_caller                   public.family_members;
  v_new_entry_id             uuid;
  v_new_client_tx_id         uuid;
  v_idempotent_id            uuid;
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

  v_new_client_tx_id := COALESCE(
    p_new_client_tx_id,
    CASE
      WHEN p_replacement IS NOT NULL AND jsonb_typeof(p_replacement) = 'object'
      THEN NULLIF(btrim(p_replacement->>'client_tx_id', E' \t\r\n'), '')::uuid
      ELSE NULL
    END
  );

  IF v_existing.status = 'VOIDED' THEN
    -- Idempotent retry: if this exact replacement client_tx_id already succeeded,
    -- return its UUID cleanly instead of failing with ALREADY_VOIDED.
    IF v_new_client_tx_id IS NOT NULL THEN
      SELECT je.id
      INTO v_idempotent_id
      FROM public.journal_entries AS je
      WHERE je.family_id = v_existing.family_id
        AND je.client_tx_id = v_new_client_tx_id
      LIMIT 1;

      IF v_idempotent_id IS NOT NULL THEN
        RETURN v_idempotent_id;
      END IF;
    END IF;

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

  v_new_client_tx_id := COALESCE(v_new_client_tx_id, gen_random_uuid());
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

  UPDATE public.journal_entries
  SET created_at = v_existing.created_at
  WHERE id = v_new_entry_id;

  RETURN v_new_entry_id;
END;
$function$;
