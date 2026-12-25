import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import '../../core/supabase/supabase_client_provider.dart';
import '../../core/theme/app_theme.dart';

/// Pure-Dart helper for Google Gemini Free Tier quota reset timing.
///
/// Gemini daily quotas (RPD) reset at Midnight US Pacific Time
/// (`America/Los_Angeles`, 00:00 PT = 14:00 BDT in PST / 13:00 BDT in PDT).
class AiQuotaClock {
  const AiQuotaClock._();

  static const List<String> _bnDigits = <String>[
    '০',
    '১',
    '২',
    '৩',
    '৪',
    '৫',
    '৬',
    '৭',
    '৮',
    '৯',
  ];

  /// Returns `true` when [utc] falls within US Pacific Daylight Time (PDT, UTC-7).
  /// US DST starts 2nd Sunday of March at 02:00 PST (10:00 UTC) and ends
  /// 1st Sunday of November at 02:00 PDT (09:00 UTC).
  static bool isPacificDst(DateTime utc) {
    final DateTime u = utc.toUtc();
    final int y = u.year;
    final DateTime dstStartUtc = _nthSundayOfMonthUtc(y, 3, 2, hourUtc: 10);
    final DateTime dstEndUtc = _nthSundayOfMonthUtc(y, 11, 1, hourUtc: 9);
    return !u.isBefore(dstStartUtc) && u.isBefore(dstEndUtc);
  }

  static DateTime _nthSundayOfMonthUtc(
    int year,
    int month,
    int n, {
    required int hourUtc,
  }) {
    final DateTime first = DateTime.utc(year, month, 1);
    final int daysUntilFirstSunday = (DateTime.sunday - first.weekday) % 7;
    final int day = 1 + daysUntilFirstSunday + (n - 1) * 7;
    return DateTime.utc(year, month, day, hourUtc);
  }

  /// Current UTC offset for `America/Los_Angeles` (-7h PDT or -8h PST).
  static Duration pacificOffset(DateTime utc) =>
      isPacificDst(utc) ? const Duration(hours: -7) : const Duration(hours: -8);

  /// Current calendar date string (`YYYY-MM-DD`) in `America/Los_Angeles`.
  static String pacificDateString(DateTime utc) {
    final DateTime pt = utc.toUtc().add(pacificOffset(utc));
    final String mm = pt.month.toString().padLeft(2, '0');
    final String dd = pt.day.toString().padLeft(2, '0');
    return '${pt.year}-$mm-$dd';
  }

  /// Exact UTC instant of the next Midnight `America/Los_Angeles` (00:00 PT).
  static DateTime nextDailyResetUtc(DateTime utc) {
    final DateTime u = utc.toUtc();
    final DateTime ptNow = u.add(pacificOffset(u));
    final DateTime nextPtMidnightWall = DateTime.utc(
      ptNow.year,
      ptNow.month,
      ptNow.day + 1,
    );
    // Estimate UTC using current offset, then verify offset at that instant
    // (handles spring-forward / fall-back transitions cleanly).
    DateTime candidateUtc = nextPtMidnightWall.subtract(pacificOffset(u));
    final Duration actualOffset = pacificOffset(candidateUtc);
    candidateUtc = nextPtMidnightWall.subtract(actualOffset);
    return candidateUtc;
  }

  /// Human-readable countdown (`৬ঘ ১৪মি`, `১৪মি ৩২সে`, `৪৫ সে.`).
  static String formatCountdown(Duration remaining, {required bool isBn}) {
    if (remaining <= Duration.zero) {
      return isBn ? 'এখনই' : 'Now';
    }
    final int hours = remaining.inHours;
    final int mins = remaining.inMinutes.remainder(60);
    final int secs = remaining.inSeconds.remainder(60);
    if (hours > 0) {
      final String raw = isBn ? '$hoursঘ $minsমি' : '${hours}h ${mins}m';
      return isBn ? toBnDigits(raw) : raw;
    }
    if (mins > 0) {
      final String raw = isBn ? '$minsমি $secsসে' : '${mins}m ${secs}s';
      return isBn ? toBnDigits(raw) : raw;
    }
    final String raw = isBn ? '$secs সে.' : '${secs}s';
    return isBn ? toBnDigits(raw) : raw;
  }

  /// Formats an integer with thousands commas and optional Bengali digits.
  static String formatCount(int value, {required bool isBn}) {
    final String s = value.toString();
    final StringBuffer buf = StringBuffer();
    for (int i = 0; i < s.length; i++) {
      final int fromRight = s.length - i;
      if (i > 0 && fromRight % 3 == 0) {
        buf.write(',');
      }
      buf.write(s[i]);
    }
    final String formatted = buf.toString();
    return isBn ? toBnDigits(formatted) : formatted;
  }

  static String toBnDigits(String input) {
    final StringBuffer out = StringBuffer();
    for (int i = 0; i < input.length; i++) {
      final int code = input.codeUnitAt(i);
      if (code >= 48 && code <= 57) {
        out.write(_bnDigits[code - 48]);
      } else {
        out.write(input[i]);
      }
    }
    return out.toString();
  }
}

@immutable
class AiApiKeyEntry {
  const AiApiKeyEntry({
    required this.id,
    required this.label,
    required this.apiKey,
    required this.priorityOrder,
    this.isActive = true,
    this.usageCount = 0,
    this.dailyUsageCount = 0,
    this.dailyLimit = 1000,
    this.usagePtDate,
    this.lastUsedAt,
    this.cooldownUntil,
    this.lastError,
  });

  final String id;
  final String label;
  final String apiKey;
  final int priorityOrder;
  final bool isActive;
  final int usageCount;
  final int dailyUsageCount;
  final int dailyLimit;
  final String? usagePtDate;
  final DateTime? lastUsedAt;
  final DateTime? cooldownUntil;
  final String? lastError;

  String get maskedKey {
    final String k = apiKey.trim();
    if (k.length <= 10) return '••••••••';
    return '${k.substring(0, 7)}••••${k.substring(k.length - 4)}';
  }

  /// Today's usage count aligned to Pacific Time; automatically reads as `0`
  /// once Midnight PT has passed even before the next API call fires.
  int effectiveDailyUsage(DateTime nowUtc) {
    if (usagePtDate == null || usagePtDate!.isEmpty) return dailyUsageCount;
    final String todayPt = AiQuotaClock.pacificDateString(nowUtc);
    return usagePtDate == todayPt ? dailyUsageCount : 0;
  }

  int remainingDailyQuota(DateTime nowUtc) {
    final int used = effectiveDailyUsage(nowUtc);
    return (dailyLimit - used).clamp(0, dailyLimit);
  }

  double usageRatio(DateTime nowUtc) {
    if (dailyLimit <= 0) return 0;
    return (effectiveDailyUsage(nowUtc) / dailyLimit).clamp(0.0, 1.0);
  }

  bool isCoolingDown(DateTime nowUtc) {
    final DateTime? cd = cooldownUntil;
    return cd != null && cd.toUtc().isAfter(nowUtc.toUtc());
  }

  bool isDailyExhausted(DateTime nowUtc) =>
      effectiveDailyUsage(nowUtc) >= dailyLimit;

  Duration refillRemaining(DateTime nowUtc) {
    final DateTime u = nowUtc.toUtc();
    if (isCoolingDown(u)) {
      return cooldownUntil!.toUtc().difference(u);
    }
    return AiQuotaClock.nextDailyResetUtc(u).difference(u);
  }

  factory AiApiKeyEntry.fromJson(Map<String, dynamic> json) {
    return AiApiKeyEntry(
      id: (json['id'] ?? '').toString(),
      label: (json['label'] ?? 'Key').toString(),
      apiKey: (json['api_key'] ?? '').toString(),
      priorityOrder: (json['priority_order'] as num?)?.toInt() ?? 1,
      isActive: (json['is_active'] as bool?) ?? true,
      usageCount: (json['usage_count'] as num?)?.toInt() ?? 0,
      dailyUsageCount: (json['daily_usage_count'] as num?)?.toInt() ?? 0,
      dailyLimit: ((json['daily_limit'] as num?)?.toInt() ?? 1000).clamp(
        1,
        1000000,
      ),
      usagePtDate: json['usage_pt_date']?.toString(),
      lastUsedAt: json['last_used_at'] != null
          ? DateTime.tryParse(json['last_used_at'].toString())
          : null,
      cooldownUntil: json['cooldown_until'] != null
          ? DateTime.tryParse(json['cooldown_until'].toString())
          : null,
      lastError: json['last_error'] as String?,
    );
  }

  Map<String, dynamic> toSavePayload() => <String, dynamic>{
    'id': id,
    'label': label,
    'api_key': apiKey,
    'is_active': isActive,
    'daily_limit': dailyLimit,
  };

  AiApiKeyEntry copyWith({
    String? label,
    String? apiKey,
    int? priorityOrder,
    bool? isActive,
    int? usageCount,
    int? dailyUsageCount,
    int? dailyLimit,
    String? usagePtDate,
    DateTime? lastUsedAt,
    DateTime? cooldownUntil,
    String? lastError,
  }) {
    return AiApiKeyEntry(
      id: id,
      label: label ?? this.label,
      apiKey: apiKey ?? this.apiKey,
      priorityOrder: priorityOrder ?? this.priorityOrder,
      isActive: isActive ?? this.isActive,
      usageCount: usageCount ?? this.usageCount,
      dailyUsageCount: dailyUsageCount ?? this.dailyUsageCount,
      dailyLimit: dailyLimit ?? this.dailyLimit,
      usagePtDate: usagePtDate ?? this.usagePtDate,
      lastUsedAt: lastUsedAt ?? this.lastUsedAt,
      cooldownUntil: cooldownUntil ?? this.cooldownUntil,
      lastError: lastError ?? this.lastError,
    );
  }
}

class AiApiKeysRepository {
  AiApiKeysRepository(this._client, {List<AiApiKeyEntry>? initialDemoKeys}) {
    if (initialDemoKeys != null) {
      _demoKeys.addAll(initialDemoKeys);
    }
  }

  final SupabaseClient? _client;
  final List<AiApiKeyEntry> _demoKeys = <AiApiKeyEntry>[];

  Future<List<AiApiKeyEntry>> fetchKeys() async {
    if (_client == null) {
      return List<AiApiKeyEntry>.unmodifiable(_demoKeys);
    }
    final List<dynamic> rows = await _client
        .from('app_ai_api_keys')
        .select()
        .order('priority_order', ascending: true);
    return rows
        .map(
          (dynamic r) =>
              AiApiKeyEntry.fromJson(Map<String, dynamic>.from(r as Map)),
        )
        .toList();
  }

  Future<List<AiApiKeyEntry>> saveSeries(List<AiApiKeyEntry> keys) async {
    if (_client == null) {
      _demoKeys
        ..clear()
        ..addAll(
          List<AiApiKeyEntry>.generate(
            keys.length,
            (int i) => keys[i].copyWith(priorityOrder: i + 1),
          ),
        );
      return List<AiApiKeyEntry>.unmodifiable(_demoKeys);
    }

    final dynamic raw = await _client.rpc(
      'admin_save_ai_api_keys',
      params: <String, dynamic>{
        'p_keys': keys.map((AiApiKeyEntry k) => k.toSavePayload()).toList(),
      },
    );
    if (raw is List) {
      return raw
          .map(
            (dynamic r) =>
                AiApiKeyEntry.fromJson(Map<String, dynamic>.from(r as Map)),
          )
          .toList();
    }
    return fetchKeys();
  }
}

final Provider<AiApiKeysRepository> aiApiKeysRepositoryProvider =
    Provider<AiApiKeysRepository>((Ref ref) {
      return AiApiKeysRepository(ref.watch(supabaseClientProvider));
    });

/// Option 1 (Recommended): Emerald Pool Quota Summary Banner with live refill
/// countdown + Paste Box + Per-Key Live Quota Progress Bar & Refill Badge
/// inside the Drag-to-Reorder Series (`ReorderableListView`).
class AdminAiApiKeysCard extends ConsumerStatefulWidget {
  const AdminAiApiKeysCard({super.key, required this.isBn});

  final bool isBn;

  @override
  ConsumerState<AdminAiApiKeysCard> createState() => _AdminAiApiKeysCardState();
}

class _AdminAiApiKeysCardState extends ConsumerState<AdminAiApiKeysCard> {
  static const Uuid _uuid = Uuid();

  final TextEditingController _labelCtrl = TextEditingController();
  final TextEditingController _keyCtrl = TextEditingController();
  final TextEditingController _limitCtrl = TextEditingController(text: '1000');
  final Set<String> _revealedIds = <String>{};

  List<AiApiKeyEntry> _items = <AiApiKeyEntry>[];
  DateTime _nowUtc = DateTime.now().toUtc();
  Timer? _countdownTimer;
  bool _loading = true;
  bool _saving = false;
  bool _hasUnsavedChanges = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) {
        setState(() => _nowUtc = DateTime.now().toUtc());
      }
    });
  }

  @override
  void dispose() {
    _countdownTimer?.cancel();
    _labelCtrl.dispose();
    _keyCtrl.dispose();
    _limitCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final List<AiApiKeyEntry> rows = await ref
          .read(aiApiKeysRepositoryProvider)
          .fetchKeys();
      if (!mounted) return;
      setState(() {
        _items = List<AiApiKeyEntry>.from(rows);
        _nowUtc = DateTime.now().toUtc();
        _loading = false;
        _hasUnsavedChanges = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.toString();
      });
    }
  }

  Future<void> _pasteFromClipboard() async {
    try {
      final ClipboardData? data = await Clipboard.getData(
        Clipboard.kTextPlain,
      ).timeout(const Duration(milliseconds: 500));
      final String? clip = data?.text?.trim();
      if (clip != null && clip.isNotEmpty && mounted) {
        setState(() => _keyCtrl.text = clip);
      }
    } catch (_) {}
  }

  void _addKeyToSeries() {
    final bool bn = widget.isBn;
    final String rawKey = _keyCtrl.text.trim();
    if (rawKey.length < 10) {
      setState(() {
        _error = bn
            ? 'সঠিক Gemini API Key পেস্ট করুন (কমপক্ষে ১০ অক্ষর)'
            : 'Paste a valid Gemini API key (at least 10 characters)';
      });
      return;
    }
    if (_items.any((AiApiKeyEntry e) => e.apiKey == rawKey)) {
      setState(() {
        _error = bn
            ? 'এই API Key-টি ইতিমধ্যেই সিরিজে আছে'
            : 'This API key is already in the series';
      });
      return;
    }

    final int nextOrder = _items.length + 1;
    final String label = _labelCtrl.text.trim().isNotEmpty
        ? _labelCtrl.text.trim()
        : 'Key #$nextOrder';
    final int parsedLimit =
        (int.tryParse(_limitCtrl.text.trim()) ?? 1000).clamp(1, 1000000);

    setState(() {
      _items.add(
        AiApiKeyEntry(
          id: 'local-${_uuid.v4()}',
          label: label,
          apiKey: rawKey,
          priorityOrder: nextOrder,
          isActive: true,
          dailyLimit: parsedLimit,
          usagePtDate: AiQuotaClock.pacificDateString(_nowUtc),
        ),
      );
      _labelCtrl.clear();
      _keyCtrl.clear();
      _limitCtrl.text = '1000';
      _error = null;
      _hasUnsavedChanges = true;
    });
  }

  Future<void> _editDailyLimit(int index) async {
    final bool bn = widget.isBn;
    final AiApiKeyEntry item = _items[index];
    final TextEditingController ctrl = TextEditingController(
      text: item.dailyLimit.toString(),
    );
    final int? updated = await showDialog<int>(
      context: context,
      builder: (BuildContext ctx) {
        return AlertDialog(
          title: Text(
            bn ? 'দৈনিক লিমিট সেট করুন' : 'Set Daily Quota Limit',
            style: const TextStyle(fontSize: AppText.title, fontWeight: FontWeight.w800),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                item.label,
                style: TextStyle(
                  fontSize: AppText.label,
                  fontWeight: FontWeight.w700,
                  color: AppColors.textSecondary,
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: ctrl,
                keyboardType: TextInputType.number,
                inputFormatters: <TextInputFormatter>[
                  FilteringTextInputFormatter.digitsOnly,
                ],
                decoration: InputDecoration(
                  labelText: bn
                      ? 'দৈনিক সর্বোচ্চ কল (RPD)'
                      : 'Daily Requests Limit (RPD)',
                  hintText: '1000',
                  isDense: true,
                ),
              ),
            ],
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: Text(bn ? 'বাতিল' : 'Cancel'),
            ),
            FilledButton(
              onPressed: () {
                final int? val = int.tryParse(ctrl.text.trim());
                if (val != null && val >= 1) {
                  Navigator.of(ctx).pop(val.clamp(1, 1000000));
                }
              },
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.brandFill,
              ),
              child: Text(bn ? 'আপডেট' : 'Update'),
            ),
          ],
        );
      },
    );
    ctrl.dispose();

    if (updated != null && mounted) {
      setState(() {
        _items[index] = item.copyWith(dailyLimit: updated);
        _hasUnsavedChanges = true;
      });
    }
  }

  Future<void> _saveSeries() async {
    final bool bn = widget.isBn;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final List<AiApiKeyEntry> saved = await ref
          .read(aiApiKeysRepositoryProvider)
          .saveSeries(_items);
      if (!mounted) return;
      setState(() {
        _items = List<AiApiKeyEntry>.from(saved);
        _saving = false;
        _hasUnsavedChanges = false;
      });
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              bn
                  ? '✓ ${saved.length}টি AI API Key সিরিজে সেভ হয়েছে!'
                  : '✓ Saved ${saved.length} AI API key(s) in series!',
            ),
            backgroundColor: AppColors.brandFill,
            behavior: SnackBarBehavior.floating,
          ),
        );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = e.toString();
      });
    }
  }

  Widget _buildPoolSummaryBanner(bool bn) {
    final List<AiApiKeyEntry> activeKeys = _items
        .where((AiApiKeyEntry k) => k.isActive)
        .toList();
    final int totalUsed = activeKeys.fold<int>(
      0,
      (int sum, AiApiKeyEntry k) => sum + k.effectiveDailyUsage(_nowUtc),
    );
    final int totalLimit = activeKeys.fold<int>(
      0,
      (int sum, AiApiKeyEntry k) => sum + k.dailyLimit,
    );
    final int totalRemaining = (totalLimit - totalUsed).clamp(0, totalLimit);
    final double ratio = totalLimit <= 0
        ? 0
        : (totalUsed / totalLimit).clamp(0.0, 1.0);
    final Duration nextReset = AiQuotaClock.nextDailyResetUtc(
      _nowUtc,
    ).difference(_nowUtc);
    final String countdownLabel = AiQuotaClock.formatCountdown(
      nextReset,
      isBn: bn,
    );
    final bool isPdt = AiQuotaClock.isPacificDst(_nowUtc);
    final String bdtResetTime = isPdt
        ? (bn ? 'দুপুর ১:০০টা BDT' : '1:00 PM BDT')
        : (bn ? 'দুপুর ২:০০টা BDT' : '2:00 PM BDT');

    final Color barColor = ratio >= 0.95
        ? const Color(0xFFFCA5A5)
        : ratio >= 0.70
        ? const Color(0xFFFDE68A)
        : const Color(0xFF6EE7B7);

    return Container(
      key: const Key('admin_ai_pool_summary_banner'),
      padding: const EdgeInsets.all(15),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: <Color>[AppColors.heroDeep, AppColors.heroStart],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(20),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: (AppColors.dark ? Colors.black : const Color(0xFF064E3B)).withValues(alpha: 0.22),
            blurRadius: 14,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  bn
                      ? 'মোট আজকের কোটা (${AiQuotaClock.formatCount(activeKeys.length, isBn: true)}টি Key)'
                      : 'Total Daily Quota (${activeKeys.length} Keys)',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: AppText.small,
                    fontWeight: FontWeight.w700,
                    color: Colors.white.withValues(alpha: 0.88),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Container(
                key: const Key('admin_ai_refill_countdown_pill'),
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  bn
                      ? '⏳ $countdownLabel পর রিফিল'
                      : '⏳ Refill in $countdownLabel',
                  style: const TextStyle(
                    fontSize: AppText.caption,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFFFDE68A),
                  ),
                ),
              ),
              const SizedBox(width: 4),
              InkWell(
                onTap: _loading ? null : _load,
                borderRadius: BorderRadius.circular(999),
                child: Padding(
                  padding: const EdgeInsets.all(4),
                  child: Icon(
                    Icons.refresh_rounded,
                    size: 16,
                    color: Colors.white.withValues(alpha: 0.9),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: <Widget>[
              Flexible(
                child: Text(
                  '${AiQuotaClock.formatCount(totalUsed, isBn: bn)} / ${AiQuotaClock.formatCount(totalLimit, isBn: bn)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: AppText.heading,
                    fontWeight: FontWeight.w900,
                    color: Color(0xFFFDE68A),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                bn
                    ? 'বাকি ${AiQuotaClock.formatCount(totalRemaining, isBn: true)}'
                    : '${AiQuotaClock.formatCount(totalRemaining, isBn: false)} left',
                style: const TextStyle(
                  fontSize: AppText.small,
                  fontWeight: FontWeight.w700,
                  color: Colors.white,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: LinearProgressIndicator(
              value: ratio,
              minHeight: 7,
              backgroundColor: Colors.white.withValues(alpha: 0.22),
              valueColor: AlwaysStoppedAnimation<Color>(barColor),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            bn
                ? 'Google Midnight PT রিসেট · প্রতিদিন $bdtResetTime'
                : 'Google Midnight PT reset · Daily at $bdtResetTime',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: AppText.caption,
              fontWeight: FontWeight.w600,
              color: Colors.white.withValues(alpha: 0.78),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStatusPill(AiApiKeyEntry item, bool bn) {
    final bool cooling = item.isCoolingDown(_nowUtc);
    final bool exhausted = item.isDailyExhausted(_nowUtc);
    final double ratio = item.usageRatio(_nowUtc);

    late final String label;
    late final Color bg;
    late final Color fg;

    if (!item.isActive) {
      label = bn ? 'নিষ্ক্রিয়' : 'Paused';
      bg = AppColors.borderSubtle;
      fg = AppColors.textSecondary;
    } else if (cooling || exhausted) {
      label = bn ? '⏳ লিমিট শেষ' : '⏳ Rate Limited';
      bg = AppColors.expenseSoft;
      fg = AppColors.expenseRed;
    } else if (ratio >= 0.75) {
      final int pct = (ratio * 100).round();
      label = bn
          ? '⚠️ ${AiQuotaClock.formatCount(pct, isBn: true)}% পূর্ণ'
          : '⚠️ $pct% used';
      bg = AppColors.warningSoft;
      fg = AppColors.warningText;
    } else {
      label = bn ? '● সক্রিয়' : '● Active';
      bg = AppColors.incomeSoft;
      fg = AppColors.incomeGreen;
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: TextStyle(fontSize: AppText.caption, fontWeight: FontWeight.w800, color: fg),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bool bn = widget.isBn;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        // Option 1 Hero Pool Quota Summary Banner
        _buildPoolSummaryBanner(bn),
        const SizedBox(height: 12),

        // Top Card: Paste Box + Custom Label + Daily Limit + Add to Series
        Container(
          padding: const EdgeInsets.all(16),
          decoration: AppTheme.elevatedCardDecoration(radius: 22),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Icon(
                    Icons.auto_awesome_rounded,
                    color: AppColors.indigoStart,
                    size: 20,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      bn
                          ? 'Gemini AI API Key সিরিজ যোগ করুন'
                          : 'Add Gemini AI API Key',
                      style: TextStyle(
                        fontSize: AppText.title,
                        fontWeight: FontWeight.w800,
                        color: AppColors.textPrimary,
                      ),
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: AppColors.tealSoft,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      bn ? 'অটো-ফেইলওভার' : 'Auto-Failover',
                      style: TextStyle(
                        fontSize: AppText.caption,
                        fontWeight: FontWeight.w700,
                        color: AppColors.indigoStart,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                bn
                    ? '১ম কী-এর লিমিট শেষ হলে অটোমেটিক ২য় → ৩য় কী চালু হবে।'
                    : 'When Key #1 hits quota, the server automatically fails over to Key #2 → #3.',
                style: TextStyle(
                  fontSize: AppText.small,
                  color: AppColors.textSecondary,
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: <Widget>[
                  Expanded(
                    flex: 3,
                    child: TextField(
                      key: const Key('admin_ai_key_label_field'),
                      controller: _labelCtrl,
                      decoration: InputDecoration(
                        labelText: bn
                            ? 'লেবেল (যেমন: রকিবুল)'
                            : 'Label (e.g. Primary)',
                        isDense: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    flex: 2,
                    child: TextField(
                      key: const Key('admin_ai_key_limit_field'),
                      controller: _limitCtrl,
                      keyboardType: TextInputType.number,
                      inputFormatters: <TextInputFormatter>[
                        FilteringTextInputFormatter.digitsOnly,
                      ],
                      decoration: InputDecoration(
                        labelText: bn ? 'দৈনিক লিমিট' : 'Daily Limit',
                        isDense: true,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              TextField(
                key: const Key('admin_ai_key_input_field'),
                controller: _keyCtrl,
                decoration: InputDecoration(
                  labelText: bn
                      ? 'Gemini API Key পেস্ট করুন'
                      : 'Paste Gemini API Key',
                  isDense: true,
                  suffixIcon: IconButton(
                    tooltip: bn ? 'পেস্ট করুন' : 'Paste',
                    onPressed: _pasteFromClipboard,
                    icon: Icon(
                      Icons.content_paste_rounded,
                      color: AppColors.indigoStart,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              OutlinedButton.icon(
                key: const Key('admin_ai_key_add_btn'),
                onPressed: _addKeyToSeries,
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppColors.indigoStart,
                  backgroundColor: AppColors.tealSoft,
                  side: BorderSide(color: AppColors.indigoStart),
                  padding: const EdgeInsets.symmetric(vertical: 11),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                icon: const Icon(Icons.add_circle_outline_rounded, size: 18),
                label: Text(
                  bn ? 'সিরিজে যোগ করুন' : 'Add to Series',
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // Bottom Card: Option 1 Per-Key Quota Progress Bar + Drag-to-Reorder Series
        Container(
          padding: const EdgeInsets.all(16),
          decoration: AppTheme.elevatedCardDecoration(radius: 22),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      bn
                          ? 'সিরিজ অর্ডার ও লাইভ কোটা · ${AiQuotaClock.formatCount(_items.length, isBn: true)}টি'
                          : 'Key Series & Live Quota · ${_items.length}',
                      style: TextStyle(
                        fontSize: AppText.body,
                        fontWeight: FontWeight.w800,
                        color: AppColors.textPrimary,
                      ),
                    ),
                  ),
                  if (_hasUnsavedChanges)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.warningSoft,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        bn ? 'সেভ বাকি' : 'Unsaved',
                        style: TextStyle(
                          fontSize: AppText.caption,
                          fontWeight: FontWeight.w700,
                          color: AppColors.warningText,
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              if (_loading)
                Padding(
                  padding: EdgeInsets.symmetric(vertical: 20),
                  child: Center(
                    child: CircularProgressIndicator(
                      color: AppColors.indigoStart,
                    ),
                  ),
                )
              else if (_items.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  child: Text(
                    bn
                        ? 'এখনো কোনো API Key যোগ করা হয়নি। উপরের বক্সে পেস্ট করে অ্যাড করুন।'
                        : 'No API keys added yet. Paste a key above and tap Add to Series.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: AppText.label,
                      color: AppColors.textSecondary,
                    ),
                  ),
                )
              else
                ReorderableListView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  buildDefaultDragHandles: false,
                  itemCount: _items.length,
                  onReorderItem: (int oldIndex, int newIndex) {
                    setState(() {
                      final AiApiKeyEntry moved = _items.removeAt(oldIndex);
                      _items.insert(newIndex, moved);
                      _hasUnsavedChanges = true;
                    });
                  },
                  itemBuilder: (BuildContext context, int index) {
                    final AiApiKeyEntry item = _items[index];
                    final bool revealed = _revealedIds.contains(item.id);
                    final int usedToday = item.effectiveDailyUsage(_nowUtc);
                    final double ratio = item.usageRatio(_nowUtc);
                    final bool cooling = item.isCoolingDown(_nowUtc);
                    final bool exhausted = item.isDailyExhausted(_nowUtc);
                    final String refillText = AiQuotaClock.formatCountdown(
                      item.refillRemaining(_nowUtc),
                      isBn: bn,
                    );
                    final Color barColor = (cooling || exhausted || ratio >= 0.95)
                        ? AppColors.expenseRed
                        : ratio >= 0.70
                        ? AppColors.warningBright
                        : AppColors.indigoStart;

                    return Container(
                      key: ValueKey<String>(item.id),
                      margin: const EdgeInsets.only(bottom: 10),
                      padding: const EdgeInsets.all(11),
                      decoration: BoxDecoration(
                        color: item.isActive
                            ? AppColors.surfaceMuted
                            : AppColors.surfaceMuted,
                        borderRadius: BorderRadius.circular(15),
                        border: Border.all(
                          color: (cooling || exhausted || item.lastError != null)
                              ? AppColors.expenseRed.withValues(alpha: 0.42)
                              : AppColors.borderSubtle,
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: <Widget>[
                          // Header row: drag + rank + label + status pill + actions
                          Row(
                            children: <Widget>[
                              ReorderableDragStartListener(
                                index: index,
                                child: Padding(
                                  padding: EdgeInsets.only(right: 6),
                                  child: Icon(
                                    Icons.drag_indicator_rounded,
                                    color: AppColors.textSecondary,
                                    size: 19,
                                  ),
                                ),
                              ),
                              Container(
                                width: 22,
                                height: 22,
                                decoration: BoxDecoration(
                                  color: index == 0 && item.isActive
                                      ? AppColors.brandFill
                                      : AppColors.textSecondary,
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                alignment: Alignment.center,
                                child: Text(
                                  '${index + 1}',
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: AppText.caption,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  item.label,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: AppText.label,
                                    fontWeight: FontWeight.w800,
                                    color: AppColors.textPrimary,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 6),
                              _buildStatusPill(item, bn),
                            ],
                          ),
                          const SizedBox(height: 4),

                          // Masked key + compact action icons
                          Row(
                            children: <Widget>[
                              const SizedBox(width: 26),
                              Expanded(
                                child: Text(
                                  revealed ? item.apiKey : item.maskedKey,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: AppText.caption,
                                    color: AppColors.textSecondary,
                                    fontFamily: 'monospace',
                                  ),
                                ),
                              ),
                              IconButton(
                                tooltip: bn ? 'লিমিট এডিট' : 'Edit daily limit',
                                visualDensity: VisualDensity.compact,
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints(
                                  minWidth: 30,
                                  minHeight: 28,
                                ),
                                onPressed: () => _editDailyLimit(index),
                                icon: Icon(
                                  Icons.tune_rounded,
                                  size: 16,
                                  color: AppColors.indigoStart,
                                ),
                              ),
                              IconButton(
                                visualDensity: VisualDensity.compact,
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints(
                                  minWidth: 30,
                                  minHeight: 28,
                                ),
                                onPressed: () {
                                  setState(() {
                                    if (revealed) {
                                      _revealedIds.remove(item.id);
                                    } else {
                                      _revealedIds.add(item.id);
                                    }
                                  });
                                },
                                icon: Icon(
                                  revealed
                                      ? Icons.visibility_off_outlined
                                      : Icons.visibility_outlined,
                                  size: 16,
                                  color: AppColors.textSecondary,
                                ),
                              ),
                              IconButton(
                                key: Key('admin_ai_key_delete_${item.id}'),
                                visualDensity: VisualDensity.compact,
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints(
                                  minWidth: 30,
                                  minHeight: 28,
                                ),
                                onPressed: () {
                                  setState(() {
                                    _items.removeAt(index);
                                    _hasUnsavedChanges = true;
                                  });
                                },
                                icon: Icon(
                                  Icons.delete_outline_rounded,
                                  size: 17,
                                  color: AppColors.expenseRed,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),

                          // Daily usage / limit + Refill countdown row
                          Row(
                            children: <Widget>[
                              Expanded(
                                child: Text(
                                  bn
                                      ? 'আজ: ${AiQuotaClock.formatCount(usedToday, isBn: true)} / ${AiQuotaClock.formatCount(item.dailyLimit, isBn: true)} (মোট ${AiQuotaClock.formatCount(item.usageCount, isBn: true)})'
                                      : 'Today: ${AiQuotaClock.formatCount(usedToday, isBn: false)} / ${AiQuotaClock.formatCount(item.dailyLimit, isBn: false)} (Total ${AiQuotaClock.formatCount(item.usageCount, isBn: false)})',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: AppText.caption,
                                    fontWeight: FontWeight.w600,
                                    color: AppColors.textSecondary,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 6),
                              Text(
                                bn ? 'রিফিল: $refillText' : 'Refill: $refillText',
                                style: TextStyle(
                                  fontSize: AppText.caption,
                                  fontWeight: FontWeight.w800,
                                  color: (cooling || exhausted)
                                      ? AppColors.expenseRed
                                      : AppColors.indigoStart,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 5),

                          // Live quota progress bar
                          ClipRRect(
                            borderRadius: BorderRadius.circular(999),
                            child: LinearProgressIndicator(
                              value: (cooling || exhausted) ? 1.0 : ratio,
                              minHeight: 6,
                              backgroundColor: AppColors.borderSubtle,
                              valueColor: AlwaysStoppedAnimation<Color>(
                                barColor,
                              ),
                            ),
                          ),
                          if (item.lastError != null &&
                              item.lastError!.trim().isNotEmpty) ...<Widget>[
                            const SizedBox(height: 5),
                            Text(
                              bn
                                  ? '⚠️ সর্বশেষ এরর: ${item.lastError}'
                                  : '⚠️ Last error: ${item.lastError}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: AppText.caption,
                                fontWeight: FontWeight.w600,
                                color: AppColors.expenseRed,
                              ),
                            ),
                          ],
                        ],
                      ),
                    );
                  },
                ),
              if (_error != null) ...<Widget>[
                const SizedBox(height: 8),
                Text(
                  _error!,
                  style: TextStyle(
                    color: AppColors.expenseRed,
                    fontSize: AppText.small,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
              const SizedBox(height: 12),
              FilledButton.icon(
                key: const Key('admin_ai_key_save_series_btn'),
                onPressed: _saving ? null : _saveSeries,
                style: FilledButton.styleFrom(
                  backgroundColor: AppColors.brandFill,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 13),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                icon: _saving
                    ? const SizedBox(
                        width: 17,
                        height: 17,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(Icons.save_rounded, size: 18),
                label: Text(
                  bn ? 'সিরিজ সেভ করুন' : 'Save API Key Series',
                  style: const TextStyle(
                    fontSize: AppText.body,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
