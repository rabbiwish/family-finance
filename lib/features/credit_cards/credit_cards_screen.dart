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
import 'credit_card_emi_models.dart';
import 'credit_card_emi_repository.dart';
import 'credit_card_emi_sheets.dart';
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

  Future<void> _deleteEmi(CreditCardEmi emi, AppStrings s) async {
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        title: Text(tr(s, 'EMI প্ল্যান মুছবেন?', 'Delete EMI plan?')),
        content: Text(
          tr(
            s,
            '"${emi.title}" EMI ট্র্যাকার থেকে মুছে যাবে। আগে পোস্ট করা কিস্তির লেনদেন লেজারে অক্ষুণ্ণ থাকবে।',
            '"${emi.title}" will be removed from the EMI tracker. Previously posted installment entries stay in the ledger.',
          ),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(s.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(tr(s, 'মুছুন', 'Delete')),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _busy = true);
    try {
      await ref.read(creditCardEmiRepositoryProvider).deleteEmi(emi.id);
      invalidateAfterEmiMutation(ref);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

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
    final List<CreditCardEmi> allEmis =
        ref.watch(creditCardEmisProvider).value ?? const <CreditCardEmi>[];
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
              ref.invalidate(creditCardEmisProvider);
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
                      emis: allEmis,
                    );
                    final List<CreditCardEmi> cardEmis = allEmis
                        .where(
                          (CreditCardEmi e) =>
                              e.creditCardId == card.id && e.isActive,
                        )
                        .toList();
                    owedTotal += status.owedPaisa < 0 ? 0 : status.owedPaisa;
                    limitTotal += card.creditLimitPaisa;
                    cardWidgets
                      ..add(
                        _CardTile(
                          card: card,
                          name: acc?.name ?? card.bankName,
                          status: status,
                          cycleLines:
                              data.linesByAccount[card.accountId] ??
                              const <CardLine>[],
                          activeEmis: cardEmis,
                          isHead: isHead,
                          busy: _busy,
                          money: money,
                          s: s,
                          locale: locale,
                          onPay: (int? estBill) => showPayCardBillSheet(
                            context,
                            card: card,
                            cardName: acc?.name ?? card.bankName,
                            status: status,
                            estimatedBillPaisa: estBill,
                          ),
                          onAddEmi: () => showAddCreditCardEmiSheet(
                            context,
                            card: card,
                            cardName: acc?.name ?? card.bankName,
                          ),
                          onEditEmi: (CreditCardEmi emi) =>
                              showAddCreditCardEmiSheet(
                                context,
                                card: card,
                                cardName: acc?.name ?? card.bankName,
                                existingEmi: emi,
                              ),
                          onPostEmi: (CreditCardEmi emi) =>
                              showPostEmiInstallmentSheet(
                                context,
                                emi: emi,
                                cardName: acc?.name ?? card.bankName,
                                currencySymbol: symbol,
                              ),
                          onEarlySettleEmi: (CreditCardEmi emi) =>
                              showEarlySettleEmiSheet(
                                context,
                                emi: emi,
                                cardName: acc?.name ?? card.bankName,
                                currencySymbol: symbol,
                              ),
                          onDeleteEmi: (CreditCardEmi emi) =>
                              _deleteEmi(emi, s),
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
    required this.cycleLines,
    required this.activeEmis,
    required this.isHead,
    required this.busy,
    required this.money,
    required this.s,
    required this.locale,
    required this.onPay,
    required this.onAddEmi,
    required this.onEditEmi,
    required this.onPostEmi,
    required this.onEarlySettleEmi,
    required this.onDeleteEmi,
    required this.onEdit,
    required this.onRemove,
  });

  final CreditCard card;
  final String name;
  final CardStatus status;
  final List<CardLine> cycleLines;
  final List<CreditCardEmi> activeEmis;
  final bool isHead;
  final bool busy;
  final String Function(int) money;
  final AppStrings s;
  final AppLocale locale;
  final void Function(int? estimatedBillPaisa) onPay;
  final VoidCallback onAddEmi;
  final void Function(CreditCardEmi) onEditEmi;
  final void Function(CreditCardEmi) onPostEmi;
  final void Function(CreditCardEmi) onEarlySettleEmi;
  final void Function(CreditCardEmi) onDeleteEmi;
  final VoidCallback onEdit;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final bool hasBill = status.billOutstandingPaisa > 0;
    // Card ledger balance IS the total liability (regular spend + unbilled EMI principal).
    // EMI is a breakdown inside total liability — never added on top of it!
    final int totalLiabilityPaisa = status.owedPaisa < 0 ? 0 : status.owedPaisa;
    final int blockedEmiPaisa = activeEmis.fold<int>(
      0,
      (int sum, CreditCardEmi e) => sum + e.remainingPrincipalPaisa,
    );
    // Keep signed value so overpayment credit (totalLiability < blockedEmi) carries forward!
    final int signedNonEmiPaisa = totalLiabilityPaisa - blockedEmiPaisa;
    final int regularNonEmiPaisa = signedNonEmiPaisa > 0 ? signedNonEmiPaisa : 0;
    final int monthlyEmiPaisa = activeEmis.fold<int>(
      0,
      (int sum, CreditCardEmi e) => sum + e.monthlyInstallmentPaisa,
    );
    final int estimatedInterestPaisa = activeEmis.fold<int>(
      0,
      (int sum, CreditCardEmi e) => sum + e.defaultInterestPaisa,
    );
    final int rawEstimatedNextBill =
        signedNonEmiPaisa + monthlyEmiPaisa + estimatedInterestPaisa;
    final int estimatedNextBillPaisa =
        rawEstimatedNextBill > 0 ? rawEstimatedNextBill : 0;
    final int effectiveAvailablePaisa = card.creditLimitPaisa > 0
        ? (card.creditLimitPaisa - totalLiabilityPaisa)
            .clamp(0, card.creditLimitPaisa)
        : 0;
    final double effectiveUtilization = card.creditLimitPaisa > 0
        ? (totalLiabilityPaisa / card.creditLimitPaisa).clamp(0.0, 1.0)
        : 0.0;
    final Color dueColor = status.isOverdue
        ? AppColors.expenseRed
        : (hasBill && status.daysToDue <= 3
            ? AppColors.warningBright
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
                  label: tr(s, 'মোট দায়', 'Total owed'),
                  value: money(status.owedPaisa),
                  color: AppColors.expenseRed,
                ),
              ),
              if (blockedEmiPaisa > 0)
                Expanded(
                  child: _Figure(
                    label: tr(s, 'এর মধ্যে EMI', 'In EMI'),
                    value: money(blockedEmiPaisa),
                    color: AppColors.purpleText,
                  ),
                ),
              Expanded(
                child: _Figure(
                  label: tr(s, 'ব্যাংকের বাকি লিমিট', 'Bank limit left'),
                  value: money(effectiveAvailablePaisa),
                  color: AppColors.textPrimary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: LinearProgressIndicator(
              value: effectiveUtilization,
              minHeight: 8,
              color: effectiveUtilization > 0.8
                  ? AppColors.expenseRed
                  : AppColors.indigoStart,
              backgroundColor: AppColors.borderSubtle,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            blockedEmiPaisa > 0
                ? '${tr(s, 'নন-EMI খরচ', 'Regular spend')} ${money(regularNonEmiPaisa)} + EMI ${money(blockedEmiPaisa)} · ${tr(s, 'লিমিট', 'Limit')} ${money(card.creditLimitPaisa)}'
                : '${tr(s, 'লিমিট', 'Limit')} ${money(card.creditLimitPaisa)}',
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
          if (signedNonEmiPaisa != 0 || activeEmis.isNotEmpty) ...<Widget>[
            const SizedBox(height: 12),
            _UpcomingBillForecastCard(
              cardId: card.id,
              nextStatementDate: status.nextStatement,
              signedNonEmiPaisa: signedNonEmiPaisa,
              cycleLines: cycleLines,
              activeEmis: activeEmis,
              money: money,
              s: s,
              locale: locale,
            ),
          ],
          if (activeEmis.isNotEmpty) ...<Widget>[
            const Divider(height: 22),
            Text(
              tr(
                s,
                'চলমান EMI (${PaisaFormatter.toLocalizedDigits(activeEmis.length.toString(), locale)}টি)',
                'Active EMIs (${activeEmis.length})',
              ),
              style: Theme.of(context).textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w800,
                    color: AppColors.purpleText,
                  ),
            ),
            const SizedBox(height: 8),
            for (final CreditCardEmi emi in activeEmis)
              Container(
                key: Key('emi_card_${emi.id}'),
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.all(11),
                decoration: BoxDecoration(
                  color: AppColors.purpleSoft,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: AppColors.purpleText.withValues(alpha: 0.25),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: Text(
                            emi.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: AppText.label,
                              fontWeight: FontWeight.w800,
                              color: AppColors.textPrimary,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 2.5,
                          ),
                          decoration: BoxDecoration(
                            color: AppColors.purpleSoft,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            '${PaisaFormatter.toLocalizedDigits(emi.billedInstallments.toString(), locale)}/${PaisaFormatter.toLocalizedDigits(emi.totalInstallments.toString(), locale)} ${tr(s, 'কিস্তি', 'EMIs')}',
                            style: TextStyle(
                              fontSize: AppText.caption,
                              fontWeight: FontWeight.w800,
                              color: AppColors.purpleText,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: Text(
                            '${tr(s, 'মাসিক', 'Monthly')}: ${money(emi.monthlyInstallmentPaisa)}'
                            '${emi.defaultInterestPaisa > 0 ? ' + ${tr(s, 'সুদ', 'int')} ${money(emi.defaultInterestPaisa)}' : ''}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: AppText.caption,
                              fontWeight: FontWeight.w600,
                              color: AppColors.textSecondary,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          '${tr(s, 'বাকি', 'Left')}: ${money(emi.remainingPrincipalPaisa)}',
                          style: TextStyle(
                            fontSize: AppText.caption,
                            fontWeight: FontWeight.w700,
                            color: AppColors.purpleText,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(999),
                      child: LinearProgressIndicator(
                        value: emi.progressRatio,
                        minHeight: 6,
                        color: AppColors.purpleText,
                        backgroundColor: AppColors.purpleSoft,
                      ),
                    ),
                    if (isHead) ...<Widget>[
                      const SizedBox(height: 8),
                      Row(
                        children: <Widget>[
                          Expanded(
                            child: FilledButton(
                              key: Key('post_emi_${emi.id}'),
                              onPressed: busy ? null : () => onPostEmi(emi),
                              style: FilledButton.styleFrom(
                                backgroundColor: AppColors.brandFill,
                                padding: const EdgeInsets.symmetric(
                                  vertical: 8,
                                ),
                                minimumSize: Size.zero,
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(10),
                                ),
                              ),
                              child: Text(
                                '${tr(s, 'কিস্তি বিল করুন', 'Post EMI')} (${money(emi.monthlyInstallmentPaisa)})',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: AppText.small,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 4),
                          IconButton(
                            key: Key('early_settle_emi_${emi.id}'),
                            tooltip: tr(s, 'আগাম সেটেল', 'Early settle'),
                            visualDensity: VisualDensity.compact,
                            onPressed: busy
                                ? null
                                : () => onEarlySettleEmi(emi),
                            icon: Icon(
                              Icons.done_all_rounded,
                              size: 18,
                              color: AppColors.purpleText,
                            ),
                          ),
                          IconButton(
                            key: Key('edit_emi_${emi.id}'),
                            tooltip: tr(s, 'এডিট', 'Edit'),
                            visualDensity: VisualDensity.compact,
                            onPressed: busy ? null : () => onEditEmi(emi),
                            icon: Icon(
                              Icons.edit_outlined,
                              size: 18,
                              color: AppColors.indigoStart,
                            ),
                          ),
                          IconButton(
                            tooltip: tr(s, 'মুছুন', 'Delete'),
                            visualDensity: VisualDensity.compact,
                            onPressed: busy ? null : () => onDeleteEmi(emi),
                            icon: Icon(
                              Icons.delete_outline_rounded,
                              size: 18,
                              color: AppColors.expenseRed,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
          ],
          if (isHead) ...<Widget>[
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: <Widget>[
                FilledButton.icon(
                  key: Key('pay_bill_${card.id}'),
                  onPressed: busy ? null : () => onPay(estimatedNextBillPaisa),
                  icon: const Icon(Icons.payments_outlined, size: 18),
                  label: Text(tr(s, 'বিল পরিশোধ', 'Pay bill')),
                ),
                OutlinedButton.icon(
                  key: Key('add_emi_${card.id}'),
                  onPressed: busy ? null : onAddEmi,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.purpleText,
                    side: BorderSide(color: AppColors.purpleText),
                  ),
                  icon: const Icon(Icons.calendar_month_rounded, size: 17),
                  label: Text(tr(s, '+ EMI', '+ EMI')),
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

class _UpcomingBillForecastCard extends StatefulWidget {
  const _UpcomingBillForecastCard({
    required this.cardId,
    required this.nextStatementDate,
    required this.signedNonEmiPaisa,
    required this.cycleLines,
    required this.activeEmis,
    required this.money,
    required this.s,
    required this.locale,
  });

  final String cardId;
  final DateTime nextStatementDate;
  final int signedNonEmiPaisa;
  final List<CardLine> cycleLines;
  final List<CreditCardEmi> activeEmis;
  final String Function(int) money;
  final AppStrings s;
  final AppLocale locale;

  @override
  State<_UpcomingBillForecastCard> createState() =>
      _UpcomingBillForecastCardState();
}

class _UpcomingBillForecastCardState extends State<_UpcomingBillForecastCard> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final Set<String> emiSourceIds = widget.activeEmis
        .map((CreditCardEmi e) => e.sourceEntryId ?? '')
        .where((String id) => id.isNotEmpty)
        .toSet();

    final List<CardLine> nonEmiPurchases = widget.cycleLines
        .where(
          (CardLine l) =>
              l.creditPaisa > 0 &&
              l.txKind == 'EXPENSE' &&
              !emiSourceIds.contains(l.entryId),
        )
        .toList()
      ..sort((CardLine a, CardLine b) => b.date.compareTo(a.date));

    final int regularNonEmiPaisa =
        widget.signedNonEmiPaisa > 0 ? widget.signedNonEmiPaisa : 0;
    final int excessCreditPaisa =
        widget.signedNonEmiPaisa < 0 ? -widget.signedNonEmiPaisa : 0;

    final int listedPurchasesPaisa = nonEmiPurchases.fold<int>(
      0,
      (int sum, CardLine l) => sum + l.creditPaisa,
    );
    final int carriedBalancePaisa =
        (regularNonEmiPaisa - listedPurchasesPaisa)
            .clamp(0, regularNonEmiPaisa);

    final int monthlyEmiPaisa = widget.activeEmis.fold<int>(
      0,
      (int sum, CreditCardEmi e) => sum + e.monthlyInstallmentPaisa,
    );
    final int estimatedInterestPaisa = widget.activeEmis.fold<int>(
      0,
      (int sum, CreditCardEmi e) => sum + e.defaultInterestPaisa,
    );
    final int rawEstimatedBill =
        widget.signedNonEmiPaisa + monthlyEmiPaisa + estimatedInterestPaisa;
    final int estimatedBillPaisa = rawEstimatedBill > 0 ? rawEstimatedBill : 0;

    final String countDigits = PaisaFormatter.toLocalizedDigits(
      nonEmiPurchases.length.toString(),
      widget.locale,
    );
    final String emiCountDigits = PaisaFormatter.toLocalizedDigits(
      widget.activeEmis.length.toString(),
      widget.locale,
    );

    return Container(
      key: Key('upcoming_bill_forecast_${widget.cardId}'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.tealSoft,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.tealLine),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      tr(
                        widget.s,
                        'আসন্ন স্টেটমেন্টের সম্ভাব্য বিল',
                        'Estimated Next Statement Bill',
                      ),
                      style: TextStyle(
                        fontSize: AppText.label,
                        fontWeight: FontWeight.w800,
                        color: AppColors.indigoStart,
                      ),
                    ),
                    Text(
                      '${tr(widget.s, 'স্টেটমেন্ট তারিখ', 'Statement date')}: ${formatDate(widget.nextStatementDate, widget.locale)}',
                      style: TextStyle(
                        fontSize: AppText.caption,
                        color: AppColors.indigoStart,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Text(
                '~${widget.money(estimatedBillPaisa)}',
                key: Key('estimated_bill_total_${widget.cardId}'),
                style: TextStyle(
                  fontSize: AppText.title,
                  fontWeight: FontWeight.w900,
                  color: AppColors.indigoStart,
                ),
              ),
            ],
          ),
          Divider(height: 16, color: AppColors.tealLine),
          InkWell(
            key: Key('toggle_non_emi_spend_${widget.cardId}'),
            borderRadius: BorderRadius.circular(8),
            onTap: () => setState(() => _expanded = !_expanded),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      nonEmiPurchases.isNotEmpty
                          ? tr(
                              widget.s,
                              'EMI-ব্যতীত সাধারণ খরচ ($countDigitsটি)',
                              'Non-EMI regular spend ($countDigits)',
                            )
                          : tr(
                              widget.s,
                              'EMI-ব্যতীত সাধারণ খরচ',
                              'Non-EMI regular spend',
                            ),
                      style: TextStyle(
                        fontSize: AppText.small,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textPrimary,
                      ),
                    ),
                  ),
                  Text(
                    widget.money(regularNonEmiPaisa),
                    style: TextStyle(
                      fontSize: AppText.label,
                      fontWeight: FontWeight.w800,
                      color: AppColors.warningBright,
                    ),
                  ),
                  const SizedBox(width: 2),
                  Icon(
                    _expanded
                        ? Icons.keyboard_arrow_up_rounded
                        : Icons.keyboard_arrow_down_rounded,
                    size: 18,
                    color: AppColors.indigoStart,
                  ),
                ],
              ),
            ),
          ),
          if (_expanded) ...<Widget>[
            const SizedBox(height: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: AppColors.cardWhite,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: AppColors.tealSoft),
              ),
              child: Column(
                children: <Widget>[
                  for (final CardLine line in nonEmiPurchases)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 3),
                      child: Row(
                        children: <Widget>[
                          Expanded(
                            child: Text(
                              '${formatDate(line.date, widget.locale)} · '
                              '${line.description.trim().isNotEmpty ? line.description.trim() : tr(widget.s, 'কার্ড খরচ', 'Card spend')}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: AppText.caption,
                                color: AppColors.textPrimary,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            widget.money(line.creditPaisa),
                            style: TextStyle(
                              fontSize: AppText.small,
                              fontWeight: FontWeight.w800,
                              color: AppColors.textPrimary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  if (carriedBalancePaisa > 0)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 3),
                      child: Row(
                        children: <Widget>[
                          Expanded(
                            child: Text(
                              tr(
                                widget.s,
                                'পূর্ববর্তী / অবশিষ্ট ব্যালেন্স',
                                'Prior / carried balance',
                              ),
                              style: TextStyle(
                                fontSize: AppText.caption,
                                color: AppColors.textSecondary,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            widget.money(carriedBalancePaisa),
                            style: TextStyle(
                              fontSize: AppText.small,
                              fontWeight: FontWeight.w700,
                              color: AppColors.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  if (nonEmiPurchases.isEmpty && carriedBalancePaisa == 0)
                    Text(
                      tr(
                        widget.s,
                        'এই মাসে EMI-ব্যতীত কোনো সাধারণ খরচ নেই।',
                        'No non-EMI regular spending in this cycle.',
                      ),
                      style: TextStyle(
                        fontSize: AppText.caption,
                        color: AppColors.textSecondary,
                      ),
                    ),
                ],
              ),
            ),
          ],
          if (monthlyEmiPaisa > 0) ...<Widget>[
            const SizedBox(height: 5),
            Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    tr(
                      widget.s,
                      'এই মাসের EMI কিস্তি ($emiCountDigitsটি)',
                      'Monthly EMI installments ($emiCountDigits)',
                    ),
                    style: TextStyle(
                      fontSize: AppText.small,
                      fontWeight: FontWeight.w600,
                      color: AppColors.textPrimary,
                    ),
                  ),
                ),
                Text(
                  widget.money(monthlyEmiPaisa),
                  style: TextStyle(
                    fontSize: AppText.label,
                    fontWeight: FontWeight.w800,
                    color: AppColors.purpleText,
                  ),
                ),
              ],
            ),
          ],
          if (excessCreditPaisa > 0) ...<Widget>[
            const SizedBox(height: 5),
            Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    tr(
                      widget.s,
                      'অতিরিক্ত পেমেন্ট ক্রেডিট (অগ্রিম)',
                      'Excess payment credit (carried)',
                    ),
                    style: TextStyle(
                      fontSize: AppText.small,
                      fontWeight: FontWeight.w700,
                      color: AppColors.incomeGreen,
                    ),
                  ),
                ),
                Text(
                  '-${widget.money(excessCreditPaisa)}',
                  style: TextStyle(
                    fontSize: AppText.label,
                    fontWeight: FontWeight.w800,
                    color: AppColors.incomeGreen,
                  ),
                ),
              ],
            ),
          ],
          if (estimatedInterestPaisa > 0) ...<Widget>[
            const SizedBox(height: 5),
            Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    tr(widget.s, 'সম্ভাব্য EMI সুদ', 'Estimated EMI interest'),
                    style: TextStyle(
                      fontSize: AppText.small,
                      fontWeight: FontWeight.w600,
                      color: AppColors.textPrimary,
                    ),
                  ),
                ),
                Text(
                  widget.money(estimatedInterestPaisa),
                  style: TextStyle(
                    fontSize: AppText.label,
                    fontWeight: FontWeight.w800,
                    color: AppColors.expenseRed,
                  ),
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
