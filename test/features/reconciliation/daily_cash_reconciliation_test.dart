import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:family_finance/app.dart';
import 'package:family_finance/core/cache/local_cache_service.dart';
import 'package:family_finance/core/l10n/app_strings.dart';
import 'package:family_finance/core/models/accounting_models.dart';
import 'package:family_finance/core/supabase/supabase_client_provider.dart';
import 'package:family_finance/core/theme/app_theme.dart';
import 'package:family_finance/features/auth/auth_repository.dart';
import 'package:family_finance/features/dashboard/dashboard_provider.dart';
import 'package:family_finance/features/onboarding/onboarding_repository.dart';
import 'package:family_finance/features/reconciliation/daily_cash_reconciliation_screen.dart';
import 'package:family_finance/features/reconciliation/reconciliation_logic.dart';
import 'package:family_finance/features/transactions/transactions_repository.dart';
import 'package:family_finance/features/transactions/transactions_screen.dart';

class _FakeAuthRepository implements AuthRepository {
  _FakeAuthRepository(this._user);

  final AuthUserSnapshot? _user;

  @override
  Stream<AuthUserSnapshot?> authStateChanges() =>
      Stream<AuthUserSnapshot?>.value(_user);

  @override
  AuthUserSnapshot? get currentUser => _user;

  @override
  Future<void> signInWithEmail(String email, String password) async {}

  @override
  Future<void> signInWithGoogle() async {}

  @override
  Future<void> signOut() async {}

  @override
  Future<void> signUpWithEmail(
    String email,
    String password, {
    String? displayName,
  }) async {}
}

class _FakeOnboardingRepository implements OnboardingRepository {
  _FakeOnboardingRepository(this._context);

  final ActiveFamilyContext? _context;

  @override
  Future<String> createFamily({
    required String familyName,
    required String displayName,
    String currencyCode = 'BDT',
    String currencySymbol = '৳',
  }) async =>
      'fam-1';

  @override
  Future<ActiveFamilyContext?> fetchActiveFamilyContext(String userId) async =>
      _context;

  @override
  Future<String> joinFamilyByToken({
    required String token,
    required String displayName,
  }) async =>
      'fam-1';
}

class _FakeDashboardRepository implements DashboardRepository {
  _FakeDashboardRepository(this._summary);

  final DashboardSummary _summary;
  int fetchCount = 0;

  @override
  Future<DashboardSummary> fetchDashboardSummary({
    required String familyId,
    required String yearMonth,
  }) async {
    fetchCount++;
    return _summary;
  }
}

class _FakeTransactionsRepository implements TransactionsRepository {
  _FakeTransactionsRepository({
    required this.metadata,
    List<JournalEntrySummary>? entries,
    this.onPostTransaction,
  }) : _entries = entries ?? <JournalEntrySummary>[];

  final FamilyLedgerMetadata metadata;
  final List<JournalEntrySummary> _entries;
  final Future<String> Function(PostTransactionRequest request, int callIndex)?
      onPostTransaction;
  final List<PostTransactionRequest> postedRequests = <PostTransactionRequest>[];

  @override
  Future<FamilyLedgerMetadata> fetchLedgerMetadata(String familyId) async =>
      metadata;

  @override
  Future<List<JournalEntrySummary>> listTransactions(
    String familyId,
    TransactionFilter filter,
  ) async =>
      _entries;

  @override
  Future<String> postTransaction(PostTransactionRequest request) async {
    postedRequests.add(request);
    final int callIndex = postedRequests.length;
    if (onPostTransaction != null) {
      return onPostTransaction!(request, callIndex);
    }
    return 'je-posted-$callIndex';
  }

  @override
  Future<String> voidOrReplaceTransaction({
    required String entryId,
    String? newClientTxId,
    PostTransactionRequest? replacement,
  }) async =>
      'je-voided-1';
}

const Family _family = Family(
  id: 'fam-1',
  name: 'Rahman Family',
  currencyCode: 'BDT',
  currencySymbol: '৳',
);

const FamilyMember _headMember = FamilyMember(
  id: 'mem-head',
  familyId: 'fam-1',
  userId: 'user-head',
  displayName: 'Rokib',
  role: MemberRole.head,
);

const FamilyMember _regularMember = FamilyMember(
  id: 'mem-1',
  familyId: 'fam-1',
  userId: 'user-1',
  displayName: 'Nadia',
  role: MemberRole.member,
);

List<FamilyAccount> _sampleAccounts() => const <FamilyAccount>[
      FamilyAccount(
        id: 'acc-head-cash',
        name: 'Cash - Rokib',
        accountType: AccountType.asset,
        subtype: AccountSubtype.cash,
        ownerMemberId: 'mem-head',
        ownerDisplayName: 'Rokib',
        balancePaisa: 100000,
      ),
      FamilyAccount(
        id: 'acc-mem1-cash',
        name: 'Cash - Nadia',
        accountType: AccountType.asset,
        subtype: AccountSubtype.cash,
        ownerMemberId: 'mem-1',
        ownerDisplayName: 'Nadia',
        balancePaisa: 50000,
      ),
      FamilyAccount(
        id: 'acc-joint-bank',
        name: 'Joint Bank',
        accountType: AccountType.asset,
        subtype: AccountSubtype.bank,
        ownerMemberId: null,
        balancePaisa: 300000,
      ),
      FamilyAccount(
        id: 'acc-dps',
        name: 'Sonali DPS',
        accountType: AccountType.asset,
        subtype: AccountSubtype.savings,
        balancePaisa: 500000,
      ),
      FamilyAccount(
        id: 'acc-loan',
        name: 'Home Loan',
        accountType: AccountType.liability,
        subtype: AccountSubtype.loan,
        balancePaisa: 200000,
      ),
      FamilyAccount(
        id: 'cat-exp-grocery',
        name: 'কাঁচাবাজার',
        accountType: AccountType.expense,
        subtype: AccountSubtype.category,
        categoryGroup: 'খাবার ও বাজার খরচ',
      ),
      FamilyAccount(
        id: 'cat-exp-transport',
        name: 'দৈনন্দিন যাতায়াত',
        accountType: AccountType.expense,
        subtype: AccountSubtype.category,
        categoryGroup: 'যাতায়াত ও যানবাহন',
      ),
      FamilyAccount(
        id: 'cat-inc-salary',
        name: 'মূল মাসিক বেতন',
        accountType: AccountType.income,
        subtype: AccountSubtype.category,
        categoryGroup: 'চাকরি ও বেতনভিত্তিক আয়',
      ),
      FamilyAccount(
        id: 'cat-inc-refund',
        name: 'ক্যাশব্যাক',
        accountType: AccountType.income,
        subtype: AccountSubtype.category,
        categoryGroup: 'রিফান্ড ও বিবিধ আয়',
      ),
    ];

DashboardSummary _sampleDashboardSummary() {
  final DateTime now = DateTime.now();
  final String ym =
      '${now.year.toString().padLeft(4, '0')}-${now.month.toString().padLeft(2, '0')}';
  return DashboardSummary(
    yearMonth: ym,
    totalAssetsPaisa: 950000,
    totalLiabilitiesPaisa: 200000,
    netWorthPaisa: 750000,
    prevMonthNetWorthPaisa: 700000,
    monthIncomePaisa: 500000,
    monthExpensePaisa: 120000,
    monthSurplusPaisa: 380000,
    accounts: _sampleAccounts(),
    spendingByCategory: const <CategoryAmount>[
      CategoryAmount(
        accountId: 'cat-exp-grocery',
        name: 'কাঁচাবাজার',
        amountPaisa: 120000,
      ),
    ],
    recentEntries: const <JournalEntrySummary>[],
  );
}

Future<LocalCacheService> _createCache({String localeCode = 'en'}) async {
  SharedPreferences.setMockInitialValues(<String, Object>{
    'app_locale': localeCode,
  });
  final SharedPreferences prefs = await SharedPreferences.getInstance();
  return LocalCacheService(prefs);
}

Widget _wrapScreen({
  Key? key,
  required LocalCacheService cache,
  required FamilyMember activeMember,
  required TransactionsRepository txRepo,
  DashboardRepository? dashboardRepo,
  required Widget child,
}) {
  return ProviderScope(
    key: key,
    overrides: [
      localCacheServiceProvider.overrideWithValue(cache),
      authRepositoryProvider.overrideWithValue(
        _FakeAuthRepository(
          AuthUserSnapshot(
            id: activeMember.userId,
            email: '${activeMember.id}@example.com',
            displayName: activeMember.displayName,
          ),
        ),
      ),
      onboardingRepositoryProvider.overrideWithValue(
        _FakeOnboardingRepository(
          ActiveFamilyContext(family: _family, member: activeMember),
        ),
      ),
      transactionsRepositoryProvider.overrideWithValue(txRepo),
      dashboardRepositoryProvider.overrideWithValue(
        dashboardRepo ?? _FakeDashboardRepository(_sampleDashboardSummary()),
      ),
    ],
    child: MaterialApp(
      theme: AppTheme.lightTheme(),
      home: child,
    ),
  );
}

Future<void> _addItemViaSheet(
  WidgetTester tester, {
  required bool isIncome,
  required String categoryGroupName,
  required String categoryName,
  String? amountText,
  bool tapFillRemaining = false,
  String? noteText,
}) async {
  final Finder addBtn = find.byKey(
    Key(isIncome ? 'reconcile_add_income_btn' : 'reconcile_add_expense_btn'),
  );
  await tester.ensureVisible(addBtn);
  await tester.tap(addBtn);
  await tester.pumpAndSettle();

  await tester.tap(find.byKey(const Key('reconcile_item_category_selector')));
  await tester.pumpAndSettle();

  // Search directly in grouped category picker for deterministic selection.
  await tester.enterText(
    find.byKey(const Key('category_picker_search')),
    categoryName,
  );
  await tester.pumpAndSettle();
  await tester.tap(find.text(categoryName).last);
  await tester.pumpAndSettle();

  if (tapFillRemaining) {
    await tester.tap(find.byKey(const Key('reconcile_fill_remaining_btn')));
    await tester.pumpAndSettle();
  } else if (amountText != null) {
    await tester.enterText(
      find.byKey(const Key('reconcile_item_amount_input')),
      amountText,
    );
    await tester.pumpAndSettle();
  }

  if (noteText != null && noteText.isNotEmpty) {
    await tester.enterText(
      find.byKey(const Key('reconcile_item_note_input')),
      noteText,
    );
    await tester.pumpAndSettle();
  }

  await tester.ensureVisible(find.byKey(const Key('reconcile_item_save_btn')));
  await tester.tap(find.byKey(const Key('reconcile_item_save_btn')));
  await tester.pumpAndSettle();
}

void main() {
  group('Daily Cash Reconciliation pure logic & request builder', () {
    test(
      'computes reconciliation steps accurately: opening=1000, closing=600 -> -400 -> exp 250 -> -150 -> inc 100 -> -250 -> exp 250 -> 0',
      () {
        final List<ReconciliationDraftItem> items = <ReconciliationDraftItem>[];

        ReconciliationCalculation calc = computeReconciliation(
          openingPaisa: 1000,
          closingPaisa: 600,
          items: items,
        );
        expect(calc.expectedNetMovementPaisa, -400);
        expect(calc.calculatedClosingPaisa, 1000);
        expect(calc.remainingDifferencePaisa, -400);
        expect(calc.isReconciled, isFalse);
        expect(calc.hasUnexplainedShortage, isTrue);
        expect(calc.hasUnexplainedSurplus, isFalse);

        items.add(
          const ReconciliationDraftItem(
            clientTxId: 'uuid-1',
            txKind: TxKind.expense,
            categoryAccountId: 'cat-exp-grocery',
            categoryName: 'কাঁচাবাজার',
            amountPaisa: 250,
            description: 'Vegetables',
          ),
        );
        calc = computeReconciliation(
          openingPaisa: 1000,
          closingPaisa: 600,
          items: items,
        );
        expect(calc.totalAddedExpensePaisa, 250);
        expect(calc.calculatedClosingPaisa, 750);
        expect(calc.remainingDifferencePaisa, -150);
        expect(calc.isReconciled, isFalse);

        items.add(
          const ReconciliationDraftItem(
            clientTxId: 'uuid-2',
            txKind: TxKind.income,
            categoryAccountId: 'cat-inc-refund',
            categoryName: 'ক্যাশব্যাক',
            amountPaisa: 100,
            description: 'Cashback',
          ),
        );
        calc = computeReconciliation(
          openingPaisa: 1000,
          closingPaisa: 600,
          items: items,
        );
        expect(calc.totalAddedIncomePaisa, 100);
        expect(calc.totalAddedExpensePaisa, 250);
        expect(calc.calculatedClosingPaisa, 850);
        expect(calc.remainingDifferencePaisa, -250);
        expect(calc.isReconciled, isFalse);

        items.add(
          const ReconciliationDraftItem(
            clientTxId: 'uuid-3',
            txKind: TxKind.expense,
            categoryAccountId: 'cat-exp-transport',
            categoryName: 'দৈনন্দিন যাতায়াত',
            amountPaisa: 250,
            description: 'Rickshaw',
          ),
        );
        calc = computeReconciliation(
          openingPaisa: 1000,
          closingPaisa: 600,
          items: items,
        );
        expect(calc.totalAddedIncomePaisa, 100);
        expect(calc.totalAddedExpensePaisa, 500);
        expect(calc.calculatedClosingPaisa, 600);
        expect(calc.remainingDifferencePaisa, 0);
        expect(calc.isReconciled, isTrue);
        expect(calc.hasUnexplainedShortage, isFalse);
        expect(calc.hasUnexplainedSurplus, isFalse);
      },
    );

    test(
      'buildReconciliationPostRequest routes expense (credit cash / debit expense) and income (debit cash / credit income)',
      () {
        final DateTime entryDate = DateTime(2026, 12, 5, 18, 45);
        const ReconciliationDraftItem expenseItem = ReconciliationDraftItem(
          clientTxId: 'tx-exp-1',
          txKind: TxKind.expense,
          categoryAccountId: 'cat-exp-grocery',
          categoryName: 'কাঁচাবাজার',
          amountPaisa: 25000,
          description: '  Bazar  ',
        );
        final PostTransactionRequest expReq = buildReconciliationPostRequest(
          familyId: 'fam-1',
          entryDate: entryDate,
          cashAccountId: 'acc-head-cash',
          item: expenseItem,
          attributedMemberId: 'mem-head',
        );
        expect(expReq.txKind, TxKind.expense);
        expect(expReq.clientTxId, 'tx-exp-1');
        expect(expReq.fromAccountId, 'acc-head-cash'); // credits cash
        expect(expReq.toAccountId, 'cat-exp-grocery'); // debits expense
        expect(expReq.amountPaisa, 25000);
        expect(expReq.description, 'Bazar');
        expect(expReq.entryDate, DateTime(2026, 12, 5));
        expect(expReq.attributedMemberId, 'mem-head');

        const ReconciliationDraftItem incomeItem = ReconciliationDraftItem(
          clientTxId: 'tx-inc-1',
          txKind: TxKind.income,
          categoryAccountId: 'cat-inc-refund',
          categoryName: 'ক্যাশব্যাক',
          amountPaisa: 10000,
          description: 'Cash refund',
        );
        final PostTransactionRequest incReq = buildReconciliationPostRequest(
          familyId: 'fam-1',
          entryDate: entryDate,
          cashAccountId: 'acc-head-cash',
          item: incomeItem,
          attributedMemberId: 'mem-head',
        );
        expect(incReq.txKind, TxKind.income);
        expect(incReq.clientTxId, 'tx-inc-1');
        expect(incReq.fromAccountId, 'cat-inc-refund'); // credits income
        expect(incReq.toAccountId, 'acc-head-cash'); // debits cash
        expect(incReq.amountPaisa, 10000);
        expect(incReq.description, 'Cash refund');
      },
    );

    test(
      'account filtering restricts to liquid asset accounts and blocks locked dates / already-balanced empty batches',
      () {
        final List<FamilyAccount> all = _sampleAccounts();
        final List<FamilyAccount> memberLiquid =
            filterReconcilableCashAccounts(all, _regularMember);
        expect(
          memberLiquid.map((FamilyAccount a) => a.id),
          equals(<String>['acc-mem1-cash', 'acc-joint-bank']),
        );
        expect(
          pickDefaultCashAccount(memberLiquid, _regularMember)?.id,
          'acc-mem1-cash',
        );

        final List<FamilyAccount> headLiquid =
            filterReconcilableCashAccounts(all, _headMember);
        expect(
          headLiquid.map((FamilyAccount a) => a.id),
          equals(<String>['acc-head-cash', 'acc-mem1-cash', 'acc-joint-bank']),
        );
        expect(
          pickDefaultCashAccount(headLiquid, _headMember)?.id,
          'acc-head-cash',
        );

        expect(
          isAlreadyBalancedWithNoEntries(
            openingPaisa: 50000,
            closingPaisa: 50000,
            items: const <ReconciliationDraftItem>[],
          ),
          isTrue,
        );
        expect(
          canSubmitReconciliation(
            selectedCashAccount: headLiquid.first,
            openingPaisa: 50000,
            closingPaisa: 50000,
            items: const <ReconciliationDraftItem>[],
            isDateLocked: false,
          ),
          isFalse,
        );
        expect(
          isReconciliationDateLocked(
            DateTime(2026, 11, 30),
            DateTime(2026, 11, 30),
          ),
          isTrue,
        );
        expect(
          isReconciliationDateLocked(
            DateTime(2026, 12, 1),
            DateTime(2026, 11, 30),
          ),
          isFalse,
        );
      },
    );
  });

  group('DailyCashReconciliationScreen widget & flow tests', () {
    testWidgets(
      'Review & Save stays disabled until remaining difference reaches 0 and blocks posting when opening == closing with 0 entries',
      (WidgetTester tester) async {
        final LocalCacheService cache = await _createCache(localeCode: 'en');
        final _FakeTransactionsRepository txRepo = _FakeTransactionsRepository(
          metadata: FamilyLedgerMetadata(
            accounts: _sampleAccounts(),
            members: const <FamilyMember>[_headMember, _regularMember],
            maxLockedMonthEnd: null,
          ),
        );

        await tester.pumpWidget(
          _wrapScreen(
            cache: cache,
            activeMember: _headMember,
            txRepo: txRepo,
            child: const DailyCashReconciliationScreen(),
          ),
        );
        await tester.pumpAndSettle();

        FilledButton reviewBtn() => tester.widget<FilledButton>(
              find.byKey(const Key('reconcile_review_btn')),
            );

        expect(reviewBtn().onPressed, isNull);

        // Opening == Closing with 0 entries shows clean "Already Balanced — Nothing to post"
        await tester.enterText(
          find.byKey(const Key('reconcile_opening_input')),
          '1000',
        );
        await tester.enterText(
          find.byKey(const Key('reconcile_closing_input')),
          '1000',
        );
        await tester.pumpAndSettle();

        expect(
          find.text(AppStrings.of(AppLocale.en).reconcileAlreadyBalancedMessage),
          findsWidgets,
        );
        expect(reviewBtn().onPressed, isNull);

        // Change closing to 600 -> shortage of -400 -> button disabled
        await tester.enterText(
          find.byKey(const Key('reconcile_closing_input')),
          '600',
        );
        await tester.pumpAndSettle();

        expect(
          find.descendant(
            of: find.byKey(const Key('reconcile_remaining_badge')),
            matching: find.text('-৳400'),
          ),
          findsOneWidget,
        );
        expect(reviewBtn().onPressed, isNull);

        // Add partial expense 250 -> remaining -150 -> button still disabled
        await _addItemViaSheet(
          tester,
          isIncome: false,
          categoryGroupName: 'খাবার ও বাজার খরচ',
          categoryName: 'কাঁচাবাজার',
          amountText: '250',
          noteText: 'Fresh veggies',
        );

        expect(
          find.descendant(
            of: find.byKey(const Key('reconcile_remaining_badge')),
            matching: find.text('-৳150'),
          ),
          findsOneWidget,
        );
        expect(reviewBtn().onPressed, isNull);

        // Add remaining expense 150 using Fill Remaining helper -> remaining 0 -> button ENABLES!
        await _addItemViaSheet(
          tester,
          isIncome: false,
          categoryGroupName: 'যাতায়াত ও যানবাহন',
          categoryName: 'দৈনন্দিন যাতায়াত',
          tapFillRemaining: true,
          noteText: 'Bus fare',
        );

        expect(
          find.text(AppStrings.of(AppLocale.en).reconcileBalancedBadge),
          findsOneWidget,
        );
        expect(reviewBtn().onPressed, isNotNull);
        expect(txRepo.postedRequests, isEmpty);
      },
    );

    testWidgets(
      'Confirmation summary sheet displays opening, total income, total expense, actual closing, and all entries before posting',
      (WidgetTester tester) async {
        final LocalCacheService cache = await _createCache(localeCode: 'en');
        final _FakeTransactionsRepository txRepo = _FakeTransactionsRepository(
          metadata: FamilyLedgerMetadata(
            accounts: _sampleAccounts(),
            members: const <FamilyMember>[_headMember, _regularMember],
            maxLockedMonthEnd: null,
          ),
        );

        await tester.pumpWidget(
          _wrapScreen(
            cache: cache,
            activeMember: _headMember,
            txRepo: txRepo,
            child: const DailyCashReconciliationScreen(),
          ),
        );
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('reconcile_opening_input')),
          '1000',
        );
        await tester.enterText(
          find.byKey(const Key('reconcile_closing_input')),
          '750',
        );
        await tester.pumpAndSettle();

        await _addItemViaSheet(
          tester,
          isIncome: true,
          categoryGroupName: 'রিফান্ড ও বিবিধ আয়',
          categoryName: 'ক্যাশব্যাক',
          amountText: '150',
          noteText: 'Refund',
        );
        await _addItemViaSheet(
          tester,
          isIncome: false,
          categoryGroupName: 'খাবার ও বাজার খরচ',
          categoryName: 'কাঁচাবাজার',
          amountText: '400',
          noteText: 'Dinner groceries',
        );

        await tester.tap(find.byKey(const Key('reconcile_review_btn')));
        await tester.pumpAndSettle();

        expect(
          find.text(AppStrings.of(AppLocale.en).reconcileSummaryTitle),
          findsOneWidget,
        );
        expect(find.text('Cash - Rokib'), findsWidgets);
        expect(find.text('৳1,000'), findsWidgets);
        expect(find.text('+৳150'), findsWidgets);
        expect(find.text('-৳400'), findsWidgets);
        expect(find.text('৳750 = ৳750 ✓'), findsOneWidget);
        expect(find.text('ক্যাশব্যাক'), findsWidgets);
        expect(find.text('কাঁচাবাজার'), findsWidgets);
        expect(find.text('Refund'), findsWidgets);
        expect(find.text('Dinner groceries'), findsWidgets);
        expect(txRepo.postedRequests, isEmpty);

        await tester.tap(find.byKey(const Key('reconcile_confirm_save_btn')));
        await tester.pumpAndSettle();

        expect(txRepo.postedRequests, hasLength(2));
        expect(txRepo.postedRequests[0].txKind, TxKind.income);
        expect(txRepo.postedRequests[0].fromAccountId, 'cat-inc-refund');
        expect(txRepo.postedRequests[0].toAccountId, 'acc-head-cash');
        expect(txRepo.postedRequests[0].amountPaisa, 15000);

        expect(txRepo.postedRequests[1].txKind, TxKind.expense);
        expect(txRepo.postedRequests[1].fromAccountId, 'acc-head-cash');
        expect(txRepo.postedRequests[1].toAccountId, 'cat-exp-grocery');
        expect(txRepo.postedRequests[1].amountPaisa, 40000);
      },
    );

    testWidgets(
      'Retrying after failure on item 2 of 2 skips item 1 (zero duplicates) and disables button while saving',
      (WidgetTester tester) async {
        final LocalCacheService cache = await _createCache(localeCode: 'en');
        final Completer<String> retryCompleter = Completer<String>();
        final _FakeTransactionsRepository txRepo = _FakeTransactionsRepository(
          metadata: FamilyLedgerMetadata(
            accounts: _sampleAccounts(),
            members: const <FamilyMember>[_headMember],
            maxLockedMonthEnd: null,
          ),
          onPostTransaction: (PostTransactionRequest req, int callIndex) async {
            if (callIndex == 1) {
              return 'je-1';
            }
            if (callIndex == 2) {
              throw Exception('Transient network failure');
            }
            return retryCompleter.future;
          },
        );

        await tester.pumpWidget(
          _wrapScreen(
            cache: cache,
            activeMember: _headMember,
            txRepo: txRepo,
            child: const DailyCashReconciliationScreen(),
          ),
        );
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('reconcile_opening_input')),
          '500',
        );
        await tester.enterText(
          find.byKey(const Key('reconcile_closing_input')),
          '150',
        );
        await tester.pumpAndSettle();

        await _addItemViaSheet(
          tester,
          isIncome: false,
          categoryGroupName: 'খাবার ও বাজার খরচ',
          categoryName: 'কাঁচাবাজার',
          amountText: '200',
          noteText: 'Item 1',
        );
        await _addItemViaSheet(
          tester,
          isIncome: false,
          categoryGroupName: 'যাতায়াত ও যানবাহন',
          categoryName: 'দৈনন্দিন যাতায়াত',
          amountText: '150',
          noteText: 'Item 2',
        );

        await tester.tap(find.byKey(const Key('reconcile_review_btn')));
        await tester.pumpAndSettle();

        // First attempt: item 1 posts, item 2 throws.
        await tester.tap(find.byKey(const Key('reconcile_confirm_save_btn')));
        await tester.pumpAndSettle();

        expect(txRepo.postedRequests, hasLength(2));
        final String firstItemClientTxId = txRepo.postedRequests[0].clientTxId;
        final String secondItemClientTxId = txRepo.postedRequests[1].clientTxId;
        expect(firstItemClientTxId, isNot(equals(secondItemClientTxId)));

        // Sheet stays open showing partial-save hint and Posted tag on item 1.
        expect(
          find.textContaining('1 of 2 entries were saved'),
          findsOneWidget,
        );

        // Retry: item 1 MUST be skipped, only item 2 is posted with the exact same clientTxId.
        await tester.tap(find.byKey(const Key('reconcile_confirm_save_btn')));
        await tester.pump();

        // While retryCompleter is pending, Confirm button is disabled (_isSaving == true).
        final FilledButton busyBtn = tester.widget<FilledButton>(
          find.byKey(const Key('reconcile_confirm_save_btn')),
        );
        expect(busyBtn.onPressed, isNull);

        retryCompleter.complete('je-2');
        await tester.pumpAndSettle();

        expect(txRepo.postedRequests, hasLength(3));
        expect(txRepo.postedRequests[2].clientTxId, secondItemClientTxId);
        expect(
          txRepo.postedRequests
              .where((PostTransactionRequest r) => r.clientTxId == firstItemClientTxId)
              .length,
          1,
        );
      },
    );

    testWidgets(
      'Renders cleanly at 360px width without overflow in both English and Bangla and navigates from Dashboard & Transactions',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(360, 740);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        for (final AppLocale locale in <AppLocale>[AppLocale.en, AppLocale.bn]) {
          final LocalCacheService cache =
              await _createCache(localeCode: locale.code);
          final DateTime now = DateTime.now();
          final _FakeTransactionsRepository txRepo = _FakeTransactionsRepository(
            metadata: FamilyLedgerMetadata(
              accounts: _sampleAccounts(),
              members: const <FamilyMember>[_headMember, _regularMember],
              maxLockedMonthEnd: null,
            ),
            entries: <JournalEntrySummary>[
              JournalEntrySummary(
                id: 'je-existing',
                entryDate: DateTime(now.year, now.month, now.day),
                txKind: TxKind.expense,
                description: 'Morning tea',
                amountPaisa: 2000,
                primaryAccountName: 'কাঁচাবাজার',
                secondaryAccountName: 'Cash - Rokib',
                attributedMemberId: 'mem-head',
                attributedMemberName: 'Rokib',
                createdByMemberId: 'mem-head',
                createdAt: now.toUtc(),
              ),
            ],
          );

          // 1. Standalone DailyCashReconciliationScreen at 360px
          await tester.pumpWidget(
            _wrapScreen(
              key: ValueKey<String>('reconcile_${locale.code}'),
              cache: cache,
              activeMember: _headMember,
              txRepo: txRepo,
              child: const DailyCashReconciliationScreen(),
            ),
          );
          await tester.pumpAndSettle();

          expect(tester.takeException(), isNull);
          expect(
            find.byKey(const Key('reconcile_existing_entries_pill')),
            findsOneWidget,
          );
          expect(
            find.text(AppStrings.of(locale).reconcileCashTitle),
            findsOneWidget,
          );

          await tester.enterText(
            find.byKey(const Key('reconcile_opening_input')),
            '1000',
          );
          await tester.enterText(
            find.byKey(const Key('reconcile_closing_input')),
            '700',
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);

          await _addItemViaSheet(
            tester,
            isIncome: false,
            categoryGroupName: 'খাবার ও বাজার খরচ',
            categoryName: 'কাঁচাবাজার',
            tapFillRemaining: true,
            noteText: 'Daily market',
          );
          expect(tester.takeException(), isNull);

          await tester.tap(find.byKey(const Key('reconcile_review_btn')));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(
            find.text(AppStrings.of(locale).reconcileSummaryTitle),
            findsOneWidget,
          );

          // 2. TransactionsScreen header entry button at 360px
          await tester.pumpWidget(
            _wrapScreen(
              key: ValueKey<String>('tx_${locale.code}'),
              cache: cache,
              activeMember: _headMember,
              txRepo: txRepo,
              child: const Scaffold(body: TransactionsScreen()),
            ),
          );
          await tester.pumpAndSettle();

          expect(tester.takeException(), isNull);
          expect(
            find.byKey(const Key('transactions_reconcile_btn')),
            findsOneWidget,
          );

          // 3. Full FamilyFinanceApp GoRouter Dashboard quick action -> /reconcile-cash at 360px
          await tester.pumpWidget(
            ProviderScope(
              key: ValueKey<String>('app_${locale.code}'),
              overrides: [
                localCacheServiceProvider.overrideWithValue(cache),
                authRepositoryProvider.overrideWithValue(
                  _FakeAuthRepository(
                    AuthUserSnapshot(
                      id: _headMember.userId,
                      email: 'rokib@example.com',
                      displayName: _headMember.displayName,
                    ),
                  ),
                ),
                onboardingRepositoryProvider.overrideWithValue(
                  _FakeOnboardingRepository(
                    ActiveFamilyContext(family: _family, member: _headMember),
                  ),
                ),
                transactionsRepositoryProvider.overrideWithValue(txRepo),
                dashboardRepositoryProvider.overrideWithValue(
                  _FakeDashboardRepository(_sampleDashboardSummary()),
                ),
              ],
              child: const FamilyFinanceApp(),
            ),
          );
          await tester.pumpAndSettle();

          expect(tester.takeException(), isNull);
          expect(find.byKey(const Key('quick_action_reconcile')), findsOneWidget);
          expect(
            find.text(AppStrings.of(locale).reconcileQuickAction),
            findsOneWidget,
          );

          await tester.tap(find.byKey(const Key('quick_action_reconcile')));
          await tester.pumpAndSettle();

          expect(tester.takeException(), isNull);
          expect(find.byType(DailyCashReconciliationScreen), findsOneWidget);

          await tester.pageBack();
          await tester.pumpAndSettle();

          // Switch to Transactions tab and navigate via transactions_reconcile_btn
          await tester.tap(find.text(AppStrings.of(locale).navTransactions));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(
            find.byKey(const Key('transactions_reconcile_btn')),
            findsOneWidget,
          );

          await tester.tap(find.byKey(const Key('transactions_reconcile_btn')));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(find.byType(DailyCashReconciliationScreen), findsOneWidget);
        }
      },
    );

    testWidgets(
      'Supports editing/deleting draft entries and blocks Review & Save on locked dates',
      (WidgetTester tester) async {
        final LocalCacheService cache = await _createCache(localeCode: 'en');
        final DateTime now = DateTime.now();
        final _FakeTransactionsRepository lockedTxRepo =
            _FakeTransactionsRepository(
          metadata: FamilyLedgerMetadata(
            accounts: _sampleAccounts(),
            members: const <FamilyMember>[_headMember],
            maxLockedMonthEnd: DateTime(now.year, now.month, now.day),
          ),
        );

        await tester.pumpWidget(
          _wrapScreen(
            cache: cache,
            activeMember: _headMember,
            txRepo: lockedTxRepo,
            child: const DailyCashReconciliationScreen(),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.text(AppStrings.of(AppLocale.en).reconcileLockedDateWarning),
          findsOneWidget,
        );

        await tester.enterText(
          find.byKey(const Key('reconcile_opening_input')),
          '1000',
        );
        await tester.enterText(
          find.byKey(const Key('reconcile_closing_input')),
          '800',
        );
        await tester.pumpAndSettle();

        await _addItemViaSheet(
          tester,
          isIncome: false,
          categoryGroupName: 'খাবার ও বাজার খরচ',
          categoryName: 'কাঁচাবাজার',
          amountText: '100',
          noteText: 'Wrong amount',
        );

        // Even after editing to exact 200 (remaining == 0), locked date keeps Review & Save disabled.
        final Finder editBtn = find.byWidgetPredicate(
          (Widget w) =>
              w.key is ValueKey<String> &&
              (w.key! as ValueKey<String>)
                  .value
                  .startsWith('reconcile_edit_item_'),
        );
        expect(editBtn, findsOneWidget);
        await tester.ensureVisible(editBtn);
        await tester.pumpAndSettle();
        await tester.tap(editBtn);
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('reconcile_item_amount_input')),
          '200',
        );
        await tester.ensureVisible(find.byKey(const Key('reconcile_item_save_btn')));
        await tester.tap(find.byKey(const Key('reconcile_item_save_btn')));
        await tester.pumpAndSettle();

        expect(
          find.text(AppStrings.of(AppLocale.en).reconcileBalancedBadge),
          findsOneWidget,
        );
        final FilledButton lockedReviewBtn = tester.widget<FilledButton>(
          find.byKey(const Key('reconcile_review_btn')),
        );
        expect(lockedReviewBtn.onPressed, isNull);

        // Delete the entry -> back to -200 shortage and empty items list
        final Finder deleteBtn = find.byWidgetPredicate(
          (Widget w) =>
              w.key is ValueKey<String> &&
              (w.key! as ValueKey<String>)
                  .value
                  .startsWith('reconcile_delete_item_'),
        );
        await tester.ensureVisible(deleteBtn);
        await tester.pumpAndSettle();
        await tester.tap(deleteBtn);
        await tester.pumpAndSettle();

        expect(
          find.text(AppStrings.of(AppLocale.en).reconcileNoItemsYet),
          findsOneWidget,
        );
      },
    );
  });
}
