import 'package:family_finance/features/credit_cards/credit_card_models.dart';
import 'package:flutter_test/flutter_test.dart';

const CreditCard _card = CreditCard(
  id: 'c1',
  accountId: 'a1',
  bankName: 'UCB',
  creditLimitPaisa: 20000000, // 2,00,000.00
  statementDay: 26,
  dueDay: 12,
  notes: '',
);

void main() {
  test('statement dates around the statement day', () {
    expect(lastStatementDate(DateTime(2026, 12, 10), 26), DateTime(2026, 11, 26));
    expect(lastStatementDate(DateTime(2026, 12, 26), 26), DateTime(2026, 12, 26));
    expect(nextStatementDate(DateTime(2026, 12, 10), 26), DateTime(2026, 12, 26));
    expect(nextStatementDate(DateTime(2026, 12, 27), 26), DateTime(2027, 1, 26));
  });

  test('day 31 clamps to the month length', () {
    expect(lastStatementDate(DateTime(2026, 3, 5), 31), DateTime(2026, 2, 28));
    expect(nextStatementDate(DateTime(2026, 2, 28), 31), DateTime(2026, 3, 31));
  });

  test('due date falls in the next month when due day is before statement day', () {
    expect(dueDateFor(DateTime(2026, 11, 26), 12), DateTime(2026, 12, 12));
    expect(dueDateFor(DateTime(2026, 11, 5), 20), DateTime(2026, 11, 20));
  });

  test('limit is not an asset: available is limit minus owed', () {
    final CardStatus s = computeCardStatus(_card, 7500000, const <CardLine>[], DateTime(2026, 12, 1));
    expect(s.owedPaisa, 7500000);
    expect(s.availablePaisa, 12500000);
    expect(s.utilization, closeTo(0.375, 1e-9));
  });

  test('statement balance excludes spending after the statement date', () {
    // Owed now 50,000; 8,000 of it was spent after the 26 Nov statement.
    final CardStatus s = computeCardStatus(
      _card,
      5000000,
      <CardLine>[
        CardLine(date: DateTime(2026, 11, 30), debitPaisa: 0, creditPaisa: 800000),
      ],
      DateTime(2026, 12, 1),
    );
    expect(s.lastStatement, DateTime(2026, 11, 26));
    expect(s.statementBalancePaisa, 4200000);
    expect(s.billOutstandingPaisa, 4200000);
    expect(s.dueDate, DateTime(2026, 12, 12));
    expect(s.isOverdue, isFalse);
  });

  test('payment after the statement reduces the bill; unpaid past due is overdue', () {
    final List<CardLine> lines = <CardLine>[
      CardLine(date: DateTime(2026, 12, 3), debitPaisa: 1000000, creditPaisa: 0),
    ];
    final CardStatus partial =
        computeCardStatus(_card, 3200000, lines, DateTime(2026, 12, 5));
    expect(partial.statementBalancePaisa, 4200000);
    expect(partial.paidSincePaisa, 1000000);
    expect(partial.billOutstandingPaisa, 3200000);

    final CardStatus late =
        computeCardStatus(_card, 3200000, lines, DateTime(2026, 12, 13));
    expect(late.isOverdue, isTrue);

    final CardStatus settled = computeCardStatus(
      _card,
      0,
      <CardLine>[
        CardLine(date: DateTime(2026, 12, 3), debitPaisa: 4200000, creditPaisa: 0),
      ],
      DateTime(2026, 12, 13),
    );
    expect(settled.billOutstandingPaisa, 0);
    expect(settled.isOverdue, isFalse);
  });
}
