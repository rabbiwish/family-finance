-- Leave a family or delete it entirely (any authenticated member / Head).
--
-- leave_family:  a non-Head member deactivates their own membership. A Head may
--                leave only when no other active member remains; in that case the
--                (otherwise orphaned) family is deleted. Otherwise HEAD_HAS_MEMBERS.
-- delete_family: Head-only; permanently erases the family with every account,
--                transaction, budget, project, invite and member.

CREATE OR REPLACE FUNCTION public.leave_family(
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
  IF v_caller.id IS NULL THEN
    RAISE EXCEPTION 'NOT_A_MEMBER: Caller is not an active member of this family';
  END IF;

  IF v_caller.role = 'HEAD'::public.member_role THEN
    IF EXISTS (
      SELECT 1 FROM public.family_members AS fm
      WHERE fm.family_id = p_family_id
        AND fm.is_active = true
        AND fm.id <> v_caller.id
    ) THEN
      RAISE EXCEPTION 'HEAD_HAS_MEMBERS: Remove other members or delete the family first';
    END IF;
    PERFORM public.delete_family(p_family_id);
    RETURN;
  END IF;

  UPDATE public.family_members
  SET is_active = false
  WHERE id = v_caller.id;
END;
$$;

CREATE OR REPLACE FUNCTION public.delete_family(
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
    RAISE EXCEPTION 'FORBIDDEN_HEAD_ONLY: Only active family head can delete the family';
  END IF;

  PERFORM 1 FROM public.families AS f WHERE f.id = p_family_id FOR UPDATE;

  DELETE FROM public.shopping_list_items WHERE family_id = p_family_id;
  DELETE FROM public.shopping_lists      WHERE family_id = p_family_id;
  DELETE FROM public.project_tasks       WHERE family_id = p_family_id;
  DELETE FROM public.projects            WHERE family_id = p_family_id;
  DELETE FROM public.monthly_budgets     WHERE family_id = p_family_id;
  DELETE FROM public.monthly_locks       WHERE family_id = p_family_id;
  DELETE FROM public.journal_entries     WHERE family_id = p_family_id;
  DELETE FROM public.accounts            WHERE family_id = p_family_id;
  DELETE FROM public.family_invites      WHERE family_id = p_family_id;
  DELETE FROM public.family_members      WHERE family_id = p_family_id;
  DELETE FROM public.families            WHERE id = p_family_id;
END;
$$;

REVOKE ALL ON FUNCTION public.leave_family(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.leave_family(uuid) TO authenticated;
REVOKE ALL ON FUNCTION public.delete_family(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.delete_family(uuid) TO authenticated;
