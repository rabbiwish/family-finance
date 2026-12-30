import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/cache/stored_copies.dart';
import '../../core/models/accounting_models.dart';
import '../../core/supabase/supabase_client_provider.dart';
import '../onboarding/onboarding_repository.dart';
import 'report_period.dart';

/// Result of loading a monthly cumulative report, indicating live vs. cached data.
@immutable
class MonthlyReportFetchResult {
  const MonthlyReportFetchResult({
    required this.report,
    this.fromCache = false,
  });

  final MonthlyReportData report;
  final bool fromCache;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is MonthlyReportFetchResult &&
          runtimeType == other.runtimeType &&
          report == other.report &&
          fromCache == other.fromCache;

  @override
  int get hashCode => Object.hash(report, fromCache);
}

/// Contract for fetching monthly cumulative reports for a family and month.
abstract class ReportsRepository {
  Future<MonthlyReportData> fetchMonthlyReport({
    required String familyId,
    required String yearMonth,
  });
}

/// Supabase RPC implementation of [ReportsRepository] calling `get_monthly_report`.
class SupabaseReportsRepository implements ReportsRepository {
  SupabaseReportsRepository(this._client);

  final SupabaseClient? _client;

  @override
  Future<MonthlyReportData> fetchMonthlyReport({
    required String familyId,
    required String yearMonth,
  }) async {
    final SupabaseClient? client = _client;
    if (client == null) {
      throw StateError('SUPABASE_NOT_CONFIGURED');
    }

    final dynamic raw = await client.rpc(
      'get_monthly_report',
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
      throw const FormatException('INVALID_MONTHLY_REPORT_RESPONSE');
    }

    return MonthlyReportData.fromJson(json);
  }
}

/// Provides the active [ReportsRepository].
final Provider<ReportsRepository> reportsRepositoryProvider =
    Provider<ReportsRepository>(
  (Ref ref) => SupabaseReportsRepository(ref.watch(supabaseClientProvider)),
);

/// Loads the cumulative monthly report for [yearMonth], caches JSON in
/// [LocalCacheService], and falls back gracefully to cached data on errors.
final monthlyReportProvider =
    FutureProvider.family<MonthlyReportFetchResult, String>(
  (Ref ref, String yearMonth) async {
    final ActiveFamilyContext? membership =
        await ref.watch(currentMembershipProvider.future);
    if (membership == null) {
      throw StateError('NO_ACTIVE_FAMILY');
    }

    final String familyId = membership.family.id;
    final String cacheKey = 'monthly_report_${familyId}_$yearMonth';
    final ReportsRepository repository = ref.watch(reportsRepositoryProvider);

    return ref.read(storedCopiesProvider).load<MonthlyReportFetchResult>(
      ref,
      cacheKey,
      copyOnAnyError: true,
      fetch: () async => MonthlyReportFetchResult(
        report: await repository.fetchMonthlyReport(familyId: familyId, yearMonth: yearMonth),
      ),
      encode: (MonthlyReportFetchResult r) => r.report.toJson(),
      decode: (Object? d) => MonthlyReportFetchResult(
        report: MonthlyReportData.fromJson(Map<String, dynamic>.from(d! as Map)),
        fromCache: true,
      ),
    );
  },
  retry: (int _, Object _) => null,
);

/// Reports for any [ReportRange] (day, week, month or year).
abstract class PeriodReportsRepository {
  Future<MonthlyReportData> fetchPeriodReport({
    required String familyId,
    required ReportRange range,
  });
}

/// Supabase RPC implementation calling `get_period_report`.
class SupabasePeriodReportsRepository implements PeriodReportsRepository {
  SupabasePeriodReportsRepository(this._client);

  final SupabaseClient? _client;

  @override
  Future<MonthlyReportData> fetchPeriodReport({
    required String familyId,
    required ReportRange range,
  }) async {
    final SupabaseClient? client = _client;
    if (client == null) {
      throw StateError('SUPABASE_NOT_CONFIGURED');
    }
    final dynamic raw = await client.rpc(
      'get_period_report',
      params: <String, dynamic>{
        'p_family_id': familyId,
        'p_period': range.period.code,
        'p_start': range.startIso,
        'p_end': range.endIso,
      },
    );
    if (raw is Map) {
      return MonthlyReportData.fromJson(Map<String, dynamic>.from(raw));
    }
    throw const FormatException('INVALID_PERIOD_REPORT_RESPONSE');
  }
}

/// Uses the active [ReportsRepository] when it also serves period reports
/// (the offline demo store does), otherwise the Supabase RPC.
final Provider<PeriodReportsRepository> periodReportsRepositoryProvider =
    Provider<PeriodReportsRepository>((Ref ref) {
      final ReportsRepository reports = ref.watch(reportsRepositoryProvider);
      if (reports is PeriodReportsRepository) {
        return reports as PeriodReportsRepository;
      }
      return SupabasePeriodReportsRepository(ref.watch(supabaseClientProvider));
    });

/// Loads the report for any [ReportRange]. Monthly ranges reuse
/// [monthlyReportProvider]; other ranges are cached like monthly reports.
final periodReportProvider =
    FutureProvider.family<MonthlyReportFetchResult, ReportRange>((
      Ref ref,
      ReportRange range,
    ) async {
      if (range.period == ReportPeriod.month) {
        return ref.watch(monthlyReportProvider(range.yearMonth).future);
      }
      final ActiveFamilyContext? membership = await ref.watch(
        currentMembershipProvider.future,
      );
      if (membership == null) {
        throw StateError('NO_ACTIVE_FAMILY');
      }
      final String familyId = membership.family.id;
      final String cacheKey = 'period_report_${familyId}_${range.key}';
      final PeriodReportsRepository repository = ref.watch(
        periodReportsRepositoryProvider,
      );
      return ref.read(storedCopiesProvider).load<MonthlyReportFetchResult>(
        ref,
        cacheKey,
        copyOnAnyError: true,
        fetch: () async => MonthlyReportFetchResult(
          report: await repository.fetchPeriodReport(familyId: familyId, range: range),
        ),
        encode: (MonthlyReportFetchResult r) => r.report.toJson(),
        decode: (Object? d) => MonthlyReportFetchResult(
          report: MonthlyReportData.fromJson(Map<String, dynamic>.from(d! as Map)),
          fromCache: true,
        ),
      );
    }, retry: (int _, Object _) => null);
