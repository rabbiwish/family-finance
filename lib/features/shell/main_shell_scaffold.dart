import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/supabase/supabase_client_provider.dart';
import '../../core/theme/app_theme.dart';
import '../assets/assets_screen.dart';
import '../dashboard/dashboard_provider.dart';
import '../dashboard/dashboard_screen.dart';
import '../planning/planning_hub_screen.dart';
import '../share_capture/share_intent_host.dart';
import '../transactions/quick_entry_sheet.dart';
import '../transactions/transactions_repository.dart';
import '../transactions/transactions_screen.dart';
import '../updater/auto_update_checker.dart';
import 'ledger_live_sync.dart';

/// Callback type wired in Task 8 to launch `showQuickEntrySheet`.
typedef QuickEntryLauncher = void Function(BuildContext context);

/// Manages the active tab index (`0`=Home, `1`=Transactions, `2`=Planning,
/// `3`=Accounts). Reports open from the Home header.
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

/// Pluggable builders for the 4 shell tabs (`Home`, `Transactions`,
/// `Planning`, `Accounts`).
final Provider<List<WidgetBuilder>> shellTabBuildersProvider =
    Provider<List<WidgetBuilder>>(
      (Ref ref) => <WidgetBuilder>[
        (BuildContext _) => const DashboardScreen(),
        (BuildContext _) => const TransactionsScreen(),
        (BuildContext _) => const PlanningHubScreen(embedded: true),
        (BuildContext _) => const AssetsScreen(),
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
          backgroundColor: AppColors.brandFill,
        ),
      );
  }

  void _selectTab(WidgetRef ref, int index) {
    final int prev = ref.read(selectedShellTabProvider);
    ref.read(selectedShellTabProvider.notifier).setTab(index);
    if (prev != index && ref.read(supabaseClientProvider) != null) {
      if (index == 0) {
        ref.invalidate(dashboardSummaryProvider);
      } else if (index == 1) {
        ref.invalidate(transactionsListProvider);
        ref.invalidate(familyLedgerMetadataProvider);
      } else if (index == 3) {
        ref.invalidate(familyLedgerMetadataProvider);
      }
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AppLocale locale = ref.watch(appLocaleProvider);
    final AppStrings strings = AppStrings.of(locale);
    final int selectedTab = ref.watch(selectedShellTabProvider);
    final List<WidgetBuilder> builders = ref.watch(shellTabBuildersProvider);
    final int activeIndex = builders.isEmpty
        ? 0
        : selectedTab.clamp(0, builders.length - 1);

    return Scaffold(
      resizeToAvoidBottomInset: false,
      body: AutoUpdateCheckerHost(
        child: LedgerLiveSyncHost(
          child: ShareIntentHost(
            child: Container(
          decoration: AppTheme.canvasBackgroundDecoration,
          child: Stack(
          children: <Widget>[
            Positioned.fill(
              child: builders.isEmpty
                  ? const DashboardScreen()
                  : builders[activeIndex](context),
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  SizedBox(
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
                              borderRadius: const BorderRadius.vertical(
                                top: Radius.circular(22),
                              ),
                              boxShadow: <BoxShadow>[
                                BoxShadow(
                                  color: AppColors.navyHeader.withValues(
                                    alpha: 0.08,
                                  ),
                                  blurRadius: 24,
                                  offset: const Offset(0, -2),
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
                                    onTap: () => _selectTab(ref, 0),
                                  ),
                                ),
                                Expanded(
                                  child: _FloatingNavTab(
                                    label: strings.navTransactions,
                                    icon: Icons.receipt_long_outlined,
                                    activeIcon: Icons.receipt_long_rounded,
                                    selected: activeIndex == 1,
                                    onTap: () => _selectTab(ref, 1),
                                  ),
                                ),
                                const SizedBox(width: 72),
                                Expanded(
                                  child: _FloatingNavTab(
                                    label: strings.isBengali
                                        ? 'পরিকল্পনা'
                                        : 'Planning',
                                    icon: Icons.event_note_outlined,
                                    activeIcon: Icons.event_note_rounded,
                                    selected: activeIndex == 2,
                                    onTap: () => _selectTab(ref, 2),
                                  ),
                                ),
                                Expanded(
                                  child: _FloatingNavTab(
                                    label: strings.isBengali
                                        ? 'হিসাব'
                                        : 'Accounts',
                                    icon: Icons.account_balance_wallet_outlined,
                                    activeIcon:
                                        Icons.account_balance_wallet_rounded,
                                    selected: activeIndex == 3,
                                    onTap: () => _selectTab(ref, 3),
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
                  Container(
                    height: MediaQuery.of(context).padding.bottom,
                    color: AppColors.cardWhite,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      ),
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
    final Color color = selected
        ? AppColors.indigoStart
        : AppColors.textSecondary;

    return InkWell(
      borderRadius: BorderRadius.circular(22),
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
              child: Icon(selected ? activeIcon : icon, size: 22, color: color),
            ),
            const SizedBox(height: 2),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                label,
                maxLines: 1,
                style: TextStyle(
                  fontSize: AppText.caption,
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
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: <Color>[AppColors.brandFill, AppColors.brandFillEnd],
              ),
              border: Border.all(color: AppColors.cardWhite, width: 3),
              boxShadow: <BoxShadow>[
                BoxShadow(
                  color: AppColors.shadowTint.withValues(alpha: 0.42),
                  blurRadius: 18,
                  offset: const Offset(0, 8),
                ),
              ],
            ),
            child: const Icon(Icons.add_rounded, color: Colors.white, size: 30),
          ),
        ),
      ),
    );
  }
}
