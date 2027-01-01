import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';
import '../../core/widgets/calculator.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/models/accounting_models.dart';
import '../../core/money/paisa_formatter.dart';
import '../../core/supabase/supabase_client_provider.dart';
import '../../core/theme/app_theme.dart';
import '../onboarding/onboarding_repository.dart';
import '../transactions/quick_entry_sheet.dart';
import '../transactions/transactions_repository.dart';
import 'investment_models.dart';
import 'investment_repository.dart';

/// Picks between Bengali and English copy.
String tr(AppStrings s, String bn, String en) => s.isBengali ? bn : en;

/// Maps investment RPC failures to a localized message.
String mapInvestmentError(Object error, AppStrings s) {
  final String msg =
      error is PostgrestException ? error.message : error.toString();
  if (msg.contains('FORBIDDEN_HEAD_ONLY')) {
    return tr(s, 'এই কাজটি শুধুমাত্র পরিবারের প্রধান করতে পারবেন',
        'Only the family head can perform this action');
  }
  if (msg.contains('MONTH_LOCKED')) {
    return tr(s, 'নির্বাচিত তারিখটি লক করা মাসের মধ্যে পড়েছে',
        'Selected date falls within a locked month');
  }
  if (msg.contains('INCOME_ACCOUNT_REQUIRED')) {
    return tr(s, 'আগে এই বিনিয়োগে আয়ের ক্যাটাগরি বেছে নিন (সংশোধন)',
        'Choose an income category on this investment first (Edit)');
  }
  if (msg.contains('TDS_ACCOUNT_REQUIRED')) {
    return tr(s, 'আগে এই বিনিয়োগে TDS-এর খরচ ক্যাটাগরি বেছে নিন (সংশোধন)',
        'Choose a TDS expense category on this investment first (Edit)');
  }
  if (msg.contains('DUPLICATE_PAYMENT')) {
    return tr(s, 'এই কিস্তি আগেই লেখা হয়েছে', 'This period is already recorded');
  }
  if (msg.contains('INSUFFICIENT_BALANCE')) {
    return tr(s, 'ফেরত আসলের অঙ্ক বিনিয়োগ অ্যাকাউন্টের ব্যালেন্সের চেয়ে বেশি',
        'Principal returned exceeds the investment balance');
  }
  if (msg.contains('INVESTMENT_ALREADY_LINKED')) {
    return tr(s, 'এই অ্যাকাউন্টে আগেই বিনিয়োগের তথ্য আছে',
        'This account already has investment details');
  }
  if (msg.contains('INVALID_AMOUNT')) {
    return tr(s, 'সঠিক অঙ্ক লিখুন (TDS মোট মুনাফার বেশি হতে পারবে না)',
        'Enter valid amounts (TDS cannot exceed gross interest)');
  }
  if (msg.contains('INVALID_ACCOUNT_PAIRING')) {
    return tr(s, 'অ্যাকাউন্ট বা ক্যাটাগরি ঠিক নেই, আবার বেছে নিন',
        'Account or category is not valid, please choose again');
  }
  if (msg.contains('INVALID_INPUT')) {
    return tr(s, 'সব প্রয়োজনীয় তথ্য সঠিকভাবে পূরণ করুন',
        'Please fill in all required fields');
  }
  return s.genericError;
}

String kindLabel(InvestmentKind kind, AppStrings s) {
  switch (kind) {
    case InvestmentKind.fdr:
      return tr(s, 'এফডিআর', 'FDR');
    case InvestmentKind.sanchayapatra:
      return tr(s, 'সঞ্চয়পত্র', 'Savings Certificate');
    case InvestmentKind.dps:
      return tr(s, 'ডিপিএস', 'DPS');
    case InvestmentKind.other:
      return tr(s, 'অন্যান্য', 'Other');
  }
}

String frequencyLabel(PayoutFrequency f, AppStrings s) {
  switch (f) {
    case PayoutFrequency.monthly:
      return tr(s, 'মাসিক', 'Monthly');
    case PayoutFrequency.quarterly:
      return tr(s, '৩ মাস পরপর', 'Quarterly');
    case PayoutFrequency.halfYearly:
      return tr(s, 'ষণ্মাসিক', 'Half-yearly');
    case PayoutFrequency.yearly:
      return tr(s, 'বাৎসরিক', 'Yearly');
    case PayoutFrequency.atMaturity:
      return tr(s, 'মেয়াদশেষে', 'At maturity');
  }
}

String statusLabel(InvestmentStatus st, AppStrings s) {
  switch (st) {
    case InvestmentStatus.active:
      return tr(s, 'চলমান', 'Active');
    case InvestmentStatus.matured:
      return tr(s, 'মেয়াদ শেষ', 'Matured');
    case InvestmentStatus.closed:
      return tr(s, 'বন্ধ', 'Closed');
  }
}

String paymentKindLabel(InvestmentPaymentKind k, AppStrings s) {
  switch (k) {
    case InvestmentPaymentKind.interest:
      return tr(s, 'মুনাফা', 'Interest');
    case InvestmentPaymentKind.installment:
      return tr(s, 'কিস্তি', 'Installment');
    case InvestmentPaymentKind.maturity:
      return tr(s, 'মেয়াদপূর্তি', 'Maturity');
  }
}

String formatDate(DateTime d, AppLocale locale) {
  final String raw =
      '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';
  return PaisaFormatter.toLocalizedDigits(raw, locale);
}

/// Parses a localized decimal such as `১১.৫২` or `11.52` to a double.
double? parseDecimal(String input) {
  const String bn = '০১২৩৪৫৬৭৮৯';
  final StringBuffer buf = StringBuffer();
  for (final int unit in input.trim().replaceAll(',', '.').runes) {
    final String ch = String.fromCharCode(unit);
    final int idx = bn.indexOf(ch);
    buf.write(idx >= 0 ? idx.toString() : ch);
  }
  final String text = buf.toString().replaceAll('%', '').trim();
  if (text.isEmpty) {
    return null;
  }
  return double.tryParse(text);
}

String formatPercent(double value) {
  final String text = value.toStringAsFixed(4);
  return text.replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '');
}

String plainAmount(int paisa) {
  final int taka = paisa ~/ 100;
  final int rem = paisa % 100;
  return rem == 0 ? '$taka' : '$taka.${rem.toString().padLeft(2, '0')}';
}

Future<DateTime?> _pickDate(
  BuildContext context,
  DateTime initial,
  AppStrings s,
) {
  return showDatePicker(
    context: context,
    initialDate: initial,
    firstDate: DateTime(2000),
    lastDate: DateTime(DateTime.now().year + 40, 12, 31),
    helpText: s.dateLabel,
  );
}

class SheetShell extends StatelessWidget {
  const SheetShell({super.key, required this.title, required this.child});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final double bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    final double maxHeight = MediaQuery.sizeOf(context).height * 0.92;
    return Material(
      color: Colors.transparent,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: Container(
          decoration: BoxDecoration(
            color: AppColors.cardWhite,
            borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
          ),
          padding: EdgeInsets.only(bottom: bottomInset),
          child: SafeArea(
            top: false,
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 22),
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
                  const SizedBox(height: 14),
                  Text(title, style: Theme.of(context).textTheme.titleLarge),
                  const SizedBox(height: 16),
                  child,
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class SheetErrorBanner extends StatelessWidget {
  const SheetErrorBanner(this.message, {super.key});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.expenseSoft,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        message,
        style: TextStyle(color: AppColors.expenseRed),
      ),
    );
  }
}

class AccountDropdown extends StatelessWidget {
  const AccountDropdown({
    super.key,
    required this.fieldKey,
    required this.label,
    required this.value,
    required this.accounts,
    required this.onChanged,
    this.allowNone = true,
    this.noneLabel = '—',
    this.itemLabel,
  });

  final String Function(FamilyAccount account)? itemLabel;
  final Key fieldKey;
  final String label;
  final String? value;
  final List<FamilyAccount> accounts;
  final ValueChanged<String?> onChanged;
  final bool allowNone;
  final String noneLabel;

  @override
  Widget build(BuildContext context) {
    final String? safeValue =
        accounts.any((FamilyAccount a) => a.id == value) ? value : null;
    return DropdownButtonFormField<String?>(
      key: fieldKey,
      initialValue: safeValue,
      isExpanded: true,
      decoration: InputDecoration(labelText: label),
      items: <DropdownMenuItem<String?>>[
        if (allowNone)
          DropdownMenuItem<String?>(value: null, child: Text(
              noneLabel,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            )),
        ...accounts.map(
          (FamilyAccount a) => DropdownMenuItem<String?>(
            value: a.id,
            child: Text(
              itemLabel?.call(a) ?? a.name,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ),
      ],
      onChanged: onChanged,
    );
  }
}

/// Opens the Head-only create/edit sheet. Pass [investment] to edit.
Future<bool?> showInvestmentFormSheet(
  BuildContext context, {
  Investment? investment,
  FamilyAccount? presetAccount,
}) {
  return showBlurredModalSheet<bool>(
    context,
    child: InvestmentFormSheet(
      investment: investment,
      presetAccount: presetAccount,
    ),
  );
}

/// Create or fully edit an investment (every field is editable).
class InvestmentFormSheet extends ConsumerStatefulWidget {
  const InvestmentFormSheet({super.key, this.investment, this.presetAccount});

  final Investment? investment;
  final FamilyAccount? presetAccount;

  @override
  ConsumerState<InvestmentFormSheet> createState() =>
      _InvestmentFormSheetState();
}

class _InvestmentFormSheetState extends ConsumerState<InvestmentFormSheet> {
  static const Uuid _uuid = Uuid();

  late final String _clientTxId = _uuid.v4();
  late final TextEditingController _name;
  late final TextEditingController _institution;
  late final TextEditingController _reference;
  late final TextEditingController _principal;
  late final TextEditingController _rate;
  late final TextEditingController _tds;
  late final TextEditingController _installment;
  late final TextEditingController _expectedInterest;
  late final TextEditingController _notes;

  late InvestmentKind _kind;
  late PayoutFrequency _frequency;
  late InvestmentStatus _status;
  late DateTime _start;
  DateTime? _maturity;
  String? _payoutId;
  String? _incomeId;
  String? _tdsId;
  String? _linkedAccountId;
  String? _ownerMemberId;
  String? _fundingAccountId;
  late bool _useExistingAccount;
  bool _defaultsApplied = false;
  bool _submitting = false;
  String? _error;

  bool get _isEdit => widget.investment != null;

  @override
  void initState() {
    super.initState();
    final Investment? inv = widget.investment;
    _name = TextEditingController(text: inv?.name ?? '');
    _institution = TextEditingController(text: inv?.institution ?? '');
    _reference = TextEditingController(text: inv?.referenceNo ?? '');
    _principal = TextEditingController(
      text: inv != null && inv.principalPaisa > 0
          ? plainAmount(inv.principalPaisa)
          : '',
    );
    _rate = TextEditingController(
      text: inv != null ? formatPercent(inv.ratePercent) : '',
    );
    _tds = TextEditingController(
      text: inv != null ? formatPercent(inv.tdsPercent) : '10',
    );
    _installment = TextEditingController(
      text: inv != null && inv.installmentPaisa > 0
          ? plainAmount(inv.installmentPaisa)
          : '',
    );
    _expectedInterest = TextEditingController(
      text: inv != null && inv.expectedMaturityInterestPaisa > 0
          ? plainAmount(inv.expectedMaturityInterestPaisa)
          : '',
    );
    _notes = TextEditingController(text: inv?.notes ?? '');
    _kind = inv?.kind ??
        (widget.presetAccount != null
            ? InvestmentKind.fdr
            : InvestmentKind.sanchayapatra);
    _frequency = inv?.frequency ?? PayoutFrequency.quarterly;
    _status = inv?.status ?? InvestmentStatus.active;
    _start = inv?.startDate ?? DateTime.now();
    _maturity = inv?.maturityDate;
    _payoutId = inv?.payoutAccountId;
    _incomeId = inv?.incomeAccountId;
    _tdsId = inv?.tdsAccountId;
    _useExistingAccount = widget.presetAccount != null;
    _linkedAccountId = widget.presetAccount?.id;
    if (widget.presetAccount != null && inv == null) {
      _name.text = widget.presetAccount!.name;
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _institution.dispose();
    _reference.dispose();
    _principal.dispose();
    _rate.dispose();
    _tds.dispose();
    _installment.dispose();
    _expectedInterest.dispose();
    _notes.dispose();
    super.dispose();
  }

  String? _findCategory(
    List<FamilyAccount> accounts,
    AccountType type,
    List<String> needles,
  ) {
    for (final String needle in needles) {
      for (final FamilyAccount a in accounts) {
        if (a.accountType == type &&
            !a.isArchived &&
            !a.isSystem &&
            a.name.contains(needle)) {
          return a.id;
        }
      }
    }
    return null;
  }

  void _applyDefaults(List<FamilyAccount> accounts) {
    if (_defaultsApplied || _isEdit) {
      return;
    }
    _defaultsApplied = true;
    _incomeId ??= _findCategory(accounts, AccountType.income, <String>[
      if (_kind == InvestmentKind.dps) 'ডিপিএস',
      if (_kind == InvestmentKind.sanchayapatra) 'সঞ্চয়পত্র',
      'এফডিআর',
      'মুনাফা',
    ]);
    _tdsId ??= _findCategory(
      accounts,
      AccountType.expense,
      <String>['আয়কর', 'ট্যাক্স', 'Tax'],
    );
  }

  Future<void> _submit(
    ActiveFamilyContext membership,
    AppStrings s,
  ) async {
    if (_submitting) {
      return;
    }
    final String name = _name.text.trim();
    if (name.isEmpty) {
      setState(() => _error = tr(s, 'বিনিয়োগের নাম লিখুন', 'Enter a name'));
      return;
    }
    final bool isDps = _kind == InvestmentKind.dps;

    int parseMoney(TextEditingController c) =>
        c.text.trim().isEmpty ? 0 : (PaisaFormatter.parseToPaisa(c.text) ?? -1);

    final int principal = parseMoney(_principal);
    final int installment = parseMoney(_installment);
    final int expectedInterest = parseMoney(_expectedInterest);
    if (principal < 0 || installment < 0 || expectedInterest < 0) {
      setState(() => _error = tr(s, 'সঠিক টাকার অঙ্ক লিখুন', 'Enter valid amounts'));
      return;
    }
    final double rate = _rate.text.trim().isEmpty ? 0 : (parseDecimal(_rate.text) ?? -1);
    final double tds = _tds.text.trim().isEmpty ? 0 : (parseDecimal(_tds.text) ?? -1);
    if (rate < 0 || rate > 100 || tds < 0 || tds > 100) {
      setState(() => _error = tr(
            s,
            'হার ও TDS ০ থেকে ১০০ এর মধ্যে হতে হবে',
            'Rate and TDS must be between 0 and 100',
          ));
      return;
    }
    if (_maturity != null && _maturity!.isBefore(_start)) {
      setState(() => _error = tr(
            s,
            'মেয়াদশেষের তারিখ শুরুর তারিখের আগে হতে পারে না',
            'Maturity date cannot be before the start date',
          ));
      return;
    }
    if (!_isEdit && _useExistingAccount && _linkedAccountId == null) {
      setState(() => _error = tr(s, 'একটি অ্যাকাউন্ট বেছে নিন', 'Choose an account'));
      return;
    }

    final Map<String, dynamic> data = <String, dynamic>{
      'kind': _kind.dbValue,
      'name': name,
      'institution': _institution.text.trim(),
      'reference_no': _reference.text.trim(),
      'principal_paisa': principal,
      'rate_percent': rate,
      'tds_percent': tds,
      'payout_frequency':
          (isDps ? PayoutFrequency.atMaturity : _frequency).dbValue,
      'start_date': formatSqlDate(_start),
      'maturity_date': _maturity == null ? null : formatSqlDate(_maturity!),
      'installment_paisa': installment,
      'expected_maturity_interest_paisa': expectedInterest,
      'payout_account_id': _payoutId,
      'income_account_id': _incomeId,
      'tds_account_id': _tdsId,
      'notes': _notes.text.trim(),
      if (_isEdit) 'status': _status.dbValue,
      if (!_isEdit && _useExistingAccount) 'account_id': _linkedAccountId,
      if (!_isEdit && !_useExistingAccount && _ownerMemberId != null)
        'owner_member_id': _ownerMemberId,
    };

    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      await ref.read(investmentRepositoryProvider).save(
            familyId: membership.family.id,
            investmentId: widget.investment?.id,
            data: data,
            fundingAccountId:
                (!_isEdit && !_useExistingAccount) ? _fundingAccountId : null,
            purchaseDate: _start,
            clientTxId: _clientTxId,
          );
      invalidateAfterInvestmentMutation(ref);
      if (mounted) {
        Navigator.of(context).pop(true);
      }
    } catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _submitting = false;
        _error = mapInvestmentError(error, s);
      });
    }
  }

  Widget _dateButton({
    required Key key,
    required String label,
    required DateTime? value,
    required AppLocale locale,
    required VoidCallback onTap,
    VoidCallback? onClear,
  }) {
    return Row(
      children: <Widget>[
        Expanded(
          child: OutlinedButton.icon(
            key: key,
            onPressed: _submitting ? null : onTap,
            icon: const Icon(Icons.calendar_today_rounded, size: 16),
            label: Text(
              '$label: ${value == null ? '—' : formatDate(value, locale)}',
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ),
        if (onClear != null && value != null)
          IconButton(
            onPressed: _submitting ? null : onClear,
            icon: const Icon(Icons.close_rounded),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final AppLocale locale = ref.watch(appLocaleProvider);
    final AppStrings s = AppStrings.of(locale);
    final ActiveFamilyContext? membership =
        ref.watch(currentMembershipProvider).value;
    final FamilyLedgerMetadata? metadata =
        ref.watch(familyLedgerMetadataProvider).value;
    final InvestmentsData investments =
        ref.watch(investmentsProvider).value ?? const InvestmentsData();

    final List<FamilyAccount> accounts =
        (metadata?.accounts ?? const <FamilyAccount>[])
            .where((FamilyAccount a) => !a.isSystem && !a.isArchived)
            .toList();
    final List<FamilyAccount> liquid =
        accounts.where((FamilyAccount a) => a.isLiquid).toList();
    final List<FamilyAccount> incomeCats = accounts
        .where((FamilyAccount a) => a.accountType == AccountType.income)
        .toList();
    final List<FamilyAccount> expenseCats = accounts
        .where((FamilyAccount a) => a.accountType == AccountType.expense)
        .toList();
    final Set<String> linkedIds =
        investments.investments.map((Investment i) => i.accountId).toSet();
    final List<FamilyAccount> linkable = accounts
        .where(
          (FamilyAccount a) =>
              a.accountType == AccountType.asset &&
              (a.subtype == AccountSubtype.savings ||
                  a.subtype == AccountSubtype.fixedAsset) &&
              !linkedIds.contains(a.id),
        )
        .toList();
    if (metadata != null) {
      _applyDefaults(accounts);
    }
    final List<FamilyMember> members = (metadata?.members ?? const <FamilyMember>[])
        .where((FamilyMember m) => m.isActive)
        .toList();
    final String symbol = membership?.family.currencySymbol ?? r'$';
    final bool isDps = _kind == InvestmentKind.dps;

    return SheetShell(
      title: _isEdit
          ? tr(s, 'বিনিয়োগ সংশোধন', 'Edit Investment')
          : tr(s, 'নতুন বিনিয়োগ', 'New Investment'),
      child: membership == null
          ? Text(s.genericError)
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: InvestmentKind.values
                      .map(
                        (InvestmentKind k) => ChoiceChip(
                          key: Key('investment_kind_${k.dbValue}'),
                          label: Text(kindLabel(k, s)),
                          selected: _kind == k,
                          onSelected: _submitting
                              ? null
                              : (_) => setState(() => _kind = k),
                        ),
                      )
                      .toList(),
                ),
                const SizedBox(height: 14),
                TextField(
                  key: const Key('investment_name_input'),
                  controller: _name,
                  decoration: InputDecoration(
                    labelText: tr(s, 'নাম', 'Name'),
                    hintText: tr(s, 'যেমন: আফসানার FDR ৫ লাখ', 'e.g. Savings certificate'),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _institution,
                  decoration: InputDecoration(
                    labelText: tr(s, 'ব্যাংক / প্রতিষ্ঠান', 'Bank / Institution'),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _reference,
                  decoration: InputDecoration(
                    labelText: tr(s, 'হিসাব/সার্টিফিকেট নম্বর (ঐচ্ছিক)', 'Account / certificate no. (optional)'),
                  ),
                ),
                if (!_isEdit) ...<Widget>[
                  const SizedBox(height: 14),
                  Wrap(
                    spacing: 8,
                    children: <Widget>[
                      ChoiceChip(
                        key: const Key('investment_new_account_chip'),
                        label: Text(tr(s, 'নতুন কিনছি', 'New purchase')),
                        selected: !_useExistingAccount,
                        onSelected: _submitting
                            ? null
                            : (_) => setState(() => _useExistingAccount = false),
                      ),
                      ChoiceChip(
                        key: const Key('investment_existing_account_chip'),
                        label: Text(tr(s, 'আগে থেকেই আছে (অ্যাকাউন্টে যুক্ত করুন)', 'Already exists (link account)')),
                        selected: _useExistingAccount,
                        onSelected: _submitting
                            ? null
                            : (_) => setState(() => _useExistingAccount = true),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  if (_useExistingAccount)
                    AccountDropdown(
                      fieldKey: const Key('investment_link_account_dropdown'),
                      label: tr(s, 'সঞ্চয়/স্থায়ী সম্পদ অ্যাকাউন্ট', 'Savings / fixed-asset account'),
                      value: _linkedAccountId,
                      accounts: linkable,
                      allowNone: false,
                      onChanged: (String? id) => setState(() {
                        _linkedAccountId = id;
                        final FamilyAccount? picked = linkable
                            .where((FamilyAccount a) => a.id == id)
                            .firstOrNull;
                        if (picked != null && _name.text.trim().isEmpty) {
                          _name.text = picked.name;
                        }
                      }),
                    )
                  else ...<Widget>[
                    AccountDropdown(
                      fieldKey: const Key('investment_funding_dropdown'),
                      label: tr(s, 'কোন অ্যাকাউন্ট থেকে টাকা যাবে', 'Pay from account'),
                      value: _fundingAccountId,
                      accounts: liquid,
                      noneLabel: tr(s, 'কোনো অ্যাকাউন্ট থেকে কাটবে না (চলমান — প্রারম্ভিক ব্যালেন্স)', 'Do not deduct (already running — opening balance)'),
                      onChanged: (String? id) => setState(() => _fundingAccountId = id),
                    ),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<String?>(
                      initialValue: _ownerMemberId,
                      isExpanded: true,
                      decoration: InputDecoration(labelText: tr(s, 'মালিক', 'Owner')),
                      items: <DropdownMenuItem<String?>>[
                        DropdownMenuItem<String?>(value: null, child: Text(s.jointAccountTag)),
                        ...members.map(
                          (FamilyMember m) => DropdownMenuItem<String?>(
                            value: m.id,
                            child: Text(m.displayName),
                          ),
                        ),
                      ],
                      onChanged: (String? id) => setState(() => _ownerMemberId = id),
                    ),
                  ],
                ],
                const SizedBox(height: 14),
                if (!isDps || (!_isEdit && !_useExistingAccount))
                  TextField(
                    key: const Key('investment_principal_input'),
                    controller: _principal,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: InputDecoration(
                      suffixIcon: CalculatorButton(controller: _principal),
                      labelText: isDps
                          ? tr(s, 'শুরুতে জমা দেওয়া টাকা (ঐচ্ছিক)', 'Initial deposit (optional)')
                          : tr(s, 'আসল (বিনিয়োগের পরিমাণ)', 'Principal'),
                      prefixText: '$symbol ',
                    ),
                  ),
                if (isDps) ...<Widget>[
                  TextField(
                    key: const Key('investment_installment_input'),
                    controller: _installment,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: InputDecoration(
                      suffixIcon: CalculatorButton(controller: _installment),
                      labelText: tr(s, 'মাসিক কিস্তি (ফাঁকা = পরিবর্তনশীল)', 'Monthly installment (blank = variable)'),
                      prefixText: '$symbol ',
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    key: const Key('investment_expected_interest_input'),
                    controller: _expectedInterest,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: InputDecoration(
                      suffixIcon: CalculatorButton(controller: _expectedInterest),
                      labelText: tr(s, 'মেয়াদশেষে প্রত্যাশিত মোট সুদ', 'Expected total interest at maturity'),
                      prefixText: '$symbol ',
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: TextField(
                        key: const Key('investment_rate_input'),
                        controller: _rate,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        decoration: InputDecoration(
                          labelText: tr(s, 'বার্ষিক হার', 'Annual rate'),
                          suffixText: '%',
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: TextField(
                        key: const Key('investment_tds_input'),
                        controller: _tds,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        decoration: const InputDecoration(
                          labelText: 'TDS',
                          suffixText: '%',
                        ),
                      ),
                    ),
                  ],
                ),
                if (!isDps) ...<Widget>[
                  const SizedBox(height: 14),
                  Text(
                    tr(s, 'মুনাফা কত দিন পরপর', 'Profit paid'),
                    style: Theme.of(context).textTheme.labelLarge,
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: PayoutFrequency.values
                        .map(
                          (PayoutFrequency f) => ChoiceChip(
                            key: Key('investment_frequency_${f.dbValue}'),
                            label: Text(frequencyLabel(f, s)),
                            selected: _frequency == f,
                            onSelected: _submitting
                                ? null
                                : (_) => setState(() => _frequency = f),
                          ),
                        )
                        .toList(),
                  ),
                ],
                const SizedBox(height: 14),
                _dateButton(
                  key: const Key('investment_start_date_button'),
                  label: tr(s, 'শুরু', 'Start'),
                  value: _start,
                  locale: locale,
                  onTap: () async {
                    final DateTime? d = await _pickDate(context, _start, s);
                    if (d != null && mounted) {
                      setState(() => _start = d);
                    }
                  },
                ),
                const SizedBox(height: 8),
                _dateButton(
                  key: const Key('investment_maturity_date_button'),
                  label: tr(s, 'মেয়াদশেষ', 'Maturity'),
                  value: _maturity,
                  locale: locale,
                  onTap: () async {
                    final DateTime? d = await _pickDate(
                      context,
                      _maturity ?? addMonths(_start, 12),
                      s,
                    );
                    if (d != null && mounted) {
                      setState(() => _maturity = d);
                    }
                  },
                  onClear: () => setState(() => _maturity = null),
                ),
                const SizedBox(height: 14),
                AccountDropdown(
                  fieldKey: const Key('investment_payout_dropdown'),
                  label: tr(s, 'মুনাফা/টাকা যে অ্যাকাউন্টে আসে', 'Payout account'),
                  value: _payoutId,
                  accounts: liquid,
                  onChanged: (String? id) => setState(() => _payoutId = id),
                ),
                const SizedBox(height: 12),
                AccountDropdown(
                  fieldKey: const Key('investment_income_dropdown'),
                  label: tr(s, 'আয়ের ক্যাটাগরি (মুনাফা)', 'Income category (profit)'),
                  value: _incomeId,
                  accounts: incomeCats,
                  onChanged: (String? id) => setState(() => _incomeId = id),
                ),
                const SizedBox(height: 12),
                AccountDropdown(
                  fieldKey: const Key('investment_tds_dropdown'),
                  label: tr(s, 'TDS খরচের ক্যাটাগরি', 'TDS expense category'),
                  value: _tdsId,
                  accounts: expenseCats,
                  onChanged: (String? id) => setState(() => _tdsId = id),
                ),
                if (_isEdit) ...<Widget>[
                  const SizedBox(height: 14),
                  Wrap(
                    spacing: 8,
                    children: InvestmentStatus.values
                        .map(
                          (InvestmentStatus st) => ChoiceChip(
                            key: Key('investment_status_${st.dbValue}'),
                            label: Text(statusLabel(st, s)),
                            selected: _status == st,
                            onSelected: _submitting
                                ? null
                                : (_) => setState(() => _status = st),
                          ),
                        )
                        .toList(),
                  ),
                ],
                const SizedBox(height: 12),
                TextField(
                  controller: _notes,
                  maxLines: 2,
                  decoration: InputDecoration(
                    labelText: tr(s, 'নোট (ঐচ্ছিক)', 'Notes (optional)'),
                  ),
                ),
                if (_error != null) ...<Widget>[
                  const SizedBox(height: 12),
                  SheetErrorBanner(_error!),
                ],
                const SizedBox(height: 18),
                FilledButton(
                  key: const Key('submit_investment_button'),
                  onPressed: _submitting ? null : () => _submit(membership, s),
                  child: _submitting
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Text(s.save),
                ),
              ],
            ),
    );
  }
}

/// Opens the sheet that records interest, an installment, or maturity.
Future<bool?> showInvestmentPaymentSheet(
  BuildContext context, {
  required Investment investment,
  required InvestmentPaymentKind kind,
  ScheduleItem? item,
  required int accountBalancePaisa,
}) {
  return showBlurredModalSheet<bool>(
    context,
    child: InvestmentPaymentSheet(
      investment: investment,
      kind: kind,
      item: item,
      accountBalancePaisa: accountBalancePaisa,
    ),
  );
}

class InvestmentPaymentSheet extends ConsumerStatefulWidget {
  const InvestmentPaymentSheet({
    super.key,
    required this.investment,
    required this.kind,
    required this.accountBalancePaisa,
    this.item,
  });

  final Investment investment;
  final InvestmentPaymentKind kind;
  final ScheduleItem? item;
  final int accountBalancePaisa;

  @override
  ConsumerState<InvestmentPaymentSheet> createState() =>
      _InvestmentPaymentSheetState();
}

/// Computes `(grossPaisa, tdsPaisa)` from an observed net balance gain
/// (`newBalance - oldBalance`) given the investment's [tdsPercent].
({int grossPaisa, int tdsPaisa}) grossAndTdsFromNetGain({
  required int netGainPaisa,
  required double tdsPercent,
  required bool backCalculateTds,
}) {
  if (netGainPaisa <= 0) {
    return (grossPaisa: 0, tdsPaisa: 0);
  }
  if (!backCalculateTds || tdsPercent <= 0 || tdsPercent >= 100) {
    return (grossPaisa: netGainPaisa, tdsPaisa: 0);
  }
  final int gross = (netGainPaisa / (1.0 - tdsPercent / 100.0)).round();
  final int tds = gross - netGainPaisa;
  return (grossPaisa: gross, tdsPaisa: tds < 0 ? 0 : tds);
}

class _InvestmentPaymentSheetState
    extends ConsumerState<InvestmentPaymentSheet> {
  static const Uuid _uuid = Uuid();

  late final String _clientTxId = _uuid.v4();
  late final TextEditingController _gross;
  late final TextEditingController _tds;
  late final TextEditingController _principal;
  late final TextEditingController _newBalance;
  late DateTime _date;
  String? _cashAccountId;
  bool _reinvestIntoAccount = false;
  bool _useBalanceSyncMode = false;
  bool _autoBackCalcTds = true;
  bool _tdsManuallyEdited = false;
  bool _submitting = false;
  String? _error;

  bool get _isInterestKind => widget.kind == InvestmentPaymentKind.interest;

  @override
  void initState() {
    super.initState();
    final ScheduleItem? item = widget.item;
    final DateTime now = DateTime.now();
    final DateTime today = DateTime(now.year, now.month, now.day);
    final DateTime? due = item?.dueDate;
    _date = due != null && due.isBefore(today) ? due : today;
    int gross = item?.grossPaisa ?? 0;
    int tds = item?.tdsPaisa ?? 0;
    int principal = item?.principalPaisa ?? 0;
    if (item == null && widget.kind == InvestmentPaymentKind.installment) {
      principal = widget.investment.installmentPaisa;
    }
    if (item == null && widget.kind == InvestmentPaymentKind.maturity) {
      principal = widget.accountBalancePaisa;
    }
    _gross = TextEditingController(text: gross > 0 ? plainAmount(gross) : '');
    _tds = TextEditingController(text: tds > 0 ? plainAmount(tds) : '');
    _principal = TextEditingController(
      text: principal > 0 ? plainAmount(principal) : '',
    );
    _newBalance = TextEditingController();
    _cashAccountId = widget.investment.payoutAccountId;
    _reinvestIntoAccount =
        _isInterestKind &&
        (widget.investment.isDps || widget.investment.payoutAccountId == null);
    _autoBackCalcTds = widget.investment.tdsPercent > 0;
    _tdsManuallyEdited = tds > 0;
  }

  @override
  void dispose() {
    _gross.dispose();
    _tds.dispose();
    _principal.dispose();
    _newBalance.dispose();
    super.dispose();
  }

  int _money(TextEditingController c) =>
      c.text.trim().isEmpty ? 0 : (PaisaFormatter.parseToPaisa(c.text) ?? -1);

  void _onGrossChanged(String _) {
    if (!_tdsManuallyEdited && widget.investment.tdsPercent > 0) {
      final int g = _money(_gross);
      if (g > 0) {
        final int autoTds = tdsFor(g, widget.investment.tdsPercent);
        _tds.text = autoTds > 0 ? plainAmount(autoTds) : '';
      } else {
        _tds.text = '';
      }
    }
    setState(() {});
  }

  ({int gross, int tds, int netGain, bool validBalance}) _resolvedInterest() {
    if (_isInterestKind && _reinvestIntoAccount && _useBalanceSyncMode) {
      final int targetBal = _money(_newBalance);
      final int diff = targetBal - widget.accountBalancePaisa;
      if (targetBal <= 0 || diff <= 0) {
        return (gross: 0, tds: 0, netGain: diff, validBalance: false);
      }
      final ({int grossPaisa, int tdsPaisa}) calc = grossAndTdsFromNetGain(
        netGainPaisa: diff,
        tdsPercent: widget.investment.tdsPercent,
        backCalculateTds: _autoBackCalcTds,
      );
      return (
        gross: calc.grossPaisa,
        tds: calc.tdsPaisa,
        netGain: diff,
        validBalance: true,
      );
    }
    final int g = _money(_gross);
    final int t = _money(_tds);
    return (
      gross: g,
      tds: t,
      netGain: (g < 0 || t < 0) ? 0 : g - t,
      validBalance: true,
    );
  }

  Future<void> _submit(AppStrings s) async {
    if (_submitting) {
      return;
    }
    final bool isInstallment = widget.kind == InvestmentPaymentKind.installment;
    int gross = 0;
    int tds = 0;
    if (!isInstallment) {
      final ({int gross, int tds, int netGain, bool validBalance}) resolved =
          _resolvedInterest();
      if (_isInterestKind && _reinvestIntoAccount && _useBalanceSyncMode) {
        if (!resolved.validBalance) {
          setState(
            () => _error = tr(
              s,
              'নতুন ব্যালেন্স আগের ব্যালেন্সের চেয়ে বেশি হতে হবে',
              'New balance must be greater than current balance',
            ),
          );
          return;
        }
      }
      gross = resolved.gross;
      tds = resolved.tds;
    }
    final int principal =
        widget.kind == InvestmentPaymentKind.interest ? 0 : _money(_principal);
    if (gross < 0 || tds < 0 || principal < 0) {
      setState(
        () => _error = tr(s, 'সঠিক টাকার অঙ্ক লিখুন', 'Enter valid amounts'),
      );
      return;
    }
    if (tds > gross) {
      setState(
        () => _error = tr(
          s,
          'TDS মোট মুনাফার বেশি হতে পারবে না',
          'TDS cannot exceed gross interest',
        ),
      );
      return;
    }
    final String? cash = (_isInterestKind && _reinvestIntoAccount)
        ? widget.investment.accountId
        : _cashAccountId;
    if (cash == null) {
      setState(
        () => _error = tr(s, 'একটি অ্যাকাউন্ট বেছে নিন', 'Choose an account'),
      );
      return;
    }
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      await ref.read(investmentRepositoryProvider).recordPayment(
            investmentId: widget.investment.id,
            kind: widget.kind,
            periodNo: widget.item?.periodNo ?? 0,
            dueDate: widget.item?.dueDate,
            entryDate: _date,
            grossPaisa: gross,
            tdsPaisa: tds,
            principalPaisa: principal,
            cashAccountId: cash,
            clientTxId: _clientTxId,
            description:
                '${widget.investment.name} · ${paymentKindLabel(widget.kind, s)}',
          );
      invalidateAfterInvestmentMutation(ref);
      if (mounted) {
        Navigator.of(context).pop(true);
      }
    } catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _submitting = false;
        _error = mapInvestmentError(error, s);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final AppLocale locale = ref.watch(appLocaleProvider);
    final AppStrings s = AppStrings.of(locale);
    final ActiveFamilyContext? membership =
        ref.watch(currentMembershipProvider).value;
    final FamilyLedgerMetadata? metadata =
        ref.watch(familyLedgerMetadataProvider).value;
    final String symbol = membership?.family.currencySymbol ?? r'$';
    final List<FamilyAccount> liquid =
        (metadata?.accounts ?? const <FamilyAccount>[])
            .where(
              (FamilyAccount a) => a.isLiquid && !a.isArchived && !a.isSystem,
            )
            .toList();

    final bool isInstallment = widget.kind == InvestmentPaymentKind.installment;
    final bool showInterest = !isInstallment;
    final bool showPrincipal = widget.kind != InvestmentPaymentKind.interest;
    final ({int gross, int tds, int netGain, bool validBalance}) resolved =
        isInstallment
            ? (gross: 0, tds: 0, netGain: 0, validBalance: true)
            : _resolvedInterest();
    final int principal = showPrincipal ? _money(_principal) : 0;
    final int net = isInstallment
        ? (principal < 0 ? 0 : principal)
        : (resolved.netGain < 0 ? 0 : resolved.netGain) +
            (principal < 0 ? 0 : principal);

    String fmt(int paisa) =>
        PaisaFormatter.format(paisa, symbol: symbol, locale: locale);

    final String title = switch (widget.kind) {
      InvestmentPaymentKind.interest => widget.investment.isDps
          ? tr(s, 'মুনাফা যোগ করুন', 'Add interest')
          : tr(s, 'মুনাফা পেয়েছি', 'Record profit received'),
      InvestmentPaymentKind.installment =>
        tr(s, 'কিস্তি জমা দিয়েছি', 'Record installment paid'),
      InvestmentPaymentKind.maturity =>
        tr(s, 'মেয়াদপূর্তি / আসল ফেরত', 'Maturity / principal returned'),
    };

    final TextTheme tt = Theme.of(context).textTheme;

    return SheetShell(
      title: '$title — ${widget.investment.name}',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          if (_isInterestKind) ...<Widget>[
            Row(
              children: <Widget>[
                Expanded(
                  child: InkWell(
                    key: const Key('interest_dest_reinvest'),
                    borderRadius: BorderRadius.circular(11),
                    onTap: _submitting
                        ? null
                        : () => setState(() => _reinvestIntoAccount = true),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        vertical: 9,
                        horizontal: 8,
                      ),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: _reinvestIntoAccount
                            ? AppColors.tealSoft
                            : AppColors.cardWhite,
                        borderRadius: BorderRadius.circular(11),
                        border: Border.all(
                          color: _reinvestIntoAccount
                              ? AppColors.indigoStart
                              : AppColors.borderSubtle,
                          width: _reinvestIntoAccount ? 1.5 : 1,
                        ),
                      ),
                      child: Text(
                        tr(
                          s,
                          '✓ এই অ্যাকাউন্টেই যোগ',
                          '✓ Reinvest in account',
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: tt.labelMedium?.copyWith(
                          fontWeight: FontWeight.w800,
                          color: _reinvestIntoAccount
                              ? AppColors.indigoStart
                              : AppColors.textSecondary,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: InkWell(
                    key: const Key('interest_dest_cash'),
                    borderRadius: BorderRadius.circular(11),
                    onTap: _submitting
                        ? null
                        : () => setState(() {
                              _reinvestIntoAccount = false;
                              _useBalanceSyncMode = false;
                            }),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        vertical: 9,
                        horizontal: 8,
                      ),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: !_reinvestIntoAccount
                            ? AppColors.tealSoft
                            : AppColors.cardWhite,
                        borderRadius: BorderRadius.circular(11),
                        border: Border.all(
                          color: !_reinvestIntoAccount
                              ? AppColors.indigoStart
                              : AppColors.borderSubtle,
                          width: !_reinvestIntoAccount ? 1.5 : 1,
                        ),
                      ),
                      child: Text(
                        tr(s, 'ব্যাংক / ক্যাশে জমা', 'Payout to bank/cash'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: tt.labelMedium?.copyWith(
                          fontWeight: FontWeight.w800,
                          color: !_reinvestIntoAccount
                              ? AppColors.indigoStart
                              : AppColors.textSecondary,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
            if (_reinvestIntoAccount) ...<Widget>[
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.all(3),
                decoration: BoxDecoration(
                  color: AppColors.canvasTop,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppColors.borderSubtle),
                ),
                child: Row(
                  children: <Widget>[
                    Expanded(
                      child: InkWell(
                        key: const Key('interest_mode_manual'),
                        borderRadius: BorderRadius.circular(9),
                        onTap: _submitting
                            ? null
                            : () => setState(() => _useBalanceSyncMode = false),
                        child: Container(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: !_useBalanceSyncMode
                                ? AppColors.cardWhite
                                : Colors.transparent,
                            borderRadius: BorderRadius.circular(9),
                          ),
                          child: Text(
                            tr(s, 'সুদ ও TDS লিখুন', 'Interest & TDS'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: tt.labelMedium?.copyWith(
                              fontWeight: FontWeight.w800,
                              color: !_useBalanceSyncMode
                                  ? AppColors.indigoStart
                                  : AppColors.textSecondary,
                            ),
                          ),
                        ),
                      ),
                    ),
                    Expanded(
                      child: InkWell(
                        key: const Key('interest_mode_balance'),
                        borderRadius: BorderRadius.circular(9),
                        onTap: _submitting
                            ? null
                            : () => setState(() => _useBalanceSyncMode = true),
                        child: Container(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: _useBalanceSyncMode
                                ? AppColors.cardWhite
                                : Colors.transparent,
                            borderRadius: BorderRadius.circular(9),
                          ),
                          child: Text(
                            tr(s, 'নতুন ব্যালেন্স বসান', 'New Balance'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: tt.labelMedium?.copyWith(
                              fontWeight: FontWeight.w800,
                              color: _useBalanceSyncMode
                                  ? AppColors.indigoStart
                                  : AppColors.textSecondary,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 12),
          ],
          OutlinedButton.icon(
            key: const Key('investment_payment_date_button'),
            onPressed: _submitting
                ? null
                : () async {
                    final DateTime? d = await _pickDate(context, _date, s);
                    if (d != null && mounted) {
                      setState(() => _date = d);
                    }
                  },
            icon: const Icon(Icons.calendar_today_rounded, size: 16),
            label: Text('${s.dateLabel}: ${formatDate(_date, locale)}'),
          ),
          if (_isInterestKind &&
              _reinvestIntoAccount &&
              _useBalanceSyncMode) ...<Widget>[
            const SizedBox(height: 12),
            TextField(
              key: const Key('investment_new_balance_input'),
              controller: _newBalance,
              onChanged: (_) => setState(() {}),
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(
                suffixIcon: CalculatorButton(
                  controller: _newBalance,
                  onApplied: () => setState(() {}),
                ),
                labelText: tr(
                  s,
                  'ব্যাংকে দেখা বর্তমান ব্যালেন্স (আগের ${fmt(widget.accountBalancePaisa)})',
                  'Updated bank balance (current ${fmt(widget.accountBalancePaisa)})',
                ),
                prefixText: '$symbol ',
              ),
            ),
            if (widget.investment.tdsPercent > 0) ...<Widget>[
              const SizedBox(height: 8),
              Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      tr(
                        s,
                        'TDS (${PaisaFormatter.toLocalizedDigits(formatPercent(widget.investment.tdsPercent), locale)}%) অটো আলাদা করুন',
                        'Auto back-calculate ${formatPercent(widget.investment.tdsPercent)}% TDS',
                      ),
                      style: tt.bodySmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  Switch.adaptive(
                    value: _autoBackCalcTds,
                    onChanged: _submitting
                        ? null
                        : (bool v) => setState(() => _autoBackCalcTds = v),
                  ),
                ],
              ),
            ],
          ] else if (showInterest) ...<Widget>[
            const SizedBox(height: 12),
            TextField(
              key: const Key('investment_payment_gross_input'),
              controller: _gross,
              onChanged: _onGrossChanged,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(
                suffixIcon: CalculatorButton(
                  controller: _gross,
                  onApplied: () => _onGrossChanged(_gross.text),
                ),
                labelText: tr(
                  s,
                  'মোট মুনাফা (TDS কাটার আগে)',
                  'Gross profit (before TDS)',
                ),
                prefixText: '$symbol ',
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('investment_payment_tds_input'),
              controller: _tds,
              onChanged: (_) {
                _tdsManuallyEdited = true;
                setState(() {});
              },
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(
                suffixIcon: CalculatorButton(
                  controller: _tds,
                  onApplied: () {
                    _tdsManuallyEdited = true;
                    setState(() {});
                  },
                ),
                labelText: tr(s, 'কাটা TDS', 'TDS deducted'),
                prefixText: '$symbol ',
              ),
            ),
          ],
          if (showPrincipal) ...<Widget>[
            const SizedBox(height: 12),
            TextField(
              key: const Key('investment_payment_principal_input'),
              controller: _principal,
              onChanged: (_) => setState(() {}),
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(
                suffixIcon: CalculatorButton(
                  controller: _principal,
                  onApplied: () => setState(() {}),
                ),
                labelText: isInstallment
                    ? tr(s, 'কিস্তির পরিমাণ', 'Installment amount')
                    : tr(s, 'ফেরত আসা আসল', 'Principal returned'),
                prefixText: '$symbol ',
              ),
            ),
          ],
          if (!(_isInterestKind && _reinvestIntoAccount)) ...<Widget>[
            const SizedBox(height: 12),
            AccountDropdown(
              fieldKey: const Key('investment_payment_account_dropdown'),
              label: isInstallment
                  ? tr(s, 'যে অ্যাকাউন্ট থেকে গেল', 'Paid from account')
                  : tr(s, 'যে অ্যাকাউন্টে ঢুকল', 'Received into account'),
              value: _cashAccountId,
              accounts: liquid,
              allowNone: false,
              onChanged: (String? id) => setState(() => _cashAccountId = id),
            ),
          ],
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: _isInterestKind && _reinvestIntoAccount
                  ? AppColors.tealSoft
                  : AppColors.incomeSoft,
              borderRadius: BorderRadius.circular(12),
              border: _isInterestKind && _reinvestIntoAccount
                  ? Border.all(
                      color: AppColors.indigoStart.withValues(alpha: 0.25),
                    )
                  : null,
            ),
            child: _isInterestKind && _reinvestIntoAccount
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          Expanded(
                            child: Text(
                              tr(s, 'আগের ব্যালেন্স', 'Current balance'),
                              style: tt.bodySmall,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            fmt(widget.accountBalancePaisa),
                            style: tt.bodySmall?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 3),
                      Row(
                        children: <Widget>[
                          Expanded(
                            child: Text(
                              tr(s, 'নিট মুনাফা যোগ', 'Net interest added'),
                              style: tt.bodySmall,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            '+${fmt(net)}',
                            key: const Key('investment_payment_net_text'),
                            style: tt.bodySmall?.copyWith(
                              fontWeight: FontWeight.w800,
                              color: AppColors.incomeGreen,
                            ),
                          ),
                        ],
                      ),
                      if (resolved.tds > 0) ...<Widget>[
                        const SizedBox(height: 2),
                        Text(
                          '${tr(s, 'মোট সুদ', 'Gross')} ${fmt(resolved.gross)} − TDS ${fmt(resolved.tds)}',
                          style: tt.bodySmall?.copyWith(
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ],
                      Divider(
                        height: 12,
                        color: AppColors.indigoStart.withValues(alpha: 0.25),
                      ),
                      Row(
                        children: <Widget>[
                          Expanded(
                            child: Text(
                              tr(s, 'নতুন ব্যালেন্স', 'New balance'),
                              style: tt.titleSmall?.copyWith(
                                fontWeight: FontWeight.w800,
                                color: AppColors.indigoStart,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            fmt(widget.accountBalancePaisa + net),
                            key: const Key(
                              'investment_reinvest_new_balance_text',
                            ),
                            style: tt.titleSmall?.copyWith(
                              fontWeight: FontWeight.w900,
                              color: AppColors.indigoStart,
                            ),
                          ),
                        ],
                      ),
                    ],
                  )
                : Text(
                    '${isInstallment ? tr(s, 'অ্যাকাউন্ট থেকে যাবে', 'Leaves account') : tr(s, 'অ্যাকাউন্টে নিট ঢুকবে', 'Net received')}: '
                    '${fmt(net)}',
                    key: const Key('investment_payment_net_text'),
                    style: tt.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
                  ),
          ),
          if (_error != null) ...<Widget>[
            const SizedBox(height: 12),
            SheetErrorBanner(_error!),
          ],
          const SizedBox(height: 18),
          FilledButton(
            key: const Key('submit_investment_payment_button'),
            onPressed: _submitting ? null : () => _submit(s),
            child: _submitting
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Text(s.save),
          ),
        ],
      ),
    );
  }
}
