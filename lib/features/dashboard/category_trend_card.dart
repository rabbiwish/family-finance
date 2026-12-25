import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/money/paisa_formatter.dart';
import '../../core/supabase/supabase_client_provider.dart';
import '../../core/theme/app_theme.dart';
import '../onboarding/onboarding_repository.dart';

@immutable
class CategoryTrendPoint {
  const CategoryTrendPoint(this.yearMonth, this.spentPaisa, this.budgetPaisa);

  final String yearMonth;
  final int spentPaisa;
  final int budgetPaisa;
}

/// Facts shown under the chart.
@immutable
class CategoryTrendStats {
  const CategoryTrendStats({
    required this.current,
    required this.average,
    required this.highest,
  });

  factory CategoryTrendStats.of(List<CategoryTrendPoint> points) {
    if (points.isEmpty) {
      return const CategoryTrendStats(current: null, average: 0, highest: null);
    }
    final CategoryTrendPoint current = points.last;
    final List<CategoryTrendPoint> past = points.sublist(0, points.length - 1);
    final List<CategoryTrendPoint> pastWithSpend =
        past.where((CategoryTrendPoint p) => p.spentPaisa > 0).toList();
    final int average = pastWithSpend.isEmpty
        ? 0
        : (pastWithSpend.fold<int>(0, (int s, CategoryTrendPoint p) => s + p.spentPaisa) /
                pastWithSpend.length)
            .round();
    CategoryTrendPoint? highest;
    for (final CategoryTrendPoint p in points) {
      if (p.spentPaisa > 0 && (highest == null || p.spentPaisa > highest.spentPaisa)) {
        highest = p;
      }
    }
    return CategoryTrendStats(current: current, average: average, highest: highest);
  }

  final CategoryTrendPoint? current;

  /// Average of the earlier months that had spending.
  final int average;
  final CategoryTrendPoint? highest;
}

typedef CategoryTrendKey = ({String accountId, String endMonth});

/// Last 12 months for one expense category; null when it cannot be read
/// (offline, demo build).
final categoryTrendProvider =
    FutureProvider.family<List<CategoryTrendPoint>?, CategoryTrendKey>(
  (Ref ref, CategoryTrendKey key) async {
    final SupabaseClient? client = ref.watch(supabaseClientProvider);
    final ActiveFamilyContext? membership =
        await ref.watch(currentMembershipProvider.future);
    if (client == null || membership == null) {
      return null;
    }
    try {
      final dynamic raw = await client.rpc(
        'get_category_trend',
        params: <String, dynamic>{
          'p_family_id': membership.family.id,
          'p_account_id': key.accountId,
          'p_end_month': key.endMonth,
          'p_months': 12,
        },
      );
      if (raw is! List) {
        return null;
      }
      return raw.map((dynamic r) {
        final Map<dynamic, dynamic> m = r as Map<dynamic, dynamic>;
        return CategoryTrendPoint(
          m['year_month'] as String,
          (m['spent_paisa'] as num).toInt(),
          (m['budget_paisa'] as num).toInt(),
        );
      }).toList();
    } catch (_) {
      return null;
    }
  },
);

/// Bar chart of a category's last 12 months with this month vs average,
/// the highest month and the budget line.
class CategoryTrendCard extends ConsumerWidget {
  const CategoryTrendCard({
    super.key,
    required this.accountId,
    required this.endMonth,
    required this.color,
    required this.hideAmount,
  });

  final String accountId;
  final String endMonth;
  final Color color;
  final bool hideAmount;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AppLocale locale = ref.watch(appLocaleProvider);
    final AppStrings s = AppStrings.of(locale);
    final bool bn = s.isBengali;
    final String symbol =
        ref.watch(currentMembershipProvider).value?.family.currencySymbol ?? r'$';
    final List<CategoryTrendPoint>? points = ref
        .watch(categoryTrendProvider((accountId: accountId, endMonth: endMonth)))
        .value;
    if (points == null || points.isEmpty) {
      return const SizedBox.shrink();
    }
    final CategoryTrendStats st = CategoryTrendStats.of(points);
    final int maxSpent =
        points.fold<int>(0, (int m, CategoryTrendPoint p) => math.max(m, p.spentPaisa));
    final int budget = points.last.budgetPaisa;
    final double top = math.max(maxSpent, budget) / 100.0 * 1.15;
    String money(int p) =>
        PaisaFormatter.format(p, symbol: symbol, locale: locale, hideAmount: hideAmount);
    String monthShort(String ym) {
      final int m = int.parse(ym.split('-')[1]);
      final String name = s.monthName(m);
      return bn ? name.substring(0, math.min(3, name.length)) : name.substring(0, 3);
    }

    final CategoryTrendPoint? cur = st.current;
    String vsAverage = '';
    if (cur != null && st.average > 0) {
      final int pct = ((cur.spentPaisa - st.average) * 100 / st.average).round();
      final String n = PaisaFormatter.toLocalizedDigits('${pct.abs()}', locale);
      vsAverage = pct == 0
          ? (bn ? 'গড়ের সমান' : 'same as average')
          : pct > 0
              ? (bn ? 'গড়ের চেয়ে $n% বেশি' : '$n% above average')
              : (bn ? 'গড়ের চেয়ে $n% কম' : '$n% below average');
    }

    return Container(
      key: const Key('category_trend_card'),
      padding: const EdgeInsets.fromLTRB(12, 14, 12, 12),
      decoration: AppTheme.elevatedCardDecoration(radius: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            bn ? 'গত ১২ মাস' : 'Last 12 months',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 10),
          SizedBox(
            height: 150,
            child: BarChart(
              BarChartData(
                maxY: top <= 0 ? 1 : top,
                minY: 0,
                gridData: const FlGridData(show: false),
                borderData: FlBorderData(show: false),
                barTouchData: BarTouchData(
                  enabled: !hideAmount,
                  touchTooltipData: BarTouchTooltipData(
                    getTooltipColor: (_) => AppColors.navyHeader,
                    getTooltipItem: (BarChartGroupData g, int _, BarChartRodData rod, int _) =>
                        BarTooltipItem(
                      '${monthShort(points[g.x].yearMonth)}\n${money(points[g.x].spentPaisa)}',
                      const TextStyle(color: Colors.white, fontSize: AppText.caption, fontWeight: FontWeight.w700),
                    ),
                  ),
                ),
                extraLinesData: ExtraLinesData(
                  horizontalLines: <HorizontalLine>[
                    if (budget > 0)
                      HorizontalLine(
                        y: budget / 100.0,
                        color: AppColors.expenseRed.withValues(alpha: 0.7),
                        strokeWidth: 1.5,
                        dashArray: <int>[5, 4],
                      ),
                  ],
                ),
                titlesData: FlTitlesData(
                  leftTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                  rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                  topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                  bottomTitles: AxisTitles(
                    sideTitles: SideTitles(
                      showTitles: true,
                      reservedSize: 22,
                      getTitlesWidget: (double v, TitleMeta meta) {
                        final int i = v.toInt();
                        if (i < 0 || i >= points.length || (i.isOdd && i != points.length - 1)) {
                          return const SizedBox.shrink();
                        }
                        return SideTitleWidget(
                          meta: meta,
                          child: Text(
                            monthShort(points[i].yearMonth),
                            style: TextStyle(fontSize: AppText.caption, color: AppColors.textSecondary),
                          ),
                        );
                      },
                    ),
                  ),
                ),
                barGroups: <BarChartGroupData>[
                  for (int i = 0; i < points.length; i++)
                    BarChartGroupData(
                      x: i,
                      barRods: <BarChartRodData>[
                        BarChartRodData(
                          toY: points[i].spentPaisa / 100.0,
                          width: 12,
                          borderRadius: BorderRadius.circular(4),
                          color: i == points.length - 1
                              ? color
                              : color.withValues(alpha: 0.40),
                        ),
                      ],
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 10),
          if (cur != null)
            Text(
              '${bn ? 'এই মাসে' : 'This month'} ${money(cur.spentPaisa)}'
              '${st.average > 0 ? ' · ${bn ? 'আগের গড়' : 'earlier average'} ${money(st.average)}' : ''}',
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
          if (vsAverage.isNotEmpty && !hideAmount)
            Text(
              vsAverage,
              key: const Key('category_trend_vs_average'),
              style: TextStyle(
                fontSize: AppText.small,
                fontWeight: FontWeight.w600,
                color: cur != null && cur.spentPaisa > st.average
                    ? AppColors.expenseRed
                    : AppColors.incomeGreen,
              ),
            ),
          if (st.highest != null)
            Text(
              '${bn ? 'সবচেয়ে বেশি' : 'Highest'}: ${s.formatMonthYear(st.highest!.yearMonth)} — ${money(st.highest!.spentPaisa)}',
              style: TextStyle(fontSize: AppText.small, color: AppColors.textSecondary),
            ),
          if (budget > 0)
            Text(
              '${bn ? 'লাল দাগ = এই মাসের বাজেট' : 'Red line = this month\'s budget'} ${money(budget)}',
              style: TextStyle(fontSize: AppText.small, color: AppColors.textSecondary),
            ),
        ],
      ),
    );
  }
}
