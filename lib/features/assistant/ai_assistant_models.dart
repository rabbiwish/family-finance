import 'package:flutter/foundation.dart';

enum AssistantActionType {
  transaction('TRANSACTION'),
  shoppingList('SHOPPING_LIST'),
  project('PROJECT'),
  personalDue('PERSONAL_DUE'),
  dreamGoal('DREAM_GOAL');

  const AssistantActionType(this.code);
  final String code;

  static AssistantActionType fromCode(String? raw) {
    switch ((raw ?? '').toUpperCase()) {
      case 'SHOPPING_LIST':
        return AssistantActionType.shoppingList;
      case 'PROJECT':
        return AssistantActionType.project;
      case 'PERSONAL_DUE':
        return AssistantActionType.personalDue;
      case 'DREAM_GOAL':
        return AssistantActionType.dreamGoal;
      default:
        return AssistantActionType.transaction;
    }
  }
}

@immutable
class AssistantHighlight {
  const AssistantHighlight({
    required this.label,
    required this.value,
    this.tone = 'neutral',
  });

  final String label;
  final String value;
  final String tone;

  factory AssistantHighlight.fromJson(Map<String, dynamic> json) {
    return AssistantHighlight(
      label: (json['label'] ?? '').toString(),
      value: (json['value'] ?? '').toString(),
      tone: (json['tone'] ?? 'neutral').toString(),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'label': label,
    'value': value,
    'tone': tone,
  };
}

@immutable
class AssistantShoppingItem {
  const AssistantShoppingItem({
    required this.name,
    this.quantity = '',
    this.categoryId = '',
    this.estimatedPaisa = 0,
  });

  final String name;
  final String quantity;
  final String categoryId;
  final int estimatedPaisa;

  factory AssistantShoppingItem.fromJson(Map<String, dynamic> json) {
    return AssistantShoppingItem(
      name: (json['name'] ?? '').toString().trim(),
      quantity: (json['quantity'] ?? '').toString().trim(),
      categoryId: (json['category_id'] ?? '').toString().trim(),
      estimatedPaisa: (json['estimated_paisa'] as num?)?.toInt() ?? 0,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'name': name,
    'quantity': quantity,
    'category_id': categoryId,
    'estimated_paisa': estimatedPaisa,
  };
}

@immutable
class AssistantAction {
  const AssistantAction({
    required this.actionType,
    required this.title,
    this.txKind = 'EXPENSE',
    this.amountPaisa = 0,
    this.feePaisa = 0,
    this.fromAccountId = '',
    this.toAccountId = '',
    this.categoryId = '',
    this.attributedMemberId = '',
    this.entryDate = '',
    this.note = '',
    this.dueAction = 'LEND',
    this.personName = '',
    this.emoji = '🌟',
    this.shoppingItems = const <AssistantShoppingItem>[],
    this.status = 'pending',
  });

  final AssistantActionType actionType;
  final String title;
  final String txKind;
  final int amountPaisa;
  final int feePaisa;
  final String fromAccountId;
  final String toAccountId;
  final String categoryId;
  final String attributedMemberId;
  final String entryDate;
  final String note;
  final String dueAction;
  final String personName;
  final String emoji;
  final List<AssistantShoppingItem> shoppingItems;
  final String status; // 'pending' | 'executed' | 'dismissed'

  bool get isExecuted => status == 'executed';
  bool get isDismissed => status == 'dismissed';

  AssistantAction copyWith({
    String? title,
    String? txKind,
    int? amountPaisa,
    int? feePaisa,
    String? fromAccountId,
    String? toAccountId,
    String? categoryId,
    String? entryDate,
    String? note,
    String? dueAction,
    String? personName,
    String? status,
  }) {
    return AssistantAction(
      actionType: actionType,
      title: title ?? this.title,
      txKind: txKind ?? this.txKind,
      amountPaisa: amountPaisa ?? this.amountPaisa,
      feePaisa: feePaisa ?? this.feePaisa,
      fromAccountId: fromAccountId ?? this.fromAccountId,
      toAccountId: toAccountId ?? this.toAccountId,
      categoryId: categoryId ?? this.categoryId,
      attributedMemberId: attributedMemberId,
      entryDate: entryDate ?? this.entryDate,
      note: note ?? this.note,
      dueAction: dueAction ?? this.dueAction,
      personName: personName ?? this.personName,
      emoji: emoji,
      shoppingItems: shoppingItems,
      status: status ?? this.status,
    );
  }

  factory AssistantAction.fromJson(Map<String, dynamic> json) {
    final List<AssistantShoppingItem> items = <AssistantShoppingItem>[];
    final dynamic rawItems = json['shopping_items'];
    if (rawItems is List) {
      for (final dynamic it in rawItems) {
        if (it is Map) {
          final AssistantShoppingItem parsed = AssistantShoppingItem.fromJson(
            Map<String, dynamic>.from(it),
          );
          if (parsed.name.isNotEmpty) {
            items.add(parsed);
          }
        }
      }
    }

    return AssistantAction(
      actionType: AssistantActionType.fromCode(json['action_type']?.toString()),
      title: (json['title'] ?? '').toString().trim(),
      txKind: (json['tx_kind'] ?? 'EXPENSE').toString().toUpperCase(),
      amountPaisa: ((json['amount_paisa'] as num?)?.toInt() ?? 0).clamp(
        0,
        99999999900,
      ),
      feePaisa: ((json['fee_paisa'] as num?)?.toInt() ?? 0).clamp(
        0,
        9999999900,
      ),
      fromAccountId: (json['from_account_id'] ?? '').toString().trim(),
      toAccountId: (json['to_account_id'] ?? '').toString().trim(),
      categoryId: (json['category_id'] ?? '').toString().trim(),
      attributedMemberId: (json['attributed_member_id'] ?? '').toString().trim(),
      entryDate: (json['entry_date'] ?? '').toString().trim(),
      note: (json['note'] ?? '').toString().trim(),
      dueAction: (json['due_action'] ?? 'LEND').toString().toUpperCase(),
      personName: (json['person_name'] ?? '').toString().trim(),
      emoji: (json['emoji'] ?? '🌟').toString().trim(),
      shoppingItems: items,
      status: (json['status'] ?? 'pending').toString(),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'action_type': actionType.code,
    'title': title,
    'tx_kind': txKind,
    'amount_paisa': amountPaisa,
    'fee_paisa': feePaisa,
    'from_account_id': fromAccountId,
    'to_account_id': toAccountId,
    'category_id': categoryId,
    'attributed_member_id': attributedMemberId,
    'entry_date': entryDate,
    'note': note,
    'due_action': dueAction,
    'person_name': personName,
    'emoji': emoji,
    'shopping_items': shoppingItems
        .map((AssistantShoppingItem i) => i.toJson())
        .toList(),
    'status': status,
  };
}

@immutable
class AssistantMessage {
  const AssistantMessage({
    required this.id,
    required this.isUser,
    required this.text,
    this.isVoice = false,
    this.highlights = const <AssistantHighlight>[],
    this.actions = const <AssistantAction>[],
    required this.createdAt,
  });

  final String id;
  final bool isUser;
  final String text;
  final bool isVoice;
  final List<AssistantHighlight> highlights;
  final List<AssistantAction> actions;
  final DateTime createdAt;

  AssistantMessage copyWith({List<AssistantAction>? actions}) {
    return AssistantMessage(
      id: id,
      isUser: isUser,
      text: text,
      isVoice: isVoice,
      highlights: highlights,
      actions: actions ?? this.actions,
      createdAt: createdAt,
    );
  }

  factory AssistantMessage.fromJson(Map<String, dynamic> json) {
    final List<AssistantHighlight> hi = <AssistantHighlight>[];
    if (json['highlights'] is List) {
      for (final dynamic h in json['highlights'] as List<dynamic>) {
        if (h is Map) {
          hi.add(AssistantHighlight.fromJson(Map<String, dynamic>.from(h)));
        }
      }
    }
    final List<AssistantAction> acts = <AssistantAction>[];
    if (json['actions'] is List) {
      for (final dynamic a in json['actions'] as List<dynamic>) {
        if (a is Map) {
          acts.add(AssistantAction.fromJson(Map<String, dynamic>.from(a)));
        }
      }
    }
    return AssistantMessage(
      id: (json['id'] ?? '').toString(),
      isUser: (json['is_user'] as bool?) ?? false,
      text: (json['text'] ?? '').toString(),
      isVoice: (json['is_voice'] as bool?) ?? false,
      highlights: hi,
      actions: acts,
      createdAt:
          DateTime.tryParse((json['created_at'] ?? '').toString()) ??
          DateTime.now(),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'is_user': isUser,
    'text': text,
    'is_voice': isVoice,
    'highlights': highlights
        .map((AssistantHighlight h) => h.toJson())
        .toList(),
    'actions': actions.map((AssistantAction a) => a.toJson()).toList(),
    'created_at': createdAt.toIso8601String(),
  };
}

@immutable
class AssistantResponse {
  const AssistantResponse({
    required this.model,
    required this.transcript,
    required this.replyText,
    required this.highlights,
    required this.actions,
  });

  final String model;
  final String transcript;
  final String replyText;
  final List<AssistantHighlight> highlights;
  final List<AssistantAction> actions;
}
