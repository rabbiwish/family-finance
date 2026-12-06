import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/supabase/supabase_client_provider.dart';

/// Leave or delete the signed-in user's family.
abstract class FamilyMembershipRepository {
  /// Deactivates the caller's membership. A Head with other active members
  /// gets `HEAD_HAS_MEMBERS`; a sole Head deletes the (empty) family.
  Future<void> leaveFamily(String familyId);

  /// Head-only: permanently erases the family and all of its data.
  Future<void> deleteFamily(String familyId);
}

class SupabaseFamilyMembershipRepository implements FamilyMembershipRepository {
  SupabaseFamilyMembershipRepository(this._client);

  final SupabaseClient? _client;

  SupabaseClient _requireClient() {
    final SupabaseClient? client = _client;
    if (client == null) {
      throw StateError('SUPABASE_NOT_CONFIGURED');
    }
    return client;
  }

  @override
  Future<void> leaveFamily(String familyId) async {
    await _requireClient().rpc(
      'leave_family',
      params: <String, dynamic>{'p_family_id': familyId},
    );
  }

  @override
  Future<void> deleteFamily(String familyId) async {
    await _requireClient().rpc(
      'delete_family',
      params: <String, dynamic>{'p_family_id': familyId},
    );
  }
}

final Provider<FamilyMembershipRepository> familyMembershipRepositoryProvider =
    Provider<FamilyMembershipRepository>(
  (Ref ref) =>
      SupabaseFamilyMembershipRepository(ref.watch(supabaseClientProvider)),
);
