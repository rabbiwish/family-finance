import 'dart:js_interop';
import 'package:web/web.dart' as web;

/// Registers browser `visibilitychange` (visible) and `pageshow` listeners so
/// iPhone Safari / Home Screen PWAs reliably detect foreground resume and
/// calendar month rollovers even when Flutter's `AppLifecycleState.resumed`
/// does not fire.
void Function() registerWebResumeListener(void Function() onResume) {
  final JSFunction visHandler = ((web.Event _) {
    if (web.document.visibilityState == 'visible') {
      onResume();
    }
  }).toJS;
  final JSFunction pageShowHandler = ((web.Event _) {
    onResume();
  }).toJS;

  web.document.addEventListener('visibilitychange', visHandler);
  web.window.addEventListener('pageshow', pageShowHandler);

  return () {
    web.document.removeEventListener('visibilitychange', visHandler);
    web.window.removeEventListener('pageshow', pageShowHandler);
  };
}
