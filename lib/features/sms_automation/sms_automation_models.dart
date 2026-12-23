import 'package:material_ui/material_ui.dart';

import '../../core/models/accounting_models.dart';

/// Base public URL for the iPhone SMS webhook Edge Function.
const String kIphoneSmsWebhookBaseUrl =
    'https://zykgejuawsuouuuhhucf.supabase.co/functions/v1/iphone-sms-webhook';

/// Popular Bangladeshi bank & MFS SMS sender IDs for 1-tap copy in Shortcuts setup.
const List<String> kBdBankSenders = <String>[
  'bKash',
  'Nagad',
  'BRAC BANK',
  'UCB',
  'PUBALI',
  'CITY BANK',
  'DBBL',
  'EBL',
];

@immutable
class SmsWebhookConfig {
  const SmsWebhookConfig({
    required this.token,
    required this.autoPost,
    this.isActive = true,
  });

  final String token;
  final bool autoPost;
  final bool isActive;

  String get webhookUrl => '$kIphoneSmsWebhookBaseUrl?t=$token';

  factory SmsWebhookConfig.fromJson(Map<String, dynamic> json) {
    return SmsWebhookConfig(
      token: (json['token'] as String?) ?? '',
      autoPost: (json['auto_post'] as bool?) ?? false,
      isActive: (json['is_active'] as bool?) ?? true,
    );
  }
}

@immutable
class PendingSmsEntry {
  const PendingSmsEntry({
    required this.id,
    required this.familyId,
    required this.sender,
    required this.rawMessage,
    required this.txKind,
    required this.amountPaisa,
    this.feePaisa = 0,
    this.fromAccountId,
    this.toAccountId,
    this.description = '',
    this.merchant = '',
    required this.entryDate,
    this.status = 'PENDING',
  });

  final String id;
  final String familyId;
  final String sender;
  final String rawMessage;
  final TxKind txKind;
  final int amountPaisa;
  final int feePaisa;
  final String? fromAccountId;
  final String? toAccountId;
  final String description;

  /// Shop name read from the message; empty when there is none.
  final String merchant;
  final DateTime entryDate;
  final String status;

  factory PendingSmsEntry.fromJson(Map<String, dynamic> json) {
    final String rawKind =
        ((json['tx_kind'] as String?) ?? 'EXPENSE').toUpperCase();
    final TxKind kind = rawKind == 'INCOME'
        ? TxKind.income
        : (rawKind == 'TRANSFER' ? TxKind.transfer : TxKind.expense);
    return PendingSmsEntry(
      id: (json['id'] as String?) ?? '',
      familyId: (json['family_id'] as String?) ?? '',
      sender: (json['sender'] as String?) ?? 'iPhone SMS',
      rawMessage: (json['raw_message'] as String?) ?? '',
      txKind: kind,
      amountPaisa: (json['amount_paisa'] as num?)?.toInt() ?? 0,
      feePaisa: (json['fee_paisa'] as num?)?.toInt() ?? 0,
      fromAccountId: json['from_account_id'] as String?,
      toAccountId: json['to_account_id'] as String?,
      description: (json['description'] as String?) ?? '',
      merchant: (json['merchant'] as String?) ?? '',
      entryDate: DateTime.tryParse((json['entry_date'] as String?) ?? '') ??
          DateTime.now(),
      status: (json['status'] as String?) ?? 'PENDING',
    );
  }
}

/// One waiting message to check against the ledger.
@immutable
class MessageReviewItem {
  const MessageReviewItem({
    required this.key,
    required this.txKind,
    required this.amountPaisa,
    required this.entryDate,
    this.merchant = '',
    this.messageId,
  });

  final String key;
  final TxKind txKind;
  final int amountPaisa;
  final DateTime entryDate;
  final String merchant;

  /// Row id of a cloud message, so it is not compared with itself.
  final String? messageId;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'key': key,
    'tx_kind': txKind.dbValue,
    'amount_paisa': amountPaisa,
    'entry_date':
        '${entryDate.year.toString().padLeft(4, '0')}-'
        '${entryDate.month.toString().padLeft(2, '0')}-'
        '${entryDate.day.toString().padLeft(2, '0')}',
    'merchant': merchant,
    'message_id': messageId,
  };
}

/// What the ledger knows about a waiting message.
@immutable
class MessageHint {
  const MessageHint({this.categoryAccountId, this.duplicate});

  /// Category last used for the same shop.
  final String? categoryAccountId;
  final MessageDuplicate? duplicate;

  factory MessageHint.fromJson(Map<String, dynamic> json) {
    final dynamic dup = json['duplicate'];
    return MessageHint(
      categoryAccountId: json['category_account_id'] as String?,
      duplicate: dup is Map
          ? MessageDuplicate.fromJson(Map<String, dynamic>.from(dup))
          : null,
    );
  }
}

/// Another message or saved entry with the same amount within a day.
@immutable
class MessageDuplicate {
  const MessageDuplicate({
    required this.id,
    required this.isEntry,
    required this.entryDate,
    this.description = '',
  });

  final String id;

  /// `true` for a saved entry, `false` for another waiting message.
  final bool isEntry;
  final DateTime entryDate;
  final String description;

  factory MessageDuplicate.fromJson(Map<String, dynamic> json) {
    return MessageDuplicate(
      id: (json['id'] as String?) ?? '',
      isEntry: json['kind'] == 'ENTRY',
      entryDate:
          DateTime.tryParse((json['entry_date'] as String?) ?? '') ??
          DateTime.now(),
      description: (json['description'] as String?) ?? '',
    );
  }
}
