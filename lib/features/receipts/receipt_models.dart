import 'package:flutter/foundation.dart';

/// Adds [months] calendar months to [start], clamping to the last valid day of
/// the target month (e.g., Jan 31 + 1 month = Feb 28/29).
DateTime computeWarrantyExpiry(DateTime start, int months) {
  final int totalMonths = (start.year * 12) + (start.month - 1) + months;
  final int targetYear = totalMonths ~/ 12;
  final int targetMonth = (totalMonths % 12) + 1;
  final int maxDay = DateTime(targetYear, targetMonth + 1, 0).day;
  final int targetDay = start.day.clamp(1, maxDay);
  return DateTime(targetYear, targetMonth, targetDay);
}

@immutable
class EntryReceipt {
  const EntryReceipt({
    required this.id,
    required this.familyId,
    this.entryId,
    required this.storagePath,
    this.merchantName,
    required this.amountPaisa,
    required this.entryDate,
    this.warrantyMonths,
    this.warrantyExpiresOn,
    this.note,
    required this.createdBy,
    this.localBytes,
  });

  final String id;
  final String familyId;
  final String? entryId;
  final String storagePath;
  final String? merchantName;
  final int amountPaisa;
  final DateTime entryDate;
  final int? warrantyMonths;
  final DateTime? warrantyExpiresOn;
  final String? note;
  final String createdBy;

  /// Optional in-memory bytes used in Demo Mode / tests.
  final Uint8List? localBytes;

  bool get hasWarranty => warrantyExpiresOn != null;

  WarrantyStatus? warrantyStatus(DateTime todayInput) {
    final DateTime? exp = warrantyExpiresOn;
    if (exp == null) return null;
    final DateTime today =
        DateTime(todayInput.year, todayInput.month, todayInput.day);
    final DateTime expiry = DateTime(exp.year, exp.month, exp.day);
    final int days = expiry.difference(today).inDays;
    return WarrantyStatus(
      expiresOn: expiry,
      daysRemaining: days,
      isExpired: days < 0,
      isExpiringSoon: days >= 0 && days <= 30,
    );
  }

  factory EntryReceipt.fromJson(Map<String, dynamic> json) {
    DateTime? parseDate(Object? v) {
      if (v == null) return null;
      final String s = v.toString().trim();
      if (s.isEmpty) return null;
      final DateTime? d = DateTime.tryParse(s);
      if (d == null) return null;
      return DateTime(d.year, d.month, d.day);
    }

    final DateTime now = DateTime.now();
    return EntryReceipt(
      id: (json['id'] ?? '').toString(),
      familyId: (json['family_id'] ?? '').toString(),
      entryId: json['entry_id'] as String?,
      storagePath: (json['storage_path'] ?? '').toString(),
      merchantName: json['merchant_name'] as String?,
      amountPaisa: (json['amount_paisa'] as num?)?.toInt() ?? 0,
      entryDate:
          parseDate(json['entry_date']) ?? DateTime(now.year, now.month, now.day),
      warrantyMonths: (json['warranty_months'] as num?)?.toInt(),
      warrantyExpiresOn: parseDate(json['warranty_expires_on']),
      note: json['note'] as String?,
      createdBy: (json['created_by'] ?? '').toString(),
    );
  }
}

@immutable
class WarrantyStatus {
  const WarrantyStatus({
    required this.expiresOn,
    required this.daysRemaining,
    required this.isExpired,
    required this.isExpiringSoon,
  });

  final DateTime expiresOn;
  final int daysRemaining;
  final bool isExpired;
  final bool isExpiringSoon;
}
