import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import '../../core/cache/stored_copies.dart';
import '../../core/l10n/app_strings.dart';
import '../../core/models/accounting_models.dart';
import '../../core/money/paisa_formatter.dart';
import '../../core/supabase/supabase_client_provider.dart';
import '../dashboard/dashboard_provider.dart';
import '../notifications/push_notification_service.dart';
import '../onboarding/onboarding_repository.dart';
import '../reports/reports_repository.dart';
import '../transactions/transactions_repository.dart';
import 'recurring_bill_models.dart';

class RecurringBillRepository {
  RecurringBillRepository(this._client, {this.txRepo});

  final SupabaseClient? _client;
  final TransactionsRepository? txRepo;
  bool get demoMode => _client == null;
  static const Uuid _uuid = Uuid();

  /// In-memory demo bills for Demo Mode & tests.
  final List<RecurringBill> _demoBills = <RecurringBill>[];
  bool _demoSeeded = false;

  Future<void> _ensureDemoSeeded(
    String familyId, {
    List<FamilyAccount>? accounts,
  }) async {
    if (_demoSeeded) return;
    _demoSeeded = true;
    final List<FamilyAccount> resolved = accounts ??
        (txRepo != null
            ? (await txRepo!.fetchLedgerMetadata(familyId)).accounts
            : const <FamilyAccount>[]);
    if (resolved.isEmpty) return;
    String? pickCategory(List<String> keywords) {
      for (final FamilyAccount a in resolved) {
        if (a.accountType == AccountType.expense) {
          final String lower = a.name.toLowerCase();
          if (keywords.any((String k) => lower.contains(k))) {
            return a.id;
          }
        }
      }
      return resolved
          .where((FamilyAccount a) => a.accountType == AccountType.expense)
          .firstOrNull
          ?.id;
    }

    final String? payAcc = resolved
        .where(
          (FamilyAccount a) =>
              a.accountType == AccountType.asset &&
              (a.subtype == AccountSubtype.bank ||
                  a.subtype == AccountSubtype.cash ||
                  a.subtype == AccountSubtype.mfs),
        )
        .firstOrNull
        ?.id;
    if (payAcc == null) return;

    final DateTime now = DateTime.now();
    final String? rentCat = pickCategory(<String>['বাসা', 'ভাড়া', 'rent']);
    final String? elecCat = pickCategory(<String>['বিদ্যুৎ', 'electric']);
    if (rentCat != null) {
      _demoBills.add(
        RecurringBill(
          id: 'demo-bill-rent',
          familyId: familyId,
          title: 'বাসা ভাড়া',
          amountPaisa: 2500000,
          categoryAccountId: rentCat,
          paymentAccountId: payAcc,
          frequency: RecurringFrequency.monthly,
          dueDay: (now.day + 1).clamp(1, 28),
          remindDaysBefore: 2,
          createdBy: 'demo-user-head',
        ),
      );
    }
    if (elecCat != null) {
      _demoBills.add(
        RecurringBill(
          id: 'demo-bill-electric',
          familyId: familyId,
          title: 'বিদ্যুৎ বিল',
          amountPaisa: 320000,
          categoryAccountId: elecCat,
          paymentAccountId: payAcc,
          frequency: RecurringFrequency.monthly,
          dueDay: 10,
          remindDaysBefore: 1,
          lastPaidOn: DateTime(now.year, now.month, 10),
          createdBy: 'demo-user-head',
        ),
      );
    }
  }

  Future<List<RecurringBill>> fetchBills(
    String familyId, {
    List<FamilyAccount>? demoAccounts,
  }) async {
    if (demoMode || _client == null) {
      await _ensureDemoSeeded(familyId, accounts: demoAccounts);
      return List<RecurringBill>.unmodifiable(_demoBills);
    }

    final List<dynamic> rows = await _client
        .from('recurring_bills')
        .select()
        .eq('family_id', familyId)
        .order('is_active', ascending: false)
        .order('due_day', ascending: true)
        .order('title', ascending: true);

    return rows
        .map(
          (dynamic r) =>
              RecurringBill.fromJson(Map<String, dynamic>.from(r as Map)),
        )
        .toList(growable: false);
  }

  Future<RecurringBill> createBill({
    required String familyId,
    required String title,
    required int amountPaisa,
    required String categoryAccountId,
    required String paymentAccountId,
    required RecurringFrequency frequency,
    required int dueDay,
    int? dueMonth,
    int remindDaysBefore = 1,
    String? note,
    bool startFromNextCycle = false,
  }) async {
    final String cleanTitle = title.trim();
    final String? cleanNote =
        (note != null && note.trim().isNotEmpty) ? note.trim() : null;
    final DateTime? initialLastPaid =
        startFromNextCycle ? DateTime.now() : null;

    if (demoMode || _client == null) {
      await _ensureDemoSeeded(familyId);
      final RecurringBill created = RecurringBill(
        id: _uuid.v4(),
        familyId: familyId,
        title: cleanTitle,
        amountPaisa: amountPaisa,
        categoryAccountId: categoryAccountId,
        paymentAccountId: paymentAccountId,
        frequency: frequency,
        dueDay: dueDay,
        dueMonth: frequency == RecurringFrequency.yearly ? (dueMonth ?? 1) : null,
        remindDaysBefore: remindDaysBefore,
        note: cleanNote,
        isActive: true,
        lastPaidOn: initialLastPaid,
        createdBy: 'demo-user-head',
      );
      _demoBills.add(created);
      return created;
    }

    final String userId = _client.auth.currentUser?.id ?? '';
    final Map<String, dynamic> row = await _client
        .from('recurring_bills')
        .insert(<String, dynamic>{
          'family_id': familyId,
          'title': cleanTitle,
          'amount_paisa': amountPaisa,
          'category_account_id': categoryAccountId,
          'payment_account_id': paymentAccountId,
          'frequency': frequency.code,
          'due_day': dueDay,
          'due_month':
              frequency == RecurringFrequency.yearly ? (dueMonth ?? 1) : null,
          'remind_days_before': remindDaysBefore,
          'note': cleanNote,
          'is_active': true,
          if (initialLastPaid != null)
            'last_paid_on': formatSqlDate(initialLastPaid),
          'created_by': userId,
        })
        .select()
        .single();
    return RecurringBill.fromJson(row);
  }

  /// Marks the current billing cycle as skipped/already paid without posting
  /// any ledger transaction, pushing the next due date to next month/cycle.
  Future<void> skipCurrentCycle(RecurringBill bill) async {
    final DateTime today = DateTime.now();
    if (demoMode || _client == null) {
      final int idx =
          _demoBills.indexWhere((RecurringBill b) => b.id == bill.id);
      if (idx >= 0) {
        _demoBills[idx] = _demoBills[idx].copyWith(lastPaidOn: today);
      }
      return;
    }
    await _client
        .from('recurring_bills')
        .update(<String, dynamic>{
          'last_paid_on': formatSqlDate(today),
          'updated_at': today.toUtc().toIso8601String(),
        })
        .eq('id', bill.id);
  }

  Future<RecurringBill> updateBill(RecurringBill bill) async {
    if (demoMode || _client == null) {
      final int idx = _demoBills.indexWhere((RecurringBill b) => b.id == bill.id);
      if (idx >= 0) {
        _demoBills[idx] = bill;
      }
      return bill;
    }

    final Map<String, dynamic> row = await _client
        .from('recurring_bills')
        .update(<String, dynamic>{
          'title': bill.title.trim(),
          'amount_paisa': bill.amountPaisa,
          'category_account_id': bill.categoryAccountId,
          'payment_account_id': bill.paymentAccountId,
          'frequency': bill.frequency.code,
          'due_day': bill.dueDay,
          'due_month': bill.frequency == RecurringFrequency.yearly
              ? (bill.dueMonth ?? 1)
              : null,
          'remind_days_before': bill.remindDaysBefore,
          'note': (bill.note != null && bill.note!.trim().isNotEmpty)
              ? bill.note!.trim()
              : null,
          'is_active': bill.isActive,
          'updated_at': DateTime.now().toUtc().toIso8601String(),
        })
        .eq('id', bill.id)
        .select()
        .single();
    return RecurringBill.fromJson(row);
  }

  Future<void> deleteBill(String billId) async {
    if (demoMode || _client == null) {
      _demoBills.removeWhere((RecurringBill b) => b.id == billId);
      return;
    }
    await _client.from('recurring_bills').delete().eq('id', billId);
  }

  Future<String> payBill({
    required RecurringBill bill,
    required DateTime entryDate,
    int? overrideAmountPaisa,
    String? overridePaymentAccountId,
    String? attributedMemberId,
    String? note,
    List<FundingSplitInput>? fundingSplits,
  }) async {
    final String clientTxId = _uuid.v4();
    final int amount = overrideAmountPaisa ?? bill.amountPaisa;
    final String payAcc = overridePaymentAccountId ?? bill.paymentAccountId;
    final String desc = (note != null && note.trim().isNotEmpty)
        ? note.trim()
        : (bill.note != null && bill.note!.trim().isNotEmpty
            ? bill.note!.trim()
            : bill.title);

    if (demoMode || _client == null) {
      final TransactionsRepository? repo = txRepo;
      final String entryId = repo != null
          ? await repo.postTransaction(
              PostTransactionRequest(
                familyId: bill.familyId,
                clientTxId: clientTxId,
                txKind: TxKind.expense,
                amountPaisa: amount,
                fromAccountId: payAcc,
                toAccountId: bill.categoryAccountId,
                entryDate: entryDate,
                attributedMemberId: attributedMemberId,
                description: desc,
                fundingSplits: fundingSplits,
              ),
            )
          : clientTxId;
      final int idx = _demoBills.indexWhere((RecurringBill b) => b.id == bill.id);
      if (idx >= 0) {
        _demoBills[idx] = _demoBills[idx].copyWith(
          lastPaidOn: DateTime(entryDate.year, entryDate.month, entryDate.day),
          lastPaidEntryId: entryId,
        );
      }
      return entryId;
    }

    final String isoDate =
        '${entryDate.year.toString().padLeft(4, '0')}-'
        '${entryDate.month.toString().padLeft(2, '0')}-'
        '${entryDate.day.toString().padLeft(2, '0')}';

    final dynamic raw = await _client.rpc(
      'pay_recurring_bill',
      params: <String, dynamic>{
        'p_bill_id': bill.id,
        'p_client_tx_id': clientTxId,
        'p_entry_date': isoDate,
        'p_override_amount_paisa': overrideAmountPaisa,
        'p_override_payment_account_id': overridePaymentAccountId,
        'p_attributed_member_id': attributedMemberId,
        'p_note': desc,
        'p_funding_splits':
            fundingSplits?.map((FundingSplitInput s) => s.toJson()).toList(),
      },
    );
    final Map<String, dynamic> map = Map<String, dynamic>.from(raw as Map);
    return (map['entry_id'] ?? '').toString();
  }
}

final Provider<RecurringBillRepository> recurringBillRepositoryProvider =
    Provider<RecurringBillRepository>((Ref ref) {
  final SupabaseClient? client = ref.watch(supabaseClientProvider);
  final TransactionsRepository txRepo = ref.watch(transactionsRepositoryProvider);
  return RecurringBillRepository(client, txRepo: txRepo);
});

final FutureProvider<List<RecurringBill>> recurringBillsProvider =
    FutureProvider<List<RecurringBill>>((Ref ref) async {
  final ActiveFamilyContext? membership =
      await ref.watch(currentMembershipProvider.future);
  if (membership == null) {
    return const <RecurringBill>[];
  }
  final List<FamilyAccount>? cachedAccounts =
      ref.read(familyLedgerMetadataProvider).value?.accounts;
  final RecurringBillRepository repository = ref.watch(
    recurringBillRepositoryProvider,
  );
  final List<RecurringBill> bills = await ref
      .read(storedCopiesProvider)
      .loadList<RecurringBill>(
        ref,
        'copy_bills_${membership.family.id}',
        fetch: () => repository.fetchBills(
          membership.family.id,
          demoAccounts: cachedAccounts,
        ),
        encode: (RecurringBill b) => b.toJson(),
        decode: RecurringBill.fromJson,
      );

  // Best-effort local notification sync on Android for upcoming bill dates.
  final AppLocale locale = ref.read(appLocaleProvider);
  final bool bn = locale == AppLocale.bn;
  final String symbol = membership.family.currencySymbol;
  final DateTime today = DateTime.now();
  final List<({DateTime date, String title, String body})> reminders =
      <({DateTime date, String title, String body})>[];

  for (final RecurringBill bill in bills) {
    if (!bill.isActive) continue;
    final RecurringBillStatus status = computeRecurringBillStatus(bill, today);
    final String amt = bill.isVariableAmount
        ? (bn ? 'ভেরিয়েবল বিল' : 'Variable bill')
        : PaisaFormatter.format(
            bill.amountPaisa,
            symbol: symbol,
            locale: locale,
          );
    if (bill.remindDaysBefore > 0) {
      final DateTime leadDate = status.nextDueDate.subtract(
        Duration(days: bill.remindDaysBefore),
      );
      reminders.add((
        date: leadDate,
        title: bn ? 'আসন্ন বিল: ${bill.title}' : 'Upcoming bill: ${bill.title}',
        body: bn
            ? '${bill.title} ($amt) — ${bill.remindDaysBefore} দিন পর পরিশোধের তারিখ।'
            : '${bill.title} ($amt) is due in ${bill.remindDaysBefore} day(s).',
      ));
    }
    reminders.add((
      date: status.nextDueDate,
      title: bn ? 'আজকের বিল: ${bill.title}' : 'Bill due today: ${bill.title}',
      body: bn
          ? '${bill.title} ($amt) আজ পরিশোধের তারিখ। ১-ট্যাপে এন্ট্রি দিন।'
          : '${bill.title} ($amt) is due today. Tap to pay.',
    ));
  }
  unawaited(
    ref
        .read(pushNotificationServiceProvider)
        .scheduleRecurringBillReminders(reminders),
  );

  return bills;
});

/// Helper to refresh all ledger + recurring bill views after paying a bill.
void invalidateAfterRecurringBillPayment(WidgetRef ref) {
  ref.invalidate(recurringBillsProvider);
  ref.invalidate(familyLedgerMetadataProvider);
  ref.invalidate(dashboardSummaryProvider);
  ref.invalidate(transactionsListProvider);
  ref.invalidate(monthlyReportProvider);
  ref.invalidate(periodReportProvider);
}
