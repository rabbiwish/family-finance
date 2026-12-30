import 'package:flutter/foundation.dart';

int _emiInt(Object? v) {
  if (v == null) return 0;
  if (v is int) return v;
  if (v is num) return v.toInt();
  return int.tryParse(v.toString()) ?? 0;
}

/// A single active or completed Credit Card EMI plan (0% or interest-bearing).
@immutable
class CreditCardEmi {
  const CreditCardEmi({
    required this.id,
    required this.familyId,
    required this.creditCardId,
    required this.cardAccountId,
    this.expenseAccountId,
    this.interestAccountId,
    required this.title,
    required this.principalPaisa,
    required this.monthlyInstallmentPaisa,
    this.defaultInterestPaisa = 0,
    required this.totalInstallments,
    required this.billedInstallments,
    required this.startDate,
    this.sourceEntryId,
    this.isDeferredExpense = false,
    this.status = 'ACTIVE',
    this.notes = '',
    this.updatedAt,
  });

  /// Last change on the server, e.g. when an installment was billed.
  final DateTime? updatedAt;
  final String id;
  final String familyId;
  final String creditCardId;
  final String cardAccountId;
  final String? expenseAccountId;
  final String? interestAccountId;
  final String title;
  final int principalPaisa;
  final int monthlyInstallmentPaisa;
  final int defaultInterestPaisa;
  final int totalInstallments;
  final int billedInstallments;
  final DateTime startDate;
  final String? sourceEntryId;
  final bool isDeferredExpense;
  final String status;
  final String notes;

  int get remainingInstallments =>
      (totalInstallments - billedInstallments).clamp(0, totalInstallments);

  bool get isCompleted =>
      status == 'COMPLETED' || billedInstallments >= totalInstallments;

  bool get isActive => status == 'ACTIVE' && !isCompleted;

  /// Remaining unbilled EMI principal blocked on the credit card limit.
  int get remainingPrincipalPaisa {
    if (!isActive) return 0;
    if (billedInstallments == 0) return principalPaisa;
    return remainingInstallments * monthlyInstallmentPaisa;
  }

  double get progressRatio => totalInstallments > 0
      ? (billedInstallments / totalInstallments).clamp(0.0, 1.0)
      : 0.0;

  factory CreditCardEmi.fromJson(Map<String, dynamic> json) {
    final DateTime parsedStart =
        DateTime.tryParse((json['start_date'] ?? '').toString()) ??
        DateTime.now();
    return CreditCardEmi(
      id: (json['id'] ?? '').toString(),
      familyId: (json['family_id'] ?? '').toString(),
      creditCardId: (json['credit_card_id'] ?? '').toString(),
      cardAccountId: (json['card_account_id'] ?? '').toString(),
      expenseAccountId: json['expense_account_id']?.toString(),
      interestAccountId: json['interest_account_id']?.toString(),
      title: (json['title'] ?? '').toString(),
      principalPaisa: _emiInt(json['principal_paisa']),
      monthlyInstallmentPaisa: _emiInt(json['monthly_installment_paisa']),
      defaultInterestPaisa: _emiInt(json['default_interest_paisa']),
      totalInstallments: _emiInt(json['total_installments']).clamp(2, 120),
      billedInstallments: _emiInt(json['billed_installments']),
      startDate: DateTime(parsedStart.year, parsedStart.month, parsedStart.day),
      sourceEntryId: json['source_entry_id']?.toString(),
      isDeferredExpense: json['is_deferred_expense'] == true,
      status: (json['status'] ?? 'ACTIVE').toString(),
      updatedAt: DateTime.tryParse(
        (json['updated_at'] ?? '').toString(),
      )?.toLocal(),
      notes: (json['notes'] ?? '').toString(),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'family_id': familyId,
    'credit_card_id': creditCardId,
    'card_account_id': cardAccountId,
    'expense_account_id': expenseAccountId,
    'interest_account_id': interestAccountId,
    'title': title,
    'principal_paisa': principalPaisa,
    'monthly_installment_paisa': monthlyInstallmentPaisa,
    'default_interest_paisa': defaultInterestPaisa,
    'total_installments': totalInstallments,
    'billed_installments': billedInstallments,
    'start_date': startDate.toIso8601String(),
    'source_entry_id': sourceEntryId,
    'is_deferred_expense': isDeferredExpense,
    'status': status,
    'updated_at': updatedAt?.toUtc().toIso8601String(),
    'notes': notes,
  };
}
