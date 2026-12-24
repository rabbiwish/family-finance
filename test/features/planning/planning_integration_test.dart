import 'package:flutter/services.dart';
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
import 'package:family_finance/features/assets/assets_repository.dart';
import 'package:family_finance/features/auth/auth_repository.dart';
import 'package:family_finance/features/dashboard/dashboard_provider.dart';
import 'package:family_finance/features/onboarding/onboarding_repository.dart';
import 'package:family_finance/features/planning/planning_hub_screen.dart';
import 'package:family_finance/features/planning/planning_models.dart';
import 'package:family_finance/features/planning/planning_repository.dart';
import 'package:family_finance/features/planning/project_detail_screen.dart';
import 'package:family_finance/features/reports/pdf/monthly_report_pdf_builder.dart';
import 'package:family_finance/features/reports/reports_repository.dart';
import 'package:family_finance/features/reports/reports_screen.dart';
import 'package:family_finance/features/transactions/quick_entry_sheet.dart';
import 'package:family_finance/features/transactions/transactions_repository.dart';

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
  @override
  Future<DashboardSummary> fetchDashboardSummary({
    required String familyId,
    required String yearMonth,
  }) async {
    return DashboardSummary(
      yearMonth: yearMonth,
      totalAssetsPaisa: 144500000,
      totalLiabilitiesPaisa: 20000000,
      netWorthPaisa: 124500000,
      prevMonthNetWorthPaisa: 115000000,
      monthIncomePaisa: 9500000,
      monthExpensePaisa: 5200000,
      monthSurplusPaisa: 4300000,
      accounts: const <FamilyAccount>[
        FamilyAccount(
          id: 'acc-cash-head',
          name: 'হাতের টাকা - রকিব',
          accountType: AccountType.asset,
          subtype: AccountSubtype.cash,
          ownerMemberId: 'mem-head',
          ownerDisplayName: 'রকিব',
          balancePaisa: 5000000,
        ),
      ],
      spendingByCategory: const <CategoryAmount>[
        CategoryAmount(
          accountId: 'cat-food',
          name: 'বাজার ও খাবার',
          amountPaisa: 1200000,
        ),
      ],
      recentEntries: const <JournalEntrySummary>[],
    );
  }
}

class _FakeTransactionsRepository implements TransactionsRepository {
  _FakeTransactionsRepository(this.metadata);

  final FamilyLedgerMetadata metadata;
  final List<PostTransactionRequest> postedRequests = <PostTransactionRequest>[];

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
    postedRequests.add(request);
    return 'je-posted-${postedRequests.length}';
  }

  @override
  Future<String> voidOrReplaceTransaction({
    required String entryId,
    String? newClientTxId,
    PostTransactionRequest? replacement,
  }) async =>
      'je-replaced-1';
}

class _FakeReportsRepository implements ReportsRepository {
  _FakeReportsRepository(this.report);

  final MonthlyReportData report;

  @override
  Future<MonthlyReportData> fetchMonthlyReport({
    required String familyId,
    required String yearMonth,
  }) async =>
      report;
}

class _FakeAssetsAndSettingsRepository implements AssetsAndSettingsRepository {
  @override
  Future<void> deleteAccount(String accountId) async {
    deletedAccountIds.add(accountId);
  }

  final List<String> deletedAccountIds = <String>[];

  @override
  Future<void> resetAllFinancialData(String familyId) async {
    resetCalls.add(familyId);
  }

  final List<String> resetCalls = <String>[];

  @override
  Future<String> createAccount({
    required String familyId,
    required String name,
    required AccountType accountType,
    required AccountSubtype subtype,
    String? ownerMemberId,
    int openingBalancePaisa = 0,
    DateTime? openingDate,
    String? clientTxId,
    String? categoryGroup,
    String? cardColor,
  }) async =>
      'acc-new';

  @override
  Future<FamilyInvitePayload> createFamilyInvite(String familyId) async =>
      FamilyInvitePayload(
        inviteId: 'inv-1',
        token: 'a' * 64,
        expiresAt: DateTime.now().toUtc().add(const Duration(minutes: 15)),
      );

  @override
  Future<FamilyLockSummary> fetchLockedMonths(String familyId) async =>
      FamilyLockSummary(lockedYearMonths: const <String>[]);

  @override
  Future<void> removeFamilyMember(String memberId) async {}

  @override
  Future<String> revalueAsset({
    required String accountId,
    required String clientTxId,
    required DateTime entryDate,
    required int newValuePaisa,
    String description = '',
  }) async =>
      'je-reval';

  @override
  Future<void> revokeFamilyInvite(String inviteId) async {}

  @override
  Future<void> toggleMonthLock({
    required String familyId,
    required String yearMonth,
    required bool lock,
  }) async {}

  @override
  Future<void> updateAccount({
    required String accountId,
    required String name,
    required bool isArchived,
    String? categoryGroup,
    String? cardColor,
    String? ownerMemberId,
    bool updateOwner = false,
  }) async {}

  @override
  Future<void> updateFamilySettings({
    required String familyId,
    required String name,
    required String currencyCode,
    required String currencySymbol,
  }) async {}
}

class _FakePlanningRepository implements PlanningRepository {
  _FakePlanningRepository({
    MonthlyBudgetsOverview? budgets,
    List<FamilyProject>? projects,
    this.budgetsError,
  })  : _budgets = budgets ?? _sampleBudgets('2026-12'),
        _projects = projects ?? _sampleProjects();

  final MonthlyBudgetsOverview _budgets;
  final List<FamilyProject> _projects;
  Object? budgetsError;

  int fetchBudgetsCalls = 0;
  int fetchProjectsCalls = 0;
  final List<({String entryId, String? projectId, String? projectTaskId})>
      tagEntryCalls =
      <({String entryId, String? projectId, String? projectTaskId})>[];

  @override
  Future<MonthlyBudgetsOverview> fetchMonthlyBudgets(
    String familyId,
    String yearMonth,
  ) async {
    fetchBudgetsCalls++;
    if (budgetsError != null) {
      throw budgetsError!;
    }
    return MonthlyBudgetsOverview(
      yearMonth: yearMonth,
      totalBudgetPaisa: _budgets.totalBudgetPaisa,
      totalSpentPaisa: _budgets.totalSpentPaisa,
      categories: _budgets.categories,
    );
  }

  @override
  Future<String?> upsertMonthlyBudget({
    required String familyId,
    required String yearMonth,
    required String accountId,
    required int budgetPaisa,
  }) async =>
      'mb-1';

  @override
  Future<int> copyPreviousMonthBudgets({
    required String familyId,
    required String targetYearMonth,
  }) async =>
      0;

  @override
  Future<List<FamilyProject>> fetchProjectsOverview(String familyId) async {
    fetchProjectsCalls++;
    return _projects;
  }

  @override
  Future<String> createProject({
    required String familyId,
    required String name,
    String description = '',
    int budgetPaisa = 0,
    DateTime? targetDate,
  }) async =>
      'proj-new';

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
      'task-new';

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
  }) async {
    tagEntryCalls.add((
      entryId: entryId,
      projectId: projectId,
      projectTaskId: projectTaskId,
    ));
  }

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
      'sli-1';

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

class _FixedYearMonthNotifier extends SelectedYearMonthNotifier {
  _FixedYearMonthNotifier(this._initial);

  final String _initial;

  @override
  String build() => _initial;
}

const Family _sampleFamily = Family(
  id: 'fam-1',
  name: 'রহমান পরিবার',
  currencyCode: 'BDT',
  currencySymbol: '৳',
);

const FamilyMember _headMember = FamilyMember(
  id: 'mem-head',
  familyId: 'fam-1',
  userId: 'user-head',
  displayName: 'রকিব',
  role: MemberRole.head,
  isActive: true,
);

FamilyLedgerMetadata _sampleMetadata() {
  return const FamilyLedgerMetadata(
    accounts: <FamilyAccount>[
      FamilyAccount(
        id: 'acc-cash-head',
        name: 'হাতের টাকা - রকিব',
        accountType: AccountType.asset,
        subtype: AccountSubtype.cash,
        ownerMemberId: 'mem-head',
        ownerDisplayName: 'রকিব',
        balancePaisa: 5000000, // ৳50,000 so negative-balance dialog stays quiet
      ),
      FamilyAccount(
        id: 'cat-food',
        name: 'বাজার ও খাবার',
        accountType: AccountType.expense,
        subtype: AccountSubtype.category,
      ),
      FamilyAccount(
        id: 'cat-med',
        name: 'চিকিৎসা ও ওষুধ',
        accountType: AccountType.expense,
        subtype: AccountSubtype.category,
      ),
    ],
    members: <FamilyMember>[_headMember],
    maxLockedMonthEnd: null,
  );
}

MonthlyBudgetsOverview _sampleBudgets(String yearMonth) {
  return MonthlyBudgetsOverview(
    yearMonth: yearMonth,
    totalBudgetPaisa: 2000000, // ৳20,000
    totalSpentPaisa: 1200000, // ৳12,000
    categories: const <MonthlyBudgetCategory>[
      MonthlyBudgetCategory(
        accountId: 'cat-food',
        name: 'বাজার ও খাবার',
        budgetPaisa: 1500000, // ৳15,000
        spentPaisa: 1200000, // ৳12,000
      ),
      MonthlyBudgetCategory(
        accountId: 'cat-med',
        name: 'চিকিৎসা ও ওষুধ',
        budgetPaisa: 500000, // ৳5,000
        spentPaisa: 0,
      ),
    ],
  );
}

List<FamilyProject> _sampleProjects() {
  return <FamilyProject>[
    FamilyProject(
      id: 'proj-1',
      name: 'কক্সবাজার পারিবারিক ভ্রমণ',
      description: 'ডিসেম্বর শীতকালীন ভ্রমণ',
      budgetPaisa: 3000000,
      spentPaisa: 1200000,
      targetDate: DateTime(2026, 12, 25),
      status: 'ACTIVE',
      createdAt: DateTime.utc(2026, 12, 1),
      tasks: const <ProjectTaskItem>[
        ProjectTaskItem(
          id: 'task-1',
          name: 'হোটেল বুকিং',
          budgetPaisa: 1500000,
          spentPaisa: 1200000,
          isCompleted: false,
          sortOrder: 1,
        ),
        ProjectTaskItem(
          id: 'task-2',
          name: 'যাতায়াত টিকিট',
          budgetPaisa: 800000,
          spentPaisa: 0,
          isCompleted: true,
          sortOrder: 2,
        ),
      ],
    ),
  ];
}

MonthlyReportData _sampleReport({String yearMonth = '2026-12'}) {
  return MonthlyReportData(
    yearMonth: yearMonth,
    isLocked: false,
    monthIncomePaisa: 9500000,
    monthExpensePaisa: 5200000,
    monthSurplusPaisa: 4300000,
    prevNetWorthPaisa: 110000000,
    endTotalAssetsPaisa: 144500000,
    endTotalLiabilitiesPaisa: 20000000,
    endTotalEquityPaisa: 124500000,
    endNetWorthPaisa: 124500000,
    isBalanced: true,
    incomeByCategory: const <CategoryAmount>[
      CategoryAmount(
        accountId: 'inc-1',
        name: 'বেতন',
        amountPaisa: 9500000,
      ),
    ],
    spentExpenseCategories: const <CategoryAmount>[
      CategoryAmount(
        accountId: 'cat-food',
        name: 'বাজার ও খাবার',
        amountPaisa: 5200000,
      ),
    ],
    unspentExpenseCategories: const <UnspentCategory>[
      UnspentCategory(accountId: 'cat-med', name: 'চিকিৎসা ও ওষুধ'),
    ],
    memberSummary: const <MemberActivitySummary>[
      MemberActivitySummary(
        memberId: 'mem-head',
        displayName: 'রকিব',
        isActive: true,
        incomePaisa: 9500000,
        expensePaisa: 5200000,
        internalTransferSentPaisa: 0,
        internalTransferReceivedPaisa: 0,
      ),
    ],
    balanceSheetAccounts: const <FamilyAccount>[
      FamilyAccount(
        id: 'acc-cash-head',
        name: 'হাতের টাকা - রকিব',
        accountType: AccountType.asset,
        subtype: AccountSubtype.cash,
        ownerMemberId: 'mem-head',
        ownerDisplayName: 'রকিব',
        balancePaisa: 144500000,
      ),
    ],
    sixMonthTrend: const <MonthlyTrendPoint>[
      MonthlyTrendPoint(
        yearMonth: '2026-11',
        incomePaisa: 9000000,
        expensePaisa: 5000000,
        netWorthPaisa: 110000000,
      ),
      MonthlyTrendPoint(
        yearMonth: '2026-12',
        incomePaisa: 9500000,
        expensePaisa: 5200000,
        netWorthPaisa: 124500000,
      ),
    ],
  );
}

Future<LocalCacheService> _createCache([
  Map<String, Object> initialValues = const <String, Object>{'app_locale': 'bn'},
]) async {
  SharedPreferences.setMockInitialValues(initialValues);
  final SharedPreferences prefs = await SharedPreferences.getInstance();
  return LocalCacheService(prefs);
}

List<dynamic> _buildOverrides({
  required LocalCacheService cache,
  required _FakeTransactionsRepository txRepo,
  required _FakePlanningRepository planningRepo,
  String yearMonth = '2026-12',
}) {
  return [
    localCacheServiceProvider.overrideWithValue(cache),
    authRepositoryProvider.overrideWithValue(
      _FakeAuthRepository(
        const AuthUserSnapshot(
          id: 'user-head',
          email: 'head@example.com',
          displayName: 'রকিব',
        ),
      ),
    ),
    onboardingRepositoryProvider.overrideWithValue(
      _FakeOnboardingRepository(
        const ActiveFamilyContext(family: _sampleFamily, member: _headMember),
      ),
    ),
    dashboardRepositoryProvider.overrideWithValue(_FakeDashboardRepository()),
    transactionsRepositoryProvider.overrideWithValue(txRepo),
    reportsRepositoryProvider
        .overrideWithValue(_FakeReportsRepository(_sampleReport(yearMonth: yearMonth))),
    assetsAndSettingsRepositoryProvider
        .overrideWithValue(_FakeAssetsAndSettingsRepository()),
    planningRepositoryProvider.overrideWithValue(planningRepo),
    selectedYearMonthProvider.overrideWith(
      () => _FixedYearMonthNotifier(yearMonth),
    ),
  ];
}

void main() {
  group('Planning Integration', () {
    testWidgets(
      '1. DashboardScreen renders 3 Quick Actions without overflow on 360px screen and routes to /planning?tab=0|1|2',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(360, 740);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final LocalCacheService cache = await _createCache();
        final _FakeTransactionsRepository txRepo =
            _FakeTransactionsRepository(_sampleMetadata());
        final _FakePlanningRepository planningRepo = _FakePlanningRepository();

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              ..._buildOverrides(
                cache: cache,
                txRepo: txRepo,
                planningRepo: planningRepo,
              ),
            ],
            child: const FamilyFinanceApp(),
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.byKey(const Key('quick_action_budgets')), findsOneWidget);
        expect(find.byKey(const Key('quick_action_projects')), findsOneWidget);
        expect(find.byKey(const Key('quick_action_shopping')), findsOneWidget);
        expect(find.text('মাসিক বাজেট'), findsOneWidget);
        expect(find.text('প্রোজেক্ট'), findsOneWidget);
        expect(find.text('বাজারের লিস্ট'), findsOneWidget);

        // Tap Budgets -> /planning?tab=0
        await tester.tap(find.byKey(const Key('quick_action_budgets')));
        await tester.pumpAndSettle();
        expect(find.byType(PlanningHubScreen), findsOneWidget);
        expect(
          find.byKey(const Key('overall_budget_summary_card')),
          findsOneWidget,
        );

        await tester.pageBack();
        await tester.pumpAndSettle();

        // Tap Projects -> /planning?tab=1
        await tester.tap(find.byKey(const Key('quick_action_projects')));
        await tester.pumpAndSettle();
        expect(find.byType(PlanningHubScreen), findsOneWidget);
        expect(find.text('কক্সবাজার পারিবারিক ভ্রমণ'), findsOneWidget);

        await tester.pageBack();
        await tester.pumpAndSettle();

        // Tap Shopping -> /planning?tab=2
        await tester.tap(find.byKey(const Key('quick_action_shopping')));
        await tester.pumpAndSettle();
        expect(find.byType(PlanningHubScreen), findsOneWidget);
        expect(find.byKey(const Key('create_shopping_list_button')), findsOneWidget);
      },
    );

    testWidgets(
      '2. QuickEntrySheet shows soft Over-Budget Warning dialog when expense exceeds category budget and handles offline budget fallback',
      (WidgetTester tester) async {
        final LocalCacheService cache = await _createCache();
        final _FakeTransactionsRepository txRepo =
            _FakeTransactionsRepository(_sampleMetadata());
        final _FakePlanningRepository planningRepo = _FakePlanningRepository();

        final DateTime now = DateTime.now();
        final String currentYm =
            '${now.year.toString().padLeft(4, '0')}-${now.month.toString().padLeft(2, '0')}';

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              ..._buildOverrides(
                cache: cache,
                txRepo: txRepo,
                planningRepo: planningRepo,
                yearMonth: currentYm,
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme(),
              home: Builder(
                builder: (BuildContext context) => Scaffold(
                  body: ElevatedButton(
                    onPressed: () => showQuickEntrySheet(context),
                    child: const Text('Open'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();

        // Category 'বাজার ও খাবার' has budget ৳15,000 and spent ৳12,000.
        // Entering ৳5,000 projects total spent ৳17,000 > ৳15,000.
        await tester.ensureVisible(find.byKey(const Key('quick_chip_5000')));
        await tester.tap(find.byKey(const Key('quick_chip_5000')));
        await tester.pumpAndSettle();

        await tester.ensureVisible(find.byKey(const Key('category_tile_cat-food')));
        await tester.tap(find.byKey(const Key('category_tile_cat-food')));
        await tester.pumpAndSettle();
        await tester.ensureVisible(
          find.byKey(const Key('quick_entry_save_button')),
        );
        await tester.tap(find.byKey(const Key('quick_entry_save_button')));
        await tester.pumpAndSettle();

        expect(find.text('বাজেট সতর্কতা'), findsOneWidget);
        expect(find.text('৳১৫,০০০'), findsOneWidget);
        expect(find.text('৳১২,০০০'), findsOneWidget);
        expect(find.text('৳১৭,০০০'), findsOneWidget);
        expect(txRepo.postedRequests, isEmpty);

        // Cancel keeps sheet open without posting
        await tester.tap(find.byKey(const Key('over_budget_cancel_button')));
        await tester.pumpAndSettle();
        expect(txRepo.postedRequests, isEmpty);
        expect(find.byType(QuickEntrySheet), findsOneWidget);

        // Proceed posts transaction
        await tester.tap(find.byKey(const Key('quick_entry_save_button')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('over_budget_proceed_button')));
        await tester.pumpAndSettle();

        expect(txRepo.postedRequests, hasLength(1));
        expect(txRepo.postedRequests.single.amountPaisa, 500000);
        expect(find.byType(QuickEntrySheet), findsNothing);

        // Budget fetch failure must NEVER block posting
        planningRepo.budgetsError = Exception('Offline');
        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.byKey(const Key('quick_chip_500')));
        await tester.tap(find.byKey(const Key('quick_chip_500')));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.byKey(const Key('category_tile_cat-food')));
        await tester.tap(find.byKey(const Key('category_tile_cat-food')));
        await tester.pumpAndSettle();
        await tester.ensureVisible(
          find.byKey(const Key('quick_entry_save_button')),
        );
        await tester.tap(find.byKey(const Key('quick_entry_save_button')));
        await tester.pumpAndSettle();

        expect(txRepo.postedRequests, hasLength(2));
        expect(txRepo.postedRequests[1].amountPaisa, 50000);
      },
    );

    testWidgets(
      '3. QuickEntrySheet tags project/task when selected and ProjectDetailScreen + খরচ pre-fills initialProjectId & initialProjectTaskId',
      (WidgetTester tester) async {
        final LocalCacheService cache = await _createCache();
        final _FakeTransactionsRepository txRepo =
            _FakeTransactionsRepository(_sampleMetadata());
        final _FakePlanningRepository planningRepo = _FakePlanningRepository();

        final DateTime now = DateTime.now();
        final String currentYm =
            '${now.year.toString().padLeft(4, '0')}-${now.month.toString().padLeft(2, '0')}';

        // Part A: manual selection of Project & Task in QuickEntrySheet
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              ..._buildOverrides(
                cache: cache,
                txRepo: txRepo,
                planningRepo: planningRepo,
                yearMonth: currentYm,
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme(),
              home: Builder(
                builder: (BuildContext context) => Scaffold(
                  body: ElevatedButton(
                    onPressed: () => showQuickEntrySheet(context),
                    child: const Text('Open'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();

        expect(find.text('প্রোজেক্ট / টাস্ক (ঐচ্ছিক)'), findsOneWidget);
        await tester.ensureVisible(
          find.byKey(const Key('quick_entry_project_dropdown')),
        );
        await tester.tap(find.byKey(const Key('quick_entry_project_dropdown')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('কক্সবাজার পারিবারিক ভ্রমণ').last);
        await tester.pumpAndSettle();

        await tester.ensureVisible(
          find.byKey(const Key('quick_entry_task_dropdown')),
        );
        await tester.tap(find.byKey(const Key('quick_entry_task_dropdown')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('হোটেল বুকিং').last);
        await tester.pumpAndSettle();

        await tester.ensureVisible(find.byKey(const Key('quick_chip_1000')));
        await tester.tap(find.byKey(const Key('quick_chip_1000')));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.byKey(const Key('category_tile_cat-food')));
        await tester.tap(find.byKey(const Key('category_tile_cat-food')));
        await tester.pumpAndSettle();
        await tester.ensureVisible(
          find.byKey(const Key('quick_entry_save_button')),
        );
        await tester.tap(find.byKey(const Key('quick_entry_save_button')));
        await tester.pumpAndSettle();

        expect(txRepo.postedRequests, hasLength(1));
        expect(planningRepo.tagEntryCalls, hasLength(1));
        expect(planningRepo.tagEntryCalls.single.entryId, 'je-posted-1');
        expect(planningRepo.tagEntryCalls.single.projectId, 'proj-1');
        expect(planningRepo.tagEntryCalls.single.projectTaskId, 'task-1');

        // Part B: ProjectDetailScreen "+ খরচ" launches QuickEntrySheet pre-tagged
        await tester.pumpWidget(
          ProviderScope(
            key: const ValueKey<String>('project-detail-scope'),
            overrides: [
              ..._buildOverrides(
                cache: cache,
                txRepo: txRepo,
                planningRepo: planningRepo,
                yearMonth: currentYm,
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme(),
              home: const ProjectDetailScreen(projectId: 'proj-1'),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final int projectsFetchCountBefore = planningRepo.fetchProjectsCalls;

        await tester.tap(find.byKey(const Key('add_task_expense_task-1')));
        await tester.pumpAndSettle();

        expect(find.byType(QuickEntrySheet), findsOneWidget);
        final DropdownButtonFormField<String?> projectField =
            tester.widget<DropdownButtonFormField<String?>>(
          find.byKey(const Key('quick_entry_project_dropdown')),
        );
        final DropdownButtonFormField<String?> taskField =
            tester.widget<DropdownButtonFormField<String?>>(
          find.byKey(const Key('quick_entry_task_dropdown')),
        );
        expect(projectField.initialValue, 'proj-1');
        expect(taskField.initialValue, 'task-1');
        expect(find.text('কক্সবাজার পারিবারিক ভ্রমণ'), findsWidgets);
        expect(find.text('হোটেল বুকিং'), findsWidgets);

        await tester.ensureVisible(find.byKey(const Key('quick_chip_500')));
        await tester.tap(find.byKey(const Key('quick_chip_500')));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.byKey(const Key('category_tile_cat-food')));
        await tester.tap(find.byKey(const Key('category_tile_cat-food')));
        await tester.pumpAndSettle();
        await tester.ensureVisible(
          find.byKey(const Key('quick_entry_save_button')),
        );
        await tester.tap(find.byKey(const Key('quick_entry_save_button')));
        await tester.pumpAndSettle();

        expect(txRepo.postedRequests, hasLength(2));
        expect(planningRepo.tagEntryCalls, hasLength(2));
        expect(planningRepo.tagEntryCalls[1].entryId, 'je-posted-2');
        expect(planningRepo.tagEntryCalls[1].projectId, 'proj-1');
        expect(planningRepo.tagEntryCalls[1].projectTaskId, 'task-1');
        expect(
          planningRepo.fetchProjectsCalls,
          greaterThan(projectsFetchCountBefore),
        );
      },
    );

    testWidgets(
      '4. ReportsScreen renders Planning shortcut and Budget vs. Actual card on 360px, forwards budgets to PDF, and handles budget errors gracefully',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(360, 740);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final LocalCacheService cache = await _createCache();
        final _FakeTransactionsRepository txRepo =
            _FakeTransactionsRepository(_sampleMetadata());
        final _FakePlanningRepository planningRepo = _FakePlanningRepository();

        const MethodChannel printingChannel = MethodChannel('net.nfet.printing');
        String? capturedHtml;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
          printingChannel,
          (MethodCall call) async {
            if (call.method == 'convertHtml') {
              final Map<dynamic, dynamic> args =
                  call.arguments as Map<dynamic, dynamic>;
              capturedHtml = args['html'] as String?;
              final int jobId = args['job'] as int;
              final ByteData msg =
                  const StandardMethodCodec().encodeMethodCall(
                MethodCall(
                  'onHtmlRendered',
                  <String, dynamic>{
                    'job': jobId,
                    'doc': Uint8List.fromList(<int>[0x25, 0x50, 0x44, 0x46]),
                  },
                ),
              );
              await TestDefaultBinaryMessengerBinding
                  .instance.defaultBinaryMessenger
                  .handlePlatformMessage(
                'net.nfet.printing',
                msg,
                (_) {},
              );
            } else {
              throw PlatformException(
                code: 'TEST_LAYOUT_UNAVAILABLE',
                message: 'Print UI unavailable in widget test',
              );
            }
            return null;
          },
        );
        addTearDown(() {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(printingChannel, null);
        });

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              ..._buildOverrides(
                cache: cache,
                txRepo: txRepo,
                planningRepo: planningRepo,
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme(),
              home: const Scaffold(body: ReportsScreen()),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(
          find.byKey(const Key('reports_planning_shortcut')),
          findsOneWidget,
        );
        expect(find.text('বাজেট ও প্রোজেক্ট'), findsOneWidget);
        expect(
          find.byKey(const Key('reports_budget_vs_actual_card')),
          findsOneWidget,
        );
        expect(find.text('মাসিক বাজেট বনাম প্রকৃত খরচ'), findsOneWidget);
        expect(find.text('৬০% ব্যবহৃত'), findsOneWidget);

        // Exporting PDF from ReportsScreen forwards loaded budgets into HTML
        await tester.tap(find.byKey(const Key('export_pdf_button')));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pumpAndSettle();
        expect(capturedHtml, isNotNull);
        expect(
          capturedHtml,
          contains('কোথায় খরচ হলো ও বাজেট'),
        );
        // Spent comes from the report (৳52,000), so the row and total agree.
        expect(capturedHtml, contains('৩৪৬.৭%'));

        // When budgets fail to load, ReportsScreen renders without errors
        final _FakePlanningRepository failingPlanningRepo =
            _FakePlanningRepository(budgetsError: Exception('Offline'));
        await tester.pumpWidget(
          ProviderScope(
            key: const ValueKey<String>('reports-budget-error-scope'),
            overrides: [
              ..._buildOverrides(
                cache: cache,
                txRepo: txRepo,
                planningRepo: failingPlanningRepo,
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme(),
              home: const Scaffold(body: ReportsScreen()),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(
          find.byKey(const Key('reports_planning_shortcut')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('reports_budget_vs_actual_card')),
          findsNothing,
        );
      },
    );

    test(
      '5. MonthlyReportPdfBuilder.buildHtml renders Budget vs. Actual cleanly with HTML escaping and zero NaN',
      () {
        final MonthlyReportData report = _sampleReport();
        const MonthlyBudgetsOverview budgets = MonthlyBudgetsOverview(
          yearMonth: '2026-12',
          totalBudgetPaisa: 2000000, // ৳20,000
          totalSpentPaisa: 2050000, // ৳20,500 (over budget by ৳500)
          categories: <MonthlyBudgetCategory>[
            MonthlyBudgetCategory(
              accountId: 'cat-food',
              name: 'বাজার ও খাবার',
              budgetPaisa: 1500000, // ৳15,000
              spentPaisa: 1200000, // ৳12,000 -> 80%
            ),
            MonthlyBudgetCategory(
              accountId: 'cat-transport',
              name: 'যাতায়াত & <script>alert(1)</script>',
              budgetPaisa: 500000, // ৳5,000
              spentPaisa: 750000, // ৳7,500 -> 150%, বেশি ৳2,500
            ),
            MonthlyBudgetCategory(
              accountId: 'cat-misc',
              name: 'অন্যান্য',
              budgetPaisa: 0, // Zero budget edge case -> no NaN/Infinity
              spentPaisa: 100000,
            ),
          ],
        );

        final String html = MonthlyReportPdfBuilder.buildHtml(
          report,
          familyName: 'রহমান পরিবার',
          currencySymbol: '৳',
          locale: AppLocale.bn,
          bengaliRegularBase64: 'AAA',
          bengaliBoldBase64: 'BBB',
          interRegularBase64: 'CCC',
          interBoldBase64: 'DDD',
          generatedAt: DateTime(2026, 12, 31),
          budgets: budgets,
        );

        expect(html, contains('কোথায় খরচ হলো ও বাজেট'));
        expect(html, contains('বাজার ও খাবার'));
        // Spent comes from the report (৳52,000), so the row and total agree.
        expect(html, contains('৩৪৬.৭%'));
        expect(html, contains('৳৩৭,০০০ বেশি'));
        expect(html, contains('১৫০%'));
        expect(html, contains('৳২,৫০০ বেশি'));
        expect(html, contains('যাতায়াত &amp; &lt;script&gt;alert(1)&lt;/script&gt;'));
        expect(html, isNot(contains('<script>alert(1)</script>')));
        expect(html, isNot(contains('NaN')));
        expect(html, isNot(contains('Infinity')));

        // Backwards compatibility when budgets is omitted or zero
        final String htmlWithoutBudgets = MonthlyReportPdfBuilder.buildHtml(
          report,
          familyName: 'রহমান পরিবার',
          currencySymbol: '৳',
          locale: AppLocale.bn,
          bengaliRegularBase64: 'AAA',
          bengaliBoldBase64: 'BBB',
          interRegularBase64: 'CCC',
          interBoldBase64: 'DDD',
        );
        expect(
          htmlWithoutBudgets,
          isNot(contains('কোথায় খরচ হলো ও বাজেট')),
        );
      },
    );
  });
}
