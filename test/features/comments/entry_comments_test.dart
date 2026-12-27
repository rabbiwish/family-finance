import 'package:family_finance/core/cache/local_cache_service.dart';
import 'package:family_finance/core/l10n/app_strings.dart';
import 'package:family_finance/core/models/accounting_models.dart';
import 'package:family_finance/core/supabase/supabase_client_provider.dart';
import 'package:family_finance/features/comments/entry_comments_repository.dart';
import 'package:family_finance/features/comments/entry_comments_section.dart';
import 'package:family_finance/features/onboarding/onboarding_repository.dart';
import 'package:family_finance/features/transactions/transactions_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

const FamilyMember _me = FamilyMember(
  id: 'mem-1',
  familyId: 'fam-1',
  userId: 'user-1',
  displayName: 'Head',
  role: MemberRole.head,
);
const FamilyMember _other = FamilyMember(
  id: 'mem-2',
  familyId: 'fam-1',
  userId: 'user-2',
  displayName: 'Other',
  role: MemberRole.member,
);

class _FailsOnce extends InMemoryEntryCommentsRepository {
  bool failNext = false;
  final List<String> ids = <String>[];

  @override
  Future<void> add({
    required String commentId,
    required String entryId,
    required String authorMemberId,
    required String body,
  }) async {
    ids.add(commentId);
    if (failNext) {
      failNext = false;
      throw StateError('no reply');
    }
    await super.add(
      commentId: commentId,
      entryId: entryId,
      authorMemberId: authorMemberId,
      body: body,
    );
  }
}

Future<void> _pump(
  WidgetTester tester,
  EntryCommentsRepository repo, {
  bool canWrite = true,
}) async {
  tester.view.physicalSize = const Size(360, 800);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues(<String, Object>{});
  final LocalCacheService cache = LocalCacheService(
    await SharedPreferences.getInstance(),
  );
  await cache.setLocale(AppLocale.bn);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        supabaseClientProvider.overrideWithValue(null),
        localCacheServiceProvider.overrideWithValue(cache),
        currentMembershipProvider.overrideWith(
          (Ref ref) async => const ActiveFamilyContext(
            family: Family(
              id: 'fam-1',
              name: 'Test family',
              currencyCode: 'BDT',
              currencySymbol: '৳',
            ),
            member: _me,
          ),
        ),
        familyLedgerMetadataProvider.overrideWith(
          (Ref ref) async => const FamilyLedgerMetadata(
            accounts: <FamilyAccount>[],
            members: <FamilyMember>[_me, _other],
            maxLockedMonthEnd: null,
          ),
        ),
        entryCommentsRepositoryProvider.overrideWithValue(repo),
      ],
      child: MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: EntryCommentsSection(entryId: 'e-1', canWrite: canWrite),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

EntryComment _comment(String id, String author) => EntryComment(
  id: id,
  entryId: 'e-1',
  authorMemberId: author,
  body: 'body $id',
  createdAt: DateTime(2026, 12, 20, 15, 5),
);

void main() {
  testWidgets('shows names and lets me delete only my own comment', (
    WidgetTester tester,
  ) async {
    final InMemoryEntryCommentsRepository repo =
        InMemoryEntryCommentsRepository(
          seed: <EntryComment>[_comment('a', 'mem-1'), _comment('b', 'mem-2')],
        );
    await _pump(tester, repo);
    expect(find.textContaining('Other'), findsOneWidget);
    expect(find.byKey(const Key('delete_comment_b')), findsNothing);
    await tester.tap(find.byKey(const Key('delete_comment_a')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('confirm_delete_comment')));
    await tester.pumpAndSettle();
    expect((await repo.list('e-1')).single.id, 'b');
    expect(find.text('body a'), findsNothing);
  });

  testWidgets('a failed comment keeps its text and is not posted twice', (
    WidgetTester tester,
  ) async {
    final _FailsOnce repo = _FailsOnce()..failNext = true;
    await _pump(tester, repo);
    await tester.tap(find.byKey(const Key('send_comment_button')));
    await tester.pumpAndSettle();
    expect(repo.ids, isEmpty, reason: 'an empty comment is not sent');

    await tester.enterText(find.byKey(const Key('comment_input')), 'hello');
    await tester.tap(find.byKey(const Key('send_comment_button')));
    await tester.pumpAndSettle();
    expect(find.text('hello'), findsOneWidget);
    await tester.tap(find.byKey(const Key('send_comment_button')));
    await tester.pumpAndSettle();
    expect(repo.ids.toSet(), hasLength(1));
    expect((await repo.list('e-1')).single.body, 'hello');
    expect((await repo.counts('fam-1'))['e-1'], 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a removed entry shows no comment box', (
    WidgetTester tester,
  ) async {
    await _pump(tester, InMemoryEntryCommentsRepository(), canWrite: false);
    expect(find.byKey(const Key('comment_input')), findsNothing);
  });
}
