import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/supabase/supabase_client_provider.dart';
import '../dashboard/dashboard_provider.dart';
import '../onboarding/onboarding_repository.dart';
import '../reports/reports_repository.dart';
import '../transactions/transactions_repository.dart';
import 'investment_models.dart';

/// Contract for investment reads and Head-only mutations.
abstract class InvestmentRepository {
  Future<InvestmentsData> fetch(String familyId);

  /// Creates (when [investmentId] is null) or edits an investment.
  Future<String> save({
    required String familyId,
    String? investmentId,
    required Map<String, dynamic> data,
    String? fundingAccountId,
    DateTime? purchaseDate,
    String? clientTxId,
  });

  Future<String> recordPayment({
    required String investmentId,
    required InvestmentPaymentKind kind,
    required int periodNo,
    DateTime? dueDate,
    required DateTime entryDate,
    required int grossPaisa,
    required int tdsPaisa,
    required int principalPaisa,
    required String cashAccountId,
    required String clientTxId,
    String description = '',
  });

  Future<void> undoPayment(String paymentId);

  /// Removes only the investment settings; the account and ledger stay.
  Future<void> delete(String investmentId);
}

class SupabaseInvestmentRepository implements InvestmentRepository {
  SupabaseInvestmentRepository(this._client);

  final SupabaseClient? _client;

  SupabaseClient _requireClient() {
    final SupabaseClient? client = _client;
    if (client == null) {
      throw StateError('SUPABASE_NOT_CONFIGURED');
    }
    return client;
  }

  @override
  Future<InvestmentsData> fetch(String familyId) async {
    final SupabaseClient? client = _client;
    if (client == null) {
      return const InvestmentsData();
    }
    final List<dynamic> invRows = await client
        .from('investments')
        .select()
        .eq('family_id', familyId)
        .order('created_at', ascending: true);
    final List<dynamic> payRows = await client
        .from('investment_payments')
        .select('*, journal_entries(status)')
        .eq('family_id', familyId)
        .order('entry_date', ascending: true);

    final List<Investment> investments = invRows
        .map((dynamic r) => Investment.fromJson(Map<String, dynamic>.from(r as Map)))
        .toList();
    final List<InvestmentPayment> payments = <InvestmentPayment>[];
    for (final dynamic raw in payRows) {
      final Map<String, dynamic> row = Map<String, dynamic>.from(raw as Map);
      final dynamic entry = row['journal_entries'];
      final String? status = entry is Map ? entry['status'] as String? : null;
      if (status == 'VOIDED') {
        continue;
      }
      payments.add(InvestmentPayment.fromJson(row));
    }
    return InvestmentsData(investments: investments, payments: payments);
  }

  @override
  Future<String> save({
    required String familyId,
    String? investmentId,
    required Map<String, dynamic> data,
    String? fundingAccountId,
    DateTime? purchaseDate,
    String? clientTxId,
  }) async {
    final SupabaseClient client = _requireClient();
    final dynamic result = await client.rpc(
      'save_investment',
      params: <String, dynamic>{
        'p_family_id': familyId,
        'p_investment_id': investmentId,
        'p_data': data,
        'p_funding_account_id': fundingAccountId,
        'p_purchase_date':
            purchaseDate == null ? null : formatSqlDate(purchaseDate),
        'p_client_tx_id': clientTxId,
      },
    );
    return result as String;
  }

  @override
  Future<String> recordPayment({
    required String investmentId,
    required InvestmentPaymentKind kind,
    required int periodNo,
    DateTime? dueDate,
    required DateTime entryDate,
    required int grossPaisa,
    required int tdsPaisa,
    required int principalPaisa,
    required String cashAccountId,
    required String clientTxId,
    String description = '',
  }) async {
    final SupabaseClient client = _requireClient();
    final dynamic result = await client.rpc(
      'record_investment_payment',
      params: <String, dynamic>{
        'p_investment_id': investmentId,
        'p_kind': kind.dbValue,
        'p_period_no': periodNo,
        'p_due_date': dueDate == null ? null : formatSqlDate(dueDate),
        'p_entry_date': formatSqlDate(entryDate),
        'p_gross_paisa': grossPaisa,
        'p_tds_paisa': tdsPaisa,
        'p_principal_paisa': principalPaisa,
        'p_cash_account_id': cashAccountId,
        'p_client_tx_id': clientTxId,
        'p_description': description,
      },
    );
    return result as String;
  }

  @override
  Future<void> undoPayment(String paymentId) async {
    final SupabaseClient client = _requireClient();
    await client.rpc(
      'undo_investment_payment',
      params: <String, dynamic>{'p_payment_id': paymentId},
    );
  }

  @override
  Future<void> delete(String investmentId) async {
    final SupabaseClient client = _requireClient();
    await client.rpc(
      'delete_investment',
      params: <String, dynamic>{'p_investment_id': investmentId},
    );
  }
}

final Provider<InvestmentRepository> investmentRepositoryProvider =
    Provider<InvestmentRepository>(
  (Ref ref) => SupabaseInvestmentRepository(ref.watch(supabaseClientProvider)),
);

/// Investments and live payments of the active family.
final FutureProvider<InvestmentsData> investmentsProvider =
    FutureProvider<InvestmentsData>(
  (Ref ref) async {
    final ActiveFamilyContext? membership =
        await ref.watch(currentMembershipProvider.future);
    if (membership == null) {
      throw StateError('NO_ACTIVE_FAMILY');
    }
    return ref.watch(investmentRepositoryProvider).fetch(membership.family.id);
  },
  retry: (int _, Object _) => null,
);

/// Refreshes investment data and every ledger view an investment entry touches.
void invalidateAfterInvestmentMutation(WidgetRef ref) {
  ref.invalidate(investmentsProvider);
  ref.invalidate(familyLedgerMetadataProvider);
  ref.invalidate(transactionsListProvider);
  ref.invalidate(dashboardSummaryProvider);
  ref.invalidate(monthlyReportProvider);
  ref.invalidate(periodReportProvider);
}
