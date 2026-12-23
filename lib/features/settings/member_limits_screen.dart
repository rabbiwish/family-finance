import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/models/accounting_models.dart';
import '../../core/money/paisa_formatter.dart';
import '../../core/supabase/supabase_client_provider.dart';
import '../../core/theme/app_theme.dart';
import '../dashboard/dashboard_provider.dart';
import '../onboarding/onboarding_repository.dart';

/// One member's spending this month against their optional monthly limit
/// (PLAN #17, `get_member_spending`).
@immutable
class MemberSpending {
  const MemberSpending({
    required this.memberId,
    required this.name,
    required this.isHead,
    required this.spentPaisa,
    this.limitPaisa,
  });

  factory MemberSpending.fromJson(Map<String, dynamic> j) => MemberSpending(
        memberId: j['member_id'] as String,
        name: (j['display_name'] as String?) ?? '',
        isHead: j['role'] == 'HEAD',
        spentPaisa: (j['spent_paisa'] as num?)?.toInt() ?? 0,
        limitPaisa: (j['limit_paisa'] as num?)?.toInt(),
      );

  final String memberId;
  final String name;
  final bool isHead;
  final int spentPaisa;
  final int? limitPaisa;

  /// Share of the limit used (0 when there is no limit).
  double get ratio =>
      (limitPaisa == null || limitPaisa! <= 0) ? 0 : spentPaisa / limitPaisa!;
}

String currentYearMonth([DateTime? now]) {
  final DateTime d = now ?? DateTime.now();
  return '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}';
}

/// Red at 100 %, amber from 80 %, otherwise green.
Color memberLimitColor(double ratio) => ratio >= 1
    ? AppColors.expenseRed
    : ratio >= 0.8
        ? AppColors.warningText
        : AppColors.incomeGreen;

/// Head: every active member. Member: only themself. Null offline / demo.
final FutureProvider<List<MemberSpending>?> memberSpendingProvider =
    FutureProvider<List<MemberSpending>?>((Ref ref) async {
  final SupabaseClient? client = ref.watch(supabaseClientProvider);
  final ActiveFamilyContext? membership =
      await ref.watch(currentMembershipProvider.future);
  if (client == null || membership == null) {
    return null;
  }
  // Refresh together with the dashboard (every posted entry invalidates it).
  ref.watch(dashboardSummaryProvider(currentYearMonth()));
  try {
    final dynamic v = await client.rpc(
      'get_member_spending',
      params: <String, dynamic>{
        'p_family_id': membership.family.id,
        'p_year_month': currentYearMonth(),
      },
    );
    if (v is! List) {
      return null;
    }
    return v
        .whereType<Map<dynamic, dynamic>>()
        .map((Map<dynamic, dynamic> m) =>
            MemberSpending.fromJson(Map<String, dynamic>.from(m)))
        .toList(growable: false);
  } catch (_) {
    return null;
  }
});

class _LimitBar extends StatelessWidget {
  const _LimitBar({
    required this.row,
    required this.money,
    required this.bn,
    this.title,
  });

  final MemberSpending row;
  final String Function(int) money;
  final bool bn;
  final String? title;

  @override
  Widget build(BuildContext context) {
    final TextTheme t = Theme.of(context).textTheme;
    final bool hasLimit = row.limitPaisa != null;
    final Color c = memberLimitColor(row.ratio);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Row(
          children: <Widget>[
            Expanded(
              child: Text(
                title ?? row.name,
                style: t.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            Text(
              hasLimit
                  ? '${money(row.spentPaisa)} / ${money(row.limitPaisa!)}'
                  : money(row.spentPaisa),
              style: t.labelLarge?.copyWith(
                fontWeight: FontWeight.w700,
                color: hasLimit ? c : null,
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        if (hasLimit)
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: LinearProgressIndicator(
              value: row.ratio.clamp(0, 1).toDouble(),
              minHeight: 8,
              color: row.ratio >= 1
                  ? AppColors.expenseBright
                  : row.ratio >= 0.8
                  ? AppColors.warningBright
                  : AppColors.incomeBright,
              backgroundColor: c.withValues(alpha: 0.15),
            ),
          )
        else
          Text(
            bn ? 'সীমা ঠিক করা নেই' : 'No limit set',
            style: t.labelSmall,
          ),
      ],
    );
  }
}

/// Home card with the signed-in member's own bar; hidden when no limit.
class MemberLimitHomeCard extends ConsumerWidget {
  const MemberLimitHomeCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final List<MemberSpending>? rows = ref.watch(memberSpendingProvider).value;
    final ActiveFamilyContext? membership =
        ref.watch(currentMembershipProvider).value;
    if (rows == null || membership == null) {
      return const SizedBox.shrink();
    }
    final MemberSpending? me = rows
        .where((MemberSpending r) => r.memberId == membership.member.id)
        .firstOrNull;
    if (me == null || me.limitPaisa == null) {
      return const SizedBox.shrink();
    }
    final AppLocale locale = ref.watch(appLocaleProvider);
    final bool bn = locale == AppLocale.bn;
    final bool hide = ref.watch(privacyHideBalancesProvider);
    String money(int p) => PaisaFormatter.format(
          p,
          symbol: membership.family.currencySymbol,
          locale: locale,
          hideAmount: hide,
        );
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Card(
        key: const Key('member_limit_home_card'),
        margin: EdgeInsets.zero,
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: () => context.push('/member-limits'),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: _LimitBar(
              row: me,
              money: money,
              bn: bn,
              title: bn ? 'এই মাসে আপনার খরচ' : 'Your spending this month',
            ),
          ),
        ),
      ),
    );
  }
}

/// Settings row that opens the limits screen.
class MemberLimitsSettingsTile extends ConsumerWidget {
  const MemberLimitsSettingsTile({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bool bn = ref.watch(appLocaleProvider) == AppLocale.bn;
    final bool isHead =
        ref.watch(currentMembershipProvider).value?.member.role ==
            MemberRole.head;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        const Divider(height: 1),
        Material(
          type: MaterialType.transparency,
          child: ListTile(
          key: const Key('settings_member_limits_tile'),
          leading: const Icon(Icons.person_pin_outlined,
              color: AppColors.expenseRed),
          title: Text(bn ? 'সদস্যদের খরচের সীমা' : 'Member spending limits'),
          subtitle: Text(
            isHead
                ? (bn
                    ? 'প্রতিজনের মাসিক সীমা ঠিক করুন; ৮০% ও ১০০%-এ সতর্কবার্তা'
                    : 'Set a monthly limit per member; alerts at 80% and 100%')
                : (bn
                    ? 'এই মাসে আপনার খরচ ও সীমা'
                    : 'Your spending and limit this month'),
          ),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: () => context.push('/member-limits'),
          ),
        ),
      ],
    );
  }
}

class MemberLimitsScreen extends ConsumerStatefulWidget {
  const MemberLimitsScreen({super.key});

  @override
  ConsumerState<MemberLimitsScreen> createState() => _MemberLimitsScreenState();
}

class _MemberLimitsScreenState extends ConsumerState<MemberLimitsScreen> {
  bool _saving = false;

  Future<void> _edit(MemberSpending row, bool bn, String symbol) async {
    final TextEditingController ctrl = TextEditingController(
      text: row.limitPaisa == null ? '' : (row.limitPaisa! ~/ 100).toString(),
    );
    final int? taka = await showDialog<int>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        title: Text(bn ? '${row.name}-এর মাসিক সীমা' : 'Monthly limit for ${row.name}'),
        content: TextField(
          key: const Key('member_limit_input'),
          controller: ctrl,
          autofocus: true,
          keyboardType: TextInputType.number,
          inputFormatters: <TextInputFormatter>[
            FilteringTextInputFormatter.digitsOnly,
          ],
          decoration: InputDecoration(
            prefixText: symbol,
            helperText: bn ? 'খালি রাখলে সীমা থাকবে না' : 'Leave empty for no limit',
          ),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(bn ? 'বাতিল' : 'Cancel'),
          ),
          FilledButton(
            key: const Key('member_limit_save'),
            onPressed: () =>
                Navigator.pop(ctx, int.tryParse(ctrl.text.trim()) ?? 0),
            child: Text(bn ? 'সেভ' : 'Save'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (taka == null || !mounted) {
      return;
    }
    final SupabaseClient? client = ref.read(supabaseClientProvider);
    if (client == null) {
      return;
    }
    setState(() => _saving = true);
    try {
      await client.rpc(
        'set_member_monthly_limit',
        params: <String, dynamic>{
          'p_member_id': row.memberId,
          'p_limit_paisa': taka * 100,
        },
      );
      ref.invalidate(memberSpendingProvider);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(bn ? 'সেভ হয়নি: $e' : 'Could not save: $e')),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _saving = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final AppLocale locale = ref.watch(appLocaleProvider);
    final bool bn = locale == AppLocale.bn;
    final ActiveFamilyContext? membership =
        ref.watch(currentMembershipProvider).value;
    final AsyncValue<List<MemberSpending>?> async =
        ref.watch(memberSpendingProvider);
    final bool hide = ref.watch(privacyHideBalancesProvider);
    final String symbol = membership?.family.currencySymbol ?? '৳';
    final bool isHead = membership?.member.role == MemberRole.head;
    String money(int p) => PaisaFormatter.format(
          p,
          symbol: symbol,
          locale: locale,
          hideAmount: hide,
        );
    return Scaffold(
      appBar: AppBar(
        title: Text(bn ? 'সদস্যদের খরচের সীমা' : 'Member spending limits'),
        bottom: _saving
            ? const PreferredSize(
                preferredSize: Size.fromHeight(2),
                child: LinearProgressIndicator(minHeight: 2),
              )
            : null,
      ),
      body: async.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (_, _) => const SizedBox.shrink(),
        data: (List<MemberSpending>? rows) {
          if (rows == null) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  bn
                      ? 'ইন্টারনেট সংযোগ লাগবে'
                      : 'Needs an internet connection',
                  textAlign: TextAlign.center,
                ),
              ),
            );
          }
          return ListView(
            padding: const EdgeInsets.all(16),
            children: <Widget>[
              Text(
                isHead
                    ? (bn
                        ? 'এই মাসে প্রতিজন সদস্যের নামে লেখা খরচ। নাম চাপলে সীমা বদলান। সীমার ৮০% ও ১০০%-এ সদস্য আর আপনার ফোনে নোটিফিকেশন যাবে।'
                        : 'Expenses recorded for each member this month. Tap a member to change their limit. At 80% and 100% the member and you get a notification.')
                    : (bn
                        ? 'প্রধান আপনার জন্য মাসিক সীমা ঠিক করতে পারেন।'
                        : 'The family head can set a monthly limit for you.'),
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
              for (final MemberSpending r in rows)
                Card(
                  key: Key('member_limit_row_${r.memberId}'),
                  margin: const EdgeInsets.only(bottom: 10),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(16),
                    onTap: isHead && !_saving
                        ? () => _edit(r, bn, symbol)
                        : null,
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: _LimitBar(row: r, money: money, bn: bn),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}
