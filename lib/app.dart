import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'core/l10n/app_strings.dart';
import 'core/supabase/supabase_client_provider.dart';
import 'core/theme/app_theme.dart';
import 'features/auth/auth_repository.dart';
import 'features/auth/login_screen.dart';
import 'features/onboarding/family_setup_screen.dart';
import 'features/onboarding/onboarding_repository.dart';
import 'features/onboarding/qr_scan_join_screen.dart';
import 'features/shell/main_shell_scaffold.dart';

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
      final AsyncValue<AuthUserSnapshot?> authState =
          ref.read(authStateProvider);
      if (authState.isLoading && !authState.hasValue) {
        return null;
      }

      final String location = state.matchedLocation;
      final AuthUserSnapshot? user = authState.value;

      if (user == null) {
        return location == '/login' ? null : '/login';
      }

      final AsyncValue<ActiveFamilyContext?> membershipState =
          ref.read(currentMembershipProvider);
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
      GoRoute(
        path: '/',
        redirect: (_, _) => '/login',
      ),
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
            const _PlaceholderSettingsScreen(),
      ),
    ],
  );
});

/// Root application widget configured with [AppTheme.lightTheme] and [routerProvider].
class FamilyFinanceApp extends ConsumerWidget {
  const FamilyFinanceApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final GoRouter router = ref.watch(routerProvider);
    final AppLocale locale = ref.watch(appLocaleProvider);
    final AppStrings strings = AppStrings.of(locale);

    return MaterialApp.router(
      debugShowCheckedModeBanner: false,
      title: strings.appTitle,
      theme: AppTheme.lightTheme(),
      routerConfig: router,
    );
  }
}

/// Temporary settings route replaced in Task 9 by `SettingsScreen`.
class _PlaceholderSettingsScreen extends ConsumerWidget {
  const _PlaceholderSettingsScreen();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AppLocale locale = ref.watch(appLocaleProvider);
    final AppStrings strings = AppStrings.of(locale);
    final ActiveFamilyContext? membership =
        ref.watch(currentMembershipProvider).value;

    return Scaffold(
      appBar: AppBar(title: Text(strings.settingsTitle)),
      body: Container(
        decoration: AppTheme.canvasBackgroundDecoration,
        child: SafeArea(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Container(
                padding: const EdgeInsets.all(24),
                decoration: AppTheme.elevatedCardDecoration(),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Text(
                      membership?.family.name ?? strings.appTitle,
                      style: Theme.of(context).textTheme.headlineMedium,
                    ),
                    const SizedBox(height: 8),
                    if (membership != null)
                      Text(
                        '${membership.member.displayName} • ${membership.member.role.dbValue}',
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                    const SizedBox(height: 20),
                    OutlinedButton.icon(
                      onPressed: () =>
                          ref.read(authRepositoryProvider).signOut(),
                      icon: const Icon(Icons.logout_rounded),
                      label: Text(strings.logout),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
