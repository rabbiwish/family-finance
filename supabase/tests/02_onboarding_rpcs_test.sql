BEGIN;

CREATE EXTENSION IF NOT EXISTS pgtap WITH SCHEMA extensions;
SET LOCAL search_path TO public, extensions;

SELECT plan(48);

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
        'create_family',
        'create_family_invite',
        'revoke_family_invite',
        'join_family_by_invite',
        'remove_family_member',
        'update_family_settings'
      )
      AND p.prosecdef = true
      AND EXISTS (
        SELECT 1
        FROM unnest(p.proconfig) AS cfg
        WHERE cfg ~ '^search_path=public,\s*extensions$'
      )
  ),
  6,
  'All 6 onboarding RPCs exist as SECURITY DEFINER with search_path = public, extensions'
);

SELECT is(
  (
    SELECT bool_and(has_function_privilege('authenticated', p.oid, 'EXECUTE'))
    FROM pg_proc AS p
    JOIN pg_namespace AS n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public'
      AND p.proname IN (
        'create_family',
        'create_family_invite',
        'revoke_family_invite',
        'join_family_by_invite',
        'remove_family_member',
        'update_family_settings'
      )
  ),
  true,
  'authenticated role has EXECUTE privilege on all 6 onboarding RPCs'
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
        'create_family',
        'create_family_invite',
        'revoke_family_invite',
        'join_family_by_invite',
        'remove_family_member',
        'update_family_settings'
      )
  ),
  true,
  'PUBLIC and anon do not have EXECUTE privilege on any onboarding RPC'
);

-- ---------------------------------------------------------------------------
-- Test user fixtures in auth.users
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
    '33333333-3333-3333-3333-333333333001',
    '00000000-0000-0000-0000-000000000000',
    'authenticated',
    'authenticated',
    'head-a-onboarding@example.com',
    '',
    now(),
    '{"provider":"email","providers":["email"]}'::jsonb,
    '{}'::jsonb,
    now(),
    now()
  ),
  (
    '33333333-3333-3333-3333-333333333002',
    '00000000-0000-0000-0000-000000000000',
    'authenticated',
    'authenticated',
    'member-a-onboarding@example.com',
    '',
    now(),
    '{"provider":"email","providers":["email"]}'::jsonb,
    '{}'::jsonb,
    now(),
    now()
  ),
  (
    '33333333-3333-3333-3333-333333333003',
    '00000000-0000-0000-0000-000000000000',
    'authenticated',
    'authenticated',
    'second-head-b-onboarding@example.com',
    '',
    now(),
    '{"provider":"email","providers":["email"]}'::jsonb,
    '{}'::jsonb,
    now(),
    now()
  ),
  (
    '33333333-3333-3333-3333-333333333004',
    '00000000-0000-0000-0000-000000000000',
    'authenticated',
    'authenticated',
    'head-b-onboarding@example.com',
    '',
    now(),
    '{"provider":"email","providers":["email"]}'::jsonb,
    '{}'::jsonb,
    now(),
    now()
  );

-- ---------------------------------------------------------------------------
-- 2. create_family guards, seeding, and duplicate-family prevention
-- ---------------------------------------------------------------------------

SELECT set_config('request.jwt.claim.sub', '', true);
SELECT set_config('request.jwt.claims', '', true);
SET LOCAL ROLE authenticated;

SELECT throws_like(
  $sql$
  SELECT public.create_family('রহমান পরিবার', 'রকিব');
  $sql$,
  '%UNAUTHENTICATED%',
  'create_family fails with UNAUTHENTICATED when auth.uid() is null'
);

SELECT set_config('request.jwt.claim.sub', '33333333-3333-3333-3333-333333333001', true);
SELECT set_config('request.jwt.claims', '{"sub":"33333333-3333-3333-3333-333333333001","role":"authenticated"}', true);

SELECT throws_like(
  $sql$
  SELECT public.create_family('   ', 'রকিব');
  $sql$,
  '%INVALID_INPUT%',
  'create_family rejects blank family name with INVALID_INPUT'
);

SELECT throws_like(
  $sql$
  SELECT public.create_family('রহমান পরিবার', '');
  $sql$,
  '%INVALID_INPUT%',
  'create_family rejects blank display name with INVALID_INPUT'
);

SELECT lives_ok(
  $sql$
  SELECT set_config(
    'app_test.family_a_id',
    public.create_family('রহমান পরিবার', 'রকিব')::text,
    true
  );
  $sql$,
  'create_family succeeds for authenticated user without an active family'
);

SELECT results_eq(
  $sql$
  SELECT a.account_type::text, a.subtype::text, count(*)::int
  FROM public.accounts AS a
  WHERE a.family_id = current_setting('app_test.family_a_id')::uuid
  GROUP BY a.account_type, a.subtype
  ORDER BY a.account_type::text, a.subtype::text
  $sql$,
  $$VALUES
    ('ASSET'::text, 'CASH'::text, 1),
    ('EQUITY'::text, 'SYSTEM_EQUITY'::text, 2),
    ('EXPENSE'::text, 'CATEGORY'::text, 11),
    ('INCOME'::text, 'CATEGORY'::text, 6)
  $$,
  'create_family seeds 1 CASH wallet, 2 SYSTEM_EQUITY, 6 INCOME, and 11 EXPENSE accounts'
);

SELECT is(
  (
    SELECT a.name || '|' || a.is_system::text || '|' || (a.owner_member_id = fm.id)::text
    FROM public.accounts AS a
    JOIN public.family_members AS fm
      ON fm.family_id = a.family_id
     AND fm.user_id = '33333333-3333-3333-3333-333333333001'
    WHERE a.family_id = current_setting('app_test.family_a_id')::uuid
      AND a.account_type = 'ASSET'
      AND a.subtype = 'CASH'
  ),
  'হাতের টাকা - রকিব|false|true',
  'create_family creates starter personal CASH wallet owned by HEAD'
);

SELECT results_eq(
  $sql$
  SELECT a.account_type::text, a.subtype::text, a.is_system, a.sort_order, a.name
  FROM public.accounts AS a
  WHERE a.family_id = current_setting('app_test.family_a_id')::uuid
    AND a.subtype IN ('SYSTEM_EQUITY', 'CATEGORY')
  ORDER BY
    CASE a.account_type
      WHEN 'EQUITY' THEN 1
      WHEN 'INCOME' THEN 2
      ELSE 3
    END,
    a.sort_order
  $sql$,
  $$VALUES
    ('EQUITY'::text, 'SYSTEM_EQUITY'::text, true, 1, 'Opening Balance Equity'::text),
    ('EQUITY'::text, 'SYSTEM_EQUITY'::text, true, 2, 'Asset Revaluation Reserve'::text),
    ('INCOME'::text, 'CATEGORY'::text, false, 1, 'বেতন (Salary)'::text),
    ('INCOME'::text, 'CATEGORY'::text, false, 2, 'ব্যবসা (Business)'::text),
    ('INCOME'::text, 'CATEGORY'::text, false, 3, 'ফ্রিল্যান্সিং ও অতিরিক্ত আয় (Side Income)'::text),
    ('INCOME'::text, 'CATEGORY'::text, false, 4, 'ভাড়া আয় (Rental Income)'::text),
    ('INCOME'::text, 'CATEGORY'::text, false, 5, 'মুনাফা ও সুদ (Profit & Return)'::text),
    ('INCOME'::text, 'CATEGORY'::text, false, 6, 'উপহার ও অন্যান্য (Gifts & Other)'::text),
    ('EXPENSE'::text, 'CATEGORY'::text, false, 1, 'বাজার ও খাবার (Groceries & Food)'::text),
    ('EXPENSE'::text, 'CATEGORY'::text, false, 2, 'বাসা ভাড়া ও ইউটিলিটি (Rent & Utilities)'::text),
    ('EXPENSE'::text, 'CATEGORY'::text, false, 3, 'শিক্ষা (Education)'::text),
    ('EXPENSE'::text, 'CATEGORY'::text, false, 4, 'চিকিৎসা ও ওষুধ (Medical & Health)'::text),
    ('EXPENSE'::text, 'CATEGORY'::text, false, 5, 'যাতায়াত ও জ্বালানি (Transport & Fuel)'::text),
    ('EXPENSE'::text, 'CATEGORY'::text, false, 6, 'পোশাক ও শপিং (Clothing & Shopping)'::text),
    ('EXPENSE'::text, 'CATEGORY'::text, false, 7, 'পরিবার ও আপ্যায়ন (Family & Guests)'::text),
    ('EXPENSE'::text, 'CATEGORY'::text, false, 8, 'মেরামত ও রক্ষণাবেক্ষণ (Maintenance)'::text),
    ('EXPENSE'::text, 'CATEGORY'::text, false, 9, 'ঋণের সুদ ও ব্যাংক চার্জ (Interest & Bank Charges)'::text),
    ('EXPENSE'::text, 'CATEGORY'::text, false, 10, 'দান ও যাকাত (Charity & Zakat)'::text),
    ('EXPENSE'::text, 'CATEGORY'::text, false, 11, 'অন্যান্য (Other)'::text)
  $$,
  'create_family seeds all exact system equity, income, and expense account names and sort orders'
);

SELECT throws_like(
  $sql$
  SELECT public.create_family('আরেকটি পরিবার', 'রকিব');
  $sql$,
  '%ALREADY_IN_FAMILY%',
  'create_family fails with ALREADY_IN_FAMILY when called again by same active user'
);

-- ---------------------------------------------------------------------------
-- 3. create_family_invite, revoke_family_invite & join_family_by_invite
-- ---------------------------------------------------------------------------

SELECT lives_ok(
  $sql$
  DO $do$
  DECLARE
    v_res jsonb;
  BEGIN
    v_res := public.create_family_invite(current_setting('app_test.family_a_id')::uuid);
    PERFORM set_config('app_test.invite_1_id', v_res->>'invite_id', true);
    PERFORM set_config('app_test.invite_1_token', v_res->>'token', true);
    PERFORM set_config('app_test.invite_1_expires_at', v_res->>'expires_at', true);
  END;
  $do$;
  $sql$,
  'create_family_invite succeeds for HEAD'
);

SELECT ok(
  (
    SELECT
      char_length(current_setting('app_test.invite_1_token')) = 64
      AND current_setting('app_test.invite_1_token') ~ '^[0-9a-f]{64}$'
      AND (current_setting('app_test.invite_1_expires_at')::timestamptz
           BETWEEN now() + interval '14 minutes 59 seconds'
               AND now() + interval '15 minutes 1 second')
      AND fi.token_hash = encode(
        extensions.digest(current_setting('app_test.invite_1_token'), 'sha256'),
        'hex'
      )
      AND fi.token_hash <> current_setting('app_test.invite_1_token')
    FROM public.family_invites AS fi
    WHERE fi.id = current_setting('app_test.invite_1_id')::uuid
  ),
  'create_family_invite sets 15-min expiry and stores only SHA-256 hash of 32-byte hex token'
);

SELECT lives_ok(
  $sql$
  DO $do$
  DECLARE
    v_res jsonb;
  BEGIN
    v_res := public.create_family_invite(current_setting('app_test.family_a_id')::uuid);
    PERFORM set_config('app_test.invite_2_id', v_res->>'invite_id', true);
    PERFORM set_config('app_test.invite_2_token', v_res->>'token', true);
    PERFORM public.revoke_family_invite((v_res->>'invite_id')::uuid);
  END;
  $do$;
  $sql$,
  'HEAD can revoke a newly created family invite'
);

SELECT ok(
  (
    SELECT fi.revoked_at IS NOT NULL
    FROM public.family_invites AS fi
    WHERE fi.id = current_setting('app_test.invite_2_id')::uuid
  ),
  'revoke_family_invite sets revoked_at on target invite'
);

SELECT throws_like(
  $sql$
  SELECT public.revoke_family_invite('99999999-9999-9999-9999-999999999999');
  $sql$,
  '%INVITE_NOT_FOUND%',
  'revoke_family_invite fails with INVITE_NOT_FOUND for nonexistent invite'
);

-- Create invite_3 and expire it as superuser to verify expiry rejection
SELECT set_config(
  'app_test.invite_3_json',
  public.create_family_invite(current_setting('app_test.family_a_id')::uuid)::text,
  true
);

RESET ROLE;
UPDATE public.family_invites
SET expires_at = now() - interval '1 second'
WHERE id = ((current_setting('app_test.invite_3_json')::jsonb)->>'invite_id')::uuid;

-- Switch to User 2 (prospective MEMBER)
SELECT set_config('request.jwt.claim.sub', '33333333-3333-3333-3333-333333333002', true);
SELECT set_config('request.jwt.claims', '{"sub":"33333333-3333-3333-3333-333333333002","role":"authenticated"}', true);
SET LOCAL ROLE authenticated;

SELECT throws_like(
  $sql$
  SELECT public.join_family_by_invite('   ', 'সুমাইয়া');
  $sql$,
  '%INVALID_INPUT%',
  'join_family_by_invite rejects blank token with INVALID_INPUT'
);

SELECT throws_like(
  $sql$
  SELECT public.join_family_by_invite(current_setting('app_test.invite_2_token'), 'সুমাইয়া');
  $sql$,
  '%INVALID_OR_EXPIRED_INVITE%',
  'join_family_by_invite fails for revoked invite token'
);

SELECT throws_like(
  $sql$
  SELECT public.join_family_by_invite(
    (current_setting('app_test.invite_3_json')::jsonb)->>'token',
    'সুমাইয়া'
  );
  $sql$,
  '%INVALID_OR_EXPIRED_INVITE%',
  'join_family_by_invite fails for expired invite token'
);

SELECT throws_like(
  $sql$
  SELECT public.join_family_by_invite('deadbeef-invalid-token', 'সুমাইয়া');
  $sql$,
  '%INVALID_OR_EXPIRED_INVITE%',
  'join_family_by_invite fails for unknown token'
);

SELECT lives_ok(
  $sql$
  SELECT set_config(
    'app_test.joined_family_id',
    public.join_family_by_invite('  ' || current_setting('app_test.invite_1_token') || '  ', 'সুমাইয়া')::text,
    true
  );
  $sql$,
  'join_family_by_invite succeeds with valid token and returns family_id'
);

SELECT is(
  current_setting('app_test.joined_family_id')::uuid,
  current_setting('app_test.family_a_id')::uuid,
  'join_family_by_invite returns the invite family_id'
);

SELECT is(
  (
    SELECT count(*)::int
    FROM public.family_members AS fm
    WHERE fm.family_id = current_setting('app_test.family_a_id')::uuid
      AND fm.user_id = '33333333-3333-3333-3333-333333333002'
      AND fm.role = 'MEMBER'
      AND fm.is_active = true
  ),
  1,
  'join_family_by_invite creates active MEMBER row for joining user'
);

SELECT is(
  (
    SELECT count(*)::int || '|' || min(a.name)
    FROM public.accounts AS a
    JOIN public.family_members AS fm ON fm.id = a.owner_member_id
    WHERE a.family_id = current_setting('app_test.family_a_id')::uuid
      AND fm.user_id = '33333333-3333-3333-3333-333333333002'
      AND a.account_type = 'ASSET'
      AND a.subtype = 'CASH'
  ),
  '1|হাতের টাকা - সুমাইয়া',
  'join_family_by_invite creates 1 starter personal CASH wallet for new MEMBER'
);

-- Capture member_a_id and member_a_cash_id for later lifecycle & reactivation assertions
SELECT set_config(
  'app_test.member_a_id',
  (
    SELECT fm.id::text
    FROM public.family_members AS fm
    WHERE fm.family_id = current_setting('app_test.family_a_id')::uuid
      AND fm.user_id = '33333333-3333-3333-3333-333333333002'
  ),
  true
);
SELECT set_config(
  'app_test.member_a_cash_id',
  (
    SELECT a.id::text
    FROM public.accounts AS a
    WHERE a.owner_member_id = current_setting('app_test.member_a_id')::uuid
      AND a.subtype = 'CASH'
  ),
  true
);

SELECT throws_like(
  $sql$
  SELECT public.create_family_invite(current_setting('app_test.family_a_id')::uuid);
  $sql$,
  '%FORBIDDEN_HEAD_ONLY%',
  'create_family_invite fails for MEMBER with FORBIDDEN_HEAD_ONLY'
);

SELECT throws_like(
  $sql$
  SELECT public.revoke_family_invite(current_setting('app_test.invite_1_id')::uuid);
  $sql$,
  '%FORBIDDEN_HEAD_ONLY%',
  'revoke_family_invite fails for MEMBER with FORBIDDEN_HEAD_ONLY'
);

-- ---------------------------------------------------------------------------
-- 4. Multi-family guard & cross-family HEAD isolation
-- ---------------------------------------------------------------------------

RESET ROLE;
SELECT set_config('request.jwt.claim.sub', '33333333-3333-3333-3333-333333333004', true);
SELECT set_config('request.jwt.claims', '{"sub":"33333333-3333-3333-3333-333333333004","role":"authenticated"}', true);
SET LOCAL ROLE authenticated;

SELECT lives_ok(
  $sql$
  SELECT set_config(
    'app_test.family_b_id',
    public.create_family('পরিবার বি', 'করিম')::text,
    true
  );
  $sql$,
  'User 4 creates separate Family B as HEAD'
);

SELECT throws_like(
  $sql$
  SELECT public.join_family_by_invite(current_setting('app_test.invite_1_token'), 'করিম');
  $sql$,
  '%ALREADY_IN_FAMILY%',
  'join_family_by_invite rejects user who already has an active family'
);

SELECT throws_like(
  $sql$
  SELECT public.create_family_invite(current_setting('app_test.family_a_id')::uuid);
  $sql$,
  '%FORBIDDEN_HEAD_ONLY%',
  'HEAD of Family B cannot create invite for Family A'
);

SELECT throws_like(
  $sql$
  SELECT public.remove_family_member(current_setting('app_test.member_a_id')::uuid);
  $sql$,
  '%FORBIDDEN_HEAD_ONLY%',
  'HEAD of Family B cannot remove member of Family A'
);

-- Test CANNOT_REMOVE_HEAD using a second HEAD fixture in Family B
RESET ROLE;
INSERT INTO public.family_members (id, family_id, user_id, display_name, role, is_active)
VALUES (
  '33333333-3333-3333-3333-333333333103',
  current_setting('app_test.family_b_id')::uuid,
  '33333333-3333-3333-3333-333333333003',
  'Co-Head B',
  'HEAD',
  true
);

SET LOCAL ROLE authenticated;
SELECT throws_like(
  $sql$
  SELECT public.remove_family_member('33333333-3333-3333-3333-333333333103');
  $sql$,
  '%CANNOT_REMOVE_HEAD%',
  'remove_family_member prevents removing another HEAD'
);

-- ---------------------------------------------------------------------------
-- 5. remove_family_member & Review Focus #4 Re-join Reactivation
-- ---------------------------------------------------------------------------

-- Switch to User 2 (MEMBER) to verify FORBIDDEN_HEAD_ONLY on remove_family_member
RESET ROLE;
SELECT set_config('request.jwt.claim.sub', '33333333-3333-3333-3333-333333333002', true);
SELECT set_config('request.jwt.claims', '{"sub":"33333333-3333-3333-3333-333333333002","role":"authenticated"}', true);
SET LOCAL ROLE authenticated;

SELECT throws_like(
  $sql$
  SELECT public.remove_family_member(current_setting('app_test.member_a_id')::uuid);
  $sql$,
  '%FORBIDDEN_HEAD_ONLY%',
  'MEMBER cannot call remove_family_member'
);

-- Seed a 50000 paisa opening balance into Member A's Cash wallet as superuser
RESET ROLE;
DO $do$
DECLARE
  v_family_id uuid := current_setting('app_test.family_a_id')::uuid;
  v_head_id   uuid;
  v_member_id uuid := current_setting('app_test.member_a_id')::uuid;
  v_cash_id   uuid := current_setting('app_test.member_a_cash_id')::uuid;
  v_equity_id uuid;
  v_entry_id  uuid;
BEGIN
  SELECT id INTO v_head_id
  FROM public.family_members
  WHERE family_id = v_family_id AND role = 'HEAD';

  SELECT id INTO v_equity_id
  FROM public.accounts
  WHERE family_id = v_family_id AND name = 'Opening Balance Equity';

  INSERT INTO public.journal_entries (
    family_id, client_tx_id, entry_date, tx_kind, description, created_by_member_id, attributed_member_id
  ) VALUES (
    v_family_id,
    '33333333-3333-3333-3333-333333333901',
    DATE '2026-12-03',
    'OPENING_BALANCE',
    'Member A starter cash balance',
    v_head_id,
    v_member_id
  )
  RETURNING id INTO v_entry_id;

  INSERT INTO public.journal_lines (journal_entry_id, account_id, debit_paisa, credit_paisa)
  VALUES
    (v_entry_id, v_cash_id, 50000, 0),
    (v_entry_id, v_equity_id, 0, 50000);
END;
$do$;

-- Switch to User 1 (HEAD of Family A)
SELECT set_config('request.jwt.claim.sub', '33333333-3333-3333-3333-333333333001', true);
SELECT set_config('request.jwt.claims', '{"sub":"33333333-3333-3333-3333-333333333001","role":"authenticated"}', true);
SET LOCAL ROLE authenticated;

SELECT set_config(
  'app_test.head_a_id',
  (
    SELECT fm.id::text
    FROM public.family_members AS fm
    WHERE fm.family_id = current_setting('app_test.family_a_id')::uuid
      AND fm.user_id = '33333333-3333-3333-3333-333333333001'
  ),
  true
);

SELECT throws_like(
  $sql$
  SELECT public.remove_family_member('88888888-8888-8888-8888-888888888888');
  $sql$,
  '%MEMBER_NOT_FOUND%',
  'remove_family_member fails with MEMBER_NOT_FOUND for unknown member id'
);

SELECT throws_like(
  $sql$
  SELECT public.remove_family_member(current_setting('app_test.head_a_id')::uuid);
  $sql$,
  '%CANNOT_REMOVE_SELF%',
  'remove_family_member prevents HEAD from removing themselves'
);

SELECT lives_ok(
  $sql$
  SELECT public.remove_family_member(current_setting('app_test.member_a_id')::uuid);
  $sql$,
  'HEAD removes active MEMBER successfully'
);

SELECT is(
  (
    SELECT
      fm.is_active::text
      || '|' || a.id::text
      || '|' || a.is_archived::text
      || '|' || COALESCE(SUM(jl.debit_paisa - jl.credit_paisa), 0)::text
    FROM public.family_members AS fm
    JOIN public.accounts AS a ON a.owner_member_id = fm.id AND a.subtype = 'CASH'
    LEFT JOIN public.journal_lines AS jl ON jl.account_id = a.id
    WHERE fm.id = current_setting('app_test.member_a_id')::uuid
    GROUP BY fm.is_active, a.id, a.is_archived
  ),
  'false|' || current_setting('app_test.member_a_cash_id') || '|false|50000',
  'remove_family_member sets is_active = false while keeping Cash wallet and 50000 balance intact'
);

-- Verify removed user immediately loses RLS visibility
RESET ROLE;
SELECT set_config('request.jwt.claim.sub', '33333333-3333-3333-3333-333333333002', true);
SELECT set_config('request.jwt.claims', '{"sub":"33333333-3333-3333-3333-333333333002","role":"authenticated"}', true);
SET LOCAL ROLE authenticated;

SELECT is(
  (SELECT count(*)::int FROM public.families WHERE id = current_setting('app_test.family_a_id')::uuid),
  0,
  'Removed member immediately loses SELECT visibility on family via RLS'
);

-- HEAD creates a fresh invite_4 and removed user scans it to re-join
RESET ROLE;
SELECT set_config('request.jwt.claim.sub', '33333333-3333-3333-3333-333333333001', true);
SELECT set_config('request.jwt.claims', '{"sub":"33333333-3333-3333-3333-333333333001","role":"authenticated"}', true);
SET LOCAL ROLE authenticated;

SELECT set_config(
  'app_test.invite_4_token',
  public.create_family_invite(current_setting('app_test.family_a_id')::uuid)->>'token',
  true
);

RESET ROLE;
SELECT set_config('request.jwt.claim.sub', '33333333-3333-3333-3333-333333333002', true);
SELECT set_config('request.jwt.claims', '{"sub":"33333333-3333-3333-3333-333333333002","role":"authenticated"}', true);
SET LOCAL ROLE authenticated;

SELECT lives_ok(
  $sql$
  SELECT public.join_family_by_invite(
    current_setting('app_test.invite_4_token'),
    'সুমাইয়া আপডেটেড'
  );
  $sql$,
  'Removed user can re-join same family by scanning a fresh invite'
);

SELECT is(
  (
    SELECT
      count(*)::int
      || '|' || min(fm.id::text)
      || '|' || bool_and(fm.is_active)::text
      || '|' || min(fm.role::text)
      || '|' || min(fm.display_name)
    FROM public.family_members AS fm
    WHERE fm.family_id = current_setting('app_test.family_a_id')::uuid
      AND fm.user_id = '33333333-3333-3333-3333-333333333002'
  ),
  '1|' || current_setting('app_test.member_a_id') || '|true|MEMBER|সুমাইয়া আপডেটেড',
  'Re-joining reactivates exact original family_members.id with updated display_name and no duplicate row'
);

SELECT is(
  (
    SELECT count(*)::int || '|' || min(a.id::text)
    FROM public.accounts AS a
    WHERE a.family_id = current_setting('app_test.family_a_id')::uuid
      AND a.owner_member_id = current_setting('app_test.member_a_id')::uuid
      AND a.subtype = 'CASH'
  ),
  '1|' || current_setting('app_test.member_a_cash_id'),
  'Re-joining keeps exact original single CASH wallet without creating a duplicate'
);

-- Archived-wallet reactivation branch: remove again, archive CASH wallet, then re-join
RESET ROLE;
SELECT set_config('request.jwt.claim.sub', '33333333-3333-3333-3333-333333333001', true);
SELECT set_config('request.jwt.claims', '{"sub":"33333333-3333-3333-3333-333333333001","role":"authenticated"}', true);
SET LOCAL ROLE authenticated;

SELECT public.remove_family_member(current_setting('app_test.member_a_id')::uuid);

RESET ROLE;
UPDATE public.accounts
SET is_archived = true
WHERE id = current_setting('app_test.member_a_cash_id')::uuid;

SELECT set_config('request.jwt.claim.sub', '33333333-3333-3333-3333-333333333002', true);
SELECT set_config('request.jwt.claims', '{"sub":"33333333-3333-3333-3333-333333333002","role":"authenticated"}', true);
SET LOCAL ROLE authenticated;

SELECT lives_ok(
  $sql$
  SELECT public.join_family_by_invite(current_setting('app_test.invite_4_token'), 'সুমাইয়া');
  $sql$,
  'Removed user with archived CASH wallet can re-join via fresh invite'
);

SELECT is(
  (
    SELECT count(*)::int || '|' || min(a.id::text) || '|' || bool_and(NOT a.is_archived)::text
    FROM public.accounts AS a
    WHERE a.family_id = current_setting('app_test.family_a_id')::uuid
      AND a.owner_member_id = current_setting('app_test.member_a_id')::uuid
      AND a.subtype = 'CASH'
  ),
  '1|' || current_setting('app_test.member_a_cash_id') || '|true',
  'Re-joining when existing CASH wallet was archived unarchives it without creating a duplicate'
);

-- Missing-wallet reactivation branch: User 3 (inactive historical row in Family B with 0 CASH wallets)
RESET ROLE;
UPDATE public.family_members
SET is_active = false
WHERE id = '33333333-3333-3333-3333-333333333103';

SELECT set_config('request.jwt.claim.sub', '33333333-3333-3333-3333-333333333004', true);
SELECT set_config('request.jwt.claims', '{"sub":"33333333-3333-3333-3333-333333333004","role":"authenticated"}', true);
SET LOCAL ROLE authenticated;

SELECT set_config(
  'app_test.invite_b_token',
  public.create_family_invite(current_setting('app_test.family_b_id')::uuid)->>'token',
  true
);

RESET ROLE;
SELECT set_config('request.jwt.claim.sub', '33333333-3333-3333-3333-333333333003', true);
SELECT set_config('request.jwt.claims', '{"sub":"33333333-3333-3333-3333-333333333003","role":"authenticated"}', true);
SET LOCAL ROLE authenticated;

SELECT is(
  public.join_family_by_invite(current_setting('app_test.invite_b_token'), 'সদস্য ৩'),
  current_setting('app_test.family_b_id')::uuid,
  'Re-joining user whose existing CASH wallet was missing succeeds for Family B'
);

SELECT is(
  (
    SELECT
      fm.id::text
      || '|' || fm.role::text
      || '|' || fm.is_active::text
      || '|' || count(a.id)::int::text
      || '|' || COALESCE(min(a.name), '')
    FROM public.family_members AS fm
    LEFT JOIN public.accounts AS a
      ON a.owner_member_id = fm.id
     AND a.subtype = 'CASH'
    WHERE fm.id = '33333333-3333-3333-3333-333333333103'
    GROUP BY fm.id, fm.role, fm.is_active
  ),
  '33333333-3333-3333-3333-333333333103|MEMBER|true|1|হাতের টাকা - সদস্য ৩',
  'Re-joining with missing CASH wallet reactivates row as MEMBER and creates 1 starter CASH wallet'
);

-- Switch back to User 2 (active MEMBER of Family A) before Section 6
RESET ROLE;
SELECT set_config('request.jwt.claim.sub', '33333333-3333-3333-3333-333333333002', true);
SELECT set_config('request.jwt.claims', '{"sub":"33333333-3333-3333-3333-333333333002","role":"authenticated"}', true);
SET LOCAL ROLE authenticated;

-- ---------------------------------------------------------------------------
-- 6. update_family_settings
-- ---------------------------------------------------------------------------

-- User 2 is currently active MEMBER of Family A
SELECT throws_like(
  $sql$
  SELECT public.update_family_settings(current_setting('app_test.family_a_id')::uuid, 'হ্যাকড', 'USD', '$');
  $sql$,
  '%FORBIDDEN_HEAD_ONLY%',
  'update_family_settings fails for MEMBER with FORBIDDEN_HEAD_ONLY'
);

-- Switch to User 1 (HEAD of Family A)
RESET ROLE;
SELECT set_config('request.jwt.claim.sub', '33333333-3333-3333-3333-333333333001', true);
SELECT set_config('request.jwt.claims', '{"sub":"33333333-3333-3333-3333-333333333001","role":"authenticated"}', true);
SET LOCAL ROLE authenticated;

SELECT throws_like(
  $sql$
  SELECT public.update_family_settings(current_setting('app_test.family_a_id')::uuid, '   ', 'USD', '$');
  $sql$,
  '%INVALID_INPUT%',
  'update_family_settings rejects blank family name with INVALID_INPUT'
);

SELECT lives_ok(
  $sql$
  SELECT public.update_family_settings(
    current_setting('app_test.family_a_id')::uuid,
    'রহমান ও পরিবার',
    'USD',
    '$'
  );
  $sql$,
  'update_family_settings succeeds for active HEAD'
);

SELECT results_eq(
  $sql$
  SELECT f.name, f.currency_code, f.currency_symbol
  FROM public.families AS f
  WHERE f.id = current_setting('app_test.family_a_id')::uuid
  $sql$,
  $$VALUES ('রহমান ও পরিবার'::text, 'USD'::text, '$'::text)$$,
  'update_family_settings updates name, currency_code, and currency_symbol'
);

RESET ROLE;

SELECT * FROM finish();
ROLLBACK;
