import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pdf/pdf.dart';
import 'package:printing/printing.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/models/accounting_models.dart';
import '../../core/money/paisa_formatter.dart';
import '../../core/pdf/formal_pdf_document.dart';
import '../../core/supabase/supabase_client_provider.dart';
import '../../core/theme/app_theme.dart';
import '../dashboard/dashboard_provider.dart';
import '../onboarding/onboarding_repository.dart';
import '../reports/pdf/html_print.dart';
import '../transactions/transaction_detail_sheet.dart';
import '../transactions/transactions_repository.dart';
import 'account_statement_models.dart';
import 'account_statement_pdf_builder.dart';
import 'account_statement_repository.dart';
import 'head_account_sheets.dart';

/// Dedicated Bank-Statement style ledger screen for a single account, displaying
/// Opening Balance, Total In/Out, Closing Balance, chronological Running Balance
/// per transaction, month & custom date range controls, and PDF export.
class AccountStatementScreen extends ConsumerStatefulWidget {
  const AccountStatementScreen({
    super.key,
    required this.accountId,
    this.initialYearMonth,
  });

  final String accountId;
  final String? initialYearMonth;

  @override
  ConsumerState<AccountStatementScreen> createState() =>
      _AccountStatementScreenState();
}

class _AccountStatementScreenState
    extends ConsumerState<AccountStatementScreen> {
  late int _year;
  late int _month;
  DateTimeRange? _customRange;
  bool _isExportingPdf = false;

  @override
  void initState() {
    super.initState();
    final DateTime now = DateTime.now();
    _year = now.year;
    _month = now.month;
    final String? ym = widget.initialYearMonth;
    if (ym != null && RegExp(r'^\d{4}-\d{2}$').hasMatch(ym)) {
      final List<String> parts = ym.split('-');
      _year = int.tryParse(parts[0]) ?? now.year;
      _month = (int.tryParse(parts[1]) ?? now.month).clamp(1, 12);
    }
  }

  String get _yearMonth =>
      '${_year.toString().padLeft(4, '0')}-${_month.toString().padLeft(2, '0')}';

  DateTime get _startDate =>
      _customRange?.start ?? DateTime(_year, _month, 1);

  DateTime get _endDate =>
      _customRange?.end ?? DateTime(_year, _month + 1, 0);

  void _shiftMonth(int delta) {
    final DateTime shifted = DateTime(_year, _month + delta, 1);
    setState(() {
      _customRange = null;
      _year = shifted.year;
      _month = shifted.month;
    });
  }

  Future<void> _pickCustomDateRange() async {
    final DateTime now = DateTime.now();
    final DateTimeRange? picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2020, 1, 1),
      lastDate: DateTime(now.year + 2, 12, 31),
      initialDateRange: DateTimeRange(start: _startDate, end: _endDate),
    );
    if (picked != null && mounted) {
      setState(() {
        _customRange = picked;
      });
    }
  }

  String _formatShortDate(DateTime d, AppStrings strings, AppLocale locale) {
    final String day =
        PaisaFormatter.toLocalizedDigits(d.day.toString(), locale);
    final String year =
        PaisaFormatter.toLocalizedDigits(d.year.toString(), locale);
    return '$day ${strings.monthName(d.month)} $year';
  }

  String _formatDayHeader(DateTime d, AppStrings strings, AppLocale locale) {
    final DateTime now = DateTime.now();
    final DateTime today = DateTime(now.year, now.month, now.day);
    final DateTime yesterday = today.subtract(const Duration(days: 1));
    final DateTime target = DateTime(d.year, d.month, d.day);
    final String fullDate = _formatShortDate(d, strings, locale);
    if (target == today) {
      return '${strings.today} · $fullDate';
    }
    if (target == yesterday) {
      return '${strings.yesterday} · $fullDate';
    }
    return fullDate;
  }

  List<_StatementDayGroup> _groupByDay(List<AccountStatementEntry> entries) {
    final Map<DateTime, List<AccountStatementEntry>> buckets =
        <DateTime, List<AccountStatementEntry>>{};
    final List<DateTime> orderedDays = <DateTime>[];
    for (final AccountStatementEntry e in entries) {
      final DateTime day = DateTime(
        e.entryDate.year,
        e.entryDate.month,
        e.entryDate.day,
      );
      final List<AccountStatementEntry>? existing = buckets[day];
      if (existing == null) {
        buckets[day] = <AccountStatementEntry>[e];
        orderedDays.add(day);
      } else {
        existing.add(e);
      }
    }
    return orderedDays.map((DateTime day) {
      final List<AccountStatementEntry> dayEntries = buckets[day]!;
      int dayIn = 0;
      int dayOut = 0;
      for (final AccountStatementEntry e in dayEntries) {
        if (e.deltaPaisa > 0) {
          dayIn += e.deltaPaisa;
        } else if (e.deltaPaisa < 0) {
          dayOut += -e.deltaPaisa;
        }
      }
      return _StatementDayGroup(
        date: day,
        entries: dayEntries,
        dayInPaisa: dayIn,
        dayOutPaisa: dayOut,
      );
    }).toList(growable: false);
  }

  Future<void> _exportPdf({
    required AccountStatementData statement,
    required String familyName,
    required String currencySymbol,
    required AppLocale locale,
  }) async {
    if (_isExportingPdf) return;
    setState(() => _isExportingPdf = true);
    try {
      final String safeName =
          statement.account.name.replaceAll(RegExp(r'[^\w\-]+'), '_');
      final String filename =
          'statement_${safeName}_${formatSqlDate(statement.startDate)}.pdf';
      if (kIsWeb) {
        final String html = AccountStatementPdfBuilder.generateHtml(
          statement,
          familyName: familyName,
          currencySymbol: currencySymbol,
          locale: locale,
          fonts: await FormalPdfFonts.load(),
        );
        await printHtmlDocument(Future<String>.value(html));
        return;
      }
      final Uint8List pdfBytes =
          await AccountStatementPdfBuilder.generatePdfBytes(
        statement,
        familyName: familyName,
        currencySymbol: currencySymbol,
        locale: locale,
      );
      if (!mounted) return;
      await Printing.layoutPdf(
        name: filename,
        format: PdfPageFormat.a4,
        onLayout: (PdfPageFormat _) async => pdfBytes,
      );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              locale == AppLocale.bn
                  ? 'স্টেটমেন্ট PDF তৈরি করা যায়নি।'
                  : 'Unable to generate statement PDF.',
            ),
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isExportingPdf = false);
      }
    }
  }

  Future<void> _openEntryDetail(
    AccountStatementEntry entry,
    String familyId,
    AccountStatementQuery currentQuery,
  ) async {
    final String ym =
        '${entry.entryDate.year.toString().padLeft(4, '0')}-${entry.entryDate.month.toString().padLeft(2, '0')}';
    try {
      final List<JournalEntrySummary> monthEntries = await ref
          .read(transactionsRepositoryProvider)
          .listTransactions(
            familyId,
            TransactionFilter(yearMonth: ym, accountId: widget.accountId),
          );
      final JournalEntrySummary? matched = monthEntries
          .cast<JournalEntrySummary?>()
          .firstWhere(
            (JournalEntrySummary? e) => e?.id == entry.id,
            orElse: () => null,
          );
      if (!mounted) return;
      if (matched != null) {
        await showTransactionDetailSheet(context, entry: matched);
        if (mounted) {
          ref.invalidate(accountStatementProvider(currentQuery));
        }
      }
    } catch (_) {
      // Ignore transient errors when opening detail.
    }
  }

  @override
  Widget build(BuildContext context) {
    final AppLocale locale = ref.watch(appLocaleProvider);
    final AppStrings strings = AppStrings.of(locale);
    final bool hideBalances = ref.watch(privacyHideBalancesProvider);
    final ActiveFamilyContext? membership =
        ref.watch(currentMembershipProvider).value;
    final String currencySymbol = membership?.family.currencySymbol ?? r'$';
    final String familyName = membership?.family.name ?? 'Family Finance';
    final String familyId = membership?.family.id ?? '';

    final AccountStatementQuery query = AccountStatementQuery(
      accountId: widget.accountId,
      startDate: _startDate,
      endDate: _endDate,
    );
    final AsyncValue<AccountStatementData> statementAsync =
        ref.watch(accountStatementProvider(query));
    final AccountStatementData? statement = statementAsync.value;

    return Scaffold(
      key: const Key('account_statement_screen'),
      backgroundColor: AppColors.canvasBottom,
      appBar: AppBar(
        backgroundColor: AppColors.headerFill,
        systemOverlayStyle: SystemUiOverlayStyle.light,
        foregroundColor: Colors.white,
        elevation: 0,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              statement?.account.name ?? strings.accountStatementTitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: AppText.title,
                fontWeight: FontWeight.w700,
                color: Colors.white,
              ),
            ),
            if (statement != null)
              Text(
                subtypeDisplayLabel(statement.account.subtype, strings),
                style: TextStyle(
                  fontSize: AppText.small,
                  color: Colors.white.withValues(alpha: 0.85),
                ),
              ),
          ],
        ),
        actions: <Widget>[
          IconButton(
            key: const Key('statement_date_range_button'),
            tooltip: strings.customDateRange,
            onPressed: _pickCustomDateRange,
            icon: const Icon(Icons.date_range_rounded),
          ),
          IconButton(
            key: const Key('statement_pdf_button'),
            tooltip: strings.exportStatementPdf,
            onPressed: (statement == null || _isExportingPdf)
                ? null
                : () => _exportPdf(
                      statement: statement,
                      familyName: familyName,
                      currencySymbol: currencySymbol,
                      locale: locale,
                    ),
            icon: _isExportingPdf
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Icon(Icons.picture_as_pdf_rounded),
          ),
        ],
      ),
      body: RefreshIndicator(
        color: AppColors.indigoStart,
        onRefresh: () => ref.refresh(accountStatementProvider(query).future),
        child: SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 32),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              _PeriodBar(
                isCustomRange: _customRange != null,
                monthLabel: strings.formatMonthYear(_yearMonth),
                customRangeLabel:
                    '${_formatShortDate(_startDate, strings, locale)} – ${_formatShortDate(_endDate, strings, locale)}',
                resetLabel: strings.resetToMonth,
                onPreviousMonth: () => _shiftMonth(-1),
                onNextMonth: () => _shiftMonth(1),
                onResetToMonth: () => setState(() => _customRange = null),
              ),
              const SizedBox(height: 14),
              statementAsync.when(
                loading: () => Padding(
                  padding: EdgeInsets.symmetric(vertical: 48),
                  child: Center(
                    child: CircularProgressIndicator(
                      color: AppColors.indigoStart,
                    ),
                  ),
                ),
                error: (Object error, StackTrace _) => Container(
                  padding: const EdgeInsets.all(22),
                  decoration: AppTheme.elevatedCardDecoration(radius: 20),
                  child: Column(
                    children: <Widget>[
                      Icon(
                        Icons.error_outline_rounded,
                        color: AppColors.expenseRed,
                        size: 32,
                      ),
                      const SizedBox(height: 10),
                      Text(
                        strings.genericError,
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                      const SizedBox(height: 12),
                      OutlinedButton(
                        onPressed: () =>
                            ref.invalidate(accountStatementProvider(query)),
                        child: Text(strings.retry),
                      ),
                    ],
                  ),
                ),
                data: (AccountStatementData data) => Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    _StatementSummaryCard(
                      data: data,
                      strings: strings,
                      locale: locale,
                      currencySymbol: currencySymbol,
                      hideBalances: hideBalances,
                    ),
                    const SizedBox(height: 14),
                    if (data.entries.isEmpty)
                      Container(
                        padding: const EdgeInsets.all(24),
                        decoration: AppTheme.elevatedCardDecoration(radius: 20),
                        child: Column(
                          children: <Widget>[
                            Icon(
                              Icons.receipt_long_rounded,
                              color: AppColors.indigoStart,
                              size: 30,
                            ),
                            const SizedBox(height: 10),
                            Text(
                              strings.noAccountTransactions,
                              textAlign: TextAlign.center,
                              style: Theme.of(context).textTheme.bodyMedium,
                            ),
                          ],
                        ),
                      )
                    else
                      ..._groupByDay(data.entries).map((_StatementDayGroup group) {
                        final bool isLiability = data.account.isLiability;
                        final Color inColor = isLiability
                            ? AppColors.expenseRed
                            : AppColors.incomeGreen;
                        final Color outColor = isLiability
                            ? AppColors.incomeGreen
                            : AppColors.expenseRed;
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 14),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: <Widget>[
                              Padding(
                                key: Key(
                                  'statement_day_header_${formatSqlDate(group.date)}',
                                ),
                                padding: const EdgeInsets.fromLTRB(4, 2, 4, 8),
                                child: Row(
                                  children: <Widget>[
                                    Expanded(
                                      child: Text(
                                        _formatDayHeader(
                                          group.date,
                                          strings,
                                          locale,
                                        ),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: AppText.label,
                                          fontWeight: FontWeight.w700,
                                          color: AppColors.textSecondary,
                                        ),
                                      ),
                                    ),
                                    if (!hideBalances) ...<Widget>[
                                      if (group.dayInPaisa > 0)
                                        Text(
                                          '+${PaisaFormatter.format(group.dayInPaisa, symbol: currencySymbol, locale: locale)}',
                                          style: TextStyle(
                                            fontSize: AppText.small,
                                            fontWeight: FontWeight.w700,
                                            color: inColor,
                                          ),
                                        ),
                                      if (group.dayInPaisa > 0 &&
                                          group.dayOutPaisa > 0)
                                        const SizedBox(width: 8),
                                      if (group.dayOutPaisa > 0)
                                        Text(
                                          '-${PaisaFormatter.format(group.dayOutPaisa, symbol: currencySymbol, locale: locale)}',
                                          style: TextStyle(
                                            fontSize: AppText.small,
                                            fontWeight: FontWeight.w700,
                                            color: outColor,
                                          ),
                                        ),
                                    ],
                                  ],
                                ),
                              ),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 4,
                                ),
                                decoration: AppTheme.elevatedCardDecoration(
                                  radius: 20,
                                ),
                                child: Column(
                                  children: List<Widget>.generate(
                                    group.entries.length,
                                    (int index) {
                                      final AccountStatementEntry entry =
                                          group.entries[index];
                                      return Column(
                                        children: <Widget>[
                                          _StatementEntryRow(
                                            entry: entry,
                                            isLiability: isLiability,
                                            strings: strings,
                                            locale: locale,
                                            currencySymbol: currencySymbol,
                                            hideBalances: hideBalances,
                                            onTap: familyId.isEmpty
                                                ? null
                                                : () => _openEntryDetail(
                                                      entry,
                                                      familyId,
                                                      query,
                                                    ),
                                          ),
                                          if (index < group.entries.length - 1)
                                            const Divider(height: 1),
                                        ],
                                      );
                                    },
                                  ),
                                ),
                              ),
                            ],
                          ),
                        );
                      }),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PeriodBar extends StatelessWidget {
  const _PeriodBar({
    required this.isCustomRange,
    required this.monthLabel,
    required this.customRangeLabel,
    required this.resetLabel,
    required this.onPreviousMonth,
    required this.onNextMonth,
    required this.onResetToMonth,
  });

  final bool isCustomRange;
  final String monthLabel;
  final String customRangeLabel;
  final String resetLabel;
  final VoidCallback onPreviousMonth;
  final VoidCallback onNextMonth;
  final VoidCallback onResetToMonth;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: AppTheme.elevatedCardDecoration(radius: 16),
      child: isCustomRange
          ? Row(
              children: <Widget>[
                Icon(
                  Icons.date_range_rounded,
                  size: 18,
                  color: AppColors.indigoStart,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    customRangeLabel,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: AppText.body,
                      fontWeight: FontWeight.w600,
                      color: AppColors.textPrimary,
                    ),
                  ),
                ),
                TextButton(
                  onPressed: onResetToMonth,
                  child: Text(resetLabel),
                ),
              ],
            )
          : Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: <Widget>[
                IconButton(
                  key: const Key('statement_prev_month_btn'),
                  onPressed: onPreviousMonth,
                  icon: const Icon(Icons.chevron_left_rounded),
                  color: AppColors.textPrimary,
                  visualDensity: VisualDensity.compact,
                ),
                Flexible(
                  child: Text(
                    monthLabel,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: AppText.title,
                      fontWeight: FontWeight.w700,
                      color: AppColors.textPrimary,
                    ),
                  ),
                ),
                IconButton(
                  key: const Key('statement_next_month_btn'),
                  onPressed: onNextMonth,
                  icon: const Icon(Icons.chevron_right_rounded),
                  color: AppColors.textPrimary,
                  visualDensity: VisualDensity.compact,
                ),
              ],
            ),
    );
  }
}

class _StatementSummaryCard extends StatelessWidget {
  const _StatementSummaryCard({
    required this.data,
    required this.strings,
    required this.locale,
    required this.currencySymbol,
    required this.hideBalances,
  });

  final AccountStatementData data;
  final AppStrings strings;
  final AppLocale locale;
  final String currencySymbol;
  final bool hideBalances;

  @override
  Widget build(BuildContext context) {
    final bool isLiability = data.account.isLiability;
    final String inLabel =
        isLiability ? strings.statementTotalCharges : strings.statementTotalIn;
    final String outLabel =
        isLiability ? strings.statementTotalPaid : strings.statementTotalOut;
    final Color inColor =
        isLiability ? AppColors.expenseRed : AppColors.incomeGreen;
    final Color outColor =
        isLiability ? AppColors.incomeGreen : AppColors.expenseRed;

    return Container(
      key: const Key('statement_summary_card'),
      padding: const EdgeInsets.all(16),
      decoration: AppTheme.elevatedCardDecoration(radius: 20),
      child: Column(
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: _SummaryMetric(
                  label: strings.openingBalanceLabel,
                  value: PaisaFormatter.format(
                    data.openingBalancePaisa,
                    symbol: currencySymbol,
                    locale: locale,
                    hideAmount: hideBalances,
                  ),
                  valueColor: AppColors.textPrimary,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _SummaryMetric(
                  label: strings.closingBalanceLabel,
                  value: PaisaFormatter.format(
                    data.closingBalancePaisa,
                    symbol: currencySymbol,
                    locale: locale,
                    hideAmount: hideBalances,
                  ),
                  valueColor: AppColors.indigoStart,
                  alignEnd: true,
                ),
              ),
            ],
          ),
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 12),
            child: Divider(height: 1),
          ),
          Row(
            children: <Widget>[
              Expanded(
                child: _SummaryMetric(
                  label: inLabel,
                  value: hideBalances
                      ? '••••'
                      : '+${PaisaFormatter.format(data.totalInPaisa, symbol: currencySymbol, locale: locale)}',
                  valueColor: inColor,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _SummaryMetric(
                  label: outLabel,
                  value: hideBalances
                      ? '••••'
                      : '-${PaisaFormatter.format(data.totalOutPaisa, symbol: currencySymbol, locale: locale)}',
                  valueColor: outColor,
                  alignEnd: true,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _SummaryMetric extends StatelessWidget {
  const _SummaryMetric({
    required this.label,
    required this.value,
    required this.valueColor,
    this.alignEnd = false,
  });

  final String label;
  final String value;
  final Color valueColor;
  final bool alignEnd;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment:
          alignEnd ? CrossAxisAlignment.end : CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: AppText.small,
            color: AppColors.textSecondary,
            fontWeight: FontWeight.w500,
          ),
        ),
        const SizedBox(height: 4),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: alignEnd ? Alignment.centerRight : Alignment.centerLeft,
          child: Text(
            value,
            style: TextStyle(
              fontSize: AppText.title,
              fontWeight: FontWeight.w700,
              color: valueColor,
            ),
          ),
        ),
      ],
    );
  }
}

class _StatementDayGroup {
  const _StatementDayGroup({
    required this.date,
    required this.entries,
    required this.dayInPaisa,
    required this.dayOutPaisa,
  });

  final DateTime date;
  final List<AccountStatementEntry> entries;
  final int dayInPaisa;
  final int dayOutPaisa;
}

class _StatementEntryRow extends StatelessWidget {
  const _StatementEntryRow({
    required this.entry,
    required this.isLiability,
    required this.strings,
    required this.locale,
    required this.currencySymbol,
    required this.hideBalances,
    this.onTap,
  });

  final AccountStatementEntry entry;
  final bool isLiability;
  final AppStrings strings;
  final AppLocale locale;
  final String currencySymbol;
  final bool hideBalances;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final bool isPositive = entry.deltaPaisa >= 0;
    final Color amountColor = hideBalances
        ? AppColors.textSecondary
        : (isLiability
            ? (isPositive ? AppColors.expenseRed : AppColors.incomeGreen)
            : (isPositive ? AppColors.incomeGreen : AppColors.expenseRed));
    final String sign = isPositive ? '+' : '-';
    final String amountText = hideBalances
        ? '••••'
        : '$sign${PaisaFormatter.format(entry.deltaPaisa.abs(), symbol: currencySymbol, locale: locale)}';
    final String runningText = PaisaFormatter.format(
      entry.runningBalancePaisa,
      symbol: currencySymbol,
      locale: locale,
      hideAmount: hideBalances,
    );

    final String subtitle = <String>[
      if (entry.memberName.trim().isNotEmpty) entry.memberName.trim(),
      if (entry.description.trim().isNotEmpty) entry.description.trim(),
    ].join(' · ');

    return InkWell(
      key: Key('statement_entry_${entry.id}'),
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 11),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Flexible(
                        child: Text(
                          entry.counterpartyName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: AppText.body,
                            fontWeight: FontWeight.w600,
                            color: AppColors.textPrimary,
                          ),
                        ),
                      ),
                      if (entry.isSplit) ...<Widget>[
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 1,
                          ),
                          decoration: BoxDecoration(
                            color: AppColors.indigoStart.withValues(alpha: 0.10),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            strings.splitTagLabel,
                            style: TextStyle(
                              fontSize: AppText.caption,
                              fontWeight: FontWeight.w600,
                              color: AppColors.indigoStart,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(
                    subtitle,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: AppText.small,
                      color: AppColors.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: <Widget>[
                Text(
                  amountText,
                  style: TextStyle(
                    fontSize: AppText.body,
                    fontWeight: FontWeight.w700,
                    color: amountColor,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  '${strings.runningBalancePrefix} $runningText',
                  style: TextStyle(
                    fontSize: AppText.small,
                    fontWeight: FontWeight.w500,
                    color: AppColors.textSecondary,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
