import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'app.dart';
import 'core/cache/local_cache_service.dart';
import 'core/supabase/supabase_client_provider.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  final SharedPreferences prefs = await SharedPreferences.getInstance();
  final LocalCacheService cacheService = LocalCacheService(prefs);
  final SupabaseConfig config = SupabaseConfig.fromEnvironment();

  SupabaseClient? initializedClient;
  if (config.isConfigured) {
    try {
      await Supabase.initialize(
        url: config.url,
        publishableKey: config.anonKey,
      );
      initializedClient = Supabase.instance.client;
    } catch (_) {
      // Fall back gracefully to unconfigured banner on LoginScreen.
      initializedClient = null;
    }
  }

  runApp(
    ProviderScope(
      overrides: [
        localCacheServiceProvider.overrideWithValue(cacheService),
        supabaseConfigProvider.overrideWithValue(config),
        if (initializedClient != null)
          supabaseClientProvider.overrideWithValue(initializedClient),
      ],
      child: const FamilyFinanceApp(),
    ),
  );
}
