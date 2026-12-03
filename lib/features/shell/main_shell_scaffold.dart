import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/supabase/supabase_client_provider.dart';
import '../../core/theme/app_theme.dart';
import '../assets/assets_screen.dart';
import '../dashboard/dashboard_screen.dart';
import '../transactions/quick_entry_sheet.dart';
import '../transactions/transactions_screen.dart';

/// Callback type wired in Task 8 to launch `showQuickEntrySheet`.
typedef QuickEntryLauncher = void Function(BuildContext context);

/// Manages the active tab index (`0`=Home, `1`=Transactions, `2`=Assets, `3`=Reports).
class SelectedShellTabNotifier extends Notifier<int> {
  @override
  int build() => 0;

  void setTab(int index) {
    if (index >= 0 && index < 4 && state != index) {
      state = index;
    }
  }
}

/// Active bottom navigation tab index.
final NotifierProvider<SelectedShellTabNotifier, int> selectedShellTabProvider =
    NotifierProvider<SelectedShellTabNotifier, int>(
  SelectedShellTabNotifier.new,
);

/// Optional launcher invoked by the center `+` quick entry FAB; defaults to
/// launching [showQuickEntrySheet].
final Provider<QuickEntryLauncher?> quickEntryLauncherProvider =
    Provider<QuickEntryLauncher?>(
  (Ref ref) => (BuildContext context) {
    showQuickEntrySheet(context);
  },
);

/// Pluggable builders for the 4 shell tabs so Tasks 8–10 can swap in screens
/// without modifying [MainShellScaffold].
final Provider<List<WidgetBuilder>> shellTabBuildersProvider =
    Provider<List<WidgetBuilder>>(
  (Ref ref) => <WidgetBuilder>[
    (BuildContext _) => const DashboardScreen(),
    (BuildContext _) => const TransactionsScreen(),
    (BuildContext _) => const AssetsScreen(),
    (BuildContext _) => const _PlaceholderTabScreen(tabIndex: 3),
  ],
);

/// Main authenticated application shell featuring the soft lavender-white canvas,
/// floating 4-tab pill bottom bar, and raised glowing indigo `+` center FAB.
class MainShellScaffold extends ConsumerWidget {
  const MainShellScaffold({super.key});

  void _handleQuickEntryTap(
    BuildContext context,
    WidgetRef ref,
    AppStrings strings,
  ) {
    final QuickEntryLauncher? launcher = ref.read(quickEntryLauncherProvider);
    if (launcher != null) {
      launcher(context);
      return;
    }

    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            strings.isBengali
                ? '${strings.quickAddLabel} শীঘ্রই যুক্ত হবে'
                : '${strings.quickAddLabel} is coming soon',
          ),
          behavior: SnackBarBehavior.floating,
          backgroundColor: AppColors.indigoStart,
        ),
      );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AppLocale locale = ref.watch(appLocaleProvider);
    final AppStrings strings = AppStrings.of(locale);
    final int selectedTab = ref.watch(selectedShellTabProvider);
    final List<WidgetBuilder> builders = ref.watch(shellTabBuildersProvider);
    final int activeIndex =
        builders.isEmpty ? 0 : selectedTab.clamp(0, builders.length - 1);

    return Scaffold(
      resizeToAvoidBottomInset: false,
      body: Container(
        decoration: AppTheme.canvasBackgroundDecoration,
        child: Stack(
          children: <Widget>[
            Positioned.fill(
              child: builders.isEmpty
                  ? const DashboardScreen()
                  : builders[activeIndex](context),
            ),
            Positioned(
              left: 16,
              right: 16,
              bottom: 12,
              child: SafeArea(
                top: false,
                child: SizedBox(
                  height: 84,
                  child: Stack(
                    alignment: Alignment.bottomCenter,
                    children: <Widget>[
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 0,
                        height: 66,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                          decoration: BoxDecoration(
                            color: AppColors.cardWhite,
                            borderRadius: BorderRadius.circular(28),
                            border: Border.all(
                              color: AppColors.borderSubtle,
                              width: 0.75,
                            ),
                            boxShadow: <BoxShadow>[
                              BoxShadow(
                                color: AppColors.navyHeader
                                    .withValues(alpha: 0.08),
                                blurRadius: 24,
                                offset: const Offset(0, 10),
                              ),
                            ],
                          ),
                          child: Row(
                            children: <Widget>[
                              Expanded(
                                child: _FloatingNavTab(
                                  label: strings.navHome,
                                  icon: Icons.home_outlined,
                                  activeIcon: Icons.home_rounded,
                                  selected: activeIndex == 0,
                                  onTap: () => ref
                                      .read(selectedShellTabProvider.notifier)
                                      .setTab(0),
                                ),
                              ),
                              Expanded(
                                child: _FloatingNavTab(
                                  label: strings.navTransactions,
                                  icon: Icons.receipt_long_outlined,
                                  activeIcon: Icons.receipt_long_rounded,
                                  selected: activeIndex == 1,
                                  onTap: () => ref
                                      .read(selectedShellTabProvider.notifier)
                                      .setTab(1),
                                ),
                              ),
                              const SizedBox(width: 72),
                              Expanded(
                                child: _FloatingNavTab(
                                  label: strings.navAssets,
                                  icon: Icons.account_balance_wallet_outlined,
                                  activeIcon:
                                      Icons.account_balance_wallet_rounded,
                                  selected: activeIndex == 2,
                                  onTap: () => ref
                                      .read(selectedShellTabProvider.notifier)
                                      .setTab(2),
                                ),
                              ),
                              Expanded(
                                child: _FloatingNavTab(
                                  label: strings.navReports,
                                  icon: Icons.bar_chart_outlined,
                                  activeIcon: Icons.bar_chart_rounded,
                                  selected: activeIndex == 3,
                                  onTap: () => ref
                                      .read(selectedShellTabProvider.notifier)
                                      .setTab(3),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      Positioned(
                        top: 0,
                        child: _CenterQuickEntryFab(
                          key: const Key('center_quick_entry_fab'),
                          tooltip: strings.quickAddLabel,
                          onTap: () =>
                              _handleQuickEntryTap(context, ref, strings),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _FloatingNavTab extends StatelessWidget {
  const _FloatingNavTab({
    required this.label,
    required this.icon,
    required this.activeIcon,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final IconData activeIcon;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final Color color =
        selected ? AppColors.indigoStart : AppColors.textSecondary;

    return InkWell(
      borderRadius: BorderRadius.circular(20),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 2),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: <Widget>[
            AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
              decoration: BoxDecoration(
                color: selected
                    ? AppColors.indigoStart.withValues(alpha: 0.12)
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(999),
              ),
              child: Icon(
                selected ? activeIcon : icon,
                size: 22,
                color: color,
              ),
            ),
            const SizedBox(height: 2),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                label,
                maxLines: 1,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: color,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CenterQuickEntryFab extends StatelessWidget {
  const _CenterQuickEntryFab({
    super.key,
    required this.tooltip,
    required this.onTap,
  });

  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.transparent,
        shape: const CircleBorder(),
        child: InkWell(
          onTap: onTap,
          customBorder: const CircleBorder(),
          child: Container(
            width: 58,
            height: 58,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: <Color>[AppColors.indigoStart, AppColors.indigoEnd],
              ),
              border: Border.all(color: Colors.white, width: 3),
              boxShadow: <BoxShadow>[
                BoxShadow(
                  color: AppColors.indigoStart.withValues(alpha: 0.42),
                  blurRadius: 18,
                  offset: const Offset(0, 8),
                ),
              ],
            ),
            child: const Icon(
              Icons.add_rounded,
              color: Colors.white,
              size: 30,
            ),
          ),
        ),
      ),
    );
  }
}

class _PlaceholderTabScreen extends ConsumerWidget {
  const _PlaceholderTabScreen({required this.tabIndex});

  final int tabIndex;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AppStrings strings = AppStrings.of(ref.watch(appLocaleProvider));
    final String title;
    final IconData icon;

    switch (tabIndex) {
      case 1:
        title = strings.navTransactions;
        icon = Icons.receipt_long_rounded;
      case 2:
        title = strings.navAssets;
        icon = Icons.account_balance_wallet_rounded;
      default:
        title = strings.navReports;
        icon = Icons.bar_chart_rounded;
    }

    return SafeArea(
      child: Center(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 24, 24, 108),
          child: Container(
            padding: const EdgeInsets.all(24),
            decoration: AppTheme.elevatedCardDecoration(),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Container(
                  width: 52,
                  height: 52,
                  decoration: BoxDecoration(
                    color: AppColors.indigoStart.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Icon(icon, color: AppColors.indigoStart, size: 26),
                ),
                const SizedBox(height: 14),
                Text(
                  title,
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 6),
                Text(
                  strings.isBengali
                      ? 'এই ট্যাবটি পরবর্তী ধাপে যুক্ত হবে'
                      : 'This section will be connected next',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
