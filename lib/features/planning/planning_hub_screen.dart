import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/widgets/calculator.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/money/paisa_formatter.dart';
import '../../core/supabase/supabase_client_provider.dart';
import '../../core/theme/app_theme.dart';
import '../dashboard/dashboard_provider.dart';
import '../onboarding/onboarding_repository.dart';
import '../transactions/quick_entry_sheet.dart';
import 'planning_models.dart';
import 'price_history_screen.dart';
import 'planning_repository.dart';
import 'planning_widgets.dart';
import 'project_detail_screen.dart';
import 'shopping_list_detail_screen.dart';

/// Main Planning Hub combining Monthly Budgets (`0`), Family Projects & Tasks (`1`),
/// and Collaborative Shopping Lists (`2`) behind a unified segmented pill switcher.
class PlanningHubScreen extends ConsumerStatefulWidget {
  const PlanningHubScreen({
    super.key,
    this.initialTab = 0,
    this.embedded = false,
  });

  final int initialTab;

  /// Shown as a bottom-navigation tab of the main shell: no app bar / back
  /// button, a large title instead, and room for the floating nav bar.
  final bool embedded;

  @override
  ConsumerState<PlanningHubScreen> createState() => _PlanningHubScreenState();
}

class _PlanningHubScreenState extends ConsumerState<PlanningHubScreen> {
  late int _selectedTab;
  bool _isCopyingBudgets = false;

  @override
  void initState() {
    super.initState();
    _selectedTab = widget.initialTab.clamp(0, 2);
  }

  @override
  void didUpdateWidget(covariant PlanningHubScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialTab != widget.initialTab) {
      _selectedTab = widget.initialTab.clamp(0, 2);
    }
  }

  Future<void> _copyPreviousBudgets({
    required String familyId,
    required String yearMonth,
    required AppStrings strings,
    required AppLocale locale,
  }) async {
    if (_isCopyingBudgets) {
      return;
    }
    setState(() => _isCopyingBudgets = true);
    try {
      final int copiedCount = await ref
          .read(planningRepositoryProvider)
          .copyPreviousMonthBudgets(
            familyId: familyId,
            targetYearMonth: yearMonth,
          );
      ref.invalidate(monthlyBudgetsProvider(yearMonth));
      if (mounted) {
        final String countStr = PaisaFormatter.toLocalizedDigits(
          copiedCount.toString(),
          locale,
        );
        showPlanningSnackBar(
          context,
          copiedCount > 0
              ? (strings.isBengali
                    ? '$countStrটি ক্যাটাগরির বাজেট কপি হয়েছে'
                    : 'Copied budgets for $countStr categories')
              : (strings.isBengali
                    ? 'আগের মাসে নতুন কোনো বাজেট পাওয়া যায়নি'
                    : 'No new budgets to copy from previous month'),
        );
      }
    } catch (error) {
      if (mounted) {
        showPlanningSnackBar(
          context,
          mapPlanningError(error, strings),
          isError: true,
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isCopyingBudgets = false);
      }
    }
  }

  void _openEditCategoryBudgetSheet({
    required String familyId,
    required String yearMonth,
    required MonthlyBudgetCategory category,
  }) {
    showBlurredModalSheet<void>(
      context,
      child: _EditCategoryBudgetSheet(
        familyId: familyId,
        yearMonth: yearMonth,
        category: category,
      ),
    );
  }

  void _openCreateProjectSheet(String familyId) {
    showBlurredModalSheet<void>(
      context,
      child: _CreateProjectSheet(familyId: familyId),
    );
  }

  void _openCreateShoppingListSheet(String familyId) {
    showBlurredModalSheet<void>(
      context,
      child: _CreateShoppingListSheet(familyId: familyId),
    );
  }

  @override
  Widget build(BuildContext context) {
    final AppLocale locale = ref.watch(appLocaleProvider);
    final AppStrings strings = AppStrings.of(locale);
    final ActiveFamilyContext? membership = ref
        .watch(currentMembershipProvider)
        .value;
    final bool isHead = membership?.member.isHead ?? false;
    final String familyId = membership?.family.id ?? '';
    final String symbol = membership?.family.currencySymbol ?? r'$';

    final String title = strings.isBengali
        ? 'পরিকল্পনা ও বাজেট'
        : 'Planning & Budgets';
    return Scaffold(
      backgroundColor: widget.embedded ? Colors.transparent : null,
      appBar: widget.embedded ? null : AppBar(title: Text(title)),
      body: Container(
        decoration: AppTheme.canvasBackgroundDecoration,
        child: SafeArea(
          child: Column(
            children: <Widget>[
              if (widget.embedded)
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      title,
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
                child: _PlanningSegmentedBar(
                  selectedTab: _selectedTab,
                  strings: strings,
                  onSelect: (int tab) => setState(() => _selectedTab = tab),
                ),
              ),
              Expanded(
                child: _buildActiveTabBody(
                  context: context,
                  strings: strings,
                  locale: locale,
                  familyId: familyId,
                  symbol: symbol,
                  isHead: isHead,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildActiveTabBody({
    required BuildContext context,
    required AppStrings strings,
    required AppLocale locale,
    required String familyId,
    required String symbol,
    required bool isHead,
  }) {
    switch (_selectedTab) {
      case 0:
        return _buildBudgetsTab(
          context: context,
          strings: strings,
          locale: locale,
          familyId: familyId,
          symbol: symbol,
          isHead: isHead,
        );
      case 1:
        return _buildProjectsTab(
          context: context,
          strings: strings,
          locale: locale,
          familyId: familyId,
          symbol: symbol,
          isHead: isHead,
        );
      case 2:
        return _buildShoppingListsTab(
          context: context,
          strings: strings,
          locale: locale,
          familyId: familyId,
          symbol: symbol,
        );
      default:
        return const SizedBox.shrink();
    }
  }

  Widget _buildBudgetsTab({
    required BuildContext context,
    required AppStrings strings,
    required AppLocale locale,
    required String familyId,
    required String symbol,
    required bool isHead,
  }) {
    final String selectedYearMonth = ref.watch(selectedYearMonthProvider);
    final AsyncValue<MonthlyBudgetsOverview> budgetsAsync = ref.watch(
      monthlyBudgetsProvider(selectedYearMonth),
    );

    return RefreshIndicator(
      color: AppColors.indigoStart,
      onRefresh: () =>
          ref.refresh(monthlyBudgetsProvider(selectedYearMonth).future),
      child: SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.fromLTRB(16, 4, 16, widget.embedded ? 120 : 32),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            _MonthStepperRow(
              monthLabel: strings.formatMonthYear(selectedYearMonth),
              onPrevious: () =>
                  ref.read(selectedYearMonthProvider.notifier).previousMonth(),
              onNext: () =>
                  ref.read(selectedYearMonthProvider.notifier).nextMonth(),
            ),
            const SizedBox(height: 14),
            if (budgetsAsync.isLoading && !budgetsAsync.hasValue)
              PlanningLoadingCard(message: strings.loading)
            else if (budgetsAsync.hasError && !budgetsAsync.hasValue)
              PlanningErrorCard(
                message: strings.genericError,
                retryLabel: strings.retry,
                onRetry: () =>
                    ref.invalidate(monthlyBudgetsProvider(selectedYearMonth)),
              )
            else ...<Widget>[
              _OverallBudgetSummaryCard(
                overview: budgetsAsync.value!,
                strings: strings,
                locale: locale,
                symbol: symbol,
              ),
              if (isHead && familyId.isNotEmpty) ...<Widget>[
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  key: const Key('copy_prev_budget_button'),
                  onPressed: _isCopyingBudgets
                      ? null
                      : () => _copyPreviousBudgets(
                          familyId: familyId,
                          yearMonth: selectedYearMonth,
                          strings: strings,
                          locale: locale,
                        ),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(double.infinity, 46),
                    backgroundColor: AppColors.heroButton,
                    side: BorderSide(
                      color: AppColors.indigoStart.withValues(alpha: 0.4),
                    ),
                    foregroundColor: AppColors.indigoStart,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                    ),
                  ),
                  icon: _isCopyingBudgets
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.copy_all_rounded, size: 18),
                  label: Text(
                    strings.isBengali
                        ? 'আগের মাসের বাজেট কপি করুন'
                        : 'Copy Previous Month Budgets',
                  ),
                ),
              ],
              const SizedBox(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: <Widget>[
                  Expanded(
                    child: Text(
                      strings.isBengali
                          ? 'ক্যাটাগরি অনুযায়ী বাজেট'
                          : 'Category Budgets',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                  if (isHead) ...<Widget>[
                    const SizedBox(width: 8),
                    Text(
                      strings.isBengali ? 'সেট করতে ট্যাপ করুন' : 'Tap to set',
                      style: TextStyle(
                        fontSize: AppText.small,
                        fontWeight: FontWeight.w500,
                        color: AppColors.indigoStart,
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 10),
              if (budgetsAsync.value!.categories.isEmpty)
                PlanningEmptyCard(
                  icon: Icons.pie_chart_outline_rounded,
                  title: strings.isBengali
                      ? 'কোনো খরচের ক্যাটাগরি পাওয়া যায়নি'
                      : 'No expense categories found',
                  subtitle: strings.isBengali
                      ? 'সেটিংস থেকে খরচের ক্যাটাগরি যোগ করুন'
                      : 'Add expense categories from Settings',
                )
              else
                ...budgetsAsync.value!.categories.asMap().entries.map((
                  MapEntry<int, MonthlyBudgetCategory> entry,
                ) {
                  final MonthlyBudgetCategory cat = entry.value;
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: _BudgetCategoryCard(
                      category: cat,
                      index: entry.key,
                      isHead: isHead,
                      strings: strings,
                      locale: locale,
                      symbol: symbol,
                      onTap: isHead && familyId.isNotEmpty
                          ? () => _openEditCategoryBudgetSheet(
                              familyId: familyId,
                              yearMonth: selectedYearMonth,
                              category: cat,
                            )
                          : null,
                    ),
                  );
                }),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildProjectsTab({
    required BuildContext context,
    required AppStrings strings,
    required AppLocale locale,
    required String familyId,
    required String symbol,
    required bool isHead,
  }) {
    final AsyncValue<List<FamilyProject>> projectsAsync = ref.watch(
      projectsOverviewProvider,
    );

    return RefreshIndicator(
      color: AppColors.indigoStart,
      onRefresh: () => ref.refresh(projectsOverviewProvider.future),
      child: SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.fromLTRB(16, 4, 16, widget.embedded ? 120 : 32),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            if (isHead && familyId.isNotEmpty) ...<Widget>[
              FilledButton.icon(
                key: const Key('create_project_button'),
                onPressed: () => _openCreateProjectSheet(familyId),
                icon: const Icon(Icons.add_rounded),
                label: Text(
                  strings.isBengali ? '+ নতুন প্রোজেক্ট' : '+ New Project',
                ),
              ),
              const SizedBox(height: 16),
            ],
            if (projectsAsync.isLoading && !projectsAsync.hasValue)
              PlanningLoadingCard(message: strings.loading)
            else if (projectsAsync.hasError && !projectsAsync.hasValue)
              PlanningErrorCard(
                message: strings.genericError,
                retryLabel: strings.retry,
                onRetry: () => ref.invalidate(projectsOverviewProvider),
              )
            else if (projectsAsync.value!.isEmpty)
              PlanningEmptyCard(
                icon: Icons.flag_outlined,
                title: strings.isBengali
                    ? 'এখনো কোনো প্রোজেক্ট বা ইভেন্ট নেই'
                    : 'No projects or events yet',
                subtitle: isHead
                    ? (strings.isBengali
                          ? 'ঈদ, ভ্রমণ বা বাসা মেরামতের মতো বড় খরচের প্রোজেক্ট তৈরি করুন'
                          : 'Create a project for events, trips, or home renovations')
                    : (strings.isBengali
                          ? 'পরিবার প্রধান এখনো কোনো প্রোজেক্ট তৈরি করেননি'
                          : 'No projects have been created by the family head yet'),
              )
            else
              ...projectsAsync.value!.map((FamilyProject project) {
                return Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: _ProjectSummaryCard(
                    project: project,
                    strings: strings,
                    locale: locale,
                    symbol: symbol,
                    onTap: () => navigateToPlanningRoute(
                      context,
                      path: '/planning/project/${project.id}',
                      fallbackBuilder: (_) =>
                          ProjectDetailScreen(projectId: project.id),
                    ),
                  ),
                );
              }),
          ],
        ),
      ),
    );
  }

  Future<void> _confirmDeleteShoppingList(
    FamilyShoppingList list,
    AppStrings strings,
  ) async {
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
        title: Text(
          strings.isBengali ? 'বাজারের লিস্ট ডিলিট?' : 'Delete shopping list?',
        ),
        content: Text(
          strings.isBengali
              ? '"${list.title}" এবং এর সব আইটেম মুছে যাবে।'
              : '"${list.title}" and all its items will be deleted.',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(strings.cancel),
          ),
          FilledButton(
            key: const Key('confirm_delete_shopping_list_button'),
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.expenseFill,
              minimumSize: const Size(100, 42),
            ),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(strings.isBengali ? 'ডিলিট করুন' : 'Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) {
      return;
    }
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    try {
      await ref.read(planningRepositoryProvider).deleteShoppingList(list.id);
      ref.invalidate(shoppingListsProvider);
    } catch (error) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(mapPlanningError(error, strings)),
            backgroundColor: AppColors.expenseFill,
            behavior: SnackBarBehavior.floating,
          ),
        );
    }
  }

  Widget _buildShoppingListsTab({
    required BuildContext context,
    required AppStrings strings,
    required AppLocale locale,
    required String familyId,
    required String symbol,
  }) {
    final AsyncValue<List<FamilyShoppingList>> listsAsync = ref.watch(
      shoppingListsProvider,
    );
    final List<FamilyProject> projects =
        ref.watch(projectsOverviewProvider).value ?? const <FamilyProject>[];
    final Map<String, String> projectNamesById = <String, String>{
      for (final FamilyProject p in projects) p.id: p.name,
    };

    return RefreshIndicator(
      color: AppColors.indigoStart,
      onRefresh: () => ref.refresh(shoppingListsProvider.future),
      child: SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.fromLTRB(16, 4, 16, widget.embedded ? 120 : 32),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            if (familyId.isNotEmpty) ...<Widget>[
              FilledButton.icon(
                key: const Key('create_shopping_list_button'),
                onPressed: () => _openCreateShoppingListSheet(familyId),
                icon: const Icon(Icons.add_shopping_cart_rounded),
                label: Text(
                  strings.isBengali
                      ? '+ নতুন বাজারের লিস্ট'
                      : '+ New Shopping List',
                ),
              ),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  key: const Key('open_price_history_button'),
                  onPressed: () => navigateToPlanningRoute(
                    context,
                    path: '/bazar-prices',
                    fallbackBuilder: (_) => const PriceHistoryScreen(),
                  ),
                  icon: const Icon(Icons.trending_up_rounded, size: 18),
                  label: Text(
                    strings.isBengali
                        ? 'আগে কত দামে কিনেছি'
                        : 'What things cost before',
                  ),
                ),
              ),
              const SizedBox(height: 8),
            ],
            if (listsAsync.isLoading && !listsAsync.hasValue)
              PlanningLoadingCard(message: strings.loading)
            else if (listsAsync.hasError && !listsAsync.hasValue)
              PlanningErrorCard(
                message: strings.genericError,
                retryLabel: strings.retry,
                onRetry: () => ref.invalidate(shoppingListsProvider),
              )
            else if (listsAsync.value!.isEmpty)
              PlanningEmptyCard(
                icon: Icons.shopping_bag_outlined,
                title: strings.isBengali
                    ? 'এখনো কোনো বাজারের লিস্ট নেই'
                    : 'No shopping lists yet',
                subtitle: strings.isBengali
                    ? 'পরিবারের সবাই মিলে বাজারের তালিকা তৈরি ও খরচ পোস্ট করতে পারবেন'
                    : 'Create a shared shopping list and post actual costs to the ledger',
              )
            else
              ...listsAsync.value!.map((FamilyShoppingList list) {
                return Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: _ShoppingListSummaryCard(
                    list: list,
                    linkedProjectName: list.projectId != null
                        ? projectNamesById[list.projectId!]
                        : null,
                    strings: strings,
                    locale: locale,
                    symbol: symbol,
                    onDelete: list.isOpen
                        ? () => _confirmDeleteShoppingList(list, strings)
                        : null,
                    onTap: () => navigateToPlanningRoute(
                      context,
                      path: '/planning/shopping/${list.id}',
                      fallbackBuilder: (_) =>
                          ShoppingListDetailScreen(shoppingListId: list.id),
                    ),
                  ),
                );
              }),
          ],
        ),
      ),
    );
  }
}

class _PlanningSegmentedBar extends StatelessWidget {
  const _PlanningSegmentedBar({
    required this.selectedTab,
    required this.strings,
    required this.onSelect,
  });

  final int selectedTab;
  final AppStrings strings;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    final List<({Key key, String label})> tabs = <({Key key, String label})>[
      (
        key: const Key('planning_tab_budgets'),
        label: strings.isBengali ? 'মাসিক বাজেট' : 'Budgets',
      ),
      (
        key: const Key('planning_tab_projects'),
        label: strings.isBengali ? 'প্রোজেক্ট' : 'Projects',
      ),
      (
        key: const Key('planning_tab_shopping'),
        label: strings.isBengali ? 'বাজারের লিস্ট' : 'Shopping',
      ),
    ];

    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: AppColors.cardWhite,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: AppColors.borderSubtle),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: AppColors.navyHeader.withValues(alpha: 0.04),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Row(
        children: tabs.asMap().entries.map((
          MapEntry<int, ({Key key, String label})> e,
        ) {
          final int index = e.key;
          final bool active = selectedTab == index;
          return Expanded(
            child: GestureDetector(
              key: e.value.key,
              onTap: () => onSelect(index),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                padding: const EdgeInsets.symmetric(
                  vertical: 10,
                  horizontal: 6,
                ),
                decoration: BoxDecoration(
                  color: active ? AppColors.brandFill : Colors.transparent,
                  borderRadius: BorderRadius.circular(999),
                ),
                alignment: Alignment.center,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    e.value.label,
                    maxLines: 1,
                    style: TextStyle(
                      fontSize: AppText.label,
                      fontWeight: FontWeight.w700,
                      color: active ? Colors.white : AppColors.textSecondary,
                    ),
                  ),
                ),
              ),
            ),
          );
        }).toList(),
      ),
    );
  }
}

class _MonthStepperRow extends StatelessWidget {
  const _MonthStepperRow({
    required this.monthLabel,
    required this.onPrevious,
    required this.onNext,
  });

  final String monthLabel;
  final VoidCallback onPrevious;
  final VoidCallback onNext;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.centerLeft,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        decoration: BoxDecoration(
          color: AppColors.cardWhite,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: AppColors.borderSubtle),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            IconButton(
              key: const Key('budget_prev_month_button'),
              onPressed: onPrevious,
              visualDensity: VisualDensity.compact,
              icon: const Icon(Icons.chevron_left_rounded, size: 22),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: Text(
                monthLabel,
                style: TextStyle(
                  fontSize: AppText.body,
                  fontWeight: FontWeight.w700,
                  color: AppColors.textPrimary,
                ),
              ),
            ),
            IconButton(
              key: const Key('budget_next_month_button'),
              onPressed: onNext,
              visualDensity: VisualDensity.compact,
              icon: const Icon(Icons.chevron_right_rounded, size: 22),
            ),
          ],
        ),
      ),
    );
  }
}

class _OverallBudgetSummaryCard extends StatelessWidget {
  const _OverallBudgetSummaryCard({
    required this.overview,
    required this.strings,
    required this.locale,
    required this.symbol,
  });

  final MonthlyBudgetsOverview overview;
  final AppStrings strings;
  final AppLocale locale;
  final String symbol;

  @override
  Widget build(BuildContext context) {
    final bool hasBudget = overview.totalBudgetPaisa > 0;
    final double usedPercent = overview.usedPercent;
    final int remaining = overview.remainingPaisa;
    final Color statusColor = hasBudget
        ? planningProgressColor(usedPercent)
        : AppColors.indigoStart;
    final String percentText = PaisaFormatter.toLocalizedDigits(
      usedPercent.round().toString(),
      locale,
    );

    return Container(
      key: const Key('overall_budget_summary_card'),
      padding: const EdgeInsets.all(20),
      decoration: AppTheme.elevatedCardDecoration(radius: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  strings.isBengali
                      ? 'মাসিক মোট বাজেট'
                      : 'Monthly Budget Summary',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              if (hasBudget)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: planningProgressSoftColor(usedPercent),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    '$percentText% ${strings.isBengali ? 'ব্যবহৃত' : 'used'}',
                    style: TextStyle(
                      fontSize: AppText.small,
                      fontWeight: FontWeight.w700,
                      color: statusColor,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: <Widget>[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      strings.isBengali ? 'মোট বাজেট' : 'Total Budget',
                      style: TextStyle(
                        fontSize: AppText.small,
                        color: AppColors.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      PaisaFormatter.format(
                        overview.totalBudgetPaisa,
                        symbol: symbol,
                        locale: locale,
                      ),
                      style: TextStyle(
                        fontSize: AppText.heading,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textPrimary,
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: <Widget>[
                    Text(
                      strings.isBengali ? 'মোট খরচ' : 'Total Spent',
                      style: TextStyle(
                        fontSize: AppText.small,
                        color: AppColors.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      PaisaFormatter.format(
                        overview.totalSpentPaisa,
                        symbol: symbol,
                        locale: locale,
                      ),
                      style: TextStyle(
                        fontSize: AppText.heading,
                        fontWeight: FontWeight.w700,
                        color: overview.isOverBudget
                            ? AppColors.expenseRed
                            : AppColors.textPrimary,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          PlanningProgressBar(
            usedPercent: usedPercent,
            hasBudget: hasBudget,
            height: 10,
          ),
          const SizedBox(height: 10),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: <Widget>[
              Expanded(
                child: Text(
                  hasBudget
                      ? (remaining >= 0
                            ? (strings.isBengali
                                  ? 'অবশিষ্ট বাজেট'
                                  : 'Remaining')
                            : (strings.isBengali
                                  ? 'বাজেট অতিক্রম করেছে'
                                  : 'Over budget by'))
                      : (strings.isBengali
                            ? 'এই মাসে এখনো কোনো বাজেট সেট করা হয়নি'
                            : 'No budgets set for this month yet'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: AppText.label,
                    fontWeight: FontWeight.w500,
                    color: AppColors.textSecondary,
                  ),
                ),
              ),
              if (hasBudget) ...<Widget>[
                const SizedBox(width: 8),
                Text(
                  PaisaFormatter.format(
                    remaining.abs(),
                    symbol: symbol,
                    locale: locale,
                  ),
                  style: TextStyle(
                    fontSize: AppText.body,
                    fontWeight: FontWeight.w700,
                    color: remaining >= 0
                        ? AppColors.incomeGreen
                        : AppColors.expenseRed,
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

class _BudgetCategoryCard extends StatelessWidget {
  const _BudgetCategoryCard({
    required this.category,
    required this.index,
    required this.isHead,
    required this.strings,
    required this.locale,
    required this.symbol,
    this.onTap,
  });

  final MonthlyBudgetCategory category;
  final int index;
  final bool isHead;
  final AppStrings strings;
  final AppLocale locale;
  final String symbol;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final bool hasBudget = category.hasBudget;
    final int remaining = category.remainingPaisa;
    final String spentLabel = PaisaFormatter.format(
      category.spentPaisa,
      symbol: symbol,
      locale: locale,
    );
    final String budgetLabel = PaisaFormatter.format(
      category.budgetPaisa,
      symbol: symbol,
      locale: locale,
    );

    return Container(
      key: Key('budget_category_${category.accountId}'),
      decoration: AppTheme.elevatedCardDecoration(radius: 20),
      child: InkWell(
        borderRadius: BorderRadius.circular(22),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Row(
                children: <Widget>[
                  CategoryIconBadge(
                    categoryName: category.name,
                    fallbackIndex: index,
                    size: 42,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          category.name,
                          style: TextStyle(
                            fontSize: AppText.body,
                            fontWeight: FontWeight.w600,
                            color: AppColors.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          hasBudget
                              ? '${strings.isBengali ? 'খরচ' : 'Spent'}: $spentLabel / $budgetLabel'
                              : '${strings.isBengali ? 'খরচ' : 'Spent'}: $spentLabel',
                          style: TextStyle(
                            fontSize: AppText.label,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  if (hasBudget)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 9,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: remaining >= 0
                            ? planningProgressSoftColor(category.usedPercent)
                            : AppColors.expenseSoft,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        remaining >= 0
                            ? '${strings.isBengali ? 'বাকি' : 'Left'} ${PaisaFormatter.format(remaining, symbol: symbol, locale: locale)}'
                            : '${strings.isBengali ? 'বেশি' : 'Over'} ${PaisaFormatter.format(remaining.abs(), symbol: symbol, locale: locale)}',
                        style: TextStyle(
                          fontSize: AppText.small,
                          fontWeight: FontWeight.w700,
                          color: remaining >= 0
                              ? planningProgressColor(category.usedPercent)
                              : AppColors.expenseRed,
                        ),
                      ),
                    )
                  else
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 9,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.surfaceMuted,
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(color: AppColors.borderSubtle),
                      ),
                      child: Text(
                        isHead
                            ? (strings.isBengali
                                  ? 'বাজেট সেট করুন'
                                  : 'Set Budget')
                            : (strings.isBengali ? 'সেট নেই' : 'Unbudgeted'),
                        style: TextStyle(
                          fontSize: AppText.small,
                          fontWeight: FontWeight.w600,
                          color: isHead
                              ? AppColors.indigoStart
                              : AppColors.textSecondary,
                        ),
                      ),
                    ),
                ],
              ),
              if (hasBudget) ...<Widget>[
                const SizedBox(height: 10),
                PlanningProgressBar(
                  usedPercent: category.usedPercent,
                  hasBudget: true,
                  height: 7,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _ProjectSummaryCard extends StatelessWidget {
  const _ProjectSummaryCard({
    required this.project,
    required this.strings,
    required this.locale,
    required this.symbol,
    required this.onTap,
  });

  final FamilyProject project;
  final AppStrings strings;
  final AppLocale locale;
  final String symbol;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final bool hasBudget = project.budgetPaisa > 0;
    final int remaining = project.remainingPaisa;
    final String completedStr = PaisaFormatter.toLocalizedDigits(
      project.completedTasksCount.toString(),
      locale,
    );
    final String totalStr = PaisaFormatter.toLocalizedDigits(
      project.totalTasksCount.toString(),
      locale,
    );

    return Container(
      key: Key('project_card_${project.id}'),
      decoration: AppTheme.elevatedCardDecoration(radius: 22),
      child: InkWell(
        borderRadius: BorderRadius.circular(22),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      color: project.isCompleted
                          ? AppColors.incomeSoft
                          : AppColors.transferSoft,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(
                      project.isCompleted
                          ? Icons.task_alt_rounded
                          : Icons.flag_rounded,
                      color: project.isCompleted
                          ? AppColors.incomeGreen
                          : AppColors.indigoStart,
                      size: 21,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          project.name,
                          style: TextStyle(
                            fontSize: AppText.title,
                            fontWeight: FontWeight.w700,
                            color: AppColors.textPrimary,
                          ),
                        ),
                        if (project.description.trim().isNotEmpty) ...<Widget>[
                          const SizedBox(height: 2),
                          Text(
                            project.description,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: AppText.label,
                              color: AppColors.textSecondary,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: project.isCompleted
                          ? AppColors.incomeSoft
                          : AppColors.transferSoft,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      project.isCompleted
                          ? (strings.isBengali ? 'সম্পন্ন' : 'Completed')
                          : (strings.isBengali ? 'চলমান' : 'Active'),
                      style: TextStyle(
                        fontSize: AppText.small,
                        fontWeight: FontWeight.w700,
                        color: project.isCompleted
                            ? AppColors.incomeGreen
                            : AppColors.indigoStart,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: <Widget>[
                  Expanded(
                    child: Text(
                      hasBudget
                          ? '${strings.isBengali ? 'খরচ' : 'Spent'}: ${PaisaFormatter.format(project.spentPaisa, symbol: symbol, locale: locale)} / ${PaisaFormatter.format(project.budgetPaisa, symbol: symbol, locale: locale)}'
                          : '${strings.isBengali ? 'মোট খরচ' : 'Spent'}: ${PaisaFormatter.format(project.spentPaisa, symbol: symbol, locale: locale)}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: AppText.label,
                        fontWeight: FontWeight.w600,
                        color: AppColors.textPrimary,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: AppColors.surfaceMuted,
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(color: AppColors.borderSubtle),
                    ),
                    child: Text(
                      strings.isBengali
                          ? '$completedStr/$totalStr টাস্ক'
                          : '$completedStr/$totalStr tasks',
                      style: TextStyle(
                        fontSize: AppText.small,
                        fontWeight: FontWeight.w600,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ),
                ],
              ),
              if (hasBudget) ...<Widget>[
                const SizedBox(height: 8),
                PlanningProgressBar(
                  usedPercent: project.usedPercent,
                  hasBudget: true,
                  height: 7,
                ),
                const SizedBox(height: 6),
                Align(
                  alignment: Alignment.centerRight,
                  child: Text(
                    remaining >= 0
                        ? '${strings.isBengali ? 'বাকি' : 'Remaining'}: ${PaisaFormatter.format(remaining, symbol: symbol, locale: locale)}'
                        : '${strings.isBengali ? 'বাজেট অতিক্রম' : 'Over budget'}: ${PaisaFormatter.format(remaining.abs(), symbol: symbol, locale: locale)}',
                    style: TextStyle(
                      fontSize: AppText.small,
                      fontWeight: FontWeight.w700,
                      color: remaining >= 0
                          ? AppColors.incomeGreen
                          : AppColors.expenseRed,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _ShoppingListSummaryCard extends StatelessWidget {
  const _ShoppingListSummaryCard({
    required this.list,
    required this.linkedProjectName,
    required this.strings,
    required this.locale,
    required this.symbol,
    required this.onTap,
    this.onDelete,
  });

  final VoidCallback? onDelete;
  final FamilyShoppingList list;
  final String? linkedProjectName;
  final AppStrings strings;
  final AppLocale locale;
  final String symbol;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final bool isPosted = list.isPosted;
    final String boughtStr = PaisaFormatter.toLocalizedDigits(
      list.boughtCount.toString(),
      locale,
    );
    final String totalStr = PaisaFormatter.toLocalizedDigits(
      list.totalItems.toString(),
      locale,
    );
    final double itemProgress = list.totalItems > 0
        ? (list.boughtCount * 100.0) / list.totalItems
        : 0.0;

    return Container(
      key: Key('shopping_list_card_${list.id}'),
      decoration: AppTheme.elevatedCardDecoration(radius: 22),
      child: InkWell(
        borderRadius: BorderRadius.circular(22),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      color: isPosted
                          ? AppColors.incomeSoft
                          : AppColors.transferSoft,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(
                      isPosted
                          ? Icons.verified_rounded
                          : Icons.shopping_cart_outlined,
                      color: isPosted
                          ? AppColors.incomeGreen
                          : AppColors.indigoStart,
                      size: 21,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          list.title,
                          style: TextStyle(
                            fontSize: AppText.title,
                            fontWeight: FontWeight.w700,
                            color: AppColors.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${formatPlanningDate(list.shoppingDate, strings, locale)}${list.createdByName.isNotEmpty ? ' · ${list.createdByName}' : ''}',
                          style: TextStyle(
                            fontSize: AppText.label,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: isPosted
                          ? AppColors.incomeSoft
                          : AppColors.transferSoft,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      isPosted
                          ? (strings.isBengali
                                ? 'লেজারে পোস্ট হয়েছে ✓'
                                : 'Posted ✓')
                          : (strings.isBengali ? 'চলমান' : 'Open'),
                      style: TextStyle(
                        fontSize: AppText.small,
                        fontWeight: FontWeight.w700,
                        color: isPosted
                            ? AppColors.incomeGreen
                            : AppColors.indigoStart,
                      ),
                    ),
                  ),
                  if (onDelete != null)
                    IconButton(
                      key: Key('delete_shopping_list_${list.id}'),
                      onPressed: onDelete,
                      tooltip: strings.isBengali ? 'ডিলিট' : 'Delete',
                      visualDensity: VisualDensity.compact,
                      icon: Icon(
                        Icons.delete_outline_rounded,
                        color: AppColors.expenseRed,
                        size: 22,
                      ),
                    ),
                ],
              ),
              if (linkedProjectName != null) ...<Widget>[
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerLeft,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: AppColors.purpleSoft,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      linkedProjectName!,
                      style: TextStyle(
                        fontSize: AppText.small,
                        fontWeight: FontWeight.w600,
                        color: AppColors.indigoStart,
                      ),
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: <Widget>[
                  Text(
                    strings.isBengali
                        ? '$boughtStr/$totalStr আইটেম'
                        : '$boughtStr/$totalStr items',
                    style: TextStyle(
                      fontSize: AppText.label,
                      fontWeight: FontWeight.w600,
                      color: AppColors.textSecondary,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '${strings.isBengali ? 'আনুমানিক' : 'Est.'}: ${PaisaFormatter.format(list.totalEstimatedPaisa, symbol: symbol, locale: locale)} · ${strings.isBengali ? 'আসল' : 'Actual'}: ${PaisaFormatter.format(list.totalActualPaisa, symbol: symbol, locale: locale)}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.right,
                      style: TextStyle(
                        fontSize: AppText.label,
                        fontWeight: FontWeight.w600,
                        color: AppColors.textPrimary,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              PlanningProgressBar(
                usedPercent: itemProgress,
                hasBudget: list.totalItems > 0,
                height: 6,
                overrideColor: isPosted
                    ? AppColors.incomeGreen
                    : AppColors.indigoStart,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _EditCategoryBudgetSheet extends ConsumerStatefulWidget {
  const _EditCategoryBudgetSheet({
    required this.familyId,
    required this.yearMonth,
    required this.category,
  });

  final String familyId;
  final String yearMonth;
  final MonthlyBudgetCategory category;

  @override
  ConsumerState<_EditCategoryBudgetSheet> createState() =>
      _EditCategoryBudgetSheetState();
}

class _EditCategoryBudgetSheetState
    extends ConsumerState<_EditCategoryBudgetSheet> {
  static const List<int> _quickTakas = <int>[1000, 5000, 10000, 25000];

  late final TextEditingController _amountController;
  bool _isSaving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _amountController = TextEditingController(
      text: formatEditablePaisa(widget.category.budgetPaisa),
    );
  }

  @override
  void dispose() {
    _amountController.dispose();
    super.dispose();
  }

  Future<void> _saveAmount(int budgetPaisa, AppStrings strings) async {
    if (_isSaving) {
      return;
    }
    setState(() {
      _isSaving = true;
      _error = null;
    });
    try {
      await ref
          .read(planningRepositoryProvider)
          .upsertMonthlyBudget(
            familyId: widget.familyId,
            yearMonth: widget.yearMonth,
            accountId: widget.category.accountId,
            budgetPaisa: budgetPaisa,
          );
      ref.invalidate(monthlyBudgetsProvider(widget.yearMonth));
      if (mounted) {
        Navigator.of(context).pop();
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _isSaving = false;
          _error = mapPlanningError(error, strings);
        });
      }
    }
  }

  Future<void> _submitForm(AppStrings strings) async {
    final String raw = _amountController.text.trim();
    final int? parsed = raw.isEmpty ? 0 : PaisaFormatter.parseToPaisa(raw);
    if (parsed == null || parsed < 0) {
      setState(() {
        _error = strings.isBengali
            ? 'সঠিক বাজেট অঙ্ক লিখুন (০ দিলে বাজেট মুছে যাবে)'
            : 'Enter a valid amount (0 clears the budget)';
      });
      return;
    }
    await _saveAmount(parsed, strings);
  }

  @override
  Widget build(BuildContext context) {
    final AppLocale locale = ref.watch(appLocaleProvider);
    final AppStrings strings = AppStrings.of(locale);
    final String symbol =
        ref.watch(currentMembershipProvider).value?.family.currencySymbol ??
        r'$';

    return PlanningSheetShell(
      title: widget.category.name,
      subtitle: strings.formatMonthYear(widget.yearMonth),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          TextField(
            key: const Key('budget_amount_input'),
            controller: _amountController,
            autofocus: true,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            style: TextStyle(
              fontSize: AppText.heading,
              fontWeight: FontWeight.w700,
              color: AppColors.textPrimary,
            ),
            decoration: InputDecoration(
              suffixIcon: CalculatorButton(controller: _amountController),
              labelText: strings.isBengali
                  ? 'মাসিক বাজেট (০ দিলে মুছে যাবে)'
                  : 'Monthly Budget (0 to clear)',
              prefixText: '$symbol ',
              hintText: PaisaFormatter.toLocalizedDigits('0', locale),
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: _quickTakas.map((int taka) {
              return ActionChip(
                label: Text(
                  PaisaFormatter.format(
                    taka * 100,
                    symbol: symbol,
                    locale: locale,
                  ),
                ),
                backgroundColor: AppColors.indigoStart.withValues(alpha: 0.08),
                side: BorderSide(
                  color: AppColors.indigoStart.withValues(alpha: 0.2),
                ),
                onPressed: () {
                  setState(() {
                    _amountController.text = PaisaFormatter.toLocalizedDigits(
                      taka.toString(),
                      locale,
                    );
                    _error = null;
                  });
                },
              );
            }).toList(),
          ),
          if (_error != null) ...<Widget>[
            const SizedBox(height: 12),
            PlanningInlineErrorBanner(message: _error!),
          ],
          const SizedBox(height: 16),
          FilledButton(
            key: const Key('save_budget_button'),
            onPressed: _isSaving ? null : () => _submitForm(strings),
            child: _isSaving
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : Text(strings.save),
          ),
          if (widget.category.hasBudget) ...<Widget>[
            const SizedBox(height: 8),
            TextButton(
              key: const Key('clear_budget_button'),
              onPressed: _isSaving ? null : () => _saveAmount(0, strings),
              child: Text(
                strings.isBengali
                    ? 'বাজেট মুছুন (${PaisaFormatter.format(0, symbol: symbol, locale: locale)})'
                    : 'Clear Budget (${PaisaFormatter.format(0, symbol: symbol, locale: locale)})',
                style: TextStyle(color: AppColors.expenseRed),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _CreateProjectSheet extends ConsumerStatefulWidget {
  const _CreateProjectSheet({required this.familyId});

  final String familyId;

  @override
  ConsumerState<_CreateProjectSheet> createState() =>
      _CreateProjectSheetState();
}

class _CreateProjectSheetState extends ConsumerState<_CreateProjectSheet> {
  final TextEditingController _nameController = TextEditingController();
  final TextEditingController _budgetController = TextEditingController();
  final TextEditingController _descController = TextEditingController();
  DateTime? _targetDate;
  bool _isSaving = false;
  String? _error;

  @override
  void dispose() {
    _nameController.dispose();
    _budgetController.dispose();
    _descController.dispose();
    super.dispose();
  }

  Future<void> _pickDate(AppStrings strings) async {
    final DateTime now = DateTime.now();
    final DateTime? picked = await showDatePicker(
      context: context,
      initialDate: _targetDate ?? now,
      firstDate: DateTime(2020, 1, 1),
      lastDate: DateTime(now.year + 10, 12, 31),
      helpText: strings.isBengali ? 'লক্ষ্য তারিখ' : 'Target Date',
    );
    if (picked != null && mounted) {
      setState(() => _targetDate = picked);
    }
  }

  Future<void> _submit(AppStrings strings) async {
    if (_isSaving) {
      return;
    }
    final String name = _nameController.text.trim();
    if (name.isEmpty) {
      setState(() {
        _error = strings.isBengali
            ? 'প্রোজেক্টের নাম লিখুন'
            : 'Please enter a project name';
      });
      return;
    }

    int budgetPaisa = 0;
    final String budgetRaw = _budgetController.text.trim();
    if (budgetRaw.isNotEmpty) {
      final int? parsed = PaisaFormatter.parseToPaisa(budgetRaw);
      if (parsed == null) {
        setState(() {
          _error = strings.isBengali
              ? 'সঠিক বাজেট অঙ্ক লিখুন'
              : 'Please enter a valid budget amount';
        });
        return;
      }
      budgetPaisa = parsed;
    }

    setState(() {
      _isSaving = true;
      _error = null;
    });

    try {
      await ref
          .read(planningRepositoryProvider)
          .createProject(
            familyId: widget.familyId,
            name: name,
            description: _descController.text.trim(),
            budgetPaisa: budgetPaisa,
            targetDate: _targetDate,
          );
      ref.invalidate(projectsOverviewProvider);
      if (mounted) {
        Navigator.of(context).pop();
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _isSaving = false;
          _error = mapPlanningError(error, strings);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final AppLocale locale = ref.watch(appLocaleProvider);
    final AppStrings strings = AppStrings.of(locale);
    final String symbol =
        ref.watch(currentMembershipProvider).value?.family.currencySymbol ??
        r'$';

    return PlanningSheetShell(
      title: strings.isBengali ? 'নতুন প্রোজেক্ট' : 'New Project',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          TextField(
            key: const Key('project_name_input'),
            controller: _nameController,
            autofocus: true,
            decoration: InputDecoration(
              labelText: strings.isBengali ? 'প্রোজেক্টের নাম' : 'Project Name',
              hintText: strings.isBengali
                  ? 'যেমন: কক্সবাজার ভ্রমণ বা ঈদ বাজেট'
                  : 'e.g. Family Trip or Eid Budget',
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const Key('project_budget_input'),
            controller: _budgetController,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(
              suffixIcon: CalculatorButton(controller: _budgetController),
              labelText: strings.isBengali
                  ? 'লক্ষ্য বাজেট (ঐচ্ছিক)'
                  : 'Target Budget (Optional)',
              prefixText: '$symbol ',
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const Key('project_description_input'),
            controller: _descController,
            maxLines: 2,
            decoration: InputDecoration(
              labelText: strings.isBengali
                  ? 'বিবরণ (ঐচ্ছিক)'
                  : 'Description (Optional)',
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: <Widget>[
              Expanded(
                child: OutlinedButton.icon(
                  key: const Key('project_target_date_button'),
                  onPressed: () => _pickDate(strings),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(0, 48),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  icon: const Icon(Icons.event_outlined, size: 18),
                  label: Text(
                    _targetDate != null
                        ? formatPlanningDate(_targetDate!, strings, locale)
                        : (strings.isBengali
                              ? 'লক্ষ্য তারিখ (ঐচ্ছিক)'
                              : 'Target Date (Optional)'),
                  ),
                ),
              ),
              if (_targetDate != null) ...<Widget>[
                const SizedBox(width: 8),
                IconButton(
                  onPressed: () => setState(() => _targetDate = null),
                  icon: const Icon(Icons.clear_rounded),
                ),
              ],
            ],
          ),
          if (_error != null) ...<Widget>[
            const SizedBox(height: 12),
            PlanningInlineErrorBanner(message: _error!),
          ],
          const SizedBox(height: 16),
          FilledButton(
            key: const Key('save_project_button'),
            onPressed: _isSaving ? null : () => _submit(strings),
            child: _isSaving
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : Text(strings.save),
          ),
        ],
      ),
    );
  }
}

class _CreateShoppingListSheet extends ConsumerStatefulWidget {
  const _CreateShoppingListSheet({required this.familyId});

  final String familyId;

  @override
  ConsumerState<_CreateShoppingListSheet> createState() =>
      _CreateShoppingListSheetState();
}

class _CreateShoppingListSheetState
    extends ConsumerState<_CreateShoppingListSheet> {
  final TextEditingController _titleController = TextEditingController();
  DateTime _shoppingDate = DateTime.now();
  String? _selectedProjectId;
  String? _selectedTaskId;
  bool _isSaving = false;
  String? _error;

  @override
  void dispose() {
    _titleController.dispose();
    super.dispose();
  }

  Future<void> _pickDate(AppStrings strings) async {
    final DateTime now = DateTime.now();
    final DateTime? picked = await showDatePicker(
      context: context,
      initialDate: _shoppingDate,
      firstDate: DateTime(2020, 1, 1),
      lastDate: DateTime(now.year + 2, 12, 31),
      helpText: strings.dateLabel,
    );
    if (picked != null && mounted) {
      setState(() => _shoppingDate = picked);
    }
  }

  Future<void> _submit(AppStrings strings) async {
    if (_isSaving) {
      return;
    }
    final String title = _titleController.text.trim();
    if (title.isEmpty) {
      setState(() {
        _error = strings.isBengali
            ? 'বাজারের লিস্টের নাম লিখুন'
            : 'Please enter a shopping list title';
      });
      return;
    }

    setState(() {
      _isSaving = true;
      _error = null;
    });

    try {
      await ref
          .read(planningRepositoryProvider)
          .createShoppingList(
            familyId: widget.familyId,
            title: title,
            shoppingDate: _shoppingDate,
            projectId: _selectedProjectId,
            projectTaskId: _selectedTaskId,
          );
      ref.invalidate(shoppingListsProvider);
      if (mounted) {
        Navigator.of(context).pop();
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _isSaving = false;
          _error = mapPlanningError(error, strings);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final AppLocale locale = ref.watch(appLocaleProvider);
    final AppStrings strings = AppStrings.of(locale);
    final List<FamilyProject> activeProjects =
        (ref.watch(projectsOverviewProvider).value ?? const <FamilyProject>[])
            .where((FamilyProject p) => p.isActive)
            .toList();
    final FamilyProject? selectedProject = activeProjects
        .where((FamilyProject p) => p.id == _selectedProjectId)
        .firstOrNull;
    final List<ProjectTaskItem> projectTasks =
        selectedProject?.tasks ?? const <ProjectTaskItem>[];

    return PlanningSheetShell(
      title: strings.isBengali ? 'নতুন বাজারের লিস্ট' : 'New Shopping List',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          TextField(
            key: const Key('shopping_list_title_input'),
            controller: _titleController,
            autofocus: true,
            decoration: InputDecoration(
              labelText: strings.isBengali ? 'লিস্টের নাম' : 'List Title',
              hintText: strings.isBengali
                  ? 'যেমন: সাপ্তাহিক কাঁচাবাজার'
                  : 'e.g. Weekly Groceries',
            ),
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            key: const Key('shopping_list_date_button'),
            onPressed: () => _pickDate(strings),
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(double.infinity, 48),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ),
            icon: const Icon(Icons.calendar_today_rounded, size: 17),
            label: Text(
              '${strings.dateLabel}: ${formatPlanningDate(_shoppingDate, strings, locale)}',
            ),
          ),
          if (activeProjects.isNotEmpty) ...<Widget>[
            const SizedBox(height: 12),
            DropdownButtonFormField<String?>(
              initialValue: _selectedProjectId,
              decoration: InputDecoration(
                labelText: strings.isBengali
                    ? 'প্রোজেক্টের সাথে যুক্ত করুন (ঐচ্ছিক)'
                    : 'Link to Project (Optional)',
                prefixIcon: const Icon(Icons.flag_outlined, size: 18),
              ),
              items: <DropdownMenuItem<String?>>[
                DropdownMenuItem<String?>(
                  value: null,
                  child: Text(strings.isBengali ? 'কোনো প্রোজেক্ট নয়' : 'None'),
                ),
                ...activeProjects.map(
                  (FamilyProject p) => DropdownMenuItem<String?>(
                    value: p.id,
                    child: Text(p.name),
                  ),
                ),
              ],
              onChanged: (String? value) {
                setState(() {
                  _selectedProjectId = value;
                  _selectedTaskId = null;
                });
              },
            ),
          ],
          if (selectedProject != null && projectTasks.isNotEmpty) ...<Widget>[
            const SizedBox(height: 12),
            DropdownButtonFormField<String?>(
              initialValue: _selectedTaskId,
              decoration: InputDecoration(
                labelText: strings.isBengali
                    ? 'প্রোজেক্টের টাস্ক (ঐচ্ছিক)'
                    : 'Project Task (Optional)',
                prefixIcon: const Icon(Icons.checklist_rounded, size: 18),
              ),
              items: <DropdownMenuItem<String?>>[
                DropdownMenuItem<String?>(
                  value: null,
                  child: Text(
                    strings.isBengali ? 'নির্দিষ্ট টাস্ক নয়' : 'None',
                  ),
                ),
                ...projectTasks.map(
                  (ProjectTaskItem t) => DropdownMenuItem<String?>(
                    value: t.id,
                    child: Text(t.name),
                  ),
                ),
              ],
              onChanged: (String? value) =>
                  setState(() => _selectedTaskId = value),
            ),
          ],
          if (_error != null) ...<Widget>[
            const SizedBox(height: 12),
            PlanningInlineErrorBanner(message: _error!),
          ],
          const SizedBox(height: 16),
          FilledButton(
            key: const Key('save_shopping_list_button'),
            onPressed: _isSaving ? null : () => _submit(strings),
            child: _isSaving
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : Text(strings.save),
          ),
        ],
      ),
    );
  }
}
