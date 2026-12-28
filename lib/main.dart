import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'app.dart';
import 'core/cache/local_cache_service.dart';
import 'core/demo/demo_ledger_store.dart';
import 'core/supabase/supabase_client_provider.dart';
import 'features/admin_control/app_control_repository.dart';
import 'features/assets/account_statement_repository.dart';
import 'features/assets/assets_repository.dart';
import 'features/auth/auth_repository.dart';
import 'features/dashboard/dashboard_provider.dart';
import 'features/backup/backup_repository.dart';
import 'features/comments/entry_comments_repository.dart';
import 'features/dues/dues_repository.dart';
import 'features/outlook/outlook_models.dart';
import 'features/outlook/outlook_repository.dart';
import 'features/tax/tax_repository.dart';
import 'features/notifications/push_notification_service.dart';
import 'features/onboarding/onboarding_repository.dart';
import 'features/planning/planning_repository.dart';
import 'features/reports/reports_repository.dart';
import 'features/transactions/transactions_repository.dart';

const bool _isDemoMode = bool.fromEnvironment('DEMO_MODE', defaultValue: false);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  if (!_isDemoMode) {
    await initializeFirebaseSafely();
  }

  final SharedPreferences prefs = await SharedPreferences.getInstance();
  final LocalCacheService cacheService = LocalCacheService(prefs);
  final SupabaseConfig config = SupabaseConfig.fromEnvironment();

  SupabaseClient? initializedClient;
  if (!_isDemoMode && config.isConfigured) {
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

  final DemoLedgerStore? demoStore = _isDemoMode ? DemoLedgerStore() : null;

  runApp(
    ProviderScope(
      overrides: [
        localCacheServiceProvider.overrideWithValue(cacheService),
        supabaseConfigProvider.overrideWithValue(config),
        if (initializedClient != null)
          supabaseClientProvider.overrideWithValue(initializedClient),
        if (demoStore != null) ...[
          authRepositoryProvider.overrideWithValue(demoStore),
          onboardingRepositoryProvider.overrideWithValue(demoStore),
          dashboardRepositoryProvider.overrideWithValue(demoStore),
          transactionsRepositoryProvider.overrideWithValue(demoStore),
          frequentCategoriesRepositoryProvider.overrideWithValue(
            DemoFrequentCategoriesRepository(demoStore),
          ),
          assetsAndSettingsRepositoryProvider.overrideWithValue(demoStore),
          accountStatementRepositoryProvider.overrideWithValue(
            DemoAccountStatementRepository(demoStore),
          ),
          reportsRepositoryProvider.overrideWithValue(demoStore),
          planningRepositoryProvider.overrideWithValue(demoStore),
          appControlRepositoryProvider.overrideWithValue(
            InMemoryAppControlRepository(isAdmin: true),
          ),
          duesRepositoryProvider.overrideWithValue(
            demoDuesRepository(postExpense: demoStore.postTransaction),
          ),
          taxRepositoryProvider.overrideWithValue(demoTaxRepository()),
          backupRepositoryProvider.overrideWithValue(demoBackupRepository()),
          outlookRepositoryProvider.overrideWithValue(
            InMemoryOutlookRepository(
              const OutlookInputs(
                sampleDays: 28,
                liquidSpentPaisa: 2800000,
                oneOffCount: 1,
                oneOffPaisa: 1650000,
                monthIncomePaisa: 9500000,
                settings: OutlookSettings(monthlyIncomePaisa: 9500000),
              ),
            ),
          ),
          entryCommentsRepositoryProvider.overrideWithValue(
            InMemoryEntryCommentsRepository(),
          ),
        ],
      ],
      child: const FamilyFinanceApp(),
    ),
  );
}
