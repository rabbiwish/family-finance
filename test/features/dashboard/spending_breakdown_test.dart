import 'package:family_finance/core/cache/local_cache_service.dart';
import 'package:family_finance/core/demo/demo_ledger_store.dart';
import 'package:family_finance/core/l10n/app_strings.dart';
import 'package:family_finance/core/models/accounting_models.dart';
import 'package:family_finance/core/supabase/supabase_client_provider.dart';
import 'package:family_finance/features/dashboard/dashboard_provider.dart';
import 'package:family_finance/features/dashboard/dashboard_screen.dart';
import 'package:family_finance/features/dashboard/spending_breakdown_screen.dart';
import 'package:family_finance/features/onboarding/onboarding_repository.dart';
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
  group('SpendingBreakdownScreen (Option 6: Top-3 Podium + Breakdown + Tx)', () {
    test(
        'buildSpendingCategoryBuckets aggregates expenses + transfer fees with accurate percentages',
        () {
      final DateTime d = DateTime(2026, 12, 18);
      final List<JournalEntrySummary> entries = <JournalEntrySummary>[
        JournalEntrySummary(
          id: 'e1',
          entryDate: d,
          txKind: TxKind.expense,
          amountPaisa: 60000, // ৳600 (60%)
          primaryAccountName: 'Groceries',
          secondaryAccountName: 'Brac Bank',
          attributedMemberId: 'm1',
          attributedMemberName: 'Rokibul',
          createdByMemberId: 'm1',
          createdAt: d,
        ),
        JournalEntrySummary(
          id: 'e2',
          entryDate: d,
          txKind: TxKind.expense,
          amountPaisa: 30000, // ৳300 (30%)
          primaryAccountName: 'Transport',
          secondaryAccountName: 'Cash',
          attributedMemberId: 'm1',
          attributedMemberName: 'Rokibul',
          createdByMemberId: 'm1',
          createdAt: d,
        ),
        JournalEntrySummary(
          id: 't1',
          entryDate: d,
          txKind: TxKind.transfer,
          amountPaisa: 500000,
          primaryAccountName: 'bKash',
          secondaryAccountName: 'Cash',
          attributedMemberId: 'm1',
          attributedMemberName: 'Rokibul',
          createdByMemberId: 'm1',
          createdAt: d,
          feePaisa: 10000, // ৳100 fee (10%)
          feeAccountId: 'fee-1',
          feeAccountName: 'MFS Charge',
        ),
      ];

      final List<SpendingCategoryBucket> buckets = buildSpendingCategoryBuckets(
        entries: entries,
        accounts: const <FamilyAccount>[],
      );

      expect(buckets.length, 3);
      expect(buckets[0].categoryName, 'Groceries');
      expect(buckets[0].sharePercent, closeTo(60.0, 0.01));
      expect(buckets[1].categoryName, 'Transport');
      expect(buckets[1].sharePercent, closeTo(30.0, 0.01));
      expect(buckets[2].categoryName, 'MFS Charge');
      expect(buckets[2].sharePercent, closeTo(10.0, 0.01));
      expect(buckets[2].items.first.isTransferFee, isTrue);
    });

    testWidgets(
        'Tapping Dashboard SpendingDonutCard opens SpendingBreakdownScreen and switches drill-down category at 360px',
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

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            localCacheServiceProvider.overrideWithValue(cacheService),
            appLocaleProvider.overrideWith(
              () => _FixedLocaleNotifier(AppLocale.en),
            ),
            currentMembershipProvider.overrideWith((Ref ref) async => ctx),
            dashboardRepositoryProvider.overrideWithValue(store),
            transactionsRepositoryProvider.overrideWithValue(store),
          ],
          child: const MaterialApp(
            home: Scaffold(body: DashboardScreen()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Scroll to SpendingDonutCard and tap it
      final Finder donutCard = find.byKey(
        const Key('open_spending_breakdown_card'),
      );
      await tester.ensureVisible(donutCard);
      await tester.tap(donutCard);
      await tester.pumpAndSettle();

      // Option 6 elements render cleanly at 360px with zero overflow
      expect(find.byKey(const Key('spending_breakdown_screen')), findsOneWidget);
      expect(
        find.byKey(const Key('breakdown_total_summary_card')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('breakdown_top3_podium')), findsOneWidget);
      expect(find.byKey(const Key('podium_card_0')), findsOneWidget);
      expect(find.byKey(const Key('podium_card_1')), findsOneWidget);
      expect(
        find.byKey(const Key('breakdown_all_categories_card')),
        findsOneWidget,
      );

      // Tap #1 podium card -> opens dedicated CategoryTransactionsScreen (Option 2)
      await tester.tap(find.byKey(const Key('podium_card_0')));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('category_transactions_screen')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('cat_detail_summary_card')), findsOneWidget);
      expect(find.byKey(const Key('cat_detail_acc_pill_all')), findsOneWidget);
      expect(find.byKey(const Key('cat_detail_timeline')), findsOneWidget);
    });
  });
}
