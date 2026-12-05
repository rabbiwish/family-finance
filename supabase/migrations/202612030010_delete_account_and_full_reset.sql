-- 1) delete_account: Head-only permanent deletion of an asset/liability account
--    together with every journal entry that touches it.
-- 2) reset_family_financial_data now also deletes all non-system asset/liability
--    accounts (system equity accounts and income/expense categories are kept).

CREATE OR REPLACE FUNCTION public.delete_account(
  p_account_id uuid
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_account   public.accounts;
  v_caller    public.family_members;
  v_entry_ids uuid[];
  v_max_lock  date;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;

  SELECT * INTO v_account
  FROM public.accounts AS a
  WHERE a.id = p_account_id
  FOR UPDATE;

  IF v_account.id IS NULL THEN
    RAISE EXCEPTION 'ACCOUNT_NOT_FOUND: Account not found';
  END IF;

  v_caller := public.current_active_member(v_account.family_id);
  IF v_caller.id IS NULL OR v_caller.role IS DISTINCT FROM 'HEAD'::public.member_role THEN
    RAISE EXCEPTION 'FORBIDDEN_HEAD_ONLY: Only active family head can delete accounts';
  END IF;

  IF v_account.is_system THEN
    RAISE EXCEPTION 'CANNOT_DELETE_SYSTEM_ACCOUNT: System equity accounts cannot be deleted';
  END IF;

  IF v_account.account_type NOT IN ('ASSET', 'LIABILITY') THEN
    RAISE EXCEPTION 'INVALID_INPUT: Only asset and liability accounts can be deleted';
  END IF;

  -- Serialize against concurrent ledger writes and lock toggles.
  PERFORM 1 FROM public.families AS f WHERE f.id = v_account.family_id FOR UPDATE;

  SELECT COALESCE(array_agg(DISTINCT jl.journal_entry_id), ARRAY[]::uuid[])
  INTO v_entry_ids
  FROM public.journal_lines AS jl
  WHERE jl.account_id = p_account_id;

  SELECT max(ml.month_end_date) INTO v_max_lock
  FROM public.monthly_locks AS ml
  WHERE ml.family_id = v_account.family_id;

  IF v_max_lock IS NOT NULL AND EXISTS (
    SELECT 1 FROM public.journal_entries AS je
    WHERE je.id = ANY (v_entry_ids) AND je.entry_date <= v_max_lock
  ) THEN
    RAISE EXCEPTION 'MONTH_LOCKED: Account has transactions inside a locked month';
  END IF;

  UPDATE public.journal_entries
  SET replaces_entry_id = NULL
  WHERE replaces_entry_id = ANY (v_entry_ids);

  DELETE FROM public.journal_entries WHERE id = ANY (v_entry_ids);
  DELETE FROM public.accounts WHERE id = p_account_id;
END;
$$;

REVOKE ALL ON FUNCTION public.delete_account(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.delete_account(uuid) TO authenticated;

CREATE OR REPLACE FUNCTION public.reset_family_financial_data(
  p_family_id uuid
)
RETURNS void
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
  IF v_caller.id IS NULL OR v_caller.role IS DISTINCT FROM 'HEAD'::public.member_role THEN
    RAISE EXCEPTION 'FORBIDDEN_HEAD_ONLY: Only active family head can reset family data';
  END IF;

  PERFORM 1 FROM public.families AS f WHERE f.id = p_family_id FOR UPDATE;

  DELETE FROM public.shopping_list_items WHERE family_id = p_family_id;
  DELETE FROM public.shopping_lists      WHERE family_id = p_family_id;
  DELETE FROM public.project_tasks       WHERE family_id = p_family_id;
  DELETE FROM public.projects            WHERE family_id = p_family_id;
  DELETE FROM public.monthly_budgets     WHERE family_id = p_family_id;
  DELETE FROM public.monthly_locks       WHERE family_id = p_family_id;
  -- journal_lines are removed via ON DELETE CASCADE.
  DELETE FROM public.journal_entries     WHERE family_id = p_family_id;
  DELETE FROM public.accounts
  WHERE family_id = p_family_id
    AND is_system = false
    AND account_type IN ('ASSET', 'LIABILITY');
END;
$$;

REVOKE ALL ON FUNCTION public.reset_family_financial_data(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.reset_family_financial_data(uuid) TO authenticated;
