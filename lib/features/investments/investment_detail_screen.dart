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

/// Detail page: settings, full payment schedule and Head-only controls.
class InvestmentDetailScreen extends ConsumerStatefulWidget {
  const InvestmentDetailScreen({super.key, required this.investmentId});

  final String investmentId;

  @override
  ConsumerState<InvestmentDetailScreen> createState() =>
      _InvestmentDetailScreenState();
}

class _InvestmentDetailScreenState
    extends ConsumerState<InvestmentDetailScreen> {
  bool _busy = false;

  Future<bool> _confirm(
    AppStrings s,
    String title,
    String body,
    String action,
  ) async {
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(s.cancel),
          ),
          FilledButton(
            key: const Key('confirm_investment_action_button'),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(action),
          ),
        ],
      ),
    );
    return ok ?? false;
  }

  void _toast(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _undo(InvestmentPayment payment, AppStrings s) async {
    final bool ok = await _confirm(
      s,
      tr(s, 'এন্ট্রি বাতিল করবেন?', 'Undo this entry?'),
      tr(
        s,
        'এই লেনদেনটি বাতিল (void) হবে এবং ব্যালেন্স আগের অবস্থায় ফিরবে। পরে আবার লিখতে পারবেন।',
        'The ledger entry will be voided and balances restored. You can record it again later.',
      ),
      tr(s, 'বাতিল করুন', 'Undo'),
    );
    if (!ok || !mounted) {
      return;
    }
    setState(() => _busy = true);
    try {
      await ref.read(investmentRepositoryProvider).undoPayment(payment.id);
      invalidateAfterInvestmentMutation(ref);
    } catch (e) {
      if (mounted) {
        _toast(mapInvestmentError(e, s));
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  Future<void> _delete(Investment inv, AppStrings s) async {
    final bool ok = await _confirm(
      s,
      tr(s, 'বিনিয়োগের তথ্য মুছবেন?', 'Remove investment details?'),
      tr(
        s,
        'শুধু বিনিয়োগের সেটিংস ও কিস্তি-তালিকা মুছবে। অ্যাকাউন্ট ও সব লেনদেন যেমন আছে তেমনই থাকবে।',
        'Only the investment settings and schedule are removed. The account and all transactions stay.',
      ),
      tr(s, 'মুছুন', 'Remove'),
    );
    if (!ok || !mounted) {
      return;
    }
    setState(() => _busy = true);
    try {
      await ref.read(investmentRepositoryProvider).delete(inv.id);
      invalidateAfterInvestmentMutation(ref);
      if (mounted) {
        context.pop();
      }
    } catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        _toast(mapInvestmentError(e, s));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final AppLocale locale = ref.watch(appLocaleProvider);
    final AppStrings s = AppStrings.of(locale);
    final bool hide = ref.watch(privacyHideBalancesProvider);
    final ActiveFamilyContext? membership =
        ref.watch(currentMembershipProvider).value;
    final bool isHead = membership?.member.role == MemberRole.head;
    final String symbol = membership?.family.currencySymbol ?? r'$';
    final AsyncValue<InvestmentsData> async = ref.watch(investmentsProvider);
    final List<FamilyAccount> accounts =
        ref.watch(familyLedgerMetadataProvider).value?.accounts ??
            const <FamilyAccount>[];

    String money(int paisa) => PaisaFormatter.format(
          paisa,
          symbol: symbol,
          locale: locale,
          hideAmount: hide,
        );

    return Scaffold(
      appBar: AppBar(title: Text(tr(s, 'বিনিয়োগের বিস্তারিত', 'Investment details'))),
      body: Container(
        decoration: AppTheme.canvasBackgroundDecoration,
        child: SafeArea(
          child: async.when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (Object e, StackTrace _) => Center(child: Text(s.genericError)),
            data: (InvestmentsData data) {
              final Investment? inv = data.investments
                  .where((Investment i) => i.id == widget.investmentId)
                  .firstOrNull;
              if (inv == null) {
                return Center(
                  child: Text(tr(s, 'বিনিয়োগটি পাওয়া যায়নি', 'Investment not found')),
                );
              }
              final int balance = accounts
                      .where((FamilyAccount a) => a.id == inv.accountId)
                      .firstOrNull
                      ?.balancePaisa ??
                  0;
              final DateTime now = DateTime.now();
              final DateTime today = DateTime(now.year, now.month, now.day);
              final List<ScheduleItem> items = buildSchedule(
                inv,
                data.paymentsFor(inv.id),
                accountBalancePaisa: balance,
                today: today,
              );
              String accountName(String? id) =>
                  accounts.where((FamilyAccount a) => a.id == id).firstOrNull?.name ??
                  '—';

              return SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 36),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Container(
                      padding: const EdgeInsets.all(18),
                      decoration: AppTheme.elevatedCardDecoration(radius: 22),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(inv.name, style: Theme.of(context).textTheme.titleLarge),
                          Text(
                            '${kindLabel(inv.kind, s)} · ${statusLabel(inv.status, s)}'
                            '${inv.institution.isEmpty ? '' : ' · ${inv.institution}'}',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                          const SizedBox(height: 10),
                          Text(
                            money(balance),
                            key: const Key('investment_balance_text'),
                            style: Theme.of(context)
                                .textTheme
                                .headlineSmall
                                ?.copyWith(fontWeight: FontWeight.w700),
                          ),
                          const Divider(height: 24),
                          _Row(tr(s, 'বার্ষিক হার', 'Annual rate'),
                              '${PaisaFormatter.toLocalizedDigits(formatPercent(inv.ratePercent), locale)}%'),
                          _Row('TDS',
                              '${PaisaFormatter.toLocalizedDigits(formatPercent(inv.tdsPercent), locale)}%'),
                          if (!inv.isDps) ...<Widget>[
                            _Row(tr(s, 'আসল', 'Principal'), money(inv.principalPaisa)),
                            _Row(tr(s, 'মুনাফা', 'Profit'), frequencyLabel(inv.frequency, s)),
                          ] else ...<Widget>[
                            _Row(
                                tr(s, 'মাসিক কিস্তি', 'Installment'),
                                inv.installmentPaisa > 0
                                    ? money(inv.installmentPaisa)
                                    : tr(s, 'পরিবর্তনশীল', 'Variable')),
                            _Row(tr(s, 'প্রত্যাশিত সুদ', 'Expected interest'),
                                money(inv.expectedMaturityInterestPaisa)),
                          ],
                          _Row(tr(s, 'শুরু', 'Start'), formatDate(inv.startDate, locale)),
                          _Row(
                            tr(s, 'মেয়াদশেষ', 'Maturity'),
                            inv.maturityDate == null ? '—' : formatDate(inv.maturityDate!, locale),
                          ),
                          _Row(tr(s, 'টাকা আসে', 'Payout to'), accountName(inv.payoutAccountId)),
                          _Row(tr(s, 'আয়ের ক্যাটাগরি', 'Income category'), accountName(inv.incomeAccountId)),
                          _Row(tr(s, 'TDS ক্যাটাগরি', 'TDS category'), accountName(inv.tdsAccountId)),
                          if (inv.referenceNo.isNotEmpty)
                            _Row(tr(s, 'নম্বর', 'Reference'), inv.referenceNo),
                          if (inv.notes.isNotEmpty) _Row(tr(s, 'নোট', 'Notes'), inv.notes),
                        ],
                      ),
                    ),
                    if (isHead) ...<Widget>[
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: <Widget>[
                          OutlinedButton.icon(
                            key: const Key('edit_investment_button'),
                            onPressed: _busy
                                ? null
                                : () => showInvestmentFormSheet(context, investment: inv),
                            icon: const Icon(Icons.edit_outlined, size: 18),
                            label: Text(s.edit),
                          ),
                          if (inv.isDps)
                            OutlinedButton.icon(
                              key: const Key('add_installment_button'),
                              onPressed: _busy
                                  ? null
                                  : () => showInvestmentPaymentSheet(
                                        context,
                                        investment: inv,
                                        kind: InvestmentPaymentKind.installment,
                                        accountBalancePaisa: balance,
                                      ),
                              icon: const Icon(Icons.add_card_rounded, size: 18),
                              label: Text(tr(s, 'কিস্তি জমা', 'Add installment')),
                            ),
                          OutlinedButton.icon(
                            key: const Key('add_interest_button'),
                            onPressed: _busy
                                ? null
                                : () => showInvestmentPaymentSheet(
                                      context,
                                      investment: inv,
                                      kind: InvestmentPaymentKind.interest,
                                      accountBalancePaisa: balance,
                                    ),
                            icon: const Icon(Icons.payments_outlined, size: 18),
                            label: Text(
                              inv.isDps
                                  ? tr(s, 'মুনাফা যোগ', 'Add interest')
                                  : tr(s, 'মুনাফা পেয়েছি', 'Add profit'),
                            ),
                          ),
                          OutlinedButton.icon(
                            key: const Key('add_maturity_button'),
                            onPressed: _busy
                                ? null
                                : () => showInvestmentPaymentSheet(
                                      context,
                                      investment: inv,
                                      kind: InvestmentPaymentKind.maturity,
                                      accountBalancePaisa: balance,
                                    ),
                            icon: const Icon(Icons.flag_outlined, size: 18),
                            label: Text(tr(s, 'মেয়াদপূর্তি / আসল ফেরত', 'Maturity / return')),
                          ),
                          OutlinedButton.icon(
                            key: const Key('delete_investment_button'),
                            onPressed: _busy ? null : () => _delete(inv, s),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: AppColors.expenseRed,
                            ),
                            icon: const Icon(Icons.delete_outline_rounded, size: 18),
                            label: Text(tr(s, 'মুছুন', 'Remove')),
                          ),
                        ],
                      ),
                    ],
                    const SizedBox(height: 18),
                    Text(
                      tr(s, 'কিস্তি ও মুনাফার তালিকা', 'Payment schedule'),
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 8),
                    if (items.isEmpty)
                      Text(tr(s, 'তালিকা তৈরি করতে মেয়াদশেষের তারিখ দিন।',
                          'Set a maturity date to build the schedule.')),
                    for (final ScheduleItem item in items)
                      _ScheduleTile(
                        item: item,
                        today: today,
                        isHead: isHead,
                        busy: _busy,
                        money: money,
                        s: s,
                        locale: locale,
                        onRecord: () => showInvestmentPaymentSheet(
                          context,
                          investment: inv,
                          kind: item.kind,
                          item: item,
                          accountBalancePaisa: balance,
                        ),
                        onUndo: () => _undo(item.payment!, s),
                      ),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row(this.label, this.value);

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Expanded(
            flex: 4,
            child: Text(label, style: Theme.of(context).textTheme.bodySmall),
          ),
          Expanded(
            flex: 6,
            child: Text(value, textAlign: TextAlign.end),
          ),
        ],
      ),
    );
  }
}

class _ScheduleTile extends StatelessWidget {
  const _ScheduleTile({
    required this.item,
    required this.today,
    required this.isHead,
    required this.busy,
    required this.money,
    required this.s,
    required this.locale,
    required this.onRecord,
    required this.onUndo,
  });

  final ScheduleItem item;
  final DateTime today;
  final bool isHead;
  final bool busy;
  final String Function(int) money;
  final AppStrings s;
  final AppLocale locale;
  final VoidCallback onRecord;
  final VoidCallback onUndo;

  @override
  Widget build(BuildContext context) {
    final InvestmentPayment? paid = item.payment;
    final bool isInstallment = item.kind == InvestmentPaymentKind.installment;
    final int gross = paid?.grossPaisa ?? item.grossPaisa;
    final int tds = paid?.tdsPaisa ?? item.tdsPaisa;
    final bool stale = !item.isPaid &&
        item.dueDate.isBefore(today.subtract(const Duration(days: 60)));
    final bool overdue = !item.isPaid && !stale && !item.dueDate.isAfter(today);

    final String detail;
    if (isInstallment) {
      detail = money(paid?.principalPaisa ?? item.principalPaisa);
    } else {
      final String base =
          '${tr(s, 'মোট', 'Gross')} ${money(gross)} · TDS ${money(tds)} · ${tr(s, 'নিট', 'Net')} ${money(gross - tds)}';
      final int principal = paid?.principalPaisa ?? item.principalPaisa;
      detail = principal > 0
          ? '${tr(s, 'আসল', 'Principal')} ${money(principal)} · $base'
          : base;
    }

    final Color color = item.isPaid
        ? AppColors.incomeGreen
        : (overdue ? AppColors.expenseRed : AppColors.textSecondary);
    final IconData icon = item.isPaid
        ? Icons.check_circle_rounded
        : (overdue ? Icons.error_outline_rounded : Icons.radio_button_unchecked_rounded);

    return Opacity(
      opacity: stale ? 0.55 : 1,
      child: Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: AppTheme.elevatedCardDecoration(radius: 16),
        child: Row(
          children: <Widget>[
            Icon(icon, color: color),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    '${paymentKindLabel(item.kind, s)}'
                    '${item.periodNo > 0 ? ' #${PaisaFormatter.toLocalizedDigits('${item.periodNo}', locale)}' : ''}'
                    ' · ${formatDate(item.dueDate, locale)}',
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  Text(detail, style: Theme.of(context).textTheme.bodySmall),
                  if (stale)
                    Text(
                      tr(s, 'আগের — লেখা নেই', 'Earlier — not recorded'),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                ],
              ),
            ),
            if (isHead && item.isPaid)
              IconButton(
                key: Key('undo_payment_${item.payment!.id}'),
                tooltip: tr(s, 'বাতিল', 'Undo'),
                onPressed: busy ? null : onUndo,
                icon: const Icon(Icons.undo_rounded),
              )
            else if (isHead)
              TextButton(
                key: Key('record_${item.kind.dbValue}_${item.periodNo}'),
                onPressed: busy ? null : onRecord,
                child: Text(tr(s, 'লিখুন', 'Record')),
              ),
          ],
        ),
      ),
    );
  }
}
