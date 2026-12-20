import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/models/accounting_models.dart';
import '../../core/money/paisa_formatter.dart';
import '../../core/supabase/supabase_client_provider.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/category_icon_resolver.dart';
import '../assets/account_card_colors.dart';
import '../onboarding/onboarding_repository.dart';
import '../transactions/transaction_detail_sheet.dart';
import '../transactions/transactions_repository.dart';
import 'dashboard_provider.dart';

/// A single expense item inside a category bucket (either an EXPENSE entry or
/// a TRANSFER fee charged to an expense category).
@immutable
class SpendingCategoryTxItem {
  const SpendingCategoryTxItem({
    required this.entry,
    required this.amountPaisa,
    required this.accountLabel,
    this.isTransferFee = false,
  });

  final JournalEntrySummary entry;
  final int amountPaisa;
  final String accountLabel;
  final bool isTransferFee;
}

/// Aggregated spending bucket for a single expense category in a given month.
@immutable
class SpendingCategoryBucket {
  const SpendingCategoryBucket({
    required this.categoryName,
    required this.categoryGroup,
    required this.totalPaisa,
    required this.sharePercent,
    required this.color,
    required this.icon,
    required this.items,
  });

  final String categoryName;
  final String? categoryGroup;
  final int totalPaisa;
  final double sharePercent;
  final Color color;
  final IconData icon;
  final List<SpendingCategoryTxItem> items;
}

/// Pure aggregation helper turning monthly posted entries into sorted
/// category spending buckets (including transfer fees booked to expense categories).
List<SpendingCategoryBucket> buildSpendingCategoryBuckets({
  required List<JournalEntrySummary> entries,
  required List<FamilyAccount> accounts,
}) {
  final Map<String, FamilyAccount> accountByName = <String, FamilyAccount>{
    for (final FamilyAccount a in accounts)
      if (a.accountType == AccountType.expense) a.name.trim(): a,
  };

  final Map<String, List<SpendingCategoryTxItem>> grouped =
      <String, List<SpendingCategoryTxItem>>{};

  for (final JournalEntrySummary e in entries) {
    if (e.status != EntryStatus.posted) continue;
    if (e.txKind == TxKind.expense && e.amountPaisa > 0) {
      final String cat = e.primaryAccountName.trim().isNotEmpty
          ? e.primaryAccountName.trim()
          : 'Other';
      grouped.putIfAbsent(cat, () => <SpendingCategoryTxItem>[]).add(
            SpendingCategoryTxItem(
              entry: e,
              amountPaisa: e.amountPaisa,
              accountLabel: e.secondaryAccountName,
            ),
          );
    } else if (e.txKind == TxKind.transfer && e.feePaisa > 0) {
      final String cat = e.feeAccountName.trim().isNotEmpty
          ? e.feeAccountName.trim()
          : 'Transfer Fee';
      grouped.putIfAbsent(cat, () => <SpendingCategoryTxItem>[]).add(
            SpendingCategoryTxItem(
              entry: e,
              amountPaisa: e.feePaisa,
              accountLabel: e.primaryAccountName,
              isTransferFee: true,
            ),
          );
    }
  }

  int grandTotal = 0;
  for (final List<SpendingCategoryTxItem> list in grouped.values) {
    for (final SpendingCategoryTxItem item in list) {
      grandTotal += item.amountPaisa;
    }
  }

  final List<SpendingCategoryBucket> buckets = grouped.entries.map((entry) {
    final String name = entry.key;
    final List<SpendingCategoryTxItem> items = List<SpendingCategoryTxItem>.from(
      entry.value,
    )..sort((a, b) {
        final int d = b.entry.entryDate.compareTo(a.entry.entryDate);
        return d != 0 ? d : b.entry.createdAt.compareTo(a.entry.createdAt);
      });
    final int sum = items.fold<int>(0, (int s, i) => s + i.amountPaisa);
    final FamilyAccount? acc = accountByName[name];
    final double pct = grandTotal > 0 ? (sum / grandTotal) * 100.0 : 0.0;
    return SpendingCategoryBucket(
      categoryName: name,
      categoryGroup: acc?.categoryGroup,
      totalPaisa: sum,
      sharePercent: pct,
      color: colorForSubCategory(
        name: name,
        group: acc?.categoryGroup,
        accountType: AccountType.expense,
      ),
      icon: iconForSubCategory(
        name: name,
        group: acc?.categoryGroup,
        accountType: AccountType.expense,
      ),
      items: items,
    );
  }).toList()
    ..sort((a, b) {
      final int cmp = b.totalPaisa.compareTo(a.totalPaisa);
      return cmp != 0 ? cmp : a.categoryName.compareTo(b.categoryName);
    });

  return buckets;
}

/// Fetches all posted entries for [yearMonth] to power [SpendingBreakdownScreen].
final spendingBreakdownEntriesProvider =
    FutureProvider.family<List<JournalEntrySummary>, String>((
  Ref ref,
  String yearMonth,
) async {
  final ActiveFamilyContext? ctx =
      await ref.watch(currentMembershipProvider.future);
  if (ctx == null) {
    return const <JournalEntrySummary>[];
  }
  return ref.watch(transactionsRepositoryProvider).listTransactions(
        ctx.family.id,
        TransactionFilter(yearMonth: yearMonth),
      );
}, retry: (int _, Object _) => null);

/// Option 6 Executive View: Top-3 Spotlight Podium + Full Category Breakdown
/// + Selected Category Drill-Down Transactions.
class SpendingBreakdownScreen extends ConsumerStatefulWidget {
  const SpendingBreakdownScreen({
    super.key,
    this.initialYearMonth,
  });

  final String? initialYearMonth;

  @override
  ConsumerState<SpendingBreakdownScreen> createState() =>
      _SpendingBreakdownScreenState();
}

class _SpendingBreakdownScreenState
    extends ConsumerState<SpendingBreakdownScreen> {
  late int _year;
  late int _month;
  String? _selectedCategoryName;

  @override
  void initState() {
    super.initState();
    final String seed =
        widget.initialYearMonth ?? ref.read(selectedYearMonthProvider);
    final DateTime now = DateTime.now();
    _year = now.year;
    _month = now.month;
    if (RegExp(r'^\d{4}-\d{2}$').hasMatch(seed)) {
      final List<String> parts = seed.split('-');
      _year = int.tryParse(parts[0]) ?? now.year;
      _month = (int.tryParse(parts[1]) ?? now.month).clamp(1, 12);
    }
  }

  String get _yearMonth =>
      '${_year.toString().padLeft(4, '0')}-${_month.toString().padLeft(2, '0')}';

  void _shiftMonth(int delta) {
    final DateTime shifted = DateTime(_year, _month + delta, 1);
    setState(() {
      _year = shifted.year;
      _month = shifted.month;
      _selectedCategoryName = null;
    });
  }

  static String _shortName(String name) {
    final String short = name.split(RegExp(r'\s*[(/]')).first.trim();
    return short.isEmpty ? name : short;
  }

  String _formatPct(double pct, AppLocale locale) {
    final String raw = pct > 0 && pct < 0.1
        ? '<0.1'
        : ((pct - pct.roundToDouble()).abs() < 0.05
            ? pct.round().toString()
            : pct.toStringAsFixed(1));
    return '${PaisaFormatter.toLocalizedDigits(raw, locale)}%';
  }

  String _formatShortDate(DateTime d, AppStrings strings, AppLocale locale) {
    final String day =
        PaisaFormatter.toLocalizedDigits(d.day.toString(), locale);
    return '$day ${strings.monthName(d.month)}';
  }

  @override
  Widget build(BuildContext context) {
    final AppLocale locale = ref.watch(appLocaleProvider);
    final AppStrings strings = AppStrings.of(locale);
    final bool bn = locale == AppLocale.bn;
    final bool hideBalances = ref.watch(privacyHideBalancesProvider);
    final ActiveFamilyContext? membership =
        ref.watch(currentMembershipProvider).value;
    final String currencySymbol = membership?.family.currencySymbol ?? r'$';
    final List<FamilyAccount> accounts =
        ref.watch(familyLedgerMetadataProvider).value?.accounts ??
            const <FamilyAccount>[];
    final AsyncValue<List<JournalEntrySummary>> entriesAsync =
        ref.watch(spendingBreakdownEntriesProvider(_yearMonth));

    return Scaffold(
      key: const Key('spending_breakdown_screen'),
      backgroundColor: AppColors.canvasBottom,
      appBar: AppBar(
        backgroundColor: AppColors.indigoStart,
        foregroundColor: Colors.white,
        elevation: 0,
        title: Text(
          bn ? 'ক্যাটাগরি-ভিত্তিক খরচ' : 'Spending Breakdown',
          style: const TextStyle(
            fontSize: 16.5,
            fontWeight: FontWeight.w700,
            color: Colors.white,
          ),
        ),
      ),
      body: RefreshIndicator(
        color: AppColors.indigoStart,
        onRefresh: () => Future.wait<void>(<Future<void>>[
          ref.refresh(familyLedgerMetadataProvider.future),
          ref.refresh(spendingBreakdownEntriesProvider(_yearMonth).future),
        ]),
        child: SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 32),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              // Month Switcher Bar
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: AppTheme.elevatedCardDecoration(radius: 16),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: <Widget>[
                    IconButton(
                      key: const Key('breakdown_prev_month_btn'),
                      onPressed: () => _shiftMonth(-1),
                      icon: const Icon(Icons.chevron_left_rounded),
                      color: AppColors.textPrimary,
                      visualDensity: VisualDensity.compact,
                    ),
                    Flexible(
                      child: Text(
                        strings.formatMonthYear(_yearMonth),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: AppColors.textPrimary,
                        ),
                      ),
                    ),
                    IconButton(
                      key: const Key('breakdown_next_month_btn'),
                      onPressed: () => _shiftMonth(1),
                      icon: const Icon(Icons.chevron_right_rounded),
                      color: AppColors.textPrimary,
                      visualDensity: VisualDensity.compact,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              entriesAsync.when(
                loading: () => const Padding(
                  padding: EdgeInsets.symmetric(vertical: 48),
                  child: Center(
                    child: CircularProgressIndicator(
                      color: AppColors.indigoStart,
                    ),
                  ),
                ),
                error: (Object _, StackTrace _) => Container(
                  padding: const EdgeInsets.all(22),
                  decoration: AppTheme.elevatedCardDecoration(radius: 20),
                  child: Column(
                    children: <Widget>[
                      const Icon(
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
                        onPressed: () => ref.invalidate(
                          spendingBreakdownEntriesProvider(_yearMonth),
                        ),
                        child: Text(strings.retry),
                      ),
                    ],
                  ),
                ),
                data: (List<JournalEntrySummary> entries) {
                  final List<SpendingCategoryBucket> buckets =
                      buildSpendingCategoryBuckets(
                    entries: entries,
                    accounts: accounts,
                  );

                  if (buckets.isEmpty) {
                    return Container(
                      padding: const EdgeInsets.all(24),
                      decoration: AppTheme.elevatedCardDecoration(radius: 20),
                      child: Column(
                        children: <Widget>[
                          const Icon(
                            Icons.pie_chart_outline_rounded,
                            color: AppColors.indigoStart,
                            size: 34,
                          ),
                          const SizedBox(height: 10),
                          Text(
                            bn
                                ? 'এই মাসে এখনো কোনো খরচ রেকর্ড হয়নি।'
                                : 'No expenses recorded for this month.',
                            textAlign: TextAlign.center,
                            style: Theme.of(context).textTheme.bodyMedium,
                          ),
                        ],
                      ),
                    );
                  }

                  final int totalExpensePaisa = buckets.fold<int>(
                    0,
                    (int sum, SpendingCategoryBucket b) => sum + b.totalPaisa,
                  );
                  final int totalTxCount = buckets.fold<int>(
                    0,
                    (int sum, SpendingCategoryBucket b) =>
                        sum + b.items.length,
                  );
                  final SpendingCategoryBucket selectedBucket = buckets
                          .cast<SpendingCategoryBucket?>()
                          .firstWhere(
                            (SpendingCategoryBucket? b) =>
                                b?.categoryName == _selectedCategoryName,
                            orElse: () => null,
                          ) ??
                      buckets.first;
                  final List<SpendingCategoryBucket> topThree =
                      buckets.take(3).toList();

                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      // Total Expense Summary Strip
                      Container(
                        key: const Key('breakdown_total_summary_card'),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 14,
                        ),
                        decoration: AppTheme.elevatedCardDecoration(radius: 20),
                        child: Row(
                          children: <Widget>[
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: <Widget>[
                                  Text(
                                    bn ? 'মোট মাসিক খরচ' : 'Total Monthly Expense',
                                    style: const TextStyle(
                                      fontSize: 12,
                                      color: AppColors.textSecondary,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                  const SizedBox(height: 3),
                                  FittedBox(
                                    fit: BoxFit.scaleDown,
                                    alignment: Alignment.centerLeft,
                                    child: Text(
                                      PaisaFormatter.format(
                                        totalExpensePaisa,
                                        symbol: currencySymbol,
                                        locale: locale,
                                        hideAmount: hideBalances,
                                      ),
                                      style: const TextStyle(
                                        fontSize: 20,
                                        fontWeight: FontWeight.w800,
                                        color: AppColors.textPrimary,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 10),
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: <Widget>[
                                _StatPill(
                                  label: bn
                                      ? '${PaisaFormatter.toLocalizedDigits(buckets.length.toString(), locale)}টি খাত'
                                      : '${buckets.length} categories',
                                ),
                                const SizedBox(height: 5),
                                Text(
                                  bn
                                      ? '${PaisaFormatter.toLocalizedDigits(totalTxCount.toString(), locale)}টি লেনদেন'
                                      : '$totalTxCount entries',
                                  style: const TextStyle(
                                    fontSize: 11.5,
                                    color: AppColors.textSecondary,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),

                      // Section 1: Top-3 Spotlight Podium (Option 6)
                      Padding(
                        padding: const EdgeInsets.only(left: 4, bottom: 8),
                        child: Text(
                          bn ? 'সর্বোচ্চ ৩টি খরচের খাত' : 'Top 3 Spending Categories',
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ),
                      Row(
                        key: const Key('breakdown_top3_podium'),
                        children: List<Widget>.generate(topThree.length, (int i) {
                          final SpendingCategoryBucket b = topThree[i];
                          final bool isSel =
                              b.categoryName == selectedBucket.categoryName;
                          final Color darkColor = darkenAccountColor(b.color, 0.66);
                          return Expanded(
                            child: Padding(
                              padding: EdgeInsets.only(
                                left: i == 0 ? 0 : 4,
                                right: i == topThree.length - 1 ? 0 : 4,
                              ),
                              child: InkWell(
                                key: Key('podium_card_$i'),
                                borderRadius: BorderRadius.circular(16),
                                onTap: () => setState(
                                  () => _selectedCategoryName = b.categoryName,
                                ),
                                child: AnimatedContainer(
                                  duration: const Duration(milliseconds: 140),
                                  padding: const EdgeInsets.all(10),
                                  decoration: BoxDecoration(
                                    gradient: LinearGradient(
                                      begin: Alignment.topLeft,
                                      end: Alignment.bottomRight,
                                      colors: <Color>[b.color, darkColor],
                                    ),
                                    borderRadius: BorderRadius.circular(16),
                                    border: isSel
                                        ? Border.all(
                                            color: AppColors.textPrimary,
                                            width: 2,
                                          )
                                        : null,
                                    boxShadow: <BoxShadow>[
                                      BoxShadow(
                                        color: b.color.withValues(alpha: 0.22),
                                        blurRadius: 10,
                                        offset: const Offset(0, 4),
                                      ),
                                    ],
                                  ),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: <Widget>[
                                      Row(
                                        mainAxisAlignment:
                                            MainAxisAlignment.spaceBetween,
                                        children: <Widget>[
                                          Text(
                                            '#${PaisaFormatter.toLocalizedDigits((i + 1).toString(), locale)}',
                                            style: TextStyle(
                                              fontSize: 10.5,
                                              fontWeight: FontWeight.w800,
                                              color: Colors.white
                                                  .withValues(alpha: 0.90),
                                            ),
                                          ),
                                          const SizedBox(width: 4),
                                          Flexible(
                                            child: FittedBox(
                                              fit: BoxFit.scaleDown,
                                              alignment: Alignment.centerRight,
                                              child: Text(
                                                _formatPct(b.sharePercent, locale),
                                                style: const TextStyle(
                                                  fontSize: 11,
                                                  fontWeight: FontWeight.w800,
                                                  color: Colors.white,
                                                ),
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 6),
                                      Text(
                                        _shortName(b.categoryName),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w700,
                                          color: Colors.white,
                                        ),
                                      ),
                                      const SizedBox(height: 4),
                                      FittedBox(
                                        fit: BoxFit.scaleDown,
                                        alignment: Alignment.centerLeft,
                                        child: Text(
                                          PaisaFormatter.format(
                                            b.totalPaisa,
                                            symbol: currencySymbol,
                                            locale: locale,
                                            hideAmount: hideBalances,
                                          ),
                                          style: const TextStyle(
                                            fontSize: 13.5,
                                            fontWeight: FontWeight.w800,
                                            color: Colors.white,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          );
                        }),
                      ),
                      const SizedBox(height: 16),

                      // Section 2: Full Category Breakdown List
                      Padding(
                        padding: const EdgeInsets.only(left: 4, bottom: 8),
                        child: Text(
                          bn
                              ? 'সব খাতের বিস্তারিত (ট্যাপ করে লেনদেন দেখুন)'
                              : 'All Categories (Tap to view transactions)',
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ),
                      Container(
                        key: const Key('breakdown_all_categories_card'),
                        padding: const EdgeInsets.all(8),
                        decoration: AppTheme.elevatedCardDecoration(radius: 20),
                        child: Column(
                          children: List<Widget>.generate(buckets.length, (int i) {
                            final SpendingCategoryBucket b = buckets[i];
                            final bool isSel =
                                b.categoryName == selectedBucket.categoryName;
                            final double barFrac =
                                (b.sharePercent / 100.0).clamp(0.03, 1.0);
                            return InkWell(
                              key: Key('breakdown_cat_row_${b.categoryName}'),
                              borderRadius: BorderRadius.circular(14),
                              onTap: () => setState(
                                () => _selectedCategoryName = b.categoryName,
                              ),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 9,
                                ),
                                decoration: BoxDecoration(
                                  color: isSel
                                      ? b.color.withValues(alpha: 0.10)
                                      : Colors.transparent,
                                  borderRadius: BorderRadius.circular(14),
                                  border: isSel
                                      ? Border.all(
                                          color: b.color.withValues(alpha: 0.35),
                                        )
                                      : null,
                                ),
                                child: Column(
                                  children: <Widget>[
                                    Row(
                                      children: <Widget>[
                                        Container(
                                          width: 30,
                                          height: 30,
                                          decoration: BoxDecoration(
                                            color: b.color.withValues(alpha: 0.14),
                                            shape: BoxShape.circle,
                                          ),
                                          child: Icon(
                                            b.icon,
                                            size: 15,
                                            color: b.color,
                                          ),
                                        ),
                                        const SizedBox(width: 10),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: <Widget>[
                                              Text(
                                                b.categoryName,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(
                                                  fontSize: 13.5,
                                                  fontWeight: isSel
                                                      ? FontWeight.w700
                                                      : FontWeight.w600,
                                                  color: AppColors.textPrimary,
                                                ),
                                              ),
                                              Text(
                                                bn
                                                    ? '${PaisaFormatter.toLocalizedDigits(b.items.length.toString(), locale)}টি লেনদেন'
                                                    : '${b.items.length} ${b.items.length == 1 ? 'entry' : 'entries'}',
                                                style: const TextStyle(
                                                  fontSize: 11,
                                                  color: AppColors.textSecondary,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.end,
                                          children: <Widget>[
                                            Text(
                                              PaisaFormatter.format(
                                                b.totalPaisa,
                                                symbol: currencySymbol,
                                                locale: locale,
                                                hideAmount: hideBalances,
                                              ),
                                              style: const TextStyle(
                                                fontSize: 13.5,
                                                fontWeight: FontWeight.w700,
                                                color: AppColors.textPrimary,
                                              ),
                                            ),
                                            Text(
                                              _formatPct(b.sharePercent, locale),
                                              style: TextStyle(
                                                fontSize: 11.5,
                                                fontWeight: FontWeight.w700,
                                                color: b.color,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 6),
                                    ClipRRect(
                                      borderRadius: BorderRadius.circular(999),
                                      child: LinearProgressIndicator(
                                        value: hideBalances ? 0 : barFrac,
                                        minHeight: 4,
                                        backgroundColor:
                                            b.color.withValues(alpha: 0.12),
                                        valueColor:
                                            AlwaysStoppedAnimation<Color>(
                                          b.color,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            );
                          }),
                        ),
                      ),
                      const SizedBox(height: 16),

                      // Section 3: Selected Category Drill-Down Transactions
                      Container(
                        key: const Key('breakdown_selected_tx_card'),
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: AppColors.cardWhite,
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(
                            color: selectedBucket.color.withValues(alpha: 0.35),
                          ),
                          boxShadow: <BoxShadow>[
                            BoxShadow(
                              color:
                                  selectedBucket.color.withValues(alpha: 0.08),
                              blurRadius: 12,
                              offset: const Offset(0, 4),
                            ),
                          ],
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
                                    color: selectedBucket.color
                                        .withValues(alpha: 0.14),
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: Icon(
                                    selectedBucket.icon,
                                    size: 18,
                                    color: selectedBucket.color,
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: <Widget>[
                                      Text(
                                        selectedBucket.categoryName,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 14,
                                          fontWeight: FontWeight.w700,
                                          color: selectedBucket.color,
                                        ),
                                      ),
                                      Text(
                                        bn
                                            ? '${PaisaFormatter.toLocalizedDigits(selectedBucket.items.length.toString(), locale)}টি লেনদেন · মোট খরচের ${_formatPct(selectedBucket.sharePercent, locale)}'
                                            : '${selectedBucket.items.length} entries · ${_formatPct(selectedBucket.sharePercent, locale)} of total',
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
                                    selectedBucket.totalPaisa,
                                    symbol: currencySymbol,
                                    locale: locale,
                                    hideAmount: hideBalances,
                                  ),
                                  style: TextStyle(
                                    fontSize: 14.5,
                                    fontWeight: FontWeight.w800,
                                    color: selectedBucket.color,
                                  ),
                                ),
                              ],
                            ),
                            const Padding(
                              padding: EdgeInsets.symmetric(vertical: 10),
                              child: Divider(height: 1),
                            ),
                            ...List<Widget>.generate(selectedBucket.items.length,
                                (int idx) {
                              final SpendingCategoryTxItem tx =
                                  selectedBucket.items[idx];
                              final String note =
                                  tx.entry.description.trim().isNotEmpty
                                      ? tx.entry.description.trim()
                                      : (tx.isTransferFee
                                          ? (bn ? 'ট্রান্সফার ফি' : 'Transfer Fee')
                                          : selectedBucket.categoryName);
                              final String meta = <String>[
                                _formatShortDate(
                                  tx.entry.entryDate,
                                  strings,
                                  locale,
                                ),
                                if (tx.accountLabel.trim().isNotEmpty)
                                  tx.accountLabel.trim(),
                                if (tx.entry.attributedMemberName
                                    .trim()
                                    .isNotEmpty)
                                  tx.entry.attributedMemberName.trim(),
                              ].join(' · ');

                              return Column(
                                children: <Widget>[
                                  InkWell(
                                    key: Key('breakdown_tx_${tx.entry.id}'),
                                    borderRadius: BorderRadius.circular(10),
                                    onTap: () async {
                                      await showTransactionDetailSheet(
                                        context,
                                        entry: tx.entry,
                                      );
                                      if (mounted) {
                                        ref.invalidate(
                                          spendingBreakdownEntriesProvider(
                                            _yearMonth,
                                          ),
                                        );
                                      }
                                    },
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                        vertical: 9,
                                      ),
                                      child: Row(
                                        children: <Widget>[
                                          Expanded(
                                            child: Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              children: <Widget>[
                                                Text(
                                                  note,
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: const TextStyle(
                                                    fontSize: 13.5,
                                                    fontWeight: FontWeight.w600,
                                                    color:
                                                        AppColors.textPrimary,
                                                  ),
                                                ),
                                                const SizedBox(height: 2),
                                                Text(
                                                  meta,
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: const TextStyle(
                                                    fontSize: 11.5,
                                                    color:
                                                        AppColors.textSecondary,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          Text(
                                            hideBalances
                                                ? '••••'
                                                : '-${PaisaFormatter.format(tx.amountPaisa, symbol: currencySymbol, locale: locale)}',
                                            style: const TextStyle(
                                              fontSize: 13.5,
                                              fontWeight: FontWeight.w700,
                                              color: AppColors.expenseRed,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                  if (idx < selectedBucket.items.length - 1)
                                    const Divider(height: 1),
                                ],
                              );
                            }),
                          ],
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
}

class _StatPill extends StatelessWidget {
  const _StatPill({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: AppColors.indigoStart.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: const TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w700,
          color: AppColors.indigoStart,
        ),
      ),
    );
  }
}
