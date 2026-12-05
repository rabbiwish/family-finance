import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:family_finance/core/cache/local_cache_service.dart';
import 'package:family_finance/core/l10n/app_strings.dart';
import 'package:family_finance/core/models/accounting_models.dart';
import 'package:family_finance/core/supabase/supabase_client_provider.dart';
import 'package:family_finance/core/theme/app_theme.dart';
import 'package:family_finance/core/widgets/grouped_category_picker.dart';
import 'package:family_finance/features/assets/assets_repository.dart';
import 'package:family_finance/features/auth/auth_repository.dart';
import 'package:family_finance/features/dashboard/dashboard_provider.dart';
import 'package:family_finance/features/onboarding/onboarding_repository.dart';
import 'package:family_finance/features/planning/planning_models.dart';
import 'package:family_finance/features/planning/planning_repository.dart';
import 'package:family_finance/features/planning/shopping_list_detail_screen.dart';
import 'package:family_finance/features/reports/reports_repository.dart';
import 'package:family_finance/features/settings/category_manager_screen.dart';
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
  _FakeOnboardingRepository(this.context);

  final ActiveFamilyContext? context;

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
    return 'je-${postedRequests.length}';
  }

  @override
  Future<String> voidOrReplaceTransaction({
    required String entryId,
    String? newClientTxId,
    PostTransactionRequest? replacement,
  }) async =>
      entryId;
}

class _FakeAssetsAndSettingsRepository implements AssetsAndSettingsRepository {
  String? createdName;
  String? createdCategoryGroup;
  String? updatedName;
  String? updatedCategoryGroup;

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
  }) async {
    createdName = name;
    createdCategoryGroup = categoryGroup;
    return 'acc-new';
  }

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
  }) async {
    updatedName = name;
    updatedCategoryGroup = categoryGroup;
  }

  @override
  Future<void> updateFamilySettings({
    required String familyId,
    required String name,
    required String currencyCode,
    required String currencySymbol,
  }) async {}
}

class _FakePlanningRepository implements PlanningRepository {
  _FakePlanningRepository(this._lists);

  final List<FamilyShoppingList> _lists;
  final List<({String itemName, String expenseAccountId})> upsertedItems =
      <({String itemName, String expenseAccountId})>[];

  @override
  Future<List<FamilyShoppingList>> fetchShoppingLists(String familyId) async =>
      _lists;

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
  }) async {
    upsertedItems.add((
      itemName: itemName,
      expenseAccountId: expenseAccountId,
    ));
    return 'sli-${upsertedItems.length}';
  }

  @override
  Future<int> copyPreviousMonthBudgets({
    required String familyId,
    required String targetYearMonth,
  }) async =>
      0;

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
  Future<String> createProjectTask({
    required String projectId,
    required String name,
    int budgetPaisa = 0,
  }) async =>
      'task-1';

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
  Future<void> deleteShoppingItem(String itemId) async {}

  @override
  Future<MonthlyBudgetsOverview> fetchMonthlyBudgets(
    String familyId,
    String yearMonth,
  ) async =>
      const MonthlyBudgetsOverview(
        yearMonth: '2026-12',
        totalBudgetPaisa: 0,
        totalSpentPaisa: 0,
        categories: <MonthlyBudgetCategory>[],
      );

  @override
  Future<List<FamilyProject>> fetchProjectsOverview(String familyId) async =>
      const <FamilyProject>[];

  @override
  Future<String> postShoppingListToLedger({
    required String shoppingListId,
    required String clientTxId,
    required String fromAccountId,
    required DateTime entryDate,
    String? attributedMemberId,
  }) async =>
      'je-1';

  @override
  Future<void> tagEntryProject({
    required String entryId,
    String? projectId,
    String? projectTaskId,
  }) async {}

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
  Future<void> updateProjectTask({
    required String taskId,
    required String name,
    int budgetPaisa = 0,
    required bool isCompleted,
  }) async {}

  @override
  Future<String?> upsertMonthlyBudget({
    required String familyId,
    required String yearMonth,
    required String accountId,
    required int budgetPaisa,
  }) async =>
      null;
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

List<FamilyAccount> _groupedExpenseCategories() {
  return const <FamilyAccount>[
    FamilyAccount(
      id: 'exp-rent',
      name: 'বাসা ভাড়া',
      accountType: AccountType.expense,
      subtype: AccountSubtype.category,
      categoryGroup: 'আবাসন ও ঘরবাড়ি',
    ),
    FamilyAccount(
      id: 'exp-elec',
      name: 'বিদ্যুৎ বিল',
      accountType: AccountType.expense,
      subtype: AccountSubtype.category,
      categoryGroup: 'ইউটিলিটি ও মাসিক বিল',
    ),
    FamilyAccount(
      id: 'exp-kacha',
      name: 'কাঁচাবাজার (সবজি, মাছ, মাংস)',
      accountType: AccountType.expense,
      subtype: AccountSubtype.category,
      categoryGroup: 'খাবার ও বাজার খরচ',
    ),
    FamilyAccount(
      id: 'exp-mudi',
      name: 'মুদি বাজার (চাল, ডাল, তেল, মসলা)',
      accountType: AccountType.expense,
      subtype: AccountSubtype.category,
      categoryGroup: 'খাবার ও বাজার খরচ',
    ),
    FamilyAccount(
      id: 'exp-fruit',
      name: 'ফলমূল ও বাদাম',
      accountType: AccountType.expense,
      subtype: AccountSubtype.category,
      categoryGroup: 'খাবার ও বাজার খরচ',
    ),
    FamilyAccount(
      id: 'exp-snack',
      name: 'নাশতা, চা, কফি ও বিস্কুট',
      accountType: AccountType.expense,
      subtype: AccountSubtype.category,
      categoryGroup: 'খাবার ও বাজার খরচ',
    ),
    FamilyAccount(
      id: 'exp-transport',
      name: 'দৈনন্দিন যাতায়াত (বাস, রিকশা, সিএনজি)',
      accountType: AccountType.expense,
      subtype: AccountSubtype.category,
      categoryGroup: 'যাতায়াত ও যানবাহন',
    ),
    FamilyAccount(
      id: 'exp-pharmacy',
      name: 'ওষুধ ও ফার্মেসি খরচ',
      accountType: AccountType.expense,
      subtype: AccountSubtype.category,
      categoryGroup: 'স্বাস্থ্য ও চিকিৎসা',
    ),
    FamilyAccount(
      id: 'exp-books',
      name: 'বই, খাতা ও স্টেশনারি',
      accountType: AccountType.expense,
      subtype: AccountSubtype.category,
      categoryGroup: 'শিক্ষা ও দক্ষতা উন্নয়ন',
    ),
    FamilyAccount(
      id: 'exp-gift',
      name: 'বিয়ে, জন্মদিন ও উপহার',
      accountType: AccountType.expense,
      subtype: AccountSubtype.category,
      categoryGroup: 'সামাজিকতা, উপহার ও দান',
    ),
  ];
}

FamilyLedgerMetadata _groupedMetadata() {
  return FamilyLedgerMetadata(
    accounts: <FamilyAccount>[
      const FamilyAccount(
        id: 'acc-cash',
        name: 'হাতের টাকা - রকিব',
        accountType: AccountType.asset,
        subtype: AccountSubtype.cash,
        ownerMemberId: 'mem-head',
        ownerDisplayName: 'রকিব',
        balancePaisa: 1000000,
      ),
      ..._groupedExpenseCategories(),
      const FamilyAccount(
        id: 'inc-salary',
        name: 'বেতন (Salary)',
        accountType: AccountType.income,
        subtype: AccountSubtype.category,
      ),
    ],
    members: const <FamilyMember>[_headMember],
    maxLockedMonthEnd: null,
  );
}

Future<LocalCacheService> _createCache() async {
  SharedPreferences.setMockInitialValues(<String, Object>{
    'app_locale': 'bn',
  });
  final SharedPreferences prefs = await SharedPreferences.getInstance();
  return LocalCacheService(prefs);
}

void main() {
  group('FamilyAccount categoryGroup & group visuals', () {
    test('round-trips category_group in JSON, equality, and hashCode', () {
      final Map<String, dynamic> json = <String, dynamic>{
        'id': 'cat-1',
        'name': 'কাঁচাবাজার (সবজি, মাছ, মাংস)',
        'account_type': 'EXPENSE',
        'subtype': 'CATEGORY',
        'category_group': 'খাবার ও বাজার খরচ',
        'owner_member_id': null,
        'owner_display_name': null,
        'owner_is_active': true,
        'is_system': false,
        'is_archived': false,
        'balance_paisa': 0,
      };

      final FamilyAccount parsed = FamilyAccount.fromJson(json);
      expect(parsed.categoryGroup, 'খাবার ও বাজার খরচ');
      expect(parsed.toJson()['category_group'], 'খাবার ও বাজার খরচ');
      expect(FamilyAccount.fromJson(parsed.toJson()), parsed);
      expect(
        FamilyAccount.fromJson(parsed.toJson()).hashCode,
        parsed.hashCode,
      );

      const FamilyAccount differentGroup = FamilyAccount(
        id: 'cat-1',
        name: 'কাঁচাবাজার (সবজি, মাছ, মাংস)',
        accountType: AccountType.expense,
        subtype: AccountSubtype.category,
        categoryGroup: 'আবাসন ও ঘরবাড়ি',
      );
      expect(differentGroup, isNot(parsed));
    });

    test('standardExpenseCategoryGroups has 13 distinct icons and colors', () {
      expect(standardExpenseCategoryGroups, hasLength(13));

      final Set<IconData> icons = <IconData>{};
      final Set<Color> colors = <Color>{};
      for (final String group in standardExpenseCategoryGroups) {
        icons.add(iconForCategoryGroup(group));
        colors.add(colorForCategoryGroup(group));
      }
      expect(icons, hasLength(13));
      expect(colors, hasLength(13));

      // Bangla nukta decomposed (য + ়) resolves identically to composed (য়).
      expect(
        iconForCategoryGroup('যাতায়াত ও যানবাহন'),
        iconForCategoryGroup('যাতায়াত ও যানবাহন'),
      );
      expect(
        colorForCategoryGroup('যাতায়াত ও যানবাহন'),
        colorForCategoryGroup('যাতায়াত ও যানবাহন'),
      );
    });
  });

  group('showGroupedCategoryPicker widget tests', () {
    testWidgets(
      'renders grouped headers, expands a group on tap, filters via category_picker_search, and returns selected sub-category',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(360, 740);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final List<FamilyAccount> categories = _groupedExpenseCategories();
        FamilyAccount? pickedResult;

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.lightTheme(),
            home: Builder(
              builder: (BuildContext context) {
                return Scaffold(
                  body: Center(
                    child: FilledButton(
                      onPressed: () async {
                        pickedResult = await showGroupedCategoryPicker(
                          context,
                          categories: categories,
                          selectedCategoryId: null,
                          locale: AppLocale.bn,
                        );
                      },
                      child: const Text('Pick Category'),
                    ),
                  ),
                );
              },
            ),
          ),
        );

        await tester.tap(find.text('Pick Category'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        // Grouped headers are rendered; first group is expanded by default, others collapsed.
        expect(find.text('আবাসন ও ঘরবাড়ি'), findsOneWidget);
        expect(find.text('খাবার ও বাজার খরচ'), findsOneWidget);
        expect(find.text('শিক্ষা ও দক্ষতা উন্নয়ন'), findsOneWidget);
        expect(find.text('বাসা ভাড়া'), findsOneWidget);
        expect(find.text('বই, খাতা ও স্টেশনারি'), findsNothing);

        // Tap group header to expand শিক্ষা ও দক্ষতা উন্নয়ন and pick its sub-category.
        await tester.ensureVisible(find.text('শিক্ষা ও দক্ষতা উন্নয়ন'));
        await tester.tap(find.text('শিক্ষা ও দক্ষতা উন্নয়ন'));
        await tester.pumpAndSettle();

        expect(find.text('বই, খাতা ও স্টেশনারি'), findsOneWidget);
        await tester.tap(find.text('বই, খাতা ও স্টেশনারি'));
        await tester.pumpAndSettle();

        expect(pickedResult?.id, 'exp-books');

        // Re-open picker and test search across name and categoryGroup (including nukta).
        pickedResult = null;
        await tester.tap(find.text('Pick Category'));
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('category_picker_search')),
          'যাতায়াত',
        );
        await tester.pumpAndSettle();

        expect(
          find.text('দৈনন্দিন যাতায়াত (বাস, রিকশা, সিএনজি)'),
          findsOneWidget,
        );
        expect(find.text('যাতায়াত ও যানবাহন'), findsOneWidget);
        expect(find.text('বাসা ভাড়া'), findsNothing);

        await tester.tap(find.text('দৈনন্দিন যাতায়াত (বাস, রিকশা, সিএনজি)'));
        await tester.pumpAndSettle();

        expect(pickedResult?.id, 'exp-transport');
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('QuickEntrySheet & CategoryManagerScreen 2-level UX', () {
    testWidgets(
      'QuickEntrySheet shows GroupedCategorySelectorField, 6 quick-pick chips, and open_all_categories_chip',
      (WidgetTester tester) async {
        final LocalCacheService cache = await _createCache();
        final _FakeTransactionsRepository txRepo =
            _FakeTransactionsRepository(_groupedMetadata());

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
              dashboardRepositoryProvider
                  .overrideWithValue(_FakeDashboardRepository()),
              reportsRepositoryProvider
                  .overrideWithValue(_FakeReportsRepository()),
              transactionsRepositoryProvider.overrideWithValue(txRepo),
              planningRepositoryProvider
                  .overrideWithValue(_FakePlanningRepository(const <FamilyShoppingList>[])),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme(),
              home: const Scaffold(body: QuickEntrySheet()),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('expense_category_selector')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('open_all_categories_chip')),
          findsOneWidget,
        );
        expect(find.text('সব (১৩ গ্রুপ)'), findsOneWidget);
        expect(
          find.widgetWithText(ChoiceChip, 'কাঁচাবাজার (সবজি, মাছ, মাংস)'),
          findsOneWidget,
        );
        expect(
          find.widgetWithText(ChoiceChip, 'বিদ্যুৎ বিল'),
          findsOneWidget,
        );

        // Open grouped picker via 'সব (১৩ গ্রুপ)' chip and pick a non-quick-pick category.
        await tester.tap(find.byKey(const Key('open_all_categories_chip')));
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('category_picker_search')),
          'উপহার',
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('বিয়ে, জন্মদিন ও উপহার'));
        await tester.pumpAndSettle();

        final GroupedCategorySelectorField selector =
            tester.widget<GroupedCategorySelectorField>(
          find.byKey(const Key('expense_category_selector')),
        );
        expect(selector.selectedCategory?.id, 'exp-gift');
        expect(selector.selectedCategory?.categoryGroup, 'সামাজিকতা, উপহার ও দান');

        await tester.tap(find.byKey(const Key('quick_chip_500')));
        await tester.pumpAndSettle();
        await tester.ensureVisible(
          find.byKey(const Key('quick_entry_save_button')),
        );
        await tester.tap(find.byKey(const Key('quick_entry_save_button')));
        await tester.pumpAndSettle();

        expect(txRepo.postedRequests, hasLength(1));
        expect(txRepo.postedRequests.single.toAccountId, 'exp-gift');
      },
    );

    testWidgets(
      'CategoryManagerScreen groups expense categories with count badges, filters via search, and passes categoryGroup when creating',
      (WidgetTester tester) async {
        final LocalCacheService cache = await _createCache();
        final _FakeAssetsAndSettingsRepository assetsRepo =
            _FakeAssetsAndSettingsRepository();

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
                _FakeTransactionsRepository(_groupedMetadata()),
              ),
              assetsAndSettingsRepositoryProvider.overrideWithValue(assetsRepo),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme(),
              home: const CategoryManagerScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('আবাসন ও ঘরবাড়ি'), findsOneWidget);
        expect(find.text('খাবার ও বাজার খরচ'), findsOneWidget);
        expect(find.text('৪টি'), findsOneWidget);

        await tester.enterText(
          find.byKey(const Key('category_manager_search')),
          'ফলমূল',
        );
        await tester.pumpAndSettle();
        expect(find.text('ফলমূল ও বাদাম'), findsOneWidget);
        expect(find.text('আবাসন ও ঘরবাড়ি'), findsNothing);

        await tester.tap(find.byKey(const Key('add_category_button')));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('category_group_dropdown')),
          findsOneWidget,
        );
        await tester.tap(find.byKey(const Key('category_group_dropdown')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('খাবার ও বাজার খরচ').last);
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('category_name_input')),
          'ডেইরি ও বেকারি',
        );
        await tester.tap(find.byKey(const Key('save_category_button')));
        await tester.pumpAndSettle();

        expect(assetsRepo.createdName, 'ডেইরি ও বেকারি');
        expect(assetsRepo.createdCategoryGroup, 'খাবার ও বাজার খরচ');
      },
    );
  });

  group('ShoppingListDetailScreen smart 2-level auto-category', () {
    testWidgets(
      'auto-selects কাঁচাবাজার for পালং শাক, ফলমূল ও বাদাম for আপেল, and মুদি বাজার for সয়াবিন তেল',
      (WidgetTester tester) async {
        final LocalCacheService cache = await _createCache();
        final _FakePlanningRepository planningRepo = _FakePlanningRepository(
          <FamilyShoppingList>[
            FamilyShoppingList(
              id: 'sl-1',
              title: 'সাপ্তাহিক বাজার',
              shoppingDate: DateTime(2026, 12, 5),
              status: 'OPEN',
              createdByName: 'রকিব',
            ),
          ],
        );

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
                _FakeTransactionsRepository(_groupedMetadata()),
              ),
              dashboardRepositoryProvider
                  .overrideWithValue(_FakeDashboardRepository()),
              reportsRepositoryProvider
                  .overrideWithValue(_FakeReportsRepository()),
              assetsAndSettingsRepositoryProvider
                  .overrideWithValue(_FakeAssetsAndSettingsRepository()),
              planningRepositoryProvider.overrideWithValue(planningRepo),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme(),
              home: const ShoppingListDetailScreen(shoppingListId: 'sl-1'),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('add_shopping_item_button')));
        await tester.pumpAndSettle();

        // 1. পালং শাক -> কাঁচাবাজার (সবজি, মাছ, মাংস)
        await tester.enterText(
          find.byKey(const Key('shopping_item_name_input')),
          'পালং',
        );
        await tester.pump();
        await tester.tap(find.text('পালং শাক'));
        await tester.pumpAndSettle();

        GroupedCategorySelectorField selector =
            tester.widget<GroupedCategorySelectorField>(
          find.byKey(const Key('shopping_item_category_picker')),
        );
        expect(selector.selectedCategory?.id, 'exp-kacha');
        expect(
          selector.selectedCategory?.name,
          'কাঁচাবাজার (সবজি, মাছ, মাংস)',
        );

        // 2. আপেল -> ফলমূল ও বাদাম
        await tester.enterText(
          find.byKey(const Key('shopping_item_name_input')),
          'আপেল',
        );
        await tester.pump();
        await tester.tap(find.text('আপেল (ফুজি/গালা/সবুজ)'));
        await tester.pumpAndSettle();

        selector = tester.widget<GroupedCategorySelectorField>(
          find.byKey(const Key('shopping_item_category_picker')),
        );
        expect(selector.selectedCategory?.id, 'exp-fruit');
        expect(selector.selectedCategory?.name, 'ফলমূল ও বাদাম');

        // 3. সয়াবিন তেল -> মুদি বাজার (চাল, ডাল, তেল, মসলা)
        await tester.enterText(
          find.byKey(const Key('shopping_item_name_input')),
          'সয়াবিন',
        );
        await tester.pump();
        await tester.tap(find.text('সয়াবিন তেল'));
        await tester.pumpAndSettle();

        selector = tester.widget<GroupedCategorySelectorField>(
          find.byKey(const Key('shopping_item_category_picker')),
        );
        expect(selector.selectedCategory?.id, 'exp-mudi');
        expect(
          selector.selectedCategory?.name,
          'মুদি বাজার (চাল, ডাল, তেল, মসলা)',
        );

        // Also verify tapping selector opens showGroupedCategoryPicker
        await tester.tap(find.byKey(const Key('shopping_item_category_picker')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('category_picker_search')), findsOneWidget);
        await tester.tap(find.text('ফলমূল ও বাদাম').last);
        await tester.pumpAndSettle();

        selector = tester.widget<GroupedCategorySelectorField>(
          find.byKey(const Key('shopping_item_category_picker')),
        );
        expect(selector.selectedCategory?.id, 'exp-fruit');
      },
    );
  });
}
