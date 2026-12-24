import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:printing/printing.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/money/paisa_formatter.dart';
import '../../core/pdf/formal_pdf_document.dart';
import 'zakat_models.dart';

/// Builds a clean printable Bengali/English Zakat Statement HTML & PDF document.
class ZakatPdfBuilder {
  ZakatPdfBuilder._();

  static String _esc(String raw) => FormalPdfDocument.escape(raw);

  static String _fmt(int paisa, String symbol, AppLocale locale) =>
      PaisaFormatter.format(paisa, symbol: symbol, locale: locale);

  static String _fmtDate(DateTime d, AppLocale locale) {
    final String dd = d.day.toString().padLeft(2, '0');
    final String mm = d.month.toString().padLeft(2, '0');
    final String yyyy = d.year.toString();
    return PaisaFormatter.toLocalizedDigits('$dd/$mm/$yyyy', locale);
  }

  static String _fmtVori(double v, AppLocale locale) {
    final String s =
        v == v.roundToDouble() ? v.toInt().toString() : v.toStringAsFixed(2);
    return PaisaFormatter.toLocalizedDigits(s, locale);
  }

  static String generateHtml(
    ZakatSummary summary, {
    required String familyName,
    required String currencySymbol,
    required AppLocale locale,
    FormalPdfFonts? fonts,
  }) {
    final bool bn = locale == AppLocale.bn;
    final ZakatConfig cfg = summary.config;
    final String yearStr =
        PaisaFormatter.toLocalizedDigits(cfg.year.toString(), locale);

    final String nisabLabel = cfg.nisabStandard == NisabStandard.silver
        ? (bn ? 'রূপার নিসাব (৫২.৫ ভরি)' : 'Silver Nisab (52.5 vori)')
        : (bn ? 'স্বর্ণের নিসাব (৭.৫ ভরি)' : 'Gold Nisab (7.5 vori)');

    final String statusBadge = summary.isZakatDue
        ? (bn ? 'নিসাব পূর্ণ — যাকাত ফরজ' : 'Above Nisab — Zakat Due')
        : (bn ? 'নিসাব পূর্ণ হয়নি' : 'Below Nisab');

    String money(int paisa) => _esc(_fmt(paisa, currencySymbol, locale));
    String line(String label, int paisa) => FormalPdfDocument.row(<FormalCell>[
      FormalCell(_esc(label)),
      FormalCell(money(paisa), css: 'num'),
    ]);

    final String breakdown = FormalPdfDocument.table(
      <String>[bn ? 'খাত' : 'Category', bn ? '>টাকা' : '>Amount'],
      <String>[
        line(
          bn ? 'ক্যাশ, ব্যাংক ও মোবাইল ওয়ালেট' : 'Cash, bank & mobile wallets',
          summary.liquidTotalPaisa,
        ),
        line(
          bn ? 'এফডিআর, ডিপিএস ও সঞ্চয়' : 'FDR, DPS & savings',
          summary.savingsTotalPaisa,
        ),
        line(
          bn ? 'পাওনা টাকা' : 'Money owed to you',
          summary.receivablesTotalPaisa,
        ),
        if (summary.trackedMetalsTotalPaisa > 0)
          line(
            bn ? 'অ্যাপে রাখা স্বর্ণ ও রূপা' : 'Tracked gold & silver',
            summary.trackedMetalsTotalPaisa,
          ),
        if (summary.zakatableLandTotalPaisa > 0)
          line(
            bn ? 'বিক্রির উদ্দেশ্যে রাখা জমি' : 'Land held for resale',
            summary.zakatableLandTotalPaisa,
          ),
        line(
          bn
              ? 'স্বর্ণ (${_fmtVori(cfg.goldVori, locale)} ভরি)'
              : 'Gold (${_fmtVori(cfg.goldVori, locale)} vori)',
          summary.goldValuePaisa,
        ),
        line(
          bn
              ? 'রূপা (${_fmtVori(cfg.silverVori, locale)} ভরি)'
              : 'Silver (${_fmtVori(cfg.silverVori, locale)} vori)',
          summary.silverValuePaisa,
        ),
        if (summary.businessInventoryPaisa > 0)
          line(
            bn
                ? 'ব্যবসায়িক পণ্য ও অন্যান্য যাকাতযোগ্য সম্পদ'
                : 'Business inventory & other zakatable assets',
            summary.businessInventoryPaisa,
          ),
        FormalPdfDocument.row(<FormalCell>[
          FormalCell(
            bn
                ? 'বাদ: ক্রেডিট কার্ড, ঋণ ও দায়'
                : 'Less: credit cards, loans & liabilities',
          ),
          FormalCell(
            summary.totalDeductibleLiabilitiesPaisa == 0
                ? money(0)
                : '-${money(summary.totalDeductibleLiabilitiesPaisa)}',
            css: summary.totalDeductibleLiabilitiesPaisa == 0
                ? 'num'
                : 'num bad',
          ),
        ]),
        FormalPdfDocument.totalRow(<FormalCell>[
          FormalCell(bn ? 'নিট যাকাতযোগ্য সম্পদ' : 'Net zakatable wealth'),
          FormalCell(money(summary.netZakatableWealthPaisa), css: 'num'),
        ]),
        FormalPdfDocument.totalRow(<FormalCell>[
          FormalCell(bn ? 'প্রদেয় যাকাত (২.৫%)' : 'Zakat payable (2.5%)'),
          FormalCell(money(summary.zakatPayablePaisa), css: 'num'),
        ]),
      ],
    );

    final String payments = cfg.payments.isEmpty
        ? FormalPdfDocument.emptyNote(
            bn
                ? 'এই বছরে এখনো কোনো যাকাত পরিশোধ রেকর্ড করা হয়নি।'
                : 'No Zakat payments recorded for this year yet.',
          )
        : FormalPdfDocument.table(
            <String>[
              bn ? 'তারিখ' : 'Date',
              bn ? 'প্রাপক / বিবরণ' : 'Recipient / Note',
              bn ? 'অ্যাকাউন্ট' : 'Account',
              bn ? '>টাকা' : '>Amount',
            ],
            <String>[
              for (final ZakatPaymentRecord p in cfg.payments)
                FormalPdfDocument.row(<FormalCell>[
                  FormalCell(_esc(_fmtDate(p.paidDate, locale))),
                  FormalCell(
                    _esc(
                      p.recipient.isEmpty
                          ? (bn ? 'যাকাত পরিশোধ' : 'Zakat Payment')
                          : p.recipient,
                    ),
                  ),
                  FormalCell(_esc(p.accountName.isEmpty ? '—' : p.accountName)),
                  FormalCell(money(p.amountPaisa), css: 'num'),
                ]),
              FormalPdfDocument.totalRow(<FormalCell>[
                const FormalCell(''),
                FormalCell(bn ? 'মোট পরিশোধ' : 'Total paid'),
                const FormalCell(''),
                FormalCell(money(summary.paidPaisa), css: 'num'),
              ]),
            ],
          );

    return FormalPdfDocument.build(
      locale: locale,
      documentTitle:
          '${bn ? 'যাকাত বিবরণী' : 'Zakat Statement'} $yearStr — $familyName',
      heading: bn ? 'যাকাত বিবরণী' : 'Zakat Statement',
      subheading: familyName,
      headingRight: yearStr,
      infoLeft: <FormalInfo>[
        FormalInfo(nisabLabel, money(summary.nisabThresholdPaisa)),
        FormalInfo(bn ? 'অবস্থা' : 'Status', _esc(statusBadge)),
        FormalInfo(
          bn ? 'তৈরির তারিখ' : 'Generated',
          _esc(_fmtDate(DateTime.now(), locale)),
        ),
      ],
      infoRight: <FormalInfo>[
        FormalInfo(
          bn ? 'প্রদেয় যাকাত (২.৫%)' : 'Zakat payable (2.5%)',
          money(summary.zakatPayablePaisa),
        ),
        FormalInfo(
          bn ? 'পরিশোধিত' : 'Paid so far',
          money(summary.paidPaisa),
          css: 'good',
        ),
        FormalInfo(
          bn ? 'বাকি যাকাত' : 'Remaining',
          money(summary.remainingPaisa),
        ),
      ],
      body:
          FormalPdfDocument.section(
            bn
                ? '১. যাকাতযোগ্য সম্পদ ও দায়ের হিসাব'
                : '1. Zakatable Assets & Liabilities',
            breakdown +
                FormalPdfDocument.emptyNote(
                  bn
                      ? 'ব্যক্তিগত বসতবাড়ি ও ব্যবহার্য স্থায়ী সম্পদ বাদ রাখা হয়েছে।'
                      : 'Personal fixed assets (home, car) are excluded.',
                ),
          ) +
          FormalPdfDocument.section(
            bn ? '২. পরিশোধের ইতিহাস' : '2. Payment History',
            payments,
          ),
      footer: '$familyName · ${bn ? 'যাকাত' : 'Zakat'} $yearStr',
      fonts: fonts,
    );
  }

  static Future<Uint8List> generatePdfBytes(
    ZakatSummary summary, {
    required String familyName,
    required String currencySymbol,
    required AppLocale locale,
  }) async {
    final String html = generateHtml(
      summary,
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
