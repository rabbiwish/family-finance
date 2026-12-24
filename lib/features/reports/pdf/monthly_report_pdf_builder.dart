import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:printing/printing.dart';

import '../../../core/l10n/app_strings.dart';
import '../../../core/models/accounting_models.dart';
import '../../../core/money/paisa_formatter.dart';
import '../../../core/pdf/formal_pdf_document.dart';
import '../../planning/planning_models.dart';
import '../report_period.dart';

/// Builds self-contained offline Bengali/English A4 HTML reports with embedded
/// base64 TTF fonts (`NotoSansBengali` & `Inter`) and converts them to PDF bytes
/// using Android WebView/HarfBuzz shaping (`Printing.convertHtml`).
class MonthlyReportPdfBuilder {
  const MonthlyReportPdfBuilder._();

  /// Escapes HTML special characters in user-entered strings.
  static String escapeHtml(String input) => FormalPdfDocument.escape(input);

  /// Generates a complete A4 HTML document containing embedded `@font-face`
  /// definitions, in the shared formal statement design.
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
        ? (strings.isBengali ? 'লকড' : 'Locked')
        : (strings.isBengali ? 'চলমান' : 'Open');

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

    final List<FamilyAccount> receivables = report.balanceSheetAccounts
        .where((FamilyAccount a) => a.subtype == AccountSubtype.receivable)
        .toList();

    final List<FamilyAccount> metalsAndLand = report.balanceSheetAccounts
        .where(
          (FamilyAccount a) =>
              a.accountType == AccountType.asset &&
              (a.subtype == AccountSubtype.preciousMetal ||
                  a.subtype == AccountSubtype.landProperty),
        )
        .toList();

    // Every other asset, so a kind of account added later is still listed.
    final List<FamilyAccount> savingsAndFixed = report.balanceSheetAccounts
        .where(
          (FamilyAccount a) =>
              a.accountType == AccountType.asset &&
              !liquidAssets.contains(a) &&
              !receivables.contains(a) &&
              !metalsAndLand.contains(a),
        )
        .toList();

    final List<FamilyAccount> liabilities = report.balanceSheetAccounts
        .where((FamilyAccount a) => a.accountType == AccountType.liability)
        .toList();

    final bool bn = strings.isBengali;
    final StringBuffer body = StringBuffer();

    // 1. Income
    body.write(
      FormalPdfDocument.section(
        bn ? '১. আয়ের উৎসসমূহ' : '1. Income Sources',
        sortedIncome.isEmpty
            ? FormalPdfDocument.emptyNote(
                period == ReportPeriod.month
                    ? (bn
                          ? 'এই মাসে কোনো আয় রেকর্ড করা হয়নি'
                          : 'No income recorded this month')
                    : period.noIncome(strings),
              )
            : FormalPdfDocument.table(
                <String>[
                  bn ? 'উৎস' : 'Source',
                  bn ? '>টাকা' : '>Amount',
                  bn ? '>অংশ' : '>Share',
                ],
                <String>[
                  for (final CategoryAmount item in sortedIncome)
                    FormalPdfDocument.row(<FormalCell>[
                      FormalCell(escapeHtml(item.name)),
                      FormalCell(money(item.amountPaisa), css: 'num'),
                      FormalCell(
                        formatShare(item.amountPaisa, report.monthIncomePaisa),
                        css: 'num',
                      ),
                    ]),
                  FormalPdfDocument.totalRow(<FormalCell>[
                    FormalCell(bn ? 'মোট আয়' : 'Total income'),
                    FormalCell(money(report.monthIncomePaisa), css: 'num'),
                    FormalCell(
                      formatShare(
                        report.monthIncomePaisa,
                        report.monthIncomePaisa,
                      ),
                      css: 'num',
                    ),
                  ]),
                ],
              ),
      ),
    );

    // 2. Spending, with the budget beside it when one is set
    body.write(
      _spendingSection(
        report,
        expenses: sortedExpenses,
        budgets: budgets != null && budgets.totalBudgetPaisa > 0
            ? budgets
            : null,
        strings: strings,
        noExpenses: period.noExpenses(strings),
        money: money,
        formatShare: formatShare,
      ),
    );

    // 3. Members
    body.write(
      FormalPdfDocument.section(
        '${bn ? '৩' : '3'}. ${strings.memberSummaryTitle}',
        report.memberSummary.isEmpty
            ? FormalPdfDocument.emptyNote(
                bn ? 'সদস্যদের কোনো লেনদেন নেই' : 'No member activity recorded',
              )
            : FormalPdfDocument.table(
                    <String>[
                      bn ? 'সদস্য' : 'Member',
                      bn ? '>আয়' : '>Income',
                      bn ? '>খরচ' : '>Expense',
                      bn ? '>পরিবারে দিয়েছেন' : '>Sent to family',
                      bn ? '>পরিবার থেকে পেয়েছেন' : '>Received from family',
                    ],
                    <String>[
                      for (final MemberActivitySummary m
                          in report.memberSummary)
                        FormalPdfDocument.row(<FormalCell>[
                          FormalCell(
                            m.isActive
                                ? escapeHtml(m.displayName)
                                : '${escapeHtml(m.displayName)} <span class="muted">${escapeHtml(strings.formerMemberTag)}</span>',
                          ),
                          FormalCell(money(m.incomePaisa), css: 'num'),
                          FormalCell(money(m.expensePaisa), css: 'num'),
                          FormalCell(
                            money(m.internalTransferSentPaisa),
                            css: 'num',
                          ),
                          FormalCell(
                            money(m.internalTransferReceivedPaisa),
                            css: 'num',
                          ),
                        ]),
                    ],
                  ) +
                  FormalPdfDocument.emptyNote(
                    bn
                        ? 'অভ্যন্তরীণ ট্রান্সফার (নিজেদের মধ্যে টাকা দেওয়া-নেওয়া) পরিবারের মোট আয় বা খরচে যোগ করা হয় না।'
                        : 'Internal transfers between members are not counted in family income or expense.',
                  ),
      ),
    );

    // 4. Assets and debts
    final List<String> balanceRows = <String>[
      ..._balanceGroup(
        title: strings.liquidMoneyGroup,
        accounts: liquidAssets,
        strings: strings,
        money: money,
      ),
      ..._balanceGroup(
        title: strings.savingsAndFixedGroup,
        accounts: savingsAndFixed,
        strings: strings,
        money: money,
      ),
      ..._balanceGroup(
        title: bn ? 'সোনা-রুপা ও জমি' : 'Gold, silver & land',
        accounts: metalsAndLand,
        strings: strings,
        money: money,
      ),
      ..._balanceGroup(
        title: bn ? 'ধার দেওয়া (পাওনা)' : 'Lent out (receivable)',
        accounts: receivables,
        strings: strings,
        money: money,
      ),
      ..._balanceGroup(
        title: strings.loansAndDebtGroup,
        accounts: liabilities,
        strings: strings,
        money: money,
        isLiability: true,
      ),
      FormalPdfDocument.totalRow(<FormalCell>[
        FormalCell(escapeHtml(strings.netWorthLabel)),
        FormalCell(money(report.endNetWorthPaisa), css: 'num'),
      ]),
    ];
    final String assetsText = money(report.endTotalAssetsPaisa);
    final String liabText = money(report.endTotalLiabilitiesPaisa);
    final String equityText = money(report.endTotalEquityPaisa);
    final String sign = report.isBalanced ? '=' : '≠';
    final String equation = bn
        ? 'সম্পদ $assetsText $sign দায় $liabText + নিজস্ব মূলধন $equityText'
        : 'Assets $assetsText $sign Liabilities $liabText + Equity $equityText';
    final String verdict = report.isBalanced
        ? (bn ? '✓ হিসাব মিলেছে' : '✓ Balanced')
        : escapeHtml(strings.unbalancedBadge);
    body.write(
      FormalPdfDocument.section(
        bn ? '৪. সম্পদ ও দায়' : '4. Assets & Liabilities',
        '${FormalPdfDocument.table(<String>[bn ? 'অ্যাকাউন্ট' : 'Account', bn ? '>টাকা' : '>Amount'], balanceRows)}'
        '<p class="ff-check ${report.isBalanced ? 'good' : 'bad'}">$verdict: $equation</p>\n',
      ),
    );

    return FormalPdfDocument.build(
      locale: locale,
      documentTitle: '$familyName - $monthTitle',
      heading: familyName,
      subheading: period.reportTitle(strings),
      headingRight: monthTitle,
      infoLeft: <FormalInfo>[
        FormalInfo(bn ? 'সময়কাল' : 'Period', escapeHtml(monthTitle)),
        FormalInfo(
          bn ? 'তৈরির তারিখ' : 'Generated',
          escapeHtml(generatedDateLabel),
        ),
        FormalInfo(bn ? 'অবস্থা' : 'Status', escapeHtml(statusLabel)),
      ],
      infoRight: <FormalInfo>[
        FormalInfo(period.incomeLabel(strings), money(report.monthIncomePaisa)),
        FormalInfo(
          period.expenseLabel(strings),
          money(report.monthExpensePaisa),
        ),
        FormalInfo(
          strings.monthlySurplus,
          money(report.monthSurplusPaisa, showSign: true),
          css: report.monthSurplusPaisa >= 0 ? 'good' : 'bad',
        ),
        FormalInfo(
          strings.netWorthLabel,
          money(report.endNetWorthPaisa),
          note: escapeHtml(netWorthDeltaText),
        ),
      ],
      body: body.toString(),
      footer: '$familyName · $monthTitle',
      fonts: FormalPdfFonts(
        bengaliRegular: bengaliRegularBase64,
        bengaliBold: bengaliBoldBase64,
        interRegular: interRegularBase64,
        interBold: interBoldBase64,
      ),
    );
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
    final FormalPdfFonts fonts = await FormalPdfFonts.load();

    return buildHtml(
      report,
      familyName: familyName,
      currencySymbol: currencySymbol,
      locale: locale,
      bengaliRegularBase64: fonts.bengaliRegular,
      bengaliBoldBase64: fonts.bengaliBold,
      interRegularBase64: fonts.interRegular,
      interBoldBase64: fonts.interBold,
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

  static String _spendingSection(
    MonthlyReportData report, {
    required List<CategoryAmount> expenses,
    required MonthlyBudgetsOverview? budgets,
    required AppStrings strings,
    required String noExpenses,
    required String Function(int paisa, {bool showSign}) money,
    required String Function(int partPaisa, int totalPaisa) formatShare,
  }) {
    final bool bn = strings.isBengali;
    final Map<String, MonthlyBudgetCategory> budgetById =
        <String, MonthlyBudgetCategory>{
          for (final MonthlyBudgetCategory c
              in budgets?.categories ?? const <MonthlyBudgetCategory>[])
            if (c.hasBudget) c.accountId: c,
        };
    // Budgeted categories nothing was spent on still belong in the table.
    final Set<String> spentIds = expenses
        .map((CategoryAmount c) => c.accountId)
        .toSet();
    final List<CategoryAmount> lines = <CategoryAmount>[
      ...expenses,
      for (final MonthlyBudgetCategory c in budgetById.values)
        if (!spentIds.contains(c.accountId))
          CategoryAmount(
            accountId: c.accountId,
            name: c.name,
            amountPaisa: c.spentPaisa,
          ),
    ];

    final String title = budgets == null
        ? '${bn ? '২' : '2'}. ${strings.whereSpentTitle}'
        : '${bn ? '২' : '2'}. ${strings.whereSpentTitle} ${bn ? 'ও বাজেট' : '& Budget'}';
    if (lines.isEmpty) {
      return FormalPdfDocument.section(
        title,
        FormalPdfDocument.emptyNote(noExpenses),
      );
    }

    List<FormalCell> budgetCells(int spent, int budget) {
      if (budgets == null) return const <FormalCell>[];
      if (budget <= 0) {
        return const <FormalCell>[
          FormalCell('—', css: 'num'),
          FormalCell('—', css: 'num'),
          FormalCell('—', css: 'num'),
        ];
      }
      final int left = budget - spent;
      return <FormalCell>[
        FormalCell(money(budget), css: 'num'),
        FormalCell(formatShare(spent, budget), css: 'num'),
        left == 0
            ? FormalCell(bn ? 'সমান' : 'On budget', css: 'num')
            : left > 0
            ? FormalCell(
                '${money(left)} ${bn ? 'বাকি' : 'left'}',
                css: 'num good',
              )
            : FormalCell(
                '${money(-left)} ${bn ? 'বেশি' : 'over'}',
                css: 'num bad',
              ),
      ];
    }

    final int total = report.monthExpensePaisa;
    return FormalPdfDocument.section(
      title,
      FormalPdfDocument.table(
        <String>[
          strings.categoryLabel,
          bn ? '>খরচ' : '>Spent',
          bn ? '>অংশ' : '>Share',
          if (budgets != null) ...<String>[
            bn ? '>বাজেট' : '>Budget',
            bn ? '>ব্যবহৃত' : '>Used',
            bn ? '>অবস্থা' : '>Status',
          ],
        ],
        <String>[
          for (final CategoryAmount c in lines)
            FormalPdfDocument.row(<FormalCell>[
              FormalCell(escapeHtml(c.name)),
              FormalCell(money(c.amountPaisa), css: 'num strong'),
              FormalCell(formatShare(c.amountPaisa, total), css: 'num'),
              ...budgetCells(
                c.amountPaisa,
                budgetById[c.accountId]?.budgetPaisa ?? 0,
              ),
            ]),
          FormalPdfDocument.totalRow(<FormalCell>[
            FormalCell(bn ? 'মোট খরচ' : 'Total expense'),
            FormalCell(money(total), css: 'num'),
            FormalCell(formatShare(total, total), css: 'num'),
            ...budgetCells(total, budgets?.totalBudgetPaisa ?? 0),
          ]),
        ],
      ),
    );
  }

  static List<String> _balanceGroup({
    required String title,
    required List<FamilyAccount> accounts,
    required AppStrings strings,
    required String Function(int paisa, {bool showSign}) money,
    bool isLiability = false,
  }) {
    if (accounts.isEmpty) return const <String>[];
    // Debts are shown as minus amounts, so the column adds up to net worth.
    FormalCell amount(int paisa) => isLiability && paisa != 0
        ? FormalCell(money(-paisa), css: paisa > 0 ? 'num bad' : 'num')
        : FormalCell(money(paisa), css: 'num');
    return <String>[
      FormalPdfDocument.row(<FormalCell>[
        FormalCell(escapeHtml(title)),
        amount(
          accounts.fold(0, (int sum, FamilyAccount a) => sum + a.balancePaisa),
        ),
      ], css: 'group'),
      for (final FamilyAccount a in accounts)
        FormalPdfDocument.row(<FormalCell>[
          FormalCell('${escapeHtml(a.name)}${_ownerTag(a, strings)}'),
          amount(a.balancePaisa),
        ], css: 'item'),
    ];
  }

  static String _ownerTag(FamilyAccount acc, AppStrings strings) {
    final String owner = acc.isJoint
        ? strings.jointAccountTag
        : <String>[
            acc.ownerDisplayName?.trim() ?? '',
            if (!acc.ownerIsActive) strings.formerMemberTag,
          ].where((String p) => p.isNotEmpty).join(' ');
    return owner.isEmpty
        ? ''
        : ' <span class="muted">· ${escapeHtml(owner)}</span>';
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
}
