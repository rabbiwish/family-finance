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

/// Settings of a credit card. The limit is the bank's money: it is never an
/// asset, only the amount owed (the liability account balance) counts.
@immutable
class CreditCard {
  const CreditCard({
    required this.id,
    required this.accountId,
    required this.bankName,
    required this.creditLimitPaisa,
    required this.statementDay,
    required this.dueDay,
    required this.notes,
  });

  final String id;
  final String accountId;
  final String bankName;
  final int creditLimitPaisa;
  final int statementDay;
  final int dueDay;
  final String notes;

  factory CreditCard.fromJson(Map<String, dynamic> json) => CreditCard(
        id: json['id'] as String,
        accountId: json['account_id'] as String,
        bankName: (json['bank_name'] as String?) ?? '',
        creditLimitPaisa: _asInt(json['credit_limit_paisa']),
        statementDay: _asInt(json['statement_day']),
        dueDay: _asInt(json['due_day']),
        notes: (json['notes'] as String?) ?? '',
      );
}

/// A ledger line on the card account (used to rebuild the last statement and
/// list non-EMI purchases in the current billing cycle).
@immutable
class CardLine {
  const CardLine({
    required this.date,
    required this.debitPaisa,
    required this.creditPaisa,
    this.entryId = '',
    this.description = '',
    this.txKind = '',
  });

  final DateTime date;
  final int debitPaisa;
  final int creditPaisa;
  final String entryId;
  final String description;
  final String txKind;
}

@immutable
class CreditCardsData {
  const CreditCardsData({
    this.cards = const <CreditCard>[],
    this.linesByAccount = const <String, List<CardLine>>{},
  });

  final List<CreditCard> cards;

  /// Posted lines dated after each card's last statement date.
  final Map<String, List<CardLine>> linesByAccount;
}

/// Rounds a positive amount in paisa UP to the next multiple of 10 currency units
/// (e.g. 29,303.82 -> 29,310.00; 29,300.00 -> 29,300.00).
int ceilToNextTenTakaPaisa(int paisa) {
  if (paisa <= 0) return 0;
  return ((paisa + 999) ~/ 1000) * 1000;
}

/// [day] clamped to the length of month [month] of [year].
DateTime clampedDay(int year, int month, int day) {
  final DateTime first = DateTime(year, month, 1);
  final int last = DateTime(first.year, first.month + 1, 0).day;
  return DateTime(first.year, first.month, day > last ? last : day);
}

/// Most recent statement date on or before [today].
DateTime lastStatementDate(DateTime today, int statementDay) {
  final DateTime thisMonth = clampedDay(today.year, today.month, statementDay);
  if (!thisMonth.isAfter(today)) {
    return thisMonth;
  }
  return clampedDay(today.year, today.month - 1, statementDay);
}

/// First statement date strictly after [today].
DateTime nextStatementDate(DateTime today, int statementDay) {
  final DateTime last = lastStatementDate(today, statementDay);
  return clampedDay(last.year, last.month + 1, statementDay);
}

/// Payment due date of the statement issued on [statement].
DateTime dueDateFor(DateTime statement, int dueDay) {
  final DateTime sameMonth = clampedDay(statement.year, statement.month, dueDay);
  if (sameMonth.isAfter(statement)) {
    return sameMonth;
  }
  return clampedDay(statement.year, statement.month + 1, dueDay);
}

/// Live picture of one card: what is owed, what is left of the bank's limit,
/// and the state of the latest statement.
@immutable
class CardStatus {
  const CardStatus({
    required this.owedPaisa,
    required this.availablePaisa,
    required this.utilization,
    required this.lastStatement,
    required this.nextStatement,
    required this.statementBalancePaisa,
    required this.paidSincePaisa,
    required this.billOutstandingPaisa,
    required this.dueDate,
    required this.isOverdue,
    required this.daysToDue,
  });

  final int owedPaisa;
  final int availablePaisa;

  /// Owed / limit in 0..1 (0 when no limit is set).
  final double utilization;
  final DateTime lastStatement;
  final DateTime nextStatement;
  final int statementBalancePaisa;
  final int paidSincePaisa;
  final int billOutstandingPaisa;
  final DateTime dueDate;
  final bool isOverdue;
  final int daysToDue;
}

CardStatus computeCardStatus(
  CreditCard card,
  int owedPaisa,
  List<CardLine> linesAfterStatement,
  DateTime today,
) {
  final DateTime last = lastStatementDate(today, card.statementDay);
  final DateTime next = nextStatementDate(today, card.statementDay);
  int netAfter = 0;
  int paidSince = 0;
  for (final CardLine line in linesAfterStatement) {
    if (line.date.isAfter(last)) {
      netAfter += line.creditPaisa - line.debitPaisa;
      paidSince += line.debitPaisa;
    }
  }
  final int statementBalance = (owedPaisa - netAfter) < 0 ? 0 : owedPaisa - netAfter;
  final int outstanding =
      (statementBalance - paidSince) < 0 ? 0 : statementBalance - paidSince;
  final DateTime due = dueDateFor(last, card.dueDay);
  final int owed = owedPaisa < 0 ? 0 : owedPaisa;
  final int available = card.creditLimitPaisa - owed;
  return CardStatus(
    owedPaisa: owedPaisa,
    availablePaisa: available < 0 ? 0 : available,
    utilization: card.creditLimitPaisa <= 0
        ? 0
        : (owed / card.creditLimitPaisa).clamp(0.0, 1.0).toDouble(),
    lastStatement: last,
    nextStatement: next,
    statementBalancePaisa: statementBalance,
    paidSincePaisa: paidSince,
    billOutstandingPaisa: outstanding,
    dueDate: due,
    isOverdue: outstanding > 0 && due.isBefore(today),
    daysToDue: due.difference(today).inDays,
  );
}
