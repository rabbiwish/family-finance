import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import '../../core/supabase/supabase_client_provider.dart';
import '../dashboard/dashboard_provider.dart';
import '../onboarding/onboarding_repository.dart';
import '../reports/reports_repository.dart';
import '../transactions/transactions_repository.dart';
import 'wealth_models.dart';

/// Repository for Gold/Silver (`precious_metals`) and Land/Property (`land_properties`).
abstract class WealthRepository {
  Future<WealthPortfolio> fetchPortfolio(String familyId);

  Future<String> savePreciousMetal({
    required String familyId,
    String? accountId,
    required String name,
    required MetalType metalType,
    required MetalKarat karat,
    required double weightVori,
    required int purchaseRatePerVoriPaisa,
    required int currentRatePerVoriPaisa,
    required int purchaseValuePaisa,
    required int currentValuePaisa,
    String ownerName = '',
    String storageLocation = '',
    String note = '',
    String? fundingAccountId,
    DateTime? entryDate,
  });

  Future<void> revaluePreciousMetal({
    required String accountId,
    required int newRatePerVoriPaisa,
    DateTime? entryDate,
    String description = '',
  });

  Future<String> saveLandProperty({
    required String familyId,
    String? accountId,
    required String name,
    required LandPropertyType propertyType,
    required double areaValue,
    required LandAreaUnit areaUnit,
    required LandPurpose purpose,
    required int purchaseValuePaisa,
    required int currentValuePaisa,
    String locationMouza = '',
    String dagNo = '',
    String khatianNo = '',
    String deedNo = '',
    double ownershipSharePct = 100.0,
    String note = '',
    String? fundingAccountId,
    DateTime? entryDate,
  });

  Future<void> revalueLandProperty({
    required String accountId,
    required int newMarketValuePaisa,
    DateTime? entryDate,
    String description = '',
  });
}

class SupabaseWealthRepository implements WealthRepository {
  SupabaseWealthRepository(this._client);

  final SupabaseClient? _client;

  SupabaseClient _require() {
    final SupabaseClient? c = _client;
    if (c == null) {
      throw StateError('SUPABASE_NOT_CONFIGURED');
    }
    return c;
  }

  @override
  Future<WealthPortfolio> fetchPortfolio(String familyId) async {
    final SupabaseClient? c = _client;
    if (c == null) {
      return const WealthPortfolio();
    }
    try {
      final dynamic raw = await c.rpc(
        'list_wealth_assets',
        params: <String, dynamic>{'p_family_id': familyId},
      );
      if (raw is! Map) {
        return const WealthPortfolio();
      }
      final Map<String, dynamic> map = Map<String, dynamic>.from(raw);
      final List<dynamic> rawMetals =
          (map['precious_metals'] as List<dynamic>?) ?? const <dynamic>[];
      final List<dynamic> rawLands =
          (map['land_properties'] as List<dynamic>?) ?? const <dynamic>[];

      return WealthPortfolio(
        preciousMetals: rawMetals
            .whereType<Map<dynamic, dynamic>>()
            .map(
              (Map<dynamic, dynamic> r) =>
                  PreciousMetalItem.fromJson(Map<String, dynamic>.from(r)),
            )
            .toList(growable: false),
        landProperties: rawLands
            .whereType<Map<dynamic, dynamic>>()
            .map(
              (Map<dynamic, dynamic> r) =>
                  LandPropertyItem.fromJson(Map<String, dynamic>.from(r)),
            )
            .toList(growable: false),
      );
    } catch (_) {
      return const WealthPortfolio();
    }
  }

  @override
  Future<String> savePreciousMetal({
    required String familyId,
    String? accountId,
    required String name,
    required MetalType metalType,
    required MetalKarat karat,
    required double weightVori,
    required int purchaseRatePerVoriPaisa,
    required int currentRatePerVoriPaisa,
    required int purchaseValuePaisa,
    required int currentValuePaisa,
    String ownerName = '',
    String storageLocation = '',
    String note = '',
    String? fundingAccountId,
    DateTime? entryDate,
  }) async {
    final dynamic res = await _require().rpc(
      'save_precious_metal',
      params: <String, dynamic>{
        'p_family_id': familyId,
        'p_account_id': accountId,
        'p_name': name.trim(),
        'p_metal_type': metalType.dbValue,
        'p_karat': karat.dbValue,
        'p_weight_vori': weightVori,
        'p_purchase_rate_per_vori_paisa': purchaseRatePerVoriPaisa,
        'p_current_rate_per_vori_paisa': currentRatePerVoriPaisa,
        'p_purchase_value_paisa': purchaseValuePaisa,
        'p_current_value_paisa': currentValuePaisa,
        'p_owner_name': ownerName.trim(),
        'p_storage_location': storageLocation.trim(),
        'p_note': note.trim(),
        'p_funding_account_id': fundingAccountId,
        'p_entry_date': formatSqlDate(entryDate ?? DateTime.now()),
        'p_client_tx_id': const Uuid().v4(),
      },
    );
    return res.toString();
  }

  @override
  Future<void> revaluePreciousMetal({
    required String accountId,
    required int newRatePerVoriPaisa,
    DateTime? entryDate,
    String description = '',
  }) async {
    await _require().rpc(
      'revalue_precious_metal',
      params: <String, dynamic>{
        'p_account_id': accountId,
        'p_new_rate_per_vori_paisa': newRatePerVoriPaisa,
        'p_entry_date': formatSqlDate(entryDate ?? DateTime.now()),
        'p_client_tx_id': const Uuid().v4(),
        'p_description': description.trim(),
      },
    );
  }

  @override
  Future<String> saveLandProperty({
    required String familyId,
    String? accountId,
    required String name,
    required LandPropertyType propertyType,
    required double areaValue,
    required LandAreaUnit areaUnit,
    required LandPurpose purpose,
    required int purchaseValuePaisa,
    required int currentValuePaisa,
    String locationMouza = '',
    String dagNo = '',
    String khatianNo = '',
    String deedNo = '',
    double ownershipSharePct = 100.0,
    String note = '',
    String? fundingAccountId,
    DateTime? entryDate,
  }) async {
    final dynamic res = await _require().rpc(
      'save_land_property',
      params: <String, dynamic>{
        'p_family_id': familyId,
        'p_account_id': accountId,
        'p_name': name.trim(),
        'p_property_type': propertyType.dbValue,
        'p_area_value': areaValue,
        'p_area_unit': areaUnit.dbValue,
        'p_purpose': purpose.dbValue,
        'p_purchase_value_paisa': purchaseValuePaisa,
        'p_current_value_paisa': currentValuePaisa,
        'p_location_mouza': locationMouza.trim(),
        'p_dag_no': dagNo.trim(),
        'p_khatian_no': khatianNo.trim(),
        'p_deed_no': deedNo.trim(),
        'p_ownership_share_pct': ownershipSharePct,
        'p_note': note.trim(),
        'p_funding_account_id': fundingAccountId,
        'p_entry_date': formatSqlDate(entryDate ?? DateTime.now()),
        'p_client_tx_id': const Uuid().v4(),
      },
    );
    return res.toString();
  }

  @override
  Future<void> revalueLandProperty({
    required String accountId,
    required int newMarketValuePaisa,
    DateTime? entryDate,
    String description = '',
  }) async {
    await _require().rpc(
      'revalue_asset',
      params: <String, dynamic>{
        'p_account_id': accountId,
        'p_client_tx_id': const Uuid().v4(),
        'p_entry_date': formatSqlDate(entryDate ?? DateTime.now()),
        'p_new_value_paisa': newMarketValuePaisa,
        'p_description':
            description.trim().isEmpty ? 'Property valuation update' : description.trim(),
      },
    );
  }
}

final Provider<WealthRepository> wealthRepositoryProvider =
    Provider<WealthRepository>(
  (Ref ref) => SupabaseWealthRepository(ref.watch(supabaseClientProvider)),
);

/// Live portfolio of Gold/Silver & Land/Property items for the active family.
final FutureProvider<WealthPortfolio> wealthPortfolioProvider =
    FutureProvider<WealthPortfolio>(
  (Ref ref) async {
    final ActiveFamilyContext? membership =
        await ref.watch(currentMembershipProvider.future);
    if (membership == null) {
      return const WealthPortfolio();
    }
    return ref.watch(wealthRepositoryProvider).fetchPortfolio(
          membership.family.id,
        );
  },
  retry: (int _, Object _) => null,
);

void invalidateAfterWealthMutation(WidgetRef ref) {
  ref.invalidate(wealthPortfolioProvider);
  ref.invalidate(familyLedgerMetadataProvider);
  ref.invalidate(transactionsListProvider);
  ref.invalidate(dashboardSummaryProvider);
  ref.invalidate(monthlyReportProvider);
  ref.invalidate(periodReportProvider);
}
