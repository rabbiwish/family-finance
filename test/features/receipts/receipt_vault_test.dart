import 'dart:typed_data';

import 'package:family_finance/core/cache/local_cache_service.dart';
import 'package:family_finance/core/demo/demo_ledger_store.dart';
import 'package:family_finance/core/l10n/app_strings.dart';
import 'package:family_finance/core/supabase/supabase_client_provider.dart';
import 'package:family_finance/features/onboarding/onboarding_repository.dart';
import 'package:family_finance/features/receipts/receipt_models.dart';
import 'package:family_finance/features/receipts/receipt_repository.dart';
import 'package:family_finance/features/receipts/receipt_vault_screen.dart';
import 'package:family_finance/features/transactions/transactions_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('computeWarrantyExpiry clamps month-end dates and computes status accurately', () {
    expect(
      computeWarrantyExpiry(DateTime(2026, 1, 31), 1),
      DateTime(2026, 2, 28),
    );
    expect(
      computeWarrantyExpiry(DateTime(2026, 12, 20), 12),
      DateTime(2027, 12, 20),
    );

    final EntryReceipt receipt = EntryReceipt(
      id: 'r-1',
      familyId: 'fam-1',
      storagePath: 'fam-1/r-1.jpg',
      merchantName: 'Walton Plaza',
      amountPaisa: 5400000,
      entryDate: DateTime(2025, 12, 30),
      warrantyMonths: 12,
      warrantyExpiresOn: DateTime(2026, 12, 30),
      createdBy: 'u-1',
    );
    final WarrantyStatus? ws = receipt.warrantyStatus(DateTime(2026, 12, 20));
    expect(ws, isNotNull);
    expect(ws!.daysRemaining, 10);
    expect(ws.isExpiringSoon, isTrue);
    expect(ws.isExpired, isFalse);
  });

  testWidgets(
    'ReceiptVaultScreen renders saved receipt with warranty badge at 360px without overflow',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      SharedPreferences.setMockInitialValues(<String, Object>{});
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      final DemoLedgerStore demoStore = DemoLedgerStore();
      final ActiveFamilyContext demoContext =
          (await demoStore.fetchActiveFamilyContext('demo-user-head'))!;
      final ReceiptRepository repo = ReceiptRepository(null);

      await repo.uploadAndSaveReceipt(
        familyId: demoContext.family.id,
        imageBytes: Uint8List.fromList(<int>[1, 2, 3, 4]),
        merchantName: 'Walton Plaza',
        amountPaisa: 5400000,
        entryDate: DateTime.now(),
        warrantyMonths: 12,
        note: 'Walton AC 1.5 Ton',
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            supabaseClientProvider.overrideWithValue(null),
            localCacheServiceProvider.overrideWithValue(LocalCacheService(prefs)),
            transactionsRepositoryProvider.overrideWithValue(demoStore),
            currentMembershipProvider.overrideWith(
              (Ref ref) async => demoContext,
            ),
            receiptRepositoryProvider.overrideWithValue(repo),
            appLocaleProvider.overrideWith(() => _BnLocaleNotifier()),
          ],
          child: const MaterialApp(home: ReceiptVaultScreen()),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('রিসিট ও ওয়ারেন্টি ভল্ট'), findsOneWidget);
      expect(find.text('Walton Plaza'), findsOneWidget);
      expect(find.byKey(const Key('scan_new_receipt_fab')), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}

class _BnLocaleNotifier extends AppLocaleNotifier {
  @override
  AppLocale build() => AppLocale.bn;
}
