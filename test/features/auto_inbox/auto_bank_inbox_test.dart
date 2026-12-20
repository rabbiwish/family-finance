import 'package:family_finance/core/cache/local_cache_service.dart';
import 'package:family_finance/core/demo/demo_ledger_store.dart';
import 'package:family_finance/core/l10n/app_strings.dart';
import 'package:family_finance/core/supabase/supabase_client_provider.dart';
import 'package:family_finance/features/auto_inbox/auto_inbox_banner_and_sheet.dart';
import 'package:family_finance/features/auto_inbox/bank_notification_service.dart';
import 'package:family_finance/features/onboarding/onboarding_repository.dart';
import 'package:family_finance/features/transactions/transactions_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeBankNotificationService extends BankNotificationService {
  _FakeBankNotificationService(this._items);

  final List<CapturedBankNotification> _items;

  @override
  bool get isSupportedPlatform => true;

  @override
  Future<bool> isListenerEnabled() async => true;

  @override
  Future<List<CapturedBankNotification>> getPendingNotifications() async =>
      List<CapturedBankNotification>.unmodifiable(_items);

  @override
  Future<void> removeNotification(String id) async {
    _items.removeWhere((CapturedBankNotification e) => e.id == id);
  }

  @override
  Future<void> clearAll() async => _items.clear();
}

void main() {
  testWidgets(
    'AutoBankInboxBanner opens Option 1 Review Sheet and 1-tap approves bKash alert at 360px',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      SharedPreferences.setMockInitialValues(<String, Object>{});
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      final DemoLedgerStore demoStore = DemoLedgerStore();
      final ActiveFamilyContext demoContext =
          (await demoStore.fetchActiveFamilyContext('demo-user-head'))!;

      final _FakeBankNotificationService fakeService =
          _FakeBankNotificationService(<CapturedBankNotification>[
        CapturedBankNotification(
          id: 'notif-1',
          source: 'bKash',
          title: 'bKash',
          text:
              'Payment of Tk 1,250.00 to SHWAPNO successful. Fee Tk 0.00. Balance Tk 4,200.00.',
          timestamp: DateTime(2026, 12, 20, 15, 40),
        ),
      ]);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            supabaseClientProvider.overrideWithValue(null),
            localCacheServiceProvider.overrideWithValue(LocalCacheService(prefs)),
            transactionsRepositoryProvider.overrideWithValue(demoStore),
            currentMembershipProvider.overrideWith(
              (Ref ref) async => demoContext,
            ),
            bankNotificationServiceProvider.overrideWithValue(fakeService),
            appLocaleProvider.overrideWith(() => _BnLocaleNotifier()),
          ],
          child: const MaterialApp(
            home: Scaffold(
              body: Padding(
                padding: EdgeInsets.all(16),
                child: AutoBankInboxBanner(),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Banner renders cleanly with 1 detected notification.
      expect(find.byKey(const Key('auto_bank_inbox_banner')), findsOneWidget);

      // Tap banner -> opens Option 1 Review Sheet.
      await tester.tap(find.byKey(const Key('auto_bank_inbox_banner')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('approve_bank_notif_notif-1')), findsOneWidget);

      // 1-tap Approve posts to ledger and clears item from pending queue.
      await tester.tap(find.byKey(const Key('approve_bank_notif_notif-1')));
      await tester.pumpAndSettle();

      expect(await fakeService.getPendingNotifications(), isEmpty);
      expect(tester.takeException(), isNull);
    },
  );
}

class _BnLocaleNotifier extends AppLocaleNotifier {
  @override
  AppLocale build() => AppLocale.bn;
}
