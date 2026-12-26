import 'dart:convert';

import 'package:family_finance/core/l10n/app_strings.dart';
import 'package:family_finance/core/models/accounting_models.dart';
import 'package:family_finance/features/export/export_service.dart';
import 'package:family_finance/features/transactions/transactions_calendar_screen.dart';
import 'package:flutter_test/flutter_test.dart';

JournalEntrySummary _e(
  String id,
  DateTime d,
  TxKind kind,
  int paisa, {
  String primary = 'বাজার',
  String secondary = 'হাতের টাকা',
  String description = '',
  EntryStatus status = EntryStatus.posted,
}) =>
    JournalEntrySummary(
      id: id,
      entryDate: d,
      txKind: kind,
      amountPaisa: paisa,
      primaryAccountName: primary,
      secondaryAccountName: secondary,
      attributedMemberId: 'm1',
      attributedMemberName: 'রকিব',
      createdByMemberId: 'm1',
      createdAt: d,
      description: description,
      status: status,
    );

void main() {
  test('CSV has a UTF-8 BOM, Bengali header, signed amounts and escaping', () {
    final List<JournalEntrySummary> entries = <JournalEntrySummary>[
      _e('2', DateTime(2026, 12, 5), TxKind.income, 5000000, primary: 'বেতন'),
      _e('1', DateTime(2026, 12, 2), TxKind.expense, 123450,
          description: 'চাল, ডাল "ভালো"'),
      _e('3', DateTime(2026, 12, 3), TxKind.expense, 99900,
          status: EntryStatus.voided),
    ];
    final List<int> bytes = buildTransactionsCsv(entries, bengali: true);
    expect(bytes.take(3).toList(), <int>[0xEF, 0xBB, 0xBF]);
    final List<String> lines =
        utf8.decode(bytes.skip(3).toList()).trim().split('\n');
    expect(lines.first, startsWith('তারিখ,ধরন,'));
    expect(lines.length, 3, reason: 'voided entry is left out');
    // Sorted by date: the 2 Dec expense comes first.
    expect(lines[1], startsWith('2026-12-02,খরচ,বাজার,হাতের টাকা,-1234.50,রকিব,'));
    expect(lines[1], endsWith('"চাল, ডাল ""ভালো"""'));
    expect(lines[2], startsWith('2026-12-05,আয়,বেতন,হাতের টাকা,50000,'));

    final ({int income, int expense}) t = exportTotals(entries);
    expect(t.income, 5000000);
    expect(t.expense, 123450);
    expect(
      exportSummaryText(entries, symbol: '৳', locale: AppLocale.bn),
      startsWith('২টি লেনদেন'),
    );
  });

  test('monthsBetween covers year ends', () {
    expect(
      monthsBetween(DateTime(2025, 11, 20), DateTime(2026, 2, 1)),
      <String>['2025-11', '2025-12', '2026-01', '2026-02'],
    );
  });

  test('backup JSON carries format, version and entries', () {
    final Map<String, dynamic> doc = jsonDecode(
      utf8.decode(
        buildBackupJson(
          family: <String, dynamic>{'id': 'f1'},
          members: const <Map<String, dynamic>>[],
          accounts: const <Map<String, dynamic>>[
            <String, dynamic>{'id': 'a1'},
          ],
          entries: const <Map<String, dynamic>>[
            <String, dynamic>{'id': 'e1'},
          ],
          createdAt: DateTime.utc(2026, 12, 22),
          appVersion: '1.4.6+47',
        ),
      ),
    ) as Map<String, dynamic>;
    expect(doc['format'], 'family-finance-backup');
    expect(doc['version'], 1);
    expect((doc['journal_entries'] as List).length, 1);
    expect(doc['app_version'], '1.4.6+47');
  });

  test('calendar totals keep income, expense and transfers apart', () {
    final Map<int, KindTotals> t = dailyKindTotals(<JournalEntrySummary>[
      _e('a', DateTime(2026, 12, 2), TxKind.expense, 10000),
      _e('b', DateTime(2026, 12, 2), TxKind.expense, 5000),
      _e('c', DateTime(2026, 12, 2), TxKind.income, 900000),
      _e('d', DateTime(2026, 12, 9), TxKind.expense, 7000,
          status: EntryStatus.voided),
      _e('e', DateTime(2026, 12, 9), TxKind.transfer, 7000),
    ]);
    expect(t, <int, KindTotals>{
      2: (income: 900000, expense: 15000, transfer: 0),
      9: (income: 0, expense: 0, transfer: 7000),
    });
    expect(compactTaka(95000, AppLocale.en), '950');
    expect(compactTaka(120000, AppLocale.en), '1.2k');
    expect(compactTaka(1500000, AppLocale.en), '15k');
    expect(compactTaka(13000000, AppLocale.en), '1.3L');
    expect(compactTaka(120000, AppLocale.bn), '১.২k');
  });
}
