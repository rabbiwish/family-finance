import 'dart:convert';
import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:printing/printing.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/money/paisa_formatter.dart';
import 'zakat_models.dart';

/// Builds a clean printable Bengali/English Zakat Statement HTML & PDF document.
class ZakatPdfBuilder {
  ZakatPdfBuilder._();

  static String _esc(String raw) => const HtmlEscape().convert(raw);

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

    final StringBuffer paymentRows = StringBuffer();
    if (cfg.payments.isEmpty) {
      paymentRows.writeln(
        '<tr><td colspan="4" class="empty">${bn ? 'এই বছরে এখনো কোনো যাকাত পরিশোধ রেকর্ড করা হয়নি।' : 'No Zakat payments recorded for this year yet.'}</td></tr>',
      );
    } else {
      for (final ZakatPaymentRecord p in cfg.payments) {
        paymentRows.writeln('''
          <tr>
            <td>${_esc(_fmtDate(p.paidDate, locale))}</td>
            <td>${_esc(p.recipient.isEmpty ? (bn ? 'যাকাত পরিশোধ' : 'Zakat Payment') : p.recipient)}</td>
            <td>${_esc(p.accountName.isEmpty ? '—' : p.accountName)}</td>
            <td class="num in">${_esc(_fmt(p.amountPaisa, currencySymbol, locale))}</td>
          </tr>
        ''');
      }
    }

    return '''
<!DOCTYPE html>
<html lang="${bn ? 'bn' : 'en'}">
<head>
  <meta charset="utf-8" />
  <title>${bn ? 'যাকাত বিবরণী' : 'Zakat Statement'} $yearStr — ${_esc(familyName)}</title>
  <style>
    @page { size: A4; margin: 14mm; }
    body { font-family: "Noto Sans Bengali", "Inter", system-ui, -apple-system, sans-serif; color: #0F172A; font-size: 12px; margin: 0; }
    .header { display: flex; justify-content: space-between; align-items: flex-end; border-bottom: 2px solid #0B6E5F; padding-bottom: 10px; margin-bottom: 14px; }
    .brand { font-size: 18px; font-weight: 700; color: #0B6E5F; }
    .sub { font-size: 12px; color: #475569; margin-top: 2px; }
    .meta { text-align: right; font-size: 11px; color: #475569; }
    .hero { background: linear-gradient(135deg, #064E3B 0%, #0B6E5F 65%, #B45309 135%); color: #fff; border-radius: 10px; padding: 14px 16px; margin-bottom: 16px; display: flex; justify-content: space-between; align-items: center; }
    .hero-val { font-size: 24px; font-weight: 800; color: #FDE68A; margin: 4px 0; }
    .hero-sub { font-size: 11px; opacity: 0.92; }
    .badge { background: rgba(255,255,255,0.2); padding: 4px 10px; border-radius: 999px; font-size: 11px; font-weight: 700; display: inline-block; }
    .summary { display: grid; grid-template-columns: repeat(3, 1fr); gap: 8px; margin-bottom: 16px; }
    .box { border: 1px solid #CBD5E1; border-radius: 6px; padding: 8px 10px; background: #F8FAFC; }
    .box .lbl { font-size: 10px; color: #64748B; }
    .box .val { font-size: 14px; font-weight: 700; margin-top: 3px; }
    h3 { font-size: 13px; color: #0B6E5F; margin: 14px 0 6px; }
    table { width: 100%; border-collapse: collapse; }
    th { background: #F1F5F9; color: #334155; font-size: 11px; font-weight: 700; text-align: left; padding: 7px 8px; border-top: 1px solid #94A3B8; border-bottom: 1px solid #94A3B8; }
    td { padding: 7px 8px; border-bottom: 1px solid #E2E8F0; }
    th.num, td.num { text-align: right; white-space: nowrap; }
    td.in { color: #15803D; font-weight: 600; }
    td.out { color: #B91C1C; font-weight: 600; }
    tr.total td { font-weight: 700; background: #F8FAFC; border-top: 1.5px solid #0B6E5F; }
    td.empty { text-align: center; padding: 14px; color: #64748B; }
    .footer { margin-top: 18px; font-size: 10px; color: #64748B; display: flex; justify-content: space-between; border-top: 1px solid #E2E8F0; padding-top: 8px; }
  </style>
</head>
<body>
  <div class="header">
    <div>
      <div class="brand">${_esc(familyName)}</div>
      <div class="sub">${bn ? 'অটো যাকাত বিবরণী' : 'Auto Zakat Statement'} · $yearStr</div>
    </div>
    <div class="meta">
      <div>${_esc(nisabLabel)}: <strong>${_esc(_fmt(summary.nisabThresholdPaisa, currencySymbol, locale))}</strong></div>
      <div>${bn ? 'প্রস্তুত:' : 'Generated:'} ${_esc(_fmtDate(DateTime.now(), locale))}</div>
    </div>
  </div>

  <div class="hero">
    <div>
      <div class="hero-sub">${bn ? 'মোট প্রদেয় যাকাত (২.৫%)' : 'Total Zakat Payable (2.5%)'}</div>
      <div class="hero-val">${_esc(_fmt(summary.zakatPayablePaisa, currencySymbol, locale))}</div>
      <div class="hero-sub">${bn ? 'নিট যাকাতযোগ্য সম্পদ:' : 'Net Zakatable Wealth:'} ${_esc(_fmt(summary.netZakatableWealthPaisa, currencySymbol, locale))}</div>
    </div>
    <div class="badge">${_esc(statusBadge)}</div>
  </div>

  <div class="summary">
    <div class="box"><div class="lbl">${bn ? 'মোট প্রদেয় যাকাত' : 'Zakat Payable'}</div><div class="val">${_esc(_fmt(summary.zakatPayablePaisa, currencySymbol, locale))}</div></div>
    <div class="box"><div class="lbl">${bn ? 'ইতোমধ্যে পরিশোধিত' : 'Paid So Far'}</div><div class="val" style="color:#15803D">${_esc(_fmt(summary.paidPaisa, currencySymbol, locale))}</div></div>
    <div class="box"><div class="lbl">${bn ? 'বাকি যাকাত' : 'Remaining'}</div><div class="val" style="color:#B45309">${_esc(_fmt(summary.remainingPaisa, currencySymbol, locale))}</div></div>
  </div>

  <h3>${bn ? 'যাকাতযোগ্য সম্পদ ও দায়ের হিসাব' : 'Zakatable Assets & Liabilities Breakdown'}</h3>
  <table>
    <thead>
      <tr>
        <th>${bn ? 'খাত' : 'Category'}</th>
        <th class="num">${bn ? 'পরিমাণ' : 'Amount'}</th>
      </tr>
    </thead>
    <tbody>
      <tr>
        <td>${bn ? 'ক্যাশ, ব্যাংক ও MFS অ্যাকাউন্ট' : 'Cash, Bank & MFS Accounts'}</td>
        <td class="num in">${_esc(_fmt(summary.liquidTotalPaisa, currencySymbol, locale))}</td>
      </tr>
      <tr>
        <td>${bn ? 'FDR / DPS ও সঞ্চয়' : 'FDR / DPS & Savings'}</td>
        <td class="num in">${_esc(_fmt(summary.savingsTotalPaisa, currencySymbol, locale))}</td>
      </tr>
      <tr>
        <td>${bn ? 'পাওনা টাকা (Receivables)' : 'Receivables (Dues Owed to You)'}</td>
        <td class="num in">${_esc(_fmt(summary.receivablesTotalPaisa, currencySymbol, locale))}</td>
      </tr>
      ${summary.trackedMetalsTotalPaisa > 0 ? '''
      <tr>
        <td>${bn ? 'অ্যাসেট: স্বর্ণ ও রূপা' : 'Tracked Assets: Gold & Silver'}</td>
        <td class="num in">${_esc(_fmt(summary.trackedMetalsTotalPaisa, currencySymbol, locale))}</td>
      </tr>
      ''' : ''}
      ${summary.zakatableLandTotalPaisa > 0 ? '''
      <tr>
        <td>${bn ? 'বিক্রির উদ্দেশ্যে জমি/প্লট (যাকাতযোগ্য)' : 'Resale Land / Property (Zakatable)'}</td>
        <td class="num in">${_esc(_fmt(summary.zakatableLandTotalPaisa, currencySymbol, locale))}</td>
      </tr>
      ''' : ''}
      <tr>
        <td>${bn ? 'স্বর্ণ (${_fmtVori(cfg.goldVori, locale)} ভরি)' : 'Gold (${_fmtVori(cfg.goldVori, locale)} vori)'}</td>
        <td class="num in">${_esc(_fmt(summary.goldValuePaisa, currencySymbol, locale))}</td>
      </tr>
      <tr>
        <td>${bn ? 'রূপা (${_fmtVori(cfg.silverVori, locale)} ভরি)' : 'Silver (${_fmtVori(cfg.silverVori, locale)} vori)'}</td>
        <td class="num in">${_esc(_fmt(summary.silverValuePaisa, currencySymbol, locale))}</td>
      </tr>
      ${summary.businessInventoryPaisa > 0 ? '''
      <tr>
        <td>${bn ? 'ব্যবসায়িক পণ্য ও অন্যান্য যাকাতযোগ্য সম্পদ' : 'Business Inventory & Other Zakatable Assets'}</td>
        <td class="num in">${_esc(_fmt(summary.businessInventoryPaisa, currencySymbol, locale))}</td>
      </tr>
      ''' : ''}
      <tr>
        <td>${bn ? 'বাদ: ক্রেডিট কার্ড, ঋণ ও দায়' : 'Less: Credit Cards, Loans & Liabilities'}</td>
        <td class="num out">-${_esc(_fmt(summary.totalDeductibleLiabilitiesPaisa, currencySymbol, locale))}</td>
      </tr>
      <tr class="total">
        <td>${bn ? 'নিট যাকাতযোগ্য সম্পদ' : 'Net Zakatable Wealth'}</td>
        <td class="num">${_esc(_fmt(summary.netZakatableWealthPaisa, currencySymbol, locale))}</td>
      </tr>
      <tr class="total">
        <td>${bn ? 'প্রদেয় যাকাত (২.৫%)' : 'Zakat Payable (2.5%)'}</td>
        <td class="num" style="color:#0B6E5F">${_esc(_fmt(summary.zakatPayablePaisa, currencySymbol, locale))}</td>
      </tr>
    </tbody>
  </table>

  <h3>${bn ? 'পরিশোধের ইতিহাস ($yearStr)' : 'Payment History ($yearStr)'}</h3>
  <table>
    <thead>
      <tr>
        <th>${bn ? 'তারিখ' : 'Date'}</th>
        <th>${bn ? 'প্রাপক / বিবরণ' : 'Recipient / Note'}</th>
        <th>${bn ? 'অ্যাকাউন্ট' : 'Account'}</th>
        <th class="num">${bn ? 'পরিমাণ' : 'Amount'}</th>
      </tr>
    </thead>
    <tbody>
      $paymentRows
    </tbody>
  </table>

  <div class="footer">
    <span>Family Finance · ${bn ? 'অটো যাকাত ক্যালকুলেটর' : 'Auto Zakat Calculator'}</span>
    <span>${bn ? 'ব্যক্তিগত বসতবাড়ি ও ব্যবহার্য স্থায়ী সম্পদ বাদ রাখা হয়েছে' : 'Personal fixed assets (home/car) excluded by default'}</span>
  </div>
</body>
</html>
''';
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
    );
    // ignore: deprecated_member_use
    return Printing.convertHtml(
      format: PdfPageFormat.a4,
      html: html,
    );
  }
}
