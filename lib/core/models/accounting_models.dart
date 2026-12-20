import 'package:flutter/foundation.dart';

int _asInt(dynamic value, {int fallback = 0}) {
  if (value == null) {
    return fallback;
  }
  if (value is int) {
    return value;
  }
  if (value is num) {
    return value.toInt();
  }
  if (value is String) {
    return int.tryParse(value) ?? fallback;
  }
  return fallback;
}

String _formatDateOnly(DateTime date) {
  final String y = date.year.toString().padLeft(4, '0');
  final String m = date.month.toString().padLeft(2, '0');
  final String d = date.day.toString().padLeft(2, '0');
  return '$y-$m-$d';
}

DateTime _parseDateOnly(String value) {
  final String datePart = value.split('T').first;
  final List<String> parts = datePart.split('-');
  if (parts.length == 3) {
    final int? y = int.tryParse(parts[0]);
    final int? m = int.tryParse(parts[1]);
    final int? d = int.tryParse(parts[2]);
    if (y != null && m != null && d != null) {
      return DateTime(y, m, d);
    }
  }
  return DateTime.parse(value);
}

enum MemberRole {
  head('HEAD'),
  member('MEMBER');

  const MemberRole(this.dbValue);
  final String dbValue;

  static MemberRole fromDb(String value) {
    for (final item in values) {
      if (item.dbValue == value) {
        return item;
      }
    }
    throw ArgumentError.value(value, 'value', 'Unknown MemberRole');
  }
}

enum AccountType {
  asset('ASSET'),
  liability('LIABILITY'),
  equity('EQUITY'),
  income('INCOME'),
  expense('EXPENSE');

  const AccountType(this.dbValue);
  final String dbValue;

  static AccountType fromDb(String value) {
    for (final item in values) {
      if (item.dbValue == value) {
        return item;
      }
    }
    throw ArgumentError.value(value, 'value', 'Unknown AccountType');
  }
}

enum AccountSubtype {
  cash('CASH'),
  bank('BANK'),
  mfs('MFS'),
  savings('SAVINGS'),
  fixedAsset('FIXED_ASSET'),
  preciousMetal('PRECIOUS_METAL'),
  landProperty('LAND_PROPERTY'),
  loan('LOAN'),
  creditCard('CREDIT_CARD'),
  receivable('RECEIVABLE'),
  payable('PAYABLE'),
  depositHeld('DEPOSIT_HELD'),
  systemEquity('SYSTEM_EQUITY'),
  category('CATEGORY');

  const AccountSubtype(this.dbValue);
  final String dbValue;

  static AccountSubtype fromDb(String value) {
    for (final item in values) {
      if (item.dbValue == value) {
        return item;
      }
    }
    throw ArgumentError.value(value, 'value', 'Unknown AccountSubtype');
  }
}

enum TxKind {
  income('INCOME'),
  expense('EXPENSE'),
  transfer('TRANSFER'),
  loanBorrow('LOAN_BORROW'),
  loanRepayment('LOAN_REPAYMENT'),
  openingBalance('OPENING_BALANCE'),
  revaluation('REVALUATION');

  const TxKind(this.dbValue);
  final String dbValue;

  static TxKind fromDb(String value) {
    for (final item in values) {
      if (item.dbValue == value) {
        return item;
      }
    }
    throw ArgumentError.value(value, 'value', 'Unknown TxKind');
  }
}

enum TransferSubtype {
  memberTransfer('MEMBER_TRANSFER'),
  selfTransfer('SELF_TRANSFER'),
  savingsContribution('SAVINGS_CONTRIBUTION'),
  assetPurchase('ASSET_PURCHASE'),
  creditCardPayment('CREDIT_CARD_PAYMENT'),
  personalDue('PERSONAL_DUE');

  const TransferSubtype(this.dbValue);
  final String dbValue;

  static TransferSubtype fromDb(String value) {
    for (final item in values) {
      if (item.dbValue == value) {
        return item;
      }
    }
    throw ArgumentError.value(value, 'value', 'Unknown TransferSubtype');
  }
}

enum EntryStatus {
  posted('POSTED'),
  voided('VOIDED');

  const EntryStatus(this.dbValue);
  final String dbValue;

  static EntryStatus fromDb(String value) {
    for (final item in values) {
      if (item.dbValue == value) {
        return item;
      }
    }
    throw ArgumentError.value(value, 'value', 'Unknown EntryStatus');
  }
}

@immutable
class Family {
  const Family({
    required this.id,
    required this.name,
    this.currencyCode = 'USD',
    this.currencySymbol = r'$',
    this.createdBy,
    this.createdAt,
  });

  final String id;
  final String name;
  final String currencyCode;
  final String currencySymbol;
  final String? createdBy;
  final DateTime? createdAt;

  factory Family.fromJson(Map<String, dynamic> json) {
    return Family(
      id: json['id'] as String,
      name: json['name'] as String,
      currencyCode: (json['currency_code'] as String?) ?? 'USD',
      currencySymbol: (json['currency_symbol'] as String?) ?? r'$',
      createdBy: json['created_by'] as String?,
      createdAt: json['created_at'] != null
          ? DateTime.parse(json['created_at'] as String).toUtc()
          : null,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'name': name,
        'currency_code': currencyCode,
        'currency_symbol': currencySymbol,
        'created_by': createdBy,
        'created_at': createdAt?.toUtc().toIso8601String(),
      };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is Family &&
          runtimeType == other.runtimeType &&
          id == other.id &&
          name == other.name &&
          currencyCode == other.currencyCode &&
          currencySymbol == other.currencySymbol &&
          createdBy == other.createdBy &&
          createdAt == other.createdAt;

  @override
  int get hashCode => Object.hash(
        id,
        name,
        currencyCode,
        currencySymbol,
        createdBy,
        createdAt,
      );
}

@immutable
class FamilyMember {
  const FamilyMember({
    required this.id,
    required this.familyId,
    required this.userId,
    required this.displayName,
    required this.role,
    this.isActive = true,
    this.joinedAt,
  });

  final String id;
  final String familyId;
  final String userId;
  final String displayName;
  final MemberRole role;
  final bool isActive;
  final DateTime? joinedAt;

  bool get isHead => role == MemberRole.head;

  factory FamilyMember.fromJson(Map<String, dynamic> json) {
    return FamilyMember(
      id: json['id'] as String,
      familyId: json['family_id'] as String,
      userId: json['user_id'] as String,
      displayName: json['display_name'] as String,
      role: MemberRole.fromDb(json['role'] as String),
      isActive: (json['is_active'] as bool?) ?? true,
      joinedAt: json['joined_at'] != null
          ? DateTime.parse(json['joined_at'] as String).toUtc()
          : null,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'family_id': familyId,
        'user_id': userId,
        'display_name': displayName,
        'role': role.dbValue,
        'is_active': isActive,
        'joined_at': joinedAt?.toUtc().toIso8601String(),
      };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is FamilyMember &&
          runtimeType == other.runtimeType &&
          id == other.id &&
          familyId == other.familyId &&
          userId == other.userId &&
          displayName == other.displayName &&
          role == other.role &&
          isActive == other.isActive &&
          joinedAt == other.joinedAt;

  @override
  int get hashCode => Object.hash(
        id,
        familyId,
        userId,
        displayName,
        role,
        isActive,
        joinedAt,
      );
}

@immutable
class FamilyAccount {
  const FamilyAccount({
    required this.id,
    required this.name,
    required this.accountType,
    required this.subtype,
    this.categoryGroup,
    this.ownerMemberId,
    this.ownerDisplayName,
    this.ownerIsActive = true,
    this.isSystem = false,
    this.isArchived = false,
    this.balancePaisa = 0,
    this.cardColor,
  });

  final String id;
  final String name;
  final AccountType accountType;
  final AccountSubtype subtype;
  final String? categoryGroup;
  final String? ownerMemberId;
  final String? ownerDisplayName;
  final bool ownerIsActive;
  final bool isSystem;
  final bool isArchived;
  final int balancePaisa;
  final String? cardColor;

  bool get isJoint => ownerMemberId == null;

  bool get isLiquid =>
      accountType == AccountType.asset &&
      (subtype == AccountSubtype.cash ||
          subtype == AccountSubtype.bank ||
          subtype == AccountSubtype.mfs);

  factory FamilyAccount.fromJson(Map<String, dynamic> json) {
    return FamilyAccount(
      id: json['id'] as String,
      name: json['name'] as String,
      accountType: AccountType.fromDb(json['account_type'] as String),
      subtype: AccountSubtype.fromDb(json['subtype'] as String),
      categoryGroup: json['category_group'] as String?,
      ownerMemberId: json['owner_member_id'] as String?,
      ownerDisplayName: json['owner_display_name'] as String?,
      ownerIsActive: (json['owner_is_active'] as bool?) ?? true,
      isSystem: (json['is_system'] as bool?) ?? false,
      isArchived: (json['is_archived'] as bool?) ?? false,
      balancePaisa: _asInt(json['balance_paisa']),
      cardColor: json['card_color'] as String?,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'name': name,
        'account_type': accountType.dbValue,
        'subtype': subtype.dbValue,
        'category_group': categoryGroup,
        'owner_member_id': ownerMemberId,
        'owner_display_name': ownerDisplayName,
        'owner_is_active': ownerIsActive,
        'is_system': isSystem,
        'is_archived': isArchived,
        'balance_paisa': balancePaisa,
        'card_color': cardColor,
      };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is FamilyAccount &&
          runtimeType == other.runtimeType &&
          id == other.id &&
          name == other.name &&
          accountType == other.accountType &&
          subtype == other.subtype &&
          categoryGroup == other.categoryGroup &&
          ownerMemberId == other.ownerMemberId &&
          ownerDisplayName == other.ownerDisplayName &&
          ownerIsActive == other.ownerIsActive &&
          isSystem == other.isSystem &&
          isArchived == other.isArchived &&
          balancePaisa == other.balancePaisa &&
          cardColor == other.cardColor;

  @override
  int get hashCode => Object.hash(
        id,
        name,
        accountType,
        subtype,
        categoryGroup,
        ownerMemberId,
        ownerDisplayName,
        ownerIsActive,
        isSystem,
        isArchived,
        balancePaisa,
        cardColor,
      );
}

@immutable
class CategoryAmount {
  const CategoryAmount({
    required this.accountId,
    required this.name,
    required this.amountPaisa,
  });

  final String accountId;
  final String name;
  final int amountPaisa;

  factory CategoryAmount.fromJson(Map<String, dynamic> json) {
    return CategoryAmount(
      accountId: json['account_id'] as String,
      name: json['name'] as String,
      amountPaisa: _asInt(json['amount_paisa']),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'account_id': accountId,
        'name': name,
        'amount_paisa': amountPaisa,
      };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is CategoryAmount &&
          runtimeType == other.runtimeType &&
          accountId == other.accountId &&
          name == other.name &&
          amountPaisa == other.amountPaisa;

  @override
  int get hashCode => Object.hash(accountId, name, amountPaisa);
}

@immutable
class UnspentCategory {
  const UnspentCategory({
    required this.accountId,
    required this.name,
  });

  final String accountId;
  final String name;

  factory UnspentCategory.fromJson(Map<String, dynamic> json) {
    return UnspentCategory(
      accountId: json['account_id'] as String,
      name: json['name'] as String,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'account_id': accountId,
        'name': name,
      };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is UnspentCategory &&
          runtimeType == other.runtimeType &&
          accountId == other.accountId &&
          name == other.name;

  @override
  int get hashCode => Object.hash(accountId, name);
}

@immutable
class FundingSplitInput {
  const FundingSplitInput({
    required this.accountId,
    required this.amountPaisa,
  });

  final String accountId;
  final int amountPaisa;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'account_id': accountId,
        'amount_paisa': amountPaisa,
      };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is FundingSplitInput &&
          runtimeType == other.runtimeType &&
          accountId == other.accountId &&
          amountPaisa == other.amountPaisa;

  @override
  int get hashCode => Object.hash(accountId, amountPaisa);
}

@immutable
class FundingSplitDetail {
  const FundingSplitDetail({
    required this.accountId,
    required this.accountName,
    required this.amountPaisa,
  });

  final String accountId;
  final String accountName;
  final int amountPaisa;

  factory FundingSplitDetail.fromJson(Map<String, dynamic> json) {
    return FundingSplitDetail(
      accountId: (json['account_id'] as String?) ?? '',
      accountName: (json['account_name'] as String?) ?? '',
      amountPaisa: _asInt(json['amount_paisa']),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'account_id': accountId,
        'account_name': accountName,
        'amount_paisa': amountPaisa,
      };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is FundingSplitDetail &&
          runtimeType == other.runtimeType &&
          accountId == other.accountId &&
          accountName == other.accountName &&
          amountPaisa == other.amountPaisa;

  @override
  int get hashCode => Object.hash(accountId, accountName, amountPaisa);
}

/// Formats split payment funding accounts into a compact display string.
String formatFundingSplitNames(List<FundingSplitDetail> splits) {
  if (splits.isEmpty) {
    return '';
  }
  if (splits.length == 1) {
    return splits.first.accountName;
  }
  if (splits.length == 2) {
    return '${splits[0].accountName} + ${splits[1].accountName}';
  }
  return '${splits[0].accountName} +${splits.length - 1}';
}

@immutable
class JournalEntrySummary {
  const JournalEntrySummary({
    required this.id,
    required this.entryDate,
    required this.txKind,
    this.transferSubtype,
    this.description = '',
    required this.amountPaisa,
    required this.primaryAccountName,
    required this.secondaryAccountName,
    required this.attributedMemberId,
    required this.attributedMemberName,
    required this.createdByMemberId,
    required this.createdAt,
    this.status = EntryStatus.posted,
    this.fundingSplits = const <FundingSplitDetail>[],
    this.feePaisa = 0,
    this.feeAccountId,
    this.feeAccountName = '',
    this.accountDeltaPaisa,
  });

  final String id;
  final DateTime entryDate;
  final TxKind txKind;
  final TransferSubtype? transferSubtype;
  final String description;
  final int amountPaisa;
  final String primaryAccountName;
  final String secondaryAccountName;
  final String attributedMemberId;
  final String attributedMemberName;
  final String createdByMemberId;
  final DateTime createdAt;
  final EntryStatus status;
  final List<FundingSplitDetail> fundingSplits;
  final int feePaisa;
  final String? feeAccountId;
  final String feeAccountName;
  final int? accountDeltaPaisa;

  factory JournalEntrySummary.fromJson(Map<String, dynamic> json) {
    final String? transferSubtypeRaw = json['transfer_subtype'] as String?;
    final String? statusRaw = json['status'] as String?;
    final List<dynamic> splitsRaw =
        (json['funding_splits'] as List<dynamic>?) ?? const <dynamic>[];
    return JournalEntrySummary(
      id: json['id'] as String,
      entryDate: _parseDateOnly(json['entry_date'] as String),
      txKind: TxKind.fromDb(json['tx_kind'] as String),
      transferSubtype: transferSubtypeRaw != null
          ? TransferSubtype.fromDb(transferSubtypeRaw)
          : null,
      description: (json['description'] as String?) ?? '',
      amountPaisa: _asInt(json['amount_paisa']),
      primaryAccountName: (json['primary_account_name'] as String?) ?? '',
      secondaryAccountName: (json['secondary_account_name'] as String?) ?? '',
      attributedMemberId: json['attributed_member_id'] as String,
      attributedMemberName: (json['attributed_member_name'] as String?) ?? '',
      createdByMemberId: json['created_by_member_id'] as String,
      createdAt: DateTime.parse(json['created_at'] as String).toUtc(),
      status: statusRaw != null ? EntryStatus.fromDb(statusRaw) : EntryStatus.posted,
      fundingSplits: splitsRaw
          .map(
            (dynamic e) => FundingSplitDetail.fromJson(
              Map<String, dynamic>.from(e as Map),
            ),
          )
          .toList(),
      feePaisa: _asInt(json['fee_paisa']),
      feeAccountId: json['fee_account_id'] as String?,
      feeAccountName: (json['fee_account_name'] as String?) ?? '',
      accountDeltaPaisa: json['account_delta_paisa'] != null
          ? _asInt(json['account_delta_paisa'])
          : null,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'entry_date': _formatDateOnly(entryDate),
        'tx_kind': txKind.dbValue,
        'transfer_subtype': transferSubtype?.dbValue,
        'description': description,
        'amount_paisa': amountPaisa,
        'primary_account_name': primaryAccountName,
        'secondary_account_name': secondaryAccountName,
        'attributed_member_id': attributedMemberId,
        'attributed_member_name': attributedMemberName,
        'created_by_member_id': createdByMemberId,
        'created_at': createdAt.toUtc().toIso8601String(),
        'status': status.dbValue,
        'funding_splits': fundingSplits.map((e) => e.toJson()).toList(),
        'fee_paisa': feePaisa,
        'fee_account_id': feeAccountId,
        'fee_account_name': feeAccountName,
        if (accountDeltaPaisa != null) 'account_delta_paisa': accountDeltaPaisa,
      };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is JournalEntrySummary &&
          runtimeType == other.runtimeType &&
          id == other.id &&
          entryDate == other.entryDate &&
          txKind == other.txKind &&
          transferSubtype == other.transferSubtype &&
          description == other.description &&
          amountPaisa == other.amountPaisa &&
          primaryAccountName == other.primaryAccountName &&
          secondaryAccountName == other.secondaryAccountName &&
          attributedMemberId == other.attributedMemberId &&
          attributedMemberName == other.attributedMemberName &&
          createdByMemberId == other.createdByMemberId &&
          createdAt == other.createdAt &&
          status == other.status &&
          listEquals(fundingSplits, other.fundingSplits) &&
          feePaisa == other.feePaisa &&
          feeAccountId == other.feeAccountId &&
          feeAccountName == other.feeAccountName &&
          accountDeltaPaisa == other.accountDeltaPaisa;

  @override
  int get hashCode => Object.hash(
        id,
        entryDate,
        txKind,
        transferSubtype,
        description,
        amountPaisa,
        primaryAccountName,
        secondaryAccountName,
        attributedMemberId,
        attributedMemberName,
        createdByMemberId,
        createdAt,
        status,
        Object.hashAll(fundingSplits),
        feePaisa,
        feeAccountId,
        feeAccountName,
        accountDeltaPaisa,
      );
}

@immutable
class MemberActivitySummary {
  const MemberActivitySummary({
    required this.memberId,
    required this.displayName,
    required this.isActive,
    required this.incomePaisa,
    required this.expensePaisa,
    required this.internalTransferSentPaisa,
    required this.internalTransferReceivedPaisa,
  });

  final String memberId;
  final String displayName;
  final bool isActive;
  final int incomePaisa;
  final int expensePaisa;
  final int internalTransferSentPaisa;
  final int internalTransferReceivedPaisa;

  factory MemberActivitySummary.fromJson(Map<String, dynamic> json) {
    return MemberActivitySummary(
      memberId: json['member_id'] as String,
      displayName: json['display_name'] as String,
      isActive: (json['is_active'] as bool?) ?? true,
      incomePaisa: _asInt(json['income_paisa']),
      expensePaisa: _asInt(json['expense_paisa']),
      internalTransferSentPaisa: _asInt(json['internal_transfer_sent_paisa']),
      internalTransferReceivedPaisa:
          _asInt(json['internal_transfer_received_paisa']),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'member_id': memberId,
        'display_name': displayName,
        'is_active': isActive,
        'income_paisa': incomePaisa,
        'expense_paisa': expensePaisa,
        'internal_transfer_sent_paisa': internalTransferSentPaisa,
        'internal_transfer_received_paisa': internalTransferReceivedPaisa,
      };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is MemberActivitySummary &&
          runtimeType == other.runtimeType &&
          memberId == other.memberId &&
          displayName == other.displayName &&
          isActive == other.isActive &&
          incomePaisa == other.incomePaisa &&
          expensePaisa == other.expensePaisa &&
          internalTransferSentPaisa == other.internalTransferSentPaisa &&
          internalTransferReceivedPaisa == other.internalTransferReceivedPaisa;

  @override
  int get hashCode => Object.hash(
        memberId,
        displayName,
        isActive,
        incomePaisa,
        expensePaisa,
        internalTransferSentPaisa,
        internalTransferReceivedPaisa,
      );
}

@immutable
class MonthlyTrendPoint {
  const MonthlyTrendPoint({
    required this.yearMonth,
    required this.incomePaisa,
    required this.expensePaisa,
    required this.netWorthPaisa,
  });

  final String yearMonth;
  final int incomePaisa;
  final int expensePaisa;
  final int netWorthPaisa;

  factory MonthlyTrendPoint.fromJson(Map<String, dynamic> json) {
    return MonthlyTrendPoint(
      yearMonth: json['year_month'] as String,
      incomePaisa: _asInt(json['income_paisa']),
      expensePaisa: _asInt(json['expense_paisa']),
      netWorthPaisa: _asInt(json['net_worth_paisa']),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'year_month': yearMonth,
        'income_paisa': incomePaisa,
        'expense_paisa': expensePaisa,
        'net_worth_paisa': netWorthPaisa,
      };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is MonthlyTrendPoint &&
          runtimeType == other.runtimeType &&
          yearMonth == other.yearMonth &&
          incomePaisa == other.incomePaisa &&
          expensePaisa == other.expensePaisa &&
          netWorthPaisa == other.netWorthPaisa;

  @override
  int get hashCode =>
      Object.hash(yearMonth, incomePaisa, expensePaisa, netWorthPaisa);
}

@immutable
class DashboardSummary {
  const DashboardSummary({
    required this.yearMonth,
    required this.totalAssetsPaisa,
    required this.totalLiabilitiesPaisa,
    required this.netWorthPaisa,
    required this.prevMonthNetWorthPaisa,
    required this.monthIncomePaisa,
    required this.monthExpensePaisa,
    required this.monthSurplusPaisa,
    required this.accounts,
    required this.spendingByCategory,
    required this.recentEntries,
  });

  final String yearMonth;
  final int totalAssetsPaisa;
  final int totalLiabilitiesPaisa;
  final int netWorthPaisa;
  final int prevMonthNetWorthPaisa;
  final int monthIncomePaisa;
  final int monthExpensePaisa;
  final int monthSurplusPaisa;
  final List<FamilyAccount> accounts;
  final List<CategoryAmount> spendingByCategory;
  final List<JournalEntrySummary> recentEntries;

  factory DashboardSummary.fromJson(Map<String, dynamic> json) {
    final List<dynamic> accountsRaw =
        (json['accounts'] as List<dynamic>?) ?? const <dynamic>[];
    final List<dynamic> spendingRaw =
        (json['spending_by_category'] as List<dynamic>?) ?? const <dynamic>[];
    final List<dynamic> recentRaw =
        (json['recent_entries'] as List<dynamic>?) ?? const <dynamic>[];

    return DashboardSummary(
      yearMonth: json['year_month'] as String,
      totalAssetsPaisa: _asInt(json['total_assets_paisa']),
      totalLiabilitiesPaisa: _asInt(json['total_liabilities_paisa']),
      netWorthPaisa: _asInt(json['net_worth_paisa']),
      prevMonthNetWorthPaisa: _asInt(json['prev_month_net_worth_paisa']),
      monthIncomePaisa: _asInt(json['month_income_paisa']),
      monthExpensePaisa: _asInt(json['month_expense_paisa']),
      monthSurplusPaisa: _asInt(json['month_surplus_paisa']),
      accounts: accountsRaw
          .map((e) => FamilyAccount.fromJson(e as Map<String, dynamic>))
          .toList(),
      spendingByCategory: spendingRaw
          .map((e) => CategoryAmount.fromJson(e as Map<String, dynamic>))
          .toList(),
      recentEntries: recentRaw
          .map((e) => JournalEntrySummary.fromJson(e as Map<String, dynamic>))
          .toList(),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'year_month': yearMonth,
        'total_assets_paisa': totalAssetsPaisa,
        'total_liabilities_paisa': totalLiabilitiesPaisa,
        'net_worth_paisa': netWorthPaisa,
        'prev_month_net_worth_paisa': prevMonthNetWorthPaisa,
        'month_income_paisa': monthIncomePaisa,
        'month_expense_paisa': monthExpensePaisa,
        'month_surplus_paisa': monthSurplusPaisa,
        'accounts': accounts.map((e) => e.toJson()).toList(),
        'spending_by_category':
            spendingByCategory.map((e) => e.toJson()).toList(),
        'recent_entries': recentEntries.map((e) => e.toJson()).toList(),
      };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is DashboardSummary &&
          runtimeType == other.runtimeType &&
          yearMonth == other.yearMonth &&
          totalAssetsPaisa == other.totalAssetsPaisa &&
          totalLiabilitiesPaisa == other.totalLiabilitiesPaisa &&
          netWorthPaisa == other.netWorthPaisa &&
          prevMonthNetWorthPaisa == other.prevMonthNetWorthPaisa &&
          monthIncomePaisa == other.monthIncomePaisa &&
          monthExpensePaisa == other.monthExpensePaisa &&
          monthSurplusPaisa == other.monthSurplusPaisa &&
          listEquals(accounts, other.accounts) &&
          listEquals(spendingByCategory, other.spendingByCategory) &&
          listEquals(recentEntries, other.recentEntries);

  @override
  int get hashCode => Object.hash(
        yearMonth,
        totalAssetsPaisa,
        totalLiabilitiesPaisa,
        netWorthPaisa,
        prevMonthNetWorthPaisa,
        monthIncomePaisa,
        monthExpensePaisa,
        monthSurplusPaisa,
        Object.hashAll(accounts),
        Object.hashAll(spendingByCategory),
        Object.hashAll(recentEntries),
      );
}

@immutable
class BalanceSheetSnapshot {
  const BalanceSheetSnapshot({
    required this.totalAssetsPaisa,
    required this.totalLiabilitiesPaisa,
    required this.totalEquityPaisa,
    required this.accounts,
  });

  final int totalAssetsPaisa;
  final int totalLiabilitiesPaisa;
  final int totalEquityPaisa;
  final List<FamilyAccount> accounts;

  int get netWorthPaisa => totalAssetsPaisa - totalLiabilitiesPaisa;

  bool get isBalanced =>
      totalAssetsPaisa == (totalLiabilitiesPaisa + totalEquityPaisa);

  factory BalanceSheetSnapshot.fromJson(Map<String, dynamic> json) {
    final List<dynamic> accountsRaw =
        (json['accounts'] as List<dynamic>?) ?? const <dynamic>[];
    return BalanceSheetSnapshot(
      totalAssetsPaisa: _asInt(json['total_assets_paisa']),
      totalLiabilitiesPaisa: _asInt(json['total_liabilities_paisa']),
      totalEquityPaisa: _asInt(json['total_equity_paisa']),
      accounts: accountsRaw
          .map((e) => FamilyAccount.fromJson(e as Map<String, dynamic>))
          .toList(),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'total_assets_paisa': totalAssetsPaisa,
        'total_liabilities_paisa': totalLiabilitiesPaisa,
        'total_equity_paisa': totalEquityPaisa,
        'accounts': accounts.map((e) => e.toJson()).toList(),
      };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is BalanceSheetSnapshot &&
          runtimeType == other.runtimeType &&
          totalAssetsPaisa == other.totalAssetsPaisa &&
          totalLiabilitiesPaisa == other.totalLiabilitiesPaisa &&
          totalEquityPaisa == other.totalEquityPaisa &&
          listEquals(accounts, other.accounts);

  @override
  int get hashCode => Object.hash(
        totalAssetsPaisa,
        totalLiabilitiesPaisa,
        totalEquityPaisa,
        Object.hashAll(accounts),
      );
}

@immutable
class MonthlyReportData {
  const MonthlyReportData({
    required this.yearMonth,
    required this.isLocked,
    required this.monthIncomePaisa,
    required this.monthExpensePaisa,
    required this.monthSurplusPaisa,
    required this.prevNetWorthPaisa,
    required this.endTotalAssetsPaisa,
    required this.endTotalLiabilitiesPaisa,
    required this.endTotalEquityPaisa,
    required this.endNetWorthPaisa,
    required this.isBalanced,
    required this.incomeByCategory,
    required this.spentExpenseCategories,
    required this.unspentExpenseCategories,
    required this.memberSummary,
    required this.balanceSheetAccounts,
    required this.sixMonthTrend,
    this.period = 'MONTH',
    this.periodStart,
    this.periodEnd,
  });

  /// DAY, WEEK, MONTH or YEAR. Monthly reports keep the default.
  final String period;

  /// `YYYY-MM-DD` range for non-monthly reports (null for monthly ones).
  final String? periodStart;
  final String? periodEnd;

  final String yearMonth;
  final bool isLocked;
  final int monthIncomePaisa;
  final int monthExpensePaisa;
  final int monthSurplusPaisa;
  final int prevNetWorthPaisa;
  final int endTotalAssetsPaisa;
  final int endTotalLiabilitiesPaisa;
  final int endTotalEquityPaisa;
  final int endNetWorthPaisa;
  final bool isBalanced;
  final List<CategoryAmount> incomeByCategory;
  final List<CategoryAmount> spentExpenseCategories;
  final List<UnspentCategory> unspentExpenseCategories;
  final List<MemberActivitySummary> memberSummary;
  final List<FamilyAccount> balanceSheetAccounts;
  final List<MonthlyTrendPoint> sixMonthTrend;

  BalanceSheetSnapshot get balanceSheet => BalanceSheetSnapshot(
        totalAssetsPaisa: endTotalAssetsPaisa,
        totalLiabilitiesPaisa: endTotalLiabilitiesPaisa,
        totalEquityPaisa: endTotalEquityPaisa,
        accounts: balanceSheetAccounts,
      );

  factory MonthlyReportData.fromJson(Map<String, dynamic> json) {
    final List<dynamic> incomeRaw =
        (json['income_by_category'] as List<dynamic>?) ?? const <dynamic>[];
    final List<dynamic> spentRaw =
        (json['spent_expense_categories'] as List<dynamic>?) ??
            const <dynamic>[];
    final List<dynamic> unspentRaw =
        (json['unspent_expense_categories'] as List<dynamic>?) ??
            const <dynamic>[];
    final List<dynamic> membersRaw =
        (json['member_summary'] as List<dynamic>?) ?? const <dynamic>[];
    final List<dynamic> bsAccountsRaw =
        (json['balance_sheet_accounts'] as List<dynamic>?) ?? const <dynamic>[];
    final List<dynamic> trendRaw =
        (json['six_month_trend'] as List<dynamic>?) ?? const <dynamic>[];

    final int assets = _asInt(json['end_total_assets_paisa']);
    final int liabilities = _asInt(json['end_total_liabilities_paisa']);
    final int equity = _asInt(json['end_total_equity_paisa']);

    return MonthlyReportData(
      yearMonth: json['year_month'] as String,
      isLocked: (json['is_locked'] as bool?) ?? false,
      monthIncomePaisa: _asInt(json['month_income_paisa']),
      monthExpensePaisa: _asInt(json['month_expense_paisa']),
      monthSurplusPaisa: _asInt(json['month_surplus_paisa']),
      prevNetWorthPaisa: _asInt(json['prev_net_worth_paisa']),
      endTotalAssetsPaisa: assets,
      endTotalLiabilitiesPaisa: liabilities,
      endTotalEquityPaisa: equity,
      endNetWorthPaisa: _asInt(json['end_net_worth_paisa']),
      isBalanced: (json['is_balanced'] as bool?) ??
          (assets == (liabilities + equity)),
      incomeByCategory: incomeRaw
          .map((e) => CategoryAmount.fromJson(e as Map<String, dynamic>))
          .toList(),
      spentExpenseCategories: spentRaw
          .map((e) => CategoryAmount.fromJson(e as Map<String, dynamic>))
          .toList(),
      unspentExpenseCategories: unspentRaw
          .map((e) => UnspentCategory.fromJson(e as Map<String, dynamic>))
          .toList(),
      memberSummary: membersRaw
          .map(
            (e) => MemberActivitySummary.fromJson(e as Map<String, dynamic>),
          )
          .toList(),
      balanceSheetAccounts: bsAccountsRaw
          .map((e) => FamilyAccount.fromJson(e as Map<String, dynamic>))
          .toList(),
      sixMonthTrend: trendRaw
          .map((e) => MonthlyTrendPoint.fromJson(e as Map<String, dynamic>))
          .toList(),
      period: (json['period'] as String?) ?? 'MONTH',
      periodStart: json['period_start'] as String?,
      periodEnd: json['period_end'] as String?,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'year_month': yearMonth,
        'is_locked': isLocked,
        'month_income_paisa': monthIncomePaisa,
        'month_expense_paisa': monthExpensePaisa,
        'month_surplus_paisa': monthSurplusPaisa,
        'prev_net_worth_paisa': prevNetWorthPaisa,
        'end_total_assets_paisa': endTotalAssetsPaisa,
        'end_total_liabilities_paisa': endTotalLiabilitiesPaisa,
        'end_total_equity_paisa': endTotalEquityPaisa,
        'end_net_worth_paisa': endNetWorthPaisa,
        'is_balanced': isBalanced,
        'income_by_category':
            incomeByCategory.map((e) => e.toJson()).toList(),
        'spent_expense_categories':
            spentExpenseCategories.map((e) => e.toJson()).toList(),
        'unspent_expense_categories':
            unspentExpenseCategories.map((e) => e.toJson()).toList(),
        'member_summary': memberSummary.map((e) => e.toJson()).toList(),
        'balance_sheet_accounts':
            balanceSheetAccounts.map((e) => e.toJson()).toList(),
        'six_month_trend': sixMonthTrend.map((e) => e.toJson()).toList(),
        if (period != 'MONTH') 'period': period,
        if (periodStart != null) 'period_start': periodStart,
        if (periodEnd != null) 'period_end': periodEnd,
      };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is MonthlyReportData &&
          runtimeType == other.runtimeType &&
          period == other.period &&
          periodStart == other.periodStart &&
          periodEnd == other.periodEnd &&
          yearMonth == other.yearMonth &&
          isLocked == other.isLocked &&
          monthIncomePaisa == other.monthIncomePaisa &&
          monthExpensePaisa == other.monthExpensePaisa &&
          monthSurplusPaisa == other.monthSurplusPaisa &&
          prevNetWorthPaisa == other.prevNetWorthPaisa &&
          endTotalAssetsPaisa == other.endTotalAssetsPaisa &&
          endTotalLiabilitiesPaisa == other.endTotalLiabilitiesPaisa &&
          endTotalEquityPaisa == other.endTotalEquityPaisa &&
          endNetWorthPaisa == other.endNetWorthPaisa &&
          isBalanced == other.isBalanced &&
          listEquals(incomeByCategory, other.incomeByCategory) &&
          listEquals(spentExpenseCategories, other.spentExpenseCategories) &&
          listEquals(
            unspentExpenseCategories,
            other.unspentExpenseCategories,
          ) &&
          listEquals(memberSummary, other.memberSummary) &&
          listEquals(balanceSheetAccounts, other.balanceSheetAccounts) &&
          listEquals(sixMonthTrend, other.sixMonthTrend);

  @override
  int get hashCode => Object.hash(
        yearMonth,
        isLocked,
        monthIncomePaisa,
        monthExpensePaisa,
        monthSurplusPaisa,
        prevNetWorthPaisa,
        endTotalAssetsPaisa,
        endTotalLiabilitiesPaisa,
        endTotalEquityPaisa,
        endNetWorthPaisa,
        isBalanced,
        Object.hashAll(incomeByCategory),
        Object.hashAll(spentExpenseCategories),
        Object.hashAll(unspentExpenseCategories),
        Object.hashAll(memberSummary),
        Object.hashAll(balanceSheetAccounts),
        Object.hashAll(sixMonthTrend),
      );
}
