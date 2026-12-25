import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../export/export_sheet.dart';
import '../offline/offline_sync.dart';
import '../../core/l10n/app_strings.dart';
import '../../core/models/accounting_models.dart';
import '../../core/money/paisa_formatter.dart';
import '../../core/supabase/supabase_client_provider.dart';
import '../../core/theme/app_theme.dart';
import '../assets/account_card_colors.dart';
import '../assets/account_statement_screen.dart';
import '../dashboard/dashboard_provider.dart';
import '../onboarding/onboarding_repository.dart';
import '../reconciliation/daily_cash_reconciliation_screen.dart';
import '../reports/reports_repository.dart';
import 'transaction_detail_sheet.dart';
import 'transactions_calendar_screen.dart';
import 'transactions_repository.dart';

/// Date-grouped Transactions ledger screen with segmented type filters,
/// search, month picker, member filter chips, and detail/edit/void sheet.
class TransactionsScreen extends ConsumerStatefulWidget {
  const TransactionsScreen({super.key});

  @override
  ConsumerState<TransactionsScreen> createState() => _TransactionsScreenState();
}

class _TransactionsScreenState extends ConsumerState<TransactionsScreen> {
  late final TextEditingController _searchController;

  @override
  void initState() {
    super.initState();
    _searchController = TextEditingController(
      text: ref.read(transactionFilterProvider).searchQuery,
    );
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  String _formatDateHeader(
    DateTime date,
    AppStrings strings,
    AppLocale locale,
  ) {
    final DateTime now = DateTime.now();
    final DateTime today = DateTime(now.year, now.month, now.day);
    final DateTime yesterday = today.subtract(const Duration(days: 1));
    final DateTime target = DateTime(date.year, date.month, date.day);

    if (target == today) {
      return strings.today;
    }
    if (target == yesterday) {
      return strings.yesterday;
    }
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

  List<_DateGroup> _groupByDate(List<JournalEntrySummary> entries) {
    final Map<DateTime, List<JournalEntrySummary>> buckets =
        <DateTime, List<JournalEntrySummary>>{};
    final List<DateTime> orderedDays = <DateTime>[];

    for (final JournalEntrySummary entry in entries) {
      final DateTime day = DateTime(
        entry.entryDate.year,
        entry.entryDate.month,
        entry.entryDate.day,
      );
      final List<JournalEntrySummary>? existing = buckets[day];
      if (existing == null) {
        buckets[day] = <JournalEntrySummary>[entry];
        orderedDays.add(day);
      } else {
        existing.add(entry);
      }
    }

    orderedDays.sort((DateTime a, DateTime b) => b.compareTo(a));
    return orderedDays
        .map((DateTime d) => _DateGroup(date: d, entries: buckets[d]!))
        .toList();
  }

  @override
  Widget build(BuildContext context) {
    final AppLocale locale = ref.watch(appLocaleProvider);
    final AppStrings strings = AppStrings.of(locale);
    final TransactionFilter filter = ref.watch(transactionFilterProvider);
    final bool hideBalances = ref.watch(privacyHideBalancesProvider);
    final ActiveFamilyContext? membership = ref
        .watch(currentMembershipProvider)
        .value;
    final AsyncValue<FamilyLedgerMetadata> metadataAsync = ref.watch(
      familyLedgerMetadataProvider,
    );
    final AsyncValue<List<JournalEntrySummary>> entriesAsync = ref.watch(
      transactionsListProvider,
    );

    final String currencySymbol = membership?.family.currencySymbol ?? r'$';
    final List<FamilyMember> members =
        metadataAsync.value?.members ?? const <FamilyMember>[];
    final List<FamilyAccount> accounts =
        metadataAsync.value?.accounts ?? const <FamilyAccount>[];
    final List<FamilyAccount> filterableAccounts = sortAccountsBankMfsCash(
      accounts.where(
        (FamilyAccount a) =>
            !a.isSystem &&
            (a.accountType == AccountType.asset ||
                a.accountType == AccountType.liability) &&
            (!a.isArchived || a.balancePaisa != 0),
      ),
    );
    final FamilyAccount? selectedAccount = filter.accountId == null
        ? null
        : filterableAccounts.cast<FamilyAccount?>().firstWhere(
            (FamilyAccount? a) => a?.id == filter.accountId,
            orElse: () => null,
          );

    return SafeArea(
      bottom: false,
      child: RefreshIndicator(
        color: AppColors.indigoStart,
        onRefresh: () {
          ref.invalidate(dashboardSummaryProvider);
          ref.invalidate(monthlyReportProvider);
          ref.invalidate(periodReportProvider);
          return Future.wait<void>(<Future<void>>[
            ref.refresh(familyLedgerMetadataProvider.future),
            ref.refresh(transactionsListProvider.future),
          ]);
        },
        child: SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 112),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              _TransactionsHeader(
                title: strings.navTransactions,
                reconcileLabel: strings.reconcileQuickAction,
                onOpenCalendar: () => Navigator.of(context).push<void>(
                  MaterialPageRoute<void>(
                    builder: (_) => const TransactionsCalendarScreen(),
                  ),
                ),
                onOpenExport: () => showExportSheet(context),
                monthLabel: strings.formatMonthYear(filter.yearMonth),
                onPreviousMonth: () => ref
                    .read(transactionFilterProvider.notifier)
                    .previousMonth(),
                onNextMonth: () =>
                    ref.read(transactionFilterProvider.notifier).nextMonth(),
                onOpenReconcile: () {
                  final GoRouter? router = GoRouter.maybeOf(context);
                  if (router != null) {
                    context.push('/reconcile-cash');
                  } else {
                    Navigator.of(context).push<void>(
                      MaterialPageRoute<void>(
                        builder: (_) => const DailyCashReconciliationScreen(),
                      ),
                    );
                  }
                },
                isBengali: strings.isBengali,
              ),
              const SizedBox(height: 12),
              const OfflineQueueBanner(),
              _SegmentedTypeFilterBar(
                selectedKind: filter.txKind,
                strings: strings,
                onChanged: (TxKind? kind) => ref
                    .read(transactionFilterProvider.notifier)
                    .setTxKind(kind),
              ),
              const SizedBox(height: 12),
              Row(
                children: <Widget>[
                  Expanded(
                    child: TextField(
                      key: const Key('tx_search_input'),
                      controller: _searchController,
                      onChanged: (String value) => ref
                          .read(transactionFilterProvider.notifier)
                          .setSearchQuery(value),
                      decoration: InputDecoration(
                        hintText: strings.searchHint,
                        prefixIcon: Icon(
                          Icons.search_rounded,
                          color: AppColors.textSecondary,
                        ),
                        suffixIcon: filter.searchQuery.isNotEmpty
                            ? IconButton(
                                key: const Key('tx_search_clear'),
                                onPressed: () {
                                  _searchController.clear();
                                  ref
                                      .read(transactionFilterProvider.notifier)
                                      .setSearchQuery('');
                                },
                                icon: const Icon(Icons.close_rounded, size: 18),
                              )
                            : null,
                      ),
                    ),
                  ),
                  if (members.length > 1 ||
                      filterableAccounts.isNotEmpty) ...<Widget>[
                    const SizedBox(width: 8),
                    _FilterButton(
                      count:
                          (filter.memberId == null ? 0 : 1) +
                          (filter.accountId == null ? 0 : 1),
                      tooltip: strings.isBengali ? 'ফিল্টার' : 'Filter',
                      onTap: () => _openFilters(
                        members.length > 1 ? members : const <FamilyMember>[],
                        filterableAccounts,
                        strings,
                      ),
                    ),
                  ],
                ],
              ),
              if (filter.memberId != null ||
                  selectedAccount != null) ...<Widget>[
                const SizedBox(height: 4),
                Wrap(
                  spacing: 8,
                  children: <Widget>[
                    if (filter.memberId != null)
                      InputChip(
                        key: const Key('tx_active_member_chip'),
                        label: Text(
                          members
                                  .where(
                                    (FamilyMember m) => m.id == filter.memberId,
                                  )
                                  .firstOrNull
                                  ?.displayName ??
                              '',
                        ),
                        onDeleted: () => ref
                            .read(transactionFilterProvider.notifier)
                            .setMemberId(null),
                      ),
                    if (selectedAccount != null)
                      InputChip(
                        key: const Key('tx_active_account_chip'),
                        label: Text(selectedAccount.name),
                        onDeleted: () => ref
                            .read(transactionFilterProvider.notifier)
                            .setAccountId(null),
                      ),
                  ],
                ),
              ],
              if (selectedAccount != null && entriesAsync.hasValue) ...<Widget>[
                const SizedBox(height: 10),
                _AccountFilterSummaryStrip(
                  account: selectedAccount,
                  entries: entriesAsync.value!,
                  strings: strings,
                  locale: locale,
                  currencySymbol: currencySymbol,
                  hideAmount: hideBalances,
                  onOpenStatement: () {
                    final GoRouter? router = GoRouter.maybeOf(context);
                    if (router != null) {
                      router.push(
                        '/accounts/${selectedAccount.id}/statement?month=${filter.yearMonth}',
                      );
                    } else {
                      Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => AccountStatementScreen(
                            accountId: selectedAccount.id,
                            initialYearMonth: filter.yearMonth,
                          ),
                        ),
                      );
                    }
                  },
                ),
              ],
              const SizedBox(height: 16),
              ..._buildBody(
                context: context,
                entriesAsync: entriesAsync,
                accounts: accounts,
                selectedAccount: selectedAccount,
                strings: strings,
                locale: locale,
                currencySymbol: currencySymbol,
                hideAmount: hideBalances,
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _openFilters(
    List<FamilyMember> members,
    List<FamilyAccount> accounts,
    AppStrings strings,
  ) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: AppColors.cardWhite,
      builder: (_) =>
          _FilterSheet(members: members, accounts: accounts, strings: strings),
    );
  }

  List<Widget> _buildBody({
    required BuildContext context,
    required AsyncValue<List<JournalEntrySummary>> entriesAsync,
    required List<FamilyAccount> accounts,
    required FamilyAccount? selectedAccount,
    required AppStrings strings,
    required AppLocale locale,
    required String currencySymbol,
    required bool hideAmount,
  }) {
    if (entriesAsync.hasValue) {
      final List<JournalEntrySummary> entries = entriesAsync.value!;
      if (entries.isEmpty) {
        return <Widget>[
          Container(
            padding: const EdgeInsets.all(24),
            decoration: AppTheme.elevatedCardDecoration(radius: 22),
            child: Column(
              children: <Widget>[
                Container(
                  width: 52,
                  height: 52,
                  decoration: BoxDecoration(
                    color: AppColors.indigoStart.withValues(alpha: 0.10),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    Icons.receipt_long_rounded,
                    color: AppColors.indigoStart,
                    size: 26,
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  strings.noEntriesYet,
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ],
            ),
          ),
        ];
      }

      final List<_DateGroup> groups = _groupByDate(entries);
      return List<Widget>.generate(groups.length, (int groupIndex) {
        final _DateGroup group = groups[groupIndex];
        return Padding(
          padding: EdgeInsets.only(
            bottom: groupIndex < groups.length - 1 ? 16 : 0,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              _DayTotalsHeader(
                key: Key('day_totals_${group.date.toIso8601String()}'),
                label: _formatDateHeader(group.date, strings, locale),
                entries: group.entries,
                currencySymbol: currencySymbol,
                locale: locale,
                strings: strings,
                hideAmount: hideAmount,
              ),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 8,
                ),
                decoration: AppTheme.elevatedCardDecoration(radius: 22),
                child: Column(
                  children: List<Widget>.generate(group.entries.length, (
                    int index,
                  ) {
                    final JournalEntrySummary entry = group.entries[index];
                    return Column(
                      children: <Widget>[
                        _TransactionLedgerRow(
                          entry: entry,
                          categoryGroup: findCategoryGroupForEntry(
                            entry,
                            accounts,
                          ),
                          isFilteredLiability:
                              selectedAccount?.accountType ==
                              AccountType.liability,
                          currencySymbol: currencySymbol,
                          locale: locale,
                          hideAmount: hideAmount,
                          onTap: () =>
                              showTransactionDetailSheet(context, entry: entry),
                        ),
                        if (index < group.entries.length - 1)
                          const Divider(height: 1),
                      ],
                    );
                  }),
                ),
              ),
            ],
          ),
        );
      });
    }

    if (entriesAsync.hasError) {
      return <Widget>[
        Container(
          padding: const EdgeInsets.all(22),
          decoration: AppTheme.elevatedCardDecoration(radius: 22),
          child: Column(
            children: <Widget>[
              Icon(
                Icons.cloud_off_rounded,
                color: AppColors.expenseRed,
                size: 32,
              ),
              const SizedBox(height: 10),
              Text(
                strings.genericError,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodyMedium
                    ?.copyWith(color: AppColors.textPrimary),
              ),
              const SizedBox(height: 14),
              FilledButton.icon(
                onPressed: () => ref.invalidate(transactionsListProvider),
                icon: const Icon(Icons.refresh_rounded, size: 18),
                label: Text(strings.retry),
              ),
            ],
          ),
        ),
      ];
    }

    return <Widget>[
      Container(
        padding: const EdgeInsets.all(24),
        decoration: AppTheme.elevatedCardDecoration(radius: 22),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: <Widget>[
            const SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            const SizedBox(width: 12),
            Text(
              strings.loading,
              style: Theme.of(context).textTheme.bodyMedium,
            ),
          ],
        ),
      ),
    ];
  }
}

/// Date heading for one day of transactions with that day's total expense
/// (and income, when there is any) highlighted on the right. Totals follow the
/// active member/type/search filters because they sum the visible entries.
class _DayTotalsHeader extends StatelessWidget {
  const _DayTotalsHeader({
    super.key,
    required this.label,
    required this.entries,
    required this.currencySymbol,
    required this.locale,
    required this.strings,
    required this.hideAmount,
  });

  final String label;
  final List<JournalEntrySummary> entries;
  final String currencySymbol;
  final AppLocale locale;
  final AppStrings strings;
  final bool hideAmount;

  @override
  Widget build(BuildContext context) {
    int expense = 0;
    int income = 0;
    for (final JournalEntrySummary e in entries) {
      if (e.status != EntryStatus.posted) continue;
      if (e.txKind == TxKind.expense) {
        expense += e.amountPaisa;
      } else if (e.txKind == TxKind.income) {
        income += e.amountPaisa;
      }
    }
    String money(int paisa) => PaisaFormatter.format(
      paisa,
      symbol: currencySymbol,
      locale: locale,
      hideAmount: hideAmount,
    );

    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 0, 0, 8),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: <Widget>[
          Flexible(
            flex: 4,
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: AppText.body,
                fontWeight: FontWeight.w700,
                color: AppColors.textSecondary,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Flexible(
            flex: 5,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerRight,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  if (income > 0) ...<Widget>[
                    _DayTotalPill(
                      key: const Key('day_total_income'),
                      label: strings.isBengali ? 'আয়' : 'Income',
                      value: money(income),
                      color: AppColors.incomeGreen,
                    ),
                    const SizedBox(width: 6),
                  ],
                  if (expense > 0 || income == 0)
                    _DayTotalPill(
                      key: const Key('day_total_expense'),
                      label: strings.isBengali ? 'মোট খরচ' : 'Total spent',
                      value: money(expense),
                      color: AppColors.expenseRed,
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _DayTotalPill extends StatelessWidget {
  const _DayTotalPill({
    super.key,
    required this.label,
    required this.value,
    required this.color,
  });

  final String label;
  final String value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.25)),
      ),
      child: Text.rich(
        TextSpan(
          children: <InlineSpan>[
            TextSpan(
              text: '$label ',
              style: TextStyle(
                fontSize: AppText.small,
                fontWeight: FontWeight.w600,
                color: color,
              ),
            ),
            TextSpan(
              text: value,
              style: TextStyle(
                fontSize: AppText.body,
                fontWeight: FontWeight.w800,
                color: color,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DateGroup {
  const _DateGroup({required this.date, required this.entries});

  final DateTime date;
  final List<JournalEntrySummary> entries;
}

class _TransactionsHeader extends StatelessWidget {
  const _TransactionsHeader({
    required this.title,
    required this.reconcileLabel,
    required this.monthLabel,
    required this.onPreviousMonth,
    required this.onNextMonth,
    required this.onOpenReconcile,
    required this.isBengali,
    this.onOpenCalendar,
    this.onOpenExport,
  });

  final String title;
  final String reconcileLabel;
  final String monthLabel;
  final VoidCallback onPreviousMonth;
  final VoidCallback onNextMonth;
  final VoidCallback onOpenReconcile;
  final bool isBengali;
  final VoidCallback? onOpenCalendar;
  final VoidCallback? onOpenExport;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          children: <Widget>[
            Expanded(
              child: Text(
                title,
                style: Theme.of(context).textTheme.titleLarge,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (onOpenCalendar != null)
              IconButton(
                key: const Key('transactions_calendar_btn'),
                tooltip: isBengali ? 'খরচের ক্যালেন্ডার' : 'Spending calendar',
                onPressed: onOpenCalendar,
                icon: Icon(
                  Icons.calendar_month_rounded,
                  color: AppColors.indigoStart,
                ),
              ),
            if (onOpenExport != null)
              IconButton(
                key: const Key('transactions_export_btn'),
                tooltip: isBengali
                    ? 'এক্সেল / CSV এক্সপোর্ট'
                    : 'Excel / CSV export',
                onPressed: onOpenExport,
                icon: Icon(
                  Icons.table_chart_outlined,
                  color: AppColors.indigoStart,
                ),
              ),
            const SizedBox(width: 8),
            Material(
              color: AppColors.cardWhite,
              borderRadius: BorderRadius.circular(999),
              child: InkWell(
                key: const Key('transactions_reconcile_btn'),
                borderRadius: BorderRadius.circular(999),
                onTap: onOpenReconcile,
                child: Container(
                  constraints: const BoxConstraints(minHeight: 44),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 11,
                    vertical: 7,
                  ),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(
                      color: AppColors.indigoStart.withValues(alpha: 0.28),
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Icon(
                        Icons.fact_check_outlined,
                        size: 16,
                        color: AppColors.indigoStart,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        reconcileLabel,
                        style: TextStyle(
                          fontSize: AppText.label,
                          fontWeight: FontWeight.w600,
                          color: AppColors.indigoStart,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Align(
          alignment: Alignment.centerLeft,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            decoration: BoxDecoration(
              color: AppColors.cardWhite,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: AppColors.borderSubtle),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                IconButton(
                  key: const Key('tx_prev_month_button'),
                  onPressed: onPreviousMonth,
                  tooltip: isBengali ? 'আগের মাস' : 'Previous month',
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(
                    minWidth: 44,
                    minHeight: 44,
                  ),
                  icon: const Icon(Icons.chevron_left_rounded, size: 20),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: Text(
                    monthLabel,
                    style: TextStyle(
                      fontSize: AppText.label,
                      fontWeight: FontWeight.w600,
                      color: AppColors.textPrimary,
                    ),
                  ),
                ),
                IconButton(
                  key: const Key('tx_next_month_button'),
                  onPressed: onNextMonth,
                  tooltip: isBengali ? 'পরের মাস' : 'Next month',
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(
                    minWidth: 44,
                    minHeight: 44,
                  ),
                  icon: const Icon(Icons.chevron_right_rounded, size: 20),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _SegmentedTypeFilterBar extends StatelessWidget {
  const _SegmentedTypeFilterBar({
    required this.selectedKind,
    required this.strings,
    required this.onChanged,
  });

  final TxKind? selectedKind;
  final AppStrings strings;
  final ValueChanged<TxKind?> onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: AppColors.cardWhite,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: AppColors.borderSubtle),
      ),
      child: Row(
        children: <Widget>[
          _TypeFilterPill(
            key: const Key('tx_filter_all'),
            label: strings.filterAll,
            selected: selectedKind == null,
            onTap: () => onChanged(null),
          ),
          _TypeFilterPill(
            key: const Key('tx_filter_income'),
            label: strings.filterIncome,
            selected: selectedKind == TxKind.income,
            onTap: () => onChanged(TxKind.income),
          ),
          _TypeFilterPill(
            key: const Key('tx_filter_expense'),
            label: strings.filterExpense,
            selected: selectedKind == TxKind.expense,
            onTap: () => onChanged(TxKind.expense),
          ),
          _TypeFilterPill(
            key: const Key('tx_filter_transfer'),
            label: strings.filterTransfer,
            selected: selectedKind == TxKind.transfer,
            onTap: () => onChanged(TxKind.transfer),
          ),
        ],
      ),
    );
  }
}

class _TypeFilterPill extends StatelessWidget {
  const _TypeFilterPill({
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
    return Expanded(
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          constraints: const BoxConstraints(minHeight: 44),
          padding: const EdgeInsets.symmetric(vertical: 9),
          decoration: BoxDecoration(
            color: selected ? AppColors.brandFill : Colors.transparent,
            borderRadius: BorderRadius.circular(999),
          ),
          alignment: Alignment.center,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              label,
              maxLines: 1,
              style: TextStyle(
                fontSize: AppText.label,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                color: selected ? Colors.white : AppColors.textSecondary,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _FilterButton extends StatelessWidget {
  const _FilterButton({
    required this.count,
    required this.tooltip,
    required this.onTap,
  });

  final int count;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Badge(
      isLabelVisible: count > 0,
      label: Text('$count'),
      backgroundColor: AppColors.brandFill,
      child: IconButton(
        key: const Key('tx_filter_button'),
        tooltip: tooltip,
        onPressed: onTap,
        style: IconButton.styleFrom(
          minimumSize: const Size(52, 52),
          backgroundColor: AppColors.heroButton,
          side: BorderSide(color: AppColors.borderSubtle),
        ),
        icon: Icon(Icons.tune_rounded, color: AppColors.indigoStart),
      ),
    );
  }
}

/// Member and account choice, applied as soon as it is tapped.
class _FilterSheet extends ConsumerWidget {
  const _FilterSheet({
    required this.members,
    required this.accounts,
    required this.strings,
  });

  final List<FamilyMember> members;
  final List<FamilyAccount> accounts;
  final AppStrings strings;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final TransactionFilter filter = ref.watch(transactionFilterProvider);
    final bool bn = strings.isBengali;
    final TextStyle? title = Theme.of(context).textTheme.titleMedium;
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.75,
        ),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              if (members.isNotEmpty) ...<Widget>[
                Text(bn ? 'সদস্য' : 'Member', style: title),
                const SizedBox(height: 4),
                _MemberFilterStrip(
                  members: members,
                  selectedMemberId: filter.memberId,
                  strings: strings,
                  onSelected: (String? id) => ref
                      .read(transactionFilterProvider.notifier)
                      .setMemberId(id),
                ),
                const SizedBox(height: 12),
              ],
              if (accounts.isNotEmpty) ...<Widget>[
                Text(bn ? 'অ্যাকাউন্ট' : 'Account', style: title),
                const SizedBox(height: 4),
                _AccountFilterStrip(
                  accounts: accounts,
                  selectedAccountId: filter.accountId,
                  strings: strings,
                  onSelected: (String? id) => ref
                      .read(transactionFilterProvider.notifier)
                      .setAccountId(id),
                ),
                const SizedBox(height: 16),
              ],
              FilledButton(
                key: const Key('tx_filter_done'),
                onPressed: () => Navigator.of(context).pop(),
                child: Text(bn ? 'দেখুন' : 'Show'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MemberFilterStrip extends StatelessWidget {
  const _MemberFilterStrip({
    required this.members,
    required this.selectedMemberId,
    required this.strings,
    required this.onSelected,
  });

  final List<FamilyMember> members;
  final String? selectedMemberId;
  final AppStrings strings;
  final ValueChanged<String?> onSelected;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 8,
      children: <Widget>[
        _MemberFilterChip(
          label: strings.isBengali ? 'সব সদস্য' : 'All Members',
          selected: selectedMemberId == null,
          onTap: () => onSelected(null),
        ),
        ...members.map((FamilyMember member) {
          return _MemberFilterChip(
            label: member.isActive
                ? member.displayName
                : '${member.displayName} ${strings.formerMemberTag}',
            selected: selectedMemberId == member.id,
            onTap: () => onSelected(member.id),
          );
        }),
      ],
    );
  }
}

class _MemberFilterChip extends StatelessWidget {
  const _MemberFilterChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(999),
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 44),
        child: Center(
          widthFactor: 1,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              color: selected ? AppColors.brandFill : AppColors.cardWhite,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(
                color: selected
                    ? AppColors.indigoStart
                    : AppColors.borderSubtle,
              ),
            ),
            child: Text(
              label,
              style: TextStyle(
                fontSize: AppText.small,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                color: selected ? Colors.white : AppColors.textPrimary,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _TransactionLedgerRow extends StatelessWidget {
  const _TransactionLedgerRow({
    required this.entry,
    required this.categoryGroup,
    this.isFilteredLiability = false,
    required this.currencySymbol,
    required this.locale,
    required this.hideAmount,
    required this.onTap,
  });

  final JournalEntrySummary entry;
  final String? categoryGroup;
  final bool isFilteredLiability;
  final String currencySymbol;
  final AppLocale locale;
  final bool hideAmount;
  final VoidCallback onTap;

  String _title() {
    if ((entry.txKind == TxKind.transfer ||
            entry.txKind == TxKind.loanBorrow ||
            entry.txKind == TxKind.loanRepayment) &&
        entry.primaryAccountName.isNotEmpty &&
        entry.secondaryAccountName.isNotEmpty) {
      return '${entry.primaryAccountName} → ${entry.secondaryAccountName}';
    }
    if (entry.primaryAccountName.isNotEmpty) {
      return entry.primaryAccountName;
    }
    return entry.description;
  }

  @override
  Widget build(BuildContext context) {
    final style = txEntryVisualStyle(entry, categoryGroup: categoryGroup);
    final ({String text, Color color}) amountDisplay;
    if (entry.accountDeltaPaisa != null) {
      final int delta = entry.accountDeltaPaisa!;
      final bool isPositive = delta >= 0;
      final Color deltaColor = hideAmount
          ? AppColors.textSecondary
          : (isFilteredLiability
                ? (isPositive ? AppColors.expenseRed : AppColors.incomeGreen)
                : (isPositive ? AppColors.incomeGreen : AppColors.expenseRed));
      final String formatted = hideAmount
          ? '••••'
          : '${isPositive ? '+' : '-'}${PaisaFormatter.format(delta.abs(), symbol: currencySymbol, locale: locale)}';
      amountDisplay = (text: formatted, color: deltaColor);
    } else {
      amountDisplay = formatTransactionAmount(
        entry,
        symbol: currencySymbol,
        locale: locale,
        hideAmount: hideAmount,
      );
    }
    final String desc = entry.description.trim();
    final String accountHint =
        (entry.txKind == TxKind.expense || entry.txKind == TxKind.income) &&
            entry.secondaryAccountName.isNotEmpty
        ? entry.secondaryAccountName
        : '';
    final String detailText = <String>[
      if (accountHint.isNotEmpty) accountHint,
      if (desc.isNotEmpty) desc,
    ].join(' · ');

    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Row(
          children: <Widget>[
            Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(
                color: style.bg,
                shape: BoxShape.circle,
              ),
              child: Icon(style.icon, color: style.fg, size: 20),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Expanded(
                        child: Text(
                          _title(),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: AppText.body,
                            fontWeight: FontWeight.w600,
                            color: AppColors.textPrimary,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        amountDisplay.text,
                        style: TextStyle(
                          fontSize: AppText.title,
                          fontWeight: FontWeight.w700,
                          color: amountDisplay.color,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 3),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      if (entry.attributedMemberName
                          .trim()
                          .isNotEmpty) ...<Widget>[
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 120),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: AppColors.indigoStart.withValues(
                                alpha: 0.09,
                              ),
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              entry.attributedMemberName.trim(),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: AppText.caption,
                                fontWeight: FontWeight.w600,
                                color: AppColors.indigoStart,
                              ),
                            ),
                          ),
                        ),
                        if (detailText.isNotEmpty) const SizedBox(width: 6),
                      ],
                      Expanded(
                        child: Text(
                          detailText,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: AppText.small,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (entry.txKind == TxKind.transfer &&
                      entry.feePaisa > 0) ...<Widget>[
                    const SizedBox(height: 2),
                    Align(
                      alignment: Alignment.centerRight,
                      child: Text(
                        '+${PaisaFormatter.format(entry.feePaisa, symbol: currencySymbol, locale: locale, hideAmount: hideAmount)} ${locale == AppLocale.bn ? 'ফি' : 'fee'}',
                        key: Key('tx_row_fee_${entry.id}'),
                        style: TextStyle(
                          fontSize: AppText.caption,
                          fontWeight: FontWeight.w600,
                          color: AppColors.expenseRed,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _AccountFilterStrip extends StatelessWidget {
  const _AccountFilterStrip({
    required this.accounts,
    required this.selectedAccountId,
    required this.strings,
    required this.onSelected,
  });

  final List<FamilyAccount> accounts;
  final String? selectedAccountId;
  final AppStrings strings;
  final ValueChanged<String?> onSelected;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 8,
      children: <Widget>[
        _AccountFilterChip(
          key: const Key('account_filter_chip_all'),
          label: strings.allAccounts,
          icon: Icons.account_balance_wallet_outlined,
          selected: selectedAccountId == null,
          onTap: () => onSelected(null),
        ),
        ...accounts.map((FamilyAccount account) {
          return _AccountFilterChip(
            key: Key('account_filter_chip_${account.id}'),
            label: account.name,
            icon: account.subtype == AccountSubtype.bank
                ? Icons.account_balance_rounded
                : account.subtype == AccountSubtype.creditCard
                ? Icons.credit_card_rounded
                : account.subtype == AccountSubtype.mfs
                ? Icons.phone_android_rounded
                : Icons.payments_outlined,
            selected: selectedAccountId == account.id,
            onTap: () => onSelected(account.id),
          );
        }),
      ],
    );
  }
}

class _AccountFilterChip extends StatelessWidget {
  const _AccountFilterChip({
    super.key,
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(999),
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 44),
        child: Center(
          widthFactor: 1,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
            decoration: BoxDecoration(
              color: selected ? AppColors.brandFill : AppColors.cardWhite,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(
                color: selected
                    ? AppColors.indigoStart
                    : AppColors.borderSubtle,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Icon(
                  icon,
                  size: 14,
                  color: selected ? Colors.white : AppColors.textSecondary,
                ),
                const SizedBox(width: 5),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: AppText.small,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    color: selected ? Colors.white : AppColors.textPrimary,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _AccountFilterSummaryStrip extends StatelessWidget {
  const _AccountFilterSummaryStrip({
    required this.account,
    required this.entries,
    required this.strings,
    required this.locale,
    required this.currencySymbol,
    required this.hideAmount,
    required this.onOpenStatement,
  });

  final FamilyAccount account;
  final List<JournalEntrySummary> entries;
  final AppStrings strings;
  final AppLocale locale;
  final String currencySymbol;
  final bool hideAmount;
  final VoidCallback onOpenStatement;

  @override
  Widget build(BuildContext context) {
    final bool isLiability = account.accountType == AccountType.liability;
    int totalIn = 0;
    int totalOut = 0;
    for (final JournalEntrySummary e in entries) {
      final int delta = e.accountDeltaPaisa ?? 0;
      if (delta > 0) {
        totalIn += delta;
      } else if (delta < 0) {
        totalOut += -delta;
      }
    }

    final String inLabel = isLiability
        ? strings.statementTotalCharges
        : strings.statementTotalIn;
    final String outLabel = isLiability
        ? strings.statementTotalPaid
        : strings.statementTotalOut;
    final Color inColor = isLiability
        ? AppColors.expenseRed
        : AppColors.incomeGreen;
    final Color outColor = isLiability
        ? AppColors.incomeGreen
        : AppColors.expenseRed;

    return Container(
      key: const Key('account_filter_summary_strip'),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: AppTheme.elevatedCardDecoration(radius: 16),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  inLabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: AppText.caption,
                    color: AppColors.textSecondary,
                  ),
                ),
                const SizedBox(height: 2),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    hideAmount
                        ? '••••'
                        : '+${PaisaFormatter.format(totalIn, symbol: currencySymbol, locale: locale)}',
                    style: TextStyle(
                      fontSize: AppText.body,
                      fontWeight: FontWeight.w700,
                      color: inColor,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  outLabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: AppText.caption,
                    color: AppColors.textSecondary,
                  ),
                ),
                const SizedBox(height: 2),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    hideAmount
                        ? '••••'
                        : '-${PaisaFormatter.format(totalOut, symbol: currencySymbol, locale: locale)}',
                    style: TextStyle(
                      fontSize: AppText.body,
                      fontWeight: FontWeight.w700,
                      color: outColor,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          OutlinedButton.icon(
            key: const Key('open_account_statement_button'),
            onPressed: onOpenStatement,
            style: OutlinedButton.styleFrom(
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              side: BorderSide(
                color: AppColors.indigoStart.withValues(alpha: 0.4),
              ),
              foregroundColor: AppColors.indigoStart,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            icon: const Icon(Icons.description_outlined, size: 15),
            label: Text(
              strings.fullStatement,
              style: const TextStyle(fontSize: AppText.small, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }
}
