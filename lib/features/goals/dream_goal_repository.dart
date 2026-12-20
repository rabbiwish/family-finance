import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import '../../core/supabase/supabase_client_provider.dart';
import '../dashboard/dashboard_provider.dart';
import '../onboarding/onboarding_repository.dart';
import '../transactions/transactions_repository.dart';
import 'dream_goal_models.dart';

/// Repository for family [DreamGoal] items and contributions.
abstract class DreamGoalRepository {
  Future<List<DreamGoal>> listGoals(String familyId);

  Future<List<DreamGoalContribution>> listContributions(String goalId);

  Future<String> saveGoal({
    required String familyId,
    String? goalId,
    required String title,
    required String emoji,
    required String colorHex,
    required int targetPaisa,
    required int savedPaisa,
    DateTime? targetDate,
    String? linkedAccountId,
    String note = '',
    String? createdByMemberId,
  });

  Future<void> contribute({
    required String goalId,
    required int amountPaisa,
    DateTime? contributedOn,
    String note = '',
    String? fromAccountId,
  });

  Future<void> deleteGoal(String goalId);
}

class SupabaseDreamGoalRepository implements DreamGoalRepository {
  SupabaseDreamGoalRepository(this._client);

  final SupabaseClient? _client;

  SupabaseClient _require() {
    final SupabaseClient? c = _client;
    if (c == null) {
      throw StateError('SUPABASE_NOT_CONFIGURED');
    }
    return c;
  }

  @override
  Future<List<DreamGoal>> listGoals(String familyId) async {
    final SupabaseClient? c = _client;
    if (c == null) return const <DreamGoal>[];
    try {
      final List<dynamic> rows = await c
          .from('dream_goals')
          .select()
          .eq('family_id', familyId)
          .eq('is_archived', false)
          .order('created_at', ascending: false);
      return rows
          .whereType<Map<dynamic, dynamic>>()
          .map((Map<dynamic, dynamic> r) =>
              DreamGoal.fromJson(Map<String, dynamic>.from(r)))
          .toList(growable: false);
    } catch (_) {
      return const <DreamGoal>[];
    }
  }

  @override
  Future<List<DreamGoalContribution>> listContributions(String goalId) async {
    final SupabaseClient? c = _client;
    if (c == null) return const <DreamGoalContribution>[];
    try {
      final List<dynamic> rows = await c
          .from('dream_goal_contributions')
          .select()
          .eq('goal_id', goalId)
          .order('contributed_on', ascending: false)
          .order('created_at', ascending: false)
          .limit(30);
      return rows
          .whereType<Map<dynamic, dynamic>>()
          .map((Map<dynamic, dynamic> r) =>
              DreamGoalContribution.fromJson(Map<String, dynamic>.from(r)))
          .toList(growable: false);
    } catch (_) {
      return const <DreamGoalContribution>[];
    }
  }

  @override
  Future<String> saveGoal({
    required String familyId,
    String? goalId,
    required String title,
    required String emoji,
    required String colorHex,
    required int targetPaisa,
    required int savedPaisa,
    DateTime? targetDate,
    String? linkedAccountId,
    String note = '',
    String? createdByMemberId,
  }) async {
    final Map<String, dynamic> payload = <String, dynamic>{
      'family_id': familyId,
      'title': title.trim(),
      'emoji': emoji.trim().isEmpty ? '🌟' : emoji.trim(),
      'color_hex': colorHex,
      'target_paisa': targetPaisa,
      'saved_paisa': savedPaisa < 0 ? 0 : savedPaisa,
      'target_date': targetDate != null ? formatSqlDate(targetDate) : null,
      'linked_account_id': linkedAccountId,
      'note': note.trim(),
      'updated_at': DateTime.now().toUtc().toIso8601String(),
    };

    if (goalId == null || goalId.isEmpty) {
      payload['created_by_member_id'] = createdByMemberId;
      final Map<String, dynamic> inserted = await _require()
          .from('dream_goals')
          .insert(payload)
          .select('id')
          .single();
      return inserted['id'].toString();
    } else {
      await _require()
          .from('dream_goals')
          .update(payload)
          .eq('id', goalId)
          .eq('family_id', familyId);
      return goalId;
    }
  }

  @override
  Future<void> contribute({
    required String goalId,
    required int amountPaisa,
    DateTime? contributedOn,
    String note = '',
    String? fromAccountId,
  }) async {
    await _require().rpc(
      'contribute_dream_goal',
      params: <String, dynamic>{
        'p_goal_id': goalId,
        'p_amount_paisa': amountPaisa,
        'p_contributed_on': formatSqlDate(contributedOn ?? DateTime.now()),
        'p_note': note.trim(),
        'p_from_account_id': fromAccountId,
        'p_client_tx_id': const Uuid().v4(),
      },
    );
  }

  @override
  Future<void> deleteGoal(String goalId) async {
    await _require()
        .from('dream_goals')
        .update(<String, dynamic>{'is_archived': true})
        .eq('id', goalId);
  }
}

final Provider<DreamGoalRepository> dreamGoalRepositoryProvider =
    Provider<DreamGoalRepository>(
  (Ref ref) => SupabaseDreamGoalRepository(ref.watch(supabaseClientProvider)),
);

final FutureProvider<List<DreamGoal>> dreamGoalsProvider =
    FutureProvider<List<DreamGoal>>(
  (Ref ref) async {
    final ActiveFamilyContext? membership =
        await ref.watch(currentMembershipProvider.future);
    if (membership == null) return const <DreamGoal>[];
    return ref.watch(dreamGoalRepositoryProvider).listGoals(
          membership.family.id,
        );
  },
  retry: (int _, Object _) => null,
);

final dreamGoalContributionsProvider =
    FutureProvider.family<List<DreamGoalContribution>, String>(
  (Ref ref, String goalId) =>
      ref.watch(dreamGoalRepositoryProvider).listContributions(goalId),
  retry: (int _, Object _) => null,
);

void invalidateAfterGoalMutation(WidgetRef ref, {String? goalId}) {
  ref.invalidate(dreamGoalsProvider);
  if (goalId != null) {
    ref.invalidate(dreamGoalContributionsProvider(goalId));
  }
  ref.invalidate(familyLedgerMetadataProvider);
  ref.invalidate(transactionsListProvider);
  ref.invalidate(dashboardSummaryProvider);
}
