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
import 'transaction_type_tabs.dart';
import 'transactions_repository.dart';

/// Income, expense and transfer sums (paisa). Transfers only move the family's
/// own money, so they are never part of income or expense.
typedef KindTotals = ({int income, int expense, int transfer});

const KindTotals _noTotals = (income: 0, expense: 0, transfer: 0);

/// Sums of the posted entries in [entries], per day of the month.
Map<int, KindTotals> dailyKindTotals(List<JournalEntrySummary> entries) {
  final Map<int, KindTotals> out = <int, KindTotals>{};
  for (final JournalEntrySummary e in entries) {
    if (e.status != EntryStatus.posted) continue;
    final KindTotals t = out[e.entryDate.day] ?? _noTotals;
    switch (e.txKind) {
      case TxKind.income:
        out[e.entryDate.day] = (
          income: t.income + e.amountPaisa,
          expense: t.expense,
          transfer: t.transfer,
        );
      case TxKind.expense:
        out[e.entryDate.day] = (
          income: t.income,
          expense: t.expense + e.amountPaisa,
          transfer: t.transfer,
        );
      case TxKind.transfer:
        out[e.entryDate.day] = (
          income: t.income,
          expense: t.expense,
          transfer: t.transfer + e.amountPaisa,
        );
      case TxKind.loanBorrow:
      case TxKind.loanRepayment:
      case TxKind.openingBalance:
      case TxKind.revaluation:
        break;
    }
  }
  return out;
}

int _amountOf(KindTotals t, TxKind kind) => switch (kind) {
      TxKind.income => t.income,
      TxKind.expense => t.expense,
      _ => t.transfer,
    };

Color _colorOf(TxKind kind) => switch (kind) {
      TxKind.income => AppColors.incomeGreen,
      TxKind.expense => AppColors.expenseRed,
      _ => AppColors.transferBlue,
    };

/// The month's entries of every type. The list screen's type tab must not
/// apply here: with it on income or transfer, the calendar used to be empty.
final FutureProvider<List<JournalEntrySummary>> calendarEntriesProvider =
    FutureProvider.autoDispose<List<JournalEntrySummary>>(
  (Ref ref) async {
    final TransactionFilter filter = ref.watch(transactionFilterProvider);
    // Also refreshes the calendar whenever an entry is saved, edited or voided.
    final Future<List<JournalEntrySummary>> list =
        ref.watch(transactionsListProvider.future);
    if (filter.txKind == null) return list;
    final TransactionsRepository repository =
        ref.watch(transactionsRepositoryProvider);
    await list;
    final ActiveFamilyContext? membership =
        await ref.watch(currentMembershipProvider.future);
    if (membership == null) throw StateError('NO_ACTIVE_FAMILY');
    return loadTransactions(
      ref,
      repository,
      membership.family.id,
      filter.copyWith(clearTxKind: true),
    );
  },
  retry: (int _, Object _) => null,
);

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

/// Month calendar of income, expense and transfers, following the Transactions
/// month, member, account and search filters. Tap a day for its entries.
class TransactionsCalendarScreen extends ConsumerStatefulWidget {
  const TransactionsCalendarScreen({super.key});

  @override
  ConsumerState<TransactionsCalendarScreen> createState() =>
      _TransactionsCalendarScreenState();
}

class _TransactionsCalendarScreenState
    extends ConsumerState<TransactionsCalendarScreen> {
  /// Null means all types. Starts on the list's tab, then is its own choice.
  late TxKind? _kind = ref.read(transactionFilterProvider).txKind;

  @override
  Widget build(BuildContext context) {
    final AppLocale locale = ref.watch(appLocaleProvider);
    final AppStrings s = AppStrings.of(locale);
    final bool bn = s.isBengali;
    final bool hide = ref.watch(privacyHideBalancesProvider);
    final TransactionFilter filter = ref.watch(transactionFilterProvider);
    final AsyncValue<List<JournalEntrySummary>> async =
        ref.watch(calendarEntriesProvider);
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
    final String filterNote = _filterNote(filter);

    return Scaffold(
      appBar: AppBar(
        title: Text(bn ? 'লেনদেনের ক্যালেন্ডার' : 'Transactions calendar'),
      ),
      body: Container(
        decoration: AppTheme.canvasBackgroundDecoration,
        child: SafeArea(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
            children: <Widget>[
              TransactionTypeTabs(
                keyPrefix: 'calendar_filter',
                selectedKind: _kind,
                strings: s,
                onChanged: (TxKind? k) => setState(() => _kind = k),
              ),
              const SizedBox(height: 4),
              Row(
                children: <Widget>[
                  IconButton(
                    key: const Key('calendar_prev_month'),
                    tooltip: bn ? 'আগের মাস' : 'Previous month',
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
                    tooltip: bn ? 'পরের মাস' : 'Next month',
                    onPressed: () =>
                        ref.read(transactionFilterProvider.notifier).nextMonth(),
                    icon: const Icon(Icons.chevron_right_rounded),
                  ),
                ],
              ),
              if (filterNote.isNotEmpty)
                Padding(
                  key: const Key('calendar_filter_note'),
                  padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
                  child: Text(
                    bn ? 'ফিল্টার চালু আছে: $filterNote' : 'Filtered by: $filterNote',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: AppText.small,
                      color: AppColors.textSecondary,
                    ),
                  ),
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
                  final Map<int, KindTotals> totals = dailyKindTotals(entries);
                  final TxKind? kind = _kind;
                  final int maxDay = kind == null
                      ? 0
                      : totals.values.fold<int>(0, (int m, KindTotals t) {
                          final int v = _amountOf(t, kind);
                          return v > m ? v : m;
                        });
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
                              // Taller cells when the phone's text size is larger.
                              childAspectRatio: 0.68 /
                                  (MediaQuery.textScalerOf(context).scale(10) / 10)
                                      .clamp(1.0, 2.0),
                              children: <Widget>[
                                for (int i = 0; i < lead; i++) const SizedBox.shrink(),
                                for (int d = 1; d <= daysInMonth; d++)
                                  _DayCell(
                                    day: d,
                                    totals: totals[d] ?? _noTotals,
                                    kind: kind,
                                    maxDay: maxDay,
                                    isToday: now.year == year &&
                                        now.month == month &&
                                        now.day == d,
                                    strings: s,
                                    hide: hide,
                                    onTap: () => _openDay(
                                      context,
                                      DateTime(year, month, d),
                                      entries,
                                      totals[d] ?? _noTotals,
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
                        child: _TotalsSummary(
                          totals: totals.values.fold<KindTotals>(
                            _noTotals,
                            (KindTotals a, KindTotals b) => (
                              income: a.income + b.income,
                              expense: a.expense + b.expense,
                              transfer: a.transfer + b.transfer,
                            ),
                          ),
                          kind: kind,
                          days: kind == null
                              ? null
                              : totals.values
                                  .where((KindTotals t) => _amountOf(t, kind) > 0)
                                  .length,
                          strings: s,
                          symbol: symbol,
                          hide: hide,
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

  /// Names of the list filters that also narrow the calendar.
  String _filterNote(TransactionFilter filter) {
    final String search = filter.searchQuery.trim();
    if (filter.memberId == null && filter.accountId == null && search.isEmpty) {
      return '';
    }
    final FamilyLedgerMetadata? meta =
        ref.watch(familyLedgerMetadataProvider).value;
    return <String>[
      if (filter.memberId != null)
        meta?.members
                .where((FamilyMember m) => m.id == filter.memberId)
                .firstOrNull
                ?.displayName ??
            '…',
      if (filter.accountId != null)
        meta?.accounts
                .where((FamilyAccount a) => a.id == filter.accountId)
                .firstOrNull
                ?.name ??
            '…',
      if (search.isNotEmpty) '"$search"',
    ].join(' · ');
  }

  void _openDay(
    BuildContext context,
    DateTime day,
    List<JournalEntrySummary> entries,
    KindTotals totals,
    AppStrings s,
    String symbol,
    bool hide,
  ) {
    final TxKind? kind = _kind;
    final List<JournalEntrySummary> list = entries
        .where(
          (JournalEntrySummary e) =>
              e.status == EntryStatus.posted &&
              (kind == null || e.txKind == kind) &&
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
              if (list.isNotEmpty) ...<Widget>[
                _TotalsSummary(
                  totals: totals,
                  kind: kind,
                  strings: s,
                  symbol: symbol,
                  hide: hide,
                ),
                const Divider(height: 20),
              ],
              if (list.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  child: Text(
                    switch (kind) {
                      TxKind.income => s.isBengali
                          ? 'এই দিনে কোনো আয় নেই'
                          : 'No income on this day',
                      TxKind.expense => s.isBengali
                          ? 'এই দিনে কোনো খরচ নেই'
                          : 'No spending on this day',
                      TxKind.transfer => s.isBengali
                          ? 'এই দিনে কোনো ট্রান্সফার নেই'
                          : 'No transfers on this day',
                      _ => s.isBengali
                          ? 'এই দিনে কোনো লেনদেন নেই'
                          : 'No transactions on this day',
                    },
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

/// Income, expense, what is left and transfers; or one type's total.
class _TotalsSummary extends StatelessWidget {
  const _TotalsSummary({
    required this.totals,
    required this.kind,
    required this.strings,
    required this.symbol,
    required this.hide,
    this.days,
  });

  final KindTotals totals;
  final TxKind? kind;
  final int? days;
  final AppStrings strings;
  final String symbol;
  final bool hide;

  String _money(int paisa) => PaisaFormatter.format(
        paisa,
        symbol: symbol,
        locale: strings.locale,
        hideAmount: hide,
      );

  Widget _row(String label, String value, Color color, {bool dot = false}) =>
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(
          children: <Widget>[
            if (dot) ...<Widget>[const _TransferDot(), const SizedBox(width: 6)],
            Expanded(
              child: Text(label, style: TextStyle(color: AppColors.textSecondary)),
            ),
            const SizedBox(width: 8),
            Text(
              value,
              style: TextStyle(fontWeight: FontWeight.w700, color: color),
            ),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    final bool bn = strings.isBengali;
    final TxKind? k = kind;
    if (k != null) {
      final String name = switch (k) {
        TxKind.income => bn ? 'মোট আয়' : 'Total income',
        TxKind.expense => bn ? 'মোট খরচ' : 'Total spent',
        _ => bn ? 'মোট ট্রান্সফার' : 'Total transfers',
      };
      final String count = days == null
          ? ''
          : bn
              ? ' · ${PaisaFormatter.toLocalizedDigits('$days', strings.locale)} দিনে'
              : ' · on $days days';
      return _row('$name$count', _money(_amountOf(totals, k)), _colorOf(k));
    }
    final int left = totals.income - totals.expense;
    return Column(
      children: <Widget>[
        _row(bn ? 'আয়' : 'Income', _money(totals.income), AppColors.incomeGreen),
        _row(bn ? 'খরচ' : 'Spent', _money(totals.expense), AppColors.expenseRed),
        _row(
          left < 0
              ? (bn ? 'আয়ের চেয়ে বেশি খরচ' : 'Spent more than income')
              : (bn ? 'বাকি' : 'Left'),
          _money(left.abs()),
          AppColors.textPrimary,
        ),
        _row(
          bn ? 'ট্রান্সফার' : 'Transfers',
          _money(totals.transfer),
          AppColors.transferBlue,
          dot: true,
        ),
      ],
    );
  }
}

class _TransferDot extends StatelessWidget {
  const _TransferDot({super.key});

  @override
  Widget build(BuildContext context) => Container(
        width: 6,
        height: 6,
        decoration: BoxDecoration(
          color: AppColors.transferBlue,
          shape: BoxShape.circle,
        ),
      );
}

class _DayCell extends StatelessWidget {
  const _DayCell({
    required this.day,
    required this.totals,
    required this.kind,
    required this.maxDay,
    required this.isToday,
    required this.strings,
    required this.hide,
    required this.onTap,
  });

  final int day;
  final KindTotals totals;
  final TxKind? kind;
  final int maxDay;
  final bool isToday;
  final AppStrings strings;
  final bool hide;
  final VoidCallback onTap;

  Widget _amount(int paisa, String sign, Color color) => Text(
        hide ? '$sign••' : '$sign${compactTaka(paisa, strings.locale)}',
        style: TextStyle(
          fontSize: AppText.caption,
          fontWeight: FontWeight.w700,
          color: color,
        ),
      );

  @override
  Widget build(BuildContext context) {
    final TxKind? k = kind;
    final int single = k == null ? 0 : _amountOf(totals, k);
    // One type: darker means more. All types: plain, so both colours stay readable.
    final Color background = k != null && single > 0
        ? Color.alphaBlend(
            _colorOf(k).withValues(alpha: 0.10 + 0.35 * single / maxDay),
            AppColors.cardWhite,
          )
        : AppColors.surfaceMuted;
    return Material(
      color: background,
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
            children: <Widget>[
              Text(
                PaisaFormatter.toLocalizedDigits('$day', strings.locale),
                style: TextStyle(
                  fontSize: AppText.label,
                  fontWeight: FontWeight.w700,
                  color: AppColors.textPrimary,
                ),
              ),
              Expanded(
                child: Align(
                  alignment: Alignment.bottomCenter,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        if (k != null && single > 0)
                          _amount(single, '', AppColors.textPrimary),
                        if (k == null) ...<Widget>[
                          if (totals.income > 0)
                            _amount(totals.income, '+', AppColors.incomeGreen),
                          if (totals.expense > 0)
                            _amount(totals.expense, '-', AppColors.expenseRed),
                          if (totals.transfer > 0)
                            Semantics(
                              label: strings.filterTransfer,
                              child: Padding(
                                padding: const EdgeInsets.symmetric(vertical: 2),
                                child: _TransferDot(
                                  key: Key('calendar_transfer_dot_$day'),
                                ),
                              ),
                            ),
                        ],
                      ],
                    ),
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
