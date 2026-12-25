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
import '../../core/widgets/split_payment_selector.dart';
import '../investments/investment_sheets.dart';
import '../onboarding/onboarding_repository.dart';
import '../transactions/quick_entry_sheet.dart';
import '../transactions/transactions_repository.dart';
import 'credit_card_models.dart';
import 'credit_card_repository.dart';

/// Maps credit card RPC failures to a localized message.
String mapCardError(Object error, AppStrings s) {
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
  if (msg.contains('AMOUNT_EXCEEDS_OUTSTANDING')) {
    return tr(s, 'বিলের অঙ্ক কার্ডে বাকি টাকার চেয়ে বেশি। সুদ/ফি আলাদা ঘরে দিন।',
        'Bill amount is more than what is owed. Enter interest / fees in its own field.');
  }
  if (msg.contains('INVALID_AMOUNT')) {
    return tr(s, 'বিল বা সুদের অঙ্ক শূন্যের বেশি লিখুন',
        'Enter a bill amount and/or interest above zero');
  }
  if (msg.contains('CREDIT_CARD_ALREADY_LINKED')) {
    return tr(s, 'এই কার্ডে আগেই সেটিংস আছে', 'This card already has settings');
  }
  if (msg.contains('SPLIT_SUM_MISMATCH')) {
    return tr(s, 'সব অ্যাকাউন্টের যোগফল মোট টাকার সমান হতে হবে',
        'Split payment amounts must add up to bill plus interest');
  }
  if (msg.contains('DUPLICATE_SPLIT_ACCOUNT')) {
    return tr(s, 'একই অ্যাকাউন্ট একাধিকবার দেওয়া যাবে না',
        'Each account can only appear once in a split payment');
  }
  if (msg.contains('INVALID_INPUT')) {
    return tr(s, 'সব প্রয়োজনীয় তথ্য সঠিকভাবে পূরণ করুন',
        'Please fill in all required fields');
  }
  return s.genericError;
}

/// Opens the Head-only create/edit sheet. Pass [card] to edit, or
/// [presetAccount] to attach settings to an existing credit card account.
Future<bool?> showCreditCardFormSheet(
  BuildContext context, {
  CreditCard? card,
  FamilyAccount? presetAccount,
  String? currentName,
}) {
  return showBlurredModalSheet<bool>(
    context,
    child: CreditCardFormSheet(
      card: card,
      presetAccount: presetAccount,
      currentName: currentName,
    ),
  );
}

class CreditCardFormSheet extends ConsumerStatefulWidget {
  const CreditCardFormSheet({
    super.key,
    this.card,
    this.presetAccount,
    this.currentName,
  });

  final CreditCard? card;
  final FamilyAccount? presetAccount;
  final String? currentName;

  @override
  ConsumerState<CreditCardFormSheet> createState() =>
      _CreditCardFormSheetState();
}

class _CreditCardFormSheetState extends ConsumerState<CreditCardFormSheet> {
  static const Uuid _uuid = Uuid();

  late final String _clientTxId = _uuid.v4();
  late final TextEditingController _name;
  late final TextEditingController _bank;
  late final TextEditingController _limit;
  late final TextEditingController _statementDay;
  late final TextEditingController _dueDay;
  late final TextEditingController _opening;
  late final TextEditingController _notes;
  String? _ownerMemberId;
  final DateTime _openingDate = DateTime.now();
  bool _submitting = false;
  String? _error;

  bool get _isEdit => widget.card != null;
  bool get _linksExisting => widget.presetAccount != null;

  @override
  void initState() {
    super.initState();
    final CreditCard? c = widget.card;
    _name = TextEditingController(
      text: widget.currentName ?? widget.presetAccount?.name ?? '',
    );
    _bank = TextEditingController(text: c?.bankName ?? '');
    _limit = TextEditingController(
      text: c != null && c.creditLimitPaisa > 0
          ? plainAmount(c.creditLimitPaisa)
          : '',
    );
    _statementDay = TextEditingController(text: '${c?.statementDay ?? 26}');
    _dueDay = TextEditingController(text: '${c?.dueDay ?? 10}');
    _opening = TextEditingController();
    _notes = TextEditingController(text: c?.notes ?? '');
  }

  @override
  void dispose() {
    _name.dispose();
    _bank.dispose();
    _limit.dispose();
    _statementDay.dispose();
    _dueDay.dispose();
    _opening.dispose();
    _notes.dispose();
    super.dispose();
  }

  int? _day(TextEditingController c) {
    final double? v = parseDecimal(c.text);
    if (v == null || v != v.roundToDouble()) {
      return null;
    }
    final int d = v.round();
    return d >= 1 && d <= 31 ? d : null;
  }

  Future<void> _submit(ActiveFamilyContext membership, AppStrings s) async {
    if (_submitting) {
      return;
    }
    if (!_linksExisting && !_isEdit && _name.text.trim().isEmpty) {
      setState(() => _error = tr(s, 'কার্ডের নাম লিখুন', 'Enter a card name'));
      return;
    }
    final int limit =
        _limit.text.trim().isEmpty ? 0 : (PaisaFormatter.parseToPaisa(_limit.text) ?? -1);
    final int opening = _opening.text.trim().isEmpty
        ? 0
        : (PaisaFormatter.parseToPaisa(_opening.text) ?? -1);
    final int? stmt = _day(_statementDay);
    final int? due = _day(_dueDay);
    if (limit < 0 || opening < 0) {
      setState(() => _error = tr(s, 'সঠিক টাকার অঙ্ক লিখুন', 'Enter valid amounts'));
      return;
    }
    if (stmt == null || due == null) {
      setState(() => _error = tr(
            s,
            'তারিখ ১ থেকে ৩১ এর মধ্যে হতে হবে',
            'Days must be between 1 and 31',
          ));
      return;
    }

    final Map<String, dynamic> data = <String, dynamic>{
      'bank_name': _bank.text.trim(),
      'credit_limit_paisa': limit,
      'statement_day': stmt,
      'due_day': due,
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
      await ref.read(creditCardRepositoryProvider).save(
            familyId: membership.family.id,
            cardId: widget.card?.id,
            data: data,
            clientTxId: _clientTxId,
          );
      invalidateAfterCardMutation(ref);
      if (mounted) {
        Navigator.of(context).pop(true);
      }
    } catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _submitting = false;
        _error = mapCardError(error, s);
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
    final List<FamilyMember> members = (metadata?.members ?? const <FamilyMember>[])
        .where((FamilyMember m) => m.isActive)
        .toList();
    final String symbol = membership?.family.currencySymbol ?? r'$';

    return SheetShell(
      title: _isEdit
          ? tr(s, 'ক্রেডিট কার্ড সংশোধন', 'Edit Credit Card')
          : tr(s, 'ক্রেডিট কার্ড যোগ করুন', 'Add Credit Card'),
      child: membership == null
          ? Text(s.genericError)
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                if (!_linksExisting || _isEdit) ...<Widget>[
                  TextField(
                    key: const Key('credit_card_name_input'),
                    controller: _name,
                    decoration: InputDecoration(
                      labelText: tr(s, 'কার্ডের নাম', 'Card name'),
                      hintText: tr(s, 'যেমন: UCB ক্রেডিট কার্ড', 'e.g. UCB credit card'),
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                TextField(
                  key: const Key('credit_card_bank_input'),
                  controller: _bank,
                  decoration: InputDecoration(
                    labelText: tr(s, 'ব্যাংক', 'Bank'),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  key: const Key('credit_card_limit_input'),
                  controller: _limit,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(
                    suffixIcon: CalculatorButton(controller: _limit),
                    labelText: tr(s, 'ক্রেডিট লিমিট (ব্যাংকের টাকা)', 'Credit limit (bank\'s money)'),
                    prefixText: '$symbol ',
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: TextField(
                        key: const Key('credit_card_statement_day_input'),
                        controller: _statementDay,
                        keyboardType: TextInputType.number,
                        decoration: InputDecoration(
                          labelText: tr(s, 'বিল তৈরির তারিখ', 'Statement day'),
                          helperText: tr(s, 'প্রতি মাসের', 'of each month'),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: TextField(
                        key: const Key('credit_card_due_day_input'),
                        controller: _dueDay,
                        keyboardType: TextInputType.number,
                        decoration: InputDecoration(
                          labelText: tr(s, 'বিল পরিশোধের শেষ তারিখ', 'Payment due day'),
                          helperText: tr(s, 'প্রতি মাসের', 'of each month'),
                        ),
                      ),
                    ),
                  ],
                ),
                if (!_isEdit && !_linksExisting) ...<Widget>[
                  const SizedBox(height: 12),
                  TextField(
                    key: const Key('credit_card_opening_input'),
                    controller: _opening,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: InputDecoration(
                      suffixIcon: CalculatorButton(controller: _opening),
                      labelText: tr(s, 'এখন কার্ডে বকেয়া (থাকলে)', 'Currently owed on the card (if any)'),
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
                  key: const Key('submit_credit_card_button'),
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

/// Opens the sheet that settles a bill (and any late interest / fees).
Future<bool?> showPayCardBillSheet(
  BuildContext context, {
  required CreditCard card,
  required String cardName,
  required CardStatus status,
  int? estimatedBillPaisa,
}) {
  return showBlurredModalSheet<bool>(
    context,
    child: PayCardBillSheet(
      card: card,
      cardName: cardName,
      status: status,
      estimatedBillPaisa: estimatedBillPaisa,
    ),
  );
}

class PayCardBillSheet extends ConsumerStatefulWidget {
  const PayCardBillSheet({
    super.key,
    required this.card,
    required this.cardName,
    required this.status,
    this.estimatedBillPaisa,
  });

  final CreditCard card;
  final String cardName;
  final CardStatus status;
  final int? estimatedBillPaisa;

  @override
  ConsumerState<PayCardBillSheet> createState() => _PayCardBillSheetState();
}

class _PayCardBillSheetState extends ConsumerState<PayCardBillSheet> {
  static const Uuid _uuid = Uuid();

  late final String _clientTxId = _uuid.v4();
  late final TextEditingController _amount;
  late final TextEditingController _interest = TextEditingController();
  final SplitPaymentController _splitController = SplitPaymentController();
  late DateTime _date;
  String? _fromAccountId;
  String? _interestAccountId;
  bool _defaultsApplied = false;
  bool _submitting = false;
  String? _error;

  int get _baseBillPaisa {
    if (widget.status.billOutstandingPaisa > 0) {
      return widget.status.billOutstandingPaisa;
    }
    if ((widget.estimatedBillPaisa ?? 0) > 0) {
      return widget.estimatedBillPaisa!;
    }
    return widget.status.owedPaisa > 0 ? widget.status.owedPaisa : 0;
  }

  int get _roundedBillPaisa => ceilToNextTenTakaPaisa(_baseBillPaisa);

  @override
  void initState() {
    super.initState();
    _splitController.addListener(_onSplitChanged);
    final DateTime now = DateTime.now();
    _date = DateTime(now.year, now.month, now.day);
    final int suggested = _roundedBillPaisa;
    _amount = TextEditingController(
      text: suggested > 0 ? plainAmount(suggested) : '',
    );
  }

  @override
  void dispose() {
    _splitController.removeListener(_onSplitChanged);
    _splitController.dispose();
    _amount.dispose();
    _interest.dispose();
    super.dispose();
  }

  void _onSplitChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  int _money(TextEditingController c) =>
      c.text.trim().isEmpty ? 0 : (PaisaFormatter.parseToPaisa(c.text) ?? -1);

  void _applyDefaults(List<FamilyAccount> accounts) {
    if (_defaultsApplied) {
      return;
    }
    _defaultsApplied = true;
    for (final String needle in <String>['সুদ', 'চার্জ', 'Interest', 'Charges']) {
      for (final FamilyAccount a in accounts) {
        if (a.accountType == AccountType.expense &&
            !a.isArchived &&
            !a.isSystem &&
            a.name.contains(needle)) {
          _interestAccountId ??= a.id;
        }
      }
    }
  }

  Future<void> _submit(AppStrings s) async {
    if (_submitting) {
      return;
    }
    final int amount = _money(_amount);
    final int interest = _money(_interest);
    if (amount < 0 || interest < 0 || amount + interest == 0) {
      setState(() => _error = tr(
            s,
            'বিল বা সুদের অঙ্ক শূন্যের বেশি লিখুন',
            'Enter a bill amount and/or interest above zero',
          ));
      return;
    }
    final int total = amount + interest;
    final bool useSplit = _splitController.isEnabled;
    List<FundingSplitInput>? splitInputs;
    String? from = _fromAccountId;
    if (useSplit) {
      final ({List<FundingSplitInput>? splits, String? error}) splitResult =
          _splitController.validate(
        totalPaisa: total,
        strings: s,
      );
      if (splitResult.error != null || splitResult.splits == null) {
        setState(() => _error = splitResult.error);
        return;
      }
      splitInputs = splitResult.splits;
      from = splitInputs!.first.accountId;
    } else if (from == null) {
      setState(() => _error = tr(s, 'কোন অ্যাকাউন্ট থেকে দেবেন বেছে নিন', 'Choose the paying account'));
      return;
    }
    if (interest > 0 && _interestAccountId == null) {
      setState(() => _error = tr(s, 'সুদ/ফি-এর খরচ ক্যাটাগরি বেছে নিন', 'Choose an expense category for interest / fees'));
      return;
    }
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      await ref.read(creditCardRepositoryProvider).payBill(
            cardId: widget.card.id,
            fromAccountId: from,
            amountPaisa: amount,
            interestPaisa: interest,
            interestAccountId: interest > 0 ? _interestAccountId : null,
            entryDate: _date,
            clientTxId: _clientTxId,
            description: tr(s, '${widget.cardName} বিল পরিশোধ', '${widget.cardName} bill payment'),
            fundingSplits: splitInputs,
          );
      invalidateAfterCardMutation(ref);
      if (mounted) {
        Navigator.of(context).pop(true);
      }
    } catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _submitting = false;
        _error = mapCardError(error, s);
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
    final List<FamilyAccount> all = metadata?.accounts ?? const <FamilyAccount>[];
    if (metadata != null) {
      _applyDefaults(all);
    }
    final List<FamilyAccount> liquid = all
        .where((FamilyAccount a) => a.isLiquid && !a.isArchived && !a.isSystem)
        .toList();
    final List<FamilyAccount> expenseCats = all
        .where((FamilyAccount a) =>
            a.accountType == AccountType.expense && !a.isArchived && !a.isSystem)
        .toList();
    final int amount = _money(_amount);
    final int interest = _money(_interest);
    final int total = (amount < 0 ? 0 : amount) + (interest < 0 ? 0 : interest);
    String money(int paisa) =>
        PaisaFormatter.format(paisa, symbol: symbol, locale: locale);

    final int baseBill = _baseBillPaisa;
    final int roundBill = _roundedBillPaisa;
    final int excessPaisa =
        (baseBill > 0 && amount > baseBill) ? (amount - baseBill) : 0;

    Widget buildChip({
      required Key key,
      required String label,
      required int targetPaisa,
    }) {
      final bool selected = amount == targetPaisa && targetPaisa > 0;
      return InkWell(
        key: key,
        borderRadius: BorderRadius.circular(999),
        onTap: _submitting
            ? null
            : () {
                _amount.text = plainAmount(targetPaisa);
                setState(() {});
              },
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: selected ? AppColors.brandFill : AppColors.surfaceMuted,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: selected ? AppColors.indigoStart : AppColors.borderSubtle,
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: AppText.small,
              fontWeight: FontWeight.w800,
              color: selected ? Colors.white : AppColors.textPrimary,
            ),
          ),
        ),
      );
    }

    return SheetShell(
      title: tr(s, 'বিল পরিশোধ — ${widget.cardName}', 'Pay bill — ${widget.cardName}'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Text(
            tr(
              s,
              'মোট বকেয়া ${money(widget.status.owedPaisa)} · ${widget.status.billOutstandingPaisa > 0 ? 'বিল বাকি' : 'সম্ভাব্য বিল'} ${money(baseBill)}',
              'Total owed ${money(widget.status.owedPaisa)} · ${widget.status.billOutstandingPaisa > 0 ? 'Bill due' : 'Est. bill'} ${money(baseBill)}',
            ),
            style: Theme.of(context).textTheme.bodySmall,
          ),
          if (baseBill > 0) ...<Widget>[
            const SizedBox(height: 10),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: <Widget>[
                buildChip(
                  key: const Key('pay_chip_round10'),
                  label: tr(
                    s,
                    '✓ রাউন্ড ${money(roundBill)}',
                    '✓ Round ${money(roundBill)}',
                  ),
                  targetPaisa: roundBill,
                ),
                if (roundBill != baseBill)
                  buildChip(
                    key: const Key('pay_chip_exact'),
                    label: tr(
                      s,
                      'সঠিক ${money(baseBill)}',
                      'Exact ${money(baseBill)}',
                    ),
                    targetPaisa: baseBill,
                  ),
                if (widget.status.owedPaisa > baseBill)
                  buildChip(
                    key: const Key('pay_chip_full'),
                    label: tr(
                      s,
                      'পূর্ণ ${money(widget.status.owedPaisa)}',
                      'Full ${money(widget.status.owedPaisa)}',
                    ),
                    targetPaisa: widget.status.owedPaisa,
                  ),
              ],
            ),
          ],
          const SizedBox(height: 12),
          OutlinedButton.icon(
            key: const Key('card_payment_date_button'),
            onPressed: _submitting
                ? null
                : () async {
                    final DateTime? d = await showDatePicker(
                      context: context,
                      initialDate: _date,
                      firstDate: DateTime(2000),
                      lastDate: DateTime(DateTime.now().year + 2, 12, 31),
                      helpText: s.dateLabel,
                    );
                    if (d != null && mounted) {
                      setState(() => _date = d);
                    }
                  },
            icon: const Icon(Icons.calendar_today_rounded, size: 16),
            label: Text('${s.dateLabel}: ${formatDate(_date, locale)}'),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const Key('card_payment_amount_input'),
            controller: _amount,
            onChanged: (_) => setState(() {}),
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(
              suffixIcon: CalculatorButton(controller: _amount, onApplied: () => setState(() {})),
              labelText: tr(s, 'বিলের টাকা (কার্ডের বকেয়া কমবে)', 'Bill amount (reduces what you owe)'),
              prefixText: '$symbol ',
            ),
          ),
          if (excessPaisa > 0) ...<Widget>[
            const SizedBox(height: 8),
            Container(
              key: const Key('pay_excess_credit_note'),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              decoration: BoxDecoration(
                color: AppColors.incomeSoft,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: AppColors.incomeLine),
              ),
              child: Text(
                tr(
                  s,
                  '✓ অতিরিক্ত ${money(excessPaisa)} পরের মাসের বিলের সাথে অটো সমন্বয় (মাইনাস) হবে',
                  '✓ Extra ${money(excessPaisa)} will auto-credit against next month\'s bill',
                ),
                style: TextStyle(
                  fontSize: AppText.small,
                  fontWeight: FontWeight.w700,
                  color: AppColors.incomeGreen,
                ),
              ),
            ),
          ],
          const SizedBox(height: 12),
          TextField(
            key: const Key('card_payment_interest_input'),
            controller: _interest,
            onChanged: (_) => setState(() {}),
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(
              suffixIcon: CalculatorButton(controller: _interest, onApplied: () => setState(() {})),
              labelText: tr(s, 'দেরির সুদ / ফি (থাকলে)', 'Late interest / fees (if any)'),
              prefixText: '$symbol ',
            ),
          ),
          if (interest > 0) ...<Widget>[
            const SizedBox(height: 12),
            AccountDropdown(
              fieldKey: const Key('card_payment_interest_category'),
              label: tr(s, 'সুদ/ফি-এর খরচ ক্যাটাগরি', 'Interest / fee category'),
              value: _interestAccountId,
              accounts: expenseCats,
              allowNone: false,
              onChanged: (String? id) => setState(() => _interestAccountId = id),
            ),
          ],
          const SizedBox(height: 12),
          if (liquid.length >= 2) ...<Widget>[
            Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    tr(s, 'যে অ্যাকাউন্ট থেকে দিচ্ছেন', 'Pay from account'),
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                  ),
                ),
                SplitPaymentToggleButton(
                  isSplitEnabled: _splitController.isEnabled,
                  strings: s,
                  onToggle: () {
                    setState(() {
                      _error = null;
                      if (_splitController.isEnabled) {
                        _fromAccountId =
                            _splitController.disable() ?? _fromAccountId;
                      } else {
                        _splitController.enable(
                          accounts: liquid,
                          primaryAccountId: _fromAccountId,
                          totalPaisa: total,
                        );
                      }
                    });
                  },
                ),
              ],
            ),
            const SizedBox(height: 8),
          ],
          if (_splitController.isEnabled)
            SplitPaymentEditor(
              controller: _splitController,
              accounts: liquid,
              totalPaisa: total,
              strings: s,
              locale: locale,
              symbol: symbol,
              enabled: !_submitting,
            )
          else
            AccountDropdown(
              fieldKey: const Key('card_payment_from_account'),
              label: tr(s, 'যে অ্যাকাউন্ট থেকে দিচ্ছেন', 'Pay from account'),
              value: _fromAccountId,
              accounts: liquid,
              allowNone: false,
              onChanged: (String? id) => setState(() => _fromAccountId = id),
            ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: AppColors.expenseSoft,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(
              '${_splitController.isEnabled ? tr(s, 'অ্যাকাউন্টগুলো থেকে মোট যাবে', 'Total leaving accounts') : tr(s, 'অ্যাকাউন্ট থেকে মোট যাবে', 'Total leaving the account')}: ${money(total)}',
              key: const Key('card_payment_total_text'),
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
          if (_error != null) ...<Widget>[
            const SizedBox(height: 12),
            SheetErrorBanner(_error!),
          ],
          const SizedBox(height: 18),
          FilledButton(
            key: const Key('submit_card_payment_button'),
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
