import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/demo/demo_ledger_store.dart';
import '../../core/supabase/supabase_client_provider.dart';
import '../onboarding/onboarding_repository.dart';
import '../transactions/transactions_repository.dart';
import 'account_statement_models.dart';

/// Fetches bank-style account statements backed by `get_account_statement`.
abstract class AccountStatementRepository {
  Future<AccountStatementData> getStatement({
    required String familyId,
    required String accountId,
    required DateTime startDate,
    required DateTime endDate,
  });
}

class SupabaseAccountStatementRepository implements AccountStatementRepository {
  SupabaseAccountStatementRepository(this._client);

  final SupabaseClient? _client;

  @override
  Future<AccountStatementData> getStatement({
    required String familyId,
    required String accountId,
    required DateTime startDate,
    required DateTime endDate,
  }) async {
    final SupabaseClient? client = _client;
    if (client == null) {
      throw StateError('Supabase client is not initialized.');
    }
    final dynamic raw = await client.rpc(
      'get_account_statement',
      params: <String, dynamic>{
        'p_family_id': familyId,
        'p_account_id': accountId,
        'p_start_date': formatSqlDate(startDate),
        'p_end_date': formatSqlDate(endDate),
      },
    );
    if (raw is! Map) {
      throw StateError('Unexpected get_account_statement response.');
    }
    return AccountStatementData.fromJson(Map<String, dynamic>.from(raw));
  }
}

class DemoAccountStatementRepository implements AccountStatementRepository {
  DemoAccountStatementRepository(this._store);

  final DemoLedgerStore _store;

  @override
  Future<AccountStatementData> getStatement({
    required String familyId,
    required String accountId,
    required DateTime startDate,
    required DateTime endDate,
  }) async {
    return _store.getAccountStatement(
      accountId: accountId,
      startDate: startDate,
      endDate: endDate,
    );
  }
}

final Provider<AccountStatementRepository> accountStatementRepositoryProvider =
    Provider<AccountStatementRepository>(
  (Ref ref) => SupabaseAccountStatementRepository(
    ref.watch(supabaseClientProvider),
  ),
);

final accountStatementProvider =
    FutureProvider.family<AccountStatementData, AccountStatementQuery>((
  Ref ref,
  AccountStatementQuery query,
) async {
  final ActiveFamilyContext? ctx = await ref.watch(
    currentMembershipProvider.future,
  );
  if (ctx == null) {
    throw StateError('No active family membership.');
  }
  return ref.watch(accountStatementRepositoryProvider).getStatement(
        familyId: ctx.family.id,
        accountId: query.accountId,
        startDate: query.startDate,
        endDate: query.endDate,
      );
}, retry: (int _, Object _) => null);
