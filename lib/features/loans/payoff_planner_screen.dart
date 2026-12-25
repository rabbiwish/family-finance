import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/models/accounting_models.dart';
import '../../core/money/paisa_formatter.dart';
import '../../core/supabase/supabase_client_provider.dart';
import '../../core/theme/app_theme.dart';
import '../credit_cards/credit_card_models.dart';
import '../credit_cards/credit_card_repository.dart';
import '../dashboard/dashboard_provider.dart';
import '../onboarding/onboarding_repository.dart';
import '../transactions/transactions_repository.dart';
import 'loan_models.dart';
import 'loan_repository.dart';
import 'payoff_planner.dart';

/// Typical yearly rate used for a credit card until the user changes it.
const double kDefaultCardRatePercent = 25;

/// Builds the debts from loans (with their rate and installment), loan
/// accounts without settings and credit cards with a balance.
List<PayoffDebt> buildPayoffDebts({
  required List<FamilyAccount> accounts,
  required List<Loan> loans,
  required List<CreditCard> cards,
}) {
  int minOf(int balance, double share, int floorPaisa) =>
      math.min(balance, math.max((balance * share).round(), floorPaisa));
  final Map<String, Loan> loanByAccount = <String, Loan>{
    for (final Loan l in loans) l.accountId: l,
  };
  final Set<String> cardAccounts = <String>{
    for (final CreditCard c in cards) c.accountId,
  };
  final List<PayoffDebt> out = <PayoffDebt>[];
  for (final FamilyAccount a in accounts) {
    if (a.accountType != AccountType.liability || a.balancePaisa <= 0) {
      continue;
    }
    if (a.subtype == AccountSubtype.loan) {
      final Loan? l = loanByAccount[a.id];
      out.add(
        PayoffDebt(
          id: a.id,
          name: a.name,
          balancePaisa: a.balancePaisa,
          annualRatePercent: l?.ratePercent ?? 0,
          minPaymentPaisa: (l != null && l.installmentPaisa > 0)
              ? l.installmentPaisa
              : minOf(a.balancePaisa, 0.02, 50000),
        ),
      );
    } else if (a.subtype == AccountSubtype.creditCard || cardAccounts.contains(a.id)) {
      out.add(
        PayoffDebt(
          id: a.id,
          name: a.name,
          balancePaisa: a.balancePaisa,
          annualRatePercent: kDefaultCardRatePercent,
          minPaymentPaisa: minOf(a.balancePaisa, 0.05, 50000),
        ),
      );
    }
  }
  return out;
}

/// "Which debt first?" planner: avalanche vs snowball with an extra amount.
/// Planning only; nothing is posted.
class PayoffPlannerScreen extends ConsumerStatefulWidget {
  const PayoffPlannerScreen({super.key});

  @override
  ConsumerState<PayoffPlannerScreen> createState() => _PayoffPlannerScreenState();
}

class _PayoffPlannerScreenState extends ConsumerState<PayoffPlannerScreen> {
  final Map<String, PayoffDebt> _edits = <String, PayoffDebt>{};
  int _extraPaisa = 0;
  PayoffStrategy _shown = PayoffStrategy.avalanche;

  Future<void> _edit(PayoffDebt d, AppStrings s) async {
    final bool bn = s.isBengali;
    final TextEditingController rate =
        TextEditingController(text: d.annualRatePercent.toStringAsFixed(1).replaceAll('.0', ''));
    final TextEditingController min =
        TextEditingController(text: (d.minPaymentPaisa / 100).round().toString());
    final PayoffDebt? r = await showDialog<PayoffDebt>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        title: Text(d.name),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            TextField(
              key: const Key('payoff_rate_input'),
              controller: rate,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(
                labelText: bn ? 'বছরে সুদের হার (%)' : 'Yearly interest (%)',
              ),
            ),
            TextField(
              key: const Key('payoff_min_input'),
              controller: min,
              keyboardType: TextInputType.number,
              inputFormatters: <TextInputFormatter>[FilteringTextInputFormatter.digitsOnly],
              decoration: InputDecoration(
                labelText: bn ? 'মাসে ন্যূনতম পরিশোধ (৳)' : 'Monthly minimum payment',
              ),
            ),
          ],
        ),
        actions: <Widget>[
          TextButton(onPressed: () => Navigator.of(ctx).pop(), child: Text(s.cancel)),
          FilledButton(
            key: const Key('payoff_edit_save'),
            onPressed: () => Navigator.of(ctx).pop(
              d.copyWith(
                annualRatePercent:
                    (double.tryParse(rate.text.trim()) ?? d.annualRatePercent).clamp(0, 100).toDouble(),
                minPaymentPaisa: ((int.tryParse(min.text.trim()) ?? 0) * 100).clamp(0, d.balancePaisa),
              ),
            ),
            child: Text(s.save),
          ),
        ],
      ),
    );
    rate.dispose();
    min.dispose();
    if (r != null) {
      setState(() => _edits[d.id] = r);
    }
  }

  @override
  Widget build(BuildContext context) {
    final AppLocale locale = ref.watch(appLocaleProvider);
    final AppStrings s = AppStrings.of(locale);
    final bool bn = s.isBengali;
    final bool hide = ref.watch(privacyHideBalancesProvider);
    final String symbol =
        ref.watch(currentMembershipProvider).value?.family.currencySymbol ?? r'$';
    final List<FamilyAccount> accounts =
        ref.watch(familyLedgerMetadataProvider).value?.accounts ?? const <FamilyAccount>[];
    final List<Loan> loans = ref.watch(loansProvider).value?.loans ?? const <Loan>[];
    final List<CreditCard> cards =
        ref.watch(creditCardsProvider).value?.cards ?? const <CreditCard>[];
    final List<PayoffDebt> debts = buildPayoffDebts(
      accounts: accounts,
      loans: loans,
      cards: cards,
    ).map((PayoffDebt d) => _edits[d.id] ?? d).toList();
    String money(int p) =>
        PaisaFormatter.format(p, symbol: symbol, locale: locale, hideAmount: hide);
    String digits(Object v) => PaisaFormatter.toLocalizedDigits('$v', locale);
    String when(int months) {
      final DateTime now = DateTime.now();
      final DateTime d = DateTime(now.year, now.month + months);
      return s.formatMonthYear('${d.year}-${d.month.toString().padLeft(2, '0')}');
    }

    final int totalMin = debts.fold<int>(0, (int a, PayoffDebt d) => a + d.minPaymentPaisa);
    final int sliderMax = math.max(5000000, totalMin * 2);
    final PayoffResult av = simulatePayoff(debts, PayoffStrategy.avalanche, extraPaisa: _extraPaisa);
    final PayoffResult sn = simulatePayoff(debts, PayoffStrategy.snowball, extraPaisa: _extraPaisa);
    final PayoffResult base = simulatePayoff(debts, PayoffStrategy.avalanche);
    final PayoffResult shown = _shown == PayoffStrategy.avalanche ? av : sn;

    Widget resultCard(PayoffStrategy st, PayoffResult r, String title, String hint) {
      final bool selected = _shown == st;
      return Expanded(
        child: InkWell(
          key: Key('payoff_strategy_${st.name}'),
          borderRadius: BorderRadius.circular(18),
          onTap: () => setState(() => _shown = st),
          child: Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: selected ? AppColors.indigoStart.withValues(alpha: 0.08) : AppColors.cardWhite,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(
                color: selected ? AppColors.indigoStart : AppColors.borderSubtle,
                width: selected ? 2 : 1,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(title, style: const TextStyle(fontWeight: FontWeight.w800)),
                Text(hint, style: TextStyle(fontSize: AppText.caption, color: AppColors.textSecondary)),
                const SizedBox(height: 8),
                Text(
                  r.finishes
                      ? (bn ? '${digits(r.months)} মাসে শেষ' : 'Done in ${r.months} months')
                      : (bn ? 'এই হারে শেষ হবে না' : 'Never finishes at this rate'),
                  style: TextStyle(
                    fontWeight: FontWeight.w800,
                    color: r.finishes ? AppColors.textPrimary : AppColors.expenseRed,
                  ),
                ),
                if (r.finishes) Text(when(r.months), style: const TextStyle(fontSize: AppText.small)),
                const SizedBox(height: 4),
                Text(
                  '${bn ? 'মোট সুদ' : 'Total interest'} ${money(r.totalInterestPaisa)}',
                  style: TextStyle(fontSize: AppText.small, color: AppColors.expenseRed, fontWeight: FontWeight.w700),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(title: Text(bn ? 'লোন শোধের পরিকল্পনা' : 'Debt payoff plan')),
      body: Container(
        decoration: AppTheme.canvasBackgroundDecoration,
        child: SafeArea(
          child: debts.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      bn ? 'কোনো লোন বা কার্ডের দেনা নেই 🎉' : 'No loans or card balances 🎉',
                      textAlign: TextAlign.center,
                    ),
                  ),
                )
              : ListView(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                  children: <Widget>[
                    Text(
                      bn
                          ? 'শুধু পরিকল্পনা — কোনো লেনদেন লেখা হবে না। হার বা ন্যূনতম পরিশোধ বদলাতে লাইনে চাপুন।'
                          : 'Planning only — nothing is recorded. Tap a debt to change its rate or minimum.',
                      style: TextStyle(color: AppColors.textSecondary, fontSize: AppText.small),
                    ),
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                      decoration: AppTheme.elevatedCardDecoration(radius: 18),
                      child: Column(
                        children: <Widget>[
                          for (final PayoffDebt d in debts)
                            ListTile(
                              key: Key('payoff_debt_${d.id}'),
                              contentPadding: EdgeInsets.zero,
                              title: Text(d.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                              subtitle: Text(
                                '${bn ? 'সুদ' : 'Rate'} ${digits(d.annualRatePercent.toStringAsFixed(1).replaceAll('.0', ''))}% · '
                                '${bn ? 'মাসে' : 'monthly'} ${money(d.minPaymentPaisa)}'
                                '${shown.payoffMonthByDebt[d.id] != null ? ' · ${bn ? 'শেষ' : 'done'} ${when(shown.payoffMonthByDebt[d.id]!)}' : ''}',
                                style: const TextStyle(fontSize: AppText.small),
                              ),
                              trailing: Text(
                                money(d.balancePaisa),
                                style: TextStyle(fontWeight: FontWeight.w800, color: AppColors.expenseRed),
                              ),
                              onTap: () => _edit(d, s),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),
                    Text(
                      '${bn ? 'মাসে বাড়তি পরিশোধ' : 'Extra per month'}: ${money(_extraPaisa)}',
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    Slider(
                      key: const Key('payoff_extra_slider'),
                      value: _extraPaisa.toDouble().clamp(0, sliderMax.toDouble()),
                      max: sliderMax.toDouble(),
                      divisions: math.max(1, sliderMax ~/ 50000),
                      label: money(_extraPaisa),
                      onChanged: (double v) => setState(() => _extraPaisa = (v / 50000).round() * 50000),
                    ),
                    Text(
                      bn
                          ? 'মোট মাসিক পরিশোধ ${money(totalMin + _extraPaisa)}'
                          : 'Total monthly payment ${money(totalMin + _extraPaisa)}',
                      style: TextStyle(fontSize: AppText.small, color: AppColors.textSecondary),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: <Widget>[
                        resultCard(
                          PayoffStrategy.avalanche,
                          av,
                          bn ? 'বেশি সুদ আগে' : 'Highest rate first',
                          bn ? 'সবচেয়ে কম সুদ লাগে' : 'Least interest',
                        ),
                        const SizedBox(width: 10),
                        resultCard(
                          PayoffStrategy.snowball,
                          sn,
                          bn ? 'ছোট দেনা আগে' : 'Smallest first',
                          bn ? 'দ্রুত একটা একটা শেষ' : 'Quick wins',
                        ),
                      ],
                    ),
                    if (_extraPaisa > 0 && base.finishes && av.finishes) ...<Widget>[
                      const SizedBox(height: 12),
                      Container(
                        key: const Key('payoff_savings_note'),
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: AppColors.incomeGreen.withValues(alpha: 0.10),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Text(
                          bn
                              ? 'মাসে ${money(_extraPaisa)} বাড়তি দিলে ${digits(base.months - av.months)} মাস আগে শেষ হবে, সুদ বাঁচবে ${money(base.totalInterestPaisa - av.totalInterestPaisa)}।'
                              : 'Paying ${money(_extraPaisa)} more a month finishes ${base.months - av.months} months sooner and saves ${money(base.totalInterestPaisa - av.totalInterestPaisa)} interest.',
                          style: TextStyle(fontWeight: FontWeight.w700, color: AppColors.incomeGreen),
                        ),
                      ),
                    ],
                  ],
                ),
        ),
      ),
    );
  }
}
