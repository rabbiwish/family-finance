import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/models/accounting_models.dart';
import '../../core/money/paisa_formatter.dart';
import '../../core/supabase/supabase_client_provider.dart';
import '../../core/widgets/calculator.dart';
import '../investments/investment_sheets.dart';
import '../onboarding/onboarding_repository.dart';
import '../transactions/quick_entry_sheet.dart';
import '../transactions/transactions_repository.dart';
import 'loan_models.dart';
import 'loan_repository.dart';

/// Maps loan RPC failures to a localized message.
String mapLoanError(Object error, AppStrings s) {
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
  if (msg.contains('LOAN_ALREADY_LINKED')) {
    return tr(s, 'এই লোনে আগেই সেটিংস আছে', 'This loan already has settings');
  }
  if (msg.contains('INVALID_INPUT')) {
    return tr(s, 'সব প্রয়োজনীয় তথ্য সঠিকভাবে পূরণ করুন',
        'Please fill in all required fields');
  }
  return s.genericError;
}

/// Opens the Head-only create/edit sheet. Pass [loan] to edit, or
/// [presetAccount] to attach settings to an existing loan account.
Future<bool?> showLoanFormSheet(
  BuildContext context, {
  Loan? loan,
  FamilyAccount? presetAccount,
  String? currentName,
}) {
  return showBlurredModalSheet<bool>(
    context,
    child: LoanFormSheet(
      loan: loan,
      presetAccount: presetAccount,
      currentName: currentName,
    ),
  );
}

class LoanFormSheet extends ConsumerStatefulWidget {
  const LoanFormSheet({
    super.key,
    this.loan,
    this.presetAccount,
    this.currentName,
  });

  final Loan? loan;
  final FamilyAccount? presetAccount;
  final String? currentName;

  @override
  ConsumerState<LoanFormSheet> createState() => _LoanFormSheetState();
}

class _LoanFormSheetState extends ConsumerState<LoanFormSheet> {
  static const Uuid _uuid = Uuid();

  late final String _clientTxId = _uuid.v4();
  late final TextEditingController _name;
  late final TextEditingController _lender;
  late final TextEditingController _principal;
  late final TextEditingController _rate;
  late final TextEditingController _installment;
  late final TextEditingController _dueDay;
  late final TextEditingController _opening;
  late final TextEditingController _notes;
  String? _ownerMemberId;
  DateTime? _endDate;
  final DateTime _openingDate = DateTime.now();
  bool _submitting = false;
  String? _error;

  bool get _isEdit => widget.loan != null;
  bool get _linksExisting => widget.presetAccount != null;

  @override
  void initState() {
    super.initState();
    final Loan? l = widget.loan;
    _name = TextEditingController(
      text: widget.currentName ?? widget.presetAccount?.name ?? '',
    );
    _lender = TextEditingController(text: l?.lenderName ?? '');
    _principal = TextEditingController(
      text: l != null && l.principalPaisa > 0 ? plainAmount(l.principalPaisa) : '',
    );
    _rate = TextEditingController(
      text: l != null && l.ratePercent > 0 ? formatPercent(l.ratePercent) : '',
    );
    _installment = TextEditingController(
      text: l != null && l.installmentPaisa > 0
          ? plainAmount(l.installmentPaisa)
          : '',
    );
    _dueDay = TextEditingController(text: '${l?.dueDay ?? 10}');
    _opening = TextEditingController();
    _notes = TextEditingController(text: l?.notes ?? '');
    _endDate = l?.endDate;
  }

  @override
  void dispose() {
    _name.dispose();
    _lender.dispose();
    _principal.dispose();
    _rate.dispose();
    _installment.dispose();
    _dueDay.dispose();
    _opening.dispose();
    _notes.dispose();
    super.dispose();
  }

  Future<void> _pickEndDate() async {
    final DateTime now = DateTime.now();
    final DateTime? picked = await showDatePicker(
      context: context,
      initialDate: _endDate ?? DateTime(now.year + 1, now.month, now.day),
      firstDate: DateTime(now.year - 5),
      lastDate: DateTime(now.year + 40),
    );
    if (picked != null) {
      setState(() => _endDate = picked);
    }
  }

  Future<void> _submit(ActiveFamilyContext membership, AppStrings s) async {
    if (_submitting) {
      return;
    }
    if (!_linksExisting && !_isEdit && _name.text.trim().isEmpty) {
      setState(() => _error = tr(s, 'লোনের নাম লিখুন', 'Enter a loan name'));
      return;
    }
    int money(TextEditingController c) =>
        c.text.trim().isEmpty ? 0 : (PaisaFormatter.parseToPaisa(c.text) ?? -1);
    final int principal = money(_principal);
    final int installment = money(_installment);
    final int opening = money(_opening);
    final double? rate = _rate.text.trim().isEmpty ? 0 : parseDecimal(_rate.text);
    final double? dayValue = parseDecimal(_dueDay.text);
    final int? due = dayValue != null &&
            dayValue == dayValue.roundToDouble() &&
            dayValue >= 1 &&
            dayValue <= 31
        ? dayValue.round()
        : null;
    if (principal < 0 || installment < 0 || opening < 0 || rate == null) {
      setState(() => _error = tr(s, 'সঠিক সংখ্যা লিখুন', 'Enter valid numbers'));
      return;
    }
    if (due == null) {
      setState(() => _error = tr(
            s,
            'কিস্তির তারিখ ১ থেকে ৩১ এর মধ্যে হতে হবে',
            'Due day must be between 1 and 31',
          ));
      return;
    }

    final Map<String, dynamic> data = <String, dynamic>{
      'lender_name': _lender.text.trim(),
      'principal_paisa': principal,
      'interest_rate_percent': rate,
      'installment_paisa': installment,
      'due_day': due,
      'end_date': _endDate == null ? '' : formatSqlDate(_endDate!),
      'notes': _notes.text.trim(),
      if (_isEdit || !_linksExisting) 'name': _name.text.trim(),
      if (!_isEdit && _linksExisting) 'account_id': widget.presetAccount!.id,
      if (!_isEdit && !_linksExisting) ...<String, dynamic>{
        if (_ownerMemberId != null) 'owner_member_id': _ownerMemberId,
        'opening_owed_paisa': opening,
        'opening_date': formatSqlDate(_openingDate),
      },
    };

    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      await ref.read(loanRepositoryProvider).save(
            familyId: membership.family.id,
            loanId: widget.loan?.id,
            data: data,
            clientTxId: _clientTxId,
          );
      invalidateAfterLoanMutation(ref);
      if (mounted) {
        Navigator.of(context).pop(true);
      }
    } catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _submitting = false;
        _error = mapLoanError(error, s);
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
    final List<FamilyMember> members =
        (metadata?.members ?? const <FamilyMember>[])
            .where((FamilyMember m) => m.isActive)
            .toList();
    final String symbol = membership?.family.currencySymbol ?? r'$';

    return SheetShell(
      title: _isEdit
          ? tr(s, 'লোন সংশোধন', 'Edit Loan')
          : tr(s, 'লোন যোগ করুন', 'Add Loan'),
      child: membership == null
          ? Text(s.genericError)
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                if (!_linksExisting || _isEdit) ...<Widget>[
                  TextField(
                    key: const Key('loan_name_input'),
                    controller: _name,
                    decoration: InputDecoration(
                      labelText: tr(s, 'লোনের নাম', 'Loan name'),
                      hintText: tr(s, 'যেমন: গাড়ির লোন', 'e.g. Car loan'),
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                TextField(
                  key: const Key('loan_lender_input'),
                  controller: _lender,
                  decoration: InputDecoration(
                    labelText: tr(s, 'ঋণদাতা (ব্যাংক / ব্যক্তি)', 'Lender (bank / person)'),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  key: const Key('loan_principal_input'),
                  controller: _principal,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(
                    suffixIcon: CalculatorButton(controller: _principal),
                    labelText: tr(s, 'মূল লোনের পরিমাণ', 'Original loan amount'),
                    prefixText: '$symbol ',
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: TextField(
                        key: const Key('loan_rate_input'),
                        controller: _rate,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        decoration: InputDecoration(
                          labelText: tr(s, 'সুদের হার', 'Interest rate'),
                          suffixText: '%',
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: TextField(
                        key: const Key('loan_due_day_input'),
                        controller: _dueDay,
                        keyboardType: TextInputType.number,
                        decoration: InputDecoration(
                          labelText: tr(s, 'কিস্তির তারিখ', 'Due day'),
                          helperText: tr(s, 'প্রতি মাসের', 'of each month'),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                TextField(
                  key: const Key('loan_installment_input'),
                  controller: _installment,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(
                    suffixIcon: CalculatorButton(controller: _installment),
                    labelText: tr(s, 'মাসিক কিস্তি (ঐচ্ছিক)', 'Monthly installment (optional)'),
                    prefixText: '$symbol ',
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: OutlinedButton.icon(
                        key: const Key('loan_end_date_button'),
                        onPressed: _pickEndDate,
                        icon: const Icon(Icons.event_rounded, size: 18),
                        label: Text(
                          _endDate == null
                              ? tr(s, 'শেষ তারিখ (ঐচ্ছিক)', 'End date (optional)')
                              : '${tr(s, 'শেষ', 'Ends')}: ${formatDate(_endDate!, locale)}',
                        ),
                      ),
                    ),
                    if (_endDate != null)
                      IconButton(
                        tooltip: tr(s, 'শেষ তারিখ মুছুন', 'Clear end date'),
                        onPressed: () => setState(() => _endDate = null),
                        icon: const Icon(Icons.close_rounded),
                      ),
                  ],
                ),
                if (!_isEdit && !_linksExisting) ...<Widget>[
                  const SizedBox(height: 12),
                  TextField(
                    key: const Key('loan_opening_input'),
                    controller: _opening,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: InputDecoration(
                      suffixIcon: CalculatorButton(controller: _opening),
                      labelText: tr(s, 'এখন কত বাকি আছে (চলমান লোন হলে)', 'Amount still owed now (for a running loan)'),
                      prefixText: '$symbol ',
                    ),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String?>(
                    initialValue: _ownerMemberId,
                    isExpanded: true,
                    decoration: InputDecoration(labelText: tr(s, 'মালিক', 'Owner')),
                    items: <DropdownMenuItem<String?>>[
                      DropdownMenuItem<String?>(
                        value: null,
                        child: Text(s.jointAccountTag),
                      ),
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
                  key: const Key('submit_loan_button'),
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
