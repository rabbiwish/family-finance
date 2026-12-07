import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../cache/local_cache_service.dart';
import '../l10n/app_strings.dart';

const String kDefaultGoogleWebClientId =
    '1041244450810-63gv50ul0n9ghg73msols36vrmblg8o6.apps.googleusercontent.com';

/// Compile-time Supabase & Google Sign-In configuration via `--dart-define`.
class SupabaseConfig {
  const SupabaseConfig({
    required this.url,
    required this.anonKey,
    this.googleWebClientId = kDefaultGoogleWebClientId,
  });

  factory SupabaseConfig.fromEnvironment() {
    const String envWebClientId = String.fromEnvironment('GOOGLE_WEB_CLIENT_ID');
    return SupabaseConfig(
      url: const String.fromEnvironment('SUPABASE_URL'),
      anonKey: const String.fromEnvironment('SUPABASE_ANON_KEY'),
      googleWebClientId: envWebClientId.trim().isNotEmpty
          ? envWebClientId
          : kDefaultGoogleWebClientId,
    );
  }

  final String url;
  final String anonKey;
  final String googleWebClientId;

  bool get isConfigured =>
      url.trim().isNotEmpty && anonKey.trim().isNotEmpty;
}

/// Provides compile-time [SupabaseConfig]; overridden in `main.dart` and tests.
final Provider<SupabaseConfig> supabaseConfigProvider = Provider<SupabaseConfig>(
  (Ref ref) => SupabaseConfig.fromEnvironment(),
);

/// Provides initialized [SupabaseClient] or `null` when backend env is absent.
final Provider<SupabaseClient?> supabaseClientProvider =
    Provider<SupabaseClient?>((Ref ref) => null);

/// Provides initialized [LocalCacheService]; overridden in `main.dart` and tests.
final Provider<LocalCacheService> localCacheServiceProvider =
    Provider<LocalCacheService>(
  (Ref ref) => throw UnimplementedError(
    'localCacheServiceProvider must be overridden with initialized SharedPreferences.',
  ),
);

/// Manages the active [AppLocale] (`en` default) persisted in [LocalCacheService].
class AppLocaleNotifier extends Notifier<AppLocale> {
  @override
  AppLocale build() {
    return ref.watch(localCacheServiceProvider).getLocale();
  }

  Future<void> setLocale(AppLocale locale) async {
    if (state == locale) {
      return;
    }
    state = locale;
    await ref.read(localCacheServiceProvider).setLocale(locale);
  }

  Future<void> toggle() async {
    final AppLocale next =
        state == AppLocale.bn ? AppLocale.en : AppLocale.bn;
    await setLocale(next);
  }
}

/// App-wide active locale (`bn` or `en`).
final NotifierProvider<AppLocaleNotifier, AppLocale> appLocaleProvider =
    NotifierProvider<AppLocaleNotifier, AppLocale>(AppLocaleNotifier.new);
