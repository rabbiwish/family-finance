-- Edit a ধার-দেনা entry: void the old entry (same permission and month-lock
-- rules as void_or_replace_transaction) and record the corrected one with the
-- same person and action, in one transaction. The new entry points back to the
-- old one through replaces_entry_id.

CREATE OR REPLACE FUNCTION public.edit_personal_due(
  p_entry_id uuid,
  p_new_client_tx_id uuid,
  p_amount_paisa bigint,
  p_cash_account_id uuid,
  p_entry_date date,
  p_description text DEFAULT '',
  p_due_date date DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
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

  -- Void first (checks role, 24h member window and month lock), so a reducing
  -- action can be re-recorded against the freed balance.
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

  UPDATE public.journal_entries SET replaces_entry_id = p_entry_id WHERE id = v_new_id;

  RETURN v_new_id;
END;
$$;

REVOKE ALL ON FUNCTION public.edit_personal_due(uuid, uuid, bigint, uuid, date, text, date) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.edit_personal_due(uuid, uuid, bigint, uuid, date, text, date) TO authenticated;

-- History rows also carry the cash/bank account id so the edit form can preselect it.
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
      je.created_by_member_id,
      je.attributed_member_id, fm.display_name AS attributed_member_name,
      jl.debit_paisa + jl.credit_paisa AS amount_paisa,
      other.account_id AS other_account_id,
      other.name AS other_account_name,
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
    LEFT JOIN LATERAL (
      SELECT jl2.account_id, a2.name
      FROM public.journal_lines AS jl2
      JOIN public.accounts AS a2 ON a2.id = jl2.account_id
      WHERE jl2.journal_entry_id = je.id AND jl2.account_id <> jl.account_id
      LIMIT 1
    ) AS other ON true
    WHERE je.family_id = p_family_id
      AND je.status = 'POSTED'
      AND jl.account_id IN (v_contact.receivable_account_id, v_contact.payable_account_id, v_contact.deposit_held_account_id)
  ) AS h;

  RETURN v_result;
END;
$$;

-- Which person a ধার-দেনা entry belongs to (used to open the edit form from
-- the Transactions list).
CREATE OR REPLACE FUNCTION public.get_personal_due_entry_contact(p_entry_id uuid)
RETURNS uuid
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_entry public.journal_entries;
  v_contact_id uuid;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;
  SELECT * INTO v_entry FROM public.journal_entries WHERE id = p_entry_id;
  IF v_entry.id IS NULL OR public.current_active_member(v_entry.family_id) IS NULL THEN
    RAISE EXCEPTION 'ENTRY_NOT_FOUND: Journal entry not found';
  END IF;
  SELECT c.id INTO v_contact_id
  FROM public.personal_contacts AS c
  WHERE c.family_id = v_entry.family_id
    AND EXISTS (
      SELECT 1 FROM public.journal_lines AS jl
      WHERE jl.journal_entry_id = v_entry.id
        AND jl.account_id IN (c.receivable_account_id, c.payable_account_id, c.deposit_held_account_id)
    )
  LIMIT 1;
  RETURN v_contact_id;
END;
$$;

REVOKE ALL ON FUNCTION public.get_personal_due_entry_contact(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_personal_due_entry_contact(uuid) TO authenticated;
