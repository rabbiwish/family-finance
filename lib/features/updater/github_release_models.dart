import 'package:flutter/foundation.dart';

/// Public GitHub repository hosting Family Finance APK releases.
const String kGitHubReleasesRepo = 'rabbiwish/family-finance';

/// GitHub Releases REST API endpoint for the latest published release.
const String kGitHubLatestReleaseApi =
    'https://api.github.com/repos/$kGitHubReleasesRepo/releases/latest';

/// Normalizes a release tag or version string (e.g., `v1.1.1+12` -> `1.1.1`).
String normalizeVersionName(String raw) {
  String cleaned = raw.trim();
  if (cleaned.startsWith('v') || cleaned.startsWith('V')) {
    cleaned = cleaned.substring(1).trim();
  }
  final int plusIdx = cleaned.indexOf('+');
  if (plusIdx != -1) {
    cleaned = cleaned.substring(0, plusIdx).trim();
  }
  final int dashIdx = cleaned.indexOf('-');
  if (dashIdx != -1) {
    cleaned = cleaned.substring(0, dashIdx).trim();
  }
  return cleaned;
}

/// Compares two semantic version strings (`a` vs `b`).
/// Returns `> 0` when `a` is newer, `0` when equal, `< 0` when older.
int compareSemver(String a, String b) {
  final List<int> pa = _parseVersionParts(a);
  final List<int> pb = _parseVersionParts(b);
  final int len = pa.length > pb.length ? pa.length : pb.length;
  for (int i = 0; i < len; i++) {
    final int va = i < pa.length ? pa[i] : 0;
    final int vb = i < pb.length ? pb[i] : 0;
    if (va != vb) {
      return va.compareTo(vb);
    }
  }
  return 0;
}

List<int> _parseVersionParts(String raw) {
  final String normalized = normalizeVersionName(raw);
  if (normalized.isEmpty) {
    return const <int>[0, 0, 0];
  }
  return normalized
      .split('.')
      .map((String part) => int.tryParse(part.trim()) ?? 0)
      .toList();
}

/// Parsed metadata for a published GitHub Release with an Android APK asset.
@immutable
class GitHubReleaseInfo {
  const GitHubReleaseInfo({
    required this.tagName,
    required this.versionName,
    required this.releaseNotes,
    required this.apkName,
    required this.apkDownloadUrl,
    required this.apkSizeBytes,
    required this.htmlUrl,
    this.publishedAt,
  });

  final String tagName;
  final String versionName;
  final String releaseNotes;
  final String apkName;
  final String apkDownloadUrl;
  final int apkSizeBytes;
  final String htmlUrl;
  final DateTime? publishedAt;

  bool get hasDirectApk =>
      apkDownloadUrl.trim().isNotEmpty &&
      apkDownloadUrl.toLowerCase().contains('.apk');

  bool isNewerThan(String currentVersionName) =>
      compareSemver(versionName, currentVersionName) > 0;

  /// Parses GitHub's `/releases/latest` JSON response. Returns `null` when
  /// the release has no tag or no `.apk` asset attached.
  static GitHubReleaseInfo? fromGitHubJson(Map<String, dynamic> json) {
    final String tag = (json['tag_name'] as String?)?.trim() ?? '';
    if (tag.isEmpty) {
      return null;
    }

    final List<dynamic> assets =
        (json['assets'] as List<dynamic>?) ?? const <dynamic>[];
    Map<String, dynamic>? apkAsset;
    for (final dynamic raw in assets) {
      if (raw is! Map) {
        continue;
      }
      final Map<String, dynamic> asset = Map<String, dynamic>.from(raw);
      final String name = (asset['name'] as String?) ?? '';
      final String downloadUrl = (asset['browser_download_url'] as String?) ?? '';
      if (name.toLowerCase().endsWith('.apk') && downloadUrl.isNotEmpty) {
        apkAsset = asset;
        break;
      }
    }

    if (apkAsset == null) {
      return null;
    }

    final String version = normalizeVersionName(tag);
    final String? publishedRaw = json['published_at'] as String?;

    return GitHubReleaseInfo(
      tagName: tag,
      versionName: version.isEmpty ? tag : version,
      releaseNotes: ((json['body'] as String?) ?? '').trim(),
      apkName: (apkAsset['name'] as String?) ?? 'family-finance-$version.apk',
      apkDownloadUrl: (apkAsset['browser_download_url'] as String?) ?? '',
      apkSizeBytes: (apkAsset['size'] as num?)?.toInt() ?? 0,
      htmlUrl: (json['html_url'] as String?) ?? '',
      publishedAt: publishedRaw != null
          ? DateTime.tryParse(publishedRaw)?.toUtc()
          : null,
    );
  }
}
