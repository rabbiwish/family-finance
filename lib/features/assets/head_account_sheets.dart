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
import '../dashboard/dashboard_provider.dart';
import '../onboarding/onboarding_repository.dart';
import '../reports/reports_repository.dart';
import '../transactions/quick_entry_sheet.dart';
import '../transactions/transactions_repository.dart';
import 'account_card_colors.dart';
import 'assets_repository.dart';

/// Maps Supabase RPC error codes for account, asset, member, and lock actions
/// to localized user-friendly messages.
String mapHeadAdminError(Object error, AppStrings strings) {
  final String msg = error is PostgrestException
      ? error.message
      : error.toString();

  if (msg.contains('FORBIDDEN_HEAD_ONLY')) {
    return strings.isBengali
        ? 'এই কাজটি শুধুমাত্র পরিবারের প্রধান করতে পারবেন'
        : 'Only the family head can perform this action';
  }
  if (msg.contains('MONTH_LOCKED')) {
    return strings.isBengali
        ? 'নির্বাচিত তারিখটি লক করা মাসের মধ্যে পড়েছে'
        : 'Selected date falls within a locked month';
  }
  if (msg.contains('NON_SEQUENTIAL_LOCK')) {
    return strings.isBengali
        ? 'শুধুমাত্র পরবর্তী ধারাবাহিক মাস লক করা যাবে'
        : 'Only the next sequential month can be locked';
  }
  if (msg.contains('NON_SEQUENTIAL_UNLOCK')) {
    return strings.isBengali
        ? 'শুধুমাত্র সর্বশেষ লক করা মাসটি আনলক করা যাবে'
        : 'Only the latest locked month can be unlocked';
  }
  if (msg.contains('CANNOT_ARCHIVE_NONZERO_ACCOUNT')) {
    return strings.isBengali
        ? 'ব্যালেন্স শূন্য না হলে অ্যাকাউন্ট আর্কাইভ করা যাবে না'
        : 'Cannot archive an account with a non-zero balance';
  }
  if (msg.contains('CANNOT_DELETE_SYSTEM_ACCOUNT')) {
    return strings.isBengali
        ? 'সিস্টেম অ্যাকাউন্ট ডিলিট করা যায় না'
        : 'System accounts cannot be deleted';
  }
  if (msg.contains('ACCOUNT_ARCHIVED')) {
    return strings.isBengali
        ? 'আর্কাইভ করা অ্যাকাউন্ট পুনর্মূল্যায়ন করা যায় না'
        : 'Archived accounts cannot be revalued';
  }
  if (msg.contains('NO_VALUE_CHANGE')) {
    return strings.isBengali
        ? 'নতুন বাজারমূল্য বর্তমান মূল্যের চেয়ে ভিন্ন হতে হবে'
        : 'New market value must differ from the current value';
  }
  if (msg.contains('CANNOT_REMOVE_SELF') ||
      msg.contains('CANNOT_REMOVE_HEAD')) {
    return strings.isBengali
        ? 'পরিবার প্রধানকে সরানো যাবে না'
        : 'Cannot remove a family head';
  }
  if (msg.contains('INVALID_AMOUNT')) {
    return strings.isBengali
        ? 'সঠিক অঙ্ক (০ বা তার বেশি) লিখুন'
        : 'Please enter a valid non-negative amount';
  }
  if (msg.contains('INVALID_INPUT')) {
    return strings.isBengali
        ? 'সব প্রয়োজনীয় তথ্য সঠিকভাবে পূরণ করুন'
        : 'Please fill in all required fields';
  }
  return strings.genericError;
}

/// Invalidates ledger metadata, dashboard summaries, transaction lists, and
/// monthly reports after any account creation, update, or asset revaluation.
void invalidateAfterAccountMutation(WidgetRef ref) {
  ref.invalidate(familyLedgerMetadataProvider);
  ref.invalidate(dashboardSummaryProvider);
  ref.invalidate(transactionsListProvider);
  ref.invalidate(monthlyReportProvider);
  ref.invalidate(periodReportProvider);
}

/// Returns localized display label for an [AccountSubtype].
String subtypeDisplayLabel(AccountSubtype subtype, AppStrings strings) {
  switch (subtype) {
    case AccountSubtype.cash:
      return strings.isBengali ? 'নগদ টাকা' : 'Cash';
    case AccountSubtype.bank:
      return strings.isBengali ? 'ব্যাংক' : 'Bank';
    case AccountSubtype.mfs:
      return strings.isBengali ? 'মোবাইল ব্যাংকিং (MFS)' : 'MFS Wallet';
    case AccountSubtype.savings:
      return strings.isBengali ? 'সঞ্চয় / DPS' : 'Savings / DPS';
    case AccountSubtype.fixedAsset:
      return strings.isBengali ? 'স্থায়ী সম্পদ' : 'Fixed Asset';
    case AccountSubtype.preciousMetal:
      return strings.isBengali ? 'স্বর্ণ ও রূপা' : 'Gold & Silver';
    case AccountSubtype.landProperty:
      return strings.isBengali ? 'জমি ও ফ্ল্যাট' : 'Land & Property';
    case AccountSubtype.loan:
      return strings.isBengali ? 'ঋণ (Loan)' : 'Loan';
    case AccountSubtype.creditCard:
      return strings.isBengali ? 'ক্রেডিট কার্ড' : 'Credit Card';
    case AccountSubtype.receivable:
      return strings.isBengali ? 'পাওনা (ধার দেওয়া)' : 'Receivable';
    case AccountSubtype.payable:
      return strings.isBengali ? 'দেনা (ধার নেওয়া)' : 'Payable';
    case AccountSubtype.depositHeld:
      return strings.isBengali ? 'আমানত (অন্যের টাকা)' : 'Held deposit';
    case AccountSubtype.systemEquity:
      return strings.isBengali ? 'সিস্টেম ইক্যুইটি' : 'System Equity';
    case AccountSubtype.category:
      return strings.categoryLabel;
  }
}

/// Opens the Head-only sheet for creating a new Asset or Liability account.
Future<bool?> showAddAccountSheet(BuildContext context) {
  return showBlurredModalSheet<bool>(context, child: const AddAccountSheet());
}

/// Opens the Head-only sheet for revaluing a `SAVINGS` or `FIXED_ASSET` account.
Future<bool?> showRevalueAssetSheet(
  BuildContext context, {
  required FamilyAccount account,
}) {
  return showBlurredModalSheet<bool>(
    context,
    child: RevalueAssetSheet(account: account),
  );
}

/// Opens the Head-only sheet for renaming or archiving/unarchiving an account.
Future<bool?> showEditAccountSheet(
  BuildContext context, {
  required FamilyAccount account,
}) {
  return showBlurredModalSheet<bool>(
    context,
    child: EditAccountSheet(account: account),
  );
}

class _SubtypeOption {
  const _SubtypeOption(this.accountType, this.subtype);

  final AccountType accountType;
  final AccountSubtype subtype;
}

/// Head-only sheet for adding an Asset/Liability account with optional opening balance.
class AddAccountSheet extends ConsumerStatefulWidget {
  const AddAccountSheet({super.key});

  @override
  ConsumerState<AddAccountSheet> createState() => _AddAccountSheetState();
}

class _AddAccountSheetState extends ConsumerState<AddAccountSheet> {
  static const Uuid _uuid = Uuid();
  static const List<_SubtypeOption> _options = <_SubtypeOption>[
    _SubtypeOption(AccountType.asset, AccountSubtype.cash),
    _SubtypeOption(AccountType.asset, AccountSubtype.bank),
    _SubtypeOption(AccountType.asset, AccountSubtype.mfs),
    _SubtypeOption(AccountType.asset, AccountSubtype.savings),
    _SubtypeOption(AccountType.asset, AccountSubtype.fixedAsset),
    _SubtypeOption(AccountType.liability, AccountSubtype.loan),
    _SubtypeOption(AccountType.liability, AccountSubtype.creditCard),
  ];

  late final String _clientTxId;
  late final TextEditingController _nameController;
  late final TextEditingController _openingController;

  _SubtypeOption _selected = _options[1]; // BANK default
  String? _ownerMemberId; // null => Joint
  String? _selectedColorHex; // null => auto default
  DateTime _openingDate = DateTime.now();
  bool _isSubmitting = false;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _clientTxId = _uuid.v4();
    _nameController = TextEditingController();
    _openingController = TextEditingController();
  }

  @override
  void dispose() {
    _nameController.dispose();
    _openingController.dispose();
    super.dispose();
  }

  Future<void> _pickOpeningDate(
    DateTime? maxLockedMonthEnd,
    AppStrings strings,
  ) async {
    final DateTime now = DateTime.now();
    final DateTime firstAllowed = maxLockedMonthEnd != null
        ? DateTime(
            maxLockedMonthEnd.year,
            maxLockedMonthEnd.month,
            maxLockedMonthEnd.day + 1,
          )
        : DateTime(2000, 1, 1);
    final DateTime initial = _openingDate.isBefore(firstAllowed)
        ? firstAllowed
        : _openingDate;
    final DateTime lastDate = DateTime(now.year + 2, 12, 31);
    final DateTime effectiveFirst = firstAllowed.isAfter(lastDate)
        ? lastDate
        : firstAllowed;

    final DateTime? picked = await showDatePicker(
      context: context,
      initialDate: initial.isAfter(lastDate) ? lastDate : initial,
      firstDate: effectiveFirst,
      lastDate: lastDate,
      helpText: strings.dateLabel,
    );
    if (picked != null && mounted) {
      setState(() {
        _openingDate = picked;
        _errorMessage = null;
      });
    }
  }

  bool _isDateLocked(DateTime date, DateTime? maxLockedMonthEnd) {
    if (maxLockedMonthEnd == null) {
      return false;
    }
    final DateTime day = DateTime(date.year, date.month, date.day);
    final DateTime lockEnd = DateTime(
      maxLockedMonthEnd.year,
      maxLockedMonthEnd.month,
      maxLockedMonthEnd.day,
    );
    return !day.isAfter(lockEnd);
  }

  Future<void> _submit({
    required ActiveFamilyContext membership,
    required FamilyLedgerMetadata? metadata,
    required AppStrings strings,
  }) async {
    if (_isSubmitting) {
      return;
    }

    final String name = _nameController.text.trim();
    if (name.isEmpty) {
      setState(() {
        _errorMessage = strings.isBengali
            ? 'অ্যাকাউন্টের নাম লিখুন'
            : 'Please enter an account name';
      });
      return;
    }

    int openingBalancePaisa = 0;
    final String rawOpening = _openingController.text.trim();
    if (rawOpening.isNotEmpty) {
      final int? parsed = PaisaFormatter.parseToPaisa(rawOpening);
      if (parsed == null || parsed < 0) {
        setState(() {
          _errorMessage = strings.isBengali
              ? 'সঠিক প্রারম্ভিক ব্যালেন্স লিখুন'
              : 'Please enter a valid opening balance';
        });
        return;
      }
      openingBalancePaisa = parsed;
    }

    if (openingBalancePaisa > 0 &&
        _isDateLocked(_openingDate, metadata?.maxLockedMonthEnd)) {
      setState(() {
        _errorMessage = strings.isBengali
            ? 'নির্বাচিত তারিখটি লক করা মাসের মধ্যে পড়েছে'
            : 'The selected date falls inside a locked month';
      });
      return;
    }

    setState(() {
      _isSubmitting = true;
      _errorMessage = null;
    });

    try {
      await ref
          .read(assetsAndSettingsRepositoryProvider)
          .createAccount(
            familyId: membership.family.id,
            name: name,
            accountType: _selected.accountType,
            subtype: _selected.subtype,
            ownerMemberId: _ownerMemberId,
            openingBalancePaisa: openingBalancePaisa,
            openingDate: openingBalancePaisa > 0 ? _openingDate : null,
            clientTxId: _clientTxId,
            cardColor: _selectedColorHex,
          );
      invalidateAfterAccountMutation(ref);
      if (mounted) {
        Navigator.of(context).pop(true);
      }
    } catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _isSubmitting = false;
        _errorMessage = mapHeadAdminError(error, strings);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final AppLocale locale = ref.watch(appLocaleProvider);
    final AppStrings strings = AppStrings.of(locale);
    final ActiveFamilyContext? membership = ref
        .watch(currentMembershipProvider)
        .value;
    final FamilyLedgerMetadata? metadata = ref
        .watch(familyLedgerMetadataProvider)
        .value;

    final List<FamilyMember> activeMembers =
        (metadata?.members ?? const <FamilyMember>[])
            .where((FamilyMember m) => m.isActive)
            .toList();
    final String currencySymbol = membership?.family.currencySymbol ?? r'$';

    return _SheetShell(
      title: strings.isBengali
          ? 'নতুন অ্যাসেট বা দায় যোগ করুন'
          : 'Add New Asset or Liability',
      child: membership == null
          ? Text(strings.genericError)
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                TextField(
                  key: const Key('add_account_name_input'),
                  controller: _nameController,
                  textInputAction: TextInputAction.next,
                  decoration: InputDecoration(
                    labelText: strings.isBengali
                        ? 'অ্যাকাউন্টের নাম'
                        : 'Account Name',
                    hintText: strings.isBengali
                        ? 'যেমন: ইসলামী ব্যাংক, সঞ্চয়পত্র'
                        : 'e.g. City Bank, Savings Bond',
                    prefixIcon: const Icon(
                      Icons.account_balance_wallet_outlined,
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                Text(
                  strings.isBengali ? 'ধরন নির্বাচন করুন' : 'Account Type',
                  style: Theme.of(context).textTheme.labelLarge,
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: _options.map((_SubtypeOption option) {
                    final bool isSelected = option.subtype == _selected.subtype;
                    return ChoiceChip(
                      key: Key('subtype_chip_${option.subtype.dbValue}'),
                      label: Text(subtypeDisplayLabel(option.subtype, strings)),
                      selected: isSelected,
                      selectedColor: AppColors.indigoStart.withValues(
                        alpha: 0.16,
                      ),
                      onSelected: _isSubmitting
                          ? null
                          : (_) => setState(() => _selected = option),
                    );
                  }).toList(),
                ),
                const SizedBox(height: 14),
                Text(
                  strings.isBengali ? 'মালিকানা' : 'Owner',
                  style: Theme.of(context).textTheme.labelLarge,
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: <Widget>[
                    ChoiceChip(
                      label: Text(strings.jointAccountTag),
                      selected: _ownerMemberId == null,
                      onSelected: _isSubmitting
                          ? null
                          : (_) => setState(() => _ownerMemberId = null),
                    ),
                    ...activeMembers.map(
                      (FamilyMember member) => ChoiceChip(
                        label: Text(member.displayName),
                        selected: _ownerMemberId == member.id,
                        onSelected: _isSubmitting
                            ? null
                            : (_) => setState(() => _ownerMemberId = member.id),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                TextField(
                  key: const Key('add_account_opening_balance_input'),
                  controller: _openingController,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: InputDecoration(
                    suffixIcon: CalculatorButton(controller: _openingController),
                    labelText:
                        '${strings.openingBalanceLabel} (${strings.isBengali ? 'ঐচ্ছিক' : 'Optional'})',
                    prefixText: '$currencySymbol ',
                    hintText: strings.isBengali ? '০' : '0',
                    prefixIcon: const Icon(Icons.savings_outlined),
                  ),
                ),
                const SizedBox(height: 10),
                Align(
                  alignment: Alignment.centerLeft,
                  child: OutlinedButton.icon(
                    key: const Key('add_account_opening_date_button'),
                    onPressed: _isSubmitting
                        ? null
                        : () => _pickOpeningDate(
                            metadata?.maxLockedMonthEnd,
                            strings,
                          ),
                    icon: const Icon(Icons.calendar_today_rounded, size: 16),
                    label: Text(
                      '${strings.dateLabel}: ${_formatDate(_openingDate, strings, locale)}',
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                _AccountColorPickerSection(
                  selectedHex: _selectedColorHex,
                  strings: strings,
                  onSelected: (String? hex) =>
                      setState(() => _selectedColorHex = hex),
                ),
                if (_errorMessage != null) ...<Widget>[
                  const SizedBox(height: 12),
                  _SheetErrorBanner(message: _errorMessage!),
                ],
                const SizedBox(height: 18),
                FilledButton(
                  key: const Key('submit_add_account_button'),
                  onPressed: _isSubmitting
                      ? null
                      : () => _submit(
                          membership: membership,
                          metadata: metadata,
                          strings: strings,
                        ),
                  child: _isSubmitting
                      ? const _ButtonLoader()
                      : Text(strings.save),
                ),
              ],
            ),
    );
  }
}

/// Head-only sheet for revaluing a `SAVINGS` or `FIXED_ASSET` account.
class RevalueAssetSheet extends ConsumerStatefulWidget {
  const RevalueAssetSheet({super.key, required this.account});

  final FamilyAccount account;

  @override
  ConsumerState<RevalueAssetSheet> createState() => _RevalueAssetSheetState();
}

class _RevalueAssetSheetState extends ConsumerState<RevalueAssetSheet> {
  static const Uuid _uuid = Uuid();

  late final String _clientTxId;
  late final TextEditingController _valueController;
  late final TextEditingController _noteController;

  DateTime _entryDate = DateTime.now();
  bool _isSubmitting = false;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _clientTxId = _uuid.v4();
    _valueController = TextEditingController();
    _noteController = TextEditingController();
  }

  @override
  void dispose() {
    _valueController.dispose();
    _noteController.dispose();
    super.dispose();
  }

  Future<void> _pickDate(
    DateTime? maxLockedMonthEnd,
    AppStrings strings,
  ) async {
    final DateTime now = DateTime.now();
    final DateTime firstAllowed = maxLockedMonthEnd != null
        ? DateTime(
            maxLockedMonthEnd.year,
            maxLockedMonthEnd.month,
            maxLockedMonthEnd.day + 1,
          )
        : DateTime(2000, 1, 1);
    final DateTime initial = _entryDate.isBefore(firstAllowed)
        ? firstAllowed
        : _entryDate;
    final DateTime lastDate = DateTime(now.year + 2, 12, 31);
    final DateTime effectiveFirst = firstAllowed.isAfter(lastDate)
        ? lastDate
        : firstAllowed;

    final DateTime? picked = await showDatePicker(
      context: context,
      initialDate: initial.isAfter(lastDate) ? lastDate : initial,
      firstDate: effectiveFirst,
      lastDate: lastDate,
      helpText: strings.dateLabel,
    );
    if (picked != null && mounted) {
      setState(() {
        _entryDate = picked;
        _errorMessage = null;
      });
    }
  }

  Future<void> _submit({
    required FamilyLedgerMetadata? metadata,
    required AppStrings strings,
  }) async {
    if (_isSubmitting) {
      return;
    }

    final int? newValuePaisa = PaisaFormatter.parseToPaisa(
      _valueController.text,
    );
    if (newValuePaisa == null || newValuePaisa < 0) {
      setState(() {
        _errorMessage = strings.isBengali
            ? 'অনুগ্রহ করে সঠিক বাজারমূল্য লিখুন'
            : 'Please enter a valid market value';
      });
      return;
    }

    if (newValuePaisa == widget.account.balancePaisa) {
      setState(() {
        _errorMessage = strings.isBengali
            ? 'নতুন বাজারমূল্য বর্তমান মূল্যের চেয়ে ভিন্ন হতে হবে'
            : 'New market value must differ from the current value';
      });
      return;
    }

    if (metadata?.maxLockedMonthEnd != null) {
      final DateTime day = DateTime(
        _entryDate.year,
        _entryDate.month,
        _entryDate.day,
      );
      final DateTime lockEnd = DateTime(
        metadata!.maxLockedMonthEnd!.year,
        metadata.maxLockedMonthEnd!.month,
        metadata.maxLockedMonthEnd!.day,
      );
      if (!day.isAfter(lockEnd)) {
        setState(() {
          _errorMessage = strings.isBengali
              ? 'নির্বাচিত তারিখটি লক করা মাসের মধ্যে পড়েছে'
              : 'Selected date falls inside a locked month';
        });
        return;
      }
    }

    setState(() {
      _isSubmitting = true;
      _errorMessage = null;
    });

    try {
      await ref
          .read(assetsAndSettingsRepositoryProvider)
          .revalueAsset(
            accountId: widget.account.id,
            clientTxId: _clientTxId,
            entryDate: _entryDate,
            newValuePaisa: newValuePaisa,
            description: _noteController.text.trim(),
          );
      invalidateAfterAccountMutation(ref);
      if (mounted) {
        Navigator.of(context).pop(true);
      }
    } catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _isSubmitting = false;
        _errorMessage = mapHeadAdminError(error, strings);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final AppLocale locale = ref.watch(appLocaleProvider);
    final AppStrings strings = AppStrings.of(locale);
    final ActiveFamilyContext? membership = ref
        .watch(currentMembershipProvider)
        .value;
    final FamilyLedgerMetadata? metadata = ref
        .watch(familyLedgerMetadataProvider)
        .value;
    final String currencySymbol = membership?.family.currencySymbol ?? r'$';

    final int? parsedInput = PaisaFormatter.parseToPaisa(_valueController.text);
    final int? deltaPaisa = parsedInput != null
        ? parsedInput - widget.account.balancePaisa
        : null;

    return _SheetShell(
      title: '${strings.updateValueButton} · ${widget.account.name}',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: AppColors.surfaceMuted,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: AppColors.borderSubtle),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: <Widget>[
                Text(
                  strings.isBengali ? 'বর্তমান মূল্য' : 'Current Value',
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
                Text(
                  PaisaFormatter.format(
                    widget.account.balancePaisa,
                    symbol: currencySymbol,
                    locale: locale,
                  ),
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          TextField(
            key: const Key('revalue_amount_input'),
            controller: _valueController,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            onChanged: (_) => setState(() => _errorMessage = null),
            decoration: InputDecoration(
              suffixIcon: CalculatorButton(controller: _valueController, onApplied: () => setState(() => _errorMessage = null)),
              labelText: strings.newMarketValueLabel,
              prefixText: '$currencySymbol ',
              prefixIcon: const Icon(Icons.trending_up_rounded),
            ),
          ),
          if (deltaPaisa != null && deltaPaisa != 0) ...<Widget>[
            const SizedBox(height: 8),
            Text(
              '${strings.isBengali ? 'পার্থক্য:' : 'Change:'} '
              '${PaisaFormatter.format(deltaPaisa, symbol: currencySymbol, locale: locale, showSign: true)}',
              style: TextStyle(
                fontSize: AppText.label,
                fontWeight: FontWeight.w600,
                color: deltaPaisa > 0
                    ? AppColors.incomeGreen
                    : AppColors.expenseRed,
              ),
            ),
          ],
          const SizedBox(height: 12),
          TextField(
            key: const Key('revalue_note_input'),
            controller: _noteController,
            textInputAction: TextInputAction.done,
            decoration: InputDecoration(
              labelText: strings.noteLabel,
              hintText: strings.isBengali
                  ? 'যেমন: বর্তমান বাজারদর অনুযায়ী'
                  : 'e.g. Updated market valuation',
              prefixIcon: const Icon(Icons.notes_rounded),
            ),
          ),
          const SizedBox(height: 10),
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
              key: const Key('revalue_date_button'),
              onPressed: _isSubmitting
                  ? null
                  : () => _pickDate(metadata?.maxLockedMonthEnd, strings),
              icon: const Icon(Icons.calendar_today_rounded, size: 16),
              label: Text(
                '${strings.dateLabel}: ${_formatDate(_entryDate, strings, locale)}',
              ),
            ),
          ),
          if (_errorMessage != null) ...<Widget>[
            const SizedBox(height: 12),
            _SheetErrorBanner(message: _errorMessage!),
          ],
          const SizedBox(height: 18),
          FilledButton(
            key: const Key('submit_revalue_button'),
            onPressed: _isSubmitting
                ? null
                : () => _submit(metadata: metadata, strings: strings),
            child: _isSubmitting ? const _ButtonLoader() : Text(strings.save),
          ),
        ],
      ),
    );
  }
}

/// Head-only sheet for renaming or archiving/unarchiving an account.
class EditAccountSheet extends ConsumerStatefulWidget {
  const EditAccountSheet({super.key, required this.account});

  final FamilyAccount account;

  @override
  ConsumerState<EditAccountSheet> createState() => _EditAccountSheetState();
}

String _plainAmount(int paisa) {
  final int whole = paisa ~/ 100;
  final int frac = paisa % 100;
  return frac == 0 ? '$whole' : '$whole.${frac.toString().padLeft(2, '0')}';
}

class _EditAccountSheetState extends ConsumerState<EditAccountSheet> {
  late final TextEditingController _nameController;
  late bool _isArchived;
  late final TextEditingController _balanceController;
  String? _selectedColorHex;
  String? _selectedOwnerMemberId;
  bool _isSubmitting = false;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(text: widget.account.name);
    _isArchived = widget.account.isArchived;
    _selectedColorHex = widget.account.cardColor;
    _selectedOwnerMemberId = widget.account.ownerMemberId;
    _balanceController = TextEditingController(
      text: _plainAmount(widget.account.balancePaisa),
    );
  }

  @override
  void dispose() {
    _nameController.dispose();
    _balanceController.dispose();
    super.dispose();
  }

  Future<void> _submit(AppStrings strings) async {
    if (_isSubmitting) {
      return;
    }
    final String name = _nameController.text.trim();
    if (name.isEmpty) {
      setState(() {
        _errorMessage = strings.isBengali
            ? 'অ্যাকাউন্টের নাম লিখুন'
            : 'Please enter an account name';
      });
      return;
    }

    final bool canSetBalance = widget.account.isLiquid && !_isArchived;
    int? newBalance;
    if (canSetBalance) {
      newBalance = PaisaFormatter.parseToPaisa(_balanceController.text);
      if (newBalance == null || newBalance < 0) {
        setState(() {
          _errorMessage = strings.isBengali
              ? 'সঠিক ব্যালেন্স লিখুন'
              : 'Please enter a valid balance';
        });
        return;
      }
    }

    setState(() {
      _isSubmitting = true;
      _errorMessage = null;
    });

    try {
      if (newBalance != null && newBalance != widget.account.balancePaisa) {
        await ref
            .read(assetsAndSettingsRepositoryProvider)
            .revalueAsset(
              accountId: widget.account.id,
              clientTxId: const Uuid().v4(),
              entryDate: DateTime.now(),
              newValuePaisa: newBalance,
              description: strings.isBengali ? 'ব্যালেন্স সেট' : 'Balance set',
            );
      }
      await ref
          .read(assetsAndSettingsRepositoryProvider)
          .updateAccount(
            accountId: widget.account.id,
            name: name,
            isArchived: _isArchived,
            cardColor: _selectedColorHex ?? '',
            ownerMemberId: _selectedOwnerMemberId,
            updateOwner: true,
          );
      invalidateAfterAccountMutation(ref);
      if (mounted) {
        Navigator.of(context).pop(true);
      }
    } catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _isSubmitting = false;
        _errorMessage = mapHeadAdminError(error, strings);
      });
    }
  }

  Future<void> _confirmDelete(AppStrings strings) async {
    if (_isSubmitting) {
      return;
    }
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
        title: Text(
          strings.isBengali ? 'অ্যাকাউন্ট ডিলিট?' : 'Delete account?',
        ),
        content: Text(
          strings.isBengali
              ? '"${widget.account.name}" এবং এর সাথে জড়িত সব লেনদেন স্থায়ীভাবে মুছে যাবে। এটি আর ফেরানো যাবে না।'
              : '"${widget.account.name}" and every transaction involving it will be permanently deleted. This cannot be undone.',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(strings.cancel),
          ),
          FilledButton(
            key: const Key('confirm_delete_account_button'),
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.expenseFill,
              minimumSize: const Size(100, 42),
            ),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(strings.isBengali ? 'ডিলিট করুন' : 'Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) {
      return;
    }

    setState(() {
      _isSubmitting = true;
      _errorMessage = null;
    });
    try {
      await ref
          .read(assetsAndSettingsRepositoryProvider)
          .deleteAccount(widget.account.id);
      invalidateAfterAccountMutation(ref);
      if (mounted) {
        Navigator.of(context).pop(true);
      }
    } catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _isSubmitting = false;
        _errorMessage = mapHeadAdminError(error, strings);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final AppLocale locale = ref.watch(appLocaleProvider);
    final AppStrings strings = AppStrings.of(locale);
    final bool hasBalance = widget.account.balancePaisa != 0;

    return _SheetShell(
      title: strings.isBengali ? 'অ্যাকাউন্ট সম্পাদনা' : 'Edit Account',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          TextField(
            key: const Key('edit_account_name_input'),
            controller: _nameController,
            decoration: InputDecoration(
              labelText: strings.isBengali
                  ? 'অ্যাকাউন্টের নাম'
                  : 'Account Name',
              prefixIcon: const Icon(Icons.edit_outlined),
            ),
          ),
          if (widget.account.isLiquid &&
              !widget.account.isArchived) ...<Widget>[
            const SizedBox(height: 14),
            TextField(
              key: const Key('edit_account_balance_input'),
              controller: _balanceController,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: InputDecoration(
                suffixIcon: CalculatorButton(controller: _balanceController),
                labelText: strings.isBengali
                    ? 'বর্তমান ব্যালেন্স'
                    : 'Current balance',
                helperText: strings.isBengali
                    ? 'পরিবর্তন করলে পার্থক্যটি সমন্বয় হিসেবে যোগ হবে'
                    : 'Changing it records the difference as an adjustment',
                prefixIcon: const Icon(Icons.account_balance_wallet_outlined),
              ),
            ),
          ],
          if (widget.account.accountType == AccountType.asset ||
              widget.account.accountType == AccountType.liability) ...<Widget>[
            const SizedBox(height: 14),
            Builder(
              builder: (BuildContext context) {
                final List<FamilyMember> members =
                    ref.watch(familyLedgerMetadataProvider).value?.members ??
                    const <FamilyMember>[];
                final List<FamilyMember> activeMembers = members
                    .where((FamilyMember m) => m.isActive)
                    .toList();
                final String? effectiveOwner =
                    activeMembers.any(
                      (FamilyMember m) => m.id == _selectedOwnerMemberId,
                    )
                    ? _selectedOwnerMemberId
                    : null;
                return DropdownButtonFormField<String?>(
                  key: const Key('edit_account_owner_dropdown'),
                  initialValue: effectiveOwner,
                  isExpanded: true,
                  decoration: InputDecoration(
                    labelText: strings.isBengali
                        ? 'অ্যাকাউন্টের মালিকানা'
                        : 'Account Ownership',
                    prefixIcon: const Icon(Icons.people_outline_rounded),
                  ),
                  items: <DropdownMenuItem<String?>>[
                    DropdownMenuItem<String?>(
                      value: null,
                      child: Text(
                        strings.isBengali
                            ? 'যৌথ অ্যাকাউন্ট (Joint)'
                            : 'Joint Family Account',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    ...activeMembers.map(
                      (FamilyMember m) => DropdownMenuItem<String?>(
                        value: m.id,
                        child: Text(
                          strings.isBengali
                              ? '${m.displayName} (ব্যক্তিগত)'
                              : '${m.displayName} (Personal)',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                  ],
                  onChanged: (String? val) =>
                      setState(() => _selectedOwnerMemberId = val),
                );
              },
            ),
          ],
          const SizedBox(height: 14),
          _AccountColorPickerSection(
            selectedHex: _selectedColorHex,
            strings: strings,
            onSelected: (String? hex) =>
                setState(() => _selectedColorHex = hex),
          ),
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: AppColors.surfaceMuted,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: AppColors.borderSubtle),
            ),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        strings.archiveAccount,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      if (hasBalance && !_isArchived)
                        Text(
                          strings.isBengali
                              ? 'আর্কাইভ করতে ব্যালেন্স শূন্য হতে হবে'
                              : 'Balance must be zero before archiving',
                          style: Theme.of(context).textTheme.labelSmall,
                        ),
                    ],
                  ),
                ),
                Switch(
                  key: const Key('edit_account_archive_switch'),
                  value: _isArchived,
                  onChanged: _isSubmitting || (hasBalance && !_isArchived)
                      ? null
                      : (bool val) => setState(() => _isArchived = val),
                ),
              ],
            ),
          ),
          if (_errorMessage != null) ...<Widget>[
            const SizedBox(height: 12),
            _SheetErrorBanner(message: _errorMessage!),
          ],
          const SizedBox(height: 18),
          FilledButton(
            key: const Key('submit_edit_account_button'),
            onPressed: _isSubmitting ? null : () => _submit(strings),
            child: _isSubmitting ? const _ButtonLoader() : Text(strings.save),
          ),
          if (!widget.account.isSystem) ...<Widget>[
            const SizedBox(height: 10),
            OutlinedButton.icon(
              key: const Key('delete_account_button'),
              onPressed: _isSubmitting ? null : () => _confirmDelete(strings),
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(double.infinity, 48),
                foregroundColor: AppColors.expenseRed,
                side: BorderSide(
                  color: AppColors.expenseRed.withValues(alpha: 0.45),
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                ),
              ),
              icon: const Icon(Icons.delete_outline_rounded, size: 18),
              label: Text(
                strings.isBengali ? 'অ্যাকাউন্ট ডিলিট করুন' : 'Delete Account',
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _SheetShell extends StatelessWidget {
  const _SheetShell({required this.title, required this.child});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final double bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    final double maxHeight = MediaQuery.sizeOf(context).height * 0.9;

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

class _SheetErrorBanner extends StatelessWidget {
  const _SheetErrorBanner({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.expenseSoft,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.expenseRed.withValues(alpha: 0.35)),
      ),
      child: Row(
        children: <Widget>[
          Icon(
            Icons.error_outline_rounded,
            color: AppColors.expenseRed,
            size: 18,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: TextStyle(
                fontSize: AppText.label,
                fontWeight: FontWeight.w600,
                color: AppColors.expenseRed,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ButtonLoader extends StatelessWidget {
  const _ButtonLoader();

  @override
  Widget build(BuildContext context) {
    return const SizedBox(
      width: 20,
      height: 20,
      child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
    );
  }
}

String _formatDate(DateTime date, AppStrings strings, AppLocale locale) {
  final String day = PaisaFormatter.toLocalizedDigits(
    date.day.toString(),
    locale,
  );
  final String year = PaisaFormatter.toLocalizedDigits(
    date.year.toString(),
    locale,
  );
  return '$day ${strings.monthName(date.month)} $year';
}


class _AccountColorPickerSection extends StatelessWidget {
  const _AccountColorPickerSection({
    required this.selectedHex,
    required this.strings,
    required this.onSelected,
  });

  final String? selectedHex;
  final AppStrings strings;
  final ValueChanged<String?> onSelected;

  @override
  Widget build(BuildContext context) {
    final String? normalized = selectedHex?.trim().toUpperCase();
    return Container(
      key: const Key('account_color_picker_section'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.surfaceMuted,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(
                Icons.palette_outlined,
                size: 16,
                color: AppColors.indigoStart,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  strings.isBengali ? 'কার্ডের রঙ বাছুন' : 'Card Color',
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                ),
              ),
              if (normalized != null && normalized.isNotEmpty)
                InkWell(
                  key: const Key('account_color_reset_auto'),
                  borderRadius: BorderRadius.circular(999),
                  onTap: () => onSelected(null),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 2,
                    ),
                    child: Text(
                      strings.isBengali ? 'ডিফল্ট' : 'Auto',
                      style: TextStyle(
                        fontSize: AppText.small,
                        fontWeight: FontWeight.w600,
                        color: AppColors.indigoStart,
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: kAccountColorPresets.map((AccountColorPreset preset) {
              final bool isSelected = normalized == preset.hex.toUpperCase();
              return Tooltip(
                message: strings.isBengali ? preset.labelBn : preset.labelEn,
                child: InkWell(
                  key: Key('account_color_swatch_${preset.hex.substring(1)}'),
                  customBorder: const CircleBorder(),
                  onTap: () => onSelected(preset.hex),
                  child: Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(
                      color: preset.color,
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: isSelected
                            ? AppColors.textPrimary
                            : Colors.white,
                        width: isSelected ? 2.5 : 1.5,
                      ),
                      boxShadow: <BoxShadow>[
                        BoxShadow(
                          color: preset.color.withValues(alpha: 0.30),
                          blurRadius: 6,
                          offset: const Offset(0, 2),
                        ),
                      ],
                    ),
                    child: isSelected
                        ? const Icon(
                            Icons.check_rounded,
                            size: 17,
                            color: Colors.white,
                          )
                        : null,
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
