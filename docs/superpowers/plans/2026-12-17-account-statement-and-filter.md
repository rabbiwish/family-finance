# Account-Wise Transaction Filter & Bank Statement View Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add an account-wise filter with exact per-account totals to `TransactionsScreen`, and a dedicated `AccountStatementScreen` (`/accounts/:id/statement`) with Opening Balance, chronological Running Balance, Closing Balance, month/custom date range selection, and printable Statement PDF export.

**Architecture:** A new `SECURITY DEFINER` SQL RPC (`get_account_statement`) computes exact opening and running balances directly from double-entry `journal_lines`, mirrored in `DemoLedgerStore` for `DEMO_MODE` and tests. `TransactionsScreen` gains an `accountId` filter on `TransactionFilter` displaying exact per-account deltas (`accountDeltaPaisa`) and a 1-tap shortcut to the statement, while tapping any account row on `AssetsScreen` opens `/accounts/:id/statement`.

**Tech Stack:** Flutter (Riverpod 3, GoRouter, `material_ui`, `printing`), Supabase PostgreSQL RPC, `html_print` (Web/iOS PWA), GitHub Releases (`gh release create`).

**Spec:** `docs/superpowers/specs/2026-12-17-account-statement-and-filter-design.md`

## Global Constraints

- Always import `package:material_ui/material_ui.dart` (never `package:flutter/material.dart`).
- Respect `privacyHideBalancesProvider` on all balances, totals, and movement amounts.
- Layout must render without overflow at `360px` width in both Bengali (`AppLocale.bn`) and English (`AppLocale.en`).
- Never commit `.claude/`, `*.apk`, or Supabase PATs.
- Append every SQL migration to `supabase/setup_all_in_one.sql` and apply live.
- Final release: `v1.1.2+13` published to GitHub Releases (`rabbiwish/family-finance`) and synced to `public.app_remote_config` (`id = 1`).

## Review Focus

1. **Split Payment per-account accuracy:** A ৳10,000 expense funded ৳7,000 from Brac Bank + ৳3,000 from Cash must show `-৳7,000` when filtering by or viewing the statement for Brac Bank (never `-৳10,000`).
2. **Transfer Fee outflow accuracy:** A ৳10,000 transfer from bKash to Cash with ৳185 fee must show `-৳10,185` on bKash's filter/statement and `+৳10,000` on Cash's filter/statement.
3. **Liability sign convention (Credit Card / Loan):** Spending on a Credit Card increases owed balance (`delta > 0`), while paying the bill reduces owed balance (`delta < 0`), and `closing_balance_paisa` matches `accounts.balance_paisa` when `end_date >= today`.
4. **Empty range with non-zero opening balance:** An account with transactions in prior months and zero transactions in the selected month must still show `Opening == Closing == carried-forward balance` and `In = 0`, `Out = 0`.
5. **Archived balance-bearing accounts & Voided entries:** Voided entries (`status = 'VOIDED'`) must never affect Opening, In, Out, or Running Balance; archived accounts with non-zero balance remain viewable in Statement and Account Filter.

---

### Task 1: Supabase Migration `202612030023_account_statement.sql` + Live Apply

**Files:**
- Create: `supabase/migrations/202612030023_account_statement.sql`
- Modify: `supabase/setup_all_in_one.sql`

**Interfaces:**
- Produces: SQL RPC `public.get_account_statement(p_family_id uuid, p_account_id uuid, p_start_date date, p_end_date date) RETURNS jsonb` returning `{ account, start_date, end_date, opening_balance_paisa, total_in_paisa, total_out_paisa, closing_balance_paisa, entries[] }`.

- [ ] **Step 1:** Create `supabase/migrations/202612030023_account_statement.sql` implementing `public.get_account_statement` with:
  - Active family member authorization (`family_members.is_active = true`).
  - Account validation (`accounts.family_id = p_family_id`, `account_type IN ('ASSET', 'LIABILITY')`).
  - `opening_balance_paisa` from all `POSTED` `journal_lines` with `entry_date < p_start_date` using sign `debit - credit` for `ASSET` and `credit - debit` for `LIABILITY`.
  - Window function `SUM(delta_paisa) OVER (ORDER BY entry_date ASC, created_at ASC, id ASC) + opening_balance_paisa` for `running_balance_paisa`.
  - Per-entry `counterparty_name`, `tx_kind`, `description`, `attributed_member_id`, `member_name`, `entry_date`, `created_at`, `delta_paisa`, `running_balance_paisa`, `is_split`, `fee_paisa`.
  - `GRANT EXECUTE ON FUNCTION public.get_account_statement(uuid, uuid, date, date) TO authenticated;`.
- [ ] **Step 2:** Append the exact SQL block to `supabase/setup_all_in_one.sql`.
- [ ] **Step 3:** Apply migration live via Supabase Management API and verify with a live `SELECT public.get_account_statement(...)` / `pg_proc` signature check.

---

### Task 2: Statement Models, Repository, Demo Store & Localization

**Files:**
- Create: `lib/features/assets/account_statement_models.dart`
- Create: `lib/features/assets/account_statement_repository.dart`
- Modify: `lib/core/models/accounting_models.dart` (add `int? accountDeltaPaisa` to `JournalEntrySummary`)
- Modify: `lib/core/demo/demo_ledger_store.dart` (add `accountId` filtering + `accountDeltaPaisa` + `getAccountStatement`)
- Modify: `lib/features/transactions/transactions_repository.dart` (add `accountId` & `clearAccountId` to `TransactionFilter`, filter by `account_id`, populate `accountDeltaPaisa`)
- Modify: `lib/core/l10n/app_strings.dart` (add Bengali & English strings for Account Filter and Account Statement)

**Interfaces:**
- Produces:
  - `AccountStatementData`, `AccountStatementEntry` (`fromJson`, getters for `isLiability`, `netChangePaisa`)
  - `AccountStatementQuery` (`accountId`, `startDate`, `endDate`)
  - `accountStatementProvider` (`FutureProvider.family<AccountStatementData, AccountStatementQuery>`)
  - `TransactionFilter.accountId` + `JournalEntrySummary.accountDeltaPaisa`

- [ ] **Step 1:** Create `account_statement_models.dart` and `account_statement_repository.dart` (supporting both Supabase RPC and `DEMO_MODE` via `DemoLedgerStore`).
- [ ] **Step 2:** Add `int? accountDeltaPaisa` to `JournalEntrySummary` in `accounting_models.dart`, add `accountId` to `TransactionFilter`, and update `SupabaseTransactionsRepository.listTransactions` + `DemoLedgerStore.listTransactions` + `DemoLedgerStore.getAccountStatement` so Split Payments, Transfer Fees, and Liability signs match the SQL RPC 1:1.
- [ ] **Step 3:** Add bilingual strings to `AppStrings` (`allAccounts`, `fullStatement`, `accountStatementTitle`, `openingBalance`, `closingBalance`, `totalIn`, `totalOut`, `runningBalanceShort`, `customDateRange`, `exportStatementPdf`, `noAccountTransactions`).
- [ ] **Step 4:** Run `flutter analyze` to verify zero issues.

---

### Task 3: Account Filter in `TransactionsScreen` & Tappable Accounts in `AssetsScreen`

**Files:**
- Modify: `lib/features/transactions/transactions_screen.dart`
- Modify: `lib/features/assets/assets_screen.dart`

**Interfaces:**
- Consumes: `TransactionFilter.accountId`, `JournalEntrySummary.accountDeltaPaisa`, route `/accounts/:id/statement`.
- Produces: Widget keys `account_filter_chip_all`, `account_filter_chip_<id>`, `account_filter_summary_strip`, `open_account_statement_button`, `account_row_<id>`.

- [ ] **Step 1:** In `TransactionsScreen`:
  - Render a horizontal scrollable row of account filter chips (`সব অ্যাকাউন্ট / All Accounts` + active & balance-bearing archived `ASSET`/`LIABILITY` accounts) below member chips.
  - When `filter.accountId != null`, display `_AccountFilterSummaryStrip` showing `In (+)`, `Out (-)`, and a **"পূর্ণ স্টেটমেন্ট / Full Statement"** button navigating to `/accounts/${filter.accountId}/statement?month=${filter.yearMonth}`.
  - Update transaction row amount formatting to prefer `entry.accountDeltaPaisa` when `filter.accountId != null` (with accurate green `+` / red `-` color).
- [ ] **Step 2:** In `AssetsScreen`:
  - Wrap each `_AccountRow` content area in an `InkWell` (`key: Key('account_row_${account.id}')`) that navigates to `/accounts/${account.id}/statement`, while keeping the trailing `⋮` Edit button and `Revalue` button working independently.

---

### Task 4: Dedicated `AccountStatementScreen`, Routing & Classic PDF Export

**Files:**
- Create: `lib/features/assets/account_statement_pdf_builder.dart`
- Create: `lib/features/assets/account_statement_screen.dart`
- Modify: `lib/app.dart` (register `/accounts/:id/statement`)

**Interfaces:**
- Consumes: `accountStatementProvider`, `TransactionDetailSheet`, `printHtmlDocument` / `Printing.convertHtml`.
- Produces: Route `/accounts/:id/statement`, widget keys `account_statement_screen`, `statement_summary_card`, `statement_date_range_button`, `statement_pdf_button`, `statement_entry_<id>`.

- [ ] **Step 1:** Create `account_statement_pdf_builder.dart` generating classic printable statement HTML (letterhead, account name/type, date range, Opening/In/Out/Closing summary strip, tabular ledger Date | Particulars | Member | Out | In | Balance, signature & footer).
- [ ] **Step 2:** Create `account_statement_screen.dart`:
  - AppBar with account name, subtype, custom date range picker button (`statement_date_range_button`), and PDF export button (`statement_pdf_button`).
  - Month switcher (`← December 2026 →`) or active custom range badge with 1-tap reset.
  - 2×2 Summary Card (`Opening`, `Closing`, `In (+)`, `Out (-)`), respecting `privacyHideBalancesProvider`.
  - Newest-first chronological list with running balance underneath each row (`ব্যালেন্স: ৳...` / `Bal: ৳...`), Split/Fee badges, and tap-to-open `TransactionDetailSheet` (fetching full entry detail when tapped and refreshing statement on edit/void).
- [ ] **Step 3:** Register `/accounts/:id/statement` in `lib/app.dart`.

---

### Task 5: Comprehensive Tests & Release `v1.1.2+13` on GitHub Releases

**Files:**
- Create: `test/features/assets/account_statement_test.dart`
- Modify: `pubspec.yaml` (`1.1.2+13`)
- Modify: `lib/features/admin_control/app_control_models.dart` (`1.1.2`, `13`)
- Modify: `PROJECT_GUIDE.md` (§3 & §7)

- [ ] **Step 1:** Write `test/features/assets/account_statement_test.dart` covering all 5 Review Focus cases:
  1. Split Payment shows exact per-account delta (`-৳7,000` on Brac Bank, not `-৳10,000`).
  2. Transfer Fee shows `-(amount + fee)` on source and `+amount` on destination.
  3. Credit Card (`LIABILITY`) statement computes charge/payment deltas and closing balance accurately.
  4. Empty month carries forward `Opening == Closing` with `In = 0`, `Out = 0`.
  5. Voided entries are excluded; widget tests verify `TransactionsScreen` account filter + summary strip, `AssetsScreen` row tap → `AccountStatementScreen`, and `AccountStatementScreen` rendering at `360px` without overflow + PDF HTML generation.
- [ ] **Step 2:** Run `flutter analyze` (0 issues) and full `flutter test` (all passing).
- [ ] **Step 3:** Bump version to `1.1.2+13`, build Web PWA (`flutter build web --release`) and Android APK (`family-finance-1.1.2.apk`), update `PROJECT_GUIDE.md`, commit & push to `origin/main`, publish **GitHub Release `v1.1.2`** via `gh release create`, and sync live `public.app_remote_config` (`1.1.2`, build `13`).
