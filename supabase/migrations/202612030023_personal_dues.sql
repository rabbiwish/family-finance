-- ধার-দেনা ও আমানত (personal dues), part 2.
--
-- Informal lending/borrowing with friends and relatives, and money held for
-- (or left with) someone. One row per person in personal_contacts; the ledger
-- side uses per-person accounts created on first use:
--   RECEIVABLE   (ASSET)      what the person owes us (lent / our deposit with them)
--   PAYABLE      (LIABILITY)  what we owe the person (borrowed)
--   DEPOSIT_HELD (LIABILITY)  the person's money we keep for them (আমানত)
-- Lending, borrowing and deposits are transfers (no income/expense). Only a
-- write-off (we forgive / it is lost) is an expense and only a forgiven debt
-- is income. Every entry carries transfer_subtype = PERSONAL_DUE.

-- 1) Allow the new account subtypes.
ALTER TABLE public.accounts DROP CONSTRAINT IF EXISTS accounts_valid_type_subtype;
ALTER TABLE public.accounts ADD CONSTRAINT accounts_valid_type_subtype CHECK (
  (account_type = 'ASSET' AND subtype IN ('CASH', 'BANK', 'MFS', 'SAVINGS', 'FIXED_ASSET', 'RECEIVABLE'))
  OR (account_type = 'LIABILITY' AND subtype IN ('LOAN', 'CREDIT_CARD', 'PAYABLE', 'DEPOSIT_HELD'))
  OR (account_type = 'EQUITY' AND subtype = 'SYSTEM_EQUITY')
  OR (account_type IN ('INCOME', 'EXPENSE') AND subtype = 'CATEGORY')
);

-- 2) People.
CREATE TABLE public.personal_contacts (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  family_id uuid NOT NULL REFERENCES public.families (id) ON DELETE CASCADE,
  name text NOT NULL CHECK (btrim(name) <> ''),
  phone text NOT NULL DEFAULT '',
  relation text NOT NULL DEFAULT '',
  note text NOT NULL DEFAULT '',
  receivable_account_id uuid REFERENCES public.accounts (id) ON DELETE SET NULL,
  payable_account_id uuid REFERENCES public.accounts (id) ON DELETE SET NULL,
  deposit_held_account_id uuid REFERENCES public.accounts (id) ON DELETE SET NULL,
  due_date date,
  is_archived boolean NOT NULL DEFAULT false,
  created_by_member_id uuid NOT NULL REFERENCES public.family_members (id),
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX idx_personal_contacts_family ON public.personal_contacts (family_id);

ALTER TABLE public.personal_contacts ENABLE ROW LEVEL SECURITY;

CREATE POLICY personal_contacts_select_active_member
  ON public.personal_contacts
  FOR SELECT
  TO authenticated
  USING (public.current_active_member(family_id) IS NOT NULL);

REVOKE ALL ON public.personal_contacts FROM anon;
REVOKE INSERT, UPDATE, DELETE ON public.personal_contacts FROM authenticated;

-- 3) Balance of one account as of today (ASSET: debit - credit, else credit - debit).
CREATE OR REPLACE FUNCTION public._personal_due_balance(p_account_id uuid)
RETURNS bigint
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, extensions
AS $$
  SELECT COALESCE(SUM(
    CASE WHEN a.account_type = 'ASSET'
      THEN jl.debit_paisa - jl.credit_paisa
      ELSE jl.credit_paisa - jl.debit_paisa
    END
  ), 0)::bigint
  FROM public.journal_lines AS jl
  JOIN public.journal_entries AS je ON je.id = jl.journal_entry_id
  JOIN public.accounts AS a ON a.id = jl.account_id
  WHERE jl.account_id = p_account_id
    AND je.status = 'POSTED';
$$;

REVOKE ALL ON FUNCTION public._personal_due_balance(uuid) FROM PUBLIC, anon, authenticated;

-- 4) Create or edit a person. Any active member may do this.
CREATE OR REPLACE FUNCTION public.save_personal_contact(
  p_family_id uuid,
  p_contact_id uuid,
  p_data jsonb
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_caller public.family_members;
  v_contact public.personal_contacts;
  v_name text;
  v_id uuid;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;
  IF p_family_id IS NULL OR p_data IS NULL OR jsonb_typeof(p_data) <> 'object' THEN
    RAISE EXCEPTION 'INVALID_INPUT: p_family_id and p_data object are required';
  END IF;
  v_caller := public.current_active_member(p_family_id);
  IF v_caller.id IS NULL THEN
    RAISE EXCEPTION 'FORBIDDEN_NOT_MEMBER: User is not an active member of this family';
  END IF;

  v_name := NULLIF(btrim(COALESCE(p_data->>'name', ''), E' \t\r\n'), '');

  IF p_contact_id IS NULL THEN
    IF v_name IS NULL THEN
      RAISE EXCEPTION 'INVALID_INPUT: Name must be non-blank';
    END IF;
    INSERT INTO public.personal_contacts (
      family_id, name, phone, relation, note, due_date, created_by_member_id
    ) VALUES (
      p_family_id, v_name,
      COALESCE(btrim(p_data->>'phone'), ''),
      COALESCE(btrim(p_data->>'relation'), ''),
      COALESCE(p_data->>'note', ''),
      NULLIF(p_data->>'due_date', '')::date,
      v_caller.id
    )
    RETURNING id INTO v_id;
    RETURN v_id;
  END IF;

  SELECT * INTO v_contact
  FROM public.personal_contacts
  WHERE id = p_contact_id AND family_id = p_family_id
  FOR UPDATE;
  IF v_contact.id IS NULL THEN
    RAISE EXCEPTION 'CONTACT_NOT_FOUND: Person not found';
  END IF;

  UPDATE public.personal_contacts
  SET
    name = COALESCE(v_name, name),
    phone = CASE WHEN p_data ? 'phone' THEN COALESCE(btrim(p_data->>'phone'), '') ELSE phone END,
    relation = CASE WHEN p_data ? 'relation' THEN COALESCE(btrim(p_data->>'relation'), '') ELSE relation END,
    note = CASE WHEN p_data ? 'note' THEN COALESCE(p_data->>'note', '') ELSE note END,
    due_date = CASE WHEN p_data ? 'due_date' THEN NULLIF(p_data->>'due_date', '')::date ELSE due_date END,
    is_archived = CASE WHEN p_data ? 'is_archived' THEN COALESCE((p_data->>'is_archived')::boolean, false) ELSE is_archived END
  WHERE id = p_contact_id;

  -- Keep the linked account names in step with the person's name.
  IF v_name IS NOT NULL AND v_name <> v_contact.name THEN
    UPDATE public.accounts SET name = 'পাওনা: ' || v_name WHERE id = v_contact.receivable_account_id;
    UPDATE public.accounts SET name = 'দেনা: ' || v_name WHERE id = v_contact.payable_account_id;
    UPDATE public.accounts SET name = 'আমানত: ' || v_name WHERE id = v_contact.deposit_held_account_id;
  END IF;
  RETURN p_contact_id;
END;
$$;

REVOKE ALL ON FUNCTION public.save_personal_contact(uuid, uuid, jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.save_personal_contact(uuid, uuid, jsonb) TO authenticated;

-- 5) Record one ধার-দেনা event.
-- p_action:
--   LEND            Dr RECEIVABLE   Cr cash      (ধার দিলাম)
--   COLLECT         Dr cash         Cr RECEIVABLE (ফেরত পেলাম)
--   DEPOSIT_GIVE    Dr RECEIVABLE   Cr cash      (তার কাছে আমানত রাখলাম)
--   DEPOSIT_RECEIVE Dr cash         Cr RECEIVABLE (রাখা আমানত ফেরত পেলাম)
--   BORROW          Dr cash         Cr PAYABLE   (ধার নিলাম)
--   REPAY           Dr PAYABLE      Cr cash      (ফেরত দিলাম)
--   HOLD_IN         Dr cash         Cr DEPOSIT_HELD (আমানত রাখল)
--   HOLD_OUT        Dr DEPOSIT_HELD Cr cash      (আমানত ফেরত দিলাম)
--   WRITE_OFF       Dr EXPENSE "অনাদায়ী ধার" Cr RECEIVABLE (মাফ/অনাদায়ী)
--   FORGIVEN        Dr PAYABLE      Cr INCOME "মওকুফ হওয়া ধার"
CREATE OR REPLACE FUNCTION public.record_personal_due(
  p_family_id uuid,
  p_client_tx_id uuid,
  p_contact_id uuid,
  p_action text,
  p_amount_paisa bigint,
  p_cash_account_id uuid,
  p_entry_date date,
  p_description text DEFAULT '',
  p_due_date date DEFAULT NULL,
  p_attributed_member_id uuid DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_caller public.family_members;
  v_contact public.personal_contacts;
  v_cash public.accounts;
  v_action text := upper(btrim(COALESCE(p_action, '')));
  v_needs_cash boolean;
  v_party_kind text;   -- RECEIVABLE / PAYABLE / DEPOSIT_HELD
  v_party_id uuid;
  v_party_balance bigint;
  v_cat_id uuid;
  v_tx_kind public.tx_kind;
  v_debit_id uuid;
  v_credit_id uuid;
  v_attr uuid;
  v_entry_id uuid;
  v_desc text;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;
  IF p_family_id IS NULL OR p_client_tx_id IS NULL OR p_contact_id IS NULL OR p_entry_date IS NULL THEN
    RAISE EXCEPTION 'INVALID_INPUT: family, client_tx_id, person and date are required';
  END IF;
  IF p_amount_paisa IS NULL OR p_amount_paisa <= 0 THEN
    RAISE EXCEPTION 'INVALID_AMOUNT: Amount must be greater than 0';
  END IF;
  IF v_action NOT IN ('LEND', 'COLLECT', 'DEPOSIT_GIVE', 'DEPOSIT_RECEIVE', 'BORROW', 'REPAY',
                      'HOLD_IN', 'HOLD_OUT', 'WRITE_OFF', 'FORGIVEN') THEN
    RAISE EXCEPTION 'INVALID_INPUT: Unknown action %', p_action;
  END IF;

  v_caller := public.current_active_member(p_family_id);
  IF v_caller.id IS NULL THEN
    RAISE EXCEPTION 'FORBIDDEN_NOT_MEMBER: User is not an active member of this family';
  END IF;

  -- Idempotent retry.
  SELECT je.id INTO v_entry_id
  FROM public.journal_entries AS je
  WHERE je.family_id = p_family_id AND je.client_tx_id = p_client_tx_id;
  IF v_entry_id IS NOT NULL THEN
    RETURN v_entry_id;
  END IF;

  PERFORM public._assert_entry_date_unlocked(p_family_id, p_entry_date);

  SELECT * INTO v_contact
  FROM public.personal_contacts
  WHERE id = p_contact_id AND family_id = p_family_id
  FOR UPDATE;
  IF v_contact.id IS NULL THEN
    RAISE EXCEPTION 'CONTACT_NOT_FOUND: Person not found';
  END IF;

  IF v_caller.role = 'MEMBER' THEN
    IF p_attributed_member_id IS NOT NULL AND p_attributed_member_id <> v_caller.id THEN
      RAISE EXCEPTION 'FORBIDDEN_ATTRIBUTION: Members cannot attribute entries to another member';
    END IF;
    v_attr := v_caller.id;
  ELSE
    v_attr := COALESCE(p_attributed_member_id, v_caller.id);
    IF NOT EXISTS (
      SELECT 1 FROM public.family_members AS fm
      WHERE fm.id = v_attr AND fm.family_id = p_family_id
    ) THEN
      RAISE EXCEPTION 'INVALID_ATTRIBUTED_MEMBER: Attributed member does not belong to this family';
    END IF;
  END IF;

  v_needs_cash := v_action NOT IN ('WRITE_OFF', 'FORGIVEN');
  IF v_needs_cash THEN
    SELECT * INTO v_cash FROM public.accounts WHERE id = p_cash_account_id;
    IF v_cash.id IS NULL OR v_cash.family_id <> p_family_id THEN
      RAISE EXCEPTION 'ACCOUNT_NOT_IN_FAMILY: Cash account does not belong to this family';
    END IF;
    IF v_cash.is_archived THEN
      RAISE EXCEPTION 'ACCOUNT_ARCHIVED: Cash account is archived';
    END IF;
    IF NOT (v_cash.account_type = 'ASSET' AND v_cash.subtype IN ('CASH', 'BANK', 'MFS')) THEN
      RAISE EXCEPTION 'INVALID_ACCOUNT_PAIRING: Choose a cash, bank or mobile wallet account';
    END IF;
    IF v_caller.role = 'MEMBER' AND v_cash.owner_member_id IS NOT NULL AND v_cash.owner_member_id <> v_caller.id THEN
      RAISE EXCEPTION 'FORBIDDEN_ACCOUNT_OR_TX: Members can only use their own or joint accounts';
    END IF;
  END IF;

  v_party_kind := CASE
    WHEN v_action IN ('LEND', 'COLLECT', 'DEPOSIT_GIVE', 'DEPOSIT_RECEIVE', 'WRITE_OFF') THEN 'RECEIVABLE'
    WHEN v_action IN ('BORROW', 'REPAY', 'FORGIVEN') THEN 'PAYABLE'
    ELSE 'DEPOSIT_HELD'
  END;

  v_party_id := CASE v_party_kind
    WHEN 'RECEIVABLE' THEN v_contact.receivable_account_id
    WHEN 'PAYABLE' THEN v_contact.payable_account_id
    ELSE v_contact.deposit_held_account_id
  END;

  -- Reducing actions need an open balance at least as large as the amount.
  IF v_action IN ('COLLECT', 'DEPOSIT_RECEIVE', 'REPAY', 'HOLD_OUT', 'WRITE_OFF', 'FORGIVEN') THEN
    v_party_balance := CASE WHEN v_party_id IS NULL THEN 0 ELSE public._personal_due_balance(v_party_id) END;
    IF p_amount_paisa > v_party_balance THEN
      RAISE EXCEPTION 'EXCEEDS_BALANCE: Amount % is more than the open balance %', p_amount_paisa, v_party_balance;
    END IF;
  END IF;

  -- Create the person's account on first use.
  IF v_party_id IS NULL THEN
    INSERT INTO public.accounts (family_id, name, account_type, subtype, is_system)
    VALUES (
      p_family_id,
      CASE v_party_kind
        WHEN 'RECEIVABLE' THEN 'পাওনা: '
        WHEN 'PAYABLE' THEN 'দেনা: '
        ELSE 'আমানত: '
      END || v_contact.name,
      CASE WHEN v_party_kind = 'RECEIVABLE' THEN 'ASSET'::public.account_type ELSE 'LIABILITY'::public.account_type END,
      v_party_kind::public.account_subtype,
      false
    )
    RETURNING id INTO v_party_id;

    UPDATE public.personal_contacts
    SET
      receivable_account_id = CASE WHEN v_party_kind = 'RECEIVABLE' THEN v_party_id ELSE receivable_account_id END,
      payable_account_id = CASE WHEN v_party_kind = 'PAYABLE' THEN v_party_id ELSE payable_account_id END,
      deposit_held_account_id = CASE WHEN v_party_kind = 'DEPOSIT_HELD' THEN v_party_id ELSE deposit_held_account_id END
    WHERE id = v_contact.id;
  END IF;

  -- Category for write-off / forgiveness, created on first use.
  IF v_action = 'WRITE_OFF' THEN
    SELECT id INTO v_cat_id FROM public.accounts
    WHERE family_id = p_family_id AND account_type = 'EXPENSE' AND subtype = 'CATEGORY'
      AND name = 'অনাদায়ী ধার' LIMIT 1;
    IF v_cat_id IS NULL THEN
      INSERT INTO public.accounts (family_id, name, account_type, subtype, is_system, sort_order)
      VALUES (p_family_id, 'অনাদায়ী ধার', 'EXPENSE', 'CATEGORY', false, 990)
      RETURNING id INTO v_cat_id;
    END IF;
  ELSIF v_action = 'FORGIVEN' THEN
    SELECT id INTO v_cat_id FROM public.accounts
    WHERE family_id = p_family_id AND account_type = 'INCOME' AND subtype = 'CATEGORY'
      AND name = 'মওকুফ হওয়া ধার' LIMIT 1;
    IF v_cat_id IS NULL THEN
      INSERT INTO public.accounts (family_id, name, account_type, subtype, is_system, sort_order)
      VALUES (p_family_id, 'মওকুফ হওয়া ধার', 'INCOME', 'CATEGORY', false, 990)
      RETURNING id INTO v_cat_id;
    END IF;
  END IF;

  v_tx_kind := CASE v_action
    WHEN 'WRITE_OFF' THEN 'EXPENSE'::public.tx_kind
    WHEN 'FORGIVEN' THEN 'INCOME'::public.tx_kind
    ELSE 'TRANSFER'::public.tx_kind
  END;

  CASE v_action
    WHEN 'LEND' THEN v_debit_id := v_party_id; v_credit_id := v_cash.id;
    WHEN 'DEPOSIT_GIVE' THEN v_debit_id := v_party_id; v_credit_id := v_cash.id;
    WHEN 'COLLECT' THEN v_debit_id := v_cash.id; v_credit_id := v_party_id;
    WHEN 'DEPOSIT_RECEIVE' THEN v_debit_id := v_cash.id; v_credit_id := v_party_id;
    WHEN 'BORROW' THEN v_debit_id := v_cash.id; v_credit_id := v_party_id;
    WHEN 'REPAY' THEN v_debit_id := v_party_id; v_credit_id := v_cash.id;
    WHEN 'HOLD_IN' THEN v_debit_id := v_cash.id; v_credit_id := v_party_id;
    WHEN 'HOLD_OUT' THEN v_debit_id := v_party_id; v_credit_id := v_cash.id;
    WHEN 'WRITE_OFF' THEN v_debit_id := v_cat_id; v_credit_id := v_party_id;
    WHEN 'FORGIVEN' THEN v_debit_id := v_party_id; v_credit_id := v_cat_id;
  END CASE;

  v_desc := COALESCE(btrim(p_description, E' \t\r\n'), '');

  INSERT INTO public.journal_entries (
    family_id, client_tx_id, entry_date, tx_kind, transfer_subtype, description,
    created_by_member_id, attributed_member_id
  ) VALUES (
    p_family_id, p_client_tx_id, p_entry_date, v_tx_kind, 'PERSONAL_DUE', v_desc,
    v_caller.id, v_attr
  )
  RETURNING id INTO v_entry_id;

  INSERT INTO public.journal_lines (journal_entry_id, account_id, debit_paisa, credit_paisa)
  VALUES
    (v_entry_id, v_debit_id, p_amount_paisa, 0),
    (v_entry_id, v_credit_id, 0, p_amount_paisa);

  -- Due date: set when lending/borrowing with a date; cleared once nothing is open.
  IF p_due_date IS NOT NULL AND v_action IN ('LEND', 'BORROW', 'DEPOSIT_GIVE') THEN
    UPDATE public.personal_contacts SET due_date = p_due_date, is_archived = false WHERE id = v_contact.id;
  ELSE
    UPDATE public.personal_contacts SET is_archived = false WHERE id = v_contact.id AND is_archived;
  END IF;

  SELECT * INTO v_contact FROM public.personal_contacts WHERE id = p_contact_id;
  IF (v_contact.receivable_account_id IS NULL OR public._personal_due_balance(v_contact.receivable_account_id) = 0)
     AND (v_contact.payable_account_id IS NULL OR public._personal_due_balance(v_contact.payable_account_id) = 0) THEN
    UPDATE public.personal_contacts SET due_date = NULL WHERE id = v_contact.id;
  END IF;

  RETURN v_entry_id;
END;
$$;

REVOKE ALL ON FUNCTION public.record_personal_due(uuid, uuid, uuid, text, bigint, uuid, date, text, date, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.record_personal_due(uuid, uuid, uuid, text, bigint, uuid, date, text, date, uuid) TO authenticated;

-- 6) People with balances (paisa): receivable = they owe us, payable = we owe
--    them, held = their money with us.
CREATE OR REPLACE FUNCTION public.list_personal_dues(p_family_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_caller public.family_members;
  v_result jsonb;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;
  v_caller := public.current_active_member(p_family_id);
  IF v_caller.id IS NULL THEN
    RAISE EXCEPTION 'FORBIDDEN_NOT_MEMBER: User is not an active member of this family';
  END IF;

  SELECT COALESCE(jsonb_agg(row_to_json(t)::jsonb ORDER BY t.sort_key DESC, t.name), '[]'::jsonb)
  INTO v_result
  FROM (
    SELECT
      c.id, c.name, c.phone, c.relation, c.note, c.due_date, c.is_archived, c.created_at,
      c.receivable_account_id, c.payable_account_id, c.deposit_held_account_id,
      CASE WHEN c.receivable_account_id IS NULL THEN 0 ELSE public._personal_due_balance(c.receivable_account_id) END AS receivable_paisa,
      CASE WHEN c.payable_account_id IS NULL THEN 0 ELSE public._personal_due_balance(c.payable_account_id) END AS payable_paisa,
      CASE WHEN c.deposit_held_account_id IS NULL THEN 0 ELSE public._personal_due_balance(c.deposit_held_account_id) END AS held_paisa,
      (
        SELECT max(je.entry_date)
        FROM public.journal_entries AS je
        JOIN public.journal_lines AS jl ON jl.journal_entry_id = je.id
        WHERE je.status = 'POSTED'
          AND jl.account_id IN (c.receivable_account_id, c.payable_account_id, c.deposit_held_account_id)
      ) AS last_activity_date,
      COALESCE((
        SELECT max(je.created_at)
        FROM public.journal_entries AS je
        JOIN public.journal_lines AS jl ON jl.journal_entry_id = je.id
        WHERE je.status = 'POSTED'
          AND jl.account_id IN (c.receivable_account_id, c.payable_account_id, c.deposit_held_account_id)
      ), c.created_at) AS sort_key
    FROM public.personal_contacts AS c
    WHERE c.family_id = p_family_id
  ) AS t;

  RETURN v_result;
END;
$$;

REVOKE ALL ON FUNCTION public.list_personal_dues(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.list_personal_dues(uuid) TO authenticated;

-- 7) One person's history, newest first, with the action of each entry.
CREATE OR REPLACE FUNCTION public.get_personal_due_history(
  p_family_id uuid,
  p_contact_id uuid
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_caller public.family_members;
  v_contact public.personal_contacts;
  v_result jsonb;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;
  v_caller := public.current_active_member(p_family_id);
  IF v_caller.id IS NULL THEN
    RAISE EXCEPTION 'FORBIDDEN_NOT_MEMBER: User is not an active member of this family';
  END IF;
  SELECT * INTO v_contact FROM public.personal_contacts
  WHERE id = p_contact_id AND family_id = p_family_id;
  IF v_contact.id IS NULL THEN
    RAISE EXCEPTION 'CONTACT_NOT_FOUND: Person not found';
  END IF;

  SELECT COALESCE(jsonb_agg(row_to_json(h)::jsonb ORDER BY h.entry_date DESC, h.created_at DESC), '[]'::jsonb)
  INTO v_result
  FROM (
    SELECT
      je.id, je.entry_date, je.created_at, je.description, je.tx_kind,
      je.attributed_member_id, fm.display_name AS attributed_member_name,
      jl.debit_paisa + jl.credit_paisa AS amount_paisa,
      (
        SELECT a2.name FROM public.journal_lines AS jl2
        JOIN public.accounts AS a2 ON a2.id = jl2.account_id
        WHERE jl2.journal_entry_id = je.id AND jl2.account_id <> jl.account_id
        LIMIT 1
      ) AS other_account_name,
      CASE
        WHEN jl.account_id = v_contact.receivable_account_id AND jl.debit_paisa > 0 THEN 'LEND'
        WHEN jl.account_id = v_contact.receivable_account_id AND je.tx_kind = 'EXPENSE' THEN 'WRITE_OFF'
        WHEN jl.account_id = v_contact.receivable_account_id THEN 'COLLECT'
        WHEN jl.account_id = v_contact.payable_account_id AND jl.credit_paisa > 0 THEN 'BORROW'
        WHEN jl.account_id = v_contact.payable_account_id AND je.tx_kind = 'INCOME' THEN 'FORGIVEN'
        WHEN jl.account_id = v_contact.payable_account_id THEN 'REPAY'
        WHEN jl.credit_paisa > 0 THEN 'HOLD_IN'
        ELSE 'HOLD_OUT'
      END AS action
    FROM public.journal_entries AS je
    JOIN public.journal_lines AS jl ON jl.journal_entry_id = je.id
    LEFT JOIN public.family_members AS fm ON fm.id = je.attributed_member_id
    WHERE je.family_id = p_family_id
      AND je.status = 'POSTED'
      AND jl.account_id IN (v_contact.receivable_account_id, v_contact.payable_account_id, v_contact.deposit_held_account_id)
  ) AS h;

  RETURN v_result;
END;
$$;

REVOKE ALL ON FUNCTION public.get_personal_due_history(uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_personal_due_history(uuid, uuid) TO authenticated;
