import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart'
    show PostgrestException;

import 'package:family_finance/core/cache/local_cache_service.dart';
import 'package:family_finance/core/l10n/app_strings.dart';
import 'package:family_finance/core/models/accounting_models.dart';
import 'package:family_finance/core/supabase/supabase_client_provider.dart';
import 'package:family_finance/features/assistant/ai_assistant_models.dart';
import 'package:family_finance/features/assistant/ai_assistant_repository.dart';
import 'package:family_finance/features/assistant/ai_assistant_screen.dart';
import 'package:family_finance/features/assistant/assistant_action_runner.dart';
import 'package:family_finance/features/assistant/assistant_answer_widgets.dart';
import 'package:family_finance/features/onboarding/onboarding_repository.dart';
import 'package:family_finance/features/transactions/ai_voice_service.dart';
import 'package:family_finance/features/transactions/transactions_repository.dart';

Stream<List<int>> _bytes(List<Map<String, dynamic>> events, {int cut = 5}) {
  final List<int> all = utf8.encode(
    events.map((Map<String, dynamic> e) => 'data: ${jsonEncode(e)}\n\n').join(),
  );
  return Stream<List<int>>.fromIterable(<List<int>>[
    for (int i = 0; i < all.length; i += cut)
      all.sublist(i, i + cut > all.length ? all.length : i + cut),
  ]);
}

class _FakeAssistant extends AiAssistantRepository {
  _FakeAssistant(LocalCacheService cache) : super(null, cache);

  StreamController<AssistantEvent> out = StreamController<AssistantEvent>();
  final List<String?> asked = <String?>[];
  bool cancelled = false;

  @override
  Stream<AssistantEvent> ask({
    String? text,
    audioWavBytes,
    imageBytes,
    String imageMimeType = 'image/jpeg',
    required List<AssistantMessage> history,
    required AppLocale locale,
  }) {
    asked.add(text);
    out = StreamController<AssistantEvent>(onCancel: () => cancelled = true);
    return out.stream;
  }
}

class _FakeLedger implements TransactionsRepository {
  final List<PostTransactionRequest> posted = <PostTransactionRequest>[];
  final List<String> voided = <String>[];
  PostTransactionRequest? replacement;
  Object? failOnce;

  @override
  Future<String> postTransaction(PostTransactionRequest request) async {
    posted.add(request);
    final Object? e = failOnce;
    failOnce = null;
    if (e != null) throw e;
    return 'saved-${posted.length}';
  }

  @override
  Future<String> voidOrReplaceTransaction({
    required String entryId,
    String? newClientTxId,
    PostTransactionRequest? replacement,
  }) async {
    if (replacement == null) voided.add(entryId);
    this.replacement = replacement;
    return entryId;
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

const FamilyAccount _cash = FamilyAccount(
  id: 'w1',
  name: 'আমার ক্যাশ',
  accountType: AccountType.asset,
  subtype: AccountSubtype.cash,
  ownerMemberId: 'm1',
  balancePaisa: 0,
);
const FamilyAccount _food = FamilyAccount(
  id: 'e1',
  name: 'বাজার',
  accountType: AccountType.expense,
  subtype: AccountSubtype.category,
  balancePaisa: 0,
);

AssistantAction _spend(int taka, {String category = 'e1'}) => AssistantAction(
  actionType: AssistantActionType.transaction,
  title: 'খরচ $taka',
  amountPaisa: taka * 100,
  categoryId: category,
  entryDate: '2026-12-22',
);

AssistantDone _done(
  List<AssistantAction> actions, {
  List<String> followUps = const <String>[],
}) => AssistantDone(
  AssistantResponse(
    model: 'm',
    transcript: '',
    replyText: 'নিচে **দেখে** নিন',
    actions: actions,
    followUps: followUps,
    requestId: 'r1',
    chart: const AssistantChart(
      title: 'খাত অনুযায়ী',
      points: <({String label, int paisa})>[
        (label: 'খুব লম্বা একটা খাতের নাম যেটা এক লাইনে আঁটে না', paisa: 900000),
        (label: 'ওষুধ', paisa: 100000),
      ],
    ),
    entries: const <AssistantEntryRef>[
      AssistantEntryRef(
        id: 'x',
        date: '2026-12-20',
        kind: 'EXPENSE',
        amountPaisa: 50000,
        title: 'মাছ আর মুরগি কেনা হয়েছে সাপ্তাহিক বাজার থেকে',
      ),
    ],
  ),
);

void main() {
  group('server events', () {
    test('Bengali text survives chunks that cut characters in half', () async {
      final List<AssistantEvent> got = await parseAssistantEvents(
        _bytes(<Map<String, dynamic>>[
          <String, dynamic>{'type': 'delta', 'text': 'এই মাসে '},
          <String, dynamic>{'type': 'tools', 'names': <String>['x']},
          <String, dynamic>{'type': 'reset'},
          <String, dynamic>{'type': 'delta', 'text': '৳৫০০'},
          <String, dynamic>{
            'type': 'done',
            'reply_text': '৳৫০০',
            'request_id': 'r',
            'dropped_actions': 1,
            'actions': <Map<String, dynamic>>[
              <String, dynamic>{'action_type': 'VOID_ENTRY', 'entry_id': 'e'},
              <String, dynamic>{'action_type': 'SOMETHING_NEW'},
            ],
          },
        ]),
      ).toList();
      expect((got.first as AssistantDelta).text, 'এই মাসে ');
      expect(got[1], isA<AssistantLookingUp>());
      expect(got[2], isA<AssistantReset>());
      final AssistantResponse r = (got.last as AssistantDone).response;
      expect(r.incomplete, isTrue);
      expect(r.actions.single.actionType, AssistantActionType.voidEntry);
      expect(r.actions.single.entryId, 'e');
    });

    test('an error event and a cut connection both surface', () async {
      Matcher code(String c) => throwsA(
        isA<AiVoiceException>().having((AiVoiceException e) => e.code, 'c', c),
      );
      await expectLater(
        parseAssistantEvents(
          _bytes(<Map<String, dynamic>>[
            <String, dynamic>{'type': 'error', 'code': 'AI_QUOTA'},
          ]),
        ).toList(),
        code('AI_QUOTA'),
      );
      await expectLater(
        parseAssistantEvents(
          _bytes(<Map<String, dynamic>>[
            <String, dynamic>{'type': 'delta', 'text': 'x'},
          ]),
        ).toList(),
        code('AI_BUSY'),
      );
    });
  });

  test('history tells the assistant which cards were saved', () {
    final List<Map<String, String>> h = compactHistory(<AssistantMessage>[
      AssistantMessage(
        id: '1',
        isUser: false,
        text: 'দেখুন',
        actions: <AssistantAction>[_spend(500).copyWith(status: 'executed')],
        createdAt: DateTime(2026),
      ),
    ]);
    expect(h.single['text'], contains('500.0 taka 2026-12-22: saved by user'));
  });

  test('saved chats keep the new fields', () {
    final AssistantResponse r = _done(<AssistantAction>[
      AssistantAction.fromJson(<String, dynamic>{
        'action_type': 'EDIT_ENTRY',
        'entry_id': 'e9',
        'simple': true,
        'original': <String, dynamic>{'amount_paisa': 5},
      }),
    ]).response;
    final AssistantMessage back = AssistantMessage.fromJson(
      jsonDecode(
            jsonEncode(
              AssistantMessage(
                id: '1',
                isUser: false,
                text: 't',
                actions: <AssistantAction>[
                  r.actions.single.copyWith(status: 'executed'),
                ],
                chart: r.chart,
                entries: r.entries,
                rating: -1,
                createdAt: DateTime(2026),
              ).toJson(),
            ),
          )
          as Map<String, dynamic>,
    );
    expect(back.chart!.points.last.paisa, 100000);
    expect(back.entries.single.id, 'x');
    expect(back.rating, -1);
    expect(back.actions.single.entryId, 'e9');
    expect(back.actions.single.isSimpleEntry, isTrue);
    expect(back.actions.single.original['amount_paisa'], 5);
  });

  test('bold and lists', () {
    expect(assistantTextSpan('- **ক** খ\n- গ').toPlainText(), '• ক খ\n• গ');
    expect(assistantTextSpan('5 * 3 ** x').toPlainText(), '5 * 3 ** x');
  });

  test('server refusals become plain words', () {
    expect(
      assistantSaveError(
        const PostgrestException(message: 'FORBIDDEN_HEAD_ONLY: x'),
        bn: true,
      ),
      contains('প্রধান'),
    );
  });

  group('screen', () {
    late _FakeAssistant ai;
    late _FakeLedger ledger;

    Future<void> open(WidgetTester tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'app_locale': 'bn',
      });
      final LocalCacheService cache = LocalCacheService(
        await SharedPreferences.getInstance(),
      );
      ai = _FakeAssistant(cache);
      ledger = _FakeLedger();
      tester.view
        ..physicalSize = const Size(360, 1500)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            localCacheServiceProvider.overrideWithValue(cache),
            aiAssistantRepositoryProvider.overrideWithValue(ai),
            transactionsRepositoryProvider.overrideWithValue(ledger),
            currentMembershipProvider.overrideWith(
              (Ref ref) async => const ActiveFamilyContext(
                family: Family(
                  id: 'f',
                  name: 'F',
                  createdBy: 'u',
                  currencySymbol: '৳',
                ),
                member: FamilyMember(
                  id: 'm1',
                  familyId: 'f',
                  userId: 'u',
                  displayName: 'A',
                  role: MemberRole.head,
                ),
              ),
            ),
            familyLedgerMetadataProvider.overrideWith(
              (Ref ref) async => const FamilyLedgerMetadata(
                accounts: <FamilyAccount>[_food, _cash],
                members: <FamilyMember>[],
                maxLockedMonthEnd: null,
              ),
            ),
          ],
          child: const MaterialApp(home: AiAssistantScreen()),
        ),
      );
      await tester.pumpAndSettle();
    }

    Future<void> ask(WidgetTester tester, String q) async {
      await tester.enterText(
        find.byKey(const Key('ai_assistant_input_field')),
        q,
      );
      await tester.pump();
      await tester.tap(find.byKey(const Key('ai_assistant_send_btn')));
      await tester.pump();
    }

    Future<void> finish(WidgetTester tester, AssistantDone d) async {
      ai.out.add(d);
      await ai.out.close();
      await tester.pumpAndSettle();
    }

    testWidgets('text appears while it is written; stop keeps it', (
      WidgetTester tester,
    ) async {
      await open(tester);
      await ask(tester, 'কত খরচ?');
      ai.out.add(const AssistantDelta('এই মাসে '));
      ai.out.add(const AssistantDelta('৳৫০০'));
      await tester.pump();
      await tester.pump();
      expect(find.textContaining('এই মাসে ৳৫০০'), findsOneWidget);
      await tester.tap(find.byKey(const Key('ai_assistant_stop_btn')));
      await tester.pumpAndSettle();
      expect(ai.cancelled, isTrue);
      expect(find.textContaining('এই মাসে ৳৫০০'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a failure keeps one copy of the question to retry', (
      WidgetTester tester,
    ) async {
      await open(tester);
      await ask(tester, 'প্রশ্ন');
      ai.out.addError(const AiVoiceException('AI_QUOTA', 'AI_QUOTA'));
      await tester.pumpAndSettle();
      expect(find.textContaining('সীমা শেষ'), findsOneWidget);
      await tester.tap(find.byIcon(Icons.refresh_rounded));
      await tester.pump();
      await finish(tester, _done(const <AssistantAction>[]));
      expect(ai.asked, <String>['প্রশ্ন', 'প্রশ্ন']);
      expect(find.text('প্রশ্ন'), findsOneWidget);
    });

    testWidgets('save all, then undo one; layout fits 360 px', (
      WidgetTester tester,
    ) async {
      await open(tester);
      await ask(tester, 'তিনটা খরচ');
      await finish(
        tester,
        _done(<AssistantAction>[_spend(100), _spend(200)]),
      );
      expect(tester.takeException(), isNull);
      expect(ledger.posted, isEmpty);
      await tester.tap(find.byKey(const Key('assistant_confirm_all_btn')));
      await tester.pumpAndSettle();
      expect(
        ledger.posted.map((PostTransactionRequest p) => p.amountPaisa),
        <int>[10000, 20000],
      );
      expect(ledger.posted.first.fromAccountId, 'w1');
      await tester.tap(find.byKey(const Key('assistant_action_undo_btn_1')));
      await tester.pumpAndSettle();
      expect(ledger.voided, <String>['saved-2']);
      expect(
        find.byKey(const Key('assistant_action_confirm_btn_1')),
        findsOneWidget,
      );
    });

    testWidgets('retry after a lost reply reuses the same id', (
      WidgetTester tester,
    ) async {
      await open(tester);
      await ask(tester, 'খরচ');
      await finish(tester, _done(<AssistantAction>[_spend(100)]));
      ledger.failOnce = TimeoutException('lost');
      final Finder save = find.byKey(
        const Key('assistant_action_confirm_btn_0'),
      );
      await tester.tap(save);
      await tester.pumpAndSettle();
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(ledger.posted, hasLength(2));
      expect(ledger.posted[0].clientTxId, ledger.posted[1].clientTxId);
    });

    testWidgets('no category means no save, never a guess', (
      WidgetTester tester,
    ) async {
      await open(tester);
      await ask(tester, 'খরচ');
      await finish(
        tester,
        _done(<AssistantAction>[_spend(100, category: '')]),
      );
      await tester.tap(find.byKey(const Key('assistant_action_confirm_btn_0')));
      await tester.pumpAndSettle();
      expect(ledger.posted, isEmpty);
      expect(find.textContaining('খাতটা বেছে নিন'), findsOneWidget);
    });

    testWidgets('editing an entry replaces it with the changed amount', (
      WidgetTester tester,
    ) async {
      await open(tester);
      await ask(tester, 'ওটা ৭০০ করো');
      await finish(
        tester,
        _done(<AssistantAction>[
          AssistantAction.fromJson(<String, dynamic>{
            'action_type': 'EDIT_ENTRY',
            'title': 'মাছ',
            'entry_id': 'old',
            'simple': true,
            'tx_kind': 'EXPENSE',
            'amount_paisa': 70000,
            'from_account_id': 'w1',
            'category_id': 'e1',
            'attributed_member_id': 'm2',
            'entry_date': '2026-12-20',
            'original': <String, dynamic>{
              'date': '2026-12-20',
              'amount_paisa': 50000,
              'from': 'ক্যাশ',
              'to': 'বাজার',
            },
          }),
        ]),
      );
      expect(find.textContaining('আগে: ৳৫০০'), findsOneWidget);
      expect(
        find.byKey(const Key('assistant_confirm_all_btn')),
        findsNothing,
      );
      await tester.tap(find.byKey(const Key('assistant_action_confirm_btn_0')));
      await tester.pumpAndSettle();
      expect(ledger.replacement!.amountPaisa, 70000);
      expect(ledger.replacement!.attributedMemberId, 'm2');
      expect(ledger.replacement!.toAccountId, 'e1');
    });
  });
}
