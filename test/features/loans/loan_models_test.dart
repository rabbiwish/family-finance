import 'package:family_finance/features/loans/loan_models.dart';
import 'package:flutter_test/flutter_test.dart';

Loan _loan({int principal = 1000000, int installment = 100000, int day = 10}) =>
    Loan(
      id: 'l1',
      accountId: 'a1',
      lenderName: 'Bank',
      principalPaisa: principal,
      ratePercent: 10,
      installmentPaisa: installment,
      dueDay: day,
      startDate: null,
      endDate: null,
      notes: '',
    );

void main() {
  test('unpaid installment due later this month', () {
    final LoanStatus s =
        computeLoanStatus(_loan(), 800000, 0, DateTime(2026, 12, 6));
    expect(s.nextDueDate, DateTime(2026, 12, 10));
    expect(s.daysToDue, 4);
    expect(s.isOverdue, isFalse);
    expect(s.installmentPaid, isFalse);
    expect(s.installmentsLeft, 8);
    expect(s.repaidFraction, closeTo(0.2, 1e-9));
  });

  test('overdue when the due day passed without payment', () {
    final LoanStatus s =
        computeLoanStatus(_loan(), 800000, 0, DateTime(2026, 12, 20));
    expect(s.isOverdue, isTrue);
  });

  test('paid this month moves to next month and is not overdue', () {
    final LoanStatus s =
        computeLoanStatus(_loan(), 700000, 100000, DateTime(2026, 12, 20));
    expect(s.installmentPaid, isTrue);
    expect(s.isOverdue, isFalse);
    expect(s.nextDueDate, DateTime(2027, 1, 10));
  });

  test('settled loan has no due date; due day clamps to month length', () {
    expect(computeLoanStatus(_loan(), 0, 0, DateTime(2026, 12, 6)).nextDueDate,
        isNull);
    final LoanStatus feb =
        computeLoanStatus(_loan(day: 31), 500000, 0, DateTime(2027, 2, 1));
    expect(feb.nextDueDate, DateTime(2027, 2, 28));
  });

  test('without installment or principal there is no schedule or progress', () {
    final LoanStatus s = computeLoanStatus(
        _loan(principal: 0, installment: 0), 500000, 0, DateTime(2026, 12, 6));
    expect(s.nextDueDate, isNull);
    expect(s.installmentsLeft, isNull);
    expect(s.repaidFraction, 0);
  });
}
