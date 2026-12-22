# Play Store checklist (PLAN #19)

Everything the app needs for Google Play, what is already done, and what only
the owner can do.

## Already done in the project

| Item | Where |
|---|---|
| Upload signing key (keystore) | `C:\Users\rokib\.family-finance-keys\upload-keystore.jks` (alias `upload`). Passwords: `android/key.properties` (gitignored) + backup `C:\Users\rokib\.family-finance-keys\key.properties.backup`. **Never on GitHub.** Copy this folder to a safe place (USB / password manager). If it is lost, Play App Signing lets Google reset the upload key, but it takes days. |
| Gradle signing | `android/app/build.gradle.kts`: the upload key is used **only** with `-PplayStore=true`. The normal APK (GitHub release, in-app update) keeps the old debug key so updates still install over existing copies. |
| Target SDK | 36 (Flutter default), min SDK 24 — meets Play's current target-API rule. |
| Privacy policy page | https://rabbiwish.github.io/family-finance/privacy.html |
| Account deletion page | https://rabbiwish.github.io/family-finance/delete-account.html |
| In-app deletion | Settings → "অ্যাকাউন্ট মুছে ফেলুন" → `request_account_deletion` RPC (table `account_deletion_requests`); signs out and stops pushes. **The owner finishes each request by hand within 30 days** (see below). |

## Build the Play bundle (AAB)

```powershell
flutter build appbundle --release --android-project-arg=playStore=true --dart-define=SUPABASE_URL=https://zykgejuawsuouuuhhucf.supabase.co --dart-define=SUPABASE_ANON_KEY=<publishable key>
```

Output: `build/app/outputs/bundle/release/app-release.aab` → upload in Play Console.

Note: the Play version and the sideloaded APK are signed differently. A phone
with the GitHub APK must uninstall it once before installing from Play (data
is on the server, so nothing is lost after signing in again).

## Owner steps (cannot be done from here)

1. Open a Google Play Console developer account (one-time USD 25 fee, identity check).
2. Create the app: name **Family Finance**, default language Bengali, type App, Free.
3. Turn on **Play App Signing** (default) and upload the AAB to *Internal testing* first.
4. Add a **contact email** in the store listing (required). Also add it to `web/privacy.html` and `web/delete-account.html` so people can request deletion without the app.
5. App content forms: Privacy policy URL, Data safety (answers below), Ads = No, Target audience = 18+, Content rating questionnaire (finance app, no violence etc.), Financial features declaration = "personal finance / budgeting, no loans offered".
6. Sensitive permission: the app uses a **notification listener** (bank SMS / notification auto-entry). Play may ask for a declaration video showing the feature is user-initiated. If refused, remove that feature from the Play build.
7. Store listing graphics: 512×512 icon, 1024×500 feature graphic, at least 2 phone screenshots (Home, Transactions, Reports, Year in review).

## Handling a deletion request

In the Supabase SQL editor:

```sql
select * from account_deletion_requests where status = 'PENDING';
```

For each request: if the person is a member, deactivate the membership; if
they are the only member of their family, delete that family (cascades all its
data); then delete the user in Authentication → Users and mark the request:

```sql
update account_deletion_requests set status = 'DONE', handled_at = now() where user_id = '<id>';
```

## Data safety answers

| Question | Answer |
|---|---|
| Collects or shares data? | Collects: yes. Shares with third parties: no (processors only). |
| Encrypted in transit | Yes |
| Users can request deletion | Yes (in app + web page) |
| Personal info | Name, Email address (account management; required) |
| Financial info | Purchase history / other financial info (app functionality; required) |
| Photos | Receipt photos (app functionality; optional) |
| Audio | Voice entry (app functionality; optional; processed by Google Gemini, not stored) |
| Messages | Bank notification text read on device for auto-entry (app functionality; optional) |
| App activity / device IDs | Push token (app functionality) |

## Store listing text

**Title:** Family Finance — পারিবারিক হিসাব

**Short description (bn):** পরিবারের আয়-খরচ, বাজেট, লোন ও ধার-দেনা এক জায়গায়, সবার সাথে মিলিয়ে।

**Short description (en):** Family income, spending, budgets, loans and dues in one shared ledger.

**Full description (bn):**
Family Finance দিয়ে পুরো পরিবার একসাথে আয়-খরচের হিসাব রাখতে পারে।
- এক চাপে খরচ ও আয় লেখা; ভয়েস আর ব্যাংক নোটিফিকেশন থেকেও
- দৈনিক, সাপ্তাহিক, মাসিক ও বাৎসরিক রিপোর্ট, PDF আর এক্সেল এক্সপোর্ট
- খাতভিত্তিক বাজেট, ৮০% ও ১০০%-এ সতর্কবার্তা; সদস্যদের নিজস্ব খরচের সীমা
- লোন, ক্রেডিট কার্ড, EMI আর শোধের পরিকল্পনা
- বন্ধু-আত্মীয়ের সাথে ধার-দেনা ও আমানত
- সোনা, জমি, বিনিয়োগ আর যাকাত হিসাব
- ইন্টারনেট ছাড়াও এন্ট্রি, হোম স্ক্রিন উইজেট, অ্যাপ লক
- বছর শেষে বছরের সারাংশ

**Full description (en):**
Family Finance lets the whole family keep one shared income and expense ledger.
- Add expenses and income in one tap, by voice, or from bank notifications
- Daily, weekly, monthly and yearly reports with PDF and Excel export
- Category budgets with 80% / 100% alerts and per-member spending limits
- Loans, credit cards, EMIs and a debt payoff planner
- Informal loans and deposits with friends and relatives
- Gold, land, investments and zakat
- Offline entry, home-screen widget and app lock
- A year-in-review summary every December
