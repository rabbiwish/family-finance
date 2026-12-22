import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/models/accounting_models.dart';
import '../../core/supabase/supabase_client_provider.dart';
import '../../core/theme/app_theme.dart';
import '../onboarding/onboarding_repository.dart';

/// Family-wide budget alert switch (server: `families.budget_alerts_enabled`).
/// Null when it cannot be read (offline, demo build, no family).
final FutureProvider<bool?> budgetAlertsEnabledProvider =
    FutureProvider<bool?>((Ref ref) async {
  final SupabaseClient? client = ref.watch(supabaseClientProvider);
  final ActiveFamilyContext? membership =
      await ref.watch(currentMembershipProvider.future);
  if (client == null || membership == null) {
    return null;
  }
  try {
    final dynamic v = await client.rpc(
      'get_budget_alerts_enabled',
      params: <String, dynamic>{'p_family_id': membership.family.id},
    );
    return v is bool ? v : null;
  } catch (_) {
    return null;
  }
});

/// Settings row: phone alerts when a category reaches 80 % / 100 % of its
/// monthly budget. Everyone sees the state; only the head can change it.
class BudgetAlertsSwitchTile extends ConsumerStatefulWidget {
  const BudgetAlertsSwitchTile({super.key});

  @override
  ConsumerState<BudgetAlertsSwitchTile> createState() =>
      _BudgetAlertsSwitchTileState();
}

class _BudgetAlertsSwitchTileState
    extends ConsumerState<BudgetAlertsSwitchTile> {
  bool _saving = false;

  Future<void> _set(bool value, String familyId, AppStrings s) async {
    final SupabaseClient? client = ref.read(supabaseClientProvider);
    if (client == null) {
      return;
    }
    setState(() => _saving = true);
    try {
      await client.rpc(
        'set_budget_alerts_enabled',
        params: <String, dynamic>{'p_family_id': familyId, 'p_enabled': value},
      );
      ref.invalidate(budgetAlertsEnabledProvider);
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

  @override
  Widget build(BuildContext context) {
    final AppStrings s = AppStrings.of(ref.watch(appLocaleProvider));
    final bool? enabled = ref.watch(budgetAlertsEnabledProvider).value;
    final ActiveFamilyContext? membership =
        ref.watch(currentMembershipProvider).value;
    if (enabled == null || membership == null) {
      return const SizedBox.shrink();
    }
    final bool isHead = membership.member.role == MemberRole.head;
    final bool bn = s.isBengali;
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
                  color: AppColors.expenseRed.withValues(alpha: 0.10),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(
                  Icons.pie_chart_outline_rounded,
                  color: AppColors.expenseRed,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      bn ? 'বাজেট সতর্কবার্তা' : 'Budget alerts',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    Text(
                      bn
                          ? 'কোনো খাতে বাজেটের ৮০% ও ১০০% খরচ হলে পরিবারের ফোনে নোটিফিকেশন'
                          : 'Notify the family when a category reaches 80% and 100% of its budget',
                      style: Theme.of(context).textTheme.labelSmall,
                    ),
                    if (!isHead)
                      Text(
                        bn ? 'শুধু প্রধান বদলাতে পারবেন' : 'Only the head can change this',
                        style: Theme.of(context).textTheme.labelSmall,
                      ),
                  ],
                ),
              ),
              Switch(
                key: const Key('settings_budget_alerts_switch'),
                value: enabled,
                onChanged: !isHead || _saving
                    ? null
                    : (bool v) => _set(v, membership.family.id, s),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
