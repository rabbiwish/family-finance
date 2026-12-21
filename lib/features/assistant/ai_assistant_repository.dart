import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/cache/local_cache_service.dart';
import '../../core/l10n/app_strings.dart';
import '../../core/supabase/supabase_client_provider.dart';
import '../transactions/ai_voice_service.dart';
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

  Future<AssistantResponse> sendMessage({
    String? text,
    Uint8List? audioWavBytes,
    Uint8List? imageBytes,
    String imageMimeType = 'image/jpeg',
    required List<AssistantMessage> history,
    required AppLocale locale,
  }) async {
    final DateTime now = DateTime.now();
    final String todayIso =
        '${now.year.toString().padLeft(4, '0')}-'
        '${now.month.toString().padLeft(2, '0')}-'
        '${now.day.toString().padLeft(2, '0')}';

    // Offline / Demo mode preview response
    if (_client == null) {
      final String q = (text ?? '').trim();
      final bool bn = locale == AppLocale.bn;
      if (q.contains('লিস্ট') || q.toLowerCase().contains('shopping')) {
        return AssistantResponse(
          model: 'demo-assistant',
          transcript: q,
          replyText: bn
              ? 'আমি আপনার জন্য আজকের বাজারের লিস্ট সাজিয়েছি। নিচে ট্যাপ করে সেভ করুন:'
              : 'I prepared your shopping list below. Tap to create:',
          highlights: const <AssistantHighlight>[],
          actions: <AssistantAction>[
            AssistantAction(
              actionType: AssistantActionType.shoppingList,
              title: bn ? 'আজকের বাজারের লিস্ট' : 'Today Shopping List',
              entryDate: todayIso,
              shoppingItems: const <AssistantShoppingItem>[
                AssistantShoppingItem(name: 'আলু', quantity: '২ কেজি'),
                AssistantShoppingItem(name: 'পেঁয়াজ', quantity: '১ কেজি'),
              ],
            ),
          ],
        );
      }
      return AssistantResponse(
        model: 'demo-assistant',
        transcript: q,
        replyText: bn
            ? 'এই মাসের লাইভ আর্থিক সারাংশ নিচে দেওয়া হলো:'
            : 'Here is your live monthly financial summary:',
        highlights: const <AssistantHighlight>[
          AssistantHighlight(
            label: 'এই মাসের খরচ',
            value: '৳১৮,৪৫০',
            tone: 'danger',
          ),
          AssistantHighlight(
            label: 'নগদ ও ব্যাংক ব্যালেন্স',
            value: '৳১,২৪,৫০০',
            tone: 'success',
          ),
        ],
        actions: const <AssistantAction>[],
      );
    }

    final List<Map<String, String>> compactHistory = history
        .reversed
        .take(6)
        .toList()
        .reversed
        .map(
          (AssistantMessage m) => <String, String>{
            'role': m.isUser ? 'user' : 'assistant',
            'text': m.text.length > 260 ? m.text.substring(0, 260) : m.text,
          },
        )
        .toList();

    final Map<String, dynamic> payload = <String, dynamic>{
      'today': todayIso,
      'locale': locale == AppLocale.bn ? 'bn' : 'en',
      'history': compactHistory,
    };
    if (text != null && text.trim().isNotEmpty) {
      payload['text'] = text.trim();
    }
    if (audioWavBytes != null && audioWavBytes.isNotEmpty) {
      payload['audio_base64'] = base64Encode(audioWavBytes);
      payload['audio_mime_type'] = 'audio/wav';
    }
    if (imageBytes != null && imageBytes.isNotEmpty) {
      payload['image_base64'] = base64Encode(imageBytes);
      payload['image_mime_type'] = imageMimeType;
    }

    final Map<String, dynamic> data =
        await AiVoiceRepository.invokeEdgeFunctionWithRetry(
          _client,
          'ai-assistant',
          body: payload,
        );

    final List<AssistantHighlight> highlights = <AssistantHighlight>[];
    if (data['highlights'] is List) {
      for (final dynamic h in data['highlights'] as List<dynamic>) {
        if (h is Map) {
          highlights.add(
            AssistantHighlight.fromJson(Map<String, dynamic>.from(h)),
          );
        }
      }
    }

    final List<AssistantAction> actions = <AssistantAction>[];
    if (data['actions'] is List) {
      for (final dynamic a in data['actions'] as List<dynamic>) {
        if (a is Map) {
          actions.add(AssistantAction.fromJson(Map<String, dynamic>.from(a)));
        }
      }
    }

    return AssistantResponse(
      model: (data['model'] ?? 'gemini').toString(),
      transcript: (data['transcript'] ?? '').toString().trim(),
      replyText: (data['reply_text'] ?? '').toString().trim(),
      highlights: highlights,
      actions: actions,
    );
  }
}

final Provider<AiAssistantRepository> aiAssistantRepositoryProvider =
    Provider<AiAssistantRepository>((Ref ref) {
      return AiAssistantRepository(
        ref.watch(supabaseClientProvider),
        ref.watch(localCacheServiceProvider),
      );
    });
