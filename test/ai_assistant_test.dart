import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:family_finance/core/cache/local_cache_service.dart';
import 'package:family_finance/core/supabase/supabase_client_provider.dart';
import 'package:family_finance/features/assistant/ai_assistant_models.dart';
import 'package:family_finance/features/assistant/ai_assistant_screen.dart';

void main() {
  test('AssistantMessage and AssistantAction round-trip JSON cleanly', () {
    final AssistantMessage original = AssistantMessage(
      id: 'm1',
      isUser: false,
      text: 'বাজারের লিস্ট প্রস্তুত।',
      highlights: const <AssistantHighlight>[
        AssistantHighlight(label: 'মোট খরচ', value: '৳১২,০০০', tone: 'danger'),
      ],
      actions: const <AssistantAction>[
        AssistantAction(
          actionType: AssistantActionType.shoppingList,
          title: 'আজকের বাজার',
          entryDate: '2026-12-21',
          shoppingItems: <AssistantShoppingItem>[
            AssistantShoppingItem(name: 'আলু', quantity: '২ কেজি'),
          ],
        ),
      ],
      createdAt: DateTime.utc(2026, 12, 21, 8, 0),
    );

    final AssistantMessage decoded = AssistantMessage.fromJson(
      original.toJson(),
    );
    expect(decoded.id, 'm1');
    expect(decoded.highlights.single.value, '৳১২,০০০');
    expect(decoded.actions.single.actionType, AssistantActionType.shoppingList);
    expect(decoded.actions.single.shoppingItems.single.name, 'আলু');
  });

  testWidgets(
    'AiAssistantScreen renders Option 1 cleanly at 360px and handles Q&A + Shopping List action',
    (WidgetTester tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final SharedPreferences prefs = await SharedPreferences.getInstance();

      tester.view.physicalSize = const Size(360, 780);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            localCacheServiceProvider.overrideWithValue(
              LocalCacheService(prefs),
            ),
          ],
          child: const MaterialApp(home: AiAssistantScreen()),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('ai_assistant_input_field')), findsOneWidget);
      expect(find.byKey(const Key('ai_assistant_mic_btn')), findsOneWidget);

      // Type a shopping list command in demo mode and send
      await tester.enterText(
        find.byKey(const Key('ai_assistant_input_field')),
        'Create a shopping list',
      );
      await tester.pump();
      await tester.tap(find.byKey(const Key('ai_assistant_send_btn')));
      await tester.pumpAndSettle();

      expect(find.textContaining('Shopping List'), findsWidgets);
      expect(tester.takeException(), isNull);
    },
  );
}
