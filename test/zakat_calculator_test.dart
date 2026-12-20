import 'package:family_finance/core/cache/local_cache_service.dart';
import 'package:family_finance/core/l10n/app_strings.dart';
import 'package:family_finance/core/models/accounting_models.dart';
import 'package:family_finance/core/supabase/supabase_client_provider.dart';
import 'package:family_finance/features/onboarding/onboarding_repository.dart';
import 'package:family_finance/features/transactions/transactions_repository.dart';
import 'package:family_finance/features/zakat/zakat_calculator_screen.dart';
import 'package:family_finance/features/zakat/zakat_models.dart';
import 'package:family_finance/features/zakat/zakat_pdf_builder.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

List<FamilyAccount> _sampleAccounts() => const <FamilyAccount>[
      FamilyAccount(
        id: 'acc_bank',
        name: 'Brac Bank',
        accountType: AccountType.asset,
        subtype: AccountSubtype.bank,
        balancePaisa: 50000000, // ৳5,00,000
      ),
      FamilyAccount(
        id: 'acc_cash',
        name: 'Cash Wallet',
        accountType: AccountType.asset,
        subtype: AccountSubtype.cash,
        balancePaisa: 10000000, // ৳1,00,000
      ),
      FamilyAccount(
        id: 'acc_dps',
        name: 'Monthly DPS',
        accountType: AccountType.asset,
        subtype: AccountSubtype.savings,
        balancePaisa: 5000000, // ৳50,000
      ),
      FamilyAccount(
        id: 'acc_recv',
        name: 'Office Receivable',
        accountType: AccountType.asset,
        subtype: AccountSubtype.receivable,
        balancePaisa: 2000000, // ৳20,000
      ),
      FamilyAccount(
        id: 'acc_home',
        name: 'Family Apartment',
        accountType: AccountType.asset,
        subtype: AccountSubtype.fixedAsset,
        balancePaisa: 500000000, // ৳50,00,000 — must be excluded!
      ),
      FamilyAccount(
        id: 'acc_cc',
        name: 'UCB Credit Card',
        accountType: AccountType.liability,
        subtype: AccountSubtype.creditCard,
        balancePaisa: 7000000, // ৳70,000
      ),
      FamilyAccount(
        id: 'acc_dep',
        name: 'Tenant Security Deposit',
        accountType: AccountType.liability,
        subtype: AccountSubtype.depositHeld,
        balancePaisa: 10000000, // ৳1,00,000
      ),
      FamilyAccount(
        id: 'cat_zakat',
        name: 'যাকাত ও দান',
        accountType: AccountType.expense,
        subtype: AccountSubtype.category,
      ),
    ];

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('ZakatSummary.calculate', () {
    test('computes exact 2.5% Zakat, excludes fixed assets, deducts liabilities', () {
      final ZakatConfig config = ZakatConfig(
        year: 2026,
        nisabStandard: NisabStandard.silver,
        silverRatePerVoriPaisa: 220000, // 52.5 * 2200 = ৳1,15,500
        goldRatePerVoriPaisa: 14000000, // ৳1,40,000 / vori
        goldVori: 1.0, // +৳1,40,000
        payments: <ZakatPaymentRecord>[
          ZakatPaymentRecord(
            id: 'p1',
            amountPaisa: 600000, // ৳6,000 paid
            paidDate: DateTime(2026, 3, 20),
            recipient: 'Orphanage',
          ),
        ],
      );

      final ZakatSummary summary = ZakatSummary.calculate(
        accounts: _sampleAccounts(),
        config: config,
      );

      // Liquid: 5,00,000 + 1,00,000 = 6,00,000
      expect(summary.liquidTotalPaisa, 60000000);
      // Savings: 50,000
      expect(summary.savingsTotalPaisa, 5000000);
      // Receivables: 20,000
      expect(summary.receivablesTotalPaisa, 2000000);
      // Gold: 1,40,000
      expect(summary.goldValuePaisa, 14000000);
      // Fixed asset count tracked, not added
      expect(summary.fixedAssetCount, 1);
      // Total zakatable assets = 8,10,000
      expect(summary.totalZakatableAssetsPaisa, 81000000);
      // Liabilities = 70,000 + 1,00,000 = 1,70,000
      expect(summary.totalDeductibleLiabilitiesPaisa, 17000000);
      // Net wealth = 6,40,000
      expect(summary.netZakatableWealthPaisa, 64000000);
      // Silver nisab = 1,15,500
      expect(summary.nisabThresholdPaisa, 11550000);
      expect(summary.isZakatDue, isTrue);
      // 2.5% of 6,40,000 = 16,000 (1600000 paisa)
      expect(summary.zakatPayablePaisa, 1600000);
      expect(summary.paidPaisa, 600000);
      expect(summary.remainingPaisa, 1000000);
    });

    test('returns 0 payable when net wealth is below Gold Nisab', () {
      const ZakatConfig config = ZakatConfig(
        year: 2026,
        nisabStandard: NisabStandard.gold,
        goldRatePerVoriPaisa: 14000000, // 7.5 * 1,40,000 = ৳10,50,000
      );

      final ZakatSummary summary = ZakatSummary.calculate(
        accounts: _sampleAccounts(),
        config: config,
      );

      // Net wealth = 6,70,000 - 1,70,000 = 5,00,000 < 10,50,000
      expect(summary.netZakatableWealthPaisa, 50000000);
      expect(summary.nisabThresholdPaisa, 105000000);
      expect(summary.isZakatDue, isFalse);
      expect(summary.zakatPayablePaisa, 0);
    });

    test('respects excludedAccountIds toggle', () {
      const ZakatConfig config = ZakatConfig(
        year: 2026,
        excludedAccountIds: <String>{'acc_cash', 'acc_dep'},
      );

      final ZakatSummary summary = ZakatSummary.calculate(
        accounts: _sampleAccounts(),
        config: config,
      );

      expect(summary.liquidTotalPaisa, 50000000); // Cash excluded
      expect(summary.totalDeductibleLiabilitiesPaisa, 7000000); // Deposit excluded
    });
  });

  test('ZakatPdfBuilder generates Bengali HTML containing family name and totals', () {
    final ZakatSummary summary = ZakatSummary.calculate(
      accounts: _sampleAccounts(),
      config: const ZakatConfig(year: 2026),
    );
    final String html = ZakatPdfBuilder.generateHtml(
      summary,
      familyName: 'হক পরিবার',
      currencySymbol: '৳',
      locale: AppLocale.bn,
    );
    expect(html, contains('হক পরিবার'));
    expect(html, contains('অটো যাকাত বিবরণী'));
    expect(html, contains('১২,৫০০')); // 2.5% of 5,00,000 = 12,500
  });

  testWidgets('ZakatCalculatorScreen renders cleanly at 360px and toggles Nisab', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final ActiveFamilyContext ctx = ActiveFamilyContext(
      family: const Family(
        id: 'fam_1',
        name: 'Test Family',
        currencyCode: 'BDT',
        currencySymbol: '৳',
      ),
      member: const FamilyMember(
        id: 'mem_1',
        familyId: 'fam_1',
        userId: 'user_1',
        displayName: 'Rabbi',
        role: MemberRole.head,
      ),
    );

    final FamilyLedgerMetadata meta = FamilyLedgerMetadata(
      accounts: _sampleAccounts(),
      members: <FamilyMember>[ctx.member],
      maxLockedMonthEnd: null,
    );

    final SharedPreferences prefs = await SharedPreferences.getInstance();
    final LocalCacheService cache = LocalCacheService(prefs);
    await cache.setLocale(AppLocale.bn);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          localCacheServiceProvider.overrideWithValue(cache),
          currentMembershipProvider.overrideWith((Ref ref) async => ctx),
          familyLedgerMetadataProvider.overrideWith((Ref ref) async => meta),
        ],
        child: const MaterialApp(
          home: ZakatCalculatorScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('zakat_hero_card')), findsOneWidget);
    expect(find.byKey(const Key('zakat_payable_amount')), findsOneWidget);
    // Silver Nisab default: 2.5% of 5,00,000 = ৳১২,৫০০
    expect(find.text('৳১২,৫০০'), findsOneWidget);

    // Switch to Gold Nisab -> 5,00,000 < 10,50,000 -> ৳০
    await tester.tap(find.byKey(const Key('zakat_nisab_gold_tab')));
    await tester.pumpAndSettle();
    expect(find.text('৳০'), findsOneWidget);

    // Switch back to Silver Nisab -> ৳১২,৫০০
    await tester.tap(find.byKey(const Key('zakat_nisab_silver_tab')));
    await tester.pumpAndSettle();
    expect(find.text('৳১২,৫০০'), findsOneWidget);
  });
}
