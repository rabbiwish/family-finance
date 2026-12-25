import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/supabase/supabase_client_provider.dart';
import '../../core/theme/app_theme.dart';
import 'ai_api_keys_widget.dart';
import 'ai_backup_provider_card.dart';
import 'app_control_models.dart';
import 'app_control_repository.dart';

/// Super Admin Control Center (`/admin`) allowing the app owner to send push
/// notifications, toggle maintenance/announcements/features, manage release
/// updates, and govern user accounts & plan tiers.
class SuperAdminScreen extends ConsumerStatefulWidget {
  const SuperAdminScreen({super.key});

  @override
  ConsumerState<SuperAdminScreen> createState() => _SuperAdminScreenState();
}

class _SuperAdminScreenState extends ConsumerState<SuperAdminScreen> {
  // Push tab state
  final TextEditingController _pushTitleCtrl = TextEditingController();
  final TextEditingController _pushBodyCtrl = TextEditingController();
  NotificationCategory _pushCategory = NotificationCategory.announcement;
  NotificationTargetType _pushTargetType = NotificationTargetType.all;
  String? _selectedTargetFamilyId;
  String? _selectedTargetUserId;
  bool _sendingPush = false;

  // Control tab state
  bool _configLoaded = false;
  bool _maintenanceMode = false;
  final TextEditingController _maintTitleEnCtrl = TextEditingController();
  final TextEditingController _maintTitleBnCtrl = TextEditingController();
  final TextEditingController _maintMsgEnCtrl = TextEditingController();
  final TextEditingController _maintMsgBnCtrl = TextEditingController();
  bool _announcementEnabled = false;
  AnnouncementType _announcementType = AnnouncementType.info;
  final TextEditingController _annTitleEnCtrl = TextEditingController();
  final TextEditingController _annTitleBnCtrl = TextEditingController();
  final TextEditingController _annBodyEnCtrl = TextEditingController();
  final TextEditingController _annBodyBnCtrl = TextEditingController();
  final TextEditingController _latestVersionCtrl = TextEditingController();
  final TextEditingController _latestBuildCtrl = TextEditingController();
  final TextEditingController _minBuildCtrl = TextEditingController();
  final TextEditingController _updateUrlCtrl = TextEditingController();
  final TextEditingController _vapidKeyCtrl = TextEditingController();
  Map<String, bool> _featureFlags = Map<String, bool>.from(
    AppRemoteConfig.defaults().featureFlags,
  );
  bool _savingConfig = false;

  // Users tab filter
  String _userSearch = '';

  @override
  void dispose() {
    _pushTitleCtrl.dispose();
    _pushBodyCtrl.dispose();
    _maintTitleEnCtrl.dispose();
    _maintTitleBnCtrl.dispose();
    _maintMsgEnCtrl.dispose();
    _maintMsgBnCtrl.dispose();
    _annTitleEnCtrl.dispose();
    _annTitleBnCtrl.dispose();
    _annBodyEnCtrl.dispose();
    _annBodyBnCtrl.dispose();
    _latestVersionCtrl.dispose();
    _latestBuildCtrl.dispose();
    _minBuildCtrl.dispose();
    _updateUrlCtrl.dispose();
    _vapidKeyCtrl.dispose();
    super.dispose();
  }

  void _syncConfigControllers(AppRemoteConfig config) {
    if (_configLoaded) {
      return;
    }
    _configLoaded = true;
    _maintenanceMode = config.maintenanceMode;
    _maintTitleEnCtrl.text = config.maintenanceTitleEn;
    _maintTitleBnCtrl.text = config.maintenanceTitleBn;
    _maintMsgEnCtrl.text = config.maintenanceMessageEn;
    _maintMsgBnCtrl.text = config.maintenanceMessageBn;
    _announcementEnabled = config.announcementEnabled;
    _announcementType = config.announcementType;
    _annTitleEnCtrl.text = config.announcementTitleEn;
    _annTitleBnCtrl.text = config.announcementTitleBn;
    _annBodyEnCtrl.text = config.announcementBodyEn;
    _annBodyBnCtrl.text = config.announcementBodyBn;
    _latestVersionCtrl.text = config.latestVersionName;
    _latestBuildCtrl.text = config.latestBuildNumber.toString();
    _minBuildCtrl.text = config.minSupportedBuild.toString();
    _updateUrlCtrl.text = config.updateUrl;
    _vapidKeyCtrl.text = config.webPushVapidKey;
    _featureFlags = Map<String, bool>.from(config.featureFlags);
  }

  void _showMessage(String msg, {bool isError = false}) {
    if (!mounted) {
      return;
    }
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(msg),
          backgroundColor:
              isError ? AppColors.expenseFill : AppColors.brandFill,
          behavior: SnackBarBehavior.floating,
        ),
      );
  }

  Future<void> _sendPush(bool isBn) async {
    final String title = _pushTitleCtrl.text.trim();
    final String body = _pushBodyCtrl.text.trim();
    if (title.isEmpty || body.isEmpty) {
      _showMessage(
        isBn ? 'শিরোনাম এবং বার্তা লিখুন।' : 'Please enter title and message.',
        isError: true,
      );
      return;
    }
    final String? targetId = switch (_pushTargetType) {
      NotificationTargetType.all => null,
      NotificationTargetType.family => _selectedTargetFamilyId,
      NotificationTargetType.user => _selectedTargetUserId,
    };
    if (_pushTargetType != NotificationTargetType.all &&
        (targetId == null || targetId.isEmpty)) {
      _showMessage(
        isBn
            ? 'টার্গেট পরিবার বা ইউজার নির্বাচন করুন।'
            : 'Please select a target family or user.',
        isError: true,
      );
      return;
    }

    setState(() => _sendingPush = true);
    try {
      final PushDispatchResult res = await ref
          .read(appControlRepositoryProvider)
          .sendPushNotification(
            title: title,
            body: body,
            category: _pushCategory,
            targetType: _pushTargetType,
            targetId: targetId,
          );
      _pushTitleCtrl.clear();
      _pushBodyCtrl.clear();
      ref.invalidate(adminNotificationsProvider);
      ref.invalidate(adminOverviewProvider);
      ref.invalidate(myNotificationsProvider);
      ref.invalidate(appControlStateProvider);

      final String summary = isBn
          ? 'নোটিফিকেশন পাঠানো হয়েছে! ডিভাইস পুশ: ${res.sentCount}/${res.targetedTokens}'
          : 'Notification sent! Device pushes: ${res.sentCount}/${res.targetedTokens}';
      _showMessage(summary);
    } catch (error) {
      _showMessage(error.toString(), isError: true);
    } finally {
      if (mounted) {
        setState(() => _sendingPush = false);
      }
    }
  }

  Future<void> _saveRemoteConfig(bool isBn) async {
    final int minBuild = int.tryParse(_minBuildCtrl.text.trim()) ?? 1;
    final int latestBuild = int.tryParse(_latestBuildCtrl.text.trim()) ?? 1;

    setState(() => _savingConfig = true);
    try {
      await ref.read(appControlRepositoryProvider).updateRemoteConfig(
        <String, dynamic>{
          'maintenance_mode': _maintenanceMode,
          'maintenance_title_en': _maintTitleEnCtrl.text.trim(),
          'maintenance_title_bn': _maintTitleBnCtrl.text.trim(),
          'maintenance_message_en': _maintMsgEnCtrl.text.trim(),
          'maintenance_message_bn': _maintMsgBnCtrl.text.trim(),
          'announcement_enabled': _announcementEnabled,
          'announcement_type': _announcementType.value,
          'announcement_title_en': _annTitleEnCtrl.text.trim(),
          'announcement_title_bn': _annTitleBnCtrl.text.trim(),
          'announcement_body_en': _annBodyEnCtrl.text.trim(),
          'announcement_body_bn': _annBodyBnCtrl.text.trim(),
          'latest_version_name': _latestVersionCtrl.text.trim(),
          'latest_build_number': latestBuild,
          'min_supported_build': minBuild,
          'update_url': _updateUrlCtrl.text.trim(),
          'web_push_vapid_key': _vapidKeyCtrl.text.trim(),
          'feature_flags': _featureFlags,
        },
      );
      ref.invalidate(appControlStateProvider);
      _showMessage(
        isBn
            ? 'রিমোট কনফিগারেশন লাইভ আপডেট হয়েছে!'
            : 'Remote control settings published live!',
      );
    } catch (error) {
      _showMessage(error.toString(), isError: true);
    } finally {
      if (mounted) {
        setState(() => _savingConfig = false);
      }
    }
  }

  Future<void> _openUserAccessSheet(AdminUserSummary user, bool isBn) async {
    bool suspended = user.isSuspended;
    UserPlanTier plan = user.planTier;
    final TextEditingController reasonCtrl = TextEditingController(
      text: user.suspendReason ?? '',
    );

    final bool? confirmed = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.cardWhite,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (BuildContext sheetContext) {
        return StatefulBuilder(
          builder: (BuildContext ctx, StateSetter setSheetState) {
            return Padding(
              padding: EdgeInsets.fromLTRB(
                20,
                20,
                20,
                24 + MediaQuery.of(ctx).viewInsets.bottom,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Text(
                    user.displayName.isNotEmpty
                        ? user.displayName
                        : user.email,
                    style: Theme.of(ctx).textTheme.titleLarge,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    user.email,
                    style: Theme.of(ctx).textTheme.bodyMedium,
                  ),
                  const SizedBox(height: 16),
                  DropdownButtonFormField<UserPlanTier>(
                    initialValue: plan,
                    decoration: InputDecoration(
                      labelText: isBn ? 'প্ল্যান টিয়ার' : 'Plan Tier',
                    ),
                    items: UserPlanTier.values
                        .map(
                          (UserPlanTier t) => DropdownMenuItem<UserPlanTier>(
                            value: t,
                            child: Text(t.value),
                          ),
                        )
                        .toList(growable: false),
                    onChanged: (UserPlanTier? val) {
                      if (val != null) {
                        setSheetState(() => plan = val);
                      }
                    },
                  ),
                  const SizedBox(height: 12),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      isBn ? 'অ্যাকাউন্ট সাসপেন্ড করুন' : 'Suspend Account',
                    ),
                    subtitle: user.isAdmin
                        ? Text(
                            isBn
                                ? 'সুপার অ্যাডমিন অ্যাকাউন্ট সাসপেন্ড করা যাবে না'
                                : 'Super admin cannot be suspended',
                          )
                        : null,
                    value: suspended,
                    onChanged: user.isAdmin
                        ? null
                        : (bool v) => setSheetState(() => suspended = v),
                  ),
                  if (suspended) ...<Widget>[
                    const SizedBox(height: 8),
                    TextField(
                      controller: reasonCtrl,
                      decoration: InputDecoration(
                        labelText: isBn ? 'কারণ (ঐচ্ছিক)' : 'Reason (optional)',
                      ),
                    ),
                  ],
                  const SizedBox(height: 18),
                  ElevatedButton(
                    key: const Key('admin_user_access_save_btn'),
                    onPressed: () => Navigator.of(ctx).pop(true),
                    child: Text(isBn ? 'সংরক্ষণ করুন' : 'Save Changes'),
                  ),
                ],
              ),
            );
          },
        );
      },
    );

    if (confirmed == true && mounted) {
      try {
        await ref.read(appControlRepositoryProvider).setUserAccess(
              userId: user.userId,
              isSuspended: suspended,
              suspendReason: reasonCtrl.text.trim(),
              planTier: plan,
            );
        ref.invalidate(adminOverviewProvider);
        ref.invalidate(appControlStateProvider);
        _showMessage(
          isBn ? 'ইউজার অ্যাক্সেস আপডেট হয়েছে।' : 'User access updated.',
        );
      } catch (error) {
        _showMessage(error.toString(), isError: true);
      }
    }
    reasonCtrl.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final AppLocale locale = ref.watch(appLocaleProvider);
    final bool isBn = locale == AppLocale.bn;
    final AsyncValue<AppControlState> stateAsync = ref.watch(
      appControlStateProvider,
    );
    final AppControlState? controlState = stateAsync.value;

    if (controlState == null && stateAsync.isLoading) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    if (controlState == null || !controlState.isAdmin) {
      return Scaffold(
        appBar: AppBar(
          title: Text(isBn ? 'অ্যাডমিন প্যানেল' : 'Super Admin'),
        ),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Container(
              padding: const EdgeInsets.all(24),
              decoration: AppTheme.elevatedCardDecoration(radius: 22),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Icon(
                    Icons.admin_panel_settings_outlined,
                    size: 48,
                    color: AppColors.expenseRed,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    isBn ? 'অ্যাডমিন অ্যাক্সেস প্রয়োজন' : 'Admin Access Required',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    isBn
                        ? 'এই প্যানেল শুধুমাত্র অনুমোদিত অ্যাপস মালিক ব্যবহার করতে পারবেন।'
                        : 'Only authorized app owners can access this control center.',
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    _syncConfigControllers(controlState.config);
    final AsyncValue<AdminOverviewData> overviewAsync = ref.watch(
      adminOverviewProvider,
    );
    final AsyncValue<List<AppNotificationItem>> historyAsync = ref.watch(
      adminNotificationsProvider,
    );

    return DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: AppBar(
          title: Text(
            isBn ? 'সুপার অ্যাডমিন কন্ট্রোল' : 'Super Admin Control',
          ),
          actions: <Widget>[
            IconButton(
              tooltip: isBn ? 'রিফ্রেশ' : 'Refresh',
              onPressed: () {
                ref.invalidate(appControlStateProvider);
                ref.invalidate(adminOverviewProvider);
                ref.invalidate(adminNotificationsProvider);
              },
              icon: const Icon(Icons.refresh_rounded),
            ),
          ],
          bottom: TabBar(
            labelColor: AppColors.indigoStart,
            indicatorColor: AppColors.indigoStart,
            tabs: <Widget>[
              Tab(
                key: const Key('admin_tab_push'),
                icon: const Icon(Icons.send_rounded, size: 18),
                text: isBn ? 'পুশ মেসেজ' : 'Push',
              ),
              Tab(
                key: const Key('admin_tab_control'),
                icon: const Icon(Icons.tune_rounded, size: 18),
                text: isBn ? 'রিমোট কন্ট্রোল' : 'Control',
              ),
              Tab(
                key: const Key('admin_tab_users'),
                icon: const Icon(Icons.supervised_user_circle_rounded, size: 18),
                text: isBn ? 'ইউজার' : 'Users',
              ),
            ],
          ),
        ),
        body: Container(
          decoration: AppTheme.canvasBackgroundDecoration,
          child: TabBarView(
            children: <Widget>[
              _buildPushTab(isBn, overviewAsync, historyAsync),
              _buildControlTab(isBn),
              _buildUsersTab(isBn, overviewAsync),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildPushTab(
    bool isBn,
    AsyncValue<AdminOverviewData> overviewAsync,
    AsyncValue<List<AppNotificationItem>> historyAsync,
  ) {
    final List<AdminFamilySummary> families =
        overviewAsync.value?.families ?? const <AdminFamilySummary>[];
    final List<AdminUserSummary> users =
        overviewAsync.value?.users ?? const <AdminUserSummary>[];
    final List<AppNotificationItem> history =
        historyAsync.value ?? const <AppNotificationItem>[];

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 32),
      children: <Widget>[
        Container(
          padding: const EdgeInsets.all(16),
          decoration: AppTheme.elevatedCardDecoration(radius: 22),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Text(
                isBn ? 'পুশ নোটিফিকেশন পাঠান' : 'Broadcast Push Notification',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 12),
              TextField(
                key: const Key('admin_push_title_field'),
                controller: _pushTitleCtrl,
                decoration: InputDecoration(
                  labelText: isBn ? 'শিরোনাম (Title)' : 'Title',
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                key: const Key('admin_push_body_field'),
                controller: _pushBodyCtrl,
                maxLines: 3,
                decoration: InputDecoration(
                  labelText: isBn ? 'বার্তা (Message)' : 'Message',
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: <Widget>[
                  Expanded(
                    child: DropdownButtonFormField<NotificationCategory>(
                      initialValue: _pushCategory,
                      isExpanded: true,
                      decoration: InputDecoration(
                        labelText: isBn ? 'ক্যাটাগরি' : 'Category',
                      ),
                      items: NotificationCategory.values
                          .map(
                            (NotificationCategory c) =>
                                DropdownMenuItem<NotificationCategory>(
                              value: c,
                              child: Text(
                                c.value,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          )
                          .toList(growable: false),
                      onChanged: (NotificationCategory? v) {
                        if (v != null) {
                          setState(() => _pushCategory = v);
                        }
                      },
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: DropdownButtonFormField<NotificationTargetType>(
                      initialValue: _pushTargetType,
                      isExpanded: true,
                      decoration: InputDecoration(
                        labelText: isBn ? 'টার্গেট' : 'Audience',
                      ),
                      items: NotificationTargetType.values
                          .map(
                            (NotificationTargetType t) =>
                                DropdownMenuItem<NotificationTargetType>(
                              value: t,
                              child: Text(
                                t.value,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          )
                          .toList(growable: false),
                      onChanged: (NotificationTargetType? v) {
                        if (v != null) {
                          setState(() => _pushTargetType = v);
                        }
                      },
                    ),
                  ),
                ],
              ),
              if (_pushTargetType == NotificationTargetType.family) ...<Widget>[
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  initialValue: _selectedTargetFamilyId,
                  isExpanded: true,
                  decoration: InputDecoration(
                    labelText: isBn ? 'পরিবার নির্বাচন করুন' : 'Select Family',
                  ),
                  items: families
                      .map(
                        (AdminFamilySummary f) => DropdownMenuItem<String>(
                          value: f.familyId,
                          child: Text(
                            '${f.name} (${f.memberCount})',
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      )
                      .toList(growable: false),
                  onChanged: (String? id) =>
                      setState(() => _selectedTargetFamilyId = id),
                ),
              ],
              if (_pushTargetType == NotificationTargetType.user) ...<Widget>[
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  initialValue: _selectedTargetUserId,
                  isExpanded: true,
                  decoration: InputDecoration(
                    labelText: isBn ? 'ইউজার নির্বাচন করুন' : 'Select User',
                  ),
                  items: users
                      .map(
                        (AdminUserSummary u) => DropdownMenuItem<String>(
                          value: u.userId,
                          child: Text(
                            '${u.displayName} · ${u.email}',
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      )
                      .toList(growable: false),
                  onChanged: (String? id) =>
                      setState(() => _selectedTargetUserId = id),
                ),
              ],
              const SizedBox(height: 14),
              ElevatedButton.icon(
                key: const Key('admin_send_push_button'),
                onPressed: _sendingPush ? null : () => _sendPush(isBn),
                icon: _sendingPush
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(Icons.send_rounded),
                label: Text(
                  isBn ? 'নোটিফিকেশন পাঠান' : 'Send Push Notification',
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        Text(
          isBn ? 'পাঠানো ইতিহাস' : 'Sent History',
          style: Theme.of(context).textTheme.labelLarge,
        ),
        const SizedBox(height: 8),
        if (history.isEmpty)
          Container(
            padding: const EdgeInsets.all(16),
            decoration: AppTheme.elevatedCardDecoration(radius: 18),
            child: Text(
              isBn ? 'এখনো কোনো নোটিফিকেশন পাঠানো হয়নি।' : 'No notifications sent yet.',
              style: Theme.of(context).textTheme.bodyMedium,
            ),
          )
        else
          ...history.map((AppNotificationItem item) {
            final String ts = DateFormat('dd MMM, hh:mm a').format(
              item.createdAt.toLocal(),
            );
            return Container(
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.all(14),
              decoration: AppTheme.elevatedCardDecoration(radius: 18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: Text(
                          '${item.category.value} · ${item.targetType.value}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: AppText.caption,
                            fontWeight: FontWeight.w700,
                            color: AppColors.indigoStart,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(ts, style: Theme.of(context).textTheme.labelSmall),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    item.title,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    item.body,
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    isBn
                        ? 'পুশ ডেলিভারি: ${item.pushSentCount} সফল, ${item.pushFailedCount} ব্যর্থ'
                        : 'Push: ${item.pushSentCount} sent, ${item.pushFailedCount} failed',
                    style: Theme.of(context).textTheme.labelSmall,
                  ),
                ],
              ),
            );
          }),
      ],
    );
  }

  Widget _buildControlTab(bool isBn) {
    final List<(String key, String labelEn, String labelBn)> featureDefs =
        <(String, String, String)>[
      ('investments', 'Investments', 'বিনিয়োগ'),
      ('credit_cards', 'Credit Cards', 'ক্রেডিট কার্ড'),
      ('loans', 'Loans', 'ঋণ ও কিস্তি'),
      ('personal_dues', 'Personal dues & deposits', 'ধার-দেনা ও আমানত'),
      ('reconciliation', 'Daily Cash Reconciliation', 'দৈনিক নগদ মিলানো'),
      ('planning', 'Budgets, Projects & Shopping', 'বাজেট, প্রোজেক্ট ও বাজার'),
      ('reports_pdf', 'Reports & PDF', 'রিপোর্ট ও PDF'),
    ];

    return Column(
      children: <Widget>[
        Expanded(
          child: ListView(
            key: const Key('admin_control_listview'),
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 20),
            children: <Widget>[
        // Maintenance section
        Container(
          padding: const EdgeInsets.all(16),
          decoration: AppTheme.elevatedCardDecoration(radius: 22),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Material(
                type: MaterialType.transparency,
                child: SwitchListTile(
                  key: const Key('admin_maintenance_switch'),
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    isBn ? 'মেইনটেন্যান্স মোড' : 'Maintenance Mode',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  subtitle: Text(
                    isBn
                        ? 'চালু করলে সাধারণ ইউজারদের অ্যাপ সাময়িকভাবে বন্ধ থাকবে'
                        : 'Blocks non-admin users with maintenance notice',
                  ),
                  value: _maintenanceMode,
                  onChanged: (bool v) => setState(() => _maintenanceMode = v),
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _maintTitleEnCtrl,
                decoration: const InputDecoration(
                  labelText: 'Maintenance Title (EN)',
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _maintTitleBnCtrl,
                decoration: const InputDecoration(
                  labelText: 'Maintenance Title (বাংলা)',
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _maintMsgEnCtrl,
                maxLines: 2,
                decoration: const InputDecoration(
                  labelText: 'Maintenance Message (EN)',
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _maintMsgBnCtrl,
                maxLines: 2,
                decoration: const InputDecoration(
                  labelText: 'Maintenance Message (বাংলা)',
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),

        // Announcement Banner section
        Container(
          padding: const EdgeInsets.all(16),
          decoration: AppTheme.elevatedCardDecoration(radius: 22),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Material(
                type: MaterialType.transparency,
                child: SwitchListTile(
                  key: const Key('admin_announcement_switch'),
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    isBn ? 'ড্যাশবোর্ড নোটিশ ব্যানার' : 'Dashboard Notice Banner',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  subtitle: Text(
                    isBn
                        ? 'সবাই অ্যাপ খুললেই হোম স্ক্রিনে এই নোটিশ দেখতে পাবে'
                        : 'Displays pinned banner on top of Dashboard',
                  ),
                  value: _announcementEnabled,
                  onChanged: (bool v) =>
                      setState(() => _announcementEnabled = v),
                ),
              ),
              const SizedBox(height: 8),
              DropdownButtonFormField<AnnouncementType>(
                initialValue: _announcementType,
                isExpanded: true,
                decoration: InputDecoration(
                  labelText: isBn ? 'ব্যানারের ধরন' : 'Banner Style',
                ),
                items: AnnouncementType.values
                    .map(
                      (AnnouncementType t) =>
                          DropdownMenuItem<AnnouncementType>(
                        value: t,
                        child: Text(t.value),
                      ),
                    )
                    .toList(growable: false),
                onChanged: (AnnouncementType? v) {
                  if (v != null) {
                    setState(() => _announcementType = v);
                  }
                },
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _annTitleEnCtrl,
                decoration: const InputDecoration(
                  labelText: 'Banner Title (EN)',
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _annTitleBnCtrl,
                decoration: const InputDecoration(
                  labelText: 'Banner Title (বাংলা)',
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _annBodyEnCtrl,
                maxLines: 2,
                decoration: const InputDecoration(
                  labelText: 'Banner Message (EN)',
                ),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _annBodyBnCtrl,
                maxLines: 2,
                decoration: const InputDecoration(
                  labelText: 'Banner Message (বাংলা)',
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),

        // App Version & Force Update section
        Container(
          padding: const EdgeInsets.all(16),
          decoration: AppTheme.elevatedCardDecoration(radius: 22),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Text(
                isBn ? 'অ্যাপ আপডেট ও ভার্সন কন্ট্রোল' : 'Version & Force Update',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 10),
              Row(
                children: <Widget>[
                  Expanded(
                    child: TextField(
                      controller: _latestVersionCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Latest Version',
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: _latestBuildCtrl,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Latest Build #',
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: _minBuildCtrl,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Min Supported #',
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _updateUrlCtrl,
                decoration: const InputDecoration(
                  labelText: 'APK / Store Download URL',
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _vapidKeyCtrl,
                decoration: const InputDecoration(
                  labelText: 'Web Push VAPID Public Key (for iOS/Web Push)',
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),

        // Feature Flags section
        Container(
          padding: const EdgeInsets.all(16),
          decoration: AppTheme.elevatedCardDecoration(radius: 22),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Text(
                isBn ? 'ফিচার চালু/বন্ধ (Feature Flags)' : 'Feature Flags',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 4),
              ...featureDefs.map(((String, String, String) def) {
                final bool enabled = _featureFlags[def.$1] ?? true;
                return Material(
                  type: MaterialType.transparency,
                  child: SwitchListTile(
                    key: Key('admin_flag_${def.$1}'),
                    contentPadding: EdgeInsets.zero,
                    title: Text(isBn ? def.$3 : def.$2),
                    value: enabled,
                    onChanged: (bool v) {
                      setState(() {
                        _featureFlags[def.$1] = v;
                      });
                    },
                  ),
                );
              }),
            ],
          ),
        ),
        const SizedBox(height: 14),
        // Gemini AI API Key Series (Option 3: Paste Box + Drag-to-Reorder)
        AdminAiApiKeysCard(isBn: isBn),
        const SizedBox(height: 14),
        AiBackupProviderCard(isBn: isBn),
      ],
    ),
  ),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
          decoration: BoxDecoration(
            color: AppColors.cardWhite,
            border: Border(top: BorderSide(color: AppColors.borderSubtle)),
          ),
          child: SafeArea(
            top: false,
            child: ElevatedButton.icon(
              key: const Key('admin_save_config_button'),
              onPressed: _savingConfig ? null : () => _saveRemoteConfig(isBn),
              icon: _savingConfig
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : const Icon(Icons.cloud_upload_rounded),
              label: Text(isBn ? 'লাইভ সেভ করুন' : 'Save & Publish Live'),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildUsersTab(
    bool isBn,
    AsyncValue<AdminOverviewData> overviewAsync,
  ) {
    final AdminOverviewData? overview = overviewAsync.value;
    if (overview == null && overviewAsync.isLoading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (overview == null) {
      return Center(
        child: TextButton(
          onPressed: () => ref.invalidate(adminOverviewProvider),
          child: Text(isBn ? 'পুনরায় চেষ্টা করুন' : 'Retry'),
        ),
      );
    }

    final AdminOverviewStats stats = overview.stats;
    final String query = _userSearch.trim().toLowerCase();
    final List<AdminUserSummary> filteredUsers = overview.users
        .where(
          (AdminUserSummary u) =>
              query.isEmpty ||
              u.email.toLowerCase().contains(query) ||
              u.displayName.toLowerCase().contains(query) ||
              (u.familyName ?? '').toLowerCase().contains(query),
        )
        .toList(growable: false);

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 32),
      children: <Widget>[
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: <Widget>[
            _KpiMiniCard(
              label: isBn ? 'মোট ইউজার' : 'Total Users',
              value: stats.totalUsers.toString(),
              color: AppColors.indigoStart,
            ),
            _KpiMiniCard(
              label: isBn ? 'পরিবার' : 'Families',
              value: stats.totalFamilies.toString(),
              color: AppColors.transferBlue,
            ),
            _KpiMiniCard(
              label: isBn ? 'পুশ ডিভাইস' : 'Push Devices',
              value: stats.activePushDevices.toString(),
              color: AppColors.incomeGreen,
            ),
            _KpiMiniCard(
              label: isBn ? 'মোট পুশ' : 'Sent Push',
              value: stats.totalPushSent.toString(),
              color: AppColors.purpleText,
            ),
          ],
        ),
        const SizedBox(height: 14),
        TextField(
          key: const Key('admin_user_search_field'),
          onChanged: (String v) => setState(() => _userSearch = v),
          decoration: InputDecoration(
            prefixIcon: const Icon(Icons.search_rounded),
            hintText: isBn
                ? 'নাম, ইমেইল বা পরিবার খুঁজুন...'
                : 'Search by name, email, or family...',
          ),
        ),
        const SizedBox(height: 12),
        ...filteredUsers.map((AdminUserSummary user) {
          return Container(
            key: Key('admin_user_row_${user.userId}'),
            margin: const EdgeInsets.only(bottom: 10),
            padding: const EdgeInsets.all(14),
            decoration: AppTheme.elevatedCardDecoration(radius: 18),
            child: InkWell(
              onTap: () => _openUserAccessSheet(user, isBn),
              child: Row(
                children: <Widget>[
                  CircleAvatar(
                    backgroundColor: user.isSuspended
                        ? AppColors.expenseSoft
                        : AppColors.tealSoft,
                    foregroundColor: user.isSuspended
                        ? AppColors.expenseRed
                        : AppColors.indigoStart,
                    child: Icon(
                      user.isAdmin
                          ? Icons.shield_rounded
                          : Icons.person_rounded,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Row(
                          children: <Widget>[
                            Flexible(
                              child: Text(
                                user.displayName.isNotEmpty
                                    ? user.displayName
                                    : user.email,
                                style: Theme.of(context).textTheme.titleMedium,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            const SizedBox(width: 6),
                            _TagChip(
                              label: user.planTier.value,
                              bg: AppColors.tealSoft,
                              fg: AppColors.indigoStart,
                            ),
                            if (user.isSuspended) ...<Widget>[
                              const SizedBox(width: 4),
                              _TagChip(
                                label: isBn ? 'স্থগিত' : 'SUSPENDED',
                                bg: AppColors.expenseSoft,
                                fg: AppColors.expenseRed,
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          user.email,
                          style: Theme.of(context).textTheme.bodyMedium,
                        ),
                        const SizedBox(height: 3),
                        Text(
                          '${user.familyName ?? (isBn ? "পরিবার নেই" : "No family")} · '
                          '${isBn ? "পুশ ডিভাইস" : "Devices"}: ${user.activeDevices}',
                          style: Theme.of(context).textTheme.labelSmall,
                        ),
                      ],
                    ),
                  ),
                  Icon(
                    Icons.chevron_right_rounded,
                    color: AppColors.textSecondary,
                  ),
                ],
              ),
            ),
          );
        }),
      ],
    );
  }
}

class _KpiMiniCard extends StatelessWidget {
  const _KpiMiniCard({
    required this.label,
    required this.value,
    required this.color,
  });

  final String label;
  final String value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 158,
      padding: const EdgeInsets.all(14),
      decoration: AppTheme.elevatedCardDecoration(radius: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            value,
            style: TextStyle(
              fontSize: AppText.heading,
              fontWeight: FontWeight.w800,
              color: color,
            ),
          ),
          const SizedBox(height: 2),
          Text(label, style: Theme.of(context).textTheme.labelSmall),
        ],
      ),
    );
  }
}

class _TagChip extends StatelessWidget {
  const _TagChip({required this.label, required this.bg, required this.fg});

  final String label;
  final Color bg;
  final Color fg;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: AppText.caption,
          fontWeight: FontWeight.w700,
          color: fg,
        ),
      ),
    );
  }
}
