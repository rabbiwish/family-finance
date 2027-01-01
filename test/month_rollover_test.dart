import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:family_finance/features/dashboard/dashboard_provider.dart';
import 'package:family_finance/features/transactions/transactions_repository.dart';

void main() {
  test(
    'SelectedYearMonthNotifier auto-advances on calendar month rollover and syncs TransactionFilterNotifier',
    () {
      final ProviderContainer container = ProviderContainer();
      addTearDown(container.dispose);

      final SelectedYearMonthNotifier monthNotifier =
          container.read(selectedYearMonthProvider.notifier);

      // Simulate app launched in December 2026
      monthNotifier.jumpToCurrentMonth(now: DateTime(2026, 12, 31));
      expect(container.read(selectedYearMonthProvider), '2026-12');
      expect(container.read(transactionFilterProvider).yearMonth, '2026-12');

      // Same-month check later on Dec 31 -> no rollover
      expect(
        monthNotifier.syncIfCalendarMonthRolledOver(
          now: DateTime(2026, 12, 31, 23, 59),
        ),
        isFalse,
      );
      expect(container.read(selectedYearMonthProvider), '2026-12');

      // Calendar rolls over to Jan 1, 2027 while app was suspended -> auto-advance!
      expect(
        monthNotifier.syncIfCalendarMonthRolledOver(
          now: DateTime(2027, 1, 1, 8, 0),
        ),
        isTrue,
      );
      expect(container.read(selectedYearMonthProvider), '2027-01');
      expect(container.read(transactionFilterProvider).yearMonth, '2027-01');
    },
  );

  test(
    'SelectedYearMonthNotifier never hijacks intentional historical browsing within the same calendar month',
    () {
      final ProviderContainer container = ProviderContainer();
      addTearDown(container.dispose);

      final SelectedYearMonthNotifier monthNotifier =
          container.read(selectedYearMonthProvider.notifier);

      // App is in January 2027
      monthNotifier.jumpToCurrentMonth(now: DateTime(2027, 1, 3));
      expect(container.read(selectedYearMonthProvider), '2027-01');

      // User intentionally navigates back to December 2026
      monthNotifier.previousMonth();
      expect(container.read(selectedYearMonthProvider), '2026-12');

      // App resumes later on Jan 3 -> must stay on December 2026!
      expect(
        monthNotifier.syncIfCalendarMonthRolledOver(
          now: DateTime(2027, 1, 3, 18, 0),
        ),
        isFalse,
      );
      expect(container.read(selectedYearMonthProvider), '2026-12');
    },
  );
}
