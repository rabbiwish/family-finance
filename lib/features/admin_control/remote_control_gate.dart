import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/supabase/supabase_client_provider.dart';
import '../../core/theme/app_theme.dart';
import '../auth/auth_repository.dart';
import '../updater/app_updater_provider.dart';
import '../updater/github_release_models.dart';
import '../updater/update_download_dialog.dart';
import 'app_control_models.dart';
import 'app_control_repository.dart';

/// Root governance gate rendered via `MaterialApp.router(builder: ...)`.
/// Enforces Maintenance Mode, Account Suspension, and Force Update rules
/// dynamically without requiring an app rebuild.
class RemoteControlGate extends ConsumerWidget {
  const RemoteControlGate({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AsyncValue<AppControlState> stateAsync = ref.watch(
      appControlStateProvider,
    );
    final AppControlState? state = stateAsync.value;
    if (state == null) {
      return child;
    }

    final AppLocale locale = ref.watch(appLocaleProvider);
    final bool isBn = locale == AppLocale.bn;
    final AppRemoteConfig config = state.config;

    // 1. Account suspension takes priority (cannot bypass unless super admin).
    if (state.userAccess.isSuspended && !state.isAdmin) {
      return _GateScaffold(
        key: const Key('suspended_gate_screen'),
        icon: Icons.block_rounded,
        iconBg: AppColors.expenseSoft,
        iconColor: AppColors.expenseRed,
        title: isBn ? 'অ্যাকাউন্ট সাময়িকভাবে স্থগিত' : 'Account Suspended',
        message: (state.userAccess.suspendReason ?? '').trim().isNotEmpty
            ? state.userAccess.suspendReason!.trim()
            : (isBn
                ? 'অ্যাডমিন আপনার অ্যাকাউন্টের অ্যাক্সেস সাময়িকভাবে বন্ধ করেছেন। সহায়তার জন্য পরিবারের প্রধান বা অ্যাডমিনের সাথে যোগাযোগ করুন।'
                : 'Your account access has been temporarily suspended by an administrator. Please contact support.'),
        primaryLabel: isBn ? 'সাইন আউট করুন' : 'Sign Out',
        onPrimaryTap: () => ref.read(authRepositoryProvider).signOut(),
        secondaryLabel: isBn ? 'আবার যাচাই করুন' : 'Check Again',
        onSecondaryTap: () => ref.invalidate(appControlStateProvider),
      );
    }

    // 2. Maintenance Mode blocks regular users while allowing super admins through.
    if (config.maintenanceMode && !state.isAdmin) {
      return _GateScaffold(
        key: const Key('maintenance_gate_screen'),
        icon: Icons.engineering_rounded,
        iconBg: const Color(0xFFFEF3C7),
        iconColor: const Color(0xFFD97706),
        title: isBn ? config.maintenanceTitleBn : config.maintenanceTitleEn,
        message: isBn
            ? config.maintenanceMessageBn
            : config.maintenanceMessageEn,
        primaryLabel: isBn ? 'পুনরায় চেষ্টা করুন' : 'Retry',
        onPrimaryTap: () => ref.invalidate(appControlStateProvider),
      );
    }

    // 3. Force Update gate when native APK build < minSupportedBuild.
    if (config.hasForceUpdate && !state.isAdmin) {
      final GitHubReleaseInfo? ghRelease =
          ref.watch(latestGitHubReleaseProvider).value;
      final String resolvedUrl = config.updateUrl.trim().toLowerCase().contains('.apk')
          ? config.updateUrl.trim()
          : (ghRelease?.hasDirectApk == true
              ? ghRelease!.apkDownloadUrl
              : config.updateUrl.trim());
      final String resolvedVersion =
          ghRelease != null && ghRelease.isNewerThan(config.latestVersionName)
              ? ghRelease.versionName
              : config.latestVersionName;
      return _GateScaffold(
        key: const Key('force_update_gate_screen'),
        icon: Icons.system_update_rounded,
        iconBg: const Color(0xFFE3F2EF),
        iconColor: AppColors.indigoStart,
        title: isBn ? 'নতুন আপডেট প্রয়োজন' : 'App Update Required',
        message: isBn
            ? 'নতুন ফিচার ও নিরাপত্তার জন্য অনুগ্রহ করে ভার্সন $resolvedVersion ডাউনলোড ও ইনস্টল করুন।'
            : 'Please update to Family Finance v$resolvedVersion to continue using the app.',
        primaryLabel: isBn
            ? 'এখনই আপডেট করুন (v$resolvedVersion)'
            : 'Update Now (v$resolvedVersion)',
        onPrimaryTap: () {
          if (resolvedUrl.toLowerCase().contains('.apk')) {
            showInAppUpdateDialog(
              context,
              versionName: resolvedVersion,
              downloadUrl: resolvedUrl,
              releaseNotes: ghRelease?.releaseNotes ?? '',
              apkFileName:
                  ghRelease?.apkName ?? 'family-finance-$resolvedVersion.apk',
              apkSizeBytes:
                  ghRelease != null && ghRelease.apkSizeBytes > 0
                      ? ghRelease.apkSizeBytes
                      : null,
              isForceUpdate: true,
            );
          } else {
            _launchExternalUrl(resolvedUrl);
          }
        },
        secondaryLabel: isBn ? 'চেক করুন' : 'Check Again',
        onSecondaryTap: () {
          ref.invalidate(appControlStateProvider);
          ref.invalidate(latestGitHubReleaseProvider);
        },
      );
    }

    // Admin bypass strip when maintenance mode is active so owner never locks out.
    if (config.maintenanceMode && state.isAdmin) {
      return Column(
        children: <Widget>[
          Material(
            key: const Key('maintenance_admin_bypass_banner'),
            color: const Color(0xFFD97706),
            child: SafeArea(
              bottom: false,
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 5,
                ),
                child: Text(
                  isBn
                      ? 'মেইনটেন্যান্স মোড চালু আছে (Super Admin Bypass)'
                      : 'Maintenance Mode Active (Admin Bypass)',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          ),
          Expanded(child: child),
        ],
      );
    }

    return child;
  }
}

class _GateScaffold extends StatelessWidget {
  const _GateScaffold({
    super.key,
    required this.icon,
    required this.iconBg,
    required this.iconColor,
    required this.title,
    required this.message,
    required this.primaryLabel,
    required this.onPrimaryTap,
    this.secondaryLabel,
    this.onSecondaryTap,
  });

  final IconData icon;
  final Color iconBg;
  final Color iconColor;
  final String title;
  final String message;
  final String primaryLabel;
  final VoidCallback onPrimaryTap;
  final String? secondaryLabel;
  final VoidCallback? onSecondaryTap;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Container(
        decoration: AppTheme.canvasBackgroundDecoration,
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: Container(
                  padding: const EdgeInsets.all(24),
                  decoration: AppTheme.elevatedCardDecoration(radius: 24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Container(
                        width: 68,
                        height: 68,
                        decoration: BoxDecoration(
                          color: iconBg,
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Icon(icon, color: iconColor, size: 34),
                      ),
                      const SizedBox(height: 18),
                      Text(
                        title,
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      const SizedBox(height: 10),
                      Text(
                        message,
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                      const SizedBox(height: 22),
                      SizedBox(
                        width: double.infinity,
                        child: ElevatedButton(
                          onPressed: onPrimaryTap,
                          child: Text(primaryLabel),
                        ),
                      ),
                      if (secondaryLabel != null &&
                          onSecondaryTap != null) ...<Widget>[
                        const SizedBox(height: 10),
                        TextButton(
                          onPressed: onSecondaryTap,
                          child: Text(secondaryLabel!),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Top dashboard banner controlled live from Super Admin Panel.
class RemoteAnnouncementBanner extends StatelessWidget {
  const RemoteAnnouncementBanner({
    super.key,
    required this.config,
    required this.isBengali,
  });

  final AppRemoteConfig config;
  final bool isBengali;

  @override
  Widget build(BuildContext context) {
    if (!config.announcementEnabled) {
      return const SizedBox.shrink();
    }

    final String title = isBengali && config.announcementTitleBn.trim().isNotEmpty
        ? config.announcementTitleBn.trim()
        : config.announcementTitleEn.trim();
    final String body = isBengali && config.announcementBodyBn.trim().isNotEmpty
        ? config.announcementBodyBn.trim()
        : config.announcementBodyEn.trim();

    if (title.isEmpty && body.isEmpty) {
      return const SizedBox.shrink();
    }

    final (Color bg, Color fg, Color border, IconData icon) =
        switch (config.announcementType) {
      AnnouncementType.success => (
          const Color(0xFFECFDF5),
          const Color(0xFF047857),
          const Color(0xFFA7F3D0),
          Icons.campaign_rounded,
        ),
      AnnouncementType.warning => (
          const Color(0xFFFFFBEB),
          const Color(0xFFB45309),
          const Color(0xFFFDE68A),
          Icons.warning_amber_rounded,
        ),
      AnnouncementType.info => (
          const Color(0xFFE6F4F1),
          AppColors.indigoStart,
          const Color(0xFF99F6E4),
          Icons.notifications_active_rounded,
        ),
    };

    return Container(
      key: const Key('remote_announcement_banner'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: border),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.8),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, color: fg, size: 20),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                if (title.isNotEmpty)
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: fg,
                    ),
                  ),
                if (body.isNotEmpty) ...<Widget>[
                  if (title.isNotEmpty) const SizedBox(height: 3),
                  Text(
                    body,
                    style: TextStyle(
                      fontSize: 12.5,
                      height: 1.4,
                      color: fg.withValues(alpha: 0.92),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Optional soft-update prompt banner shown when either `app_remote_config` or
/// GitHub Releases advertises a newer Android version.
class SoftUpdateBanner extends ConsumerStatefulWidget {
  const SoftUpdateBanner({
    super.key,
    required this.config,
    required this.isBengali,
  });

  final AppRemoteConfig config;
  final bool isBengali;

  @override
  ConsumerState<SoftUpdateBanner> createState() => _SoftUpdateBannerState();
}

class _SoftUpdateBannerState extends ConsumerState<SoftUpdateBanner> {
  bool _dismissed = false;

  @override
  Widget build(BuildContext context) {
    final GitHubReleaseInfo? ghRelease =
        ref.watch(latestGitHubReleaseProvider).value;
    final bool hasGitHubUpdate = ghRelease != null &&
        ghRelease.hasDirectApk &&
        ghRelease.isNewerThan(kAppVersionName);

    if (_dismissed || (!widget.config.hasSoftUpdate && !hasGitHubUpdate)) {
      return const SizedBox.shrink();
    }

    final String versionLabel =
        hasGitHubUpdate ? ghRelease.versionName : widget.config.latestVersionName;
    final String downloadUrl = hasGitHubUpdate
        ? ghRelease.apkDownloadUrl
        : widget.config.updateUrl;

    return Container(
      key: const Key('soft_update_banner'),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: AppTheme.elevatedCardDecoration(radius: 18),
      child: Row(
        children: <Widget>[
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: const Color(0xFFE3F2EF),
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Icon(
              Icons.system_update_alt_rounded,
              color: AppColors.indigoStart,
              size: 20,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  widget.isBengali
                      ? 'নতুন আপডেট পাওয়া যাচ্ছে (v$versionLabel)'
                      : 'Update available (v$versionLabel)',
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textPrimary,
                  ),
                ),
                Text(
                  widget.isBengali
                      ? 'এক ক্লিকে অ্যাপের ভেতর থেকেই আপডেট করুন'
                      : 'Tap Update to download and install in-app',
                  style: const TextStyle(
                    fontSize: 11.5,
                    color: AppColors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          TextButton(
            key: const Key('soft_update_action_button'),
            onPressed: () {
              if (downloadUrl.toLowerCase().contains('.apk')) {
                showInAppUpdateDialog(
                  context,
                  versionName: versionLabel,
                  downloadUrl: downloadUrl,
                  releaseNotes: ghRelease?.releaseNotes ?? '',
                  apkFileName:
                      ghRelease?.apkName ?? 'family-finance-$versionLabel.apk',
                  apkSizeBytes:
                      ghRelease != null && ghRelease.apkSizeBytes > 0
                          ? ghRelease.apkSizeBytes
                          : null,
                );
              } else {
                _launchExternalUrl(downloadUrl);
              }
            },
            child: Text(widget.isBengali ? 'আপডেট' : 'Update'),
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            onPressed: () => setState(() => _dismissed = true),
            icon: const Icon(Icons.close, size: 18),
          ),
        ],
      ),
    );
  }
}

Future<void> _launchExternalUrl(String rawUrl) async {
  final Uri? uri = Uri.tryParse(rawUrl.trim());
  if (uri == null) {
    return;
  }
  await launchUrl(uri, mode: LaunchMode.externalApplication);
}
