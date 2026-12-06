import 'package:family_finance/features/investments/investment_models.dart';
import 'package:flutter_test/flutter_test.dart';

Investment _inv({
  InvestmentKind kind = InvestmentKind.fdr,
  PayoutFrequency frequency = PayoutFrequency.quarterly,
  int principal = 50000000,
  double rate = 12,
  double tds = 10,
  DateTime? start,
  DateTime? maturity,
  int installment = 0,
  int expectedInterest = 0,
}) {
  return Investment(
    id: 'i1',
    accountId: 'a1',
    kind: kind,
    name: 'Test',
    institution: '',
    referenceNo: '',
    principalPaisa: principal,
    ratePercent: rate,
    tdsPercent: tds,
    frequency: frequency,
    startDate: start ?? DateTime(2026, 1, 15),
    maturityDate: maturity,
    installmentPaisa: installment,
    expectedMaturityInterestPaisa: expectedInterest,
    payoutAccountId: null,
    incomeAccountId: null,
    tdsAccountId: null,
    status: InvestmentStatus.active,
    notes: '',
  );
}

void main() {
  variableDpsTests();
  test('interest and TDS math', () {
    // 5,00,000.00 = 50,000,000 paisa at 12% for 3 months = 15,000.00
    expect(interestFor(50000000, 12, 3), 1500000);
    expect(tdsFor(1500000, 10), 150000);
  });

  test('addMonths clamps to month end', () {
    expect(addMonths(DateTime(2026, 1, 31), 1), DateTime(2026, 2, 28));
    expect(addMonths(DateTime(2026, 11, 15), 3), DateTime(2027, 2, 15));
  });

  test('quarterly FDR builds one interest item per quarter plus maturity', () {
    final Investment inv = _inv(maturity: DateTime(2027, 1, 15));
    final List<ScheduleItem> items = buildSchedule(
      inv,
      const <InvestmentPayment>[],
      accountBalancePaisa: 50000000,
      today: DateTime(2026, 2, 1),
    );
    final List<ScheduleItem> interest = items
        .where((ScheduleItem i) => i.kind == InvestmentPaymentKind.interest)
        .toList();
    expect(interest.length, 4);
    expect(interest.first.grossPaisa, 1500000);
    expect(interest.first.tdsPaisa, 150000);
    expect(interest.last.dueDate, DateTime(2027, 1, 15));
    final ScheduleItem maturity = items.last;
    expect(maturity.kind, InvestmentPaymentKind.maturity);
    expect(maturity.principalPaisa, 50000000);
  });

  test('monthly payout matches recorded payment by period', () {
    final Investment inv = _inv(
      frequency: PayoutFrequency.monthly,
      maturity: DateTime(2026, 7, 15),
    );
    final InvestmentPayment paid = InvestmentPayment(
      id: 'p1',
      investmentId: 'i1',
      kind: InvestmentPaymentKind.interest,
      periodNo: 2,
      dueDate: DateTime(2026, 3, 15),
      entryDate: DateTime(2026, 3, 16),
      grossPaisa: 500000,
      tdsPaisa: 50000,
      principalPaisa: 0,
      journalEntryId: 'e1',
    );
    final List<ScheduleItem> items = buildSchedule(
      inv,
      <InvestmentPayment>[paid],
      accountBalancePaisa: 50000000,
      today: DateTime(2026, 4, 1),
    );
    final List<ScheduleItem> interest = items
        .where((ScheduleItem i) => i.kind == InvestmentPaymentKind.interest)
        .toList();
    expect(interest.length, 6);
    expect(interest[1].isPaid, isTrue);
    expect(interest[0].isPaid, isFalse);
  });

  test('at-maturity frequency yields a single interest item', () {
    final Investment inv = _inv(
      frequency: PayoutFrequency.atMaturity,
      maturity: DateTime(2027, 1, 15),
    );
    final List<ScheduleItem> items = buildSchedule(
      inv,
      const <InvestmentPayment>[],
      accountBalancePaisa: 50000000,
      today: DateTime(2026, 2, 1),
    );
    final List<ScheduleItem> interest = items
        .where((ScheduleItem i) => i.kind == InvestmentPaymentKind.interest)
        .toList();
    expect(interest.length, 1);
    expect(interest.single.grossPaisa, interestFor(50000000, 12, 12));
  });

  test('DPS lists monthly installments and maturity with expected interest',
      () {
    final Investment inv = _inv(
      kind: InvestmentKind.dps,
      frequency: PayoutFrequency.atMaturity,
      principal: 0,
      installment: 500000,
      expectedInterest: 200000,
      start: DateTime(2026, 1, 5),
      maturity: DateTime(2026, 7, 5),
    );
    final List<ScheduleItem> items = buildSchedule(
      inv,
      const <InvestmentPayment>[],
      accountBalancePaisa: 3000000,
      today: DateTime(2026, 1, 20),
    );
    final List<ScheduleItem> installments = items
        .where((ScheduleItem i) => i.kind == InvestmentPaymentKind.installment)
        .toList();
    expect(installments.length, 6);
    expect(installments.first.principalPaisa, 500000);
    final ScheduleItem maturity = items.last;
    expect(maturity.kind, InvestmentPaymentKind.maturity);
    expect(maturity.principalPaisa, 3000000);
    expect(maturity.grossPaisa, 200000);
    expect(maturity.tdsPaisa, 20000);
    expect(maturity.cashPaisa, 3000000 + 200000 - 20000);
  });

  test('unplanned payments stay visible', () {
    final Investment inv = _inv(maturity: DateTime(2027, 1, 15));
    final InvestmentPayment extra = InvestmentPayment(
      id: 'x',
      investmentId: 'i1',
      kind: InvestmentPaymentKind.interest,
      periodNo: 0,
      dueDate: null,
      entryDate: DateTime(2026, 5, 1),
      grossPaisa: 100,
      tdsPaisa: 10,
      principalPaisa: 0,
      journalEntryId: 'e',
    );
    final List<ScheduleItem> items = buildSchedule(
      inv,
      <InvestmentPayment>[extra],
      accountBalancePaisa: 50000000,
      today: DateTime(2026, 2, 1),
    );
    expect(items.any((ScheduleItem i) => i.payment?.id == 'x'), isTrue);
  });

  test('summary totals only active investments', () {
    final Investment inv = _inv(maturity: DateTime(2027, 1, 15));
    final InvestmentSummary sum = summarizeInvestments(
      InvestmentsData(investments: <Investment>[inv]),
      <String, int>{'a1': 50000000},
      DateTime(2026, 6, 1),
    );
    expect(sum.investedPaisa, 50000000);
    // 12% of 5,00,000 = 60,000/yr, minus 10% TDS = 54,000/yr = 4,500/month.
    expect(sum.expectedMonthlyNetPaisa, 450000);
    expect(sum.activeCount, 1);
  });
}

void variableDpsTests() {
  test('variable DPS has no generated installments, only maturity and recorded deposits', () {
    final Investment inv = _inv(
      kind: InvestmentKind.dps,
      frequency: PayoutFrequency.atMaturity,
      principal: 0,
      installment: 0,
      expectedInterest: 100000,
      start: DateTime(2026, 1, 5),
      maturity: DateTime(2026, 7, 5),
    );
    final InvestmentPayment deposit = InvestmentPayment(
      id: 'd1',
      investmentId: 'i1',
      kind: InvestmentPaymentKind.installment,
      periodNo: 0,
      dueDate: null,
      entryDate: DateTime(2026, 2, 3),
      grossPaisa: 0,
      tdsPaisa: 0,
      principalPaisa: 300000,
      journalEntryId: 'e1',
    );
    final List<ScheduleItem> items = buildSchedule(
      inv,
      <InvestmentPayment>[deposit],
      accountBalancePaisa: 800000,
      today: DateTime(2026, 3, 1),
    );
    expect(
      items.where((ScheduleItem i) => i.kind == InvestmentPaymentKind.installment).length,
      1,
    );
    expect(items.first.payment?.id, 'd1');
    expect(items.last.kind, InvestmentPaymentKind.maturity);
    expect(items.last.principalPaisa, 800000);
  });
}
