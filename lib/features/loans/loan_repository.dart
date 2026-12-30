import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/cache/stored_copies.dart';
import '../../core/supabase/supabase_client_provider.dart';
import '../dashboard/dashboard_provider.dart';
import '../onboarding/onboarding_repository.dart';
import '../reports/reports_repository.dart';
import '../transactions/transactions_repository.dart';
import 'loan_models.dart';

/// Contract for loan reads and Head-only mutations of loan settings.
abstract class LoanRepository {
  Future<LoansData> fetch(String familyId, DateTime today);

  /// Creates (when [loanId] is null) or edits a loan's settings.
  Future<String> save({
    required String familyId,
    String? loanId,
    required Map<String, dynamic> data,
    String? clientTxId,
  });

  /// Removes only the loan settings; the account and ledger stay.
  Future<void> delete(String loanId);
}

class SupabaseLoanRepository implements LoanRepository {
  SupabaseLoanRepository(this._client);

  final SupabaseClient? _client;

  SupabaseClient _requireClient() {
    final SupabaseClient? client = _client;
    if (client == null) {
      throw StateError('SUPABASE_NOT_CONFIGURED');
    }
    return client;
  }

  @override
  Future<LoansData> fetch(String familyId, DateTime today) async {
    final SupabaseClient? client = _client;
    if (client == null) {
      return const LoansData();
    }
    final List<dynamic> rows = await client
        .from('loans')
        .select()
        .eq('family_id', familyId)
        .order('created_at', ascending: true);
    final List<Loan> loans = rows
        .map((dynamic r) => Loan.fromJson(Map<String, dynamic>.from(r as Map)))
        .toList();

    final String monthStart =
        formatSqlDate(DateTime(today.year, today.month, 1));
    final Map<String, int> paid = <String, int>{};
    for (final Loan loan in loans) {
      final List<dynamic> lineRows = await client
          .from('journal_lines')
          .select('debit_paisa, journal_entries!inner(entry_date, status)')
          .eq('account_id', loan.accountId)
          .eq('journal_entries.status', 'POSTED')
          .gte('journal_entries.entry_date', monthStart);
      paid[loan.accountId] = lineRows.fold<int>(
        0,
        (int sum, dynamic raw) =>
            sum + ((raw as Map)['debit_paisa'] as num).toInt(),
      );
    }
    return LoansData(loans: loans, repaidThisMonthByAccount: paid);
  }

  @override
  Future<String> save({
    required String familyId,
    String? loanId,
    required Map<String, dynamic> data,
    String? clientTxId,
  }) async {
    final SupabaseClient client = _requireClient();
    final dynamic result = await client.rpc(
      'save_loan',
      params: <String, dynamic>{
        'p_family_id': familyId,
        'p_loan_id': loanId,
        'p_data': data,
        'p_client_tx_id': clientTxId,
      },
    );
    return result as String;
  }

  @override
  Future<void> delete(String loanId) async {
    final SupabaseClient client = _requireClient();
    await client.rpc(
      'delete_loan',
      params: <String, dynamic>{'p_loan_id': loanId},
    );
  }
}

final Provider<LoanRepository> loanRepositoryProvider =
    Provider<LoanRepository>(
  (Ref ref) => SupabaseLoanRepository(ref.watch(supabaseClientProvider)),
);

/// Loans of the active family.
final FutureProvider<LoansData> loansProvider = FutureProvider<LoansData>(
  (Ref ref) async {
    final ActiveFamilyContext? membership =
        await ref.watch(currentMembershipProvider.future);
    if (membership == null) {
      throw StateError('NO_ACTIVE_FAMILY');
    }
    final DateTime now = DateTime.now();
    final LoanRepository repository = ref.watch(loanRepositoryProvider);
    // One copy per month: it holds what was repaid "this month".
    return ref.read(storedCopiesProvider).load<LoansData>(
      ref,
      'copy_loans_${membership.family.id}_${now.year}_${now.month}',
      fetch: () => repository.fetch(
        membership.family.id,
        DateTime(now.year, now.month, now.day),
      ),
      encode: (LoansData d) => d.toJson(),
      decode: (Object? d) =>
          LoansData.fromJson(Map<String, dynamic>.from(d! as Map)),
    );
  },
  retry: (int _, Object _) => null,
);

/// Refreshes loans and every ledger view a loan entry touches.
void invalidateAfterLoanMutation(WidgetRef ref) {
  ref.invalidate(loansProvider);
  ref.invalidate(familyLedgerMetadataProvider);
  ref.invalidate(transactionsListProvider);
  ref.invalidate(dashboardSummaryProvider);
  ref.invalidate(monthlyReportProvider);
  ref.invalidate(periodReportProvider);
}
