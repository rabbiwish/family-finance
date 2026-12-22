import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/supabase/supabase_client_provider.dart';
import '../../core/theme/app_theme.dart';
import 'app_lock.dart';

final FutureProvider<bool> biometricAvailableProvider = FutureProvider<bool>(
  (Ref ref) => ref.watch(biometricAuthProvider).isAvailable(),
);

/// Asks for a new 4–6 digit PIN twice. Returns it, or null when cancelled.
Future<String?> showSetPinDialog(BuildContext context, AppStrings s) async {
  final bool bn = s.isBengali;
  final TextEditingController first = TextEditingController();
  final TextEditingController second = TextEditingController();
  String? error;
  final String? pin = await showDialog<String>(
    context: context,
    builder: (BuildContext ctx) => StatefulBuilder(
      builder: (BuildContext ctx, void Function(void Function()) setLocal) {
        InputDecoration deco(String label) => InputDecoration(
              labelText: label,
              counterText: '',
            );
        return AlertDialog(
          title: Text(bn ? 'নতুন PIN দিন' : 'Set a PIN'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              TextField(
                key: const Key('app_lock_pin_1'),
                controller: first,
                autofocus: true,
                obscureText: true,
                maxLength: 6,
                keyboardType: TextInputType.number,
                inputFormatters: <TextInputFormatter>[
                  FilteringTextInputFormatter.digitsOnly,
                ],
                decoration: deco(bn ? '৪–৬ সংখ্যার PIN' : '4–6 digit PIN'),
              ),
              TextField(
                key: const Key('app_lock_pin_2'),
                controller: second,
                obscureText: true,
                maxLength: 6,
                keyboardType: TextInputType.number,
                inputFormatters: <TextInputFormatter>[
                  FilteringTextInputFormatter.digitsOnly,
                ],
                decoration: deco(bn ? 'আবার একই PIN' : 'Same PIN again'),
              ),
              if (error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    error!,
                    style: const TextStyle(color: AppColors.expenseRed),
                  ),
                ),
            ],
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: Text(s.cancel),
            ),
            FilledButton(
              key: const Key('app_lock_pin_save'),
              onPressed: () {
                final String a = first.text.trim();
                if (a.length < 4) {
                  setLocal(() => error = bn
                      ? 'PIN কমপক্ষে ৪ সংখ্যার হতে হবে'
                      : 'PIN must have at least 4 digits');
                  return;
                }
                if (a != second.text.trim()) {
                  setLocal(() => error =
                      bn ? 'দুইবারের PIN মেলেনি' : 'The PINs do not match');
                  return;
                }
                Navigator.of(ctx).pop(a);
              },
              child: Text(s.save),
            ),
          ],
        );
      },
    ),
  );
  first.dispose();
  second.dispose();
  return pin;
}

/// Settings: app lock on/off, fingerprint on/off, change PIN.
class AppLockSettingsTile extends ConsumerWidget {
  const AppLockSettingsTile({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AppStrings s = AppStrings.of(ref.watch(appLocaleProvider));
    final bool bn = s.isBengali;
    final AppLockConfig c = ref.watch(appLockConfigProvider);
    final bool bioAvailable =
        !kIsWeb && (ref.watch(biometricAvailableProvider).value ?? false);

    Future<void> toggle(bool on) async {
      final AppLockConfigNotifier n = ref.read(appLockConfigProvider.notifier);
      if (!on) {
        await n.disable();
        ref.read(appLockedProvider.notifier).unlock();
        return;
      }
      final String? pin = await showSetPinDialog(context, s);
      if (pin == null) {
        return;
      }
      await n.enableWithPin(pin, biometric: bioAvailable);
      ref.read(appLockedProvider.notifier).unlock();
    }

    Future<void> changePin() async {
      final String? pin = await showSetPinDialog(context, s);
      if (pin != null) {
        await ref
            .read(appLockConfigProvider.notifier)
            .enableWithPin(pin, biometric: c.biometric);
      }
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        const Divider(height: 1),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: Row(
            children: <Widget>[
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: AppColors.indigoStart.withValues(alpha: 0.10),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(
                  Icons.lock_outline_rounded,
                  color: AppColors.indigoStart,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      bn ? 'অ্যাপ লক' : 'App lock',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    Text(
                      bn
                          ? 'খোলার সময় ও ১ মিনিট পর ফিরে এলে PIN / আঙুলের ছাপ চাইবে (শুধু এই ফোনে)'
                          : 'Ask for PIN / fingerprint on open and after 1 minute away (this device only)',
                      style: Theme.of(context).textTheme.labelSmall,
                    ),
                  ],
                ),
              ),
              Switch(
                key: const Key('settings_app_lock_switch'),
                value: c.enabled,
                onChanged: toggle,
              ),
            ],
          ),
        ),
        if (c.enabled) ...<Widget>[
          if (bioAvailable)
            SwitchListTile(
              key: const Key('settings_app_lock_biometric_switch'),
              contentPadding: const EdgeInsets.only(left: 68, right: 16),
              title: Text(bn ? 'আঙুলের ছাপ / ফেস দিয়ে খুলুন' : 'Unlock with fingerprint / face'),
              value: c.biometric,
              onChanged: (bool v) =>
                  ref.read(appLockConfigProvider.notifier).setBiometric(v),
            ),
          ListTile(
            key: const Key('settings_app_lock_change_pin'),
            contentPadding: const EdgeInsets.only(left: 68, right: 16),
            title: Text(bn ? 'PIN বদলান' : 'Change PIN'),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: changePin,
          ),
        ],
      ],
    );
  }
}
