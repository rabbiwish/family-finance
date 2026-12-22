import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:local_auth/local_auth.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/supabase/supabase_client_provider.dart';
import '../../core/theme/app_theme.dart';
import '../auth/auth_repository.dart';

const String _kAppLockKey = 'app_lock_settings';

/// How long the app may stay in the background before it locks again.
const Duration kAppLockGrace = Duration(minutes: 1);

String hashAppLockPin(String pin, String salt) =>
    sha256.convert(utf8.encode('$salt:$pin')).toString();

/// App lock settings kept on this device only (the PIN as a salted hash).
@immutable
class AppLockConfig {
  const AppLockConfig({
    this.enabled = false,
    this.biometric = false,
    this.salt = '',
    this.pinHash = '',
  });

  factory AppLockConfig.fromJson(Map<String, dynamic>? j) => j == null
      ? const AppLockConfig()
      : AppLockConfig(
          enabled: (j['enabled'] as bool?) ?? false,
          biometric: (j['biometric'] as bool?) ?? false,
          salt: (j['salt'] as String?) ?? '',
          pinHash: (j['pin_hash'] as String?) ?? '',
        );

  final bool enabled;
  final bool biometric;
  final String salt;
  final String pinHash;

  bool get hasPin => salt.isNotEmpty && pinHash.isNotEmpty;

  bool checkPin(String pin) => hasPin && hashAppLockPin(pin, salt) == pinHash;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'enabled': enabled,
        'biometric': biometric,
        'salt': salt,
        'pin_hash': pinHash,
      };
}

class AppLockConfigNotifier extends Notifier<AppLockConfig> {
  @override
  AppLockConfig build() => AppLockConfig.fromJson(
        ref.watch(localCacheServiceProvider).readJson(_kAppLockKey),
      );

  Future<void> _save(AppLockConfig c) async {
    state = c;
    await ref.read(localCacheServiceProvider).saveJson(_kAppLockKey, c.toJson());
  }

  /// Turns the lock on with a new PIN (4–6 digits).
  Future<void> enableWithPin(String pin, {bool biometric = false}) {
    final Random r = Random.secure();
    final String salt =
        base64UrlEncode(List<int>.generate(16, (_) => r.nextInt(256)));
    return _save(
      AppLockConfig(
        enabled: true,
        biometric: biometric,
        salt: salt,
        pinHash: hashAppLockPin(pin, salt),
      ),
    );
  }

  Future<void> setBiometric(bool on) => _save(
        AppLockConfig(
          enabled: state.enabled,
          biometric: on,
          salt: state.salt,
          pinHash: state.pinHash,
        ),
      );

  Future<void> disable() async {
    state = const AppLockConfig();
    await ref.read(localCacheServiceProvider).remove(_kAppLockKey);
  }
}

final NotifierProvider<AppLockConfigNotifier, AppLockConfig>
    appLockConfigProvider =
    NotifierProvider<AppLockConfigNotifier, AppLockConfig>(
  AppLockConfigNotifier.new,
);

/// Whether the lock screen is showing. Starts locked when the lock is on.
class AppLockedNotifier extends Notifier<bool> {
  @override
  bool build() => ref.read(appLockConfigProvider).enabled;

  void lock() {
    if (ref.read(appLockConfigProvider).enabled) {
      state = true;
    }
  }

  void unlock() => state = false;
}

final NotifierProvider<AppLockedNotifier, bool> appLockedProvider =
    NotifierProvider<AppLockedNotifier, bool>(AppLockedNotifier.new);

/// Fingerprint / face / phone screen lock, where the platform has it.
class BiometricAuth {
  const BiometricAuth();

  Future<bool> isAvailable() async {
    if (kIsWeb) {
      return false;
    }
    try {
      final LocalAuthentication auth = LocalAuthentication();
      return await auth.isDeviceSupported() && await auth.canCheckBiometrics;
    } catch (_) {
      return false;
    }
  }

  Future<bool> authenticate(String reason) async {
    if (kIsWeb) {
      return false;
    }
    try {
      return await LocalAuthentication().authenticate(localizedReason: reason);
    } catch (_) {
      return false;
    }
  }
}

final Provider<BiometricAuth> biometricAuthProvider =
    Provider<BiometricAuth>((Ref ref) => const BiometricAuth());

/// Shows the lock screen over the app when the lock is on: at start and after
/// the app was in the background longer than [kAppLockGrace]. The app stays
/// mounted underneath, so nothing in progress is lost.
class AppLockGate extends ConsumerStatefulWidget {
  const AppLockGate({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<AppLockGate> createState() => _AppLockGateState();
}

class _AppLockGateState extends ConsumerState<AppLockGate>
    with WidgetsBindingObserver {
  DateTime? _backgroundedAt;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) {
      _backgroundedAt ??= DateTime.now();
    } else if (state == AppLifecycleState.resumed) {
      final DateTime? since = _backgroundedAt;
      _backgroundedAt = null;
      if (since != null && DateTime.now().difference(since) >= kAppLockGrace) {
        ref.read(appLockedProvider.notifier).lock();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final AppLockConfig config = ref.watch(appLockConfigProvider);
    final bool locked = ref.watch(appLockedProvider);
    final bool signedIn = ref.watch(authStateProvider).value != null;
    final bool show = config.enabled && config.hasPin && locked && signedIn;
    return Stack(
      children: <Widget>[
        widget.child,
        if (show) const Positioned.fill(child: AppLockScreen()),
      ],
    );
  }
}

class AppLockScreen extends ConsumerStatefulWidget {
  const AppLockScreen({super.key});

  @override
  ConsumerState<AppLockScreen> createState() => _AppLockScreenState();
}

class _AppLockScreenState extends ConsumerState<AppLockScreen> {
  String _pin = '';
  String? _error;
  int _wrong = 0;
  DateTime? _blockedUntil;
  Timer? _ticker;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _tryBiometric());
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  Future<void> _tryBiometric() async {
    final AppLockConfig c = ref.read(appLockConfigProvider);
    if (!c.biometric || !mounted) {
      return;
    }
    final AppStrings s = AppStrings.of(ref.read(appLocaleProvider));
    final bool ok = await ref.read(biometricAuthProvider).authenticate(
          s.isBengali
              ? 'ফ্যামিলি ফাইন্যান্স খুলতে আঙুলের ছাপ দিন'
              : 'Unlock Family Finance',
        );
    if (ok && mounted) {
      ref.read(appLockedProvider.notifier).unlock();
    }
  }

  bool get _blocked =>
      _blockedUntil != null && DateTime.now().isBefore(_blockedUntil!);

  void _press(String d, AppStrings s) {
    if (_blocked || _pin.length >= 6) {
      return;
    }
    setState(() {
      _pin += d;
      _error = null;
    });
    final AppLockConfig c = ref.read(appLockConfigProvider);
    if (_pin.length >= 4 && c.checkPin(_pin)) {
      ref.read(appLockedProvider.notifier).unlock();
      return;
    }
    if (_pin.length == 6) {
      _fail(s);
    }
  }

  void _submit(AppStrings s) {
    if (_pin.length < 4 || _blocked) {
      return;
    }
    if (ref.read(appLockConfigProvider).checkPin(_pin)) {
      ref.read(appLockedProvider.notifier).unlock();
    } else {
      _fail(s);
    }
  }

  void _fail(AppStrings s) {
    _wrong++;
    setState(() {
      _pin = '';
      _error = s.isBengali ? 'ভুল PIN' : 'Wrong PIN';
      if (_wrong >= 5) {
        _wrong = 0;
        _blockedUntil = DateTime.now().add(const Duration(seconds: 30));
        _ticker?.cancel();
        _ticker = Timer.periodic(const Duration(seconds: 1), (Timer t) {
          if (!_blocked) {
            t.cancel();
          }
          if (mounted) {
            setState(() {});
          }
        });
      }
    });
  }

  Future<void> _forgot(AppStrings s) async {
    final bool bn = s.isBengali;
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        title: Text(bn ? 'PIN ভুলে গেছেন?' : 'Forgot PIN?'),
        content: Text(
          bn
              ? 'লগআউট করে আবার লগইন করলে অ্যাপ লক বন্ধ হয়ে যাবে। আপনার হিসাবের কোনো তথ্য মুছবে না।'
              : 'Sign out and sign in again to turn the app lock off. No data is deleted.',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(s.cancel),
          ),
          FilledButton(
            key: const Key('app_lock_forgot_confirm'),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(bn ? 'লগআউট' : 'Sign out'),
          ),
        ],
      ),
    );
    if (ok != true) {
      return;
    }
    await ref.read(appLockConfigProvider.notifier).disable();
    ref.read(appLockedProvider.notifier).unlock();
    await ref.read(authRepositoryProvider).signOut();
  }

  @override
  Widget build(BuildContext context) {
    final AppStrings s = AppStrings.of(ref.watch(appLocaleProvider));
    final bool bn = s.isBengali;
    final AppLockConfig c = ref.watch(appLockConfigProvider);
    final int secondsLeft = _blocked
        ? _blockedUntil!.difference(DateTime.now()).inSeconds + 1
        : 0;

    Widget key(String label, {VoidCallback? onTap, Widget? child, Key? k}) =>
        Expanded(
          child: Padding(
            padding: const EdgeInsets.all(6),
            child: AspectRatio(
              aspectRatio: 1.6,
              child: Material(
                color: AppColors.cardWhite,
                borderRadius: BorderRadius.circular(18),
                child: InkWell(
                  key: k,
                  borderRadius: BorderRadius.circular(18),
                  onTap: onTap,
                  child: Center(
                    child: child ??
                        Text(
                          label,
                          style: const TextStyle(
                            fontSize: 24,
                            fontWeight: FontWeight.w700,
                            color: AppColors.textPrimary,
                          ),
                        ),
                  ),
                ),
              ),
            ),
          ),
        );

    Widget digit(String d) => key(
          d,
          k: Key('app_lock_key_$d'),
          onTap: () => _press(d, s),
        );

    return Material(
      color: AppColors.canvasTop,
      child: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 380),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: Column(
                key: const Key('app_lock_screen'),
                mainAxisAlignment: MainAxisAlignment.center,
                children: <Widget>[
                  const Icon(
                    Icons.lock_rounded,
                    size: 44,
                    color: AppColors.indigoStart,
                  ),
                  const SizedBox(height: 10),
                  Text(
                    bn ? 'অ্যাপ লক করা আছে' : 'App locked',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    _blocked
                        ? (bn
                            ? '$secondsLeft সেকেন্ড পর আবার চেষ্টা করুন'
                            : 'Try again in $secondsLeft s')
                        : (_error ?? (bn ? 'PIN দিন' : 'Enter your PIN')),
                    style: TextStyle(
                      color: _error != null || _blocked
                          ? AppColors.expenseRed
                          : AppColors.textSecondary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 16),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: <Widget>[
                      for (int i = 0; i < 6; i++)
                        Container(
                          margin: const EdgeInsets.symmetric(horizontal: 6),
                          width: 14,
                          height: 14,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: i < _pin.length
                                ? AppColors.indigoStart
                                : (i < 4
                                    ? AppColors.borderSubtle
                                    : AppColors.borderSubtle.withValues(alpha: 0.4)),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 20),
                  for (final List<String> row in const <List<String>>[
                    <String>['1', '2', '3'],
                    <String>['4', '5', '6'],
                    <String>['7', '8', '9'],
                  ])
                    Row(children: <Widget>[for (final String d in row) digit(d)]),
                  Row(
                    children: <Widget>[
                      if (c.biometric && !kIsWeb)
                        key(
                          '',
                          k: const Key('app_lock_biometric'),
                          onTap: _tryBiometric,
                          child: const Icon(
                            Icons.fingerprint_rounded,
                            size: 30,
                            color: AppColors.indigoStart,
                          ),
                        )
                      else
                        key(
                          '',
                          k: const Key('app_lock_ok'),
                          onTap: () => _submit(s),
                          child: const Icon(
                            Icons.check_rounded,
                            size: 28,
                            color: AppColors.indigoStart,
                          ),
                        ),
                      digit('0'),
                      key(
                        '',
                        k: const Key('app_lock_backspace'),
                        onTap: () => setState(() {
                          if (_pin.isNotEmpty) {
                            _pin = _pin.substring(0, _pin.length - 1);
                          }
                        }),
                        child: const Icon(
                          Icons.backspace_outlined,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  TextButton(
                    key: const Key('app_lock_forgot'),
                    onPressed: () => _forgot(s),
                    child: Text(bn ? 'PIN ভুলে গেছেন?' : 'Forgot PIN?'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
