import 'package:flutter/foundation.dart';

import '../../core/l10n/app_strings.dart';

int _asInt(Object? v) => v is num ? v.toInt() : int.tryParse('$v') ?? 0;

DateTime? _asDate(Object? v) {
  if (v is! String || v.isEmpty) {
    return null;
  }
  final DateTime? d = DateTime.tryParse(v);
  return d == null ? null : DateTime(d.year, d.month, d.day);
}

/// One ধার-দেনা event. Codes match the `record_personal_due` RPC.
enum DueAction {
  lend('LEND'),
  collect('COLLECT'),
  depositGive('DEPOSIT_GIVE'),
  depositReceive('DEPOSIT_RECEIVE'),
  borrow('BORROW'),
  repay('REPAY'),
  holdIn('HOLD_IN'),
  holdOut('HOLD_OUT'),
  writeOff('WRITE_OFF'),
  forgiven('FORGIVEN');

  const DueAction(this.code);
  final String code;

  static DueAction fromCode(String? code) => DueAction.values.firstWhere(
    (DueAction a) => a.code == code,
    orElse: () => DueAction.lend,
  );

  /// Write-off and forgiveness move no cash.
  bool get needsCashAccount =>
      this != DueAction.writeOff && this != DueAction.forgiven;

  /// A card can pay out (lend, repay) or have its bill paid by the person
  /// (collect). Matches `record_personal_due`.
  bool get allowsCreditCard =>
      this == DueAction.lend ||
      this == DueAction.repay ||
      this == DueAction.collect;

  /// Actions that reduce an open balance (cannot exceed it).
  bool get reducesBalance => switch (this) {
    DueAction.collect ||
    DueAction.depositReceive ||
    DueAction.repay ||
    DueAction.holdOut ||
    DueAction.writeOff ||
    DueAction.forgiven => true,
    _ => false,
  };

  /// Only lending/borrowing take a "return by" date.
  bool get takesDueDate =>
      this == DueAction.lend ||
      this == DueAction.borrow ||
      this == DueAction.depositGive;

  /// Money comes into our cash (green) or goes out (red).
  bool get isCashIn => switch (this) {
    DueAction.collect ||
    DueAction.depositReceive ||
    DueAction.borrow ||
    DueAction.holdIn => true,
    _ => false,
  };

  String label(AppStrings s) => s.isBengali
      ? switch (this) {
          DueAction.lend => 'ধার দিলাম',
          DueAction.collect => 'ফেরত পেলাম',
          DueAction.depositGive => 'তার কাছে আমানত রাখলাম',
          DueAction.depositReceive => 'রাখা আমানত ফেরত পেলাম',
          DueAction.borrow => 'ধার নিলাম',
          DueAction.repay => 'ফেরত দিলাম',
          DueAction.holdIn => 'আমানত রাখল',
          DueAction.holdOut => 'আমানত ফেরত দিলাম',
          DueAction.writeOff => 'মাফ / অনাদায়ী',
          DueAction.forgiven => 'আমার দেনা মওকুফ',
        }
      : switch (this) {
          DueAction.lend => 'Lent',
          DueAction.collect => 'Got back',
          DueAction.depositGive => 'Left money with them',
          DueAction.depositReceive => 'Got my deposit back',
          DueAction.borrow => 'Borrowed',
          DueAction.repay => 'Paid back',
          DueAction.holdIn => 'Kept their money',
          DueAction.holdOut => 'Returned their money',
          DueAction.writeOff => 'Forgive / write off',
          DueAction.forgiven => 'My debt forgiven',
        };
}

/// A person with their open balances (paisa).
@immutable
class DueContact {
  const DueContact({
    required this.id,
    required this.name,
    this.phone = '',
    this.relation = '',
    this.note = '',
    this.dueDate,
    this.isArchived = false,
    this.receivablePaisa = 0,
    this.payablePaisa = 0,
    this.heldPaisa = 0,
    this.lastActivityDate,
  });

  factory DueContact.fromJson(Map<String, dynamic> j) => DueContact(
    id: j['id'] as String,
    name: (j['name'] as String?) ?? '',
    phone: (j['phone'] as String?) ?? '',
    relation: (j['relation'] as String?) ?? '',
    note: (j['note'] as String?) ?? '',
    dueDate: _asDate(j['due_date']),
    isArchived: (j['is_archived'] as bool?) ?? false,
    receivablePaisa: _asInt(j['receivable_paisa']),
    payablePaisa: _asInt(j['payable_paisa']),
    heldPaisa: _asInt(j['held_paisa']),
    lastActivityDate: _asDate(j['last_activity_date']),
  );

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'name': name,
    'phone': phone,
    'relation': relation,
    'note': note,
    'due_date': dueDate?.toIso8601String(),
    'is_archived': isArchived,
    'receivable_paisa': receivablePaisa,
    'payable_paisa': payablePaisa,
    'held_paisa': heldPaisa,
    'last_activity_date': lastActivityDate?.toIso8601String(),
  };

  final String id;
  final String name;
  final String phone;
  final String relation;
  final String note;
  final DateTime? dueDate;
  final bool isArchived;

  /// They owe us (lent, or our deposit with them).
  final int receivablePaisa;

  /// We owe them (borrowed).
  final int payablePaisa;

  /// Their money kept with us (আমানত).
  final int heldPaisa;
  final DateTime? lastActivityDate;

  bool get isSettled =>
      receivablePaisa == 0 && payablePaisa == 0 && heldPaisa == 0;

  /// Positive: we will get money; negative: we must give.
  int get netPaisa => receivablePaisa - payablePaisa;

  bool isOverdue(DateTime today) =>
      dueDate != null &&
      dueDate!.isBefore(DateTime(today.year, today.month, today.day)) &&
      (receivablePaisa > 0 || payablePaisa > 0);

  bool isDueOn(DateTime day) =>
      dueDate != null &&
      dueDate!.year == day.year &&
      dueDate!.month == day.month &&
      dueDate!.day == day.day &&
      (receivablePaisa > 0 || payablePaisa > 0);

  DueContact copyWith({
    String? name,
    String? phone,
    String? relation,
    String? note,
    DateTime? dueDate,
    bool clearDueDate = false,
    bool? isArchived,
    int? receivablePaisa,
    int? payablePaisa,
    int? heldPaisa,
    DateTime? lastActivityDate,
  }) => DueContact(
    id: id,
    name: name ?? this.name,
    phone: phone ?? this.phone,
    relation: relation ?? this.relation,
    note: note ?? this.note,
    dueDate: clearDueDate ? null : (dueDate ?? this.dueDate),
    isArchived: isArchived ?? this.isArchived,
    receivablePaisa: receivablePaisa ?? this.receivablePaisa,
    payablePaisa: payablePaisa ?? this.payablePaisa,
    heldPaisa: heldPaisa ?? this.heldPaisa,
    lastActivityDate: lastActivityDate ?? this.lastActivityDate,
  );
}

/// One line of a person's history.
@immutable
class DueHistoryItem {
  const DueHistoryItem({
    required this.entryId,
    required this.date,
    required this.action,
    required this.amountPaisa,
    this.description = '',
    this.memberName = '',
    this.accountName = '',
    this.accountId,
  });

  factory DueHistoryItem.fromJson(Map<String, dynamic> j) => DueHistoryItem(
    entryId: j['id'] as String,
    date: _asDate(j['entry_date']) ?? DateTime.now(),
    action: DueAction.fromCode(j['action'] as String?),
    amountPaisa: _asInt(j['amount_paisa']),
    description: (j['description'] as String?) ?? '',
    memberName: (j['attributed_member_name'] as String?) ?? '',
    accountName: (j['other_account_name'] as String?) ?? '',
    accountId: j['other_account_id'] as String?,
  );

  final String entryId;
  final DateTime date;
  final DueAction action;
  final int amountPaisa;
  final String description;
  final String memberName;

  /// Cash/bank/MFS account used (or the write-off category).
  final String accountName;

  /// Id of that account (null from older servers).
  final String? accountId;
}

/// Totals over every person.
@immutable
class DuesSummary {
  const DuesSummary(this.contacts);

  final List<DueContact> contacts;

  int get receivablePaisa =>
      contacts.fold<int>(0, (int s, DueContact c) => s + c.receivablePaisa);
  int get payablePaisa =>
      contacts.fold<int>(0, (int s, DueContact c) => s + c.payablePaisa);
  int get heldPaisa =>
      contacts.fold<int>(0, (int s, DueContact c) => s + c.heldPaisa);

  List<DueContact> get open =>
      contacts.where((DueContact c) => !c.isSettled).toList();
  List<DueContact> get settled =>
      contacts.where((DueContact c) => c.isSettled).toList();

  List<DueContact> overdue(DateTime today) =>
      contacts.where((DueContact c) => c.isOverdue(today)).toList();
}
