import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pdf/pdf.dart';
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/models/accounting_models.dart';
import '../../core/money/paisa_formatter.dart';
import '../../core/supabase/supabase_client_provider.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/category_icon_resolver.dart';
import '../dashboard/dashboard_provider.dart';
import '../onboarding/onboarding_repository.dart';
import '../planning/planning_hub_screen.dart';
import '../planning/planning_models.dart';
import '../planning/planning_repository.dart';
import '../planning/planning_widgets.dart';
import 'monthly_trend_chart.dart';
import 'pdf/monthly_report_pdf_builder.dart';
import 'reports_repository.dart';

/// Monthly Cumulative Reports tab displaying KPI summary, 6-month trend chart,
/// category progress bars, zero-spend chips, member summary, month-end balance
/// sheet verification badge, and Bengali/English PDF export & share actions.
/// Full-screen route (`/reports`) around [ReportsScreen], opened from the Home
/// header and feature grid now that Reports is no longer a bottom tab.
class ReportsPage extends StatelessWidget {
  const ReportsPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      extendBodyBehindAppBar: false,
      appBar: AppBar(toolbarHeight: 44),
      body: Container(
        decoration: AppTheme.canvasBackgroundDecoration,
        child: const ReportsScreen(),
      ),
    );
  }
}

class ReportsScreen extends ConsumerStatefulWidget {
  const ReportsScreen({super.key});

  @override
  ConsumerState<ReportsScreen> createState() => _ReportsScreenState();
}

class _ReportsScreenState extends ConsumerState<ReportsScreen> {
  bool _isExportingPdf = false;

  Future<void> _exportPdf({
    required MonthlyReportData report,
    MonthlyBudgetsOverview? budgets,
    required String familyName,
    required String currencySymbol,
    required AppLocale locale,
    required AppStrings strings,
    required bool shareOnly,
  }) async {
    if (_isExportingPdf) {
      return;
    }
    setState(() => _isExportingPdf = true);

    final String filename = 'family_finance_${report.yearMonth}.pdf';
    try {
      final Uint8List pdfBytes = await MonthlyReportPdfBuilder.generatePdfBytes(
        report,
        familyName: familyName,
        currencySymbol: currencySymbol,
        locale: locale,
        budgets: budgets,
      );

      if (!mounted) {
        return;
      }

      if (shareOnly) {
        await _sharePdfBytes(
          bytes: pdfBytes,
          filename: filename,
          subject: '$familyName - ${strings.formatMonthYear(report.yearMonth)}',
        );
      } else {
        await Printing.layoutPdf(
          name: filename,
          format: PdfPageFormat.a4,
          onLayout: (PdfPageFormat _) async => pdfBytes,
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text(
                strings.isBengali
                    ? 'PDF তৈরি বা শেয়ার করা যায়নি—আবার চেষ্টা করুন'
                    : 'Unable to generate or share PDF. Please try again.',
              ),
              behavior: SnackBarBehavior.floating,
              backgroundColor: AppColors.expenseRed,
            ),
          );
      }
    } finally {
      if (mounted) {
        setState(() => _isExportingPdf = false);
      }
    }
  }

  Future<void> _sharePdfBytes({
    required Uint8List bytes,
    required String filename,
    required String subject,
  }) async {
    try {
      final bool shared = await Printing.sharePdf(
        bytes: bytes,
        filename: filename,
        subject: subject,
      );
      if (shared) {
        return;
      }
    } catch (_) {
      // Fall back to SharePlus when Printing.sharePdf is unavailable.
    }

    await SharePlus.instance.share(
      ShareParams(
        files: <XFile>[
          XFile.fromData(bytes, mimeType: 'application/pdf', name: filename),
        ],
        subject: subject,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final AppLocale locale = ref.watch(appLocaleProvider);
    final AppStrings strings = AppStrings.of(locale);
    final String selectedYearMonth = ref.watch(selectedYearMonthProvider);
    final bool hideBalances = ref.watch(privacyHideBalancesProvider);
    final ActiveFamilyContext? membership = ref
        .watch(currentMembershipProvider)
        .value;
    final AsyncValue<MonthlyReportFetchResult> reportAsync = ref.watch(
      monthlyReportProvider(selectedYearMonth),
    );
    final AsyncValue<MonthlyBudgetsOverview> budgetsAsync = ref.watch(
      monthlyBudgetsProvider(selectedYearMonth),
    );

    final String familyName = membership?.family.name ?? strings.appTitle;
    final String currencySymbol = membership?.family.currencySymbol ?? r'$';
    final MonthlyReportData? loadedReport = reportAsync.value?.report;
    final MonthlyBudgetsOverview? loadedBudgets = budgetsAsync.value;
    void openPlanning() => navigateToPlanningRoute(
      context,
      path: '/planning?tab=0',
      fallbackBuilder: (_) => const PlanningHubScreen(initialTab: 0),
    );

    return SafeArea(
      bottom: false,
      child: RefreshIndicator(
        color: AppColors.indigoStart,
        onRefresh: () {
          ref.invalidate(monthlyBudgetsProvider(selectedYearMonth));
          return ref.refresh(monthlyReportProvider(selectedYearMonth).future);
        },
        child: SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 112),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              _ReportsHeader(
                title: strings.monthlyReportTitle,
                monthLabel: strings.formatMonthYear(selectedYearMonth),
                isLocked: loadedReport?.isLocked,
                isExportingPdf: _isExportingPdf,
                hideBalances: hideBalances,
                strings: strings,
                onPreviousMonth: () => ref
                    .read(selectedYearMonthProvider.notifier)
                    .previousMonth(),
                onNextMonth: () =>
                    ref.read(selectedYearMonthProvider.notifier).nextMonth(),
                onTogglePrivacy: () =>
                    ref.read(privacyHideBalancesProvider.notifier).toggle(),
                onOpenPlanning: openPlanning,
                onExportPdf: loadedReport == null
                    ? null
                    : () => _exportPdf(
                        report: loadedReport,
                        budgets: loadedBudgets,
                        familyName: familyName,
                        currencySymbol: currencySymbol,
                        locale: locale,
                        strings: strings,
                        shareOnly: false,
                      ),
              ),
              const SizedBox(height: 16),
              ..._buildBody(
                context: context,
                reportAsync: reportAsync,
                budgets: loadedBudgets,
                familyName: familyName,
                currencySymbol: currencySymbol,
                locale: locale,
                strings: strings,
                hideBalances: hideBalances,
                selectedYearMonth: selectedYearMonth,
                onOpenPlanning: openPlanning,
              ),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _buildBody({
    required BuildContext context,
    required AsyncValue<MonthlyReportFetchResult> reportAsync,
    required MonthlyBudgetsOverview? budgets,
    required String familyName,
    required String currencySymbol,
    required AppLocale locale,
    required AppStrings strings,
    required bool hideBalances,
    required String selectedYearMonth,
    required VoidCallback onOpenPlanning,
  }) {
    if (reportAsync.hasValue) {
      final MonthlyReportFetchResult result = reportAsync.value!;
      final MonthlyReportData report = result.report;

      return <Widget>[
        if (result.fromCache) ...<Widget>[
          _OfflineCacheBanner(message: strings.offlineBanner),
          const SizedBox(height: 14),
        ],
        _CumulativeKpiCard(
          report: report,
          currencySymbol: currencySymbol,
          locale: locale,
          strings: strings,
          hideAmount: hideBalances,
        ),
        if (budgets != null && budgets.totalBudgetPaisa > 0) ...<Widget>[
          const SizedBox(height: 16),
          _BudgetVsActualCard(
            budgets: budgets,
            currencySymbol: currencySymbol,
            locale: locale,
            strings: strings,
            hideAmount: hideBalances,
            onOpenPlanning: onOpenPlanning,
          ),
        ],
        const SizedBox(height: 16),
        MonthlyTrendChart(
          trendPoints: report.sixMonthTrend,
          currencySymbol: currencySymbol,
          locale: locale,
          hideAmount: hideBalances,
        ),
        const SizedBox(height: 16),
        _CategoryProgressCard(
          title: strings.whereSpentTitle,
          categories: report.spentExpenseCategories,
          totalPaisa: report.monthExpensePaisa,
          emptyMessage: strings.noExpensesThisMonth,
          currencySymbol: currencySymbol,
          locale: locale,
          hideAmount: hideBalances,
          usePalette: true,
          accountType: AccountType.expense,
        ),
        const SizedBox(height: 16),
        _ZeroSpendCategoriesCard(
          unspent: report.unspentExpenseCategories,
          currencySymbol: currencySymbol,
          locale: locale,
          strings: strings,
        ),
        const SizedBox(height: 16),
        _CategoryProgressCard(
          title: strings.incomeSourcesTitle,
          categories: report.incomeByCategory,
          totalPaisa: report.monthIncomePaisa,
          emptyMessage: strings.isBengali
              ? 'এই মাসে এখনো কোনো আয় নেই'
              : 'No income recorded this month',
          currencySymbol: currencySymbol,
          locale: locale,
          hideAmount: hideBalances,
          usePalette: false,
          accountType: AccountType.income,
        ),
        const SizedBox(height: 16),
        _MemberSummaryCard(
          members: report.memberSummary,
          currencySymbol: currencySymbol,
          locale: locale,
          strings: strings,
          hideAmount: hideBalances,
        ),
        const SizedBox(height: 16),
        _BalanceSheetCard(
          report: report,
          currencySymbol: currencySymbol,
          locale: locale,
          strings: strings,
          hideAmount: hideBalances,
        ),
        const SizedBox(height: 16),
        Row(
          children: <Widget>[
            Expanded(
              child: OutlinedButton.icon(
                key: const Key('save_print_pdf_button'),
                onPressed: _isExportingPdf
                    ? null
                    : () => _exportPdf(
                        report: report,
                        budgets: budgets,
                        familyName: familyName,
                        currencySymbol: currencySymbol,
                        locale: locale,
                        strings: strings,
                        shareOnly: false,
                      ),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(0, 50),
                  side: const BorderSide(color: AppColors.indigoStart),
                  foregroundColor: AppColors.indigoStart,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                  ),
                ),
                icon: const Icon(Icons.print_outlined, size: 19),
                label: Text(
                  strings.isBengali
                      ? 'PDF সেভ / প্রিন্ট করুন'
                      : 'Save / Print PDF',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: FilledButton.icon(
                key: const Key('share_pdf_button'),
                onPressed: _isExportingPdf
                    ? null
                    : () => _exportPdf(
                        report: report,
                        budgets: budgets,
                        familyName: familyName,
                        currencySymbol: currencySymbol,
                        locale: locale,
                        strings: strings,
                        shareOnly: true,
                      ),
                style: FilledButton.styleFrom(
                  minimumSize: const Size(0, 50),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                  ),
                ),
                icon: const Icon(Icons.share_outlined, size: 19),
                label: Text(
                  strings.isBengali ? 'PDF শেয়ার করুন' : 'Share PDF',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
          ],
        ),
      ];
    }

    if (reportAsync.hasError) {
      return <Widget>[
        Container(
          padding: const EdgeInsets.all(24),
          decoration: AppTheme.elevatedCardDecoration(radius: 22),
          child: Column(
            children: <Widget>[
              const Icon(
                Icons.cloud_off_rounded,
                color: AppColors.expenseRed,
                size: 32,
              ),
              const SizedBox(height: 10),
              Text(
                strings.genericError,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodyMedium,
              ),
              const SizedBox(height: 14),
              FilledButton(
                style: FilledButton.styleFrom(minimumSize: const Size(140, 44)),
                onPressed: () =>
                    ref.invalidate(monthlyReportProvider(selectedYearMonth)),
                child: Text(strings.retry),
              ),
            ],
          ),
        ),
      ];
    }

    return <Widget>[
      Container(
        padding: const EdgeInsets.all(28),
        decoration: AppTheme.elevatedCardDecoration(radius: 22),
        child: Column(
          children: <Widget>[
            const CircularProgressIndicator(color: AppColors.indigoStart),
            const SizedBox(height: 12),
            Text(
              strings.loading,
              style: Theme.of(context).textTheme.bodyMedium,
            ),
          ],
        ),
      ),
    ];
  }
}

class _ReportsHeader extends StatelessWidget {
  const _ReportsHeader({
    required this.title,
    required this.monthLabel,
    required this.isLocked,
    required this.isExportingPdf,
    required this.hideBalances,
    required this.strings,
    required this.onPreviousMonth,
    required this.onNextMonth,
    required this.onTogglePrivacy,
    required this.onOpenPlanning,
    required this.onExportPdf,
  });

  final String title;
  final String monthLabel;
  final bool? isLocked;
  final bool isExportingPdf;
  final bool hideBalances;
  final AppStrings strings;
  final VoidCallback onPreviousMonth;
  final VoidCallback onNextMonth;
  final VoidCallback onTogglePrivacy;
  final VoidCallback onOpenPlanning;
  final VoidCallback? onExportPdf;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Row(
          children: <Widget>[
            Expanded(
              child: Row(
                children: <Widget>[
                  Flexible(
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                  if (isLocked != null) ...<Widget>[
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 9,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: isLocked!
                            ? const Color(0xFFFEF3C7)
                            : AppColors.incomeSoft,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Icon(
                            isLocked!
                                ? Icons.lock_rounded
                                : Icons.lock_open_rounded,
                            size: 12,
                            color: isLocked!
                                ? const Color(0xFFB45309)
                                : AppColors.incomeGreen,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            isLocked!
                                ? strings.statusLocked
                                : strings.statusOpen,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: isLocked!
                                  ? const Color(0xFF92400E)
                                  : AppColors.incomeGreen,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 8),
            FilledButton.icon(
              key: const Key('export_pdf_button'),
              onPressed: isExportingPdf ? null : onExportPdf,
              style: FilledButton.styleFrom(
                minimumSize: const Size(0, 40),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
              icon: isExportingPdf
                  ? const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : const Icon(Icons.picture_as_pdf_outlined, size: 17),
              label: Text(
                strings.downloadPdf,
                style: const TextStyle(fontSize: 12.5),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          children: <Widget>[
            Flexible(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                decoration: BoxDecoration(
                  color: AppColors.cardWhite,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: AppColors.borderSubtle),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    IconButton(
                      key: const Key('reports_prev_month_button'),
                      onPressed: onPreviousMonth,
                      tooltip: strings.isBengali
                          ? 'আগের মাস'
                          : 'Previous month',
                      visualDensity: VisualDensity.compact,
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(
                        minWidth: 28,
                        minHeight: 28,
                      ),
                      icon: const Icon(Icons.chevron_left_rounded, size: 20),
                    ),
                    Flexible(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            const Icon(
                              Icons.calendar_today_rounded,
                              size: 13,
                              color: AppColors.indigoStart,
                            ),
                            const SizedBox(width: 6),
                            Flexible(
                              child: Text(
                                monthLabel,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  color: AppColors.textPrimary,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    IconButton(
                      key: const Key('reports_next_month_button'),
                      onPressed: onNextMonth,
                      tooltip: strings.isBengali ? 'পরের মাস' : 'Next month',
                      visualDensity: VisualDensity.compact,
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(
                        minWidth: 28,
                        minHeight: 28,
                      ),
                      icon: const Icon(Icons.chevron_right_rounded, size: 20),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 8),
            const Spacer(),
            Container(
              decoration: BoxDecoration(
                color: AppColors.cardWhite,
                shape: BoxShape.circle,
                border: Border.all(color: AppColors.borderSubtle),
              ),
              child: IconButton(
                key: const Key('reports_privacy_toggle'),
                onPressed: onTogglePrivacy,
                tooltip: strings.isBengali
                    ? 'ব্যালেন্স দেখান/লুকান'
                    : 'Toggle balance visibility',
                icon: Icon(
                  hideBalances
                      ? Icons.visibility_off_outlined
                      : Icons.visibility_outlined,
                  size: 20,
                  color: AppColors.textPrimary,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Align(
          alignment: Alignment.centerLeft,
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              key: const Key('reports_planning_shortcut'),
              borderRadius: BorderRadius.circular(999),
              onTap: onOpenPlanning,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 7,
                ),
                decoration: BoxDecoration(
                  color: AppColors.indigoStart.withValues(alpha: 0.09),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: AppColors.indigoStart.withValues(alpha: 0.24),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    const Icon(
                      Icons.pie_chart_outline_rounded,
                      size: 16,
                      color: AppColors.indigoStart,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      strings.isBengali
                          ? 'বাজেট ও প্রোজেক্ট'
                          : 'Budgets & Projects',
                      style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: AppColors.indigoStart,
                      ),
                    ),
                    const SizedBox(width: 4),
                    const Icon(
                      Icons.chevron_right_rounded,
                      size: 16,
                      color: AppColors.indigoStart,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _CumulativeKpiCard extends StatelessWidget {
  const _CumulativeKpiCard({
    required this.report,
    required this.currencySymbol,
    required this.locale,
    required this.strings,
    required this.hideAmount,
  });

  final MonthlyReportData report;
  final String currencySymbol;
  final AppLocale locale;
  final AppStrings strings;
  final bool hideAmount;

  String _deltaLabel() {
    if (hideAmount) {
      return '$currencySymbol•••••• ${strings.vsLastMonth}';
    }
    final int delta = report.endNetWorthPaisa - report.prevNetWorthPaisa;
    if (report.prevNetWorthPaisa > 0) {
      final double pct = (delta.abs() * 100.0) / report.prevNetWorthPaisa;
      final String arrow = delta > 0 ? '↑' : (delta < 0 ? '↓' : '•');
      final String pctStr = pct.isFinite && !pct.isNaN
          ? PaisaFormatter.toLocalizedDigits(pct.toStringAsFixed(1), locale)
          : PaisaFormatter.toLocalizedDigits('0.0', locale);
      return '$arrow $pctStr% ${strings.vsLastMonth}';
    }
    final String absFormatted = PaisaFormatter.format(
      delta,
      symbol: currencySymbol,
      locale: locale,
      showSign: true,
    );
    return '$absFormatted ${strings.vsLastMonth}';
  }

  @override
  Widget build(BuildContext context) {
    final int delta = report.endNetWorthPaisa - report.prevNetWorthPaisa;

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: AppTheme.heroGradientDecoration(radius: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            strings.netWorthLabel,
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w500,
              color: Colors.white.withValues(alpha: 0.88),
            ),
          ),
          const SizedBox(height: 6),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              PaisaFormatter.format(
                report.endNetWorthPaisa,
                symbol: currencySymbol,
                locale: locale,
                hideAmount: hideAmount,
              ),
              style: const TextStyle(
                fontSize: 30,
                fontWeight: FontWeight.w700,
                color: Colors.white,
                letterSpacing: -0.4,
              ),
            ),
          ),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(999),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Container(
                  width: 7,
                  height: 7,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: hideAmount
                        ? Colors.white70
                        : (delta >= 0
                              ? const Color(0xFF86EFAC)
                              : const Color(0xFFFCA5A5)),
                  ),
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    _deltaLabel(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: Colors.white,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: Colors.white.withValues(alpha: 0.20)),
            ),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: _KpiTile(
                    label: strings.monthlyIncome,
                    value: PaisaFormatter.format(
                      report.monthIncomePaisa,
                      symbol: currencySymbol,
                      locale: locale,
                      showSign: report.monthIncomePaisa > 0,
                      hideAmount: hideAmount,
                    ),
                    color: const Color(0xFFBBF7D0),
                  ),
                ),
                Container(
                  width: 1,
                  height: 28,
                  color: Colors.white.withValues(alpha: 0.22),
                ),
                Expanded(
                  child: _KpiTile(
                    label: strings.monthlyExpense,
                    value: PaisaFormatter.format(
                      report.monthExpensePaisa,
                      symbol: currencySymbol,
                      locale: locale,
                      hideAmount: hideAmount,
                    ),
                    color: const Color(0xFFFECACA),
                  ),
                ),
                Container(
                  width: 1,
                  height: 28,
                  color: Colors.white.withValues(alpha: 0.22),
                ),
                Expanded(
                  child: _KpiTile(
                    label: strings.monthlySurplus,
                    value: PaisaFormatter.format(
                      report.monthSurplusPaisa,
                      symbol: currencySymbol,
                      locale: locale,
                      showSign: true,
                      hideAmount: hideAmount,
                    ),
                    color: Colors.white,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _KpiTile extends StatelessWidget {
  const _KpiTile({
    required this.label,
    required this.value,
    required this.color,
  });

  final String label;
  final String value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 11,
              color: Colors.white.withValues(alpha: 0.80),
            ),
          ),
          const SizedBox(height: 3),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              value,
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w700,
                color: color,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _BudgetVsActualCard extends StatelessWidget {
  const _BudgetVsActualCard({
    required this.budgets,
    required this.currencySymbol,
    required this.locale,
    required this.strings,
    required this.hideAmount,
    required this.onOpenPlanning,
  });

  final MonthlyBudgetsOverview budgets;
  final String currencySymbol;
  final AppLocale locale;
  final AppStrings strings;
  final bool hideAmount;
  final VoidCallback onOpenPlanning;

  String _formatPct(double pct) {
    final double safe = pct.isFinite && !pct.isNaN && pct > 0 ? pct : 0.0;
    final String raw = (safe - safe.roundToDouble()).abs() < 0.05
        ? safe.round().toString()
        : safe.toStringAsFixed(1);
    return '${PaisaFormatter.toLocalizedDigits(raw, locale)}%';
  }

  @override
  Widget build(BuildContext context) {
    final double usedPercent = budgets.usedPercent;
    final Color statusColor = planningProgressColor(usedPercent);
    final int remaining = budgets.remainingPaisa;
    final List<MonthlyBudgetCategory> visibleCategories = budgets.categories
        .where((MonthlyBudgetCategory c) => c.hasBudget || c.spentPaisa > 0)
        .toList();

    return Container(
      key: const Key('reports_budget_vs_actual_card'),
      padding: const EdgeInsets.all(20),
      decoration: AppTheme.elevatedCardDecoration(radius: 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  strings.isBengali
                      ? 'মাসিক বাজেট বনাম প্রকৃত খরচ'
                      : 'Monthly Budget vs. Actual',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                decoration: BoxDecoration(
                  color: hideAmount
                      ? AppColors.canvasBottom
                      : planningProgressSoftColor(usedPercent),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  hideAmount
                      ? '••%'
                      : '${_formatPct(usedPercent)} ${strings.isBengali ? 'ব্যবহৃত' : 'used'}',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: hideAmount ? AppColors.textSecondary : statusColor,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: <Widget>[
              Expanded(
                child: _BudgetMetricColumn(
                  label: strings.isBengali ? 'মোট বাজেট' : 'Budget',
                  value: PaisaFormatter.format(
                    budgets.totalBudgetPaisa,
                    symbol: currencySymbol,
                    locale: locale,
                    hideAmount: hideAmount,
                  ),
                ),
              ),
              Expanded(
                child: _BudgetMetricColumn(
                  label: strings.isBengali ? 'প্রকৃত খরচ' : 'Actual',
                  value: PaisaFormatter.format(
                    budgets.totalSpentPaisa,
                    symbol: currencySymbol,
                    locale: locale,
                    hideAmount: hideAmount,
                  ),
                  valueColor: hideAmount
                      ? AppColors.textSecondary
                      : (budgets.isOverBudget
                            ? AppColors.expenseRed
                            : AppColors.textPrimary),
                ),
              ),
              Expanded(
                child: _BudgetMetricColumn(
                  label: remaining >= 0
                      ? (strings.isBengali ? 'বাকি' : 'Left')
                      : (strings.isBengali ? 'বেশি' : 'Over'),
                  value: PaisaFormatter.format(
                    remaining.abs(),
                    symbol: currencySymbol,
                    locale: locale,
                    hideAmount: hideAmount,
                  ),
                  valueColor: hideAmount
                      ? AppColors.textSecondary
                      : (remaining >= 0
                            ? AppColors.incomeGreen
                            : AppColors.expenseRed),
                  crossAxisAlignment: CrossAxisAlignment.end,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          PlanningProgressBar(
            usedPercent: usedPercent,
            hasBudget: true,
            height: 9,
          ),
          if (visibleCategories.isNotEmpty) ...<Widget>[
            const SizedBox(height: 14),
            const Divider(height: 1),
            const SizedBox(height: 12),
            ...List<Widget>.generate(visibleCategories.length, (int index) {
              final MonthlyBudgetCategory cat = visibleCategories[index];
              final String spentStr = PaisaFormatter.format(
                cat.spentPaisa,
                symbol: currencySymbol,
                locale: locale,
                hideAmount: hideAmount,
              );
              final String budgetStr = PaisaFormatter.format(
                cat.budgetPaisa,
                symbol: currencySymbol,
                locale: locale,
                hideAmount: hideAmount,
              );
              final Color catColor = cat.hasBudget
                  ? planningProgressColor(cat.usedPercent)
                  : AppColors.textSecondary;

              return Padding(
                padding: EdgeInsets.only(
                  bottom: index == visibleCategories.length - 1 ? 0 : 12,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: Text(
                            cat.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                              color: AppColors.textPrimary,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            cat.hasBudget ? '$spentStr / $budgetStr' : spentStr,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                              color: AppColors.textSecondary,
                            ),
                          ),
                        ),
                        if (cat.hasBudget) ...<Widget>[
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: hideAmount
                                  ? AppColors.canvasBottom
                                  : planningProgressSoftColor(cat.usedPercent),
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              hideAmount ? '••%' : _formatPct(cat.usedPercent),
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: hideAmount
                                    ? AppColors.textSecondary
                                    : catColor,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    if (cat.hasBudget) ...<Widget>[
                      const SizedBox(height: 6),
                      PlanningProgressBar(
                        usedPercent: cat.usedPercent,
                        hasBudget: true,
                        height: 6,
                      ),
                    ],
                  ],
                ),
              );
            }),
          ],
          const SizedBox(height: 10),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
              onPressed: onOpenPlanning,
              style: TextButton.styleFrom(
                foregroundColor: AppColors.indigoStart,
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              icon: const Icon(Icons.tune_rounded, size: 15),
              label: Text(
                strings.isBengali ? 'বাজেট পরিচালনা করুন' : 'Manage Budgets',
                style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _BudgetMetricColumn extends StatelessWidget {
  const _BudgetMetricColumn({
    required this.label,
    required this.value,
    this.valueColor = AppColors.textPrimary,
    this.crossAxisAlignment = CrossAxisAlignment.start,
  });

  final String label;
  final String value;
  final Color valueColor;
  final CrossAxisAlignment crossAxisAlignment;

  @override
  Widget build(BuildContext context) {
    final Alignment alignment = crossAxisAlignment == CrossAxisAlignment.end
        ? Alignment.centerRight
        : Alignment.centerLeft;
    return Column(
      crossAxisAlignment: crossAxisAlignment,
      children: <Widget>[
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            fontSize: 11.5,
            color: AppColors.textSecondary,
          ),
        ),
        const SizedBox(height: 2),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: alignment,
          child: Text(
            value,
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w700,
              color: valueColor,
            ),
          ),
        ),
      ],
    );
  }
}

class _CategoryProgressCard extends StatelessWidget {
  const _CategoryProgressCard({
    required this.title,
    required this.categories,
    required this.totalPaisa,
    required this.emptyMessage,
    required this.currencySymbol,
    required this.locale,
    required this.hideAmount,
    required this.usePalette,
    required this.accountType,
  });

  final String title;
  final List<CategoryAmount> categories;
  final int totalPaisa;
  final String emptyMessage;
  final String currencySymbol;
  final AppLocale locale;
  final bool hideAmount;
  final bool usePalette;
  final AccountType accountType;

  String _formatPercent(int partPaisa) {
    final double pct = PaisaFormatter.safeSharePercent(partPaisa, totalPaisa);
    final double safe = pct.isFinite && !pct.isNaN && pct > 0 ? pct : 0.0;
    final String raw = (safe - safe.roundToDouble()).abs() < 0.05
        ? safe.round().toString()
        : safe.toStringAsFixed(1);
    return '${PaisaFormatter.toLocalizedDigits(raw, locale)}%';
  }

  @override
  Widget build(BuildContext context) {
    final List<CategoryAmount> sorted = List<CategoryAmount>.from(categories)
      ..sort((CategoryAmount a, CategoryAmount b) {
        final int cmp = b.amountPaisa.compareTo(a.amountPaisa);
        return cmp != 0 ? cmp : a.name.compareTo(b.name);
      });

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: AppTheme.elevatedCardDecoration(radius: 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  title,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              Text(
                PaisaFormatter.format(
                  totalPaisa,
                  symbol: currencySymbol,
                  locale: locale,
                  hideAmount: hideAmount,
                ),
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: hideAmount
                      ? AppColors.textSecondary
                      : (usePalette
                            ? AppColors.textPrimary
                            : AppColors.incomeGreen),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          if (sorted.isEmpty)
            Text(emptyMessage, style: Theme.of(context).textTheme.bodyMedium)
          else
            Column(
              children: List<Widget>.generate(sorted.length, (int index) {
                final CategoryAmount item = sorted[index];
                final Color color = usePalette
                    ? AppColors.chartPalette[index %
                          AppColors.chartPalette.length]
                    : AppColors.incomeGreen;
                final double pct = PaisaFormatter.safeSharePercent(
                  item.amountPaisa,
                  totalPaisa,
                );
                final double ratio = pct.isFinite && !pct.isNaN
                    ? (pct / 100.0).clamp(0.0, 1.0)
                    : 0.0;

                return Padding(
                  padding: EdgeInsets.only(
                    bottom: index == sorted.length - 1 ? 0 : 14,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          Container(
                            width: 34,
                            height: 34,
                            decoration: BoxDecoration(
                              color: color.withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Icon(
                              iconForSubCategory(
                                name: item.name,
                                accountType: accountType,
                              ),
                              color: color,
                              size: 18,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              item.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                                color: AppColors.textPrimary,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            PaisaFormatter.format(
                              item.amountPaisa,
                              symbol: currencySymbol,
                              locale: locale,
                              hideAmount: hideAmount,
                            ),
                            style: const TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                              color: AppColors.textPrimary,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: color.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              _formatPercent(item.amountPaisa),
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: color,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(999),
                        child: LinearProgressIndicator(
                          value: ratio,
                          minHeight: 8,
                          backgroundColor: AppColors.canvasBottom,
                          valueColor: AlwaysStoppedAnimation<Color>(color),
                        ),
                      ),
                    ],
                  ),
                );
              }),
            ),
        ],
      ),
    );
  }
}

class _ZeroSpendCategoriesCard extends StatelessWidget {
  const _ZeroSpendCategoriesCard({
    required this.unspent,
    required this.currencySymbol,
    required this.locale,
    required this.strings,
  });

  final List<UnspentCategory> unspent;
  final String currencySymbol;
  final AppLocale locale;
  final AppStrings strings;

  @override
  Widget build(BuildContext context) {
    final String zeroAmount = PaisaFormatter.format(
      0,
      symbol: currencySymbol,
      locale: locale,
    );

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: AppTheme.elevatedCardDecoration(radius: 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            strings.whereNotSpentTitleForSymbol(currencySymbol),
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 12),
          if (unspent.isEmpty)
            Text(
              strings.allCategoriesSpent,
              style: Theme.of(context).textTheme.bodyMedium,
            )
          else
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: unspent.map((UnspentCategory cat) {
                final Color subColor = colorForSubCategory(
                  name: cat.name,
                  accountType: AccountType.expense,
                );
                return Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 7,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.canvasTop,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: AppColors.borderSubtle),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Icon(
                        iconForSubCategory(
                          name: cat.name,
                          accountType: AccountType.expense,
                        ),
                        size: 13,
                        color: subColor,
                      ),
                      const SizedBox(width: 5),
                      Flexible(
                        child: Text(
                          cat.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: AppColors.textPrimary,
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        zeroAmount,
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                );
              }).toList(),
            ),
        ],
      ),
    );
  }
}

class _MemberSummaryCard extends StatelessWidget {
  const _MemberSummaryCard({
    required this.members,
    required this.currencySymbol,
    required this.locale,
    required this.strings,
    required this.hideAmount,
  });

  final List<MemberActivitySummary> members;
  final String currencySymbol;
  final AppLocale locale;
  final AppStrings strings;
  final bool hideAmount;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: AppTheme.elevatedCardDecoration(radius: 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            strings.memberSummaryTitle,
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 12),
          if (members.isEmpty)
            Text(
              strings.isBengali
                  ? 'সদস্যদের কোনো লেনদেন নেই'
                  : 'No member activity recorded',
              style: Theme.of(context).textTheme.bodyMedium,
            )
          else ...<Widget>[
            Column(
              children: List<Widget>.generate(members.length, (int index) {
                final MemberActivitySummary member = members[index];
                final bool hasTransfers =
                    member.internalTransferSentPaisa > 0 ||
                    member.internalTransferReceivedPaisa > 0;

                return Column(
                  children: <Widget>[
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Row(
                            children: <Widget>[
                              CircleAvatar(
                                radius: 16,
                                backgroundColor: AppColors.transferSoft,
                                child: Text(
                                  member.displayName.isNotEmpty
                                      ? member.displayName.characters.first
                                      : '?',
                                  style: const TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                    color: AppColors.indigoStart,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Wrap(
                                  spacing: 6,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: <Widget>[
                                    Text(
                                      member.displayName,
                                      style: const TextStyle(
                                        fontSize: 14,
                                        fontWeight: FontWeight.w600,
                                        color: AppColors.textPrimary,
                                      ),
                                    ),
                                    if (!member.isActive)
                                      Text(
                                        strings.formerMemberTag,
                                        style: const TextStyle(
                                          fontSize: 11.5,
                                          color: AppColors.textSecondary,
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Row(
                            children: <Widget>[
                              Expanded(
                                child: _MemberAmountPill(
                                  label: strings.isBengali ? 'আয়' : 'Income',
                                  value: PaisaFormatter.format(
                                    member.incomePaisa,
                                    symbol: currencySymbol,
                                    locale: locale,
                                    hideAmount: hideAmount,
                                  ),
                                  color: AppColors.incomeGreen,
                                  bgColor: AppColors.incomeSoft,
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: _MemberAmountPill(
                                  label: strings.isBengali
                                      ? 'প্রকৃত খরচ'
                                      : 'Actual Expense',
                                  value: PaisaFormatter.format(
                                    member.expensePaisa,
                                    symbol: currencySymbol,
                                    locale: locale,
                                    hideAmount: hideAmount,
                                  ),
                                  color: AppColors.expenseRed,
                                  bgColor: AppColors.expenseSoft,
                                ),
                              ),
                            ],
                          ),
                          if (hasTransfers) ...<Widget>[
                            const SizedBox(height: 6),
                            Text(
                              '${strings.internalTransferColumn}: '
                              '${strings.isBengali ? 'প্রেরিত' : 'Sent'} '
                              '${PaisaFormatter.format(member.internalTransferSentPaisa, symbol: currencySymbol, locale: locale, hideAmount: hideAmount)} · '
                              '${strings.isBengali ? 'প্রাপ্ত' : 'Received'} '
                              '${PaisaFormatter.format(member.internalTransferReceivedPaisa, symbol: currencySymbol, locale: locale, hideAmount: hideAmount)}',
                              style: const TextStyle(
                                fontSize: 11.5,
                                color: AppColors.textSecondary,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    if (index < members.length - 1) const Divider(height: 1),
                  ],
                );
              }),
            ),
            const SizedBox(height: 8),
            Text(
              strings.isBengali
                  ? '* অভ্যন্তরীণ ট্রান্সফার পরিবারের মোট আয় বা খরচের হিসাবে যোগ হয় না।'
                  : '* Internal family transfers are excluded from family income and expense totals.',
              style: Theme.of(context).textTheme.labelSmall,
            ),
          ],
        ],
      ),
    );
  }
}

class _MemberAmountPill extends StatelessWidget {
  const _MemberAmountPill({
    required this.label,
    required this.value,
    required this.color,
    required this.bgColor,
  });

  final String label;
  final String value;
  final Color color;
  final Color bgColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: bgColor.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            label,
            style: const TextStyle(
              fontSize: 11,
              color: AppColors.textSecondary,
            ),
          ),
          const SizedBox(height: 2),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              value,
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w700,
                color: color,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _BalanceSheetCard extends StatelessWidget {
  const _BalanceSheetCard({
    required this.report,
    required this.currencySymbol,
    required this.locale,
    required this.strings,
    required this.hideAmount,
  });

  final MonthlyReportData report;
  final String currencySymbol;
  final AppLocale locale;
  final AppStrings strings;
  final bool hideAmount;

  @override
  Widget build(BuildContext context) {
    final List<FamilyAccount> liquid = report.balanceSheetAccounts
        .where(
          (FamilyAccount a) =>
              a.accountType == AccountType.asset &&
              (a.subtype == AccountSubtype.cash ||
                  a.subtype == AccountSubtype.bank ||
                  a.subtype == AccountSubtype.mfs),
        )
        .toList();
    final List<FamilyAccount> savingsAndFixed = report.balanceSheetAccounts
        .where(
          (FamilyAccount a) =>
              a.accountType == AccountType.asset &&
              (a.subtype == AccountSubtype.savings ||
                  a.subtype == AccountSubtype.fixedAsset),
        )
        .toList();
    final List<FamilyAccount> liabilities = report.balanceSheetAccounts
        .where((FamilyAccount a) => a.accountType == AccountType.liability)
        .toList();

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: AppTheme.elevatedCardDecoration(radius: 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Text(
            strings.balanceSheetTitle,
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 12),
          if (liquid.isNotEmpty)
            _BalanceGroup(
              title: strings.liquidMoneyGroup,
              accounts: liquid,
              currencySymbol: currencySymbol,
              locale: locale,
              strings: strings,
              hideAmount: hideAmount,
            ),
          if (savingsAndFixed.isNotEmpty)
            _BalanceGroup(
              title: strings.savingsAndFixedGroup,
              accounts: savingsAndFixed,
              currencySymbol: currencySymbol,
              locale: locale,
              strings: strings,
              hideAmount: hideAmount,
            ),
          if (liabilities.isNotEmpty)
            _BalanceGroup(
              title: strings.loansAndDebtGroup,
              accounts: liabilities,
              currencySymbol: currencySymbol,
              locale: locale,
              strings: strings,
              hideAmount: hideAmount,
              isLiability: true,
            ),
          const Divider(height: 18),
          _EquationLine(
            label: strings.totalAssetsLabel,
            value: PaisaFormatter.format(
              report.endTotalAssetsPaisa,
              symbol: currencySymbol,
              locale: locale,
              hideAmount: hideAmount,
            ),
          ),
          const SizedBox(height: 4),
          _EquationLine(
            label: strings.totalLiabilitiesLabel,
            value: PaisaFormatter.format(
              report.endTotalLiabilitiesPaisa,
              symbol: currencySymbol,
              locale: locale,
              hideAmount: hideAmount,
            ),
            valueColor: AppColors.expenseRed,
          ),
          const SizedBox(height: 4),
          _EquationLine(
            label: strings.isBengali ? 'মোট ইকুইটি (Equity)' : 'Total Equity',
            value: PaisaFormatter.format(
              report.endTotalEquityPaisa,
              symbol: currencySymbol,
              locale: locale,
              hideAmount: hideAmount,
            ),
            valueColor: AppColors.indigoStart,
          ),
          const SizedBox(height: 14),
          Container(
            key: const Key('balance_sheet_verification_badge'),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: report.isBalanced
                  ? AppColors.incomeSoft
                  : AppColors.expenseSoft,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: report.isBalanced
                    ? AppColors.incomeGreen.withValues(alpha: 0.4)
                    : AppColors.expenseRed.withValues(alpha: 0.4),
              ),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: <Widget>[
                Icon(
                  report.isBalanced
                      ? Icons.verified_rounded
                      : Icons.warning_amber_rounded,
                  size: 18,
                  color: report.isBalanced
                      ? AppColors.incomeGreen
                      : AppColors.expenseRed,
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    report.isBalanced
                        ? strings.balancedBadge
                        : strings.unbalancedBadge,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: report.isBalanced
                          ? AppColors.incomeGreen
                          : AppColors.expenseRed,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _BalanceGroup extends StatelessWidget {
  const _BalanceGroup({
    required this.title,
    required this.accounts,
    required this.currencySymbol,
    required this.locale,
    required this.strings,
    required this.hideAmount,
    this.isLiability = false,
  });

  final String title;
  final List<FamilyAccount> accounts;
  final String currencySymbol;
  final AppLocale locale;
  final AppStrings strings;
  final bool hideAmount;
  final bool isLiability;

  String _ownerLabel(FamilyAccount account) {
    if (account.isJoint) {
      return strings.jointAccountTag;
    }
    final String owner = account.ownerDisplayName?.trim() ?? '';
    if (!account.ownerIsActive) {
      return owner.isEmpty
          ? strings.formerMemberTag
          : '$owner ${strings.formerMemberTag}';
    }
    return owner;
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            title,
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: AppColors.indigoStart,
            ),
          ),
          const SizedBox(height: 6),
          ...accounts.map((FamilyAccount acc) {
            final String owner = _ownerLabel(acc);
            return Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          acc.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                            color: AppColors.textPrimary,
                          ),
                        ),
                        if (owner.isNotEmpty)
                          Text(
                            owner,
                            style: const TextStyle(
                              fontSize: 11.5,
                              color: AppColors.textSecondary,
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    PaisaFormatter.format(
                      acc.balancePaisa,
                      symbol: currencySymbol,
                      locale: locale,
                      hideAmount: hideAmount,
                    ),
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      color: hideAmount
                          ? AppColors.textSecondary
                          : (isLiability && acc.balancePaisa > 0
                                ? AppColors.expenseRed
                                : AppColors.textPrimary),
                    ),
                  ),
                ],
              ),
            );
          }),
        ],
      ),
    );
  }
}

class _EquationLine extends StatelessWidget {
  const _EquationLine({
    required this.label,
    required this.value,
    this.valueColor = AppColors.textPrimary,
  });

  final String label;
  final String value;
  final Color valueColor;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: <Widget>[
        Expanded(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.bodyMedium,
          ),
        ),
        const SizedBox(width: 8),
        Text(
          value,
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w700,
            color: valueColor,
          ),
        ),
      ],
    );
  }
}

class _OfflineCacheBanner extends StatelessWidget {
  const _OfflineCacheBanner({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: const Color(0xFFFEF3C7),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: const Color(0xFFF59E0B).withValues(alpha: 0.35),
        ),
      ),
      child: Row(
        children: <Widget>[
          const Icon(
            Icons.cloud_off_rounded,
            size: 18,
            color: Color(0xFFB45309),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w500,
                color: Color(0xFF92400E),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
