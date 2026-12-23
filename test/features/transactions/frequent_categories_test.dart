import 'package:family_finance/core/cache/local_cache_service.dart';
import 'package:family_finance/core/demo/demo_ledger_store.dart';
import 'package:family_finance/core/l10n/app_strings.dart';
import 'package:family_finance/core/models/accounting_models.dart';
import 'package:family_finance/core/supabase/supabase_client_provider.dart';
import 'package:family_finance/features/onboarding/onboarding_repository.dart';
import 'package:family_finance/features/transactions/quick_entry_sheet.dart';
import 'package:family_finance/features/transactions/transactions_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FixedLocaleNotifier extends AppLocaleNotifier {
  _FixedLocaleNotifier(this._locale);

  final AppLocale _locale;

  @override
  AppLocale build() => _locale;
}

void main() {
  group('Smart Frequent Categories & Option 1 4x2 Grid', () {
    test('DemoLedgerStore.getFrequentCategories ranks by usage count descending',
        () async {
      final DemoLedgerStore store = DemoLedgerStore();
      final FamilyLedgerMetadata meta =
          await store.fetchLedgerMetadata('demo-family-1');
      final FamilyAccount cash = meta.accounts.firstWhere(
        (FamilyAccount a) =>
            a.accountType == AccountType.asset &&
            a.subtype == AccountSubtype.cash,
      );
      final FamilyAccount transport = meta.accounts.firstWhere(
        (FamilyAccount a) => a.id == 'exp-transport',
      );

      final DateTime now = DateTime.now();
      for (int i = 0; i < 5; i++) {
        await store.postTransaction(
          PostTransactionRequest(
            familyId: 'demo-family-1',
            clientTxId: 'freq-transport-$i',
            entryDate: DateTime(now.year, now.month, 10 + i),
            txKind: TxKind.expense,
            amountPaisa: 10000,
            fromAccountId: cash.id,
            toAccountId: transport.id,
            description: 'Daily commute $i',
          ),
        );
      }

      final List<CategoryUsageStat> stats =
          store.getFrequentCategories(txKind: TxKind.expense, limit: 7);
      expect(stats, isNotEmpty);
      expect(stats.first.accountId, 'exp-transport');
      expect(stats.first.usageCount, greaterThanOrEqualTo(6));
    });

    testWidgets(
        'QuickEntrySheet puts the #1 frequent expense category first without selecting it, shows Option 1 count badges at 360px',
        (WidgetTester tester) async {
      tester.view.physicalSize = const Size(360, 820);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      SharedPreferences.setMockInitialValues(<String, Object>{});
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      final LocalCacheService cacheService = LocalCacheService(prefs);
      final DemoLedgerStore store = DemoLedgerStore();
      final ActiveFamilyContext? ctx =
          await store.fetchActiveFamilyContext('demo-user-head');

      const List<CategoryUsageStat> mockFrequent = <CategoryUsageStat>[
        CategoryUsageStat(accountId: 'exp-transport', usageCount: 22),
        CategoryUsageStat(accountId: 'exp-med', usageCount: 6),
        CategoryUsageStat(accountId: 'exp-edu', usageCount: 4),
      ];

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            localCacheServiceProvider.overrideWithValue(cacheService),
            appLocaleProvider.overrideWith(
              () => _FixedLocaleNotifier(AppLocale.en),
            ),
            currentMembershipProvider.overrideWith((Ref ref) async => ctx),
            transactionsRepositoryProvider.overrideWithValue(store),
            frequentCategoriesProvider(TxKind.expense)
                .overrideWith((Ref ref) async => mockFrequent),
            frequentCategoriesProvider(TxKind.income)
                .overrideWith((Ref ref) async => const <CategoryUsageStat>[]),
          ],
          child: const MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(child: QuickEntrySheet()),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // #1 frequent category (exp-transport) is offered first with its badge
      expect(
        find.byKey(const Key('category_tile_exp-transport')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('category_tile_count_exp-transport')),
        findsOneWidget,
      );
      expect(find.text('22×'), findsOneWidget);
      expect(find.text('6×'), findsOneWidget);
      expect(
        find.byKey(const Key('open_all_categories_chip')),
        findsOneWidget,
      );

      // Nothing is preselected: a category is never guessed.
      expect(find.byKey(const Key('selected_category_caption')), findsNothing);
      await tester.ensureVisible(
        find.byKey(const Key('category_tile_exp-transport')),
      );
      await tester.tap(find.byKey(const Key('category_tile_exp-transport')));
      await tester.pumpAndSettle();
      final Text caption = tester.widget<Text>(
        find.byKey(const Key('selected_category_caption')),
      );
      final FamilyLedgerMetadata meta =
          await store.fetchLedgerMetadata('demo-family-1');
      final FamilyAccount transport =
          meta.accounts.firstWhere((FamilyAccount a) => a.id == 'exp-transport');
      expect(caption.data, contains(transport.name));
    });
  });
}
