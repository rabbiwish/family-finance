import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/models/accounting_models.dart';
import '../../core/money/paisa_formatter.dart';
import '../../core/supabase/supabase_client_provider.dart';
import '../../core/theme/app_theme.dart';
import '../dashboard/dashboard_provider.dart';
import '../onboarding/onboarding_repository.dart';
import 'transaction_detail_sheet.dart';
import 'transactions_repository.dart';

/// Daily expense totals (paisa) for the posted expense entries in [entries].
Map<int, int> dailyExpenseTotals(List<JournalEntrySummary> entries) {
  final Map<int, int> out = <int, int>{};
  for (final JournalEntrySummary e in entries) {
    if (e.status != EntryStatus.posted || e.txKind != TxKind.expense) {
      continue;
    }
    out[e.entryDate.day] = (out[e.entryDate.day] ?? 0) + e.amountPaisa;
  }
  return out;
}

/// Short amount for a calendar cell: 950, 1.2k, 15k, 1.3L (lakh).
String compactTaka(int paisa, AppLocale locale) {
  final double t = paisa / 100.0;
  String s;
  if (t >= 100000) {
    s = '${(t / 100000).toStringAsFixed(t >= 1000000 ? 0 : 1)}L';
  } else if (t >= 1000) {
    s = '${(t / 1000).toStringAsFixed(t >= 10000 ? 0 : 1)}k';
  } else {
    s = t.toStringAsFixed(0);
  }
  s = s.replaceAll('.0', '');
  return PaisaFormatter.toLocalizedDigits(s, locale);
}

/// Month calendar of daily spending, following the Transactions month and
/// member filter. Darker cells mean more spent; tap a day for its entries.
class TransactionsCalendarScreen extends ConsumerWidget {
  const TransactionsCalendarScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AppLocale locale = ref.watch(appLocaleProvider);
    final AppStrings s = AppStrings.of(locale);
    final bool bn = s.isBengali;
    final bool hide = ref.watch(privacyHideBalancesProvider);
    final TransactionFilter filter = ref.watch(transactionFilterProvider);
    final AsyncValue<List<JournalEntrySummary>> async =
        ref.watch(transactionsListProvider);
    final String symbol =
        ref.watch(currentMembershipProvider).value?.family.currencySymbol ?? r'$';
    final List<String> parts = filter.yearMonth.split('-');
    final int year = int.parse(parts[0]);
    final int month = int.parse(parts[1]);
    final DateTime first = DateTime(year, month);
    final int daysInMonth = DateTime(year, month + 1, 0).day;
    // Week starts on Saturday (Bangladesh).
    final int lead = (first.weekday - DateTime.saturday) % 7;
    final DateTime now = DateTime.now();
    final List<String> weekdays = bn
        ? const <String>['শনি', 'রবি', 'সোম', 'মঙ্গল', 'বুধ', 'বৃহঃ', 'শুক্র']
        : const <String>['Sat', 'Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri'];

    return Scaffold(
      appBar: AppBar(title: Text(bn ? 'খরচের ক্যালেন্ডার' : 'Spending calendar')),
      body: Container(
        decoration: AppTheme.canvasBackgroundDecoration,
        child: SafeArea(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
            children: <Widget>[
              Row(
                children: <Widget>[
                  IconButton(
                    key: const Key('calendar_prev_month'),
                    onPressed: () =>
                        ref.read(transactionFilterProvider.notifier).previousMonth(),
                    icon: const Icon(Icons.chevron_left_rounded),
                  ),
                  Expanded(
                    child: Text(
                      s.formatMonthYear(filter.yearMonth),
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                  IconButton(
                    key: const Key('calendar_next_month'),
                    onPressed: () =>
                        ref.read(transactionFilterProvider.notifier).nextMonth(),
                    icon: const Icon(Icons.chevron_right_rounded),
                  ),
                ],
              ),
              async.when(
                loading: () => const Padding(
                  padding: EdgeInsets.all(40),
                  child: Center(child: CircularProgressIndicator()),
                ),
                error: (Object e, StackTrace _) => Padding(
                  padding: const EdgeInsets.all(24),
                  child: Center(child: Text(s.genericError)),
                ),
                data: (List<JournalEntrySummary> entries) {
                  final Map<int, int> totals = dailyExpenseTotals(entries);
                  final int maxDay = totals.values.fold<int>(
                    0,
                    (int m, int v) => v > m ? v : m,
                  );
                  final int monthTotal =
                      totals.values.fold<int>(0, (int a, int b) => a + b);
                  final int activeDays = totals.length;
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: AppTheme.elevatedCardDecoration(radius: 20),
                        child: Column(
                          children: <Widget>[
                            Row(
                              children: <Widget>[
                                for (final String w in weekdays)
                                  Expanded(
                                    child: Center(
                                      child: Text(
                                        w,
                                        style: TextStyle(
                                          fontSize: AppText.caption,
                                          fontWeight: FontWeight.w700,
                                          color: AppColors.textSecondary,
                                        ),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            GridView.count(
                              crossAxisCount: 7,
                              shrinkWrap: true,
                              physics: const NeverScrollableScrollPhysics(),
                              mainAxisSpacing: 4,
                              crossAxisSpacing: 4,
                              childAspectRatio: 0.78,
                              children: <Widget>[
                                for (int i = 0; i < lead; i++) const SizedBox.shrink(),
                                for (int d = 1; d <= daysInMonth; d++)
                                  _DayCell(
                                    day: d,
                                    totalPaisa: totals[d] ?? 0,
                                    intensity: maxDay == 0
                                        ? 0
                                        : (totals[d] ?? 0) / maxDay,
                                    isToday: now.year == year &&
                                        now.month == month &&
                                        now.day == d,
                                    locale: locale,
                                    hide: hide,
                                    onTap: () => _openDay(
                                      context,
                                      DateTime(year, month, d),
                                      entries,
                                      s,
                                      symbol,
                                      hide,
                                    ),
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                      Container(
                        key: const Key('calendar_month_summary'),
                        padding: const EdgeInsets.all(14),
                        decoration: AppTheme.elevatedCardDecoration(radius: 18),
                        child: Text(
                          bn
                              ? 'এই মাসে মোট খরচ ${PaisaFormatter.format(monthTotal, symbol: symbol, locale: locale, hideAmount: hide)} · খরচ হয়েছে ${PaisaFormatter.toLocalizedDigits('$activeDays', locale)} দিন'
                              : 'Spent this month ${PaisaFormatter.format(monthTotal, symbol: symbol, locale: locale, hideAmount: hide)} · on $activeDays days',
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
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

  void _openDay(
    BuildContext context,
    DateTime day,
    List<JournalEntrySummary> entries,
    AppStrings s,
    String symbol,
    bool hide,
  ) {
    final List<JournalEntrySummary> list = entries
        .where(
          (JournalEntrySummary e) =>
              e.status == EntryStatus.posted &&
              e.entryDate.year == day.year &&
              e.entryDate.month == day.month &&
              e.entryDate.day == day.day,
        )
        .toList();
    final String title =
        '${PaisaFormatter.toLocalizedDigits('${day.day}', s.locale)} ${s.monthName(day.month)}';
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (BuildContext ctx) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(ctx).height * 0.7,
          ),
          child: ListView(
            key: const Key('calendar_day_sheet'),
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            children: <Widget>[
              Text(title, style: Theme.of(ctx).textTheme.titleMedium),
              const SizedBox(height: 8),
              if (list.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  child: Text(
                    s.isBengali ? 'এই দিনে কোনো লেনদেন নেই' : 'No transactions on this day',
                    style: TextStyle(color: AppColors.textSecondary),
                  ),
                ),
              for (final JournalEntrySummary e in list)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    e.primaryAccountName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(
                    <String>[
                      if (e.attributedMemberName.isNotEmpty) e.attributedMemberName,
                      if (e.description.isNotEmpty) e.description,
                    ].join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: Builder(
                    builder: (BuildContext _) {
                      final ({String text, Color color}) a =
                          formatTransactionAmount(
                        e,
                        symbol: symbol,
                        locale: s.locale,
                        hideAmount: hide,
                      );
                      return Text(
                        a.text,
                        style: TextStyle(fontWeight: FontWeight.w800, color: a.color),
                      );
                    },
                  ),
                  onTap: () {
                    Navigator.of(ctx).pop();
                    showTransactionDetailSheet(context, entry: e);
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DayCell extends StatelessWidget {
  const _DayCell({
    required this.day,
    required this.totalPaisa,
    required this.intensity,
    required this.isToday,
    required this.locale,
    required this.hide,
    required this.onTap,
  });

  final int day;
  final int totalPaisa;
  final double intensity;
  final bool isToday;
  final AppLocale locale;
  final bool hide;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final bool spent = totalPaisa > 0;
    final double a = spent ? 0.10 + 0.55 * intensity : 0;
    final bool dark = a > 0.45;
    return Material(
      color: spent
          ? AppColors.expenseRed.withValues(alpha: a)
          : AppColors.surfaceMuted,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        key: Key('calendar_day_$day'),
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: Container(
          decoration: isToday
              ? BoxDecoration(
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: AppColors.indigoStart, width: 2),
                )
              : null,
          padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: <Widget>[
              Text(
                PaisaFormatter.toLocalizedDigits('$day', locale),
                style: TextStyle(
                  fontSize: AppText.label,
                  fontWeight: FontWeight.w700,
                  color: dark ? Colors.white : AppColors.textPrimary,
                ),
              ),
              if (spent)
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    hide ? '••' : compactTaka(totalPaisa, locale),
                    style: TextStyle(
                      fontSize: AppText.caption,
                      fontWeight: FontWeight.w700,
                      color: dark ? Colors.white : AppColors.expenseRed,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
