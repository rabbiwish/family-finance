import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/firebase/firebase_options.dart';
import '../../core/supabase/supabase_client_provider.dart';
import '../admin_control/app_control_repository.dart';

const String kAndroidPushChannelId = 'family_finance_alerts';
const int kDailyReminderNotificationId = 9001;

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
    FirebaseMessaging.onMessage.listen((RemoteMessage message) async {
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

  /// Syncs FCM token silently when permission is already granted (or on Android
  /// after requesting standard notification access).
  Future<bool> syncPushTokenIfPermitted(
    AppControlRepository repo, {
    String vapidKey = '',
    VoidCallback? onNotificationReceived,
  }) async {
    if (Firebase.apps.isEmpty) {
      return false;
    }
    try {
      await _ensureLocalNotificationsReady();
      _listenForegroundMessages(onNotificationReceived);

      final FirebaseMessaging messaging = FirebaseMessaging.instance;
      final NotificationSettings settings =
          await messaging.getNotificationSettings();

      if (settings.authorizationStatus == AuthorizationStatus.denied) {
        return false;
      }

      if (kIsWeb &&
          settings.authorizationStatus != AuthorizationStatus.authorized &&
          settings.authorizationStatus != AuthorizationStatus.provisional) {
        // iOS Safari & modern browsers require an explicit user tap before prompting.
        return false;
      }

      if (!kIsWeb &&
          defaultTargetPlatform == TargetPlatform.android &&
          settings.authorizationStatus == AuthorizationStatus.notDetermined) {
        final NotificationSettings granted =
            await messaging.requestPermission();
        if (granted.authorizationStatus == AuthorizationStatus.denied) {
          return false;
        }
      }

      _attachTokenListener(repo);

      await messaging.register(
        vapidKey: kIsWeb && vapidKey.trim().isNotEmpty ? vapidKey.trim() : null,
        serviceWorkerScriptPath: kIsWeb ? './firebase-messaging-sw.js' : null,
      );
      return true;
    } catch (_) {
      return false;
    }
  }

  void _attachTokenListener(AppControlRepository repo) {
    if (_tokenRefreshSub != null || Firebase.apps.isEmpty) {
      return;
    }
    _tokenRefreshSub = FirebaseMessaging.instance.onRegistered.listen((
      String token,
    ) {
      if (token.trim().isNotEmpty) {
        unawaited(
          repo.registerPushToken(
            token: token,
            platform: currentPlatformCode,
            deviceLabel: kIsWeb ? 'Web / Safari PWA' : 'Android App',
          ),
        );
      }
    });
  }

  /// Explicit user-initiated push permission & token registration (ideal for
  /// iPhone/iPad Safari PWA or Android notification toggle in Settings).
  Future<AuthorizationStatus> requestPermissionAndRegister(
    AppControlRepository repo, {
    String vapidKey = '',
    VoidCallback? onNotificationReceived,
  }) async {
    if (Firebase.apps.isEmpty) {
      return AuthorizationStatus.notDetermined;
    }
    try {
      await _ensureLocalNotificationsReady();
      _listenForegroundMessages(onNotificationReceived);
      _attachTokenListener(repo);

      final FirebaseMessaging messaging = FirebaseMessaging.instance;
      final NotificationSettings settings = await messaging.requestPermission(
        alert: true,
        badge: true,
        sound: true,
      );
      if (settings.authorizationStatus == AuthorizationStatus.authorized ||
          settings.authorizationStatus == AuthorizationStatus.provisional) {
        await messaging.register(
          vapidKey:
              kIsWeb && vapidKey.trim().isNotEmpty ? vapidKey.trim() : null,
          serviceWorkerScriptPath:
              kIsWeb ? './firebase-messaging-sw.js' : null,
        );
      }
      return settings.authorizationStatus;
    } catch (_) {
      return AuthorizationStatus.denied;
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

  void dispose() {
    unawaited(_tokenRefreshSub?.cancel());
    _tokenRefreshSub = null;
  }
}

final Provider<PushNotificationService> pushNotificationServiceProvider =
    Provider<PushNotificationService>((Ref ref) {
  final PushNotificationService service = PushNotificationService();
  ref.onDispose(service.dispose);
  return service;
});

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
