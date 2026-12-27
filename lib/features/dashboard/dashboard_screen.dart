import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../outlook/outlook_screen.dart';
import '../offline/offline_sync.dart';
import '../reports/year_review_screen.dart';
import '../settings/member_limits_screen.dart';
import '../../core/l10n/app_strings.dart';
import '../../core/models/accounting_models.dart';
import '../../core/money/paisa_formatter.dart';
import '../../core/supabase/supabase_client_provider.dart';
import '../../core/theme/app_theme.dart';
import '../admin_control/app_control_models.dart';
import '../admin_control/app_control_repository.dart';
import '../admin_control/remote_control_gate.dart';
import '../auto_inbox/auto_inbox_banner_and_sheet.dart';
import '../sms_automation/cloud_sms_inbox_banner.dart';
import '../sms_automation/sms_automation_repository.dart';
import '../auto_inbox/bank_notification_service.dart';
import '../notifications/notifications_screen.dart';
import '../notifications/push_status_widgets.dart';
import '../onboarding/onboarding_repository.dart';
import '../receipts/receipt_repository.dart';
import '../recurring/recurring_bill_repository.dart';
import '../reports/reports_repository.dart';
import '../shell/main_shell_scaffold.dart';
import '../transactions/transaction_detail_sheet.dart';
import '../transactions/transactions_repository.dart';
import 'dashboard_provider.dart';
import 'spending_breakdown_screen.dart';
import '../reports/reports_screen.dart';
import 'widgets/home_sections.dart';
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
    final ActiveFamilyContext? membership = ref
        .watch(currentMembershipProvider)
        .value;
    final AsyncValue<DashboardFetchResult> summaryAsync = ref.watch(
      dashboardSummaryProvider(selectedYearMonth),
    );
    final AppControlState? controlState = ref
        .watch(appControlStateProvider)
        .value;
    final int unreadCount = controlState?.unreadNotificationsCount ?? 0;

    final String memberName = membership?.member.displayName ?? '';
    final String familyName = membership?.family.name ?? strings.appTitle;
    final String currencySymbol = membership?.family.currencySymbol ?? r'$';
    // "রকিব (প্রধান)" greets as "রকিব": the role only takes room here.
    final String firstName = memberName
        .replaceFirst(RegExp(r'\s*\([^)]*\)\s*$'), '')
        .trim();
    final String greetingText = memberName.isNotEmpty
        ? '${strings.greetingForHour(DateTime.now().hour, firstName.isEmpty ? memberName : firstName)} 👋'
        : strings.appTitle;

    final double topInset = MediaQuery.of(context).padding.top;
    final DashboardSummary? summary = summaryAsync.value?.summary;

    return RefreshIndicator(
      color: AppColors.indigoStart,
      onRefresh: () {
        ref.invalidate(familyLedgerMetadataProvider);
        ref.invalidate(transactionsListProvider);
        ref.invalidate(monthlyReportProvider);
        ref.invalidate(periodReportProvider);
        ref.invalidate(recurringBillsProvider);
        ref.invalidate(familyReceiptsProvider);
        ref.invalidate(pendingBankNotificationsProvider);
        ref.invalidate(bankListenerEnabledProvider);
        ref.invalidate(pendingCloudSmsProvider);
        return ref.refresh(dashboardSummaryProvider(selectedYearMonth).future);
      },
      child: SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.only(bottom: 112),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            // Teal header band (design option B).
            Container(
              padding: EdgeInsets.fromLTRB(16, topInset + 12, 16, 56),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: AppColors.dark
                      ? <Color>[AppColors.canvasTop, AppColors.canvasTop]
                      : <Color>[AppColors.heroStart, AppColors.heroEnd],
                ),
                borderRadius: BorderRadius.vertical(
                  bottom: Radius.circular(28),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  _DashboardHeader(
                    greetingText: greetingText,
                    familyName: familyName,
                    monthLabel: strings.formatMonthYear(selectedYearMonth),
                    onPreviousMonth: () => ref
                        .read(selectedYearMonthProvider.notifier)
                        .previousMonth(),
                    onNextMonth: () => ref
                        .read(selectedYearMonthProvider.notifier)
                        .nextMonth(),
                    onOpenSettings: () => context.push('/settings'),
                    onOpenReports: () => openAppRoute(
                      context,
                      '/reports',
                      (_) => const ReportsPage(),
                    ),
                    onOpenNotifications: () => openAppRoute(
                      context,
                      '/notifications',
                      (_) => const NotificationsScreen(),
                    ),
                    unreadNotificationsCount: unreadCount,
                    isBengali: strings.isBengali,
                  ),
                  if (summary != null) ...<Widget>[
                    const SizedBox(height: 16),
                    NetWorthHeroCard(
                      flat: true,
                      summary: summary,
                      currentMemberId: membership?.member.id,
                      currencySymbol: currencySymbol,
                      locale: locale,
                      hideAmount: hideBalances,
                      onTogglePrivacy: () => ref
                          .read(privacyHideBalancesProvider.notifier)
                          .toggle(),
                    ),
                  ],
                ],
              ),
            ),
            Transform.translate(
              offset: const Offset(0, -36),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    if (controlState != null &&
                        controlState.config.announcementEnabled) ...<Widget>[
                      RemoteAnnouncementBanner(
                        config: controlState.config,
                        isBengali: strings.isBengali,
                      ),
                      const SizedBox(height: 12),
                    ],
                    if (controlState != null &&
                        controlState.config.hasSoftUpdate) ...<Widget>[
                      SoftUpdateBanner(
                        config: controlState.config,
                        isBengali: strings.isBengali,
                      ),
                      const SizedBox(height: 12),
                    ],
                    HomeFeatureGrid(strings: strings),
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
          ],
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
        const OfflineQueueBanner(),
        const PushHomeCard(),
        const MemberLimitHomeCard(),
        const YearReviewHomeCard(),
        const AutoBankInboxBanner(),
        const CloudSmsInboxBanner(),
        HomeTodoCard(
          accounts: summary.accounts,
          strings: strings,
          locale: locale,
          currencySymbol: currencySymbol,
          hideAmount: hideBalances,
        ),
        OutlookHomeCard(hideAmount: hideBalances),
        const SizedBox(height: 16),
        _RecentTransactionsCard(
          entries: summary.recentEntries,
          accounts: summary.accounts,
          currencySymbol: currencySymbol,
          locale: locale,
          strings: strings,
          hideAmount: hideBalances,
          onSeeAll: () => ref.read(selectedShellTabProvider.notifier).setTab(1),
        ),
        const SizedBox(height: 16),
        SpendingDonutCard(
          categories: summary.spendingByCategory,
          totalExpensePaisa: summary.monthExpensePaisa,
          monthLabel: strings.formatMonthYear(selectedYearMonth),
          currencySymbol: currencySymbol,
          locale: locale,
          hideAmount: hideBalances,
          onTap: () {
            final GoRouter? router = GoRouter.maybeOf(context);
            if (router != null) {
              router.push('/spending-breakdown?month=$selectedYearMonth');
            } else {
              Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => SpendingBreakdownScreen(
                    initialYearMonth: selectedYearMonth,
                  ),
                ),
              );
            }
          },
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
    required this.onOpenReports,
    required this.onOpenNotifications,
    required this.unreadNotificationsCount,
    required this.isBengali,
  });

  final String greetingText;
  final String familyName;
  final String monthLabel;
  final VoidCallback onPreviousMonth;
  final VoidCallback onNextMonth;
  final VoidCallback onOpenSettings;
  final VoidCallback onOpenReports;
  final VoidCallback onOpenNotifications;
  final int unreadNotificationsCount;
  final bool isBengali;

  Widget _roundButton({
    required Key key,
    required IconData icon,
    required String tooltip,
    required VoidCallback onPressed,
  }) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.16),
        shape: BoxShape.circle,
      ),
      child: IconButton(
        key: key,
        onPressed: onPressed,
        tooltip: tooltip,
        icon: Icon(icon, color: Colors.white, size: 22),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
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
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: AppText.heading,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    familyName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: AppText.label,
                      fontWeight: FontWeight.w500,
                      color: Colors.white.withValues(alpha: 0.85),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Stack(
              clipBehavior: Clip.none,
              children: <Widget>[
                _roundButton(
                  key: const Key('dashboard_notifications_button'),
                  icon: Icons.notifications_none_rounded,
                  tooltip: isBengali ? 'নোটিফিকেশন' : 'Notifications',
                  onPressed: onOpenNotifications,
                ),
                if (unreadNotificationsCount > 0)
                  Positioned(
                    right: 2,
                    top: 2,
                    child: IgnorePointer(
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 5,
                          vertical: 1.5,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.expenseFill,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          unreadNotificationsCount > 9
                              ? '9+'
                              : unreadNotificationsCount.toString(),
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: AppText.caption,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(width: 8),
            _roundButton(
              key: const Key('dashboard_reports_button'),
              icon: Icons.bar_chart_rounded,
              tooltip: isBengali ? 'রিপোর্ট দেখুন' : 'Open reports',
              onPressed: onOpenReports,
            ),
            const SizedBox(width: 8),
            _roundButton(
              key: const Key('dashboard_settings_button'),
              icon: Icons.settings_outlined,
              tooltip: isBengali ? 'সেটিংস' : 'Settings',
              onPressed: onOpenSettings,
            ),
          ],
        ),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.16),
            borderRadius: BorderRadius.circular(999),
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
                      color: Colors.white,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      monthLabel,
                      style: const TextStyle(
                        fontSize: AppText.label,
                        fontWeight: FontWeight.w600,
                        color: Colors.white,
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
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
      icon: Icon(icon, size: 20, color: Colors.white),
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
        color: AppColors.warningSoft,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: AppColors.warningLine.withValues(alpha: 0.35),
        ),
      ),
      child: Row(
        children: <Widget>[
          Icon(
            Icons.cloud_off_rounded,
            size: 18,
            color: AppColors.warningText,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: TextStyle(
                fontSize: AppText.label,
                fontWeight: FontWeight.w500,
                color: AppColors.warningText,
              ),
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
              children: List<Widget>.generate(visibleEntries.length, (
                int index,
              ) {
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
                                    style: TextStyle(
                                      fontSize: AppText.body,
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
                                      style: TextStyle(
                                        fontSize: AppText.small,
                                        color: AppColors.textSecondary,
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.end,
                              mainAxisSize: MainAxisSize.min,
                              children: <Widget>[
                                Text(
                                  amountDisplay.text,
                                  style: TextStyle(
                                    fontSize: AppText.title,
                                    fontWeight: FontWeight.w700,
                                    color: amountDisplay.color,
                                  ),
                                ),
                                if (entry.txKind == TxKind.transfer &&
                                    entry.feePaisa > 0) ...<Widget>[
                                  const SizedBox(height: 2),
                                  Text(
                                    '+${PaisaFormatter.format(entry.feePaisa, symbol: currencySymbol, locale: locale, hideAmount: hideAmount)} ${locale == AppLocale.bn ? 'ফি' : 'fee'}',
                                    style: TextStyle(
                                      fontSize: AppText.caption,
                                      fontWeight: FontWeight.w600,
                                      color: AppColors.expenseRed,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (index < visibleEntries.length - 1)
                      const Divider(height: 1),
                  ],
                );
              }),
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
            minimumSize: const Size(44, 44),
          ),
          child: Text(
            actionLabel,
            style: const TextStyle(fontSize: AppText.label, fontWeight: FontWeight.w600),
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
            decoration: BoxDecoration(
              color: AppColors.expenseSoft,
              shape: BoxShape.circle,
            ),
            child: Icon(
              Icons.cloud_off_rounded,
              color: AppColors.expenseRed,
            ),
          ),
          const SizedBox(height: 12),
          Text(
            message,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodyMedium
                ?.copyWith(color: AppColors.textPrimary),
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
          Text(loadingLabel, style: Theme.of(context).textTheme.bodyMedium),
        ],
      ),
    );
  }
}
