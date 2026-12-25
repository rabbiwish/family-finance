import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:family_finance/core/cache/local_cache_service.dart';
import 'package:family_finance/core/supabase/supabase_client_provider.dart';
import 'package:family_finance/features/admin_control/app_control_repository.dart';
import 'package:family_finance/features/auth/auth_repository.dart';
import 'package:family_finance/features/notifications/push_notification_service.dart';
import 'package:family_finance/features/notifications/push_status_widgets.dart';
import 'package:family_finance/features/notifications/web_push_support.dart';

class _FakePush extends PushNotificationService {
  _FakePush({required this.atStart, this.afterTap = PushState.on});

  final PushState atStart;
  final PushState afterTap;
  bool arrives = true;
  int turnOnCalls = 0;

  @override
  Future<PushState> syncPushTokenIfPermitted(
    AppControlRepository repo, {
    String vapidKey = '',
    VoidCallback? onNotificationReceived,
  }) async => atStart;

  @override
  Future<PushState> turnOn(
    AppControlRepository repo, {
    String vapidKey = '',
    VoidCallback? onNotificationReceived,
  }) async {
    turnOnCalls++;
    return afterTap;
  }

  @override
  Future<bool> sendTest(
    AppControlRepository repo, {
    Duration timeout = const Duration(seconds: 25),
  }) async => arrives;
}

Future<void> _pump(
  WidgetTester tester,
  _FakePush push,
  Widget child, {
  WebPushSupport support = WebPushSupport.ready,
}) async {
  final SharedPreferences prefs = await SharedPreferences.getInstance();
  await tester.pumpWidget(
    ProviderScope(
      key: UniqueKey(),
      overrides: [
        localCacheServiceProvider.overrideWithValue(LocalCacheService(prefs)),
        authStateProvider.overrideWith(
          (Ref ref) => Stream<AuthUserSnapshot?>.value(
            const AuthUserSnapshot(id: 'u-1'),
          ),
        ),
        appControlRepositoryProvider.overrideWithValue(
          InMemoryAppControlRepository(isAdmin: false),
        ),
        pushNotificationServiceProvider.overrideWithValue(push),
        webPushSupportProvider.overrideWithValue(support),
      ],
      child: MaterialApp(home: Scaffold(body: child)),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'app_locale': 'bn',
    });
  });

  testWidgets('settings never says "on" when the device was not registered', (
    WidgetTester tester,
  ) async {
    final _FakePush push = _FakePush(
      atStart: PushState.off,
      afterTap: PushState.failed,
    );
    await _pump(tester, push, const PushSettingsTile());
    expect(find.text('বন্ধ আছে, চালু করতে চাপুন'), findsOneWidget);

    await tester.tap(find.byKey(const Key('settings_push_notifications_tile')));
    await tester.pumpAndSettle();
    expect(push.turnOnCalls, 1);
    expect(find.text('চালু হয়নি, আবার চাপুন'), findsOneWidget);
    expect(find.text('এই ডিভাইসে চালু আছে'), findsNothing);
  });

  testWidgets('test button reports whether the notification arrived', (
    WidgetTester tester,
  ) async {
    final _FakePush push = _FakePush(atStart: PushState.on);
    await _pump(tester, push, const PushSettingsTile());
    await tester.tap(find.byKey(const Key('settings_push_test_button')));
    await tester.pumpAndSettle();
    expect(find.textContaining('নোটিফিকেশন এসেছে'), findsOneWidget);

    push.arrives = false;
    await tester.tap(find.byKey(const Key('settings_push_test_button')));
    await tester.pumpAndSettle();
    expect(find.textContaining('এখনো আসেনি'), findsOneWidget);
  });

  testWidgets('iPhone browser tab explains the Home Screen steps', (
    WidgetTester tester,
  ) async {
    await _pump(
      tester,
      _FakePush(
        atStart: PushState.needsHomeScreen,
        afterTap: PushState.needsHomeScreen,
      ),
      const PushHomeCard(),
      support: WebPushSupport.needsHomeScreen,
    );
    await tester.tap(find.byKey(const Key('push_home_card_turn_on')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Add to Home Screen'), findsOneWidget);
  });

  testWidgets('Home card: web only, gone when on, and stays dismissed', (
    WidgetTester tester,
  ) async {
    final Finder card = find.byKey(const Key('push_home_card'));
    await _pump(
      tester,
      _FakePush(atStart: PushState.off),
      const PushHomeCard(),
      support: WebPushSupport.notWeb,
    );
    expect(card, findsNothing);
    await _pump(tester, _FakePush(atStart: PushState.on), const PushHomeCard());
    expect(card, findsNothing);
    await _pump(tester, _FakePush(atStart: PushState.off), const PushHomeCard());
    expect(card, findsOneWidget);
    await tester.tap(find.byKey(const Key('push_home_card_dismiss')));
    await tester.pumpAndSettle();
    expect(card, findsNothing);
    await _pump(tester, _FakePush(atStart: PushState.off), const PushHomeCard());
    expect(card, findsNothing);
  });
}
