import 'package:family_finance/core/cache/local_cache_service.dart';
import 'package:family_finance/core/supabase/supabase_client_provider.dart';
import 'package:family_finance/core/theme/app_theme.dart';
import 'package:family_finance/features/app_lock/app_lock.dart';
import 'package:family_finance/features/auth/auth_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _NoBiometric extends BiometricAuth {
  const _NoBiometric();

  @override
  Future<bool> isAvailable() async => false;

  @override
  Future<bool> authenticate(String reason) async => false;
}

void main() {
  test('PIN is stored as a salted hash and checked', () {
    final String salt = 'abc';
    final AppLockConfig c = AppLockConfig(
      enabled: true,
      salt: salt,
      pinHash: hashAppLockPin('4321', salt),
    );
    expect(c.pinHash, isNot(contains('4321')));
    expect(c.checkPin('4321'), isTrue);
    expect(c.checkPin('1234'), isFalse);
    expect(hashAppLockPin('4321', 'other'), isNot(c.pinHash));
    expect(AppLockConfig.fromJson(c.toJson()).checkPin('4321'), isTrue);
  });

  Future<ProviderContainer> pumpLocked(WidgetTester tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{'app_locale': 'bn'});
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    final LocalCacheService cache = LocalCacheService(prefs);
    final ProviderContainer container = ProviderContainer(
      overrides: [
        localCacheServiceProvider.overrideWithValue(cache),
        biometricAuthProvider.overrideWithValue(const _NoBiometric()),
        authStateProvider.overrideWith(
          (Ref ref) => Stream<AuthUserSnapshot?>.value(
            const AuthUserSnapshot(id: 'u1', email: 'a@b.c', displayName: 'A'),
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
    await container.read(appLockConfigProvider.notifier).enableWithPin('2468');
    container.read(appLockedProvider.notifier).lock();
    tester.view.physicalSize = const Size(360, 760);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.lightTheme(),
          home: const AppLockGate(
            child: Scaffold(body: Center(child: Text('SECRET HOME'))),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return container;
  }

  testWidgets('lock screen covers the app and the right PIN unlocks it',
      (WidgetTester tester) async {
    final ProviderContainer container = await pumpLocked(tester);
    expect(find.byKey(const Key('app_lock_screen')), findsOneWidget);

    for (final String d in <String>['1', '1', '1', '1', '1', '1']) {
      await tester.tap(find.byKey(Key('app_lock_key_$d')));
      await tester.pump();
    }
    expect(find.text('ভুল PIN'), findsOneWidget);
    expect(container.read(appLockedProvider), isTrue);

    for (final String d in <String>['2', '4', '6', '8']) {
      await tester.tap(find.byKey(Key('app_lock_key_$d')));
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(container.read(appLockedProvider), isFalse);
    expect(find.byKey(const Key('app_lock_screen')), findsNothing);
    expect(find.text('SECRET HOME'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('five wrong PINs block entry for a while',
      (WidgetTester tester) async {
    final ProviderContainer container = await pumpLocked(tester);
    for (int attempt = 0; attempt < 5; attempt++) {
      for (int i = 0; i < 6; i++) {
        await tester.tap(find.byKey(const Key('app_lock_key_9')));
        await tester.pump();
      }
    }
    expect(find.textContaining('সেকেন্ড পর আবার চেষ্টা করুন'), findsOneWidget);
    for (final String d in <String>['2', '4', '6', '8']) {
      await tester.tap(find.byKey(Key('app_lock_key_$d')));
      await tester.pump();
    }
    expect(container.read(appLockedProvider), isTrue);
    await tester.pump(const Duration(seconds: 31));
  });
}
