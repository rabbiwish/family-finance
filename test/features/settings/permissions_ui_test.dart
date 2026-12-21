import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:family_finance/app.dart';
import 'package:family_finance/core/cache/local_cache_service.dart';
import 'package:family_finance/core/l10n/app_strings.dart';
import 'package:family_finance/core/models/accounting_models.dart';
import 'package:family_finance/core/supabase/supabase_client_provider.dart';
import 'package:family_finance/core/theme/app_theme.dart';
import 'package:family_finance/features/assets/assets_repository.dart';
import 'package:family_finance/features/assets/assets_screen.dart';
import 'package:family_finance/features/assets/head_account_sheets.dart';
import 'package:family_finance/features/auth/auth_repository.dart';
import 'package:family_finance/features/dashboard/dashboard_provider.dart';
import 'package:family_finance/features/onboarding/onboarding_repository.dart';
import 'package:family_finance/features/settings/category_manager_screen.dart';
import 'package:family_finance/features/settings/qr_invite_sheet.dart';
import 'package:family_finance/features/settings/settings_screen.dart';
import 'package:family_finance/features/shell/main_shell_scaffold.dart';
import 'package:family_finance/features/transactions/transactions_repository.dart';

class _FakeAuthRepository implements AuthRepository {
  _FakeAuthRepository(this._user);

  final AuthUserSnapshot? _user;
  int signOutCalls = 0;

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
  Future<void> signOut() async {
    signOutCalls++;
  }

  @override
  Future<void> signUpWithEmail(
    String email,
    String password, {
    String? displayName,
  }) async {}
}

class _FakeOnboardingRepository implements OnboardingRepository {
  _FakeOnboardingRepository(this.context);

  ActiveFamilyContext? context;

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

class _FakeTransactionsRepository implements TransactionsRepository {
  _FakeTransactionsRepository({
    required this.metadata,
    this.entries = const <JournalEntrySummary>[],
  });

  FamilyLedgerMetadata metadata;
  List<JournalEntrySummary> entries;

  @override
  Future<FamilyLedgerMetadata> fetchLedgerMetadata(String familyId) async =>
      metadata;

  @override
  Future<List<JournalEntrySummary>> listTransactions(
    String familyId,
    TransactionFilter filter,
  ) async =>
      entries;

  @override
  Future<String> postTransaction(PostTransactionRequest request) async =>
      'je-new';

  @override
  Future<String> voidOrReplaceTransaction({
    required String entryId,
    String? newClientTxId,
    PostTransactionRequest? replacement,
  }) async =>
      entryId;
}

class _FakeDashboardRepository implements DashboardRepository {
  @override
  Future<DashboardSummary> fetchDashboardSummary({
    required String familyId,
    required String yearMonth,
  }) async {
    return DashboardSummary(
      yearMonth: yearMonth,
      totalAssetsPaisa: 0,
      totalLiabilitiesPaisa: 0,
      netWorthPaisa: 0,
      prevMonthNetWorthPaisa: 0,
      monthIncomePaisa: 0,
      monthExpensePaisa: 0,
      monthSurplusPaisa: 0,
      accounts: const <FamilyAccount>[],
      spendingByCategory: const <CategoryAmount>[],
      recentEntries: const <JournalEntrySummary>[],
    );
  }
}

class _FakeAssetsAndSettingsRepository implements AssetsAndSettingsRepository {
  @override
  Future<void> deleteAccount(String accountId) async {
    deletedAccountIds.add(accountId);
  }

  final List<String> deletedAccountIds = <String>[];

  @override
  Future<void> resetAllFinancialData(String familyId) async {
    resetCalls.add(familyId);
  }

  final List<String> resetCalls = <String>[];

  _FakeAssetsAndSettingsRepository({
    List<String>? lockedMonths,
  }) : lockedMonths = lockedMonths ?? <String>['2026-10', '2026-11'];

  List<String> lockedMonths;
  int createInviteCalls = 0;
  int revokeInviteCalls = 0;
  int createAccountCalls = 0;
  int updateAccountCalls = 0;
  int revalueAssetCalls = 0;
  int removeMemberCalls = 0;
  int updateFamilySettingsCalls = 0;
  int toggleMonthLockCalls = 0;

  String? lastRevokedInviteId;
  String? lastRemovedMemberId;
  String? lastCreatedAccountName;
  AccountType? lastCreatedAccountType;
  AccountSubtype? lastCreatedAccountSubtype;
  int? lastCreatedOpeningPaisa;
  String? lastCreatedCategoryGroup;
  String? lastRevaluedAccountId;
  int? lastRevaluedPaisa;
  String? lastUpdatedFamilyName;
  String? lastUpdatedCurrencyCode;
  String? lastUpdatedCurrencySymbol;
  String? lastLockedYearMonth;
  bool? lastLockValue;
  String? lastUpdatedAccountId;
  String? lastUpdatedAccountName;
  bool? lastUpdatedAccountArchived;
  String? lastUpdatedCategoryGroup;

  @override
  Future<String> createAccount({
    required String familyId,
    required String name,
    required AccountType accountType,
    required AccountSubtype subtype,
    String? ownerMemberId,
    int openingBalancePaisa = 0,
    DateTime? openingDate,
    String? clientTxId,
    String? categoryGroup,
    String? cardColor,
  }) async {
    createAccountCalls++;
    lastCreatedAccountName = name;
    lastCreatedAccountType = accountType;
    lastCreatedAccountSubtype = subtype;
    lastCreatedOpeningPaisa = openingBalancePaisa;
    lastCreatedCategoryGroup = categoryGroup;
    return 'acc-created-$createAccountCalls';
  }

  @override
  Future<FamilyInvitePayload> createFamilyInvite(String familyId) async {
    createInviteCalls++;
    final String token =
        '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcde$createInviteCalls';
    return FamilyInvitePayload(
      inviteId: 'inv-$createInviteCalls',
      token: token,
      expiresAt: DateTime.now().toUtc().add(const Duration(minutes: 15)),
    );
  }

  @override
  Future<FamilyLockSummary> fetchLockedMonths(String familyId) async =>
      FamilyLockSummary(lockedYearMonths: List<String>.from(lockedMonths));

  @override
  Future<void> removeFamilyMember(String memberId) async {
    removeMemberCalls++;
    lastRemovedMemberId = memberId;
  }

  @override
  Future<String> revalueAsset({
    required String accountId,
    required String clientTxId,
    required DateTime entryDate,
    required int newValuePaisa,
    String description = '',
  }) async {
    revalueAssetCalls++;
    lastRevaluedAccountId = accountId;
    lastRevaluedPaisa = newValuePaisa;
    return 'je-reval-$revalueAssetCalls';
  }

  @override
  Future<void> revokeFamilyInvite(String inviteId) async {
    revokeInviteCalls++;
    lastRevokedInviteId = inviteId;
  }

  @override
  Future<void> toggleMonthLock({
    required String familyId,
    required String yearMonth,
    required bool lock,
  }) async {
    toggleMonthLockCalls++;
    lastLockedYearMonth = yearMonth;
    lastLockValue = lock;
    if (lock && !lockedMonths.contains(yearMonth)) {
      lockedMonths = <String>[...lockedMonths, yearMonth]..sort();
    } else if (!lock) {
      lockedMonths =
          lockedMonths.where((String ym) => ym != yearMonth).toList();
    }
  }

  @override
  Future<void> updateAccount({
    required String accountId,
    required String name,
    required bool isArchived,
    String? categoryGroup,
    String? cardColor,
    String? ownerMemberId,
    bool updateOwner = false,
  }) async {
    updateAccountCalls++;
    lastUpdatedAccountId = accountId;
    lastUpdatedAccountName = name;
    lastUpdatedAccountArchived = isArchived;
    lastUpdatedCategoryGroup = categoryGroup;
  }

  @override
  Future<void> updateFamilySettings({
    required String familyId,
    required String name,
    required String currencyCode,
    required String currencySymbol,
  }) async {
    updateFamilySettingsCalls++;
    lastUpdatedFamilyName = name;
    lastUpdatedCurrencyCode = currencyCode;
    lastUpdatedCurrencySymbol = currencySymbol;
  }
}

const Family _sampleFamily = Family(
  id: 'fam-1',
  name: 'রহমান পরিবার',
  currencyCode: 'BDT',
  currencySymbol: '৳',
);

const FamilyMember _headMember = FamilyMember(
  id: 'mem-head',
  familyId: 'fam-1',
  userId: 'user-head',
  displayName: 'রকিব',
  role: MemberRole.head,
  isActive: true,
);

const FamilyMember _regularMember = FamilyMember(
  id: 'mem-2',
  familyId: 'fam-1',
  userId: 'user-2',
  displayName: 'সুমাইয়া',
  role: MemberRole.member,
  isActive: true,
);

const FamilyMember _formerMember = FamilyMember(
  id: 'mem-former',
  familyId: 'fam-1',
  userId: 'user-former',
  displayName: 'নাদিয়া',
  role: MemberRole.member,
  isActive: false,
);

FamilyLedgerMetadata _sampleMetadata() {
  return FamilyLedgerMetadata(
    accounts: const <FamilyAccount>[
      FamilyAccount(
        id: 'acc-cash',
        name: 'হাতের টাকা - রকিব',
        accountType: AccountType.asset,
        subtype: AccountSubtype.cash,
        ownerMemberId: 'mem-head',
        ownerDisplayName: 'রকিব',
        ownerIsActive: true,
        balancePaisa: 800000,
      ),
      FamilyAccount(
        id: 'acc-bank',
        name: 'ডাচ-বাংলা ব্যাংক',
        accountType: AccountType.asset,
        subtype: AccountSubtype.bank,
        ownerMemberId: null,
        ownerIsActive: true,
        balancePaisa: 15000000,
      ),
      FamilyAccount(
        id: 'acc-mfs-former',
        name: 'বিকাশ - নাদিয়া',
        accountType: AccountType.asset,
        subtype: AccountSubtype.mfs,
        ownerMemberId: 'mem-former',
        ownerDisplayName: 'নাদিয়া',
        ownerIsActive: false,
        balancePaisa: 450000,
      ),
      FamilyAccount(
        id: 'acc-sav',
        name: 'ডিপিএস ফান্ড',
        accountType: AccountType.asset,
        subtype: AccountSubtype.savings,
        ownerMemberId: null,
        ownerIsActive: true,
        balancePaisa: 60000000,
      ),
      FamilyAccount(
        id: 'acc-fixed',
        name: 'ফ্ল্যাট জমি',
        accountType: AccountType.asset,
        subtype: AccountSubtype.fixedAsset,
        ownerMemberId: null,
        ownerIsActive: true,
        balancePaisa: 150000000,
      ),
      FamilyAccount(
        id: 'acc-loan',
        name: 'হোম লোন',
        accountType: AccountType.liability,
        subtype: AccountSubtype.loan,
        ownerMemberId: null,
        ownerIsActive: true,
        balancePaisa: 50000000,
      ),
      FamilyAccount(
        id: 'acc-cc',
        name: 'সিটি ব্যাংক কার্ড',
        accountType: AccountType.liability,
        subtype: AccountSubtype.creditCard,
        ownerMemberId: 'mem-head',
        ownerDisplayName: 'রকিব',
        ownerIsActive: true,
        balancePaisa: 2500000,
      ),
      FamilyAccount(
        id: 'cat-exp-1',
        name: 'বাজার ও খাবার',
        accountType: AccountType.expense,
        subtype: AccountSubtype.category,
      ),
      FamilyAccount(
        id: 'cat-exp-2',
        name: 'পুরাতন বিল',
        accountType: AccountType.expense,
        subtype: AccountSubtype.category,
        isArchived: true,
      ),
      FamilyAccount(
        id: 'cat-inc-1',
        name: 'বেতন',
        accountType: AccountType.income,
        subtype: AccountSubtype.category,
      ),
      FamilyAccount(
        id: 'sys-eq',
        name: 'Opening Balance Equity',
        accountType: AccountType.equity,
        subtype: AccountSubtype.systemEquity,
        isSystem: true,
      ),
    ],
    members: const <FamilyMember>[
      _headMember,
      _regularMember,
      _formerMember,
    ],
    maxLockedMonthEnd: DateTime(2026, 11, 30),
  );
}

List<JournalEntrySummary> _sampleEntries() {
  return <JournalEntrySummary>[
    JournalEntrySummary(
      id: 'je-1',
      entryDate: DateTime(2026, 12, 3),
      txKind: TxKind.expense,
      description: 'সবজি',
      amountPaisa: 50000,
      primaryAccountName: 'বাজার ও খাবার',
      secondaryAccountName: 'হাতের টাকা - রকিব',
      attributedMemberId: 'mem-head',
      attributedMemberName: 'রকিব',
      createdByMemberId: 'mem-head',
      createdAt: DateTime.utc(2026, 12, 3, 10),
    ),
    JournalEntrySummary(
      id: 'je-2',
      entryDate: DateTime(2026, 12, 2),
      txKind: TxKind.income,
      description: 'বেতন',
      amountPaisa: 5000000,
      primaryAccountName: 'বেতন',
      secondaryAccountName: 'ডাচ-বাংলা ব্যাংক',
      attributedMemberId: 'mem-head',
      attributedMemberName: 'রকিব',
      createdByMemberId: 'mem-head',
      createdAt: DateTime.utc(2026, 12, 2, 9),
    ),
  ];
}

Future<LocalCacheService> _createCache([
  Map<String, Object> initialValues = const <String, Object>{'app_locale': 'bn'},
]) async {
  SharedPreferences.setMockInitialValues(initialValues);
  final SharedPreferences prefs = await SharedPreferences.getInstance();
  return LocalCacheService(prefs);
}

Future<void> _pumpScopedWidget(
  WidgetTester tester, {
  required Widget home,
  required FamilyMember currentMember,
  required _FakeAuthRepository authRepo,
  required _FakeOnboardingRepository onboardingRepo,
  required _FakeTransactionsRepository txRepo,
  required _FakeAssetsAndSettingsRepository assetsRepo,
  required LocalCacheService cache,
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        localCacheServiceProvider.overrideWithValue(cache),
        authRepositoryProvider.overrideWithValue(authRepo),
        onboardingRepositoryProvider.overrideWithValue(onboardingRepo),
        transactionsRepositoryProvider.overrideWithValue(txRepo),
        dashboardRepositoryProvider.overrideWithValue(_FakeDashboardRepository()),
        assetsAndSettingsRepositoryProvider.overrideWithValue(assetsRepo),
      ],
      child: MaterialApp(
        theme: AppTheme.lightTheme(),
        home: home,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  group('Permissions & Task 9 UI', () {
    testWidgets(
      '1. MEMBER AssetsScreen displays Liquid, Savings/Fixed, Liability balances + (প্রাক্তন সদস্য) badge and hides HEAD controls',
      (WidgetTester tester) async {
        final LocalCacheService cache = await _createCache();
        final _FakeAuthRepository authRepo = _FakeAuthRepository(
          const AuthUserSnapshot(
            id: 'user-2',
            email: 'sumaiya@example.com',
            displayName: 'সুমাইয়া',
          ),
        );
        final _FakeOnboardingRepository onboardingRepo =
            _FakeOnboardingRepository(
          const ActiveFamilyContext(
            family: _sampleFamily,
            member: _regularMember,
          ),
        );
        final _FakeTransactionsRepository txRepo = _FakeTransactionsRepository(
          metadata: _sampleMetadata(),
          entries: _sampleEntries(),
        );
        final _FakeAssetsAndSettingsRepository assetsRepo =
            _FakeAssetsAndSettingsRepository();

        await _pumpScopedWidget(
          tester,
          home: const Scaffold(body: AssetsScreen()),
          currentMember: _regularMember,
          authRepo: authRepo,
          onboardingRepo: onboardingRepo,
          txRepo: txRepo,
          assetsRepo: assetsRepo,
          cache: cache,
        );

        // Top Net Worth & Totals (Assets: 8000+150000+4500+600000+1500000 = 22,62,500; Liab: 5,25,000; Net: 17,37,500)
        expect(find.text('৳১৭,৩৭,৫০০'), findsOneWidget);
        expect(find.text('৳২২,৬২,৫০০'), findsOneWidget);
        expect(find.text('৳৫,২৫,০০০'), findsNWidgets(2));
        expect(find.text('৳৮,০০০'), findsOneWidget);
        expect(find.text('৳১,৫০,০০০'), findsOneWidget);
        expect(find.text('৳৪,৫০০'), findsOneWidget);
        expect(find.text('৳৬,০০,০০০'), findsOneWidget);
        expect(find.text('৳১৫,০০,০০০'), findsOneWidget);
        expect(find.text('৳৫,০০,০০০'), findsWidgets); // also in the Loans tile
        expect(find.text('৳২৫,০০০'), findsWidgets); // also in the Cards tile

        // 3 Grouped Cards & Accounts
        expect(find.text(AppStrings.of(AppLocale.bn).liquidMoneyGroup), findsOneWidget);
        expect(find.text(AppStrings.of(AppLocale.bn).savingsAndFixedGroup), findsOneWidget);
        expect(find.text(AppStrings.of(AppLocale.bn).loansAndDebtGroup), findsOneWidget);

        expect(find.text('হাতের টাকা - রকিব'), findsOneWidget);
        expect(find.text('ডাচ-বাংলা ব্যাংক'), findsOneWidget);
        expect(find.text('বিকাশ - নাদিয়া'), findsOneWidget);
        expect(find.text('ডিপিএস ফান্ড'), findsOneWidget);
        expect(find.text('ফ্ল্যাট জমি'), findsOneWidget);
        expect(find.text('হোম লোন'), findsOneWidget);
        expect(find.text('সিটি ব্যাংক কার্ড'), findsOneWidget);

        // Former member badge on inactive-member account
        expect(find.textContaining('(প্রাক্তন সদস্য)'), findsOneWidget);

        // HEAD-only controls completely hidden
        expect(find.byKey(const Key('add_account_button')), findsNothing);
        expect(find.byKey(const Key('revalue_asset_acc-sav')), findsNothing);
        expect(find.byKey(const Key('revalue_asset_acc-fixed')), findsNothing);
        expect(find.text(AppStrings.of(AppLocale.bn).updateValueButton), findsNothing);
      },
    );

    testWidgets(
      '2. MEMBER SettingsScreen renders dark-navy header, language toggle & logout, and hides HEAD admin tiles',
      (WidgetTester tester) async {
        final LocalCacheService cache = await _createCache();
        final _FakeAuthRepository authRepo = _FakeAuthRepository(
          const AuthUserSnapshot(
            id: 'user-2',
            email: 'sumaiya@example.com',
            displayName: 'সুমাইয়া',
          ),
        );
        final _FakeOnboardingRepository onboardingRepo =
            _FakeOnboardingRepository(
          const ActiveFamilyContext(
            family: _sampleFamily,
            member: _regularMember,
          ),
        );
        final _FakeTransactionsRepository txRepo = _FakeTransactionsRepository(
          metadata: _sampleMetadata(),
          entries: _sampleEntries(),
        );
        final _FakeAssetsAndSettingsRepository assetsRepo =
            _FakeAssetsAndSettingsRepository();

        await _pumpScopedWidget(
          tester,
          home: const SettingsScreen(),
          currentMember: _regularMember,
          authRepo: authRepo,
          onboardingRepo: onboardingRepo,
          txRepo: txRepo,
          assetsRepo: assetsRepo,
          cache: cache,
        );

        // Dark-navy header card with family name, member name, role pill, and 3 stats
        final Finder navyCard = find.byKey(const Key('settings_navy_header'));
        expect(navyCard, findsOneWidget);
        final Container navyContainer = tester.widget<Container>(navyCard);
        final BoxDecoration decoration = navyContainer.decoration! as BoxDecoration;
        expect(decoration.color, AppColors.navyHeader);

        expect(find.text('রহমান পরিবার'), findsOneWidget);
        expect(find.text('সুমাইয়া'), findsOneWidget);
        expect(find.text('সদস্য'), findsWidgets);
        expect(find.text('অ্যাকাউন্ট'), findsOneWidget);
        expect(find.text('এই মাসের এন্ট্রি'), findsOneWidget);

        // Active counts: 2 active members, 7 active asset/liability accounts, 2 entries
        expect(find.text('২'), findsNWidgets(2));
        expect(find.text('৭'), findsOneWidget);

        // HEAD admin tiles hidden
        expect(find.byKey(const Key('settings_qr_invite_tile')), findsNothing);
        expect(find.byKey(const Key('settings_members_tile')), findsOneWidget);
        expect(find.byKey(const Key('settings_categories_tile')), findsNothing);
        expect(find.byKey(const Key('settings_month_lock_tile')), findsNothing);
        expect(find.byKey(const Key('settings_family_currency_tile')), findsNothing);
        expect(find.byKey(const Key('settings_reset_all_data_tile')), findsNothing);

        // Language toggle & Privacy & Logout visible and functional
        expect(find.text('EN'), findsOneWidget);
        await tester.tap(find.text('EN'));
        await tester.pumpAndSettle();
        expect(cache.getLocale(), AppLocale.en);
        expect(find.text('Sign Out'), findsOneWidget);

        await tester.ensureVisible(find.byKey(const Key('settings_logout_button')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('settings_logout_button')));
        await tester.pumpAndSettle();
        expect(authRepo.signOutCalls, 1);
      },
    );

    testWidgets(
      '3. HEAD sees all admin controls on AssetsScreen & SettingsScreen and can execute admin flows',
      (WidgetTester tester) async {
        final LocalCacheService cache = await _createCache();
        final _FakeAuthRepository authRepo = _FakeAuthRepository(
          const AuthUserSnapshot(
            id: 'user-head',
            email: 'rokib@example.com',
            displayName: 'রকিব',
          ),
        );
        final _FakeOnboardingRepository onboardingRepo =
            _FakeOnboardingRepository(
          const ActiveFamilyContext(
            family: _sampleFamily,
            member: _headMember,
          ),
        );
        final _FakeTransactionsRepository txRepo = _FakeTransactionsRepository(
          metadata: _sampleMetadata(),
          entries: _sampleEntries(),
        );
        final _FakeAssetsAndSettingsRepository assetsRepo =
            _FakeAssetsAndSettingsRepository();

        // Check AssetsScreen for HEAD
        await _pumpScopedWidget(
          tester,
          home: const Scaffold(body: AssetsScreen()),
          currentMember: _headMember,
          authRepo: authRepo,
          onboardingRepo: onboardingRepo,
          txRepo: txRepo,
          assetsRepo: assetsRepo,
          cache: cache,
        );

        expect(find.byKey(const Key('add_account_button')), findsOneWidget);
        expect(find.byKey(const Key('revalue_asset_acc-sav')), findsOneWidget);
        expect(find.byKey(const Key('revalue_asset_acc-fixed')), findsOneWidget);
        // Liquid & Liability accounts do NOT have revalue buttons
        expect(find.byKey(const Key('revalue_asset_acc-cash')), findsNothing);
        expect(find.byKey(const Key('revalue_asset_acc-loan')), findsNothing);

        // Check SettingsScreen with GoRouter to test CategoryManager navigation too
        final GoRouter router = GoRouter(
          initialLocation: '/settings',
          routes: <RouteBase>[
            GoRoute(
              path: '/settings',
              builder: (_, _) => const SettingsScreen(),
              routes: <RouteBase>[
                GoRoute(
                  path: 'categories',
                  builder: (_, _) => const CategoryManagerScreen(),
                ),
              ],
            ),
          ],
        );
        addTearDown(router.dispose);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              localCacheServiceProvider.overrideWithValue(cache),
              authRepositoryProvider.overrideWithValue(authRepo),
              onboardingRepositoryProvider.overrideWithValue(onboardingRepo),
              transactionsRepositoryProvider.overrideWithValue(txRepo),
              dashboardRepositoryProvider.overrideWithValue(_FakeDashboardRepository()),
              assetsAndSettingsRepositoryProvider.overrideWithValue(assetsRepo),
            ],
            child: MaterialApp.router(
              theme: AppTheme.lightTheme(),
              routerConfig: router,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('পরিবার প্রধান'), findsOneWidget);
        expect(find.byKey(const Key('settings_qr_invite_tile')), findsOneWidget);
        expect(find.byKey(const Key('settings_members_tile')), findsOneWidget);
        expect(find.byKey(const Key('settings_categories_tile')), findsOneWidget);
        expect(find.byKey(const Key('settings_month_lock_tile')), findsOneWidget);
        expect(find.byKey(const Key('settings_family_currency_tile')), findsOneWidget);

        // Open Sequential Month Lock modal and lock next month (2026-12)
        await tester.ensureVisible(find.byKey(const Key('settings_month_lock_tile')));
        await tester.tap(find.byKey(const Key('settings_month_lock_tile')));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('lock_next_month_button')), findsOneWidget);
        await tester.tap(find.byKey(const Key('lock_next_month_button')));
        await tester.pumpAndSettle();
        expect(assetsRepo.toggleMonthLockCalls, 1);
        expect(assetsRepo.lastLockedYearMonth, '2026-12');
        expect(assetsRepo.lastLockValue, isTrue);

        // Unlock latest locked month (2026-12)
        await tester.tap(find.byKey(const Key('unlock_latest_month_button')));
        await tester.pumpAndSettle();
        expect(assetsRepo.toggleMonthLockCalls, 2);
        expect(assetsRepo.lastLockedYearMonth, '2026-12');
        expect(assetsRepo.lastLockValue, isFalse);

        // Close sheet
        Navigator.of(tester.element(find.byKey(const Key('lock_next_month_button')))).pop();
        await tester.pumpAndSettle();

        // Navigate to CategoryManagerScreen and add category
        await tester.ensureVisible(find.byKey(const Key('settings_categories_tile')));
        await tester.tap(find.byKey(const Key('settings_categories_tile')));
        await tester.pumpAndSettle();

        expect(find.byType(CategoryManagerScreen), findsOneWidget);
        expect(find.text('বাজার ও খাবার'), findsOneWidget);
        expect(find.text('পুরাতন বিল'), findsOneWidget);
        await tester.tap(find.byKey(const Key('add_category_button')));
        await tester.pumpAndSettle();
        await tester.enterText(find.byKey(const Key('category_name_input')), 'ইন্টারনেট');
        await tester.tap(find.byKey(const Key('save_category_button')));
        await tester.pumpAndSettle();
        expect(assetsRepo.createAccountCalls, 1);
        expect(assetsRepo.lastCreatedAccountName, 'ইন্টারনেট');
        expect(assetsRepo.lastCreatedAccountType, AccountType.expense);
        expect(assetsRepo.lastCreatedAccountSubtype, AccountSubtype.category);
      },
    );

    testWidgets(
      '4. Opening QrInviteSheet calls createFamilyInvite, renders QrImageView, displays MM:SS countdown, and cancels timer cleanly on dispose',
      (WidgetTester tester) async {
        final LocalCacheService cache = await _createCache();
        final _FakeAuthRepository authRepo = _FakeAuthRepository(
          const AuthUserSnapshot(
            id: 'user-head',
            email: 'rokib@example.com',
            displayName: 'রকিব',
          ),
        );
        final _FakeOnboardingRepository onboardingRepo =
            _FakeOnboardingRepository(
          const ActiveFamilyContext(
            family: _sampleFamily,
            member: _headMember,
          ),
        );
        final _FakeTransactionsRepository txRepo = _FakeTransactionsRepository(
          metadata: _sampleMetadata(),
          entries: _sampleEntries(),
        );
        final _FakeAssetsAndSettingsRepository assetsRepo =
            _FakeAssetsAndSettingsRepository();

        await _pumpScopedWidget(
          tester,
          home: Builder(
            builder: (BuildContext context) {
              return Scaffold(
                body: Center(
                  child: FilledButton(
                    key: const Key('open_qr_test_button'),
                    onPressed: () => showQrInviteSheet(context),
                    child: const Text('Open QR'),
                  ),
                ),
              );
            },
          ),
          currentMember: _headMember,
          authRepo: authRepo,
          onboardingRepo: onboardingRepo,
          txRepo: txRepo,
          assetsRepo: assetsRepo,
          cache: cache,
        );

        await tester.tap(find.byKey(const Key('open_qr_test_button')));
        await tester.pumpAndSettle();

        expect(assetsRepo.createInviteCalls, 1);
        expect(find.byType(QrInviteSheet), findsOneWidget);
        expect(find.byKey(const Key('qr_invite_image')), findsOneWidget);
        expect(find.byType(QrImageView), findsOneWidget);

        final Text timerTextBefore =
            tester.widget<Text>(find.byKey(const Key('qr_countdown_timer')));
        expect(
          timerTextBefore.data,
          matches(RegExp(r'[0-9০-৯]{2}:[0-9০-৯]{2}')),
        );

        // Advance timer by 2 seconds and verify live tick without exceptions
        await tester.pump(const Duration(seconds: 2));
        final Text timerTextAfter =
            tester.widget<Text>(find.byKey(const Key('qr_countdown_timer')));
        expect(timerTextAfter.data, isNot(equals(timerTextBefore.data)));

        // Copy & Regenerate flows
        String? clipboardText;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
          SystemChannels.platform,
          (MethodCall methodCall) async {
            if (methodCall.method == 'Clipboard.setData') {
              final Map<dynamic, dynamic> args =
                  methodCall.arguments as Map<dynamic, dynamic>;
              clipboardText = args['text'] as String?;
            }
            return null;
          },
        );
        addTearDown(() {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(SystemChannels.platform, null);
        });

        await tester.ensureVisible(find.byKey(const Key('qr_copy_button')));
        await tester.tap(find.byKey(const Key('qr_copy_button')));
        await tester.pumpAndSettle();
        expect(
          clipboardText,
          'familyfinance://join?token=0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcde1',
        );
        expect(find.text('কপি হয়েছে'), findsOneWidget);

        await tester.ensureVisible(find.byKey(const Key('qr_regenerate_button')));
        await tester.tap(find.byKey(const Key('qr_regenerate_button')));
        await tester.pumpAndSettle();
        expect(assetsRepo.revokeInviteCalls, 1);
        expect(assetsRepo.lastRevokedInviteId, 'inv-1');
        expect(assetsRepo.createInviteCalls, 2);

        // Close sheet and confirm timer was cancelled cleanly (no pending timer assertion)
        Navigator.of(tester.element(find.byType(QrInviteSheet))).pop();
        await tester.pumpAndSettle();
        expect(find.byType(QrInviteSheet), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      '5b. HEAD must type RESET before Reset All Data erases financial data',
      (WidgetTester tester) async {
        final LocalCacheService cache = await _createCache();
        final _FakeAuthRepository authRepo = _FakeAuthRepository(
          const AuthUserSnapshot(
            id: 'user-head',
            email: 'rokib@example.com',
            displayName: 'রকিব',
          ),
        );
        final _FakeOnboardingRepository onboardingRepo =
            _FakeOnboardingRepository(
          const ActiveFamilyContext(
            family: _sampleFamily,
            member: _headMember,
          ),
        );
        final _FakeTransactionsRepository txRepo = _FakeTransactionsRepository(
          metadata: _sampleMetadata(),
          entries: _sampleEntries(),
        );
        final _FakeAssetsAndSettingsRepository assetsRepo =
            _FakeAssetsAndSettingsRepository(
          lockedMonths: const <String>['2026-10'],
        );

        await _pumpScopedWidget(
          tester,
          home: const SettingsScreen(),
          currentMember: _headMember,
          authRepo: authRepo,
          onboardingRepo: onboardingRepo,
          txRepo: txRepo,
          assetsRepo: assetsRepo,
          cache: cache,
        );
        await tester.pumpAndSettle();

        final Finder tile = find.byKey(const Key('settings_reset_all_data_tile'));
        await tester.ensureVisible(tile);
        await tester.tap(tile);
        await tester.pumpAndSettle();

        final Finder confirmButton =
            find.byKey(const Key('confirm_reset_all_data_button'));
        expect(tester.widget<FilledButton>(confirmButton).onPressed, isNull);

        await tester.enterText(find.byKey(const Key('reset_confirm_input')), 'reset');
        await tester.pump();
        expect(tester.widget<FilledButton>(confirmButton).onPressed, isNull);
        expect(assetsRepo.resetCalls, isEmpty);

        await tester.enterText(find.byKey(const Key('reset_confirm_input')), 'RESET');
        await tester.pump();
        await tester.tap(confirmButton);
        await tester.pumpAndSettle();

        expect(assetsRepo.resetCalls, <String>[_sampleFamily.id]);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      '5c. HEAD can permanently delete an account from the edit sheet after confirming',
      (WidgetTester tester) async {
        final LocalCacheService cache = await _createCache();
        final _FakeAuthRepository authRepo = _FakeAuthRepository(
          const AuthUserSnapshot(
            id: 'user-head',
            email: 'rokib@example.com',
            displayName: 'রকিব',
          ),
        );
        final _FakeOnboardingRepository onboardingRepo =
            _FakeOnboardingRepository(
          const ActiveFamilyContext(
            family: _sampleFamily,
            member: _headMember,
          ),
        );
        final FamilyLedgerMetadata metadata = _sampleMetadata();
        final _FakeTransactionsRepository txRepo = _FakeTransactionsRepository(
          metadata: metadata,
          entries: _sampleEntries(),
        );
        final _FakeAssetsAndSettingsRepository assetsRepo =
            _FakeAssetsAndSettingsRepository(lockedMonths: const <String>[]);
        final FamilyAccount target = metadata.accounts.firstWhere(
          (FamilyAccount a) =>
              !a.isSystem && a.accountType == AccountType.asset,
        );

        await _pumpScopedWidget(
          tester,
          home: Scaffold(body: EditAccountSheet(account: target)),
          currentMember: _headMember,
          authRepo: authRepo,
          onboardingRepo: onboardingRepo,
          txRepo: txRepo,
          assetsRepo: assetsRepo,
          cache: cache,
        );
        await tester.pumpAndSettle();

        final Finder deleteButton = find.byKey(const Key('delete_account_button'));
        await tester.ensureVisible(deleteButton);
        await tester.tap(deleteButton);
        await tester.pumpAndSettle();
        expect(assetsRepo.deletedAccountIds, isEmpty);

        await tester.tap(find.byKey(const Key('confirm_delete_account_button')));
        await tester.pumpAndSettle();
        expect(assetsRepo.deletedAccountIds, <String>[target.id]);
      },
    );

    testWidgets(
      '5. HEAD can add account, revalue savings/fixed asset, remove member, update family settings, and rename/archive categories',
      (WidgetTester tester) async {
        final LocalCacheService cache = await _createCache();
        final _FakeAuthRepository authRepo = _FakeAuthRepository(
          const AuthUserSnapshot(
            id: 'user-head',
            email: 'rokib@example.com',
            displayName: 'রকিব',
          ),
        );
        final _FakeOnboardingRepository onboardingRepo =
            _FakeOnboardingRepository(
          const ActiveFamilyContext(
            family: _sampleFamily,
            member: _headMember,
          ),
        );
        final _FakeTransactionsRepository txRepo = _FakeTransactionsRepository(
          metadata: _sampleMetadata(),
          entries: _sampleEntries(),
        );
        final _FakeAssetsAndSettingsRepository assetsRepo =
            _FakeAssetsAndSettingsRepository(
          lockedMonths: const <String>['2026-10', '2026-11'],
        );

        // A. Add Account + Revalue Asset on AssetsScreen
        await _pumpScopedWidget(
          tester,
          home: const Scaffold(body: AssetsScreen()),
          currentMember: _headMember,
          authRepo: authRepo,
          onboardingRepo: onboardingRepo,
          txRepo: txRepo,
          assetsRepo: assetsRepo,
          cache: cache,
        );

        await tester.ensureVisible(find.byKey(const Key('add_account_button')));

        await tester.tap(find.byKey(const Key('add_account_button')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('add_account_name_input')),
          'ব্র্যাক ব্যাংক',
        );
        await tester.enterText(
          find.byKey(const Key('add_account_opening_balance_input')),
          '50000',
        );
        await tester.ensureVisible(
          find.byKey(const Key('submit_add_account_button')),
        );
        await tester.tap(find.byKey(const Key('submit_add_account_button')));
        await tester.pumpAndSettle();

        expect(assetsRepo.createAccountCalls, 1);
        expect(assetsRepo.lastCreatedAccountName, 'ব্র্যাক ব্যাংক');
        expect(assetsRepo.lastCreatedAccountType, AccountType.asset);
        expect(assetsRepo.lastCreatedAccountSubtype, AccountSubtype.bank);
        expect(assetsRepo.lastCreatedOpeningPaisa, 5000000);

        await tester.ensureVisible(
          find.byKey(const Key('revalue_asset_acc-sav')),
        );
        await tester.tap(find.byKey(const Key('revalue_asset_acc-sav')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('revalue_amount_input')),
          '650000',
        );
        await tester.ensureVisible(
          find.byKey(const Key('submit_revalue_button')),
        );
        await tester.tap(find.byKey(const Key('submit_revalue_button')));
        await tester.pumpAndSettle();

        expect(assetsRepo.revalueAssetCalls, 1);
        expect(assetsRepo.lastRevaluedAccountId, 'acc-sav');
        expect(assetsRepo.lastRevaluedPaisa, 65000000);

        // B. Members Removal & Family Settings on SettingsScreen
        await _pumpScopedWidget(
          tester,
          home: const SettingsScreen(),
          currentMember: _headMember,
          authRepo: authRepo,
          onboardingRepo: onboardingRepo,
          txRepo: txRepo,
          assetsRepo: assetsRepo,
          cache: cache,
        );

        await tester.ensureVisible(find.byKey(const Key('settings_members_tile')));
        await tester.tap(find.byKey(const Key('settings_members_tile')));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('remove_member_mem-2')), findsOneWidget);
        expect(find.byKey(const Key('remove_member_mem-head')), findsNothing);
        await tester.tap(find.byKey(const Key('remove_member_mem-2')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('confirm_remove_member_button')));
        await tester.pumpAndSettle();
        expect(assetsRepo.removeMemberCalls, 1);
        expect(assetsRepo.lastRemovedMemberId, 'mem-2');

        Navigator.of(
          tester.element(find.byKey(const Key('remove_member_mem-2'))),
        ).pop();
        await tester.pumpAndSettle();

        await tester.ensureVisible(
          find.byKey(const Key('settings_family_currency_tile')),
        );
        await tester.tap(find.byKey(const Key('settings_family_currency_tile')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('family_name_edit_input')),
          'রহমান পরিবার আপডেটেড',
        );
        await tester.tap(find.byKey(const Key('settings_currency_selector')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('popular_currency_USD')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('save_family_settings_button')));
        await tester.pumpAndSettle();

        expect(assetsRepo.updateFamilySettingsCalls, 1);
        expect(assetsRepo.lastUpdatedFamilyName, 'রহমান পরিবার আপডেটেড');
        expect(assetsRepo.lastUpdatedCurrencyCode, 'USD');
        expect(assetsRepo.lastUpdatedCurrencySymbol, '\$');

        // C. Category Rename & Archive on CategoryManagerScreen
        await _pumpScopedWidget(
          tester,
          home: const CategoryManagerScreen(),
          currentMember: _headMember,
          authRepo: authRepo,
          onboardingRepo: onboardingRepo,
          txRepo: txRepo,
          assetsRepo: assetsRepo,
          cache: cache,
        );

        await tester.tap(find.byKey(const Key('rename_category_cat-exp-1')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('category_name_input')),
          'দৈনিক বাজার',
        );
        await tester.tap(find.byKey(const Key('save_category_button')));
        await tester.pumpAndSettle();
        expect(assetsRepo.updateAccountCalls, 1);
        expect(assetsRepo.lastUpdatedAccountId, 'cat-exp-1');
        expect(assetsRepo.lastUpdatedAccountName, 'দৈনিক বাজার');
        expect(assetsRepo.lastUpdatedAccountArchived, isFalse);

        await tester.tap(
          find.byKey(const Key('toggle_archive_category_cat-exp-1')),
        );
        await tester.pumpAndSettle();
        expect(assetsRepo.updateAccountCalls, 2);
        expect(assetsRepo.lastUpdatedAccountArchived, isTrue);

        await tester.tap(find.byKey(const Key('category_tab_income')));
        await tester.pumpAndSettle();
        expect(find.text('বেতন'), findsOneWidget);
      },
    );

    test('FamilyInvitePayload and FamilyLockSummary compute URIs and sequential lock months', () {
      final FamilyInvitePayload invite = FamilyInvitePayload(
        inviteId: 'inv-1',
        token: 'abcdef',
        expiresAt: DateTime.utc(2026, 12, 3, 18, 15),
      );
      expect(invite.qrUri, 'familyfinance://join?token=abcdef');

      final FamilyLockSummary emptyLocks =
          FamilyLockSummary(lockedYearMonths: const <String>[]);
      expect(emptyLocks.latestLockedYearMonth, isNull);
      expect(emptyLocks.nextSequentialYearMonth, isNull);
      expect(emptyLocks.isMonthLocked('2026-12'), isFalse);

      final FamilyLockSummary locks = FamilyLockSummary(
        lockedYearMonths: const <String>['2026-12', '2026-10', '2026-11'],
      );
      expect(locks.latestLockedYearMonth, '2026-12');
      expect(locks.nextSequentialYearMonth, '2027-01');
      expect(locks.isMonthLocked('2026-11'), isTrue);
      expect(locks.isMonthLocked('2026-12'), isTrue);
      expect(locks.isMonthLocked('2027-01'), isFalse);
    });

    testWidgets(
      '6. App wiring routes tab 2 to AssetsScreen and /settings -> SettingsScreen -> /settings/categories',
      (WidgetTester tester) async {
        final LocalCacheService cache = await _createCache();
        final _FakeAuthRepository authRepo = _FakeAuthRepository(
          const AuthUserSnapshot(
            id: 'user-head',
            email: 'rokib@example.com',
            displayName: 'রকিব',
          ),
        );
        final _FakeOnboardingRepository onboardingRepo =
            _FakeOnboardingRepository(
          const ActiveFamilyContext(
            family: _sampleFamily,
            member: _headMember,
          ),
        );
        final _FakeTransactionsRepository txRepo = _FakeTransactionsRepository(
          metadata: _sampleMetadata(),
          entries: _sampleEntries(),
        );
        final _FakeAssetsAndSettingsRepository assetsRepo =
            _FakeAssetsAndSettingsRepository();

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              localCacheServiceProvider.overrideWithValue(cache),
              authRepositoryProvider.overrideWithValue(authRepo),
              onboardingRepositoryProvider.overrideWithValue(onboardingRepo),
              transactionsRepositoryProvider.overrideWithValue(txRepo),
              dashboardRepositoryProvider.overrideWithValue(
                _FakeDashboardRepository(),
              ),
              assetsAndSettingsRepositoryProvider.overrideWithValue(assetsRepo),
            ],
            child: const FamilyFinanceApp(),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(MainShellScaffold), findsOneWidget);

        // Tap Assets tab (index 2)
        await tester.tap(find.text('হিসাব'));
        await tester.pumpAndSettle();
        expect(find.byType(AssetsScreen), findsOneWidget);

        // Return to Home and open /settings -> SettingsScreen -> /settings/categories
        await tester.tap(find.text('হোম'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('dashboard_settings_button')));
        await tester.pumpAndSettle();
        expect(find.byType(SettingsScreen), findsOneWidget);

        await tester.ensureVisible(
          find.byKey(const Key('settings_categories_tile')),
        );
        await tester.tap(find.byKey(const Key('settings_categories_tile')));
        await tester.pumpAndSettle();
        expect(find.byType(CategoryManagerScreen), findsOneWidget);
      },
    );

    testWidgets(
      '7. SettingsScreen defaults to English when unstored and lets HEAD switch language & pick currency from App Preferences',
      (WidgetTester tester) async {
        final LocalCacheService cache = await _createCache(<String, Object>{});
        final _FakeAuthRepository authRepo = _FakeAuthRepository(
          const AuthUserSnapshot(
            id: 'user-head',
            email: 'rokib@example.com',
            displayName: 'Rakib',
          ),
        );
        final _FakeOnboardingRepository onboardingRepo =
            _FakeOnboardingRepository(
          const ActiveFamilyContext(
            family: _sampleFamily,
            member: _headMember,
          ),
        );
        final _FakeTransactionsRepository txRepo = _FakeTransactionsRepository(
          metadata: _sampleMetadata(),
          entries: _sampleEntries(),
        );
        final _FakeAssetsAndSettingsRepository assetsRepo =
            _FakeAssetsAndSettingsRepository();

        await _pumpScopedWidget(
          tester,
          home: const SettingsScreen(),
          currentMember: _headMember,
          authRepo: authRepo,
          onboardingRepo: onboardingRepo,
          txRepo: txRepo,
          assetsRepo: assetsRepo,
          cache: cache,
        );

        expect(cache.getLocale(), AppLocale.en);
        expect(find.text('Family & Settings'), findsOneWidget);
        expect(find.text('Language (English / বাংলা)'), findsOneWidget);
        expect(
          find.byKey(const Key('settings_preferences_currency_tile')),
          findsOneWidget,
        );

        // Quick-pick RUB from App Preferences currency tile
        await tester.ensureVisible(
          find.byKey(const Key('settings_preferences_currency_tile')),
        );
        await tester.tap(
          find.byKey(const Key('settings_preferences_currency_tile')),
        );
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('currency_picker_search')),
          'ruble',
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('currency_picker_item_RUB')));
        await tester.pumpAndSettle();

        expect(assetsRepo.updateFamilySettingsCalls, 1);
        expect(assetsRepo.lastUpdatedCurrencyCode, 'RUB');
        expect(assetsRepo.lastUpdatedCurrencySymbol, '₽');

        // Switch seamlessly to Bangla
        await tester.ensureVisible(
          find.byKey(const Key('settings_language_toggle')),
        );
        await tester.tap(find.text('বাংলা'));
        await tester.pumpAndSettle();

        expect(cache.getLocale(), AppLocale.bn);
        expect(find.text('ফ্যামিলি ও সেটিংস'), findsOneWidget);
      },
    );
  });
}
