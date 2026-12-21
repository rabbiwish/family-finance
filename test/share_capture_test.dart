import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:family_finance/core/cache/local_cache_service.dart';
import 'package:family_finance/core/supabase/supabase_client_provider.dart';
import 'package:family_finance/features/share_capture/share_intent_service.dart';
import 'package:family_finance/features/share_capture/shared_payment_review_sheet.dart';

void main() {
  test('SharedCapturePayload parses image and text channel maps cleanly', () {
    final SharedCapturePayload? img = SharedCapturePayload.fromChannelMap(
      <String, dynamic>{
        'type': 'image',
        'bytes': Uint8List.fromList(<int>[1, 2, 3, 4]),
        'mimeType': 'image/jpeg',
      },
    );
    expect(img, isNotNull);
    expect(img!.hasImage, isTrue);
    expect(img.imageBytes!.length, 4);

    final SharedCapturePayload? txt = SharedCapturePayload.fromChannelMap(
      <String, dynamic>{
        'type': 'text',
        'text': 'Paid Tk 1450 to Shwapno via bKash',
      },
    );
    expect(txt, isNotNull);
    expect(txt!.hasText, isTrue);
    expect(txt.text, 'Paid Tk 1450 to Shwapno via bKash');
  });

  testWidgets(
    'SharedPaymentReviewSheet Option 1 renders cleanly at 360px and parses shared text in demo mode',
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
          child: const MaterialApp(
            home: Scaffold(
              body: SharedPaymentReviewSheet(
                payload: SharedCapturePayload(
                  text: 'Paid Tk 1450 to Shwapno via bKash',
                ),
              ),
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('shared_payment_hero_header')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('shared_payment_amount_field')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('shared_payment_category_picker')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('shared_payment_save_btn')), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
