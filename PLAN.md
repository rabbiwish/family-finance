# Plan

Working rule (owner, 2026-12-11): every request is first added here. Code is written only when the
owner says so; each coding round then ends with a GitHub push, the server update (Supabase changes
and the live app version / update link) and a new APK with its Gofile link.

Status: `planned` → `in progress` → `done (version)`.

| # | Date | Request | Status |
|---|------|---------|--------|
| 1 | 2026-12-06 | Faster, reliable web deploy (checks in parallel, explicit GitHub Pages build); needs a GitHub sign-in with `workflow` scope or an edit on github.com | planned (blocked on owner) |
| 2 | 2026-12-08 | iPhone/web push: paste the Firebase Web Push VAPID key in Super Admin → Control | planned (owner action) |
| 3 | 2026-12-06 | Release signing keystore before the first Play Store upload | planned |
| 4 | 2026-12-13 | Personal lending/borrowing and safekeeping (ধার-দেনা ও আমানত) — see the design below | planned (waiting for "কোড করো") |

## #4 ধার-দেনা ও আমানত (personal dues and safekeeping) — design

**Why not reuse Loans / accounts:** Loans are for banks/NGOs (installments, interest, due day). Informal
lending among friends and relatives needs one place per person, partial returns, no interest, and a
running "I will get / I will give" balance. Making an account per friend by hand is too heavy.

**Accounting (double-entry stays exact; none of these is income or expense):**

| Event | Debit | Credit | Effect |
|---|---|---|---|
| I lend to someone | পাওনা (receivable, ASSET) of that person | cash/bank/MFS | net worth unchanged, cash down |
| They return (full or part) | cash/bank/MFS | পাওনা of that person | cash up |
| I borrow from someone | cash/bank/MFS | দেনা (payable, LIABILITY) of that person | cash up, liability up |
| I repay (full or part) | দেনা of that person | cash/bank/MFS | |
| Someone leaves money with me (আমানত রাখা) | cash/bank/MFS | আমানত (held for them, LIABILITY) | it is their money, not mine |
| I give their আমানত back | আমানত | cash/bank/MFS | |
| I leave money with someone (আমানত দেওয়া) | পাওনা (deposit with them, ASSET) | cash/bank/MFS | |
| I forgive a debt / it is lost | expense "অনাদায়ী/মাফ করা ধার" | পাওনা | only this hits expenses |
| They forgive what I owe | দেনা | income "মওকুফ হওয়া ধার" | only this hits income |

**Data:**
- New table `contacts` (family, name, phone optional, relation optional, note). Shared by the family.
- New account subtypes: ASSET `RECEIVABLE`, LIABILITY `PAYABLE`, LIABILITY `DEPOSIT_HELD`; each linked to
  a contact and created automatically the first time it is used (user never makes accounts by hand).
- New transaction kinds/subtypes for lend, collect, borrow, repay, deposit in/out, write-off; optional
  due date and note per entry. Supabase migration + RPCs with the same lock/permission rules as today.

**Screens:**
- Home tile and Accounts tile **"ধার-দেনা"** → list of people with net balance: green "পাবো ৳…",
  red "দেবো ৳…", amber "আমানত ৳…"; totals at the top; search; settled people folded away.
- Person page: running history (date, what, amount, balance after), buttons **ধার দিলাম / ফেরত পেলাম /
  ধার নিলাম / ফেরত দিলাম / আমানত**, partial amounts allowed, "share reminder" text (WhatsApp/SMS) in
  Bengali, mark settled / write off.
- Quick entry (+): a "ধার-দেনা" type with a person picker (add a new person inline).
- Home to-do card: dues past their due date. Optional push/local reminder on the due date.
- Reports/PDF: totals receivable / payable / held in the balance sheet; a "ধার-দেনা" section listing
  open balances per person. Home net worth stays correct automatically.
- Cash shown as "নিজের টাকা" can exclude আমানত held for others (shown separately) so it is not spent by mistake.

**Kept as is:** formal Loans (`/loans`) for bank/NGO loans with installments and interest.

**Open choices for the owner (defaults in brackets):**
1. Visibility: can every member see all dues, or only the member who lent/borrowed? [all members see, entries show who did it]
2. Should আমানত held for others be hidden from "available cash" on Home? [yes, shown separately]
3. Reminder on due date: Home to-do only, or also a phone notification? [both]

**Delivery when coded:** migration + RPCs → app (models, repository, screens, quick entry, reports, demo
data, tests) → GitHub push → server update (migration applied, app version/link) → APK next version.
