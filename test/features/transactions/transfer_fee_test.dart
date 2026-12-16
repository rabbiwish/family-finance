import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:family_finance/core/cache/local_cache_service.dart';
import 'package:family_finance/core/demo/demo_ledger_store.dart';
import 'package:family_finance/core/l10n/app_strings.dart';
import 'package:family_finance/core/models/accounting_models.dart';
import 'package:family_finance/core/supabase/supabase_client_provider.dart';
import 'package:family_finance/core/theme/app_theme.dart';
import 'package:family_finance/features/auth/auth_repository.dart';
import 'package:family_finance/features/dashboard/dashboard_provider.dart';
import 'package:family_finance/features/onboarding/onboarding_repository.dart';
import 'package:family_finance/features/planning/planning_models.dart';
import 'package:family_finance/features/planning/planning_repository.dart';
import 'package:family_finance/features/transactions/quick_entry_sheet.dart';
import 'package:family_finance/features/transactions/transaction_detail_sheet.dart';
import 'package:family_finance/features/transactions/transactions_repository.dart';
import 'package:family_finance/features/transactions/transactions_screen.dart';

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
  _FakeTransactionsRepo(
    this.metadata, {
    List<JournalEntrySummary>? entries,
  }) : _entries = entries ?? const <JournalEntrySummary>[];

  final FamilyLedgerMetadata metadata;
  final List<JournalEntrySummary> _entries;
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
      _entries;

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
      'p-1';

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
      't-1';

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
      const <FamilyShoppingList>[];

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
      'i-1';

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
  }) async =>
      'je-sl-1';
}

class _FixedLocaleNotifier extends AppLocaleNotifier {
  _FixedLocaleNotifier(this.initial);
  final AppLocale initial;

  @override
  AppLocale build() => initial;
}

class _FixedPrivacyNotifier extends PrivacyHideBalancesNotifier {
  _FixedPrivacyNotifier(this.initial);
  final bool initial;

  @override
  bool build() => initial;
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

FamilyLedgerMetadata _metadata() => const FamilyLedgerMetadata(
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
          id: 'acc-bkash',
          name: 'bKash',
          accountType: AccountType.asset,
          subtype: AccountSubtype.mfs,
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
          id: 'acc-cash',
          name: 'হাতের টাকা',
          accountType: AccountType.asset,
          subtype: AccountSubtype.cash,
          ownerMemberId: 'm-head',
          balancePaisa: 2000000,
        ),
        FamilyAccount(
          id: 'cat-bank-charge',
          name: 'ব্যাংক অ্যাকাউন্ট ও কার্ড চার্জ',
          accountType: AccountType.expense,
          subtype: AccountSubtype.category,
          categoryGroup: 'আর্থিক, ব্যাংকিং ও আইনি খরচ',
        ),
        FamilyAccount(
          id: 'cat-mfs-charge',
          name: 'মোবাইল ব্যাংকিং ক্যাশ-আউট চার্জ',
          accountType: AccountType.expense,
          subtype: AccountSubtype.category,
          categoryGroup: 'আর্থিক, ব্যাংকিং ও আইনি খরচ',
        ),
        FamilyAccount(
          id: 'cat-food',
          name: 'কাঁচাবাজার',
          accountType: AccountType.expense,
          subtype: AccountSubtype.category,
          categoryGroup: 'খাবার ও বাজার খরচ',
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
  required _FakeTransactionsRepo txRepo,
  AppLocale locale = AppLocale.bn,
  bool hideAmounts = false,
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
            .overrideWithValue(_FakeOnboardingRepo(_headContext())),
        transactionsRepositoryProvider.overrideWithValue(txRepo),
        planningRepositoryProvider.overrideWithValue(_FakePlanningRepo()),
        appLocaleProvider.overrideWith(() => _FixedLocaleNotifier(locale)),
        privacyHideBalancesProvider.overrideWith(() => _FixedPrivacyNotifier(hideAmounts)),
      ],
      child: MaterialApp(
        theme: AppTheme.lightTheme(),
        home: Scaffold(body: SingleChildScrollView(child: child)),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  group('Transfer fee model & DemoLedgerStore tests', () {
    test('JournalEntrySummary round-trips fee fields and defaults cleanly', () {
      final Map<String, dynamic> raw = <String, dynamic>{
        'id': 'je-1',
        'entry_date': '2026-12-16',
        'tx_kind': 'TRANSFER',
        'transfer_subtype': 'SELF_TRANSFER',
        'description': 'Cash out',
        'amount_paisa': 1000000,
        'primary_account_name': 'bKash',
        'secondary_account_name': 'হাতের টাকা',
        'attributed_member_id': 'm-head',
        'attributed_member_name': 'Rokibul Rabbi',
        'created_by_member_id': 'm-head',
        'created_at': '2026-12-16T06:00:00.000Z',
        'fee_paisa': 18500,
        'fee_account_id': 'cat-mfs-charge',
        'fee_account_name': 'মোবাইল ব্যাংকিং ক্যাশ-আউট চার্জ',
      };

      final JournalEntrySummary parsed = JournalEntrySummary.fromJson(raw);
      expect(parsed.feePaisa, 18500);
      expect(parsed.feeAccountId, 'cat-mfs-charge');
      expect(parsed.feeAccountName, 'মোবাইল ব্যাংকিং ক্যাশ-আউট চার্জ');
      expect(JournalEntrySummary.fromJson(parsed.toJson()), parsed);

      final Map<String, dynamic> legacy = Map<String, dynamic>.from(raw)
        ..remove('fee_paisa')
        ..remove('fee_account_id')
        ..remove('fee_account_name');
      final JournalEntrySummary parsedLegacy =
          JournalEntrySummary.fromJson(legacy);
      expect(parsedLegacy.feePaisa, 0);
      expect(parsedLegacy.feeAccountId, isNull);
      expect(parsedLegacy.feeAccountName, '');
    });

    test('PostTransactionRequest includes fee fields in RPC & replacement JSON',
        () {
      final PostTransactionRequest req = PostTransactionRequest(
        familyId: 'fam-1',
        clientTxId: 'tx-1',
        entryDate: DateTime(2026, 12, 16),
        txKind: TxKind.transfer,
        amountPaisa: 1000000,
        fromAccountId: 'acc-bkash',
        toAccountId: 'acc-cash',
        feePaisa: 18500,
        feeExpenseAccountId: 'cat-mfs-charge',
      );

      final Map<String, dynamic> rpc = req.toRpcParams();
      expect(rpc['p_fee_paisa'], 18500);
      expect(rpc['p_fee_expense_account_id'], 'cat-mfs-charge');

      final Map<String, dynamic> rep = req.toReplacementJson();
      expect(rep['fee_paisa'], 18500);
      expect(rep['fee_expense_account_id'], 'cat-mfs-charge');
    });

    test('DemoLedgerStore keeps destination and principal intact when fee > amount',
        () async {
      final DemoLedgerStore store = DemoLedgerStore();
      final FamilyLedgerMetadata meta = await store.fetchLedgerMetadata('fam-1');
      final List<FamilyAccount> liquid =
          meta.accounts.where((FamilyAccount a) => a.isLiquid).toList();
      final FamilyAccount fromAcc = liquid[0];
      final FamilyAccount toAcc = liquid[1];
      final FamilyAccount feeCat = meta.accounts.firstWhere(
        (FamilyAccount a) =>
            a.accountType == AccountType.expense &&
            a.subtype == AccountSubtype.category,
      );

      final int fromBefore = fromAcc.balancePaisa;
      final int toBefore = toAcc.balancePaisa;
      final DateTime today = DateTime.now();

      final String entryId = await store.postTransaction(
        PostTransactionRequest(
          familyId: 'fam-1',
          clientTxId: 'tx-fee-gt-amount',
          entryDate: today,
          txKind: TxKind.transfer,
          amountPaisa: 5000,
          fromAccountId: fromAcc.id,
          toAccountId: toAcc.id,
          feePaisa: 10000,
          feeExpenseAccountId: feeCat.id,
        ),
      );

      final FamilyLedgerMetadata after = await store.fetchLedgerMetadata('fam-1');
      final int fromAfter =
          after.accounts.firstWhere((FamilyAccount a) => a.id == fromAcc.id).balancePaisa;
      final int toAfter =
          after.accounts.firstWhere((FamilyAccount a) => a.id == toAcc.id).balancePaisa;
      expect(fromBefore - fromAfter, 15000);
      expect(toAfter - toBefore, 5000);

      final String ym =
          '${today.year.toString().padLeft(4, '0')}-${today.month.toString().padLeft(2, '0')}';
      final List<JournalEntrySummary> entries =
          await store.listTransactions('fam-1', TransactionFilter(yearMonth: ym));
      final JournalEntrySummary summary =
          entries.firstWhere((JournalEntrySummary e) => e.id == entryId);

      expect(summary.amountPaisa, 5000);
      expect(summary.feePaisa, 10000);
      expect(summary.feeAccountId, feeCat.id);
      expect(summary.feeAccountName, feeCat.name);
      expect(summary.secondaryAccountName, toAcc.name);
    });
  });

  group('QuickEntrySheet transfer fee widget tests', () {
    testWidgets(
      'Transfer tab initializes fee to 0, hides category/summary, and posts 0 fee',
      (WidgetTester tester) async {
        final LocalCacheService cache = await _testCache();
        final _FakeTransactionsRepo txRepo = _FakeTransactionsRepo(_metadata());

        await _pumpHost(
          tester,
          child: const QuickEntrySheet(initialKind: TxKind.transfer),
          cache: cache,
          txRepo: txRepo,
        );

        final TextField feeField = tester.widget<TextField>(
          find.byKey(const Key('quick_entry_fee_input')),
        );
        expect(feeField.controller?.text, '0');
        expect(
          find.byKey(const Key('transfer_fee_category_selector')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('transfer_total_deducted_summary')),
          findsNothing,
        );

        await tester.enterText(
          find.byKey(const Key('quick_entry_amount_input')),
          '2000',
        );
        await tester.pumpAndSettle();

        await tester.ensureVisible(
          find.byKey(const Key('quick_entry_save_button')),
        );
        await tester.tap(find.byKey(const Key('quick_entry_save_button')));
        await tester.pumpAndSettle();

        expect(txRepo.posted.length, 1);
        expect(txRepo.posted.single.feePaisa, 0);
        expect(txRepo.posted.single.feeExpenseAccountId, isNull);
      },
    );

    testWidgets(
      'auto-selects MFS vs Bank charge category when source changes and submits fee',
      (WidgetTester tester) async {
        final LocalCacheService cache = await _testCache();
        final _FakeTransactionsRepo txRepo = _FakeTransactionsRepo(_metadata());

        await _pumpHost(
          tester,
          child: const QuickEntrySheet(initialKind: TxKind.transfer),
          cache: cache,
          txRepo: txRepo,
        );

        await tester.enterText(
          find.byKey(const Key('quick_entry_amount_input')),
          '10000',
        );
        await tester.enterText(
          find.byKey(const Key('quick_entry_fee_input')),
          '185',
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('transfer_fee_category_selector')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('transfer_total_deducted_summary')),
          findsOneWidget,
        );

        // Select bKash (MFS) -> auto-selects মোবাইল ব্যাংকিং ক্যাশ-আউট চার্জ
        final Finder bkashFrom =
            find.byKey(const Key('account_pill_acc-bkash')).first;
        await tester.ensureVisible(bkashFrom);
        await tester.tap(bkashFrom);
        await tester.pumpAndSettle();
        expect(
          find.descendant(
            of: find.byKey(const Key('transfer_fee_category_selector')),
            matching: find.text('মোবাইল ব্যাংকিং ক্যাশ-আউট চার্জ'),
          ),
          findsOneWidget,
        );

        // Switch source to Brac Bank (BANK) -> auto-selects ব্যাংক অ্যাকাউন্ট ও কার্ড চার্জ
        final Finder bankFrom =
            find.byKey(const Key('account_pill_acc-bank')).first;
        await tester.ensureVisible(bankFrom);
        await tester.tap(bankFrom);
        await tester.pumpAndSettle();
        expect(
          find.descendant(
            of: find.byKey(const Key('transfer_fee_category_selector')),
            matching: find.text('ব্যাংক অ্যাকাউন্ট ও কার্ড চার্জ'),
          ),
          findsOneWidget,
        );

        // Switch back to bKash and submit
        await tester.ensureVisible(bkashFrom);
        await tester.tap(bkashFrom);
        await tester.pumpAndSettle();

        await tester.ensureVisible(
          find.byKey(const Key('quick_entry_save_button')),
        );
        await tester.tap(find.byKey(const Key('quick_entry_save_button')));
        await tester.pumpAndSettle();

        expect(txRepo.posted.length, 1);
        final PostTransactionRequest req = txRepo.posted.single;
        expect(req.txKind, TxKind.transfer);
        expect(req.amountPaisa, 1000000);
        expect(req.feePaisa, 18500);
        expect(req.feeExpenseAccountId, 'cat-mfs-charge');
      },
    );

    testWidgets(
      'Split Transfer with fee validates and auto-fills against amount + fee',
      (WidgetTester tester) async {
        final LocalCacheService cache = await _testCache();
        final _FakeTransactionsRepo txRepo = _FakeTransactionsRepo(_metadata());

        await _pumpHost(
          tester,
          child: const QuickEntrySheet(initialKind: TxKind.transfer),
          cache: cache,
          txRepo: txRepo,
        );

        await tester.enterText(
          find.byKey(const Key('quick_entry_amount_input')),
          '10000',
        );
        await tester.enterText(
          find.byKey(const Key('quick_entry_fee_input')),
          '185',
        );
        await tester.pumpAndSettle();

        await tester.ensureVisible(
          find.byKey(const Key('toggle_split_payment_button')),
        );
        await tester.tap(find.byKey(const Key('toggle_split_payment_button')));
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('split_amount_input_0')),
          '7000',
        );
        await tester.pumpAndSettle();

        final TextField secondSplit = tester.widget<TextField>(
          find.byKey(const Key('split_amount_input_1')),
        );
        expect(secondSplit.controller?.text, '3185');

        await tester.ensureVisible(
          find.byKey(const Key('quick_entry_save_button')),
        );
        await tester.tap(find.byKey(const Key('quick_entry_save_button')));
        await tester.pumpAndSettle();

        expect(txRepo.posted.length, 1);
        final PostTransactionRequest req = txRepo.posted.single;
        expect(req.amountPaisa, 1000000);
        expect(req.feePaisa, 18500);
        expect(
          req.fundingSplits!
              .fold<int>(0, (int s, FundingSplitInput e) => s + e.amountPaisa),
          1018500,
        );
      },
    );

    testWidgets(
      'Editing a Transfer with fee prefills amount, fee, and fee category losslessly',
      (WidgetTester tester) async {
        final LocalCacheService cache = await _testCache();
        final _FakeTransactionsRepo txRepo = _FakeTransactionsRepo(_metadata());

        final JournalEntrySummary existing = JournalEntrySummary(
          id: 'je-tf-1',
          entryDate: DateTime(2026, 12, 16),
          txKind: TxKind.transfer,
          transferSubtype: TransferSubtype.selfTransfer,
          amountPaisa: 1000000,
          primaryAccountName: 'bKash',
          secondaryAccountName: 'হাতের টাকা',
          attributedMemberId: 'm-head',
          attributedMemberName: 'Rokibul Rabbi',
          createdByMemberId: 'm-head',
          createdAt: DateTime(2026, 12, 16, 6),
          feePaisa: 18500,
          feeAccountId: 'cat-mfs-charge',
          feeAccountName: 'মোবাইল ব্যাংকিং ক্যাশ-আউট চার্জ',
        );

        await _pumpHost(
          tester,
          child: QuickEntrySheet(editingEntry: existing),
          cache: cache,
          txRepo: txRepo,
        );

        final TextField amountField = tester.widget<TextField>(
          find.byKey(const Key('quick_entry_amount_input')),
        );
        final TextField feeField = tester.widget<TextField>(
          find.byKey(const Key('quick_entry_fee_input')),
        );
        expect(amountField.controller?.text, '10000');
        expect(feeField.controller?.text, '185');

        await tester.ensureVisible(
          find.byKey(const Key('quick_entry_save_button')),
        );
        await tester.tap(find.byKey(const Key('quick_entry_save_button')));
        await tester.pumpAndSettle();

        expect(txRepo.replaced.length, 1);
        final PostTransactionRequest? rep = txRepo.replaced.single.replacement;
        expect(rep, isNotNull);
        expect(rep!.amountPaisa, 1000000);
        expect(rep.feePaisa, 18500);
        expect(rep.feeExpenseAccountId, 'cat-mfs-charge');
      },
    );
  });

  group('TransactionDetailSheet & TransactionsScreen fee display tests', () {
    testWidgets('TransactionDetailSheet shows fee & total deducted when fee > 0',
        (WidgetTester tester) async {
      final LocalCacheService cache = await _testCache();
      final _FakeTransactionsRepo txRepo = _FakeTransactionsRepo(_metadata());

      final JournalEntrySummary entry = JournalEntrySummary(
        id: 'je-tf-2',
        entryDate: DateTime(2026, 12, 16),
        txKind: TxKind.transfer,
        transferSubtype: TransferSubtype.selfTransfer,
        amountPaisa: 1000000,
        primaryAccountName: 'bKash',
        secondaryAccountName: 'হাতের টাকা',
        attributedMemberId: 'm-head',
        attributedMemberName: 'Rokibul Rabbi',
        createdByMemberId: 'm-head',
        createdAt: DateTime(2026, 12, 16, 6),
        feePaisa: 18500,
        feeAccountId: 'cat-mfs-charge',
        feeAccountName: 'মোবাইল ব্যাংকিং ক্যাশ-আউট চার্জ',
      );

      await _pumpHost(
        tester,
        child: TransactionDetailSheet(entry: entry),
        cache: cache,
        txRepo: txRepo,
        locale: AppLocale.en,
      );

      expect(find.byKey(const Key('detail_transfer_fee_row')), findsOneWidget);
      expect(
        find.text('৳185 (মোবাইল ব্যাংকিং ক্যাশ-আউট চার্জ)'),
        findsOneWidget,
      );
      expect(find.text('Total Deducted'), findsOneWidget);
      expect(find.text('৳10,185'), findsOneWidget);
    });

    testWidgets('TransactionsScreen row displays fee cue and masks when hidden',
        (WidgetTester tester) async {
      final LocalCacheService cache = await _testCache();
      final JournalEntrySummary entry = JournalEntrySummary(
        id: 'je-tf-row',
        entryDate: DateTime.now(),
        txKind: TxKind.transfer,
        transferSubtype: TransferSubtype.selfTransfer,
        amountPaisa: 1000000,
        primaryAccountName: 'bKash',
        secondaryAccountName: 'হাতের টাকা',
        attributedMemberId: 'm-head',
        attributedMemberName: 'Rokibul Rabbi',
        createdByMemberId: 'm-head',
        createdAt: DateTime.now().toUtc(),
        feePaisa: 18500,
        feeAccountId: 'cat-mfs-charge',
        feeAccountName: 'মোবাইল ব্যাংকিং ক্যাশ-আউট চার্জ',
      );
      final _FakeTransactionsRepo txRepo = _FakeTransactionsRepo(
        _metadata(),
        entries: <JournalEntrySummary>[entry],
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
            planningRepositoryProvider.overrideWithValue(_FakePlanningRepo()),
            appLocaleProvider
                .overrideWith(() => _FixedLocaleNotifier(AppLocale.en)),
            privacyHideBalancesProvider.overrideWith(() => _FixedPrivacyNotifier(false)),
          ],
          child: MaterialApp(
            theme: AppTheme.lightTheme(),
            home: const Scaffold(body: TransactionsScreen()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('tx_row_fee_je-tf-row')), findsOneWidget);
      expect(find.text('+৳185 fee'), findsOneWidget);

      // Verify privacy mode masks the fee text too
      await tester.pumpWidget(
        ProviderScope(
          key: const Key('privacy_hidden_scope'),
          overrides: [
            localCacheServiceProvider.overrideWithValue(cache),
            supabaseClientProvider.overrideWithValue(null),
            authRepositoryProvider.overrideWithValue(_FakeAuthRepo()),
            onboardingRepositoryProvider
                .overrideWithValue(_FakeOnboardingRepo(_headContext())),
            transactionsRepositoryProvider.overrideWithValue(txRepo),
            planningRepositoryProvider.overrideWithValue(_FakePlanningRepo()),
            appLocaleProvider
                .overrideWith(() => _FixedLocaleNotifier(AppLocale.en)),
            privacyHideBalancesProvider.overrideWith(() => _FixedPrivacyNotifier(true)),
          ],
          child: MaterialApp(
            theme: AppTheme.lightTheme(),
            home: const Scaffold(body: TransactionsScreen()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('+৳•••••• fee'), findsOneWidget);
    });
  });
}
