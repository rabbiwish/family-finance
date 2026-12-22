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
