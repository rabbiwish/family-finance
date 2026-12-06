import 'dart:async';

import 'dart:js_interop';

import 'package:web/web.dart' as web;

/// Prints [html] with the browser's own print dialog (which has "Save as PDF"
/// and share options, and shapes Bengali conjuncts correctly). The document is
/// rendered in a hidden iframe so no popup is needed.
Future<void> printHtmlDocument(String html) async {
  final web.HTMLIFrameElement frame =
      web.document.createElement('iframe') as web.HTMLIFrameElement;
  frame.style.position = 'fixed';
  frame.style.right = '0';
  frame.style.bottom = '0';
  frame.style.width = '0';
  frame.style.height = '0';
  frame.style.border = '0';
  final Future<web.Event> loaded = frame.onLoad.first;
  frame.srcdoc = html.toJS;
  web.document.body!.append(frame);
  await loaded;
  // Give the embedded fonts a moment to decode before printing.
  await Future<void>.delayed(const Duration(milliseconds: 600));
  frame.contentWindow!.focus();
  frame.contentWindow!.print();
  Timer(const Duration(minutes: 2), () => frame.remove());
}
