BEGIN;

CREATE EXTENSION IF NOT EXISTS pgtap WITH SCHEMA extensions;
SET LOCAL search_path TO public, extensions;

SELECT plan(42);

-- ---------------------------------------------------------------------------
-- 1. RPC metadata, volatility, and privilege hardening
-- ---------------------------------------------------------------------------

SELECT is(
  (
    SELECT count(*)::int
    FROM pg_proc AS p
    JOIN pg_namespace AS n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public'
      AND p.proname IN ('get_dashboard_summary', 'get_monthly_report')
      AND p.prosecdef = true
      AND p.provolatile = 's'
      AND EXISTS (
        SELECT 1
        FROM unnest(p.proconfig) AS cfg
        WHERE cfg ~ '^search_path=public,\s*extensions$'
      )
  ),
  2,
  'Both reporting RPCs exist as STABLE SECURITY DEFINER with search_path = public, extensions'
);

SELECT is(
  (
    SELECT bool_and(has_function_privilege('authenticated', p.oid, 'EXECUTE'))
    FROM pg_proc AS p
    JOIN pg_namespace AS n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public'
      AND p.proname IN ('get_dashboard_summary', 'get_monthly_report')
  ),
  true,
  'authenticated role has EXECUTE privilege on both reporting RPCs'
);

SELECT is(
  (
    SELECT bool_and(
      NOT has_function_privilege('public', p.oid, 'EXECUTE')
      AND NOT has_function_privilege('anon', p.oid, 'EXECUTE')
    )
    FROM pg_proc AS p
    JOIN pg_namespace AS n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public'
      AND p.proname IN ('get_dashboard_summary', 'get_monthly_report')
  ),
  true,
  'PUBLIC and anon do not have EXECUTE privilege on either reporting RPC'
);

-- ---------------------------------------------------------------------------
-- 2. Test user & family fixtures (Head, Wife, Brother, Outsider)
-- ---------------------------------------------------------------------------

INSERT INTO auth.users (
  id,
  instance_id,
  aud,
  role,
  email,
  encrypted_password,
  email_confirmed_at,
  raw_app_meta_data,
  raw_user_meta_data,
  created_at,
  updated_at
) VALUES
  (
    '55555555-5555-5555-5555-555555555001',
    '00000000-0000-0000-0000-000000000000',
    'authenticated',
    'authenticated',
    'head-reporting@example.com',
    '',
    now(),
    '{"provider":"email","providers":["email"]}'::jsonb,
    '{}'::jsonb,
    now(),
    now()
  ),
  (
    '55555555-5555-5555-5555-555555555002',
    '00000000-0000-0000-0000-000000000000',
    'authenticated',
    'authenticated',
    'wife-reporting@example.com',
    '',
    now(),
    '{"provider":"email","providers":["email"]}'::jsonb,
    '{}'::jsonb,
    now(),
    now()
  ),
  (
    '55555555-5555-5555-5555-555555555003',
    '00000000-0000-0000-0000-000000000000',
    'authenticated',
    'authenticated',
    'brother-reporting@example.com',
    '',
    now(),
    '{"provider":"email","providers":["email"]}'::jsonb,
    '{}'::jsonb,
    now(),
    now()
  ),
  (
    '55555555-5555-5555-5555-555555555004',
    '00000000-0000-0000-0000-000000000000',
    'authenticated',
    'authenticated',
    'outsider-reporting@example.com',
    '',
    now(),
    '{"provider":"email","providers":["email"]}'::jsonb,
    '{}'::jsonb,
    now(),
    now()
  );

-- Unauthenticated guard checks before setting JWT subject
SELECT set_config('request.jwt.claim.sub', '', true);
SELECT set_config('request.jwt.claims', '', true);
SET LOCAL ROLE authenticated;

SELECT throws_like(
  $sql$
  SELECT public.get_dashboard_summary('55555555-5555-5555-5555-555555555099'::uuid, '2026-12');
  $sql$,
  '%UNAUTHENTICATED%',
  'get_dashboard_summary rejects unauthenticated caller with UNAUTHENTICATED'
);

SELECT throws_like(
  $sql$
  SELECT public.get_monthly_report('55555555-5555-5555-5555-555555555099'::uuid, '2026-12');
  $sql$,
  '%UNAUTHENTICATED%',
  'get_monthly_report rejects unauthenticated caller with UNAUTHENTICATED'
);

-- Head creates Family A and invites Wife + Brother
RESET ROLE;
SELECT set_config('request.jwt.claim.sub', '55555555-5555-5555-5555-555555555001', true);
SELECT set_config('request.jwt.claims', '{"sub":"55555555-5555-5555-5555-555555555001","role":"authenticated"}', true);
SET LOCAL ROLE authenticated;

SELECT lives_ok(
  $sql$
  DO $do$
  DECLARE
    v_fam uuid;
  BEGIN
    v_fam := public.create_family('রহমান পরিবার', 'রকিব');
    PERFORM set_config('app_test.family_a_id', v_fam::text, true);
    PERFORM set_config('app_test.invite_wife_token', public.create_family_invite(v_fam)->>'token', true);
    PERFORM set_config('app_test.invite_brother_token', public.create_family_invite(v_fam)->>'token', true);
  END;
  $do$;
  $sql$,
  'HEAD creates Family A and two invite tokens'
);

-- Wife joins Family A
RESET ROLE;
SELECT set_config('request.jwt.claim.sub', '55555555-5555-5555-5555-555555555002', true);
SELECT set_config('request.jwt.claims', '{"sub":"55555555-5555-5555-5555-555555555002","role":"authenticated"}', true);
SET LOCAL ROLE authenticated;

SELECT lives_ok(
  $sql$
  SELECT public.join_family_by_invite(current_setting('app_test.invite_wife_token'), 'সুমাইয়া');
  $sql$,
  'Wife joins Family A as active MEMBER'
);

-- Brother joins Family A
RESET ROLE;
SELECT set_config('request.jwt.claim.sub', '55555555-5555-5555-5555-555555555003', true);
SELECT set_config('request.jwt.claims', '{"sub":"55555555-5555-5555-5555-555555555003","role":"authenticated"}', true);
SET LOCAL ROLE authenticated;

SELECT lives_ok(
  $sql$
  SELECT public.join_family_by_invite(current_setting('app_test.invite_brother_token'), 'তানভীর');
  $sql$,
  'Brother joins Family A as active MEMBER'
);

-- Capture member and seeded category/wallet IDs as superuser
RESET ROLE;
SELECT set_config(
  'app_test.head_id',
  (
    SELECT id::text FROM public.family_members
    WHERE family_id = current_setting('app_test.family_a_id')::uuid
      AND user_id = '55555555-5555-5555-5555-555555555001'
  ),
  true
);
SELECT set_config(
  'app_test.wife_id',
  (
    SELECT id::text FROM public.family_members
    WHERE family_id = current_setting('app_test.family_a_id')::uuid
      AND user_id = '55555555-5555-5555-5555-555555555002'
  ),
  true
);
SELECT set_config(
  'app_test.brother_id',
  (
    SELECT id::text FROM public.family_members
    WHERE family_id = current_setting('app_test.family_a_id')::uuid
      AND user_id = '55555555-5555-5555-5555-555555555003'
  ),
  true
);
SELECT set_config(
  'app_test.head_cash_id',
  (
    SELECT id::text FROM public.accounts
    WHERE family_id = current_setting('app_test.family_a_id')::uuid
      AND owner_member_id = current_setting('app_test.head_id')::uuid
      AND subtype = 'CASH'
  ),
  true
);
SELECT set_config(
  'app_test.wife_cash_id',
  (
    SELECT id::text FROM public.accounts
    WHERE family_id = current_setting('app_test.family_a_id')::uuid
      AND owner_member_id = current_setting('app_test.wife_id')::uuid
      AND subtype = 'CASH'
  ),
  true
);
SELECT set_config(
  'app_test.brother_cash_id',
  (
    SELECT id::text FROM public.accounts
    WHERE family_id = current_setting('app_test.family_a_id')::uuid
      AND owner_member_id = current_setting('app_test.brother_id')::uuid
      AND subtype = 'CASH'
  ),
  true
);
SELECT set_config(
  'app_test.salary_id',
  (
    SELECT id::text FROM public.accounts
    WHERE family_id = current_setting('app_test.family_a_id')::uuid
      AND account_type = 'INCOME' AND name = 'বেতন (Salary)'
  ),
  true
);
SELECT set_config(
  'app_test.groceries_id',
  (
    SELECT id::text FROM public.accounts
    WHERE family_id = current_setting('app_test.family_a_id')::uuid
      AND account_type = 'EXPENSE' AND name = 'বাজার ও খাবার (Groceries & Food)'
  ),
  true
);
SELECT set_config(
  'app_test.rent_id',
  (
    SELECT id::text FROM public.accounts
    WHERE family_id = current_setting('app_test.family_a_id')::uuid
      AND account_type = 'EXPENSE' AND name = 'বাসা ভাড়া ও ইউটিলিটি (Rent & Utilities)'
  ),
  true
);
SELECT set_config(
  'app_test.medical_id',
  (
    SELECT id::text FROM public.accounts
    WHERE family_id = current_setting('app_test.family_a_id')::uuid
      AND account_type = 'EXPENSE' AND name = 'চিকিৎসা ও ওষুধ (Medical & Health)'
  ),
  true
);
SELECT set_config(
  'app_test.transport_id',
  (
    SELECT id::text FROM public.accounts
    WHERE family_id = current_setting('app_test.family_a_id')::uuid
      AND account_type = 'EXPENSE' AND name = 'যাতায়াত ও জ্বালানি (Transport & Fuel)'
  ),
  true
);
SELECT set_config(
  'app_test.clothing_id',
  (
    SELECT id::text FROM public.accounts
    WHERE family_id = current_setting('app_test.family_a_id')::uuid
      AND account_type = 'EXPENSE' AND name = 'পোশাক ও শপিং (Clothing & Shopping)'
  ),
  true
);
SELECT set_config(
  'app_test.interest_id',
  (
    SELECT id::text FROM public.accounts
    WHERE family_id = current_setting('app_test.family_a_id')::uuid
      AND account_type = 'EXPENSE' AND name = 'ঋণের সুদ ও ব্যাংক চার্জ (Interest & Bank Charges)'
  ),
  true
);

-- ---------------------------------------------------------------------------
-- 3. Input validation, outsider guard, and empty-family baseline
-- ---------------------------------------------------------------------------

-- Outsider guard (Assertion 5)
SELECT set_config('request.jwt.claim.sub', '55555555-5555-5555-5555-555555555004', true);
SELECT set_config('request.jwt.claims', '{"sub":"55555555-5555-5555-5555-555555555004","role":"authenticated"}', true);
SET LOCAL ROLE authenticated;

SELECT throws_like(
  $sql$
  SELECT public.get_dashboard_summary(current_setting('app_test.family_a_id')::uuid, '2026-12');
  $sql$,
  '%FORBIDDEN_NOT_MEMBER%',
  'Outsider receives FORBIDDEN_NOT_MEMBER from get_dashboard_summary'
);

SELECT throws_like(
  $sql$
  SELECT public.get_monthly_report(current_setting('app_test.family_a_id')::uuid, '2026-12');
  $sql$,
  '%FORBIDDEN_NOT_MEMBER%',
  'Outsider receives FORBIDDEN_NOT_MEMBER from get_monthly_report'
);

-- Year-month validation & empty-family baseline as HEAD
RESET ROLE;
SELECT set_config('request.jwt.claim.sub', '55555555-5555-5555-5555-555555555001', true);
SELECT set_config('request.jwt.claims', '{"sub":"55555555-5555-5555-5555-555555555001","role":"authenticated"}', true);
SET LOCAL ROLE authenticated;

SELECT throws_like(
  $sql$
  SELECT public.get_dashboard_summary(current_setting('app_test.family_a_id')::uuid, '2026-13');
  $sql$,
  '%INVALID_YEAR_MONTH%',
  'get_dashboard_summary rejects invalid year_month 2026-13 with INVALID_YEAR_MONTH'
);

SELECT throws_like(
  $sql$
  SELECT public.get_monthly_report(current_setting('app_test.family_a_id')::uuid, E'2026-12\n');
  $sql$,
  '%INVALID_YEAR_MONTH%',
  'get_monthly_report rejects trailing newline in year_month with INVALID_YEAR_MONTH'
);

SELECT is(
  (
    SELECT
      (d->>'total_assets_paisa')::bigint
      || '|' || (d->>'total_liabilities_paisa')::bigint
      || '|' || (d->>'net_worth_paisa')::bigint
      || '|' || (d->>'prev_month_net_worth_paisa')::bigint
      || '|' || (d->>'month_income_paisa')::bigint
      || '|' || (d->>'month_expense_paisa')::bigint
      || '|' || (d->>'month_surplus_paisa')::bigint
      || '|' || jsonb_array_length(d->'accounts')::text
      || '|' || (d->'spending_by_category')::text
      || '|' || (d->'recent_entries')::text
    FROM (
      SELECT public.get_dashboard_summary(current_setting('app_test.family_a_id')::uuid, '2026-12') AS d
    ) AS s
  ),
  '0|0|0|0|0|0|0|3|[]|[]',
  'Empty family get_dashboard_summary returns 0 totals, 3 active wallets, and empty JSON arrays'
);

SELECT is(
  (
    SELECT
      (r->>'is_locked')::text
      || '|' || (r->>'is_balanced')::text
      || '|' || (r->>'end_net_worth_paisa')::text
      || '|' || (r->'income_by_category')::text
      || '|' || (r->'spent_expense_categories')::text
      || '|' || jsonb_array_length(r->'unspent_expense_categories')::text
      || '|' || jsonb_array_length(r->'member_summary')::text
      || '|' || jsonb_array_length(r->'balance_sheet_accounts')::text
      || '|' || jsonb_array_length(r->'six_month_trend')::text
    FROM (
      SELECT public.get_monthly_report(current_setting('app_test.family_a_id')::uuid, '2026-12') AS r
    ) AS s
  ),
  'false|true|0|[]|[]|11|3|3|6',
  'Empty family get_monthly_report returns is_balanced=true, 11 unspent categories, 3 members, and 6 trend months'
);

-- ---------------------------------------------------------------------------
-- 4. Multi-month ledger setup (2026-06 through 2026-12)
-- ---------------------------------------------------------------------------

-- Step A: Head creates accounts, June-Nov ledger history, and locks 2026-11
SELECT lives_ok(
  $sql$
  DO $do$
  DECLARE
    v_fam          uuid := current_setting('app_test.family_a_id')::uuid;
    v_head         uuid := current_setting('app_test.head_id')::uuid;
    v_bank         uuid;
    v_gold         uuid;
    v_loan         uuid;
    v_temp_mfs     uuid;
    v_archived_exp uuid;
  BEGIN
    v_bank := public.create_account(
      v_fam, 'প্রাইম ব্যাংক', 'ASSET', 'BANK', v_head, 5000000, DATE '2026-06-01',
      '55555555-5555-5555-5555-000000000101'::uuid
    );
    v_gold := public.create_account(
      v_fam, 'স্বর্ণ (Gold)', 'ASSET', 'FIXED_ASSET', NULL, 8000000, DATE '2026-06-01',
      '55555555-5555-5555-5555-000000000102'::uuid
    );
    v_loan := public.create_account(
      v_fam, 'হোম লোন', 'LIABILITY', 'LOAN', NULL, 2000000, DATE '2026-06-01',
      '55555555-5555-5555-5555-000000000103'::uuid
    );
    v_temp_mfs := public.create_account(v_fam, 'পুরনো বিকাশ', 'ASSET', 'MFS', v_head, 0);
    v_archived_exp := public.create_account(v_fam, 'পুরনো খরচ', 'EXPENSE', 'CATEGORY', NULL, 0);
    PERFORM public.update_account(v_archived_exp, 'পুরনো খরচ', true);

    PERFORM set_config('app_test.head_bank_id', v_bank::text, true);
    PERFORM set_config('app_test.gold_id', v_gold::text, true);
    PERFORM set_config('app_test.loan_id', v_loan::text, true);
    PERFORM set_config('app_test.temp_mfs_id', v_temp_mfs::text, true);
    PERFORM set_config('app_test.archived_exp_id', v_archived_exp::text, true);

    -- 2026-07: +1,000,000 Salary, -300,000 Rent => NW 11,700,000
    PERFORM public.post_transaction(
      v_fam, '55555555-5555-5555-5555-000000000201'::uuid, DATE '2026-07-05',
      'INCOME', 1000000, current_setting('app_test.salary_id')::uuid, v_bank, 'জুলাই বেতন'
    );
    PERFORM public.post_transaction(
      v_fam, '55555555-5555-5555-5555-000000000202'::uuid, DATE '2026-07-10',
      'EXPENSE', 300000, v_bank, current_setting('app_test.rent_id')::uuid, 'জুলাই ভাড়া'
    );

    -- 2026-09: Revalue Gold 8,000,000 -> 9,500,000 (+1,500,000 equity reserve, 0 income) => NW 13,200,000
    PERFORM public.revalue_asset(
      v_gold, '55555555-5555-5555-5555-000000000203'::uuid, DATE '2026-09-15',
      9500000, 'স্বর্ণের দাম বৃদ্ধি'
    );

    -- 2026-10: Self transfer 100,000 to temp_mfs + Loan repayment (400,000 principal + 50,000 interest) => NW 13,150,000
    PERFORM public.post_transaction(
      v_fam, '55555555-5555-5555-5555-000000000204'::uuid, DATE '2026-10-05',
      'TRANSFER', 100000, v_bank, v_temp_mfs, 'অস্থায়ী বিকাশ জমানো'
    );
    PERFORM set_config(
      'app_test.loan_repay_entry_id',
      public.post_transaction(
        v_fam, '55555555-5555-5555-5555-000000000205'::uuid, DATE '2026-10-12',
        'LOAN_REPAYMENT', 400000, v_bank, v_loan, 'অক্টোবর কিস্তি',
        50000, current_setting('app_test.interest_id')::uuid
      )::text,
      true
    );

    -- 2026-11: Drain & archive temp_mfs, borrow 500,000 loan, spend 200,000 transport => NW 12,950,000
    PERFORM public.post_transaction(
      v_fam, '55555555-5555-5555-5555-000000000206'::uuid, DATE '2026-11-02',
      'TRANSFER', 100000, v_temp_mfs, v_bank, 'পুরনো বিকাশ খালি করা'
    );
    PERFORM public.update_account(v_temp_mfs, 'পুরনো বিকাশ', true);
    PERFORM public.post_transaction(
      v_fam, '55555555-5555-5555-5555-000000000207'::uuid, DATE '2026-11-10',
      'LOAN_BORROW', 500000, v_loan, v_bank, 'অতিরিক্ত ধার'
    );
    PERFORM public.post_transaction(
      v_fam, '55555555-5555-5555-5555-000000000208'::uuid, DATE '2026-11-20',
      'EXPENSE', 200000, v_bank, current_setting('app_test.transport_id')::uuid, 'নভেম্বর যাতায়াত'
    );

    -- Lock 2026-11
    PERFORM public.toggle_month_lock(v_fam, '2026-11', true);
  END;
  $do$;
  $sql$,
  'HEAD creates accounts, multi-month history (2026-06..2026-11), and locks 2026-11'
);

-- Step B: Head posts December salary and internal member transfers (Wife 1M, Brother 500k)
SELECT lives_ok(
  $sql$
  DO $do$
  DECLARE
    v_fam uuid := current_setting('app_test.family_a_id')::uuid;
    v_bank uuid := current_setting('app_test.head_bank_id')::uuid;
  BEGIN
    PERFORM public.post_transaction(
      v_fam, '55555555-5555-5555-5555-000000000301'::uuid, DATE '2026-12-01',
      'INCOME', 6000000, current_setting('app_test.salary_id')::uuid, v_bank, 'ডিসেম্বর বেতন'
    );
    PERFORM set_config(
      'app_test.wife_transfer_entry_id',
      public.post_transaction(
        v_fam, '55555555-5555-5555-5555-000000000302'::uuid, DATE '2026-12-02',
        'TRANSFER', 1000000, v_bank, current_setting('app_test.wife_cash_id')::uuid, 'সংসার খরচ'
      )::text,
      true
    );
    PERFORM public.post_transaction(
      v_fam, '55555555-5555-5555-5555-000000000303'::uuid, DATE '2026-12-03',
      'TRANSFER', 500000, v_bank, current_setting('app_test.brother_cash_id')::uuid, 'ভাইয়ের হাতখরচ'
    );
  END;
  $do$;
  $sql$,
  'HEAD posts December salary and MEMBER_TRANSFER entries to Wife and Brother'
);

-- Step C: Wife posts December expenses and pure-voids one entry
RESET ROLE;
SELECT set_config('request.jwt.claim.sub', '55555555-5555-5555-5555-555555555002', true);
SELECT set_config('request.jwt.claims', '{"sub":"55555555-5555-5555-5555-555555555002","role":"authenticated"}', true);
SET LOCAL ROLE authenticated;

SELECT lives_ok(
  $sql$
  DO $do$
  DECLARE
    v_fam       uuid := current_setting('app_test.family_a_id')::uuid;
    v_wife_cash uuid := current_setting('app_test.wife_cash_id')::uuid;
    v_void_id   uuid;
  BEGIN
    PERFORM set_config(
      'app_test.wife_grocery_orig_id',
      public.post_transaction(
        v_fam, '55555555-5555-5555-5555-000000000304'::uuid, DATE '2026-12-04',
        'EXPENSE', 150000, v_wife_cash, current_setting('app_test.groceries_id')::uuid, 'কাঁচাবাজার'
      )::text,
      true
    );
    PERFORM public.post_transaction(
      v_fam, '55555555-5555-5555-5555-000000000305'::uuid, DATE '2026-12-05',
      'EXPENSE', 350000, v_wife_cash, current_setting('app_test.medical_id')::uuid, 'ওষুধ'
    );
    v_void_id := public.post_transaction(
      v_fam, '55555555-5555-5555-5555-000000000306'::uuid, DATE '2026-12-05',
      'EXPENSE', 999900, v_wife_cash, current_setting('app_test.clothing_id')::uuid, 'ভুল পোশাক এন্ট্রি'
    );
    PERFORM set_config('app_test.wife_voided_clothing_id', v_void_id::text, true);
    PERFORM public.void_or_replace_transaction(v_void_id);
  END;
  $do$;
  $sql$,
  'Wife posts December expenses and pure-voids erroneous clothing entry'
);

-- Step D: Head edits Wife grocery entry (preserving attributed_member_id), posts rent, removes Brother
RESET ROLE;
SELECT set_config('request.jwt.claim.sub', '55555555-5555-5555-5555-555555555001', true);
SELECT set_config('request.jwt.claims', '{"sub":"55555555-5555-5555-5555-555555555001","role":"authenticated"}', true);
SET LOCAL ROLE authenticated;

SELECT lives_ok(
  $sql$
  DO $do$
  DECLARE
    v_fam uuid := current_setting('app_test.family_a_id')::uuid;
  BEGIN
    PERFORM set_config(
      'app_test.wife_grocery_rep_id',
      public.void_or_replace_transaction(
        current_setting('app_test.wife_grocery_orig_id')::uuid,
        '55555555-5555-5555-5555-000000000307'::uuid,
        jsonb_build_object(
          'amount_paisa', 200000,
          'from_account_id', current_setting('app_test.wife_cash_id')::uuid,
          'to_account_id', current_setting('app_test.groceries_id')::uuid,
          'description', 'সংশোধিত কাঁচাবাজার'
        )
      )::text,
      true
    );
    PERFORM public.post_transaction(
      v_fam, '55555555-5555-5555-5555-000000000308'::uuid, DATE '2026-12-06',
      'EXPENSE', 500000, current_setting('app_test.head_bank_id')::uuid,
      current_setting('app_test.rent_id')::uuid, 'ডিসেম্বর ভাড়া'
    );
    PERFORM public.remove_family_member(current_setting('app_test.brother_id')::uuid);
  END;
  $do$;
  $sql$,
  'HEAD replaces Wife grocery entry (150k -> 200k), posts rent (500k), and removes Brother with ৳5,000 Cash'
);

-- ---------------------------------------------------------------------------
-- 5. Access control for removed member vs active MEMBER (Open Family View)
-- ---------------------------------------------------------------------------

RESET ROLE;
SELECT set_config('request.jwt.claim.sub', '55555555-5555-5555-5555-555555555003', true);
SELECT set_config('request.jwt.claims', '{"sub":"55555555-5555-5555-5555-555555555003","role":"authenticated"}', true);
SET LOCAL ROLE authenticated;

SELECT throws_like(
  $sql$
  SELECT public.get_dashboard_summary(current_setting('app_test.family_a_id')::uuid, '2026-12');
  $sql$,
  '%FORBIDDEN_NOT_MEMBER%',
  'Removed member immediately receives FORBIDDEN_NOT_MEMBER from get_dashboard_summary'
);

SELECT throws_like(
  $sql$
  SELECT public.get_monthly_report(current_setting('app_test.family_a_id')::uuid, '2026-12');
  $sql$,
  '%FORBIDDEN_NOT_MEMBER%',
  'Removed member immediately receives FORBIDDEN_NOT_MEMBER from get_monthly_report'
);

-- Active MEMBER (Wife) can read both summary and monthly report (Open Family View)
RESET ROLE;
SELECT set_config('request.jwt.claim.sub', '55555555-5555-5555-5555-555555555002', true);
SELECT set_config('request.jwt.claims', '{"sub":"55555555-5555-5555-5555-555555555002","role":"authenticated"}', true);
SET LOCAL ROLE authenticated;

SELECT lives_ok(
  $sql$
  DO $do$
  DECLARE
    v_fam uuid := current_setting('app_test.family_a_id')::uuid;
  BEGIN
    PERFORM set_config('app_test.dash_dec', public.get_dashboard_summary(v_fam, '2026-12')::text, true);
    PERFORM set_config('app_test.rep_dec', public.get_monthly_report(v_fam, '2026-12')::text, true);
    PERFORM set_config('app_test.dash_oct', public.get_dashboard_summary(v_fam, '2026-10')::text, true);
    PERFORM set_config('app_test.rep_oct', public.get_monthly_report(v_fam, '2026-10')::text, true);
    PERFORM set_config('app_test.rep_nov', public.get_monthly_report(v_fam, '2026-11')::text, true);
    PERFORM set_config('app_test.rep_jan27', public.get_monthly_report(v_fam, '2027-01')::text, true);
  END;
  $do$;
  $sql$,
  'Active MEMBER can invoke get_dashboard_summary and get_monthly_report across months'
);

-- ---------------------------------------------------------------------------
-- 6. get_dashboard_summary assertions (Assertions 1, 2, 4, VOIDED & recent)
-- ---------------------------------------------------------------------------

SELECT results_eq(
  $sql$
  SELECT
    d->>'year_month',
    (d->>'total_assets_paisa')::bigint,
    (d->>'total_liabilities_paisa')::bigint,
    (d->>'net_worth_paisa')::bigint,
    (d->>'prev_month_net_worth_paisa')::bigint,
    (d->>'month_income_paisa')::bigint,
    (d->>'month_expense_paisa')::bigint,
    (d->>'month_surplus_paisa')::bigint
  FROM (SELECT current_setting('app_test.dash_dec')::jsonb AS d) AS s
  $sql$,
  $$VALUES ('2026-12'::text, 20000000::bigint, 2100000::bigint, 17900000::bigint, 12950000::bigint, 6000000::bigint, 1050000::bigint, 4950000::bigint)$$,
  'get_dashboard_summary computes exact cumulative Balance Sheet, previous net worth, and December P&L excluding VOIDED entries'
);

SELECT results_eq(
  $sql$
  SELECT
    acc->>'name',
    acc->>'account_type',
    acc->>'subtype',
    acc->>'owner_display_name',
    (acc->>'owner_is_active')::boolean,
    (acc->>'is_archived')::boolean,
    (acc->>'balance_paisa')::bigint
  FROM jsonb_array_elements(current_setting('app_test.dash_dec')::jsonb->'accounts') WITH ORDINALITY AS t(acc, ord)
  ORDER BY ord
  $sql$,
  $$VALUES
    ('হাতের টাকা - তানভীর'::text, 'ASSET'::text, 'CASH'::text, 'তানভীর'::text, false, false, 500000::bigint),
    ('হাতের টাকা - রকিব'::text, 'ASSET'::text, 'CASH'::text, 'রকিব'::text, true, false, 0::bigint),
    ('হাতের টাকা - সুমাইয়া'::text, 'ASSET'::text, 'CASH'::text, 'সুমাইয়া'::text, true, false, 450000::bigint),
    ('প্রাইম ব্যাংক'::text, 'ASSET'::text, 'BANK'::text, 'রকিব'::text, true, false, 9550000::bigint),
    ('স্বর্ণ (Gold)'::text, 'ASSET'::text, 'FIXED_ASSET'::text, NULL::text, true, false, 9500000::bigint),
    ('হোম লোন'::text, 'LIABILITY'::text, 'LOAN'::text, NULL::text, true, false, 2100000::bigint)
  $$,
  'get_dashboard_summary accounts includes removed member non-zero cash with owner_is_active=false and excludes archived zero-balance temp_mfs'
);

SELECT results_eq(
  $sql$
  SELECT
    SUM(CASE WHEN acc->>'account_type' = 'ASSET' THEN (acc->>'balance_paisa')::bigint ELSE 0 END)::bigint,
    SUM(CASE WHEN acc->>'account_type' = 'LIABILITY' THEN (acc->>'balance_paisa')::bigint ELSE 0 END)::bigint
  FROM jsonb_array_elements(current_setting('app_test.dash_dec')::jsonb->'accounts') AS acc
  $sql$,
  $$VALUES (20000000::bigint, 2100000::bigint)$$,
  'get_dashboard_summary accounts balances reconcile exactly to total_assets_paisa and total_liabilities_paisa'
);

SELECT results_eq(
  $sql$
  SELECT
    cat->>'name',
    (cat->>'amount_paisa')::bigint
  FROM jsonb_array_elements(current_setting('app_test.dash_dec')::jsonb->'spending_by_category') WITH ORDINALITY AS t(cat, ord)
  ORDER BY ord
  $sql$,
  $$VALUES
    ('বাসা ভাড়া ও ইউটিলিটি (Rent & Utilities)'::text, 500000::bigint),
    ('চিকিৎসা ও ওষুধ (Medical & Health)'::text, 350000::bigint),
    ('বাজার ও খাবার (Groceries & Food)'::text, 200000::bigint)
  $$,
  'get_dashboard_summary spending_by_category sorts descending and excludes VOIDED entries'
);

SELECT is(
  jsonb_array_length(current_setting('app_test.dash_dec')::jsonb->'recent_entries'),
  10,
  'get_dashboard_summary recent_entries returns latest 10 POSTED entries'
);

SELECT is(
  (
    SELECT count(*)::int
    FROM jsonb_array_elements(current_setting('app_test.dash_dec')::jsonb->'recent_entries') AS re
    WHERE (re->>'id')::uuid IN (
      current_setting('app_test.wife_grocery_orig_id')::uuid,
      current_setting('app_test.wife_voided_clothing_id')::uuid
    )
  ),
  0,
  'VOIDED entries are completely excluded from get_dashboard_summary recent_entries'
);

SELECT results_eq(
  $sql$
  SELECT
    re->>'entry_date',
    re->>'tx_kind',
    re->>'transfer_subtype',
    (re->>'amount_paisa')::bigint,
    re->>'primary_account_name',
    re->>'secondary_account_name',
    (re->>'attributed_member_id')::uuid,
    re->>'attributed_member_name',
    (re->>'created_by_member_id')::uuid
  FROM jsonb_array_elements(current_setting('app_test.dash_dec')::jsonb->'recent_entries') AS re
  WHERE (re->>'id')::uuid IN (
    current_setting('app_test.wife_grocery_rep_id')::uuid,
    current_setting('app_test.wife_transfer_entry_id')::uuid,
    current_setting('app_test.loan_repay_entry_id')::uuid
  )
  ORDER BY re->>'entry_date' DESC
  $sql$,
  format(
    $$VALUES
      ('2026-12-04'::text, 'EXPENSE'::text, NULL::text, 200000::bigint, 'বাজার ও খাবার (Groceries & Food)'::text, 'হাতের টাকা - সুমাইয়া'::text, %L::uuid, 'সুমাইয়া'::text, %L::uuid),
      ('2026-12-02'::text, 'TRANSFER'::text, 'MEMBER_TRANSFER'::text, 1000000::bigint, 'প্রাইম ব্যাংক'::text, 'হাতের টাকা - সুমাইয়া'::text, %L::uuid, 'রকিব'::text, %L::uuid),
      ('2026-10-12'::text, 'LOAN_REPAYMENT'::text, NULL::text, 450000::bigint, 'হোম লোন'::text, 'প্রাইম ব্যাংক'::text, %L::uuid, 'রকিব'::text, %L::uuid)
    $$,
    current_setting('app_test.wife_id'),
    current_setting('app_test.head_id'),
    current_setting('app_test.head_id'),
    current_setting('app_test.head_id'),
    current_setting('app_test.head_id'),
    current_setting('app_test.head_id')
  ),
  'recent_entries returns total debit amount_paisa (450k for compound loan repayment), account names, and preserved attribution'
);

SELECT is(
  (
    SELECT
      (SELECT array_agg(k ORDER BY k COLLATE "C") FROM jsonb_object_keys(d) AS k) = ARRAY[
        'accounts', 'month_expense_paisa', 'month_income_paisa', 'month_surplus_paisa',
        'net_worth_paisa', 'prev_month_net_worth_paisa', 'recent_entries',
        'spending_by_category', 'total_assets_paisa', 'total_liabilities_paisa', 'year_month'
      ]
      AND (SELECT array_agg(k ORDER BY k COLLATE "C") FROM jsonb_object_keys(d->'accounts'->0) AS k) = ARRAY[
        'account_type', 'balance_paisa', 'id', 'is_archived', 'name',
        'owner_display_name', 'owner_is_active', 'owner_member_id', 'subtype'
      ]
      AND (SELECT array_agg(k ORDER BY k COLLATE "C") FROM jsonb_object_keys(d->'spending_by_category'->0) AS k) = ARRAY[
        'account_id', 'amount_paisa', 'name'
      ]
      AND (SELECT array_agg(k ORDER BY k COLLATE "C") FROM jsonb_object_keys(d->'recent_entries'->0) AS k) = ARRAY[
        'amount_paisa', 'attributed_member_id', 'attributed_member_name',
        'created_at', 'created_by_member_id', 'description', 'entry_date',
        'id', 'primary_account_name', 'secondary_account_name', 'transfer_subtype', 'tx_kind'
      ]
    FROM (SELECT current_setting('app_test.dash_dec')::jsonb AS d) AS s
  ),
  true,
  'get_dashboard_summary JSONB object and element key sets match contract exactly'
);

SELECT results_eq(
  $sql$
  SELECT
    (d->>'prev_month_net_worth_paisa')::bigint,
    (d->>'net_worth_paisa')::bigint,
    (d->>'month_income_paisa')::bigint,
    (d->>'month_expense_paisa')::bigint,
    (
      SELECT (acc->>'balance_paisa')::bigint || '|' || (acc->>'is_archived')::text
      FROM jsonb_array_elements(d->'accounts') AS acc
      WHERE (acc->>'id')::uuid = current_setting('app_test.temp_mfs_id')::uuid
    )
  FROM (SELECT current_setting('app_test.dash_oct')::jsonb AS d) AS s
  $sql$,
  $$VALUES (13200000::bigint, 13150000::bigint, 0::bigint, 50000::bigint, '100000|true'::text)$$,
  'Historical get_dashboard_summary(2026-10) excludes Nov/Dec entries and preserves archived temp_mfs 100k historical balance'
);

-- ---------------------------------------------------------------------------
-- 7. get_monthly_report assertions (Brief Requirements 1-5)
-- ---------------------------------------------------------------------------

SELECT results_eq(
  $sql$
  SELECT
    r->>'year_month',
    (r->>'is_locked')::boolean,
    (r->>'month_income_paisa')::bigint,
    (r->>'month_expense_paisa')::bigint,
    (r->>'month_surplus_paisa')::bigint,
    (r->>'prev_net_worth_paisa')::bigint,
    (r->>'end_total_assets_paisa')::bigint,
    (r->>'end_total_liabilities_paisa')::bigint,
    (r->>'end_total_equity_paisa')::bigint,
    (r->>'end_net_worth_paisa')::bigint,
    (r->>'is_balanced')::boolean
  FROM (SELECT current_setting('app_test.rep_dec')::jsonb AS r) AS s
  $sql$,
  $$VALUES (
    '2026-12'::text,
    false,
    6000000::bigint,
    1050000::bigint,
    4950000::bigint,
    12950000::bigint,
    20000000::bigint,
    2100000::bigint,
    17900000::bigint,
    17900000::bigint,
    true
  )$$,
  'get_monthly_report(2026-12) computes exact P&L, cumulative Balance Sheet, equity reconciliation, and is_balanced=true'
);

SELECT results_eq(
  $sql$
  SELECT
    cat->>'account_id',
    cat->>'name',
    (cat->>'amount_paisa')::bigint
  FROM jsonb_array_elements(current_setting('app_test.rep_dec')::jsonb->'income_by_category') WITH ORDINALITY AS t(cat, ord)
  ORDER BY ord
  $sql$,
  format(
    $$VALUES (%L::text, 'বেতন (Salary)'::text, 6000000::bigint)$$,
    current_setting('app_test.salary_id')
  ),
  'get_monthly_report income_by_category returns December Salary = 6,000,000 paisa'
);

SELECT results_eq(
  $sql$
  SELECT
    cat->>'name',
    (cat->>'amount_paisa')::bigint
  FROM jsonb_array_elements(current_setting('app_test.rep_dec')::jsonb->'spent_expense_categories') WITH ORDINALITY AS t(cat, ord)
  ORDER BY ord
  $sql$,
  $$VALUES
    ('বাসা ভাড়া ও ইউটিলিটি (Rent & Utilities)'::text, 500000::bigint),
    ('চিকিৎসা ও ওষুধ (Medical & Health)'::text, 350000::bigint),
    ('বাজার ও খাবার (Groceries & Food)'::text, 200000::bigint)
  $$,
  'spent_expense_categories is sorted descending by amount_paisa and excludes VOIDED entries (Requirement #1 & #2)'
);

SELECT results_eq(
  $sql$
  SELECT cat->>'name'
  FROM jsonb_array_elements(current_setting('app_test.rep_dec')::jsonb->'unspent_expense_categories') WITH ORDINALITY AS t(cat, ord)
  ORDER BY ord
  $sql$,
  $$VALUES
    ('শিক্ষা (Education)'::text),
    ('যাতায়াত ও জ্বালানি (Transport & Fuel)'::text),
    ('পোশাক ও শপিং (Clothing & Shopping)'::text),
    ('পরিবার ও আপ্যায়ন (Family & Guests)'::text),
    ('মেরামত ও রক্ষণাবেক্ষণ (Maintenance)'::text),
    ('ঋণের সুদ ও ব্যাংক চার্জ (Interest & Bank Charges)'::text),
    ('দান ও যাকাত (Charity & Zakat)'::text),
    ('অন্যান্য (Other)'::text)
  $$,
  'unspent_expense_categories returns all 8 active zero-spend categories in sort_order, including voided Clothing and excluding archived category (Requirement #2)'
);

SELECT results_eq(
  $sql$
  SELECT
    (ms->>'member_id')::uuid,
    ms->>'display_name',
    (ms->>'is_active')::boolean,
    (ms->>'income_paisa')::bigint,
    (ms->>'expense_paisa')::bigint,
    (ms->>'internal_transfer_sent_paisa')::bigint,
    (ms->>'internal_transfer_received_paisa')::bigint
  FROM jsonb_array_elements(current_setting('app_test.rep_dec')::jsonb->'member_summary') WITH ORDINALITY AS t(ms, ord)
  ORDER BY ord
  $sql$,
  format(
    $$VALUES
      (%L::uuid, 'রকিব'::text, true, 6000000::bigint, 500000::bigint, 1500000::bigint, 0::bigint),
      (%L::uuid, 'সুমাইয়া'::text, true, 0::bigint, 550000::bigint, 0::bigint, 1000000::bigint),
      (%L::uuid, 'তানভীর'::text, false, 0::bigint, 0::bigint, 0::bigint, 500000::bigint)
    $$,
    current_setting('app_test.head_id'),
    current_setting('app_test.wife_id'),
    current_setting('app_test.brother_id')
  ),
  'member_summary attributes HEAD-edited entry to Wife and isolates MEMBER_TRANSFER in transfer columns (Requirement #3)'
);

SELECT results_eq(
  $sql$
  SELECT
    (bsa->>'id')::uuid,
    bsa->>'name',
    bsa->>'account_type',
    bsa->>'subtype',
    (bsa->>'owner_member_id')::uuid,
    bsa->>'owner_display_name',
    (bsa->>'owner_is_active')::boolean,
    (bsa->>'balance_paisa')::bigint
  FROM jsonb_array_elements(current_setting('app_test.rep_dec')::jsonb->'balance_sheet_accounts') WITH ORDINALITY AS t(bsa, ord)
  WHERE (bsa->>'owner_member_id')::uuid = current_setting('app_test.brother_id')::uuid
  $sql$,
  format(
    $$VALUES (%L::uuid, 'হাতের টাকা - তানভীর'::text, 'ASSET'::text, 'CASH'::text, %L::uuid, 'তানভীর'::text, false, 500000::bigint)$$,
    current_setting('app_test.brother_cash_id'),
    current_setting('app_test.brother_id')
  ),
  'Removed member with ৳5,000 Cash remains in balance_sheet_accounts with owner_is_active=false and balance_paisa=500000 (Review Focus #4)'
);

SELECT results_eq(
  $sql$
  SELECT
    (r->>'is_balanced')::boolean,
    (
      SELECT count(*)::int
      FROM jsonb_array_elements(r->'member_summary') AS ms
      WHERE (ms->>'is_active')::boolean = false
    ),
    (
      SELECT (bsa->>'owner_is_active')::text || '|' || (bsa->>'balance_paisa')::text
      FROM jsonb_array_elements(r->'balance_sheet_accounts') AS bsa
      WHERE (bsa->>'id')::uuid = current_setting('app_test.brother_cash_id')::uuid
    )
  FROM (SELECT current_setting('app_test.rep_jan27')::jsonb AS r) AS s
  $sql$,
  $$VALUES (true, 0, 'false|500000'::text)$$,
  'In future month (2027-01) with zero activity, removed member leaves member_summary while 500k Cash stays in balance_sheet_accounts with is_balanced=true'
);

SELECT results_eq(
  $sql$
  SELECT
    pt->>'year_month',
    (pt->>'income_paisa')::bigint,
    (pt->>'expense_paisa')::bigint,
    (pt->>'net_worth_paisa')::bigint
  FROM jsonb_array_elements(current_setting('app_test.rep_dec')::jsonb->'six_month_trend') WITH ORDINALITY AS t(pt, ord)
  ORDER BY ord
  $sql$,
  $$VALUES
    ('2026-07'::text, 1000000::bigint, 300000::bigint, 11700000::bigint),
    ('2026-08'::text, 0::bigint, 0::bigint, 11700000::bigint),
    ('2026-09'::text, 0::bigint, 0::bigint, 13200000::bigint),
    ('2026-10'::text, 0::bigint, 50000::bigint, 13150000::bigint),
    ('2026-11'::text, 0::bigint, 200000::bigint, 12950000::bigint),
    ('2026-12'::text, 6000000::bigint, 1050000::bigint, 17900000::bigint)
  $$,
  'six_month_trend returns 6 consecutive chronological months ending in 2026-12 with exact monthly P&L and cumulative net worth (Requirement #5)'
);

SELECT results_eq(
  $sql$
  SELECT
    (r->>'is_locked')::boolean,
    (r->>'month_income_paisa')::bigint,
    (r->>'month_expense_paisa')::bigint,
    (r->>'end_net_worth_paisa')::bigint,
    (r->>'is_balanced')::boolean
  FROM (SELECT current_setting('app_test.rep_nov')::jsonb AS r) AS s
  $sql$,
  $$VALUES (true, 0::bigint, 200000::bigint, 12950000::bigint, true)$$,
  'get_monthly_report(2026-11) reflects monthly_locks with is_locked=true and exact November totals (Requirement #5)'
);

SELECT results_eq(
  $sql$
  SELECT
    (r->>'is_locked')::boolean,
    (r->>'is_balanced')::boolean,
    (r->>'end_net_worth_paisa')::bigint,
    (
      SELECT (bsa->>'balance_paisa')::bigint
      FROM jsonb_array_elements(r->'balance_sheet_accounts') AS bsa
      WHERE (bsa->>'id')::uuid = current_setting('app_test.temp_mfs_id')::uuid
    )
  FROM (SELECT current_setting('app_test.rep_oct')::jsonb AS r) AS s
  $sql$,
  $$VALUES (false, true, 13150000::bigint, 100000::bigint)$$,
  'Historical get_monthly_report(2026-10) includes archived temp_mfs 100k balance so Balance Sheet reconciles'
);

SELECT is(
  (
    SELECT
      (SELECT array_agg(k ORDER BY k COLLATE "C") FROM jsonb_object_keys(r) AS k) = ARRAY[
        'balance_sheet_accounts', 'end_net_worth_paisa', 'end_total_assets_paisa',
        'end_total_equity_paisa', 'end_total_liabilities_paisa', 'income_by_category',
        'is_balanced', 'is_locked', 'member_summary', 'month_expense_paisa',
        'month_income_paisa', 'month_surplus_paisa', 'prev_net_worth_paisa',
        'six_month_trend', 'spent_expense_categories', 'unspent_expense_categories', 'year_month'
      ]
      AND (SELECT array_agg(k ORDER BY k COLLATE "C") FROM jsonb_object_keys(r->'income_by_category'->0) AS k) = ARRAY[
        'account_id', 'amount_paisa', 'name'
      ]
      AND (SELECT array_agg(k ORDER BY k COLLATE "C") FROM jsonb_object_keys(r->'spent_expense_categories'->0) AS k) = ARRAY[
        'account_id', 'amount_paisa', 'name'
      ]
      AND (SELECT array_agg(k ORDER BY k COLLATE "C") FROM jsonb_object_keys(r->'unspent_expense_categories'->0) AS k) = ARRAY[
        'account_id', 'name'
      ]
      AND (SELECT array_agg(k ORDER BY k COLLATE "C") FROM jsonb_object_keys(r->'member_summary'->0) AS k) = ARRAY[
        'display_name', 'expense_paisa', 'income_paisa',
        'internal_transfer_received_paisa', 'internal_transfer_sent_paisa', 'is_active', 'member_id'
      ]
      AND (SELECT array_agg(k ORDER BY k COLLATE "C") FROM jsonb_object_keys(r->'balance_sheet_accounts'->0) AS k) = ARRAY[
        'account_type', 'balance_paisa', 'id', 'name',
        'owner_display_name', 'owner_is_active', 'owner_member_id', 'subtype'
      ]
      AND (SELECT array_agg(k ORDER BY k COLLATE "C") FROM jsonb_object_keys(r->'six_month_trend'->0) AS k) = ARRAY[
        'expense_paisa', 'income_paisa', 'net_worth_paisa', 'year_month'
      ]
    FROM (SELECT current_setting('app_test.rep_dec')::jsonb AS r) AS s
  ),
  true,
  'get_monthly_report JSONB object and element key sets match contract exactly'
);

SELECT is(
  (
    SELECT
      (
        SELECT COALESCE(SUM((ms->>'income_paisa')::bigint), 0)::bigint
        FROM jsonb_array_elements(r->'member_summary') AS ms
      ) = (r->>'month_income_paisa')::bigint
      AND (
        SELECT COALESCE(SUM((ms->>'expense_paisa')::bigint), 0)::bigint
        FROM jsonb_array_elements(r->'member_summary') AS ms
      ) = (r->>'month_expense_paisa')::bigint
      AND (
        SELECT COALESCE(SUM((cat->>'amount_paisa')::bigint), 0)::bigint
        FROM jsonb_array_elements(r->'spent_expense_categories') AS cat
      ) = (r->>'month_expense_paisa')::bigint
    FROM (SELECT current_setting('app_test.rep_dec')::jsonb AS r) AS s
  ),
  true,
  'Member summary income/expense totals and spent categories reconcile identically to month_income_paisa and month_expense_paisa'
);

RESET ROLE;

SELECT * FROM finish();
ROLLBACK;
