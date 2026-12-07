import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:family_finance/core/cache/local_cache_service.dart';
import 'package:family_finance/core/models/accounting_models.dart';
import 'package:family_finance/core/supabase/supabase_client_provider.dart';
import 'package:family_finance/core/theme/app_theme.dart';
import 'package:family_finance/features/assets/assets_screen.dart';
import 'package:family_finance/features/auth/auth_repository.dart';
import 'package:family_finance/features/dashboard/dashboard_provider.dart';
import 'package:family_finance/features/dashboard/dashboard_screen.dart';
import 'package:family_finance/features/onboarding/onboarding_repository.dart';
import 'package:family_finance/features/shell/ledger_live_sync.dart';
import 'package:family_finance/features/transactions/transactions_repository.dart';

class _TestAuthRepository implements AuthRepository {
  @override
  Stream<AuthUserSnapshot?> authStateChanges() => Stream<AuthUserSnapshot?>.value(
        const AuthUserSnapshot(
          id: 'u-head',
          email: 'rokibul.raj@gmail.com',
          displayName: 'Rokibul Rabbi',
        ),
      );

  @override
  AuthUserSnapshot? get currentUser => const AuthUserSnapshot(
        id: 'u-head',
        email: 'rokibul.raj@gmail.com',
        displayName: 'Rokibul Rabbi',
      );

  @override
  Future<void> signInWithEmail(String email, String password) async {}

  @override
  Future<void> signInWithGoogle() async {}

  @override
  Future<void> signOut() async {}

  @override
  Future<void> signUpWithEmail(
    String email,
    String password, {
    String? displayName,
  }) async {}
}

class _TestOnboardingRepository implements OnboardingRepository {
  @override
  Future<String> createFamily({
    required String familyName,
    required String displayName,
    String currencyCode = 'BDT',
    String currencySymbol = '৳',
  }) async =>
      'fam-1';

  @override
  Future<ActiveFamilyContext?> fetchActiveFamilyContext(String userId) async =>
      const ActiveFamilyContext(
        family: Family(
          id: 'fam-1',
          name: 'হক পরিবার',
          currencyCode: 'BDT',
          currencySymbol: '৳',
        ),
        member: FamilyMember(
          id: 'mem-1',
          familyId: 'fam-1',
          userId: 'u-head',
          displayName: 'Rokibul Rabbi',
          role: MemberRole.head,
          isActive: true,
        ),
      );

  @override
  Future<String> joinFamilyByToken({
    required String token,
    required String displayName,
  }) async =>
      'fam-1';
}

class _CountingDashboardRepository implements DashboardRepository {
  int fetches = 0;

  @override
  Future<DashboardSummary> fetchDashboardSummary({
    required String familyId,
    required String yearMonth,
  }) async {
    fetches++;
    return const DashboardSummary(
      yearMonth: '2026-12',
      totalAssetsPaisa: 64871475,
      totalLiabilitiesPaisa: 0,
      netWorthPaisa: 64871475,
      prevMonthNetWorthPaisa: 0,
      monthIncomePaisa: 0,
      monthExpensePaisa: 0,
      monthSurplusPaisa: 0,
      accounts: <FamilyAccount>[],
      spendingByCategory: <CategoryAmount>[],
      recentEntries: <JournalEntrySummary>[],
    );
  }
}

class _CountingTransactionsRepository implements TransactionsRepository {
  int metadataFetches = 0;

  @override
  Future<FamilyLedgerMetadata> fetchLedgerMetadata(String familyId) async {
    metadataFetches++;
    return const FamilyLedgerMetadata(
      accounts: <FamilyAccount>[
        FamilyAccount(
          id: 'acc-brac',
          name: 'Brac Bank',
          accountType: AccountType.asset,
          subtype: AccountSubtype.bank,
          ownerMemberId: 'mem-1',
          ownerDisplayName: 'Rokibul Rabbi',
          balancePaisa: 52770275,
        ),
      ],
      members: <FamilyMember>[
        FamilyMember(
          id: 'mem-1',
          familyId: 'fam-1',
          userId: 'u-head',
          displayName: 'Rokibul Rabbi',
          role: MemberRole.head,
          isActive: true,
        ),
      ],
      maxLockedMonthEnd: null,
    );
  }

  @override
  Future<List<JournalEntrySummary>> listTransactions(
    String familyId,
    TransactionFilter filter,
  ) async =>
      const <JournalEntrySummary>[];

  @override
  Future<String> postTransaction(PostTransactionRequest request) async => 'je-1';

  @override
  Future<String> voidOrReplaceTransaction({
    required String entryId,
    String? newClientTxId,
    PostTransactionRequest? replacement,
  }) async =>
      'je-2';
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('LedgerLiveSync & synchronized pull-to-refresh', () {
    testWidgets(
      'pulling down on DashboardScreen also invalidates familyLedgerMetadataProvider',
      (WidgetTester tester) async {
        final SharedPreferences prefs = await SharedPreferences.getInstance();
        final _CountingDashboardRepository dashRepo =
            _CountingDashboardRepository();
        final _CountingTransactionsRepository txRepo =
            _CountingTransactionsRepository();

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              localCacheServiceProvider.overrideWithValue(
                LocalCacheService(prefs),
              ),
              authRepositoryProvider.overrideWithValue(_TestAuthRepository()),
              onboardingRepositoryProvider.overrideWithValue(
                _TestOnboardingRepository(),
              ),
              dashboardRepositoryProvider.overrideWithValue(dashRepo),
              transactionsRepositoryProvider.overrideWithValue(txRepo),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme(),
              home: LedgerLiveSyncHost(
                child: Consumer(
                  builder: (BuildContext _, WidgetRef ref, Widget? _) {
                    // Actively watch metadata so invalidation triggers a re-fetch.
                    ref.watch(familyLedgerMetadataProvider);
                    return const Scaffold(body: DashboardScreen());
                  },
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(dashRepo.fetches, 1);
        expect(txRepo.metadataFetches, 1);

        await tester.fling(
          find.byType(SingleChildScrollView).first,
          const Offset(0, 350),
          1000,
        );
        await tester.pumpAndSettle();

        expect(dashRepo.fetches, greaterThanOrEqualTo(2));
        expect(txRepo.metadataFetches, greaterThanOrEqualTo(2));
      },
    );

    testWidgets(
      'pulling down on AssetsScreen also invalidates dashboardSummaryProvider',
      (WidgetTester tester) async {
        final SharedPreferences prefs = await SharedPreferences.getInstance();
        final _CountingDashboardRepository dashRepo =
            _CountingDashboardRepository();
        final _CountingTransactionsRepository txRepo =
            _CountingTransactionsRepository();

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              localCacheServiceProvider.overrideWithValue(
                LocalCacheService(prefs),
              ),
              authRepositoryProvider.overrideWithValue(_TestAuthRepository()),
              onboardingRepositoryProvider.overrideWithValue(
                _TestOnboardingRepository(),
              ),
              dashboardRepositoryProvider.overrideWithValue(dashRepo),
              transactionsRepositoryProvider.overrideWithValue(txRepo),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme(),
              home: Consumer(
                builder: (BuildContext _, WidgetRef ref, Widget? _) {
                  ref.watch(dashboardSummaryProvider('2026-12'));
                  return const Scaffold(body: AssetsScreen());
                },
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(txRepo.metadataFetches, 1);
        expect(dashRepo.fetches, 1);

        await tester.fling(
          find.byType(SingleChildScrollView).first,
          const Offset(0, 350),
          1000,
        );
        await tester.pumpAndSettle();

        expect(txRepo.metadataFetches, greaterThanOrEqualTo(2));
        expect(dashRepo.fetches, greaterThanOrEqualTo(2));
      },
    );
  });
}
