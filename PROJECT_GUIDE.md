# Family Finance — Project Guide for Humans and AI Assistants

> **Read this file first.** It explains what the project is, how it is built, how to run/deploy it,
> the conventions to follow, and a chronological **Prompt Log** of every change request and what was done.
>
> **Rule for any AI/developer working here:** after finishing each user request, append a new entry to
> the [Prompt Log](#7-prompt-log-newest-at-the-bottom) (see the template there) and update any section
> above it that became outdated (features, RPCs, routes, migrations). Commit this file together with the change.
>
> The project owner writes in **Bengali**; reply to them in Bengali. Code, commits and this guide are in English.

---

## 1. What this project is

**Family Finance** is a double-entry household accounting app for a family.

- One **family** has a **Head** (full control) and **Members** (limited). Each user belongs to at most one
  active family at a time (enforced by a unique partial index).
- Money is tracked with real double-entry bookkeeping: every transaction is a balanced `journal_entries`
  row with `journal_lines` (debit = credit). Amounts are stored as integer **paisa** (1/100 of a unit).
- Delivered as an **Android APK** and an **iPhone-installable Web PWA** (Flutter web on GitHub Pages).
- UI languages: **Bengali and English** (default English). Default currency USD, with a 60-currency picker
  (family's own symbol, e.g. `৳`).
- Backend: **Supabase** (Postgres + Auth + Row-Level Security + SECURITY DEFINER RPCs). There is no custom server.

## 2. Tech stack and key packages

| Area | Choice |
|---|---|
| Framework | Flutter (Dart SDK `^3.14.0`), package `material_ui`, state with **Riverpod 3** (`flutter_riverpod`) |
| Routing | `go_router` (auth + membership guard in `lib/app.dart`) |
| Backend | `supabase_flutter`, Google Sign-In (`google_sign_in`) and email/password |
| Charts / PDF | `fl_chart`, `pdf` + `printing` (Bengali HTML-style monthly PDF), `share_plus` |
| QR | `qr_flutter` (invite), `mobile_scanner` (join by scan) |
| Misc | `shared_preferences` (locale/cache), `uuid` (idempotency keys), `intl` |

## 3. Running, building, deploying

Prerequisites: Flutter SDK, Git. Config is passed at compile time via `--dart-define`:

| Define | Meaning |
|---|---|
| `SUPABASE_URL` | `https://zykgejuawsuouuuhhucf.supabase.co` (Supabase project id `zykgejuawsuouuuhhucf`, name `family-finance`) |
| `SUPABASE_ANON_KEY` | the project's **publishable** key (public by design; it is already in `.github/workflows/deploy-web.yml`). Data is protected by login + RLS |
| `GOOGLE_WEB_CLIENT_ID` | optional, for Google Sign-In |
| `DEMO_MODE=true` | runs fully offline with an in-memory ledger (`lib/core/demo/demo_ledger_store.dart`), no backend needed |

```powershell
flutter pub get
flutter analyze            # must be clean: CI treats warnings as failures
flutter test               # all tests must pass

# Offline demo (no backend):
flutter run --dart-define=DEMO_MODE=true

# Real backend:
flutter run --dart-define=SUPABASE_URL=https://zykgejuawsuouuuhhucf.supabase.co --dart-define=SUPABASE_ANON_KEY=<publishable key>

# Android release APK:
flutter build apk --release --dart-define=SUPABASE_URL=... --dart-define=SUPABASE_ANON_KEY=...
# output: build/app/outputs/flutter-apk/app-release.apk (copied to family-finance-<version>.apk, e.g. family-finance-1.0.1.apk)
```

**Web PWA (iPhone):** every push to `main` runs `.github/workflows/deploy-web.yml`
(analyze → test → `flutter build web --base-href /family-finance/` → stamp build id → publish to `gh-pages`).
Live at **https://rabbiwish.github.io/family-finance/** (repo `rabbiwish/family-finance`).
The workflow replaces `__BUILD_ID__` in `web/index.html`, appends `?v=<sha>-<run>` to `main.dart.js` and
writes `build.json`; `web/index.html` polls `build.json` (on open, on foreground, every 60 s) and reloads
itself when the build changes, because GitHub Pages caches files ~10 minutes and iOS home-screen apps keep
old files. Users therefore do not need to delete/re-add the PWA (which would force a new login).

**APK distribution (GitHub Releases + In-App Auto-Updater):** after each APK build, publish an official GitHub Release on `rabbiwish/family-finance` (`gh release create v<version> family-finance-<version>.apk --repo rabbiwish/family-finance --title "Family Finance v<version>" --notes "..."`) instead of uploading to Gofile. Android builds (`v1.1.1+`) automatically check `https://api.github.com/repos/rabbiwish/family-finance/releases/latest`, show an in-app update dialog + `SoftUpdateBanner` + Settings "Check for Updates", download the `.apk` with a live progress bar, and launch Android's native package installer (`FileProvider` + `ACTION_VIEW`).
Latest built APK: **1.6.5** (build 66), GitHub release https://github.com/rabbiwish/family-finance/releases/tag/v1.6.5 (direct APK: https://github.com/rabbiwish/family-finance/releases/download/v1.6.5/family-finance-1.6.5.apk). Play bundle (upload key), older: C:\Users\rokib\.family-finance-keys\family-finance-1.4.8.aab.

**Design-first rule (owner's permanent rule):** Before implementing any new UI or feature prompt, always present **5–6 visual design options** first and wait for the owner's selection before writing implementation code.

**Google Login (Android + iPhone/Web):** Enabled end-to-end via Firebase project `family-finance-app-bd` (`external_google_enabled = true`, `external_google_skip_nonce_check = true`, `site_url = https://rabbiwish.github.io/family-finance/`). Web Client ID `1041244450810-63gv50ul0n9ghg73msols36vrmblg8o6.apps.googleusercontent.com` is the built-in default in `lib/core/supabase/supabase_client_provider.dart` (`kDefaultGoogleWebClientId`), and Android SHA-1/SHA-256 certificates are synced in `android/app/google-services.json`. New users authenticate directly via Google (email sign-up removed); existing email users retain an optional collapsible email/password sign-in section.

**Firebase & Push Notifications:** Firebase project `family-finance-app-bd` (project number `1041244450810`) powers FCM on Android (`android/app/google-services.json`, `com.familyfinance.family_finance`) and Web/iOS PWA (`lib/core/firebase/firebase_options.dart`, `web/firebase-messaging-sw.js`). Server push dispatch uses Supabase Edge Function `send-push-notification` (`verify_jwt: false` in gateway with strict in-function JWT + `is_app_admin()` enforcement and `FIREBASE_SERVICE_ACCOUNT_JSON` Supabase secret). Optional Web Push VAPID public key (from Firebase Console → Project Settings → Cloud Messaging) can be pasted anytime in the Super Admin Control Panel without rebuilding the app.

**Official app logo (permanent branding):** Option 2 (**Family Roof & Wallet** — Teal gradient with white folded wallet, house roof, and 3 family members). Canonical 1024×1024 master file lives at `assets/branding/app_icon.png` and must always be used across all future Android (`mipmap-*/ic_launcher.png`, `ic_launcher_foreground.png`, `mipmap-anydpi-v26/ic_launcher.xml`), Web / iPhone / iPad PWA (`web/favicon.png`, `web/icons/apple-touch-icon.png`, `Icon-192.png`, `Icon-512.png`, `Icon-maskable-*.png`), Play Store listings, and in-app branding (`LoginScreen`, web loading splash).

**Version numbers (owner's rule, for the Play Store):** the APK of 2026-12-06 (formerly "v17") is
**1.0.0**; the old v1–v17 numbering is retired. Every later APK build bumps `version:` in `pubspec.yaml`
before building: the patch digit goes 0→9 and then rolls into the minor digit
(1.0.0 → 1.0.1 → … → 1.0.9 → 1.1.0 → 1.1.1 → … → 1.1.9 → 1.2.0 …), and the build number after `+`
(Android `versionCode`, which Play requires to always increase) goes up by 1 each time:
1.0.0+1, 1.0.1+2, 1.0.2+3 … Name the file `family-finance-<version>.apk`.
Note: release builds are still signed with the debug key (`android/app/build.gradle.kts`); a Play Store
upload needs a private upload keystore first.

**Database changes:** add a file in `supabase/migrations/` (name `YYYYMMDDNNNN_description.sql`), apply it to the
Supabase project, and append the same SQL to `supabase/setup_all_in_one.sql` (single-file bootstrap for a fresh project).
SQL tests live in `supabase/tests/`.

## 4. Repository map

```
lib/
  main.dart, app.dart          entry, providers wiring, GoRouter (guards)
  core/
    models/accounting_models.dart   enums (MemberRole, AccountType/Subtype, TxKind...), FamilyAccount, FamilyMember, ...
    money/                          paisa_formatter.dart (format/parse), world_currencies.dart
    l10n/app_strings.dart           Bengali/English strings (AppStrings.of(locale))
    supabase/supabase_client_provider.dart   config, client, appLocaleProvider, privacy toggle
    theme/app_theme.dart            AppColors, AppTheme (fintech lavender/indigo look)
    cache/, demo/, widgets/         local cache, DEMO_MODE store, category pickers/icons
  features/
    auth/            login (Google/email)
    onboarding/      create family, join by QR, current membership provider
    dashboard/       summary, donut chart, privacy toggle, monthly selector
    transactions/    quick entry sheet, ledger list, detail sheet, void/replace
    assets/          accounts overview, Head account sheets (add/edit/revalue/delete), repository
    investments/     FDR / savings certificate / DPS tracking (see §6)
    credit_cards/    credit card limit, statement/due dates, bill payment with late interest (see §6b)
    planning/        monthly budgets, projects & tasks, shopping lists, market item catalog
    reconciliation/  daily cash reconciliation (batch posting)
    reports/         monthly cumulative report, trend chart, PDF
    notifications/   push notification service (`PushNotificationService`) + inbox (`NotificationsScreen`)
    admin_control/   Super Admin Control Center (`/admin`), `RemoteControlGate`, live banners, feature flags
    updater/         GitHub Releases in-app auto-updater for Android (Web-safe conditional export, progress dialog, native `MethodChannel`)
    settings/        language/currency, categories, month lock, QR invite, members & management, reset, push toggles
    shell/           bottom-nav shell (Home, Transactions, Assets, Reports) + center "+" quick entry
supabase/
  migrations/*.sql, setup_all_in_one.sql, tests/*.sql
test/               widget/unit tests mirroring lib/
web/                PWA shell (index.html with update checker, manifest)
.github/workflows/deploy-web.yml
docs/superpowers/   original design spec and implementation plan (2026-12-03)
```

Pattern per feature: an abstract `*Repository` + `Supabase*Repository` implementation (PostgREST reads, RPC writes),
Riverpod providers (`FutureProvider` for reads), screens/sheets as `ConsumerWidget`s. After mutations call the
matching `invalidateAfter...` helper so ledger views refresh. New repository methods must also be stubbed in
`DemoLedgerStore` and in test fakes that implement the interface.

## 5. Domain model and rules

**Roles.** `HEAD`: everything (accounts, assets, categories, month lock, invites, investments, reset, delete family).
`MEMBER`: record income/expense/transfers only from own or joint liquid accounts, void/edit own entries within 24 h.

**Account types / subtypes** (`accounts` table): `ASSET` (`CASH`, `BANK`, `MFS` = "liquid"; `SAVINGS`, `FIXED_ASSET`),
`LIABILITY` (`LOAN`, `CREDIT_CARD`), `EQUITY` (`SYSTEM_EQUITY`: *Opening Balance Equity*, *Asset Revaluation Reserve*),
`INCOME`/`EXPENSE` (`CATEGORY`, two-level via `category_group`). Accounts may have an `owner_member_id` (NULL = joint).

**Transaction kinds** (`tx_kind`): `INCOME`, `EXPENSE`, `TRANSFER` (subtypes `MEMBER_TRANSFER`, `SELF_TRANSFER`,
`SAVINGS_CONTRIBUTION`, `ASSET_PURCHASE`, `CREDIT_CARD_PAYMENT`), `LOAN_BORROW`, `LOAN_REPAYMENT`, `OPENING_BALANCE`, `REVALUATION`.

**Invariants.** Entries are idempotent through `client_tx_id` (unique per family); never edited in place, only voided
(`status='VOIDED'`) or replaced; a deferred trigger enforces debit = credit; months can be locked **sequentially**
(`monthly_locks`) and no entry may be created/voided in a locked month (`_assert_entry_date_unlocked`).

**Supabase RPCs** (all `SECURITY DEFINER`, executed as `authenticated`; errors are raised as `CODE: message`
and mapped to localized text in the UI):
`create_family`, `create_family_invite`, `revoke_family_invite`, `join_family_by_invite`, `remove_family_member`,
`leave_family`, `delete_family`, `update_family_settings`, `post_transaction`, `void_or_replace_transaction`,
`create_account`, `update_account`, `revalue_asset` (also sets balance of cash/bank/MFS via Opening Balance Equity),
`delete_account`, `toggle_month_lock`, `reset_family_financial_data`, `get_dashboard_summary`, `get_monthly_report`,
budgets (`upsert_monthly_budget`, `get_monthly_budgets`, `copy_previous_month_budgets`), projects/tasks
(`create_project`, `update_project`, `create_project_task`, `update_project_task`, `tag_entry_project`,
`get_projects_overview`), shopping (`create_shopping_list`, `upsert_shopping_item`, `delete_shopping_item`,
`delete_shopping_list`, `post_shopping_list_to_ledger`, `get_shopping_lists`), category seeding, and the investment
RPCs below.

**Migrations (in order):** 001 core schema+RLS · 002 onboarding RPCs · 003 ledger RPCs · 004 reporting RPCs ·
005 budgets/projects/shopping · 006 expense category hierarchy · 007 income category hierarchy · 008 default USD ·
009 reset financial data · 010 delete account + full reset · 011 leave/delete family · 012 set liquid account balance ·
013 delete shopping list · 014 investments · 015 investment opening balance · 016 credit cards.

## 6. Investments feature (FDR, savings certificates, DPS)

Added 2026-12-06. Entry points: Home feature grid "Investments" tile or Accounts tab "Investments" tile → routes `/investments` and `/investments/:id`.

- **Tables:** `investments` (settings linked 1:1 to a `SAVINGS`/`FIXED_ASSET` asset account: kind
  `FDR|SANCHAYAPATRA|DPS|OTHER`, principal, `rate_percent`, `tds_percent`, `payout_frequency`
  `MONTHLY|QUARTERLY|HALF_YEARLY|YEARLY|AT_MATURITY`, start/maturity dates, DPS `installment_paisa` and
  `expected_maturity_interest_paisa`, payout/income/TDS account ids, status `ACTIVE|MATURED|CLOSED`, notes) and
  `investment_payments` (recorded interest/installment/maturity, linked to the journal entry). RLS: members can read; all writes via RPC, Head only.
- **RPCs:** `save_investment` (create new account + optional funded purchase, or link an existing account, or edit every field),
  `record_investment_payment`, `undo_investment_payment` (voids the entry, frees the period), `delete_investment`
  (removes settings only; account and ledger stay).
- **Accounting:** interest = `INCOME` entry: Dr bank (net), Dr TDS **expense** category, Cr income category (gross).
  DPS installment = `TRANSFER`/`SAVINGS_CONTRIBUTION` bank → DPS account. Maturity = Dr bank, Dr TDS, Cr investment account (principal), Cr income (interest).
  DPS interest is recognised only at maturity (user enters the expected total interest).
- **Variable DPS:** leave the monthly installment blank (0) when deposits vary or months are skipped; no per-month rows are generated and every deposit is recorded ad hoc ("Add installment", any amount, any date). A fixed installment generates a monthly schedule that can still be skipped.
- **Already-running investments:** link an existing account ("already exists") or create a new one without choosing a funding account; the initial amount (DPS "initial deposit" or principal) is then posted as an `OPENING_BALANCE` against *Opening Balance Equity* and does not touch any bank account. With a funding account it is a normal transfer.
- **Schedule** is computed client-side in `investment_models.dart` (`buildSchedule`): interest per period =
  `principal × rate × months/12`, TDS = `gross × tds%`; unrecorded items older than 60 days show as "earlier — not recorded"
  and are not treated as overdue. Rates/TDS are user-entered (government rates change); nothing is hard-coded.
- **UI files:** `investments_screen.dart` (overview + cards), `investment_detail_screen.dart` (details, schedule, Head actions),
  `investment_sheets.dart` (create/edit form and payment sheet), `investment_repository.dart`, `investment_models.dart`.

## 6b. Credit cards

Added 2026-12-06. Entry points: Home feature grid "Credit cards" tile or Accounts tab "Credit cards" tile → route `/credit-cards`.

- **Accounting principle:** the card limit is the bank's money, never an asset. A card is a `LIABILITY`/`CREDIT_CARD` account whose balance is what the family owes; spending on the card is a normal expense paid from it (Dr expense, Cr card). "Bank limit left" = limit − owed is informational only and is not counted in net worth.
- **Table `credit_cards`** (settings linked 1:1 to the liability account): `bank_name`, `credit_limit_paisa`, `statement_day` (bill generated, e.g. 26), `due_day` (payment deadline; falls in the next month when it is before the statement day). RLS: members read, Head writes via RPC.
- **RPCs:** `save_credit_card` (create new card account with optional opening owed amount via *Opening Balance Equity*, link an existing card account, or edit everything incl. name), `pay_credit_card_bill` (Dr card for the bill amount + Dr expense category for late interest/fees, Cr bank/cash; amount cannot exceed what is owed; interest only is booked as an `EXPENSE`; no percentages — the owner types the actual interest charged), `delete_credit_card` (settings only).
- **Client logic (`credit_card_models.dart`):** `computeCardStatus` derives owed, limit left, utilisation, last/next statement date, statement balance (owed minus activity after the statement date), amount paid since, bill outstanding, due date and overdue flag from the card's ledger lines.
- **UI:** `credit_cards_screen.dart` (summary, per-card tiles, Head buttons Pay bill / Edit / Remove settings, "Set up" for card accounts without settings), `credit_card_sheets.dart` (form and pay-bill sheet). Shared sheet widgets `SheetShell`, `SheetErrorBanner`, `AccountDropdown` live in `investments/investment_sheets.dart`.

## 6c. Loans

Added 2026-12-06. Entry points: Home feature grid "Loans" tile or Accounts tab "Loans" tile → route `/loans`.

- **Table `loans`** (migration 017, settings linked 1:1 to a liability account): lender name, installment amount, installment day, optional end date. RLS: members read, Head writes via RPCs `save_loan` and `delete_loan`.
- **Money movement** reuses quick entry: "Borrow money" (LOAN_BORROW) and loan repayment (LOAN_REPAYMENT, interest booked as expense). `showQuickEntrySheet` accepts `initialKind`, `initialLoanAccountId`, `initialAmountPaisa` to prefill.
- **UI:** `lib/features/loans/` (`loan_models`, `loan_repository`, `loan_sheets`, `loans_screen`); upcoming installments show in the Home to-do card.

## 6d. ধার-দেনা ও আমানত (personal dues)

Added 2026-12-13 (1.0.8). Entry points: Home tile "Dues" ('quick_action_dues', flag `personal_dues`), Accounts tab tile ('open_dues_button'), the + sheet pill "ধার-দেনা", Home to-do card. Route `/dues`.

- **DB** (migrations 022 + 023): enum values `RECEIVABLE` (ASSET), `PAYABLE` and `DEPOSIT_HELD` (LIABILITY), transfer subtype `PERSONAL_DUE`; table `personal_contacts` (name, phone, relation, note, due_date, is_archived, links to the three per-person accounts, created on first use and named "পাওনা: / দেনা: / আমানত: <name>"). RPCs: `save_personal_contact`, `record_personal_due` (actions LEND, COLLECT, DEPOSIT_GIVE, DEPOSIT_RECEIVE, BORROW, REPAY, HOLD_IN, HOLD_OUT, WRITE_OFF, FORGIVEN; reducing actions cannot exceed the open balance; month-lock and member own/joint-account rules apply), `list_personal_dues`, `get_personal_due_history`. Lending/borrowing/deposits are TRANSFER entries; WRITE_OFF is an EXPENSE to category "অনাদায়ী ধার", FORGIVEN an INCOME to "মওকুফ হওয়া ধার" (both auto-created). Due date is set on lend/borrow and cleared once nothing is owed.
- **App** `lib/features/dues/`: `dues_models` (`DueAction`, `DueContact`, `DueHistoryItem`, `DuesSummary`), `dues_repository` (Supabase + `InMemoryDuesRepository` used by the demo build and tests, `duesProvider`, `dueHistoryProvider`, `invalidateAfterDueMutation`), `dues_sheets` (person form, entry form, + sheet quick flow), `dues_screen` (list with totals/search/settled fold, person page with actions, history and a share-reminder text). Dues entries are edited with their own form: tap a history row on the person page (Edit / Delete) or Edit in the transaction detail sheet; `edit_personal_due` (migration 024) voids the old entry and re-records the same person+action with the new amount, account, date, note and return date, linking `replaces_entry_id`; `get_personal_due_entry_contact` finds the person for an entry. Receivables show as their own group in the report balance sheet and PDF; payable/held appear with liabilities. Dues accounts are hidden from the normal account lists but count in net worth.
- **Reminders:** Home to-do shows dues due within 3 days or overdue; Android schedules a 9:00 local notification on each due date (`PushNotificationService.scheduleDueReminders`, refreshed whenever `duesProvider` changes). The manifest now declares the flutter_local_notifications scheduled/boot receivers (also needed by the daily reminder, which could not fire before).

## 7. Prompt Log (newest at the bottom)

Template for new entries:

```
### YYYY-MM-DD — <short title>
**Prompt (summary):** what the owner asked.
**What was done:** files/areas changed, migrations, behaviour.
**Verification / notes:** tests run, deployment, caveats, commit hash.
```

### 2026-12-03 — Foundation (design, database, app scaffold)
**Prompt (summary):** Build a family finance double-entry app (Flutter + Supabase).
**What was done:** Design spec and plan in `docs/superpowers/`. Core schema with RLS and deferred balance trigger; onboarding, ledger (void/replace, revaluation, month lock) and reporting RPCs; Flutter scaffold, fintech theme, paisa formatter, accounting models; Google/email auth, family setup and QR join.
**Notes:** commits `9e2229d`…`7d27e5a`.

### 2026-12-04 — Core UI
**What was done:** Dashboard with donut chart and floating nav shell; quick entry sheet, date-grouped ledger and detail sheet; assets overview, dark-navy settings, QR invite, categories and month lock; monthly cumulative reports with Bengali PDF; interactive offline `DEMO_MODE`. Fixes to ledger pagination ordering.

### 2026-12-05 — Planning, categories, localisation, reconciliation
**What was done:** Monthly budgets, projects/tasks, shopping lists with 250-item Bangla/English market autocomplete (migration 005); 13-group expense and 7-group income category hierarchies with icons and grouped pickers (006, 007); default English + USD with 60-currency picker (008); Daily Cash Reconciliation with idempotent batch posting; sample planning data in demo store.

### 2026-12-06 — iPhone PWA
**Prompt (summary):** Make it usable on iPhone like a previous reference app.
**What was done:** Enabled Flutter web, iOS standalone manifest, GitHub Actions deploy to GitHub Pages (`deploy-web.yml`).

### 2026-12-06 — Reset All Data and delete account
**Prompt (summary):** Add "Reset All Data" in Settings; reset should also remove accounts; allow deleting accounts; auto commit/push on every change.
**What was done:** `reset_family_financial_data`, `delete_account` RPCs (migrations 009, 010); Head-only Danger Zone in Settings and delete-account in Assets; standing rule to commit and push every change (web auto-deploys).

### 2026-12-06 — Leave/delete family and join another family via QR
**Prompt (summary):** Every logged-in user must be able to leave or delete their family and join another by scanning a QR code.
**What was done:** Migration 011 (`leave_family`, `delete_family`; Head with other members gets `HEAD_HAS_MEMBERS`); `family_membership_repository.dart`; router sends users without membership to `/setup`.

### 2026-12-06 — Members & Management sheet
**Prompt (summary):** Put those three options inside Settings → Family & Admin → Members & Management, above the member list; Head can remove members, anyone can leave.
**What was done:** `settings_screen.dart` `_MembersManagementSheet` (join other family, leave, delete family (type `DELETE` to confirm), active/former members, Head "Remove"). Fixed a failing CI run (analyzer warnings: unnecessary `!`, `?.`, `??`) and a test that needed `ensureVisible` for the logout button.
**Notes:** CI treats analyzer warnings as failures — keep `flutter analyze` clean before committing.

### 2026-12-06 — Set current balance of cash/bank/MFS
**Prompt (summary):** Hand cash and bank accounts could not be given an initial value; allow editing the balance.
**What was done:** Migration 012 extends `revalue_asset` to `CASH/BANK/MFS` (posts `OPENING_BALANCE` against *Opening Balance Equity*); Edit Account sheet gets a balance field (`edit_account_balance_input`).

### 2026-12-06 — Delete open shopping lists
**Prompt (summary):** Mistakenly created shopping lists cannot be deleted.
**What was done:** Migration 013 `delete_shopping_list` (any active member, OPEN lists only); trash button on open list cards (`delete_shopping_list_<id>`); stubs in demo store and test fakes.

### 2026-12-06 — Gofile APK links
**Prompt (summary):** Upload APKs to Gofile (fast) and always send the download link after every build.
**What was done:** Process rule recorded (see §3). Latest APK v13.

### 2026-12-06 — iOS PWA not updating
**Prompt (summary):** The iPhone web app does not pick up changes; deleting and re-adding forces re-login. What can be done?
**What was done:** Cache-busting build id in the deploy workflow, `build.json`, and an in-page update checker in `web/index.html` (commit `8bae4fd`). One-time manual refresh needed on a phone that still has the old loader; afterwards updates arrive within ~1 minute of opening/foregrounding.
**Notes:** not tested on a physical iPhone.

### 2026-12-06 — Investments (FDR, savings certificates, DPS)
**Prompt (summary):** Track investments that pay profit periodically with TDS withheld. After discussion the owner chose: existing FDRs and a DPS already exist as accounts with balances, so they must be linkable without double-counting; payout frequency selectable (monthly, quarterly, half-yearly, yearly, at maturity); TDS booked as an **expense**; DPS interest recognised only at maturity; Head has full edit control over everything.
**What was done:** Migration 014 (tables `investments`, `investment_payments`, RPCs `save_investment`, `record_investment_payment`, `undo_investment_payment`, `delete_investment`); new `lib/features/investments/` module (overview, detail with schedule, create/edit and payment sheets); routes `/investments`, `/investments/:id`; "Investments" button on the Assets tab; unit tests in `test/features/investments/investment_models_test.dart`.
**Verification / notes:** analyze clean, 125 tests passing; RPCs exercised against the real database inside a rolled-back transaction (create+fund, interest, duplicate block, idempotent replay, undo/re-record, maturity, DPS, balanced entries, delete keeps account); deployed build `e747d8f-9`. No APK built yet for this feature. Government rates/TDS are not hard-coded.

### 2026-12-06 — This guide
**Prompt (summary):** Create a markdown file in the project that records, after every prompt, what was done, so any AI can read it and understand the whole project.
**What was done:** Created `PROJECT_GUIDE.md` (this file) and linked it from `README.md`. From now on every request appends an entry here.

### 2026-12-06 — Guide must be updated after every prompt
**Prompt (summary):** Every prompt the owner gives must be followed by an update of this markdown file, so it keeps getting newer and more complete.
**What was done:** Confirmed as a permanent working rule (also stored in the assistant's memory): after each request, append a Prompt Log entry here, refresh any outdated section above, and commit/push it together with the change.
**Verification / notes:** documentation only, no code changed.

### 2026-12-06 — DPS with variable installments and already-running DPS
**Prompt (summary):** A DPS may be opened with an initial deposit, its monthly installment may be variable (pay what is possible, skip months), and a DPS may already be running (e.g. one installment already paid) so its amount must be kept as an opening balance.
**What was done:** Migration 015 replaces `save_investment`: creating a new investment account without a funding account and with an amount > 0 posts an `OPENING_BALANCE` entry (no bank deduction). Form: DPS shows "Initial deposit (optional)" for new accounts, installment label "blank = variable", funding dropdown option "Do not deduct (already running — opening balance)". `buildSchedule` skips generated installment rows when `installmentPaisa == 0`; detail screen shows "Variable". Extra unit test added.
**Verification / notes:** analyze clean, tests pass; rolled-back DB run confirmed opening balance without bank movement, three different-sized ad-hoc deposits, maturity, all entries balanced.

### 2026-12-06 — Credit cards (limit is the bank's money, bill dates, late interest)
**Prompt (summary):** Update the credit card system for Bangladesh-style cards: the limit (e.g. 2 lakh at a bank) is the bank's money, not the family's asset; money spent on the card is a liability; the bill is generated on a user-chosen day each month (e.g. 26–27) and must be paid by a due date; if not paid, interest is charged — the owner enters the actual interest when settling (no percentage math). Loans will be updated next.
**What was done:** Migration 016 (`credit_cards` table, RPCs `save_credit_card`, `pay_credit_card_bill`, `delete_credit_card`); new `lib/features/credit_cards/` module (models with statement/due-date math, repository, screen, form and pay-bill sheets); route `/credit-cards` and "Credit cards" button on the Assets tab; unit tests for the date/status logic. Existing card accounts can be given settings through "Set up".
**Verification / notes:** analyze clean, 132 tests pass; rolled-back DB run: opening owed, overpayment blocked, payment with interest (bank delta = bill + interest, owed reduced by bill only), interest-only charge, settings edit, all entries balanced, delete keeps the account. Pending: Loans update (separate request), APK not rebuilt.

### 2026-12-06 — Calculator button on every cash input
**Prompt (summary):** Wherever cash is entered, put a calculator button beside the field so amounts can be computed with + − × ÷ and the result filled into the field.
**What was done:** New `lib/core/widgets/calculator.dart`: `evaluateExpression` (safe recursive-descent parser: precedence, parentheses, decimals, Bengali digits, commas, `x`/`*`/`/`, divide-by-zero → null), `formatCalculatorResult` (rounds to 2 decimals, trims zeros), `CalculatorButton` (a `suffixIcon` that opens a keypad bottom sheet seeded with the field's current text and writes the result back, then calls `onApplied` so live totals refresh) and `showCalculatorSheet`. Wired into every money field: quick entry (amount, interest), account opening balance / revalue / current balance, credit card (limit, opening owed, bill amount, interest), investments (principal, installment, expected interest, gross/TDS/principal payment), planning (category budget, project budget, project items, shopping estimated price, shopping item amount), daily cash reconciliation (opening/closing, draft item). Percent, quantity and day fields deliberately have no calculator. Rule for new screens: any money `TextField` should get `suffixIcon: CalculatorButton(controller: ...)`.
**Verification / notes:** analyze clean, 137 tests pass (new `test/core/widgets/calculator_test.dart`). Not yet in an APK.

### 2026-12-06 — Credit cards entry point was missing
**Prompt (summary):** Owner could not find where to set up a credit card.
**What was done:** The `/credit-cards` route existed but the "Credit cards" button on the Assets tab (`open_credit_cards_button`, below the Investments button) had never been committed. Added it. Path: Assets tab → Credit cards → add card / "Set up" on an existing card account.
**Verification / notes:** analyze clean, tests pass.

### 2026-12-06 — UI audit and redesign options (no code yet)
**Prompt (summary):** The UI is not user-friendly and feels chaotic on several pages; analyse in detail what would make it clean and friendly, look at comparable apps on the stores, and make demo images to choose from.
**What was done:** Code audit of the UI: ~20 different font sizes (10.5–32), 271 inline `TextStyle`s, 93 hard-coded colours outside `app_theme.dart`, 12 different corner radii; features reachable only through scattered buttons (investments/credit cards on Assets, planning/reconciliation as dashboard tiles) — the missing credit-card button showed how easy entries get lost; Home stacks five cards with no "what needs attention" view; mixed English/Bengali labels; very long screens/sheets (quick entry, reconciliation, settings each 1.8–2.4k lines). Proposed one structure for all options: bottom nav Home · Transactions · (+) · Planning · Accounts; an Accounts hub holding cash/bank/MFS, investments, credit cards and loans; a "to do" card on Home (card bill due, DPS installment, cash reconciliation); reports and settings in the top-right. Made a private design canvas with three styles (A calm/clean, B familiar tile grid, C dark premium), each with Home and Accounts screens. Waiting for the owner to pick a style before implementing (design tokens first, then screens).
**Verification / notes:** no app code changed; mockups use sample numbers and generic account names.

### 2026-12-06 — UI redesign, option B (teal, tile grid)
**Prompt (summary):** Option B looks good — implement it.
**What was done:** Brand colour changed from indigo to teal (`AppColors.indigoStart` `#0B6E5F`, `indigoEnd` `#0E8A76`, `royalBlue` `#0D9488`, lighter green-grey canvas; names kept, so every screen picked it up); PDF report, web splash and PWA manifest colours updated too. Bottom navigation is now Home · Transactions · (+) · Planning · Accounts as a full-width bar (`selectedShellTabProvider`: 0 Home, 1 Transactions, 2 Planning = `PlanningHubScreen(embedded: true)`, 3 Accounts = `AssetsScreen`). Reports moved off the nav to a new route `/reports` (`ReportsPage`), opened from the Home header button and the feature grid. Home (`dashboard_screen.dart`): teal header band holding greeting, reports/settings buttons, month switcher and the net-worth/income/expense summary (`NetWorthHeroCard(flat: true)`); an overlapping white 8-tile feature grid (`widgets/home_sections.dart` → `HomeFeatureGrid`: budgets, shopping, projects, cash check, investments, credit cards, loans → Accounts tab, reports; keys `quick_action_*`); a "To do" card (`HomeTodoCard`: card bills overdue or due within 7 days, active DPS with no deposit this month; hidden when empty); then recent transactions and the spending donut. The accounts summary card left Home (lives on Accounts). Accounts tab: the two outlined buttons became a 2×2 tile grid (money, investments → `/investments`, credit cards → `/credit-cards`, loans) with counts and totals. Helper `openAppRoute` pushes a go_router path or falls back to `Navigator` in widget tests.
**Verification / notes:** analyze clean, 137 tests pass (tests updated for the new tab labels, removed Home account rows, Accounts tile totals, scrolling to the add-account button). Checked a DEMO_MODE web build in a 375 px browser: Home, Accounts, Planning tab and Reports page render without overflow. Still to do in later passes: unify remaining hard-coded font sizes/colours screen by screen, loans screen, APK rebuild.

### 2026-12-06 — Fix limitations, production readiness
**Prompt (summary):** Fix the listed limitations and make the app production ready.
**What was done:** Added the missing Loans page (migration 017 applied to the DB and appended to `setup_all_in_one.sql`, route `/loans`, Home and Accounts tiles, installments in the Home to-do card, quick-entry prefill). Reports header title/month row no longer truncates (Wrap layout). Font sizes and corner radii normalised to a small scale across all screens. Built APK v14.
**Verification / notes:** analyze clean, 142 tests pass; loans RPCs tested with a rolled-back DB transaction; Loans and Reports pages checked in a 375 px browser. Hard-coded colours on older screens are only partly unified; not tested on a physical device.

### 2026-12-06 — Remove "zero-spend categories" section
**Prompt (summary):** Why would a user need to know where nothing was spent? (Also: wants a professional printable PDF design with samples to choose from.)
**What was done:** Removed the "কোথায় খরচ হলো না" card from the Reports screen and the section from the PDF; tests adjusted. The data field `unspentExpenseCategories` stays in the model but is unused in the UI. PDF redesign: sample layouts prepared for the user to choose (not implemented yet).
**Verification / notes:** analyze clean, 142 tests pass.

### 2026-12-06 — PDF redesign: classic statement (sample A)
**Prompt (summary):** Chose sample A ("classic statement") for the monthly PDF.
**What was done:** `monthly_report_pdf_builder.dart` rewritten to the statement layout: letterhead with double rule (family name left, month/generated date/status right), 4-figure summary strip (income, expense, surplus, net worth), tables for income sources and spending by category each with share % and a total row, budget vs actual, member summary, balance sheet with balanced badge, signature lines (prepared by / verified by) and a footer line. Sober colours (print-friendly); cards, gradients and bars removed. Section titles kept so existing tests still match.
**Verification / notes:** analyze clean, 142 tests pass; rendered real HTML to PDF with Edge headless and checked the layout. Not yet checked through Android WebView on a device.

### 2026-12-06 — PDF download failed on web/iOS PWA
**Prompt (summary):** "Why can't the PDF be downloaded?" (screenshot of the red "Unable to generate or share PDF" snackbar on the iPhone web app).
**What was done:** Root cause: `Printing.convertHtml` (HTML → PDF through a native WebView) does not exist on web, so the export always threw. On web (`kIsWeb`) the Reports PDF buttons now build the same statement HTML (`MonthlyReportPdfBuilder.generateHtml`) and print it through a hidden iframe (`pdf/html_print*.dart`, conditional import, `package:web`) so the browser's print dialog opens — on iOS use Share → Save to Files / Print → PDF. Android path is unchanged. Added `web` as a direct dependency.
**Verification / notes:** analyze clean, 142 tests pass; web build compiles; in a desktop browser the button triggers the print dialog (page blocks on it). Not yet confirmed on a real iPhone — iOS Safari may behave differently with iframe printing.

### 2026-12-06 — Quick entry: tile category picker and default account
**Prompt (summary):** Make the category selection in quick entry much cleaner and easier; let the user mark one of the listed accounts as their default (the one most spending comes from) while still being able to tap another account occasionally.
**What was done:** `quick_entry_sheet.dart`: the category dropdown field plus chip row was replaced by a 4-column grid of icon tiles (7 category tiles + a "More" tile that opens the full grouped picker); tile order = recently used categories first (remembered locally in `quick_entry_recent_categories`), then everyday defaults; the selected category is highlighted with a check and its "group › name" shown below; long names are shortened ("কাঁচাবাজার (সবজি…)" → "কাঁচাবাজার"). Account pills now show name + balance on two lines; the selected one offers "Make this my default account", the default shows a star and is preselected next time (stored locally in `quick_entry_default_account`; used for expense/income/transfer/loan repayment defaults). Keys: `category_tile_<id>`, `open_all_categories_chip`, `set_default_account_button`, `default_account_caption`.
**Verification / notes:** analyze clean, 142 tests pass (tests updated for tiles, new default-account assertions); checked in a 375 px browser. Default account/recents are per device (not synced across devices).

### 2026-12-06 — APK v16
**Prompt (summary):** "দাও" — build the APK with the quick-entry tile picker and default account.
**What was done:** Built the release APK (v16) and uploaded it to Gofile: https://gofile.io/d/H7ookV3u
**Verification / notes:** analyze clean and tests passing before the build.

### 2026-12-06 — GitHub update status
**Prompt (summary):** "Has GitHub been updated? Tell me the GitHub news."
**What was done:** Checked: local `main` = `origin/main`; listed the commits pushed that day; the web deploy run for `51feb4b` was still running, earlier runs had succeeded. No code change.
**Verification / notes:** `git fetch` / `git status`, GitHub Actions runs API.

### 2026-12-06 — Web PDF printed the whole app page, not the report
**Prompt (summary):** On iPhone the PDF button opened a print preview of the app screen itself (not the chosen statement design); "what's the point?".
**What was done:** The hidden-iframe `print()` is ignored by iOS browsers, which print the whole host page. Web export now opens the report HTML in its own new tab (opened synchronously inside the tap so popups are allowed, filled once the HTML is ready) with a sticky "PDF সেভ / প্রিন্ট" button (hidden when printing). Printing from that tab prints only the statement design. `printHtmlDocument` now takes `Future<String>`.
**Verification / notes:** analyze clean, 142 tests pass. Needs confirmation on a real iPhone (print preview → share → Save to Files).

### 2026-12-06 — "Check whether it reached GitHub; I still get the same thing"
**Prompt (summary):** Check that the web PDF fix was uploaded; the iPhone still shows the old print preview.
**What was done:** Confirmed `2a4bbbb` was on `main` and its deploy workflow succeeded; at that point I assumed a stale cache on the phone and gave cache-clearing steps (the real cause — Pages never published the build — was found in the next prompt).
**Verification / notes:** git and Actions API checks only.

### 2026-12-06 — "Still the same" after the web PDF fix
**Prompt (summary):** iPhone still showed the old print preview of the app page.
**What was done:** The deploy workflow had pushed `deploy: 2a4bbbb` to `gh-pages`, but GitHub Pages never ran its "pages build and deployment" for it, so the live site kept serving `51feb4b`. Pushed an empty commit to `gh-pages` to retrigger Pages; the live `main.dart.js` now contains the new-tab print code (index stamp `2a4bbbb-23`).
**Verification / notes:** confirmed with curl on the live site. If a deploy looks stale again, compare the `?v=` stamp in the live `index.html` with the latest commit.

### 2026-12-06 — Faster web deploy + daily / weekly / yearly reports
**Prompt (summary):** Use whichever method gets the site live fastest; and besides the monthly report, add daily, weekly and yearly reports.
**What was done:**
- Reports: new `get_period_report(family, period, start, end)` RPC (migration `202612030018_period_reports.sql`, applied to Supabase) — the same report as `get_monthly_report` for any DAY / WEEK (Saturday–Friday) / MONTH / YEAR range, with a 6-bucket trend of the same period. App: `report_period.dart` (`ReportPeriod`, `ReportRange`, Bengali/English labels), `periodReportProvider` (monthly ranges reuse `monthlyReportProvider`; others cached offline as `period_report_*`), demo store serves the same ranges. Reports screen has a দৈনিক / সাপ্তাহিক / মাসিক / বাৎসরিক switch; arrows move by the selected period; KPI labels, "vs previous" text, trend title/axis and PDF title/labels follow the period; budget card and lock badge only on monthly.
- Deploy: a faster workflow (checks in parallel with the build, plus an explicit Pages build request and a wait-until-live step) was written but could not be pushed: the local GitHub sign-in lacks the `workflow` scope. Saved for the user to apply.
**Verification / notes:** analyze clean, 146 tests pass (new `report_period_test.dart`); demo web build checked at 390 px for all four periods; on the live database the MONTH result of `get_period_report` equals `get_monthly_report`, and year/week/day results are balanced.

### 2026-12-06 — Is the guide up to date?
**Prompt (summary):** "Is the file you were told to update regularly up to date?"
**What was done:** Audited the Prompt Log: entries for APK v16, the two GitHub status checks and this question were missing; added them (backfilled in date order).
**Verification / notes:** Pending from the previous prompt: the faster deploy workflow is still not on GitHub (needs a sign-in with `workflow` scope or an edit on github.com).

### 2026-12-06 — APK v17
**Prompt (summary):** "Give me the latest APK with an updated Gofile link."
**What was done:** Built the release APK (v17, 74.7 MB) from `af1dcbc` — includes daily/weekly/yearly reports, web PDF in its own tab, quick-entry tiles and default account — and uploaded it to Gofile: https://gofile.io/d/mocQmnjK
**Verification / notes:** analyze clean and 146 tests passing on this code before the build; not yet installed on a device.

### 2026-12-06 — Version numbering for the Play Store
**Prompt (summary):** Treat the latest APK as version 1 (1.0.0); later updates are 1.0.1, 1.0.2 … 1.0.9, then 1.1.0 — the "v17/v18" style makes no sense for a Play Store app.
**What was done:** `pubspec.yaml` was already `1.0.0+1`, so the APK just built is 1.0.0 internally; re-uploaded it as `family-finance-1.0.0.apk`: https://gofile.io/d/ymmEo3YN (the "v17" link has the same file). Added the numbering rule to §3 (patch 0–9 then roll to minor; build number +1 every build) and to the assistant's memory.
**Verification / notes:** no code change. Before a Play Store upload the app needs a release signing keystore (currently debug-signed).

### 2026-12-06 — Official app logo (Option 2: Family Roof & Wallet) + APK 1.0.1
**Prompt (summary):** Generate 4–5 logo options for Family Finance, show them, and finalize the selected Option 2 (**Family Roof & Wallet**) everywhere — Android launcher icons, iPhone/iPad Web PWA icons, in-app branding, and push to GitHub.
**What was done:** Saved the 1024×1024 master logo at `assets/branding/app_icon.png` (registered in `pubspec.yaml`); generated all Android legacy mipmap icons (`mdpi`–`xxxhdpi`), Android Adaptive Icon (`mipmap-anydpi-v26/ic_launcher.xml`, `values/colors.xml`, `ic_launcher_foreground.png`), and updated `AndroidManifest.xml` label to `Family Finance`; generated all Web & iPhone/iPad PWA icons (`web/favicon.png`, `web/icons/apple-touch-icon.png` 180×180, `Icon-192/512.png`, `Icon-maskable-192/512.png`) and updated `web/index.html` (`apple-touch-icon` + splash logo); wired `assets/branding/app_icon.png` into `LoginScreen`. Bumped `pubspec.yaml` to `1.0.1+2`, built `family-finance-1.0.1.apk` (76.5 MB), and uploaded to Gofile: https://gofile.io/d/rfrrvRpS. Recorded permanent branding rule in §3.
**Verification / notes:** `flutter analyze` clean (0 issues), `flutter test` 146/146 passing, APK built and uploaded cleanly; pushed to `origin/main` to trigger GitHub Pages PWA deploy.

### 2026-12-07 — Push Notifications (FCM + Web PWA + Local Reminder) & Super Admin Remote Control Center + APK 1.0.2
**Prompt (summary):** Ask how to control the app and send push notifications, then implement **both**: real Push Notifications and a Super Admin Remote Control Panel.
**What was done:**
- **Firebase & Supabase Backend:** Created Firebase project `family-finance-app-bd` (Android + Web apps), added `android/app/google-services.json`, `lib/core/firebase/firebase_options.dart`, and `web/firebase-messaging-sw.js`. Provisioned `fcm-push-sender` service account and stored `FIREBASE_SERVICE_ACCOUNT_JSON` as a Supabase secret. Applied migration `202612030019_admin_control_and_push.sql` (6 tables: `app_admins`, `app_remote_config`, `user_access_controls`, `device_push_tokens`, `app_notifications`, `user_notification_reads`; RLS + Realtime + 11 RPCs, seeded `rokibul.raj@gmail.com` as `SUPER_ADMIN`). Deployed Supabase Edge Function `send-push-notification` (`version: 1`, `ACTIVE`) to send FCM HTTP v1 pushes to `ALL`, `FAMILY`, or `USER` targets.
- **Flutter App:** Added `firebase_core`, `firebase_messaging`, `flutter_local_notifications`, `url_launcher`. Implemented `RemoteControlGate` (Maintenance Mode with Admin bypass strip, Account Suspension gate, Force/Soft Update gates, `RemoteAnnouncementBanner`), `SuperAdminScreen` (`/admin` with Push / Control / Users tabs), `NotificationsScreen` (`/notifications` inbox + Dashboard bell badge), `PushNotificationService` (FCM registration + Android daily reminder toggle in Settings), and feature-flag filtering in `HomeFeatureGrid`. Also fixed a pre-existing date-dependent 1.3px overflow in `ShoppingListDetailScreen` (`Flexible` around `formatPlanningDate`).
- **Build & Deploy:** Configured Android `compileSdk = 37`, core library desugaring, and `POST_NOTIFICATIONS`; bumped to `1.0.2+3`, built Web PWA (`build/web`) and `family-finance-1.0.2.apk` (78.0 MB), uploaded APK to Gofile (https://gofile.io/d/idg2IFuX), and updated live `app_remote_config.update_url`.
**Verification / notes:** `flutter analyze` clean (0 issues); `flutter test` 153/153 passing (including 7 new admin_control & gate tests); `flutter build web --release` and `flutter build apk --release` both exited 0; live Supabase Edge Function ping verified; pushed to `origin/main`. Note: for native iOS Safari Home-Screen lock-screen Web Push, paste the Firebase Cloud Messaging Web Push VAPID public key once into Super Admin Control → `Web Push VAPID Public Key`.

### 2026-12-07 — Google Login 100% Enabled (Android + iPhone/Web PWA) + APK 1.0.3
**Prompt (summary):** Enable Google Login 100% end-to-end without requiring the user to have a PC (`আমার হাতে পিসি নেই`); new users log in via Google while existing email/password users are not forced to switch.
**What was done:**
- **Cloud Setup (automated, zero manual console clicks):** Enabled `identitytoolkit.googleapis.com` on `family-finance-app-bd`, attached Android debug SHA-1 (`AE:07:...`) and SHA-256 (`9D:4A:...`), provisioned Google Sign-In on both Web & Android via Firebase provisioning API, refreshed `android/app/google-services.json` (with both Android `client_type: 1` and Web `client_type: 3` OAuth clients), added `rabbiwish.github.io` to Firebase Auth `authorizedDomains`, and configured live Supabase Auth (`external_google_enabled = true`, Web Client ID/Secret, `external_google_skip_nonce_check = true`, `site_url`, `uri_allow_list`).
- **Flutter Auth & UI:** Added `firebase_auth: ^7.1.0`; set built-in `kDefaultGoogleWebClientId` in `lib/core/supabase/supabase_client_provider.dart`; added `io.supabase.familyfinance://login-callback` intent-filter to `AndroidManifest.xml`; updated `SupabaseAuthRepository.signInWithGoogle()` to use `FirebaseAuth.signInWithPopup` → Supabase `signInWithIdToken` on Web (with `signInWithOAuth` fallback) and native `GoogleSignIn` → `signInWithIdToken` on Android (with external-browser `signInWithOAuth` fallback). Redesigned `LoginScreen` (`lib/features/auth/login_screen.dart`) to be Google-first, removed Email Sign-Up, and placed existing-user Email/Password sign-in behind a collapsible toggle.
- **Build & Sync:** Bumped to `1.0.3+4` (`pubspec.yaml` + `kAppVersionName`/`kAppBuildNumber`), built Web & `family-finance-1.0.3.apk` (78.6 MB), uploaded APK to Gofile (https://gofile.io/d/FUhbYK1C), updated live `app_remote_config` (`1.0.3`, build 4, new Gofile URL), and pushed to `origin/main`.
**Verification / notes:** `flutter analyze` clean (0 issues); `flutter test` 155/155 passing (including new `test/features/auth/login_screen_test.dart`); `flutter build web --release` & `flutter build apk --release` both exited 0; live Firebase & Supabase Auth configs verified via Management API. Note: Before publishing to Google Play Store with an upload/app-signing key, add the release keystore SHA-1 to Firebase Android App.

### 2026-12-07 — Multi-Device Realtime Sync & Synchronized Pull-to-Refresh for Transfer Balances + APK 1.0.4
**Prompt (summary):** Audit why after transferring money (`Pubali Bank Mim → Brac Bank`, `৳10,000`), account balances didn't appear updated on the Accounts screen, explain the underlying logic, and fix if buggy.
**What was done:**
- **Live DB Audit:** Verified Supabase `journal_entries` & `journal_lines` (`49d12dcc-58ea-47b3-b1de-2675aa518046`, posted by Afsana at `2026-12-07 05:17 UTC`) debited `Brac Bank` `+1,000,000` paisa (true balance `৳5,27,702.75`) and credited `Pubali Bank Mim` `-1,000,000` paisa (true balance `৳1,12,237.00`); total Liquid Cash & Bank stays `৳6,48,714.75` because an internal transfer moves asset value between banks.
- **Root Cause Fixed:** `DashboardScreen` pull-to-refresh only refreshed `dashboardSummaryProvider` while leaving `familyLedgerMetadataProvider` (`AssetsScreen`) stale in memory after another family member (`Afsana`) posted from her device, and `journal_entries`/`accounts` were not in `supabase_realtime`.
- **Supabase Migration:** Added `supabase/migrations/202612030020_realtime_ledger_sync.sql` (and appended to `supabase/setup_all_in_one.sql`), applied live to add `public.journal_entries` and `public.accounts` to `supabase_realtime`.
- **Flutter Live Sync:** Added `LedgerLiveSyncHost` (`lib/features/shell/ledger_live_sync.dart`) observing Realtime `postgres_changes` + `AppLifecycleState.resumed` in `MainShellScaffold` (with debounced `invalidateAllLedgerViews`), wired live tab-switch refreshes (`Home` / `Transactions` / `Accounts`), and synchronized `onRefresh` across `DashboardScreen`, `AssetsScreen`, and `TransactionsScreen`.
- **Build & Deploy:** Bumped to `1.0.4+5` (`pubspec.yaml`, `kAppVersionName`/`kAppBuildNumber`), added `test/features/transactions/ledger_live_sync_test.dart`, built Web & `family-finance-1.0.4.apk` (78.6 MB), uploaded APK to Gofile (https://gofile.io/d/UaK5i2T6), updated live `app_remote_config`, and pushed to `origin/main`.
**Verification / notes:** `flutter analyze` clean (0 issues); `flutter test` 157/157 passing; `flutter build web --release` & `flutter build apk --release` both exited 0; live `pg_publication_tables` confirmed `journal_entries` and `accounts` enabled in `supabase_realtime`.

### 2026-12-07 — Split / Partial Payments Across All Payment Flows + APK 1.0.5
**Prompt (summary):** After confirming scope ("শুধু পেমেন্ট হলেই হবে। তুমি এটা ইমপ্লিমেন্ট করে দাও।"), implement optional **Split / Partial Payments** across all payment flows (keeping single-account default and NOT modifying Income): Expense, Transfer, Loan Repayment, Shopping List Post-to-Ledger, Credit Card Bill Payment, plus display/breakdown/edit support.
**What was done:**
- **Supabase Migration (`202612030021_split_payments.sql`, appended to `setup_all_in_one.sql`):** Dropped prior overloads cleanly to avoid `PGRST203` conflicts and updated `_post_transaction_internal`, `post_transaction`, `void_or_replace_transaction`, `post_shopping_list_to_ledger`, `pay_credit_card_bill`, and `get_dashboard_summary` to accept optional `p_funding_splits jsonb DEFAULT NULL` (array of `{account_id, amount_paisa}`). Validates non-empty splits only for payment flows (`EXPENSE`, `TRANSFER`, `LOAN_REPAYMENT`, shopping list, card bill), blocks duplicates and self-transfers, enforces exact `SUM(amount_paisa) == total_outflow`, locks accounts in sorted UUID order, checks `HEAD`/`MEMBER` permissions per split account, inserts N credit `journal_lines` under 1 `journal_entries` row, and formats multi-account names (`Account 1 + Account 2` / `Account 1 +N`) + `funding_splits` in `get_dashboard_summary`.
- **Models & Reusable Widget:** Added `FundingSplitInput`, `FundingSplitDetail`, `formatFundingSplitNames`, and `JournalEntrySummary.fundingSplits` in `lib/core/models/accounting_models.dart`; added `SplitPaymentController`, `SplitPaymentToggleButton`, and `SplitPaymentEditor` in `lib/core/widgets/split_payment_selector.dart` with automatic last-row remainder calculation, `+ Add account`, `CalculatorButton` on every split amount input, and bilingual status/validation.
- **Payment Flows, Breakdown & Demo Store:** Wired `SplitPaymentEditor` into `QuickEntrySheet` (Expense, Transfer, Loan Repayment — hidden on Income and Loan Borrow — with edit pre-fill), `_PostShoppingListSheet` (`shopping_list_detail_screen.dart`), and `PayCardBillSheet` (`credit_card_sheets.dart`); added `Payment Breakdown` card to `TransactionDetailSheet`; updated `TransactionsRepository`, `PlanningRepository`, `CreditCardRepository`, `DemoLedgerStore`, and existing test fakes.
- **Tests & Release:** Added `test/features/transactions/split_payment_test.dart` (10 tests covering controller validation, QuickEntry Expense/Transfer/LoanRepayment/Edit, TransactionDetail breakdown, Shopping List post-to-ledger, and Credit Card bill payment). Bumped version to `1.0.5+6` (`pubspec.yaml` + `app_control_models.dart`), built Web PWA & `family-finance-1.0.5.apk` (78.8 MB), uploaded APK to Gofile (https://gofile.io/d/bVzANXQi), updated live `app_remote_config` (`1.0.5`, build 6), and pushed to `origin/main`.
**Verification / notes:** `flutter analyze` clean (0 issues); `flutter test` 167/167 passing; `flutter build web --release` & `flutter build apk --release` both exited 0; live Supabase RPC signatures verified with 1 unique signature per function.

### 2026-12-08 — Admin push shows in the in-app inbox but not as a phone notification (APK 1.0.6)
**Prompt (summary):** Notifications sent from the admin panel appear in the app's Notifications screen but never arrive as normal phone notifications; explain the fix or fix any internal problem.
**What was done:** Diagnosis on the live database: `device_push_tokens` had **0 rows**, and both sent notifications show `push_sent_count = 0, push_failed_count = 0` — the Edge Function saved the inbox row but had no device to send to. Cause: `PushNotificationService` used firebase_messaging 17's new `register()` / `onRegistered`, which yields a Firebase Installation ID for "direct send" (not an FCM registration token) and never produced a saved token. Switched to `getToken()` + `onTokenRefresh` (the token type the `send-push-notification` Edge Function's FCM HTTP v1 `message.token` expects), awaited `register_push_token` directly, de-duplicated saves, and logged failures instead of swallowing them. Version bumped to **1.0.6+7**; APK uploaded: https://gofile.io/d/n9MZzYy6
**Verification / notes:** analyze clean, 167 tests pass. Not yet tested on a phone: after installing 1.0.6 and opening the app once (allow notifications), a row should appear in `device_push_tokens`, then admin pushes should show in the notification shade. iPhone/web push still needs the Web Push VAPID key pasted in Super Admin → Control (currently empty). Live `app_remote_config` (latest version/update URL) was not changed — permission was refused; set it from the Super Admin Control tab.

### 2026-12-11 — Daily total on the Transactions list
**Prompt (summary):** The Transactions list shows each expense but not how much was spent in total that day; highlight the day's total figure.
**What was done:** `transactions_screen.dart`: each date heading (Today / Yesterday / date) is now `_DayTotalsHeader`, with a red pill "মোট খরচ ৳…" (sum of that day's posted expenses) right-aligned with the amount column, plus a green "আয় ৳…" pill when the day has income. Transfers / loans are not counted. Totals follow the active filters (member chips, type, search), so picking a member shows that member's daily spend. Pills shrink (`FittedBox`) on narrow screens.
**Verification / notes:** analyze clean, 167 tests pass (one 360 px overflow found by an existing test was fixed); checked in the demo web build at 360 px and 390 px. Not in an APK yet (latest APK is still 1.0.6).

### 2026-12-11 — APK 1.0.7
**Prompt (summary):** "হ্যাঁ, বানাও" — build the APK with the daily-total change.
**What was done:** Bumped to **1.0.7+8** (`pubspec.yaml`, `kAppVersionName` / `kAppBuildNumber`), built the release APK (78.8 MB) and uploaded it: https://gofile.io/d/cVc0Uo4A. Includes the daily total pills and the push-token fix from 1.0.6.
**Verification / notes:** analyze clean, 167 tests pass. Live `app_remote_config` (latest version / update URL) not changed from here; set 1.0.7 / build 8 / the link in Super Admin → Control if the in-app update prompt should point to it.

### 2026-12-11 — New working rule: plan first, code on request
**Prompt (summary):** From now on, put whatever I say into the plan; write code only when I tell you to; and whenever code is written, also (1) push to GitHub, (2) update the server, (3) build the APK.
**What was done:** Added `PLAN.md` (running request list with status; seeded with the three open items: faster deploy workflow, Web Push VAPID key, Play Store signing key). Rule stored in the assistant's memory. No code change.
**Verification / notes:** "Server update" = Supabase migrations/Edge Functions the change needs + live `app_remote_config` latest version/build/update URL.

### 2026-12-13 — Plan: informal lending, borrowing and safekeeping (ধার-দেনা ও আমানত)
**Prompt (summary):** Lending to / borrowing from friends and relatives and holding someone's money (আমানত) cannot be managed well with Loans or by adding accounts; plan how to handle it (existing system or a new option).
**What was done:** Plan only (per the plan-first rule): added item #4 with a full design to `PLAN.md` — person-based "ধার-দেনা" ledger with auto-created receivable/payable/deposit-held accounts per contact, the double-entry mapping (none of it is income/expense except write-offs/forgiveness), screens, quick entry, reminders and report changes, plus three open choices. No code.
**Verification / notes:** checked the current model first: asset subtypes are only CASH/BANK/MFS/SAVINGS/FIXED_ASSET and liabilities LOAN/CREDIT_CARD, so a receivable type and contacts are genuinely missing.

### 2026-12-13 — ধার-দেনা plan: owner's decisions
**Prompt (summary):** Answers to the three open choices: (1) yes, all members see all dues; (2) no, আমানত stays counted as হাতের টাকা; (3) both reminders.
**What was done:** Recorded the decisions in `PLAN.md` item #4 (removed the "exclude আমানত from cash" idea). Still plan only, waiting for "কোড করো".
**Verification / notes:** —

### 2026-12-13 — Build ধার-দেনা ও আমানত, push, server, APK 1.0.8
**Prompt (summary):** "কোড শুরু করো" — implement the approved plan, push to GitHub, then build the APK, upload to Gofile and make it ready to update.
**What was done:** Implemented PLAN #4 as described in §6d: Supabase migrations 022/023 applied to the live project; new `lib/features/dues/` feature (list, person page, entry/person sheets, + sheet quick flow), Home tile + to-do items, Accounts tile, report/PDF receivables group, due-date phone reminders (and the missing Android scheduled-notification receivers), feature flag `personal_dues` in Super Admin. Version **1.0.8+9**.
**Verification / notes:** analyze clean, 171 tests pass (new `test/features/dues/dues_test.dart`); on the live DB a rolled-back run of lend 500 → collect 200 → borrow 100 → hold 70 → write-off 50 gave balances 250/100/70 and a balanced report; demo web build checked at 375 px (Home tile, to-do, list, person page, entry sheet). APK 1.0.8 (80.4 MB): https://gofile.io/d/S5O32kzC. Older builds cannot read the new account types, so `app_remote_config` should be latest 1.0.8 / build 9 / min_supported_build 9 with this link.

### 2026-12-13 — ধার-দেনা entry chosen from the wrong account; no Edit option
**Prompt (summary):** Recorded "Lent ৳10,000" from the wrong account (bKash) and there is no way to edit it to another account.
**What was done:** Plan only (plan-first rule): added PLAN #5 — tappable history rows with Edit (void + re-record in one server call) and Delete, and Edit for these entries in the Transactions detail sheet. Gave the current workaround: Transactions → open the entry → Void, then record it again from the right account.
**Verification / notes:** confirmed in code that Edit is deliberately hidden for `PERSONAL_DUE` entries in 1.0.8 (generic edit RPC cannot re-post them); Void works and restores the balance.

### 2026-12-13 — Edit / delete ধার-দেনা entries (APK 1.0.9)
**Prompt (summary):** "শুরু করো" — implement PLAN #5 (a dues entry recorded from the wrong account could not be edited).
**What was done:** Migration 024 (applied live): `edit_personal_due` (void + re-record in one transaction, same permission/month-lock rules as `void_or_replace_transaction`), history RPC now returns the account id, `get_personal_due_entry_contact`. App: history rows on the person page open Edit / Delete; the entry form has an edit mode (prefilled, the replaced amount counts back into the open balance); the Transactions detail sheet's Edit opens this form for dues entries; member 24-hour/other-member errors are explained. Version **1.0.9+10**.
**APK:** 1.0.9 (80.5 MB) https://gofile.io/d/PVLSyj6J — live `app_remote_config` set to latest 1.0.9 / build 10 / min_supported_build 9 / this link.
**Verification / notes:** live DB rolled-back test: lend ৳10,000 from account A → edit to ৳9,000 from account B: old entry VOIDED, new entry linked, history shows B, balance ৳9,000 with the new return date. analyze clean, 172 tests pass (new widget test edits the account and deletes the entry at 360 px). Not checked on a phone.

### 2026-12-16 — Optional Transfer Fee (Bank / MFS Charge) + APK 1.1.0
**Prompt (summary):** Money transfers (such as bKash cash-out or ATM bank withdrawals) often charge a fee; add an optional Transfer Fee field initialized to `0` during transfers so users can enter a fee and have it counted as a bank/MFS charge expense. After brainstorming, confirmed extra-fee math (destination receives full amount, source pays `amount + fee`) and Approach A (single compound `TRANSFER` journal entry).
**What was done:**
- **Design & Plan Docs:** Saved approved spec at `docs/superpowers/specs/2026-12-16-transfer-fee-design.md` and implementation plan at `docs/superpowers/plans/2026-12-16-transfer-fee.md`.
- **Supabase Migration (`202612030022_transfer_fees.sql`, appended to `setup_all_in_one.sql`, applied live):** Dropped prior overloads of `_post_transaction_internal` and `post_transaction` cleanly and added `p_fee_paisa bigint DEFAULT 0` and `p_fee_expense_account_id uuid DEFAULT NULL`. Validates `p_fee_paisa >= 0`, requires an active family `EXPENSE(CATEGORY)` when `> 0`, debits destination `amount` + fee category `fee` and credits source(s) `amount + fee` (fully compatible with Split Transfers and both `HEAD` & `MEMBER` roles). Updated `void_or_replace_transaction` to forward `fee_paisa`/`fee_expense_account_id`, and updated `get_dashboard_summary` (`recent_entries`) so `TRANSFER` `amount_paisa` excludes `EXPENSE` debits, `secondary_account_name` prioritizes non-`EXPENSE` destination even when `fee > amount`, and `fee_paisa`/`fee_account_id`/`fee_account_name` are returned.
- **Flutter Models, Repo, Demo Store & UI:** Added `feePaisa`/`feeAccountId`/`feeAccountName` to `JournalEntrySummary`, `feePaisa`/`feeExpenseAccountId` to `PostTransactionRequest`, and mirrored logic in `SupabaseTransactionsRepository.listTransactions` and `DemoLedgerStore`. Updated `QuickEntrySheet` with an optional Transfer Fee field initialized to `'0'` (with `CalculatorButton`), smart auto-selected charge category (`মোবাইল ব্যাংকিং ক্যাশ-আউট চার্জ` for `MFS`, `ব্যাংক অ্যাকাউন্ট ও কার্ড চার্জ` for `BANK`/other), live total-deducted summary when `fee > 0`, Split Transfer integration (`amount + fee`), and lossless Edit pre-fill. Added Transfer Fee + Total Deducted rows in `TransactionDetailSheet`, subtle `+৳fee` cue on `TransactionsScreen` & `DashboardScreen` (respecting privacy masking), and fixed a 360px member-pill overflow in `TransactionsScreen`.
- **Release (`1.1.0+11`):** Bumped version to `1.1.0+11` (`pubspec.yaml` + `app_control_models.dart`), built Web PWA and `family-finance-1.1.0.apk` (80.5 MB), uploaded to Gofile (https://gofile.io/d/ozAxdg0Z), updated live `app_remote_config` (`1.1.0`, build 11), and pushed to `origin/main`.
**Verification / notes:** `flutter analyze` clean (0 issues); `flutter test` 181/181 passing (including 9 new tests in `test/features/transactions/transfer_fee_test.dart`); live Supabase `pg_proc` verified 1 unique signature per function; `flutter build web --release` & `flutter build apk --release` both exited 0.

### 2026-12-17 — GitHub Releases In-App Auto-Updater (Android) + Release v1.1.1
**Prompt (summary):** Implement an automatic in-app update system like Pitch Score Pro using GitHub Releases so Android users receive an in-app notification as soon as a new release is published on GitHub and can update in one tap without manual Gofile uploads.
**What was done:**
- **Android Native Installer:** Added `REQUEST_INSTALL_PACKAGES` permission and `androidx.core.content.FileProvider` (`android/app/src/main/res/xml/file_paths.xml`, `AndroidManifest.xml`), plus a `MethodChannel("com.familyfinance/app_updater")` handler in `MainActivity.kt` (`canInstallPackages`, `installApk`) that handles Android O+ unknown-sources permission (`NEEDS_PERMISSION`) and opens Android's native APK installer (`ACTION_VIEW` with `FLAG_GRANT_READ_URI_PERMISSION`).
- **GitHub Releases Updater Module (`lib/features/updater/`):** Added `github_release_models.dart` (`compareSemver`, `GitHubReleaseInfo.fromGitHubJson`), Web-safe conditional exports (`apk_downloader.dart`, `apk_downloader_stub.dart`, `apk_downloader_io.dart` using `dart:io` `HttpClient` + `path_provider` with streaming progress), `app_updater_provider.dart` (`AppUpdaterService`, `latestGitHubReleaseProvider`), `update_download_dialog.dart` (`showInAppUpdateDialog` with live `0% -> 100%` progress bar, `NEEDS_PERMISSION` guidance + retry install without re-downloading, and external URL fallback), and `auto_update_checker.dart` (`AutoUpdateCheckerHost` prompting once per session).
- **App Integration:** Wrapped `MainShellScaffold` body in `AutoUpdateCheckerHost`, upgraded `RemoteControlGate` (Force Update gate + `SoftUpdateBanner`) to detect newer GitHub Releases and trigger `showInAppUpdateDialog`, and added a manual "Check for Updates / অ্যাপ আপডেট চেক করুন" tile in `SettingsScreen`.
- **Release (`1.1.1+12`):** Bumped version to `1.1.1+12` (`pubspec.yaml` + `app_control_models.dart`), built Web PWA and `family-finance-1.1.1.apk` (80.7 MB), published official GitHub Release `v1.1.1` (https://github.com/rabbiwish/family-finance/releases/tag/v1.1.1), synced live `app_remote_config` (`1.1.1`, build 12, direct GitHub Releases APK URL), and pushed to `origin/main`.
**Verification / notes:** `flutter analyze` clean (0 issues); `flutter test` 188/188 passing (including 7 new tests in `test/features/updater/app_updater_test.dart`); `flutter build web --release` & `flutter build apk --release` both exited 0. Once `v1.1.1` is installed on Android, all future releases (`v1.1.2+`) published via `gh release create` will auto-notify and update in-app.

### 2026-12-17 — Account-Wise Transaction Filter & Bank Statement View + Release v1.1.2
**Prompt (summary):** Account-wise tracking and filtering are essential to reconcile each Cash/Bank/MFS/Credit Card account (seeing when, where, and how much was spent/received per account). After brainstorming, approved Approach A: an account filter in `TransactionsScreen` plus a dedicated bank-statement view (`AccountStatementScreen`) with Opening Balance, chronological Running Balance, Closing Balance, custom date range, and classic printable PDF export.
**What was done:**
- **Design & Plan Docs:** Saved spec at `docs/superpowers/specs/2026-12-17-account-statement-and-filter-design.md` and plan at `docs/superpowers/plans/2026-12-17-account-statement-and-filter.md`.
- **Supabase Migration (`202612030023_account_statement.sql`, appended to `setup_all_in_one.sql`, applied live):** Added `SECURITY DEFINER` RPC `public.get_account_statement(p_family_id, p_account_id, p_start_date, p_end_date)` computing exact `opening_balance_paisa`, per-entry `delta_paisa` (handling Split Payments, Transfer Fees, and `ASSET` vs `LIABILITY` sign conventions), chronological window `running_balance_paisa`, `total_in_paisa`, `total_out_paisa`, and `closing_balance_paisa`.
- **Models, Repo, Demo Store & L10n:** Added `account_statement_models.dart`, `account_statement_repository.dart`, `JournalEntrySummary.accountDeltaPaisa`, `TransactionFilter.accountId`, `DemoLedgerStore.getAccountStatement`, and bilingual strings in `AppStrings`.
- **Transactions Filter & Assets Tap:** Added horizontal `_AccountFilterStrip`, `_AccountFilterSummaryStrip` (In/Out + 1-tap "Full Statement"), and exact per-account signed deltas in `TransactionsScreen` (also fixed a 360px member-pill `Flexible` overflow). Made every account row in `AssetsScreen` tappable (`account_row_<id>`) to open `/accounts/:id/statement`.
- **Dedicated Account Statement Screen & PDF:** Added `AccountStatementScreen` (`/accounts/:id/statement`) with month switcher + custom date range picker, Opening/In/Out/Closing card, chronological running balance rows (tappable for Detail/Edit/Void), and `AccountStatementPdfBuilder` (Android `Printing.convertHtml` + Web/iOS `printHtmlDocument`).
- **Release (`1.1.2+13`):** Bumped version to `1.1.2+13`, built Web PWA & `family-finance-1.1.2.apk`, published official GitHub Release `v1.1.2` (https://github.com/rabbiwish/family-finance/releases/tag/v1.1.2 — triggers automatic in-app update on `v1.1.1` Android devices!), synced live `app_remote_config` (`1.1.2`, build 13), and pushed to `origin/main`.
**Verification / notes:** `flutter analyze` clean (0 issues); `flutter test` 192/192 passing (including 4 new tests in `test/features/assets/account_statement_test.dart` covering Split Payments, Transfer Fees, Credit Card liabilities, empty carried-forward months, void exclusions, 360px UI, and PDF HTML); `flutter build web --release` & `flutter build apk --release` both exited 0.

### 2026-12-18 — Fix Account Statement RPC (`balance_paisa` column hotfix)
**Prompt (summary):** Account Statement screen kept spinning and then showed an error on live data.
**What was done:** Root cause: `public.accounts` does not store a cached `balance_paisa` column (all balances are computed dynamically from `journal_lines`), so `get_account_statement` failed at runtime on `v_acc.balance_paisa`, and `accountStatementProvider` lacked `retry: (int _, Object _) => null` (causing long spinner retries). Updated `public.get_account_statement` live in Supabase (and in `202612030023_account_statement.sql` + `setup_all_in_one.sql`) to compute `v_current_paisa` from `journal_lines`, and disabled infinite retry backoff on `accountStatementProvider`.
**Verification / notes:** Verified live `SELECT ... FROM public.get_account_statement(...)` on real family data (`Brac Bank--Rokibul`: 15 entries, `opening + in - out == closing == live_balance` exact to the paisa). Immediate fix live on both iPhone Web PWA and Android `v1.1.2` without requiring a new APK install; `flutter analyze` clean and `account_statement_test.dart` passing.

### 2026-12-18 — Day-by-Day Grouped Slots in Account Statement + Release v1.1.3
**Prompt (summary):** Group Account Statement entries into day-by-day slots for easier daily reconciliation.
**What was done:** Updated `AccountStatementScreen` (`lib/features/assets/account_statement_screen.dart`) to group entries by calendar day into individual elevated cards with a day header (`Today · <date>`, `Yesterday · <date>`, or `<date>`) plus per-day `+In` / `-Out` totals on the right (respecting privacy masking), removing redundant repeated dates from each row's subtitle. Bumped version to `1.1.3+14`, built Web PWA & `family-finance-1.1.3.apk`, published GitHub Release `v1.1.3`, synced live `app_remote_config` (`1.1.3`, build 14), and pushed to `origin/main`.
**Verification / notes:** `flutter analyze` clean (0 issues); `flutter test` 192/192 passing (including new day-header assertion at 360px in `account_statement_test.dart`); Web & Android APK builds both exited 0.

### 2026-12-20 — Hybrid D Dual-Zone Account Cards & Custom Card Colors + Release v1.1.4
**Prompt (summary):** Redesign the Accounts cards with custom color selection per account (both on account creation and anytime later via Edit). After reviewing 6 base designs and 5 gradient+share-bar hybrids, owner selected **Hybrid D — Dual-Zone Cards (Gradient Header + Crisp White Balance Body + Share % & Colored Progress Bar)**.
**What was done:**
- **Supabase Migration (`202612030024_account_card_colors.sql`, appended to `setup_all_in_one.sql`, applied live):** Added nullable `card_color text` column to `public.accounts` and updated `create_account` / `update_account` RPCs (dropping prior overloads cleanly) to validate and store optional `#RRGGBB` hex colors (empty string clears back to Auto default).
- **Color Palette & Smart Defaults (`lib/features/assets/account_card_colors.dart`):** 12 curated fintech swatches (`#0284C7`, `#059669`, `#0B6E5F`, `#E2136E`, `#EA580C`, `#D97706`, `#4F46E5`, `#7C3AED`, `#DC2626`, `#9D174D`, `#0891B2`, `#334155`) plus automatic brand/subtype defaults (bKash pink, Brac blue, Pubali green, Cash amber, etc.) when `cardColor` is unset.
- **Add / Edit Account Color Picker (`head_account_sheets.dart`):** Added `_AccountColorPickerSection` with 12 swatches + Auto reset to both `AddAccountSheet` and `EditAccountSheet`, wired through `FamilyAccount.cardColor`, `SupabaseAssetsAndSettingsRepository`, `SupabaseTransactionsRepository.fetchLedgerMetadata`, and `DemoLedgerStore`.
- **Hybrid D Dual-Zone UI (`assets_screen.dart`):** Replaced plain account rows with a responsive 2-column (3-column on wide screens) Dual-Zone card grid: custom gradient header with subtype icon, name, and Head `⋮` menu; crisp white body with owner/subtype, percentage share of group total, bold balance, and colored progress bar (plus fixed a pre-existing 360px overflow in `_NetWorthRatioCard`). Tapping any card still opens `AccountStatementScreen`.
- **Release (`1.1.4+15`):** Bumped version to `1.1.4+15`, built Web PWA & `family-finance-1.1.4.apk`, published GitHub Release `v1.1.4`, synced live `app_remote_config` (`1.1.4`, build 15), and pushed to `origin/main`.
**Verification / notes:** `flutter analyze` clean (0 issues); `flutter test` 195/195 passing (including 3 new tests in `test/features/assets/account_card_design_test.dart`); Web & Android APK builds both exited 0.

### 2026-12-20 — Smart Frequent Categories & Option 1 4×2 Grid in Quick Entry + Release v1.1.5
**Prompt (summary):** Expense entry always defaulted to House Rent; auto-select the most frequently used category from real transaction history, show the next 6 most frequent suggestions + More button, and adopt Option 1 (Clean 4×2 Frequent Grid with usage count badges).
**What was done:**
- **Supabase Migration (`202612030025_frequent_categories_rpc.sql`, appended to `setup_all_in_one.sql`, applied live):** Added `SECURITY DEFINER` RPC `public.get_frequent_categories(p_family_id, p_tx_kind, p_limit)` ranking active Expense/Income categories by `COUNT(*) DESC, MAX(entry_date) DESC, MAX(created_at) DESC`.
- **Provider & Demo Store:** Added `CategoryUsageStat`, `FrequentCategoriesRepository`, `frequentCategoriesProvider(TxKind)`, and `DemoLedgerStore.getFrequentCategories` (wired in `main.dart`), invalidated after every transaction save.
- **QuickEntrySheet Option 1 UI (`quick_entry_sheet.dart`):** Automatically selects the #1 most frequent category for new Expense/Income entries (respecting manual taps and edit mode), orders the 7 tiles in the 4×2 grid by live transaction frequency + `More` button, and displays a subtle top-right localized usage count badge (`২২×` / `22×`) on each tile.
- **Release (`1.1.5+16`):** Bumped version to `1.1.5+16`, built Web PWA & `family-finance-1.1.5.apk`, published GitHub Release `v1.1.5`, synced live `app_remote_config` (`1.1.5`, build 16), and pushed to `origin/main`.
**Verification / notes:** `flutter analyze` clean (0 issues); `flutter test` 197/197 passing (including 2 new tests in `test/features/transactions/frequent_categories_test.dart`); live RPC verified returning top 7 frequent categories; Web & Android APK builds both exited 0.

### 2026-12-20 — Colored Uniform 2-Column Accounts in Quick Entry & Bank → MFS → Cash Ordering Everywhere + Release v1.1.6
**Prompt (summary):** Add each account's custom color to the Quick Entry account selector, enforce a uniform 2-column grid instead of uneven pills, and order accounts consistently everywhere as **Bank → MFS → Cash** (then Credit Card/others).
**What was done:**
- **Shared Sorter (`account_card_colors.dart`):** Added `sortAccountsBankMfsCash` ordering `BANK → MFS → CASH → CREDIT_CARD → SAVINGS → FIXED_ASSET → LOAN → OTHER` (alphabetical within each group).
- **Quick Entry Uniform 2-Column Colored Grid (`quick_entry_sheet.dart`):** Replaced uneven `Wrap` pills in `_AccountSelectorBlock` with a uniform 2-column `Row`/`Expanded` grid using each account's resolved custom color (4px colored left accent bar + soft tint when unselected, full custom gradient + white check when selected).
- **App-Wide Consistency:** Applied `sortAccountsBankMfsCash` across `QuickEntrySheet`, `AssetsScreen`, and `TransactionsScreen` account filter chips.
- **Release (`1.1.6+17`):** Bumped version to `1.1.6+17`, built Web PWA & `family-finance-1.1.6.apk`, published GitHub Release `v1.1.6`, synced live `app_remote_config` (`1.1.6`, build 17), and pushed to `origin/main`.
**Verification / notes:** `flutter analyze` clean (0 issues); `flutter test` 198/198 passing (including new `sortAccountsBankMfsCash` test in `account_card_design_test.dart`); Web & Android APK builds both exited 0.

### 2026-12-20 — Category-Wise Spending Breakdown Page (Option 6: Top-3 Podium + Full Breakdown + Drill-Down) + Release v1.1.7
**Prompt (summary):** Tapping the Dashboard "Spending Overview" donut card should open a detailed category-wise spending breakdown showing each category's total, percentage share, and individual transactions. After reviewing 6 interactive demo designs, owner selected **Option 6 — Top-3 Spotlight Podium + Full Breakdown & Transactions**.
**What was done:**
- **New `SpendingBreakdownScreen` (`lib/features/dashboard/spending_breakdown_screen.dart`, route `/spending-breakdown`):**
  - Month switcher (`← December 2026 →`), Total Monthly Expense summary strip (category count + transaction count, respecting privacy masking).
  - **Top-3 Spotlight Podium:** 3 gradient cards highlighting the top 3 spending categories (`#1`, `#2`, `#3`) with `%` share and amount; tapping selects that category for drill-down.
  - **Full Category Breakdown Card:** Lists every expense category (including Transfer Fees booked to expense categories so totals match the Dashboard donut 100%) with icon, entry count, amount, `%` share, and progress bar.
  - **Selected Category Drill-Down Card:** Displays every transaction for the selected category (date, account, member, note, amount); tapping any transaction opens `TransactionDetailSheet` for View/Edit/Void.
- **Dashboard Integration:** Made `SpendingDonutCard` tappable (`open_spending_breakdown_card`) with a subtle `›` chevron cue next to the month pill, pushing `/spending-breakdown?month=<selectedYearMonth>`.
- **Release (`1.1.7+18`):** Bumped version to `1.1.7+18`, built Web PWA & `family-finance-1.1.7.apk`, published GitHub Release `v1.1.7`, synced live `app_remote_config` (`1.1.7`, build 18), and pushed to `origin/main`.
**Verification / notes:** `flutter analyze` clean (0 issues); `flutter test` 200/200 passing (including 2 new tests in `test/features/dashboard/spending_breakdown_test.dart` covering expense+transfer fee bucketing and 360px Dashboard → Breakdown navigation); Web & Android APK builds both exited 0.

### 2026-12-20 — Dedicated Category Transactions Page (Option 2: Account Filter Pills + Vertical Timeline) + Release v1.1.8
**Prompt (summary):** Tapping any category in `SpendingBreakdownScreen` should immediately open a dedicated page showing all transactions under that category. After reviewing 5 designs, owner selected **Option 2 — Account-Wise Filter Pills + Vertical Timeline**.
**What was done:**
- **New `CategoryTransactionsScreen` (`lib/features/dashboard/category_transactions_screen.dart`, route `/spending-breakdown/category`):**
  - Displays a tinted category summary card (icon, name, `%` share of monthly total, entry count, bold total, respecting privacy masking).
  - **Account-Wise Filter Pills:** Computes exact per-account totals spent on this category (including Split Payment splits) with each account's custom color; tapping any account pill live-filters the timeline.
  - **Vertical Timeline Ledger:** Account-colored timeline dots + vertical rail alongside transaction cards (note, date, account, member, exact filtered amount); tapping any transaction opens `TransactionDetailSheet` for View/Edit/Void.
- **SpendingBreakdownScreen Navigation:** Wired every Top-3 Podium card and every category list row (with trailing `›` chevron) to navigate directly to `CategoryTransactionsScreen`, removing the bottom inline card.
- **Release (`1.1.8+19`):** Bumped version to `1.1.8+19`, built Web PWA & `family-finance-1.1.8.apk`, published GitHub Release `v1.1.8`, synced live `app_remote_config` (`1.1.8`, build 19), and pushed to `origin/main`.
**Verification / notes:** `flutter analyze` clean (0 issues); `flutter test` 200/200 passing (updated `spending_breakdown_test.dart` verifies Dashboard → Breakdown → CategoryTransactionsScreen at 360px); Web & Android APK builds both exited 0.

### 2026-12-20 — Preserve Original Entry Timestamp (`created_at`) When Editing Transactions
**Prompt (summary):** Editing an earlier same-day transaction caused it to jump to the top as the latest transaction of that day; preserve the original entry timestamp (`created_at`) on edit so chronological order and running balances remain accurate.
**What was done:**
- **Supabase Migration (`202612030026_preserve_created_at_on_edit.sql`, appended to `setup_all_in_one.sql`, applied live):** Updated `public.void_or_replace_transaction` and `public.edit_personal_due` to copy `created_at = v_existing.created_at` onto the replacement `journal_entries` row atomically within the same transaction.
- **Demo Store Parity (`lib/core/demo/demo_ledger_store.dart`):** Updated `DemoLedgerStore.voidOrReplaceTransaction` to preserve `target.createdAt` on the replacement entry.
**Verification / notes:** Verified live on Supabase in a rolled-back transaction that `new_entry.created_at = orig_entry.created_at` (takes effect immediately on both iPhone Web PWA and Android without requiring a new APK install); `flutter analyze` clean (0 issues); `flutter test` 201/201 passing (added chronological edit-order test in `test/features/assets/account_statement_test.dart`).

### 2026-12-20 — iOS PWA PDF Print Preview Back Button (In-Page Fullscreen Overlay — Option 1)
**Prompt (summary):** On iPhone Home Screen PWA, opening the PDF print preview trapped the user because there was no browser chrome or Back button. After reviewing 2 demo designs, owner selected **Option 1 — Clean App-Style Top Bar** (`← ফিরে যান` on left + `PDF সেভ / প্রিন্ট` on right).
**What was done:**
- **In-Page Fullscreen Print Preview (`lib/features/reports/pdf/html_print_web.dart`):** Replaced `window.open('', '_blank')` with an in-page fullscreen dialog overlay (`#fp-print-overlay`) featuring an iOS safe-area top bar (`padding-top: max(12px, env(safe-area-inset-top))`), a `← ফিরে যান` Back button that closes the overlay instantly without reloading Flutter, a `PDF সেভ / প্রিন্ট` button calling `window.print()`, `Escape`/`popstate` dismissal, and temporary `document.title` sync for Save-as-PDF filenames.
- **Scoped Print Styling (`@media print`):** Hides Flutter (`body > *:not(#fp-print-overlay)`) and the toolbar during printing so iOS Print / Save-as-PDF outputs only the clean multi-page A4 report; removes injected report `<style>` cleanly on close. Applies automatically to both Account Statement PDF and Monthly/Period Report PDF on Web/iOS PWA.
**Verification / notes:** `flutter analyze` clean (0 issues); `flutter build web --no-wasm-dry-run` succeeded (`build/web`); `flutter test` 201/201 passing; pushed to `origin/main` to deploy live GitHub Pages Web PWA (no new Android APK needed since Android uses native `Printing.convertHtml`).

### 2026-12-20 — Phase 1: Recurring Bills & 1-Tap Auto-Reminders + Release v1.1.9
**Prompt (summary):** Implement Phase 1 of the Smart AI & Automation roadmap (**Recurring Bills & 1-Tap Auto-Reminders**, 100% free on existing Supabase + Flutter stack) across both Android and iPhone Web PWA.
**What was done:**
- **Supabase Migration (`202612030027_recurring_bills.sql`, appended to `setup_all_in_one.sql`, applied live):** Added `public.recurring_bills` table (RLS for active family members + `supabase_realtime` enabled) and atomic `public.pay_recurring_bill` RPC delegating double-entry expense posting (including Split Payments & permissions) to `public.post_transaction` and stamping `last_paid_on`/`last_paid_entry_id`.
- **Flutter Recurring Bills Module (`lib/features/recurring/`):**
  - `recurring_bill_models.dart`: `RecurringFrequency` (`WEEKLY`/`MONTHLY`/`YEARLY`), `RecurringBill`, and pure `computeRecurringBillStatus` (month-end clamping, overdue/due-today/upcoming detection, Home highlight window).
  - `recurring_bill_repository.dart`: Live Supabase + Demo Mode repository, `recurringBillsProvider` with automatic Android local notification scheduling (`PushNotificationService.scheduleRecurringBillReminders`, IDs `9200..9259`).
  - `recurring_bills_screen.dart` (route `/recurring-bills`): Monthly commitment summary strip, grouped Due/Paid/Paused sections, quick preset chips (`বাসা ভাড়া`, `বিদ্যুৎ বিল`, `গ্যাস বিল`, `ইন্টারনেট বিল`, `স্কুল ফি`, `বুয়ার বেতন`, `পানির বিল`), Add/Edit sheet, and 1-Tap Pay sheet with editable amount + Split Payment support.
- **Dashboard & Realtime Integration:** Added `রেকারিং বিল / Bills` quick action tile to `HomeFeatureGrid`, surfaced upcoming/overdue recurring bills in `HomeTodoCard`, and wired `recurringBillsProvider` into pull-to-refresh & `LedgerLiveSyncHost`.
- **Release (`1.1.9+20`):** Bumped version to `1.1.9+20`, built Web PWA & `family-finance-1.1.9.apk`, published GitHub Release `v1.1.9`, synced live `app_remote_config` (`1.1.9`, build 20), and pushed to `origin/main`.
**Verification / notes:** `flutter analyze` clean (0 issues); `flutter test` 205/205 passing (including 4 new tests in `test/features/recurring/recurring_bills_test.dart` covering cycle math and 360px 1-tap Pay); live Supabase table/RPC/realtime verified; Web & Android APK builds both exited 0.

### 2026-12-20 — Phase 2: Bengali/English Voice Quick Entry & Smart Bank/bKash SMS Paste (Option 1) + Release v1.2.0
**Prompt (summary):** After establishing the permanent rule to always show 5–6 design options before implementing new features, show 6 designs for Phase 2 (**Voice Quick Entry + Smart SMS Paste**, ৳0/free). Owner selected **Option 1 — Smart Pill Bar inside `QuickEntrySheet` (`🎙️ মুখে বলুন` | `📋 SMS পেস্ট`)**.
**What was done:**
- **100% Offline Smart Parser (`lib/features/transactions/smart_entry_parser.dart`):** Pure-Dart zero-cost parser extracting `TxKind` (`Expense`/`Income`/`Transfer`), `amountPaisa`, `feePaisa`, source/destination accounts (matched against live family accounts with Bengali/English aliases for bKash/Nagad/Rocket/Brac/Pubali/UCB/Cash), category (across all 91 Expense & 51 Income categories + Bangladeshi merchant/utility keywords like Shwapno/DESCO/Titas/Lazz), date (`আজ`/`গতকাল`/`DD-Mon-YY`), and merchant/note while ignoring remaining balance & phone numbers.
- **Option 1 Smart Pill Bar (`lib/features/transactions/widgets/smart_entry_pill_bar.dart`):** Added `speech_to_text` (`^7.5.0`) + Android `RECORD_AUDIO` / `RecognitionService` query (`AndroidManifest.xml`), live listening waveform bar, 1-tap clipboard SMS paste + manual paste fallback (for iOS Safari), and green detected-field chips (`✓ ৳…`, `✓ ক্যাটাগরি`, `✓ অ্যাকাউন্ট`).
- **QuickEntrySheet Integration (`lib/features/transactions/quick_entry_sheet.dart`):** Wired `SmartEntryPillBar` above the Amount Hero input with `_applySmartParsedEntry` auto-filling kind, amount, fee, accounts, category, date, and note.
- **Release (`1.2.0+21`):** Rolled version to `1.2.0+21` per §3 Play Store numbering rule, built Web PWA & `family-finance-1.2.0.apk`, published GitHub Release `v1.2.0`, synced live `app_remote_config` (`1.2.0`, build 21), and pushed to `origin/main`.
**Verification / notes:** `flutter analyze` clean (0 issues); `flutter test` 211/211 passing (including 6 new tests in `test/features/transactions/smart_entry_parser_test.dart` covering Bengali voice, bKash Cash Out fee SMS, UCB card SMS, and 360px widget flow); Web & Android APK builds both exited 0.

### 2026-12-20 — Fix Recurring Bill Submit Button Nav Inset & Add Variable-Amount Bills + Release v1.2.1
**Prompt (summary):** On Android 3-button navigation, the "Save Bill" button in `New Recurring Bill` was clipped behind the system navigation bar; also allow leaving the amount blank for variable monthly bills (e.g. electricity/gas) so the actual amount is entered at payment time.
**What was done:**
- **Supabase Migration (`202612030028_variable_recurring_bills.sql`, appended to `setup_all_in_one.sql`, applied live):** Relaxed `recurring_bills.amount_paisa` constraint to `CHECK (amount_paisa >= 0)` (`0` = Variable Bill; `pay_recurring_bill` still enforces `amount > 0` before posting).
- **Sticky Bottom Bar + Nav Inset Fix (`lib/features/recurring/recurring_bills_screen.dart`):** Wrapped both `_RecurringBillFormSheet` and `_PayRecurringBillSheet` in `ConstrainedBox(maxHeight: 0.90)` + scrollable form + sticky bottom CTA padded by `max(viewInsets.bottom, viewPadding.bottom) + 18` so `Save Bill` / `Confirm & Pay` always stays cleanly above Android 3-button nav & iOS Home Indicator.
- **Variable Bill Logic (`recurring_bill_models.dart`, `recurring_bill_repository.dart`, `recurring_bills_screen.dart`, `home_sections.dart`):** Added `RecurringBill.isVariableAmount`, optional blank amount field in form, `ভেরিয়েবল বিল / Variable` labels on cards/To-Do/reminders, and autofocused blank amount input in `_PayRecurringBillSheet`.
- **Release (`1.2.1+22`):** Bumped version to `1.2.1+22`, built Web PWA & `family-finance-1.2.1.apk`, published GitHub Release `v1.2.1`, synced live `app_remote_config` (`1.2.1`, build 22), and pushed to `origin/main`.
**Verification / notes:** `flutter analyze` clean (0 issues); `flutter test` 212/212 passing (added Variable Bill widget test in `recurring_bills_test.dart`); Web & Android APK builds both exited 0.

### 2026-12-20 — True Gemini 3.5 Flash AI Voice & SMS Assistant (Option 1: AI Orb Sheet + Smart Action Card) + Release v1.2.2
**Prompt (summary):** Replace the offline speech-to-text/regex voice bar with a **true AI Voice Assistant** powered by **Gemini 3.5 Flash** that listens to raw Bengali/Banglish audio and acts intelligently (matching real accounts/categories, spoken Bengali numbers, split payments, transfer fees, dates, and multi-entry batches). After reviewing 6 designs, owner selected **Option 1 — AI Orb Sheet + Smart Action Card** and provided a Gemini API key.
**What was done:**
- **Supabase Edge Function (`supabase/functions/ai-parse-entry/index.ts`, deployed ACTIVE `version: 1`):** Verifies caller JWT, reads `GEMINI_API_KEY` + `GEMINI_MODEL=gemini-3.5-flash` from Supabase Secrets (never bundled in client), sends raw `audio/wav` or SMS/text + the family's live accounts/categories/members to Gemini 3.5 Flash with strict JSON Schema output (`transcript` + `entries[]` with exact UUIDs, `funding_splits`, `fee_paisa`, `entry_date`, `attributed_member_id`).
- **Cross-Platform Audio Recorder & AI Client (`lib/features/transactions/ai_voice_service.dart`, `record: ^7.2.0`):** Captures 16 kHz mono PCM16 streams on both Android and Web/iOS PWA and wraps into standard 44-byte RIFF WAV (`wrapPcm16AsWav`) for native Gemini audio understanding.
- **Option 1 AI Voice Orb Sheet (`lib/features/transactions/widgets/ai_voice_orb_sheet.dart`):** Dark-teal gradient header with pulsing Mic Orb (`🎙️ ভয়েস` / `📋 SMS / টেক্সট` tabs), live transcript, Smart Action Cards (supporting single or multi-entry batches + Split Payment breakdown), and safe-area sticky footer (`✏️ এডিট` → fills `QuickEntrySheet`, or `✓ সরাসরি সেভ` → posts directly to the ledger).
- **Release (`1.2.2+23`):** Bumped version to `1.2.2+23`, built Web PWA & `family-finance-1.2.2.apk`, published GitHub Release `v1.2.2`, synced live `app_remote_config` (`1.2.2`, build 23), and pushed to `origin/main`.
**Verification / notes:** Verified `gemini-3.5-flash` live with owner's key (`200 OK`) and stored securely in Supabase Secrets; `flutter analyze` clean (0 issues); `flutter test` 215/215 passing (added 3 tests in `test/features/transactions/ai_voice_orb_test.dart`); Web & Android APK builds both exited 0.

### 2026-12-20 — AI Voice 30× Speed Optimization (`gemini-3.5-flash-lite` + Compact Code Mapping)
**Prompt (summary):** AI Voice worked accurately as desired, but took 60–90 seconds per entry; diagnose and make it fast.
**What was done:**
- **Benchmark Diagnosis:** Live benchmark showed `gemini-3.5-flash` took ~12.8 s even for a 1-line prompt (and 60–90 s with 160 full UUIDs + audio), whereas `gemini-3.5-flash-lite` responded in **1.5 s** with full Bengali accuracy.
- **Server-Side Optimization (`supabase/functions/ai-parse-entry/index.ts`, deployed ACTIVE `version: 4`):** Switched `GEMINI_MODEL` Supabase Secret & default to `gemini-3.5-flash-lite` (with fallback to `gemini-3.5-flash`), and replaced all 160 36-char UUIDs in the prompt/output with ultra-compact codes (`W1..`, `E1..`, `I1..`, `M1..`) mapped back to real UUIDs on the server — cutting token payload by ~70%.
**Verification / notes:** Deployed live to Supabase; takes effect immediately on both Android `v1.2.2` and iPhone Web PWA without requiring a new APK install.

### 2026-12-20 — Super Admin AI API Key Series & Auto-Failover Manager (Option 3) + Release v1.2.3
**Prompt (summary):** Add a Super Admin panel section where the owner can paste unlimited Gemini API keys in series with an Add button and Save button so the server automatically fails over from Key #1 → Key #2 → Key #3 when quota runs out. After reviewing 6 designs, owner selected **Option 3 — Top Paste Box with Custom Label + Bottom Drag-to-Reorder Series**.
**What was done:**
- **Supabase Migration (`202612030029_ai_api_keys_series.sql`, appended to `setup_all_in_one.sql`, applied live):** Created `public.app_ai_api_keys` (strict `is_app_admin()` RLS so non-admin users can never read keys) and atomic `public.admin_save_ai_api_keys(p_keys jsonb)` RPC preserving `usage_count`/`last_used_at` for retained keys. Seeded live Key #1 (`Primary Gemini Key`).
- **Edge Function Multi-Key Failover (`supabase/functions/ai-parse-entry/index.ts`, deployed ACTIVE `version: 5`):** Loads active keys ordered by `priority_order ASC` via service role (with `GEMINI_API_KEY` env fallback), automatically fails over to the next key on HTTP `429`/`401`/`403`/`5xx`, logs `last_error` on failing keys, and increments `usage_count` on the active working key.
- **Super Admin Option 3 UI (`lib/features/admin_control/ai_api_keys_widget.dart`, mounted in `super_admin_screen.dart` Control tab):** Top paste box (custom label + API key + 1-tap clipboard paste + `+ সিরিজে যোগ করুন`), bottom `ReorderableListView` with `≡` drag handles, `#1/#2/#3` priority badges, masked keys with 👁️ eye toggle, live usage count / error badge, delete button, and `✓ সিরিজ সেভ করুন`.
- **Release (`1.2.3+24`):** Bumped version to `1.2.3+24`, built Web PWA & `family-finance-1.2.3.apk`, published GitHub Release `v1.2.3`, synced live `app_remote_config` (`1.2.3`, build 24), and pushed to `origin/main`.
**Verification / notes:** `flutter analyze` clean (0 issues); `flutter test` 217/217 passing (including 2 new tests in `test/features/admin_control/ai_api_keys_test.dart`); Web & Android APK builds both exited 0.

### 2026-12-20 — Phase 3: Camera Receipt Scanner & Warranty Vault (Option 5) + Release v1.2.4
**Prompt (summary):** After reviewing 6 designs for Phase 3 (**Camera Receipt Scanner & Receipt Vault**), owner selected **Option 5 — Receipt Scanner + Warranty Expiry Tracker** (100% free via `gemini-3.5-flash-lite` + 1 GB free Supabase Storage).
**What was done:**
- **Supabase Storage & Migration (`202612030030_receipts_and_warranty_vault.sql`, appended to `setup_all_in_one.sql`, applied live):** Provisioned private `receipts` Storage bucket (5 MB limit, family-scoped RLS) and `public.entry_receipts` table (`warranty_months`, `warranty_expires_on`, RLS + `supabase_realtime`).
- **Gemini Vision Upgrade (`supabase/functions/ai-parse-entry/index.ts`, deployed ACTIVE `version: 6`):** Added `image_base64`/`image_mime_type` support using the existing `gemini-3.5-flash-lite` Multi-Key Failover Pool (~2 s receipt parsing for Bengali/English cash memos).
- **Receipt & Warranty Vault (`lib/features/receipts/`):** Added `EntryReceipt` & `computeWarrantyExpiry` (`receipt_models.dart`), `ReceiptRepository` & `familyReceiptsProvider` (`receipt_repository.dart`) with Android local warranty expiry notifications (30d + 1d before expiry, IDs `9300..9359`), and `ReceiptVaultScreen` (`/receipts`, filter tabs All/Warranty/Expiring, pinch-to-zoom full-screen viewer).
- **Option 5 Integration:** Added 3rd tab `📷 রিসিট` (Camera/Gallery via `image_picker: ^1.2.4` + Warranty Tracker chips `নেই/৬ মাস/১ বছর/২ বছর/৩ বছর`) in `AiVoiceOrbSheet`, 3-pill AI bar (`AI ভয়েস | রিসিট | SMS`) in `QuickEntrySheet`, attached receipt viewer card in `TransactionDetailSheet`, `রিসিট ভল্ট` tile in `HomeFeatureGrid`, and expiring warranty alerts in `HomeTodoCard`.
- **Release (`1.2.4+25`):** Bumped version to `1.2.4+25`, built Web PWA & `family-finance-1.2.4.apk`, published GitHub Release `v1.2.4`, synced live `app_remote_config` (`1.2.4`, build 25), and pushed to `origin/main`.
**Verification / notes:** `flutter analyze` clean (0 issues); `flutter test` 219/219 passing (including 2 new tests in `test/features/receipts/receipt_vault_test.dart`); Web & Android APK builds both exited 0.

### 2026-12-20 — Phase 4: Android Auto Bank & bKash Notification Parser (Option 1) + Release v1.2.5
**Prompt (summary):** After reviewing 6 designs for Phase 4 (**Android Auto Bank/bKash Notification Parser**, 100% private/offline and Play-Store friendly), owner selected **Option 1 — Home Dashboard Auto-Capture Banner + Pending Review Sheet**.
**What was done:**
- **Native Android `BankNotificationListenerService` (`android/.../BankNotificationListenerService.kt`, `MainActivity.kt`, `AndroidManifest.xml`):** Play-Store friendly `NotificationListenerService` capturing Bangladeshi Bank/MFS transaction alerts (`bKash`, `Nagad`, `Rocket`, `Brac Bank`, `Pubali`, `UCB`, `City`, `DBBL`, `EBL`, etc.) strictly offline in local `SharedPreferences` (filters out OTP/PIN/verification codes, de-duplicates within 5 minutes, exposes `com.familyfinance/bank_notifications` `MethodChannel`).
- **Option 1 Dashboard Banner & Review Sheet (`lib/features/auto_inbox/`):**
  - `bank_notification_service.dart`: Safe cross-platform `MethodChannel` bridge + `bankListenerEnabledProvider` & `pendingBankNotificationsProvider`.
  - `auto_inbox_banner_and_sheet.dart`: `AutoBankInboxBanner` (shown on Home only when pending items exist) opening `AutoBankReviewSheet` with 0ms offline parsing via `SmartEntryParser`, source badges (`bKash`/`UCB`/etc.), fee display, and 1-tap `✓ লেজারে অ্যাড` / `✏️ এডিট` / `✕` dismiss actions.
- **Settings & Sync Integration:** Added 1-tap `অটো ব্যাংক ও বিকাশ ডিটেক্টর` Notification Access enable tile in `SettingsScreen` (Android) and wired `pendingBankNotificationsProvider` into pull-to-refresh & `LedgerLiveSyncHost`.
- **Release (`1.2.5+26`):** Bumped version to `1.2.5+26`, built Web PWA & `family-finance-1.2.5.apk`, published GitHub Release `v1.2.5`, synced live `app_remote_config` (`1.2.5`, build 26), and pushed to `origin/main`.
**Verification / notes:** `flutter analyze` clean (0 issues); `flutter test` 220/220 passing (including 360px widget test in `test/features/auto_inbox/auto_bank_inbox_test.dart`); Web & Android APK builds both exited 0.

### 2026-12-20 — Auto Zakat Calculator (Option 1: Premium Islamic Fintech) + Release v1.2.6
**Prompt (summary):** Owner asked to build a Zakat Calculator powered by Family Finance's live double-entry balance sheet. After reviewing 6 design options, owner selected **Option 1 — Recommended (Premium Islamic Fintech: Emerald-Gold Hero Card + Auto-Filled Breakdown + Progress Bar + 1-Tap Pay & PDF)**.
**What was done:**
- **Zakat Calculation Engine & Per-Family/Year Persistence (`lib/features/zakat/zakat_models.dart`, `zakat_provider.dart`):** Automatically pulls live balances from `familyLedgerMetadataProvider` across Cash/Bank/MFS, FDR/DPS Savings, Receivables, and Deductible Liabilities (Credit Cards, Loans, Payables, Security Deposits Held), while automatically excluding personal Fixed Assets (home/car). Supports Silver Nisab (52.5 vori, default) & Gold Nisab (7.5 vori), editable per-vori market rates, Gold/Silver vori & optional business inventory inputs, per-account include/exclude checkboxes, and persisted per-year payment logs in `SharedPreferences`.
- **Option 1 Premium Islamic Fintech UI & 1-Tap Pay (`lib/features/zakat/zakat_calculator_screen.dart`):** Emerald-Gold gradient hero card displaying exact 2.5% payable Zakat, Nisab status badge, Net Zakatable Wealth, Paid vs Remaining progress bar, year selector, Silver/Gold Nisab segmented switcher, expandable account breakdown cards, Gold/Silver & Rates bottom sheet, and 1-tap `যাকাত পে করুন` sheet that posts a real expense transaction to the double-entry ledger and updates the Zakat payment progress immediately.
- **Printable Bengali/English Zakat Statement PDF (`lib/features/zakat/zakat_pdf_builder.dart`):** Generates A4 HTML/PDF Zakat statement (Web/iOS PWA safe-area overlay via `printHtmlDocument`, Android native via `Printing.convertHtml` + `Printing.layoutPdf`).
- **Routing & Home Grid:** Registered `/zakat` in `lib/app.dart` and added `যাকাত` (`quick_action_zakat`) tile in `HomeFeatureGrid` (`lib/features/dashboard/widgets/home_sections.dart`).
- **Release (`1.2.6+27`):** Bumped version to `1.2.6+27`, built Web PWA & `family-finance-1.2.6.apk`, published GitHub Release `v1.2.6`, synced live `app_remote_config` (`1.2.6`, build 27), and pushed to `origin/main`.
**Verification / notes:** `flutter analyze` clean (0 issues); `flutter test` 225/225 passing (including 5 new unit + 360px widget tests in `test/zakat_calculator_test.dart`); Web & Android APK builds both exited 0.

### 2026-12-20 — Gold/Silver & Land/Property Wealth Vault (Option 1) + Live Zakat Sync + Release v1.2.7
**Prompt (summary):** Owner requested dedicated Asset classes for Gold/Silver and Land/Real Estate integrated with double-entry Net Worth and Auto Zakat Calculator. After reviewing 6 design options, owner selected **Option 1 — Unified Wealth Vault (Emerald-Gold Summary Card + 2-Tab Gold/Silver & Land/Flat)**.
**What was done:**
- **Supabase Migration (`202612030031_precious_metals_and_land_properties.sql`, appended to `setup_all_in_one.sql`, applied live):** Added `PRECIOUS_METAL` and `LAND_PROPERTY` to `public.account_subtype`, updated `accounts_valid_type_subtype`, `create_account`, and `revalue_asset`. Provisioned `public.precious_metals` (Gold/Silver, 24K/22K/21K/18K/Traditional, vori weight, BAJUS rates, owner, locker) and `public.land_properties` (Plot/Agricultural/Flat/Commercial, Katha/Decimal/Bigha/Acre/Sqft, Purpose `PERSONAL_USE`/`RENTAL_HOLD`/`RESALE_INVESTMENT`, Mouza/Dag/Khatian/Deed/Share %) with family RLS, Realtime, and RPCs (`save_precious_metal`, `revalue_precious_metal`, `save_land_property`, `list_wealth_assets`).
- **Option 1 Unified Wealth Vault (`lib/features/wealth/`):** Added `wealth_models.dart` (Bangladesh unit converters vori/ana/roti ↔ grams, katha/bigha ↔ decimal, gain % & zakatable land filter), `wealth_repository.dart`, and `wealth_vault_screen.dart` (`/wealth`, Home tile `স্বর্ণ ও জমি`, Emerald-Gold summary card, 2-tab switcher, Add/Edit sheets supporting existing Opening Equity vs Purchase from account, and 1-tap BAJUS/Property market revaluation).
- **100% Live Zakat Sync (`lib/features/zakat/`):** `ZakatSummary.calculate`, `ZakatCalculatorScreen`, and `ZakatPdfBuilder` automatically pull all `PRECIOUS_METAL` accounts and `RESALE_INVESTMENT` `LAND_PROPERTY` accounts into Zakatable Wealth (individually toggleable), while automatically excluding `PERSONAL_USE` and `RENTAL_HOLD` land.
- **Release (`1.2.7+28`):** Bumped version to `1.2.7+28`, built Web PWA & `family-finance-1.2.7.apk`, published GitHub Release `v1.2.7`, synced live `app_remote_config` (`1.2.7`, build 28), and pushed to `origin/main`.
**Verification / notes:** `flutter analyze` clean (0 issues); `flutter test` 228/228 passing (including 3 new unit + 360px widget tests in `test/wealth_vault_test.dart`); Web & Android APK builds both exited 0.

### 2026-12-20 — Family Dream Goals (Option 2: Circular Progress Ring Grid) + Release v1.2.8
**Prompt (summary):** Owner asked to build Dream Goals (family savings targets). After reviewing 6 visual design options, owner selected **Option 2 — 2-Column Visual Circular Progress Ring Grid**.
**What was done:**
- **Supabase Migration (`202612030032_dream_goals.sql`, appended to `setup_all_in_one.sql`, applied live):** Created `public.dream_goals` (title, emoji, color, target/saved paisa, optional target date, optional live `linked_account_id`) and `public.dream_goal_contributions` with family-scoped RLS, Realtime, and atomic `public.contribute_dream_goal` RPC (which optionally posts a balanced `TRANSFER` / `SAVINGS_CONTRIBUTION` into the linked bank/DPS account).
- **Option 2 Circular Ring Grid (`lib/features/goals/`):** Added `dream_goal_models.dart` (curated presets, live linked balance resolution, smart monthly savings suggestion), `dream_goal_repository.dart`, and `dream_goals_screen.dart` (`/goals`, Home tile `ড্রিম গোলস`, compact summary banner, 2-column custom-painted circular progress ring cards with centered emojis, goal detail & 1-tap deposit bottom sheet, and Create/Edit sheet with presets, color picker, date picker & optional account linking).
- **Release (`1.2.8+29`):** Bumped version to `1.2.8+29`, built Web PWA & `family-finance-1.2.8.apk`, published GitHub Release `v1.2.8`, synced live `app_remote_config` (`1.2.8`, build 29), and pushed to `origin/main`.
**Verification / notes:** `flutter analyze` clean (0 issues); `flutter test` 230/230 passing (including 2 new unit + 360px widget tests in `test/dream_goals_test.dart`); Web & Android APK builds both exited 0.

### 2026-12-20 — iPhone Apple Shortcuts SMS Auto-Capture & Gemini AI Automation (Option 1) + Zakat Nisab UI Polish + Release v1.2.9
**Prompt (summary):** Owner requested iPhone Apple Shortcuts SMS auto-capture (Option 1: 3-Step Guided Setup + 1-Tap Copy + Live Test + Review/Auto-Save Toggle) plus clearer Zakat Silver/Gold Nisab labels synced with tracked Gold/Silver market rates.
**What was done:**
- **Zakat Nisab Clarity (`lib/features/zakat/zakat_calculator_screen.dart`):** Added explicit `নিসাবের মানদণ্ড (যাকাত ফরজের ন্যূনতম সীমা)` header, live threshold amounts under Silver (52.5 vori) & Gold (7.5 vori) tabs, automatic Gold/Silver per-vori rate sync from tracked Wealth Vault items, and renamed extra manual metals row to `অতিরিক্ত স্বর্ণ/রূপা ও ব্যবসায়িক পণ্য`.
- **Supabase Migration (`202612030033_iphone_sms_automation.sql`, appended to `setup_all_in_one.sql`, applied live):** Created `public.sms_webhook_tokens` (per-member revocable secret token + `auto_post` mode) and `public.pending_sms_entries` (family RLS + `supabase_realtime`) with RPCs `get_or_create_sms_webhook_token` and `set_sms_webhook_auto_post`.
- **Edge Function (`supabase/functions/iphone-sms-webhook/index.ts`, deployed ACTIVE with `verify_jwt: false`):** Authenticates via personal `?t=<token>`, filters out OTP/PIN messages, deduplicates within 5 minutes, parses Bangladeshi Bank/MFS SMS via `gemini-3.5-flash-lite` Multi-Key Failover Pool, and either posts directly (`AUTO_POSTED`) when `auto_post = true` or queues in `pending_sms_entries` (`PENDING`) for instant Home Dashboard review.
- **Option 1 UI & Home Banner (`lib/features/sms_automation/`):** Added `IphoneShortcutScreen` (`/iphone-shortcut`, reachable from Settings `🍎 iPhone SMS শর্টকাট অটোমেশন`), 1-tap copyable webhook URL & BD bank sender chips, hands-free auto-save toggle, live `🧪 টেস্ট SMS` verifier, and `CloudSmsInboxBanner` on `DashboardScreen`.
- **Release (`1.2.9+30`):** Bumped version to `1.2.9+30`, built Web PWA & `family-finance-1.2.9.apk`, published GitHub Release `v1.2.9`, synced live `app_remote_config` (`1.2.9`, build 30), and pushed to `origin/main`.
**Verification / notes:** `flutter analyze` clean (0 issues); `flutter test` 232/232 passing (including 2 new unit + 360px widget tests in `test/iphone_shortcut_test.dart`); Web & Android APK builds both exited 0.

### 2026-12-20 — Android Banking App Push Notification Upgrade + Home SMS Edit Sheet (Option 1) + Recurring Next-Month Start + Release v1.3.0
**Prompt (summary):** Upgraded Android NotificationListener to capture push notifications from all major Bangladeshi banking/MFS apps (bKash, Nagad, Rocket, Pubali PI Banking, BRAC Astha, UCB Unet/Upay, Citytouch, DBBL NexusPay, EBL Skybanking, Islami Bank CellFin) with 1-tap Gemini AI category matching, moved iPhone SMS review & Option 1 searchable Edit Sheet onto Home, improved AI category matching for BD bank SMS, and added "Start from next month" / 1-tap "Move to next month" for Recurring Bills.
**What was done:**
- **Android Push Notification Upgrade (`BankNotificationListenerService.kt`, `auto_inbox_banner_and_sheet.dart`):** Added package-level detection for 17+ Bangladeshi banking/MFS apps (including Pubali PI Banking, BRAC Astha, UCB, Citytouch, NexusPay, Skybanking, CellFin, bKash, Nagad) and 1-tap `✨ AI খাত` Gemini AI matching inside `AutoBankReviewSheet`.
- **Home SMS Review & Option 1 Searchable Edit Sheet (`cloud_sms_inbox_banner.dart`, `iphone-sms-webhook/index.ts`):** Moved pending SMS review directly onto Home with an Emerald fintech Edit Sheet, colored account pills, frequent suggestion chips, and `showGroupedCategoryPicker` search; added BD banking SMS rules + phone owner matching in `iphone-sms-webhook`.
- **Recurring Bills Next-Cycle Support (`recurring_bill_repository.dart`, `recurring_bills_screen.dart`):** Added `সামনের মাস থেকে চালু করুন` toggle on bill creation (auto-enabled when dueDay < today) and 1-tap `সামনের মাসে` button on unpaid/overdue cards.
- **Release (`1.3.0+31`):** Bumped version to `1.3.0+31`, built Web PWA & `family-finance-1.3.0.apk`, published GitHub Release `v1.3.0`, synced live `app_remote_config` (`1.3.0`, build 31), and pushed to `origin/main`.
**Verification / notes:** `flutter analyze` clean (0 issues); `flutter test` 233/233 passing; Web & Android APK builds both exited 0.


### 2026-12-21 — Super Admin AI API Key Quota, Usage & Live Refill Countdown (Option 1) + Release v1.3.1
**Prompt (summary):** Owner asked to show each Gemini AI API key's daily usage, quota limit, remaining calls, and live refill countdown timer in the Super Admin Control Panel. After reviewing 6 design options, owner selected **Option 1 — Pool Summary Banner + Per-Key Live Quota Bar & Refill Countdown Badge**.
**What was done:**
- **Supabase Migration (`202612030034_ai_api_keys_quota_tracking.sql`, appended to `setup_all_in_one.sql`, applied live):** Added `daily_usage_count`, `daily_limit`, `usage_pt_date`, and `cooldown_until` to `public.app_ai_api_keys`; updated `admin_save_ai_api_keys` to preserve daily/lifetime stats and save per-key `daily_limit`; added service-role RPCs `record_ai_key_usage`, `increment_ai_key_usage`, and `record_ai_key_error` (auto-resetting daily counts at Midnight `America/Los_Angeles` PT and setting `cooldown_until` on HTTP 429/5xx).
- **Edge Functions (`ai-parse-entry`, `iphone-sms-webhook`, deployed live):** Prioritized non-cooling keys first in the failover pool and recorded live daily usage / HTTP 429 cooldowns via `record_ai_key_usage` and `record_ai_key_error`.
- **Option 1 Super Admin UI (`lib/features/admin_control/ai_api_keys_widget.dart`):** Added `AiQuotaClock` (accurate US Pacific PST/PDT DST midnight reset calculator), live 1-second countdown timer, Emerald Pool Summary Banner (`used / total limit`, remaining, live refill pill, manual refresh), per-key color-coded quota progress bars (emerald/amber/red), status pills (`● সক্রিয়`, `⚠️ ৭৫%+ পূর্ণ`, `⏳ লিমিট শেষ`), and editable daily limit dialog.
- **Release (`1.3.1+32`):** Bumped version to `1.3.1+32`, built Web PWA & `family-finance-1.3.1.apk`, published GitHub Release `v1.3.1`, synced live `app_remote_config` (`1.3.1`, build 32), and pushed to `origin/main`.
**Verification / notes:** `flutter analyze` clean (0 issues); `flutter test` 238/238 passing (including 5 new unit + 360px widget tests in `test/admin_ai_quota_test.dart`); Web & Android APK builds both exited 0.


### 2026-12-21 — Dedicated Family AI Assistant (Text + Voice Chat, Live Q&A & Multi-Intent Actions) + 100% AI Reliability Upgrade + Release v1.3.2
**Prompt (summary):** Owner requested 100% AI request reliability (no intermittent internet/timeout drops) and a dedicated AI Assistant screen where users can type or speak commands (Transactions, Shopping Lists, Projects, Personal Dues, Dream Goals) and ask live financial questions. Owner approved `ai_assistant_plan.md`.
**What was done:**
- **100% AI Reliability Upgrade (`ai_voice_service.dart`, `ai_voice_orb_sheet.dart`, `ai-parse-entry/index.ts`):** Added `invokeEdgeFunctionWithRetry` (3 attempts with exponential backoff, automatic `auth.refreshSession()` on HTTP 401, 35s per-attempt timeout), switched voice recording to 8kHz mono PCM WAV (50% smaller/faster upload), preserved last audio/image/text with 1-tap Retry, and upgraded Edge Functions with 4-tier Gemini model fallback (`gemini-3.5-flash-lite → 2.5-flash-lite → 3.5-flash → 2.5-flash`), 18s AbortController timeout, and network `try/catch`.
- **New Edge Function (`supabase/functions/ai-assistant/index.ts`, deployed live):** Loads live family financial context (net worth, account balances, monthly income/expense vs last month, top categories, recent transactions, personal dues, active projects, open shopping lists, dream goals, recurring bills) and returns structured Bengali/English answers (`reply_text`, `highlights[]`) plus 1-tap `actions[]` using the Super Admin Multi-Key Failover Pool & Quota Tracker.
- **Dedicated AI Assistant Screen (`lib/features/assistant/`, route `/assistant`, Home tile `AI অ্যাসিস্ট্যান্ট`):** Built Option 1 Emerald Fintech AI Co-Pilot with text/voice/photo composer, starter prompt chips, persisted chat history, live metric highlight cards, and safe 1-tap confirmation cards wired to `TransactionsRepository`, `PlanningRepository`, `DuesRepository`, and `DreamGoalRepository`.
- **Release (`1.3.2+33`):** Bumped version to `1.3.2+33`, built Web PWA & `family-finance-1.3.2.apk`, published GitHub Release `v1.3.2`, synced live `app_remote_config` (`1.3.2`, build 33), and pushed to `origin/main`.
**Verification / notes:** `flutter analyze` clean (0 issues); `flutter test` 240/240 passing (including 2 new unit + 360px widget tests in `test/ai_assistant_test.dart`); Web & Android APK builds both exited 0.


### 2026-12-21 — Dedicated AI Assistant Option 2 Styling (ChatGPT-Style Clean White Hub) + Release v1.3.3
**Prompt (summary):** Owner selected **Option 2 — Chat + Quick Starter Hub (ChatGPT Style)** for the Dedicated AI Assistant.
**What was done:**
- **Option 2 Styling (`lib/features/assistant/ai_assistant_screen.dart`):** Updated the Dedicated AI Assistant to Option 2's clean white ChatGPT-style interface (crisp white AppBar with `🤖 AI অ্যাসিস্ট্যান্ট` + green `Gemini` pill, centered Quick Starter Hub with 4 pill prompt chips, soft emerald-tinted circular camera button, and rounded composer bar).
- **Release (`1.3.3+34`):** Bumped version to `1.3.3+34`, built Web PWA & `family-finance-1.3.3.apk`, published GitHub Release `v1.3.3`, synced live `app_remote_config` (`1.3.3`, build 34), and pushed to `origin/main`.
**Verification / notes:** `flutter analyze` clean (0 issues); `flutter test` 240/240 passing; Web & Android APK builds both exited 0.


### 2026-12-21 — Home Personal Liquid Balance Hero (Option 5: Visual Share Bar, Zero Emojis) + Personal Financial Advisor AI Fix + Idempotent Edit Fix + Release v1.3.4
**Prompt (summary):** Owner asked for the Home hero card to display strictly their own personal liquid balance (consolidated Bank + MFS + Cash only, never Joint or other members' accounts or non-liquid assets), selecting **Option 5 — Visual Share Bar (Bank / MFS / Cash %)** with zero emojis and account-color matching.
**What was done:**
- **Option 5 Personal Balance Hero (`lib/features/dashboard/widgets/net_worth_hero_card.dart`, `dashboard_screen.dart`):** Added `PersonalLiquidBreakdown` strictly filtering to `ownerMemberId == currentMemberId` and `ASSET` subtypes `BANK`, `MFS`, `CASH` (consolidating multiple banks, multiple MFS wallets, and multiple cash wallets into 3 totals), dynamically using each group's primary account custom `cardColor`, rendering a clean segmented share bar and 3-column percentage + balance legend with zero emojis.
- **Included Server Fixes (already live):** Idempotent `void_or_replace_transaction` retry guard (`202612030035_idempotent_void_or_replace.sql`) and `ai-assistant` live `DashboardSummary`/`MonthlyReport` JSON key alignment + Personal Financial Advisor prompt upgrade.
- **Release (`1.3.4+35`):** Bumped version to `1.3.4+35`, built Web PWA & `family-finance-1.3.4.apk`, published GitHub Release `v1.3.4`, synced live `app_remote_config` (`1.3.4`, build 35), and pushed to `origin/main`.
**Verification / notes:** `flutter analyze` clean (0 issues); `flutter test` 242/242 passing (including 2 new unit + 360px widget tests in `test/personal_balance_hero_test.dart`); Web & Android APK builds both exited 0.


### 2026-12-21 — AI Assistant Action Card Edit & Searchable Category Picker (Option 1) + Strict Personal Wallet Matching + Account Ownership Editing + Release v1.3.5
**Prompt (summary):** Owner requested Option 1 (inline clickable Account & searchable Category chips + full Edit sheet) on AI Assistant chat action cards, strict per-member personal wallet selection when speaking ("ক্যাশ/ব্যাংক" picks the logged-in member's own wallet rather than another member's or Joint), and the ability to change account ownership (Personal ↔ Joint) from Edit Account plus fixing `Pubali Bank Joint` to Joint.
**What was done:**
- **Supabase Migration (`202612030036_update_account_owner.sql`, appended to `setup_all_in_one.sql`, applied live):** Extended `public.update_account` with optional `p_owner_member_id` and `p_update_owner` so Family Head can reassign any account between Joint (`NULL`) and any family member; updated `Pubali Bank Joint` live to `owner_member_id = NULL`.
- **Edit Account Ownership UI (`assets_repository.dart`, `head_account_sheets.dart`):** Added `অ্যাকাউন্টের মালিকানা` (`যৌথ অ্যাকাউন্ট (Joint)` / individual members) dropdown inside `EditAccountSheet`.
- **Strict Personal Wallet Matching (`ai-assistant/index.ts` deployed live + `ai_assistant_screen.dart`):** Tagged every wallet with `OWNER:<name>,CURRENT_USER` or `JOINT` in the Gemini prompt with explicit priority rules for the logged-in speaker, and updated Flutter fallback wallet resolution to prefer the logged-in member's own personal Cash/Bank/MFS wallet first.
- **Option 1 AI Assistant Action Card Edit & Category Picker (`ai_assistant_models.dart`, `ai_assistant_screen.dart`):** Added clickable inline Account Chip, clickable inline Searchable Category Chip (`showGroupedCategoryPicker`), and full `এডিট` bottom sheet (amount, txKind, account, searchable category, title, note, person) alongside `বাদ` and `✓ সেভ করুন`.
- **Release (`1.3.5+36`):** Bumped version to `1.3.5+36`, built Web PWA & `family-finance-1.3.5.apk`, published GitHub Release `v1.3.5`, synced live `app_remote_config` (`1.3.5`, build 36), and pushed to `origin/main`.
**Verification / notes:** `flutter analyze` clean (0 issues); targeted & full test suites passing; Web & Android APK builds both exited 0.


### 2026-12-21 — Share to Family Finance: Payment Screenshot & Receipt Auto-Capture (Option 1) + Release v1.3.6
**Prompt (summary):** Owner selected **Feature #2 — Share to Family Finance (bKash/Nagad/Bank Payment Screenshot Auto-Capture)** and chose **Option 1 — Emerald Screenshot Hero + 1-Tap Review Sheet**.
**What was done:**
- **Native Android Share Sheet (`AndroidManifest.xml`, `MainActivity.kt`):** Added `ACTION_SEND` intent filters for `image/*` and `text/plain`, pure Kotlin `com.familyfinance/share_intent` MethodChannel bridge (cold-start & warm `onNewIntent`) with automatic image downscaling/JPEG compression (max 1280px, Q76).
- **Web Share Target (`web/manifest.json`):** Added `share_target` support for installed PWAs.
- **Option 1 Shared Payment Review Sheet (`lib/features/share_capture/`):** Built `ShareIntentService`, `ShareIntentHost` (wired into `MainShellScaffold`), and `SharedPaymentReviewSheet` with Emerald Hero header + zoomable screenshot thumbnail, Gemini AI auto-extraction (via 3x auto-retry `ai-parse-entry`), editable amount/fee/note, personal-first wallet selector, searchable `showGroupedCategoryPicker`, and optional 1-tap Receipt Vault archival.
- **Release (`1.3.6+37`):** Bumped version to `1.3.6+37`, built Web PWA & `family-finance-1.3.6.apk`, published GitHub Release `v1.3.6`, synced live `app_remote_config` (`1.3.6`, build 37), and pushed to `origin/main`.
**Verification / notes:** `flutter analyze` clean (0 issues); `flutter test` 244/244 passing (including 2 new unit + 360px widget tests in `test/share_capture_test.dart`); Web & Android APK builds both exited 0.



### 2026-12-22 — Credit Card EMI Manager & Monthly Interest Tracker (Option 1) + Release v1.3.7
**Prompt (summary):** Owner needed full support for Credit Card EMIs — both newly converted purchases (e.g., UCB `BDT 12475.30 converted to 12 EMI of BDT 1039.61 each` where the lump-sum is reversed from the current statement bill) and already-running mid-cycle EMIs from a bank statement (`7/24`, `4/6`), plus separate reducing-balance **EMI Interest Charges** on monthly statement posting. Selected **Option 1 — Card-Integrated EMI Tracker**.
**What was done:**
- **Supabase Migration (`202612030037_credit_card_emis.sql`, appended to `setup_all_in_one.sql`, applied live):** Created `public.credit_card_emis` table (with RLS policies & `supabase_realtime`) plus 3 atomic RPCs: `create_credit_card_emi` (supports both fresh purchase conversion with optional current-bill lump-sum reversal and already-running mid-cycle EMIs), `post_credit_card_emi_installment` (idempotent 1-tap monthly posting of principal installment + optional separate EMI Interest Charge to an Interest/Bank Charges category), and `delete_credit_card_emi`.
- **SMS Webhook Guard (`supabase/functions/iphone-sms-webhook/index.ts`, deployed live):** Added rule to ignore Credit Card EMI conversion notice SMSs (`{"is_transaction":false}`) so they are not misclassified as duplicate income/expense.
- **Option 1 Card-Integrated EMI UI (`lib/features/credit_cards/`):** Added `credit_card_emi_models.dart`, `credit_card_emi_repository.dart`, `credit_card_emi_sheets.dart` (`showAddCreditCardEmiSheet` with 2-mode toggle + searchable category picker + bill-reversal switch, and `showPostEmiInstallmentSheet` with editable principal & EMI interest), and upgraded `CreditCardsScreen` with 3-box summary (`Current owed`, `Blocked EMI`, `Bank limit left`), inline active EMI cards with progress bars, `+ EMI`, and 1-tap `Post Installment`.
- **Release (`1.3.7+38`):** Bumped version to `1.3.7+38`, built Web PWA & `family-finance-1.3.7.apk`, published GitHub Release `v1.3.7`, synced live `app_remote_config` (`1.3.7`, build 38), and pushed to `origin/main`.
**Verification / notes:** `flutter analyze` clean (0 issues); `flutter test` 246/246 passing (including 2 new unit + 360px widget tests in `test/credit_card_emi_test.dart` matching real UCB statement math); Web & Android APK builds both exited 0.


### 2026-12-22 — Credit Card EMI Liability Double-Count Fix & Edit EMI Support + Release v1.3.8
**Prompt (summary):** Owner reported two critical issues after adding their 3 UCB EMIs: (1) no way to edit an EMI after creating it, and (2) EMI was being added on top of the card's liability (double-counting debt and distorting Available Limit), whereas EMI principal is already part of the card's total liability (`Total Owed = Regular Spend + In EMI`, `Available Limit = Limit - Total Owed`).
**What was done:**
- **Supabase Migration (`202612030038_credit_card_emi_liability_fix_and_edit.sql`, appended to `setup_all_in_one.sql`, applied live):** Added `public.update_credit_card_emi` RPC; updated `create_credit_card_emi` so it never reverses principal out of total card liability; updated `post_credit_card_emi_installment` so marking an installment billed shifts principal from `In EMI` into `Regular Spend` without double-counting liability, and posts a ledger entry only when `p_interest_paisa > 0`.
- **Flutter UI & Repository (`credit_card_emi_repository.dart`, `credit_card_emi_sheets.dart`, `credit_cards_screen.dart`):** Added `updateEmi`, added Edit mode (`existingEmi`) to `showAddCreditCardEmiSheet`, added inline Edit (`Icons.edit_outlined`) button on every EMI card, and fixed `CreditCardsScreen` math to display `Total Owed` / `In EMI` / `Bank Limit Left` (`Limit - Total Owed`) with a `Regular spend + EMI` breakdown below the bar.
- **Release (`1.3.8+39`):** Bumped version to `1.3.8+39`, built Web PWA & `family-finance-1.3.8.apk`, published GitHub Release `v1.3.8`, synced live `app_remote_config` (`1.3.8`, build 39), and pushed to `origin/main`.
**Verification / notes:** `flutter analyze` clean (0 issues); `flutter test` 246/246 passing; Web & Android APK builds both exited 0.


### 2026-12-22 — Direct "Convert to EMI" Inside Transaction Detail Sheet (Option 1: Purple Quick-Tenure Card) + Release v1.3.9
**Prompt (summary):** Owner requested a direct "Convert to EMI" action inside `TransactionDetailSheet` for Credit Card purchases so any card expense can be converted into EMI in 1 tap without re-typing or creating duplicate expenses, selecting **Option 1 — Purple Quick-Tenure Card (`3M · 6M · 12M · 24M`)**.
**What was done:**
- **Pre-filled EMI Conversion Sheet (`credit_card_emi_sheets.dart`):** Added `initialTitle`, `initialPrincipalPaisa`, `initialTotalInstallments`, `initialExpenseAccountId`, and `sourceEntryId` to `showAddCreditCardEmiSheet`, auto-computing the monthly installment on open.
- **Option 1 Purple Quick-Tenure Card (`transaction_detail_sheet.dart`):** Automatically detects posted Credit Card expenses (`AccountSubtype.creditCard`) and displays `_ConvertToEmiBannerCard` with 4 quick tenure chips (`৩ মাস` · `৬ মাস` · `১২ মাস` · `২৪ মাস`) that open the pre-filled EMI sheet linked via `source_entry_id`. Once converted, replaces the CTA with a clickable `EMI-তে রূপান্তরিত (billed/total)` status badge that opens Edit EMI.
- **Release (`1.3.9+40`):** Bumped version to `1.3.9+40`, built Web PWA & `family-finance-1.3.9.apk`, published GitHub Release `v1.3.9`, synced live `app_remote_config` (`1.3.9`, build 40), and pushed to `origin/main`.
**Verification / notes:** `flutter analyze` clean (0 issues); `flutter test` 247/247 passing (including new 360px `TransactionDetailSheet` Convert-to-EMI test in `test/credit_card_emi_test.dart`); Web & Android APK builds both exited 0.


### 2026-12-22 — Credit Card EMI Model A (Deferred EMI Accounting + 4 Safeguards) + Release v1.4.0
**Prompt (summary):** Owner approved **Model A (Deferred EMI)** with all 4 safeguards so converted Credit Card purchases are immediately excluded from the purchase month's Expense/Category totals while keeping Credit Card Liability & Bank Available Limit 100% accurate, releasing exact monthly installments into Expense each month without double-counting.
**What was done:**
- **Supabase Migration (`202612030039_credit_card_emi_deferred_model_a.sql`, appended to `setup_all_in_one.sql`, applied live):**
  - Added `is_deferred_expense boolean NOT NULL DEFAULT false` on `public.credit_card_emis` (Safeguard 1: cleanly separates newly converted deferred EMIs from pre-existing opening-balance EMIs).
  - Auto-creates system-hidden `EQUITY(SYSTEM_EQUITY)` account `'Deferred EMI'` per family (Safeguard 4: hidden from Accounts/Quick Entry, excluded from Net Worth, keeps `Assets = Liabilities + Equity` balanced to the paisa).
  - `create_credit_card_emi` reclassifies converted `EXPENSE` entries into `TRANSFER(Debit: Deferred EMI, Credit: Credit Card)` automatically and backfilled existing `সুমি ওভেন` live.
  - `post_credit_card_emi_installment` releases monthly installment expense (`Debit: Expense Category, Credit: Deferred EMI`, final installment settles exact remainder) without touching Credit Card liability, plus separate EMI Interest Charge if `> 0`.
  - Added `public.settle_credit_card_emi_early` RPC (Safeguard 2: 1-tap Early Settlement releasing remaining deferred principal + optional early closure fee).
- **Flutter UI Safeguards:** Added `Early Settle` button (`early_settle_emi_<id>`) & `showEarlySettleEmiSheet` (`credit_cards_screen.dart`, `credit_card_emi_sheets.dart`, `credit_card_emi_repository.dart`, `credit_card_emi_models.dart`), enabled EMI status badge on reclassified `TRANSFER` entries in `TransactionDetailSheet`, and added statement-date EMI billing reminder in `HomeTodoCard` (`home_sections.dart`, Safeguard 3).
- **Release (`1.4.0+41`):** Bumped version to `1.4.0+41`, built Web PWA & `family-finance-1.4.0.apk`, published GitHub Release `v1.4.0`, synced live `app_remote_config` (`1.4.0`, build 41), and pushed to `origin/main`.
**Verification / notes:** `flutter analyze` clean (0 issues); `flutter test` 247/247 passing; live UCB Card reconciliation verified (`৳70,900.80` total liability, `৳1,29,099.20` available limit, `সুমি ওভেন` deferred out of December expenses); Web & Android APK builds both exited 0.


### 2026-12-22 — Credit Card Upcoming Statement Bill Forecast & Non-EMI Spending Breakdown (Option 1) + Release v1.4.1
**Prompt (summary):** Owner requested a complete upcoming monthly credit card bill forecast right inside `CreditCardsScreen` showing Non-EMI regular spending alongside monthly EMI installments and estimated EMI interest, selecting **Option 1 — Premium Bill Forecast Receipt Card**.
**What was done:**
- **Cycle Non-EMI Purchases (`credit_card_models.dart`, `credit_card_repository.dart`):** Extended `CardLine` with `entryId`, `description`, and `txKind` from `journal_entries` so each card automatically knows every posted non-EMI purchase in the current statement cycle (excluding EMI-converted `source_entry_id` entries) with zero new database migrations.
- **Option 1 Upcoming Bill Forecast Card (`credit_cards_screen.dart`):** Added `_UpcomingBillForecastCard` above `Active EMIs` showing the next statement date, bold estimated total (`Regular Non-EMI Spend + Monthly EMI Installments + Estimated EMI Interest`), a 1-tap expandable Non-EMI purchase list (including any carried/prior balance so rows add up 100%), monthly EMI installments total, and estimated EMI interest.
- **Release (`1.4.1+42`):** Bumped version to `1.4.1+42`, built Web PWA & `family-finance-1.4.1.apk`, published GitHub Release `v1.4.1`, synced live `app_remote_config` (`1.4.1`, build 42), and pushed to `origin/main`.
**Verification / notes:** `flutter analyze` clean (0 issues); `flutter test` 247/247 passing (updated `test/credit_card_emi_test.dart` verifies forecast card & 1-tap expand at 360px); Web & Android APK builds both exited 0.


### 2026-12-22 — Credit Card Bill Payment Smart Round-10 Suggestions & Overpayment Credit Carry-Forward (Option 1) + Release v1.4.2
**Prompt (summary):** Owner noted `PayCardBillSheet` prefilled the entire card liability (including unbilled EMIs) instead of the monthly bill rounded up to the next multiple of ৳10 (e.g. `৳29,303.82 → ৳29,310`), and requested automatic excess-credit carry-forward into next month's bill, selecting **Option 1 — Round-10 Auto-Prefill + Quick Chips**.
**What was done:**
- **Round-Up-to-10 Helper (`credit_card_models.dart`):** Added `ceilToNextTenTakaPaisa(int paisa)` (`29,303.82 → 29,310.00`, exact multiples unchanged).
- **Option 1 PayCardBillSheet (`credit_card_sheets.dart`):** Auto-prefills the monthly statement/estimated bill rounded up to the next multiple of 10, displays 1-tap quick chips (`✓ Round ৳29,310`, `Exact ৳29,303.82`, `Full ৳70,900.80`), and shows a live green overpayment carry-forward note (`✓ Extra ৳6.18 will auto-credit against next month's bill`).
- **Overpayment Credit Carry-Forward (`credit_cards_screen.dart`):** Preserved signed `signedNonEmiPaisa = totalLiabilityPaisa - blockedEmiPaisa` inside `_UpcomingBillForecastCard` so any overpayment excess automatically appears as `Excess payment credit (carried): -৳…` and reduces next month's estimated bill to the paisa.
- **Release (`1.4.2+43`):** Bumped version to `1.4.2+43`, built Web PWA & `family-finance-1.4.2.apk`, published GitHub Release `v1.4.2`, synced live `app_remote_config` (`1.4.2`, build 43), and pushed to `origin/main`.
**Verification / notes:** `flutter analyze` clean (0 issues); `flutter test` 247/247 passing (including `ceilToNextTenTakaPaisa` unit tests in `test/credit_card_emi_test.dart`); Web & Android APK builds both exited 0.


### 2026-12-22 — Web PWA Hotfix: Estimated Next Statement Bill `~৳0` (`1 << 60` JS Bitshift) + Release v1.4.3
**Prompt (summary):** Owner reported `Estimated Next Statement Bill` showing `~৳0` on iPhone Web PWA despite non-EMI spend, EMI installments, and interest being non-zero.
**What was done:**
- **Root Cause & Fix (`credit_cards_screen.dart`):** Replaced `.clamp(0, 1 << 60)` (which overflows 32-bit bitwise shift to `0` on Dart2JS Web) with `raw > 0 ? raw : 0` in both `_CardTile` and `_UpcomingBillForecastCard`.
- **Release (`1.4.3+44`):** Bumped version to `1.4.3+44`, verified `flutter analyze` (0 issues) and `flutter test` (247/247 passing), built Web PWA & `family-finance-1.4.3.apk`, published GitHub Release `v1.4.3`, synced live `app_remote_config` (`1.4.3`, build 44), and pushed to `origin/main`.

### 2026-12-22 — Status check after the Antigravity changes (1.0.9 → 1.4.3)
**Prompt (summary):** Much of the code was updated with Antigravity; check the app's current state.
**What was done:** Review only, no code change. 47 new commits (v1.1.0 … v1.4.3+44: recurring bills, voice/SMS/notification auto-entry with Gemini, AI assistant, receipts & warranty vault, zakat, gold/land vault, dream goals, credit-card EMI and bill forecast, account statements, card colours, etc.). Results: `flutter analyze` clean; **247/247 tests pass**; local `main` = GitHub; live web serves `4a66418-92` (latest); live `app_remote_config` = 1.4.3 / build 44 / min 9, update link (GitHub release APK, 89 MB) downloads; all 27 tables/functions from migrations 022–039 exist on the live DB; every posted entry and the family ledger balance; every public table has RLS; 4 Edge Functions active. Problems found → PLAN #6 (security: `revalue_precious_metal` without auth check, `_get_or_create_deferred_emi_account` callable by anyone, 21 SECURITY DEFINER functions executable by `anon`, stale EMI overload) and PLAN #7 (housekeeping: `*.apk` not ignored, duplicate migration numbers, untracked migration history, leaked-password protection off).
**Verification / notes:** checks run with analyze/test, SQL against the live DB, Supabase security advisor, and HTTP checks of the live site and APK link. Not checked on a phone.

### 2026-12-22 — Security hardening and housekeeping (PLAN #6, #7)
**Prompt (summary):** "শুরু করো" — fix the problems found in the 1.4.3 review.
**What was done:**
- **Security (migration `202612030043_security_hardening.sql`, applied live):** `revalue_precious_metal` now requires sign-in and the active family head (it had no check at all); `_get_or_create_deferred_emi_account` closed to API callers (internal helper, service_role only); the stale 037 overload `post_credit_card_emi_installment(uuid, uuid, …)` dropped (it sat next to the 039 `text` version with the same argument names, which can make PostgREST's call ambiguous); EXECUTE revoked from PUBLIC/anon on every SECURITY DEFINER function except `get_app_control_state`, `is_app_admin`, `current_active_member` and the platform event trigger `rls_auto_enable` (21 → 4 signed-out-callable); `increment_ai_key_usage`, `record_ai_key_error`, `record_ai_key_usage` are service_role only (only Edge Functions call them); the trigger function `verify_journal_entry_balanced` is no longer API-callable.
- **Housekeeping:** `.gitignore` now ignores `*.apk` and `supabase/.temp/`. Duplicate migration numbers removed by renumbering in the same order: 022 transfer_fees→023, 023 account_statement→024, 023 personal_dues→025, 024 account_card_colors→026, 024 edit_personal_due→027, 025…040 → 028…043 (older guide entries keep the old numbers).
- **Not changed:** Supabase's migration history (only 14 rows, timestamp versions) does not match the repo's numbered files, so **do not run `supabase db push`** (it would try to re-apply everything); keep applying new migrations through the Supabase MCP `apply_migration`. Leaked-password protection must be switched on by the owner in the Supabase dashboard (Authentication → Providers/Policies → "Prevent use of leaked passwords"; may need the Pro plan). No app code changed, so no new APK; 1.4.3 stays current.
**Verification / notes:** advisor now lists only the 4 intended signed-out functions; rolled-back test: the head can still record a ধার-দেনা entry under the `authenticated` role; one EMI overload remains; `revalue_precious_metal` contains the head check; Edge Functions use the service role for the AI-key RPCs; analyze clean, 247/247 tests pass.

### 2026-12-22 — APK 1.4.4 anyway
**Prompt (summary):** "Build a new APK anyway and give the link."
**What was done:** Bumped to **1.4.4+45** (`pubspec.yaml`, `kAppVersionName`/`kAppBuildNumber`, doc comment), built the release APK (84.9 MB; same features as 1.4.3, server-side security fixes need no app change) and uploaded it to Gofile: https://gofile.io/d/7Y1froeK. Live `app_remote_config` set to latest 1.4.4 / build 45 / min 9 / this link.
**Verification / notes:** analyze clean, 247 tests pass on this code. Not published as a GitHub release (no `gh`/token here), so the GitHub-based in-app auto-updater still reports 1.4.3 as latest; the remote-config banner offers 1.4.4 via the Gofile page (opens in the browser, not the in-app downloader). Not installed on a phone.

### 2026-12-22 — Publish 1.4.4 as a GitHub release
**Prompt (summary):** "Upload it to GitHub as a release."
**What was done:** `gh` (installed and signed in on this PC) → `gh release create v1.4.4` on commit `4ffaf26` with `family-finance-1.4.4.apk` (89,059,543 bytes): https://github.com/rabbiwish/family-finance/releases/tag/v1.4.4. GitHub now reports v1.4.4 as the latest release, so the in-app auto-updater offers it and downloads in the app. Live `app_remote_config.update_url` switched to the direct GitHub APK link (latest 1.4.4 / build 45 / min 9).
**Verification / notes:** `gh api …/releases/latest` → v1.4.4; the direct APK URL returns HTTP 200. Release process for the future: build → `gh release create vX.Y.Z <apk> --target <full sha>` (a short SHA is rejected) → set `app_remote_config`.

### 2026-12-22 — What else can be built? (suggestions only)
**Prompt (summary):** "What other features can we work on?"
**What was done:** Checked the code for what does not exist yet (no app lock/biometrics, no CSV/Excel export or backup, no Android home-screen widget, no offline write queue, no budget-limit alerts, no income-tax helper) and replied with a short list of suggestions; nothing added to `PLAN.md` until the owner picks. Noted that PLAN #1 (faster deploy workflow) is now doable: the `gh` login on this PC has the `workflow` scope.
**Verification / notes:** —

### 2026-12-22 — Add suggestions 1, 2 and 10 to the plan
**Prompt (summary):** "Put 1, 2 and 10 in the plan."
**What was done:** `PLAN.md`: new #8 app lock (fingerprint/PIN), new #9 budget alerts at 80 %/100 %, and #1 (faster web deploy) marked unblocked. Plan only; waiting for "কোড করো".
**Verification / notes:** —

### 2026-12-22 — Faster deploy, budget alerts, app lock (PLAN #1, #9, #8) + 1.4.5
**Prompt (summary):** "কোড শুরু করো" for plan items 1, 9 and 8.
**What was done:**
- **#1 Deploy:** `.github/workflows/deploy-web.yml` now runs analyze+test (`checks`) in parallel with the web build/publish (`deploy`), then explicitly requests a GitHub Pages build and waits until `build.json` shows the new build. Pushed with the `gh` credential (`git -c credential.helper= -c "credential.helper=!gh auth git-credential" push`), which has the `workflow` scope. First run: both jobs ~140 s, site live with `f707201-99`.
- **#9 Budget alerts (server):** migration `202612030044_budget_alerts.sql` (applied live): `pg_net` enabled; `families.budget_alerts_enabled` (default on); `budget_alert_log` (one row per family/month/category/threshold, RLS read for members); trigger `trg_budget_alert_after_line` on `journal_lines` → `_budget_alert_after_line()`: for a posted expense in the running month (Asia/Dhaka) whose category has a budget, at ≥80 % or ≥100 % it inserts a FAMILY `ALERT` notification (once per threshold; jumping past 100 % also marks 80 %) and calls the new Edge Function `budget-alert-push` via `net.http_post`; any error only logs a warning (the ledger write never fails). RPCs `get_budget_alerts_enabled` / `set_budget_alerts_enabled` (head). Edge Function `budget-alert-push` (verify_jwt off): pushes only a fresh (≤10 min), unpushed FAMILY `ALERT` notification to the family's FCM tokens, claiming it first so repeats/forged calls send nothing.
- **#9 App:** Home to-do card lists categories at ≥80 % ("বাজেটের N% খরচ") or used up ("বাজেট শেষ"), tap → budgets; Settings → `BudgetAlertsSwitchTile` (everyone sees, head changes).
- **#8 App lock:** `lib/features/app_lock/` — `AppLockConfig` (device-only, PIN as salted SHA-256 via `crypto`), `AppLockGate` around the app in `app.dart` (locks at start and after ≥1 min in the background; app stays mounted underneath), `AppLockScreen` (PIN pad 4–6 digits, fingerprint/face via `local_auth` on Android, 5 wrong tries → 30 s wait, "PIN ভুলে গেছেন?" signs out and clears the lock), Settings `AppLockSettingsTile` (on/off with PIN set twice, fingerprint switch, change PIN). Both new Settings rows sit outside the Android-only block so the iPhone web app gets the PIN lock. Android: `MainActivity` now extends `FlutterFragmentActivity`, `LaunchTheme` parents are `Theme.AppCompat.(Light.)NoActionBar`, `USE_BIOMETRIC` permission.
- Version **1.4.5+46**; APK (85.5 MB) published as GitHub release v1.4.5; live `app_remote_config` → 1.4.5 / build 46 / min 9 / release APK link.
**Verification / notes:** rolled-back live test: budget = spent + ৳1,000 → expense ৳850 created the "বাজেটের 85% খরচ" alert, ৳200 more created "বাজেট শেষ", a further ৳10 created nothing; 2 push requests were queued (discarded by the rollback). `budget-alert-push` answers `{"skipped":true}` for an unknown id and 400 for a bad one. analyze clean, 250 tests pass (new `test/features/app_lock/app_lock_test.dart`); demo web at 375 px: app lock switch → PIN dialog → reload shows the lock screen → PIN unlocks. Fingerprint and real phone notifications not yet tried on a device.

### 2026-12-22 — More feature ideas (suggestions only)
**Prompt (summary):** "What other features can be added?"
**What was done:** Re-checked the code (still none of: CSV/Excel export or backup, offline write queue, Android home widget, monthly summary push, income-tax helper, kids' allowance, calendar view) and replied with the remaining and new suggestions. Nothing added to `PLAN.md` until the owner picks.
**Verification / notes:** —

### 2026-12-22 — Add ideas 1, 4 and 5 to the plan
**Prompt (summary):** "Put 1, 4 and 5 in the plan."
**What was done:** `PLAN.md`: #10 Excel/CSV export + JSON backup, #11 calendar view of daily spend, #12 monthly summary push on the 1st. Plan only; waiting for "কোড করো".
**Verification / notes:** —

### 2026-12-22 — Monthly summary, CSV export + backup, calendar view (PLAN #12, #10, #11) + 1.4.6
**Prompt (summary):** "কোড শুরু করো" for plan items 10, 11 and 12.
**What was done:**
- **#12 Monthly summary (server):** migration `202612030045_monthly_summary.sql` (applied live): `pg_cron` enabled, job `family-finance-monthly-summary` at `0 3 1 * *` (09:00 Dhaka on the 1st) runs `_send_monthly_summaries()`: for each family with entries last month (and `families.monthly_summary_enabled`) it adds a FAMILY `REMINDER` notification "<মাস> মাসের হিসাব — আয় …, খরচ …, সঞ্চয়/ঘাটতি …, change vs the month before, top 3 categories" with Bengali digits (`_bn_taka`), logs it in `monthly_summary_log` (once per family/month) and pushes via `budget-alert-push` (v2 now also accepts `REMINDER`). RPCs `get_family_notification_settings`, `set_monthly_summary_enabled` (head).
- **#12 App:** Settings row now has two switches (budget alerts, monthly summary; head changes). `/reports?month=YYYY-MM` opens that month (`ReportsPage.initialYearMonth`); tapping a push opens its `action_route` (`PushNotificationService.listenForOpenedNotifications`).
- **#10 Export/backup:** `lib/features/export/` — `buildTransactionsCsv` (UTF-8 BOM, Bengali/English header, date/type/category/account/amount (expense negative)/member/description, voided excluded, CSV escaping), `buildBackupJson` (family, members, accounts with balances, every entry with lines; head only; reads `journal_entries` in pages of 500), `ExportSheet` (this/last month, this/last year → share sheet or browser download). Entry points: Reports "এক্সেল / CSV এক্সপোর্ট ও ব্যাকআপ" button and the Transactions header table icon.
- **#11 Calendar:** `TransactionsCalendarScreen` (Transactions header calendar icon): Saturday-first month grid, each day's posted expense total (compact 950 / 1.2k / 1.3L), red shade by amount, today outlined, month total and active days, tap a day → its entries → detail sheet; follows the Transactions month and member filter.
- Version **1.4.6+47**; APK (85.7 MB) published as GitHub release v1.4.6; live `app_remote_config` → 1.4.6 / build 47 / min 9 / release APK link.
**Verification / notes:** rolled-back live test: with a ৳1,234 expense dated last month the job produced "নভেম্বর মাসের হিসাব — আয় ৳০, খরচ ৳১,২৩৪, ঘাটতি ৳১,২৩৪। বেশি খরচ: …" and a second run produced nothing; cron job present with schedule `0 3 1 * *`. analyze clean, 254 tests pass (new `test/features/export/export_and_calendar_test.dart`); demo web at 360 px: calendar grid, day sheet, export sheet → CSV download with "১০টি লেনদেন · আয় … · খরচ …". The first real summary goes out on 1 January.

### 2026-12-22 — Feature ideas, round 3 (suggestions only)
**Prompt (summary):** "What other features can be added?"
**What was done:** Replied with the remaining ideas (offline entry, home widget, kids' allowance, approval for large expenses, income-tax helper, Play Store readiness) plus new ones (12-month category trends, emergency-fund tracker, loan payoff planner, family members' own spending limits). Nothing added to `PLAN.md` until the owner picks.
**Verification / notes:** —

### 2026-12-22 — Add ideas 1, 2, 3 and 7 to the plan
**Prompt (summary):** "1, 2, 3, 7" (from round-3 suggestions).
**What was done:** `PLAN.md`: #13 offline entry queue, #14 Android home-screen widget, #15 12-month category trend, #16 loan payoff planner. Plan only; waiting for "কোড করো".
**Verification / notes:** —

### 2026-12-22 — Category trend, payoff planner, offline entry, home widget (PLAN #15, #16, #13, #14) + 1.4.7
**Prompt (summary):** "কোড শুরু করো" for plan items 13–16. (The app was closed midway; work resumed from the uncommitted files.)
**What was done:**
- **#15 Category trend:** migration `202612030046_category_trend.sql` (applied live) adds `get_category_trend(family, account, end_month, months=12)` → spent and budget per month. `CategoryTrendCard` (fl_chart bars, current month highlighted, dashed budget line, this month vs earlier average, highest month) on the category detail screen.
- **#16 Payoff planner:** `lib/features/loans/payoff_planner.dart` (`simulatePayoff`: monthly interest, minimums, freed payments roll over, avalanche vs snowball, 600-month cap) and `PayoffPlannerScreen` (Loans → "শোধের পরিকল্পনা"): debts from loan accounts (rate + installment from loan settings, else 2 %/৳500 minimum) and credit cards (25 % default rate, 5 %/৳500 minimum), tap a debt to edit rate/minimum, extra-per-month slider, two result cards, months saved and interest saved. Planning only.
- **#13 Offline entry:** `lib/core/network/offline_error.dart` (`isOfflineError`), `lib/features/offline/offline_queue.dart` (queued `PostTransactionRequest`s in local storage, posted in order with the same client_tx_id — `post_transaction` is idempotent — stops on a connection error, keeps server refusals with the reason), `offline_sync.dart` (`OfflineSyncGate` in `app.dart`: sync on start, resume and every 30 s; `OfflineQueueBanner` "সিঙ্ক বাকি" on Home and Transactions with "এখনই সিঙ্ক" and a list to delete refused items). Quick entry queues a new entry instead of failing when offline. `currentMembershipProvider` and `familyLedgerMetadataProvider` now cache their last result and use it when offline, so the app and entry form open without internet.
- **#14 Home widget (Android):** `home_widget` package; `FamilyFinanceWidgetProvider.kt`, `res/layout/family_widget.xml`, `res/xml/family_widget_info.xml`, drawables, manifest receiver; `lib/features/home_widget/home_widget_sync.dart` pushes "আজকের খরচ" (today's posted expenses) and "হাতের টাকা" (CASH accounts) whenever accounts refresh, the language changes or the privacy switch flips (amounts hidden when on); "+ খরচ" opens quick entry via `familyfinance://quick-entry`.
- Version **1.4.7+48**; APK (87.5 MB) published as GitHub release v1.4.7; live `app_remote_config` → 1.4.7 / build 48 / min 9 / release APK link.
**Verification / notes:** live RPC check returned 12 months with spend for the most used category; analyze clean, 261 tests pass (new `test/features/loans/payoff_offline_widget_test.dart`: strategies, extra payment, never-finishing minimum, request JSON round trip, offline vs server errors, queue order/stop/refusal/restart, widget figures); demo web 360 px: Loans → payoff plan. Not tried on a phone: the widget itself, real offline entry and syncing.

### 2026-12-22 — Feature ideas, round 4 (suggestions only)
**Prompt (summary):** "What other features can be added?"
**What was done:** Replied with remaining ideas (member spending limits, approval for large expenses, kids' allowance, income-tax helper, Play Store readiness) and new ones (year-in-review, comments on transactions, round-up savings, bazar price history). Nothing added to `PLAN.md` until the owner picks.
**Verification / notes:** checked the code for existing year-in-review / round-up / transaction comments (none).

### 2026-12-22 — Add ideas 1, 6 and 9 to the plan
**Prompt (summary):** "Put 1, 6 and 9 in the plan."
**What was done:** `PLAN.md`: #17 member spending limits, #18 year in review, #19 Play Store readiness (old #3 signing keystore folded into #19). Plan only; waiting for "কোড করো".
**Verification / notes:** —

### 2026-12-22 — Member spending limits, year in review, Play Store readiness (PLAN #17, #18, #19) + 1.4.8
**Prompt (summary):** "কোড শুরু করো" for plan items 17–19.
**What was done:**
- **#17 Member spending limits:** migration `202612030047_member_spending_limits.sql` (live): `family_members.monthly_limit_paisa`, `member_limit_alert_log`, trigger `trg_member_limit_after_line` (posted EXPENSE lines attributed to a member with a limit, current month, 80 % / 100 % once each per month → USER 'ALERT' notifications to the member and the head, route `/member-limits`), RPCs `set_member_monthly_limit` (head only) and `get_member_spending` (head sees all, member sees self). `budget-alert-push` Edge Function v3 now also pushes USER-targeted alerts (tokens by `user_id`). App: `lib/features/settings/member_limits_screen.dart` — screen `/member-limits` (bars, head taps to set/clear a limit), Settings row, Home card with the member's own bar when a limit is set.
- **Incident fixed:** adding the column broke `current_active_member` (an SQL function that listed the 7 original columns → "too few columns"), which almost every RPC uses. Fixed within minutes by returning `fm.*` (same migration file). Lesson: any new `family_members` column needs this function checked.
- **#18 Year in review:** migration `202612030048_year_review.sql` (live) `get_year_review(family, year)` → totals, previous year, 12 months, top 5 categories, biggest expense, busiest member. `lib/features/reports/year_review_screen.dart`: `/year-review` screen (year arrows, totals + savings rate + change vs last year, month bars, top categories, highlights), share as PNG image; Reports → "বছরের সারাংশ" button; Home card 25 Dec – 31 Jan.
- **#19 Play Store readiness:** upload keystore at `C:\Users\rokib\.family-finance-keys\` (+ `android/key.properties`, both off GitHub); Gradle uses it only with `-PplayStore=true` (APK keeps the old key so in-app updates still install). `web/privacy.html`, `web/delete-account.html`. In-app "অ্যাকাউন্ট মুছে ফেলুন" (`delete_account_tile.dart`) → migration `202612030049_account_deletion_requests.sql` (`request_account_deletion` records a request, stops pushes, app signs out; owner completes deletion by hand — automatic hard delete was not built). `docs/PLAY_STORE_CHECKLIST.md`: AAB build command, owner steps, deletion handling, Data safety answers, store texts (bn/en).
- Version **1.4.8+49**; APK (87.6 MB, same signature as 1.4.7) published as GitHub release v1.4.8; test AAB (79.2 MB, upload key) built; live `app_remote_config` → 1.4.8 / build 49 / min 9 / release APK link.
**Verification / notes:** live rollback test: limit alert at 99 % then none at 95 %, "limit over" at 105 %, head sees 2 members; year review returned 12 months / 5 categories / highlights on live data. Analyze clean, 269 tests pass (new `test/features/reports/year_review_member_limits_test.dart`, including a 360 px widget test). Demo web: Settings shows the limits row and the delete dialog (button stays off until the confirm word). Not tried on a phone: real limit pushes, image share, AAB upload.

### 2026-12-22 — "Where is my data? It asks me to set up a family again" (outage fixed)
**Prompt (summary):** After 1.4.8 the app showed "আপনার পরিবার সেটআপ করুন" instead of the family.
**Cause:** migration 047 added a nullable column `family_members.monthly_limit_paisa`. All 32 RLS policies check `current_active_member(x) IS NOT NULL`, and a composite row is only "NOT NULL" when every field is non-null — so with the new NULL column nobody could see any row, and the app concluded the user had no family. No data was lost (family, 161 accounts, 148 entries intact; no new family was created meanwhile).
**What was done:** migration `202612030050_member_limit_own_table.sql` (live): limits moved to `member_monthly_limits`, column dropped, trigger / `set_member_monthly_limit` / `get_member_spending` read the new table. 047 file annotated.
**Rule from now on:** never add a nullable column to `family_members` (or change what `current_active_member` returns) — put extra member data in a separate table.
**Verification:** as the owner's user under RLS: membership 1 row, accounts 161, entries 148 visible; rollback test: member limit alert still created, `current_active_member(..) IS NOT NULL` true. Server-only fix; no new APK needed (1.4.8 works as soon as the app is reopened).

### 2026-12-22 — How to make the AI assistant better (review and plan)
**Prompt (summary):** What is needed to make the AI assistant more effective, faster, more user friendly and more powerful, and can it be done here?
**What was done:** Reviewed `ai-assistant` (Edge Function), the app screen and 24 h of function logs. Added `PLAN.md` #20 (reliability and speed), #21 (ledger tools and more commands), #22 (ease of use). No code changed.
**Verification / notes:** 13 requests in 24 h: 7 succeeded (3.2-9.2 s, average 5.3 s), 6 failed with 502 (five of them after 21-26 s). The reason for each failure is not logged. Only one Gemini key is configured, so there is no backup key.

### 2026-12-22 — AI assistant v2: reliable, faster, ledger search, new commands (PLAN #20, #21, #22) + 1.4.9
**Prompt (summary):** "Code all three: 20, 21, 22."
**What was done:**
- **Server:** new Edge Function `ai-assistant-v2` (`index.ts`, `gemini.ts`, `ledger.ts`); the old `ai-assistant` stays for app versions up to 1.4.8 and as fallback. It is deployed as a one-line import pinned to a GitHub commit, so to change it: push, then redeploy with the new commit id. Streams server-sent events (`delta`, `reset`, `tools`, `done`, `error`).
- **#20 Reliability:** a backup model starts beside a silent one after 3.5 s (7 s for voice/photo) or at once after an error; first to speak wins. Failed models are avoided for a while; a 429 on one model no longer drops the whole key; an answer cut midway starts again; a missing DATA block is repaired. `ai_assistant_events` logs timings, attempts and error reasons for 90 days (never questions or answers). The app no longer repeats a failed request three times.
- **#21 Power:** migration `202612030051_assistant_tools.sql`: `assistant_search_entries`, `assistant_totals`, `rate_ai_answer`. The model can search any period and get exact totals, loans, limits, bills, shopping lists, projects and budgets, always as the signed-in user. New cards: change / cancel an entry, tick shopping items, budget, member limit, recurring bill, save to a goal. The model uses short codes; the server turns them into real ids and drops anything it does not know. `assistant_action_runner.dart` saves only after the user confirms.
- **#22 Ease of use:** the answer appears while it is written, stop button, charts from real tool results, tappable entries, follow-up chips, starters from the family's top category, undo, "save all", copy / share / read aloud (`flutter_tts`), thumbs up / down, plain error texts.
- **Bugs found and fixed:** the old function called `get_monthly_budgets_overview`, which does not exist, so the assistant always believed no budget was set. A card saved again after a lost reply could record the entry twice (now one id per card). A missing category was silently replaced with the first one (now the user must pick).
- Not done as planned: the snapshot is not cached, because an answer right after a new entry would show old numbers. It is smaller instead.
- Version **1.4.9+50**; APK (87.9 MB, same signature) published as GitHub release v1.4.9; live `app_remote_config` → 1.4.9 / build 50 / min 9. `web/privacy.html` updated.
**Verification / notes:** as the owner's user under RLS (read only): new totals and search equal the dashboard's month expense, another family is refused, 161 accounts still visible, 34 ms for all calls. 17 Node tests (`node --test supabase/functions/tests/ai_assistant_v2.test.mjs`) and 281 Flutter tests pass. Demo web at 360 px checked. **Not yet tried with a real Gemini answer** (needs a signed-in user): check `ai_assistant_events` after first use.

### 2026-12-22 — Would other AI providers make the assistant faster? (analysis)
**Prompt (summary):** Would adding free / open-model APIs (DeepSeek, NVIDIA, Kimi, Groq, OpenRouter and others) give faster replies?
**What was done:** Compared the official limits, prices and data terms; added `PLAN.md` #23 (Groq as text backup, conditional). No code changed.
**Verification / notes:** `ai_assistant_events` is still empty, so there is no measured reason yet for Gemini's slowness. Official pages read for Groq, Cerebras, OpenRouter, DeepSeek, Gemini and Kimi. Provider limits change often: check again before coding.

### 2026-12-23 — Groq as second AI provider + speed test (PLAN #23) + 1.5.0
**Prompt (summary):** "Start" (code the backup provider from the analysis).
**What was done:**
- **Server:** `ai-assistant-v2/groq.ts` translates between Gemini's and Groq's (OpenAI) formats, streaming and tool calls included. Models `openai/gpt-oss-120b`, then `gpt-oss-20b`. Typed questions only; voice and photos stay with Gemini. Groq gets a shorter prompt: only categories used in the last six months or named in the question (about 3,200 tokens instead of 4,400, measured on a synthetic family of the same size).
- **Order:** "Gemini first" (default: Groq starts after 2.5 s of silence or an error) or "Groq first". A used-up Groq limit falls back to Gemini.
- **Database:** migration `202612030052_ai_backup_provider.sql`: `app_ai_backup_provider` plus `admin_get/save/delete_ai_backup`. Separate from `app_ai_api_keys` because the older functions send every key there to Google. The key can be written but never read back.
- **App:** Super Admin card "দ্বিতীয় AI: Groq" (`ai_backup_provider_card.dart`): key, on/off, order, 7-day averages, and a speed + Bengali test on five sample sentences (no family data).
- Version **1.5.0+51**; APK (88 MB, same signature) published as GitHub release v1.5.0; live `app_remote_config` → 1.5.0 / build 51 / min 9. `web/privacy.html` names Groq.
**Verification / notes:** live rollback test: non-admin refused, wrong key refused, key not readable, owner still sees 161 accounts. 22 Node and 284 Flutter tests pass. **No real Groq or Gemini v2 answer has been seen yet**: Groq is off until the owner adds a key, and `ai_assistant_events` is still empty.

### 2026-12-23 — Install the Apple design skill
**Prompt (summary):** "Install the Apple design skill in this folder."
**What was done:** Copied the `apple-design` skill (dickwu/apple-design-skill, MIT, commit `c17a42f`, its `plugin` edition: Markdown only, no scripts, without Apple's own guideline text) to `.claude/skills/apple-design/`. Chosen over `emilkowalski/skills` (web/CSS only) because it covers Flutter. Local to this PC: `.claude/` is not committed.
**Verification / notes:** all files read or scanned before installing; no app code changed, no new build.

### 2026-12-23 — Design review of Home, Transactions and Reports
**Prompt (summary):** "Yes, review and put the list in the plan."
**What was done:** Reviewed the three pages with the `apple-design` skill; findings are `PLAN.md` #24 (must fix), #25 (easier to use), #26 (polish). No code changed.
**Verification / notes:** demo web at 390 x 844 in Bengali; contrast computed from the hex values; tap sizes, labels and overflow measured with a throwaway widget test at text scale 1.0, 1.3 and 2.0 (deleted afterwards). Every tappable item has a screen-reader label. Not checked: a real phone, clipped text at large sizes, iPad. The skill edition has no Apple page text, so guideline points are paraphrased, not quoted.

### 2026-12-23 — Design fixes from the review (PLAN #24, #25) + 1.5.1
**Prompt (summary):** "Start coding 24 and 25."
**What was done:**
- **Home:** to-do card shows overdue / used-up items first with "আরও Nটা দেখুন"; seven shortcuts plus "সব" (sheet with every feature and "সাজান" drag-to-reorder, saved per phone in `home_shortcut_order`, `lib/features/dashboard/home_shortcuts.dart`); greeting drops the "(role)" part and may use two lines.
- **Transactions:** member and account filters moved into one filter button (sheet, count badge, removable chips when active); rows show the amount beside the title and the note on up to two full-width lines.
- **All three pages:** darker text colours (`AppColors.incomeGreen/expenseRed/transferBlue/textSecondary/warningText`; bright versions for charts and bars), text at least 11, touch areas at least 44 pt, Reports lock badge no longer overflows, chart axis in হাজার / লাখ / কোটি.
- Not as planned: shortcuts are not reordered automatically by usage, because buttons that move by themselves are harder to find; the user arranges them.
- New test `test/design_rules_test.dart`: 44-pt touch areas and no overflow at double text size on the three pages (real fonts), to-do order, shortcut order. Version **1.5.1+52**.
**Verification / notes:** analyze clean, 293 tests pass; demo web 390 px checked (Home, all-features sheet, Transactions, filter sheet, Reports chart). APK (88 MB, same signature) released as v1.5.1; live `app_remote_config` → 1.5.1 / build 52 / min 9. Not tried on a real phone.

### 2026-12-23 — Why was a grocery purchase under transport?
**Prompt (summary):** Screenshot of an expense with a grocery note but the transport category.
**What was done:** read-only check. `ai-parse-entry` ran, then the entry was saved from the app shortly after. Quick entry preselects the most-used expense category and keeps it when the AI returns none; that is the likely cause (the AI reply itself is not stored). Added PLAN #27; no app code changed. The owner can correct the entry with Edit.

### 2026-12-23 — No more guessed categories (1.5.2)
**Prompt (summary):** Start PLAN #27.
**What was done:** quick entry no longer preselects an expense/income category (most-used stay as the first tiles) and refuses to save without one; voice direct-save, shared payments and auto inbox no longer fall back to the first category (voice checks every entry before posting any); `ai-parse-entry` gets categories by group plus grocery/transport rules. Tests updated; flutter analyze clean, 293 tests pass. The new AI prompt has not been tried with a real reply yet.
- Released: https://github.com/rabbiwish/family-finance/releases/download/v1.5.2/family-finance-1.5.2.apk ; `ai-parse-entry` v10 pinned to b6d352a; remote config 1.5.2/53.

### 2026-12-23 — Install the Superpowers skills
**Prompt (summary):** "Install the superpower skill."
**What was done:** copied the 15 skills of obra/superpowers (commit 522986d, MIT) into `.claude/skills/` after reviewing them. The plugin's session-start hook was not installed. `.claude/` is local only (not in git). No app code changed.

### 2026-12-23 — Is Superpowers in this project folder?
**Prompt (summary):** "Has Superpowers been added to the current project folder?"
**Answer:** yes, its 15 skills are in this project's `.claude/skills/` (checked on disk). No changes.

### 2026-12-23 — Lending from a credit card (planned)
**Prompt (summary, with screenshot of the ধার-দেনা account list):** "Credit cards are missing when lending; money can be lent from a card too."
**What was done:** confirmed that both the app (`dues_sheets.dart`) and `record_personal_due` allow only cash, bank and mobile wallet. Added as `PLAN.md` #28. No code yet (waiting for the go-ahead).

### 2026-12-23 — Lend from a credit card (1.5.3)
**Prompt (summary):** "Start" (PLAN #28).
**What was done:** migration `202612030053_dues_from_credit_card.sql` lets `record_personal_due` use a credit card for LEND, REPAY and COLLECT (COLLECT cannot exceed what is owed on the card: `CARD_OVERPAY`). The ধার-দেনা form lists cards after cash/bank/wallet, labelled. Checked on the live database inside a rolled-back block; 294 tests pass. Version 1.5.3+54.

### 2026-12-23 — What else can we work on? (brainstorming)
**Prompt (summary):** "/brainstorming What else can be worked on?"
**What was done:** compared the open plan items (#2 web push key, #26 design polish) with how much each feature is really used, shared the findings and asked the owner what bothers them most in daily use. No code, nothing added to the plan yet.

### 2026-12-23 — Auto messages get deleted and re-typed (designing)
**Prompt (summary):** categories sometimes come out wrong, and a card purchase made for someone else on credit cannot be saved from the auto message, so messages are deleted and entered by hand.
**What was done:** studied the message approval flow and why messages were dismissed; added `PLAN.md` #29 with the causes found and offered the owner three approaches. No code yet.

### 2026-12-23 — Auto messages: both ways chosen (design written)
**Prompt (summary):** "গ" (both: a loan button on the message, and converting a saved expense).
**What was done:** wrote the #29 design in `PLAN.md`. No code yet (waiting for approval).

### 2026-12-24 — Approve auto messages instead of re-typing (1.5.4)
**Prompt (summary):** "Do it" (PLAN #29).
**What was done:** message cards (cloud SMS and phone inbox) got "ধারে দিয়েছি": pick the person, amount/account/date/note are filled in, the message closes only after saving. A saved plain expense has "এটা ধারে ছিল", using the new `convert_expense_to_due` (void + LEND in one step, receipt moved). Neither inbox fills in a first wallet or category any more; the webhook prompt leaves the category empty when unsure and reads the shop name (`pending_sms_entries.merchant`). `_merchant_category` reuses the category last chosen for a shop (derived from saved entries, follows edits); `_message_duplicate` drives the "একই কেনাকাটা হতে পারে" notice and stops auto-post. The app reads both through `review_messages`. Webhook dates are now Bangladesh dates. Migration `202612030054_auto_message_review.sql`. Checked on the live database in a rolled-back block; 300 tests pass. Version 1.5.4+55.

### 2026-12-24 — Five designs for liquid money by owner
**Prompt (summary):** separate the accounts by person, joint separately too; give five samples following the Apple design skill, one will be picked for implementation.
**What was done:** five phone-width mockups sent (not stored in the repo); PLAN #30 added. No app code changed.

### 2026-12-24 — Liquid money grouped by owner (1.5.5)
**Prompt (summary):** design 1.
**What was done:** `_LiquidMoneySection` in `assets_screen.dart` replaces the card grid for তরল অর্থ: signed-in member first, other members, then joint; each owner has a total (left out when there is one account) and a plain list with full account names. Tap opens the statement, ⋮ edits (head only). The share percentage and bar are gone here; savings and loans keep their cards. No server change. 300 tests pass; checked in the demo at 360px. Version 1.5.5+56.

### 2026-12-25 — Four PDF designs to choose from
**Prompt (summary):** improve PDF generation so every PDF is well designed and structured; send samples to choose from.
**What was done:** reviewed the three PDF builders; sent four two-page A4 samples (monthly report + account statement, made-up data, not stored in the repo); PLAN #31 added. No app code changed.

### 2026-12-25 — Formal design for every PDF (v1.5.6)
**Prompt (summary):** "4" — implement the formal statement design.
**What was done:**
- New shared `lib/core/pdf/formal_pdf_document.dart` (layout, tables, embedded fonts). The period report, account statement and zakat statement all use it; change the look there.
- Report: spending and budget are one table (spent always comes from the report); accounts are grouped with subtotals and debts shown as minus, adding up to net worth; gold, silver and land are now listed.
- Page numbers use CSS page margin boxes (`@bottom-right`), so an old browser engine simply leaves them out.
- The web preview scales to fit a phone. All report CSS is scoped to `.ff-doc` because the web overlay injects it into the app page.
- No server change apart from `app_remote_config`.

### 2026-12-25 — More feature ideas (question)
**Prompt (summary):** what other features can be added?
**What was done:** compared PLAN.md and the code with earlier suggestions and gave a short list to pick from. No code or plan change.

### 2026-12-25 — Dark mode (#26) and iPhone/web notifications (#2) picked
**Prompt (summary):** owner picked the two open plan items: dark mode with the last design polish, and notifications on iPhone and web.
**What was done:** checked both against the code and the live site, wrote both designs into `PLAN.md`, sent three dark mode samples to choose from. No app code changed.
- Found: the web app loads twice on every visit after the first and deletes its own notification registration each time (Flutter's cleanup worker against our Firebase worker). Fix is planned in #2.
- Found: sign-out does not remove the device's push token, on any platform. Fix is planned in #2.

### 2026-12-25 — Notifications on iPhone and web (#2), v1.5.7
**Prompt (summary):** owner sent the public Web Push key (stored in `app_remote_config.web_push_vapid_key`), and picked dark mode sample 1 (black) for #26.
**What was done:**
- `web/flutter_bootstrap.js` starts Flutter without service-worker settings. Do not add them back: Flutter's own worker replaces `firebase-messaging-sw.js`, deletes the push registration and loads the page twice.
- `web/firebase-messaging-sw.js` is our own worker without the Firebase scripts: one notification per push. A tap stores the route in the `ff-push` cache and `web_push_bridge_web.dart` opens it. Tests: `node --test test/push_worker.test.mjs`.
- `pushStateProvider` registers the device and holds the real state; `PushSettingsTile` (with a test button) and `PushHomeCard` (web only) show it.
- Sign-out removes the device from the server first (`beforeSignOut` in `auth_repository.dart`), on Android too.
- Server: migration 0055 (`direct_push_queue`, `send_test_push`, `_queue_web_date_reminders`, daily cron at 9:00 Dhaka) and Edge Function `direct-push` (no JWT, no input, only sends queued rows). Bill, dues and warranty dates go to web devices only; Android schedules its own.
- A real push was received in a test Chrome. Not tried on an iPhone.

### 2026-12-25 — Dark mode and design polish (#26), v1.5.8
**Prompt (summary):** owner picked dark mode sample 1 (black).
**What was done:** dark mode on every screen. It follows the phone; Settings > Theme can fix it to light or dark (saved on the device).
- `AppColors` names are getters that switch with `AppColors.dark`. Never keep one in a `const`, `final` or `static` field; `test/dark_mode_test.dart` checks this and the text contrast.
- `*Fill` colours go behind white text; the plain names (`incomeGreen`, `expenseRed`, ...) are for text and icons. For a user or category colour use `AppColors.readable(c)` as text and `AppColors.filled(c)` behind white text.
- Text sizes come from the seven `AppText` sizes, not numbers.
- `AppearanceScope` (`lib/core/theme/appearance.dart`) wraps the app and repaints everything when the theme changes.
- Home shortcut icons are all teal in light mode too.
- Checked with the demo build in Chrome at 360 px, both themes. Not seen: a real phone, the login screen, and screens that need the server (year review, member limits, iPhone shortcut).
- No server change apart from `app_remote_config`.

### 2026-12-25 — iPhone web app zooms by itself (question, #32)
**Prompt (summary):** the iPhone web app sometimes zooms in and hides buttons; test it and report whether zoom can be fully blocked.
**What was done:** found that Flutter replaces our no-zoom viewport tag with `maximum-scale=5.0` at startup, tested a fix on the live page in Chrome, wrote #32 in `PLAN.md`. No app code changed.

### 2026-12-25 — iPhone web app no longer zooms (#32)
**Prompt (summary):** go ahead with #32.
**What was done:** `web/index.html` only. A script keeps putting the no-zoom viewport rule back after Flutter replaces it, and blocks Safari's pinch events. Text fields are held at 16 px while they get focus (iOS zooms below that), then get their real size back after 0.6 s so the caret lines up. Test: `test/web_no_zoom_test.dart`.
- Web only: no APK, version or server change. Checked in Chrome set up as an iPhone; the zoom itself only happens on a real iPhone.

### 2026-12-26 — Income and transfers in the calendar (question, #33)
**Prompt (summary):** should income and transfers also be in the calendar? (screenshot shows an empty calendar with total 0)
**What was done:** found that the calendar reuses the list's type filter, so it is empty when the list is on income or transfer. Wrote #33 and its design in `PLAN.md`. No app code changed.

### 2026-12-26 — Income and transfers in the calendar (#33), v1.5.9
**Prompt (summary):** go ahead with the calendar.
**What was done:** `transactions_calendar_screen.dart` now shows income, expense and transfers with its own type tabs (`transaction_type_tabs.dart`, shared with the list). `calendarEntriesProvider` ignores the list's type tab, which was why the calendar could be empty with total 0; month, member, account and search still follow the list, and a line names active filters. Transfers are never added to income or expense.
- Tests: `test/features/transactions/transactions_calendar_test.dart`. Checked in the demo build in Chrome at 360 px, light and dark. Not seen on a real phone.
- No server change apart from `app_remote_config`.

### 2026-12-28 — More feature ideas (question)
**Prompt (summary):** list the features that can be worked on now.
**What was done:** every `PLAN.md` item is done, so compared the code with earlier suggestions and replied with a list to pick from. No code or plan change.

### 2026-12-28 — Add eight ideas to the plan
**Prompt (summary):** 1, 2, 3, 4, 5, 7, 8, 9 (from the list above).
**What was done:** added `PLAN.md` #34 to #41: bill split, month-end estimate, bazar price history, transaction comments, emergency fund, income-tax helper, restore from backup, bank statement matching. No app code changed.

### 2026-12-28 — Split a bill, comments on a transaction (#34, #37), v1.6.0
**Prompt (summary):** go ahead with the first step.
**What was done:** migration `202612030056_bill_split_and_comments.sql` (`record_split_bill`, `convert_expense_to_due` with an optional lent part, `entry_comments` with add/delete, `locate_entry`, trigger that moves comments and receipts to the edited entry). `budget-alert-push` now also sends `FAMILY_ACTIVITY`. App: `lib/features/comments/`, `dues/bill_share.dart`, quick entry, dues form, details sheet, comment marks in the list, route `/entry/:id`.
- Checked on the live server as both members and as a stranger in a rolled-back transaction. Tests: `test/features/comments/`, `test/features/auto_inbox/lend_from_message_test.dart`. Seen in the demo at 360 px. A real comment push has not been sent, and nothing was tried on a real phone.

### 2026-12-28 — Month-end estimate and emergency fund (#35, #38), v1.6.1
**Prompt (summary):** next step.
**What was done:** `lib/features/outlook/` (calculations in `outlook_models.dart`, screen, Home card), migration `202612030057_outlook.sql` (`family_outlook_settings`, `get_outlook_inputs`, head-only `save_outlook_settings`). Fixed the card bill, which counted EMI principal the bank had not billed (`computeCardStatus` takes `emis`).
- Checked on the live server as head, member and stranger in a rolled-back transaction. Tests: `test/features/outlook/`. Seen in the demo at 360 px, light and dark. Not seen on a real phone.

### 2026-12-28 — Design for restoring a backup (#40)
**Prompt (summary):** yes, write the design.
**What was done:** compared the backup file with the database and wrote the design in `PLAN.md`: complete server-made backup, automatic copies, restore with preview and undo. Found that the free Supabase plan has no automatic backups. No app code changed.

### 2026-12-28 — Automatic backups and restore (#40), v1.6.2
**Prompt (summary):** yes, build #40.
**What was done:** migration `202612030058_backup_restore.sql`: nightly copies in `family_backups` (pg_cron, 3:00 Dhaka), a signed backup file, preview and exact restore, a monthly reminder to keep a file. App: `lib/features/backup/`, route `/backup`, entry in Settings and in the export sheet; package `file_selector`. The old client-made backup file (version 1) is gone.
- **When a new family table is added, add it to `_backup_tables()`** (parents before children), otherwise it is missing from backups and a restore can delete rows that depend on it.
- "Delete all data" and `delete_family` (also used when a head deletes the account) could not work once a family had recurring bills; both fixed.
- Checked on the live server in a rolled-back transaction: restore gives byte-for-byte the same data, undo, restoring twice, reset then restore, changed file, other family's file, member and stranger. Tests: `test/features/backup/`. Not tried on a real phone.

### 2026-12-28 — Bazar price history and income-tax helper (#36, #39), v1.6.3
**Prompt (summary):** yes, build #36 and #39.
**What was done:** `lib/features/planning/price_history*.dart` (route `/bazar-prices`, button on the shopping tab, last price in the price box); `lib/features/tax/` (route `/tax`, Home shortcut); migration `202612030059_tax_helper.sql` (`app_tax_rules`, `tax_worksheets`, `get_tax_inputs`, `save_tax_worksheet`; the worksheet is part of backups).
- When NBR changes the rates, update the row of that income year in `app_tax_rules`; the app has no rates of its own.
- Checked on the live server in a rolled-back transaction, including restoring a backup made before the new table. Tests: `test/features/tax/`, `test/features/planning/price_history_test.dart`. Not seen on a real phone.

### 2026-12-29 — Accounts by person in the entry form (designs, #42)
**Prompt (summary):** group the accounts in quick entry by person and joint; show five designs first.
**What was done:** drew five designs with the owner's own account list, sent them, and added `PLAN.md` #42. No app code changed.

### 2026-12-29 — Account tabs per person in the entry form (#42), v1.6.4
**Prompt (summary):** build the tab design; whoever enters should have their own tab open.
**What was done:** `_AccountSelectorBlock` in `quick_entry_sheet.dart` now has a tab per person and one for joint accounts. Tests: `test/features/transactions/account_tabs_test.dart` (as head and as member). Seen in the demo at 360 px, light and dark; not on a real phone. No server change apart from `app_remote_config`.

### 2026-12-30 — Login page shown at every start on Android (#43, planned)
- Asked: a signed-in user should go straight in, also without internet, and sync later. Found: the session is saved, but the app waits on the login page for the server to return the family. Design written in `PLAN.md` #43; no app code changed.

### 2026-12-30 — Opens at once when signed in, reads without internet (#43, 1.6.5+66)
- `currentMembershipProvider` returns the family stored on the phone and checks the server behind it. New `/start` page while the family is unknown; `/login` only when signed out; a server error no longer leads to `/setup`.
- `core/cache/stored_copies.dart` (`StoredCopies.load` / `loadList`): waits 2 s on the first read (12 s later), then shows the copy and refreshes itself when the late answer lands. Used for Home, accounts/members, reports, entries by month, bills, dues, budgets, projects, shopping lists, cards, EMIs and loans. New lists should use it, with a `copy_` key (removed on sign-out).
- `StoredCopyNotice`: bar above every screen with the time of the oldest copy shown; replaces the banners on Home and Reports. `OfflineSyncGate` checks every 15 s, posts waiting entries, then reloads.
- New entries and queued entries give up after 20 s and stay in the queue (same client id, so never twice).
- Checks: 369 app + 5 worker tests; release web build in Chrome with an expired login and a blocked server opens Home, while 1.6.4 stays on the login page. Not run on a real phone.


### 2027-01-01 — Automatic Calendar Month Rollover on Foreground Resume & Web PWA Visibility + Release v1.6.6
**Prompt (summary):** On 1 January 2027, reopening the suspended iPhone PWA/app kept Home, Transactions, and Planning stuck on `December 2026`. Owner requested a full systems-engineering review first, then approved implementing automatic calendar month rollover.
**What was done:**
- **Calendar Rollover State (`dashboard_provider.dart`):** Added `_lastObservedCalendarMonth`, `jumpToCurrentMonth()`, and `syncIfCalendarMonthRolledOver()` to `SelectedYearMonthNotifier` so whenever the real calendar month advances while the app/PWA is suspended (e.g. `2026-12` → `2027-01`), `selectedYearMonthProvider` automatically advances and cascades to Home, Transactions (`TransactionFilterNotifier`), Planning/Budgets, and Reports — without ever hijacking intentional historical browsing within the same month.
- **Web/iOS PWA Visibility + Lifecycle Sync (`ledger_live_sync.dart`, `web_visibility_listener*.dart`):** Added browser `visibilitychange` + `pageshow` resume listeners for iPhone Safari/PWA alongside `WidgetsBindingObserver.didChangeAppLifecycleState(resumed)`, bypassing the 3-second throttle on rollover, and added `monthlyBudgetsProvider`, `creditCardsProvider`, and `creditCardEmisProvider` to `invalidateAllLedgerViews`.
- **Tests & Release (`1.6.6+67`):** Added `test/month_rollover_test.dart`, bumped version to `1.6.6+67`, built Web PWA & `family-finance-1.6.6.apk`, published GitHub Release `v1.6.6`, synced live `app_remote_config` (`1.6.6`, build 67), and pushed to `origin/main`.
**Verification / notes:** `flutter analyze` clean (0 issues); `flutter test` all passing; Web & Android APK builds both exited 0.


### 2027-01-01 — DPS/FDR Reinvested Interest & Updated Balance Sync (Option 1 Dual-Mode Sheet) + Release v1.6.7
**Prompt (summary):** Owner needed an easy way to record monthly/half-yearly bank interest credited directly inside a DPS/FDR account (growing the investment balance until maturity cash-out), selecting **Option 1 — Dual-Mode "Add Interest" Sheet (Enter Interest & TDS or Enter Updated Bank Balance)**.
**What was done:**
- **Supabase Migration (`202612030060_investment_reinvest_interest.sql`, appended to `setup_all_in_one.sql`, applied live):** Updated `public.record_investment_payment` so `p_kind = 'INTEREST'` accepts `p_cash_account_id = v_inv.account_id` (`SAVINGS`), debiting net profit directly into the DPS/FDR balance, booking TDS under the TDS expense category, and crediting Investment Income (fully undoable and maturity-safe with zero double-counting).
- **Option 1 Dual-Mode Sheet (`investment_detail_screen.dart`, `investment_sheets.dart`):** Exposed `মুনাফা যোগ / Add interest` on DPS investments alongside `কিস্তি জমা`; upgraded `InvestmentPaymentSheet` with destination toggle (`✓ এই অ্যাকাউন্টেই যোগ` vs `ব্যাংক / ক্যাশে জমা`), 2-mode toggle (`সুদ ও TDS লিখুন` with auto-TDS vs `নতুন ব্যালেন্স বসান` with `grossAndTdsFromNetGain` back-calculation), and a live Teal Receipt Preview showing Old Balance → Net Added → New Balance.
- **Tests & Release (`1.6.7+68`):** Added `test/investment_reinvest_interest_test.dart`, bumped version to `1.6.7+68`, built Web PWA & `family-finance-1.6.7.apk`, published GitHub Release `v1.6.7`, synced live `app_remote_config` (`1.6.7`, build 68), and pushed to `origin/main`.
**Verification / notes:** `flutter analyze` clean (0 issues); `flutter test` all passing; Web & Android APK builds both exited 0.


### 2027-01-02 — Daily Cash Reconciliation Auto-Opening Balance & Person-Wise Colored Account Grid + Release v1.6.8
**Prompt (summary):** Owner reported that `DailyCashReconciliationScreen` left the Opening Balance at `0` instead of auto-filling the selected account's live ledger balance, and requested adopting the same person-wise account switcher tabs (`Mine` | `Other Member` | `Joint`) and custom-colored 2-column Bank → MFS → Cash account cards used elsewhere in the app.
**What was done:**
- **Auto-Populated Opening Balance (`daily_cash_reconciliation_screen.dart`):** Automatically populates `_openingController` from the selected account's current `balancePaisa` on initial load and whenever switching accounts or person tabs, so users only type the actual closing balance in hand (while keeping opening editable if needed).
- **Person-Wise Tabs + Colored 2-Column Account Grid (`daily_cash_reconciliation_screen.dart`):** Added segmented owner tabs (`Mine` | `<Member>` | `Joint`), ordered accounts via `sortAccountsBankMfsCash`, and rendered uniform 2-column cards styled with `resolveAccountCardColor(acc)` (auto-syncing `attributedMemberId` for Head when picking another member's personal account).
- **Release (`1.6.8+69`):** Bumped version to `1.6.8+69`, verified `flutter analyze` (0 issues) and full `flutter test`, built Web PWA & `family-finance-1.6.8.apk`, published GitHub Release `v1.6.8`, synced live `app_remote_config` (`1.6.8`, build 69), and pushed to `origin/main`.
