import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import 'github_release_models.dart';

const MethodChannel _updaterChannel =
    MethodChannel('com.familyfinance/app_updater');

bool get isAndroidInAppUpdaterSupported => !kIsWeb && Platform.isAndroid;

Future<GitHubReleaseInfo?> fetchLatestGitHubRelease({
  String apiUrl = kGitHubLatestReleaseApi,
}) async {
  final HttpClient client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 10);
  try {
    final HttpClientRequest request = await client.getUrl(Uri.parse(apiUrl));
    request.headers.set(HttpHeaders.acceptHeader, 'application/vnd.github+json');
    request.headers.set(HttpHeaders.userAgentHeader, 'FamilyFinanceApp');
    final HttpClientResponse response =
        await request.close().timeout(const Duration(seconds: 12));
    if (response.statusCode != 200) {
      return null;
    }
    final String body = await response.transform(utf8.decoder).join();
    final dynamic decoded = jsonDecode(body);
    if (decoded is! Map) {
      return null;
    }
    return GitHubReleaseInfo.fromGitHubJson(Map<String, dynamic>.from(decoded));
  } catch (_) {
    return null;
  } finally {
    client.close(force: true);
  }
}

Future<String> downloadApkWithProgress({
  required String url,
  required String fileName,
  required void Function(int receivedBytes, int totalBytes) onProgress,
}) async {
  final Directory tempDir = await getTemporaryDirectory();
  final Directory updatesDir = Directory('${tempDir.path}/updates');
  if (!updatesDir.existsSync()) {
    await updatesDir.create(recursive: true);
  }

  final String safeName =
      fileName.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
  final File targetFile = File('${updatesDir.path}/$safeName');
  final File partFile = File('${updatesDir.path}/$safeName.part');

  if (partFile.existsSync()) {
    await partFile.delete();
  }

  final HttpClient client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 15);
  IOSink? sink;
  try {
    final HttpClientRequest request = await client.getUrl(Uri.parse(url));
    request.followRedirects = true;
    request.maxRedirects = 8;
    request.headers.set(HttpHeaders.userAgentHeader, 'FamilyFinanceApp');

    final HttpClientResponse response = await request.close();
    if (response.statusCode != 200) {
      throw HttpException('Download failed (HTTP ${response.statusCode})');
    }

    final int totalBytes =
        response.contentLength > 0 ? response.contentLength : 0;
    int receivedBytes = 0;
    sink = partFile.openWrite();

    await for (final List<int> chunk in response) {
      sink.add(chunk);
      receivedBytes += chunk.length;
      onProgress(receivedBytes, totalBytes);
    }

    await sink.flush();
    await sink.close();
    sink = null;

    if (targetFile.existsSync()) {
      await targetFile.delete();
    }
    await partFile.rename(targetFile.path);
    return targetFile.path;
  } catch (_) {
    await sink?.close();
    if (partFile.existsSync()) {
      try {
        await partFile.delete();
      } catch (_) {}
    }
    rethrow;
  } finally {
    client.close(force: true);
  }
}

Future<String> triggerAndroidApkInstall(String filePath) async {
  final String? status = await _updaterChannel.invokeMethod<String>(
    'installApk',
    <String, dynamic>{'path': filePath},
  );
  return status ?? 'STARTED';
}
