import 'package:flutter/foundation.dart';

import '../../core/models/accounting_models.dart';

int _asInt(dynamic v) {
  if (v is int) return v;
  if (v is num) return v.toInt();
  if (v is String) return int.tryParse(v) ?? 0;
  return 0;
}

/// Summary metadata of the account whose statement is being viewed.
@immutable
class StatementAccountSummary {
  const StatementAccountSummary({
    required this.id,
    required this.name,
    required this.accountType,
    required this.subtype,
    required this.balancePaisa,
    this.isArchived = false,
  });

  factory StatementAccountSummary.fromJson(Map<String, dynamic> json) {
    return StatementAccountSummary(
      id: (json['id'] as String?) ?? '',
      name: (json['name'] as String?) ?? '',
      accountType: AccountType.fromDb(
        (json['account_type'] as String?) ?? 'ASSET',
      ),
      subtype: AccountSubtype.fromDb((json['subtype'] as String?) ?? 'CASH'),
      balancePaisa: _asInt(json['balance_paisa']),
      isArchived: (json['is_archived'] as bool?) ?? false,
    );
  }

  final String id;
  final String name;
  final AccountType accountType;
  final AccountSubtype subtype;
  final int balancePaisa;
  final bool isArchived;

  bool get isLiability => accountType == AccountType.liability;
}

/// A single posted ledger movement for an account, with chronological running balance.
@immutable
class AccountStatementEntry {
  const AccountStatementEntry({
    required this.id,
    required this.entryDate,
    required this.txKind,
    required this.counterpartyName,
    required this.description,
    required this.attributedMemberId,
    required this.memberName,
    required this.deltaPaisa,
    required this.runningBalancePaisa,
    this.createdAt,
    this.feePaisa = 0,
    this.isSplit = false,
  });

  factory AccountStatementEntry.fromJson(Map<String, dynamic> json) {
    final String rawDate = (json['entry_date'] as String?) ?? '';
    final String? rawCreated = json['created_at'] as String?;
    return AccountStatementEntry(
      id: (json['id'] as String?) ?? '',
      entryDate: DateTime.tryParse(rawDate) ?? DateTime.now(),
      createdAt: rawCreated != null ? DateTime.tryParse(rawCreated) : null,
      txKind: TxKind.fromDb((json['tx_kind'] as String?) ?? 'EXPENSE'),
      counterpartyName: (json['counterparty_name'] as String?) ?? '',
      description: (json['description'] as String?) ?? '',
      attributedMemberId: (json['attributed_member_id'] as String?) ?? '',
      memberName: (json['member_name'] as String?) ?? '',
      deltaPaisa: _asInt(json['delta_paisa']),
      runningBalancePaisa: _asInt(json['running_balance_paisa']),
      feePaisa: _asInt(json['fee_paisa']),
      isSplit: (json['is_split'] as bool?) ?? false,
    );
  }

  final String id;
  final DateTime entryDate;
  final DateTime? createdAt;
  final TxKind txKind;
  final String counterpartyName;
  final String description;
  final String attributedMemberId;
  final String memberName;
  final int deltaPaisa;
  final int runningBalancePaisa;
  final int feePaisa;
  final bool isSplit;
}

/// Complete bank-statement payload for one account over `[startDate, endDate]`.
@immutable
class AccountStatementData {
  const AccountStatementData({
    required this.account,
    required this.startDate,
    required this.endDate,
    required this.openingBalancePaisa,
    required this.totalInPaisa,
    required this.totalOutPaisa,
    required this.closingBalancePaisa,
    required this.entries,
  });

  factory AccountStatementData.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> accMap = json['account'] is Map
        ? Map<String, dynamic>.from(json['account'] as Map)
        : const <String, dynamic>{};
    final List<dynamic> rawEntries =
        (json['entries'] as List<dynamic>?) ?? const <dynamic>[];
    return AccountStatementData(
      account: StatementAccountSummary.fromJson(accMap),
      startDate:
          DateTime.tryParse((json['start_date'] as String?) ?? '') ??
          DateTime.now(),
      endDate:
          DateTime.tryParse((json['end_date'] as String?) ?? '') ??
          DateTime.now(),
      openingBalancePaisa: _asInt(json['opening_balance_paisa']),
      totalInPaisa: _asInt(json['total_in_paisa']),
      totalOutPaisa: _asInt(json['total_out_paisa']),
      closingBalancePaisa: _asInt(json['closing_balance_paisa']),
      entries: rawEntries
          .map(
            (dynamic e) => AccountStatementEntry.fromJson(
              Map<String, dynamic>.from(e as Map),
            ),
          )
          .toList(growable: false),
    );
  }

  final StatementAccountSummary account;
  final DateTime startDate;
  final DateTime endDate;
  final int openingBalancePaisa;
  final int totalInPaisa;
  final int totalOutPaisa;
  final int closingBalancePaisa;
  final List<AccountStatementEntry> entries;

  int get netChangePaisa => closingBalancePaisa - openingBalancePaisa;
}

/// Query key for [accountStatementProvider].
@immutable
class AccountStatementQuery {
  const AccountStatementQuery({
    required this.accountId,
    required this.startDate,
    required this.endDate,
  });

  final String accountId;
  final DateTime startDate;
  final DateTime endDate;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AccountStatementQuery &&
          runtimeType == other.runtimeType &&
          accountId == other.accountId &&
          startDate.year == other.startDate.year &&
          startDate.month == other.startDate.month &&
          startDate.day == other.startDate.day &&
          endDate.year == other.endDate.year &&
          endDate.month == other.endDate.month &&
          endDate.day == other.endDate.day;

  @override
  int get hashCode => Object.hash(
        accountId,
        startDate.year,
        startDate.month,
        startDate.day,
        endDate.year,
        endDate.month,
        endDate.day,
      );
}
