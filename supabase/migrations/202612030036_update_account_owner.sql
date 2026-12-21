-- =============================================================================
-- Migration 0036: Allow Family Head to Change Account Ownership (Personal <-> Joint)
-- =============================================================================
-- Extends `public.update_account` with optional `p_owner_member_id` and
-- `p_update_owner` so the Family Head can reassign any account between Joint
-- (`owner_member_id = NULL`) and any family member from the Edit Account sheet.

DROP FUNCTION IF EXISTS public.update_account(uuid, text, boolean, text, text);

CREATE OR REPLACE FUNCTION public.update_account(
  p_account_id uuid,
  p_name text,
  p_is_archived boolean,
  p_category_group text DEFAULT NULL::text,
  p_card_color text DEFAULT NULL::text,
  p_owner_member_id uuid DEFAULT NULL::uuid,
  p_update_owner boolean DEFAULT false
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'extensions'
AS $function$
DECLARE
  v_account    public.accounts;
  v_caller     public.family_members;
  v_name       text;
  v_balance    numeric;
  v_card_color text;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;

  SELECT *
  INTO v_account
  FROM public.accounts AS a
  WHERE a.id = p_account_id
  FOR UPDATE;

  IF v_account.id IS NULL THEN
    RAISE EXCEPTION 'ACCOUNT_NOT_FOUND: Account not found';
  END IF;

  v_caller := public.current_active_member(v_account.family_id);
  IF v_caller.id IS NULL OR v_caller.role IS DISTINCT FROM 'HEAD'::public.member_role THEN
    RAISE EXCEPTION 'FORBIDDEN_HEAD_ONLY: Only active family head can update accounts';
  END IF;

  v_name := btrim(p_name, E' \t\r\n');
  IF v_name IS NULL OR v_name = '' THEN
    RAISE EXCEPTION 'INVALID_INPUT: Account name must be non-blank';
  END IF;

  IF p_is_archived IS NULL THEN
    RAISE EXCEPTION 'INVALID_INPUT: p_is_archived must not be null';
  END IF;

  IF p_is_archived AND v_account.is_system THEN
    RAISE EXCEPTION 'CANNOT_ARCHIVE_SYSTEM_ACCOUNT: System equity accounts cannot be archived';
  END IF;

  IF v_account.is_system AND v_name <> v_account.name THEN
    RAISE EXCEPTION 'CANNOT_RENAME_SYSTEM_ACCOUNT: System equity accounts cannot be renamed';
  END IF;

  IF p_card_color IS NOT NULL THEN
    v_card_color := upper(btrim(p_card_color, E' \t\r\n'));
    IF v_card_color <> '' AND v_card_color !~ '^#[0-9A-F]{6}$' THEN
      RAISE EXCEPTION 'INVALID_INPUT: card_color must be a #RRGGBB hex string or empty';
    END IF;
  END IF;

  IF COALESCE(p_update_owner, false) AND p_owner_member_id IS NOT NULL THEN
    IF NOT EXISTS (
      SELECT 1
      FROM public.family_members AS fm
      WHERE fm.id = p_owner_member_id
        AND fm.family_id = v_account.family_id
    ) THEN
      RAISE EXCEPTION 'INVALID_OWNER_MEMBER: Owner member does not belong to this family';
    END IF;
  END IF;

  IF p_is_archived AND v_account.account_type IN ('ASSET', 'LIABILITY') THEN
    SELECT COALESCE(
      SUM(
        CASE
          WHEN v_account.account_type = 'ASSET' THEN jl.debit_paisa - jl.credit_paisa
          ELSE jl.credit_paisa - jl.debit_paisa
        END
      ),
      0
    )
    INTO v_balance
    FROM public.journal_lines AS jl
    JOIN public.journal_entries AS je
      ON je.id = jl.journal_entry_id
    WHERE jl.account_id = v_account.id
      AND je.status = 'POSTED';

    IF v_balance <> 0 THEN
      RAISE EXCEPTION 'CANNOT_ARCHIVE_NONZERO_ACCOUNT: Cannot archive account with non-zero balance (%)', v_balance;
    END IF;
  END IF;

  UPDATE public.accounts
  SET
    name = v_name,
    is_archived = p_is_archived,
    category_group = CASE
      WHEN p_category_group IS NOT NULL THEN NULLIF(btrim(p_category_group, E' \t\r\n'), '')
      ELSE category_group
    END,
    card_color = CASE
      WHEN p_card_color IS NOT NULL THEN NULLIF(v_card_color, '')
      ELSE card_color
    END,
    owner_member_id = CASE
      WHEN COALESCE(p_update_owner, false) THEN p_owner_member_id
      ELSE owner_member_id
    END
  WHERE id = p_account_id;
END;
$function$;

REVOKE ALL ON FUNCTION public.update_account(uuid, text, boolean, text, text, uuid, boolean) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.update_account(uuid, text, boolean, text, text, uuid, boolean) TO authenticated;
