import 'dart:typed_data';

import 'package:family_finance/core/cache/local_cache_service.dart';
import 'package:family_finance/core/demo/demo_ledger_store.dart';
import 'package:family_finance/core/l10n/app_strings.dart';
import 'package:family_finance/core/models/accounting_models.dart';
import 'package:family_finance/core/supabase/supabase_client_provider.dart';
import 'package:family_finance/features/onboarding/onboarding_repository.dart';
import 'package:family_finance/features/transactions/ai_voice_service.dart';
import 'package:family_finance/features/transactions/transactions_repository.dart';
import 'package:family_finance/features/transactions/widgets/ai_voice_orb_sheet.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('wrapPcm16AsWav produces valid 44-byte RIFF/WAVE header', () {
    final Uint8List pcm = Uint8List.fromList(<int>[0, 1, 2, 3, 4, 5, 6, 7]);
    final Uint8List wav = wrapPcm16AsWav(pcm);
    expect(wav.length, 44 + pcm.length);
    // "RIFF"
    expect(String.fromCharCodes(wav.sublist(0, 4)), 'RIFF');
    // "WAVE"
    expect(String.fromCharCodes(wav.sublist(8, 12)), 'WAVE');
    // "data"
    expect(String.fromCharCodes(wav.sublist(36, 40)), 'data');
  });

  test('AiParsedEntryItem.fromJson validates UUIDs and parses split payments', () {
    final AiParsedEntryItem item = AiParsedEntryItem.fromJson(
      <String, dynamic>{
        'tx_kind': 'EXPENSE',
        'amount_paisa': 1000000,
        'fee_paisa': 0,
        'from_account_id': 'acc-brac',
        'to_account_id': '',
        'category_id': 'cat-bazar',
        'attributed_member_id': 'mem-1',
        'entry_date': '2026-12-19',
        'note': 'বাজার',
        'summary': 'কাঁচাবাজার ৳১০,০০০',
        'funding_splits': <Map<String, dynamic>>[
          <String, dynamic>{'account_id': 'acc-brac', 'amount_paisa': 700000},
          <String, dynamic>{'account_id': 'acc-cash', 'amount_paisa': 300000},
        ],
      },
      validAccountIds: const <String>{'acc-brac', 'acc-cash', 'cat-bazar'},
      validMemberIds: const <String>{'mem-1'},
    );

    expect(item.txKind, TxKind.expense);
    expect(item.amountPaisa, 1000000);
    expect(item.categoryId, 'cat-bazar');
    expect(item.isSplit, isTrue);
    expect(item.fundingSplits.length, 2);
    expect(item.entryDate, DateTime(2026, 12, 19));
  });

  testWidgets(
    'AiVoiceOrbSheet renders at 360px without overflow and analyzes SMS/text',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      SharedPreferences.setMockInitialValues(<String, Object>{});
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      final DemoLedgerStore demoStore = DemoLedgerStore();
      final ActiveFamilyContext demoContext =
          (await demoStore.fetchActiveFamilyContext('demo-user-head'))!;
      final FamilyLedgerMetadata meta =
          await demoStore.fetchLedgerMetadata(demoContext.family.id);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            supabaseClientProvider.overrideWithValue(null),
            localCacheServiceProvider.overrideWithValue(LocalCacheService(prefs)),
            transactionsRepositoryProvider.overrideWithValue(demoStore),
            appLocaleProvider.overrideWith(() => _BnLocaleNotifier()),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: AiVoiceOrbSheet(
                metadata: meta,
                membership: demoContext,
                initialMode: AiInputMode.sms,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const Key('ai_sms_input_field')),
        'আজ ৪৫০ টাকা কাঁচাবাজার করেছি ক্যাশ থেকে',
      );
      await tester.tap(find.byKey(const Key('ai_sms_analyze_btn')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('ai_voice_direct_save_btn')), findsOneWidget);
      expect(find.byKey(const Key('ai_voice_edit_btn')), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}

class _BnLocaleNotifier extends AppLocaleNotifier {
  @override
  AppLocale build() => AppLocale.bn;
}
