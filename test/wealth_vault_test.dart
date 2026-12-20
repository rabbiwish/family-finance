import 'package:family_finance/core/cache/local_cache_service.dart';
import 'package:family_finance/core/l10n/app_strings.dart';
import 'package:family_finance/core/models/accounting_models.dart';
import 'package:family_finance/core/supabase/supabase_client_provider.dart';
import 'package:family_finance/features/onboarding/onboarding_repository.dart';
import 'package:family_finance/features/transactions/transactions_repository.dart';
import 'package:family_finance/features/wealth/wealth_models.dart';
import 'package:family_finance/features/wealth/wealth_repository.dart';
import 'package:family_finance/features/wealth/wealth_vault_screen.dart';
import 'package:family_finance/features/zakat/zakat_models.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('WealthUnits & WealthPortfolio', () {
    test('converts Bangladesh vori/ana/roti and land katha/bigha accurately', () {
      expect(
        WealthUnits.voriAnaRotiToVori(vori: 2, ana: 8),
        closeTo(2.5, 0.0001),
      );
      expect(WealthUnits.voriToGrams(1), closeTo(11.664, 0.001));
      expect(
        WealthUnits.toDecimals(3, LandAreaUnit.katha),
        closeTo(4.95, 0.001),
      );
      expect(
        WealthUnits.toDecimals(1, LandAreaUnit.bigha),
        closeTo(33.0, 0.001),
      );
    });

    test('computes portfolio gain and identifies zakatable resale land', () {
      const WealthPortfolio portfolio = WealthPortfolio(
        preciousMetals: <PreciousMetalItem>[
          PreciousMetalItem(
            id: 'm1',
            familyId: 'fam_1',
            accountId: 'acc_gold',
            name: '২২K গলার হার',
            metalType: MetalType.gold,
            karat: MetalKarat.k22,
            weightVori: 4.0,
            purchaseRatePerVoriPaisa: 11000000,
            currentRatePerVoriPaisa: 14000000,
            purchaseValuePaisa: 44000000,
            currentValuePaisa: 56000000,
            ownerName: 'আফসানা',
            storageLocation: 'ব্যাংক লকার',
          ),
        ],
        landProperties: <LandPropertyItem>[
          LandPropertyItem(
            id: 'l1',
            familyId: 'fam_1',
            accountId: 'acc_plot',
            name: 'পূর্বাচল ৩ কাঠা প্লট',
            propertyType: LandPropertyType.plot,
            areaValue: 3.0,
            areaUnit: LandAreaUnit.katha,
            purpose: LandPurpose.resaleInvestment,
            purchaseValuePaisa: 350000000,
            currentValuePaisa: 420000000,
            locationMouza: 'পূর্বাচল',
            dagNo: '৪১২',
          ),
          LandPropertyItem(
            id: 'l2',
            familyId: 'fam_1',
            accountId: 'acc_home_land',
            name: 'গ্রামের বাড়ি',
            propertyType: LandPropertyType.agricultural,
            areaValue: 20.0,
            areaUnit: LandAreaUnit.decimal,
            purpose: LandPurpose.personalUse,
            purchaseValuePaisa: 70000000,
            currentValuePaisa: 70000000,
          ),
        ],
      );

      expect(portfolio.totalMetalsValuePaisa, 56000000);
      expect(portfolio.totalLandsValuePaisa, 490000000);
      expect(portfolio.totalValuePaisa, 546000000);
      expect(portfolio.totalGainPaisa, 82000000);
      expect(portfolio.zakatableLandAccountIds, <String>{'acc_plot'});

      // Verify automatic Zakat sync
      final ZakatSummary zakat = ZakatSummary.calculate(
        accounts: const <FamilyAccount>[
          FamilyAccount(
            id: 'acc_gold',
            name: '২২K গলার হার',
            accountType: AccountType.asset,
            subtype: AccountSubtype.preciousMetal,
            balancePaisa: 56000000,
          ),
          FamilyAccount(
            id: 'acc_plot',
            name: 'পূর্বাচল ৩ কাঠা প্লট',
            accountType: AccountType.asset,
            subtype: AccountSubtype.landProperty,
            balancePaisa: 420000000,
          ),
          FamilyAccount(
            id: 'acc_home_land',
            name: 'গ্রামের বাড়ি',
            accountType: AccountType.asset,
            subtype: AccountSubtype.landProperty,
            balancePaisa: 70000000,
          ),
        ],
        config: const ZakatConfig(year: 2026),
        zakatableLandAccountIds: portfolio.zakatableLandAccountIds,
      );

      expect(zakat.trackedMetalsTotalPaisa, 56000000);
      expect(zakat.zakatableLandTotalPaisa, 420000000);
      expect(zakat.fixedAssetCount, 1); // personal-use land excluded!
      expect(zakat.netZakatableWealthPaisa, 476000000);
      // 2.5% of 47,60,000 = 1,19,000 (11900000 paisa)
      expect(zakat.zakatPayablePaisa, 11900000);
    });
  });

  testWidgets('WealthVaultScreen renders Option 1 cleanly at 360px and switches tabs', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final SharedPreferences prefs = await SharedPreferences.getInstance();
    final LocalCacheService cache = LocalCacheService(prefs);
    await cache.setLocale(AppLocale.bn);

    const ActiveFamilyContext ctx = ActiveFamilyContext(
      family: Family(
        id: 'fam_1',
        name: 'Test Family',
        currencyCode: 'BDT',
        currencySymbol: '৳',
      ),
      member: FamilyMember(
        id: 'mem_1',
        familyId: 'fam_1',
        userId: 'user_1',
        displayName: 'Rabbi',
        role: MemberRole.head,
      ),
    );

    const WealthPortfolio portfolio = WealthPortfolio(
      preciousMetals: <PreciousMetalItem>[
        PreciousMetalItem(
          id: 'm1',
          familyId: 'fam_1',
          accountId: 'acc_gold',
          name: '২২K গলার হার ও চুড়ি',
          metalType: MetalType.gold,
          karat: MetalKarat.k22,
          weightVori: 4.0,
          purchaseRatePerVoriPaisa: 11000000,
          currentRatePerVoriPaisa: 14000000,
          purchaseValuePaisa: 44000000,
          currentValuePaisa: 56000000,
          ownerName: 'আফসানা',
          storageLocation: 'ব্যাংক লকার',
        ),
      ],
      landProperties: <LandPropertyItem>[
        LandPropertyItem(
          id: 'l1',
          familyId: 'fam_1',
          accountId: 'acc_plot',
          name: 'পূর্বাচল ৩ কাঠা প্লট',
          propertyType: LandPropertyType.plot,
          areaValue: 3.0,
          areaUnit: LandAreaUnit.katha,
          purpose: LandPurpose.resaleInvestment,
          purchaseValuePaisa: 350000000,
          currentValuePaisa: 420000000,
          locationMouza: 'পূর্বাচল',
          dagNo: '৪১২',
        ),
      ],
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          localCacheServiceProvider.overrideWithValue(cache),
          currentMembershipProvider.overrideWith((Ref ref) async => ctx),
          familyLedgerMetadataProvider.overrideWith(
            (Ref ref) async => FamilyLedgerMetadata(
              accounts: const <FamilyAccount>[],
              members: <FamilyMember>[ctx.member],
              maxLockedMonthEnd: null,
            ),
          ),
          wealthPortfolioProvider.overrideWith((Ref ref) async => portfolio),
        ],
        child: const MaterialApp(
          home: WealthVaultScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('wealth_hero_card')), findsOneWidget);
    expect(find.text('২২K গলার হার ও চুড়ি'), findsOneWidget);

    // Switch to Land & Flat tab
    await tester.tap(find.byKey(const Key('wealth_tab_lands')));
    await tester.pumpAndSettle();
    expect(find.text('পূর্বাচল ৩ কাঠা প্লট'), findsOneWidget);
  });
}
