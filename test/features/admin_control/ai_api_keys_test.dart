import 'package:family_finance/core/supabase/supabase_client_provider.dart';
import 'package:family_finance/features/admin_control/ai_api_keys_widget.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  test('AiApiKeyEntry masks API key safely and serializes payload', () {
    const AiApiKeyEntry entry = AiApiKeyEntry(
      id: 'k-1',
      label: 'Rokibul Gmail',
      apiKey: 'AQ.Ab8RN6K7UZ-testkey1234567890ABCD',
      priorityOrder: 1,
    );
    expect(entry.maskedKey, 'AQ.Ab8R••••ABCD');
    expect(entry.toSavePayload()['label'], 'Rokibul Gmail');
    expect(entry.toSavePayload()['api_key'], entry.apiKey);
  });

  testWidgets(
    'AdminAiApiKeysCard adds multiple keys in series and saves cleanly at 360px',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final AiApiKeysRepository repo = AiApiKeysRepository(null);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            supabaseClientProvider.overrideWithValue(null),
            aiApiKeysRepositoryProvider.overrideWithValue(repo),
          ],
          child: const MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                padding: EdgeInsets.all(16),
                child: AdminAiApiKeysCard(isBn: true),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Add Key #1
      await tester.enterText(
        find.byKey(const Key('admin_ai_key_label_field')),
        'রকিবুল জিমেইল',
      );
      await tester.enterText(
        find.byKey(const Key('admin_ai_key_input_field')),
        'AQ.TestKeyOne1234567890',
      );
      await tester.tap(find.byKey(const Key('admin_ai_key_add_btn')));
      await tester.pumpAndSettle();

      // Add Key #2
      await tester.enterText(
        find.byKey(const Key('admin_ai_key_label_field')),
        'আফসানা জিমেইল',
      );
      await tester.enterText(
        find.byKey(const Key('admin_ai_key_input_field')),
        'AQ.TestKeyTwo0987654321',
      );
      await tester.tap(find.byKey(const Key('admin_ai_key_add_btn')));
      await tester.pumpAndSettle();

      expect(find.text('রকিবুল জিমেইল'), findsOneWidget);
      expect(find.text('আফসানা জিমেইল'), findsOneWidget);

      // Save series
      await tester.ensureVisible(
        find.byKey(const Key('admin_ai_key_save_series_btn')),
      );
      await tester.tap(find.byKey(const Key('admin_ai_key_save_series_btn')));
      await tester.pumpAndSettle();

      final List<AiApiKeyEntry> saved = await repo.fetchKeys();
      expect(saved.length, 2);
      expect(saved[0].priorityOrder, 1);
      expect(saved[1].priorityOrder, 2);
      expect(saved[0].label, 'রকিবুল জিমেইল');
      expect(saved[1].label, 'আফসানা জিমেইল');
      expect(tester.takeException(), isNull);
    },
  );
}
