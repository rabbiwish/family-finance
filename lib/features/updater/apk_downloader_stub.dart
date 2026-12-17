import 'github_release_models.dart';

bool get isAndroidInAppUpdaterSupported => false;

Future<GitHubReleaseInfo?> fetchLatestGitHubRelease({
  String apiUrl = kGitHubLatestReleaseApi,
}) async =>
    null;

Future<String> downloadApkWithProgress({
  required String url,
  required String fileName,
  required void Function(int receivedBytes, int totalBytes) onProgress,
}) {
  throw UnsupportedError('In-app APK download is only supported on Android');
}

Future<String> triggerAndroidApkInstall(String filePath) {
  throw UnsupportedError('In-app APK install is only supported on Android');
}
