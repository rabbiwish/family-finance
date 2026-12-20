import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/models/accounting_models.dart';
import '../../core/money/paisa_formatter.dart';
import '../../core/supabase/supabase_client_provider.dart';
import '../../core/theme/app_theme.dart';
import '../onboarding/onboarding_repository.dart';
import '../transactions/transactions_repository.dart';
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
            color: const Color(0xFFECFDF5),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: const Color(0xFF6EE7B7)),
          ),
          child: Row(
            children: <Widget>[
              const Text('📲', style: TextStyle(fontSize: 20)),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      bn
                          ? '$countStrটি নতুন ব্যাংক/বিকাশ SMS'
                          : '$countStr new Bank/bKash SMS',
                      style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w800,
                        color: AppColors.indigoStart,
                      ),
                    ),
                    Text(
                      bn
                          ? 'এখানেই রিভিউ, এডিট বা ১-ট্যাপে লেজারে যোগ করুন'
                          : 'Tap to review, edit, or add to ledger right here',
                      style: const TextStyle(
                        fontSize: 11.5,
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
                  color: AppColors.indigoStart,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  bn ? 'রিভিউ ›' : 'Review ›',
                  style: const TextStyle(
                    fontSize: 11.5,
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
    final List<FamilyAccount> accounts =
        meta?.accounts ?? const <FamilyAccount>[];
    String? fromId = entry.fromAccountId;
    String? toId = entry.toAccountId;

    if (fromId == null) {
      for (final FamilyAccount a in accounts) {
        if (!a.isArchived &&
            !a.isSystem &&
            a.accountType == AccountType.asset &&
            a.isLiquid) {
          fromId = a.id;
          break;
        }
      }
    }
    if (toId == null) {
      for (final FamilyAccount a in accounts) {
        if (!a.isArchived &&
            !a.isSystem &&
            a.accountType ==
                (entry.txKind == TxKind.income
                    ? AccountType.income
                    : AccountType.expense)) {
          toId = a.id;
          break;
        }
      }
    }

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

  Future<void> _openEditAndApproveSheet(
    PendingSmsEntry entry,
    ActiveFamilyContext membership,
    FamilyLedgerMetadata? meta,
    AppLocale locale,
  ) async {
    final bool bn = locale == AppLocale.bn;
    final String symbol = membership.family.currencySymbol;
    final List<FamilyAccount> allAccounts =
        meta?.accounts ?? const <FamilyAccount>[];

    final List<FamilyAccount> wallets = filterAllowedSourceAccounts(
      allAccounts,
      membership.member,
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

    String? selectedWalletId =
        wallets.any((FamilyAccount a) => a.id == entry.fromAccountId)
            ? entry.fromAccountId
            : (wallets.isNotEmpty ? wallets.first.id : null);

    String? pickCategory(TxKind k, String? preferredId) {
      final List<FamilyAccount> list =
          k == TxKind.income ? incomeCats : expenseCats;
      if (preferredId != null &&
          list.any((FamilyAccount a) => a.id == preferredId)) {
        return preferredId;
      }
      return list.isNotEmpty ? list.first.id : null;
    }

    String? selectedCategoryId = pickCategory(kind, entry.toAccountId);
    bool isSaving = false;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.cardWhite,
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

            return SafeArea(
              top: false,
              child: SingleChildScrollView(
                padding: EdgeInsets.fromLTRB(20, 16, 20, bottomInset),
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
                    Text(
                      bn ? '✏️ SMS এন্ট্রি এডিট করুন' : '✏️ Edit SMS Entry',
                      style: const TextStyle(
                        fontSize: 16.5,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF8FAFC),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: AppColors.borderSubtle),
                      ),
                      child: Text(
                        entry.rawMessage,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 11.5,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: ChoiceChip(
                            label: Text(bn ? 'খরচ' : 'Expense'),
                            selected: kind == TxKind.expense,
                            onSelected: (_) => setModalState(() {
                              kind = TxKind.expense;
                              selectedCategoryId =
                                  pickCategory(kind, selectedCategoryId);
                            }),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: ChoiceChip(
                            label: Text(bn ? 'আয়' : 'Income'),
                            selected: kind == TxKind.income,
                            onSelected: (_) => setModalState(() {
                              kind = TxKind.income;
                              selectedCategoryId =
                                  pickCategory(kind, selectedCategoryId);
                            }),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      key: const Key('cloud_sms_edit_amount_input'),
                      controller: amountCtrl,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: InputDecoration(
                        labelText: bn ? 'পরিমাণ ($symbol)' : 'Amount ($symbol)',
                      ),
                    ),
                    const SizedBox(height: 10),
                    if (wallets.isNotEmpty)
                      DropdownButtonFormField<String>(
                        initialValue: selectedWalletId,
                        isExpanded: true,
                        decoration: InputDecoration(
                          labelText: bn ? 'অ্যাকাউন্ট' : 'Account',
                        ),
                        items: wallets
                            .map(
                              (FamilyAccount a) => DropdownMenuItem<String>(
                                value: a.id,
                                child: Text(
                                  a.name,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            )
                            .toList(),
                        onChanged: (String? v) =>
                            setModalState(() => selectedWalletId = v),
                      ),
                    const SizedBox(height: 10),
                    if (activeCats.isNotEmpty)
                      DropdownButtonFormField<String>(
                        initialValue: selectedCategoryId,
                        isExpanded: true,
                        decoration: InputDecoration(
                          labelText: bn ? 'খাত (ক্যাটাগরি)' : 'Category',
                        ),
                        items: activeCats
                            .map(
                              (FamilyAccount c) => DropdownMenuItem<String>(
                                value: c.id,
                                child: Text(
                                  c.name,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            )
                            .toList(),
                        onChanged: (String? v) =>
                            setModalState(() => selectedCategoryId = v),
                      ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: descCtrl,
                      decoration: InputDecoration(
                        labelText: bn ? 'বিবরণ / নোট' : 'Description / Note',
                      ),
                    ),
                    const SizedBox(height: 16),
                    ElevatedButton(
                      key: const Key('cloud_sms_edit_save_btn'),
                      onPressed: isSaving
                          ? null
                          : () async {
                              final int? paisa =
                                  PaisaFormatter.parseToPaisa(amountCtrl.text);
                              if (paisa == null ||
                                  paisa <= 0 ||
                                  selectedWalletId == null ||
                                  selectedCategoryId == null) {
                                return;
                              }
                              setModalState(() => isSaving = true);
                              try {
                                final PendingSmsEntry edited = PendingSmsEntry(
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
                                if (ctx.mounted) Navigator.of(ctx).pop();
                                if (mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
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
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(content: Text(e.toString())),
                                  );
                                }
                              }
                            },
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.indigoStart,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 14),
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
                              bn ? '✓ সেভ ও লেজারে অ্যাড' : '✓ Save & Add to Ledger',
                              style: const TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                    ),
                  ],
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
                  const Text('📲', style: TextStyle(fontSize: 20)),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      bn
                          ? 'নতুন ব্যাংক/বিকাশ SMS (${PaisaFormatter.toLocalizedDigits(pending.length.toString(), locale)}টি)'
                          : 'Pending Bank/bKash SMS (${pending.length})',
                      style: const TextStyle(
                        fontSize: 16.5,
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
                    style: const TextStyle(
                      fontSize: 14,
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
                      final PendingSmsEntry item = pending[i];
                      final bool busy = _busyIds.contains(item.id);
                      final String catName =
                          accNames[item.toAccountId] ?? item.description;
                      final String walletName =
                          accNames[item.fromAccountId] ?? '';

                      return Container(
                        padding: const EdgeInsets.all(13),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF8FAFC),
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
                                    style: const TextStyle(
                                      fontSize: 14,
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
                                    fontSize: 15,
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
                              style: const TextStyle(
                                fontSize: 12,
                                color: AppColors.textSecondary,
                              ),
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
                                    side: const BorderSide(
                                      color: AppColors.borderSubtle,
                                    ),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                  ),
                                  icon: const Icon(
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
                                    side: const BorderSide(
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
                                      fontSize: 12,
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
                                      backgroundColor: AppColors.indigoStart,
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
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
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
