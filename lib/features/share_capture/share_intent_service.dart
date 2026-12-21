import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Payload received when another app (bKash, Nagad, BRAC Astha, Pubali PI,
/// UCB, Gallery, etc.) shares a payment screenshot or text into Family Finance.
@immutable
class SharedCapturePayload {
  const SharedCapturePayload({
    this.imageBytes,
    this.mimeType = 'image/jpeg',
    this.text,
  });

  final Uint8List? imageBytes;
  final String mimeType;
  final String? text;

  bool get hasImage => imageBytes != null && imageBytes!.isNotEmpty;
  bool get hasText => text != null && text!.trim().isNotEmpty;
  bool get isValid => hasImage || hasText;

  static SharedCapturePayload? fromChannelMap(Object? raw) {
    if (raw is! Map) return null;
    final String type = (raw['type'] ?? '').toString();
    if (type == 'image') {
      final Object? bytesRaw = raw['bytes'];
      Uint8List? bytes;
      if (bytesRaw is Uint8List) {
        bytes = bytesRaw;
      } else if (bytesRaw is List<int>) {
        bytes = Uint8List.fromList(bytesRaw);
      }
      if (bytes == null || bytes.isEmpty) return null;
      return SharedCapturePayload(
        imageBytes: bytes,
        mimeType: (raw['mimeType'] ?? 'image/jpeg').toString(),
      );
    }
    if (type == 'text') {
      final String text = (raw['text'] ?? '').toString().trim();
      if (text.isEmpty) return null;
      return SharedCapturePayload(text: text);
    }
    return null;
  }
}

/// Bridges Android `ACTION_SEND` Share Sheet intents (via `MainActivity.kt`
/// MethodChannel `com.familyfinance/share_intent`) into Flutter.
class ShareIntentService {
  ShareIntentService._();

  static const MethodChannel _channel = MethodChannel(
    'com.familyfinance/share_intent',
  );
  static final StreamController<SharedCapturePayload> _controller =
      StreamController<SharedCapturePayload>.broadcast();
  static bool _initialized = false;

  static Stream<SharedCapturePayload> get stream => _controller.stream;

  static bool get _isAndroidNative =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// Attaches the native listener once and checks for any cold-start shared
  /// screenshot/text payload.
  static Future<SharedCapturePayload?> initAndConsumeInitial() async {
    if (!_isAndroidNative) {
      // Check Web Share Target query parameter (`?text=...`) if present.
      if (kIsWeb) {
        final String sharedText = (Uri.base.queryParameters['text'] ?? '')
            .trim();
        if (sharedText.isNotEmpty) {
          return SharedCapturePayload(text: sharedText);
        }
      }
      return null;
    }

    if (!_initialized) {
      _initialized = true;
      _channel.setMethodCallHandler((MethodCall call) async {
        if (call.method == 'onShareReceived') {
          final SharedCapturePayload? payload =
              SharedCapturePayload.fromChannelMap(call.arguments);
          if (payload != null && !_controller.isClosed) {
            _controller.add(payload);
          }
        }
      });
    }

    try {
      final Object? raw = await _channel.invokeMethod<Object?>(
        'consumeInitialShare',
      );
      return SharedCapturePayload.fromChannelMap(raw);
    } catch (_) {
      return null;
    }
  }
}
