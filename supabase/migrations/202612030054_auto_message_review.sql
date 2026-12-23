-- PLAN #29: approve auto messages instead of deleting and re-typing them.
--  * pending_sms_entries.merchant: shop name read from the message
--  * _merchant_category: the category last used for a shop
--  * _message_duplicate: a message or entry with the same amount within a day
--  * review_messages: both of the above for the app's inboxes
--  * convert_expense_to_due: turn a saved expense into money lent to a person

ALTER TABLE public.pending_sms_entries
  ADD COLUMN IF NOT EXISTS merchant text NOT NULL DEFAULT '';

CREATE OR REPLACE FUNCTION public._merchant_key(p_name text)
RETURNS text
LANGUAGE sql
IMMUTABLE
SET search_path TO 'public'
AS $$
  SELECT regexp_replace(lower(COALESCE(p_name, '')), '[[:space:][:punct:]]+', '', 'g');
$$;

-- The category last chosen for a shop, following later edits. NULL if unknown.
CREATE OR REPLACE FUNCTION public._merchant_category(
  p_family_id uuid,
  p_merchant text,
  p_tx_kind text
) RETURNS uuid
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'public'
AS $$
  WITH RECURSIVE k AS (
    SELECT public._merchant_key(p_merchant) AS key
  ),
  chain AS (
    SELECT p.journal_entry_id AS entry_id
    FROM public.pending_sms_entries AS p, k
    WHERE p.family_id = p_family_id
      AND p.journal_entry_id IS NOT NULL
      AND public._merchant_key(p.merchant) = k.key
    UNION
    SELECT je.id
    FROM public.journal_entries AS je
    JOIN chain AS c ON je.replaces_entry_id = c.entry_id
  ),
  found AS (
    SELECT entry_id FROM chain
    UNION
    -- Entries saved from the phone inbox ("bKash · SHOP") or typed by hand.
    SELECT je.id
    FROM public.journal_entries AS je, k
    WHERE je.family_id = p_family_id
      AND je.status = 'POSTED'
      AND k.key IN (
        public._merchant_key(je.description),
        public._merchant_key(regexp_replace(je.description, '^.* · ', ''))
      )
  )
  SELECT a.id
  FROM found AS f
  JOIN public.journal_entries AS je ON je.id = f.entry_id
  JOIN public.journal_lines AS jl ON jl.journal_entry_id = je.id
  JOIN public.accounts AS a ON a.id = jl.account_id
  LEFT JOIN public.journal_entries AS old ON old.id = je.replaces_entry_id
  CROSS JOIN k
  WHERE je.family_id = p_family_id
    AND je.status = 'POSTED'
    AND je.transfer_subtype IS NULL
    AND p_tx_kind IN ('EXPENSE', 'INCOME')
    AND je.tx_kind::text = p_tx_kind
    AND a.account_type::text = p_tx_kind
    AND a.subtype = 'CATEGORY'
    AND NOT a.is_archived
    AND NOT a.is_system
    AND length(k.key) >= 3
    AND k.key ~ '[^0-9]'
  ORDER BY COALESCE(old.voided_at, je.created_at) DESC
  LIMIT 1;
$$;

-- Another waiting message or saved entry that may be the same purchase.
CREATE OR REPLACE FUNCTION public._message_duplicate(
  p_family_id uuid,
  p_tx_kind text,
  p_amount_paisa bigint,
  p_entry_date date,
  p_exclude_message_id uuid DEFAULT NULL
) RETURNS jsonb
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'public'
AS $$
  SELECT d.j
  FROM (
    SELECT 1 AS rank, je.created_at AS at, jsonb_build_object(
      'kind', 'ENTRY', 'id', je.id, 'entry_date', je.entry_date, 'description', je.description
    ) AS j
    FROM public.journal_entries AS je
    WHERE je.family_id = p_family_id
      AND je.status = 'POSTED'
      AND je.tx_kind IN ('EXPENSE', 'INCOME', 'TRANSFER')
      AND (je.tx_kind = 'TRANSFER' OR p_tx_kind = 'TRANSFER' OR je.tx_kind::text = p_tx_kind)
      AND je.entry_date BETWEEN p_entry_date - 1 AND p_entry_date + 1
      AND EXISTS (
        SELECT 1 FROM public.journal_lines AS jl
        WHERE jl.journal_entry_id = je.id
          AND p_amount_paisa IN (jl.debit_paisa, jl.credit_paisa)
      )
    UNION ALL
    SELECT 2, p.created_at, jsonb_build_object(
      'kind', 'MESSAGE', 'id', p.id, 'entry_date', p.entry_date, 'description', p.description
    )
    FROM public.pending_sms_entries AS p
    WHERE p.family_id = p_family_id
      AND p.status = 'PENDING'
      AND p.id IS DISTINCT FROM p_exclude_message_id
      AND p.amount_paisa = p_amount_paisa
      AND (p.tx_kind = 'TRANSFER' OR p_tx_kind = 'TRANSFER' OR p.tx_kind = p_tx_kind)
      AND p.entry_date BETWEEN p_entry_date - 1 AND p_entry_date + 1
  ) AS d
  WHERE p_amount_paisa > 0
  ORDER BY d.rank, d.at DESC
  LIMIT 1;
$$;

-- For each {key, tx_kind, amount_paisa, entry_date, merchant, message_id}:
-- {key, category_account_id, duplicate}.
CREATE OR REPLACE FUNCTION public.review_messages(p_family_id uuid, p_items jsonb)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public'
AS $$
DECLARE
  v_caller public.family_members;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;
  v_caller := public.current_active_member(p_family_id);
  IF v_caller.id IS NULL THEN
    RAISE EXCEPTION 'FORBIDDEN_NOT_MEMBER: User is not an active member of this family';
  END IF;
  IF p_items IS NULL OR jsonb_typeof(p_items) <> 'array' OR jsonb_array_length(p_items) > 60 THEN
    RAISE EXCEPTION 'INVALID_INPUT: p_items must be an array of at most 60 messages';
  END IF;

  RETURN COALESCE((
    SELECT jsonb_agg(jsonb_build_object(
      'key', i->>'key',
      'category_account_id', public._merchant_category(p_family_id, i->>'merchant', i->>'tx_kind'),
      'duplicate', public._message_duplicate(
        p_family_id, i->>'tx_kind', (i->>'amount_paisa')::bigint,
        (i->>'entry_date')::date, NULLIF(i->>'message_id', '')::uuid
      )
    ))
    FROM jsonb_array_elements(p_items) AS i
  ), '[]'::jsonb);
END;
$$;

-- Turns a saved expense into money lent to a person, in one step.
CREATE OR REPLACE FUNCTION public.convert_expense_to_due(
  p_entry_id uuid,
  p_client_tx_id uuid,
  p_contact_id uuid
) RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'extensions'
AS $$
DECLARE
  v_entry public.journal_entries;
  v_caller public.family_members;
  v_amount bigint;
  v_account uuid;
  v_new_id uuid;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;
  IF p_entry_id IS NULL OR p_client_tx_id IS NULL OR p_contact_id IS NULL THEN
    RAISE EXCEPTION 'INVALID_INPUT: entry, client_tx_id and person are required';
  END IF;

  SELECT * INTO v_entry FROM public.journal_entries WHERE id = p_entry_id FOR UPDATE;
  IF v_entry.id IS NULL THEN
    RAISE EXCEPTION 'ENTRY_NOT_FOUND: Journal entry not found';
  END IF;
  v_caller := public.current_active_member(v_entry.family_id);
  IF v_caller.id IS NULL THEN
    RAISE EXCEPTION 'FORBIDDEN_NOT_MEMBER: User is not an active member of this family';
  END IF;

  -- A retry after a lost reply returns the loan already made.
  SELECT je.id INTO v_new_id
  FROM public.journal_entries AS je
  WHERE je.family_id = v_entry.family_id
    AND je.client_tx_id = p_client_tx_id
    AND je.replaces_entry_id = p_entry_id;
  IF v_new_id IS NOT NULL THEN
    RETURN v_new_id;
  END IF;

  IF v_entry.tx_kind <> 'EXPENSE' OR v_entry.transfer_subtype IS NOT NULL THEN
    RAISE EXCEPTION 'NOT_CONVERTIBLE: Only a plain expense can become a loan';
  END IF;

  -- Exactly one category line and one paying account.
  SELECT max(jl.credit_paisa), (array_agg(jl.account_id) FILTER (WHERE jl.credit_paisa > 0))[1]
  INTO v_amount, v_account
  FROM public.journal_lines AS jl
  WHERE jl.journal_entry_id = p_entry_id
  HAVING count(*) = 2 AND count(*) FILTER (WHERE jl.credit_paisa > 0) = 1;
  IF v_account IS NULL
     OR EXISTS (SELECT 1 FROM public.credit_card_emis WHERE source_entry_id = p_entry_id)
     OR EXISTS (SELECT 1 FROM public.investment_payments WHERE journal_entry_id = p_entry_id)
     OR EXISTS (SELECT 1 FROM public.dream_goal_contributions WHERE journal_entry_id = p_entry_id) THEN
    RAISE EXCEPTION 'NOT_CONVERTIBLE: This expense has several parts or is linked to something else';
  END IF;

  -- Checks the month lock, ownership and the 24-hour rule.
  PERFORM public.void_or_replace_transaction(p_entry_id, NULL, NULL);

  v_new_id := public.record_personal_due(
    v_entry.family_id, p_client_tx_id, p_contact_id, 'LEND', v_amount, v_account,
    v_entry.entry_date, v_entry.description, NULL, v_entry.attributed_member_id
  );

  UPDATE public.journal_entries
  SET replaces_entry_id = p_entry_id, created_at = v_entry.created_at
  WHERE id = v_new_id;
  UPDATE public.entry_receipts SET entry_id = v_new_id WHERE entry_id = p_entry_id;
  UPDATE public.pending_sms_entries SET journal_entry_id = v_new_id WHERE journal_entry_id = p_entry_id;
  UPDATE public.shopping_lists SET posted_journal_entry_id = v_new_id WHERE posted_journal_entry_id = p_entry_id;
  UPDATE public.recurring_bills SET last_paid_entry_id = v_new_id WHERE last_paid_entry_id = p_entry_id;

  RETURN v_new_id;
END;
$$;

REVOKE ALL ON FUNCTION public._merchant_key(text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public._merchant_category(uuid, text, text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public._message_duplicate(uuid, text, bigint, date, uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.review_messages(uuid, jsonb) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.convert_expense_to_due(uuid, uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public._merchant_key(text) TO service_role;
GRANT EXECUTE ON FUNCTION public._merchant_category(uuid, text, text) TO service_role;
GRANT EXECUTE ON FUNCTION public._message_duplicate(uuid, text, bigint, date, uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.review_messages(uuid, jsonb) TO authenticated;
GRANT EXECUTE ON FUNCTION public.convert_expense_to_due(uuid, uuid, uuid) TO authenticated;
