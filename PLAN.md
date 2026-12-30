# Plan

Working rule (owner, 2026-12-11): every request is first added here. Code is written only when the
owner says so; each coding round then ends with a GitHub push, the server update (Supabase changes
and the live app version / update link) and a new APK with its Gofile link.

Status: `planned` → `in progress` → `done (version)`.

| # | Date | Request | Status |
|---|------|---------|--------|
| 1 | 2026-12-06 | Faster, reliable web deploy (checks in parallel, explicit GitHub Pages build); needs a GitHub sign-in with `workflow` scope or an edit on github.com | done (2026-12-22) |
| 2 | 2026-12-08 | iPhone/web push. The key alone was not enough: five problems in the web notification path were fixed, see the design below | done (1.5.7) |
| 3 | 2026-12-06 | Release signing keystore before the first Play Store upload | moved into #19 |
| 4 | 2026-12-13 | Personal lending/borrowing and safekeeping (ধার-দেনা ও আমানত) — see the design below | done (1.0.8) |
| 5 | 2026-12-13 | ধার-দেনা entries cannot be edited (e.g. wrong cash/bank account chosen). Make each history row on the person page tappable → sheet with **Edit** (amount, account, date, return date, note; server does void + re-record in one step so balances stay right) and **Delete**; also allow Edit for these entries from the Transactions detail sheet. Workaround today: Transactions → tap the entry → Void, then record it again. | done (1.0.9) |
| 6 | 2026-12-22 | **Security fixes found in the 1.1–1.4 review:** `revalue_precious_metal` has no sign-in/membership check and anyone (even signed-out) can call it to change a metal item's rate/value if they know its id; `_get_or_create_deferred_emi_account` (internal helper) is callable by anyone and can create an account in any family; 21 SECURITY DEFINER functions are executable by `anon` (most check sign-in themselves, but the grants should be revoked like the older RPCs); an old overload of `post_credit_card_emi_installment` is still live next to the new one. Fix: add membership/head checks, `REVOKE … FROM PUBLIC, anon` (internal helpers also from `authenticated`), drop the stale overload. | done (server, 2026-12-22) |
| 7 | 2026-12-22 | Housekeeping: add `*.apk` to `.gitignore` (39 APKs, 3.2 GB, sit untracked in the repo root and could be committed by accident); migrations 022/023/024 each have two files with the same number (fresh installs from `migrations/` may run them in the wrong order) — renumber the newer ones; only 14 of 39 migrations are recorded in Supabase's migration history (the rest were applied as plain SQL), so record them; turn on Supabase leaked-password protection. | done except leaked-password protection (owner: Supabase dashboard) |
| 8 | 2026-12-22 | **App lock (আঙুলের ছাপ / PIN):** optional switch in Settings; when on, the app asks for fingerprint/face (Android `local_auth`) or a 4–6 digit PIN on open and after it has been in the background for more than 1 minute; PIN stored only as a salted hash on the device; "forgot PIN" = sign out and sign in again; web/iPhone PWA uses the PIN only. | done (1.4.5) |
| 9 | 2026-12-22 | **Budget alerts:** when an expense makes a category reach 80 % or 100 % of its monthly budget, send a phone notification to the family (server side after the entry is posted, so it works for entries from every member and from SMS/AI auto-entry); each threshold fires once per category per month; Home shows a small banner for categories over budget; on/off switch in Settings. | done (1.4.5) |
| 10 | 2026-12-22 | **Excel/CSV export and backup:** Reports (and Transactions) get an "এক্সপোর্ট" button: pick a period (month / year / custom), get an Excel-friendly CSV (UTF-8 with BOM so Bengali opens correctly) of every posted entry — date, type, category, from/to account, amount, member, note — shared through the phone's share sheet (Drive, WhatsApp, email…) or downloaded on web. Plus a full JSON backup of the family's accounts and entries that the head can save; no automatic Drive upload (needs Google sign-in scopes), the share sheet covers it. | done (1.4.6) |
| 11 | 2026-12-22 | **Calendar view:** a month calendar (from Transactions) with each day's total spend on the date, coloured lighter/darker by amount, today marked; tapping a day opens that day's transactions; arrows move between months; member filter applies. | done (1.4.6) |
| 12 | 2026-12-22 | **Monthly summary on the 1st:** on the 1st of each month (Asia/Dhaka, ~9 AM) every family gets a push + inbox notification for the previous month: income, expense, surplus, top 3 categories and change vs. the month before; tapping opens that month's report. Server side with `pg_cron` + an Edge Function so it works with the app closed; on/off with the budget-alert switch row (head). | done (1.4.6) |
| 13 | 2026-12-22 | **Offline entry:** when there is no internet, expense/income/transfer entries made in quick entry are saved on the phone in a queue (shown as "সিঙ্ক বাকি" on Home and in Transactions) and posted automatically, in order, once the connection is back; each queued entry keeps its client_tx_id so a retry never posts twice; failed items (e.g. month locked) stay in the queue with the reason and can be edited or deleted. | done (1.4.7) |
| 14 | 2026-12-22 | **Android home-screen widget:** a small widget showing today's spend and "হাতের টাকা" (cash) with a "+ খরচ" button that opens quick entry; refreshes when the app posts an entry and periodically; respects the privacy (hide balances) switch. | done (1.4.7) |
| 15 | 2026-12-22 | **12-month category trend:** tapping a category (in the spending breakdown / category screen) shows a bar chart of the last 12 months for that category, with this month vs average, highest month and its budget line when set. | done (1.4.7) |
| 16 | 2026-12-22 | **Loan payoff planner:** for all loans and credit cards with a balance, compare "highest interest first" vs "smallest balance first": total interest, payoff month for each, and how an extra monthly amount (slider) changes it; uses each loan's rate and installment (cards: their rate); read-only planning, no entries posted. | done (1.4.7) |
| 17 | 2026-12-22 | **Member spending limits:** the head sets an optional monthly limit per member (Settings → Members). Each member's expenses for the month (entries attributed to them) are compared with it; at 80 % and 100 % the member and the head get a phone + inbox notification (server trigger, once per threshold per month, like budget alerts); Home shows the member's own "এই মাসে আপনার খরচ ৳… / সীমা ৳…" bar, and the head sees every member's bar on the members screen. | done (1.4.8) |
| 18 | 2026-12-22 | **Year in review:** a "বছরের সারাংশ" screen (Reports, and a Home card from 25 December to 31 January): total income, expense, savings and savings rate, month with the highest and lowest spending, top 5 categories, biggest single expense, busiest member, comparison with the previous year, and a share image / PDF. Works for any past year from a picker. | done (1.4.8) |
| 19 | 2026-12-22 | **Play Store readiness:** release signing (upload keystore kept off GitHub, `key.properties`, Gradle signing config; owner keeps the keystore and passwords), Android App Bundle build, target SDK check, privacy policy and data-deletion pages on the website, in-app "delete my account" (Google requires it for apps with sign-in), store listing texts (Bengali + English), screenshots and the Data safety answers prepared as a checklist. The owner opens the Play Console account (one-time fee) and uploads. | done (1.4.8) |
| 20 | 2026-12-22 | **AI assistant: reliable and fast.** Measured over 24 h: 13 requests, 6 failed (502, mostly after 21-26 s); successful ones averaged 5.3 s. Log the real Gemini error per attempt (today it is lost); short per-model timeout with an overall deadline and a backup model started early instead of waiting 18 s; skip a model that just failed; stop the app from repeating a whole failed round up to 3 times; handle broken JSON; cache the family snapshot briefly and send only what the question needs; stream the reply so text appears as it is written. Target: first words in about 2 s, failures under 2 %. | done (1.4.9) |
| 21 | 2026-12-22 | **AI assistant: more powerful.** Today it sees only this month, last month's top categories and 20 recent entries. Give it read-only tools that query the ledger on demand (search entries by date / category / person / text, any-period totals, compare periods, category trend, loans and payoff, member limits, year review), always as the signed-in user under RLS. More commands: edit or void an entry, set a budget or member limit, add a recurring bill, contribute to a goal, tick shopping items. Nothing is saved without the user's confirmation. | done (1.4.9) |
| 22 | 2026-12-22 | **AI assistant: easier to use.** Suggested questions from the family's own data, follow-up chips under each reply, small charts and tappable entries inside answers, undo after saving, optional spoken replies, copy / share, a thumbs up / down per answer, clear error texts, and a "confirm all" button when one message creates several entries. | done (1.4.9) |
| 23 | 2026-12-22 | **Backup AI provider (Groq first).** Only after the 1.4.9 log shows Gemini is still slow or failing. Text questions only: Gemini stays for voice and receipt photos. Needs: an OpenAI-format adapter in `ai-assistant-v2`, a provider column on the key table and Super Admin, a smaller prompt (about 160 account names are sent every time; Groq's free limit is 8K tokens a minute), a Bengali test set of about 20 real questions to compare answers before switching on, and the provider named in `web/privacy.html`. Cheaper first step: paid Gemini billing (no new code, data not used for training). | done (1.5.0), off until a Groq key is added |
| 24 | 2026-12-23 | **Design review, step 1: must fix (Home, Transactions, Reports).** (a) Bug: the Home "যা করতে হবে" card shows the first 4 items unsorted, so an over-spent budget (104 % in the demo) is hidden behind 81 % and 92 % warnings: sort urgent first and add "আরও Nটা". (b) Contrast, needs 4.5:1: income green #16A34A 3.30 on white, 3.00 on its soft pill; expense red #EF4444 3.76 and 3.08; transfer blue 3.68 and 3.01; amber limit #E0A100 2.27; budget percent #D97706 on its pale yellow pill 2.86 (use #92400E, 6.37); grey on the page background 4.45. Add darker text versions (green #15803D 5.02 / 4.57, red #B91C1C 6.47 / 5.30, blue #1D4ED8 5.49 on soft) and keep the bright ones for bars and icons. (c) Text under 11 pt on Home: 9.5 (bell badge), 10 and 10.5 (balance split, donut): raise to 11-12. (d) Reports lock badge overflows by 53 px at double text size (`reports_screen.dart:624`). | done (1.5.1) |
| 25 | 2026-12-23 | **Design review, step 2: easier to use.** (a) Tap areas under 44 pt: 9 on Home, 21 on Transactions, 10 on Reports (filter chips 31 high, segments 35-37, "সব দেখুন" 27, month arrows 40, donut legend 29): enlarge the touch area without changing the look. (b) Transactions: five rows of controls push the first entry to about 45 % of the screen height: keep month, type and search; move member and account into one "ফিল্টার" button with a count. (c) Transaction rows cut the account and note to a few letters ("বিকাশ (যৌথ) · …"): give the second line full width. (d) Home: 15 equal shortcuts: show the 7 most used plus "সব", user can reorder. (e) Home greeting is cut ("রকিব (…"): drop the role from the greeting. (f) Trend chart axis mixes Bengali digits with Latin "k" ("৭৬k"): use "হাজার". | done (1.5.1); shortcuts are arranged by hand, not by usage |
| 26 | 2026-12-23 | **Design review, step 3: polish.** (a) Dark mode following the phone setting (none today; colours are fixed in `AppColors`). (b) "Reduce motion" and "bold text": Flutter already handles both except one endless animation (corrected 2026-12-25). (c) Fewer text sizes: these three pages use 9.5 to 32 in about 16 steps; bring them to 7 named styles in the theme. (d) One meaning per colour: shortcut icons use seven colours without meaning. | done (1.5.8) |
| 27 | 2026-12-23 | **Wrong category filled in silently:** an AI-read grocery purchase was saved under daily transport, most likely because no category came back and the form kept the most-used one preselected. Fix: never preselect or guess an expense/income category (most-used stay as the first tiles, one tap); require a pick before saving; same for voice direct-save, shared payments and auto inbox (they fall back to the first category); send category groups to `ai-parse-entry` so grocery words map to the grocery categories. | done (1.5.2) |
| 28 | 2026-12-23 | **ধার-দেনা: pay from a credit card.** The account list offers only cash, bank and mobile wallet, but money can be lent from a credit card too. Offer active cards for LEND (I lend from the card), REPAY (I pay back what I borrowed with the card) and COLLECT (the person pays my card bill directly); not for BORROW, আমানত or দেয়া জমা. Server: `record_personal_due` must accept a LIABILITY/CREDIT_CARD account for those three (`edit_personal_due` goes through it). Show cards with a card label. Check that the card outstanding, available limit, statement and Reports count these lines correctly; COLLECT must not exceed what is owed on the card. Card cash-advance fees or interest stay a separate expense entry. | done (1.5.3) |
| 29 | 2026-12-23 | **Auto messages: approve instead of delete and re-type.** Owner reports wrong categories, and card purchases made for someone else (on credit) that have to be dismissed and entered again under ধার-দেনা. Found: (a) message cards can only become expense/income/transfer, never a ধার-দেনা entry; (b) in the cloud SMS inbox "অ্যাড" still silently takes the first wallet and first category when none was recognised (missed in #27), and the server prompt forces the miscellaneous category instead of leaving it empty; (c) nothing remembers the category chosen earlier for the same shop; (d) one purchase can arrive twice (shop SMS and bank SMS). Owner chose both ways (button on the message + converting a saved expense). Design below. | done (1.5.4) |
| 30 | 2026-12-24 | **Liquid money grouped by owner.** The তরল অর্থ section on the assets screen shows each member's accounts separately and joint accounts in their own group, each with a total, and full account names. Five designs sent to the owner: (1) grouped lists, (2) tabs per person, (3) folding cards per person, (4) coloured cards scrolling sideways per person, (5) share bar on top with side-by-side cards. The per-account share bar is dropped in all five. | done (1.5.5): owner picked design 1 |
| 31 | 2026-12-25 | **One well-designed look for every PDF.** The app makes three PDFs (period report, account statement, zakat statement), each with its own styling. Use one shared design for all: common header, tables, footer; page numbers; fonts embedded in all three (only the report does today); colours kept when printing; spending and budget merged into one table. Also fix: the report balance sheet lists only savings and fixed assets, so gold/silver and land accounts are counted in the total but not listed. Four designs sent: (1) clean white with a one-sentence summary, (2) coloured header, (3) cards with charts, (4) formal statement. | done — owner picked design 4 (formal statement), 1.5.6+57 |
| 32 | 2026-12-25 | **iPhone web app must never zoom.** Cause: `web/index.html` forbids zoom, but Flutter replaces the viewport tag at startup with `maximum-scale=5.0` (seen on the live site), so iOS may zoom in when a text field under 16 px gets focus. Flutter also sets `touch-action: none`, so the user cannot pinch back out. Fix: a small script in `index.html` that watches the viewport tag and puts `maximum-scale=1.0, user-scalable=no, viewport-fit=cover` back; block the Safari `gesturestart` pinch event. Second guard, iOS web only: editing element at least 16 px. Web only, no APK needed. Prototype on the live page in Chrome with an iPhone user agent: the tag stays correct after startup, one rewrite, no loop. The zoom itself can only be seen on a real iPhone. | done (web, 2026-12-25; no version bump) |
| 33 | 2026-12-26 | **Income and transfers in the calendar.** The calendar only shows spending, and it is empty (total 0) when the transactions list was left on the income or transfer tab, because it reuses the list's type filter and then counts only expenses. Design below. | done (1.5.9) |
| 34 | 2026-12-28 | **Split one bill between me and someone else.** Part of a purchase is my expense, the rest is lent to a person under ধার-দেনা. One payment from the account or card, saved together or not at all. Offer it in quick entry, in the auto-message review and on a saved expense (extends #29, which only handles the whole bill). Medium. | done (1.6.0) |
| 35 | 2026-12-28 | **How much will be left at month end.** From cash, bank and wallet balances, expected income, bills, loan instalments and card dues still to come, and the usual daily spending. Show what the number is made of and mark it as an estimate. Medium. | done (1.6.1) |
| 36 | 2026-12-28 | **Bazar price history.** Per item: last price, when, and the change, from priced shopping-list items. Compare only like units (kg with kg). Check first how much price and quantity data the lists really hold. Medium. | done (1.6.3) |
| 37 | 2026-12-28 | **Comments on a transaction.** Family members write under an entry; the others get a notification that opens it. Own comments can be deleted. New table with family-only access. Small. | done (1.6.0) |
| 38 | 2026-12-28 | **Emergency fund.** How many months the liquid money covers at the average monthly spending, against a target in months. The owner picks which accounts count. Small. | done (1.6.1) |
| 39 | 2026-12-28 | **Income-tax helper.** One page for the July-June income year: income by type, investments that may earn a rebate, and an estimated tax. Look up the current NBR rates from the official source before coding, keep them editable on the server, and label the result an estimate, not tax advice. Large. | done (1.6.3) |
| 40 | 2026-12-28 | **Restore from a backup.** Today's backup file is not a restore format. Needs a complete, versioned file, a preview before anything changes, head of family only, all-or-nothing on the server, no duplicates when run twice, and an automatic backup of the current state first. Large. | done (1.6.2) |
| 41 | 2026-12-28 | **Bank statement matching.** Pick a statement file (CSV/Excel first, PDF later), match by amount and date, and list what is missing in the app and what is missing at the bank; missing ones can be added after review. Needs a sample statement from the owner's bank, with private details removed. Large. | planned |
| 42 | 2026-12-29 | **Accounts by person in the entry form.** The account buttons in quick entry are one mixed list; group them per member, with joint accounts in their own group. Applies to every account choice in the form (expense, income, both sides of a transfer). Five designs sent to the owner: sections, tabs, three columns, one sliding row per person, one line that opens a list. | done (1.6.4), design 2: tabs |
| 43 | 2026-12-30 | **Open straight away when already signed in, and work without internet:** the saved login is there, but the app stays on the login page until the server answers which family the user belongs to. Open at once from the copy on the phone, check in the background, keep copies of the main lists for offline reading, and refresh by itself when the connection is back. See the design below. | planned (waiting for go-ahead) |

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

**Kept as is:** formal Loans (`/loans`) for bank/NGO loans with installments and interest.

**Owner decisions (2026-12-13):**
1. Visibility: every family member sees all dues; each entry shows who recorded it.
2. আমানত held for others stays inside "হাতের টাকা" (cash) on Home — not shown separately. (The আমানত total is still listed on the ধার-দেনা screen and in reports.)
3. Due-date reminder: both the Home to-do card and a phone notification.

**Delivery when coded:** migration + RPCs → app (models, repository, screens, quick entry, reports, demo
data, tests) → GitHub push → server update (migration applied, app version/link) → APK next version.

## #29 Auto messages: approve instead of delete and re-type — design

**Why:** the owner deletes auto messages and types them again, because the category is wrong or because the card purchase was made for someone else on credit.
**Success:** a real message is never deleted just to be re-entered by hand.

**Approaches considered**
- A. "ধারে দিয়েছি" on the message card: fixes the cause where it happens; does not help entries already saved.
- B. Convert a saved expense into a loan to someone: also works for old entries, but two steps each time and the expense looks too high in between.
- C. Both. **Chosen by the owner (2026-12-23).**

**1. "ধারে দিয়েছি" on message cards** (cloud SMS inbox and the phone's own bank inbox; expense messages only)
- Pick or add the person, then the existing ধার দেওয়া sheet opens with amount, account/card, date and note filled in; everything stays editable.
- Saved with `record_personal_due` (LEND). Only after a successful save is the message closed (cloud: APPROVED with the entry id; phone: removed). Cancelling leaves the message waiting.

**2. "এটা ধারে ছিল" on a saved expense** (transaction details)
- Pick the person, confirm; one new server function voids the expense and records the loan in the same step, keeping amount, account, date, note, member, the replaced-entry link and the receipt photo.
- Same rules as editing: members only their own entries within 24 hours, locked months refused. Not offered for expenses with a fee, interest or several paying accounts, nor when the paying account is not allowed for ধার-দেনা.

**3. Categories**
- Cloud inbox: never fill in the first wallet or category. If either is missing, "অ্যাড" opens the edit sheet with that field empty.
- The server prompt returns no category when unsure, instead of the miscellaneous one. Auto-post already needs both accounts, so such messages wait for approval.
- Remember shops: when a message is approved, keep shop name -> category per family, and use it before the AI's choice next time. The latest choice wins. Bank transfers and messages without a shop name are not remembered.

**4. Same purchase, two messages**
- Two waiting messages, or a message and a saved entry, with the same amount within one day show "একই কেনাকাটা হতে পারে" with a link to the other one. A warning only; nothing is dropped automatically, because two equal purchases can be real. Auto-post leaves a suspected duplicate waiting.

**Not included:** splitting one purchase between own expense and a loan; guessing the person automatically.
**Checks:** the new function tested on the live database in a rolled-back block (balances, member rules, locked month); widget tests for the new button, cancel, missing category and duplicate warning.

## #2 Notifications on iPhone and web — design

**Why:** all three registered devices are Android. On the web the switch exists but no device has ever been registered, because the key is empty.
**Success:** a family member with an iPhone turns it on with one tap, gets each notification once, and a tap on it opens the right screen.

**Found on 2026-12-25**
- The web app deletes its own notification registration every time it is opened. `index.html` registers `firebase-messaging-sw.js`; Flutter's bootstrap then sees a worker, installs its self-removing `flutter_service_worker.js` in the same place, unregisters and reloads. Measured on the live site in Chrome: from the second visit on, every visit loads the page twice (about 1.5 s lost).
- Each push would show twice: the Firebase worker shows one by itself and our `onBackgroundMessage` shows another. A tap on the first one opens nothing (no link is sent).
- Settings says "সফলভাবে চালু হয়েছে" as soon as permission is given, even when the device was not registered.
- Sign-out never calls `unregister_push_token`, so a signed-out phone keeps getting the family's notifications (Android too).
- Bill, ধার-দেনা date and warranty reminders are scheduled on the phone itself, on Android only.

**Approaches considered**
- A. Keep Firebase for the web and fix the above. One sender for every device; the owner creates the key once. **Proposed.**
- B. Our own web-push sender and key pair: no console step, but a second sending path, encryption code and one more secret to look after.

**1. Worker:** own `web/flutter_bootstrap.js` without service-worker settings; `firebase-messaging-sw.js` becomes a small worker without the Firebase scripts that shows exactly one notification for every push (iPhone stops delivering if a push shows nothing) and opens `action_route` on tap.
**2. Turning it on:** the settings row shows the real state (on, off, open from the Home Screen first, blocked in browser settings, not set up) and has "পরীক্ষা করুন", which sends a real notification from the server to this device and says whether it arrived. One dismissible card on Home for web users who have not turned it on, because iPhone only allows asking after a tap.
**3. Date reminders:** a daily 9:00 (Asia/Dhaka) server job sends bill, ধার-দেনা and warranty dates to web devices only, with the same visibility as in the app.
**4. Sign-out** removes the device first.

**Not included:** the daily "আজকের হিসাব লিখেছেন কি?" reminder on the web.
**Checks:** three visits in a clean Chrome = one page load each and the worker stays; one real push received in Chrome; tests for the settings states; the owner tries it on an iPhone (iOS 16.4 or later, added to the Home Screen).

## #26 Dark mode and polish — design

**Size (2026-12-25):** about 1,600 uses of `AppColors` in 69 files, 94 one-off colours in 425 places, 311 uses of plain white, 28 text sizes in 732 places.

**Approaches considered**
- A. Keep the `AppColors` names but let each return its light or dark value at run time, and repaint the app when the phone switches. Call sites stay as they are. **Proposed.**
- B. A theme extension read from the context: the textbook way, but it touches more than 2,000 places for the same result.
- C. An inverting filter: quick, but it spoils photos, charts and the brand colour.

**1. Look:** the owner picks one of three samples (Home and Report, sent 2026-12-25). All text pairs in the samples are at least 4.5:1.

| | Page | Card | Inner | Line | Text | Muted | Teal text | Button | Header | Income | Expense | Warning |
|---|---|---|---|---|---|---|---|---|---|---|---|---|
| 1 Black | 000000 | 1C1C1E | 2C2C2E | 3A3A3C | F5F5F7 | A9A9AF | 4FD8BE | 0C7A69 | none | 4ADE80 | FF8A80 | FBBF24 |
| 2 Dark teal | 0A1412 | 13211E | 1B2D29 | 28403A | E9F2EF | 9FB5AF | 5FDCC3 | 0C7A69 | 0B5A4E–083F37 | 5BDB8B | FF9488 | FBBF24 |
| 3 Soft slate | 1A1F27 | 252B36 | 303846 | 3E4756 | E7EAF0 | ADB6C5 | 6ADBC5 | 0C7A69 | 17584E–174840 | 6FDD98 | FFA399 | FBC64A |

**2. Behaviour:** follows the phone; Settings gets "থিম": ফোনের মতো / লাইট / ডার্ক, kept on that phone. Also covers the status bar, start screen, web page background and the Android home-screen widget. PDFs stay light.
**3. Colour roles:** `indigoStart` is split into teal for text and teal for buttons; one-off colours become named roles; white is either a surface or text on colour. One meaning each: red = overdue or over budget, amber = close to it, green = income or fine, teal = can be tapped. Shortcut icons on Home become teal in light mode too; category icons keep their colours.
**4. Text sizes:** seven named sizes: 11, 12, 13, 14, 16, 20, 30. Nothing below 11.
**5. Phone settings:** only the voice button's endless pulse ignores "reduce motion"; fix that and check that bold text cuts nothing off.

**Checks:** a test computes contrast for every text pair in both sets; each screen opened in light and dark at 360 px, also with bold and large text. Light mode must look as before apart from the shortcut icons and rounded text sizes.
**Order:** #2 first and in its own release, then #26, so a problem in one does not hold up the other.

## Design: #33 Income and transfers in the calendar

**Why:** see the whole month's money movement by day in one place, and never show a false zero.

**Approach (proposed):** one calendar with its own type tabs (all / income / expense / transfer). Not chosen: always three amounts in each cell (unreadable at 360 px); three separate calendars (more taps, no overview).

- Title becomes "লেনদেনের ক্যালেন্ডার". Tabs start on the type selected in the list; changing them does not change the list.
- **All:** each day shows income (green, +) and expense (red, -), at most two amounts; a small blue dot marks days with a transfer. No shading here (built this way so green and red stay readable on every cell).
- **Income / expense / transfer:** one amount per day, shaded in that type's colour by size.
- Transfer amounts are never added to income or expense. "Transfer" means exactly what the list's transfer tab means.
- Month summary: income, expense, the difference, and transfers on their own line; a single tab shows its total and day count.
- Tapping a day lists that day's entries of the selected type, with the day's totals on top.
- Month, member, account and search filters still follow the list; when any of the last three is on, a line says so.
- App only: no server change. Tests: totals per type, opening from the income/transfer tab is not empty, 360 px, dark mode.

## #34 and #37 design (built in 1.6.0)

- **Two entries, one save.** A shared bill is stored as an expense (my part) and a ধার-দেনা entry (their part) by `record_split_bill`, together or not at all. One mixed entry would have touched every report, budget and edit rule.
- **Three places:** quick entry ("বিলের কিছু অংশ অন্যের?"), an auto message ("ধারে দিয়েছি", then a smaller amount), and a saved expense ("এটা বা এর কিছু অংশ ধারে ছিল").
- The two parts are edited and removed separately afterwards. A shared bill cannot be saved offline or paid from several accounts.
- The duplicate warning recognises a bill that was saved in two parts.
- **Comments** live in `entry_comments`: read by the family, written and deleted only through functions, own comments only. The other members get an inbox item and a push that opens `/entry/:id`.
- An edit makes a new entry, so a trigger moves comments and receipts to it. Before this, editing an entry detached its receipt.

## #35 and #38 design (built in 1.6.1)

- One screen, "সামনের হিসাব" (`/outlook`), with a card on Home and a shortcut. In the last week of a month it opens on the next month's end.
- **Left at month end** = cash, bank and wallets now + income still to come - unpaid bills, loan installments, card bills and dated debts - usual daily spending x days left.
- Usual spending is the average of up to 60 days, without recurring bills and without any single purchase above a tenth of the total. Under 7 days of entries it is not used.
- Income to come is only counted when the head has entered a usual month. Money others owe is mentioned, not counted. Savings accounts are not spending money.
- **Emergency fund** = chosen accounts / monthly need. The need is 30 usual days (cards included) + bills + installments, or a typed amount. Target 3 months by default.
- **Card bill fix:** the bill shown on the cards screen and Home included the whole EMI principal the bank has not billed yet. `computeCardStatus` now leaves it out and adds the installment of the last statement when nobody has posted it.

## #40 design: automatic backups and restore

**Why it matters more than expected:** the database is on Supabase's free plan, which has no automatic backups (checked 2026-12-28). Today the only copy is the file the head makes by hand, and it cannot be read back. It also misses budgets, bills, cards and EMIs, loans, investments, goals, people in ধার-দেনা, shopping lists, receipts data and comments.

**1. Complete backup, made by the server.** One function returns the whole family in one consistent snapshot, as a versioned format (v2) with counts and a checksum. The file shared from the app uses the same function.
- In: family settings, accounts, all entries with lines (voided ones too), budgets, locks, bills, cards, EMIs, loans, investments, gold and land, goals, projects, shopping lists, dues people, receipt details, comments, member limits, outlook settings, message history.
- Not in: logins and members' roles, device tokens, invites, notifications, AI keys, message tokens.
- Receipt photos stay in storage and are linked again; they are not inside the file.

**2. Automatic copies on the server.** Every night if something changed; keep 7 daily and 4 weekly. One extra copy right before any restore or "delete all data", kept 30 days. This guards against mistakes, not against losing the whole Supabase project, so on the 1st of each month the head is reminded to save a file outside (e.g. Drive).

**3. Restore (head only).** Settings > Backup: pick an automatic copy or a file.
- Preview first, nothing changed yet: date of the copy, entries that come back, entries that disappear (written after the copy), balances now and after.
- The data becomes exactly what it was at that moment (replace, not merge), so running it twice cannot create duplicates.
- All in one transaction: any problem and nothing changes. Before finishing, every entry must balance and the counts and checksum must match.
- Undo: the copy made just before the restore is at the top of the list.
- Alerts are silenced while restoring; the other members get one notification.

**Rules:** only a file of the same family is accepted. Files from before this version cannot be restored. Moving a file into a new family (members have to be matched) is a later step.

**Also:** "delete all data" removes accounts that bills still point to, so from reading the code it should fail once a family has recurring bills. Fix it together with its safety copy.

**Checks:** on the live server in a rolled-back transaction: back up, change things, restore, back up again, compare the two; plus member, stranger, damaged file and other family's file.

## #36 and #39 design (built in 1.6.3)

- **Bazar prices** come from shopping lists, no new table. Price = what was paid / amount, compared only in the same unit (grams as kg, hali and dozen as pieces). Lists made by voice keep the unit in the name ("পেঁয়াজ ২ কেজি"), so the name is read too. The price box shows the last price of the same item.
- **Tax** is per member and income year (July-June). Income comes from the ledger by category; a typed yearly amount replaces it. The head sees everyone, others only themselves.
- **Rates** were read from NBR's own Paripatra 2026-2027 (parts 1.1-1.3) and Nirdeshika 2026-2027 (pages 34, 56-61, 68-70, 85-87), because websites disagreed (the budget proposal said 375,000, the Act 400,000). They sit in `app_tax_rules`, income years 2025 to 2029, and can be changed there without an app update.
- NBR's worked examples are the tests.
- Not included, and said on the screen: surcharge, turnover tax, gains on selling assets, early or late filing.

## #42 design (built in 1.6.4)

- Tabs per person above the account buttons in quick entry: whoever is writing comes first and is open, then the other members, joint last.
- The open tab follows the chosen account: own cash by default, the starred default account if there is one, or the account a message already names.
- In another tab, a line says which account is still chosen, and its tab has a tick.
- Members still cannot spend from someone else's account; that tab says why instead of being hidden.
- With several accounts paying, the list is ordered the same way: own, others, joint.

## Design: open at once and work offline (#43)

**Cause (read in the code, not reproduced on a phone):** the session is stored on the phone and restored at start. The router starts on `/login` and leaves it only when `currentMembershipProvider` has a value; that provider asks the server first and uses the stored `cached_membership` only after the request fails. The login page shows a disabled, spinning Google button meanwhile. An expired token (older than an hour) adds retries of several seconds, and no request has a time limit, so a weak connection can hold the page much longer.

1. **Open from the phone:** signed in + stored family for the same user -> Home at once (app lock still comes first). The server check runs behind it; if the family or role changed, the app follows the server.
2. **Login page only when signed out:** by the user, or when the server refuses the saved login. While the state is unknown show a plain start screen, never the login form. A server or network error must never lead to the family setup page.
3. **Time limit** on the start check and the main reads, then use the stored copy.
4. **Stored copies for reading offline:** Home, accounts/members and reports already have them (only after a failed request); show them first there too. Add the unfiltered transaction list, bills, dues, budgets, cards and loans. Show "last updated" when the data is a stored copy. Clear all copies on sign-out.
5. **Back online:** send the waiting entries, then refresh the open screens without a tap.

**Needs internet still:** editing or deleting saved entries, lending, split bills, receipts, AI, backups. New expense/income/transfer entries already queue offline (#13).

**Tests:** start with stored family and a server that never answers -> Home; signed out -> login; refused login -> login; other user's stored family is not used; server error -> not setup; sign-out clears copies. Then a real APK in flight mode by the owner.
