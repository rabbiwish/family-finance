import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import '../../core/cache/local_cache_service.dart';
import '../../core/supabase/supabase_client_provider.dart';
import '../auth/auth_repository.dart';
import 'app_control_models.dart';

const String _cachedConfigKey = 'cached_app_remote_config';

/// Contract for Remote App Control, User Governance, and Push Notifications.
abstract class AppControlRepository {
  Future<AppControlState> fetchControlState();
  Future<void> registerPushToken({
    required String token,
    required String platform,
    String? deviceLabel,
  });
  Future<void> unregisterPushToken(String token);

  /// Sends a real notification to the caller's own device with [token].
  Future<void> sendTestPush(String token);
  Future<List<AppNotificationItem>> listMyNotifications({int limit = 50});
  Future<void> markNotificationRead({String? notificationId});
  Future<AppRemoteConfig> updateRemoteConfig(Map<String, dynamic> patch);
  Future<AdminOverviewData> getAdminOverview();
  Future<void> setUserAccess({
    required String userId,
    required bool isSuspended,
    String? suspendReason,
    required UserPlanTier planTier,
  });
  Future<PushDispatchResult> sendPushNotification({
    required String title,
    required String body,
    required NotificationCategory category,
    required NotificationTargetType targetType,
    String? targetId,
    String? actionRoute,
  });
  Future<List<AppNotificationItem>> listAdminNotifications({int limit = 50});
  Stream<void> watchControlChanges();
}

/// Supabase-backed implementation using `get_app_control_state`, admin RPCs,
/// Supabase Realtime, and the `send-push-notification` Edge Function.
class SupabaseAppControlRepository implements AppControlRepository {
  SupabaseAppControlRepository(this._client, this._cache);

  final SupabaseClient _client;
  final LocalCacheService _cache;

  @override
  Future<AppControlState> fetchControlState() async {
    try {
      final dynamic raw = await _client.rpc<dynamic>('get_app_control_state');
      final Map<String, dynamic> map = raw is Map<String, dynamic>
          ? raw
          : Map<String, dynamic>.from(raw as Map);
      final AppControlState state = AppControlState.fromJson(map);
      await _cache.saveJson(_cachedConfigKey, state.config.toJson());
      return state;
    } catch (_) {
      final Map<String, dynamic>? cached = _cache.readJson(_cachedConfigKey);
      return AppControlState.defaults(
        config: cached != null
            ? AppRemoteConfig.fromJson(cached)
            : AppRemoteConfig.defaults(),
      );
    }
  }

  @override
  Future<void> registerPushToken({
    required String token,
    required String platform,
    String? deviceLabel,
  }) async {
    await _client.rpc<void>(
      'register_push_token',
      params: <String, dynamic>{
        'p_token': token,
        'p_platform': platform,
        'p_device_label': deviceLabel,
      },
    );
  }

  @override
  Future<void> unregisterPushToken(String token) async {
    await _client.rpc<void>(
      'unregister_push_token',
      params: <String, dynamic>{'p_token': token},
    );
  }

  @override
  Future<void> sendTestPush(String token) async {
    await _client.rpc<void>(
      'send_test_push',
      params: <String, dynamic>{'p_token': token},
    );
  }

  @override
  Future<List<AppNotificationItem>> listMyNotifications({int limit = 50}) async {
    final dynamic raw = await _client.rpc<dynamic>(
      'list_my_notifications',
      params: <String, dynamic>{'p_limit': limit},
    );
    if (raw is! List) {
      return const <AppNotificationItem>[];
    }
    return raw
        .map(
          (dynamic row) => AppNotificationItem.fromJson(
            Map<String, dynamic>.from(row as Map),
          ),
        )
        .toList(growable: false);
  }

  @override
  Future<void> markNotificationRead({String? notificationId}) async {
    await _client.rpc<void>(
      'mark_notification_read',
      params: <String, dynamic>{'p_notification_id': notificationId},
    );
  }

  @override
  Future<AppRemoteConfig> updateRemoteConfig(Map<String, dynamic> patch) async {
    final dynamic raw = await _client.rpc<dynamic>(
      'admin_update_remote_config',
      params: <String, dynamic>{'p_patch': patch},
    );
    final Map<String, dynamic> map = raw is Map<String, dynamic>
        ? raw
        : Map<String, dynamic>.from(raw as Map);
    final AppRemoteConfig updated = AppRemoteConfig.fromJson(map);
    await _cache.saveJson(_cachedConfigKey, updated.toJson());
    return updated;
  }

  @override
  Future<AdminOverviewData> getAdminOverview() async {
    final dynamic raw = await _client.rpc<dynamic>('admin_get_overview');
    final Map<String, dynamic> map = raw is Map<String, dynamic>
        ? raw
        : Map<String, dynamic>.from(raw as Map);
    return AdminOverviewData.fromJson(map);
  }

  @override
  Future<void> setUserAccess({
    required String userId,
    required bool isSuspended,
    String? suspendReason,
    required UserPlanTier planTier,
  }) async {
    await _client.rpc<dynamic>(
      'admin_set_user_access',
      params: <String, dynamic>{
        'p_user_id': userId,
        'p_is_suspended': isSuspended,
        'p_suspend_reason': suspendReason,
        'p_plan_tier': planTier.value,
      },
    );
  }

  @override
  Future<PushDispatchResult> sendPushNotification({
    required String title,
    required String body,
    required NotificationCategory category,
    required NotificationTargetType targetType,
    String? targetId,
    String? actionRoute,
  }) async {
    try {
      final FunctionResponse resp = await _client.functions.invoke(
        'send-push-notification',
        body: <String, dynamic>{
          'title': title,
          'body': body,
          'category': category.value,
          'target_type': targetType.value,
          if (targetId != null && targetId.isNotEmpty) 'target_id': targetId,
          if (actionRoute != null && actionRoute.isNotEmpty)
            'action_route': actionRoute,
        },
      );
      if (resp.data is Map) {
        final Map<String, dynamic> data = Map<String, dynamic>.from(
          resp.data as Map,
        );
        return PushDispatchResult(
          notificationId: data['notification_id']?.toString() ?? '',
          targetedTokens: (data['targeted_tokens'] as num?)?.toInt() ?? 0,
          sentCount: (data['sent'] as num?)?.toInt() ?? 0,
          failedCount: (data['failed'] as num?)?.toInt() ?? 0,
          fcmConfigured: data['fcm_configured'] as bool? ?? false,
        );
      }
    } on FunctionException catch (err) {
      if (err.status == 401 || err.status == 403 || err.status == 400) {
        rethrow;
      }
      // Fall through only for edge transport/deployment unavailability.
    } catch (_) {
      // Fall through to in-app DB notification creation.
    }

    final dynamic raw = await _client.rpc<dynamic>(
      'admin_create_notification',
      params: <String, dynamic>{
        'p_title': title,
        'p_body': body,
        'p_category': category.value,
        'p_target_type': targetType.value,
        'p_target_id': targetId,
        'p_action_route': actionRoute,
      },
    );
    final Map<String, dynamic> row = raw is Map<String, dynamic>
        ? raw
        : Map<String, dynamic>.from(raw as Map);
    return PushDispatchResult(
      notificationId: row['id']?.toString() ?? '',
      targetedTokens: 0,
      sentCount: 0,
      failedCount: 0,
      fcmConfigured: false,
    );
  }

  @override
  Future<List<AppNotificationItem>> listAdminNotifications({
    int limit = 50,
  }) async {
    final dynamic raw = await _client.rpc<dynamic>(
      'admin_list_notifications',
      params: <String, dynamic>{'p_limit': limit},
    );
    if (raw is! List) {
      return const <AppNotificationItem>[];
    }
    return raw
        .map(
          (dynamic row) => AppNotificationItem.fromJson(
            Map<String, dynamic>.from(row as Map),
          ),
        )
        .toList(growable: false);
  }

  @override
  Stream<void> watchControlChanges() {
    final StreamController<void> controller =
        StreamController<void>.broadcast();
    final RealtimeChannel channel = _client.channel('app_control_sync');
    channel
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'app_remote_config',
          callback: (PostgresChangePayload _) {
            if (!controller.isClosed) {
              controller.add(null);
            }
          },
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.insert,
          schema: 'public',
          table: 'app_notifications',
          callback: (PostgresChangePayload _) {
            if (!controller.isClosed) {
              controller.add(null);
            }
          },
        )
        .subscribe();

    controller.onCancel = () {
      _client.removeChannel(channel);
    };
    return controller.stream;
  }
}

/// In-memory repository used in `DEMO_MODE`, tests, and unconfigured mode.
class InMemoryAppControlRepository implements AppControlRepository {
  InMemoryAppControlRepository({
    this.isAdmin = false,
    AppRemoteConfig? initialConfig,
    UserAccessControl? initialAccess,
    List<AppNotificationItem>? initialNotifications,
    List<AdminUserSummary>? initialUsers,
    List<AdminFamilySummary>? initialFamilies,
  })  : _config = initialConfig ?? AppRemoteConfig.defaults(),
        _userAccess = initialAccess ?? UserAccessControl.defaults() {
    if (initialNotifications != null) {
      _notifications.addAll(initialNotifications);
    } else {
      _notifications.addAll(<AppNotificationItem>[
        AppNotificationItem(
          id: 'demo-notif-1',
          title: 'Welcome to Family Finance v1.0.2',
          body: 'Push notifications and Super Admin remote control are ready.',
          category: NotificationCategory.announcement,
          targetType: NotificationTargetType.all,
          createdAt: DateTime.now().subtract(const Duration(hours: 3)),
          isRead: false,
          pushSentCount: 2,
        ),
        AppNotificationItem(
          id: 'demo-notif-2',
          title: 'আজকের হিসাব লিখেছেন কি?',
          body: 'দিনের শেষে দৈনিক নগদ মিলিয়ে নিলে মাসিক হিসাব একদম নির্ভুল থাকে।',
          category: NotificationCategory.reminder,
          targetType: NotificationTargetType.all,
          createdAt: DateTime.now().subtract(const Duration(days: 1)),
          isRead: true,
          pushSentCount: 2,
        ),
      ]);
    }

    if (initialUsers != null) {
      _users.addAll(initialUsers);
    } else {
      _users.addAll(<AdminUserSummary>[
        AdminUserSummary(
          userId: 'demo-user-head',
          email: 'rokibul.raj@gmail.com',
          displayName: 'রকিবুল ইসলাম',
          familyId: 'demo-family-1',
          familyName: 'রকিবের পরিবার',
          memberRole: 'HEAD',
          isAdmin: true,
          isSuspended: false,
          planTier: UserPlanTier.lifetime,
          activeDevices: 1,
          createdAt: DateTime.now().subtract(const Duration(days: 14)),
        ),
        AdminUserSummary(
          userId: 'demo-user-member',
          email: 'afsana.yeasmin07@gmail.com',
          displayName: 'আফসানা ইয়াসমিন',
          familyId: 'demo-family-1',
          familyName: 'রকিবের পরিবার',
          memberRole: 'MEMBER',
          isAdmin: false,
          isSuspended: false,
          planTier: UserPlanTier.free,
          activeDevices: 1,
          createdAt: DateTime.now().subtract(const Duration(days: 12)),
        ),
      ]);
    }

    if (initialFamilies != null) {
      _families.addAll(initialFamilies);
    } else {
      _families.add(
        const AdminFamilySummary(
          familyId: 'demo-family-1',
          name: 'রকিবের পরিবার',
          currencyCode: 'BDT',
          memberCount: 2,
          activeDevices: 2,
        ),
      );
    }
  }

  static const Uuid _uuid = Uuid();

  final bool isAdmin;
  AppRemoteConfig _config;
  UserAccessControl _userAccess;
  final List<AppNotificationItem> _notifications = <AppNotificationItem>[];
  final List<AdminUserSummary> _users = <AdminUserSummary>[];
  final List<AdminFamilySummary> _families = <AdminFamilySummary>[];
  final Set<String> _tokens = <String>{};
  final StreamController<void> _changes = StreamController<void>.broadcast();

  void _emit() {
    if (!_changes.isClosed) {
      _changes.add(null);
    }
  }

  @override
  Future<AppControlState> fetchControlState() async {
    final int unread =
        _notifications.where((AppNotificationItem n) => !n.isRead).length;
    return AppControlState(
      config: _config,
      isAdmin: isAdmin,
      userAccess: _userAccess,
      unreadNotificationsCount: unread,
    );
  }

  @override
  Future<void> registerPushToken({
    required String token,
    required String platform,
    String? deviceLabel,
  }) async {
    _tokens.add(token);
  }

  @override
  Future<void> unregisterPushToken(String token) async {
    _tokens.remove(token);
  }

  @override
  Future<void> sendTestPush(String token) async {}

  @override
  Future<List<AppNotificationItem>> listMyNotifications({
    int limit = 50,
  }) async {
    return _notifications.take(limit).toList(growable: false);
  }

  @override
  Future<void> markNotificationRead({String? notificationId}) async {
    for (int i = 0; i < _notifications.length; i++) {
      if (notificationId == null || _notifications[i].id == notificationId) {
        _notifications[i] = _notifications[i].copyWith(isRead: true);
      }
    }
    _emit();
  }

  @override
  Future<AppRemoteConfig> updateRemoteConfig(Map<String, dynamic> patch) async {
    final Map<String, dynamic> merged = Map<String, dynamic>.from(
      _config.toJson(),
    )..addAll(patch);
    if (patch['feature_flags'] is Map) {
      merged['feature_flags'] = <String, dynamic>{
        ..._config.featureFlags,
        ...Map<String, dynamic>.from(patch['feature_flags'] as Map),
      };
    }
    _config = AppRemoteConfig.fromJson(merged).copyWith(
      updatedAt: DateTime.now(),
    );
    _emit();
    return _config;
  }

  @override
  Future<AdminOverviewData> getAdminOverview() async {
    final int suspended =
        _users.where((AdminUserSummary u) => u.isSuspended).length;
    final int pro = _users
        .where(
          (AdminUserSummary u) =>
              u.planTier == UserPlanTier.pro ||
              u.planTier == UserPlanTier.lifetime,
        )
        .length;
    final int devices = _users.fold<int>(
      0,
      (int sum, AdminUserSummary u) => sum + u.activeDevices,
    );
    final int pushSent = _notifications.fold<int>(
      0,
      (int sum, AppNotificationItem n) => sum + n.pushSentCount,
    );

    return AdminOverviewData(
      stats: AdminOverviewStats(
        totalUsers: _users.length,
        suspendedUsers: suspended,
        proUsers: pro,
        totalFamilies: _families.length,
        activePushDevices: devices + _tokens.length,
        totalNotifications: _notifications.length,
        totalPushSent: pushSent,
      ),
      users: List<AdminUserSummary>.unmodifiable(_users),
      families: List<AdminFamilySummary>.unmodifiable(_families),
    );
  }

  @override
  Future<void> setUserAccess({
    required String userId,
    required bool isSuspended,
    String? suspendReason,
    required UserPlanTier planTier,
  }) async {
    for (int i = 0; i < _users.length; i++) {
      if (_users[i].userId == userId) {
        _users[i] = _users[i].copyWith(
          isSuspended: isSuspended,
          suspendReason: suspendReason,
          planTier: planTier,
        );
        if (_users[i].isAdmin) {
          _userAccess = UserAccessControl(
            isSuspended: false,
            planTier: planTier,
          );
        }
      }
    }
    _emit();
  }

  @override
  Future<PushDispatchResult> sendPushNotification({
    required String title,
    required String body,
    required NotificationCategory category,
    required NotificationTargetType targetType,
    String? targetId,
    String? actionRoute,
  }) async {
    final String id = _uuid.v4();
    final int sentCount = _users.length;
    _notifications.insert(
      0,
      AppNotificationItem(
        id: id,
        title: title.trim(),
        body: body.trim(),
        category: category,
        targetType: targetType,
        targetId: targetId,
        actionRoute: actionRoute,
        createdAt: DateTime.now(),
        isRead: false,
        pushSentCount: sentCount,
      ),
    );
    _emit();
    return PushDispatchResult(
      notificationId: id,
      targetedTokens: sentCount,
      sentCount: sentCount,
      failedCount: 0,
      fcmConfigured: true,
    );
  }

  @override
  Future<List<AppNotificationItem>> listAdminNotifications({
    int limit = 50,
  }) async {
    return _notifications.take(limit).toList(growable: false);
  }

  @override
  Stream<void> watchControlChanges() => _changes.stream;
}

/// Active [AppControlRepository] provider; overridden in `DEMO_MODE` & tests.
final Provider<AppControlRepository> appControlRepositoryProvider =
    Provider<AppControlRepository>((Ref ref) {
  final SupabaseClient? client = ref.watch(supabaseClientProvider);
  final LocalCacheService cache = ref.watch(localCacheServiceProvider);
  if (client == null) {
    return InMemoryAppControlRepository(isAdmin: false);
  }
  return SupabaseAppControlRepository(client, cache);
});

/// Reactive app control state (remote config + admin role + suspension + unread badge).
final FutureProvider<AppControlState> appControlStateProvider =
    FutureProvider<AppControlState>((Ref ref) async {
  ref.watch(authStateProvider);
  final AppControlRepository repo = ref.watch(appControlRepositoryProvider);

  final StreamSubscription<void> sub = repo.watchControlChanges().listen((_) {
    ref.invalidateSelf();
  });
  ref.onDispose(sub.cancel);

  return repo.fetchControlState();
});

/// Notification inbox for the current user.
final FutureProvider<List<AppNotificationItem>> myNotificationsProvider =
    FutureProvider<List<AppNotificationItem>>((Ref ref) async {
  final AuthUserSnapshot? user = ref.watch(authStateProvider).value;
  if (user == null) {
    return const <AppNotificationItem>[];
  }
  return ref.watch(appControlRepositoryProvider).listMyNotifications();
});

/// Admin overview data provider.
final FutureProvider<AdminOverviewData> adminOverviewProvider =
    FutureProvider<AdminOverviewData>(
  (Ref ref) => ref.watch(appControlRepositoryProvider).getAdminOverview(),
);

/// Admin sent notification history provider.
final FutureProvider<List<AppNotificationItem>> adminNotificationsProvider =
    FutureProvider<List<AppNotificationItem>>(
  (Ref ref) => ref.watch(appControlRepositoryProvider).listAdminNotifications(),
);
