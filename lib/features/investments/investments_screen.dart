import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/models/accounting_models.dart';
import '../../core/money/paisa_formatter.dart';
import '../../core/supabase/supabase_client_provider.dart';
import '../../core/theme/app_theme.dart';
import '../dashboard/dashboard_provider.dart';
import '../onboarding/onboarding_repository.dart';
import '../transactions/transactions_repository.dart';
import 'investment_models.dart';
import 'investment_repository.dart';
import 'investment_sheets.dart';

/// First unrecorded payment that is still relevant (not long past).
ScheduleItem? nextDueItem(List<ScheduleItem> items, DateTime today) {
  final DateTime cutoff = today.subtract(const Duration(days: 60));
  for (final ScheduleItem item in items) {
    if (!item.isPaid && !item.dueDate.isBefore(cutoff)) {
      return item;
    }
  }
  return null;
}

/// Overview of all family investments with roll-up numbers.
class InvestmentsScreen extends ConsumerWidget {
  const InvestmentsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AppLocale locale = ref.watch(appLocaleProvider);
    final AppStrings s = AppStrings.of(locale);
    final bool hide = ref.watch(privacyHideBalancesProvider);
    final ActiveFamilyContext? membership =
        ref.watch(currentMembershipProvider).value;
    final bool isHead = membership?.member.role == MemberRole.head;
    final String symbol = membership?.family.currencySymbol ?? r'$';
    final AsyncValue<InvestmentsData> async = ref.watch(investmentsProvider);
    final Map<String, int> balances = <String, int>{
      for (final FamilyAccount a
          in ref.watch(familyLedgerMetadataProvider).value?.accounts ??
              const <FamilyAccount>[])
        a.id: a.balancePaisa,
    };

    return Scaffold(
      appBar: AppBar(title: Text(tr(s, 'বিনিয়োগ', 'Investments'))),
      body: Container(
        decoration: AppTheme.canvasBackgroundDecoration,
        child: SafeArea(
          child: RefreshIndicator(
            color: AppColors.indigoStart,
            onRefresh: () async {
              ref.invalidate(familyLedgerMetadataProvider);
              ref.invalidate(investmentsProvider);
              await ref.read(investmentsProvider.future);
            },
            child: SingleChildScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 36),
              child: async.when(
                loading: () => const Padding(
                  padding: EdgeInsets.all(40),
                  child: Center(child: CircularProgressIndicator()),
                ),
                error: (Object e, StackTrace _) => Column(
                  children: <Widget>[
                    const SizedBox(height: 40),
                    Text(s.genericError),
                    const SizedBox(height: 12),
                    FilledButton(
                      onPressed: () => ref.invalidate(investmentsProvider),
                      child: Text(s.retry),
                    ),
                  ],
                ),
                data: (InvestmentsData data) => _Body(
                  data: data,
                  balances: balances,
                  isHead: isHead,
                  symbol: symbol,
                  hide: hide,
                  s: s,
                  locale: locale,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Body extends StatelessWidget {
  const _Body({
    required this.data,
    required this.balances,
    required this.isHead,
    required this.symbol,
    required this.hide,
    required this.s,
    required this.locale,
  });

  final InvestmentsData data;
  final Map<String, int> balances;
  final bool isHead;
  final String symbol;
  final bool hide;
  final AppStrings s;
  final AppLocale locale;

  String _money(int paisa) => PaisaFormatter.format(
        paisa,
        symbol: symbol,
        locale: locale,
        hideAmount: hide,
      );

  @override
  Widget build(BuildContext context) {
    final DateTime now = DateTime.now();
    final DateTime today = DateTime(now.year, now.month, now.day);
    final InvestmentSummary sum = summarizeInvestments(data, balances, today);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Container(
          padding: const EdgeInsets.all(18),
          decoration: AppTheme.elevatedCardDecoration(radius: 22),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                tr(s, 'মোট বিনিয়োগ (চলমান)', 'Total invested (active)'),
                style: Theme.of(context).textTheme.labelLarge,
              ),
              const SizedBox(height: 4),
              Text(
                _money(sum.investedPaisa),
                key: const Key('investments_total_text'),
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              const SizedBox(height: 14),
              Row(
                children: <Widget>[
                  Expanded(
                    child: _Stat(
                      label: tr(s, 'মাসে নিট আয় (প্রত্যাশিত)', 'Expected net / month'),
                      value: _money(sum.expectedMonthlyNetPaisa),
                    ),
                  ),
                  Expanded(
                    child: _Stat(
                      label: tr(s, 'এ বছর মুনাফা', 'Profit this year'),
                      value: _money(sum.interestThisYearPaisa),
                    ),
                  ),
                  Expanded(
                    child: _Stat(
                      label: tr(s, 'এ বছর TDS', 'TDS this year'),
                      value: _money(sum.tdsThisYearPaisa),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        if (isHead) ...<Widget>[
          const SizedBox(height: 14),
          FilledButton.icon(
            key: const Key('add_investment_button'),
            onPressed: () => showInvestmentFormSheet(context),
            icon: const Icon(Icons.add_rounded),
            style: FilledButton.styleFrom(
              minimumSize: const Size(double.infinity, 48),
            ),
            label: Text(tr(s, 'নতুন বিনিয়োগ যোগ করুন', 'Add investment')),
          ),
        ],
        const SizedBox(height: 14),
        if (data.investments.isEmpty)
          Container(
            padding: const EdgeInsets.all(22),
            decoration: AppTheme.elevatedCardDecoration(radius: 22),
            child: Text(
              tr(
                s,
                'এখনও কোনো বিনিয়োগ নেই। FDR, সঞ্চয়পত্র বা DPS যোগ করুন।',
                'No investments yet. Add an FDR, savings certificate or DPS.',
              ),
              textAlign: TextAlign.center,
            ),
          ),
        for (final Investment inv in data.investments) ...<Widget>[
          _InvestmentCard(
            investment: inv,
            balance: balances[inv.accountId] ?? 0,
            payments: data.paymentsFor(inv.id),
            today: today,
            money: _money,
            s: s,
            locale: locale,
          ),
          const SizedBox(height: 12),
        ],
      ],
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          label,
          style: Theme.of(context).textTheme.bodySmall,
          maxLines: 2,
        ),
        const SizedBox(height: 2),
        Text(
          value,
          style: Theme.of(context)
              .textTheme
              .titleSmall
              ?.copyWith(fontWeight: FontWeight.w700),
        ),
      ],
    );
  }
}

class _InvestmentCard extends StatelessWidget {
  const _InvestmentCard({
    required this.investment,
    required this.balance,
    required this.payments,
    required this.today,
    required this.money,
    required this.s,
    required this.locale,
  });

  final Investment investment;
  final int balance;
  final List<InvestmentPayment> payments;
  final DateTime today;
  final String Function(int) money;
  final AppStrings s;
  final AppLocale locale;

  @override
  Widget build(BuildContext context) {
    final List<ScheduleItem> items = buildSchedule(
      investment,
      payments,
      accountBalancePaisa: balance,
      today: today,
    );
    final ScheduleItem? next = investment.status == InvestmentStatus.active
        ? nextDueItem(items, today)
        : null;

    return InkWell(
      key: Key('investment_card_${investment.id}'),
      borderRadius: BorderRadius.circular(22),
      onTap: () => context.push('/investments/${investment.id}'),
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: AppTheme.elevatedCardDecoration(radius: 22),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    investment.name,
                    style: Theme.of(context).textTheme.titleMedium,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                Chip(
                  label: Text(statusLabel(investment.status, s)),
                  visualDensity: VisualDensity.compact,
                ),
              ],
            ),
            Text(
              '${kindLabel(investment.kind, s)}'
              '${investment.institution.isEmpty ? '' : ' · ${investment.institution}'}'
              ' · ${PaisaFormatter.toLocalizedDigits(formatPercent(investment.ratePercent), locale)}%',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 10),
            Text(
              money(balance),
              style: Theme.of(context)
                  .textTheme
                  .titleLarge
                  ?.copyWith(fontWeight: FontWeight.w700),
            ),
            if (next != null) ...<Widget>[
              const SizedBox(height: 8),
              Row(
                children: <Widget>[
                  Icon(
                    next.dueDate.isAfter(today)
                        ? Icons.schedule_rounded
                        : Icons.notification_important_rounded,
                    size: 16,
                    color: next.dueDate.isAfter(today)
                        ? AppColors.textSecondary
                        : AppColors.expenseRed,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      '${paymentKindLabel(next.kind, s)} · ${formatDate(next.dueDate, locale)} · ${money(next.cashPaisa)}',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}
