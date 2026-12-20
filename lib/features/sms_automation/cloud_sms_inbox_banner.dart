import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/money/paisa_formatter.dart';
import '../../core/supabase/supabase_client_provider.dart';
import '../../core/theme/app_theme.dart';
import '../dashboard/widgets/home_sections.dart';
import 'iphone_shortcut_screen.dart';
import 'sms_automation_models.dart';
import 'sms_automation_repository.dart';

/// Compact Home Dashboard banner displayed whenever pending cloud SMS entries
/// (captured from iPhone Apple Shortcuts) are waiting for 1-tap approval.
class CloudSmsInboxBanner extends ConsumerWidget {
  const CloudSmsInboxBanner({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final List<PendingSmsEntry> pending =
        ref.watch(pendingCloudSmsProvider).value ?? const <PendingSmsEntry>[];
    if (pending.isEmpty) {
      return const SizedBox.shrink();
    }

    final AppLocale locale = ref.watch(appLocaleProvider);
    final bool bn = locale == AppLocale.bn;
    final String countStr =
        PaisaFormatter.toLocalizedDigits(pending.length.toString(), locale);

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: InkWell(
        key: const Key('cloud_sms_inbox_banner'),
        borderRadius: BorderRadius.circular(16),
        onTap: () => openAppRoute(
          context,
          '/iphone-shortcut',
          (_) => const IphoneShortcutScreen(),
        ),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            color: const Color(0xFFECFDF5),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: const Color(0xFF6EE7B7)),
          ),
          child: Row(
            children: <Widget>[
              const Text('📲', style: TextStyle(fontSize: 20)),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      bn
                          ? '$countStrটি নতুন iPhone ব্যাংক/বিকাশ SMS'
                          : '$countStr new iPhone Bank/bKash SMS',
                      style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w800,
                        color: AppColors.indigoStart,
                      ),
                    ),
                    Text(
                      bn
                          ? 'ট্যাপ করে ১ ক্লিকে লেজারে যোগ করুন'
                          : 'Tap to review & add to ledger in 1 tap',
                      style: const TextStyle(
                        fontSize: 11.5,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: AppColors.indigoStart,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  bn ? 'রিভিউ ›' : 'Review ›',
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                    color: Colors.white,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
