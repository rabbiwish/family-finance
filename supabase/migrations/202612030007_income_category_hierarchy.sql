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
