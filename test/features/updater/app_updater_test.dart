import 'dart:async';

import 'package:family_finance/core/l10n/app_strings.dart';
import 'package:family_finance/core/supabase/supabase_client_provider.dart';
import 'package:family_finance/features/admin_control/app_control_models.dart';
import 'package:family_finance/features/admin_control/app_control_repository.dart';
import 'package:family_finance/features/admin_control/remote_control_gate.dart';
import 'package:family_finance/features/updater/app_updater_provider.dart';
import 'package:family_finance/features/updater/auto_update_checker.dart';
import 'package:family_finance/features/updater/github_release_models.dart';
import 'package:family_finance/features/updater/update_download_dialog.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _FixedLocaleNotifier extends AppLocaleNotifier {
  _FixedLocaleNotifier(this._locale);

  final AppLocale _locale;

  @override
  AppLocale build() => _locale;
}

class _FakeAppUpdaterService implements AppUpdaterService {
  _FakeAppUpdaterService({
    this.installResult = 'STARTED',
    this.downloadCompleter,
  });

  String installResult;
  Completer<String>? downloadCompleter;

  int downloadCount = 0;
  int installCount = 0;
  String? lastInstalledPath;
  void Function(int receivedBytes, int totalBytes)? lastProgressCallback;

  @override
  bool get isSupported => true;

  @override
  Future<GitHubReleaseInfo?> fetchLatestRelease() async => null;

  @override
  Future<String> downloadApk({
    required String url,
    required String fileName,
    required void Function(int receivedBytes, int totalBytes) onProgress,
  }) async {
    downloadCount += 1;
    lastProgressCallback = onProgress;
    if (downloadCompleter != null) {
      return downloadCompleter!.future;
    }
    onProgress(5 * 1024 * 1024, 10 * 1024 * 1024);
    onProgress(10 * 1024 * 1024, 10 * 1024 * 1024);
    return '/cache/updates/$fileName';
  }

  @override
  Future<String> installApk(String filePath) async {
    installCount += 1;
    lastInstalledPath = filePath;
    return installResult;
  }
}

void main() {
  group('GitHubReleaseInfo & semver helpers', () {
    test('compareSemver compares versions accurately and strips prefixes/build',
        () {
      expect(normalizeVersionName('v1.1.1+12'), '1.1.1');
      expect(compareSemver('v1.1.1', '1.1.0'), greaterThan(0));
      expect(compareSemver('1.2.0', '1.1.9'), greaterThan(0));
      expect(compareSemver('1.1.1+12', 'v1.1.1'), equals(0));
      expect(compareSemver('1.0.9', '1.1.0'), lessThan(0));
    });

    test('fromGitHubJson picks the .apk asset and ignores non-APK assets', () {
      final GitHubReleaseInfo? info = GitHubReleaseInfo.fromGitHubJson(
        <String, dynamic>{
          'tag_name': 'v1.2.0',
          'name': 'Family Finance v1.2.0',
          'body': '- Auto-update from GitHub Releases\n- Faster sync',
          'html_url':
              'https://github.com/rabbiwish/family-finance/releases/tag/v1.2.0',
          'assets': <Map<String, dynamic>>[
            <String, dynamic>{
              'name': 'checksums.txt',
              'browser_download_url':
                  'https://github.com/rabbiwish/family-finance/releases/download/v1.2.0/checksums.txt',
              'size': 256,
            },
            <String, dynamic>{
              'name': 'family-finance-1.2.0.apk',
              'browser_download_url':
                  'https://github.com/rabbiwish/family-finance/releases/download/v1.2.0/family-finance-1.2.0.apk',
              'size': 52428800,
            },
          ],
        },
      );

      expect(info, isNotNull);
      expect(info!.versionName, '1.2.0');
      expect(info.hasDirectApk, isTrue);
      expect(info.apkName, 'family-finance-1.2.0.apk');
      expect(info.apkSizeBytes, 52428800);
      expect(info.isNewerThan('1.1.1'), isTrue);
      expect(info.isNewerThan('1.2.0'), isFalse);
    });
  });

  group('showInAppUpdateDialog', () {
    testWidgets('shows live download progress and triggers installer',
        (WidgetTester tester) async {
      final Completer<String> completer = Completer<String>();
      final _FakeAppUpdaterService service = _FakeAppUpdaterService(
        downloadCompleter: completer,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appLocaleProvider.overrideWith(
              () => _FixedLocaleNotifier(AppLocale.en),
            ),
            appUpdaterServiceProvider.overrideWithValue(service),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (BuildContext context) => FilledButton(
                  onPressed: () {
                    showInAppUpdateDialog(
                      context,
                      versionName: '1.2.0',
                      downloadUrl:
                          'https://github.com/rabbiwish/family-finance/releases/download/v1.2.0/family-finance-1.2.0.apk',
                      releaseNotes: 'Bug fixes and speed improvements',
                      apkFileName: 'family-finance-1.2.0.apk',
                      apkSizeBytes: 10 * 1024 * 1024,
                    );
                  },
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('in_app_update_dialog')), findsOneWidget);
      expect(
        find.byKey(const Key('dismiss_in_app_update_button')),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const Key('start_in_app_update_button')));
      await tester.pump();

      expect(find.byKey(const Key('update_progress_bar')), findsOneWidget);

      service.lastProgressCallback?.call(5 * 1024 * 1024, 10 * 1024 * 1024);
      await tester.pump();
      expect(find.textContaining('50%'), findsOneWidget);

      completer.complete('/cache/updates/family-finance-1.2.0.apk');
      await tester.pumpAndSettle();

      expect(service.downloadCount, 1);
      expect(service.installCount, 1);
      expect(
        service.lastInstalledPath,
        '/cache/updates/family-finance-1.2.0.apk',
      );
      expect(
        find.byKey(const Key('update_installer_opened_notice')),
        findsOneWidget,
      );
    });

    testWidgets(
        'handles NEEDS_PERMISSION and retries install without re-downloading',
        (WidgetTester tester) async {
      final _FakeAppUpdaterService service = _FakeAppUpdaterService(
        installResult: 'NEEDS_PERMISSION',
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appLocaleProvider.overrideWith(
              () => _FixedLocaleNotifier(AppLocale.en),
            ),
            appUpdaterServiceProvider.overrideWithValue(service),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (BuildContext context) => FilledButton(
                  onPressed: () {
                    showInAppUpdateDialog(
                      context,
                      versionName: '1.2.0',
                      downloadUrl:
                          'https://github.com/rabbiwish/family-finance/releases/download/v1.2.0/family-finance-1.2.0.apk',
                      isForceUpdate: true,
                    );
                  },
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      // Force update hides the dismiss ("Later") button.
      expect(find.byKey(const Key('dismiss_in_app_update_button')), findsNothing);

      await tester.tap(find.byKey(const Key('start_in_app_update_button')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('update_permission_notice')), findsOneWidget);
      expect(service.downloadCount, 1);
      expect(service.installCount, 1);

      service.installResult = 'STARTED';
      await tester.tap(find.byKey(const Key('retry_install_apk_button')));
      await tester.pumpAndSettle();

      expect(service.downloadCount, 1);
      expect(service.installCount, 2);
      expect(
        find.byKey(const Key('update_installer_opened_notice')),
        findsOneWidget,
      );
    });
  });

  group('SoftUpdateBanner & AutoUpdateCheckerHost', () {
    const GitHubReleaseInfo newerRelease = GitHubReleaseInfo(
      tagName: 'v9.9.9',
      versionName: '9.9.9',
      releaseNotes: 'New auto-update release',
      htmlUrl: 'https://github.com/rabbiwish/family-finance/releases/tag/v9.9.9',
      apkDownloadUrl:
          'https://github.com/rabbiwish/family-finance/releases/download/v9.9.9/family-finance-9.9.9.apk',
      apkName: 'family-finance-9.9.9.apk',
      apkSizeBytes: 50 * 1024 * 1024,
    );

    testWidgets(
        'SoftUpdateBanner appears for newer GitHub Release even if remote config has no soft update',
        (WidgetTester tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            latestGitHubReleaseProvider.overrideWith(
              (Ref ref) async => newerRelease,
            ),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: SoftUpdateBanner(
                config: AppRemoteConfig.defaults(),
                isBengali: false,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('soft_update_banner')), findsOneWidget);
      expect(find.textContaining('9.9.9'), findsOneWidget);
    });

    testWidgets('AutoUpdateCheckerHost prompts once for newer release',
        (WidgetTester tester) async {
      AutoUpdateCheckerHost.resetSessionPromptForTest();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appLocaleProvider.overrideWith(
              () => _FixedLocaleNotifier(AppLocale.en),
            ),
            appControlStateProvider.overrideWith(
              (Ref ref) async => AppControlState.defaults(),
            ),
            latestGitHubReleaseProvider.overrideWith(
              (Ref ref) async => newerRelease,
            ),
          ],
          child: const MaterialApp(
            home: AutoUpdateCheckerHost(
              currentVersionName: '1.1.0',
              child: Scaffold(body: Text('Home')),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('in_app_update_dialog')), findsOneWidget);
      expect(find.textContaining('v9.9.9'), findsOneWidget);
    });

    testWidgets('AutoUpdateCheckerHost stays silent when already up to date',
        (WidgetTester tester) async {
      AutoUpdateCheckerHost.resetSessionPromptForTest();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appLocaleProvider.overrideWith(
              () => _FixedLocaleNotifier(AppLocale.en),
            ),
            appControlStateProvider.overrideWith(
              (Ref ref) async => AppControlState.defaults(),
            ),
            latestGitHubReleaseProvider.overrideWith(
              (Ref ref) async => newerRelease,
            ),
          ],
          child: const MaterialApp(
            home: AutoUpdateCheckerHost(
              currentVersionName: '9.9.9',
              child: Scaffold(body: Text('Home')),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('in_app_update_dialog')), findsNothing);
    });
  });
}
