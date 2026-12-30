import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../l10n/app_strings.dart';

/// Persists UI preferences and cached JSON payloads for offline read fallback.
class LocalCacheService {
  const LocalCacheService(this._prefs);

  final SharedPreferences _prefs;

  static const String _localeKey = 'app_locale';
  static const String _hideBalancesKey = 'hide_balances';
  static const String _dailyReminderKey = 'daily_reminder_enabled';

  static Future<LocalCacheService> create() async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    return LocalCacheService(prefs);
  }

  /// Returns the stored [AppLocale], defaulting to [AppLocale.en] when unset.
  AppLocale getLocale() => AppLocale.fromCode(_prefs.getString(_localeKey));

  Future<bool> setLocale(AppLocale locale) =>
      _prefs.setString(_localeKey, locale.code);

  bool getHideBalances() => _prefs.getBool(_hideBalancesKey) ?? false;

  Future<bool> setHideBalances(bool hide) =>
      _prefs.setBool(_hideBalancesKey, hide);

  bool getDailyReminderEnabled() => _prefs.getBool(_dailyReminderKey) ?? false;

  Future<bool> setDailyReminderEnabled(bool enabled) =>
      _prefs.setBool(_dailyReminderKey, enabled);

  Future<bool> saveJson(String key, Map<String, dynamic> data) =>
      _prefs.setString(key, jsonEncode(data));

  Map<String, dynamic>? readJson(String key) {
    final String? raw = _prefs.getString(key);
    if (raw == null || raw.isEmpty) {
      return null;
    }
    try {
      final dynamic decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        return decoded;
      }
      if (decoded is Map) {
        return Map<String, dynamic>.from(decoded);
      }
      return null;
    } on FormatException {
      return null;
    }
  }

  Future<bool> remove(String key) => _prefs.remove(key);

  Future<void> removeByPrefixes(List<String> prefixes) async {
    for (final String key in _prefs.getKeys().toList()) {
      if (prefixes.any(key.startsWith)) {
        await _prefs.remove(key);
      }
    }
  }
}
