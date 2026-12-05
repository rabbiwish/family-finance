import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import 'package:printing/printing.dart';

import '../../../core/l10n/app_strings.dart';
import '../../../core/models/accounting_models.dart';
import '../../../core/money/paisa_formatter.dart';
import '../../planning/planning_models.dart';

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
    final String monthTitle = strings.formatMonthYear(report.yearMonth);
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
      final double pct =
          PaisaFormatter.safeSharePercent(partPaisa, totalPaisa);
      final double safePct = pct.isFinite && !pct.isNaN && pct > 0 ? pct : 0.0;
      final String raw = (safePct - safePct.roundToDouble()).abs() < 0.05
          ? safePct.round().toString()
          : safePct.toStringAsFixed(1);
      return '${PaisaFormatter.toLocalizedDigits(raw, locale)}%';
    }

    final int netWorthDelta = report.endNetWorthPaisa - report.prevNetWorthPaisa;
    final String netWorthDeltaText = _formatNetWorthDelta(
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

    final List<FamilyAccount> liabilities = report.balanceSheetAccounts
        .where((FamilyAccount a) => a.accountType == AccountType.liability)
        .toList();

    final String zeroText = money(0);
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
    buffer.writeln(_buildCss(
      bengaliRegularBase64: bengaliRegularBase64,
      bengaliBoldBase64: bengaliBoldBase64,
      interRegularBase64: interRegularBase64,
      interBoldBase64: interBoldBase64,
    ));
    buffer.writeln('</style>');
    buffer.writeln('</head>');
    buffer.writeln('<body>');

    // 1. Report Header
    buffer.writeln('''
<header class="report-header">
  <div class="header-top">
    <div>
      <div class="brand-kicker">${escapeHtml(strings.monthlyReportTitle)}</div>
      <h1 class="family-title">${escapeHtml(familyName)}</h1>
      <div class="header-meta">${escapeHtml(monthTitle)} · ${escapeHtml(strings.isBengali ? 'তৈরির তারিখ' : 'Generated')}: ${escapeHtml(generatedDateLabel)}</div>
    </div>
    <span class="status-badge ${report.isLocked ? 'status-locked' : 'status-open'}">${escapeHtml(statusLabel)}</span>
  </div>
</header>
''');

    // 2. Monthly Summary & Cumulative Standing
    buffer.writeln('''
<section class="card section">
  <h2 class="section-title">${escapeHtml(strings.isBengali ? 'মাসিক ও ক্রমপুঞ্জিত সারসংক্ষেপ' : 'Monthly Summary & Cumulative Standing')}</h2>
  <div class="kpi-grid">
    <div class="kpi-box">
      <div class="kpi-label">${escapeHtml(strings.monthlyIncome)}</div>
      <div class="kpi-value text-green">${money(report.monthIncomePaisa)}</div>
    </div>
    <div class="kpi-box">
      <div class="kpi-label">${escapeHtml(strings.monthlyExpense)}</div>
      <div class="kpi-value text-red">${money(report.monthExpensePaisa)}</div>
    </div>
    <div class="kpi-box">
      <div class="kpi-label">${escapeHtml(strings.monthlySurplus)}</div>
      <div class="kpi-value ${report.monthSurplusPaisa >= 0 ? 'text-green' : 'text-red'}">${money(report.monthSurplusPaisa, showSign: true)}</div>
    </div>
    <div class="kpi-box">
      <div class="kpi-label">${escapeHtml(strings.totalAssetsLabel)}</div>
      <div class="kpi-value">${money(report.endTotalAssetsPaisa)}</div>
    </div>
    <div class="kpi-box">
      <div class="kpi-label">${escapeHtml(strings.totalLiabilitiesLabel)}</div>
      <div class="kpi-value text-red">${money(report.endTotalLiabilitiesPaisa)}</div>
    </div>
    <div class="kpi-box kpi-highlight">
      <div class="kpi-label">${escapeHtml(strings.netWorthLabel)}</div>
      <div class="kpi-value text-indigo">${money(report.endNetWorthPaisa)}</div>
      <div class="kpi-sub">${escapeHtml(netWorthDeltaText)}</div>
    </div>
  </div>
</section>
''');

    // 2B. Budget vs. Actual (when monthly budgets are configured)
    if (budgets != null && budgets.totalBudgetPaisa > 0) {
      _writeBudgetVsActualSection(
        buffer,
        budgets: budgets,
        strings: strings,
        money: money,
        formatShare: formatShare,
      );
    }

    // 3. Income Breakdown by Category
    buffer.writeln('<section class="card section">');
    buffer.writeln(
      '<h2 class="section-title">${escapeHtml(strings.isBengali ? 'আয়ের উৎসসমূহ' : 'Income Sources')}</h2>',
    );
    if (sortedIncome.isEmpty) {
      buffer.writeln(
        '<p class="empty-note">${escapeHtml(strings.isBengali ? 'এই মাসে কোনো আয় রেকর্ড করা হয়নি' : 'No income recorded this month')}</p>',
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
          '<td class="num text-green fw-bold">${money(item.amountPaisa)}</td></tr>',
        );
      }
      buffer.writeln('</tbody></table>');
    }
    buffer.writeln('</section>');

    // 4. Spent Expense Categories ("কোথায় খরচ হলো")
    buffer.writeln('<section class="card section">');
    buffer.writeln(
      '<h2 class="section-title">${escapeHtml(strings.whereSpentTitle)}</h2>',
    );
    if (sortedExpenses.isEmpty) {
      buffer.writeln(
        '<p class="empty-note">${escapeHtml(strings.noExpensesThisMonth)}</p>',
      );
    } else {
      for (final CategoryAmount item in sortedExpenses) {
        final double rawPct = PaisaFormatter.safeSharePercent(
          item.amountPaisa,
          report.monthExpensePaisa,
        );
        final double clampedPct =
            rawPct.isFinite && !rawPct.isNaN ? rawPct.clamp(0.0, 100.0) : 0.0;
        final String shareLabel =
            formatShare(item.amountPaisa, report.monthExpensePaisa);

        buffer.writeln('''
<div class="bar-row">
  <div class="bar-head">
    <span class="bar-name">${escapeHtml(item.name)}</span>
    <span class="bar-meta">${money(item.amountPaisa)} · ${escapeHtml(shareLabel)}</span>
  </div>
  <div class="bar-track"><div class="bar-fill" style="width: ${clampedPct.toStringAsFixed(1)}%"></div></div>
</div>
''');
      }
    }
    buffer.writeln('</section>');

    // 5. Zero-Spend Expense Categories ("কোথায় খরচ হলো না")
    buffer.writeln('<section class="card section">');
    buffer.writeln(
      '<h2 class="section-title">${escapeHtml(strings.isBengali ? 'কোথায় খরচ হলো না ($zeroText)' : 'Zero-Spend Categories ($zeroText)')}</h2>',
    );
    if (report.unspentExpenseCategories.isEmpty) {
      buffer.writeln(
        '<p class="empty-note">${escapeHtml(strings.allCategoriesSpent)}</p>',
      );
    } else {
      buffer.writeln('<div class="pill-wrap">');
      for (final UnspentCategory item in report.unspentExpenseCategories) {
        buffer.writeln(
          '<span class="zero-pill">${escapeHtml(item.name)} · <strong>$zeroText</strong></span>',
        );
      }
      buffer.writeln('</div>');
    }
    buffer.writeln('</section>');

    // 6A. Member-wise Activity Summary
    buffer.writeln('<section class="card section">');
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
    buffer.writeln('<section class="card section">');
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

    buffer.writeln('</body>');
    buffer.writeln('</html>');
    return buffer.toString();
  }

  /// Loads the 4 bundled TTF font assets (cached after first load), builds the
  /// offline HTML document, and renders A4 PDF bytes via [Printing.convertHtml].
  static Future<Uint8List> generatePdfBytes(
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

    final String html = buildHtml(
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

    // Using Printing.convertHtml intentionally: Android WebView/HarfBuzz
    // shapes Bengali conjuncts (যুক্তাক্ষর & ি/ে/ৈ) accurately 100% offline.
    // ignore: deprecated_member_use
    return Printing.convertHtml(
      format: PdfPageFormat.a4,
      html: html,
    );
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
    final Uint8List bytes =
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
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

    buffer.writeln('<section class="card section">');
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
    final String day =
        PaisaFormatter.toLocalizedDigits(date.day.toString(), locale);
    final String year =
        PaisaFormatter.toLocalizedDigits(date.year.toString(), locale);
    return '$day ${strings.monthName(date.month)} $year';
  }

  static String _formatNetWorthDelta({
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
      return '$arrow $pctStr% ($absDelta) ${strings.vsLastMonth}';
    }
    return '$absDelta ${strings.vsLastMonth}';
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
  color: #111827;
  background: #ffffff;
}
.report-header {
  background: linear-gradient(135deg, #4F5DF5 0%, #6366F1 100%);
  color: #ffffff;
  border-radius: 14px;
  padding: 16px 18px;
  margin-bottom: 14px;
  break-inside: avoid;
  page-break-inside: avoid;
}
.header-top {
  display: flex;
  justify-content: space-between;
  align-items: flex-start;
  gap: 12px;
}
.brand-kicker {
  font-size: 11px;
  opacity: 0.88;
  font-weight: 700;
  letter-spacing: 0.3px;
}
.family-title {
  margin: 2px 0 4px 0;
  font-size: 20px;
  font-weight: 700;
}
.header-meta {
  font-size: 11.5px;
  opacity: 0.92;
}
.status-badge {
  display: inline-block;
  padding: 4px 10px;
  border-radius: 999px;
  font-size: 11px;
  font-weight: 700;
  white-space: nowrap;
}
.status-locked {
  background: #FEF3C7;
  color: #92400E;
}
.status-open {
  background: #DCFCE7;
  color: #166534;
}
.card {
  border: 1px solid #E5E7EB;
  border-radius: 12px;
  padding: 12px 14px;
  margin-bottom: 12px;
  background: #FFFFFF;
}
.section {
  break-inside: avoid;
  page-break-inside: avoid;
}
.section-title {
  margin: 0 0 10px 0;
  font-size: 14px;
  font-weight: 700;
  color: #141B2D;
  border-bottom: 1px solid #EEF1FA;
  padding-bottom: 6px;
}
.group-title {
  margin: 10px 0 4px 0;
  font-size: 12px;
  font-weight: 700;
  color: #4F5DF5;
}
.kpi-grid {
  display: grid;
  grid-template-columns: repeat(3, 1fr);
  gap: 8px;
}
.kpi-box {
  background: #F6F7FB;
  border: 1px solid #E5E7EB;
  border-radius: 10px;
  padding: 8px 10px;
}
.kpi-highlight {
  background: #EEF1FA;
  border-color: #C7D2FE;
}
.kpi-label {
  font-size: 10.5px;
  color: #6B7280;
}
.kpi-value {
  font-size: 14px;
  font-weight: 700;
  margin-top: 2px;
}
.kpi-sub {
  font-size: 10px;
  color: #4F5DF5;
  margin-top: 2px;
}
table {
  width: 100%;
  border-collapse: collapse;
  font-size: 11.5px;
}
th, td {
  padding: 6px 6px;
  border-bottom: 1px solid #F3F4F6;
  text-align: left;
  vertical-align: top;
}
th {
  color: #6B7280;
  font-weight: 700;
  font-size: 10.5px;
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
  color: #16A34A;
}
.text-red {
  color: #EF4444;
}
.text-indigo {
  color: #4F5DF5;
}
.text-amber {
  color: #D97706;
}
.total-row td {
  border-top: 1.5px solid #CBD5E1;
  border-bottom: none;
  background: #F8FAFC;
}
.muted {
  color: #6B7280;
  font-size: 10.5px;
}
.bar-row {
  margin-bottom: 8px;
  break-inside: avoid;
  page-break-inside: avoid;
}
.bar-head {
  display: flex;
  justify-content: space-between;
  font-size: 11.5px;
  margin-bottom: 3px;
}
.bar-name {
  font-weight: 700;
}
.bar-meta {
  color: #374151;
}
.bar-track {
  height: 7px;
  border-radius: 999px;
  background: #EEF1FA;
  overflow: hidden;
}
.bar-fill {
  height: 100%;
  background: linear-gradient(90deg, #4F5DF5 0%, #6366F1 100%);
  border-radius: 999px;
}
.pill-wrap {
  display: flex;
  flex-wrap: wrap;
  gap: 6px;
}
.zero-pill {
  display: inline-block;
  padding: 4px 10px;
  border-radius: 999px;
  background: #F6F7FB;
  border: 1px solid #E5E7EB;
  font-size: 11px;
  color: #374151;
}
.empty-note {
  margin: 4px 0;
  color: #6B7280;
  font-size: 11.5px;
}
.footnote {
  margin: 8px 0 0 0;
  font-size: 10.5px;
  color: #6B7280;
}
.verify-badge {
  margin-top: 12px;
  padding: 9px 12px;
  border-radius: 10px;
  font-weight: 700;
  font-size: 11.5px;
  text-align: center;
}
.verify-ok {
  background: #DCFCE7;
  color: #166534;
  border: 1px solid #86EFAC;
}
.verify-warn {
  background: #FEE2E2;
  color: #991B1B;
  border: 1px solid #FCA5A5;
}
''';
}
