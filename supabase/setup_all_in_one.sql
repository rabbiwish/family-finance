-- Family Finance ERP: All-in-One Supabase Database Setup (Migrations 0001-0007)


-- ============================================================================
-- FILE: 202612030001_core_schema_and_rls.sql
-- ============================================================================
-- Core double-entry accounting schema, RLS policies, and deferred balance trigger.
-- Requires PostgreSQL 15+ on Supabase (auth.users, auth.uid(), pgcrypto).

CREATE SCHEMA IF NOT EXISTS extensions;
CREATE EXTENSION IF NOT EXISTS pgcrypto WITH SCHEMA extensions;

-- ---------------------------------------------------------------------------
-- 1. Domain Enums
-- ---------------------------------------------------------------------------

CREATE TYPE public.member_role AS ENUM (
  'HEAD',
  'MEMBER'
);

CREATE TYPE public.account_type AS ENUM (
  'ASSET',
  'LIABILITY',
  'EQUITY',
  'INCOME',
  'EXPENSE'
);

CREATE TYPE public.account_subtype AS ENUM (
  'CASH',
  'BANK',
  'MFS',
  'SAVINGS',
  'FIXED_ASSET',
  'LOAN',
  'CREDIT_CARD',
  'SYSTEM_EQUITY',
  'CATEGORY'
);

CREATE TYPE public.tx_kind AS ENUM (
  'INCOME',
  'EXPENSE',
  'TRANSFER',
  'LOAN_BORROW',
  'LOAN_REPAYMENT',
  'OPENING_BALANCE',
  'REVALUATION'
);

CREATE TYPE public.transfer_subtype AS ENUM (
  'MEMBER_TRANSFER',
  'SELF_TRANSFER',
  'SAVINGS_CONTRIBUTION',
  'ASSET_PURCHASE',
  'CREDIT_CARD_PAYMENT'
);

CREATE TYPE public.entry_status AS ENUM (
  'POSTED',
  'VOIDED'
);

-- ---------------------------------------------------------------------------
-- 2. Core Tables
-- ---------------------------------------------------------------------------

CREATE TABLE public.families (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  name text NOT NULL,
  currency_code text NOT NULL DEFAULT 'BDT',
  currency_symbol text NOT NULL DEFAULT '৳',
  created_by uuid NOT NULL REFERENCES auth.users (id),
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE public.family_members (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  family_id uuid NOT NULL REFERENCES public.families (id) ON DELETE CASCADE,
  user_id uuid NOT NULL REFERENCES auth.users (id),
  display_name text NOT NULL,
  role public.member_role NOT NULL,
  is_active boolean NOT NULL DEFAULT true,
  joined_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT family_members_family_user_unique UNIQUE (family_id, user_id)
);

CREATE UNIQUE INDEX family_members_one_active_family_per_user
  ON public.family_members (user_id)
  WHERE is_active = true;

CREATE TABLE public.family_invites (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  family_id uuid NOT NULL REFERENCES public.families (id) ON DELETE CASCADE,
  token_hash text NOT NULL UNIQUE,
  created_by_member_id uuid NOT NULL REFERENCES public.family_members (id),
  expires_at timestamptz NOT NULL,
  revoked_at timestamptz
);

CREATE TABLE public.accounts (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  family_id uuid NOT NULL REFERENCES public.families (id) ON DELETE CASCADE,
  name text NOT NULL,
  account_type public.account_type NOT NULL,
  subtype public.account_subtype NOT NULL,
  owner_member_id uuid REFERENCES public.family_members (id),
  is_system boolean NOT NULL DEFAULT false,
  is_archived boolean NOT NULL DEFAULT false,
  sort_order int NOT NULL DEFAULT 0,
  created_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT accounts_valid_type_subtype CHECK (
    (account_type = 'ASSET' AND subtype IN ('CASH', 'BANK', 'MFS', 'SAVINGS', 'FIXED_ASSET'))
    OR (account_type = 'LIABILITY' AND subtype IN ('LOAN', 'CREDIT_CARD'))
    OR (account_type = 'EQUITY' AND subtype = 'SYSTEM_EQUITY')
    OR (account_type IN ('INCOME', 'EXPENSE') AND subtype = 'CATEGORY')
  )
);

CREATE TABLE public.journal_entries (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  family_id uuid NOT NULL REFERENCES public.families (id) ON DELETE CASCADE,
  client_tx_id uuid NOT NULL,
  entry_date date NOT NULL,
  tx_kind public.tx_kind NOT NULL,
  transfer_subtype public.transfer_subtype,
  description text NOT NULL DEFAULT '',
  created_by_member_id uuid NOT NULL REFERENCES public.family_members (id),
  attributed_member_id uuid NOT NULL REFERENCES public.family_members (id),
  status public.entry_status NOT NULL DEFAULT 'POSTED',
  replaces_entry_id uuid REFERENCES public.journal_entries (id),
  voided_by_member_id uuid REFERENCES public.family_members (id),
  voided_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT journal_entries_family_client_tx_unique UNIQUE (family_id, client_tx_id)
);

CREATE TABLE public.journal_lines (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  journal_entry_id uuid NOT NULL REFERENCES public.journal_entries (id) ON DELETE CASCADE,
  account_id uuid NOT NULL REFERENCES public.accounts (id),
  debit_paisa bigint NOT NULL DEFAULT 0 CHECK (debit_paisa >= 0),
  credit_paisa bigint NOT NULL DEFAULT 0 CHECK (credit_paisa >= 0),
  CONSTRAINT journal_lines_single_side_positive CHECK (
    (debit_paisa > 0 AND credit_paisa = 0)
    OR (credit_paisa > 0 AND debit_paisa = 0)
  )
);

CREATE TABLE public.monthly_locks (
  family_id uuid NOT NULL REFERENCES public.families (id) ON DELETE CASCADE,
  year_month text NOT NULL CHECK (year_month ~ '^\d{4}-(0[1-9]|1[0-2])$'),
  month_end_date date NOT NULL,
  locked_by_member_id uuid NOT NULL REFERENCES public.family_members (id),
  locked_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (family_id, year_month)
);

-- ---------------------------------------------------------------------------
-- 3. Performance Indexes
-- ---------------------------------------------------------------------------

CREATE INDEX idx_journal_entries_family_entry_date_posted
  ON public.journal_entries (family_id, entry_date DESC)
  WHERE status = 'POSTED';

CREATE INDEX idx_journal_lines_journal_entry_id
  ON public.journal_lines (journal_entry_id);

CREATE INDEX idx_journal_lines_account_id
  ON public.journal_lines (account_id);

CREATE INDEX idx_accounts_family_type_archived
  ON public.accounts (family_id, account_type, is_archived);

CREATE INDEX idx_family_members_family_active
  ON public.family_members (family_id, is_active);

CREATE INDEX idx_family_invites_family_id
  ON public.family_invites (family_id);

-- ---------------------------------------------------------------------------
-- 4. RLS Helper Function
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.current_active_member(p_family_id uuid)
RETURNS public.family_members
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT
    fm.id,
    fm.family_id,
    fm.user_id,
    fm.display_name,
    fm.role,
    fm.is_active,
    fm.joined_at
  FROM public.family_members AS fm
  WHERE fm.family_id = p_family_id
    AND fm.user_id = auth.uid()
    AND fm.is_active = true
  LIMIT 1;
$$;

REVOKE ALL ON FUNCTION public.current_active_member(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.current_active_member(uuid) TO authenticated, service_role;

-- ---------------------------------------------------------------------------
-- 5. Deferred Double-Entry Balance Constraint Trigger
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.verify_journal_entry_balanced()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_entry_ids    uuid[];
  v_entry_id     uuid;
  v_total_debit  numeric;
  v_total_credit numeric;
BEGIN
  IF TG_OP = 'INSERT' THEN
    v_entry_ids := ARRAY[NEW.journal_entry_id];
  ELSIF TG_OP = 'DELETE' THEN
    v_entry_ids := ARRAY[OLD.journal_entry_id];
  ELSIF TG_OP = 'UPDATE' THEN
    IF OLD.journal_entry_id IS DISTINCT FROM NEW.journal_entry_id THEN
      v_entry_ids := ARRAY[OLD.journal_entry_id, NEW.journal_entry_id];
    ELSE
      v_entry_ids := ARRAY[NEW.journal_entry_id];
    END IF;
  END IF;

  FOREACH v_entry_id IN ARRAY v_entry_ids LOOP
    -- Skip check when parent journal_entry was already deleted (e.g. ON DELETE CASCADE).
    IF NOT EXISTS (
      SELECT 1
      FROM public.journal_entries AS je
      WHERE je.id = v_entry_id
    ) THEN
      CONTINUE;
    END IF;

    SELECT
      COALESCE(SUM(jl.debit_paisa), 0),
      COALESCE(SUM(jl.credit_paisa), 0)
    INTO v_total_debit, v_total_credit
    FROM public.journal_lines AS jl
    WHERE jl.journal_entry_id = v_entry_id;

    IF v_total_debit <> v_total_credit OR v_total_debit <= 0 THEN
      RAISE EXCEPTION 'UNBALANCED_JOURNAL_ENTRY: journal_entry_id=% has debit_sum=% and credit_sum=%',
        v_entry_id, v_total_debit, v_total_credit
        USING ERRCODE = 'check_violation';
    END IF;
  END LOOP;

  RETURN NULL;
END;
$$;

DROP TRIGGER IF EXISTS trg_verify_journal_entry_balanced ON public.journal_lines;
CREATE CONSTRAINT TRIGGER trg_verify_journal_entry_balanced
  AFTER INSERT OR UPDATE OR DELETE ON public.journal_lines
  DEFERRABLE INITIALLY DEFERRED
  FOR EACH ROW
  EXECUTE FUNCTION public.verify_journal_entry_balanced();

-- ---------------------------------------------------------------------------
-- 6. Row-Level Security (Open Family Read, Zero Direct Client Writes)
-- ---------------------------------------------------------------------------

ALTER TABLE public.families ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.family_members ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.family_invites ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.accounts ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.journal_entries ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.journal_lines ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.monthly_locks ENABLE ROW LEVEL SECURITY;

CREATE POLICY families_select_active_member
  ON public.families
  FOR SELECT
  TO authenticated
  USING (public.current_active_member(id) IS NOT NULL);

CREATE POLICY family_members_select_active_member
  ON public.family_members
  FOR SELECT
  TO authenticated
  USING (public.current_active_member(family_id) IS NOT NULL);

CREATE POLICY family_invites_select_active_member
  ON public.family_invites
  FOR SELECT
  TO authenticated
  USING (public.current_active_member(family_id) IS NOT NULL);

CREATE POLICY accounts_select_active_member
  ON public.accounts
  FOR SELECT
  TO authenticated
  USING (public.current_active_member(family_id) IS NOT NULL);

CREATE POLICY journal_entries_select_active_member
  ON public.journal_entries
  FOR SELECT
  TO authenticated
  USING (public.current_active_member(family_id) IS NOT NULL);

CREATE POLICY journal_lines_select_active_member
  ON public.journal_lines
  FOR SELECT
  TO authenticated
  USING (
    EXISTS (
      SELECT 1
      FROM public.journal_entries AS je
      WHERE je.id = journal_lines.journal_entry_id
        AND public.current_active_member(je.family_id) IS NOT NULL
    )
  );

CREATE POLICY monthly_locks_select_active_member
  ON public.monthly_locks
  FOR SELECT
  TO authenticated
  USING (public.current_active_member(family_id) IS NOT NULL);


-- ============================================================================
-- FILE: 202612030002_onboarding_rpcs.sql
-- ============================================================================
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


-- ============================================================================
-- FILE: 202612030003_ledger_rpcs.sql
-- ============================================================================
-- Double-entry ledger posting, account management, void/replace, asset revaluation,
-- and sequential month-lock RPCs.
-- Builds on 202612030001_core_schema_and_rls.sql and 202612030002_onboarding_rpcs.sql.

-- ---------------------------------------------------------------------------
-- 1. Internal Helpers (not callable by clients)
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public._assert_entry_date_unlocked(
  p_family_id uuid,
  p_entry_date date
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_max_locked_end date;
BEGIN
  IF p_family_id IS NULL OR p_entry_date IS NULL THEN
    RAISE EXCEPTION 'INVALID_INPUT: p_family_id and p_entry_date are required';
  END IF;

  -- Coordinate with toggle_month_lock (which takes FOR UPDATE on families).
  PERFORM 1
  FROM public.families AS f
  WHERE f.id = p_family_id
  FOR SHARE;

  SELECT max(ml.month_end_date)
  INTO v_max_locked_end
  FROM public.monthly_locks AS ml
  WHERE ml.family_id = p_family_id;

  IF v_max_locked_end IS NOT NULL AND p_entry_date <= v_max_locked_end THEN
    RAISE EXCEPTION 'MONTH_LOCKED: Entry date % is on or before locked month end %',
      p_entry_date, v_max_locked_end;
  END IF;
END;
$$;

REVOKE ALL ON FUNCTION public._assert_entry_date_unlocked(uuid, date) FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public._post_transaction_internal(
  p_caller public.family_members,
  p_family_id uuid,
  p_client_tx_id uuid,
  p_entry_date date,
  p_tx_kind public.tx_kind,
  p_amount_paisa bigint,
  p_from_account_id uuid,
  p_to_account_id uuid,
  p_description text DEFAULT '',
  p_interest_paisa bigint DEFAULT 0,
  p_interest_expense_account_id uuid DEFAULT NULL,
  p_attributed_member_id uuid DEFAULT NULL,
  p_replaces_entry_id uuid DEFAULT NULL,
  p_allow_idempotent boolean DEFAULT true
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_existing_entry_id    uuid;
  v_from_acc             public.accounts;
  v_to_acc               public.accounts;
  v_interest_acc         public.accounts;
  v_attributed_member_id uuid;
  v_transfer_subtype     public.transfer_subtype;
  v_entry_id             uuid;
  v_description          text;
  v_lock_ids             uuid[];
  v_from_is_liquid       boolean;
  v_to_is_liquid         boolean;
BEGIN
  IF p_caller.id IS NULL OR p_caller.family_id IS DISTINCT FROM p_family_id THEN
    RAISE EXCEPTION 'FORBIDDEN_NOT_MEMBER: Caller is not an active member of this family';
  END IF;

  IF p_client_tx_id IS NULL THEN
    RAISE EXCEPTION 'INVALID_INPUT: p_client_tx_id is required';
  END IF;

  -- Idempotency check before lock/validation so safe retries always return original entry id.
  SELECT je.id
  INTO v_existing_entry_id
  FROM public.journal_entries AS je
  WHERE je.family_id = p_family_id
    AND je.client_tx_id = p_client_tx_id;

  IF v_existing_entry_id IS NOT NULL THEN
    IF p_allow_idempotent THEN
      RETURN v_existing_entry_id;
    END IF;
    RAISE EXCEPTION 'DUPLICATE_CLIENT_TX_ID: client_tx_id % already exists in this family', p_client_tx_id;
  END IF;

  IF p_entry_date IS NULL OR p_tx_kind IS NULL OR p_from_account_id IS NULL OR p_to_account_id IS NULL THEN
    RAISE EXCEPTION 'INVALID_INPUT: entry_date, tx_kind, from_account_id, and to_account_id are required';
  END IF;

  IF p_tx_kind IN ('OPENING_BALANCE', 'REVALUATION') THEN
    RAISE EXCEPTION 'USE_DEDICATED_RPC: tx_kind % must use its dedicated RPC', p_tx_kind;
  END IF;

  IF p_amount_paisa IS NULL OR p_amount_paisa <= 0 THEN
    RAISE EXCEPTION 'INVALID_AMOUNT: p_amount_paisa must be greater than 0';
  END IF;

  IF p_interest_paisa IS NULL OR p_interest_paisa < 0 THEN
    RAISE EXCEPTION 'INVALID_AMOUNT: p_interest_paisa must be >= 0';
  END IF;

  IF p_tx_kind <> 'LOAN_REPAYMENT' AND p_interest_paisa > 0 THEN
    RAISE EXCEPTION 'INVALID_AMOUNT: p_interest_paisa is only valid for LOAN_REPAYMENT';
  END IF;

  IF p_from_account_id = p_to_account_id THEN
    RAISE EXCEPTION 'SAME_ACCOUNT: Source and destination accounts must be different';
  END IF;

  -- Enforce sequential month lock before reading/locking accounts.
  PERFORM public._assert_entry_date_unlocked(p_family_id, p_entry_date);

  -- Lock involved accounts in ascending UUID order to prevent deadlocks with update_account.
  v_lock_ids := ARRAY[p_from_account_id, p_to_account_id];
  IF p_tx_kind = 'LOAN_REPAYMENT' AND p_interest_paisa > 0 THEN
    IF p_interest_expense_account_id IS NULL THEN
      RAISE EXCEPTION 'INVALID_INPUT: p_interest_expense_account_id is required when p_interest_paisa > 0';
    END IF;
    v_lock_ids := array_append(v_lock_ids, p_interest_expense_account_id);
  END IF;

  PERFORM 1
  FROM public.accounts AS a
  WHERE a.id = ANY(v_lock_ids)
  ORDER BY a.id
  FOR SHARE;

  -- Cross-family and archived account checks (Review Focus #1).
  SELECT * INTO v_from_acc FROM public.accounts WHERE id = p_from_account_id;
  IF v_from_acc.id IS NULL OR v_from_acc.family_id IS DISTINCT FROM p_family_id THEN
    RAISE EXCEPTION 'ACCOUNT_NOT_IN_FAMILY: Source account does not belong to this family';
  END IF;
  IF v_from_acc.is_archived THEN
    RAISE EXCEPTION 'ACCOUNT_ARCHIVED: Source account is archived';
  END IF;

  SELECT * INTO v_to_acc FROM public.accounts WHERE id = p_to_account_id;
  IF v_to_acc.id IS NULL OR v_to_acc.family_id IS DISTINCT FROM p_family_id THEN
    RAISE EXCEPTION 'ACCOUNT_NOT_IN_FAMILY: Destination account does not belong to this family';
  END IF;
  IF v_to_acc.is_archived THEN
    RAISE EXCEPTION 'ACCOUNT_ARCHIVED: Destination account is archived';
  END IF;

  IF p_tx_kind = 'LOAN_REPAYMENT' AND p_interest_paisa > 0 THEN
    SELECT * INTO v_interest_acc FROM public.accounts WHERE id = p_interest_expense_account_id;
    IF v_interest_acc.id IS NULL OR v_interest_acc.family_id IS DISTINCT FROM p_family_id THEN
      RAISE EXCEPTION 'ACCOUNT_NOT_IN_FAMILY: Interest expense account does not belong to this family';
    END IF;
    IF v_interest_acc.is_archived THEN
      RAISE EXCEPTION 'ACCOUNT_ARCHIVED: Interest expense account is archived';
    END IF;
  END IF;

  -- Validate attributed_member_id based on caller role.
  IF p_caller.role = 'MEMBER' THEN
    IF p_attributed_member_id IS NOT NULL AND p_attributed_member_id <> p_caller.id THEN
      RAISE EXCEPTION 'FORBIDDEN_ATTRIBUTION: Members cannot attribute entries to another member';
    END IF;
    v_attributed_member_id := p_caller.id;
  ELSE
    v_attributed_member_id := COALESCE(p_attributed_member_id, p_caller.id);
    IF NOT EXISTS (
      SELECT 1
      FROM public.family_members AS fm
      WHERE fm.id = v_attributed_member_id
        AND fm.family_id = p_family_id
    ) THEN
      RAISE EXCEPTION 'INVALID_ATTRIBUTED_MEMBER: Attributed member does not belong to this family';
    END IF;
  END IF;

  -- Validate tx_kind account pairings, role authorization, and derive transfer_subtype.
  v_from_is_liquid := (v_from_acc.account_type = 'ASSET' AND v_from_acc.subtype IN ('CASH', 'BANK', 'MFS'));
  v_to_is_liquid   := (v_to_acc.account_type = 'ASSET' AND v_to_acc.subtype IN ('CASH', 'BANK', 'MFS'));
  v_transfer_subtype := NULL;

  IF p_tx_kind = 'INCOME' THEN
    IF NOT (v_from_acc.account_type = 'INCOME' AND v_from_acc.subtype = 'CATEGORY' AND v_to_is_liquid) THEN
      RAISE EXCEPTION 'INVALID_ACCOUNT_PAIRING: INCOME requires from=INCOME(CATEGORY) and to=liquid ASSET';
    END IF;
    IF p_caller.role = 'MEMBER' AND (v_to_acc.owner_member_id IS NOT NULL AND v_to_acc.owner_member_id <> p_caller.id) THEN
      RAISE EXCEPTION 'FORBIDDEN_ACCOUNT_OR_TX: Members can only record income into own or joint liquid accounts';
    END IF;

  ELSIF p_tx_kind = 'EXPENSE' THEN
    IF NOT (
      (v_from_is_liquid OR (v_from_acc.account_type = 'LIABILITY' AND v_from_acc.subtype = 'CREDIT_CARD'))
      AND v_to_acc.account_type = 'EXPENSE'
      AND v_to_acc.subtype = 'CATEGORY'
    ) THEN
      RAISE EXCEPTION 'INVALID_ACCOUNT_PAIRING: EXPENSE requires from=liquid ASSET or CREDIT_CARD and to=EXPENSE(CATEGORY)';
    END IF;
    IF p_caller.role = 'MEMBER' THEN
      IF NOT v_from_is_liquid OR (v_from_acc.owner_member_id IS NOT NULL AND v_from_acc.owner_member_id <> p_caller.id) THEN
        RAISE EXCEPTION 'FORBIDDEN_ACCOUNT_OR_TX: Members can only record expenses from own or joint liquid accounts';
      END IF;
    END IF;

  ELSIF p_tx_kind = 'TRANSFER' THEN
    IF v_from_is_liquid AND v_to_acc.account_type = 'LIABILITY' AND v_to_acc.subtype = 'CREDIT_CARD' THEN
      v_transfer_subtype := 'CREDIT_CARD_PAYMENT';
      IF p_caller.role <> 'HEAD' THEN
        RAISE EXCEPTION 'FORBIDDEN_ACCOUNT_OR_TX: Only family head can post credit card payments';
      END IF;

    ELSIF (v_from_is_liquid AND v_to_acc.account_type = 'ASSET' AND v_to_acc.subtype = 'SAVINGS')
       OR (v_from_acc.account_type = 'ASSET' AND v_from_acc.subtype = 'SAVINGS' AND v_to_is_liquid) THEN
      v_transfer_subtype := 'SAVINGS_CONTRIBUTION';
      IF p_caller.role <> 'HEAD' THEN
        RAISE EXCEPTION 'FORBIDDEN_ACCOUNT_OR_TX: Only family head can post savings contributions or maturity returns';
      END IF;

    ELSIF (v_from_is_liquid AND v_to_acc.account_type = 'ASSET' AND v_to_acc.subtype = 'FIXED_ASSET')
       OR (v_from_acc.account_type = 'ASSET' AND v_from_acc.subtype = 'FIXED_ASSET' AND v_to_is_liquid) THEN
      v_transfer_subtype := 'ASSET_PURCHASE';
      IF p_caller.role <> 'HEAD' THEN
        RAISE EXCEPTION 'FORBIDDEN_ACCOUNT_OR_TX: Only family head can post fixed asset purchases or disposals';
      END IF;

    ELSIF v_from_is_liquid AND v_to_is_liquid THEN
      IF v_from_acc.owner_member_id IS NOT DISTINCT FROM v_to_acc.owner_member_id THEN
        v_transfer_subtype := 'SELF_TRANSFER';
      ELSE
        v_transfer_subtype := 'MEMBER_TRANSFER';
      END IF;
      IF p_caller.role = 'MEMBER' AND (v_from_acc.owner_member_id IS NOT NULL AND v_from_acc.owner_member_id <> p_caller.id) THEN
        RAISE EXCEPTION 'FORBIDDEN_ACCOUNT_OR_TX: Members can only transfer from own or joint liquid accounts';
      END IF;

    ELSE
      RAISE EXCEPTION 'INVALID_ACCOUNT_PAIRING: Unsupported account pairing for TRANSFER';
    END IF;

  ELSIF p_tx_kind = 'LOAN_BORROW' THEN
    IF p_caller.role <> 'HEAD' THEN
      RAISE EXCEPTION 'FORBIDDEN_ACCOUNT_OR_TX: Only family head can record loan borrowings';
    END IF;
    IF NOT (v_from_acc.account_type = 'LIABILITY' AND v_from_acc.subtype = 'LOAN' AND v_to_is_liquid) THEN
      RAISE EXCEPTION 'INVALID_ACCOUNT_PAIRING: LOAN_BORROW requires from=LIABILITY(LOAN) and to=liquid ASSET';
    END IF;

  ELSIF p_tx_kind = 'LOAN_REPAYMENT' THEN
    IF p_caller.role <> 'HEAD' THEN
      RAISE EXCEPTION 'FORBIDDEN_ACCOUNT_OR_TX: Only family head can record loan repayments';
    END IF;
    IF NOT (v_from_is_liquid AND v_to_acc.account_type = 'LIABILITY' AND v_to_acc.subtype = 'LOAN') THEN
      RAISE EXCEPTION 'INVALID_ACCOUNT_PAIRING: LOAN_REPAYMENT requires from=liquid ASSET and to=LIABILITY(LOAN)';
    END IF;
    IF p_interest_paisa > 0 AND NOT (v_interest_acc.account_type = 'EXPENSE' AND v_interest_acc.subtype = 'CATEGORY') THEN
      RAISE EXCEPTION 'INVALID_ACCOUNT_PAIRING: Interest account must be an EXPENSE(CATEGORY) account';
    END IF;
  END IF;

  v_description := COALESCE(btrim(p_description, E' \t\r\n'), '');

  INSERT INTO public.journal_entries (
    family_id,
    client_tx_id,
    entry_date,
    tx_kind,
    transfer_subtype,
    description,
    created_by_member_id,
    attributed_member_id,
    replaces_entry_id
  ) VALUES (
    p_family_id,
    p_client_tx_id,
    p_entry_date,
    p_tx_kind,
    v_transfer_subtype,
    v_description,
    p_caller.id,
    v_attributed_member_id,
    p_replaces_entry_id
  )
  ON CONFLICT (family_id, client_tx_id) DO NOTHING
  RETURNING id INTO v_entry_id;

  -- Handle concurrent identical client_tx_id submission cleanly without duplicating lines.
  IF v_entry_id IS NULL THEN
    SELECT je.id
    INTO v_existing_entry_id
    FROM public.journal_entries AS je
    WHERE je.family_id = p_family_id
      AND je.client_tx_id = p_client_tx_id;

    IF p_allow_idempotent AND v_existing_entry_id IS NOT NULL THEN
      RETURN v_existing_entry_id;
    END IF;
    RAISE EXCEPTION 'DUPLICATE_CLIENT_TX_ID: client_tx_id % already exists in this family', p_client_tx_id;
  END IF;

  IF p_tx_kind = 'LOAN_REPAYMENT' THEN
    IF p_interest_paisa > 0 THEN
      INSERT INTO public.journal_lines (journal_entry_id, account_id, debit_paisa, credit_paisa)
      VALUES
        (v_entry_id, p_to_account_id, p_amount_paisa, 0),
        (v_entry_id, p_interest_expense_account_id, p_interest_paisa, 0),
        (v_entry_id, p_from_account_id, 0, p_amount_paisa + p_interest_paisa);
    ELSE
      INSERT INTO public.journal_lines (journal_entry_id, account_id, debit_paisa, credit_paisa)
      VALUES
        (v_entry_id, p_to_account_id, p_amount_paisa, 0),
        (v_entry_id, p_from_account_id, 0, p_amount_paisa);
    END IF;
  ELSE
    INSERT INTO public.journal_lines (journal_entry_id, account_id, debit_paisa, credit_paisa)
    VALUES
      (v_entry_id, p_to_account_id, p_amount_paisa, 0),
      (v_entry_id, p_from_account_id, 0, p_amount_paisa);
  END IF;

  RETURN v_entry_id;
END;
$$;

REVOKE ALL ON FUNCTION public._post_transaction_internal(
  public.family_members, uuid, uuid, date, public.tx_kind, bigint, uuid, uuid, text, bigint, uuid, uuid, uuid, boolean
) FROM PUBLIC, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 2. create_account
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.create_account(
  p_family_id uuid,
  p_name text,
  p_account_type public.account_type,
  p_subtype public.account_subtype,
  p_owner_member_id uuid DEFAULT NULL,
  p_opening_balance_paisa bigint DEFAULT 0,
  p_opening_date date DEFAULT CURRENT_DATE,
  p_client_tx_id uuid DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_caller            public.family_members;
  v_name              text;
  v_opening_date      date;
  v_account_id        uuid;
  v_opening_equity_id uuid;
  v_entry_id          uuid;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;

  IF p_family_id IS NULL THEN
    RAISE EXCEPTION 'INVALID_INPUT: p_family_id is required';
  END IF;

  v_caller := public.current_active_member(p_family_id);
  IF v_caller.id IS NULL OR v_caller.role IS DISTINCT FROM 'HEAD'::public.member_role THEN
    RAISE EXCEPTION 'FORBIDDEN_HEAD_ONLY: Only active family head can create accounts';
  END IF;

  IF p_account_type IS NULL OR p_subtype IS NULL THEN
    RAISE EXCEPTION 'INVALID_ACCOUNT_TYPE: Account type and subtype are required';
  END IF;

  IF p_account_type = 'EQUITY' OR p_subtype = 'SYSTEM_EQUITY' THEN
    RAISE EXCEPTION 'INVALID_ACCOUNT_TYPE: System equity accounts cannot be created by clients';
  END IF;

  IF NOT (
    (p_account_type = 'ASSET' AND p_subtype IN ('CASH', 'BANK', 'MFS', 'SAVINGS', 'FIXED_ASSET'))
    OR (p_account_type = 'LIABILITY' AND p_subtype IN ('LOAN', 'CREDIT_CARD'))
    OR (p_account_type IN ('INCOME', 'EXPENSE') AND p_subtype = 'CATEGORY')
  ) THEN
    RAISE EXCEPTION 'INVALID_ACCOUNT_TYPE: Invalid account_type (%) and subtype (%) combination',
      p_account_type, p_subtype;
  END IF;

  v_name := btrim(p_name, E' \t\r\n');
  IF v_name IS NULL OR v_name = '' THEN
    RAISE EXCEPTION 'INVALID_INPUT: Account name must be non-blank';
  END IF;

  IF p_opening_balance_paisa IS NULL OR p_opening_balance_paisa < 0 THEN
    RAISE EXCEPTION 'INVALID_AMOUNT: Opening balance must be >= 0';
  END IF;

  IF p_owner_member_id IS NOT NULL THEN
    IF NOT EXISTS (
      SELECT 1
      FROM public.family_members AS fm
      WHERE fm.id = p_owner_member_id
        AND fm.family_id = p_family_id
    ) THEN
      RAISE EXCEPTION 'INVALID_OWNER_MEMBER: Owner member does not belong to this family';
    END IF;
  END IF;

  IF p_opening_balance_paisa > 0 THEN
    IF p_account_type NOT IN ('ASSET', 'LIABILITY') THEN
      RAISE EXCEPTION 'OPENING_BALANCE_NOT_ALLOWED: Opening balance is only allowed for ASSET or LIABILITY accounts';
    END IF;

    v_opening_date := COALESCE(p_opening_date, CURRENT_DATE);
    PERFORM public._assert_entry_date_unlocked(p_family_id, v_opening_date);

    SELECT a.id
    INTO v_opening_equity_id
    FROM public.accounts AS a
    WHERE a.family_id = p_family_id
      AND a.account_type = 'EQUITY'
      AND a.subtype = 'SYSTEM_EQUITY'
      AND a.name = 'Opening Balance Equity'
      AND a.is_system = true
    LIMIT 1;

    IF v_opening_equity_id IS NULL THEN
      RAISE EXCEPTION 'SYSTEM_ACCOUNT_NOT_FOUND: Opening Balance Equity account not found for family';
    END IF;
  END IF;

  INSERT INTO public.accounts (
    family_id,
    name,
    account_type,
    subtype,
    owner_member_id,
    is_system
  ) VALUES (
    p_family_id,
    v_name,
    p_account_type,
    p_subtype,
    p_owner_member_id,
    false
  )
  RETURNING id INTO v_account_id;

  IF p_opening_balance_paisa > 0 THEN
    INSERT INTO public.journal_entries (
      family_id,
      client_tx_id,
      entry_date,
      tx_kind,
      description,
      created_by_member_id,
      attributed_member_id
    ) VALUES (
      p_family_id,
      COALESCE(p_client_tx_id, gen_random_uuid()),
      v_opening_date,
      'OPENING_BALANCE',
      'Opening balance: ' || v_name,
      v_caller.id,
      COALESCE(p_owner_member_id, v_caller.id)
    )
    RETURNING id INTO v_entry_id;

    IF p_account_type = 'ASSET' THEN
      INSERT INTO public.journal_lines (journal_entry_id, account_id, debit_paisa, credit_paisa)
      VALUES
        (v_entry_id, v_account_id, p_opening_balance_paisa, 0),
        (v_entry_id, v_opening_equity_id, 0, p_opening_balance_paisa);
    ELSE
      INSERT INTO public.journal_lines (journal_entry_id, account_id, debit_paisa, credit_paisa)
      VALUES
        (v_entry_id, v_opening_equity_id, p_opening_balance_paisa, 0),
        (v_entry_id, v_account_id, 0, p_opening_balance_paisa);
    END IF;
  END IF;

  RETURN v_account_id;
END;
$$;

REVOKE ALL ON FUNCTION public.create_account(
  uuid, text, public.account_type, public.account_subtype, uuid, bigint, date, uuid
) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.create_account(
  uuid, text, public.account_type, public.account_subtype, uuid, bigint, date, uuid
) TO authenticated;

-- ---------------------------------------------------------------------------
-- 3. update_account
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.update_account(
  p_account_id uuid,
  p_name text,
  p_is_archived boolean
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_account public.accounts;
  v_caller  public.family_members;
  v_name    text;
  v_balance numeric;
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
    is_archived = p_is_archived
  WHERE id = p_account_id;
END;
$$;

REVOKE ALL ON FUNCTION public.update_account(uuid, text, boolean) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.update_account(uuid, text, boolean) TO authenticated;

-- ---------------------------------------------------------------------------
-- 4. post_transaction
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.post_transaction(
  p_family_id uuid,
  p_client_tx_id uuid,
  p_entry_date date,
  p_tx_kind public.tx_kind,
  p_amount_paisa bigint,
  p_from_account_id uuid,
  p_to_account_id uuid,
  p_description text DEFAULT '',
  p_interest_paisa bigint DEFAULT 0,
  p_interest_expense_account_id uuid DEFAULT NULL,
  p_attributed_member_id uuid DEFAULT NULL
)
RETURNS uuid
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
    RAISE EXCEPTION 'FORBIDDEN_NOT_MEMBER: User is not an active member of this family';
  END IF;

  RETURN public._post_transaction_internal(
    p_caller => v_caller,
    p_family_id => p_family_id,
    p_client_tx_id => p_client_tx_id,
    p_entry_date => p_entry_date,
    p_tx_kind => p_tx_kind,
    p_amount_paisa => p_amount_paisa,
    p_from_account_id => p_from_account_id,
    p_to_account_id => p_to_account_id,
    p_description => p_description,
    p_interest_paisa => p_interest_paisa,
    p_interest_expense_account_id => p_interest_expense_account_id,
    p_attributed_member_id => p_attributed_member_id,
    p_replaces_entry_id => NULL,
    p_allow_idempotent => true
  );
END;
$$;

REVOKE ALL ON FUNCTION public.post_transaction(
  uuid, uuid, date, public.tx_kind, bigint, uuid, uuid, text, bigint, uuid, uuid
) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.post_transaction(
  uuid, uuid, date, public.tx_kind, bigint, uuid, uuid, text, bigint, uuid, uuid
) TO authenticated;

-- ---------------------------------------------------------------------------
-- 5. void_or_replace_transaction
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.void_or_replace_transaction(
  p_entry_id uuid,
  p_new_client_tx_id uuid DEFAULT NULL,
  p_replacement jsonb DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_existing                 public.journal_entries;
  v_caller                   public.family_members;
  v_new_entry_id             uuid;
  v_new_client_tx_id         uuid;
  v_rep_entry_date           date;
  v_rep_tx_kind              public.tx_kind;
  v_rep_amount_paisa         bigint;
  v_rep_from_account_id      uuid;
  v_rep_to_account_id        uuid;
  v_rep_description          text;
  v_rep_interest_paisa       bigint;
  v_rep_interest_account_id  uuid;
  v_rep_attributed_member_id uuid;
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

  IF v_existing.status = 'VOIDED' THEN
    RAISE EXCEPTION 'ALREADY_VOIDED: Journal entry is already voided';
  END IF;

  -- Enforce sequential month lock on the existing entry being voided/replaced.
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

  v_new_client_tx_id := COALESCE(
    p_new_client_tx_id,
    NULLIF(btrim(p_replacement->>'client_tx_id', E' \t\r\n'), '')::uuid,
    gen_random_uuid()
  );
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
    p_allow_idempotent => false
  );

  RETURN v_new_entry_id;
END;
$$;

REVOKE ALL ON FUNCTION public.void_or_replace_transaction(uuid, uuid, jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.void_or_replace_transaction(uuid, uuid, jsonb) TO authenticated;

-- ---------------------------------------------------------------------------
-- 6. revalue_asset
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.revalue_asset(
  p_account_id uuid,
  p_client_tx_id uuid,
  p_entry_date date,
  p_new_value_paisa bigint,
  p_description text DEFAULT ''
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_account            public.accounts;
  v_caller             public.family_members;
  v_existing_entry_id  uuid;
  v_current_value      bigint;
  v_delta              bigint;
  v_abs_delta          bigint;
  v_reserve_account_id uuid;
  v_entry_id           uuid;
  v_description        text;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;

  SELECT *
  INTO v_account
  FROM public.accounts AS a
  WHERE a.id = p_account_id;

  IF v_account.id IS NULL THEN
    RAISE EXCEPTION 'ACCOUNT_NOT_FOUND: Account not found';
  END IF;

  v_caller := public.current_active_member(v_account.family_id);
  IF v_caller.id IS NULL OR v_caller.role IS DISTINCT FROM 'HEAD'::public.member_role THEN
    RAISE EXCEPTION 'FORBIDDEN_HEAD_ONLY: Only active family head can revalue assets';
  END IF;

  IF p_client_tx_id IS NULL THEN
    RAISE EXCEPTION 'INVALID_INPUT: p_client_tx_id is required';
  END IF;

  SELECT je.id
  INTO v_existing_entry_id
  FROM public.journal_entries AS je
  WHERE je.family_id = v_account.family_id
    AND je.client_tx_id = p_client_tx_id;

  IF v_existing_entry_id IS NOT NULL THEN
    RETURN v_existing_entry_id;
  END IF;

  IF NOT (v_account.account_type = 'ASSET' AND v_account.subtype IN ('SAVINGS', 'FIXED_ASSET')) THEN
    RAISE EXCEPTION 'INVALID_REVALUATION_ACCOUNT: Only SAVINGS or FIXED_ASSET accounts can be revalued';
  END IF;

  IF p_new_value_paisa IS NULL OR p_new_value_paisa < 0 THEN
    RAISE EXCEPTION 'INVALID_AMOUNT: New asset value must be >= 0';
  END IF;

  PERFORM public._assert_entry_date_unlocked(v_account.family_id, p_entry_date);

  -- Lock target account after families FOR SHARE to preserve lock ordering.
  SELECT *
  INTO v_account
  FROM public.accounts AS a
  WHERE a.id = p_account_id
  FOR UPDATE;

  IF v_account.is_archived THEN
    RAISE EXCEPTION 'ACCOUNT_ARCHIVED: Cannot revalue an archived account';
  END IF;

  SELECT COALESCE(SUM(jl.debit_paisa - jl.credit_paisa), 0)::bigint
  INTO v_current_value
  FROM public.journal_lines AS jl
  JOIN public.journal_entries AS je
    ON je.id = jl.journal_entry_id
  WHERE jl.account_id = p_account_id
    AND je.family_id = v_account.family_id
    AND je.status = 'POSTED'
    AND je.entry_date <= p_entry_date;

  v_delta := p_new_value_paisa - v_current_value;
  IF v_delta = 0 THEN
    RAISE EXCEPTION 'NO_VALUE_CHANGE: Asset value is already % as of %', p_new_value_paisa, p_entry_date;
  END IF;

  SELECT a.id
  INTO v_reserve_account_id
  FROM public.accounts AS a
  WHERE a.family_id = v_account.family_id
    AND a.account_type = 'EQUITY'
    AND a.subtype = 'SYSTEM_EQUITY'
    AND a.name = 'Asset Revaluation Reserve'
    AND a.is_system = true
  LIMIT 1;

  IF v_reserve_account_id IS NULL THEN
    RAISE EXCEPTION 'SYSTEM_ACCOUNT_NOT_FOUND: Asset Revaluation Reserve account not found for family';
  END IF;

  v_description := COALESCE(btrim(p_description, E' \t\r\n'), '');

  INSERT INTO public.journal_entries (
    family_id,
    client_tx_id,
    entry_date,
    tx_kind,
    description,
    created_by_member_id,
    attributed_member_id
  ) VALUES (
    v_account.family_id,
    p_client_tx_id,
    p_entry_date,
    'REVALUATION',
    v_description,
    v_caller.id,
    COALESCE(v_account.owner_member_id, v_caller.id)
  )
  ON CONFLICT (family_id, client_tx_id) DO NOTHING
  RETURNING id INTO v_entry_id;

  IF v_entry_id IS NULL THEN
    SELECT je.id
    INTO v_existing_entry_id
    FROM public.journal_entries AS je
    WHERE je.family_id = v_account.family_id
      AND je.client_tx_id = p_client_tx_id;
    RETURN v_existing_entry_id;
  END IF;

  v_abs_delta := abs(v_delta);
  IF v_delta > 0 THEN
    INSERT INTO public.journal_lines (journal_entry_id, account_id, debit_paisa, credit_paisa)
    VALUES
      (v_entry_id, p_account_id, v_abs_delta, 0),
      (v_entry_id, v_reserve_account_id, 0, v_abs_delta);
  ELSE
    INSERT INTO public.journal_lines (journal_entry_id, account_id, debit_paisa, credit_paisa)
    VALUES
      (v_entry_id, v_reserve_account_id, v_abs_delta, 0),
      (v_entry_id, p_account_id, 0, v_abs_delta);
  END IF;

  RETURN v_entry_id;
END;
$$;

REVOKE ALL ON FUNCTION public.revalue_asset(uuid, uuid, date, bigint, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.revalue_asset(uuid, uuid, date, bigint, text) TO authenticated;

-- ---------------------------------------------------------------------------
-- 7. toggle_month_lock
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.toggle_month_lock(
  p_family_id uuid,
  p_year_month text,
  p_lock boolean
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_caller        public.family_members;
  v_month_start   date;
  v_month_end     date;
  v_latest_locked text;
  v_expected_next text;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;

  IF p_family_id IS NULL OR p_lock IS NULL THEN
    RAISE EXCEPTION 'INVALID_INPUT: p_family_id and p_lock are required';
  END IF;

  v_caller := public.current_active_member(p_family_id);
  IF v_caller.id IS NULL OR v_caller.role IS DISTINCT FROM 'HEAD'::public.member_role THEN
    RAISE EXCEPTION 'FORBIDDEN_HEAD_ONLY: Only active family head can toggle month locks';
  END IF;

  IF p_year_month IS NULL
    OR length(p_year_month) <> 7
    OR p_year_month !~ '^\d{4}-(0[1-9]|1[0-2])$' THEN
    RAISE EXCEPTION 'INVALID_YEAR_MONTH: year_month must match YYYY-MM';
  END IF;

  -- Serialize lock mutations against concurrent ledger writes and lock toggles.
  PERFORM 1
  FROM public.families AS f
  WHERE f.id = p_family_id
  FOR UPDATE;

  v_month_start := to_date(p_year_month || '-01', 'YYYY-MM-DD');
  v_month_end   := (v_month_start + interval '1 month' - interval '1 day')::date;

  IF p_lock THEN
    IF EXISTS (
      SELECT 1
      FROM public.monthly_locks AS ml
      WHERE ml.family_id = p_family_id
        AND ml.year_month = p_year_month
    ) THEN
      RETURN;
    END IF;

    SELECT max(ml.year_month)
    INTO v_latest_locked
    FROM public.monthly_locks AS ml
    WHERE ml.family_id = p_family_id;

    IF v_latest_locked IS NOT NULL THEN
      v_expected_next := to_char(
        to_date(v_latest_locked || '-01', 'YYYY-MM-DD') + interval '1 month',
        'YYYY-MM'
      );
      IF p_year_month <> v_expected_next THEN
        RAISE EXCEPTION 'NON_SEQUENTIAL_LOCK: Expected next lock month % instead of % (latest locked: %)',
          v_expected_next, p_year_month, v_latest_locked;
      END IF;
    END IF;

    INSERT INTO public.monthly_locks (
      family_id,
      year_month,
      month_end_date,
      locked_by_member_id
    ) VALUES (
      p_family_id,
      p_year_month,
      v_month_end,
      v_caller.id
    );
  ELSE
    SELECT max(ml.year_month)
    INTO v_latest_locked
    FROM public.monthly_locks AS ml
    WHERE ml.family_id = p_family_id;

    IF v_latest_locked IS NULL OR v_latest_locked <> p_year_month THEN
      RAISE EXCEPTION 'NON_SEQUENTIAL_UNLOCK: Can only unlock the latest locked month (%)',
        COALESCE(v_latest_locked, 'none');
    END IF;

    DELETE FROM public.monthly_locks
    WHERE family_id = p_family_id
      AND year_month = p_year_month;
  END IF;
END;
$$;

REVOKE ALL ON FUNCTION public.toggle_month_lock(uuid, text, boolean) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.toggle_month_lock(uuid, text, boolean) TO authenticated;


-- ============================================================================
-- FILE: 202612030004_reporting_rpcs.sql
-- ============================================================================
-- Dashboard summary and monthly cumulative reporting RPCs.
-- Builds on 202612030001_core_schema_and_rls.sql, 202612030002_onboarding_rpcs.sql,
-- and 202612030003_ledger_rpcs.sql (PostgreSQL 15+ on Supabase).

-- ---------------------------------------------------------------------------
-- 1. get_dashboard_summary
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.get_dashboard_summary(
  p_family_id uuid,
  p_year_month text
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_caller               public.family_members;
  v_month_start          date;
  v_month_end            date;
  v_prev_month_end       date;
  v_total_assets_paisa   bigint := 0;
  v_total_liab_paisa     bigint := 0;
  v_net_worth_paisa      bigint := 0;
  v_prev_net_worth_paisa bigint := 0;
  v_month_income_paisa   bigint := 0;
  v_month_expense_paisa  bigint := 0;
  v_month_surplus_paisa  bigint := 0;
  v_accounts             jsonb;
  v_spending_by_category jsonb;
  v_recent_entries       jsonb;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;

  IF p_family_id IS NULL THEN
    RAISE EXCEPTION 'INVALID_INPUT: p_family_id is required';
  END IF;

  v_caller := public.current_active_member(p_family_id);
  IF v_caller.id IS NULL THEN
    RAISE EXCEPTION 'FORBIDDEN_NOT_MEMBER: User is not an active member of this family';
  END IF;

  IF p_year_month IS NULL
    OR length(p_year_month) <> 7
    OR p_year_month !~ '^\d{4}-(0[1-9]|1[0-2])$' THEN
    RAISE EXCEPTION 'INVALID_YEAR_MONTH: year_month must match YYYY-MM';
  END IF;

  v_month_start    := to_date(p_year_month || '-01', 'YYYY-MM-DD');
  v_month_end      := (v_month_start + interval '1 month' - interval '1 day')::date;
  v_prev_month_end := (v_month_start - interval '1 day')::date;

  -- Cumulative balance sheet figures as of v_month_end / v_prev_month_end and monthly P&L.
  SELECT
    COALESCE(SUM(
      CASE
        WHEN a.account_type = 'ASSET' AND je.entry_date <= v_month_end
        THEN jl.debit_paisa - jl.credit_paisa
        ELSE 0
      END
    ), 0)::bigint,
    COALESCE(SUM(
      CASE
        WHEN a.account_type = 'LIABILITY' AND je.entry_date <= v_month_end
        THEN jl.credit_paisa - jl.debit_paisa
        ELSE 0
      END
    ), 0)::bigint,
    (
      COALESCE(SUM(
        CASE
          WHEN a.account_type = 'ASSET' AND je.entry_date <= v_prev_month_end
          THEN jl.debit_paisa - jl.credit_paisa
          ELSE 0
        END
      ), 0)
      - COALESCE(SUM(
        CASE
          WHEN a.account_type = 'LIABILITY' AND je.entry_date <= v_prev_month_end
          THEN jl.credit_paisa - jl.debit_paisa
          ELSE 0
        END
      ), 0)
    )::bigint,
    COALESCE(SUM(
      CASE
        WHEN a.account_type = 'INCOME'
         AND je.entry_date BETWEEN v_month_start AND v_month_end
        THEN jl.credit_paisa - jl.debit_paisa
        ELSE 0
      END
    ), 0)::bigint,
    COALESCE(SUM(
      CASE
        WHEN a.account_type = 'EXPENSE'
         AND je.entry_date BETWEEN v_month_start AND v_month_end
        THEN jl.debit_paisa - jl.credit_paisa
        ELSE 0
      END
    ), 0)::bigint
  INTO
    v_total_assets_paisa,
    v_total_liab_paisa,
    v_prev_net_worth_paisa,
    v_month_income_paisa,
    v_month_expense_paisa
  FROM public.journal_lines AS jl
  JOIN public.journal_entries AS je
    ON je.id = jl.journal_entry_id
  JOIN public.accounts AS a
    ON a.id = jl.account_id
  WHERE je.family_id = p_family_id
    AND je.status = 'POSTED'
    AND je.entry_date <= v_month_end;

  v_net_worth_paisa     := v_total_assets_paisa - v_total_liab_paisa;
  v_month_surplus_paisa := v_month_income_paisa - v_month_expense_paisa;

  -- Active ASSET/LIABILITY accounts plus any archived or inactive-member account
  -- carrying a non-zero cumulative balance as of v_month_end.
  WITH account_balances AS (
    SELECT
      jl.account_id,
      COALESCE(SUM(
        CASE
          WHEN a.account_type = 'ASSET' THEN jl.debit_paisa - jl.credit_paisa
          ELSE jl.credit_paisa - jl.debit_paisa
        END
      ), 0)::bigint AS balance_paisa
    FROM public.journal_lines AS jl
    JOIN public.journal_entries AS je
      ON je.id = jl.journal_entry_id
    JOIN public.accounts AS a
      ON a.id = jl.account_id
    WHERE je.family_id = p_family_id
      AND je.status = 'POSTED'
      AND je.entry_date <= v_month_end
      AND a.family_id = p_family_id
      AND a.account_type IN ('ASSET', 'LIABILITY')
    GROUP BY jl.account_id
  )
  SELECT COALESCE(
    jsonb_agg(
      jsonb_build_object(
        'id', a.id,
        'name', a.name,
        'account_type', a.account_type,
        'subtype', a.subtype,
        'owner_member_id', a.owner_member_id,
        'owner_display_name', fm.display_name,
        'owner_is_active', COALESCE(fm.is_active, true),
        'is_archived', a.is_archived,
        'balance_paisa', COALESCE(ab.balance_paisa, 0)::bigint
      )
      ORDER BY a.account_type ASC, a.subtype ASC, a.sort_order ASC, a.name ASC
    ),
    '[]'::jsonb
  )
  INTO v_accounts
  FROM public.accounts AS a
  LEFT JOIN account_balances AS ab
    ON ab.account_id = a.id
  LEFT JOIN public.family_members AS fm
    ON fm.id = a.owner_member_id
  WHERE a.family_id = p_family_id
    AND a.account_type IN ('ASSET', 'LIABILITY')
    AND (
      (a.is_archived = false AND COALESCE(fm.is_active, true) = true)
      OR COALESCE(ab.balance_paisa, 0) <> 0
    );

  -- Expense categories with net spend > 0 in the selected month.
  SELECT COALESCE(
    jsonb_agg(
      jsonb_build_object(
        'account_id', cat.account_id,
        'name', cat.name,
        'amount_paisa', cat.amount_paisa
      )
      ORDER BY cat.amount_paisa DESC, cat.name ASC
    ),
    '[]'::jsonb
  )
  INTO v_spending_by_category
  FROM (
    SELECT
      a.id AS account_id,
      a.name,
      COALESCE(SUM(jl.debit_paisa - jl.credit_paisa), 0)::bigint AS amount_paisa
    FROM public.journal_lines AS jl
    JOIN public.journal_entries AS je
      ON je.id = jl.journal_entry_id
    JOIN public.accounts AS a
      ON a.id = jl.account_id
    WHERE je.family_id = p_family_id
      AND je.status = 'POSTED'
      AND je.entry_date BETWEEN v_month_start AND v_month_end
      AND a.family_id = p_family_id
      AND a.account_type = 'EXPENSE'
    GROUP BY a.id, a.name
    HAVING COALESCE(SUM(jl.debit_paisa - jl.credit_paisa), 0) > 0
  ) AS cat;

  -- Latest 10 POSTED journal entries across the family.
  SELECT COALESCE(
    jsonb_agg(
      jsonb_build_object(
        'id', re.id,
        'entry_date', to_char(re.entry_date, 'YYYY-MM-DD'),
        'tx_kind', re.tx_kind,
        'transfer_subtype', re.transfer_subtype,
        'description', re.description,
        'amount_paisa', re.amount_paisa,
        'primary_account_name', re.primary_account_name,
        'secondary_account_name', re.secondary_account_name,
        'attributed_member_id', re.attributed_member_id,
        'attributed_member_name', re.attributed_member_name,
        'created_by_member_id', re.created_by_member_id,
        'created_at', re.created_at
      )
      ORDER BY re.entry_date DESC, re.created_at DESC, re.id DESC
    ),
    '[]'::jsonb
  )
  INTO v_recent_entries
  FROM (
    SELECT
      je.id,
      je.entry_date,
      je.tx_kind,
      je.transfer_subtype,
      je.description,
      COALESCE(SUM(jl.debit_paisa), 0)::bigint AS amount_paisa,
      COALESCE(
        CASE je.tx_kind
          WHEN 'INCOME' THEN (
            SELECT a2.name
            FROM public.journal_lines AS jl2
            JOIN public.accounts AS a2 ON a2.id = jl2.account_id
            WHERE jl2.journal_entry_id = je.id AND jl2.credit_paisa > 0
            ORDER BY (a2.account_type = 'INCOME') DESC, jl2.credit_paisa DESC, a2.name ASC
            LIMIT 1
          )
          WHEN 'EXPENSE' THEN (
            SELECT a2.name
            FROM public.journal_lines AS jl2
            JOIN public.accounts AS a2 ON a2.id = jl2.account_id
            WHERE jl2.journal_entry_id = je.id AND jl2.debit_paisa > 0
            ORDER BY (a2.account_type = 'EXPENSE') DESC, jl2.debit_paisa DESC, a2.name ASC
            LIMIT 1
          )
          WHEN 'TRANSFER' THEN (
            SELECT a2.name
            FROM public.journal_lines AS jl2
            JOIN public.accounts AS a2 ON a2.id = jl2.account_id
            WHERE jl2.journal_entry_id = je.id AND jl2.credit_paisa > 0
            ORDER BY jl2.credit_paisa DESC, a2.name ASC
            LIMIT 1
          )
          WHEN 'LOAN_BORROW' THEN (
            SELECT a2.name
            FROM public.journal_lines AS jl2
            JOIN public.accounts AS a2 ON a2.id = jl2.account_id
            WHERE jl2.journal_entry_id = je.id AND jl2.credit_paisa > 0
            ORDER BY (a2.account_type = 'LIABILITY') DESC, jl2.credit_paisa DESC, a2.name ASC
            LIMIT 1
          )
          WHEN 'LOAN_REPAYMENT' THEN (
            SELECT a2.name
            FROM public.journal_lines AS jl2
            JOIN public.accounts AS a2 ON a2.id = jl2.account_id
            WHERE jl2.journal_entry_id = je.id AND jl2.debit_paisa > 0
            ORDER BY (a2.account_type = 'LIABILITY') DESC, jl2.debit_paisa DESC, a2.name ASC
            LIMIT 1
          )
          ELSE (
            SELECT a2.name
            FROM public.journal_lines AS jl2
            JOIN public.accounts AS a2 ON a2.id = jl2.account_id
            WHERE jl2.journal_entry_id = je.id
            ORDER BY (a2.account_type <> 'EQUITY') DESC, jl2.debit_paisa DESC, jl2.credit_paisa DESC, a2.name ASC
            LIMIT 1
          )
        END,
        ''
      ) AS primary_account_name,
      COALESCE(
        CASE je.tx_kind
          WHEN 'INCOME' THEN (
            SELECT a2.name
            FROM public.journal_lines AS jl2
            JOIN public.accounts AS a2 ON a2.id = jl2.account_id
            WHERE jl2.journal_entry_id = je.id AND jl2.debit_paisa > 0
            ORDER BY (a2.account_type = 'ASSET') DESC, jl2.debit_paisa DESC, a2.name ASC
            LIMIT 1
          )
          WHEN 'EXPENSE' THEN (
            SELECT a2.name
            FROM public.journal_lines AS jl2
            JOIN public.accounts AS a2 ON a2.id = jl2.account_id
            WHERE jl2.journal_entry_id = je.id AND jl2.credit_paisa > 0
            ORDER BY jl2.credit_paisa DESC, a2.name ASC
            LIMIT 1
          )
          WHEN 'TRANSFER' THEN (
            SELECT a2.name
            FROM public.journal_lines AS jl2
            JOIN public.accounts AS a2 ON a2.id = jl2.account_id
            WHERE jl2.journal_entry_id = je.id AND jl2.debit_paisa > 0
            ORDER BY jl2.debit_paisa DESC, a2.name ASC
            LIMIT 1
          )
          WHEN 'LOAN_BORROW' THEN (
            SELECT a2.name
            FROM public.journal_lines AS jl2
            JOIN public.accounts AS a2 ON a2.id = jl2.account_id
            WHERE jl2.journal_entry_id = je.id AND jl2.debit_paisa > 0
            ORDER BY (a2.account_type = 'ASSET') DESC, jl2.debit_paisa DESC, a2.name ASC
            LIMIT 1
          )
          WHEN 'LOAN_REPAYMENT' THEN (
            SELECT a2.name
            FROM public.journal_lines AS jl2
            JOIN public.accounts AS a2 ON a2.id = jl2.account_id
            WHERE jl2.journal_entry_id = je.id AND jl2.credit_paisa > 0
            ORDER BY (a2.account_type = 'ASSET') DESC, jl2.credit_paisa DESC, a2.name ASC
            LIMIT 1
          )
          ELSE (
            SELECT a2.name
            FROM public.journal_lines AS jl2
            JOIN public.accounts AS a2 ON a2.id = jl2.account_id
            WHERE jl2.journal_entry_id = je.id
            ORDER BY (a2.account_type = 'EQUITY') DESC, jl2.credit_paisa DESC, jl2.debit_paisa DESC, a2.name ASC
            LIMIT 1
          )
        END,
        ''
      ) AS secondary_account_name,
      je.attributed_member_id,
      am.display_name AS attributed_member_name,
      je.created_by_member_id,
      je.created_at
    FROM public.journal_entries AS je
    JOIN public.family_members AS am
      ON am.id = je.attributed_member_id
    JOIN public.journal_lines AS jl
      ON jl.journal_entry_id = je.id
    WHERE je.family_id = p_family_id
      AND je.status = 'POSTED'
    GROUP BY
      je.id,
      je.entry_date,
      je.tx_kind,
      je.transfer_subtype,
      je.description,
      je.attributed_member_id,
      am.display_name,
      je.created_by_member_id,
      je.created_at
    ORDER BY je.entry_date DESC, je.created_at DESC, je.id DESC
    LIMIT 10
  ) AS re;

  RETURN jsonb_build_object(
    'year_month', p_year_month,
    'total_assets_paisa', v_total_assets_paisa,
    'total_liabilities_paisa', v_total_liab_paisa,
    'net_worth_paisa', v_net_worth_paisa,
    'prev_month_net_worth_paisa', v_prev_net_worth_paisa,
    'month_income_paisa', v_month_income_paisa,
    'month_expense_paisa', v_month_expense_paisa,
    'month_surplus_paisa', v_month_surplus_paisa,
    'accounts', v_accounts,
    'spending_by_category', v_spending_by_category,
    'recent_entries', v_recent_entries
  );
END;
$$;

REVOKE ALL ON FUNCTION public.get_dashboard_summary(uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_dashboard_summary(uuid, text) TO authenticated;

-- ---------------------------------------------------------------------------
-- 2. get_monthly_report
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.get_monthly_report(
  p_family_id uuid,
  p_year_month text
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_caller                      public.family_members;
  v_month_start                 date;
  v_month_end                   date;
  v_prev_month_end              date;
  v_is_locked                   boolean := false;
  v_month_income_paisa          bigint := 0;
  v_month_expense_paisa         bigint := 0;
  v_month_surplus_paisa         bigint := 0;
  v_prev_net_worth_paisa        bigint := 0;
  v_end_total_assets_paisa      bigint := 0;
  v_end_total_liabilities_paisa bigint := 0;
  v_end_total_equity_paisa      bigint := 0;
  v_end_net_worth_paisa         bigint := 0;
  v_is_balanced                 boolean := true;
  v_income_by_category          jsonb;
  v_spent_expense_categories    jsonb;
  v_unspent_expense_categories  jsonb;
  v_member_summary              jsonb;
  v_balance_sheet_accounts      jsonb;
  v_six_month_trend             jsonb;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;

  IF p_family_id IS NULL THEN
    RAISE EXCEPTION 'INVALID_INPUT: p_family_id is required';
  END IF;

  v_caller := public.current_active_member(p_family_id);
  IF v_caller.id IS NULL THEN
    RAISE EXCEPTION 'FORBIDDEN_NOT_MEMBER: User is not an active member of this family';
  END IF;

  IF p_year_month IS NULL
    OR length(p_year_month) <> 7
    OR p_year_month !~ '^\d{4}-(0[1-9]|1[0-2])$' THEN
    RAISE EXCEPTION 'INVALID_YEAR_MONTH: year_month must match YYYY-MM';
  END IF;

  v_month_start    := to_date(p_year_month || '-01', 'YYYY-MM-DD');
  v_month_end      := (v_month_start + interval '1 month' - interval '1 day')::date;
  v_prev_month_end := (v_month_start - interval '1 day')::date;

  SELECT EXISTS (
    SELECT 1
    FROM public.monthly_locks AS ml
    WHERE ml.family_id = p_family_id
      AND ml.year_month = p_year_month
  )
  INTO v_is_locked;

  -- Monthly P&L and cumulative Balance Sheet totals (Assets, Liabilities, Equity + Retained Earnings).
  SELECT
    COALESCE(SUM(
      CASE
        WHEN a.account_type = 'INCOME'
         AND je.entry_date BETWEEN v_month_start AND v_month_end
        THEN jl.credit_paisa - jl.debit_paisa
        ELSE 0
      END
    ), 0)::bigint,
    COALESCE(SUM(
      CASE
        WHEN a.account_type = 'EXPENSE'
         AND je.entry_date BETWEEN v_month_start AND v_month_end
        THEN jl.debit_paisa - jl.credit_paisa
        ELSE 0
      END
    ), 0)::bigint,
    (
      COALESCE(SUM(
        CASE
          WHEN a.account_type = 'ASSET' AND je.entry_date <= v_prev_month_end
          THEN jl.debit_paisa - jl.credit_paisa
          ELSE 0
        END
      ), 0)
      - COALESCE(SUM(
        CASE
          WHEN a.account_type = 'LIABILITY' AND je.entry_date <= v_prev_month_end
          THEN jl.credit_paisa - jl.debit_paisa
          ELSE 0
        END
      ), 0)
    )::bigint,
    COALESCE(SUM(
      CASE
        WHEN a.account_type = 'ASSET'
        THEN jl.debit_paisa - jl.credit_paisa
        ELSE 0
      END
    ), 0)::bigint,
    COALESCE(SUM(
      CASE
        WHEN a.account_type = 'LIABILITY'
        THEN jl.credit_paisa - jl.debit_paisa
        ELSE 0
      END
    ), 0)::bigint,
    (
      COALESCE(SUM(
        CASE
          WHEN a.account_type = 'EQUITY'
          THEN jl.credit_paisa - jl.debit_paisa
          ELSE 0
        END
      ), 0)
      + COALESCE(SUM(
        CASE
          WHEN a.account_type = 'INCOME'
          THEN jl.credit_paisa - jl.debit_paisa
          ELSE 0
        END
      ), 0)
      - COALESCE(SUM(
        CASE
          WHEN a.account_type = 'EXPENSE'
          THEN jl.debit_paisa - jl.credit_paisa
          ELSE 0
        END
      ), 0)
    )::bigint
  INTO
    v_month_income_paisa,
    v_month_expense_paisa,
    v_prev_net_worth_paisa,
    v_end_total_assets_paisa,
    v_end_total_liabilities_paisa,
    v_end_total_equity_paisa
  FROM public.journal_lines AS jl
  JOIN public.journal_entries AS je
    ON je.id = jl.journal_entry_id
  JOIN public.accounts AS a
    ON a.id = jl.account_id
  WHERE je.family_id = p_family_id
    AND je.status = 'POSTED'
    AND je.entry_date <= v_month_end;

  v_month_surplus_paisa := v_month_income_paisa - v_month_expense_paisa;
  v_end_net_worth_paisa := v_end_total_assets_paisa - v_end_total_liabilities_paisa;
  v_is_balanced         := (v_end_total_assets_paisa = (v_end_total_liabilities_paisa + v_end_total_equity_paisa));

  -- Income categories with net income > 0 in the selected month.
  SELECT COALESCE(
    jsonb_agg(
      jsonb_build_object(
        'account_id', cat.account_id,
        'name', cat.name,
        'amount_paisa', cat.amount_paisa
      )
      ORDER BY cat.amount_paisa DESC, cat.name ASC
    ),
    '[]'::jsonb
  )
  INTO v_income_by_category
  FROM (
    SELECT
      a.id AS account_id,
      a.name,
      COALESCE(SUM(jl.credit_paisa - jl.debit_paisa), 0)::bigint AS amount_paisa
    FROM public.journal_lines AS jl
    JOIN public.journal_entries AS je
      ON je.id = jl.journal_entry_id
    JOIN public.accounts AS a
      ON a.id = jl.account_id
    WHERE je.family_id = p_family_id
      AND je.status = 'POSTED'
      AND je.entry_date BETWEEN v_month_start AND v_month_end
      AND a.family_id = p_family_id
      AND a.account_type = 'INCOME'
    GROUP BY a.id, a.name
    HAVING COALESCE(SUM(jl.credit_paisa - jl.debit_paisa), 0) > 0
  ) AS cat;

  -- Expense categories with net spend > 0 in the selected month.
  SELECT COALESCE(
    jsonb_agg(
      jsonb_build_object(
        'account_id', cat.account_id,
        'name', cat.name,
        'amount_paisa', cat.amount_paisa
      )
      ORDER BY cat.amount_paisa DESC, cat.name ASC
    ),
    '[]'::jsonb
  )
  INTO v_spent_expense_categories
  FROM (
    SELECT
      a.id AS account_id,
      a.name,
      COALESCE(SUM(jl.debit_paisa - jl.credit_paisa), 0)::bigint AS amount_paisa
    FROM public.journal_lines AS jl
    JOIN public.journal_entries AS je
      ON je.id = jl.journal_entry_id
    JOIN public.accounts AS a
      ON a.id = jl.account_id
    WHERE je.family_id = p_family_id
      AND je.status = 'POSTED'
      AND je.entry_date BETWEEN v_month_start AND v_month_end
      AND a.family_id = p_family_id
      AND a.account_type = 'EXPENSE'
    GROUP BY a.id, a.name
    HAVING COALESCE(SUM(jl.debit_paisa - jl.credit_paisa), 0) > 0
  ) AS cat;

  -- Active EXPENSE categories with 0 net spend in the selected month.
  WITH month_expense_by_cat AS (
    SELECT
      jl.account_id,
      COALESCE(SUM(jl.debit_paisa - jl.credit_paisa), 0)::bigint AS amount_paisa
    FROM public.journal_lines AS jl
    JOIN public.journal_entries AS je
      ON je.id = jl.journal_entry_id
    JOIN public.accounts AS a
      ON a.id = jl.account_id
    WHERE je.family_id = p_family_id
      AND je.status = 'POSTED'
      AND je.entry_date BETWEEN v_month_start AND v_month_end
      AND a.family_id = p_family_id
      AND a.account_type = 'EXPENSE'
    GROUP BY jl.account_id
  )
  SELECT COALESCE(
    jsonb_agg(
      jsonb_build_object(
        'account_id', a.id,
        'name', a.name
      )
      ORDER BY a.sort_order ASC, a.name ASC
    ),
    '[]'::jsonb
  )
  INTO v_unspent_expense_categories
  FROM public.accounts AS a
  LEFT JOIN month_expense_by_cat AS me
    ON me.account_id = a.id
  WHERE a.family_id = p_family_id
    AND a.account_type = 'EXPENSE'
    AND a.is_archived = false
    AND COALESCE(me.amount_paisa, 0) = 0;

  -- Per-member summary: income/expense by attributed_member_id; MEMBER_TRANSFER kept separate.
  WITH attributed_totals AS (
    SELECT
      je.attributed_member_id AS member_id,
      COALESCE(SUM(
        CASE WHEN a.account_type = 'INCOME' THEN jl.credit_paisa - jl.debit_paisa ELSE 0 END
      ), 0)::bigint AS income_paisa,
      COALESCE(SUM(
        CASE WHEN a.account_type = 'EXPENSE' THEN jl.debit_paisa - jl.credit_paisa ELSE 0 END
      ), 0)::bigint AS expense_paisa
    FROM public.journal_entries AS je
    JOIN public.journal_lines AS jl
      ON jl.journal_entry_id = je.id
    JOIN public.accounts AS a
      ON a.id = jl.account_id
    WHERE je.family_id = p_family_id
      AND je.status = 'POSTED'
      AND je.entry_date BETWEEN v_month_start AND v_month_end
      AND a.account_type IN ('INCOME', 'EXPENSE')
    GROUP BY je.attributed_member_id
  ),
  transfer_totals AS (
    SELECT
      a.owner_member_id AS member_id,
      COALESCE(SUM(jl.credit_paisa), 0)::bigint AS sent_paisa,
      COALESCE(SUM(jl.debit_paisa), 0)::bigint AS received_paisa
    FROM public.journal_entries AS je
    JOIN public.journal_lines AS jl
      ON jl.journal_entry_id = je.id
    JOIN public.accounts AS a
      ON a.id = jl.account_id
    WHERE je.family_id = p_family_id
      AND je.status = 'POSTED'
      AND je.entry_date BETWEEN v_month_start AND v_month_end
      AND je.tx_kind = 'TRANSFER'
      AND je.transfer_subtype = 'MEMBER_TRANSFER'
      AND a.owner_member_id IS NOT NULL
    GROUP BY a.owner_member_id
  )
  SELECT COALESCE(
    jsonb_agg(
      jsonb_build_object(
        'member_id', m.id,
        'display_name', m.display_name,
        'is_active', m.is_active,
        'income_paisa', COALESCE(attr.income_paisa, 0)::bigint,
        'expense_paisa', COALESCE(attr.expense_paisa, 0)::bigint,
        'internal_transfer_sent_paisa', COALESCE(tt.sent_paisa, 0)::bigint,
        'internal_transfer_received_paisa', COALESCE(tt.received_paisa, 0)::bigint
      )
      ORDER BY (m.role = 'HEAD') DESC, m.is_active DESC, m.joined_at ASC, m.display_name ASC
    ),
    '[]'::jsonb
  )
  INTO v_member_summary
  FROM public.family_members AS m
  LEFT JOIN attributed_totals AS attr
    ON attr.member_id = m.id
  LEFT JOIN transfer_totals AS tt
    ON tt.member_id = m.id
  WHERE m.family_id = p_family_id
    AND (
      m.is_active = true
      OR COALESCE(attr.income_paisa, 0) <> 0
      OR COALESCE(attr.expense_paisa, 0) <> 0
      OR COALESCE(tt.sent_paisa, 0) <> 0
      OR COALESCE(tt.received_paisa, 0) <> 0
    );

  -- Balance sheet accounts as of v_month_end (preserving inactive-member / archived non-zero balances).
  WITH account_balances AS (
    SELECT
      jl.account_id,
      COALESCE(SUM(
        CASE
          WHEN a.account_type = 'ASSET' THEN jl.debit_paisa - jl.credit_paisa
          ELSE jl.credit_paisa - jl.debit_paisa
        END
      ), 0)::bigint AS balance_paisa
    FROM public.journal_lines AS jl
    JOIN public.journal_entries AS je
      ON je.id = jl.journal_entry_id
    JOIN public.accounts AS a
      ON a.id = jl.account_id
    WHERE je.family_id = p_family_id
      AND je.status = 'POSTED'
      AND je.entry_date <= v_month_end
      AND a.family_id = p_family_id
      AND a.account_type IN ('ASSET', 'LIABILITY')
    GROUP BY jl.account_id
  )
  SELECT COALESCE(
    jsonb_agg(
      jsonb_build_object(
        'id', a.id,
        'name', a.name,
        'account_type', a.account_type,
        'subtype', a.subtype,
        'owner_member_id', a.owner_member_id,
        'owner_display_name', fm.display_name,
        'owner_is_active', COALESCE(fm.is_active, true),
        'balance_paisa', COALESCE(ab.balance_paisa, 0)::bigint
      )
      ORDER BY a.account_type ASC, a.subtype ASC, a.sort_order ASC, a.name ASC
    ),
    '[]'::jsonb
  )
  INTO v_balance_sheet_accounts
  FROM public.accounts AS a
  LEFT JOIN account_balances AS ab
    ON ab.account_id = a.id
  LEFT JOIN public.family_members AS fm
    ON fm.id = a.owner_member_id
  WHERE a.family_id = p_family_id
    AND a.account_type IN ('ASSET', 'LIABILITY')
    AND (
      (a.is_archived = false AND COALESCE(fm.is_active, true) = true)
      OR COALESCE(ab.balance_paisa, 0) <> 0
    );

  -- 6 consecutive months ending with p_year_month in chronological order.
  WITH trend_months AS (
    SELECT
      gs.month_start::date AS month_start,
      to_char(gs.month_start::date, 'YYYY-MM') AS year_month
    FROM generate_series(
      (v_month_start - interval '5 months')::timestamp,
      v_month_start::timestamp,
      interval '1 month'
    ) AS gs(month_start)
  ),
  monthly_deltas AS (
    SELECT
      date_trunc('month', je.entry_date::timestamp)::date AS entry_month,
      COALESCE(SUM(
        CASE WHEN a.account_type = 'INCOME' THEN jl.credit_paisa - jl.debit_paisa ELSE 0 END
      ), 0)::bigint AS income_paisa,
      COALESCE(SUM(
        CASE WHEN a.account_type = 'EXPENSE' THEN jl.debit_paisa - jl.credit_paisa ELSE 0 END
      ), 0)::bigint AS expense_paisa,
      (
        COALESCE(SUM(
          CASE WHEN a.account_type = 'ASSET' THEN jl.debit_paisa - jl.credit_paisa ELSE 0 END
        ), 0)
        - COALESCE(SUM(
          CASE WHEN a.account_type = 'LIABILITY' THEN jl.credit_paisa - jl.debit_paisa ELSE 0 END
        ), 0)
      )::bigint AS net_worth_delta_paisa
    FROM public.journal_lines AS jl
    JOIN public.journal_entries AS je
      ON je.id = jl.journal_entry_id
    JOIN public.accounts AS a
      ON a.id = jl.account_id
    WHERE je.family_id = p_family_id
      AND je.status = 'POSTED'
      AND je.entry_date <= v_month_end
    GROUP BY date_trunc('month', je.entry_date::timestamp)::date
  )
  SELECT COALESCE(
    jsonb_agg(
      jsonb_build_object(
        'year_month', t.year_month,
        'income_paisa', t.income_paisa,
        'expense_paisa', t.expense_paisa,
        'net_worth_paisa', t.net_worth_paisa
      )
      ORDER BY t.month_start ASC
    ),
    '[]'::jsonb
  )
  INTO v_six_month_trend
  FROM (
    SELECT
      tm.month_start,
      tm.year_month,
      COALESCE(SUM(CASE WHEN md.entry_month = tm.month_start THEN md.income_paisa ELSE 0 END), 0)::bigint AS income_paisa,
      COALESCE(SUM(CASE WHEN md.entry_month = tm.month_start THEN md.expense_paisa ELSE 0 END), 0)::bigint AS expense_paisa,
      COALESCE(SUM(md.net_worth_delta_paisa), 0)::bigint AS net_worth_paisa
    FROM trend_months AS tm
    LEFT JOIN monthly_deltas AS md
      ON md.entry_month <= tm.month_start
    GROUP BY tm.month_start, tm.year_month
  ) AS t;

  RETURN jsonb_build_object(
    'year_month', p_year_month,
    'is_locked', v_is_locked,
    'month_income_paisa', v_month_income_paisa,
    'month_expense_paisa', v_month_expense_paisa,
    'month_surplus_paisa', v_month_surplus_paisa,
    'prev_net_worth_paisa', v_prev_net_worth_paisa,
    'end_total_assets_paisa', v_end_total_assets_paisa,
    'end_total_liabilities_paisa', v_end_total_liabilities_paisa,
    'end_total_equity_paisa', v_end_total_equity_paisa,
    'end_net_worth_paisa', v_end_net_worth_paisa,
    'is_balanced', v_is_balanced,
    'income_by_category', v_income_by_category,
    'spent_expense_categories', v_spent_expense_categories,
    'unspent_expense_categories', v_unspent_expense_categories,
    'member_summary', v_member_summary,
    'balance_sheet_accounts', v_balance_sheet_accounts,
    'six_month_trend', v_six_month_trend
  );
END;
$$;

REVOKE ALL ON FUNCTION public.get_monthly_report(uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_monthly_report(uuid, text) TO authenticated;


-- ============================================================================
-- FILE: 202612030005_budgets_projects_shopping.sql
-- ============================================================================
-- Monthly budgets, projects & tasks, and collaborative shopping lists schema + RPCs.
-- Builds on 202612030001_core_schema_and_rls.sql, 202612030002_onboarding_rpcs.sql,
-- 202612030003_ledger_rpcs.sql, and 202612030004_reporting_rpcs.sql (PostgreSQL 15+ on Supabase).

-- ---------------------------------------------------------------------------
-- 1. New Tables (Monthly Budgets, Projects, Project Tasks, Shopping Lists)
-- ---------------------------------------------------------------------------

CREATE TABLE public.monthly_budgets (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  family_id uuid NOT NULL REFERENCES public.families (id) ON DELETE CASCADE,
  year_month text NOT NULL CHECK (year_month ~ '^\d{4}-(0[1-9]|1[0-2])$'),
  account_id uuid NOT NULL REFERENCES public.accounts (id) ON DELETE CASCADE,
  budget_paisa bigint NOT NULL CHECK (budget_paisa >= 0),
  updated_by_member_id uuid NOT NULL REFERENCES public.family_members (id),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT monthly_budgets_family_month_account_unique UNIQUE (family_id, year_month, account_id)
);

CREATE TABLE public.projects (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  family_id uuid NOT NULL REFERENCES public.families (id) ON DELETE CASCADE,
  name text NOT NULL,
  description text NOT NULL DEFAULT '',
  budget_paisa bigint NOT NULL DEFAULT 0 CHECK (budget_paisa >= 0),
  target_date date,
  status text NOT NULL DEFAULT 'ACTIVE' CHECK (status IN ('ACTIVE', 'COMPLETED')),
  created_by_member_id uuid NOT NULL REFERENCES public.family_members (id),
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE public.project_tasks (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  project_id uuid NOT NULL REFERENCES public.projects (id) ON DELETE CASCADE,
  family_id uuid NOT NULL REFERENCES public.families (id) ON DELETE CASCADE,
  name text NOT NULL,
  budget_paisa bigint NOT NULL DEFAULT 0 CHECK (budget_paisa >= 0),
  is_completed boolean NOT NULL DEFAULT false,
  sort_order int NOT NULL DEFAULT 0,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE public.shopping_lists (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  family_id uuid NOT NULL REFERENCES public.families (id) ON DELETE CASCADE,
  title text NOT NULL,
  shopping_date date NOT NULL DEFAULT CURRENT_DATE,
  status text NOT NULL DEFAULT 'OPEN' CHECK (status IN ('OPEN', 'POSTED')),
  project_id uuid REFERENCES public.projects (id) ON DELETE SET NULL,
  project_task_id uuid REFERENCES public.project_tasks (id) ON DELETE SET NULL,
  posted_journal_entry_id uuid REFERENCES public.journal_entries (id) ON DELETE SET NULL,
  created_by_member_id uuid NOT NULL REFERENCES public.family_members (id),
  posted_by_member_id uuid REFERENCES public.family_members (id),
  posted_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE public.shopping_list_items (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  shopping_list_id uuid NOT NULL REFERENCES public.shopping_lists (id) ON DELETE CASCADE,
  family_id uuid NOT NULL REFERENCES public.families (id) ON DELETE CASCADE,
  item_name text NOT NULL,
  quantity_label text NOT NULL DEFAULT '',
  expense_account_id uuid NOT NULL REFERENCES public.accounts (id),
  estimated_paisa bigint NOT NULL DEFAULT 0 CHECK (estimated_paisa >= 0),
  actual_paisa bigint NOT NULL DEFAULT 0 CHECK (actual_paisa >= 0),
  is_bought boolean NOT NULL DEFAULT false,
  sort_order int NOT NULL DEFAULT 0,
  created_at timestamptz NOT NULL DEFAULT now()
);

-- ---------------------------------------------------------------------------
-- 2. Journal Entry Project Tagging & Performance Indexes
-- ---------------------------------------------------------------------------

ALTER TABLE public.journal_entries
  ADD COLUMN IF NOT EXISTS project_id uuid REFERENCES public.projects (id) ON DELETE SET NULL;

ALTER TABLE public.journal_entries
  ADD COLUMN IF NOT EXISTS project_task_id uuid REFERENCES public.project_tasks (id) ON DELETE SET NULL;

CREATE INDEX IF NOT EXISTS idx_journal_entries_project_id
  ON public.journal_entries (project_id);

CREATE INDEX IF NOT EXISTS idx_journal_entries_project_task_id
  ON public.journal_entries (project_task_id);

CREATE INDEX IF NOT EXISTS idx_monthly_budgets_family_year_month
  ON public.monthly_budgets (family_id, year_month);

CREATE INDEX IF NOT EXISTS idx_projects_family_id
  ON public.projects (family_id);

CREATE INDEX IF NOT EXISTS idx_project_tasks_project_id
  ON public.project_tasks (project_id);

CREATE INDEX IF NOT EXISTS idx_shopping_lists_family_created_at
  ON public.shopping_lists (family_id, created_at DESC);

CREATE INDEX IF NOT EXISTS idx_shopping_list_items_shopping_list_id
  ON public.shopping_list_items (shopping_list_id);

-- ---------------------------------------------------------------------------
-- 3. Row-Level Security (Open Family Read, Zero Direct Client Writes)
-- ---------------------------------------------------------------------------

ALTER TABLE public.monthly_budgets ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.projects ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.project_tasks ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.shopping_lists ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.shopping_list_items ENABLE ROW LEVEL SECURITY;

CREATE POLICY monthly_budgets_select_active_member
  ON public.monthly_budgets
  FOR SELECT
  TO authenticated
  USING (public.current_active_member(family_id) IS NOT NULL);

CREATE POLICY projects_select_active_member
  ON public.projects
  FOR SELECT
  TO authenticated
  USING (public.current_active_member(family_id) IS NOT NULL);

CREATE POLICY project_tasks_select_active_member
  ON public.project_tasks
  FOR SELECT
  TO authenticated
  USING (public.current_active_member(family_id) IS NOT NULL);

CREATE POLICY shopping_lists_select_active_member
  ON public.shopping_lists
  FOR SELECT
  TO authenticated
  USING (public.current_active_member(family_id) IS NOT NULL);

CREATE POLICY shopping_list_items_select_active_member
  ON public.shopping_list_items
  FOR SELECT
  TO authenticated
  USING (public.current_active_member(family_id) IS NOT NULL);

-- ---------------------------------------------------------------------------
-- 4. Internal Helpers (not callable by clients)
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public._assert_project_task_in_family(
  p_family_id uuid,
  p_project_id uuid,
  p_project_task_id uuid
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_project public.projects;
  v_task    public.project_tasks;
BEGIN
  IF p_project_id IS NULL THEN
    IF p_project_task_id IS NOT NULL THEN
      RAISE EXCEPTION 'INVALID_INPUT: p_project_id is required when p_project_task_id is provided';
    END IF;
    RETURN;
  END IF;

  SELECT *
  INTO v_project
  FROM public.projects AS p
  WHERE p.id = p_project_id;

  IF v_project.id IS NULL OR v_project.family_id IS DISTINCT FROM p_family_id THEN
    RAISE EXCEPTION 'PROJECT_NOT_IN_FAMILY: Project does not belong to this family';
  END IF;

  IF p_project_task_id IS NOT NULL THEN
    SELECT *
    INTO v_task
    FROM public.project_tasks AS pt
    WHERE pt.id = p_project_task_id;

    IF v_task.id IS NULL OR v_task.family_id IS DISTINCT FROM p_family_id THEN
      RAISE EXCEPTION 'TASK_NOT_IN_FAMILY: Project task does not belong to this family';
    END IF;

    IF v_task.project_id IS DISTINCT FROM p_project_id THEN
      RAISE EXCEPTION 'TASK_PROJECT_MISMATCH: Project task does not belong to the specified project';
    END IF;
  END IF;
END;
$$;

REVOKE ALL ON FUNCTION public._assert_project_task_in_family(uuid, uuid, uuid) FROM PUBLIC, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 5. tag_entry_project (Backwards-compatible Project/Task Tagging)
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.tag_entry_project(
  p_entry_id uuid,
  p_project_id uuid,
  p_project_task_id uuid DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_entry  public.journal_entries;
  v_caller public.family_members;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;

  IF p_entry_id IS NULL THEN
    RAISE EXCEPTION 'INVALID_INPUT: p_entry_id is required';
  END IF;

  SELECT *
  INTO v_entry
  FROM public.journal_entries AS je
  WHERE je.id = p_entry_id
  FOR UPDATE;

  IF v_entry.id IS NULL THEN
    RAISE EXCEPTION 'ENTRY_NOT_FOUND: Journal entry not found';
  END IF;

  v_caller := public.current_active_member(v_entry.family_id);
  IF v_caller.id IS NULL THEN
    RAISE EXCEPTION 'FORBIDDEN_NOT_MEMBER: User is not an active member of this family';
  END IF;

  IF v_entry.status <> 'POSTED' THEN
    RAISE EXCEPTION 'ENTRY_NOT_POSTED: Only POSTED journal entries can be tagged';
  END IF;

  PERFORM public._assert_entry_date_unlocked(v_entry.family_id, v_entry.entry_date);
  PERFORM public._assert_project_task_in_family(v_entry.family_id, p_project_id, p_project_task_id);

  UPDATE public.journal_entries
  SET
    project_id = p_project_id,
    project_task_id = p_project_task_id
  WHERE id = p_entry_id;
END;
$$;

REVOKE ALL ON FUNCTION public.tag_entry_project(uuid, uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.tag_entry_project(uuid, uuid, uuid) TO authenticated;

-- ---------------------------------------------------------------------------
-- 6. Monthly Budget RPCs
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.upsert_monthly_budget(
  p_family_id uuid,
  p_year_month text,
  p_account_id uuid,
  p_budget_paisa bigint
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_caller    public.family_members;
  v_account   public.accounts;
  v_budget_id uuid;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;

  IF p_family_id IS NULL OR p_account_id IS NULL THEN
    RAISE EXCEPTION 'INVALID_INPUT: p_family_id and p_account_id are required';
  END IF;

  v_caller := public.current_active_member(p_family_id);
  IF v_caller.id IS NULL OR v_caller.role IS DISTINCT FROM 'HEAD'::public.member_role THEN
    RAISE EXCEPTION 'FORBIDDEN_HEAD_ONLY: Only active family head can manage monthly budgets';
  END IF;

  IF p_year_month IS NULL
    OR length(p_year_month) <> 7
    OR p_year_month !~ '^\d{4}-(0[1-9]|1[0-2])$' THEN
    RAISE EXCEPTION 'INVALID_YEAR_MONTH: year_month must match YYYY-MM';
  END IF;

  IF p_budget_paisa IS NULL OR p_budget_paisa < 0 THEN
    RAISE EXCEPTION 'INVALID_AMOUNT: p_budget_paisa must be >= 0';
  END IF;

  SELECT *
  INTO v_account
  FROM public.accounts AS a
  WHERE a.id = p_account_id;

  IF v_account.id IS NULL OR v_account.family_id IS DISTINCT FROM p_family_id THEN
    RAISE EXCEPTION 'ACCOUNT_NOT_IN_FAMILY: Account does not belong to this family';
  END IF;

  IF v_account.account_type <> 'EXPENSE' OR v_account.subtype <> 'CATEGORY' THEN
    RAISE EXCEPTION 'INVALID_ACCOUNT_TYPE: Monthly budgets can only be set for EXPENSE categories';
  END IF;

  IF p_budget_paisa = 0 THEN
    DELETE FROM public.monthly_budgets
    WHERE family_id = p_family_id
      AND year_month = p_year_month
      AND account_id = p_account_id;

    RETURN NULL;
  END IF;

  IF v_account.is_archived THEN
    RAISE EXCEPTION 'ACCOUNT_ARCHIVED: Cannot set budget on an archived expense category';
  END IF;

  INSERT INTO public.monthly_budgets (
    family_id,
    year_month,
    account_id,
    budget_paisa,
    updated_by_member_id,
    updated_at
  ) VALUES (
    p_family_id,
    p_year_month,
    p_account_id,
    p_budget_paisa,
    v_caller.id,
    now()
  )
  ON CONFLICT (family_id, year_month, account_id) DO UPDATE
  SET
    budget_paisa = EXCLUDED.budget_paisa,
    updated_by_member_id = EXCLUDED.updated_by_member_id,
    updated_at = now()
  RETURNING id INTO v_budget_id;

  RETURN v_budget_id;
END;
$$;

REVOKE ALL ON FUNCTION public.upsert_monthly_budget(uuid, text, uuid, bigint) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.upsert_monthly_budget(uuid, text, uuid, bigint) TO authenticated;

CREATE OR REPLACE FUNCTION public.copy_previous_month_budgets(
  p_family_id uuid,
  p_target_year_month text
)
RETURNS int
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_caller             public.family_members;
  v_target_month_start date;
  v_prev_year_month    text;
  v_copied_count       int := 0;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;

  IF p_family_id IS NULL THEN
    RAISE EXCEPTION 'INVALID_INPUT: p_family_id is required';
  END IF;

  v_caller := public.current_active_member(p_family_id);
  IF v_caller.id IS NULL OR v_caller.role IS DISTINCT FROM 'HEAD'::public.member_role THEN
    RAISE EXCEPTION 'FORBIDDEN_HEAD_ONLY: Only active family head can copy monthly budgets';
  END IF;

  IF p_target_year_month IS NULL
    OR length(p_target_year_month) <> 7
    OR p_target_year_month !~ '^\d{4}-(0[1-9]|1[0-2])$' THEN
    RAISE EXCEPTION 'INVALID_YEAR_MONTH: target year_month must match YYYY-MM';
  END IF;

  v_target_month_start := to_date(p_target_year_month || '-01', 'YYYY-MM-DD');
  v_prev_year_month := to_char(v_target_month_start - interval '1 month', 'YYYY-MM');

  INSERT INTO public.monthly_budgets (
    family_id,
    year_month,
    account_id,
    budget_paisa,
    updated_by_member_id,
    updated_at
  )
  SELECT
    p_family_id,
    p_target_year_month,
    mb.account_id,
    mb.budget_paisa,
    v_caller.id,
    now()
  FROM public.monthly_budgets AS mb
  JOIN public.accounts AS a
    ON a.id = mb.account_id
  WHERE mb.family_id = p_family_id
    AND mb.year_month = v_prev_year_month
    AND a.family_id = p_family_id
    AND a.account_type = 'EXPENSE'
    AND a.subtype = 'CATEGORY'
    AND a.is_archived = false
  ON CONFLICT (family_id, year_month, account_id) DO NOTHING;

  GET DIAGNOSTICS v_copied_count = ROW_COUNT;
  RETURN v_copied_count;
END;
$$;

REVOKE ALL ON FUNCTION public.copy_previous_month_budgets(uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.copy_previous_month_budgets(uuid, text) TO authenticated;

CREATE OR REPLACE FUNCTION public.get_monthly_budgets(
  p_family_id uuid,
  p_year_month text
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_caller             public.family_members;
  v_month_start        date;
  v_month_end          date;
  v_total_budget_paisa bigint := 0;
  v_total_spent_paisa  bigint := 0;
  v_categories         jsonb;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;

  IF p_family_id IS NULL THEN
    RAISE EXCEPTION 'INVALID_INPUT: p_family_id is required';
  END IF;

  v_caller := public.current_active_member(p_family_id);
  IF v_caller.id IS NULL THEN
    RAISE EXCEPTION 'FORBIDDEN_NOT_MEMBER: User is not an active member of this family';
  END IF;

  IF p_year_month IS NULL
    OR length(p_year_month) <> 7
    OR p_year_month !~ '^\d{4}-(0[1-9]|1[0-2])$' THEN
    RAISE EXCEPTION 'INVALID_YEAR_MONTH: year_month must match YYYY-MM';
  END IF;

  v_month_start := to_date(p_year_month || '-01', 'YYYY-MM-DD');
  v_month_end   := (v_month_start + interval '1 month' - interval '1 day')::date;

  WITH month_spend AS (
    SELECT
      jl.account_id,
      COALESCE(SUM(jl.debit_paisa - jl.credit_paisa), 0)::bigint AS spent_paisa
    FROM public.journal_lines AS jl
    JOIN public.journal_entries AS je
      ON je.id = jl.journal_entry_id
    JOIN public.accounts AS a
      ON a.id = jl.account_id
    WHERE je.family_id = p_family_id
      AND je.status = 'POSTED'
      AND je.entry_date BETWEEN v_month_start AND v_month_end
      AND a.family_id = p_family_id
      AND a.account_type = 'EXPENSE'
    GROUP BY jl.account_id
  ),
  category_rows AS (
    SELECT
      a.id AS account_id,
      a.name,
      COALESCE(mb.budget_paisa, 0)::bigint AS budget_paisa,
      COALESCE(ms.spent_paisa, 0)::bigint AS spent_paisa
    FROM public.accounts AS a
    LEFT JOIN public.monthly_budgets AS mb
      ON mb.family_id = p_family_id
     AND mb.year_month = p_year_month
     AND mb.account_id = a.id
    LEFT JOIN month_spend AS ms
      ON ms.account_id = a.id
    WHERE a.family_id = p_family_id
      AND a.account_type = 'EXPENSE'
      AND (a.is_archived = false OR mb.id IS NOT NULL)
  )
  SELECT
    COALESCE(SUM(cr.budget_paisa), 0)::bigint,
    COALESCE(SUM(cr.spent_paisa), 0)::bigint,
    COALESCE(
      jsonb_agg(
        jsonb_build_object(
          'account_id', cr.account_id,
          'name', cr.name,
          'budget_paisa', cr.budget_paisa,
          'spent_paisa', cr.spent_paisa
        )
        ORDER BY cr.budget_paisa DESC, cr.spent_paisa DESC, cr.name ASC
      ),
      '[]'::jsonb
    )
  INTO
    v_total_budget_paisa,
    v_total_spent_paisa,
    v_categories
  FROM category_rows AS cr;

  RETURN jsonb_build_object(
    'year_month', p_year_month,
    'total_budget_paisa', v_total_budget_paisa,
    'total_spent_paisa', v_total_spent_paisa,
    'categories', v_categories
  );
END;
$$;

REVOKE ALL ON FUNCTION public.get_monthly_budgets(uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_monthly_budgets(uuid, text) TO authenticated;

-- ---------------------------------------------------------------------------
-- 7. Project & Task RPCs
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.create_project(
  p_family_id uuid,
  p_name text,
  p_description text DEFAULT '',
  p_budget_paisa bigint DEFAULT 0,
  p_target_date date DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_caller      public.family_members;
  v_name        text;
  v_description text;
  v_project_id  uuid;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;

  IF p_family_id IS NULL THEN
    RAISE EXCEPTION 'INVALID_INPUT: p_family_id is required';
  END IF;

  v_caller := public.current_active_member(p_family_id);
  IF v_caller.id IS NULL OR v_caller.role IS DISTINCT FROM 'HEAD'::public.member_role THEN
    RAISE EXCEPTION 'FORBIDDEN_HEAD_ONLY: Only active family head can create projects';
  END IF;

  v_name := btrim(p_name, E' \t\r\n');
  IF v_name IS NULL OR v_name = '' THEN
    RAISE EXCEPTION 'INVALID_INPUT: Project name must be non-blank';
  END IF;

  v_description := COALESCE(btrim(p_description, E' \t\r\n'), '');

  IF p_budget_paisa IS NULL OR p_budget_paisa < 0 THEN
    RAISE EXCEPTION 'INVALID_AMOUNT: p_budget_paisa must be >= 0';
  END IF;

  INSERT INTO public.projects (
    family_id,
    name,
    description,
    budget_paisa,
    target_date,
    status,
    created_by_member_id
  ) VALUES (
    p_family_id,
    v_name,
    v_description,
    p_budget_paisa,
    p_target_date,
    'ACTIVE',
    v_caller.id
  )
  RETURNING id INTO v_project_id;

  RETURN v_project_id;
END;
$$;

REVOKE ALL ON FUNCTION public.create_project(uuid, text, text, bigint, date) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.create_project(uuid, text, text, bigint, date) TO authenticated;

CREATE OR REPLACE FUNCTION public.update_project(
  p_project_id uuid,
  p_name text,
  p_description text,
  p_budget_paisa bigint,
  p_target_date date,
  p_status text
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_project     public.projects;
  v_caller      public.family_members;
  v_name        text;
  v_description text;
  v_status      text;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;

  IF p_project_id IS NULL THEN
    RAISE EXCEPTION 'INVALID_INPUT: p_project_id is required';
  END IF;

  SELECT *
  INTO v_project
  FROM public.projects AS p
  WHERE p.id = p_project_id
  FOR UPDATE;

  IF v_project.id IS NULL THEN
    RAISE EXCEPTION 'PROJECT_NOT_FOUND: Project not found';
  END IF;

  v_caller := public.current_active_member(v_project.family_id);
  IF v_caller.id IS NULL OR v_caller.role IS DISTINCT FROM 'HEAD'::public.member_role THEN
    RAISE EXCEPTION 'FORBIDDEN_HEAD_ONLY: Only active family head can update projects';
  END IF;

  v_name := btrim(p_name, E' \t\r\n');
  IF v_name IS NULL OR v_name = '' THEN
    RAISE EXCEPTION 'INVALID_INPUT: Project name must be non-blank';
  END IF;

  v_description := COALESCE(btrim(p_description, E' \t\r\n'), '');

  IF p_budget_paisa IS NULL OR p_budget_paisa < 0 THEN
    RAISE EXCEPTION 'INVALID_AMOUNT: p_budget_paisa must be >= 0';
  END IF;

  v_status := upper(btrim(p_status, E' \t\r\n'));
  IF v_status IS NULL OR v_status NOT IN ('ACTIVE', 'COMPLETED') THEN
    RAISE EXCEPTION 'INVALID_STATUS: Project status must be ACTIVE or COMPLETED';
  END IF;

  UPDATE public.projects
  SET
    name = v_name,
    description = v_description,
    budget_paisa = p_budget_paisa,
    target_date = p_target_date,
    status = v_status
  WHERE id = p_project_id;
END;
$$;

REVOKE ALL ON FUNCTION public.update_project(uuid, text, text, bigint, date, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.update_project(uuid, text, text, bigint, date, text) TO authenticated;

CREATE OR REPLACE FUNCTION public.create_project_task(
  p_project_id uuid,
  p_name text,
  p_budget_paisa bigint DEFAULT 0
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_project         public.projects;
  v_caller          public.family_members;
  v_name            text;
  v_next_sort_order int;
  v_task_id         uuid;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;

  IF p_project_id IS NULL THEN
    RAISE EXCEPTION 'INVALID_INPUT: p_project_id is required';
  END IF;

  SELECT *
  INTO v_project
  FROM public.projects AS p
  WHERE p.id = p_project_id
  FOR UPDATE;

  IF v_project.id IS NULL THEN
    RAISE EXCEPTION 'PROJECT_NOT_FOUND: Project not found';
  END IF;

  v_caller := public.current_active_member(v_project.family_id);
  IF v_caller.id IS NULL OR v_caller.role IS DISTINCT FROM 'HEAD'::public.member_role THEN
    RAISE EXCEPTION 'FORBIDDEN_HEAD_ONLY: Only active family head can create project tasks';
  END IF;

  v_name := btrim(p_name, E' \t\r\n');
  IF v_name IS NULL OR v_name = '' THEN
    RAISE EXCEPTION 'INVALID_INPUT: Task name must be non-blank';
  END IF;

  IF p_budget_paisa IS NULL OR p_budget_paisa < 0 THEN
    RAISE EXCEPTION 'INVALID_AMOUNT: p_budget_paisa must be >= 0';
  END IF;

  SELECT COALESCE(MAX(pt.sort_order), 0) + 1
  INTO v_next_sort_order
  FROM public.project_tasks AS pt
  WHERE pt.project_id = p_project_id;

  INSERT INTO public.project_tasks (
    project_id,
    family_id,
    name,
    budget_paisa,
    sort_order
  ) VALUES (
    p_project_id,
    v_project.family_id,
    v_name,
    p_budget_paisa,
    v_next_sort_order
  )
  RETURNING id INTO v_task_id;

  RETURN v_task_id;
END;
$$;

REVOKE ALL ON FUNCTION public.create_project_task(uuid, text, bigint) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.create_project_task(uuid, text, bigint) TO authenticated;

CREATE OR REPLACE FUNCTION public.update_project_task(
  p_task_id uuid,
  p_name text,
  p_budget_paisa bigint,
  p_is_completed boolean
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_task   public.project_tasks;
  v_caller public.family_members;
  v_name   text;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;

  IF p_task_id IS NULL THEN
    RAISE EXCEPTION 'INVALID_INPUT: p_task_id is required';
  END IF;

  SELECT *
  INTO v_task
  FROM public.project_tasks AS pt
  WHERE pt.id = p_task_id
  FOR UPDATE;

  IF v_task.id IS NULL THEN
    RAISE EXCEPTION 'TASK_NOT_FOUND: Project task not found';
  END IF;

  v_caller := public.current_active_member(v_task.family_id);
  IF v_caller.id IS NULL OR v_caller.role IS DISTINCT FROM 'HEAD'::public.member_role THEN
    RAISE EXCEPTION 'FORBIDDEN_HEAD_ONLY: Only active family head can update project tasks';
  END IF;

  v_name := btrim(p_name, E' \t\r\n');
  IF v_name IS NULL OR v_name = '' THEN
    RAISE EXCEPTION 'INVALID_INPUT: Task name must be non-blank';
  END IF;

  IF p_budget_paisa IS NULL OR p_budget_paisa < 0 THEN
    RAISE EXCEPTION 'INVALID_AMOUNT: p_budget_paisa must be >= 0';
  END IF;

  IF p_is_completed IS NULL THEN
    RAISE EXCEPTION 'INVALID_INPUT: p_is_completed must not be null';
  END IF;

  UPDATE public.project_tasks
  SET
    name = v_name,
    budget_paisa = p_budget_paisa,
    is_completed = p_is_completed
  WHERE id = p_task_id;
END;
$$;

REVOKE ALL ON FUNCTION public.update_project_task(uuid, text, bigint, boolean) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.update_project_task(uuid, text, bigint, boolean) TO authenticated;

CREATE OR REPLACE FUNCTION public.get_projects_overview(
  p_family_id uuid
)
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

  IF p_family_id IS NULL THEN
    RAISE EXCEPTION 'INVALID_INPUT: p_family_id is required';
  END IF;

  v_caller := public.current_active_member(p_family_id);
  IF v_caller.id IS NULL THEN
    RAISE EXCEPTION 'FORBIDDEN_NOT_MEMBER: User is not an active member of this family';
  END IF;

  -- Aggregate project spend and task spend independently from posted EXPENSE lines
  -- so joining tasks never multiplies project-level totals.
  WITH project_spend AS (
    SELECT
      je.project_id,
      COALESCE(SUM(jl.debit_paisa - jl.credit_paisa), 0)::bigint AS spent_paisa
    FROM public.journal_entries AS je
    JOIN public.journal_lines AS jl
      ON jl.journal_entry_id = je.id
    JOIN public.accounts AS a
      ON a.id = jl.account_id
    WHERE je.family_id = p_family_id
      AND je.status = 'POSTED'
      AND je.project_id IS NOT NULL
      AND a.family_id = p_family_id
      AND a.account_type = 'EXPENSE'
    GROUP BY je.project_id
  ),
  task_spend AS (
    SELECT
      je.project_task_id,
      COALESCE(SUM(jl.debit_paisa - jl.credit_paisa), 0)::bigint AS spent_paisa
    FROM public.journal_entries AS je
    JOIN public.journal_lines AS jl
      ON jl.journal_entry_id = je.id
    JOIN public.accounts AS a
      ON a.id = jl.account_id
    WHERE je.family_id = p_family_id
      AND je.status = 'POSTED'
      AND je.project_task_id IS NOT NULL
      AND a.family_id = p_family_id
      AND a.account_type = 'EXPENSE'
    GROUP BY je.project_task_id
  ),
  tasks_by_project AS (
    SELECT
      pt.project_id,
      jsonb_agg(
        jsonb_build_object(
          'id', pt.id,
          'name', pt.name,
          'budget_paisa', pt.budget_paisa,
          'spent_paisa', COALESCE(ts.spent_paisa, 0)::bigint,
          'is_completed', pt.is_completed,
          'sort_order', pt.sort_order
        )
        ORDER BY pt.sort_order ASC, pt.created_at ASC, pt.id ASC
      ) AS tasks
    FROM public.project_tasks AS pt
    LEFT JOIN task_spend AS ts
      ON ts.project_task_id = pt.id
    WHERE pt.family_id = p_family_id
    GROUP BY pt.project_id
  )
  SELECT COALESCE(
    jsonb_agg(
      jsonb_build_object(
        'id', p.id,
        'name', p.name,
        'description', p.description,
        'budget_paisa', p.budget_paisa,
        'spent_paisa', COALESCE(ps.spent_paisa, 0)::bigint,
        'target_date', to_char(p.target_date, 'YYYY-MM-DD'),
        'status', p.status,
        'created_at', p.created_at,
        'tasks', COALESCE(tbp.tasks, '[]'::jsonb)
      )
      ORDER BY (p.status = 'ACTIVE') DESC, p.created_at DESC, p.id DESC
    ),
    '[]'::jsonb
  )
  INTO v_result
  FROM public.projects AS p
  LEFT JOIN project_spend AS ps
    ON ps.project_id = p.id
  LEFT JOIN tasks_by_project AS tbp
    ON tbp.project_id = p.id
  WHERE p.family_id = p_family_id;

  RETURN v_result;
END;
$$;

REVOKE ALL ON FUNCTION public.get_projects_overview(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_projects_overview(uuid) TO authenticated;

-- ---------------------------------------------------------------------------
-- 8. Shopping List RPCs (Accessible to All Active Family Members)
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.create_shopping_list(
  p_family_id uuid,
  p_title text,
  p_shopping_date date DEFAULT CURRENT_DATE,
  p_project_id uuid DEFAULT NULL,
  p_project_task_id uuid DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_caller        public.family_members;
  v_title         text;
  v_shopping_date date;
  v_list_id       uuid;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;

  IF p_family_id IS NULL THEN
    RAISE EXCEPTION 'INVALID_INPUT: p_family_id is required';
  END IF;

  v_caller := public.current_active_member(p_family_id);
  IF v_caller.id IS NULL THEN
    RAISE EXCEPTION 'FORBIDDEN_NOT_MEMBER: User is not an active member of this family';
  END IF;

  v_title := btrim(p_title, E' \t\r\n');
  IF v_title IS NULL OR v_title = '' THEN
    RAISE EXCEPTION 'INVALID_INPUT: Shopping list title must be non-blank';
  END IF;

  v_shopping_date := COALESCE(p_shopping_date, CURRENT_DATE);

  PERFORM public._assert_project_task_in_family(p_family_id, p_project_id, p_project_task_id);

  INSERT INTO public.shopping_lists (
    family_id,
    title,
    shopping_date,
    status,
    project_id,
    project_task_id,
    created_by_member_id
  ) VALUES (
    p_family_id,
    v_title,
    v_shopping_date,
    'OPEN',
    p_project_id,
    p_project_task_id,
    v_caller.id
  )
  RETURNING id INTO v_list_id;

  RETURN v_list_id;
END;
$$;

REVOKE ALL ON FUNCTION public.create_shopping_list(uuid, text, date, uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.create_shopping_list(uuid, text, date, uuid, uuid) TO authenticated;

CREATE OR REPLACE FUNCTION public.upsert_shopping_item(
  p_shopping_list_id uuid,
  p_item_id uuid DEFAULT NULL,
  p_item_name text DEFAULT '',
  p_quantity_label text DEFAULT '',
  p_expense_account_id uuid DEFAULT NULL,
  p_estimated_paisa bigint DEFAULT 0,
  p_actual_paisa bigint DEFAULT 0,
  p_is_bought boolean DEFAULT false
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_list            public.shopping_lists;
  v_caller          public.family_members;
  v_expense_acc     public.accounts;
  v_item_name       text;
  v_quantity_label  text;
  v_next_sort_order int;
  v_item_id         uuid;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;

  IF p_shopping_list_id IS NULL THEN
    RAISE EXCEPTION 'INVALID_INPUT: p_shopping_list_id is required';
  END IF;

  SELECT *
  INTO v_list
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
    RAISE EXCEPTION 'SHOPPING_LIST_ALREADY_POSTED: Cannot modify items on a posted shopping list';
  END IF;

  v_item_name := btrim(p_item_name, E' \t\r\n');
  IF v_item_name IS NULL OR v_item_name = '' THEN
    RAISE EXCEPTION 'INVALID_INPUT: Item name must be non-blank';
  END IF;

  v_quantity_label := COALESCE(btrim(p_quantity_label, E' \t\r\n'), '');

  IF p_expense_account_id IS NULL THEN
    RAISE EXCEPTION 'INVALID_INPUT: p_expense_account_id is required';
  END IF;

  SELECT *
  INTO v_expense_acc
  FROM public.accounts AS a
  WHERE a.id = p_expense_account_id;

  IF v_expense_acc.id IS NULL OR v_expense_acc.family_id IS DISTINCT FROM v_list.family_id THEN
    RAISE EXCEPTION 'ACCOUNT_NOT_IN_FAMILY: Expense account does not belong to this family';
  END IF;

  IF v_expense_acc.account_type <> 'EXPENSE' OR v_expense_acc.subtype <> 'CATEGORY' THEN
    RAISE EXCEPTION 'INVALID_ACCOUNT_TYPE: Shopping item account must be an EXPENSE category';
  END IF;

  IF v_expense_acc.is_archived THEN
    RAISE EXCEPTION 'ACCOUNT_ARCHIVED: Expense category is archived';
  END IF;

  IF p_estimated_paisa IS NULL OR p_estimated_paisa < 0 THEN
    RAISE EXCEPTION 'INVALID_AMOUNT: p_estimated_paisa must be >= 0';
  END IF;

  IF p_actual_paisa IS NULL OR p_actual_paisa < 0 THEN
    RAISE EXCEPTION 'INVALID_AMOUNT: p_actual_paisa must be >= 0';
  END IF;

  IF p_is_bought IS NULL THEN
    RAISE EXCEPTION 'INVALID_INPUT: p_is_bought must not be null';
  END IF;

  IF p_item_id IS NULL THEN
    SELECT COALESCE(MAX(sli.sort_order), 0) + 1
    INTO v_next_sort_order
    FROM public.shopping_list_items AS sli
    WHERE sli.shopping_list_id = p_shopping_list_id;

    INSERT INTO public.shopping_list_items (
      shopping_list_id,
      family_id,
      item_name,
      quantity_label,
      expense_account_id,
      estimated_paisa,
      actual_paisa,
      is_bought,
      sort_order
    ) VALUES (
      p_shopping_list_id,
      v_list.family_id,
      v_item_name,
      v_quantity_label,
      p_expense_account_id,
      p_estimated_paisa,
      p_actual_paisa,
      p_is_bought,
      v_next_sort_order
    )
    RETURNING id INTO v_item_id;
  ELSE
    UPDATE public.shopping_list_items
    SET
      item_name = v_item_name,
      quantity_label = v_quantity_label,
      expense_account_id = p_expense_account_id,
      estimated_paisa = p_estimated_paisa,
      actual_paisa = p_actual_paisa,
      is_bought = p_is_bought
    WHERE id = p_item_id
      AND shopping_list_id = p_shopping_list_id
      AND family_id = v_list.family_id
    RETURNING id INTO v_item_id;

    IF v_item_id IS NULL THEN
      RAISE EXCEPTION 'SHOPPING_ITEM_NOT_FOUND: Shopping item not found in this shopping list';
    END IF;
  END IF;

  RETURN v_item_id;
END;
$$;

REVOKE ALL ON FUNCTION public.upsert_shopping_item(uuid, uuid, text, text, uuid, bigint, bigint, boolean) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.upsert_shopping_item(uuid, uuid, text, text, uuid, bigint, bigint, boolean) TO authenticated;

CREATE OR REPLACE FUNCTION public.delete_shopping_item(
  p_item_id uuid
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_list_id uuid;
  v_list    public.shopping_lists;
  v_caller  public.family_members;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;

  IF p_item_id IS NULL THEN
    RAISE EXCEPTION 'INVALID_INPUT: p_item_id is required';
  END IF;

  SELECT sli.shopping_list_id
  INTO v_list_id
  FROM public.shopping_list_items AS sli
  WHERE sli.id = p_item_id;

  IF v_list_id IS NULL THEN
    RAISE EXCEPTION 'SHOPPING_ITEM_NOT_FOUND: Shopping item not found';
  END IF;

  -- Lock parent shopping_lists row first to preserve lock ordering with upsert/post RPCs.
  SELECT *
  INTO v_list
  FROM public.shopping_lists AS sl
  WHERE sl.id = v_list_id
  FOR UPDATE;

  IF v_list.id IS NULL THEN
    RAISE EXCEPTION 'SHOPPING_LIST_NOT_FOUND: Shopping list not found';
  END IF;

  v_caller := public.current_active_member(v_list.family_id);
  IF v_caller.id IS NULL THEN
    RAISE EXCEPTION 'FORBIDDEN_NOT_MEMBER: User is not an active member of this family';
  END IF;

  IF v_list.status = 'POSTED' THEN
    RAISE EXCEPTION 'SHOPPING_LIST_ALREADY_POSTED: Cannot delete items from a posted shopping list';
  END IF;

  DELETE FROM public.shopping_list_items
  WHERE id = p_item_id
    AND shopping_list_id = v_list.id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'SHOPPING_ITEM_NOT_FOUND: Shopping item not found';
  END IF;
END;
$$;

REVOKE ALL ON FUNCTION public.delete_shopping_item(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.delete_shopping_item(uuid) TO authenticated;

CREATE OR REPLACE FUNCTION public.get_shopping_lists(
  p_family_id uuid
)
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

  IF p_family_id IS NULL THEN
    RAISE EXCEPTION 'INVALID_INPUT: p_family_id is required';
  END IF;

  v_caller := public.current_active_member(p_family_id);
  IF v_caller.id IS NULL THEN
    RAISE EXCEPTION 'FORBIDDEN_NOT_MEMBER: User is not an active member of this family';
  END IF;

  WITH list_items_agg AS (
    SELECT
      sli.shopping_list_id,
      COALESCE(SUM(sli.estimated_paisa), 0)::bigint AS total_estimated_paisa,
      COALESCE(SUM(CASE WHEN sli.is_bought THEN sli.actual_paisa ELSE 0 END), 0)::bigint AS total_actual_paisa,
      COUNT(*) FILTER (WHERE sli.is_bought = true)::int AS bought_count,
      COUNT(*)::int AS total_items,
      jsonb_agg(
        jsonb_build_object(
          'id', sli.id,
          'item_name', sli.item_name,
          'quantity_label', sli.quantity_label,
          'expense_account_id', sli.expense_account_id,
          'expense_account_name', a.name,
          'estimated_paisa', sli.estimated_paisa,
          'actual_paisa', sli.actual_paisa,
          'is_bought', sli.is_bought,
          'sort_order', sli.sort_order
        )
        ORDER BY sli.sort_order ASC, sli.created_at ASC, sli.id ASC
      ) AS items
    FROM public.shopping_list_items AS sli
    JOIN public.accounts AS a
      ON a.id = sli.expense_account_id
    WHERE sli.family_id = p_family_id
    GROUP BY sli.shopping_list_id
  )
  SELECT COALESCE(
    jsonb_agg(
      jsonb_build_object(
        'id', sl.id,
        'title', sl.title,
        'shopping_date', to_char(sl.shopping_date, 'YYYY-MM-DD'),
        'status', sl.status,
        'project_id', sl.project_id,
        'project_task_id', sl.project_task_id,
        'posted_journal_entry_id', sl.posted_journal_entry_id,
        'created_by_name', fm.display_name,
        'total_estimated_paisa', COALESCE(lia.total_estimated_paisa, 0)::bigint,
        'total_actual_paisa', COALESCE(lia.total_actual_paisa, 0)::bigint,
        'bought_count', COALESCE(lia.bought_count, 0)::int,
        'total_items', COALESCE(lia.total_items, 0)::int,
        'items', COALESCE(lia.items, '[]'::jsonb)
      )
      ORDER BY sl.status ASC, sl.shopping_date DESC, sl.created_at DESC, sl.id DESC
    ),
    '[]'::jsonb
  )
  INTO v_result
  FROM public.shopping_lists AS sl
  JOIN public.family_members AS fm
    ON fm.id = sl.created_by_member_id
  LEFT JOIN list_items_agg AS lia
    ON lia.shopping_list_id = sl.id
  WHERE sl.family_id = p_family_id;

  RETURN v_result;
END;
$$;

REVOKE ALL ON FUNCTION public.get_shopping_lists(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_shopping_lists(uuid) TO authenticated;

CREATE OR REPLACE FUNCTION public.post_shopping_list_to_ledger(
  p_shopping_list_id uuid,
  p_client_tx_id uuid,
  p_from_account_id uuid,
  p_entry_date date DEFAULT CURRENT_DATE,
  p_attributed_member_id uuid DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_list                 public.shopping_lists;
  v_caller               public.family_members;
  v_from_acc             public.accounts;
  v_from_is_liquid       boolean;
  v_attributed_member_id uuid;
  v_entry_date           date;
  v_total_actual_paisa   bigint := 0;
  v_entry_id             uuid;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;

  IF p_shopping_list_id IS NULL OR p_client_tx_id IS NULL THEN
    RAISE EXCEPTION 'INVALID_INPUT: p_shopping_list_id and p_client_tx_id are required';
  END IF;

  SELECT *
  INTO v_list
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
    IF v_list.posted_journal_entry_id IS NOT NULL AND EXISTS (
      SELECT 1
      FROM public.journal_entries AS je
      WHERE je.id = v_list.posted_journal_entry_id
        AND je.family_id = v_list.family_id
        AND je.client_tx_id = p_client_tx_id
    ) THEN
      RETURN v_list.posted_journal_entry_id;
    END IF;
    RAISE EXCEPTION 'SHOPPING_LIST_ALREADY_POSTED: Shopping list has already been posted to the ledger';
  END IF;

  IF EXISTS (
    SELECT 1
    FROM public.journal_entries AS je
    WHERE je.family_id = v_list.family_id
      AND je.client_tx_id = p_client_tx_id
  ) THEN
    RAISE EXCEPTION 'DUPLICATE_CLIENT_TX_ID: client_tx_id % already exists in this family', p_client_tx_id;
  END IF;

  v_entry_date := COALESCE(p_entry_date, CURRENT_DATE);
  PERFORM public._assert_entry_date_unlocked(v_list.family_id, v_entry_date);

  IF p_from_account_id IS NULL THEN
    RAISE EXCEPTION 'INVALID_INPUT: p_from_account_id is required';
  END IF;

  SELECT *
  INTO v_from_acc
  FROM public.accounts AS a
  WHERE a.id = p_from_account_id
  FOR SHARE;

  IF v_from_acc.id IS NULL OR v_from_acc.family_id IS DISTINCT FROM v_list.family_id THEN
    RAISE EXCEPTION 'ACCOUNT_NOT_IN_FAMILY: Source account does not belong to this family';
  END IF;

  IF v_from_acc.is_archived THEN
    RAISE EXCEPTION 'ACCOUNT_ARCHIVED: Source account is archived';
  END IF;

  v_from_is_liquid := (v_from_acc.account_type = 'ASSET' AND v_from_acc.subtype IN ('CASH', 'BANK', 'MFS'));
  IF NOT (v_from_is_liquid OR (v_from_acc.account_type = 'LIABILITY' AND v_from_acc.subtype = 'CREDIT_CARD')) THEN
    RAISE EXCEPTION 'INVALID_ACCOUNT_PAIRING: Expense funding account must be liquid ASSET or CREDIT_CARD';
  END IF;

  IF v_caller.role = 'MEMBER' THEN
    IF NOT v_from_is_liquid OR (v_from_acc.owner_member_id IS NOT NULL AND v_from_acc.owner_member_id <> v_caller.id) THEN
      RAISE EXCEPTION 'FORBIDDEN_ACCOUNT_OR_TX: Members can only record expenses from own or joint liquid accounts';
    END IF;
  END IF;

  IF v_caller.role = 'MEMBER' THEN
    IF p_attributed_member_id IS NOT NULL AND p_attributed_member_id <> v_caller.id THEN
      RAISE EXCEPTION 'FORBIDDEN_ATTRIBUTION: Members cannot attribute entries to another member';
    END IF;
    v_attributed_member_id := v_caller.id;
  ELSE
    v_attributed_member_id := COALESCE(p_attributed_member_id, v_caller.id);
    IF NOT EXISTS (
      SELECT 1
      FROM public.family_members AS fm
      WHERE fm.id = v_attributed_member_id
        AND fm.family_id = v_list.family_id
    ) THEN
      RAISE EXCEPTION 'INVALID_ATTRIBUTED_MEMBER: Attributed member does not belong to this family';
    END IF;
  END IF;

  SELECT COALESCE(SUM(sli.actual_paisa), 0)::bigint
  INTO v_total_actual_paisa
  FROM public.shopping_list_items AS sli
  WHERE sli.shopping_list_id = p_shopping_list_id
    AND sli.family_id = v_list.family_id
    AND sli.is_bought = true
    AND sli.actual_paisa > 0;

  IF v_total_actual_paisa <= 0 THEN
    RAISE EXCEPTION 'NO_BOUGHT_ITEMS_WITH_PRICE: At least one bought item with actual price > 0 is required';
  END IF;

  INSERT INTO public.journal_entries (
    family_id,
    client_tx_id,
    entry_date,
    tx_kind,
    transfer_subtype,
    description,
    created_by_member_id,
    attributed_member_id,
    project_id,
    project_task_id
  ) VALUES (
    v_list.family_id,
    p_client_tx_id,
    v_entry_date,
    'EXPENSE',
    NULL,
    'বাজারের লিস্ট: ' || v_list.title,
    v_caller.id,
    v_attributed_member_id,
    v_list.project_id,
    v_list.project_task_id
  )
  RETURNING id INTO v_entry_id;

  -- One Dr line per distinct EXPENSE category.
  INSERT INTO public.journal_lines (journal_entry_id, account_id, debit_paisa, credit_paisa)
  SELECT
    v_entry_id,
    sli.expense_account_id,
    SUM(sli.actual_paisa)::bigint,
    0::bigint
  FROM public.shopping_list_items AS sli
  WHERE sli.shopping_list_id = p_shopping_list_id
    AND sli.family_id = v_list.family_id
    AND sli.is_bought = true
    AND sli.actual_paisa > 0
  GROUP BY sli.expense_account_id;

  -- One Cr line on the funding account for the full bought total.
  INSERT INTO public.journal_lines (journal_entry_id, account_id, debit_paisa, credit_paisa)
  VALUES (v_entry_id, p_from_account_id, 0, v_total_actual_paisa);

  UPDATE public.shopping_lists
  SET
    status = 'POSTED',
    posted_journal_entry_id = v_entry_id,
    posted_by_member_id = v_caller.id,
    posted_at = now()
  WHERE id = p_shopping_list_id;

  RETURN v_entry_id;
END;
$$;

REVOKE ALL ON FUNCTION public.post_shopping_list_to_ledger(uuid, uuid, uuid, date, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.post_shopping_list_to_ledger(uuid, uuid, uuid, date, uuid) TO authenticated;


-- ============================================================================
-- FILE: 202612030006_expense_category_hierarchy.sql
-- ============================================================================
-- 13-group Bangladeshi expense category hierarchy, standard sub-category seeder,
-- category_group support in create_account/update_account, and legacy backfill.
-- Builds on 202612030001-202612030005 (PostgreSQL 15+ on Supabase).

-- ---------------------------------------------------------------------------
-- 1. Schema Extension: public.accounts.category_group & Partial Index
-- ---------------------------------------------------------------------------

ALTER TABLE public.accounts
  ADD COLUMN IF NOT EXISTS category_group text;

CREATE INDEX IF NOT EXISTS idx_accounts_family_group
  ON public.accounts (family_id, account_type, category_group)
  WHERE is_archived = false;

-- ---------------------------------------------------------------------------
-- 2. Internal Helper: public._seed_standard_expense_categories_internal
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public._seed_standard_expense_categories_internal(
  p_family_id uuid
)
RETURNS int
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_base_sort_order int := 0;
  v_inserted_count  int := 0;
  v_updated_count   int := 0;
BEGIN
  IF p_family_id IS NULL THEN
    RAISE EXCEPTION 'INVALID_INPUT: p_family_id is required';
  END IF;

  -- Serialize concurrent seeding per family and verify the family exists.
  PERFORM 1
  FROM public.families AS f
  WHERE f.id = p_family_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'FAMILY_NOT_FOUND: Family not found';
  END IF;

  SELECT GREATEST(COALESCE(MAX(a.sort_order), 0), 0)
  INTO v_base_sort_order
  FROM public.accounts AS a
  WHERE a.family_id = p_family_id
    AND a.account_type = 'EXPENSE';

  -- Seed all 13 expense groups and 91 sub-categories (savings & investments live
  -- under ASSET/SAVINGS or ASSET/FIXED_ASSET so transfers never double-count as
  -- expenses), and map legacy Migration 0002 expense names to matching groups.
  WITH standard_categories (sort_seq, category_group, name) AS (
    VALUES
      -- 1. আবাসন ও ঘরবাড়ি (9)
      (1,  'আবাসন ও ঘরবাড়ি', 'বাসা ভাড়া'),
      (2,  'আবাসন ও ঘরবাড়ি', 'সার্ভিস চার্জ ও রক্ষণাবেক্ষণ'),
      (3,  'আবাসন ও ঘরবাড়ি', 'হোল্ডিং ট্যাক্স ও খাজনা'),
      (4,  'আবাসন ও ঘরবাড়ি', 'বাসা মেরামত (প্লাম্বিং ও ইলেকট্রিক্যাল)'),
      (5,  'আবাসন ও ঘরবাড়ি', 'আসবাবপত্র ও ঘর সাজানো'),
      (6,  'আবাসন ও ঘরবাড়ি', 'গৃহস্থালি ইলেকট্রনিক্স ও যন্ত্রপাতি'),
      (7,  'আবাসন ও ঘরবাড়ি', 'বিছানার চাদর ও পর্দা'),
      (8,  'আবাসন ও ঘরবাড়ি', 'পরিষ্কার সামগ্রী ও ডিটারজেন্ট'),
      (9,  'আবাসন ও ঘরবাড়ি', 'গৃহকর্মী ও দারোয়ানের বেতন'),
      -- 2. ইউটিলিটি ও মাসিক বিল (7)
      (10, 'ইউটিলিটি ও মাসিক বিল', 'বিদ্যুৎ বিল'),
      (11, 'ইউটিলিটি ও মাসিক বিল', 'গ্যাস বিল (লাইন/সিলিন্ডার)'),
      (12, 'ইউটিলিটি ও মাসিক বিল', 'পানি ও পয়ঃনিষ্কাশন বিল'),
      (13, 'ইউটিলিটি ও মাসিক বিল', 'ইন্টারনেট / ওয়াই-ফাই বিল'),
      (14, 'ইউটিলিটি ও মাসিক বিল', 'মোবাইল রিচার্জ ও পোস্টপেইড বিল'),
      (15, 'ইউটিলিটি ও মাসিক বিল', 'ডিশ / ক্যাবল টিভি বিল'),
      (16, 'ইউটিলিটি ও মাসিক বিল', 'ময়লা অপসারণ বিল'),
      -- 3. খাবার ও বাজার খরচ (10)
      (17, 'খাবার ও বাজার খরচ', 'কাঁচাবাজার (সবজি, মাছ, মাংস)'),
      (18, 'খাবার ও বাজার খরচ', 'মুদি বাজার (চাল, ডাল, তেল, মসলা)'),
      (19, 'খাবার ও বাজার খরচ', 'ফলমূল ও বাদাম'),
      (20, 'খাবার ও বাজার খরচ', 'দুগ্ধজাত ও বেকারি (দুধ, পাউরুটি, ডিম)'),
      (21, 'খাবার ও বাজার খরচ', 'খাবার পানি / পানির জার'),
      (22, 'খাবার ও বাজার খরচ', 'নাশতা, চা, কফি ও বিস্কুট'),
      (23, 'খাবার ও বাজার খরচ', 'রেস্টুরেন্টে খাওয়া'),
      (24, 'খাবার ও বাজার খরচ', 'অনলাইন ফুড ডেলিভারি'),
      (25, 'খাবার ও বাজার খরচ', 'স্ট্রিট ফুড ও ফাস্ট ফুড'),
      (26, 'খাবার ও বাজার খরচ', 'অফিস/স্কুল টিফিন ও লাঞ্চ'),
      -- 4. যাতায়াত ও যানবাহন (8)
      (27, 'যাতায়াত ও যানবাহন', 'দৈনন্দিন যাতায়াত (বাস, রিকশা, সিএনজি)'),
      (28, 'যাতায়াত ও যানবাহন', 'রাইড শেয়ারিং (বাইক/কার)'),
      (29, 'যাতায়াত ও যানবাহন', 'জ্বালানি (পেট্রোল, অকটেন, ডিজেল, সিএনজি)'),
      (30, 'যাতায়াত ও যানবাহন', 'গাড়ি/বাইক সার্ভিসিং ও ওয়াশ'),
      (31, 'যাতায়াত ও যানবাহন', 'পার্কিং ফি ও টোল চার্জ'),
      (32, 'যাতায়াত ও যানবাহন', 'যানবাহন ইনস্যুরেন্স ও ট্যাক্স টোকেন'),
      (33, 'যাতায়াত ও যানবাহন', 'ড্রাইভারের বেতন'),
      (34, 'যাতায়াত ও যানবাহন', 'দূরপাল্লার ভ্রমণ (ট্রেন, বাস, লঞ্চ, বিমান)'),
      -- 5. স্বাস্থ্য ও চিকিৎসা (8)
      (35, 'স্বাস্থ্য ও চিকিৎসা', 'ডাক্তারের ভিজিট ও পরামর্শ ফি'),
      (36, 'স্বাস্থ্য ও চিকিৎসা', 'ওষুধ ও ফার্মেসি খরচ'),
      (37, 'স্বাস্থ্য ও চিকিৎসা', 'প্যাথলজি ও ডায়াগনস্টিক টেস্ট'),
      (38, 'স্বাস্থ্য ও চিকিৎসা', 'হাসপাতাল ও অপারেশন খরচ'),
      (39, 'স্বাস্থ্য ও চিকিৎসা', 'দাঁত ও চোখের চিকিৎসা (চশমা)'),
      (40, 'স্বাস্থ্য ও চিকিৎসা', 'ভিটামিন ও হেলথ সাপ্লিমেন্ট'),
      (41, 'স্বাস্থ্য ও চিকিৎসা', 'ফার্স্ট এইড ও মেডিকেল ডিভাইস'),
      (42, 'স্বাস্থ্য ও চিকিৎসা', 'স্বাস্থ্য বীমা প্রিমিয়াম'),
      -- 6. ব্যক্তিগত পরিচর্যা ও প্রসাধনী (5)
      (43, 'ব্যক্তিগত পরিচর্যা ও প্রসাধনী', 'টয়লেট্রিজ (সাবান, শ্যাম্পু, টুথপেস্ট)'),
      (44, 'ব্যক্তিগত পরিচর্যা ও প্রসাধনী', 'স্কিনকেয়ার ও কসমেটিকস'),
      (45, 'ব্যক্তিগত পরিচর্যা ও প্রসাধনী', 'সেলুন, পার্লার ও চুল কাটা'),
      (46, 'ব্যক্তিগত পরিচর্যা ও প্রসাধনী', 'পারফিউম ও বডি স্প্রে'),
      (47, 'ব্যক্তিগত পরিচর্যা ও প্রসাধনী', 'জিম ও ফিটনেস ক্লাব ফি'),
      -- 7. পোশাক ও ফ্যাশন (8)
      (48, 'পোশাক ও ফ্যাশন', 'দৈনন্দিন ও ক্যাজুয়াল পোশাক'),
      (49, 'পোশাক ও ফ্যাশন', 'অফিস ও ফরমাল পোশাক'),
      (50, 'পোশাক ও ফ্যাশন', 'উৎসব ও ঐতিহ্যবাহী পোশাক'),
      (51, 'পোশাক ও ফ্যাশন', 'বাচ্চাদের পোশাক'),
      (52, 'পোশাক ও ফ্যাশন', 'জুতা ও স্যান্ডেল'),
      (53, 'পোশাক ও ফ্যাশন', 'দর্জি ও কাপড় সেলাই'),
      (54, 'পোশাক ও ফ্যাশন', 'লন্ড্রি ও ড্রাই ক্লিনিং'),
      (55, 'পোশাক ও ফ্যাশন', 'ব্যাগ, ঘড়ি ও অনুষঙ্গ'),
      -- 8. শিক্ষা ও দক্ষতা উন্নয়ন (6)
      (56, 'শিক্ষা ও দক্ষতা উন্নয়ন', 'স্কুল/কলেজ/বিশ্ববিদ্যালয় বেতন'),
      (57, 'শিক্ষা ও দক্ষতা উন্নয়ন', 'প্রাইভেট টিউটর ও কোচিং ফি'),
      (58, 'শিক্ষা ও দক্ষতা উন্নয়ন', 'বই, খাতা ও স্টেশনারি'),
      (59, 'শিক্ষা ও দক্ষতা উন্নয়ন', 'অনলাইন কোর্স ও সার্টিফিকেশন'),
      (60, 'শিক্ষা ও দক্ষতা উন্নয়ন', 'পরীক্ষা ও আবেদন ফি'),
      (61, 'শিক্ষা ও দক্ষতা উন্নয়ন', 'সংবাদপত্র ও ম্যাগাজিন'),
      -- 9. পরিবার, সন্তান ও পোষা প্রাণী (6)
      (62, 'পরিবার, সন্তান ও পোষা প্রাণী', 'শিশুখাদ্য, গুঁড়া দুধ ও ডায়াপার'),
      (63, 'পরিবার, সন্তান ও পোষা প্রাণী', 'খেলনা ও গেমস'),
      (64, 'পরিবার, সন্তান ও পোষা প্রাণী', 'ডেকেয়ার বা শিশু পরিচর্যা'),
      (65, 'পরিবার, সন্তান ও পোষা প্রাণী', 'হাতখরচ (পকেট মানি)'),
      (66, 'পরিবার, সন্তান ও পোষা প্রাণী', 'বাবা-মা ও আত্মীয়দের আর্থিক সহায়তা'),
      (67, 'পরিবার, সন্তান ও পোষা প্রাণী', 'পোষা প্রাণীর খাবার ও চিকিৎসা'),
      -- 10. আর্থিক, ব্যাংকিং ও আইনি খরচ (6)
      (68, 'আর্থিক, ব্যাংকিং ও আইনি খরচ', 'ব্যাংক অ্যাকাউন্ট ও কার্ড চার্জ'),
      (69, 'আর্থিক, ব্যাংকিং ও আইনি খরচ', 'মোবাইল ব্যাংকিং ক্যাশ-আউট চার্জ'),
      (70, 'আর্থিক, ব্যাংকিং ও আইনি খরচ', 'ঋণের সুদ ও ব্যাংক চার্জ'),
      (71, 'আর্থিক, ব্যাংকিং ও আইনি খরচ', 'আয়কর ও ভ্যাট'),
      (72, 'আর্থিক, ব্যাংকিং ও আইনি খরচ', 'জীবন বীমা প্রিমিয়াম'),
      (73, 'আর্থিক, ব্যাংকিং ও আইনি খরচ', 'আইনি, নোটারি ও কাগজপত্র ফি'),
      -- 11. বিনোদন ও সাবস্ক্রিপশন (6)
      (74, 'বিনোদন ও সাবস্ক্রিপশন', 'ওটিটি ও স্ট্রিমিং সাবস্ক্রিপশন'),
      (75, 'বিনোদন ও সাবস্ক্রিপশন', 'সফটওয়্যার ও ক্লাউড স্টোরেজ বিল'),
      (76, 'বিনোদন ও সাবস্ক্রিপশন', 'সিনেমা, থিয়েটার ও কনসার্ট'),
      (77, 'বিনোদন ও সাবস্ক্রিপশন', 'খেলাধুলা, টার্ফ ও ক্লাব ফি'),
      (78, 'বিনোদন ও সাবস্ক্রিপশন', 'ভ্রমণ, রিসোর্ট ও হোটেল ভাড়া'),
      (79, 'বিনোদন ও সাবস্ক্রিপশন', 'শখ ও বাগান করার খরচ'),
      -- 12. সামাজিকতা, উপহার ও দান (6)
      (80, 'সামাজিকতা, উপহার ও দান', 'বিয়ে, জন্মদিন ও উপহার'),
      (81, 'সামাজিকতা, উপহার ও দান', 'উৎসবের খরচ (ঈদ, পূজা, নববর্ষ)'),
      (82, 'সামাজিকতা, উপহার ও দান', 'মেহমানদারি ও দাওয়াত খরচ'),
      (83, 'সামাজিকতা, উপহার ও দান', 'যাকাত, ফিতরা ও সদকা'),
      (84, 'সামাজিকতা, উপহার ও দান', 'দান-খয়রাত ও অনুদান'),
      (85, 'সামাজিকতা, উপহার ও দান', 'ধর্মীয় প্রতিষ্ঠানে অনুদান'),
      -- 13. গ্যাজেট ও বিবিধ খরচ (6)
      (86, 'গ্যাজেট ও বিবিধ খরচ', 'মোবাইল, ল্যাপটপ ও অনুষঙ্গ'),
      (87, 'গ্যাজেট ও বিবিধ খরচ', 'ইলেকট্রনিক্স ও গ্যাজেট মেরামত'),
      (88, 'গ্যাজেট ও বিবিধ খরচ', 'কুরিয়ার ও ডাক খরচ'),
      (89, 'গ্যাজেট ও বিবিধ খরচ', 'ফটোকপি, প্রিন্টিং ও স্ক্যানিং'),
      (90, 'গ্যাজেট ও বিবিধ খরচ', 'জরিমানা ও পেনাল্টি'),
      (91, 'গ্যাজেট ও বিবিধ খরচ', 'খুচরা ও বিবিধ খরচ')
  ),
  legacy_mappings (legacy_name, category_group) AS (
    VALUES
      ('বাজার ও খাবার (Groceries & Food)', 'খাবার ও বাজার খরচ'),
      ('বাসা ভাড়া ও ইউটিলিটি (Rent & Utilities)', 'আবাসন ও ঘরবাড়ি'),
      ('শিক্ষা (Education)', 'শিক্ষা ও দক্ষতা উন্নয়ন'),
      ('চিকিৎসা ও ওষুধ (Medical & Health)', 'স্বাস্থ্য ও চিকিৎসা'),
      ('যাতায়াত ও জ্বালানি (Transport & Fuel)', 'যাতায়াত ও যানবাহন'),
      ('পোশাক ও শপিং (Clothing & Shopping)', 'পোশাক ও ফ্যাশন'),
      ('পরিবার ও আপ্যায়ন (Family & Guests)', 'সামাজিকতা, উপহার ও দান'),
      ('মেরামত ও রক্ষণাবেক্ষণ (Maintenance)', 'আবাসন ও ঘরবাড়ি'),
      ('ঋণের সুদ ও ব্যাংক চার্জ (Interest & Bank Charges)', 'আর্থিক, ব্যাংকিং ও আইনি খরচ'),
      ('দান ও যাকাত (Charity & Zakat)', 'সামাজিকতা, উপহার ও দান'),
      ('অন্যান্য (Other)', 'গ্যাজেট ও বিবিধ খরচ')
  ),
  group_lookup AS (
    SELECT normalize(sc.name, NFC) AS name_nfc, sc.category_group
    FROM standard_categories AS sc
    UNION
    SELECT normalize(lm.legacy_name, NFC) AS name_nfc, lm.category_group
    FROM legacy_mappings AS lm
  ),
  updated_existing AS (
    UPDATE public.accounts AS a
    SET category_group = gl.category_group
    FROM group_lookup AS gl
    WHERE a.family_id = p_family_id
      AND a.account_type = 'EXPENSE'
      AND a.category_group IS NULL
      AND normalize(a.name, NFC) = gl.name_nfc
    RETURNING a.id
  ),
  inserted_new AS (
    INSERT INTO public.accounts (
      family_id,
      name,
      account_type,
      subtype,
      owner_member_id,
      is_system,
      sort_order,
      category_group
    )
    SELECT
      p_family_id,
      sc.name,
      'EXPENSE'::public.account_type,
      'CATEGORY'::public.account_subtype,
      NULL,
      false,
      v_base_sort_order + row_number() OVER (ORDER BY sc.sort_seq),
      sc.category_group
    FROM standard_categories AS sc
    WHERE NOT EXISTS (
      SELECT 1
      FROM public.accounts AS existing
      WHERE existing.family_id = p_family_id
        AND existing.account_type = 'EXPENSE'
        AND normalize(existing.name, NFC) = normalize(sc.name, NFC)
    )
    ORDER BY sc.sort_seq
    RETURNING id
  )
  SELECT
    (SELECT count(*)::int FROM inserted_new),
    (SELECT count(*)::int FROM updated_existing)
  INTO v_inserted_count, v_updated_count;

  RETURN v_inserted_count;
END;
$$;

REVOKE ALL ON FUNCTION public._seed_standard_expense_categories_internal(uuid) FROM PUBLIC, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 3. Update public.create_family to Seed 13-Group Expense Categories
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
  -- and 6 default INCOME categories.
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
    (v_family_id, 'উপহার ও অন্যান্য (Gifts & Other)', 'INCOME', 'CATEGORY', NULL, false, 6);

  PERFORM public._seed_standard_expense_categories_internal(v_family_id);

  RETURN v_family_id;
END;
$$;

REVOKE ALL ON FUNCTION public.create_family(text, text, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.create_family(text, text, text, text) TO authenticated;

-- ---------------------------------------------------------------------------
-- 4. Public HEAD-only RPC: public.seed_standard_expense_categories
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.seed_standard_expense_categories(
  p_family_id uuid
)
RETURNS int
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
    RAISE EXCEPTION 'FORBIDDEN_HEAD_ONLY: Only active family head can seed standard expense categories';
  END IF;

  RETURN public._seed_standard_expense_categories_internal(p_family_id);
END;
$$;

REVOKE ALL ON FUNCTION public.seed_standard_expense_categories(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.seed_standard_expense_categories(uuid) TO authenticated;

-- ---------------------------------------------------------------------------
-- 5. Update create_account & update_account with Optional p_category_group
-- ---------------------------------------------------------------------------

-- Drop the previous 8-arg signature first so PostgREST sees zero overload ambiguity.
DROP FUNCTION IF EXISTS public.create_account(
  uuid, text, public.account_type, public.account_subtype, uuid, bigint, date, uuid
);

CREATE OR REPLACE FUNCTION public.create_account(
  p_family_id uuid,
  p_name text,
  p_account_type public.account_type,
  p_subtype public.account_subtype,
  p_owner_member_id uuid DEFAULT NULL,
  p_opening_balance_paisa bigint DEFAULT 0,
  p_opening_date date DEFAULT CURRENT_DATE,
  p_client_tx_id uuid DEFAULT NULL,
  p_category_group text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_caller            public.family_members;
  v_name              text;
  v_category_group    text;
  v_opening_date      date;
  v_account_id        uuid;
  v_opening_equity_id uuid;
  v_entry_id          uuid;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;

  IF p_family_id IS NULL THEN
    RAISE EXCEPTION 'INVALID_INPUT: p_family_id is required';
  END IF;

  v_caller := public.current_active_member(p_family_id);
  IF v_caller.id IS NULL OR v_caller.role IS DISTINCT FROM 'HEAD'::public.member_role THEN
    RAISE EXCEPTION 'FORBIDDEN_HEAD_ONLY: Only active family head can create accounts';
  END IF;

  IF p_account_type IS NULL OR p_subtype IS NULL THEN
    RAISE EXCEPTION 'INVALID_ACCOUNT_TYPE: Account type and subtype are required';
  END IF;

  IF p_account_type = 'EQUITY' OR p_subtype = 'SYSTEM_EQUITY' THEN
    RAISE EXCEPTION 'INVALID_ACCOUNT_TYPE: System equity accounts cannot be created by clients';
  END IF;

  IF NOT (
    (p_account_type = 'ASSET' AND p_subtype IN ('CASH', 'BANK', 'MFS', 'SAVINGS', 'FIXED_ASSET'))
    OR (p_account_type = 'LIABILITY' AND p_subtype IN ('LOAN', 'CREDIT_CARD'))
    OR (p_account_type IN ('INCOME', 'EXPENSE') AND p_subtype = 'CATEGORY')
  ) THEN
    RAISE EXCEPTION 'INVALID_ACCOUNT_TYPE: Invalid account_type (%) and subtype (%) combination',
      p_account_type, p_subtype;
  END IF;

  v_name := btrim(p_name, E' \t\r\n');
  IF v_name IS NULL OR v_name = '' THEN
    RAISE EXCEPTION 'INVALID_INPUT: Account name must be non-blank';
  END IF;

  v_category_group := NULLIF(btrim(p_category_group, E' \t\r\n'), '');

  IF p_opening_balance_paisa IS NULL OR p_opening_balance_paisa < 0 THEN
    RAISE EXCEPTION 'INVALID_AMOUNT: Opening balance must be >= 0';
  END IF;

  IF p_owner_member_id IS NOT NULL THEN
    IF NOT EXISTS (
      SELECT 1
      FROM public.family_members AS fm
      WHERE fm.id = p_owner_member_id
        AND fm.family_id = p_family_id
    ) THEN
      RAISE EXCEPTION 'INVALID_OWNER_MEMBER: Owner member does not belong to this family';
    END IF;
  END IF;

  IF p_opening_balance_paisa > 0 THEN
    IF p_account_type NOT IN ('ASSET', 'LIABILITY') THEN
      RAISE EXCEPTION 'OPENING_BALANCE_NOT_ALLOWED: Opening balance is only allowed for ASSET or LIABILITY accounts';
    END IF;

    v_opening_date := COALESCE(p_opening_date, CURRENT_DATE);
    PERFORM public._assert_entry_date_unlocked(p_family_id, v_opening_date);

    SELECT a.id
    INTO v_opening_equity_id
    FROM public.accounts AS a
    WHERE a.family_id = p_family_id
      AND a.account_type = 'EQUITY'
      AND a.subtype = 'SYSTEM_EQUITY'
      AND a.name = 'Opening Balance Equity'
      AND a.is_system = true
    LIMIT 1;

    IF v_opening_equity_id IS NULL THEN
      RAISE EXCEPTION 'SYSTEM_ACCOUNT_NOT_FOUND: Opening Balance Equity account not found for family';
    END IF;
  END IF;

  INSERT INTO public.accounts (
    family_id,
    name,
    account_type,
    subtype,
    owner_member_id,
    is_system,
    category_group
  ) VALUES (
    p_family_id,
    v_name,
    p_account_type,
    p_subtype,
    p_owner_member_id,
    false,
    v_category_group
  )
  RETURNING id INTO v_account_id;

  IF p_opening_balance_paisa > 0 THEN
    INSERT INTO public.journal_entries (
      family_id,
      client_tx_id,
      entry_date,
      tx_kind,
      description,
      created_by_member_id,
      attributed_member_id
    ) VALUES (
      p_family_id,
      COALESCE(p_client_tx_id, gen_random_uuid()),
      v_opening_date,
      'OPENING_BALANCE',
      'Opening balance: ' || v_name,
      v_caller.id,
      COALESCE(p_owner_member_id, v_caller.id)
    )
    RETURNING id INTO v_entry_id;

    IF p_account_type = 'ASSET' THEN
      INSERT INTO public.journal_lines (journal_entry_id, account_id, debit_paisa, credit_paisa)
      VALUES
        (v_entry_id, v_account_id, p_opening_balance_paisa, 0),
        (v_entry_id, v_opening_equity_id, 0, p_opening_balance_paisa);
    ELSE
      INSERT INTO public.journal_lines (journal_entry_id, account_id, debit_paisa, credit_paisa)
      VALUES
        (v_entry_id, v_opening_equity_id, p_opening_balance_paisa, 0),
        (v_entry_id, v_account_id, 0, p_opening_balance_paisa);
    END IF;
  END IF;

  RETURN v_account_id;
END;
$$;

REVOKE ALL ON FUNCTION public.create_account(
  uuid, text, public.account_type, public.account_subtype, uuid, bigint, date, uuid, text
) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.create_account(
  uuid, text, public.account_type, public.account_subtype, uuid, bigint, date, uuid, text
) TO authenticated;

-- Drop the previous 3-arg signature first so PostgREST sees zero overload ambiguity.
DROP FUNCTION IF EXISTS public.update_account(uuid, text, boolean);

CREATE OR REPLACE FUNCTION public.update_account(
  p_account_id uuid,
  p_name text,
  p_is_archived boolean,
  p_category_group text DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_account public.accounts;
  v_caller  public.family_members;
  v_name    text;
  v_balance numeric;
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
    END
  WHERE id = p_account_id;
END;
$$;

REVOKE ALL ON FUNCTION public.update_account(uuid, text, boolean, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.update_account(uuid, text, boolean, text) TO authenticated;

-- ---------------------------------------------------------------------------
-- 6. Backfill Existing Families Safely
-- ---------------------------------------------------------------------------

DO $$
DECLARE
  r record;
BEGIN
  FOR r IN SELECT id FROM public.families LOOP
    PERFORM public._seed_standard_expense_categories_internal(r.id);
  END LOOP;
END;
$$;


-- ============================================================================
-- FILE: 202612030007_income_category_hierarchy.sql
-- ============================================================================
-- 7-group Bangladeshi income category hierarchy, standard sub-category seeder,
-- create_family integration, and legacy Migration 0002 backfill.
-- Builds on 202612030001-202612030006 (PostgreSQL 15+ on Supabase).

-- ---------------------------------------------------------------------------
-- 1. Internal Helper: public._seed_standard_income_categories_internal
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public._seed_standard_income_categories_internal(
  p_family_id uuid
)
RETURNS int
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_base_sort_order int := 0;
  v_inserted_count  int := 0;
  v_updated_count   int := 0;
BEGIN
  IF p_family_id IS NULL THEN
    RAISE EXCEPTION 'INVALID_INPUT: p_family_id is required';
  END IF;

  -- Serialize concurrent seeding per family and verify the family exists.
  PERFORM 1
  FROM public.families AS f
  WHERE f.id = p_family_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'FAMILY_NOT_FOUND: Family not found';
  END IF;

  SELECT GREATEST(COALESCE(MAX(a.sort_order), 0), 0)
  INTO v_base_sort_order
  FROM public.accounts AS a
  WHERE a.family_id = p_family_id
    AND a.account_type = 'INCOME';

  -- Seed all 7 income groups and 51 sub-categories, and map legacy
  -- Migration 0002 income names to matching groups.
  WITH standard_categories (sort_seq, category_group, name) AS (
    VALUES
      -- 1. চাকরি ও বেতনভিত্তিক আয় (10)
      (1,  'চাকরি ও বেতনভিত্তিক আয়', 'মূল মাসিক বেতন / মজুরি'),
      (2,  'চাকরি ও বেতনভিত্তিক আয়', 'বাড়ি ভাড়া, চিকিৎসা ও যাতায়াত ভাতা'),
      (3,  'চাকরি ও বেতনভিত্তিক আয়', 'ওভারটাইম ও অতিরিক্ত শিফট ভাতা'),
      (4,  'চাকরি ও বেতনভিত্তিক আয়', 'উৎসব বোনাস (ঈদ, পূজা, নববর্ষ)'),
      (5,  'চাকরি ও বেতনভিত্তিক আয়', 'পারফরম্যান্স বোনাস ও বকেয়া বেতন'),
      (6,  'চাকরি ও বেতনভিত্তিক আয়', 'বিক্রয় কমিশন ও টার্গেট ইনসেনটিভ'),
      (7,  'চাকরি ও বেতনভিত্তিক আয়', 'ভ্রমণ ভাতা ও দৈনিক ভাতা (TA/DA)'),
      (8,  'চাকরি ও বেতনভিত্তিক আয়', 'সম্মানী ও প্রশিক্ষণ/সভা ভাতা'),
      (9,  'চাকরি ও বেতনভিত্তিক আয়', 'গ্র্যাচুইটি ও প্রভিডেন্ট ফান্ড প্রাপ্তি'),
      (10, 'চাকরি ও বেতনভিত্তিক আয়', 'পেনশন ও অবসরকালীন ভাতা'),
      -- 2. ব্যবসা ও স্ব-কর্মসংস্থান আয় (7)
      (11, 'ব্যবসা ও স্ব-কর্মসংস্থান আয়', 'খুচরা বা পাইকারি ব্যবসার মুনাফা'),
      (12, 'ব্যবসা ও স্ব-কর্মসংস্থান আয়', 'সেবামূলক ব্যবসার আয়'),
      (13, 'ব্যবসা ও স্ব-কর্মসংস্থান আয়', 'ই-কমার্স ও অনলাইন বিক্রয় আয়'),
      (14, 'ব্যবসা ও স্ব-কর্মসংস্থান আয়', 'ডিলারশিপ বা ডিস্ট্রিবিউশন আয়'),
      (15, 'ব্যবসা ও স্ব-কর্মসংস্থান আয়', 'অংশীদারি ব্যবসার লভ্যাংশ'),
      (16, 'ব্যবসা ও স্ব-কর্মসংস্থান আয়', 'ঠিকাদারি বা সরবরাহ বিল থেকে আয়'),
      (17, 'ব্যবসা ও স্ব-কর্মসংস্থান আয়', 'কৃষি, মৎস্য ও খামার থেকে আয়'),
      -- 3. ফ্রিল্যান্সিং ও ডিজিটাল আয় (8)
      (18, 'ফ্রিল্যান্সিং ও ডিজিটাল আয়', 'ফ্রিল্যান্সিং প্রজেক্ট থেকে আয়'),
      (19, 'ফ্রিল্যান্সিং ও ডিজিটাল আয়', 'সফটওয়্যার, ওয়েব ও অ্যাপ ডেভেলপমেন্ট আয়'),
      (20, 'ফ্রিল্যান্সিং ও ডিজিটাল আয়', 'কনটেন্ট ক্রিয়েশন (ইউটিউব ও ফেসবুক)'),
      (21, 'ফ্রিল্যান্সিং ও ডিজিটাল আয়', 'ব্লগিং, অ্যাফিলিয়েট ও অ্যাডসেন্স'),
      (22, 'ফ্রিল্যান্সিং ও ডিজিটাল আয়', 'অনলাইন টিউশনি ও কোর্স বিক্রি'),
      (23, 'ফ্রিল্যান্সিং ও ডিজিটাল আয়', 'লেখালেখি ও বইয়ের রয়্যালটি'),
      (24, 'ফ্রিল্যান্সিং ও ডিজিটাল আয়', 'পার্ট-টাইম টিউশনি বা কোচিং'),
      (25, 'ফ্রিল্যান্সিং ও ডিজিটাল আয়', 'রাইড শেয়ারিং বা ডেলিভারি পার্টনার আয়'),
      -- 4. ভাড়া ও সম্পদভিত্তিক আয় (5)
      (26, 'ভাড়া ও সম্পদভিত্তিক আয়', 'বাসা বা ফ্ল্যাট ভাড়া'),
      (27, 'ভাড়া ও সম্পদভিত্তিক আয়', 'দোকান বা অফিস স্পেস ভাড়া'),
      (28, 'ভাড়া ও সম্পদভিত্তিক আয়', 'জমি বা কৃষিজমি ইজারা/বর্গা আয়'),
      (29, 'ভাড়া ও সম্পদভিত্তিক আয়', 'গাড়ি বা যন্ত্রপাতি ভাড়া'),
      (30, 'ভাড়া ও সম্পদভিত্তিক আয়', 'সাবলেট বা মেস/হোস্টেল ভাড়া'),
      -- 5. বিনিয়োগ ও আর্থিক মুনাফা (8)
      (31, 'বিনিয়োগ ও আর্থিক মুনাফা', 'ব্যাংক সেভিংস অ্যাকাউন্টের সুদ বা মুনাফা'),
      (32, 'বিনিয়োগ ও আর্থিক মুনাফা', 'এফডিআর বা স্থায়ী আমানতের মুনাফা'),
      (33, 'বিনিয়োগ ও আর্থিক মুনাফা', 'ডিপিএস মেয়াদপূর্তি বা মুনাফা'),
      (34, 'বিনিয়োগ ও আর্থিক মুনাফা', 'সঞ্চয়পত্র বা সরকারি বন্ডের মুনাফা'),
      (35, 'বিনিয়োগ ও আর্থিক মুনাফা', 'শেয়ার বাজারের লভ্যাংশ / ডিভিডেন্ড'),
      (36, 'বিনিয়োগ ও আর্থিক মুনাফা', 'শেয়ার বা সম্পদ বিক্রির মূলধনী লাভ'),
      (37, 'বিনিয়োগ ও আর্থিক মুনাফা', 'মিউচুয়াল ফান্ড বা সুকুক বন্ড আয়'),
      (38, 'বিনিয়োগ ও আর্থিক মুনাফা', 'স্বর্ণ বা জমি বিক্রির মুনাফা'),
      -- 6. পারিবারিক ও সামাজিক প্রাপ্তি (5)
      (39, 'পারিবারিক ও সামাজিক প্রাপ্তি', 'পরিবার থেকে প্রাপ্ত হাতখরচ'),
      (40, 'পারিবারিক ও সামাজিক প্রাপ্তি', 'প্রবাসী আত্মীয়ের পাঠানো রেমিট্যান্স'),
      (41, 'পারিবারিক ও সামাজিক প্রাপ্তি', 'স্বামী/স্ত্রী বা সদস্যের যৌথ অবদান'),
      (42, 'পারিবারিক ও সামাজিক প্রাপ্তি', 'নগদ উপহার (বিয়ে, জন্মদিন, ঈদ সালামি)'),
      (43, 'পারিবারিক ও সামাজিক প্রাপ্তি', 'বৃত্তি, উপবৃত্তি বা আর্থিক সহায়তা'),
      -- 7. রিফান্ড ও বিবিধ আয় (8)
      (44, 'রিফান্ড ও বিবিধ আয়', 'ধার দেওয়া টাকা ফেরত পাওয়া'),
      (45, 'রিফান্ড ও বিবিধ আয়', 'বাসা বা ইউটিলিটির জামানত ফেরত'),
      (46, 'রিফান্ড ও বিবিধ আয়', 'পণ্য বা টিকিট বাতিলের টাকা ফেরত'),
      (47, 'রিফান্ড ও বিবিধ আয়', 'ক্যাশব্যাক ও কার্ড রিওয়ার্ড'),
      (48, 'রিফান্ড ও বিবিধ আয়', 'বীমা দাবির টাকা প্রাপ্তি'),
      (49, 'রিফান্ড ও বিবিধ আয়', 'আয়কর রিফান্ড'),
      (50, 'রিফান্ড ও বিবিধ আয়', 'পুরনো আসবাবপত্র বা ব্যবহৃত জিনিস বিক্রি'),
      (51, 'রিফান্ড ও বিবিধ আয়', 'পুরনো খবরের কাগজ ও ভাঙারি বিক্রি')
  ),
  legacy_mappings (legacy_name, category_group) AS (
    VALUES
      ('বেতন (Salary)', 'চাকরি ও বেতনভিত্তিক আয়'),
      ('ব্যবসা (Business)', 'ব্যবসা ও স্ব-কর্মসংস্থান আয়'),
      ('ফ্রিল্যান্সিং ও অতিরিক্ত আয় (Side Income)', 'ফ্রিল্যান্সিং ও ডিজিটাল আয়'),
      ('ভাড়া আয় (Rental Income)', 'ভাড়া ও সম্পদভিত্তিক আয়'),
      ('মুনাফা ও সুদ (Profit & Return)', 'বিনিয়োগ ও আর্থিক মুনাফা'),
      ('উপহার ও অন্যান্য (Gifts & Other)', 'পারিবারিক ও সামাজিক প্রাপ্তি')
  ),
  group_lookup AS (
    SELECT normalize(sc.name, NFC) AS name_nfc, sc.category_group
    FROM standard_categories AS sc
    UNION
    SELECT normalize(lm.legacy_name, NFC) AS name_nfc, lm.category_group
    FROM legacy_mappings AS lm
  ),
  updated_existing AS (
    UPDATE public.accounts AS a
    SET category_group = gl.category_group
    FROM group_lookup AS gl
    WHERE a.family_id = p_family_id
      AND a.account_type = 'INCOME'
      AND a.category_group IS NULL
      AND normalize(a.name, NFC) = gl.name_nfc
    RETURNING a.id
  ),
  inserted_new AS (
    INSERT INTO public.accounts (
      family_id,
      name,
      account_type,
      subtype,
      owner_member_id,
      is_system,
      sort_order,
      category_group
    )
    SELECT
      p_family_id,
      sc.name,
      'INCOME'::public.account_type,
      'CATEGORY'::public.account_subtype,
      NULL,
      false,
      v_base_sort_order + row_number() OVER (ORDER BY sc.sort_seq),
      sc.category_group
    FROM standard_categories AS sc
    WHERE NOT EXISTS (
      SELECT 1
      FROM public.accounts AS existing
      WHERE existing.family_id = p_family_id
        AND existing.account_type = 'INCOME'
        AND normalize(existing.name, NFC) = normalize(sc.name, NFC)
    )
    ORDER BY sc.sort_seq
    RETURNING id
  )
  SELECT
    (SELECT count(*)::int FROM inserted_new),
    (SELECT count(*)::int FROM updated_existing)
  INTO v_inserted_count, v_updated_count;

  RETURN v_inserted_count;
END;
$$;

REVOKE ALL ON FUNCTION public._seed_standard_income_categories_internal(uuid) FROM PUBLIC, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 2. Update public.create_family to Seed 7-Group Income & 13-Group Expense Categories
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

  -- Seed starter personal CASH wallet and 2 system equity accounts,
  -- then seed standard 7-group INCOME and 13-group EXPENSE categories.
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
    (v_family_id, 'Asset Revaluation Reserve', 'EQUITY', 'SYSTEM_EQUITY', NULL, true, 2);

  PERFORM public._seed_standard_income_categories_internal(v_family_id);
  PERFORM public._seed_standard_expense_categories_internal(v_family_id);

  RETURN v_family_id;
END;
$$;

REVOKE ALL ON FUNCTION public.create_family(text, text, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.create_family(text, text, text, text) TO authenticated;

-- ---------------------------------------------------------------------------
-- 3. Public HEAD-only RPC: public.seed_standard_income_categories
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.seed_standard_income_categories(
  p_family_id uuid
)
RETURNS int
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
    RAISE EXCEPTION 'FORBIDDEN_HEAD_ONLY: Only active family head can seed standard income categories';
  END IF;

  RETURN public._seed_standard_income_categories_internal(p_family_id);
END;
$$;

REVOKE ALL ON FUNCTION public.seed_standard_income_categories(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.seed_standard_income_categories(uuid) TO authenticated;

-- ---------------------------------------------------------------------------
-- 4. Backfill Existing Families Safely
-- ---------------------------------------------------------------------------

DO $$
DECLARE
  r record;
BEGIN
  FOR r IN SELECT id FROM public.families LOOP
    PERFORM public._seed_standard_income_categories_internal(r.id);
  END LOOP;
END;
$$;



-- ============================================================================
-- FILE: 202612030008_default_usd_currency.sql
-- ============================================================================
-- Switch default currency for newly created families to US Dollar (USD / '$').
-- Does NOT modify any existing family records.
-- Builds on 202612030001-202612030007 (PostgreSQL 15+ on Supabase).

-- ---------------------------------------------------------------------------
-- 1. Update public.families column defaults to USD / '$'
-- ---------------------------------------------------------------------------

ALTER TABLE public.families
  ALTER COLUMN currency_code SET DEFAULT 'USD';

ALTER TABLE public.families
  ALTER COLUMN currency_symbol SET DEFAULT '$';

-- ---------------------------------------------------------------------------
-- 2. Update public.create_family parameter defaults to USD / '$'
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.create_family(
  p_name text,
  p_display_name text,
  p_currency_code text DEFAULT 'USD',
  p_currency_symbol text DEFAULT '$'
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

  -- Seed starter personal CASH wallet and 2 system equity accounts,
  -- then seed standard 7-group INCOME and 13-group EXPENSE categories.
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
    (v_family_id, 'Asset Revaluation Reserve', 'EQUITY', 'SYSTEM_EQUITY', NULL, true, 2);

  PERFORM public._seed_standard_income_categories_internal(v_family_id);
  PERFORM public._seed_standard_expense_categories_internal(v_family_id);

  RETURN v_family_id;
END;
$$;

REVOKE ALL ON FUNCTION public.create_family(text, text, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.create_family(text, text, text, text) TO authenticated;



-- ============================================================================
-- FILE: 202612030009_reset_family_financial_data.sql
-- ============================================================================
-- Head-only "Reset All Data": permanently erases a family's financial data
-- (journal entries & lines, month locks, budgets, projects/tasks, shopping lists)
-- while keeping the family, its members, accounts and categories intact so every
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



-- ============================================================================
-- FILE: 202612030010_delete_account_and_full_reset.sql
-- ============================================================================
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

-- ===== 202612030011_leave_and_delete_family.sql =====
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


-- ===== 202612030012_set_liquid_account_balance.sql =====
-- Allow revalue_asset to also set the balance of liquid accounts (CASH/BANK/MFS).
-- Such adjustments post against 'Opening Balance Equity' as OPENING_BALANCE entries.

CREATE OR REPLACE FUNCTION public.revalue_asset(
  p_account_id uuid,
  p_client_tx_id uuid,
  p_entry_date date,
  p_new_value_paisa bigint,
  p_description text DEFAULT ''
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_account            public.accounts;
  v_caller             public.family_members;
  v_existing_entry_id  uuid;
  v_current_value      bigint;
  v_delta              bigint;
  v_abs_delta          bigint;
  v_reserve_account_id uuid;
  v_entry_id           uuid;
  v_description        text;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;

  SELECT *
  INTO v_account
  FROM public.accounts AS a
  WHERE a.id = p_account_id;

  IF v_account.id IS NULL THEN
    RAISE EXCEPTION 'ACCOUNT_NOT_FOUND: Account not found';
  END IF;

  v_caller := public.current_active_member(v_account.family_id);
  IF v_caller.id IS NULL OR v_caller.role IS DISTINCT FROM 'HEAD'::public.member_role THEN
    RAISE EXCEPTION 'FORBIDDEN_HEAD_ONLY: Only active family head can revalue assets';
  END IF;

  IF p_client_tx_id IS NULL THEN
    RAISE EXCEPTION 'INVALID_INPUT: p_client_tx_id is required';
  END IF;

  SELECT je.id
  INTO v_existing_entry_id
  FROM public.journal_entries AS je
  WHERE je.family_id = v_account.family_id
    AND je.client_tx_id = p_client_tx_id;

  IF v_existing_entry_id IS NOT NULL THEN
    RETURN v_existing_entry_id;
  END IF;

  IF NOT (v_account.account_type = 'ASSET' AND v_account.subtype IN ('SAVINGS', 'FIXED_ASSET', 'CASH', 'BANK', 'MFS')) THEN
    RAISE EXCEPTION 'INVALID_REVALUATION_ACCOUNT: Only asset accounts can have their value or balance set';
  END IF;

  IF p_new_value_paisa IS NULL OR p_new_value_paisa < 0 THEN
    RAISE EXCEPTION 'INVALID_AMOUNT: New asset value must be >= 0';
  END IF;

  PERFORM public._assert_entry_date_unlocked(v_account.family_id, p_entry_date);

  -- Lock target account after families FOR SHARE to preserve lock ordering.
  SELECT *
  INTO v_account
  FROM public.accounts AS a
  WHERE a.id = p_account_id
  FOR UPDATE;

  IF v_account.is_archived THEN
    RAISE EXCEPTION 'ACCOUNT_ARCHIVED: Cannot revalue an archived account';
  END IF;

  SELECT COALESCE(SUM(jl.debit_paisa - jl.credit_paisa), 0)::bigint
  INTO v_current_value
  FROM public.journal_lines AS jl
  JOIN public.journal_entries AS je
    ON je.id = jl.journal_entry_id
  WHERE jl.account_id = p_account_id
    AND je.family_id = v_account.family_id
    AND je.status = 'POSTED'
    AND je.entry_date <= p_entry_date;

  v_delta := p_new_value_paisa - v_current_value;
  IF v_delta = 0 THEN
    RAISE EXCEPTION 'NO_VALUE_CHANGE: Asset value is already % as of %', p_new_value_paisa, p_entry_date;
  END IF;

  SELECT a.id
  INTO v_reserve_account_id
  FROM public.accounts AS a
  WHERE a.family_id = v_account.family_id
    AND a.account_type = 'EQUITY'
    AND a.subtype = 'SYSTEM_EQUITY'
    AND a.name = CASE
      WHEN v_account.subtype IN ('CASH', 'BANK', 'MFS') THEN 'Opening Balance Equity'
      ELSE 'Asset Revaluation Reserve'
    END
    AND a.is_system = true
  LIMIT 1;

  IF v_reserve_account_id IS NULL THEN
    RAISE EXCEPTION 'SYSTEM_ACCOUNT_NOT_FOUND: Asset Revaluation Reserve account not found for family';
  END IF;

  v_description := COALESCE(btrim(p_description, E' \t\r\n'), '');

  INSERT INTO public.journal_entries (
    family_id,
    client_tx_id,
    entry_date,
    tx_kind,
    description,
    created_by_member_id,
    attributed_member_id
  ) VALUES (
    v_account.family_id,
    p_client_tx_id,
    p_entry_date,
    (CASE
      WHEN v_account.subtype IN ('CASH', 'BANK', 'MFS') THEN 'OPENING_BALANCE'
      ELSE 'REVALUATION'
    END)::public.tx_kind,
    v_description,
    v_caller.id,
    COALESCE(v_account.owner_member_id, v_caller.id)
  )
  ON CONFLICT (family_id, client_tx_id) DO NOTHING
  RETURNING id INTO v_entry_id;

  IF v_entry_id IS NULL THEN
    SELECT je.id
    INTO v_existing_entry_id
    FROM public.journal_entries AS je
    WHERE je.family_id = v_account.family_id
      AND je.client_tx_id = p_client_tx_id;
    RETURN v_existing_entry_id;
  END IF;

  v_abs_delta := abs(v_delta);
  IF v_delta > 0 THEN
    INSERT INTO public.journal_lines (journal_entry_id, account_id, debit_paisa, credit_paisa)
    VALUES
      (v_entry_id, p_account_id, v_abs_delta, 0),
      (v_entry_id, v_reserve_account_id, 0, v_abs_delta);
  ELSE
    INSERT INTO public.journal_lines (journal_entry_id, account_id, debit_paisa, credit_paisa)
    VALUES
      (v_entry_id, v_reserve_account_id, v_abs_delta, 0),
      (v_entry_id, p_account_id, 0, v_abs_delta);
  END IF;

  RETURN v_entry_id;
END;
$$;

-- ===== 202612030013_delete_shopping_list.sql =====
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

-- ---------------------------------------------------------------------------
-- Migration 202612030014: investments
-- ---------------------------------------------------------------------------
-- Investments: FDR, savings certificates (Sanchayapatra), DPS and similar.
-- An investment is a thin settings record attached to a SAVINGS asset account.
-- Interest, installments and maturity are posted as ordinary journal entries
-- (TDS is booked as an expense) and tracked in investment_payments.
-- All writes are Head-only via SECURITY DEFINER RPCs.

CREATE TABLE public.investments (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  family_id uuid NOT NULL REFERENCES public.families (id) ON DELETE CASCADE,
  account_id uuid NOT NULL UNIQUE REFERENCES public.accounts (id) ON DELETE CASCADE,
  kind text NOT NULL CHECK (kind IN ('FDR', 'SANCHAYAPATRA', 'DPS', 'OTHER')),
  name text NOT NULL,
  institution text NOT NULL DEFAULT '',
  reference_no text NOT NULL DEFAULT '',
  principal_paisa bigint NOT NULL DEFAULT 0 CHECK (principal_paisa >= 0),
  rate_percent numeric(7, 4) NOT NULL DEFAULT 0 CHECK (rate_percent >= 0 AND rate_percent <= 100),
  tds_percent numeric(5, 2) NOT NULL DEFAULT 0 CHECK (tds_percent >= 0 AND tds_percent <= 100),
  payout_frequency text NOT NULL DEFAULT 'QUARTERLY'
    CHECK (payout_frequency IN ('MONTHLY', 'QUARTERLY', 'HALF_YEARLY', 'YEARLY', 'AT_MATURITY')),
  start_date date NOT NULL,
  maturity_date date,
  installment_paisa bigint NOT NULL DEFAULT 0 CHECK (installment_paisa >= 0),
  expected_maturity_interest_paisa bigint NOT NULL DEFAULT 0 CHECK (expected_maturity_interest_paisa >= 0),
  payout_account_id uuid REFERENCES public.accounts (id) ON DELETE SET NULL,
  income_account_id uuid REFERENCES public.accounts (id) ON DELETE SET NULL,
  tds_account_id uuid REFERENCES public.accounts (id) ON DELETE SET NULL,
  status text NOT NULL DEFAULT 'ACTIVE' CHECK (status IN ('ACTIVE', 'MATURED', 'CLOSED')),
  notes text NOT NULL DEFAULT '',
  created_by_member_id uuid NOT NULL REFERENCES public.family_members (id),
  created_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT investments_dates_valid CHECK (maturity_date IS NULL OR maturity_date >= start_date)
);

CREATE INDEX idx_investments_family ON public.investments (family_id);

CREATE TABLE public.investment_payments (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  investment_id uuid NOT NULL REFERENCES public.investments (id) ON DELETE CASCADE,
  family_id uuid NOT NULL REFERENCES public.families (id) ON DELETE CASCADE,
  kind text NOT NULL CHECK (kind IN ('INTEREST', 'INSTALLMENT', 'MATURITY')),
  period_no int NOT NULL DEFAULT 0 CHECK (period_no >= 0),
  due_date date,
  entry_date date NOT NULL,
  gross_paisa bigint NOT NULL DEFAULT 0 CHECK (gross_paisa >= 0),
  tds_paisa bigint NOT NULL DEFAULT 0 CHECK (tds_paisa >= 0),
  principal_paisa bigint NOT NULL DEFAULT 0 CHECK (principal_paisa >= 0),
  journal_entry_id uuid NOT NULL REFERENCES public.journal_entries (id) ON DELETE CASCADE,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX idx_investment_payments_investment ON public.investment_payments (investment_id);
CREATE INDEX idx_investment_payments_family ON public.investment_payments (family_id);

ALTER TABLE public.investments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.investment_payments ENABLE ROW LEVEL SECURITY;

CREATE POLICY investments_select_active_member
  ON public.investments
  FOR SELECT
  TO authenticated
  USING (public.current_active_member(family_id) IS NOT NULL);

CREATE POLICY investment_payments_select_active_member
  ON public.investment_payments
  FOR SELECT
  TO authenticated
  USING (public.current_active_member(family_id) IS NOT NULL);

REVOKE ALL ON public.investments FROM anon;
REVOKE ALL ON public.investment_payments FROM anon;
REVOKE INSERT, UPDATE, DELETE ON public.investments FROM authenticated;
REVOKE INSERT, UPDATE, DELETE ON public.investment_payments FROM authenticated;

-- ---------------------------------------------------------------------------
-- save_investment: create (p_investment_id NULL) or fully edit an investment.
-- p_data keys: kind, name, institution, reference_no, account_id (create only,
-- link an existing SAVINGS account), owner_member_id (create only), principal_paisa,
-- rate_percent, tds_percent, payout_frequency, start_date, maturity_date,
-- installment_paisa, expected_maturity_interest_paisa, payout_account_id,
-- income_account_id, tds_account_id, status, notes.
-- On create without account_id a new SAVINGS account is made; when
-- p_funding_account_id is given the principal is moved from it on p_purchase_date.
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.save_investment(
  p_family_id uuid,
  p_investment_id uuid,
  p_data jsonb,
  p_funding_account_id uuid DEFAULT NULL,
  p_purchase_date date DEFAULT NULL,
  p_client_tx_id uuid DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_caller        public.family_members;
  v_existing      public.investments;
  v_kind          text;
  v_name          text;
  v_principal     bigint;
  v_account_id    uuid;
  v_owner_id      uuid;
  v_account       public.accounts;
  v_funding       public.accounts;
  v_payout_id     uuid;
  v_income_id     uuid;
  v_tds_id        uuid;
  v_start         date;
  v_maturity      date;
  v_status        text;
  v_investment_id uuid;
  v_entry_id      uuid;
  v_purchase_date date;
  v_check         public.accounts;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;

  IF p_family_id IS NULL OR p_data IS NULL OR jsonb_typeof(p_data) <> 'object' THEN
    RAISE EXCEPTION 'INVALID_INPUT: p_family_id and p_data object are required';
  END IF;

  v_caller := public.current_active_member(p_family_id);
  IF v_caller.id IS NULL OR v_caller.role IS DISTINCT FROM 'HEAD'::public.member_role THEN
    RAISE EXCEPTION 'FORBIDDEN_HEAD_ONLY: Only active family head can manage investments';
  END IF;

  IF p_investment_id IS NOT NULL THEN
    SELECT * INTO v_existing
    FROM public.investments AS i
    WHERE i.id = p_investment_id AND i.family_id = p_family_id
    FOR UPDATE;
    IF v_existing.id IS NULL THEN
      RAISE EXCEPTION 'INVESTMENT_NOT_FOUND: Investment not found';
    END IF;
  END IF;

  v_kind := COALESCE(NULLIF(btrim(p_data->>'kind'), ''), v_existing.kind);
  IF v_kind IS NULL OR v_kind NOT IN ('FDR', 'SANCHAYAPATRA', 'DPS', 'OTHER') THEN
    RAISE EXCEPTION 'INVALID_INPUT: Unknown investment kind';
  END IF;

  v_name := btrim(COALESCE(p_data->>'name', v_existing.name, ''), E' \t\r\n');
  IF v_name = '' THEN
    RAISE EXCEPTION 'INVALID_INPUT: Investment name must be non-blank';
  END IF;

  v_principal := COALESCE((p_data->>'principal_paisa')::bigint, v_existing.principal_paisa, 0);
  v_start := COALESCE(NULLIF(p_data->>'start_date', '')::date, v_existing.start_date);
  IF p_data ? 'maturity_date' THEN
    v_maturity := NULLIF(p_data->>'maturity_date', '')::date;
  ELSE
    v_maturity := v_existing.maturity_date;
  END IF;
  IF v_start IS NULL THEN
    RAISE EXCEPTION 'INVALID_INPUT: start_date is required';
  END IF;
  IF v_maturity IS NOT NULL AND v_maturity < v_start THEN
    RAISE EXCEPTION 'INVALID_INPUT: maturity_date must not be before start_date';
  END IF;

  v_status := COALESCE(NULLIF(p_data->>'status', ''), v_existing.status, 'ACTIVE');
  IF v_status NOT IN ('ACTIVE', 'MATURED', 'CLOSED') THEN
    RAISE EXCEPTION 'INVALID_INPUT: Unknown investment status';
  END IF;

  IF p_data ? 'payout_account_id' THEN
    v_payout_id := NULLIF(p_data->>'payout_account_id', '')::uuid;
  ELSE
    v_payout_id := v_existing.payout_account_id;
  END IF;
  IF p_data ? 'income_account_id' THEN
    v_income_id := NULLIF(p_data->>'income_account_id', '')::uuid;
  ELSE
    v_income_id := v_existing.income_account_id;
  END IF;
  IF p_data ? 'tds_account_id' THEN
    v_tds_id := NULLIF(p_data->>'tds_account_id', '')::uuid;
  ELSE
    v_tds_id := v_existing.tds_account_id;
  END IF;

  IF v_payout_id IS NOT NULL THEN
    SELECT * INTO v_check FROM public.accounts WHERE id = v_payout_id;
    IF v_check.id IS NULL OR v_check.family_id <> p_family_id
       OR NOT (v_check.account_type = 'ASSET' AND v_check.subtype IN ('CASH', 'BANK', 'MFS')) THEN
      RAISE EXCEPTION 'INVALID_ACCOUNT_PAIRING: Payout account must be a cash, bank or MFS account of this family';
    END IF;
  END IF;
  IF v_income_id IS NOT NULL THEN
    SELECT * INTO v_check FROM public.accounts WHERE id = v_income_id;
    IF v_check.id IS NULL OR v_check.family_id <> p_family_id
       OR NOT (v_check.account_type = 'INCOME' AND v_check.subtype = 'CATEGORY') THEN
      RAISE EXCEPTION 'INVALID_ACCOUNT_PAIRING: Income account must be an income category of this family';
    END IF;
  END IF;
  IF v_tds_id IS NOT NULL THEN
    SELECT * INTO v_check FROM public.accounts WHERE id = v_tds_id;
    IF v_check.id IS NULL OR v_check.family_id <> p_family_id
       OR NOT (v_check.account_type = 'EXPENSE' AND v_check.subtype = 'CATEGORY') THEN
      RAISE EXCEPTION 'INVALID_ACCOUNT_PAIRING: TDS account must be an expense category of this family';
    END IF;
  END IF;

  IF p_investment_id IS NOT NULL THEN
    UPDATE public.investments
    SET
      kind = v_kind,
      name = v_name,
      institution = COALESCE(btrim(p_data->>'institution'), institution),
      reference_no = COALESCE(btrim(p_data->>'reference_no'), reference_no),
      principal_paisa = v_principal,
      rate_percent = COALESCE((p_data->>'rate_percent')::numeric, rate_percent),
      tds_percent = COALESCE((p_data->>'tds_percent')::numeric, tds_percent),
      payout_frequency = COALESCE(NULLIF(p_data->>'payout_frequency', ''), payout_frequency),
      start_date = v_start,
      maturity_date = v_maturity,
      installment_paisa = COALESCE((p_data->>'installment_paisa')::bigint, installment_paisa),
      expected_maturity_interest_paisa = COALESCE(
        (p_data->>'expected_maturity_interest_paisa')::bigint,
        expected_maturity_interest_paisa
      ),
      payout_account_id = v_payout_id,
      income_account_id = v_income_id,
      tds_account_id = v_tds_id,
      status = v_status,
      notes = COALESCE(p_data->>'notes', notes)
    WHERE id = p_investment_id;
    RETURN p_investment_id;
  END IF;

  -- Create path -------------------------------------------------------------
  v_account_id := NULLIF(p_data->>'account_id', '')::uuid;
  v_owner_id := NULLIF(p_data->>'owner_member_id', '')::uuid;

  IF v_account_id IS NOT NULL THEN
    SELECT * INTO v_account FROM public.accounts WHERE id = v_account_id FOR UPDATE;
    IF v_account.id IS NULL OR v_account.family_id <> p_family_id THEN
      RAISE EXCEPTION 'ACCOUNT_NOT_IN_FAMILY: Account does not belong to this family';
    END IF;
    IF NOT (v_account.account_type = 'ASSET' AND v_account.subtype IN ('SAVINGS', 'FIXED_ASSET')) THEN
      RAISE EXCEPTION 'INVALID_ACCOUNT_PAIRING: Only a savings or fixed-asset account can hold an investment';
    END IF;
    IF EXISTS (SELECT 1 FROM public.investments AS i WHERE i.account_id = v_account_id) THEN
      RAISE EXCEPTION 'INVESTMENT_ALREADY_LINKED: This account already has investment details';
    END IF;
  ELSE
    IF v_owner_id IS NOT NULL AND NOT EXISTS (
      SELECT 1 FROM public.family_members AS fm
      WHERE fm.id = v_owner_id AND fm.family_id = p_family_id
    ) THEN
      RAISE EXCEPTION 'INVALID_OWNER_MEMBER: Owner member does not belong to this family';
    END IF;

    INSERT INTO public.accounts (family_id, name, account_type, subtype, owner_member_id, is_system)
    VALUES (p_family_id, v_name, 'ASSET', 'SAVINGS', v_owner_id, false)
    RETURNING id INTO v_account_id;

    IF p_funding_account_id IS NOT NULL AND v_principal > 0 THEN
      IF p_client_tx_id IS NULL THEN
        RAISE EXCEPTION 'INVALID_INPUT: p_client_tx_id is required when funding the purchase';
      END IF;
      SELECT * INTO v_funding FROM public.accounts WHERE id = p_funding_account_id FOR UPDATE;
      IF v_funding.id IS NULL OR v_funding.family_id <> p_family_id
         OR NOT (v_funding.account_type = 'ASSET' AND v_funding.subtype IN ('CASH', 'BANK', 'MFS')) THEN
        RAISE EXCEPTION 'INVALID_ACCOUNT_PAIRING: Funding account must be a cash, bank or MFS account of this family';
      END IF;
      v_purchase_date := COALESCE(p_purchase_date, v_start);
      PERFORM public._assert_entry_date_unlocked(p_family_id, v_purchase_date);

      INSERT INTO public.journal_entries (
        family_id, client_tx_id, entry_date, tx_kind, transfer_subtype, description,
        created_by_member_id, attributed_member_id
      ) VALUES (
        p_family_id, p_client_tx_id, v_purchase_date, 'TRANSFER', 'SAVINGS_CONTRIBUTION',
        'Investment purchase: ' || v_name, v_caller.id, COALESCE(v_owner_id, v_caller.id)
      )
      ON CONFLICT (family_id, client_tx_id) DO NOTHING
      RETURNING id INTO v_entry_id;

      IF v_entry_id IS NULL THEN
        RAISE EXCEPTION 'DUPLICATE_CLIENT_TX_ID: client_tx_id already exists in this family';
      END IF;

      INSERT INTO public.journal_lines (journal_entry_id, account_id, debit_paisa, credit_paisa)
      VALUES
        (v_entry_id, v_account_id, v_principal, 0),
        (v_entry_id, p_funding_account_id, 0, v_principal);
    END IF;
  END IF;

  INSERT INTO public.investments (
    family_id, account_id, kind, name, institution, reference_no, principal_paisa,
    rate_percent, tds_percent, payout_frequency, start_date, maturity_date,
    installment_paisa, expected_maturity_interest_paisa, payout_account_id,
    income_account_id, tds_account_id, status, notes, created_by_member_id
  ) VALUES (
    p_family_id, v_account_id, v_kind, v_name,
    COALESCE(btrim(p_data->>'institution'), ''),
    COALESCE(btrim(p_data->>'reference_no'), ''),
    v_principal,
    COALESCE((p_data->>'rate_percent')::numeric, 0),
    COALESCE((p_data->>'tds_percent')::numeric, 0),
    COALESCE(NULLIF(p_data->>'payout_frequency', ''), 'QUARTERLY'),
    v_start, v_maturity,
    COALESCE((p_data->>'installment_paisa')::bigint, 0),
    COALESCE((p_data->>'expected_maturity_interest_paisa')::bigint, 0),
    v_payout_id, v_income_id, v_tds_id, v_status,
    COALESCE(p_data->>'notes', ''),
    v_caller.id
  )
  RETURNING id INTO v_investment_id;

  RETURN v_investment_id;
END;
$$;

REVOKE ALL ON FUNCTION public.save_investment(uuid, uuid, jsonb, uuid, date, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.save_investment(uuid, uuid, jsonb, uuid, date, uuid) TO authenticated;

-- ---------------------------------------------------------------------------
-- record_investment_payment: INTEREST, INSTALLMENT (DPS deposit) or MATURITY.
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.record_investment_payment(
  p_investment_id uuid,
  p_kind text,
  p_period_no int,
  p_due_date date,
  p_entry_date date,
  p_gross_paisa bigint,
  p_tds_paisa bigint,
  p_principal_paisa bigint,
  p_cash_account_id uuid,
  p_client_tx_id uuid,
  p_description text DEFAULT ''
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_inv        public.investments;
  v_caller     public.family_members;
  v_account    public.accounts;
  v_cash       public.accounts;
  v_gross      bigint;
  v_tds        bigint;
  v_principal  bigint;
  v_net_cash   bigint;
  v_entry_id   uuid;
  v_existing   uuid;
  v_balance    bigint;
  v_kind       public.tx_kind;
  v_subtype    public.transfer_subtype;
  v_desc       text;
  v_period     int;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;

  IF p_investment_id IS NULL OR p_client_tx_id IS NULL OR p_entry_date IS NULL THEN
    RAISE EXCEPTION 'INVALID_INPUT: investment, entry date and client_tx_id are required';
  END IF;

  IF p_kind IS NULL OR p_kind NOT IN ('INTEREST', 'INSTALLMENT', 'MATURITY') THEN
    RAISE EXCEPTION 'INVALID_INPUT: Unknown payment kind';
  END IF;

  SELECT * INTO v_inv FROM public.investments WHERE id = p_investment_id FOR UPDATE;
  IF v_inv.id IS NULL THEN
    RAISE EXCEPTION 'INVESTMENT_NOT_FOUND: Investment not found';
  END IF;

  v_caller := public.current_active_member(v_inv.family_id);
  IF v_caller.id IS NULL OR v_caller.role IS DISTINCT FROM 'HEAD'::public.member_role THEN
    RAISE EXCEPTION 'FORBIDDEN_HEAD_ONLY: Only active family head can manage investments';
  END IF;

  -- Idempotent replay.
  SELECT je.id INTO v_existing
  FROM public.journal_entries AS je
  WHERE je.family_id = v_inv.family_id AND je.client_tx_id = p_client_tx_id;
  IF v_existing IS NOT NULL THEN
    RETURN v_existing;
  END IF;

  v_gross := COALESCE(p_gross_paisa, 0);
  v_tds := COALESCE(p_tds_paisa, 0);
  v_principal := COALESCE(p_principal_paisa, 0);
  v_period := COALESCE(p_period_no, 0);

  IF v_gross < 0 OR v_tds < 0 OR v_principal < 0 OR v_period < 0 THEN
    RAISE EXCEPTION 'INVALID_AMOUNT: Amounts must be >= 0';
  END IF;
  IF v_tds > v_gross THEN
    RAISE EXCEPTION 'INVALID_AMOUNT: TDS cannot exceed gross interest';
  END IF;

  IF p_cash_account_id IS NULL THEN
    p_cash_account_id := v_inv.payout_account_id;
  END IF;
  IF p_cash_account_id IS NULL THEN
    RAISE EXCEPTION 'INVALID_INPUT: A cash, bank or MFS account is required';
  END IF;

  SELECT * INTO v_cash FROM public.accounts WHERE id = p_cash_account_id FOR UPDATE;
  IF v_cash.id IS NULL OR v_cash.family_id <> v_inv.family_id
     OR NOT (v_cash.account_type = 'ASSET' AND v_cash.subtype IN ('CASH', 'BANK', 'MFS')) THEN
    RAISE EXCEPTION 'INVALID_ACCOUNT_PAIRING: Account must be a cash, bank or MFS account of this family';
  END IF;
  IF v_cash.is_archived THEN
    RAISE EXCEPTION 'ACCOUNT_ARCHIVED: Account is archived';
  END IF;

  SELECT * INTO v_account FROM public.accounts WHERE id = v_inv.account_id FOR UPDATE;

  PERFORM public._assert_entry_date_unlocked(v_inv.family_id, p_entry_date);

  -- Reject a second live payment for the same numbered period; drop stale (voided) rows.
  IF v_period > 0 OR p_kind = 'MATURITY' THEN
    DELETE FROM public.investment_payments AS ip
    USING public.journal_entries AS je
    WHERE ip.journal_entry_id = je.id
      AND je.status = 'VOIDED'
      AND ip.investment_id = v_inv.id
      AND ip.kind = p_kind
      AND ip.period_no = v_period;

    IF EXISTS (
      SELECT 1 FROM public.investment_payments AS ip
      WHERE ip.investment_id = v_inv.id AND ip.kind = p_kind AND ip.period_no = v_period
    ) THEN
      RAISE EXCEPTION 'DUPLICATE_PAYMENT: This period is already recorded';
    END IF;
  END IF;

  v_desc := COALESCE(NULLIF(btrim(p_description, E' \t\r\n'), ''), v_inv.name);

  IF p_kind = 'INTEREST' THEN
    IF v_gross = 0 THEN
      RAISE EXCEPTION 'INVALID_AMOUNT: Interest must be > 0';
    END IF;
    IF v_inv.income_account_id IS NULL THEN
      RAISE EXCEPTION 'INCOME_ACCOUNT_REQUIRED: Set an income category on this investment first';
    END IF;
    IF v_tds > 0 AND v_inv.tds_account_id IS NULL THEN
      RAISE EXCEPTION 'TDS_ACCOUNT_REQUIRED: Set a TDS expense category on this investment first';
    END IF;
    v_kind := 'INCOME';
    v_subtype := NULL;
    v_net_cash := v_gross - v_tds;
    v_principal := 0;
  ELSIF p_kind = 'INSTALLMENT' THEN
    IF v_principal = 0 THEN
      RAISE EXCEPTION 'INVALID_AMOUNT: Installment must be > 0';
    END IF;
    v_kind := 'TRANSFER';
    v_subtype := 'SAVINGS_CONTRIBUTION';
    v_gross := 0;
    v_tds := 0;
    v_net_cash := v_principal;
  ELSE
    IF v_principal + v_gross = 0 THEN
      RAISE EXCEPTION 'INVALID_AMOUNT: Maturity amount must be > 0';
    END IF;
    IF v_gross > 0 AND v_inv.income_account_id IS NULL THEN
      RAISE EXCEPTION 'INCOME_ACCOUNT_REQUIRED: Set an income category on this investment first';
    END IF;
    IF v_tds > 0 AND v_inv.tds_account_id IS NULL THEN
      RAISE EXCEPTION 'TDS_ACCOUNT_REQUIRED: Set a TDS expense category on this investment first';
    END IF;
    IF v_principal > 0 THEN
      SELECT COALESCE(SUM(jl.debit_paisa - jl.credit_paisa), 0)::bigint
      INTO v_balance
      FROM public.journal_lines AS jl
      JOIN public.journal_entries AS je ON je.id = jl.journal_entry_id
      WHERE jl.account_id = v_inv.account_id AND je.status = 'POSTED';
      IF v_principal > v_balance THEN
        RAISE EXCEPTION 'INSUFFICIENT_BALANCE: Principal returned exceeds the investment balance';
      END IF;
    END IF;
    IF v_gross > 0 THEN
      v_kind := 'INCOME';
      v_subtype := NULL;
    ELSE
      v_kind := 'TRANSFER';
      v_subtype := 'SAVINGS_CONTRIBUTION';
    END IF;
    v_net_cash := v_principal + v_gross - v_tds;
  END IF;

  INSERT INTO public.journal_entries (
    family_id, client_tx_id, entry_date, tx_kind, transfer_subtype, description,
    created_by_member_id, attributed_member_id
  ) VALUES (
    v_inv.family_id, p_client_tx_id, p_entry_date, v_kind, v_subtype, v_desc,
    v_caller.id, COALESCE(v_account.owner_member_id, v_caller.id)
  )
  ON CONFLICT (family_id, client_tx_id) DO NOTHING
  RETURNING id INTO v_entry_id;

  IF v_entry_id IS NULL THEN
    SELECT je.id INTO v_existing
    FROM public.journal_entries AS je
    WHERE je.family_id = v_inv.family_id AND je.client_tx_id = p_client_tx_id;
    RETURN v_existing;
  END IF;

  IF p_kind = 'INSTALLMENT' THEN
    INSERT INTO public.journal_lines (journal_entry_id, account_id, debit_paisa, credit_paisa)
    VALUES
      (v_entry_id, v_inv.account_id, v_principal, 0),
      (v_entry_id, p_cash_account_id, 0, v_principal);
  ELSE
    IF v_net_cash > 0 THEN
      INSERT INTO public.journal_lines (journal_entry_id, account_id, debit_paisa, credit_paisa)
      VALUES (v_entry_id, p_cash_account_id, v_net_cash, 0);
    END IF;
    IF v_tds > 0 THEN
      INSERT INTO public.journal_lines (journal_entry_id, account_id, debit_paisa, credit_paisa)
      VALUES (v_entry_id, v_inv.tds_account_id, v_tds, 0);
    END IF;
    IF v_principal > 0 THEN
      INSERT INTO public.journal_lines (journal_entry_id, account_id, debit_paisa, credit_paisa)
      VALUES (v_entry_id, v_inv.account_id, 0, v_principal);
    END IF;
    IF v_gross > 0 THEN
      INSERT INTO public.journal_lines (journal_entry_id, account_id, debit_paisa, credit_paisa)
      VALUES (v_entry_id, v_inv.income_account_id, 0, v_gross);
    END IF;
  END IF;

  INSERT INTO public.investment_payments (
    investment_id, family_id, kind, period_no, due_date, entry_date,
    gross_paisa, tds_paisa, principal_paisa, journal_entry_id
  ) VALUES (
    v_inv.id, v_inv.family_id, p_kind, v_period, p_due_date, p_entry_date,
    v_gross, v_tds, v_principal, v_entry_id
  );

  IF p_kind = 'MATURITY' THEN
    UPDATE public.investments SET status = 'MATURED' WHERE id = v_inv.id;
  END IF;

  RETURN v_entry_id;
END;
$$;

REVOKE ALL ON FUNCTION public.record_investment_payment(
  uuid, text, int, date, date, bigint, bigint, bigint, uuid, uuid, text
) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.record_investment_payment(
  uuid, text, int, date, date, bigint, bigint, bigint, uuid, uuid, text
) TO authenticated;

-- ---------------------------------------------------------------------------
-- undo_investment_payment: voids the ledger entry and frees the period again.
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.undo_investment_payment(
  p_payment_id uuid
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_pay    public.investment_payments;
  v_caller public.family_members;
  v_entry  public.journal_entries;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;

  SELECT * INTO v_pay FROM public.investment_payments WHERE id = p_payment_id FOR UPDATE;
  IF v_pay.id IS NULL THEN
    RAISE EXCEPTION 'PAYMENT_NOT_FOUND: Payment not found';
  END IF;

  v_caller := public.current_active_member(v_pay.family_id);
  IF v_caller.id IS NULL OR v_caller.role IS DISTINCT FROM 'HEAD'::public.member_role THEN
    RAISE EXCEPTION 'FORBIDDEN_HEAD_ONLY: Only active family head can manage investments';
  END IF;

  SELECT * INTO v_entry FROM public.journal_entries WHERE id = v_pay.journal_entry_id FOR UPDATE;
  IF v_entry.id IS NOT NULL AND v_entry.status = 'POSTED' THEN
    PERFORM public._assert_entry_date_unlocked(v_entry.family_id, v_entry.entry_date);
    UPDATE public.journal_entries
    SET status = 'VOIDED', voided_by_member_id = v_caller.id, voided_at = now()
    WHERE id = v_entry.id;
  END IF;

  IF v_pay.kind = 'MATURITY' THEN
    UPDATE public.investments SET status = 'ACTIVE'
    WHERE id = v_pay.investment_id AND status = 'MATURED';
  END IF;

  DELETE FROM public.investment_payments WHERE id = v_pay.id;
END;
$$;

REVOKE ALL ON FUNCTION public.undo_investment_payment(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.undo_investment_payment(uuid) TO authenticated;

-- ---------------------------------------------------------------------------
-- delete_investment: removes only the investment settings and payment tracking.
-- The account and every ledger entry stay untouched.
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.delete_investment(
  p_investment_id uuid
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_inv    public.investments;
  v_caller public.family_members;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;

  SELECT * INTO v_inv FROM public.investments WHERE id = p_investment_id FOR UPDATE;
  IF v_inv.id IS NULL THEN
    RAISE EXCEPTION 'INVESTMENT_NOT_FOUND: Investment not found';
  END IF;

  v_caller := public.current_active_member(v_inv.family_id);
  IF v_caller.id IS NULL OR v_caller.role IS DISTINCT FROM 'HEAD'::public.member_role THEN
    RAISE EXCEPTION 'FORBIDDEN_HEAD_ONLY: Only active family head can manage investments';
  END IF;

  DELETE FROM public.investments WHERE id = v_inv.id;
END;
$$;

REVOKE ALL ON FUNCTION public.delete_investment(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.delete_investment(uuid) TO authenticated;

-- ---------------------------------------------------------------------------
-- Migration 202612030015: investment opening balance (replaces save_investment)
-- ---------------------------------------------------------------------------
-- Investments: allow an opening balance when no funding account is chosen
-- (e.g. a DPS or FDR that is already running). Replaces save_investment.

CREATE OR REPLACE FUNCTION public.save_investment(
  p_family_id uuid,
  p_investment_id uuid,
  p_data jsonb,
  p_funding_account_id uuid DEFAULT NULL,
  p_purchase_date date DEFAULT NULL,
  p_client_tx_id uuid DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_caller        public.family_members;
  v_existing      public.investments;
  v_kind          text;
  v_name          text;
  v_principal     bigint;
  v_account_id    uuid;
  v_owner_id      uuid;
  v_account       public.accounts;
  v_funding       public.accounts;
  v_opening_id    uuid;
  v_payout_id     uuid;
  v_income_id     uuid;
  v_tds_id        uuid;
  v_start         date;
  v_maturity      date;
  v_status        text;
  v_investment_id uuid;
  v_entry_id      uuid;
  v_purchase_date date;
  v_check         public.accounts;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;

  IF p_family_id IS NULL OR p_data IS NULL OR jsonb_typeof(p_data) <> 'object' THEN
    RAISE EXCEPTION 'INVALID_INPUT: p_family_id and p_data object are required';
  END IF;

  v_caller := public.current_active_member(p_family_id);
  IF v_caller.id IS NULL OR v_caller.role IS DISTINCT FROM 'HEAD'::public.member_role THEN
    RAISE EXCEPTION 'FORBIDDEN_HEAD_ONLY: Only active family head can manage investments';
  END IF;

  IF p_investment_id IS NOT NULL THEN
    SELECT * INTO v_existing
    FROM public.investments AS i
    WHERE i.id = p_investment_id AND i.family_id = p_family_id
    FOR UPDATE;
    IF v_existing.id IS NULL THEN
      RAISE EXCEPTION 'INVESTMENT_NOT_FOUND: Investment not found';
    END IF;
  END IF;

  v_kind := COALESCE(NULLIF(btrim(p_data->>'kind'), ''), v_existing.kind);
  IF v_kind IS NULL OR v_kind NOT IN ('FDR', 'SANCHAYAPATRA', 'DPS', 'OTHER') THEN
    RAISE EXCEPTION 'INVALID_INPUT: Unknown investment kind';
  END IF;

  v_name := btrim(COALESCE(p_data->>'name', v_existing.name, ''), E' \t\r\n');
  IF v_name = '' THEN
    RAISE EXCEPTION 'INVALID_INPUT: Investment name must be non-blank';
  END IF;

  v_principal := COALESCE((p_data->>'principal_paisa')::bigint, v_existing.principal_paisa, 0);
  v_start := COALESCE(NULLIF(p_data->>'start_date', '')::date, v_existing.start_date);
  IF p_data ? 'maturity_date' THEN
    v_maturity := NULLIF(p_data->>'maturity_date', '')::date;
  ELSE
    v_maturity := v_existing.maturity_date;
  END IF;
  IF v_start IS NULL THEN
    RAISE EXCEPTION 'INVALID_INPUT: start_date is required';
  END IF;
  IF v_maturity IS NOT NULL AND v_maturity < v_start THEN
    RAISE EXCEPTION 'INVALID_INPUT: maturity_date must not be before start_date';
  END IF;

  v_status := COALESCE(NULLIF(p_data->>'status', ''), v_existing.status, 'ACTIVE');
  IF v_status NOT IN ('ACTIVE', 'MATURED', 'CLOSED') THEN
    RAISE EXCEPTION 'INVALID_INPUT: Unknown investment status';
  END IF;

  IF p_data ? 'payout_account_id' THEN
    v_payout_id := NULLIF(p_data->>'payout_account_id', '')::uuid;
  ELSE
    v_payout_id := v_existing.payout_account_id;
  END IF;
  IF p_data ? 'income_account_id' THEN
    v_income_id := NULLIF(p_data->>'income_account_id', '')::uuid;
  ELSE
    v_income_id := v_existing.income_account_id;
  END IF;
  IF p_data ? 'tds_account_id' THEN
    v_tds_id := NULLIF(p_data->>'tds_account_id', '')::uuid;
  ELSE
    v_tds_id := v_existing.tds_account_id;
  END IF;

  IF v_payout_id IS NOT NULL THEN
    SELECT * INTO v_check FROM public.accounts WHERE id = v_payout_id;
    IF v_check.id IS NULL OR v_check.family_id <> p_family_id
       OR NOT (v_check.account_type = 'ASSET' AND v_check.subtype IN ('CASH', 'BANK', 'MFS')) THEN
      RAISE EXCEPTION 'INVALID_ACCOUNT_PAIRING: Payout account must be a cash, bank or MFS account of this family';
    END IF;
  END IF;
  IF v_income_id IS NOT NULL THEN
    SELECT * INTO v_check FROM public.accounts WHERE id = v_income_id;
    IF v_check.id IS NULL OR v_check.family_id <> p_family_id
       OR NOT (v_check.account_type = 'INCOME' AND v_check.subtype = 'CATEGORY') THEN
      RAISE EXCEPTION 'INVALID_ACCOUNT_PAIRING: Income account must be an income category of this family';
    END IF;
  END IF;
  IF v_tds_id IS NOT NULL THEN
    SELECT * INTO v_check FROM public.accounts WHERE id = v_tds_id;
    IF v_check.id IS NULL OR v_check.family_id <> p_family_id
       OR NOT (v_check.account_type = 'EXPENSE' AND v_check.subtype = 'CATEGORY') THEN
      RAISE EXCEPTION 'INVALID_ACCOUNT_PAIRING: TDS account must be an expense category of this family';
    END IF;
  END IF;

  IF p_investment_id IS NOT NULL THEN
    UPDATE public.investments
    SET
      kind = v_kind,
      name = v_name,
      institution = COALESCE(btrim(p_data->>'institution'), institution),
      reference_no = COALESCE(btrim(p_data->>'reference_no'), reference_no),
      principal_paisa = v_principal,
      rate_percent = COALESCE((p_data->>'rate_percent')::numeric, rate_percent),
      tds_percent = COALESCE((p_data->>'tds_percent')::numeric, tds_percent),
      payout_frequency = COALESCE(NULLIF(p_data->>'payout_frequency', ''), payout_frequency),
      start_date = v_start,
      maturity_date = v_maturity,
      installment_paisa = COALESCE((p_data->>'installment_paisa')::bigint, installment_paisa),
      expected_maturity_interest_paisa = COALESCE(
        (p_data->>'expected_maturity_interest_paisa')::bigint,
        expected_maturity_interest_paisa
      ),
      payout_account_id = v_payout_id,
      income_account_id = v_income_id,
      tds_account_id = v_tds_id,
      status = v_status,
      notes = COALESCE(p_data->>'notes', notes)
    WHERE id = p_investment_id;
    RETURN p_investment_id;
  END IF;

  -- Create path -------------------------------------------------------------
  v_account_id := NULLIF(p_data->>'account_id', '')::uuid;
  v_owner_id := NULLIF(p_data->>'owner_member_id', '')::uuid;

  IF v_account_id IS NOT NULL THEN
    SELECT * INTO v_account FROM public.accounts WHERE id = v_account_id FOR UPDATE;
    IF v_account.id IS NULL OR v_account.family_id <> p_family_id THEN
      RAISE EXCEPTION 'ACCOUNT_NOT_IN_FAMILY: Account does not belong to this family';
    END IF;
    IF NOT (v_account.account_type = 'ASSET' AND v_account.subtype IN ('SAVINGS', 'FIXED_ASSET')) THEN
      RAISE EXCEPTION 'INVALID_ACCOUNT_PAIRING: Only a savings or fixed-asset account can hold an investment';
    END IF;
    IF EXISTS (SELECT 1 FROM public.investments AS i WHERE i.account_id = v_account_id) THEN
      RAISE EXCEPTION 'INVESTMENT_ALREADY_LINKED: This account already has investment details';
    END IF;
  ELSE
    IF v_owner_id IS NOT NULL AND NOT EXISTS (
      SELECT 1 FROM public.family_members AS fm
      WHERE fm.id = v_owner_id AND fm.family_id = p_family_id
    ) THEN
      RAISE EXCEPTION 'INVALID_OWNER_MEMBER: Owner member does not belong to this family';
    END IF;

    INSERT INTO public.accounts (family_id, name, account_type, subtype, owner_member_id, is_system)
    VALUES (p_family_id, v_name, 'ASSET', 'SAVINGS', v_owner_id, false)
    RETURNING id INTO v_account_id;

    IF p_funding_account_id IS NOT NULL AND v_principal > 0 THEN
      IF p_client_tx_id IS NULL THEN
        RAISE EXCEPTION 'INVALID_INPUT: p_client_tx_id is required when funding the purchase';
      END IF;
      SELECT * INTO v_funding FROM public.accounts WHERE id = p_funding_account_id FOR UPDATE;
      IF v_funding.id IS NULL OR v_funding.family_id <> p_family_id
         OR NOT (v_funding.account_type = 'ASSET' AND v_funding.subtype IN ('CASH', 'BANK', 'MFS')) THEN
        RAISE EXCEPTION 'INVALID_ACCOUNT_PAIRING: Funding account must be a cash, bank or MFS account of this family';
      END IF;
      v_purchase_date := COALESCE(p_purchase_date, v_start);
      PERFORM public._assert_entry_date_unlocked(p_family_id, v_purchase_date);

      INSERT INTO public.journal_entries (
        family_id, client_tx_id, entry_date, tx_kind, transfer_subtype, description,
        created_by_member_id, attributed_member_id
      ) VALUES (
        p_family_id, p_client_tx_id, v_purchase_date, 'TRANSFER', 'SAVINGS_CONTRIBUTION',
        'Investment purchase: ' || v_name, v_caller.id, COALESCE(v_owner_id, v_caller.id)
      )
      ON CONFLICT (family_id, client_tx_id) DO NOTHING
      RETURNING id INTO v_entry_id;

      IF v_entry_id IS NULL THEN
        RAISE EXCEPTION 'DUPLICATE_CLIENT_TX_ID: client_tx_id already exists in this family';
      END IF;

      INSERT INTO public.journal_lines (journal_entry_id, account_id, debit_paisa, credit_paisa)
      VALUES
        (v_entry_id, v_account_id, v_principal, 0),
        (v_entry_id, p_funding_account_id, 0, v_principal);
    ELSIF p_funding_account_id IS NULL AND v_principal > 0 THEN
      -- Already-running investment: record the amount as an opening balance.
      SELECT a.id INTO v_opening_id
      FROM public.accounts AS a
      WHERE a.family_id = p_family_id
        AND a.account_type = 'EQUITY'
        AND a.subtype = 'SYSTEM_EQUITY'
        AND a.name = 'Opening Balance Equity'
        AND a.is_system = true
      LIMIT 1;
      IF v_opening_id IS NULL THEN
        RAISE EXCEPTION 'SYSTEM_ACCOUNT_NOT_FOUND: Opening Balance Equity account not found for family';
      END IF;
      v_purchase_date := COALESCE(p_purchase_date, v_start);
      PERFORM public._assert_entry_date_unlocked(p_family_id, v_purchase_date);

      INSERT INTO public.journal_entries (
        family_id, client_tx_id, entry_date, tx_kind, description,
        created_by_member_id, attributed_member_id
      ) VALUES (
        p_family_id, COALESCE(p_client_tx_id, gen_random_uuid()), v_purchase_date,
        'OPENING_BALANCE', 'Opening balance: ' || v_name, v_caller.id, COALESCE(v_owner_id, v_caller.id)
      )
      RETURNING id INTO v_entry_id;

      INSERT INTO public.journal_lines (journal_entry_id, account_id, debit_paisa, credit_paisa)
      VALUES
        (v_entry_id, v_account_id, v_principal, 0),
        (v_entry_id, v_opening_id, 0, v_principal);
    END IF;
  END IF;

  INSERT INTO public.investments (
    family_id, account_id, kind, name, institution, reference_no, principal_paisa,
    rate_percent, tds_percent, payout_frequency, start_date, maturity_date,
    installment_paisa, expected_maturity_interest_paisa, payout_account_id,
    income_account_id, tds_account_id, status, notes, created_by_member_id
  ) VALUES (
    p_family_id, v_account_id, v_kind, v_name,
    COALESCE(btrim(p_data->>'institution'), ''),
    COALESCE(btrim(p_data->>'reference_no'), ''),
    v_principal,
    COALESCE((p_data->>'rate_percent')::numeric, 0),
    COALESCE((p_data->>'tds_percent')::numeric, 0),
    COALESCE(NULLIF(p_data->>'payout_frequency', ''), 'QUARTERLY'),
    v_start, v_maturity,
    COALESCE((p_data->>'installment_paisa')::bigint, 0),
    COALESCE((p_data->>'expected_maturity_interest_paisa')::bigint, 0),
    v_payout_id, v_income_id, v_tds_id, v_status,
    COALESCE(p_data->>'notes', ''),
    v_caller.id
  )
  RETURNING id INTO v_investment_id;

  RETURN v_investment_id;
END;
$$;

REVOKE ALL ON FUNCTION public.save_investment(uuid, uuid, jsonb, uuid, date, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.save_investment(uuid, uuid, jsonb, uuid, date, uuid) TO authenticated;

-- ---------------------------------------------------------------------------
-- Migration 202612030016: credit cards
-- ---------------------------------------------------------------------------
-- Credit cards: the card limit is the bank's money, so it is never an asset.
-- A card is a LIABILITY (CREDIT_CARD) account whose balance is what the family owes.
-- credit_cards stores the card settings (bank, limit, statement and due day);
-- pay_credit_card_bill settles a bill and records late interest / fees as an expense.

CREATE TABLE public.credit_cards (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  family_id uuid NOT NULL REFERENCES public.families (id) ON DELETE CASCADE,
  account_id uuid NOT NULL UNIQUE REFERENCES public.accounts (id) ON DELETE CASCADE,
  bank_name text NOT NULL DEFAULT '',
  credit_limit_paisa bigint NOT NULL DEFAULT 0 CHECK (credit_limit_paisa >= 0),
  statement_day smallint NOT NULL DEFAULT 26 CHECK (statement_day BETWEEN 1 AND 31),
  due_day smallint NOT NULL DEFAULT 10 CHECK (due_day BETWEEN 1 AND 31),
  notes text NOT NULL DEFAULT '',
  created_by_member_id uuid NOT NULL REFERENCES public.family_members (id),
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX idx_credit_cards_family ON public.credit_cards (family_id);

ALTER TABLE public.credit_cards ENABLE ROW LEVEL SECURITY;

CREATE POLICY credit_cards_select_active_member
  ON public.credit_cards
  FOR SELECT
  TO authenticated
  USING (public.current_active_member(family_id) IS NOT NULL);

REVOKE ALL ON public.credit_cards FROM anon;
REVOKE INSERT, UPDATE, DELETE ON public.credit_cards FROM authenticated;

-- ---------------------------------------------------------------------------
-- save_credit_card: create (p_card_id NULL) or edit every setting.
-- Create keys: account_id (link an existing CREDIT_CARD account) or name +
-- owner_member_id + opening_owed_paisa/opening_date (new card already carrying a balance).
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.save_credit_card(
  p_family_id uuid,
  p_card_id uuid,
  p_data jsonb,
  p_client_tx_id uuid DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_caller      public.family_members;
  v_existing    public.credit_cards;
  v_account     public.accounts;
  v_account_id  uuid;
  v_owner_id    uuid;
  v_name        text;
  v_bank        text;
  v_limit       bigint;
  v_stmt        int;
  v_due         int;
  v_opening     bigint;
  v_opening_dt  date;
  v_equity_id   uuid;
  v_entry_id    uuid;
  v_card_id     uuid;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;
  IF p_family_id IS NULL OR p_data IS NULL OR jsonb_typeof(p_data) <> 'object' THEN
    RAISE EXCEPTION 'INVALID_INPUT: p_family_id and p_data object are required';
  END IF;

  v_caller := public.current_active_member(p_family_id);
  IF v_caller.id IS NULL OR v_caller.role IS DISTINCT FROM 'HEAD'::public.member_role THEN
    RAISE EXCEPTION 'FORBIDDEN_HEAD_ONLY: Only active family head can manage credit cards';
  END IF;

  IF p_card_id IS NOT NULL THEN
    SELECT * INTO v_existing
    FROM public.credit_cards AS c
    WHERE c.id = p_card_id AND c.family_id = p_family_id
    FOR UPDATE;
    IF v_existing.id IS NULL THEN
      RAISE EXCEPTION 'CREDIT_CARD_NOT_FOUND: Credit card not found';
    END IF;
  END IF;

  v_bank := COALESCE(btrim(p_data->>'bank_name'), v_existing.bank_name, '');
  v_limit := COALESCE((p_data->>'credit_limit_paisa')::bigint, v_existing.credit_limit_paisa, 0);
  v_stmt := COALESCE((p_data->>'statement_day')::int, v_existing.statement_day, 26);
  v_due := COALESCE((p_data->>'due_day')::int, v_existing.due_day, 10);
  IF v_limit < 0 OR v_stmt NOT BETWEEN 1 AND 31 OR v_due NOT BETWEEN 1 AND 31 THEN
    RAISE EXCEPTION 'INVALID_INPUT: limit must be >= 0 and days must be between 1 and 31';
  END IF;

  IF p_card_id IS NOT NULL THEN
    v_name := NULLIF(btrim(COALESCE(p_data->>'name', ''), E' \t\r\n'), '');
    IF v_name IS NOT NULL THEN
      UPDATE public.accounts SET name = v_name WHERE id = v_existing.account_id;
    END IF;
    UPDATE public.credit_cards
    SET
      bank_name = v_bank,
      credit_limit_paisa = v_limit,
      statement_day = v_stmt,
      due_day = v_due,
      notes = COALESCE(p_data->>'notes', notes)
    WHERE id = p_card_id;
    RETURN p_card_id;
  END IF;

  v_account_id := NULLIF(p_data->>'account_id', '')::uuid;
  v_owner_id := NULLIF(p_data->>'owner_member_id', '')::uuid;

  IF v_account_id IS NOT NULL THEN
    SELECT * INTO v_account FROM public.accounts WHERE id = v_account_id FOR UPDATE;
    IF v_account.id IS NULL OR v_account.family_id <> p_family_id THEN
      RAISE EXCEPTION 'ACCOUNT_NOT_IN_FAMILY: Account does not belong to this family';
    END IF;
    IF NOT (v_account.account_type = 'LIABILITY' AND v_account.subtype = 'CREDIT_CARD') THEN
      RAISE EXCEPTION 'INVALID_ACCOUNT_PAIRING: Only a credit card account can be linked';
    END IF;
    IF EXISTS (SELECT 1 FROM public.credit_cards AS c WHERE c.account_id = v_account_id) THEN
      RAISE EXCEPTION 'CREDIT_CARD_ALREADY_LINKED: This account already has card settings';
    END IF;
  ELSE
    v_name := btrim(COALESCE(p_data->>'name', ''), E' \t\r\n');
    IF v_name = '' THEN
      RAISE EXCEPTION 'INVALID_INPUT: Card name must be non-blank';
    END IF;
    IF v_owner_id IS NOT NULL AND NOT EXISTS (
      SELECT 1 FROM public.family_members AS fm
      WHERE fm.id = v_owner_id AND fm.family_id = p_family_id
    ) THEN
      RAISE EXCEPTION 'INVALID_OWNER_MEMBER: Owner member does not belong to this family';
    END IF;

    v_opening := COALESCE((p_data->>'opening_owed_paisa')::bigint, 0);
    IF v_opening < 0 THEN
      RAISE EXCEPTION 'INVALID_AMOUNT: Opening amount must be >= 0';
    END IF;
    v_opening_dt := COALESCE(NULLIF(p_data->>'opening_date', '')::date, CURRENT_DATE);

    IF v_opening > 0 THEN
      PERFORM public._assert_entry_date_unlocked(p_family_id, v_opening_dt);
      SELECT a.id INTO v_equity_id
      FROM public.accounts AS a
      WHERE a.family_id = p_family_id
        AND a.account_type = 'EQUITY'
        AND a.subtype = 'SYSTEM_EQUITY'
        AND a.name = 'Opening Balance Equity'
        AND a.is_system = true
      LIMIT 1;
      IF v_equity_id IS NULL THEN
        RAISE EXCEPTION 'SYSTEM_ACCOUNT_NOT_FOUND: Opening Balance Equity account not found for family';
      END IF;
    END IF;

    INSERT INTO public.accounts (family_id, name, account_type, subtype, owner_member_id, is_system)
    VALUES (p_family_id, v_name, 'LIABILITY', 'CREDIT_CARD', v_owner_id, false)
    RETURNING id INTO v_account_id;

    IF v_opening > 0 THEN
      INSERT INTO public.journal_entries (
        family_id, client_tx_id, entry_date, tx_kind, description,
        created_by_member_id, attributed_member_id
      ) VALUES (
        p_family_id, COALESCE(p_client_tx_id, gen_random_uuid()), v_opening_dt,
        'OPENING_BALANCE', 'Opening balance: ' || v_name, v_caller.id, COALESCE(v_owner_id, v_caller.id)
      )
      RETURNING id INTO v_entry_id;

      INSERT INTO public.journal_lines (journal_entry_id, account_id, debit_paisa, credit_paisa)
      VALUES
        (v_entry_id, v_equity_id, v_opening, 0),
        (v_entry_id, v_account_id, 0, v_opening);
    END IF;
  END IF;

  INSERT INTO public.credit_cards (
    family_id, account_id, bank_name, credit_limit_paisa, statement_day, due_day, notes,
    created_by_member_id
  ) VALUES (
    p_family_id, v_account_id, v_bank, v_limit, v_stmt, v_due,
    COALESCE(p_data->>'notes', ''), v_caller.id
  )
  RETURNING id INTO v_card_id;

  RETURN v_card_id;
END;
$$;

REVOKE ALL ON FUNCTION public.save_credit_card(uuid, uuid, jsonb, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.save_credit_card(uuid, uuid, jsonb, uuid) TO authenticated;

-- ---------------------------------------------------------------------------
-- pay_credit_card_bill: Dr card (amount) + Dr expense (interest/fee), Cr bank (total).
-- With amount = 0 it books only the interest/fee as an expense from the bank account.
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.pay_credit_card_bill(
  p_card_id uuid,
  p_from_account_id uuid,
  p_amount_paisa bigint,
  p_interest_paisa bigint,
  p_interest_account_id uuid,
  p_entry_date date,
  p_client_tx_id uuid,
  p_description text DEFAULT ''
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_card     public.credit_cards;
  v_caller   public.family_members;
  v_acc      public.accounts;
  v_from     public.accounts;
  v_int_acc  public.accounts;
  v_amount   bigint;
  v_interest bigint;
  v_owed     bigint;
  v_entry_id uuid;
  v_existing uuid;
  v_kind     public.tx_kind;
  v_subtype  public.transfer_subtype;
  v_desc     text;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;
  IF p_card_id IS NULL OR p_client_tx_id IS NULL OR p_entry_date IS NULL OR p_from_account_id IS NULL THEN
    RAISE EXCEPTION 'INVALID_INPUT: card, source account, date and client_tx_id are required';
  END IF;

  SELECT * INTO v_card FROM public.credit_cards WHERE id = p_card_id FOR UPDATE;
  IF v_card.id IS NULL THEN
    RAISE EXCEPTION 'CREDIT_CARD_NOT_FOUND: Credit card not found';
  END IF;

  v_caller := public.current_active_member(v_card.family_id);
  IF v_caller.id IS NULL OR v_caller.role IS DISTINCT FROM 'HEAD'::public.member_role THEN
    RAISE EXCEPTION 'FORBIDDEN_HEAD_ONLY: Only active family head can pay credit card bills';
  END IF;

  SELECT je.id INTO v_existing
  FROM public.journal_entries AS je
  WHERE je.family_id = v_card.family_id AND je.client_tx_id = p_client_tx_id;
  IF v_existing IS NOT NULL THEN
    RETURN v_existing;
  END IF;

  v_amount := COALESCE(p_amount_paisa, 0);
  v_interest := COALESCE(p_interest_paisa, 0);
  IF v_amount < 0 OR v_interest < 0 OR v_amount + v_interest = 0 THEN
    RAISE EXCEPTION 'INVALID_AMOUNT: Enter a bill amount and/or interest greater than zero';
  END IF;

  SELECT * INTO v_from FROM public.accounts WHERE id = p_from_account_id FOR UPDATE;
  IF v_from.id IS NULL OR v_from.family_id <> v_card.family_id
     OR NOT (v_from.account_type = 'ASSET' AND v_from.subtype IN ('CASH', 'BANK', 'MFS')) THEN
    RAISE EXCEPTION 'INVALID_ACCOUNT_PAIRING: Pay from a cash, bank or MFS account of this family';
  END IF;
  IF v_from.is_archived THEN
    RAISE EXCEPTION 'ACCOUNT_ARCHIVED: Account is archived';
  END IF;

  SELECT * INTO v_acc FROM public.accounts WHERE id = v_card.account_id FOR UPDATE;

  IF v_interest > 0 THEN
    IF p_interest_account_id IS NULL THEN
      RAISE EXCEPTION 'INVALID_INPUT: An expense category is required for interest / fees';
    END IF;
    SELECT * INTO v_int_acc FROM public.accounts WHERE id = p_interest_account_id;
    IF v_int_acc.id IS NULL OR v_int_acc.family_id <> v_card.family_id
       OR NOT (v_int_acc.account_type = 'EXPENSE' AND v_int_acc.subtype = 'CATEGORY') THEN
      RAISE EXCEPTION 'INVALID_ACCOUNT_PAIRING: Interest account must be an expense category';
    END IF;
  END IF;

  IF v_amount > 0 THEN
    SELECT COALESCE(SUM(jl.credit_paisa - jl.debit_paisa), 0)::bigint
    INTO v_owed
    FROM public.journal_lines AS jl
    JOIN public.journal_entries AS je ON je.id = jl.journal_entry_id
    WHERE jl.account_id = v_card.account_id AND je.status = 'POSTED';
    IF v_amount > v_owed THEN
      RAISE EXCEPTION 'AMOUNT_EXCEEDS_OUTSTANDING: Payment is more than the amount owed on this card';
    END IF;
  END IF;

  PERFORM public._assert_entry_date_unlocked(v_card.family_id, p_entry_date);

  IF v_amount > 0 THEN
    v_kind := 'TRANSFER';
    v_subtype := 'CREDIT_CARD_PAYMENT';
  ELSE
    v_kind := 'EXPENSE';
    v_subtype := NULL;
  END IF;
  v_desc := COALESCE(NULLIF(btrim(p_description, E' \t\r\n'), ''), v_acc.name);

  INSERT INTO public.journal_entries (
    family_id, client_tx_id, entry_date, tx_kind, transfer_subtype, description,
    created_by_member_id, attributed_member_id
  ) VALUES (
    v_card.family_id, p_client_tx_id, p_entry_date, v_kind, v_subtype, v_desc,
    v_caller.id, COALESCE(v_acc.owner_member_id, v_from.owner_member_id, v_caller.id)
  )
  ON CONFLICT (family_id, client_tx_id) DO NOTHING
  RETURNING id INTO v_entry_id;

  IF v_entry_id IS NULL THEN
    SELECT je.id INTO v_existing
    FROM public.journal_entries AS je
    WHERE je.family_id = v_card.family_id AND je.client_tx_id = p_client_tx_id;
    RETURN v_existing;
  END IF;

  IF v_amount > 0 THEN
    INSERT INTO public.journal_lines (journal_entry_id, account_id, debit_paisa, credit_paisa)
    VALUES (v_entry_id, v_card.account_id, v_amount, 0);
  END IF;
  IF v_interest > 0 THEN
    INSERT INTO public.journal_lines (journal_entry_id, account_id, debit_paisa, credit_paisa)
    VALUES (v_entry_id, p_interest_account_id, v_interest, 0);
  END IF;
  INSERT INTO public.journal_lines (journal_entry_id, account_id, debit_paisa, credit_paisa)
  VALUES (v_entry_id, p_from_account_id, 0, v_amount + v_interest);

  RETURN v_entry_id;
END;
$$;

REVOKE ALL ON FUNCTION public.pay_credit_card_bill(
  uuid, uuid, bigint, bigint, uuid, date, uuid, text
) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.pay_credit_card_bill(
  uuid, uuid, bigint, bigint, uuid, date, uuid, text
) TO authenticated;

-- ---------------------------------------------------------------------------
-- delete_credit_card: removes only the settings; the account and ledger stay.
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.delete_credit_card(
  p_card_id uuid
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_card   public.credit_cards;
  v_caller public.family_members;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;

  SELECT * INTO v_card FROM public.credit_cards WHERE id = p_card_id FOR UPDATE;
  IF v_card.id IS NULL THEN
    RAISE EXCEPTION 'CREDIT_CARD_NOT_FOUND: Credit card not found';
  END IF;

  v_caller := public.current_active_member(v_card.family_id);
  IF v_caller.id IS NULL OR v_caller.role IS DISTINCT FROM 'HEAD'::public.member_role THEN
    RAISE EXCEPTION 'FORBIDDEN_HEAD_ONLY: Only active family head can manage credit cards';
  END IF;

  DELETE FROM public.credit_cards WHERE id = v_card.id;
END;
$$;

REVOKE ALL ON FUNCTION public.delete_credit_card(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.delete_credit_card(uuid) TO authenticated;

-- ===== 202612030017_loans.sql =====
-- Loans: settings for LIABILITY (LOAN) accounts (lender, original amount, rate,
-- instalment amount and due day, end date). The ledger side already exists:
-- borrowing is LOAN_BORROW and repayment (with interest as an expense) is
-- LOAN_REPAYMENT, so this migration only stores the loan details.

CREATE TABLE public.loans (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  family_id uuid NOT NULL REFERENCES public.families (id) ON DELETE CASCADE,
  account_id uuid NOT NULL UNIQUE REFERENCES public.accounts (id) ON DELETE CASCADE,
  lender_name text NOT NULL DEFAULT '',
  principal_paisa bigint NOT NULL DEFAULT 0 CHECK (principal_paisa >= 0),
  interest_rate_percent numeric(7, 3) NOT NULL DEFAULT 0 CHECK (interest_rate_percent >= 0),
  installment_paisa bigint NOT NULL DEFAULT 0 CHECK (installment_paisa >= 0),
  due_day smallint NOT NULL DEFAULT 10 CHECK (due_day BETWEEN 1 AND 31),
  start_date date,
  end_date date,
  notes text NOT NULL DEFAULT '',
  created_by_member_id uuid NOT NULL REFERENCES public.family_members (id),
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX idx_loans_family ON public.loans (family_id);

ALTER TABLE public.loans ENABLE ROW LEVEL SECURITY;

CREATE POLICY loans_select_active_member
  ON public.loans
  FOR SELECT
  TO authenticated
  USING (public.current_active_member(family_id) IS NOT NULL);

REVOKE ALL ON public.loans FROM anon;
REVOKE INSERT, UPDATE, DELETE ON public.loans FROM authenticated;

-- save_loan: create (p_loan_id NULL) or edit every setting.
-- Create keys: account_id (link an existing LOAN account) or name + owner_member_id
-- + opening_owed_paisa/opening_date (a loan already running with a balance).
CREATE OR REPLACE FUNCTION public.save_loan(
  p_family_id uuid,
  p_loan_id uuid,
  p_data jsonb,
  p_client_tx_id uuid DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_caller      public.family_members;
  v_existing    public.loans;
  v_account     public.accounts;
  v_account_id  uuid;
  v_owner_id    uuid;
  v_name        text;
  v_lender      text;
  v_principal   bigint;
  v_rate        numeric;
  v_installment bigint;
  v_due         int;
  v_start       date;
  v_end         date;
  v_opening     bigint;
  v_opening_dt  date;
  v_equity_id   uuid;
  v_entry_id    uuid;
  v_loan_id     uuid;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;
  IF p_family_id IS NULL OR p_data IS NULL OR jsonb_typeof(p_data) <> 'object' THEN
    RAISE EXCEPTION 'INVALID_INPUT: p_family_id and p_data object are required';
  END IF;

  v_caller := public.current_active_member(p_family_id);
  IF v_caller.id IS NULL OR v_caller.role IS DISTINCT FROM 'HEAD'::public.member_role THEN
    RAISE EXCEPTION 'FORBIDDEN_HEAD_ONLY: Only active family head can manage loans';
  END IF;

  IF p_loan_id IS NOT NULL THEN
    SELECT * INTO v_existing
    FROM public.loans AS l
    WHERE l.id = p_loan_id AND l.family_id = p_family_id
    FOR UPDATE;
    IF v_existing.id IS NULL THEN
      RAISE EXCEPTION 'LOAN_NOT_FOUND: Loan not found';
    END IF;
  END IF;

  v_lender := COALESCE(btrim(p_data->>'lender_name'), v_existing.lender_name, '');
  v_principal := COALESCE((p_data->>'principal_paisa')::bigint, v_existing.principal_paisa, 0);
  v_rate := COALESCE((p_data->>'interest_rate_percent')::numeric, v_existing.interest_rate_percent, 0);
  v_installment := COALESCE((p_data->>'installment_paisa')::bigint, v_existing.installment_paisa, 0);
  v_due := COALESCE((p_data->>'due_day')::int, v_existing.due_day, 10);
  v_start := CASE WHEN p_data ? 'start_date' THEN NULLIF(p_data->>'start_date', '')::date ELSE v_existing.start_date END;
  v_end := CASE WHEN p_data ? 'end_date' THEN NULLIF(p_data->>'end_date', '')::date ELSE v_existing.end_date END;
  IF v_principal < 0 OR v_rate < 0 OR v_installment < 0 OR v_due NOT BETWEEN 1 AND 31 THEN
    RAISE EXCEPTION 'INVALID_INPUT: amounts must be >= 0 and the due day between 1 and 31';
  END IF;
  IF v_start IS NOT NULL AND v_end IS NOT NULL AND v_end < v_start THEN
    RAISE EXCEPTION 'INVALID_INPUT: end date must not be before the start date';
  END IF;

  IF p_loan_id IS NOT NULL THEN
    v_name := NULLIF(btrim(COALESCE(p_data->>'name', ''), E' \t\r\n'), '');
    IF v_name IS NOT NULL THEN
      UPDATE public.accounts SET name = v_name WHERE id = v_existing.account_id;
    END IF;
    UPDATE public.loans
    SET
      lender_name = v_lender,
      principal_paisa = v_principal,
      interest_rate_percent = v_rate,
      installment_paisa = v_installment,
      due_day = v_due,
      start_date = v_start,
      end_date = v_end,
      notes = COALESCE(p_data->>'notes', notes)
    WHERE id = p_loan_id;
    RETURN p_loan_id;
  END IF;

  v_account_id := NULLIF(p_data->>'account_id', '')::uuid;
  v_owner_id := NULLIF(p_data->>'owner_member_id', '')::uuid;

  IF v_account_id IS NOT NULL THEN
    SELECT * INTO v_account FROM public.accounts WHERE id = v_account_id FOR UPDATE;
    IF v_account.id IS NULL OR v_account.family_id <> p_family_id THEN
      RAISE EXCEPTION 'ACCOUNT_NOT_IN_FAMILY: Account does not belong to this family';
    END IF;
    IF NOT (v_account.account_type = 'LIABILITY' AND v_account.subtype = 'LOAN') THEN
      RAISE EXCEPTION 'INVALID_ACCOUNT_PAIRING: Only a loan account can be linked';
    END IF;
    IF EXISTS (SELECT 1 FROM public.loans AS l WHERE l.account_id = v_account_id) THEN
      RAISE EXCEPTION 'LOAN_ALREADY_LINKED: This account already has loan settings';
    END IF;
  ELSE
    v_name := btrim(COALESCE(p_data->>'name', ''), E' \t\r\n');
    IF v_name = '' THEN
      RAISE EXCEPTION 'INVALID_INPUT: Loan name must be non-blank';
    END IF;
    IF v_owner_id IS NOT NULL AND NOT EXISTS (
      SELECT 1 FROM public.family_members AS fm
      WHERE fm.id = v_owner_id AND fm.family_id = p_family_id
    ) THEN
      RAISE EXCEPTION 'INVALID_OWNER_MEMBER: Owner member does not belong to this family';
    END IF;

    v_opening := COALESCE((p_data->>'opening_owed_paisa')::bigint, 0);
    IF v_opening < 0 THEN
      RAISE EXCEPTION 'INVALID_AMOUNT: Opening amount must be >= 0';
    END IF;
    v_opening_dt := COALESCE(NULLIF(p_data->>'opening_date', '')::date, CURRENT_DATE);

    IF v_opening > 0 THEN
      PERFORM public._assert_entry_date_unlocked(p_family_id, v_opening_dt);
      SELECT a.id INTO v_equity_id
      FROM public.accounts AS a
      WHERE a.family_id = p_family_id
        AND a.account_type = 'EQUITY'
        AND a.subtype = 'SYSTEM_EQUITY'
        AND a.name = 'Opening Balance Equity'
        AND a.is_system = true
      LIMIT 1;
      IF v_equity_id IS NULL THEN
        RAISE EXCEPTION 'SYSTEM_ACCOUNT_NOT_FOUND: Opening Balance Equity account not found for family';
      END IF;
    END IF;

    INSERT INTO public.accounts (family_id, name, account_type, subtype, owner_member_id, is_system)
    VALUES (p_family_id, v_name, 'LIABILITY', 'LOAN', v_owner_id, false)
    RETURNING id INTO v_account_id;

    IF v_opening > 0 THEN
      INSERT INTO public.journal_entries (
        family_id, client_tx_id, entry_date, tx_kind, description,
        created_by_member_id, attributed_member_id
      ) VALUES (
        p_family_id, COALESCE(p_client_tx_id, gen_random_uuid()), v_opening_dt,
        'OPENING_BALANCE', 'Opening balance: ' || v_name, v_caller.id, COALESCE(v_owner_id, v_caller.id)
      )
      RETURNING id INTO v_entry_id;

      INSERT INTO public.journal_lines (journal_entry_id, account_id, debit_paisa, credit_paisa)
      VALUES
        (v_entry_id, v_equity_id, v_opening, 0),
        (v_entry_id, v_account_id, 0, v_opening);
    END IF;
  END IF;

  INSERT INTO public.loans (
    family_id, account_id, lender_name, principal_paisa, interest_rate_percent,
    installment_paisa, due_day, start_date, end_date, notes, created_by_member_id
  ) VALUES (
    p_family_id, v_account_id, v_lender, v_principal, v_rate,
    v_installment, v_due, v_start, v_end, COALESCE(p_data->>'notes', ''), v_caller.id
  )
  RETURNING id INTO v_loan_id;

  RETURN v_loan_id;
END;
$$;

REVOKE ALL ON FUNCTION public.save_loan(uuid, uuid, jsonb, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.save_loan(uuid, uuid, jsonb, uuid) TO authenticated;

-- delete_loan: removes only the settings; the account and ledger stay.
CREATE OR REPLACE FUNCTION public.delete_loan(
  p_loan_id uuid
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_loan   public.loans;
  v_caller public.family_members;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;

  SELECT * INTO v_loan FROM public.loans WHERE id = p_loan_id FOR UPDATE;
  IF v_loan.id IS NULL THEN
    RAISE EXCEPTION 'LOAN_NOT_FOUND: Loan not found';
  END IF;

  v_caller := public.current_active_member(v_loan.family_id);
  IF v_caller.id IS NULL OR v_caller.role IS DISTINCT FROM 'HEAD'::public.member_role THEN
    RAISE EXCEPTION 'FORBIDDEN_HEAD_ONLY: Only active family head can manage loans';
  END IF;

  DELETE FROM public.loans WHERE id = v_loan.id;
END;
$$;

REVOKE ALL ON FUNCTION public.delete_loan(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.delete_loan(uuid) TO authenticated;

-- ===== 202612030018_period_reports.sql =====

-- Period reports: the same report as get_monthly_report (P&L for a date
-- range, balance sheet at its end, per-member summary, trend) for any
-- DAY / WEEK / MONTH / YEAR range. The trend has the 6 periods of the same
-- kind that end with the requested one.

CREATE OR REPLACE FUNCTION public.get_period_report(
  p_family_id uuid,
  p_period text,
  p_start date,
  p_end date
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_caller                      public.family_members;
  v_step                        interval;
  v_label_format                text;
  v_month_start                 date;
  v_month_end                   date;
  v_prev_month_end              date;
  v_is_locked                   boolean := false;
  v_month_income_paisa          bigint := 0;
  v_month_expense_paisa         bigint := 0;
  v_month_surplus_paisa         bigint := 0;
  v_prev_net_worth_paisa        bigint := 0;
  v_end_total_assets_paisa      bigint := 0;
  v_end_total_liabilities_paisa bigint := 0;
  v_end_total_equity_paisa      bigint := 0;
  v_end_net_worth_paisa         bigint := 0;
  v_is_balanced                 boolean := true;
  v_income_by_category          jsonb;
  v_spent_expense_categories    jsonb;
  v_unspent_expense_categories  jsonb;
  v_member_summary              jsonb;
  v_balance_sheet_accounts      jsonb;
  v_six_month_trend             jsonb;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;

  IF p_family_id IS NULL THEN
    RAISE EXCEPTION 'INVALID_INPUT: p_family_id is required';
  END IF;

  v_caller := public.current_active_member(p_family_id);
  IF v_caller.id IS NULL THEN
    RAISE EXCEPTION 'FORBIDDEN_NOT_MEMBER: User is not an active member of this family';
  END IF;

  IF p_period IS NULL OR p_period NOT IN ('DAY', 'WEEK', 'MONTH', 'YEAR') THEN
    RAISE EXCEPTION 'INVALID_PERIOD: period must be DAY, WEEK, MONTH or YEAR';
  END IF;

  IF p_start IS NULL OR p_end IS NULL OR p_end < p_start
    OR p_end - p_start > 366 THEN
    RAISE EXCEPTION 'INVALID_RANGE: start/end are required, end >= start, at most one year';
  END IF;

  v_month_start    := p_start;
  v_month_end      := p_end;
  v_prev_month_end := (p_start - interval '1 day')::date;
  v_step := CASE p_period
    WHEN 'DAY' THEN interval '1 day'
    WHEN 'WEEK' THEN interval '7 days'
    WHEN 'MONTH' THEN interval '1 month'
    ELSE interval '1 year'
  END;
  v_label_format := CASE p_period
    WHEN 'MONTH' THEN 'YYYY-MM'
    WHEN 'YEAR' THEN 'YYYY'
    ELSE 'YYYY-MM-DD'
  END;

  -- A month range is locked when that month is locked; other ranges are
  -- reported as open.
  IF p_period = 'MONTH' THEN
    SELECT EXISTS (
      SELECT 1
      FROM public.monthly_locks AS ml
      WHERE ml.family_id = p_family_id
        AND ml.year_month = to_char(p_start, 'YYYY-MM')
    )
    INTO v_is_locked;
  END IF;

  -- Monthly P&L and cumulative Balance Sheet totals (Assets, Liabilities, Equity + Retained Earnings).
  SELECT
    COALESCE(SUM(
      CASE
        WHEN a.account_type = 'INCOME'
         AND je.entry_date BETWEEN v_month_start AND v_month_end
        THEN jl.credit_paisa - jl.debit_paisa
        ELSE 0
      END
    ), 0)::bigint,
    COALESCE(SUM(
      CASE
        WHEN a.account_type = 'EXPENSE'
         AND je.entry_date BETWEEN v_month_start AND v_month_end
        THEN jl.debit_paisa - jl.credit_paisa
        ELSE 0
      END
    ), 0)::bigint,
    (
      COALESCE(SUM(
        CASE
          WHEN a.account_type = 'ASSET' AND je.entry_date <= v_prev_month_end
          THEN jl.debit_paisa - jl.credit_paisa
          ELSE 0
        END
      ), 0)
      - COALESCE(SUM(
        CASE
          WHEN a.account_type = 'LIABILITY' AND je.entry_date <= v_prev_month_end
          THEN jl.credit_paisa - jl.debit_paisa
          ELSE 0
        END
      ), 0)
    )::bigint,
    COALESCE(SUM(
      CASE
        WHEN a.account_type = 'ASSET'
        THEN jl.debit_paisa - jl.credit_paisa
        ELSE 0
      END
    ), 0)::bigint,
    COALESCE(SUM(
      CASE
        WHEN a.account_type = 'LIABILITY'
        THEN jl.credit_paisa - jl.debit_paisa
        ELSE 0
      END
    ), 0)::bigint,
    (
      COALESCE(SUM(
        CASE
          WHEN a.account_type = 'EQUITY'
          THEN jl.credit_paisa - jl.debit_paisa
          ELSE 0
        END
      ), 0)
      + COALESCE(SUM(
        CASE
          WHEN a.account_type = 'INCOME'
          THEN jl.credit_paisa - jl.debit_paisa
          ELSE 0
        END
      ), 0)
      - COALESCE(SUM(
        CASE
          WHEN a.account_type = 'EXPENSE'
          THEN jl.debit_paisa - jl.credit_paisa
          ELSE 0
        END
      ), 0)
    )::bigint
  INTO
    v_month_income_paisa,
    v_month_expense_paisa,
    v_prev_net_worth_paisa,
    v_end_total_assets_paisa,
    v_end_total_liabilities_paisa,
    v_end_total_equity_paisa
  FROM public.journal_lines AS jl
  JOIN public.journal_entries AS je
    ON je.id = jl.journal_entry_id
  JOIN public.accounts AS a
    ON a.id = jl.account_id
  WHERE je.family_id = p_family_id
    AND je.status = 'POSTED'
    AND je.entry_date <= v_month_end;

  v_month_surplus_paisa := v_month_income_paisa - v_month_expense_paisa;
  v_end_net_worth_paisa := v_end_total_assets_paisa - v_end_total_liabilities_paisa;
  v_is_balanced         := (v_end_total_assets_paisa = (v_end_total_liabilities_paisa + v_end_total_equity_paisa));

  -- Income categories with net income > 0 in the selected month.
  SELECT COALESCE(
    jsonb_agg(
      jsonb_build_object(
        'account_id', cat.account_id,
        'name', cat.name,
        'amount_paisa', cat.amount_paisa
      )
      ORDER BY cat.amount_paisa DESC, cat.name ASC
    ),
    '[]'::jsonb
  )
  INTO v_income_by_category
  FROM (
    SELECT
      a.id AS account_id,
      a.name,
      COALESCE(SUM(jl.credit_paisa - jl.debit_paisa), 0)::bigint AS amount_paisa
    FROM public.journal_lines AS jl
    JOIN public.journal_entries AS je
      ON je.id = jl.journal_entry_id
    JOIN public.accounts AS a
      ON a.id = jl.account_id
    WHERE je.family_id = p_family_id
      AND je.status = 'POSTED'
      AND je.entry_date BETWEEN v_month_start AND v_month_end
      AND a.family_id = p_family_id
      AND a.account_type = 'INCOME'
    GROUP BY a.id, a.name
    HAVING COALESCE(SUM(jl.credit_paisa - jl.debit_paisa), 0) > 0
  ) AS cat;

  -- Expense categories with net spend > 0 in the selected month.
  SELECT COALESCE(
    jsonb_agg(
      jsonb_build_object(
        'account_id', cat.account_id,
        'name', cat.name,
        'amount_paisa', cat.amount_paisa
      )
      ORDER BY cat.amount_paisa DESC, cat.name ASC
    ),
    '[]'::jsonb
  )
  INTO v_spent_expense_categories
  FROM (
    SELECT
      a.id AS account_id,
      a.name,
      COALESCE(SUM(jl.debit_paisa - jl.credit_paisa), 0)::bigint AS amount_paisa
    FROM public.journal_lines AS jl
    JOIN public.journal_entries AS je
      ON je.id = jl.journal_entry_id
    JOIN public.accounts AS a
      ON a.id = jl.account_id
    WHERE je.family_id = p_family_id
      AND je.status = 'POSTED'
      AND je.entry_date BETWEEN v_month_start AND v_month_end
      AND a.family_id = p_family_id
      AND a.account_type = 'EXPENSE'
    GROUP BY a.id, a.name
    HAVING COALESCE(SUM(jl.debit_paisa - jl.credit_paisa), 0) > 0
  ) AS cat;

  -- Active EXPENSE categories with 0 net spend in the selected month.
  WITH month_expense_by_cat AS (
    SELECT
      jl.account_id,
      COALESCE(SUM(jl.debit_paisa - jl.credit_paisa), 0)::bigint AS amount_paisa
    FROM public.journal_lines AS jl
    JOIN public.journal_entries AS je
      ON je.id = jl.journal_entry_id
    JOIN public.accounts AS a
      ON a.id = jl.account_id
    WHERE je.family_id = p_family_id
      AND je.status = 'POSTED'
      AND je.entry_date BETWEEN v_month_start AND v_month_end
      AND a.family_id = p_family_id
      AND a.account_type = 'EXPENSE'
    GROUP BY jl.account_id
  )
  SELECT COALESCE(
    jsonb_agg(
      jsonb_build_object(
        'account_id', a.id,
        'name', a.name
      )
      ORDER BY a.sort_order ASC, a.name ASC
    ),
    '[]'::jsonb
  )
  INTO v_unspent_expense_categories
  FROM public.accounts AS a
  LEFT JOIN month_expense_by_cat AS me
    ON me.account_id = a.id
  WHERE a.family_id = p_family_id
    AND a.account_type = 'EXPENSE'
    AND a.is_archived = false
    AND COALESCE(me.amount_paisa, 0) = 0;

  -- Per-member summary: income/expense by attributed_member_id; MEMBER_TRANSFER kept separate.
  WITH attributed_totals AS (
    SELECT
      je.attributed_member_id AS member_id,
      COALESCE(SUM(
        CASE WHEN a.account_type = 'INCOME' THEN jl.credit_paisa - jl.debit_paisa ELSE 0 END
      ), 0)::bigint AS income_paisa,
      COALESCE(SUM(
        CASE WHEN a.account_type = 'EXPENSE' THEN jl.debit_paisa - jl.credit_paisa ELSE 0 END
      ), 0)::bigint AS expense_paisa
    FROM public.journal_entries AS je
    JOIN public.journal_lines AS jl
      ON jl.journal_entry_id = je.id
    JOIN public.accounts AS a
      ON a.id = jl.account_id
    WHERE je.family_id = p_family_id
      AND je.status = 'POSTED'
      AND je.entry_date BETWEEN v_month_start AND v_month_end
      AND a.account_type IN ('INCOME', 'EXPENSE')
    GROUP BY je.attributed_member_id
  ),
  transfer_totals AS (
    SELECT
      a.owner_member_id AS member_id,
      COALESCE(SUM(jl.credit_paisa), 0)::bigint AS sent_paisa,
      COALESCE(SUM(jl.debit_paisa), 0)::bigint AS received_paisa
    FROM public.journal_entries AS je
    JOIN public.journal_lines AS jl
      ON jl.journal_entry_id = je.id
    JOIN public.accounts AS a
      ON a.id = jl.account_id
    WHERE je.family_id = p_family_id
      AND je.status = 'POSTED'
      AND je.entry_date BETWEEN v_month_start AND v_month_end
      AND je.tx_kind = 'TRANSFER'
      AND je.transfer_subtype = 'MEMBER_TRANSFER'
      AND a.owner_member_id IS NOT NULL
    GROUP BY a.owner_member_id
  )
  SELECT COALESCE(
    jsonb_agg(
      jsonb_build_object(
        'member_id', m.id,
        'display_name', m.display_name,
        'is_active', m.is_active,
        'income_paisa', COALESCE(attr.income_paisa, 0)::bigint,
        'expense_paisa', COALESCE(attr.expense_paisa, 0)::bigint,
        'internal_transfer_sent_paisa', COALESCE(tt.sent_paisa, 0)::bigint,
        'internal_transfer_received_paisa', COALESCE(tt.received_paisa, 0)::bigint
      )
      ORDER BY (m.role = 'HEAD') DESC, m.is_active DESC, m.joined_at ASC, m.display_name ASC
    ),
    '[]'::jsonb
  )
  INTO v_member_summary
  FROM public.family_members AS m
  LEFT JOIN attributed_totals AS attr
    ON attr.member_id = m.id
  LEFT JOIN transfer_totals AS tt
    ON tt.member_id = m.id
  WHERE m.family_id = p_family_id
    AND (
      m.is_active = true
      OR COALESCE(attr.income_paisa, 0) <> 0
      OR COALESCE(attr.expense_paisa, 0) <> 0
      OR COALESCE(tt.sent_paisa, 0) <> 0
      OR COALESCE(tt.received_paisa, 0) <> 0
    );

  -- Balance sheet accounts as of v_month_end (preserving inactive-member / archived non-zero balances).
  WITH account_balances AS (
    SELECT
      jl.account_id,
      COALESCE(SUM(
        CASE
          WHEN a.account_type = 'ASSET' THEN jl.debit_paisa - jl.credit_paisa
          ELSE jl.credit_paisa - jl.debit_paisa
        END
      ), 0)::bigint AS balance_paisa
    FROM public.journal_lines AS jl
    JOIN public.journal_entries AS je
      ON je.id = jl.journal_entry_id
    JOIN public.accounts AS a
      ON a.id = jl.account_id
    WHERE je.family_id = p_family_id
      AND je.status = 'POSTED'
      AND je.entry_date <= v_month_end
      AND a.family_id = p_family_id
      AND a.account_type IN ('ASSET', 'LIABILITY')
    GROUP BY jl.account_id
  )
  SELECT COALESCE(
    jsonb_agg(
      jsonb_build_object(
        'id', a.id,
        'name', a.name,
        'account_type', a.account_type,
        'subtype', a.subtype,
        'owner_member_id', a.owner_member_id,
        'owner_display_name', fm.display_name,
        'owner_is_active', COALESCE(fm.is_active, true),
        'balance_paisa', COALESCE(ab.balance_paisa, 0)::bigint
      )
      ORDER BY a.account_type ASC, a.subtype ASC, a.sort_order ASC, a.name ASC
    ),
    '[]'::jsonb
  )
  INTO v_balance_sheet_accounts
  FROM public.accounts AS a
  LEFT JOIN account_balances AS ab
    ON ab.account_id = a.id
  LEFT JOIN public.family_members AS fm
    ON fm.id = a.owner_member_id
  WHERE a.family_id = p_family_id
    AND a.account_type IN ('ASSET', 'LIABILITY')
    AND (
      (a.is_archived = false AND COALESCE(fm.is_active, true) = true)
      OR COALESCE(ab.balance_paisa, 0) <> 0
    );

  -- 6 consecutive periods of the same kind ending with the requested one.
  WITH buckets AS (
    SELECT
      gs::date AS b_start,
      (gs + v_step - interval '1 day')::date AS b_end
    FROM generate_series(
      (p_start - v_step * 5)::timestamp,
      p_start::timestamp,
      v_step
    ) AS gs
  ),
  lines AS (
    SELECT je.entry_date, a.account_type, jl.debit_paisa, jl.credit_paisa
    FROM public.journal_lines AS jl
    JOIN public.journal_entries AS je
      ON je.id = jl.journal_entry_id
    JOIN public.accounts AS a
      ON a.id = jl.account_id
    WHERE je.family_id = p_family_id
      AND je.status = 'POSTED'
      AND je.entry_date <= v_month_end
  )
  SELECT COALESCE(
    jsonb_agg(
      jsonb_build_object(
        'year_month', to_char(t.b_start, v_label_format),
        'income_paisa', t.income_paisa,
        'expense_paisa', t.expense_paisa,
        'net_worth_paisa', t.net_worth_paisa
      )
      ORDER BY t.b_start ASC
    ),
    '[]'::jsonb
  )
  INTO v_six_month_trend
  FROM (
    SELECT
      b.b_start,
      COALESCE(SUM(CASE WHEN l.account_type = 'INCOME' AND l.entry_date BETWEEN b.b_start AND b.b_end
        THEN l.credit_paisa - l.debit_paisa ELSE 0 END), 0)::bigint AS income_paisa,
      COALESCE(SUM(CASE WHEN l.account_type = 'EXPENSE' AND l.entry_date BETWEEN b.b_start AND b.b_end
        THEN l.debit_paisa - l.credit_paisa ELSE 0 END), 0)::bigint AS expense_paisa,
      COALESCE(SUM(CASE
        WHEN l.account_type = 'ASSET' AND l.entry_date <= b.b_end THEN l.debit_paisa - l.credit_paisa
        WHEN l.account_type = 'LIABILITY' AND l.entry_date <= b.b_end THEN l.debit_paisa - l.credit_paisa
        ELSE 0 END), 0)::bigint AS net_worth_paisa
    FROM buckets AS b
    LEFT JOIN lines AS l
      ON l.entry_date <= b.b_end
    GROUP BY b.b_start
  ) AS t;

  RETURN jsonb_build_object(
    'year_month', to_char(p_start, 'YYYY-MM'),
    'period', p_period,
    'period_start', to_char(p_start, 'YYYY-MM-DD'),
    'period_end', to_char(p_end, 'YYYY-MM-DD'),
    'is_locked', v_is_locked,
    'month_income_paisa', v_month_income_paisa,
    'month_expense_paisa', v_month_expense_paisa,
    'month_surplus_paisa', v_month_surplus_paisa,
    'prev_net_worth_paisa', v_prev_net_worth_paisa,
    'end_total_assets_paisa', v_end_total_assets_paisa,
    'end_total_liabilities_paisa', v_end_total_liabilities_paisa,
    'end_total_equity_paisa', v_end_total_equity_paisa,
    'end_net_worth_paisa', v_end_net_worth_paisa,
    'is_balanced', v_is_balanced,
    'income_by_category', v_income_by_category,
    'spent_expense_categories', v_spent_expense_categories,
    'unspent_expense_categories', v_unspent_expense_categories,
    'member_summary', v_member_summary,
    'balance_sheet_accounts', v_balance_sheet_accounts,
    'six_month_trend', v_six_month_trend
  );
END;
$$;


REVOKE ALL ON FUNCTION public.get_period_report(uuid, text, date, date) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_period_report(uuid, text, date, date) TO authenticated;


-- === 202612030019_admin_control_and_push.sql ===

-- Super Admin Remote Control, User Access Governance & Push Notification Infrastructure

CREATE TABLE IF NOT EXISTS public.app_admins (
  email TEXT PRIMARY KEY,
  user_id UUID REFERENCES auth.users(id) ON DELETE SET NULL,
  role TEXT NOT NULL DEFAULT 'SUPER_ADMIN' CHECK (role IN ('SUPER_ADMIN', 'SUPPORT')),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

INSERT INTO public.app_admins (email, role)
VALUES ('rokibul.raj@gmail.com', 'SUPER_ADMIN')
ON CONFLICT (email) DO NOTHING;

UPDATE public.app_admins AS a
SET user_id = u.id
FROM auth.users AS u
WHERE lower(a.email) = lower(u.email)
  AND a.user_id IS NULL;

CREATE OR REPLACE FUNCTION public.is_app_admin()
RETURNS BOOLEAN
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth
AS $$
DECLARE
  v_uid UUID := auth.uid();
  v_email TEXT := lower(COALESCE(auth.jwt()->>'email', ''));
BEGIN
  IF v_uid IS NULL AND v_email = '' THEN
    RETURN false;
  END IF;

  RETURN EXISTS (
    SELECT 1
    FROM public.app_admins AS a
    WHERE (v_uid IS NOT NULL AND a.user_id = v_uid)
       OR (v_email <> '' AND lower(a.email) = v_email)
  );
END;
$$;

REVOKE ALL ON FUNCTION public.is_app_admin() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.is_app_admin() TO anon, authenticated;

CREATE TABLE IF NOT EXISTS public.app_remote_config (
  id SMALLINT PRIMARY KEY DEFAULT 1 CHECK (id = 1),
  maintenance_mode BOOLEAN NOT NULL DEFAULT false,
  maintenance_title_en TEXT NOT NULL DEFAULT 'Scheduled Maintenance',
  maintenance_title_bn TEXT NOT NULL DEFAULT 'সাময়িক রক্ষণাবেক্ষণ চলছে',
  maintenance_message_en TEXT NOT NULL DEFAULT 'We are upgrading Family Finance. Please check back shortly.',
  maintenance_message_bn TEXT NOT NULL DEFAULT 'অ্যাপসটি আপগ্রেড করা হচ্ছে। অনুগ্রহ করে কিছুক্ষণ পর আবার চেষ্টা করুন।',
  min_supported_build INT NOT NULL DEFAULT 1,
  latest_version_name TEXT NOT NULL DEFAULT '1.0.2',
  latest_build_number INT NOT NULL DEFAULT 3,
  update_url TEXT NOT NULL DEFAULT 'https://gofile.io/d/rfrrvRpS',
  announcement_enabled BOOLEAN NOT NULL DEFAULT false,
  announcement_title_en TEXT NOT NULL DEFAULT '',
  announcement_title_bn TEXT NOT NULL DEFAULT '',
  announcement_body_en TEXT NOT NULL DEFAULT '',
  announcement_body_bn TEXT NOT NULL DEFAULT '',
  announcement_type TEXT NOT NULL DEFAULT 'INFO' CHECK (announcement_type IN ('INFO', 'SUCCESS', 'WARNING')),
  feature_flags JSONB NOT NULL DEFAULT '{"investments":true,"credit_cards":true,"loans":true,"reconciliation":true,"planning":true,"reports_pdf":true}'::jsonb,
  web_push_vapid_key TEXT NOT NULL DEFAULT '',
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_by UUID REFERENCES auth.users(id)
);

INSERT INTO public.app_remote_config (id)
VALUES (1)
ON CONFLICT (id) DO NOTHING;

CREATE TABLE IF NOT EXISTS public.user_access_controls (
  user_id UUID PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
  is_suspended BOOLEAN NOT NULL DEFAULT false,
  suspend_reason TEXT,
  plan_tier TEXT NOT NULL DEFAULT 'FREE' CHECK (plan_tier IN ('FREE', 'PRO', 'LIFETIME')),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_by UUID REFERENCES auth.users(id)
);

CREATE TABLE IF NOT EXISTS public.device_push_tokens (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  family_id UUID REFERENCES public.families(id) ON DELETE SET NULL,
  token TEXT NOT NULL UNIQUE,
  platform TEXT NOT NULL CHECK (platform IN ('android', 'ios', 'web')),
  device_label TEXT,
  is_active BOOLEAN NOT NULL DEFAULT true,
  last_seen_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_device_push_tokens_user_active
  ON public.device_push_tokens (user_id, is_active);

CREATE INDEX IF NOT EXISTS idx_device_push_tokens_family_active
  ON public.device_push_tokens (family_id, is_active);

CREATE TABLE IF NOT EXISTS public.app_notifications (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  title TEXT NOT NULL,
  body TEXT NOT NULL,
  category TEXT NOT NULL DEFAULT 'ANNOUNCEMENT'
    CHECK (category IN ('ANNOUNCEMENT', 'UPDATE', 'REMINDER', 'FAMILY_ACTIVITY', 'ALERT')),
  target_type TEXT NOT NULL DEFAULT 'ALL' CHECK (target_type IN ('ALL', 'FAMILY', 'USER')),
  target_id UUID,
  action_route TEXT,
  push_sent_count INT NOT NULL DEFAULT 0,
  push_failed_count INT NOT NULL DEFAULT 0,
  created_by UUID REFERENCES auth.users(id),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_app_notifications_created_at
  ON public.app_notifications (created_at DESC);

CREATE TABLE IF NOT EXISTS public.user_notification_reads (
  notification_id UUID NOT NULL REFERENCES public.app_notifications(id) ON DELETE CASCADE,
  user_id UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  read_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  PRIMARY KEY (notification_id, user_id)
);

-- Enable RLS across all control & push tables
ALTER TABLE public.app_admins ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.app_remote_config ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.user_access_controls ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.device_push_tokens ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.app_notifications ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.user_notification_reads ENABLE ROW LEVEL SECURITY;

-- app_admins policies
DROP POLICY IF EXISTS app_admins_select_self_or_admin ON public.app_admins;
CREATE POLICY app_admins_select_self_or_admin
  ON public.app_admins FOR SELECT TO authenticated
  USING (
    public.is_app_admin()
    OR lower(email) = lower(COALESCE(auth.jwt()->>'email', ''))
    OR user_id = auth.uid()
  );

-- app_remote_config policies
DROP POLICY IF EXISTS app_remote_config_read_all ON public.app_remote_config;
CREATE POLICY app_remote_config_read_all
  ON public.app_remote_config FOR SELECT TO anon, authenticated
  USING (true);

DROP POLICY IF EXISTS app_remote_config_admin_write ON public.app_remote_config;
CREATE POLICY app_remote_config_admin_write
  ON public.app_remote_config FOR ALL TO authenticated
  USING (public.is_app_admin())
  WITH CHECK (public.is_app_admin());

-- user_access_controls policies
DROP POLICY IF EXISTS user_access_controls_select_own_or_admin ON public.user_access_controls;
CREATE POLICY user_access_controls_select_own_or_admin
  ON public.user_access_controls FOR SELECT TO authenticated
  USING (user_id = auth.uid() OR public.is_app_admin());

DROP POLICY IF EXISTS user_access_controls_admin_write ON public.user_access_controls;
CREATE POLICY user_access_controls_admin_write
  ON public.user_access_controls FOR ALL TO authenticated
  USING (public.is_app_admin())
  WITH CHECK (public.is_app_admin());

-- device_push_tokens policies
DROP POLICY IF EXISTS device_push_tokens_own_crud ON public.device_push_tokens;
CREATE POLICY device_push_tokens_own_crud
  ON public.device_push_tokens FOR ALL TO authenticated
  USING (user_id = auth.uid() OR public.is_app_admin())
  WITH CHECK (user_id = auth.uid() OR public.is_app_admin());

-- app_notifications policies
DROP POLICY IF EXISTS app_notifications_select_visible ON public.app_notifications;
CREATE POLICY app_notifications_select_visible
  ON public.app_notifications FOR SELECT TO authenticated
  USING (
    public.is_app_admin()
    OR target_type = 'ALL'
    OR (target_type = 'USER' AND target_id = auth.uid())
    OR (
      target_type = 'FAMILY'
      AND EXISTS (
        SELECT 1
        FROM public.family_members AS fm
        WHERE fm.family_id = app_notifications.target_id
          AND fm.user_id = auth.uid()
          AND fm.is_active = true
      )
    )
  );

DROP POLICY IF EXISTS app_notifications_admin_write ON public.app_notifications;
CREATE POLICY app_notifications_admin_write
  ON public.app_notifications FOR ALL TO authenticated
  USING (public.is_app_admin())
  WITH CHECK (public.is_app_admin());

-- user_notification_reads policies
DROP POLICY IF EXISTS user_notification_reads_own ON public.user_notification_reads;
CREATE POLICY user_notification_reads_own
  ON public.user_notification_reads FOR ALL TO authenticated
  USING (user_id = auth.uid() OR public.is_app_admin())
  WITH CHECK (user_id = auth.uid() OR public.is_app_admin());

-- Enable Realtime safely for remote config and notifications
DO $$
BEGIN
  ALTER PUBLICATION supabase_realtime ADD TABLE public.app_remote_config;
EXCEPTION
  WHEN duplicate_object OR undefined_object THEN NULL;
END $$;

DO $$
BEGIN
  ALTER PUBLICATION supabase_realtime ADD TABLE public.app_notifications;
EXCEPTION
  WHEN duplicate_object OR undefined_object THEN NULL;
END $$;

-- 1) Public/User App Control State
CREATE OR REPLACE FUNCTION public.get_app_control_state()
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth
AS $$
DECLARE
  v_uid UUID := auth.uid();
  v_config public.app_remote_config;
  v_access public.user_access_controls;
  v_is_admin BOOLEAN := public.is_app_admin();
  v_unread INT := 0;
BEGIN
  SELECT * INTO v_config FROM public.app_remote_config WHERE id = 1;
  IF NOT FOUND THEN
    INSERT INTO public.app_remote_config (id) VALUES (1)
    ON CONFLICT (id) DO NOTHING;
    SELECT * INTO v_config FROM public.app_remote_config WHERE id = 1;
  END IF;

  IF v_uid IS NOT NULL THEN
    SELECT * INTO v_access
    FROM public.user_access_controls
    WHERE user_id = v_uid;

    SELECT count(*)::INT INTO v_unread
    FROM public.app_notifications AS n
    WHERE (
      n.target_type = 'ALL'
      OR (n.target_type = 'USER' AND n.target_id = v_uid)
      OR (
        n.target_type = 'FAMILY'
        AND EXISTS (
          SELECT 1
          FROM public.family_members AS fm
          WHERE fm.family_id = n.target_id
            AND fm.user_id = v_uid
            AND fm.is_active = true
        )
      )
    )
    AND NOT EXISTS (
      SELECT 1
      FROM public.user_notification_reads AS r
      WHERE r.notification_id = n.id
        AND r.user_id = v_uid
    );
  END IF;

  RETURN jsonb_build_object(
    'config', to_jsonb(v_config),
    'is_admin', v_is_admin,
    'user_access', jsonb_build_object(
      'is_suspended', COALESCE(v_access.is_suspended, false),
      'suspend_reason', v_access.suspend_reason,
      'plan_tier', COALESCE(v_access.plan_tier, 'FREE')
    ),
    'unread_notifications_count', COALESCE(v_unread, 0)
  );
END;
$$;

REVOKE ALL ON FUNCTION public.get_app_control_state() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_app_control_state() TO anon, authenticated;

-- 2) Register device FCM token
CREATE OR REPLACE FUNCTION public.register_push_token(
  p_token TEXT,
  p_platform TEXT,
  p_device_label TEXT DEFAULT NULL
)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth
AS $$
DECLARE
  v_uid UUID := auth.uid();
  v_family_id UUID;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;
  IF p_token IS NULL OR trim(p_token) = '' THEN
    RAISE EXCEPTION 'INVALID_INPUT: p_token is required';
  END IF;
  IF p_platform NOT IN ('android', 'ios', 'web') THEN
    RAISE EXCEPTION 'INVALID_INPUT: Invalid platform %', p_platform;
  END IF;

  SELECT fm.family_id INTO v_family_id
  FROM public.family_members AS fm
  WHERE fm.user_id = v_uid AND fm.is_active = true
  LIMIT 1;

  INSERT INTO public.device_push_tokens (
    user_id, family_id, token, platform, device_label, is_active, last_seen_at
  )
  VALUES (
    v_uid, v_family_id, trim(p_token), p_platform, NULLIF(trim(COALESCE(p_device_label, '')), ''), true, now()
  )
  ON CONFLICT (token) DO UPDATE
  SET user_id = EXCLUDED.user_id,
      family_id = EXCLUDED.family_id,
      platform = EXCLUDED.platform,
      device_label = COALESCE(EXCLUDED.device_label, public.device_push_tokens.device_label),
      is_active = true,
      last_seen_at = now();
END;
$$;

REVOKE ALL ON FUNCTION public.register_push_token(TEXT, TEXT, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.register_push_token(TEXT, TEXT, TEXT) TO authenticated;

-- 3) Unregister device FCM token (e.g. sign out or toggle off)
CREATE OR REPLACE FUNCTION public.unregister_push_token(p_token TEXT)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth
AS $$
DECLARE
  v_uid UUID := auth.uid();
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;
  IF p_token IS NULL OR trim(p_token) = '' THEN
    RETURN;
  END IF;

  UPDATE public.device_push_tokens
  SET is_active = false,
      last_seen_at = now()
  WHERE token = trim(p_token)
    AND (user_id = v_uid OR public.is_app_admin());
END;
$$;

REVOKE ALL ON FUNCTION public.unregister_push_token(TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.unregister_push_token(TEXT) TO authenticated;

-- 4) List current user's notifications
CREATE OR REPLACE FUNCTION public.list_my_notifications(p_limit INT DEFAULT 50)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth
AS $$
DECLARE
  v_uid UUID := auth.uid();
  v_limit INT := LEAST(GREATEST(COALESCE(p_limit, 50), 1), 200);
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;

  RETURN COALESCE(
    (
      SELECT jsonb_agg(row_to_json(t))
      FROM (
        SELECT
          n.id,
          n.title,
          n.body,
          n.category,
          n.target_type,
          n.target_id,
          n.action_route,
          n.created_at,
          (r.notification_id IS NOT NULL) AS is_read
        FROM public.app_notifications AS n
        LEFT JOIN public.user_notification_reads AS r
          ON r.notification_id = n.id AND r.user_id = v_uid
        WHERE n.target_type = 'ALL'
           OR (n.target_type = 'USER' AND n.target_id = v_uid)
           OR (
             n.target_type = 'FAMILY'
             AND EXISTS (
               SELECT 1
               FROM public.family_members AS fm
               WHERE fm.family_id = n.target_id
                 AND fm.user_id = v_uid
                 AND fm.is_active = true
             )
           )
        ORDER BY n.created_at DESC
        LIMIT v_limit
      ) AS t
    ),
    '[]'::jsonb
  );
END;
$$;

REVOKE ALL ON FUNCTION public.list_my_notifications(INT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.list_my_notifications(INT) TO authenticated;

-- 5) Mark single or all notifications read
CREATE OR REPLACE FUNCTION public.mark_notification_read(p_notification_id UUID DEFAULT NULL)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth
AS $$
DECLARE
  v_uid UUID := auth.uid();
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;

  IF p_notification_id IS NOT NULL THEN
    INSERT INTO public.user_notification_reads (notification_id, user_id)
    SELECT n.id, v_uid
    FROM public.app_notifications AS n
    WHERE n.id = p_notification_id
      AND (
        n.target_type = 'ALL'
        OR (n.target_type = 'USER' AND n.target_id = v_uid)
        OR (
          n.target_type = 'FAMILY'
          AND EXISTS (
            SELECT 1
            FROM public.family_members AS fm
            WHERE fm.family_id = n.target_id
              AND fm.user_id = v_uid
              AND fm.is_active = true
          )
        )
      )
    ON CONFLICT (notification_id, user_id) DO NOTHING;
  ELSE
    INSERT INTO public.user_notification_reads (notification_id, user_id)
    SELECT n.id, v_uid
    FROM public.app_notifications AS n
    WHERE (
      n.target_type = 'ALL'
      OR (n.target_type = 'USER' AND n.target_id = v_uid)
      OR (
        n.target_type = 'FAMILY'
        AND EXISTS (
          SELECT 1
          FROM public.family_members AS fm
          WHERE fm.family_id = n.target_id
            AND fm.user_id = v_uid
            AND fm.is_active = true
        )
      )
    )
    ON CONFLICT (notification_id, user_id) DO NOTHING;
  END IF;
END;
$$;

REVOKE ALL ON FUNCTION public.mark_notification_read(UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.mark_notification_read(UUID) TO authenticated;

-- 6) Super Admin: update remote config singleton
CREATE OR REPLACE FUNCTION public.admin_update_remote_config(p_patch JSONB)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth
AS $$
DECLARE
  v_uid UUID := auth.uid();
  v_row public.app_remote_config;
BEGIN
  IF NOT public.is_app_admin() THEN
    RAISE EXCEPTION 'FORBIDDEN_ADMIN_ONLY: Super admin access required';
  END IF;

  INSERT INTO public.app_remote_config (id) VALUES (1) ON CONFLICT (id) DO NOTHING;

  UPDATE public.app_remote_config
  SET
    maintenance_mode = COALESCE((p_patch->>'maintenance_mode')::BOOLEAN, maintenance_mode),
    maintenance_title_en = COALESCE(p_patch->>'maintenance_title_en', maintenance_title_en),
    maintenance_title_bn = COALESCE(p_patch->>'maintenance_title_bn', maintenance_title_bn),
    maintenance_message_en = COALESCE(p_patch->>'maintenance_message_en', maintenance_message_en),
    maintenance_message_bn = COALESCE(p_patch->>'maintenance_message_bn', maintenance_message_bn),
    min_supported_build = GREATEST(1, COALESCE((p_patch->>'min_supported_build')::INT, min_supported_build)),
    latest_version_name = COALESCE(NULLIF(trim(p_patch->>'latest_version_name'), ''), latest_version_name),
    latest_build_number = GREATEST(1, COALESCE((p_patch->>'latest_build_number')::INT, latest_build_number)),
    update_url = COALESCE(p_patch->>'update_url', update_url),
    announcement_enabled = COALESCE((p_patch->>'announcement_enabled')::BOOLEAN, announcement_enabled),
    announcement_title_en = COALESCE(p_patch->>'announcement_title_en', announcement_title_en),
    announcement_title_bn = COALESCE(p_patch->>'announcement_title_bn', announcement_title_bn),
    announcement_body_en = COALESCE(p_patch->>'announcement_body_en', announcement_body_en),
    announcement_body_bn = COALESCE(p_patch->>'announcement_body_bn', announcement_body_bn),
    announcement_type = CASE
      WHEN p_patch->>'announcement_type' IN ('INFO', 'SUCCESS', 'WARNING')
        THEN p_patch->>'announcement_type'
      ELSE announcement_type
    END,
    feature_flags = CASE
      WHEN p_patch ? 'feature_flags' AND jsonb_typeof(p_patch->'feature_flags') = 'object'
        THEN COALESCE(feature_flags, '{}'::jsonb) || (p_patch->'feature_flags')
      ELSE feature_flags
    END,
    web_push_vapid_key = CASE
      WHEN p_patch ? 'web_push_vapid_key'
        THEN trim(COALESCE(p_patch->>'web_push_vapid_key', ''))
      ELSE web_push_vapid_key
    END,
    updated_at = now(),
    updated_by = v_uid
  WHERE id = 1
  RETURNING * INTO v_row;

  RETURN to_jsonb(v_row);
END;
$$;

REVOKE ALL ON FUNCTION public.admin_update_remote_config(JSONB) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_update_remote_config(JSONB) TO authenticated;

-- 7) Super Admin: overview stats + users + families
CREATE OR REPLACE FUNCTION public.admin_get_overview()
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth
AS $$
DECLARE
  v_stats JSONB;
  v_users JSONB;
  v_families JSONB;
BEGIN
  IF NOT public.is_app_admin() THEN
    RAISE EXCEPTION 'FORBIDDEN_ADMIN_ONLY: Super admin access required';
  END IF;

  SELECT jsonb_build_object(
    'total_users', (SELECT count(*)::INT FROM auth.users),
    'suspended_users', (SELECT count(*)::INT FROM public.user_access_controls WHERE is_suspended = true),
    'pro_users', (SELECT count(*)::INT FROM public.user_access_controls WHERE plan_tier IN ('PRO', 'LIFETIME')),
    'total_families', (SELECT count(*)::INT FROM public.families),
    'active_push_devices', (SELECT count(*)::INT FROM public.device_push_tokens WHERE is_active = true),
    'total_notifications', (SELECT count(*)::INT FROM public.app_notifications),
    'total_push_sent', (SELECT COALESCE(sum(push_sent_count), 0)::INT FROM public.app_notifications)
  ) INTO v_stats;

  SELECT COALESCE(jsonb_agg(row_to_json(u_row)), '[]'::jsonb)
  INTO v_users
  FROM (
    SELECT
      u.id AS user_id,
      COALESCE(u.email, '') AS email,
      COALESCE(
        NULLIF(u.raw_user_meta_data->>'display_name', ''),
        NULLIF(u.raw_user_meta_data->>'full_name', ''),
        fm.display_name,
        split_part(COALESCE(u.email, 'User'), '@', 1)
      ) AS display_name,
      fm.family_id,
      f.name AS family_name,
      fm.role::TEXT AS member_role,
      EXISTS (
        SELECT 1 FROM public.app_admins AS a
        WHERE a.user_id = u.id OR lower(a.email) = lower(COALESCE(u.email, ''))
      ) AS is_admin,
      COALESCE(uac.is_suspended, false) AS is_suspended,
      uac.suspend_reason,
      COALESCE(uac.plan_tier, 'FREE') AS plan_tier,
      (
        SELECT count(*)::INT
        FROM public.device_push_tokens AS d
        WHERE d.user_id = u.id AND d.is_active = true
      ) AS active_devices,
      u.created_at
    FROM auth.users AS u
    LEFT JOIN LATERAL (
      SELECT fm_inner.family_id, fm_inner.role, fm_inner.display_name
      FROM public.family_members AS fm_inner
      WHERE fm_inner.user_id = u.id AND fm_inner.is_active = true
      ORDER BY fm_inner.joined_at DESC
      LIMIT 1
    ) AS fm ON true
    LEFT JOIN public.families AS f ON f.id = fm.family_id
    LEFT JOIN public.user_access_controls AS uac ON uac.user_id = u.id
    ORDER BY u.created_at ASC
  ) AS u_row;

  SELECT COALESCE(jsonb_agg(row_to_json(f_row)), '[]'::jsonb)
  INTO v_families
  FROM (
    SELECT
      f.id AS family_id,
      f.name,
      f.currency_code,
      (
        SELECT count(*)::INT
        FROM public.family_members AS fm
        WHERE fm.family_id = f.id AND fm.is_active = true
      ) AS member_count,
      (
        SELECT count(*)::INT
        FROM public.device_push_tokens AS d
        WHERE d.family_id = f.id AND d.is_active = true
      ) AS active_devices
    FROM public.families AS f
    ORDER BY f.created_at ASC
  ) AS f_row;

  RETURN jsonb_build_object(
    'stats', v_stats,
    'users', v_users,
    'families', v_families
  );
END;
$$;

REVOKE ALL ON FUNCTION public.admin_get_overview() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_get_overview() TO authenticated;

-- 8) Super Admin: update user suspension / plan tier
CREATE OR REPLACE FUNCTION public.admin_set_user_access(
  p_user_id UUID,
  p_is_suspended BOOLEAN,
  p_suspend_reason TEXT DEFAULT NULL,
  p_plan_tier TEXT DEFAULT 'FREE'
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth
AS $$
DECLARE
  v_uid UUID := auth.uid();
  v_row public.user_access_controls;
  v_target_email TEXT;
BEGIN
  IF NOT public.is_app_admin() THEN
    RAISE EXCEPTION 'FORBIDDEN_ADMIN_ONLY: Super admin access required';
  END IF;
  IF p_user_id IS NULL THEN
    RAISE EXCEPTION 'INVALID_INPUT: p_user_id is required';
  END IF;
  IF p_plan_tier NOT IN ('FREE', 'PRO', 'LIFETIME') THEN
    RAISE EXCEPTION 'INVALID_INPUT: Invalid plan_tier %', p_plan_tier;
  END IF;

  SELECT lower(COALESCE(email, '')) INTO v_target_email
  FROM auth.users WHERE id = p_user_id;

  IF p_is_suspended = true AND EXISTS (
    SELECT 1 FROM public.app_admins AS a
    WHERE a.user_id = p_user_id OR (v_target_email <> '' AND lower(a.email) = v_target_email)
  ) THEN
    RAISE EXCEPTION 'INVALID_ACTION: Cannot suspend a super admin account';
  END IF;

  INSERT INTO public.user_access_controls (
    user_id, is_suspended, suspend_reason, plan_tier, updated_at, updated_by
  )
  VALUES (
    p_user_id,
    COALESCE(p_is_suspended, false),
    NULLIF(trim(COALESCE(p_suspend_reason, '')), ''),
    p_plan_tier,
    now(),
    v_uid
  )
  ON CONFLICT (user_id) DO UPDATE
  SET is_suspended = EXCLUDED.is_suspended,
      suspend_reason = EXCLUDED.suspend_reason,
      plan_tier = EXCLUDED.plan_tier,
      updated_at = now(),
      updated_by = v_uid
  RETURNING * INTO v_row;

  RETURN to_jsonb(v_row);
END;
$$;

REVOKE ALL ON FUNCTION public.admin_set_user_access(UUID, BOOLEAN, TEXT, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_set_user_access(UUID, BOOLEAN, TEXT, TEXT) TO authenticated;

-- 9) Super Admin: create in-app notification fallback RPC
CREATE OR REPLACE FUNCTION public.admin_create_notification(
  p_title TEXT,
  p_body TEXT,
  p_category TEXT DEFAULT 'ANNOUNCEMENT',
  p_target_type TEXT DEFAULT 'ALL',
  p_target_id UUID DEFAULT NULL,
  p_action_route TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth
AS $$
DECLARE
  v_uid UUID := auth.uid();
  v_row public.app_notifications;
BEGIN
  IF NOT public.is_app_admin() THEN
    RAISE EXCEPTION 'FORBIDDEN_ADMIN_ONLY: Super admin access required';
  END IF;
  IF trim(COALESCE(p_title, '')) = '' OR trim(COALESCE(p_body, '')) = '' THEN
    RAISE EXCEPTION 'INVALID_INPUT: title and body are required';
  END IF;
  IF p_category NOT IN ('ANNOUNCEMENT', 'UPDATE', 'REMINDER', 'FAMILY_ACTIVITY', 'ALERT') THEN
    RAISE EXCEPTION 'INVALID_INPUT: Invalid category %', p_category;
  END IF;
  IF p_target_type NOT IN ('ALL', 'FAMILY', 'USER') THEN
    RAISE EXCEPTION 'INVALID_INPUT: Invalid target_type %', p_target_type;
  END IF;
  IF p_target_type IN ('FAMILY', 'USER') AND p_target_id IS NULL THEN
    RAISE EXCEPTION 'INVALID_INPUT: target_id required for target_type %', p_target_type;
  END IF;

  INSERT INTO public.app_notifications (
    title, body, category, target_type, target_id, action_route, created_by
  )
  VALUES (
    trim(p_title), trim(p_body), p_category, p_target_type, p_target_id,
    NULLIF(trim(COALESCE(p_action_route, '')), ''), v_uid
  )
  RETURNING * INTO v_row;

  RETURN to_jsonb(v_row);
END;
$$;

REVOKE ALL ON FUNCTION public.admin_create_notification(TEXT, TEXT, TEXT, TEXT, UUID, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_create_notification(TEXT, TEXT, TEXT, TEXT, UUID, TEXT) TO authenticated;

-- 10) Super Admin: list sent notifications history
CREATE OR REPLACE FUNCTION public.admin_list_notifications(p_limit INT DEFAULT 50)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth
AS $$
DECLARE
  v_limit INT := LEAST(GREATEST(COALESCE(p_limit, 50), 1), 200);
BEGIN
  IF NOT public.is_app_admin() THEN
    RAISE EXCEPTION 'FORBIDDEN_ADMIN_ONLY: Super admin access required';
  END IF;

  RETURN COALESCE(
    (
      SELECT jsonb_agg(row_to_json(t))
      FROM (
        SELECT
          id, title, body, category, target_type, target_id,
          action_route, push_sent_count, push_failed_count, created_at
        FROM public.app_notifications
        ORDER BY created_at DESC
        LIMIT v_limit
      ) AS t
    ),
    '[]'::jsonb
  );
END;
$$;

REVOKE ALL ON FUNCTION public.admin_list_notifications(INT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_list_notifications(INT) TO authenticated;


-- === 202612030020_realtime_ledger_sync.sql ===

-- Enable Supabase Realtime replication for ledger entries and accounts so
-- transactions posted by one family member automatically refresh balances on
-- every other family member's device.

DO $$
BEGIN
  ALTER PUBLICATION supabase_realtime ADD TABLE public.journal_entries;
EXCEPTION
  WHEN duplicate_object OR undefined_object THEN NULL;
END $$;

DO $$
BEGIN
  ALTER PUBLICATION supabase_realtime ADD TABLE public.accounts;
EXCEPTION
  WHEN duplicate_object OR undefined_object THEN NULL;
END $$;


-- 202612030021_split_payments.sql
-- Split / partial payment support across EXPENSE, TRANSFER, LOAN_REPAYMENT,
-- post_shopping_list_to_ledger, pay_credit_card_bill, and get_dashboard_summary.
-- Preserves single-account defaults when p_funding_splits is NULL or empty.

-- Drop prior parameter signatures cleanly to prevent PostgREST PGRST203 overload ambiguity.
DROP FUNCTION IF EXISTS public._post_transaction_internal(
  public.family_members, uuid, uuid, date, public.tx_kind, bigint, uuid, uuid, text, bigint, uuid, uuid, uuid, boolean
);
DROP FUNCTION IF EXISTS public.post_transaction(
  uuid, uuid, date, public.tx_kind, bigint, uuid, uuid, text, bigint, uuid, uuid
);
DROP FUNCTION IF EXISTS public.post_shopping_list_to_ledger(
  uuid, uuid, uuid, date, uuid
);
DROP FUNCTION IF EXISTS public.pay_credit_card_bill(
  uuid, uuid, bigint, bigint, uuid, date, uuid, text
);

-- ---------------------------------------------------------------------------
-- 1. _post_transaction_internal (with optional p_funding_splits)
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public._post_transaction_internal(
  p_caller public.family_members,
  p_family_id uuid,
  p_client_tx_id uuid,
  p_entry_date date,
  p_tx_kind public.tx_kind,
  p_amount_paisa bigint,
  p_from_account_id uuid,
  p_to_account_id uuid,
  p_description text DEFAULT '',
  p_interest_paisa bigint DEFAULT 0,
  p_interest_expense_account_id uuid DEFAULT NULL,
  p_attributed_member_id uuid DEFAULT NULL,
  p_replaces_entry_id uuid DEFAULT NULL,
  p_allow_idempotent boolean DEFAULT true,
  p_funding_splits jsonb DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_existing_entry_id    uuid;
  v_from_acc             public.accounts;
  v_to_acc               public.accounts;
  v_interest_acc         public.accounts;
  v_attributed_member_id uuid;
  v_transfer_subtype     public.transfer_subtype;
  v_item_subtype         public.transfer_subtype;
  v_entry_id             uuid;
  v_description          text;
  v_lock_ids             uuid[];
  v_from_is_liquid       boolean;
  v_to_is_liquid         boolean;
  v_has_splits           boolean := false;
  v_split_elem           jsonb;
  v_split_acc_text       text;
  v_split_acc_id         uuid;
  v_split_amt_text       text;
  v_split_amt            bigint;
  v_split_account_ids    uuid[] := ARRAY[]::uuid[];
  v_split_amounts        bigint[] := ARRAY[]::bigint[];
  v_split_sum            bigint := 0;
  v_expected_total       bigint := 0;
  v_i                    int;
BEGIN
  IF p_caller.id IS NULL OR p_caller.family_id IS DISTINCT FROM p_family_id THEN
    RAISE EXCEPTION 'FORBIDDEN_NOT_MEMBER: Caller is not an active member of this family';
  END IF;

  IF p_client_tx_id IS NULL THEN
    RAISE EXCEPTION 'INVALID_INPUT: p_client_tx_id is required';
  END IF;

  -- Idempotency check before lock/validation so safe retries always return original entry id.
  SELECT je.id
  INTO v_existing_entry_id
  FROM public.journal_entries AS je
  WHERE je.family_id = p_family_id
    AND je.client_tx_id = p_client_tx_id;

  IF v_existing_entry_id IS NOT NULL THEN
    IF p_allow_idempotent THEN
      RETURN v_existing_entry_id;
    END IF;
    RAISE EXCEPTION 'DUPLICATE_CLIENT_TX_ID: client_tx_id % already exists in this family', p_client_tx_id;
  END IF;

  IF p_funding_splits IS NOT NULL AND jsonb_typeof(p_funding_splits) <> 'null' THEN
    IF jsonb_typeof(p_funding_splits) <> 'array' THEN
      RAISE EXCEPTION 'INVALID_INPUT: p_funding_splits must be a JSON array';
    END IF;
    IF jsonb_array_length(p_funding_splits) > 0 THEN
      v_has_splits := true;
    END IF;
  END IF;

  IF p_entry_date IS NULL OR p_tx_kind IS NULL OR p_to_account_id IS NULL THEN
    RAISE EXCEPTION 'INVALID_INPUT: entry_date, tx_kind, and to_account_id are required';
  END IF;

  IF NOT v_has_splits AND p_from_account_id IS NULL THEN
    RAISE EXCEPTION 'INVALID_INPUT: from_account_id is required';
  END IF;

  IF p_tx_kind IN ('OPENING_BALANCE', 'REVALUATION') THEN
    RAISE EXCEPTION 'USE_DEDICATED_RPC: tx_kind % must use its dedicated RPC', p_tx_kind;
  END IF;

  IF v_has_splits AND p_tx_kind NOT IN ('EXPENSE', 'TRANSFER', 'LOAN_REPAYMENT') THEN
    RAISE EXCEPTION 'INVALID_INPUT: Split funding is only supported for EXPENSE, TRANSFER, and LOAN_REPAYMENT';
  END IF;

  IF p_amount_paisa IS NULL OR p_amount_paisa <= 0 THEN
    RAISE EXCEPTION 'INVALID_AMOUNT: p_amount_paisa must be greater than 0';
  END IF;

  IF p_interest_paisa IS NULL OR p_interest_paisa < 0 THEN
    RAISE EXCEPTION 'INVALID_AMOUNT: p_interest_paisa must be >= 0';
  END IF;

  IF p_tx_kind <> 'LOAN_REPAYMENT' AND p_interest_paisa > 0 THEN
    RAISE EXCEPTION 'INVALID_AMOUNT: p_interest_paisa is only valid for LOAN_REPAYMENT';
  END IF;

  v_expected_total := p_amount_paisa + CASE WHEN p_tx_kind = 'LOAN_REPAYMENT' THEN COALESCE(p_interest_paisa, 0) ELSE 0 END;

  IF v_has_splits THEN
    FOR v_split_elem IN
      SELECT value FROM jsonb_array_elements(p_funding_splits) AS t(value)
    LOOP
      IF jsonb_typeof(v_split_elem) <> 'object' THEN
        RAISE EXCEPTION 'INVALID_INPUT: Each split payment entry must be a JSON object';
      END IF;
      v_split_acc_text := NULLIF(btrim(v_split_elem->>'account_id', E' \t\r\n'), '');
      v_split_amt_text := NULLIF(btrim(v_split_elem->>'amount_paisa', E' \t\r\n'), '');
      IF v_split_acc_text IS NULL OR v_split_amt_text IS NULL THEN
        RAISE EXCEPTION 'INVALID_INPUT: Each split payment requires account_id and amount_paisa';
      END IF;
      v_split_acc_id := v_split_acc_text::uuid;
      v_split_amt := v_split_amt_text::bigint;

      IF v_split_amt <= 0 THEN
        RAISE EXCEPTION 'INVALID_AMOUNT: Every split payment amount must be greater than 0';
      END IF;
      IF v_split_acc_id = p_to_account_id THEN
        RAISE EXCEPTION 'SAME_ACCOUNT: Source and destination accounts must be different';
      END IF;
      IF v_split_acc_id = ANY(v_split_account_ids) THEN
        RAISE EXCEPTION 'DUPLICATE_SPLIT_ACCOUNT: Each split account may appear only once';
      END IF;

      v_split_account_ids := array_append(v_split_account_ids, v_split_acc_id);
      v_split_amounts := array_append(v_split_amounts, v_split_amt);
      v_split_sum := v_split_sum + v_split_amt;
    END LOOP;

    IF v_split_sum <> v_expected_total THEN
      RAISE EXCEPTION 'SPLIT_SUM_MISMATCH: Split payment total (%) must equal total payment (%)',
        v_split_sum, v_expected_total;
    END IF;
  ELSE
    IF p_from_account_id = p_to_account_id THEN
      RAISE EXCEPTION 'SAME_ACCOUNT: Source and destination accounts must be different';
    END IF;
    v_split_account_ids := ARRAY[p_from_account_id];
    v_split_amounts := ARRAY[v_expected_total];
  END IF;

  -- Enforce sequential month lock before reading/locking accounts.
  PERFORM public._assert_entry_date_unlocked(p_family_id, p_entry_date);

  -- Lock all involved accounts in ascending UUID order to prevent deadlocks with update_account.
  v_lock_ids := array_cat(ARRAY[p_to_account_id], v_split_account_ids);
  IF p_tx_kind = 'LOAN_REPAYMENT' AND p_interest_paisa > 0 THEN
    IF p_interest_expense_account_id IS NULL THEN
      RAISE EXCEPTION 'INVALID_INPUT: p_interest_expense_account_id is required when p_interest_paisa > 0';
    END IF;
    v_lock_ids := array_append(v_lock_ids, p_interest_expense_account_id);
  END IF;

  PERFORM 1
  FROM public.accounts AS a
  WHERE a.id = ANY(v_lock_ids)
  ORDER BY a.id
  FOR SHARE;

  SELECT * INTO v_to_acc FROM public.accounts WHERE id = p_to_account_id;
  IF v_to_acc.id IS NULL OR v_to_acc.family_id IS DISTINCT FROM p_family_id THEN
    RAISE EXCEPTION 'ACCOUNT_NOT_IN_FAMILY: Destination account does not belong to this family';
  END IF;
  IF v_to_acc.is_archived THEN
    RAISE EXCEPTION 'ACCOUNT_ARCHIVED: Destination account is archived';
  END IF;

  IF p_tx_kind = 'LOAN_REPAYMENT' AND p_interest_paisa > 0 THEN
    SELECT * INTO v_interest_acc FROM public.accounts WHERE id = p_interest_expense_account_id;
    IF v_interest_acc.id IS NULL OR v_interest_acc.family_id IS DISTINCT FROM p_family_id THEN
      RAISE EXCEPTION 'ACCOUNT_NOT_IN_FAMILY: Interest expense account does not belong to this family';
    END IF;
    IF v_interest_acc.is_archived THEN
      RAISE EXCEPTION 'ACCOUNT_ARCHIVED: Interest expense account is archived';
    END IF;
    IF NOT (v_interest_acc.account_type = 'EXPENSE' AND v_interest_acc.subtype = 'CATEGORY') THEN
      RAISE EXCEPTION 'INVALID_ACCOUNT_PAIRING: Interest account must be an EXPENSE(CATEGORY) account';
    END IF;
  END IF;

  -- Validate attributed_member_id based on caller role.
  IF p_caller.role = 'MEMBER' THEN
    IF p_attributed_member_id IS NOT NULL AND p_attributed_member_id <> p_caller.id THEN
      RAISE EXCEPTION 'FORBIDDEN_ATTRIBUTION: Members cannot attribute entries to another member';
    END IF;
    v_attributed_member_id := p_caller.id;
  ELSE
    v_attributed_member_id := COALESCE(p_attributed_member_id, p_caller.id);
    IF NOT EXISTS (
      SELECT 1
      FROM public.family_members AS fm
      WHERE fm.id = v_attributed_member_id
        AND fm.family_id = p_family_id
    ) THEN
      RAISE EXCEPTION 'INVALID_ATTRIBUTED_MEMBER: Attributed member does not belong to this family';
    END IF;
  END IF;

  v_to_is_liquid := (v_to_acc.account_type = 'ASSET' AND v_to_acc.subtype IN ('CASH', 'BANK', 'MFS'));
  v_transfer_subtype := NULL;

  -- Validate every funding/source account uniformly.
  FOR v_i IN 1..array_length(v_split_account_ids, 1) LOOP
    SELECT * INTO v_from_acc FROM public.accounts WHERE id = v_split_account_ids[v_i];
    IF v_from_acc.id IS NULL OR v_from_acc.family_id IS DISTINCT FROM p_family_id THEN
      RAISE EXCEPTION 'ACCOUNT_NOT_IN_FAMILY: Source account does not belong to this family';
    END IF;
    IF v_from_acc.is_archived THEN
      RAISE EXCEPTION 'ACCOUNT_ARCHIVED: Source account is archived';
    END IF;

    v_from_is_liquid := (v_from_acc.account_type = 'ASSET' AND v_from_acc.subtype IN ('CASH', 'BANK', 'MFS'));

    IF p_tx_kind = 'INCOME' THEN
      IF NOT (v_from_acc.account_type = 'INCOME' AND v_from_acc.subtype = 'CATEGORY' AND v_to_is_liquid) THEN
        RAISE EXCEPTION 'INVALID_ACCOUNT_PAIRING: INCOME requires from=INCOME(CATEGORY) and to=liquid ASSET';
      END IF;
      IF p_caller.role = 'MEMBER' AND (v_to_acc.owner_member_id IS NOT NULL AND v_to_acc.owner_member_id <> p_caller.id) THEN
        RAISE EXCEPTION 'FORBIDDEN_ACCOUNT_OR_TX: Members can only record income into own or joint liquid accounts';
      END IF;

    ELSIF p_tx_kind = 'EXPENSE' THEN
      IF NOT (
        (v_from_is_liquid OR (v_from_acc.account_type = 'LIABILITY' AND v_from_acc.subtype = 'CREDIT_CARD'))
        AND v_to_acc.account_type = 'EXPENSE'
        AND v_to_acc.subtype = 'CATEGORY'
      ) THEN
        RAISE EXCEPTION 'INVALID_ACCOUNT_PAIRING: EXPENSE requires from=liquid ASSET or CREDIT_CARD and to=EXPENSE(CATEGORY)';
      END IF;
      IF p_caller.role = 'MEMBER' THEN
        IF NOT v_from_is_liquid OR (v_from_acc.owner_member_id IS NOT NULL AND v_from_acc.owner_member_id <> p_caller.id) THEN
          RAISE EXCEPTION 'FORBIDDEN_ACCOUNT_OR_TX: Members can only record expenses from own or joint liquid accounts';
        END IF;
      END IF;

    ELSIF p_tx_kind = 'TRANSFER' THEN
      v_item_subtype := NULL;
      IF v_from_is_liquid AND v_to_acc.account_type = 'LIABILITY' AND v_to_acc.subtype = 'CREDIT_CARD' THEN
        v_item_subtype := 'CREDIT_CARD_PAYMENT';
        IF p_caller.role <> 'HEAD' THEN
          RAISE EXCEPTION 'FORBIDDEN_ACCOUNT_OR_TX: Only family head can post credit card payments';
        END IF;

      ELSIF (v_from_is_liquid AND v_to_acc.account_type = 'ASSET' AND v_to_acc.subtype = 'SAVINGS')
         OR (v_from_acc.account_type = 'ASSET' AND v_from_acc.subtype = 'SAVINGS' AND v_to_is_liquid) THEN
        v_item_subtype := 'SAVINGS_CONTRIBUTION';
        IF p_caller.role <> 'HEAD' THEN
          RAISE EXCEPTION 'FORBIDDEN_ACCOUNT_OR_TX: Only family head can post savings contributions or maturity returns';
        END IF;

      ELSIF (v_from_is_liquid AND v_to_acc.account_type = 'ASSET' AND v_to_acc.subtype = 'FIXED_ASSET')
         OR (v_from_acc.account_type = 'ASSET' AND v_from_acc.subtype = 'FIXED_ASSET' AND v_to_is_liquid) THEN
        v_item_subtype := 'ASSET_PURCHASE';
        IF p_caller.role <> 'HEAD' THEN
          RAISE EXCEPTION 'FORBIDDEN_ACCOUNT_OR_TX: Only family head can post fixed asset purchases or disposals';
        END IF;

      ELSIF v_from_is_liquid AND v_to_is_liquid THEN
        IF v_from_acc.owner_member_id IS NOT DISTINCT FROM v_to_acc.owner_member_id THEN
          v_item_subtype := 'SELF_TRANSFER';
        ELSE
          v_item_subtype := 'MEMBER_TRANSFER';
        END IF;
        IF p_caller.role = 'MEMBER' AND (v_from_acc.owner_member_id IS NOT NULL AND v_from_acc.owner_member_id <> p_caller.id) THEN
          RAISE EXCEPTION 'FORBIDDEN_ACCOUNT_OR_TX: Members can only transfer from own or joint liquid accounts';
        END IF;

      ELSE
        RAISE EXCEPTION 'INVALID_ACCOUNT_PAIRING: Unsupported account pairing for TRANSFER';
      END IF;

      IF v_transfer_subtype IS NULL THEN
        v_transfer_subtype := v_item_subtype;
      ELSIF v_transfer_subtype IN ('SELF_TRANSFER', 'MEMBER_TRANSFER')
        AND v_item_subtype IN ('SELF_TRANSFER', 'MEMBER_TRANSFER') THEN
        IF v_item_subtype = 'MEMBER_TRANSFER' THEN
          v_transfer_subtype := 'MEMBER_TRANSFER';
        END IF;
      ELSIF v_transfer_subtype <> v_item_subtype THEN
        RAISE EXCEPTION 'INVALID_ACCOUNT_PAIRING: All split accounts in a transfer must share the same transfer type';
      END IF;

    ELSIF p_tx_kind = 'LOAN_BORROW' THEN
      IF p_caller.role <> 'HEAD' THEN
        RAISE EXCEPTION 'FORBIDDEN_ACCOUNT_OR_TX: Only family head can record loan borrowings';
      END IF;
      IF NOT (v_from_acc.account_type = 'LIABILITY' AND v_from_acc.subtype = 'LOAN' AND v_to_is_liquid) THEN
        RAISE EXCEPTION 'INVALID_ACCOUNT_PAIRING: LOAN_BORROW requires from=LIABILITY(LOAN) and to=liquid ASSET';
      END IF;

    ELSIF p_tx_kind = 'LOAN_REPAYMENT' THEN
      IF p_caller.role <> 'HEAD' THEN
        RAISE EXCEPTION 'FORBIDDEN_ACCOUNT_OR_TX: Only family head can record loan repayments';
      END IF;
      IF NOT (v_from_is_liquid AND v_to_acc.account_type = 'LIABILITY' AND v_to_acc.subtype = 'LOAN') THEN
        RAISE EXCEPTION 'INVALID_ACCOUNT_PAIRING: LOAN_REPAYMENT requires from=liquid ASSET and to=LIABILITY(LOAN)';
      END IF;
    END IF;
  END LOOP;

  v_description := COALESCE(btrim(p_description, E' \t\r\n'), '');

  INSERT INTO public.journal_entries (
    family_id,
    client_tx_id,
    entry_date,
    tx_kind,
    transfer_subtype,
    description,
    created_by_member_id,
    attributed_member_id,
    replaces_entry_id
  ) VALUES (
    p_family_id,
    p_client_tx_id,
    p_entry_date,
    p_tx_kind,
    v_transfer_subtype,
    v_description,
    p_caller.id,
    v_attributed_member_id,
    p_replaces_entry_id
  )
  ON CONFLICT (family_id, client_tx_id) DO NOTHING
  RETURNING id INTO v_entry_id;

  IF v_entry_id IS NULL THEN
    SELECT je.id
    INTO v_existing_entry_id
    FROM public.journal_entries AS je
    WHERE je.family_id = p_family_id
      AND je.client_tx_id = p_client_tx_id;

    IF p_allow_idempotent AND v_existing_entry_id IS NOT NULL THEN
      RETURN v_existing_entry_id;
    END IF;
    RAISE EXCEPTION 'DUPLICATE_CLIENT_TX_ID: client_tx_id % already exists in this family', p_client_tx_id;
  END IF;

  -- Debit line(s)
  INSERT INTO public.journal_lines (journal_entry_id, account_id, debit_paisa, credit_paisa)
  VALUES (v_entry_id, p_to_account_id, p_amount_paisa, 0);

  IF p_tx_kind = 'LOAN_REPAYMENT' AND p_interest_paisa > 0 THEN
    INSERT INTO public.journal_lines (journal_entry_id, account_id, debit_paisa, credit_paisa)
    VALUES (v_entry_id, p_interest_expense_account_id, p_interest_paisa, 0);
  END IF;

  -- Credit line(s): 1 line for single source or N lines for split funding
  FOR v_i IN 1..array_length(v_split_account_ids, 1) LOOP
    INSERT INTO public.journal_lines (journal_entry_id, account_id, debit_paisa, credit_paisa)
    VALUES (v_entry_id, v_split_account_ids[v_i], 0, v_split_amounts[v_i]);
  END LOOP;

  RETURN v_entry_id;
END;
$$;

REVOKE ALL ON FUNCTION public._post_transaction_internal(
  public.family_members, uuid, uuid, date, public.tx_kind, bigint, uuid, uuid, text, bigint, uuid, uuid, uuid, boolean, jsonb
) FROM PUBLIC, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 2. post_transaction
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.post_transaction(
  p_family_id uuid,
  p_client_tx_id uuid,
  p_entry_date date,
  p_tx_kind public.tx_kind,
  p_amount_paisa bigint,
  p_from_account_id uuid,
  p_to_account_id uuid,
  p_description text DEFAULT '',
  p_interest_paisa bigint DEFAULT 0,
  p_interest_expense_account_id uuid DEFAULT NULL,
  p_attributed_member_id uuid DEFAULT NULL,
  p_funding_splits jsonb DEFAULT NULL
)
RETURNS uuid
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
    RAISE EXCEPTION 'FORBIDDEN_NOT_MEMBER: User is not an active member of this family';
  END IF;

  RETURN public._post_transaction_internal(
    p_caller => v_caller,
    p_family_id => p_family_id,
    p_client_tx_id => p_client_tx_id,
    p_entry_date => p_entry_date,
    p_tx_kind => p_tx_kind,
    p_amount_paisa => p_amount_paisa,
    p_from_account_id => p_from_account_id,
    p_to_account_id => p_to_account_id,
    p_description => p_description,
    p_interest_paisa => p_interest_paisa,
    p_interest_expense_account_id => p_interest_expense_account_id,
    p_attributed_member_id => p_attributed_member_id,
    p_replaces_entry_id => NULL,
    p_allow_idempotent => true,
    p_funding_splits => p_funding_splits
  );
END;
$$;

REVOKE ALL ON FUNCTION public.post_transaction(
  uuid, uuid, date, public.tx_kind, bigint, uuid, uuid, text, bigint, uuid, uuid, jsonb
) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.post_transaction(
  uuid, uuid, date, public.tx_kind, bigint, uuid, uuid, text, bigint, uuid, uuid, jsonb
) TO authenticated;

-- ---------------------------------------------------------------------------
-- 3. void_or_replace_transaction
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.void_or_replace_transaction(
  p_entry_id uuid,
  p_new_client_tx_id uuid DEFAULT NULL,
  p_replacement jsonb DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_existing                 public.journal_entries;
  v_caller                   public.family_members;
  v_new_entry_id             uuid;
  v_new_client_tx_id         uuid;
  v_rep_entry_date           date;
  v_rep_tx_kind              public.tx_kind;
  v_rep_amount_paisa         bigint;
  v_rep_from_account_id      uuid;
  v_rep_to_account_id        uuid;
  v_rep_description          text;
  v_rep_interest_paisa       bigint;
  v_rep_interest_account_id  uuid;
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

  IF v_existing.status = 'VOIDED' THEN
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

  v_new_client_tx_id := COALESCE(
    p_new_client_tx_id,
    NULLIF(btrim(p_replacement->>'client_tx_id', E' \t\r\n'), '')::uuid,
    gen_random_uuid()
  );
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
    p_funding_splits => v_rep_funding_splits
  );

  RETURN v_new_entry_id;
END;
$$;

REVOKE ALL ON FUNCTION public.void_or_replace_transaction(uuid, uuid, jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.void_or_replace_transaction(uuid, uuid, jsonb) TO authenticated;

-- ---------------------------------------------------------------------------
-- 4. post_shopping_list_to_ledger (with optional p_funding_splits)
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.post_shopping_list_to_ledger(
  p_shopping_list_id uuid,
  p_client_tx_id uuid,
  p_from_account_id uuid,
  p_entry_date date DEFAULT CURRENT_DATE,
  p_attributed_member_id uuid DEFAULT NULL,
  p_funding_splits jsonb DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_list                 public.shopping_lists;
  v_caller               public.family_members;
  v_from_acc             public.accounts;
  v_from_is_liquid       boolean;
  v_attributed_member_id uuid;
  v_entry_date           date;
  v_total_actual_paisa   bigint := 0;
  v_entry_id             uuid;
  v_has_splits           boolean := false;
  v_split_elem           jsonb;
  v_split_acc_text       text;
  v_split_acc_id         uuid;
  v_split_amt_text       text;
  v_split_amt            bigint;
  v_split_account_ids    uuid[] := ARRAY[]::uuid[];
  v_split_amounts        bigint[] := ARRAY[]::bigint[];
  v_split_sum            bigint := 0;
  v_i                    int;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;

  IF p_shopping_list_id IS NULL OR p_client_tx_id IS NULL THEN
    RAISE EXCEPTION 'INVALID_INPUT: p_shopping_list_id and p_client_tx_id are required';
  END IF;

  IF p_funding_splits IS NOT NULL AND jsonb_typeof(p_funding_splits) <> 'null' THEN
    IF jsonb_typeof(p_funding_splits) <> 'array' THEN
      RAISE EXCEPTION 'INVALID_INPUT: p_funding_splits must be a JSON array';
    END IF;
    IF jsonb_array_length(p_funding_splits) > 0 THEN
      v_has_splits := true;
    END IF;
  END IF;

  SELECT *
  INTO v_list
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
    IF v_list.posted_journal_entry_id IS NOT NULL AND EXISTS (
      SELECT 1
      FROM public.journal_entries AS je
      WHERE je.id = v_list.posted_journal_entry_id
        AND je.family_id = v_list.family_id
        AND je.client_tx_id = p_client_tx_id
    ) THEN
      RETURN v_list.posted_journal_entry_id;
    END IF;
    RAISE EXCEPTION 'SHOPPING_LIST_ALREADY_POSTED: Shopping list has already been posted to the ledger';
  END IF;

  IF EXISTS (
    SELECT 1
    FROM public.journal_entries AS je
    WHERE je.family_id = v_list.family_id
      AND je.client_tx_id = p_client_tx_id
  ) THEN
    RAISE EXCEPTION 'DUPLICATE_CLIENT_TX_ID: client_tx_id % already exists in this family', p_client_tx_id;
  END IF;

  v_entry_date := COALESCE(p_entry_date, CURRENT_DATE);
  PERFORM public._assert_entry_date_unlocked(v_list.family_id, v_entry_date);

  SELECT COALESCE(SUM(sli.actual_paisa), 0)::bigint
  INTO v_total_actual_paisa
  FROM public.shopping_list_items AS sli
  WHERE sli.shopping_list_id = p_shopping_list_id
    AND sli.family_id = v_list.family_id
    AND sli.is_bought = true
    AND sli.actual_paisa > 0;

  IF v_total_actual_paisa <= 0 THEN
    RAISE EXCEPTION 'NO_BOUGHT_ITEMS_WITH_PRICE: At least one bought item with actual price > 0 is required';
  END IF;

  IF v_has_splits THEN
    FOR v_split_elem IN
      SELECT value FROM jsonb_array_elements(p_funding_splits) AS t(value)
    LOOP
      IF jsonb_typeof(v_split_elem) <> 'object' THEN
        RAISE EXCEPTION 'INVALID_INPUT: Each split payment entry must be a JSON object';
      END IF;
      v_split_acc_text := NULLIF(btrim(v_split_elem->>'account_id', E' \t\r\n'), '');
      v_split_amt_text := NULLIF(btrim(v_split_elem->>'amount_paisa', E' \t\r\n'), '');
      IF v_split_acc_text IS NULL OR v_split_amt_text IS NULL THEN
        RAISE EXCEPTION 'INVALID_INPUT: Each split payment requires account_id and amount_paisa';
      END IF;
      v_split_acc_id := v_split_acc_text::uuid;
      v_split_amt := v_split_amt_text::bigint;

      IF v_split_amt <= 0 THEN
        RAISE EXCEPTION 'INVALID_AMOUNT: Every split payment amount must be greater than 0';
      END IF;
      IF v_split_acc_id = ANY(v_split_account_ids) THEN
        RAISE EXCEPTION 'DUPLICATE_SPLIT_ACCOUNT: Each split account may appear only once';
      END IF;

      v_split_account_ids := array_append(v_split_account_ids, v_split_acc_id);
      v_split_amounts := array_append(v_split_amounts, v_split_amt);
      v_split_sum := v_split_sum + v_split_amt;
    END LOOP;

    IF v_split_sum <> v_total_actual_paisa THEN
      RAISE EXCEPTION 'SPLIT_SUM_MISMATCH: Split payment total (%) must equal shopping list total (%)',
        v_split_sum, v_total_actual_paisa;
    END IF;
  ELSE
    IF p_from_account_id IS NULL THEN
      RAISE EXCEPTION 'INVALID_INPUT: p_from_account_id is required';
    END IF;
    v_split_account_ids := ARRAY[p_from_account_id];
    v_split_amounts := ARRAY[v_total_actual_paisa];
  END IF;

  PERFORM 1
  FROM public.accounts AS a
  WHERE a.id = ANY(v_split_account_ids)
  ORDER BY a.id
  FOR SHARE;

  FOR v_i IN 1..array_length(v_split_account_ids, 1) LOOP
    SELECT *
    INTO v_from_acc
    FROM public.accounts AS a
    WHERE a.id = v_split_account_ids[v_i];

    IF v_from_acc.id IS NULL OR v_from_acc.family_id IS DISTINCT FROM v_list.family_id THEN
      RAISE EXCEPTION 'ACCOUNT_NOT_IN_FAMILY: Source account does not belong to this family';
    END IF;

    IF v_from_acc.is_archived THEN
      RAISE EXCEPTION 'ACCOUNT_ARCHIVED: Source account is archived';
    END IF;

    v_from_is_liquid := (v_from_acc.account_type = 'ASSET' AND v_from_acc.subtype IN ('CASH', 'BANK', 'MFS'));
    IF NOT (v_from_is_liquid OR (v_from_acc.account_type = 'LIABILITY' AND v_from_acc.subtype = 'CREDIT_CARD')) THEN
      RAISE EXCEPTION 'INVALID_ACCOUNT_PAIRING: Expense funding account must be liquid ASSET or CREDIT_CARD';
    END IF;

    IF v_caller.role = 'MEMBER' THEN
      IF NOT v_from_is_liquid OR (v_from_acc.owner_member_id IS NOT NULL AND v_from_acc.owner_member_id <> v_caller.id) THEN
        RAISE EXCEPTION 'FORBIDDEN_ACCOUNT_OR_TX: Members can only record expenses from own or joint liquid accounts';
      END IF;
    END IF;
  END LOOP;

  IF v_caller.role = 'MEMBER' THEN
    IF p_attributed_member_id IS NOT NULL AND p_attributed_member_id <> v_caller.id THEN
      RAISE EXCEPTION 'FORBIDDEN_ATTRIBUTION: Members cannot attribute entries to another member';
    END IF;
    v_attributed_member_id := v_caller.id;
  ELSE
    v_attributed_member_id := COALESCE(p_attributed_member_id, v_caller.id);
    IF NOT EXISTS (
      SELECT 1
      FROM public.family_members AS fm
      WHERE fm.id = v_attributed_member_id
        AND fm.family_id = v_list.family_id
    ) THEN
      RAISE EXCEPTION 'INVALID_ATTRIBUTED_MEMBER: Attributed member does not belong to this family';
    END IF;
  END IF;

  INSERT INTO public.journal_entries (
    family_id,
    client_tx_id,
    entry_date,
    tx_kind,
    transfer_subtype,
    description,
    created_by_member_id,
    attributed_member_id,
    project_id,
    project_task_id
  ) VALUES (
    v_list.family_id,
    p_client_tx_id,
    v_entry_date,
    'EXPENSE',
    NULL,
    'বাজারের লিস্ট: ' || v_list.title,
    v_caller.id,
    v_attributed_member_id,
    v_list.project_id,
    v_list.project_task_id
  )
  RETURNING id INTO v_entry_id;

  -- One Dr line per distinct EXPENSE category.
  INSERT INTO public.journal_lines (journal_entry_id, account_id, debit_paisa, credit_paisa)
  SELECT
    v_entry_id,
    sli.expense_account_id,
    SUM(sli.actual_paisa)::bigint,
    0::bigint
  FROM public.shopping_list_items AS sli
  WHERE sli.shopping_list_id = p_shopping_list_id
    AND sli.family_id = v_list.family_id
    AND sli.is_bought = true
    AND sli.actual_paisa > 0
  GROUP BY sli.expense_account_id;

  -- Credit line(s) across the funding account(s).
  FOR v_i IN 1..array_length(v_split_account_ids, 1) LOOP
    INSERT INTO public.journal_lines (journal_entry_id, account_id, debit_paisa, credit_paisa)
    VALUES (v_entry_id, v_split_account_ids[v_i], 0, v_split_amounts[v_i]);
  END LOOP;

  UPDATE public.shopping_lists
  SET
    status = 'POSTED',
    posted_journal_entry_id = v_entry_id,
    posted_by_member_id = v_caller.id,
    posted_at = now()
  WHERE id = p_shopping_list_id;

  RETURN v_entry_id;
END;
$$;

REVOKE ALL ON FUNCTION public.post_shopping_list_to_ledger(
  uuid, uuid, uuid, date, uuid, jsonb
) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.post_shopping_list_to_ledger(
  uuid, uuid, uuid, date, uuid, jsonb
) TO authenticated;

-- ---------------------------------------------------------------------------
-- 5. pay_credit_card_bill (with optional p_funding_splits)
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.pay_credit_card_bill(
  p_card_id uuid,
  p_from_account_id uuid,
  p_amount_paisa bigint,
  p_interest_paisa bigint,
  p_interest_account_id uuid,
  p_entry_date date,
  p_client_tx_id uuid,
  p_description text DEFAULT '',
  p_funding_splits jsonb DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_card              public.credit_cards;
  v_caller            public.family_members;
  v_acc               public.accounts;
  v_from              public.accounts;
  v_first_from        public.accounts;
  v_int_acc           public.accounts;
  v_amount            bigint;
  v_interest          bigint;
  v_owed              bigint;
  v_entry_id          uuid;
  v_existing          uuid;
  v_kind              public.tx_kind;
  v_subtype           public.transfer_subtype;
  v_desc              text;
  v_has_splits        boolean := false;
  v_split_elem        jsonb;
  v_split_acc_text    text;
  v_split_acc_id      uuid;
  v_split_amt_text    text;
  v_split_amt         bigint;
  v_split_account_ids uuid[] := ARRAY[]::uuid[];
  v_split_amounts     bigint[] := ARRAY[]::bigint[];
  v_split_sum         bigint := 0;
  v_lock_ids          uuid[];
  v_i                 int;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;
  IF p_card_id IS NULL OR p_client_tx_id IS NULL OR p_entry_date IS NULL THEN
    RAISE EXCEPTION 'INVALID_INPUT: card, date and client_tx_id are required';
  END IF;

  IF p_funding_splits IS NOT NULL AND jsonb_typeof(p_funding_splits) <> 'null' THEN
    IF jsonb_typeof(p_funding_splits) <> 'array' THEN
      RAISE EXCEPTION 'INVALID_INPUT: p_funding_splits must be a JSON array';
    END IF;
    IF jsonb_array_length(p_funding_splits) > 0 THEN
      v_has_splits := true;
    END IF;
  END IF;

  SELECT * INTO v_card FROM public.credit_cards WHERE id = p_card_id FOR UPDATE;
  IF v_card.id IS NULL THEN
    RAISE EXCEPTION 'CREDIT_CARD_NOT_FOUND: Credit card not found';
  END IF;

  v_caller := public.current_active_member(v_card.family_id);
  IF v_caller.id IS NULL OR v_caller.role IS DISTINCT FROM 'HEAD'::public.member_role THEN
    RAISE EXCEPTION 'FORBIDDEN_HEAD_ONLY: Only active family head can pay credit card bills';
  END IF;

  SELECT je.id INTO v_existing
  FROM public.journal_entries AS je
  WHERE je.family_id = v_card.family_id AND je.client_tx_id = p_client_tx_id;
  IF v_existing IS NOT NULL THEN
    RETURN v_existing;
  END IF;

  v_amount := COALESCE(p_amount_paisa, 0);
  v_interest := COALESCE(p_interest_paisa, 0);
  IF v_amount < 0 OR v_interest < 0 OR v_amount + v_interest = 0 THEN
    RAISE EXCEPTION 'INVALID_AMOUNT: Enter a bill amount and/or interest greater than zero';
  END IF;

  IF v_has_splits THEN
    FOR v_split_elem IN
      SELECT value FROM jsonb_array_elements(p_funding_splits) AS t(value)
    LOOP
      IF jsonb_typeof(v_split_elem) <> 'object' THEN
        RAISE EXCEPTION 'INVALID_INPUT: Each split payment entry must be a JSON object';
      END IF;
      v_split_acc_text := NULLIF(btrim(v_split_elem->>'account_id', E' \t\r\n'), '');
      v_split_amt_text := NULLIF(btrim(v_split_elem->>'amount_paisa', E' \t\r\n'), '');
      IF v_split_acc_text IS NULL OR v_split_amt_text IS NULL THEN
        RAISE EXCEPTION 'INVALID_INPUT: Each split payment requires account_id and amount_paisa';
      END IF;
      v_split_acc_id := v_split_acc_text::uuid;
      v_split_amt := v_split_amt_text::bigint;

      IF v_split_amt <= 0 THEN
        RAISE EXCEPTION 'INVALID_AMOUNT: Every split payment amount must be greater than 0';
      END IF;
      IF v_split_acc_id = v_card.account_id THEN
        RAISE EXCEPTION 'SAME_ACCOUNT: Cannot pay credit card bill from the card account itself';
      END IF;
      IF v_split_acc_id = ANY(v_split_account_ids) THEN
        RAISE EXCEPTION 'DUPLICATE_SPLIT_ACCOUNT: Each split account may appear only once';
      END IF;

      v_split_account_ids := array_append(v_split_account_ids, v_split_acc_id);
      v_split_amounts := array_append(v_split_amounts, v_split_amt);
      v_split_sum := v_split_sum + v_split_amt;
    END LOOP;

    IF v_split_sum <> (v_amount + v_interest) THEN
      RAISE EXCEPTION 'SPLIT_SUM_MISMATCH: Split payment total (%) must equal bill plus interest (%)',
        v_split_sum, v_amount + v_interest;
    END IF;
  ELSE
    IF p_from_account_id IS NULL THEN
      RAISE EXCEPTION 'INVALID_INPUT: source account is required';
    END IF;
    v_split_account_ids := ARRAY[p_from_account_id];
    v_split_amounts := ARRAY[v_amount + v_interest];
  END IF;

  v_lock_ids := array_cat(ARRAY[v_card.account_id], v_split_account_ids);
  PERFORM 1 FROM public.accounts WHERE id = ANY(v_lock_ids) ORDER BY id FOR UPDATE;

  FOR v_i IN 1..array_length(v_split_account_ids, 1) LOOP
    SELECT * INTO v_from FROM public.accounts WHERE id = v_split_account_ids[v_i];
    IF v_from.id IS NULL OR v_from.family_id <> v_card.family_id
       OR NOT (v_from.account_type = 'ASSET' AND v_from.subtype IN ('CASH', 'BANK', 'MFS')) THEN
      RAISE EXCEPTION 'INVALID_ACCOUNT_PAIRING: Pay from a cash, bank or MFS account of this family';
    END IF;
    IF v_from.is_archived THEN
      RAISE EXCEPTION 'ACCOUNT_ARCHIVED: Account is archived';
    END IF;
    IF v_i = 1 THEN
      v_first_from := v_from;
    END IF;
  END LOOP;

  SELECT * INTO v_acc FROM public.accounts WHERE id = v_card.account_id;

  IF v_interest > 0 THEN
    IF p_interest_account_id IS NULL THEN
      RAISE EXCEPTION 'INVALID_INPUT: An expense category is required for interest / fees';
    END IF;
    SELECT * INTO v_int_acc FROM public.accounts WHERE id = p_interest_account_id;
    IF v_int_acc.id IS NULL OR v_int_acc.family_id <> v_card.family_id
       OR NOT (v_int_acc.account_type = 'EXPENSE' AND v_int_acc.subtype = 'CATEGORY') THEN
      RAISE EXCEPTION 'INVALID_ACCOUNT_PAIRING: Interest account must be an expense category';
    END IF;
  END IF;

  IF v_amount > 0 THEN
    SELECT COALESCE(SUM(jl.credit_paisa - jl.debit_paisa), 0)::bigint
    INTO v_owed
    FROM public.journal_lines AS jl
    JOIN public.journal_entries AS je ON je.id = jl.journal_entry_id
    WHERE jl.account_id = v_card.account_id AND je.status = 'POSTED';
    IF v_amount > v_owed THEN
      RAISE EXCEPTION 'AMOUNT_EXCEEDS_OUTSTANDING: Payment is more than the amount owed on this card';
    END IF;
  END IF;

  PERFORM public._assert_entry_date_unlocked(v_card.family_id, p_entry_date);

  IF v_amount > 0 THEN
    v_kind := 'TRANSFER';
    v_subtype := 'CREDIT_CARD_PAYMENT';
  ELSE
    v_kind := 'EXPENSE';
    v_subtype := NULL;
  END IF;
  v_desc := COALESCE(NULLIF(btrim(p_description, E' \t\r\n'), ''), v_acc.name);

  INSERT INTO public.journal_entries (
    family_id, client_tx_id, entry_date, tx_kind, transfer_subtype, description,
    created_by_member_id, attributed_member_id
  ) VALUES (
    v_card.family_id, p_client_tx_id, p_entry_date, v_kind, v_subtype, v_desc,
    v_caller.id, COALESCE(v_acc.owner_member_id, v_first_from.owner_member_id, v_caller.id)
  )
  ON CONFLICT (family_id, client_tx_id) DO NOTHING
  RETURNING id INTO v_entry_id;

  IF v_entry_id IS NULL THEN
    SELECT je.id INTO v_existing
    FROM public.journal_entries AS je
    WHERE je.family_id = v_card.family_id AND je.client_tx_id = p_client_tx_id;
    RETURN v_existing;
  END IF;

  IF v_amount > 0 THEN
    INSERT INTO public.journal_lines (journal_entry_id, account_id, debit_paisa, credit_paisa)
    VALUES (v_entry_id, v_card.account_id, v_amount, 0);
  END IF;
  IF v_interest > 0 THEN
    INSERT INTO public.journal_lines (journal_entry_id, account_id, debit_paisa, credit_paisa)
    VALUES (v_entry_id, p_interest_account_id, v_interest, 0);
  END IF;
  FOR v_i IN 1..array_length(v_split_account_ids, 1) LOOP
    INSERT INTO public.journal_lines (journal_entry_id, account_id, debit_paisa, credit_paisa)
    VALUES (v_entry_id, v_split_account_ids[v_i], 0, v_split_amounts[v_i]);
  END LOOP;

  RETURN v_entry_id;
END;
$$;

REVOKE ALL ON FUNCTION public.pay_credit_card_bill(
  uuid, uuid, bigint, bigint, uuid, date, uuid, text, jsonb
) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.pay_credit_card_bill(
  uuid, uuid, bigint, bigint, uuid, date, uuid, text, jsonb
) TO authenticated;

-- ---------------------------------------------------------------------------
-- 6. get_dashboard_summary (include multi-account formatting + funding_splits)
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.get_dashboard_summary(
  p_family_id uuid,
  p_year_month text
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_caller               public.family_members;
  v_month_start          date;
  v_month_end            date;
  v_prev_month_end       date;
  v_total_assets_paisa   bigint := 0;
  v_total_liab_paisa     bigint := 0;
  v_net_worth_paisa      bigint := 0;
  v_prev_net_worth_paisa bigint := 0;
  v_month_income_paisa   bigint := 0;
  v_month_expense_paisa  bigint := 0;
  v_month_surplus_paisa  bigint := 0;
  v_accounts             jsonb;
  v_spending_by_category jsonb;
  v_recent_entries       jsonb;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;

  IF p_family_id IS NULL THEN
    RAISE EXCEPTION 'INVALID_INPUT: p_family_id is required';
  END IF;

  v_caller := public.current_active_member(p_family_id);
  IF v_caller.id IS NULL THEN
    RAISE EXCEPTION 'FORBIDDEN_NOT_MEMBER: User is not an active member of this family';
  END IF;

  IF p_year_month IS NULL
    OR length(p_year_month) <> 7
    OR p_year_month !~ '^\d{4}-(0[1-9]|1[0-2])$' THEN
    RAISE EXCEPTION 'INVALID_YEAR_MONTH: year_month must match YYYY-MM';
  END IF;

  v_month_start    := to_date(p_year_month || '-01', 'YYYY-MM-DD');
  v_month_end      := (v_month_start + interval '1 month' - interval '1 day')::date;
  v_prev_month_end := (v_month_start - interval '1 day')::date;

  SELECT
    COALESCE(SUM(
      CASE
        WHEN a.account_type = 'ASSET' AND je.entry_date <= v_month_end
        THEN jl.debit_paisa - jl.credit_paisa
        ELSE 0
      END
    ), 0)::bigint,
    COALESCE(SUM(
      CASE
        WHEN a.account_type = 'LIABILITY' AND je.entry_date <= v_month_end
        THEN jl.credit_paisa - jl.debit_paisa
        ELSE 0
      END
    ), 0)::bigint,
    (
      COALESCE(SUM(
        CASE
          WHEN a.account_type = 'ASSET' AND je.entry_date <= v_prev_month_end
          THEN jl.debit_paisa - jl.credit_paisa
          ELSE 0
        END
      ), 0)
      - COALESCE(SUM(
        CASE
          WHEN a.account_type = 'LIABILITY' AND je.entry_date <= v_prev_month_end
          THEN jl.credit_paisa - jl.debit_paisa
          ELSE 0
        END
      ), 0)
    )::bigint,
    COALESCE(SUM(
      CASE
        WHEN a.account_type = 'INCOME'
         AND je.entry_date BETWEEN v_month_start AND v_month_end
        THEN jl.credit_paisa - jl.debit_paisa
        ELSE 0
      END
    ), 0)::bigint,
    COALESCE(SUM(
      CASE
        WHEN a.account_type = 'EXPENSE'
         AND je.entry_date BETWEEN v_month_start AND v_month_end
        THEN jl.debit_paisa - jl.credit_paisa
        ELSE 0
      END
    ), 0)::bigint
  INTO
    v_total_assets_paisa,
    v_total_liab_paisa,
    v_prev_net_worth_paisa,
    v_month_income_paisa,
    v_month_expense_paisa
  FROM public.journal_lines AS jl
  JOIN public.journal_entries AS je
    ON je.id = jl.journal_entry_id
  JOIN public.accounts AS a
    ON a.id = jl.account_id
  WHERE je.family_id = p_family_id
    AND je.status = 'POSTED'
    AND je.entry_date <= v_month_end;

  v_net_worth_paisa     := v_total_assets_paisa - v_total_liab_paisa;
  v_month_surplus_paisa := v_month_income_paisa - v_month_expense_paisa;

  WITH account_balances AS (
    SELECT
      jl.account_id,
      COALESCE(SUM(
        CASE
          WHEN a.account_type = 'ASSET' THEN jl.debit_paisa - jl.credit_paisa
          ELSE jl.credit_paisa - jl.debit_paisa
        END
      ), 0)::bigint AS balance_paisa
    FROM public.journal_lines AS jl
    JOIN public.journal_entries AS je
      ON je.id = jl.journal_entry_id
    JOIN public.accounts AS a
      ON a.id = jl.account_id
    WHERE je.family_id = p_family_id
      AND je.status = 'POSTED'
      AND je.entry_date <= v_month_end
      AND a.family_id = p_family_id
      AND a.account_type IN ('ASSET', 'LIABILITY')
    GROUP BY jl.account_id
  )
  SELECT COALESCE(
    jsonb_agg(
      jsonb_build_object(
        'id', a.id,
        'name', a.name,
        'account_type', a.account_type,
        'subtype', a.subtype,
        'owner_member_id', a.owner_member_id,
        'owner_display_name', fm.display_name,
        'owner_is_active', COALESCE(fm.is_active, true),
        'is_archived', a.is_archived,
        'balance_paisa', COALESCE(ab.balance_paisa, 0)::bigint
      )
      ORDER BY a.account_type ASC, a.subtype ASC, a.sort_order ASC, a.name ASC
    ),
    '[]'::jsonb
  )
  INTO v_accounts
  FROM public.accounts AS a
  LEFT JOIN account_balances AS ab
    ON ab.account_id = a.id
  LEFT JOIN public.family_members AS fm
    ON fm.id = a.owner_member_id
  WHERE a.family_id = p_family_id
    AND a.account_type IN ('ASSET', 'LIABILITY')
    AND (
      (a.is_archived = false AND COALESCE(fm.is_active, true) = true)
      OR COALESCE(ab.balance_paisa, 0) <> 0
    );

  SELECT COALESCE(
    jsonb_agg(
      jsonb_build_object(
        'account_id', cat.account_id,
        'name', cat.name,
        'amount_paisa', cat.amount_paisa
      )
      ORDER BY cat.amount_paisa DESC, cat.name ASC
    ),
    '[]'::jsonb
  )
  INTO v_spending_by_category
  FROM (
    SELECT
      a.id AS account_id,
      a.name,
      COALESCE(SUM(jl.debit_paisa - jl.credit_paisa), 0)::bigint AS amount_paisa
    FROM public.journal_lines AS jl
    JOIN public.journal_entries AS je
      ON je.id = jl.journal_entry_id
    JOIN public.accounts AS a
      ON a.id = jl.account_id
    WHERE je.family_id = p_family_id
      AND je.status = 'POSTED'
      AND je.entry_date BETWEEN v_month_start AND v_month_end
      AND a.family_id = p_family_id
      AND a.account_type = 'EXPENSE'
    GROUP BY a.id, a.name
    HAVING COALESCE(SUM(jl.debit_paisa - jl.credit_paisa), 0) > 0
  ) AS cat;

  SELECT COALESCE(
    jsonb_agg(
      jsonb_build_object(
        'id', re.id,
        'entry_date', to_char(re.entry_date, 'YYYY-MM-DD'),
        'tx_kind', re.tx_kind,
        'transfer_subtype', re.transfer_subtype,
        'description', re.description,
        'amount_paisa', re.amount_paisa,
        'primary_account_name', re.primary_account_name,
        'secondary_account_name', re.secondary_account_name,
        'attributed_member_id', re.attributed_member_id,
        'attributed_member_name', re.attributed_member_name,
        'created_by_member_id', re.created_by_member_id,
        'created_at', re.created_at,
        'funding_splits', re.funding_splits
      )
      ORDER BY re.entry_date DESC, re.created_at DESC, re.id DESC
    ),
    '[]'::jsonb
  )
  INTO v_recent_entries
  FROM (
    SELECT
      je.id,
      je.entry_date,
      je.tx_kind,
      je.transfer_subtype,
      je.description,
      COALESCE(SUM(jl.debit_paisa), 0)::bigint AS amount_paisa,
      COALESCE(
        CASE je.tx_kind
          WHEN 'INCOME' THEN (
            SELECT a2.name
            FROM public.journal_lines AS jl2
            JOIN public.accounts AS a2 ON a2.id = jl2.account_id
            WHERE jl2.journal_entry_id = je.id AND jl2.credit_paisa > 0
            ORDER BY (a2.account_type = 'INCOME') DESC, jl2.credit_paisa DESC, a2.name ASC
            LIMIT 1
          )
          WHEN 'EXPENSE' THEN (
            SELECT a2.name
            FROM public.journal_lines AS jl2
            JOIN public.accounts AS a2 ON a2.id = jl2.account_id
            WHERE jl2.journal_entry_id = je.id AND jl2.debit_paisa > 0
            ORDER BY (a2.account_type = 'EXPENSE') DESC, jl2.debit_paisa DESC, a2.name ASC
            LIMIT 1
          )
          WHEN 'TRANSFER' THEN (
            SELECT CASE
              WHEN COUNT(*) = 0 THEN ''
              WHEN COUNT(*) = 1 THEN (array_agg(a2.name ORDER BY jl2.credit_paisa DESC, a2.name ASC))[1]
              WHEN COUNT(*) = 2 THEN
                (array_agg(a2.name ORDER BY jl2.credit_paisa DESC, a2.name ASC))[1]
                || ' + '
                || (array_agg(a2.name ORDER BY jl2.credit_paisa DESC, a2.name ASC))[2]
              ELSE
                (array_agg(a2.name ORDER BY jl2.credit_paisa DESC, a2.name ASC))[1]
                || ' +' || (COUNT(*) - 1)::text
            END
            FROM public.journal_lines AS jl2
            JOIN public.accounts AS a2 ON a2.id = jl2.account_id
            WHERE jl2.journal_entry_id = je.id AND jl2.credit_paisa > 0
          )
          WHEN 'LOAN_BORROW' THEN (
            SELECT a2.name
            FROM public.journal_lines AS jl2
            JOIN public.accounts AS a2 ON a2.id = jl2.account_id
            WHERE jl2.journal_entry_id = je.id AND jl2.credit_paisa > 0
            ORDER BY (a2.account_type = 'LIABILITY') DESC, jl2.credit_paisa DESC, a2.name ASC
            LIMIT 1
          )
          WHEN 'LOAN_REPAYMENT' THEN (
            SELECT a2.name
            FROM public.journal_lines AS jl2
            JOIN public.accounts AS a2 ON a2.id = jl2.account_id
            WHERE jl2.journal_entry_id = je.id AND jl2.debit_paisa > 0
            ORDER BY (a2.account_type = 'LIABILITY') DESC, jl2.debit_paisa DESC, a2.name ASC
            LIMIT 1
          )
          ELSE (
            SELECT a2.name
            FROM public.journal_lines AS jl2
            JOIN public.accounts AS a2 ON a2.id = jl2.account_id
            WHERE jl2.journal_entry_id = je.id
            ORDER BY (a2.account_type <> 'EQUITY') DESC, jl2.debit_paisa DESC, jl2.credit_paisa DESC, a2.name ASC
            LIMIT 1
          )
        END,
        ''
      ) AS primary_account_name,
      COALESCE(
        CASE je.tx_kind
          WHEN 'INCOME' THEN (
            SELECT a2.name
            FROM public.journal_lines AS jl2
            JOIN public.accounts AS a2 ON a2.id = jl2.account_id
            WHERE jl2.journal_entry_id = je.id AND jl2.debit_paisa > 0
            ORDER BY (a2.account_type = 'ASSET') DESC, jl2.debit_paisa DESC, a2.name ASC
            LIMIT 1
          )
          WHEN 'EXPENSE' THEN (
            SELECT CASE
              WHEN COUNT(*) = 0 THEN ''
              WHEN COUNT(*) = 1 THEN (array_agg(a2.name ORDER BY jl2.credit_paisa DESC, a2.name ASC))[1]
              WHEN COUNT(*) = 2 THEN
                (array_agg(a2.name ORDER BY jl2.credit_paisa DESC, a2.name ASC))[1]
                || ' + '
                || (array_agg(a2.name ORDER BY jl2.credit_paisa DESC, a2.name ASC))[2]
              ELSE
                (array_agg(a2.name ORDER BY jl2.credit_paisa DESC, a2.name ASC))[1]
                || ' +' || (COUNT(*) - 1)::text
            END
            FROM public.journal_lines AS jl2
            JOIN public.accounts AS a2 ON a2.id = jl2.account_id
            WHERE jl2.journal_entry_id = je.id AND jl2.credit_paisa > 0
          )
          WHEN 'TRANSFER' THEN (
            SELECT a2.name
            FROM public.journal_lines AS jl2
            JOIN public.accounts AS a2 ON a2.id = jl2.account_id
            WHERE jl2.journal_entry_id = je.id AND jl2.debit_paisa > 0
            ORDER BY jl2.debit_paisa DESC, a2.name ASC
            LIMIT 1
          )
          WHEN 'LOAN_BORROW' THEN (
            SELECT a2.name
            FROM public.journal_lines AS jl2
            JOIN public.accounts AS a2 ON a2.id = jl2.account_id
            WHERE jl2.journal_entry_id = je.id AND jl2.debit_paisa > 0
            ORDER BY (a2.account_type = 'ASSET') DESC, jl2.debit_paisa DESC, a2.name ASC
            LIMIT 1
          )
          WHEN 'LOAN_REPAYMENT' THEN (
            SELECT CASE
              WHEN COUNT(*) = 0 THEN ''
              WHEN COUNT(*) = 1 THEN (array_agg(a2.name ORDER BY (a2.account_type = 'ASSET') DESC, jl2.credit_paisa DESC, a2.name ASC))[1]
              WHEN COUNT(*) = 2 THEN
                (array_agg(a2.name ORDER BY (a2.account_type = 'ASSET') DESC, jl2.credit_paisa DESC, a2.name ASC))[1]
                || ' + '
                || (array_agg(a2.name ORDER BY (a2.account_type = 'ASSET') DESC, jl2.credit_paisa DESC, a2.name ASC))[2]
              ELSE
                (array_agg(a2.name ORDER BY (a2.account_type = 'ASSET') DESC, jl2.credit_paisa DESC, a2.name ASC))[1]
                || ' +' || (COUNT(*) - 1)::text
            END
            FROM public.journal_lines AS jl2
            JOIN public.accounts AS a2 ON a2.id = jl2.account_id
            WHERE jl2.journal_entry_id = je.id AND jl2.credit_paisa > 0
          )
          ELSE (
            SELECT a2.name
            FROM public.journal_lines AS jl2
            JOIN public.accounts AS a2 ON a2.id = jl2.account_id
            WHERE jl2.journal_entry_id = je.id
            ORDER BY (a2.account_type = 'EQUITY') DESC, jl2.credit_paisa DESC, jl2.debit_paisa DESC, a2.name ASC
            LIMIT 1
          )
        END,
        ''
      ) AS secondary_account_name,
      je.attributed_member_id,
      am.display_name AS attributed_member_name,
      je.created_by_member_id,
      je.created_at,
      CASE
        WHEN je.tx_kind IN ('EXPENSE', 'TRANSFER', 'LOAN_REPAYMENT') THEN COALESCE(
          (
            SELECT jsonb_agg(
              jsonb_build_object(
                'account_id', a2.id,
                'account_name', a2.name,
                'amount_paisa', jl2.credit_paisa
              )
              ORDER BY jl2.credit_paisa DESC, a2.name ASC
            )
            FROM public.journal_lines AS jl2
            JOIN public.accounts AS a2 ON a2.id = jl2.account_id
            WHERE jl2.journal_entry_id = je.id
              AND jl2.credit_paisa > 0
          ),
          '[]'::jsonb
        )
        ELSE '[]'::jsonb
      END AS funding_splits
    FROM public.journal_entries AS je
    JOIN public.family_members AS am
      ON am.id = je.attributed_member_id
    JOIN public.journal_lines AS jl
      ON jl.journal_entry_id = je.id
    WHERE je.family_id = p_family_id
      AND je.status = 'POSTED'
    GROUP BY
      je.id,
      je.entry_date,
      je.tx_kind,
      je.transfer_subtype,
      je.description,
      je.attributed_member_id,
      am.display_name,
      je.created_by_member_id,
      je.created_at
    ORDER BY je.entry_date DESC, je.created_at DESC, je.id DESC
    LIMIT 10
  ) AS re;

  RETURN jsonb_build_object(
    'year_month', p_year_month,
    'total_assets_paisa', v_total_assets_paisa,
    'total_liabilities_paisa', v_total_liab_paisa,
    'net_worth_paisa', v_net_worth_paisa,
    'prev_month_net_worth_paisa', v_prev_net_worth_paisa,
    'month_income_paisa', v_month_income_paisa,
    'month_expense_paisa', v_month_expense_paisa,
    'month_surplus_paisa', v_month_surplus_paisa,
    'accounts', v_accounts,
    'spending_by_category', v_spending_by_category,
    'recent_entries', v_recent_entries
  );
END;
$$;

REVOKE ALL ON FUNCTION public.get_dashboard_summary(uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_dashboard_summary(uuid, text) TO authenticated;

-- ===== 202612030022_personal_dues_enums.sql =====

-- ধার-দেনা ও আমানত (personal dues), part 1: new enum values.
-- Kept in its own migration because a new enum value cannot be used in the
-- same transaction that adds it.

ALTER TYPE public.account_subtype ADD VALUE IF NOT EXISTS 'RECEIVABLE';
ALTER TYPE public.account_subtype ADD VALUE IF NOT EXISTS 'PAYABLE';
ALTER TYPE public.account_subtype ADD VALUE IF NOT EXISTS 'DEPOSIT_HELD';
ALTER TYPE public.transfer_subtype ADD VALUE IF NOT EXISTS 'PERSONAL_DUE';

-- ===== 202612030023_personal_dues.sql =====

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

-- ===== 202612030024_edit_personal_due.sql =====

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


-- 202612030022_transfer_fees.sql
-- Optional transfer fee (bank / MFS charge) support inside TRANSFER journal entries.
-- Extra-fee accounting: Dr Destination = amount, Dr Fee Expense = fee, Cr Source(s) = amount + fee.

-- Drop prior parameter signatures cleanly to prevent PostgREST PGRST203 overload ambiguity.
DROP FUNCTION IF EXISTS public._post_transaction_internal(
  public.family_members, uuid, uuid, date, public.tx_kind, bigint, uuid, uuid, text, bigint, uuid, uuid, uuid, boolean, jsonb
);
DROP FUNCTION IF EXISTS public.post_transaction(
  uuid, uuid, date, public.tx_kind, bigint, uuid, uuid, text, bigint, uuid, uuid, jsonb
);

-- ---------------------------------------------------------------------------
-- 1. _post_transaction_internal (with p_fee_paisa & p_fee_expense_account_id)
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public._post_transaction_internal(
  p_caller public.family_members,
  p_family_id uuid,
  p_client_tx_id uuid,
  p_entry_date date,
  p_tx_kind public.tx_kind,
  p_amount_paisa bigint,
  p_from_account_id uuid,
  p_to_account_id uuid,
  p_description text DEFAULT '',
  p_interest_paisa bigint DEFAULT 0,
  p_interest_expense_account_id uuid DEFAULT NULL,
  p_attributed_member_id uuid DEFAULT NULL,
  p_replaces_entry_id uuid DEFAULT NULL,
  p_allow_idempotent boolean DEFAULT true,
  p_funding_splits jsonb DEFAULT NULL,
  p_fee_paisa bigint DEFAULT 0,
  p_fee_expense_account_id uuid DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_existing_entry_id    uuid;
  v_from_acc             public.accounts;
  v_to_acc               public.accounts;
  v_interest_acc         public.accounts;
  v_fee_acc              public.accounts;
  v_attributed_member_id uuid;
  v_transfer_subtype     public.transfer_subtype;
  v_item_subtype         public.transfer_subtype;
  v_entry_id             uuid;
  v_description          text;
  v_lock_ids             uuid[];
  v_from_is_liquid       boolean;
  v_to_is_liquid         boolean;
  v_has_splits           boolean := false;
  v_split_elem           jsonb;
  v_split_acc_text       text;
  v_split_acc_id         uuid;
  v_split_amt_text       text;
  v_split_amt            bigint;
  v_split_account_ids    uuid[] := ARRAY[]::uuid[];
  v_split_amounts        bigint[] := ARRAY[]::bigint[];
  v_split_sum            bigint := 0;
  v_expected_total       bigint := 0;
  v_i                    int;
BEGIN
  IF p_caller.id IS NULL OR p_caller.family_id IS DISTINCT FROM p_family_id THEN
    RAISE EXCEPTION 'FORBIDDEN_NOT_MEMBER: Caller is not an active member of this family';
  END IF;

  IF p_client_tx_id IS NULL THEN
    RAISE EXCEPTION 'INVALID_INPUT: p_client_tx_id is required';
  END IF;

  SELECT je.id
  INTO v_existing_entry_id
  FROM public.journal_entries AS je
  WHERE je.family_id = p_family_id
    AND je.client_tx_id = p_client_tx_id;

  IF v_existing_entry_id IS NOT NULL THEN
    IF p_allow_idempotent THEN
      RETURN v_existing_entry_id;
    END IF;
    RAISE EXCEPTION 'DUPLICATE_CLIENT_TX_ID: client_tx_id % already exists in this family', p_client_tx_id;
  END IF;

  IF p_funding_splits IS NOT NULL AND jsonb_typeof(p_funding_splits) <> 'null' THEN
    IF jsonb_typeof(p_funding_splits) <> 'array' THEN
      RAISE EXCEPTION 'INVALID_INPUT: p_funding_splits must be a JSON array';
    END IF;
    IF jsonb_array_length(p_funding_splits) > 0 THEN
      v_has_splits := true;
    END IF;
  END IF;

  IF p_entry_date IS NULL OR p_tx_kind IS NULL OR p_to_account_id IS NULL THEN
    RAISE EXCEPTION 'INVALID_INPUT: entry_date, tx_kind, and to_account_id are required';
  END IF;

  IF NOT v_has_splits AND p_from_account_id IS NULL THEN
    RAISE EXCEPTION 'INVALID_INPUT: from_account_id is required';
  END IF;

  IF p_tx_kind IN ('OPENING_BALANCE', 'REVALUATION') THEN
    RAISE EXCEPTION 'USE_DEDICATED_RPC: tx_kind % must use its dedicated RPC', p_tx_kind;
  END IF;

  IF v_has_splits AND p_tx_kind NOT IN ('EXPENSE', 'TRANSFER', 'LOAN_REPAYMENT') THEN
    RAISE EXCEPTION 'INVALID_INPUT: Split funding is only supported for EXPENSE, TRANSFER, and LOAN_REPAYMENT';
  END IF;

  IF p_amount_paisa IS NULL OR p_amount_paisa <= 0 THEN
    RAISE EXCEPTION 'INVALID_AMOUNT: p_amount_paisa must be greater than 0';
  END IF;

  IF p_interest_paisa IS NULL OR p_interest_paisa < 0 THEN
    RAISE EXCEPTION 'INVALID_AMOUNT: p_interest_paisa must be >= 0';
  END IF;

  IF p_tx_kind <> 'LOAN_REPAYMENT' AND p_interest_paisa > 0 THEN
    RAISE EXCEPTION 'INVALID_AMOUNT: p_interest_paisa is only valid for LOAN_REPAYMENT';
  END IF;

  IF p_fee_paisa IS NULL OR p_fee_paisa < 0 THEN
    RAISE EXCEPTION 'INVALID_AMOUNT: p_fee_paisa must be >= 0';
  END IF;

  IF p_tx_kind <> 'TRANSFER' AND p_fee_paisa > 0 THEN
    RAISE EXCEPTION 'INVALID_AMOUNT: p_fee_paisa is only valid for TRANSFER';
  END IF;

  v_expected_total := p_amount_paisa
    + CASE
        WHEN p_tx_kind = 'LOAN_REPAYMENT' THEN COALESCE(p_interest_paisa, 0)
        WHEN p_tx_kind = 'TRANSFER' THEN COALESCE(p_fee_paisa, 0)
        ELSE 0
      END;

  IF v_has_splits THEN
    FOR v_split_elem IN
      SELECT value FROM jsonb_array_elements(p_funding_splits) AS t(value)
    LOOP
      IF jsonb_typeof(v_split_elem) <> 'object' THEN
        RAISE EXCEPTION 'INVALID_INPUT: Each split payment entry must be a JSON object';
      END IF;
      v_split_acc_text := NULLIF(btrim(v_split_elem->>'account_id', E' \t\r\n'), '');
      v_split_amt_text := NULLIF(btrim(v_split_elem->>'amount_paisa', E' \t\r\n'), '');
      IF v_split_acc_text IS NULL OR v_split_amt_text IS NULL THEN
        RAISE EXCEPTION 'INVALID_INPUT: Each split payment requires account_id and amount_paisa';
      END IF;
      v_split_acc_id := v_split_acc_text::uuid;
      v_split_amt := v_split_amt_text::bigint;

      IF v_split_amt <= 0 THEN
        RAISE EXCEPTION 'INVALID_AMOUNT: Every split payment amount must be greater than 0';
      END IF;
      IF v_split_acc_id = p_to_account_id THEN
        RAISE EXCEPTION 'SAME_ACCOUNT: Source and destination accounts must be different';
      END IF;
      IF v_split_acc_id = ANY(v_split_account_ids) THEN
        RAISE EXCEPTION 'DUPLICATE_SPLIT_ACCOUNT: Each split account may appear only once';
      END IF;

      v_split_account_ids := array_append(v_split_account_ids, v_split_acc_id);
      v_split_amounts := array_append(v_split_amounts, v_split_amt);
      v_split_sum := v_split_sum + v_split_amt;
    END LOOP;

    IF v_split_sum <> v_expected_total THEN
      RAISE EXCEPTION 'SPLIT_SUM_MISMATCH: Split payment total (%) must equal total payment (%)',
        v_split_sum, v_expected_total;
    END IF;
  ELSE
    IF p_from_account_id = p_to_account_id THEN
      RAISE EXCEPTION 'SAME_ACCOUNT: Source and destination accounts must be different';
    END IF;
    v_split_account_ids := ARRAY[p_from_account_id];
    v_split_amounts := ARRAY[v_expected_total];
  END IF;

  -- Enforce sequential month lock before reading/locking accounts.
  PERFORM public._assert_entry_date_unlocked(p_family_id, p_entry_date);

  -- Lock all involved accounts in ascending UUID order to prevent deadlocks with update_account.
  v_lock_ids := array_cat(ARRAY[p_to_account_id], v_split_account_ids);
  IF p_tx_kind = 'LOAN_REPAYMENT' AND p_interest_paisa > 0 THEN
    IF p_interest_expense_account_id IS NULL THEN
      RAISE EXCEPTION 'INVALID_INPUT: p_interest_expense_account_id is required when p_interest_paisa > 0';
    END IF;
    v_lock_ids := array_append(v_lock_ids, p_interest_expense_account_id);
  END IF;

  IF p_tx_kind = 'TRANSFER' AND p_fee_paisa > 0 THEN
    IF p_fee_expense_account_id IS NULL THEN
      RAISE EXCEPTION 'INVALID_INPUT: p_fee_expense_account_id is required when p_fee_paisa > 0';
    END IF;
    v_lock_ids := array_append(v_lock_ids, p_fee_expense_account_id);
  END IF;

  PERFORM 1
  FROM public.accounts AS a
  WHERE a.id = ANY(v_lock_ids)
  ORDER BY a.id
  FOR SHARE;

  SELECT * INTO v_to_acc FROM public.accounts WHERE id = p_to_account_id;
  IF v_to_acc.id IS NULL OR v_to_acc.family_id IS DISTINCT FROM p_family_id THEN
    RAISE EXCEPTION 'ACCOUNT_NOT_IN_FAMILY: Destination account does not belong to this family';
  END IF;
  IF v_to_acc.is_archived THEN
    RAISE EXCEPTION 'ACCOUNT_ARCHIVED: Destination account is archived';
  END IF;

  IF p_tx_kind = 'LOAN_REPAYMENT' AND p_interest_paisa > 0 THEN
    SELECT * INTO v_interest_acc FROM public.accounts WHERE id = p_interest_expense_account_id;
    IF v_interest_acc.id IS NULL OR v_interest_acc.family_id IS DISTINCT FROM p_family_id THEN
      RAISE EXCEPTION 'ACCOUNT_NOT_IN_FAMILY: Interest expense account does not belong to this family';
    END IF;
    IF v_interest_acc.is_archived THEN
      RAISE EXCEPTION 'ACCOUNT_ARCHIVED: Interest expense account is archived';
    END IF;
    IF NOT (v_interest_acc.account_type = 'EXPENSE' AND v_interest_acc.subtype = 'CATEGORY') THEN
      RAISE EXCEPTION 'INVALID_ACCOUNT_PAIRING: Interest account must be an EXPENSE(CATEGORY) account';
    END IF;
  END IF;

  IF p_tx_kind = 'TRANSFER' AND p_fee_paisa > 0 THEN
    SELECT * INTO v_fee_acc FROM public.accounts WHERE id = p_fee_expense_account_id;
    IF v_fee_acc.id IS NULL OR v_fee_acc.family_id IS DISTINCT FROM p_family_id THEN
      RAISE EXCEPTION 'ACCOUNT_NOT_IN_FAMILY: Transfer fee account does not belong to this family';
    END IF;
    IF v_fee_acc.is_archived THEN
      RAISE EXCEPTION 'ACCOUNT_ARCHIVED: Transfer fee account is archived';
    END IF;
    IF NOT (v_fee_acc.account_type = 'EXPENSE' AND v_fee_acc.subtype = 'CATEGORY') THEN
      RAISE EXCEPTION 'INVALID_ACCOUNT_PAIRING: Transfer fee account must be an EXPENSE(CATEGORY) account';
    END IF;
  END IF;

  -- Validate attributed_member_id based on caller role.
  IF p_caller.role = 'MEMBER' THEN
    IF p_attributed_member_id IS NOT NULL AND p_attributed_member_id <> p_caller.id THEN
      RAISE EXCEPTION 'FORBIDDEN_ATTRIBUTION: Members cannot attribute entries to another member';
    END IF;
    v_attributed_member_id := p_caller.id;
  ELSE
    v_attributed_member_id := COALESCE(p_attributed_member_id, p_caller.id);
    IF NOT EXISTS (
      SELECT 1
      FROM public.family_members AS fm
      WHERE fm.id = v_attributed_member_id
        AND fm.family_id = p_family_id
    ) THEN
      RAISE EXCEPTION 'INVALID_ATTRIBUTED_MEMBER: Attributed member does not belong to this family';
    END IF;
  END IF;

  v_to_is_liquid := (v_to_acc.account_type = 'ASSET' AND v_to_acc.subtype IN ('CASH', 'BANK', 'MFS'));
  v_transfer_subtype := NULL;

  FOR v_i IN 1..array_length(v_split_account_ids, 1) LOOP
    SELECT * INTO v_from_acc FROM public.accounts WHERE id = v_split_account_ids[v_i];
    IF v_from_acc.id IS NULL OR v_from_acc.family_id IS DISTINCT FROM p_family_id THEN
      RAISE EXCEPTION 'ACCOUNT_NOT_IN_FAMILY: Source account does not belong to this family';
    END IF;
    IF v_from_acc.is_archived THEN
      RAISE EXCEPTION 'ACCOUNT_ARCHIVED: Source account is archived';
    END IF;

    v_from_is_liquid := (v_from_acc.account_type = 'ASSET' AND v_from_acc.subtype IN ('CASH', 'BANK', 'MFS'));

    IF p_tx_kind = 'INCOME' THEN
      IF NOT (v_from_acc.account_type = 'INCOME' AND v_from_acc.subtype = 'CATEGORY' AND v_to_is_liquid) THEN
        RAISE EXCEPTION 'INVALID_ACCOUNT_PAIRING: INCOME requires from=INCOME(CATEGORY) and to=liquid ASSET';
      END IF;
      IF p_caller.role = 'MEMBER' AND (v_to_acc.owner_member_id IS NOT NULL AND v_to_acc.owner_member_id <> p_caller.id) THEN
        RAISE EXCEPTION 'FORBIDDEN_ACCOUNT_OR_TX: Members can only record income into own or joint liquid accounts';
      END IF;

    ELSIF p_tx_kind = 'EXPENSE' THEN
      IF NOT (
        (v_from_is_liquid OR (v_from_acc.account_type = 'LIABILITY' AND v_from_acc.subtype = 'CREDIT_CARD'))
        AND v_to_acc.account_type = 'EXPENSE'
        AND v_to_acc.subtype = 'CATEGORY'
      ) THEN
        RAISE EXCEPTION 'INVALID_ACCOUNT_PAIRING: EXPENSE requires from=liquid ASSET or CREDIT_CARD and to=EXPENSE(CATEGORY)';
      END IF;
      IF p_caller.role = 'MEMBER' THEN
        IF NOT v_from_is_liquid OR (v_from_acc.owner_member_id IS NOT NULL AND v_from_acc.owner_member_id <> p_caller.id) THEN
          RAISE EXCEPTION 'FORBIDDEN_ACCOUNT_OR_TX: Members can only record expenses from own or joint liquid accounts';
        END IF;
      END IF;

    ELSIF p_tx_kind = 'TRANSFER' THEN
      v_item_subtype := NULL;
      IF v_from_is_liquid AND v_to_acc.account_type = 'LIABILITY' AND v_to_acc.subtype = 'CREDIT_CARD' THEN
        v_item_subtype := 'CREDIT_CARD_PAYMENT';
        IF p_caller.role <> 'HEAD' THEN
          RAISE EXCEPTION 'FORBIDDEN_ACCOUNT_OR_TX: Only family head can post credit card payments';
        END IF;

      ELSIF (v_from_is_liquid AND v_to_acc.account_type = 'ASSET' AND v_to_acc.subtype = 'SAVINGS')
         OR (v_from_acc.account_type = 'ASSET' AND v_from_acc.subtype = 'SAVINGS' AND v_to_is_liquid) THEN
        v_item_subtype := 'SAVINGS_CONTRIBUTION';
        IF p_caller.role <> 'HEAD' THEN
          RAISE EXCEPTION 'FORBIDDEN_ACCOUNT_OR_TX: Only family head can post savings contributions or maturity returns';
        END IF;

      ELSIF (v_from_is_liquid AND v_to_acc.account_type = 'ASSET' AND v_to_acc.subtype = 'FIXED_ASSET')
         OR (v_from_acc.account_type = 'ASSET' AND v_from_acc.subtype = 'FIXED_ASSET' AND v_to_is_liquid) THEN
        v_item_subtype := 'ASSET_PURCHASE';
        IF p_caller.role <> 'HEAD' THEN
          RAISE EXCEPTION 'FORBIDDEN_ACCOUNT_OR_TX: Only family head can post fixed asset purchases or disposals';
        END IF;

      ELSIF v_from_is_liquid AND v_to_is_liquid THEN
        IF v_from_acc.owner_member_id IS NOT DISTINCT FROM v_to_acc.owner_member_id THEN
          v_item_subtype := 'SELF_TRANSFER';
        ELSE
          v_item_subtype := 'MEMBER_TRANSFER';
        END IF;
        IF p_caller.role = 'MEMBER' AND (v_from_acc.owner_member_id IS NOT NULL AND v_from_acc.owner_member_id <> p_caller.id) THEN
          RAISE EXCEPTION 'FORBIDDEN_ACCOUNT_OR_TX: Members can only transfer from own or joint liquid accounts';
        END IF;

      ELSE
        RAISE EXCEPTION 'INVALID_ACCOUNT_PAIRING: Unsupported account pairing for TRANSFER';
      END IF;

      IF v_transfer_subtype IS NULL THEN
        v_transfer_subtype := v_item_subtype;
      ELSIF v_transfer_subtype IN ('SELF_TRANSFER', 'MEMBER_TRANSFER')
        AND v_item_subtype IN ('SELF_TRANSFER', 'MEMBER_TRANSFER') THEN
        IF v_item_subtype = 'MEMBER_TRANSFER' THEN
          v_transfer_subtype := 'MEMBER_TRANSFER';
        END IF;
      ELSIF v_transfer_subtype <> v_item_subtype THEN
        RAISE EXCEPTION 'INVALID_ACCOUNT_PAIRING: All split accounts in a transfer must share the same transfer type';
      END IF;

    ELSIF p_tx_kind = 'LOAN_BORROW' THEN
      IF p_caller.role <> 'HEAD' THEN
        RAISE EXCEPTION 'FORBIDDEN_ACCOUNT_OR_TX: Only family head can record loan borrowings';
      END IF;
      IF NOT (v_from_acc.account_type = 'LIABILITY' AND v_from_acc.subtype = 'LOAN' AND v_to_is_liquid) THEN
        RAISE EXCEPTION 'INVALID_ACCOUNT_PAIRING: LOAN_BORROW requires from=LIABILITY(LOAN) and to=liquid ASSET';
      END IF;

    ELSIF p_tx_kind = 'LOAN_REPAYMENT' THEN
      IF p_caller.role <> 'HEAD' THEN
        RAISE EXCEPTION 'FORBIDDEN_ACCOUNT_OR_TX: Only family head can record loan repayments';
      END IF;
      IF NOT (v_from_is_liquid AND v_to_acc.account_type = 'LIABILITY' AND v_to_acc.subtype = 'LOAN') THEN
        RAISE EXCEPTION 'INVALID_ACCOUNT_PAIRING: LOAN_REPAYMENT requires from=liquid ASSET and to=LIABILITY(LOAN)';
      END IF;
    END IF;
  END LOOP;

  v_description := COALESCE(btrim(p_description, E' \t\r\n'), '');

  INSERT INTO public.journal_entries (
    family_id,
    client_tx_id,
    entry_date,
    tx_kind,
    transfer_subtype,
    description,
    created_by_member_id,
    attributed_member_id,
    replaces_entry_id
  ) VALUES (
    p_family_id,
    p_client_tx_id,
    p_entry_date,
    p_tx_kind,
    v_transfer_subtype,
    v_description,
    p_caller.id,
    v_attributed_member_id,
    p_replaces_entry_id
  )
  ON CONFLICT (family_id, client_tx_id) DO NOTHING
  RETURNING id INTO v_entry_id;

  IF v_entry_id IS NULL THEN
    SELECT je.id
    INTO v_existing_entry_id
    FROM public.journal_entries AS je
    WHERE je.family_id = p_family_id
      AND je.client_tx_id = p_client_tx_id;

    IF p_allow_idempotent AND v_existing_entry_id IS NOT NULL THEN
      RETURN v_existing_entry_id;
    END IF;
    RAISE EXCEPTION 'DUPLICATE_CLIENT_TX_ID: client_tx_id % already exists in this family', p_client_tx_id;
  END IF;

  -- Debit line(s)
  INSERT INTO public.journal_lines (journal_entry_id, account_id, debit_paisa, credit_paisa)
  VALUES (v_entry_id, p_to_account_id, p_amount_paisa, 0);

  IF p_tx_kind = 'LOAN_REPAYMENT' AND p_interest_paisa > 0 THEN
    INSERT INTO public.journal_lines (journal_entry_id, account_id, debit_paisa, credit_paisa)
    VALUES (v_entry_id, p_interest_expense_account_id, p_interest_paisa, 0);
  END IF;

  IF p_tx_kind = 'TRANSFER' AND p_fee_paisa > 0 THEN
    INSERT INTO public.journal_lines (journal_entry_id, account_id, debit_paisa, credit_paisa)
    VALUES (v_entry_id, p_fee_expense_account_id, p_fee_paisa, 0);
  END IF;

  -- Credit line(s): 1 line for single source or N lines for split funding
  FOR v_i IN 1..array_length(v_split_account_ids, 1) LOOP
    INSERT INTO public.journal_lines (journal_entry_id, account_id, debit_paisa, credit_paisa)
    VALUES (v_entry_id, v_split_account_ids[v_i], 0, v_split_amounts[v_i]);
  END LOOP;

  RETURN v_entry_id;
END;
$$;

REVOKE ALL ON FUNCTION public._post_transaction_internal(
  public.family_members, uuid, uuid, date, public.tx_kind, bigint, uuid, uuid, text, bigint, uuid, uuid, uuid, boolean, jsonb, bigint, uuid
) FROM PUBLIC, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 2. post_transaction
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.post_transaction(
  p_family_id uuid,
  p_client_tx_id uuid,
  p_entry_date date,
  p_tx_kind public.tx_kind,
  p_amount_paisa bigint,
  p_from_account_id uuid,
  p_to_account_id uuid,
  p_description text DEFAULT '',
  p_interest_paisa bigint DEFAULT 0,
  p_interest_expense_account_id uuid DEFAULT NULL,
  p_attributed_member_id uuid DEFAULT NULL,
  p_funding_splits jsonb DEFAULT NULL,
  p_fee_paisa bigint DEFAULT 0,
  p_fee_expense_account_id uuid DEFAULT NULL
)
RETURNS uuid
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
    RAISE EXCEPTION 'FORBIDDEN_NOT_MEMBER: User is not an active member of this family';
  END IF;

  RETURN public._post_transaction_internal(
    p_caller => v_caller,
    p_family_id => p_family_id,
    p_client_tx_id => p_client_tx_id,
    p_entry_date => p_entry_date,
    p_tx_kind => p_tx_kind,
    p_amount_paisa => p_amount_paisa,
    p_from_account_id => p_from_account_id,
    p_to_account_id => p_to_account_id,
    p_description => p_description,
    p_interest_paisa => p_interest_paisa,
    p_interest_expense_account_id => p_interest_expense_account_id,
    p_attributed_member_id => p_attributed_member_id,
    p_replaces_entry_id => NULL,
    p_allow_idempotent => true,
    p_funding_splits => p_funding_splits,
    p_fee_paisa => p_fee_paisa,
    p_fee_expense_account_id => p_fee_expense_account_id
  );
END;
$$;

REVOKE ALL ON FUNCTION public.post_transaction(
  uuid, uuid, date, public.tx_kind, bigint, uuid, uuid, text, bigint, uuid, uuid, jsonb, bigint, uuid
) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.post_transaction(
  uuid, uuid, date, public.tx_kind, bigint, uuid, uuid, text, bigint, uuid, uuid, jsonb, bigint, uuid
) TO authenticated;

-- ---------------------------------------------------------------------------
-- 3. void_or_replace_transaction
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.void_or_replace_transaction(
  p_entry_id uuid,
  p_new_client_tx_id uuid DEFAULT NULL,
  p_replacement jsonb DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_existing                 public.journal_entries;
  v_caller                   public.family_members;
  v_new_entry_id             uuid;
  v_new_client_tx_id         uuid;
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

  IF v_existing.status = 'VOIDED' THEN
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

  v_new_client_tx_id := COALESCE(
    p_new_client_tx_id,
    NULLIF(btrim(p_replacement->>'client_tx_id', E' \t\r\n'), '')::uuid,
    gen_random_uuid()
  );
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

  RETURN v_new_entry_id;
END;
$$;

REVOKE ALL ON FUNCTION public.void_or_replace_transaction(uuid, uuid, jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.void_or_replace_transaction(uuid, uuid, jsonb) TO authenticated;

-- ---------------------------------------------------------------------------
-- 4. get_dashboard_summary (expose transfer fee fields & clean principal amount)
-- ---------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.get_dashboard_summary(
  p_family_id uuid,
  p_year_month text
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_caller               public.family_members;
  v_month_start          date;
  v_month_end            date;
  v_prev_month_end       date;
  v_total_assets_paisa   bigint := 0;
  v_total_liab_paisa     bigint := 0;
  v_net_worth_paisa      bigint := 0;
  v_prev_net_worth_paisa bigint := 0;
  v_month_income_paisa   bigint := 0;
  v_month_expense_paisa  bigint := 0;
  v_month_surplus_paisa  bigint := 0;
  v_accounts             jsonb;
  v_spending_by_category jsonb;
  v_recent_entries       jsonb;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;

  IF p_family_id IS NULL THEN
    RAISE EXCEPTION 'INVALID_INPUT: p_family_id is required';
  END IF;

  v_caller := public.current_active_member(p_family_id);
  IF v_caller.id IS NULL THEN
    RAISE EXCEPTION 'FORBIDDEN_NOT_MEMBER: User is not an active member of this family';
  END IF;

  IF p_year_month IS NULL
    OR length(p_year_month) <> 7
    OR p_year_month !~ '^\d{4}-(0[1-9]|1[0-2])$' THEN
    RAISE EXCEPTION 'INVALID_YEAR_MONTH: year_month must match YYYY-MM';
  END IF;

  v_month_start    := to_date(p_year_month || '-01', 'YYYY-MM-DD');
  v_month_end      := (v_month_start + interval '1 month' - interval '1 day')::date;
  v_prev_month_end := (v_month_start - interval '1 day')::date;

  SELECT
    COALESCE(SUM(
      CASE
        WHEN a.account_type = 'ASSET' AND je.entry_date <= v_month_end
        THEN jl.debit_paisa - jl.credit_paisa
        ELSE 0
      END
    ), 0)::bigint,
    COALESCE(SUM(
      CASE
        WHEN a.account_type = 'LIABILITY' AND je.entry_date <= v_month_end
        THEN jl.credit_paisa - jl.debit_paisa
        ELSE 0
      END
    ), 0)::bigint,
    (
      COALESCE(SUM(
        CASE
          WHEN a.account_type = 'ASSET' AND je.entry_date <= v_prev_month_end
          THEN jl.debit_paisa - jl.credit_paisa
          ELSE 0
        END
      ), 0)
      - COALESCE(SUM(
        CASE
          WHEN a.account_type = 'LIABILITY' AND je.entry_date <= v_prev_month_end
          THEN jl.credit_paisa - jl.debit_paisa
          ELSE 0
        END
      ), 0)
    )::bigint,
    COALESCE(SUM(
      CASE
        WHEN a.account_type = 'INCOME'
         AND je.entry_date BETWEEN v_month_start AND v_month_end
        THEN jl.credit_paisa - jl.debit_paisa
        ELSE 0
      END
    ), 0)::bigint,
    COALESCE(SUM(
      CASE
        WHEN a.account_type = 'EXPENSE'
         AND je.entry_date BETWEEN v_month_start AND v_month_end
        THEN jl.debit_paisa - jl.credit_paisa
        ELSE 0
      END
    ), 0)::bigint
  INTO
    v_total_assets_paisa,
    v_total_liab_paisa,
    v_prev_net_worth_paisa,
    v_month_income_paisa,
    v_month_expense_paisa
  FROM public.journal_lines AS jl
  JOIN public.journal_entries AS je
    ON je.id = jl.journal_entry_id
  JOIN public.accounts AS a
    ON a.id = jl.account_id
  WHERE je.family_id = p_family_id
    AND je.status = 'POSTED'
    AND je.entry_date <= v_month_end;

  v_net_worth_paisa     := v_total_assets_paisa - v_total_liab_paisa;
  v_month_surplus_paisa := v_month_income_paisa - v_month_expense_paisa;

  WITH account_balances AS (
    SELECT
      jl.account_id,
      COALESCE(SUM(
        CASE
          WHEN a.account_type = 'ASSET' THEN jl.debit_paisa - jl.credit_paisa
          ELSE jl.credit_paisa - jl.debit_paisa
        END
      ), 0)::bigint AS balance_paisa
    FROM public.journal_lines AS jl
    JOIN public.journal_entries AS je
      ON je.id = jl.journal_entry_id
    JOIN public.accounts AS a
      ON a.id = jl.account_id
    WHERE je.family_id = p_family_id
      AND je.status = 'POSTED'
      AND je.entry_date <= v_month_end
      AND a.family_id = p_family_id
      AND a.account_type IN ('ASSET', 'LIABILITY')
    GROUP BY jl.account_id
  )
  SELECT COALESCE(
    jsonb_agg(
      jsonb_build_object(
        'id', a.id,
        'name', a.name,
        'account_type', a.account_type,
        'subtype', a.subtype,
        'owner_member_id', a.owner_member_id,
        'owner_display_name', fm.display_name,
        'owner_is_active', COALESCE(fm.is_active, true),
        'is_archived', a.is_archived,
        'balance_paisa', COALESCE(ab.balance_paisa, 0)::bigint
      )
      ORDER BY a.account_type ASC, a.subtype ASC, a.sort_order ASC, a.name ASC
    ),
    '[]'::jsonb
  )
  INTO v_accounts
  FROM public.accounts AS a
  LEFT JOIN account_balances AS ab
    ON ab.account_id = a.id
  LEFT JOIN public.family_members AS fm
    ON fm.id = a.owner_member_id
  WHERE a.family_id = p_family_id
    AND a.account_type IN ('ASSET', 'LIABILITY')
    AND (
      (a.is_archived = false AND COALESCE(fm.is_active, true) = true)
      OR COALESCE(ab.balance_paisa, 0) <> 0
    );

  SELECT COALESCE(
    jsonb_agg(
      jsonb_build_object(
        'account_id', cat.account_id,
        'name', cat.name,
        'amount_paisa', cat.amount_paisa
      )
      ORDER BY cat.amount_paisa DESC, cat.name ASC
    ),
    '[]'::jsonb
  )
  INTO v_spending_by_category
  FROM (
    SELECT
      a.id AS account_id,
      a.name,
      COALESCE(SUM(jl.debit_paisa - jl.credit_paisa), 0)::bigint AS amount_paisa
    FROM public.journal_lines AS jl
    JOIN public.journal_entries AS je
      ON je.id = jl.journal_entry_id
    JOIN public.accounts AS a
      ON a.id = jl.account_id
    WHERE je.family_id = p_family_id
      AND je.status = 'POSTED'
      AND je.entry_date BETWEEN v_month_start AND v_month_end
      AND a.family_id = p_family_id
      AND a.account_type = 'EXPENSE'
    GROUP BY a.id, a.name
    HAVING COALESCE(SUM(jl.debit_paisa - jl.credit_paisa), 0) > 0
  ) AS cat;

  SELECT COALESCE(
    jsonb_agg(
      jsonb_build_object(
        'id', re.id,
        'entry_date', to_char(re.entry_date, 'YYYY-MM-DD'),
        'tx_kind', re.tx_kind,
        'transfer_subtype', re.transfer_subtype,
        'description', re.description,
        'amount_paisa', re.amount_paisa,
        'primary_account_name', re.primary_account_name,
        'secondary_account_name', re.secondary_account_name,
        'attributed_member_id', re.attributed_member_id,
        'attributed_member_name', re.attributed_member_name,
        'created_by_member_id', re.created_by_member_id,
        'created_at', re.created_at,
        'funding_splits', re.funding_splits,
        'fee_paisa', re.fee_paisa,
        'fee_account_id', re.fee_account_id,
        'fee_account_name', re.fee_account_name
      )
      ORDER BY re.entry_date DESC, re.created_at DESC, re.id DESC
    ),
    '[]'::jsonb
  )
  INTO v_recent_entries
  FROM (
    SELECT
      je.id,
      je.entry_date,
      je.tx_kind,
      je.transfer_subtype,
      je.description,
      CASE
        WHEN je.tx_kind = 'TRANSFER' THEN COALESCE(
          NULLIF(
            SUM(CASE WHEN a_jl.account_type <> 'EXPENSE' THEN jl.debit_paisa ELSE 0 END),
            0
          ),
          SUM(jl.debit_paisa),
          0
        )::bigint
        ELSE COALESCE(SUM(jl.debit_paisa), 0)::bigint
      END AS amount_paisa,
      COALESCE(
        CASE je.tx_kind
          WHEN 'INCOME' THEN (
            SELECT a2.name
            FROM public.journal_lines AS jl2
            JOIN public.accounts AS a2 ON a2.id = jl2.account_id
            WHERE jl2.journal_entry_id = je.id AND jl2.credit_paisa > 0
            ORDER BY (a2.account_type = 'INCOME') DESC, jl2.credit_paisa DESC, a2.name ASC
            LIMIT 1
          )
          WHEN 'EXPENSE' THEN (
            SELECT a2.name
            FROM public.journal_lines AS jl2
            JOIN public.accounts AS a2 ON a2.id = jl2.account_id
            WHERE jl2.journal_entry_id = je.id AND jl2.debit_paisa > 0
            ORDER BY (a2.account_type = 'EXPENSE') DESC, jl2.debit_paisa DESC, a2.name ASC
            LIMIT 1
          )
          WHEN 'TRANSFER' THEN (
            SELECT CASE
              WHEN COUNT(*) = 0 THEN ''
              WHEN COUNT(*) = 1 THEN (array_agg(a2.name ORDER BY jl2.credit_paisa DESC, a2.name ASC))[1]
              WHEN COUNT(*) = 2 THEN
                (array_agg(a2.name ORDER BY jl2.credit_paisa DESC, a2.name ASC))[1]
                || ' + '
                || (array_agg(a2.name ORDER BY jl2.credit_paisa DESC, a2.name ASC))[2]
              ELSE
                (array_agg(a2.name ORDER BY jl2.credit_paisa DESC, a2.name ASC))[1]
                || ' +' || (COUNT(*) - 1)::text
            END
            FROM public.journal_lines AS jl2
            JOIN public.accounts AS a2 ON a2.id = jl2.account_id
            WHERE jl2.journal_entry_id = je.id AND jl2.credit_paisa > 0
          )
          WHEN 'LOAN_BORROW' THEN (
            SELECT a2.name
            FROM public.journal_lines AS jl2
            JOIN public.accounts AS a2 ON a2.id = jl2.account_id
            WHERE jl2.journal_entry_id = je.id AND jl2.credit_paisa > 0
            ORDER BY (a2.account_type = 'LIABILITY') DESC, jl2.credit_paisa DESC, a2.name ASC
            LIMIT 1
          )
          WHEN 'LOAN_REPAYMENT' THEN (
            SELECT a2.name
            FROM public.journal_lines AS jl2
            JOIN public.accounts AS a2 ON a2.id = jl2.account_id
            WHERE jl2.journal_entry_id = je.id AND jl2.debit_paisa > 0
            ORDER BY (a2.account_type = 'LIABILITY') DESC, jl2.debit_paisa DESC, a2.name ASC
            LIMIT 1
          )
          ELSE (
            SELECT a2.name
            FROM public.journal_lines AS jl2
            JOIN public.accounts AS a2 ON a2.id = jl2.account_id
            WHERE jl2.journal_entry_id = je.id
            ORDER BY (a2.account_type <> 'EQUITY') DESC, jl2.debit_paisa DESC, jl2.credit_paisa DESC, a2.name ASC
            LIMIT 1
          )
        END,
        ''
      ) AS primary_account_name,
      COALESCE(
        CASE je.tx_kind
          WHEN 'INCOME' THEN (
            SELECT a2.name
            FROM public.journal_lines AS jl2
            JOIN public.accounts AS a2 ON a2.id = jl2.account_id
            WHERE jl2.journal_entry_id = je.id AND jl2.debit_paisa > 0
            ORDER BY (a2.account_type = 'ASSET') DESC, jl2.debit_paisa DESC, a2.name ASC
            LIMIT 1
          )
          WHEN 'EXPENSE' THEN (
            SELECT CASE
              WHEN COUNT(*) = 0 THEN ''
              WHEN COUNT(*) = 1 THEN (array_agg(a2.name ORDER BY jl2.credit_paisa DESC, a2.name ASC))[1]
              WHEN COUNT(*) = 2 THEN
                (array_agg(a2.name ORDER BY jl2.credit_paisa DESC, a2.name ASC))[1]
                || ' + '
                || (array_agg(a2.name ORDER BY jl2.credit_paisa DESC, a2.name ASC))[2]
              ELSE
                (array_agg(a2.name ORDER BY jl2.credit_paisa DESC, a2.name ASC))[1]
                || ' +' || (COUNT(*) - 1)::text
            END
            FROM public.journal_lines AS jl2
            JOIN public.accounts AS a2 ON a2.id = jl2.account_id
            WHERE jl2.journal_entry_id = je.id AND jl2.credit_paisa > 0
          )
          WHEN 'TRANSFER' THEN (
            SELECT a2.name
            FROM public.journal_lines AS jl2
            JOIN public.accounts AS a2 ON a2.id = jl2.account_id
            WHERE jl2.journal_entry_id = je.id AND jl2.debit_paisa > 0
            ORDER BY (a2.account_type <> 'EXPENSE') DESC, jl2.debit_paisa DESC, a2.name ASC
            LIMIT 1
          )
          WHEN 'LOAN_BORROW' THEN (
            SELECT a2.name
            FROM public.journal_lines AS jl2
            JOIN public.accounts AS a2 ON a2.id = jl2.account_id
            WHERE jl2.journal_entry_id = je.id AND jl2.debit_paisa > 0
            ORDER BY (a2.account_type = 'ASSET') DESC, jl2.debit_paisa DESC, a2.name ASC
            LIMIT 1
          )
          WHEN 'LOAN_REPAYMENT' THEN (
            SELECT CASE
              WHEN COUNT(*) = 0 THEN ''
              WHEN COUNT(*) = 1 THEN (array_agg(a2.name ORDER BY (a2.account_type = 'ASSET') DESC, jl2.credit_paisa DESC, a2.name ASC))[1]
              WHEN COUNT(*) = 2 THEN
                (array_agg(a2.name ORDER BY (a2.account_type = 'ASSET') DESC, jl2.credit_paisa DESC, a2.name ASC))[1]
                || ' + '
                || (array_agg(a2.name ORDER BY (a2.account_type = 'ASSET') DESC, jl2.credit_paisa DESC, a2.name ASC))[2]
              ELSE
                (array_agg(a2.name ORDER BY (a2.account_type = 'ASSET') DESC, jl2.credit_paisa DESC, a2.name ASC))[1]
                || ' +' || (COUNT(*) - 1)::text
            END
            FROM public.journal_lines AS jl2
            JOIN public.accounts AS a2 ON a2.id = jl2.account_id
            WHERE jl2.journal_entry_id = je.id AND jl2.credit_paisa > 0
          )
          ELSE (
            SELECT a2.name
            FROM public.journal_lines AS jl2
            JOIN public.accounts AS a2 ON a2.id = jl2.account_id
            WHERE jl2.journal_entry_id = je.id
            ORDER BY (a2.account_type = 'EQUITY') DESC, jl2.credit_paisa DESC, jl2.debit_paisa DESC, a2.name ASC
            LIMIT 1
          )
        END,
        ''
      ) AS secondary_account_name,
      je.attributed_member_id,
      am.display_name AS attributed_member_name,
      je.created_by_member_id,
      je.created_at,
      CASE
        WHEN je.tx_kind IN ('EXPENSE', 'TRANSFER', 'LOAN_REPAYMENT') THEN COALESCE(
          (
            SELECT jsonb_agg(
              jsonb_build_object(
                'account_id', a2.id,
                'account_name', a2.name,
                'amount_paisa', jl2.credit_paisa
              )
              ORDER BY jl2.credit_paisa DESC, a2.name ASC
            )
            FROM public.journal_lines AS jl2
            JOIN public.accounts AS a2 ON a2.id = jl2.account_id
            WHERE jl2.journal_entry_id = je.id
              AND jl2.credit_paisa > 0
          ),
          '[]'::jsonb
        )
        ELSE '[]'::jsonb
      END AS funding_splits,
      CASE
        WHEN je.tx_kind = 'TRANSFER' THEN COALESCE(
          SUM(CASE WHEN a_jl.account_type = 'EXPENSE' THEN jl.debit_paisa ELSE 0 END),
          0
        )::bigint
        ELSE 0::bigint
      END AS fee_paisa,
      CASE
        WHEN je.tx_kind = 'TRANSFER' THEN (
          SELECT a2.id
          FROM public.journal_lines AS jl2
          JOIN public.accounts AS a2 ON a2.id = jl2.account_id
          WHERE jl2.journal_entry_id = je.id
            AND jl2.debit_paisa > 0
            AND a2.account_type = 'EXPENSE'
          ORDER BY jl2.debit_paisa DESC, a2.name ASC
          LIMIT 1
        )
        ELSE NULL
      END AS fee_account_id,
      CASE
        WHEN je.tx_kind = 'TRANSFER' THEN COALESCE(
          (
            SELECT a2.name
            FROM public.journal_lines AS jl2
            JOIN public.accounts AS a2 ON a2.id = jl2.account_id
            WHERE jl2.journal_entry_id = je.id
              AND jl2.debit_paisa > 0
              AND a2.account_type = 'EXPENSE'
            ORDER BY jl2.debit_paisa DESC, a2.name ASC
            LIMIT 1
          ),
          ''
        )
        ELSE ''
      END AS fee_account_name
    FROM public.journal_entries AS je
    JOIN public.family_members AS am
      ON am.id = je.attributed_member_id
    JOIN public.journal_lines AS jl
      ON jl.journal_entry_id = je.id
    JOIN public.accounts AS a_jl
      ON a_jl.id = jl.account_id
    WHERE je.family_id = p_family_id
      AND je.status = 'POSTED'
    GROUP BY
      je.id,
      je.entry_date,
      je.tx_kind,
      je.transfer_subtype,
      je.description,
      je.attributed_member_id,
      am.display_name,
      je.created_by_member_id,
      je.created_at
    ORDER BY je.entry_date DESC, je.created_at DESC, je.id DESC
    LIMIT 10
  ) AS re;

  RETURN jsonb_build_object(
    'year_month', p_year_month,
    'total_assets_paisa', v_total_assets_paisa,
    'total_liabilities_paisa', v_total_liab_paisa,
    'net_worth_paisa', v_net_worth_paisa,
    'prev_month_net_worth_paisa', v_prev_net_worth_paisa,
    'month_income_paisa', v_month_income_paisa,
    'month_expense_paisa', v_month_expense_paisa,
    'month_surplus_paisa', v_month_surplus_paisa,
    'accounts', v_accounts,
    'spending_by_category', v_spending_by_category,
    'recent_entries', v_recent_entries
  );
END;
$$;

REVOKE ALL ON FUNCTION public.get_dashboard_summary(uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_dashboard_summary(uuid, text) TO authenticated;

-- ===========================================================================
-- Migration 0023: Account Statement RPC
-- ===========================================================================
-- Account-wise bank statement RPC with exact Opening Balance, per-account
-- movement (including split payments & transfer fees), chronological Running
-- Balance, and Closing Balance.

CREATE OR REPLACE FUNCTION public.get_account_statement(
  p_family_id uuid,
  p_account_id uuid,
  p_start_date date,
  p_end_date date
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_member         public.family_members;
  v_acc            public.accounts;
  v_is_liability   boolean;
  v_opening_paisa  bigint := 0;
  v_current_paisa  bigint := 0;
  v_total_in       bigint := 0;
  v_total_out      bigint := 0;
  v_closing_paisa  bigint := 0;
  v_entries        jsonb := '[]'::jsonb;
BEGIN
  SELECT *
  INTO v_member
  FROM public.family_members AS fm
  WHERE fm.family_id = p_family_id
    AND fm.user_id = auth.uid()
    AND fm.is_active = true
  LIMIT 1;

  IF v_member.id IS NULL THEN
    RAISE EXCEPTION 'FORBIDDEN_NOT_MEMBER: Caller is not an active member of this family';
  END IF;

  IF p_start_date IS NULL OR p_end_date IS NULL OR p_start_date > p_end_date THEN
    RAISE EXCEPTION 'INVALID_INPUT: start_date must be on or before end_date';
  END IF;

  SELECT *
  INTO v_acc
  FROM public.accounts AS a
  WHERE a.id = p_account_id
    AND a.family_id = p_family_id
  LIMIT 1;

  IF v_acc.id IS NULL THEN
    RAISE EXCEPTION 'NOT_FOUND: Account does not exist in this family';
  END IF;

  IF v_acc.account_type NOT IN ('ASSET', 'LIABILITY') THEN
    RAISE EXCEPTION 'INVALID_INPUT: Statement is only supported for ASSET and LIABILITY accounts';
  END IF;

  v_is_liability := (v_acc.account_type = 'LIABILITY');

  SELECT COALESCE(
    SUM(
      CASE
        WHEN v_is_liability THEN jl.credit_paisa - jl.debit_paisa
        ELSE jl.debit_paisa - jl.credit_paisa
      END
    ),
    0
  )::bigint
  INTO v_opening_paisa
  FROM public.journal_lines AS jl
  JOIN public.journal_entries AS je ON je.id = jl.journal_entry_id
  WHERE jl.account_id = p_account_id
    AND je.family_id = p_family_id
    AND je.status = 'POSTED'
    AND je.entry_date < p_start_date;

  WITH entry_deltas AS (
    SELECT
      je.id,
      je.entry_date,
      je.created_at,
      je.tx_kind,
      COALESCE(je.description, '') AS description,
      je.attributed_member_id,
      COALESCE(fm.display_name, '') AS member_name,
      SUM(
        CASE
          WHEN v_is_liability THEN jl.credit_paisa - jl.debit_paisa
          ELSE jl.debit_paisa - jl.credit_paisa
        END
      )::bigint AS delta_paisa
    FROM public.journal_lines AS jl
    JOIN public.journal_entries AS je ON je.id = jl.journal_entry_id
    LEFT JOIN public.family_members AS fm ON fm.id = je.attributed_member_id
    WHERE jl.account_id = p_account_id
      AND je.family_id = p_family_id
      AND je.status = 'POSTED'
      AND je.entry_date BETWEEN p_start_date AND p_end_date
    GROUP BY
      je.id,
      je.entry_date,
      je.created_at,
      je.tx_kind,
      je.description,
      je.attributed_member_id,
      fm.display_name
  ),
  with_running AS (
    SELECT
      ed.*,
      (
        v_opening_paisa + SUM(ed.delta_paisa) OVER (
          ORDER BY ed.entry_date ASC, ed.created_at ASC, ed.id ASC
          ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
        )
      )::bigint AS running_balance_paisa,
      COALESCE(
        (
          SELECT other_a.name
          FROM public.journal_lines AS ojl
          JOIN public.accounts AS other_a ON other_a.id = ojl.account_id
          WHERE ojl.journal_entry_id = ed.id
            AND ojl.account_id <> p_account_id
          ORDER BY
            CASE
              WHEN ed.tx_kind = 'EXPENSE' AND other_a.account_type = 'EXPENSE' THEN 0
              WHEN ed.tx_kind = 'INCOME' AND other_a.account_type = 'INCOME' THEN 0
              WHEN ed.tx_kind = 'TRANSFER' AND other_a.account_type <> 'EXPENSE' THEN 0
              WHEN other_a.account_type NOT IN ('EQUITY', 'EXPENSE') THEN 1
              WHEN other_a.account_type = 'EXPENSE' THEN 2
              ELSE 3
            END ASC,
            GREATEST(ojl.debit_paisa, ojl.credit_paisa) DESC,
            other_a.name ASC
          LIMIT 1
        ),
        v_acc.name
      ) AS counterparty_name,
      COALESCE(
        (
          SELECT SUM(fjl.debit_paisa)::bigint
          FROM public.journal_lines AS fjl
          JOIN public.accounts AS fa ON fa.id = fjl.account_id
          WHERE fjl.journal_entry_id = ed.id
            AND ed.tx_kind = 'TRANSFER'
            AND fjl.debit_paisa > 0
            AND fa.account_type = 'EXPENSE'
        ),
        0
      )::bigint AS fee_paisa,
      (
        (
          SELECT COUNT(DISTINCT sjl.account_id)
          FROM public.journal_lines AS sjl
          JOIN public.accounts AS sa ON sa.id = sjl.account_id
          WHERE sjl.journal_entry_id = ed.id
            AND sjl.credit_paisa > 0
            AND sa.account_type IN ('ASSET', 'LIABILITY')
        ) > 1
      ) AS is_split
    FROM entry_deltas AS ed
  )
  SELECT
    COALESCE(SUM(CASE WHEN wr.delta_paisa > 0 THEN wr.delta_paisa ELSE 0 END), 0)::bigint,
    COALESCE(SUM(CASE WHEN wr.delta_paisa < 0 THEN -wr.delta_paisa ELSE 0 END), 0)::bigint,
    (v_opening_paisa + COALESCE(SUM(wr.delta_paisa), 0))::bigint,
    COALESCE(
      jsonb_agg(
        jsonb_build_object(
          'id', wr.id,
          'entry_date', wr.entry_date,
          'created_at', wr.created_at,
          'tx_kind', wr.tx_kind,
          'counterparty_name', wr.counterparty_name,
          'description', wr.description,
          'attributed_member_id', wr.attributed_member_id,
          'member_name', wr.member_name,
          'delta_paisa', wr.delta_paisa,
          'running_balance_paisa', wr.running_balance_paisa,
          'fee_paisa', wr.fee_paisa,
          'is_split', wr.is_split
        )
        ORDER BY wr.entry_date DESC, wr.created_at DESC, wr.id DESC
      ),
      '[]'::jsonb
    )
  INTO v_total_in, v_total_out, v_closing_paisa, v_entries
  FROM with_running AS wr;

  SELECT COALESCE(
    SUM(
      CASE
        WHEN v_is_liability THEN jl.credit_paisa - jl.debit_paisa
        ELSE jl.debit_paisa - jl.credit_paisa
      END
    ),
    0
  )::bigint
  INTO v_current_paisa
  FROM public.journal_lines AS jl
  JOIN public.journal_entries AS je ON je.id = jl.journal_entry_id
  WHERE jl.account_id = p_account_id
    AND je.family_id = p_family_id
    AND je.status = 'POSTED';

  RETURN jsonb_build_object(
    'account', jsonb_build_object(
      'id', v_acc.id,
      'name', v_acc.name,
      'account_type', v_acc.account_type,
      'subtype', v_acc.subtype,
      'balance_paisa', v_current_paisa,
      'is_archived', v_acc.is_archived
    ),
    'start_date', p_start_date,
    'end_date', p_end_date,
    'opening_balance_paisa', v_opening_paisa,
    'total_in_paisa', v_total_in,
    'total_out_paisa', v_total_out,
    'closing_balance_paisa', v_closing_paisa,
    'entries', v_entries
  );
END;
$$;

GRANT EXECUTE ON FUNCTION public.get_account_statement(uuid, uuid, date, date) TO authenticated;


-- ===========================================================================
-- Migration 0024: Account Custom Card Colors
-- ===========================================================================
-- Custom card color support for Family Finance accounts (Hybrid D Dual-Zone cards).
-- Stores an optional '#RRGGBB' hex color per account, synced across all family devices.

ALTER TABLE public.accounts
  ADD COLUMN IF NOT EXISTS card_color text;

-- Drop prior overloads cleanly to prevent PostgREST PGRST203 overload ambiguity.
DROP FUNCTION IF EXISTS public.create_account(
  uuid, text, public.account_type, public.account_subtype, uuid, bigint, date, uuid, text
);
DROP FUNCTION IF EXISTS public.update_account(
  uuid, text, boolean, text
);

CREATE OR REPLACE FUNCTION public.create_account(
  p_family_id uuid,
  p_name text,
  p_account_type public.account_type,
  p_subtype public.account_subtype,
  p_owner_member_id uuid DEFAULT NULL::uuid,
  p_opening_balance_paisa bigint DEFAULT 0,
  p_opening_date date DEFAULT CURRENT_DATE,
  p_client_tx_id uuid DEFAULT NULL::uuid,
  p_category_group text DEFAULT NULL::text,
  p_card_color text DEFAULT NULL::text
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'extensions'
AS $function$
DECLARE
  v_caller            public.family_members;
  v_name              text;
  v_category_group    text;
  v_card_color        text;
  v_opening_date      date;
  v_account_id        uuid;
  v_opening_equity_id uuid;
  v_entry_id          uuid;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;

  IF p_family_id IS NULL THEN
    RAISE EXCEPTION 'INVALID_INPUT: p_family_id is required';
  END IF;

  v_caller := public.current_active_member(p_family_id);
  IF v_caller.id IS NULL OR v_caller.role IS DISTINCT FROM 'HEAD'::public.member_role THEN
    RAISE EXCEPTION 'FORBIDDEN_HEAD_ONLY: Only active family head can create accounts';
  END IF;

  IF p_account_type IS NULL OR p_subtype IS NULL THEN
    RAISE EXCEPTION 'INVALID_ACCOUNT_TYPE: Account type and subtype are required';
  END IF;

  IF p_account_type = 'EQUITY' OR p_subtype = 'SYSTEM_EQUITY' THEN
    RAISE EXCEPTION 'INVALID_ACCOUNT_TYPE: System equity accounts cannot be created by clients';
  END IF;

  IF NOT (
    (p_account_type = 'ASSET' AND p_subtype IN ('CASH', 'BANK', 'MFS', 'SAVINGS', 'FIXED_ASSET'))
    OR (p_account_type = 'LIABILITY' AND p_subtype IN ('LOAN', 'CREDIT_CARD'))
    OR (p_account_type IN ('INCOME', 'EXPENSE') AND p_subtype = 'CATEGORY')
  ) THEN
    RAISE EXCEPTION 'INVALID_ACCOUNT_TYPE: Invalid account_type (%) and subtype (%) combination',
      p_account_type, p_subtype;
  END IF;

  v_name := btrim(p_name, E' \t\r\n');
  IF v_name IS NULL OR v_name = '' THEN
    RAISE EXCEPTION 'INVALID_INPUT: Account name must be non-blank';
  END IF;

  v_category_group := NULLIF(btrim(p_category_group, E' \t\r\n'), '');
  v_card_color := upper(NULLIF(btrim(p_card_color, E' \t\r\n'), ''));
  IF v_card_color IS NOT NULL AND v_card_color !~ '^#[0-9A-F]{6}$' THEN
    RAISE EXCEPTION 'INVALID_INPUT: card_color must be a #RRGGBB hex string';
  END IF;

  IF p_opening_balance_paisa IS NULL OR p_opening_balance_paisa < 0 THEN
    RAISE EXCEPTION 'INVALID_AMOUNT: Opening balance must be >= 0';
  END IF;

  IF p_owner_member_id IS NOT NULL THEN
    IF NOT EXISTS (
      SELECT 1
      FROM public.family_members AS fm
      WHERE fm.id = p_owner_member_id
        AND fm.family_id = p_family_id
    ) THEN
      RAISE EXCEPTION 'INVALID_OWNER_MEMBER: Owner member does not belong to this family';
    END IF;
  END IF;

  IF p_opening_balance_paisa > 0 THEN
    IF p_account_type NOT IN ('ASSET', 'LIABILITY') THEN
      RAISE EXCEPTION 'OPENING_BALANCE_NOT_ALLOWED: Opening balance is only allowed for ASSET or LIABILITY accounts';
    END IF;

    v_opening_date := COALESCE(p_opening_date, CURRENT_DATE);
    PERFORM public._assert_entry_date_unlocked(p_family_id, v_opening_date);

    SELECT a.id
    INTO v_opening_equity_id
    FROM public.accounts AS a
    WHERE a.family_id = p_family_id
      AND a.account_type = 'EQUITY'
      AND a.subtype = 'SYSTEM_EQUITY'
      AND a.name = 'Opening Balance Equity'
      AND a.is_system = true
    LIMIT 1;

    IF v_opening_equity_id IS NULL THEN
      RAISE EXCEPTION 'SYSTEM_ACCOUNT_NOT_FOUND: Opening Balance Equity account not found for family';
    END IF;
  END IF;

  INSERT INTO public.accounts (
    family_id,
    name,
    account_type,
    subtype,
    owner_member_id,
    is_system,
    category_group,
    card_color
  ) VALUES (
    p_family_id,
    v_name,
    p_account_type,
    p_subtype,
    p_owner_member_id,
    false,
    v_category_group,
    v_card_color
  )
  RETURNING id INTO v_account_id;

  IF p_opening_balance_paisa > 0 THEN
    INSERT INTO public.journal_entries (
      family_id,
      client_tx_id,
      entry_date,
      tx_kind,
      description,
      created_by_member_id,
      attributed_member_id
    ) VALUES (
      p_family_id,
      COALESCE(p_client_tx_id, gen_random_uuid()),
      v_opening_date,
      'OPENING_BALANCE',
      'Opening balance: ' || v_name,
      v_caller.id,
      COALESCE(p_owner_member_id, v_caller.id)
    )
    RETURNING id INTO v_entry_id;

    IF p_account_type = 'ASSET' THEN
      INSERT INTO public.journal_lines (journal_entry_id, account_id, debit_paisa, credit_paisa)
      VALUES
        (v_entry_id, v_account_id, p_opening_balance_paisa, 0),
        (v_entry_id, v_opening_equity_id, 0, p_opening_balance_paisa);
    ELSE
      INSERT INTO public.journal_lines (journal_entry_id, account_id, debit_paisa, credit_paisa)
      VALUES
        (v_entry_id, v_opening_equity_id, p_opening_balance_paisa, 0),
        (v_entry_id, v_account_id, 0, p_opening_balance_paisa);
    END IF;
  END IF;

  RETURN v_account_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.update_account(
  p_account_id uuid,
  p_name text,
  p_is_archived boolean,
  p_category_group text DEFAULT NULL::text,
  p_card_color text DEFAULT NULL::text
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
    END
  WHERE id = p_account_id;
END;
$function$;

GRANT EXECUTE ON FUNCTION public.create_account(
  uuid, text, public.account_type, public.account_subtype, uuid, bigint, date, uuid, text, text
) TO authenticated;
GRANT EXECUTE ON FUNCTION public.update_account(
  uuid, text, boolean, text, text
) TO authenticated;


-- ===========================================================================
-- Migration 0025: Frequent Categories RPC
-- ===========================================================================
-- Smart Frequent Categories RPC for QuickEntrySheet auto-selection and top-7
-- frequent category ranking (supports both EXPENSE and INCOME).

CREATE OR REPLACE FUNCTION public.get_frequent_categories(
  p_family_id uuid,
  p_tx_kind public.tx_kind DEFAULT 'EXPENSE'::public.tx_kind,
  p_limit int DEFAULT 12
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_member    public.family_members;
  v_acc_type  public.account_type;
  v_eff_limit int;
  v_result    jsonb := '[]'::jsonb;
BEGIN
  SELECT *
  INTO v_member
  FROM public.family_members AS fm
  WHERE fm.family_id = p_family_id
    AND fm.user_id = auth.uid()
    AND fm.is_active = true
  LIMIT 1;

  IF v_member.id IS NULL THEN
    RAISE EXCEPTION 'FORBIDDEN_NOT_MEMBER: Caller is not an active member of this family';
  END IF;

  IF p_tx_kind = 'INCOME' THEN
    v_acc_type := 'INCOME'::public.account_type;
  ELSE
    v_acc_type := 'EXPENSE'::public.account_type;
  END IF;

  v_eff_limit := GREATEST(1, LEAST(COALESCE(p_limit, 12), 50));

  WITH ranked AS (
    SELECT
      a.id AS account_id,
      COUNT(*)::int AS usage_count,
      MAX(je.entry_date) AS last_used_date,
      MAX(je.created_at) AS last_used_at
    FROM public.journal_lines AS jl
    JOIN public.journal_entries AS je ON je.id = jl.journal_entry_id
    JOIN public.accounts AS a ON a.id = jl.account_id
    WHERE je.family_id = p_family_id
      AND je.status = 'POSTED'
      AND je.tx_kind = p_tx_kind
      AND a.account_type = v_acc_type
      AND a.is_archived = false
      AND a.is_system = false
      AND (
        (v_acc_type = 'EXPENSE' AND jl.debit_paisa > 0)
        OR (v_acc_type = 'INCOME' AND jl.credit_paisa > 0)
      )
    GROUP BY a.id
    ORDER BY
      COUNT(*) DESC,
      MAX(je.entry_date) DESC,
      MAX(je.created_at) DESC
    LIMIT v_eff_limit
  )
  SELECT COALESCE(
    jsonb_agg(
      jsonb_build_object(
        'account_id', r.account_id,
        'usage_count', r.usage_count
      )
      ORDER BY r.usage_count DESC, r.last_used_date DESC, r.last_used_at DESC
    ),
    '[]'::jsonb
  )
  INTO v_result
  FROM ranked AS r;

  RETURN v_result;
END;
$$;

GRANT EXECUTE ON FUNCTION public.get_frequent_categories(uuid, public.tx_kind, int) TO authenticated;


-- ===========================================================================
-- Migration 0026: Preserve created_at on Transaction & Personal Due Edit
-- ===========================================================================
-- Preserve original created_at timestamp when editing (void + replace) a
-- transaction or personal due so edited entries stay in their exact original
-- chronological position instead of jumping to the top of the day.

CREATE OR REPLACE FUNCTION public.void_or_replace_transaction(
  p_entry_id uuid,
  p_new_client_tx_id uuid DEFAULT NULL,
  p_replacement jsonb DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_existing                 public.journal_entries;
  v_caller                   public.family_members;
  v_new_entry_id             uuid;
  v_new_client_tx_id         uuid;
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

  IF v_existing.status = 'VOIDED' THEN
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

  v_new_client_tx_id := COALESCE(
    p_new_client_tx_id,
    NULLIF(btrim(p_replacement->>'client_tx_id', E' \t\r\n'), '')::uuid,
    gen_random_uuid()
  );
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

  -- Preserve the original entry timestamp so chronological ordering & running
  -- balances never shift when a transaction is edited.
  UPDATE public.journal_entries
  SET created_at = v_existing.created_at
  WHERE id = v_new_entry_id;

  RETURN v_new_entry_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.edit_personal_due(
  p_entry_id uuid,
  p_new_client_tx_id uuid,
  p_amount_paisa bigint,
  p_cash_account_id uuid,
  p_entry_date date,
  p_description text DEFAULT ''::text,
  p_due_date date DEFAULT NULL::date
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'extensions'
AS $function$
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

  -- Preserve both the replacement link and the original entry timestamp.
  UPDATE public.journal_entries
  SET
    replaces_entry_id = p_entry_id,
    created_at = v_entry.created_at
  WHERE id = v_new_id;

  RETURN v_new_id;
END;
$function$;


-- =============================================================================
-- Migration 0027: Recurring Bills & 1-Tap Auto-Reminders
-- =============================================================================
-- Adds `public.recurring_bills` for scheduled family bills (rent, utilities,
-- school fees, internet, domestic help, DPS/subscriptions) and an atomic
-- `public.pay_recurring_bill` RPC that posts the double-entry expense via
-- `public.post_transaction` (including optional split payments) and marks the
-- bill paid for the current cycle.

CREATE TABLE IF NOT EXISTS public.recurring_bills (
  id                  uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  family_id           uuid NOT NULL REFERENCES public.families(id) ON DELETE CASCADE,
  title               text NOT NULL CHECK (char_length(trim(title)) BETWEEN 1 AND 120),
  amount_paisa        bigint NOT NULL CHECK (amount_paisa > 0),
  category_account_id uuid NOT NULL REFERENCES public.accounts(id),
  payment_account_id  uuid NOT NULL REFERENCES public.accounts(id),
  frequency           text NOT NULL DEFAULT 'MONTHLY'
                      CHECK (frequency IN ('WEEKLY', 'MONTHLY', 'YEARLY')),
  due_day             integer NOT NULL CHECK (due_day BETWEEN 1 AND 31),
  due_month           integer CHECK (due_month IS NULL OR due_month BETWEEN 1 AND 12),
  remind_days_before  integer NOT NULL DEFAULT 1 CHECK (remind_days_before BETWEEN 0 AND 14),
  note                text,
  is_active           boolean NOT NULL DEFAULT true,
  last_paid_on        date,
  last_paid_entry_id  uuid REFERENCES public.journal_entries(id) ON DELETE SET NULL,
  created_by          uuid NOT NULL REFERENCES auth.users(id),
  created_at          timestamptz NOT NULL DEFAULT now(),
  updated_at          timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_recurring_bills_family
  ON public.recurring_bills (family_id, is_active, due_day);

ALTER TABLE public.recurring_bills ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS recurring_bills_select ON public.recurring_bills;
CREATE POLICY recurring_bills_select ON public.recurring_bills
  FOR SELECT
  USING (public.current_active_member(family_id) IS NOT NULL);

DROP POLICY IF EXISTS recurring_bills_insert ON public.recurring_bills;
CREATE POLICY recurring_bills_insert ON public.recurring_bills
  FOR INSERT
  WITH CHECK (
    public.current_active_member(family_id) IS NOT NULL
    AND created_by = auth.uid()
  );

DROP POLICY IF EXISTS recurring_bills_update ON public.recurring_bills;
CREATE POLICY recurring_bills_update ON public.recurring_bills
  FOR UPDATE
  USING (public.current_active_member(family_id) IS NOT NULL)
  WITH CHECK (public.current_active_member(family_id) IS NOT NULL);

DROP POLICY IF EXISTS recurring_bills_delete ON public.recurring_bills;
CREATE POLICY recurring_bills_delete ON public.recurring_bills
  FOR DELETE
  USING (public.current_active_member(family_id) IS NOT NULL);

-- Enable Realtime so all family members immediately see paid/updated bills.
DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1
    FROM pg_publication_tables
    WHERE pubname = 'supabase_realtime'
      AND schemaname = 'public'
      AND tablename = 'recurring_bills'
  ) THEN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.recurring_bills;
  END IF;
END $$;

-- Atomic 1-tap bill payment RPC (delegates double-entry posting & permissions
-- to public.post_transaction, supporting optional split payments).
CREATE OR REPLACE FUNCTION public.pay_recurring_bill(
  p_bill_id uuid,
  p_client_tx_id uuid,
  p_entry_date date DEFAULT CURRENT_DATE,
  p_override_amount_paisa bigint DEFAULT NULL,
  p_override_payment_account_id uuid DEFAULT NULL,
  p_attributed_member_id uuid DEFAULT NULL,
  p_note text DEFAULT NULL,
  p_funding_splits jsonb DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_bill public.recurring_bills%ROWTYPE;
  v_amount bigint;
  v_pay_account uuid;
  v_entry_date date;
  v_desc text;
  v_entry_id uuid;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Authentication required';
  END IF;

  SELECT * INTO v_bill
  FROM public.recurring_bills
  WHERE id = p_bill_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Recurring bill not found';
  END IF;

  IF public.current_active_member(v_bill.family_id) IS NULL THEN
    RAISE EXCEPTION 'Not an active member of this family';
  END IF;

  v_amount := COALESCE(p_override_amount_paisa, v_bill.amount_paisa);
  IF v_amount <= 0 THEN
    RAISE EXCEPTION 'Amount must be greater than zero';
  END IF;

  v_pay_account := COALESCE(p_override_payment_account_id, v_bill.payment_account_id);
  v_entry_date := COALESCE(p_entry_date, CURRENT_DATE);
  v_desc := COALESCE(
    NULLIF(trim(COALESCE(p_note, '')), ''),
    NULLIF(trim(COALESCE(v_bill.note, '')), ''),
    v_bill.title
  );

  v_entry_id := public.post_transaction(
    p_family_id => v_bill.family_id,
    p_client_tx_id => p_client_tx_id,
    p_tx_kind => 'EXPENSE'::public.tx_kind,
    p_amount_paisa => v_amount,
    p_from_account_id => v_pay_account,
    p_to_account_id => v_bill.category_account_id,
    p_entry_date => v_entry_date,
    p_attributed_member_id => p_attributed_member_id,
    p_description => v_desc,
    p_funding_splits => p_funding_splits
  );

  UPDATE public.recurring_bills
  SET last_paid_on = v_entry_date,
      last_paid_entry_id = v_entry_id,
      updated_at = now()
  WHERE id = p_bill_id;

  RETURN jsonb_build_object(
    'bill_id', p_bill_id,
    'entry_id', v_entry_id,
    'paid_on', v_entry_date
  );
END;
$$;

GRANT EXECUTE ON FUNCTION public.pay_recurring_bill(
  uuid, uuid, date, bigint, uuid, uuid, text, jsonb
) TO authenticated;


-- =============================================================================
-- Migration 0028: Allow Variable-Amount Recurring Bills (amount_paisa = 0)
-- =============================================================================
-- Utility bills (e.g., electricity, gas, water) vary each month. Allowing
-- `amount_paisa = 0` marks a recurring bill as a Variable Bill whose actual
-- amount is entered at payment time (`pay_recurring_bill` still enforces
-- `v_amount > 0` before posting to the double-entry ledger).

DO $$
DECLARE
  v_conname text;
BEGIN
  SELECT conname INTO v_conname
  FROM pg_constraint
  WHERE conrelid = 'public.recurring_bills'::regclass
    AND contype = 'c'
    AND pg_get_constraintdef(oid) ILIKE '%amount_paisa%';

  IF v_conname IS NOT NULL THEN
    EXECUTE format('ALTER TABLE public.recurring_bills DROP CONSTRAINT %I', v_conname);
  END IF;
END $$;

ALTER TABLE public.recurring_bills
  ADD CONSTRAINT recurring_bills_amount_paisa_check
  CHECK (amount_paisa >= 0);


-- =============================================================================
-- Migration 0029: Super Admin AI API Key Series (Auto-Failover Pool)
-- =============================================================================
-- Stores an ordered list of Gemini API keys manageable exclusively by
-- `SUPER_ADMIN` users from the Super Admin Control Panel. The `ai-parse-entry`
-- Edge Function reads active keys in `priority_order ASC` using the service
-- role and automatically fails over to the next key on HTTP 429 / quota errors.

CREATE TABLE IF NOT EXISTS public.app_ai_api_keys (
  id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  label          text NOT NULL CHECK (char_length(trim(label)) BETWEEN 1 AND 80),
  api_key        text NOT NULL CHECK (char_length(trim(api_key)) >= 10),
  priority_order integer NOT NULL DEFAULT 1,
  is_active      boolean NOT NULL DEFAULT true,
  usage_count    bigint NOT NULL DEFAULT 0,
  last_used_at   timestamptz,
  last_error     text,
  created_at     timestamptz NOT NULL DEFAULT now(),
  updated_at     timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_app_ai_api_keys_order
  ON public.app_ai_api_keys (is_active, priority_order ASC);

ALTER TABLE public.app_ai_api_keys ENABLE ROW LEVEL SECURITY;

-- Strict Super Admin only RLS: normal authenticated users can NEVER read keys.
DROP POLICY IF EXISTS app_ai_api_keys_admin_all ON public.app_ai_api_keys;
CREATE POLICY app_ai_api_keys_admin_all ON public.app_ai_api_keys
  FOR ALL
  TO authenticated
  USING (public.is_app_admin())
  WITH CHECK (public.is_app_admin());

-- Atomic RPC for Super Admin to replace/save the ordered AI API key series.
-- Preserves `usage_count` and `last_used_at` for keys whose `id` is retained.
CREATE OR REPLACE FUNCTION public.admin_save_ai_api_keys(
  p_keys jsonb
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_item jsonb;
  v_idx integer := 0;
  v_id uuid;
  v_label text;
  v_key text;
  v_active boolean;
  v_keep_ids uuid[] := ARRAY[]::uuid[];
BEGIN
  IF NOT public.is_app_admin() THEN
    RAISE EXCEPTION 'Super admin access required';
  END IF;

  IF p_keys IS NULL OR jsonb_typeof(p_keys) <> 'array' THEN
    RAISE EXCEPTION 'p_keys must be a JSON array';
  END IF;

  FOR v_item IN SELECT * FROM jsonb_array_elements(p_keys)
  LOOP
    v_idx := v_idx + 1;
    v_label := COALESCE(NULLIF(trim(COALESCE(v_item->>'label', '')), ''), 'Key #' || v_idx);
    v_key := trim(COALESCE(v_item->>'api_key', ''));
    v_active := COALESCE((v_item->>'is_active')::boolean, true);

    IF char_length(v_key) < 10 THEN
      RAISE EXCEPTION 'API key at position % is too short', v_idx;
    END IF;

    v_id := NULL;
    IF COALESCE(trim(v_item->>'id'), '') ~ '^[0-9a-fA-F-]{36}$' THEN
      v_id := (v_item->>'id')::uuid;
    END IF;

    IF v_id IS NOT NULL AND EXISTS (SELECT 1 FROM public.app_ai_api_keys WHERE id = v_id) THEN
      UPDATE public.app_ai_api_keys
      SET label = v_label,
          api_key = v_key,
          priority_order = v_idx,
          is_active = v_active,
          updated_at = now()
      WHERE id = v_id;
      v_keep_ids := array_append(v_keep_ids, v_id);
    ELSE
      INSERT INTO public.app_ai_api_keys (
        label, api_key, priority_order, is_active
      ) VALUES (
        v_label, v_key, v_idx, v_active
      )
      RETURNING id INTO v_id;
      v_keep_ids := array_append(v_keep_ids, v_id);
    END IF;
  END LOOP;

  IF array_length(v_keep_ids, 1) IS NULL THEN
    DELETE FROM public.app_ai_api_keys;
  ELSE
    DELETE FROM public.app_ai_api_keys
    WHERE NOT (id = ANY(v_keep_ids));
  END IF;

  RETURN (
    SELECT COALESCE(jsonb_agg(row_to_json(t) ORDER BY t.priority_order ASC), '[]'::jsonb)
    FROM public.app_ai_api_keys t
  );
END;
$$;

GRANT EXECUTE ON FUNCTION public.admin_save_ai_api_keys(jsonb) TO authenticated;


-- =============================================================================
-- Migration 0030: Receipt Vault & Warranty Tracker (Phase 3 - Option 5)
-- =============================================================================
-- Creates private Supabase Storage bucket `receipts` (1 GB Free Tier) and
-- `public.entry_receipts` table to link compressed receipt photos and optional
-- warranty expiry dates to double-entry `journal_entries`.

INSERT INTO storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
VALUES (
  'receipts',
  'receipts',
  false,
  5242880,
  ARRAY['image/jpeg', 'image/png', 'image/webp']
)
ON CONFLICT (id) DO NOTHING;

-- Storage RLS: active family members can read/upload/delete inside `{family_id}/...`
DROP POLICY IF EXISTS receipts_storage_select ON storage.objects;
CREATE POLICY receipts_storage_select ON storage.objects
  FOR SELECT
  TO authenticated
  USING (
    bucket_id = 'receipts'
    AND (storage.foldername(name))[1] ~ '^[0-9a-fA-F-]{36}$'
    AND public.current_active_member(((storage.foldername(name))[1])::uuid) IS NOT NULL
  );

DROP POLICY IF EXISTS receipts_storage_insert ON storage.objects;
CREATE POLICY receipts_storage_insert ON storage.objects
  FOR INSERT
  TO authenticated
  WITH CHECK (
    bucket_id = 'receipts'
    AND (storage.foldername(name))[1] ~ '^[0-9a-fA-F-]{36}$'
    AND public.current_active_member(((storage.foldername(name))[1])::uuid) IS NOT NULL
  );

DROP POLICY IF EXISTS receipts_storage_delete ON storage.objects;
CREATE POLICY receipts_storage_delete ON storage.objects
  FOR DELETE
  TO authenticated
  USING (
    bucket_id = 'receipts'
    AND (storage.foldername(name))[1] ~ '^[0-9a-fA-F-]{36}$'
    AND public.current_active_member(((storage.foldername(name))[1])::uuid) IS NOT NULL
  );

CREATE TABLE IF NOT EXISTS public.entry_receipts (
  id                  uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  family_id           uuid NOT NULL REFERENCES public.families(id) ON DELETE CASCADE,
  entry_id            uuid REFERENCES public.journal_entries(id) ON DELETE CASCADE,
  storage_path        text NOT NULL,
  merchant_name       text,
  amount_paisa        bigint NOT NULL DEFAULT 0 CHECK (amount_paisa >= 0),
  entry_date          date NOT NULL DEFAULT CURRENT_DATE,
  warranty_months     integer CHECK (warranty_months IS NULL OR warranty_months BETWEEN 1 AND 120),
  warranty_expires_on date,
  note                text,
  created_by          uuid NOT NULL REFERENCES auth.users(id),
  created_at          timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_entry_receipts_family_date
  ON public.entry_receipts (family_id, entry_date DESC);

CREATE INDEX IF NOT EXISTS idx_entry_receipts_entry
  ON public.entry_receipts (entry_id);

CREATE INDEX IF NOT EXISTS idx_entry_receipts_warranty
  ON public.entry_receipts (family_id, warranty_expires_on)
  WHERE warranty_expires_on IS NOT NULL;

ALTER TABLE public.entry_receipts ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS entry_receipts_select ON public.entry_receipts;
CREATE POLICY entry_receipts_select ON public.entry_receipts
  FOR SELECT
  TO authenticated
  USING (public.current_active_member(family_id) IS NOT NULL);

DROP POLICY IF EXISTS entry_receipts_insert ON public.entry_receipts;
CREATE POLICY entry_receipts_insert ON public.entry_receipts
  FOR INSERT
  TO authenticated
  WITH CHECK (
    public.current_active_member(family_id) IS NOT NULL
    AND created_by = auth.uid()
  );

DROP POLICY IF EXISTS entry_receipts_update ON public.entry_receipts;
CREATE POLICY entry_receipts_update ON public.entry_receipts
  FOR UPDATE
  TO authenticated
  USING (public.current_active_member(family_id) IS NOT NULL)
  WITH CHECK (public.current_active_member(family_id) IS NOT NULL);

DROP POLICY IF EXISTS entry_receipts_delete ON public.entry_receipts;
CREATE POLICY entry_receipts_delete ON public.entry_receipts
  FOR DELETE
  TO authenticated
  USING (public.current_active_member(family_id) IS NOT NULL);

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1
    FROM pg_publication_tables
    WHERE pubname = 'supabase_realtime'
      AND schemaname = 'public'
      AND tablename = 'entry_receipts'
  ) THEN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.entry_receipts;
  END IF;
END $$;


-- =========================================================
-- 202612030031_precious_metals_and_land_properties.sql
-- =========================================================
-- Precious Metals (Gold & Silver) and Land & Real Estate Properties
-- Dedicated double-entry ASSET subtypes with Bangladesh measurement units,
-- BAJUS/market-rate revaluation, and automatic Zakat integration.

ALTER TYPE public.account_subtype ADD VALUE IF NOT EXISTS 'PRECIOUS_METAL';
ALTER TYPE public.account_subtype ADD VALUE IF NOT EXISTS 'LAND_PROPERTY';

-- 1. Update accounts type/subtype CHECK constraint
ALTER TABLE public.accounts
  DROP CONSTRAINT IF EXISTS accounts_valid_type_subtype;

ALTER TABLE public.accounts
  ADD CONSTRAINT accounts_valid_type_subtype CHECK (
    (
      account_type = 'ASSET'::public.account_type
      AND subtype = ANY (ARRAY[
        'CASH'::public.account_subtype,
        'BANK'::public.account_subtype,
        'MFS'::public.account_subtype,
        'SAVINGS'::public.account_subtype,
        'FIXED_ASSET'::public.account_subtype,
        'RECEIVABLE'::public.account_subtype,
        'PRECIOUS_METAL'::public.account_subtype,
        'LAND_PROPERTY'::public.account_subtype
      ])
    )
    OR (
      account_type = 'LIABILITY'::public.account_type
      AND subtype = ANY (ARRAY[
        'LOAN'::public.account_subtype,
        'CREDIT_CARD'::public.account_subtype,
        'PAYABLE'::public.account_subtype,
        'DEPOSIT_HELD'::public.account_subtype
      ])
    )
    OR (
      account_type = 'EQUITY'::public.account_type
      AND subtype = 'SYSTEM_EQUITY'::public.account_subtype
    )
    OR (
      account_type = ANY (ARRAY['INCOME'::public.account_type, 'EXPENSE'::public.account_type])
      AND subtype = 'CATEGORY'::public.account_subtype
    )
  );

-- 2. Allow PRECIOUS_METAL and LAND_PROPERTY in create_account
CREATE OR REPLACE FUNCTION public.create_account(
  p_family_id uuid,
  p_name text,
  p_account_type public.account_type,
  p_subtype public.account_subtype,
  p_owner_member_id uuid DEFAULT NULL::uuid,
  p_opening_balance_paisa bigint DEFAULT 0,
  p_opening_date date DEFAULT CURRENT_DATE,
  p_client_tx_id uuid DEFAULT NULL::uuid,
  p_category_group text DEFAULT NULL::text,
  p_card_color text DEFAULT NULL::text
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'extensions'
AS $function$
DECLARE
  v_caller            public.family_members;
  v_name              text;
  v_category_group    text;
  v_card_color        text;
  v_opening_date      date;
  v_account_id        uuid;
  v_opening_equity_id uuid;
  v_entry_id          uuid;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;

  IF p_family_id IS NULL THEN
    RAISE EXCEPTION 'INVALID_INPUT: p_family_id is required';
  END IF;

  v_caller := public.current_active_member(p_family_id);
  IF v_caller.id IS NULL OR v_caller.role IS DISTINCT FROM 'HEAD'::public.member_role THEN
    RAISE EXCEPTION 'FORBIDDEN_HEAD_ONLY: Only active family head can create accounts';
  END IF;

  IF p_account_type IS NULL OR p_subtype IS NULL THEN
    RAISE EXCEPTION 'INVALID_ACCOUNT_TYPE: Account type and subtype are required';
  END IF;

  IF p_account_type = 'EQUITY' OR p_subtype = 'SYSTEM_EQUITY' THEN
    RAISE EXCEPTION 'INVALID_ACCOUNT_TYPE: System equity accounts cannot be created by clients';
  END IF;

  IF NOT (
    (p_account_type = 'ASSET' AND p_subtype IN ('CASH', 'BANK', 'MFS', 'SAVINGS', 'FIXED_ASSET', 'PRECIOUS_METAL', 'LAND_PROPERTY'))
    OR (p_account_type = 'LIABILITY' AND p_subtype IN ('LOAN', 'CREDIT_CARD'))
    OR (p_account_type IN ('INCOME', 'EXPENSE') AND p_subtype = 'CATEGORY')
  ) THEN
    RAISE EXCEPTION 'INVALID_ACCOUNT_TYPE: Invalid account_type (%) and subtype (%) combination',
      p_account_type, p_subtype;
  END IF;

  v_name := btrim(p_name, E' \t\r\n');
  IF v_name IS NULL OR v_name = '' THEN
    RAISE EXCEPTION 'INVALID_INPUT: Account name must be non-blank';
  END IF;

  v_category_group := NULLIF(btrim(p_category_group, E' \t\r\n'), '');
  v_card_color := upper(NULLIF(btrim(p_card_color, E' \t\r\n'), ''));
  IF v_card_color IS NOT NULL AND v_card_color !~ '^#[0-9A-F]{6}$' THEN
    RAISE EXCEPTION 'INVALID_INPUT: card_color must be a #RRGGBB hex string';
  END IF;

  IF p_opening_balance_paisa IS NULL OR p_opening_balance_paisa < 0 THEN
    RAISE EXCEPTION 'INVALID_AMOUNT: Opening balance must be >= 0';
  END IF;

  IF p_owner_member_id IS NOT NULL THEN
    IF NOT EXISTS (
      SELECT 1
      FROM public.family_members AS fm
      WHERE fm.id = p_owner_member_id
        AND fm.family_id = p_family_id
    ) THEN
      RAISE EXCEPTION 'INVALID_OWNER_MEMBER: Owner member does not belong to this family';
    END IF;
  END IF;

  IF p_opening_balance_paisa > 0 THEN
    IF p_account_type NOT IN ('ASSET', 'LIABILITY') THEN
      RAISE EXCEPTION 'OPENING_BALANCE_NOT_ALLOWED: Opening balance is only allowed for ASSET or LIABILITY accounts';
    END IF;

    v_opening_date := COALESCE(p_opening_date, CURRENT_DATE);
    PERFORM public._assert_entry_date_unlocked(p_family_id, v_opening_date);

    SELECT a.id
    INTO v_opening_equity_id
    FROM public.accounts AS a
    WHERE a.family_id = p_family_id
      AND a.account_type = 'EQUITY'
      AND a.subtype = 'SYSTEM_EQUITY'
      AND a.name = 'Opening Balance Equity'
      AND a.is_system = true
    LIMIT 1;

    IF v_opening_equity_id IS NULL THEN
      RAISE EXCEPTION 'SYSTEM_ACCOUNT_NOT_FOUND: Opening Balance Equity account not found for family';
    END IF;
  END IF;

  INSERT INTO public.accounts (
    family_id,
    name,
    account_type,
    subtype,
    owner_member_id,
    is_system,
    category_group,
    card_color
  ) VALUES (
    p_family_id,
    v_name,
    p_account_type,
    p_subtype,
    p_owner_member_id,
    false,
    v_category_group,
    v_card_color
  )
  RETURNING id INTO v_account_id;

  IF p_opening_balance_paisa > 0 THEN
    INSERT INTO public.journal_entries (
      family_id,
      client_tx_id,
      entry_date,
      tx_kind,
      description,
      created_by_member_id,
      attributed_member_id
    ) VALUES (
      p_family_id,
      COALESCE(p_client_tx_id, gen_random_uuid()),
      v_opening_date,
      'OPENING_BALANCE',
      'Opening balance: ' || v_name,
      v_caller.id,
      COALESCE(p_owner_member_id, v_caller.id)
    )
    RETURNING id INTO v_entry_id;

    IF p_account_type = 'ASSET' THEN
      INSERT INTO public.journal_lines (journal_entry_id, account_id, debit_paisa, credit_paisa)
      VALUES
        (v_entry_id, v_account_id, p_opening_balance_paisa, 0),
        (v_entry_id, v_opening_equity_id, 0, p_opening_balance_paisa);
    ELSE
      INSERT INTO public.journal_lines (journal_entry_id, account_id, debit_paisa, credit_paisa)
      VALUES
        (v_entry_id, v_opening_equity_id, p_opening_balance_paisa, 0),
        (v_entry_id, v_account_id, 0, p_opening_balance_paisa);
    END IF;
  END IF;

  RETURN v_account_id;
END;
$function$;

-- 3. Allow PRECIOUS_METAL and LAND_PROPERTY in revalue_asset
CREATE OR REPLACE FUNCTION public.revalue_asset(
  p_account_id uuid,
  p_client_tx_id uuid,
  p_entry_date date,
  p_new_value_paisa bigint,
  p_description text DEFAULT ''
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_account            public.accounts;
  v_caller             public.family_members;
  v_existing_entry_id  uuid;
  v_current_value      bigint;
  v_delta              bigint;
  v_abs_delta          bigint;
  v_reserve_account_id uuid;
  v_entry_id           uuid;
  v_description        text;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;

  SELECT *
  INTO v_account
  FROM public.accounts AS a
  WHERE a.id = p_account_id;

  IF v_account.id IS NULL THEN
    RAISE EXCEPTION 'ACCOUNT_NOT_FOUND: Account not found';
  END IF;

  v_caller := public.current_active_member(v_account.family_id);
  IF v_caller.id IS NULL OR v_caller.role IS DISTINCT FROM 'HEAD'::public.member_role THEN
    RAISE EXCEPTION 'FORBIDDEN_HEAD_ONLY: Only active family head can revalue assets';
  END IF;

  IF p_client_tx_id IS NULL THEN
    RAISE EXCEPTION 'INVALID_INPUT: p_client_tx_id is required';
  END IF;

  SELECT je.id
  INTO v_existing_entry_id
  FROM public.journal_entries AS je
  WHERE je.family_id = v_account.family_id
    AND je.client_tx_id = p_client_tx_id;

  IF v_existing_entry_id IS NOT NULL THEN
    RETURN v_existing_entry_id;
  END IF;

  IF NOT (v_account.account_type = 'ASSET' AND v_account.subtype IN ('SAVINGS', 'FIXED_ASSET', 'CASH', 'BANK', 'MFS', 'PRECIOUS_METAL', 'LAND_PROPERTY')) THEN
    RAISE EXCEPTION 'INVALID_REVALUATION_ACCOUNT: Only asset accounts can have their value or balance set';
  END IF;

  IF p_new_value_paisa IS NULL OR p_new_value_paisa < 0 THEN
    RAISE EXCEPTION 'INVALID_AMOUNT: New asset value must be >= 0';
  END IF;

  PERFORM public._assert_entry_date_unlocked(v_account.family_id, p_entry_date);

  SELECT *
  INTO v_account
  FROM public.accounts AS a
  WHERE a.id = p_account_id
  FOR UPDATE;

  IF v_account.is_archived THEN
    RAISE EXCEPTION 'ACCOUNT_ARCHIVED: Cannot revalue an archived account';
  END IF;

  SELECT COALESCE(SUM(jl.debit_paisa - jl.credit_paisa), 0)::bigint
  INTO v_current_value
  FROM public.journal_lines AS jl
  JOIN public.journal_entries AS je
    ON je.id = jl.journal_entry_id
  WHERE jl.account_id = p_account_id
    AND je.family_id = v_account.family_id
    AND je.status = 'POSTED'
    AND je.entry_date <= p_entry_date;

  v_delta := p_new_value_paisa - v_current_value;
  IF v_delta = 0 THEN
    RAISE EXCEPTION 'NO_VALUE_CHANGE: Asset value is already % as of %', p_new_value_paisa, p_entry_date;
  END IF;

  SELECT a.id
  INTO v_reserve_account_id
  FROM public.accounts AS a
  WHERE a.family_id = v_account.family_id
    AND a.account_type = 'EQUITY'
    AND a.subtype = 'SYSTEM_EQUITY'
    AND a.name = CASE
      WHEN v_account.subtype IN ('CASH', 'BANK', 'MFS') THEN 'Opening Balance Equity'
      ELSE 'Asset Revaluation Reserve'
    END
    AND a.is_system = true
  LIMIT 1;

  IF v_reserve_account_id IS NULL THEN
    RAISE EXCEPTION 'SYSTEM_ACCOUNT_NOT_FOUND: Asset Revaluation Reserve account not found for family';
  END IF;

  v_description := COALESCE(btrim(p_description, E' \t\r\n'), '');

  INSERT INTO public.journal_entries (
    family_id,
    client_tx_id,
    entry_date,
    tx_kind,
    description,
    created_by_member_id,
    attributed_member_id
  ) VALUES (
    v_account.family_id,
    p_client_tx_id,
    p_entry_date,
    (CASE
      WHEN v_account.subtype IN ('CASH', 'BANK', 'MFS') THEN 'OPENING_BALANCE'
      ELSE 'REVALUATION'
    END)::public.tx_kind,
    v_description,
    v_caller.id,
    COALESCE(v_account.owner_member_id, v_caller.id)
  )
  ON CONFLICT (family_id, client_tx_id) DO NOTHING
  RETURNING id INTO v_entry_id;

  IF v_entry_id IS NULL THEN
    SELECT je.id
    INTO v_existing_entry_id
    FROM public.journal_entries AS je
    WHERE je.family_id = v_account.family_id
      AND je.client_tx_id = p_client_tx_id;
    RETURN v_existing_entry_id;
  END IF;

  v_abs_delta := abs(v_delta);
  IF v_delta > 0 THEN
    INSERT INTO public.journal_lines (journal_entry_id, account_id, debit_paisa, credit_paisa)
    VALUES
      (v_entry_id, p_account_id, v_abs_delta, 0),
      (v_entry_id, v_reserve_account_id, 0, v_abs_delta);
  ELSE
    INSERT INTO public.journal_lines (journal_entry_id, account_id, debit_paisa, credit_paisa)
    VALUES
      (v_entry_id, v_reserve_account_id, v_abs_delta, 0),
      (v_entry_id, p_account_id, 0, v_abs_delta);
  END IF;

  RETURN v_entry_id;
END;
$$;

-- 4. Precious Metals (Gold & Silver) metadata table
CREATE TABLE IF NOT EXISTS public.precious_metals (
  id                          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  family_id                   uuid NOT NULL REFERENCES public.families(id) ON DELETE CASCADE,
  account_id                  uuid NOT NULL UNIQUE REFERENCES public.accounts(id) ON DELETE CASCADE,
  metal_type                  text NOT NULL CHECK (metal_type IN ('GOLD', 'SILVER')),
  karat                       text NOT NULL DEFAULT '22K' CHECK (karat IN ('24K_BAR', '22K', '21K', '18K', 'TRADITIONAL')),
  weight_vori                 numeric(12, 4) NOT NULL CHECK (weight_vori >= 0),
  purchase_rate_per_vori_paisa bigint NOT NULL DEFAULT 0 CHECK (purchase_rate_per_vori_paisa >= 0),
  current_rate_per_vori_paisa  bigint NOT NULL DEFAULT 0 CHECK (current_rate_per_vori_paisa >= 0),
  purchase_value_paisa        bigint NOT NULL DEFAULT 0 CHECK (purchase_value_paisa >= 0),
  owner_name                  text NOT NULL DEFAULT '',
  storage_location            text NOT NULL DEFAULT '',
  note                        text NOT NULL DEFAULT '',
  created_at                  timestamptz NOT NULL DEFAULT now(),
  updated_at                  timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_precious_metals_family ON public.precious_metals(family_id);

ALTER TABLE public.precious_metals ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS precious_metals_select_family ON public.precious_metals;
CREATE POLICY precious_metals_select_family ON public.precious_metals
  FOR SELECT
  USING (public.current_active_member(family_id) IS NOT NULL);

-- 5. Land & Real Estate Properties metadata table
CREATE TABLE IF NOT EXISTS public.land_properties (
  id                   uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  family_id            uuid NOT NULL REFERENCES public.families(id) ON DELETE CASCADE,
  account_id           uuid NOT NULL UNIQUE REFERENCES public.accounts(id) ON DELETE CASCADE,
  property_type        text NOT NULL DEFAULT 'PLOT' CHECK (property_type IN ('PLOT', 'AGRICULTURAL', 'FLAT', 'COMMERCIAL')),
  area_value           numeric(14, 4) NOT NULL CHECK (area_value >= 0),
  area_unit            text NOT NULL DEFAULT 'KATHA' CHECK (area_unit IN ('KATHA', 'DECIMAL', 'BIGHA', 'ACRE', 'SQFT')),
  purpose              text NOT NULL DEFAULT 'PERSONAL_USE' CHECK (purpose IN ('PERSONAL_USE', 'RENTAL_HOLD', 'RESALE_INVESTMENT')),
  purchase_value_paisa bigint NOT NULL DEFAULT 0 CHECK (purchase_value_paisa >= 0),
  location_mouza       text NOT NULL DEFAULT '',
  dag_no               text NOT NULL DEFAULT '',
  khatian_no           text NOT NULL DEFAULT '',
  deed_no              text NOT NULL DEFAULT '',
  ownership_share_pct  numeric(5, 2) NOT NULL DEFAULT 100.0 CHECK (ownership_share_pct > 0 AND ownership_share_pct <= 100),
  note                 text NOT NULL DEFAULT '',
  created_at           timestamptz NOT NULL DEFAULT now(),
  updated_at           timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_land_properties_family ON public.land_properties(family_id);

ALTER TABLE public.land_properties ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS land_properties_select_family ON public.land_properties;
CREATE POLICY land_properties_select_family ON public.land_properties
  FOR SELECT
  USING (public.current_active_member(family_id) IS NOT NULL);

-- Enable Realtime safely
DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_publication_tables
    WHERE pubname = 'supabase_realtime' AND tablename = 'precious_metals'
  ) THEN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.precious_metals;
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM pg_publication_tables
    WHERE pubname = 'supabase_realtime' AND tablename = 'land_properties'
  ) THEN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.land_properties;
  END IF;
END $$;

-- 6. RPC: save_precious_metal (create or edit; optional purchase from funding account)
CREATE OR REPLACE FUNCTION public.save_precious_metal(
  p_family_id                    uuid,
  p_account_id                   uuid DEFAULT NULL,
  p_name                         text DEFAULT '',
  p_metal_type                   text DEFAULT 'GOLD',
  p_karat                        text DEFAULT '22K',
  p_weight_vori                  numeric DEFAULT 0,
  p_purchase_rate_per_vori_paisa bigint DEFAULT 0,
  p_current_rate_per_vori_paisa  bigint DEFAULT 0,
  p_purchase_value_paisa         bigint DEFAULT 0,
  p_current_value_paisa          bigint DEFAULT 0,
  p_owner_name                   text DEFAULT '',
  p_storage_location             text DEFAULT '',
  p_note                         text DEFAULT '',
  p_funding_account_id           uuid DEFAULT NULL,
  p_entry_date                   date DEFAULT CURRENT_DATE,
  p_client_tx_id                 uuid DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_caller      public.family_members;
  v_account_id  uuid := p_account_id;
  v_name        text := btrim(COALESCE(p_name, ''), E' \t\r\n');
  v_entry_date  date := COALESCE(p_entry_date, CURRENT_DATE);
  v_init_value  bigint := GREATEST(COALESCE(p_current_value_paisa, 0), 0);
  v_entry_id    uuid;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;

  v_caller := public.current_active_member(p_family_id);
  IF v_caller.id IS NULL OR v_caller.role IS DISTINCT FROM 'HEAD'::public.member_role THEN
    RAISE EXCEPTION 'FORBIDDEN_HEAD_ONLY: Only active family head can manage precious metals';
  END IF;

  IF v_name = '' THEN
    RAISE EXCEPTION 'INVALID_INPUT: Name is required';
  END IF;

  IF v_account_id IS NULL THEN
    IF p_funding_account_id IS NOT NULL AND v_init_value > 0 THEN
      -- Create account at 0 opening, then record balanced Asset Purchase from funding account
      v_account_id := public.create_account(
        p_family_id => p_family_id,
        p_name => v_name,
        p_account_type => 'ASSET',
        p_subtype => 'PRECIOUS_METAL',
        p_opening_balance_paisa => 0,
        p_opening_date => v_entry_date
      );
      PERFORM public._assert_entry_date_unlocked(p_family_id, v_entry_date);
      INSERT INTO public.journal_entries (
        family_id, client_tx_id, entry_date, tx_kind, transfer_subtype,
        description, created_by_member_id, attributed_member_id
      ) VALUES (
        p_family_id,
        COALESCE(p_client_tx_id, gen_random_uuid()),
        v_entry_date,
        'TRANSFER',
        'ASSET_PURCHASE',
        'Purchase: ' || v_name,
        v_caller.id,
        v_caller.id
      ) RETURNING id INTO v_entry_id;

      INSERT INTO public.journal_lines (journal_entry_id, account_id, debit_paisa, credit_paisa)
      VALUES
        (v_entry_id, v_account_id, v_init_value, 0),
        (v_entry_id, p_funding_account_id, 0, v_init_value);
    ELSE
      -- Existing / inherited jewelry added via Opening Balance Equity
      v_account_id := public.create_account(
        p_family_id => p_family_id,
        p_name => v_name,
        p_account_type => 'ASSET',
        p_subtype => 'PRECIOUS_METAL',
        p_opening_balance_paisa => v_init_value,
        p_opening_date => v_entry_date,
        p_client_tx_id => p_client_tx_id
      );
    END IF;
  ELSE
    UPDATE public.accounts
    SET name = v_name
    WHERE id = v_account_id AND family_id = p_family_id;
  END IF;

  INSERT INTO public.precious_metals (
    family_id, account_id, metal_type, karat, weight_vori,
    purchase_rate_per_vori_paisa, current_rate_per_vori_paisa,
    purchase_value_paisa, owner_name, storage_location, note, updated_at
  ) VALUES (
    p_family_id, v_account_id, p_metal_type, p_karat, GREATEST(COALESCE(p_weight_vori, 0), 0),
    GREATEST(COALESCE(p_purchase_rate_per_vori_paisa, 0), 0),
    GREATEST(COALESCE(p_current_rate_per_vori_paisa, 0), 0),
    GREATEST(COALESCE(p_purchase_value_paisa, 0), 0),
    COALESCE(btrim(p_owner_name), ''),
    COALESCE(btrim(p_storage_location), ''),
    COALESCE(btrim(p_note), ''),
    now()
  )
  ON CONFLICT (account_id) DO UPDATE SET
    metal_type                   = EXCLUDED.metal_type,
    karat                        = EXCLUDED.karat,
    weight_vori                  = EXCLUDED.weight_vori,
    purchase_rate_per_vori_paisa = EXCLUDED.purchase_rate_per_vori_paisa,
    current_rate_per_vori_paisa  = EXCLUDED.current_rate_per_vori_paisa,
    purchase_value_paisa         = EXCLUDED.purchase_value_paisa,
    owner_name                   = EXCLUDED.owner_name,
    storage_location             = EXCLUDED.storage_location,
    note                         = EXCLUDED.note,
    updated_at                   = now();

  RETURN v_account_id;
END;
$$;

-- 7. RPC: revalue_precious_metal (updates rate + posts REVALUATION if changed)
CREATE OR REPLACE FUNCTION public.revalue_precious_metal(
  p_account_id               uuid,
  p_new_rate_per_vori_paisa  bigint,
  p_entry_date               date DEFAULT CURRENT_DATE,
  p_client_tx_id             uuid DEFAULT NULL,
  p_description              text DEFAULT ''
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_pm          public.precious_metals;
  v_new_value   bigint;
  v_cur_value   bigint;
BEGIN
  SELECT * INTO v_pm FROM public.precious_metals WHERE account_id = p_account_id;
  IF v_pm.id IS NULL THEN
    RAISE EXCEPTION 'ACCOUNT_NOT_FOUND: Precious metal item not found';
  END IF;

  v_new_value := ROUND(v_pm.weight_vori * GREATEST(COALESCE(p_new_rate_per_vori_paisa, 0), 0))::bigint;

  UPDATE public.precious_metals
  SET current_rate_per_vori_paisa = GREATEST(COALESCE(p_new_rate_per_vori_paisa, 0), 0),
      updated_at = now()
  WHERE id = v_pm.id;

  SELECT COALESCE(SUM(jl.debit_paisa - jl.credit_paisa), 0)::bigint
  INTO v_cur_value
  FROM public.journal_lines jl
  JOIN public.journal_entries je ON je.id = jl.journal_entry_id
  WHERE jl.account_id = p_account_id AND je.status = 'POSTED';

  IF v_new_value <> v_cur_value THEN
    PERFORM public.revalue_asset(
      p_account_id => p_account_id,
      p_client_tx_id => COALESCE(p_client_tx_id, gen_random_uuid()),
      p_entry_date => COALESCE(p_entry_date, CURRENT_DATE),
      p_new_value_paisa => v_new_value,
      p_description => COALESCE(NULLIF(btrim(p_description), ''), 'Market rate update')
    );
  END IF;
END;
$$;

-- 8. RPC: save_land_property (create or edit; optional purchase from funding account)
CREATE OR REPLACE FUNCTION public.save_land_property(
  p_family_id            uuid,
  p_account_id           uuid DEFAULT NULL,
  p_name                 text DEFAULT '',
  p_property_type        text DEFAULT 'PLOT',
  p_area_value           numeric DEFAULT 0,
  p_area_unit            text DEFAULT 'KATHA',
  p_purpose              text DEFAULT 'PERSONAL_USE',
  p_purchase_value_paisa bigint DEFAULT 0,
  p_current_value_paisa  bigint DEFAULT 0,
  p_location_mouza       text DEFAULT '',
  p_dag_no               text DEFAULT '',
  p_khatian_no           text DEFAULT '',
  p_deed_no              text DEFAULT '',
  p_ownership_share_pct  numeric DEFAULT 100.0,
  p_note                 text DEFAULT '',
  p_funding_account_id   uuid DEFAULT NULL,
  p_entry_date           date DEFAULT CURRENT_DATE,
  p_client_tx_id         uuid DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_caller      public.family_members;
  v_account_id  uuid := p_account_id;
  v_name        text := btrim(COALESCE(p_name, ''), E' \t\r\n');
  v_entry_date  date := COALESCE(p_entry_date, CURRENT_DATE);
  v_init_value  bigint := GREATEST(COALESCE(p_current_value_paisa, 0), 0);
  v_entry_id    uuid;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;

  v_caller := public.current_active_member(p_family_id);
  IF v_caller.id IS NULL OR v_caller.role IS DISTINCT FROM 'HEAD'::public.member_role THEN
    RAISE EXCEPTION 'FORBIDDEN_HEAD_ONLY: Only active family head can manage land properties';
  END IF;

  IF v_name = '' THEN
    RAISE EXCEPTION 'INVALID_INPUT: Property name is required';
  END IF;

  IF v_account_id IS NULL THEN
    IF p_funding_account_id IS NOT NULL AND v_init_value > 0 THEN
      v_account_id := public.create_account(
        p_family_id => p_family_id,
        p_name => v_name,
        p_account_type => 'ASSET',
        p_subtype => 'LAND_PROPERTY',
        p_opening_balance_paisa => 0,
        p_opening_date => v_entry_date
      );
      PERFORM public._assert_entry_date_unlocked(p_family_id, v_entry_date);
      INSERT INTO public.journal_entries (
        family_id, client_tx_id, entry_date, tx_kind, transfer_subtype,
        description, created_by_member_id, attributed_member_id
      ) VALUES (
        p_family_id,
        COALESCE(p_client_tx_id, gen_random_uuid()),
        v_entry_date,
        'TRANSFER',
        'ASSET_PURCHASE',
        'Property purchase: ' || v_name,
        v_caller.id,
        v_caller.id
      ) RETURNING id INTO v_entry_id;

      INSERT INTO public.journal_lines (journal_entry_id, account_id, debit_paisa, credit_paisa)
      VALUES
        (v_entry_id, v_account_id, v_init_value, 0),
        (v_entry_id, p_funding_account_id, 0, v_init_value);
    ELSE
      v_account_id := public.create_account(
        p_family_id => p_family_id,
        p_name => v_name,
        p_account_type => 'ASSET',
        p_subtype => 'LAND_PROPERTY',
        p_opening_balance_paisa => v_init_value,
        p_opening_date => v_entry_date,
        p_client_tx_id => p_client_tx_id
      );
    END IF;
  ELSE
    UPDATE public.accounts
    SET name = v_name
    WHERE id = v_account_id AND family_id = p_family_id;
  END IF;

  INSERT INTO public.land_properties (
    family_id, account_id, property_type, area_value, area_unit, purpose,
    purchase_value_paisa, location_mouza, dag_no, khatian_no, deed_no,
    ownership_share_pct, note, updated_at
  ) VALUES (
    p_family_id, v_account_id, p_property_type, GREATEST(COALESCE(p_area_value, 0), 0),
    p_area_unit, p_purpose, GREATEST(COALESCE(p_purchase_value_paisa, 0), 0),
    COALESCE(btrim(p_location_mouza), ''),
    COALESCE(btrim(p_dag_no), ''),
    COALESCE(btrim(p_khatian_no), ''),
    COALESCE(btrim(p_deed_no), ''),
    LEAST(GREATEST(COALESCE(p_ownership_share_pct, 100.0), 0.01), 100.0),
    COALESCE(btrim(p_note), ''),
    now()
  )
  ON CONFLICT (account_id) DO UPDATE SET
    property_type        = EXCLUDED.property_type,
    area_value           = EXCLUDED.area_value,
    area_unit            = EXCLUDED.area_unit,
    purpose              = EXCLUDED.purpose,
    purchase_value_paisa = EXCLUDED.purchase_value_paisa,
    location_mouza       = EXCLUDED.location_mouza,
    dag_no               = EXCLUDED.dag_no,
    khatian_no           = EXCLUDED.khatian_no,
    deed_no              = EXCLUDED.deed_no,
    ownership_share_pct  = EXCLUDED.ownership_share_pct,
    note                 = EXCLUDED.note,
    updated_at           = now();

  RETURN v_account_id;
END;
$$;

-- 9. RPC: list_wealth_assets (returns precious metals + land properties with live balances)
CREATE OR REPLACE FUNCTION public.list_wealth_assets(p_family_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_metals jsonb;
  v_lands  jsonb;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;

  IF public.current_active_member(p_family_id) IS NULL THEN
    RAISE EXCEPTION 'FORBIDDEN: Not an active member of this family';
  END IF;

  SELECT COALESCE(jsonb_agg(row_to_json(t) ORDER BY t.created_at DESC), '[]'::jsonb)
  INTO v_metals
  FROM (
    SELECT
      pm.id,
      pm.family_id,
      pm.account_id,
      a.name,
      a.is_archived,
      pm.metal_type,
      pm.karat,
      pm.weight_vori,
      pm.purchase_rate_per_vori_paisa,
      pm.current_rate_per_vori_paisa,
      pm.purchase_value_paisa,
      pm.owner_name,
      pm.storage_location,
      pm.note,
      pm.created_at,
      COALESCE((
        SELECT SUM(jl.debit_paisa - jl.credit_paisa)
        FROM public.journal_lines jl
        JOIN public.journal_entries je ON je.id = jl.journal_entry_id
        WHERE jl.account_id = pm.account_id AND je.status = 'POSTED'
      ), 0)::bigint AS current_value_paisa
    FROM public.precious_metals pm
    JOIN public.accounts a ON a.id = pm.account_id
    WHERE pm.family_id = p_family_id
      AND a.is_archived = false
  ) t;

  SELECT COALESCE(jsonb_agg(row_to_json(t) ORDER BY t.created_at DESC), '[]'::jsonb)
  INTO v_lands
  FROM (
    SELECT
      lp.id,
      lp.family_id,
      lp.account_id,
      a.name,
      a.is_archived,
      lp.property_type,
      lp.area_value,
      lp.area_unit,
      lp.purpose,
      lp.purchase_value_paisa,
      lp.location_mouza,
      lp.dag_no,
      lp.khatian_no,
      lp.deed_no,
      lp.ownership_share_pct,
      lp.note,
      lp.created_at,
      COALESCE((
        SELECT SUM(jl.debit_paisa - jl.credit_paisa)
        FROM public.journal_lines jl
        JOIN public.journal_entries je ON je.id = jl.journal_entry_id
        WHERE jl.account_id = lp.account_id AND je.status = 'POSTED'
      ), 0)::bigint AS current_value_paisa
    FROM public.land_properties lp
    JOIN public.accounts a ON a.id = lp.account_id
    WHERE lp.family_id = p_family_id
      AND a.is_archived = false
  ) t;

  RETURN jsonb_build_object(
    'precious_metals', v_metals,
    'land_properties', v_lands
  );
END;
$$;

GRANT EXECUTE ON FUNCTION public.save_precious_metal(uuid, uuid, text, text, text, numeric, bigint, bigint, bigint, bigint, text, text, text, uuid, date, uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.revalue_precious_metal(uuid, bigint, date, uuid, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.save_land_property(uuid, uuid, text, text, numeric, text, text, bigint, bigint, text, text, text, text, numeric, text, uuid, date, uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.list_wealth_assets(uuid) TO authenticated;


-- =========================================================
-- 202612030032_dream_goals.sql
-- =========================================================
-- Dream Goals (Family Savings Goals) with optional live account linking
-- and per-member contribution history.

CREATE TABLE IF NOT EXISTS public.dream_goals (
  id                   uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  family_id            uuid NOT NULL REFERENCES public.families(id) ON DELETE CASCADE,
  title                text NOT NULL,
  emoji                text NOT NULL DEFAULT '🌟',
  color_hex            text NOT NULL DEFAULT '#0B6E5F',
  target_paisa         bigint NOT NULL CHECK (target_paisa > 0),
  saved_paisa          bigint NOT NULL DEFAULT 0 CHECK (saved_paisa >= 0),
  target_date          date,
  linked_account_id    uuid REFERENCES public.accounts(id) ON DELETE SET NULL,
  note                 text NOT NULL DEFAULT '',
  is_archived          boolean NOT NULL DEFAULT false,
  created_by_member_id uuid REFERENCES public.family_members(id) ON DELETE SET NULL,
  created_at           timestamptz NOT NULL DEFAULT now(),
  updated_at           timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_dream_goals_family ON public.dream_goals(family_id);

CREATE TABLE IF NOT EXISTS public.dream_goal_contributions (
  id               uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  family_id        uuid NOT NULL REFERENCES public.families(id) ON DELETE CASCADE,
  goal_id          uuid NOT NULL REFERENCES public.dream_goals(id) ON DELETE CASCADE,
  member_id        uuid REFERENCES public.family_members(id) ON DELETE SET NULL,
  amount_paisa     bigint NOT NULL CHECK (amount_paisa > 0),
  contributed_on   date NOT NULL DEFAULT CURRENT_DATE,
  note             text NOT NULL DEFAULT '',
  journal_entry_id uuid REFERENCES public.journal_entries(id) ON DELETE SET NULL,
  created_at       timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_dream_goal_contributions_goal ON public.dream_goal_contributions(goal_id);

ALTER TABLE public.dream_goals ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.dream_goal_contributions ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS dream_goals_family_all ON public.dream_goals;
CREATE POLICY dream_goals_family_all ON public.dream_goals
  FOR ALL
  USING (public.current_active_member(family_id) IS NOT NULL)
  WITH CHECK (public.current_active_member(family_id) IS NOT NULL);

DROP POLICY IF EXISTS dream_goal_contributions_family_all ON public.dream_goal_contributions;
CREATE POLICY dream_goal_contributions_family_all ON public.dream_goal_contributions
  FOR ALL
  USING (public.current_active_member(family_id) IS NOT NULL)
  WITH CHECK (public.current_active_member(family_id) IS NOT NULL);

-- Enable Realtime safely
DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_publication_tables
    WHERE pubname = 'supabase_realtime' AND tablename = 'dream_goals'
  ) THEN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.dream_goals;
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM pg_publication_tables
    WHERE pubname = 'supabase_realtime' AND tablename = 'dream_goal_contributions'
  ) THEN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.dream_goal_contributions;
  END IF;
END $$;

-- Atomic contribution RPC: logs contribution, increments saved_paisa,
-- and optionally transfers funds to linked_account_id via double-entry ledger.
CREATE OR REPLACE FUNCTION public.contribute_dream_goal(
  p_goal_id          uuid,
  p_amount_paisa     bigint,
  p_contributed_on   date DEFAULT CURRENT_DATE,
  p_note             text DEFAULT '',
  p_from_account_id  uuid DEFAULT NULL,
  p_client_tx_id     uuid DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_goal          public.dream_goals;
  v_caller        public.family_members;
  v_entry_id      uuid;
  v_contrib_id    uuid;
  v_date          date := COALESCE(p_contributed_on, CURRENT_DATE);
  v_note          text := COALESCE(btrim(p_note), '');
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;

  IF p_amount_paisa IS NULL OR p_amount_paisa <= 0 THEN
    RAISE EXCEPTION 'INVALID_AMOUNT: Contribution amount must be > 0';
  END IF;

  SELECT * INTO v_goal FROM public.dream_goals WHERE id = p_goal_id FOR UPDATE;
  IF v_goal.id IS NULL THEN
    RAISE EXCEPTION 'GOAL_NOT_FOUND: Dream goal not found';
  END IF;

  v_caller := public.current_active_member(v_goal.family_id);
  IF v_caller.id IS NULL THEN
    RAISE EXCEPTION 'FORBIDDEN: Not an active family member';
  END IF;

  -- If the goal is linked to a ledger account and a source account is chosen,
  -- post a balanced TRANSFER entry into the linked savings/bank account.
  IF p_from_account_id IS NOT NULL
     AND v_goal.linked_account_id IS NOT NULL
     AND p_from_account_id <> v_goal.linked_account_id THEN
    PERFORM public._assert_entry_date_unlocked(v_goal.family_id, v_date);
    INSERT INTO public.journal_entries (
      family_id, client_tx_id, entry_date, tx_kind, transfer_subtype,
      description, created_by_member_id, attributed_member_id
    ) VALUES (
      v_goal.family_id,
      COALESCE(p_client_tx_id, gen_random_uuid()),
      v_date,
      'TRANSFER',
      'SAVINGS_CONTRIBUTION',
      CASE WHEN v_note = '' THEN 'Dream Goal: ' || v_goal.title ELSE v_goal.title || ' — ' || v_note END,
      v_caller.id,
      v_caller.id
    ) RETURNING id INTO v_entry_id;

    INSERT INTO public.journal_lines (journal_entry_id, account_id, debit_paisa, credit_paisa)
    VALUES
      (v_entry_id, v_goal.linked_account_id, p_amount_paisa, 0),
      (v_entry_id, p_from_account_id, 0, p_amount_paisa);
  END IF;

  UPDATE public.dream_goals
  SET saved_paisa = saved_paisa + p_amount_paisa,
      updated_at = now()
  WHERE id = v_goal.id;

  INSERT INTO public.dream_goal_contributions (
    family_id, goal_id, member_id, amount_paisa, contributed_on, note, journal_entry_id
  ) VALUES (
    v_goal.family_id, v_goal.id, v_caller.id, p_amount_paisa, v_date, v_note, v_entry_id
  ) RETURNING id INTO v_contrib_id;

  RETURN v_contrib_id;
END;
$$;

GRANT EXECUTE ON FUNCTION public.contribute_dream_goal(uuid, bigint, date, text, uuid, uuid) TO authenticated;


-- =========================================================
-- 202612030033_iphone_sms_automation.sql
-- =========================================================
-- iPhone Apple Shortcuts SMS Auto-Capture & Gemini AI Automation
-- Per-member revocable webhook tokens + cloud pending SMS review queue.

CREATE TABLE IF NOT EXISTS public.sms_webhook_tokens (
  id         uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  family_id  uuid NOT NULL REFERENCES public.families(id) ON DELETE CASCADE,
  member_id  uuid NOT NULL REFERENCES public.family_members(id) ON DELETE CASCADE,
  token      text NOT NULL UNIQUE,
  auto_post  boolean NOT NULL DEFAULT false,
  is_active  boolean NOT NULL DEFAULT true,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (family_id, member_id)
);

CREATE TABLE IF NOT EXISTS public.pending_sms_entries (
  id               uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  family_id        uuid NOT NULL REFERENCES public.families(id) ON DELETE CASCADE,
  member_id        uuid REFERENCES public.family_members(id) ON DELETE SET NULL,
  sender           text NOT NULL DEFAULT '',
  raw_message      text NOT NULL,
  tx_kind          text NOT NULL DEFAULT 'EXPENSE' CHECK (tx_kind IN ('EXPENSE', 'INCOME', 'TRANSFER')),
  amount_paisa     bigint NOT NULL DEFAULT 0 CHECK (amount_paisa >= 0),
  fee_paisa        bigint NOT NULL DEFAULT 0 CHECK (fee_paisa >= 0),
  from_account_id  uuid REFERENCES public.accounts(id) ON DELETE SET NULL,
  to_account_id    uuid REFERENCES public.accounts(id) ON DELETE SET NULL,
  description      text NOT NULL DEFAULT '',
  entry_date       date NOT NULL DEFAULT CURRENT_DATE,
  status           text NOT NULL DEFAULT 'PENDING' CHECK (status IN ('PENDING', 'APPROVED', 'AUTO_POSTED', 'DISMISSED')),
  journal_entry_id uuid REFERENCES public.journal_entries(id) ON DELETE SET NULL,
  created_at       timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_pending_sms_family_status
  ON public.pending_sms_entries(family_id, status, created_at DESC);

ALTER TABLE public.sms_webhook_tokens ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.pending_sms_entries ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS sms_webhook_tokens_family_select ON public.sms_webhook_tokens;
CREATE POLICY sms_webhook_tokens_family_select ON public.sms_webhook_tokens
  FOR SELECT
  USING (public.current_active_member(family_id) IS NOT NULL);

DROP POLICY IF EXISTS pending_sms_entries_family_all ON public.pending_sms_entries;
CREATE POLICY pending_sms_entries_family_all ON public.pending_sms_entries
  FOR ALL
  USING (public.current_active_member(family_id) IS NOT NULL)
  WITH CHECK (public.current_active_member(family_id) IS NOT NULL);

-- Enable Realtime safely for instant Home Banner updates
DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_publication_tables
    WHERE pubname = 'supabase_realtime' AND tablename = 'pending_sms_entries'
  ) THEN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.pending_sms_entries;
  END IF;
END $$;

-- Get or create (or regenerate) personal webhook token for calling member
CREATE OR REPLACE FUNCTION public.get_or_create_sms_webhook_token(
  p_family_id  uuid,
  p_regenerate boolean DEFAULT false
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_caller public.family_members;
  v_row    public.sms_webhook_tokens;
  v_token  text;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;

  v_caller := public.current_active_member(p_family_id);
  IF v_caller.id IS NULL THEN
    RAISE EXCEPTION 'FORBIDDEN: Not an active family member';
  END IF;

  SELECT * INTO v_row
  FROM public.sms_webhook_tokens
  WHERE family_id = p_family_id AND member_id = v_caller.id;

  IF v_row.id IS NULL OR p_regenerate THEN
    v_token := 'ff_sms_' || encode(gen_random_bytes(18), 'hex');
    INSERT INTO public.sms_webhook_tokens (family_id, member_id, token, is_active, updated_at)
    VALUES (p_family_id, v_caller.id, v_token, true, now())
    ON CONFLICT (family_id, member_id) DO UPDATE SET
      token = EXCLUDED.token,
      is_active = true,
      updated_at = now()
    RETURNING * INTO v_row;
  END IF;

  RETURN jsonb_build_object(
    'token', v_row.token,
    'auto_post', v_row.auto_post,
    'is_active', v_row.is_active
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.set_sms_webhook_auto_post(
  p_family_id uuid,
  p_auto_post boolean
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

  v_caller := public.current_active_member(p_family_id);
  IF v_caller.id IS NULL THEN
    RAISE EXCEPTION 'FORBIDDEN: Not an active family member';
  END IF;

  UPDATE public.sms_webhook_tokens
  SET auto_post = COALESCE(p_auto_post, false),
      updated_at = now()
  WHERE family_id = p_family_id AND member_id = v_caller.id;
END;
$$;

GRANT EXECUTE ON FUNCTION public.get_or_create_sms_webhook_token(uuid, boolean) TO authenticated;
GRANT EXECUTE ON FUNCTION public.set_sms_webhook_auto_post(uuid, boolean) TO authenticated;



-- ============================================================================
-- FILE: 202612030034_ai_api_keys_quota_tracking.sql
-- ============================================================================
-- =============================================================================
-- Migration 0034: AI API Keys Daily Quota Tracking & Refill Cooldown
-- =============================================================================
-- Tracks per-key daily usage (resetting at Midnight America/Los_Angeles Pacific
-- Time to match Google Gemini Free Tier RPD reset), configurable daily_limit,
-- and active HTTP 429 / 5xx cooldown_until timestamps for live refill countdowns
-- in the Super Admin Control Panel.

ALTER TABLE public.app_ai_api_keys
  ADD COLUMN IF NOT EXISTS daily_usage_count integer NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS daily_limit integer NOT NULL DEFAULT 1000,
  ADD COLUMN IF NOT EXISTS usage_pt_date date NOT NULL DEFAULT ((now() AT TIME ZONE 'America/Los_Angeles')::date),
  ADD COLUMN IF NOT EXISTS cooldown_until timestamptz;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conname = 'app_ai_api_keys_daily_limit_check'
  ) THEN
    ALTER TABLE public.app_ai_api_keys
      ADD CONSTRAINT app_ai_api_keys_daily_limit_check CHECK (daily_limit >= 1);
  END IF;
END $$;

-- Update atomic Super Admin save RPC to preserve daily quota stats and persist
-- configurable `daily_limit` per key.
CREATE OR REPLACE FUNCTION public.admin_save_ai_api_keys(
  p_keys jsonb
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_item jsonb;
  v_idx integer := 0;
  v_id uuid;
  v_label text;
  v_key text;
  v_active boolean;
  v_daily_limit integer;
  v_keep_ids uuid[] := ARRAY[]::uuid[];
BEGIN
  IF NOT public.is_app_admin() THEN
    RAISE EXCEPTION 'Super admin access required';
  END IF;

  IF p_keys IS NULL OR jsonb_typeof(p_keys) <> 'array' THEN
    RAISE EXCEPTION 'p_keys must be a JSON array';
  END IF;

  FOR v_item IN SELECT * FROM jsonb_array_elements(p_keys)
  LOOP
    v_idx := v_idx + 1;
    v_label := COALESCE(NULLIF(trim(COALESCE(v_item->>'label', '')), ''), 'Key #' || v_idx);
    v_key := trim(COALESCE(v_item->>'api_key', ''));
    v_active := COALESCE((v_item->>'is_active')::boolean, true);
    v_daily_limit := GREATEST(1, COALESCE((v_item->>'daily_limit')::integer, 1000));

    IF char_length(v_key) < 10 THEN
      RAISE EXCEPTION 'API key at position % is too short', v_idx;
    END IF;

    v_id := NULL;
    IF COALESCE(trim(v_item->>'id'), '') ~ '^[0-9a-fA-F-]{36}$' THEN
      v_id := (v_item->>'id')::uuid;
    END IF;

    IF v_id IS NOT NULL AND EXISTS (SELECT 1 FROM public.app_ai_api_keys WHERE id = v_id) THEN
      UPDATE public.app_ai_api_keys
      SET label = v_label,
          api_key = v_key,
          priority_order = v_idx,
          is_active = v_active,
          daily_limit = v_daily_limit,
          updated_at = now()
      WHERE id = v_id;
      v_keep_ids := array_append(v_keep_ids, v_id);
    ELSE
      INSERT INTO public.app_ai_api_keys (
        label, api_key, priority_order, is_active, daily_limit
      ) VALUES (
        v_label, v_key, v_idx, v_active, v_daily_limit
      )
      RETURNING id INTO v_id;
      v_keep_ids := array_append(v_keep_ids, v_id);
    END IF;
  END LOOP;

  IF array_length(v_keep_ids, 1) IS NULL THEN
    DELETE FROM public.app_ai_api_keys;
  ELSE
    DELETE FROM public.app_ai_api_keys
    WHERE NOT (id = ANY(v_keep_ids));
  END IF;

  RETURN (
    SELECT COALESCE(jsonb_agg(row_to_json(t) ORDER BY t.priority_order ASC), '[]'::jsonb)
    FROM public.app_ai_api_keys t
  );
END;
$$;

GRANT EXECUTE ON FUNCTION public.admin_save_ai_api_keys(jsonb) TO authenticated;

-- Service-role RPC called by Edge Functions on a successful Gemini response.
-- Automatically resets `daily_usage_count` when Midnight Pacific Time rolls over.
CREATE OR REPLACE FUNCTION public.record_ai_key_usage(
  p_key_id uuid
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_today_pt date := (now() AT TIME ZONE 'America/Los_Angeles')::date;
BEGIN
  UPDATE public.app_ai_api_keys
  SET usage_count = usage_count + 1,
      daily_usage_count = CASE
        WHEN usage_pt_date = v_today_pt THEN daily_usage_count + 1
        ELSE 1
      END,
      usage_pt_date = v_today_pt,
      last_used_at = now(),
      last_error = NULL,
      cooldown_until = NULL,
      updated_at = now()
  WHERE id = p_key_id;
END;
$$;

REVOKE ALL ON FUNCTION public.record_ai_key_usage(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.record_ai_key_usage(uuid) TO service_role;

-- Compatibility alias for Edge Functions calling `increment_ai_key_usage`.
CREATE OR REPLACE FUNCTION public.increment_ai_key_usage(
  p_key_id uuid
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  PERFORM public.record_ai_key_usage(p_key_id);
END;
$$;

REVOKE ALL ON FUNCTION public.increment_ai_key_usage(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.increment_ai_key_usage(uuid) TO service_role;

-- Service-role RPC called by Edge Functions on HTTP 429 / 401 / 403 / 5xx errors.
-- Sets `cooldown_until` to either next Midnight PT (if daily quota exhausted) or
-- ~65 seconds (for per-minute RPM 429) so the Super Admin Panel shows an exact
-- live refill countdown and the failover pool skips cooling keys automatically.
CREATE OR REPLACE FUNCTION public.record_ai_key_error(
  p_key_id uuid,
  p_error text,
  p_http_status integer DEFAULT 0
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_today_pt date := (now() AT TIME ZONE 'America/Los_Angeles')::date;
  v_next_pt_midnight timestamptz := (
    (date_trunc('day', now() AT TIME ZONE 'America/Los_Angeles') + interval '1 day')
    AT TIME ZONE 'America/Los_Angeles'
  );
  v_err_lower text := lower(COALESCE(p_error, ''));
  v_is_daily_exhausted boolean := false;
  v_cooldown timestamptz := NULL;
BEGIN
  IF p_http_status = 429 THEN
    IF v_err_lower LIKE '%per day%'
       OR v_err_lower LIKE '%daily%'
       OR v_err_lower LIKE '%requestsperday%'
       OR v_err_lower LIKE '%rpd%' THEN
      v_is_daily_exhausted := true;
      v_cooldown := v_next_pt_midnight;
    ELSE
      v_cooldown := now() + interval '65 seconds';
    END IF;
  ELSIF p_http_status >= 500 THEN
    v_cooldown := now() + interval '30 seconds';
  END IF;

  UPDATE public.app_ai_api_keys
  SET last_error = left(COALESCE(NULLIF(trim(p_error), ''), 'HTTP ' || p_http_status), 220),
      cooldown_until = v_cooldown,
      daily_usage_count = CASE
        WHEN v_is_daily_exhausted THEN GREATEST(
          CASE WHEN usage_pt_date = v_today_pt THEN daily_usage_count ELSE 0 END,
          daily_limit
        )
        WHEN usage_pt_date = v_today_pt THEN daily_usage_count
        ELSE 0
      END,
      usage_pt_date = v_today_pt,
      updated_at = now()
  WHERE id = p_key_id;
END;
$$;

REVOKE ALL ON FUNCTION public.record_ai_key_error(uuid, text, integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.record_ai_key_error(uuid, text, integer) TO service_role;


-- ============================================================================
-- FILE: 202612030035_idempotent_void_or_replace.sql
-- ============================================================================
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


-- ============================================================================
-- FILE: 202612030036_update_account_owner.sql
-- ============================================================================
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


-- ============================================================================
-- FILE: 202612030037_credit_card_emis.sql
-- ============================================================================
-- =============================================================================
-- Migration 0037: Credit Card EMI Plans, Conversion & Monthly Installment Billing
-- =============================================================================
-- Supports both:
--   1. Adding already-running mid-cycle EMIs (e.g., 7/24 or 4/6 from bank statements)
--   2. Converting a recent credit card purchase into a 0% or interest-bearing EMI
--      (removing the full lump-sum from the current bill and tracking blocked limit)
--   3. 1-tap monthly installment posting with optional separate EMI interest charge.

CREATE TABLE IF NOT EXISTS public.credit_card_emis (
  id                         uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  family_id                  uuid NOT NULL REFERENCES public.families(id) ON DELETE CASCADE,
  credit_card_id             uuid NOT NULL REFERENCES public.credit_cards(id) ON DELETE CASCADE,
  card_account_id            uuid NOT NULL REFERENCES public.accounts(id) ON DELETE CASCADE,
  expense_account_id         uuid REFERENCES public.accounts(id) ON DELETE SET NULL,
  interest_account_id        uuid REFERENCES public.accounts(id) ON DELETE SET NULL,
  title                      text NOT NULL CHECK (char_length(btrim(title)) BETWEEN 1 AND 120),
  principal_paisa            bigint NOT NULL CHECK (principal_paisa > 0),
  monthly_installment_paisa  bigint NOT NULL CHECK (monthly_installment_paisa > 0),
  default_interest_paisa     bigint NOT NULL DEFAULT 0 CHECK (default_interest_paisa >= 0),
  total_installments         integer NOT NULL CHECK (total_installments BETWEEN 2 AND 120),
  billed_installments        integer NOT NULL DEFAULT 0 CHECK (billed_installments >= 0 AND billed_installments <= total_installments),
  start_date                 date NOT NULL DEFAULT CURRENT_DATE,
  source_entry_id            uuid REFERENCES public.journal_entries(id) ON DELETE SET NULL,
  status                     text NOT NULL DEFAULT 'ACTIVE' CHECK (status IN ('ACTIVE', 'COMPLETED', 'CANCELLED')),
  notes                      text NOT NULL DEFAULT '',
  created_at                 timestamptz NOT NULL DEFAULT now(),
  updated_at                 timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_credit_card_emis_family_card
  ON public.credit_card_emis (family_id, credit_card_id, status);

ALTER TABLE public.credit_card_emis ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS credit_card_emis_family_select ON public.credit_card_emis;
CREATE POLICY credit_card_emis_family_select ON public.credit_card_emis
  FOR SELECT TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.family_members fm
      WHERE fm.family_id = credit_card_emis.family_id
        AND fm.user_id = auth.uid()
        AND fm.is_active = true
    )
  );

DROP POLICY IF EXISTS credit_card_emis_head_write ON public.credit_card_emis;
CREATE POLICY credit_card_emis_head_write ON public.credit_card_emis
  FOR ALL TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.family_members fm
      WHERE fm.family_id = credit_card_emis.family_id
        AND fm.user_id = auth.uid()
        AND fm.is_active = true
        AND fm.role = 'HEAD'
    )
  )
  WITH CHECK (
    EXISTS (
      SELECT 1 FROM public.family_members fm
      WHERE fm.family_id = credit_card_emis.family_id
        AND fm.user_id = auth.uid()
        AND fm.is_active = true
        AND fm.role = 'HEAD'
    )
  );

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_publication_tables
    WHERE pubname = 'supabase_realtime'
      AND schemaname = 'public'
      AND tablename = 'credit_card_emis'
  ) THEN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.credit_card_emis;
  END IF;
END $$;

-- Create an ongoing EMI OR convert an existing credit card purchase to EMI.
CREATE OR REPLACE FUNCTION public.create_credit_card_emi(
  p_family_id uuid,
  p_credit_card_id uuid,
  p_title text,
  p_principal_paisa bigint,
  p_monthly_installment_paisa bigint,
  p_total_installments integer,
  p_billed_installments integer DEFAULT 0,
  p_default_interest_paisa bigint DEFAULT 0,
  p_expense_account_id uuid DEFAULT NULL,
  p_interest_account_id uuid DEFAULT NULL,
  p_start_date date DEFAULT CURRENT_DATE,
  p_source_entry_id uuid DEFAULT NULL,
  p_reverse_from_bill boolean DEFAULT false,
  p_notes text DEFAULT ''
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_caller      public.family_members;
  v_card        public.credit_cards;
  v_source      public.journal_entries;
  v_emi_id      uuid;
  v_rev_id      uuid;
  v_exp_acc_id  uuid := p_expense_account_id;
  v_status      text;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;

  v_caller := public.current_active_member(p_family_id);
  IF v_caller.id IS NULL OR v_caller.role IS DISTINCT FROM 'HEAD'::public.member_role THEN
    RAISE EXCEPTION 'FORBIDDEN_HEAD_ONLY: Only family head can manage credit card EMIs';
  END IF;

  SELECT * INTO v_card
  FROM public.credit_cards
  WHERE id = p_credit_card_id AND family_id = p_family_id;

  IF v_card.id IS NULL THEN
    RAISE EXCEPTION 'CARD_NOT_FOUND: Credit card not found';
  END IF;

  IF p_principal_paisa IS NULL OR p_principal_paisa <= 0 THEN
    RAISE EXCEPTION 'INVALID_AMOUNT: Principal must be positive';
  END IF;

  IF p_monthly_installment_paisa IS NULL OR p_monthly_installment_paisa <= 0 THEN
    RAISE EXCEPTION 'INVALID_AMOUNT: Monthly installment must be positive';
  END IF;

  IF p_total_installments IS NULL OR p_total_installments < 2 OR p_total_installments > 120 THEN
    RAISE EXCEPTION 'INVALID_INPUT: Total installments must be between 2 and 120';
  END IF;

  IF p_billed_installments < 0 OR p_billed_installments > p_total_installments THEN
    RAISE EXCEPTION 'INVALID_INPUT: Billed installments out of range';
  END IF;

  -- If converting an existing card purchase, void the original lump-sum charge
  -- (or post a balanced reversal on the card when no source entry is linked).
  IF COALESCE(p_reverse_from_bill, false) THEN
    IF p_source_entry_id IS NOT NULL THEN
      SELECT * INTO v_source
      FROM public.journal_entries
      WHERE id = p_source_entry_id AND family_id = p_family_id
      FOR UPDATE;

      IF v_source.id IS NOT NULL AND v_source.status = 'POSTED' THEN
        PERFORM public._assert_entry_date_unlocked(p_family_id, v_source.entry_date);

        -- Inherit original expense category if caller did not explicitly pass one
        IF v_exp_acc_id IS NULL THEN
          SELECT jl.account_id INTO v_exp_acc_id
          FROM public.journal_lines jl
          JOIN public.accounts a ON a.id = jl.account_id
          WHERE jl.journal_entry_id = v_source.id
            AND a.account_type = 'EXPENSE'
            AND jl.debit_paisa > 0
          LIMIT 1;
        END IF;

        UPDATE public.journal_entries
        SET status = 'VOIDED',
            voided_by_member_id = v_caller.id,
            voided_at = now()
        WHERE id = v_source.id;
      END IF;
    ELSE
      -- Reversal adjustment entry: Dr. Credit Card Liability / Cr. Expense Category
      IF v_exp_acc_id IS NULL THEN
        SELECT id INTO v_exp_acc_id
        FROM public.accounts
        WHERE family_id = p_family_id
          AND account_type = 'EXPENSE'
          AND is_archived = false
        ORDER BY sort_order ASC
        LIMIT 1;
      END IF;

      IF v_exp_acc_id IS NOT NULL THEN
        PERFORM public._assert_entry_date_unlocked(p_family_id, COALESCE(p_start_date, CURRENT_DATE));
        INSERT INTO public.journal_entries (
          family_id, client_tx_id, entry_date, tx_kind, description,
          created_by_member_id, attributed_member_id
        ) VALUES (
          p_family_id, gen_random_uuid(), COALESCE(p_start_date, CURRENT_DATE),
          'EXPENSE', 'EMI Conversion Reversal: ' || btrim(p_title),
          v_caller.id, v_caller.id
        )
        RETURNING id INTO v_rev_id;

        INSERT INTO public.journal_lines (journal_entry_id, account_id, debit_paisa, credit_paisa)
        VALUES
          (v_rev_id, v_card.account_id, p_principal_paisa, 0),
          (v_rev_id, v_exp_acc_id, 0, p_principal_paisa);
      END IF;
    END IF;
  END IF;

  v_status := CASE WHEN p_billed_installments >= p_total_installments THEN 'COMPLETED' ELSE 'ACTIVE' END;

  INSERT INTO public.credit_card_emis (
    family_id, credit_card_id, card_account_id,
    expense_account_id, interest_account_id,
    title, principal_paisa, monthly_installment_paisa, default_interest_paisa,
    total_installments, billed_installments, start_date,
    source_entry_id, status, notes
  ) VALUES (
    p_family_id, p_credit_card_id, v_card.account_id,
    v_exp_acc_id, p_interest_account_id,
    btrim(p_title), p_principal_paisa, p_monthly_installment_paisa,
    GREATEST(0, COALESCE(p_default_interest_paisa, 0)),
    p_total_installments, p_billed_installments, COALESCE(p_start_date, CURRENT_DATE),
    p_source_entry_id, v_status, COALESCE(p_notes, '')
  )
  RETURNING id INTO v_emi_id;

  RETURN v_emi_id;
END;
$$;

REVOKE ALL ON FUNCTION public.create_credit_card_emi(uuid, uuid, text, bigint, bigint, integer, integer, bigint, uuid, uuid, date, uuid, boolean, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.create_credit_card_emi(uuid, uuid, text, bigint, bigint, integer, integer, bigint, uuid, uuid, date, uuid, boolean, text) TO authenticated;

-- Post one monthly EMI installment (+ optional separate EMI interest charge)
-- onto the credit card's current statement bill.
CREATE OR REPLACE FUNCTION public.post_credit_card_emi_installment(
  p_emi_id uuid,
  p_client_tx_id uuid,
  p_entry_date date DEFAULT CURRENT_DATE,
  p_installment_paisa bigint DEFAULT NULL,
  p_interest_paisa bigint DEFAULT 0,
  p_expense_account_id uuid DEFAULT NULL,
  p_interest_account_id uuid DEFAULT NULL,
  p_description text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_emi          public.credit_card_emis;
  v_caller       public.family_members;
  v_existing_id  uuid;
  v_entry_id     uuid;
  v_inst_paisa   bigint;
  v_int_paisa    bigint;
  v_exp_acc_id   uuid;
  v_int_acc_id   uuid;
  v_next_num     integer;
  v_desc         text;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;

  SELECT * INTO v_emi
  FROM public.credit_card_emis
  WHERE id = p_emi_id
  FOR UPDATE;

  IF v_emi.id IS NULL THEN
    RAISE EXCEPTION 'EMI_NOT_FOUND: EMI plan not found';
  END IF;

  v_caller := public.current_active_member(v_emi.family_id);
  IF v_caller.id IS NULL OR v_caller.role IS DISTINCT FROM 'HEAD'::public.member_role THEN
    RAISE EXCEPTION 'FORBIDDEN_HEAD_ONLY: Only family head can post EMI installments';
  END IF;

  -- Idempotency check
  IF p_client_tx_id IS NOT NULL THEN
    SELECT id INTO v_existing_id
    FROM public.journal_entries
    WHERE family_id = v_emi.family_id AND client_tx_id = p_client_tx_id
    LIMIT 1;
    IF v_existing_id IS NOT NULL THEN
      RETURN v_existing_id;
    END IF;
  END IF;

  IF v_emi.status <> 'ACTIVE' OR v_emi.billed_installments >= v_emi.total_installments THEN
    RAISE EXCEPTION 'EMI_ALREADY_COMPLETED: All installments for this EMI are already billed';
  END IF;

  PERFORM public._assert_entry_date_unlocked(v_emi.family_id, COALESCE(p_entry_date, CURRENT_DATE));

  v_inst_paisa := COALESCE(p_installment_paisa, v_emi.monthly_installment_paisa);
  v_int_paisa := GREATEST(0, COALESCE(p_interest_paisa, 0));

  IF v_inst_paisa <= 0 THEN
    RAISE EXCEPTION 'INVALID_AMOUNT: Installment amount must be positive';
  END IF;

  v_exp_acc_id := COALESCE(p_expense_account_id, v_emi.expense_account_id);
  IF v_exp_acc_id IS NULL THEN
    SELECT id INTO v_exp_acc_id
    FROM public.accounts
    WHERE family_id = v_emi.family_id
      AND account_type = 'EXPENSE'
      AND is_archived = false
    ORDER BY sort_order ASC
    LIMIT 1;
  END IF;

  IF v_int_paisa > 0 THEN
    v_int_acc_id := COALESCE(p_interest_account_id, v_emi.interest_account_id);
    IF v_int_acc_id IS NULL THEN
      SELECT id INTO v_int_acc_id
      FROM public.accounts
      WHERE family_id = v_emi.family_id
        AND account_type = 'EXPENSE'
        AND is_archived = false
        AND (name ILIKE '%interest%' OR name ILIKE '%সুদ%' OR name ILIKE '%চার্জ%')
      ORDER BY sort_order ASC
      LIMIT 1;
    END IF;
    v_int_acc_id := COALESCE(v_int_acc_id, v_exp_acc_id);
  END IF;

  v_next_num := v_emi.billed_installments + 1;
  v_desc := COALESCE(
    NULLIF(btrim(COALESCE(p_description, '')), ''),
    v_emi.title || ' (EMI ' || v_next_num || '/' || v_emi.total_installments || ')'
  );

  INSERT INTO public.journal_entries (
    family_id, client_tx_id, entry_date, tx_kind, description,
    created_by_member_id, attributed_member_id
  ) VALUES (
    v_emi.family_id, COALESCE(p_client_tx_id, gen_random_uuid()),
    COALESCE(p_entry_date, CURRENT_DATE), 'EXPENSE', v_desc,
    v_caller.id, v_caller.id
  )
  RETURNING id INTO v_entry_id;

  -- Balanced double-entry lines:
  -- Dr. Expense Category (principal installment)
  -- Dr. Interest Category (optional EMI interest charge)
  -- Cr. Credit Card Liability (total added to card statement bill)
  INSERT INTO public.journal_lines (journal_entry_id, account_id, debit_paisa, credit_paisa)
  VALUES (v_entry_id, v_exp_acc_id, v_inst_paisa, 0);

  IF v_int_paisa > 0 THEN
    INSERT INTO public.journal_lines (journal_entry_id, account_id, debit_paisa, credit_paisa)
    VALUES (v_entry_id, v_int_acc_id, v_int_paisa, 0);
  END IF;

  INSERT INTO public.journal_lines (journal_entry_id, account_id, debit_paisa, credit_paisa)
  VALUES (v_entry_id, v_emi.card_account_id, 0, v_inst_paisa + v_int_paisa);

  UPDATE public.credit_card_emis
  SET billed_installments = v_next_num,
      default_interest_paisa = CASE WHEN v_int_paisa > 0 THEN v_int_paisa ELSE default_interest_paisa END,
      status = CASE WHEN v_next_num >= total_installments THEN 'COMPLETED' ELSE 'ACTIVE' END,
      updated_at = now()
  WHERE id = v_emi.id;

  RETURN v_entry_id;
END;
$$;

REVOKE ALL ON FUNCTION public.post_credit_card_emi_installment(uuid, uuid, date, bigint, bigint, uuid, uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.post_credit_card_emi_installment(uuid, uuid, date, bigint, bigint, uuid, uuid, text) TO authenticated;

-- Head-only delete for removing an EMI plan (posted ledger entries stay intact).
CREATE OR REPLACE FUNCTION public.delete_credit_card_emi(p_emi_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_emi public.credit_card_emis;
  v_caller public.family_members;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;
  SELECT * INTO v_emi FROM public.credit_card_emis WHERE id = p_emi_id;
  IF v_emi.id IS NULL THEN
    RETURN;
  END IF;
  v_caller := public.current_active_member(v_emi.family_id);
  IF v_caller.id IS NULL OR v_caller.role IS DISTINCT FROM 'HEAD'::public.member_role THEN
    RAISE EXCEPTION 'FORBIDDEN_HEAD_ONLY: Only family head can delete credit card EMIs';
  END IF;
  DELETE FROM public.credit_card_emis WHERE id = p_emi_id;
END;
$$;

REVOKE ALL ON FUNCTION public.delete_credit_card_emi(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.delete_credit_card_emi(uuid) TO authenticated;


-- =====================================================================
-- 202612030038_credit_card_emi_liability_fix_and_edit.sql
-- =====================================================================
-- Migration 0038: Credit Card EMI Liability Fix (EMI as part of Card Liability, no double-counting) + Edit EMI RPC
-- Fixes:
-- 1. EMI principal is part of the Credit Card account's total liability (never reversed out or double-counted).
-- 2. Adds public.update_credit_card_emi so Family Head can edit any EMI plan (title, amounts, installments, default interest, notes).
-- 3. Updates public.post_credit_card_emi_installment so marking an installment billed shifts principal from Blocked EMI
--    to Regular/Current Bill without double-counting total liability, and ONLY posts a ledger entry when interest > 0.

CREATE OR REPLACE FUNCTION public.create_credit_card_emi(
  p_family_id uuid,
  p_credit_card_id uuid,
  p_title text,
  p_principal_paisa bigint,
  p_monthly_installment_paisa bigint,
  p_total_installments integer,
  p_billed_installments integer DEFAULT 0,
  p_default_interest_paisa bigint DEFAULT 0,
  p_expense_account_id uuid DEFAULT NULL,
  p_interest_account_id uuid DEFAULT NULL,
  p_start_date date DEFAULT CURRENT_DATE,
  p_source_entry_id uuid DEFAULT NULL,
  p_reverse_from_bill boolean DEFAULT false,
  p_notes text DEFAULT ''
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_user_id uuid := auth.uid();
  v_role text;
  v_card record;
  v_status text;
  v_emi_id uuid;
BEGIN
  IF v_user_id IS NULL THEN
    RAISE EXCEPTION 'NOT_AUTHENTICATED';
  END IF;

  SELECT role INTO v_role
  FROM public.family_members
  WHERE family_id = p_family_id AND user_id = v_user_id AND is_active = true;

  IF v_role IS NULL OR v_role <> 'HEAD' THEN
    RAISE EXCEPTION 'FORBIDDEN_HEAD_ONLY';
  END IF;

  SELECT id, account_id INTO v_card
  FROM public.credit_cards
  WHERE id = p_credit_card_id AND family_id = p_family_id;

  IF v_card.id IS NULL THEN
    RAISE EXCEPTION 'CREDIT_CARD_NOT_FOUND';
  END IF;

  IF p_principal_paisa <= 0 OR p_monthly_installment_paisa <= 0 THEN
    RAISE EXCEPTION 'INVALID_AMOUNT';
  END IF;

  IF p_total_installments < 2 OR p_total_installments > 120 THEN
    RAISE EXCEPTION 'INVALID_INSTALLMENT_COUNT';
  END IF;

  IF p_billed_installments < 0 OR p_billed_installments > p_total_installments THEN
    RAISE EXCEPTION 'INVALID_BILLED_INSTALLMENTS';
  END IF;

  v_status := CASE WHEN p_billed_installments >= p_total_installments THEN 'COMPLETED' ELSE 'ACTIVE' END;

  INSERT INTO public.credit_card_emis (
    family_id, credit_card_id, card_account_id, expense_account_id, interest_account_id,
    title, principal_paisa, monthly_installment_paisa, default_interest_paisa,
    total_installments, billed_installments, start_date, source_entry_id, status, notes
  )
  VALUES (
    p_family_id, v_card.id, v_card.account_id, p_expense_account_id, p_interest_account_id,
    trim(p_title), p_principal_paisa, p_monthly_installment_paisa, COALESCE(p_default_interest_paisa, 0),
    p_total_installments, p_billed_installments, COALESCE(p_start_date, CURRENT_DATE),
    p_source_entry_id, v_status, COALESCE(trim(p_notes), '')
  )
  RETURNING id INTO v_emi_id;

  RETURN v_emi_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.update_credit_card_emi(
  p_emi_id uuid,
  p_title text,
  p_principal_paisa bigint,
  p_monthly_installment_paisa bigint,
  p_total_installments integer,
  p_billed_installments integer,
  p_default_interest_paisa bigint DEFAULT 0,
  p_expense_account_id uuid DEFAULT NULL,
  p_interest_account_id uuid DEFAULT NULL,
  p_notes text DEFAULT ''
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_user_id uuid := auth.uid();
  v_role text;
  v_family_id uuid;
  v_status text;
BEGIN
  IF v_user_id IS NULL THEN
    RAISE EXCEPTION 'NOT_AUTHENTICATED';
  END IF;

  SELECT family_id INTO v_family_id
  FROM public.credit_card_emis
  WHERE id = p_emi_id;

  IF v_family_id IS NULL THEN
    RAISE EXCEPTION 'EMI_NOT_FOUND';
  END IF;

  SELECT role INTO v_role
  FROM public.family_members
  WHERE family_id = v_family_id AND user_id = v_user_id AND is_active = true;

  IF v_role IS NULL OR v_role <> 'HEAD' THEN
    RAISE EXCEPTION 'FORBIDDEN_HEAD_ONLY';
  END IF;

  IF p_principal_paisa <= 0 OR p_monthly_installment_paisa <= 0 THEN
    RAISE EXCEPTION 'INVALID_AMOUNT';
  END IF;

  IF p_total_installments < 2 OR p_total_installments > 120 THEN
    RAISE EXCEPTION 'INVALID_INSTALLMENT_COUNT';
  END IF;

  IF p_billed_installments < 0 OR p_billed_installments > p_total_installments THEN
    RAISE EXCEPTION 'INVALID_BILLED_INSTALLMENTS';
  END IF;

  v_status := CASE WHEN p_billed_installments >= p_total_installments THEN 'COMPLETED' ELSE 'ACTIVE' END;

  UPDATE public.credit_card_emis
  SET
    title = trim(p_title),
    principal_paisa = p_principal_paisa,
    monthly_installment_paisa = p_monthly_installment_paisa,
    total_installments = p_total_installments,
    billed_installments = p_billed_installments,
    default_interest_paisa = COALESCE(p_default_interest_paisa, 0),
    expense_account_id = COALESCE(p_expense_account_id, expense_account_id),
    interest_account_id = COALESCE(p_interest_account_id, interest_account_id),
    notes = COALESCE(trim(p_notes), ''),
    status = v_status,
    updated_at = now()
  WHERE id = p_emi_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.post_credit_card_emi_installment(
  p_emi_id uuid,
  p_client_tx_id text,
  p_entry_date date DEFAULT CURRENT_DATE,
  p_installment_paisa bigint DEFAULT NULL,
  p_interest_paisa bigint DEFAULT 0,
  p_expense_account_id uuid DEFAULT NULL,
  p_interest_account_id uuid DEFAULT NULL,
  p_description text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_user_id uuid := auth.uid();
  v_role text;
  v_emi record;
  v_next_billed integer;
  v_interest_acc_id uuid;
  v_interest_entry_id uuid := NULL;
  v_int_desc text;
  v_interest bigint;
BEGIN
  IF v_user_id IS NULL THEN
    RAISE EXCEPTION 'NOT_AUTHENTICATED';
  END IF;

  SELECT * INTO v_emi
  FROM public.credit_card_emis
  WHERE id = p_emi_id
  FOR UPDATE;

  IF v_emi.id IS NULL THEN
    RAISE EXCEPTION 'EMI_NOT_FOUND';
  END IF;

  SELECT role INTO v_role
  FROM public.family_members
  WHERE family_id = v_emi.family_id AND user_id = v_user_id AND is_active = true;

  IF v_role IS NULL OR v_role <> 'HEAD' THEN
    RAISE EXCEPTION 'FORBIDDEN_HEAD_ONLY';
  END IF;

  IF v_emi.status <> 'ACTIVE' OR v_emi.billed_installments >= v_emi.total_installments THEN
    RAISE EXCEPTION 'EMI_ALREADY_COMPLETED';
  END IF;

  v_next_billed := v_emi.billed_installments + 1;
  v_interest := COALESCE(p_interest_paisa, 0);

  -- Principal is already part of the Credit Card account's total liability.
  -- Marking an installment billed moves that principal from Blocked EMI into Regular/Current Bill
  -- without double-counting liability. Only new EMI Interest Charge posts to the ledger.
  IF v_interest > 0 THEN
    v_interest_acc_id := COALESCE(p_interest_account_id, v_emi.interest_account_id);
    IF v_interest_acc_id IS NULL THEN
      SELECT id INTO v_interest_acc_id
      FROM public.accounts
      WHERE family_id = v_emi.family_id AND account_type = 'EXPENSE' AND is_archived = false
        AND (name ILIKE '%à¦¸à§à¦¦%' OR name ILIKE '%à¦šà¦¾à¦°à§à¦œ%' OR name ILIKE '%interest%' OR name ILIKE '%bank%' OR name ILIKE '%card%')
      ORDER BY created_at ASC
      LIMIT 1;
    END IF;
    IF v_interest_acc_id IS NULL THEN
      SELECT id INTO v_interest_acc_id
      FROM public.accounts
      WHERE family_id = v_emi.family_id AND account_type = 'EXPENSE' AND is_archived = false
      ORDER BY created_at ASC
      LIMIT 1;
    END IF;

    v_int_desc := COALESCE(
      NULLIF(trim(p_description), ''),
      format('EMI Interest (%s/%s): %s', v_next_billed, v_emi.total_installments, v_emi.title)
    );

    v_interest_entry_id := public.post_transaction(
      p_family_id => v_emi.family_id,
      p_tx_kind => 'EXPENSE',
      p_amount_paisa => v_interest,
      p_entry_date => COALESCE(p_entry_date, CURRENT_DATE),
      p_primary_account_id => v_emi.card_account_id,
      p_secondary_account_id => v_interest_acc_id,
      p_description => v_int_desc,
      p_client_tx_id => p_client_tx_id || '_int'
    );
  END IF;

  UPDATE public.credit_card_emis
  SET
    billed_installments = v_next_billed,
    default_interest_paisa = CASE WHEN v_interest > 0 THEN v_interest ELSE default_interest_paisa END,
    interest_account_id = COALESCE(v_interest_acc_id, interest_account_id),
    status = CASE WHEN v_next_billed >= total_installments THEN 'COMPLETED' ELSE 'ACTIVE' END,
    updated_at = now()
  WHERE id = p_emi_id;

  RETURN v_interest_entry_id;
END;
$$;

GRANT EXECUTE ON FUNCTION public.update_credit_card_emi(
  uuid, text, bigint, bigint, integer, integer, bigint, uuid, uuid, text
) TO authenticated;



-- =====================================================================
-- 202612030039_credit_card_emi_deferred_model_a.sql
-- =====================================================================
-- Migration 0039: Credit Card EMI Model A (Deferred EMI Accounting + 4 Safeguards)
-- 1. Adds is_deferred_expense flag to public.credit_card_emis so newly converted card purchases
--    defer their expense across monthly installments while pre-existing opening-balance EMIs
--    never double-count prior expenses.
-- 2. Auto-creates a system-hidden EQUITY(SYSTEM_EQUITY) account 'Deferred EMI' per family:
--    - Excluded automatically from Net Worth, Accounts list, and Quick Entry pickers
--    - Keeps Assets = Liabilities + Equity balanced to the paisa
--    - Preserves full Credit Card Liability & Bank Available Limit from Day 1
-- 3. Reclassifies converted source EXPENSE entries to TRANSFER(Debit: Deferred EMI, Credit: Card)
--    so the purchase month's Expense & Category totals are NOT distorted by the lump sum.
-- 4. Releases exact monthly installment expense (Debit: Expense Category, Credit: Deferred EMI)
--    on post_credit_card_emi_installment (final installment settles exact remaining balance).
-- 5. Adds public.settle_credit_card_emi_early for 1-tap Early Settlement with full deferred cleanup.

ALTER TABLE public.credit_card_emis
  ADD COLUMN IF NOT EXISTS is_deferred_expense boolean NOT NULL DEFAULT false;

CREATE OR REPLACE FUNCTION public._get_or_create_deferred_emi_account(p_family_id uuid)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_acc_id uuid;
BEGIN
  SELECT id INTO v_acc_id
  FROM public.accounts
  WHERE family_id = p_family_id
    AND account_type = 'EQUITY'
    AND subtype = 'SYSTEM_EQUITY'
    AND is_system = true
    AND name = 'Deferred EMI'
  LIMIT 1;

  IF v_acc_id IS NULL THEN
    INSERT INTO public.accounts (
      family_id, name, account_type, subtype, is_system, is_archived, sort_order
    )
    VALUES (
      p_family_id, 'Deferred EMI', 'EQUITY', 'SYSTEM_EQUITY', true, false, 999
    )
    RETURNING id INTO v_acc_id;
  END IF;

  RETURN v_acc_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.create_credit_card_emi(
  p_family_id uuid,
  p_credit_card_id uuid,
  p_title text,
  p_principal_paisa bigint,
  p_monthly_installment_paisa bigint,
  p_total_installments integer,
  p_billed_installments integer DEFAULT 0,
  p_default_interest_paisa bigint DEFAULT 0,
  p_expense_account_id uuid DEFAULT NULL,
  p_interest_account_id uuid DEFAULT NULL,
  p_start_date date DEFAULT CURRENT_DATE,
  p_source_entry_id uuid DEFAULT NULL,
  p_reverse_from_bill boolean DEFAULT false,
  p_notes text DEFAULT ''
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_user_id uuid := auth.uid();
  v_role text;
  v_card record;
  v_status text;
  v_emi_id uuid;
  v_is_deferred boolean := false;
  v_deferred_acc_id uuid;
  v_resolved_expense_id uuid := p_expense_account_id;
  v_source_exp_line record;
BEGIN
  IF v_user_id IS NULL THEN
    RAISE EXCEPTION 'NOT_AUTHENTICATED';
  END IF;

  SELECT role INTO v_role
  FROM public.family_members
  WHERE family_id = p_family_id AND user_id = v_user_id AND is_active = true;

  IF v_role IS NULL OR v_role <> 'HEAD' THEN
    RAISE EXCEPTION 'FORBIDDEN_HEAD_ONLY';
  END IF;

  SELECT id, account_id INTO v_card
  FROM public.credit_cards
  WHERE id = p_credit_card_id AND family_id = p_family_id;

  IF v_card.id IS NULL THEN
    RAISE EXCEPTION 'CREDIT_CARD_NOT_FOUND';
  END IF;

  IF p_principal_paisa <= 0 OR p_monthly_installment_paisa <= 0 THEN
    RAISE EXCEPTION 'INVALID_AMOUNT';
  END IF;

  IF p_total_installments < 2 OR p_total_installments > 120 THEN
    RAISE EXCEPTION 'INVALID_INSTALLMENT_COUNT';
  END IF;

  IF p_billed_installments < 0 OR p_billed_installments > p_total_installments THEN
    RAISE EXCEPTION 'INVALID_BILLED_INSTALLMENTS';
  END IF;

  -- Model A (Deferred EMI): When converting an existing Credit Card EXPENSE entry,
  -- reclassify its EXPENSE debit line into system-hidden EQUITY('Deferred EMI') and
  -- mark entry as TRANSFER. Card liability & Bank Available Limit stay 100% intact,
  -- while the purchase month's Expense & Category totals exclude the lump sum!
  IF p_source_entry_id IS NOT NULL THEN
    SELECT jl.id AS line_id, jl.account_id
    INTO v_source_exp_line
    FROM public.journal_entries je
    JOIN public.journal_lines jl ON jl.journal_entry_id = je.id
    JOIN public.accounts a ON a.id = jl.account_id
    WHERE je.id = p_source_entry_id
      AND je.family_id = p_family_id
      AND je.status = 'POSTED'
      AND je.tx_kind = 'EXPENSE'
      AND a.account_type = 'EXPENSE'
      AND jl.debit_paisa > 0
    LIMIT 1;

    IF v_source_exp_line.line_id IS NOT NULL THEN
      v_deferred_acc_id := public._get_or_create_deferred_emi_account(p_family_id);
      v_resolved_expense_id := COALESCE(v_resolved_expense_id, v_source_exp_line.account_id);

      UPDATE public.journal_lines
      SET account_id = v_deferred_acc_id
      WHERE id = v_source_exp_line.line_id;

      UPDATE public.journal_entries
      SET tx_kind = 'TRANSFER'
      WHERE id = p_source_entry_id;

      v_is_deferred := true;
    END IF;
  END IF;

  v_status := CASE WHEN p_billed_installments >= p_total_installments THEN 'COMPLETED' ELSE 'ACTIVE' END;

  INSERT INTO public.credit_card_emis (
    family_id, credit_card_id, card_account_id, expense_account_id, interest_account_id,
    title, principal_paisa, monthly_installment_paisa, default_interest_paisa,
    total_installments, billed_installments, start_date, source_entry_id,
    is_deferred_expense, status, notes
  )
  VALUES (
    p_family_id, v_card.id, v_card.account_id, v_resolved_expense_id, p_interest_account_id,
    trim(p_title), p_principal_paisa, p_monthly_installment_paisa, COALESCE(p_default_interest_paisa, 0),
    p_total_installments, p_billed_installments, COALESCE(p_start_date, CURRENT_DATE),
    p_source_entry_id, v_is_deferred, v_status, COALESCE(trim(p_notes), '')
  )
  RETURNING id INTO v_emi_id;

  RETURN v_emi_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.post_credit_card_emi_installment(
  p_emi_id uuid,
  p_client_tx_id text,
  p_entry_date date DEFAULT CURRENT_DATE,
  p_installment_paisa bigint DEFAULT NULL,
  p_interest_paisa bigint DEFAULT 0,
  p_expense_account_id uuid DEFAULT NULL,
  p_interest_account_id uuid DEFAULT NULL,
  p_description text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_user_id uuid := auth.uid();
  v_member_id uuid;
  v_role text;
  v_emi record;
  v_next_billed integer;
  v_deferred_acc_id uuid;
  v_exp_acc_id uuid;
  v_interest_acc_id uuid;
  v_exp_entry_id uuid := NULL;
  v_interest_entry_id uuid := NULL;
  v_inst_amount bigint;
  v_prior_released bigint;
  v_interest bigint;
  v_exp_desc text;
  v_int_desc text;
BEGIN
  IF v_user_id IS NULL THEN
    RAISE EXCEPTION 'NOT_AUTHENTICATED';
  END IF;

  SELECT * INTO v_emi
  FROM public.credit_card_emis
  WHERE id = p_emi_id
  FOR UPDATE;

  IF v_emi.id IS NULL THEN
    RAISE EXCEPTION 'EMI_NOT_FOUND';
  END IF;

  SELECT id, role INTO v_member_id, v_role
  FROM public.family_members
  WHERE family_id = v_emi.family_id AND user_id = v_user_id AND is_active = true;

  IF v_role IS NULL OR v_role <> 'HEAD' THEN
    RAISE EXCEPTION 'FORBIDDEN_HEAD_ONLY';
  END IF;

  IF v_emi.status <> 'ACTIVE' OR v_emi.billed_installments >= v_emi.total_installments THEN
    RAISE EXCEPTION 'EMI_ALREADY_COMPLETED';
  END IF;

  v_next_billed := v_emi.billed_installments + 1;
  v_interest := COALESCE(p_interest_paisa, 0);

  -- Model A (Deferred EMI): For converted purchases, release this month's installment
  -- from Deferred EMI (EQUITY) into the original Expense Category without touching the
  -- Credit Card liability (zero double-counting of card debt!).
  IF v_emi.is_deferred_expense THEN
    v_deferred_acc_id := public._get_or_create_deferred_emi_account(v_emi.family_id);
    v_exp_acc_id := COALESCE(p_expense_account_id, v_emi.expense_account_id);
    IF v_exp_acc_id IS NULL THEN
      SELECT id INTO v_exp_acc_id
      FROM public.accounts
      WHERE family_id = v_emi.family_id AND account_type = 'EXPENSE' AND is_archived = false
      ORDER BY created_at ASC
      LIMIT 1;
    END IF;

    IF p_installment_paisa IS NOT NULL AND p_installment_paisa > 0 THEN
      v_inst_amount := p_installment_paisa;
    ELSIF v_next_billed >= v_emi.total_installments THEN
      v_prior_released := v_emi.billed_installments * v_emi.monthly_installment_paisa;
      v_inst_amount := GREATEST(1, v_emi.principal_paisa - v_prior_released);
    ELSE
      v_inst_amount := v_emi.monthly_installment_paisa;
    END IF;

    -- Idempotency check on client_tx_id
    SELECT id INTO v_exp_entry_id
    FROM public.journal_entries
    WHERE family_id = v_emi.family_id AND client_tx_id = p_client_tx_id
    LIMIT 1;

    IF v_exp_entry_id IS NULL THEN
      v_exp_desc := COALESCE(
        NULLIF(trim(p_description), ''),
        format('EMI (%s/%s): %s', v_next_billed, v_emi.total_installments, v_emi.title)
      );

      INSERT INTO public.journal_entries (
        family_id, client_tx_id, tx_kind, status, entry_date,
        description, created_by_member_id, attributed_member_id
      )
      VALUES (
        v_emi.family_id, p_client_tx_id, 'EXPENSE', 'POSTED',
        COALESCE(p_entry_date, CURRENT_DATE), v_exp_desc, v_member_id, v_member_id
      )
      RETURNING id INTO v_exp_entry_id;

      INSERT INTO public.journal_lines (journal_entry_id, account_id, debit_paisa, credit_paisa)
      VALUES
        (v_exp_entry_id, v_exp_acc_id, v_inst_amount, 0),
        (v_exp_entry_id, v_deferred_acc_id, 0, v_inst_amount);
    END IF;
  END IF;

  -- Separate reducing-balance EMI Interest Charge (always adds to Card Liability + Interest Expense)
  IF v_interest > 0 THEN
    v_interest_acc_id := COALESCE(p_interest_account_id, v_emi.interest_account_id);
    IF v_interest_acc_id IS NULL THEN
      SELECT id INTO v_interest_acc_id
      FROM public.accounts
      WHERE family_id = v_emi.family_id AND account_type = 'EXPENSE' AND is_archived = false
        AND (name ILIKE '%à¦¸à§à¦¦%' OR name ILIKE '%à¦šà¦¾à¦°à§à¦œ%' OR name ILIKE '%interest%' OR name ILIKE '%bank%' OR name ILIKE '%card%')
      ORDER BY created_at ASC
      LIMIT 1;
    END IF;
    IF v_interest_acc_id IS NULL THEN
      SELECT id INTO v_interest_acc_id
      FROM public.accounts
      WHERE family_id = v_emi.family_id AND account_type = 'EXPENSE' AND is_archived = false
      ORDER BY created_at ASC
      LIMIT 1;
    END IF;

    v_int_desc := format('EMI Interest (%s/%s): %s', v_next_billed, v_emi.total_installments, v_emi.title);

    v_interest_entry_id := public.post_transaction(
      p_family_id => v_emi.family_id,
      p_tx_kind => 'EXPENSE',
      p_amount_paisa => v_interest,
      p_entry_date => COALESCE(p_entry_date, CURRENT_DATE),
      p_primary_account_id => v_emi.card_account_id,
      p_secondary_account_id => v_interest_acc_id,
      p_description => v_int_desc,
      p_client_tx_id => p_client_tx_id || '_int'
    );
  END IF;

  UPDATE public.credit_card_emis
  SET
    billed_installments = v_next_billed,
    default_interest_paisa = CASE WHEN v_interest > 0 THEN v_interest ELSE default_interest_paisa END,
    expense_account_id = COALESCE(v_exp_acc_id, expense_account_id),
    interest_account_id = COALESCE(v_interest_acc_id, interest_account_id),
    status = CASE WHEN v_next_billed >= total_installments THEN 'COMPLETED' ELSE 'ACTIVE' END,
    updated_at = now()
  WHERE id = p_emi_id;

  RETURN COALESCE(v_exp_entry_id, v_interest_entry_id);
END;
$$;

-- Safeguard 2: Early Settlement RPC â€” closes an active EMI early, releasing any remaining
-- Deferred EMI balance into the expense category and optionally booking an early closure fee.
CREATE OR REPLACE FUNCTION public.settle_credit_card_emi_early(
  p_emi_id uuid,
  p_client_tx_id text,
  p_entry_date date DEFAULT CURRENT_DATE,
  p_early_fee_paisa bigint DEFAULT 0
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_user_id uuid := auth.uid();
  v_member_id uuid;
  v_role text;
  v_emi record;
  v_deferred_acc_id uuid;
  v_exp_acc_id uuid;
  v_fee_acc_id uuid;
  v_remaining_paisa bigint;
  v_exp_entry_id uuid := NULL;
  v_fee_entry_id uuid := NULL;
BEGIN
  IF v_user_id IS NULL THEN
    RAISE EXCEPTION 'NOT_AUTHENTICATED';
  END IF;

  SELECT * INTO v_emi
  FROM public.credit_card_emis
  WHERE id = p_emi_id
  FOR UPDATE;

  IF v_emi.id IS NULL THEN
    RAISE EXCEPTION 'EMI_NOT_FOUND';
  END IF;

  SELECT id, role INTO v_member_id, v_role
  FROM public.family_members
  WHERE family_id = v_emi.family_id AND user_id = v_user_id AND is_active = true;

  IF v_role IS NULL OR v_role <> 'HEAD' THEN
    RAISE EXCEPTION 'FORBIDDEN_HEAD_ONLY';
  END IF;

  IF v_emi.status <> 'ACTIVE' OR v_emi.billed_installments >= v_emi.total_installments THEN
    RAISE EXCEPTION 'EMI_ALREADY_COMPLETED';
  END IF;

  v_remaining_paisa := GREATEST(
    0,
    v_emi.principal_paisa - (v_emi.billed_installments * v_emi.monthly_installment_paisa)
  );

  IF v_emi.is_deferred_expense AND v_remaining_paisa > 0 THEN
    v_deferred_acc_id := public._get_or_create_deferred_emi_account(v_emi.family_id);
    v_exp_acc_id := v_emi.expense_account_id;
    IF v_exp_acc_id IS NULL THEN
      SELECT id INTO v_exp_acc_id
      FROM public.accounts
      WHERE family_id = v_emi.family_id AND account_type = 'EXPENSE' AND is_archived = false
      ORDER BY created_at ASC
      LIMIT 1;
    END IF;

    INSERT INTO public.journal_entries (
      family_id, client_tx_id, tx_kind, status, entry_date,
      description, created_by_member_id, attributed_member_id
    )
    VALUES (
      v_emi.family_id, p_client_tx_id, 'EXPENSE', 'POSTED',
      COALESCE(p_entry_date, CURRENT_DATE),
      format('EMI Early Settlement: %s', v_emi.title),
      v_member_id, v_member_id
    )
    RETURNING id INTO v_exp_entry_id;

    INSERT INTO public.journal_lines (journal_entry_id, account_id, debit_paisa, credit_paisa)
    VALUES
      (v_exp_entry_id, v_exp_acc_id, v_remaining_paisa, 0),
      (v_exp_entry_id, v_deferred_acc_id, 0, v_remaining_paisa);
  END IF;

  IF COALESCE(p_early_fee_paisa, 0) > 0 THEN
    SELECT id INTO v_fee_acc_id
    FROM public.accounts
    WHERE family_id = v_emi.family_id AND account_type = 'EXPENSE' AND is_archived = false
      AND (name ILIKE '%à¦¸à§à¦¦%' OR name ILIKE '%à¦šà¦¾à¦°à§à¦œ%' OR name ILIKE '%interest%' OR name ILIKE '%bank%' OR name ILIKE '%card%')
    ORDER BY created_at ASC
    LIMIT 1;
    IF v_fee_acc_id IS NULL THEN
      SELECT id INTO v_fee_acc_id
      FROM public.accounts
      WHERE family_id = v_emi.family_id AND account_type = 'EXPENSE' AND is_archived = false
      ORDER BY created_at ASC
      LIMIT 1;
    END IF;

    v_fee_entry_id := public.post_transaction(
      p_family_id => v_emi.family_id,
      p_tx_kind => 'EXPENSE',
      p_amount_paisa => p_early_fee_paisa,
      p_entry_date => COALESCE(p_entry_date, CURRENT_DATE),
      p_primary_account_id => v_emi.card_account_id,
      p_secondary_account_id => v_fee_acc_id,
      p_description => format('EMI Early Settlement Fee: %s', v_emi.title),
      p_client_tx_id => p_client_tx_id || '_fee'
    );
  END IF;

  UPDATE public.credit_card_emis
  SET
    billed_installments = total_installments,
    status = 'COMPLETED',
    updated_at = now()
  WHERE id = p_emi_id;

  RETURN COALESCE(v_exp_entry_id, v_fee_entry_id);
END;
$$;

GRANT EXECUTE ON FUNCTION public.settle_credit_card_emi_early(
  uuid, text, date, bigint
) TO authenticated;

-- Backfill any existing active EMIs that were converted from a POSTED EXPENSE entry (e.g. à¦¸à§à¦®à¦¿ à¦“à¦­à§‡à¦¨)
DO $$
DECLARE
  r record;
  v_def_id uuid;
  v_line record;
BEGIN
  FOR r IN
    SELECT id, family_id, source_entry_id, expense_account_id
    FROM public.credit_card_emis
    WHERE source_entry_id IS NOT NULL AND is_deferred_expense = false
  LOOP
    SELECT jl.id AS line_id, jl.account_id
    INTO v_line
    FROM public.journal_entries je
    JOIN public.journal_lines jl ON jl.journal_entry_id = je.id
    JOIN public.accounts a ON a.id = jl.account_id
    WHERE je.id = r.source_entry_id
      AND je.status = 'POSTED'
      AND je.tx_kind = 'EXPENSE'
      AND a.account_type = 'EXPENSE'
      AND jl.debit_paisa > 0
    LIMIT 1;

    IF v_line.line_id IS NOT NULL THEN
      v_def_id := public._get_or_create_deferred_emi_account(r.family_id);

      UPDATE public.journal_lines
      SET account_id = v_def_id
      WHERE id = v_line.line_id;

      UPDATE public.journal_entries
      SET tx_kind = 'TRANSFER'
      WHERE id = r.source_entry_id;

      UPDATE public.credit_card_emis
      SET is_deferred_expense = true,
          expense_account_id = COALESCE(expense_account_id, v_line.account_id),
          updated_at = now()
      WHERE id = r.id;
    END IF;
  END LOOP;
END $$;



-- =====================================================================
-- 202612030060_investment_reinvest_interest.sql
-- =====================================================================
-- Migration 0060: Support Reinvested / Capitalized Interest directly into DPS / FDR investment accounts
-- Allows `record_investment_payment(p_kind => 'INTEREST', p_cash_account_id => v_inv.account_id)`
-- so net interest (gross - TDS) debits the investment SAVINGS account itself, TDS debits the TDS
-- expense category, and gross interest credits the investment income category â€” keeping double-entry
-- balanced and growing the DPS/FDR balance until maturity cash-out.

CREATE OR REPLACE FUNCTION public.record_investment_payment(
  p_investment_id uuid,
  p_kind text,
  p_period_no integer,
  p_due_date date,
  p_entry_date date,
  p_gross_paisa bigint,
  p_tds_paisa bigint,
  p_principal_paisa bigint,
  p_cash_account_id uuid,
  p_client_tx_id uuid,
  p_description text DEFAULT ''::text
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'extensions'
AS $function$
DECLARE
  v_inv        public.investments;
  v_caller     public.family_members;
  v_account    public.accounts;
  v_cash       public.accounts;
  v_gross      bigint;
  v_tds        bigint;
  v_principal  bigint;
  v_net_cash   bigint;
  v_entry_id   uuid;
  v_existing   uuid;
  v_balance    bigint;
  v_kind       public.tx_kind;
  v_subtype    public.transfer_subtype;
  v_desc       text;
  v_period     int;
  v_is_reinvest boolean := false;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'UNAUTHENTICATED: Authentication is required';
  END IF;

  IF p_investment_id IS NULL OR p_client_tx_id IS NULL OR p_entry_date IS NULL THEN
    RAISE EXCEPTION 'INVALID_INPUT: investment, entry date and client_tx_id are required';
  END IF;

  IF p_kind IS NULL OR p_kind NOT IN ('INTEREST', 'INSTALLMENT', 'MATURITY') THEN
    RAISE EXCEPTION 'INVALID_INPUT: Unknown payment kind';
  END IF;

  SELECT * INTO v_inv FROM public.investments WHERE id = p_investment_id FOR UPDATE;
  IF v_inv.id IS NULL THEN
    RAISE EXCEPTION 'INVESTMENT_NOT_FOUND: Investment not found';
  END IF;

  v_caller := public.current_active_member(v_inv.family_id);
  IF v_caller.id IS NULL OR v_caller.role IS DISTINCT FROM 'HEAD'::public.member_role THEN
    RAISE EXCEPTION 'FORBIDDEN_HEAD_ONLY: Only active family head can manage investments';
  END IF;

  SELECT je.id INTO v_existing
  FROM public.journal_entries AS je
  WHERE je.family_id = v_inv.family_id AND je.client_tx_id = p_client_tx_id;
  IF v_existing IS NOT NULL THEN
    RETURN v_existing;
  END IF;

  v_gross := COALESCE(p_gross_paisa, 0);
  v_tds := COALESCE(p_tds_paisa, 0);
  v_principal := COALESCE(p_principal_paisa, 0);
  v_period := COALESCE(p_period_no, 0);

  IF v_gross < 0 OR v_tds < 0 OR v_principal < 0 OR v_period < 0 THEN
    RAISE EXCEPTION 'INVALID_AMOUNT: Amounts must be >= 0';
  END IF;
  IF v_tds > v_gross THEN
    RAISE EXCEPTION 'INVALID_AMOUNT: TDS cannot exceed gross interest';
  END IF;

  IF p_cash_account_id IS NULL THEN
    p_cash_account_id := v_inv.payout_account_id;
  END IF;
  IF p_cash_account_id IS NULL THEN
    RAISE EXCEPTION 'INVALID_INPUT: A cash, bank or MFS account is required';
  END IF;

  SELECT * INTO v_account FROM public.accounts WHERE id = v_inv.account_id FOR UPDATE;

  -- Allow INTEREST to be reinvested/capitalized directly into the investment account itself (e.g. DPS / compounding FDR).
  IF p_kind = 'INTEREST' AND p_cash_account_id = v_inv.account_id THEN
    v_is_reinvest := true;
    v_cash := v_account;
  ELSE
    SELECT * INTO v_cash FROM public.accounts WHERE id = p_cash_account_id FOR UPDATE;
    IF v_cash.id IS NULL OR v_cash.family_id <> v_inv.family_id
       OR NOT (v_cash.account_type = 'ASSET' AND v_cash.subtype IN ('CASH', 'BANK', 'MFS')) THEN
      RAISE EXCEPTION 'INVALID_ACCOUNT_PAIRING: Account must be a cash, bank or MFS account of this family';
    END IF;
  END IF;

  IF v_cash.is_archived THEN
    RAISE EXCEPTION 'ACCOUNT_ARCHIVED: Account is archived';
  END IF;

  PERFORM public._assert_entry_date_unlocked(v_inv.family_id, p_entry_date);

  IF v_period > 0 OR p_kind = 'MATURITY' THEN
    DELETE FROM public.investment_payments AS ip
    USING public.journal_entries AS je
    WHERE ip.journal_entry_id = je.id
      AND je.status = 'VOIDED'
      AND ip.investment_id = v_inv.id
      AND ip.kind = p_kind
      AND ip.period_no = v_period;

    IF EXISTS (
      SELECT 1 FROM public.investment_payments AS ip
      WHERE ip.investment_id = v_inv.id AND ip.kind = p_kind AND ip.period_no = v_period
    ) THEN
      RAISE EXCEPTION 'DUPLICATE_PAYMENT: This period is already recorded';
    END IF;
  END IF;

  v_desc := COALESCE(NULLIF(btrim(p_description, E' \t\r\n'), ''), v_inv.name);

  IF p_kind = 'INTEREST' THEN
    IF v_gross = 0 THEN
      RAISE EXCEPTION 'INVALID_AMOUNT: Interest must be > 0';
    END IF;
    IF v_inv.income_account_id IS NULL THEN
      RAISE EXCEPTION 'INCOME_ACCOUNT_REQUIRED: Set an income category on this investment first';
    END IF;
    IF v_tds > 0 AND v_inv.tds_account_id IS NULL THEN
      RAISE EXCEPTION 'TDS_ACCOUNT_REQUIRED: Set a TDS expense category on this investment first';
    END IF;
    v_kind := 'INCOME';
    v_subtype := NULL;
    v_net_cash := v_gross - v_tds;
    v_principal := 0;
  ELSIF p_kind = 'INSTALLMENT' THEN
    IF v_principal = 0 THEN
      RAISE EXCEPTION 'INVALID_AMOUNT: Installment must be > 0';
    END IF;
    v_kind := 'TRANSFER';
    v_subtype := 'SAVINGS_CONTRIBUTION';
    v_gross := 0;
    v_tds := 0;
    v_net_cash := v_principal;
  ELSE
    IF v_principal + v_gross = 0 THEN
      RAISE EXCEPTION 'INVALID_AMOUNT: Maturity amount must be > 0';
    END IF;
    IF v_gross > 0 AND v_inv.income_account_id IS NULL THEN
      RAISE EXCEPTION 'INCOME_ACCOUNT_REQUIRED: Set an income category on this investment first';
    END IF;
    IF v_tds > 0 AND v_inv.tds_account_id IS NULL THEN
      RAISE EXCEPTION 'TDS_ACCOUNT_REQUIRED: Set a TDS expense category on this investment first';
    END IF;
    IF v_principal > 0 THEN
      SELECT COALESCE(SUM(jl.debit_paisa - jl.credit_paisa), 0)::bigint
      INTO v_balance
      FROM public.journal_lines AS jl
      JOIN public.journal_entries AS je ON je.id = jl.journal_entry_id
      WHERE jl.account_id = v_inv.account_id AND je.status = 'POSTED';
      IF v_principal > v_balance THEN
        RAISE EXCEPTION 'INSUFFICIENT_BALANCE: Principal returned exceeds the investment balance';
      END IF;
    END IF;
    IF v_gross > 0 THEN
      v_kind := 'INCOME';
      v_subtype := NULL;
    ELSE
      v_kind := 'TRANSFER';
      v_subtype := 'SAVINGS_CONTRIBUTION';
    END IF;
    v_net_cash := v_principal + v_gross - v_tds;
  END IF;

  INSERT INTO public.journal_entries (
    family_id, client_tx_id, entry_date, tx_kind, transfer_subtype, description,
    created_by_member_id, attributed_member_id
  ) VALUES (
    v_inv.family_id, p_client_tx_id, p_entry_date, v_kind, v_subtype, v_desc,
    v_caller.id, COALESCE(v_account.owner_member_id, v_caller.id)
  )
  ON CONFLICT (family_id, client_tx_id) DO NOTHING
  RETURNING id INTO v_entry_id;

  IF v_entry_id IS NULL THEN
    SELECT je.id INTO v_existing
    FROM public.journal_entries AS je
    WHERE je.family_id = v_inv.family_id AND je.client_tx_id = p_client_tx_id;
    RETURN v_existing;
  END IF;

  IF p_kind = 'INSTALLMENT' THEN
    INSERT INTO public.journal_lines (journal_entry_id, account_id, debit_paisa, credit_paisa)
    VALUES
      (v_entry_id, v_inv.account_id, v_principal, 0),
      (v_entry_id, p_cash_account_id, 0, v_principal);
  ELSE
    IF v_net_cash > 0 THEN
      INSERT INTO public.journal_lines (journal_entry_id, account_id, debit_paisa, credit_paisa)
      VALUES (v_entry_id, p_cash_account_id, v_net_cash, 0);
    END IF;
    IF v_tds > 0 THEN
      INSERT INTO public.journal_lines (journal_entry_id, account_id, debit_paisa, credit_paisa)
      VALUES (v_entry_id, v_inv.tds_account_id, v_tds, 0);
    END IF;
    IF v_principal > 0 THEN
      INSERT INTO public.journal_lines (journal_entry_id, account_id, debit_paisa, credit_paisa)
      VALUES (v_entry_id, v_inv.account_id, 0, v_principal);
    END IF;
    IF v_gross > 0 THEN
      INSERT INTO public.journal_lines (journal_entry_id, account_id, debit_paisa, credit_paisa)
      VALUES (v_entry_id, v_inv.income_account_id, 0, v_gross);
    END IF;
  END IF;

  INSERT INTO public.investment_payments (
    investment_id, family_id, kind, period_no, due_date, entry_date,
    gross_paisa, tds_paisa, principal_paisa, journal_entry_id
  ) VALUES (
    v_inv.id, v_inv.family_id, p_kind, v_period, p_due_date, p_entry_date,
    v_gross, v_tds, v_principal, v_entry_id
  );

  IF p_kind = 'MATURITY' THEN
    UPDATE public.investments SET status = 'MATURED' WHERE id = v_inv.id;
  END IF;

  RETURN v_entry_id;
END;
$function$;

