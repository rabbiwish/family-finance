import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:timezone/data/latest_all.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

import '../../core/firebase/firebase_options.dart';
import '../../core/supabase/supabase_client_provider.dart';
import '../admin_control/app_control_models.dart';
import '../admin_control/app_control_repository.dart';
import '../auth/auth_repository.dart';
import 'web_push_bridge.dart';
import 'web_push_support.dart';

const String kAndroidPushChannelId = 'family_finance_alerts';
const int kDailyReminderNotificationId = 9001;

/// Due-date reminders for ধার-দেনা use ids kDueReminderBaseId .. +kMaxDueReminders-1.
const int kDueReminderBaseId = 9100;
const int kMaxDueReminders = 60;

/// Recurring bill reminders use ids kRecurringBillReminderBaseId .. +kMaxRecurringBillReminders-1.
const int kRecurringBillReminderBaseId = 9200;
const int kMaxRecurringBillReminders = 60;

/// Warranty expiry reminders use ids kWarrantyReminderBaseId .. +kMaxWarrantyReminders-1.
const int kWarrantyReminderBaseId = 9300;
const int kMaxWarrantyReminders = 60;

@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  try {
    if (Firebase.apps.isEmpty) {
      await Firebase.initializeApp(
        options: DefaultFirebaseOptions.currentPlatform,
      );
    }
  } catch (_) {
    // Best-effort background init.
  }
}

/// Initializes Firebase Core & Messaging safely without blocking app launch
/// in tests or unsupported desktop environments.
Future<void> initializeFirebaseSafely() async {
  if (!kIsWeb &&
      defaultTargetPlatform != TargetPlatform.android &&
      defaultTargetPlatform != TargetPlatform.iOS) {
    return;
  }
  try {
    if (Firebase.apps.isEmpty) {
      await Firebase.initializeApp(
        options: DefaultFirebaseOptions.currentPlatform,
      );
    }
    if (!kIsWeb) {
      FirebaseMessaging.onBackgroundMessage(
        firebaseMessagingBackgroundHandler,
      );
    }
  } catch (_) {
    // Allow app boot even when Firebase fails to initialize (e.g., offline web).
  }
}

/// Whether pushes reach this device, as shown in Settings.
enum PushState {
  /// Allowed, and the server has this device.
  on,

  /// Not asked yet, or the question was closed without an answer.
  off,

  /// Refused; only the browser's or phone's own settings can undo that.
  blocked,

  /// iPhone browser tab: the app has to be on the Home Screen first.
  needsHomeScreen,
  unsupported,

  /// Web only: the server has no Web Push key.
  notSetUp,

  /// Allowed, but this device could not be registered (offline, server error).
  failed,
}

/// Coordinates FCM token registration, foreground local banners, and daily
/// Android expense-entry reminders.
class PushNotificationService {
  PushNotificationService();

  static final FlutterLocalNotificationsPlugin _localNotifications =
      FlutterLocalNotificationsPlugin();

  static const AndroidNotificationChannel _androidChannel =
      AndroidNotificationChannel(
        kAndroidPushChannelId,
        'Family Finance Alerts',
        description:
            'Push announcements, updates, and daily expense reminders.',
        importance: Importance.high,
      );

  bool _localInitDone = false;
  bool _foregroundListening = false;
  StreamSubscription<String>? _tokenRefreshSub;
  String? _lastSavedToken;
  final StreamController<String> _arrivals =
      StreamController<String>.broadcast();

  String get currentPlatformCode {
    if (kIsWeb) {
      return 'web';
    }
    if (defaultTargetPlatform == TargetPlatform.iOS) {
      return 'ios';
    }
    return 'android';
  }

  Future<void> _ensureLocalNotificationsReady() async {
    if (_localInitDone || kIsWeb) {
      return;
    }
    if (defaultTargetPlatform != TargetPlatform.android &&
        defaultTargetPlatform != TargetPlatform.iOS) {
      return;
    }
    try {
      const InitializationSettings initSettings = InitializationSettings(
        android: AndroidInitializationSettings('@mipmap/ic_launcher'),
        iOS: DarwinInitializationSettings(),
      );
      await _localNotifications.initialize(settings: initSettings);

      if (defaultTargetPlatform == TargetPlatform.android) {
        final AndroidFlutterLocalNotificationsPlugin? androidPlugin =
            _localNotifications.resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin
            >();
        await androidPlugin?.createNotificationChannel(_androidChannel);
      }
      _localInitDone = true;
    } catch (_) {
      // Ignore in test bindings without native channels.
    }
  }

  void _listenForegroundMessages(VoidCallback? onNotificationReceived) {
    if (_foregroundListening || Firebase.apps.isEmpty) {
      return;
    }
    _foregroundListening = true;
    if (kIsWeb) {
      // Our own worker shows the notification and tells the open app.
      listenToPushWorker(
        onPush: (String category) {
          _arrivals.add(category);
          onNotificationReceived?.call();
        },
        onOpen: () => unawaited(_openPendingWebRoute()),
      );
      return;
    }
    FirebaseMessaging.onMessage.listen((RemoteMessage message) async {
      _arrivals.add('${message.data['category'] ?? ''}');
      onNotificationReceived?.call();
      final RemoteNotification? notif = message.notification;
      final String title =
          notif?.title ?? (message.data['title'] as String?) ?? 'Family Finance';
      final String body =
          notif?.body ?? (message.data['body'] as String?) ?? '';
      if (body.isEmpty && notif == null) {
        return;
      }
      if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
        await _ensureLocalNotificationsReady();
        try {
          await _localNotifications.show(
            id: message.hashCode & 0x7FFFFFFF,
            title: title,
            body: body,
            notificationDetails: const NotificationDetails(
              android: AndroidNotificationDetails(
                kAndroidPushChannelId,
                'Family Finance Alerts',
                channelDescription:
                    'Push announcements, updates, and daily expense reminders.',
                importance: Importance.high,
                priority: Priority.high,
              ),
            ),
          );
        } catch (_) {
          // Ignore UI channel failures.
        }
      }
    });
  }

  /// Registers this device silently when notifications are already allowed
  /// (on Android it asks once) and returns the real state.
  Future<PushState> syncPushTokenIfPermitted(
    AppControlRepository repo, {
    String vapidKey = '',
    VoidCallback? onNotificationReceived,
  }) async {
    final PushState? blocker = _webBlocker(vapidKey);
    if (blocker != null) {
      return blocker;
    }
    if (Firebase.apps.isEmpty) {
      return PushState.failed;
    }
    try {
      await _ensureLocalNotificationsReady();
      _listenForegroundMessages(onNotificationReceived);

      final FirebaseMessaging messaging = FirebaseMessaging.instance;
      AuthorizationStatus status =
          (await messaging.getNotificationSettings()).authorizationStatus;
      // Browsers only allow the question right after a tap.
      if (!kIsWeb && status == AuthorizationStatus.notDetermined) {
        status = (await messaging.requestPermission()).authorizationStatus;
      }
      return await _registerIfAllowed(repo, status, vapidKey);
    } catch (e) {
      debugPrint('Push token sync failed: $e');
      return PushState.failed;
    }
  }

  PushState? _webBlocker(String vapidKey) {
    return switch (webPushSupport()) {
      WebPushSupport.notWeb => null,
      WebPushSupport.needsHomeScreen => PushState.needsHomeScreen,
      WebPushSupport.unsupported => PushState.unsupported,
      WebPushSupport.ready =>
        vapidKey.trim().isEmpty ? PushState.notSetUp : null,
    };
  }

  Future<PushState> _registerIfAllowed(
    AppControlRepository repo,
    AuthorizationStatus status,
    String vapidKey,
  ) async {
    return switch (status) {
      AuthorizationStatus.denied => PushState.blocked,
      AuthorizationStatus.notDetermined => PushState.off,
      _ => await _registerCurrentToken(repo, vapidKey)
          ? PushState.on
          : PushState.failed,
    };
  }

  /// Gets this device's FCM registration token and stores it in Supabase
  /// (`register_push_token`), then keeps it updated when Firebase rotates it.
  ///
  /// Uses `getToken()`/`onTokenRefresh` on purpose: the newer
  /// `register()`/`onRegistered` API hands out a Firebase Installation ID for
  /// "direct send", which the `send-push-notification` Edge Function (FCM HTTP
  /// v1 `message.token`) cannot deliver to.
  Future<bool> _registerCurrentToken(
    AppControlRepository repo,
    String vapidKey,
  ) async {
    final FirebaseMessaging messaging = FirebaseMessaging.instance;
    // ignore: deprecated_member_use
    final String? token = await messaging.getToken(
      vapidKey: kIsWeb ? vapidKey.trim() : null,
      serviceWorkerScriptPath: kIsWeb ? 'firebase-messaging-sw.js' : null,
    );
    if (token == null || token.trim().isEmpty) {
      return false;
    }
    await _saveToken(repo, token);
    // ignore: deprecated_member_use
    _tokenRefreshSub ??= messaging.onTokenRefresh.listen(
      (String fresh) => unawaited(_saveToken(repo, fresh)),
    );
    return true;
  }

  Future<void> _saveToken(AppControlRepository repo, String token) async {
    if (token.trim().isEmpty || token == _lastSavedToken) {
      return;
    }
    await repo.registerPushToken(
      token: token,
      platform: currentPlatformCode,
      deviceLabel: kIsWeb ? webDeviceLabel() : 'Android App',
    );
    _lastSavedToken = token;
  }

  /// Asks for permission after a tap and registers this device.
  Future<PushState> turnOn(
    AppControlRepository repo, {
    String vapidKey = '',
    VoidCallback? onNotificationReceived,
  }) async {
    final PushState? blocker = _webBlocker(vapidKey);
    if (blocker != null) {
      return blocker;
    }
    if (Firebase.apps.isEmpty) {
      return PushState.failed;
    }
    try {
      // First, before anything is awaited: iPhone only accepts the question
      // while the tap is being handled.
      final Future<NotificationSettings> answer =
          FirebaseMessaging.instance.requestPermission();
      _listenForegroundMessages(onNotificationReceived);
      final AuthorizationStatus status = (await answer).authorizationStatus;
      await _ensureLocalNotificationsReady();
      return await _registerIfAllowed(repo, status, vapidKey);
    } catch (e) {
      debugPrint('Turning push on failed: $e');
      return PushState.failed;
    }
  }

  /// Asks the server for a real notification to this device and waits until it
  /// arrives. False when it has not arrived in time.
  Future<bool> sendTest(
    AppControlRepository repo, {
    Duration timeout = const Duration(seconds: 25),
  }) async {
    final String? token = _lastSavedToken;
    if (token == null) {
      return false;
    }
    final Future<bool> arrived = _arrivals.stream
        .where((String category) => category == 'TEST')
        .first
        .then((_) => true)
        .timeout(timeout, onTimeout: () => false);
    await repo.sendTestPush(token);
    return arrived;
  }

  /// Takes this device off the server before sign-out, so it stops getting the
  /// family's notifications. Never holds up the sign-out itself.
  Future<void> forgetThisDevice(AppControlRepository repo) async {
    final String? token = _lastSavedToken;
    _lastSavedToken = null;
    if (token == null) {
      return;
    }
    try {
      await repo
          .unregisterPushToken(token)
          .timeout(const Duration(seconds: 4));
    } catch (e) {
      debugPrint('Push token removal failed: $e');
    }
  }

  /// Schedules or cancels the recurring daily reminder on Android.
  Future<void> setDailyReminderEnabled({
    required bool enabled,
    required bool isBengali,
  }) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      return;
    }
    await _ensureLocalNotificationsReady();
    try {
      if (!enabled) {
        await _localNotifications.cancel(id: kDailyReminderNotificationId);
        return;
      }
      await _localNotifications.periodicallyShow(
        id: kDailyReminderNotificationId,
        repeatInterval: RepeatInterval.daily,
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        title: isBengali
            ? 'আজকের আয়-ব্যয় লিখেছেন কি?'
            : 'Did you log today\'s finances?',
        body: isBengali
            ? 'দৈনিক খরচ ও নগদ ব্যালেন্স মিলিয়ে নিলে মাসিক হিসাব একদম নির্ভুল থাকে।'
            : 'Take 10 seconds to record today\'s expenses and keep your ledger balanced.',
        notificationDetails: const NotificationDetails(
          android: AndroidNotificationDetails(
            kAndroidPushChannelId,
            'Family Finance Alerts',
            channelDescription:
                'Push announcements, updates, and daily expense reminders.',
            importance: Importance.defaultImportance,
            priority: Priority.defaultPriority,
          ),
        ),
      );
    } catch (_) {
      // Ignore if notification permission has not been granted yet.
    }
  }

  void Function(String route)? _openRoute;

  Future<void> _openPendingWebRoute() async {
    final String? route = await takePendingPushRoute();
    if (route != null && route.startsWith('/')) {
      _openRoute?.call(route);
    }
  }

  /// Opens a notification's `action_route` (e.g. `/reports?month=2026-11`)
  /// when the user taps a push while the app is in the background or closed.
  Future<void> listenForOpenedNotifications(
    void Function(String route) open,
  ) async {
    if (_openRoute != null || Firebase.apps.isEmpty) {
      return;
    }
    _openRoute = open;
    if (kIsWeb) {
      await _openPendingWebRoute();
      return;
    }
    void handle(RemoteMessage m) {
      final String route = ((m.data['action_route'] as String?) ?? '').trim();
      if (route.startsWith('/')) {
        open(route);
      }
    }

    try {
      FirebaseMessaging.onMessageOpenedApp.listen(handle);
      final RemoteMessage? initial =
          await FirebaseMessaging.instance.getInitialMessage();
      if (initial != null) {
        handle(initial);
      }
    } catch (e) {
      debugPrint('Opened-notification listener failed: $e');
    }
  }

  bool _tzReady = false;

  /// Replaces every scheduled ধার-দেনা reminder with [reminders] (Android).
  /// Each fires at 9:00 on its date; past dates are skipped because the Home
  /// to-do card already shows overdue dues.
  Future<void> scheduleDueReminders(
    List<({DateTime date, String title, String body})> reminders,
  ) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      return;
    }
    await _ensureLocalNotificationsReady();
    try {
      if (!_tzReady) {
        tz_data.initializeTimeZones();
        _tzReady = true;
      }
      for (int i = 0; i < kMaxDueReminders; i++) {
        await _localNotifications.cancel(id: kDueReminderBaseId + i);
      }
      final DateTime now = DateTime.now();
      int slot = 0;
      for (final ({DateTime date, String title, String body}) r in reminders) {
        if (slot >= kMaxDueReminders) {
          break;
        }
        final DateTime at = DateTime(r.date.year, r.date.month, r.date.day, 9);
        if (!at.isAfter(now)) {
          continue;
        }
        await _localNotifications.zonedSchedule(
          id: kDueReminderBaseId + slot,
          title: r.title,
          body: r.body,
          scheduledDate: tz.TZDateTime.from(at, tz.UTC),
          androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
          notificationDetails: const NotificationDetails(
            android: AndroidNotificationDetails(
              kAndroidPushChannelId,
              'Family Finance Alerts',
              channelDescription:
                  'Push announcements, updates, and daily expense reminders.',
              importance: Importance.high,
              priority: Priority.high,
            ),
          ),
        );
        slot++;
      }
    } catch (e) {
      debugPrint('Due reminder scheduling failed: $e');
    }
  }

  /// Replaces every scheduled recurring-bill reminder with [reminders] (Android).
  /// Each fires at 9:00 AM on its scheduled date; past dates are skipped.
  Future<void> scheduleRecurringBillReminders(
    List<({DateTime date, String title, String body})> reminders,
  ) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      return;
    }
    await _ensureLocalNotificationsReady();
    try {
      if (!_tzReady) {
        tz_data.initializeTimeZones();
        _tzReady = true;
      }
      for (int i = 0; i < kMaxRecurringBillReminders; i++) {
        await _localNotifications.cancel(id: kRecurringBillReminderBaseId + i);
      }
      final DateTime now = DateTime.now();
      int slot = 0;
      for (final ({DateTime date, String title, String body}) r in reminders) {
        if (slot >= kMaxRecurringBillReminders) {
          break;
        }
        final DateTime at = DateTime(r.date.year, r.date.month, r.date.day, 9);
        if (!at.isAfter(now)) {
          continue;
        }
        await _localNotifications.zonedSchedule(
          id: kRecurringBillReminderBaseId + slot,
          title: r.title,
          body: r.body,
          scheduledDate: tz.TZDateTime.from(at, tz.UTC),
          androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
          notificationDetails: const NotificationDetails(
            android: AndroidNotificationDetails(
              kAndroidPushChannelId,
              'Family Finance Alerts',
              channelDescription:
                  'Push announcements, updates, and daily expense reminders.',
              importance: Importance.high,
              priority: Priority.high,
            ),
          ),
        );
        slot++;
      }
    } catch (e) {
      debugPrint('Recurring bill reminder scheduling failed: $e');
    }
  }

  /// Replaces every scheduled warranty expiry reminder with [reminders] (Android).
  Future<void> scheduleWarrantyReminders(
    List<({DateTime date, String title, String body})> reminders,
  ) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      return;
    }
    await _ensureLocalNotificationsReady();
    try {
      if (!_tzReady) {
        tz_data.initializeTimeZones();
        _tzReady = true;
      }
      for (int i = 0; i < kMaxWarrantyReminders; i++) {
        await _localNotifications.cancel(id: kWarrantyReminderBaseId + i);
      }
      final DateTime now = DateTime.now();
      int slot = 0;
      for (final ({DateTime date, String title, String body}) r in reminders) {
        if (slot >= kMaxWarrantyReminders) {
          break;
        }
        final DateTime at = DateTime(r.date.year, r.date.month, r.date.day, 9);
        if (!at.isAfter(now)) {
          continue;
        }
        await _localNotifications.zonedSchedule(
          id: kWarrantyReminderBaseId + slot,
          title: r.title,
          body: r.body,
          scheduledDate: tz.TZDateTime.from(at, tz.UTC),
          androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
          notificationDetails: const NotificationDetails(
            android: AndroidNotificationDetails(
              kAndroidPushChannelId,
              'Family Finance Alerts',
              channelDescription:
                  'Push announcements, updates, and daily expense reminders.',
              importance: Importance.high,
              priority: Priority.high,
            ),
          ),
        );
        slot++;
      }
    } catch (e) {
      debugPrint('Warranty reminder scheduling failed: $e');
    }
  }

  void dispose() {
    unawaited(_tokenRefreshSub?.cancel());
    _tokenRefreshSub = null;
    unawaited(_arrivals.close());
  }
}

final Provider<PushNotificationService> pushNotificationServiceProvider =
    Provider<PushNotificationService>((Ref ref) {
  final PushNotificationService service = PushNotificationService();
  ref.onDispose(service.dispose);
  return service;
});

/// Keeps this device registered while someone is signed in, and tells Settings
/// and Home whether notifications really work here.
class PushStateNotifier extends AsyncNotifier<PushState> {
  void _refreshBell() {
    ref.invalidate(myNotificationsProvider);
    ref.invalidate(appControlStateProvider);
  }

  String _vapidKey() =>
      ref.read(appControlStateProvider).value?.config.webPushVapidKey ?? '';

  @override
  Future<PushState> build() async {
    final String? userId = ref.watch(
      authStateProvider.select((AsyncValue<AuthUserSnapshot?> s) => s.value?.id),
    );
    final bool ready = ref.watch(
      appControlStateProvider.select((AsyncValue<Object?> s) => s.hasValue),
    );
    ref.watch(
      appControlStateProvider.select(
        (AsyncValue<AppControlState> s) => s.value?.config.webPushVapidKey,
      ),
    );
    if (userId == null || !ready) {
      return PushState.off;
    }
    return ref.read(pushNotificationServiceProvider).syncPushTokenIfPermitted(
          ref.read(appControlRepositoryProvider),
          vapidKey: _vapidKey(),
          onNotificationReceived: _refreshBell,
        );
  }

  /// Call straight from a tap.
  Future<PushState> turnOn() async {
    final PushState result =
        await ref.read(pushNotificationServiceProvider).turnOn(
              ref.read(appControlRepositoryProvider),
              vapidKey: _vapidKey(),
              onNotificationReceived: _refreshBell,
            );
    state = AsyncData<PushState>(result);
    return result;
  }
}

final AsyncNotifierProvider<PushStateNotifier, PushState> pushStateProvider =
    AsyncNotifierProvider<PushStateNotifier, PushState>(PushStateNotifier.new);

/// Manages the local daily reminder switch persisted in [LocalCacheService].
class DailyReminderNotifier extends Notifier<bool> {
  @override
  bool build() {
    return ref.watch(localCacheServiceProvider).getDailyReminderEnabled();
  }

  Future<void> setEnabled(bool enabled, {required bool isBengali}) async {
    state = enabled;
    await ref.read(localCacheServiceProvider).setDailyReminderEnabled(enabled);
    await ref
        .read(pushNotificationServiceProvider)
        .setDailyReminderEnabled(enabled: enabled, isBengali: isBengali);
  }
}

final NotifierProvider<DailyReminderNotifier, bool>
dailyReminderEnabledProvider =
    NotifierProvider<DailyReminderNotifier, bool>(DailyReminderNotifier.new);
