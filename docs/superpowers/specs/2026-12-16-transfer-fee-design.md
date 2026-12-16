# Transfer Fee (Bank / MFS Charge) — Design Spec

**Date:** 2026-12-16  
**Project:** Family Finance (`C:\Users\rokib\Projects\family_finance`)  
**Status:** Approved by owner

## 1. Intent & Why
Money transfers in Bangladesh (e.g., bKash/Nagad cash-out to hand cash, ATM withdrawals from a bank account, inter-bank transfers) frequently carry a transaction fee. Today, recording a transfer with a fee requires posting two separate manual entries (`Transfer` + `Expense`). Adding an optional **Transfer Fee** field (defaulting to `0`) directly inside the Transfer flow lets users capture bank/MFS charges in one atomic step.

## 2. Goals, Non-Goals & Anti-Goals

### Goals
- Add an optional **Transfer Fee** (`ট্রান্সফার ফি`) input on `QuickEntrySheet` when `TxKind.transfer` is selected, initialized to `0` and equipped with `CalculatorButton`.
- **Extra-fee accounting (Owner-selected Option 1):** Destination receives the full `amount`; Fee is debited to the selected Expense category; Source account(s) are credited `amount + fee`.
- **Smart default fee category:** When `fee > 0`, reveal an editable `GroupedCategorySelectorField` pre-selected as:
  - `মোবাইল ব্যাংকিং ক্যাশ-আউট চার্জ` if the primary source account subtype is `MFS`,
  - `ব্যাংক অ্যাকাউন্ট ও কার্ড চার্জ` if the source is `BANK` or other,
  - falling back to `ঋণের সুদ ও ব্যাংক চার্জ` or the first active expense category.
- **Full compatibility with Split Transfers & Roles:** When Split Payment is enabled on a Transfer, `SUM(funding_splits)` must equal `amount + fee`. Both `HEAD` and `MEMBER` roles may attach a transfer fee to any transfer they are permitted to post.
- **Clear visibility & lossless Edit:**
  - `JournalEntrySummary` keeps `amountPaisa` as the transferred principal (excluding the `EXPENSE` fee debit line) and carries `feePaisa`, `feeAccountId`, and `feeAccountName`.
  - Transaction list rows (`TransactionsScreen`, `DashboardScreen`) show `⇄ ৳10,000` with a subtle `+৳185 ফি` / `+৳185 fee` cue (masked when privacy mode `hideAmount` is on).
  - `TransactionDetailSheet` shows Transfer Fee (amount + category name) and Total Deducted (`amount + fee`).
  - Editing (Void + Replace) pre-fills `amount`, `fee`, and `feeAccountId` without merging fee into amount.

### Non-Goals
- No hard-coded bank/MFS percentage rate tables (users can use the built-in `CalculatorButton`).
- No "deduct fee from transferred amount" mode (owner explicitly chose Extra fee).
- No changes to `INCOME`, `EXPENSE`, or `LOAN_BORROW` flows.

### Anti-Goals
- Never count the transfer principal as an expense in monthly/period reports or budgets (only the `fee` line hits `EXPENSE`).
- Never leave orphaned fee entries when a transfer is voided or edited.
- Never misidentify the fee expense category as the transfer destination account, even if `fee > amount`.

## 3. Approaches Considered

| Approach | Summary | Trade-offs | Decision |
|---|---|---|---|
| **Approach A: Single Compound `TRANSFER` Entry** | Add `p_fee_paisa` & `p_fee_expense_account_id` to `_post_transaction_internal` / `post_transaction` / `void_or_replace_transaction`. Posts 1 `journal_entries` row (`tx_kind = 'TRANSFER'`) with `Dr Dest = amount`, `Dr Fee Expense = fee`, `Cr Source(s) = amount + fee` (matching `LOAN_REPAYMENT` & `pay_credit_card_bill`). | Atomic Void/Edit; works natively with Split Transfers; reports/budgets already aggregate `journal_lines` by `account_type = 'EXPENSE'`. Fee stays attached to the Transfer row in lists rather than appearing as a separate red Expense row. | **Chosen** |
| **Approach B: Two Separate Entries (`TRANSFER` + `EXPENSE`)** | Post two independent `journal_entries` rows on submit. | Fee shows under Expense filter as a separate row, but Void/Edit is non-atomic and Split Transfers cannot cleanly attribute which source paid the fee. | Rejected |

## 4. UI Sketch (`QuickEntrySheet` — Transfer)

```text
[ খরচ | আয় | ট্রান্সফার* ]

পরিমাণ:           ৳ [ 10000              ] [🧮]
ট্রান্সফার ফি:     ৳ [ 0 (ঐচ্ছিক)         ] [🧮]   <-- initial '0'

── shown only when parsed fee > 0 ──
চার্জ ক্যাটাগরি:   [ মোবাইল ব্যাংকিং ক্যাশ-আউট চার্জ ▾ ]
মোট কাটবে:        ৳১০,১৮৫ (ট্রান্সফার ৳১০,০০০ + ফি ৳১৮৫)

যে অ্যাকাউন্ট থেকে: [ bKash ]  [ একাধিক অ্যাকাউন্ট ]
যে অ্যাকাউন্টে:     [ হাতের টাকা ]
```

## 5. Architecture & Builder Notes
- **Migration:** `supabase/migrations/202612030022_transfer_fees.sql` (appended to `supabase/setup_all_in_one.sql`). Explicitly `DROP FUNCTION IF EXISTS` prior overloads of `_post_transaction_internal` and `post_transaction` before recreating with `p_fee_paisa bigint DEFAULT 0, p_fee_expense_account_id uuid DEFAULT NULL` to prevent PostgREST `PGRST203`.
- **Dashboard & Ledger Parity:** Both `get_dashboard_summary` (`recent_entries`) and `SupabaseTransactionsRepository.listTransactions` (and `DemoLedgerStore._toSummary`) exclude `EXPENSE` debit lines from `TRANSFER` `amount_paisa`, prioritize non-`EXPENSE` destination for `secondary_account_name`, and expose `fee_paisa`, `fee_account_id`, `fee_account_name`.
