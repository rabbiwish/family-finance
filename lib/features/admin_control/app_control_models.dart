import 'package:flutter/foundation.dart';

/// Current compiled app binary version. Must match `pubspec.yaml` (`1.3.0+31`).
const String kAppVersionName = '1.3.0';
const int kAppBuildNumber = 31;

/// Supported announcement visual severity levels.
enum AnnouncementType {
  info('INFO'),
  success('SUCCESS'),
  warning('WARNING');

  const AnnouncementType(this.value);
  final String value;

  static AnnouncementType fromValue(String? raw) {
    switch ((raw ?? '').toUpperCase()) {
      case 'SUCCESS':
        return AnnouncementType.success;
      case 'WARNING':
        return AnnouncementType.warning;
      default:
        return AnnouncementType.info;
    }
  }
}

/// Supported subscription/plan tiers governed by Super Admin.
enum UserPlanTier {
  free('FREE'),
  pro('PRO'),
  lifetime('LIFETIME');

  const UserPlanTier(this.value);
  final String value;

  static UserPlanTier fromValue(String? raw) {
    switch ((raw ?? '').toUpperCase()) {
      case 'PRO':
        return UserPlanTier.pro;
      case 'LIFETIME':
        return UserPlanTier.lifetime;
      default:
        return UserPlanTier.free;
    }
  }
}

/// Notification categories stored in `app_notifications`.
enum NotificationCategory {
  announcement('ANNOUNCEMENT'),
  update('UPDATE'),
  reminder('REMINDER'),
  familyActivity('FAMILY_ACTIVITY'),
  alert('ALERT');

  const NotificationCategory(this.value);
  final String value;

  static NotificationCategory fromValue(String? raw) {
    switch ((raw ?? '').toUpperCase()) {
      case 'UPDATE':
        return NotificationCategory.update;
      case 'REMINDER':
        return NotificationCategory.reminder;
      case 'FAMILY_ACTIVITY':
        return NotificationCategory.familyActivity;
      case 'ALERT':
        return NotificationCategory.alert;
      default:
        return NotificationCategory.announcement;
    }
  }
}

/// Target audience scope for admin-sent notifications.
enum NotificationTargetType {
  all('ALL'),
  family('FAMILY'),
  user('USER');

  const NotificationTargetType(this.value);
  final String value;

  static NotificationTargetType fromValue(String? raw) {
    switch ((raw ?? '').toUpperCase()) {
      case 'FAMILY':
        return NotificationTargetType.family;
      case 'USER':
        return NotificationTargetType.user;
      default:
        return NotificationTargetType.all;
    }
  }
}

/// Remote configuration singleton (`app_remote_config` row `id = 1`).
@immutable
class AppRemoteConfig {
  const AppRemoteConfig({
    required this.maintenanceMode,
    required this.maintenanceTitleEn,
    required this.maintenanceTitleBn,
    required this.maintenanceMessageEn,
    required this.maintenanceMessageBn,
    required this.minSupportedBuild,
    required this.latestVersionName,
    required this.latestBuildNumber,
    required this.updateUrl,
    required this.announcementEnabled,
    required this.announcementTitleEn,
    required this.announcementTitleBn,
    required this.announcementBodyEn,
    required this.announcementBodyBn,
    required this.announcementType,
    required this.featureFlags,
    required this.webPushVapidKey,
    this.updatedAt,
  });

  factory AppRemoteConfig.defaults() => const AppRemoteConfig(
        maintenanceMode: false,
        maintenanceTitleEn: 'Scheduled Maintenance',
        maintenanceTitleBn: 'সাময়িক রক্ষণাবেক্ষণ চলছে',
        maintenanceMessageEn:
            'We are upgrading Family Finance. Please check back shortly.',
        maintenanceMessageBn:
            'অ্যাপসটি আপগ্রেড করা হচ্ছে। অনুগ্রহ করে কিছুক্ষণ পর আবার চেষ্টা করুন।',
        minSupportedBuild: 1,
        latestVersionName: kAppVersionName,
        latestBuildNumber: kAppBuildNumber,
        updateUrl: 'https://gofile.io/d/rfrrvRpS',
        announcementEnabled: false,
        announcementTitleEn: '',
        announcementTitleBn: '',
        announcementBodyEn: '',
        announcementBodyBn: '',
        announcementType: AnnouncementType.info,
        featureFlags: <String, bool>{
          'investments': true,
          'credit_cards': true,
          'loans': true,
          'personal_dues': true,
          'reconciliation': true,
          'planning': true,
          'reports_pdf': true,
        },
        webPushVapidKey: '',
      );

  factory AppRemoteConfig.fromJson(Map<String, dynamic> json) {
    final Map<String, bool> flags = Map<String, bool>.from(
      AppRemoteConfig.defaults().featureFlags,
    );
    final dynamic rawFlags = json['feature_flags'];
    if (rawFlags is Map) {
      for (final MapEntry<dynamic, dynamic> entry in rawFlags.entries) {
        final String key = entry.key.toString();
        if (entry.value is bool) {
          flags[key] = entry.value as bool;
        }
      }
    }

    return AppRemoteConfig(
      maintenanceMode: json['maintenance_mode'] as bool? ?? false,
      maintenanceTitleEn:
          json['maintenance_title_en'] as String? ?? 'Scheduled Maintenance',
      maintenanceTitleBn:
          json['maintenance_title_bn'] as String? ?? 'সাময়িক রক্ষণাবেক্ষণ চলছে',
      maintenanceMessageEn: json['maintenance_message_en'] as String? ??
          'We are upgrading Family Finance. Please check back shortly.',
      maintenanceMessageBn: json['maintenance_message_bn'] as String? ??
          'অ্যাপসটি আপগ্রেড করা হচ্ছে। অনুগ্রহ করে কিছুক্ষণ পর আবার চেষ্টা করুন।',
      minSupportedBuild: (json['min_supported_build'] as num?)?.toInt() ?? 1,
      latestVersionName:
          json['latest_version_name'] as String? ?? kAppVersionName,
      latestBuildNumber:
          (json['latest_build_number'] as num?)?.toInt() ?? kAppBuildNumber,
      updateUrl: json['update_url'] as String? ?? 'https://gofile.io/d/rfrrvRpS',
      announcementEnabled: json['announcement_enabled'] as bool? ?? false,
      announcementTitleEn: json['announcement_title_en'] as String? ?? '',
      announcementTitleBn: json['announcement_title_bn'] as String? ?? '',
      announcementBodyEn: json['announcement_body_en'] as String? ?? '',
      announcementBodyBn: json['announcement_body_bn'] as String? ?? '',
      announcementType: AnnouncementType.fromValue(
        json['announcement_type'] as String?,
      ),
      featureFlags: flags,
      webPushVapidKey: json['web_push_vapid_key'] as String? ?? '',
      updatedAt: json['updated_at'] != null
          ? DateTime.tryParse(json['updated_at'].toString())
          : null,
    );
  }

  final bool maintenanceMode;
  final String maintenanceTitleEn;
  final String maintenanceTitleBn;
  final String maintenanceMessageEn;
  final String maintenanceMessageBn;
  final int minSupportedBuild;
  final String latestVersionName;
  final int latestBuildNumber;
  final String updateUrl;
  final bool announcementEnabled;
  final String announcementTitleEn;
  final String announcementTitleBn;
  final String announcementBodyEn;
  final String announcementBodyBn;
  final AnnouncementType announcementType;
  final Map<String, bool> featureFlags;
  final String webPushVapidKey;
  final DateTime? updatedAt;

  bool isFeatureEnabled(String key) => featureFlags[key] ?? true;

  bool get hasForceUpdate => !kIsWeb && kAppBuildNumber < minSupportedBuild;

  bool get hasSoftUpdate =>
      !kIsWeb &&
      !hasForceUpdate &&
      kAppBuildNumber < latestBuildNumber;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'maintenance_mode': maintenanceMode,
        'maintenance_title_en': maintenanceTitleEn,
        'maintenance_title_bn': maintenanceTitleBn,
        'maintenance_message_en': maintenanceMessageEn,
        'maintenance_message_bn': maintenanceMessageBn,
        'min_supported_build': minSupportedBuild,
        'latest_version_name': latestVersionName,
        'latest_build_number': latestBuildNumber,
        'update_url': updateUrl,
        'announcement_enabled': announcementEnabled,
        'announcement_title_en': announcementTitleEn,
        'announcement_title_bn': announcementTitleBn,
        'announcement_body_en': announcementBodyEn,
        'announcement_body_bn': announcementBodyBn,
        'announcement_type': announcementType.value,
        'feature_flags': featureFlags,
        'web_push_vapid_key': webPushVapidKey,
        if (updatedAt != null) 'updated_at': updatedAt!.toIso8601String(),
      };

  AppRemoteConfig copyWith({
    bool? maintenanceMode,
    String? maintenanceTitleEn,
    String? maintenanceTitleBn,
    String? maintenanceMessageEn,
    String? maintenanceMessageBn,
    int? minSupportedBuild,
    String? latestVersionName,
    int? latestBuildNumber,
    String? updateUrl,
    bool? announcementEnabled,
    String? announcementTitleEn,
    String? announcementTitleBn,
    String? announcementBodyEn,
    String? announcementBodyBn,
    AnnouncementType? announcementType,
    Map<String, bool>? featureFlags,
    String? webPushVapidKey,
    DateTime? updatedAt,
  }) =>
      AppRemoteConfig(
        maintenanceMode: maintenanceMode ?? this.maintenanceMode,
        maintenanceTitleEn: maintenanceTitleEn ?? this.maintenanceTitleEn,
        maintenanceTitleBn: maintenanceTitleBn ?? this.maintenanceTitleBn,
        maintenanceMessageEn:
            maintenanceMessageEn ?? this.maintenanceMessageEn,
        maintenanceMessageBn:
            maintenanceMessageBn ?? this.maintenanceMessageBn,
        minSupportedBuild: minSupportedBuild ?? this.minSupportedBuild,
        latestVersionName: latestVersionName ?? this.latestVersionName,
        latestBuildNumber: latestBuildNumber ?? this.latestBuildNumber,
        updateUrl: updateUrl ?? this.updateUrl,
        announcementEnabled: announcementEnabled ?? this.announcementEnabled,
        announcementTitleEn: announcementTitleEn ?? this.announcementTitleEn,
        announcementTitleBn: announcementTitleBn ?? this.announcementTitleBn,
        announcementBodyEn: announcementBodyEn ?? this.announcementBodyEn,
        announcementBodyBn: announcementBodyBn ?? this.announcementBodyBn,
        announcementType: announcementType ?? this.announcementType,
        featureFlags: featureFlags ?? this.featureFlags,
        webPushVapidKey: webPushVapidKey ?? this.webPushVapidKey,
        updatedAt: updatedAt ?? this.updatedAt,
      );
}

/// Per-user governance metadata (`user_access_controls`).
@immutable
class UserAccessControl {
  const UserAccessControl({
    required this.isSuspended,
    required this.planTier,
    this.suspendReason,
  });

  factory UserAccessControl.defaults() => const UserAccessControl(
        isSuspended: false,
        planTier: UserPlanTier.free,
      );

  factory UserAccessControl.fromJson(Map<String, dynamic> json) =>
      UserAccessControl(
        isSuspended: json['is_suspended'] as bool? ?? false,
        suspendReason: json['suspend_reason'] as String?,
        planTier: UserPlanTier.fromValue(json['plan_tier'] as String?),
      );

  final bool isSuspended;
  final String? suspendReason;
  final UserPlanTier planTier;
}

/// Combined state fetched from `get_app_control_state()`.
@immutable
class AppControlState {
  const AppControlState({
    required this.config,
    required this.isAdmin,
    required this.userAccess,
    required this.unreadNotificationsCount,
  });

  factory AppControlState.defaults({AppRemoteConfig? config}) => AppControlState(
        config: config ?? AppRemoteConfig.defaults(),
        isAdmin: false,
        userAccess: UserAccessControl.defaults(),
        unreadNotificationsCount: 0,
      );

  factory AppControlState.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> configMap =
        json['config'] is Map<String, dynamic>
            ? json['config'] as Map<String, dynamic>
            : (json['config'] is Map
                ? Map<String, dynamic>.from(json['config'] as Map)
                : <String, dynamic>{});
    final Map<String, dynamic> accessMap =
        json['user_access'] is Map<String, dynamic>
            ? json['user_access'] as Map<String, dynamic>
            : (json['user_access'] is Map
                ? Map<String, dynamic>.from(json['user_access'] as Map)
                : <String, dynamic>{});
    return AppControlState(
      config: AppRemoteConfig.fromJson(configMap),
      isAdmin: json['is_admin'] as bool? ?? false,
      userAccess: UserAccessControl.fromJson(accessMap),
      unreadNotificationsCount:
          (json['unread_notifications_count'] as num?)?.toInt() ?? 0,
    );
  }

  final AppRemoteConfig config;
  final bool isAdmin;
  final UserAccessControl userAccess;
  final int unreadNotificationsCount;
}

/// In-app / push notification record.
@immutable
class AppNotificationItem {
  const AppNotificationItem({
    required this.id,
    required this.title,
    required this.body,
    required this.category,
    required this.targetType,
    required this.createdAt,
    required this.isRead,
    this.targetId,
    this.actionRoute,
    this.pushSentCount = 0,
    this.pushFailedCount = 0,
  });

  factory AppNotificationItem.fromJson(Map<String, dynamic> json) =>
      AppNotificationItem(
        id: json['id'].toString(),
        title: json['title'] as String? ?? '',
        body: json['body'] as String? ?? '',
        category: NotificationCategory.fromValue(json['category'] as String?),
        targetType:
            NotificationTargetType.fromValue(json['target_type'] as String?),
        targetId: json['target_id']?.toString(),
        actionRoute: json['action_route'] as String?,
        createdAt: DateTime.tryParse(json['created_at']?.toString() ?? '') ??
            DateTime.now(),
        isRead: json['is_read'] as bool? ?? false,
        pushSentCount: (json['push_sent_count'] as num?)?.toInt() ?? 0,
        pushFailedCount: (json['push_failed_count'] as num?)?.toInt() ?? 0,
      );

  final String id;
  final String title;
  final String body;
  final NotificationCategory category;
  final NotificationTargetType targetType;
  final String? targetId;
  final String? actionRoute;
  final DateTime createdAt;
  final bool isRead;
  final int pushSentCount;
  final int pushFailedCount;

  AppNotificationItem copyWith({bool? isRead}) => AppNotificationItem(
        id: id,
        title: title,
        body: body,
        category: category,
        targetType: targetType,
        targetId: targetId,
        actionRoute: actionRoute,
        createdAt: createdAt,
        isRead: isRead ?? this.isRead,
        pushSentCount: pushSentCount,
        pushFailedCount: pushFailedCount,
      );
}

/// Aggregate KPI metrics shown at top of Super Admin Control Panel.
@immutable
class AdminOverviewStats {
  const AdminOverviewStats({
    required this.totalUsers,
    required this.suspendedUsers,
    required this.proUsers,
    required this.totalFamilies,
    required this.activePushDevices,
    required this.totalNotifications,
    required this.totalPushSent,
  });

  factory AdminOverviewStats.fromJson(Map<String, dynamic> json) =>
      AdminOverviewStats(
        totalUsers: (json['total_users'] as num?)?.toInt() ?? 0,
        suspendedUsers: (json['suspended_users'] as num?)?.toInt() ?? 0,
        proUsers: (json['pro_users'] as num?)?.toInt() ?? 0,
        totalFamilies: (json['total_families'] as num?)?.toInt() ?? 0,
        activePushDevices:
            (json['active_push_devices'] as num?)?.toInt() ?? 0,
        totalNotifications:
            (json['total_notifications'] as num?)?.toInt() ?? 0,
        totalPushSent: (json['total_push_sent'] as num?)?.toInt() ?? 0,
      );

  final int totalUsers;
  final int suspendedUsers;
  final int proUsers;
  final int totalFamilies;
  final int activePushDevices;
  final int totalNotifications;
  final int totalPushSent;
}

/// Registered app user visible in Super Admin user governance tab.
@immutable
class AdminUserSummary {
  const AdminUserSummary({
    required this.userId,
    required this.email,
    required this.displayName,
    required this.isAdmin,
    required this.isSuspended,
    required this.planTier,
    required this.activeDevices,
    required this.createdAt,
    this.familyId,
    this.familyName,
    this.memberRole,
    this.suspendReason,
  });

  factory AdminUserSummary.fromJson(Map<String, dynamic> json) =>
      AdminUserSummary(
        userId: json['user_id'].toString(),
        email: json['email'] as String? ?? '',
        displayName: json['display_name'] as String? ?? '',
        familyId: json['family_id']?.toString(),
        familyName: json['family_name'] as String?,
        memberRole: json['member_role'] as String?,
        isAdmin: json['is_admin'] as bool? ?? false,
        isSuspended: json['is_suspended'] as bool? ?? false,
        suspendReason: json['suspend_reason'] as String?,
        planTier: UserPlanTier.fromValue(json['plan_tier'] as String?),
        activeDevices: (json['active_devices'] as num?)?.toInt() ?? 0,
        createdAt: DateTime.tryParse(json['created_at']?.toString() ?? '') ??
            DateTime.now(),
      );

  final String userId;
  final String email;
  final String displayName;
  final String? familyId;
  final String? familyName;
  final String? memberRole;
  final bool isAdmin;
  final bool isSuspended;
  final String? suspendReason;
  final UserPlanTier planTier;
  final int activeDevices;
  final DateTime createdAt;

  AdminUserSummary copyWith({
    bool? isSuspended,
    String? suspendReason,
    UserPlanTier? planTier,
  }) =>
      AdminUserSummary(
        userId: userId,
        email: email,
        displayName: displayName,
        familyId: familyId,
        familyName: familyName,
        memberRole: memberRole,
        isAdmin: isAdmin,
        isSuspended: isSuspended ?? this.isSuspended,
        suspendReason: suspendReason,
        planTier: planTier ?? this.planTier,
        activeDevices: activeDevices,
        createdAt: createdAt,
      );
}

/// Family summary row used as a push target in Super Admin Panel.
@immutable
class AdminFamilySummary {
  const AdminFamilySummary({
    required this.familyId,
    required this.name,
    required this.currencyCode,
    required this.memberCount,
    required this.activeDevices,
  });

  factory AdminFamilySummary.fromJson(Map<String, dynamic> json) =>
      AdminFamilySummary(
        familyId: json['family_id'].toString(),
        name: json['name'] as String? ?? '',
        currencyCode: json['currency_code'] as String? ?? 'USD',
        memberCount: (json['member_count'] as num?)?.toInt() ?? 0,
        activeDevices: (json['active_devices'] as num?)?.toInt() ?? 0,
      );

  final String familyId;
  final String name;
  final String currencyCode;
  final int memberCount;
  final int activeDevices;
}

/// Full dataset returned by `admin_get_overview()`.
@immutable
class AdminOverviewData {
  const AdminOverviewData({
    required this.stats,
    required this.users,
    required this.families,
  });

  factory AdminOverviewData.fromJson(Map<String, dynamic> json) {
    final Map<String, dynamic> statsMap =
        json['stats'] is Map<String, dynamic>
            ? json['stats'] as Map<String, dynamic>
            : Map<String, dynamic>.from(
                (json['stats'] as Map?) ?? <String, dynamic>{},
              );
    final List<dynamic> rawUsers =
        (json['users'] as List<dynamic>?) ?? const <dynamic>[];
    final List<dynamic> rawFamilies =
        (json['families'] as List<dynamic>?) ?? const <dynamic>[];

    return AdminOverviewData(
      stats: AdminOverviewStats.fromJson(statsMap),
      users: rawUsers
          .map(
            (dynamic e) => AdminUserSummary.fromJson(
              Map<String, dynamic>.from(e as Map),
            ),
          )
          .toList(growable: false),
      families: rawFamilies
          .map(
            (dynamic e) => AdminFamilySummary.fromJson(
              Map<String, dynamic>.from(e as Map),
            ),
          )
          .toList(growable: false),
    );
  }

  final AdminOverviewStats stats;
  final List<AdminUserSummary> users;
  final List<AdminFamilySummary> families;
}

/// Delivery summary returned after dispatching a notification.
@immutable
class PushDispatchResult {
  const PushDispatchResult({
    required this.notificationId,
    required this.targetedTokens,
    required this.sentCount,
    required this.failedCount,
    required this.fcmConfigured,
  });

  final String notificationId;
  final int targetedTokens;
  final int sentCount;
  final int failedCount;
  final bool fcmConfigured;
}
