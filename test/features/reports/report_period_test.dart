import 'package:family_finance/core/demo/demo_ledger_store.dart';
import 'package:family_finance/core/l10n/app_strings.dart';
import 'package:family_finance/core/models/accounting_models.dart';
import 'package:family_finance/features/reports/report_period.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('ReportRange', () {
    test('week runs Saturday to Friday', () {
      // 2026-12-06 is a Sunday.
      final ReportRange w =
          ReportRange.containing(ReportPeriod.week, DateTime(2026, 12, 6));
      expect(w.startIso, '2026-12-05');
      expect(w.endIso, '2026-12-11');
      expect(w.start.weekday, DateTime.saturday);
      // A Saturday starts its own week; a Friday ends it.
      expect(
        ReportRange.containing(ReportPeriod.week, DateTime(2026, 12, 5)),
        w,
      );
      expect(
        ReportRange.containing(ReportPeriod.week, DateTime(2026, 12, 11)),
        w,
      );
    });

    test('day, month and year boundaries and shifting', () {
      final ReportRange d =
          ReportRange.containing(ReportPeriod.day, DateTime(2026, 3, 1, 15));
      expect(d.startIso, '2026-03-01');
      expect(d.endIso, '2026-03-01');
      expect(d.shift(-1).startIso, '2026-02-28');

      final ReportRange m = ReportRange.month('2026-02');
      expect(m.endIso, '2026-02-28');
      expect(m.shift(-2).yearMonth, '2025-12');

      final ReportRange y =
          ReportRange.containing(ReportPeriod.year, DateTime(2026, 7, 9));
      expect(y.startIso, '2026-01-01');
      expect(y.endIso, '2026-12-31');
      expect(y.shift(1).startIso, '2027-01-01');

      final ReportRange w =
          ReportRange.containing(ReportPeriod.week, DateTime(2026, 12, 6));
      expect(w.shift(-1).startIso, '2026-11-28');
    });

    test('labels in Bengali', () {
      final AppStrings bn = AppStrings.of(AppLocale.bn);
      expect(
        ReportRange.containing(ReportPeriod.day, DateTime(2026, 12, 6))
            .label(bn),
        '৬ ${bn.monthName(12)} ২০২৬',
      );
      expect(
        ReportRange.containing(ReportPeriod.year, DateTime(2026, 1, 1))
            .label(bn),
        '২০২৬',
      );
      expect(
        ReportRange.containing(ReportPeriod.week, DateTime(2026, 12, 2))
            .label(bn),
        '২৮ ${bn.monthName(11)} – ৪ ${bn.monthName(12)} ২০২৬',
      );
    });
  });

  group('Demo period reports', () {
    test('daily totals add up to the monthly total; year covers the months',
        () async {
      final DemoLedgerStore store = DemoLedgerStore();
      final String ym = ReportRange.isoMonth(DateTime.now());
      final MonthlyReportData month =
          await store.fetchMonthlyReport(familyId: 'f', yearMonth: ym);

      final ReportRange monthRange = ReportRange.month(ym);
      int dailyIncome = 0;
      int dailyExpense = 0;
      for (DateTime d = monthRange.start;
          !d.isAfter(monthRange.end);
          d = DateTime(d.year, d.month, d.day + 1)) {
        final MonthlyReportData day = await store.fetchPeriodReport(
          familyId: 'f',
          range: ReportRange.containing(ReportPeriod.day, d),
        );
        expect(day.period, 'DAY');
        dailyIncome += day.monthIncomePaisa;
        dailyExpense += day.monthExpensePaisa;
      }
      expect(dailyIncome, month.monthIncomePaisa);
      expect(dailyExpense, month.monthExpensePaisa);

      final MonthlyReportData year = await store.fetchPeriodReport(
        familyId: 'f',
        range: ReportRange.containing(ReportPeriod.year, DateTime.now()),
      );
      expect(year.period, 'YEAR');
      expect(year.monthIncomePaisa, greaterThanOrEqualTo(month.monthIncomePaisa));
      expect(year.sixMonthTrend, hasLength(6));
      expect(year.sixMonthTrend.last.yearMonth, '${DateTime.now().year}');
      // The balance sheet at the end of the year equals the one at the end of
      // December.
      expect(year.isBalanced, isTrue);

      // JSON round trip keeps the period fields (used by the offline cache).
      expect(MonthlyReportData.fromJson(year.toJson()), year);
    });
  });
}
