import 'package:family_finance/core/cache/local_cache_service.dart';
import 'package:family_finance/core/l10n/app_strings.dart';
import 'package:family_finance/core/models/accounting_models.dart';
import 'package:family_finance/core/supabase/supabase_client_provider.dart';
import 'package:family_finance/features/onboarding/onboarding_repository.dart';
import 'package:family_finance/features/tax/tax_models.dart';
import 'package:family_finance/features/tax/tax_repository.dart';
import 'package:family_finance/features/tax/tax_screen.dart';
import 'package:family_finance/features/transactions/transactions_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

TaxResult _tax(TaxWorksheet w) =>
    computeTax(TaxInputs(worksheet: w), sampleTaxRules);

int _taka(int paisa) {
  expect(paisa % 100, 0);
  return paisa ~/ 100;
}

void main() {
  group('worked examples of the NBR guide 2026-27', () {
    test('page 56: 50 lakh, a man and a woman', () {
      const Map<TaxHead, int> income = <TaxHead, int>{TaxHead.other: 500000000};
      expect(_taka(_tax(const TaxWorksheet(amounts: income)).taxPaisa), 1110000);
      expect(
        _taka(
          _tax(
            const TaxWorksheet(
              amounts: income,
              payerType: TaxPayerType.womanOr65,
            ),
          ).taxPaisa,
        ),
        1095000,
      );
    });

    test('page 57: parents of two disabled children', () {
      expect(
        _taka(
          _tax(
            const TaxWorksheet(
              amounts: <TaxHead, int>{TaxHead.other: 60000000},
              disabledChildren: 2,
            ),
          ).taxPaisa,
        ),
        10000,
      );
      expect(
        _taka(
          _tax(
            const TaxWorksheet(
              amounts: <TaxHead, int>{TaxHead.other: 70000000},
              disabledChildren: 2,
              payerType: TaxPayerType.womanOr65,
            ),
          ).taxPaisa,
        ),
        15000,
      );
    });

    test('page 61: tax before the rebate', () {
      final TaxResult r = _tax(
        const TaxWorksheet(
          amounts: <TaxHead, int>{TaxHead.other: 98000000},
          payerType: TaxPayerType.womanOr65,
          otherInvestmentPaisa: 31700000,
        ),
      );
      expect(_taka(r.grossTaxPaisa), 64500);
      expect(_taka(r.rebatePaisa), 29400);
    });

    test('pages 68-69: salary, DPS over its cap and the rebate', () {
      final TaxResult r = _tax(
        const TaxWorksheet(
          amounts: <TaxHead, int>{TaxHead.salary: 126000000},
          dpsPaisa: 15000000,
          securitiesPaisa: 10000000,
          otherInvestmentPaisa: 5000000,
        ),
      );
      expect(_taka(r.taxablePaisa), 840000);
      expect(_taka(r.grossTaxPaisa), 51000);
      expect(_taka(r.eligiblePaisa), 270000);
      expect(_taka(r.rebatePaisa), 25200);
      expect(_taka(r.taxPaisa), 25800);
    });
  });

  test('minimum tax starts just above the limit', () {
    TaxResult at(int taka, {bool isNew = false}) => _tax(
      TaxWorksheet(
        amounts: <TaxHead, int>{TaxHead.other: taka * 100},
        isNewPayer: isNew,
      ),
    );
    expect(at(400000).taxPaisa, 0);
    expect(_taka(at(400001).taxPaisa), 5000);
    expect(at(400001).isMinimum, isTrue);
    expect(_taka(at(400001, isNew: true).taxPaisa), 1000);
    expect(at(460000).isMinimum, isFalse);
    expect(_taka(at(460000).taxPaisa), 6000);
  });

  test('salary cap, rent allowances and farming', () {
    final TaxResult r = _tax(
      const TaxWorksheet(
        amounts: <TaxHead, int>{
          TaxHead.salary: 300000000,
          TaxHead.rentHome: 10000000,
          TaxHead.rentShop: 10000000,
          TaxHead.rentOther: 10000000,
          TaxHead.agriculture: 10000000,
        },
      ),
    );
    expect(
      r.lines.map(
        (({TaxHead head, int gross, int allowed}) l) => l.allowed ~/ 100,
      ),
      <int>[500000, 25000, 30000, 0, 0],
    );
    final TaxResult farmer = _tax(
      const TaxWorksheet(
        amounts: <TaxHead, int>{TaxHead.agriculture: 45000000},
      ),
    );
    expect(farmer.taxablePaisa, 0);
  });

  test('ledger income: exempt and special parts stay out, typed wins', () {
    const TaxInputs inputs = TaxInputs(
      income: <TaxIncome>[
        TaxIncome(accountId: 's', name: 'মূল মাসিক বেতন / মজুরি', group: 'চাকরি ও বেতনভিত্তিক আয়', paisa: 60000000),
        TaxIncome(accountId: 'g', name: 'নগদ উপহার (বিয়ে, জন্মদিন, ঈদ সালামি)', group: 'পারিবারিক ও সামাজিক প্রাপ্তি', paisa: 500000),
        TaxIncome(accountId: 'f', name: 'ফ্রিল্যান্সিং প্রজেক্ট থেকে আয়', group: 'ফ্রিল্যান্সিং ও ডিজিটাল আয়', paisa: 700000),
        TaxIncome(accountId: 'l', name: 'স্বর্ণ বা জমি বিক্রির মুনাফা', group: 'বিনিয়োগ ও আর্থিক মুনাফা', paisa: 900000),
      ],
      tdsPaisa: 5000,
    );
    final TaxResult r = computeTax(inputs, sampleTaxRules);
    expect(r.taxablePaisa, 40000000);
    expect(r.exemptPaisa, 1200000);
    expect(r.specialPaisa, 900000);
    expect(r.paidPaisa, 5000);

    final TaxResult typed = computeTax(
      inputs.withWorksheet(
        const TaxWorksheet(
          amounts: <TaxHead, int>{TaxHead.salary: 120000000},
          taxPaidPaisa: 0,
        ).withHead('g', TaxHead.other),
      ),
      sampleTaxRules,
    );
    expect(typed.taxablePaisa, 80000000 + 500000);
    expect(typed.paidPaisa, 0);
  });

  test('the first guess for common categories', () {
    // The same letter typed in two ways must not change the answer.
    const String two = 'বাসা বা ফ্ল্যাট ভা\u09A1\u09BCা';
    const String one = 'বাসা বা ফ্ল্যাট ভা\u09DCা';
    const String group = 'ভা\u09A1\u09BCা ও সম্পদভিত্তিক আ\u09DF';
    expect(defaultTaxHead(two, group), TaxHead.rentHome);
    expect(defaultTaxHead(one, group.replaceAll('\u09A1\u09BC', '\u09DC')), TaxHead.rentHome);
    expect(defaultTaxHead('দোকান বা অফিস স্পেস ভাড়া', group), TaxHead.rentShop);
    expect(defaultTaxHead('গাড়ি বা যন্ত্রপাতি ভাড়া', group), TaxHead.rentOther);
    expect(defaultTaxHead('পেনশন ও অবসরকালীন ভাতা', 'চাকরি ও বেতনভিত্তিক আয়'), TaxHead.exempt);
    expect(defaultTaxHead('কৃষি, মৎস্য ও খামার থেকে আয়', 'ব্যবসা ও স্ব-কর্মসংস্থান আয়'), TaxHead.agriculture);
    expect(defaultTaxHead('পার্ট-টাইম টিউশনি বা কোচিং', 'ফ্রিল্যান্সিং ও ডিজিটাল আয়'), TaxHead.business);
    expect(defaultTaxHead('সঞ্চয়পত্র বা সরকারি বন্ডের মুনাফা', 'বিনিয়োগ ও আর্থিক মুনাফা'), TaxHead.financial);
    expect(defaultTaxHead('My own', null), TaxHead.other);
    expect(incomeYearOf(DateTime(2026, 6, 30)), 2025);
    expect(incomeYearOf(DateTime(2026, 7, 1)), 2026);
  });

  test('a worksheet survives saving and loading', () {
    final TaxWorksheet w = const TaxWorksheet(
      payerType: TaxPayerType.warWounded,
      disabledChildren: 1,
      isNewPayer: true,
      amounts: <TaxHead, int>{TaxHead.rentShop: 5},
      dpsPaisa: 0,
      taxPaidPaisa: 7,
    ).withHead('a', TaxHead.exempt);
    expect(TaxWorksheet.fromJson(w.toJson()).toJson(), w.toJson());
    expect(TaxWorksheet.fromJson(w.toJson()).dpsPaisa, 0);
    expect(TaxWorksheet.fromJson(null).dpsPaisa, isNull);
  });

  testWidgets('typing a salary changes the estimate', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(360, 3000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final LocalCacheService cache = LocalCacheService(
      await SharedPreferences.getInstance(),
    );
    await cache.setLocale(AppLocale.bn);
    final InMemoryTaxRepository repo = InMemoryTaxRepository(
      const TaxInputs(rules: sampleTaxRules),
    );
    const FamilyMember me = FamilyMember(
      id: 'm',
      familyId: 'f',
      userId: 'u',
      displayName: 'Me',
      role: MemberRole.head,
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          supabaseClientProvider.overrideWithValue(null),
          localCacheServiceProvider.overrideWithValue(cache),
          currentMembershipProvider.overrideWith(
            (Ref ref) async => const ActiveFamilyContext(
              family: Family(
                id: 'f',
                name: 'Test',
                currencyCode: 'BDT',
                currencySymbol: '৳',
              ),
              member: me,
            ),
          ),
          familyLedgerMetadataProvider.overrideWith(
            (Ref ref) async => const FamilyLedgerMetadata(
              accounts: <FamilyAccount>[],
              members: <FamilyMember>[me],
              maxLockedMonthEnd: null,
            ),
          ),
          taxRepositoryProvider.overrideWithValue(repo),
        ],
        child: const MaterialApp(home: TaxScreen()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('tax_no_income')), findsOneWidget);
    expect(find.byKey(const Key('tax_disclaimer')), findsOneWidget);
    await tester.tap(find.byKey(const Key('tax_edit_button')));
    await tester.pumpAndSettle();
    final Finder salary = find.byKey(const Key('tax_amount_salary'));
    await tester.ensureVisible(salary);
    await tester.enterText(salary, '1260000');
    final Finder save = find.byKey(const Key('tax_save_button'));
    await tester.ensureVisible(save);
    await tester.pumpAndSettle();
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(repo.current.worksheet.amounts[TaxHead.salary], 126000000);
    expect(
      tester.widget<Text>(find.byKey(const Key('tax_total'))).data,
      contains('৫১,০০০'),
    );
    expect(tester.takeException(), isNull);
  });
}
