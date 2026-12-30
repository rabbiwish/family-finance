import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import '../../core/cache/stored_copies.dart';
import '../../core/supabase/supabase_client_provider.dart';
import '../dashboard/dashboard_provider.dart';
import '../onboarding/onboarding_repository.dart';
import '../reports/reports_repository.dart';
import '../transactions/transactions_repository.dart';
import 'credit_card_emi_models.dart';
import 'credit_card_repository.dart';

abstract class CreditCardEmiRepository {
  Future<List<CreditCardEmi>> listEmis(String familyId);

  Future<String> createEmi({
    required String familyId,
    required String creditCardId,
    required String title,
    required int principalPaisa,
    required int monthlyInstallmentPaisa,
    required int totalInstallments,
    int billedInstallments = 0,
    int defaultInterestPaisa = 0,
    String? expenseAccountId,
    String? interestAccountId,
    DateTime? startDate,
    String? sourceEntryId,
    bool reverseFromBill = false,
    String notes = '',
  });

  Future<void> updateEmi({
    required String emiId,
    required String title,
    required int principalPaisa,
    required int monthlyInstallmentPaisa,
    required int totalInstallments,
    required int billedInstallments,
    int defaultInterestPaisa = 0,
    String? expenseAccountId,
    String? interestAccountId,
    String notes = '',
  });

  Future<String?> postInstallment({
    required String emiId,
    required String clientTxId,
    DateTime? entryDate,
    int? installmentPaisa,
    int interestPaisa = 0,
    String? expenseAccountId,
    String? interestAccountId,
    String? description,
  });

  Future<String?> settleEarly({
    required String emiId,
    required String clientTxId,
    DateTime? entryDate,
    int earlyFeePaisa = 0,
  });

  Future<void> deleteEmi(String emiId);
}

class SupabaseCreditCardEmiRepository implements CreditCardEmiRepository {
  SupabaseCreditCardEmiRepository(this._client);

  final SupabaseClient? _client;
  final List<CreditCardEmi> _demoEmis = <CreditCardEmi>[];
  static const Uuid _uuid = Uuid();

  @override
  Future<List<CreditCardEmi>> listEmis(String familyId) async {
    final SupabaseClient? client = _client;
    if (client == null) {
      return List<CreditCardEmi>.unmodifiable(_demoEmis);
    }
    try {
      final List<dynamic> rows = await client
          .from('credit_card_emis')
          .select()
          .eq('family_id', familyId)
          .order('status', ascending: true)
          .order('created_at', ascending: false);
      return rows
          .whereType<Map<dynamic, dynamic>>()
          .map(
            (Map<dynamic, dynamic> r) =>
                CreditCardEmi.fromJson(Map<String, dynamic>.from(r)),
          )
          .toList(growable: false);
    } catch (_) {
      return const <CreditCardEmi>[];
    }
  }

  @override
  Future<String> createEmi({
    required String familyId,
    required String creditCardId,
    required String title,
    required int principalPaisa,
    required int monthlyInstallmentPaisa,
    required int totalInstallments,
    int billedInstallments = 0,
    int defaultInterestPaisa = 0,
    String? expenseAccountId,
    String? interestAccountId,
    DateTime? startDate,
    String? sourceEntryId,
    bool reverseFromBill = false,
    String notes = '',
  }) async {
    final SupabaseClient? client = _client;
    if (client == null) {
      final String id = _uuid.v4();
      _demoEmis.insert(
        0,
        CreditCardEmi(
          id: id,
          familyId: familyId,
          creditCardId: creditCardId,
          cardAccountId: creditCardId,
          expenseAccountId: expenseAccountId,
          interestAccountId: interestAccountId,
          title: title.trim(),
          principalPaisa: principalPaisa,
          monthlyInstallmentPaisa: monthlyInstallmentPaisa,
          defaultInterestPaisa: defaultInterestPaisa,
          totalInstallments: totalInstallments,
          billedInstallments: billedInstallments,
          startDate: startDate ?? DateTime.now(),
          sourceEntryId: sourceEntryId,
          status: billedInstallments >= totalInstallments
              ? 'COMPLETED'
              : 'ACTIVE',
          notes: notes,
        ),
      );
      return id;
    }

    final dynamic res = await client.rpc(
      'create_credit_card_emi',
      params: <String, dynamic>{
        'p_family_id': familyId,
        'p_credit_card_id': creditCardId,
        'p_title': title.trim(),
        'p_principal_paisa': principalPaisa,
        'p_monthly_installment_paisa': monthlyInstallmentPaisa,
        'p_total_installments': totalInstallments,
        'p_billed_installments': billedInstallments,
        'p_default_interest_paisa': defaultInterestPaisa,
        'p_expense_account_id': expenseAccountId,
        'p_interest_account_id': interestAccountId,
        'p_start_date': formatSqlDate(startDate ?? DateTime.now()),
        'p_source_entry_id': sourceEntryId,
        'p_reverse_from_bill': reverseFromBill,
        'p_notes': notes.trim(),
      },
    );
    return res.toString();
  }

  @override
  Future<void> updateEmi({
    required String emiId,
    required String title,
    required int principalPaisa,
    required int monthlyInstallmentPaisa,
    required int totalInstallments,
    required int billedInstallments,
    int defaultInterestPaisa = 0,
    String? expenseAccountId,
    String? interestAccountId,
    String notes = '',
  }) async {
    final SupabaseClient? client = _client;
    if (client == null) {
      final int idx = _demoEmis.indexWhere((CreditCardEmi e) => e.id == emiId);
      if (idx >= 0) {
        final CreditCardEmi cur = _demoEmis[idx];
        _demoEmis[idx] = CreditCardEmi(
          id: cur.id,
          familyId: cur.familyId,
          creditCardId: cur.creditCardId,
          cardAccountId: cur.cardAccountId,
          expenseAccountId: expenseAccountId ?? cur.expenseAccountId,
          interestAccountId: interestAccountId ?? cur.interestAccountId,
          title: title.trim(),
          principalPaisa: principalPaisa,
          monthlyInstallmentPaisa: monthlyInstallmentPaisa,
          defaultInterestPaisa: defaultInterestPaisa,
          totalInstallments: totalInstallments,
          billedInstallments: billedInstallments,
          startDate: cur.startDate,
          sourceEntryId: cur.sourceEntryId,
          status: billedInstallments >= totalInstallments
              ? 'COMPLETED'
              : 'ACTIVE',
          notes: notes.trim(),
        );
      }
      return;
    }

    await client.rpc(
      'update_credit_card_emi',
      params: <String, dynamic>{
        'p_emi_id': emiId,
        'p_title': title.trim(),
        'p_principal_paisa': principalPaisa,
        'p_monthly_installment_paisa': monthlyInstallmentPaisa,
        'p_total_installments': totalInstallments,
        'p_billed_installments': billedInstallments,
        'p_default_interest_paisa': defaultInterestPaisa,
        'p_expense_account_id': expenseAccountId,
        'p_interest_account_id': interestAccountId,
        'p_notes': notes.trim(),
      },
    );
  }

  @override
  Future<String?> postInstallment({
    required String emiId,
    required String clientTxId,
    DateTime? entryDate,
    int? installmentPaisa,
    int interestPaisa = 0,
    String? expenseAccountId,
    String? interestAccountId,
    String? description,
  }) async {
    final SupabaseClient? client = _client;
    if (client == null) {
      final int idx = _demoEmis.indexWhere((CreditCardEmi e) => e.id == emiId);
      if (idx >= 0) {
        final CreditCardEmi cur = _demoEmis[idx];
        final int next = cur.billedInstallments + 1;
        _demoEmis[idx] = CreditCardEmi(
          id: cur.id,
          familyId: cur.familyId,
          creditCardId: cur.creditCardId,
          cardAccountId: cur.cardAccountId,
          expenseAccountId: cur.expenseAccountId,
          interestAccountId: cur.interestAccountId,
          title: cur.title,
          principalPaisa: cur.principalPaisa,
          monthlyInstallmentPaisa: cur.monthlyInstallmentPaisa,
          defaultInterestPaisa: interestPaisa > 0
              ? interestPaisa
              : cur.defaultInterestPaisa,
          totalInstallments: cur.totalInstallments,
          billedInstallments: next,
          startDate: cur.startDate,
          status: next >= cur.totalInstallments ? 'COMPLETED' : 'ACTIVE',
          notes: cur.notes,
        );
      }
      return interestPaisa > 0 ? _uuid.v4() : null;
    }

    final dynamic res = await client.rpc(
      'post_credit_card_emi_installment',
      params: <String, dynamic>{
        'p_emi_id': emiId,
        'p_client_tx_id': clientTxId,
        'p_entry_date': formatSqlDate(entryDate ?? DateTime.now()),
        'p_installment_paisa': installmentPaisa,
        'p_interest_paisa': interestPaisa,
        'p_expense_account_id': expenseAccountId,
        'p_interest_account_id': interestAccountId,
        'p_description': description,
      },
    );
    return res?.toString();
  }

  @override
  Future<String?> settleEarly({
    required String emiId,
    required String clientTxId,
    DateTime? entryDate,
    int earlyFeePaisa = 0,
  }) async {
    final SupabaseClient? client = _client;
    if (client == null) {
      final int idx = _demoEmis.indexWhere((CreditCardEmi e) => e.id == emiId);
      if (idx >= 0) {
        final CreditCardEmi cur = _demoEmis[idx];
        _demoEmis[idx] = CreditCardEmi(
          id: cur.id,
          familyId: cur.familyId,
          creditCardId: cur.creditCardId,
          cardAccountId: cur.cardAccountId,
          expenseAccountId: cur.expenseAccountId,
          interestAccountId: cur.interestAccountId,
          title: cur.title,
          principalPaisa: cur.principalPaisa,
          monthlyInstallmentPaisa: cur.monthlyInstallmentPaisa,
          defaultInterestPaisa: cur.defaultInterestPaisa,
          totalInstallments: cur.totalInstallments,
          billedInstallments: cur.totalInstallments,
          startDate: cur.startDate,
          sourceEntryId: cur.sourceEntryId,
          isDeferredExpense: cur.isDeferredExpense,
          status: 'COMPLETED',
          notes: cur.notes,
        );
      }
      return null;
    }

    final dynamic res = await client.rpc(
      'settle_credit_card_emi_early',
      params: <String, dynamic>{
        'p_emi_id': emiId,
        'p_client_tx_id': clientTxId,
        'p_entry_date': formatSqlDate(entryDate ?? DateTime.now()),
        'p_early_fee_paisa': earlyFeePaisa,
      },
    );
    return res?.toString();
  }

  @override
  Future<void> deleteEmi(String emiId) async {
    final SupabaseClient? client = _client;
    if (client == null) {
      _demoEmis.removeWhere((CreditCardEmi e) => e.id == emiId);
      return;
    }
    await client.rpc(
      'delete_credit_card_emi',
      params: <String, dynamic>{'p_emi_id': emiId},
    );
  }
}

final Provider<CreditCardEmiRepository> creditCardEmiRepositoryProvider =
    Provider<CreditCardEmiRepository>(
      (Ref ref) =>
          SupabaseCreditCardEmiRepository(ref.watch(supabaseClientProvider)),
    );

final FutureProvider<List<CreditCardEmi>> creditCardEmisProvider =
    FutureProvider<List<CreditCardEmi>>((Ref ref) async {
      final ActiveFamilyContext? ctx = await ref.watch(
        currentMembershipProvider.future,
      );
      if (ctx == null) return const <CreditCardEmi>[];
      final CreditCardEmiRepository repository = ref.watch(
        creditCardEmiRepositoryProvider,
      );
      return ref.read(storedCopiesProvider).loadList<CreditCardEmi>(
        ref,
        'copy_emis_${ctx.family.id}',
        fetch: () => repository.listEmis(ctx.family.id),
        encode: (CreditCardEmi e) => e.toJson(),
        decode: CreditCardEmi.fromJson,
      );
    });

void invalidateAfterEmiMutation(WidgetRef ref) {
  ref.invalidate(creditCardEmisProvider);
  ref.invalidate(creditCardsProvider);
  ref.invalidate(familyLedgerMetadataProvider);
  ref.invalidate(dashboardSummaryProvider);
  ref.invalidate(transactionsListProvider);
  ref.invalidate(monthlyReportProvider);
}
