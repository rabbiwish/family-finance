import 'package:firebase_messaging/firebase_messaging.dart' show AuthorizationStatus;
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../app_lock/app_lock_settings_tile.dart';
import 'budget_alerts_tile.dart';
import 'delete_account_tile.dart';
import 'member_limits_screen.dart';
import '../../core/l10n/app_strings.dart';
import '../../core/models/accounting_models.dart';
import '../../core/money/paisa_formatter.dart';
import '../../core/money/world_currencies.dart';
import '../../core/supabase/supabase_client_provider.dart';
import '../../core/theme/app_theme.dart';
import '../admin_control/app_control_models.dart';
import '../admin_control/app_control_repository.dart';
import '../admin_control/super_admin_screen.dart';
import '../assets/assets_repository.dart';
import '../assets/head_account_sheets.dart';
import '../auth/auth_repository.dart';
import '../auth/login_screen.dart';
import '../auto_inbox/bank_notification_service.dart';
import '../sms_automation/iphone_shortcut_screen.dart';
import '../dashboard/dashboard_provider.dart';
import '../dashboard/widgets/home_sections.dart';
import '../notifications/notifications_screen.dart';
import '../notifications/push_notification_service.dart';
import '../onboarding/onboarding_repository.dart';
import '../planning/planning_repository.dart';
import '../reports/reports_repository.dart';
import '../transactions/quick_entry_sheet.dart';
import '../transactions/transactions_repository.dart';
import '../updater/app_updater_provider.dart';
import '../updater/github_release_models.dart';
import '../updater/update_download_dialog.dart';
import 'family_membership_repository.dart';
import 'qr_invite_sheet.dart';

final FutureProvider<int>
_currentMonthEntriesCountProvider = FutureProvider<int>((Ref ref) async {
  final ActiveFamilyContext? membership = await ref.watch(
    currentMembershipProvider.future,
  );
  if (membership == null) {
    return 0;
  }
  final DateTime now = DateTime.now();
  final String currentYm =
      '${now.year.toString().padLeft(4, '0')}-${now.month.toString().padLeft(2, '0')}';
  final List<JournalEntrySummary> entries = await ref
      .watch(transactionsRepositoryProvider)
      .listTransactions(
        membership.family.id,
        TransactionFilter(yearMonth: currentYm),
      );
  return entries.length;
}, retry: (int _, Object _) => null);

/// Family & Settings screen featuring the dark-navy family profile header,
/// Head-only admin controls (QR invite, members, categories, sequential month
/// lock, family currency), and shared app preferences (language, privacy, logout).
class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AppLocale locale = ref.watch(appLocaleProvider);
    final AppStrings strings = AppStrings.of(locale);
    final bool hideBalances = ref.watch(privacyHideBalancesProvider);
    final ActiveFamilyContext? membership = ref
        .watch(currentMembershipProvider)
        .value;
    final FamilyLedgerMetadata? metadata = ref
        .watch(familyLedgerMetadataProvider)
        .value;
    final int? monthEntriesCount = ref
        .watch(_currentMonthEntriesCountProvider)
        .value;
    final AppControlState? controlState = ref
        .watch(appControlStateProvider)
        .value;
    final bool isSuperAdmin = controlState?.isAdmin ?? false;
    final bool dailyReminderEnabled = ref.watch(dailyReminderEnabledProvider);

    final bool isHead = membership?.member.role == MemberRole.head;
    final int activeMembersCount = metadata != null
        ? metadata.members.where((FamilyMember m) => m.isActive).length
        : (membership != null ? 1 : 0);
    final int activeAccountsCount = metadata != null
        ? metadata.accounts
              .where(
                (FamilyAccount a) =>
                    !a.isSystem &&
                    !a.isArchived &&
                    (a.accountType == AccountType.asset ||
                        a.accountType == AccountType.liability),
              )
              .length
        : 0;
    final int entriesCount = monthEntriesCount ?? 0;
    final String currentCurrencyCode = membership?.family.currencyCode ?? 'USD';
    final String currentCurrencySymbol =
        membership?.family.currencySymbol ?? r'$';
    final WorldCurrency? matchedCurrency = findCurrencyByCode(
      currentCurrencyCode,
    );
    final String currencyBadgeText = matchedCurrency != null
        ? '${matchedCurrency.flag} $currentCurrencyCode ($currentCurrencySymbol)'
        : '$currentCurrencyCode ($currentCurrencySymbol)';

    Future<void> quickPickFamilyCurrency() async {
      if (!isHead || membership == null) {
        return;
      }
      final WorldCurrency? picked = await showWorldCurrencyPicker(
        context,
        selectedCode: membership.family.currencyCode,
        locale: locale,
      );
      if (picked == null || !context.mounted) {
        return;
      }
      try {
        await ref
            .read(assetsAndSettingsRepositoryProvider)
            .updateFamilySettings(
              familyId: membership.family.id,
              name: membership.family.name,
              currencyCode: picked.code,
              currencySymbol: picked.symbol,
            );
        ref.invalidate(currentMembershipProvider);
        ref.invalidate(dashboardSummaryProvider);
        ref.invalidate(monthlyReportProvider);
        ref.invalidate(periodReportProvider);
      } catch (error) {
        if (!context.mounted) {
          return;
        }
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text(mapHeadAdminError(error, strings)),
              backgroundColor: AppColors.expenseRed,
              behavior: SnackBarBehavior.floating,
            ),
          );
      }
    }

    return Scaffold(
      appBar: AppBar(title: Text(strings.settingsTitle)),
      body: Container(
        decoration: AppTheme.canvasBackgroundDecoration,
        child: SafeArea(
          child: RefreshIndicator(
            color: AppColors.indigoStart,
            onRefresh: () => Future.wait<void>(<Future<void>>[
              ref.refresh(_currentMonthEntriesCountProvider.future),
              ref.refresh(familyLedgerMetadataProvider.future),
            ]),
            child: SingleChildScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  _NavyFamilyProfileCard(
                    familyName: membership?.family.name ?? strings.appTitle,
                    memberName: membership?.member.displayName ?? '',
                    isHead: isHead,
                    activeMembersCount: activeMembersCount,
                    activeAccountsCount: activeAccountsCount,
                    monthlyEntriesCount: entriesCount,
                    locale: locale,
                    strings: strings,
                  ),
                  if (isSuperAdmin) ...<Widget>[
                    const SizedBox(height: 16),
                    Container(
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(
                          colors: <Color>[
                            AppColors.indigoStart,
                            AppColors.indigoEnd,
                          ],
                        ),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Material(
                        type: MaterialType.transparency,
                        child: ListTile(
                          key: const Key('settings_super_admin_tile'),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(20),
                          ),
                          leading: Container(
                            width: 40,
                            height: 40,
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.2),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: const Icon(
                              Icons.admin_panel_settings_rounded,
                              color: Colors.white,
                            ),
                          ),
                          title: Text(
                            strings.isBengali
                                ? 'সুপার অ্যাডমিন কন্ট্রোল প্যানেল'
                                : 'Super Admin Control Panel',
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          subtitle: Text(
                            strings.isBengali
                                ? 'পুশ নোটিফিকেশন, ব্যানার, আপডেট ও ইউজার নিয়ন্ত্রণ'
                                : 'Push broadcast, remote banners, updates & users',
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.88),
                              fontSize: 12,
                            ),
                          ),
                          trailing: const Icon(
                            Icons.chevron_right_rounded,
                            color: Colors.white,
                          ),
                          onTap: () => openAppRoute(
                            context,
                            '/admin',
                            (_) => const SuperAdminScreen(),
                          ),
                        ),
                      ),
                    ),
                  ],
                  if (membership != null) ...<Widget>[
                    const SizedBox(height: 18),
                    Padding(
                      padding: const EdgeInsets.only(left: 4, bottom: 8),
                      child: Text(
                        strings.isBengali
                            ? 'পরিবার ও অ্যাডমিন নিয়ন্ত্রণ'
                            : 'Family & Admin',
                        style: Theme.of(context).textTheme.labelLarge
                            ?.copyWith(color: AppColors.textSecondary),
                      ),
                    ),
                    Container(
                      decoration: AppTheme.elevatedCardDecoration(radius: 22),
                      child: Column(
                        children: <Widget>[
                          if (isHead) ...<Widget>[
                            _SettingsActionTile(
                              key: const Key('settings_qr_invite_tile'),
                              icon: Icons.qr_code_2_rounded,
                              iconBg: AppColors.transferSoft,
                              iconFg: AppColors.indigoStart,
                              title: strings.isBengali
                                  ? 'QR কোড দেখান (সদস্য যোগ করুন)'
                                  : 'Show QR Code (Add Member)',
                              subtitle: strings.isBengali
                                  ? '১৫ মিনিটের নিরাপদ আমন্ত্রণ লিংক'
                                  : '15-minute secure family invite',
                              onTap: () => showQrInviteSheet(context),
                            ),
                            const Divider(height: 1),
                          ],
                          _SettingsActionTile(
                            key: const Key('settings_members_tile'),
                            icon: Icons.group_outlined,
                            iconBg: AppColors.incomeSoft,
                            iconFg: AppColors.incomeGreen,
                            title: strings.isBengali
                                ? 'সদস্য তালিকা ও ম্যানেজমেন্ট'
                                : 'Members & Management',
                            subtitle: strings.isBengali
                                ? 'সদস্য দেখুন বা অপসারণ করুন'
                                : 'View active or former members',
                            onTap: () => showBlurredModalSheet<void>(
                              context,
                              child: _MembersManagementSheet(
                                onJoinOther: () => _confirmLeaveFamily(
                                  context,
                                  ref,
                                  membership,
                                  strings,
                                  thenScanQr: true,
                                ),
                                onLeave: () => _confirmLeaveFamily(
                                  context,
                                  ref,
                                  membership,
                                  strings,
                                ),
                                onDelete: () => _confirmDeleteFamily(
                                  context,
                                  ref,
                                  membership,
                                  strings,
                                ),
                              ),
                            ),
                          ),
                          if (isHead) ...<Widget>[
                            const Divider(height: 1),
                            _SettingsActionTile(
                              key: const Key('settings_categories_tile'),
                              icon: Icons.category_outlined,
                              iconBg: const Color(0xFFEDE9FE),
                              iconFg: AppColors.indigoStart,
                              title: strings.categoryManagerTitle,
                              subtitle: strings.isBengali
                                  ? 'আয় ও খরচের ক্যাটাগরি যোগ বা পরিবর্তন'
                                  : 'Add, rename, or archive categories',
                              onTap: () => context.push('/settings/categories'),
                            ),
                            const Divider(height: 1),
                            _SettingsActionTile(
                              key: const Key('settings_month_lock_tile'),
                              icon: Icons.lock_clock_outlined,
                              iconBg: const Color(0xFFFEF3C7),
                              iconFg: const Color(0xFFD97706),
                              title: strings.monthLockTitle,
                              subtitle: strings.isBengali
                                  ? 'ধারাবাহিকভাবে মাসিক হিসাব লক করুন'
                                  : 'Sequentially lock or unlock months',
                              onTap: () => showBlurredModalSheet<void>(
                                context,
                                child: const _MonthLockSheet(),
                              ),
                            ),
                            const Divider(height: 1),
                            _SettingsActionTile(
                              key: const Key('settings_family_currency_tile'),
                              icon: Icons.tune_rounded,
                              iconBg: AppColors.transferSoft,
                              iconFg: AppColors.royalBlue,
                              title: strings.familyCurrencyTitle,
                              subtitle:
                                  '${membership.family.name} · $currencyBadgeText',
                              onTap: () => showBlurredModalSheet<void>(
                                context,
                                child: const _FamilyCurrencySheet(),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    if (isHead) ...<Widget>[
                      const SizedBox(height: 18),
                      Padding(
                        padding: const EdgeInsets.only(left: 4, bottom: 8),
                        child: Text(
                          strings.isBengali ? 'বিপজ্জনক এলাকা' : 'Danger Zone',
                          style: Theme.of(context).textTheme.labelLarge
                              ?.copyWith(color: AppColors.expenseRed),
                        ),
                      ),
                      Container(
                        decoration: AppTheme.elevatedCardDecoration(radius: 22),
                        child: _SettingsActionTile(
                          key: const Key('settings_reset_all_data_tile'),
                          icon: Icons.delete_forever_rounded,
                          iconBg: const Color(0xFFFEE2E2),
                          iconFg: AppColors.expenseRed,
                          title: strings.isBengali
                              ? 'সব ডেটা রিসেট করুন'
                              : 'Reset All Data',
                          subtitle: strings.isBengali
                              ? 'সকল অ্যাকাউন্ট, লেনদেন, বাজেট ও প্রকল্প মুছুন'
                              : 'Permanently erase all accounts & financial data',
                          onTap: () => _confirmAndResetAllData(
                            context,
                            ref,
                            membership.family.id,
                            strings,
                          ),
                        ),
                      ),
                    ],
                  ],
                  const SizedBox(height: 18),
                  Padding(
                    padding: const EdgeInsets.only(left: 4, bottom: 8),
                    child: Text(
                      strings.isBengali ? 'অ্যাপ পছন্দসমূহ' : 'App Preferences',
                      style: Theme.of(context).textTheme.labelLarge
                          ?.copyWith(color: AppColors.textSecondary),
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 8,
                    ),
                    decoration: AppTheme.elevatedCardDecoration(radius: 22),
                    child: Column(
                      children: <Widget>[
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          child: Row(
                            children: <Widget>[
                              Container(
                                width: 38,
                                height: 38,
                                decoration: BoxDecoration(
                                  color: AppColors.transferSoft,
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: const Icon(
                                  Icons.language_rounded,
                                  color: AppColors.indigoStart,
                                  size: 20,
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: <Widget>[
                                    Text(
                                      strings.isBengali
                                          ? 'ভাষা (English / বাংলা)'
                                          : 'Language (English / বাংলা)',
                                      style: Theme.of(context)
                                          .textTheme
                                          .titleMedium,
                                    ),
                                    Text(
                                      strings.isBengali
                                          ? 'সক্রিয়: বাংলা'
                                          : 'Active: English',
                                      style: Theme.of(context)
                                          .textTheme
                                          .labelSmall,
                                    ),
                                  ],
                                ),
                              ),
                              const LanguageTogglePill(
                                key: Key('settings_language_toggle'),
                              ),
                            ],
                          ),
                        ),
                        const Divider(height: 1),
                        InkWell(
                          key: const Key('settings_preferences_currency_tile'),
                          borderRadius: BorderRadius.circular(14),
                          onTap: isHead && membership != null
                              ? quickPickFamilyCurrency
                              : null,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 10),
                            child: Row(
                              children: <Widget>[
                                Container(
                                  width: 38,
                                  height: 38,
                                  alignment: Alignment.center,
                                  decoration: BoxDecoration(
                                    color: AppColors.incomeSoft,
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  child: matchedCurrency != null
                                      ? Text(
                                          matchedCurrency.flag,
                                          style: const TextStyle(fontSize: 18),
                                        )
                                      : const Icon(
                                          Icons.currency_exchange_rounded,
                                          color: AppColors.incomeGreen,
                                          size: 20,
                                        ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: <Widget>[
                                      Text(
                                        strings.currencyLabel,
                                        style: Theme.of(context)
                                            .textTheme
                                            .titleMedium,
                                      ),
                                      Text(
                                        isHead
                                            ? '$currencyBadgeText · ${matchedCurrency?.localizedName(locale) ?? ''}'
                                            : '$currencyBadgeText · ${strings.isBengali ? 'শুধু পরিবার প্রধান পরিবর্তনযোগ্য' : 'Managed by Family Head'}',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: Theme.of(context)
                                            .textTheme
                                            .labelSmall,
                                      ),
                                    ],
                                  ),
                                ),
                                if (isHead)
                                  const Icon(
                                    Icons.chevron_right_rounded,
                                    color: AppColors.textSecondary,
                                    size: 20,
                                  ),
                              ],
                            ),
                          ),
                        ),
                        const Divider(height: 1),
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 6),
                          child: Row(
                            children: <Widget>[
                              Container(
                                width: 38,
                                height: 38,
                                decoration: BoxDecoration(
                                  color: const Color(0xFFEDE9FE),
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: const Icon(
                                  Icons.visibility_off_outlined,
                                  color: AppColors.indigoStart,
                                  size: 20,
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Text(
                                  strings.isBengali
                                      ? 'ব্যালেন্স লুকান (Privacy Mode)'
                                      : 'Hide Balances (Privacy Mode)',
                                  style: Theme.of(context)
                                      .textTheme
                                      .titleMedium,
                                ),
                              ),
                              Switch(
                                key: const Key('settings_privacy_switch'),
                                value: hideBalances,
                                onChanged: (bool val) => ref
                                    .read(privacyHideBalancesProvider.notifier)
                                    .setHidden(val),
                              ),
                            ],
                          ),
                        ),
                        const Divider(height: 1),
                        _SettingsActionTile(
                          key: const Key('settings_notifications_inbox_tile'),
                          icon: Icons.notifications_none_rounded,
                          iconBg: const Color(0xFFE3F2EF),
                          iconFg: AppColors.indigoStart,
                          title: strings.isBengali
                              ? 'নোটিফিকেশন ইনবক্স'
                              : 'Notifications Inbox',
                          subtitle: strings.isBengali
                              ? 'অ্যাডমিন ঘোষণা ও আপডেট দেখুন'
                              : 'View announcements and alerts',
                          onTap: () => openAppRoute(
                            context,
                            '/notifications',
                            (_) => const NotificationsScreen(),
                          ),
                        ),
                        const Divider(height: 1),
                        _SettingsActionTile(
                          key: const Key('settings_check_update_tile'),
                          icon: Icons.system_update_rounded,
                          iconBg: AppColors.transferSoft,
                          iconFg: AppColors.indigoStart,
                          title: strings.isBengali
                              ? 'অ্যাপ আপডেট চেক করুন'
                              : 'Check for Updates',
                          subtitle: strings.isBengali
                              ? 'বর্তমান ভার্সন v$kAppVersionName · GitHub Releases'
                              : 'Current version v$kAppVersionName · GitHub Releases',
                          onTap: () async {
                            final AppUpdaterService updater =
                                ref.read(appUpdaterServiceProvider);
                            if (!updater.isSupported) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(
                                    strings.isBengali
                                        ? 'ওয়েব অ্যাপ স্বয়ংক্রিয়ভাবে আপডেট হয় (v$kAppVersionName)'
                                        : 'Web app updates automatically (v$kAppVersionName)',
                                  ),
                                ),
                              );
                              return;
                            }
                            final GitHubReleaseInfo? release =
                                await updater.fetchLatestRelease();
                            if (!context.mounted) {
                              return;
                            }
                            if (release != null &&
                                release.hasDirectApk &&
                                release.isNewerThan(kAppVersionName)) {
                              await showInAppUpdateDialog(
                                context,
                                versionName: release.versionName,
                                downloadUrl: release.apkDownloadUrl,
                                releaseNotes: release.releaseNotes,
                                apkFileName: release.apkName,
                                apkSizeBytes: release.apkSizeBytes > 0
                                    ? release.apkSizeBytes
                                    : null,
                              );
                            } else {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(
                                    strings.isBengali
                                        ? 'আপনার অ্যাপ সর্বশেষ ভার্সনে আছে (v$kAppVersionName)'
                                        : 'You are on the latest version (v$kAppVersionName)',
                                  ),
                                ),
                              );
                            }
                          },
                        ),
                        const Divider(height: 1),
                        _SettingsActionTile(
                          key: const Key('settings_push_notifications_tile'),
                          icon: Icons.notifications_active_outlined,
                          iconBg: AppColors.transferSoft,
                          iconFg: AppColors.indigoStart,
                          title: strings.isBengali
                              ? 'পুশ নোটিফিকেশন চালু করুন'
                              : 'Enable Push Notifications',
                          subtitle: strings.isBengali
                              ? (kIsWeb
                                  ? 'iPhone-এ হোম স্ক্রিন অ্যাপ থেকে অনুমতি দিন'
                                  : 'অ্যান্ড্রয়েডে তাৎক্ষণিক পুশ অ্যালার্ট পান')
                              : (kIsWeb
                                  ? 'Allow push on iPhone/iPad Home Screen PWA'
                                  : 'Receive instant FCM alerts on this device'),
                          onTap: () async {
                            final String vapid =
                                controlState?.config.webPushVapidKey ?? '';
                            final AuthorizationStatus status = await ref
                                .read(pushNotificationServiceProvider)
                                .requestPermissionAndRegister(
                                  ref.read(appControlRepositoryProvider),
                                  vapidKey: vapid,
                                  onNotificationReceived: () {
                                    ref.invalidate(myNotificationsProvider);
                                    ref.invalidate(appControlStateProvider);
                                  },
                                );
                            if (!context.mounted) {
                              return;
                            }
                            final bool ok =
                                status == AuthorizationStatus.authorized ||
                                    status == AuthorizationStatus.provisional;
                            ScaffoldMessenger.of(context)
                              ..hideCurrentSnackBar()
                              ..showSnackBar(
                                SnackBar(
                                  content: Text(
                                    ok
                                        ? (strings.isBengali
                                            ? 'পুশ নোটিফিকেশন সফলভাবে চালু হয়েছে!'
                                            : 'Push notifications enabled for this device!')
                                        : (strings.isBengali
                                            ? 'অনুমতি মেলেনি। iPhone-এ ব্রাউজার থেকে "Add to Home Screen" করে অ্যাপ খুলে চেষ্টা করুন।'
                                            : 'Permission denied or unavailable. On iPhone, open from Home Screen PWA and allow notifications.'),
                                  ),
                                  backgroundColor: ok
                                      ? AppColors.indigoStart
                                      : AppColors.expenseRed,
                                  behavior: SnackBarBehavior.floating,
                                ),
                              );
                          },
                        ),
                        const BudgetAlertsSwitchTile(),
                        const MemberLimitsSettingsTile(),
                        const AppLockSettingsTile(),
                        if (!kIsWeb &&
                            defaultTargetPlatform == TargetPlatform.android)
                          ...<Widget>[
                            const Divider(height: 1),
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 6),
                              child: Row(
                                children: <Widget>[
                                  Container(
                                    width: 38,
                                    height: 38,
                                    decoration: BoxDecoration(
                                      color: const Color(0xFFEDEBFB),
                                      borderRadius: BorderRadius.circular(12),
                                    ),
                                    child: const Icon(
                                      Icons.alarm_rounded,
                                      color: Color(0xFF5B4BC4),
                                      size: 20,
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: <Widget>[
                                        Text(
                                          strings.isBengali
                                              ? 'দৈনিক হিসাব রিমাইন্ডার'
                                              : 'Daily Expense Reminder',
                                          style: Theme.of(context)
                                              .textTheme
                                              .titleMedium,
                                        ),
                                        Text(
                                          strings.isBengali
                                              ? 'প্রতিদিন লোকাল রিমাইন্ডার পান'
                                              : 'Daily local reminder on this phone',
                                          style: Theme.of(context)
                                              .textTheme
                                              .labelSmall,
                                        ),
                                      ],
                                    ),
                                  ),
                                  Switch(
                                    key: const Key(
                                      'settings_daily_reminder_switch',
                                    ),
                                    value: dailyReminderEnabled,
                                    onChanged: (bool val) => ref
                                        .read(
                                          dailyReminderEnabledProvider.notifier,
                                        )
                                        .setEnabled(
                                          val,
                                          isBengali: strings.isBengali,
                                        ),
                                  ),
                                ],
                              ),
                            ),
                            const Divider(height: 1),
                            Builder(
                              builder: (BuildContext _) {
                                final bool listenerOn = ref
                                        .watch(bankListenerEnabledProvider)
                                        .value ??
                                    false;
                                final bool bn = strings.isBengali;
                                return Material(
                                  type: MaterialType.transparency,
                                  child: ListTile(
                                    key: const Key('settings_auto_bank_tile'),
                                    contentPadding: const EdgeInsets.symmetric(
                                      horizontal: 16,
                                      vertical: 4,
                                    ),
                                    leading: Container(
                                      width: 40,
                                      height: 40,
                                      decoration: BoxDecoration(
                                        color: listenerOn
                                            ? const Color(0xFFDCFCE7)
                                            : const Color(0xFFE0F2FE),
                                        borderRadius: BorderRadius.circular(12),
                                      ),
                                      child: Icon(
                                        Icons.bolt_rounded,
                                        color: listenerOn
                                            ? AppColors.incomeGreen
                                            : const Color(0xFF0369A1),
                                      ),
                                    ),
                                    title: Text(
                                      bn
                                          ? 'অটো ব্যাংক ও বিকাশ ডিটেক্টর'
                                          : 'Auto Bank & bKash Detector',
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                    subtitle: Text(
                                      listenerOn
                                          ? (bn
                                                ? 'চালু আছে · ১০০% অফলাইন ও প্রাইভেট'
                                                : 'Active · 100% offline & private')
                                          : (bn
                                                ? 'বিকাশ/ব্যাংক SMS এলে হোমে ১-ট্যাপ অ্যালার্ট পাবেন'
                                                : 'Detect bKash/bank alerts for 1-tap posting'),
                                      style: const TextStyle(fontSize: 12),
                                    ),
                                    trailing: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                        vertical: 5,
                                      ),
                                      decoration: BoxDecoration(
                                        color: listenerOn
                                            ? const Color(0xFFDCFCE7)
                                            : AppColors.indigoStart,
                                        borderRadius: BorderRadius.circular(10),
                                      ),
                                      child: Text(
                                        listenerOn
                                            ? (bn ? 'চালু ✓' : 'On ✓')
                                            : (bn ? 'চালু করুন' : 'Enable'),
                                        style: TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w700,
                                          color: listenerOn
                                              ? AppColors.incomeGreen
                                              : Colors.white,
                                        ),
                                      ),
                                    ),
                                    onTap: () async {
                                      await ref
                                          .read(bankNotificationServiceProvider)
                                          .openListenerSettings();
                                      ref.invalidate(bankListenerEnabledProvider);
                                    },
                                  ),
                                );
                              },
                            ),
                          ],
                          const Divider(height: 1),
                          Material(
                            type: MaterialType.transparency,
                            child: ListTile(
                              key: const Key('settings_iphone_shortcut_tile'),
                              leading: const Icon(
                                Icons.bolt_rounded,
                                color: AppColors.indigoStart,
                              ),
                              title: Text(
                                strings.isBengali
                                    ? '🍎 iPhone SMS শর্টকাট অটোমেশন'
                                    : '🍎 iPhone SMS Shortcut Automation',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 14,
                                ),
                              ),
                              subtitle: Text(
                                strings.isBengali
                                    ? 'কপি-পেস্ট ছাড়াই ব্যাংক/বিকাশ SMS থেকে অটো এন্ট্রি'
                                    : 'Auto-capture bank & bKash SMS via Apple Shortcuts',
                                style: const TextStyle(fontSize: 12),
                              ),
                              trailing: const Icon(Icons.chevron_right_rounded),
                              onTap: () {
                                Navigator.of(context).push<void>(
                                  MaterialPageRoute<void>(
                                    builder: (_) => const IphoneShortcutScreen(),
                                  ),
                                );
                              },
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 18),
                  OutlinedButton.icon(
                    key: const Key('settings_logout_button'),
                    onPressed: () => ref.read(authRepositoryProvider).signOut(),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(double.infinity, 52),
                      foregroundColor: AppColors.expenseRed,
                      side: BorderSide(
                        color: AppColors.expenseRed.withValues(alpha: 0.45),
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                      ),
                    ),
                    icon: const Icon(Icons.logout_rounded),
                    label: Text(strings.logout),
                  ),
                  const SizedBox(height: 8),
                  const Center(child: DeleteAccountButton()),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Confirmation word the Head must type before all financial data is erased.
const String kResetConfirmWord = 'RESET';

/// Invalidates every provider that renders ledger-derived data.
void invalidateAllFinancialData(WidgetRef ref) {
  invalidateAfterAccountMutation(ref);
  ref.invalidate(_currentMonthEntriesCountProvider);
  ref.invalidate(lockedMonthsProvider);
  ref.invalidate(monthlyBudgetsProvider);
  ref.invalidate(projectsOverviewProvider);
  ref.invalidate(shoppingListsProvider);
}

Future<void> _confirmAndResetAllData(
  BuildContext context,
  WidgetRef ref,
  String familyId,
  AppStrings strings,
) async {
  final bool? confirmed = await showDialog<bool>(
    context: context,
    builder: (BuildContext dialogContext) =>
        _ResetAllDataDialog(strings: strings),
  );
  if (confirmed != true || !context.mounted) {
    return;
  }

  final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
  try {
    await ref
        .read(assetsAndSettingsRepositoryProvider)
        .resetAllFinancialData(familyId);
    invalidateAllFinancialData(ref);
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            strings.isBengali
                ? 'সকল আর্থিক ডেটা মুছে ফেলা হয়েছে'
                : 'All financial data has been erased',
          ),
          behavior: SnackBarBehavior.floating,
        ),
      );
  } catch (error) {
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(mapHeadAdminError(error, strings)),
          backgroundColor: AppColors.expenseRed,
          behavior: SnackBarBehavior.floating,
        ),
      );
  }
}

/// Confirmation word the Head must type before the family is deleted.
const String kDeleteFamilyConfirmWord = 'DELETE';

String _mapMembershipError(Object error, AppStrings strings) {
  final String msg = error.toString();
  if (msg.contains('HEAD_HAS_MEMBERS')) {
    return strings.isBengali
        ? 'অন্য সদস্য থাকতে প্রধান বের হতে পারবেন না। আগে সদস্যদের সরান অথবা পরিবার ডিলিট করুন।'
        : 'The head cannot leave while other members remain. Remove them first or delete the family.';
  }
  return mapHeadAdminError(error, strings);
}

/// Leaves the current family; optionally continues to the QR scanner so the
/// user can join a different family straight away.
Future<void> _confirmLeaveFamily(
  BuildContext context,
  WidgetRef ref,
  ActiveFamilyContext membership,
  AppStrings strings, {
  bool thenScanQr = false,
}) async {
  final bool? confirmed = await showDialog<bool>(
    context: context,
    builder: (BuildContext dialogContext) => AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
      title: Text(
        strings.isBengali ? 'পরিবার থেকে বের হবেন?' : 'Leave this family?',
      ),
      content: Text(
        strings.isBengali
            ? 'আপনি "${membership.family.name}" পরিবারের সদস্যপদ হারাবেন এবং এর ডেটা আর দেখতে পারবেন না।${thenScanQr ? ' এরপর QR স্ক্যান করে নতুন পরিবারে যোগ দিতে পারবেন।' : ''}'
            : 'You will lose access to "${membership.family.name}" and its data.${thenScanQr ? ' Then you can scan a QR code to join a new family.' : ''}',
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: Text(strings.cancel),
        ),
        FilledButton(
          key: const Key('confirm_leave_family_button'),
          style: FilledButton.styleFrom(
            backgroundColor: AppColors.expenseRed,
            minimumSize: const Size(100, 42),
          ),
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: Text(strings.isBengali ? 'বের হয়ে যান' : 'Leave'),
        ),
      ],
    ),
  );
  if (confirmed != true || !context.mounted) {
    return;
  }
  await _runLeaveOrDelete(
    context,
    ref,
    strings,
    action: (FamilyMembershipRepository repo) =>
        repo.leaveFamily(membership.family.id),
    thenScanQr: thenScanQr,
  );
}

Future<void> _confirmDeleteFamily(
  BuildContext context,
  WidgetRef ref,
  ActiveFamilyContext membership,
  AppStrings strings,
) async {
  final bool? confirmed = await showDialog<bool>(
    context: context,
    builder: (BuildContext dialogContext) => _DeleteFamilyDialog(
      strings: strings,
      familyName: membership.family.name,
    ),
  );
  if (confirmed != true || !context.mounted) {
    return;
  }
  await _runLeaveOrDelete(
    context,
    ref,
    strings,
    action: (FamilyMembershipRepository repo) =>
        repo.deleteFamily(membership.family.id),
  );
}

Future<void> _runLeaveOrDelete(
  BuildContext context,
  WidgetRef ref,
  AppStrings strings, {
  required Future<void> Function(FamilyMembershipRepository repo) action,
  bool thenScanQr = false,
}) async {
  final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
  final GoRouter router = GoRouter.of(context);
  final ProviderContainer container = ProviderScope.containerOf(context);
  try {
    await action(container.read(familyMembershipRepositoryProvider));
    container.invalidate(currentMembershipProvider);
    container.invalidate(familyLedgerMetadataProvider);
    container.invalidate(_currentMonthEntriesCountProvider);
    container.invalidate(dashboardSummaryProvider);
    container.invalidate(monthlyReportProvider);
    container.invalidate(periodReportProvider);
    // Wait for the membership to resolve to "none" so the router guard lands
    // on /setup before we optionally continue to the scanner.
    await container.read(currentMembershipProvider.future);
    router.go(thenScanQr ? '/setup/scan-qr' : '/setup');
  } catch (error) {
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(_mapMembershipError(error, strings)),
          backgroundColor: AppColors.expenseRed,
          behavior: SnackBarBehavior.floating,
        ),
      );
  }
}

class _DeleteFamilyDialog extends StatefulWidget {
  const _DeleteFamilyDialog({required this.strings, required this.familyName});

  final AppStrings strings;
  final String familyName;

  @override
  State<_DeleteFamilyDialog> createState() => _DeleteFamilyDialogState();
}

class _DeleteFamilyDialogState extends State<_DeleteFamilyDialog> {
  final TextEditingController _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final AppStrings strings = widget.strings;
    final bool matches = _controller.text.trim() == kDeleteFamilyConfirmWord;
    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
      title: Text(strings.isBengali ? 'পরিবার ডিলিট?' : 'Delete family?'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            strings.isBengali
                ? '"${widget.familyName}" পরিবার, সকল সদস্য, অ্যাকাউন্ট, লেনদেন, বাজেট ও প্রকল্প সবার জন্য স্থায়ীভাবে মুছে যাবে। এটি আর ফেরানো যাবে না।'
                : '"${widget.familyName}" with all members, accounts, transactions, budgets and projects will be permanently deleted for everyone. This cannot be undone.',
          ),
          const SizedBox(height: 14),
          TextField(
            key: const Key('delete_family_confirm_input'),
            controller: _controller,
            autofocus: true,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              labelText: strings.isBengali
                  ? 'নিশ্চিত করতে $kDeleteFamilyConfirmWord লিখুন'
                  : 'Type $kDeleteFamilyConfirmWord to confirm',
            ),
          ),
        ],
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(strings.cancel),
        ),
        FilledButton(
          key: const Key('confirm_delete_family_button'),
          style: FilledButton.styleFrom(
            backgroundColor: AppColors.expenseRed,
            minimumSize: const Size(100, 42),
          ),
          onPressed: matches ? () => Navigator.of(context).pop(true) : null,
          child: Text(strings.isBengali ? 'ডিলিট করুন' : 'Delete'),
        ),
      ],
    );
  }
}

class _ResetAllDataDialog extends StatefulWidget {
  const _ResetAllDataDialog({required this.strings});

  final AppStrings strings;

  @override
  State<_ResetAllDataDialog> createState() => _ResetAllDataDialogState();
}

class _ResetAllDataDialogState extends State<_ResetAllDataDialog> {
  final TextEditingController _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final AppStrings strings = widget.strings;
    final bool matches = _controller.text.trim() == kResetConfirmWord;
    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
      title: Text(strings.isBengali ? 'সব ডেটা রিসেট?' : 'Reset all data?'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            strings.isBengali
                ? 'সকল লেনদেন, অ্যাকাউন্ট, মাসিক লক, বাজেট, প্রকল্প ও শপিং লিস্ট স্থায়ীভাবে মুছে যাবে। আয়-ব্যয়ের ক্যাটাগরি ও সদস্যরা থাকবে। এটি আর ফেরানো যাবে না।'
                : 'All transactions, accounts, month locks, budgets, projects and shopping lists will be permanently deleted. Income/expense categories and members are kept. This cannot be undone.',
          ),
          const SizedBox(height: 14),
          TextField(
            key: const Key('reset_confirm_input'),
            controller: _controller,
            autofocus: true,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              labelText: strings.isBengali
                  ? 'নিশ্চিত করতে $kResetConfirmWord লিখুন'
                  : 'Type $kResetConfirmWord to confirm',
            ),
          ),
        ],
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(strings.cancel),
        ),
        FilledButton(
          key: const Key('confirm_reset_all_data_button'),
          style: FilledButton.styleFrom(
            backgroundColor: AppColors.expenseRed,
            minimumSize: const Size(100, 42),
          ),
          onPressed: matches ? () => Navigator.of(context).pop(true) : null,
          child: Text(strings.isBengali ? 'সব মুছুন' : 'Erase All'),
        ),
      ],
    );
  }
}

class _NavyFamilyProfileCard extends StatelessWidget {
  const _NavyFamilyProfileCard({
    required this.familyName,
    required this.memberName,
    required this.isHead,
    required this.activeMembersCount,
    required this.activeAccountsCount,
    required this.monthlyEntriesCount,
    required this.locale,
    required this.strings,
  });

  final String familyName;
  final String memberName;
  final bool isHead;
  final int activeMembersCount;
  final int activeAccountsCount;
  final int monthlyEntriesCount;
  final AppLocale locale;
  final AppStrings strings;

  @override
  Widget build(BuildContext context) {
    final String roleLabel = strings.isBengali
        ? (isHead ? 'পরিবার প্রধান' : 'সদস্য')
        : (isHead ? 'Family Head' : 'Member');

    return Container(
      key: const Key('settings_navy_header'),
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: AppColors.navyHeader,
        borderRadius: BorderRadius.circular(22),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: AppColors.navyHeader.withValues(alpha: 0.22),
            blurRadius: 22,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(15),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.18),
                  ),
                ),
                child: const Icon(
                  Icons.home_work_rounded,
                  color: Colors.white,
                  size: 24,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      familyName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                      ),
                    ),
                    const SizedBox(height: 5),
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: <Widget>[
                        if (memberName.isNotEmpty)
                          Text(
                            memberName,
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w500,
                              color: Colors.white.withValues(alpha: 0.85),
                            ),
                          ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: isHead
                                ? AppColors.indigoStart
                                : Colors.white.withValues(alpha: 0.16),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            roleLabel,
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          Row(
            children: <Widget>[
              Expanded(
                child: _NavyStatTile(
                  label: strings.statsMembers,
                  value: PaisaFormatter.toLocalizedDigits(
                    activeMembersCount.toString(),
                    locale,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _NavyStatTile(
                  label: strings.statsAccounts,
                  value: PaisaFormatter.toLocalizedDigits(
                    activeAccountsCount.toString(),
                    locale,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _NavyStatTile(
                  label: strings.isBengali
                      ? 'এই মাসের এন্ট্রি'
                      : 'Monthly Entries',
                  value: PaisaFormatter.toLocalizedDigits(
                    monthlyEntriesCount.toString(),
                    locale,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _NavyStatTile extends StatelessWidget {
  const _NavyStatTile({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            value,
            style: const TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w700,
              color: Colors.white,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w500,
              color: Colors.white.withValues(alpha: 0.72),
            ),
          ),
        ],
      ),
    );
  }
}

class _SettingsActionTile extends StatelessWidget {
  const _SettingsActionTile({
    super.key,
    required this.icon,
    required this.iconBg,
    required this.iconFg,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final Color iconBg;
  final Color iconFg;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(22),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: Row(
          children: <Widget>[
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: iconBg,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(icon, color: iconFg, size: 20),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    title,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: AppColors.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppColors.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 6),
            const Icon(
              Icons.chevron_right_rounded,
              color: AppColors.textSecondary,
              size: 20,
            ),
          ],
        ),
      ),
    );
  }
}

class _MembersManagementSheet extends ConsumerStatefulWidget {
  const _MembersManagementSheet({
    required this.onJoinOther,
    required this.onLeave,
    required this.onDelete,
  });

  final VoidCallback onJoinOther;
  final VoidCallback onLeave;
  final VoidCallback onDelete;

  @override
  ConsumerState<_MembersManagementSheet> createState() =>
      _MembersManagementSheetState();
}

class _MembersManagementSheetState
    extends ConsumerState<_MembersManagementSheet> {
  String? _removingMemberId;
  String? _errorMessage;

  void _closeThen(VoidCallback action) {
    Navigator.of(context).pop();
    action();
  }

  Future<void> _confirmRemove(FamilyMember member, AppStrings strings) async {
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) {
        return AlertDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(22),
          ),
          title: Text(strings.removeMember),
          content: Text(
            strings.isBengali
                ? '${member.displayName}-কে পরিবার থেকে অপসারণ করবেন? তার পূর্বের হিসাব ও অ্যাকাউন্টগুলো সংরক্ষিত থাকবে।'
                : 'Remove ${member.displayName} from the family? Their historical entries and accounts will remain intact.',
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: Text(strings.cancel),
            ),
            FilledButton(
              key: const Key('confirm_remove_member_button'),
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.expenseRed,
                minimumSize: const Size(100, 42),
              ),
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: Text(strings.confirm),
            ),
          ],
        );
      },
    );

    if (confirmed != true || !mounted) {
      return;
    }

    setState(() {
      _removingMemberId = member.id;
      _errorMessage = null;
    });

    try {
      await ref
          .read(assetsAndSettingsRepositoryProvider)
          .removeFamilyMember(member.id);
      ref.invalidate(familyLedgerMetadataProvider);
      ref.invalidate(dashboardSummaryProvider);
      ref.invalidate(monthlyReportProvider);
      ref.invalidate(periodReportProvider);
      if (mounted) {
        setState(() => _removingMemberId = null);
      }
    } catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _removingMemberId = null;
        _errorMessage = mapHeadAdminError(error, strings);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final AppLocale locale = ref.watch(appLocaleProvider);
    final AppStrings strings = AppStrings.of(locale);
    final ActiveFamilyContext? membership = ref
        .watch(currentMembershipProvider)
        .value;
    final AsyncValue<FamilyLedgerMetadata> metadataAsync = ref.watch(
      familyLedgerMetadataProvider,
    );

    final List<FamilyMember> members =
        metadataAsync.value?.members ?? const <FamilyMember>[];
    final List<FamilyMember> active = members
        .where((FamilyMember m) => m.isActive)
        .toList();
    final List<FamilyMember> former = members
        .where((FamilyMember m) => !m.isActive)
        .toList();

    return _AdminModalContainer(
      title: strings.membersListTitle,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          _SettingsActionTile(
            key: const Key('settings_join_other_family_tile'),
            icon: Icons.qr_code_scanner_rounded,
            iconBg: AppColors.transferSoft,
            iconFg: AppColors.royalBlue,
            title: strings.isBengali
                ? 'ক্যামেরায় QR স্ক্যান করে নতুন পরিবারে যোগ দিন'
                : 'Join another family (scan QR)',
            subtitle: strings.isBengali
                ? 'বর্তমান পরিবার ছেড়ে নতুন পরিবারে যোগ দিন'
                : 'Leave this family and join a new one',
            onTap: () => _closeThen(widget.onJoinOther),
          ),
          const Divider(height: 1),
          _SettingsActionTile(
            key: const Key('settings_leave_family_tile'),
            icon: Icons.logout_rounded,
            iconBg: const Color(0xFFFEF3C7),
            iconFg: const Color(0xFFD97706),
            title: strings.isBengali
                ? 'পরিবার থেকে বের হয়ে যান'
                : 'Leave family',
            subtitle: strings.isBengali
                ? 'আপনার সদস্যপদ বাতিল হবে, পরিবারের ডেটা থাকবে'
                : 'Your membership ends; family data stays',
            onTap: () => _closeThen(widget.onLeave),
          ),
          if (membership != null && membership.member.isHead) ...<Widget>[
            const Divider(height: 1),
            _SettingsActionTile(
              key: const Key('settings_delete_family_tile'),
              icon: Icons.delete_forever_rounded,
              iconBg: const Color(0xFFFEE2E2),
              iconFg: AppColors.expenseRed,
              title: strings.isBengali ? 'পরিবার ডিলিট করুন' : 'Delete family',
              subtitle: strings.isBengali
                  ? 'পরিবার ও সকল ডেটা সবার জন্য স্থায়ীভাবে মুছুন'
                  : 'Permanently erase the family and all data for everyone',
              onTap: () => _closeThen(widget.onDelete),
            ),
          ],
          const Divider(height: 24),
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Text(
              strings.isBengali ? 'পরিবারের সদস্যরা' : 'Family Members',
              style: Theme.of(context).textTheme.labelLarge,
            ),
          ),
          if (_errorMessage != null) ...<Widget>[
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(
                _errorMessage!,
                style: const TextStyle(
                  color: AppColors.expenseRed,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
          if (metadataAsync.isLoading && !metadataAsync.hasValue)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 28),
              child: Center(
                child: CircularProgressIndicator(color: AppColors.indigoStart),
              ),
            )
          else ...<Widget>[
            ...active.map((FamilyMember m) {
              final bool canRemove =
                  membership != null &&
                  membership.member.isHead &&
                  m.id != membership.member.id &&
                  m.role == MemberRole.member;
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Row(
                  children: <Widget>[
                    CircleAvatar(
                      radius: 18,
                      backgroundColor: AppColors.transferSoft,
                      child: Text(
                        m.displayName.isNotEmpty
                            ? m.displayName.characters.first
                            : '?',
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          color: AppColors.indigoStart,
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            m.displayName,
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                              color: AppColors.textPrimary,
                            ),
                          ),
                          Text(
                            strings.isBengali
                                ? (m.isHead ? 'পরিবার প্রধান' : 'সদস্য')
                                : (m.isHead ? 'Family Head' : 'Member'),
                            style: Theme.of(context).textTheme.labelSmall,
                          ),
                        ],
                      ),
                    ),
                    if (canRemove)
                      TextButton(
                        key: Key('remove_member_${m.id}'),
                        onPressed: _removingMemberId != null
                            ? null
                            : () => _confirmRemove(m, strings),
                        style: TextButton.styleFrom(
                          foregroundColor: AppColors.expenseRed,
                        ),
                        child: Text(strings.removeMember),
                      ),
                  ],
                ),
              );
            }),
            if (former.isNotEmpty) ...<Widget>[
              const Divider(height: 20),
              Text(
                strings.isBengali ? 'প্রাক্তন সদস্য' : 'Former Members',
                style: Theme.of(context).textTheme.labelSmall,
              ),
              const SizedBox(height: 6),
              ...former.map(
                (FamilyMember m) => Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Row(
                    children: <Widget>[
                      Expanded(
                        child: Text(
                          '${m.displayName} ${strings.formerMemberTag}',
                          style: const TextStyle(
                            color: AppColors.textSecondary,
                            fontSize: 14,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ],
        ],
      ),
    );
  }
}

class _MonthLockSheet extends ConsumerStatefulWidget {
  const _MonthLockSheet();

  @override
  ConsumerState<_MonthLockSheet> createState() => _MonthLockSheetState();
}

class _MonthLockSheetState extends ConsumerState<_MonthLockSheet> {
  late String _firstLockCandidate;
  bool _isSubmitting = false;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    final DateTime now = DateTime.now();
    _firstLockCandidate =
        '${now.year.toString().padLeft(4, '0')}-${now.month.toString().padLeft(2, '0')}';
  }

  void _shiftCandidate(int delta) {
    final List<String> parts = _firstLockCandidate.split('-');
    final int y = int.tryParse(parts[0]) ?? DateTime.now().year;
    final int m = int.tryParse(parts[1]) ?? DateTime.now().month;
    final DateTime shifted = DateTime(y, m + delta, 1);
    setState(() {
      _firstLockCandidate =
          '${shifted.year.toString().padLeft(4, '0')}-${shifted.month.toString().padLeft(2, '0')}';
    });
  }

  Future<void> _toggleLock({
    required String familyId,
    required String yearMonth,
    required bool lock,
    required AppStrings strings,
  }) async {
    if (_isSubmitting) {
      return;
    }
    setState(() {
      _isSubmitting = true;
      _errorMessage = null;
    });

    try {
      await ref
          .read(assetsAndSettingsRepositoryProvider)
          .toggleMonthLock(
            familyId: familyId,
            yearMonth: yearMonth,
            lock: lock,
          );
      ref.invalidate(lockedMonthsProvider);
      invalidateAfterAccountMutation(ref);
      if (mounted) {
        setState(() => _isSubmitting = false);
      }
    } catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _isSubmitting = false;
        _errorMessage = mapHeadAdminError(error, strings);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final AppLocale locale = ref.watch(appLocaleProvider);
    final AppStrings strings = AppStrings.of(locale);
    final ActiveFamilyContext? membership = ref
        .watch(currentMembershipProvider)
        .value;
    final AsyncValue<FamilyLockSummary> locksAsync = ref.watch(
      lockedMonthsProvider,
    );

    return _AdminModalContainer(
      title: strings.monthLockTitle,
      child: membership == null
          ? Text(strings.genericError)
          : locksAsync.when(
              loading: () => const Padding(
                padding: EdgeInsets.symmetric(vertical: 28),
                child: Center(
                  child: CircularProgressIndicator(
                    color: AppColors.indigoStart,
                  ),
                ),
              ),
              error: (Object err, StackTrace _) => Column(
                children: <Widget>[
                  Text(mapHeadAdminError(err, strings)),
                  const SizedBox(height: 12),
                  FilledButton(
                    onPressed: () => ref.invalidate(lockedMonthsProvider),
                    child: Text(strings.retry),
                  ),
                ],
              ),
              data: (FamilyLockSummary summary) {
                final String? latest = summary.latestLockedYearMonth;
                final String targetLockMonth =
                    summary.nextSequentialYearMonth ?? _firstLockCandidate;

                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: AppColors.canvasTop,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: AppColors.borderSubtle),
                      ),
                      child: Row(
                        children: <Widget>[
                          const Icon(
                            Icons.lock_outline_rounded,
                            color: AppColors.indigoStart,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                                Text(
                                  strings.isBengali
                                      ? 'সর্বশেষ লক করা মাস'
                                      : 'Latest Locked Month',
                                  style: Theme.of(context).textTheme.labelSmall,
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  latest != null
                                      ? strings.formatMonthYear(latest)
                                      : (strings.isBengali
                                            ? 'এখনো কোনো মাস লক করা হয়নি'
                                            : 'No months locked yet'),
                                  style: Theme.of(context)
                                      .textTheme
                                      .titleMedium,
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (latest == null) ...<Widget>[
                      const SizedBox(height: 12),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: <Widget>[
                          IconButton(
                            key: const Key('lock_month_prev'),
                            onPressed: _isSubmitting
                                ? null
                                : () => _shiftCandidate(-1),
                            icon: const Icon(Icons.chevron_left_rounded),
                          ),
                          Text(
                            strings.formatMonthYear(_firstLockCandidate),
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          IconButton(
                            key: const Key('lock_month_next'),
                            onPressed: _isSubmitting
                                ? null
                                : () => _shiftCandidate(1),
                            icon: const Icon(Icons.chevron_right_rounded),
                          ),
                        ],
                      ),
                    ],
                    if (_errorMessage != null) ...<Widget>[
                      const SizedBox(height: 10),
                      Text(
                        _errorMessage!,
                        style: const TextStyle(
                          color: AppColors.expenseRed,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                    const SizedBox(height: 16),
                    FilledButton.icon(
                      key: const Key('lock_next_month_button'),
                      onPressed: _isSubmitting
                          ? null
                          : () => _toggleLock(
                              familyId: membership.family.id,
                              yearMonth: targetLockMonth,
                              lock: true,
                              strings: strings,
                            ),
                      icon: const Icon(Icons.lock_rounded, size: 18),
                      label: Text(
                        strings.isBengali
                            ? '${strings.formatMonthYear(targetLockMonth)} লক করুন'
                            : 'Lock ${strings.formatMonthYear(targetLockMonth)}',
                      ),
                    ),
                    if (latest != null) ...<Widget>[
                      const SizedBox(height: 10),
                      OutlinedButton.icon(
                        key: const Key('unlock_latest_month_button'),
                        onPressed: _isSubmitting
                            ? null
                            : () => _toggleLock(
                                familyId: membership.family.id,
                                yearMonth: latest,
                                lock: false,
                                strings: strings,
                              ),
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size(double.infinity, 48),
                          foregroundColor: AppColors.expenseRed,
                          side: BorderSide(
                            color: AppColors.expenseRed.withValues(alpha: 0.45),
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(16),
                          ),
                        ),
                        icon: const Icon(Icons.lock_open_rounded, size: 18),
                        label: Text(
                          strings.isBengali
                              ? 'সর্বশেষ লক খুলুন (${strings.formatMonthYear(latest)})'
                              : 'Unlock Latest (${strings.formatMonthYear(latest)})',
                        ),
                      ),
                    ],
                  ],
                );
              },
            ),
    );
  }
}

class _FamilyCurrencySheet extends ConsumerStatefulWidget {
  const _FamilyCurrencySheet();

  @override
  ConsumerState<_FamilyCurrencySheet> createState() =>
      _FamilyCurrencySheetState();
}

class _FamilyCurrencySheetState extends ConsumerState<_FamilyCurrencySheet> {
  late final TextEditingController _nameController;
  late final TextEditingController _codeController;
  late final TextEditingController _symbolController;
  bool _initialized = false;
  bool _isSubmitting = false;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController();
    _codeController = TextEditingController();
    _symbolController = TextEditingController();
  }

  @override
  void dispose() {
    _nameController.dispose();
    _codeController.dispose();
    _symbolController.dispose();
    super.dispose();
  }

  Future<void> _pickCurrency(AppLocale locale) async {
    if (_isSubmitting) {
      return;
    }
    final WorldCurrency? picked = await showWorldCurrencyPicker(
      context,
      selectedCode: _codeController.text.trim(),
      locale: locale,
    );
    if (picked != null && mounted) {
      setState(() {
        _codeController.text = picked.code;
        _symbolController.text = picked.symbol;
        _errorMessage = null;
      });
    }
  }

  Future<void> _submit(Family family, AppStrings strings) async {
    if (_isSubmitting) {
      return;
    }
    final String name = _nameController.text.trim();
    final String code = _codeController.text.trim();
    final String symbol = _symbolController.text.trim();
    if (name.isEmpty || code.isEmpty || symbol.isEmpty) {
      setState(() {
        _errorMessage = strings.isBengali
            ? 'পরিবারের নাম, কারেন্সি কোড ও চিহ্ন লিখুন'
            : 'Family name, currency code, and symbol are required';
      });
      return;
    }

    setState(() {
      _isSubmitting = true;
      _errorMessage = null;
    });

    try {
      await ref
          .read(assetsAndSettingsRepositoryProvider)
          .updateFamilySettings(
            familyId: family.id,
            name: name,
            currencyCode: code,
            currencySymbol: symbol,
          );
      ref.invalidate(currentMembershipProvider);
      ref.invalidate(dashboardSummaryProvider);
      ref.invalidate(monthlyReportProvider);
      ref.invalidate(periodReportProvider);
      if (mounted) {
        Navigator.of(context).pop();
      }
    } catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _isSubmitting = false;
        _errorMessage = mapHeadAdminError(error, strings);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final AppLocale locale = ref.watch(appLocaleProvider);
    final AppStrings strings = AppStrings.of(locale);
    final ActiveFamilyContext? membership = ref
        .watch(currentMembershipProvider)
        .value;

    if (!_initialized && membership != null) {
      _initialized = true;
      _nameController.text = membership.family.name;
      _codeController.text = membership.family.currencyCode;
      _symbolController.text = membership.family.currencySymbol;
    }

    return _AdminModalContainer(
      title: strings.familyCurrencyTitle,
      child: membership == null
          ? Text(strings.genericError)
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                TextField(
                  key: const Key('family_name_edit_input'),
                  controller: _nameController,
                  decoration: InputDecoration(
                    labelText: strings.familyNameLabel,
                  ),
                ),
                const SizedBox(height: 14),
                Text(
                  strings.currencyLabel,
                  style: Theme.of(context).textTheme.labelSmall,
                ),
                const SizedBox(height: 8),
                WorldCurrencySelectorCard(
                  key: const Key('settings_currency_selector'),
                  currencyCode: _codeController.text,
                  currencySymbol: _symbolController.text,
                  locale: locale,
                  enabled: !_isSubmitting,
                  onTap: () => _pickCurrency(locale),
                ),
                const SizedBox(height: 12),
                Text(
                  strings.isBengali
                      ? 'অথবা কাস্টম কোড ও চিহ্ন লিখুন'
                      : 'Or enter custom code & symbol',
                  style: Theme.of(context).textTheme.labelSmall,
                ),
                const SizedBox(height: 6),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: TextField(
                        key: const Key('currency_code_input'),
                        controller: _codeController,
                        onChanged: (_) => setState(() {}),
                        decoration: InputDecoration(
                          labelText: strings.isBengali
                              ? 'কারেন্সি কোড'
                              : 'Currency Code',
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: TextField(
                        key: const Key('currency_symbol_input'),
                        controller: _symbolController,
                        onChanged: (_) => setState(() {}),
                        decoration: InputDecoration(
                          labelText: strings.isBengali ? 'চিহ্ন' : 'Symbol',
                        ),
                      ),
                    ),
                  ],
                ),
                if (_errorMessage != null) ...<Widget>[
                  const SizedBox(height: 10),
                  Text(
                    _errorMessage!,
                    style: const TextStyle(
                      color: AppColors.expenseRed,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
                const SizedBox(height: 18),
                FilledButton(
                  key: const Key('save_family_settings_button'),
                  onPressed: _isSubmitting
                      ? null
                      : () => _submit(membership.family, strings),
                  child: Text(strings.save),
                ),
              ],
            ),
    );
  }
}

class _AdminModalContainer extends StatelessWidget {
  const _AdminModalContainer({required this.title, required this.child});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final double bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    final double maxHeight = MediaQuery.sizeOf(context).height * 0.9;

    return Material(
      color: Colors.transparent,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: Container(
          decoration: const BoxDecoration(
            color: AppColors.cardWhite,
            borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
          ),
          padding: EdgeInsets.only(bottom: bottomInset),
          child: SafeArea(
            top: false,
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 22),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Center(
                    child: Container(
                      width: 40,
                      height: 4,
                      decoration: BoxDecoration(
                        color: AppColors.borderSubtle,
                        borderRadius: BorderRadius.circular(999),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text(title, style: Theme.of(context).textTheme.titleLarge),
                  const SizedBox(height: 16),
                  child,
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
