import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/models/accounting_models.dart';
import '../../core/supabase/supabase_client_provider.dart';
import '../onboarding/onboarding_repository.dart';
import '../transactions/transactions_repository.dart';

/// Generated family invite payload returned by `create_family_invite`.
@immutable
class FamilyInvitePayload {
  const FamilyInvitePayload({
    required this.inviteId,
    required this.token,
    required this.expiresAt,
  });

  final String inviteId;
  final String token;
  final DateTime expiresAt;

  /// Deep-link QR payload parsed by `QrScanJoinScreen` / `extractInviteToken`.
  String get qrUri => 'familyfinance://join?token=$token';

  factory FamilyInvitePayload.fromJson(Map<String, dynamic> json) {
    return FamilyInvitePayload(
      inviteId: json['invite_id'] as String,
      token: json['token'] as String,
      expiresAt: DateTime.parse(json['expires_at'] as String).toUtc(),
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is FamilyInvitePayload &&
          runtimeType == other.runtimeType &&
          inviteId == other.inviteId &&
          token == other.token &&
          expiresAt == other.expiresAt;

  @override
  int get hashCode => Object.hash(inviteId, token, expiresAt);
}

/// Summary of sequentially locked `YYYY-MM` months for a family.
@immutable
class FamilyLockSummary {
  FamilyLockSummary({required List<String> lockedYearMonths})
      : lockedYearMonths = List<String>.unmodifiable(
          List<String>.from(lockedYearMonths)..sort(),
        );

  final List<String> lockedYearMonths;

  /// Latest locked `YYYY-MM` month, or `null` if no month is locked yet.
  String? get latestLockedYearMonth =>
      lockedYearMonths.isEmpty ? null : lockedYearMonths.last;

  /// Next sequential `YYYY-MM` eligible for locking when at least one month is locked.
  String? get nextSequentialYearMonth {
    final String? latest = latestLockedYearMonth;
    if (latest == null) {
      return null;
    }
    final List<String> parts = latest.split('-');
    if (parts.length != 2) {
      return null;
    }
    final int? year = int.tryParse(parts[0]);
    final int? month = int.tryParse(parts[1]);
    if (year == null || month == null) {
      return null;
    }
    final DateTime next = DateTime(year, month + 1, 1);
    return '${next.year.toString().padLeft(4, '0')}-${next.month.toString().padLeft(2, '0')}';
  }

  /// Returns `true` when [yearMonth] falls on or before [latestLockedYearMonth].
  bool isMonthLocked(String yearMonth) {
    final String? latest = latestLockedYearMonth;
    if (latest == null) {
      return false;
    }
    return yearMonth.compareTo(latest) <= 0;
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is FamilyLockSummary &&
          runtimeType == other.runtimeType &&
          listEquals(lockedYearMonths, other.lockedYearMonths);

  @override
  int get hashCode => Object.hashAll(lockedYearMonths);
}

/// Contract for Head-only account/asset mutations and family admin RPCs.
abstract class AssetsAndSettingsRepository {
  Future<String> createAccount({
    required String familyId,
    required String name,
    required AccountType accountType,
    required AccountSubtype subtype,
    String? ownerMemberId,
    int openingBalancePaisa = 0,
    DateTime? openingDate,
    String? clientTxId,
    String? categoryGroup,
    String? cardColor,
  });

  Future<void> updateAccount({
    required String accountId,
    required String name,
    required bool isArchived,
    String? categoryGroup,
    String? cardColor,
    String? ownerMemberId,
    bool updateOwner = false,
  });

  Future<String> revalueAsset({
    required String accountId,
    required String clientTxId,
    required DateTime entryDate,
    required int newValuePaisa,
    String description = '',
  });

  /// Head-only: permanently deletes an asset/liability account together with
  /// every transaction that touches it.
  Future<void> deleteAccount(String accountId);

  Future<FamilyInvitePayload> createFamilyInvite(String familyId);

  Future<void> revokeFamilyInvite(String inviteId);

  Future<void> removeFamilyMember(String memberId);

  Future<void> updateFamilySettings({
    required String familyId,
    required String name,
    required String currencyCode,
    required String currencySymbol,
  });

  Future<FamilyLockSummary> fetchLockedMonths(String familyId);

  Future<void> toggleMonthLock({
    required String familyId,
    required String yearMonth,
    required bool lock,
  });

  /// Head-only: permanently erases all financial data (transactions, locks,
  /// budgets, projects, shopping lists). Accounts, categories and members stay.
  Future<void> resetAllFinancialData(String familyId);
}

/// Supabase PostgREST + RPC implementation of [AssetsAndSettingsRepository].
class SupabaseAssetsAndSettingsRepository
    implements AssetsAndSettingsRepository {
  SupabaseAssetsAndSettingsRepository(this._client);

  final SupabaseClient? _client;

  SupabaseClient _requireClient() {
    final SupabaseClient? client = _client;
    if (client == null) {
      throw StateError('SUPABASE_NOT_CONFIGURED');
    }
    return client;
  }

  @override
  Future<String> createAccount({
    required String familyId,
    required String name,
    required AccountType accountType,
    required AccountSubtype subtype,
    String? ownerMemberId,
    int openingBalancePaisa = 0,
    DateTime? openingDate,
    String? clientTxId,
    String? categoryGroup,
    String? cardColor,
  }) async {
    final SupabaseClient client = _requireClient();
    final dynamic result = await client.rpc(
      'create_account',
      params: <String, dynamic>{
        'p_family_id': familyId,
        'p_name': name.trim(),
        'p_account_type': accountType.dbValue,
        'p_subtype': subtype.dbValue,
        'p_owner_member_id': ownerMemberId,
        'p_opening_balance_paisa': openingBalancePaisa,
        'p_opening_date':
            openingDate != null ? formatSqlDate(openingDate) : null,
        'p_client_tx_id': clientTxId,
        'p_category_group': categoryGroup,
        'p_card_color': cardColor,
      },
    );
    return result as String;
  }

  @override
  Future<void> updateAccount({
    required String accountId,
    required String name,
    required bool isArchived,
    String? categoryGroup,
    String? cardColor,
    String? ownerMemberId,
    bool updateOwner = false,
  }) async {
    final SupabaseClient client = _requireClient();
    await client.rpc(
      'update_account',
      params: <String, dynamic>{
        'p_account_id': accountId,
        'p_name': name.trim(),
        'p_is_archived': isArchived,
        'p_category_group': categoryGroup,
        'p_card_color': cardColor,
        'p_owner_member_id': ownerMemberId,
        'p_update_owner': updateOwner,
      },
    );
  }

  @override
  Future<String> revalueAsset({
    required String accountId,
    required String clientTxId,
    required DateTime entryDate,
    required int newValuePaisa,
    String description = '',
  }) async {
    final SupabaseClient client = _requireClient();
    final dynamic result = await client.rpc(
      'revalue_asset',
      params: <String, dynamic>{
        'p_account_id': accountId,
        'p_client_tx_id': clientTxId,
        'p_entry_date': formatSqlDate(entryDate),
        'p_new_value_paisa': newValuePaisa,
        'p_description': description.trim(),
      },
    );
    return result as String;
  }

  @override
  Future<void> deleteAccount(String accountId) async {
    final SupabaseClient client = _requireClient();
    await client.rpc(
      'delete_account',
      params: <String, dynamic>{'p_account_id': accountId},
    );
  }

  @override
  Future<FamilyInvitePayload> createFamilyInvite(String familyId) async {
    final SupabaseClient client = _requireClient();
    final dynamic raw = await client.rpc(
      'create_family_invite',
      params: <String, dynamic>{
        'p_family_id': familyId,
      },
    );
    final Map<String, dynamic> map = raw is Map<String, dynamic>
        ? raw
        : Map<String, dynamic>.from(raw as Map);
    return FamilyInvitePayload.fromJson(map);
  }

  @override
  Future<void> revokeFamilyInvite(String inviteId) async {
    final SupabaseClient client = _requireClient();
    await client.rpc(
      'revoke_family_invite',
      params: <String, dynamic>{
        'p_invite_id': inviteId,
      },
    );
  }

  @override
  Future<void> removeFamilyMember(String memberId) async {
    final SupabaseClient client = _requireClient();
    await client.rpc(
      'remove_family_member',
      params: <String, dynamic>{
        'p_member_id': memberId,
      },
    );
  }

  @override
  Future<void> updateFamilySettings({
    required String familyId,
    required String name,
    required String currencyCode,
    required String currencySymbol,
  }) async {
    final SupabaseClient client = _requireClient();
    await client.rpc(
      'update_family_settings',
      params: <String, dynamic>{
        'p_family_id': familyId,
        'p_name': name.trim(),
        'p_currency_code': currencyCode.trim(),
        'p_currency_symbol': currencySymbol.trim(),
      },
    );
  }

  @override
  Future<FamilyLockSummary> fetchLockedMonths(String familyId) async {
    final SupabaseClient client = _requireClient();
    final List<dynamic> rows = await client
        .from('monthly_locks')
        .select('year_month')
        .eq('family_id', familyId)
        .order('year_month', ascending: true);

    final List<String> months = rows
        .map((dynamic row) => (row as Map)['year_month'] as String)
        .toList();
    return FamilyLockSummary(lockedYearMonths: months);
  }

  @override
  Future<void> toggleMonthLock({
    required String familyId,
    required String yearMonth,
    required bool lock,
  }) async {
    final SupabaseClient client = _requireClient();
    await client.rpc(
      'toggle_month_lock',
      params: <String, dynamic>{
        'p_family_id': familyId,
        'p_year_month': yearMonth,
        'p_lock': lock,
      },
    );
  }

  @override
  Future<void> resetAllFinancialData(String familyId) async {
    final SupabaseClient client = _requireClient();
    await client.rpc(
      'reset_family_financial_data',
      params: <String, dynamic>{'p_family_id': familyId},
    );
  }
}

/// Provides the active [AssetsAndSettingsRepository].
final Provider<AssetsAndSettingsRepository>
    assetsAndSettingsRepositoryProvider =
    Provider<AssetsAndSettingsRepository>(
  (Ref ref) =>
      SupabaseAssetsAndSettingsRepository(ref.watch(supabaseClientProvider)),
);

/// Fetches the active family's sequentially locked `YYYY-MM` months.
final FutureProvider<FamilyLockSummary> lockedMonthsProvider =
    FutureProvider<FamilyLockSummary>(
  (Ref ref) async {
    final ActiveFamilyContext? membership =
        await ref.watch(currentMembershipProvider.future);
    if (membership == null) {
      throw StateError('NO_ACTIVE_FAMILY');
    }
    final AssetsAndSettingsRepository repository =
        ref.watch(assetsAndSettingsRepositoryProvider);
    return repository.fetchLockedMonths(membership.family.id);
  },
  retry: (int _, Object _) => null,
);
