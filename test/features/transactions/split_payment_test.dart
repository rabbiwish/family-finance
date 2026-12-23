import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:family_finance/core/cache/local_cache_service.dart';
import 'package:family_finance/core/l10n/app_strings.dart';
import 'package:family_finance/core/models/accounting_models.dart';
import 'package:family_finance/core/supabase/supabase_client_provider.dart';
import 'package:family_finance/core/theme/app_theme.dart';
import 'package:family_finance/core/widgets/split_payment_selector.dart';
import 'package:family_finance/features/auth/auth_repository.dart';
import 'package:family_finance/features/credit_cards/credit_card_models.dart';
import 'package:family_finance/features/credit_cards/credit_card_repository.dart';
import 'package:family_finance/features/credit_cards/credit_card_sheets.dart';
import 'package:family_finance/features/onboarding/onboarding_repository.dart';
import 'package:family_finance/features/planning/planning_models.dart';
import 'package:family_finance/features/planning/planning_repository.dart';
import 'package:family_finance/features/planning/shopping_list_detail_screen.dart';
import 'package:family_finance/features/transactions/quick_entry_sheet.dart';
import 'package:family_finance/features/transactions/transaction_detail_sheet.dart';
import 'package:family_finance/features/transactions/transactions_repository.dart';

class _FakeAuthRepo implements AuthRepository {
  @override
  Stream<AuthUserSnapshot?> authStateChanges() =>
      Stream<AuthUserSnapshot?>.value(
        const AuthUserSnapshot(id: 'u-1', email: 'head@example.com'),
      );

  @override
  AuthUserSnapshot? get currentUser =>
      const AuthUserSnapshot(id: 'u-1', email: 'head@example.com');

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

class _FakeOnboardingRepo implements OnboardingRepository {
  _FakeOnboardingRepo(this.context);

  final ActiveFamilyContext context;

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
      context;

  @override
  Future<String> joinFamilyByToken({
    required String token,
    required String displayName,
  }) async =>
      'fam-1';
}

class _FakeTransactionsRepo implements TransactionsRepository {
  _FakeTransactionsRepo(this.metadata);

  final FamilyLedgerMetadata metadata;
  final List<PostTransactionRequest> posted = <PostTransactionRequest>[];
  final List<({String entryId, PostTransactionRequest? replacement})> replaced =
      <({String entryId, PostTransactionRequest? replacement})>[];

  @override
  Future<FamilyLedgerMetadata> fetchLedgerMetadata(String familyId) async =>
      metadata;

  @override
  Future<List<JournalEntrySummary>> listTransactions(
    String familyId,
    TransactionFilter filter,
  ) async =>
      const <JournalEntrySummary>[];

  @override
  Future<String> postTransaction(PostTransactionRequest request) async {
    posted.add(request);
    return 'je-new-1';
  }

  @override
  Future<String> voidOrReplaceTransaction({
    required String entryId,
    String? newClientTxId,
    PostTransactionRequest? replacement,
  }) async {
    replaced.add((entryId: entryId, replacement: replacement));
    return 'je-rep-1';
  }
}

class _FakePlanningRepo implements PlanningRepository {
  _FakePlanningRepo({this.lists = const <FamilyShoppingList>[]});

  final List<FamilyShoppingList> lists;
  List<FundingSplitInput>? lastShoppingSplits;
  String? lastFromAccountId;

  @override
  Future<MonthlyBudgetsOverview> fetchMonthlyBudgets(
    String familyId,
    String yearMonth,
  ) async =>
      MonthlyBudgetsOverview(
        yearMonth: yearMonth,
        totalBudgetPaisa: 0,
        totalSpentPaisa: 0,
        categories: const <MonthlyBudgetCategory>[],
      );

  @override
  Future<String?> upsertMonthlyBudget({
    required String familyId,
    required String yearMonth,
    required String accountId,
    required int budgetPaisa,
  }) async =>
      null;

  @override
  Future<int> copyPreviousMonthBudgets({
    required String familyId,
    required String targetYearMonth,
  }) async =>
      0;

  @override
  Future<List<FamilyProject>> fetchProjectsOverview(String familyId) async =>
      const <FamilyProject>[];

  @override
  Future<String> createProject({
    required String familyId,
    required String name,
    String description = '',
    int budgetPaisa = 0,
    DateTime? targetDate,
  }) async =>
      'proj-1';

  @override
  Future<void> updateProject({
    required String projectId,
    required String name,
    String description = '',
    int budgetPaisa = 0,
    DateTime? targetDate,
    required String status,
  }) async {}

  @override
  Future<String> createProjectTask({
    required String projectId,
    required String name,
    int budgetPaisa = 0,
  }) async =>
      'task-1';

  @override
  Future<void> updateProjectTask({
    required String taskId,
    required String name,
    int budgetPaisa = 0,
    required bool isCompleted,
  }) async {}

  @override
  Future<void> tagEntryProject({
    required String entryId,
    String? projectId,
    String? projectTaskId,
  }) async {}

  @override
  Future<List<FamilyShoppingList>> fetchShoppingLists(String familyId) async =>
      lists;

  @override
  Future<String> createShoppingList({
    required String familyId,
    required String title,
    required DateTime shoppingDate,
    String? projectId,
    String? projectTaskId,
  }) async =>
      'sl-1';

  @override
  Future<String> upsertShoppingItem({
    required String shoppingListId,
    String? itemId,
    required String itemName,
    String quantityLabel = '',
    required String expenseAccountId,
    int estimatedPaisa = 0,
    int actualPaisa = 0,
    bool isBought = false,
  }) async =>
      'item-1';

  @override
  Future<void> deleteShoppingItem(String itemId) async {}

  @override
  Future<void> deleteShoppingList(String shoppingListId) async {}

  @override
  Future<String> postShoppingListToLedger({
    required String shoppingListId,
    required String clientTxId,
    required String fromAccountId,
    required DateTime entryDate,
    String? attributedMemberId,
    List<FundingSplitInput>? fundingSplits,
  }) async {
    lastFromAccountId = fromAccountId;
    lastShoppingSplits = fundingSplits;
    return 'je-sl-1';
  }
}

class _FakeCreditCardRepo implements CreditCardRepository {
  List<FundingSplitInput>? lastSplits;
  int? lastAmountPaisa;
  int? lastInterestPaisa;
  String? lastFromAccountId;

  @override
  Future<CreditCardsData> fetch(String familyId, DateTime today) async =>
      const CreditCardsData();

  @override
  Future<String> save({
    required String familyId,
    String? cardId,
    required Map<String, dynamic> data,
    String? clientTxId,
  }) async =>
      'card-1';

  @override
  Future<String> payBill({
    required String cardId,
    required String fromAccountId,
    required int amountPaisa,
    required int interestPaisa,
    String? interestAccountId,
    required DateTime entryDate,
    required String clientTxId,
    String description = '',
    List<FundingSplitInput>? fundingSplits,
  }) async {
    lastFromAccountId = fromAccountId;
    lastAmountPaisa = amountPaisa;
    lastInterestPaisa = interestPaisa;
    lastSplits = fundingSplits;
    return 'je-cc-1';
  }

  @override
  Future<void> delete(String cardId) async {}
}

ActiveFamilyContext _headContext() => const ActiveFamilyContext(
      family: Family(
        id: 'fam-1',
        name: 'Rabbi Family',
        currencyCode: 'BDT',
        currencySymbol: '৳',
      ),
      member: FamilyMember(
        id: 'm-head',
        familyId: 'fam-1',
        userId: 'u-1',
        displayName: 'Rokibul Rabbi',
        role: MemberRole.head,
      ),
    );

FamilyLedgerMetadata _sampleMetadata() => const FamilyLedgerMetadata(
      members: <FamilyMember>[
        FamilyMember(
          id: 'm-head',
          familyId: 'fam-1',
          userId: 'u-1',
          displayName: 'Rokibul Rabbi',
          role: MemberRole.head,
        ),
      ],
      maxLockedMonthEnd: null,
      accounts: <FamilyAccount>[
        FamilyAccount(
          id: 'acc-cash',
          name: 'হাতের টাকা',
          accountType: AccountType.asset,
          subtype: AccountSubtype.cash,
          ownerMemberId: 'm-head',
          balancePaisa: 5000000,
        ),
        FamilyAccount(
          id: 'acc-bank',
          name: 'Brac Bank',
          accountType: AccountType.asset,
          subtype: AccountSubtype.bank,
          ownerMemberId: 'm-head',
          balancePaisa: 8000000,
        ),
        FamilyAccount(
          id: 'acc-bkash',
          name: 'bKash',
          accountType: AccountType.asset,
          subtype: AccountSubtype.mfs,
          ownerMemberId: 'm-head',
          balancePaisa: 2500000,
        ),
        FamilyAccount(
          id: 'acc-exp-food',
          name: 'কাঁচাবাজার',
          accountType: AccountType.expense,
          subtype: AccountSubtype.category,
        ),
        FamilyAccount(
          id: 'acc-exp-interest',
          name: 'সুদ ও চার্জ',
          accountType: AccountType.expense,
          subtype: AccountSubtype.category,
        ),
        FamilyAccount(
          id: 'acc-inc-salary',
          name: 'বেতন',
          accountType: AccountType.income,
          subtype: AccountSubtype.category,
        ),
        FamilyAccount(
          id: 'acc-loan',
          name: 'গৃহঋণ',
          accountType: AccountType.liability,
          subtype: AccountSubtype.loan,
          balancePaisa: 10000000,
        ),
        FamilyAccount(
          id: 'acc-cc',
          name: 'UCB ক্রেডিট কার্ড',
          accountType: AccountType.liability,
          subtype: AccountSubtype.creditCard,
          balancePaisa: 1500000,
        ),
      ],
    );

Future<LocalCacheService> _testCache() async {
  SharedPreferences.setMockInitialValues(<String, Object>{});
  return LocalCacheService.create();
}

Future<void> _pumpHost(
  WidgetTester tester, {
  required Widget child,
  required LocalCacheService cache,
  required ActiveFamilyContext membership,
  required _FakeTransactionsRepo txRepo,
  _FakePlanningRepo? planningRepo,
  _FakeCreditCardRepo? ccRepo,
  AppLocale locale = AppLocale.bn,
}) async {
  tester.view.physicalSize = const Size(360, 780);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        localCacheServiceProvider.overrideWithValue(cache),
        supabaseClientProvider.overrideWithValue(null),
        authRepositoryProvider.overrideWithValue(_FakeAuthRepo()),
        onboardingRepositoryProvider
            .overrideWithValue(_FakeOnboardingRepo(membership)),
        transactionsRepositoryProvider.overrideWithValue(txRepo),
        planningRepositoryProvider
            .overrideWithValue(planningRepo ?? _FakePlanningRepo()),
        if (ccRepo != null) creditCardRepositoryProvider.overrideWithValue(ccRepo),
        appLocaleProvider.overrideWith(
          () => FixedLocaleNotifier(locale),
        ),
      ],
      child: MaterialApp(
        theme: AppTheme.lightTheme(),
        home: Scaffold(body: SingleChildScrollView(child: child)),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

class FixedLocaleNotifier extends AppLocaleNotifier {
  FixedLocaleNotifier(this.initial);

  final AppLocale initial;

  @override
  AppLocale build() => initial;
}

void main() {
  group('SplitPaymentController unit tests', () {
    test('enables with 2 distinct accounts and auto-fills remainder', () {
      final SplitPaymentController controller = SplitPaymentController();
      addTearDown(controller.dispose);
      final List<FamilyAccount> accounts = _sampleMetadata()
          .accounts
          .where((FamilyAccount a) => a.isLiquid)
          .toList();

      controller.enable(
        accounts: accounts,
        primaryAccountId: 'acc-bank',
        totalPaisa: 1000000,
      );

      expect(controller.isEnabled, isTrue);
      expect(controller.rows.length, 2);
      expect(controller.rows[0].accountId, 'acc-bank');
      expect(controller.rows[1].accountId, 'acc-cash');
      expect(controller.rows[1].amountController.text, '10000');

      // Editing row 0 to 7000 auto-fills 3000 in row 1
      controller.rows[0].amountController.text = '7000';
      controller.onAmountEdited(0, 1000000);
      expect(controller.rows[1].amountController.text, '3000');

      final result = controller.validate(
        totalPaisa: 1000000,
        strings: AppStrings.of(AppLocale.en),
      );
      expect(result.error, isNull);
      expect(result.splits, <FundingSplitInput>[
        const FundingSplitInput(accountId: 'acc-bank', amountPaisa: 700000),
        const FundingSplitInput(accountId: 'acc-cash', amountPaisa: 300000),
      ]);
    });

    test('rejects mismatched totals, duplicates, and same transfer destination',
        () {
      final SplitPaymentController controller = SplitPaymentController();
      addTearDown(controller.dispose);
      final AppStrings en = AppStrings.of(AppLocale.en);
      final List<FamilyAccount> accounts = _sampleMetadata()
          .accounts
          .where((FamilyAccount a) => a.isLiquid)
          .toList();

      controller.enable(
        accounts: accounts,
        primaryAccountId: 'acc-cash',
        totalPaisa: 500000,
      );
      controller.rows[0].amountController.text = '2000';
      controller.onAmountEdited(0, 500000);

      // Sum mismatch after manual row 1 edit
      controller.rows[1].amountController.text = '2500';
      controller.onAmountEdited(1, 500000);
      expect(
        controller.validate(totalPaisa: 500000, strings: en).error,
        contains('exact total'),
      );

      // Fix sum, test duplicate account
      controller.rows[1].amountController.text = '3000';
      controller.setAccount(1, 'acc-cash');
      expect(
        controller.validate(totalPaisa: 500000, strings: en).error,
        contains('only appear once'),
      );

      // Distinct accounts, test transfer destination conflict
      controller.setAccount(1, 'acc-bank');
      expect(
        controller
            .validate(
              totalPaisa: 500000,
              strings: en,
              forbiddenAccountId: 'acc-bank',
            )
            .error,
        contains('different'),
      );
    });
  });

  group('QuickEntrySheet split payment tests', () {
    testWidgets(
      'shows split toggle on Expense/Transfer/LoanRepayment and hides on Income/LoanBorrow',
      (WidgetTester tester) async {
        final LocalCacheService cache = await _testCache();
        final _FakeTransactionsRepo txRepo =
            _FakeTransactionsRepo(_sampleMetadata());

        await _pumpHost(
          tester,
          child: const QuickEntrySheet(),
          cache: cache,
          membership: _headContext(),
          txRepo: txRepo,
        );

        // Default is Expense -> toggle visible
        expect(
          find.byKey(const Key('toggle_split_payment_button')),
          findsOneWidget,
        );

        // Switch to Income -> toggle hidden
        await tester.tap(find.byKey(const Key('tx_kind_income')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('toggle_split_payment_button')),
          findsNothing,
        );

        // Switch to Transfer -> toggle visible
        await tester.tap(find.byKey(const Key('tx_kind_transfer')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('toggle_split_payment_button')),
          findsOneWidget,
        );

        // Switch to Loan Borrow -> toggle hidden
        await tester.tap(find.byKey(const Key('tx_kind_loan_borrow')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('toggle_split_payment_button')),
          findsNothing,
        );

        // Switch to Loan Repayment -> toggle visible
        await tester.tap(find.byKey(const Key('tx_kind_loan_repayment')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('toggle_split_payment_button')),
          findsOneWidget,
        );
      },
    );

    testWidgets('submits split Expense with auto-filled remainder',
        (WidgetTester tester) async {
      final LocalCacheService cache = await _testCache();
      final _FakeTransactionsRepo txRepo =
          _FakeTransactionsRepo(_sampleMetadata());

      await _pumpHost(
        tester,
        child: const QuickEntrySheet(),
        cache: cache,
        membership: _headContext(),
        txRepo: txRepo,
      );

      await tester.enterText(
        find.byKey(const Key('quick_entry_amount_input')),
        '10000',
      );
      await tester.pumpAndSettle();

      await tester.ensureVisible(
        find.byKey(const Key('toggle_split_payment_button')),
      );
      await tester.tap(find.byKey(const Key('toggle_split_payment_button')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('split_payment_editor')), findsOneWidget);

      await tester.enterText(
        find.byKey(const Key('split_amount_input_0')),
        '7000',
      );
      await tester.pumpAndSettle();

      // Auto-filled 3000 in second row
      final TextField secondField = tester.widget<TextField>(
        find.byKey(const Key('split_amount_input_1')),
      );
      expect(secondField.controller?.text, '3000');

      await tester.ensureVisible(find.byKey(const Key('category_tile_acc-exp-food')));
      await tester.tap(find.byKey(const Key('category_tile_acc-exp-food')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(
        find.byKey(const Key('quick_entry_save_button')),
      );
      await tester.tap(find.byKey(const Key('quick_entry_save_button')));
      await tester.pumpAndSettle();

      expect(txRepo.posted.length, 1);
      final PostTransactionRequest req = txRepo.posted.single;
      expect(req.txKind, TxKind.expense);
      expect(req.amountPaisa, 1000000);
      expect(req.fundingSplits?.length, 2);
      expect(
        req.fundingSplits!.fold<int>(0, (int s, FundingSplitInput e) => s + e.amountPaisa),
        1000000,
      );
    });

    testWidgets(
      'prefills split mode when editing an existing split entry and replaces with splits',
      (WidgetTester tester) async {
        final LocalCacheService cache = await _testCache();
        final _FakeTransactionsRepo txRepo =
            _FakeTransactionsRepo(_sampleMetadata());

        final JournalEntrySummary existing = JournalEntrySummary(
          id: 'je-split-1',
          entryDate: DateTime(2026, 12, 7),
          txKind: TxKind.expense,
          amountPaisa: 1000000,
          primaryAccountName: 'কাঁচাবাজার',
          secondaryAccountName: 'Brac Bank + হাতের টাকা',
          attributedMemberId: 'm-head',
          attributedMemberName: 'Rokibul Rabbi',
          createdByMemberId: 'm-head',
          createdAt: DateTime(2026, 12, 7, 10),
          fundingSplits: const <FundingSplitDetail>[
            FundingSplitDetail(
              accountId: 'acc-bank',
              accountName: 'Brac Bank',
              amountPaisa: 700000,
            ),
            FundingSplitDetail(
              accountId: 'acc-cash',
              accountName: 'হাতের টাকা',
              amountPaisa: 300000,
            ),
          ],
        );

        await _pumpHost(
          tester,
          child: QuickEntrySheet(editingEntry: existing),
          cache: cache,
          membership: _headContext(),
          txRepo: txRepo,
        );

        expect(find.byKey(const Key('split_payment_editor')), findsOneWidget);
        final TextField f0 = tester.widget<TextField>(
          find.byKey(const Key('split_amount_input_0')),
        );
        final TextField f1 = tester.widget<TextField>(
          find.byKey(const Key('split_amount_input_1')),
        );
        expect(f0.controller?.text, '7000');
        expect(f1.controller?.text, '3000');

        await tester.ensureVisible(
          find.byKey(const Key('quick_entry_save_button')),
        );
        await tester.tap(find.byKey(const Key('quick_entry_save_button')));
        await tester.pumpAndSettle();

        expect(txRepo.replaced.length, 1);
        final PostTransactionRequest? rep = txRepo.replaced.single.replacement;
        expect(rep, isNotNull);
        expect(rep!.fundingSplits, <FundingSplitInput>[
          const FundingSplitInput(accountId: 'acc-bank', amountPaisa: 700000),
          const FundingSplitInput(accountId: 'acc-cash', amountPaisa: 300000),
        ]);
      },
    );

    testWidgets(
      'submits split Transfer across two liquid accounts to third destination',
      (WidgetTester tester) async {
        final LocalCacheService cache = await _testCache();
        final _FakeTransactionsRepo txRepo =
            _FakeTransactionsRepo(_sampleMetadata());

        await _pumpHost(
          tester,
          child: const QuickEntrySheet(initialKind: TxKind.transfer),
          cache: cache,
          membership: _headContext(),
          txRepo: txRepo,
        );

        await tester.enterText(
          find.byKey(const Key('quick_entry_amount_input')),
          '6000',
        );
        await tester.pumpAndSettle();

        await tester.ensureVisible(
          find.byKey(const Key('toggle_split_payment_button')),
        );
        await tester.tap(find.byKey(const Key('toggle_split_payment_button')));
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('split_amount_input_0')),
          '4000',
        );
        await tester.pumpAndSettle();

        await tester.ensureVisible(
          find.byKey(const Key('quick_entry_save_button')),
        );
        await tester.tap(find.byKey(const Key('quick_entry_save_button')));
        await tester.pumpAndSettle();

        expect(txRepo.posted.length, 1);
        final PostTransactionRequest req = txRepo.posted.single;
        expect(req.txKind, TxKind.transfer);
        expect(req.amountPaisa, 600000);
        expect(req.fundingSplits?.length, 2);
        expect(
          req.fundingSplits!
              .any((FundingSplitInput s) => s.accountId == req.toAccountId),
          isFalse,
        );
        expect(
          req.fundingSplits!
              .fold<int>(0, (int s, FundingSplitInput e) => s + e.amountPaisa),
          600000,
        );
      },
    );

    testWidgets(
      'submits split Loan Repayment matching principal + interest',
      (WidgetTester tester) async {
        final LocalCacheService cache = await _testCache();
        final _FakeTransactionsRepo txRepo =
            _FakeTransactionsRepo(_sampleMetadata());

        await _pumpHost(
          tester,
          child: const QuickEntrySheet(
            initialKind: TxKind.loanRepayment,
            initialLoanAccountId: 'acc-loan',
          ),
          cache: cache,
          membership: _headContext(),
          txRepo: txRepo,
        );

        await tester.enterText(
          find.byKey(const Key('quick_entry_amount_input')),
          '5000',
        );
        await tester.enterText(
          find.byKey(const Key('quick_entry_interest_input')),
          '500',
        );
        await tester.pumpAndSettle();

        await tester.ensureVisible(
          find.byKey(const Key('toggle_split_payment_button')),
        );
        await tester.tap(find.byKey(const Key('toggle_split_payment_button')));
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('split_amount_input_0')),
          '4000',
        );
        await tester.pumpAndSettle();

        final TextField secondField = tester.widget<TextField>(
          find.byKey(const Key('split_amount_input_1')),
        );
        expect(secondField.controller?.text, '1500');

        await tester.ensureVisible(
          find.byKey(const Key('quick_entry_save_button')),
        );
        await tester.tap(find.byKey(const Key('quick_entry_save_button')));
        await tester.pumpAndSettle();

        expect(txRepo.posted.length, 1);
        final PostTransactionRequest req = txRepo.posted.single;
        expect(req.txKind, TxKind.loanRepayment);
        expect(req.amountPaisa, 500000);
        expect(req.interestPaisa, 50000);
        expect(req.fundingSplits?.length, 2);
        expect(
          req.fundingSplits!
              .fold<int>(0, (int s, FundingSplitInput e) => s + e.amountPaisa),
          550000,
        );
      },
    );
  });

  group('TransactionDetailSheet split breakdown', () {
    testWidgets('shows Payment Breakdown card for multi-account entry',
        (WidgetTester tester) async {
      final LocalCacheService cache = await _testCache();
      final _FakeTransactionsRepo txRepo =
          _FakeTransactionsRepo(_sampleMetadata());

      final JournalEntrySummary entry = JournalEntrySummary(
        id: 'je-1',
        entryDate: DateTime(2026, 12, 7),
        txKind: TxKind.expense,
        amountPaisa: 1000000,
        primaryAccountName: 'কাঁচাবাজার',
        secondaryAccountName: 'Brac Bank + হাতের টাকা',
        attributedMemberId: 'm-head',
        attributedMemberName: 'Rokibul Rabbi',
        createdByMemberId: 'm-head',
        createdAt: DateTime(2026, 12, 7, 10),
        fundingSplits: const <FundingSplitDetail>[
          FundingSplitDetail(
            accountId: 'acc-bank',
            accountName: 'Brac Bank',
            amountPaisa: 700000,
          ),
          FundingSplitDetail(
            accountId: 'acc-cash',
            accountName: 'হাতের টাকা',
            amountPaisa: 300000,
          ),
        ],
      );

      await _pumpHost(
        tester,
        child: TransactionDetailSheet(entry: entry),
        cache: cache,
        membership: _headContext(),
        txRepo: txRepo,
        locale: AppLocale.en,
      );

      expect(
        find.byKey(const Key('detail_payment_breakdown')),
        findsOneWidget,
      );
      expect(find.text('Brac Bank'), findsOneWidget);
      expect(find.text('হাতের টাকা'), findsOneWidget);
    });
  });

  group('Shopping list & Credit card bill split payments', () {
    testWidgets('Shopping list Post-to-Ledger sends fundingSplits',
        (WidgetTester tester) async {
      final LocalCacheService cache = await _testCache();
      final FamilyLedgerMetadata meta = _sampleMetadata();
      final _FakeTransactionsRepo txRepo = _FakeTransactionsRepo(meta);
      final FamilyShoppingList list = FamilyShoppingList(
        id: 'sl-1',
        title: 'সাপ্তাহিক বাজার',
        shoppingDate: DateTime(2026, 12, 7),
        status: 'OPEN',
        createdByName: 'Rokibul Rabbi',
        totalEstimatedPaisa: 500000,
        totalActualPaisa: 500000,
        boughtCount: 1,
        totalItems: 1,
        items: const <ShoppingListItem>[
          ShoppingListItem(
            id: 'i-1',
            itemName: 'মাছ',
            expenseAccountId: 'acc-exp-food',
            expenseAccountName: 'কাঁচাবাজার',
            estimatedPaisa: 500000,
            actualPaisa: 500000,
            isBought: true,
          ),
        ],
      );
      final _FakePlanningRepo planningRepo = _FakePlanningRepo(
        lists: <FamilyShoppingList>[list],
      );

      tester.view.physicalSize = const Size(360, 780);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            localCacheServiceProvider.overrideWithValue(cache),
            supabaseClientProvider.overrideWithValue(null),
            authRepositoryProvider.overrideWithValue(_FakeAuthRepo()),
            onboardingRepositoryProvider
                .overrideWithValue(_FakeOnboardingRepo(_headContext())),
            transactionsRepositoryProvider.overrideWithValue(txRepo),
            planningRepositoryProvider.overrideWithValue(planningRepo),
            appLocaleProvider.overrideWith(
              () => FixedLocaleNotifier(AppLocale.en),
            ),
          ],
          child: MaterialApp(
            theme: AppTheme.lightTheme(),
            home: const ShoppingListDetailScreen(shoppingListId: 'sl-1'),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('post_shopping_list_button')));
      await tester.pumpAndSettle();

      await tester.ensureVisible(
        find.byKey(const Key('toggle_split_payment_button')),
      );
      await tester.tap(find.byKey(const Key('toggle_split_payment_button')));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const Key('split_amount_input_0')),
        '3500',
      );
      await tester.pumpAndSettle();

      await tester.ensureVisible(
        find.byKey(const Key('confirm_post_shopping_list_button')),
      );
      await tester.tap(
        find.byKey(const Key('confirm_post_shopping_list_button')),
      );
      await tester.pumpAndSettle();

      expect(planningRepo.lastShoppingSplits, isNotNull);
      expect(planningRepo.lastShoppingSplits!.length, 2);
      expect(
        planningRepo.lastShoppingSplits!
            .fold<int>(0, (int s, FundingSplitInput e) => s + e.amountPaisa),
        500000,
      );
    });

    testWidgets('PayCardBillSheet sends fundingSplits matching bill + interest',
        (WidgetTester tester) async {
      final LocalCacheService cache = await _testCache();
      final _FakeTransactionsRepo txRepo =
          _FakeTransactionsRepo(_sampleMetadata());
      final _FakeCreditCardRepo ccRepo = _FakeCreditCardRepo();

      const CreditCard card = CreditCard(
        id: 'cc-1',
        accountId: 'acc-cc',
        bankName: 'UCB',
        creditLimitPaisa: 10000000,
        statementDay: 25,
        dueDay: 10,
        notes: '',
      );
      final CardStatus status = computeCardStatus(
        card,
        800000,
        const <CardLine>[],
        DateTime(2026, 12, 7),
      );

      await _pumpHost(
        tester,
        child: PayCardBillSheet(
          card: card,
          cardName: 'UCB ক্রেডিট কার্ড',
          status: status,
        ),
        cache: cache,
        membership: _headContext(),
        txRepo: txRepo,
        ccRepo: ccRepo,
        locale: AppLocale.en,
      );

      await tester.enterText(
        find.byKey(const Key('card_payment_interest_input')),
        '200',
      );
      await tester.pumpAndSettle();

      await tester.ensureVisible(
        find.byKey(const Key('toggle_split_payment_button')),
      );
      await tester.tap(find.byKey(const Key('toggle_split_payment_button')));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const Key('split_amount_input_0')),
        '5000',
      );
      await tester.pumpAndSettle();

      final TextField secondField = tester.widget<TextField>(
        find.byKey(const Key('split_amount_input_1')),
      );
      expect(secondField.controller?.text, '3200');

      await tester.ensureVisible(
        find.byKey(const Key('submit_card_payment_button')),
      );
      await tester.tap(find.byKey(const Key('submit_card_payment_button')));
      await tester.pumpAndSettle();

      expect(ccRepo.lastAmountPaisa, 800000);
      expect(ccRepo.lastInterestPaisa, 20000);
      expect(ccRepo.lastSplits?.length, 2);
      expect(
        ccRepo.lastSplits!
            .fold<int>(0, (int s, FundingSplitInput e) => s + e.amountPaisa),
        820000,
      );
    });
  });
}
