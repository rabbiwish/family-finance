import 'package:flutter/foundation.dart';

enum AssistantActionType {
  transaction('TRANSACTION'),
  shoppingList('SHOPPING_LIST'),
  project('PROJECT'),
  personalDue('PERSONAL_DUE'),
  dreamGoal('DREAM_GOAL'),
  editEntry('EDIT_ENTRY'),
  voidEntry('VOID_ENTRY'),
  shoppingBought('SHOPPING_BOUGHT'),
  setBudget('SET_BUDGET'),
  setMemberLimit('SET_MEMBER_LIMIT'),
  recurringBill('RECURRING_BILL'),
  goalSave('GOAL_SAVE');

  const AssistantActionType(this.code);
  final String code;

  static AssistantActionType? tryFromCode(String? raw) {
    final String code = (raw ?? '').toUpperCase();
    for (final AssistantActionType t in values) {
      if (t.code == code) return t;
    }
    return null;
  }

  static AssistantActionType fromCode(String? raw) =>
      tryFromCode(raw) ?? AssistantActionType.transaction;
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
    this.extra = const <String, dynamic>{},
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

  /// Fields only some action types use (see [_extraKeys]).
  final Map<String, dynamic> extra;

  static const List<String> _extraKeys = <String>[
    'entry_id',
    'original',
    'simple',
    'year_month',
    'frequency',
    'due_day',
    'due_month',
    'goal_id',
    'bought_items',
  ];

  String get entryId => (extra['entry_id'] ?? '').toString();
  String get goalId => (extra['goal_id'] ?? '').toString();
  String get yearMonth => (extra['year_month'] ?? '').toString();
  int get dueDay => (extra['due_day'] as num?)?.toInt() ?? 1;

  /// Plain two-line entries can be corrected here; split payments, dues and
  /// project entries are corrected on their own detail sheet.
  bool get isSimpleEntry => extra['simple'] == true;

  Map<String, dynamic> get original => extra['original'] is Map
      ? Map<String, dynamic>.from(extra['original'] as Map)
      : const <String, dynamic>{};

  List<Map<String, dynamic>> get boughtItems => extra['bought_items'] is List
      ? (extra['bought_items'] as List<dynamic>)
            .whereType<Map<dynamic, dynamic>>()
            .map((Map<dynamic, dynamic> m) => Map<String, dynamic>.from(m))
            .toList()
      : const <Map<String, dynamic>>[];

  bool get isPending => !isExecuted && !isDismissed;

  bool get isLedgerEntry =>
      actionType == AssistantActionType.transaction ||
      actionType == AssistantActionType.editEntry;

  /// Special entries are changed on their own page, so no pickers here.
  bool get _usesPickers =>
      actionType != AssistantActionType.editEntry || isSimpleEntry;

  bool get usesWallet =>
      _usesPickers &&
      (isLedgerEntry ||
          actionType == AssistantActionType.personalDue ||
          actionType == AssistantActionType.recurringBill ||
          (actionType == AssistantActionType.goalSave &&
              fromAccountId.isNotEmpty));

  bool get usesCategory =>
      _usesPickers &&
      ((isLedgerEntry && txKind != 'TRANSFER') ||
          actionType == AssistantActionType.setBudget ||
          actionType == AssistantActionType.recurringBill);

  bool get canEditCard =>
      _usesPickers &&
      actionType != AssistantActionType.voidEntry &&
      actionType != AssistantActionType.shoppingBought;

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
      extra: extra,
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
      attributedMemberId: (json['attributed_member_id'] ?? '')
          .toString()
          .trim(),
      entryDate: (json['entry_date'] ?? '').toString().trim(),
      note: (json['note'] ?? '').toString().trim(),
      dueAction: (json['due_action'] ?? 'LEND').toString().toUpperCase(),
      personName: (json['person_name'] ?? '').toString().trim(),
      emoji: (json['emoji'] ?? '🌟').toString().trim(),
      shoppingItems: items,
      status: (json['status'] ?? 'pending').toString(),
      extra: <String, dynamic>{
        for (final String k in _extraKeys)
          if (json[k] != null) k: json[k],
      },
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
    ...extra,
  };
}

@immutable
class AssistantChart {
  const AssistantChart({required this.title, required this.points});

  final String title;
  final List<({String label, int paisa})> points;

  static AssistantChart? tryParse(dynamic raw) {
    if (raw is! Map || raw['points'] is! List) return null;
    final List<({String label, int paisa})> points =
        (raw['points'] as List<dynamic>)
            .whereType<Map<dynamic, dynamic>>()
            .map(
              (Map<dynamic, dynamic> p) => (
                label: (p['label'] ?? '').toString(),
                paisa: (p['value_paisa'] as num?)?.toInt() ?? 0,
              ),
            )
            .toList();
    return points.length < 2
        ? null
        : AssistantChart(
            title: (raw['title'] ?? '').toString(),
            points: points,
          );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'title': title,
    'points': <Map<String, dynamic>>[
      for (final ({String label, int paisa}) p in points)
        <String, dynamic>{'label': p.label, 'value_paisa': p.paisa},
    ],
  };
}

/// A ledger entry an answer talks about; tapping it opens its details.
@immutable
class AssistantEntryRef {
  const AssistantEntryRef({
    required this.id,
    required this.date,
    required this.kind,
    required this.amountPaisa,
    required this.title,
  });

  factory AssistantEntryRef.fromJson(Map<String, dynamic> j) =>
      AssistantEntryRef(
        id: (j['id'] ?? '').toString(),
        date: (j['date'] ?? '').toString(),
        kind: (j['kind'] ?? '').toString(),
        amountPaisa: (j['amount_paisa'] as num?)?.toInt() ?? 0,
        title: (j['title'] ?? '').toString(),
      );

  final String id;
  final String date;
  final String kind;
  final int amountPaisa;
  final String title;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'date': date,
    'kind': kind,
    'amount_paisa': amountPaisa,
    'title': title,
  };
}

List<T> _parseList<T>(dynamic raw, T Function(Map<String, dynamic>) parse) =>
    raw is List
    ? raw
          .whereType<Map<dynamic, dynamic>>()
          .map((Map<dynamic, dynamic> m) => parse(Map<String, dynamic>.from(m)))
          .toList()
    : <T>[];

/// Actions this app version does not know are left out, never guessed.
List<AssistantAction> _parseActions(dynamic raw) => raw is List
    ? raw
          .whereType<Map<dynamic, dynamic>>()
          .where(
            (Map<dynamic, dynamic> m) =>
                AssistantActionType.tryFromCode(m['action_type']?.toString()) !=
                null,
          )
          .map(
            (Map<dynamic, dynamic> m) =>
                AssistantAction.fromJson(Map<String, dynamic>.from(m)),
          )
          .toList()
    : <AssistantAction>[];

@immutable
class AssistantMessage {
  const AssistantMessage({
    required this.id,
    required this.isUser,
    required this.text,
    this.isVoice = false,
    this.highlights = const <AssistantHighlight>[],
    this.actions = const <AssistantAction>[],
    this.chart,
    this.entries = const <AssistantEntryRef>[],
    this.followUps = const <String>[],
    this.requestId = '',
    this.rating = 0,
    required this.createdAt,
  });

  final String id;
  final bool isUser;
  final String text;
  final bool isVoice;
  final List<AssistantHighlight> highlights;
  final List<AssistantAction> actions;
  final AssistantChart? chart;
  final List<AssistantEntryRef> entries;
  final List<String> followUps;

  /// Server id of the answer, for the thumbs up / down.
  final String requestId;
  final int rating;
  final DateTime createdAt;

  AssistantMessage copyWith({
    String? text,
    List<AssistantAction>? actions,
    int? rating,
  }) {
    return AssistantMessage(
      id: id,
      isUser: isUser,
      text: text ?? this.text,
      isVoice: isVoice,
      highlights: highlights,
      actions: actions ?? this.actions,
      chart: chart,
      entries: entries,
      followUps: followUps,
      requestId: requestId,
      rating: rating ?? this.rating,
      createdAt: createdAt,
    );
  }

  factory AssistantMessage.fromJson(Map<String, dynamic> json) {
    return AssistantMessage(
      id: (json['id'] ?? '').toString(),
      isUser: (json['is_user'] as bool?) ?? false,
      text: (json['text'] ?? '').toString(),
      isVoice: (json['is_voice'] as bool?) ?? false,
      highlights: _parseList(json['highlights'], AssistantHighlight.fromJson),
      actions: _parseActions(json['actions']),
      chart: AssistantChart.tryParse(json['chart']),
      entries: _parseList(json['entries'], AssistantEntryRef.fromJson),
      followUps: <String>[
        if (json['follow_ups'] is List)
          for (final dynamic f in json['follow_ups'] as List<dynamic>)
            f.toString(),
      ],
      requestId: (json['request_id'] ?? '').toString(),
      rating: (json['rating'] as num?)?.toInt() ?? 0,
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
    'highlights': highlights.map((AssistantHighlight h) => h.toJson()).toList(),
    'actions': actions.map((AssistantAction a) => a.toJson()).toList(),
    if (chart != null) 'chart': chart!.toJson(),
    'entries': entries.map((AssistantEntryRef e) => e.toJson()).toList(),
    'follow_ups': followUps,
    'request_id': requestId,
    'rating': rating,
    'created_at': createdAt.toIso8601String(),
  };
}

@immutable
class AssistantResponse {
  const AssistantResponse({
    required this.model,
    required this.transcript,
    required this.replyText,
    this.highlights = const <AssistantHighlight>[],
    this.actions = const <AssistantAction>[],
    this.chart,
    this.entries = const <AssistantEntryRef>[],
    this.followUps = const <String>[],
    this.requestId = '',
    this.incomplete = false,
  });

  /// Reads the final event of `ai-assistant-v2` and the old function's reply.
  factory AssistantResponse.fromJson(Map<String, dynamic> j) {
    final List<AssistantAction> actions = _parseActions(j['actions']);
    return AssistantResponse(
      model: (j['model'] ?? 'gemini').toString(),
      transcript: (j['transcript'] ?? '').toString().trim(),
      replyText: (j['reply_text'] ?? '').toString().trim(),
      highlights: _parseList(j['highlights'], AssistantHighlight.fromJson),
      actions: actions,
      chart: AssistantChart.tryParse(j['chart']),
      entries: _parseList(j['entries'], AssistantEntryRef.fromJson),
      followUps: <String>[
        if (j['follow_ups'] is List)
          for (final dynamic f in j['follow_ups'] as List<dynamic>)
            f.toString(),
      ],
      requestId: (j['request_id'] ?? '').toString(),
      incomplete:
          j['incomplete'] == true ||
          ((j['dropped_actions'] as num?)?.toInt() ?? 0) > 0,
    );
  }

  final String model;
  final String transcript;
  final String replyText;
  final List<AssistantHighlight> highlights;
  final List<AssistantAction> actions;
  final AssistantChart? chart;
  final List<AssistantEntryRef> entries;
  final List<String> followUps;
  final String requestId;

  /// The server could not prepare every card the reply may promise.
  final bool incomplete;
}

/// What arrives while an answer is being written.
sealed class AssistantEvent {
  const AssistantEvent();
}

class AssistantDelta extends AssistantEvent {
  const AssistantDelta(this.text);
  final String text;
}

/// Forget the partial text: the answer starts again.
class AssistantReset extends AssistantEvent {
  const AssistantReset();
}

/// The assistant is looking something up in the ledger.
class AssistantLookingUp extends AssistantEvent {
  const AssistantLookingUp();
}

class AssistantDone extends AssistantEvent {
  const AssistantDone(this.response);
  final AssistantResponse response;
}
