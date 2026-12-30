import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/demo/demo_ledger_store.dart';
import '../../core/cache/stored_copies.dart';
import '../../core/models/accounting_models.dart';
import '../../core/network/offline_error.dart';
import '../../core/supabase/supabase_client_provider.dart';
import '../dashboard/dashboard_provider.dart';
import '../onboarding/onboarding_repository.dart';

const Set<AccountSubtype> _activeHeadAssetSubtypes = <AccountSubtype>{
  AccountSubtype.cash,
  AccountSubtype.bank,
  AccountSubtype.mfs,
  AccountSubtype.savings,
  AccountSubtype.fixedAsset,
};

const Set<AccountSubtype> _activeHeadLiabilitySubtypes = <AccountSubtype>{
  AccountSubtype.creditCard,
  AccountSubtype.loan,
};

/// Formats [date] as `YYYY-MM-DD` using pure calendar date fields.
String formatSqlDate(DateTime date) {
  final String y = date.year.toString().padLeft(4, '0');
  final String m = date.month.toString().padLeft(2, '0');
  final String d = date.day.toString().padLeft(2, '0');
  return '$y-$m-$d';
}

/// Returns active funding accounts permitted for [me] when recording entries.
///
/// - Filters out archived accounts and non-funding types (`INCOME`, `EXPENSE`, `EQUITY`).
/// - For `MEMBER`, returns only own or joint liquid (`CASH`/`BANK`/`MFS`) `ASSET` accounts.
/// - For `HEAD`, returns all active `ASSET` and `LIABILITY` (`CREDIT_CARD`, `LOAN`) accounts.
List<FamilyAccount> filterAllowedSourceAccounts(
  List<FamilyAccount> all,
  FamilyMember me,
) {
  return all.where((FamilyAccount account) {
    if (account.isArchived || account.isSystem) {
      return false;
    }
    if (account.accountType == AccountType.income ||
        account.accountType == AccountType.expense ||
        account.accountType == AccountType.equity) {
      return false;
    }

    if (me.role == MemberRole.member) {
      return account.accountType == AccountType.asset &&
          account.isLiquid &&
          (account.ownerMemberId == null || account.ownerMemberId == me.id);
    }

    if (account.accountType == AccountType.asset) {
      return _activeHeadAssetSubtypes.contains(account.subtype);
    }
    if (account.accountType == AccountType.liability) {
      return _activeHeadLiabilitySubtypes.contains(account.subtype);
    }
    return false;
  }).toList();
}

/// Returns active transfer destination accounts permitted for [me], excluding
/// [excludeAccountId] and archived accounts.
///
/// - For `MEMBER`, returns only active liquid `ASSET` (`CASH`/`BANK`/`MFS`) accounts across the family.
/// - For `HEAD`, returns active `ASSET` and `LIABILITY` (`CREDIT_CARD`) accounts.
List<FamilyAccount> filterAllowedTransferDestinations(
  List<FamilyAccount> all,
  FamilyMember me, {
  String? excludeAccountId,
}) {
  return all.where((FamilyAccount account) {
    if (account.isArchived || account.isSystem) {
      return false;
    }
    if (excludeAccountId != null && account.id == excludeAccountId) {
      return false;
    }

    if (me.role == MemberRole.member) {
      return account.accountType == AccountType.asset && account.isLiquid;
    }

    if (account.accountType == AccountType.asset) {
      return _activeHeadAssetSubtypes.contains(account.subtype);
    }
    return account.accountType == AccountType.liability &&
        account.subtype == AccountSubtype.creditCard;
  }).toList();
}

/// Returns `true` when posting [amountPaisa] out of [source] would drop an
/// `ASSET` account below zero.
bool willCauseNegativeBalance(FamilyAccount source, int amountPaisa) {
  if (amountPaisa <= 0) {
    return false;
  }
  return source.accountType == AccountType.asset &&
      amountPaisa > source.balancePaisa;
}

/// Soft duplicate detector matching `POSTED` entries with the same member,
/// exact [amountPaisa], calendar date, and primary/secondary account name
/// within 5 minutes of [now].
bool detectSoftDuplicate(
  List<JournalEntrySummary> recent, {
  required int amountPaisa,
  required String categoryOrToName,
  required DateTime entryDate,
  required String memberId,
  DateTime? now,
  String? excludeEntryId,
}) {
  final String normalizedTarget = categoryOrToName.trim();
  if (amountPaisa <= 0 || normalizedTarget.isEmpty) {
    return false;
  }

  final DateTime referenceNow = (now ?? DateTime.now()).toUtc();
  for (final JournalEntrySummary entry in recent) {
    if (excludeEntryId != null && entry.id == excludeEntryId) {
      continue;
    }
    if (entry.status != EntryStatus.posted) {
      continue;
    }
    if (entry.amountPaisa != amountPaisa) {
      continue;
    }
    if (entry.createdByMemberId != memberId) {
      continue;
    }
    if (entry.entryDate.year != entryDate.year ||
        entry.entryDate.month != entryDate.month ||
        entry.entryDate.day != entryDate.day) {
      continue;
    }
    final bool sameAccountOrCategory =
        entry.primaryAccountName.trim() == normalizedTarget ||
            entry.secondaryAccountName.trim() == normalizedTarget;
    if (!sameAccountOrCategory) {
      continue;
    }
    final Duration diff =
        referenceNow.difference(entry.createdAt.toUtc()).abs();
    if (diff <= const Duration(minutes: 5)) {
      return true;
    }
  }
  return false;
}

/// Determines whether [me] can edit (Void+Replace) or Void [entry], matching
/// the server-side `void_or_replace_transaction` rules.
bool canMemberEditOrVoid({
  required JournalEntrySummary entry,
  required FamilyMember me,
  required DateTime? maxLockedMonthEnd,
  DateTime? now,
}) {
  if (entry.status == EntryStatus.voided) {
    return false;
  }
  if (maxLockedMonthEnd != null) {
    final DateTime entryDay =
        DateTime(entry.entryDate.year, entry.entryDate.month, entry.entryDate.day);
    final DateTime lockDay = DateTime(
      maxLockedMonthEnd.year,
      maxLockedMonthEnd.month,
      maxLockedMonthEnd.day,
    );
    if (!entryDay.isAfter(lockDay)) {
      return false;
    }
  }

  if (me.role == MemberRole.head) {
    return true;
  }

  final DateTime referenceNow = (now ?? DateTime.now()).toUtc();
  return entry.createdByMemberId == me.id &&
      referenceNow.difference(entry.createdAt.toUtc()) <=
          const Duration(hours: 24);
}

/// Filter parameters for querying the Transactions ledger.
@immutable
class TransactionFilter {
  const TransactionFilter({
    required this.yearMonth,
    this.txKind,
    this.memberId,
    this.accountId,
    this.searchQuery = '',
  });

  final String yearMonth;
  final TxKind? txKind;
  final String? memberId;
  final String? accountId;
  final String searchQuery;

  TransactionFilter copyWith({
    String? yearMonth,
    TxKind? txKind,
    bool clearTxKind = false,
    String? memberId,
    bool clearMemberId = false,
    String? accountId,
    bool clearAccountId = false,
    String? searchQuery,
  }) {
    return TransactionFilter(
      yearMonth: yearMonth ?? this.yearMonth,
      txKind: clearTxKind ? null : (txKind ?? this.txKind),
      memberId: clearMemberId ? null : (memberId ?? this.memberId),
      accountId: clearAccountId ? null : (accountId ?? this.accountId),
      searchQuery: searchQuery ?? this.searchQuery,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is TransactionFilter &&
          runtimeType == other.runtimeType &&
          yearMonth == other.yearMonth &&
          txKind == other.txKind &&
          memberId == other.memberId &&
          accountId == other.accountId &&
          searchQuery == other.searchQuery;

  @override
  int get hashCode =>
      Object.hash(yearMonth, txKind, memberId, accountId, searchQuery);
}

/// Payload for calling `post_transaction` or `void_or_replace_transaction` RPCs.
@immutable
class PostTransactionRequest {
  const PostTransactionRequest({
    required this.familyId,
    required this.clientTxId,
    required this.entryDate,
    required this.txKind,
    required this.amountPaisa,
    required this.fromAccountId,
    required this.toAccountId,
    this.description = '',
    this.interestPaisa = 0,
    this.interestExpenseAccountId,
    this.attributedMemberId,
    this.fundingSplits,
    this.feePaisa = 0,
    this.feeExpenseAccountId,
  });

  final String familyId;
  final String clientTxId;
  final DateTime entryDate;
  final TxKind txKind;
  final int amountPaisa;
  final String fromAccountId;
  final String toAccountId;
  final String description;
  final int interestPaisa;
  final String? interestExpenseAccountId;
  final String? attributedMemberId;
  final List<FundingSplitInput>? fundingSplits;
  final int feePaisa;
  final String? feeExpenseAccountId;

  Map<String, dynamic> toRpcParams() => <String, dynamic>{
        'p_family_id': familyId,
        'p_client_tx_id': clientTxId,
        'p_entry_date': formatSqlDate(entryDate),
        'p_tx_kind': txKind.dbValue,
        'p_amount_paisa': amountPaisa,
        'p_from_account_id': fromAccountId,
        'p_to_account_id': toAccountId,
        'p_description': description.trim(),
        'p_interest_paisa': interestPaisa,
        'p_interest_expense_account_id': interestExpenseAccountId,
        'p_attributed_member_id': attributedMemberId,
        'p_funding_splits':
            fundingSplits?.map((FundingSplitInput s) => s.toJson()).toList(),
        'p_fee_paisa': feePaisa,
        'p_fee_expense_account_id': feeExpenseAccountId,
      };

  Map<String, dynamic> toReplacementJson() => <String, dynamic>{
        'client_tx_id': clientTxId,
        'entry_date': formatSqlDate(entryDate),
        'tx_kind': txKind.dbValue,
        'amount_paisa': amountPaisa,
        'from_account_id': fromAccountId,
        'to_account_id': toAccountId,
        'description': description.trim(),
        'interest_paisa': interestPaisa,
        'interest_expense_account_id': interestExpenseAccountId,
        'attributed_member_id': attributedMemberId,
        'funding_splits':
            fundingSplits?.map((FundingSplitInput s) => s.toJson()).toList(),
        'fee_paisa': feePaisa,
        'fee_expense_account_id': feeExpenseAccountId,
      };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is PostTransactionRequest &&
          runtimeType == other.runtimeType &&
          familyId == other.familyId &&
          clientTxId == other.clientTxId &&
          entryDate == other.entryDate &&
          txKind == other.txKind &&
          amountPaisa == other.amountPaisa &&
          fromAccountId == other.fromAccountId &&
          toAccountId == other.toAccountId &&
          description == other.description &&
          interestPaisa == other.interestPaisa &&
          interestExpenseAccountId == other.interestExpenseAccountId &&
          attributedMemberId == other.attributedMemberId &&
          listEquals(fundingSplits, other.fundingSplits) &&
          feePaisa == other.feePaisa &&
          feeExpenseAccountId == other.feeExpenseAccountId;

  @override
  int get hashCode => Object.hash(
        familyId,
        clientTxId,
        entryDate,
        txKind,
        amountPaisa,
        fromAccountId,
        toAccountId,
        description,
        interestPaisa,
        interestExpenseAccountId,
        attributedMemberId,
        fundingSplits == null ? null : Object.hashAll(fundingSplits!),
        feePaisa,
        feeExpenseAccountId,
      );
}

/// Family accounts (with live balances), members, and latest locked month end.
@immutable
class FamilyLedgerMetadata {
  const FamilyLedgerMetadata({
    required this.accounts,
    required this.members,
    required this.maxLockedMonthEnd,
  });

  final List<FamilyAccount> accounts;
  final List<FamilyMember> members;
  final DateTime? maxLockedMonthEnd;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is FamilyLedgerMetadata &&
          runtimeType == other.runtimeType &&
          listEquals(accounts, other.accounts) &&
          listEquals(members, other.members) &&
          maxLockedMonthEnd == other.maxLockedMonthEnd;

  @override
  int get hashCode => Object.hash(
        Object.hashAll(accounts),
        Object.hashAll(members),
        maxLockedMonthEnd,
      );
}

/// Contract for ledger reads and transaction posting/voiding RPCs.
abstract class TransactionsRepository {
  Future<FamilyLedgerMetadata> fetchLedgerMetadata(String familyId);

  Future<List<JournalEntrySummary>> listTransactions(
    String familyId,
    TransactionFilter filter,
  );

  Future<String> postTransaction(PostTransactionRequest request);

  Future<String> voidOrReplaceTransaction({
    required String entryId,
    String? newClientTxId,
    PostTransactionRequest? replacement,
  });
}

/// Supabase PostgREST + RPC implementation of [TransactionsRepository].
class SupabaseTransactionsRepository implements TransactionsRepository {
  SupabaseTransactionsRepository(this._client);

  final SupabaseClient? _client;

  SupabaseClient _requireClient() {
    final SupabaseClient? client = _client;
    if (client == null) {
      throw StateError('SUPABASE_NOT_CONFIGURED');
    }
    return client;
  }

  @override
  Future<FamilyLedgerMetadata> fetchLedgerMetadata(String familyId) async {
    final SupabaseClient client = _requireClient();

    final List<dynamic> memberRows = await client
        .from('family_members')
        .select('id, family_id, user_id, display_name, role, is_active, joined_at')
        .eq('family_id', familyId)
        .order('joined_at', ascending: true);

    final List<FamilyMember> members = memberRows
        .map((dynamic row) => FamilyMember.fromJson(Map<String, dynamic>.from(row as Map)))
        .toList();
    final Map<String, FamilyMember> memberById = <String, FamilyMember>{
      for (final FamilyMember m in members) m.id: m,
    };

    final List<dynamic> accountRows = await client
        .from('accounts')
        .select(
          'id, name, account_type, subtype, category_group, '
          'owner_member_id, is_system, is_archived, sort_order, card_color',
        )
        .eq('family_id', familyId)
        .order('sort_order', ascending: true)
        .order('name', ascending: true);

    final Map<String, dynamic>? latestLock = await client
        .from('monthly_locks')
        .select('month_end_date')
        .eq('family_id', familyId)
        .order('month_end_date', ascending: false)
        .limit(1)
        .maybeSingle();

    final DateTime? maxLockedMonthEnd = latestLock?['month_end_date'] != null
        ? _parseDateOnly(latestLock!['month_end_date'] as String)
        : null;

    final Map<String, int> netDebitMinusCreditByAccount = <String, int>{};
    const int pageSize = 1000;
    int offset = 0;
    while (true) {
      final List<dynamic> lineRows = await client
          .from('journal_lines')
          .select(
            'account_id, debit_paisa, credit_paisa, '
            'journal_entries!inner(family_id, status)',
          )
          .eq('journal_entries.family_id', familyId)
          .eq('journal_entries.status', 'POSTED')
          .order('id', ascending: true)
          .range(offset, offset + pageSize - 1);

      for (final dynamic raw in lineRows) {
        final Map<String, dynamic> row = Map<String, dynamic>.from(raw as Map);
        final String accountId = row['account_id'] as String;
        final int debit = _toInt(row['debit_paisa']);
        final int credit = _toInt(row['credit_paisa']);
        netDebitMinusCreditByAccount[accountId] =
            (netDebitMinusCreditByAccount[accountId] ?? 0) + (debit - credit);
      }

      if (lineRows.length < pageSize) {
        break;
      }
      offset += pageSize;
    }

    final List<FamilyAccount> accounts = accountRows.map((dynamic raw) {
      final Map<String, dynamic> row = Map<String, dynamic>.from(raw as Map);
      final String id = row['id'] as String;
      final AccountType type = AccountType.fromDb(row['account_type'] as String);
      final int rawNet = netDebitMinusCreditByAccount[id] ?? 0;
      final int balancePaisa =
          (type == AccountType.asset || type == AccountType.expense)
              ? rawNet
              : -rawNet;
      final String? ownerId = row['owner_member_id'] as String?;
      final FamilyMember? owner = ownerId != null ? memberById[ownerId] : null;

      return FamilyAccount(
        id: id,
        name: row['name'] as String,
        accountType: type,
        subtype: AccountSubtype.fromDb(row['subtype'] as String),
        categoryGroup: row['category_group'] as String?,
        ownerMemberId: ownerId,
        ownerDisplayName: owner?.displayName,
        ownerIsActive: owner?.isActive ?? true,
        isSystem: (row['is_system'] as bool?) ?? false,
        isArchived: (row['is_archived'] as bool?) ?? false,
        balancePaisa: balancePaisa,
        cardColor: row['card_color'] as String?,
      );
    }).toList();

    return FamilyLedgerMetadata(
      accounts: accounts,
      members: members,
      maxLockedMonthEnd: maxLockedMonthEnd,
    );
  }

  @override
  Future<List<JournalEntrySummary>> listTransactions(
    String familyId,
    TransactionFilter filter,
  ) async {
    final SupabaseClient client = _requireClient();
    final ({String start, String end}) range = _monthBounds(filter.yearMonth);

    final List<dynamic> memberRows = await client
        .from('family_members')
        .select('id, display_name')
        .eq('family_id', familyId);
    final Map<String, String> memberNames = <String, String>{
      for (final dynamic raw in memberRows)
        (raw as Map)['id'] as String: ((raw)['display_name'] as String?) ?? '',
    };

    var query = client
        .from('journal_entries')
        .select(
          'id, entry_date, tx_kind, transfer_subtype, description, '
          'attributed_member_id, created_by_member_id, created_at, status, '
          'journal_lines(account_id, debit_paisa, credit_paisa, accounts(id, name, account_type))',
        )
        .eq('family_id', familyId)
        .eq('status', 'POSTED')
        .gte('entry_date', range.start)
        .lte('entry_date', range.end);

    if (filter.txKind != null) {
      query = query.eq('tx_kind', filter.txKind!.dbValue);
    }
    if (filter.memberId != null && filter.memberId!.isNotEmpty) {
      query = query.eq('attributed_member_id', filter.memberId!);
    }

    final List<dynamic> rows = await query
        .order('entry_date', ascending: false)
        .order('created_at', ascending: false)
        .order('id', ascending: false);

    final String search = filter.searchQuery.trim().toLowerCase();
    final List<JournalEntrySummary> result = <JournalEntrySummary>[];

    for (final dynamic raw in rows) {
      final Map<String, dynamic> row = Map<String, dynamic>.from(raw as Map);
      final TxKind txKind = TxKind.fromDb(row['tx_kind'] as String);
      final List<dynamic> rawLines =
          (row['journal_lines'] as List<dynamic>?) ?? const <dynamic>[];

      final List<_LineView> lines = rawLines.map((dynamic l) {
        final Map<String, dynamic> lineMap = Map<String, dynamic>.from(l as Map);
        final Map<String, dynamic>? accMap = lineMap['accounts'] is Map
            ? Map<String, dynamic>.from(lineMap['accounts'] as Map)
            : null;
        return _LineView(
          accountId: (accMap?['id'] as String?) ??
              (lineMap['account_id'] as String?) ??
              '',
          debitPaisa: _toInt(lineMap['debit_paisa']),
          creditPaisa: _toInt(lineMap['credit_paisa']),
          accountName: (accMap?['name'] as String?) ?? '',
          accountType: accMap?['account_type'] != null
              ? AccountType.fromDb(accMap!['account_type'] as String)
              : null,
        );
      }).toList();

      final String? filterAccountId =
          (filter.accountId != null && filter.accountId!.isNotEmpty)
              ? filter.accountId
              : null;
      int? accountDeltaPaisa;
      if (filterAccountId != null) {
        final List<_LineView> matchingLines = lines
            .where((_LineView l) => l.accountId == filterAccountId)
            .toList();
        if (matchingLines.isEmpty) {
          continue;
        }
        final bool isLiability =
            matchingLines.first.accountType == AccountType.liability;
        accountDeltaPaisa = matchingLines.fold<int>(
          0,
          (int sum, _LineView l) =>
              sum +
              (isLiability
                  ? (l.creditPaisa - l.debitPaisa)
                  : (l.debitPaisa - l.creditPaisa)),
        );
      }

      final List<_LineView> transferFeeLines = txKind == TxKind.transfer
          ? (lines
                .where(
                  (_LineView l) =>
                      l.debitPaisa > 0 && l.accountType == AccountType.expense,
                )
                .toList()
              ..sort((_LineView a, _LineView b) {
                final int cmp = b.debitPaisa.compareTo(a.debitPaisa);
                return cmp != 0 ? cmp : a.accountName.compareTo(b.accountName);
              }))
          : const <_LineView>[];
      final int feePaisa = transferFeeLines.fold<int>(
        0,
        (int sum, _LineView l) => sum + l.debitPaisa,
      );
      final String? feeAccountId =
          transferFeeLines.isNotEmpty ? transferFeeLines.first.accountId : null;
      final String feeAccountName =
          transferFeeLines.isNotEmpty ? transferFeeLines.first.accountName : '';

      final int rawDebitSum = lines.fold<int>(
        0,
        (int sum, _LineView l) => sum + l.debitPaisa,
      );
      final int nonExpenseDebitSum = txKind == TxKind.transfer
          ? lines
              .where((_LineView l) => l.accountType != AccountType.expense)
              .fold<int>(0, (int sum, _LineView l) => sum + l.debitPaisa)
          : rawDebitSum;
      final int amountPaisa =
          (txKind == TxKind.transfer && nonExpenseDebitSum > 0)
              ? nonExpenseDebitSum
              : rawDebitSum;

      final List<FundingSplitDetail> fundingSplits = _extractFundingSplits(
        txKind,
        lines,
      );
      final ({String primary, String secondary}) names =
          _resolveAccountPairNames(txKind, lines, fundingSplits: fundingSplits);

      final String attributedMemberId = row['attributed_member_id'] as String;
      final String attributedMemberName = memberNames[attributedMemberId] ?? '';
      final String? transferSubtypeRaw = row['transfer_subtype'] as String?;

      final JournalEntrySummary summary = JournalEntrySummary(
        id: row['id'] as String,
        entryDate: _parseDateOnly(row['entry_date'] as String),
        txKind: txKind,
        transferSubtype: transferSubtypeRaw != null
            ? TransferSubtype.fromDb(transferSubtypeRaw)
            : null,
        description: (row['description'] as String?) ?? '',
        amountPaisa: amountPaisa,
        primaryAccountName: names.primary,
        secondaryAccountName: names.secondary,
        attributedMemberId: attributedMemberId,
        attributedMemberName: attributedMemberName,
        createdByMemberId: row['created_by_member_id'] as String,
        createdAt: DateTime.parse(row['created_at'] as String).toUtc(),
        status: EntryStatus.fromDb((row['status'] as String?) ?? 'POSTED'),
        fundingSplits: fundingSplits,
        feePaisa: feePaisa,
        feeAccountId: feeAccountId,
        feeAccountName: feeAccountName,
        accountDeltaPaisa: accountDeltaPaisa,
      );

      if (search.isNotEmpty) {
        final bool matches = _matchesSearch(summary, search);
        if (!matches) {
          continue;
        }
      }

      result.add(summary);
    }

    return result;
  }

  @override
  Future<String> postTransaction(PostTransactionRequest request) async {
    final SupabaseClient client = _requireClient();
    final dynamic result = await client.rpc(
      'post_transaction',
      params: request.toRpcParams(),
    );
    return result as String;
  }

  @override
  Future<String> voidOrReplaceTransaction({
    required String entryId,
    String? newClientTxId,
    PostTransactionRequest? replacement,
  }) async {
    final SupabaseClient client = _requireClient();
    final dynamic result = await client.rpc(
      'void_or_replace_transaction',
      params: <String, dynamic>{
        'p_entry_id': entryId,
        'p_new_client_tx_id': newClientTxId ?? replacement?.clientTxId,
        'p_replacement': replacement?.toReplacementJson(),
      },
    );
    return result as String;
  }

  static ({String start, String end}) _monthBounds(String yearMonth) {
    final List<String> parts = yearMonth.split('-');
    final DateTime now = DateTime.now();
    final int year =
        parts.length == 2 ? (int.tryParse(parts[0]) ?? now.year) : now.year;
    final int month =
        parts.length == 2 ? (int.tryParse(parts[1]) ?? now.month) : now.month;
    final DateTime start = DateTime(year, month, 1);
    final DateTime end = DateTime(year, month + 1, 0);
    return (start: formatSqlDate(start), end: formatSqlDate(end));
  }

  static int _toInt(dynamic value) {
    if (value is int) {
      return value;
    }
    if (value is num) {
      return value.toInt();
    }
    if (value is String) {
      return int.tryParse(value) ?? 0;
    }
    return 0;
  }

  static DateTime _parseDateOnly(String value) {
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

  static List<FundingSplitDetail> _extractFundingSplits(
    TxKind txKind,
    List<_LineView> lines,
  ) {
    if (txKind != TxKind.expense &&
        txKind != TxKind.transfer &&
        txKind != TxKind.loanRepayment) {
      return const <FundingSplitDetail>[];
    }
    final List<_LineView> creditLines = lines
        .where((_LineView l) => l.creditPaisa > 0)
        .toList()
      ..sort((_LineView a, _LineView b) {
        final int amtCmp = b.creditPaisa.compareTo(a.creditPaisa);
        return amtCmp != 0 ? amtCmp : a.accountName.compareTo(b.accountName);
      });
    return creditLines
        .map(
          (_LineView l) => FundingSplitDetail(
            accountId: l.accountId,
            accountName: l.accountName,
            amountPaisa: l.creditPaisa,
          ),
        )
        .toList();
  }

  static ({String primary, String secondary}) _resolveAccountPairNames(
    TxKind txKind,
    List<_LineView> lines, {
    List<FundingSplitDetail> fundingSplits = const <FundingSplitDetail>[],
  }) {
    if (lines.isEmpty) {
      return (primary: '', secondary: '');
    }

    String pickTop(
      Iterable<_LineView> subset,
      int Function(_LineView a, _LineView b) compare,
    ) {
      final List<_LineView> list = subset.toList()..sort(compare);
      return list.isEmpty ? '' : list.first.accountName;
    }

    int descByAmountAndName(
      _LineView a,
      _LineView b, {
      required bool preferCredit,
      AccountType? preferType,
      AccountType? avoidType,
    }) {
      if (preferType != null) {
        final int aMatch = a.accountType == preferType ? 1 : 0;
        final int bMatch = b.accountType == preferType ? 1 : 0;
        if (aMatch != bMatch) {
          return bMatch.compareTo(aMatch);
        }
      }
      if (avoidType != null) {
        final int aAvoid = a.accountType != avoidType ? 1 : 0;
        final int bAvoid = b.accountType != avoidType ? 1 : 0;
        if (aAvoid != bAvoid) {
          return bAvoid.compareTo(aAvoid);
        }
      }
      final int aAmt = preferCredit ? a.creditPaisa : a.debitPaisa;
      final int bAmt = preferCredit ? b.creditPaisa : b.debitPaisa;
      if (aAmt != bAmt) {
        return bAmt.compareTo(aAmt);
      }
      return a.accountName.compareTo(b.accountName);
    }

    switch (txKind) {
      case TxKind.income:
        return (
          primary: pickTop(
            lines.where((_LineView l) => l.creditPaisa > 0),
            (_LineView a, _LineView b) => descByAmountAndName(
              a,
              b,
              preferCredit: true,
              preferType: AccountType.income,
            ),
          ),
          secondary: pickTop(
            lines.where((_LineView l) => l.debitPaisa > 0),
            (_LineView a, _LineView b) => descByAmountAndName(
              a,
              b,
              preferCredit: false,
              preferType: AccountType.asset,
            ),
          ),
        );
      case TxKind.expense:
        return (
          primary: pickTop(
            lines.where((_LineView l) => l.debitPaisa > 0),
            (_LineView a, _LineView b) => descByAmountAndName(
              a,
              b,
              preferCredit: false,
              preferType: AccountType.expense,
            ),
          ),
          secondary: fundingSplits.length > 1
              ? formatFundingSplitNames(fundingSplits)
              : pickTop(
                  lines.where((_LineView l) => l.creditPaisa > 0),
                  (_LineView a, _LineView b) => descByAmountAndName(
                    a,
                    b,
                    preferCredit: true,
                  ),
                ),
        );
      case TxKind.transfer:
        return (
          primary: fundingSplits.length > 1
              ? formatFundingSplitNames(fundingSplits)
              : pickTop(
                  lines.where((_LineView l) => l.creditPaisa > 0),
                  (_LineView a, _LineView b) => descByAmountAndName(
                    a,
                    b,
                    preferCredit: true,
                  ),
                ),
          secondary: pickTop(
            lines.where((_LineView l) => l.debitPaisa > 0),
            (_LineView a, _LineView b) => descByAmountAndName(
              a,
              b,
              preferCredit: false,
              avoidType: AccountType.expense,
            ),
          ),
        );
      case TxKind.loanBorrow:
        return (
          primary: pickTop(
            lines.where((_LineView l) => l.creditPaisa > 0),
            (_LineView a, _LineView b) => descByAmountAndName(
              a,
              b,
              preferCredit: true,
              preferType: AccountType.liability,
            ),
          ),
          secondary: pickTop(
            lines.where((_LineView l) => l.debitPaisa > 0),
            (_LineView a, _LineView b) => descByAmountAndName(
              a,
              b,
              preferCredit: false,
              preferType: AccountType.asset,
            ),
          ),
        );
      case TxKind.loanRepayment:
        return (
          primary: pickTop(
            lines.where((_LineView l) => l.debitPaisa > 0),
            (_LineView a, _LineView b) => descByAmountAndName(
              a,
              b,
              preferCredit: false,
              preferType: AccountType.liability,
            ),
          ),
          secondary: fundingSplits.length > 1
              ? formatFundingSplitNames(fundingSplits)
              : pickTop(
                  lines.where((_LineView l) => l.creditPaisa > 0),
                  (_LineView a, _LineView b) => descByAmountAndName(
                    a,
                    b,
                    preferCredit: true,
                    preferType: AccountType.asset,
                  ),
                ),
        );
      case TxKind.openingBalance:
      case TxKind.revaluation:
        return (
          primary: pickTop(
            lines,
            (_LineView a, _LineView b) => descByAmountAndName(
              a,
              b,
              preferCredit: false,
              avoidType: AccountType.equity,
            ),
          ),
          secondary: pickTop(
            lines,
            (_LineView a, _LineView b) => descByAmountAndName(
              a,
              b,
              preferCredit: true,
              preferType: AccountType.equity,
            ),
          ),
        );
    }
  }
}

class _LineView {
  const _LineView({
    required this.accountId,
    required this.debitPaisa,
    required this.creditPaisa,
    required this.accountName,
    required this.accountType,
  });

  final String accountId;
  final int debitPaisa;
  final int creditPaisa;
  final String accountName;
  final AccountType? accountType;
}

/// Provides the active [TransactionsRepository].
final Provider<TransactionsRepository> transactionsRepositoryProvider =
    Provider<TransactionsRepository>(
  (Ref ref) =>
      SupabaseTransactionsRepository(ref.watch(supabaseClientProvider)),
);

/// Manages filter state (`yearMonth`, `txKind`, `memberId`, `searchQuery`) for
/// the Transactions ledger screen.
class TransactionFilterNotifier extends Notifier<TransactionFilter> {
  static final RegExp _yearMonthRegex = RegExp(r'^\d{4}-(0[1-9]|1[0-2])$');

  @override
  TransactionFilter build() {
    final String initialMonth = ref.read(selectedYearMonthProvider);
    ref.listen<String>(selectedYearMonthProvider, (String? _, String next) {
      if (state.yearMonth != next) {
        state = state.copyWith(yearMonth: next);
      }
    });
    return TransactionFilter(yearMonth: initialMonth);
  }

  void setYearMonth(String yearMonth) {
    final String trimmed = yearMonth.trim();
    if (_yearMonthRegex.hasMatch(trimmed)) {
      state = state.copyWith(yearMonth: trimmed);
    }
  }

  void previousMonth() => _shiftMonths(-1);

  void nextMonth() => _shiftMonths(1);

  void setTxKind(TxKind? txKind) {
    state = txKind == null
        ? state.copyWith(clearTxKind: true)
        : state.copyWith(txKind: txKind);
  }

  void setMemberId(String? memberId) {
    state = (memberId == null || memberId.isEmpty)
        ? state.copyWith(clearMemberId: true)
        : state.copyWith(memberId: memberId);
  }

  void setAccountId(String? accountId) {
    state = (accountId == null || accountId.isEmpty)
        ? state.copyWith(clearAccountId: true)
        : state.copyWith(accountId: accountId);
  }

  void setSearchQuery(String query) {
    state = state.copyWith(searchQuery: query);
  }

  void _shiftMonths(int delta) {
    final List<String> parts = state.yearMonth.split('-');
    final DateTime now = DateTime.now();
    final int year = int.tryParse(parts.first) ?? now.year;
    final int month = int.tryParse(parts.last) ?? now.month;
    final DateTime shifted = DateTime(year, month + delta, 1);
    final String formatted =
        '${shifted.year.toString().padLeft(4, '0')}-${shifted.month.toString().padLeft(2, '0')}';
    state = state.copyWith(yearMonth: formatted);
  }
}

/// Active filter state for [transactionsListProvider].
final NotifierProvider<TransactionFilterNotifier, TransactionFilter>
    transactionFilterProvider =
    NotifierProvider<TransactionFilterNotifier, TransactionFilter>(
  TransactionFilterNotifier.new,
);

/// Fetches accounts (with live balances), members, and latest locked month end.
final FutureProvider<FamilyLedgerMetadata> familyLedgerMetadataProvider =
    FutureProvider<FamilyLedgerMetadata>(
  (Ref ref) async {
    final ActiveFamilyContext? membership =
        await ref.watch(currentMembershipProvider.future);
    if (membership == null) {
      throw StateError('NO_ACTIVE_FAMILY');
    }
    final TransactionsRepository repository =
        ref.watch(transactionsRepositoryProvider);
    // Last known accounts and members, so the entry form works offline.
    return ref.read(storedCopiesProvider).load<FamilyLedgerMetadata>(
      ref,
      'cached_ledger_metadata_${membership.family.id}',
      fetch: () => repository.fetchLedgerMetadata(membership.family.id),
      encode: (FamilyLedgerMetadata m) => <String, dynamic>{
        'accounts': m.accounts.map((FamilyAccount a) => a.toJson()).toList(),
        'members': m.members.map((FamilyMember x) => x.toJson()).toList(),
        'max_locked_month_end': m.maxLockedMonthEnd?.toIso8601String(),
      },
      decode: (Object? d) {
        final Map<dynamic, dynamic> c = d! as Map<dynamic, dynamic>;
        final String? locked = c['max_locked_month_end'] as String?;
        return FamilyLedgerMetadata(
          accounts: ((c['accounts'] as List<dynamic>?) ?? const <dynamic>[])
              .map((dynamic a) => FamilyAccount.fromJson(Map<String, dynamic>.from(a as Map)))
              .toList(),
          members: ((c['members'] as List<dynamic>?) ?? const <dynamic>[])
              .map((dynamic m) => FamilyMember.fromJson(Map<String, dynamic>.from(m as Map)))
              .toList(),
          maxLockedMonthEnd: locked == null ? null : DateTime.tryParse(locked),
        );
      },
    );
  },
  retry: (int _, Object _) => null,
);

bool _matchesSearch(JournalEntrySummary e, String search) =>
    e.description.toLowerCase().contains(search) ||
    e.primaryAccountName.toLowerCase().contains(search) ||
    e.secondaryAccountName.toLowerCase().contains(search) ||
    e.attributedMemberName.toLowerCase().contains(search) ||
    e.feeAccountName.toLowerCase().contains(search) ||
    e.fundingSplits.any(
      (FundingSplitDetail s) => s.accountName.toLowerCase().contains(search),
    );

/// One month's entries. The whole month is kept on the phone; without a
/// connection the type, member and search filters are applied to that copy.
/// An account filter needs the server (it works out the account's own change).
Future<List<JournalEntrySummary>> loadTransactions(
  Ref ref,
  TransactionsRepository repository,
  String familyId,
  TransactionFilter filter,
) async {
  final StoredCopies copies = ref.read(storedCopiesProvider);
  final String key = 'copy_entries_${familyId}_${filter.yearMonth}';
  if (filter == TransactionFilter(yearMonth: filter.yearMonth)) {
    return copies.loadList<JournalEntrySummary>(
      ref,
      key,
      fetch: () => repository.listTransactions(familyId, filter),
      encode: (JournalEntrySummary e) => e.toJson(),
      decode: JournalEntrySummary.fromJson,
    );
  }
  try {
    return await repository
        .listTransactions(familyId, filter)
        .timeout(StoredCopies.laterWait);
  } catch (e) {
    if (!isOfflineError(e) || (filter.accountId ?? '').isNotEmpty) {
      rethrow;
    }
    final List<JournalEntrySummary>? month = copies.peekList(
      key,
      JournalEntrySummary.fromJson,
    );
    if (month == null) {
      rethrow;
    }
    final String search = filter.searchQuery.trim().toLowerCase();
    return month
        .where(
          (JournalEntrySummary e) =>
              (filter.txKind == null || e.txKind == filter.txKind) &&
              ((filter.memberId ?? '').isEmpty ||
                  e.attributedMemberId == filter.memberId) &&
              (search.isEmpty || _matchesSearch(e, search)),
        )
        .toList();
  }
}

/// Fetches filtered `POSTED` ledger entries for the active family.
final FutureProvider<List<JournalEntrySummary>> transactionsListProvider =
    FutureProvider<List<JournalEntrySummary>>(
  (Ref ref) async {
    final ActiveFamilyContext? membership =
        await ref.watch(currentMembershipProvider.future);
    if (membership == null) {
      throw StateError('NO_ACTIVE_FAMILY');
    }
    final TransactionFilter filter = ref.watch(transactionFilterProvider);
    final TransactionsRepository repository =
        ref.watch(transactionsRepositoryProvider);
    return loadTransactions(ref, repository, membership.family.id, filter);
  },
  retry: (int _, Object _) => null,
);

/// Usage count metadata for a category account returned by `get_frequent_categories`.
@immutable
class CategoryUsageStat {
  const CategoryUsageStat({
    required this.accountId,
    required this.usageCount,
  });

  factory CategoryUsageStat.fromJson(Map<String, dynamic> json) {
    final dynamic rawCount = json['usage_count'];
    final int count = rawCount is int
        ? rawCount
        : (rawCount is num
            ? rawCount.toInt()
            : int.tryParse(rawCount?.toString() ?? '') ?? 0);
    return CategoryUsageStat(
      accountId: (json['account_id'] as String?) ?? '',
      usageCount: count,
    );
  }

  final String accountId;
  final int usageCount;
}

/// Fetches most-frequently used expense/income categories from transaction history.
abstract class FrequentCategoriesRepository {
  Future<List<CategoryUsageStat>> fetchFrequentCategories({
    required String familyId,
    required TxKind txKind,
    int limit = 12,
  });
}

class SupabaseFrequentCategoriesRepository
    implements FrequentCategoriesRepository {
  SupabaseFrequentCategoriesRepository(this._client);

  final SupabaseClient? _client;

  @override
  Future<List<CategoryUsageStat>> fetchFrequentCategories({
    required String familyId,
    required TxKind txKind,
    int limit = 12,
  }) async {
    final SupabaseClient? client = _client;
    if (client == null) {
      return const <CategoryUsageStat>[];
    }
    try {
      final dynamic raw = await client.rpc(
        'get_frequent_categories',
        params: <String, dynamic>{
          'p_family_id': familyId,
          'p_tx_kind': txKind.dbValue,
          'p_limit': limit,
        },
      );
      if (raw is! List) {
        return const <CategoryUsageStat>[];
      }
      return raw
          .whereType<Map>()
          .map(
            (Map row) => CategoryUsageStat.fromJson(
              Map<String, dynamic>.from(row),
            ),
          )
          .where((CategoryUsageStat s) => s.accountId.isNotEmpty)
          .toList(growable: false);
    } catch (_) {
      return const <CategoryUsageStat>[];
    }
  }
}

class DemoFrequentCategoriesRepository implements FrequentCategoriesRepository {
  DemoFrequentCategoriesRepository(this._store);

  final DemoLedgerStore _store;

  @override
  Future<List<CategoryUsageStat>> fetchFrequentCategories({
    required String familyId,
    required TxKind txKind,
    int limit = 12,
  }) async {
    return _store.getFrequentCategories(txKind: txKind, limit: limit);
  }
}

final Provider<FrequentCategoriesRepository>
    frequentCategoriesRepositoryProvider =
    Provider<FrequentCategoriesRepository>(
  (Ref ref) => SupabaseFrequentCategoriesRepository(
    ref.watch(supabaseClientProvider),
  ),
);

/// Top frequently used categories for [TxKind.expense] or [TxKind.income].
final frequentCategoriesProvider =
    FutureProvider.family<List<CategoryUsageStat>, TxKind>((
  Ref ref,
  TxKind txKind,
) async {
  final ActiveFamilyContext? membership =
      await ref.watch(currentMembershipProvider.future);
  if (membership == null) {
    return const <CategoryUsageStat>[];
  }
  return ref.watch(frequentCategoriesRepositoryProvider).fetchFrequentCategories(
        familyId: membership.family.id,
        txKind: txKind,
      );
}, retry: (int _, Object _) => null);
