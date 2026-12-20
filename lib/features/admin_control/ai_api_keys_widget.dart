import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import '../../core/supabase/supabase_client_provider.dart';
import '../../core/theme/app_theme.dart';

@immutable
class AiApiKeyEntry {
  const AiApiKeyEntry({
    required this.id,
    required this.label,
    required this.apiKey,
    required this.priorityOrder,
    this.isActive = true,
    this.usageCount = 0,
    this.lastError,
  });

  final String id;
  final String label;
  final String apiKey;
  final int priorityOrder;
  final bool isActive;
  final int usageCount;
  final String? lastError;

  String get maskedKey {
    final String k = apiKey.trim();
    if (k.length <= 10) return '••••••••';
    return '${k.substring(0, 7)}••••${k.substring(k.length - 4)}';
  }

  factory AiApiKeyEntry.fromJson(Map<String, dynamic> json) {
    return AiApiKeyEntry(
      id: (json['id'] ?? '').toString(),
      label: (json['label'] ?? 'Key').toString(),
      apiKey: (json['api_key'] ?? '').toString(),
      priorityOrder: (json['priority_order'] as num?)?.toInt() ?? 1,
      isActive: (json['is_active'] as bool?) ?? true,
      usageCount: (json['usage_count'] as num?)?.toInt() ?? 0,
      lastError: json['last_error'] as String?,
    );
  }

  Map<String, dynamic> toSavePayload() => <String, dynamic>{
    'id': id,
    'label': label,
    'api_key': apiKey,
    'is_active': isActive,
  };

  AiApiKeyEntry copyWith({
    String? label,
    String? apiKey,
    int? priorityOrder,
    bool? isActive,
    int? usageCount,
    String? lastError,
  }) {
    return AiApiKeyEntry(
      id: id,
      label: label ?? this.label,
      apiKey: apiKey ?? this.apiKey,
      priorityOrder: priorityOrder ?? this.priorityOrder,
      isActive: isActive ?? this.isActive,
      usageCount: usageCount ?? this.usageCount,
      lastError: lastError ?? this.lastError,
    );
  }
}

class AiApiKeysRepository {
  AiApiKeysRepository(this._client);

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
        .map((dynamic r) => AiApiKeyEntry.fromJson(Map<String, dynamic>.from(r as Map)))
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

/// Option 3: Top Paste Box (Custom Label + API Key + Paste + Add) +
/// Bottom Drag-to-Reorder Series (`ReorderableListView`) + Save Button.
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
  final Set<String> _revealedIds = <String>{};

  List<AiApiKeyEntry> _items = <AiApiKeyEntry>[];
  bool _loading = true;
  bool _saving = false;
  bool _hasUnsavedChanges = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _labelCtrl.dispose();
    _keyCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final List<AiApiKeyEntry> rows =
          await ref.read(aiApiKeysRepositoryProvider).fetchKeys();
      if (!mounted) return;
      setState(() {
        _items = List<AiApiKeyEntry>.from(rows);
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
      final ClipboardData? data = await Clipboard.getData(Clipboard.kTextPlain)
          .timeout(const Duration(milliseconds: 500));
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
        : (bn ? 'Key #$nextOrder' : 'Key #$nextOrder');

    setState(() {
      _items.add(
        AiApiKeyEntry(
          id: 'local-${_uuid.v4()}',
          label: label,
          apiKey: rawKey,
          priorityOrder: nextOrder,
          isActive: true,
        ),
      );
      _labelCtrl.clear();
      _keyCtrl.clear();
      _error = null;
      _hasUnsavedChanges = true;
    });
  }

  Future<void> _saveSeries() async {
    final bool bn = widget.isBn;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final List<AiApiKeyEntry> saved =
          await ref.read(aiApiKeysRepositoryProvider).saveSeries(_items);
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
            backgroundColor: AppColors.indigoStart,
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

  @override
  Widget build(BuildContext context) {
    final bool bn = widget.isBn;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        // Top Card: Paste Box + Custom Label + Add to Series (Option 3)
        Container(
          padding: const EdgeInsets.all(16),
          decoration: AppTheme.elevatedCardDecoration(radius: 22),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Row(
                children: <Widget>[
                  const Icon(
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
                      style: const TextStyle(
                        fontSize: 15,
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
                      color: const Color(0xFFE3F2EF),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      bn ? 'অটো-ফেইলওভার' : 'Auto-Failover',
                      style: const TextStyle(
                        fontSize: 10.5,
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
                style: const TextStyle(
                  fontSize: 12,
                  color: AppColors.textSecondary,
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const Key('admin_ai_key_label_field'),
                controller: _labelCtrl,
                decoration: InputDecoration(
                  labelText: bn
                      ? 'লেবেল (যেমন: রকিবুল জিমেইল)'
                      : 'Label (e.g. Rokibul Gmail)',
                  isDense: true,
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                key: const Key('admin_ai_key_input_field'),
                controller: _keyCtrl,
                decoration: InputDecoration(
                  labelText: bn ? 'Gemini API Key পেস্ট করুন' : 'Paste Gemini API Key',
                  isDense: true,
                  suffixIcon: IconButton(
                    tooltip: bn ? 'পেস্ট করুন' : 'Paste',
                    onPressed: _pasteFromClipboard,
                    icon: const Icon(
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
                  backgroundColor: const Color(0xFFF0FDFA),
                  side: const BorderSide(color: AppColors.indigoStart),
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

        // Bottom Card: Drag-to-Reorder Series List + Save Button (Option 3)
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
                          ? 'সিরিজ অর্ডার (টেনে সাজান) · ${_items.length}টি'
                          : 'Key Series Order (Drag to Reorder) · ${_items.length}',
                      style: const TextStyle(
                        fontSize: 14,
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
                        color: const Color(0xFFFEF3C7),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        bn ? 'সেভ বাকি' : 'Unsaved',
                        style: const TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFFB45309),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              if (_loading)
                const Padding(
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
                    style: const TextStyle(
                      fontSize: 12.5,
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

                    return Container(
                      key: ValueKey<String>(item.id),
                      margin: const EdgeInsets.only(bottom: 8),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: item.isActive
                            ? const Color(0xFFF8FAFC)
                            : const Color(0xFFF1F5F9),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: item.lastError != null
                              ? AppColors.expenseRed.withValues(alpha: 0.4)
                              : AppColors.borderSubtle,
                        ),
                      ),
                      child: Row(
                        children: <Widget>[
                          ReorderableDragStartListener(
                            index: index,
                            child: const Padding(
                              padding: EdgeInsets.only(right: 8),
                              child: Icon(
                                Icons.drag_indicator_rounded,
                                color: AppColors.textSecondary,
                                size: 20,
                              ),
                            ),
                          ),
                          Container(
                            width: 24,
                            height: 24,
                            decoration: BoxDecoration(
                              color: index == 0 && item.isActive
                                  ? AppColors.indigoStart
                                  : AppColors.textSecondary,
                              borderRadius: BorderRadius.circular(7),
                            ),
                            alignment: Alignment.center,
                            child: Text(
                              '${index + 1}',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 11.5,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                          const SizedBox(width: 9),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                                Text(
                                  item.label,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                    color: AppColors.textPrimary,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  revealed ? item.apiKey : item.maskedKey,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 11,
                                    color: AppColors.textSecondary,
                                    fontFamily: 'monospace',
                                  ),
                                ),
                                if (item.usageCount > 0 ||
                                    item.lastError != null) ...<Widget>[
                                  const SizedBox(height: 2),
                                  Text(
                                    item.lastError != null
                                        ? (bn
                                              ? '⚠️ এরর: অটো-স্কিপড'
                                              : '⚠️ Error: auto-skipped')
                                        : (bn
                                              ? 'ব্যবহৃত: ${item.usageCount} বার'
                                              : 'Used: ${item.usageCount} calls'),
                                    style: TextStyle(
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w600,
                                      color: item.lastError != null
                                          ? AppColors.expenseRed
                                          : AppColors.incomeGreen,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                          IconButton(
                            visualDensity: VisualDensity.compact,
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
                              size: 18,
                              color: AppColors.textSecondary,
                            ),
                          ),
                          IconButton(
                            key: Key('admin_ai_key_delete_${item.id}'),
                            visualDensity: VisualDensity.compact,
                            onPressed: () {
                              setState(() {
                                _items.removeAt(index);
                                _hasUnsavedChanges = true;
                              });
                            },
                            icon: const Icon(
                              Icons.delete_outline_rounded,
                              size: 19,
                              color: AppColors.expenseRed,
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              if (_error != null) ...<Widget>[
                const SizedBox(height: 8),
                Text(
                  _error!,
                  style: const TextStyle(
                    color: AppColors.expenseRed,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
              const SizedBox(height: 12),
              FilledButton.icon(
                key: const Key('admin_ai_key_save_series_btn'),
                onPressed: _saving ? null : _saveSeries,
                style: FilledButton.styleFrom(
                  backgroundColor: AppColors.indigoStart,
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
                    fontSize: 14,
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
