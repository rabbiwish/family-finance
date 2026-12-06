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
import '../transactions/transactions_repository.dart';
import 'credit_card_models.dart';
import 'credit_card_repository.dart';
import 'credit_card_sheets.dart';

/// Credit cards: what is owed, what is left of the bank's limit, statement and
/// due dates, and Head-only bill payment with late interest.
class CreditCardsScreen extends ConsumerStatefulWidget {
  const CreditCardsScreen({super.key});

  @override
  ConsumerState<CreditCardsScreen> createState() => _CreditCardsScreenState();
}

class _CreditCardsScreenState extends ConsumerState<CreditCardsScreen> {
  bool _busy = false;

  Future<void> _removeSettings(CreditCard card, AppStrings s) async {
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        title: Text(tr(s, 'কার্ডের সেটিংস মুছবেন?', 'Remove card settings?')),
        content: Text(tr(
          s,
          'শুধু লিমিট ও তারিখের সেটিংস মুছবে। অ্যাকাউন্ট ও সব লেনদেন থাকবে।',
          'Only the limit and date settings are removed. The account and all transactions stay.',
        )),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(s.cancel),
          ),
          FilledButton(
            key: const Key('confirm_remove_card_button'),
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
      await ref.read(creditCardRepositoryProvider).delete(card.id);
      invalidateAfterCardMutation(ref);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(mapCardError(e, s))));
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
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
    final AsyncValue<CreditCardsData> async = ref.watch(creditCardsProvider);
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
      appBar: AppBar(title: Text(tr(s, 'ক্রেডিট কার্ড', 'Credit Cards'))),
      body: Container(
        decoration: AppTheme.canvasBackgroundDecoration,
        child: SafeArea(
          child: RefreshIndicator(
            color: AppColors.indigoStart,
            onRefresh: () async {
              ref.invalidate(familyLedgerMetadataProvider);
              ref.invalidate(creditCardsProvider);
              await ref.read(creditCardsProvider.future);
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
                      onPressed: () => ref.invalidate(creditCardsProvider),
                      child: Text(s.retry),
                    ),
                  ],
                ),
                data: (CreditCardsData data) {
                  final DateTime now = DateTime.now();
                  final DateTime today = DateTime(now.year, now.month, now.day);
                  final Map<String, FamilyAccount> byId = <String, FamilyAccount>{
                    for (final FamilyAccount a in accounts) a.id: a,
                  };
                  final Set<String> linked =
                      data.cards.map((CreditCard c) => c.accountId).toSet();
                  final List<FamilyAccount> unlinked = accounts
                      .where((FamilyAccount a) =>
                          a.accountType == AccountType.liability &&
                          a.subtype == AccountSubtype.creditCard &&
                          !a.isArchived &&
                          !linked.contains(a.id))
                      .toList();

                  int owedTotal = 0;
                  int limitTotal = 0;
                  final List<Widget> cardWidgets = <Widget>[];
                  for (final CreditCard card in data.cards) {
                    final FamilyAccount? acc = byId[card.accountId];
                    final CardStatus status = computeCardStatus(
                      card,
                      acc?.balancePaisa ?? 0,
                      data.linesByAccount[card.accountId] ?? const <CardLine>[],
                      today,
                    );
                    owedTotal += status.owedPaisa < 0 ? 0 : status.owedPaisa;
                    limitTotal += card.creditLimitPaisa;
                    cardWidgets
                      ..add(
                        _CardTile(
                          card: card,
                          name: acc?.name ?? card.bankName,
                          status: status,
                          isHead: isHead,
                          busy: _busy,
                          money: money,
                          s: s,
                          locale: locale,
                          onPay: () => showPayCardBillSheet(
                            context,
                            card: card,
                            cardName: acc?.name ?? card.bankName,
                            status: status,
                          ),
                          onEdit: () => showCreditCardFormSheet(
                            context,
                            card: card,
                            currentName: acc?.name,
                          ),
                          onRemove: () => _removeSettings(card, s),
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
                              tr(s, 'সব কার্ডে মোট বকেয়া (দায়)', 'Total owed on cards (liability)'),
                              style: Theme.of(context).textTheme.labelLarge,
                            ),
                            const SizedBox(height: 4),
                            Text(
                              money(owedTotal),
                              key: const Key('credit_cards_owed_total'),
                              style: Theme.of(context)
                                  .textTheme
                                  .headlineSmall
                                  ?.copyWith(color: AppColors.expenseRed),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              tr(
                                s,
                                'মোট লিমিট ${money(limitTotal)} — এটি ব্যাংকের টাকা, আপনার সম্পদ নয়। শুধু যা খরচ করেছেন তা দায় হিসেবে গোনা হয়।',
                                'Total limit ${money(limitTotal)} — this is the bank\'s money, not your asset. Only what you spent counts, as a liability.',
                              ),
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ],
                        ),
                      ),
                      if (isHead) ...<Widget>[
                        const SizedBox(height: 14),
                        FilledButton.icon(
                          key: const Key('add_credit_card_button'),
                          onPressed: () => showCreditCardFormSheet(context),
                          icon: const Icon(Icons.add_card_rounded),
                          style: FilledButton.styleFrom(
                            minimumSize: const Size(double.infinity, 48),
                          ),
                          label: Text(tr(s, 'নতুন ক্রেডিট কার্ড যোগ করুন', 'Add credit card')),
                        ),
                      ],
                      const SizedBox(height: 14),
                      if (data.cards.isEmpty && unlinked.isEmpty)
                        Container(
                          padding: const EdgeInsets.all(22),
                          decoration: AppTheme.elevatedCardDecoration(radius: 22),
                          child: Text(
                            tr(
                              s,
                              'এখনও কোনো ক্রেডিট কার্ড নেই। লিমিট, বিল তৈরি ও পরিশোধের তারিখসহ যোগ করুন।',
                              'No credit cards yet. Add one with its limit, statement and due dates.',
                            ),
                            textAlign: TextAlign.center,
                          ),
                        ),
                      ...cardWidgets,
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
                                      '${tr(s, 'বকেয়া', 'Owed')} ${money(a.balancePaisa)} · ${tr(s, 'লিমিট ও তারিখ দেওয়া হয়নি', 'limit and dates not set')}',
                                      style: Theme.of(context).textTheme.bodySmall,
                                    ),
                                  ],
                                ),
                              ),
                              if (isHead)
                                TextButton(
                                  key: Key('setup_card_${a.id}'),
                                  onPressed: () => showCreditCardFormSheet(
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

class _CardTile extends StatelessWidget {
  const _CardTile({
    required this.card,
    required this.name,
    required this.status,
    required this.isHead,
    required this.busy,
    required this.money,
    required this.s,
    required this.locale,
    required this.onPay,
    required this.onEdit,
    required this.onRemove,
  });

  final CreditCard card;
  final String name;
  final CardStatus status;
  final bool isHead;
  final bool busy;
  final String Function(int) money;
  final AppStrings s;
  final AppLocale locale;
  final VoidCallback onPay;
  final VoidCallback onEdit;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final bool hasBill = status.billOutstandingPaisa > 0;
    final Color dueColor = status.isOverdue
        ? AppColors.expenseRed
        : (hasBill && status.daysToDue <= 3
            ? const Color(0xFFD97706)
            : AppColors.textSecondary);

    return Container(
      key: Key('credit_card_${card.id}'),
      padding: const EdgeInsets.all(16),
      decoration: AppTheme.elevatedCardDecoration(radius: 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(name, style: Theme.of(context).textTheme.titleMedium),
          if (card.bankName.isNotEmpty)
            Text(card.bankName, style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 10),
          Row(
            children: <Widget>[
              Expanded(
                child: _Figure(
                  label: tr(s, 'বকেয়া (দায়)', 'Owed (liability)'),
                  value: money(status.owedPaisa),
                  color: AppColors.expenseRed,
                ),
              ),
              Expanded(
                child: _Figure(
                  label: tr(s, 'ব্যাংকের বাকি লিমিট', 'Bank limit left'),
                  value: money(status.availablePaisa),
                  color: AppColors.textPrimary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: LinearProgressIndicator(
              value: status.utilization,
              minHeight: 8,
              color: status.utilization > 0.8
                  ? AppColors.expenseRed
                  : AppColors.indigoStart,
              backgroundColor: AppColors.borderSubtle,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            '${tr(s, 'লিমিট', 'Limit')} ${money(card.creditLimitPaisa)}',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const Divider(height: 22),
          Text(
            '${tr(s, 'সর্বশেষ বিল', 'Last statement')} (${formatDate(status.lastStatement, locale)}): ${money(status.statementBalancePaisa)}',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 4),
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
                  hasBill
                      ? '${status.isOverdue ? tr(s, 'মেয়াদোত্তীর্ণ — ', 'Overdue — ') : ''}'
                          '${tr(s, 'বিল বাকি', 'Bill due')} ${money(status.billOutstandingPaisa)} · '
                          '${tr(s, 'শেষ তারিখ', 'by')} ${formatDate(status.dueDate, locale)}'
                      : '${tr(s, 'বিল পরিশোধিত', 'Bill settled')} · ${tr(s, 'পরের বিল', 'next statement')} ${formatDate(status.nextStatement, locale)}',
                  key: Key('card_bill_text_${card.id}'),
                  style: TextStyle(color: dueColor, fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
          if (hasBill)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                '${tr(s, 'পরের বিল', 'Next statement')}: ${formatDate(status.nextStatement, locale)}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          if (isHead) ...<Widget>[
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: <Widget>[
                FilledButton.icon(
                  key: Key('pay_bill_${card.id}'),
                  onPressed: busy ? null : onPay,
                  icon: const Icon(Icons.payments_outlined, size: 18),
                  label: Text(tr(s, 'বিল পরিশোধ', 'Pay bill')),
                ),
                OutlinedButton.icon(
                  key: Key('edit_card_${card.id}'),
                  onPressed: busy ? null : onEdit,
                  icon: const Icon(Icons.edit_outlined, size: 18),
                  label: Text(s.edit),
                ),
                OutlinedButton.icon(
                  key: Key('remove_card_${card.id}'),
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
