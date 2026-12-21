import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:family_finance/features/admin_control/ai_api_keys_widget.dart';

void main() {
  group('AiQuotaClock', () {
    test('detects US Pacific PST vs PDT and computes next Midnight PT', () {
      // December 21, 2026 02:00 UTC -> PST (UTC-8) -> Dec 20, 18:00 PT
      final DateTime winterUtc = DateTime.utc(2026, 12, 21, 2, 0);
      expect(AiQuotaClock.isPacificDst(winterUtc), isFalse);
      expect(AiQuotaClock.pacificDateString(winterUtc), '2026-12-20');
      // Next Midnight PT is Dec 21 00:00 PST = Dec 21 08:00 UTC (6 hours away)
      final DateTime nextWinterReset = AiQuotaClock.nextDailyResetUtc(winterUtc);
      expect(nextWinterReset, DateTime.utc(2026, 12, 21, 8, 0));
      expect(nextWinterReset.difference(winterUtc), const Duration(hours: 6));

      // July 15, 2026 02:00 UTC -> PDT (UTC-7) -> July 14, 19:00 PT
      final DateTime summerUtc = DateTime.utc(2026, 7, 15, 2, 0);
      expect(AiQuotaClock.isPacificDst(summerUtc), isTrue);
      expect(AiQuotaClock.pacificDateString(summerUtc), '2026-07-14');
      // Next Midnight PT is July 15 00:00 PDT = July 15 07:00 UTC (5 hours away)
      final DateTime nextSummerReset = AiQuotaClock.nextDailyResetUtc(summerUtc);
      expect(nextSummerReset, DateTime.utc(2026, 7, 15, 7, 0));
    });

    test('formats countdown and counts in Bengali and English', () {
      expect(
        AiQuotaClock.formatCountdown(
          const Duration(hours: 6, minutes: 14),
          isBn: true,
        ),
        '৬ঘ ১৪মি',
      );
      expect(
        AiQuotaClock.formatCountdown(
          const Duration(hours: 6, minutes: 14),
          isBn: false,
        ),
        '6h 14m',
      );
      expect(
        AiQuotaClock.formatCountdown(const Duration(seconds: 45), isBn: true),
        '৪৫ সে.',
      );
      expect(AiQuotaClock.formatCount(1815, isBn: true), '১,৮১৫');
      expect(AiQuotaClock.formatCount(1815, isBn: false), '1,815');
    });
  });

  group('AiApiKeyEntry quota rollover & cooldown', () {
    test('resets effective daily usage to 0 after Pacific date rolls over', () {
      final DateTime nowUtc = DateTime.utc(2026, 12, 21, 9, 0); // Dec 21 PT
      final AiApiKeyEntry yesterdayKey = AiApiKeyEntry(
        id: 'k1',
        label: 'Primary',
        apiKey: 'AIzaSyTestKey1234567890',
        priorityOrder: 1,
        usageCount: 412,
        dailyUsageCount: 185,
        dailyLimit: 1000,
        usagePtDate: '2026-12-20',
      );
      expect(yesterdayKey.effectiveDailyUsage(nowUtc), 0);
      expect(yesterdayKey.remainingDailyQuota(nowUtc), 1000);

      final AiApiKeyEntry todayKey = yesterdayKey.copyWith(
        usagePtDate: '2026-12-21',
      );
      expect(todayKey.effectiveDailyUsage(nowUtc), 185);
      expect(todayKey.remainingDailyQuota(nowUtc), 815);
    });

    test('uses active cooldown_until for refillRemaining', () {
      final DateTime nowUtc = DateTime.utc(2026, 12, 21, 9, 0, 0);
      final AiApiKeyEntry coolingKey = AiApiKeyEntry(
        id: 'k2',
        label: 'Backup',
        apiKey: 'AIzaSyTestKey0987654321',
        priorityOrder: 2,
        dailyUsageCount: 1000,
        dailyLimit: 1000,
        usagePtDate: '2026-12-21',
        cooldownUntil: nowUtc.add(const Duration(seconds: 45)),
      );
      expect(coolingKey.isCoolingDown(nowUtc), isTrue);
      expect(coolingKey.refillRemaining(nowUtc), const Duration(seconds: 45));
    });
  });

  testWidgets(
    'AdminAiApiKeysCard Option 1 renders pool summary & quota bars cleanly at 360px',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(360, 780);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final DateTime nowUtc = DateTime.now().toUtc();
      final String todayPt = AiQuotaClock.pacificDateString(nowUtc);
      final AiApiKeysRepository repo = AiApiKeysRepository(
        null,
        initialDemoKeys: <AiApiKeyEntry>[
          AiApiKeyEntry(
            id: 'k-1',
            label: 'Primary Gemini Key',
            apiKey: 'AIzaSyPrimaryKey12345678',
            priorityOrder: 1,
            usageCount: 412,
            dailyUsageCount: 185,
            dailyLimit: 1000,
            usagePtDate: todayPt,
          ),
          AiApiKeyEntry(
            id: 'k-2',
            label: 'Backup Gemini Key',
            apiKey: 'AIzaSyBackupKey87654321',
            priorityOrder: 2,
            usageCount: 1050,
            dailyUsageCount: 1000,
            dailyLimit: 1000,
            usagePtDate: todayPt,
            cooldownUntil: nowUtc.add(const Duration(seconds: 45)),
            lastError: 'HTTP 429: Resource exhausted',
          ),
        ],
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            aiApiKeysRepositoryProvider.overrideWithValue(repo),
          ],
          child: const MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                padding: EdgeInsets.all(14),
                child: AdminAiApiKeysCard(isBn: true),
              ),
            ),
          ),
        ),
      );

      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.byKey(const Key('admin_ai_pool_summary_banner')), findsOneWidget);
      expect(find.byKey(const Key('admin_ai_refill_countdown_pill')), findsOneWidget);
      expect(find.text('Primary Gemini Key'), findsOneWidget);
      expect(find.text('Backup Gemini Key'), findsOneWidget);
      expect(find.text('● সক্রিয়'), findsOneWidget);
      expect(find.text('⏳ লিমিট শেষ'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
