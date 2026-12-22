import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/models/accounting_models.dart';
import '../../core/supabase/supabase_client_provider.dart';
import '../../core/theme/app_theme.dart';
import '../onboarding/onboarding_repository.dart';

/// Family notification switches kept on the server (`families` columns):
/// budget alerts at 80 %/100 % and the monthly summary on the 1st.
@immutable
class FamilyNotificationSettings {
  const FamilyNotificationSettings({
    required this.budgetAlerts,
    required this.monthlySummary,
  });

  final bool budgetAlerts;
  final bool monthlySummary;
}

/// Null when it cannot be read (offline, demo build, no family).
final FutureProvider<FamilyNotificationSettings?>
    familyNotificationSettingsProvider =
    FutureProvider<FamilyNotificationSettings?>((Ref ref) async {
  final SupabaseClient? client = ref.watch(supabaseClientProvider);
  final ActiveFamilyContext? membership =
      await ref.watch(currentMembershipProvider.future);
  if (client == null || membership == null) {
    return null;
  }
  try {
    final dynamic v = await client.rpc(
      'get_family_notification_settings',
      params: <String, dynamic>{'p_family_id': membership.family.id},
    );
    if (v is! Map) {
      return null;
    }
    return FamilyNotificationSettings(
      budgetAlerts: (v['budget_alerts_enabled'] as bool?) ?? true,
      monthlySummary: (v['monthly_summary_enabled'] as bool?) ?? true,
    );
  } catch (_) {
    return null;
  }
});

/// Settings rows for the two family notifications. Everyone sees the state;
/// only the head can change it.
class BudgetAlertsSwitchTile extends ConsumerStatefulWidget {
  const BudgetAlertsSwitchTile({super.key});

  @override
  ConsumerState<BudgetAlertsSwitchTile> createState() =>
      _BudgetAlertsSwitchTileState();
}

class _BudgetAlertsSwitchTileState
    extends ConsumerState<BudgetAlertsSwitchTile> {
  bool _saving = false;

  Future<void> _set(String rpc, bool value, String familyId, AppStrings s) async {
    final SupabaseClient? client = ref.read(supabaseClientProvider);
    if (client == null) {
      return;
    }
    setState(() => _saving = true);
    try {
      await client.rpc(
        rpc,
        params: <String, dynamic>{'p_family_id': familyId, 'p_enabled': value},
      );
      ref.invalidate(familyNotificationSettingsProvider);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(s.genericError)));
      }
    } finally {
      if (mounted) {
        setState(() => _saving = false);
      }
    }
  }

  Widget _row({
    required BuildContext context,
    required Key switchKey,
    required IconData icon,
    required Color color,
    required String title,
    required String subtitle,
    required bool value,
    required ValueChanged<bool>? onChanged,
    String? note,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Row(
        children: <Widget>[
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.10),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(icon, color: color),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(title, style: Theme.of(context).textTheme.titleMedium),
                Text(subtitle, style: Theme.of(context).textTheme.labelSmall),
                if (note != null)
                  Text(note, style: Theme.of(context).textTheme.labelSmall),
              ],
            ),
          ),
          Switch(key: switchKey, value: value, onChanged: onChanged),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final AppStrings s = AppStrings.of(ref.watch(appLocaleProvider));
    final FamilyNotificationSettings? st =
        ref.watch(familyNotificationSettingsProvider).value;
    final ActiveFamilyContext? membership =
        ref.watch(currentMembershipProvider).value;
    if (st == null || membership == null) {
      return const SizedBox.shrink();
    }
    final bool isHead = membership.member.role == MemberRole.head;
    final bool bn = s.isBengali;
    final String? note = isHead
        ? null
        : (bn ? 'শুধু প্রধান বদলাতে পারবেন' : 'Only the head can change this');
    final String familyId = membership.family.id;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        const Divider(height: 1),
        _row(
          context: context,
          switchKey: const Key('settings_budget_alerts_switch'),
          icon: Icons.pie_chart_outline_rounded,
          color: AppColors.expenseRed,
          title: bn ? 'বাজেট সতর্কবার্তা' : 'Budget alerts',
          subtitle: bn
              ? 'কোনো খাতে বাজেটের ৮০% ও ১০০% খরচ হলে পরিবারের ফোনে নোটিফিকেশন'
              : 'Notify the family when a category reaches 80% and 100% of its budget',
          note: note,
          value: st.budgetAlerts,
          onChanged: !isHead || _saving
              ? null
              : (bool v) => _set('set_budget_alerts_enabled', v, familyId, s),
        ),
        const Divider(height: 1),
        _row(
          context: context,
          switchKey: const Key('settings_monthly_summary_switch'),
          icon: Icons.summarize_outlined,
          color: AppColors.indigoStart,
          title: bn ? 'মাসিক সারাংশ' : 'Monthly summary',
          subtitle: bn
              ? 'প্রতি মাসের ১ তারিখ সকালে আগের মাসের আয়-খরচের সারাংশ'
              : 'Last month\'s income and spending on the 1st of every month',
          note: note,
          value: st.monthlySummary,
          onChanged: !isHead || _saving
              ? null
              : (bool v) => _set('set_monthly_summary_enabled', v, familyId, s),
        ),
      ],
    );
  }
}
