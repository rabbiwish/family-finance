-- Family onboarding, QR invite, and member lifecycle RPCs.
-- Builds on 202612030001_core_schema_and_rls.sql (PostgreSQL 15+ on Supabase).

-- ---------------------------------------------------------------------------
-- 1. create_family
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.create_family(
  p_name text,
  p_display_name text,
  p_currency_code text DEFAULT 'BDT',
  p_currency_symbol text DEFAULT '৳'
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_user_id         uuid;
  v_name            text;
  v_display_name    text;
  v_currency_code   text;
  v_currency_symbol text;
  v_family_id       uuid;
  v_head_member_id  uuid;
BEGIN
  v_user_id := auth.uid();
  IF v_user_id IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;

  v_name            := btrim(p_name, E' \t\r\n');
  v_display_name    := btrim(p_display_name, E' \t\r\n');
  v_currency_code   := btrim(p_currency_code, E' \t\r\n');
  v_currency_symbol := btrim(p_currency_symbol, E' \t\r\n');

  IF v_name IS NULL OR v_name = ''
    OR v_display_name IS NULL OR v_display_name = ''
    OR v_currency_code IS NULL OR v_currency_code = ''
    OR v_currency_symbol IS NULL OR v_currency_symbol = '' THEN
    RAISE EXCEPTION 'INVALID_INPUT: Family name, display name, currency code, and currency symbol must be non-blank';
  END IF;

  IF EXISTS (
    SELECT 1
    FROM public.family_members AS fm
    WHERE fm.user_id = v_user_id
      AND fm.is_active = true
  ) THEN
    RAISE EXCEPTION 'ALREADY_IN_FAMILY: User already belongs to an active family';
  END IF;

  INSERT INTO public.families (
    name,
    currency_code,
    currency_symbol,
    created_by
  ) VALUES (
    v_name,
    v_currency_code,
    v_currency_symbol,
    v_user_id
  )
  RETURNING id INTO v_family_id;

  INSERT INTO public.family_members (
    family_id,
    user_id,
    display_name,
    role,
    is_active
  ) VALUES (
    v_family_id,
    v_user_id,
    v_display_name,
    'HEAD',
    true
  )
  RETURNING id INTO v_head_member_id;

  -- Seed starter personal CASH wallet, 2 system equity accounts,
  -- 6 default INCOME categories, and 11 default EXPENSE categories.
  INSERT INTO public.accounts (
    family_id,
    name,
    account_type,
    subtype,
    owner_member_id,
    is_system,
    sort_order
  ) VALUES
    -- Starter personal CASH wallet for HEAD
    (v_family_id, 'হাতের টাকা - ' || v_display_name, 'ASSET', 'CASH', v_head_member_id, false, 1),
    -- 2 System Equity accounts
    (v_family_id, 'Opening Balance Equity', 'EQUITY', 'SYSTEM_EQUITY', NULL, true, 1),
    (v_family_id, 'Asset Revaluation Reserve', 'EQUITY', 'SYSTEM_EQUITY', NULL, true, 2),
    -- 6 Default INCOME categories
    (v_family_id, 'বেতন (Salary)', 'INCOME', 'CATEGORY', NULL, false, 1),
    (v_family_id, 'ব্যবসা (Business)', 'INCOME', 'CATEGORY', NULL, false, 2),
    (v_family_id, 'ফ্রিল্যান্সিং ও অতিরিক্ত আয় (Side Income)', 'INCOME', 'CATEGORY', NULL, false, 3),
    (v_family_id, 'ভাড়া আয় (Rental Income)', 'INCOME', 'CATEGORY', NULL, false, 4),
    (v_family_id, 'মুনাফা ও সুদ (Profit & Return)', 'INCOME', 'CATEGORY', NULL, false, 5),
    (v_family_id, 'উপহার ও অন্যান্য (Gifts & Other)', 'INCOME', 'CATEGORY', NULL, false, 6),
    -- 11 Default EXPENSE categories
    (v_family_id, 'বাজার ও খাবার (Groceries & Food)', 'EXPENSE', 'CATEGORY', NULL, false, 1),
    (v_family_id, 'বাসা ভাড়া ও ইউটিলিটি (Rent & Utilities)', 'EXPENSE', 'CATEGORY', NULL, false, 2),
    (v_family_id, 'শিক্ষা (Education)', 'EXPENSE', 'CATEGORY', NULL, false, 3),
    (v_family_id, 'চিকিৎসা ও ওষুধ (Medical & Health)', 'EXPENSE', 'CATEGORY', NULL, false, 4),
    (v_family_id, 'যাতায়াত ও জ্বালানি (Transport & Fuel)', 'EXPENSE', 'CATEGORY', NULL, false, 5),
    (v_family_id, 'পোশাক ও শপিং (Clothing & Shopping)', 'EXPENSE', 'CATEGORY', NULL, false, 6),
    (v_family_id, 'পরিবার ও আপ্যায়ন (Family & Guests)', 'EXPENSE', 'CATEGORY', NULL, false, 7),
    (v_family_id, 'মেরামত ও রক্ষণাবেক্ষণ (Maintenance)', 'EXPENSE', 'CATEGORY', NULL, false, 8),
    (v_family_id, 'ঋণের সুদ ও ব্যাংক চার্জ (Interest & Bank Charges)', 'EXPENSE', 'CATEGORY', NULL, false, 9),
    (v_family_id, 'দান ও যাকাত (Charity & Zakat)', 'EXPENSE', 'CATEGORY', NULL, false, 10),
    (v_family_id, 'অন্যান্য (Other)', 'EXPENSE', 'CATEGORY', NULL, false, 11);

  RETURN v_family_id;
END;
$$;

REVOKE ALL ON FUNCTION public.create_family(text, text, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.create_family(text, text, text, text) TO authenticated;

-- ---------------------------------------------------------------------------
-- 2. create_family_invite
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.create_family_invite(
  p_family_id uuid
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_caller     public.family_members;
  v_token      text;
  v_token_hash text;
  v_expires_at timestamptz;
  v_invite_id  uuid;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;

  IF p_family_id IS NULL THEN
    RAISE EXCEPTION 'INVALID_INPUT: p_family_id is required';
  END IF;

  v_caller := public.current_active_member(p_family_id);
  IF v_caller.id IS NULL OR v_caller.role IS DISTINCT FROM 'HEAD'::public.member_role THEN
    RAISE EXCEPTION 'FORBIDDEN_HEAD_ONLY: Only active family head can create invites';
  END IF;

  v_token := encode(extensions.gen_random_bytes(32), 'hex');
  v_token_hash := encode(extensions.digest(v_token, 'sha256'), 'hex');
  v_expires_at := now() + interval '15 minutes';

  INSERT INTO public.family_invites (
    family_id,
    token_hash,
    created_by_member_id,
    expires_at
  ) VALUES (
    p_family_id,
    v_token_hash,
    v_caller.id,
    v_expires_at
  )
  RETURNING id INTO v_invite_id;

  RETURN jsonb_build_object(
    'invite_id', v_invite_id,
    'token', v_token,
    'expires_at', v_expires_at
  );
END;
$$;

REVOKE ALL ON FUNCTION public.create_family_invite(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.create_family_invite(uuid) TO authenticated;

-- ---------------------------------------------------------------------------
-- 3. revoke_family_invite
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.revoke_family_invite(
  p_invite_id uuid
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_family_id uuid;
  v_caller    public.family_members;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;

  SELECT fi.family_id
  INTO v_family_id
  FROM public.family_invites AS fi
  WHERE fi.id = p_invite_id;

  IF v_family_id IS NULL THEN
    RAISE EXCEPTION 'INVITE_NOT_FOUND: Family invite not found';
  END IF;

  v_caller := public.current_active_member(v_family_id);
  IF v_caller.id IS NULL OR v_caller.role IS DISTINCT FROM 'HEAD'::public.member_role THEN
    RAISE EXCEPTION 'FORBIDDEN_HEAD_ONLY: Only active family head can revoke invites';
  END IF;

  UPDATE public.family_invites
  SET revoked_at = now()
  WHERE id = p_invite_id
    AND revoked_at IS NULL;
END;
$$;

REVOKE ALL ON FUNCTION public.revoke_family_invite(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.revoke_family_invite(uuid) TO authenticated;

-- ---------------------------------------------------------------------------
-- 4. join_family_by_invite
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.join_family_by_invite(
  p_token text,
  p_display_name text
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_user_id           uuid;
  v_token             text;
  v_display_name      text;
  v_token_hash        text;
  v_family_id         uuid;
  v_member_id         uuid;
  v_cash_account_id   uuid;
  v_needs_cash_wallet boolean := false;
BEGIN
  v_user_id := auth.uid();
  IF v_user_id IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;

  v_token        := btrim(p_token, E' \t\r\n');
  v_display_name := btrim(p_display_name, E' \t\r\n');

  IF v_token IS NULL OR v_token = ''
    OR v_display_name IS NULL OR v_display_name = '' THEN
    RAISE EXCEPTION 'INVALID_INPUT: Invite token and display name must be non-blank';
  END IF;

  IF EXISTS (
    SELECT 1
    FROM public.family_members AS fm
    WHERE fm.user_id = v_user_id
      AND fm.is_active = true
  ) THEN
    RAISE EXCEPTION 'ALREADY_IN_FAMILY: User already belongs to an active family';
  END IF;

  v_token_hash := encode(extensions.digest(v_token, 'sha256'), 'hex');

  SELECT fi.family_id
  INTO v_family_id
  FROM public.family_invites AS fi
  WHERE fi.token_hash = v_token_hash
    AND fi.revoked_at IS NULL
    AND fi.expires_at > now()
  LIMIT 1;

  IF v_family_id IS NULL THEN
    RAISE EXCEPTION 'INVALID_OR_EXPIRED_INVITE: Invite token is invalid, revoked, or expired';
  END IF;

  -- Serialize concurrent re-join attempts for the same (family_id, user_id).
  SELECT fm.id
  INTO v_member_id
  FROM public.family_members AS fm
  WHERE fm.family_id = v_family_id
    AND fm.user_id = v_user_id
  FOR UPDATE;

  IF v_member_id IS NOT NULL THEN
    UPDATE public.family_members
    SET
      is_active = true,
      display_name = v_display_name,
      role = 'MEMBER'
    WHERE id = v_member_id;

    -- Keep an existing unarchived CASH wallet without duplicating; otherwise
    -- unarchive an existing CASH wallet or create one only if none exists.
    IF NOT EXISTS (
      SELECT 1
      FROM public.accounts AS a
      WHERE a.family_id = v_family_id
        AND a.owner_member_id = v_member_id
        AND a.account_type = 'ASSET'
        AND a.subtype = 'CASH'
        AND a.is_archived = false
    ) THEN
      SELECT a.id
      INTO v_cash_account_id
      FROM public.accounts AS a
      WHERE a.family_id = v_family_id
        AND a.owner_member_id = v_member_id
        AND a.account_type = 'ASSET'
        AND a.subtype = 'CASH'
        AND a.is_archived = true
      ORDER BY a.sort_order ASC, a.created_at ASC
      LIMIT 1;

      IF v_cash_account_id IS NOT NULL THEN
        UPDATE public.accounts
        SET is_archived = false
        WHERE id = v_cash_account_id;
      ELSE
        v_needs_cash_wallet := true;
      END IF;
    END IF;
  ELSE
    INSERT INTO public.family_members (
      family_id,
      user_id,
      display_name,
      role,
      is_active
    ) VALUES (
      v_family_id,
      v_user_id,
      v_display_name,
      'MEMBER',
      true
    )
    RETURNING id INTO v_member_id;

    v_needs_cash_wallet := true;
  END IF;

  IF v_needs_cash_wallet THEN
    INSERT INTO public.accounts (
      family_id,
      name,
      account_type,
      subtype,
      owner_member_id,
      is_system,
      sort_order
    ) VALUES (
      v_family_id,
      'হাতের টাকা - ' || v_display_name,
      'ASSET',
      'CASH',
      v_member_id,
      false,
      1
    );
  END IF;

  RETURN v_family_id;
END;
$$;

REVOKE ALL ON FUNCTION public.join_family_by_invite(text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.join_family_by_invite(text, text) TO authenticated;

-- ---------------------------------------------------------------------------
-- 5. remove_family_member
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.remove_family_member(
  p_member_id uuid
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_target public.family_members;
  v_caller public.family_members;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;

  SELECT *
  INTO v_target
  FROM public.family_members AS fm
  WHERE fm.id = p_member_id;

  IF v_target.id IS NULL THEN
    RAISE EXCEPTION 'MEMBER_NOT_FOUND: Family member not found';
  END IF;

  v_caller := public.current_active_member(v_target.family_id);
  IF v_caller.id IS NULL OR v_caller.role IS DISTINCT FROM 'HEAD'::public.member_role THEN
    RAISE EXCEPTION 'FORBIDDEN_HEAD_ONLY: Only active family head can remove members';
  END IF;

  IF v_target.id = v_caller.id THEN
    RAISE EXCEPTION 'CANNOT_REMOVE_SELF: Family head cannot remove themselves';
  END IF;

  IF v_target.role = 'HEAD' THEN
    RAISE EXCEPTION 'CANNOT_REMOVE_HEAD: Cannot remove another family head';
  END IF;

  -- Deactivate membership immediately while keeping all accounts and balances intact.
  UPDATE public.family_members
  SET is_active = false
  WHERE id = p_member_id
    AND is_active = true;
END;
$$;

REVOKE ALL ON FUNCTION public.remove_family_member(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.remove_family_member(uuid) TO authenticated;

-- ---------------------------------------------------------------------------
-- 6. update_family_settings
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.update_family_settings(
  p_family_id uuid,
  p_name text,
  p_currency_code text,
  p_currency_symbol text
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_caller          public.family_members;
  v_name            text;
  v_currency_code   text;
  v_currency_symbol text;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;

  IF p_family_id IS NULL THEN
    RAISE EXCEPTION 'INVALID_INPUT: p_family_id is required';
  END IF;

  v_caller := public.current_active_member(p_family_id);
  IF v_caller.id IS NULL OR v_caller.role IS DISTINCT FROM 'HEAD'::public.member_role THEN
    RAISE EXCEPTION 'FORBIDDEN_HEAD_ONLY: Only active family head can update family settings';
  END IF;

  v_name            := btrim(p_name, E' \t\r\n');
  v_currency_code   := btrim(p_currency_code, E' \t\r\n');
  v_currency_symbol := btrim(p_currency_symbol, E' \t\r\n');

  IF v_name IS NULL OR v_name = ''
    OR v_currency_code IS NULL OR v_currency_code = ''
    OR v_currency_symbol IS NULL OR v_currency_symbol = '' THEN
    RAISE EXCEPTION 'INVALID_INPUT: Family name, currency code, and currency symbol must be non-blank';
  END IF;

  UPDATE public.families
  SET
    name = v_name,
    currency_code = v_currency_code,
    currency_symbol = v_currency_symbol
  WHERE id = p_family_id;
END;
$$;

REVOKE ALL ON FUNCTION public.update_family_settings(uuid, text, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.update_family_settings(uuid, text, text, text) TO authenticated;
