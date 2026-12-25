import 'package:fl_chart/fl_chart.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/l10n/app_strings.dart';
import '../../../core/models/accounting_models.dart';
import '../../../core/money/paisa_formatter.dart';
import '../../../core/theme/app_theme.dart';

/// Interactive donut chart card breaking down monthly expenses by category.
class SpendingDonutCard extends StatefulWidget {
  const SpendingDonutCard({
    super.key,
    required this.categories,
    required this.totalExpensePaisa,
    required this.monthLabel,
    required this.currencySymbol,
    required this.locale,
    this.hideAmount = false,
    this.onTap,
  });

  final List<CategoryAmount> categories;
  final int totalExpensePaisa;
  final String monthLabel;
  final String currencySymbol;
  final AppLocale locale;
  final bool hideAmount;
  final VoidCallback? onTap;

  @override
  State<SpendingDonutCard> createState() => _SpendingDonutCardState();
}

class _SpendingDonutCardState extends State<SpendingDonutCard> {
  int? _touchedIndex;

  List<CategoryAmount> _buildSlices(AppStrings strings) {
    final List<CategoryAmount> positive = widget.categories
        .where((CategoryAmount c) => c.amountPaisa > 0)
        .toList()
      ..sort(
        (CategoryAmount a, CategoryAmount b) =>
            b.amountPaisa.compareTo(a.amountPaisa),
      );

    if (positive.length <= 5) {
      return positive;
    }

    final List<CategoryAmount> topFive = positive.take(5).toList();
    final int remainderPaisa = positive
        .skip(5)
        .fold<int>(0, (int sum, CategoryAmount item) => sum + item.amountPaisa);

    if (remainderPaisa <= 0) {
      return topFive;
    }

    return <CategoryAmount>[
      ...topFive,
      CategoryAmount(
        accountId: '_other',
        name: strings.isBengali ? 'অন্যান্য' : 'Other',
        amountPaisa: remainderPaisa,
      ),
    ];
  }

  String _formatPercent(double percent) {
    if (percent.isNaN || !percent.isFinite || percent <= 0) {
      return '${PaisaFormatter.toLocalizedDigits('0', widget.locale)}%';
    }
    final String raw = (percent - percent.roundToDouble()).abs() < 0.05
        ? percent.round().toString()
        : percent.toStringAsFixed(1);
    return '${PaisaFormatter.toLocalizedDigits(raw, widget.locale)}%';
  }

  @override
  Widget build(BuildContext context) {
    final AppStrings strings = AppStrings.of(widget.locale);
    final TextTheme textTheme = Theme.of(context).textTheme;
    final List<CategoryAmount> slices = _buildSlices(strings);
    final bool isEmpty = widget.totalExpensePaisa <= 0 || slices.isEmpty;
    final int effectiveTotal = widget.totalExpensePaisa > 0
        ? widget.totalExpensePaisa
        : slices.fold<int>(
            0,
            (int sum, CategoryAmount item) => sum + item.amountPaisa,
          );

    if (_touchedIndex != null && _touchedIndex! >= slices.length) {
      _touchedIndex = null;
    }

    return Material(
      color: Colors.transparent,
      child: InkWell(
        key: const Key('open_spending_breakdown_card'),
        borderRadius: BorderRadius.circular(22),
        onTap: widget.onTap,
        child: Container(
      padding: const EdgeInsets.all(20),
      decoration: AppTheme.elevatedCardDecoration(radius: 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  strings.spendingOverview,
                  style: textTheme.titleMedium,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  color: AppColors.indigoStart.withValues(alpha: 0.09),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Text(
                      widget.monthLabel,
                      style: TextStyle(
                        fontSize: AppText.caption,
                        fontWeight: FontWeight.w600,
                        color: AppColors.indigoStart,
                      ),
                    ),
                    if (widget.onTap != null) ...<Widget>[
                      const SizedBox(width: 2),
                      Icon(
                        Icons.chevron_right_rounded,
                        size: 15,
                        color: AppColors.indigoStart,
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          if (isEmpty)
            _EmptyDonutContent(
              zeroText: PaisaFormatter.format(
                0,
                symbol: widget.currencySymbol,
                locale: widget.locale,
                hideAmount: widget.hideAmount,
              ),
              emptyTitle: strings.noExpensesThisMonth,
              emptySubtitle: strings.isBengali
                  ? 'নতুন খরচ যোগ করলে এখানে ক্যাটাগরি অনুপাত দেখা যাবে'
                  : 'Add an expense to see category shares here',
            )
          else
            LayoutBuilder(
              builder: (BuildContext context, BoxConstraints constraints) {
                final Widget donutChart = SizedBox(
                  width: 132,
                  height: 132,
                  child: Stack(
                    alignment: Alignment.center,
                    children: <Widget>[
                      PieChart(
                        PieChartData(
                          sectionsSpace: 2,
                          centerSpaceRadius: 38,
                          startDegreeOffset: -90,
                          pieTouchData: PieTouchData(
                            touchCallback: (
                              FlTouchEvent event,
                              PieTouchResponse? response,
                            ) {
                              if (event is FlTapUpEvent) {
                                final int? idx = response
                                    ?.touchedSection?.touchedSectionIndex;
                                setState(() {
                                  if (idx == null ||
                                      idx < 0 ||
                                      idx >= slices.length) {
                                    _touchedIndex = null;
                                  } else {
                                    _touchedIndex =
                                        _touchedIndex == idx ? null : idx;
                                  }
                                });
                              }
                            },
                          ),
                          sections: List<PieChartSectionData>.generate(
                            slices.length,
                            (int index) {
                              final bool isTouched = _touchedIndex == index;
                              final Color color = AppColors.chartPalette[
                                  index % AppColors.chartPalette.length];
                              return PieChartSectionData(
                                value: slices[index].amountPaisa.toDouble(),
                                color: color,
                                radius: isTouched ? 25 : 20,
                                showTitle: false,
                              );
                            },
                          ),
                        ),
                      ),
                      SizedBox(
                        width: 70,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            Text(
                              strings.isBengali ? 'মোট খরচ' : 'Total',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: AppText.caption,
                                fontWeight: FontWeight.w500,
                                color: AppColors.textSecondary,
                              ),
                            ),
                            const SizedBox(height: 2),
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                PaisaFormatter.format(
                                  widget.totalExpensePaisa,
                                  symbol: widget.currencySymbol,
                                  locale: widget.locale,
                                  hideAmount: widget.hideAmount,
                                ),
                                style: TextStyle(
                                  fontSize: AppText.body,
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.textPrimary,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                );

                final Widget legendList = Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: List<Widget>.generate(
                    slices.length,
                    (int index) {
                      final CategoryAmount item = slices[index];
                      final double pct = PaisaFormatter.safeSharePercent(
                        item.amountPaisa,
                        effectiveTotal,
                      );
                      final Color color = AppColors
                          .chartPalette[index % AppColors.chartPalette.length];
                      final bool isSelected = _touchedIndex == index;

                      return Padding(
                        padding: EdgeInsets.only(
                          bottom: index == slices.length - 1 ? 0 : 2,
                        ),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(10),
                          onTap: () => setState(() {
                            _touchedIndex = isSelected ? null : index;
                          }),
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 160),
                            constraints: const BoxConstraints(minHeight: 44),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 5,
                            ),
                            decoration: BoxDecoration(
                              color: isSelected
                                  ? color.withValues(alpha: 0.10)
                                  : Colors.transparent,
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Row(
                              children: <Widget>[
                                Container(
                                  width: 10,
                                  height: 10,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: color,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    item.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: AppText.label,
                                      fontWeight: isSelected
                                          ? FontWeight.w700
                                          : FontWeight.w500,
                                      color: AppColors.textPrimary,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  _formatPercent(pct),
                                  style: TextStyle(
                                    fontSize: AppText.label,
                                    fontWeight: FontWeight.w700,
                                    color: isSelected
                                        ? color
                                        : AppColors.textSecondary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                );

                if (constraints.maxWidth < 250) {
                  return Column(
                    children: <Widget>[
                      donutChart,
                      const SizedBox(height: 16),
                      legendList,
                    ],
                  );
                }

                return Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: <Widget>[
                    donutChart,
                    const SizedBox(width: 14),
                    Expanded(child: legendList),
                  ],
                );
              },
            ),
        ],
      ),
    ),
      ),
    );
  }
}

class _EmptyDonutContent extends StatelessWidget {
  const _EmptyDonutContent({
    required this.zeroText,
    required this.emptyTitle,
    required this.emptySubtitle,
  });

  final String zeroText;
  final String emptyTitle;
  final String emptySubtitle;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: <Widget>[
        SizedBox(
          width: 124,
          height: 124,
          child: Stack(
            alignment: Alignment.center,
            children: <Widget>[
              PieChart(
                PieChartData(
                  sectionsSpace: 0,
                  centerSpaceRadius: 38,
                  pieTouchData: PieTouchData(enabled: false),
                  sections: <PieChartSectionData>[
                    PieChartSectionData(
                      value: 1,
                      color: AppColors.borderSubtle.withValues(alpha: 0.75),
                      radius: 18,
                      showTitle: false,
                    ),
                  ],
                ),
              ),
              Text(
                zeroText,
                style: TextStyle(
                  fontSize: AppText.title,
                  fontWeight: FontWeight.w700,
                  color: AppColors.textPrimary,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 16),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                emptyTitle,
                style: Theme.of(context).textTheme.labelLarge?.copyWith(
                      color: AppColors.textPrimary,
                    ),
              ),
              const SizedBox(height: 4),
              Text(
                emptySubtitle,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      fontSize: AppText.label,
                    ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
