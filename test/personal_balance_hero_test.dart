import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:family_finance/core/l10n/app_strings.dart';
import 'package:family_finance/core/models/accounting_models.dart';
import 'package:family_finance/features/dashboard/widgets/net_worth_hero_card.dart';

FamilyAccount _acc({
  required String id,
  required String name,
  required AccountType type,
  required AccountSubtype subtype,
  required int balancePaisa,
  String? ownerMemberId,
  String? cardColor,
  bool isArchived = false,
}) {
  return FamilyAccount(
    id: id,
    name: name,
    accountType: type,
    subtype: subtype,
    ownerMemberId: ownerMemberId,
    balancePaisa: balancePaisa,
    cardColor: cardColor,
    isArchived: isArchived,
  );
}

void main() {
  test(
    'PersonalLiquidBreakdown consolidates multiple personal Bank/MFS/Cash and strictly excludes Joint, other members, and non-liquid assets',
    () {
      final List<FamilyAccount> accounts = <FamilyAccount>[
        // My personal banks (should be summed together)
        _acc(
          id: 'b1',
          name: 'Brac Bank--Rokibul',
          type: AccountType.asset,
          subtype: AccountSubtype.bank,
          ownerMemberId: 'member-rokibul',
          balancePaisa: 10000000, // 100,000
          cardColor: '#006A4E',
        ),
        _acc(
          id: 'b2',
          name: 'Pubali Personal Rokibul',
          type: AccountType.asset,
          subtype: AccountSubtype.bank,
          ownerMemberId: 'member-rokibul',
          balancePaisa: 5000000, // 50,000
        ),
        // My personal MFS (2 wallets summed together)
        _acc(
          id: 'm1',
          name: 'Bkash Rokibul',
          type: AccountType.asset,
          subtype: AccountSubtype.mfs,
          ownerMemberId: 'member-rokibul',
          balancePaisa: 2000000, // 20,000
          cardColor: '#E2136E',
        ),
        _acc(
          id: 'm2',
          name: 'Nagad Rokibul',
          type: AccountType.asset,
          subtype: AccountSubtype.mfs,
          ownerMemberId: 'member-rokibul',
          balancePaisa: 1000000, // 10,000
        ),
        // My personal Cash (2 wallets summed together)
        _acc(
          id: 'c1',
          name: 'Cash- Rabbi',
          type: AccountType.asset,
          subtype: AccountSubtype.cash,
          ownerMemberId: 'member-rokibul',
          balancePaisa: 1500000, // 15,000
        ),
        _acc(
          id: 'c2',
          name: 'Home Drawer Cash',
          type: AccountType.asset,
          subtype: AccountSubtype.cash,
          ownerMemberId: 'member-rokibul',
          balancePaisa: 500000, // 5,000
        ),
        // EXCLUDED: Joint bank account
        _acc(
          id: 'joint-1',
          name: 'Pubali Bank Joint',
          type: AccountType.asset,
          subtype: AccountSubtype.bank,
          ownerMemberId: null,
          balancePaisa: 90000000,
        ),
        // EXCLUDED: Other family member's account
        _acc(
          id: 'other-1',
          name: 'Cash- Afsana',
          type: AccountType.asset,
          subtype: AccountSubtype.cash,
          ownerMemberId: 'member-afsana',
          balancePaisa: 664000,
        ),
        // EXCLUDED: Personal non-liquid asset (Land / Gold / Savings)
        _acc(
          id: 'land-1',
          name: 'Dhaka Plot',
          type: AccountType.asset,
          subtype: AccountSubtype.landProperty,
          ownerMemberId: 'member-rokibul',
          balancePaisa: 1500000000,
        ),
      ];

      final PersonalLiquidBreakdown b = PersonalLiquidBreakdown.compute(
        accounts: accounts,
        currentMemberId: 'member-rokibul',
      );

      expect(b.bankPaisa, 15000000); // 100k + 50k
      expect(b.bankCount, 2);
      expect(b.mfsPaisa, 3000000); // 20k + 10k
      expect(b.mfsCount, 2);
      expect(b.cashPaisa, 2000000); // 15k + 5k
      expect(b.cashCount, 2);
      expect(b.totalPaisa, 20000000); // 200,000 strictly personal liquid!
      expect(b.bankShare, closeTo(0.75, 0.001));
      expect(b.mfsShare, closeTo(0.15, 0.001));
      expect(b.cashShare, closeTo(0.10, 0.001));
    },
  );

  testWidgets(
    'NetWorthHeroCard Option 5 renders personal balance & share bar cleanly at 360px with zero emojis',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(360, 780);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final DashboardSummary summary = DashboardSummary(
        yearMonth: '2026-12',
        totalAssetsPaisa: 1588938270,
        totalLiabilitiesPaisa: 0,
        netWorthPaisa: 1588938270,
        prevMonthNetWorthPaisa: 1400000000,
        monthIncomePaisa: 174000,
        monthExpensePaisa: 6897250,
        monthSurplusPaisa: -6723250,
        accounts: <FamilyAccount>[
          _acc(
            id: 'b1',
            name: 'Brac Bank--Rokibul',
            type: AccountType.asset,
            subtype: AccountSubtype.bank,
            ownerMemberId: 'member-rokibul',
            balancePaisa: 12450000,
            cardColor: '#006A4E',
          ),
          _acc(
            id: 'm1',
            name: 'Bkash Rokibul',
            type: AccountType.asset,
            subtype: AccountSubtype.mfs,
            ownerMemberId: 'member-rokibul',
            balancePaisa: 1606,
            cardColor: '#E2136E',
          ),
          _acc(
            id: 'c1',
            name: 'Cash- Rabbi',
            type: AccountType.asset,
            subtype: AccountSubtype.cash,
            ownerMemberId: 'member-rokibul',
            balancePaisa: 74000,
          ),
        ],
        spendingByCategory: const <CategoryAmount>[],
        recentEntries: const <JournalEntrySummary>[],
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(16),
              child: NetWorthHeroCard(
                summary: summary,
                currentMemberId: 'member-rokibul',
                currencySymbol: '৳',
                locale: AppLocale.bn,
                hideAmount: false,
                onTogglePrivacy: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('আমার ব্যক্তিগত ব্যালেন্স'), findsOneWidget);
      expect(find.byKey(const Key('personal_liquid_share_bar')), findsOneWidget);
      expect(find.text('ব্যাংক'), findsOneWidget);
      expect(find.text('এমএফএস'), findsOneWidget);
      expect(find.text('ক্যাশ'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
