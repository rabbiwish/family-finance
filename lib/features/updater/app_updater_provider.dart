import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'apk_downloader.dart';
import 'github_release_models.dart';

/// Injectable service for checking GitHub Releases and installing APK updates.
abstract class AppUpdaterService {
  bool get isSupported;

  Future<GitHubReleaseInfo?> fetchLatestRelease();

  Future<String> downloadApk({
    required String url,
    required String fileName,
    required void Function(int receivedBytes, int totalBytes) onProgress,
  });

  Future<String> installApk(String filePath);
}

class DefaultAppUpdaterService implements AppUpdaterService {
  const DefaultAppUpdaterService();

  @override
  bool get isSupported => isAndroidInAppUpdaterSupported;

  @override
  Future<GitHubReleaseInfo?> fetchLatestRelease() {
    if (!isSupported) {
      return Future<GitHubReleaseInfo?>.value(null);
    }
    return fetchLatestGitHubRelease();
  }

  @override
  Future<String> downloadApk({
    required String url,
    required String fileName,
    required void Function(int receivedBytes, int totalBytes) onProgress,
  }) =>
      downloadApkWithProgress(
        url: url,
        fileName: fileName,
        onProgress: onProgress,
      );

  @override
  Future<String> installApk(String filePath) =>
      triggerAndroidApkInstall(filePath);
}

final Provider<AppUpdaterService> appUpdaterServiceProvider =
    Provider<AppUpdaterService>(
  (Ref ref) => const DefaultAppUpdaterService(),
);

/// Fetches the latest published GitHub Release on Android (returns `null` on Web/offline).
final FutureProvider<GitHubReleaseInfo?> latestGitHubReleaseProvider =
    FutureProvider<GitHubReleaseInfo?>(
  (Ref ref) => ref.watch(appUpdaterServiceProvider).fetchLatestRelease(),
  retry: (int _, Object _) => null,
);
