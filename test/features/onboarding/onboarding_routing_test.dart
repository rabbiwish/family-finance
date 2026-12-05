import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:family_finance/app.dart';
import 'package:family_finance/core/cache/local_cache_service.dart';
import 'package:family_finance/core/l10n/app_strings.dart';
import 'package:family_finance/core/models/accounting_models.dart';
import 'package:family_finance/core/supabase/supabase_client_provider.dart';
import 'package:family_finance/features/auth/auth_repository.dart';
import 'package:family_finance/features/auth/login_screen.dart';
import 'package:family_finance/features/onboarding/family_setup_screen.dart';
import 'package:family_finance/features/onboarding/onboarding_repository.dart';
import 'package:family_finance/features/onboarding/qr_scan_join_screen.dart';

class _FakeAuthRepository implements AuthRepository {
  _FakeAuthRepository({AuthUserSnapshot? initialUser})
      : _currentUser = initialUser;

  final StreamController<AuthUserSnapshot?> _controller =
      StreamController<AuthUserSnapshot?>.broadcast();
  AuthUserSnapshot? _currentUser;

  @override
  AuthUserSnapshot? get currentUser => _currentUser;

  @override
  Stream<AuthUserSnapshot?> authStateChanges() async* {
    yield _currentUser;
    yield* _controller.stream;
  }

  void emitUser(AuthUserSnapshot? user) {
    _currentUser = user;
    _controller.add(user);
  }

  @override
  Future<void> signInWithEmail(String email, String password) async {
    emitUser(
      AuthUserSnapshot(
        id: 'user-1',
        email: email,
        displayName: 'রকিব',
      ),
    );
  }

  @override
  Future<void> signInWithGoogle() async {
    emitUser(
      const AuthUserSnapshot(
        id: 'user-1',
        email: 'rokib@example.com',
        displayName: 'রকিব',
      ),
    );
  }

  @override
  Future<void> signUpWithEmail(
    String email,
    String password, {
    String? displayName,
  }) async {
    emitUser(
      AuthUserSnapshot(
        id: 'user-1',
        email: email,
        displayName: displayName ?? 'রকিব',
      ),
    );
  }

  @override
  Future<void> signOut() async {
    emitUser(null);
  }

  void dispose() {
    _controller.close();
  }
}

class _FakeOnboardingRepository implements OnboardingRepository {
  _FakeOnboardingRepository({
    this.activeContext,
    this.joinError,
  });

  ActiveFamilyContext? activeContext;
  Object? joinError;
  String? lastJoinedToken;
  String? lastJoinedDisplayName;
  String? lastCreatedCurrencyCode;
  String? lastCreatedCurrencySymbol;

  @override
  Future<ActiveFamilyContext?> fetchActiveFamilyContext(String userId) async {
    return activeContext;
  }

  @override
  Future<String> createFamily({
    required String familyName,
    required String displayName,
    String currencyCode = 'USD',
    String currencySymbol = r'$',
  }) async {
    lastCreatedCurrencyCode = currencyCode;
    lastCreatedCurrencySymbol = currencySymbol;
    activeContext = ActiveFamilyContext(
      family: Family(
        id: 'fam-1',
        name: familyName,
        currencyCode: currencyCode,
        currencySymbol: currencySymbol,
      ),
      member: FamilyMember(
        id: 'mem-1',
        familyId: 'fam-1',
        userId: 'user-1',
        displayName: displayName,
        role: MemberRole.head,
      ),
    );
    return 'fam-1';
  }

  @override
  Future<String> joinFamilyByToken({
    required String token,
    required String displayName,
  }) async {
    lastJoinedToken = token;
    lastJoinedDisplayName = displayName;
    if (joinError != null) {
      throw joinError!;
    }
    activeContext = ActiveFamilyContext(
      family: const Family(
        id: 'fam-2',
        name: 'রহমান পরিবার',
        currencyCode: 'BDT',
        currencySymbol: '৳',
      ),
      member: FamilyMember(
        id: 'mem-2',
        familyId: 'fam-2',
        userId: 'user-1',
        displayName: displayName,
        role: MemberRole.member,
      ),
    );
    return 'fam-2';
  }
}

Future<void> _pumpApp(
  WidgetTester tester, {
  required _FakeAuthRepository authRepo,
  required _FakeOnboardingRepository onboardingRepo,
  SupabaseConfig config = const SupabaseConfig(
    url: 'https://demo.supabase.co',
    anonKey: 'demo-anon-key',
  ),
  Map<String, Object> initialPrefs = const <String, Object>{},
}) async {
  SharedPreferences.setMockInitialValues(initialPrefs);
  final SharedPreferences prefs = await SharedPreferences.getInstance();

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        localCacheServiceProvider.overrideWithValue(LocalCacheService(prefs)),
        supabaseConfigProvider.overrideWithValue(config),
        authRepositoryProvider.overrideWithValue(authRepo),
        onboardingRepositoryProvider.overrideWithValue(onboardingRepo),
      ],
      child: const FamilyFinanceApp(),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  const String validHexToken =
      '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';

  group('extractInviteToken', () {
    test('accepts valid 64-char hex and familyfinance://join?token URI', () {
      expect(extractInviteToken(validHexToken), validHexToken);
      expect(extractInviteToken('  ${validHexToken.toUpperCase()} \n'), validHexToken);
      expect(
        extractInviteToken('familyfinance://join?token=$validHexToken'),
        validHexToken,
      );
      expect(
        extractInviteToken('  familyfinance://join?token=${validHexToken.toUpperCase()}  '),
        validHexToken,
      );
    });

    test('rejects invalid, empty, short, or foreign-scheme payloads cleanly', () {
      expect(extractInviteToken(''), isNull);
      expect(extractInviteToken('   \n\t  '), isNull);
      expect(extractInviteToken('garbage-qr-payload'), isNull);
      expect(extractInviteToken('0123456789abcdef'), isNull);
      expect(extractInviteToken('${validHexToken}00'), isNull);
      expect(extractInviteToken('zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz'), isNull);
      expect(extractInviteToken('https://evil.example/join?token=$validHexToken'), isNull);
      expect(extractInviteToken('familyfinance://other?token=$validHexToken'), isNull);
      expect(extractInviteToken('familyfinance://join?token=short'), isNull);
    });
  });

  group('Onboarding routing & guards', () {
    testWidgets('unauthenticated user automatically routes to LoginScreen in English by default', (
      WidgetTester tester,
    ) async {
      final authRepo = _FakeAuthRepository();
      final onboardingRepo = _FakeOnboardingRepository();
      addTearDown(authRepo.dispose);

      await _pumpApp(
        tester,
        authRepo: authRepo,
        onboardingRepo: onboardingRepo,
      );

      expect(find.byType(LoginScreen), findsOneWidget);
      expect(find.text('Continue with Google'), findsOneWidget);
      expect(find.byType(FamilySetupScreen), findsNothing);
    });

    testWidgets(
      'LoginScreen shows setup notice when Supabase is unconfigured and toggles language',
      (WidgetTester tester) async {
        final authRepo = _FakeAuthRepository();
        final onboardingRepo = _FakeOnboardingRepository();
        addTearDown(authRepo.dispose);

        await _pumpApp(
          tester,
          authRepo: authRepo,
          onboardingRepo: onboardingRepo,
          config: const SupabaseConfig(url: '', anonKey: ''),
        );

        expect(find.textContaining('Pass SUPABASE_URL'), findsOneWidget);
        expect(find.text('Continue with Google'), findsOneWidget);

        await tester.tap(find.text('বাংলা'));
        await tester.pumpAndSettle();

        expect(find.text('Google দিয়ে লগইন করুন'), findsOneWidget);
        expect(find.textContaining('SUPABASE_URL'), findsOneWidget);

        await tester.tap(find.text('EN'));
        await tester.pumpAndSettle();

        expect(find.text('Continue with Google'), findsOneWidget);
      },
    );

    testWidgets(
      'authenticated user with null membership routes to FamilySetupScreen showing USD default & world currency picker',
      (WidgetTester tester) async {
        final authRepo = _FakeAuthRepository(
          initialUser: const AuthUserSnapshot(
            id: 'user-1',
            email: 'rokib@example.com',
            displayName: 'রকিব',
          ),
        );
        final onboardingRepo = _FakeOnboardingRepository();
        addTearDown(authRepo.dispose);

        await _pumpApp(
          tester,
          authRepo: authRepo,
          onboardingRepo: onboardingRepo,
        );

        expect(find.byType(FamilySetupScreen), findsOneWidget);
        expect(find.text('Create New Family'), findsWidgets);
        expect(find.textContaining('QR'), findsWidgets);
        expect(find.text('Scan QR to Join'), findsWidgets);
        expect(find.byKey(const Key('setup_currency_selector')), findsOneWidget);
        expect(find.text('USD'), findsOneWidget);
        expect(find.text('US Dollar'), findsOneWidget);
        expect(find.byType(LoginScreen), findsNothing);
      },
    );

    testWidgets(
      'creating a family on FamilySetupScreen defaults to USD and supports picking any world currency',
      (WidgetTester tester) async {
        final authRepo = _FakeAuthRepository(
          initialUser: const AuthUserSnapshot(
            id: 'user-1',
            email: 'rokib@example.com',
            displayName: 'রকিব',
          ),
        );
        final onboardingRepo = _FakeOnboardingRepository();
        addTearDown(authRepo.dispose);

        await _pumpApp(
          tester,
          authRepo: authRepo,
          onboardingRepo: onboardingRepo,
        );

        // Pick EUR from world currency picker
        await tester.ensureVisible(
          find.byKey(const Key('setup_currency_selector')),
        );
        await tester.tap(find.byKey(const Key('setup_currency_selector')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('currency_picker_search')), findsOneWidget);
        await tester.enterText(
          find.byKey(const Key('currency_picker_search')),
          'euro',
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('currency_picker_item_EUR')));
        await tester.pumpAndSettle();

        expect(find.text('EUR'), findsOneWidget);
        expect(find.text('Euro'), findsOneWidget);

        final Finder familyNameField = find.widgetWithText(
          TextFormField,
          AppStrings.of(AppLocale.en).familyNameLabel,
        );
        await tester.enterText(familyNameField, 'আহমেদ পরিবার');

        final Finder createBtn = find.widgetWithText(
          FilledButton,
          AppStrings.of(AppLocale.en).createNewFamily,
        );
        await tester.ensureVisible(createBtn);
        await tester.tap(createBtn);
        await tester.pumpAndSettle();

        expect(find.byType(FamilySetupScreen), findsNothing);
        expect(find.text('আহমেদ পরিবার'), findsOneWidget);
        expect(onboardingRepo.lastCreatedCurrencyCode, 'EUR');
        expect(onboardingRepo.lastCreatedCurrencySymbol, '€');
      },
    );

    testWidgets(
      'authenticated user with active ActiveFamilyContext routes to /home',
      (WidgetTester tester) async {
        final authRepo = _FakeAuthRepository(
          initialUser: const AuthUserSnapshot(
            id: 'user-1',
            email: 'rokib@example.com',
            displayName: 'রকিব',
          ),
        );
        final onboardingRepo = _FakeOnboardingRepository(
          activeContext: const ActiveFamilyContext(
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
          ),
        );
        addTearDown(authRepo.dispose);

        await _pumpApp(
          tester,
          authRepo: authRepo,
          onboardingRepo: onboardingRepo,
        );

        expect(find.byType(LoginScreen), findsNothing);
        expect(find.byType(FamilySetupScreen), findsNothing);
        expect(find.text('রহমান পরিবার'), findsOneWidget);
      },
    );

    testWidgets(
      'submitting invalid QR payload in QrScanJoinScreen displays localized Bangla error without crashing',
      (WidgetTester tester) async {
        final authRepo = _FakeAuthRepository(
          initialUser: const AuthUserSnapshot(
            id: 'user-1',
            email: 'rokib@example.com',
            displayName: 'রকিব',
          ),
        );
        final onboardingRepo = _FakeOnboardingRepository();
        addTearDown(authRepo.dispose);

        await _pumpApp(
          tester,
          authRepo: authRepo,
          onboardingRepo: onboardingRepo,
          initialPrefs: const <String, Object>{'app_locale': 'bn'},
        );

        expect(find.byType(FamilySetupScreen), findsOneWidget);
        final Finder scanButton = find.widgetWithText(
          OutlinedButton,
          AppStrings.of(AppLocale.bn).scanQrToJoin,
        );
        await tester.ensureVisible(scanButton);
        await tester.tap(scanButton);
        await tester.pumpAndSettle();

        expect(find.byType(QrScanJoinScreen), findsOneWidget);

        final Finder codeField = find.byKey(const Key('manual-invite-input'));
        await tester.ensureVisible(codeField);
        await tester.enterText(codeField, 'not-a-valid-qr-code');

        final Finder joinButton = find.widgetWithText(
          FilledButton,
          AppStrings.of(AppLocale.bn).joinFamilyButton,
        );
        await tester.ensureVisible(joinButton);
        await tester.tap(joinButton);
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(
          find.text(AppStrings.of(AppLocale.bn).invalidQrError),
          findsWidgets,
        );
        expect(onboardingRepo.lastJoinedToken, isNull);
      },
    );

    testWidgets(
      'QrScanJoinScreen handles expired server invite error gracefully and succeeds on valid URI',
      (WidgetTester tester) async {
        final authRepo = _FakeAuthRepository(
          initialUser: const AuthUserSnapshot(
            id: 'user-1',
            email: 'rokib@example.com',
            displayName: 'নাদিয়া',
          ),
        );
        final onboardingRepo = _FakeOnboardingRepository(
          joinError: const PostgrestException(
            message: 'INVALID_OR_EXPIRED_INVITE: Invite token is invalid, revoked, or expired',
          ),
        );
        addTearDown(authRepo.dispose);

        await _pumpApp(
          tester,
          authRepo: authRepo,
          onboardingRepo: onboardingRepo,
        );

        final Finder scanButton = find.widgetWithText(
          OutlinedButton,
          AppStrings.of(AppLocale.en).scanQrToJoin,
        );
        await tester.ensureVisible(scanButton);
        await tester.tap(scanButton);
        await tester.pumpAndSettle();

        final Finder codeField = find.byKey(const Key('manual-invite-input'));
        await tester.ensureVisible(codeField);
        await tester.enterText(
          codeField,
          'familyfinance://join?token=$validHexToken',
        );

        final Finder joinButton = find.widgetWithText(
          FilledButton,
          AppStrings.of(AppLocale.en).joinFamilyButton,
        );
        await tester.ensureVisible(joinButton);
        await tester.tap(joinButton);
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(
          find.text(AppStrings.of(AppLocale.en).invalidQrError),
          findsWidgets,
        );
        expect(onboardingRepo.lastJoinedToken, validHexToken);

        onboardingRepo.joinError = null;
        await tester.ensureVisible(joinButton);
        await tester.tap(joinButton);
        await tester.pumpAndSettle();

        expect(find.byType(QrScanJoinScreen), findsNothing);
        expect(find.text('রহমান পরিবার'), findsOneWidget);
      },
    );
  });
}
