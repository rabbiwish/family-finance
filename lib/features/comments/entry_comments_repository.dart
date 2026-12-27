import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/supabase/supabase_client_provider.dart';
import '../onboarding/onboarding_repository.dart';
import '../transactions/transactions_repository.dart';

/// One comment a family member wrote under a transaction.
class EntryComment {
  const EntryComment({
    required this.id,
    required this.entryId,
    required this.authorMemberId,
    required this.body,
    required this.createdAt,
  });

  factory EntryComment.fromJson(Map<String, dynamic> json) => EntryComment(
    id: json['id'] as String,
    entryId: json['entry_id'] as String,
    authorMemberId: json['author_member_id'] as String,
    body: (json['body'] as String?) ?? '',
    createdAt: DateTime.parse(json['created_at'] as String).toLocal(),
  );

  final String id;
  final String entryId;
  final String authorMemberId;
  final String body;
  final DateTime createdAt;
}

/// The longest comment the server accepts.
const int kMaxCommentLength = 500;

abstract class EntryCommentsRepository {
  Future<List<EntryComment>> list(String entryId);

  /// Number of comments per entry id, for the marks in the list.
  Future<Map<String, int>> counts(String familyId);

  /// [commentId] is made by the caller so a retry never posts twice.
  Future<void> add({
    required String commentId,
    required String entryId,
    required String authorMemberId,
    required String body,
  });

  Future<void> delete(String commentId);

  /// The entry [entryId] has become after edits; `null` when it was removed.
  Future<({String id, DateTime entryDate})?> locate(String entryId);
}

class SupabaseEntryCommentsRepository implements EntryCommentsRepository {
  SupabaseEntryCommentsRepository(this._client);

  final SupabaseClient? _client;

  SupabaseClient _require() {
    final SupabaseClient? c = _client;
    if (c == null) {
      throw StateError('SUPABASE_NOT_CONFIGURED');
    }
    return c;
  }

  @override
  Future<List<EntryComment>> list(String entryId) async {
    final SupabaseClient? c = _client;
    if (c == null) {
      return const <EntryComment>[];
    }
    final List<Map<String, dynamic>> rows = await c
        .from('entry_comments')
        .select('id, entry_id, author_member_id, body, created_at')
        .eq('entry_id', entryId)
        .order('created_at', ascending: true);
    return rows.map(EntryComment.fromJson).toList();
  }

  @override
  Future<Map<String, int>> counts(String familyId) async {
    final SupabaseClient? c = _client;
    if (c == null) {
      return const <String, int>{};
    }
    final List<Map<String, dynamic>> rows = await c
        .from('entry_comments')
        .select('entry_id')
        .eq('family_id', familyId)
        .order('created_at', ascending: false)
        .limit(1000);
    final Map<String, int> out = <String, int>{};
    for (final Map<String, dynamic> r in rows) {
      final String id = r['entry_id'] as String;
      out[id] = (out[id] ?? 0) + 1;
    }
    return out;
  }

  @override
  Future<void> add({
    required String commentId,
    required String entryId,
    required String authorMemberId,
    required String body,
  }) async {
    await _require().rpc(
      'add_entry_comment',
      params: <String, dynamic>{
        'p_comment_id': commentId,
        'p_entry_id': entryId,
        'p_body': body,
      },
    );
  }

  @override
  Future<void> delete(String commentId) async {
    await _require().rpc(
      'delete_entry_comment',
      params: <String, dynamic>{'p_comment_id': commentId},
    );
  }

  @override
  Future<({String id, DateTime entryDate})?> locate(String entryId) async {
    final dynamic raw = await _require().rpc(
      'locate_entry',
      params: <String, dynamic>{'p_entry_id': entryId},
    );
    if (raw is! Map) {
      return null;
    }
    return (
      id: raw['id'] as String,
      entryDate: DateTime.parse(raw['entry_date'] as String),
    );
  }
}

/// In-memory version for the offline demo build and widget tests.
class InMemoryEntryCommentsRepository implements EntryCommentsRepository {
  InMemoryEntryCommentsRepository({List<EntryComment>? seed})
    : _items = <EntryComment>[...?seed];

  final List<EntryComment> _items;

  @override
  Future<List<EntryComment>> list(String entryId) async =>
      _items.where((EntryComment c) => c.entryId == entryId).toList();

  @override
  Future<Map<String, int>> counts(String familyId) async {
    final Map<String, int> out = <String, int>{};
    for (final EntryComment c in _items) {
      out[c.entryId] = (out[c.entryId] ?? 0) + 1;
    }
    return out;
  }

  @override
  Future<void> add({
    required String commentId,
    required String entryId,
    required String authorMemberId,
    required String body,
  }) async {
    if (_items.any((EntryComment c) => c.id == commentId)) {
      return;
    }
    _items.add(
      EntryComment(
        id: commentId,
        entryId: entryId,
        authorMemberId: authorMemberId,
        body: body.trim(),
        createdAt: DateTime.now(),
      ),
    );
  }

  @override
  Future<void> delete(String commentId) async {
    _items.removeWhere((EntryComment c) => c.id == commentId);
  }

  @override
  Future<({String id, DateTime entryDate})?> locate(String entryId) async =>
      (id: entryId, entryDate: DateTime.now());
}

final Provider<EntryCommentsRepository> entryCommentsRepositoryProvider =
    Provider<EntryCommentsRepository>(
      (Ref ref) =>
          SupabaseEntryCommentsRepository(ref.watch(supabaseClientProvider)),
    );

/// Comments of one entry, loaded fresh each time its details open.
final entryCommentsProvider = FutureProvider.autoDispose
    .family<List<EntryComment>, String>(
      (Ref ref, String entryId) =>
          ref.watch(entryCommentsRepositoryProvider).list(entryId),
      retry: (int _, Object _) => null,
    );

/// Comment marks for the transactions list. Reloads with the list because an
/// edited entry gets a new id. Never fails: the marks are only a hint.
final FutureProvider<Map<String, int>> entryCommentCountsProvider =
    FutureProvider<Map<String, int>>((Ref ref) async {
      ref.watch(transactionsListProvider);
      final ActiveFamilyContext? membership = await ref.watch(
        currentMembershipProvider.future,
      );
      if (membership == null) {
        return const <String, int>{};
      }
      try {
        return await ref
            .watch(entryCommentsRepositoryProvider)
            .counts(membership.family.id);
      } catch (_) {
        return const <String, int>{};
      }
    }, retry: (int _, Object _) => null);
