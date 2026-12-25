import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/supabase/supabase_client_provider.dart';
import '../../core/theme/app_theme.dart';
import '../admin_control/app_control_repository.dart';
import 'push_notification_service.dart';
import 'web_push_bridge.dart';
import 'web_push_support.dart';

const String _homeCardDismissedKey = 'push_home_card_dismissed';

/// Whether the app runs in a browser, and what that browser allows.
final Provider<WebPushSupport> webPushSupportProvider =
    Provider<WebPushSupport>((Ref ref) => webPushSupport());

Future<void> _showSteps(
  BuildContext context,
  bool bn, {
  required String title,
  required List<String> steps,
}) {
  return showDialog<void>(
    context: context,
    builder: (BuildContext ctx) => AlertDialog(
      title: Text(title),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          for (final String step in steps)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Text(step),
            ),
        ],
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(),
          child: Text(bn ? 'বুঝেছি' : 'Got it'),
        ),
      ],
    ),
  );
}

/// Says what to do for a state that a tap in the app cannot fix.
Future<void> _explain(
  BuildContext context,
  bool bn,
  PushState state, {
  required bool isWeb,
}) async {
  switch (state) {
    case PushState.needsHomeScreen:
      await _showSteps(
        context,
        bn,
        title: bn ? 'আগে হোম স্ক্রিনে যোগ করুন' : 'Add to Home Screen first',
        steps: bn
            ? const <String>[
                'iPhone শুধু হোম স্ক্রিন থেকে খোলা অ্যাপে নোটিফিকেশন দেয়।',
                '১. Safari-তে এই পেজে শেয়ার বোতাম চাপুন।',
                '২. "Add to Home Screen" চাপুন।',
                '৩. হোম স্ক্রিনের আইকন থেকে অ্যাপ খুলে আবার চালু করুন।',
              ]
            : const <String>[
                'iPhone only gives notifications to apps opened from the Home Screen.',
                '1. In Safari, tap the Share button on this page.',
                '2. Tap "Add to Home Screen".',
                '3. Open the app from its icon and turn notifications on.',
              ],
      );
    case PushState.blocked:
      await _showSteps(
        context,
        bn,
        title: bn ? 'নোটিফিকেশন বন্ধ করা আছে' : 'Notifications are blocked',
        steps: <String>[
          if (isWeb)
            bn
                ? 'iPhone-এ: Settings → Notifications → Family Finance থেকে চালু করুন।'
                : 'iPhone: Settings → Notifications → Family Finance, then allow.'
          else
            bn
                ? 'ফোনের Settings → Apps → Family Finance → Notifications থেকে চালু করুন।'
                : 'Phone Settings → Apps → Family Finance → Notifications, then allow.',
          if (isWeb)
            bn
                ? 'কম্পিউটারে: ঠিকানার পাশের আইকনে চেপে Notifications "Allow" করুন।'
                : 'Computer: press the icon next to the address and allow Notifications.',
        ],
      );
    case PushState.on:
    case PushState.off:
    case PushState.unsupported:
    case PushState.notSetUp:
    case PushState.failed:
      final String text = switch (state) {
        PushState.on => bn
            ? 'এই ডিভাইসে নোটিফিকেশন চালু হয়েছে।'
            : 'Notifications are on for this device.',
        PushState.off => bn
            ? 'অনুমতি দেওয়া হয়নি, তাই চালু হয়নি।'
            : 'Permission was not given, so they stay off.',
        PushState.unsupported => bn
            ? 'এখানে নোটিফিকেশন চলে না। iPhone-এ iOS 16.4 বা নতুন লাগবে।'
            : 'Not available here. iPhone needs iOS 16.4 or later.',
        PushState.notSetUp => bn
            ? 'সার্ভারে নোটিফিকেশনের চাবি বসানো নেই। অ্যাডমিনকে জানান।'
            : 'The server has no notification key. Tell the admin.',
        _ => bn
            ? 'চালু করা যায়নি। ইন্টারনেট দেখে আবার চেষ্টা করুন।'
            : 'Could not turn them on. Check the internet and try again.',
      };
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(text)));
  }
}

Future<void> _turnOn(BuildContext context, WidgetRef ref, bool bn) async {
  final bool isWeb = ref.read(webPushSupportProvider) != WebPushSupport.notWeb;
  final PushState result = await ref.read(pushStateProvider.notifier).turnOn();
  if (context.mounted) {
    await _explain(context, bn, result, isWeb: isWeb);
  }
}

/// Settings row with the real state of notifications on this device.
class PushSettingsTile extends ConsumerStatefulWidget {
  const PushSettingsTile({super.key});

  @override
  ConsumerState<PushSettingsTile> createState() => _PushSettingsTileState();
}

class _PushSettingsTileState extends ConsumerState<PushSettingsTile> {
  bool _busy = false;

  Future<void> _run(Future<void> Function() action) async {
    setState(() => _busy = true);
    try {
      await action();
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  Future<void> _test(bool bn) async {
    String text;
    try {
      final bool arrived = await ref
          .read(pushNotificationServiceProvider)
          .sendTest(ref.read(appControlRepositoryProvider));
      text = arrived
          ? (bn
              ? 'নোটিফিকেশন এসেছে, সব ঠিক আছে।'
              : 'The notification arrived. All good.')
          : (bn
              ? 'এখনো আসেনি। ফোনের সেটিংসে নোটিফিকেশন বন্ধ কিনা দেখুন।'
              : 'It has not arrived. Check notifications in the phone settings.');
    } catch (e) {
      text = '$e'.contains('TOO_MANY_TESTS')
          ? (bn
              ? 'অনেকবার পরীক্ষা হয়েছে। এক ঘণ্টা পর আবার করুন।'
              : 'Too many tests. Try again in an hour.')
          : (bn
              ? 'পাঠানো যায়নি। ইন্টারনেট দেখে আবার চেষ্টা করুন।'
              : 'Could not send it. Check the internet and try again.');
    }
    if (mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(text)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final bool bn = ref.watch(appLocaleProvider) == AppLocale.bn;
    final bool isWeb =
        ref.watch(webPushSupportProvider) != WebPushSupport.notWeb;
    final PushState? state = ref.watch(pushStateProvider).value;
    final String subtitle = switch (state) {
      null => bn ? 'দেখা হচ্ছে…' : 'Checking…',
      PushState.on => bn ? 'এই ডিভাইসে চালু আছে' : 'On for this device',
      PushState.off =>
        bn ? 'বন্ধ আছে, চালু করতে চাপুন' : 'Off. Tap to turn on',
      PushState.blocked => isWeb
          ? (bn ? 'ব্রাউজারের সেটিংসে বন্ধ' : 'Blocked in browser settings')
          : (bn ? 'ফোনের সেটিংসে বন্ধ' : 'Blocked in phone settings'),
      PushState.needsHomeScreen => bn
          ? 'আগে হোম স্ক্রিনে যোগ করতে হবে'
          : 'Add the app to the Home Screen first',
      PushState.unsupported =>
        bn ? 'এই ব্রাউজারে চলে না' : 'Not available in this browser',
      PushState.notSetUp =>
        bn ? 'সার্ভারে এখনো বসানো হয়নি' : 'Not set up on the server yet',
      PushState.failed =>
        bn ? 'চালু হয়নি, আবার চাপুন' : 'Not on. Tap to try again',
    };
    final bool on = state == PushState.on;
    return Material(
      type: MaterialType.transparency,
      child: ListTile(
        key: const Key('settings_push_notifications_tile'),
        enabled: !_busy,
        leading: Icon(
          on
              ? Icons.notifications_active_outlined
              : Icons.notifications_off_outlined,
          color: on ? AppColors.indigoStart : AppColors.textSecondary,
        ),
        title: Text(bn ? 'নোটিফিকেশন' : 'Notifications'),
        subtitle: Text(subtitle),
        trailing: _busy
            ? const SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : on
                ? TextButton(
                    key: const Key('settings_push_test_button'),
                    onPressed: () => _run(() => _test(bn)),
                    child: Text(bn ? 'পরীক্ষা করুন' : 'Test'),
                  )
                : Icon(
                    Icons.chevron_right_rounded,
                    color: AppColors.textSecondary,
                  ),
        onTap: on || state == null
            ? null
            : () => unawaited(_run(() => _turnOn(context, ref, bn))),
      ),
    );
  }
}

/// Invites people who use the app in a browser to turn notifications on.
/// iPhone only allows asking after a tap, so the app cannot ask by itself.
class PushHomeCard extends ConsumerStatefulWidget {
  const PushHomeCard({super.key});

  @override
  ConsumerState<PushHomeCard> createState() => _PushHomeCardState();
}

class _PushHomeCardState extends ConsumerState<PushHomeCard> {
  late bool _dismissed =
      ref.read(localCacheServiceProvider).readJson(_homeCardDismissedKey) !=
          null;

  void _dismiss() {
    setState(() => _dismissed = true);
    unawaited(
      ref
          .read(localCacheServiceProvider)
          .saveJson(_homeCardDismissedKey, <String, dynamic>{'dismissed': true}),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (ref.watch(webPushSupportProvider) == WebPushSupport.notWeb ||
        _dismissed) {
      return const SizedBox.shrink();
    }
    final AsyncValue<PushState> push = ref.watch(pushStateProvider);
    final bool ready = ref.watch(appControlStateProvider).hasValue;
    if (!ready ||
        push.isLoading ||
        (push.value != PushState.off &&
            push.value != PushState.needsHomeScreen)) {
      return const SizedBox.shrink();
    }
    final bool bn = ref.watch(appLocaleProvider) == AppLocale.bn;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Card(
        key: const Key('push_home_card'),
        margin: EdgeInsets.zero,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                bn ? 'নোটিফিকেশন চালু করবেন?' : 'Turn on notifications?',
                style: TextStyle(
                  fontSize: AppText.title,
                  fontWeight: FontWeight.w700,
                  color: AppColors.textPrimary,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                bn
                    ? 'বিলের তারিখ, বাজেট শেষ হওয়া আর মাসের হিসাবের খবর পাবেন।'
                    : 'Get bill dates, budget alerts and the monthly summary.',
                style: TextStyle(
                  fontSize: AppText.label,
                  color: AppColors.textSecondary,
                ),
              ),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: <Widget>[
                  TextButton(
                    key: const Key('push_home_card_dismiss'),
                    onPressed: _dismiss,
                    child: Text(bn ? 'এখন না' : 'Not now'),
                  ),
                  TextButton(
                    key: const Key('push_home_card_turn_on'),
                    onPressed: () => unawaited(_turnOn(context, ref, bn)),
                    child: Text(bn ? 'চালু করুন' : 'Turn on'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
