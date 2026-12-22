import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import 'package:family_finance/features/admin_control/ai_backup_provider_card.dart';

class _Fake extends AiBackupRepository {
  _Fake() : super(null);

  AiBackupStatus now = const AiBackupStatus();
  final List<String?> keys = <String?>[];
  bool refuse = false;

  @override
  Future<AiBackupStatus> load() async => now;

  @override
  Future<AiBackupStatus> save({
    String? apiKey,
    required bool isActive,
    required bool useFirst,
  }) async {
    if (refuse) {
      throw const PostgrestException(message: 'INVALID_GROQ_KEY: x');
    }
    keys.add(apiKey);
    return now = AiBackupStatus(
      configured: true,
      keyTail: 'abcd',
      isActive: isActive,
      useFirst: useFirst,
      geminiAnswers: 4,
      geminiFirstMs: 3240,
      failed: 1,
    );
  }

  @override
  Future<({int total, List<AiSpeedResult> results})> speedTest() async => (
    total: 5,
    results: const <AiSpeedResult>[
      AiSpeedResult(model: 'gemini-3.5-flash-lite', ms: 25000, status: 504),
      AiSpeedResult(model: 'openai/gpt-oss-120b', ms: 640, correct: 4),
    ],
  );
}

void main() {
  late _Fake repo;

  Future<void> open(WidgetTester tester) async {
    repo = _Fake();
    tester.view
      ..physicalSize = const Size(360, 1100)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [aiBackupRepositoryProvider.overrideWithValue(repo)],
        child: const MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              padding: EdgeInsets.all(16),
              child: AiBackupProviderCard(isBn: true),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('saves a key once, then switches order without resending it', (
    WidgetTester tester,
  ) async {
    await open(tester);
    expect(find.byKey(const Key('ai_backup_order')), findsNothing);
    await tester.enterText(
      find.byKey(const Key('ai_backup_key_input')),
      ' gsk_1234567890abcdef ',
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('ai_backup_save')));
    await tester.pumpAndSettle();
    expect(find.textContaining('…abcd'), findsOneWidget);
    expect(find.textContaining('gsk_1234'), findsNothing);
    expect(find.textContaining('Gemini ৩.২ সে.'), findsOneWidget);

    await tester.tap(find.text('Groq আগে'));
    await tester.pumpAndSettle();
    expect(repo.keys, <String?>['gsk_1234567890abcdef', null]);
    expect(repo.now.useFirst, isTrue);
    expect(repo.now.isActive, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a wrong key is explained', (WidgetTester tester) async {
    await open(tester);
    repo.refuse = true;
    await tester.enterText(
      find.byKey(const Key('ai_backup_key_input')),
      'AIzaSomething',
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('ai_backup_save')));
    await tester.pumpAndSettle();
    expect(find.textContaining('gsk_ দিয়ে শুরু'), findsOneWidget);
  });

  testWidgets('speed test shows time, Bengali score and failures', (
    WidgetTester tester,
  ) async {
    await open(tester);
    await tester.tap(find.byKey(const Key('ai_backup_speed_test')));
    await tester.pumpAndSettle();
    expect(find.text('Groq · gpt-oss-120b'), findsOneWidget);
    expect(find.text('০.৬ সে. · ৫টার মধ্যে ৪টা ঠিক'), findsOneWidget);
    expect(find.text('সময়মতো উত্তর দেয়নি'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
