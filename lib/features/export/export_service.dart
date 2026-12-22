import 'dart:convert';
import 'dart:typed_data';

import '../../core/l10n/app_strings.dart';
import '../../core/models/accounting_models.dart';
import '../../core/money/paisa_formatter.dart';

/// Inclusive list of `YYYY-MM` months from [from] to [to].
List<String> monthsBetween(DateTime from, DateTime to) {
  final List<String> out = <String>[];
  DateTime m = DateTime(from.year, from.month);
  final DateTime end = DateTime(to.year, to.month);
  while (!m.isAfter(end)) {
    out.add('${m.year.toString().padLeft(4, '0')}-${m.month.toString().padLeft(2, '0')}');
    m = DateTime(m.year, m.month + 1);
  }
  return out;
}

String _csvCell(String v) {
  final bool quote =
      v.contains(',') || v.contains('"') || v.contains('\n') || v.contains('\r');
  final String escaped = v.replaceAll('"', '""');
  return quote ? '"$escaped"' : escaped;
}

String _txKindLabel(JournalEntrySummary e, bool bn) {
  if (e.transferSubtype == TransferSubtype.personalDue) {
    return bn ? 'ধার-দেনা' : 'Personal dues';
  }
  return switch (e.txKind) {
    TxKind.income => bn ? 'আয়' : 'Income',
    TxKind.expense => bn ? 'খরচ' : 'Expense',
    TxKind.transfer => bn ? 'ট্রান্সফার' : 'Transfer',
    TxKind.loanBorrow => bn ? 'লোন নেওয়া' : 'Loan borrowed',
    TxKind.loanRepayment => bn ? 'লোন পরিশোধ' : 'Loan repayment',
    TxKind.openingBalance => bn ? 'শুরুর ব্যালান্স' : 'Opening balance',
    TxKind.revaluation => bn ? 'মূল্য সমন্বয়' : 'Revaluation',
  };
}

/// Excel-friendly CSV of [entries] (UTF-8 with BOM so Bengali opens correctly
/// in Excel). Amounts are plain numbers in taka; expenses are negative,
/// income positive, transfers unsigned. Voided entries are left out.
Uint8List buildTransactionsCsv(
  List<JournalEntrySummary> entries, {
  required bool bengali,
}) {
  final bool bn = bengali;
  final List<JournalEntrySummary> rows = entries
      .where((JournalEntrySummary e) => e.status == EntryStatus.posted)
      .toList()
    ..sort((JournalEntrySummary a, JournalEntrySummary b) {
      final int c = a.entryDate.compareTo(b.entryDate);
      return c != 0 ? c : a.createdAt.compareTo(b.createdAt);
    });
  final StringBuffer sb = StringBuffer();
  sb.writeln(<String>[
    bn ? 'তারিখ' : 'Date',
    bn ? 'ধরন' : 'Type',
    bn ? 'খাত / অ্যাকাউন্ট' : 'Category / account',
    bn ? 'অ্যাকাউন্ট' : 'Account',
    bn ? 'টাকা' : 'Amount',
    bn ? 'সদস্য' : 'Member',
    bn ? 'বিবরণ' : 'Description',
  ].map(_csvCell).join(','));
  for (final JournalEntrySummary e in rows) {
    final double taka = e.amountPaisa / 100.0;
    final double signed = e.txKind == TxKind.expense ? -taka : taka;
    final String amount = signed == signed.roundToDouble()
        ? signed.toStringAsFixed(0)
        : signed.toStringAsFixed(2);
    sb.writeln(<String>[
      '${e.entryDate.year.toString().padLeft(4, '0')}-${e.entryDate.month.toString().padLeft(2, '0')}-${e.entryDate.day.toString().padLeft(2, '0')}',
      _txKindLabel(e, bn),
      e.primaryAccountName,
      e.secondaryAccountName,
      amount,
      e.attributedMemberName,
      e.description,
    ].map(_csvCell).join(','));
  }
  final List<int> bytes = <int>[0xEF, 0xBB, 0xBF, ...utf8.encode(sb.toString())];
  return Uint8List.fromList(bytes);
}

/// Totals for the export summary line.
({int income, int expense}) exportTotals(List<JournalEntrySummary> entries) {
  int income = 0;
  int expense = 0;
  for (final JournalEntrySummary e in entries) {
    if (e.status != EntryStatus.posted) continue;
    if (e.txKind == TxKind.income) income += e.amountPaisa;
    if (e.txKind == TxKind.expense) expense += e.amountPaisa;
  }
  return (income: income, expense: expense);
}

/// Human summary such as "১২৩টি লেনদেন · আয় ৳… · খরচ ৳…".
String exportSummaryText(
  List<JournalEntrySummary> entries, {
  required String symbol,
  required AppLocale locale,
}) {
  final ({int income, int expense}) t = exportTotals(entries);
  final int count =
      entries.where((JournalEntrySummary e) => e.status == EntryStatus.posted).length;
  final bool bn = locale == AppLocale.bn;
  final String n = PaisaFormatter.toLocalizedDigits('$count', locale);
  final String inc = PaisaFormatter.format(t.income, symbol: symbol, locale: locale);
  final String exp = PaisaFormatter.format(t.expense, symbol: symbol, locale: locale);
  return bn
      ? '$nটি লেনদেন · আয় $inc · খরচ $exp'
      : '$count transactions · income $inc · expense $exp';
}

/// Full JSON backup: family, members, accounts with balances and every entry
/// with its lines. Meant to be kept safe by the head; not a restore format yet.
Uint8List buildBackupJson({
  required Map<String, dynamic> family,
  required List<Map<String, dynamic>> members,
  required List<Map<String, dynamic>> accounts,
  required List<Map<String, dynamic>> entries,
  required DateTime createdAt,
  required String appVersion,
}) {
  final Map<String, dynamic> doc = <String, dynamic>{
    'format': 'family-finance-backup',
    'version': 1,
    'created_at': createdAt.toUtc().toIso8601String(),
    'app_version': appVersion,
    'family': family,
    'members': members,
    'accounts': accounts,
    'journal_entries': entries,
  };
  return Uint8List.fromList(
    utf8.encode(const JsonEncoder.withIndent('  ').convert(doc)),
  );
}
