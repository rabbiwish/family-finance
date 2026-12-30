import 'dart:async';

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:family_finance/core/cache/local_cache_service.dart';
import 'package:family_finance/core/l10n/app_strings.dart';
import 'package:family_finance/core/models/accounting_models.dart';
import 'package:family_finance/core/supabase/supabase_client_provider.dart';
import 'package:family_finance/core/theme/app_theme.dart';
import 'package:family_finance/features/offline/stored_copy_notice.dart';
import 'package:family_finance/features/auth/auth_repository.dart';
import 'package:family_finance/features/dashboard/dashboard_provider.dart';
import 'package:family_finance/features/dashboard/dashboard_screen.dart';
import 'package:family_finance/features/dashboard/widgets/net_worth_hero_card.dart';
import 'package:family_finance/features/dashboard/widgets/spending_donut_card.dart';
import 'package:family_finance/features/onboarding/onboarding_repository.dart';
import 'package:family_finance/features/shell/main_shell_scaffold.dart';

class _FakeAuthRepository implements AuthRepository {
  _FakeAuthRepository(this._user);

  final AuthUserSnapshot? _user;

  @override
  Stream<AuthUserSnapshot?> authStateChanges() =>
      Stream<AuthUserSnapshot?>.value(_user);

  @override
  AuthUserSnapshot? get currentUser => _user;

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

class _FakeOnboardingRepository implements OnboardingRepository {
  _FakeOnboardingRepository(this.context);

  final ActiveFamilyContext? context;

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
      context;

  @override
  Future<String> joinFamilyByToken({
    required String token,
    required String displayName,
  }) async =>
      'fam-1';
}

class _FakeDashboardRepository implements DashboardRepository {
  _FakeDashboardRepository({this.summary, this.error});

  DashboardSummary? summary;
  Object? error;
  int callCount = 0;
  String? lastYearMonth;

  @override
  Future<DashboardSummary> fetchDashboardSummary({
    required String familyId,
    required String yearMonth,
  }) async {
    callCount++;
    lastYearMonth = yearMonth;
    if (error != null) {
      throw error!;
    }
    return summary!;
  }
}

DashboardSummary _sampleSummary({
  String yearMonth = '2026-12',
  int netWorthPaisa = 124500000,
  int prevMonthNetWorthPaisa = 110666667,
  int monthIncomePaisa = 9500000,
  int monthExpensePaisa = 5200000,
  int monthSurplusPaisa = 4300000,
}) {
  return DashboardSummary(
    yearMonth: yearMonth,
    totalAssetsPaisa: 144500000,
    totalLiabilitiesPaisa: 20000000,
    netWorthPaisa: netWorthPaisa,
    prevMonthNetWorthPaisa: prevMonthNetWorthPaisa,
    monthIncomePaisa: monthIncomePaisa,
    monthExpensePaisa: monthExpensePaisa,
    monthSurplusPaisa: monthSurplusPaisa,
    accounts: const <FamilyAccount>[
      FamilyAccount(
        id: 'acc-1',
        name: 'ব্যাংক অ্যাকাউন্ট',
        accountType: AccountType.asset,
        subtype: AccountSubtype.bank,
        balancePaisa: 18000000,
      ),
      FamilyAccount(
        id: 'acc-2',
        name: 'DPS ও সঞ্চয়',
        accountType: AccountType.asset,
        subtype: AccountSubtype.savings,
        balancePaisa: 65000000,
      ),
      FamilyAccount(
        id: 'acc-3',
        name: 'হাতের টাকা - রকিব',
        accountType: AccountType.asset,
        subtype: AccountSubtype.cash,
        ownerMemberId: 'mem-1',
        ownerDisplayName: 'রকিব',
        balancePaisa: 800000,
      ),
    ],
    spendingByCategory: const <CategoryAmount>[
      CategoryAmount(
        accountId: 'cat-1',
        name: 'বাজার ও খাবার',
        amountPaisa: 2600000,
      ),
      CategoryAmount(
        accountId: 'cat-2',
        name: 'বাসা ভাড়া',
        amountPaisa: 1560000,
      ),
      CategoryAmount(
        accountId: 'cat-3',
        name: 'যাতায়াত',
        amountPaisa: 1040000,
      ),
    ],
    recentEntries: <JournalEntrySummary>[
      JournalEntrySummary(
        id: 'je-1',
        entryDate: DateTime(2026, 12, 3),
        txKind: TxKind.expense,
        description: 'সাপ্তাহিক বাজার',
        amountPaisa: 150000,
        primaryAccountName: 'বাজার ও খাবার',
        secondaryAccountName: 'হাতের টাকা - রকিব',
        attributedMemberId: 'mem-1',
        attributedMemberName: 'রকিব',
        createdByMemberId: 'mem-1',
        createdAt: DateTime.utc(2026, 12, 3, 10),
      ),
      JournalEntrySummary(
        id: 'je-2',
        entryDate: DateTime(2026, 12, 2),
        txKind: TxKind.income,
        description: 'মাসিক বেতন',
        amountPaisa: 6000000,
        primaryAccountName: 'বেতন',
        secondaryAccountName: 'ব্যাংক অ্যাকাউন্ট',
        attributedMemberId: 'mem-1',
        attributedMemberName: 'রকিব',
        createdByMemberId: 'mem-1',
        createdAt: DateTime.utc(2026, 12, 2, 9),
      ),
      JournalEntrySummary(
        id: 'je-3',
        entryDate: DateTime(2026, 12, 1),
        txKind: TxKind.transfer,
        transferSubtype: TransferSubtype.memberTransfer,
        description: 'হাতখরচ',
        amountPaisa: 1000000,
        primaryAccountName: 'ব্যাংক অ্যাকাউন্ট',
        secondaryAccountName: 'হাতের টাকা - রকিব',
        attributedMemberId: 'mem-1',
        attributedMemberName: 'রকিব',
        createdByMemberId: 'mem-1',
        createdAt: DateTime.utc(2026, 12, 1, 8),
      ),
    ],
  );
}

const ActiveFamilyContext _sampleMembership = ActiveFamilyContext(
  family: Family(
    id: 'fam-1',
    name: 'রহমান পরিবার',
    currencyCode: 'BDT',
    currencySymbol: '৳',
  ),
  member: FamilyMember(
    id: 'mem-1',
    familyId: 'fam-1',
    userId: 'user-1',
    displayName: 'রকিব',
    role: MemberRole.head,
  ),
);

Future<LocalCacheService> _createCache([
  Map<String, Object> initialValues = const <String, Object>{'app_locale': 'bn'},
]) async {
  SharedPreferences.setMockInitialValues(initialValues);
  final SharedPreferences prefs = await SharedPreferences.getInstance();
  return LocalCacheService(prefs);
}

void main() {
  group('NetWorthHeroCard', () {
    testWidgets(
      'renders Bangla formatted Net Worth and masks all figures on eye toggle tap',
      (WidgetTester tester) async {
        final DashboardSummary summary = _sampleSummary();
        bool hideAmount = false;

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.lightTheme(),
            home: Scaffold(
              body: StatefulBuilder(
                builder: (BuildContext context, StateSetter setState) {
                  return Padding(
                    padding: const EdgeInsets.all(16),
                    child: NetWorthHeroCard(
                      summary: summary,
                      currentMemberId: 'mem-1',
                      currencySymbol: '৳',
                      locale: AppLocale.bn,
                      hideAmount: hideAmount,
                      onTogglePrivacy: () =>
                          setState(() => hideAmount = !hideAmount),
                    ),
                  );
                },
              ),
            ),
          ),
        );

        expect(find.byKey(const Key('personal_liquid_total_amount')), findsOneWidget);
        expect(find.text('৳৮,০০০'), findsWidgets);
        expect(find.text('+৳৯৫,০০০'), findsOneWidget);
        expect(find.text('৳৫২,০০০'), findsOneWidget);
        expect(find.text('+৳৪৩,০০০'), findsOneWidget);
        expect(find.byKey(const Key('privacy_eye_toggle')), findsOneWidget);

        await tester.tap(find.byKey(const Key('privacy_eye_toggle')));
        await tester.pumpAndSettle();

        expect(find.text('৳৮,০০০'), findsNothing);
        expect(find.text('+৳৯৫,০০০'), findsNothing);
        expect(find.text('৳••••••'), findsNWidgets(7));
      },
    );

    testWidgets(
      'displays absolute delta cleanly when prevMonthNetWorthPaisa is zero',
      (WidgetTester tester) async {
        final DashboardSummary summary = _sampleSummary(
          netWorthPaisa: 4260000,
          prevMonthNetWorthPaisa: 0,
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.lightTheme(),
            home: Scaffold(
              body: Padding(
                padding: const EdgeInsets.all(16),
                child: NetWorthHeroCard(
                  summary: summary,
                  currentMemberId: 'mem-1',
                  currencySymbol: '৳',
                  locale: AppLocale.bn,
                  hideAmount: false,
                  onTogglePrivacy: () {},
                ),
              ),
            ),
          ),
        );

        expect(find.byKey(const Key('personal_liquid_share_bar')), findsOneWidget);
        expect(find.textContaining('৳৮,০০০'), findsWidgets);
        expect(find.textContaining('NaN'), findsNothing);
      },
    );
  });

  group('SpendingDonutCard', () {
    testWidgets(
      'renders centered total spent and category percentages, and handles 0 expense cleanly',
      (WidgetTester tester) async {
        final DashboardSummary summary = _sampleSummary();

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.lightTheme(),
            home: Scaffold(
              body: Padding(
                padding: const EdgeInsets.all(16),
                child: SpendingDonutCard(
                  categories: summary.spendingByCategory,
                  totalExpensePaisa: summary.monthExpensePaisa,
                  monthLabel: 'ডিসেম্বর ২০২৬',
                  currencySymbol: '৳',
                  locale: AppLocale.bn,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(PieChart), findsOneWidget);
        expect(find.text('৳৫২,০০০'), findsOneWidget);
        expect(find.text('বাজার ও খাবার'), findsOneWidget);
        expect(find.text('৫০%'), findsOneWidget);
        expect(find.text('৩০%'), findsOneWidget);
        expect(find.text('২০%'), findsOneWidget);

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.lightTheme(),
            home: const Scaffold(
              body: Padding(
                padding: EdgeInsets.all(16),
                child: SpendingDonutCard(
                  categories: <CategoryAmount>[],
                  totalExpensePaisa: 0,
                  monthLabel: 'ডিসেম্বর ২০২৬',
                  currencySymbol: '৳',
                  locale: AppLocale.bn,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.byType(PieChart), findsOneWidget);
        expect(find.text('৳০'), findsOneWidget);
        expect(find.textContaining('NaN'), findsNothing);
        expect(find.textContaining('Infinity'), findsNothing);
      },
    );

    testWidgets(
      'groups categories beyond top 5 into অন্যান্য without overflow',
      (WidgetTester tester) async {
        final List<CategoryAmount> sevenCategories = List<CategoryAmount>.generate(
          7,
          (int i) => CategoryAmount(
            accountId: 'cat-$i',
            name: 'ক্যাটাগরি ${i + 1}',
            amountPaisa: (7 - i) * 100000,
          ),
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.lightTheme(),
            home: Scaffold(
              body: Padding(
                padding: const EdgeInsets.all(16),
                child: SpendingDonutCard(
                  categories: sevenCategories,
                  totalExpensePaisa: 2800000,
                  monthLabel: 'ডিসেম্বর ২০২৬',
                  currencySymbol: '৳',
                  locale: AppLocale.bn,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.text('ক্যাটাগরি 1'), findsOneWidget);
        expect(find.text('ক্যাটাগরি 5'), findsOneWidget);
        expect(find.text('অন্যান্য'), findsOneWidget);
        expect(find.text('ক্যাটাগরি 6'), findsNothing);
      },
    );
  });

  group('MainShellScaffold', () {
    testWidgets(
      'renders all 4 bottom navigation tabs and center + FAB',
      (WidgetTester tester) async {
        final LocalCacheService cache = await _createCache();
        final _FakeDashboardRepository dashboardRepo =
            _FakeDashboardRepository(summary: _sampleSummary());
        bool launcherCalled = false;

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              localCacheServiceProvider.overrideWithValue(cache),
              authRepositoryProvider.overrideWithValue(
                _FakeAuthRepository(
                  const AuthUserSnapshot(
                    id: 'user-1',
                    email: 'rokib@example.com',
                    displayName: 'রকিব',
                  ),
                ),
              ),
              onboardingRepositoryProvider.overrideWithValue(
                _FakeOnboardingRepository(_sampleMembership),
              ),
              dashboardRepositoryProvider.overrideWithValue(dashboardRepo),
              quickEntryLauncherProvider.overrideWithValue(
                (BuildContext _) => launcherCalled = true,
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme(),
              home: const MainShellScaffold(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('হোম'), findsOneWidget);
        expect(find.text('লেনদেন'), findsOneWidget);
        expect(find.text('পরিকল্পনা'), findsOneWidget);
        expect(find.text('হিসাব'), findsOneWidget);
        expect(find.byKey(const Key('center_quick_entry_fab')), findsOneWidget);

        await tester.tap(find.byKey(const Key('center_quick_entry_fab')));
        await tester.pumpAndSettle();
        expect(launcherCalled, isTrue);

        await tester.tap(find.text('হিসাব'));
        await tester.pumpAndSettle();
        expect(find.byType(DashboardScreen), findsNothing);

        await tester.tap(find.text('হোম'));
        await tester.pumpAndSettle();
        expect(find.byType(DashboardScreen), findsOneWidget);
      },
    );

    testWidgets(
      'shows clean SnackBar fallback when quickEntryLauncherProvider is null',
      (WidgetTester tester) async {
        final LocalCacheService cache = await _createCache();
        final _FakeDashboardRepository dashboardRepo =
            _FakeDashboardRepository(summary: _sampleSummary());

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              localCacheServiceProvider.overrideWithValue(cache),
              authRepositoryProvider.overrideWithValue(
                _FakeAuthRepository(
                  const AuthUserSnapshot(
                    id: 'user-1',
                    email: 'rokib@example.com',
                    displayName: 'রকিব',
                  ),
                ),
              ),
              onboardingRepositoryProvider.overrideWithValue(
                _FakeOnboardingRepository(_sampleMembership),
              ),
              dashboardRepositoryProvider.overrideWithValue(dashboardRepo),
              quickEntryLauncherProvider.overrideWithValue(null),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme(),
              home: const MainShellScaffold(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('center_quick_entry_fab')));
        await tester.pumpAndSettle();

        expect(find.byType(SnackBar), findsOneWidget);
      },
    );
  });

  group('SelectedYearMonthNotifier', () {
    test('navigates months across year boundaries and validates format', () {
      final ProviderContainer container = ProviderContainer();
      addTearDown(container.dispose);

      final SelectedYearMonthNotifier notifier =
          container.read(selectedYearMonthProvider.notifier);

      notifier.setYearMonth('2026-01');
      expect(container.read(selectedYearMonthProvider), '2026-01');

      notifier.previousMonth();
      expect(container.read(selectedYearMonthProvider), '2025-12');

      notifier.nextMonth();
      expect(container.read(selectedYearMonthProvider), '2026-01');

      notifier.setYearMonth('invalid-month');
      expect(container.read(selectedYearMonthProvider), '2026-01');
    });
  });

  group('DashboardScreen', () {
    testWidgets(
      'displays accounts and recent transactions, and falls back to cached data on network error',
      (WidgetTester tester) async {
        final LocalCacheService cache = await _createCache();
        final _FakeDashboardRepository dashboardRepo =
            _FakeDashboardRepository(summary: _sampleSummary());

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              localCacheServiceProvider.overrideWithValue(cache),
              authRepositoryProvider.overrideWithValue(
                _FakeAuthRepository(
                  const AuthUserSnapshot(
                    id: 'user-1',
                    email: 'rokib@example.com',
                    displayName: 'রকিব',
                  ),
                ),
              ),
              onboardingRepositoryProvider.overrideWithValue(
                _FakeOnboardingRepository(_sampleMembership),
              ),
              dashboardRepositoryProvider.overrideWithValue(dashboardRepo),
              selectedYearMonthProvider.overrideWith(
                () => _FixedYearMonthNotifier('2026-12'),
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme(),
              home: const StoredCopyNotice(
                child: Scaffold(body: DashboardScreen()),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('রহমান পরিবার'), findsOneWidget);
        expect(find.text('-৳১,৫০০'), findsOneWidget);
        expect(find.text('+৳৬০,০০০'), findsOneWidget);
        expect(find.text('⇄ ৳১০,০০০'), findsOneWidget);
        expect(
          find.byKey(const Key('stored_copy_notice')),
          findsNothing,
        );

        // Simulate subsequent network failure and reload from LocalCacheService.
        dashboardRepo.error = Exception('Network unreachable');

        final _FakeDashboardRepository failingRepo = _FakeDashboardRepository(
          error: Exception('Network unreachable'),
        );

        await tester.pumpWidget(
          ProviderScope(
            key: const ValueKey<String>('offline-scope'),
            overrides: [
              localCacheServiceProvider.overrideWithValue(cache),
              authRepositoryProvider.overrideWithValue(
                _FakeAuthRepository(
                  const AuthUserSnapshot(
                    id: 'user-1',
                    email: 'rokib@example.com',
                    displayName: 'রকিব',
                  ),
                ),
              ),
              onboardingRepositoryProvider.overrideWithValue(
                _FakeOnboardingRepository(_sampleMembership),
              ),
              dashboardRepositoryProvider.overrideWithValue(failingRepo),
              selectedYearMonthProvider.overrideWith(
                () => _FixedYearMonthNotifier('2026-12'),
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme(),
              home: const StoredCopyNotice(
                child: Scaffold(body: DashboardScreen()),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(
          find.byKey(const Key('stored_copy_notice')),
          findsOneWidget,
        );
        expect(find.byKey(const Key('personal_liquid_total_amount')), findsOneWidget);
        expect(find.text('-৳১,৫০০'), findsOneWidget);

        // Privacy toggle persists into LocalCacheService and masks dashboard figures.
        await tester.tap(find.byKey(const Key('privacy_eye_toggle')));
        await tester.pumpAndSettle();
        expect(cache.getHideBalances(), isTrue);
        expect(find.text('৳১২,৪৫,০০০'), findsNothing);
        expect(find.text('৳••••••'), findsWidgets);
      },
    );

    testWidgets(
      'navigates month picker and retries cleanly when both network and cache fail',
      (WidgetTester tester) async {
        final LocalCacheService cache = await _createCache();
        final _FakeDashboardRepository repo = _FakeDashboardRepository(
          error: Exception('Offline'),
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              localCacheServiceProvider.overrideWithValue(cache),
              authRepositoryProvider.overrideWithValue(
                _FakeAuthRepository(
                  const AuthUserSnapshot(
                    id: 'user-1',
                    email: 'rokib@example.com',
                    displayName: 'রকিব',
                  ),
                ),
              ),
              onboardingRepositoryProvider.overrideWithValue(
                _FakeOnboardingRepository(_sampleMembership),
              ),
              dashboardRepositoryProvider.overrideWithValue(repo),
              selectedYearMonthProvider.overrideWith(
                () => _FixedYearMonthNotifier('2026-12'),
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme(),
              home: const StoredCopyNotice(
                child: Scaffold(body: DashboardScreen()),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('ডিসেম্বর ২০২৬'), findsOneWidget);
        expect(
          find.text(AppStrings.of(AppLocale.bn).genericError),
          findsOneWidget,
        );

        await tester.tap(find.byKey(const Key('prev_month_button')));
        await tester.pumpAndSettle();
        expect(find.text('নভেম্বর ২০২৬'), findsOneWidget);
        expect(repo.lastYearMonth, '2026-11');

        repo.error = null;
        repo.summary = _sampleSummary(yearMonth: '2026-11');
        final Finder retryBtn = find.text(AppStrings.of(AppLocale.bn).retry);
        await tester.ensureVisible(retryBtn);
        await tester.pumpAndSettle();
        await tester.tap(retryBtn);
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('personal_liquid_total_amount')), findsOneWidget);
      },
    );
  });
}

class _FixedYearMonthNotifier extends SelectedYearMonthNotifier {
  _FixedYearMonthNotifier(this._initial);

  final String _initial;

  @override
  String build() => _initial;
}
