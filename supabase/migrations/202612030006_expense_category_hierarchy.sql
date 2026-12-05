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
