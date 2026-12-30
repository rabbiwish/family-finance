import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/models/accounting_models.dart';
import '../../core/network/offline_error.dart';
import '../../core/supabase/supabase_client_provider.dart';
import '../dashboard/dashboard_provider.dart';
import '../reports/reports_repository.dart';
import '../transactions/transactions_repository.dart';

export '../../core/network/offline_error.dart';

const String _kQueueKey = 'offline_tx_queue';

Map<String, dynamic> postRequestToJson(PostTransactionRequest r) => <String, dynamic>{
      'family_id': r.familyId,
      'client_tx_id': r.clientTxId,
      'entry_date': formatSqlDate(r.entryDate),
      'tx_kind': r.txKind.dbValue,
      'amount_paisa': r.amountPaisa,
      'from_account_id': r.fromAccountId,
      'to_account_id': r.toAccountId,
      'description': r.description,
      'interest_paisa': r.interestPaisa,
      'interest_expense_account_id': r.interestExpenseAccountId,
      'attributed_member_id': r.attributedMemberId,
      'funding_splits':
          r.fundingSplits?.map((FundingSplitInput s) => s.toJson()).toList(),
      'fee_paisa': r.feePaisa,
      'fee_expense_account_id': r.feeExpenseAccountId,
    };

PostTransactionRequest postRequestFromJson(Map<String, dynamic> j) {
  final DateTime d = DateTime.parse(j['entry_date'] as String);
  final List<dynamic>? splits = j['funding_splits'] as List<dynamic>?;
  return PostTransactionRequest(
    familyId: j['family_id'] as String,
    clientTxId: j['client_tx_id'] as String,
    entryDate: DateTime(d.year, d.month, d.day),
    txKind: TxKind.fromDb(j['tx_kind'] as String),
    amountPaisa: (j['amount_paisa'] as num).toInt(),
    fromAccountId: j['from_account_id'] as String,
    toAccountId: j['to_account_id'] as String,
    description: (j['description'] as String?) ?? '',
    interestPaisa: (j['interest_paisa'] as num?)?.toInt() ?? 0,
    interestExpenseAccountId: j['interest_expense_account_id'] as String?,
    attributedMemberId: j['attributed_member_id'] as String?,
    fundingSplits: splits
        ?.map(
          (dynamic s) => FundingSplitInput(
            accountId: (s as Map)['account_id'] as String,
            amountPaisa: (s['amount_paisa'] as num).toInt(),
          ),
        )
        .toList(),
    feePaisa: (j['fee_paisa'] as num?)?.toInt() ?? 0,
    feeExpenseAccountId: j['fee_expense_account_id'] as String?,
  );
}

/// One entry waiting to be posted. Labels are kept for display only.
@immutable
class QueuedEntry {
  const QueuedEntry({
    required this.request,
    required this.title,
    required this.queuedAt,
    this.error,
  });

  factory QueuedEntry.fromJson(Map<String, dynamic> j) => QueuedEntry(
        request: postRequestFromJson(Map<String, dynamic>.from(j['request'] as Map)),
        title: (j['title'] as String?) ?? '',
        queuedAt: DateTime.parse(j['queued_at'] as String),
        error: j['error'] as String?,
      );

  final PostTransactionRequest request;
  final String title;
  final DateTime queuedAt;

  /// Server refusal (e.g. month locked); such items wait for the user.
  final String? error;

  String get id => request.clientTxId;

  QueuedEntry withError(String? e) =>
      QueuedEntry(request: request, title: title, queuedAt: queuedAt, error: e);

  Map<String, dynamic> toJson() => <String, dynamic>{
        'request': postRequestToJson(request),
        'title': title,
        'queued_at': queuedAt.toIso8601String(),
        if (error != null) 'error': error,
      };
}

/// Entries made without a connection, posted in order once it is back.
/// Each keeps its client_tx_id, so a retry after a lost reply never posts twice
/// (the server treats a repeated client_tx_id as the same entry).
class OfflineQueueNotifier extends Notifier<List<QueuedEntry>> {
  bool _syncing = false;

  @override
  List<QueuedEntry> build() {
    final Map<String, dynamic>? raw =
        ref.watch(localCacheServiceProvider).readJson(_kQueueKey);
    final List<dynamic> items = (raw?['items'] as List<dynamic>?) ?? const <dynamic>[];
    final List<QueuedEntry> out = <QueuedEntry>[];
    for (final dynamic i in items) {
      try {
        out.add(QueuedEntry.fromJson(Map<String, dynamic>.from(i as Map)));
      } catch (_) {
        // Skip a corrupt item rather than losing the whole queue.
      }
    }
    return out;
  }

  Future<void> _save(List<QueuedEntry> items) async {
    state = items;
    await ref.read(localCacheServiceProvider).saveJson(
      _kQueueKey,
      <String, dynamic>{'items': items.map((QueuedEntry e) => e.toJson()).toList()},
    );
  }

  Future<void> enqueue(PostTransactionRequest request, {required String title}) =>
      _save(<QueuedEntry>[
        ...state.where((QueuedEntry e) => e.id != request.clientTxId),
        QueuedEntry(request: request, title: title, queuedAt: DateTime.now()),
      ]);

  Future<void> remove(String clientTxId) =>
      _save(state.where((QueuedEntry e) => e.id != clientTxId).toList());

  /// Posts waiting entries in order. Stops at the first connection error;
  /// a server refusal is kept on the item and the rest continue.
  /// Returns how many were posted.
  Future<int> syncNow({bool retryFailed = false}) async {
    if (_syncing || state.isEmpty) {
      return 0;
    }
    _syncing = true;
    int posted = 0;
    try {
      final TransactionsRepository repo = ref.read(transactionsRepositoryProvider);
      for (final QueuedEntry e in List<QueuedEntry>.of(state)) {
        if (e.error != null && !retryFailed) {
          continue;
        }
        try {
          await repo
              .postTransaction(e.request)
              .timeout(const Duration(seconds: 20));
          posted++;
          await _save(state.where((QueuedEntry x) => x.id != e.id).toList());
        } catch (err) {
          if (isOfflineError(err)) {
            break;
          }
          final String msg = err is PostgrestException ? err.message : err.toString();
          await _save(
            state.map((QueuedEntry x) => x.id == e.id ? x.withError(msg) : x).toList(),
          );
        }
      }
    } finally {
      _syncing = false;
    }
    if (posted > 0) {
      ref.invalidate(dashboardSummaryProvider);
      ref.invalidate(transactionsListProvider);
      ref.invalidate(familyLedgerMetadataProvider);
      ref.invalidate(monthlyReportProvider);
      ref.invalidate(periodReportProvider);
    }
    return posted;
  }
}

final NotifierProvider<OfflineQueueNotifier, List<QueuedEntry>> offlineQueueProvider =
    NotifierProvider<OfflineQueueNotifier, List<QueuedEntry>>(OfflineQueueNotifier.new);
