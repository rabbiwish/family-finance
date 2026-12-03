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
