import 'dart:math' as math;

import 'package:flutter/foundation.dart';

/// One debt in the payoff plan.
@immutable
class PayoffDebt {
  const PayoffDebt({
    required this.id,
    required this.name,
    required this.balancePaisa,
    required this.annualRatePercent,
    required this.minPaymentPaisa,
  });

  final String id;
  final String name;
  final int balancePaisa;
  final double annualRatePercent;

  /// Payment made every month regardless of strategy (installment / minimum).
  final int minPaymentPaisa;

  PayoffDebt copyWith({double? annualRatePercent, int? minPaymentPaisa}) => PayoffDebt(
        id: id,
        name: name,
        balancePaisa: balancePaisa,
        annualRatePercent: annualRatePercent ?? this.annualRatePercent,
        minPaymentPaisa: minPaymentPaisa ?? this.minPaymentPaisa,
      );
}

enum PayoffStrategy {
  /// Highest interest rate first (least total interest).
  avalanche,

  /// Smallest balance first (quick wins).
  snowball,
}

@immutable
class PayoffResult {
  const PayoffResult({
    required this.months,
    required this.totalInterestPaisa,
    required this.payoffMonthByDebt,
    required this.finishes,
  });

  /// Months until every debt is paid (capped at [kPayoffMaxMonths]).
  final int months;
  final int totalInterestPaisa;

  /// Month number (1 = next month) in which each debt is fully paid.
  final Map<String, int> payoffMonthByDebt;

  /// False when the payments never catch up with the interest.
  final bool finishes;
}

const int kPayoffMaxMonths = 600;

/// Month-by-month simulation. Every month interest is added, each debt gets
/// its minimum payment, and everything left of the monthly budget (sum of the
/// starting minimums + [extraPaisa], so payments freed by finished debts roll
/// over) goes to the target debt chosen by [strategy].
PayoffResult simulatePayoff(
  List<PayoffDebt> debts,
  PayoffStrategy strategy, {
  int extraPaisa = 0,
}) {
  final List<PayoffDebt> active =
      debts.where((PayoffDebt d) => d.balancePaisa > 0).toList();
  final Map<String, double> bal = <String, double>{
    for (final PayoffDebt d in active) d.id: d.balancePaisa.toDouble(),
  };
  final int budget = active.fold<int>(0, (int s, PayoffDebt d) => s + d.minPaymentPaisa) +
      math.max(0, extraPaisa);
  final Map<String, int> done = <String, int>{};
  double interestTotal = 0;
  int month = 0;

  List<PayoffDebt> order() {
    final List<PayoffDebt> open =
        active.where((PayoffDebt d) => (bal[d.id] ?? 0) > 0.5).toList();
    open.sort((PayoffDebt a, PayoffDebt b) {
      if (strategy == PayoffStrategy.avalanche) {
        final int c = b.annualRatePercent.compareTo(a.annualRatePercent);
        return c != 0 ? c : (bal[a.id]!).compareTo(bal[b.id]!);
      }
      final int c = (bal[a.id]!).compareTo(bal[b.id]!);
      return c != 0 ? c : b.annualRatePercent.compareTo(a.annualRatePercent);
    });
    return open;
  }

  while (month < kPayoffMaxMonths && bal.values.any((double v) => v > 0.5)) {
    month++;
    for (final PayoffDebt d in active) {
      final double b = bal[d.id]!;
      if (b > 0.5) {
        final double i = b * d.annualRatePercent / 100 / 12;
        bal[d.id] = b + i;
        interestTotal += i;
      }
    }
    double left = budget.toDouble();
    for (final PayoffDebt d in active) {
      final double b = bal[d.id]!;
      if (b > 0.5) {
        final double pay = math.min(math.min(b, d.minPaymentPaisa.toDouble()), left);
        bal[d.id] = b - pay;
        left -= pay;
      }
    }
    for (final PayoffDebt d in order()) {
      if (left <= 0.5) break;
      final double b = bal[d.id]!;
      final double pay = math.min(b, left);
      bal[d.id] = b - pay;
      left -= pay;
    }
    for (final PayoffDebt d in active) {
      if (!done.containsKey(d.id) && bal[d.id]! <= 0.5) {
        done[d.id] = month;
      }
    }
  }
  final bool finishes = done.length == active.length;
  return PayoffResult(
    months: month,
    totalInterestPaisa: interestTotal.round(),
    payoffMonthByDebt: done,
    finishes: finishes,
  );
}
