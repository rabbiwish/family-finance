import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import '../../core/supabase/supabase_client_provider.dart';
import '../dashboard/dashboard_provider.dart';
import '../onboarding/onboarding_repository.dart';
import '../transactions/transactions_repository.dart';
import 'sms_automation_models.dart';

abstract class SmsAutomationRepository {
  Future<SmsWebhookConfig> getOrCreateToken(
    String familyId, {
    bool regenerate = false,
  });

  Future<void> setAutoPost(String familyId, bool autoPost);

  Future<List<PendingSmsEntry>> listPending(String familyId);

  Future<void> dismissEntry(String entryId);

  Future<void> markApproved(String entryId, String journalEntryId);

  /// Hints per [MessageReviewItem.key]; empty when they cannot be loaded.
  Future<Map<String, MessageHint>> reviewMessages(
    String familyId,
    List<MessageReviewItem> items,
  );

  Future<Map<String, dynamic>> sendTestSms({
    required String webhookUrl,
    required String sender,
    required String message,
  });
}

class SupabaseSmsAutomationRepository implements SmsAutomationRepository {
  SupabaseSmsAutomationRepository(this._client);

  final SupabaseClient? _client;

  SupabaseClient _require() {
    final SupabaseClient? c = _client;
    if (c == null) throw StateError('SUPABASE_NOT_CONFIGURED');
    return c;
  }

  @override
  Future<SmsWebhookConfig> getOrCreateToken(
    String familyId, {
    bool regenerate = false,
  }) async {
    final dynamic raw = await _require().rpc(
      'get_or_create_sms_webhook_token',
      params: <String, dynamic>{
        'p_family_id': familyId,
        'p_regenerate': regenerate,
      },
    );
    return SmsWebhookConfig.fromJson(Map<String, dynamic>.from(raw as Map));
  }

  @override
  Future<void> setAutoPost(String familyId, bool autoPost) async {
    await _require().rpc(
      'set_sms_webhook_auto_post',
      params: <String, dynamic>{
        'p_family_id': familyId,
        'p_auto_post': autoPost,
      },
    );
  }

  @override
  Future<List<PendingSmsEntry>> listPending(String familyId) async {
    final SupabaseClient? c = _client;
    if (c == null) return const <PendingSmsEntry>[];
    try {
      final List<dynamic> rows = await c
          .from('pending_sms_entries')
          .select()
          .eq('family_id', familyId)
          .eq('status', 'PENDING')
          .order('created_at', ascending: false)
          .limit(30);
      return rows
          .whereType<Map<dynamic, dynamic>>()
          .map(
            (Map<dynamic, dynamic> r) =>
                PendingSmsEntry.fromJson(Map<String, dynamic>.from(r)),
          )
          .toList(growable: false);
    } catch (_) {
      return const <PendingSmsEntry>[];
    }
  }

  @override
  Future<void> dismissEntry(String entryId) async {
    await _require()
        .from('pending_sms_entries')
        .update(<String, dynamic>{'status': 'DISMISSED'})
        .eq('id', entryId);
  }

  @override
  Future<void> markApproved(String entryId, String journalEntryId) async {
    await _require().from('pending_sms_entries').update(<String, dynamic>{
      'status': 'APPROVED',
      'journal_entry_id': journalEntryId,
    }).eq('id', entryId);
  }

  @override
  Future<Map<String, MessageHint>> reviewMessages(
    String familyId,
    List<MessageReviewItem> items,
  ) async {
    final SupabaseClient? c = _client;
    if (c == null || items.isEmpty) return const <String, MessageHint>{};
    try {
      final dynamic raw = await c.rpc(
        'review_messages',
        params: <String, dynamic>{
          'p_family_id': familyId,
          'p_items': items
              .take(60)
              .map((MessageReviewItem i) => i.toJson())
              .toList(),
        },
      );
      return <String, MessageHint>{
        for (final Map<dynamic, dynamic> r
            in (raw as List<dynamic>).whereType<Map<dynamic, dynamic>>())
          r['key'] as String: MessageHint.fromJson(
            Map<String, dynamic>.from(r),
          ),
      };
    } catch (_) {
      // Hints are a bonus: the inbox works without them.
      return const <String, MessageHint>{};
    }
  }

  @override
  Future<Map<String, dynamic>> sendTestSms({
    required String webhookUrl,
    required String sender,
    required String message,
  }) async {
    final Uri uri = Uri.parse(webhookUrl);
    final String token = uri.queryParameters['t'] ?? '';
    final FunctionResponse res = await _require().functions.invoke(
      'iphone-sms-webhook',
      queryParameters: <String, String>{'t': token},
      body: <String, dynamic>{
        'token': token,
        'sender': sender,
        'message': message,
      },
    );
    final dynamic data = res.data;
    if (data is Map) {
      return Map<String, dynamic>.from(data);
    }
    return <String, dynamic>{'status': 'ok', 'code': res.status};
  }
}

final Provider<SmsAutomationRepository> smsAutomationRepositoryProvider =
    Provider<SmsAutomationRepository>(
  (Ref ref) =>
      SupabaseSmsAutomationRepository(ref.watch(supabaseClientProvider)),
);

final FutureProvider<SmsWebhookConfig?> smsWebhookConfigProvider =
    FutureProvider<SmsWebhookConfig?>(
  (Ref ref) async {
    final ActiveFamilyContext? membership =
        await ref.watch(currentMembershipProvider.future);
    if (membership == null) return null;
    try {
      return await ref
          .watch(smsAutomationRepositoryProvider)
          .getOrCreateToken(membership.family.id);
    } catch (_) {
      return null;
    }
  },
  retry: (int _, Object _) => null,
);

final FutureProvider<List<PendingSmsEntry>> pendingCloudSmsProvider =
    FutureProvider<List<PendingSmsEntry>>(
  (Ref ref) async {
    final ActiveFamilyContext? membership =
        await ref.watch(currentMembershipProvider.future);
    if (membership == null) return const <PendingSmsEntry>[];
    return ref
        .watch(smsAutomationRepositoryProvider)
        .listPending(membership.family.id);
  },
  retry: (int _, Object _) => null,
);

/// Shop category and possible duplicates for the waiting cloud messages.
final FutureProvider<Map<String, MessageHint>> pendingCloudSmsHintsProvider =
    FutureProvider<Map<String, MessageHint>>(
  (Ref ref) async {
    final ActiveFamilyContext? membership =
        await ref.watch(currentMembershipProvider.future);
    final List<PendingSmsEntry> pending =
        await ref.watch(pendingCloudSmsProvider.future);
    if (membership == null || pending.isEmpty) {
      return const <String, MessageHint>{};
    }
    return ref.watch(smsAutomationRepositoryProvider).reviewMessages(
      membership.family.id,
      <MessageReviewItem>[
        for (final PendingSmsEntry e in pending)
          MessageReviewItem(
            key: e.id,
            messageId: e.id,
            txKind: e.txKind,
            amountPaisa: e.amountPaisa,
            entryDate: e.entryDate,
            merchant: e.merchant,
          ),
      ],
    );
  },
  retry: (int _, Object _) => null,
);

/// Approves a [PendingSmsEntry] and posts it to the double-entry ledger.
Future<void> approvePendingCloudSms(
  WidgetRef ref, {
  required PendingSmsEntry entry,
  required ActiveFamilyContext membership,
  required String fromAccountId,
  required String toAccountId,
}) async {
  final String postedId = await ref
      .read(transactionsRepositoryProvider)
      .postTransaction(
        PostTransactionRequest(
          familyId: membership.family.id,
          clientTxId: const Uuid().v4(),
          entryDate: entry.entryDate,
          txKind: entry.txKind,
          amountPaisa: entry.amountPaisa,
          fromAccountId: fromAccountId,
          toAccountId: toAccountId,
          description: entry.description,
          attributedMemberId: membership.member.id,
        ),
      );
  await ref
      .read(smsAutomationRepositoryProvider)
      .markApproved(entry.id, postedId);
  ref.invalidate(pendingCloudSmsProvider);
  ref.invalidate(familyLedgerMetadataProvider);
  ref.invalidate(transactionsListProvider);
  ref.invalidate(dashboardSummaryProvider);
}
