import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/models/accounting_models.dart';
import '../../core/supabase/supabase_client_provider.dart';
import '../../core/theme/app_theme.dart';
import '../admin_control/app_control_models.dart';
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

  Future<void> _backup(ActiveFamilyContext m, AppStrings s) async {
    final SupabaseClient? client = ref.read(supabaseClientProvider);
    if (client == null) {
      setState(() => _error = s.isBengali
          ? 'ব্যাকআপের জন্য ইন্টারনেট ও লগইন দরকার'
          : 'Backup needs an internet connection and sign-in');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _status = null;
    });
    try {
      final String fid = m.family.id;
      final Map<String, dynamic> family = Map<String, dynamic>.from(
        await client
            .from('families')
            .select('id, name, currency_code, currency_symbol, created_at')
            .eq('id', fid)
            .single(),
      );
      final List<Map<String, dynamic>> members = (await client
              .from('family_members')
              .select('id, display_name, role, is_active, joined_at')
              .eq('family_id', fid))
          .map((dynamic r) => Map<String, dynamic>.from(r as Map))
          .toList();
      final FamilyLedgerMetadata meta =
          await ref.read(familyLedgerMetadataProvider.future);
      final List<Map<String, dynamic>> accounts = meta.accounts
          .map(
            (FamilyAccount a) => <String, dynamic>{
              'id': a.id,
              'name': a.name,
              'account_type': a.accountType.dbValue,
              'subtype': a.subtype.dbValue,
              'category_group': a.categoryGroup,
              'owner_member_id': a.ownerMemberId,
              'is_archived': a.isArchived,
              'balance_paisa': a.balancePaisa,
            },
          )
          .toList();
      final List<Map<String, dynamic>> entries = <Map<String, dynamic>>[];
      const int page = 500;
      for (int offset = 0;; offset += page) {
        final List<dynamic> rows = await client
            .from('journal_entries')
            .select(
              'id, entry_date, tx_kind, transfer_subtype, description, status, '
              'attributed_member_id, created_by_member_id, created_at, '
              'replaces_entry_id, journal_lines(account_id, debit_paisa, credit_paisa)',
            )
            .eq('family_id', fid)
            .order('entry_date')
            .order('id')
            .range(offset, offset + page - 1);
        entries.addAll(
          rows.map((dynamic r) => Map<String, dynamic>.from(r as Map)),
        );
        if (mounted) {
          setState(() => _status = s.isBengali
              ? '${entries.length}টি এন্ট্রি পড়া হয়েছে…'
              : '${entries.length} entries read…');
        }
        if (rows.length < page) {
          break;
        }
      }
      final DateTime now = DateTime.now();
      final Uint8List bytes = buildBackupJson(
        family: family,
        members: members,
        accounts: accounts,
        entries: entries,
        createdAt: now,
        appVersion: '$kAppVersionName+$kAppBuildNumber',
      );
      final String date =
          '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
      if (mounted) {
        setState(() => _status = s.isBengali
            ? '${accounts.length}টি অ্যাকাউন্ট, ${entries.length}টি এন্ট্রি'
            : '${accounts.length} accounts, ${entries.length} entries');
      }
      await _share(bytes, 'family-finance-backup-$date.json', 'application/json');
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
                  style: const TextStyle(color: AppColors.textSecondary),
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
                        ? 'সব অ্যাকাউন্ট আর শুরু থেকে সব লেনদেন একটা ফাইলে (JSON)। Drive বা অন্য নিরাপদ জায়গায় রেখে দিন।'
                        : 'All accounts and every entry since the start in one JSON file. Keep it on Drive or somewhere safe.',
                    style: const TextStyle(color: AppColors.textSecondary),
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    key: const Key('export_backup_button'),
                    onPressed: _busy ? null : () => _backup(m, s),
                    icon: const Icon(Icons.backup_outlined),
                    label: Text(bn ? 'ব্যাকআপ তৈরি ও শেয়ার' : 'Create & share backup'),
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
