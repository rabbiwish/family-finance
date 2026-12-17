import 'dart:convert';
import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:printing/printing.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/money/paisa_formatter.dart';
import 'account_statement_models.dart';

/// Builds a classic printable bank-statement HTML / PDF document for a single
/// account (reused by Android `Printing.convertHtml` and Web `printHtmlDocument`).
class AccountStatementPdfBuilder {
  AccountStatementPdfBuilder._();

  static String _esc(String raw) => const HtmlEscape().convert(raw);

  static String _formatDate(DateTime d, AppLocale locale) {
    final String dd = d.day.toString().padLeft(2, '0');
    final String mm = d.month.toString().padLeft(2, '0');
    final String yyyy = d.year.toString();
    return PaisaFormatter.toLocalizedDigits('$dd/$mm/$yyyy', locale);
  }

  static String generateHtml(
    AccountStatementData statement, {
    required String familyName,
    required String currencySymbol,
    required AppLocale locale,
  }) {
    final AppStrings strings = AppStrings.of(locale);
    final bool isBn = locale == AppLocale.bn;
    final bool isLiability = statement.account.isLiability;
    final String periodLabel =
        '${_formatDate(statement.startDate, locale)} – ${_formatDate(statement.endDate, locale)}';

    // Print statement rows oldest-first (classic bank statement order).
    final List<AccountStatementEntry> chronological =
        statement.entries.reversed.toList();

    final StringBuffer rowsHtml = StringBuffer();
    if (chronological.isEmpty) {
      rowsHtml.writeln(
        '<tr><td colspan="6" class="empty">${_esc(strings.noAccountTransactions)}</td></tr>',
      );
    } else {
      for (final AccountStatementEntry e in chronological) {
        final String particulars = e.description.trim().isNotEmpty
            ? '${e.counterpartyName} — ${e.description.trim()}'
            : e.counterpartyName;
        final String inText = e.deltaPaisa > 0
            ? PaisaFormatter.format(
                e.deltaPaisa,
                symbol: currencySymbol,
                locale: locale,
              )
            : '—';
        final String outText = e.deltaPaisa < 0
            ? PaisaFormatter.format(
                -e.deltaPaisa,
                symbol: currencySymbol,
                locale: locale,
              )
            : '—';
        final String balText = PaisaFormatter.format(
          e.runningBalancePaisa,
          symbol: currencySymbol,
          locale: locale,
        );
        rowsHtml.writeln('''
          <tr>
            <td>${_esc(_formatDate(e.entryDate, locale))}</td>
            <td>${_esc(particulars)}</td>
            <td>${_esc(e.memberName)}</td>
            <td class="num out">${_esc(outText)}</td>
            <td class="num in">${_esc(inText)}</td>
            <td class="num bal">${_esc(balText)}</td>
          </tr>
        ''');
      }
    }

    final String openingText = PaisaFormatter.format(
      statement.openingBalancePaisa,
      symbol: currencySymbol,
      locale: locale,
    );
    final String closingText = PaisaFormatter.format(
      statement.closingBalancePaisa,
      symbol: currencySymbol,
      locale: locale,
    );
    final String totalInText = PaisaFormatter.format(
      statement.totalInPaisa,
      symbol: currencySymbol,
      locale: locale,
    );
    final String totalOutText = PaisaFormatter.format(
      statement.totalOutPaisa,
      symbol: currencySymbol,
      locale: locale,
    );

    final String colIn =
        isLiability ? strings.statementTotalCharges : strings.statementTotalIn;
    final String colOut =
        isLiability ? strings.statementTotalPaid : strings.statementTotalOut;

    return '''
<!DOCTYPE html>
<html lang="${isBn ? 'bn' : 'en'}">
<head>
  <meta charset="utf-8" />
  <title>${_esc(statement.account.name)} — ${_esc(strings.accountStatementTitle)}</title>
  <style>
    @page { size: A4; margin: 14mm; }
    body { font-family: "Noto Sans Bengali", "Inter", system-ui, -apple-system, sans-serif; color: #0F172A; font-size: 12px; margin: 0; }
    .header { display: flex; justify-content: space-between; align-items: flex-end; border-bottom: 2px solid #0B6E5F; padding-bottom: 10px; margin-bottom: 14px; }
    .brand { font-size: 18px; font-weight: 700; color: #0B6E5F; }
    .sub { font-size: 12px; color: #475569; margin-top: 2px; }
    .meta { text-align: right; font-size: 11px; color: #475569; }
    .summary { display: grid; grid-template-columns: repeat(4, 1fr); gap: 8px; margin-bottom: 14px; }
    .box { border: 1px solid #CBD5E1; border-radius: 6px; padding: 8px 10px; background: #F8FAFC; }
    .box .lbl { font-size: 10px; color: #64748B; text-transform: uppercase; letter-spacing: 0.3px; }
    .box .val { font-size: 14px; font-weight: 700; margin-top: 3px; }
    .val.in { color: #15803D; }
    .val.out { color: #B91C1C; }
    table { width: 100%; border-collapse: collapse; margin-top: 6px; }
    th { background: #F1F5F9; color: #334155; font-size: 11px; font-weight: 700; text-align: left; padding: 7px 6px; border-top: 1px solid #94A3B8; border-bottom: 1px solid #94A3B8; }
    td { padding: 6px; border-bottom: 1px solid #E2E8F0; vertical-align: top; }
    th.num, td.num { text-align: right; white-space: nowrap; }
    td.in { color: #15803D; font-weight: 600; }
    td.out { color: #B91C1C; font-weight: 600; }
    td.bal { font-weight: 700; color: #0F172A; }
    td.empty { text-align: center; padding: 20px; color: #64748B; }
    .footer { margin-top: 18px; font-size: 10px; color: #64748B; display: flex; justify-content: space-between; border-top: 1px solid #E2E8F0; padding-top: 8px; }
  </style>
</head>
<body>
  <div class="header">
    <div>
      <div class="brand">${_esc(familyName)}</div>
      <div class="sub">${_esc(strings.accountStatementTitle)} · <strong>${_esc(statement.account.name)}</strong></div>
    </div>
    <div class="meta">
      <div>${isBn ? 'সময়কাল:' : 'Period:'} <strong>${_esc(periodLabel)}</strong></div>
      <div>${isBn ? 'প্রস্তুত:' : 'Generated:'} ${_esc(_formatDate(DateTime.now(), locale))}</div>
    </div>
  </div>

  <div class="summary">
    <div class="box"><div class="lbl">${_esc(strings.openingBalanceLabel)}</div><div class="val">${_esc(openingText)}</div></div>
    <div class="box"><div class="lbl">${_esc(colIn)}</div><div class="val ${isLiability ? 'out' : 'in'}">${_esc(totalInText)}</div></div>
    <div class="box"><div class="lbl">${_esc(colOut)}</div><div class="val ${isLiability ? 'in' : 'out'}">${_esc(totalOutText)}</div></div>
    <div class="box"><div class="lbl">${_esc(strings.closingBalanceLabel)}</div><div class="val">${_esc(closingText)}</div></div>
  </div>

  <table>
    <thead>
      <tr>
        <th>${isBn ? 'তারিখ' : 'Date'}</th>
        <th>${isBn ? 'খাত ও বিবরণ' : 'Particulars'}</th>
        <th>${isBn ? 'সদস্য' : 'Member'}</th>
        <th class="num">${_esc(colOut)}</th>
        <th class="num">${_esc(colIn)}</th>
        <th class="num">${isBn ? 'ব্যালেন্স' : 'Balance'}</th>
      </tr>
    </thead>
    <tbody>
      $rowsHtml
    </tbody>
  </table>

  <div class="footer">
    <span>Family Finance</span>
    <span>${_esc(statement.account.name)} · ${_esc(periodLabel)}</span>
  </div>
</body>
</html>
''';
  }

  static Future<Uint8List> generatePdfBytes(
    AccountStatementData statement, {
    required String familyName,
    required String currencySymbol,
    required AppLocale locale,
  }) {
    final String html = generateHtml(
      statement,
      familyName: familyName,
      currencySymbol: currencySymbol,
      locale: locale,
    );
    // ignore: deprecated_member_use
    return Printing.convertHtml(
      format: PdfPageFormat.a4,
      html: html,
    );
  }
}
