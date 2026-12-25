import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/supabase/supabase_client_provider.dart';
import '../../core/theme/app_theme.dart';
import 'auth_repository.dart';

/// Compact segmented pill to toggle between English (`EN`) and Bengali (`বাংলা`).
class LanguageTogglePill extends ConsumerWidget {
  const LanguageTogglePill({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AppLocale locale = ref.watch(appLocaleProvider);
    final bool isBn = locale == AppLocale.bn;

    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: AppColors.cardWhite,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: AppColors.borderSubtle),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          _LocaleSegment(
            label: 'EN',
            selected: !isBn,
            onTap: () =>
                ref.read(appLocaleProvider.notifier).setLocale(AppLocale.en),
          ),
          _LocaleSegment(
            label: 'বাংলা',
            selected: isBn,
            onTap: () =>
                ref.read(appLocaleProvider.notifier).setLocale(AppLocale.bn),
          ),
        ],
      ),
    );
  }
}

class _LocaleSegment extends StatelessWidget {
  const _LocaleSegment({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: selected ? AppColors.brandFill : Colors.transparent,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: AppText.small,
            fontWeight: FontWeight.w600,
            color: selected ? Colors.white : AppColors.textSecondary,
          ),
        ),
      ),
    );
  }
}

/// Login & Sign-Up screen with 1-tap Google Sign-In and Email/Password form.
class LoginScreen extends ConsumerStatefulWidget {
  const LoginScreen({super.key});

  @override
  ConsumerState<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends ConsumerState<LoginScreen> {
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();
  final TextEditingController _emailController = TextEditingController();
  final TextEditingController _passwordController = TextEditingController();

  bool _showEmailSignIn = false;
  bool _obscurePassword = true;
  bool _isBusy = false;

  @override
  void dispose() {
    _emailController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  void _showSnackBar(String message, {bool isError = true}) {
    if (!mounted) {
      return;
    }
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          backgroundColor:
              isError ? AppColors.expenseFill : AppColors.brandFill,
          behavior: SnackBarBehavior.floating,
        ),
      );
  }

  String _friendlyAuthError(Object error, AppStrings strings) {
    if (error is AuthActionException) {
      if (error.message == 'SUPABASE_NOT_CONFIGURED') {
        return strings.isBengali
            ? 'Supabase কনফিগার করা হয়নি (--dart-define=SUPABASE_URL ও SUPABASE_ANON_KEY দিন)।'
            : 'Supabase is not configured. Provide SUPABASE_URL and SUPABASE_ANON_KEY.';
      }
      return error.message;
    }
    if (error is AuthException) {
      final String msg = error.message.toLowerCase();
      if (msg.contains('invalid login credentials')) {
        return strings.isBengali
            ? 'ইমেইল বা পাসওয়ার্ড সঠিক নয়'
            : 'Invalid email or password';
      }
      if (msg.contains('already registered')) {
        return strings.isBengali
            ? 'এই ইমেইল দিয়ে আগেই অ্যাকাউন্ট খোলা আছে'
            : 'An account with this email already exists';
      }
      if (error.message.trim().isNotEmpty) {
        return error.message;
      }
    }
    return strings.genericError;
  }

  Future<void> _handleGoogleSignIn() async {
    final AppStrings strings = AppStrings.of(ref.read(appLocaleProvider));
    if (!ref.read(supabaseConfigProvider).isConfigured &&
        ref.read(supabaseClientProvider) == null) {
      _showSnackBar(
        strings.isBengali
            ? 'প্রথমে SUPABASE_URL এবং SUPABASE_ANON_KEY সেট করুন'
            : 'Configure SUPABASE_URL and SUPABASE_ANON_KEY first',
      );
      return;
    }

    setState(() => _isBusy = true);
    try {
      await ref.read(authRepositoryProvider).signInWithGoogle();
    } on AuthActionException catch (error) {
      if (!error.isCancellation) {
        _showSnackBar(_friendlyAuthError(error, strings));
      }
    } catch (error) {
      _showSnackBar(_friendlyAuthError(error, strings));
    } finally {
      if (mounted) {
        setState(() => _isBusy = false);
      }
    }
  }

  Future<void> _handleEmailSubmit() async {
    if (!_formKey.currentState!.validate()) {
      return;
    }
    final AppStrings strings = AppStrings.of(ref.read(appLocaleProvider));
    setState(() => _isBusy = true);
    try {
      await ref.read(authRepositoryProvider).signInWithEmail(
        _emailController.text,
        _passwordController.text,
      );
    } catch (error) {
      _showSnackBar(_friendlyAuthError(error, strings));
    } finally {
      if (mounted) {
        setState(() => _isBusy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final AppLocale locale = ref.watch(appLocaleProvider);
    final AppStrings strings = AppStrings.of(locale);
    final SupabaseConfig config = ref.watch(supabaseConfigProvider);
    final bool isRedirecting = ref.watch(authStateProvider).value != null;
    final bool controlsDisabled = _isBusy || isRedirecting;
    final TextTheme textTheme = Theme.of(context).textTheme;

    return Scaffold(
      body: Container(
        decoration: AppTheme.canvasBackgroundDecoration,
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 20),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 440),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: <Widget>[
                        Expanded(
                          child: Row(
                            children: <Widget>[
                              ClipRRect(
                                borderRadius: BorderRadius.circular(12),
                                child: Image.asset(
                                  'assets/branding/app_icon.png',
                                  width: 40,
                                  height: 40,
                                  fit: BoxFit.cover,
                                ),
                              ),
                              const SizedBox(width: 10),
                              Flexible(
                                child: Text(
                                  strings.appTitle,
                                  style: textTheme.titleMedium,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        const LanguageTogglePill(),
                      ],
                    ),
                    const SizedBox(height: 20),
                    if (!config.isConfigured) ...<Widget>[
                      _UnconfiguredBanner(isBengali: strings.isBengali),
                      const SizedBox(height: 16),
                    ],
                    Container(
                      padding: const EdgeInsets.all(24),
                      decoration: AppTheme.elevatedCardDecoration(radius: 24),
                      child: Form(
                        key: _formKey,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: <Widget>[
                            Text(
                              strings.loginWelcomeTitle,
                              style: textTheme.headlineMedium,
                            ),
                            const SizedBox(height: 8),
                            Text(
                              strings.isBengali
                                  ? 'নতুন ও পুরোনো সব ইউজার ১ ট্যাপেই গুগল অ্যাকাউন্ট দিয়ে নিরাপদ লগইন করতে পারবেন।'
                                  : 'Sign in with Google in one tap — works for both new and existing users.',
                              style: textTheme.bodyMedium,
                            ),
                            const SizedBox(height: 22),
                            FilledButton.icon(
                              key: const Key('login_google_button'),
                              style: FilledButton.styleFrom(
                                minimumSize: const Size(double.infinity, 54),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(16),
                                ),
                              ),
                              onPressed:
                                  controlsDisabled ? null : _handleGoogleSignIn,
                              icon: controlsDisabled
                                  ? const SizedBox(
                                      width: 18,
                                      height: 18,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: Colors.white,
                                      ),
                                    )
                                  : const Icon(Icons.g_mobiledata_rounded,
                                      size: 28),
                              label: Text(
                                strings.continueWithGoogle,
                                style: const TextStyle(
                                  fontSize: AppText.title,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                            const SizedBox(height: 18),
                            Row(
                              children: <Widget>[
                                const Expanded(child: Divider()),
                                Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                  ),
                                  child: Text(
                                    strings.orWithEmail,
                                    style: textTheme.labelSmall,
                                  ),
                                ),
                                const Expanded(child: Divider()),
                              ],
                            ),
                            const SizedBox(height: 10),
                            InkWell(
                              key: const Key('login_existing_email_toggle'),
                              borderRadius: BorderRadius.circular(12),
                              onTap: controlsDisabled
                                  ? null
                                  : () => setState(
                                        () => _showEmailSignIn =
                                            !_showEmailSignIn,
                                      ),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 8,
                                  horizontal: 4,
                                ),
                                child: Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: <Widget>[
                                    Icon(
                                      Icons.mail_outline_rounded,
                                      size: 18,
                                      color: AppColors.indigoStart,
                                    ),
                                    const SizedBox(width: 8),
                                    Flexible(
                                      child: Text(
                                        strings.isBengali
                                            ? 'আগের ইউজার? ইমেইল ও পাসওয়ার্ড দিয়ে লগইন করুন'
                                            : 'Existing user? Sign in with Email & Password',
                                        textAlign: TextAlign.center,
                                        style: TextStyle(
                                          fontSize: AppText.body,
                                          fontWeight: FontWeight.w600,
                                          color: AppColors.indigoStart,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 4),
                                    Icon(
                                      _showEmailSignIn
                                          ? Icons.keyboard_arrow_up_rounded
                                          : Icons.keyboard_arrow_down_rounded,
                                      size: 20,
                                      color: AppColors.indigoStart,
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            if (_showEmailSignIn) ...<Widget>[
                              const SizedBox(height: 12),
                              TextFormField(
                                key: const Key('login_email_field'),
                                controller: _emailController,
                                keyboardType: TextInputType.emailAddress,
                                textInputAction: TextInputAction.next,
                                decoration: InputDecoration(
                                  labelText: strings.emailLabel,
                                  prefixIcon:
                                      const Icon(Icons.mail_outline_rounded),
                                ),
                                validator: (String? value) {
                                  final String v = value?.trim() ?? '';
                                  if (v.isEmpty || !v.contains('@')) {
                                    return strings.isBengali
                                        ? 'সঠিক ইমেইল লিখুন'
                                        : 'Enter a valid email address';
                                  }
                                  return null;
                                },
                              ),
                              const SizedBox(height: 12),
                              TextFormField(
                                key: const Key('login_password_field'),
                                controller: _passwordController,
                                obscureText: _obscurePassword,
                                textInputAction: TextInputAction.done,
                                onFieldSubmitted: (_) => controlsDisabled
                                    ? null
                                    : _handleEmailSubmit(),
                                decoration: InputDecoration(
                                  labelText: strings.passwordLabel,
                                  prefixIcon:
                                      const Icon(Icons.lock_outline_rounded),
                                  suffixIcon: IconButton(
                                    onPressed: () => setState(
                                      () => _obscurePassword =
                                          !_obscurePassword,
                                    ),
                                    icon: Icon(
                                      _obscurePassword
                                          ? Icons.visibility_outlined
                                          : Icons.visibility_off_outlined,
                                    ),
                                  ),
                                ),
                                validator: (String? value) {
                                  if (value == null || value.length < 6) {
                                    return strings.isBengali
                                        ? 'কমপক্ষে ৬ অক্ষরের পাসওয়ার্ড দিন'
                                        : 'Password must be at least 6 characters';
                                  }
                                  return null;
                                },
                              ),
                              const SizedBox(height: 16),
                              OutlinedButton(
                                key: const Key('login_email_submit_button'),
                                onPressed: controlsDisabled
                                    ? null
                                    : _handleEmailSubmit,
                                style: OutlinedButton.styleFrom(
                                  minimumSize: const Size(double.infinity, 50),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(16),
                                  ),
                                  side: BorderSide(
                                    color: AppColors.indigoStart,
                                    width: 1.25,
                                  ),
                                  foregroundColor: AppColors.indigoStart,
                                ),
                                child: Text(
                                  strings.signIn,
                                  style: const TextStyle(
                                    fontSize: AppText.body,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _UnconfiguredBanner extends StatelessWidget {
  const _UnconfiguredBanner({required this.isBengali});

  final bool isBengali;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.transferSoft,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: AppColors.transferBlue.withValues(alpha: 0.35),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Icon(
            Icons.info_outline_rounded,
            color: AppColors.royalBlue,
            size: 20,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              isBengali
                  ? 'ডেভেলপমেন্ট মোড: Supabase সংযোগ সেট করতে বিল্ডে SUPABASE_URL এবং SUPABASE_ANON_KEY (--dart-define) দিন।'
                  : 'Setup notice: Pass SUPABASE_URL and SUPABASE_ANON_KEY via --dart-define to connect your Supabase project.',
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: AppColors.textPrimary,
                    fontSize: AppText.label,
                  ),
            ),
          ),
        ],
      ),
    );
  }
}
