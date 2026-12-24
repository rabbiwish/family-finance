import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:printing/printing.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/money/paisa_formatter.dart';
import '../../core/pdf/formal_pdf_document.dart';
import 'account_statement_models.dart';

/// Builds a printable bank-statement HTML / PDF document for a single
/// account (reused by Android `Printing.convertHtml` and Web `printHtmlDocument`).
class AccountStatementPdfBuilder {
  AccountStatementPdfBuilder._();

  static String _esc(String raw) => FormalPdfDocument.escape(raw);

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
    FormalPdfFonts? fonts,
  }) {
    final AppStrings strings = AppStrings.of(locale);
    final bool isBn = locale == AppLocale.bn;
    final bool isLiability = statement.account.isLiability;
    final String periodLabel =
        '${_formatDate(statement.startDate, locale)} – ${_formatDate(statement.endDate, locale)}';

    // Print statement rows oldest-first (classic bank statement order).
    final List<AccountStatementEntry> chronological =
        statement.entries.reversed.toList();

    String money(int paisa) => _esc(
      PaisaFormatter.format(paisa, symbol: currencySymbol, locale: locale),
    );

    final String colIn =
        isLiability ? strings.statementTotalCharges : strings.statementTotalIn;
    final String colOut =
        isLiability ? strings.statementTotalPaid : strings.statementTotalOut;
    // Money that helps the owner is green: deposits, or payments on a debt.
    final String inCss = isLiability ? 'num' : 'num good';
    final String outCss = isLiability ? 'num good' : 'num';

    final String content = chronological.isEmpty
        ? FormalPdfDocument.emptyNote(strings.noAccountTransactions)
        : FormalPdfDocument.table(
            <String>[
              isBn ? 'তারিখ' : 'Date',
              isBn ? 'বিবরণ' : 'Particulars',
              isBn ? 'সদস্য' : 'Member',
              if (isLiability) ...<String>['>$colOut', '>$colIn'] else ...<String>[
                isBn ? '>বের' : '>Out',
                isBn ? '>জমা' : '>In',
              ],
              isBn ? '>ব্যালেন্স' : '>Balance',
            ],
            <String>[
              for (final AccountStatementEntry e in chronological)
                FormalPdfDocument.row(<FormalCell>[
                  FormalCell(_esc(_formatDate(e.entryDate, locale)), css: 'num-left'),
                  FormalCell(
                    e.description.trim().isEmpty
                        ? _esc(e.counterpartyName)
                        : '${_esc(e.counterpartyName)} <span class="muted">· ${_esc(e.description.trim())}</span>',
                  ),
                  FormalCell(_esc(e.memberName)),
                  FormalCell(
                    e.deltaPaisa < 0 ? money(-e.deltaPaisa) : '',
                    css: outCss,
                  ),
                  FormalCell(
                    e.deltaPaisa > 0 ? money(e.deltaPaisa) : '',
                    css: inCss,
                  ),
                  FormalCell(money(e.runningBalancePaisa), css: 'num strong'),
                ]),
              FormalPdfDocument.totalRow(<FormalCell>[
                const FormalCell(''),
                FormalCell(isBn ? 'মোট' : 'Total'),
                const FormalCell(''),
                FormalCell(money(statement.totalOutPaisa), css: 'num'),
                FormalCell(money(statement.totalInPaisa), css: 'num'),
                FormalCell(money(statement.closingBalancePaisa), css: 'num'),
              ]),
            ],
          );

    return FormalPdfDocument.build(
      locale: locale,
      documentTitle:
          '${statement.account.name} — ${strings.accountStatementTitle}',
      heading: strings.accountStatementTitle,
      subheading: familyName,
      headingRight: statement.account.name,
      infoLeft: <FormalInfo>[
        FormalInfo(isBn ? 'সময়কাল' : 'Period', _esc(periodLabel)),
        FormalInfo(
          isBn ? 'তৈরির তারিখ' : 'Generated',
          _esc(_formatDate(DateTime.now(), locale)),
        ),
        FormalInfo(
          isBn ? 'লেনদেন' : 'Transactions',
          PaisaFormatter.toLocalizedDigits(
            '${chronological.length}${isBn ? 'টি' : ''}',
            locale,
          ),
        ),
      ],
      infoRight: <FormalInfo>[
        FormalInfo(
          strings.openingBalanceLabel,
          money(statement.openingBalancePaisa),
        ),
        FormalInfo(colIn, money(statement.totalInPaisa)),
        FormalInfo(colOut, money(statement.totalOutPaisa)),
        FormalInfo(
          strings.closingBalanceLabel,
          money(statement.closingBalancePaisa),
        ),
      ],
      body: FormalPdfDocument.section(
        isBn ? 'লেনদেনের বিবরণ' : 'Transactions',
        content,
      ),
      footer: '$familyName · ${statement.account.name} · $periodLabel',
      fonts: fonts,
    );
  }

  static Future<Uint8List> generatePdfBytes(
    AccountStatementData statement, {
    required String familyName,
    required String currencySymbol,
    required AppLocale locale,
  }) async {
    final String html = generateHtml(
      statement,
      familyName: familyName,
      currencySymbol: currencySymbol,
      locale: locale,
      fonts: await FormalPdfFonts.load(),
    );
    // ignore: deprecated_member_use
    return Printing.convertHtml(
      format: PdfPageFormat.a4,
      html: html,
    );
  }
}
