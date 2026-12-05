import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/models/accounting_models.dart';
import '../../core/money/paisa_formatter.dart';
import '../../core/theme/app_theme.dart';
import '../transactions/transactions_repository.dart';

/// Returns semantic status color for budget/project utilization `[usedPercent]`:
/// green `<80%`, amber `80–99%`, red `>=100%`.
Color planningProgressColor(double usedPercent) {
  if (usedPercent >= 100.0) {
    return AppColors.expenseRed;
  }
  if (usedPercent >= 80.0) {
    return const Color(0xFFD97706);
  }
  return AppColors.incomeGreen;
}

/// Returns a soft pastel background tint matching [planningProgressColor].
Color planningProgressSoftColor(double usedPercent) {
  if (usedPercent >= 100.0) {
    return AppColors.expenseSoft;
  }
  if (usedPercent >= 80.0) {
    return const Color(0xFFFEF3C7);
  }
  return AppColors.incomeSoft;
}

/// Smooth rounded horizontal progress bar with green/amber/red budget coloring.
class PlanningProgressBar extends StatelessWidget {
  const PlanningProgressBar({
    super.key,
    required this.usedPercent,
    this.hasBudget = true,
    this.height = 8,
    this.overrideColor,
  });

  final double usedPercent;
  final bool hasBudget;
  final double height;
  final Color? overrideColor;

  @override
  Widget build(BuildContext context) {
    final double clampedRatio =
        hasBudget ? (usedPercent.clamp(0.0, 100.0) / 100.0) : 0.0;
    final Color fillColor = overrideColor ??
        (hasBudget ? planningProgressColor(usedPercent) : AppColors.borderSubtle);

    return ClipRRect(
      borderRadius: BorderRadius.circular(999),
      child: Container(
        height: height,
        width: double.infinity,
        color: AppColors.canvasBottom,
        child: Align(
          alignment: Alignment.centerLeft,
          child: AnimatedFractionallySizedBox(
            duration: const Duration(milliseconds: 280),
            curve: Curves.easeOutCubic,
            widthFactor: clampedRatio,
            heightFactor: 1,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: fillColor,
                borderRadius: BorderRadius.circular(999),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Visual icon and pastel color pair for an expense category name.
class CategoryVisualStyle {
  const CategoryVisualStyle({
    required this.icon,
    required this.foreground,
    required this.background,
  });

  final IconData icon;
  final Color foreground;
  final Color background;
}

/// Resolves an icon and pastel color badge for [categoryName].
CategoryVisualStyle planningCategoryVisual(
  String categoryName, {
  int fallbackIndex = 0,
}) {
  final String lower = categoryName.toLowerCase();
  if (categoryName.contains('বাজার') ||
      categoryName.contains('খাবার') ||
      lower.contains('food') ||
      lower.contains('grocer')) {
    return const CategoryVisualStyle(
      icon: Icons.shopping_basket_rounded,
      foreground: Color(0xFF16A34A),
      background: Color(0xFFDCFCE7),
    );
  }
  if (categoryName.contains('চিকিৎসা') ||
      categoryName.contains('ওষুধ') ||
      lower.contains('med') ||
      lower.contains('health')) {
    return const CategoryVisualStyle(
      icon: Icons.medical_services_rounded,
      foreground: Color(0xFFEF4444),
      background: Color(0xFFFEE2E2),
    );
  }
  if (categoryName.contains('বাসা') ||
      categoryName.contains('ভাড়া') ||
      lower.contains('rent') ||
      lower.contains('home')) {
    return const CategoryVisualStyle(
      icon: Icons.home_work_rounded,
      foreground: Color(0xFF4F5DF5),
      background: Color(0xFFE0E7FF),
    );
  }
  if (categoryName.contains('যাতায়াত') ||
      categoryName.contains('গাড়ি') ||
      lower.contains('transport') ||
      lower.contains('travel')) {
    return const CategoryVisualStyle(
      icon: Icons.directions_bus_rounded,
      foreground: Color(0xFF0284C7),
      background: Color(0xFFE0F2FE),
    );
  }
  if (categoryName.contains('বিল') ||
      categoryName.contains('বিদ্যুৎ') ||
      categoryName.contains('গ্যাস') ||
      categoryName.contains('ইন্টারনেট') ||
      lower.contains('bill') ||
      lower.contains('util')) {
    return const CategoryVisualStyle(
      icon: Icons.bolt_rounded,
      foreground: Color(0xFFD97706),
      background: Color(0xFFFEF3C7),
    );
  }
  if (categoryName.contains('শিক্ষা') ||
      categoryName.contains('বই') ||
      lower.contains('edu') ||
      lower.contains('school')) {
    return const CategoryVisualStyle(
      icon: Icons.school_rounded,
      foreground: Color(0xFF7C3AED),
      background: Color(0xFFEDE9FE),
    );
  }

  final Color fg =
      AppColors.chartPalette[fallbackIndex % AppColors.chartPalette.length];
  return CategoryVisualStyle(
    icon: Icons.category_rounded,
    foreground: fg,
    background: fg.withValues(alpha: 0.14),
  );
}

/// Pastel rounded icon badge used across budget categories and shopping breakdowns.
class CategoryIconBadge extends StatelessWidget {
  const CategoryIconBadge({
    super.key,
    required this.categoryName,
    this.fallbackIndex = 0,
    this.size = 42,
  });

  final String categoryName;
  final int fallbackIndex;
  final double size;

  @override
  Widget build(BuildContext context) {
    final CategoryVisualStyle style = planningCategoryVisual(
      categoryName,
      fallbackIndex: fallbackIndex,
    );
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: style.background,
        borderRadius: BorderRadius.circular(size * 0.32),
      ),
      child: Icon(
        style.icon,
        color: style.foreground,
        size: size * 0.5,
      ),
    );
  }
}

/// Consistent rounded modal bottom sheet wrapper for planning forms.
class PlanningSheetShell extends StatelessWidget {
  const PlanningSheetShell({
    super.key,
    required this.title,
    required this.child,
    this.subtitle,
  });

  final String title;
  final String? subtitle;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final double viewInsetsBottom = MediaQuery.viewInsetsOf(context).bottom;
    final double maxHeight = MediaQuery.sizeOf(context).height * 0.92;

    return Material(
      color: Colors.transparent,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: Container(
          decoration: const BoxDecoration(
            color: AppColors.cardWhite,
            borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
          ),
          padding: EdgeInsets.only(bottom: viewInsetsBottom),
          child: SafeArea(
            top: false,
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 10, 20, 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Center(
                    child: Container(
                      width: 40,
                      height: 4,
                      decoration: BoxDecoration(
                        color: AppColors.borderSubtle,
                        borderRadius: BorderRadius.circular(999),
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Text(
                              title,
                              style: Theme.of(context).textTheme.titleLarge,
                            ),
                            if (subtitle != null &&
                                subtitle!.trim().isNotEmpty) ...<Widget>[
                              const SizedBox(height: 2),
                              Text(
                                subtitle!,
                                style: Theme.of(context).textTheme.bodyMedium,
                              ),
                            ],
                          ],
                        ),
                      ),
                      IconButton(
                        onPressed: () => Navigator.of(context).pop(),
                        icon: const Icon(Icons.close_rounded),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  child,
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Standard loading card for planning views.
class PlanningLoadingCard extends StatelessWidget {
  const PlanningLoadingCard({super.key, required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(28),
      decoration: AppTheme.elevatedCardDecoration(radius: 22),
      child: Column(
        children: <Widget>[
          const CircularProgressIndicator(color: AppColors.indigoStart),
          const SizedBox(height: 12),
          Text(message, style: Theme.of(context).textTheme.bodyMedium),
        ],
      ),
    );
  }
}

/// Standard error card with retry action for planning views.
class PlanningErrorCard extends StatelessWidget {
  const PlanningErrorCard({
    super.key,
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
      padding: const EdgeInsets.all(24),
      decoration: AppTheme.elevatedCardDecoration(radius: 22),
      child: Column(
        children: <Widget>[
          const Icon(
            Icons.cloud_off_rounded,
            color: AppColors.expenseRed,
            size: 32,
          ),
          const SizedBox(height: 10),
          Text(
            message,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodyMedium,
          ),
          const SizedBox(height: 14),
          FilledButton(
            style: FilledButton.styleFrom(minimumSize: const Size(140, 44)),
            onPressed: onRetry,
            child: Text(retryLabel),
          ),
        ],
      ),
    );
  }
}

/// Standard empty-state card for planning tabs and detail screens.
class PlanningEmptyCard extends StatelessWidget {
  const PlanningEmptyCard({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
  });

  final IconData icon;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(26),
      decoration: AppTheme.elevatedCardDecoration(radius: 22),
      child: Column(
        children: <Widget>[
          Container(
            width: 52,
            height: 52,
            decoration: BoxDecoration(
              color: AppColors.indigoStart.withValues(alpha: 0.1),
              shape: BoxShape.circle,
            ),
            child: Icon(icon, color: AppColors.indigoStart, size: 26),
          ),
          const SizedBox(height: 12),
          Text(
            title,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 4),
          Text(
            subtitle,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodyMedium,
          ),
        ],
      ),
    );
  }
}

/// Inline validation or RPC error banner inside modal forms.
class PlanningInlineErrorBanner extends StatelessWidget {
  const PlanningInlineErrorBanner({super.key, required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: AppColors.expenseSoft,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        message,
        style: const TextStyle(
          fontSize: 12.5,
          fontWeight: FontWeight.w600,
          color: AppColors.expenseRed,
        ),
      ),
    );
  }
}

/// Formats integer [paisa] for pre-filling text inputs without currency symbols.
String formatEditablePaisa(int paisa) {
  if (paisa <= 0) {
    return '';
  }
  final int whole = paisa ~/ 100;
  final int rem = paisa % 100;
  if (rem == 0) {
    return whole.toString();
  }
  return '$whole.${rem.toString().padLeft(2, '0')}';
}

/// Formats a calendar [date] into localized Bengali/English readable date text.
String formatPlanningDate(
  DateTime date,
  AppStrings strings,
  AppLocale locale,
) {
  final DateTime now = DateTime.now();
  final DateTime today = DateTime(now.year, now.month, now.day);
  final DateTime target = DateTime(date.year, date.month, date.day);
  if (target == today) {
    return strings.today;
  }
  if (target == today.subtract(const Duration(days: 1))) {
    return strings.yesterday;
  }
  final String day =
      PaisaFormatter.toLocalizedDigits(date.day.toString(), locale);
  final String year =
      PaisaFormatter.toLocalizedDigits(date.year.toString(), locale);
  return '$day ${strings.monthName(date.month)} $year';
}

/// Displays a floating feedback snackbar.
void showPlanningSnackBar(
  BuildContext context,
  String message, {
  bool isError = false,
}) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(message),
        behavior: SnackBarBehavior.floating,
        backgroundColor: isError ? AppColors.expenseRed : AppColors.incomeGreen,
      ),
    );
}

/// Pushes a planning sub-route using GoRouter when mounted, or falls back to
/// `Navigator.push` in standalone widget tests.
Future<void> navigateToPlanningRoute(
  BuildContext context, {
  required String path,
  required WidgetBuilder fallbackBuilder,
}) {
  final GoRouter? router = GoRouter.maybeOf(context);
  if (router != null) {
    return router.push(path);
  }
  return Navigator.of(context).push<void>(
    MaterialPageRoute<void>(builder: fallbackBuilder),
  );
}

/// Active non-archived `EXPENSE` category accounts for budgets and shopping items.
List<FamilyAccount> activeExpenseCategories(List<FamilyAccount> all) {
  return all
      .where(
        (FamilyAccount a) =>
            !a.isArchived &&
            !a.isSystem &&
            a.accountType == AccountType.expense &&
            a.subtype == AccountSubtype.category,
      )
      .toList();
}

/// Active funding accounts permitted by `post_shopping_list_to_ledger`:
/// liquid `ASSET` (`CASH`/`BANK`/`MFS`) for `MEMBER` (own+joint), plus
/// `CREDIT_CARD` for `HEAD`.
List<FamilyAccount> allowedShoppingFundingAccounts(
  List<FamilyAccount> all,
  FamilyMember me,
) {
  return filterAllowedSourceAccounts(all, me)
      .where(
        (FamilyAccount a) =>
            a.isLiquid ||
            (a.accountType == AccountType.liability &&
                a.subtype == AccountSubtype.creditCard),
      )
      .toList();
}
