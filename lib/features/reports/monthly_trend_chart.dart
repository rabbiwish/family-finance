import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/l10n/app_strings.dart';
import 'report_period.dart';
import '../../core/models/accounting_models.dart';
import '../../core/money/paisa_formatter.dart';
import '../../core/theme/app_theme.dart';

enum _TrendMode { cashflow, netWorth }

/// Interactive 6-month smooth spline chart switching between Income vs Expense
/// and cumulative Net Worth, with safe handling for all-zero flatline months.
class MonthlyTrendChart extends StatefulWidget {
  const MonthlyTrendChart({
    super.key,
    required this.trendPoints,
    required this.currencySymbol,
    required this.locale,
    this.hideAmount = false,
    this.period = ReportPeriod.month,
  });

  /// Length of each trend bucket (labels and title follow it).
  final ReportPeriod period;
  final List<MonthlyTrendPoint> trendPoints;
  final String currencySymbol;
  final AppLocale locale;
  final bool hideAmount;

  @override
  State<MonthlyTrendChart> createState() => _MonthlyTrendChartState();
}

class _MonthlyTrendChartState extends State<MonthlyTrendChart> {
  _TrendMode _mode = _TrendMode.cashflow;

  ({double minY, double maxY, double interval}) _computeBounds(
    List<MonthlyTrendPoint> points,
  ) {
    double minRaw = double.infinity;
    double maxRaw = double.negativeInfinity;

    for (final MonthlyTrendPoint point in points) {
      if (_mode == _TrendMode.cashflow) {
        final double inc = point.incomePaisa / 100.0;
        final double exp = point.expensePaisa / 100.0;
        minRaw = math.min(minRaw, math.min(inc, exp));
        maxRaw = math.max(maxRaw, math.max(inc, exp));
      } else {
        final double nw = point.netWorthPaisa / 100.0;
        minRaw = math.min(minRaw, nw);
        maxRaw = math.max(maxRaw, nw);
      }
    }

    if (!minRaw.isFinite || !maxRaw.isFinite) {
      return (minY: 0.0, maxY: 1000.0, interval: 250.0);
    }

    if (maxRaw == minRaw) {
      if (maxRaw == 0.0) {
        return (minY: 0.0, maxY: 1000.0, interval: 250.0);
      }
      if (maxRaw > 0.0) {
        final double top = maxRaw * 1.25;
        return (minY: 0.0, maxY: top, interval: math.max(1.0, top / 4.0));
      }
      final double bottom = minRaw * 1.25;
      return (
        minY: bottom,
        maxY: 0.0,
        interval: math.max(1.0, (0.0 - bottom) / 4.0),
      );
    }

    final double span = maxRaw - minRaw;
    final double bottom = minRaw >= 0 ? 0.0 : minRaw - (span * 0.15);
    final double top = maxRaw <= 0 ? 0.0 : maxRaw + (span * 0.15);
    final double safeTop = top <= bottom ? bottom + 100.0 : top;
    final double interval = math.max(1.0, (safeTop - bottom) / 4.0);
    return (minY: bottom, maxY: safeTop, interval: interval);
  }

  String _shortMonthLabel(String yearMonth, AppStrings strings) {
    final List<String> parts = yearMonth.split('-');
    if (parts.length != 2) {
      return yearMonth;
    }
    final int? month = int.tryParse(parts[1]);
    if (month == null || month < 1 || month > 12) {
      return yearMonth;
    }
    final String full = strings.monthName(month);
    if (strings.isBengali) {
      return full.length <= 4 ? full : full.substring(0, 4);
    }
    return full.length <= 3 ? full : full.substring(0, 3);
  }

  String _formatAxisTaka(double taka, AppStrings strings) {
    if (widget.hideAmount) {
      return '•••';
    }
    final double absVal = taka.abs();
    final String sign = taka < 0 ? '-' : '';
    String compact;
    if (absVal >= 10000000) {
      final double cr = absVal / 10000000.0;
      final String unit = strings.isBengali ? ' কোটি' : 'Cr';
      compact = '${cr.toStringAsFixed(cr >= 10 ? 0 : 1)}$unit';
    } else if (absVal >= 100000) {
      final double lakh = absVal / 100000.0;
      final String unit = strings.isBengali ? ' লাখ' : 'L';
      compact = '${lakh.toStringAsFixed(lakh >= 10 ? 0 : 1)}$unit';
    } else if (absVal >= 1000) {
      final double k = absVal / 1000.0;
      compact = '${k.toStringAsFixed(0)}${strings.isBengali ? ' হাজার' : 'k'}';
    } else {
      compact = absVal.round().toString();
    }
    return '$sign${PaisaFormatter.toLocalizedDigits(compact, widget.locale)}';
  }

  List<LineChartBarData> _buildLines(List<MonthlyTrendPoint> points) {
    if (_mode == _TrendMode.cashflow) {
      final List<FlSpot> incomeSpots = List<FlSpot>.generate(
        points.length,
        (int i) => FlSpot(i.toDouble(), points[i].incomePaisa / 100.0),
      );
      final List<FlSpot> expenseSpots = List<FlSpot>.generate(
        points.length,
        (int i) => FlSpot(i.toDouble(), points[i].expensePaisa / 100.0),
      );

      return <LineChartBarData>[
        LineChartBarData(
          spots: incomeSpots,
          isCurved: true,
          curveSmoothness: 0.32,
          preventCurveOverShooting: true,
          color: AppColors.incomeBright,
          barWidth: 3,
          isStrokeCapRound: true,
          dotData: FlDotData(
            show: true,
            getDotPainter: (FlSpot spot, double _, LineChartBarData _, int _) =>
                FlDotCirclePainter(
                  radius: 3.2,
                  color: AppColors.incomeBright,
                  strokeWidth: 1.5,
                  strokeColor: Colors.white,
                ),
          ),
          belowBarData: BarAreaData(
            show: true,
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: <Color>[
                AppColors.incomeBright.withValues(alpha: 0.16),
                AppColors.incomeBright.withValues(alpha: 0.0),
              ],
            ),
          ),
        ),
        LineChartBarData(
          spots: expenseSpots,
          isCurved: true,
          curveSmoothness: 0.32,
          preventCurveOverShooting: true,
          color: AppColors.expenseBright,
          barWidth: 3,
          isStrokeCapRound: true,
          dotData: FlDotData(
            show: true,
            getDotPainter: (FlSpot spot, double _, LineChartBarData _, int _) =>
                FlDotCirclePainter(
                  radius: 3.2,
                  color: AppColors.expenseBright,
                  strokeWidth: 1.5,
                  strokeColor: Colors.white,
                ),
          ),
          belowBarData: BarAreaData(
            show: true,
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: <Color>[
                AppColors.expenseBright.withValues(alpha: 0.14),
                AppColors.expenseBright.withValues(alpha: 0.0),
              ],
            ),
          ),
        ),
      ];
    }

    final List<FlSpot> netWorthSpots = List<FlSpot>.generate(
      points.length,
      (int i) => FlSpot(i.toDouble(), points[i].netWorthPaisa / 100.0),
    );

    return <LineChartBarData>[
      LineChartBarData(
        spots: netWorthSpots,
        isCurved: true,
        curveSmoothness: 0.32,
        preventCurveOverShooting: true,
        gradient: LinearGradient(
          colors: <Color>[AppColors.indigoStart, AppColors.indigoEnd],
        ),
        barWidth: 3.5,
        isStrokeCapRound: true,
        dotData: FlDotData(
          show: true,
          getDotPainter: (FlSpot spot, double _, LineChartBarData _, int _) =>
              FlDotCirclePainter(
                radius: 3.5,
                color: AppColors.indigoStart,
                strokeWidth: 1.5,
                strokeColor: Colors.white,
              ),
        ),
        belowBarData: BarAreaData(
          show: true,
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: <Color>[
              AppColors.indigoStart.withValues(alpha: 0.22),
              AppColors.indigoEnd.withValues(alpha: 0.0),
            ],
          ),
        ),
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final AppStrings strings = AppStrings.of(widget.locale);
    final List<MonthlyTrendPoint> points = widget.trendPoints;
    final ({double minY, double maxY, double interval}) bounds = _computeBounds(
      points,
    );

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: AppTheme.elevatedCardDecoration(radius: 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            widget.period.trendTitle(strings),
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: AppColors.surfaceMuted,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: AppColors.borderSubtle),
            ),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: _ModeTabButton(
                    key: const Key('trend_mode_cashflow'),
                    label: strings.isBengali
                        ? 'আয় বনাম খরচ'
                        : 'Income vs Expense',
                    selected: _mode == _TrendMode.cashflow,
                    onTap: () => setState(() => _mode = _TrendMode.cashflow),
                  ),
                ),
                Expanded(
                  child: _ModeTabButton(
                    key: const Key('trend_mode_net_worth'),
                    label: strings.isBengali ? 'নিট সম্পদ' : 'Net Worth',
                    selected: _mode == _TrendMode.netWorth,
                    onTap: () => setState(() => _mode = _TrendMode.netWorth),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 16,
            runSpacing: 6,
            children: _mode == _TrendMode.cashflow
                ? <Widget>[
                    _LegendItem(
                      color: AppColors.incomeBright,
                      label: strings.monthlyIncome,
                    ),
                    _LegendItem(
                      color: AppColors.expenseBright,
                      label: strings.monthlyExpense,
                    ),
                  ]
                : <Widget>[
                    _LegendItem(
                      color: AppColors.indigoStart,
                      label: strings.netWorthLabel,
                    ),
                  ],
          ),
          const SizedBox(height: 16),
          if (points.isEmpty)
            Container(
              height: 180,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: AppColors.surfaceMuted,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Text(
                strings.isBengali
                    ? 'প্রবণতার জন্য পর্যাপ্ত তথ্য নেই'
                    : 'No trend data available yet',
                style: Theme.of(context).textTheme.bodyMedium,
              ),
            )
          else
            SizedBox(
              height: 210,
              child: LineChart(
                LineChartData(
                  minX: 0,
                  maxX: points.length == 1
                      ? 1.0
                      : (points.length - 1).toDouble(),
                  minY: bounds.minY,
                  maxY: bounds.maxY,
                  gridData: FlGridData(
                    show: true,
                    drawVerticalLine: false,
                    horizontalInterval: bounds.interval,
                    getDrawingHorizontalLine: (double _) => FlLine(
                      color: AppColors.borderSubtle.withValues(alpha: 0.7),
                      strokeWidth: 1,
                      dashArray: <int>[4, 4],
                    ),
                  ),
                  borderData: FlBorderData(show: false),
                  titlesData: FlTitlesData(
                    topTitles: const AxisTitles(
                      sideTitles: SideTitles(showTitles: false),
                    ),
                    rightTitles: const AxisTitles(
                      sideTitles: SideTitles(showTitles: false),
                    ),
                    leftTitles: AxisTitles(
                      sideTitles: SideTitles(
                        showTitles: true,
                        reservedSize: 58,
                        interval: bounds.interval,
                        getTitlesWidget: (double value, TitleMeta meta) {
                          return SideTitleWidget(
                            meta: meta,
                            space: 6,
                            child: Text(
                              _formatAxisTaka(value, strings),
                              style: TextStyle(
                                fontSize: AppText.caption,
                                fontWeight: FontWeight.w500,
                                color: AppColors.textSecondary,
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                    bottomTitles: AxisTitles(
                      sideTitles: SideTitles(
                        showTitles: true,
                        reservedSize: 28,
                        interval: 1,
                        getTitlesWidget: (double value, TitleMeta meta) {
                          final int idx = value.round();
                          if ((value - idx).abs() > 0.05 ||
                              idx < 0 ||
                              idx >= points.length) {
                            return const SizedBox.shrink();
                          }
                          return SideTitleWidget(
                            meta: meta,
                            space: 6,
                            child: Text(
                              widget.period == ReportPeriod.month
                                  ? _shortMonthLabel(
                                      points[idx].yearMonth,
                                      strings,
                                    )
                                  : trendBucketShortLabel(
                                      points[idx].yearMonth,
                                      widget.period,
                                      strings,
                                    ),
                              style: TextStyle(
                                fontSize: AppText.caption,
                                fontWeight: FontWeight.w600,
                                color: AppColors.textSecondary,
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                  lineTouchData: LineTouchData(
                    handleBuiltInTouches: true,
                    touchTooltipData: LineTouchTooltipData(
                      getTooltipColor: (_) => AppColors.navyHeader,
                      tooltipBorderRadius: BorderRadius.circular(12),
                      fitInsideHorizontally: true,
                      fitInsideVertically: true,
                      maxContentWidth: 180,
                      getTooltipItems: (List<LineBarSpot> touchedSpots) {
                        return touchedSpots.map((LineBarSpot spot) {
                          final int idx = spot.x.round();
                          final String monthPrefix =
                              idx >= 0 &&
                                  idx < points.length &&
                                  spot.barIndex == 0
                              ? '${strings.formatMonthYear(points[idx].yearMonth)}\n'
                              : '';
                          final int paisa = (spot.y * 100.0).round();
                          final String formatted = PaisaFormatter.format(
                            paisa,
                            symbol: widget.currencySymbol,
                            locale: widget.locale,
                            hideAmount: widget.hideAmount,
                          );
                          final String seriesLabel;
                          if (_mode == _TrendMode.cashflow) {
                            seriesLabel = spot.barIndex == 0
                                ? '${strings.monthlyIncome}: '
                                : '${strings.monthlyExpense}: ';
                          } else {
                            seriesLabel = '';
                          }
                          return LineTooltipItem(
                            '$monthPrefix$seriesLabel$formatted',
                            TextStyle(
                              fontSize: AppText.small,
                              fontWeight: FontWeight.w600,
                              color: _mode == _TrendMode.cashflow
                                  ? (spot.barIndex == 0
                                        ? const Color(0xFF86EFAC)
                                        : const Color(0xFFFCA5A5))
                                  : Colors.white,
                            ),
                          );
                        }).toList();
                      },
                    ),
                  ),
                  lineBarsData: _buildLines(points),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _ModeTabButton extends StatelessWidget {
  const _ModeTabButton({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        constraints: const BoxConstraints(minHeight: 44),
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: selected ? AppColors.brandFill : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: AppText.label,
            fontWeight: FontWeight.w600,
            color: selected ? Colors.white : AppColors.textSecondary,
          ),
        ),
      ),
    );
  }
}

class _LegendItem extends StatelessWidget {
  const _LegendItem({required this.color, required this.label});

  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Container(
          width: 9,
          height: 9,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 6),
        Text(
          label,
          style: TextStyle(
            fontSize: AppText.small,
            fontWeight: FontWeight.w600,
            color: AppColors.textSecondary,
          ),
        ),
      ],
    );
  }
}
