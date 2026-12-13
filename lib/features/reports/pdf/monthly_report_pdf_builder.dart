import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import 'package:printing/printing.dart';

import '../../../core/l10n/app_strings.dart';
import '../../../core/models/accounting_models.dart';
import '../../../core/money/paisa_formatter.dart';
import '../../planning/planning_models.dart';
import '../report_period.dart';

/// Builds self-contained offline Bengali/English A4 HTML reports with embedded
/// base64 TTF fonts (`NotoSansBengali` & `Inter`) and converts them to PDF bytes
/// using Android WebView/HarfBuzz shaping (`Printing.convertHtml`).
class MonthlyReportPdfBuilder {
  const MonthlyReportPdfBuilder._();

  static const String _bengaliRegularPath =
      'assets/fonts/NotoSansBengali-Regular.ttf';
  static const String _bengaliBoldPath =
      'assets/fonts/NotoSansBengali-Bold.ttf';
  static const String _interRegularPath = 'assets/fonts/Inter-Regular.ttf';
  static const String _interBoldPath = 'assets/fonts/Inter-Bold.ttf';

  static String? _bengaliRegularBase64;
  static String? _bengaliBoldBase64;
  static String? _interRegularBase64;
  static String? _interBoldBase64;

  /// Escapes HTML special characters (`&`, `<`, `>`, `"`, `'`) in user-entered
  /// strings so WebView HTML cannot break or execute injected markup.
  static String escapeHtml(String input) {
    if (input.isEmpty) {
      return input;
    }
    return input
        .replaceAll('&', '&amp;')
        .replaceAll('<', '&lt;')
        .replaceAll('>', '&gt;')
        .replaceAll('"', '&quot;')
        .replaceAll("'", '&#39;');
  }

  /// Generates a complete A4 HTML document containing embedded `@font-face`
  /// definitions and all 6 cumulative monthly accounting report sections.
  static String buildHtml(
    MonthlyReportData report, {
    required String familyName,
    required String currencySymbol,
    required AppLocale locale,
    required String bengaliRegularBase64,
    required String bengaliBoldBase64,
    required String interRegularBase64,
    required String interBoldBase64,
    DateTime? generatedAt,
    MonthlyBudgetsOverview? budgets,
  }) {
    final AppStrings strings = AppStrings.of(locale);
    final DateTime created = (generatedAt ?? DateTime.now()).toLocal();
    final String generatedDateLabel = _formatDate(created, strings, locale);
    final ReportPeriod period = ReportPeriodX.fromCode(report.period);
    final DateTime? periodStart = report.periodStart == null
        ? null
        : DateTime.tryParse(report.periodStart!);
    final String monthTitle =
        period == ReportPeriod.month || periodStart == null
        ? strings.formatMonthYear(report.yearMonth)
        : ReportRange.containing(period, periodStart).label(strings);
    final String statusLabel = report.isLocked
        ? (strings.isBengali ? 'লকড / Locked' : 'Locked')
        : (strings.isBengali ? 'চলমান / Open' : 'Open');

    String money(int paisa, {bool showSign = false}) => escapeHtml(
      PaisaFormatter.format(
        paisa,
        symbol: currencySymbol,
        locale: locale,
        showSign: showSign,
      ),
    );

    String formatShare(int partPaisa, int totalPaisa) {
      final double pct = PaisaFormatter.safeSharePercent(partPaisa, totalPaisa);
      final double safePct = pct.isFinite && !pct.isNaN && pct > 0 ? pct : 0.0;
      final String raw = (safePct - safePct.roundToDouble()).abs() < 0.05
          ? safePct.round().toString()
          : safePct.toStringAsFixed(1);
      return '${PaisaFormatter.toLocalizedDigits(raw, locale)}%';
    }

    final int netWorthDelta =
        report.endNetWorthPaisa - report.prevNetWorthPaisa;
    final String netWorthDeltaText = _formatNetWorthDelta(
      vsLabel: period.vsPrevious(strings),
      deltaPaisa: netWorthDelta,
      prevNetWorthPaisa: report.prevNetWorthPaisa,
      currencySymbol: currencySymbol,
      locale: locale,
      strings: strings,
    );

    final List<CategoryAmount> sortedIncome =
        List<CategoryAmount>.from(report.incomeByCategory)
          ..sort((CategoryAmount a, CategoryAmount b) {
            final int cmp = b.amountPaisa.compareTo(a.amountPaisa);
            return cmp != 0 ? cmp : a.name.compareTo(b.name);
          });

    final List<CategoryAmount> sortedExpenses =
        List<CategoryAmount>.from(report.spentExpenseCategories)
          ..sort((CategoryAmount a, CategoryAmount b) {
            final int cmp = b.amountPaisa.compareTo(a.amountPaisa);
            return cmp != 0 ? cmp : a.name.compareTo(b.name);
          });

    final List<FamilyAccount> liquidAssets = report.balanceSheetAccounts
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

    final List<FamilyAccount> receivables = report.balanceSheetAccounts
        .where((FamilyAccount a) => a.subtype == AccountSubtype.receivable)
        .toList();

    final List<FamilyAccount> liabilities = report.balanceSheetAccounts
        .where((FamilyAccount a) => a.accountType == AccountType.liability)
        .toList();

    final String assetsText = money(report.endTotalAssetsPaisa);
    final String liabText = money(report.endTotalLiabilitiesPaisa);
    final String equityText = money(report.endTotalEquityPaisa);

    final String verificationText = report.isBalanced
        ? 'Assets ($assetsText) = Liabilities ($liabText) + Equity ($equityText) ✓ Balanced'
        : 'Assets ($assetsText) ≠ Liabilities ($liabText) + Equity ($equityText) — ${escapeHtml(strings.unbalancedBadge)}';

    final StringBuffer buffer = StringBuffer();
    buffer.writeln('<!DOCTYPE html>');
    buffer.writeln('<html lang="${locale.code}">');
    buffer.writeln('<head>');
    buffer.writeln('<meta charset="utf-8" />');
    buffer.writeln(
      '<meta name="viewport" content="width=device-width, initial-scale=1.0" />',
    );
    buffer.writeln(
      '<title>${escapeHtml(familyName)} - ${escapeHtml(monthTitle)}</title>',
    );
    buffer.writeln('<style>');
    buffer.writeln(
      _buildCss(
        bengaliRegularBase64: bengaliRegularBase64,
        bengaliBoldBase64: bengaliBoldBase64,
        interRegularBase64: interRegularBase64,
        interBoldBase64: interBoldBase64,
      ),
    );
    buffer.writeln('</style>');
    buffer.writeln('</head>');
    buffer.writeln('<body>');

    // 1. Letterhead
    buffer.writeln('''
<header class="letterhead">
  <div>
    <div class="brand-kicker">FAMILY FINANCE · ${escapeHtml(period.reportTitle(strings))}</div>
    <h1 class="family-title">${escapeHtml(familyName)}</h1>
  </div>
  <div class="header-meta">
    ${escapeHtml(monthTitle)}<br/>
    ${escapeHtml(strings.isBengali ? 'তৈরির তারিখ' : 'Generated')}: ${escapeHtml(generatedDateLabel)}<br/>
    ${escapeHtml(strings.isBengali ? 'অবস্থা' : 'Status')}: ${escapeHtml(statusLabel)}
  </div>
</header>
''');

    // 2. Summary strip
    buffer.writeln('''
<section class="summary section">
  <div><small>${escapeHtml(period.incomeLabel(strings))}</small><b class="text-green">${money(report.monthIncomePaisa)}</b></div>
  <div><small>${escapeHtml(period.expenseLabel(strings))}</small><b class="text-red">${money(report.monthExpensePaisa)}</b></div>
  <div><small>${escapeHtml(strings.monthlySurplus)}</small><b class="${report.monthSurplusPaisa >= 0 ? 'text-green' : 'text-red'}">${money(report.monthSurplusPaisa, showSign: true)}</b></div>
  <div><small>${escapeHtml(strings.netWorthLabel)}</small><b>${money(report.endNetWorthPaisa)}</b><span class="sub">${escapeHtml(netWorthDeltaText)}</span></div>
</section>
''');

    // 3. Income Breakdown by Category
    buffer.writeln('<section class="section">');
    buffer.writeln(
      '<h2 class="section-title">${escapeHtml(strings.isBengali ? 'আয়ের উৎসসমূহ' : 'Income Sources')}</h2>',
    );
    if (sortedIncome.isEmpty) {
      buffer.writeln(
        '<p class="empty-note">${escapeHtml(period == ReportPeriod.month ? (strings.isBengali ? 'এই মাসে কোনো আয় রেকর্ড করা হয়নি' : 'No income recorded this month') : period.noIncome(strings))}</p>',
      );
    } else {
      buffer.writeln('<table><thead><tr>');
      buffer.writeln(
        '<th>${escapeHtml(strings.categoryLabel)}</th><th class="num">${escapeHtml(strings.isBengali ? 'অংশ' : 'Share')}</th><th class="num">${escapeHtml(strings.amountLabel)}</th>',
      );
      buffer.writeln('</tr></thead><tbody>');
      for (final CategoryAmount item in sortedIncome) {
        buffer.writeln(
          '<tr><td>${escapeHtml(item.name)}</td>'
          '<td class="num">${escapeHtml(formatShare(item.amountPaisa, report.monthIncomePaisa))}</td>'
          '<td class="num text-green">${money(item.amountPaisa)}</td></tr>',
        );
      }
      buffer.writeln(
        '<tr class="total-row"><td>${escapeHtml(strings.isBengali ? 'মোট আয়' : 'Total income')}</td>'
        '<td class="num">${escapeHtml(formatShare(report.monthIncomePaisa, report.monthIncomePaisa))}</td>'
        '<td class="num">${money(report.monthIncomePaisa)}</td></tr>',
      );
      buffer.writeln('</tbody></table>');
    }
    buffer.writeln('</section>');

    // 4. Spent Expense Categories ("কোথায় খরচ হলো")
    buffer.writeln('<section class="section">');
    buffer.writeln(
      '<h2 class="section-title">${escapeHtml(strings.whereSpentTitle)}</h2>',
    );
    if (sortedExpenses.isEmpty) {
      buffer.writeln(
        '<p class="empty-note">${escapeHtml(period.noExpenses(strings))}</p>',
      );
    } else {
      buffer.writeln('<table><thead><tr>');
      buffer.writeln(
        '<th>${escapeHtml(strings.categoryLabel)}</th><th class="num">${escapeHtml(strings.isBengali ? 'অংশ' : 'Share')}</th><th class="num">${escapeHtml(strings.amountLabel)}</th>',
      );
      buffer.writeln('</tr></thead><tbody>');
      for (final CategoryAmount item in sortedExpenses) {
        buffer.writeln(
          '<tr><td>${escapeHtml(item.name)}</td>'
          '<td class="num">${escapeHtml(formatShare(item.amountPaisa, report.monthExpensePaisa))}</td>'
          '<td class="num">${money(item.amountPaisa)}</td></tr>',
        );
      }
      buffer.writeln(
        '<tr class="total-row"><td>${escapeHtml(strings.isBengali ? 'মোট খরচ' : 'Total expense')}</td>'
        '<td class="num">${escapeHtml(formatShare(report.monthExpensePaisa, report.monthExpensePaisa))}</td>'
        '<td class="num">${money(report.monthExpensePaisa)}</td></tr>',
      );
      buffer.writeln('</tbody></table>');
    }
    buffer.writeln('</section>');

    // 4B. Budget vs. Actual (when monthly budgets are configured)
    if (budgets != null && budgets.totalBudgetPaisa > 0) {
      _writeBudgetVsActualSection(
        buffer,
        budgets: budgets,
        strings: strings,
        money: money,
        formatShare: formatShare,
      );
    }

    // 6A. Member-wise Activity Summary
    buffer.writeln('<section class="section">');
    buffer.writeln(
      '<h2 class="section-title">${escapeHtml(strings.memberSummaryTitle)}</h2>',
    );
    if (report.memberSummary.isEmpty) {
      buffer.writeln(
        '<p class="empty-note">${escapeHtml(strings.isBengali ? 'সদস্যদের কোনো লেনদেন নেই' : 'No member activity recorded')}</p>',
      );
    } else {
      buffer.writeln('<table><thead><tr>');
      buffer.writeln(
        '<th>${escapeHtml(strings.isBengali ? 'সদস্য' : 'Member')}</th>'
        '<th class="num">${escapeHtml(strings.isBengali ? 'আয়' : 'Income')}</th>'
        '<th class="num">${escapeHtml(strings.isBengali ? 'প্রকৃত খরচ' : 'Actual Expense')}</th>'
        '<th class="num">${escapeHtml(strings.internalTransferColumn)}</th>',
      );
      buffer.writeln('</tr></thead><tbody>');
      for (final MemberActivitySummary m in report.memberSummary) {
        final String memberDisplay = m.isActive
            ? escapeHtml(m.displayName)
            : '${escapeHtml(m.displayName)} <span class="muted">${escapeHtml(strings.formerMemberTag)}</span>';
        final String sentLabel = strings.isBengali ? 'প্রেরিত' : 'Sent';
        final String recvLabel = strings.isBengali ? 'প্রাপ্ত' : 'Received';
        buffer.writeln(
          '<tr>'
          '<td>$memberDisplay</td>'
          '<td class="num text-green">${money(m.incomePaisa)}</td>'
          '<td class="num text-red">${money(m.expensePaisa)}</td>'
          '<td class="num muted">${escapeHtml(sentLabel)}: ${money(m.internalTransferSentPaisa)}<br/>${escapeHtml(recvLabel)}: ${money(m.internalTransferReceivedPaisa)}</td>'
          '</tr>',
        );
      }
      buffer.writeln('</tbody></table>');
      buffer.writeln(
        '<p class="footnote">* ${escapeHtml(strings.isBengali ? 'অভ্যন্তরীণ পারিবারিক ট্রান্সফার (Member Transfer) পরিবারের মোট আয় বা খরচের হিসাবে যোগ করা হয় না।' : 'Internal family transfers are tracked separately and excluded from family income and expense totals.')}</p>',
      );
    }
    buffer.writeln('</section>');

    // 6B. Month-End Balance Sheet & Verification Badge
    buffer.writeln('<section class="section">');
    buffer.writeln(
      '<h2 class="section-title">${escapeHtml(strings.balanceSheetTitle)}</h2>',
    );
    _writeBalanceSheetGroup(
      buffer,
      title: strings.liquidMoneyGroup,
      accounts: liquidAssets,
      strings: strings,
      money: money,
    );
    _writeBalanceSheetGroup(
      buffer,
      title: strings.savingsAndFixedGroup,
      accounts: savingsAndFixed,
      strings: strings,
      money: money,
    );
    _writeBalanceSheetGroup(
      buffer,
      title: strings.isBengali ? 'ধার দেওয়া (পাওনা)' : 'Lent out (receivable)',
      accounts: receivables,
      strings: strings,
      money: money,
    );
    _writeBalanceSheetGroup(
      buffer,
      title: strings.loansAndDebtGroup,
      accounts: liabilities,
      strings: strings,
      money: money,
      isLiability: true,
    );

    buffer.writeln(
      '<div class="verify-badge ${report.isBalanced ? 'verify-ok' : 'verify-warn'}">$verificationText</div>',
    );
    buffer.writeln('</section>');

    buffer.writeln('''
<div class="signatures">
  <div>${escapeHtml(strings.isBengali ? 'প্রস্তুতকারী' : 'Prepared by')}</div>
  <div>${escapeHtml(strings.isBengali ? 'যাচাইকারী / স্বাক্ষর' : 'Verified by / Signature')}</div>
</div>
<div class="doc-footer">Family Finance · ${escapeHtml(familyName)} · ${escapeHtml(monthTitle)}</div>
''');

    buffer.writeln('</body>');
    buffer.writeln('</html>');
    return buffer.toString();
  }

  /// Loads the 4 bundled TTF font assets (cached after first load) and builds
  /// the offline HTML document.
  static Future<String> generateHtml(
    MonthlyReportData report, {
    required String familyName,
    required String currencySymbol,
    required AppLocale locale,
    DateTime? generatedAt,
    MonthlyBudgetsOverview? budgets,
  }) async {
    final List<String> fonts = await Future.wait<String>(<Future<String>>[
      _getBengaliRegularBase64(),
      _getBengaliBoldBase64(),
      _getInterRegularBase64(),
      _getInterBoldBase64(),
    ]);

    return buildHtml(
      report,
      familyName: familyName,
      currencySymbol: currencySymbol,
      locale: locale,
      bengaliRegularBase64: fonts[0],
      bengaliBoldBase64: fonts[1],
      interRegularBase64: fonts[2],
      interBoldBase64: fonts[3],
      generatedAt: generatedAt,
      budgets: budgets,
    );
  }

  /// Renders A4 PDF bytes via [Printing.convertHtml] (Android/iOS only; on web
  /// use [generateHtml] with the browser print dialog instead).
  static Future<Uint8List> generatePdfBytes(
    MonthlyReportData report, {
    required String familyName,
    required String currencySymbol,
    required AppLocale locale,
    DateTime? generatedAt,
    MonthlyBudgetsOverview? budgets,
  }) async {
    final String html = await generateHtml(
      report,
      familyName: familyName,
      currencySymbol: currencySymbol,
      locale: locale,
      generatedAt: generatedAt,
      budgets: budgets,
    );

    // Using Printing.convertHtml intentionally: Android WebView/HarfBuzz
    // shapes Bengali conjuncts (যুক্তাক্ষর & ি/ে/ৈ) accurately 100% offline.
    // ignore: deprecated_member_use
    return Printing.convertHtml(format: PdfPageFormat.a4, html: html);
  }

  static Future<String> _getBengaliRegularBase64() async =>
      _bengaliRegularBase64 ??= await _loadAssetBase64(_bengaliRegularPath);

  static Future<String> _getBengaliBoldBase64() async =>
      _bengaliBoldBase64 ??= await _loadAssetBase64(_bengaliBoldPath);

  static Future<String> _getInterRegularBase64() async =>
      _interRegularBase64 ??= await _loadAssetBase64(_interRegularPath);

  static Future<String> _getInterBoldBase64() async =>
      _interBoldBase64 ??= await _loadAssetBase64(_interBoldPath);

  static Future<String> _loadAssetBase64(String path) async {
    final ByteData data = await rootBundle.load(path);
    final Uint8List bytes = data.buffer.asUint8List(
      data.offsetInBytes,
      data.lengthInBytes,
    );
    return base64Encode(bytes);
  }

  static void _writeBudgetVsActualSection(
    StringBuffer buffer, {
    required MonthlyBudgetsOverview budgets,
    required AppStrings strings,
    required String Function(int paisa, {bool showSign}) money,
    required String Function(int partPaisa, int totalPaisa) formatShare,
  }) {
    final List<MonthlyBudgetCategory> rows = budgets.categories
        .where(
          (MonthlyBudgetCategory c) => c.budgetPaisa > 0 || c.spentPaisa > 0,
        )
        .toList();

    buffer.writeln('<section class="section">');
    buffer.writeln(
      '<h2 class="section-title">${escapeHtml(strings.isBengali ? 'বাজেট বনাম প্রকৃত খরচ (Budget vs. Actual)' : 'Budget vs. Actual')}</h2>',
    );
    buffer.writeln('<table><thead><tr>');
    buffer.writeln(
      '<th>${escapeHtml(strings.categoryLabel)}</th>'
      '<th class="num">${escapeHtml(strings.isBengali ? 'বাজেট' : 'Budget')}</th>'
      '<th class="num">${escapeHtml(strings.isBengali ? 'প্রকৃত খরচ' : 'Actual Spent')}</th>'
      '<th class="num">${escapeHtml(strings.isBengali ? 'বাকি / বেশি' : 'Remaining / Over')}</th>'
      '<th class="num">${escapeHtml(strings.isBengali ? 'ব্যবহৃত %' : '% Used')}</th>',
    );
    buffer.writeln('</tr></thead><tbody>');

    for (final MonthlyBudgetCategory cat in rows) {
      final String budgetCell = cat.hasBudget ? money(cat.budgetPaisa) : '—';
      final String spentCell = money(cat.spentPaisa);
      final String remCell;
      final String remClass;
      if (!cat.hasBudget) {
        remCell = '—';
        remClass = 'muted';
      } else if (cat.remainingPaisa >= 0) {
        remCell = money(cat.remainingPaisa);
        remClass = 'text-green';
      } else {
        final String overPrefix = strings.isBengali ? 'বেশি ' : 'Over ';
        remCell = '${escapeHtml(overPrefix)}${money(cat.remainingPaisa.abs())}';
        remClass = 'text-red';
      }

      final String pctCell = cat.hasBudget
          ? escapeHtml(formatShare(cat.spentPaisa, cat.budgetPaisa))
          : '—';
      final String pctClass = !cat.hasBudget
          ? 'muted'
          : (cat.isOverBudget
                ? 'text-red fw-bold'
                : (cat.isNearLimit
                      ? 'text-amber fw-bold'
                      : 'text-green fw-bold'));

      buffer.writeln(
        '<tr>'
        '<td>${escapeHtml(cat.name)}</td>'
        '<td class="num">$budgetCell</td>'
        '<td class="num">$spentCell</td>'
        '<td class="num $remClass">$remCell</td>'
        '<td class="num $pctClass">$pctCell</td>'
        '</tr>',
      );
    }

    final int totalRem = budgets.remainingPaisa;
    final String totalRemText = totalRem >= 0
        ? money(totalRem)
        : '${escapeHtml(strings.isBengali ? 'বেশি ' : 'Over ')}${money(totalRem.abs())}';
    final String totalRemClass = totalRem >= 0 ? 'text-green' : 'text-red';
    final String totalPct = escapeHtml(
      formatShare(budgets.totalSpentPaisa, budgets.totalBudgetPaisa),
    );
    final String totalPctClass = budgets.isOverBudget
        ? 'text-red'
        : (budgets.isNearLimit ? 'text-amber' : 'text-green');

    buffer.writeln(
      '<tr class="total-row">'
      '<td class="fw-bold">${escapeHtml(strings.isBengali ? 'মোট' : 'Total')}</td>'
      '<td class="num fw-bold">${money(budgets.totalBudgetPaisa)}</td>'
      '<td class="num fw-bold">${money(budgets.totalSpentPaisa)}</td>'
      '<td class="num fw-bold $totalRemClass">$totalRemText</td>'
      '<td class="num fw-bold $totalPctClass">$totalPct</td>'
      '</tr>',
    );
    buffer.writeln('</tbody></table>');
    buffer.writeln('</section>');
  }

  static void _writeBalanceSheetGroup(
    StringBuffer buffer, {
    required String title,
    required List<FamilyAccount> accounts,
    required AppStrings strings,
    required String Function(int paisa, {bool showSign}) money,
    bool isLiability = false,
  }) {
    if (accounts.isEmpty) {
      return;
    }
    buffer.writeln('<h3 class="group-title">${escapeHtml(title)}</h3>');
    buffer.writeln('<table><tbody>');
    for (final FamilyAccount acc in accounts) {
      final String ownerLabel;
      if (acc.isJoint) {
        ownerLabel = escapeHtml(strings.jointAccountTag);
      } else {
        final String baseOwner = escapeHtml(acc.ownerDisplayName?.trim() ?? '');
        if (!acc.ownerIsActive) {
          ownerLabel = baseOwner.isEmpty
              ? escapeHtml(strings.formerMemberTag)
              : '$baseOwner ${escapeHtml(strings.formerMemberTag)}';
        } else {
          ownerLabel = baseOwner;
        }
      }
      buffer.writeln(
        '<tr>'
        '<td>${escapeHtml(acc.name)}${ownerLabel.isNotEmpty ? ' <span class="muted">($ownerLabel)</span>' : ''}</td>'
        '<td class="num fw-bold ${isLiability && acc.balancePaisa > 0 ? 'text-red' : ''}">${money(acc.balancePaisa)}</td>'
        '</tr>',
      );
    }
    buffer.writeln('</tbody></table>');
  }

  static String _formatDate(
    DateTime date,
    AppStrings strings,
    AppLocale locale,
  ) {
    final String day = PaisaFormatter.toLocalizedDigits(
      date.day.toString(),
      locale,
    );
    final String year = PaisaFormatter.toLocalizedDigits(
      date.year.toString(),
      locale,
    );
    return '$day ${strings.monthName(date.month)} $year';
  }

  static String _formatNetWorthDelta({
    required String vsLabel,
    required int deltaPaisa,
    required int prevNetWorthPaisa,
    required String currencySymbol,
    required AppLocale locale,
    required AppStrings strings,
  }) {
    final String absDelta = PaisaFormatter.format(
      deltaPaisa,
      symbol: currencySymbol,
      locale: locale,
      showSign: true,
    );
    if (prevNetWorthPaisa > 0) {
      final double pct = (deltaPaisa.abs() * 100.0) / prevNetWorthPaisa;
      final String pctStr = pct.isFinite && !pct.isNaN
          ? PaisaFormatter.toLocalizedDigits(pct.toStringAsFixed(1), locale)
          : PaisaFormatter.toLocalizedDigits('0.0', locale);
      final String arrow = deltaPaisa > 0 ? '↑' : (deltaPaisa < 0 ? '↓' : '•');
      return '$arrow $pctStr% ($absDelta) $vsLabel';
    }
    return '$absDelta $vsLabel';
  }

  static String _buildCss({
    required String bengaliRegularBase64,
    required String bengaliBoldBase64,
    required String interRegularBase64,
    required String interBoldBase64,
  }) =>
      '''
@font-face {
  font-family: 'NotoSansBengali';
  src: url(data:font/ttf;base64,$bengaliRegularBase64) format('truetype');
  font-weight: 400;
  font-style: normal;
}
@font-face {
  font-family: 'NotoSansBengali';
  src: url(data:font/ttf;base64,$bengaliBoldBase64) format('truetype');
  font-weight: 700;
  font-style: normal;
}
@font-face {
  font-family: 'Inter';
  src: url(data:font/ttf;base64,$interRegularBase64) format('truetype');
  font-weight: 400;
  font-style: normal;
}
@font-face {
  font-family: 'Inter';
  src: url(data:font/ttf;base64,$interBoldBase64) format('truetype');
  font-weight: 700;
  font-style: normal;
}
@page {
  size: A4;
  margin: 14mm;
}
* {
  box-sizing: border-box;
}
body {
  margin: 0;
  padding: 0;
  font-family: 'NotoSansBengali', 'Inter', sans-serif;
  font-size: 12px;
  line-height: 1.5;
  color: #1F2933;
  background: #FFFFFF;
}
.letterhead {
  display: flex;
  justify-content: space-between;
  align-items: flex-end;
  border-bottom: 3px double #0B6E5F;
  padding-bottom: 10px;
  margin-bottom: 14px;
  break-inside: avoid;
  page-break-inside: avoid;
}
.brand-kicker {
  font-size: 10px;
  letter-spacing: 1.2px;
  color: #0B6E5F;
  font-weight: 700;
}
.family-title {
  margin: 2px 0 0 0;
  font-size: 24px;
  font-weight: 700;
}
.header-meta {
  text-align: right;
  color: #52606D;
  font-size: 11px;
  line-height: 1.5;
}
.summary {
  display: flex;
  border: 1px solid #D9E2EC;
  margin-bottom: 6px;
}
.summary > div {
  flex: 1;
  padding: 9px 11px;
  border-right: 1px solid #D9E2EC;
}
.summary > div:last-child {
  border-right: none;
}
.summary small {
  display: block;
  color: #52606D;
  font-size: 10px;
}
.summary b {
  display: block;
  font-size: 15px;
  font-weight: 700;
}
.summary .sub {
  display: block;
  font-size: 9.5px;
  color: #0B6E5F;
}
.section {
  break-inside: avoid;
  page-break-inside: avoid;
  margin-bottom: 4px;
}
.section-title {
  margin: 16px 0 6px 0;
  font-size: 12.5px;
  font-weight: 700;
  color: #0B6E5F;
  letter-spacing: 0.3px;
  border-bottom: 1px solid #0B6E5F;
  padding-bottom: 3px;
}
.group-title {
  margin: 10px 0 4px 0;
  font-size: 12px;
  font-weight: 700;
  color: #0B6E5F;
}
table {
  width: 100%;
  border-collapse: collapse;
  font-size: 11.5px;
}
th, td {
  padding: 5px 6px;
  border-bottom: 1px solid #E4E7EB;
  text-align: left;
  vertical-align: top;
}
th {
  color: #52606D;
  font-weight: 700;
  font-size: 10px;
  background: #F5F7FA;
}
tr {
  break-inside: avoid;
  page-break-inside: avoid;
}
.num {
  text-align: right;
  white-space: nowrap;
}
.fw-bold {
  font-weight: 700;
}
.text-green {
  color: #18794E;
}
.text-red {
  color: #C0392B;
}
.text-indigo {
  color: #0B6E5F;
}
.text-amber {
  color: #B7791F;
}
.total-row td {
  font-weight: 700;
  border-top: 1.5px solid #52606D;
  border-bottom: none;
  background: #F5F7FA;
}
.muted {
  color: #52606D;
  font-size: 10.5px;
}
.empty-note {
  margin: 4px 0;
  color: #52606D;
  font-size: 11.5px;
}
.footnote {
  margin: 8px 0 0 0;
  font-size: 10px;
  color: #52606D;
}
.verify-badge {
  margin-top: 12px;
  padding: 8px 12px;
  font-weight: 700;
  font-size: 11.5px;
  text-align: center;
}
.verify-ok {
  background: #F0FDF4;
  color: #166534;
  border: 1px solid #86EFAC;
}
.verify-warn {
  background: #FEF2F2;
  color: #991B1B;
  border: 1px solid #FCA5A5;
}
.signatures {
  display: flex;
  justify-content: space-between;
  margin-top: 46px;
  break-inside: avoid;
  page-break-inside: avoid;
}
.signatures div {
  width: 200px;
  border-top: 1px solid #52606D;
  padding-top: 4px;
  font-size: 10px;
  color: #52606D;
  text-align: center;
}
.doc-footer {
  margin-top: 18px;
  border-top: 1px solid #E4E7EB;
  padding-top: 6px;
  font-size: 9.5px;
  color: #9AA5B1;
}
''';
}
