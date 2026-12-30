import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/cache/local_cache_service.dart';
import '../../core/cache/stored_copies.dart';
import '../../core/models/accounting_models.dart';
import '../../core/network/offline_error.dart';
import '../../core/supabase/supabase_client_provider.dart';
import '../auth/auth_repository.dart';

/// Combined active family and member profile for the authenticated user.
@immutable
class ActiveFamilyContext {
  const ActiveFamilyContext({
    required this.family,
    required this.member,
  });

  final Family family;
  final FamilyMember member;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ActiveFamilyContext &&
          runtimeType == other.runtimeType &&
          family == other.family &&
          member == other.member;

  @override
  int get hashCode => Object.hash(family, member);
}

final RegExp _hex64Regex = RegExp(r'^[0-9a-fA-F]{64}$');

/// Extracts a normalized 64-char hex invite token from either a raw token
/// or a `familyfinance://join?token=<hex>` URI; returns `null` when invalid.
String? extractInviteToken(String rawQrPayload) {
  final String trimmed = rawQrPayload.trim();
  if (trimmed.isEmpty) {
    return null;
  }

  if (_hex64Regex.hasMatch(trimmed)) {
    return trimmed.toLowerCase();
  }

  final Uri? uri = Uri.tryParse(trimmed);
  if (uri == null || uri.scheme.toLowerCase() != 'familyfinance') {
    return null;
  }

  final String host = uri.host.toLowerCase();
  final String path = uri.path.toLowerCase();
  final bool isJoinUri =
      host == 'join' || (host.isEmpty && path == '/join');
  if (!isJoinUri) {
    return null;
  }

  final String? token = uri.queryParameters['token']?.trim();
  if (token == null || !_hex64Regex.hasMatch(token)) {
    return null;
  }
  return token.toLowerCase();
}

/// Contract for querying active family membership and onboarding RPCs.
abstract class OnboardingRepository {
  Future<ActiveFamilyContext?> fetchActiveFamilyContext(String userId);

  Future<String> createFamily({
    required String familyName,
    required String displayName,
    String currencyCode = 'USD',
    String currencySymbol = r'$',
  });

  Future<String> joinFamilyByToken({
    required String token,
    required String displayName,
  });
}

/// Supabase RPC & PostgREST implementation of [OnboardingRepository].
class SupabaseOnboardingRepository implements OnboardingRepository {
  SupabaseOnboardingRepository(this._client);

  final SupabaseClient? _client;

  SupabaseClient _requireClient() {
    final SupabaseClient? client = _client;
    if (client == null) {
      throw StateError('SUPABASE_NOT_CONFIGURED');
    }
    return client;
  }

  @override
  Future<ActiveFamilyContext?> fetchActiveFamilyContext(String userId) async {
    final SupabaseClient? client = _client;
    if (client == null) {
      return null;
    }

    final Map<String, dynamic>? row = await client
        .from('family_members')
        .select(
          'id, family_id, user_id, display_name, role, is_active, joined_at, '
          'families!inner(id, name, currency_code, currency_symbol, created_by, created_at)',
        )
        .eq('user_id', userId)
        .eq('is_active', true)
        .maybeSingle();

    if (row == null) {
      return null;
    }

    final dynamic rawFamily = row['families'];
    final Map<String, dynamic>? familyMap;
    if (rawFamily is Map<String, dynamic>) {
      familyMap = rawFamily;
    } else if (rawFamily is Map) {
      familyMap = Map<String, dynamic>.from(rawFamily);
    } else if (rawFamily is List &&
        rawFamily.isNotEmpty &&
        rawFamily.first is Map) {
      familyMap = Map<String, dynamic>.from(rawFamily.first as Map);
    } else {
      familyMap = null;
    }

    if (familyMap == null) {
      return null;
    }

    return ActiveFamilyContext(
      family: Family.fromJson(familyMap),
      member: FamilyMember.fromJson(row),
    );
  }

  @override
  Future<String> createFamily({
    required String familyName,
    required String displayName,
    String currencyCode = 'USD',
    String currencySymbol = r'$',
  }) async {
    final SupabaseClient client = _requireClient();
    final dynamic result = await client.rpc(
      'create_family',
      params: <String, dynamic>{
        'p_name': familyName.trim(),
        'p_display_name': displayName.trim(),
        'p_currency_code': currencyCode.trim(),
        'p_currency_symbol': currencySymbol.trim(),
      },
    );
    return result as String;
  }

  @override
  Future<String> joinFamilyByToken({
    required String token,
    required String displayName,
  }) async {
    final String? normalizedToken = extractInviteToken(token);
    if (normalizedToken == null) {
      throw const FormatException('INVALID_OR_EXPIRED_INVITE');
    }

    final SupabaseClient client = _requireClient();
    final dynamic result = await client.rpc(
      'join_family_by_invite',
      params: <String, dynamic>{
        'p_token': normalizedToken,
        'p_display_name': displayName.trim(),
      },
    );
    return result as String;
  }
}

/// Provides the active [OnboardingRepository].
final Provider<OnboardingRepository> onboardingRepositoryProvider =
    Provider<OnboardingRepository>(
  (Ref ref) => SupabaseOnboardingRepository(ref.watch(supabaseClientProvider)),
);

const String _kMembershipKey = 'cached_membership';

/// Active family & member membership for the signed-in user (`null` if none).
///
/// Opens from the copy on the phone and asks the server behind it, so a slow or
/// missing connection never keeps a signed-in user out.
final FutureProvider<ActiveFamilyContext?> currentMembershipProvider =
    FutureProvider<ActiveFamilyContext?>((Ref ref) async {
  final AuthUserSnapshot? user = await ref.watch(authStateProvider.future);
  final StoredCopies copies = ref.read(storedCopiesProvider);
  await copies.setUser(user?.id);
  if (user == null) {
    return null;
  }
  final OnboardingRepository repository =
      ref.watch(onboardingRepositoryProvider);
  final LocalCacheService cache = ref.read(localCacheServiceProvider);
  final ActiveFamilyContext? stored = _readMembership(cache, user.id);

  Future<ActiveFamilyContext?> ask() async {
    final ActiveFamilyContext? ctx = await repository
        .fetchActiveFamilyContext(user.id)
        .timeout(const Duration(seconds: 20));
    if (ref.read(authStateProvider).value?.id == user.id) {
      copies.membershipVerified = true;
      copies.markLive(_kMembershipKey);
      try {
        if (ctx == null) {
          await cache.remove(_kMembershipKey);
        } else {
          await cache.saveJson(_kMembershipKey, <String, dynamic>{
            'user_id': user.id,
            ..._membershipJson(ctx),
          });
        }
      } catch (_) {}
    }
    return ctx;
  }

  if (stored != null && !copies.membershipVerified) {
    copies.membershipCheck ??= () async {
      try {
        final ActiveFamilyContext? ctx = await ask();
        if (ref.mounted &&
            (ctx == null ||
                jsonEncode(_membershipJson(ctx)) !=
                    jsonEncode(_membershipJson(stored)))) {
          ref.invalidateSelf();
        }
      } catch (e) {
        if (isOfflineError(e)) {
          copies.markShown(_kMembershipKey);
        }
      } finally {
        copies.membershipCheck = null;
      }
    }();
    return stored;
  }

  try {
    return await ask();
  } catch (e) {
    if (isOfflineError(e) && stored != null) {
      copies.markShown(_kMembershipKey);
      return stored;
    }
    rethrow;
  }
});

Map<String, dynamic> _membershipJson(ActiveFamilyContext ctx) =>
    <String, dynamic>{
      'family': ctx.family.toJson(),
      'member': ctx.member.toJson(),
    };

ActiveFamilyContext? _readMembership(LocalCacheService cache, String userId) {
  final Map<String, dynamic>? c = cache.readJson(_kMembershipKey);
  if (c == null || c['user_id'] != userId) {
    return null;
  }
  try {
    return ActiveFamilyContext(
      family: Family.fromJson(Map<String, dynamic>.from(c['family'] as Map)),
      member: FamilyMember.fromJson(Map<String, dynamic>.from(c['member'] as Map)),
    );
  } catch (_) {
    return null;
  }
}
