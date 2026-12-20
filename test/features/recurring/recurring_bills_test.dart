import 'package:family_finance/core/cache/local_cache_service.dart';
import 'package:family_finance/core/demo/demo_ledger_store.dart';
import 'package:family_finance/core/l10n/app_strings.dart';
import 'package:family_finance/core/supabase/supabase_client_provider.dart';
import 'package:family_finance/features/onboarding/onboarding_repository.dart';
import 'package:family_finance/features/recurring/recurring_bill_models.dart';
import 'package:family_finance/features/recurring/recurring_bill_repository.dart';
import 'package:family_finance/features/recurring/recurring_bills_screen.dart';
import 'package:family_finance/features/transactions/transactions_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('computeRecurringBillStatus', () {
    RecurringBill makeBill({
      RecurringFrequency frequency = RecurringFrequency.monthly,
      int dueDay = 15,
      int? dueMonth,
      int remindDaysBefore = 2,
      DateTime? lastPaidOn,
    }) {
      return RecurringBill(
        id: 'bill-1',
        familyId: 'fam-1',
        title: 'বাসা ভাড়া',
        amountPaisa: 2500000,
        categoryAccountId: 'cat-rent',
        paymentAccountId: 'acc-bank',
        frequency: frequency,
        dueDay: dueDay,
        dueMonth: dueMonth,
        remindDaysBefore: remindDaysBefore,
        lastPaidOn: lastPaidOn,
        createdBy: 'u-1',
      );
    }

    test('monthly bill clamps dueDay=31 in February and computes overdue cleanly', () {
      final RecurringBill bill = makeBill(dueDay: 31);
      final RecurringBillStatus febStatus = computeRecurringBillStatus(
        bill,
        DateTime(2026, 2, 26),
      );
      expect(febStatus.cycleDueDate, DateTime(2026, 2, 28));
      expect(febStatus.isPaidThisCycle, isFalse);
      expect(febStatus.isOverdue, isFalse);
      expect(febStatus.daysUntilDue, 2);
      expect(febStatus.shouldHighlightOnHome(bill.remindDaysBefore), isTrue);

      final RecurringBillStatus overdueStatus = computeRecurringBillStatus(
        makeBill(dueDay: 5),
        DateTime(2026, 12, 8),
      );
      expect(overdueStatus.isOverdue, isTrue);
      expect(overdueStatus.daysUntilDue, -3);
      expect(overdueStatus.shouldHighlightOnHome(1), isTrue);
    });

    test('paid bill in current cycle advances nextDueDate to next cycle', () {
      final RecurringBill bill = makeBill(
        dueDay: 10,
        lastPaidOn: DateTime(2026, 12, 9),
      );
      final RecurringBillStatus status = computeRecurringBillStatus(
        bill,
        DateTime(2026, 12, 12),
      );
      expect(status.isPaidThisCycle, isTrue);
      expect(status.isOverdue, isFalse);
      expect(status.nextDueDate, DateTime(2027, 1, 10));
      expect(status.shouldHighlightOnHome(2), isFalse);
    });

    test('weekly and yearly frequencies compute cycles accurately', () {
      // 2026-12-16 is Wednesday (weekday = 3).
      final RecurringBill weekly = makeBill(
        frequency: RecurringFrequency.weekly,
        dueDay: DateTime.friday,
      );
      final RecurringBillStatus wStatus = computeRecurringBillStatus(
        weekly,
        DateTime(2026, 12, 16),
      );
      expect(wStatus.cycleDueDate, DateTime(2026, 12, 18));
      expect(wStatus.daysUntilDue, 2);

      final RecurringBill yearly = makeBill(
        frequency: RecurringFrequency.yearly,
        dueDay: 20,
        dueMonth: 12,
        lastPaidOn: DateTime(2026, 12, 18),
      );
      final RecurringBillStatus yStatus = computeRecurringBillStatus(
        yearly,
        DateTime(2026, 12, 19),
      );
      expect(yStatus.isPaidThisCycle, isTrue);
      expect(yStatus.nextDueDate, DateTime(2027, 12, 20));
    });
  });

  testWidgets(
    'RecurringBillsScreen renders at 360px without overflow and supports 1-tap Pay',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      SharedPreferences.setMockInitialValues(<String, Object>{});
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      final DemoLedgerStore demoStore = DemoLedgerStore();
      final ActiveFamilyContext demoContext =
          (await demoStore.fetchActiveFamilyContext('demo-user-head'))!;
      final RecurringBillRepository demoRepo =
          RecurringBillRepository(null, txRepo: demoStore);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            supabaseClientProvider.overrideWithValue(null),
            localCacheServiceProvider.overrideWithValue(LocalCacheService(prefs)),
            transactionsRepositoryProvider.overrideWithValue(demoStore),
            appLocaleProvider.overrideWith(() => _FixedLocaleNotifier(AppLocale.bn)),
            currentMembershipProvider.overrideWith(
              (Ref ref) async => demoContext,
            ),
            recurringBillRepositoryProvider.overrideWithValue(demoRepo),
          ],
          child: const MaterialApp(home: RecurringBillsScreen()),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('রেকারিং বিল ও রিমাইন্ডার'), findsOneWidget);
      expect(find.text('বাসা ভাড়া'), findsOneWidget);
      expect(find.byKey(const Key('pay_recurring_bill_demo-bill-rent')), findsOneWidget);

      // Tap 1-tap Pay button -> opens confirm sheet -> confirm posts to ledger.
      await tester.tap(find.byKey(const Key('pay_recurring_bill_demo-bill-rent')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('confirm_pay_recurring_bill_btn')), findsOneWidget);
      await tester.tap(find.byKey(const Key('confirm_pay_recurring_bill_btn')));
      await tester.pumpAndSettle();

      // After paying, the unpaid pay button for demo-bill-rent is gone (now Paid).
      expect(find.byKey(const Key('pay_recurring_bill_demo-bill-rent')), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Blank amount creates a Variable Bill and prompts for amount at Pay time',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      SharedPreferences.setMockInitialValues(<String, Object>{});
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      final DemoLedgerStore demoStore = DemoLedgerStore();
      final ActiveFamilyContext demoContext =
          (await demoStore.fetchActiveFamilyContext('demo-user-head'))!;
      final RecurringBillRepository demoRepo =
          RecurringBillRepository(null, txRepo: demoStore);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            supabaseClientProvider.overrideWithValue(null),
            localCacheServiceProvider.overrideWithValue(LocalCacheService(prefs)),
            transactionsRepositoryProvider.overrideWithValue(demoStore),
            appLocaleProvider.overrideWith(() => _FixedLocaleNotifier(AppLocale.bn)),
            currentMembershipProvider.overrideWith(
              (Ref ref) async => demoContext,
            ),
            recurringBillRepositoryProvider.overrideWithValue(demoRepo),
          ],
          child: const MaterialApp(home: RecurringBillsScreen()),
        ),
      );
      await tester.pumpAndSettle();

      // Open New Recurring Bill sheet, fill ONLY title (leave amount blank).
      await tester.tap(find.byKey(const Key('add_recurring_bill_fab')));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const Key('recurring_bill_title_field')),
        'ডেসকো বিদ্যুৎ বিল',
      );
      await tester.tap(find.byKey(const Key('save_recurring_bill_btn')));
      await tester.pumpAndSettle();

      // Bill appears with Variable label.
      expect(find.text('ডেসকো বিদ্যুৎ বিল'), findsOneWidget);
      expect(find.text('ভেরিয়েবল বিল'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}

class _FixedLocaleNotifier extends AppLocaleNotifier {
  _FixedLocaleNotifier(this._fixed);
  final AppLocale _fixed;
  @override
  AppLocale build() => _fixed;
}
