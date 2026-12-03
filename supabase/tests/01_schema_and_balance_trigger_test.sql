BEGIN;

CREATE EXTENSION IF NOT EXISTS pgtap WITH SCHEMA extensions;
SET LOCAL search_path TO public, extensions;

SELECT plan(16);

-- ---------------------------------------------------------------------------
-- 1. All 7 tables exist with RLS enabled (relrowsecurity = true)
-- ---------------------------------------------------------------------------

SELECT results_eq(
  $sql$
  SELECT c.relname::text
  FROM pg_class AS c
  JOIN pg_namespace AS n ON n.oid = c.relnamespace
  WHERE n.nspname = 'public'
    AND c.relkind = 'r'
    AND c.relrowsecurity = true
    AND c.relname IN (
      'families',
      'family_members',
      'family_invites',
      'accounts',
      'journal_entries',
      'journal_lines',
      'monthly_locks'
    )
  ORDER BY c.relname
  $sql$,
  $$VALUES
    ('accounts'::text),
    ('families'::text),
    ('family_invites'::text),
    ('family_members'::text),
    ('journal_entries'::text),
    ('journal_lines'::text),
    ('monthly_locks'::text)
  $$,
  'All 7 core tables exist with RLS enabled (relrowsecurity = true)'
);

SELECT is(
  (
    SELECT count(*)::int
    FROM pg_type AS t
    JOIN pg_namespace AS n ON n.oid = t.typnamespace
    WHERE n.nspname = 'public'
      AND t.typtype = 'e'
      AND t.typname IN (
        'member_role',
        'account_type',
        'account_subtype',
        'tx_kind',
        'transfer_subtype',
        'entry_status'
      )
  ),
  6,
  'All 6 domain enum types exist in public schema'
);

SELECT is(
  (
    SELECT count(*)::int
    FROM pg_policies
    WHERE schemaname = 'public'
      AND tablename IN (
        'families',
        'family_members',
        'family_invites',
        'accounts',
        'journal_entries',
        'journal_lines',
        'monthly_locks'
      )
      AND cmd IN ('INSERT', 'UPDATE', 'DELETE')
  ),
  0,
  'Zero direct INSERT/UPDATE/DELETE RLS policies exist on all 7 tables'
);

-- ---------------------------------------------------------------------------
-- Fixture setup for constraint, trigger, and RLS tests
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
    '11111111-1111-1111-1111-111111111091',
    '00000000-0000-0000-0000-000000000000',
    'authenticated',
    'authenticated',
    'head-schema-test@example.com',
    '',
    now(),
    '{"provider":"email","providers":["email"]}'::jsonb,
    '{}'::jsonb,
    now(),
    now()
  ),
  (
    '22222222-2222-2222-2222-222222222092',
    '00000000-0000-0000-0000-000000000000',
    'authenticated',
    'authenticated',
    'outsider-schema-test@example.com',
    '',
    now(),
    '{"provider":"email","providers":["email"]}'::jsonb,
    '{}'::jsonb,
    now(),
    now()
  );

INSERT INTO public.families (id, name, created_by)
VALUES
  ('11111111-1111-1111-1111-111111111001', 'Schema Test Family A', '11111111-1111-1111-1111-111111111091'),
  ('22222222-2222-2222-2222-222222222002', 'Schema Test Family B', '22222222-2222-2222-2222-222222222092');

INSERT INTO public.family_members (id, family_id, user_id, display_name, role, is_active)
VALUES
  ('11111111-1111-1111-1111-111111111011', '11111111-1111-1111-1111-111111111001', '11111111-1111-1111-1111-111111111091', 'Head User', 'HEAD', true);

INSERT INTO public.accounts (id, family_id, name, account_type, subtype, owner_member_id)
VALUES
  ('11111111-1111-1111-1111-111111111021', '11111111-1111-1111-1111-111111111001', 'Head Cash', 'ASSET', 'CASH', '11111111-1111-1111-1111-111111111011'),
  ('11111111-1111-1111-1111-111111111022', '11111111-1111-1111-1111-111111111001', 'Salary', 'INCOME', 'CATEGORY', NULL);

-- ---------------------------------------------------------------------------
-- Schema integrity guards: account type/subtype & single active family
-- ---------------------------------------------------------------------------

SELECT throws_ok(
  $sql$
  INSERT INTO public.accounts (family_id, name, account_type, subtype)
  VALUES ('11111111-1111-1111-1111-111111111001', 'Invalid Pair', 'ASSET', 'LOAN');
  $sql$,
  '23514',
  NULL,
  'accounts rejects invalid account_type/subtype pairing (ASSET + LOAN)'
);

SELECT throws_ok(
  $sql$
  INSERT INTO public.family_members (family_id, user_id, display_name, role, is_active)
  VALUES ('22222222-2222-2222-2222-222222222002', '11111111-1111-1111-1111-111111111091', 'Second Active Family', 'MEMBER', true);
  $sql$,
  '23505',
  NULL,
  'family_members_one_active_family_per_user prevents a second active family for the same user'
);

SELECT lives_ok(
  $sql$
  INSERT INTO public.family_members (family_id, user_id, display_name, role, is_active)
  VALUES ('22222222-2222-2222-2222-222222222002', '11111111-1111-1111-1111-111111111091', 'Inactive Past Family', 'MEMBER', false);
  $sql$,
  'family_members allows inactive historical membership alongside one active family'
);

-- ---------------------------------------------------------------------------
-- 2. Unbalanced journal entry raises UNBALANCED_JOURNAL_ENTRY via SET CONSTRAINTS ALL IMMEDIATE
-- ---------------------------------------------------------------------------

SELECT throws_ok(
  $sql$
  DO $do$
  BEGIN
    INSERT INTO public.journal_entries (
      id, family_id, client_tx_id, entry_date, tx_kind, description, created_by_member_id, attributed_member_id
    ) VALUES (
      '11111111-1111-1111-1111-111111111101',
      '11111111-1111-1111-1111-111111111001',
      '11111111-1111-1111-1111-111111111201',
      DATE '2026-12-03',
      'INCOME',
      'Unbalanced entry',
      '11111111-1111-1111-1111-111111111011',
      '11111111-1111-1111-1111-111111111011'
    );
    INSERT INTO public.journal_lines (journal_entry_id, account_id, debit_paisa, credit_paisa)
    VALUES
      ('11111111-1111-1111-1111-111111111101', '11111111-1111-1111-1111-111111111021', 10000, 0),
      ('11111111-1111-1111-1111-111111111101', '11111111-1111-1111-1111-111111111022', 0, 9000);
    SET CONSTRAINTS ALL IMMEDIATE;
  END;
  $do$;
  $sql$,
  '23514',
  NULL,
  'Inserting unbalanced journal entry (debit 10000, credit 9000) raises check_violation (23514)'
);

SELECT throws_like(
  $sql$
  DO $do$
  BEGIN
    INSERT INTO public.journal_entries (
      id, family_id, client_tx_id, entry_date, tx_kind, description, created_by_member_id, attributed_member_id
    ) VALUES (
      '11111111-1111-1111-1111-111111111109',
      '11111111-1111-1111-1111-111111111001',
      '11111111-1111-1111-1111-111111111209',
      DATE '2026-12-03',
      'INCOME',
      'Unbalanced entry message check',
      '11111111-1111-1111-1111-111111111011',
      '11111111-1111-1111-1111-111111111011'
    );
    INSERT INTO public.journal_lines (journal_entry_id, account_id, debit_paisa, credit_paisa)
    VALUES
      ('11111111-1111-1111-1111-111111111109', '11111111-1111-1111-1111-111111111021', 10000, 0),
      ('11111111-1111-1111-1111-111111111109', '11111111-1111-1111-1111-111111111022', 0, 9000);
    SET CONSTRAINTS ALL IMMEDIATE;
  END;
  $do$;
  $sql$,
  '%UNBALANCED_JOURNAL_ENTRY%',
  'Unbalanced journal entry exception message contains UNBALANCED_JOURNAL_ENTRY'
);

-- ---------------------------------------------------------------------------
-- 3. Balanced journal entry (debit 10000, credit 10000) succeeds
-- ---------------------------------------------------------------------------

SELECT lives_ok(
  $sql$
  DO $do$
  BEGIN
    INSERT INTO public.journal_entries (
      id, family_id, client_tx_id, entry_date, tx_kind, description, created_by_member_id, attributed_member_id
    ) VALUES (
      '11111111-1111-1111-1111-111111111102',
      '11111111-1111-1111-1111-111111111001',
      '11111111-1111-1111-1111-111111111202',
      DATE '2026-12-03',
      'INCOME',
      'Balanced entry',
      '11111111-1111-1111-1111-111111111011',
      '11111111-1111-1111-1111-111111111011'
    );
    INSERT INTO public.journal_lines (journal_entry_id, account_id, debit_paisa, credit_paisa)
    VALUES
      ('11111111-1111-1111-1111-111111111102', '11111111-1111-1111-1111-111111111021', 10000, 0),
      ('11111111-1111-1111-1111-111111111102', '11111111-1111-1111-1111-111111111022', 0, 10000);
    SET CONSTRAINTS ALL IMMEDIATE;
    SET CONSTRAINTS ALL DEFERRED;
  END;
  $do$;
  $sql$,
  'Inserting balanced journal entry (debit 10000, credit 10000) succeeds'
);

-- ---------------------------------------------------------------------------
-- 4. journal_lines row with both debit_paisa > 0 and credit_paisa > 0 fails CHECK
-- ---------------------------------------------------------------------------

SELECT throws_ok(
  $sql$
  INSERT INTO public.journal_lines (journal_entry_id, account_id, debit_paisa, credit_paisa)
  VALUES (
    '11111111-1111-1111-1111-111111111102',
    '11111111-1111-1111-1111-111111111021',
    500,
    500
  );
  $sql$,
  '23514',
  NULL,
  'Inserting journal_lines row with both debit_paisa > 0 and credit_paisa > 0 fails CHECK constraint'
);

-- Deleting a single line from an existing balanced entry raises UNBALANCED_JOURNAL_ENTRY
SELECT throws_ok(
  $sql$
  DO $do$
  BEGIN
    DELETE FROM public.journal_lines
    WHERE journal_entry_id = '11111111-1111-1111-1111-111111111102'
      AND credit_paisa = 10000;
    SET CONSTRAINTS ALL IMMEDIATE;
  END;
  $do$;
  $sql$,
  '23514',
  NULL,
  'Deleting one side of a balanced entry raises check_violation (23514)'
);

-- Cascade delete of parent journal_entries row skips trigger cleanly
SELECT lives_ok(
  $sql$
  DO $do$
  BEGIN
    INSERT INTO public.journal_entries (
      id, family_id, client_tx_id, entry_date, tx_kind, description, created_by_member_id, attributed_member_id
    ) VALUES (
      '11111111-1111-1111-1111-111111111103',
      '11111111-1111-1111-1111-111111111001',
      '11111111-1111-1111-1111-111111111203',
      DATE '2026-12-03',
      'INCOME',
      'Cascade delete test entry',
      '11111111-1111-1111-1111-111111111011',
      '11111111-1111-1111-1111-111111111011'
    );
    INSERT INTO public.journal_lines (journal_entry_id, account_id, debit_paisa, credit_paisa)
    VALUES
      ('11111111-1111-1111-1111-111111111103', '11111111-1111-1111-1111-111111111021', 5000, 0),
      ('11111111-1111-1111-1111-111111111103', '11111111-1111-1111-1111-111111111022', 0, 5000);
    DELETE FROM public.journal_entries WHERE id = '11111111-1111-1111-1111-111111111103';
    SET CONSTRAINTS ALL IMMEDIATE;
    SET CONSTRAINTS ALL DEFERRED;
  END;
  $do$;
  $sql$,
  'Cascade delete of parent journal_entries row skips balance trigger cleanly'
);

-- ---------------------------------------------------------------------------
-- 5. Direct authenticated client INSERT into journal_entries fails RLS check
-- ---------------------------------------------------------------------------

SELECT set_config('request.jwt.claim.sub', '11111111-1111-1111-1111-111111111091', true);
SELECT set_config('request.jwt.claims', '{"sub":"11111111-1111-1111-1111-111111111091","role":"authenticated"}', true);
SET LOCAL ROLE authenticated;

SELECT is(
  (SELECT count(*)::int FROM public.journal_entries WHERE family_id = '11111111-1111-1111-1111-111111111001'),
  1,
  'Active authenticated family member can SELECT family journal_entries'
);

SELECT throws_ok(
  $sql$
  INSERT INTO public.journal_entries (
    family_id, client_tx_id, entry_date, tx_kind, description, created_by_member_id, attributed_member_id
  ) VALUES (
    '11111111-1111-1111-1111-111111111001',
    '11111111-1111-1111-1111-111111111299',
    DATE '2026-12-03',
    'EXPENSE',
    'Direct client insert blocked by RLS',
    '11111111-1111-1111-1111-111111111011',
    '11111111-1111-1111-1111-111111111011'
  );
  $sql$,
  '42501',
  NULL,
  'Direct authenticated client INSERT into journal_entries fails RLS check (42501)'
);

SELECT throws_like(
  $sql$
  INSERT INTO public.journal_entries (
    family_id, client_tx_id, entry_date, tx_kind, description, created_by_member_id, attributed_member_id
  ) VALUES (
    '11111111-1111-1111-1111-111111111001',
    '11111111-1111-1111-1111-111111111298',
    DATE '2026-12-03',
    'EXPENSE',
    'Direct client insert blocked by RLS message check',
    '11111111-1111-1111-1111-111111111011',
    '11111111-1111-1111-1111-111111111011'
  );
  $sql$,
  '%row-level security policy%',
  'Direct authenticated client INSERT failure mentions row-level security policy'
);

RESET ROLE;

SELECT set_config('request.jwt.claim.sub', '22222222-2222-2222-2222-222222222092', true);
SELECT set_config('request.jwt.claims', '{"sub":"22222222-2222-2222-2222-222222222092","role":"authenticated"}', true);
SET LOCAL ROLE authenticated;

SELECT is(
  (SELECT count(*)::int FROM public.journal_entries WHERE family_id = '11111111-1111-1111-1111-111111111001'),
  0,
  'Authenticated non-member cannot SELECT another family journal_entries'
);

RESET ROLE;

SELECT * FROM finish();
ROLLBACK;
