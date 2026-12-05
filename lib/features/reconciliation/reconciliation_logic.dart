import 'package:flutter/foundation.dart';

import '../../core/models/accounting_models.dart';
import '../transactions/transactions_repository.dart';

/// Immutable draft transaction created during Daily Cash Reconciliation.
///
/// Only [TxKind.income] and [TxKind.expense] are permitted. Each draft item
/// receives a single persistent UUID [clientTxId] on creation so retries after
/// partial batch failures never duplicate entries.
@immutable
class ReconciliationDraftItem {
  const ReconciliationDraftItem({
    required this.clientTxId,
    required this.txKind,
    required this.categoryAccountId,
    required this.categoryName,
    this.categoryGroup,
    required this.amountPaisa,
    this.description = '',
  })  : assert(
          txKind == TxKind.income || txKind == TxKind.expense,
          'ReconciliationDraftItem only supports income or expense',
        ),
        assert(amountPaisa > 0, 'amountPaisa must be positive');

  final String clientTxId;
  final TxKind txKind;
  final String categoryAccountId;
  final String categoryName;
  final String? categoryGroup;
  final int amountPaisa;
  final String description;

  ReconciliationDraftItem copyWith({
    String? clientTxId,
    TxKind? txKind,
    String? categoryAccountId,
    String? categoryName,
    String? categoryGroup,
    bool clearCategoryGroup = false,
    int? amountPaisa,
    String? description,
  }) {
    return ReconciliationDraftItem(
      clientTxId: clientTxId ?? this.clientTxId,
      txKind: txKind ?? this.txKind,
      categoryAccountId: categoryAccountId ?? this.categoryAccountId,
      categoryName: categoryName ?? this.categoryName,
      categoryGroup: clearCategoryGroup
          ? null
          : (categoryGroup ?? this.categoryGroup),
      amountPaisa: amountPaisa ?? this.amountPaisa,
      description: description ?? this.description,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ReconciliationDraftItem &&
          runtimeType == other.runtimeType &&
          clientTxId == other.clientTxId &&
          txKind == other.txKind &&
          categoryAccountId == other.categoryAccountId &&
          categoryName == other.categoryName &&
          categoryGroup == other.categoryGroup &&
          amountPaisa == other.amountPaisa &&
          description == other.description;

  @override
  int get hashCode => Object.hash(
        clientTxId,
        txKind,
        categoryAccountId,
        categoryName,
        categoryGroup,
        amountPaisa,
        description,
      );
}

/// Pure integer-paisa summary of a daily cash reconciliation calculation.
@immutable
class ReconciliationCalculation {
  const ReconciliationCalculation({
    required this.openingPaisa,
    required this.closingPaisa,
    required this.expectedNetMovementPaisa,
    required this.totalAddedIncomePaisa,
    required this.totalAddedExpensePaisa,
    required this.calculatedClosingPaisa,
    required this.remainingDifferencePaisa,
  });

  final int openingPaisa;
  final int closingPaisa;
  final int expectedNetMovementPaisa;
  final int totalAddedIncomePaisa;
  final int totalAddedExpensePaisa;
  final int calculatedClosingPaisa;
  final int remainingDifferencePaisa;

  bool get isReconciled => remainingDifferencePaisa == 0;

  /// Actual cash is lower than calculated cash -> missing expenses remain.
  bool get hasUnexplainedShortage => remainingDifferencePaisa < 0;

  /// Actual cash is higher than calculated cash -> missing income remains.
  bool get hasUnexplainedSurplus => remainingDifferencePaisa > 0;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ReconciliationCalculation &&
          runtimeType == other.runtimeType &&
          openingPaisa == other.openingPaisa &&
          closingPaisa == other.closingPaisa &&
          expectedNetMovementPaisa == other.expectedNetMovementPaisa &&
          totalAddedIncomePaisa == other.totalAddedIncomePaisa &&
          totalAddedExpensePaisa == other.totalAddedExpensePaisa &&
          calculatedClosingPaisa == other.calculatedClosingPaisa &&
          remainingDifferencePaisa == other.remainingDifferencePaisa;

  @override
  int get hashCode => Object.hash(
        openingPaisa,
        closingPaisa,
        expectedNetMovementPaisa,
        totalAddedIncomePaisa,
        totalAddedExpensePaisa,
        calculatedClosingPaisa,
        remainingDifferencePaisa,
      );
}

/// Computes pure integer-paisa reconciliation totals from [openingPaisa],
/// [closingPaisa], and [items].
///
/// Never classifies any unexplained difference automatically; [remainingDifferencePaisa]
/// equals `closingPaisa - calculatedClosingPaisa`.
ReconciliationCalculation computeReconciliation({
  required int openingPaisa,
  required int closingPaisa,
  required List<ReconciliationDraftItem> items,
}) {
  int totalAddedIncomePaisa = 0;
  int totalAddedExpensePaisa = 0;

  for (final ReconciliationDraftItem item in items) {
    if (item.amountPaisa <= 0) {
      throw ArgumentError.value(
        item.amountPaisa,
        'amountPaisa',
        'Draft item amount must be strictly positive',
      );
    }
    switch (item.txKind) {
      case TxKind.income:
        totalAddedIncomePaisa += item.amountPaisa;
      case TxKind.expense:
        totalAddedExpensePaisa += item.amountPaisa;
      case TxKind.transfer:
      case TxKind.loanBorrow:
      case TxKind.loanRepayment:
      case TxKind.openingBalance:
      case TxKind.revaluation:
        throw ArgumentError.value(
          item.txKind,
          'txKind',
          'Reconciliation only supports income or expense transactions',
        );
    }
  }

  final int expectedNetMovementPaisa = closingPaisa - openingPaisa;
  final int calculatedClosingPaisa =
      openingPaisa + totalAddedIncomePaisa - totalAddedExpensePaisa;
  final int remainingDifferencePaisa = closingPaisa - calculatedClosingPaisa;

  return ReconciliationCalculation(
    openingPaisa: openingPaisa,
    closingPaisa: closingPaisa,
    expectedNetMovementPaisa: expectedNetMovementPaisa,
    totalAddedIncomePaisa: totalAddedIncomePaisa,
    totalAddedExpensePaisa: totalAddedExpensePaisa,
    calculatedClosingPaisa: calculatedClosingPaisa,
    remainingDifferencePaisa: remainingDifferencePaisa,
  );
}

/// Builds a double-entry [PostTransactionRequest] for a single reconciled [item].
///
/// - For [TxKind.income]: `fromAccountId = item.categoryAccountId`, `toAccountId = cashAccountId`
///   (credits income category, debits cash account).
/// - For [TxKind.expense]: `fromAccountId = cashAccountId`, `toAccountId = item.categoryAccountId`
///   (credits cash account, debits expense category).
PostTransactionRequest buildReconciliationPostRequest({
  required String familyId,
  required DateTime entryDate,
  required String cashAccountId,
  required ReconciliationDraftItem item,
  String? attributedMemberId,
}) {
  if (item.amountPaisa <= 0) {
    throw ArgumentError.value(
      item.amountPaisa,
      'amountPaisa',
      'Draft item amount must be strictly positive',
    );
  }
  if (item.categoryAccountId == cashAccountId) {
    throw ArgumentError('Category account and cash account cannot be identical');
  }

  final DateTime normalizedDate =
      DateTime(entryDate.year, entryDate.month, entryDate.day);

  switch (item.txKind) {
    case TxKind.income:
      return PostTransactionRequest(
        familyId: familyId,
        clientTxId: item.clientTxId,
        entryDate: normalizedDate,
        txKind: TxKind.income,
        amountPaisa: item.amountPaisa,
        fromAccountId: item.categoryAccountId,
        toAccountId: cashAccountId,
        description: item.description.trim(),
        attributedMemberId: attributedMemberId,
      );
    case TxKind.expense:
      return PostTransactionRequest(
        familyId: familyId,
        clientTxId: item.clientTxId,
        entryDate: normalizedDate,
        txKind: TxKind.expense,
        amountPaisa: item.amountPaisa,
        fromAccountId: cashAccountId,
        toAccountId: item.categoryAccountId,
        description: item.description.trim(),
        attributedMemberId: attributedMemberId,
      );
    case TxKind.transfer:
    case TxKind.loanBorrow:
    case TxKind.loanRepayment:
    case TxKind.openingBalance:
    case TxKind.revaluation:
      throw ArgumentError.value(
        item.txKind,
        'txKind',
        'Reconciliation only supports income or expense transactions',
      );
  }
}

/// Returns active liquid `ASSET` accounts (`CASH`/`BANK`/`MFS`) permitted for [me].
List<FamilyAccount> filterReconcilableCashAccounts(
  List<FamilyAccount> all,
  FamilyMember me,
) {
  return filterAllowedSourceAccounts(all, me)
      .where(
        (FamilyAccount a) =>
            a.accountType == AccountType.asset && a.isLiquid,
      )
      .toList();
}

/// Picks the default liquid account for [me]: prefers own `CASH` wallet, then
/// own liquid account, then any `CASH` wallet, then first available liquid account.
FamilyAccount? pickDefaultCashAccount(
  List<FamilyAccount> liquidAccounts,
  FamilyMember me,
) {
  for (final FamilyAccount account in liquidAccounts) {
    if (account.subtype == AccountSubtype.cash &&
        account.ownerMemberId == me.id) {
      return account;
    }
  }
  for (final FamilyAccount account in liquidAccounts) {
    if (account.ownerMemberId == me.id && account.isLiquid) {
      return account;
    }
  }
  for (final FamilyAccount account in liquidAccounts) {
    if (account.subtype == AccountSubtype.cash) {
      return account;
    }
  }
  return liquidAccounts.firstOrNull;
}

/// Returns `true` when [date] falls on or before [maxLockedMonthEnd].
bool isReconciliationDateLocked(
  DateTime date,
  DateTime? maxLockedMonthEnd,
) {
  if (maxLockedMonthEnd == null) {
    return false;
  }
  final DateTime targetDay = DateTime(date.year, date.month, date.day);
  final DateTime lockDay = DateTime(
    maxLockedMonthEnd.year,
    maxLockedMonthEnd.month,
    maxLockedMonthEnd.day,
  );
  return !targetDay.isAfter(lockDay);
}

/// Returns `true` when opening equals closing and no missing entries exist.
bool isAlreadyBalancedWithNoEntries({
  required int? openingPaisa,
  required int? closingPaisa,
  required List<ReconciliationDraftItem> items,
}) {
  return openingPaisa != null &&
      closingPaisa != null &&
      openingPaisa == closingPaisa &&
      items.isEmpty;
}

/// Returns `true` when saving a reconciliation batch is allowed.
bool canSubmitReconciliation({
  required FamilyAccount? selectedCashAccount,
  required int? openingPaisa,
  required int? closingPaisa,
  required List<ReconciliationDraftItem> items,
  required bool isDateLocked,
}) {
  if (selectedCashAccount == null ||
      openingPaisa == null ||
      closingPaisa == null ||
      items.isEmpty ||
      isDateLocked) {
    return false;
  }
  final ReconciliationCalculation calc = computeReconciliation(
    openingPaisa: openingPaisa,
    closingPaisa: closingPaisa,
    items: items,
  );
  return calc.isReconciled;
}
