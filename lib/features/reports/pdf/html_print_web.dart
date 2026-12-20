import 'dart:js_interop';

import 'package:web/web.dart' as web;

const String _overlayId = 'fp-print-overlay';
const String _overlayStyleId = 'fp-print-overlay-style';
const String _docStyleId = 'fp-print-doc-style';

const String _overlayCss = '''
html.fp-print-open,
body.fp-print-open {
  overflow: hidden !important;
}
#$_overlayId {
  position: fixed;
  inset: 0;
  z-index: 2147483647;
  display: flex;
  flex-direction: column;
  background: #F1F5F9;
  color: #0F172A;
  font-family: -apple-system, BlinkMacSystemFont, "Noto Sans Bengali", "Segoe UI", Roboto, sans-serif;
}
#$_overlayId .fp-bar {
  flex: 0 0 auto;
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 10px;
  background: #0B6E5F;
  color: #FFFFFF;
  padding: max(12px, env(safe-area-inset-top)) 14px 12px 14px;
  box-shadow: 0 2px 10px rgba(0, 0, 0, 0.14);
}
#$_overlayId .fp-btn-back {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  background: rgba(255, 255, 255, 0.16);
  border: 1px solid rgba(255, 255, 255, 0.30);
  color: #FFFFFF;
  border-radius: 10px;
  padding: 9px 14px;
  font-size: 14px;
  font-weight: 700;
  line-height: 1.2;
  cursor: pointer;
  -webkit-tap-highlight-color: transparent;
}
#$_overlayId .fp-btn-back:active {
  background: rgba(255, 255, 255, 0.28);
}
#$_overlayId .fp-btn-print {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  background: #FFFFFF;
  color: #0B6E5F;
  border: 0;
  border-radius: 10px;
  padding: 9px 16px;
  font-size: 14px;
  font-weight: 800;
  line-height: 1.2;
  cursor: pointer;
  box-shadow: 0 2px 6px rgba(0, 0, 0, 0.12);
  -webkit-tap-highlight-color: transparent;
}
#$_overlayId .fp-btn-print:disabled {
  opacity: 0.6;
  cursor: default;
}
#$_overlayId .fp-btn-print:active:not(:disabled) {
  background: #E6F4F1;
}
#$_overlayId .fp-scroll {
  flex: 1 1 auto;
  overflow: auto;
  -webkit-overflow-scrolling: touch;
  padding: 14px 12px max(24px, env(safe-area-inset-bottom));
}
#$_overlayId .fp-sheet {
  max-width: 820px;
  margin: 0 auto;
  background: #FFFFFF;
  border-radius: 10px;
  padding: 16px;
  box-shadow: 0 2px 12px rgba(15, 23, 42, 0.08);
  overflow-x: auto;
}
#$_overlayId .fp-loading {
  display: flex;
  flex-direction: column;
  align-items: center;
  justify-content: center;
  gap: 12px;
  padding: 48px 16px;
  color: #0B6E5F;
  font-size: 14px;
  font-weight: 600;
}
#$_overlayId .fp-spinner {
  width: 28px;
  height: 28px;
  border: 3px solid rgba(11, 110, 95, 0.18);
  border-top-color: #0B6E5F;
  border-radius: 50%;
  animation: fp-spin 0.8s linear infinite;
}
@keyframes fp-spin {
  to { transform: rotate(360deg); }
}
@media print {
  html,
  body {
    height: auto !important;
    overflow: visible !important;
    background: #FFFFFF !important;
    margin: 0 !important;
    padding: 0 !important;
  }
  body > *:not(#$_overlayId) {
    display: none !important;
  }
  #$_overlayId {
    position: static !important;
    inset: auto !important;
    display: block !important;
    background: #FFFFFF !important;
    overflow: visible !important;
    height: auto !important;
  }
  #$_overlayId .fp-bar {
    display: none !important;
  }
  #$_overlayId .fp-scroll {
    overflow: visible !important;
    padding: 0 !important;
    height: auto !important;
  }
  #$_overlayId .fp-sheet {
    max-width: none !important;
    margin: 0 !important;
    padding: 0 !important;
    border-radius: 0 !important;
    box-shadow: none !important;
    overflow: visible !important;
  }
}
''';

void Function()? _activeCloseHandler;

/// Displays the printable HTML report inside an in-page fullscreen preview
/// overlay with an iOS-safe top bar (`← ফিরে যান` Back button + `PDF সেভ / প্রিন্ট`
/// button).
///
/// Using an in-page overlay instead of `window.open('_blank')` avoids popup
/// blockers and ensures iOS Home Screen PWA users (where no browser chrome or
/// back button exists) can always return cleanly to the exact Flutter screen
/// without reloading the app.
Future<void> printHtmlDocument(Future<String> html) async {
  _activeCloseHandler?.call();

  final web.Document document = web.document;
  final String previousTitle = document.title;
  bool closed = false;

  // Inject overlay stylesheet (appended after report CSS later if needed).
  final web.HTMLStyleElement overlayStyle =
      document.createElement('style') as web.HTMLStyleElement;
  overlayStyle.id = _overlayStyleId;
  overlayStyle.textContent = _overlayCss;
  document.head?.appendChild(overlayStyle);

  // Build fullscreen overlay container.
  final web.HTMLDivElement overlay =
      document.createElement('div') as web.HTMLDivElement;
  overlay.id = _overlayId;
  overlay.setAttribute('role', 'dialog');
  overlay.setAttribute('aria-modal', 'true');

  // Top app-style navigation bar (Option 1).
  final web.HTMLDivElement bar =
      document.createElement('div') as web.HTMLDivElement;
  bar.className = 'fp-bar';

  final web.HTMLButtonElement backButton =
      document.createElement('button') as web.HTMLButtonElement;
  backButton.type = 'button';
  backButton.className = 'fp-btn-back';
  backButton.textContent = '← ফিরে যান';

  final web.HTMLButtonElement printButton =
      document.createElement('button') as web.HTMLButtonElement;
  printButton.type = 'button';
  printButton.className = 'fp-btn-print';
  printButton.textContent = 'PDF সেভ / প্রিন্ট';
  printButton.disabled = true;

  bar.appendChild(backButton);
  bar.appendChild(printButton);

  // Scrollable preview area + report sheet.
  final web.HTMLDivElement scroll =
      document.createElement('div') as web.HTMLDivElement;
  scroll.className = 'fp-scroll';

  final web.HTMLDivElement sheet =
      document.createElement('div') as web.HTMLDivElement;
  sheet.className = 'fp-sheet';
  sheet.innerHTML =
      '<div class="fp-loading"><div class="fp-spinner"></div><div>রিপোর্ট তৈরি হচ্ছে…</div></div>'
          .toJS;

  scroll.appendChild(sheet);
  overlay.appendChild(bar);
  overlay.appendChild(scroll);

  document.documentElement?.classList.add('fp-print-open');
  document.body?.classList.add('fp-print-open');
  document.body?.appendChild(overlay);

  web.HTMLStyleElement? docStyle;

  late final JSFunction onKeyDown;
  late final JSFunction onPopState;

  void closeOverlay() {
    if (closed) return;
    closed = true;
    _activeCloseHandler = null;
    web.window.removeEventListener('keydown', onKeyDown);
    web.window.removeEventListener('popstate', onPopState);
    overlay.remove();
    overlayStyle.remove();
    docStyle?.remove();
    document.documentElement?.classList.remove('fp-print-open');
    document.body?.classList.remove('fp-print-open');
    document.title = previousTitle;
  }

  onKeyDown = ((web.KeyboardEvent event) {
    if (event.key == 'Escape') {
      closeOverlay();
    }
  }).toJS;

  onPopState = ((web.Event _) {
    closeOverlay();
  }).toJS;

  _activeCloseHandler = closeOverlay;

  backButton.addEventListener(
    'click',
    ((web.Event _) => closeOverlay()).toJS,
  );
  printButton.addEventListener(
    'click',
    ((web.Event _) => web.window.print()).toJS,
  );
  web.window.addEventListener('keydown', onKeyDown);
  web.window.addEventListener('popstate', onPopState);

  try {
    final String rawHtml = await html;
    if (closed) return;

    final web.Document parsed =
        web.DOMParser().parseFromString(rawHtml.toJS, 'text/html');

    final String parsedTitle = parsed.title.trim();
    if (parsedTitle.isNotEmpty) {
      document.title = parsedTitle;
    }

    final web.NodeList styleNodes = parsed.querySelectorAll('style');
    final StringBuffer cssBuffer = StringBuffer();
    for (int i = 0; i < styleNodes.length; i++) {
      final String? css = styleNodes.item(i)?.textContent;
      if (css != null && css.isNotEmpty) {
        cssBuffer.writeln(css);
      }
    }

    if (cssBuffer.isNotEmpty) {
      docStyle = document.createElement('style') as web.HTMLStyleElement;
      docStyle.id = _docStyleId;
      docStyle.textContent = cssBuffer.toString();
      // Insert report CSS *before* overlay CSS so overlay rules win on print.
      document.head?.insertBefore(docStyle, overlayStyle);
    }

    final web.HTMLElement? parsedBody = parsed.body;
    if (parsedBody != null) {
      sheet.innerHTML = parsedBody.innerHTML;
    } else {
      sheet.innerHTML = rawHtml.toJS;
    }

    printButton.disabled = false;
  } catch (_) {
    closeOverlay();
    rethrow;
  }
}
