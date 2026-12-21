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
import 'package:family_finance/features/planning/market_item_catalog.dart';
import 'package:family_finance/features/planning/planning_models.dart';
import 'package:family_finance/features/planning/planning_repository.dart';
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
  Future<void> resetAllFinancialData(String familyId) async {}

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

class _RecordedUpsertItemCall {
  const _RecordedUpsertItemCall({
    required this.shoppingListId,
    required this.itemId,
    required this.itemName,
    required this.quantityLabel,
    required this.expenseAccountId,
    required this.estimatedPaisa,
    required this.actualPaisa,
    required this.isBought,
  });

  final String shoppingListId;
  final String? itemId;
  final String itemName;
  final String quantityLabel;
  final String expenseAccountId;
  final int estimatedPaisa;
  final int actualPaisa;
  final bool isBought;
}

class _SpyPlanningRepository implements PlanningRepository {
  _SpyPlanningRepository(this._lists);

  final List<FamilyShoppingList> _lists;
  final List<_RecordedUpsertItemCall> upsertCalls = <_RecordedUpsertItemCall>[];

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
    upsertCalls.add(
      _RecordedUpsertItemCall(
        shoppingListId: shoppingListId,
        itemId: itemId,
        itemName: itemName,
        quantityLabel: quantityLabel,
        expenseAccountId: expenseAccountId,
        estimatedPaisa: estimatedPaisa,
        actualPaisa: actualPaisa,
        isBought: isBought,
      ),
    );
    return itemId ?? 'sli-new-${upsertCalls.length}';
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
      'sl-new';

  @override
  Future<void> deleteShoppingItem(String itemId) async {}

  @override
  Future<void> deleteShoppingList(String shoppingListId) async {}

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
    List<FundingSplitInput>? fundingSplits,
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

const FamilyMember _sampleMember = FamilyMember(
  id: 'mem-1',
  familyId: 'fam-1',
  userId: 'user-1',
  displayName: 'রকিব',
  role: MemberRole.head,
  isActive: true,
);

FamilyLedgerMetadata _buildMetadata({required bool englishCategories}) {
  return FamilyLedgerMetadata(
    accounts: <FamilyAccount>[
      const FamilyAccount(
        id: 'acc-cash',
        name: 'হাতের টাকা',
        accountType: AccountType.asset,
        subtype: AccountSubtype.cash,
        ownerMemberId: 'mem-1',
        balancePaisa: 1000000,
      ),
      FamilyAccount(
        id: 'cat-med',
        name: englishCategories ? 'Medical' : 'চিকিৎসা ও ওষুধ',
        accountType: AccountType.expense,
        subtype: AccountSubtype.category,
      ),
      FamilyAccount(
        id: 'cat-food',
        name: englishCategories ? 'Groceries' : 'বাজার ও খাবার',
        accountType: AccountType.expense,
        subtype: AccountSubtype.category,
      ),
    ],
    members: const <FamilyMember>[_sampleMember],
    maxLockedMonthEnd: null,
  );
}

List<FamilyShoppingList> _buildShoppingLists() {
  return <FamilyShoppingList>[
    FamilyShoppingList(
      id: 'sl-open',
      title: 'সাপ্তাহিক কাঁচাবাজার',
      shoppingDate: DateTime(2026, 12, 5),
      status: 'OPEN',
      createdByName: 'রকিব',
      totalEstimatedPaisa: 40000,
      totalActualPaisa: 0,
      boughtCount: 0,
      totalItems: 1,
      items: const <ShoppingListItem>[
        ShoppingListItem(
          id: 'sli-1',
          itemName: 'চাল',
          quantityLabel: '৫ কেজি',
          expenseAccountId: 'cat-food',
          expenseAccountName: 'বাজার ও খাবার',
          estimatedPaisa: 40000,
          actualPaisa: 0,
          isBought: false,
          sortOrder: 1,
        ),
      ],
    ),
  ];
}

Future<void> _pumpDetailScreen(
  WidgetTester tester, {
  required _SpyPlanningRepository planningRepo,
  required FamilyLedgerMetadata metadata,
  String localeCode = 'bn',
}) async {
  SharedPreferences.setMockInitialValues(<String, Object>{
    'app_locale': localeCode,
  });
  final SharedPreferences prefs = await SharedPreferences.getInstance();
  final LocalCacheService cache = LocalCacheService(prefs);

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        localCacheServiceProvider.overrideWithValue(cache),
        authRepositoryProvider.overrideWithValue(
          _FakeAuthRepository(
            const AuthUserSnapshot(
              id: 'user-1',
              email: 'head@example.com',
              displayName: 'রকিব',
            ),
          ),
        ),
        onboardingRepositoryProvider.overrideWithValue(
          _FakeOnboardingRepository(
            const ActiveFamilyContext(
              family: _sampleFamily,
              member: _sampleMember,
            ),
          ),
        ),
        transactionsRepositoryProvider.overrideWithValue(
          _FakeTransactionsRepository(metadata),
        ),
        dashboardRepositoryProvider.overrideWithValue(
          _FakeDashboardRepository(),
        ),
        reportsRepositoryProvider.overrideWithValue(_FakeReportsRepository()),
        assetsAndSettingsRepositoryProvider.overrideWithValue(
          _FakeAssetsAndSettingsRepository(),
        ),
        planningRepositoryProvider.overrideWithValue(planningRepo),
      ],
      child: MaterialApp(
        theme: AppTheme.lightTheme(),
        home: const ShoppingListDetailScreen(shoppingListId: 'sl-open'),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  group('Bangladeshi Market Item Catalog', () {
    test('contains exactly 250 items across all 7 groups with valid metadata', () {
      expect(bangladeshiMarketCatalog, hasLength(250));

      final Map<String, int> groupCounts = <String, int>{};
      final Set<String> uniqueNames = <String>{};

      for (final MarketItemSuggestion item in bangladeshiMarketCatalog) {
        expect(item.bnName.trim(), isNotEmpty);
        expect(item.enName.trim(), isNotEmpty);
        expect(item.groupBn.trim(), isNotEmpty);
        expect(item.groupEn.trim(), isNotEmpty);

        groupCounts[item.groupEn] = (groupCounts[item.groupEn] ?? 0) + 1;
        expect(
          uniqueNames.add('${item.bnName}::${item.enName}'),
          isTrue,
          reason: 'Duplicate catalog entry: ${item.bnName} [${item.enName}]',
        );
      }

      expect(groupCounts, <String, int>{
        'Vegetables': 65,
        'Leafy Greens & Herbs': 30,
        'Fish': 55,
        'Dried Fish': 15,
        'Meat & Eggs': 20,
        'Fruits': 40,
        'Spices, Lentils & Dry Basics': 25,
      });

      final Map<String, MarketItemSuggestion> byBn =
          <String, MarketItemSuggestion>{
        for (final MarketItemSuggestion item in bangladeshiMarketCatalog)
          item.bnName: item,
      };
      expect(byBn['লাউ']?.defaultUnit, MarketUnit.piece);
      expect(byBn['লেবু (কাগজি/এলাচি/কলম্বো)']?.defaultUnit, MarketUnit.hali);
      expect(byBn['পালং শাক']?.defaultUnit, MarketUnit.bunch);
      expect(byBn['ইলিশ']?.defaultUnit, MarketUnit.kg);
      expect(byBn['লইট্টা শুঁটকি']?.defaultUnit, MarketUnit.gram);
      expect(byBn['ফার্মের মুরগির ডিম (লাল/সাদা)']?.defaultUnit, MarketUnit.dozen);
      expect(byBn['সয়াবিন তেল']?.defaultUnit, MarketUnit.liter);
    });

    test('searchMarketItems matches Bangla and English queries accurately', () {
      expect(searchMarketItems(''), isEmpty);
      expect(searchMarketItems('   '), isEmpty);

      final List<MarketItemSuggestion> ilishMatches = searchMarketItems('ইলিশ');
      expect(ilishMatches, isNotEmpty);
      expect(ilishMatches.first.bnName, 'ইলিশ');
      expect(ilishMatches.first.enName, 'Hilsa');
      expect(ilishMatches.first.defaultUnit, MarketUnit.kg);

      final List<MarketItemSuggestion> hilsaMatches = searchMarketItems('hilsa');
      expect(hilsaMatches, isNotEmpty);
      expect(hilsaMatches.first.bnName, 'ইলিশ');
      expect(hilsaMatches.first.defaultUnit, MarketUnit.kg);

      final List<MarketItemSuggestion> palongMatches = searchMarketItems('পালং');
      expect(palongMatches, isNotEmpty);
      expect(palongMatches.first.bnName, 'পালং শাক');
      expect(palongMatches.first.defaultUnit, MarketUnit.bunch);

      final List<MarketItemSuggestion> oilMatches = searchMarketItems('oil');
      expect(oilMatches, isNotEmpty);
      expect(
        oilMatches.take(2).map((MarketItemSuggestion i) => i.bnName),
        containsAll(<String>['সয়াবিন তেল', 'সরিষার তেল']),
      );
      expect(oilMatches.first.defaultUnit, MarketUnit.liter);

      expect(searchMarketItems('শাক', limit: 4), hasLength(4));
    });

    test('formatQuantityLabel and parseQuantityLabel round-trip cleanly in bn and en', () {
      expect(
        formatQuantityLabel(
          quantityText: '   ',
          unit: MarketUnit.kg,
          locale: AppLocale.bn,
        ),
        '',
      );
      expect(
        formatQuantityLabel(
          quantityText: '2',
          unit: MarketUnit.kg,
          locale: AppLocale.bn,
        ),
        '২ কেজি',
      );
      expect(
        formatQuantityLabel(
          quantityText: '2',
          unit: MarketUnit.kg,
          locale: AppLocale.en,
        ),
        '2 kg',
      );

      for (final MarketUnit unit in MarketUnit.values) {
        for (final String qty in <String>['2', '0.5', '250']) {
          final String bnFormatted = formatQuantityLabel(
            quantityText: qty,
            unit: unit,
            locale: AppLocale.bn,
          );
          final ({String quantity, MarketUnit unit}) parsedBn =
              parseQuantityLabel(bnFormatted);
          expect(parsedBn.quantity, qty);
          expect(parsedBn.unit, unit);
          expect(
            formatQuantityLabel(
              quantityText: parsedBn.quantity,
              unit: parsedBn.unit,
              locale: AppLocale.bn,
            ),
            bnFormatted,
          );

          final String enFormatted = formatQuantityLabel(
            quantityText: qty,
            unit: unit,
            locale: AppLocale.en,
          );
          final ({String quantity, MarketUnit unit}) parsedEn =
              parseQuantityLabel(enFormatted);
          expect(parsedEn.quantity, qty);
          expect(parsedEn.unit, unit);
          expect(
            formatQuantityLabel(
              quantityText: parsedEn.quantity,
              unit: parsedEn.unit,
              locale: AppLocale.en,
            ),
            enFormatted,
          );
        }
      }

      expect(parseQuantityLabel(''), (quantity: '', unit: MarketUnit.kg));
      expect(
        parseQuantityLabel('1.5L'),
        (quantity: '1.5', unit: MarketUnit.liter),
      );
      expect(
        parseQuantityLabel('.5 kg'),
        (quantity: '0.5', unit: MarketUnit.kg),
      );
    });
  });

  group('ShoppingListDetailScreen _ShoppingItemSheet', () {
    testWidgets(
      'auto-suggests পালং শাক in Bangla, auto-selects আঁটি & বাজার ও খাবার, and saves ২ আঁটি cleanly at 360px',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(360, 740);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final _SpyPlanningRepository repo =
            _SpyPlanningRepository(_buildShoppingLists());

        await _pumpDetailScreen(
          tester,
          planningRepo: repo,
          metadata: _buildMetadata(englishCategories: false),
          localeCode: 'bn',
        );

        expect(tester.takeException(), isNull);

        await tester.tap(find.byKey(const Key('add_shopping_item_button')));
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('shopping_item_name_input')),
          'পালং',
        );
        await tester.pump();

        expect(find.byKey(const Key('market_suggestion_list')), findsOneWidget);
        expect(find.text('পালং শাক'), findsOneWidget);

        await tester.tap(find.text('পালং শাক'));
        await tester.pumpAndSettle();

        // Suggestion list dismisses after selection.
        expect(find.byKey(const Key('market_suggestion_list')), findsNothing);

        // Default unit (আঁটি / bunch) and grocery category are auto-selected.
        final ChoiceChip bunchChip = tester.widget<ChoiceChip>(
          find.byKey(const Key('unit_chip_bunch')),
        );
        expect(bunchChip.selected, isTrue);

        final GroupedCategorySelectorField categoryField =
            tester.widget<GroupedCategorySelectorField>(
          find.byKey(const Key('shopping_item_category_picker')),
        );
        expect(categoryField.selectedCategory?.name, 'বাজার ও খাবার');

        await tester.enterText(
          find.byKey(const Key('shopping_item_qty_input')),
          '২',
        );
        await tester.pump();

        await tester.ensureVisible(
          find.byKey(const Key('save_shopping_item_button')),
        );
        await tester.tap(find.byKey(const Key('save_shopping_item_button')));
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(repo.upsertCalls, hasLength(1));
        expect(repo.upsertCalls.single.itemId, isNull);
        expect(repo.upsertCalls.single.itemName, 'পালং শাক');
        expect(repo.upsertCalls.single.quantityLabel, '২ আঁটি');
        expect(repo.upsertCalls.single.expenseAccountId, 'cat-food');
      },
    );

    testWidgets(
      'supports English autocomplete search, quick numeric chip, and editing existing item',
      (WidgetTester tester) async {
        final _SpyPlanningRepository repo =
            _SpyPlanningRepository(_buildShoppingLists());

        await _pumpDetailScreen(
          tester,
          planningRepo: repo,
          metadata: _buildMetadata(englishCategories: true),
          localeCode: 'en',
        );

        // Add flow in English locale with quick quantity chip.
        await tester.tap(find.byKey(const Key('add_shopping_item_button')));
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('shopping_item_name_input')),
          'oil',
        );
        await tester.pump();

        expect(find.text('Soybean Oil'), findsOneWidget);
        await tester.tap(find.text('Soybean Oil'));
        await tester.pumpAndSettle();

        final ChoiceChip literChip = tester.widget<ChoiceChip>(
          find.byKey(const Key('unit_chip_liter')),
        );
        expect(literChip.selected, isTrue);

        final GroupedCategorySelectorField categoryField =
            tester.widget<GroupedCategorySelectorField>(
          find.byKey(const Key('shopping_item_category_picker')),
        );
        expect(categoryField.selectedCategory?.name, 'Groceries');

        await tester.tap(find.byKey(const Key('qty_chip_5')));
        await tester.pump();

        await tester.ensureVisible(
          find.byKey(const Key('save_shopping_item_button')),
        );
        await tester.tap(find.byKey(const Key('save_shopping_item_button')));
        await tester.pumpAndSettle();

        expect(repo.upsertCalls, hasLength(1));
        expect(repo.upsertCalls.single.itemName, 'Soybean Oil');
        expect(repo.upsertCalls.single.quantityLabel, '5 L');

        // Edit existing item flow parses '৫ কেজি' back into qty='5' and MarketUnit.kg.
        await tester.tap(find.byKey(const Key('edit_shopping_item_sli-1')));
        await tester.pumpAndSettle();

        final TextField nameField = tester.widget<TextField>(
          find.byKey(const Key('shopping_item_name_input')),
        );
        final TextField qtyField = tester.widget<TextField>(
          find.byKey(const Key('shopping_item_qty_input')),
        );
        final ChoiceChip kgChip = tester.widget<ChoiceChip>(
          find.byKey(const Key('unit_chip_kg')),
        );
        expect(nameField.controller?.text, 'চাল');
        expect(qtyField.controller?.text, '5');
        expect(kgChip.selected, isTrue);

        await tester.ensureVisible(find.byKey(const Key('unit_chip_pack')));
        await tester.tap(find.byKey(const Key('unit_chip_pack')));
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('shopping_item_qty_input')),
          '3',
        );
        await tester.pump();

        await tester.ensureVisible(
          find.byKey(const Key('save_shopping_item_button')),
        );
        await tester.tap(find.byKey(const Key('save_shopping_item_button')));
        await tester.pumpAndSettle();

        expect(repo.upsertCalls, hasLength(2));
        expect(repo.upsertCalls[1].itemId, 'sli-1');
        expect(repo.upsertCalls[1].itemName, 'চাল');
        expect(repo.upsertCalls[1].quantityLabel, '3 pack');
        expect(repo.upsertCalls[1].estimatedPaisa, 40000);
      },
    );
  });
}
