import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/models/accounting_models.dart';
import '../../core/money/paisa_formatter.dart';
import '../../core/supabase/supabase_client_provider.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/calculator.dart';
import '../../core/widgets/grouped_category_picker.dart';
import '../investments/investment_sheets.dart';
import '../onboarding/onboarding_repository.dart';
import '../transactions/quick_entry_sheet.dart';
import '../transactions/transactions_repository.dart';
import 'bill_share.dart';
import 'dues_models.dart';
import 'dues_repository.dart';

String formatDueDate(DateTime d, AppStrings s) {
  final String day = PaisaFormatter.toLocalizedDigits('${d.day}', s.locale);
  final String year = PaisaFormatter.toLocalizedDigits('${d.year}', s.locale);
  return '$day ${s.monthName(d.month)} $year';
}

/// Add or edit a person. Returns the person's id when saved.
Future<String?> showDueContactSheet(
  BuildContext context, {
  DueContact? contact,
}) {
  return showBlurredModalSheet<String>(
    context,
    child: DueContactSheet(contact: contact),
  );
}

class DueContactSheet extends ConsumerStatefulWidget {
  const DueContactSheet({super.key, this.contact});

  final DueContact? contact;

  @override
  ConsumerState<DueContactSheet> createState() => _DueContactSheetState();
}

class _DueContactSheetState extends ConsumerState<DueContactSheet> {
  late final TextEditingController _name = TextEditingController(
    text: widget.contact?.name ?? '',
  );
  late final TextEditingController _phone = TextEditingController(
    text: widget.contact?.phone ?? '',
  );
  late final TextEditingController _relation = TextEditingController(
    text: widget.contact?.relation ?? '',
  );
  late final TextEditingController _note = TextEditingController(
    text: widget.contact?.note ?? '',
  );
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    _relation.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _save(ActiveFamilyContext membership, AppStrings s) async {
    if (_name.text.trim().isEmpty) {
      setState(() => _error = tr(s, 'নাম লিখুন', 'Enter a name'));
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final String id = await ref
          .read(duesRepositoryProvider)
          .saveContact(
            familyId: membership.family.id,
            contactId: widget.contact?.id,
            data: <String, dynamic>{
              'name': _name.text.trim(),
              'phone': _phone.text.trim(),
              'relation': _relation.text.trim(),
              'note': _note.text,
            },
          );
      ref.invalidate(duesProvider);
      if (mounted) {
        Navigator.of(context).pop(id);
      }
    } catch (e) {
      setState(() {
        _saving = false;
        _error = mapDueError(e, s);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final AppStrings s = AppStrings.of(ref.watch(appLocaleProvider));
    final ActiveFamilyContext? membership = ref
        .watch(currentMembershipProvider)
        .value;
    return SheetShell(
      title: widget.contact == null
          ? tr(s, 'নতুন মানুষ যোগ করুন', 'Add a person')
          : tr(s, 'তথ্য সংশোধন', 'Edit person'),
      child: membership == null
          ? Text(s.genericError)
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                TextField(
                  key: const Key('due_contact_name_input'),
                  controller: _name,
                  autofocus: widget.contact == null,
                  textCapitalization: TextCapitalization.words,
                  decoration: InputDecoration(
                    labelText: tr(s, 'নাম', 'Name'),
                    hintText: tr(s, 'যেমন: করিম ভাই', 'e.g. Karim'),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  key: const Key('due_contact_phone_input'),
                  controller: _phone,
                  keyboardType: TextInputType.phone,
                  decoration: InputDecoration(
                    labelText: tr(s, 'মোবাইল (ঐচ্ছিক)', 'Phone (optional)'),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _relation,
                  decoration: InputDecoration(
                    labelText: tr(s, 'সম্পর্ক (ঐচ্ছিক)', 'Relation (optional)'),
                    hintText: tr(
                      s,
                      'বন্ধু, মামা, সহকর্মী…',
                      'Friend, uncle, colleague…',
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _note,
                  maxLines: 2,
                  decoration: InputDecoration(
                    labelText: tr(s, 'নোট (ঐচ্ছিক)', 'Note (optional)'),
                  ),
                ),
                if (_error != null) ...<Widget>[
                  const SizedBox(height: 12),
                  SheetErrorBanner(_error!),
                ],
                const SizedBox(height: 18),
                FilledButton(
                  key: const Key('save_due_contact_button'),
                  onPressed: _saving ? null : () => _save(membership, s),
                  child: _saving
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

/// Values an auto message already knows, so nothing is typed twice.
class DuePrefill {
  const DuePrefill({
    required this.amountPaisa,
    required this.date,
    this.accountId,
    this.categoryId,
    this.note = '',
    this.onSaved,
  });

  final int amountPaisa;
  final DateTime date;

  /// `null` when the message did not say; the user then has to choose.
  final String? accountId;

  /// Category for my own part when only some of the bill was lent.
  final String? categoryId;
  final String note;

  /// Runs with the new entry's id (my expense, if the bill was split) after
  /// saving, before the sheet closes.
  final Future<void> Function(String entryId)? onSaved;
}

/// "ধারে দিয়েছি" on an auto message: pick the person, then save the loan with
/// the message's own values. Returns `true` when saved.
Future<bool> showLendFromMessage(
  BuildContext context, {
  required DuePrefill prefill,
}) async {
  final DueContact? contact = await showLendPersonPicker(context);
  if (contact == null || !context.mounted) {
    return false;
  }
  final bool? saved = await showDueEntrySheet(
    context,
    contact: contact,
    action: DueAction.lend,
    prefill: prefill,
  );
  return saved == true;
}

/// Picks (or adds) the person a purchase was made for.
Future<DueContact?> showLendPersonPicker(BuildContext context) {
  return showBlurredModalSheet<DueContact>(
    context,
    child: const _DuePersonPickerSheet(forLending: true),
  );
}

/// Record one event for [contact]. Returns `true` when saved.
Future<bool?> showDueEntrySheet(
  BuildContext context, {
  required DueContact contact,
  required DueAction action,
  DueHistoryItem? editing,
  DuePrefill? prefill,
}) {
  return showBlurredModalSheet<bool>(
    context,
    child: DueEntrySheet(
      contact: contact,
      action: action,
      editing: editing,
      prefill: prefill,
    ),
  );
}

class DueEntrySheet extends ConsumerStatefulWidget {
  const DueEntrySheet({
    super.key,
    required this.contact,
    required this.action,
    this.editing,
    this.prefill,
  });

  final DueContact contact;
  final DueAction action;

  /// When set, the sheet edits this entry instead of adding a new one.
  final DueHistoryItem? editing;

  /// Starting values for a new entry, e.g. from an auto message.
  final DuePrefill? prefill;

  @override
  ConsumerState<DueEntrySheet> createState() => _DueEntrySheetState();
}

class _DueEntrySheetState extends ConsumerState<DueEntrySheet> {
  static const Uuid _uuid = Uuid();
  late final String _clientTxId = _uuid.v4();
  late final String _expenseTxId = _uuid.v4();
  String? _categoryId;
  final TextEditingController _amount = TextEditingController();
  final TextEditingController _note = TextEditingController();
  String? _cashAccountId;
  DateTime _date = DateTime.now();
  DateTime? _dueDate;
  bool _saving = false;
  String? _error;

  bool get _isEdit => widget.editing != null;

  @override
  void initState() {
    super.initState();
    final DueHistoryItem? e = widget.editing;
    if (e != null) {
      _amount.text = plainAmount(e.amountPaisa);
      _note.text = e.description;
      _cashAccountId = e.accountId;
      _date = e.date;
      _dueDate = widget.contact.dueDate;
    }
    final DuePrefill? p = widget.prefill;
    if (e == null && p != null) {
      if (p.amountPaisa > 0) {
        _amount.text = plainAmount(p.amountPaisa);
      }
      _note.text = p.note;
      _cashAccountId = p.accountId;
      _categoryId = p.categoryId;
      _date = p.date;
    }
  }

  /// The whole bill of a message; the amount may be only a part of it.
  int? get _billPaisa {
    final int bill = widget.prefill?.amountPaisa ?? 0;
    return !_isEdit && widget.action == DueAction.lend && bill > 0
        ? bill
        : null;
  }

  /// What stays my own expense for the typed amount.
  int get _myPaisa {
    final int? bill = _billPaisa;
    final int lent = PaisaFormatter.parseToPaisa(_amount.text) ?? 0;
    return bill == null || lent <= 0 || lent >= bill ? 0 : bill - lent;
  }

  List<FamilyAccount> _categories(FamilyLedgerMetadata? meta) =>
      (meta?.accounts ?? const <FamilyAccount>[])
          .where(
            (FamilyAccount a) =>
                !a.isArchived &&
                a.accountType == AccountType.expense &&
                a.subtype == AccountSubtype.category,
          )
          .toList();

  Widget _categoryField(FamilyLedgerMetadata? meta, AppStrings s) {
    final List<FamilyAccount> cats = _categories(meta);
    final FamilyAccount? chosen = cats
        .where((FamilyAccount a) => a.id == _categoryId)
        .firstOrNull;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: OutlinedButton.icon(
        key: const Key('my_share_category_button'),
        onPressed: () async {
          final FamilyAccount? picked = await showGroupedCategoryPicker(
            context,
            categories: cats,
            selectedCategoryId: chosen?.id,
            locale: s.locale,
            accountType: AccountType.expense,
          );
          if (picked != null && mounted) {
            setState(() => _categoryId = picked.id);
          }
        },
        icon: const Icon(Icons.category_outlined, size: 18),
        label: Text(
          chosen == null
              ? tr(s, 'আমার অংশের ক্যাটাগরি বেছে নিন', 'Category for my part')
              : '${tr(s, 'আমার অংশ', 'My part')}: ${chosen.name}',
          overflow: TextOverflow.ellipsis,
        ),
      ),
    );
  }

  /// The chosen account. A message whose account is unknown (or not usable
  /// here) gets no silent default: the user picks it.
  String? _selectedCashId(List<FamilyAccount> cash) {
    if (widget.prefill == null) {
      return _cashAccountId ?? cash.firstOrNull?.id;
    }
    return cash.any((FamilyAccount a) => a.id == _cashAccountId)
        ? _cashAccountId
        : null;
  }

  @override
  void dispose() {
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  /// Open balance the amount may not exceed; when editing, the entry being
  /// replaced is given back first.
  int get _openBalance =>
      _baseOpenBalance + (_isEdit ? widget.editing!.amountPaisa : 0);

  int get _baseOpenBalance => switch (widget.action) {
    DueAction.collect ||
    DueAction.depositReceive ||
    DueAction.writeOff => widget.contact.receivablePaisa,
    DueAction.repay || DueAction.forgiven => widget.contact.payablePaisa,
    DueAction.holdOut => widget.contact.heldPaisa,
    _ => 0,
  };

  List<FamilyAccount> _cashAccounts(
    FamilyLedgerMetadata? meta,
    ActiveFamilyContext membership,
  ) {
    final bool isHead = membership.member.role == MemberRole.head;
    final List<FamilyAccount> usable = (meta?.accounts ?? const <FamilyAccount>[])
        .where(
          (FamilyAccount a) =>
              !a.isArchived &&
              (isHead ||
                  a.ownerMemberId == null ||
                  a.ownerMemberId == membership.member.id),
        )
        .toList();
    // Cards come last so a cash or bank account stays the default.
    return <FamilyAccount>[
      ...usable.where(
        (FamilyAccount a) =>
            a.accountType == AccountType.asset &&
            (a.subtype == AccountSubtype.cash ||
                a.subtype == AccountSubtype.bank ||
                a.subtype == AccountSubtype.mfs),
      ),
      if (widget.action.allowsCreditCard) ...usable.where(_isCard),
    ];
  }

  static bool _isCard(FamilyAccount a) =>
      a.accountType == AccountType.liability &&
      a.subtype == AccountSubtype.creditCard;

  Future<void> _pickDate({required bool due}) async {
    final DateTime now = DateTime.now();
    final DateTime? picked = await showDatePicker(
      context: context,
      initialDate: due ? (_dueDate ?? now.add(const Duration(days: 7))) : _date,
      firstDate: due ? DateTime(now.year, now.month, now.day) : DateTime(2015),
      lastDate: DateTime(now.year + 10),
    );
    if (picked != null) {
      setState(() => due ? _dueDate = picked : _date = picked);
    }
  }

  Future<void> _save(
    ActiveFamilyContext membership,
    AppStrings s,
    List<FamilyAccount> cash,
    FamilyLedgerMetadata? meta,
  ) async {
    final int? paisa = PaisaFormatter.parseToPaisa(_amount.text);
    if (paisa == null || paisa <= 0) {
      setState(
        () => _error = tr(s, 'সঠিক টাকার পরিমাণ লিখুন', 'Enter a valid amount'),
      );
      return;
    }
    if (widget.action.reducesBalance && paisa > _openBalance) {
      setState(() => _error = mapDueError(StateError('EXCEEDS_BALANCE'), s));
      return;
    }
    final String? cashId = widget.action.needsCashAccount
        ? _selectedCashId(cash)
        : null;
    if (widget.action.needsCashAccount && cashId == null) {
      setState(
        () => _error = mapDueError(StateError('INVALID_ACCOUNT_PAIRING'), s),
      );
      return;
    }
    final int? bill = _billPaisa;
    if (bill != null && paisa > bill) {
      setState(
        () => _error = tr(
          s,
          'ধারের অংশ বিলের চেয়ে বেশি হতে পারে না',
          'The lent part cannot be more than the bill',
        ),
      );
      return;
    }
    final bool split = _myPaisa > 0;
    if (split &&
        !_categories(meta).any((FamilyAccount a) => a.id == _categoryId)) {
      setState(
        () => _error = tr(
          s,
          'আমার অংশের ক্যাটাগরি বেছে নিন',
          'Choose a category for my part',
        ),
      );
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final DuesRepository repo = ref.read(duesRepositoryProvider);
      if (_isEdit) {
        await repo.edit(
          entryId: widget.editing!.entryId,
          clientTxId: _clientTxId,
          amountPaisa: paisa,
          cashAccountId: cashId,
          date: _date,
          description: _note.text.trim(),
          dueDate: widget.action.takesDueDate ? _dueDate : null,
        );
      } else if (split) {
        final String expenseId = await repo.recordSplitBill(
          familyId: membership.family.id,
          clientTxId: _expenseTxId,
          dueClientTxId: _clientTxId,
          contactId: widget.contact.id,
          accountId: cashId!,
          categoryId: _categoryId!,
          totalPaisa: bill!,
          lentPaisa: paisa,
          date: _date,
          description: _note.text.trim(),
          dueDate: _dueDate,
        );
        await widget.prefill?.onSaved?.call(expenseId);
      } else {
        final String entryId = await repo.record(
          familyId: membership.family.id,
          clientTxId: _clientTxId,
          contactId: widget.contact.id,
          action: widget.action,
          amountPaisa: paisa,
          cashAccountId: cashId,
          date: _date,
          description: _note.text.trim(),
          dueDate: widget.action.takesDueDate ? _dueDate : null,
        );
        // Saving again after a failure here is safe: same client id.
        await widget.prefill?.onSaved?.call(entryId);
      }
      invalidateAfterDueMutation(ref);
      if (mounted) {
        Navigator.of(context).pop(true);
      }
    } catch (e) {
      setState(() {
        _saving = false;
        _error = mapDueError(e, s);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final AppLocale locale = ref.watch(appLocaleProvider);
    final AppStrings s = AppStrings.of(locale);
    final ActiveFamilyContext? membership = ref
        .watch(currentMembershipProvider)
        .value;
    final FamilyLedgerMetadata? meta = ref
        .watch(familyLedgerMetadataProvider)
        .value;
    final String symbol = membership?.family.currencySymbol ?? r'$';
    final DueAction action = widget.action;
    final List<FamilyAccount> cash = membership == null
        ? const <FamilyAccount>[]
        : _cashAccounts(meta, membership);
    final String? cashValue = _selectedCashId(cash);

    return SheetShell(
      title: _isEdit
          ? '${tr(s, 'সংশোধন', 'Edit')}: ${widget.contact.name} · ${action.label(s)}'
          : '${widget.contact.name} · ${action.label(s)}',
      child: membership == null
          ? Text(s.genericError)
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                if (action.reducesBalance) ...<Widget>[
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: Text(
                          '${tr(s, 'বাকি আছে', 'Open')}: ${PaisaFormatter.format(_openBalance, symbol: symbol, locale: locale)}',
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ),
                      if (_openBalance > 0)
                        ActionChip(
                          key: const Key('due_full_amount_chip'),
                          label: Text(tr(s, 'পুরোটা', 'Full amount')),
                          onPressed: () => setState(
                            () => _amount.text = plainAmount(_openBalance),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),
                ],
                TextField(
                  key: const Key('due_amount_input'),
                  controller: _amount,
                  autofocus: widget.prefill == null,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: InputDecoration(
                    labelText: _billPaisa == null
                        ? '${tr(s, 'টাকার পরিমাণ', 'Amount')} ($symbol)'
                        : '${tr(s, 'ধারের অংশ', 'Lent part')} ($symbol)',
                    suffixIcon: CalculatorButton(controller: _amount),
                  ),
                ),
                if (_billPaisa != null) ...<Widget>[
                  const SizedBox(height: 8),
                  BillShareLine(
                    billPaisa: _billPaisa!,
                    controller: _amount,
                    symbol: symbol,
                    strings: s,
                  ),
                  ListenableBuilder(
                    listenable: _amount,
                    builder: (BuildContext _, Widget? _) => _myPaisa > 0
                        ? _categoryField(meta, s)
                        : const SizedBox.shrink(),
                  ),
                ],
                const SizedBox(height: 12),
                if (action.needsCashAccount) ...<Widget>[
                  AccountDropdown(
                    fieldKey: const Key('due_cash_account_dropdown'),
                    label: action.isCashIn
                        ? tr(s, 'কোথায় টাকা এলো', 'Money goes into')
                        : tr(s, 'কোথা থেকে টাকা গেল', 'Money comes from'),
                    value: cashValue,
                    accounts: cash,
                    allowNone: false,
                    itemLabel: (FamilyAccount a) => _isCard(a)
                        ? '${a.name} (${tr(s, 'ক্রেডিট কার্ড', 'Credit card')})'
                        : a.name,
                    onChanged: (String? v) =>
                        setState(() => _cashAccountId = v),
                  ),
                  const SizedBox(height: 12),
                ],
                Row(
                  children: <Widget>[
                    Expanded(
                      child: OutlinedButton.icon(
                        key: const Key('due_date_button'),
                        onPressed: () => _pickDate(due: false),
                        icon: const Icon(Icons.event_rounded, size: 18),
                        label: Text(formatDueDate(_date, s)),
                      ),
                    ),
                    if (action.takesDueDate) ...<Widget>[
                      const SizedBox(width: 8),
                      Expanded(
                        child: OutlinedButton.icon(
                          key: const Key('due_return_date_button'),
                          onPressed: () => _pickDate(due: true),
                          icon: const Icon(Icons.alarm_rounded, size: 18),
                          label: Text(
                            _dueDate == null
                                ? tr(s, 'ফেরতের তারিখ', 'Return by')
                                : formatDueDate(_dueDate!, s),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _note,
                  decoration: InputDecoration(
                    labelText: tr(s, 'নোট (ঐচ্ছিক)', 'Note (optional)'),
                  ),
                ),
                if (action == DueAction.writeOff ||
                    action == DueAction.forgiven)
                  Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: Text(
                      action == DueAction.writeOff
                          ? tr(
                              s,
                              'এটি "অনাদায়ী ধার" খরচ হিসেবে লেখা হবে।',
                              'This is recorded as an expense "Unrecovered loan".',
                            )
                          : tr(
                              s,
                              'এটি "মওকুফ হওয়া ধার" আয় হিসেবে লেখা হবে।',
                              'This is recorded as income "Debt forgiven".',
                            ),
                      style: TextStyle(
                        fontSize: AppText.small,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ),
                if (_error != null) ...<Widget>[
                  const SizedBox(height: 12),
                  SheetErrorBanner(_error!),
                ],
                const SizedBox(height: 18),
                FilledButton(
                  key: const Key('save_due_entry_button'),
                  onPressed: _saving
                      ? null
                      : () => _save(membership, s, cash, meta),
                  child: _saving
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

/// Quick flow from the + sheet: pick (or add) a person, pick what happened,
/// then record it.
Future<void> showDueQuickFlow(BuildContext context) async {
  final DueContact? contact = await showBlurredModalSheet<DueContact>(
    context,
    child: const _DuePersonPickerSheet(),
  );
  if (contact == null || !context.mounted) {
    return;
  }
  final DueAction? action = await showBlurredModalSheet<DueAction>(
    context,
    child: _DueActionPickerSheet(contact: contact),
  );
  if (action == null || !context.mounted) {
    return;
  }
  await showDueEntrySheet(context, contact: contact, action: action);
}

class _DuePersonPickerSheet extends ConsumerStatefulWidget {
  const _DuePersonPickerSheet({this.forLending = false});

  final bool forLending;

  @override
  ConsumerState<_DuePersonPickerSheet> createState() =>
      _DuePersonPickerSheetState();
}

class _DuePersonPickerSheetState extends ConsumerState<_DuePersonPickerSheet> {
  String _query = '';

  Future<void> _addNew() async {
    final String? id = await showDueContactSheet(context);
    if (id == null || !mounted) {
      return;
    }
    final DuesSummary data = await ref.read(duesProvider.future);
    final DueContact? c = data.contacts
        .where((DueContact x) => x.id == id)
        .firstOrNull;
    if (c != null && mounted) {
      Navigator.of(context).pop(c);
    }
  }

  @override
  Widget build(BuildContext context) {
    final AppLocale locale = ref.watch(appLocaleProvider);
    final AppStrings s = AppStrings.of(locale);
    final String symbol =
        ref.watch(currentMembershipProvider).value?.family.currencySymbol ??
        r'$';
    final List<DueContact> all =
        ref.watch(duesProvider).value?.contacts ?? const <DueContact>[];
    final String q = _query.trim().toLowerCase();
    final List<DueContact> list = all
        .where(
          (DueContact c) =>
              q.isEmpty ||
              c.name.toLowerCase().contains(q) ||
              c.phone.contains(q),
        )
        .toList();
    String money(int p) =>
        PaisaFormatter.format(p, symbol: symbol, locale: locale);

    return SheetShell(
      title: widget.forLending
          ? tr(s, 'কাকে ধারে দিয়েছেন?', 'Who was it for?')
          : tr(s, 'কার সাথে ধার-দেনা?', 'Who is it with?'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          TextField(
            key: const Key('due_picker_search'),
            onChanged: (String v) => setState(() => _query = v),
            decoration: InputDecoration(
              prefixIcon: const Icon(Icons.search_rounded),
              hintText: tr(s, 'নাম খুঁজুন', 'Search name'),
            ),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            key: const Key('due_picker_add_new'),
            onPressed: _addNew,
            icon: const Icon(Icons.person_add_alt_1_rounded),
            label: Text(tr(s, 'নতুন মানুষ যোগ করুন', 'Add a new person')),
          ),
          const SizedBox(height: 4),
          for (final DueContact c in list.take(30))
            Material(
              type: MaterialType.transparency,
              child: ListTile(
                key: Key('due_picker_${c.id}'),
                contentPadding: EdgeInsets.zero,
                leading: CircleAvatar(
                  backgroundColor: AppColors.indigoStart.withValues(alpha: 0.12),
                  child: Text(
                    c.name.isEmpty ? '?' : c.name.characters.first,
                    style: TextStyle(color: AppColors.indigoStart),
                  ),
                ),
                title: Text(c.name, overflow: TextOverflow.ellipsis),
                subtitle: Text(
                  <String>[
                    if (c.receivablePaisa > 0)
                      '${tr(s, 'পাবো', 'Get')} ${money(c.receivablePaisa)}',
                    if (c.payablePaisa > 0)
                      '${tr(s, 'দেবো', 'Give')} ${money(c.payablePaisa)}',
                    if (c.heldPaisa > 0)
                      '${tr(s, 'আমানত', 'Held')} ${money(c.heldPaisa)}',
                    if (c.isSettled) tr(s, 'কোনো বাকি নেই', 'Nothing open'),
                  ].join(' · '),
                  overflow: TextOverflow.ellipsis,
                ),
                onTap: () => Navigator.of(context).pop(c),
              ),
            ),
        ],
      ),
    );
  }
}

class _DueActionPickerSheet extends ConsumerWidget {
  const _DueActionPickerSheet({required this.contact});

  final DueContact contact;

  bool _enabled(DueAction a) => switch (a) {
    DueAction.collect ||
    DueAction.depositReceive ||
    DueAction.writeOff => contact.receivablePaisa > 0,
    DueAction.repay || DueAction.forgiven => contact.payablePaisa > 0,
    DueAction.holdOut => contact.heldPaisa > 0,
    _ => true,
  };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AppStrings s = AppStrings.of(ref.watch(appLocaleProvider));
    final List<DueAction> actions = DueAction.values.where(_enabled).toList();
    return SheetShell(
      title: '${contact.name} — ${tr(s, 'কী হলো?', 'What happened?')}',
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: <Widget>[
          for (final DueAction a in actions)
            ActionChip(
              key: Key('due_pick_action_${a.code}'),
              avatar: Icon(
                !a.needsCashAccount
                    ? Icons.do_not_disturb_on_outlined
                    : (a.isCashIn
                          ? Icons.south_west_rounded
                          : Icons.north_east_rounded),
                size: 18,
              ),
              label: Text(a.label(s)),
              onPressed: () => Navigator.of(context).pop(a),
            ),
        ],
      ),
    );
  }
}
