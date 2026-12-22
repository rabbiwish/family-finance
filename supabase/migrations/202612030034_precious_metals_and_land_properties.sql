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
