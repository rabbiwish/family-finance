import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/money/paisa_formatter.dart';
import '../../core/supabase/supabase_client_provider.dart';
import '../../core/theme/app_theme.dart';

/// Backup provider as the server reports it. The key itself never comes back.
@immutable
class AiBackupStatus {
  const AiBackupStatus({
    this.configured = false,
    this.keyTail = '',
    this.isActive = false,
    this.useFirst = false,
    this.lastError = '',
    this.failed = 0,
    this.geminiAnswers = 0,
    this.geminiFirstMs,
    this.groqAnswers = 0,
    this.groqFirstMs,
  });

  factory AiBackupStatus.fromJson(Map<String, dynamic> j) {
    final Map<String, dynamic> w = Map<String, dynamic>.from(
      (j['week'] as Map<dynamic, dynamic>?) ?? const <String, dynamic>{},
    );
    int? n(String k) => (w[k] as num?)?.toInt();
    return AiBackupStatus(
      configured: j['configured'] == true,
      keyTail: (j['key_tail'] ?? '').toString(),
      isActive: j['is_active'] == true,
      useFirst: j['use_first'] == true,
      lastError: (j['last_error'] ?? '').toString(),
      failed: n('failed') ?? 0,
      geminiAnswers: n('gemini_answers') ?? 0,
      geminiFirstMs: n('gemini_first_ms'),
      groqAnswers: n('groq_answers') ?? 0,
      groqFirstMs: n('groq_first_ms'),
    );
  }

  final bool configured;
  final String keyTail;
  final bool isActive;
  final bool useFirst;
  final String lastError;
  final int failed;
  final int geminiAnswers;
  final int? geminiFirstMs;
  final int groqAnswers;
  final int? groqFirstMs;
}

@immutable
class AiSpeedResult {
  const AiSpeedResult({
    required this.model,
    required this.ms,
    this.correct,
    this.status,
  });

  factory AiSpeedResult.fromJson(Map<String, dynamic> j) => AiSpeedResult(
    model: (j['model'] ?? '').toString(),
    ms: (j['ms'] as num?)?.toInt() ?? 0,
    correct: (j['correct'] as num?)?.toInt(),
    status: (j['status'] as num?)?.toInt(),
  );

  final String model;
  final int ms;

  /// How many Bengali sample sentences it understood; null when it failed.
  final int? correct;
  final int? status;
}

class AiBackupRepository {
  AiBackupRepository(this._client);

  final SupabaseClient? _client;

  Future<AiBackupStatus> load() async =>
      _parse(await _client?.rpc('admin_get_ai_backup'));

  /// A null [apiKey] keeps the key that is already saved.
  Future<AiBackupStatus> save({
    String? apiKey,
    required bool isActive,
    required bool useFirst,
  }) async => _parse(
    await _client?.rpc(
      'admin_save_ai_backup',
      params: <String, dynamic>{
        'p_api_key': apiKey,
        'p_is_active': isActive,
        'p_use_first': useFirst,
      },
    ),
  );

  Future<void> delete() async => _client?.rpc('admin_delete_ai_backup');

  Future<({int total, List<AiSpeedResult> results})> speedTest() async {
    final FunctionResponse? res = await _client?.functions
        .invoke(
          'ai-assistant-v2',
          body: const <String, dynamic>{'action': 'speed_test'},
        )
        .timeout(const Duration(seconds: 40));
    final Map<String, dynamic> j = res?.data is Map
        ? Map<String, dynamic>.from(res!.data as Map)
        : <String, dynamic>{};
    return (
      total: (j['total'] as num?)?.toInt() ?? 0,
      results: <AiSpeedResult>[
        for (final dynamic r
            in (j['results'] as List<dynamic>?) ?? const <dynamic>[])
          AiSpeedResult.fromJson(Map<String, dynamic>.from(r as Map)),
      ],
    );
  }

  AiBackupStatus _parse(dynamic raw) => raw is Map
      ? AiBackupStatus.fromJson(Map<String, dynamic>.from(raw))
      : const AiBackupStatus();
}

final Provider<AiBackupRepository> aiBackupRepositoryProvider =
    Provider<AiBackupRepository>(
      (Ref ref) => AiBackupRepository(ref.watch(supabaseClientProvider)),
    );

/// Super Admin card: Groq as a second AI for text questions, with a speed
/// and Bengali check that uses sample sentences only.
class AiBackupProviderCard extends ConsumerStatefulWidget {
  const AiBackupProviderCard({super.key, required this.isBn});

  final bool isBn;

  @override
  ConsumerState<AiBackupProviderCard> createState() =>
      _AiBackupProviderCardState();
}

class _AiBackupProviderCardState extends ConsumerState<AiBackupProviderCard> {
  final TextEditingController _key = TextEditingController();
  AiBackupStatus? _status;
  ({int total, List<AiSpeedResult> results})? _speed;
  bool _busy = false;
  bool _testing = false;
  String? _message;

  bool get bn => widget.isBn;
  AiBackupRepository get _repo => ref.read(aiBackupRepositoryProvider);

  @override
  void initState() {
    super.initState();
    _run(() async => _status = await _repo.load());
  }

  @override
  void dispose() {
    _key.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() job, {String? done}) async {
    if (_busy) return;
    _busy = true;
    _message = null;
    try {
      await job();
      _message = done;
    } catch (e) {
      final String m = e is PostgrestException ? e.message : e.toString();
      _message = m.contains('INVALID_GROQ_KEY')
          ? (bn
                ? 'এটা Groq-এর চাবি নয়। Groq-এর চাবি gsk_ দিয়ে শুরু হয়।'
                : 'This is not a Groq key. Groq keys start with gsk_.')
          : (bn
                ? 'কাজটা হয়নি। ইন্টারনেট দেখে আবার চেষ্টা করুন।'
                : 'That did not work. Check the internet and try again.');
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _save({String? apiKey, bool? isActive, bool? useFirst}) {
    final AiBackupStatus s = _status ?? const AiBackupStatus();
    setState(() {});
    return _run(() async {
      _status = await _repo.save(
        apiKey: apiKey,
        isActive: isActive ?? (s.configured ? s.isActive : true),
        useFirst: useFirst ?? s.useFirst,
      );
      if (apiKey != null) _key.clear();
    }, done: bn ? 'সেভ হয়েছে' : 'Saved');
  }

  Future<void> _delete() async {
    final bool? yes = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        title: Text(bn ? 'Groq চাবি মুছবেন?' : 'Remove the Groq key?'),
        content: Text(
          bn
              ? 'এরপর সব প্রশ্ন শুধু Gemini-তে যাবে।'
              : 'All questions will then go to Gemini only.',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(bn ? 'থাক' : 'Keep'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(bn ? 'মুছুন' : 'Remove'),
          ),
        ],
      ),
    );
    if (yes != true || !mounted) return;
    setState(() {});
    await _run(() async {
      await _repo.delete();
      _status = await _repo.load();
      _speed = null;
    });
  }

  Future<void> _test() async {
    setState(() => _testing = true);
    await _run(() async => _speed = await _repo.speedTest());
    if (mounted) setState(() => _testing = false);
  }

  String _digits(Object v) =>
      PaisaFormatter.toLocalizedDigits('$v', bn ? AppLocale.bn : AppLocale.en);

  String _seconds(int ms) =>
      '${_digits((ms / 1000).toStringAsFixed(1))} ${bn ? 'সে.' : 's'}';

  String _result(AiSpeedResult r, int total) {
    if (r.correct != null) {
      return '${_seconds(r.ms)} · '
          '${bn ? '${_digits(total)}টার মধ্যে ${_digits(r.correct!)}টা ঠিক' : '${r.correct} of $total correct'}';
    }
    return switch (r.status) {
      401 || 403 => bn ? 'চাবি কাজ করছে না' : 'Key rejected',
      429 || 413 => bn ? 'সীমা শেষ' : 'Limit reached',
      504 => bn ? 'সময়মতো উত্তর দেয়নি' : 'No answer in time',
      404 => bn ? 'মডেলটা আর নেই' : 'Model not available',
      _ =>
        bn
            ? 'ব্যস্ত বা এরর (${_digits(r.status ?? 0)})'
            : 'Busy or error (${r.status})',
    };
  }

  @override
  Widget build(BuildContext context) {
    final AiBackupStatus? s = _status;
    final TextStyle small = TextStyle(
      fontSize: AppText.small,
      height: 1.45,
      color: AppColors.textSecondary,
    );
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: AppTheme.elevatedCardDecoration(radius: 22),
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Row(
              children: <Widget>[
                Icon(
                  Icons.bolt_rounded,
                  color: AppColors.indigoStart,
                  size: 20,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    bn ? 'দ্বিতীয় AI: Groq' : 'Second AI: Groq',
                    style: TextStyle(
                      fontSize: AppText.title,
                      fontWeight: FontWeight.w800,
                      color: AppColors.textPrimary,
                    ),
                  ),
                ),
                if (s != null && s.configured)
                  Switch(
                    key: const Key('ai_backup_active'),
                    value: s.isActive,
                    onChanged: _busy ? null : (bool v) => _save(isActive: v),
                  ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              bn
                  ? 'শুধু লেখা প্রশ্নের জন্য। ভয়েস আর রসিদের ছবি Gemini-তেই থাকবে। '
                        'চালু থাকলে প্রশ্ন আর দরকারি হিসাব Groq-এ (যুক্তরাষ্ট্র) যেতে পারে।'
                  : 'For typed questions only. Voice and receipt photos stay with Gemini. '
                        'When on, questions and the figures needed may go to Groq (USA).',
              style: small,
            ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('ai_backup_key_input'),
              controller: _key,
              obscureText: true,
              enableSuggestions: false,
              autocorrect: false,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                isDense: true,
                labelText: s != null && s.configured
                    ? (bn
                          ? 'চাবি আছে (…${s.keyTail}), বদলাতে নতুনটা দিন'
                          : 'Key saved (…${s.keyTail}); paste to replace')
                    : (bn ? 'Groq API চাবি (gsk_…)' : 'Groq API key (gsk_…)'),
              ),
            ),
            if (_key.text.trim().isNotEmpty) ...<Widget>[
              const SizedBox(height: 8),
              FilledButton(
                key: const Key('ai_backup_save'),
                onPressed: _busy ? null : () => _save(apiKey: _key.text.trim()),
                child: Text(bn ? 'চাবি সেভ করুন' : 'Save key'),
              ),
            ],
            if (s != null && s.configured) ...<Widget>[
              const SizedBox(height: 12),
              SegmentedButton<bool>(
                key: const Key('ai_backup_order'),
                showSelectedIcon: false,
                segments: <ButtonSegment<bool>>[
                  ButtonSegment<bool>(
                    value: false,
                    label: Text(bn ? 'Gemini আগে' : 'Gemini first'),
                  ),
                  ButtonSegment<bool>(
                    value: true,
                    label: Text(bn ? 'Groq আগে' : 'Groq first'),
                  ),
                ],
                selected: <bool>{s.useFirst},
                onSelectionChanged: _busy || !s.isActive
                    ? null
                    : (Set<bool> v) => _save(useFirst: v.first),
              ),
              const SizedBox(height: 6),
              Text(
                s.useFirst
                    ? (bn
                          ? 'Groq-এর সীমা শেষ হলে বা দেরি হলে Gemini উত্তর দেবে।'
                          : 'Gemini answers when Groq is slow or out of quota.')
                    : (bn
                          ? 'Gemini ২.৫ সেকেন্ড চুপ থাকলে বা এরর দিলে Groq উত্তর দেবে।'
                          : 'Groq answers when Gemini is silent for 2.5 s or fails.'),
                style: small,
              ),
              if (s.lastError.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    '${bn ? 'Groq-এর শেষ এরর' : 'Last Groq error'}: ${s.lastError}',
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: small.copyWith(color: AppColors.expenseRed),
                  ),
                ),
            ],
            const Divider(height: 26),
            if (s != null && s.geminiAnswers + s.groqAnswers + s.failed > 0)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Text(
                  <String>[
                    bn
                        ? 'গত ৭ দিন, উত্তর শুরু হতে গড়ে:'
                        : 'Last 7 days, average time to first words:',
                    if (s.geminiFirstMs != null)
                      'Gemini ${_seconds(s.geminiFirstMs!)} (${_digits(s.geminiAnswers)}${bn ? 'টা' : ''})',
                    if (s.groqFirstMs != null)
                      'Groq ${_seconds(s.groqFirstMs!)} (${_digits(s.groqAnswers)}${bn ? 'টা' : ''})',
                    '${bn ? 'ব্যর্থ' : 'Failed'} ${_digits(s.failed)}${bn ? 'টা' : ''}',
                  ].join('\n'),
                  style: small,
                ),
              ),
            OutlinedButton.icon(
              key: const Key('ai_backup_speed_test'),
              onPressed: _busy ? null : _test,
              icon: _testing
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.speed_rounded, size: 18),
              label: Text(
                bn ? 'গতি ও বাংলা পরীক্ষা করুন' : 'Test speed and Bengali',
              ),
            ),
            if (_speed == null)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  bn ? 'পাঁচটা নমুনা বাক্য দিয়ে, আপনার হিসাব পাঠানো হয় না।' : 'Uses five sample sentences; none of your data is sent.',
                  style: small,
                ),
              )
            else
              for (final AiSpeedResult r in _speed!.results)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        r.model.replaceFirst('openai/', 'Groq · '),
                        style: TextStyle(
                          fontSize: AppText.label,
                          fontWeight: FontWeight.w700,
                          color: AppColors.textPrimary,
                        ),
                      ),
                      Text(
                        _result(r, _speed!.total),
                        style: small.copyWith(
                          color: r.correct == null
                              ? AppColors.expenseRed
                              : AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
            if (_message != null)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Text(_message!, style: small),
              ),
            if (s != null && s.configured)
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  key: const Key('ai_backup_delete'),
                  onPressed: _busy ? null : _delete,
                  style: TextButton.styleFrom(
                    foregroundColor: AppColors.expenseRed,
                  ),
                  child: Text(bn ? 'চাবি মুছুন' : 'Remove key'),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
