import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/supabase/supabase_client_provider.dart';
import '../../core/theme/app_theme.dart';
import '../onboarding/onboarding_repository.dart';
import 'auth_repository.dart';

/// Shown while a signed-in user's family is not known yet. The login form is
/// only for people who are signed out.
class StartScreen extends ConsumerWidget {
  const StartScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bool bn = ref.watch(appLocaleProvider) == AppLocale.bn;
    final bool failed = ref.watch(currentMembershipProvider).hasError;
    return Scaffold(
      key: const Key('start_screen'),
      body: Container(
        decoration: AppTheme.canvasBackgroundDecoration,
        alignment: Alignment.center,
        padding: const EdgeInsets.all(24),
        child: failed
            ? Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Icon(
                    Icons.cloud_off_rounded,
                    size: 40,
                    color: AppColors.textSecondary,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    bn
                        ? 'সার্ভারে পৌঁছানো যাচ্ছে না। আপনার লগইন ঠিক আছে, নেট এলে অ্যাপ খুলে যাবে।'
                        : 'The server cannot be reached. You are still signed in; the app opens once the connection is back.',
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 16),
                  FilledButton(
                    key: const Key('start_retry'),
                    onPressed: () => ref.invalidate(currentMembershipProvider),
                    child: Text(bn ? 'আবার চেষ্টা করুন' : 'Try again'),
                  ),
                  TextButton(
                    onPressed: () => ref.read(authRepositoryProvider).signOut(),
                    child: Text(bn ? 'লগআউট' : 'Sign out'),
                  ),
                ],
              )
            : const CircularProgressIndicator(),
      ),
    );
  }
}
