import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/models/accounting_models.dart';
import '../../core/supabase/supabase_client_provider.dart';
import '../../core/theme/app_theme.dart';
import '../backup/backup_screen.dart';
import '../dashboard/widgets/home_sections.dart' show openAppRoute;
import '../investments/investment_sheets.dart';
import '../onboarding/onboarding_repository.dart';
import '../transactions/quick_entry_sheet.dart';
import '../transactions/transactions_repository.dart';
import 'export_service.dart';

enum ExportPeriod { thisMonth, lastMonth, thisYear, lastYear }

extension ExportPeriodX on ExportPeriod {
  String label(AppStrings s) => switch (this) {
        ExportPeriod.thisMonth => s.isBengali ? 'এই মাস' : 'This month',
        ExportPeriod.lastMonth => s.isBengali ? 'গত মাস' : 'Last month',
        ExportPeriod.thisYear => s.isBengali ? 'এই বছর' : 'This year',
        ExportPeriod.lastYear => s.isBengali ? 'গত বছর' : 'Last year',
      };

  /// First and last day of the period, relative to [now].
  ({DateTime from, DateTime to, String tag}) range(DateTime now) {
    switch (this) {
      case ExportPeriod.thisMonth:
        final DateTime f = DateTime(now.year, now.month);
        return (from: f, to: now, tag: monthsBetween(f, f).single);
      case ExportPeriod.lastMonth:
        final DateTime f = DateTime(now.year, now.month - 1);
        return (from: f, to: DateTime(now.year, now.month, 0), tag: monthsBetween(f, f).single);
      case ExportPeriod.thisYear:
        return (from: DateTime(now.year), to: now, tag: '${now.year}');
      case ExportPeriod.lastYear:
        return (
          from: DateTime(now.year - 1),
          to: DateTime(now.year - 1, 12, 31),
          tag: '${now.year - 1}',
        );
    }
  }
}

/// Opens the Excel/CSV export and backup sheet.
Future<void> showExportSheet(BuildContext context) {
  return showBlurredModalSheet<void>(context, child: const ExportSheet());
}

class ExportSheet extends ConsumerStatefulWidget {
  const ExportSheet({super.key});

  @override
  ConsumerState<ExportSheet> createState() => _ExportSheetState();
}

class _ExportSheetState extends ConsumerState<ExportSheet> {
  ExportPeriod _period = ExportPeriod.thisMonth;
  bool _busy = false;
  String? _status;
  String? _error;

  Future<void> _share(Uint8List bytes, String name, String mime) async {
    await SharePlus.instance.share(
      ShareParams(
        files: <XFile>[XFile.fromData(bytes, mimeType: mime, name: name)],
        fileNameOverrides: <String>[name],
        subject: name,
      ),
    );
  }

  Future<void> _exportCsv(ActiveFamilyContext m, AppStrings s) async {
    setState(() {
      _busy = true;
      _error = null;
      _status = null;
    });
    try {
      final ({DateTime from, DateTime to, String tag}) r =
          _period.range(DateTime.now());
      final TransactionsRepository repo =
          ref.read(transactionsRepositoryProvider);
      final List<JournalEntrySummary> all = <JournalEntrySummary>[];
      for (final String ym in monthsBetween(r.from, r.to)) {
        all.addAll(
          await repo.listTransactions(
            m.family.id,
            TransactionFilter(yearMonth: ym),
          ),
        );
      }
      final Uint8List bytes = buildTransactionsCsv(all, bengali: s.isBengali);
      final String summary = exportSummaryText(
        all,
        symbol: m.family.currencySymbol,
        locale: s.locale,
      );
      if (mounted) {
        setState(() => _status = summary);
      }
      await _share(bytes, 'family-finance-${r.tag}.csv', 'text/csv');
    } catch (e) {
      if (mounted) {
        setState(() => _error = s.genericError);
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final AppStrings s = AppStrings.of(ref.watch(appLocaleProvider));
    final bool bn = s.isBengali;
    final ActiveFamilyContext? m = ref.watch(currentMembershipProvider).value;
    final bool isHead = m?.member.role == MemberRole.head;
    return SheetShell(
      title: bn ? 'এক্সেল / CSV এক্সপোর্ট' : 'Excel / CSV export',
      child: m == null
          ? Text(s.genericError)
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Text(
                  bn
                      ? 'কোন সময়ের লেনদেন নামাবেন? ফাইলটা এক্সেল বা Google Sheets-এ খোলা যাবে।'
                      : 'Which period? The file opens in Excel or Google Sheets.',
                  style: TextStyle(color: AppColors.textSecondary),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: <Widget>[
                    for (final ExportPeriod p in ExportPeriod.values)
                      ChoiceChip(
                        key: Key('export_period_${p.name}'),
                        label: Text(p.label(s)),
                        selected: _period == p,
                        onSelected: _busy ? null : (_) => setState(() => _period = p),
                      ),
                  ],
                ),
                const SizedBox(height: 14),
                FilledButton.icon(
                  key: const Key('export_csv_button'),
                  onPressed: _busy ? null : () => _exportCsv(m, s),
                  icon: const Icon(Icons.table_chart_outlined),
                  label: Text(bn ? 'CSV ফাইল তৈরি ও শেয়ার' : 'Create & share CSV'),
                ),
                if (isHead) ...<Widget>[
                  const SizedBox(height: 18),
                  const Divider(height: 1),
                  const SizedBox(height: 12),
                  Text(
                    bn ? 'পুরো ব্যাকআপ' : 'Full backup',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    bn
                        ? 'পুরো হিসাবের ফাইল রাখুন, বা আগের কোনো অবস্থায় ফিরুন।'
                        : 'Keep a file of everything, or go back to an earlier copy.',
                    style: TextStyle(color: AppColors.textSecondary),
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    key: const Key('export_backup_button'),
                    onPressed: _busy
                        ? null
                        : () {
                            final NavigatorState nav = Navigator.of(context);
                            nav.pop();
                            openAppRoute(
                              nav.context,
                              '/backup',
                              (_) => const BackupScreen(),
                            );
                          },
                    icon: const Icon(Icons.backup_outlined),
                    label: Text(bn ? 'ব্যাকআপ খুলুন' : 'Open backup'),
                  ),
                ],
                if (_busy) ...<Widget>[
                  const SizedBox(height: 14),
                  const LinearProgressIndicator(),
                ],
                if (_status != null) ...<Widget>[
                  const SizedBox(height: 10),
                  Text(
                    _status!,
                    key: const Key('export_status_text'),
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                ],
                if (_error != null) ...<Widget>[
                  const SizedBox(height: 10),
                  SheetErrorBanner(_error!),
                ],
              ],
            ),
    );
  }
}
