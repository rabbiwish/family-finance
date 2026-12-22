import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'core/l10n/app_strings.dart';
import 'core/supabase/supabase_client_provider.dart';
import 'core/theme/app_theme.dart';
import 'features/admin_control/app_control_models.dart';
import 'features/app_lock/app_lock.dart';
import 'features/home_widget/home_widget_sync.dart';
import 'features/settings/member_limits_screen.dart';
import 'features/offline/offline_sync.dart';
import 'features/admin_control/app_control_repository.dart';
import 'features/admin_control/remote_control_gate.dart';
import 'features/admin_control/super_admin_screen.dart';
import 'features/assets/account_statement_screen.dart';
import 'features/assistant/ai_assistant_screen.dart';
import 'features/auth/auth_repository.dart';
import 'features/auth/login_screen.dart';
import 'features/credit_cards/credit_cards_screen.dart';
import 'features/dashboard/category_transactions_screen.dart';
import 'features/dashboard/spending_breakdown_screen.dart';
import 'features/investments/investment_detail_screen.dart';
import 'features/investments/investments_screen.dart';
import 'features/loans/loans_screen.dart';
import 'core/money/paisa_formatter.dart';
import 'features/dues/dues_models.dart';
import 'features/dues/dues_repository.dart';
import 'features/dues/dues_screen.dart';
import 'features/receipts/receipt_vault_screen.dart';
import 'features/recurring/recurring_bills_screen.dart';
import 'features/notifications/notifications_screen.dart';
import 'features/notifications/push_notification_service.dart';
import 'features/onboarding/family_setup_screen.dart';
import 'features/onboarding/onboarding_repository.dart';
import 'features/onboarding/qr_scan_join_screen.dart';
import 'features/planning/planning_hub_screen.dart';
import 'features/reports/reports_screen.dart';
import 'features/reports/year_review_screen.dart';
import 'features/planning/project_detail_screen.dart';
import 'features/planning/shopping_list_detail_screen.dart';
import 'features/reconciliation/daily_cash_reconciliation_screen.dart';
import 'features/settings/category_manager_screen.dart';
import 'features/settings/settings_screen.dart';
import 'features/goals/dream_goals_screen.dart';
import 'features/shell/main_shell_scaffold.dart';
import 'features/transactions/quick_entry_sheet.dart';
import 'features/sms_automation/iphone_shortcut_screen.dart';
import 'features/wealth/wealth_vault_screen.dart';
import 'features/zakat/zakat_calculator_screen.dart';

class _RouterRefreshNotifier extends ChangeNotifier {
  void refresh() => notifyListeners();
}

/// Application [GoRouter] enforcing auth and active family membership guards.
final Provider<GoRouter> routerProvider = Provider<GoRouter>((Ref ref) {
  final _RouterRefreshNotifier refreshNotifier = _RouterRefreshNotifier();
  ref.onDispose(refreshNotifier.dispose);

  ref.listen<AsyncValue<AuthUserSnapshot?>>(
    authStateProvider,
    (_, _) => refreshNotifier.refresh(),
  );
  ref.listen<AsyncValue<ActiveFamilyContext?>>(
    currentMembershipProvider,
    (_, _) => refreshNotifier.refresh(),
  );

  return GoRouter(
    initialLocation: '/login',
    refreshListenable: refreshNotifier,
    redirect: (BuildContext context, GoRouterState state) {
      final AsyncValue<AuthUserSnapshot?> authState = ref.read(
        authStateProvider,
      );
      if (authState.isLoading && !authState.hasValue) {
        return null;
      }

      final String location = state.matchedLocation;
      final AuthUserSnapshot? user = authState.value;

      if (user == null) {
        return location == '/login' ? null : '/login';
      }

      final AsyncValue<ActiveFamilyContext?> membershipState = ref.read(
        currentMembershipProvider,
      );
      if (membershipState.isLoading && !membershipState.hasValue) {
        return null;
      }

      final ActiveFamilyContext? membership = membershipState.value;
      if (membership == null) {
        if (location == '/setup' || location == '/setup/scan-qr') {
          return null;
        }
        return '/setup';
      }

      if (location == '/login' ||
          location == '/' ||
          location.startsWith('/setup')) {
        return '/home';
      }

      return null;
    },
    routes: <RouteBase>[
      GoRoute(path: '/', redirect: (_, _) => '/login'),
      GoRoute(
        path: '/login',
        builder: (BuildContext context, GoRouterState state) =>
            const LoginScreen(),
      ),
      GoRoute(
        path: '/setup',
        builder: (BuildContext context, GoRouterState state) =>
            const FamilySetupScreen(),
        routes: <RouteBase>[
          GoRoute(
            path: 'scan-qr',
            builder: (BuildContext context, GoRouterState state) =>
                const QrScanJoinScreen(),
          ),
        ],
      ),
      GoRoute(
        path: '/home',
        builder: (BuildContext context, GoRouterState state) =>
            const MainShellScaffold(),
      ),
      GoRoute(
        path: '/settings',
        builder: (BuildContext context, GoRouterState state) =>
            const SettingsScreen(),
        routes: <RouteBase>[
          GoRoute(
            path: 'categories',
            builder: (BuildContext context, GoRouterState state) =>
                const CategoryManagerScreen(),
          ),
        ],
      ),
      GoRoute(
        path: '/reports',
        builder: (BuildContext context, GoRouterState state) => ReportsPage(
          initialYearMonth: state.uri.queryParameters['month'],
        ),
      ),
      GoRoute(
        path: '/spending-breakdown',
        builder: (BuildContext context, GoRouterState state) =>
            SpendingBreakdownScreen(
          initialYearMonth: state.uri.queryParameters['month'],
        ),
        routes: <RouteBase>[
          GoRoute(
            path: 'category',
            builder: (BuildContext context, GoRouterState state) =>
                CategoryTransactionsScreen(
              yearMonth: state.uri.queryParameters['month'] ?? '',
              categoryName: state.uri.queryParameters['name'] ?? '',
            ),
          ),
        ],
      ),
      GoRoute(
        path: '/accounts/:id/statement',
        builder: (BuildContext context, GoRouterState state) =>
            AccountStatementScreen(
          accountId: state.pathParameters['id'] ?? '',
          initialYearMonth: state.uri.queryParameters['month'],
        ),
      ),
      GoRoute(
        path: '/year-review',
        builder: (BuildContext context, GoRouterState state) =>
            YearReviewScreen(
              initialYear: int.tryParse(state.uri.queryParameters['year'] ?? ''),
            ),
      ),
      GoRoute(
        path: '/member-limits',
        builder: (BuildContext context, GoRouterState state) =>
            const MemberLimitsScreen(),
      ),
      GoRoute(
        path: '/loans',
        builder: (BuildContext context, GoRouterState state) =>
            const LoansScreen(),
      ),
      GoRoute(
        path: '/dues',
        builder: (BuildContext context, GoRouterState state) =>
            const DuesScreen(),
      ),
      GoRoute(
        path: '/recurring-bills',
        builder: (BuildContext context, GoRouterState state) =>
            const RecurringBillsScreen(),
      ),
      GoRoute(
        path: '/receipts',
        builder: (BuildContext context, GoRouterState state) =>
            const ReceiptVaultScreen(),
      ),
      GoRoute(
        path: '/zakat',
        builder: (BuildContext context, GoRouterState state) =>
            const ZakatCalculatorScreen(),
      ),
      GoRoute(
        path: '/goals',
        builder: (BuildContext context, GoRouterState state) =>
            const DreamGoalsScreen(),
      ),
      GoRoute(
        path: '/assistant',
        builder: (BuildContext context, GoRouterState state) =>
            const AiAssistantScreen(),
      ),
      GoRoute(
        path: '/iphone-shortcut',
        builder: (BuildContext context, GoRouterState state) =>
            const IphoneShortcutScreen(),
      ),
      GoRoute(
        path: '/wealth',
        builder: (BuildContext context, GoRouterState state) {
          final int tab =
              int.tryParse(state.uri.queryParameters['tab'] ?? '') ?? 0;
          return WealthVaultScreen(initialTab: tab.clamp(0, 1));
        },
      ),
      GoRoute(
        path: '/credit-cards',
        builder: (BuildContext context, GoRouterState state) =>
            const CreditCardsScreen(),
      ),
      GoRoute(
        path: '/investments',
        builder: (BuildContext context, GoRouterState state) =>
            const InvestmentsScreen(),
        routes: <RouteBase>[
          GoRoute(
            path: ':id',
            builder: (BuildContext context, GoRouterState state) =>
                InvestmentDetailScreen(
                  investmentId: state.pathParameters['id'] ?? '',
                ),
          ),
        ],
      ),
      GoRoute(
        path: '/planning',
        builder: (BuildContext context, GoRouterState state) {
          final int tab =
              int.tryParse(state.uri.queryParameters['tab'] ?? '') ?? 0;
          return PlanningHubScreen(initialTab: tab.clamp(0, 2));
        },
        routes: <RouteBase>[
          GoRoute(
            path: 'project/:id',
            builder: (BuildContext context, GoRouterState state) {
              final String projectId = state.pathParameters['id'] ?? '';
              return ProjectDetailScreen(projectId: projectId);
            },
          ),
          GoRoute(
            path: 'shopping/:id',
            builder: (BuildContext context, GoRouterState state) {
              final String listId = state.pathParameters['id'] ?? '';
              return ShoppingListDetailScreen(shoppingListId: listId);
            },
          ),
        ],
      ),
      GoRoute(
        path: '/reconcile-cash',
        builder: (BuildContext context, GoRouterState state) =>
            const DailyCashReconciliationScreen(),
      ),
      GoRoute(
        path: '/notifications',
        builder: (BuildContext context, GoRouterState state) =>
            const NotificationsScreen(),
      ),
      GoRoute(
        path: '/admin',
        builder: (BuildContext context, GoRouterState state) =>
            const SuperAdminScreen(),
      ),
    ],
  );
});

/// Root application widget configured with [AppTheme.lightTheme], [routerProvider],
/// [RemoteControlGate], and background push-token sync.
class FamilyFinanceApp extends ConsumerWidget {
  const FamilyFinanceApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final GoRouter router = ref.watch(routerProvider);
    unawaited(
      ref
          .read(pushNotificationServiceProvider)
          .listenForOpenedNotifications((String route) => router.push(route)),
    );
    wireHomeWidget(ref);
    unawaited(
      listenHomeWidgetLaunches(() {
        final BuildContext? ctx = router.routerDelegate.navigatorKey.currentContext;
        if (ctx != null) {
          showQuickEntrySheet(ctx);
        }
      }),
    );
    final AppLocale locale = ref.watch(appLocaleProvider);
    final AppStrings strings = AppStrings.of(locale);

    ref.listen<AsyncValue<AuthUserSnapshot?>>(authStateProvider, (
      AsyncValue<AuthUserSnapshot?>? prev,
      AsyncValue<AuthUserSnapshot?> next,
    ) {
      if (next.value != null) {
        final String vapidKey =
            ref.read(appControlStateProvider).value?.config.webPushVapidKey ??
                '';
        unawaited(
          ref.read(pushNotificationServiceProvider).syncPushTokenIfPermitted(
                ref.read(appControlRepositoryProvider),
                vapidKey: vapidKey,
                onNotificationReceived: () {
                  ref.invalidate(myNotificationsProvider);
                  ref.invalidate(appControlStateProvider);
                },
              ),
        );
      }
    });

    // ধার-দেনা due dates → phone reminders (Android), refreshed on every change.
    ref.listen<AsyncValue<DuesSummary>>(duesProvider, (
      AsyncValue<DuesSummary>? prev,
      AsyncValue<DuesSummary> next,
    ) {
      final DuesSummary? data = next.value;
      if (data == null) {
        return;
      }
      final String symbol =
          ref.read(currentMembershipProvider).value?.family.currencySymbol ??
              '৳';
      final bool bn = strings.isBengali;
      String money(int p) =>
          PaisaFormatter.format(p, symbol: symbol, locale: locale);
      final List<({DateTime date, String title, String body})> reminders =
          <({DateTime date, String title, String body})>[
        for (final DueContact c in data.contacts)
          if (c.dueDate != null && (c.receivablePaisa > 0 || c.payablePaisa > 0))
            (
              date: c.dueDate!,
              title: bn
                  ? 'আজ ${c.name}-এর সাথে ধার-দেনার তারিখ'
                  : 'Due today with ${c.name}',
              body: c.receivablePaisa > 0
                  ? (bn
                      ? '${money(c.receivablePaisa)} ফেরত পাওয়ার কথা'
                      : '${money(c.receivablePaisa)} should come back today')
                  : (bn
                      ? '${money(c.payablePaisa)} ফেরত দেওয়ার কথা'
                      : '${money(c.payablePaisa)} should be repaid today'),
            ),
      ];
      unawaited(
        ref.read(pushNotificationServiceProvider).scheduleDueReminders(reminders),
      );
    });

    ref.listen<AsyncValue<AppControlState>>(appControlStateProvider, (
      AsyncValue<AppControlState>? prev,
      AsyncValue<AppControlState> next,
    ) {
      if (ref.read(authStateProvider).value != null && next.value != null) {
        unawaited(
          ref.read(pushNotificationServiceProvider).syncPushTokenIfPermitted(
                ref.read(appControlRepositoryProvider),
                vapidKey: next.value!.config.webPushVapidKey,
                onNotificationReceived: () {
                  ref.invalidate(myNotificationsProvider);
                  ref.invalidate(appControlStateProvider);
                },
              ),
        );
      }
    });

    return MaterialApp.router(
      debugShowCheckedModeBanner: false,
      title: strings.appTitle,
      theme: AppTheme.lightTheme(),
      routerConfig: router,
      builder: (BuildContext context, Widget? child) =>
          AppLockGate(
            child: OfflineSyncGate(
              child: RemoteControlGate(child: child ?? const SizedBox.shrink()),
            ),
          ),
    );
  }
}
