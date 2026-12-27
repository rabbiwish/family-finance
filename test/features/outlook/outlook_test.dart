import 'package:family_finance/core/cache/local_cache_service.dart';
import 'package:family_finance/core/l10n/app_strings.dart';
import 'package:family_finance/core/models/accounting_models.dart';
import 'package:family_finance/core/supabase/supabase_client_provider.dart';
import 'package:family_finance/features/credit_cards/credit_card_emi_models.dart';
import 'package:family_finance/features/credit_cards/credit_card_models.dart';
import 'package:family_finance/features/dues/dues_models.dart';
import 'package:family_finance/features/loans/loan_models.dart';
import 'package:family_finance/features/onboarding/onboarding_repository.dart';
import 'package:family_finance/features/outlook/outlook_models.dart';
import 'package:family_finance/features/outlook/outlook_repository.dart';
import 'package:family_finance/features/outlook/outlook_screen.dart';
import 'package:family_finance/features/recurring/recurring_bill_models.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

FamilyAccount _account(
  String id,
  AccountSubtype subtype,
  int balance, {
  AccountType type = AccountType.asset,
}) => FamilyAccount(
  id: id,
  name: id,
  accountType: type,
  subtype: subtype,
  balancePaisa: balance,
);

RecurringBill _bill(
  String id, {
  int amount = 100000,
  int day = 15,
  RecurringFrequency frequency = RecurringFrequency.monthly,
  DateTime? paid,
  String account = 'bank',
}) => RecurringBill(
  id: id,
  familyId: 'f',
  title: id,
  amountPaisa: amount,
  categoryAccountId: 'cat',
  paymentAccountId: account,
  frequency: frequency,
  dueDay: day,
  lastPaidOn: paid,
  createdBy: 'u',
);

const CreditCard _card = CreditCard(
  id: 'c1',
  accountId: 'card',
  bankName: 'Bank',
  creditLimitPaisa: 20000000,
  statementDay: 26,
  dueDay: 10,
  notes: '',
);

CreditCardEmi _emi({
  int billed = 4,
  DateTime? updated,
  DateTime? start,
}) => CreditCardEmi(
  id: 'e1',
  familyId: 'f',
  creditCardId: 'c1',
  cardAccountId: 'card',
  title: 'Phone',
  principalPaisa: 6000000,
  monthlyInstallmentPaisa: 1000000,
  defaultInterestPaisa: 50000,
  totalInstallments: 6,
  billedInstallments: billed,
  startDate: start ?? DateTime(2026, 8, 1),
  updatedAt: updated ?? DateTime(2026, 12, 26, 9),
);

final List<FamilyAccount> _accounts = <FamilyAccount>[
  _account('cash', AccountSubtype.cash, 1000000),
  _account('bank', AccountSubtype.bank, 5000000),
  _account('dps', AccountSubtype.savings, 9000000),
];

void main() {
  group('left at the end of the month', () {
    test('counts usual days, unpaid bills and the rest of the income', () {
      final OutlookData data = OutlookData(
        accounts: _accounts,
        bills: <RecurringBill>[
          _bill('rent', day: 25),
          _bill('net', day: 5, paid: DateTime(2026, 12, 4)),
          _bill('gas', day: 28, amount: 0),
        ],
        inputs: const OutlookInputs(
          sampleDays: 30,
          liquidSpentPaisa: 3000000,
          monthIncomePaisa: 3000000,
          settings: OutlookSettings(monthlyIncomePaisa: 4000000),
        ),
      );
      final MoneyOutlook o = computeOutlook(data, DateTime(2026, 12, 21, 15));
      expect(o.end, DateTime(2026, 12, 31));
      expect(o.days, 10);
      expect(o.startPaisa, 6000000, reason: 'savings are not spending money');
      expect(o.dailyTotalPaisa, 1000000);
      expect(o.incomePaisa, 1000000);
      expect(o.paymentsPaisa, 100000);
      expect(o.unknownPayments, 1);
      expect(o.leftPaisa, 6000000 + 1000000 - 1000000 - 100000);

      final MoneyOutlook next = computeOutlook(
        data,
        DateTime(2026, 12, 21),
        nextMonth: true,
      );
      expect(next.end, DateTime(2027, 1, 31));
      // rent twice, internet once in January.
      expect(next.paymentsPaisa, 300000);
      expect(next.incomePaisa, 5000000);
    });

    test('unknown income stays unknown, and a few days are no average', () {
      final MoneyOutlook o = computeOutlook(
        const OutlookData(
          inputs: OutlookInputs(sampleDays: 6, liquidSpentPaisa: 600000),
        ),
        DateTime(2026, 12, 10),
      );
      expect(o.incomePaisa, isNull);
      expect(o.dailyPaisa, 0);
    });

    test('weekly bills repeat and an overdue bill still counts', () {
      final MoneyOutlook o = computeOutlook(
        OutlookData(
          bills: <RecurringBill>[
            _bill('weekly', day: 5, frequency: RecurringFrequency.weekly),
            _bill('late', day: 3),
          ],
          inputs: const OutlookInputs(),
        ),
        DateTime(2026, 12, 9), // a Wednesday
      );
      expect(
        o.payments
            .where((OutlookPayment p) => p.title == 'weekly')
            .map((OutlookPayment p) => p.date.day),
        <int>[11, 18, 25],
      );
      expect(o.payments.first.title, 'late');
    });

    test('a partly paid installment, never more than the loan', () {
      const Loan loan = Loan(
        id: 'l',
        accountId: 'loan',
        lenderName: 'Bank',
        principalPaisa: 900000,
        ratePercent: 0,
        installmentPaisa: 500000,
        dueDay: 20,
        startDate: null,
        endDate: null,
        notes: '',
      );
      final MoneyOutlook o = computeOutlook(
        OutlookData(
          accounts: <FamilyAccount>[
            _account(
              'loan',
              AccountSubtype.loan,
              700000,
              type: AccountType.liability,
            ),
          ],
          loans: const LoansData(
            loans: <Loan>[loan],
            repaidThisMonthByAccount: <String, int>{'loan': 200000},
          ),
          inputs: const OutlookInputs(),
        ),
        DateTime(2026, 12, 10),
        nextMonth: true,
      );
      expect(o.payments.map((OutlookPayment p) => p.amountPaisa), <int>[
        300000,
        400000,
      ]);
    });

    test('debts with a date count; money owed to us is only mentioned', () {
      final MoneyOutlook o = computeOutlook(
        OutlookData(
          dues: <DueContact>[
            DueContact(
              id: 'a',
              name: 'A',
              payablePaisa: 70000,
              dueDate: DateTime(2026, 12, 20),
            ),
            DueContact(
              id: 'b',
              name: 'B',
              receivablePaisa: 90000,
              dueDate: DateTime(2026, 12, 20),
            ),
          ],
          inputs: const OutlookInputs(),
        ),
        DateTime(2026, 12, 10),
      );
      expect(o.paymentsPaisa, 70000);
      expect(o.owedToUsPaisa, 90000);
      expect(o.leftPaisa, -70000);
    });
  });

  group('card bill with EMI', () {
    // 20,000 not billed yet plus 5,000 of purchases, 1,000 after the statement.
    final List<CardLine> after = <CardLine>[
      CardLine(date: DateTime(2026, 12, 27), debitPaisa: 0, creditPaisa: 100000),
    ];

    test('leaves out the principal the bank has not billed', () {
      final CardStatus st = computeCardStatus(
        _card,
        2600000,
        after,
        DateTime(2026, 12, 28),
        emis: <CreditCardEmi>[_emi()],
      );
      expect(st.billOutstandingPaisa, 500000);
      expect(st.nextBillBasePaisa, 100000);
    });

    test('adds an installment on the statement that nobody posted', () {
      final CardStatus st = computeCardStatus(
        _card,
        2600000,
        after,
        DateTime(2026, 12, 28),
        emis: <CreditCardEmi>[_emi(updated: DateTime(2026, 12, 1))],
      );
      expect(st.billOutstandingPaisa, 500000 + 1050000);
      expect(st.nextBillBasePaisa, 100000);
    });

    test('an overpaid bill lowers the next one', () {
      final CardStatus st = computeCardStatus(
        _card,
        1900000,
        <CardLine>[
          ...after,
          CardLine(
            date: DateTime(2026, 12, 28),
            debitPaisa: 700000,
            creditPaisa: 0,
          ),
        ],
        DateTime(2026, 12, 28),
        emis: <CreditCardEmi>[_emi()],
      );
      expect(st.billOutstandingPaisa, 0);
      expect(st.nextBillBasePaisa, -100000);
    });

    test('this bill in January, the next one in February', () {
      final OutlookData data = OutlookData(
        accounts: <FamilyAccount>[
          _account(
            'card',
            AccountSubtype.creditCard,
            2600000,
            type: AccountType.liability,
          ),
        ],
        cards: CreditCardsData(
          cards: const <CreditCard>[_card],
          linesByAccount: <String, List<CardLine>>{'card': after},
        ),
        emis: <CreditCardEmi>[_emi()],
        inputs: const OutlookInputs(
          sampleDays: 10,
          cardSpentPaisa: <String, int>{'card': 100000},
        ),
      );
      final MoneyOutlook jan = computeOutlook(
        data,
        DateTime(2026, 12, 28),
        nextMonth: true,
      );
      expect(jan.payments.single.kind, OutlookKind.card);
      expect(jan.payments.single.amountPaisa, 500000);

      final MoneyOutlook feb = computeOutlook(
        data,
        DateTime(2027, 1, 5),
        nextMonth: true,
      );
      final OutlookPayment next = feb.payments.last;
      expect(next.kind, OutlookKind.nextCard);
      expect(next.date, DateTime(2027, 2, 10));
      expect(next.amountPaisa, 100000 + 1050000 + 21 * 10000);
    });
  });

  test('emergency fund adds bills and installments to the usual month', () {
    const OutlookInputs inputs = OutlookInputs(
      sampleDays: 10,
      liquidSpentPaisa: 100000,
      cardSpentPaisa: <String, int>{'card': 50000},
    );
    final OutlookData data = OutlookData(
      accounts: _accounts,
      bills: <RecurringBill>[
        _bill('rent'),
        _bill('tax', amount: 120000, frequency: RecurringFrequency.yearly),
      ],
      emis: <CreditCardEmi>[_emi()],
      inputs: inputs,
    );
    final EmergencyFund f = computeEmergencyFund(data);
    expect(f.savedPaisa, 6000000);
    expect(f.needPaisa, 450000 + 110000 + 1050000);
    expect(f.missingPaisa, 0);

    final EmergencyFund typed = computeEmergencyFund(
      OutlookData(
        accounts: _accounts,
        inputs: inputs.withSettings(
          const OutlookSettings(
            targetMonths: 6,
            monthlyNeedPaisa: 3000000,
            fundAccountIds: <String>{'dps'},
          ),
        ),
      ),
    );
    expect(typed.months, 3);
    expect(typed.missingPaisa, 9000000);
    expect(
      computeEmergencyFund(const OutlookData(inputs: OutlookInputs())).months,
      isNull,
    );
    expect(monthsText(2.58, AppLocale.en), '2.5');
    expect(monthsText(3, AppLocale.en), '3');
  });

  testWidgets('the head enters the income and the fund target', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(360, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final LocalCacheService cache = LocalCacheService(
      await SharedPreferences.getInstance(),
    );
    await cache.setLocale(AppLocale.bn);
    final InMemoryOutlookRepository repo = InMemoryOutlookRepository(
      const OutlookInputs(sampleDays: 10, liquidSpentPaisa: 1000000),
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
              member: FamilyMember(
                id: 'm',
                familyId: 'f',
                userId: 'u',
                displayName: 'Head',
                role: MemberRole.head,
              ),
            ),
          ),
          outlookRepositoryProvider.overrideWithValue(repo),
          outlookProvider.overrideWith(
            (Ref ref) async => OutlookData(
              accounts: _accounts,
              bills: <RecurringBill>[_bill('rent')],
              inputs: (await ref.watch(outlookRepositoryProvider).inputs('f', DateTime.now()))!,
            ),
          ),
        ],
        child: const MaterialApp(home: OutlookScreen()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('মাসের আয় জানা নেই'), findsOneWidget);

    await tester.tap(find.byKey(const Key('outlook_income_button')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('monthly_income_input')),
      '50000',
    );
    await tester.tap(find.byKey(const Key('save_monthly_income')));
    await tester.pumpAndSettle();
    expect(repo.current.settings.monthlyIncomePaisa, 5000000);
    expect(find.textContaining('মাসের আয় জানা নেই'), findsNothing);

    await tester.tap(find.byKey(const Key('fund_edit_button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('fund_target_6')));
    await tester.tap(find.byKey(const Key('fund_account_dps')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('save_fund_settings')));
    await tester.pumpAndSettle();
    expect(repo.current.settings.targetMonths, 6);
    expect(repo.current.settings.fundAccountIds, <String>{'cash', 'bank', 'dps'});
    expect(repo.current.settings.monthlyIncomePaisa, 5000000);
    expect(tester.takeException(), isNull);
  });
}
