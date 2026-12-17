# Account-Wise Transaction Filter & Bank Statement View — Design Spec

**Date:** 2026-12-17
**Project:** Family Finance (`C:\Users\rokib\Projects\family_finance`)
**Target Release:** `v1.1.2+13` (Android GitHub Release + Web PWA)

---

## 1. Intent & Why

Users need to verify and reconcile each individual account (Cash, Bank, MFS, Credit Card, Savings, Loan) against real-world cash-in-hand and bank/MFS statements. Specifically, they need to see:
- Which account paid for which expense/transfer/payment, on what date, and for what category.
- Exact per-account amounts even for **Split Payments** (e.g., ৳7,000 from Brac Bank + ৳3,000 from Cash on a ৳10,000 expense) and **Transfer Fees** (where the source account is debited `amount + fee`).
- A true **bank-statement view** with **Opening Balance → every movement with Running Balance → Closing Balance**, plus printable/shareable **Statement PDF**.

---

## 2. Goals, Non-Goals & Anti-Goals

### Goals
1. **Account Filter in `TransactionsScreen`:** Filter the monthly ledger by any active (or balance-bearing archived) balance-sheet account (`ASSET` / `LIABILITY`). Show an account-scoped **In / Out / Net** summary strip and a 1-tap **"Full Statement / পূর্ণ স্টেটমেন্ট"** button.
2. **Exact Per-Account Amount Display:** When an account filter is active (and in the Account Statement), show the exact net movement on *that* account (`debit - credit` for `ASSET`, `credit - debit` for `LIABILITY`), not the full multi-split invoice total.
3. **Dedicated `AccountStatementScreen` (`/accounts/:id/statement`):**
   - Reachable by tapping any account row on `AssetsScreen` (Accounts tab) or tapping "Full Statement" from a filtered `TransactionsScreen`.
   - Month-by-month switcher (`← December 2026 →`) **plus** an optional **Custom Date Range** picker (`startDate .. endDate`).
   - Top summary card: **Opening Balance**, **Total In (+)**, **Total Out (-)**, and **Closing Balance** (respecting `privacyHideBalancesProvider`).
   - Chronological statement rows showing date, category/counterparty title, member + description, exact signed movement (`+৳...` / `-৳...`), and **Running Balance** after each transaction.
   - Tapping any row opens the existing `TransactionDetailSheet` (allowing View / Edit / Void as permitted).
   - **Classic Printable Statement PDF** export button in the header (reusing Android `Printing.convertHtml` + Web/iOS new-tab `printHtmlDocument`).
4. **Database Accuracy & Parity:** New Supabase RPC `get_account_statement(p_family_id, p_account_id, p_start_date, p_end_date)` computing exact opening balance and running balances in SQL, mirrored identically in `DemoLedgerStore` for `DEMO_MODE` and widget tests.

### Non-Goals
- No CSV/Excel export in this phase (PDF + in-app view only).
- No changes to double-entry posting rules (`post_transaction` already records exact per-account `journal_lines`).
- No editing of opening balances directly from the statement screen (account settings / revaluation remain on `AssetsScreen`).

### Anti-Goals (Failure Modes to Avoid)
- **Misleading Running Balance on Filtered Lists:** Never show a running balance when Type/Member/Search filters are hiding intermediate transactions — running balance lives strictly on `AccountStatementScreen` where every `POSTED` line for that account is included.
- **Overstating Split Payments:** Filtering by `Brac Bank` on a split payment (৳7,000 Brac + ৳3,000 Cash) must show **-৳7,000**, NOT `-৳10,000`.
- **Broken Liability Sign Convention:** For `LIABILITY` accounts (Credit Card / Loan), spending on a Credit Card increases the owed balance (`credit_paisa - debit_paisa > 0`), while paying the bill decreases the owed balance. The statement must clearly label charges vs payments and match `accounts.balance_paisa` (`Closing Balance == current balance` when `end_date >= today`).

---

## 3. Approaches Considered

| Approach | Summary | Trade-offs |
|---|---|---|
| **Approach A (Selected)** | **Dedicated `AccountStatementScreen` (`/accounts/:id/statement`) + Account Filter in `TransactionsScreen`** backed by SQL RPC `get_account_statement`. | Clean separation: `Transactions` stays flexible for multi-axis filtering (Account + Type + Member + Search), while `AccountStatementScreen` guarantees mathematically exact `Opening + In - Out = Closing` and Running Balance on every row. Slightly more code (1 new RPC + 1 new screen). |
| **Approach B (Rejected)** | Inline Running Balance directly inside `TransactionsScreen` when an account is filtered. | Breaks mathematical accuracy whenever Type (`Expense` only), Member, or Search filters hide intermediate inflows/transfers, and bloats an already ~1,000-line screen. |

---

## 4. Architecture & Detailed Design

### 4.1 Supabase Migration (`202612030023_account_statement.sql` + `setup_all_in_one.sql`)
- New `SECURITY DEFINER` RPC:
  ```sql
  public.get_account_statement(
    p_family_id uuid,
    p_account_id uuid,
    p_start_date date,
    p_end_date date
  ) RETURNS jsonb
  ```
- **Authorization:** Verifies caller is an active member of `p_family_id` (`family_members.is_active = true`) and `p_account_id` belongs to `p_family_id` (and is `ASSET` or `LIABILITY`).
- **Sign Convention:**
  - `ASSET`: `delta_paisa = debit_paisa - credit_paisa` (`+` = Money In, `-` = Money Out).
  - `LIABILITY`: `delta_paisa = credit_paisa - debit_paisa` (`+` = Charge/Borrowing increasing owed balance, `-` = Repayment decreasing owed balance).
- **Opening Balance:** Sum of all `POSTED` `journal_lines` for `p_account_id` with `entry_date < p_start_date`.
- **Statement Entries (`p_start_date <= entry_date <= p_end_date`):**
  - Aggregated per `journal_entry` (in case an entry ever touches the same account twice), ordered deterministically by `(entry_date ASC, created_at ASC, id ASC)` to compute `SUM(delta_paisa) OVER (ORDER BY entry_date ASC, created_at ASC, id ASC) + opening_balance_paisa` as `running_balance_paisa`.
  - Returns counterparty/category display name (`counterparty_name`), `tx_kind`, `description`, `attributed_member_id`, `member_name`, `entry_date`, `created_at`, `delta_paisa`, `running_balance_paisa`, `is_split` (when multiple funding accounts exist), and `fee_paisa` (if `TRANSFER` with fee).
  - Returned JSONB payload:
    ```json
    {
      "account": { "id": "...", "name": "...", "account_type": "ASSET", "subtype": "BANK", "balance_paisa": 51770275 },
      "start_date": "2026-12-01",
      "end_date": "2026-12-31",
      "opening_balance_paisa": 52000000,
      "total_in_paisa": 1000000,
      "total_out_paisa": 1229725,
      "closing_balance_paisa": 51770275,
      "entries": [ ... ]
    }
    ```

### 4.2 Transactions Screen — Account Filter (`lib/features/transactions/`)
- Add `accountId: String?` (with `clearAccountId` flag) to `TransactionFilter`.
- Update `SupabaseTransactionsRepository.listTransactions` and `DemoLedgerStore.listTransactions`:
  - When `filter.accountId != null`, filter entries to those having at least one `journal_line` with `account_id == filter.accountId`.
  - Compute `accountDeltaPaisa` for the filtered account on `JournalEntrySummary` (nullable `int?`, set when filtered by account) so the row displays the exact amount affecting that account (e.g., `-৳7,000` on a split payment, `-৳10,020` on a ৳10,000 transfer with ৳20 fee).
- Add a clean horizontal **Account Filter Row** (or compact selector chip bar with `সব অ্যাকাউন্ট / All Accounts` + liquid/credit/savings accounts) in `TransactionsScreen` right below the member filter chips.
- When an account is selected:
  - Display a compact **Account Filter Summary Strip** showing `In (+)`, `Out (-)`, `Net`, and a **"পূর্ণ স্টেটমেন্ট / Full Statement"** button navigating to `/accounts/$accountId/statement?month=${filter.yearMonth}`.

### 4.3 Dedicated Account Statement Screen (`lib/features/assets/account_statement_*.dart`)
- **Route:** `/accounts/:id/statement` in `lib/app.dart` (optional query param `month=YYYY-MM`).
- **Entry Points:**
  1. Tapping any account row on `AssetsScreen` (keeping the `⋮` menu button for Edit Account as-is).
  2. Tapping "Full Statement" from the `TransactionsScreen` account filter summary strip.
- **UI Layout (360px safe, `material_ui` tokens):**
  - AppBar with Account Name, subtype subtitle, **Date Range picker** icon, and **PDF / Print** icon.
  - Month switcher bar (`← ডিসেম্বর ২০২৬ →`) when in month mode, or active custom date range chip (`১ ডিসে – ১৭ ডিসে`) with reset-to-month button.
  - **Statement Summary Card:** 2×2 grid showing `Opening Balance`, `Closing Balance`, `Total In (+)` (green), `Total Out (-)` (red), respecting `privacyHideBalancesProvider`.
  - **Chronological Ledger List (newest-first display, running balance computed oldest-first):** Date headers + cards showing Category/Counterparty, Member + Note, Split/Fee badge if applicable, signed amount (`+৳...` / `-৳...`), and `ব্যালেন্স: ৳...` (`Bal: ৳...`) underneath.
  - Tapping a row opens `TransactionDetailSheet` (fetching full `JournalEntrySummary` or constructing/opening detail safely) and invalidates the statement provider if edited/voided.
- **PDF Export (`account_statement_pdf_builder.dart`):**
  - Classic statement HTML table (Date | Particulars / Category | Member | Out / Debit | In / Credit | Balance) with Opening & Closing summary header — reuses `Printing.convertHtml` on Android and `printHtmlDocument` on Web/iOS PWA.

### 4.4 What's Left to the Builder
- Exact widget keys for testing (`account_filter_chip_<id>`, `account_filter_summary_strip`, `open_account_statement_button`, `account_row_<id>`, `account_statement_screen`, `statement_pdf_button`, `statement_date_range_button`).
- Localization keys in `AppStrings` (Bangla & English).
- Full unit, widget, and rolled-back live SQL verification tests.
