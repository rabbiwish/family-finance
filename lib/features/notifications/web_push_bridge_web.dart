import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:web/web.dart' as web;

import 'web_push_support.dart';

bool get _isAppleMobile {
  final String ua = web.window.navigator.userAgent;
  return RegExp('iPhone|iPad|iPod').hasMatch(ua) ||
      // iPadOS presents itself as a Mac with a touch screen.
      (ua.contains('Macintosh') && web.window.navigator.maxTouchPoints > 1);
}

bool get _openedFromHomeScreen {
  if (web.window.matchMedia('(display-mode: standalone)').matches) {
    return true;
  }
  return (web.window.navigator as JSObject)
          .getProperty<JSAny?>('standalone'.toJS)
          .dartify() ==
      true;
}

bool get _hasWorker => web.window.navigator.has('serviceWorker');

WebPushSupport webPushSupport() {
  if (_isAppleMobile && !_openedFromHomeScreen) {
    return WebPushSupport.needsHomeScreen;
  }
  final bool ok = _hasWorker &&
      globalContext.has('PushManager') &&
      globalContext.has('Notification');
  return ok ? WebPushSupport.ready : WebPushSupport.unsupported;
}

String webDeviceLabel() {
  final String ua = web.window.navigator.userAgent;
  if (ua.contains('iPhone')) {
    return 'iPhone';
  }
  if (_isAppleMobile) {
    return 'iPad';
  }
  return ua.contains('Android') ? 'Web (Android)' : 'Web (computer)';
}

/// [onPush] runs when a push reaches this device while the app is open.
/// [onOpen] runs when a tapped notification may be waiting to be opened.
void listenToPushWorker({
  required void Function(String category) onPush,
  required void Function() onOpen,
}) {
  if (!_hasWorker) {
    return;
  }
  web.window.navigator.serviceWorker.addEventListener(
    'message',
    ((web.MessageEvent e) {
      final Object? data = e.data.dartify();
      if (data is! Map) {
        return;
      }
      if (data['type'] == 'ff-push') {
        onPush('${data['category'] ?? ''}');
      } else if (data['type'] == 'ff-open') {
        onOpen();
      }
    }).toJS,
  );
  web.document.addEventListener(
    'visibilitychange',
    ((web.Event _) {
      if (web.document.visibilityState == 'visible') {
        onOpen();
      }
    }).toJS,
  );
}

/// Reads and clears the route `firebase-messaging-sw.js` stored when a
/// notification was tapped. Old ones are dropped, so the app never jumps to a
/// screen because of a tap from another day.
Future<String?> takePendingPushRoute() async {
  try {
    final web.Cache cache = await web.window.caches.open('ff-push').toDart;
    final String key =
        Uri.parse(web.document.baseURI).resolve('__open_route').toString();
    final web.Response? hit = await cache.match(key.toJS).toDart;
    if (hit == null) {
      return null;
    }
    final String text = (await hit.text().toDart).toDart;
    await cache.delete(key.toJS).toDart;
    final Map<String, dynamic> saved = jsonDecode(text) as Map<String, dynamic>;
    final int age =
        DateTime.now().millisecondsSinceEpoch - (saved['at'] as num).toInt();
    return age < const Duration(minutes: 2).inMilliseconds
        ? saved['route'] as String?
        : null;
  } catch (_) {
    return null;
  }
}
