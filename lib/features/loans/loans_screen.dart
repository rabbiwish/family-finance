import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/models/accounting_models.dart';
import '../../core/money/paisa_formatter.dart';
import '../../core/supabase/supabase_client_provider.dart';
import '../../core/theme/app_theme.dart';
import '../dashboard/dashboard_provider.dart';
import '../investments/investment_sheets.dart';
import '../onboarding/onboarding_repository.dart';
import '../transactions/quick_entry_sheet.dart';
import '../transactions/transactions_repository.dart';
import 'loan_models.dart';
import 'loan_repository.dart';
import 'loan_sheets.dart';
import 'payoff_planner_screen.dart';

/// Loans: what is still owed, the monthly installment and next due date.
/// Repayment (with interest as an expense) and new borrowing use the normal
/// transaction sheet, so everything stays in one ledger.
class LoansScreen extends ConsumerStatefulWidget {
  const LoansScreen({super.key});

  @override
  ConsumerState<LoansScreen> createState() => _LoansScreenState();
}

class _LoansScreenState extends ConsumerState<LoansScreen> {
  bool _busy = false;

  Future<void> _removeSettings(Loan loan, AppStrings s) async {
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        title: Text(tr(s, 'লোনের সেটিংস মুছবেন?', 'Remove loan settings?')),
        content: Text(tr(
          s,
          'শুধু কিস্তি ও তারিখের সেটিংস মুছবে। অ্যাকাউন্ট ও সব লেনদেন থাকবে।',
          'Only the installment and date settings are removed. The account and all transactions stay.',
        )),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(s.cancel),
          ),
          FilledButton(
            key: const Key('confirm_remove_loan_button'),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(tr(s, 'মুছুন', 'Remove')),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) {
      return;
    }
    setState(() => _busy = true);
    try {
      await ref.read(loanRepositoryProvider).delete(loan.id);
      invalidateAfterLoanMutation(ref);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(mapLoanError(e, s))));
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  Future<void> _openEntry(TxKind kind, Loan? loan) async {
    final bool? saved = await showQuickEntrySheet(
      context,
      initialKind: kind,
      initialLoanAccountId: loan?.accountId,
      initialAmountPaisa:
          kind == TxKind.loanRepayment ? loan?.installmentPaisa : null,
    );
    if (saved == true) {
      ref.invalidate(loansProvider);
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
    final AsyncValue<LoansData> async = ref.watch(loansProvider);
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
      appBar: AppBar(
        title: Text(tr(s, 'লোন', 'Loans')),
        actions: <Widget>[
          TextButton.icon(
            key: const Key('open_payoff_planner'),
            onPressed: () => Navigator.of(context).push<void>(
              MaterialPageRoute<void>(
                builder: (_) => const PayoffPlannerScreen(),
              ),
            ),
            icon: const Icon(Icons.insights_rounded, size: 18),
            label: Text(tr(s, 'শোধের পরিকল্পনা', 'Payoff plan')),
          ),
        ],
      ),
      body: Container(
        decoration: AppTheme.canvasBackgroundDecoration,
        child: SafeArea(
          child: RefreshIndicator(
            color: AppColors.indigoStart,
            onRefresh: () async {
              ref.invalidate(familyLedgerMetadataProvider);
              ref.invalidate(loansProvider);
              await ref.read(loansProvider.future);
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
                      onPressed: () => ref.invalidate(loansProvider),
                      child: Text(s.retry),
                    ),
                  ],
                ),
                data: (LoansData data) {
                  final DateTime now = DateTime.now();
                  final DateTime today = DateTime(now.year, now.month, now.day);
                  final Map<String, FamilyAccount> byId = <String, FamilyAccount>{
                    for (final FamilyAccount a in accounts) a.id: a,
                  };
                  final Set<String> linked =
                      data.loans.map((Loan l) => l.accountId).toSet();
                  final List<FamilyAccount> unlinked = accounts
                      .where((FamilyAccount a) =>
                          a.accountType == AccountType.liability &&
                          a.subtype == AccountSubtype.loan &&
                          !a.isArchived &&
                          !linked.contains(a.id))
                      .toList();

                  int owedTotal = 0;
                  final List<Widget> loanWidgets = <Widget>[];
                  for (final Loan loan in data.loans) {
                    final FamilyAccount? acc = byId[loan.accountId];
                    final LoanStatus status = computeLoanStatus(
                      loan,
                      acc?.balancePaisa ?? 0,
                      data.repaidThisMonthByAccount[loan.accountId] ?? 0,
                      today,
                    );
                    owedTotal += status.owedPaisa;
                    loanWidgets
                      ..add(
                        _LoanTile(
                          loan: loan,
                          name: acc?.name ?? loan.lenderName,
                          status: status,
                          isHead: isHead,
                          busy: _busy,
                          money: money,
                          s: s,
                          locale: locale,
                          onRepay: () => _openEntry(TxKind.loanRepayment, loan),
                          onEdit: () => showLoanFormSheet(
                            context,
                            loan: loan,
                            currentName: acc?.name,
                          ),
                          onRemove: () => _removeSettings(loan, s),
                        ),
                      )
                      ..add(const SizedBox(height: 12));
                  }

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
                              tr(s, 'সব লোনে মোট বাকি (দায়)', 'Total still owed on loans (liability)'),
                              style: Theme.of(context).textTheme.labelLarge,
                            ),
                            const SizedBox(height: 4),
                            Text(
                              money(owedTotal),
                              key: const Key('loans_owed_total'),
                              style: Theme.of(context)
                                  .textTheme
                                  .headlineSmall
                                  ?.copyWith(color: AppColors.expenseRed),
                            ),
                          ],
                        ),
                      ),
                      if (isHead) ...<Widget>[
                        const SizedBox(height: 14),
                        Row(
                          children: <Widget>[
                            Expanded(
                              child: FilledButton.icon(
                                key: const Key('add_loan_button'),
                                onPressed: () => showLoanFormSheet(context),
                                icon: const Icon(Icons.add_rounded),
                                style: FilledButton.styleFrom(
                                  minimumSize: const Size(0, 48),
                                ),
                                label: Text(tr(s, 'লোন যোগ করুন', 'Add loan')),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: OutlinedButton.icon(
                                key: const Key('borrow_loan_button'),
                                onPressed: () => _openEntry(TxKind.loanBorrow, null),
                                icon: const Icon(Icons.south_west_rounded, size: 18),
                                style: OutlinedButton.styleFrom(
                                  minimumSize: const Size(0, 48),
                                  padding: const EdgeInsets.symmetric(horizontal: 8),
                                ),
                                label: Text(tr(s, 'নতুন লোন নেওয়া', 'Borrow money')),
                              ),
                            ),
                          ],
                        ),
                      ],
                      const SizedBox(height: 14),
                      if (data.loans.isEmpty && unlinked.isEmpty)
                        Container(
                          padding: const EdgeInsets.all(22),
                          decoration: AppTheme.elevatedCardDecoration(radius: 22),
                          child: Text(
                            tr(
                              s,
                              'এখনও কোনো লোন নেই। ঋণদাতা, কিস্তি ও তারিখসহ যোগ করুন।',
                              'No loans yet. Add one with its lender, installment and due day.',
                            ),
                            textAlign: TextAlign.center,
                          ),
                        ),
                      ...loanWidgets,
                      for (final FamilyAccount a in unlinked)
                        Container(
                          margin: const EdgeInsets.only(bottom: 12),
                          padding: const EdgeInsets.all(16),
                          decoration: AppTheme.elevatedCardDecoration(radius: 22),
                          child: Row(
                            children: <Widget>[
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: <Widget>[
                                    Text(a.name, style: Theme.of(context).textTheme.titleMedium),
                                    Text(
                                      '${tr(s, 'বাকি', 'Owed')} ${money(a.balancePaisa)} · ${tr(s, 'কিস্তি ও তারিখ দেওয়া হয়নি', 'installment and dates not set')}',
                                      style: Theme.of(context).textTheme.bodySmall,
                                    ),
                                  ],
                                ),
                              ),
                              if (isHead)
                                TextButton(
                                  key: Key('setup_loan_${a.id}'),
                                  onPressed: () => showLoanFormSheet(
                                    context,
                                    presetAccount: a,
                                  ),
                                  child: Text(tr(s, 'সেটআপ', 'Set up')),
                                ),
                            ],
                          ),
                        ),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _LoanTile extends StatelessWidget {
  const _LoanTile({
    required this.loan,
    required this.name,
    required this.status,
    required this.isHead,
    required this.busy,
    required this.money,
    required this.s,
    required this.locale,
    required this.onRepay,
    required this.onEdit,
    required this.onRemove,
  });

  final Loan loan;
  final String name;
  final LoanStatus status;
  final bool isHead;
  final bool busy;
  final String Function(int) money;
  final AppStrings s;
  final AppLocale locale;
  final VoidCallback onRepay;
  final VoidCallback onEdit;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final bool settled = status.owedPaisa == 0;
    final Color dueColor = status.isOverdue
        ? AppColors.expenseRed
        : (!status.installmentPaid && status.daysToDue <= 3
            ? AppColors.warningBright
            : AppColors.textSecondary);
    final String rate = loan.ratePercent > 0
        ? ' · ${PaisaFormatter.toLocalizedDigits(formatPercent(loan.ratePercent), locale)}%'
        : '';

    String dueText() {
      if (settled) {
        return tr(s, 'লোন পরিশোধ শেষ', 'Loan fully repaid');
      }
      if (loan.installmentPaisa <= 0 || status.nextDueDate == null) {
        return tr(s, 'মাসিক কিস্তি সেট করা নেই', 'No monthly installment set');
      }
      if (status.installmentPaid) {
        return '${tr(s, 'এই মাসের কিস্তি দেওয়া হয়েছে', 'This month\'s installment paid')} · '
            '${tr(s, 'পরের কিস্তি', 'next')} ${formatDate(status.nextDueDate!, locale)}';
      }
      return '${status.isOverdue ? tr(s, 'মেয়াদোত্তীর্ণ — ', 'Overdue — ') : ''}'
          '${tr(s, 'কিস্তি', 'Installment')} ${money(loan.installmentPaisa)} · '
          '${tr(s, 'শেষ তারিখ', 'by')} ${formatDate(status.nextDueDate!, locale)}';
    }

    return Container(
      key: Key('loan_${loan.id}'),
      padding: const EdgeInsets.all(16),
      decoration: AppTheme.elevatedCardDecoration(radius: 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(name, style: Theme.of(context).textTheme.titleMedium),
          if (loan.lenderName.isNotEmpty || rate.isNotEmpty)
            Text(
              '${loan.lenderName}$rate',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          const SizedBox(height: 10),
          Row(
            children: <Widget>[
              Expanded(
                child: _Figure(
                  label: tr(s, 'এখনও বাকি (দায়)', 'Still owed (liability)'),
                  value: money(status.owedPaisa),
                  color: AppColors.expenseRed,
                ),
              ),
              Expanded(
                child: _Figure(
                  label: tr(s, 'মূল লোন', 'Original loan'),
                  value: money(loan.principalPaisa),
                  color: AppColors.textPrimary,
                ),
              ),
            ],
          ),
          if (loan.principalPaisa > 0) ...<Widget>[
            const SizedBox(height: 10),
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: LinearProgressIndicator(
                value: status.repaidFraction,
                minHeight: 8,
                color: AppColors.incomeGreen,
                backgroundColor: AppColors.borderSubtle,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              '${tr(s, 'পরিশোধিত', 'Repaid')} '
              '${PaisaFormatter.toLocalizedDigits((status.repaidFraction * 100).round().toString(), locale)}%',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
          const Divider(height: 22),
          Row(
            children: <Widget>[
              Icon(
                status.isOverdue
                    ? Icons.error_outline_rounded
                    : Icons.event_rounded,
                size: 16,
                color: dueColor,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  dueText(),
                  key: Key('loan_due_text_${loan.id}'),
                  style: TextStyle(color: dueColor, fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
          if (status.installmentsLeft != null && !settled)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                '${tr(s, 'আরও প্রায়', 'About')} '
                '${PaisaFormatter.toLocalizedDigits('${status.installmentsLeft}', locale)} '
                '${tr(s, 'টি কিস্তি বাকি', 'installments left')}'
                '${loan.endDate != null ? ' · ${tr(s, 'শেষ', 'ends')} ${formatDate(loan.endDate!, locale)}' : ''}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          if (isHead) ...<Widget>[
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: <Widget>[
                if (!settled)
                  FilledButton.icon(
                    key: Key('repay_loan_${loan.id}'),
                    onPressed: busy ? null : onRepay,
                    icon: const Icon(Icons.payments_outlined, size: 18),
                    label: Text(tr(s, 'কিস্তি দিন', 'Repay')),
                  ),
                OutlinedButton.icon(
                  key: Key('edit_loan_${loan.id}'),
                  onPressed: busy ? null : onEdit,
                  icon: const Icon(Icons.edit_outlined, size: 18),
                  label: Text(s.edit),
                ),
                OutlinedButton.icon(
                  key: Key('remove_loan_${loan.id}'),
                  onPressed: busy ? null : onRemove,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.expenseRed,
                  ),
                  icon: const Icon(Icons.delete_outline_rounded, size: 18),
                  label: Text(tr(s, 'সেটিংস মুছুন', 'Remove')),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _Figure extends StatelessWidget {
  const _Figure({required this.label, required this.value, required this.color});

  final String label;
  final String value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(label, style: Theme.of(context).textTheme.bodySmall),
        const SizedBox(height: 2),
        Text(
          value,
          style: Theme.of(context)
              .textTheme
              .titleMedium
              ?.copyWith(fontWeight: FontWeight.w700, color: color),
        ),
      ],
    );
  }
}
