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
