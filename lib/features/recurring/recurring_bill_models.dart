import 'package:flutter/foundation.dart';

import '../../core/l10n/app_strings.dart';

enum RecurringFrequency {
  weekly('WEEKLY'),
  monthly('MONTHLY'),
  yearly('YEARLY');

  const RecurringFrequency(this.code);
  final String code;

  static RecurringFrequency fromCode(String? raw) {
    switch (raw?.toUpperCase()) {
      case 'WEEKLY':
        return RecurringFrequency.weekly;
      case 'YEARLY':
        return RecurringFrequency.yearly;
      case 'MONTHLY':
      default:
        return RecurringFrequency.monthly;
    }
  }

  String label(AppLocale locale) {
    final bool bn = locale == AppLocale.bn;
    switch (this) {
      case RecurringFrequency.weekly:
        return bn ? 'সাপ্তাহিক' : 'Weekly';
      case RecurringFrequency.monthly:
        return bn ? 'মাসিক' : 'Monthly';
      case RecurringFrequency.yearly:
        return bn ? 'বাৎসরিক' : 'Yearly';
    }
  }
}

@immutable
class RecurringBill {
  const RecurringBill({
    required this.id,
    required this.familyId,
    required this.title,
    required this.amountPaisa,
    required this.categoryAccountId,
    required this.paymentAccountId,
    required this.frequency,
    required this.dueDay,
    this.dueMonth,
    this.remindDaysBefore = 1,
    this.note,
    this.isActive = true,
    this.lastPaidOn,
    this.lastPaidEntryId,
    required this.createdBy,
  });

  final String id;
  final String familyId;
  final String title;
  final int amountPaisa;
  final String categoryAccountId;
  final String paymentAccountId;
  final RecurringFrequency frequency;

  /// For `monthly`/`yearly`: day of month (1–31). For `weekly`: ISO weekday
  /// (`DateTime.monday` = 1 .. `DateTime.sunday` = 7).
  final int dueDay;

  /// Used for `yearly` (1–12).
  final int? dueMonth;

  /// Days before the due date to remind (0–14).
  final int remindDaysBefore;
  final String? note;
  final bool isActive;
  final DateTime? lastPaidOn;
  final String? lastPaidEntryId;
  final String createdBy;

  /// True when the user left the amount blank (stored as `0`) so the actual
  /// amount is entered each cycle at payment time (e.g. electricity/gas bills).
  bool get isVariableAmount => amountPaisa <= 0;

  factory RecurringBill.fromJson(Map<String, dynamic> json) {
    DateTime? parseDate(Object? v) {
      if (v == null) return null;
      final String s = v.toString().trim();
      if (s.isEmpty) return null;
      final DateTime? parsed = DateTime.tryParse(s);
      if (parsed == null) return null;
      return DateTime(parsed.year, parsed.month, parsed.day);
    }

    return RecurringBill(
      id: (json['id'] ?? '').toString(),
      familyId: (json['family_id'] ?? '').toString(),
      title: (json['title'] ?? '').toString(),
      amountPaisa: (json['amount_paisa'] as num?)?.toInt() ?? 0,
      categoryAccountId: (json['category_account_id'] ?? '').toString(),
      paymentAccountId: (json['payment_account_id'] ?? '').toString(),
      frequency: RecurringFrequency.fromCode(json['frequency'] as String?),
      dueDay: (json['due_day'] as num?)?.toInt() ?? 1,
      dueMonth: (json['due_month'] as num?)?.toInt(),
      remindDaysBefore: (json['remind_days_before'] as num?)?.toInt() ?? 1,
      note: json['note'] as String?,
      isActive: (json['is_active'] as bool?) ?? true,
      lastPaidOn: parseDate(json['last_paid_on']),
      lastPaidEntryId: json['last_paid_entry_id'] as String?,
      createdBy: (json['created_by'] ?? '').toString(),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'family_id': familyId,
    'title': title,
    'amount_paisa': amountPaisa,
    'category_account_id': categoryAccountId,
    'payment_account_id': paymentAccountId,
    'frequency': frequency.code,
    'due_day': dueDay,
    'due_month': dueMonth,
    'remind_days_before': remindDaysBefore,
    'note': note,
    'is_active': isActive,
    'last_paid_on': lastPaidOn?.toIso8601String(),
    'last_paid_entry_id': lastPaidEntryId,
    'created_by': createdBy,
  };

  RecurringBill copyWith({
    String? title,
    int? amountPaisa,
    String? categoryAccountId,
    String? paymentAccountId,
    RecurringFrequency? frequency,
    int? dueDay,
    int? dueMonth,
    bool clearDueMonth = false,
    int? remindDaysBefore,
    String? note,
    bool clearNote = false,
    bool? isActive,
    DateTime? lastPaidOn,
    String? lastPaidEntryId,
  }) {
    return RecurringBill(
      id: id,
      familyId: familyId,
      title: title ?? this.title,
      amountPaisa: amountPaisa ?? this.amountPaisa,
      categoryAccountId: categoryAccountId ?? this.categoryAccountId,
      paymentAccountId: paymentAccountId ?? this.paymentAccountId,
      frequency: frequency ?? this.frequency,
      dueDay: dueDay ?? this.dueDay,
      dueMonth: clearDueMonth ? null : (dueMonth ?? this.dueMonth),
      remindDaysBefore: remindDaysBefore ?? this.remindDaysBefore,
      note: clearNote ? null : (note ?? this.note),
      isActive: isActive ?? this.isActive,
      lastPaidOn: lastPaidOn ?? this.lastPaidOn,
      lastPaidEntryId: lastPaidEntryId ?? this.lastPaidEntryId,
      createdBy: createdBy,
    );
  }
}

@immutable
class RecurringBillStatus {
  const RecurringBillStatus({
    required this.cycleDueDate,
    required this.nextDueDate,
    required this.isPaidThisCycle,
    required this.isOverdue,
    required this.daysUntilDue,
  });

  /// Due date of the current billing cycle (e.g. this month's due day).
  final DateTime cycleDueDate;

  /// Next unpaid due date (equals [cycleDueDate] when unpaid; next cycle when
  /// already paid).
  final DateTime nextDueDate;

  final bool isPaidThisCycle;
  final bool isOverdue;

  /// Days from `today` to [nextDueDate]; negative when overdue.
  final int daysUntilDue;

  /// Whether this bill should surface on the Home To-Do card.
  bool shouldHighlightOnHome(int remindDaysBefore) {
    if (isPaidThisCycle) return false;
    if (isOverdue) return true;
    final int window = remindDaysBefore > 5 ? remindDaysBefore : 5;
    return daysUntilDue <= window;
  }
}

int _daysInMonth(int year, int month) => DateTime(year, month + 1, 0).day;

DateTime _clampedDate(int year, int month, int day) {
  final int maxDay = _daysInMonth(year, month);
  final int d = day.clamp(1, maxDay);
  return DateTime(year, month, d);
}

/// Pure status calculation for a [RecurringBill] relative to [today].
RecurringBillStatus computeRecurringBillStatus(
  RecurringBill bill,
  DateTime todayInput,
) {
  final DateTime today = DateTime(
    todayInput.year,
    todayInput.month,
    todayInput.day,
  );
  final DateTime? paid = bill.lastPaidOn == null
      ? null
      : DateTime(
          bill.lastPaidOn!.year,
          bill.lastPaidOn!.month,
          bill.lastPaidOn!.day,
        );

  late final DateTime cycleStart;
  late final DateTime cycleEnd;
  late final DateTime cycleDue;
  late final DateTime nextCycleDue;

  switch (bill.frequency) {
    case RecurringFrequency.weekly:
      // ISO week: Monday (1) .. Sunday (7).
      final int offsetFromMonday = today.weekday - DateTime.monday;
      cycleStart = today.subtract(Duration(days: offsetFromMonday));
      cycleEnd = cycleStart.add(const Duration(days: 6));
      final int targetWeekday = bill.dueDay.clamp(1, 7);
      cycleDue = cycleStart.add(Duration(days: targetWeekday - 1));
      nextCycleDue = cycleDue.add(const Duration(days: 7));
      break;
    case RecurringFrequency.monthly:
      cycleStart = DateTime(today.year, today.month, 1);
      cycleEnd = DateTime(today.year, today.month, _daysInMonth(today.year, today.month));
      cycleDue = _clampedDate(today.year, today.month, bill.dueDay);
      final int nextYear = today.month == 12 ? today.year + 1 : today.year;
      final int nextMonth = today.month == 12 ? 1 : today.month + 1;
      nextCycleDue = _clampedDate(nextYear, nextMonth, bill.dueDay);
      break;
    case RecurringFrequency.yearly:
      final int m = (bill.dueMonth ?? 1).clamp(1, 12);
      cycleStart = DateTime(today.year, 1, 1);
      cycleEnd = DateTime(today.year, 12, 31);
      cycleDue = _clampedDate(today.year, m, bill.dueDay);
      nextCycleDue = _clampedDate(today.year + 1, m, bill.dueDay);
      break;
  }

  final bool isPaidThisCycle =
      paid != null && !paid.isBefore(cycleStart) && !paid.isAfter(cycleEnd);

  final DateTime nextDue = isPaidThisCycle ? nextCycleDue : cycleDue;
  final int daysUntil = nextDue.difference(today).inDays;
  final bool isOverdue = !isPaidThisCycle && daysUntil < 0;

  return RecurringBillStatus(
    cycleDueDate: cycleDue,
    nextDueDate: nextDue,
    isPaidThisCycle: isPaidThisCycle,
    isOverdue: isOverdue,
    daysUntilDue: daysUntil,
  );
}

String weekdayLabel(int weekday, AppLocale locale) {
  final bool bn = locale == AppLocale.bn;
  const List<String> bnNames = <String>[
    'সোমবার',
    'মঙ্গলবার',
    'বুধবার',
    'বৃহস্পতিবার',
    'শুক্রবার',
    'শনিবার',
    'রবিবার',
  ];
  const List<String> enNames = <String>[
    'Monday',
    'Tuesday',
    'Wednesday',
    'Thursday',
    'Friday',
    'Saturday',
    'Sunday',
  ];
  final int idx = (weekday - 1).clamp(0, 6);
  return bn ? bnNames[idx] : enNames[idx];
}
