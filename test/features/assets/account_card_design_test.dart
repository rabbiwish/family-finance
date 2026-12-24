import 'package:family_finance/core/cache/local_cache_service.dart';
import 'package:family_finance/core/demo/demo_ledger_store.dart';
import 'package:family_finance/core/l10n/app_strings.dart';
import 'package:family_finance/core/models/accounting_models.dart';
import 'package:family_finance/core/supabase/supabase_client_provider.dart';
import 'package:family_finance/features/assets/account_card_colors.dart';
import 'package:family_finance/features/assets/assets_repository.dart';
import 'package:family_finance/features/assets/assets_screen.dart';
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
  group('Account custom card colors & Hybrid D Dual-Zone UI', () {
    test('resolveAccountCardColor uses custom hex or smart BD brand defaults',
        () {
      const FamilyAccount bkash = FamilyAccount(
        id: '1',
        name: 'Bkash Mim',
        accountType: AccountType.asset,
        subtype: AccountSubtype.mfs,
      );
      expect(defaultAccountHexColor(bkash), '#E2136E');
      expect(resolveAccountCardColor(bkash), const Color(0xFFE2136E));

      const FamilyAccount bracCustom = FamilyAccount(
        id: '2',
        name: 'Brac Bank--Rokibul',
        accountType: AccountType.asset,
        subtype: AccountSubtype.bank,
        cardColor: '#4F46E5',
      );
      expect(resolveAccountCardColor(bracCustom), const Color(0xFF4F46E5));
    });

    test('sortAccountsBankMfsCash orders Bank -> MFS -> Cash -> Credit Card',
        () {
      final List<FamilyAccount> unsorted = const <FamilyAccount>[
        FamilyAccount(
          id: 'c1',
          name: 'Cash- Rabbi',
          accountType: AccountType.asset,
          subtype: AccountSubtype.cash,
        ),
        FamilyAccount(
          id: 'cc1',
          name: 'UCB Card',
          accountType: AccountType.liability,
          subtype: AccountSubtype.creditCard,
        ),
        FamilyAccount(
          id: 'm1',
          name: 'Bkash Mim',
          accountType: AccountType.asset,
          subtype: AccountSubtype.mfs,
        ),
        FamilyAccount(
          id: 'b2',
          name: 'Pubali Bank',
          accountType: AccountType.asset,
          subtype: AccountSubtype.bank,
        ),
        FamilyAccount(
          id: 'b1',
          name: 'Brac Bank',
          accountType: AccountType.asset,
          subtype: AccountSubtype.bank,
        ),
      ];

      final List<FamilyAccount> sorted = sortAccountsBankMfsCash(unsorted);
      expect(
        sorted.map((FamilyAccount a) => a.id).toList(),
        <String>['b1', 'b2', 'm1', 'c1', 'cc1'],
      );
    });

    test('DemoLedgerStore persists custom cardColor on create, edit, and reset',
        () async {
      final DemoLedgerStore store = DemoLedgerStore();
      final String id = await store.createAccount(
        familyId: 'demo-family-1',
        name: 'Custom Wallet',
        accountType: AccountType.asset,
        subtype: AccountSubtype.mfs,
        cardColor: '#E2136E',
      );

      FamilyLedgerMetadata meta =
          await store.fetchLedgerMetadata('demo-family-1');
      FamilyAccount acc = meta.accounts.firstWhere((FamilyAccount a) => a.id == id);
      expect(acc.cardColor, '#E2136E');

      await store.updateAccount(
        accountId: id,
        name: 'Custom Wallet',
        isArchived: false,
        cardColor: '#059669',
      );
      meta = await store.fetchLedgerMetadata('demo-family-1');
      acc = meta.accounts.firstWhere((FamilyAccount a) => a.id == id);
      expect(acc.cardColor, '#059669');

      // Empty string resets back to Auto (null)
      await store.updateAccount(
        accountId: id,
        name: 'Custom Wallet',
        isArchived: false,
        cardColor: '',
      );
      meta = await store.fetchLedgerMetadata('demo-family-1');
      acc = meta.accounts.firstWhere((FamilyAccount a) => a.id == id);
      expect(acc.cardColor, isNull);
    });

    testWidgets(
        'AssetsScreen renders Hybrid D Dual-Zone cards at 360px and EditAccountSheet updates cardColor',
        (WidgetTester tester) async {
      tester.view.physicalSize = const Size(360, 800);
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
            transactionsRepositoryProvider.overrideWithValue(store),
            assetsAndSettingsRepositoryProvider.overrideWithValue(store),
          ],
          child: const MaterialApp(
            home: Scaffold(body: AssetsScreen()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Savings keep the Hybrid D card with share % and progress bar.
      expect(find.byKey(const Key('account_card_acc-dps')), findsOneWidget);
      expect(find.byKey(const Key('account_share_pct_acc-dps')), findsOneWidget);
      expect(find.byKey(const Key('account_share_bar_acc-dps')), findsOneWidget);

      // Liquid money: own accounts, then the other member's, then joint.
      double top(String key) => tester.getTopLeft(find.byKey(Key(key))).dy;
      final List<double> order = <double>[
        top('liquid_owner_member-head'),
        top('account_card_acc-bank'),
        top('account_card_acc-cash-head'),
        top('liquid_owner_member-wife'),
        top('account_card_acc-cash-wife'),
        top('liquid_owner_joint'),
        top('account_card_acc-bkash'),
      ];
      expect(order, List<double>.of(order)..sort());
      expect(find.byKey(const Key('account_share_pct_acc-bank')), findsNothing);
      expect(tester.takeException(), isNull);

      // Open EditAccountSheet for acc-bank and pick bKash Pink (#E2136E)
      final Finder editBtn = find.byKey(const Key('edit_account_acc-bank'));
      await tester.ensureVisible(editBtn);
      await tester.tap(editBtn);
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('account_color_picker_section')),
        findsOneWidget,
      );
      final Finder pinkSwatch = find.byKey(
        const Key('account_color_swatch_E2136E'),
      );
      await tester.ensureVisible(pinkSwatch);
      await tester.tap(pinkSwatch);
      await tester.pumpAndSettle();

      final Finder saveBtn = find.byKey(const Key('submit_edit_account_button'));
      await tester.ensureVisible(saveBtn);
      await tester.tap(saveBtn);
      await tester.pumpAndSettle();

      final FamilyLedgerMetadata updated =
          await store.fetchLedgerMetadata('demo-family-1');
      final FamilyAccount bank = updated.accounts.firstWhere(
        (FamilyAccount a) => a.id == 'acc-bank',
      );
      expect(bank.cardColor, '#E2136E');
    });
  });
}
