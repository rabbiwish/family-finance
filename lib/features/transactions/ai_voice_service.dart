import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/models/accounting_models.dart';
import '../../core/supabase/supabase_client_provider.dart';
import 'smart_entry_parser.dart';

/// A single structured transaction produced by the Gemini AI Edge Function.
@immutable
class AiParsedEntryItem {
  const AiParsedEntryItem({
    required this.txKind,
    required this.amountPaisa,
    this.feePaisa = 0,
    this.fromAccountId,
    this.toAccountId,
    this.categoryId,
    this.attributedMemberId,
    required this.entryDate,
    this.note = '',
    this.summary = '',
    this.fundingSplits = const <FundingSplitInput>[],
  });

  final TxKind txKind;
  final int amountPaisa;
  final int feePaisa;
  final String? fromAccountId;
  final String? toAccountId;
  final String? categoryId;
  final String? attributedMemberId;
  final DateTime entryDate;
  final String note;
  final String summary;
  final List<FundingSplitInput> fundingSplits;

  bool get isSplit => fundingSplits.length >= 2;

  factory AiParsedEntryItem.fromJson(
    Map<String, dynamic> json, {
    required Set<String> validAccountIds,
    required Set<String> validMemberIds,
  }) {
    String? validAcc(Object? raw) {
      final String s = (raw ?? '').toString().trim();
      return s.isNotEmpty && validAccountIds.contains(s) ? s : null;
    }

    String? validMember(Object? raw) {
      final String s = (raw ?? '').toString().trim();
      return s.isNotEmpty && validMemberIds.contains(s) ? s : null;
    }

    final String kindStr = (json['tx_kind'] ?? 'EXPENSE').toString().toUpperCase();
    final TxKind kind = switch (kindStr) {
      'INCOME' => TxKind.income,
      'TRANSFER' => TxKind.transfer,
      _ => TxKind.expense,
    };

    final DateTime? parsedDate = DateTime.tryParse(
      (json['entry_date'] ?? '').toString().trim(),
    );
    final DateTime now = DateTime.now();
    final DateTime safeDate = parsedDate != null
        ? DateTime(parsedDate.year, parsedDate.month, parsedDate.day)
        : DateTime(now.year, now.month, now.day);

    final List<FundingSplitInput> splits = <FundingSplitInput>[];
    final dynamic rawSplits = json['funding_splits'];
    if (rawSplits is List) {
      for (final dynamic item in rawSplits) {
        if (item is Map) {
          final String? accId = validAcc(item['account_id']);
          final int amt = (item['amount_paisa'] as num?)?.toInt() ?? 0;
          if (accId != null && amt > 0) {
            splits.add(FundingSplitInput(accountId: accId, amountPaisa: amt));
          }
        }
      }
    }

    return AiParsedEntryItem(
      txKind: kind,
      amountPaisa: ((json['amount_paisa'] as num?)?.toInt() ?? 0).clamp(0, 99999999900),
      feePaisa: ((json['fee_paisa'] as num?)?.toInt() ?? 0).clamp(0, 9999999900),
      fromAccountId: validAcc(json['from_account_id']),
      toAccountId: validAcc(json['to_account_id']),
      categoryId: validAcc(json['category_id']),
      attributedMemberId: validMember(json['attributed_member_id']),
      entryDate: safeDate,
      note: (json['note'] ?? '').toString().trim(),
      summary: (json['summary'] ?? '').toString().trim(),
      fundingSplits: splits.length >= 2 ? splits : const <FundingSplitInput>[],
    );
  }
}

@immutable
class AiParseResult {
  const AiParseResult({
    required this.model,
    required this.transcript,
    required this.entries,
  });

  final String model;
  final String transcript;
  final List<AiParsedEntryItem> entries;
}

class AiVoiceException implements Exception {
  const AiVoiceException(this.code, this.message);
  final String code;
  final String message;

  @override
  String toString() => message;
}

/// Wraps raw 16-bit mono PCM audio bytes into a standard 44-byte RIFF WAV container.
Uint8List wrapPcm16AsWav(
  Uint8List pcmBytes, {
  int sampleRate = 16000,
  int numChannels = 1,
}) {
  const int bitsPerSample = 16;
  final int byteRate = sampleRate * numChannels * (bitsPerSample ~/ 8);
  final int blockAlign = numChannels * (bitsPerSample ~/ 8);
  final int dataSize = pcmBytes.length;
  final int fileSize = 36 + dataSize;

  final ByteData header = ByteData(44);
  // "RIFF"
  header.setUint8(0, 0x52);
  header.setUint8(1, 0x49);
  header.setUint8(2, 0x46);
  header.setUint8(3, 0x46);
  header.setUint32(4, fileSize, Endian.little);
  // "WAVE"
  header.setUint8(8, 0x57);
  header.setUint8(9, 0x41);
  header.setUint8(10, 0x56);
  header.setUint8(11, 0x45);
  // "fmt "
  header.setUint8(12, 0x66);
  header.setUint8(13, 0x6D);
  header.setUint8(14, 0x74);
  header.setUint8(15, 0x20);
  header.setUint32(16, 16, Endian.little); // PCM subchunk size
  header.setUint16(20, 1, Endian.little); // PCM format = 1
  header.setUint16(22, numChannels, Endian.little);
  header.setUint32(24, sampleRate, Endian.little);
  header.setUint32(28, byteRate, Endian.little);
  header.setUint16(32, blockAlign, Endian.little);
  header.setUint16(34, bitsPerSample, Endian.little);
  // "data"
  header.setUint8(36, 0x64);
  header.setUint8(37, 0x61);
  header.setUint8(38, 0x74);
  header.setUint8(39, 0x61);
  header.setUint32(40, dataSize, Endian.little);

  final Uint8List out = Uint8List(44 + dataSize);
  out.setRange(0, 44, header.buffer.asUint8List());
  out.setRange(44, 44 + dataSize, pcmBytes);
  return out;
}

class AiVoiceRepository {
  AiVoiceRepository(this._client);

  final SupabaseClient? _client;

  Future<AiParseResult> parseWithAi({
    Uint8List? audioWavBytes,
    Uint8List? imageBytes,
    String imageMimeType = 'image/jpeg',
    String? text,
    required List<FamilyAccount> accounts,
    required List<FamilyMember> members,
    required AppLocale locale,
  }) async {
    final DateTime now = DateTime.now();
    final String todayIso =
        '${now.year.toString().padLeft(4, '0')}-'
        '${now.month.toString().padLeft(2, '0')}-'
        '${now.day.toString().padLeft(2, '0')}';

    // Offline demo mode fallback for tests / demo preview.
    if (_client == null) {
      if (imageBytes != null && imageBytes.isNotEmpty) {
        final SmartParsedEntry demoReceipt = SmartEntryParser.parse(
          'SHWAPNO super shop 1470 taka কাঁচাবাজার cash',
          accounts: accounts,
          now: now,
        );
        return AiParseResult(
          model: 'demo-vision',
          transcript: 'SHWAPNO Super Shop — ৳1,470',
          entries: <AiParsedEntryItem>[_fromOffline(demoReceipt, now)],
        );
      }
      final String input = (text ?? '').trim();
      if (input.isEmpty) {
        return AiParseResult(
          model: 'demo-offline',
          transcript: 'আজ ৪৫০ টাকা কাঁচাবাজার করেছি ক্যাশ থেকে',
          entries: <AiParsedEntryItem>[
            _fromOffline(
              SmartEntryParser.parse(
                'আজ ৪৫০ টাকা কাঁচাবাজার করেছি ক্যাশ থেকে',
                accounts: accounts,
                now: now,
              ),
              now,
            ),
          ],
        );
      }
      final SmartParsedEntry offline = SmartEntryParser.parse(
        input,
        accounts: accounts,
        now: now,
      );
      return AiParseResult(
        model: 'demo-offline',
        transcript: input,
        entries: offline.amountPaisa != null
            ? <AiParsedEntryItem>[_fromOffline(offline, now)]
            : const <AiParsedEntryItem>[],
      );
    }

    final Map<String, dynamic> payload = <String, dynamic>{
      'today': todayIso,
      'locale': locale == AppLocale.bn ? 'bn' : 'en',
      'accounts': accounts
          .where((FamilyAccount a) => !a.isArchived)
          .map(
            (FamilyAccount a) => <String, dynamic>{
              'id': a.id,
              'name': a.name,
              'type': a.accountType.dbValue,
              'subtype': a.subtype.dbValue,
              if (a.categoryGroup != null && a.categoryGroup!.isNotEmpty)
                'group': a.categoryGroup,
            },
          )
          .toList(),
      'members': members
          .where((FamilyMember m) => m.isActive)
          .map(
            (FamilyMember m) => <String, dynamic>{
              'id': m.id,
              'name': m.displayName,
            },
          )
          .toList(),
    };

    if (audioWavBytes != null && audioWavBytes.isNotEmpty) {
      payload['audio_base64'] = base64Encode(audioWavBytes);
      payload['audio_mime_type'] = 'audio/wav';
    }
    if (imageBytes != null && imageBytes.isNotEmpty) {
      payload['image_base64'] = base64Encode(imageBytes);
      payload['image_mime_type'] = imageMimeType;
    }
    if (text != null && text.trim().isNotEmpty) {
      payload['text'] = text.trim();
    }

    final Map<String, dynamic> data = await invokeEdgeFunctionWithRetry(
      _client,
      'ai-parse-entry',
      body: payload,
    );

    final Set<String> validAccountIds =
        accounts.map((FamilyAccount a) => a.id).toSet();
    final Set<String> validMemberIds =
        members.map((FamilyMember m) => m.id).toSet();

    final List<AiParsedEntryItem> entries = <AiParsedEntryItem>[];
    final dynamic rawEntries = data['entries'];
    if (rawEntries is List) {
      for (final dynamic item in rawEntries) {
        if (item is Map) {
          final AiParsedEntryItem parsed = AiParsedEntryItem.fromJson(
            Map<String, dynamic>.from(item),
            validAccountIds: validAccountIds,
            validMemberIds: validMemberIds,
          );
          if (parsed.amountPaisa > 0) {
            entries.add(parsed);
          }
        }
      }
    }

    return AiParseResult(
      model: (data['model'] ?? 'gemini').toString(),
      transcript: (data['transcript'] ?? '').toString().trim(),
      entries: entries,
    );
  }

  /// Resilient Edge Function invoker with:
  /// - Up to 3 attempts with exponential backoff (`700ms -> 1600ms`)
  /// - Automatic `auth.refreshSession()` on HTTP 401 stale JWT
  /// - 35-second per-attempt timeout so mobile uploads never hang silently
  /// - Accurate server error surfacing instead of generic network errors
  static Future<Map<String, dynamic>> invokeEdgeFunctionWithRetry(
    SupabaseClient client,
    String functionName, {
    required Map<String, dynamic> body,
    int maxAttempts = 3,
  }) async {
    Object? lastError;
    for (int attempt = 1; attempt <= maxAttempts; attempt++) {
      try {
        final FunctionResponse res = await client.functions
            .invoke(functionName, body: body)
            .timeout(const Duration(seconds: 35));

        final Map<String, dynamic> data = res.data is Map
            ? Map<String, dynamic>.from(res.data as Map)
            : <String, dynamic>{};

        if (res.status >= 400 || data.containsKey('error')) {
          final String code = (data['error'] ?? 'AI_ERROR').toString();
          final String msg =
              (data['message'] ?? data['details'] ?? code).toString();
          if (res.status == 401 && attempt < maxAttempts) {
            await _tryRefreshSession(client);
            continue;
          }
          if ((res.status >= 500 || res.status == 429 || res.status == 408) &&
              attempt < maxAttempts) {
            await Future<void>.delayed(
              Duration(milliseconds: attempt == 1 ? 700 : 1600),
            );
            continue;
          }
          throw AiVoiceException(code, msg);
        }
        return data;
      } on FunctionException catch (e) {
        lastError = e;
        final Map<String, dynamic> details = e.details is Map
            ? Map<String, dynamic>.from(e.details as Map)
            : <String, dynamic>{};
        final String code = (details['error'] ?? 'HTTP_${e.status}').toString();
        final String msg =
            (details['message'] ?? details['details'] ?? e.reasonPhrase ?? code)
                .toString();

        if (e.status == 401 && attempt < maxAttempts) {
          await _tryRefreshSession(client);
          continue;
        }
        if ((e.status >= 500 || e.status == 429 || e.status == 408) &&
            attempt < maxAttempts) {
          await Future<void>.delayed(
            Duration(milliseconds: attempt == 1 ? 700 : 1600),
          );
          continue;
        }
        throw AiVoiceException(code, msg);
      } on AiVoiceException {
        rethrow;
      } catch (e) {
        lastError = e;
        if (attempt < maxAttempts) {
          await Future<void>.delayed(
            Duration(milliseconds: attempt == 1 ? 700 : 1600),
          );
          continue;
        }
        rethrow;
      }
    }
    throw lastError ?? const AiVoiceException('AI_ERROR', 'AI request failed');
  }

  static Future<void> _tryRefreshSession(SupabaseClient client) async {
    try {
      await client.auth.refreshSession().timeout(const Duration(seconds: 10));
    } catch (_) {
      // Ignore refresh failures; next attempt will surface the real error.
    }
  }

  AiParsedEntryItem _fromOffline(SmartParsedEntry p, DateTime now) {
    return AiParsedEntryItem(
      txKind: p.txKind ?? TxKind.expense,
      amountPaisa: p.amountPaisa ?? 0,
      feePaisa: p.feePaisa ?? 0,
      fromAccountId: p.fromAccount?.id,
      toAccountId: p.toAccount?.id,
      categoryId: p.category?.id,
      entryDate: p.entryDate ?? DateTime(now.year, now.month, now.day),
      note: p.note ?? p.rawText,
      summary: p.rawText,
    );
  }
}

final Provider<AiVoiceRepository> aiVoiceRepositoryProvider =
    Provider<AiVoiceRepository>((Ref ref) {
  return AiVoiceRepository(ref.watch(supabaseClientProvider));
});
