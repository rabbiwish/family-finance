import '../money/paisa_formatter.dart';

/// Supported UI and PDF report locales. English (`en`) is the default.
enum AppLocale {
  en,
  bn;

  String get code => name;

  static AppLocale fromCode(String? code) {
    if (code == 'bn') {
      return AppLocale.bn;
    }
    return AppLocale.en;
  }
}

/// Centralized Bengali (`bn`) and English (`en`) UI copy across all screens.
class AppStrings {
  const AppStrings._(this.locale);

  final AppLocale locale;

  static const AppStrings _bn = AppStrings._(AppLocale.bn);
  static const AppStrings _en = AppStrings._(AppLocale.en);

  static AppStrings of(AppLocale locale) =>
      locale == AppLocale.bn ? _bn : _en;

  bool get isBengali => locale == AppLocale.bn;

  static const List<String> _bnMonths = <String>[
    'জানুয়ারি',
    'ফেব্রুয়ারি',
    'মার্চ',
    'এপ্রিল',
    'মে',
    'জুন',
    'জুলাই',
    'আগস্ট',
    'সেপ্টেম্বর',
    'অক্টোবর',
    'নভেম্বর',
    'ডিসেম্বর',
  ];

  static const List<String> _enMonths = <String>[
    'January',
    'February',
    'March',
    'April',
    'May',
    'June',
    'July',
    'August',
    'September',
    'October',
    'November',
    'December',
  ];

  List<String> get monthNames => isBengali ? _bnMonths : _enMonths;

  String monthName(int month) {
    if (month < 1 || month > 12) {
      return '';
    }
    return monthNames[month - 1];
  }

  /// Formats `'YYYY-MM'` (e.g. `'2026-12'`) into `'ডিসেম্বর ২০২৬'` or `'December 2026'`.
  String formatMonthYear(String yearMonth) {
    final parts = yearMonth.split('-');
    if (parts.length != 2) {
      return yearMonth;
    }
    final year = int.tryParse(parts[0]);
    final month = int.tryParse(parts[1]);
    if (year == null || month == null || month < 1 || month > 12) {
      return yearMonth;
    }
    final localizedYear = PaisaFormatter.toLocalizedDigits(
      parts[0],
      locale,
    );
    return '${monthName(month)} $localizedYear';
  }

  // App / Shell
  String get appTitle => isBengali ? 'ফ্যামিলি ফাইন্যান্স' : 'Family Finance';
  String get navHome => isBengali ? 'হোম' : 'Home';
  String get navTransactions => isBengali ? 'লেনদেন' : 'Transactions';
  String get navAssets => isBengali ? 'সম্পদ' : 'Assets';
  String get navReports => isBengali ? 'রিপোর্ট' : 'Reports';
  String get quickAddLabel => isBengali ? 'দ্রুত এন্ট্রি' : 'Quick Entry';

  // Common actions & states
  String get save => isBengali ? 'সেভ করুন' : 'Save';
  String get cancel => isBengali ? 'বাতিল' : 'Cancel';
  String get confirm => isBengali ? 'নিশ্চিত করুন' : 'Confirm';
  String get edit => isBengali ? 'সংশোধন' : 'Edit';
  String get voidAction => isBengali ? 'বাতিল (Void)' : 'Void';
  String get retry => isBengali ? 'আবার চেষ্টা করুন' : 'Retry';
  String get seeAll => isBengali ? 'সব দেখুন' : 'See all';
  String get loading => isBengali ? 'লোড হচ্ছে...' : 'Loading...';
  String get offlineBanner => isBengali
      ? 'অফলাইন ক্যাশ থেকে সর্বশেষ সংরক্ষিত তথ্য দেখানো হচ্ছে'
      : 'Showing latest cached data offline';
  String get genericError => isBengali
      ? 'কিছু একটা সমস্যা হয়েছে, আবার চেষ্টা করুন'
      : 'Something went wrong, please try again';

  // Auth & Onboarding
  String get loginWelcomeTitle =>
      isBengali ? 'পরিবারের হিসাব, একদম সহজ' : 'Family finances, crystal clear';
  String get loginWelcomeSubtitle => isBengali
      ? 'ডাবল-এন্ট্রি সুরক্ষায় পরিবারের আয়, খরচ, সঞ্চয় ও ঋণের পূর্ণ হিসাব রাখুন'
      : 'Track family income, expenses, savings, and loans with double-entry accuracy';
  String get continueWithGoogle =>
      isBengali ? 'Google দিয়ে লগইন করুন' : 'Continue with Google';
  String get orWithEmail =>
      isBengali ? 'অথবা ইমেইল দিয়ে' : 'Or with email';
  String get emailLabel => isBengali ? 'ইমেইল' : 'Email';
  String get passwordLabel => isBengali ? 'পাসওয়ার্ড' : 'Password';
  String get signIn => isBengali ? 'লগইন করুন' : 'Sign In';
  String get signUp => isBengali ? 'নতুন অ্যাকাউন্ট খুলুন' : 'Create Account';
  String get setupTitle =>
      isBengali ? 'আপনার পরিবার সেটআপ করুন' : 'Set Up Your Family';
  String get createNewFamily =>
      isBengali ? 'নতুন ফ্যামিলি তৈরি করুন' : 'Create New Family';
  String get scanQrToJoin =>
      isBengali ? 'QR স্ক্যান করে যোগ দিন' : 'Scan QR to Join';
  String get familyNameLabel =>
      isBengali ? 'পরিবারের নাম' : 'Family Name';
  String get yourDisplayNameLabel =>
      isBengali ? 'আপনার নাম' : 'Your Display Name';
  String get currencyLabel => isBengali ? 'কারেন্সি' : 'Currency';
  String get manualInviteCodeLabel =>
      isBengali ? 'ম্যানুয়াল ইনভাইট কোড' : 'Manual Invite Code';
  String get enterCodeInstead =>
      isBengali ? 'ক্যামেরা ছাড়া কোড লিখুন' : 'Enter invite code manually';
  String get invalidQrError => isBengali
      ? 'অকার্যকর বা মেয়াদোত্তীর্ণ ইনভাইট QR কোড'
      : 'Invalid or expired invite QR code';
  String get joinFamilyButton =>
      isBengali ? 'পরিবারে যোগ দিন' : 'Join Family';

  // Home / Dashboard
  String greetingForHour(int hour, String name) {
    if (isBengali) {
      final part = hour < 12
          ? 'শুভ সকাল'
          : (hour < 17 ? 'শুভ অপরাহ্ন' : 'শুভ সন্ধ্যা');
      return '$part, $name';
    }
    final part = hour < 12
        ? 'Good morning'
        : (hour < 17 ? 'Good afternoon' : 'Good evening');
    return '$part, $name';
  }

  String get netWorthLabel =>
      isBengali ? 'নিট সম্পদ (Net Worth)' : 'Net Worth';
  String get vsLastMonth =>
      isBengali ? 'গত মাসের চেয়ে' : 'vs last month';
  String get monthlyIncome => isBengali ? 'মাসিক আয়' : 'Income';
  String get monthlyExpense => isBengali ? 'মাসিক খরচ' : 'Expense';
  String get monthlySurplus => isBengali ? 'উদ্বৃত্ত' : 'Surplus';
  String get accountsHeader => isBengali ? 'অ্যাকাউন্টস' : 'Accounts';
  String get spendingOverview =>
      isBengali ? 'খরচের ওভারভিউ' : 'Spending Overview';
  String get thisMonth => isBengali ? 'এই মাস' : 'This Month';
  String get recentTransactions =>
      isBengali ? 'সাম্প্রতিক লেনদেন' : 'Recent Transactions';
  String get noExpensesThisMonth =>
      isBengali ? 'এই মাসে এখনো কোনো খরচ নেই' : 'No expenses recorded this month';
  String get noEntriesYet =>
      isBengali ? 'এখনো কোনো লেনদেন নেই' : 'No transactions yet';

  // Transactions & Quick Entry
  String get filterAll => isBengali ? 'সব' : 'All';
  String get filterIncome => isBengali ? 'আয়' : 'Income';
  String get filterExpense => isBengali ? 'খরচ' : 'Expense';
  String get filterTransfer => isBengali ? 'ট্রান্সফার' : 'Transfer';
  String get today => isBengali ? 'আজ' : 'Today';
  String get yesterday => isBengali ? 'গতকাল' : 'Yesterday';
  String get searchHint =>
      isBengali ? 'বিবরণ বা ক্যাটাগরি খুঁজুন' : 'Search description or category';
  String get loanBorrow => isBengali ? 'ঋণ গ্রহণ' : 'Loan Borrow';
  String get loanRepay => isBengali ? 'কিস্তি পরিশোধ' : 'Loan Repayment';
  String get amountLabel => isBengali ? 'পরিমাণ' : 'Amount';
  String get categoryLabel => isBengali ? 'ক্যাটাগরি' : 'Category';
  String get accountLabel => isBengali ? 'অ্যাকাউন্ট' : 'Account';
  String get fromAccountLabel =>
      isBengali ? 'যে অ্যাকাউন্ট থেকে' : 'From Account';
  String get toAccountLabel => isBengali ? 'যে অ্যাকাউন্টে' : 'To Account';
  String get noteLabel => isBengali ? 'নোট (ঐচ্ছিক)' : 'Note (Optional)';
  String get dateLabel => isBengali ? 'তারিখ' : 'Date';
  String get principalAmountLabel =>
      isBengali ? 'আসল (Principal)' : 'Principal';
  String get interestAmountLabel =>
      isBengali ? 'সুদ (Interest)' : 'Interest';
  String get negativeBalanceWarningTitle =>
      isBengali ? 'ব্যালেন্স মাইনাস সতর্কতা' : 'Negative Balance Warning';
  String get negativeBalanceWarningBody => isBengali
      ? 'এই অ্যাকাউন্টের ব্যালেন্স মাইনাস হয়ে যাবে—চালিয়ে যাবেন?'
      : 'This account balance will go negative. Continue anyway?';
  String get softDuplicateWarningTitle =>
      isBengali ? 'সম্ভাব্য ডুপ্লিকেট এন্ট্রি' : 'Possible Duplicate Entry';
  String get softDuplicateWarningBody => isBengali
      ? 'একই অঙ্ক ও ক্যাটাগরিতে কিছুক্ষণ আগেই একটি লেনদেন হয়েছে—আবার সেভ করবেন?'
      : 'A similar entry with the same amount and category was just recorded. Save anyway?';
  String get transactionDetails =>
      isBengali ? 'লেনদেনের বিস্তারিত' : 'Transaction Details';
  String get voidedLabel => isBengali ? 'বাতিলকৃত' : 'Voided';
  String get attributedToLabel =>
      isBengali ? 'হিসাবকৃত সদস্য' : 'Attributed Member';

  // Assets & Liabilities
  String get assetsAndLiabilitiesTitle =>
      isBengali ? 'সম্পদ ও দায়' : 'Assets & Liabilities';
  String get totalAssetsLabel => isBengali ? 'মোট সম্পদ' : 'Total Assets';
  String get totalLiabilitiesLabel =>
      isBengali ? 'মোট দায়' : 'Total Liabilities';
  String get liquidMoneyGroup => isBengali ? 'তরল অর্থ' : 'Liquid Cash & Bank';
  String get savingsAndFixedGroup =>
      isBengali ? 'সঞ্চয় ও স্থায়ী সম্পদ' : 'Savings & Fixed Assets';
  String get loansAndDebtGroup =>
      isBengali ? 'ঋণ ও দায়' : 'Loans & Credit Cards';
  String get formerMemberTag =>
      isBengali ? '(প্রাক্তন সদস্য)' : '(Former Member)';
  String get jointAccountTag => isBengali ? 'যৌথ' : 'Joint';
  String get addAccountButton =>
      isBengali ? '+ নতুন অ্যাসেট/দায়' : '+ Add Asset/Liability';
  String get updateValueButton =>
      isBengali ? 'মূল্য আপডেট' : 'Update Value';
  String get openingBalanceLabel =>
      isBengali ? 'প্রারম্ভিক ব্যালেন্স' : 'Opening Balance';
  String get newMarketValueLabel =>
      isBengali ? 'নতুন বাজারমূল্য' : 'New Market Value';
  String get archiveAccount => isBengali ? 'আর্কাইভ করুন' : 'Archive';

  // Reports & PDF
  String get monthlyReportTitle =>
      isBengali ? 'মাসিক রিপোর্ট' : 'Monthly Report';
  String get statusOpen => isBengali ? 'চলমান' : 'Open';
  String get statusLocked => isBengali ? 'লকড' : 'Locked';
  String get sixMonthTrendTitle =>
      isBengali ? '৬ মাসের প্রবণতা' : '6-Month Trend';
  String get incomeSourcesTitle =>
      isBengali ? 'আয়ের উৎসসমূহ' : 'Income Sources';
  String get whereSpentTitle =>
      isBengali ? 'কোথায় খরচ হলো' : 'Where Money Was Spent';
  String get whereNotSpentTitle =>
      isBengali ? 'কোথায় খরচ হলো না' : 'Zero-Spend Categories';

  String whereNotSpentTitleForSymbol(String currencySymbol) {
    if (!isBengali) {
      return whereNotSpentTitle;
    }
    final String zeroAmount = PaisaFormatter.format(
      0,
      symbol: currencySymbol,
      locale: locale,
    );
    return '$whereNotSpentTitle ($zeroAmount)';
  }
  String get allCategoriesSpent => isBengali
      ? 'এই মাসে সব সক্রিয় খরচের ক্যাটাগরিতেই ব্যয় হয়েছে'
      : 'All active expense categories had spending this month';
  String get memberSummaryTitle =>
      isBengali ? 'সদস্যভিত্তিক সারসংক্ষেপ' : 'Member Summary';
  String get internalTransferColumn =>
      isBengali ? 'অভ্যন্তরীণ ট্রান্সফার' : 'Internal Transfer';
  String get balanceSheetTitle =>
      isBengali ? 'মাস-শেষের ব্যালেন্স শিট' : 'Month-End Balance Sheet';
  String get balancedBadge => isBengali
      ? 'Assets = Liabilities + Equity ✓ Balanced'
      : 'Assets = Liabilities + Equity ✓ Balanced';
  String get unbalancedBadge => isBengali
      ? 'ব্যালেন্স শিট অসামঞ্জস্যপূর্ণ'
      : 'Balance Sheet Unbalanced';
  String get downloadPdf => isBengali ? 'PDF ডাউনলোড' : 'Download PDF';
  String get sharePdf => isBengali ? 'শেয়ার' : 'Share';

  // Settings & Admin
  String get settingsTitle =>
      isBengali ? 'ফ্যামিলি ও সেটিংস' : 'Family & Settings';
  String get roleHeadBadge => isBengali ? 'প্রধান (HEAD)' : 'HEAD';
  String get roleMemberBadge => isBengali ? 'সদস্য (MEMBER)' : 'MEMBER';
  String get statsMembers => isBengali ? 'সদস্য' : 'Members';
  String get statsAccounts => isBengali ? 'অ্যাকাউন্ট' : 'Accounts';
  String get statsMonthEntries => isBengali ? 'চলতি এন্ট্রি' : 'Entries';
  String get showQrInvite =>
      isBengali ? 'QR কোড দেখান (সদস্য যোগ)' : 'Show QR Invite';
  String get inviteExpiresIn =>
      isBengali ? 'মেয়াদ বাকি' : 'Expires in';
  String get revokeAndRegenerate =>
      isBengali ? 'বাতিল ও নতুন তৈরি' : 'Revoke & Regenerate';
  String get membersListTitle =>
      isBengali ? 'সদস্য তালিকা' : 'Family Members';
  String get removeMember => isBengali ? 'সদস্য সরান' : 'Remove Member';
  String get categoryManagerTitle =>
      isBengali ? 'ক্যাটাগরি ম্যানেজমেন্ট' : 'Category Management';
  String get monthLockTitle =>
      isBengali ? 'মাস লক / আনলক' : 'Month Lock / Unlock';
  String get languageSettingTitle => isBengali ? 'ভাষা' : 'Language';
  String get bengaliLabel => 'বাংলা';
  String get englishLabel => 'English';
  String get familyCurrencyTitle =>
      isBengali ? 'ফ্যামিলির নাম ও কারেন্সি' : 'Family Name & Currency';
  String get logout => isBengali ? 'লগ আউট' : 'Sign Out';

  // Daily Cash Reconciliation
  String get reconcileCashTitle =>
      isBengali ? 'দৈনিক ক্যাশ মিলানো' : 'Daily Cash Reconciliation';
  String get reconcileQuickAction =>
      isBengali ? 'ক্যাশ মিলানো' : 'Cash Check';
  String get reconcileStep1Title =>
      isBengali ? '১ · অ্যাকাউন্ট, তারিখ ও ক্যাশ হিসাব' : '1 · Account, Date & Cash Count';
  String get reconcileSelectAccount =>
      isBengali ? 'তরল অ্যাকাউন্ট নির্বাচন করুন' : 'Liquid Account';
  String get reconcileLedgerBalanceHint =>
      isBengali ? 'বর্তমান লেজার ব্যালেন্স' : 'Current ledger balance';
  String get reconcileOpeningBalance =>
      isBengali ? 'শুরুর ক্যাশ' : 'Opening Cash';
  String get reconcileClosingBalance =>
      isBengali ? 'শেষের ক্যাশ' : 'Closing Cash';
  String get reconcileInvalidAmount => isBengali
      ? 'সঠিক অঙ্ক লিখুন (ঋণাত্মক নয়)'
      : 'Enter a valid non-negative amount';
  String get reconcileLockedDateWarning => isBengali
      ? 'নির্বাচিত তারিখটি লক করা মাসের মধ্যে পড়েছে। আনলকড তারিখ বেছে নিন।'
      : 'Selected date falls inside a locked month. Choose an unlocked date.';
  String get reconcileNoLiquidAccounts => isBengali
      ? 'অনুমোদিত কোনো ক্যাশ, ব্যাংক বা এমএফএস অ্যাকাউন্ট পাওয়া যায়নি।'
      : 'No permitted liquid cash, bank, or MFS accounts found.';
  String get reconcilePartialSaveLockHint => isBengali
      ? 'বাকি এন্ট্রি সেভ করার সময় অ্যাকাউন্ট, তারিখ ও ব্যালেন্স পরিবর্তন করা যাবে না।'
      : 'Account, date, and balances are locked while retrying remaining entries.';
  String reconcileExistingEntriesNotice(
    int count,
    String accountName,
    AppLocale targetLocale,
  ) {
    final String countDigits =
        PaisaFormatter.toLocalizedDigits(count.toString(), targetLocale);
    if (isBengali) {
      return 'এই তারিখে $accountName-এ ইতিমধ্যে $countDigitsটি এন্ট্রি আছে — শুধু বাদ পড়া এন্ট্রি যোগ করুন।';
    }
    final String noun = count == 1 ? 'entry' : 'entries';
    return '$countDigits $noun already posted for $accountName on this date — only add missing items.';
  }

  String get reconcileStep2Title =>
      isBengali ? '২ · তাৎক্ষণিক হিসাবের অবস্থা' : '2 · Live Reconciliation Status';
  String get reconcileExpectedMovement =>
      isBengali ? 'প্রত্যাশিত নিট পরিবর্তন' : 'Expected Net Movement';
  String get reconcileAddedIncome =>
      isBengali ? 'যোগকৃত আয়' : 'Added Income';
  String get reconcileAddedExpense =>
      isBengali ? 'যোগকৃত খরচ' : 'Added Expense';
  String get reconcileCalculatedClosing =>
      isBengali ? 'হিসাবকৃত শেষের ক্যাশ' : 'Calculated Closing';
  String get reconcileActualClosing =>
      isBengali ? 'বাস্তব শেষের ক্যাশ' : 'Actual Closing';
  String get reconcileRemainingLabel =>
      isBengali ? 'বাকি অমিল পার্থক্য' : 'Remaining Unreconciled Difference';
  String get reconcileEnterBalancesHint => isBengali
      ? 'হিসাব দেখতে শুরুর ও শেষের ব্যালেন্স দিন'
      : 'Enter opening & closing cash balances';
  String get reconcileBalancedBadge =>
      isBengali ? '✓ ব্যালেন্সড / মিল সম্পন্ন' : '✓ Balanced / Reconciled';
  String get reconcileAlreadyBalancedMessage => isBengali
      ? 'ইতিমধ্যেই ব্যালেন্সড — পোস্ট করার কিছু নেই'
      : 'Already Balanced — Nothing to post';
  String reconcileShortageBadge(String formattedAmount) => isBengali
      ? 'অমিল ঘাটতি: $formattedAmount — বাদ পড়া খরচ যোগ করুন বা অঙ্ক ঠিক করুন'
      : 'Unreconciled shortage: $formattedAmount — add missing expenses or adjust';
  String reconcileSurplusBadge(String formattedAmount) => isBengali
      ? 'অতিরিক্ত উদ্বৃত্ত: $formattedAmount — বাদ পড়া আয় যোগ করুন বা অঙ্ক ঠিক করুন'
      : 'Unreconciled excess: $formattedAmount — add missing income or adjust';

  String get reconcileStep3Title =>
      isBengali ? '৩ · বাদ পড়া লেনদেন' : '3 · Missing Transactions';
  String get reconcileAddExpense =>
      isBengali ? '+ খরচ যোগ করুন' : '+ Add Expense';
  String get reconcileAddIncome =>
      isBengali ? '+ আয় যোগ করুন' : '+ Add Income';
  String get reconcileNoItemsYet => isBengali
      ? 'এখনো কোনো বাদ পড়া এন্ট্রি যোগ করা হয়নি। পার্থক্য মেলাতে খরচ বা আয় যোগ করুন।'
      : 'No missing entries added yet. Add expenses or income to reconcile the difference.';
  String get reconcileAddExpenseTitle =>
      isBengali ? 'বাদ পড়া খরচ যোগ করুন' : 'Add Missing Expense';
  String get reconcileEditExpenseTitle =>
      isBengali ? 'বাদ পড়া খরচ সংশোধন' : 'Edit Missing Expense';
  String get reconcileAddIncomeTitle =>
      isBengali ? 'বাদ পড়া আয় যোগ করুন' : 'Add Missing Income';
  String get reconcileEditIncomeTitle =>
      isBengali ? 'বাদ পড়া আয় সংশোধন' : 'Edit Missing Income';
  String reconcileFillRemaining(String formattedAmount) => isBengali
      ? 'বাকি অঙ্ক বসিয়ে দিন ($formattedAmount)'
      : 'Fill Remaining ($formattedAmount)';
  String get reconcileSelectCategoryError => isBengali
      ? 'অনুগ্রহ করে একটি ক্যাটাগরি নির্বাচন করুন'
      : 'Please select a category';
  String get reconcilePositiveAmountError => isBengali
      ? 'অনুগ্রহ করে সঠিক ধনাত্মক অঙ্ক লিখুন'
      : 'Please enter a valid positive amount';
  String get reconcilePostedTag => isBengali ? 'পোস্ট হয়েছে ✓' : 'Posted ✓';

  String get reconcileReviewAndSave =>
      isBengali ? 'পর্যালোচনা ও সেভ করুন' : 'Review & Save Reconciliation';
  String get reconcileSummaryTitle =>
      isBengali ? 'রিকনসিলিয়েশন সারসংক্ষেপ' : 'Reconciliation Summary';
  String get reconcileSummarySubtitle => isBengali
      ? 'ফ্যামিলি লেজারে পোস্ট করার আগে সব এন্ট্রি যাচাই করুন।'
      : 'Review all entries before posting to the family ledger.';
  String reconcileEntriesCountLabel(int count, AppLocale targetLocale) {
    final String countDigits =
        PaisaFormatter.toLocalizedDigits(count.toString(), targetLocale);
    if (isBengali) {
      return 'পোস্ট হবে $countDigitsটি এন্ট্রি';
    }
    final String noun = count == 1 ? 'Entry' : 'Entries';
    return '$countDigits $noun to Post';
  }

  String get reconcileConfirmAndSaveAll =>
      isBengali ? 'সবগুলো নিশ্চিত ও সেভ করুন' : 'Confirm & Save All';
  String reconcilePartialFailureHint(
    int postedCount,
    int totalCount,
    AppLocale targetLocale,
  ) {
    final String postedStr =
        PaisaFormatter.toLocalizedDigits(postedCount.toString(), targetLocale);
    final String totalStr =
        PaisaFormatter.toLocalizedDigits(totalCount.toString(), targetLocale);
    if (isBengali) {
      return '$totalStrটির মধ্যে $postedStrটি এন্ট্রি সেভ হয়েছে। ডুপ্লিকেট ছাড়া বাকিগুলো সেভ করতে আবার চেষ্টা করুন।';
    }
    return '$postedStr of $totalStr entries were saved. Tap Confirm & Save All to retry the remaining entries without duplicates.';
  }

  String reconcileSaveSuccess(int count, AppLocale targetLocale) {
    final String countDigits =
        PaisaFormatter.toLocalizedDigits(count.toString(), targetLocale);
    if (isBengali) {
      return 'ক্যাশ মিলানো সেভ হয়েছে — $countDigitsটি এন্ট্রি যুক্ত হয়েছে';
    }
    final String noun = count == 1 ? 'entry' : 'entries';
    return 'Reconciliation saved — $countDigits $noun posted';
  }

  // Account Filter & Bank Statement
  String get allAccounts => isBengali ? 'সব অ্যাকাউন্ট' : 'All Accounts';
  String get fullStatement => isBengali ? 'পূর্ণ স্টেটমেন্ট' : 'Full Statement';
  String get accountStatementTitle =>
      isBengali ? 'অ্যাকাউন্ট স্টেটমেন্ট' : 'Account Statement';
  String get closingBalanceLabel =>
      isBengali ? 'শেষের ব্যালেন্স' : 'Closing Balance';
  String get statementTotalIn => isBengali ? 'মোট জমা' : 'Total In';
  String get statementTotalOut => isBengali ? 'মোট বের হওয়া' : 'Total Out';
  String get statementTotalCharges => isBengali ? 'মোট চার্জ/বকেয়া' : 'Charges';
  String get statementTotalPaid => isBengali ? 'মোট পরিশোধ' : 'Paid';
  String get runningBalancePrefix => isBengali ? 'ব্যালেন্স:' : 'Bal:';
  String get customDateRange => isBengali ? 'কাস্টম তারিখ' : 'Custom Range';
  String get resetToMonth => isBengali ? 'মাসিক ভিউ' : 'Monthly View';
  String get exportStatementPdf =>
      isBengali ? 'স্টেটমেন্ট PDF' : 'Statement PDF';
  String get noAccountTransactions => isBengali
      ? 'এই সময়ে এই অ্যাকাউন্টে কোনো লেনদেন নেই।'
      : 'No transactions for this account in this period.';
  String get splitTagLabel => isBengali ? 'স্প্লিট' : 'Split';
}
