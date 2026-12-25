import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart' as fb;
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/supabase/supabase_client_provider.dart';
import '../admin_control/app_control_repository.dart';
import '../notifications/push_notification_service.dart';

/// Minimal authenticated user snapshot decoupled from Supabase's [User] type.
@immutable
class AuthUserSnapshot {
  const AuthUserSnapshot({
    required this.id,
    this.email,
    this.displayName,
  });

  final String id;
  final String? email;
  final String? displayName;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AuthUserSnapshot &&
          runtimeType == other.runtimeType &&
          id == other.id &&
          email == other.email &&
          displayName == other.displayName;

  @override
  int get hashCode => Object.hash(id, email, displayName);

  @override
  String toString() =>
      'AuthUserSnapshot(id: $id, email: $email, displayName: $displayName)';
}

/// Domain exception for user-facing authentication errors or cancellations.
class AuthActionException implements Exception {
  const AuthActionException(this.message, {this.isCancellation = false});

  final String message;
  final bool isCancellation;

  @override
  String toString() => message;
}

/// Contract for authentication operations and reactive auth state.
abstract class AuthRepository {
  Stream<AuthUserSnapshot?> authStateChanges();
  AuthUserSnapshot? get currentUser;
  Future<void> signInWithGoogle();
  Future<void> signInWithEmail(String email, String password);
  Future<void> signUpWithEmail(
    String email,
    String password, {
    String? displayName,
  });
  Future<void> signOut();
}

/// Supabase-backed implementation supporting Google Sign-In and Email/Password.
class SupabaseAuthRepository implements AuthRepository {
  SupabaseAuthRepository(
    this._client,
    this._config, {
    this._beforeSignOut,
  });

  /// Runs while the session is still valid.
  final Future<void> Function()? _beforeSignOut;

  final SupabaseClient? _client;
  final SupabaseConfig _config;
  Future<void>? _googleInitFuture;
  bool _googleInitialized = false;

  SupabaseClient _requireClient() {
    final SupabaseClient? client = _client;
    if (client == null) {
      throw const AuthActionException('SUPABASE_NOT_CONFIGURED');
    }
    return client;
  }

  AuthUserSnapshot? _toSnapshot(User? user) {
    if (user == null) {
      return null;
    }
    final Map<String, dynamic>? meta = user.userMetadata;
    final String? rawName = (meta?['display_name'] as String?) ??
        (meta?['full_name'] as String?) ??
        (meta?['name'] as String?);
    final String? trimmedName =
        (rawName != null && rawName.trim().isNotEmpty) ? rawName.trim() : null;
    return AuthUserSnapshot(
      id: user.id,
      email: user.email,
      displayName: trimmedName,
    );
  }

  Future<void> _ensureGoogleInitialized() {
    return _googleInitFuture ??= _initializeGoogle();
  }

  Future<void> _initializeGoogle() async {
    final String webClientId = _config.googleWebClientId.trim();
    await GoogleSignIn.instance.initialize(
      serverClientId: webClientId.isEmpty ? null : webClientId,
    );
    _googleInitialized = true;
  }

  @override
  AuthUserSnapshot? get currentUser => _toSnapshot(_client?.auth.currentUser);

  @override
  Stream<AuthUserSnapshot?> authStateChanges() {
    final SupabaseClient? client = _client;
    if (client == null) {
      return Stream<AuthUserSnapshot?>.value(null);
    }
    return Stream<AuthUserSnapshot?>.multi((
      StreamController<AuthUserSnapshot?> controller,
    ) {
      controller.add(currentUser);
      final StreamSubscription<AuthState> subscription =
          client.auth.onAuthStateChange.listen(
        (AuthState data) {
          controller.add(_toSnapshot(data.session?.user));
        },
        onError: (Object _, StackTrace _) {
          // Keep current session state on transient offline token refresh failures.
        },
      );
      controller.onCancel = subscription.cancel;
    });
  }

  @override
  Future<void> signInWithGoogle() async {
    final SupabaseClient client = _requireClient();

    if (kIsWeb) {
      await _signInWithGoogleWeb(client);
      return;
    }

    await _signInWithGoogleNativeOrOAuth(client);
  }

  Future<void> _signInWithGoogleWeb(SupabaseClient client) async {
    await initializeFirebaseSafely();
    if (Firebase.apps.isNotEmpty) {
      try {
        final fb.GoogleAuthProvider provider = fb.GoogleAuthProvider()
          ..addScope('email')
          ..addScope('profile')
          ..setCustomParameters(<String, String>{'prompt': 'select_account'});
        final fb.UserCredential result = await fb.FirebaseAuth.instance
            .signInWithPopup(provider);
        final fb.OAuthCredential? cred =
            result.credential as fb.OAuthCredential?;
        final String? idToken = cred?.idToken;
        if (idToken != null && idToken.isNotEmpty) {
          await client.auth.signInWithIdToken(
            provider: OAuthProvider.google,
            idToken: idToken,
            accessToken: cred?.accessToken,
          );
          unawaited(fb.FirebaseAuth.instance.signOut());
          return;
        }
      } on fb.FirebaseAuthException catch (error) {
        if (error.code == 'popup-closed-by-user' ||
            error.code == 'cancelled-popup-request' ||
            error.code == 'user-cancelled') {
          throw const AuthActionException(
            'Google Sign-In canceled',
            isCancellation: true,
          );
        }
        // Popup blocked or unsupported in standalone webview: fall back to OAuth redirect.
      } catch (error) {
        if (error is AuthActionException || error is AuthException) {
          rethrow;
        }
      }
    }

    final String baseHref = Uri.base.toString().split('#').first;
    await client.auth.signInWithOAuth(
      OAuthProvider.google,
      redirectTo: baseHref.isNotEmpty ? baseHref : null,
      authScreenLaunchMode: LaunchMode.platformDefault,
    );
  }

  Future<void> _signInWithGoogleNativeOrOAuth(SupabaseClient client) async {
    try {
      await _ensureGoogleInitialized();
      if (GoogleSignIn.instance.supportsAuthenticate()) {
        final GoogleSignInAccount account =
            await GoogleSignIn.instance.authenticate();
        final String? idToken = account.authentication.idToken;
        if (idToken != null && idToken.isNotEmpty) {
          await client.auth.signInWithIdToken(
            provider: OAuthProvider.google,
            idToken: idToken,
          );
          return;
        }
      }
    } on GoogleSignInException catch (error) {
      if (error.code == GoogleSignInExceptionCode.canceled) {
        throw const AuthActionException(
          'Google Sign-In canceled',
          isCancellation: true,
        );
      }
      // Fall through to Supabase browser OAuth when native picker fails on device.
    } catch (error) {
      if (error is AuthActionException || error is AuthException) {
        rethrow;
      }
    }

    await client.auth.signInWithOAuth(
      OAuthProvider.google,
      redirectTo: 'io.supabase.familyfinance://login-callback/',
      authScreenLaunchMode: LaunchMode.externalApplication,
    );
  }

  @override
  Future<void> signInWithEmail(String email, String password) async {
    final SupabaseClient client = _requireClient();
    await client.auth.signInWithPassword(
      email: email.trim(),
      password: password,
    );
  }

  @override
  Future<void> signUpWithEmail(
    String email,
    String password, {
    String? displayName,
  }) async {
    final SupabaseClient client = _requireClient();
    final String? trimmedName = displayName?.trim();
    await client.auth.signUp(
      email: email.trim(),
      password: password,
      data: (trimmedName != null && trimmedName.isNotEmpty)
          ? <String, dynamic>{'display_name': trimmedName}
          : null,
    );
  }

  @override
  Future<void> signOut() async {
    final SupabaseClient? client = _client;
    if (client != null) {
      await _beforeSignOut?.call();
      await client.auth.signOut();
    }
    if (_googleInitialized) {
      try {
        await GoogleSignIn.instance.signOut();
      } catch (_) {
        // Ignore Google SDK sign-out errors after clearing Supabase session.
      }
    }
    if (Firebase.apps.isNotEmpty) {
      try {
        await fb.FirebaseAuth.instance.signOut();
      } catch (_) {
        // Ignore Firebase auth sign-out errors.
      }
    }
  }
}

/// Provides the active [AuthRepository].
final Provider<AuthRepository> authRepositoryProvider = Provider<AuthRepository>(
  (Ref ref) => SupabaseAuthRepository(
    ref.watch(supabaseClientProvider),
    ref.watch(supabaseConfigProvider),
    beforeSignOut: () => ref
        .read(pushNotificationServiceProvider)
        .forgetThisDevice(ref.read(appControlRepositoryProvider)),
  ),
);

/// Reactive stream of the signed-in user (or `null` when signed out).
final StreamProvider<AuthUserSnapshot?> authStateProvider =
    StreamProvider<AuthUserSnapshot?>(
  (Ref ref) => ref.watch(authRepositoryProvider).authStateChanges(),
);
