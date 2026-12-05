import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/models/accounting_models.dart';
import '../../core/money/paisa_formatter.dart';
import '../../core/supabase/supabase_client_provider.dart';
import '../../core/theme/app_theme.dart';
import '../onboarding/onboarding_repository.dart';
import '../planning/planning_hub_screen.dart';
import '../planning/planning_widgets.dart';
import '../reconciliation/daily_cash_reconciliation_screen.dart';
import '../shell/main_shell_scaffold.dart';
import '../transactions/transaction_detail_sheet.dart';
import 'dashboard_provider.dart';
import 'widgets/net_worth_hero_card.dart';
import 'widgets/spending_donut_card.dart';

/// Main Home Dashboard displaying greeting, month picker, Net Worth hero card,
/// top accounts, interactive spending donut chart, and recent transactions.
class DashboardScreen extends ConsumerWidget {
  const DashboardScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AppLocale locale = ref.watch(appLocaleProvider);
    final AppStrings strings = AppStrings.of(locale);
    final String selectedYearMonth = ref.watch(selectedYearMonthProvider);
    final bool hideBalances = ref.watch(privacyHideBalancesProvider);
    final ActiveFamilyContext? membership =
        ref.watch(currentMembershipProvider).value;
    final AsyncValue<DashboardFetchResult> summaryAsync =
        ref.watch(dashboardSummaryProvider(selectedYearMonth));

    final String memberName = membership?.member.displayName ?? '';
    final String familyName = membership?.family.name ?? strings.appTitle;
    final String currencySymbol = membership?.family.currencySymbol ?? r'$';
    final String greetingText = memberName.isNotEmpty
        ? '${strings.greetingForHour(DateTime.now().hour, memberName)} 👋'
        : strings.appTitle;

    return SafeArea(
      bottom: false,
      child: RefreshIndicator(
        color: AppColors.indigoStart,
        onRefresh: () =>
            ref.refresh(dashboardSummaryProvider(selectedYearMonth).future),
        child: SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 112),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              _DashboardHeader(
                greetingText: greetingText,
                familyName: familyName,
                monthLabel: strings.formatMonthYear(selectedYearMonth),
                onPreviousMonth: () =>
                    ref.read(selectedYearMonthProvider.notifier).previousMonth(),
                onNextMonth: () =>
                    ref.read(selectedYearMonthProvider.notifier).nextMonth(),
                onOpenSettings: () => context.push('/settings'),
                isBengali: strings.isBengali,
              ),
              const SizedBox(height: 16),
              ..._buildBodySections(
                context: context,
                ref: ref,
                summaryAsync: summaryAsync,
                strings: strings,
                locale: locale,
                selectedYearMonth: selectedYearMonth,
                currencySymbol: currencySymbol,
                hideBalances: hideBalances,
              ),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _buildBodySections({
    required BuildContext context,
    required WidgetRef ref,
    required AsyncValue<DashboardFetchResult> summaryAsync,
    required AppStrings strings,
    required AppLocale locale,
    required String selectedYearMonth,
    required String currencySymbol,
    required bool hideBalances,
  }) {
    if (summaryAsync.hasValue) {
      final DashboardFetchResult result = summaryAsync.value!;
      final DashboardSummary summary = result.summary;

      return <Widget>[
        if (result.fromCache) ...<Widget>[
          _OfflineCacheBanner(message: strings.offlineBanner),
          const SizedBox(height: 14),
        ],
        NetWorthHeroCard(
          summary: summary,
          currencySymbol: currencySymbol,
          locale: locale,
          hideAmount: hideBalances,
          onTogglePrivacy: () =>
              ref.read(privacyHideBalancesProvider.notifier).toggle(),
        ),
        const SizedBox(height: 14),
        _PlanningQuickActionsRow(strings: strings),
        const SizedBox(height: 16),
        _AccountsSummaryCard(
          accounts: summary.accounts,
          currencySymbol: currencySymbol,
          locale: locale,
          strings: strings,
          hideAmount: hideBalances,
          onSeeAll: () =>
              ref.read(selectedShellTabProvider.notifier).setTab(2),
        ),
        const SizedBox(height: 16),
        SpendingDonutCard(
          categories: summary.spendingByCategory,
          totalExpensePaisa: summary.monthExpensePaisa,
          monthLabel: strings.formatMonthYear(selectedYearMonth),
          currencySymbol: currencySymbol,
          locale: locale,
          hideAmount: hideBalances,
        ),
        const SizedBox(height: 16),
        _RecentTransactionsCard(
          entries: summary.recentEntries,
          accounts: summary.accounts,
          currencySymbol: currencySymbol,
          locale: locale,
          strings: strings,
          hideAmount: hideBalances,
          onSeeAll: () =>
              ref.read(selectedShellTabProvider.notifier).setTab(1),
        ),
      ];
    }

    if (summaryAsync.hasError) {
      return <Widget>[
        _DashboardErrorCard(
          message: strings.genericError,
          retryLabel: strings.retry,
          onRetry: () =>
              ref.invalidate(dashboardSummaryProvider(selectedYearMonth)),
        ),
      ];
    }

    return <Widget>[
      _DashboardLoadingPlaceholder(loadingLabel: strings.loading),
    ];
  }
}

class _DashboardHeader extends StatelessWidget {
  const _DashboardHeader({
    required this.greetingText,
    required this.familyName,
    required this.monthLabel,
    required this.onPreviousMonth,
    required this.onNextMonth,
    required this.onOpenSettings,
    required this.isBengali,
  });

  final String greetingText;
  final String familyName;
  final String monthLabel;
  final VoidCallback onPreviousMonth;
  final VoidCallback onNextMonth;
  final VoidCallback onOpenSettings;
  final bool isBengali;

  @override
  Widget build(BuildContext context) {
    final TextTheme textTheme = Theme.of(context).textTheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: <Widget>[
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    greetingText,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.titleLarge,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    familyName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.bodyMedium?.copyWith(
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                      color: AppColors.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            Container(
              decoration: BoxDecoration(
                color: AppColors.cardWhite,
                shape: BoxShape.circle,
                border: Border.all(color: AppColors.borderSubtle),
                boxShadow: <BoxShadow>[
                  BoxShadow(
                    color: AppColors.navyHeader.withValues(alpha: 0.05),
                    blurRadius: 10,
                    offset: const Offset(0, 4),
                  ),
                ],
              ),
              child: IconButton(
                key: const Key('dashboard_settings_button'),
                onPressed: onOpenSettings,
                tooltip: isBengali ? 'সেটিংস' : 'Settings',
                icon: const Icon(
                  Icons.settings_outlined,
                  color: AppColors.textPrimary,
                  size: 22,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Align(
          alignment: Alignment.centerLeft,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
            decoration: BoxDecoration(
              color: AppColors.cardWhite,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: AppColors.borderSubtle),
              boxShadow: <BoxShadow>[
                BoxShadow(
                  color: AppColors.navyHeader.withValues(alpha: 0.04),
                  blurRadius: 10,
                  offset: const Offset(0, 3),
                ),
              ],
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                _MonthNavButton(
                  key: const Key('prev_month_button'),
                  icon: Icons.chevron_left_rounded,
                  onPressed: onPreviousMonth,
                  tooltip: isBengali ? 'আগের মাস' : 'Previous month',
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      const Icon(
                        Icons.calendar_today_rounded,
                        size: 13,
                        color: AppColors.indigoStart,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        monthLabel,
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: AppColors.textPrimary,
                        ),
                      ),
                    ],
                  ),
                ),
                _MonthNavButton(
                  key: const Key('next_month_button'),
                  icon: Icons.chevron_right_rounded,
                  onPressed: onNextMonth,
                  tooltip: isBengali ? 'পরের মাস' : 'Next month',
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _MonthNavButton extends StatelessWidget {
  const _MonthNavButton({
    super.key,
    required this.icon,
    required this.onPressed,
    required this.tooltip,
  });

  final IconData icon;
  final VoidCallback onPressed;
  final String tooltip;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      onPressed: onPressed,
      tooltip: tooltip,
      visualDensity: VisualDensity.compact,
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
      icon: Icon(
        icon,
        size: 20,
        color: AppColors.textPrimary,
      ),
    );
  }
}

class _PlanningQuickActionsRow extends StatelessWidget {
  const _PlanningQuickActionsRow({required this.strings});

  final AppStrings strings;

  @override
  Widget build(BuildContext context) {
    final Widget budgetsTile = _QuickActionTile(
      key: const Key('quick_action_budgets'),
      icon: Icons.pie_chart_rounded,
      iconBg: const Color(0xFFD1FAE5),
      iconFg: const Color(0xFF059669),
      label: strings.isBengali ? 'মাসিক বাজেট' : 'Budgets',
      onTap: () => navigateToPlanningRoute(
        context,
        path: '/planning?tab=0',
        fallbackBuilder: (_) => const PlanningHubScreen(initialTab: 0),
      ),
    );
    final Widget projectsTile = _QuickActionTile(
      key: const Key('quick_action_projects'),
      icon: Icons.flag_rounded,
      iconBg: const Color(0xFFEDE9FE),
      iconFg: const Color(0xFF7C3AED),
      label: strings.isBengali ? 'প্রোজেক্ট' : 'Projects',
      onTap: () => navigateToPlanningRoute(
        context,
        path: '/planning?tab=1',
        fallbackBuilder: (_) => const PlanningHubScreen(initialTab: 1),
      ),
    );
    final Widget shoppingTile = _QuickActionTile(
      key: const Key('quick_action_shopping'),
      icon: Icons.shopping_basket_rounded,
      iconBg: const Color(0xFFFEF3C7),
      iconFg: const Color(0xFFD97706),
      label: strings.isBengali ? 'বাজারের লিস্ট' : 'Shopping',
      onTap: () => navigateToPlanningRoute(
        context,
        path: '/planning?tab=2',
        fallbackBuilder: (_) => const PlanningHubScreen(initialTab: 2),
      ),
    );
    final Widget reconcileTile = _QuickActionTile(
      key: const Key('quick_action_reconcile'),
      icon: Icons.fact_check_rounded,
      iconBg: const Color(0xFFDBEAFE),
      iconFg: const Color(0xFF2563EB),
      label: strings.reconcileQuickAction,
      onTap: () {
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
    );

    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        if (constraints.maxWidth >= 420) {
          return Row(
            children: <Widget>[
              Expanded(child: budgetsTile),
              const SizedBox(width: 10),
              Expanded(child: projectsTile),
              const SizedBox(width: 10),
              Expanded(child: shoppingTile),
              const SizedBox(width: 10),
              Expanded(child: reconcileTile),
            ],
          );
        }
        return Column(
          children: <Widget>[
            Row(
              children: <Widget>[
                Expanded(child: budgetsTile),
                const SizedBox(width: 10),
                Expanded(child: projectsTile),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: <Widget>[
                Expanded(child: shoppingTile),
                const SizedBox(width: 10),
                Expanded(child: reconcileTile),
              ],
            ),
          ],
        );
      },
    );
  }
}

class _QuickActionTile extends StatelessWidget {
  const _QuickActionTile({
    super.key,
    required this.icon,
    required this.iconBg,
    required this.iconFg,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final Color iconBg;
  final Color iconFg;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: AppTheme.elevatedCardDecoration(radius: 18),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 11),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: iconBg,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(icon, color: iconFg, size: 20),
                ),
                const SizedBox(height: 7),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    label,
                    maxLines: 1,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: AppColors.textPrimary,
                    ),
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

class _OfflineCacheBanner extends StatelessWidget {
  const _OfflineCacheBanner({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: const Color(0xFFFEF3C7),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: const Color(0xFFF59E0B).withValues(alpha: 0.35),
        ),
      ),
      child: Row(
        children: <Widget>[
          const Icon(
            Icons.cloud_off_rounded,
            size: 18,
            color: Color(0xFFB45309),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w500,
                color: Color(0xFF92400E),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _AccountsSummaryCard extends StatelessWidget {
  const _AccountsSummaryCard({
    required this.accounts,
    required this.currencySymbol,
    required this.locale,
    required this.strings,
    required this.hideAmount,
    required this.onSeeAll,
  });

  final List<FamilyAccount> accounts;
  final String currencySymbol;
  final AppLocale locale;
  final AppStrings strings;
  final bool hideAmount;
  final VoidCallback onSeeAll;

  ({Color bg, Color fg, IconData icon}) _styleForSubtype(
    AccountSubtype subtype,
  ) {
    switch (subtype) {
      case AccountSubtype.cash:
        return (
          bg: AppColors.incomeSoft,
          fg: AppColors.incomeGreen,
          icon: Icons.payments_outlined,
        );
      case AccountSubtype.bank:
        return (
          bg: AppColors.transferSoft,
          fg: AppColors.royalBlue,
          icon: Icons.account_balance_rounded,
        );
      case AccountSubtype.mfs:
        return (
          bg: const Color(0xFFEDE9FE),
          fg: AppColors.indigoStart,
          icon: Icons.phone_android_rounded,
        );
      case AccountSubtype.savings:
        return (
          bg: const Color(0xFFFEF3C7),
          fg: const Color(0xFFD97706),
          icon: Icons.savings_outlined,
        );
      case AccountSubtype.fixedAsset:
        return (
          bg: const Color(0xFFCCFBF1),
          fg: const Color(0xFF0D9488),
          icon: Icons.diamond_outlined,
        );
      case AccountSubtype.loan:
      case AccountSubtype.creditCard:
        return (
          bg: AppColors.expenseSoft,
          fg: AppColors.expenseRed,
          icon: Icons.credit_card_rounded,
        );
      case AccountSubtype.systemEquity:
      case AccountSubtype.category:
        return (
          bg: AppColors.transferSoft,
          fg: AppColors.transferBlue,
          icon: Icons.account_balance_wallet_outlined,
        );
    }
  }

  String _accountSubtitle(FamilyAccount account) {
    if (account.isJoint) {
      return strings.jointAccountTag;
    }
    final String ownerName = account.ownerDisplayName?.trim() ?? '';
    if (!account.ownerIsActive) {
      return ownerName.isEmpty
          ? strings.formerMemberTag
          : '$ownerName ${strings.formerMemberTag}';
    }
    return ownerName;
  }

  @override
  Widget build(BuildContext context) {
    final List<FamilyAccount> visibleAccounts = accounts
        .where(
          (FamilyAccount a) =>
              !a.isSystem && (!a.isArchived || a.balancePaisa != 0),
        )
        .take(4)
        .toList();

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: AppTheme.elevatedCardDecoration(radius: 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          _SectionHeader(
            title: strings.accountsHeader,
            actionLabel: strings.seeAll,
            onAction: onSeeAll,
          ),
          const SizedBox(height: 10),
          if (visibleAccounts.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(
                strings.isBengali
                    ? 'কোনো সক্রিয় অ্যাকাউন্ট নেই'
                    : 'No active accounts yet',
                style: Theme.of(context).textTheme.bodyMedium,
              ),
            )
          else
            Column(
              children: List<Widget>.generate(
                visibleAccounts.length,
                (int index) {
                  final FamilyAccount account = visibleAccounts[index];
                  final style = _styleForSubtype(account.subtype);
                  final String subtitle = _accountSubtitle(account);
                  final bool isLiability =
                      account.accountType == AccountType.liability;
                  final int displayPaisa =
                      isLiability && account.balancePaisa > 0
                          ? -account.balancePaisa
                          : account.balancePaisa;

                  return Column(
                    children: <Widget>[
                      InkWell(
                        borderRadius: BorderRadius.circular(14),
                        onTap: onSeeAll,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          child: Row(
                            children: <Widget>[
                              Container(
                                width: 42,
                                height: 42,
                                decoration: BoxDecoration(
                                  color: style.bg,
                                  borderRadius: BorderRadius.circular(13),
                                ),
                                child: Icon(
                                  style.icon,
                                  color: style.fg,
                                  size: 20,
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: <Widget>[
                                    Text(
                                      account.name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 14.5,
                                        fontWeight: FontWeight.w600,
                                        color: AppColors.textPrimary,
                                      ),
                                    ),
                                    if (subtitle.isNotEmpty) ...<Widget>[
                                      const SizedBox(height: 2),
                                      Text(
                                        subtitle,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontSize: 12,
                                          color: AppColors.textSecondary,
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                              const SizedBox(width: 8),
                              Text(
                                PaisaFormatter.format(
                                  displayPaisa,
                                  symbol: currencySymbol,
                                  locale: locale,
                                  hideAmount: hideAmount,
                                ),
                                style: TextStyle(
                                  fontSize: 14.5,
                                  fontWeight: FontWeight.w700,
                                  color: hideAmount
                                      ? AppColors.textSecondary
                                      : (isLiability && account.balancePaisa > 0
                                          ? AppColors.expenseRed
                                          : AppColors.textPrimary),
                                ),
                              ),
                              const SizedBox(width: 4),
                              const Icon(
                                Icons.chevron_right_rounded,
                                color: AppColors.textSecondary,
                                size: 20,
                              ),
                            ],
                          ),
                        ),
                      ),
                      if (index < visibleAccounts.length - 1)
                        const Divider(height: 1),
                    ],
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}

class _RecentTransactionsCard extends StatelessWidget {
  const _RecentTransactionsCard({
    required this.entries,
    required this.accounts,
    required this.currencySymbol,
    required this.locale,
    required this.strings,
    required this.hideAmount,
    required this.onSeeAll,
  });

  final List<JournalEntrySummary> entries;
  final List<FamilyAccount> accounts;
  final String currencySymbol;
  final AppLocale locale;
  final AppStrings strings;
  final bool hideAmount;
  final VoidCallback onSeeAll;

  ({String text, Color color}) _formattedAmount(JournalEntrySummary entry) {
    if (hideAmount) {
      return (
        text: PaisaFormatter.format(
          entry.amountPaisa,
          symbol: currencySymbol,
          locale: locale,
          hideAmount: true,
        ),
        color: AppColors.textSecondary,
      );
    }

    final String baseAmount = PaisaFormatter.format(
      entry.amountPaisa,
      symbol: currencySymbol,
      locale: locale,
    );

    switch (entry.txKind) {
      case TxKind.expense:
        return (text: '-$baseAmount', color: AppColors.expenseRed);
      case TxKind.income:
        return (text: '+$baseAmount', color: AppColors.incomeGreen);
      case TxKind.transfer:
      case TxKind.loanBorrow:
      case TxKind.loanRepayment:
      case TxKind.openingBalance:
      case TxKind.revaluation:
        return (text: '⇄ $baseAmount', color: AppColors.royalBlue);
    }
  }

  String _entryTitle(JournalEntrySummary entry) {
    if (entry.txKind == TxKind.transfer &&
        entry.primaryAccountName.isNotEmpty &&
        entry.secondaryAccountName.isNotEmpty) {
      return '${entry.primaryAccountName} → ${entry.secondaryAccountName}';
    }
    if (entry.primaryAccountName.isNotEmpty) {
      return entry.primaryAccountName;
    }
    return entry.description;
  }

  String _entrySubtitle(JournalEntrySummary entry) {
    final String desc = entry.description.trim();
    final String member = entry.attributedMemberName.trim();
    if (desc.isNotEmpty && member.isNotEmpty) {
      return '$member · $desc';
    }
    return member.isNotEmpty ? member : desc;
  }

  @override
  Widget build(BuildContext context) {
    final List<JournalEntrySummary> visibleEntries = entries.take(5).toList();

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: AppTheme.elevatedCardDecoration(radius: 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          _SectionHeader(
            title: strings.recentTransactions,
            actionLabel: strings.seeAll,
            onAction: onSeeAll,
          ),
          const SizedBox(height: 10),
          if (visibleEntries.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(
                strings.noEntriesYet,
                style: Theme.of(context).textTheme.bodyMedium,
              ),
            )
          else
            Column(
              children: List<Widget>.generate(
                visibleEntries.length,
                (int index) {
                  final JournalEntrySummary entry = visibleEntries[index];
                  final style = txEntryVisualStyle(
                    entry,
                    categoryGroup: findCategoryGroupForEntry(entry, accounts),
                  );
                  final amountDisplay = _formattedAmount(entry);
                  final String subtitle = _entrySubtitle(entry);

                  return Column(
                    children: <Widget>[
                      InkWell(
                        borderRadius: BorderRadius.circular(14),
                        onTap: onSeeAll,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          child: Row(
                            children: <Widget>[
                              Container(
                                width: 42,
                                height: 42,
                                decoration: BoxDecoration(
                                  color: style.bg,
                                  shape: BoxShape.circle,
                                ),
                                child: Icon(
                                  style.icon,
                                  color: style.fg,
                                  size: 20,
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: <Widget>[
                                    Text(
                                      _entryTitle(entry),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 14.5,
                                        fontWeight: FontWeight.w600,
                                        color: AppColors.textPrimary,
                                      ),
                                    ),
                                    if (subtitle.isNotEmpty) ...<Widget>[
                                      const SizedBox(height: 2),
                                      Text(
                                        subtitle,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontSize: 12,
                                          color: AppColors.textSecondary,
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                              const SizedBox(width: 8),
                              Text(
                                amountDisplay.text,
                                style: TextStyle(
                                  fontSize: 14.5,
                                  fontWeight: FontWeight.w700,
                                  color: amountDisplay.color,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      if (index < visibleEntries.length - 1)
                        const Divider(height: 1),
                    ],
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({
    required this.title,
    required this.actionLabel,
    required this.onAction,
  });

  final String title;
  final String actionLabel;
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: <Widget>[
        Expanded(
          child: Text(
            title,
            style: Theme.of(context).textTheme.titleMedium,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        TextButton(
          onPressed: onAction,
          style: TextButton.styleFrom(
            foregroundColor: AppColors.indigoStart,
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            minimumSize: Size.zero,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          child: Text(
            actionLabel,
            style: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ],
    );
  }
}

class _DashboardErrorCard extends StatelessWidget {
  const _DashboardErrorCard({
    required this.message,
    required this.retryLabel,
    required this.onRetry,
  });

  final String message;
  final String retryLabel;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(22),
      decoration: AppTheme.elevatedCardDecoration(radius: 22),
      child: Column(
        children: <Widget>[
          Container(
            width: 48,
            height: 48,
            decoration: const BoxDecoration(
              color: AppColors.expenseSoft,
              shape: BoxShape.circle,
            ),
            child: const Icon(
              Icons.cloud_off_rounded,
              color: AppColors.expenseRed,
            ),
          ),
          const SizedBox(height: 12),
          Text(
            message,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: AppColors.textPrimary,
                ),
          ),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: onRetry,
            icon: const Icon(Icons.refresh_rounded, size: 18),
            label: Text(retryLabel),
          ),
        ],
      ),
    );
  }
}

class _DashboardLoadingPlaceholder extends StatelessWidget {
  const _DashboardLoadingPlaceholder({required this.loadingLabel});

  final String loadingLabel;

  @override
  Widget build(BuildContext context) {
    return Container(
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
            loadingLabel,
            style: Theme.of(context).textTheme.bodyMedium,
          ),
        ],
      ),
    );
  }
}
