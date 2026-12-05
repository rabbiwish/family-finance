-- Head-only "Reset All Data": permanently erases a family's financial data
-- (journal entries & lines, month locks, budgets, projects/tasks, shopping lists)
-- (superseded by 202612030010 which also deletes accounts) so every
-- account balance returns to zero. Builds on 202612030001-202612030008.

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

  -- Serialize against concurrent ledger writes and lock toggles.
  PERFORM 1
  FROM public.families AS f
  WHERE f.id = p_family_id
  FOR UPDATE;

  DELETE FROM public.shopping_list_items WHERE family_id = p_family_id;
  DELETE FROM public.shopping_lists      WHERE family_id = p_family_id;
  DELETE FROM public.project_tasks       WHERE family_id = p_family_id;
  DELETE FROM public.projects            WHERE family_id = p_family_id;
  DELETE FROM public.monthly_budgets     WHERE family_id = p_family_id;
  DELETE FROM public.monthly_locks       WHERE family_id = p_family_id;
  -- journal_lines are removed via ON DELETE CASCADE.
  DELETE FROM public.journal_entries     WHERE family_id = p_family_id;
END;
$$;

REVOKE ALL ON FUNCTION public.reset_family_financial_data(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.reset_family_financial_data(uuid) TO authenticated;
