import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/cache/stored_copies.dart';
import '../../core/models/accounting_models.dart';

import '../../core/supabase/supabase_client_provider.dart';
import '../dashboard/dashboard_provider.dart';
import '../onboarding/onboarding_repository.dart';
import '../reports/reports_repository.dart';
import '../transactions/transactions_repository.dart';
import 'credit_card_models.dart';

/// Contract for credit card reads and Head-only mutations.
abstract class CreditCardRepository {
  Future<CreditCardsData> fetch(String familyId, DateTime today);

  /// Creates (when [cardId] is null) or edits a card's settings.
  Future<String> save({
    required String familyId,
    String? cardId,
    required Map<String, dynamic> data,
    String? clientTxId,
  });

  /// Pays [amountPaisa] of the bill plus [interestPaisa] of late interest / fees.
  Future<String> payBill({
    required String cardId,
    required String fromAccountId,
    required int amountPaisa,
    required int interestPaisa,
    String? interestAccountId,
    required DateTime entryDate,
    required String clientTxId,
    String description = '',
    List<FundingSplitInput>? fundingSplits,
  });

  /// Removes only the card settings; the account and ledger stay.
  Future<void> delete(String cardId);
}

class SupabaseCreditCardRepository implements CreditCardRepository {
  SupabaseCreditCardRepository(this._client);

  final SupabaseClient? _client;

  SupabaseClient _requireClient() {
    final SupabaseClient? client = _client;
    if (client == null) {
      throw StateError('SUPABASE_NOT_CONFIGURED');
    }
    return client;
  }

  @override
  Future<CreditCardsData> fetch(String familyId, DateTime today) async {
    final SupabaseClient? client = _client;
    if (client == null) {
      return const CreditCardsData();
    }
    final List<dynamic> rows = await client
        .from('credit_cards')
        .select()
        .eq('family_id', familyId)
        .order('created_at', ascending: true);
    final List<CreditCard> cards = rows
        .map((dynamic r) =>
            CreditCard.fromJson(Map<String, dynamic>.from(r as Map)))
        .toList();

    final Map<String, List<CardLine>> lines = <String, List<CardLine>>{};
    for (final CreditCard card in cards) {
      final DateTime last = lastStatementDate(today, card.statementDay);
      final List<dynamic> lineRows = await client
          .from('journal_lines')
          .select(
            'debit_paisa, credit_paisa, '
            'journal_entries!inner(id, entry_date, status, description, tx_kind)',
          )
          .eq('account_id', card.accountId)
          .eq('journal_entries.status', 'POSTED')
          .gt('journal_entries.entry_date', formatSqlDate(last));
      lines[card.accountId] = lineRows.map((dynamic raw) {
        final Map<String, dynamic> row = Map<String, dynamic>.from(raw as Map);
        final Map<String, dynamic> entry =
            Map<String, dynamic>.from(row['journal_entries'] as Map);
        final List<String> d = (entry['entry_date'] as String).split('-');
        return CardLine(
          date: DateTime(int.parse(d[0]), int.parse(d[1]), int.parse(d[2])),
          debitPaisa: (row['debit_paisa'] as num).toInt(),
          creditPaisa: (row['credit_paisa'] as num).toInt(),
          entryId: (entry['id'] ?? '').toString(),
          description: (entry['description'] ?? '').toString(),
          txKind: (entry['tx_kind'] ?? '').toString(),
        );
      }).toList();
    }
    return CreditCardsData(cards: cards, linesByAccount: lines);
  }

  @override
  Future<String> save({
    required String familyId,
    String? cardId,
    required Map<String, dynamic> data,
    String? clientTxId,
  }) async {
    final SupabaseClient client = _requireClient();
    final dynamic result = await client.rpc(
      'save_credit_card',
      params: <String, dynamic>{
        'p_family_id': familyId,
        'p_card_id': cardId,
        'p_data': data,
        'p_client_tx_id': clientTxId,
      },
    );
    return result as String;
  }

  @override
  Future<String> payBill({
    required String cardId,
    required String fromAccountId,
    required int amountPaisa,
    required int interestPaisa,
    String? interestAccountId,
    required DateTime entryDate,
    required String clientTxId,
    String description = '',
    List<FundingSplitInput>? fundingSplits,
  }) async {
    final SupabaseClient client = _requireClient();
    final dynamic result = await client.rpc(
      'pay_credit_card_bill',
      params: <String, dynamic>{
        'p_card_id': cardId,
        'p_from_account_id': fromAccountId,
        'p_amount_paisa': amountPaisa,
        'p_interest_paisa': interestPaisa,
        'p_interest_account_id': interestAccountId,
        'p_entry_date': formatSqlDate(entryDate),
        'p_client_tx_id': clientTxId,
        'p_description': description,
        'p_funding_splits':
            fundingSplits?.map((FundingSplitInput s) => s.toJson()).toList(),
      },
    );
    return result as String;
  }

  @override
  Future<void> delete(String cardId) async {
    final SupabaseClient client = _requireClient();
    await client.rpc(
      'delete_credit_card',
      params: <String, dynamic>{'p_card_id': cardId},
    );
  }
}

final Provider<CreditCardRepository> creditCardRepositoryProvider =
    Provider<CreditCardRepository>(
  (Ref ref) =>
      SupabaseCreditCardRepository(ref.watch(supabaseClientProvider)),
);

/// Credit cards (with statement lines) of the active family.
final FutureProvider<CreditCardsData> creditCardsProvider =
    FutureProvider<CreditCardsData>(
  (Ref ref) async {
    final ActiveFamilyContext? membership =
        await ref.watch(currentMembershipProvider.future);
    if (membership == null) {
      throw StateError('NO_ACTIVE_FAMILY');
    }
    final DateTime now = DateTime.now();
    final CreditCardRepository repository = ref.watch(
      creditCardRepositoryProvider,
    );
    return ref.read(storedCopiesProvider).load<CreditCardsData>(
      ref,
      'copy_cards_${membership.family.id}',
      fetch: () => repository.fetch(
        membership.family.id,
        DateTime(now.year, now.month, now.day),
      ),
      encode: (CreditCardsData d) => d.toJson(),
      decode: (Object? d) =>
          CreditCardsData.fromJson(Map<String, dynamic>.from(d! as Map)),
    );
  },
  retry: (int _, Object _) => null,
);

/// Refreshes cards and every ledger view a card entry touches.
void invalidateAfterCardMutation(WidgetRef ref) {
  ref.invalidate(creditCardsProvider);
  ref.invalidate(familyLedgerMetadataProvider);
  ref.invalidate(transactionsListProvider);
  ref.invalidate(dashboardSummaryProvider);
  ref.invalidate(monthlyReportProvider);
  ref.invalidate(periodReportProvider);
}
