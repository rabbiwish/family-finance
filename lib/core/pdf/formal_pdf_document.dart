import 'dart:convert';

import 'package:flutter/services.dart';

import '../l10n/app_strings.dart';

/// The four bundled fonts as base64, so a printed document looks the same on
/// every phone, offline.
class FormalPdfFonts {
  const FormalPdfFonts({
    required this.bengaliRegular,
    required this.bengaliBold,
    required this.interRegular,
    required this.interBold,
  });

  final String bengaliRegular;
  final String bengaliBold;
  final String interRegular;
  final String interBold;

  static FormalPdfFonts? _cached;

  static Future<FormalPdfFonts> load() async {
    final FormalPdfFonts? cached = _cached;
    if (cached != null) return cached;
    final List<String> fonts = await Future.wait<String>(<Future<String>>[
      _loadBase64('assets/fonts/NotoSansBengali-Regular.ttf'),
      _loadBase64('assets/fonts/NotoSansBengali-Bold.ttf'),
      _loadBase64('assets/fonts/Inter-Regular.ttf'),
      _loadBase64('assets/fonts/Inter-Bold.ttf'),
    ]);
    return _cached = FormalPdfFonts(
      bengaliRegular: fonts[0],
      bengaliBold: fonts[1],
      interRegular: fonts[2],
      interBold: fonts[3],
    );
  }

  static Future<String> _loadBase64(String path) async {
    final ByteData data = await rootBundle.load(path);
    return base64Encode(
      data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
    );
  }
}

/// One table cell. [html] must already be escaped.
class FormalCell {
  const FormalCell(this.html, {this.css = ''});

  final String html;
  final String css;
}

/// One line of the box under the title. [value] and [note] must already be
/// escaped.
class FormalInfo {
  const FormalInfo(this.label, this.value, {this.note, this.css = ''});

  final String label;
  final String value;
  final String? note;
  final String css;
}

/// The shared formal statement look used by every PDF the app makes: navy
/// rule, details box, ruled tables, signature lines and page numbers.
class FormalPdfDocument {
  const FormalPdfDocument._();

  /// Escapes user-entered text so it cannot break or inject markup.
  static String escape(String input) => input
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;')
      .replaceAll("'", '&#39;');

  /// Builds the whole page. [body] is trusted HTML made with [section] and
  /// [table]; the other texts are escaped here.
  static String build({
    required AppLocale locale,
    required String documentTitle,
    required String heading,
    required String subheading,
    required String headingRight,
    required List<FormalInfo> infoLeft,
    required List<FormalInfo> infoRight,
    required String body,
    required String footer,
    FormalPdfFonts? fonts,
  }) {
    final bool bn = locale == AppLocale.bn;
    return '''
<!DOCTYPE html>
<html lang="${locale.code}">
<head>
<meta charset="utf-8" />
<meta name="viewport" content="width=device-width, initial-scale=1.0" />
<title>${escape(documentTitle)}</title>
<style>
${_css(bn: bn, fonts: fonts)}
</style>
</head>
<body>
<div class="ff-doc">
<header class="ff-head">
  <div><h1>${escape(heading)}</h1><span class="muted">${escape(subheading)}</span></div>
  <b>${escape(headingRight)}</b>
</header>
<div class="ff-info">
  <div>${infoLeft.map(_infoLine).join()}</div>
  <div>${infoRight.map(_infoLine).join()}</div>
</div>
$body
<div class="ff-sign">
  <div>${bn ? 'প্রস্তুতকারী' : 'Prepared by'}</div>
  <div>${bn ? 'যাচাইকারী' : 'Verified by'}</div>
</div>
<div class="ff-foot">Family Finance · ${escape(footer)}</div>
</div>
</body>
</html>
''';
  }

  static String _infoLine(FormalInfo i) =>
      '<div class="ff-line"><span class="muted">${escape(i.label)}</span>'
      '<span class="ff-val"><b class="${i.css}">${i.value}</b>'
      '${i.note == null ? '' : '<small>${i.note}</small>'}</span></div>';

  static String section(String title, String content) =>
      '<section><h2>${escape(title)}</h2>\n$content</section>\n';

  static String emptyNote(String text) =>
      '<p class="ff-note">${escape(text)}</p>';

  /// [headers] starting with `>` are right-aligned number columns. [rows] are
  /// ready-made rows from [row], in order.
  static String table(List<String> headers, List<String> rows) {
    final String head = headers
        .map(
          (String h) => h.startsWith('>')
              ? '<th class="num">${escape(h.substring(1))}</th>'
              : '<th>${escape(h)}</th>',
        )
        .join();
    return '<table><thead><tr>$head</tr></thead><tbody>\n'
        '${rows.join('\n')}\n</tbody></table>\n';
  }

  static String row(List<FormalCell> cells, {String css = ''}) =>
      '<tr class="$css">'
      '${cells.map((FormalCell c) => '<td class="${c.css}">${c.html}</td>').join()}'
      '</tr>';

  static String totalRow(List<FormalCell> cells) => row(cells, css: 'total');

  static String _face(String family, String data, int weight) =>
      '''
@font-face {
  font-family: '$family';
  src: url(data:font/ttf;base64,$data) format('truetype');
  font-weight: $weight;
  font-style: normal;
}''';

  static String _css({required bool bn, FormalPdfFonts? fonts}) {
    final String faces = fonts == null
        ? ''
        : <String>[
            _face('NotoSansBengali', fonts.bengaliRegular, 400),
            _face('NotoSansBengali', fonts.bengaliBold, 700),
            _face('Inter', fonts.interRegular, 400),
            _face('Inter', fonts.interBold, 700),
          ].join('\n');
    const String family =
        "'NotoSansBengali', 'Noto Sans Bengali', 'Inter', sans-serif";
    final String style = bn ? 'bengali' : 'decimal';
    // Everything is scoped to .ff-doc: on the web this CSS is injected into the
    // running app page. Page numbers need a browser engine that supports page
    // margin boxes; older ones simply leave them out.
    return '''
$faces
@page {
  size: A4;
  margin: 14mm 14mm 16mm;
  @bottom-right {
    content: "${bn ? 'পৃষ্ঠা' : 'Page'} " counter(page, $style) " / " counter(pages, $style);
    font-family: $family;
    font-size: 8pt;
    color: #5B6673;
  }
}
body { margin: 0; background: #FFFFFF; }
.ff-doc, .ff-doc * {
  box-sizing: border-box;
  -webkit-print-color-adjust: exact;
  print-color-adjust: exact;
}
.ff-doc {
  font-family: $family;
  font-size: 9.5pt;
  line-height: 1.45;
  color: #1B2430;
  text-align: left;
}
.ff-doc .muted { color: #5B6673; font-size: 8.5pt; font-weight: 400; }
.ff-doc .num { text-align: right; white-space: nowrap; }
.ff-doc .num-left { white-space: nowrap; }
.ff-doc .good { color: #13724A; }
.ff-doc .bad { color: #B42318; }
.ff-doc .strong { font-weight: 700; }
.ff-doc .ff-head {
  display: flex;
  justify-content: space-between;
  align-items: flex-end;
  gap: 8mm;
  border-top: 1.6mm solid #17324D;
  padding-top: 4mm;
}
.ff-doc .ff-head > b { text-align: right; }
.ff-doc h1 { margin: 0; font-size: 18pt; line-height: 1.25; font-weight: 700; color: #17324D; }
.ff-doc .ff-info { display: flex; border: 0.3mm solid #9FB0C0; margin-top: 5mm; }
.ff-doc .ff-info > div { flex: 1 1 0; min-width: 0; padding: 2.5mm 4mm; }
.ff-doc .ff-info > div + div { border-left: 0.3mm solid #9FB0C0; }
.ff-doc .ff-line { display: flex; justify-content: space-between; gap: 4mm; padding: 0.6mm 0; }
.ff-doc .ff-line > .muted { white-space: nowrap; }
.ff-doc .ff-val { text-align: right; }
.ff-doc .ff-val small { display: block; font-size: 8pt; color: #5B6673; }
.ff-doc h2 {
  margin: 5mm 0 1.5mm;
  font-size: 10.5pt;
  font-weight: 700;
  color: #17324D;
  break-after: avoid;
  page-break-after: avoid;
}
.ff-doc table { width: 100%; border-collapse: collapse; border: 0.3mm solid #9FB0C0; }
.ff-doc thead { display: table-header-group; }
.ff-doc tr { break-inside: avoid; page-break-inside: avoid; }
.ff-doc th, .ff-doc td {
  padding: 1.3mm 1.8mm;
  text-align: left;
  vertical-align: top;
  border-bottom: 0.25mm solid #E3E8EC;
}
.ff-doc th { background: #17324D; color: #FFFFFF; font-size: 8.5pt; font-weight: 700; border: 0; }
.ff-doc th.num, .ff-doc td.num { text-align: right; }
.ff-doc tbody tr:nth-child(even) td { background: #F3F6F9; }
.ff-doc tbody tr.group td { background: #E9EEF3; font-weight: 700; color: #17324D; break-after: avoid; }
.ff-doc tbody tr.item td { background: #FFFFFF; }
.ff-doc tbody tr.item td:first-child { padding-left: 5mm; }
.ff-doc tbody tr.total td {
  background: #DFE7EE;
  font-weight: 700;
  border-top: 0.4mm solid #1B2430;
  border-bottom: 0;
  break-before: avoid;
}
.ff-doc .ff-note { margin: 1.5mm 0 0; font-size: 8.5pt; color: #5B6673; }
.ff-doc .ff-check { margin: 3mm 0 0; font-size: 9pt; font-weight: 700; }
.ff-doc .ff-sign {
  display: flex;
  justify-content: space-between;
  margin-top: 16mm;
  break-inside: avoid;
  page-break-inside: avoid;
}
.ff-doc .ff-sign div {
  width: 52mm;
  border-top: 0.3mm solid #1B2430;
  padding-top: 1mm;
  text-align: center;
  font-size: 8.5pt;
}
.ff-doc .ff-foot { margin-top: 6mm; font-size: 8pt; color: #5B6673; }
@media screen and (max-width: 720px) {
  .ff-doc { min-width: 430px; zoom: 0.7; }
  .ff-doc .ff-info { flex-direction: column; }
  .ff-doc .ff-info > div + div { border-left: 0; border-top: 0.3mm solid #9FB0C0; }
}
''';
  }
}
