import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/models/accounting_models.dart';
import '../../core/money/paisa_formatter.dart';
import '../../core/supabase/supabase_client_provider.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/grouped_category_picker.dart';
import '../onboarding/onboarding_repository.dart';
import '../transactions/transactions_repository.dart';
import 'credit_card_emi_models.dart';
import 'credit_card_emi_repository.dart';
import 'credit_card_models.dart';

/// Opens the Add / Edit Credit Card EMI bottom sheet.
/// Supports BOTH creating a new EMI (converted purchase or already-running mid-cycle EMI)
/// and editing an existing EMI plan.
Future<bool?> showAddCreditCardEmiSheet(
  BuildContext context, {
  required CreditCard card,
  required String cardName,
  CreditCardEmi? existingEmi,
  String? initialTitle,
  int? initialPrincipalPaisa,
  int? initialTotalInstallments,
  String? initialExpenseAccountId,
  String? sourceEntryId,
}) {
  return showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: AppColors.cardWhite,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (BuildContext _) => _AddCreditCardEmiSheet(
      card: card,
      cardName: cardName,
      existingEmi: existingEmi,
      initialTitle: initialTitle,
      initialPrincipalPaisa: initialPrincipalPaisa,
      initialTotalInstallments: initialTotalInstallments,
      initialExpenseAccountId: initialExpenseAccountId,
      sourceEntryId: sourceEntryId,
    ),
  );
}

class _AddCreditCardEmiSheet extends ConsumerStatefulWidget {
  const _AddCreditCardEmiSheet({
    required this.card,
    required this.cardName,
    this.existingEmi,
    this.initialTitle,
    this.initialPrincipalPaisa,
    this.initialTotalInstallments,
    this.initialExpenseAccountId,
    this.sourceEntryId,
  });

  final CreditCard card;
  final String cardName;
  final CreditCardEmi? existingEmi;
  final String? initialTitle;
  final int? initialPrincipalPaisa;
  final int? initialTotalInstallments;
  final String? initialExpenseAccountId;
  final String? sourceEntryId;

  @override
  ConsumerState<_AddCreditCardEmiSheet> createState() =>
      _AddCreditCardEmiSheetState();
}

class _AddCreditCardEmiSheetState
    extends ConsumerState<_AddCreditCardEmiSheet> {
  final TextEditingController _titleCtrl = TextEditingController();
  final TextEditingController _principalCtrl = TextEditingController();
  final TextEditingController _monthlyCtrl = TextEditingController();
  final TextEditingController _totalCtrl = TextEditingController(text: '12');
  final TextEditingController _billedCtrl = TextEditingController(text: '0');
  final TextEditingController _interestCtrl = TextEditingController(text: '0');

  bool _isConvertMode = true; // true = Convert Purchase, false = Ongoing EMI
  String? _expenseAccountId;
  bool _saving = false;
  String? _error;

  bool get _isEditing => widget.existingEmi != null;

  @override
  void initState() {
    super.initState();
    final CreditCardEmi? e = widget.existingEmi;
    if (e != null) {
      _isConvertMode = false;
      _titleCtrl.text = e.title;
      _principalCtrl.text = (e.principalPaisa / 100.0).toStringAsFixed(2);
      _monthlyCtrl.text = (e.monthlyInstallmentPaisa / 100.0).toStringAsFixed(2);
      _totalCtrl.text = e.totalInstallments.toString();
      _billedCtrl.text = e.billedInstallments.toString();
      _interestCtrl.text = e.defaultInterestPaisa > 0
          ? (e.defaultInterestPaisa / 100.0).toStringAsFixed(2)
          : '0';
      _expenseAccountId = e.expenseAccountId;
    } else {
      if (widget.initialTitle != null && widget.initialTitle!.trim().isNotEmpty) {
        _titleCtrl.text = widget.initialTitle!.trim();
      }
      if (widget.initialTotalInstallments != null &&
          widget.initialTotalInstallments! >= 2) {
        _totalCtrl.text = widget.initialTotalInstallments!.toString();
      }
      if (widget.initialPrincipalPaisa != null &&
          widget.initialPrincipalPaisa! > 0) {
        _principalCtrl.text =
            (widget.initialPrincipalPaisa! / 100.0).toStringAsFixed(2);
        _autoComputeMonthly();
      }
      _expenseAccountId = widget.initialExpenseAccountId;
    }
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    _principalCtrl.dispose();
    _monthlyCtrl.dispose();
    _totalCtrl.dispose();
    _billedCtrl.dispose();
    _interestCtrl.dispose();
    super.dispose();
  }

  void _autoComputeMonthly() {
    final int? p = PaisaFormatter.parseToPaisa(_principalCtrl.text);
    final int? n = int.tryParse(_totalCtrl.text.trim());
    if (p != null && p > 0 && n != null && n >= 2) {
      final double each = (p / 100.0) / n;
      _monthlyCtrl.text = each.toStringAsFixed(2);
    }
  }

  void _autoComputePrincipal() {
    final int? m = PaisaFormatter.parseToPaisa(_monthlyCtrl.text);
    final int? n = int.tryParse(_totalCtrl.text.trim());
    if (m != null && m > 0 && n != null && n >= 2) {
      final double total = (m / 100.0) * n;
      _principalCtrl.text = total.toStringAsFixed(2);
    }
  }

  Future<void> _pickCategory() async {
    final AppLocale locale = ref.read(appLocaleProvider);
    final List<FamilyAccount> all =
        ref.read(familyLedgerMetadataProvider).value?.accounts ??
        const <FamilyAccount>[];
    final List<FamilyAccount> cats = all
        .where(
          (FamilyAccount a) =>
              !a.isArchived && a.accountType == AccountType.expense,
        )
        .toList();
    final FamilyAccount? picked = await showGroupedCategoryPicker(
      context,
      categories: cats,
      selectedCategoryId: _expenseAccountId,
      locale: locale,
      accountType: AccountType.expense,
    );
    if (picked != null && mounted) {
      setState(() => _expenseAccountId = picked.id);
    }
  }

  Future<void> _submit() async {
    final bool bn = ref.read(appLocaleProvider) == AppLocale.bn;
    final ActiveFamilyContext? membership =
        ref.read(currentMembershipProvider).value;
    if (membership == null || _saving) return;

    final String title = _titleCtrl.text.trim();
    final int totalInst = int.tryParse(_totalCtrl.text.trim()) ?? 0;
    final int billedInst = _isConvertMode
        ? 0
        : (int.tryParse(_billedCtrl.text.trim()) ?? 0);
    int principal = PaisaFormatter.parseToPaisa(_principalCtrl.text) ?? 0;
    int monthly = PaisaFormatter.parseToPaisa(_monthlyCtrl.text) ?? 0;
    final int defaultInterest =
        PaisaFormatter.parseToPaisa(_interestCtrl.text) ?? 0;

    if (principal <= 0 && monthly > 0 && totalInst >= 2) {
      principal = monthly * totalInst;
    }
    if (monthly <= 0 && principal > 0 && totalInst >= 2) {
      monthly = (principal / totalInst).round();
    }

    if (title.isEmpty) {
      setState(() {
        _error = bn
            ? 'EMI প্রোডাক্ট বা বিবরণের নাম লিখুন'
            : 'Enter a title for this EMI';
      });
      return;
    }
    if (totalInst < 2 || totalInst > 120) {
      setState(() {
        _error = bn
            ? 'মোট কিস্তি সংখ্যা ২ থেকে ১২০-এর মধ্যে হতে হবে'
            : 'Total installments must be between 2 and 120';
      });
      return;
    }
    if (billedInst < 0 || billedInst >= totalInst) {
      setState(() {
        _error = bn
            ? 'ইতিমধ্যে বিল হওয়া কিস্তি মোট কিস্তির চেয়ে কম হতে হবে'
            : 'Already billed installments must be less than total';
      });
      return;
    }
    if (principal <= 0 || monthly <= 0) {
      setState(() {
        _error = bn
            ? 'সঠিক মূল টাকা ও মাসিক কিস্তির পরিমাণ লিখুন'
            : 'Enter valid principal and monthly installment amounts';
      });
      return;
    }

    setState(() {
      _saving = true;
      _error = null;
    });

    try {
      final CreditCardEmiRepository repo = ref.read(
        creditCardEmiRepositoryProvider,
      );
      if (_isEditing) {
        await repo.updateEmi(
          emiId: widget.existingEmi!.id,
          title: title,
          principalPaisa: principal,
          monthlyInstallmentPaisa: monthly,
          totalInstallments: totalInst,
          billedInstallments: billedInst,
          defaultInterestPaisa: defaultInterest,
          expenseAccountId: _expenseAccountId,
        );
      } else {
        await repo.createEmi(
          familyId: membership.family.id,
          creditCardId: widget.card.id,
          title: title,
          principalPaisa: principal,
          monthlyInstallmentPaisa: monthly,
          totalInstallments: totalInst,
          billedInstallments: billedInst,
          defaultInterestPaisa: defaultInterest,
          expenseAccountId: _expenseAccountId,
          sourceEntryId: widget.sourceEntryId,
          reverseFromBill: false,
        );
      }
      invalidateAfterEmiMutation(ref);
      if (!mounted) return;
      Navigator.of(context).pop(true);
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              _isEditing
                  ? (bn ? '✓ EMI প্ল্যান আপডেট হয়েছে!' : '✓ EMI plan updated!')
                  : (bn
                        ? '✓ ক্রেডিট কার্ড EMI যুক্ত হয়েছে!'
                        : '✓ Credit Card EMI added!'),
            ),
            backgroundColor: AppColors.brandFill,
            behavior: SnackBarBehavior.floating,
          ),
        );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = e.toString();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final AppLocale locale = ref.watch(appLocaleProvider);
    final bool bn = locale == AppLocale.bn;
    final List<FamilyAccount> accounts =
        ref.watch(familyLedgerMetadataProvider).value?.accounts ??
        const <FamilyAccount>[];
    final String catLabel = _expenseAccountId != null
        ? (accounts
                  .where((FamilyAccount a) => a.id == _expenseAccountId)
                  .firstOrNull
                  ?.name ??
              (bn ? 'ক্যাটাগরি বাছুন' : 'Select Category'))
        : (bn ? 'ক্যাটাগরি বাছুন (ঐচ্ছিক)' : 'Select Category (Optional)');

    return Padding(
      padding: EdgeInsets.fromLTRB(
        18,
        14,
        18,
        MediaQuery.of(context).viewInsets.bottom + 18,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Row(
              children: <Widget>[
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        _isEditing
                            ? (bn
                                  ? 'ক্রেডিট কার্ড EMI এডিট করুন'
                                  : 'Edit Credit Card EMI')
                            : (bn
                                  ? 'ক্রেডিট কার্ড EMI যোগ করুন'
                                  : 'Add Credit Card EMI'),
                        style: const TextStyle(
                          fontSize: AppText.title,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      Text(
                        widget.cardName,
                        style: TextStyle(
                          fontSize: AppText.small,
                          color: AppColors.textSecondary,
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
            const SizedBox(height: 10),
            SegmentedButton<bool>(
              segments: <ButtonSegment<bool>>[
                ButtonSegment<bool>(
                  value: true,
                  label: Text(
                    bn ? 'নতুন EMI কনভার্ট' : 'Convert Purchase',
                    style: const TextStyle(fontSize: AppText.small),
                  ),
                ),
                ButtonSegment<bool>(
                  value: false,
                  label: Text(
                    bn ? 'আগে থেকে চলমান' : 'Already Running',
                    style: const TextStyle(fontSize: AppText.small),
                  ),
                ),
              ],
              selected: <bool>{_isConvertMode},
              onSelectionChanged: (Set<bool> s) => setState(() {
                _isConvertMode = s.first;
                if (_isConvertMode) _billedCtrl.text = '0';
              }),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('emi_title_field'),
              controller: _titleCtrl,
              decoration: InputDecoration(
                labelText: bn
                    ? 'প্রোডাক্ট / EMI নাম (যেমন: ওভেন, ফোন)'
                    : 'EMI Title (e.g. Oven, Phone)',
                isDense: true,
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: <Widget>[
                Expanded(
                  child: TextField(
                    key: const Key('emi_total_installments_field'),
                    controller: _totalCtrl,
                    keyboardType: TextInputType.number,
                    inputFormatters: <TextInputFormatter>[
                      FilteringTextInputFormatter.digitsOnly,
                    ],
                    onChanged: (_) => _autoComputeMonthly(),
                    decoration: InputDecoration(
                      labelText: bn ? 'মোট কিস্তি (মাস)' : 'Total Months',
                      isDense: true,
                    ),
                  ),
                ),
                if (!_isConvertMode) ...<Widget>[
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      key: const Key('emi_billed_installments_field'),
                      controller: _billedCtrl,
                      keyboardType: TextInputType.number,
                      inputFormatters: <TextInputFormatter>[
                        FilteringTextInputFormatter.digitsOnly,
                      ],
                      decoration: InputDecoration(
                        labelText: bn ? 'ইতিমধ্যে বিল হয়েছে' : 'Already Billed',
                        hintText: '7',
                        isDense: true,
                      ),
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: <Widget>[
                Expanded(
                  child: TextField(
                    key: const Key('emi_principal_field'),
                    controller: _principalCtrl,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    onChanged: (_) => _autoComputeMonthly(),
                    decoration: InputDecoration(
                      labelText: bn ? 'মোট আসল টাকা' : 'Total Principal',
                      hintText: '12475.30',
                      isDense: true,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    key: const Key('emi_monthly_field'),
                    controller: _monthlyCtrl,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    onChanged: (_) {
                      if (_principalCtrl.text.trim().isEmpty) {
                        _autoComputePrincipal();
                      }
                    },
                    decoration: InputDecoration(
                      labelText: bn ? 'মাসিক কিস্তি' : 'Monthly EMI',
                      hintText: '1039.61',
                      isDense: true,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            TextField(
              key: const Key('emi_interest_field'),
              controller: _interestCtrl,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: InputDecoration(
                labelText: bn
                    ? 'মাসিক EMI ইন্টারেস্ট চার্জ (০% হলে ০)'
                    : 'Monthly EMI Interest Charge (0 if 0%)',
                isDense: true,
              ),
            ),
            const SizedBox(height: 10),
            InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: _pickCategory,
              child: InputDecorator(
                decoration: InputDecoration(
                  labelText: bn
                      ? 'কিস্তির খরচের খাত (সার্চ করুন)'
                      : 'Expense Category (Searchable)',
                  isDense: true,
                  suffixIcon: const Icon(Icons.search_rounded),
                ),
                child: Text(
                  catLabel,
                  style: TextStyle(
                    fontSize: AppText.label,
                    fontWeight: FontWeight.w700,
                    color: AppColors.indigoStart,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AppColors.tealSoft,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: AppColors.indigoStart.withValues(alpha: 0.25),
                ),
              ),
              child: Text(
                bn
                    ? 'EMI আপনার কার্ডের মোট দায়েরই অংশ — আলাদা করে দায় বাড়াবে না। মোট দায়ের মধ্যে কত টাকা EMI-তে ব্লক আছে তা এখানে আলাদাভাবে ট্র্যাক হবে।'
                    : 'EMI is part of your card\'s total liability — it will never double-count your debt or available limit.',
                style: TextStyle(
                  fontSize: AppText.small,
                  color: AppColors.textSecondary,
                ),
              ),
            ),
            if (_error != null) ...<Widget>[
              const SizedBox(height: 8),
              Text(
                _error!,
                style: TextStyle(
                  color: AppColors.expenseRed,
                  fontSize: AppText.small,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
            const SizedBox(height: 14),
            FilledButton(
              key: const Key('emi_save_btn'),
              onPressed: _saving ? null : _submit,
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.brandFill,
                padding: const EdgeInsets.symmetric(vertical: 13),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              child: _saving
                  ? const SizedBox(
                      width: 17,
                      height: 17,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : Text(
                      bn ? '✓ EMI প্ল্যান সেভ করুন' : '✓ Save EMI Plan',
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Safeguard 2: Opens the Early Settlement sheet to close an active EMI ahead of
/// schedule, releasing any remaining Deferred EMI balance cleanly.
Future<bool?> showEarlySettleEmiSheet(
  BuildContext context, {
  required CreditCardEmi emi,
  required String cardName,
  required String currencySymbol,
}) {
  return showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: AppColors.cardWhite,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (BuildContext _) => _EarlySettleEmiSheet(
      emi: emi,
      cardName: cardName,
      currencySymbol: currencySymbol,
    ),
  );
}

class _EarlySettleEmiSheet extends ConsumerStatefulWidget {
  const _EarlySettleEmiSheet({
    required this.emi,
    required this.cardName,
    required this.currencySymbol,
  });

  final CreditCardEmi emi;
  final String cardName;
  final String currencySymbol;

  @override
  ConsumerState<_EarlySettleEmiSheet> createState() =>
      _EarlySettleEmiSheetState();
}

class _EarlySettleEmiSheetState extends ConsumerState<_EarlySettleEmiSheet> {
  static const Uuid _uuid = Uuid();
  final TextEditingController _feeCtrl = TextEditingController(text: '0');
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _feeCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_saving) return;
    final bool bn = ref.read(appLocaleProvider) == AppLocale.bn;
    final int feeP = PaisaFormatter.parseToPaisa(_feeCtrl.text) ?? 0;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await ref
          .read(creditCardEmiRepositoryProvider)
          .settleEarly(
            emiId: widget.emi.id,
            clientTxId: _uuid.v4(),
            earlyFeePaisa: feeP,
          );
      invalidateAfterEmiMutation(ref);
      if (!mounted) return;
      Navigator.of(context).pop(true);
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              bn
                  ? '✓ EMI আগাম সেটেল সম্পন্ন হয়েছে!'
                  : '✓ EMI settled early!',
            ),
            backgroundColor: AppColors.brandFill,
            behavior: SnackBarBehavior.floating,
          ),
        );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = e.toString();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final AppLocale locale = ref.watch(appLocaleProvider);
    final bool bn = locale == AppLocale.bn;
    final String remStr = PaisaFormatter.format(
      widget.emi.remainingPrincipalPaisa,
      symbol: widget.currencySymbol,
      locale: locale,
    );
    return Padding(
      padding: EdgeInsets.fromLTRB(
        18,
        14,
        18,
        MediaQuery.of(context).viewInsets.bottom + 18,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      bn ? 'EMI আগাম সেটেল করুন' : 'Early Settle EMI',
                      style: const TextStyle(
                        fontSize: AppText.title,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    Text(
                      '${widget.emi.title} · ${widget.cardName}',
                      style: TextStyle(
                        fontSize: AppText.small,
                        color: AppColors.textSecondary,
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
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: AppColors.purpleSoft,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(
              widget.emi.isDeferredExpense
                  ? (bn
                        ? 'বাকি $remStr একসাথে এই মাসের খরচে সমন্বয় হয়ে EMI বন্ধ হয়ে যাবে।'
                        : 'Remaining $remStr will be released into this month\'s expense and EMI will be marked Completed.')
                  : (bn
                        ? 'এই EMI প্ল্যানটি সম্পন্ন (Completed) হিসেবে বন্ধ হয়ে যাবে।'
                        : 'This EMI plan will be marked Completed.'),
              style: TextStyle(
                fontSize: AppText.small,
                color: AppColors.purpleText,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _feeCtrl,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(
              labelText: bn
                  ? 'আগাম ক্লোজার ফি / চার্জ (না থাকলে ০)'
                  : 'Early Settlement Fee (0 if none)',
              isDense: true,
            ),
          ),
          if (_error != null) ...<Widget>[
            const SizedBox(height: 8),
            Text(
              _error!,
              style: TextStyle(
                color: AppColors.expenseRed,
                fontSize: AppText.small,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
          const SizedBox(height: 14),
          FilledButton(
            onPressed: _saving ? null : _submit,
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.purpleFill,
              padding: const EdgeInsets.symmetric(vertical: 13),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            child: _saving
                ? const SizedBox(
                    width: 17,
                    height: 17,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : Text(
                    bn ? '✓ আগাম সেটেল নিশ্চিত করুন' : '✓ Confirm Early Settle',
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
          ),
        ],
      ),
    );
  }
}

/// Opens the 1-tap Monthly EMI Installment Billing sheet (with optional
/// editable EMI Interest Charge for reducing-balance interest EMIs).
Future<bool?> showPostEmiInstallmentSheet(
  BuildContext context, {
  required CreditCardEmi emi,
  required String cardName,
  required String currencySymbol,
}) {
  return showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: AppColors.cardWhite,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (BuildContext _) => _PostEmiInstallmentSheet(
      emi: emi,
      cardName: cardName,
      currencySymbol: currencySymbol,
    ),
  );
}

class _PostEmiInstallmentSheet extends ConsumerStatefulWidget {
  const _PostEmiInstallmentSheet({
    required this.emi,
    required this.cardName,
    required this.currencySymbol,
  });

  final CreditCardEmi emi;
  final String cardName;
  final String currencySymbol;

  @override
  ConsumerState<_PostEmiInstallmentSheet> createState() =>
      _PostEmiInstallmentSheetState();
}

class _PostEmiInstallmentSheetState
    extends ConsumerState<_PostEmiInstallmentSheet> {
  static const Uuid _uuid = Uuid();
  late final TextEditingController _instCtrl;
  late final TextEditingController _intCtrl;
  final DateTime _date = DateTime.now();
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _instCtrl = TextEditingController(
      text: (widget.emi.monthlyInstallmentPaisa / 100).toStringAsFixed(2),
    );
    _intCtrl = TextEditingController(
      text: widget.emi.defaultInterestPaisa > 0
          ? (widget.emi.defaultInterestPaisa / 100).toStringAsFixed(2)
          : '0',
    );
  }

  @override
  void dispose() {
    _instCtrl.dispose();
    _intCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final bool bn = ref.read(appLocaleProvider) == AppLocale.bn;
    final int inst = PaisaFormatter.parseToPaisa(_instCtrl.text) ?? 0;
    final int interest = PaisaFormatter.parseToPaisa(_intCtrl.text) ?? 0;
    if (inst <= 0) {
      setState(() {
        _error = bn ? 'সঠিক কিস্তির পরিমাণ লিখুন' : 'Enter valid installment';
      });
      return;
    }

    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await ref
          .read(creditCardEmiRepositoryProvider)
          .postInstallment(
            emiId: widget.emi.id,
            clientTxId: _uuid.v4(),
            entryDate: _date,
            installmentPaisa: inst,
            interestPaisa: interest,
          );
      invalidateAfterEmiMutation(ref);
      if (!mounted) return;
      Navigator.of(context).pop(true);
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              bn
                  ? '✓ কিস্তি #${widget.emi.billedInstallments + 1} কার্ড বিলে যোগ হয়েছে!'
                  : '✓ Installment #${widget.emi.billedInstallments + 1} posted to card bill!',
            ),
            backgroundColor: AppColors.brandFill,
            behavior: SnackBarBehavior.floating,
          ),
        );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = e.toString();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final AppLocale locale = ref.watch(appLocaleProvider);
    final bool bn = locale == AppLocale.bn;
    final int nextNum = widget.emi.billedInstallments + 1;
    final int instP = PaisaFormatter.parseToPaisa(_instCtrl.text) ?? 0;
    final int intP = PaisaFormatter.parseToPaisa(_intCtrl.text) ?? 0;
    final int totalP = instP + intP;

    return Padding(
      padding: EdgeInsets.fromLTRB(
        18,
        14,
        18,
        MediaQuery.of(context).viewInsets.bottom + 18,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Text(
            bn
                ? '${widget.emi.title} · কিস্তি $nextNum/${widget.emi.totalInstallments}'
                : '${widget.emi.title} · Installment $nextNum/${widget.emi.totalInstallments}',
            style: const TextStyle(fontSize: AppText.title, fontWeight: FontWeight.w800),
          ),
          Text(
            widget.cardName,
            style: TextStyle(
              fontSize: AppText.small,
              color: AppColors.textSecondary,
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _instCtrl,
            onChanged: (_) => setState(() {}),
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(
              labelText: bn ? 'আসল কিস্তি (${widget.currencySymbol})' : 'Principal Installment',
              isDense: true,
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _intCtrl,
            onChanged: (_) => setState(() {}),
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(
              labelText: bn
                  ? 'EMI ইন্টারেস্ট চার্জ (০% হলে ০)'
                  : 'EMI Interest Charge (0 if 0%)',
              isDense: true,
            ),
          ),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            decoration: BoxDecoration(
              color: AppColors.purpleSoft,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: <Widget>[
                    Text(
                      bn ? 'মাসিক কিস্তি + সুদ' : 'Installment + Interest',
                      style: const TextStyle(
                        fontSize: AppText.small,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(
                      PaisaFormatter.format(
                        totalP,
                        symbol: widget.currencySymbol,
                        locale: locale,
                      ),
                      style: TextStyle(
                        fontSize: AppText.body,
                        fontWeight: FontWeight.w900,
                        color: AppColors.purpleText,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  widget.emi.isDeferredExpense
                      ? (bn
                            ? 'মূল কিস্তি এই মাসের খরচে যুক্ত হবে — কার্ডের মোট দায় ডাবল-কাউন্ট হবে না।'
                            : 'Principal posts to this month\'s expense without double-counting card debt.')
                      : (bn
                            ? 'আগে থেকে চলমান EMI — কিস্তি আপডেট হবে, শুধু সুদ থাকলেই লেজারে যোগ হবে।'
                            : 'Pre-existing EMI — advances count; only new interest posts to ledger.'),
                  style: TextStyle(
                    fontSize: AppText.caption,
                    color: AppColors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          if (_error != null) ...<Widget>[
            const SizedBox(height: 8),
            Text(
              _error!,
              style: TextStyle(
                color: AppColors.expenseRed,
                fontSize: AppText.small,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
          const SizedBox(height: 14),
          FilledButton(
            onPressed: _saving ? null : _submit,
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.brandFill,
              padding: const EdgeInsets.symmetric(vertical: 13),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            child: _saving
                ? const SizedBox(
                    width: 17,
                    height: 17,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : Text(
                    bn ? '✓ কিস্তি বিল পোস্ট করুন' : '✓ Post Installment',
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
          ),
        ],
      ),
    );
  }
}
