import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/models/accounting_models.dart';
import '../../core/money/paisa_formatter.dart';
import '../../core/supabase/supabase_client_provider.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/calculator.dart';
import '../../core/widgets/grouped_category_picker.dart';
import '../../core/widgets/split_payment_selector.dart';
import '../assets/account_card_colors.dart';
import '../dashboard/dashboard_provider.dart';
import '../onboarding/onboarding_repository.dart';
import '../transactions/quick_entry_sheet.dart';
import '../transactions/transactions_repository.dart';
import 'recurring_bill_models.dart';
import 'recurring_bill_repository.dart';

class RecurringBillsScreen extends ConsumerWidget {
  const RecurringBillsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AppLocale locale = ref.watch(appLocaleProvider);
    final AppStrings strings = AppStrings.of(locale);
    final bool bn = strings.isBengali;
    final bool hideBalances = ref.watch(privacyHideBalancesProvider);
    final ActiveFamilyContext? membership =
        ref.watch(currentMembershipProvider).value;
    final String symbol = membership?.family.currencySymbol ?? r'$';
    final FamilyLedgerMetadata? meta =
        ref.watch(familyLedgerMetadataProvider).value;
    final AsyncValue<List<RecurringBill>> billsAsync =
        ref.watch(recurringBillsProvider);

    final Map<String, FamilyAccount> accountById = <String, FamilyAccount>{
      for (final FamilyAccount a in meta?.accounts ?? const <FamilyAccount>[])
        a.id: a,
    };

    return Scaffold(
      backgroundColor: AppColors.canvasTop,
      appBar: AppBar(
        backgroundColor: AppColors.headerFill,
        systemOverlayStyle: SystemUiOverlayStyle.light,
        foregroundColor: Colors.white,
        elevation: 0,
        title: Text(
          bn ? 'রেকারিং বিল ও রিমাইন্ডার' : 'Recurring Bills',
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
      ),
      floatingActionButton: FloatingActionButton.extended(
        key: const Key('add_recurring_bill_fab'),
        backgroundColor: AppColors.brandFill,
        foregroundColor: Colors.white,
        icon: const Icon(Icons.add_rounded),
        label: Text(
          bn ? 'নতুন বিল' : 'Add bill',
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
        onPressed: membership == null || meta == null
            ? null
            : () => _openBillForm(context, ref, membership, meta),
      ),
      body: RefreshIndicator(
        color: AppColors.indigoStart,
        onRefresh: () async {
          ref.invalidate(familyLedgerMetadataProvider);
          final List<RecurringBill> _ =
              await ref.refresh(recurringBillsProvider.future);
        },
        child: billsAsync.when(
          loading: () => Center(
            child: CircularProgressIndicator(color: AppColors.indigoStart),
          ),
          error: (Object err, StackTrace _) => ListView(
            padding: const EdgeInsets.all(24),
            children: <Widget>[
              Text(
                bn
                    ? 'বিলগুলো লোড করা যায়নি। নিচে টেনে আবার চেষ্টা করুন।'
                    : 'Could not load recurring bills. Pull to retry.',
                textAlign: TextAlign.center,
                style: TextStyle(color: AppColors.expenseRed),
              ),
            ],
          ),
          data: (List<RecurringBill> bills) {
            if (bills.isEmpty) {
              return _EmptyBillsView(
                bn: bn,
                onAdd: membership == null || meta == null
                    ? null
                    : () => _openBillForm(context, ref, membership, meta),
              );
            }

            final DateTime today = DateTime.now();
            final List<({RecurringBill bill, RecurringBillStatus status})>
                unpaid = <({RecurringBill bill, RecurringBillStatus status})>[];
            final List<({RecurringBill bill, RecurringBillStatus status})>
                paid = <({RecurringBill bill, RecurringBillStatus status})>[];
            final List<RecurringBill> paused = <RecurringBill>[];

            int monthlyTotalPaisa = 0;
            int monthlyPaidPaisa = 0;

            for (final RecurringBill bill in bills) {
              if (!bill.isActive) {
                paused.add(bill);
                continue;
              }
              final RecurringBillStatus status =
                  computeRecurringBillStatus(bill, today);
              if (bill.frequency == RecurringFrequency.monthly) {
                monthlyTotalPaisa += bill.amountPaisa;
                if (status.isPaidThisCycle) {
                  monthlyPaidPaisa += bill.amountPaisa;
                }
              }
              if (status.isPaidThisCycle) {
                paid.add((bill: bill, status: status));
              } else {
                unpaid.add((bill: bill, status: status));
              }
            }

            unpaid.sort(
              (a, b) => a.status.daysUntilDue.compareTo(b.status.daysUntilDue),
            );
            paid.sort((a, b) => a.bill.dueDay.compareTo(b.bill.dueDay));

            return ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 100),
              children: <Widget>[
                if (monthlyTotalPaisa > 0) ...<Widget>[
                  _MonthlySummaryStrip(
                    totalPaisa: monthlyTotalPaisa,
                    paidPaisa: monthlyPaidPaisa,
                    unpaidCount: unpaid.length,
                    symbol: symbol,
                    locale: locale,
                    hideAmount: hideBalances,
                  ),
                  const SizedBox(height: 16),
                ],
                if (unpaid.isNotEmpty) ...<Widget>[
                  _SectionHeading(
                    icon: Icons.notifications_active_rounded,
                    color: AppColors.expenseRed,
                    title: bn
                        ? 'বকেয়া ও আসন্ন (${PaisaFormatter.toLocalizedDigits(unpaid.length.toString(), locale)})'
                        : 'Due & Upcoming (${unpaid.length})',
                  ),
                  const SizedBox(height: 8),
                  for (final item in unpaid) ...<Widget>[
                    _RecurringBillCard(
                      bill: item.bill,
                      status: item.status,
                      category: accountById[item.bill.categoryAccountId],
                      paymentAccount: accountById[item.bill.paymentAccountId],
                      symbol: symbol,
                      locale: locale,
                      hideAmount: hideBalances,
                      onPay: membership == null || meta == null
                          ? null
                          : () => _openPaySheet(
                              context,
                              ref,
                              item.bill,
                              membership,
                              meta,
                            ),
                      onEdit: membership == null || meta == null
                          ? null
                          : () => _openBillForm(
                              context,
                              ref,
                              membership,
                              meta,
                              editing: item.bill,
                            ),
                      onSkipThisMonth: () async {
                        await ref
                            .read(recurringBillRepositoryProvider)
                            .skipCurrentCycle(item.bill);
                        ref.invalidate(recurringBillsProvider);
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(
                                bn
                                    ? '✓ "${item.bill.title}" সামনের মাস থেকে চালু করা হয়েছে।'
                                    : '✓ "${item.bill.title}" moved to next cycle.',
                              ),
                            ),
                          );
                        }
                      },
                    ),
                    const SizedBox(height: 10),
                  ],
                  const SizedBox(height: 8),
                ],
                if (paid.isNotEmpty) ...<Widget>[
                  _SectionHeading(
                    icon: Icons.check_circle_rounded,
                    color: AppColors.incomeGreen,
                    title: bn
                        ? 'এই সাইকেলে পরিশোধিত (${PaisaFormatter.toLocalizedDigits(paid.length.toString(), locale)})'
                        : 'Paid This Cycle (${paid.length})',
                  ),
                  const SizedBox(height: 8),
                  for (final item in paid) ...<Widget>[
                    _RecurringBillCard(
                      bill: item.bill,
                      status: item.status,
                      category: accountById[item.bill.categoryAccountId],
                      paymentAccount: accountById[item.bill.paymentAccountId],
                      symbol: symbol,
                      locale: locale,
                      hideAmount: hideBalances,
                      onPay: membership == null || meta == null
                          ? null
                          : () => _openPaySheet(
                              context,
                              ref,
                              item.bill,
                              membership,
                              meta,
                            ),
                      onEdit: membership == null || meta == null
                          ? null
                          : () => _openBillForm(
                              context,
                              ref,
                              membership,
                              meta,
                              editing: item.bill,
                            ),
                      onSkipThisMonth: () async {
                        await ref
                            .read(recurringBillRepositoryProvider)
                            .skipCurrentCycle(item.bill);
                        ref.invalidate(recurringBillsProvider);
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(
                                bn
                                    ? '✓ "${item.bill.title}" সামনের মাস থেকে চালু করা হয়েছে।'
                                    : '✓ "${item.bill.title}" moved to next cycle.',
                              ),
                            ),
                          );
                        }
                      },
                    ),
                    const SizedBox(height: 10),
                  ],
                  const SizedBox(height: 8),
                ],
                if (paused.isNotEmpty) ...<Widget>[
                  _SectionHeading(
                    icon: Icons.pause_circle_outline_rounded,
                    color: AppColors.textSecondary,
                    title: bn
                        ? 'বিরতিতে থাকা (${PaisaFormatter.toLocalizedDigits(paused.length.toString(), locale)})'
                        : 'Paused (${paused.length})',
                  ),
                  const SizedBox(height: 8),
                  for (final RecurringBill bill in paused) ...<Widget>[
                    _PausedBillTile(
                      bill: bill,
                      symbol: symbol,
                      locale: locale,
                      hideAmount: hideBalances,
                      onResume: () async {
                        await ref
                            .read(recurringBillRepositoryProvider)
                            .updateBill(bill.copyWith(isActive: true));
                        ref.invalidate(recurringBillsProvider);
                      },
                      onEdit: membership == null || meta == null
                          ? null
                          : () => _openBillForm(
                              context,
                              ref,
                              membership,
                              meta,
                              editing: bill,
                            ),
                    ),
                    const SizedBox(height: 8),
                  ],
                ],
              ],
            );
          },
        ),
      ),
    );
  }

  Future<void> _openBillForm(
    BuildContext context,
    WidgetRef ref,
    ActiveFamilyContext membership,
    FamilyLedgerMetadata meta, {
    RecurringBill? editing,
  }) async {
    final bool? saved = await showBlurredModalSheet<bool>(
      context,
      child: _RecurringBillFormSheet(
        membership: membership,
        meta: meta,
        editing: editing,
      ),
    );
    if (saved == true) {
      ref.invalidate(recurringBillsProvider);
    }
  }

  Future<void> _openPaySheet(
    BuildContext context,
    WidgetRef ref,
    RecurringBill bill,
    ActiveFamilyContext membership,
    FamilyLedgerMetadata meta,
  ) async {
    final bool? paid = await showBlurredModalSheet<bool>(
      context,
      child: _PayRecurringBillSheet(
        bill: bill,
        membership: membership,
        meta: meta,
      ),
    );
    if (paid == true) {
      invalidateAfterRecurringBillPayment(ref);
      if (context.mounted) {
        final bool bn = ref.read(appLocaleProvider) == AppLocale.bn;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              bn
                  ? '${bill.title} সফলভাবে পরিশোধ করা হয়েছে!'
                  : '${bill.title} paid and posted to ledger!',
            ),
            backgroundColor: AppColors.brandFill,
          ),
        );
      }
    }
  }
}

class _MonthlySummaryStrip extends StatelessWidget {
  const _MonthlySummaryStrip({
    required this.totalPaisa,
    required this.paidPaisa,
    required this.unpaidCount,
    required this.symbol,
    required this.locale,
    required this.hideAmount,
  });

  final int totalPaisa;
  final int paidPaisa;
  final int unpaidCount;
  final String symbol;
  final AppLocale locale;
  final bool hideAmount;

  @override
  Widget build(BuildContext context) {
    final bool bn = locale == AppLocale.bn;
    final int remaining = (totalPaisa - paidPaisa).clamp(0, totalPaisa);
    final double ratio = totalPaisa > 0 ? (paidPaisa / totalPaisa).clamp(0, 1) : 0;

    String money(int p) => PaisaFormatter.format(
      p,
      symbol: symbol,
      locale: locale,
      hideAmount: hideAmount,
    );

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[AppColors.heroStart, AppColors.heroEnd],
        ),
        borderRadius: BorderRadius.circular(20),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: AppColors.shadowTint.withValues(alpha: 0.2),
            blurRadius: 14,
            offset: const Offset(0, 6),
          ),
        ],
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
                      bn ? 'মাসিক নির্ধারিত বিল' : 'Monthly recurring bills',
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.85),
                        fontSize: AppText.small,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      money(totalPaisa),
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: AppText.heading,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  unpaidCount == 0
                      ? (bn ? 'সব পরিশোধিত ✓' : 'All paid ✓')
                      : (bn
                          ? '${PaisaFormatter.toLocalizedDigits(unpaidCount.toString(), locale)}টি বাকি'
                          : '$unpaidCount due'),
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: AppText.small,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: LinearProgressIndicator(
              value: ratio,
              minHeight: 7,
              backgroundColor: Colors.white.withValues(alpha: 0.22),
              valueColor: const AlwaysStoppedAnimation<Color>(Colors.white),
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  bn ? 'পরিশোধিত: ${money(paidPaisa)}' : 'Paid: ${money(paidPaisa)}',
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.92),
                    fontSize: AppText.small,
                    fontWeight: FontWeight.w600,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  bn ? 'বাকি: ${money(remaining)}' : 'Left: ${money(remaining)}',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: AppText.small,
                    fontWeight: FontWeight.w700,
                  ),
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.end,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _SectionHeading extends StatelessWidget {
  const _SectionHeading({
    required this.icon,
    required this.color,
    required this.title,
  });

  final IconData icon;
  final Color color;
  final String title;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: <Widget>[
        Icon(icon, size: 18, color: color),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            title,
            style: TextStyle(
              fontSize: AppText.body,
              fontWeight: FontWeight.w700,
              color: AppColors.textPrimary,
            ),
          ),
        ),
      ],
    );
  }
}

class _RecurringBillCard extends StatelessWidget {
  const _RecurringBillCard({
    required this.bill,
    required this.status,
    required this.category,
    required this.paymentAccount,
    required this.symbol,
    required this.locale,
    required this.hideAmount,
    required this.onPay,
    required this.onEdit,
    this.onSkipThisMonth,
  });

  final RecurringBill bill;
  final RecurringBillStatus status;
  final FamilyAccount? category;
  final FamilyAccount? paymentAccount;
  final String symbol;
  final AppLocale locale;
  final bool hideAmount;
  final VoidCallback? onPay;
  final VoidCallback? onEdit;
  final VoidCallback? onSkipThisMonth;

  @override
  Widget build(BuildContext context) {
    final bool bn = locale == AppLocale.bn;
    String digits(int n) =>
        PaisaFormatter.toLocalizedDigits(n.toString(), locale);
    final String amountText = bill.isVariableAmount
        ? (bn ? 'ভেরিয়েবল বিল' : 'Variable')
        : PaisaFormatter.format(
            bill.amountPaisa,
            symbol: symbol,
            locale: locale,
            hideAmount: hideAmount,
          );

    final String statusLabel;
    final Color badgeBg;
    final Color badgeFg;
    if (status.isPaidThisCycle) {
      final DateTime? paidOn = bill.lastPaidOn;
      final String dateStr = paidOn == null
          ? ''
          : '${digits(paidOn.day)}/${digits(paidOn.month)}';
      statusLabel = bn ? 'পরিশোধিত ($dateStr)' : 'Paid ($dateStr)';
      badgeBg = AppColors.incomeSoft;
      badgeFg = AppColors.incomeGreen;
    } else if (status.isOverdue) {
      final int lateDays = -status.daysUntilDue;
      statusLabel = bn
          ? '${digits(lateDays)} দিন পেরিয়েছে'
          : '$lateDays day(s) overdue';
      badgeBg = AppColors.expenseSoft;
      badgeFg = AppColors.expenseRed;
    } else if (status.daysUntilDue == 0) {
      statusLabel = bn ? 'আজই শেষ দিন' : 'Due today';
      badgeBg = AppColors.warningSoft;
      badgeFg = AppColors.warningText;
    } else {
      statusLabel = bn
          ? '${digits(status.daysUntilDue)} দিন বাকি'
          : '${status.daysUntilDue} days left';
      badgeBg = AppColors.tealSoft;
      badgeFg = AppColors.indigoStart;
    }

    final String scheduleText;
    switch (bill.frequency) {
      case RecurringFrequency.weekly:
        scheduleText = bn
            ? 'প্রতি ${weekdayLabel(bill.dueDay, locale)}'
            : 'Every ${weekdayLabel(bill.dueDay, locale)}';
        break;
      case RecurringFrequency.monthly:
        scheduleText = bn
            ? 'প্রতি মাসের ${digits(bill.dueDay)} তারিখ'
            : 'Monthly · Day ${bill.dueDay}';
        break;
      case RecurringFrequency.yearly:
        scheduleText = bn
            ? 'বাৎসরিক · ${digits(bill.dueDay)}/${digits(bill.dueMonth ?? 1)}'
            : 'Yearly · ${bill.dueDay}/${bill.dueMonth ?? 1}';
        break;
    }

    final IconData catIcon = iconForSubCategory(
      name: category?.name ?? bill.title,
      group: category?.categoryGroup,
      accountType: AccountType.expense,
    );
    final Color catColor = colorForSubCategory(
      name: category?.name ?? bill.title,
      group: category?.categoryGroup,
      accountType: AccountType.expense,
    );

    return Container(
      decoration: BoxDecoration(
        color: AppColors.cardWhite,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: status.isOverdue
              ? AppColors.expenseRed.withValues(alpha: 0.35)
              : AppColors.borderSubtle,
        ),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: AppColors.navyHeader.withValues(alpha: 0.04),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: onEdit,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      color: catColor.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(catIcon, color: catColor, size: 22),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          bill.title,
                          style: TextStyle(
                            fontSize: AppText.title,
                            fontWeight: FontWeight.w700,
                            color: AppColors.textPrimary,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 3),
                        Text(
                          '$scheduleText${paymentAccount != null ? ' · ${paymentAccount!.name}' : ''}',
                          style: TextStyle(
                            fontSize: AppText.small,
                            color: AppColors.textSecondary,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: <Widget>[
                      Text(
                        amountText,
                        style: TextStyle(
                          fontSize: AppText.title,
                          fontWeight: FontWeight.w800,
                          color: AppColors.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: badgeBg,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          statusLabel,
                          style: TextStyle(
                            fontSize: AppText.caption,
                            fontWeight: FontWeight.w700,
                            color: badgeFg,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              if (!status.isPaidThisCycle) ...<Widget>[
                const SizedBox(height: 12),
                Row(
                  children: <Widget>[
                    OutlinedButton(
                      onPressed: onEdit,
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppColors.textSecondary,
                        side: BorderSide(color: AppColors.borderSubtle),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 10,
                        ),
                      ),
                      child: const Icon(Icons.edit_outlined, size: 17),
                    ),
                    if (onSkipThisMonth != null) ...<Widget>[
                      const SizedBox(width: 6),
                      OutlinedButton.icon(
                        key: Key('skip_recurring_bill_${bill.id}'),
                        onPressed: onSkipThisMonth,
                        style: OutlinedButton.styleFrom(
                          foregroundColor: AppColors.indigoStart,
                          side: BorderSide(color: AppColors.borderSubtle),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 10,
                          ),
                        ),
                        icon: const Icon(Icons.skip_next_rounded, size: 17),
                        label: Text(
                          bn ? 'সামনের মাসে' : 'Next month',
                          style: const TextStyle(
                            fontSize: AppText.small,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(width: 8),
                    Expanded(
                      child: FilledButton.icon(
                        key: Key('pay_recurring_bill_${bill.id}'),
                        onPressed: onPay,
                        style: FilledButton.styleFrom(
                          backgroundColor: status.isOverdue
                              ? AppColors.expenseFill
                              : AppColors.brandFill,
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                          padding: const EdgeInsets.symmetric(vertical: 10),
                        ),
                        icon: const Icon(Icons.bolt_rounded, size: 17),
                        label: Text(
                          bn ? 'পে করুন' : 'Pay now',
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: AppText.label,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _PausedBillTile extends StatelessWidget {
  const _PausedBillTile({
    required this.bill,
    required this.symbol,
    required this.locale,
    required this.hideAmount,
    required this.onResume,
    required this.onEdit,
  });

  final RecurringBill bill;
  final String symbol;
  final AppLocale locale;
  final bool hideAmount;
  final VoidCallback onResume;
  final VoidCallback? onEdit;

  @override
  Widget build(BuildContext context) {
    final bool bn = locale == AppLocale.bn;
    return Container(
      decoration: BoxDecoration(
        color: AppColors.cardWhite.withValues(alpha: 0.75),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.borderSubtle),
      ),
      child: ListTile(
        onTap: onEdit,
        title: Text(
          bill.title,
          style: TextStyle(
            fontWeight: FontWeight.w600,
            color: AppColors.textSecondary,
          ),
        ),
        subtitle: Text(
          bill.isVariableAmount
              ? (bn ? 'ভেরিয়েবল বিল' : 'Variable bill')
              : PaisaFormatter.format(
                  bill.amountPaisa,
                  symbol: symbol,
                  locale: locale,
                  hideAmount: hideAmount,
                ),
          style: TextStyle(fontSize: AppText.small, color: AppColors.textSecondary),
        ),
        trailing: TextButton(
          onPressed: onResume,
          child: Text(
            bn ? 'চালু করুন' : 'Resume',
            style: TextStyle(
              color: AppColors.indigoStart,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ),
    );
  }
}

class _EmptyBillsView extends StatelessWidget {
  const _EmptyBillsView({required this.bn, required this.onAdd});

  final bool bn;
  final VoidCallback? onAdd;

  @override
  Widget build(BuildContext context) {
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(24, 64, 24, 120),
      children: <Widget>[
        Center(
          child: Container(
            width: 72,
            height: 72,
            decoration: BoxDecoration(
              color: AppColors.indigoStart.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(22),
            ),
            child: Icon(
              Icons.event_repeat_rounded,
              size: 36,
              color: AppColors.indigoStart,
            ),
          ),
        ),
        const SizedBox(height: 16),
        Text(
          bn ? 'কোনো রেকারিং বিল সেট করা নেই' : 'No recurring bills yet',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: AppText.title,
            fontWeight: FontWeight.w800,
            color: AppColors.textPrimary,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          bn
              ? 'বাসা ভাড়া, বিদ্যুৎ/গ্যাস বিল, ইন্টারনেট, স্কুল ফি বা বুয়ার বেতন একবার সেট করে রাখুন — সময়মতো রিমাইন্ডার পাবেন এবং ১-ট্যাপেই এন্ট্রি দিতে পারবেন।'
              : 'Add rent, utility bills, internet, school fees, or monthly subscriptions once — get timely reminders and post them in 1 tap.',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: AppText.body,
            color: AppColors.textSecondary,
            height: 1.45,
          ),
        ),
        const SizedBox(height: 20),
        Center(
          child: FilledButton.icon(
            onPressed: onAdd,
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.brandFill,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ),
            icon: const Icon(Icons.add_rounded),
            label: Text(
              bn ? 'প্রথম বিল যোগ করুন' : 'Add your first bill',
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
        ),
      ],
    );
  }
}

class _PayRecurringBillSheet extends ConsumerStatefulWidget {
  const _PayRecurringBillSheet({
    required this.bill,
    required this.membership,
    required this.meta,
  });

  final RecurringBill bill;
  final ActiveFamilyContext membership;
  final FamilyLedgerMetadata meta;

  @override
  ConsumerState<_PayRecurringBillSheet> createState() =>
      _PayRecurringBillSheetState();
}

class _PayRecurringBillSheetState
    extends ConsumerState<_PayRecurringBillSheet> {
  late final TextEditingController _amountController;
  late final TextEditingController _noteController;
  final SplitPaymentController _splitController = SplitPaymentController();
  late String _paymentAccountId;
  late DateTime _entryDate;
  String? _attributedMemberId;
  bool _submitting = false;
  String? _error;

  late final List<FamilyAccount> _payAccounts;

  @override
  void initState() {
    super.initState();
    _amountController = TextEditingController(
      text: formatEditableSplitPaisa(widget.bill.amountPaisa),
    );
    _noteController = TextEditingController(
      text: (widget.bill.note != null && widget.bill.note!.trim().isNotEmpty)
          ? widget.bill.note!
          : widget.bill.title,
    );
    _entryDate = DateTime.now();
    _attributedMemberId = widget.membership.member.id;

    final List<FamilyAccount> rawPay = widget.meta.accounts
        .where(
          (FamilyAccount a) =>
              !a.isArchived &&
              ((a.accountType == AccountType.asset &&
                      (a.subtype == AccountSubtype.bank ||
                          a.subtype == AccountSubtype.mfs ||
                          a.subtype == AccountSubtype.cash)) ||
                  (a.accountType == AccountType.liability &&
                      a.subtype == AccountSubtype.creditCard)),
        )
        .toList();
    _payAccounts = sortAccountsBankMfsCash(rawPay);
    _paymentAccountId = _payAccounts.any(
            (FamilyAccount a) => a.id == widget.bill.paymentAccountId)
        ? widget.bill.paymentAccountId
        : (_payAccounts.firstOrNull?.id ?? widget.bill.paymentAccountId);

    _amountController.addListener(_onChanged);
    _splitController.addListener(_onChanged);
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _amountController.removeListener(_onChanged);
    _splitController.removeListener(_onChanged);
    _amountController.dispose();
    _noteController.dispose();
    _splitController.dispose();
    super.dispose();
  }

  int get _parsedAmountPaisa =>
      PaisaFormatter.parseToPaisa(_amountController.text) ?? 0;

  Future<void> _submit() async {
    final AppLocale locale = ref.read(appLocaleProvider);
    final AppStrings strings = AppStrings.of(locale);
    final bool bn = strings.isBengali;
    final int amountPaisa = _parsedAmountPaisa;
    if (amountPaisa <= 0) {
      setState(() {
        _error = bn ? 'সঠিক টাকার পরিমাণ লিখুন' : 'Enter a valid amount';
      });
      return;
    }

    List<FundingSplitInput>? splits;
    if (_splitController.isEnabled) {
      final ({String? error, List<FundingSplitInput>? splits}) splitResult =
          _splitController.validate(
        totalPaisa: amountPaisa,
        strings: strings,
      );
      if (splitResult.error != null) {
        setState(() => _error = splitResult.error);
        return;
      }
      splits = splitResult.splits;
    }

    setState(() {
      _submitting = true;
      _error = null;
    });

    try {
      await ref.read(recurringBillRepositoryProvider).payBill(
        bill: widget.bill,
        entryDate: _entryDate,
        overrideAmountPaisa: amountPaisa,
        overridePaymentAccountId:
            splits != null ? splits.first.accountId : _paymentAccountId,
        attributedMemberId: _attributedMemberId,
        note: _noteController.text,
        fundingSplits: splits,
      );
      if (mounted) {
        Navigator.of(context).pop(true);
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _submitting = false;
          _error = e.toString();
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final AppLocale locale = ref.watch(appLocaleProvider);
    final AppStrings strings = AppStrings.of(locale);
    final bool bn = strings.isBengali;
    final String symbol = widget.membership.family.currencySymbol;
    final double keyboardInset = MediaQuery.of(context).viewInsets.bottom;
    final double navInset = MediaQuery.of(context).viewPadding.bottom;
    final double bottomPad = (keyboardInset > 0 ? keyboardInset : navInset) + 18;

    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.90,
      ),
      child: Container(
        decoration: BoxDecoration(
          color: AppColors.cardWhite,
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: AppColors.borderSubtle,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 14),
            Row(
              children: <Widget>[
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        bn ? 'বিল পরিশোধ করুন' : 'Pay Recurring Bill',
                        style: TextStyle(
                          fontSize: AppText.title,
                          fontWeight: FontWeight.w800,
                          color: AppColors.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        widget.bill.title,
                        style: TextStyle(
                          fontSize: AppText.label,
                          color: AppColors.indigoStart,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  onPressed: () => Navigator.of(context).pop(false),
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
            const SizedBox(height: 14),
            TextField(
              key: const Key('pay_bill_amount_field'),
              controller: _amountController,
              autofocus: widget.bill.isVariableAmount,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(
                labelText: bn ? 'টাকার পরিমাণ ($symbol)' : 'Amount ($symbol)',
                hintText: widget.bill.isVariableAmount
                    ? (bn
                          ? 'এই মাসের বিলের পরিমাণ লিখুন'
                          : 'Enter this month\'s bill amount')
                    : null,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
                suffixIcon: CalculatorButton(
                  controller: _amountController,
                ),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    bn ? 'যে অ্যাকাউন্ট থেকে' : 'Pay from account',
                    style: TextStyle(
                      fontSize: AppText.label,
                      fontWeight: FontWeight.w700,
                      color: AppColors.textSecondary,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 8),
                if (_payAccounts.length >= 2)
                  SplitPaymentToggleButton(
                    isSplitEnabled: _splitController.isEnabled,
                    strings: strings,
                    onToggle: () {
                      if (_splitController.isEnabled) {
                        _splitController.disable();
                      } else {
                        _splitController.enable(
                          accounts: _payAccounts,
                          primaryAccountId: _paymentAccountId,
                          totalPaisa: _parsedAmountPaisa,
                        );
                      }
                    },
                  ),
              ],
            ),
            const SizedBox(height: 8),
            if (_splitController.isEnabled)
              SplitPaymentEditor(
                controller: _splitController,
                accounts: _payAccounts,
                totalPaisa: _parsedAmountPaisa,
                strings: strings,
                locale: locale,
                symbol: symbol,
              )
            else
              DropdownButtonFormField<String>(
                initialValue: _paymentAccountId,
                isExpanded: true,
                decoration: InputDecoration(
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 12,
                  ),
                ),
                items: _payAccounts
                    .map(
                      (FamilyAccount a) => DropdownMenuItem<String>(
                        value: a.id,
                        child: Text(
                          '${a.name} (${PaisaFormatter.format(a.balancePaisa, symbol: symbol, locale: locale)})',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    )
                    .toList(),
                onChanged: (String? v) {
                  if (v != null) setState(() => _paymentAccountId = v);
                },
              ),
            const SizedBox(height: 12),
            Row(
              children: <Widget>[
                Expanded(
                  child: TextField(
                    controller: _noteController,
                    decoration: InputDecoration(
                      labelText: bn ? 'নোট' : 'Note',
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  onPressed: () async {
                    final DateTime? picked = await showDatePicker(
                      context: context,
                      initialDate: _entryDate,
                      firstDate: DateTime(2020),
                      lastDate: DateTime.now().add(const Duration(days: 30)),
                    );
                    if (picked != null) setState(() => _entryDate = picked);
                  },
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 15,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  icon: const Icon(Icons.calendar_today_rounded, size: 16),
                  label: Text(
                    '${_entryDate.day}/${_entryDate.month}',
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
            if (_error != null) ...<Widget>[
              const SizedBox(height: 10),
              Text(
                _error!,
                style: TextStyle(
                  color: AppColors.expenseRed,
                  fontSize: AppText.label,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
                  ],
                ),
              ),
            ),
            Container(
              padding: EdgeInsets.fromLTRB(16, 10, 16, bottomPad),
              decoration: BoxDecoration(
                color: AppColors.cardWhite,
                border: Border(top: BorderSide(color: AppColors.borderSubtle)),
              ),
              child: FilledButton.icon(
                key: const Key('confirm_pay_recurring_bill_btn'),
                onPressed: _submitting ? null : _submit,
                style: FilledButton.styleFrom(
                  backgroundColor: AppColors.brandFill,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                icon: _submitting
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(Icons.check_circle_rounded),
                label: Text(
                  bn ? 'নিশ্চিত করুন ও পে করুন' : 'Confirm & Pay',
                  style: const TextStyle(
                    fontSize: AppText.title,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _RecurringBillFormSheet extends ConsumerStatefulWidget {
  const _RecurringBillFormSheet({
    required this.membership,
    required this.meta,
    this.editing,
  });

  final ActiveFamilyContext membership;
  final FamilyLedgerMetadata meta;
  final RecurringBill? editing;

  @override
  ConsumerState<_RecurringBillFormSheet> createState() =>
      _RecurringBillFormSheetState();
}

class _RecurringBillFormSheetState
    extends ConsumerState<_RecurringBillFormSheet> {
  static const List<({String bn, String en, List<String> keywords})> _presets =
      <({String bn, String en, List<String> keywords})>[
    (bn: 'বাসা ভাড়া', en: 'House Rent', keywords: <String>['বাসা', 'ভাড়া', 'ভাড়া', 'rent']),
    (bn: 'বিদ্যুৎ বিল', en: 'Electricity Bill', keywords: <String>['বিদ্যুৎ', 'electric']),
    (bn: 'গ্যাস বিল', en: 'Gas Bill', keywords: <String>['গ্যাস', 'gas']),
    (bn: 'ইন্টারনেট বিল', en: 'Internet Bill', keywords: <String>['ইন্টারনেট', 'ওয়াইফাই', 'internet', 'wifi']),
    (bn: 'স্কুল ফি', en: 'School Fee', keywords: <String>['স্কুল', 'টিউশন', 'school', 'tuition']),
    (bn: 'বুয়ার বেতন', en: 'Maid Salary', keywords: <String>['বুয়া', 'বুয়া', 'গৃহকর্মী', 'maid']),
    (bn: 'পানির বিল', en: 'Water Bill', keywords: <String>['পানি', 'water']),
  ];

  late final TextEditingController _titleController;
  late final TextEditingController _amountController;
  late final TextEditingController _noteController;

  late final List<FamilyAccount> _expenseCategories;
  late final List<FamilyAccount> _payAccounts;

  FamilyAccount? _selectedCategory;
  String? _selectedPaymentAccountId;
  RecurringFrequency _frequency = RecurringFrequency.monthly;
  int _dueDay = 1;
  int _dueMonth = 1;
  int _remindDaysBefore = 1;
  bool _isActive = true;
  bool _startFromNextCycle = false;
  bool _startToggleTouched = false;
  bool _submitting = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final RecurringBill? editing = widget.editing;
    _titleController = TextEditingController(text: editing?.title ?? '');
    _amountController = TextEditingController(
      text: editing != null ? formatEditableSplitPaisa(editing.amountPaisa) : '',
    );
    _noteController = TextEditingController(text: editing?.note ?? '');

    _expenseCategories = widget.meta.accounts
        .where(
          (FamilyAccount a) =>
              !a.isArchived && a.accountType == AccountType.expense,
        )
        .toList();
    _payAccounts = sortAccountsBankMfsCash(
      widget.meta.accounts
          .where(
            (FamilyAccount a) =>
                !a.isArchived &&
                ((a.accountType == AccountType.asset &&
                        (a.subtype == AccountSubtype.bank ||
                            a.subtype == AccountSubtype.mfs ||
                            a.subtype == AccountSubtype.cash)) ||
                    (a.accountType == AccountType.liability &&
                        a.subtype == AccountSubtype.creditCard)),
          )
          .toList(),
    );

    if (editing != null) {
      _selectedCategory = _expenseCategories
          .where((FamilyAccount a) => a.id == editing.categoryAccountId)
          .firstOrNull;
      _selectedPaymentAccountId = editing.paymentAccountId;
      _frequency = editing.frequency;
      _dueDay = editing.dueDay;
      _dueMonth = editing.dueMonth ?? 1;
      _remindDaysBefore = editing.remindDaysBefore;
      _isActive = editing.isActive;
    } else {
      _selectedCategory = _expenseCategories.firstOrNull;
      _selectedPaymentAccountId = _payAccounts.firstOrNull?.id;
      _dueDay = DateTime.now().day.clamp(1, 28);
    }
  }

  @override
  void dispose() {
    _titleController.dispose();
    _amountController.dispose();
    _noteController.dispose();
    super.dispose();
  }

  void _applyPreset(({String bn, String en, List<String> keywords}) preset, bool bn) {
    _titleController.text = bn ? preset.bn : preset.en;
    for (final FamilyAccount cat in _expenseCategories) {
      final String lower = cat.name.toLowerCase();
      if (preset.keywords.any((String k) => lower.contains(k.toLowerCase()))) {
        _selectedCategory = cat;
        break;
      }
    }
    setState(() {});
  }

  Future<void> _save() async {
    final bool bn = ref.read(appLocaleProvider) == AppLocale.bn;
    final String title = _titleController.text.trim();
    final String rawAmount = _amountController.text.trim();
    int amountPaisa = 0;
    if (title.isEmpty) {
      setState(() => _error = bn ? 'বিলের নাম লিখুন' : 'Enter a bill title');
      return;
    }
    if (rawAmount.isNotEmpty) {
      final int? parsed = PaisaFormatter.parseToPaisa(rawAmount);
      if (parsed == null || parsed < 0) {
        setState(
          () => _error = bn ? 'সঠিক পরিমাণ লিখুন' : 'Enter a valid amount',
        );
        return;
      }
      amountPaisa = parsed;
    }
    if (_selectedCategory == null || _selectedPaymentAccountId == null) {
      setState(() => _error = bn
          ? 'ক্যাটাগরি এবং অ্যাকাউন্ট নির্বাচন করুন'
          : 'Select category and payment account');
      return;
    }

    setState(() {
      _submitting = true;
      _error = null;
    });

    try {
      final RecurringBillRepository repo =
          ref.read(recurringBillRepositoryProvider);
      if (widget.editing != null) {
        await repo.updateBill(
          widget.editing!.copyWith(
            title: title,
            amountPaisa: amountPaisa,
            categoryAccountId: _selectedCategory!.id,
            paymentAccountId: _selectedPaymentAccountId!,
            frequency: _frequency,
            dueDay: _dueDay,
            dueMonth: _frequency == RecurringFrequency.yearly ? _dueMonth : null,
            clearDueMonth: _frequency != RecurringFrequency.yearly,
            remindDaysBefore: _remindDaysBefore,
            note: _noteController.text.trim(),
            clearNote: _noteController.text.trim().isEmpty,
            isActive: _isActive,
          ),
        );
      } else {
        await repo.createBill(
          familyId: widget.membership.family.id,
          title: title,
          amountPaisa: amountPaisa,
          categoryAccountId: _selectedCategory!.id,
          paymentAccountId: _selectedPaymentAccountId!,
          frequency: _frequency,
          dueDay: _dueDay,
          dueMonth: _frequency == RecurringFrequency.yearly ? _dueMonth : null,
          remindDaysBefore: _remindDaysBefore,
          note: _noteController.text.trim(),
          startFromNextCycle: _startFromNextCycle,
        );
      }
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _submitting = false;
          _error = e.toString();
        });
      }
    }
  }

  Future<void> _delete() async {
    final RecurringBill? editing = widget.editing;
    if (editing == null) return;
    setState(() => _submitting = true);
    try {
      await ref.read(recurringBillRepositoryProvider).deleteBill(editing.id);
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _submitting = false;
          _error = e.toString();
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final AppLocale locale = ref.watch(appLocaleProvider);
    final bool bn = locale == AppLocale.bn;
    final String symbol = widget.membership.family.currencySymbol;
    final double keyboardInset = MediaQuery.of(context).viewInsets.bottom;
    final double navInset = MediaQuery.of(context).viewPadding.bottom;
    final double bottomPad = (keyboardInset > 0 ? keyboardInset : navInset) + 18;

    String digits(int n) =>
        PaisaFormatter.toLocalizedDigits(n.toString(), locale);

    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.90,
      ),
      child: Container(
        decoration: BoxDecoration(
          color: AppColors.cardWhite,
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: AppColors.borderSubtle,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    widget.editing != null
                        ? (bn ? 'রেকারিং বিল এডিট' : 'Edit Recurring Bill')
                        : (bn ? 'নতুন রেকারিং বিল' : 'New Recurring Bill'),
                    style: TextStyle(
                      fontSize: AppText.title,
                      fontWeight: FontWeight.w800,
                      color: AppColors.textPrimary,
                    ),
                  ),
                ),
                if (widget.editing != null)
                  IconButton(
                    tooltip: bn ? 'ডিলিট' : 'Delete',
                    onPressed: _submitting ? null : _delete,
                    icon: Icon(
                      Icons.delete_outline_rounded,
                      color: AppColors.expenseRed,
                    ),
                  ),
                IconButton(
                  onPressed: () => Navigator.of(context).pop(false),
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
            if (widget.editing == null) ...<Widget>[
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: _presets.map((p) {
                  return ActionChip(
                    label: Text(
                      bn ? p.bn : p.en,
                      style: const TextStyle(fontSize: AppText.small),
                    ),
                    backgroundColor: AppColors.tealSoft,
                    side: BorderSide.none,
                    onPressed: () => _applyPreset(p, bn),
                  );
                }).toList(),
              ),
            ],
            const SizedBox(height: 12),
            TextField(
              key: const Key('recurring_bill_title_field'),
              controller: _titleController,
              decoration: InputDecoration(
                labelText: bn ? 'বিলের নাম' : 'Bill title',
                hintText: bn ? 'যেমন: বাসা ভাড়া, ইন্টারনেট বিল' : 'e.g. House Rent',
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('recurring_bill_amount_field'),
              controller: _amountController,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(
                labelText: bn
                    ? 'টাকার পরিমাণ ($symbol) — ঐচ্ছিক'
                    : 'Amount ($symbol) — Optional',
                helperText: bn
                    ? 'ফাঁকা রাখলে ভেরিয়েবল বিল হবে (পেমেন্টের সময় টাকা বসাবেন)'
                    : 'Leave blank for variable bills (enter amount when paying)',
                helperMaxLines: 2,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
                suffixIcon: CalculatorButton(
                  controller: _amountController,
                ),
              ),
            ),
            const SizedBox(height: 12),
            GroupedCategorySelectorField(
              selectedCategory: _selectedCategory,
              locale: locale,
              accountType: AccountType.expense,
              onTap: () async {
                final FamilyAccount? picked = await showGroupedCategoryPicker(
                  context,
                  categories: _expenseCategories,
                  selectedCategoryId: _selectedCategory?.id,
                  locale: locale,
                  accountType: AccountType.expense,
                );
                if (picked != null) {
                  setState(() => _selectedCategory = picked);
                }
              },
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              initialValue: _selectedPaymentAccountId,
              isExpanded: true,
              decoration: InputDecoration(
                labelText: bn ? 'ডিফল্ট পেমেন্ট অ্যাকাউন্ট' : 'Default payment account',
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
              items: _payAccounts
                  .map(
                    (FamilyAccount a) => DropdownMenuItem<String>(
                      value: a.id,
                      child: Text(a.name, overflow: TextOverflow.ellipsis),
                    ),
                  )
                  .toList(),
              onChanged: (String? v) =>
                  setState(() => _selectedPaymentAccountId = v),
            ),
            const SizedBox(height: 12),
            Row(
              children: <Widget>[
                Expanded(
                  child: DropdownButtonFormField<RecurringFrequency>(
                    initialValue: _frequency,
                    isExpanded: true,
                    decoration: InputDecoration(
                      labelText: bn ? 'ফ্রিকোয়েন্সি' : 'Frequency',
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    items: RecurringFrequency.values
                        .map(
                          (RecurringFrequency f) =>
                              DropdownMenuItem<RecurringFrequency>(
                            value: f,
                            child: Text(f.label(locale)),
                          ),
                        )
                        .toList(),
                    onChanged: (RecurringFrequency? v) {
                      if (v == null) return;
                      setState(() {
                        _frequency = v;
                        if (v == RecurringFrequency.weekly && _dueDay > 7) {
                          _dueDay = DateTime.now().weekday;
                        }
                      });
                    },
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: DropdownButtonFormField<int>(
                    initialValue: _frequency == RecurringFrequency.weekly
                        ? _dueDay.clamp(1, 7)
                        : _dueDay.clamp(1, 31),
                    isExpanded: true,
                    decoration: InputDecoration(
                      labelText: _frequency == RecurringFrequency.weekly
                          ? (bn ? 'বার' : 'Weekday')
                          : (bn ? 'তারিখ' : 'Due day'),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    items: _frequency == RecurringFrequency.weekly
                        ? List<DropdownMenuItem<int>>.generate(
                            7,
                            (int i) => DropdownMenuItem<int>(
                              value: i + 1,
                              child: Text(weekdayLabel(i + 1, locale)),
                            ),
                          )
                        : List<DropdownMenuItem<int>>.generate(
                            31,
                            (int i) => DropdownMenuItem<int>(
                              value: i + 1,
                              child: Text(
                                bn ? '${digits(i + 1)} তারিখ' : 'Day ${i + 1}',
                              ),
                            ),
                          ),
                    onChanged: (int? v) {
                      if (v != null) {
                        setState(() {
                          _dueDay = v;
                          if (widget.editing == null &&
                              !_startToggleTouched &&
                              _frequency == RecurringFrequency.monthly) {
                            _startFromNextCycle = v < DateTime.now().day;
                          }
                        });
                      }
                    },
                  ),
                ),
              ],
            ),
            if (_frequency == RecurringFrequency.yearly) ...<Widget>[
              const SizedBox(height: 12),
              DropdownButtonFormField<int>(
                initialValue: _dueMonth.clamp(1, 12),
                isExpanded: true,
                decoration: InputDecoration(
                  labelText: bn ? 'মাস' : 'Month',
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                items: List<DropdownMenuItem<int>>.generate(
                  12,
                  (int i) => DropdownMenuItem<int>(
                    value: i + 1,
                    child: Text(bn ? 'মাস ${digits(i + 1)}' : 'Month ${i + 1}'),
                  ),
                ),
                onChanged: (int? v) {
                  if (v != null) setState(() => _dueMonth = v);
                },
              ),
            ],
            const SizedBox(height: 12),
            DropdownButtonFormField<int>(
              initialValue: <int>[0, 1, 2, 3, 7].contains(_remindDaysBefore)
                  ? _remindDaysBefore
                  : 1,
              isExpanded: true,
              decoration: InputDecoration(
                labelText: bn ? 'রিমাইন্ডার' : 'Remind before',
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
              items: <int>[0, 1, 2, 3, 7]
                  .map(
                    (int d) => DropdownMenuItem<int>(
                      value: d,
                      child: Text(
                        d == 0
                            ? (bn ? 'শুধু নির্ধারিত দিনে' : 'On due date only')
                            : (bn
                                ? '${digits(d)} দিন আগে থেকে'
                                : '$d day(s) before'),
                      ),
                    ),
                  )
                  .toList(),
              onChanged: (int? v) {
                if (v != null) setState(() => _remindDaysBefore = v);
              },
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _noteController,
              decoration: InputDecoration(
                labelText: bn ? 'নোট (ঐচ্ছিক)' : 'Note (Optional)',
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
            ),
            if (widget.editing == null) ...<Widget>[
              const SizedBox(height: 8),
              Material(
                type: MaterialType.transparency,
                child: SwitchListTile.adaptive(
                  key: const Key('recurring_start_next_month_switch'),
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    bn ? 'সামনের মাস থেকে চালু করুন' : 'Start from next cycle',
                    style: const TextStyle(
                      fontSize: AppText.body,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  subtitle: Text(
                    bn
                        ? 'এই মাসের বিল ইতিমধ্যে দিয়ে থাকলে এটি চালু রাখুন (এই মাসে বকেয়া দেখাবে না)'
                        : 'Skip this cycle if already paid (no overdue alert this month)',
                    style: const TextStyle(fontSize: AppText.small),
                  ),
                  value: _startFromNextCycle,
                  activeThumbColor: AppColors.indigoStart,
                  onChanged: (bool v) => setState(() {
                    _startToggleTouched = true;
                    _startFromNextCycle = v;
                  }),
                ),
              ),
            ],
            if (widget.editing != null) ...<Widget>[
              const SizedBox(height: 8),
              SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                title: Text(
                  bn ? 'রিমাইন্ডার চালু রাখুন' : 'Active reminder',
                  style: const TextStyle(fontSize: AppText.body, fontWeight: FontWeight.w600),
                ),
                value: _isActive,
                activeThumbColor: AppColors.indigoStart,
                onChanged: (bool v) => setState(() => _isActive = v),
              ),
            ],
            if (_error != null) ...<Widget>[
              const SizedBox(height: 8),
              Text(
                _error!,
                style: TextStyle(
                  color: AppColors.expenseRed,
                  fontSize: AppText.label,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
                  ],
                ),
              ),
            ),
            Container(
              padding: EdgeInsets.fromLTRB(16, 10, 16, bottomPad),
              decoration: BoxDecoration(
                color: AppColors.cardWhite,
                border: Border(top: BorderSide(color: AppColors.borderSubtle)),
              ),
              child: FilledButton(
                key: const Key('save_recurring_bill_btn'),
                onPressed: _submitting ? null : _save,
                style: FilledButton.styleFrom(
                  backgroundColor: AppColors.brandFill,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                child: Text(
                  widget.editing != null
                      ? (bn ? 'আপডেট করুন' : 'Update Bill')
                      : (bn ? 'সেভ করুন' : 'Save Bill'),
                  style: const TextStyle(
                    fontSize: AppText.title,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
