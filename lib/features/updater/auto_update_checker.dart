import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../admin_control/app_control_models.dart';
import '../admin_control/app_control_repository.dart';
import 'app_updater_provider.dart';
import 'github_release_models.dart';
import 'update_download_dialog.dart';

/// Automatically prompts Android users once per app session when a newer
/// GitHub Release APK is available.
class AutoUpdateCheckerHost extends ConsumerStatefulWidget {
  const AutoUpdateCheckerHost({
    super.key,
    required this.child,
    this.currentVersionName = kAppVersionName,
  });

  final Widget child;
  final String currentVersionName;

  /// Resets the session guard for widget tests.
  @visibleForTesting
  static void resetSessionPromptForTest() {
    _AutoUpdateCheckerHostState._promptedTagThisSession = null;
  }

  @override
  ConsumerState<AutoUpdateCheckerHost> createState() =>
      _AutoUpdateCheckerHostState();
}

class _AutoUpdateCheckerHostState extends ConsumerState<AutoUpdateCheckerHost> {
  static String? _promptedTagThisSession;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      _maybePrompt(ref.read(latestGitHubReleaseProvider).value);
    });
  }

  void _maybePrompt(GitHubReleaseInfo? release) {
    if (!mounted || release == null) {
      return;
    }
    if (!release.hasDirectApk ||
        !release.isNewerThan(widget.currentVersionName)) {
      return;
    }
    if (_promptedTagThisSession == release.tagName) {
      return;
    }
    // Skip duplicate dialog if Force Update gate is already blocking the screen.
    final AppControlState? controlState =
        ref.read(appControlStateProvider).value;
    if (controlState != null &&
        controlState.config.hasForceUpdate &&
        !controlState.isAdmin) {
      return;
    }

    _promptedTagThisSession = release.tagName;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      showInAppUpdateDialog(
        context,
        versionName: release.versionName,
        downloadUrl: release.apkDownloadUrl,
        releaseNotes: release.releaseNotes,
        apkFileName: release.apkName,
        apkSizeBytes: release.apkSizeBytes > 0 ? release.apkSizeBytes : null,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<AsyncValue<GitHubReleaseInfo?>>(
      latestGitHubReleaseProvider,
      (AsyncValue<GitHubReleaseInfo?>? _, AsyncValue<GitHubReleaseInfo?> next) {
        _maybePrompt(next.value);
      },
    );
    return widget.child;
  }
}
