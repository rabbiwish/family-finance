import 'dart:convert';
import 'dart:typed_data';

import 'package:family_finance/core/cache/local_cache_service.dart';
import 'package:family_finance/core/l10n/app_strings.dart';
import 'package:family_finance/core/models/accounting_models.dart';
import 'package:family_finance/core/supabase/supabase_client_provider.dart';
import 'package:family_finance/features/backup/backup_repository.dart';
import 'package:family_finance/features/backup/backup_screen.dart';
import 'package:family_finance/features/onboarding/onboarding_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Failing extends InMemoryBackupRepository {
  _Failing({required super.copies, required super.sample});

  String? previewError;
  String? restoreError;

  @override
  Future<RestorePreview> preview(String familyId, BackupSource source) async =>
      previewError == null ? sample : throw StateError(previewError!);

  @override
  Future<void> restore(String familyId, BackupSource source) async {
    if (restoreError != null) throw StateError(restoreError!);
    await super.restore(familyId, source);
  }
}

_Failing _repo({bool same = false}) => _Failing(
  copies: <BackupCopy>[
    BackupCopy(
      id: 'b1',
      kind: BackupKind.nightly,
      createdAt: DateTime(2026, 12, 27, 3),
      entries: 12,
      accounts: 3,
    ),
  ],
  sample: RestorePreview(
    createdAt: DateTime(2026, 12, 27, 3),
    same: same,
    goingAwayCount: same ? 0 : 130,
    goingAway: same
        ? const <RestoreEntry>[]
        : <RestoreEntry>[
            RestoreEntry(
              date: DateTime(2026, 12, 28),
              title: 'Later entry',
              amountPaisa: 50000,
              txKind: 'EXPENSE',
            ),
          ],
  ),
);

Future<void> _pump(
  WidgetTester tester,
  BackupRepository repo, {
  MemberRole role = MemberRole.head,
  Uint8List? file,
  List<String>? shared,
}) async {
  tester.view.physicalSize = const Size(360, 1200);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues(<String, Object>{});
  final LocalCacheService cache = LocalCacheService(
    await SharedPreferences.getInstance(),
  );
  await cache.setLocale(AppLocale.bn);
  await tester.pumpWidget(
    ProviderScope(
      key: UniqueKey(),
      overrides: [
        supabaseClientProvider.overrideWithValue(null),
        localCacheServiceProvider.overrideWithValue(cache),
        currentMembershipProvider.overrideWith(
          (Ref ref) async => ActiveFamilyContext(
            family: const Family(
              id: 'f',
              name: 'Test',
              currencyCode: 'BDT',
              currencySymbol: '৳',
            ),
            member: FamilyMember(
              id: 'm',
              familyId: 'f',
              userId: 'u',
              displayName: 'Me',
              role: role,
            ),
          ),
        ),
        backupRepositoryProvider.overrideWithValue(repo),
        backupFilePickerProvider.overrideWithValue(() async => file),
        backupShareProvider.overrideWithValue(
          (Uint8List bytes, String name) async => shared?.add(name),
        ),
      ],
      child: const MaterialApp(home: BackupScreen()),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, String key) async {
  await tester.tap(find.byKey(Key(key)));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('a copy is previewed, confirmed and then restored', (
    WidgetTester tester,
  ) async {
    final _Failing repo = _repo();
    await _pump(tester, repo);
    await _tap(tester, 'backup_copy_b1');
    expect(find.text('Later entry'), findsOneWidget);
    expect(find.textContaining('১৩০টি'), findsOneWidget);
    expect(find.textContaining('আরও ১২৯টি'), findsOneWidget);
    expect(repo.restored, isEmpty);

    await _tap(tester, 'restore_button');
    expect(repo.restored, isEmpty);
    await _tap(tester, 'confirm_restore_button');
    expect(repo.restored.single.id, 'b1');
    expect(find.byType(RestorePreviewScreen), findsNothing);
    expect(find.textContaining('হিসাব ফেরানো হয়েছে'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a failed restore says the data is unchanged', (
    WidgetTester tester,
  ) async {
    final _Failing repo = _repo()..restoreError = 'RESTORE_MISMATCH';
    await _pump(tester, repo);
    await _tap(tester, 'backup_copy_b1');
    await _tap(tester, 'restore_button');
    await _tap(tester, 'confirm_restore_button');
    expect(find.byType(RestorePreviewScreen), findsOneWidget);
    expect(find.textContaining('যেমন ছিল তেমনই আছে'), findsOneWidget);
  });

  testWidgets('nothing to restore means no button', (
    WidgetTester tester,
  ) async {
    await _pump(tester, _repo(same: true));
    await _tap(tester, 'backup_copy_b1');
    expect(find.byKey(const Key('restore_button')), findsNothing);
  });

  testWidgets('files: a good one opens, others are explained', (
    WidgetTester tester,
  ) async {
    final Uint8List good = Uint8List.fromList(
      utf8.encode('{"format":"family-finance-backup","version":2}'),
    );
    final _Failing repo = _repo();
    await _pump(tester, repo, file: good);
    await _tap(tester, 'backup_pick_file');
    await _tap(tester, 'restore_button');
    await _tap(tester, 'confirm_restore_button');
    expect(repo.restored.single.file?['version'], 2);

    await _pump(tester, _repo(), file: Uint8List.fromList(<int>[0xff, 1, 2]));
    await _tap(tester, 'backup_pick_file');
    expect(find.textContaining('ব্যাকআপ ফাইল নয়'), findsOneWidget);
    expect(find.byType(RestorePreviewScreen), findsNothing);

    await _pump(
      tester,
      _repo()..previewError = 'BACKUP_OLD_FORMAT',
      file: good,
    );
    await _tap(tester, 'backup_pick_file');
    expect(find.textContaining('পুরোনো ভার্সনের'), findsOneWidget);
    expect(find.byKey(const Key('restore_button')), findsNothing);
  });

  testWidgets('the file is shared with a dated name; members see nothing', (
    WidgetTester tester,
  ) async {
    final List<String> shared = <String>[];
    await _pump(tester, _repo(), shared: shared);
    await _tap(tester, 'backup_save_file');
    expect(shared.single, startsWith('family-finance-backup-'));

    await _pump(tester, _repo(), role: MemberRole.member);
    expect(find.byKey(const Key('backup_save_file')), findsNothing);
    expect(find.byKey(const Key('backup_copy_b1')), findsNothing);
  });
}
