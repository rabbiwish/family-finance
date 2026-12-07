import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:family_finance/core/cache/local_cache_service.dart';
import 'package:family_finance/core/supabase/supabase_client_provider.dart';
import 'package:family_finance/core/theme/app_theme.dart';
import 'package:family_finance/features/auth/auth_repository.dart';
import 'package:family_finance/features/auth/login_screen.dart';

class _SpyAuthRepository implements AuthRepository {
  final StreamController<AuthUserSnapshot?> _ctrl =
      StreamController<AuthUserSnapshot?>.broadcast();

  int googleSignInCalls = 0;
  String? lastEmail;
  String? lastPassword;
  int signUpCalls = 0;

  @override
  Stream<AuthUserSnapshot?> authStateChanges() async* {
    yield null;
    yield* _ctrl.stream;
  }

  @override
  AuthUserSnapshot? get currentUser => null;

  @override
  Future<void> signInWithGoogle() async {
    googleSignInCalls++;
  }

  @override
  Future<void> signInWithEmail(String email, String password) async {
    lastEmail = email;
    lastPassword = password;
  }

  @override
  Future<void> signUpWithEmail(
    String email,
    String password, {
    String? displayName,
  }) async {
    signUpCalls++;
  }

  @override
  Future<void> signOut() async {}

  void dispose() => _ctrl.close();
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('LoginScreen Google-first Auth UI', () {
    Future<void> pumpLogin(
      WidgetTester tester, {
      required _SpyAuthRepository authRepo,
      String initialLocale = 'en',
    }) async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'app_locale': initialLocale,
      });
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            localCacheServiceProvider.overrideWithValue(
              LocalCacheService(prefs),
            ),
            supabaseConfigProvider.overrideWithValue(
              const SupabaseConfig(
                url: 'https://example.supabase.co',
                anonKey: 'anon-key',
              ),
            ),
            authRepositoryProvider.overrideWithValue(authRepo),
          ],
          child: MaterialApp(
            theme: AppTheme.lightTheme(),
            home: const LoginScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets(
      'triggers Google sign-in on primary button tap and omits email Sign Up',
      (WidgetTester tester) async {
        final _SpyAuthRepository authRepo = _SpyAuthRepository();
        addTearDown(authRepo.dispose);

        await pumpLogin(tester, authRepo: authRepo, initialLocale: 'en');

        expect(find.byKey(const Key('login_google_button')), findsOneWidget);
        expect(find.text('Sign Up'), findsNothing);
        expect(find.byKey(const Key('login_email_field')), findsNothing);

        await tester.tap(find.byKey(const Key('login_google_button')));
        await tester.pumpAndSettle();

        expect(authRepo.googleSignInCalls, 1);
        expect(authRepo.signUpCalls, 0);
      },
    );

    testWidgets(
      'existing-user toggle expands email/password form and signs in without overflow at 360px',
      (WidgetTester tester) async {
        tester.view.physicalSize = const Size(360, 780);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final _SpyAuthRepository authRepo = _SpyAuthRepository();
        addTearDown(authRepo.dispose);

        await pumpLogin(tester, authRepo: authRepo, initialLocale: 'bn');

        await tester.tap(find.byKey(const Key('login_existing_email_toggle')));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('login_email_field')), findsOneWidget);
        expect(find.byKey(const Key('login_password_field')), findsOneWidget);

        await tester.enterText(
          find.byKey(const Key('login_email_field')),
          'rokibul.raj@gmail.com',
        );
        await tester.enterText(
          find.byKey(const Key('login_password_field')),
          'secret123',
        );
        await tester.tap(find.byKey(const Key('login_email_submit_button')));
        await tester.pumpAndSettle();

        expect(authRepo.lastEmail, 'rokibul.raj@gmail.com');
        expect(authRepo.lastPassword, 'secret123');
        expect(authRepo.signUpCalls, 0);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
