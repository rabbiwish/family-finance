import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/cache/local_cache_service.dart';
import '../../core/l10n/app_strings.dart';
import '../../core/supabase/supabase_client_provider.dart';
import '../transactions/ai_voice_service.dart';
import '../transactions/transactions_repository.dart' show formatSqlDate;
import 'ai_assistant_models.dart';

const String _chatHistoryCacheKey = 'ai_assistant_chat_history_v1';

class AiAssistantRepository {
  AiAssistantRepository(this._client, this._cache);

  final SupabaseClient? _client;
  final LocalCacheService _cache;

  List<AssistantMessage> loadHistory() {
    final Map<String, dynamic>? raw = _cache.readJson(_chatHistoryCacheKey);
    if (raw == null || raw['messages'] is! List) {
      return const <AssistantMessage>[];
    }
    return (raw['messages'] as List<dynamic>)
        .whereType<Map<dynamic, dynamic>>()
        .map(
          (Map<dynamic, dynamic> m) =>
              AssistantMessage.fromJson(Map<String, dynamic>.from(m)),
        )
        .toList();
  }

  Future<void> saveHistory(List<AssistantMessage> messages) async {
    final List<AssistantMessage> trimmed = messages.length > 40
        ? messages.sublist(messages.length - 40)
        : messages;
    await _cache.saveJson(_chatHistoryCacheKey, <String, dynamic>{
      'messages': trimmed.map((AssistantMessage m) => m.toJson()).toList(),
    });
  }

  Future<void> clearHistory() async {
    await _cache.saveJson(_chatHistoryCacheKey, <String, dynamic>{
      'messages': const <dynamic>[],
    });
  }

  /// Asks the assistant and reports the answer while it is being written.
  /// Ends with one [AssistantDone] or throws an [AiVoiceException].
  /// Cancelling the subscription stops the request.
  Stream<AssistantEvent> ask({
    String? text,
    Uint8List? audioWavBytes,
    Uint8List? imageBytes,
    String imageMimeType = 'image/jpeg',
    required List<AssistantMessage> history,
    required AppLocale locale,
  }) async* {
    final SupabaseClient? client = _client;
    final String todayIso = formatSqlDate(DateTime.now());
    if (client == null) {
      yield* _demoAnswer((text ?? '').trim(), locale == AppLocale.bn, todayIso);
      return;
    }

    final Map<String, dynamic> payload = <String, dynamic>{
      'today': todayIso,
      'locale': locale == AppLocale.bn ? 'bn' : 'en',
      'history': compactHistory(history),
      if (text != null && text.trim().isNotEmpty) 'text': text.trim(),
      if (audioWavBytes != null &&
          audioWavBytes.isNotEmpty) ...<String, dynamic>{
        'audio_base64': base64Encode(audioWavBytes),
        'audio_mime_type': 'audio/wav',
      },
      if (imageBytes != null && imageBytes.isNotEmpty) ...<String, dynamic>{
        'image_base64': base64Encode(imageBytes),
        'image_mime_type': imageMimeType,
      },
    };

    final Completer<void> abort = Completer<void>();
    try {
      try {
        yield* _askV2(client, payload, abort.future);
        return;
      } on AiVoiceException catch (e) {
        if (!_useOldFunction.contains(e.code)) rethrow;
      }
      // The new function itself is broken: the old one still answers.
      yield const AssistantReset();
      yield AssistantDone(
        AssistantResponse.fromJson(
          await AiVoiceRepository.invokeEdgeFunctionWithRetry(
            client,
            'ai-assistant',
            body: payload,
            maxAttempts: 1,
          ),
        ),
      );
    } finally {
      if (!abort.isCompleted) abort.complete();
    }
  }

  static const Set<String> _useOldFunction = <String>{
    'SERVER_ERROR',
    'AI_REQUEST_REJECTED',
    'HTTP_404',
    'HTTP_500',
    'HTTP_503',
    'HTTP_546',
  };

  Stream<AssistantEvent> _askV2(
    SupabaseClient client,
    Map<String, dynamic> payload,
    Future<void> abort,
  ) async* {
    Future<FunctionResponse> open() => client.functions
        .invoke('ai-assistant-v2', body: payload, abortSignal: abort)
        .timeout(const Duration(seconds: 30));
    FunctionResponse res;
    try {
      try {
        res = await open();
      } on FunctionException catch (e) {
        if (e.status != 401) rethrow;
        await client.auth.refreshSession().timeout(const Duration(seconds: 10));
        res = await open();
      }
    } on FunctionException catch (e) {
      if (e.status == 0) rethrow; // never reached the server
      final dynamic d = e.details;
      final String code = d is Map && d['error'] != null
          ? d['error'].toString()
          : 'HTTP_${e.status}';
      throw AiVoiceException(code, code);
    }
    if (res.data is! Stream<List<int>>) {
      throw const AiVoiceException('SERVER_ERROR', 'SERVER_ERROR');
    }
    yield* parseAssistantEvents(
      (res.data as Stream<List<int>>).timeout(const Duration(seconds: 60)),
    );
  }

  Future<void> rate(String requestId, int rating) async {
    final SupabaseClient? client = _client;
    if (client == null || requestId.isEmpty) return;
    await client.rpc(
      'rate_ai_answer',
      params: <String, dynamic>{'p_request_id': requestId, 'p_rating': rating},
    );
  }

  Stream<AssistantEvent> _demoAnswer(String q, bool bn, String today) async* {
    final bool list =
        q.contains('লিস্ট') || q.toLowerCase().contains('shopping');
    final String reply = list
        ? (bn
              ? 'আমি আপনার জন্য আজকের বাজারের লিস্ট সাজিয়েছি। নিচে ট্যাপ করে সেভ করুন:'
              : 'I prepared your shopping list below. Tap to create:')
        : (bn
              ? 'এই মাসে এখন পর্যন্ত **৳১৮,৪৫০** খরচ হয়েছে।\n- সবচেয়ে বেশি গেছে বাজারে\n- গত মাসের চেয়ে ৮% কম'
              : 'You have spent **৳18,450** so far this month.\n- Most of it went to groceries\n- 8% less than last month');
    for (final String word in reply.split(' ')) {
      yield AssistantDelta('$word ');
      await Future<void>.delayed(const Duration(milliseconds: 12));
    }
    yield AssistantDone(
      AssistantResponse(
        model: 'demo-assistant',
        transcript: q,
        replyText: reply,
        highlights: list
            ? const <AssistantHighlight>[]
            : <AssistantHighlight>[
                AssistantHighlight(
                  label: bn ? 'নগদ ও ব্যাংক ব্যালেন্স' : 'Cash and bank',
                  value: bn ? '৳১,২৪,৫০০' : '৳124,500',
                  tone: 'success',
                ),
              ],
        chart: list
            ? null
            : AssistantChart(
                title: bn ? 'খাত অনুযায়ী খরচ' : 'Spending by category',
                points: <({String label, int paisa})>[
                  (label: bn ? 'বাজার' : 'Groceries', paisa: 920000),
                  (label: bn ? 'যাতায়াত' : 'Transport', paisa: 410000),
                  (label: bn ? 'বিদ্যুৎ' : 'Electricity', paisa: 285000),
                ],
              ),
        followUps: list
            ? const <String>[]
            : bn
            ? const <String>['গত মাসের সাথে তুলনা করো', 'কোথায় কমানো যায়?']
            : const <String>[
                'Compare with last month',
                'Where can I cut back?',
              ],
        actions: <AssistantAction>[
          if (list)
            AssistantAction(
              actionType: AssistantActionType.shoppingList,
              title: bn ? 'আজকের বাজারের লিস্ট' : 'Today Shopping List',
              entryDate: today,
              shoppingItems: const <AssistantShoppingItem>[
                AssistantShoppingItem(name: 'আলু', quantity: '২ কেজি'),
                AssistantShoppingItem(name: 'পেঁয়াজ', quantity: '১ কেজি'),
              ],
            ),
        ],
      ),
    );
  }
}

/// The last turns, with a note of which cards were saved, so that "make that
/// 700 instead" can be understood.
List<Map<String, String>> compactHistory(List<AssistantMessage> history) {
  final List<AssistantMessage> last = history.length > 8
      ? history.sublist(history.length - 8)
      : history;
  return last.map((AssistantMessage m) {
    final String cards = m.actions
        .map(
          (AssistantAction a) =>
              '[${a.actionType.code} "${a.title}" ${a.amountPaisa / 100} taka '
              '${a.entryDate}: ${a.isExecuted
                  ? 'saved by user'
                  : a.isDismissed
                  ? 'skipped by user'
                  : 'not saved yet'}]',
        )
        .join(' ');
    final String text = m.text.length > 600 ? m.text.substring(0, 600) : m.text;
    return <String, String>{
      'role': m.isUser ? 'user' : 'assistant',
      'text': cards.isEmpty ? text : '$text $cards',
    };
  }).toList();
}

/// Decodes the server-sent events of `ai-assistant-v2`.
Stream<AssistantEvent> parseAssistantEvents(Stream<List<int>> bytes) async* {
  await for (final String line
      in utf8.decoder.bind(bytes).transform(const LineSplitter())) {
    if (!line.startsWith('data:')) continue;
    final Map<String, dynamic> e = Map<String, dynamic>.from(
      jsonDecode(line.substring(5)) as Map,
    );
    switch (e['type']) {
      case 'delta':
        yield AssistantDelta((e['text'] ?? '').toString());
      case 'reset':
        yield const AssistantReset();
      case 'tools':
        yield const AssistantLookingUp();
      case 'done':
        yield AssistantDone(AssistantResponse.fromJson(e));
        return;
      case 'error':
        final String code = (e['code'] ?? 'SERVER_ERROR').toString();
        throw AiVoiceException(code, code);
    }
  }
  throw const AiVoiceException('AI_BUSY', 'AI_BUSY');
}

final Provider<AiAssistantRepository> aiAssistantRepositoryProvider =
    Provider<AiAssistantRepository>((Ref ref) {
      return AiAssistantRepository(
        ref.watch(supabaseClientProvider),
        ref.watch(localCacheServiceProvider),
      );
    });
