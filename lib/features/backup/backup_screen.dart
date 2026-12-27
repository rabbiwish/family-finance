import 'dart:convert';
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart' show openFile;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/money/paisa_formatter.dart';
import '../../core/supabase/supabase_client_provider.dart';
import '../../core/theme/app_theme.dart';
import '../dues/dues_sheets.dart' show formatDueDate;
import '../investments/investment_sheets.dart' show SheetErrorBanner, tr;
import '../onboarding/onboarding_repository.dart';
import 'backup_repository.dart';

/// Picks a file and returns its bytes, or `null` when cancelled.
final Provider<Future<Uint8List?> Function()> backupFilePickerProvider =
    Provider<Future<Uint8List?> Function()>(
      // No type filter: phones often label a .json file as something else.
      (Ref _) => () async => (await openFile())?.readAsBytes(),
    );

final Provider<Future<void> Function(Uint8List bytes, String name)>
backupShareProvider =
    Provider<Future<void> Function(Uint8List bytes, String name)>(
      (Ref _) => (Uint8List bytes, String name) => SharePlus.instance.share(
        ShareParams(
          files: <XFile>[
            XFile.fromData(bytes, mimeType: 'application/json', name: name),
          ],
          fileNameOverrides: <String>[name],
          subject: name,
        ),
      ),
    );

const int _maxFileBytes = 40 * 1024 * 1024;

String mapBackupError(Object error, AppStrings s) {
  final String msg = error.toString();
  if (msg.contains('BACKUP_OLD_FORMAT')) {
    return tr(
      s,
      'এটা পুরোনো ভার্সনের ফাইল, এতে সব তথ্য নেই। তাই এটা দিয়ে ফেরানো যাবে না।',
      'This file is from an older version and is not complete, so it cannot be restored.',
    );
  }
  if (msg.contains('BACKUP_OTHER_FAMILY')) {
    return tr(
      s,
      'এটা অন্য পরিবারের ব্যাকআপ।',
      'This backup belongs to another family.',
    );
  }
  if (msg.contains('BACKUP_DAMAGED')) {
    return tr(
      s,
      'ফাইলটা নষ্ট বা বদলানো হয়েছে, তাই ব্যবহার করা যাবে না।',
      'The file is damaged or was changed, so it cannot be used.',
    );
  }
  if (msg.contains('BACKUP_NOT_A_BACKUP')) {
    return tr(
      s,
      'এটা এই অ্যাপের ব্যাকআপ ফাইল নয়।',
      'This is not a backup file of this app.',
    );
  }
  if (msg.contains('BACKUP_TOO_NEW')) {
    return tr(
      s,
      'ফাইলটা নতুন ভার্সনের। আগে অ্যাপ আপডেট করুন।',
      'The file is from a newer version. Update the app first.',
    );
  }
  if (msg.contains('BACKUP_NOT_FOUND')) {
    return tr(s, 'কপিটা আর নেই।', 'This copy no longer exists.');
  }
  if (msg.contains('FORBIDDEN_HEAD_ONLY')) {
    return tr(
      s,
      'শুধু পরিবারের প্রধান এটা করতে পারেন।',
      'Only the family head can do this.',
    );
  }
  return tr(
    s,
    'কাজটা হয়নি, আপনার হিসাব যেমন ছিল তেমনই আছে। ইন্টারনেট দেখে আবার চেষ্টা করুন।',
    'It did not work and your data is unchanged. Check the internet and try again.',
  );
}

String _when(DateTime t, AppStrings s) {
  final int hour = t.hour % 12 == 0 ? 12 : t.hour % 12;
  final String clock =
      '$hour:${t.minute.toString().padLeft(2, '0')} ${t.hour < 12 ? 'AM' : 'PM'}';
  return '${formatDueDate(t, s)}, ${PaisaFormatter.toLocalizedDigits(clock, s.locale)}';
}

/// Settings > Backup: save a file, see the nightly copies, go back to one.
class BackupScreen extends ConsumerStatefulWidget {
  const BackupScreen({super.key});

  @override
  ConsumerState<BackupScreen> createState() => _BackupScreenState();
}

class _BackupScreenState extends ConsumerState<BackupScreen> {
  bool _busy = false;
  String? _error;

  Future<void> _run(AppStrings s, Future<void> Function() job) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await job();
    } catch (e) {
      if (mounted) setState(() => _error = mapBackupError(e, s));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _saveFile(String familyId, AppStrings s) => _run(s, () async {
    final Map<String, dynamic> doc = await ref
        .read(backupRepositoryProvider)
        .file(familyId);
    final DateTime n = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    await ref.read(backupShareProvider)(
      Uint8List.fromList(utf8.encode(jsonEncode(doc))),
      'family-finance-backup-${n.year}-${two(n.month)}-${two(n.day)}.json',
    );
  });

  Future<void> _pickFile(AppStrings s) => _run(s, () async {
    final Uint8List? bytes = await ref.read(backupFilePickerProvider)();
    if (bytes == null || !mounted) return;
    Object? doc;
    if (bytes.length <= _maxFileBytes) {
      try {
        doc = jsonDecode(utf8.decode(bytes));
      } on FormatException {
        doc = null;
      }
    }
    if (doc is! Map<String, dynamic>) {
      throw StateError('BACKUP_NOT_A_BACKUP');
    }
    await _open(BackupSource.file(doc));
  });

  Future<void> _open(BackupSource source) async {
    final bool? restored = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => RestorePreviewScreen(source: source),
      ),
    );
    if (restored == true && mounted) {
      final AppStrings s = AppStrings.of(ref.read(appLocaleProvider));
      ref.invalidate(backupCopiesProvider);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 8),
          content: Text(
            tr(
              s,
              'হিসাব ফেরানো হয়েছে। ভুল হলে তালিকার প্রথমটা থেকে আগের অবস্থায় ফিরতে পারবেন।',
              'Your data is restored. If this was a mistake, go back with the first copy in the list.',
            ),
          ),
        ),
      );
    }
  }

  String _kind(BackupKind k, AppStrings s) => switch (k) {
    BackupKind.nightly => tr(s, 'রাতের কপি', 'Nightly copy'),
    BackupKind.beforeRestore => tr(
      s,
      'ফেরানোর ঠিক আগের অবস্থা',
      'Just before a restore',
    ),
    BackupKind.beforeReset => tr(
      s,
      'সব ডেটা মোছার ঠিক আগের অবস্থা',
      'Just before deleting all data',
    ),
  };

  @override
  Widget build(BuildContext context) {
    final AppStrings s = AppStrings.of(ref.watch(appLocaleProvider));
    final ActiveFamilyContext? m = ref.watch(currentMembershipProvider).value;
    final AsyncValue<List<BackupCopy>> copies = ref.watch(backupCopiesProvider);
    final TextStyle soft = TextStyle(
      fontSize: AppText.label,
      color: AppColors.textSecondary,
    );
    final bool isHead = m?.member.isHead ?? false;

    return Scaffold(
      appBar: AppBar(title: Text(tr(s, 'ব্যাকআপ', 'Backup'))),
      body: m == null
          ? const Center(child: CircularProgressIndicator())
          : !isHead
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(28),
                child: Text(
                  mapBackupError(StateError('FORBIDDEN_HEAD_ONLY'), s),
                  textAlign: TextAlign.center,
                ),
              ),
            )
          : ListView(
              padding: EdgeInsets.fromLTRB(
                16,
                12,
                16,
                28 + MediaQuery.viewPaddingOf(context).bottom,
              ),
              children: <Widget>[
                if (_busy) const LinearProgressIndicator(),
                if (_error != null) ...<Widget>[
                  SheetErrorBanner(_error!),
                  const SizedBox(height: 12),
                ],
                _Section(
                  title: tr(s, 'ফাইল হিসেবে রাখুন', 'Keep a file'),
                  children: <Widget>[
                    Text(
                      tr(
                        s,
                        'মাসে একবার পুরো হিসাবের ফাইল Drive বা অন্য নিরাপদ জায়গায় রাখুন। রসিদের ছবি ফাইলে থাকে না।',
                        'Once a month, keep a file of everything on Drive or somewhere safe. Receipt photos are not in the file.',
                      ),
                      style: soft,
                    ),
                    const SizedBox(height: 12),
                    FilledButton.icon(
                      key: const Key('backup_save_file'),
                      onPressed: _busy ? null : () => _saveFile(m.family.id, s),
                      icon: const Icon(Icons.ios_share_rounded, size: 18),
                      label: Text(tr(s, 'ব্যাকআপ ফাইল বানান', 'Make a backup file')),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                _Section(
                  title: tr(s, 'আগের অবস্থায় ফিরুন', 'Go back to a copy'),
                  children: <Widget>[
                    Text(
                      tr(
                        s,
                        'কিছু বদলালে প্রতি রাতে নিজে থেকে একটা কপি থাকে। একটা বাছলে আগে দেখাবে কী কী বদলাবে।',
                        'A copy is kept every night when something changed. Choose one to first see what would change.',
                      ),
                      style: soft,
                    ),
                    const SizedBox(height: 6),
                    if (copies.isLoading && !copies.hasValue)
                      const Padding(
                        padding: EdgeInsets.all(16),
                        child: Center(child: CircularProgressIndicator()),
                      )
                    else if (copies.hasError)
                      TextButton(
                        onPressed: () => ref.invalidate(backupCopiesProvider),
                        child: Text(
                          tr(
                            s,
                            'তালিকা আনা যায়নি। আবার চেষ্টা করুন',
                            'Could not load the list. Try again',
                          ),
                        ),
                      )
                    else if ((copies.value ?? const <BackupCopy>[]).isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        child: Text(
                          tr(
                            s,
                            'এখনো কোনো কপি নেই। আজ রাতে প্রথমটা হবে।',
                            'No copies yet. The first is made tonight.',
                          ),
                        ),
                      )
                    else
                      for (final BackupCopy c in copies.value!)
                        Material(
                          type: MaterialType.transparency,
                          child: ListTile(
                            key: Key('backup_copy_${c.id}'),
                            contentPadding: EdgeInsets.zero,
                            enabled: !_busy,
                            leading: Icon(
                              c.kind == BackupKind.nightly
                                  ? Icons.nightlight_outlined
                                  : Icons.history_rounded,
                              color: AppColors.indigoStart,
                            ),
                            title: Text(_when(c.createdAt, s)),
                            subtitle: Text(
                              '${_kind(c.kind, s)} · ${PaisaFormatter.toLocalizedDigits('${c.entries}', s.locale)}${tr(s, 'টি লেনদেন', ' entries')}',
                            ),
                            trailing: const Icon(Icons.chevron_right_rounded),
                            onTap: () => _open(BackupSource.copy(c.id)),
                          ),
                        ),
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      key: const Key('backup_pick_file'),
                      onPressed: _busy ? null : () => _pickFile(s),
                      icon: const Icon(Icons.folder_open_rounded, size: 18),
                      label: Text(tr(s, 'ফাইল থেকে ফেরান', 'Restore from a file')),
                    ),
                  ],
                ),
              ],
            ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(16),
    decoration: AppTheme.elevatedCardDecoration(radius: 22),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Text(
          title,
          style: TextStyle(
            fontSize: AppText.title,
            fontWeight: FontWeight.w700,
            color: AppColors.textPrimary,
          ),
        ),
        const SizedBox(height: 4),
        ...children,
      ],
    ),
  );
}

/// Shows what would change. Pops `true` once the data is restored.
class RestorePreviewScreen extends ConsumerStatefulWidget {
  const RestorePreviewScreen({super.key, required this.source});

  final BackupSource source;

  @override
  ConsumerState<RestorePreviewScreen> createState() =>
      _RestorePreviewScreenState();
}

class _RestorePreviewScreenState extends ConsumerState<RestorePreviewScreen> {
  RestorePreview? _preview;
  String? _error;
  bool _restoring = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final AppStrings s = AppStrings.of(ref.read(appLocaleProvider));
    try {
      final ActiveFamilyContext m = (await ref.read(
        currentMembershipProvider.future,
      ))!;
      final RestorePreview p = await ref
          .read(backupRepositoryProvider)
          .preview(m.family.id, widget.source);
      if (mounted) setState(() => _preview = p);
    } catch (e) {
      if (mounted) setState(() => _error = mapBackupError(e, s));
    }
  }

  Future<void> _restore(RestorePreview p, AppStrings s) async {
    final bool? yes = await showDialog<bool>(
      context: context,
      builder: (BuildContext c) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
        title: Text(tr(s, 'হিসাব ফেরাবেন?', 'Restore your data?')),
        content: Text(
          tr(
            s,
            'পুরো পরিবারের হিসাব ${_when(p.createdAt, s)}-এর মতো হয়ে যাবে। এখনকার অবস্থার একটা কপি ৩০ দিন থাকবে।',
            'The whole family\'s data becomes what it was on ${_when(p.createdAt, s)}. A copy of how it is now is kept for 30 days.',
          ),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(c).pop(false),
            child: Text(s.cancel),
          ),
          FilledButton(
            key: const Key('confirm_restore_button'),
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.expenseFill,
              minimumSize: const Size(110, 42),
            ),
            onPressed: () => Navigator.of(c).pop(true),
            child: Text(tr(s, 'ফেরান', 'Restore')),
          ),
        ],
      ),
    );
    if (yes != true || !mounted) return;
    setState(() {
      _restoring = true;
      _error = null;
    });
    try {
      final ActiveFamilyContext m = (await ref.read(
        currentMembershipProvider.future,
      ))!;
      await ref
          .read(backupRepositoryProvider)
          .restore(m.family.id, widget.source);
      if (!mounted) return;
      invalidateAllFamilyData(ref);
      Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _restoring = false;
          _error = mapBackupError(e, s);
        });
      }
    }
  }

  String _table(String t, AppStrings s) => switch (t) {
    'accounts' => tr(s, 'অ্যাকাউন্ট ও ক্যাটাগরি', 'accounts and categories'),
    'projects' || 'project_tasks' => tr(s, 'প্রোজেক্ট', 'projects'),
    'monthly_budgets' => tr(s, 'বাজেট', 'budgets'),
    'monthly_locks' => tr(s, 'মাসের লক', 'month locks'),
    'credit_cards' ||
    'credit_card_emis' => tr(s, 'ক্রেডিট কার্ড ও EMI', 'credit cards and EMI'),
    'loans' => tr(s, 'লোন', 'loans'),
    'investments' ||
    'investment_payments' => tr(s, 'বিনিয়োগ', 'investments'),
    'land_properties' ||
    'precious_metals' => tr(s, 'স্বর্ণ ও জমি', 'gold and land'),
    'dream_goals' ||
    'dream_goal_contributions' => tr(s, 'সঞ্চয়ের লক্ষ্য', 'savings goals'),
    'personal_contacts' => tr(s, 'ধার-দেনার মানুষ', 'people in dues'),
    'recurring_bills' => tr(s, 'নিয়মিত বিল', 'recurring bills'),
    'shopping_lists' ||
    'shopping_list_items' => tr(s, 'বাজারের ফর্দ', 'shopping lists'),
    'pending_sms_entries' => tr(s, 'অটো মেসেজ', 'auto messages'),
    'entry_receipts' => tr(s, 'রসিদ', 'receipts'),
    'entry_comments' => tr(s, 'মন্তব্য', 'comments'),
    _ => tr(s, 'অন্যান্য সেটিং', 'other settings'),
  };

  @override
  Widget build(BuildContext context) {
    final AppStrings s = AppStrings.of(ref.watch(appLocaleProvider));
    final RestorePreview? p = _preview;
    final String symbol =
        ref.watch(currentMembershipProvider).value?.family.currencySymbol ??
        r'$';
    String money(int v) =>
        PaisaFormatter.format(v, symbol: symbol, locale: s.locale);
    String n(int v) => PaisaFormatter.toLocalizedDigits('$v', s.locale);

    return PopScope(
      canPop: !_restoring,
      child: Scaffold(
        appBar: AppBar(
          title: Text(tr(s, 'কী কী বদলাবে', 'What would change')),
        ),
        body: p == null && _error == null
            ? const Center(child: CircularProgressIndicator())
            : ListView(
                padding: EdgeInsets.fromLTRB(
                  16,
                  12,
                  16,
                  28 + MediaQuery.viewPaddingOf(context).bottom,
                ),
                children: <Widget>[
                  if (_error != null) ...<Widget>[
                    SheetErrorBanner(_error!),
                    const SizedBox(height: 12),
                  ],
                  if (p != null) ...<Widget>[
                    _Section(
                      title: _when(p.createdAt, s),
                      children: <Widget>[
                        Text(
                          p.same
                              ? tr(
                                  s,
                                  'আপনার হিসাব এখনো হুবহু এই কপির মতো। ফেরানোর কিছু নেই।',
                                  'Your data is exactly like this copy. There is nothing to restore.',
                                )
                              : tr(
                                  s,
                                  'হিসাব এই সময়ের মতো হয়ে যাবে। এখনো কিছু বদলায়নি।',
                                  'Your data will become what it was then. Nothing has changed yet.',
                                ),
                          key: const Key('restore_intro'),
                          style: TextStyle(
                            fontSize: AppText.label,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                    if (p.goingAwayCount > 0) ...<Widget>[
                      const SizedBox(height: 14),
                      _entries(
                        tr(
                          s,
                          'চলে যাবে: ${n(p.goingAwayCount)}টি লেনদেন',
                          'Will be gone: ${p.goingAwayCount} entries',
                        ),
                        p.goingAway,
                        p.goingAwayCount,
                        AppColors.expenseRed,
                        money,
                        s,
                      ),
                    ],
                    if (p.comingBackCount > 0) ...<Widget>[
                      const SizedBox(height: 14),
                      _entries(
                        tr(
                          s,
                          'ফিরে আসবে: ${n(p.comingBackCount)}টি লেনদেন',
                          'Will come back: ${p.comingBackCount} entries',
                        ),
                        p.comingBack,
                        p.comingBackCount,
                        AppColors.incomeGreen,
                        money,
                        s,
                      ),
                    ],
                    if (p.balances.isNotEmpty) ...<Widget>[
                      const SizedBox(height: 14),
                      _Section(
                        title: tr(s, 'ব্যালেন্স বদলাবে', 'Balances'),
                        children: <Widget>[
                          for (final ({String name, int now, int then}) b
                              in p.balances)
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 6),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: <Widget>[
                                  Text(b.name),
                                  Text(
                                    '${money(b.now)}  →  ${money(b.then)}',
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                        ],
                      ),
                    ],
                    if (p.otherChanged.isNotEmpty) ...<Widget>[
                      const SizedBox(height: 14),
                      _Section(
                        title: tr(
                          s,
                          'এগুলোও তখনকার মতো হবে',
                          'These also go back',
                        ),
                        children: <Widget>[
                          Text(
                            p.otherChanged
                                .map((String t) => _table(t, s))
                                .toSet()
                                .join(', '),
                          ),
                        ],
                      ),
                    ],
                    if (!p.same) ...<Widget>[
                      const SizedBox(height: 20),
                      FilledButton(
                        key: const Key('restore_button'),
                        style: FilledButton.styleFrom(
                          backgroundColor: AppColors.expenseFill,
                          minimumSize: const Size.fromHeight(50),
                        ),
                        onPressed: _restoring ? null : () => _restore(p, s),
                        child: _restoring
                            ? const SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              )
                            : Text(
                                tr(
                                  s,
                                  'এই অবস্থায় ফেরান',
                                  'Go back to this',
                                ),
                              ),
                      ),
                    ],
                  ],
                ],
              ),
      ),
    );
  }

  Widget _entries(
    String title,
    List<RestoreEntry> items,
    int count,
    Color color,
    String Function(int) money,
    AppStrings s,
  ) => _Section(
    title: title,
    children: <Widget>[
      for (final RestoreEntry e in items)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 5),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(e.title, maxLines: 2, overflow: TextOverflow.ellipsis),
                    Text(
                      formatDueDate(e.date, s),
                      style: TextStyle(
                        fontSize: AppText.small,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Text(
                money(e.amountPaisa),
                style: TextStyle(fontWeight: FontWeight.w700, color: color),
              ),
            ],
          ),
        ),
      if (count > items.length)
        Text(
          tr(
            s,
            'আরও ${PaisaFormatter.toLocalizedDigits('${count - items.length}', s.locale)}টি',
            'and ${count - items.length} more',
          ),
          style: TextStyle(color: AppColors.textSecondary),
        ),
    ],
  );
}
