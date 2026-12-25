import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/models/accounting_models.dart';
import '../../core/money/paisa_formatter.dart';
import '../../core/supabase/supabase_client_provider.dart';
import '../../core/theme/app_theme.dart';
import '../assets/account_card_colors.dart';
import '../onboarding/onboarding_repository.dart';
import 'category_trend_card.dart';
import '../transactions/transaction_detail_sheet.dart';
import '../transactions/transactions_repository.dart';
import 'dashboard_provider.dart';
import 'spending_breakdown_screen.dart';

class _AccountContribution {
  const _AccountContribution({
    required this.name,
    required this.amountPaisa,
    required this.color,
  });

  final String name;
  final int amountPaisa;
  final Color color;
}

/// Option 2 Category Transactions Detail Page:
/// Category Summary + Account-Wise Filter Pills + Vertical Timeline Ledger.
class CategoryTransactionsScreen extends ConsumerStatefulWidget {
  const CategoryTransactionsScreen({
    super.key,
    required this.yearMonth,
    required this.categoryName,
  });

  final String yearMonth;
  final String categoryName;

  @override
  ConsumerState<CategoryTransactionsScreen> createState() =>
      _CategoryTransactionsScreenState();
}

class _CategoryTransactionsScreenState
    extends ConsumerState<CategoryTransactionsScreen> {
  String? _selectedAccountName; // null => All accounts

  Color _resolveColorByAccountName(
    String name,
    Map<String, FamilyAccount> accountsByName,
  ) {
    final FamilyAccount? acc = accountsByName[name.trim()];
    if (acc != null) {
      return resolveAccountCardColor(acc);
    }
    return AppColors.indigoStart;
  }

  List<_AccountContribution> _buildAccountContributions(
    SpendingCategoryBucket bucket,
    Map<String, FamilyAccount> accountsByName,
  ) {
    final Map<String, int> totals = <String, int>{};
    for (final SpendingCategoryTxItem item in bucket.items) {
      if (!item.isTransferFee && item.entry.fundingSplits.length > 1) {
        for (final FundingSplitDetail split in item.entry.fundingSplits) {
          final String n = split.accountName.trim();
          if (n.isEmpty) continue;
          totals[n] = (totals[n] ?? 0) + split.amountPaisa;
        }
      } else {
        final String n = item.accountLabel.trim();
        if (n.isEmpty) continue;
        totals[n] = (totals[n] ?? 0) + item.amountPaisa;
      }
    }

    final List<_AccountContribution> list = totals.entries
        .map(
          (e) => _AccountContribution(
            name: e.key,
            amountPaisa: e.value,
            color: _resolveColorByAccountName(e.key, accountsByName),
          ),
        )
        .toList()
      ..sort((a, b) => b.amountPaisa.compareTo(a.amountPaisa));
    return list;
  }

  bool _matchesAccount(SpendingCategoryTxItem item, String accountName) {
    if (!item.isTransferFee && item.entry.fundingSplits.length > 1) {
      return item.entry.fundingSplits.any(
        (FundingSplitDetail s) => s.accountName.trim() == accountName,
      );
    }
    return item.accountLabel.trim() == accountName;
  }

  int _displayAmountForFilter(
    SpendingCategoryTxItem item,
    String? accountFilter,
  ) {
    if (accountFilter != null &&
        !item.isTransferFee &&
        item.entry.fundingSplits.length > 1) {
      return item.entry.fundingSplits
          .where((FundingSplitDetail s) => s.accountName.trim() == accountFilter)
          .fold<int>(0, (int sum, FundingSplitDetail s) => sum + s.amountPaisa);
    }
    return item.amountPaisa;
  }

  String _formatShortDate(DateTime d, AppStrings strings, AppLocale locale) {
    final String day =
        PaisaFormatter.toLocalizedDigits(d.day.toString(), locale);
    final String year =
        PaisaFormatter.toLocalizedDigits(d.year.toString(), locale);
    return '$day ${strings.monthName(d.month)} $year';
  }

  String _formatPct(double pct, AppLocale locale) {
    final String raw = pct > 0 && pct < 0.1
        ? '<0.1'
        : ((pct - pct.roundToDouble()).abs() < 0.05
            ? pct.round().toString()
            : pct.toStringAsFixed(1));
    return '${PaisaFormatter.toLocalizedDigits(raw, locale)}%';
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
    final Map<String, FamilyAccount> accountsByName = <String, FamilyAccount>{
      for (final FamilyAccount a in accounts) a.name.trim(): a,
    };
    final AsyncValue<List<JournalEntrySummary>> entriesAsync =
        ref.watch(spendingBreakdownEntriesProvider(widget.yearMonth));

    return Scaffold(
      key: const Key('category_transactions_screen'),
      backgroundColor: AppColors.canvasBottom,
      appBar: AppBar(
        backgroundColor: AppColors.headerFill,
        systemOverlayStyle: SystemUiOverlayStyle.light,
        foregroundColor: Colors.white,
        elevation: 0,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              widget.categoryName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: AppText.title,
                fontWeight: FontWeight.w700,
                color: Colors.white,
              ),
            ),
            Text(
              strings.formatMonthYear(widget.yearMonth),
              style: TextStyle(
                fontSize: AppText.small,
                color: Colors.white.withValues(alpha: 0.85),
              ),
            ),
          ],
        ),
      ),
      body: RefreshIndicator(
        color: AppColors.indigoStart,
        onRefresh: () => ref.refresh(
          spendingBreakdownEntriesProvider(widget.yearMonth).future,
        ),
        child: entriesAsync.when(
          loading: () => Center(
            child: CircularProgressIndicator(color: AppColors.indigoStart),
          ),
          error: (Object _, StackTrace _) => Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Icon(
                    Icons.error_outline_rounded,
                    color: AppColors.expenseRed,
                    size: 34,
                  ),
                  const SizedBox(height: 10),
                  Text(strings.genericError, textAlign: TextAlign.center),
                  const SizedBox(height: 12),
                  OutlinedButton(
                    onPressed: () => ref.invalidate(
                      spendingBreakdownEntriesProvider(widget.yearMonth),
                    ),
                    child: Text(strings.retry),
                  ),
                ],
              ),
            ),
          ),
          data: (List<JournalEntrySummary> entries) {
            final List<SpendingCategoryBucket> allBuckets =
                buildSpendingCategoryBuckets(
              entries: entries,
              accounts: accounts,
            );
            final SpendingCategoryBucket? bucket = allBuckets
                .cast<SpendingCategoryBucket?>()
                .firstWhere(
                  (SpendingCategoryBucket? b) =>
                      b?.categoryName == widget.categoryName,
                  orElse: () => null,
                );

            if (bucket == null || bucket.items.isEmpty) {
              return ListView(
                padding: const EdgeInsets.all(24),
                children: <Widget>[
                  Container(
                    padding: const EdgeInsets.all(24),
                    decoration: AppTheme.elevatedCardDecoration(radius: 20),
                    child: Text(
                      bn
                          ? 'এই মাসে এই খাতে কোনো লেনদেন পাওয়া যায়নি।'
                          : 'No transactions found for this category this month.',
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                  ),
                ],
              );
            }

            final List<_AccountContribution> contributions =
                _buildAccountContributions(bucket, accountsByName);
            final String? activeFilter = (_selectedAccountName != null &&
                    contributions.any((c) => c.name == _selectedAccountName))
                ? _selectedAccountName
                : null;
            final List<SpendingCategoryTxItem> visibleItems =
                activeFilter == null
                    ? bucket.items
                    : bucket.items
                        .where((i) => _matchesAccount(i, activeFilter))
                        .toList();

            return SingleChildScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 32),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  // Category Summary Card
                  Container(
                    key: const Key('cat_detail_summary_card'),
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: bucket.color.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(
                        color: bucket.color.withValues(alpha: 0.30),
                      ),
                    ),
                    child: Row(
                      children: <Widget>[
                        Container(
                          width: 42,
                          height: 42,
                          decoration: BoxDecoration(
                            color: bucket.color,
                            borderRadius: BorderRadius.circular(13),
                          ),
                          child: Icon(bucket.icon, color: Colors.white, size: 22),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Text(
                                bucket.categoryName,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: AppText.body,
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.textPrimary,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                bn
                                    ? 'মোট খরচের ${_formatPct(bucket.sharePercent, locale)} · ${PaisaFormatter.toLocalizedDigits(bucket.items.length.toString(), locale)}টি লেনদেন'
                                    : '${_formatPct(bucket.sharePercent, locale)} of total · ${bucket.items.length} ${bucket.items.length == 1 ? 'entry' : 'entries'}',
                                style: TextStyle(
                                  fontSize: AppText.small,
                                  color: AppColors.textSecondary,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            PaisaFormatter.format(
                              bucket.totalPaisa,
                              symbol: currencySymbol,
                              locale: locale,
                              hideAmount: hideBalances,
                            ),
                            style: TextStyle(
                              fontSize: AppText.title,
                              fontWeight: FontWeight.w800,
                              color: bucket.color,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),

                  // Account-Wise Filter Pills (Option 2)
                  if (contributions.isNotEmpty) ...<Widget>[
                    const SizedBox(height: 14),
                    Padding(
                      padding: const EdgeInsets.only(left: 2, bottom: 8),
                      child: Text(
                        bn
                            ? 'অ্যাকাউন্ট অনুযায়ী ফিল্টার'
                            : 'Filter by Account',
                        style: TextStyle(
                          fontSize: AppText.label,
                          fontWeight: FontWeight.w700,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: <Widget>[
                        _AccountFilterPill(
                          key: const Key('cat_detail_acc_pill_all'),
                          label: bn
                              ? 'সব (${PaisaFormatter.toLocalizedDigits(bucket.items.length.toString(), locale)})'
                              : 'All (${bucket.items.length})',
                          color: AppColors.indigoStart,
                          selected: activeFilter == null,
                          showDot: false,
                          onTap: () =>
                              setState(() => _selectedAccountName = null),
                        ),
                        ...contributions.map((_AccountContribution c) {
                          final bool sel = activeFilter == c.name;
                          final String amt = PaisaFormatter.format(
                            c.amountPaisa,
                            symbol: currencySymbol,
                            locale: locale,
                            hideAmount: hideBalances,
                          );
                          return _AccountFilterPill(
                            key: Key('cat_detail_acc_pill_${c.name}'),
                            label: '${c.name}: $amt',
                            color: c.color,
                            selected: sel,
                            showDot: true,
                            onTap: () =>
                                setState(() => _selectedAccountName = c.name),
                          );
                        }),
                      ],
                    ),
                  ],

                  if (accountsByName[widget.categoryName.trim()] != null) ...<Widget>[
                    const SizedBox(height: 12),
                    CategoryTrendCard(
                      accountId: accountsByName[widget.categoryName.trim()]!.id,
                      endMonth: widget.yearMonth,
                      color: bucket.color,
                      hideAmount: hideBalances,
                    ),
                  ],
                  const SizedBox(height: 16),

                  // Vertical Timeline Ledger (Option 2)
                  Column(
                    key: const Key('cat_detail_timeline'),
                    children: List<Widget>.generate(visibleItems.length, (int i) {
                      final SpendingCategoryTxItem tx = visibleItems[i];
                      final bool isLast = i == visibleItems.length - 1;
                      final String effectiveAcc = activeFilter ??
                          (tx.accountLabel.trim().isNotEmpty
                              ? tx.accountLabel.trim()
                              : '');
                      final Color dotColor = _resolveColorByAccountName(
                        effectiveAcc,
                        accountsByName,
                      );
                      final int showAmount =
                          _displayAmountForFilter(tx, activeFilter);
                      final String title =
                          tx.entry.description.trim().isNotEmpty
                              ? tx.entry.description.trim()
                              : (tx.isTransferFee
                                  ? (bn ? 'ট্রান্সফার ফি' : 'Transfer Fee')
                                  : bucket.categoryName);
                      final String meta = <String>[
                        _formatShortDate(tx.entry.entryDate, strings, locale),
                        if (effectiveAcc.isNotEmpty) effectiveAcc,
                        if (tx.entry.attributedMemberName.trim().isNotEmpty)
                          tx.entry.attributedMemberName.trim(),
                      ].join(' · ');

                      return IntrinsicHeight(
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: <Widget>[
                            // Timeline Rail
                            SizedBox(
                              width: 22,
                              child: Column(
                                children: <Widget>[
                                  const SizedBox(height: 14),
                                  Container(
                                    width: 11,
                                    height: 11,
                                    decoration: BoxDecoration(
                                      color: dotColor,
                                      shape: BoxShape.circle,
                                      border: Border.all(
                                        color: Colors.white,
                                        width: 1.5,
                                      ),
                                      boxShadow: <BoxShadow>[
                                        BoxShadow(
                                          color: dotColor.withValues(alpha: 0.35),
                                          blurRadius: 4,
                                        ),
                                      ],
                                    ),
                                  ),
                                  if (!isLast)
                                    Expanded(
                                      child: Container(
                                        width: 2,
                                        margin: const EdgeInsets.symmetric(
                                          vertical: 4,
                                        ),
                                        color: AppColors.borderSubtle,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            // Transaction Card
                            Expanded(
                              child: Padding(
                                padding: EdgeInsets.only(
                                  bottom: isLast ? 0 : 10,
                                ),
                                child: Material(
                                  color: Colors.transparent,
                                  child: InkWell(
                                    key: Key('cat_timeline_tx_${tx.entry.id}'),
                                    borderRadius: BorderRadius.circular(16),
                                    onTap: () async {
                                      await showTransactionDetailSheet(
                                        context,
                                        entry: tx.entry,
                                      );
                                      if (mounted) {
                                        ref.invalidate(
                                          spendingBreakdownEntriesProvider(
                                            widget.yearMonth,
                                          ),
                                        );
                                      }
                                    },
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 13,
                                        vertical: 11,
                                      ),
                                      decoration:
                                          AppTheme.elevatedCardDecoration(
                                        radius: 16,
                                      ),
                                      child: Row(
                                        children: <Widget>[
                                          Expanded(
                                            child: Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              children: <Widget>[
                                                Text(
                                                  title,
                                                  maxLines: 2,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: TextStyle(
                                                    fontSize: AppText.body,
                                                    fontWeight: FontWeight.w700,
                                                    color:
                                                        AppColors.textPrimary,
                                                  ),
                                                ),
                                                const SizedBox(height: 3),
                                                Text(
                                                  meta,
                                                  maxLines: 2,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: TextStyle(
                                                    fontSize: AppText.small,
                                                    color:
                                                        AppColors.textSecondary,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                          const SizedBox(width: 10),
                                          Text(
                                            hideBalances
                                                ? '••••'
                                                : '-${PaisaFormatter.format(showAmount, symbol: currencySymbol, locale: locale)}',
                                            style: TextStyle(
                                              fontSize: AppText.body,
                                              fontWeight: FontWeight.w800,
                                              color: AppColors.expenseRed,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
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
          },
        ),
      ),
    );
  }
}

class _AccountFilterPill extends StatelessWidget {
  const _AccountFilterPill({
    super.key,
    required this.label,
    required this.color,
    required this.selected,
    required this.showDot,
    required this.onTap,
  });

  final String label;
  final Color color;
  final bool selected;
  final bool showDot;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(999),
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 130),
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
        decoration: BoxDecoration(
          color: selected ? AppColors.filled(color) : AppColors.cardWhite,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: selected ? AppColors.filled(color) : color.withValues(alpha: 0.40),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            if (showDot) ...<Widget>[
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  color: selected ? Colors.white : color,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 6),
            ],
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: AppText.small,
                  fontWeight: FontWeight.w600,
                  color: selected ? Colors.white : AppColors.textPrimary,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
