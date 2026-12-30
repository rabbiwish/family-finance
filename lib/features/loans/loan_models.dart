import 'package:flutter/foundation.dart';

import '../credit_cards/credit_card_models.dart' show clampedDay;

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

DateTime? _asDate(Object? value) {
  if (value == null) {
    return null;
  }
  final List<String> p = value.toString().substring(0, 10).split('-');
  return DateTime(int.parse(p[0]), int.parse(p[1]), int.parse(p[2]));
}

/// Settings of a loan (a LIABILITY / LOAN account). The ledger already
/// records borrowing and repayment; this only holds the loan details.
@immutable
class Loan {
  const Loan({
    required this.id,
    required this.accountId,
    required this.lenderName,
    required this.principalPaisa,
    required this.ratePercent,
    required this.installmentPaisa,
    required this.dueDay,
    required this.startDate,
    required this.endDate,
    required this.notes,
  });

  final String id;
  final String accountId;
  final String lenderName;

  /// Original loan amount (informational, used for the progress bar).
  final int principalPaisa;
  final double ratePercent;
  final int installmentPaisa;
  final int dueDay;
  final DateTime? startDate;
  final DateTime? endDate;
  final String notes;

  factory Loan.fromJson(Map<String, dynamic> json) => Loan(
        id: json['id'] as String,
        accountId: json['account_id'] as String,
        lenderName: (json['lender_name'] as String?) ?? '',
        principalPaisa: _asInt(json['principal_paisa']),
        ratePercent: (json['interest_rate_percent'] as num?)?.toDouble() ?? 0,
        installmentPaisa: _asInt(json['installment_paisa']),
        dueDay: _asInt(json['due_day']),
        startDate: _asDate(json['start_date']),
        endDate: _asDate(json['end_date']),
        notes: (json['notes'] as String?) ?? '',
      );

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'account_id': accountId,
    'lender_name': lenderName,
    'principal_paisa': principalPaisa,
    'interest_rate_percent': ratePercent,
    'installment_paisa': installmentPaisa,
    'due_day': dueDay,
    'start_date': startDate?.toIso8601String(),
    'end_date': endDate?.toIso8601String(),
    'notes': notes,
  };
}

@immutable
class LoansData {
  const LoansData({
    this.loans = const <Loan>[],
    this.repaidThisMonthByAccount = const <String, int>{},
  });

  factory LoansData.fromJson(Map<String, dynamic> json) => LoansData(
    loans: (json['loans'] as List<dynamic>)
        .map((dynamic l) => Loan.fromJson(Map<String, dynamic>.from(l as Map)))
        .toList(),
    repaidThisMonthByAccount: Map<String, int>.from(json['repaid'] as Map),
  );

  Map<String, dynamic> toJson() => <String, dynamic>{
    'loans': loans.map((Loan l) => l.toJson()).toList(),
    'repaid': repaidThisMonthByAccount,
  };

  final List<Loan> loans;

  /// Principal repaid (debits on the loan account) in the current month.
  final Map<String, int> repaidThisMonthByAccount;
}

/// Live picture of one loan.
@immutable
class LoanStatus {
  const LoanStatus({
    required this.owedPaisa,
    required this.repaidFraction,
    required this.paidThisMonthPaisa,
    required this.installmentPaid,
    required this.nextDueDate,
    required this.isOverdue,
    required this.daysToDue,
    required this.installmentsLeft,
  });

  final int owedPaisa;

  /// Share of the original amount already repaid, 0..1 (0 when unknown).
  final double repaidFraction;
  final int paidThisMonthPaisa;

  /// True when an installment is set and this month's repayments cover it.
  final bool installmentPaid;
  final DateTime? nextDueDate;
  final bool isOverdue;
  final int daysToDue;

  /// Installments still needed to clear [owedPaisa] (null without an installment).
  final int? installmentsLeft;
}

LoanStatus computeLoanStatus(
  Loan loan,
  int owedPaisa,
  int paidThisMonthPaisa,
  DateTime today,
) {
  final int owed = owedPaisa < 0 ? 0 : owedPaisa;
  final bool hasInstallment = loan.installmentPaisa > 0;
  final bool settled = owed == 0;
  final bool paid = hasInstallment && paidThisMonthPaisa >= loan.installmentPaisa;

  DateTime? next;
  bool overdue = false;
  int days = 0;
  if (hasInstallment && !settled) {
    DateTime due = clampedDay(today.year, today.month, loan.dueDay);
    if (paid) {
      due = clampedDay(today.year, today.month + 1, loan.dueDay);
    }
    next = due;
    days = due.difference(today).inDays;
    overdue = !paid && due.isBefore(today);
  }

  final double fraction = loan.principalPaisa <= 0
      ? 0
      : ((loan.principalPaisa - owed) / loan.principalPaisa)
          .clamp(0.0, 1.0)
          .toDouble();

  return LoanStatus(
    owedPaisa: owed,
    repaidFraction: fraction,
    paidThisMonthPaisa: paidThisMonthPaisa,
    installmentPaid: paid,
    nextDueDate: next,
    isOverdue: overdue,
    daysToDue: days,
    installmentsLeft:
        hasInstallment ? (owed + loan.installmentPaisa - 1) ~/ loan.installmentPaisa : null,
  );
}
