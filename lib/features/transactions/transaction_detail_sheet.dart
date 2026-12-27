import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/models/accounting_models.dart';
import '../../core/money/paisa_formatter.dart';
import '../../core/supabase/supabase_client_provider.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/category_icon_resolver.dart';
import '../credit_cards/credit_card_emi_models.dart';
import '../credit_cards/credit_card_emi_repository.dart';
import '../credit_cards/credit_card_emi_sheets.dart';
import '../credit_cards/credit_card_models.dart';
import '../credit_cards/credit_card_repository.dart';
import '../comments/entry_comments_section.dart';
import '../dues/bill_share.dart';
import '../dues/dues_models.dart';
import '../dues/dues_repository.dart';
import '../dues/dues_sheets.dart';
import '../dashboard/dashboard_provider.dart';
import '../onboarding/onboarding_repository.dart';
import '../receipts/receipt_models.dart';
import '../receipts/receipt_repository.dart';
import '../receipts/receipt_vault_screen.dart';
import '../planning/planning_repository.dart';
import '../investments/investment_sheets.dart' show plainAmount, tr;
import '../reports/reports_repository.dart';
import 'quick_entry_sheet.dart';
import 'transactions_repository.dart';

/// Shared pastel badge style for a [TxKind] in ledger rows and detail sheets.
({Color bg, Color fg, IconData icon}) txKindVisualStyle(TxKind kind) {
  switch (kind) {
    case TxKind.income:
      return (
        bg: AppColors.incomeSoft,
        fg: AppColors.incomeGreen,
        icon: Icons.arrow_downward_rounded,
      );
    case TxKind.expense:
      return (
        bg: AppColors.expenseSoft,
        fg: AppColors.expenseRed,
        icon: Icons.arrow_upward_rounded,
      );
    case TxKind.transfer:
    case TxKind.loanBorrow:
    case TxKind.loanRepayment:
      return (
        bg: AppColors.transferSoft,
        fg: AppColors.transferBlue,
        icon: Icons.swap_horiz_rounded,
      );
    case TxKind.openingBalance:
    case TxKind.revaluation:
      return (
        bg: AppColors.purpleSoft,
        fg: AppColors.indigoStart,
        icon: Icons.auto_graph_rounded,
      );
  }
}

/// Finds the `categoryGroup` for an expense/income [entry] from [accounts],
/// using NFC-normalized name matching when category accounts are available.
String? findCategoryGroupForEntry(
  JournalEntrySummary entry,
  List<FamilyAccount> accounts,
) {
  if (entry.txKind != TxKind.expense && entry.txKind != TxKind.income) {
    return null;
  }
  final AccountType targetType = entry.txKind == TxKind.expense
      ? AccountType.expense
      : AccountType.income;
  final String targetName =
      normalizeCategorySearchText(entry.primaryAccountName);
  if (targetName.isEmpty) {
    return null;
  }
  for (final FamilyAccount acc in accounts) {
    if (acc.accountType == targetType &&
        acc.subtype == AccountSubtype.category &&
        normalizeCategorySearchText(acc.name) == targetName) {
      return acc.categoryGroup;
    }
  }
  return null;
}

/// Resolves the pastel circular badge style for [entry], using sub-category
/// specific icons/colors for [TxKind.expense] and [TxKind.income], while
/// keeping distinct icons for Transfer, Loan, Opening Balance, and Revaluation.
({Color bg, Color fg, IconData icon}) txEntryVisualStyle(
  JournalEntrySummary entry, {
  String? categoryGroup,
}) {
  if (entry.txKind == TxKind.expense || entry.txKind == TxKind.income) {
    final AccountType categoryType = entry.txKind == TxKind.expense
        ? AccountType.expense
        : AccountType.income;
    final Color subColor = colorForSubCategory(
      name: entry.primaryAccountName,
      group: categoryGroup,
      accountType: categoryType,
    );
    return (
      bg: subColor.withValues(alpha: 0.14),
      fg: subColor,
      icon: iconForSubCategory(
        name: entry.primaryAccountName,
        group: categoryGroup,
        accountType: categoryType,
      ),
    );
  }
  return txKindVisualStyle(entry.txKind);
}

/// Formats an entry's signed/prefixed amount string and semantic color.
({String text, Color color}) formatTransactionAmount(
  JournalEntrySummary entry, {
  required String symbol,
  required AppLocale locale,
  bool hideAmount = false,
}) {
  if (hideAmount) {
    return (
      text: PaisaFormatter.format(
        entry.amountPaisa,
        symbol: symbol,
        locale: locale,
        hideAmount: true,
      ),
      color: AppColors.textSecondary,
    );
  }

  final String baseAmount = PaisaFormatter.format(
    entry.amountPaisa,
    symbol: symbol,
    locale: locale,
  );
  switch (entry.txKind) {
    case TxKind.expense:
      return (text: '-$baseAmount', color: AppColors.expenseRed);
    case TxKind.income:
      return (text: '+$baseAmount', color: AppColors.incomeGreen);
    case TxKind.transfer:
    case TxKind.loanBorrow:
    case TxKind.loanRepayment:
    case TxKind.openingBalance:
    case TxKind.revaluation:
      return (text: '⇄ $baseAmount', color: AppColors.indigoStart);
  }
}

/// Opens the blurred rounded Transaction Detail bottom sheet for [entry].
Future<bool?> showTransactionDetailSheet(
  BuildContext context, {
  required JournalEntrySummary entry,
}) {
  return showBlurredModalSheet<bool>(
    context,
    child: TransactionDetailSheet(entry: entry),
  );
}

/// Displays full details of a [JournalEntrySummary] with role- and lock-gated
/// Edit (Void + Replace) and Void actions.
class TransactionDetailSheet extends ConsumerStatefulWidget {
  const TransactionDetailSheet({super.key, required this.entry});

  final JournalEntrySummary entry;

  @override
  ConsumerState<TransactionDetailSheet> createState() =>
      _TransactionDetailSheetState();
}

class _TransactionDetailSheetState
    extends ConsumerState<TransactionDetailSheet> {
  bool _isVoiding = false;

  /// Kept across retries so a lost reply never lends the money twice.
  final String _convertTxId = const Uuid().v4();
  String? _errorMessage;

  String _kindLabel(TxKind kind, AppStrings strings) {
    switch (kind) {
      case TxKind.expense:
        return strings.filterExpense;
      case TxKind.income:
        return strings.filterIncome;
      case TxKind.transfer:
        return strings.filterTransfer;
      case TxKind.loanBorrow:
        return strings.loanBorrow;
      case TxKind.loanRepayment:
        return strings.loanRepay;
      case TxKind.openingBalance:
        return strings.openingBalanceLabel;
      case TxKind.revaluation:
        return strings.isBengali ? 'মূল্য পুনর্মূল্যায়ন' : 'Asset Revaluation';
    }
  }

  String? _transferSubtypeLabel(
    TransferSubtype? subtype,
    AppStrings strings,
  ) {
    if (subtype == null) {
      return null;
    }
    switch (subtype) {
      case TransferSubtype.memberTransfer:
        return strings.isBengali ? 'সদস্য ট্রান্সফার' : 'Member Transfer';
      case TransferSubtype.selfTransfer:
        return strings.isBengali ? 'নিজস্ব ট্রান্সফার' : 'Self Transfer';
      case TransferSubtype.savingsContribution:
        return strings.isBengali ? 'সঞ্চয়ে জমা' : 'Savings Contribution';
      case TransferSubtype.assetPurchase:
        return strings.isBengali ? 'সম্পদ ক্রয়' : 'Asset Purchase';
      case TransferSubtype.creditCardPayment:
        return strings.isBengali ? 'কার্ড বিল পরিশোধ' : 'Credit Card Payment';
      case TransferSubtype.personalDue:
        return strings.isBengali ? 'ধার-দেনা' : 'Personal dues';
    }
  }

  String _formatDate(DateTime date, AppStrings strings, AppLocale locale) {
    final String day =
        PaisaFormatter.toLocalizedDigits(date.day.toString(), locale);
    final String year =
        PaisaFormatter.toLocalizedDigits(date.year.toString(), locale);
    return '$day ${strings.monthName(date.month)} $year';
  }

  String _disabledReason({
    required JournalEntrySummary entry,
    required FamilyMember me,
    required DateTime? maxLockedMonthEnd,
    required AppStrings strings,
  }) {
    if (entry.status == EntryStatus.voided) {
      return strings.isBengali
          ? 'এই এন্ট্রিটি ইতিমধ্যেই বাতিল (Void) করা হয়েছে'
          : 'This entry has already been voided';
    }
    if (maxLockedMonthEnd != null) {
      final DateTime entryDay = DateTime(
        entry.entryDate.year,
        entry.entryDate.month,
        entry.entryDate.day,
      );
      final DateTime lockDay = DateTime(
        maxLockedMonthEnd.year,
        maxLockedMonthEnd.month,
        maxLockedMonthEnd.day,
      );
      if (!entryDay.isAfter(lockDay)) {
        return strings.isBengali
            ? 'এই মাসটি লক করা থাকায় এন্ট্রি পরিবর্তন করা যাবে না'
            : 'This month is locked; entries cannot be edited or voided';
      }
    }
    if (me.role == MemberRole.member && entry.createdByMemberId != me.id) {
      return strings.isBengali
          ? 'শুধুমাত্র পরিবারের প্রধান অন্য সদস্যের এন্ট্রি এডিট বা বাতিল করতে পারবেন'
          : 'Only the family head can edit or void another member\'s entry';
    }
    return strings.isBengali
        ? 'সদস্যদের ২৪ ঘণ্টার এডিট সময়সীমা শেষ হয়েছে—সংশোধনের জন্য প্রধানকে বলুন'
        : 'The 24-hour member edit window has expired; ask the head to edit';
  }

  Future<void> _confirmAndVoid(AppStrings strings) async {
    if (_isVoiding) {
      return;
    }

    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) {
        return AlertDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(22),
          ),
          title: Text(
            strings.isBengali
                ? 'লেনদেন বাতিল (Void) করবেন?'
                : 'Void this transaction?',
          ),
          content: Text(
            strings.isBengali
                ? 'বাতিল করলে এই লেনদেনের হিসাব ব্যালেন্স ও রিপোর্ট থেকে বাদ যাবে, তবে অডিট রেকর্ড সংরক্ষিত থাকবে।'
                : 'Voiding reverses this transaction from balances and reports while keeping the audit trail intact.',
          ),
          actions: <Widget>[
            TextButton(
              key: const Key('cancel_void_button'),
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: Text(strings.cancel),
            ),
            FilledButton(
              key: const Key('confirm_void_button'),
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.expenseFill,
                minimumSize: const Size(110, 42),
              ),
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: Text(strings.voidAction),
            ),
          ],
        );
      },
    );

    if (confirmed != true || !mounted) {
      return;
    }

    setState(() {
      _isVoiding = true;
      _errorMessage = null;
    });

    try {
      await ref.read(transactionsRepositoryProvider).voidOrReplaceTransaction(
            entryId: widget.entry.id,
          );
      ref.invalidate(dashboardSummaryProvider);
      ref.invalidate(transactionsListProvider);
      ref.invalidate(familyLedgerMetadataProvider);
      ref.invalidate(monthlyReportProvider);
      ref.invalidate(periodReportProvider);
      ref.invalidate(duesProvider);
      ref.invalidate(dueHistoryProvider);
      ref.invalidate(monthlyBudgetsProvider);
      ref.invalidate(projectsOverviewProvider);
      if (mounted) {
        Navigator.of(context).pop(true);
      }
    } catch (error) {
      if (!mounted) {
        return;
      }
      final String msg = error is PostgrestException
          ? error.message
          : error.toString();
      setState(() {
        _isVoiding = false;
        _errorMessage = msg.contains('MONTH_LOCKED')
            ? (strings.isBengali
                ? 'মাস লক থাকায় বাতিল করা যায়নি'
                : 'Month is locked and cannot be voided')
            : strings.genericError;
      });
    }
  }

  void _openEditSheet() {
    final BuildContext navigatorContext = Navigator.of(context).context;
    if (widget.entry.transferSubtype == TransferSubtype.personalDue) {
      _openDueEdit(navigatorContext);
      return;
    }
    Navigator.of(context).pop(false);
    showQuickEntrySheet(navigatorContext, editingEntry: widget.entry);
  }

  /// "এটা ধারে ছিল": all or part of the expense becomes money lent to the
  /// chosen person.
  Future<void> _convertToLoan(AppStrings s) async {
    if (_isVoiding) {
      return;
    }
    final DueContact? person = await showLendPersonPicker(context);
    if (person == null || !mounted) {
      return;
    }
    final int? lent = await showDialog<int>(
      context: context,
      builder: (BuildContext _) => _ConvertToLoanDialog(
        personName: person.name,
        billPaisa: widget.entry.amountPaisa,
        symbol:
            ref.read(currentMembershipProvider).value?.family.currencySymbol ??
            r'$',
        strings: s,
      ),
    );
    if (lent == null || !mounted) {
      return;
    }
    setState(() {
      _isVoiding = true;
      _errorMessage = null;
    });
    try {
      await ref
          .read(duesRepositoryProvider)
          .convertExpense(
            entryId: widget.entry.id,
            clientTxId: _convertTxId,
            contactId: person.id,
            lentPaisa: lent < widget.entry.amountPaisa ? lent : null,
          );
      if (!mounted) {
        return;
      }
      invalidateAfterDueMutation(ref);
      ref.invalidate(monthlyBudgetsProvider);
      Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _isVoiding = false;
          _errorMessage = mapDueError(e, s);
        });
      }
    }
  }

  /// ধার-দেনা entries are edited with their own form (same person and action).
  Future<void> _openDueEdit(BuildContext navigatorContext) async {
    final AppStrings s = AppStrings.of(ref.read(appLocaleProvider));
    try {
      final DuesRepository repo = ref.read(duesRepositoryProvider);
      final String? contactId = await repo.contactIdForEntry(widget.entry.id);
      if (contactId == null) {
        throw StateError('CONTACT_NOT_FOUND');
      }
      final DuesSummary dues = await ref.refresh(duesProvider.future);
      final DueContact contact =
          dues.contacts.firstWhere((DueContact c) => c.id == contactId);
      final List<DueHistoryItem> items =
          await ref.refresh(dueHistoryProvider(contactId).future);
      final DueHistoryItem item = items.firstWhere(
        (DueHistoryItem h) => h.entryId == widget.entry.id,
      );
      if (!mounted || !navigatorContext.mounted) {
        return;
      }
      Navigator.of(context).pop(false);
      await showDueEntrySheet(
        navigatorContext,
        contact: contact,
        action: item.action,
        editing: item,
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(mapDueError(e, s))));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final AppLocale locale = ref.watch(appLocaleProvider);
    final AppStrings strings = AppStrings.of(locale);
    final ActiveFamilyContext? membership =
        ref.watch(currentMembershipProvider).value;
    final AsyncValue<FamilyLedgerMetadata> metadataAsync =
        ref.watch(familyLedgerMetadataProvider);

    final String symbol = membership?.family.currencySymbol ?? r'$';
    final List<FamilyAccount> accounts =
        metadataAsync.value?.accounts ?? const <FamilyAccount>[];
    final style = txEntryVisualStyle(
      widget.entry,
      categoryGroup: findCategoryGroupForEntry(widget.entry, accounts),
    );
    final amountDisplay = formatTransactionAmount(
      widget.entry,
      symbol: symbol,
      locale: locale,
    );
    final String? subtypeLabel =
        _transferSubtypeLabel(widget.entry.transferSubtype, strings);

    final FamilyMember? me = membership?.member;
    final DateTime? maxLockedMonthEnd = metadataAsync.value?.maxLockedMonthEnd;
    final bool canEditOrVoid = me != null &&
        metadataAsync.hasValue &&
        canMemberEditOrVoid(
          entry: widget.entry,
          me: me,
          maxLockedMonthEnd: maxLockedMonthEnd,
        );
    final bool supportsQuickEdit =
        widget.entry.txKind != TxKind.openingBalance &&
            widget.entry.txKind != TxKind.revaluation;

    // Detect if this entry was paid via a Credit Card (EXPENSE or reclassified
    // Deferred EMI TRANSFER) so we can show Convert-to-EMI or EMI status badge.
    FamilyAccount? creditCardAccount;
    CreditCard? matchedCreditCard;
    CreditCardEmi? linkedEmi;
    if ((widget.entry.txKind == TxKind.expense ||
            widget.entry.txKind == TxKind.transfer) &&
        widget.entry.status == EntryStatus.posted) {
      for (final FamilyAccount acc in accounts) {
        if (acc.subtype == AccountSubtype.creditCard &&
            (acc.name == widget.entry.secondaryAccountName ||
                acc.name == widget.entry.primaryAccountName ||
                widget.entry.fundingSplits.any(
                  (FundingSplitDetail sp) => sp.accountId == acc.id,
                ))) {
          creditCardAccount = acc;
          break;
        }
      }
      if (creditCardAccount != null) {
        final List<CreditCard> cards =
            ref.watch(creditCardsProvider).value?.cards ?? const <CreditCard>[];
        for (final CreditCard c in cards) {
          if (c.accountId == creditCardAccount.id) {
            matchedCreditCard = c;
            break;
          }
        }
        if (matchedCreditCard != null) {
          final List<CreditCardEmi> emis =
              ref.watch(creditCardEmisProvider).value ??
                  const <CreditCardEmi>[];
          for (final CreditCardEmi e in emis) {
            if (e.sourceEntryId == widget.entry.id ||
                (e.creditCardId == matchedCreditCard.id &&
                    e.principalPaisa == widget.entry.amountPaisa)) {
              linkedEmi = e;
              break;
            }
          }
        }
      }
    }
    // A plain expense from one cash, bank, wallet or card account can become a
    // loan; the server checks the rest.
    final bool canConvertToLoan = canEditOrVoid &&
        widget.entry.txKind == TxKind.expense &&
        widget.entry.transferSubtype == null &&
        widget.entry.status == EntryStatus.posted &&
        widget.entry.feePaisa == 0 &&
        widget.entry.fundingSplits.length <= 1 &&
        linkedEmi == null &&
        accounts.any(
          (FamilyAccount a) =>
              a.name == widget.entry.secondaryAccountName &&
              (a.subtype == AccountSubtype.cash ||
                  a.subtype == AccountSubtype.bank ||
                  a.subtype == AccountSubtype.mfs ||
                  a.subtype == AccountSubtype.creditCard),
        );
    // Only show Convert-to-EMI CTA for EXPENSE entries; show status badge for both EXPENSE and reclassified TRANSFER.
    final bool showEmiBanner = matchedCreditCard != null &&
        creditCardAccount != null &&
        (linkedEmi != null ||
            (widget.entry.txKind == TxKind.expense &&
                me?.role == MemberRole.head));
    FamilyAccount? matchedCategoryAccount;
    if (matchedCreditCard != null) {
      final String targetCat =
          normalizeCategorySearchText(widget.entry.primaryAccountName);
      for (final FamilyAccount acc in accounts) {
        if (acc.accountType == AccountType.expense &&
            normalizeCategorySearchText(acc.name) == targetCat) {
          matchedCategoryAccount = acc;
          break;
        }
      }
    }

    return Material(
      color: Colors.transparent,
      child: Container(
        decoration: BoxDecoration(
          color: AppColors.cardWhite,
          borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        ),
        child: SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(
              20,
              10,
              20,
              22 + MediaQuery.viewInsetsOf(context).bottom,
            ),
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
                      borderRadius: BorderRadius.circular(999),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: <Widget>[
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: style.bg,
                        shape: BoxShape.circle,
                      ),
                      child: Icon(style.icon, color: style.fg, size: 22),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            strings.transactionDetails,
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          const SizedBox(height: 2),
                          Text(
                            _kindLabel(widget.entry.txKind, strings),
                            style: TextStyle(
                              fontSize: AppText.label,
                              fontWeight: FontWeight.w600,
                              color: AppColors.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.close_rounded),
                      tooltip: strings.cancel,
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 16,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.surfaceMuted,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: AppColors.borderSubtle),
                  ),
                  child: Column(
                    children: <Widget>[
                      Text(
                        amountDisplay.text,
                        style: TextStyle(
                          fontSize: AppText.display,
                          fontWeight: FontWeight.w700,
                          color: amountDisplay.color,
                        ),
                      ),
                      if (widget.entry.status == EntryStatus.voided) ...<Widget>[
                        const SizedBox(height: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: AppColors.expenseSoft,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            strings.voidedLabel,
                            style: TextStyle(
                              fontSize: AppText.small,
                              fontWeight: FontWeight.w700,
                              color: AppColors.expenseRed,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: AppTheme.elevatedCardDecoration(radius: 18),
                  child: Column(
                    children: <Widget>[
                      _DetailRow(
                        label: strings.dateLabel,
                        value: _formatDate(
                          widget.entry.entryDate,
                          strings,
                          locale,
                        ),
                      ),
                      const Divider(height: 16),
                      _DetailRow(
                        label: _primaryFieldLabel(widget.entry.txKind, strings),
                        value: widget.entry.primaryAccountName,
                      ),
                      if (widget.entry.secondaryAccountName.isNotEmpty) ...<Widget>[
                        const Divider(height: 16),
                        _DetailRow(
                          label: _secondaryFieldLabel(
                            widget.entry.txKind,
                            strings,
                          ),
                          value: widget.entry.secondaryAccountName,
                        ),
                      ],
                      if (subtypeLabel != null) ...<Widget>[
                        const Divider(height: 16),
                        _DetailRow(
                          label: strings.isBengali ? 'ধরন' : 'Transfer Type',
                          value: subtypeLabel,
                        ),
                      ],
                      if (widget.entry.txKind == TxKind.transfer &&
                          widget.entry.feePaisa > 0) ...<Widget>[
                        const Divider(height: 16),
                        KeyedSubtree(
                          key: const Key('detail_transfer_fee_row'),
                          child: _DetailRow(
                            label: strings.isBengali
                                ? 'ট্রান্সফার ফি'
                                : 'Transfer Fee',
                            value: widget.entry.feeAccountName.isNotEmpty
                                ? '${PaisaFormatter.format(widget.entry.feePaisa, symbol: symbol, locale: locale)} (${widget.entry.feeAccountName})'
                                : PaisaFormatter.format(
                                    widget.entry.feePaisa,
                                    symbol: symbol,
                                    locale: locale,
                                  ),
                          ),
                        ),
                        const Divider(height: 16),
                        _DetailRow(
                          label: strings.isBengali
                              ? 'মোট উৎস থেকে কাটা'
                              : 'Total Deducted',
                          value: PaisaFormatter.format(
                            widget.entry.amountPaisa + widget.entry.feePaisa,
                            symbol: symbol,
                            locale: locale,
                          ),
                        ),
                      ],
                      const Divider(height: 16),
                      _DetailRow(
                        label: strings.attributedToLabel,
                        value: widget.entry.attributedMemberName,
                      ),
                      if (widget.entry.description.trim().isNotEmpty) ...<Widget>[
                        const Divider(height: 16),
                        _DetailRow(
                          label: strings.isBengali ? 'বিবরণ' : 'Note',
                          value: widget.entry.description.trim(),
                        ),
                      ],
                    ],
                  ),
                ),
                if (widget.entry.fundingSplits.length > 1) ...<Widget>[
                  const SizedBox(height: 12),
                  Container(
                    key: const Key('detail_payment_breakdown'),
                    padding: const EdgeInsets.all(16),
                    decoration: AppTheme.elevatedCardDecoration(radius: 18),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        Text(
                          strings.isBengali
                              ? 'পেমেন্ট বিবরণ (একাধিক অ্যাকাউন্ট)'
                              : 'Payment Breakdown',
                          style: TextStyle(
                            fontSize: AppText.label,
                            fontWeight: FontWeight.w700,
                            color: AppColors.indigoStart,
                          ),
                        ),
                        const SizedBox(height: 8),
                        for (int i = 0;
                            i < widget.entry.fundingSplits.length;
                            i++) ...<Widget>[
                          _DetailRow(
                            label: widget.entry.fundingSplits[i].accountName,
                            value: PaisaFormatter.format(
                              widget.entry.fundingSplits[i].amountPaisa,
                              symbol: symbol,
                              locale: locale,
                            ),
                          ),
                          if (i < widget.entry.fundingSplits.length - 1)
                            const Divider(height: 14),
                        ],
                      ],
                    ),
                  ),
                ],
                Builder(
                  builder: (BuildContext _) {
                    final List<EntryReceipt> allReceipts =
                        ref.watch(familyReceiptsProvider).value ??
                            const <EntryReceipt>[];
                    final EntryReceipt? linked = allReceipts
                        .where((EntryReceipt r) => r.entryId == widget.entry.id)
                        .firstOrNull;
                    if (linked == null) return const SizedBox.shrink();
                    final WarrantyStatus? ws =
                        linked.warrantyStatus(DateTime.now());
                    final bool bn = strings.isBengali;
                    return Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Material(
                        color: AppColors.warningSoft,
                        borderRadius: BorderRadius.circular(16),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(16),
                          onTap: () => showReceiptImageViewer(
                            context,
                            ref,
                            linked,
                            locale: locale,
                            symbol: symbol,
                          ),
                          child: Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(
                                color: AppColors.warningLine,
                              ),
                            ),
                            child: Row(
                              children: <Widget>[
                                Icon(
                                  linked.hasWarranty
                                      ? Icons.verified_user_rounded
                                      : Icons.receipt_long_rounded,
                                  color: AppColors.warningText,
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: <Widget>[
                                      Text(
                                        bn
                                            ? 'সংযুক্ত রিসিট ছবি দেখুন'
                                            : 'View Attached Receipt',
                                        style: TextStyle(
                                          fontSize: AppText.body,
                                          fontWeight: FontWeight.w700,
                                          color: AppColors.warningText,
                                        ),
                                      ),
                                      if (ws != null)
                                        Text(
                                          ws.isExpired
                                              ? (bn
                                                    ? '🛡️ ওয়ারেন্টি মেয়াদ শেষ'
                                                    : '🛡️ Warranty expired')
                                              : (bn
                                                    ? '🛡️ ওয়ারেন্টি ${PaisaFormatter.toLocalizedDigits(ws.daysRemaining.toString(), locale)} দিন বাকি'
                                                    : '🛡️ Warranty ${ws.daysRemaining}d remaining'),
                                          style: TextStyle(
                                            fontSize: AppText.small,
                                            fontWeight: FontWeight.w600,
                                            color: AppColors.warningText,
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                                Icon(
                                  Icons.zoom_in_rounded,
                                  color: AppColors.warningText,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
                if (_errorMessage != null) ...<Widget>[
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: AppColors.expenseSoft,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      _errorMessage!,
                      style: TextStyle(
                        fontSize: AppText.label,
                        fontWeight: FontWeight.w600,
                        color: AppColors.expenseRed,
                      ),
                    ),
                  ),
                ],
                if (showEmiBanner) ...<Widget>[
                  const SizedBox(height: 14),
                  _ConvertToEmiBannerCard(
                    card: matchedCreditCard,
                    cardName: creditCardAccount.name,
                    entry: widget.entry,
                    linkedEmi: linkedEmi,
                    categoryAccountId: matchedCategoryAccount?.id,
                    symbol: symbol,
                    locale: locale,
                    isHead: me?.role == MemberRole.head,
                  ),
                ],
                if (canConvertToLoan) ...<Widget>[
                  const SizedBox(height: 14),
                  OutlinedButton.icon(
                    key: const Key('tx_detail_convert_loan_button'),
                    onPressed:
                        _isVoiding ? null : () => _convertToLoan(strings),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 48),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    icon: const Icon(Icons.handshake_outlined, size: 18),
                    label: Text(
                      tr(
                        strings,
                        'এটা বা এর কিছু অংশ ধারে ছিল',
                        'All or part of this was lent',
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 16),
                if (metadataAsync.isLoading && !metadataAsync.hasValue)
                  const Center(
                    child: Padding(
                      padding: EdgeInsets.symmetric(vertical: 8),
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  )
                else if (canEditOrVoid)
                  Row(
                    children: <Widget>[
                      if (supportsQuickEdit) ...<Widget>[
                        Expanded(
                          child: OutlinedButton.icon(
                            key: const Key('tx_detail_edit_button'),
                            onPressed: _isVoiding ? null : _openEditSheet,
                            style: OutlinedButton.styleFrom(
                              minimumSize: const Size(0, 48),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14),
                              ),
                            ),
                            icon: const Icon(Icons.edit_outlined, size: 18),
                            label: Text(
                              strings.isBengali ? 'এডিট করুন' : 'Edit',
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                      ],
                      Expanded(
                        child: FilledButton.icon(
                          key: const Key('tx_detail_void_button'),
                          onPressed: _isVoiding
                              ? null
                              : () => _confirmAndVoid(strings),
                          style: FilledButton.styleFrom(
                            backgroundColor: AppColors.expenseFill,
                            minimumSize: const Size(0, 48),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                          ),
                          icon: _isVoiding
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white,
                                  ),
                                )
                              : const Icon(Icons.block_rounded, size: 18),
                          label: Text(
                            strings.isBengali
                                ? 'বাতিল (Void) করুন'
                                : 'Void',
                          ),
                        ),
                      ),
                    ],
                  )
                else if (me != null)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 12,
                    ),
                    decoration: BoxDecoration(
                      color: AppColors.surfaceMuted,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: AppColors.borderSubtle),
                    ),
                    child: Row(
                      children: <Widget>[
                        Icon(
                          Icons.lock_outline_rounded,
                          size: 18,
                          color: AppColors.textSecondary,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            _disabledReason(
                              entry: widget.entry,
                              me: me,
                              maxLockedMonthEnd: maxLockedMonthEnd,
                              strings: strings,
                            ),
                            style: TextStyle(
                              fontSize: AppText.label,
                              color: AppColors.textSecondary,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                const SizedBox(height: 18),
                EntryCommentsSection(
                  entryId: widget.entry.id,
                  canWrite: widget.entry.status == EntryStatus.posted,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  String _primaryFieldLabel(TxKind kind, AppStrings strings) {
    switch (kind) {
      case TxKind.expense:
      case TxKind.income:
        return strings.categoryLabel;
      case TxKind.transfer:
        return strings.fromAccountLabel;
      case TxKind.loanBorrow:
      case TxKind.loanRepayment:
        return strings.isBengali ? 'ঋণ অ্যাকাউন্ট' : 'Loan Account';
      case TxKind.openingBalance:
      case TxKind.revaluation:
        return strings.accountLabel;
    }
  }

  String _secondaryFieldLabel(TxKind kind, AppStrings strings) {
    switch (kind) {
      case TxKind.expense:
        return strings.fromAccountLabel;
      case TxKind.income:
      case TxKind.transfer:
      case TxKind.loanBorrow:
        return strings.toAccountLabel;
      case TxKind.loanRepayment:
        return strings.fromAccountLabel;
      case TxKind.openingBalance:
      case TxKind.revaluation:
        return strings.isBengali ? 'ইকুইটি' : 'Equity';
    }
  }
}

class _ConvertToEmiBannerCard extends StatelessWidget {
  const _ConvertToEmiBannerCard({
    required this.card,
    required this.cardName,
    required this.entry,
    required this.linkedEmi,
    required this.categoryAccountId,
    required this.symbol,
    required this.locale,
    required this.isHead,
  });

  final CreditCard card;
  final String cardName;
  final JournalEntrySummary entry;
  final CreditCardEmi? linkedEmi;
  final String? categoryAccountId;
  final String symbol;
  final AppLocale locale;
  final bool isHead;

  Future<void> _openConvert(BuildContext context, int months) async {
    final String initialTitle = entry.description.trim().isNotEmpty
        ? entry.description.trim()
        : entry.primaryAccountName;
    await showAddCreditCardEmiSheet(
      context,
      card: card,
      cardName: cardName,
      initialTitle: initialTitle,
      initialPrincipalPaisa: entry.amountPaisa,
      initialTotalInstallments: months,
      initialExpenseAccountId: categoryAccountId,
      sourceEntryId: entry.id,
    );
  }

  @override
  Widget build(BuildContext context) {
    final bool bn = locale == AppLocale.bn;
    final CreditCardEmi? emi = linkedEmi;

    if (emi != null) {
      final String billedStr = PaisaFormatter.toLocalizedDigits(
        emi.billedInstallments.toString(),
        locale,
      );
      final String totalStr = PaisaFormatter.toLocalizedDigits(
        emi.totalInstallments.toString(),
        locale,
      );
      final String monthlyStr = PaisaFormatter.format(
        emi.monthlyInstallmentPaisa,
        symbol: symbol,
        locale: locale,
      );
      final String leftStr = PaisaFormatter.format(
        emi.remainingPrincipalPaisa,
        symbol: symbol,
        locale: locale,
      );
      return InkWell(
        key: const Key('tx_converted_emi_badge'),
        borderRadius: BorderRadius.circular(14),
        onTap: isHead
            ? () => showAddCreditCardEmiSheet(
                  context,
                  card: card,
                  cardName: cardName,
                  existingEmi: emi,
                )
            : null,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: AppColors.purpleSoft,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: AppColors.purpleLine),
          ),
          child: Row(
            children: <Widget>[
              Icon(
                Icons.check_circle_rounded,
                size: 18,
                color: AppColors.purpleText,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      bn
                          ? 'EMI-তে রূপান্তরিত ($billedStr/$totalStr কিস্তি)'
                          : 'Converted to EMI ($billedStr/$totalStr)',
                      style: TextStyle(
                        fontSize: AppText.label,
                        fontWeight: FontWeight.w800,
                        color: AppColors.purpleText,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      bn
                          ? 'মাসিক $monthlyStr · বাকি $leftStr'
                          : 'Monthly $monthlyStr · Left $leftStr',
                      style: TextStyle(
                        fontSize: AppText.caption,
                        fontWeight: FontWeight.w600,
                        color: AppColors.purpleText,
                      ),
                    ),
                  ],
                ),
              ),
              if (isHead)
                Icon(
                  Icons.edit_outlined,
                  size: 16,
                  color: AppColors.purpleText,
                ),
            ],
          ),
        ),
      );
    }

    const List<int> quickTenures = <int>[3, 6, 12, 24];
    return Container(
      key: const Key('tx_convert_to_emi_card'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.purpleSoft,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.purpleLine),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          InkWell(
            onTap: () => _openConvert(context, 12),
            child: Row(
              children: <Widget>[
                Icon(
                  Icons.credit_score_rounded,
                  size: 18,
                  color: AppColors.purpleText,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        bn ? 'EMI-তে কনভার্ট করুন' : 'Convert to EMI',
                        style: TextStyle(
                          fontSize: AppText.label,
                          fontWeight: FontWeight.w800,
                          color: AppColors.purpleText,
                        ),
                      ),
                      Text(
                        bn
                            ? 'মাস বাছলেই কিস্তি অটো হিসাব হয়ে যাবে'
                            : 'Tap a tenure to auto-calculate monthly installments',
                        style: TextStyle(
                          fontSize: AppText.caption,
                          color: AppColors.purpleText,
                        ),
                      ),
                    ],
                  ),
                ),
                Icon(
                  Icons.chevron_right_rounded,
                  size: 20,
                  color: AppColors.purpleText,
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: quickTenures.map((int m) {
              final String label = bn
                  ? '${PaisaFormatter.toLocalizedDigits(m.toString(), locale)} মাস'
                  : '${m}M';
              return Expanded(
                child: Padding(
                  padding: EdgeInsets.only(right: m == quickTenures.last ? 0 : 6),
                  child: InkWell(
                    key: Key('emi_tenure_chip_$m'),
                    borderRadius: BorderRadius.circular(9),
                    onTap: () => _openConvert(context, m),
                    child: Container(
                      padding: const EdgeInsets.symmetric(vertical: 7),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: m == 12 ? AppColors.purpleFill : AppColors.cardWhite,
                        borderRadius: BorderRadius.circular(9),
                        border: Border.all(
                          color: m == 12
                              ? AppColors.purpleText
                              : AppColors.purpleLine,
                        ),
                      ),
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: AppText.small,
                          fontWeight: FontWeight.w800,
                          color: m == 12
                              ? Colors.white
                              : AppColors.purpleText,
                        ),
                      ),
                    ),
                  ),
                ),
              );
            }).toList(),
          ),
        ],
      ),
    );
  }
}

/// Asks how much of a saved expense was for [personName]. Pops the lent part.
class _ConvertToLoanDialog extends StatefulWidget {
  const _ConvertToLoanDialog({
    required this.personName,
    required this.billPaisa,
    required this.symbol,
    required this.strings,
  });

  final String personName;
  final int billPaisa;
  final String symbol;
  final AppStrings strings;

  @override
  State<_ConvertToLoanDialog> createState() => _ConvertToLoanDialogState();
}

class _ConvertToLoanDialogState extends State<_ConvertToLoanDialog> {
  late final TextEditingController _amount = TextEditingController(
    text: plainAmount(widget.billPaisa),
  );

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final AppStrings s = widget.strings;
    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
      scrollable: true,
      title: Text(tr(s, 'ধারে বদলাবেন?', 'Change to a loan?')),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Text(
            tr(
              s,
              '${widget.personName}-এর অংশটা পাওনা হিসেবে লেখা হবে, আপনার খরচে থাকবে না।',
              'The part for ${widget.personName} is recorded as owed to you, not as your expense.',
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const Key('convert_loan_amount_input'),
            controller: _amount,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(
              labelText: '${tr(s, 'ধারের অংশ', 'Lent part')} (${widget.symbol})',
            ),
          ),
          const SizedBox(height: 8),
          BillShareLine(
            billPaisa: widget.billPaisa,
            controller: _amount,
            symbol: widget.symbol,
            strings: s,
          ),
        ],
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(s.cancel),
        ),
        ListenableBuilder(
          listenable: _amount,
          builder: (BuildContext _, Widget? _) {
            final int lent = PaisaFormatter.parseToPaisa(_amount.text) ?? 0;
            return FilledButton(
              key: const Key('confirm_convert_loan_button'),
              style: FilledButton.styleFrom(minimumSize: const Size(110, 42)),
              onPressed: lent > 0 && lent <= widget.billPaisa
                  ? () => Navigator.of(context).pop(lent)
                  : null,
              child: Text(tr(s, 'বদলান', 'Change')),
            );
          },
        ),
      ],
    );
  }
}

class _DetailRow extends StatelessWidget {
  const _DetailRow({
    required this.label,
    required this.value,
  });

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        SizedBox(
          width: 112,
          child: Text(
            label,
            style: TextStyle(
              fontSize: AppText.label,
              fontWeight: FontWeight.w500,
              color: AppColors.textSecondary,
            ),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            value,
            textAlign: TextAlign.right,
            style: TextStyle(
              fontSize: AppText.body,
              fontWeight: FontWeight.w600,
              color: AppColors.textPrimary,
            ),
          ),
        ),
      ],
    );
  }
}
