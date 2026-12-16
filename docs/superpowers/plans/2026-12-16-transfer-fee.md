# Transfer Fee (Bank / MFS Charge) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use `superpowers:subagent-driven-development` (recommended) or `superpowers:executing-plans` to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add an optional Transfer Fee (`ট্রান্সফার ফি`, initialized to `0`) to Transfer entries so bank/MFS transfer charges are recorded atomically as expenses inside the same compound `TRANSFER` journal entry, with full Split Transfer, list/detail display, and Void+Replace edit support.

**Architecture:** Extend `_post_transaction_internal`, `post_transaction`, `void_or_replace_transaction`, and `get_dashboard_summary` with optional `p_fee_paisa` and `p_fee_expense_account_id` (Approach A — single compound `TRANSFER` entry: `Dr Destination = amount`, `Dr Expense = fee`, `Cr Source(s) = amount + fee`). Expose `feePaisa`, `feeAccountId`, and `feeAccountName` on `JournalEntrySummary`, wire smart category selection and live totals into `QuickEntrySheet`, render fee details in `TransactionDetailSheet` / list rows, and keep `DemoLedgerStore` in parity.

**Tech Stack:** PostgreSQL / Supabase RPCs (PL/pgSQL), Flutter + Riverpod 3 + `material_ui`.

**Spec:** `docs/superpowers/specs/2026-12-16-transfer-fee-design.md`

## Global Constraints
- Repo: `C:\Users\rokib\Projects\family_finance` (branch `main`); Windows PowerShell 5.1 (use `;` and check `$LASTEXITCODE`, no `&&`/`||`).
- Flutter binary: `C:\src\flutter\bin\flutter.bat`.
- Always import `package:material_ui/material_ui.dart` (NEVER `package:flutter/material.dart`) in `lib/` and `test/`.
- Every money `TextField` MUST include `suffixIcon: CalculatorButton(controller: ...)`.
- Drop exact prior SQL function overloads before recreating modified RPCs to prevent PostgREST `PGRST203`; append migration SQL to `supabase/setup_all_in_one.sql`.
- `flutter analyze` MUST exit with `No issues found!`; full `flutter test` suite MUST pass.
- Release version bump to `1.0.6+7`, build Web + `family-finance-1.0.6.apk`, upload APK to Gofile, sync live `app_remote_config`, update `PROJECT_GUIDE.md` (§3 + §7 Prompt Log), and push clean source files (NO `.claude/`, NO `*.apk`, NO workflow edits).

## Review Focus
1. **Zero or blank fee:** Submitting a Transfer with fee `'0'` or `''` posts a standard 2-line `TRANSFER` (`feePaisa == 0`, `feeExpenseAccountId == null`) with no extra expense line.
2. **Fee greater than transfer amount:** Transferring `৳50` with a `৳100` fee still resolves `secondaryAccountName` as the destination account (NOT the expense category) and reports `amountPaisa == 5000`, `feePaisa == 10000`.
3. **Split Transfer with fee:** Transferring `৳10,000` with `৳185` fee in Split mode requires `SUM(fundingSplits) == 1018500` (`amount + fee`) and checks negative balance across every split source account.
4. **Source subtype auto-switching:** Switching source account between `MFS` (`bKash`) and `BANK` (`Brac Bank`) auto-updates the default fee category (`মোবাইল ব্যাংকিং ক্যাশ-আউট চার্জ` ↔ `ব্যাংক অ্যাকাউন্ট ও কার্ড চার্জ`) unless the user manually picked a category.
5. **Lossless Edit (Void + Replace):** Editing a Transfer that had a fee pre-fills `_amountController` with `amountPaisa` (NOT `amount + fee`), `_feeController` with `feePaisa`, and `_feeExpenseAccountId` with `feeAccountId`.

---

### Task 1: SQL Migration `202612030022_transfer_fees.sql` + Live Supabase Apply

**Files:**
- Create: `supabase/migrations/202612030022_transfer_fees.sql`
- Modify: `supabase/setup_all_in_one.sql` (append migration)

**Interfaces:**
- Produces SQL RPCs:
  - `public._post_transaction_internal(..., p_funding_splits jsonb DEFAULT NULL, p_fee_paisa bigint DEFAULT 0, p_fee_expense_account_id uuid DEFAULT NULL) RETURNS uuid`
  - `public.post_transaction(..., p_funding_splits jsonb DEFAULT NULL, p_fee_paisa bigint DEFAULT 0, p_fee_expense_account_id uuid DEFAULT NULL) RETURNS uuid`
  - `public.void_or_replace_transaction(p_entry_id uuid, p_new_client_tx_id uuid DEFAULT NULL, p_replacement jsonb DEFAULT NULL) RETURNS uuid` (reads `p_replacement->>'fee_paisa'` and `p_replacement->>'fee_expense_account_id'`)
  - `public.get_dashboard_summary(p_family_id uuid, p_year_month text) RETURNS jsonb` (`recent_entries` elements include `fee_paisa`, `fee_account_id`, `fee_account_name`; `TRANSFER` `amount_paisa` excludes `EXPENSE` debit lines; `secondary_account_name` prioritizes `a2.account_type <> 'EXPENSE'`).

- [ ] **Step 1: Write `supabase/migrations/202612030022_transfer_fees.sql`**
  - Drop exact prior overloads of `_post_transaction_internal` (15 params) and `post_transaction` (12 params).
  - Validate `p_fee_paisa >= 0`, reject `p_fee_paisa > 0` when `p_tx_kind <> 'TRANSFER'`, require non-null active `EXPENSE(CATEGORY)` account belonging to `p_family_id` when `p_fee_paisa > 0`, lock it in `v_lock_ids` (`ORDER BY id FOR SHARE`), include `p_fee_paisa` in `v_expected_total` for `TRANSFER` (both single and split funding), and insert `(v_entry_id, p_fee_expense_account_id, p_fee_paisa, 0)` debit line.
  - Update `void_or_replace_transaction` to forward `fee_paisa` and `fee_expense_account_id` from `p_replacement`.
  - Update `get_dashboard_summary` `recent_entries` query per Interfaces above and `GRANT EXECUTE` to `authenticated`.
- [ ] **Step 2: Append migration to `supabase/setup_all_in_one.sql` and apply live to Supabase (`zykgejuawsuouuuhhucf`)**
  - Execute statements via Management API `/database/query` and issue `NOTIFY pgrst, 'reload schema';`.
- [ ] **Step 3: Verify unique live function signatures**
  - Query `pg_proc` for `_post_transaction_internal`, `post_transaction`, `void_or_replace_transaction`, `get_dashboard_summary`.
  - Expected: Exactly 1 row per function, with `p_fee_paisa bigint, p_fee_expense_account_id uuid` on `_post_transaction_internal` and `post_transaction`.

---

### Task 2: Models, TransactionsRepository & DemoLedgerStore

**Files:**
- Modify: `lib/core/models/accounting_models.dart` (`JournalEntrySummary`)
- Modify: `lib/features/transactions/transactions_repository.dart` (`PostTransactionRequest`, `SupabaseTransactionsRepository.listTransactions`, `_resolveAccountPairNames`)
- Modify: `lib/core/demo/demo_ledger_store.dart` (`_toSummary`, `postTransaction`, `voidOrReplaceTransaction`)
- Test: `test/features/transactions/transfer_fee_test.dart` (create)

**Interfaces:**
- Consumes: Task 1 RPC parameters `p_fee_paisa`, `p_fee_expense_account_id`, replacement JSON keys `fee_paisa`, `fee_expense_account_id`, and `recent_entries` JSON keys `fee_paisa`, `fee_account_id`, `fee_account_name`.
- Produces:
  - `JournalEntrySummary(..., {int feePaisa = 0, String? feeAccountId, String feeAccountName = ''})`
  - `PostTransactionRequest(..., {int feePaisa = 0, String? feeExpenseAccountId})`

- [ ] **Step 1: Write failing unit tests in `test/features/transactions/transfer_fee_test.dart`**
  - Test `JournalEntrySummary.fromJson` / `toJson` round-trips `fee_paisa`, `fee_account_id`, `fee_account_name` (and defaults to `0`, `null`, `''` when omitted).
  - Test `PostTransactionRequest.toRpcParams()` and `toReplacementJson()` include `p_fee_paisa` / `p_fee_expense_account_id` and `fee_paisa` / `fee_expense_account_id`.
  - Test `DemoLedgerStore.postTransaction` with `TxKind.transfer`, `amountPaisa: 5000`, `feePaisa: 10000` (Review Focus #2: `fee > amount`) debits destination `+5000`, debits fee expense `+10000`, credits source `-15000`, and `listTransactions` returns `amountPaisa == 5000`, `feePaisa == 10000`, `secondaryAccountName == destinationName` (NOT fee category).
- [ ] **Step 2: Run test to verify it fails**
  - Run: `C:\src\flutter\bin\flutter.bat test test/features/transactions/transfer_fee_test.dart`
  - Expected: FAIL (missing `feePaisa` / `feeExpenseAccountId` parameters).
- [ ] **Step 3: Implement model, repository, and demo store changes**
  - Update `JournalEntrySummary` (`accounting_models.dart`), `PostTransactionRequest` & `SupabaseTransactionsRepository.listTransactions` (`transactions_repository.dart`, using `avoidType: AccountType.expense` when resolving `TRANSFER` destination and excluding `EXPENSE` debits from `TRANSFER` `amountPaisa`), and `DemoLedgerStore` (`demo_ledger_store.dart`).
- [ ] **Step 4: Run test to verify it passes**
  - Run: `C:\src\flutter\bin\flutter.bat test test/features/transactions/transfer_fee_test.dart`
  - Expected: PASS.

---

### Task 3: QuickEntrySheet Transfer Fee UI, Auto-Category & Split/Edit Support

**Files:**
- Modify: `lib/features/transactions/quick_entry_sheet.dart`
- Test: `test/features/transactions/transfer_fee_test.dart`

**Interfaces:**
- Consumes: `PostTransactionRequest.feePaisa`, `PostTransactionRequest.feeExpenseAccountId`, `JournalEntrySummary.feePaisa`, `JournalEntrySummary.feeAccountId` (Task 2).
- Produces widget keys:
  - `Key('quick_entry_fee_input')`
  - `Key('transfer_fee_category_selector')`
  - `Key('transfer_total_deducted_summary')`

- [ ] **Step 1: Add failing widget tests in `test/features/transactions/transfer_fee_test.dart` (360px viewport)**
  - Transfer tab shows `quick_entry_fee_input` initialized to `'0'`; fee category selector & total summary are hidden while fee is `'0'` or `''`; submitting sends `feePaisa: 0, feeExpenseAccountId: null` (Review Focus #1).
  - Entering `10000` amount + `185` fee from `bKash` (`MFS`) auto-selects `মোবাইল ব্যাংকিং ক্যাশ-আউট চার্জ`, shows `transfer_total_deducted_summary`, and submits `amountPaisa: 1000000, feePaisa: 18500, feeExpenseAccountId: <mfsChargeId>`.
  - Switching source from `bKash` (`MFS`) to `Brac Bank` (`BANK`) switches default fee category to `ব্যাংক অ্যাকাউন্ট ও কার্ড চার্জ` unless user manually picked a category (Review Focus #4).
  - Split Transfer with `10000` amount + `185` fee auto-fills remainder against `10185` (`1018500` paisa) and submits `fundingSplits` totaling `1018500` (Review Focus #3).
  - Editing a `JournalEntrySummary` (`TxKind.transfer`, `amountPaisa: 1000000`, `feePaisa: 18500`, `feeAccountId: <mfsChargeId>`) pre-fills amount `'10000'`, fee `'185'`, and fee category, and submits replacement with both intact (Review Focus #5).
- [ ] **Step 2: Run test to verify it fails**
  - Run: `C:\src\flutter\bin\flutter.bat test test/features/transactions/transfer_fee_test.dart`
  - Expected: FAIL (`quick_entry_fee_input` not found).
- [ ] **Step 3: Implement Transfer Fee section and submit/edit logic in `lib/features/transactions/quick_entry_sheet.dart`**
  - Add `_feeController` (default `'0'`, listener triggers `setState`), `_feeExpenseAccountId`, `_feeCategoryManuallyChosen`.
  - Add `_pickDefaultTransferFeeCategory(List<FamilyAccount> expenseCats, FamilyAccount? sourceAccount)` and refresh when source changes if `!_feeCategoryManuallyChosen`.
  - Update `_currentTotalOutflowPaisa` to return `amount + fee` for `TxKind.transfer`.
  - Build `_buildTransferFeeSection` (shown when `_txKind == TxKind.transfer`): `TextField(key: const Key('quick_entry_fee_input'))` with `CalculatorButton`, plus conditional `GroupedCategorySelectorField(key: const Key('transfer_fee_category_selector'))` and `Container(key: const Key('transfer_total_deducted_summary'))` when `parsedFee > 0`.
  - In `_submit`: parse `feePaisa`, validate `>= 0` and category non-null when `> 0`, check negative balance against `amountPaisa + feePaisa` (single or split), pass `feePaisa` and `feeExpenseAccountId` in `PostTransactionRequest`.
- [ ] **Step 4: Run test to verify it passes**
  - Run: `C:\src\flutter\bin\flutter.bat test test/features/transactions/transfer_fee_test.dart`
  - Expected: PASS.

---

### Task 4: TransactionDetailSheet & List Row Fee Display

**Files:**
- Modify: `lib/features/transactions/transaction_detail_sheet.dart`
- Modify: `lib/features/transactions/transactions_screen.dart`
- Modify: `lib/features/dashboard/dashboard_screen.dart`
- Test: `test/features/transactions/transfer_fee_test.dart`

**Interfaces:**
- Consumes: `JournalEntrySummary.feePaisa`, `JournalEntrySummary.feeAccountName` (Task 2).
- Produces widget key: `Key('detail_transfer_fee_row')` in `TransactionDetailSheet`.

- [ ] **Step 1: Add failing widget tests in `test/features/transactions/transfer_fee_test.dart`**
  - `TransactionDetailSheet` shows `detail_transfer_fee_row` with formatted fee, fee category name, and total deducted (`amount + fee`) when `entry.txKind == TxKind.transfer && entry.feePaisa > 0`, and hides it when `feePaisa == 0`.
  - `TransactionsScreen` row displays `+৳185 fee` / `+৳১৮৫ ফি` cue when `feePaisa > 0` and masks it when `hideAmount == true`.
- [ ] **Step 2: Run test to verify it fails**
  - Run: `C:\src\flutter\bin\flutter.bat test test/features/transactions/transfer_fee_test.dart`
  - Expected: FAIL.
- [ ] **Step 3: Implement fee display in `transaction_detail_sheet.dart`, `transactions_screen.dart`, and `dashboard_screen.dart`**
  - `TransactionDetailSheet`: render `detail_transfer_fee_row` (fee + category name) and total deducted row when `entry.txKind == TxKind.transfer && entry.feePaisa > 0`.
  - `TransactionsScreen` & `DashboardScreen`: append subtle fee indicator on transfer rows with `entry.feePaisa > 0` (masked when `hideAmount` is true).
- [ ] **Step 4: Run test to verify it passes**
  - Run: `C:\src\flutter\bin\flutter.bat test test/features/transactions/transfer_fee_test.dart`
  - Expected: PASS.

---

### Task 5: Full Verification, Release `v1.0.6+7`, Upload APK, Docs & Push

**Files:**
- Modify: `pubspec.yaml` (`version: 1.0.6+7`)
- Modify: `lib/features/admin_control/app_control_models.dart` (`kAppVersionName = '1.0.6'`, `kAppBuildNumber = 7`)
- Modify: `PROJECT_GUIDE.md` (§3 latest APK + §7 Prompt Log)

- [ ] **Step 1: Run full static analysis and test suite**
  - Run: `C:\src\flutter\bin\flutter.bat analyze` -> Expected: `No issues found!`
  - Run: `C:\src\flutter\bin\flutter.bat test` -> Expected: All tests pass.
- [ ] **Step 2: Bump version to `1.0.6+7` and build Web + Android Release APK**
  - Build `flutter build web --release --base-href /family-finance/ --dart-define=...`
  - Build `flutter build apk --release --dart-define=...` and copy to `family-finance-1.0.6.apk`.
- [ ] **Step 3: Upload APK to Gofile & update live `public.app_remote_config` (`id = 1`)**
  - Upload `family-finance-1.0.6.apk` to `https://upload.gofile.io/uploadfile`.
  - Update `latest_version_name = '1.0.6'`, `latest_build_number = 7`, `update_url = '<Gofile URL>'` in Supabase.
- [ ] **Step 4: Update `PROJECT_GUIDE.md`, commit clean files & push to `origin/main`**
  - Verify `git status` excludes `.claude/`, `*.apk`, and workflow files; commit and push.
