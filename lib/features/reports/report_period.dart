import 'package:flutter/foundation.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/money/paisa_formatter.dart';

/// Length of a report: one day, one week (Saturday–Friday), one calendar
/// month or one calendar year.
enum ReportPeriod { day, week, month, year }

extension ReportPeriodX on ReportPeriod {
  /// Code sent to the `get_period_report` RPC and stored in cached JSON.
  String get code => switch (this) {
    ReportPeriod.day => 'DAY',
    ReportPeriod.week => 'WEEK',
    ReportPeriod.month => 'MONTH',
    ReportPeriod.year => 'YEAR',
  };

  static ReportPeriod fromCode(String? code) => switch (code) {
    'DAY' => ReportPeriod.day,
    'WEEK' => ReportPeriod.week,
    'YEAR' => ReportPeriod.year,
    _ => ReportPeriod.month,
  };

  /// Short tab label: দৈনিক / সাপ্তাহিক / মাসিক / বাৎসরিক.
  String chipLabel(AppStrings s) => switch (this) {
    ReportPeriod.day => s.isBengali ? 'দৈনিক' : 'Daily',
    ReportPeriod.week => s.isBengali ? 'সাপ্তাহিক' : 'Weekly',
    ReportPeriod.month => s.isBengali ? 'মাসিক' : 'Monthly',
    ReportPeriod.year => s.isBengali ? 'বাৎসরিক' : 'Yearly',
  };

  String reportTitle(AppStrings s) => switch (this) {
    ReportPeriod.day => s.isBengali ? 'দৈনিক রিপোর্ট' : 'Daily Report',
    ReportPeriod.week => s.isBengali ? 'সাপ্তাহিক রিপোর্ট' : 'Weekly Report',
    ReportPeriod.month => s.monthlyReportTitle,
    ReportPeriod.year => s.isBengali ? 'বাৎসরিক রিপোর্ট' : 'Yearly Report',
  };

  String incomeLabel(AppStrings s) => this == ReportPeriod.month
      ? s.monthlyIncome
      : (s.isBengali ? '${chipLabel(s)} আয়' : 'Income');

  String expenseLabel(AppStrings s) => this == ReportPeriod.month
      ? s.monthlyExpense
      : (s.isBengali ? '${chipLabel(s)} খরচ' : 'Expense');

  /// "vs previous period" suffix for the net-worth change.
  String vsPrevious(AppStrings s) => switch (this) {
    ReportPeriod.day => s.isBengali ? 'গতকালের চেয়ে' : 'vs yesterday',
    ReportPeriod.week => s.isBengali ? 'গত সপ্তাহের চেয়ে' : 'vs last week',
    ReportPeriod.month => s.vsLastMonth,
    ReportPeriod.year => s.isBengali ? 'গত বছরের চেয়ে' : 'vs last year',
  };

  String trendTitle(AppStrings s) => switch (this) {
    ReportPeriod.day => s.isBengali ? '৬ দিনের প্রবণতা' : '6-Day Trend',
    ReportPeriod.week => s.isBengali ? '৬ সপ্তাহের প্রবণতা' : '6-Week Trend',
    ReportPeriod.month => s.sixMonthTrendTitle,
    ReportPeriod.year => s.isBengali ? '৬ বছরের প্রবণতা' : '6-Year Trend',
  };

  String noExpenses(AppStrings s) => switch (this) {
    ReportPeriod.month => s.noExpensesThisMonth,
    _ => s.isBengali ? 'এই সময়ে কোনো খরচ নেই' : 'No expenses in this period',
  };

  String noIncome(AppStrings s) => switch (this) {
    ReportPeriod.month =>
      s.isBengali
          ? 'এই মাসে এখনো কোনো আয় নেই'
          : 'No income recorded this month',
    _ => s.isBengali ? 'এই সময়ে কোনো আয় নেই' : 'No income in this period',
  };

  String previousTooltip(AppStrings s) => switch (this) {
    ReportPeriod.day => s.isBengali ? 'আগের দিন' : 'Previous day',
    ReportPeriod.week => s.isBengali ? 'আগের সপ্তাহ' : 'Previous week',
    ReportPeriod.month => s.isBengali ? 'আগের মাস' : 'Previous month',
    ReportPeriod.year => s.isBengali ? 'আগের বছর' : 'Previous year',
  };

  String nextTooltip(AppStrings s) => switch (this) {
    ReportPeriod.day => s.isBengali ? 'পরের দিন' : 'Next day',
    ReportPeriod.week => s.isBengali ? 'পরের সপ্তাহ' : 'Next week',
    ReportPeriod.month => s.isBengali ? 'পরের মাস' : 'Next month',
    ReportPeriod.year => s.isBengali ? 'পরের বছর' : 'Next year',
  };
}

/// One concrete reporting range, e.g. the week 2026-11-28 … 2026-12-04.
@immutable
class ReportRange {
  const ReportRange._(this.period, this.start, this.end);

  /// The range of [period] that contains [date]. Weeks run Saturday–Friday.
  factory ReportRange.containing(ReportPeriod period, DateTime date) {
    final DateTime d = DateTime(date.year, date.month, date.day);
    switch (period) {
      case ReportPeriod.day:
        return ReportRange._(period, d, d);
      case ReportPeriod.week:
        // DateTime.saturday == 6; days since the last Saturday.
        final int back = (d.weekday - DateTime.saturday) % 7;
        final DateTime s = DateTime(d.year, d.month, d.day - back);
        return ReportRange._(period, s, DateTime(s.year, s.month, s.day + 6));
      case ReportPeriod.month:
        return ReportRange._(
          period,
          DateTime(d.year, d.month, 1),
          DateTime(d.year, d.month + 1, 0),
        );
      case ReportPeriod.year:
        return ReportRange._(
          period,
          DateTime(d.year, 1, 1),
          DateTime(d.year, 12, 31),
        );
    }
  }

  /// The month range for a `YYYY-MM` string.
  factory ReportRange.month(String yearMonth) {
    final List<String> p = yearMonth.split('-');
    return ReportRange.containing(
      ReportPeriod.month,
      DateTime(int.parse(p[0]), int.parse(p[1]), 1),
    );
  }

  final ReportPeriod period;
  final DateTime start;
  final DateTime end;

  /// The next (+1) or previous (-1) range of the same kind.
  ReportRange shift(int delta) => switch (period) {
    ReportPeriod.day => ReportRange.containing(
      period,
      DateTime(start.year, start.month, start.day + delta),
    ),
    ReportPeriod.week => ReportRange.containing(
      period,
      DateTime(start.year, start.month, start.day + 7 * delta),
    ),
    ReportPeriod.month => ReportRange.containing(
      period,
      DateTime(start.year, start.month + delta, 1),
    ),
    ReportPeriod.year => ReportRange.containing(
      period,
      DateTime(start.year + delta, 1, 1),
    ),
  };

  String get yearMonth => isoMonth(start);
  String get startIso => isoDate(start);
  String get endIso => isoDate(end);

  /// Stable id used in cache keys and file names.
  String get key => '${period.code}_$startIso';

  /// Human label: "৬ ডিসেম্বর ২০২৬", "২৯ নভেম্বর – ৫ ডিসেম্বর ২০২৬",
  /// "ডিসেম্বর ২০২৬" or "২০২৬".
  String label(AppStrings s) {
    String digits(String v) => PaisaFormatter.toLocalizedDigits(v, s.locale);
    String dayMonth(DateTime d) =>
        '${digits('${d.day}')} ${s.monthName(d.month)}';
    switch (period) {
      case ReportPeriod.day:
        return '${dayMonth(start)} ${digits('${start.year}')}';
      case ReportPeriod.week:
        final String left = start.year == end.year
            ? dayMonth(start)
            : '${dayMonth(start)} ${digits('${start.year}')}';
        return '$left – ${dayMonth(end)} ${digits('${end.year}')}';
      case ReportPeriod.month:
        return s.formatMonthYear(yearMonth);
      case ReportPeriod.year:
        return digits('${start.year}');
    }
  }

  static String isoDate(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  static String isoMonth(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}';

  @override
  bool operator ==(Object other) =>
      other is ReportRange &&
      other.period == period &&
      other.start == start &&
      other.end == end;

  @override
  int get hashCode => Object.hash(period, start, end);

  @override
  String toString() => 'ReportRange($key..$endIso)';
}

/// Short axis label for one trend bucket key returned by the server:
/// `YYYY-MM-DD` (day/week), `YYYY-MM` (month) or `YYYY` (year).
String trendBucketShortLabel(String key, ReportPeriod period, AppStrings s) {
  String digits(String v) => PaisaFormatter.toLocalizedDigits(v, s.locale);
  final List<String> p = key.split('-');
  switch (period) {
    case ReportPeriod.year:
      return digits(p.first);
    case ReportPeriod.month:
      final int? m = p.length > 1 ? int.tryParse(p[1]) : null;
      if (m == null) return key;
      final String name = s.monthName(m);
      return s.isBengali ? name : name.substring(0, 3);
    case ReportPeriod.day:
    case ReportPeriod.week:
      if (p.length < 3) return key;
      final int? m = int.tryParse(p[1]);
      final int? d = int.tryParse(p[2]);
      if (m == null || d == null) return key;
      return digits('$d/$m');
  }
}

/// Long label for a trend bucket (tooltip).
String trendBucketLongLabel(String key, ReportPeriod period, AppStrings s) {
  final List<String> p = key.split('-');
  switch (period) {
    case ReportPeriod.year:
      return PaisaFormatter.toLocalizedDigits(p.first, s.locale);
    case ReportPeriod.month:
      return s.formatMonthYear(key);
    case ReportPeriod.day:
    case ReportPeriod.week:
      if (p.length < 3) return key;
      final DateTime? d = DateTime.tryParse(key);
      if (d == null) return key;
      return ReportRange.containing(period, d).label(s);
  }
}
