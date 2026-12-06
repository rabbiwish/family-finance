-- Any active family member may delete an OPEN (not yet posted) shopping list.
-- Posted lists are tied to a ledger entry and cannot be deleted here.

CREATE OR REPLACE FUNCTION public.delete_shopping_list(
  p_shopping_list_id uuid
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_list   public.shopping_lists;
  v_caller public.family_members;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;

  IF p_shopping_list_id IS NULL THEN
    RAISE EXCEPTION 'INVALID_INPUT: p_shopping_list_id is required';
  END IF;

  SELECT * INTO v_list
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
    RAISE EXCEPTION 'SHOPPING_LIST_ALREADY_POSTED: Cannot delete a posted shopping list';
  END IF;

  DELETE FROM public.shopping_list_items WHERE shopping_list_id = v_list.id;
  DELETE FROM public.shopping_lists WHERE id = v_list.id;
END;
$$;

REVOKE ALL ON FUNCTION public.delete_shopping_list(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.delete_shopping_list(uuid) TO authenticated;
