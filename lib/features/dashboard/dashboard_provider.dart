import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/cache/local_cache_service.dart';
import '../../core/models/accounting_models.dart';
import '../../core/supabase/supabase_client_provider.dart';
import '../onboarding/onboarding_repository.dart';

/// Result of loading the home dashboard summary, indicating live vs. cached source.
@immutable
class DashboardFetchResult {
  const DashboardFetchResult({
    required this.summary,
    this.fromCache = false,
  });

  final DashboardSummary summary;
  final bool fromCache;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is DashboardFetchResult &&
          runtimeType == other.runtimeType &&
          summary == other.summary &&
          fromCache == other.fromCache;

  @override
  int get hashCode => Object.hash(summary, fromCache);
}

/// Contract for fetching dashboard summary snapshots for a family and month.
abstract class DashboardRepository {
  Future<DashboardSummary> fetchDashboardSummary({
    required String familyId,
    required String yearMonth,
  });
}

/// Supabase RPC implementation of [DashboardRepository] calling `get_dashboard_summary`.
class SupabaseDashboardRepository implements DashboardRepository {
  SupabaseDashboardRepository(this._client);

  final SupabaseClient? _client;

  @override
  Future<DashboardSummary> fetchDashboardSummary({
    required String familyId,
    required String yearMonth,
  }) async {
    final SupabaseClient? client = _client;
    if (client == null) {
      throw StateError('SUPABASE_NOT_CONFIGURED');
    }

    final dynamic raw = await client.rpc(
      'get_dashboard_summary',
      params: <String, dynamic>{
        'p_family_id': familyId,
        'p_year_month': yearMonth,
      },
    );

    final Map<String, dynamic> json;
    if (raw is Map<String, dynamic>) {
      json = raw;
    } else if (raw is Map) {
      json = Map<String, dynamic>.from(raw);
    } else {
      throw const FormatException('INVALID_DASHBOARD_RESPONSE');
    }

    return DashboardSummary.fromJson(json);
  }
}

/// Provides the active [DashboardRepository].
final Provider<DashboardRepository> dashboardRepositoryProvider =
    Provider<DashboardRepository>(
  (Ref ref) => SupabaseDashboardRepository(ref.watch(supabaseClientProvider)),
);

/// Manages the selected `YYYY-MM` reporting/dashboard month.
class SelectedYearMonthNotifier extends Notifier<String> {
  static final RegExp _yearMonthRegex = RegExp(r'^\d{4}-(0[1-9]|1[0-2])$');

  @override
  String build() {
    final DateTime now = DateTime.now();
    return _format(now.year, now.month);
  }

  void setYearMonth(String yearMonth) {
    final String trimmed = yearMonth.trim();
    if (_yearMonthRegex.hasMatch(trimmed)) {
      state = trimmed;
    }
  }

  void previousMonth() => _shiftMonths(-1);

  void nextMonth() => _shiftMonths(1);

  void _shiftMonths(int delta) {
    final List<String> parts = state.split('-');
    final DateTime now = DateTime.now();
    final int year = int.tryParse(parts.first) ?? now.year;
    final int month = int.tryParse(parts.last) ?? now.month;
    final DateTime shifted = DateTime(year, month + delta, 1);
    state = _format(shifted.year, shifted.month);
  }

  static String _format(int year, int month) {
    return '${year.toString().padLeft(4, '0')}-${month.toString().padLeft(2, '0')}';
  }
}

/// Selected month (`YYYY-MM`) displayed on the Home Dashboard.
final NotifierProvider<SelectedYearMonthNotifier, String>
    selectedYearMonthProvider =
    NotifierProvider<SelectedYearMonthNotifier, String>(
  SelectedYearMonthNotifier.new,
);

/// Persists whether monetary balances are masked (`৳••••••`) for privacy.
class PrivacyHideBalancesNotifier extends Notifier<bool> {
  @override
  bool build() {
    return ref.watch(localCacheServiceProvider).getHideBalances();
  }

  Future<void> setHidden(bool hidden) async {
    if (state == hidden) {
      return;
    }
    state = hidden;
    await ref.read(localCacheServiceProvider).setHideBalances(hidden);
  }

  Future<void> toggle() => setHidden(!state);
}

/// Global balance visibility state shared across dashboard cards.
final NotifierProvider<PrivacyHideBalancesNotifier, bool>
    privacyHideBalancesProvider =
    NotifierProvider<PrivacyHideBalancesNotifier, bool>(
  PrivacyHideBalancesNotifier.new,
);

/// Loads dashboard summary for [yearMonth], caches JSON in [LocalCacheService],
/// and falls back gracefully to cached data on network errors.
final dashboardSummaryProvider =
    FutureProvider.family<DashboardFetchResult, String>(
  (Ref ref, String yearMonth) async {
    final ActiveFamilyContext? membership =
        await ref.watch(currentMembershipProvider.future);
    if (membership == null) {
      throw StateError('NO_ACTIVE_FAMILY');
    }

    final String familyId = membership.family.id;
    final String cacheKey = 'dashboard_${familyId}_$yearMonth';
    final LocalCacheService cache = ref.read(localCacheServiceProvider);
    final DashboardRepository repository =
        ref.watch(dashboardRepositoryProvider);

    try {
      final DashboardSummary summary = await repository.fetchDashboardSummary(
        familyId: familyId,
        yearMonth: yearMonth,
      );
      try {
        await cache.saveJson(cacheKey, summary.toJson());
      } catch (_) {
        // Ignore non-fatal cache persistence failures.
      }
      return DashboardFetchResult(summary: summary, fromCache: false);
    } catch (_) {
      final Map<String, dynamic>? cachedJson = cache.readJson(cacheKey);
      if (cachedJson != null) {
        try {
          final DashboardSummary cachedSummary =
              DashboardSummary.fromJson(cachedJson);
          return DashboardFetchResult(
            summary: cachedSummary,
            fromCache: true,
          );
        } catch (_) {
          // Ignore corrupt cache and propagate the original fetch error.
        }
      }
      rethrow;
    }
  },
  retry: (int _, Object _) => null,
);
