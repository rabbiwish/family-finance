import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

@immutable
class CapturedBankNotification {
  const CapturedBankNotification({
    required this.id,
    required this.source,
    required this.title,
    required this.text,
    required this.timestamp,
  });

  final String id;
  final String source;
  final String title;
  final String text;
  final DateTime timestamp;

  factory CapturedBankNotification.fromJson(Map<String, dynamic> json) {
    final int tsMs = (json['timestampMs'] as num?)?.toInt() ??
        DateTime.now().millisecondsSinceEpoch;
    return CapturedBankNotification(
      id: (json['id'] ?? '').toString(),
      source: (json['source'] ?? 'Bank / MFS').toString(),
      title: (json['title'] ?? '').toString(),
      text: (json['text'] ?? '').toString(),
      timestamp: DateTime.fromMillisecondsSinceEpoch(tsMs),
    );
  }
}

class BankNotificationService {
  const BankNotificationService();

  static const MethodChannel _channel = MethodChannel(
    'com.familyfinance/bank_notifications',
  );

  bool get isSupportedPlatform =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  Future<bool> isListenerEnabled() async {
    if (!isSupportedPlatform) return false;
    try {
      final bool? enabled =
          await _channel.invokeMethod<bool>('isListenerEnabled');
      return enabled ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<void> openListenerSettings() async {
    if (!isSupportedPlatform) return;
    try {
      await _channel.invokeMethod<bool>('openListenerSettings');
    } catch (_) {}
  }

  Future<List<CapturedBankNotification>> getPendingNotifications() async {
    if (!isSupportedPlatform) return const <CapturedBankNotification>[];
    try {
      final String? rawJson =
          await _channel.invokeMethod<String>('getPendingNotifications');
      if (rawJson == null || rawJson.trim().isEmpty) {
        return const <CapturedBankNotification>[];
      }
      final dynamic decoded = jsonDecode(rawJson);
      if (decoded is! List) return const <CapturedBankNotification>[];
      return decoded
          .whereType<Map<dynamic, dynamic>>()
          .map(
            (Map<dynamic, dynamic> m) =>
                CapturedBankNotification.fromJson(Map<String, dynamic>.from(m)),
          )
          .toList(growable: false);
    } catch (_) {
      return const <CapturedBankNotification>[];
    }
  }

  Future<void> removeNotification(String id) async {
    if (!isSupportedPlatform) return;
    try {
      await _channel.invokeMethod<bool>(
        'removeNotification',
        <String, dynamic>{'id': id},
      );
    } catch (_) {}
  }

  Future<void> clearAll() async {
    if (!isSupportedPlatform) return;
    try {
      await _channel.invokeMethod<bool>('clearAll');
    } catch (_) {}
  }
}

final Provider<BankNotificationService> bankNotificationServiceProvider =
    Provider<BankNotificationService>(
  (Ref ref) => const BankNotificationService(),
);

final FutureProvider<bool> bankListenerEnabledProvider =
    FutureProvider<bool>((Ref ref) async {
  return ref.watch(bankNotificationServiceProvider).isListenerEnabled();
});

final FutureProvider<List<CapturedBankNotification>>
pendingBankNotificationsProvider =
    FutureProvider<List<CapturedBankNotification>>((Ref ref) async {
  return ref.watch(bankNotificationServiceProvider).getPendingNotifications();
});
