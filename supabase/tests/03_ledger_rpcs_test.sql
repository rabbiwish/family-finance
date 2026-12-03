BEGIN;

CREATE EXTENSION IF NOT EXISTS pgtap WITH SCHEMA extensions;
SET LOCAL search_path TO public, extensions;

SELECT plan(87);

-- ---------------------------------------------------------------------------
-- 1. RPC metadata and privilege hardening
-- ---------------------------------------------------------------------------

SELECT is(
  (
    SELECT count(*)::int
    FROM pg_proc AS p
    JOIN pg_namespace AS n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public'
      AND p.proname IN (
        'create_account',
        'update_account',
        'post_transaction',
        'void_or_replace_transaction',
        'revalue_asset',
        'toggle_month_lock'
      )
      AND p.prosecdef = true
      AND EXISTS (
        SELECT 1
        FROM unnest(p.proconfig) AS cfg
        WHERE cfg ~ '^search_path=public,\s*extensions$'
      )
  ),
  6,
  'All 6 ledger RPCs exist as SECURITY DEFINER with search_path = public, extensions'
);

SELECT is(
  (
    SELECT bool_and(has_function_privilege('authenticated', p.oid, 'EXECUTE'))
    FROM pg_proc AS p
    JOIN pg_namespace AS n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public'
      AND p.proname IN (
        'create_account',
        'update_account',
        'post_transaction',
        'void_or_replace_transaction',
        'revalue_asset',
        'toggle_month_lock'
      )
  ),
  true,
  'authenticated role has EXECUTE privilege on all 6 ledger RPCs'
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
      AND p.proname IN (
        'create_account',
        'update_account',
        'post_transaction',
        'void_or_replace_transaction',
        'revalue_asset',
        'toggle_month_lock'
      )
  ),
  true,
  'PUBLIC and anon do not have EXECUTE privilege on any ledger RPC'
);

SELECT is(
  (
    SELECT bool_and(
      NOT has_function_privilege('public', p.oid, 'EXECUTE')
      AND NOT has_function_privilege('anon', p.oid, 'EXECUTE')
      AND NOT has_function_privilege('authenticated', p.oid, 'EXECUTE')
    )
    FROM pg_proc AS p
    JOIN pg_namespace AS n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public'
      AND p.proname IN ('_assert_entry_date_unlocked', '_post_transaction_internal')
  ),
  true,
  'Internal helper functions are revoked from PUBLIC, anon, and authenticated'
);

-- ---------------------------------------------------------------------------
-- Test fixture setup: Users, Family A (Head + Wife Member), Family B (Head)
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
    '44444444-4444-4444-4444-444444444001',
    '00000000-0000-0000-0000-000000000000',
    'authenticated',
    'authenticated',
    'head-a-ledger@example.com',
    '',
    now(),
    '{"provider":"email","providers":["email"]}'::jsonb,
    '{}'::jsonb,
    now(),
    now()
  ),
  (
    '44444444-4444-4444-4444-444444444002',
    '00000000-0000-0000-0000-000000000000',
    'authenticated',
    'authenticated',
    'wife-a-ledger@example.com',
    '',
    now(),
    '{"provider":"email","providers":["email"]}'::jsonb,
    '{}'::jsonb,
    now(),
    now()
  ),
  (
    '44444444-4444-4444-4444-444444444003',
    '00000000-0000-0000-0000-000000000000',
    'authenticated',
    'authenticated',
    'head-b-ledger@example.com',
    '',
    now(),
    '{"provider":"email","providers":["email"]}'::jsonb,
    '{}'::jsonb,
    now(),
    now()
  ),
  (
    '44444444-4444-4444-4444-444444444004',
    '00000000-0000-0000-0000-000000000000',
    'authenticated',
    'authenticated',
    'outsider-ledger@example.com',
    '',
    now(),
    '{"provider":"email","providers":["email"]}'::jsonb,
    '{}'::jsonb,
    now(),
    now()
  );

-- Head A creates Family A and an invite
SELECT set_config('request.jwt.claim.sub', '44444444-4444-4444-4444-444444444001', true);
SELECT set_config('request.jwt.claims', '{"sub":"44444444-4444-4444-4444-444444444001","role":"authenticated"}', true);
SET LOCAL ROLE authenticated;

SELECT set_config('app_test.family_a_id', public.create_family('রহমান পরিবার', 'রকিব')::text, true);
SELECT set_config(
  'app_test.invite_a_token',
  (public.create_family_invite(current_setting('app_test.family_a_id')::uuid)->>'token'),
  true
);

-- Wife A joins Family A as MEMBER
RESET ROLE;
SELECT set_config('request.jwt.claim.sub', '44444444-4444-4444-4444-444444444002', true);
SELECT set_config('request.jwt.claims', '{"sub":"44444444-4444-4444-4444-444444444002","role":"authenticated"}', true);
SET LOCAL ROLE authenticated;

SELECT public.join_family_by_invite(current_setting('app_test.invite_a_token'), 'সুমাইয়া');

-- Head B creates Family B
RESET ROLE;
SELECT set_config('request.jwt.claim.sub', '44444444-4444-4444-4444-444444444003', true);
SELECT set_config('request.jwt.claims', '{"sub":"44444444-4444-4444-4444-444444444003","role":"authenticated"}', true);
SET LOCAL ROLE authenticated;

SELECT set_config('app_test.family_b_id', public.create_family('করিম পরিবার', 'করিম')::text, true);

-- Capture member and default account IDs as superuser
RESET ROLE;
SELECT set_config(
  'app_test.head_a_id',
  (
    SELECT id::text FROM public.family_members
    WHERE family_id = current_setting('app_test.family_a_id')::uuid
      AND user_id = '44444444-4444-4444-4444-444444444001'
  ),
  true
);
SELECT set_config(
  'app_test.wife_a_id',
  (
    SELECT id::text FROM public.family_members
    WHERE family_id = current_setting('app_test.family_a_id')::uuid
      AND user_id = '44444444-4444-4444-4444-444444444002'
  ),
  true
);
SELECT set_config(
  'app_test.head_b_id',
  (
    SELECT id::text FROM public.family_members
    WHERE family_id = current_setting('app_test.family_b_id')::uuid
      AND user_id = '44444444-4444-4444-4444-444444444003'
  ),
  true
);
SELECT set_config(
  'app_test.head_a_cash_id',
  (
    SELECT id::text FROM public.accounts
    WHERE family_id = current_setting('app_test.family_a_id')::uuid
      AND owner_member_id = current_setting('app_test.head_a_id')::uuid
      AND subtype = 'CASH'
  ),
  true
);
SELECT set_config(
  'app_test.wife_a_cash_id',
  (
    SELECT id::text FROM public.accounts
    WHERE family_id = current_setting('app_test.family_a_id')::uuid
      AND owner_member_id = current_setting('app_test.wife_a_id')::uuid
      AND subtype = 'CASH'
  ),
  true
);
SELECT set_config(
  'app_test.salary_a_id',
  (
    SELECT id::text FROM public.accounts
    WHERE family_id = current_setting('app_test.family_a_id')::uuid
      AND account_type = 'INCOME'
      AND name = 'বেতন (Salary)'
  ),
  true
);
SELECT set_config(
  'app_test.groceries_a_id',
  (
    SELECT id::text FROM public.accounts
    WHERE family_id = current_setting('app_test.family_a_id')::uuid
      AND account_type = 'EXPENSE'
      AND name = 'বাজার ও খাবার (Groceries & Food)'
  ),
  true
);
SELECT set_config(
  'app_test.interest_exp_a_id',
  (
    SELECT id::text FROM public.accounts
    WHERE family_id = current_setting('app_test.family_a_id')::uuid
      AND account_type = 'EXPENSE'
      AND name = 'ঋণের সুদ ও ব্যাংক চার্জ (Interest & Bank Charges)'
  ),
  true
);
SELECT set_config(
  'app_test.opening_eq_a_id',
  (
    SELECT id::text FROM public.accounts
    WHERE family_id = current_setting('app_test.family_a_id')::uuid
      AND name = 'Opening Balance Equity'
  ),
  true
);
SELECT set_config(
  'app_test.reval_res_a_id',
  (
    SELECT id::text FROM public.accounts
    WHERE family_id = current_setting('app_test.family_a_id')::uuid
      AND name = 'Asset Revaluation Reserve'
  ),
  true
);
SELECT set_config(
  'app_test.family_b_cash_id',
  (
    SELECT id::text FROM public.accounts
    WHERE family_id = current_setting('app_test.family_b_id')::uuid
      AND subtype = 'CASH'
  ),
  true
);
SELECT set_config(
  'app_test.family_b_expense_id',
  (
    SELECT id::text FROM public.accounts
    WHERE family_id = current_setting('app_test.family_b_id')::uuid
      AND account_type = 'EXPENSE'
    ORDER BY sort_order
    LIMIT 1
  ),
  true
);

-- Family B creates a FIXED_ASSET account for cross-family revaluation tests
SELECT set_config('request.jwt.claim.sub', '44444444-4444-4444-4444-444444444003', true);
SELECT set_config('request.jwt.claims', '{"sub":"44444444-4444-4444-4444-444444444003","role":"authenticated"}', true);
SET LOCAL ROLE authenticated;

SELECT set_config(
  'app_test.family_b_gold_id',
  public.create_account(
    current_setting('app_test.family_b_id')::uuid,
    'Family B Gold',
    'ASSET',
    'FIXED_ASSET',
    NULL,
    100000,
    DATE '2026-10-01'
  )::text,
  true
);

-- ---------------------------------------------------------------------------
-- 2. create_account & update_account guards, opening balances & archiving
-- ---------------------------------------------------------------------------

-- Switch to Wife A (MEMBER)
RESET ROLE;
SELECT set_config('request.jwt.claim.sub', '44444444-4444-4444-4444-444444444002', true);
SELECT set_config('request.jwt.claims', '{"sub":"44444444-4444-4444-4444-444444444002","role":"authenticated"}', true);
SET LOCAL ROLE authenticated;

SELECT throws_like(
  $sql$
  SELECT public.create_account(
    current_setting('app_test.family_a_id')::uuid,
    'Member Bank',
    'ASSET',
    'BANK'
  );
  $sql$,
  '%FORBIDDEN_HEAD_ONLY%',
  'create_account rejects MEMBER with FORBIDDEN_HEAD_ONLY'
);

-- Switch to Head A (HEAD)
RESET ROLE;
SELECT set_config('request.jwt.claim.sub', '44444444-4444-4444-4444-444444444001', true);
SELECT set_config('request.jwt.claims', '{"sub":"44444444-4444-4444-4444-444444444001","role":"authenticated"}', true);
SET LOCAL ROLE authenticated;

SELECT throws_like(
  $sql$
  SELECT public.create_account(
    current_setting('app_test.family_a_id')::uuid,
    'Fake Equity',
    'EQUITY',
    'SYSTEM_EQUITY'
  );
  $sql$,
  '%INVALID_ACCOUNT_TYPE%',
  'create_account rejects EQUITY / SYSTEM_EQUITY creation by client'
);

SELECT throws_like(
  $sql$
  SELECT public.create_account(
    current_setting('app_test.family_a_id')::uuid,
    '   ',
    'ASSET',
    'BANK'
  );
  $sql$,
  '%INVALID_INPUT%',
  'create_account rejects blank account name'
);

SELECT throws_like(
  $sql$
  SELECT public.create_account(
    current_setting('app_test.family_a_id')::uuid,
    'Negative Bank',
    'ASSET',
    'BANK',
    NULL,
    -100
  );
  $sql$,
  '%INVALID_AMOUNT%',
  'create_account rejects negative opening balance'
);

SELECT throws_like(
  $sql$
  SELECT public.create_account(
    current_setting('app_test.family_a_id')::uuid,
    'Cross Family Owner Bank',
    'ASSET',
    'BANK',
    current_setting('app_test.head_b_id')::uuid
  );
  $sql$,
  '%INVALID_OWNER_MEMBER%',
  'create_account rejects owner_member_id from another family'
);

SELECT throws_like(
  $sql$
  SELECT public.create_account(
    current_setting('app_test.family_a_id')::uuid,
    'Invalid Opening Expense',
    'EXPENSE',
    'CATEGORY',
    NULL,
    1000
  );
  $sql$,
  '%OPENING_BALANCE_NOT_ALLOWED%',
  'create_account rejects positive opening balance on EXPENSE category'
);

-- Create Family A accounts for ledger testing
SELECT lives_ok(
  $sql$
  DO $do$
  DECLARE
    v_fam uuid := current_setting('app_test.family_a_id')::uuid;
    v_head uuid := current_setting('app_test.head_a_id')::uuid;
  BEGIN
    PERFORM set_config(
      'app_test.head_a_bank_id',
      public.create_account(
        v_fam, 'প্রাইম ব্যাংক', 'ASSET', 'BANK', v_head, 5000000, DATE '2026-10-01',
        '44444444-4444-4444-4444-000000000101'::uuid
      )::text,
      true
    );
    PERFORM set_config(
      'app_test.joint_cash_id',
      public.create_account(
        v_fam, 'যৌথ ক্যাশ', 'ASSET', 'CASH', NULL, 200000, DATE '2026-10-01',
        '44444444-4444-4444-4444-000000000102'::uuid
      )::text,
      true
    );
    PERFORM set_config(
      'app_test.dps_a_id',
      public.create_account(v_fam, 'সোনালী DPS', 'ASSET', 'SAVINGS', NULL, 0)::text,
      true
    );
    PERFORM set_config(
      'app_test.gold_a_id',
      public.create_account(v_fam, 'স্বর্ণ (Gold)', 'ASSET', 'FIXED_ASSET', NULL, 0)::text,
      true
    );
    PERFORM set_config(
      'app_test.loan_a_id',
      public.create_account(
        v_fam, 'হোম লোন', 'LIABILITY', 'LOAN', NULL, 2000000, DATE '2026-10-01',
        '44444444-4444-4444-4444-000000000103'::uuid
      )::text,
      true
    );
    PERFORM set_config(
      'app_test.cc_a_id',
      public.create_account(v_fam, 'সিটি ক্রেডিট কার্ড', 'LIABILITY', 'CREDIT_CARD', v_head, 0)::text,
      true
    );
    PERFORM set_config(
      'app_test.temp_mfs_id',
      public.create_account(v_fam, 'অস্থায়ী নগদ', 'ASSET', 'MFS', v_head, 0)::text,
      true
    );
  END;
  $do$;
  $sql$,
  'HEAD creates ASSET and LIABILITY accounts with and without opening balances'
);

SELECT results_eq(
  $sql$
  SELECT jl.account_id, jl.debit_paisa, jl.credit_paisa
  FROM public.journal_lines AS jl
  JOIN public.journal_entries AS je ON je.id = jl.journal_entry_id
  WHERE je.family_id = current_setting('app_test.family_a_id')::uuid
    AND je.client_tx_id = '44444444-4444-4444-4444-000000000101'::uuid
  ORDER BY jl.debit_paisa DESC
  $sql$,
  format(
    $$VALUES (%L::uuid, 5000000::bigint, 0::bigint), (%L::uuid, 0::bigint, 5000000::bigint)$$,
    current_setting('app_test.head_a_bank_id'),
    current_setting('app_test.opening_eq_a_id')
  ),
  'create_account posts balanced OPENING_BALANCE lines for ASSET (Dr Bank, Cr Opening Balance Equity)'
);

SELECT results_eq(
  $sql$
  SELECT jl.account_id, jl.debit_paisa, jl.credit_paisa
  FROM public.journal_lines AS jl
  JOIN public.journal_entries AS je ON je.id = jl.journal_entry_id
  WHERE je.family_id = current_setting('app_test.family_a_id')::uuid
    AND je.client_tx_id = '44444444-4444-4444-4444-000000000103'::uuid
  ORDER BY jl.debit_paisa DESC
  $sql$,
  format(
    $$VALUES (%L::uuid, 2000000::bigint, 0::bigint), (%L::uuid, 0::bigint, 2000000::bigint)$$,
    current_setting('app_test.opening_eq_a_id'),
    current_setting('app_test.loan_a_id')
  ),
  'create_account posts balanced OPENING_BALANCE lines for LIABILITY (Dr Opening Balance Equity, Cr Loan)'
);

-- update_account tests
RESET ROLE;
SELECT set_config('request.jwt.claim.sub', '44444444-4444-4444-4444-444444444002', true);
SELECT set_config('request.jwt.claims', '{"sub":"44444444-4444-4444-4444-444444444002","role":"authenticated"}', true);
SET LOCAL ROLE authenticated;

SELECT throws_like(
  $sql$
  SELECT public.update_account(current_setting('app_test.temp_mfs_id')::uuid, 'Renamed', false);
  $sql$,
  '%FORBIDDEN_HEAD_ONLY%',
  'update_account rejects MEMBER with FORBIDDEN_HEAD_ONLY'
);

RESET ROLE;
SELECT set_config('request.jwt.claim.sub', '44444444-4444-4444-4444-444444444001', true);
SELECT set_config('request.jwt.claims', '{"sub":"44444444-4444-4444-4444-444444444001","role":"authenticated"}', true);
SET LOCAL ROLE authenticated;

SELECT throws_like(
  $sql$
  SELECT public.update_account('99999999-9999-9999-9999-999999999999', 'Missing', false);
  $sql$,
  '%ACCOUNT_NOT_FOUND%',
  'update_account fails with ACCOUNT_NOT_FOUND for unknown account'
);

SELECT throws_like(
  $sql$
  SELECT public.update_account(current_setting('app_test.opening_eq_a_id')::uuid, 'Opening Balance Equity', true);
  $sql$,
  '%CANNOT_ARCHIVE_SYSTEM_ACCOUNT%',
  'update_account blocks archiving system equity account (Requirement #8)'
);

SELECT throws_like(
  $sql$
  SELECT public.update_account(current_setting('app_test.opening_eq_a_id')::uuid, 'Renamed Equity', false);
  $sql$,
  '%CANNOT_RENAME_SYSTEM_ACCOUNT%',
  'update_account blocks renaming system equity account'
);

SELECT throws_like(
  $sql$
  SELECT public.update_account(current_setting('app_test.head_a_bank_id')::uuid, 'প্রাইম ব্যাংক', true);
  $sql$,
  '%CANNOT_ARCHIVE_NONZERO_ACCOUNT%',
  'update_account blocks archiving non-zero asset account (Requirement #8)'
);

SELECT throws_like(
  $sql$
  SELECT public.update_account(current_setting('app_test.loan_a_id')::uuid, 'হোম লোন', true);
  $sql$,
  '%CANNOT_ARCHIVE_NONZERO_ACCOUNT%',
  'update_account blocks archiving non-zero liability account'
);

SELECT lives_ok(
  $sql$
  SELECT public.update_account(current_setting('app_test.temp_mfs_id')::uuid, 'বন্ধ নগদ', true);
  $sql$,
  'update_account renames and archives zero-balance account cleanly'
);

SELECT throws_like(
  $sql$
  SELECT public.post_transaction(
    current_setting('app_test.family_a_id')::uuid,
    '44444444-4444-4444-4444-000000000199'::uuid,
    DATE '2026-12-03',
    'EXPENSE',
    1000,
    current_setting('app_test.temp_mfs_id')::uuid,
    current_setting('app_test.groceries_a_id')::uuid,
    'Archived account check'
  );
  $sql$,
  '%ACCOUNT_ARCHIVED%',
  'post_transaction rejects archived account with ACCOUNT_ARCHIVED'
);

-- ---------------------------------------------------------------------------
-- 3. Requirement #1 (MEMBER_TRANSFER zero double-counting) & core tx kinds
-- ---------------------------------------------------------------------------

-- Head records ৳60,000 Salary income into Head Bank
SELECT lives_ok(
  $sql$
  SELECT set_config(
    'app_test.salary_entry_id',
    public.post_transaction(
      current_setting('app_test.family_a_id')::uuid,
      '44444444-4444-4444-4444-000000000201'::uuid,
      DATE '2026-12-01',
      'INCOME',
      6000000,
      current_setting('app_test.salary_a_id')::uuid,
      current_setting('app_test.head_a_bank_id')::uuid,
      'ডিসেম্বর বেতন'
    )::text,
    true
  );
  $sql$,
  'HEAD posts ৳60,000 INCOME into Head Bank'
);

-- Snapshot Total Assets before MEMBER_TRANSFER:
-- Head Bank (5,000,000 + 6,000,000 = 11,000,000) + Joint Cash (200,000) = 11,200,000
SELECT set_config(
  'app_test.assets_before_transfer',
  (
    SELECT COALESCE(SUM(jl.debit_paisa - jl.credit_paisa), 0)::text
    FROM public.journal_lines AS jl
    JOIN public.journal_entries AS je ON je.id = jl.journal_entry_id
    JOIN public.accounts AS a ON a.id = jl.account_id
    WHERE je.family_id = current_setting('app_test.family_a_id')::uuid
      AND je.status = 'POSTED'
      AND a.account_type = 'ASSET'
  ),
  true
);

-- Requirement #1: Head transfers ৳10,000 (1,000,000 paisa) from Head Bank -> Wife Cash
SELECT lives_ok(
  $sql$
  SELECT set_config(
    'app_test.member_transfer_entry_id',
    public.post_transaction(
      current_setting('app_test.family_a_id')::uuid,
      '44444444-4444-4444-4444-000000000202'::uuid,
      DATE '2026-12-02',
      'TRANSFER',
      1000000,
      current_setting('app_test.head_a_bank_id')::uuid,
      current_setting('app_test.wife_a_cash_id')::uuid,
      'সংসার খরচ বাবদ'
    )::text,
    true
  );
  $sql$,
  'HEAD posts ৳10,000 TRANSFER from Head Bank to Wife Cash (Requirement #1)'
);

SELECT results_eq(
  $sql$
  SELECT
    (
      SELECT je.transfer_subtype::text
      FROM public.journal_entries AS je
      WHERE je.id = current_setting('app_test.member_transfer_entry_id')::uuid
    ),
    (
      SELECT COALESCE(SUM(CASE WHEN a.account_type = 'INCOME' THEN jl.credit_paisa - jl.debit_paisa ELSE 0 END), 0)::bigint
      FROM public.journal_lines AS jl
      JOIN public.journal_entries AS je ON je.id = jl.journal_entry_id
      JOIN public.accounts AS a ON a.id = jl.account_id
      WHERE je.family_id = current_setting('app_test.family_a_id')::uuid AND je.status = 'POSTED'
    ),
    (
      SELECT COALESCE(SUM(CASE WHEN a.account_type = 'EXPENSE' THEN jl.debit_paisa - jl.credit_paisa ELSE 0 END), 0)::bigint
      FROM public.journal_lines AS jl
      JOIN public.journal_entries AS je ON je.id = jl.journal_entry_id
      JOIN public.accounts AS a ON a.id = jl.account_id
      WHERE je.family_id = current_setting('app_test.family_a_id')::uuid AND je.status = 'POSTED'
    ),
    (
      SELECT COALESCE(SUM(jl.debit_paisa - jl.credit_paisa), 0)::bigint
      FROM public.journal_lines AS jl
      JOIN public.journal_entries AS je ON je.id = jl.journal_entry_id
      JOIN public.accounts AS a ON a.id = jl.account_id
      WHERE je.family_id = current_setting('app_test.family_a_id')::uuid
        AND je.status = 'POSTED'
        AND a.account_type = 'ASSET'
    )
  $sql$,
  format(
    $$VALUES ('MEMBER_TRANSFER'::text, 6000000::bigint, 0::bigint, %s::bigint)$$,
    current_setting('app_test.assets_before_transfer')
  ),
  'MEMBER_TRANSFER preserves Income, keeps Expense = 0, and leaves Total Assets unchanged (Requirement #1)'
);

-- Wife A posts ৳1,500 (150,000 paisa) grocery expense from Wife Cash
RESET ROLE;
SELECT set_config('request.jwt.claim.sub', '44444444-4444-4444-4444-444444444002', true);
SELECT set_config('request.jwt.claims', '{"sub":"44444444-4444-4444-4444-444444444002","role":"authenticated"}', true);
SET LOCAL ROLE authenticated;

SELECT lives_ok(
  $sql$
  SELECT set_config(
    'app_test.wife_grocery_entry_id',
    public.post_transaction(
      current_setting('app_test.family_a_id')::uuid,
      '44444444-4444-4444-4444-000000000203'::uuid,
      DATE '2026-12-02',
      'EXPENSE',
      150000,
      current_setting('app_test.wife_a_cash_id')::uuid,
      current_setting('app_test.groceries_a_id')::uuid,
      'কাঁচাবাজার'
    )::text,
    true
  );
  $sql$,
  'Wife (MEMBER) posts ৳1,500 grocery expense from Wife Cash'
);

SELECT is(
  (
    SELECT COALESCE(SUM(jl.debit_paisa - jl.credit_paisa), 0)::bigint
    FROM public.journal_lines AS jl
    JOIN public.journal_entries AS je ON je.id = jl.journal_entry_id
    JOIN public.accounts AS a ON a.id = jl.account_id
    WHERE je.family_id = current_setting('app_test.family_a_id')::uuid
      AND je.status = 'POSTED'
      AND a.account_type = 'EXPENSE'
  ),
  150000::bigint,
  'Wife grocery expense yields exact Family Expense = ৳1,500 (150000 paisa, zero double-counting, Requirement #1)'
);

-- MEMBER can transfer from Joint Cash -> Head Bank (MEMBER_TRANSFER)
SELECT lives_ok(
  $sql$
  SELECT set_config(
    'app_test.joint_member_transfer_id',
    public.post_transaction(
      current_setting('app_test.family_a_id')::uuid,
      '44444444-4444-4444-4444-000000000204'::uuid,
      DATE '2026-12-02',
      'TRANSFER',
      50000,
      current_setting('app_test.joint_cash_id')::uuid,
      current_setting('app_test.head_a_bank_id')::uuid,
      'যৌথ ক্যাশ থেকে ব্যাংকে'
    )::text,
    true
  );
  $sql$,
  'MEMBER transfers from Joint Cash to Head Bank cleanly'
);

SELECT is(
  (
    SELECT je.transfer_subtype::text
    FROM public.journal_entries AS je
    WHERE je.id = current_setting('app_test.joint_member_transfer_id')::uuid
  ),
  'MEMBER_TRANSFER',
  'MEMBER transfer from Joint Cash to Head Bank auto-derives MEMBER_TRANSFER'
);

-- Switch back to Head A for remaining transfer subtype & validation tests
RESET ROLE;
SELECT set_config('request.jwt.claim.sub', '44444444-4444-4444-4444-444444444001', true);
SELECT set_config('request.jwt.claims', '{"sub":"44444444-4444-4444-4444-444444444001","role":"authenticated"}', true);
SET LOCAL ROLE authenticated;

SELECT lives_ok(
  $sql$
  DO $do$
  BEGIN
    PERFORM set_config(
      'app_test.self_tx_id',
      public.post_transaction(
        current_setting('app_test.family_a_id')::uuid,
        '44444444-4444-4444-4444-000000000205'::uuid,
        DATE '2026-12-02',
        'TRANSFER',
        100000,
        current_setting('app_test.head_a_bank_id')::uuid,
        current_setting('app_test.head_a_cash_id')::uuid,
        'নিজের ব্যাংক থেকে ক্যাশ'
      )::text,
      true
    );
    PERFORM set_config(
      'app_test.dps_in_tx_id',
      public.post_transaction(
        current_setting('app_test.family_a_id')::uuid,
        '44444444-4444-4444-4444-000000000206'::uuid,
        DATE '2026-12-02',
        'TRANSFER',
        500000,
        current_setting('app_test.head_a_bank_id')::uuid,
        current_setting('app_test.dps_a_id')::uuid,
        'মাসিক DPS জমা'
      )::text,
      true
    );
    PERFORM set_config(
      'app_test.dps_out_tx_id',
      public.post_transaction(
        current_setting('app_test.family_a_id')::uuid,
        '44444444-4444-4444-4444-000000000207'::uuid,
        DATE '2026-12-02',
        'TRANSFER',
        100000,
        current_setting('app_test.dps_a_id')::uuid,
        current_setting('app_test.head_a_bank_id')::uuid,
        'DPS ম্যাচিউরিটি আসল ফেরত'
      )::text,
      true
    );
    PERFORM set_config(
      'app_test.asset_buy_tx_id',
      public.post_transaction(
        current_setting('app_test.family_a_id')::uuid,
        '44444444-4444-4444-4444-000000000208'::uuid,
        DATE '2026-12-02',
        'TRANSFER',
        8000000,
        current_setting('app_test.head_a_bank_id')::uuid,
        current_setting('app_test.gold_a_id')::uuid,
        'স্বর্ণ ক্রয় ৳৮০,০০০'
      )::text,
      true
    );
  END;
  $do$;
  $sql$,
  'HEAD posts SELF_TRANSFER, SAVINGS_CONTRIBUTION (both directions), and ASSET_PURCHASE transfers'
);

SELECT results_eq(
  $sql$
  SELECT
    (SELECT transfer_subtype::text FROM public.journal_entries WHERE id = current_setting('app_test.self_tx_id')::uuid),
    (SELECT transfer_subtype::text FROM public.journal_entries WHERE id = current_setting('app_test.dps_in_tx_id')::uuid),
    (SELECT transfer_subtype::text FROM public.journal_entries WHERE id = current_setting('app_test.dps_out_tx_id')::uuid),
    (SELECT transfer_subtype::text FROM public.journal_entries WHERE id = current_setting('app_test.asset_buy_tx_id')::uuid)
  $sql$,
  $$VALUES ('SELF_TRANSFER'::text, 'SAVINGS_CONTRIBUTION'::text, 'SAVINGS_CONTRIBUTION'::text, 'ASSET_PURCHASE'::text)$$,
  'TRANSFER auto-derives SELF_TRANSFER, SAVINGS_CONTRIBUTION (both directions), and ASSET_PURCHASE'
);

SELECT lives_ok(
  $sql$
  DO $do$
  BEGIN
    PERFORM public.post_transaction(
      current_setting('app_test.family_a_id')::uuid,
      '44444444-4444-4444-4444-000000000209'::uuid,
      DATE '2026-12-02',
      'EXPENSE',
      300000,
      current_setting('app_test.cc_a_id')::uuid,
      current_setting('app_test.groceries_a_id')::uuid,
      'ক্রেডিট কার্ডে কেনাকাটা'
    );
    PERFORM set_config(
      'app_test.cc_pay_entry_id',
      public.post_transaction(
        current_setting('app_test.family_a_id')::uuid,
        '44444444-4444-4444-4444-000000000210'::uuid,
        DATE '2026-12-02',
        'TRANSFER',
        300000,
        current_setting('app_test.head_a_bank_id')::uuid,
        current_setting('app_test.cc_a_id')::uuid,
        'ক্রেডিট কার্ড বিল পরিশোধ'
      )::text,
      true
    );
  END;
  $do$;
  $sql$,
  'HEAD posts Credit Card expense and CREDIT_CARD_PAYMENT transfer'
);

SELECT is(
  (
    SELECT
      (SELECT transfer_subtype::text FROM public.journal_entries WHERE id = current_setting('app_test.cc_pay_entry_id')::uuid)
      || '|' ||
      (
        SELECT COALESCE(SUM(jl.credit_paisa - jl.debit_paisa), 0)::bigint
        FROM public.journal_lines AS jl
        JOIN public.journal_entries AS je ON je.id = jl.journal_entry_id
        WHERE jl.account_id = current_setting('app_test.cc_a_id')::uuid
          AND je.status = 'POSTED'
      )::text
  ),
  'CREDIT_CARD_PAYMENT|0',
  'HEAD Credit Card expense and CREDIT_CARD_PAYMENT settle Credit Card liability cleanly'
);

SELECT throws_like(
  $sql$
  SELECT public.post_transaction(
    current_setting('app_test.family_a_id')::uuid,
    '44444444-4444-4444-4444-000000000211'::uuid,
    DATE '2026-12-02',
    'OPENING_BALANCE',
    1000,
    current_setting('app_test.head_a_bank_id')::uuid,
    current_setting('app_test.opening_eq_a_id')::uuid
  );
  $sql$,
  '%USE_DEDICATED_RPC%',
  'post_transaction rejects OPENING_BALANCE with USE_DEDICATED_RPC'
);

SELECT throws_like(
  $sql$
  SELECT public.post_transaction(
    current_setting('app_test.family_a_id')::uuid,
    '44444444-4444-4444-4444-000000000212'::uuid,
    DATE '2026-12-02',
    'EXPENSE',
    0,
    current_setting('app_test.head_a_bank_id')::uuid,
    current_setting('app_test.groceries_a_id')::uuid
  );
  $sql$,
  '%INVALID_AMOUNT%',
  'post_transaction rejects non-positive amount with INVALID_AMOUNT'
);

SELECT throws_like(
  $sql$
  SELECT public.post_transaction(
    current_setting('app_test.family_a_id')::uuid,
    '44444444-4444-4444-4444-000000000213'::uuid,
    DATE '2026-12-02',
    'TRANSFER',
    1000,
    current_setting('app_test.head_a_bank_id')::uuid,
    current_setting('app_test.head_a_bank_id')::uuid
  );
  $sql$,
  '%SAME_ACCOUNT%',
  'post_transaction rejects identical source and destination accounts with SAME_ACCOUNT'
);

SELECT throws_like(
  $sql$
  SELECT public.post_transaction(
    current_setting('app_test.family_a_id')::uuid,
    '44444444-4444-4444-4444-000000000214'::uuid,
    DATE '2026-12-02',
    'TRANSFER',
    1000,
    current_setting('app_test.dps_a_id')::uuid,
    current_setting('app_test.gold_a_id')::uuid
  );
  $sql$,
  '%INVALID_ACCOUNT_PAIRING%',
  'post_transaction rejects unsupported SAVINGS -> FIXED_ASSET pairing with INVALID_ACCOUNT_PAIRING'
);

-- ---------------------------------------------------------------------------
-- 4. Requirement #2: LOAN_BORROW & LOAN_REPAYMENT compound split
-- ---------------------------------------------------------------------------

SELECT lives_ok(
  $sql$
  SELECT public.post_transaction(
    current_setting('app_test.family_a_id')::uuid,
    '44444444-4444-4444-4444-000000000301'::uuid,
    DATE '2026-12-02',
    'LOAN_BORROW',
    5000000,
    current_setting('app_test.loan_a_id')::uuid,
    current_setting('app_test.head_a_bank_id')::uuid,
    'ব্যাংক ঋণ গ্রহণ'
  );
  $sql$,
  'HEAD posts LOAN_BORROW cleanly'
);

SELECT lives_ok(
  $sql$
  SELECT set_config(
    'app_test.loan_repay_entry_id',
    public.post_transaction(
      current_setting('app_test.family_a_id')::uuid,
      '44444444-4444-4444-4444-000000000302'::uuid,
      DATE '2026-12-03',
      'LOAN_REPAYMENT',
      900000,
      current_setting('app_test.head_a_bank_id')::uuid,
      current_setting('app_test.loan_a_id')::uuid,
      'ঋণের কিস্তি (আসল ৯০০০ + সুদ ১০০০)',
      100000,
      current_setting('app_test.interest_exp_a_id')::uuid
    )::text,
    true
  );
  $sql$,
  'HEAD posts LOAN_REPAYMENT (৳9,000 principal + ৳1,000 interest) (Requirement #2)'
);

SELECT results_eq(
  $sql$
  SELECT jl.account_id, jl.debit_paisa, jl.credit_paisa
  FROM public.journal_lines AS jl
  WHERE jl.journal_entry_id = current_setting('app_test.loan_repay_entry_id')::uuid
  ORDER BY jl.debit_paisa DESC, jl.credit_paisa DESC
  $sql$,
  format(
    $$VALUES
      (%L::uuid, 900000::bigint, 0::bigint),
      (%L::uuid, 100000::bigint, 0::bigint),
      (%L::uuid, 0::bigint, 1000000::bigint)
    $$,
    current_setting('app_test.loan_a_id'),
    current_setting('app_test.interest_exp_a_id'),
    current_setting('app_test.head_a_bank_id')
  ),
  'LOAN_REPAYMENT debits Liability 900000, debits Interest Expense 100000, credits Bank 1000000 (Requirement #2)'
);

-- ---------------------------------------------------------------------------
-- 5. Requirement #3: MEMBER authorization & attribution guards
-- ---------------------------------------------------------------------------

RESET ROLE;
SELECT set_config('request.jwt.claim.sub', '44444444-4444-4444-4444-444444444002', true);
SELECT set_config('request.jwt.claims', '{"sub":"44444444-4444-4444-4444-444444444002","role":"authenticated"}', true);
SET LOCAL ROLE authenticated;

SELECT throws_like(
  $sql$
  SELECT public.post_transaction(
    current_setting('app_test.family_a_id')::uuid,
    '44444444-4444-4444-4444-000000000401'::uuid,
    DATE '2026-12-03',
    'EXPENSE',
    5000,
    current_setting('app_test.head_a_bank_id')::uuid,
    current_setting('app_test.groceries_a_id')::uuid
  );
  $sql$,
  '%FORBIDDEN_ACCOUNT_OR_TX%',
  'MEMBER posting EXPENSE from another member Bank fails with FORBIDDEN_ACCOUNT_OR_TX (Requirement #3)'
);

SELECT throws_like(
  $sql$
  SELECT public.post_transaction(
    current_setting('app_test.family_a_id')::uuid,
    '44444444-4444-4444-4444-000000000402'::uuid,
    DATE '2026-12-03',
    'INCOME',
    5000,
    current_setting('app_test.salary_a_id')::uuid,
    current_setting('app_test.head_a_bank_id')::uuid
  );
  $sql$,
  '%FORBIDDEN_ACCOUNT_OR_TX%',
  'MEMBER posting INCOME into another member Bank fails with FORBIDDEN_ACCOUNT_OR_TX (Requirement #3)'
);

SELECT throws_like(
  $sql$
  SELECT public.post_transaction(
    current_setting('app_test.family_a_id')::uuid,
    '44444444-4444-4444-4444-000000000403'::uuid,
    DATE '2026-12-03',
    'TRANSFER',
    5000,
    current_setting('app_test.head_a_bank_id')::uuid,
    current_setting('app_test.wife_a_cash_id')::uuid
  );
  $sql$,
  '%FORBIDDEN_ACCOUNT_OR_TX%',
  'MEMBER posting TRANSFER from another member Bank fails with FORBIDDEN_ACCOUNT_OR_TX (Requirement #3)'
);

SELECT throws_like(
  $sql$
  SELECT public.post_transaction(
    current_setting('app_test.family_a_id')::uuid,
    '44444444-4444-4444-4444-000000000404'::uuid,
    DATE '2026-12-03',
    'LOAN_REPAYMENT',
    50000,
    current_setting('app_test.wife_a_cash_id')::uuid,
    current_setting('app_test.loan_a_id')::uuid
  );
  $sql$,
  '%FORBIDDEN_ACCOUNT_OR_TX%',
  'MEMBER posting LOAN_REPAYMENT fails with FORBIDDEN_ACCOUNT_OR_TX (Requirement #3)'
);

SELECT throws_like(
  $sql$
  SELECT public.post_transaction(
    current_setting('app_test.family_a_id')::uuid,
    '44444444-4444-4444-4444-000000000405'::uuid,
    DATE '2026-12-03',
    'TRANSFER',
    50000,
    current_setting('app_test.wife_a_cash_id')::uuid,
    current_setting('app_test.dps_a_id')::uuid
  );
  $sql$,
  '%FORBIDDEN_ACCOUNT_OR_TX%',
  'MEMBER posting SAVINGS_CONTRIBUTION fails with FORBIDDEN_ACCOUNT_OR_TX (Requirement #3)'
);

SELECT throws_like(
  $sql$
  SELECT public.post_transaction(
    current_setting('app_test.family_a_id')::uuid,
    '44444444-4444-4444-4444-000000000406'::uuid,
    DATE '2026-12-03',
    'EXPENSE',
    50000,
    current_setting('app_test.cc_a_id')::uuid,
    current_setting('app_test.groceries_a_id')::uuid
  );
  $sql$,
  '%FORBIDDEN_ACCOUNT_OR_TX%',
  'MEMBER posting CREDIT_CARD expense fails with FORBIDDEN_ACCOUNT_OR_TX (Requirement #3)'
);

SELECT throws_like(
  $sql$
  SELECT public.post_transaction(
    current_setting('app_test.family_a_id')::uuid,
    '44444444-4444-4444-4444-000000000407'::uuid,
    DATE '2026-12-03',
    'EXPENSE',
    5000,
    current_setting('app_test.wife_a_cash_id')::uuid,
    current_setting('app_test.groceries_a_id')::uuid,
    'Spoof attempt',
    0,
    NULL,
    current_setting('app_test.head_a_id')::uuid
  );
  $sql$,
  '%FORBIDDEN_ATTRIBUTION%',
  'MEMBER cannot attribute an entry to another family member'
);

-- ---------------------------------------------------------------------------
-- 6. Requirement #4: void_or_replace_transaction (24h window & attribution)
-- ---------------------------------------------------------------------------

-- MEMBER cannot void HEAD entry
SELECT throws_like(
  $sql$
  SELECT public.void_or_replace_transaction(current_setting('app_test.salary_entry_id')::uuid);
  $sql$,
  '%FORBIDDEN_OTHER_MEMBER_ENTRY%',
  'MEMBER cannot void an entry created by another member'
);

-- MEMBER cannot spoof attributed_member_id inside void_or_replace_transaction replacement
SELECT throws_like(
  $sql$
  SELECT public.void_or_replace_transaction(
    current_setting('app_test.wife_grocery_entry_id')::uuid,
    '44444444-4444-4444-4444-000000000500'::uuid,
    jsonb_build_object(
      'entry_date', '2026-12-02',
      'tx_kind', 'EXPENSE',
      'amount_paisa', 155000,
      'from_account_id', current_setting('app_test.wife_a_cash_id'),
      'to_account_id', current_setting('app_test.groceries_a_id'),
      'attributed_member_id', current_setting('app_test.head_a_id')
    )
  );
  $sql$,
  '%FORBIDDEN_ATTRIBUTION%',
  'MEMBER cannot spoof attributed_member_id when replacing own entry'
);

-- MEMBER replaces own entry within 24 hours (replaces wife_grocery_entry_id -> wife_grocery_v2_id)
SELECT lives_ok(
  $sql$
  SELECT set_config(
    'app_test.wife_grocery_v2_id',
    public.void_or_replace_transaction(
      current_setting('app_test.wife_grocery_entry_id')::uuid,
      '44444444-4444-4444-4444-000000000501'::uuid,
      jsonb_build_object(
        'entry_date', '2026-12-02',
        'tx_kind', 'EXPENSE',
        'amount_paisa', 160000,
        'from_account_id', current_setting('app_test.wife_a_cash_id'),
        'to_account_id', current_setting('app_test.groceries_a_id'),
        'description', 'কাঁচাবাজার সংশোধিত'
      )
    )::text,
    true
  );
  $sql$,
  'MEMBER can replace own entry within 24h window'
);

-- Backdate wife_grocery_v2_id created_at by 25 hours as superuser
RESET ROLE;
UPDATE public.journal_entries
SET created_at = now() - interval '25 hours'
WHERE id = current_setting('app_test.wife_grocery_v2_id')::uuid;

SELECT set_config('request.jwt.claim.sub', '44444444-4444-4444-4444-444444444002', true);
SELECT set_config('request.jwt.claims', '{"sub":"44444444-4444-4444-4444-444444444002","role":"authenticated"}', true);
SET LOCAL ROLE authenticated;

SELECT throws_like(
  $sql$
  SELECT public.void_or_replace_transaction(current_setting('app_test.wife_grocery_v2_id')::uuid);
  $sql$,
  '%EDIT_WINDOW_EXPIRED%',
  'MEMBER voiding own entry after 24 hours fails with EDIT_WINDOW_EXPIRED (Requirement #4)'
);

-- HEAD replaces Wife's >24h entry, omitting attributed_member_id so original attribution is preserved
RESET ROLE;
SELECT set_config('request.jwt.claim.sub', '44444444-4444-4444-4444-444444444001', true);
SELECT set_config('request.jwt.claims', '{"sub":"44444444-4444-4444-4444-444444444001","role":"authenticated"}', true);
SET LOCAL ROLE authenticated;

SELECT lives_ok(
  $sql$
  SELECT set_config(
    'app_test.wife_grocery_v3_id',
    public.void_or_replace_transaction(
      current_setting('app_test.wife_grocery_v2_id')::uuid,
      '44444444-4444-4444-4444-000000000502'::uuid,
      jsonb_build_object(
        'entry_date', '2026-12-02',
        'tx_kind', 'EXPENSE',
        'amount_paisa', 175000,
        'from_account_id', current_setting('app_test.wife_a_cash_id'),
        'to_account_id', current_setting('app_test.groceries_a_id'),
        'description', 'কাঁচাবাজার (প্রধান কর্তৃক সংশোধিত)'
      )
    )::text,
    true
  );
  $sql$,
  'HEAD replaces MEMBER entry after 24h cleanly (Requirement #4)'
);

SELECT results_eq(
  $sql$
  SELECT
    old_je.status::text,
    old_je.voided_by_member_id,
    new_je.replaces_entry_id,
    new_je.created_by_member_id,
    new_je.attributed_member_id,
    new_je.status::text
  FROM public.journal_entries AS old_je
  JOIN public.journal_entries AS new_je
    ON new_je.id = current_setting('app_test.wife_grocery_v3_id')::uuid
  WHERE old_je.id = current_setting('app_test.wife_grocery_v2_id')::uuid
  $sql$,
  format(
    $$VALUES ('VOIDED'::text, %L::uuid, %L::uuid, %L::uuid, %L::uuid, 'POSTED'::text)$$,
    current_setting('app_test.head_a_id'),
    current_setting('app_test.wife_grocery_v2_id'),
    current_setting('app_test.head_a_id'),
    current_setting('app_test.wife_a_id')
  ),
  'HEAD replacement voids original entry, links replaces_entry_id, and preserves original attributed_member_id (Requirement #4)'
);

-- Pure void + ALREADY_VOIDED + ENTRY_NOT_FOUND + INVALID_ATTRIBUTED_MEMBER
SELECT lives_ok(
  $sql$
  DO $do$
  DECLARE
    v_temp_entry_id uuid;
    v_void_ret_id   uuid;
  BEGIN
    v_temp_entry_id := public.post_transaction(
      current_setting('app_test.family_a_id')::uuid,
      '44444444-4444-4444-4444-000000000503'::uuid,
      DATE '2026-12-03',
      'EXPENSE',
      1000,
      current_setting('app_test.head_a_cash_id')::uuid,
      current_setting('app_test.groceries_a_id')::uuid,
      'ভয়েড পরীক্ষা'
    );
    v_void_ret_id := public.void_or_replace_transaction(v_temp_entry_id);
    IF v_void_ret_id <> v_temp_entry_id THEN
      RAISE EXCEPTION 'Expected pure void to return original entry id';
    END IF;
    PERFORM set_config('app_test.voided_temp_entry_id', v_temp_entry_id::text, true);
  END;
  $do$;
  $sql$,
  'Pure void marks entry VOIDED and returns original entry id'
);

SELECT throws_like(
  $sql$
  SELECT public.void_or_replace_transaction(current_setting('app_test.voided_temp_entry_id')::uuid);
  $sql$,
  '%ALREADY_VOIDED%',
  'void_or_replace_transaction rejects already voided entry with ALREADY_VOIDED'
);

SELECT throws_like(
  $sql$
  SELECT public.void_or_replace_transaction('99999999-9999-9999-9999-999999999999');
  $sql$,
  '%ENTRY_NOT_FOUND%',
  'void_or_replace_transaction rejects unknown entry id with ENTRY_NOT_FOUND'
);

SELECT throws_like(
  $sql$
  SELECT public.post_transaction(
    current_setting('app_test.family_a_id')::uuid,
    '44444444-4444-4444-4444-000000000504'::uuid,
    DATE '2026-12-03',
    'EXPENSE',
    1000,
    current_setting('app_test.head_a_cash_id')::uuid,
    current_setting('app_test.groceries_a_id')::uuid,
    'Bad attributed member',
    0,
    NULL,
    current_setting('app_test.head_b_id')::uuid
  );
  $sql$,
  '%INVALID_ATTRIBUTED_MEMBER%',
  'HEAD passing attributed_member_id from another family fails with INVALID_ATTRIBUTED_MEMBER'
);

-- ---------------------------------------------------------------------------
-- 7. Requirement #5 (Review Focus #1): Cross-family account_id spoofing
-- ---------------------------------------------------------------------------

SELECT throws_like(
  $sql$
  SELECT public.post_transaction(
    current_setting('app_test.family_a_id')::uuid,
    '44444444-4444-4444-4444-000000000601'::uuid,
    DATE '2026-12-03',
    'TRANSFER',
    10000,
    current_setting('app_test.head_a_bank_id')::uuid,
    current_setting('app_test.family_b_cash_id')::uuid,
    'Cross-family destination spoof'
  );
  $sql$,
  '%ACCOUNT_NOT_IN_FAMILY%',
  'Passing Family B account_id into Family A post_transaction fails with ACCOUNT_NOT_IN_FAMILY (Review Focus #1)'
);

SELECT throws_like(
  $sql$
  SELECT public.post_transaction(
    current_setting('app_test.family_a_id')::uuid,
    '44444444-4444-4444-4444-000000000602'::uuid,
    DATE '2026-12-03',
    'LOAN_REPAYMENT',
    10000,
    current_setting('app_test.head_a_bank_id')::uuid,
    current_setting('app_test.loan_a_id')::uuid,
    'Cross-family interest account spoof',
    500,
    current_setting('app_test.family_b_expense_id')::uuid
  );
  $sql$,
  '%ACCOUNT_NOT_IN_FAMILY%',
  'Passing Family B interest_expense_account_id into Family A LOAN_REPAYMENT fails with ACCOUNT_NOT_IN_FAMILY'
);

SELECT throws_like(
  $sql$
  SELECT public.revalue_asset(
    current_setting('app_test.family_b_gold_id')::uuid,
    '44444444-4444-4444-4444-000000000603'::uuid,
    DATE '2026-12-03',
    150000,
    'Cross-family revalue attempt'
  );
  $sql$,
  '%FORBIDDEN_HEAD_ONLY%',
  'HEAD of Family A cannot revalue Family B asset account'
);

RESET ROLE;
SELECT set_config('request.jwt.claim.sub', '44444444-4444-4444-4444-444444444004', true);
SELECT set_config('request.jwt.claims', '{"sub":"44444444-4444-4444-4444-444444444004","role":"authenticated"}', true);
SET LOCAL ROLE authenticated;

SELECT throws_like(
  $sql$
  SELECT public.post_transaction(
    current_setting('app_test.family_a_id')::uuid,
    '44444444-4444-4444-4444-000000000604'::uuid,
    DATE '2026-12-03',
    'EXPENSE',
    1000,
    current_setting('app_test.head_a_cash_id')::uuid,
    current_setting('app_test.groceries_a_id')::uuid
  );
  $sql$,
  '%FORBIDDEN_NOT_MEMBER%',
  'Non-member outsider calling post_transaction fails with FORBIDDEN_NOT_MEMBER'
);

-- ---------------------------------------------------------------------------
-- 8. Requirement #6 (Review Focus #2): Sequential Month Lock / Unlock
-- ---------------------------------------------------------------------------

-- Post one November entry before locking 2026-11 so we can verify void-blocking after lock
RESET ROLE;
SELECT set_config('request.jwt.claim.sub', '44444444-4444-4444-4444-444444444001', true);
SELECT set_config('request.jwt.claims', '{"sub":"44444444-4444-4444-4444-444444444001","role":"authenticated"}', true);
SET LOCAL ROLE authenticated;

SELECT set_config(
  'app_test.nov_entry_id',
  public.post_transaction(
    current_setting('app_test.family_a_id')::uuid,
    '44444444-4444-4444-4444-000000000701'::uuid,
    DATE '2026-11-20',
    'EXPENSE',
    25000,
    current_setting('app_test.head_a_cash_id')::uuid,
    current_setting('app_test.groceries_a_id')::uuid,
    'নভেম্বর খরচ'
  )::text,
  true
);

RESET ROLE;
SELECT set_config('request.jwt.claim.sub', '44444444-4444-4444-4444-444444444002', true);
SELECT set_config('request.jwt.claims', '{"sub":"44444444-4444-4444-4444-444444444002","role":"authenticated"}', true);
SET LOCAL ROLE authenticated;

SELECT throws_like(
  $sql$
  SELECT public.toggle_month_lock(current_setting('app_test.family_a_id')::uuid, '2026-11', true);
  $sql$,
  '%FORBIDDEN_HEAD_ONLY%',
  'MEMBER calling toggle_month_lock fails with FORBIDDEN_HEAD_ONLY'
);

RESET ROLE;
SELECT set_config('request.jwt.claim.sub', '44444444-4444-4444-4444-444444444001', true);
SELECT set_config('request.jwt.claims', '{"sub":"44444444-4444-4444-4444-444444444001","role":"authenticated"}', true);
SET LOCAL ROLE authenticated;

SELECT throws_like(
  $sql$
  SELECT public.toggle_month_lock(current_setting('app_test.family_a_id')::uuid, '2026-13', true);
  $sql$,
  '%INVALID_YEAR_MONTH%',
  'toggle_month_lock rejects invalid year_month format with INVALID_YEAR_MONTH'
);

SELECT lives_ok(
  $sql$
  DO $do$
  BEGIN
    PERFORM public.toggle_month_lock(current_setting('app_test.family_a_id')::uuid, '2026-11', true);
    PERFORM public.toggle_month_lock(current_setting('app_test.family_a_id')::uuid, '2026-11', true);
  END;
  $do$;
  $sql$,
  'HEAD locks 2026-11 cleanly and re-locking 2026-11 is idempotent'
);

SELECT throws_like(
  $sql$
  SELECT public.post_transaction(
    current_setting('app_test.family_a_id')::uuid,
    '44444444-4444-4444-4444-000000000702'::uuid,
    DATE '2026-10-15',
    'EXPENSE',
    1000,
    current_setting('app_test.head_a_cash_id')::uuid,
    current_setting('app_test.groceries_a_id')::uuid
  );
  $sql$,
  '%MONTH_LOCKED%',
  'Posting on 2026-10-15 fails with MONTH_LOCKED when 2026-11 is locked (Requirement #6)'
);

SELECT throws_like(
  $sql$
  SELECT public.post_transaction(
    current_setting('app_test.family_a_id')::uuid,
    '44444444-4444-4444-4444-000000000703'::uuid,
    DATE '2026-11-30',
    'EXPENSE',
    1000,
    current_setting('app_test.head_a_cash_id')::uuid,
    current_setting('app_test.groceries_a_id')::uuid
  );
  $sql$,
  '%MONTH_LOCKED%',
  'Posting on 2026-11-30 fails with MONTH_LOCKED when 2026-11 is locked (Requirement #6)'
);

SELECT throws_like(
  $sql$
  SELECT public.void_or_replace_transaction(current_setting('app_test.nov_entry_id')::uuid);
  $sql$,
  '%MONTH_LOCKED%',
  'Voiding an entry from 2026-11 fails with MONTH_LOCKED after 2026-11 is locked (Requirement #6)'
);

SELECT throws_like(
  $sql$
  SELECT public.create_account(
    current_setting('app_test.family_a_id')::uuid,
    'Backdated Bank',
    'ASSET',
    'BANK',
    NULL,
    5000,
    DATE '2026-11-15'
  );
  $sql$,
  '%MONTH_LOCKED%',
  'create_account with opening balance in locked month fails with MONTH_LOCKED'
);

SELECT throws_like(
  $sql$
  SELECT public.revalue_asset(
    current_setting('app_test.gold_a_id')::uuid,
    '44444444-4444-4444-4444-000000000704'::uuid,
    DATE '2026-11-30',
    8500000
  );
  $sql$,
  '%MONTH_LOCKED%',
  'revalue_asset in locked month fails with MONTH_LOCKED'
);

SELECT throws_like(
  $sql$
  SELECT public.toggle_month_lock(current_setting('app_test.family_a_id')::uuid, '2027-01', true);
  $sql$,
  '%NON_SEQUENTIAL_LOCK%',
  'Skipping 2026-12 and locking 2027-01 fails with NON_SEQUENTIAL_LOCK'
);

SELECT lives_ok(
  $sql$
  SELECT public.toggle_month_lock(current_setting('app_test.family_a_id')::uuid, '2026-12', true);
  $sql$,
  'Locking next sequential month 2026-12 succeeds'
);

SELECT throws_like(
  $sql$
  SELECT public.toggle_month_lock(current_setting('app_test.family_a_id')::uuid, '2026-11', false);
  $sql$,
  '%NON_SEQUENTIAL_UNLOCK%',
  'Unlocking 2026-11 while 2026-12 is locked fails with NON_SEQUENTIAL_UNLOCK (Requirement #6)'
);

SELECT lives_ok(
  $sql$
  DO $do$
  BEGIN
    PERFORM public.toggle_month_lock(current_setting('app_test.family_a_id')::uuid, '2026-12', false);
    PERFORM public.toggle_month_lock(current_setting('app_test.family_a_id')::uuid, '2026-11', false);
    PERFORM public.post_transaction(
      current_setting('app_test.family_a_id')::uuid,
      '44444444-4444-4444-4444-000000000705'::uuid,
      DATE '2026-11-30',
      'EXPENSE',
      5000,
      current_setting('app_test.head_a_cash_id')::uuid,
      current_setting('app_test.groceries_a_id')::uuid,
      'আনলকের পর নভেম্বর এন্ট্রি'
    );
  END;
  $do$;
  $sql$,
  'Unlocking sequentially (2026-12 then 2026-11) succeeds and re-enables posting on 2026-11-30'
);

-- ---------------------------------------------------------------------------
-- 9. Requirement #7 (Review Focus #3): Idempotent client_tx_id
-- ---------------------------------------------------------------------------

-- Lock 2026-11 again to also verify idempotent retry works even after month lock
SELECT public.toggle_month_lock(current_setting('app_test.family_a_id')::uuid, '2026-11', true);

SELECT set_config(
  'app_test.lines_before_retry',
  (
    SELECT count(*)::text
    FROM public.journal_lines AS jl
    JOIN public.journal_entries AS je ON je.id = jl.journal_entry_id
    WHERE je.family_id = current_setting('app_test.family_a_id')::uuid
  ),
  true
);

SELECT is(
  public.post_transaction(
    current_setting('app_test.family_a_id')::uuid,
    '44444444-4444-4444-4444-000000000201'::uuid,
    DATE '2026-12-01',
    'INCOME',
    6000000,
    current_setting('app_test.salary_a_id')::uuid,
    current_setting('app_test.head_a_bank_id')::uuid,
    'ডিসেম্বর বেতন'
  ),
  current_setting('app_test.salary_entry_id')::uuid,
  'Re-submitting identical client_tx_id to post_transaction returns exact same journal_entry_id (Requirement #7)'
);

SELECT is(
  public.post_transaction(
    current_setting('app_test.family_a_id')::uuid,
    '44444444-4444-4444-4444-000000000701'::uuid,
    DATE '2026-11-20',
    'EXPENSE',
    25000,
    current_setting('app_test.head_a_cash_id')::uuid,
    current_setting('app_test.groceries_a_id')::uuid,
    'নভেম্বর খরচ'
  ),
  current_setting('app_test.nov_entry_id')::uuid,
  'Idempotent retry of locked-month entry still returns existing journal_entry_id'
);

SELECT is(
  (
    SELECT count(*)::text
    FROM public.journal_lines AS jl
    JOIN public.journal_entries AS je ON je.id = jl.journal_entry_id
    WHERE je.family_id = current_setting('app_test.family_a_id')::uuid
  ),
  current_setting('app_test.lines_before_retry'),
  'Re-submitting identical client_tx_id creates 0 additional journal_lines (Requirement #7)'
);

-- ---------------------------------------------------------------------------
-- 10. Requirement #8: revalue_asset & Global Accounting Invariant
-- ---------------------------------------------------------------------------

RESET ROLE;
SELECT set_config('request.jwt.claim.sub', '44444444-4444-4444-4444-444444444002', true);
SELECT set_config('request.jwt.claims', '{"sub":"44444444-4444-4444-4444-444444444002","role":"authenticated"}', true);
SET LOCAL ROLE authenticated;

SELECT throws_like(
  $sql$
  SELECT public.revalue_asset(
    current_setting('app_test.gold_a_id')::uuid,
    '44444444-4444-4444-4444-000000000801'::uuid,
    DATE '2026-12-15',
    9500000
  );
  $sql$,
  '%FORBIDDEN_HEAD_ONLY%',
  'revalue_asset rejects MEMBER with FORBIDDEN_HEAD_ONLY'
);

RESET ROLE;
SELECT set_config('request.jwt.claim.sub', '44444444-4444-4444-4444-444444444001', true);
SELECT set_config('request.jwt.claims', '{"sub":"44444444-4444-4444-4444-444444444001","role":"authenticated"}', true);
SET LOCAL ROLE authenticated;

SELECT throws_like(
  $sql$
  SELECT public.revalue_asset(
    '99999999-9999-9999-9999-999999999999',
    '44444444-4444-4444-4444-000000000800'::uuid,
    DATE '2026-12-15',
    500000
  );
  $sql$,
  '%ACCOUNT_NOT_FOUND%',
  'revalue_asset rejects unknown account_id with ACCOUNT_NOT_FOUND'
);

SELECT throws_like(
  $sql$
  SELECT public.revalue_asset(
    current_setting('app_test.head_a_cash_id')::uuid,
    '44444444-4444-4444-4444-000000000802'::uuid,
    DATE '2026-12-15',
    500000
  );
  $sql$,
  '%INVALID_REVALUATION_ACCOUNT%',
  'revalue_asset rejects liquid CASH account with INVALID_REVALUATION_ACCOUNT'
);

SELECT throws_like(
  $sql$
  SELECT public.revalue_asset(
    current_setting('app_test.gold_a_id')::uuid,
    '44444444-4444-4444-4444-000000000803'::uuid,
    DATE '2026-12-15',
    -1
  );
  $sql$,
  '%INVALID_AMOUNT%',
  'revalue_asset rejects negative value with INVALID_AMOUNT'
);

-- Capture pre-revaluation December Income and Family Net Worth
SELECT set_config(
  'app_test.dec_income_before_reval',
  (
    SELECT COALESCE(SUM(jl.credit_paisa - jl.debit_paisa), 0)::text
    FROM public.journal_lines AS jl
    JOIN public.journal_entries AS je ON je.id = jl.journal_entry_id
    JOIN public.accounts AS a ON a.id = jl.account_id
    WHERE je.family_id = current_setting('app_test.family_a_id')::uuid
      AND je.status = 'POSTED'
      AND je.entry_date BETWEEN DATE '2026-12-01' AND DATE '2026-12-31'
      AND a.account_type = 'INCOME'
  ),
  true
);
SELECT set_config(
  'app_test.net_worth_before_reval',
  (
    SELECT (
      COALESCE(SUM(CASE WHEN a.account_type = 'ASSET' THEN jl.debit_paisa - jl.credit_paisa ELSE 0 END), 0)
      - COALESCE(SUM(CASE WHEN a.account_type = 'LIABILITY' THEN jl.credit_paisa - jl.debit_paisa ELSE 0 END), 0)
    )::text
    FROM public.journal_lines AS jl
    JOIN public.journal_entries AS je ON je.id = jl.journal_entry_id
    JOIN public.accounts AS a ON a.id = jl.account_id
    WHERE je.family_id = current_setting('app_test.family_a_id')::uuid
      AND je.status = 'POSTED'
  ),
  true
);

-- Requirement #8: Revalue Gold from ৳80,000 (8,000,000) to ৳95,000 (9,500,000)
SELECT lives_ok(
  $sql$
  SELECT set_config(
    'app_test.reval_up_entry_id',
    public.revalue_asset(
      current_setting('app_test.gold_a_id')::uuid,
      '44444444-4444-4444-4444-000000000804'::uuid,
      DATE '2026-12-15',
      9500000,
      'স্বর্ণের বাজারদর বৃদ্ধি'
    )::text,
    true
  );
  $sql$,
  'revalue_asset updates Gold from ৳80,000 to ৳95,000 (Requirement #8)'
);

SELECT results_eq(
  $sql$
  SELECT
    (
      SELECT COALESCE(SUM(jl.credit_paisa - jl.debit_paisa), 0)::bigint
      FROM public.journal_lines AS jl
      JOIN public.journal_entries AS je ON je.id = jl.journal_entry_id
      JOIN public.accounts AS a ON a.id = jl.account_id
      WHERE je.family_id = current_setting('app_test.family_a_id')::uuid
        AND je.status = 'POSTED'
        AND je.entry_date BETWEEN DATE '2026-12-01' AND DATE '2026-12-31'
        AND a.account_type = 'INCOME'
    ) - current_setting('app_test.dec_income_before_reval')::bigint,
    (
      SELECT (
        COALESCE(SUM(CASE WHEN a.account_type = 'ASSET' THEN jl.debit_paisa - jl.credit_paisa ELSE 0 END), 0)
        - COALESCE(SUM(CASE WHEN a.account_type = 'LIABILITY' THEN jl.credit_paisa - jl.debit_paisa ELSE 0 END), 0)
      )::bigint
      FROM public.journal_lines AS jl
      JOIN public.journal_entries AS je ON je.id = jl.journal_entry_id
      JOIN public.accounts AS a ON a.id = jl.account_id
      WHERE je.family_id = current_setting('app_test.family_a_id')::uuid
        AND je.status = 'POSTED'
    ) - current_setting('app_test.net_worth_before_reval')::bigint,
    (
      SELECT COALESCE(SUM(jl.credit_paisa - jl.debit_paisa), 0)::bigint
      FROM public.journal_lines AS jl
      JOIN public.journal_entries AS je ON je.id = jl.journal_entry_id
      WHERE jl.account_id = current_setting('app_test.reval_res_a_id')::uuid
        AND je.status = 'POSTED'
    )
  $sql$,
  $$VALUES (0::bigint, 1500000::bigint, 1500000::bigint)$$,
  'revalue_asset leaves monthly Income delta = 0, increases Net Worth by ৳15,000, and credits Asset Revaluation Reserve (Requirement #8)'
);

-- Idempotent retry on revalue_asset
SELECT is(
  public.revalue_asset(
    current_setting('app_test.gold_a_id')::uuid,
    '44444444-4444-4444-4444-000000000804'::uuid,
    DATE '2026-12-15',
    9500000,
    'স্বর্ণের বাজারদর বৃদ্ধি'
  ),
  current_setting('app_test.reval_up_entry_id')::uuid,
  'Re-submitting identical client_tx_id to revalue_asset is idempotent'
);

SELECT throws_like(
  $sql$
  SELECT public.revalue_asset(
    current_setting('app_test.gold_a_id')::uuid,
    '44444444-4444-4444-4444-000000000805'::uuid,
    DATE '2026-12-15',
    9500000
  );
  $sql$,
  '%NO_VALUE_CHANGE%',
  'revalue_asset rejects unchanged value with NO_VALUE_CHANGE'
);

-- Downward revaluation: 9,500,000 -> 9,000,000 (Dr Reserve 500,000, Cr Gold 500,000)
SELECT lives_ok(
  $sql$
  SELECT set_config(
    'app_test.reval_down_entry_id',
    public.revalue_asset(
      current_setting('app_test.gold_a_id')::uuid,
      '44444444-4444-4444-4444-000000000806'::uuid,
      DATE '2026-12-16',
      9000000,
      'স্বর্ণের দর হ্রাস'
    )::text,
    true
  );
  $sql$,
  'revalue_asset posts downward revaluation (9,500,000 -> 9,000,000)'
);

SELECT results_eq(
  $sql$
  SELECT jl.account_id, jl.debit_paisa, jl.credit_paisa
  FROM public.journal_lines AS jl
  WHERE jl.journal_entry_id = current_setting('app_test.reval_down_entry_id')::uuid
  ORDER BY jl.debit_paisa DESC
  $sql$,
  format(
    $$VALUES (%L::uuid, 500000::bigint, 0::bigint), (%L::uuid, 0::bigint, 500000::bigint)$$,
    current_setting('app_test.reval_res_a_id'),
    current_setting('app_test.gold_a_id')
  ),
  'Downward revalue_asset debits Asset Revaluation Reserve and credits Gold'
);

-- Enforce deferred double-entry balance trigger across all generated entries
SELECT lives_ok(
  $sql$
  DO $do$
  BEGIN
    SET CONSTRAINTS ALL IMMEDIATE;
    SET CONSTRAINTS ALL DEFERRED;
  END;
  $do$;
  $sql$,
  'Deferred double-entry balance constraint trigger passes across all RPC-created journal entries'
);

-- Verify fundamental accounting equation across all POSTED lines of Family A
SELECT is(
  (
    SELECT
      COALESCE(SUM(CASE WHEN a.account_type = 'ASSET' THEN jl.debit_paisa - jl.credit_paisa ELSE 0 END), 0)
      - (
        COALESCE(SUM(CASE WHEN a.account_type = 'LIABILITY' THEN jl.credit_paisa - jl.debit_paisa ELSE 0 END), 0)
        + COALESCE(SUM(CASE WHEN a.account_type = 'EQUITY' THEN jl.credit_paisa - jl.debit_paisa ELSE 0 END), 0)
        + COALESCE(SUM(CASE WHEN a.account_type = 'INCOME' THEN jl.credit_paisa - jl.debit_paisa ELSE 0 END), 0)
        - COALESCE(SUM(CASE WHEN a.account_type = 'EXPENSE' THEN jl.debit_paisa - jl.credit_paisa ELSE 0 END), 0)
      )
    FROM public.journal_lines AS jl
    JOIN public.journal_entries AS je ON je.id = jl.journal_entry_id
    JOIN public.accounts AS a ON a.id = jl.account_id
    WHERE je.family_id = current_setting('app_test.family_a_id')::uuid
      AND je.status = 'POSTED'
  ),
  0::numeric,
  'Global accounting equation Assets = Liabilities + Equity + (Income - Expense) balances to 0 difference'
);

RESET ROLE;

SELECT * FROM finish();
ROLLBACK;
