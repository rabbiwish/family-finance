import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:family_finance/core/cache/local_cache_service.dart';
import 'package:family_finance/core/models/accounting_models.dart';
import 'package:family_finance/core/supabase/supabase_client_provider.dart';
import 'package:family_finance/features/credit_cards/credit_card_emi_models.dart';
import 'package:family_finance/features/credit_cards/credit_card_emi_repository.dart';
import 'package:family_finance/features/credit_cards/credit_card_models.dart';
import 'package:family_finance/features/credit_cards/credit_card_repository.dart';
import 'package:family_finance/features/credit_cards/credit_cards_screen.dart';
import 'package:family_finance/features/onboarding/onboarding_repository.dart';
import 'package:family_finance/features/transactions/transaction_detail_sheet.dart';
import 'package:family_finance/features/transactions/transactions_repository.dart';

void main() {
  test(
    'CreditCardEmi computes exact UCB statement blocked principal and available limit',
    () {
      // UCB Statement (Nov 2026):
      // Card Limit: 2,00,000.00 | Current Statement Bill: 25,882.43
      // EMI 1: 7 of 24 @ 913.21/mo -> 17 remaining
      // EMI 2: 4 of 6 @ 16,666.67/mo -> 2 remaining
      final CreditCardEmi emi1 = CreditCardEmi(
        id: 'emi-1',
        familyId: 'fam-1',
        creditCardId: 'card-1',
        cardAccountId: 'acc-card-1',
        title: 'UCB 24M EMI',
        principalPaisa: 2191704,
        monthlyInstallmentPaisa: 91321,
        totalInstallments: 24,
        billedInstallments: 7,
        startDate: DateTime(2026, 4, 25),
      );

      final CreditCardEmi emi2 = CreditCardEmi(
        id: 'emi-2',
        familyId: 'fam-1',
        creditCardId: 'card-1',
        cardAccountId: 'acc-card-1',
        title: 'UCB 6M EMI',
        principalPaisa: 10000000,
        monthlyInstallmentPaisa: 1666667,
        defaultInterestPaisa: 111674,
        totalInstallments: 6,
        billedInstallments: 4,
        startDate: DateTime(2026, 7, 25),
      );

      expect(emi1.remainingInstallments, 17);
      expect(emi1.remainingPrincipalPaisa, 17 * 91321); // 1,552,457
      expect(emi2.remainingInstallments, 2);
      expect(emi2.remainingPrincipalPaisa, 2 * 1666667); // 3,333,334

      final int blockedEmiPaisa =
          emi1.remainingPrincipalPaisa + emi2.remainingPrincipalPaisa;
      expect(blockedEmiPaisa, 4885791); // 48,857.91

      const int cardLimitPaisa = 20000000; // 2,00,000.00
      // Card ledger balance IS total liability (regular spend + unbilled EMI principal):
      // e.g. 9,567.59 regular + 61,333.21 EMI = 70,900.80 total owed
      const int totalOwedPaisa = 7090080;
      final int effectiveAvailablePaisa = cardLimitPaisa - totalOwedPaisa;
      // Matches UCB bank Available Credit: 1,29,099.17 (within 3 paisa rounding)
      expect(effectiveAvailablePaisa, 12909920);

      // Freshly converted 0/12 EMI uses exact principalPaisa
      final CreditCardEmi emiNew = CreditCardEmi(
        id: 'emi-3',
        familyId: 'fam-1',
        creditCardId: 'card-1',
        cardAccountId: 'acc-card-1',
        title: 'Converted Purchase',
        principalPaisa: 1247530,
        monthlyInstallmentPaisa: 103961,
        totalInstallments: 12,
        billedInstallments: 0,
        startDate: DateTime(2026, 12, 22),
      );
      expect(emiNew.isActive, isTrue);
      expect(emiNew.isCompleted, isFalse);
      expect(emiNew.remainingPrincipalPaisa, 1247530);

      // Completed EMI blocks 0
      final CreditCardEmi completed = CreditCardEmi(
        id: 'emi-4',
        familyId: 'fam-1',
        creditCardId: 'card-1',
        cardAccountId: 'acc-card-1',
        title: 'Old EMI',
        principalPaisa: 1200000,
        monthlyInstallmentPaisa: 100000,
        totalInstallments: 12,
        billedInstallments: 12,
        startDate: DateTime(2025, 1, 1),
        status: 'COMPLETED',
      );
      expect(completed.isCompleted, isTrue);
      expect(completed.isActive, isFalse);
      expect(completed.remainingPrincipalPaisa, 0);

      // Round-up to next multiple of 10 currency units for bill payment suggestion
      expect(ceilToNextTenTakaPaisa(2930382), 2931000); // 29,303.82 -> 29,310.00
      expect(ceilToNextTenTakaPaisa(2930000), 2930000); // 29,300.00 -> 29,300.00
      expect(ceilToNextTenTakaPaisa(2930001), 2931000); // 29,300.01 -> 29,310.00
      expect(ceilToNextTenTakaPaisa(0), 0);
    },
  );

  testWidgets(
    'CreditCardsScreen renders Option 1 EMI summary and inline EMI cards cleanly at 360px',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(360, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      const ActiveFamilyContext ctx = ActiveFamilyContext(
        family: Family(
          id: 'fam-1',
          name: 'Haque Family',
          currencyCode: 'BDT',
          currencySymbol: '৳',
        ),
        member: FamilyMember(
          id: 'mem-1',
          familyId: 'fam-1',
          userId: 'user-1',
          displayName: 'Rokibul',
          role: MemberRole.head,
          isActive: true,
        ),
      );

      const FamilyAccount cardAccount = FamilyAccount(
        id: 'acc-card-1',
        name: 'UCB Credit Card',
        accountType: AccountType.liability,
        subtype: AccountSubtype.creditCard,
        balancePaisa: 2588243,
      );

      const FamilyAccount bankAccount = FamilyAccount(
        id: 'acc-bank-1',
        name: 'BRAC Bank',
        accountType: AccountType.asset,
        subtype: AccountSubtype.bank,
        balancePaisa: 10000000,
      );

      const CreditCard ucbCard = CreditCard(
        id: 'card-1',
        accountId: 'acc-card-1',
        bankName: 'UCB Bank',
        creditLimitPaisa: 20000000,
        statementDay: 25,
        dueDay: 10,
        notes: '',
      );

      final List<CreditCardEmi> emis = <CreditCardEmi>[
        CreditCardEmi(
          id: 'emi-1',
          familyId: 'fam-1',
          creditCardId: 'card-1',
          cardAccountId: 'acc-card-1',
          title: 'Laptop 24M EMI',
          principalPaisa: 2191704,
          monthlyInstallmentPaisa: 91321,
          totalInstallments: 24,
          billedInstallments: 7,
          startDate: DateTime(2026, 4, 25),
        ),
        CreditCardEmi(
          id: 'emi-2',
          familyId: 'fam-1',
          creditCardId: 'card-1',
          cardAccountId: 'acc-card-1',
          title: 'AC 6M EMI',
          principalPaisa: 10000000,
          monthlyInstallmentPaisa: 1666667,
          defaultInterestPaisa: 111674,
          totalInstallments: 6,
          billedInstallments: 4,
          startDate: DateTime(2026, 7, 25),
        ),
      ];

      SharedPreferences.setMockInitialValues(<String, Object>{});
      final SharedPreferences prefs = await SharedPreferences.getInstance();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            localCacheServiceProvider.overrideWithValue(
              LocalCacheService(prefs),
            ),
            currentMembershipProvider.overrideWith((Ref ref) async => ctx),
            familyLedgerMetadataProvider.overrideWith(
              (Ref ref) async => FamilyLedgerMetadata(
                accounts: const <FamilyAccount>[cardAccount, bankAccount],
                members: <FamilyMember>[ctx.member],
                maxLockedMonthEnd: null,
              ),
            ),
            creditCardsProvider.overrideWith(
              (Ref ref) async => const CreditCardsData(
                cards: <CreditCard>[ucbCard],
                linesByAccount: <String, List<CardLine>>{},
              ),
            ),
            creditCardEmisProvider.overrideWith((Ref ref) async => emis),
          ],
          child: const MaterialApp(home: CreditCardsScreen()),
        ),
      );

      await tester.pumpAndSettle();

      // Option 1 three-box summary (EMI is part of total owed, never double-counted)
      expect(find.text('Total owed'), findsOneWidget);
      expect(find.text('In EMI'), findsOneWidget);
      expect(find.text('Bank limit left'), findsOneWidget);

      // Option 1 Upcoming Statement Bill Forecast card & expandable non-EMI spend
      expect(find.byKey(const Key('upcoming_bill_forecast_card-1')), findsOneWidget);
      expect(find.byKey(const Key('estimated_bill_total_card-1')), findsOneWidget);
      await tester.tap(find.byKey(const Key('toggle_non_emi_spend_card-1')));
      await tester.pumpAndSettle();

      // Inline active EMI cards and controls (including Edit & Post buttons)
      expect(find.text('Active EMIs (2)'), findsOneWidget);
      expect(find.text('Laptop 24M EMI'), findsOneWidget);
      expect(find.text('AC 6M EMI'), findsOneWidget);
      expect(find.text('+ EMI'), findsOneWidget);
      expect(find.byKey(const Key('post_emi_emi-1')), findsOneWidget);
      expect(find.byKey(const Key('post_emi_emi-2')), findsOneWidget);
      expect(find.byKey(const Key('edit_emi_emi-1')), findsOneWidget);
      expect(find.byKey(const Key('edit_emi_emi-2')), findsOneWidget);

      // No layout exceptions
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'TransactionDetailSheet shows Option 1 Purple Quick-Tenure Convert-to-EMI card for credit card expense at 360px',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(360, 820);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      const ActiveFamilyContext ctx = ActiveFamilyContext(
        family: Family(
          id: 'fam-1',
          name: 'Haque Family',
          currencyCode: 'BDT',
          currencySymbol: '৳',
        ),
        member: FamilyMember(
          id: 'mem-1',
          familyId: 'fam-1',
          userId: 'user-1',
          displayName: 'Rokibul',
          role: MemberRole.head,
          isActive: true,
        ),
      );

      const FamilyAccount cardAccount = FamilyAccount(
        id: 'acc-card-1',
        name: 'UCB Credit Card',
        accountType: AccountType.liability,
        subtype: AccountSubtype.creditCard,
        balancePaisa: 7090080,
      );

      const FamilyAccount expAccount = FamilyAccount(
        id: 'acc-exp-1',
        name: 'Home Appliances',
        accountType: AccountType.expense,
        subtype: AccountSubtype.category,
        balancePaisa: 1247530,
      );

      const CreditCard ucbCard = CreditCard(
        id: 'card-1',
        accountId: 'acc-card-1',
        bankName: 'UCB Bank',
        creditLimitPaisa: 20000000,
        statementDay: 25,
        dueDay: 10,
        notes: '',
      );

      final JournalEntrySummary ovenTx = JournalEntrySummary(
        id: 'tx-oven-1',
        txKind: TxKind.expense,
        status: EntryStatus.posted,
        entryDate: DateTime(2026, 12, 9),
        description: 'Sumi Oven',
        amountPaisa: 1247530,
        primaryAccountName: 'Home Appliances',
        secondaryAccountName: 'UCB Credit Card',
        createdByMemberId: 'mem-1',
        attributedMemberId: 'mem-1',
        attributedMemberName: 'Rokibul',
        createdAt: DateTime(2026, 12, 9, 10, 0),
      );

      SharedPreferences.setMockInitialValues(<String, Object>{});
      final SharedPreferences prefs = await SharedPreferences.getInstance();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            localCacheServiceProvider.overrideWithValue(
              LocalCacheService(prefs),
            ),
            currentMembershipProvider.overrideWith((Ref ref) async => ctx),
            familyLedgerMetadataProvider.overrideWith(
              (Ref ref) async => FamilyLedgerMetadata(
                accounts: const <FamilyAccount>[cardAccount, expAccount],
                members: <FamilyMember>[ctx.member],
                maxLockedMonthEnd: null,
              ),
            ),
            creditCardsProvider.overrideWith(
              (Ref ref) async => const CreditCardsData(
                cards: <CreditCard>[ucbCard],
                linesByAccount: <String, List<CardLine>>{},
              ),
            ),
            creditCardEmisProvider.overrideWith(
              (Ref ref) async => const <CreditCardEmi>[],
            ),
          ],
          child: MaterialApp(
            home: Scaffold(body: TransactionDetailSheet(entry: ovenTx)),
          ),
        ),
      );

      await tester.pumpAndSettle();

      expect(find.byKey(const Key('tx_convert_to_emi_card')), findsOneWidget);
      expect(find.byKey(const Key('emi_tenure_chip_3')), findsOneWidget);
      expect(find.byKey(const Key('emi_tenure_chip_6')), findsOneWidget);
      expect(find.byKey(const Key('emi_tenure_chip_12')), findsOneWidget);
      expect(find.byKey(const Key('emi_tenure_chip_24')), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
