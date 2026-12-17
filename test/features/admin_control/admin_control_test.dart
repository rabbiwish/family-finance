import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:family_finance/core/cache/local_cache_service.dart';
import 'package:family_finance/core/supabase/supabase_client_provider.dart';
import 'package:family_finance/core/theme/app_theme.dart';
import 'package:family_finance/features/admin_control/app_control_models.dart';
import 'package:family_finance/features/admin_control/app_control_repository.dart';
import 'package:family_finance/features/admin_control/remote_control_gate.dart';
import 'package:family_finance/features/admin_control/super_admin_screen.dart';
import 'package:family_finance/features/auth/auth_repository.dart';
import 'package:family_finance/features/notifications/notifications_screen.dart';

class _TestAuthRepository implements AuthRepository {
  _TestAuthRepository(this._user);
  final AuthUserSnapshot? _user;

  @override
  Stream<AuthUserSnapshot?> authStateChanges() =>
      Stream<AuthUserSnapshot?>.value(_user);

  @override
  AuthUserSnapshot? get currentUser => _user;

  @override
  Future<void> signInWithEmail(String email, String password) async {}

  @override
  Future<void> signInWithGoogle() async {}

  @override
  Future<void> signOut() async {}

  @override
  Future<void> signUpWithEmail(
    String email,
    String password, {
    String? displayName,
  }) async {}
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('AppRemoteConfig & AppControlState models', () {
    test('parses feature flags, maintenance, and force update accurately', () {
      final AppRemoteConfig cfg = AppRemoteConfig.fromJson(<String, dynamic>{
        'maintenance_mode': true,
        'maintenance_title_en': 'Upgrading',
        'maintenance_title_bn': 'আপগ্রেড চলছে',
        'min_supported_build': 999,
        'latest_version_name': '2.0.0',
        'latest_build_number': 1000,
        'announcement_enabled': true,
        'announcement_type': 'WARNING',
        'feature_flags': <String, dynamic>{
          'investments': false,
          'loans': true,
        },
      });

      expect(cfg.maintenanceMode, isTrue);
      expect(cfg.announcementEnabled, isTrue);
      expect(cfg.announcementType, AnnouncementType.warning);
      expect(cfg.isFeatureEnabled('investments'), isFalse);
      expect(cfg.isFeatureEnabled('loans'), isTrue);
      expect(cfg.hasForceUpdate, isTrue);
      expect(cfg.hasSoftUpdate, isFalse);
    });
  });

  group('RemoteControlGate', () {
    Future<Widget> wrapWithRepo(
      InMemoryAppControlRepository repo,
      Widget child,
    ) async {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      return ProviderScope(
        overrides: [
          localCacheServiceProvider.overrideWithValue(LocalCacheService(prefs)),
          authRepositoryProvider.overrideWithValue(
            _TestAuthRepository(
              const AuthUserSnapshot(
                id: 'u-1',
                email: 'user@example.com',
                displayName: 'Test User',
              ),
            ),
          ),
          appControlRepositoryProvider.overrideWithValue(repo),
        ],
        child: MaterialApp(
          theme: AppTheme.lightTheme(),
          home: RemoteControlGate(child: child),
        ),
      );
    }

    testWidgets('blocks non-admin when maintenance mode is enabled', (
      WidgetTester tester,
    ) async {
      final InMemoryAppControlRepository repo = InMemoryAppControlRepository(
        isAdmin: false,
        initialConfig: AppRemoteConfig.defaults().copyWith(
          maintenanceMode: true,
          maintenanceTitleEn: 'Planned Downtime',
        ),
      );
      await tester.pumpWidget(
        await wrapWithRepo(repo, const Scaffold(body: Text('INNER_APP'))),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('maintenance_gate_screen')), findsOneWidget);
      expect(find.text('Planned Downtime'), findsOneWidget);
      expect(find.text('INNER_APP'), findsNothing);
    });

    testWidgets('allows Super Admin through maintenance mode with bypass strip', (
      WidgetTester tester,
    ) async {
      final InMemoryAppControlRepository repo = InMemoryAppControlRepository(
        isAdmin: true,
        initialConfig: AppRemoteConfig.defaults().copyWith(
          maintenanceMode: true,
        ),
      );
      await tester.pumpWidget(
        await wrapWithRepo(repo, const Scaffold(body: Text('ADMIN_INNER'))),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('maintenance_admin_bypass_banner')),
        findsOneWidget,
      );
      expect(find.text('ADMIN_INNER'), findsOneWidget);
      expect(find.byKey(const Key('maintenance_gate_screen')), findsNothing);
    });

    testWidgets('blocks suspended non-admin user with reason', (
      WidgetTester tester,
    ) async {
      final InMemoryAppControlRepository repo = InMemoryAppControlRepository(
        isAdmin: false,
        initialAccess: const UserAccessControl(
          isSuspended: true,
          suspendReason: 'Policy review in progress',
          planTier: UserPlanTier.free,
        ),
      );
      await tester.pumpWidget(
        await wrapWithRepo(repo, const Scaffold(body: Text('INNER_APP'))),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('suspended_gate_screen')), findsOneWidget);
      expect(find.text('Policy review in progress'), findsOneWidget);
      expect(find.text('INNER_APP'), findsNothing);
    });

    testWidgets('blocks non-admin below minSupportedBuild with update gate', (
      WidgetTester tester,
    ) async {
      final InMemoryAppControlRepository repo = InMemoryAppControlRepository(
        isAdmin: false,
        initialConfig: AppRemoteConfig.defaults().copyWith(
          minSupportedBuild: kAppBuildNumber + 5,
          latestBuildNumber: kAppBuildNumber + 5,
          latestVersionName: '9.9.9',
        ),
      );
      await tester.pumpWidget(
        await wrapWithRepo(repo, const Scaffold(body: Text('INNER_APP'))),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('force_update_gate_screen')), findsOneWidget);
      expect(find.text('Update Now (v9.9.9)'), findsOneWidget);
    });
  });

  group('NotificationsScreen & SuperAdminScreen', () {
    testWidgets('NotificationsScreen lists items and marks all read', (
      WidgetTester tester,
    ) async {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      final InMemoryAppControlRepository repo = InMemoryAppControlRepository(
        isAdmin: false,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            localCacheServiceProvider.overrideWithValue(
              LocalCacheService(prefs),
            ),
            authRepositoryProvider.overrideWithValue(
              _TestAuthRepository(
                const AuthUserSnapshot(
                  id: 'u-1',
                  email: 'user@example.com',
                ),
              ),
            ),
            appControlRepositoryProvider.overrideWithValue(repo),
          ],
          child: MaterialApp(
            theme: AppTheme.lightTheme(),
            home: const NotificationsScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.text('Welcome to Family Finance v1.0.2'),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('notifications_mark_all_read')),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const Key('notifications_mark_all_read')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('notifications_mark_all_read')), findsNothing);
    });

    testWidgets(
      'SuperAdminScreen sends push, saves config, and updates user access at 360px',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(360, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final SharedPreferences prefs = await SharedPreferences.getInstance();
        final InMemoryAppControlRepository repo = InMemoryAppControlRepository(
          isAdmin: true,
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              localCacheServiceProvider.overrideWithValue(
                LocalCacheService(prefs),
              ),
              authRepositoryProvider.overrideWithValue(
                _TestAuthRepository(
                  const AuthUserSnapshot(
                    id: 'demo-user-head',
                    email: 'rokibul.raj@gmail.com',
                  ),
                ),
              ),
              appControlRepositoryProvider.overrideWithValue(repo),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme(),
              home: const SuperAdminScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // 1. Push Tab
        await tester.enterText(
          find.byKey(const Key('admin_push_title_field')),
          'Eid Bonus Update',
        );
        await tester.enterText(
          find.byKey(const Key('admin_push_body_field')),
          'Remember to log your Eid budget.',
        );
        await tester.tap(find.byKey(const Key('admin_send_push_button')));
        await tester.pumpAndSettle();

        expect(find.text('Eid Bonus Update'), findsOneWidget);
        await tester.pump(const Duration(seconds: 5));
        await tester.pumpAndSettle();

        // 2. Control Tab
        await tester.tap(find.byKey(const Key('admin_tab_control')));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('admin_maintenance_switch')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('admin_save_config_button')));
        await tester.pumpAndSettle();

        final AppControlState updated = await repo.fetchControlState();
        expect(updated.config.maintenanceMode, isTrue);

        // 3. Users Tab
        await tester.tap(find.byKey(const Key('admin_tab_users')));
        await tester.pumpAndSettle();

        expect(find.text('afsana.yeasmin07@gmail.com'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
