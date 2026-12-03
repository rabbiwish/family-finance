# Family Finance & Double-Entry Accounting App Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use `superpowers:subagent-driven-development` (recommended) or `superpowers:executing-plans` to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build a clean, Android-first (iOS-ready) personal family finance and double-entry accounting Flutter app backed by Supabase PostgreSQL with QR member onboarding, zero double-calculation guarantees, dynamic fintech charts, and monthly cumulative Bengali/English PDF reports.

**Architecture:** Supabase PostgreSQL acts as the authoritative double-entry ledger: all financial mutations run exclusively inside `SECURITY DEFINER` PostgreSQL RPCs guarded by Row-Level Security (RLS), role/account ownership checks, sequential month-locks, idempotency keys, and a `DEFERRABLE` trigger enforcing `SUM(debit_paisa) == SUM(credit_paisa)`. The Flutter app uses feature-first Riverpod + GoRouter modules, a light lavender-white fintech UI (`fl_chart` interactive donut & spline charts, raised center `+` Quick Entry modal sheet), and on-device `Printing.convertHtml` (Android Chromium WebView + HarfBuzz) for crisp Bengali conjunct PDF generation.

**Tech Stack:** Flutter 3.x (Dart 3.x), `flutter_riverpod`, `go_router`, `supabase_flutter`, `google_sign_in`, `fl_chart`, `mobile_scanner`, `qr_flutter`, `printing`, `share_plus`, `shared_preferences`, `uuid`, Supabase CLI (PostgreSQL 15+, pgTAP).

**Spec:** [family-finance-design.md](file:///C:/Users/rokib/.gemini/antigravity/brain/df039fed-cd7d-401a-9daf-8326cb24faf4/family-finance-design.md)

---

## Global Constraints

- **Platform & Target:** Android-first signed `.apk` (Flutter Material 3), keeping code iOS-compatible without platform-only hacks.
- **Currency & Precision:** All monetary values stored as `BIGINT` integer paisa (`৳150.50 = 15050`); default currency `BDT` (`৳`), configurable in family settings; zero floating-point math for money.
- **Accounting Integrity:** Every posted `journal_entry` MUST satisfy `SUM(debit_paisa) = SUM(credit_paisa) > 0`; `Assets = Liabilities + Opening Equity + Revaluation Reserve + (Income − Expense)`; no hard deletes on posted entries (use `VOIDED` + optional `replaces_entry_id`).
- **Role & Account Boundaries:** Open Family View (`SELECT` for all active family members); `MEMBER` may only post `INCOME`, `EXPENSE`, `MEMBER_TRANSFER`, and `SELF_TRANSFER` sourced from their own (`owner_member_id = member.id`) or joint (`owner_member_id IS NULL`) liquid (`CASH`/`BANK`/`MFS`) accounts, and may self-edit/void own entries only within **24 hours** when unlocked; `HEAD` owns categories, non-liquid accounts (`SAVINGS`/`FIXED_ASSET`), `LOAN`/`CREDIT_CARD` entries, asset revaluation, QR invites, member removal, cross-member edits (preserving original `attributed_member_id`), and sequential month locks.
- **QR Onboarding:** Invite tokens expire in **15 minutes**, are stored hashed (`token_hash`), and are revocable; each user belongs to at most **1 active family** (`v1`).
- **UX Safeguards:** Soft confirmation warnings (not hard blocks) for temporary negative balances and 5-minute soft duplicates (same member, amount, category, date).
- **PDF Engine:** On-device `Printing.convertHtml` using bundled `NotoSansBengali` + `Inter` fonts (`@font-face`) so Bengali conjuncts (`যুক্তাক্ষর`) and `৳` never break; zero external PDF server.
- **Visual System:** Canvas `#F6F7FB` → `#EEF1FA`, elevated `#FFFFFF` cards (`20px–24px` radius), primary indigo gradient `#4F5DF5` → `#6366F1` / `#2563EB`, emerald income `#16A34A`, coral-red expense `#EF4444`, sky/indigo transfer `#3B82F6`, dark navy `#141B2D` profile header, floating 4-tab bottom bar with raised center `+` FAB, Hero Net Worth privacy eye toggle, Bangla default UI with English toggle.

## Review Focus

1. **Cross-family `account_id` spoofing:** Passing an `account_id` from another family into `post_transaction` or `revalue_asset` MUST fail with `ACCOUNT_NOT_IN_FAMILY` before writing any rows. *(Pinned in Task 4)*
2. **Backdated write/void into a locked month:** Posting or voiding any entry with `entry_date <= max_locked_month_end` MUST fail with `MONTH_LOCKED`, and unlocking an earlier month while a later month is locked MUST fail with `NON_SEQUENTIAL_UNLOCK`. *(Pinned in Task 4)*
3. **Retried duplicate submission (`client_tx_id`):** Sending the same `(family_id, client_tx_id)` twice MUST return the existing `journal_entry_id` idempotently without creating duplicate lines or altering balances. *(Pinned in Task 4)*
4. **Removed member non-zero balance & re-join reactivation:** Removing a member with a non-zero Cash wallet MUST succeed, preserve that balance on the Balance Sheet (so `Assets = Liabilities + Equity` remains balanced), and scanning a new QR invite later with the same `user_id` MUST reactivate their existing `family_members` record & Cash wallet. *(Pinned in Task 3 & Task 5)*
5. **Zero-spend month & large Lakh/Crore Bengali formatting in PDF:** Generating a monthly report when total expense is `৳0` or amounts exceed `৳10,00,000` MUST avoid division-by-zero NaN percentages, format South Asian grouping (`৳১২,৪৫,০০০`), and list all active zero-spend categories under "কোথায় খরচ হলো না". *(Pinned in Task 1 & Task 10)*

---

## File Structure Map

```text
family_finance/
├── supabase/
│   ├── config.toml
│   ├── migrations/
│   │   ├── 202612030001_core_schema_and_rls.sql
│   │   ├── 202612030002_onboarding_rpcs.sql
│   │   ├── 202612030003_ledger_rpcs.sql
│   │   └── 202612030004_reporting_rpcs.sql
│   └── tests/
│       ├── 01_schema_and_balance_trigger_test.sql
│       ├── 02_onboarding_rpcs_test.sql
│       ├── 03_ledger_rpcs_test.sql
│       └── 04_reporting_rpcs_test.sql
├── assets/
│   └── fonts/
│       ├── NotoSansBengali-Regular.ttf
│       ├── NotoSansBengali-Bold.ttf
│       ├── Inter-Regular.ttf
│       └── Inter-Bold.ttf
├── lib/
│   ├── main.dart
│   ├── app.dart
│   ├── core/
│   │   ├── theme/app_theme.dart
│   │   ├── l10n/app_strings.dart
│   │   ├── money/paisa_formatter.dart
│   │   ├── models/accounting_models.dart
│   │   ├── supabase/supabase_client_provider.dart
│   │   └── cache/local_cache_service.dart
│   ├── features/
│   │   ├── auth/
│   │   │   ├── auth_repository.dart
│   │   │   └── login_screen.dart
│   │   ├── onboarding/
│   │   │   ├── onboarding_repository.dart
│   │   │   ├── family_setup_screen.dart
│   │   │   └── qr_scan_join_screen.dart
│   │   ├── shell/
│   │   │   └── main_shell_scaffold.dart
│   │   ├── dashboard/
│   │   │   ├── dashboard_provider.dart
│   │   │   ├── dashboard_screen.dart
│   │   │   └── widgets/
│   │   │       ├── net_worth_hero_card.dart
│   │   │       └── spending_donut_card.dart
│   │   ├── transactions/
│   │   │   ├── transactions_repository.dart
│   │   │   ├── transactions_screen.dart
│   │   │   ├── quick_entry_sheet.dart
│   │   │   └── transaction_detail_sheet.dart
│   │   ├── assets/
│   │   │   ├── assets_repository.dart
│   │   │   ├── assets_screen.dart
│   │   │   └── head_account_sheets.dart
│   │   ├── reports/
│   │   │   ├── reports_repository.dart
│   │   │   ├── reports_screen.dart
│   │   │   ├── monthly_trend_chart.dart
│   │   │   └── pdf/monthly_report_pdf_builder.dart
│   │   └── settings/
│   │       ├── settings_screen.dart
│   │       ├── qr_invite_sheet.dart
│   │       └── category_manager_screen.dart
└── test/
    ├── core/paisa_formatter_test.dart
    ├── core/accounting_models_test.dart
    ├── features/transactions/quick_entry_logic_test.dart
    ├── features/dashboard/dashboard_widget_test.dart
    ├── features/reports/monthly_report_pdf_builder_test.dart
    └── features/settings/permissions_ui_test.dart
```

---

## Tasks

### Task 1: Project Scaffold, Theme Tokens, Localization & Core Money/Accounting Domain

**Files:**
- Create: `pubspec.yaml`, `lib/core/theme/app_theme.dart`, `lib/core/l10n/app_strings.dart`, `lib/core/money/paisa_formatter.dart`, `lib/core/models/accounting_models.dart`, `lib/core/cache/local_cache_service.dart`
- Assets: `assets/fonts/NotoSansBengali-Regular.ttf`, `NotoSansBengali-Bold.ttf`, `Inter-Regular.ttf`, `Inter-Bold.ttf`
- Test: `test/core/paisa_formatter_test.dart`, `test/core/accounting_models_test.dart`

**Interfaces:**
- Consumes: None (foundation task).
- Produces:
  - `AppColors` (`canvasTop`, `canvasBottom`, `cardWhite`, `indigoStart`, `indigoEnd`, `incomeGreen`, `expenseRed`, `transferBlue`, `navyHeader`) & `AppTheme.lightTheme()`
  - `AppLocale` (`bn`, `en`) & `AppStrings.of(AppLocale)`
  - `PaisaFormatter.format(int paisa, {required String symbol, required AppLocale locale, bool showSign = false, bool hideAmount = false}) -> String`
  - `PaisaFormatter.parseToPaisa(String input) -> int?` (handles Bengali digits `০-৯`, commas, max 2 decimal places)
  - `AccountType`, `AccountSubtype`, `TxKind`, `TransferSubtype`, `MemberRole`, `FamilyAccount`, `JournalEntrySummary`, `MonthlyReportData`, `BalanceSheetSnapshot` (immutable Dart models with `fromJson`/`toJson` and `BalanceSheetSnapshot.isBalanced -> bool`)

- [ ] **Step 1: Scaffold Flutter project and configure dependencies + bundled fonts**
  Initialize Flutter project (`flutter create --org com.familyfinance --platforms android,ios family_finance`), add dependencies (`flutter_riverpod`, `go_router`, `supabase_flutter`, `google_sign_in`, `fl_chart`, `mobile_scanner`, `qr_flutter`, `printing`, `share_plus`, `shared_preferences`, `uuid`) and bundle `NotoSansBengali` + `Inter` TTF fonts in `pubspec.yaml`.

- [ ] **Step 2: Write failing tests for `PaisaFormatter` and `AccountingModels`**
  In `test/core/paisa_formatter_test.dart`:
  - `formats South Asian Lakh/Crore grouping in Bangla and English`: `124500000` paisa → `'৳১২,৪৫,০০০'` (`bn`) and `'৳12,45,000'` (`en`); `15050` → `'৳১৫০.৫০'` (`bn`).
  - `handles negative balances and hideAmount mask`: `-50000` → `'-৳৫০০'`; `hideAmount: true` → `'৳••••••'`.
  - `parses Bangla digits and rejects >2 decimals`: `'১,২৫০.৫০'` → `125050`, `'10.999'` → `null`, `'-50'` → `null`.
  - `handles zero-spend percentage safely` *(Review Focus #5)*: `safeSharePercent(0, 0)` → `0.0`.
  In `test/core/accounting_models_test.dart`:
  - `BalanceSheetSnapshot.isBalanced verifies Assets == Liabilities + Equity` and `netWorthPaisa == totalAssetsPaisa - totalLiabilitiesPaisa`.

- [ ] **Step 3: Run tests to verify failure**
  Run: `flutter test test/core/`
  Expected: FAIL (missing files/symbols).

- [ ] **Step 4: Implement `paisa_formatter.dart`, `accounting_models.dart`, `app_theme.dart`, `app_strings.dart`, `local_cache_service.dart`**
  Implement exact signatures above using pure integer arithmetic (`~/` and `% 100`) and South Asian `3,2,2` digit grouping; encode exact hex tokens from Global Constraints in `AppTheme`.

- [ ] **Step 5: Run tests to verify pass**
  Run: `flutter test test/core/`
  Expected: PASS (all unit tests green).

- [ ] **Step 6: Commit**
  `git add pubspec.yaml assets/ lib/core/ test/core/ && git commit -m "feat: scaffold Flutter app, fintech theme, paisa formatter and accounting models"`

---

### Task 2: Supabase Core Schema, RLS Policies & Deferred Double-Entry Balance Trigger

**Files:**
- Create: `supabase/config.toml`, `supabase/migrations/202612030001_core_schema_and_rls.sql`
- Test: `supabase/tests/01_schema_and_balance_trigger_test.sql`

**Interfaces:**
- Consumes: Supabase PostgreSQL 15+ (`auth.users`, `pgcrypto`).
- Produces:
  - Tables: `families`, `family_members`, `family_invites`, `accounts`, `journal_entries`, `journal_lines`, `monthly_locks` (exact columns & constraints from Spec Section 6)
  - Helper SQL function: `public.current_active_member(p_family_id uuid) returns family_members`
  - Constraint trigger: `trg_verify_journal_entry_balanced` (`DEFERRABLE INITIALLY DEFERRED` on `journal_lines`) enforcing `SUM(debit_paisa) = SUM(credit_paisa) AND SUM(debit_paisa) > 0`
  - RLS policies: Active family member `SELECT` on all family tables; **zero** direct client `INSERT`/`UPDATE`/`DELETE` policies on `journal_entries`, `journal_lines`, `monthly_locks`, `family_members`, `family_invites`.

- [ ] **Step 1: Write failing pgTAP test `01_schema_and_balance_trigger_test.sql`**
  Assert:
  1. All 7 tables exist with RLS enabled (`relrowsecurity = true`).
  2. Inserting an unbalanced journal entry (`debit 10000`, `credit 9000`) raises `UNBALANCED_JOURNAL_ENTRY` at transaction commit.
  3. Inserting a balanced journal entry (`debit 10000`, `credit 10000`) succeeds.
  4. Inserting a `journal_lines` row with both `debit_paisa > 0` and `credit_paisa > 0` fails the `CHECK` constraint.
  5. Direct authenticated client `INSERT` into `journal_entries` fails RLS check.

- [ ] **Step 2: Run Supabase DB test to verify failure**
  Run: `supabase db reset && supabase test db supabase/tests/01_schema_and_balance_trigger_test.sql`
  Expected: FAIL (tables do not exist).

- [ ] **Step 3: Implement `202612030001_core_schema_and_rls.sql`**
  Create enums, all 7 tables with exact columns, partial unique index `family_members_one_active_family_per_user` on `(user_id) WHERE is_active = true`, `UNIQUE (family_id, client_tx_id)` on `journal_entries`, deferred balance verification trigger, and strict RLS policies.

- [ ] **Step 4: Run pgTAP test to verify pass**
  Run: `supabase db reset && supabase test db supabase/tests/01_schema_and_balance_trigger_test.sql`
  Expected: PASS (all assertions ok).

- [ ] **Step 5: Commit**
  `git add supabase/ && git commit -m "feat(db): add core double-entry schema, RLS policies and deferred balance trigger"`

---

### Task 3: Supabase Onboarding, QR Invite & Member Lifecycle RPCs

**Files:**
- Create: `supabase/migrations/202612030002_onboarding_rpcs.sql`
- Test: `supabase/tests/02_onboarding_rpcs_test.sql`

**Interfaces:**
- Consumes: Task 2 schema & `current_active_member`.
- Produces (`SECURITY DEFINER` RPCs):
  - `create_family(p_name text, p_display_name text, p_currency_code text default 'BDT', p_currency_symbol text default '৳') returns uuid` (creates family, `HEAD` member, starter Cash wallet, system equity accounts `Opening Balance Equity` + `Asset Revaluation Reserve`, and all 6 default Income + 11 default Expense categories from Spec Section 4.2)
  - `create_family_invite(p_family_id uuid) returns jsonb` (`{token, expires_at}` — 15-min expiry, `HEAD`-only, stores `sha256` hash)
  - `revoke_family_invite(p_invite_id uuid) returns void` (`HEAD`-only)
  - `join_family_by_invite(p_token text, p_display_name text) returns uuid` (validates non-expired/non-revoked token, enforces single active family per user, reactivates existing inactive `family_members` record & Cash wallet if re-joining, otherwise creates `MEMBER` + Cash wallet)
  - `remove_family_member(p_member_id uuid) returns void` (`HEAD`-only, cannot remove self, sets `is_active = false` immediately while leaving accounts intact)
  - `update_family_settings(p_family_id uuid, p_name text, p_currency_code text, p_currency_symbol text) returns void` (`HEAD`-only)

- [ ] **Step 1: Write failing pgTAP test `02_onboarding_rpcs_test.sql`**
  Assert:
  1. `create_family` seeds 2 `SYSTEM_EQUITY` accounts, 6 `INCOME`, 11 `EXPENSE`, and 1 `CASH` wallet for `HEAD`; calling `create_family` again for the same user fails (`ALREADY_IN_FAMILY`).
  2. `create_family_invite` fails for `MEMBER`; succeeds for `HEAD` with `expires_at = now() + 15 min`.
  3. `join_family_by_invite` fails for expired or revoked token; succeeds for valid token and creates 1 `CASH` wallet for the new `MEMBER`.
  4. *(Review Focus #4)* `remove_family_member` deactivates member immediately without deleting their Cash wallet; scanning a fresh invite later with the same `user_id` reactivates the original `family_members.id` with the same single Cash wallet (no duplicate member or wallet).

- [ ] **Step 2: Run test to verify failure**
  Run: `supabase db reset && supabase test db supabase/tests/02_onboarding_rpcs_test.sql`
  Expected: FAIL (RPCs undefined).

- [ ] **Step 3: Implement `202612030002_onboarding_rpcs.sql`**
  Implement all 5 `SECURITY DEFINER` functions with `SET search_path = public, extensions` and explicit `auth.uid()` verification.

- [ ] **Step 4: Run test to verify pass**
  Run: `supabase db reset && supabase test db supabase/tests/02_onboarding_rpcs_test.sql`
  Expected: PASS.

- [ ] **Step 5: Commit**
  `git add supabase/ && git commit -m "feat(db): add family creation, QR invite and member lifecycle RPCs"`

---

### Task 4: Supabase Ledger Posting, Void/Replace, Asset Revaluation & Month-Lock RPCs

**Files:**
- Create: `supabase/migrations/202612030003_ledger_rpcs.sql`
- Test: `supabase/tests/03_ledger_rpcs_test.sql`

**Interfaces:**
- Consumes: Task 2 schema, Task 3 seeded accounts & members.
- Produces (`SECURITY DEFINER` RPCs):
  - `create_account(p_family_id uuid, p_name text, p_account_type account_type, p_subtype account_subtype, p_owner_member_id uuid default null, p_opening_balance_paisa bigint default 0, p_opening_date date default current_date) returns uuid` (`HEAD`-only; if `p_opening_balance_paisa > 0`, atomically posts balanced `OPENING_BALANCE` entry against `Opening Balance Equity`)
  - `update_account(p_account_id uuid, p_name text, p_is_archived boolean) returns void` (`HEAD`-only; rejects archiving `is_system = true` accounts or non-zero `ASSET`/`LIABILITY` accounts)
  - `post_transaction(p_family_id uuid, p_client_tx_id uuid, p_entry_date date, p_tx_kind tx_kind, p_amount_paisa bigint, p_from_account_id uuid, p_to_account_id uuid, p_description text default '', p_interest_paisa bigint default 0, p_interest_expense_account_id uuid default null, p_attributed_member_id uuid default null) returns uuid`
    - Handles all transaction types in Spec Section 4.3 (`INCOME`, `EXPENSE`, `TRANSFER` with auto-derived `transfer_subtype`, `LOAN_BORROW`, `LOAN_REPAYMENT` compound split principal+interest).
    - Enforces idempotency on `(family_id, client_tx_id)`, cross-family account check, `MEMBER` own/joint liquid-only guard, and sequential `monthly_locks` guard (`p_entry_date <= max_locked_month_end`).
  - `void_or_replace_transaction(p_entry_id uuid, p_new_client_tx_id uuid default null, p_replacement jsonb default null) returns uuid` (enforces 24h self-edit window for `MEMBER`, lock guard, preserves original `attributed_member_id` on replacement, atomic `VOIDED` + optional replacement insert)
  - `revalue_asset(p_account_id uuid, p_client_tx_id uuid, p_entry_date date, p_new_value_paisa bigint, p_description text default '') returns uuid` (`HEAD`-only, `SAVINGS`/`FIXED_ASSET` only, posts difference against `Asset Revaluation Reserve`)
  - `toggle_month_lock(p_family_id uuid, p_year_month text, p_lock boolean) returns void` (`HEAD`-only; enforces sequential cumulative lock/unlock)

- [ ] **Step 1: Write failing pgTAP test `03_ledger_rpcs_test.sql`**
  Assert:
  1. `MEMBER_TRANSFER` (Head Bank → Wife Cash ৳10,000) keeps family Income = 0, Expense = 0, Total Assets unchanged; Wife's subsequent ৳1,500 grocery expense yields Family Expense = ৳1,500 (zero double-counting).
  2. `LOAN_REPAYMENT` (৳9,000 principal + ৳1,000 interest) debits Liability ৳9,000, debits Interest Expense ৳1,000, credits Bank ৳10,000.
  3. `MEMBER` posting from another member's Bank or posting `LOAN_REPAYMENT`/`SAVINGS_CONTRIBUTION` fails with `FORBIDDEN_ACCOUNT_OR_TX`.
  4. `MEMBER` voiding own entry after 24h fails (`EDIT_WINDOW_EXPIRED`); `HEAD` replacing `MEMBER`'s entry preserves original `attributed_member_id`.
  5. *(Review Focus #1)* Passing an `account_id` belonging to Family B into Family A's `post_transaction` fails with `ACCOUNT_NOT_IN_FAMILY`.
  6. *(Review Focus #2)* Locking `2026-11` blocks posting/voiding on `2026-10-15` and `2026-11-30` (`MONTH_LOCKED`); locking `2026-12` then attempting to unlock `2026-11` first fails (`NON_SEQUENTIAL_UNLOCK`).
  7. *(Review Focus #3)* Re-submitting identical `client_tx_id` returns the exact same `journal_entry_id` and creates 0 additional `journal_lines`.
  8. `revalue_asset` updates Gold from ৳80,000 to ৳95,000 via `Asset Revaluation Reserve`, leaving monthly Income = 0 and increasing Net Worth by ৳15,000.

- [ ] **Step 2: Run test to verify failure**
  Run: `supabase db reset && supabase test db supabase/tests/03_ledger_rpcs_test.sql`
  Expected: FAIL.

- [ ] **Step 3: Implement `202612030003_ledger_rpcs.sql`**
  Implement all 5 RPCs cleanly, deriving `transfer_subtype` from source/target account subtypes and `owner_member_id`, and enforcing all guards in a single atomic PL/pgSQL transaction.

- [ ] **Step 4: Run test to verify pass**
  Run: `supabase db reset && supabase test db supabase/tests/03_ledger_rpcs_test.sql`
  Expected: PASS.

- [ ] **Step 5: Commit**
  `git add supabase/ && git commit -m "feat(db): add double-entry ledger, void/replace, revaluation and month-lock RPCs"`

---

### Task 5: Supabase Dashboard Summary & Monthly Cumulative Report RPCs

**Files:**
- Create: `supabase/migrations/202612030004_reporting_rpcs.sql`
- Test: `supabase/tests/04_reporting_rpcs_test.sql`

**Interfaces:**
- Consumes: Task 2–4 schema & ledger RPCs.
- Produces (`SECURITY DEFINER` read RPCs):
  - `get_dashboard_summary(p_family_id uuid, p_year_month text) returns jsonb`: `{net_worth_paisa, prev_month_net_worth_paisa, total_assets_paisa, total_liabilities_paisa, month_income_paisa, month_expense_paisa, month_surplus_paisa, accounts: [...], spending_by_category: [...], recent_entries: [...]}`
  - `get_monthly_report(p_family_id uuid, p_year_month text) returns jsonb`: `{year_month, is_locked, month_income_paisa, month_expense_paisa, month_surplus_paisa, prev_net_worth_paisa, end_total_assets_paisa, end_total_liabilities_paisa, end_total_equity_paisa, end_net_worth_paisa, is_balanced, income_by_category: [...], spent_expense_categories: [...], unspent_expense_categories: [...], member_summary: [{member_id, display_name, is_active, income_paisa, expense_paisa, internal_transfer_sent_paisa, internal_transfer_received_paisa}], balance_sheet_accounts: [...], six_month_trend: [...]}`

- [ ] **Step 1: Write failing pgTAP test `04_reporting_rpcs_test.sql`**
  Assert:
  1. `VOIDED` entries are completely excluded from all totals.
  2. `unspent_expense_categories` returns every active `EXPENSE` account with `0` spend in `p_year_month`, and `spent_expense_categories` is sorted descending by amount.
  3. `member_summary` attributes `HEAD`-edited entries to original `attributed_member_id` and keeps `MEMBER_TRANSFER` strictly in transfer columns (never inflating `income_paisa` or `expense_paisa`).
  4. *(Review Focus #4)* Removed member with ৳5,000 Cash still appears in `balance_sheet_accounts` with `owner_is_active = false`, and `is_balanced` is `true` (`end_total_assets_paisa = end_total_liabilities_paisa + end_total_equity_paisa`).

- [ ] **Step 2: Run test to verify failure**
  Run: `supabase db reset && supabase test db supabase/tests/04_reporting_rpcs_test.sql`
  Expected: FAIL.

- [ ] **Step 3: Implement `202612030004_reporting_rpcs.sql`**
  Compute cumulative Balance Sheet as of `month_end_date` (`entry_date <= month_end_date AND status = 'POSTED'`) and monthly P&L strictly within `[month_start, month_end]`; compute 6-month trend series for the spline chart.

- [ ] **Step 4: Run test to verify pass**
  Run: `supabase db reset && supabase test db supabase/tests/04_reporting_rpcs_test.sql`
  Expected: PASS.

- [ ] **Step 5: Commit**
  `git add supabase/ && git commit -m "feat(db): add dashboard summary and monthly cumulative report RPCs"`

---

### Task 6: Flutter Auth, Family Setup & QR Onboarding Flow

**Files:**
- Create: `lib/core/supabase/supabase_client_provider.dart`, `lib/features/auth/auth_repository.dart`, `lib/features/auth/login_screen.dart`, `lib/features/onboarding/onboarding_repository.dart`, `lib/features/onboarding/family_setup_screen.dart`, `lib/features/onboarding/qr_scan_join_screen.dart`, `lib/app.dart`, `lib/main.dart`
- Modify: `android/app/src/main/AndroidManifest.xml` (Camera permission for QR scanner)
- Test: `test/features/onboarding/onboarding_routing_test.dart`

**Interfaces:**
- Consumes: Task 1 theme/strings, Task 3 RPCs (`create_family`, `join_family_by_invite`).
- Produces:
  - `authStateProvider`, `currentMembershipProvider` (`AsyncValue<FamilyMember?>`)
  - `AuthRepository` (`signInWithGoogle()`, `signInWithEmail(email, password)`, `signUpWithEmail(email, password)`, `signOut()`)
  - `OnboardingRepository` (`createFamily(...)`, `joinFamilyByToken(token, displayName)`)
  - `GoRouter` redirect logic: unauthenticated → `/login`; authenticated without active family → `/setup`; active family → `/home`.

- [ ] **Step 1: Write failing widget/unit test `onboarding_routing_test.dart`**
  Assert: unauthenticated redirects to `LoginScreen`; authenticated with `null` membership routes to `FamilySetupScreen` showing both "নতুন ফ্যামিলি তৈরি করুন" and "QR স্ক্যান করে যোগ দিন"; scanning an invalid QR payload shows user-friendly Bangla error without crashing.

- [ ] **Step 2: Run test to verify failure**
  Run: `flutter test test/features/onboarding/onboarding_routing_test.dart`
  Expected: FAIL.

- [ ] **Step 3: Implement auth, onboarding repositories, screens & router**
  Wire `supabase_flutter` + `google_sign_in`, clean fintech onboarding screen (inspired by Reference Image 3 onboarding screen), and `mobile_scanner` QR viewfinder with manual invite-code fallback input (helpful if a phone camera is damaged).

- [ ] **Step 4: Run test to verify pass**
  Run: `flutter test test/features/onboarding/onboarding_routing_test.dart`
  Expected: PASS.

- [ ] **Step 5: Commit**
  `git add android/ lib/ test/ && git commit -m "feat(app): add Google/Email auth, family setup and QR scan onboarding"`

---

### Task 7: Dynamic Home Dashboard & Floating Bottom Navigation Shell

**Files:**
- Create: `lib/features/shell/main_shell_scaffold.dart`, `lib/features/dashboard/dashboard_provider.dart`, `lib/features/dashboard/dashboard_screen.dart`, `lib/features/dashboard/widgets/net_worth_hero_card.dart`, `lib/features/dashboard/widgets/spending_donut_card.dart`
- Test: `test/features/dashboard/dashboard_widget_test.dart`

**Interfaces:**
- Consumes: Task 1 theme/formatter/cache, Task 5 `get_dashboard_summary`, Task 6 `currentMembershipProvider`.
- Produces:
  - `MainShellScaffold` (4-tab floating bottom bar: হোম, লেনদেন, সম্পদ, রিপোর্ট + raised center indigo `+` FAB triggering `showQuickEntrySheet`)
  - `dashboardSummaryProvider(yearMonth)` (fetches Supabase RPC, caches latest JSON in `LocalCacheService` for offline read fallback)
  - `privacyHideBalancesProvider` (`StateProvider<bool>`)
  - `NetWorthHeroCard` (indigo gradient, Eye toggle, monthly % delta badge, monthly income/expense/surplus strip)
  - `SpendingDonutCard` (`fl_chart` `PieChart` interactive donut with centered total spent, color-coded category legend + %, tap-to-highlight)

- [ ] **Step 1: Write failing widget test `dashboard_widget_test.dart`**
  Assert:
  1. Renders `NetWorthHeroCard` with formatted Bangla Net Worth (`৳১২,৪৫,০০০`); tapping Eye icon masks figures to `৳••••••`.
  2. Renders `SpendingDonutCard` with centered total spent and category percentages; handles `৳0` total spent gracefully without NaN/crash.
  3. Renders 4 bottom nav tabs and center `+` FAB.

- [ ] **Step 2: Run test to verify failure**
  Run: `flutter test test/features/dashboard/dashboard_widget_test.dart`
  Expected: FAIL.

- [ ] **Step 3: Implement `MainShellScaffold`, `DashboardScreen`, `NetWorthHeroCard`, `SpendingDonutCard`**
  Match the Reference UI visual design (periwinkle-white canvas `#F6F7FB`, pure white rounded `22px` cards, pastel squircle account icons, indigo gradient hero card, floating nav bar with glow shadow on center `+`).

- [ ] **Step 4: Run test to verify pass**
  Run: `flutter test test/features/dashboard/dashboard_widget_test.dart`
  Expected: PASS.

- [ ] **Step 5: Commit**
  `git add lib/features/shell/ lib/features/dashboard/ test/features/dashboard/ && git commit -m "feat(ui): build dynamic fintech dashboard, interactive donut chart and floating nav shell"`

---

### Task 8: Quick Entry Bottom Sheet & Date-Grouped Transactions Screen

**Files:**
- Create: `lib/features/transactions/transactions_repository.dart`, `lib/features/transactions/quick_entry_sheet.dart`, `lib/features/transactions/transactions_screen.dart`, `lib/features/transactions/transaction_detail_sheet.dart`
- Test: `test/features/transactions/quick_entry_logic_test.dart`

**Interfaces:**
- Consumes: Task 4 RPCs (`post_transaction`, `void_or_replace_transaction`), Task 6 `currentMembershipProvider`, Task 7 `dashboardSummaryProvider` invalidation.
- Produces:
  - `TransactionsRepository` (`postTransaction(...)`, `voidOrReplaceTransaction(...)`, `listTransactions(familyId, filters)`)
  - `filterAllowedSourceAccounts(List<FamilyAccount> all, FamilyMember me) -> List<FamilyAccount>`
  - `detectSoftDuplicate(List<JournalEntrySummary> recent, {required int amountPaisa, required String categoryOrToId, required DateTime date, required String memberId}) -> bool` (5-minute window)
  - `willCauseNegativeBalance(FamilyAccount source, int amountPaisa) -> bool`
  - `showQuickEntrySheet(BuildContext, {JournalEntrySummary? editingEntry})` (blurred backdrop modal, `খরচ | আয় | ট্রান্সফার` pills + `HEAD`-only Loan Borrow/Repay toggle, quick-amount chips `৳১০০`, `৳৫০০`, `৳১,০০০`, `৳৫,০০০`, persistent `clientTxId` per form instance for safe retries)
  - `TransactionsScreen` (segmented pill filter `সব | আয় | খরচ | ট্রান্সফার`, date-grouped cards *আজ / গতকাল / তারিখ*, tap for detail + Edit/Void)

- [ ] **Step 1: Write failing unit & widget tests `quick_entry_logic_test.dart`**
  Assert:
  1. `filterAllowedSourceAccounts` for `MEMBER` returns ONLY own + joint `CASH`/`BANK`/`MFS` accounts (excludes other members' accounts, `SAVINGS`, `FIXED_ASSET`, `LOAN`, `CREDIT_CARD`); for `HEAD` returns all active funding accounts.
  2. `QuickEntrySheet` hides Loan Borrow/Repayment option for `MEMBER` and displays it for `HEAD`.
  3. `willCauseNegativeBalance` triggers soft warning dialog when `amount > balance`, allowing user to confirm and proceed.
  4. `detectSoftDuplicate` returns `true` within 5 minutes for same member/amount/category/date and `false` after 5 minutes.
  5. Tapping quick-amount chip `৳৫০০` populates the amount field cleanly and generates a single `clientTxId` retained across retry attempts.

- [ ] **Step 2: Run test to verify failure**
  Run: `flutter test test/features/transactions/quick_entry_logic_test.dart`
  Expected: FAIL.

- [ ] **Step 3: Implement `TransactionsRepository`, `QuickEntrySheet`, `TransactionsScreen`, `TransactionDetailSheet`**
  Wire live provider invalidation on save/void so Dashboard, Assets, and Reports refresh immediately; disable Edit/Void button for `MEMBER` on others' entries or entries older than 24h or in locked months.

- [ ] **Step 4: Run test to verify pass**
  Run: `flutter test test/features/transactions/quick_entry_logic_test.dart`
  Expected: PASS.

- [ ] **Step 5: Commit**
  `git add lib/features/transactions/ test/features/transactions/ && git commit -m "feat(transactions): add blurred quick entry sheet, safeguards and date-grouped ledger screen"`

---

### Task 9: Assets, Liabilities & Dark-Navy Family Settings / QR Invite Screens

**Files:**
- Create: `lib/features/assets/assets_repository.dart`, `lib/features/assets/assets_screen.dart`, `lib/features/assets/head_account_sheets.dart`, `lib/features/settings/settings_screen.dart`, `lib/features/settings/qr_invite_sheet.dart`, `lib/features/settings/category_manager_screen.dart`
- Test: `test/features/settings/permissions_ui_test.dart`

**Interfaces:**
- Consumes: Task 3 (`create_family_invite`, `revoke_family_invite`, `remove_family_member`, `update_family_settings`), Task 4 (`create_account`, `update_account`, `revalue_asset`, `toggle_month_lock`).
- Produces:
  - `AssetsScreen` (Assets vs. Liabilities progress card + 3 clean grouped cards: তরল অর্থ, সঞ্চয় ও স্থায়ী সম্পদ, ঋণ ও দায়; labels inactive-member accounts as *(প্রাক্তন সদস্য)*; `HEAD`-only "+ নতুন অ্যাসেট/দায়" & "মূল্য আপডেট" buttons)
  - `SettingsScreen` (Dark-navy `#141B2D` header card with Family Name, Role badge, 3 quick stats: সদস্য সংখ্যা / মোট অ্যাকাউন্ট / চলতি মাসের এন্ট্রি; clean white settings list: QR কোড দেখান, ক্যাটাগরি ম্যানেজমেন্ট, মাস লক/আনলক, ভাষা বাংলা/English, কারেন্সি, লগ আউট)
  - `QrInviteSheet` (renders `QrImageView` via `qr_flutter` with live 15-minute countdown timer + Revoke/Regenerate button)
  - `CategoryManagerScreen` (`HEAD` add/rename/archive Income & Expense categories)

- [ ] **Step 1: Write failing widget test `permissions_ui_test.dart`**
  Assert:
  1. For `MEMBER`: `AssetsScreen` displays all balances including *(প্রাক্তন সদস্য)* accounts but hides "+ নতুন অ্যাসেট/দায়" and "মূল্য আপডেট"; `SettingsScreen` hides QR Invite, Category Manager, and Month Lock controls.
  2. For `HEAD`: all admin controls are visible, and `QrInviteSheet` displays a QR widget + active countdown.

- [ ] **Step 2: Run test to verify failure**
  Run: `flutter test test/features/settings/permissions_ui_test.dart`
  Expected: FAIL.

- [ ] **Step 3: Implement `AssetsScreen`, `HeadAccountSheets`, `SettingsScreen`, `QrInviteSheet`, `CategoryManagerScreen`**
  Persist selected `AppLocale` (`bn`/`en`) in `LocalCacheService` so the language switch takes effect immediately app-wide.

- [ ] **Step 4: Run test to verify pass**
  Run: `flutter test test/features/settings/permissions_ui_test.dart`
  Expected: PASS.

- [ ] **Step 5: Commit**
  `git add lib/features/assets/ lib/features/settings/ test/features/settings/ && git commit -m "feat(assets,settings): add assets/liabilities view, QR invite sheet and head admin settings"`

---

### Task 10: Monthly Cumulative Reports UI, Bengali HTML-to-PDF Engine & Android Release APK Build

**Files:**
- Create: `lib/features/reports/reports_repository.dart`, `lib/features/reports/reports_screen.dart`, `lib/features/reports/monthly_trend_chart.dart`, `lib/features/reports/pdf/monthly_report_pdf_builder.dart`
- Modify: `lib/app.dart` (wire all 4 shell tabs + settings/category routes)
- Test: `test/features/reports/monthly_report_pdf_builder_test.dart`

**Interfaces:**
- Consumes: Task 1 `PaisaFormatter` & bundled TTF fonts, Task 5 `get_monthly_report`.
- Produces:
  - `MonthlyReportPdfBuilder.buildHtml(MonthlyReportData report, {required String familyName, required String currencySymbol, required AppLocale locale, required String bengaliFontBase64, required String interFontBase64}) -> String`
  - `MonthlyReportPdfBuilder.generatePdfBytes(MonthlyReportData report, ...) -> Future<Uint8List>` (calls `Printing.convertHtml(format: PdfPageFormat.a4, html: html)` — 100% on-device Android Chromium WebView/HarfBuzz shaping)
  - `ReportsScreen` (month switcher, 6-month `fl_chart` smooth spline trend chart, horizontal category share progress bars for "কোথায় খরচ হলো", pill chips for "কোথায় খরচ হলো না (৳০)", member summary table with separate internal transfer column, Balance Sheet + `✓ Balanced` badge, one-tap **PDF ডাউনলোড** & **শেয়ার** buttons via `printing`/`share_plus`)

- [ ] **Step 1: Write failing tests `monthly_report_pdf_builder_test.dart`**
  Assert:
  1. `buildHtml` embeds `@font-face` for `NotoSansBengali` and includes all 6 Spec Section 8 sections: Report Header, Cumulative Summary, Income Breakdown, Spent Expense Categories, Zero-Spend Categories ("কোথায় খরচ হলো না"), Member Summary (with separate Internal Transfer column), and Balance Sheet verification badge (`Balanced`).
  2. *(Review Focus #5)* With `monthExpensePaisa == 0` and `endNetWorthPaisa == 124500000`, `buildHtml` contains zero `'NaN'` or `'Infinity'` strings, renders `'৳১২,৪৫,০০০'`, and lists every active category in the zero-spend section.
  3. Escapes HTML special characters (`<`, `>`, `&`) in user-entered family/account/member names to prevent broken HTML/XSS in WebView.

- [ ] **Step 2: Run test to verify failure**
  Run: `flutter test test/features/reports/monthly_report_pdf_builder_test.dart`
  Expected: FAIL.

- [ ] **Step 3: Implement `MonthlyReportPdfBuilder`, `MonthlyTrendChart`, `ReportsScreen` and wire final routes**
  Load bundled TTF bytes via `rootBundle.load` once and base64-encode into `@font-face` CSS inside `buildHtml` so `Printing.convertHtml` works 100% offline with crisp Bengali conjuncts (`যুক্তাক্ষর`) and clean A4 print CSS (`break-inside: avoid`).

- [ ] **Step 4: Run full Flutter & Supabase verification suite**
  Run: `flutter test && flutter analyze && supabase test db`
  Expected: 0 analyzer issues, all Dart unit/widget tests PASS, all 4 pgTAP SQL test suites PASS.

- [ ] **Step 5: Build & verify Android release APK**
  Run: `flutter build apk --release`
  Expected: `build/app/outputs/flutter-apk/app-release.apk` builds cleanly; smoke-test on Android emulator/device: create family → generate QR → join as 2nd member → post Head→Member transfer + Member grocery expense → verify zero double-count → export & inspect monthly Bangla PDF.

- [ ] **Step 6: Commit**
  `git add lib/ test/ && git commit -m "feat(reports): add monthly cumulative analytics, Bengali HTML-to-PDF export and release build"`
