import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/models/accounting_models.dart';
import '../../core/money/paisa_formatter.dart';
import '../../core/supabase/supabase_client_provider.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/grouped_category_picker.dart';
import '../assets/account_card_colors.dart';
import '../dues/dues_sheets.dart';
import '../onboarding/onboarding_repository.dart';
import '../transactions/quick_entry_sheet.dart';
import '../transactions/transactions_repository.dart';
import 'message_hint_widgets.dart';
import 'sms_automation_models.dart';
import 'sms_automation_repository.dart';

/// Home Dashboard banner & inline Review/Edit Bottom Sheet for pending SMS
/// entries captured via iPhone Apple Shortcuts.
class CloudSmsInboxBanner extends ConsumerWidget {
  const CloudSmsInboxBanner({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final List<PendingSmsEntry> pending =
        ref.watch(pendingCloudSmsProvider).value ?? const <PendingSmsEntry>[];
    if (pending.isEmpty) {
      return const SizedBox.shrink();
    }

    final AppLocale locale = ref.watch(appLocaleProvider);
    final bool bn = locale == AppLocale.bn;
    final String countStr =
        PaisaFormatter.toLocalizedDigits(pending.length.toString(), locale);

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: InkWell(
        key: const Key('cloud_sms_inbox_banner'),
        borderRadius: BorderRadius.circular(16),
        onTap: () => showCloudSmsReviewSheet(context),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            color: AppColors.incomeSoft,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: AppColors.incomeLine),
          ),
          child: Row(
            children: <Widget>[
              const Text('📲', style: TextStyle(fontSize: AppText.heading)),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      bn
                          ? '$countStrটি নতুন ব্যাংক/বিকাশ SMS'
                          : '$countStr new Bank/bKash SMS',
                      style: TextStyle(
                        fontSize: AppText.body,
                        fontWeight: FontWeight.w800,
                        color: AppColors.indigoStart,
                      ),
                    ),
                    Text(
                      bn
                          ? 'এখানেই রিভিউ, এডিট বা ১-ট্যাপে লেজারে যোগ করুন'
                          : 'Tap to review, edit, or add to ledger right here',
                      style: TextStyle(
                        fontSize: AppText.small,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: AppColors.brandFill,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  bn ? 'রিভিউ ›' : 'Review ›',
                  style: const TextStyle(
                    fontSize: AppText.small,
                    fontWeight: FontWeight.w800,
                    color: Colors.white,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Opens the Home-page bottom sheet listing all pending SMS entries with
/// 1-tap Add, Edit, and Dismiss actions (without navigating to Settings).
Future<void> showCloudSmsReviewSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: AppColors.cardWhite,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (BuildContext _) => const _CloudSmsReviewSheet(),
  );
}

class _CloudSmsReviewSheet extends ConsumerStatefulWidget {
  const _CloudSmsReviewSheet();

  @override
  ConsumerState<_CloudSmsReviewSheet> createState() =>
      _CloudSmsReviewSheetState();
}

class _CloudSmsReviewSheetState extends ConsumerState<_CloudSmsReviewSheet> {
  final Set<String> _busyIds = <String>{};

  Future<void> _quickApprove(
    PendingSmsEntry entry,
    ActiveFamilyContext membership,
    FamilyLedgerMetadata? meta,
    AppLocale locale,
  ) async {
    final bool bn = locale == AppLocale.bn;
    // Nothing is guessed: a missing account or category opens the edit sheet.
    final String? fromId = entry.fromAccountId;
    final String? toId = entry.toAccountId;

    if (fromId == null || toId == null || entry.amountPaisa <= 0) {
      await _openEditAndApproveSheet(entry, membership, meta, locale);
      return;
    }

    setState(() => _busyIds.add(entry.id));
    try {
      await approvePendingCloudSms(
        ref,
        entry: entry,
        membership: membership,
        fromAccountId: fromId,
        toAccountId: toId,
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              bn ? '✓ লেজারে সফলভাবে যুক্ত হয়েছে!' : '✓ Added to ledger!',
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.toString())),
        );
      }
    } finally {
      if (mounted) setState(() => _busyIds.remove(entry.id));
    }
  }

  /// [item] with the category last used for the same shop, when known.
  PendingSmsEntry _withKnownCategory(PendingSmsEntry item, MessageHint? hint) {
    final String? known = hint?.categoryAccountId;
    if (known == null || item.txKind == TxKind.transfer) {
      return item;
    }
    final bool income = item.txKind == TxKind.income;
    return PendingSmsEntry(
      id: item.id,
      familyId: item.familyId,
      sender: item.sender,
      rawMessage: item.rawMessage,
      txKind: item.txKind,
      amountPaisa: item.amountPaisa,
      feePaisa: item.feePaisa,
      fromAccountId: income ? known : item.fromAccountId,
      toAccountId: income ? item.toAccountId : known,
      description: item.description,
      merchant: item.merchant,
      entryDate: item.entryDate,
      status: item.status,
    );
  }

  /// Saves the message as money lent; it stays waiting if cancelled.
  Future<void> _lend(PendingSmsEntry entry, AppLocale locale) async {
    final bool saved = await showLendFromMessage(
      context,
      prefill: DuePrefill(
        amountPaisa: entry.amountPaisa,
        accountId: entry.fromAccountId,
        categoryId: entry.toAccountId,
        date: entry.entryDate,
        note: entry.description,
        onSaved: (String entryId) => ref
            .read(smsAutomationRepositoryProvider)
            .markApproved(entry.id, entryId),
      ),
    );
    if (!saved || !mounted) return;
    ref.invalidate(pendingCloudSmsProvider);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          locale == AppLocale.bn
              ? '✓ ধার-দেনায় সেভ হয়েছে!'
              : '✓ Saved as money lent!',
        ),
      ),
    );
  }

  Future<void> _openEditAndApproveSheet(
    PendingSmsEntry entry,
    ActiveFamilyContext membership,
    FamilyLedgerMetadata? meta,
    AppLocale locale,
  ) async {
    if (entry.txKind == TxKind.transfer) {
      // The sheet below only knows expense and income.
      final bool? posted = await showQuickEntrySheet(
        context,
        initialKind: TxKind.transfer,
        initialAmountPaisa: entry.amountPaisa,
        initialNote: entry.description,
        initialDate: entry.entryDate,
      );
      if (posted == true && mounted) {
        await ref.read(smsAutomationRepositoryProvider).dismissEntry(entry.id);
        ref.invalidate(pendingCloudSmsProvider);
      }
      return;
    }
    final bool bn = locale == AppLocale.bn;
    final String symbol = membership.family.currencySymbol;
    final List<FamilyAccount> allAccounts =
        meta?.accounts ?? const <FamilyAccount>[];

    final List<FamilyAccount> wallets = sortAccountsBankMfsCash(
      filterAllowedSourceAccounts(allAccounts, membership.member),
    );
    final List<FamilyAccount> expenseCats = allAccounts
        .where(
          (FamilyAccount a) =>
              !a.isArchived &&
              !a.isSystem &&
              a.accountType == AccountType.expense,
        )
        .toList();
    final List<FamilyAccount> incomeCats = allAccounts
        .where(
          (FamilyAccount a) =>
              !a.isArchived &&
              !a.isSystem &&
              a.accountType == AccountType.income,
        )
        .toList();

    final List<CategoryUsageStat> freqExpense =
        ref.read(frequentCategoriesProvider(TxKind.expense)).value ??
            const <CategoryUsageStat>[];
    final List<CategoryUsageStat> freqIncome =
        ref.read(frequentCategoriesProvider(TxKind.income)).value ??
            const <CategoryUsageStat>[];

    TxKind kind = entry.txKind;
    final TextEditingController amountCtrl = TextEditingController(
      text: entry.amountPaisa > 0
          ? (entry.amountPaisa / 100).toStringAsFixed(
              entry.amountPaisa % 100 == 0 ? 0 : 2,
            )
          : '',
    );
    final TextEditingController descCtrl =
        TextEditingController(text: entry.description);

    final bool isIncome = kind == TxKind.income;
    final String? knownWalletId =
        isIncome ? entry.toAccountId : entry.fromAccountId;
    // Left empty when unknown: the user picks, nothing is guessed.
    String? selectedWalletId =
        wallets.any((FamilyAccount a) => a.id == knownWalletId)
            ? knownWalletId
            : null;

    String? pickCategory(TxKind k, String? preferredId) {
      final List<FamilyAccount> list =
          k == TxKind.income ? incomeCats : expenseCats;
      if (preferredId != null &&
          list.any((FamilyAccount a) => a.id == preferredId)) {
        return preferredId;
      }
      return null;
    }

    String? selectedCategoryId = pickCategory(
      kind,
      isIncome ? entry.fromAccountId : entry.toAccountId,
    );
    bool isSaving = false;
    String? formError;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.canvasTop,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (BuildContext ctx) {
        return StatefulBuilder(
          builder: (BuildContext ctx, StateSetter setModalState) {
            final MediaQueryData mq = MediaQuery.of(ctx);
            final double bottomInset = (mq.viewInsets.bottom > 0
                    ? mq.viewInsets.bottom
                    : mq.viewPadding.bottom) +
                18;
            final List<FamilyAccount> activeCats =
                kind == TxKind.income ? incomeCats : expenseCats;
            final FamilyAccount? selectedCat = activeCats
                .where((FamilyAccount c) => c.id == selectedCategoryId)
                .cast<FamilyAccount?>()
                .firstOrNull;
            final int liveAmountPaisa =
                PaisaFormatter.parseToPaisa(amountCtrl.text) ?? 0;

            // Top 4 frequent suggestions excluding currently selected category.
            final List<CategoryUsageStat> stats =
                kind == TxKind.income ? freqIncome : freqExpense;
            final List<FamilyAccount> quickChips = <FamilyAccount>[];
            for (final CategoryUsageStat s in stats) {
              if (s.accountId == selectedCategoryId) continue;
              final FamilyAccount? match = activeCats
                  .where((FamilyAccount c) => c.id == s.accountId)
                  .cast<FamilyAccount?>()
                  .firstOrNull;
              if (match != null) quickChips.add(match);
              if (quickChips.length >= 4) break;
            }
            if (quickChips.length < 4) {
              for (final FamilyAccount c in activeCats) {
                if (c.id == selectedCategoryId ||
                    quickChips.any((FamilyAccount q) => q.id == c.id)) {
                  continue;
                }
                quickChips.add(c);
                if (quickChips.length >= 4) break;
              }
            }

            final Color selCatColor = selectedCat == null
                ? AppColors.indigoStart
                : colorForCategoryGroup(selectedCat.categoryGroup);
            final IconData selCatIcon = selectedCat == null
                ? Icons.category_rounded
                : iconForSubCategory(
                    name: selectedCat.name,
                    group: selectedCat.categoryGroup,
                    accountType: selectedCat.accountType,
                  );

            return SafeArea(
              top: false,
              child: ClipRRect(
                borderRadius:
                    const BorderRadius.vertical(top: Radius.circular(24)),
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      // Option 1: Premium Emerald Header with live Amount & SMS Quote
                      Container(
                        padding: const EdgeInsets.fromLTRB(18, 12, 14, 16),
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: <Color>[
                              AppColors.heroDeep,
                              AppColors.heroStart,
                            ],
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Center(
                              child: Container(
                                width: 38,
                                height: 4,
                                decoration: BoxDecoration(
                                  color: Colors.white.withValues(alpha: 0.35),
                                  borderRadius: BorderRadius.circular(2),
                                ),
                              ),
                            ),
                            const SizedBox(height: 10),
                            Row(
                              children: <Widget>[
                                Expanded(
                                  child: Text(
                                    bn
                                        ? '✨ SMS এন্ট্রি এডিট'
                                        : '✨ Edit SMS Entry',
                                    style: const TextStyle(
                                      fontSize: AppText.title,
                                      fontWeight: FontWeight.w800,
                                      color: Colors.white,
                                    ),
                                  ),
                                ),
                                Text(
                                  PaisaFormatter.format(
                                    liveAmountPaisa,
                                    symbol: symbol,
                                    locale: locale,
                                  ),
                                  style: const TextStyle(
                                    fontSize: AppText.heading,
                                    fontWeight: FontWeight.w800,
                                    color: Color(0xFFFDE68A),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                InkWell(
                                  onTap: () => Navigator.of(ctx).pop(),
                                  borderRadius: BorderRadius.circular(999),
                                  child: Padding(
                                    padding: const EdgeInsets.all(4),
                                    child: Icon(
                                      Icons.close_rounded,
                                      size: 20,
                                      color:
                                          Colors.white.withValues(alpha: 0.9),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            Container(
                              width: double.infinity,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 8,
                              ),
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(alpha: 0.14),
                                borderRadius: BorderRadius.circular(11),
                              ),
                              child: Text(
                                '📩 ${entry.rawMessage}',
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: AppText.small,
                                  color: Colors.white,
                                  height: 1.35,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),

                      Padding(
                        padding: EdgeInsets.fromLTRB(16, 14, 16, bottomInset),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: <Widget>[
                            // Segmented Expense / Income Switcher
                            Container(
                              padding: const EdgeInsets.all(3),
                              decoration: BoxDecoration(
                                color: AppColors.borderSubtle,
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Row(
                                children: <Widget>[
                                  Expanded(
                                    child: GestureDetector(
                                      onTap: () => setModalState(() {
                                        kind = TxKind.expense;
                                        selectedCategoryId = pickCategory(
                                          kind,
                                          selectedCategoryId,
                                        );
                                      }),
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                          vertical: 9,
                                        ),
                                        decoration: BoxDecoration(
                                          color: kind == TxKind.expense
                                              ? AppColors.expenseFill
                                              : Colors.transparent,
                                          borderRadius:
                                              BorderRadius.circular(9),
                                        ),
                                        child: Text(
                                          bn ? 'খরচ' : 'Expense',
                                          textAlign: TextAlign.center,
                                          style: TextStyle(
                                            fontSize: AppText.label,
                                            fontWeight: FontWeight.w800,
                                            color: kind == TxKind.expense
                                                ? Colors.white
                                                : AppColors.textSecondary,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                  Expanded(
                                    child: GestureDetector(
                                      onTap: () => setModalState(() {
                                        kind = TxKind.income;
                                        selectedCategoryId = pickCategory(
                                          kind,
                                          selectedCategoryId,
                                        );
                                      }),
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                          vertical: 9,
                                        ),
                                        decoration: BoxDecoration(
                                          color: kind == TxKind.income
                                              ? AppColors.incomeFill
                                              : Colors.transparent,
                                          borderRadius:
                                              BorderRadius.circular(9),
                                        ),
                                        child: Text(
                                          bn ? 'আয়' : 'Income',
                                          textAlign: TextAlign.center,
                                          style: TextStyle(
                                            fontSize: AppText.label,
                                            fontWeight: FontWeight.w800,
                                            color: kind == TxKind.income
                                                ? Colors.white
                                                : AppColors.textSecondary,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 12),

                            // Amount Input
                            TextField(
                              key: const Key('cloud_sms_edit_amount_input'),
                              controller: amountCtrl,
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                decimal: true,
                              ),
                              onChanged: (_) => setModalState(() {}),
                              style: TextStyle(
                                fontSize: AppText.title,
                                fontWeight: FontWeight.w800,
                                color: AppColors.textPrimary,
                              ),
                              decoration: InputDecoration(
                                filled: true,
                                fillColor: AppColors.cardWhite,
                                prefixText: '$symbol ',
                                labelText:
                                    bn ? 'পরিমাণ ($symbol)' : 'Amount ($symbol)',
                              ),
                            ),
                            const SizedBox(height: 12),

                            // Colored Account Pills (Bank -> MFS -> Cash)
                            if (wallets.isNotEmpty) ...<Widget>[
                              Text(
                                bn ? 'অ্যাকাউন্ট' : 'Account',
                                style: TextStyle(
                                  fontSize: AppText.small,
                                  fontWeight: FontWeight.w800,
                                  color: AppColors.textSecondary,
                                ),
                              ),
                              const SizedBox(height: 6),
                              SingleChildScrollView(
                                scrollDirection: Axis.horizontal,
                                child: Row(
                                  children: wallets.map((FamilyAccount acc) {
                                    final bool sel = acc.id == selectedWalletId;
                                    final Color accColor =
                                        resolveAccountCardColor(acc);
                                    return Padding(
                                      padding: const EdgeInsets.only(right: 8),
                                      child: GestureDetector(
                                        onTap: () => setModalState(
                                          () => selectedWalletId = acc.id,
                                        ),
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 12,
                                            vertical: 8,
                                          ),
                                          decoration: BoxDecoration(
                                            color: sel
                                                ? accColor
                                                : AppColors.cardWhite,
                                            borderRadius:
                                                BorderRadius.circular(11),
                                            border: Border.all(
                                              color: sel
                                                  ? accColor
                                                  : AppColors.borderSubtle,
                                            ),
                                          ),
                                          child: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: <Widget>[
                                              if (sel) ...<Widget>[
                                                const Icon(
                                                  Icons.check_rounded,
                                                  size: 14,
                                                  color: Colors.white,
                                                ),
                                                const SizedBox(width: 4),
                                              ] else ...<Widget>[
                                                Container(
                                                  width: 8,
                                                  height: 8,
                                                  decoration: BoxDecoration(
                                                    color: accColor,
                                                    shape: BoxShape.circle,
                                                  ),
                                                ),
                                                const SizedBox(width: 6),
                                              ],
                                              Text(
                                                acc.name,
                                                style: TextStyle(
                                                  fontSize: AppText.label,
                                                  fontWeight: FontWeight.w700,
                                                  color: sel
                                                      ? Colors.white
                                                      : AppColors.textPrimary,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                    );
                                  }).toList(),
                                ),
                              ),
                              const SizedBox(height: 12),
                            ],

                            // Option 1: Searchable Grouped Category Selector Card
                            if (activeCats.isNotEmpty) ...<Widget>[
                              Text(
                                bn ? 'খাত (ক্যাটাগরি)' : 'Category',
                                style: TextStyle(
                                  fontSize: AppText.small,
                                  fontWeight: FontWeight.w800,
                                  color: AppColors.textSecondary,
                                ),
                              ),
                              const SizedBox(height: 6),
                              InkWell(
                                key: const Key('cloud_sms_category_picker_btn'),
                                borderRadius: BorderRadius.circular(14),
                                onTap: () async {
                                  final FamilyAccount? picked =
                                      await showGroupedCategoryPicker(
                                    ctx,
                                    categories: activeCats,
                                    selectedCategoryId: selectedCategoryId,
                                    locale: locale,
                                    accountType: kind == TxKind.income
                                        ? AccountType.income
                                        : AccountType.expense,
                                  );
                                  if (picked != null) {
                                    setModalState(
                                      () => selectedCategoryId = picked.id,
                                    );
                                  }
                                },
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 11,
                                  ),
                                  decoration: BoxDecoration(
                                    color: AppColors.cardWhite,
                                    borderRadius: BorderRadius.circular(14),
                                    border: Border.all(
                                      color: AppColors.indigoStart,
                                      width: 1.5,
                                    ),
                                  ),
                                  child: Row(
                                    children: <Widget>[
                                      Container(
                                        width: 38,
                                        height: 38,
                                        decoration: BoxDecoration(
                                          color: selCatColor.withValues(
                                            alpha: 0.14,
                                          ),
                                          shape: BoxShape.circle,
                                        ),
                                        child: Icon(
                                          selCatIcon,
                                          color: selCatColor,
                                          size: 20,
                                        ),
                                      ),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: <Widget>[
                                            if (selectedCat?.categoryGroup !=
                                                null)
                                              Text(
                                                selectedCat!.categoryGroup!,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(
                                                  fontSize: AppText.caption,
                                                  fontWeight: FontWeight.w600,
                                                  color:
                                                      AppColors.textSecondary,
                                                ),
                                              ),
                                            Text(
                                              selectedCat?.name ??
                                                  (bn
                                                      ? 'খাত নির্বাচন করুন'
                                                      : 'Select category'),
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontSize: AppText.body,
                                                fontWeight: FontWeight.w800,
                                                color: AppColors.textPrimary,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 10,
                                          vertical: 6,
                                        ),
                                        decoration: BoxDecoration(
                                          color: AppColors.tealSoft,
                                          borderRadius:
                                              BorderRadius.circular(999),
                                        ),
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: <Widget>[
                                            Icon(
                                              Icons.search_rounded,
                                              size: 14,
                                              color: AppColors.indigoStart,
                                            ),
                                            const SizedBox(width: 3),
                                            Text(
                                              bn ? 'খুঁজুন' : 'Search',
                                              style: TextStyle(
                                                fontSize: AppText.small,
                                                fontWeight: FontWeight.w800,
                                                color: AppColors.indigoStart,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),

                              // Quick Frequent Suggestion Chips
                              if (quickChips.isNotEmpty) ...<Widget>[
                                const SizedBox(height: 8),
                                SingleChildScrollView(
                                  scrollDirection: Axis.horizontal,
                                  child: Row(
                                    children: quickChips.map((FamilyAccount c) {
                                      final Color cc =
                                          colorForCategoryGroup(c.categoryGroup);
                                      final IconData ci = iconForSubCategory(
                                        name: c.name,
                                        group: c.categoryGroup,
                                        accountType: c.accountType,
                                      );
                                      return Padding(
                                        padding:
                                            const EdgeInsets.only(right: 6),
                                        child: ActionChip(
                                          avatar: Icon(ci, size: 15, color: cc),
                                          label: Text(
                                            c.name,
                                            style: const TextStyle(
                                              fontSize: AppText.small,
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                          backgroundColor: AppColors.cardWhite,
                                          side: BorderSide(
                                            color: AppColors.borderSubtle,
                                          ),
                                          onPressed: () => setModalState(
                                            () => selectedCategoryId = c.id,
                                          ),
                                        ),
                                      );
                                    }).toList(),
                                  ),
                                ),
                              ],
                              const SizedBox(height: 12),
                            ],

                            // Description / Note Field
                            TextField(
                              controller: descCtrl,
                              decoration: InputDecoration(
                                filled: true,
                                fillColor: AppColors.cardWhite,
                                labelText:
                                    bn ? 'বিবরণ / নোট' : 'Description / Note',
                              ),
                            ),
                            const SizedBox(height: 16),

                            if (formError != null) ...<Widget>[
                              Text(
                                formError!,
                                key: const Key('cloud_sms_edit_error'),
                                style: TextStyle(
                                  fontSize: AppText.label,
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.expenseRed,
                                ),
                              ),
                              const SizedBox(height: 10),
                            ],

                            // Primary Save CTA
                            ElevatedButton(
                              key: const Key('cloud_sms_edit_save_btn'),
                              onPressed: isSaving
                                  ? null
                                  : () async {
                                      final int? paisa =
                                          PaisaFormatter.parseToPaisa(
                                        amountCtrl.text,
                                      );
                                      if (paisa == null ||
                                          paisa <= 0 ||
                                          selectedWalletId == null ||
                                          selectedCategoryId == null) {
                                        final String problem;
                                        if (paisa == null || paisa <= 0) {
                                          problem = bn
                                              ? 'সঠিক টাকার পরিমাণ লিখুন'
                                              : 'Enter a valid amount';
                                        } else if (selectedWalletId == null) {
                                          problem = bn
                                              ? 'অ্যাকাউন্ট বেছে নিন'
                                              : 'Choose an account';
                                        } else {
                                          problem = bn
                                              ? 'ক্যাটাগরি বেছে নিন'
                                              : 'Choose a category';
                                        }
                                        setModalState(
                                          () => formError = problem,
                                        );
                                        return;
                                      }
                                      setModalState(() {
                                        isSaving = true;
                                        formError = null;
                                      });
                                      try {
                                        final PendingSmsEntry edited =
                                            PendingSmsEntry(
                                          id: entry.id,
                                          familyId: entry.familyId,
                                          sender: entry.sender,
                                          rawMessage: entry.rawMessage,
                                          txKind: kind,
                                          amountPaisa: paisa,
                                          fromAccountId: kind == TxKind.income
                                              ? selectedCategoryId
                                              : selectedWalletId,
                                          toAccountId: kind == TxKind.income
                                              ? selectedWalletId
                                              : selectedCategoryId,
                                          description: descCtrl.text.trim(),
                                          entryDate: entry.entryDate,
                                        );
                                        await approvePendingCloudSms(
                                          ref,
                                          entry: edited,
                                          membership: membership,
                                          fromAccountId: edited.fromAccountId!,
                                          toAccountId: edited.toAccountId!,
                                        );
                                        if (ctx.mounted) {
                                          Navigator.of(ctx).pop();
                                        }
                                        if (mounted) {
                                          ScaffoldMessenger.of(context)
                                              .showSnackBar(
                                            SnackBar(
                                              content: Text(
                                                bn
                                                    ? '✓ এডিট করে লেজারে সেভ হয়েছে!'
                                                    : '✓ Saved to ledger!',
                                              ),
                                            ),
                                          );
                                        }
                                      } catch (e) {
                                        setModalState(() => isSaving = false);
                                        if (mounted) {
                                          ScaffoldMessenger.of(context)
                                              .showSnackBar(
                                            SnackBar(
                                              content: Text(e.toString()),
                                            ),
                                          );
                                        }
                                      }
                                    },
                              style: ElevatedButton.styleFrom(
                                backgroundColor: AppColors.brandFill,
                                foregroundColor: Colors.white,
                                padding:
                                    const EdgeInsets.symmetric(vertical: 14),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(14),
                                ),
                              ),
                              child: isSaving
                                  ? const SizedBox(
                                      height: 18,
                                      width: 18,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: Colors.white,
                                      ),
                                    )
                                  : Text(
                                      bn
                                          ? '✓ সেভ ও লেজারে অ্যাড করুন'
                                          : '✓ Save & Add to Ledger',
                                      style: const TextStyle(
                                        fontSize: AppText.title,
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );

    amountCtrl.dispose();
    descCtrl.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final AppLocale locale = ref.watch(appLocaleProvider);
    final bool bn = locale == AppLocale.bn;
    final ActiveFamilyContext? membership =
        ref.watch(currentMembershipProvider).value;
    final FamilyLedgerMetadata? meta =
        ref.watch(familyLedgerMetadataProvider).value;
    final List<PendingSmsEntry> pending =
        ref.watch(pendingCloudSmsProvider).value ?? const <PendingSmsEntry>[];
    final Map<String, MessageHint> hints =
        ref.watch(pendingCloudSmsHintsProvider).value ??
            const <String, MessageHint>{};

    final String symbol = membership?.family.currencySymbol ?? '৳';
    final Map<String, String> accNames = <String, String>{
      for (final FamilyAccount a in (meta?.accounts ?? const <FamilyAccount>[]))
        a.id: a.name,
    };
    final double bottomPad = MediaQuery.of(context).viewPadding.bottom + 18;

    return SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.78,
        ),
        child: Padding(
          padding: EdgeInsets.fromLTRB(16, 14, 16, bottomPad),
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
                  const Text('📲', style: TextStyle(fontSize: AppText.heading)),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      bn
                          ? 'নতুন ব্যাংক/বিকাশ SMS (${PaisaFormatter.toLocalizedDigits(pending.length.toString(), locale)}টি)'
                          : 'Pending Bank/bKash SMS (${pending.length})',
                      style: TextStyle(
                        fontSize: AppText.title,
                        fontWeight: FontWeight.w800,
                        color: AppColors.textPrimary,
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close_rounded),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              if (pending.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 28),
                  child: Text(
                    bn
                        ? 'সব SMS রিভিউ সম্পন্ন হয়েছে! 🎉'
                        : 'All SMS entries reviewed! 🎉',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: AppText.body,
                      fontWeight: FontWeight.w700,
                      color: AppColors.indigoStart,
                    ),
                  ),
                )
              else
                Flexible(
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: pending.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 10),
                    itemBuilder: (BuildContext _, int i) {
                      final MessageHint? hint = hints[pending[i].id];
                      final PendingSmsEntry item =
                          _withKnownCategory(pending[i], hint);
                      final bool busy = _busyIds.contains(item.id);
                      final bool income = item.txKind == TxKind.income;
                      final String? catId =
                          income ? item.fromAccountId : item.toAccountId;
                      final String? walletId =
                          income ? item.toAccountId : item.fromAccountId;
                      final String catName = accNames[catId] ??
                          (item.description.isNotEmpty
                              ? item.description
                              : item.sender);
                      final String walletName = accNames[walletId] ?? '';

                      return Container(
                        padding: const EdgeInsets.all(13),
                        decoration: BoxDecoration(
                          color: AppColors.surfaceMuted,
                          borderRadius: BorderRadius.circular(15),
                          border: Border.all(color: AppColors.borderSubtle),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Row(
                              children: <Widget>[
                                Expanded(
                                  child: Text(
                                    catName,
                                    style: TextStyle(
                                      fontSize: AppText.body,
                                      fontWeight: FontWeight.w800,
                                      color: AppColors.textPrimary,
                                    ),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  PaisaFormatter.format(
                                    item.amountPaisa,
                                    symbol: symbol,
                                    locale: locale,
                                  ),
                                  style: TextStyle(
                                    fontSize: AppText.title,
                                    fontWeight: FontWeight.w800,
                                    color: item.txKind == TxKind.income
                                        ? AppColors.incomeGreen
                                        : AppColors.expenseRed,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 3),
                            Text(
                              <String>[
                                if (walletName.isNotEmpty) walletName,
                                if (item.description.isNotEmpty)
                                  item.description,
                              ].join(' · '),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: AppText.small,
                                color: AppColors.textSecondary,
                              ),
                            ),
                            if (hint?.duplicate != null)
                              DuplicateMessageNotice(
                                duplicate: hint!.duplicate!,
                              ),
                            const SizedBox(height: 10),
                            Row(
                              children: <Widget>[
                                IconButton(
                                  tooltip: bn ? 'বাদ দিন' : 'Dismiss',
                                  onPressed: busy
                                      ? null
                                      : () async {
                                          await ref
                                              .read(
                                                  smsAutomationRepositoryProvider)
                                              .dismissEntry(item.id);
                                          ref.invalidate(
                                              pendingCloudSmsProvider);
                                        },
                                  style: IconButton.styleFrom(
                                    side: BorderSide(
                                      color: AppColors.borderSubtle,
                                    ),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                  ),
                                  icon: Icon(
                                    Icons.close_rounded,
                                    size: 18,
                                    color: AppColors.textSecondary,
                                  ),
                                ),
                                const SizedBox(width: 6),
                                OutlinedButton.icon(
                                  key: Key('cloud_sms_edit_btn_${item.id}'),
                                  onPressed: busy || membership == null
                                      ? null
                                      : () => _openEditAndApproveSheet(
                                            item,
                                            membership,
                                            meta,
                                            locale,
                                          ),
                                  style: OutlinedButton.styleFrom(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 9,
                                    ),
                                    side: BorderSide(
                                      color: AppColors.borderSubtle,
                                    ),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                  ),
                                  icon: const Icon(
                                    Icons.edit_outlined,
                                    size: 16,
                                  ),
                                  label: Text(
                                    bn ? 'এডিট' : 'Edit',
                                    style: const TextStyle(
                                      fontSize: AppText.small,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: ElevatedButton.icon(
                                    key: Key('cloud_sms_add_btn_${item.id}'),
                                    onPressed: busy || membership == null
                                        ? null
                                        : () => _quickApprove(
                                              item,
                                              membership,
                                              meta,
                                              locale,
                                            ),
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: AppColors.brandFill,
                                      foregroundColor: Colors.white,
                                      padding: const EdgeInsets.symmetric(
                                        vertical: 9,
                                      ),
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(10),
                                      ),
                                    ),
                                    icon: const Icon(
                                      Icons.check_rounded,
                                      size: 17,
                                    ),
                                    label: Text(
                                      bn ? 'অ্যাড' : 'Add',
                                      style: const TextStyle(
                                        fontSize: AppText.label,
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            if (item.txKind == TxKind.expense)
                              LendMessageButton(
                                key: Key('cloud_sms_lend_btn_${item.id}'),
                                bengali: bn,
                                onPressed: busy || membership == null
                                    ? null
                                    : () => _lend(item, locale),
                              ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
