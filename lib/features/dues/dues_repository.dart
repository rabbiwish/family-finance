import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import '../../core/cache/stored_copies.dart';
import '../../core/l10n/app_strings.dart';
import '../../core/models/accounting_models.dart';
import '../../core/supabase/supabase_client_provider.dart';
import '../dashboard/dashboard_provider.dart';
import '../onboarding/onboarding_repository.dart';
import '../reports/reports_repository.dart';
import '../transactions/transactions_repository.dart';
import 'dues_models.dart';

/// ধার-দেনা data: people, balances, history and recording events.
abstract class DuesRepository {
  Future<List<DueContact>> listContacts(String familyId);

  Future<List<DueHistoryItem>> history(String familyId, String contactId);

  /// Creates (when [contactId] is null) or edits a person. Returns its id.
  Future<String> saveContact({
    required String familyId,
    String? contactId,
    required Map<String, dynamic> data,
  });

  Future<String> record({
    required String familyId,
    required String clientTxId,
    required String contactId,
    required DueAction action,
    required int amountPaisa,
    String? cashAccountId,
    required DateTime date,
    String description = '',
    DateTime? dueDate,
    String? attributedMemberId,
  });

  /// Replaces [entryId] with corrected values (same person and action).
  Future<String> edit({
    required String entryId,
    required String clientTxId,
    required int amountPaisa,
    String? cashAccountId,
    required DateTime date,
    String description = '',
    DateTime? dueDate,
  });

  /// Voids [entryId] (balances go back as if it never happened).
  Future<void> delete(String entryId);

  /// Voids a saved expense and records it as lent to [contactId], in one step.
  /// With [lentPaisa] only that part is lent and the rest stays an expense.
  Future<String> convertExpense({
    required String entryId,
    required String clientTxId,
    required String contactId,
    int? lentPaisa,
  });

  /// Saves one bill in two parts, together or not at all: [lentPaisa] is owed
  /// by [contactId], the rest of [totalPaisa] is an expense in [categoryId].
  /// Returns the expense entry's id.
  Future<String> recordSplitBill({
    required String familyId,
    required String clientTxId,
    required String dueClientTxId,
    required String contactId,
    required String accountId,
    required String categoryId,
    required int totalPaisa,
    required int lentPaisa,
    required DateTime date,
    String description = '',
    DateTime? dueDate,
    String? attributedMemberId,
  });

  /// The person a dues entry belongs to, or null.
  Future<String?> contactIdForEntry(String entryId);
}

class SupabaseDuesRepository implements DuesRepository {
  SupabaseDuesRepository(this._client);

  final SupabaseClient? _client;

  SupabaseClient _require() {
    final SupabaseClient? c = _client;
    if (c == null) {
      throw StateError('SUPABASE_NOT_CONFIGURED');
    }
    return c;
  }

  static List<Map<String, dynamic>> _rows(dynamic raw) => raw is List
      ? raw.map((dynamic r) => Map<String, dynamic>.from(r as Map)).toList()
      : const <Map<String, dynamic>>[];

  @override
  Future<List<DueContact>> listContacts(String familyId) async {
    final SupabaseClient? c = _client;
    if (c == null) {
      return const <DueContact>[];
    }
    final dynamic raw = await c.rpc(
      'list_personal_dues',
      params: <String, dynamic>{'p_family_id': familyId},
    );
    return _rows(raw).map(DueContact.fromJson).toList();
  }

  @override
  Future<List<DueHistoryItem>> history(
    String familyId,
    String contactId,
  ) async {
    final dynamic raw = await _require().rpc(
      'get_personal_due_history',
      params: <String, dynamic>{
        'p_family_id': familyId,
        'p_contact_id': contactId,
      },
    );
    return _rows(raw).map(DueHistoryItem.fromJson).toList();
  }

  @override
  Future<String> saveContact({
    required String familyId,
    String? contactId,
    required Map<String, dynamic> data,
  }) async {
    final dynamic id = await _require().rpc(
      'save_personal_contact',
      params: <String, dynamic>{
        'p_family_id': familyId,
        'p_contact_id': contactId,
        'p_data': data,
      },
    );
    return id as String;
  }

  @override
  Future<String> record({
    required String familyId,
    required String clientTxId,
    required String contactId,
    required DueAction action,
    required int amountPaisa,
    String? cashAccountId,
    required DateTime date,
    String description = '',
    DateTime? dueDate,
    String? attributedMemberId,
  }) async {
    final dynamic id = await _require().rpc(
      'record_personal_due',
      params: <String, dynamic>{
        'p_family_id': familyId,
        'p_client_tx_id': clientTxId,
        'p_contact_id': contactId,
        'p_action': action.code,
        'p_amount_paisa': amountPaisa,
        'p_cash_account_id': cashAccountId,
        'p_entry_date': formatSqlDate(date),
        'p_description': description,
        'p_due_date': dueDate == null ? null : formatSqlDate(dueDate),
        'p_attributed_member_id': attributedMemberId,
      },
    );
    return id as String;
  }

  @override
  Future<String> edit({
    required String entryId,
    required String clientTxId,
    required int amountPaisa,
    String? cashAccountId,
    required DateTime date,
    String description = '',
    DateTime? dueDate,
  }) async {
    final dynamic id = await _require().rpc(
      'edit_personal_due',
      params: <String, dynamic>{
        'p_entry_id': entryId,
        'p_new_client_tx_id': clientTxId,
        'p_amount_paisa': amountPaisa,
        'p_cash_account_id': cashAccountId,
        'p_entry_date': formatSqlDate(date),
        'p_description': description,
        'p_due_date': dueDate == null ? null : formatSqlDate(dueDate),
      },
    );
    return id as String;
  }

  @override
  Future<void> delete(String entryId) async {
    await _require().rpc(
      'void_or_replace_transaction',
      params: <String, dynamic>{'p_entry_id': entryId},
    );
  }

  @override
  Future<String?> contactIdForEntry(String entryId) async {
    final dynamic id = await _require().rpc(
      'get_personal_due_entry_contact',
      params: <String, dynamic>{'p_entry_id': entryId},
    );
    return id as String?;
  }

  @override
  Future<String> convertExpense({
    required String entryId,
    required String clientTxId,
    required String contactId,
    int? lentPaisa,
  }) async {
    final dynamic id = await _require().rpc(
      'convert_expense_to_due',
      params: <String, dynamic>{
        'p_entry_id': entryId,
        'p_client_tx_id': clientTxId,
        'p_contact_id': contactId,
        'p_lent_paisa': lentPaisa,
      },
    );
    return id as String;
  }

  @override
  Future<String> recordSplitBill({
    required String familyId,
    required String clientTxId,
    required String dueClientTxId,
    required String contactId,
    required String accountId,
    required String categoryId,
    required int totalPaisa,
    required int lentPaisa,
    required DateTime date,
    String description = '',
    DateTime? dueDate,
    String? attributedMemberId,
  }) async {
    final dynamic ids = await _require().rpc(
      'record_split_bill',
      params: <String, dynamic>{
        'p_family_id': familyId,
        'p_client_tx_id': clientTxId,
        'p_due_client_tx_id': dueClientTxId,
        'p_contact_id': contactId,
        'p_account_id': accountId,
        'p_category_id': categoryId,
        'p_total_paisa': totalPaisa,
        'p_lent_paisa': lentPaisa,
        'p_entry_date': formatSqlDate(date),
        'p_description': description,
        'p_due_date': dueDate == null ? null : formatSqlDate(dueDate),
        'p_attributed_member_id': attributedMemberId,
      },
    );
    return (ids as Map<dynamic, dynamic>)['expense_entry_id'] as String;
  }
}

/// In-memory version for the offline demo build and widget tests. It keeps
/// balances and history but does not post to the demo ledger.
class InMemoryDuesRepository implements DuesRepository {
  InMemoryDuesRepository({List<DueContact>? seed, this.postExpense}) {
    for (final DueContact c in seed ?? const <DueContact>[]) {
      _contacts[c.id] = c;
    }
  }

  /// Saves the expense part of a split bill in the demo ledger.
  final Future<String> Function(PostTransactionRequest request)? postExpense;

  static const Uuid _uuid = Uuid();
  final Map<String, DueContact> _contacts = <String, DueContact>{};
  final Map<String, List<DueHistoryItem>> _history =
      <String, List<DueHistoryItem>>{};

  @override
  Future<List<DueContact>> listContacts(String familyId) async {
    final List<DueContact> list = _contacts.values.toList()
      ..sort((DueContact a, DueContact b) {
        final DateTime da = a.lastActivityDate ?? DateTime(2000);
        final DateTime db = b.lastActivityDate ?? DateTime(2000);
        return db.compareTo(da);
      });
    return list;
  }

  @override
  Future<List<DueHistoryItem>> history(
    String familyId,
    String contactId,
  ) async {
    final List<DueHistoryItem> items = List<DueHistoryItem>.of(
      _history[contactId] ?? const <DueHistoryItem>[],
    );
    items.sort(
      (DueHistoryItem a, DueHistoryItem b) => b.date.compareTo(a.date),
    );
    return items;
  }

  @override
  Future<String> saveContact({
    required String familyId,
    String? contactId,
    required Map<String, dynamic> data,
  }) async {
    final String name = ((data['name'] as String?) ?? '').trim();
    if (contactId == null) {
      if (name.isEmpty) {
        throw StateError('INVALID_INPUT: Name must be non-blank');
      }
      final String id = _uuid.v4();
      _contacts[id] = DueContact(
        id: id,
        name: name,
        phone: (data['phone'] as String?) ?? '',
        relation: (data['relation'] as String?) ?? '',
        note: (data['note'] as String?) ?? '',
      );
      return id;
    }
    final DueContact? c = _contacts[contactId];
    if (c == null) {
      throw StateError('CONTACT_NOT_FOUND');
    }
    _contacts[contactId] = c.copyWith(
      name: name.isEmpty ? null : name,
      phone: data['phone'] as String?,
      relation: data['relation'] as String?,
      note: data['note'] as String?,
      isArchived: data['is_archived'] as bool?,
    );
    return contactId;
  }

  @override
  Future<String> record({
    required String familyId,
    required String clientTxId,
    required String contactId,
    required DueAction action,
    required int amountPaisa,
    String? cashAccountId,
    required DateTime date,
    String description = '',
    DateTime? dueDate,
    String? attributedMemberId,
  }) async {
    final DueContact? c = _contacts[contactId];
    if (c == null) {
      throw StateError('CONTACT_NOT_FOUND');
    }
    if (amountPaisa <= 0) {
      throw StateError('INVALID_AMOUNT');
    }
    int rec = c.receivablePaisa;
    int pay = c.payablePaisa;
    int held = c.heldPaisa;
    void reduce(int balance) {
      if (amountPaisa > balance) {
        throw StateError('EXCEEDS_BALANCE');
      }
    }

    switch (action) {
      case DueAction.lend:
      case DueAction.depositGive:
        rec += amountPaisa;
      case DueAction.collect:
      case DueAction.depositReceive:
      case DueAction.writeOff:
        reduce(rec);
        rec -= amountPaisa;
      case DueAction.borrow:
        pay += amountPaisa;
      case DueAction.repay:
      case DueAction.forgiven:
        reduce(pay);
        pay -= amountPaisa;
      case DueAction.holdIn:
        held += amountPaisa;
      case DueAction.holdOut:
        reduce(held);
        held -= amountPaisa;
    }
    final bool settledDebts = rec == 0 && pay == 0;
    _contacts[contactId] = c.copyWith(
      receivablePaisa: rec,
      payablePaisa: pay,
      heldPaisa: held,
      lastActivityDate: date,
      dueDate: action.takesDueDate ? dueDate : null,
      clearDueDate: settledDebts,
      isArchived: false,
    );
    final String id = _uuid.v4();
    (_history[contactId] ??= <DueHistoryItem>[]).add(
      DueHistoryItem(
        entryId: id,
        date: date,
        action: action,
        amountPaisa: amountPaisa,
        description: description,
        accountId: cashAccountId,
      ),
    );
    return id;
  }

  ({String contactId, DueHistoryItem item})? _find(String entryId) {
    for (final MapEntry<String, List<DueHistoryItem>> e in _history.entries) {
      for (final DueHistoryItem h in e.value) {
        if (h.entryId == entryId) {
          return (contactId: e.key, item: h);
        }
      }
    }
    return null;
  }

  void _reverse(String contactId, DueHistoryItem item) {
    final DueContact c = _contacts[contactId]!;
    int rec = c.receivablePaisa;
    int pay = c.payablePaisa;
    int held = c.heldPaisa;
    final int a = item.amountPaisa;
    switch (item.action) {
      case DueAction.lend:
      case DueAction.depositGive:
        rec -= a;
      case DueAction.collect:
      case DueAction.depositReceive:
      case DueAction.writeOff:
        rec += a;
      case DueAction.borrow:
        pay -= a;
      case DueAction.repay:
      case DueAction.forgiven:
        pay += a;
      case DueAction.holdIn:
        held -= a;
      case DueAction.holdOut:
        held += a;
    }
    _contacts[contactId] = c.copyWith(
      receivablePaisa: rec,
      payablePaisa: pay,
      heldPaisa: held,
    );
    _history[contactId]?.removeWhere(
      (DueHistoryItem h) => h.entryId == item.entryId,
    );
  }

  @override
  Future<void> delete(String entryId) async {
    final ({String contactId, DueHistoryItem item})? found = _find(entryId);
    if (found == null) {
      throw StateError('ENTRY_NOT_FOUND');
    }
    _reverse(found.contactId, found.item);
  }

  @override
  Future<String> edit({
    required String entryId,
    required String clientTxId,
    required int amountPaisa,
    String? cashAccountId,
    required DateTime date,
    String description = '',
    DateTime? dueDate,
  }) async {
    final ({String contactId, DueHistoryItem item})? found = _find(entryId);
    if (found == null) {
      throw StateError('ENTRY_NOT_FOUND');
    }
    final DueContact before = _contacts[found.contactId]!;
    final List<DueHistoryItem> historyBefore = List<DueHistoryItem>.of(
      _history[found.contactId]!,
    );
    _reverse(found.contactId, found.item);
    try {
      return await record(
        familyId: '',
        clientTxId: clientTxId,
        contactId: found.contactId,
        action: found.item.action,
        amountPaisa: amountPaisa,
        cashAccountId: cashAccountId,
        date: date,
        description: description,
        dueDate: dueDate,
      );
    } catch (_) {
      _contacts[found.contactId] = before;
      _history[found.contactId] = historyBefore;
      rethrow;
    }
  }

  @override
  Future<String?> contactIdForEntry(String entryId) async =>
      _find(entryId)?.contactId;

  /// Not available offline: this version never touches the demo ledger.
  @override
  Future<String> convertExpense({
    required String entryId,
    required String clientTxId,
    required String contactId,
    int? lentPaisa,
  }) async => throw StateError('NOT_CONVERTIBLE');

  @override
  Future<String> recordSplitBill({
    required String familyId,
    required String clientTxId,
    required String dueClientTxId,
    required String contactId,
    required String accountId,
    required String categoryId,
    required int totalPaisa,
    required int lentPaisa,
    required DateTime date,
    String description = '',
    DateTime? dueDate,
    String? attributedMemberId,
  }) async {
    if (lentPaisa <= 0 || lentPaisa >= totalPaisa) {
      throw StateError('INVALID_AMOUNT');
    }
    await record(
      familyId: familyId,
      clientTxId: dueClientTxId,
      contactId: contactId,
      action: DueAction.lend,
      amountPaisa: lentPaisa,
      cashAccountId: accountId,
      date: date,
      description: description,
      dueDate: dueDate,
    );
    return await postExpense?.call(
          PostTransactionRequest(
            familyId: familyId,
            clientTxId: clientTxId,
            entryDate: date,
            txKind: TxKind.expense,
            amountPaisa: totalPaisa - lentPaisa,
            fromAccountId: accountId,
            toAccountId: categoryId,
            description: description,
            attributedMemberId: attributedMemberId,
          ),
        ) ??
        clientTxId;
  }
}

final Provider<DuesRepository> duesRepositoryProvider =
    Provider<DuesRepository>(
      (Ref ref) => SupabaseDuesRepository(ref.watch(supabaseClientProvider)),
    );

/// All people with balances for the active family.
final FutureProvider<DuesSummary> duesProvider = FutureProvider<DuesSummary>((
  Ref ref,
) async {
  final ActiveFamilyContext? membership = await ref.watch(
    currentMembershipProvider.future,
  );
  if (membership == null) {
    throw StateError('NO_ACTIVE_FAMILY');
  }
  final DuesRepository repository = ref.watch(duesRepositoryProvider);
  final List<DueContact> contacts = await ref
      .read(storedCopiesProvider)
      .loadList<DueContact>(
        ref,
        'copy_dues_${membership.family.id}',
        fetch: () => repository.listContacts(membership.family.id),
        encode: (DueContact c) => c.toJson(),
        decode: DueContact.fromJson,
      );
  return DuesSummary(contacts);
}, retry: (int _, Object _) => null);

/// One person's history.
final dueHistoryProvider = FutureProvider.family<List<DueHistoryItem>, String>((
  Ref ref,
  String contactId,
) async {
  final ActiveFamilyContext? membership = await ref.watch(
    currentMembershipProvider.future,
  );
  if (membership == null) {
    throw StateError('NO_ACTIVE_FAMILY');
  }
  return ref
      .watch(duesRepositoryProvider)
      .history(membership.family.id, contactId);
}, retry: (int _, Object _) => null);

/// Refreshes dues and every ledger view a dues entry touches.
void invalidateAfterDueMutation(WidgetRef ref) {
  ref.invalidate(duesProvider);
  ref.invalidate(dueHistoryProvider);
  ref.invalidate(familyLedgerMetadataProvider);
  ref.invalidate(transactionsListProvider);
  ref.invalidate(dashboardSummaryProvider);
  ref.invalidate(monthlyReportProvider);
  ref.invalidate(periodReportProvider);
}

/// Same as [invalidateAfterDueMutation] for code that only holds a container.
void invalidateDuesInContainer(ProviderContainer c) {
  c.invalidate(duesProvider);
  c.invalidate(dueHistoryProvider);
  c.invalidate(familyLedgerMetadataProvider);
  c.invalidate(transactionsListProvider);
  c.invalidate(dashboardSummaryProvider);
  c.invalidate(monthlyReportProvider);
  c.invalidate(periodReportProvider);
}

/// Maps RPC failures to a localized message.
String mapDueError(Object error, AppStrings s) {
  final String msg = error is PostgrestException
      ? error.message
      : error.toString();
  final bool bn = s.isBengali;
  if (msg.contains('EXCEEDS_BALANCE')) {
    return bn
        ? 'টাকার পরিমাণ বাকি থাকা টাকার চেয়ে বেশি'
        : 'The amount is more than what is open';
  }
  if (msg.contains('NOT_CONVERTIBLE')) {
    return bn
        ? 'এই খরচটি ধারে বদলানো যাবে না (একাধিক অংশ আছে বা অন্য হিসাবের সাথে যুক্ত)'
        : 'This expense cannot become a loan (it has several parts or is linked to something else)';
  }
  if (msg.contains('CARD_OVERPAY')) {
    return bn
        ? 'কার্ডে যত বকেয়া আছে তার চেয়ে বেশি দেওয়া যাবে না'
        : 'The amount is more than what is owed on the card';
  }
  if (msg.contains('EDIT_WINDOW_EXPIRED') ||
      msg.contains('FORBIDDEN_OTHER_MEMBER_ENTRY')) {
    return bn
        ? 'সদস্যরা শুধু নিজের এন্ট্রি ২৪ ঘণ্টার মধ্যে বদলাতে পারেন'
        : 'Members can change only their own entries within 24 hours';
  }
  if (msg.contains('MONTH_LOCKED')) {
    return bn
        ? 'নির্বাচিত তারিখটি লক করা মাসের মধ্যে পড়েছে'
        : 'Selected date falls within a locked month';
  }
  if (msg.contains('FORBIDDEN_ACCOUNT_OR_TX')) {
    return bn
        ? 'আপনি শুধু নিজের বা যৌথ অ্যাকাউন্ট ব্যবহার করতে পারবেন'
        : 'You can only use your own or joint accounts';
  }
  if (msg.contains('INVALID_ACCOUNT_PAIRING') ||
      msg.contains('ACCOUNT_NOT_IN_FAMILY')) {
    return bn
        ? 'নগদ, ব্যাংক বা মোবাইল ওয়ালেট অ্যাকাউন্ট বেছে নিন'
        : 'Choose a cash, bank or mobile wallet account';
  }
  if (msg.contains('INVALID_INPUT') || msg.contains('INVALID_AMOUNT')) {
    return bn
        ? 'সব প্রয়োজনীয় তথ্য সঠিকভাবে পূরণ করুন'
        : 'Please fill in all required fields';
  }
  return s.genericError;
}

/// Sample people for the offline demo build.
InMemoryDuesRepository demoDuesRepository({
  Future<String> Function(PostTransactionRequest request)? postExpense,
}) {
  final DateTime now = DateTime.now();
  final DateTime today = DateTime(now.year, now.month, now.day);
  return InMemoryDuesRepository(
    postExpense: postExpense,
    seed: <DueContact>[
      DueContact(
        id: 'demo-due-karim',
        name: 'করিম ভাই',
        relation: 'বন্ধু',
        phone: '01700000000',
        receivablePaisa: 500000,
        dueDate: today.subtract(const Duration(days: 3)),
        lastActivityDate: today.subtract(const Duration(days: 20)),
      ),
      DueContact(
        id: 'demo-due-mama',
        name: 'ছোট মামা',
        relation: 'আত্মীয়',
        payablePaisa: 1000000,
        dueDate: today.add(const Duration(days: 10)),
        lastActivityDate: today.subtract(const Duration(days: 5)),
      ),
      DueContact(
        id: 'demo-due-rina',
        name: 'রিনা আপা',
        heldPaisa: 2000000,
        lastActivityDate: today.subtract(const Duration(days: 2)),
      ),
      DueContact(
        id: 'demo-due-sabbir',
        name: 'সাব্বির',
        lastActivityDate: today.subtract(const Duration(days: 40)),
      ),
    ],
  );
}
