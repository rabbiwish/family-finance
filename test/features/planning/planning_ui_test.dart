import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:family_finance/app.dart';
import 'package:family_finance/core/cache/local_cache_service.dart';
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
import 'package:family_finance/features/planning/shopping_list_detail_screen.dart';
import 'package:family_finance/features/reports/reports_repository.dart';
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
  _FakeOnboardingRepository(this.context);

  ActiveFamilyContext? context;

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

class _FakeTransactionsRepository implements TransactionsRepository {
  _FakeTransactionsRepository(this.metadata);

  final FamilyLedgerMetadata metadata;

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
  Future<String> postTransaction(PostTransactionRequest request) async =>
      'je-1';

  @override
  Future<String> voidOrReplaceTransaction({
    required String entryId,
    String? newClientTxId,
    PostTransactionRequest? replacement,
  }) async =>
      entryId;
}

class _FakeDashboardRepository implements DashboardRepository {
  @override
  Future<DashboardSummary> fetchDashboardSummary({
    required String familyId,
    required String yearMonth,
  }) async {
    return DashboardSummary(
      yearMonth: yearMonth,
      totalAssetsPaisa: 0,
      totalLiabilitiesPaisa: 0,
      netWorthPaisa: 0,
      prevMonthNetWorthPaisa: 0,
      monthIncomePaisa: 0,
      monthExpensePaisa: 0,
      monthSurplusPaisa: 0,
      accounts: const <FamilyAccount>[],
      spendingByCategory: const <CategoryAmount>[],
      recentEntries: const <JournalEntrySummary>[],
    );
  }
}

class _FakeReportsRepository implements ReportsRepository {
  @override
  Future<MonthlyReportData> fetchMonthlyReport({
    required String familyId,
    required String yearMonth,
  }) async {
    return MonthlyReportData(
      yearMonth: yearMonth,
      isLocked: false,
      monthIncomePaisa: 0,
      monthExpensePaisa: 0,
      monthSurplusPaisa: 0,
      prevNetWorthPaisa: 0,
      endTotalAssetsPaisa: 0,
      endTotalLiabilitiesPaisa: 0,
      endTotalEquityPaisa: 0,
      endNetWorthPaisa: 0,
      isBalanced: true,
      incomeByCategory: const <CategoryAmount>[],
      spentExpenseCategories: const <CategoryAmount>[],
      unspentExpenseCategories: const <UnspentCategory>[],
      memberSummary: const <MemberActivitySummary>[],
      balanceSheetAccounts: const <FamilyAccount>[],
      sixMonthTrend: const <MonthlyTrendPoint>[],
    );
  }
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
    List<FamilyShoppingList>? shoppingLists,
  })  : _budgets = budgets ?? _sampleBudgets('2026-12'),
        _projects = projects ?? _sampleProjects(),
        _shoppingLists = shoppingLists ?? _sampleShoppingLists();

  MonthlyBudgetsOverview _budgets;
  List<FamilyProject> _projects;
  List<FamilyShoppingList> _shoppingLists;

  int copyPrevMonthCalls = 0;
  int upsertBudgetCalls = 0;
  int? lastUpsertedBudgetPaisa;
  int createProjectCalls = 0;
  String? lastCreatedProjectName;
  int updateTaskCalls = 0;
  bool? lastTaskCompleted;
  int createShoppingListCalls = 0;
  String? lastCreatedShoppingTitle;
  int postShoppingListCalls = 0;
  String? lastPostedListId;
  String? lastPostedFromAccountId;
  String? lastPostedClientTxId;

  @override
  Future<MonthlyBudgetsOverview> fetchMonthlyBudgets(
    String familyId,
    String yearMonth,
  ) async {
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
  }) async {
    upsertBudgetCalls++;
    lastUpsertedBudgetPaisa = budgetPaisa;
    final List<MonthlyBudgetCategory> updated = _budgets.categories.map((c) {
      if (c.accountId == accountId) {
        return MonthlyBudgetCategory(
          accountId: c.accountId,
          name: c.name,
          budgetPaisa: budgetPaisa,
          spentPaisa: c.spentPaisa,
        );
      }
      return c;
    }).toList();
    final int totalBudget = updated.fold<int>(
      0,
      (int sum, MonthlyBudgetCategory c) => sum + c.budgetPaisa,
    );
    _budgets = MonthlyBudgetsOverview(
      yearMonth: yearMonth,
      totalBudgetPaisa: totalBudget,
      totalSpentPaisa: _budgets.totalSpentPaisa,
      categories: updated,
    );
    return budgetPaisa == 0 ? null : 'mb-1';
  }

  @override
  Future<int> copyPreviousMonthBudgets({
    required String familyId,
    required String targetYearMonth,
  }) async {
    copyPrevMonthCalls++;
    return 2;
  }

  @override
  Future<List<FamilyProject>> fetchProjectsOverview(String familyId) async =>
      _projects;

  @override
  Future<String> createProject({
    required String familyId,
    required String name,
    String description = '',
    int budgetPaisa = 0,
    DateTime? targetDate,
  }) async {
    createProjectCalls++;
    lastCreatedProjectName = name;
    final FamilyProject created = FamilyProject(
      id: 'proj-new-$createProjectCalls',
      name: name,
      description: description,
      budgetPaisa: budgetPaisa,
      spentPaisa: 0,
      targetDate: targetDate,
      status: 'ACTIVE',
      createdAt: DateTime.utc(2026, 12, 5),
      tasks: const <ProjectTaskItem>[],
    );
    _projects = <FamilyProject>[created, ..._projects];
    return created.id;
  }

  @override
  Future<void> updateProject({
    required String projectId,
    required String name,
    String description = '',
    int budgetPaisa = 0,
    DateTime? targetDate,
    required String status,
  }) async {
    _projects = _projects.map((FamilyProject p) {
      if (p.id != projectId) {
        return p;
      }
      return FamilyProject(
        id: p.id,
        name: name,
        description: description,
        budgetPaisa: budgetPaisa,
        spentPaisa: p.spentPaisa,
        targetDate: targetDate,
        status: status,
        createdAt: p.createdAt,
        tasks: p.tasks,
      );
    }).toList();
  }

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
  }) async {
    updateTaskCalls++;
    lastTaskCompleted = isCompleted;
    _projects = _projects.map((FamilyProject p) {
      return FamilyProject(
        id: p.id,
        name: p.name,
        description: p.description,
        budgetPaisa: p.budgetPaisa,
        spentPaisa: p.spentPaisa,
        targetDate: p.targetDate,
        status: p.status,
        createdAt: p.createdAt,
        tasks: p.tasks.map((ProjectTaskItem t) {
          if (t.id != taskId) {
            return t;
          }
          return ProjectTaskItem(
            id: t.id,
            name: name,
            budgetPaisa: budgetPaisa,
            spentPaisa: t.spentPaisa,
            isCompleted: isCompleted,
            sortOrder: t.sortOrder,
          );
        }).toList(),
      );
    }).toList();
  }

  @override
  Future<void> tagEntryProject({
    required String entryId,
    String? projectId,
    String? projectTaskId,
  }) async {}

  @override
  Future<List<FamilyShoppingList>> fetchShoppingLists(String familyId) async =>
      _shoppingLists;

  @override
  Future<String> createShoppingList({
    required String familyId,
    required String title,
    required DateTime shoppingDate,
    String? projectId,
    String? projectTaskId,
  }) async {
    createShoppingListCalls++;
    lastCreatedShoppingTitle = title;
    final FamilyShoppingList created = FamilyShoppingList(
      id: 'sl-new-$createShoppingListCalls',
      title: title,
      shoppingDate: shoppingDate,
      status: 'OPEN',
      projectId: projectId,
      projectTaskId: projectTaskId,
      createdByName: 'রকিব',
    );
    _shoppingLists = <FamilyShoppingList>[created, ..._shoppingLists];
    return created.id;
  }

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
      itemId ?? 'sli-new';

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
    postShoppingListCalls++;
    lastPostedListId = shoppingListId;
    lastPostedFromAccountId = fromAccountId;
    lastPostedClientTxId = clientTxId;
    _shoppingLists = _shoppingLists.map((FamilyShoppingList l) {
      if (l.id != shoppingListId) {
        return l;
      }
      return FamilyShoppingList(
        id: l.id,
        title: l.title,
        shoppingDate: l.shoppingDate,
        status: 'POSTED',
        projectId: l.projectId,
        projectTaskId: l.projectTaskId,
        postedJournalEntryId: 'je-posted-1',
        createdByName: l.createdByName,
        totalEstimatedPaisa: l.totalEstimatedPaisa,
        totalActualPaisa: l.totalActualPaisa,
        boughtCount: l.boughtCount,
        totalItems: l.totalItems,
        items: l.items,
      );
    }).toList();
    return 'je-posted-1';
  }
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

const FamilyMember _regularMember = FamilyMember(
  id: 'mem-2',
  familyId: 'fam-1',
  userId: 'user-2',
  displayName: 'সুমাইয়া',
  role: MemberRole.member,
  isActive: true,
);

FamilyLedgerMetadata _sampleMetadata() {
  return FamilyLedgerMetadata(
    accounts: const <FamilyAccount>[
      FamilyAccount(
        id: 'acc-cash-head',
        name: 'হাতের টাকা - রকিব',
        accountType: AccountType.asset,
        subtype: AccountSubtype.cash,
        ownerMemberId: 'mem-head',
        ownerDisplayName: 'রকিব',
        balancePaisa: 1200000,
      ),
      FamilyAccount(
        id: 'acc-cash-member',
        name: 'হাতের টাকা - সুমাইয়া',
        accountType: AccountType.asset,
        subtype: AccountSubtype.cash,
        ownerMemberId: 'mem-2',
        ownerDisplayName: 'সুমাইয়া',
        balancePaisa: 500000,
      ),
      FamilyAccount(
        id: 'acc-bank-joint',
        name: 'যৌথ ব্যাংক',
        accountType: AccountType.asset,
        subtype: AccountSubtype.bank,
        ownerMemberId: null,
        balancePaisa: 2500000,
      ),
      FamilyAccount(
        id: 'acc-cc-head',
        name: 'ক্রেডিট কার্ড',
        accountType: AccountType.liability,
        subtype: AccountSubtype.creditCard,
        ownerMemberId: 'mem-head',
        balancePaisa: 100000,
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
    members: const <FamilyMember>[_headMember, _regularMember],
    maxLockedMonthEnd: DateTime(2026, 11, 30),
  );
}

MonthlyBudgetsOverview _sampleBudgets(String yearMonth) {
  return MonthlyBudgetsOverview(
    yearMonth: yearMonth,
    totalBudgetPaisa: 2000000,
    totalSpentPaisa: 1200000,
    categories: const <MonthlyBudgetCategory>[
      MonthlyBudgetCategory(
        accountId: 'cat-food',
        name: 'বাজার ও খাবার',
        budgetPaisa: 1500000,
        spentPaisa: 1200000,
      ),
      MonthlyBudgetCategory(
        accountId: 'cat-med',
        name: 'চিকিৎসা ও ওষুধ',
        budgetPaisa: 500000,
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

List<FamilyShoppingList> _sampleShoppingLists() {
  return <FamilyShoppingList>[
    FamilyShoppingList(
      id: 'sl-open',
      title: 'সাপ্তাহিক কাঁচাবাজার',
      shoppingDate: DateTime(2026, 12, 5),
      status: 'OPEN',
      createdByName: 'সুমাইয়া',
      totalEstimatedPaisa: 80000,
      totalActualPaisa: 77500,
      boughtCount: 2,
      totalItems: 3,
      items: const <ShoppingListItem>[
        ShoppingListItem(
          id: 'sli-1',
          itemName: 'চাল',
          quantityLabel: '৫ কেজি',
          expenseAccountId: 'cat-food',
          expenseAccountName: 'বাজার ও খাবার',
          estimatedPaisa: 40000,
          actualPaisa: 42500,
          isBought: true,
          sortOrder: 1,
        ),
        ShoppingListItem(
          id: 'sli-2',
          itemName: 'সবজি ও মাছ',
          quantityLabel: '',
          expenseAccountId: 'cat-food',
          expenseAccountName: 'বাজার ও খাবার',
          estimatedPaisa: 35000,
          actualPaisa: 31000,
          isBought: true,
          sortOrder: 2,
        ),
        ShoppingListItem(
          id: 'sli-3',
          itemName: 'নাপা ও স্যালাইন',
          quantityLabel: '২ পাতা',
          expenseAccountId: 'cat-med',
          expenseAccountName: 'চিকিৎসা ও ওষুধ',
          estimatedPaisa: 5000,
          actualPaisa: 4000,
          isBought: true,
          sortOrder: 3,
        ),
      ],
    ),
    FamilyShoppingList(
      id: 'sl-unpriced',
      title: 'পরিকল্পিত বাজার',
      shoppingDate: DateTime(2026, 12, 6),
      status: 'OPEN',
      createdByName: 'রকিব',
      totalEstimatedPaisa: 30000,
      totalActualPaisa: 0,
      boughtCount: 0,
      totalItems: 1,
      items: const <ShoppingListItem>[
        ShoppingListItem(
          id: 'sli-u1',
          itemName: 'ডাল',
          quantityLabel: '২ কেজি',
          expenseAccountId: 'cat-food',
          expenseAccountName: 'বাজার ও খাবার',
          estimatedPaisa: 30000,
          actualPaisa: 0,
          isBought: false,
          sortOrder: 1,
        ),
      ],
    ),
    FamilyShoppingList(
      id: 'sl-posted',
      title: 'গতকালের বাজার',
      shoppingDate: DateTime(2026, 12, 4),
      status: 'POSTED',
      postedJournalEntryId: 'je-99',
      createdByName: 'রকিব',
      totalEstimatedPaisa: 50000,
      totalActualPaisa: 48000,
      boughtCount: 1,
      totalItems: 1,
      items: const <ShoppingListItem>[
        ShoppingListItem(
          id: 'sli-p1',
          itemName: 'তেল',
          quantityLabel: '২ লিটার',
          expenseAccountId: 'cat-food',
          expenseAccountName: 'বাজার ও খাবার',
          estimatedPaisa: 50000,
          actualPaisa: 48000,
          isBought: true,
          sortOrder: 1,
        ),
      ],
    ),
  ];
}

Future<LocalCacheService> _createCache([
  Map<String, Object> initialValues = const <String, Object>{'app_locale': 'bn'},
]) async {
  SharedPreferences.setMockInitialValues(initialValues);
  final SharedPreferences prefs = await SharedPreferences.getInstance();
  return LocalCacheService(prefs);
}

Future<void> _pumpPlanningScreen(
  WidgetTester tester, {
  required Widget home,
  required FamilyMember member,
  required _FakePlanningRepository planningRepo,
  LocalCacheService? cache,
}) async {
  final LocalCacheService resolvedCache = cache ?? await _createCache();
  final _FakeAuthRepository authRepo = _FakeAuthRepository(
    AuthUserSnapshot(
      id: member.userId,
      email: '${member.userId}@example.com',
      displayName: member.displayName,
    ),
  );
  final _FakeOnboardingRepository onboardingRepo = _FakeOnboardingRepository(
    ActiveFamilyContext(family: _sampleFamily, member: member),
  );

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        localCacheServiceProvider.overrideWithValue(resolvedCache),
        authRepositoryProvider.overrideWithValue(authRepo),
        onboardingRepositoryProvider.overrideWithValue(onboardingRepo),
        transactionsRepositoryProvider.overrideWithValue(
          _FakeTransactionsRepository(_sampleMetadata()),
        ),
        dashboardRepositoryProvider.overrideWithValue(_FakeDashboardRepository()),
        reportsRepositoryProvider.overrideWithValue(_FakeReportsRepository()),
        assetsAndSettingsRepositoryProvider
            .overrideWithValue(_FakeAssetsAndSettingsRepository()),
        planningRepositoryProvider.overrideWithValue(planningRepo),
      ],
      child: MaterialApp(
        theme: AppTheme.lightTheme(),
        home: home,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  group('Planning Models & Math', () {
    test(
      '1. MonthlyBudgetCategory math & FamilyShoppingList.boughtTotalsByCategoryName',
      () {
        const MonthlyBudgetCategory healthy = MonthlyBudgetCategory(
          accountId: 'c1',
          name: 'খাবার',
          budgetPaisa: 100000,
          spentPaisa: 79000,
        );
        expect(healthy.remainingPaisa, 21000);
        expect(healthy.usedPercent, closeTo(79.0, 1e-9));
        expect(healthy.isNearLimit, isFalse);
        expect(healthy.isOverBudget, isFalse);

        const MonthlyBudgetCategory nearLimit = MonthlyBudgetCategory(
          accountId: 'c2',
          name: 'বিল',
          budgetPaisa: 100000,
          spentPaisa: 80000,
        );
        expect(nearLimit.remainingPaisa, 20000);
        expect(nearLimit.usedPercent, closeTo(80.0, 1e-9));
        expect(nearLimit.isNearLimit, isTrue);
        expect(nearLimit.isOverBudget, isFalse);

        const MonthlyBudgetCategory overBudget = MonthlyBudgetCategory(
          accountId: 'c3',
          name: 'যাতায়াত',
          budgetPaisa: 100000,
          spentPaisa: 125000,
        );
        expect(overBudget.remainingPaisa, -25000);
        expect(overBudget.usedPercent, closeTo(125.0, 1e-9));
        expect(overBudget.isOverBudget, isTrue);
        expect(overBudget.isNearLimit, isFalse);

        // Zero-budget safety: no NaN/Infinity and never flagged as near/over limit.
        const MonthlyBudgetCategory zeroBudget = MonthlyBudgetCategory(
          accountId: 'c4',
          name: 'অন্যান্য',
          budgetPaisa: 0,
          spentPaisa: 50000,
        );
        expect(zeroBudget.remainingPaisa, -50000);
        expect(zeroBudget.usedPercent, 0.0);
        expect(zeroBudget.usedPercent.isNaN, isFalse);
        expect(zeroBudget.usedPercent.isFinite, isTrue);
        expect(zeroBudget.isNearLimit, isFalse);
        expect(zeroBudget.isOverBudget, isFalse);

        // Multi-category shopping aggregation only counts bought items with actualPaisa > 0.
        final FamilyShoppingList shoppingList = FamilyShoppingList.fromJson(
          <String, dynamic>{
            'id': 'sl-1',
            'title': 'সাপ্তাহিক বাজার',
            'shopping_date': '2026-12-05',
            'status': 'OPEN',
            'created_by_name': 'সুমাইয়া',
            'total_estimated_paisa': 100000,
            'total_actual_paisa': 77500,
            'bought_count': 3,
            'total_items': 5,
            'items': <Map<String, dynamic>>[
              <String, dynamic>{
                'id': 'i1',
                'item_name': 'চাল',
                'quantity_label': '৫ কেজি',
                'expense_account_id': 'cat-food',
                'expense_account_name': 'বাজার ও খাবার',
                'estimated_paisa': 40000,
                'actual_paisa': 42500,
                'is_bought': true,
                'sort_order': 1,
              },
              <String, dynamic>{
                'id': 'i2',
                'item_name': 'মাছ',
                'quantity_label': '',
                'expense_account_id': 'cat-food',
                'expense_account_name': 'বাজার ও খাবার',
                'estimated_paisa': 35000,
                'actual_paisa': 31000,
                'is_bought': true,
                'sort_order': 2,
              },
              <String, dynamic>{
                'id': 'i3',
                'item_name': 'নাপা',
                'quantity_label': '',
                'expense_account_id': 'cat-med',
                'expense_account_name': 'চিকিৎসা ও ওষুধ',
                'estimated_paisa': 5000,
                'actual_paisa': 4000,
                'is_bought': true,
                'sort_order': 3,
              },
              <String, dynamic>{
                'id': 'i4',
                'item_name': 'বাকি সবজি',
                'quantity_label': '',
                'expense_account_id': 'cat-food',
                'expense_account_name': 'বাজার ও খাবার',
                'estimated_paisa': 10000,
                'actual_paisa': 10000,
                'is_bought': false,
                'sort_order': 4,
              },
              <String, dynamic>{
                'id': 'i5',
                'item_name': 'ব্যাগ',
                'quantity_label': '',
                'expense_account_id': 'cat-food',
                'expense_account_name': 'বাজার ও খাবার',
                'estimated_paisa': 10000,
                'actual_paisa': 0,
                'is_bought': true,
                'sort_order': 5,
              },
            ],
          },
        );

        expect(shoppingList.boughtTotalsByCategoryName, <String, int>{
          'বাজার ও খাবার': 73500,
          'চিকিৎসা ও ওষুধ': 4000,
        });
        expect(shoppingList.postableActualTotalPaisa, 77500);
        expect(shoppingList.canPostToLedger, isTrue);
      },
    );
  });

  group('PlanningHubScreen RBAC & Tabs', () {
    testWidgets(
      '2. Tab 0 hides copy_prev_budget_button for MEMBER and shows it for HEAD',
      (WidgetTester tester) async {
        final _FakePlanningRepository repo = _FakePlanningRepository();

        // MEMBER view
        await _pumpPlanningScreen(
          tester,
          home: const PlanningHubScreen(initialTab: 0),
          member: _regularMember,
          planningRepo: repo,
        );
        expect(find.byKey(const Key('overall_budget_summary_card')), findsOneWidget);
        expect(find.byKey(const Key('copy_prev_budget_button')), findsNothing);
        expect(find.text('বাজার ও খাবার'), findsOneWidget);

        // HEAD view
        await _pumpPlanningScreen(
          tester,
          home: const PlanningHubScreen(initialTab: 0),
          member: _headMember,
          planningRepo: repo,
        );
        expect(find.byKey(const Key('copy_prev_budget_button')), findsOneWidget);
        await tester.tap(find.byKey(const Key('copy_prev_budget_button')));
        await tester.pumpAndSettle();
        expect(repo.copyPrevMonthCalls, 1);

        // HEAD can tap category card to update budget
        final Finder medCard = find.byKey(const Key('budget_category_cat-med'));
        await tester.ensureVisible(medCard);
        await tester.pumpAndSettle();
        await tester.tap(medCard);
        await tester.pumpAndSettle();
        await tester.enterText(find.byKey(const Key('budget_amount_input')), '7500');
        await tester.tap(find.byKey(const Key('save_budget_button')));
        await tester.pumpAndSettle();
        expect(repo.upsertBudgetCalls, 1);
        expect(repo.lastUpsertedBudgetPaisa, 750000);
      },
    );

    testWidgets(
      '3. Tab 1 hides create_project_button for MEMBER and shows it for HEAD',
      (WidgetTester tester) async {
        final _FakePlanningRepository repo = _FakePlanningRepository();

        // MEMBER view
        await _pumpPlanningScreen(
          tester,
          home: const PlanningHubScreen(initialTab: 1),
          member: _regularMember,
          planningRepo: repo,
        );
        expect(find.byKey(const Key('create_project_button')), findsNothing);
        expect(find.text('কক্সবাজার পারিবারিক ভ্রমণ'), findsOneWidget);

        // HEAD view
        await _pumpPlanningScreen(
          tester,
          home: const PlanningHubScreen(initialTab: 1),
          member: _headMember,
          planningRepo: repo,
        );
        expect(find.byKey(const Key('create_project_button')), findsOneWidget);
        await tester.tap(find.byKey(const Key('create_project_button')));
        await tester.pumpAndSettle();
        await tester.enterText(find.byKey(const Key('project_name_input')), 'ঈদ শপিং');
        await tester.enterText(find.byKey(const Key('project_budget_input')), '25000');
        await tester.tap(find.byKey(const Key('save_project_button')));
        await tester.pumpAndSettle();
        expect(repo.createProjectCalls, 1);
        expect(repo.lastCreatedProjectName, 'ঈদ শপিং');
      },
    );

    testWidgets(
      '4. Tab 2 shows create_shopping_list_button for BOTH MEMBER and HEAD',
      (WidgetTester tester) async {
        final _FakePlanningRepository repo = _FakePlanningRepository();

        // MEMBER view
        await _pumpPlanningScreen(
          tester,
          home: const PlanningHubScreen(initialTab: 2),
          member: _regularMember,
          planningRepo: repo,
        );
        expect(find.byKey(const Key('create_shopping_list_button')), findsOneWidget);
        expect(find.text('সাপ্তাহিক কাঁচাবাজার'), findsOneWidget);

        await tester.tap(find.byKey(const Key('create_shopping_list_button')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('shopping_list_title_input')),
          'শুক্রবারের বাজার',
        );
        await tester.tap(find.byKey(const Key('save_shopping_list_button')));
        await tester.pumpAndSettle();
        expect(repo.createShoppingListCalls, 1);
        expect(repo.lastCreatedShoppingTitle, 'শুক্রবারের বাজার');

        // HEAD view
        await _pumpPlanningScreen(
          tester,
          home: const PlanningHubScreen(initialTab: 2),
          member: _headMember,
          planningRepo: repo,
        );
        expect(find.byKey(const Key('create_shopping_list_button')), findsOneWidget);
      },
    );
  });

  group('ShoppingListDetailScreen & ProjectDetailScreen', () {
    testWidgets(
      '5. ShoppingListDetailScreen shows category totals, enables post_shopping_list_button when OPEN with priced bought items, and locks read-only when POSTED',
      (WidgetTester tester) async {
        final _FakePlanningRepository repo = _FakePlanningRepository();

        // OPEN list with priced bought items -> shows breakdown and enabled CTA.
        await _pumpPlanningScreen(
          tester,
          home: const ShoppingListDetailScreen(shoppingListId: 'sl-open'),
          member: _regularMember,
          planningRepo: repo,
        );

        expect(find.byKey(const Key('shopping_category_breakdown')), findsOneWidget);
        expect(find.text('বাজার ও খাবার: ৳৭৩৫'), findsOneWidget);
        expect(find.text('চিকিৎসা ও ওষুধ: ৳৪০'), findsOneWidget);
        expect(find.byKey(const Key('add_shopping_item_button')), findsOneWidget);
        expect(find.byKey(const Key('shopping_list_posted_banner')), findsNothing);

        final FilledButton postBtn = tester.widget<FilledButton>(
          find.byKey(const Key('post_shopping_list_button')),
        );
        expect(postBtn.onPressed, isNotNull);

        // Open confirmation sheet and verify MEMBER only sees own + joint liquid accounts.
        await tester.tap(find.byKey(const Key('post_shopping_list_button')));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('post_funding_account_acc-cash-member')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('post_funding_account_acc-bank-joint')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('post_funding_account_acc-cash-head')),
          findsNothing,
        );
        expect(
          find.byKey(const Key('post_funding_account_acc-cc-head')),
          findsNothing,
        );

        await tester.tap(find.byKey(const Key('confirm_post_shopping_list_button')));
        await tester.pumpAndSettle();
        expect(repo.postShoppingListCalls, 1);
        expect(repo.lastPostedListId, 'sl-open');
        expect(repo.lastPostedFromAccountId, 'acc-cash-member');
        expect(repo.lastPostedClientTxId, isNotEmpty);

        // Now list is POSTED -> locked read-only with posted banner!
        expect(find.byKey(const Key('shopping_list_posted_banner')), findsOneWidget);
        expect(
          find.text('লেজারে পোস্ট করা হয়েছে ✓ (ডাবল এন্ট্রি লকড)'),
          findsOneWidget,
        );
        expect(find.byKey(const Key('post_shopping_list_button')), findsNothing);
        expect(find.byKey(const Key('add_shopping_item_button')), findsNothing);
        expect(find.byKey(const Key('delete_shopping_item_sli-1')), findsNothing);

        // Also check unpriced OPEN list disables post_shopping_list_button.
        await _pumpPlanningScreen(
          tester,
          home: const ShoppingListDetailScreen(shoppingListId: 'sl-unpriced'),
          member: _regularMember,
          planningRepo: repo,
        );
        final FilledButton disabledBtn = tester.widget<FilledButton>(
          find.byKey(const Key('post_shopping_list_button')),
        );
        expect(disabledBtn.onPressed, isNull);
      },
    );

    testWidgets(
      '6. ProjectDetailScreen exposes + খরচ on active tasks and restricts edit/task creation to HEAD',
      (WidgetTester tester) async {
        final _FakePlanningRepository repo = _FakePlanningRepository();
        String? tappedTaskId;

        await _pumpPlanningScreen(
          tester,
          home: ProjectDetailScreen(
            projectId: 'proj-1',
            onAddTaskExpense: (_, _, ProjectTaskItem task) async {
              tappedTaskId = task.id;
            },
          ),
          member: _regularMember,
          planningRepo: repo,
        );

        // MEMBER sees active task's "+ খরচ" button, hides Head-only controls.
        expect(find.byKey(const Key('add_task_expense_task-1')), findsOneWidget);
        expect(find.byKey(const Key('add_task_expense_task-2')), findsNothing);
        expect(find.byKey(const Key('create_task_button')), findsNothing);
        expect(find.byKey(const Key('edit_project_button')), findsNothing);
        expect(find.byKey(const Key('toggle_project_status_button')), findsNothing);

        await tester.tap(find.byKey(const Key('add_task_expense_task-1')));
        await tester.pumpAndSettle();
        expect(tappedTaskId, 'task-1');

        // HEAD sees task checkbox and create task button.
        await _pumpPlanningScreen(
          tester,
          home: const ProjectDetailScreen(projectId: 'proj-1'),
          member: _headMember,
          planningRepo: repo,
        );
        expect(find.byKey(const Key('create_task_button')), findsOneWidget);
        expect(find.byKey(const Key('edit_project_button')), findsOneWidget);
        expect(find.byKey(const Key('task_checkbox_task-1')), findsOneWidget);

        await tester.tap(find.byKey(const Key('task_checkbox_task-1')));
        await tester.pumpAndSettle();
        expect(repo.updateTaskCalls, 1);
        expect(repo.lastTaskCompleted, isTrue);
      },
    );

    testWidgets(
      '7. GoRouter routes /planning, /planning/project/:id, and /planning/shopping/:id resolve cleanly',
      (WidgetTester tester) async {
        final LocalCacheService cache = await _createCache();
        final _FakePlanningRepository repo = _FakePlanningRepository();

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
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
                  const ActiveFamilyContext(
                    family: _sampleFamily,
                    member: _headMember,
                  ),
                ),
              ),
              transactionsRepositoryProvider.overrideWithValue(
                _FakeTransactionsRepository(_sampleMetadata()),
              ),
              dashboardRepositoryProvider
                  .overrideWithValue(_FakeDashboardRepository()),
              reportsRepositoryProvider.overrideWithValue(_FakeReportsRepository()),
              assetsAndSettingsRepositoryProvider
                  .overrideWithValue(_FakeAssetsAndSettingsRepository()),
              planningRepositoryProvider.overrideWithValue(repo),
            ],
            child: const FamilyFinanceApp(),
          ),
        );
        await tester.pumpAndSettle();

        final BuildContext rootCtx = tester.element(find.byType(FamilyFinanceApp));
        final ProviderContainer container = ProviderScope.containerOf(rootCtx);
        final router = container.read(routerProvider);

        router.go('/planning?tab=1');
        await tester.pumpAndSettle();
        expect(find.byType(PlanningHubScreen), findsOneWidget);
        expect(find.text('কক্সবাজার পারিবারিক ভ্রমণ'), findsOneWidget);

        await tester.tap(find.byKey(const Key('project_card_proj-1')));
        await tester.pumpAndSettle();
        expect(find.byType(ProjectDetailScreen), findsOneWidget);

        router.go('/planning/shopping/sl-open');
        await tester.pumpAndSettle();
        expect(find.byType(ShoppingListDetailScreen), findsOneWidget);
        expect(find.text('সাপ্তাহিক কাঁচাবাজার'), findsOneWidget);
      },
    );
  });
}
