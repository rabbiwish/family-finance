import 'package:flutter/foundation.dart';

int _asInt(Object? value) {
  if (value == null) {
    return 0;
  }
  if (value is int) {
    return value;
  }
  if (value is num) {
    return value.toInt();
  }
  return int.parse(value.toString());
}

double _asDouble(Object? value) {
  if (value == null) {
    return 0;
  }
  if (value is num) {
    return value.toDouble();
  }
  return double.parse(value.toString());
}

DateTime _parseDate(String raw) {
  final List<String> parts = raw.substring(0, 10).split('-');
  return DateTime(
    int.parse(parts[0]),
    int.parse(parts[1]),
    int.parse(parts[2]),
  );
}

/// Kind of investment product.
enum InvestmentKind {
  fdr('FDR'),
  sanchayapatra('SANCHAYAPATRA'),
  dps('DPS'),
  other('OTHER');

  const InvestmentKind(this.dbValue);
  final String dbValue;

  static InvestmentKind fromDb(String value) => InvestmentKind.values
      .firstWhere((InvestmentKind k) => k.dbValue == value, orElse: () => other);
}

/// How often profit is paid out.
enum PayoutFrequency {
  monthly('MONTHLY', 1),
  quarterly('QUARTERLY', 3),
  halfYearly('HALF_YEARLY', 6),
  yearly('YEARLY', 12),
  atMaturity('AT_MATURITY', 0);

  const PayoutFrequency(this.dbValue, this.months);
  final String dbValue;

  /// Months between payouts; `0` means a single payout at maturity.
  final int months;

  static PayoutFrequency fromDb(String value) =>
      PayoutFrequency.values.firstWhere(
        (PayoutFrequency f) => f.dbValue == value,
        orElse: () => quarterly,
      );
}

enum InvestmentStatus {
  active('ACTIVE'),
  matured('MATURED'),
  closed('CLOSED');

  const InvestmentStatus(this.dbValue);
  final String dbValue;

  static InvestmentStatus fromDb(String value) =>
      InvestmentStatus.values.firstWhere(
        (InvestmentStatus s) => s.dbValue == value,
        orElse: () => active,
      );
}

enum InvestmentPaymentKind {
  interest('INTEREST'),
  installment('INSTALLMENT'),
  maturity('MATURITY');

  const InvestmentPaymentKind(this.dbValue);
  final String dbValue;

  static InvestmentPaymentKind fromDb(String value) =>
      InvestmentPaymentKind.values.firstWhere(
        (InvestmentPaymentKind k) => k.dbValue == value,
        orElse: () => interest,
      );
}

/// Investment settings attached to a savings asset account.
@immutable
class Investment {
  const Investment({
    required this.id,
    required this.accountId,
    required this.kind,
    required this.name,
    required this.institution,
    required this.referenceNo,
    required this.principalPaisa,
    required this.ratePercent,
    required this.tdsPercent,
    required this.frequency,
    required this.startDate,
    required this.maturityDate,
    required this.installmentPaisa,
    required this.expectedMaturityInterestPaisa,
    required this.payoutAccountId,
    required this.incomeAccountId,
    required this.tdsAccountId,
    required this.status,
    required this.notes,
  });

  final String id;
  final String accountId;
  final InvestmentKind kind;
  final String name;
  final String institution;
  final String referenceNo;
  final int principalPaisa;
  final double ratePercent;
  final double tdsPercent;
  final PayoutFrequency frequency;
  final DateTime startDate;
  final DateTime? maturityDate;
  final int installmentPaisa;
  final int expectedMaturityInterestPaisa;
  final String? payoutAccountId;
  final String? incomeAccountId;
  final String? tdsAccountId;
  final InvestmentStatus status;
  final String notes;

  bool get isDps => kind == InvestmentKind.dps;

  factory Investment.fromJson(Map<String, dynamic> json) {
    final String? maturity = json['maturity_date'] as String?;
    return Investment(
      id: json['id'] as String,
      accountId: json['account_id'] as String,
      kind: InvestmentKind.fromDb(json['kind'] as String),
      name: json['name'] as String,
      institution: (json['institution'] as String?) ?? '',
      referenceNo: (json['reference_no'] as String?) ?? '',
      principalPaisa: _asInt(json['principal_paisa']),
      ratePercent: _asDouble(json['rate_percent']),
      tdsPercent: _asDouble(json['tds_percent']),
      frequency: PayoutFrequency.fromDb(json['payout_frequency'] as String),
      startDate: _parseDate(json['start_date'] as String),
      maturityDate: maturity == null ? null : _parseDate(maturity),
      installmentPaisa: _asInt(json['installment_paisa']),
      expectedMaturityInterestPaisa:
          _asInt(json['expected_maturity_interest_paisa']),
      payoutAccountId: json['payout_account_id'] as String?,
      incomeAccountId: json['income_account_id'] as String?,
      tdsAccountId: json['tds_account_id'] as String?,
      status: InvestmentStatus.fromDb(json['status'] as String),
      notes: (json['notes'] as String?) ?? '',
    );
  }
}

/// A recorded (posted) interest, installment or maturity payment.
@immutable
class InvestmentPayment {
  const InvestmentPayment({
    required this.id,
    required this.investmentId,
    required this.kind,
    required this.periodNo,
    required this.dueDate,
    required this.entryDate,
    required this.grossPaisa,
    required this.tdsPaisa,
    required this.principalPaisa,
    required this.journalEntryId,
  });

  final String id;
  final String investmentId;
  final InvestmentPaymentKind kind;
  final int periodNo;
  final DateTime? dueDate;
  final DateTime entryDate;
  final int grossPaisa;
  final int tdsPaisa;
  final int principalPaisa;
  final String journalEntryId;

  int get netPaisa => grossPaisa - tdsPaisa;

  factory InvestmentPayment.fromJson(Map<String, dynamic> json) {
    final String? due = json['due_date'] as String?;
    return InvestmentPayment(
      id: json['id'] as String,
      investmentId: json['investment_id'] as String,
      kind: InvestmentPaymentKind.fromDb(json['kind'] as String),
      periodNo: _asInt(json['period_no']),
      dueDate: due == null ? null : _parseDate(due),
      entryDate: _parseDate(json['entry_date'] as String),
      grossPaisa: _asInt(json['gross_paisa']),
      tdsPaisa: _asInt(json['tds_paisa']),
      principalPaisa: _asInt(json['principal_paisa']),
      journalEntryId: json['journal_entry_id'] as String,
    );
  }
}

/// All investments and live payments of a family.
@immutable
class InvestmentsData {
  const InvestmentsData({
    this.investments = const <Investment>[],
    this.payments = const <InvestmentPayment>[],
  });

  final List<Investment> investments;
  final List<InvestmentPayment> payments;

  List<InvestmentPayment> paymentsFor(String investmentId) => payments
      .where((InvestmentPayment p) => p.investmentId == investmentId)
      .toList();
}

/// Adds [months] to [date], clamping the day to the target month length.
DateTime addMonths(DateTime date, int months) {
  final int total = date.year * 12 + (date.month - 1) + months;
  final int year = total ~/ 12;
  final int month = total % 12 + 1;
  final int lastDay = DateTime(year, month + 1, 0).day;
  return DateTime(year, month, date.day > lastDay ? lastDay : date.day);
}

/// Whole months between [start] and [end] (never negative).
int monthsBetween(DateTime start, DateTime end) {
  final int days = end.difference(start).inDays;
  if (days <= 0) {
    return 0;
  }
  return (days / 30.4375).round();
}

/// Gross interest for [months] on [principalPaisa] at [ratePercent] per year.
int interestFor(int principalPaisa, double ratePercent, int months) {
  return (principalPaisa * ratePercent / 100 * months / 12).round();
}

/// TDS withheld on [grossPaisa] at [tdsPercent].
int tdsFor(int grossPaisa, double tdsPercent) {
  return (grossPaisa * tdsPercent / 100).round();
}

/// One expected (and possibly already recorded) payment of an investment.
@immutable
class ScheduleItem {
  const ScheduleItem({
    required this.kind,
    required this.periodNo,
    required this.dueDate,
    required this.grossPaisa,
    required this.tdsPaisa,
    required this.principalPaisa,
    this.payment,
  });

  final InvestmentPaymentKind kind;
  final int periodNo;
  final DateTime dueDate;
  final int grossPaisa;
  final int tdsPaisa;
  final int principalPaisa;
  final InvestmentPayment? payment;

  bool get isPaid => payment != null;

  /// Cash that moves for this item (expected, or actual when recorded).
  int get cashPaisa {
    final InvestmentPayment? p = payment;
    if (p != null) {
      return p.kind == InvestmentPaymentKind.installment
          ? p.principalPaisa
          : p.principalPaisa + p.grossPaisa - p.tdsPaisa;
    }
    return kind == InvestmentPaymentKind.installment
        ? principalPaisa
        : principalPaisa + grossPaisa - tdsPaisa;
  }
}

/// Builds the expected payment schedule of [inv], pairing every item with its
/// recorded [payments]. Unplanned (period 0) payments are appended at the end.
List<ScheduleItem> buildSchedule(
  Investment inv,
  List<InvestmentPayment> payments, {
  required int accountBalancePaisa,
  required DateTime today,
}) {
  final List<ScheduleItem> items = <ScheduleItem>[];
  final DateTime? maturity = inv.maturityDate;
  final int? totalMonths =
      maturity == null ? null : monthsBetween(inv.startDate, maturity);

  InvestmentPayment? find(InvestmentPaymentKind kind, int period) {
    for (final InvestmentPayment p in payments) {
      if (p.kind == kind && p.periodNo == period) {
        return p;
      }
    }
    return null;
  }

  if (inv.isDps && inv.installmentPaisa == 0) {
    // Variable DPS: deposits are whatever is affordable; recorded ones appear below.
  } else if (inv.isDps) {
    final int count = totalMonths ??
        (monthsBetween(inv.startDate, today) + 12).clamp(1, 600);
    for (int k = 0; k < count; k++) {
      items.add(
        ScheduleItem(
          kind: InvestmentPaymentKind.installment,
          periodNo: k + 1,
          dueDate: addMonths(inv.startDate, k),
          grossPaisa: 0,
          tdsPaisa: 0,
          principalPaisa: inv.installmentPaisa,
          payment: find(InvestmentPaymentKind.installment, k + 1),
        ),
      );
    }
  } else if (inv.frequency == PayoutFrequency.atMaturity) {
    if (maturity != null) {
      final int months = (totalMonths ?? 0) < 1 ? 1 : totalMonths!;
      final int gross = interestFor(inv.principalPaisa, inv.ratePercent, months);
      items.add(
        ScheduleItem(
          kind: InvestmentPaymentKind.interest,
          periodNo: 1,
          dueDate: maturity,
          grossPaisa: gross,
          tdsPaisa: tdsFor(gross, inv.tdsPercent),
          principalPaisa: 0,
          payment: find(InvestmentPaymentKind.interest, 1),
        ),
      );
    }
  } else {
    final int step = inv.frequency.months;
    final int periods;
    if (totalMonths != null) {
      periods = totalMonths <= 0 ? 1 : (totalMonths / step).ceil();
    } else {
      periods = (monthsBetween(inv.startDate, today) / step).floor() + 2;
    }
    for (int k = 1; k <= periods; k++) {
      final bool isLast = totalMonths != null && k == periods;
      final int months = totalMonths == null
          ? step
          : (isLast ? totalMonths - (k - 1) * step : step).clamp(1, step);
      final DateTime due =
          isLast && maturity != null ? maturity : addMonths(inv.startDate, k * step);
      final int gross = interestFor(inv.principalPaisa, inv.ratePercent, months);
      items.add(
        ScheduleItem(
          kind: InvestmentPaymentKind.interest,
          periodNo: k,
          dueDate: due,
          grossPaisa: gross,
          tdsPaisa: tdsFor(gross, inv.tdsPercent),
          principalPaisa: 0,
          payment: find(InvestmentPaymentKind.interest, k),
        ),
      );
    }
  }

  if (maturity != null) {
    final int principal = inv.isDps
        ? accountBalancePaisa
        : (inv.principalPaisa < accountBalancePaisa
            ? inv.principalPaisa
            : accountBalancePaisa);
    final int gross = inv.isDps ? inv.expectedMaturityInterestPaisa : 0;
    items.add(
      ScheduleItem(
        kind: InvestmentPaymentKind.maturity,
        periodNo: 0,
        dueDate: maturity,
        grossPaisa: gross,
        tdsPaisa: tdsFor(gross, inv.tdsPercent),
        principalPaisa: principal < 0 ? 0 : principal,
        payment: find(InvestmentPaymentKind.maturity, 0),
      ),
    );
  }

  // Recorded payments outside the plan (period 0 interest/installment, or
  // numbered periods beyond the schedule) stay visible and undoable.
  for (final InvestmentPayment p in payments) {
    final bool matched = items.any((ScheduleItem i) => i.payment?.id == p.id);
    if (!matched) {
      items.add(
        ScheduleItem(
          kind: p.kind,
          periodNo: p.periodNo,
          dueDate: p.dueDate ?? p.entryDate,
          grossPaisa: p.grossPaisa,
          tdsPaisa: p.tdsPaisa,
          principalPaisa: p.principalPaisa,
          payment: p,
        ),
      );
    }
  }

  items.sort((ScheduleItem a, ScheduleItem b) {
    final int byDate = a.dueDate.compareTo(b.dueDate);
    if (byDate != 0) {
      return byDate;
    }
    return a.kind.index.compareTo(b.kind.index);
  });
  return items;
}

/// Roll-up numbers shown on the investments overview.
@immutable
class InvestmentSummary {
  const InvestmentSummary({
    required this.investedPaisa,
    required this.expectedMonthlyNetPaisa,
    required this.interestThisYearPaisa,
    required this.tdsThisYearPaisa,
    required this.activeCount,
  });

  final int investedPaisa;
  final int expectedMonthlyNetPaisa;
  final int interestThisYearPaisa;
  final int tdsThisYearPaisa;
  final int activeCount;
}

InvestmentSummary summarizeInvestments(
  InvestmentsData data,
  Map<String, int> accountBalances,
  DateTime today,
) {
  int invested = 0;
  int monthlyNet = 0;
  int active = 0;
  for (final Investment inv in data.investments) {
    if (inv.status != InvestmentStatus.active) {
      continue;
    }
    active++;
    invested += accountBalances[inv.accountId] ?? 0;
    if (!inv.isDps) {
      final int yearlyGross =
          interestFor(inv.principalPaisa, inv.ratePercent, 12);
      monthlyNet +=
          ((yearlyGross - tdsFor(yearlyGross, inv.tdsPercent)) / 12).round();
    }
  }
  int interest = 0;
  int tds = 0;
  for (final InvestmentPayment p in data.payments) {
    if (p.entryDate.year == today.year) {
      interest += p.grossPaisa;
      tds += p.tdsPaisa;
    }
  }
  return InvestmentSummary(
    investedPaisa: invested,
    expectedMonthlyNetPaisa: monthlyNet,
    interestThisYearPaisa: interest,
    tdsThisYearPaisa: tds,
    activeCount: active,
  );
}
