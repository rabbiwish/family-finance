import 'dart:js_interop';

import 'package:web/web.dart' as web;

const String _toolbar = '''
<style>
.fp-bar{position:sticky;top:0;z-index:99;display:flex;gap:10px;align-items:center;
justify-content:space-between;padding:10px 14px;background:#0f6b5a;color:#fff;
font-family:system-ui,sans-serif;font-size:14px}
.fp-bar button{background:#fff;color:#0f6b5a;border:0;border-radius:10px;
padding:9px 16px;font-size:14px;font-weight:700}
@media print{.fp-bar{display:none!important}}
</style>
<div class="fp-bar"><span>রিপোর্ট প্রস্তুত · Report ready</span>
<button onclick="window.print()">PDF সেভ / প্রিন্ট</button></div>
''';

/// Opens the report in its own browser tab (so only the report is printed, not
/// the app page) with a "Save PDF / Print" button. The tab is opened
/// synchronously inside the user's tap so popup blockers allow it, then filled
/// once [html] is ready.
Future<void> printHtmlDocument(Future<String> html) async {
  final web.Window? win = web.window.open('', '_blank');
  if (win == null) {
    throw StateError('popup blocked');
  }
  try {
    String doc = await html;
    final int bodyAt = doc.indexOf(RegExp(r'<body[^>]*>'));
    if (bodyAt >= 0) {
      final int end = doc.indexOf('>', bodyAt) + 1;
      doc = doc.substring(0, end) + _toolbar + doc.substring(end);
    } else {
      doc = _toolbar + doc;
    }
    win.document.open();
    win.document.write(doc.toJS);
    win.document.close();
  } catch (_) {
    win.close();
    rethrow;
  }
}
