import 'dart:async';
import 'dart:ui';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import '../offline/offline_queue.dart';
import '../../core/cache/local_cache_service.dart';
import '../../core/widgets/calculator.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/models/accounting_models.dart';
import '../../core/money/paisa_formatter.dart';
import '../../core/supabase/supabase_client_provider.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/grouped_category_picker.dart';
import '../../core/widgets/split_payment_selector.dart';
import '../dues/bill_share.dart';
import '../dues/dues_models.dart';
import '../dues/dues_repository.dart';
import '../dues/dues_sheets.dart';
import '../assets/account_card_colors.dart';
import '../dashboard/dashboard_provider.dart';
import '../onboarding/onboarding_repository.dart';
import '../planning/planning_models.dart';
import '../planning/planning_repository.dart';
import '../reports/reports_repository.dart';
import 'ai_voice_service.dart';
import 'transactions_repository.dart';
import 'widgets/ai_voice_orb_sheet.dart';

/// Presents [child] inside a dimmed, Gaussian-blurred (`sigma=6`) bottom sheet.
Future<T?> showBlurredModalSheet<T>(
  BuildContext context, {
  required Widget child,
}) {
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    barrierColor: AppColors.scrim.withValues(alpha: 0.28),
    builder: (BuildContext sheetContext) {
      return Stack(
        children: <Widget>[
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => Navigator.of(sheetContext).pop(),
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 6, sigmaY: 6),
                child: const ColoredBox(color: Colors.transparent),
              ),
            ),
          ),
          Align(alignment: Alignment.bottomCenter, child: child),
        ],
      );
    },
  );
}

/// Opens the blurred rounded Quick Entry modal sheet for creating or replacing
/// a ledger entry. Returns `true` if a transaction was posted/replaced.
Future<bool?> showQuickEntrySheet(
  BuildContext context, {
  JournalEntrySummary? editingEntry,
  String? initialProjectId,
  String? initialProjectTaskId,
  TxKind? initialKind,
  String? initialLoanAccountId,
  int? initialAmountPaisa,
  String? initialAccountId,
  String? initialCategoryId,
  String? initialNote,
  DateTime? initialDate,
}) {
  return showBlurredModalSheet<bool>(
    context,
    child: QuickEntrySheet(
      editingEntry: editingEntry,
      initialProjectId: initialProjectId,
      initialProjectTaskId: initialProjectTaskId,
      initialKind: initialKind,
      initialLoanAccountId: initialLoanAccountId,
      initialAmountPaisa: initialAmountPaisa,
      initialAccountId: initialAccountId,
      initialCategoryId: initialCategoryId,
      initialNote: initialNote,
      initialDate: initialDate,
    ),
  );
}

/// Modal bottom sheet for fast daily transactions (Expense, Income, Transfer)
/// and Head-only Loan Borrow / Repayment entries.
class QuickEntrySheet extends ConsumerStatefulWidget {
  const QuickEntrySheet({
    super.key,
    this.editingEntry,
    this.initialProjectId,
    this.initialProjectTaskId,
    this.initialKind,
    this.initialLoanAccountId,
    this.initialAmountPaisa,
    this.initialAccountId,
    this.initialCategoryId,
    this.initialNote,
    this.initialDate,
  });

  final JournalEntrySummary? editingEntry;
  final String? initialProjectId;
  final String? initialProjectTaskId;

  /// Opens on this kind (e.g. loan repayment from the Loans screen).
  final TxKind? initialKind;

  /// Preselects this loan account for loan borrow / repayment.
  final String? initialLoanAccountId;

  /// Prefills the amount (paisa), e.g. the EMI.
  final int? initialAmountPaisa;

  /// Values an auto message already knows, for an expense or income.
  final String? initialAccountId;
  final String? initialCategoryId;
  final String? initialNote;
  final DateTime? initialDate;

  @override
  ConsumerState<QuickEntrySheet> createState() => _QuickEntrySheetState();
}

class _QuickEntrySheetState extends ConsumerState<QuickEntrySheet> {
  static const Uuid _uuid = Uuid();
  static const List<int> _quickChipTakas = <int>[100, 500, 1000, 5000];

  late final String _clientTxId;
  late final TextEditingController _amountController;
  late final TextEditingController _interestController;
  late final TextEditingController _feeController;
  late final TextEditingController _noteController;
  final SplitPaymentController _splitController = SplitPaymentController();

  late TxKind _txKind;
  late DateTime _entryDate;

  String? _fromAccountId;
  String? _toAccountId;
  String? _interestExpenseAccountId;
  String? _feeExpenseAccountId;
  bool _feeCategoryManuallyChosen = false;
  String? _attributedMemberId;
  String? _selectedProjectId;
  String? _selectedProjectTaskId;

  /// Someone who owes part of this bill, and how much of it.
  DueContact? _sharePerson;
  final TextEditingController _shareController = TextEditingController();
  final String _shareTxId = _uuid.v4();

  bool _initializedDefaults = false;
  bool _isPreflighting = false;
  bool _isSubmitting = false;
  String? _errorMessage;
  String? _defaultAccountId;
  List<String> _recentExpenseCategoryIds = const <String>[];
  List<String> _recentIncomeCategoryIds = const <String>[];

  static const String _defaultAccountKey = 'quick_entry_default_account';
  static const String _recentCategoriesKey = 'quick_entry_recent_categories';

  @override
  void initState() {
    super.initState();
    _loadQuickEntryPrefs();
    _clientTxId = _uuid.v4();

    final JournalEntrySummary? editing = widget.editingEntry;
    _txKind = editing == null && widget.initialKind != null
        ? widget.initialKind!
        : _initialTxKind(editing);
    _entryDate =
        editing?.entryDate ?? widget.initialDate ?? DateTime.now();
    _attributedMemberId = editing?.attributedMemberId;
    _selectedProjectId = widget.initialProjectId;
    _selectedProjectTaskId = widget.initialProjectId != null
        ? widget.initialProjectTaskId
        : null;

    _amountController = TextEditingController(
      text: editing != null
          ? _formatEditableAmount(editing.amountPaisa)
          : (widget.initialAmountPaisa != null && widget.initialAmountPaisa! > 0
                ? _formatEditableAmount(widget.initialAmountPaisa!)
                : ''),
    );
    _interestController = TextEditingController();
    _feeController = TextEditingController(
      text: (editing != null &&
              editing.txKind == TxKind.transfer &&
              editing.feePaisa > 0)
          ? _formatEditableAmount(editing.feePaisa)
          : '0',
    );
    if (editing != null &&
        editing.txKind == TxKind.transfer &&
        editing.feeAccountId != null &&
        editing.feeAccountId!.isNotEmpty) {
      _feeExpenseAccountId = editing.feeAccountId;
      _feeCategoryManuallyChosen = true;
    }
    _noteController = TextEditingController(
      text: editing?.description ?? widget.initialNote ?? '',
    );
    _splitController.addListener(_onSplitChanged);
    _amountController.addListener(_onAmountOrInterestChanged);
    _interestController.addListener(_onAmountOrInterestChanged);
    _feeController.addListener(_onAmountOrInterestChanged);
  }

  @override
  void dispose() {
    _amountController.removeListener(_onAmountOrInterestChanged);
    _interestController.removeListener(_onAmountOrInterestChanged);
    _feeController.removeListener(_onAmountOrInterestChanged);
    _splitController.removeListener(_onSplitChanged);
    _splitController.dispose();
    _amountController.dispose();
    _shareController.dispose();
    _interestController.dispose();
    _feeController.dispose();
    _noteController.dispose();
    super.dispose();
  }

  void _onSplitChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  void _onAmountOrInterestChanged() {
    if (mounted && (_splitController.isEnabled || _txKind == TxKind.transfer)) {
      setState(() {});
    }
  }

  bool get _supportsSplitPayment =>
      _txKind == TxKind.expense ||
      _txKind == TxKind.transfer ||
      _txKind == TxKind.loanRepayment;

  int get _parsedTransferFeePaisa {
    if (_txKind != TxKind.transfer) {
      return 0;
    }
    final String raw = _feeController.text.trim();
    if (raw.isEmpty) {
      return 0;
    }
    final int? parsed = PaisaFormatter.parseToPaisa(raw);
    return (parsed != null && parsed > 0) ? parsed : 0;
  }

  int get _currentTotalOutflowPaisa {
    final int amt = PaisaFormatter.parseToPaisa(_amountController.text) ?? 0;
    final int intr = _txKind == TxKind.loanRepayment
        ? (PaisaFormatter.parseToPaisa(_interestController.text) ?? 0)
        : 0;
    final int fee = _parsedTransferFeePaisa;
    return (amt > 0 ? amt : 0) + (intr > 0 ? intr : 0) + fee;
  }

  TxKind _initialTxKind(JournalEntrySummary? editing) {
    if (editing == null) {
      return TxKind.expense;
    }
    switch (editing.txKind) {
      case TxKind.expense:
      case TxKind.income:
      case TxKind.transfer:
      case TxKind.loanBorrow:
      case TxKind.loanRepayment:
        return editing.txKind;
      case TxKind.openingBalance:
      case TxKind.revaluation:
        return TxKind.expense;
    }
  }

  String _formatEditableAmount(int paisa) {
    final int whole = paisa ~/ 100;
    final int rem = paisa % 100;
    if (rem == 0) {
      return whole.toString();
    }
    return '$whole.${rem.toString().padLeft(2, '0')}';
  }

  void _syncDefaultsIfNeeded(FamilyLedgerMetadata metadata, FamilyMember me) {
    if (!_initializedDefaults) {
      _initializedDefaults = true;
      _attributedMemberId ??= me.id;
      _applySelectionDefaults(
        metadata: metadata,
        me: me,
        editing: widget.editingEntry,
      );
      return;
    }

    _ensureSelectionsValid(metadata: metadata, me: me);
  }

  /// [id] when it is offered in [list] and nothing is being edited.
  static String? _initialId(
    List<FamilyAccount> list,
    String? id,
    JournalEntrySummary? editing,
  ) => editing == null && list.any((FamilyAccount a) => a.id == id) ? id : null;

  void _applySelectionDefaults({
    required FamilyLedgerMetadata metadata,
    required FamilyMember me,
    JournalEntrySummary? editing,
  }) {
    final List<FamilyAccount> all = metadata.accounts;
    final List<FamilyAccount> allowedSources = filterAllowedSourceAccounts(
      all,
      me,
    );
    final List<FamilyAccount> expenseCats = _activeCategories(
      all,
      AccountType.expense,
    );
    final List<FamilyAccount> incomeCats = _activeCategories(
      all,
      AccountType.income,
    );
    final List<FamilyAccount> liquidSources = allowedSources
        .where((FamilyAccount a) => a.isLiquid)
        .toList();
    final List<FamilyAccount> loanAccounts = allowedSources
        .where(
          (FamilyAccount a) =>
              a.accountType == AccountType.liability &&
              a.subtype == AccountSubtype.loan,
        )
        .toList();

    _interestExpenseAccountId ??= _pickInterestCategory(expenseCats)?.id;

    switch (_txKind) {
      case TxKind.expense:
        final List<FamilyAccount> expenseSources = allowedSources
            .where(
              (FamilyAccount a) =>
                  a.isLiquid ||
                  (a.accountType == AccountType.liability &&
                      a.subtype == AccountSubtype.creditCard),
            )
            .toList();
        _fromAccountId =
            _findByName(expenseSources, editing?.secondaryAccountName)?.id ??
            _initialId(expenseSources, widget.initialAccountId, editing) ??
            _pickDefaultLiquidAccount(expenseSources, me)?.id;
        // A category is never guessed: the user picks it (most-used ones are
        // the first tiles). Only an edited entry keeps its own.
        _toAccountId =
            _findByName(expenseCats, editing?.primaryAccountName)?.id ??
            _initialId(expenseCats, widget.initialCategoryId, editing);

      case TxKind.income:
        _fromAccountId =
            _findByName(incomeCats, editing?.primaryAccountName)?.id ??
            _initialId(incomeCats, widget.initialCategoryId, editing);
        _toAccountId =
            _findByName(liquidSources, editing?.secondaryAccountName)?.id ??
            _initialId(liquidSources, widget.initialAccountId, editing) ??
            _pickDefaultLiquidAccount(liquidSources, me)?.id;

      case TxKind.transfer:
        final List<FamilyAccount> transferSources = allowedSources
            .where((FamilyAccount a) => a.accountType == AccountType.asset)
            .toList();
        _fromAccountId =
            _findByName(transferSources, editing?.primaryAccountName)?.id ??
            _pickDefaultLiquidAccount(transferSources, me)?.id;
        final List<FamilyAccount> dests = _transferDestinations(
          all: all,
          me: me,
          fromAccountId: _fromAccountId,
        );
        _toAccountId =
            _findByName(dests, editing?.secondaryAccountName)?.id ??
            dests.firstOrNull?.id;
        if (!_feeCategoryManuallyChosen) {
          final FamilyAccount? srcAcc = transferSources
              .where((FamilyAccount a) => a.id == _fromAccountId)
              .firstOrNull;
          _feeExpenseAccountId =
              _pickDefaultTransferFeeCategory(expenseCats, srcAcc)?.id;
        }

      case TxKind.loanBorrow:
        _fromAccountId =
            loanAccounts
                .where(
                  (FamilyAccount a) =>
                      editing == null && a.id == widget.initialLoanAccountId,
                )
                .firstOrNull
                ?.id ??
            _findByName(loanAccounts, editing?.primaryAccountName)?.id ??
            loanAccounts.firstOrNull?.id;
        _toAccountId =
            _findByName(liquidSources, editing?.secondaryAccountName)?.id ??
            _pickDefaultLiquidAccount(liquidSources, me)?.id;

      case TxKind.loanRepayment:
        _fromAccountId =
            _findByName(liquidSources, editing?.secondaryAccountName)?.id ??
            _pickDefaultLiquidAccount(liquidSources, me)?.id;
        _toAccountId =
            loanAccounts
                .where(
                  (FamilyAccount a) =>
                      editing == null && a.id == widget.initialLoanAccountId,
                )
                .firstOrNull
                ?.id ??
            _findByName(loanAccounts, editing?.primaryAccountName)?.id ??
            loanAccounts.firstOrNull?.id;
        _interestExpenseAccountId ??= _pickInterestCategory(expenseCats)?.id;

      case TxKind.openingBalance:
      case TxKind.revaluation:
        break;
    }

    if (editing != null &&
        editing.fundingSplits.length > 1 &&
        _supportsSplitPayment) {
      _splitController.prefill(editing.fundingSplits);
      _fromAccountId = editing.fundingSplits.first.accountId;
    }
  }

  void _ensureSelectionsValid({
    required FamilyLedgerMetadata metadata,
    required FamilyMember me,
  }) {
    final List<FamilyAccount> fromList = _fromCandidates(metadata.accounts, me);
    if (_splitController.isEnabled && _supportsSplitPayment) {
      _splitController.syncAvailableAccounts(fromList);
    }
    if (!fromList.any((FamilyAccount a) => a.id == _fromAccountId)) {
      // Income's "from" is the category: leave it for the user.
      _fromAccountId = (_txKind == TxKind.income)
          ? null
          : (_pickDefaultLiquidAccount(fromList, me)?.id ??
                fromList.firstOrNull?.id);
    }

    final List<FamilyAccount> toList = _toCandidates(
      metadata.accounts,
      me,
      fromAccountId: _fromAccountId,
      excludedSourceIds: _splitController.isEnabled && _txKind == TxKind.transfer
          ? _splitController.selectedAccountIds
          : null,
    );
    if (!toList.any((FamilyAccount a) => a.id == _toAccountId)) {
      _toAccountId = (_txKind == TxKind.income || _txKind == TxKind.loanBorrow)
          ? (_pickDefaultLiquidAccount(toList, me)?.id ??
                toList.firstOrNull?.id)
          // Expense's "to" is the category: leave it for the user.
          : (_txKind == TxKind.expense ? null : toList.firstOrNull?.id);
    }

    final List<FamilyAccount> expenseCats = _activeCategories(
      metadata.accounts,
      AccountType.expense,
    );
    if (!expenseCats.any(
      (FamilyAccount a) => a.id == _interestExpenseAccountId,
    )) {
      _interestExpenseAccountId = _pickInterestCategory(expenseCats)?.id;
    }
    if (_txKind == TxKind.transfer &&
        !expenseCats.any((FamilyAccount a) => a.id == _feeExpenseAccountId)) {
      final FamilyAccount? srcAcc = metadata.accounts
          .where((FamilyAccount a) => a.id == _fromAccountId)
          .firstOrNull;
      _feeExpenseAccountId =
          _pickDefaultTransferFeeCategory(expenseCats, srcAcc)?.id;
    }
  }

  FamilyAccount? _pickDefaultTransferFeeCategory(
    List<FamilyAccount> expenseCats,
    FamilyAccount? sourceAccount,
  ) {
    final List<String> keywords =
        sourceAccount?.subtype == AccountSubtype.mfs
            ? const <String>[
                'মোবাইল ব্যাংকিং',
                'ক্যাশ-আউট',
                'mfs',
                'cash-out',
                'cash out',
              ]
            : const <String>[
                'ব্যাংক অ্যাকাউন্ট',
                'ব্যাংক চার্জ',
                'bank account',
                'bank charge',
                'card charge',
              ];
    for (final String needle in keywords) {
      for (final FamilyAccount cat in expenseCats) {
        if (cat.name.toLowerCase().contains(needle)) {
          return cat;
        }
      }
    }
    return _pickInterestCategory(expenseCats);
  }

  List<FamilyAccount> _activeCategories(
    List<FamilyAccount> all,
    AccountType type,
  ) {
    return all
        .where(
          (FamilyAccount a) =>
              !a.isArchived &&
              !a.isSystem &&
              a.accountType == type &&
              a.subtype == AccountSubtype.category,
        )
        .toList();
  }

  FamilyAccount? _pickInterestCategory(List<FamilyAccount> expenseCats) {
    for (final FamilyAccount cat in expenseCats) {
      final String lower = cat.name.toLowerCase();
      if (cat.name.contains('সুদ') || lower.contains('interest')) {
        return cat;
      }
    }
    return expenseCats.firstOrNull;
  }

  void _loadQuickEntryPrefs() {
    final LocalCacheService cache = ref.read(localCacheServiceProvider);
    _defaultAccountId = cache.readJson(_defaultAccountKey)?['id'] as String?;
    final Map<String, dynamic>? recents = cache.readJson(_recentCategoriesKey);
    List<String> ids(String key) =>
        ((recents?[key] as List<dynamic>?) ?? const <dynamic>[])
            .whereType<String>()
            .toList();
    _recentExpenseCategoryIds = ids('expense');
    _recentIncomeCategoryIds = ids('income');
  }

  void _setDefaultAccount(String id) {
    setState(() => _defaultAccountId = id);
    unawaited(
      ref
          .read(localCacheServiceProvider)
          .saveJson(_defaultAccountKey, <String, dynamic>{'id': id}),
    );
  }

  /// Remembers the category just used so it is first in the quick tiles next
  /// time (newest first, at most 7).
  void _rememberRecentCategory() {
    final bool isExpense = _txKind == TxKind.expense;
    final bool isIncome = _txKind == TxKind.income;
    if (!isExpense && !isIncome) {
      return;
    }
    final String? id = isExpense ? _toAccountId : _fromAccountId;
    if (id == null) {
      return;
    }
    final List<String> updated = <String>[
      id,
      ...(isExpense ? _recentExpenseCategoryIds : _recentIncomeCategoryIds)
          .where((String x) => x != id),
    ].take(7).toList();
    if (isExpense) {
      _recentExpenseCategoryIds = updated;
    } else {
      _recentIncomeCategoryIds = updated;
    }
    unawaited(
      ref.read(localCacheServiceProvider).saveJson(
        _recentCategoriesKey,
        <String, dynamic>{
          'expense': _recentExpenseCategoryIds,
          'income': _recentIncomeCategoryIds,
        },
      ),
    );
  }

  FamilyAccount? _pickDefaultLiquidAccount(
    List<FamilyAccount> candidates,
    FamilyMember me,
  ) {
    for (final FamilyAccount a in candidates) {
      if (a.id == _defaultAccountId) {
        return a;
      }
    }
    for (final FamilyAccount a in candidates) {
      if (a.subtype == AccountSubtype.cash && a.ownerMemberId == me.id) {
        return a;
      }
    }
    for (final FamilyAccount a in candidates) {
      if (a.ownerMemberId == me.id && a.isLiquid) {
        return a;
      }
    }
    for (final FamilyAccount a in candidates) {
      if (a.subtype == AccountSubtype.cash) {
        return a;
      }
    }
    return candidates.firstOrNull;
  }

  FamilyAccount? _findByName(List<FamilyAccount> accounts, String? name) {
    if (name == null || name.trim().isEmpty) {
      return null;
    }
    final String target = name.trim();
    for (final FamilyAccount a in accounts) {
      if (a.name.trim() == target) {
        return a;
      }
    }
    return null;
  }

  List<FamilyAccount> _transferDestinations({
    required List<FamilyAccount> all,
    required FamilyMember me,
    required String? fromAccountId,
    Set<String>? excludedSourceIds,
  }) {
    final List<FamilyAccount> base = filterAllowedTransferDestinations(
      all,
      me,
      excludeAccountId: excludedSourceIds == null ? fromAccountId : null,
    ).where((FamilyAccount a) {
      if (excludedSourceIds != null && excludedSourceIds.contains(a.id)) {
        return false;
      }
      return true;
    }).toList();

    if (excludedSourceIds != null && excludedSourceIds.isNotEmpty) {
      final bool anyNonLiquid = excludedSourceIds.any((String id) {
        final FamilyAccount? acc =
            all.where((FamilyAccount a) => a.id == id).firstOrNull;
        return acc != null && !acc.isLiquid;
      });
      if (anyNonLiquid) {
        return base.where((FamilyAccount a) => a.isLiquid).toList();
      }
      return base;
    }

    final FamilyAccount? fromAccount = all
        .where((FamilyAccount a) => a.id == fromAccountId)
        .firstOrNull;
    if (fromAccount != null && !fromAccount.isLiquid) {
      return base.where((FamilyAccount a) => a.isLiquid).toList();
    }
    return base;
  }

  List<FamilyAccount> _fromCandidates(
    List<FamilyAccount> all,
    FamilyMember me,
  ) {
    final List<FamilyAccount> allowed = filterAllowedSourceAccounts(all, me);
    switch (_txKind) {
      case TxKind.expense:
        return allowed
            .where(
              (FamilyAccount a) =>
                  a.isLiquid ||
                  (a.accountType == AccountType.liability &&
                      a.subtype == AccountSubtype.creditCard),
            )
            .toList();
      case TxKind.income:
        return _activeCategories(all, AccountType.income);
      case TxKind.transfer:
        return allowed
            .where((FamilyAccount a) => a.accountType == AccountType.asset)
            .toList();
      case TxKind.loanBorrow:
        return allowed
            .where(
              (FamilyAccount a) =>
                  a.accountType == AccountType.liability &&
                  a.subtype == AccountSubtype.loan,
            )
            .toList();
      case TxKind.loanRepayment:
        return allowed.where((FamilyAccount a) => a.isLiquid).toList();
      case TxKind.openingBalance:
      case TxKind.revaluation:
        return const <FamilyAccount>[];
    }
  }

  List<FamilyAccount> _toCandidates(
    List<FamilyAccount> all,
    FamilyMember me, {
    required String? fromAccountId,
    Set<String>? excludedSourceIds,
  }) {
    final List<FamilyAccount> allowed = filterAllowedSourceAccounts(all, me);
    switch (_txKind) {
      case TxKind.expense:
        return _activeCategories(all, AccountType.expense);
      case TxKind.income:
      case TxKind.loanBorrow:
        return allowed.where((FamilyAccount a) => a.isLiquid).toList();
      case TxKind.transfer:
        return _transferDestinations(
          all: all,
          me: me,
          fromAccountId: fromAccountId,
          excludedSourceIds: excludedSourceIds,
        );
      case TxKind.loanRepayment:
        return allowed
            .where(
              (FamilyAccount a) =>
                  a.accountType == AccountType.liability &&
                  a.subtype == AccountSubtype.loan,
            )
            .toList();
      case TxKind.openingBalance:
      case TxKind.revaluation:
        return const <FamilyAccount>[];
    }
  }

  void _selectTxKind(
    TxKind nextKind,
    FamilyLedgerMetadata metadata,
    FamilyMember me,
  ) {
    if (_txKind == nextKind) {
      return;
    }
    setState(() {
      _txKind = nextKind;
      _errorMessage = null;
      _fromAccountId = null;
      _toAccountId = null;
      _feeController.text = '0';
      _feeCategoryManuallyChosen = false;
      _feeExpenseAccountId = null;
      _splitController.disable();
      _sharePerson = null;
      _shareController.clear();
      _applySelectionDefaults(metadata: metadata, me: me);
    });
  }

  Future<void> _openAiVoiceAssistant(
    AiInputMode mode,
    FamilyLedgerMetadata metadata,
    ActiveFamilyContext membership,
  ) async {
    final AiVoiceSheetOutcome? outcome = await showAiVoiceOrbSheet(
      context,
      metadata: metadata,
      membership: membership,
      initialMode: mode,
    );
    if (!mounted || outcome == null) return;
    if (outcome.savedCount > 0) {
      Navigator.of(context).pop(true);
      return;
    }
    final AiParsedEntryItem? editItem = outcome.editEntry;
    if (editItem != null) {
      _applyAiParsedEntry(editItem, metadata, membership.member);
    }
  }

  void _applyAiParsedEntry(
    AiParsedEntryItem item,
    FamilyLedgerMetadata metadata,
    FamilyMember me,
  ) {
    setState(() {
      if (item.txKind != _txKind) {
        _txKind = item.txKind;
        _fromAccountId = null;
        _toAccountId = null;
        _feeController.text = '0';
        _feeCategoryManuallyChosen = false;
        _feeExpenseAccountId = null;
        _splitController.disable();
      }
      _errorMessage = null;

      if (item.amountPaisa > 0) {
        _amountController.text = _formatEditableAmount(item.amountPaisa);
      }
      if (_txKind == TxKind.transfer && item.feePaisa > 0) {
        _feeController.text = _formatEditableAmount(item.feePaisa);
      }

      if (_txKind == TxKind.expense) {
        if (item.fromAccountId != null) {
          _fromAccountId = item.fromAccountId;
        }
        _toAccountId = item.categoryId;
      } else if (_txKind == TxKind.income) {
        _fromAccountId = item.categoryId;
        if (item.toAccountId != null) {
          _toAccountId = item.toAccountId;
        }
      } else if (_txKind == TxKind.transfer) {
        if (item.fromAccountId != null) {
          _fromAccountId = item.fromAccountId;
        }
        if (item.toAccountId != null && item.toAccountId != _fromAccountId) {
          _toAccountId = item.toAccountId;
        }
      }

      _entryDate = item.entryDate;
      if (item.attributedMemberId != null) {
        _attributedMemberId = item.attributedMemberId;
      }
      if (item.note.isNotEmpty) {
        _noteController.text = item.note;
      }

      if (item.isSplit && _supportsSplitPayment) {
        final Map<String, FamilyAccount> byId = <String, FamilyAccount>{
          for (final FamilyAccount a in metadata.accounts) a.id: a,
        };
        _splitController.prefill(
          item.fundingSplits
              .map(
                (FundingSplitInput s) => FundingSplitDetail(
                  accountId: s.accountId,
                  accountName: byId[s.accountId]?.name ?? '',
                  amountPaisa: s.amountPaisa,
                ),
              )
              .toList(),
        );
      } else {
        _splitController.disable();
      }

      _applySelectionDefaults(metadata: metadata, me: me);
    });
  }

  void _applyQuickAmount(int taka, AppLocale locale) {
    setState(() {
      _amountController.text = PaisaFormatter.toLocalizedDigits(
        taka.toString(),
        locale,
      );
      _errorMessage = null;
    });
  }

  Future<void> _pickDate(
    AppStrings strings,
    DateTime? maxLockedMonthEnd,
  ) async {
    final DateTime now = DateTime.now();
    final DateTime firstDate = maxLockedMonthEnd != null
        ? DateTime(
            maxLockedMonthEnd.year,
            maxLockedMonthEnd.month,
            maxLockedMonthEnd.day + 1,
          )
        : DateTime(2020, 1, 1);
    final DateTime effectiveFirst = firstDate.isAfter(now) ? now : firstDate;
    final DateTime initial = _entryDate.isBefore(effectiveFirst)
        ? effectiveFirst
        : _entryDate;

    final DateTime? picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: effectiveFirst,
      lastDate: DateTime(now.year + 2, 12, 31),
      helpText: strings.dateLabel,
    );
    if (picked != null && mounted) {
      setState(() {
        _entryDate = picked;
        _errorMessage = null;
      });
    }
  }

  Future<bool> _showWarningDialog({
    required String title,
    required String body,
    required AppStrings strings,
    required Key cancelKey,
    required Key proceedKey,
  }) async {
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) {
        return AlertDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(22),
          ),
          title: Text(title),
          content: Text(body),
          actions: <Widget>[
            TextButton(
              key: cancelKey,
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: Text(strings.cancel),
            ),
            FilledButton(
              key: proceedKey,
              style: FilledButton.styleFrom(minimumSize: const Size(96, 42)),
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: Text(strings.confirm),
            ),
          ],
        );
      },
    );
    return confirmed ?? false;
  }

  Future<bool> _showOverBudgetDialog({
    required String categoryName,
    required int budgetPaisa,
    required int currentSpentPaisa,
    required int projectedSpentPaisa,
    required String currencySymbol,
    required AppLocale locale,
    required AppStrings strings,
  }) async {
    String fmt(int paisa) =>
        PaisaFormatter.format(paisa, symbol: currencySymbol, locale: locale);

    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) {
        return AlertDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(22),
          ),
          title: Row(
            children: <Widget>[
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: AppColors.warningSoft,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(
                  Icons.warning_amber_rounded,
                  color: AppColors.warningBright,
                  size: 20,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  strings.isBengali ? 'বাজেট সতর্কতা' : 'Budget Warning',
                ),
              ),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Text(
                strings.isBengali
                    ? '$categoryName ক্যাটাগরির মাসিক বাজেট অতিক্রম করছে। তবুও সেভ করবেন?'
                    : 'This expense exceeds the monthly budget for $categoryName. Save anyway?',
                style: Theme.of(dialogContext).textTheme.bodyMedium
                    ?.copyWith(color: AppColors.textPrimary),
              ),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.surfaceMuted,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: AppColors.borderSubtle),
                ),
                child: Column(
                  children: <Widget>[
                    _BudgetWarningRow(
                      label: strings.isBengali
                          ? 'মাসিক বাজেট'
                          : 'Monthly Budget',
                      value: fmt(budgetPaisa),
                    ),
                    const SizedBox(height: 6),
                    _BudgetWarningRow(
                      label: strings.isBengali
                          ? 'বর্তমান খরচ'
                          : 'Current Spend',
                      value: fmt(currentSpentPaisa),
                    ),
                    const Divider(height: 14),
                    _BudgetWarningRow(
                      label: strings.isBengali
                          ? 'নতুন মোট খরচ'
                          : 'New Total Spend',
                      value: fmt(projectedSpentPaisa),
                      valueColor: AppColors.expenseRed,
                    ),
                  ],
                ),
              ),
            ],
          ),
          actions: <Widget>[
            TextButton(
              key: const Key('over_budget_cancel_button'),
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: Text(strings.cancel),
            ),
            FilledButton(
              key: const Key('over_budget_proceed_button'),
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.warningFill,
                minimumSize: const Size(96, 42),
              ),
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: Text(strings.isBengali ? 'চালিয়ে যান' : 'Proceed'),
            ),
          ],
        );
      },
    );
    return confirmed ?? false;
  }

  String _yearMonthOf(DateTime date) =>
      '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}';

  Future<MonthlyBudgetsOverview?> _fetchMonthlyBudgetsSafely(
    String targetYearMonth,
  ) async {
    final AsyncValue<MonthlyBudgetsOverview> current = ref.read(
      monthlyBudgetsProvider(targetYearMonth),
    );
    if (current.hasValue && !current.isLoading) {
      return current.value;
    }
    try {
      return await ref.read(monthlyBudgetsProvider(targetYearMonth).future);
    } catch (_) {
      return current.value;
    }
  }

  int _alreadyCountedBudgetPaisa({
    required JournalEntrySummary? editing,
    required String targetYearMonth,
    required String categoryName,
  }) {
    if (editing == null || editing.txKind != TxKind.expense) {
      return 0;
    }
    if (_yearMonthOf(editing.entryDate) != targetYearMonth) {
      return 0;
    }
    if (editing.primaryAccountName.trim() != categoryName.trim()) {
      return 0;
    }
    return editing.amountPaisa;
  }

  Future<void> _submit({
    required ActiveFamilyContext membership,
    required FamilyLedgerMetadata metadata,
    required AppStrings strings,
  }) async {
    if (_isPreflighting || _isSubmitting) {
      return;
    }

    final int? amountPaisa = PaisaFormatter.parseToPaisa(
      _amountController.text,
    );
    if (amountPaisa == null || amountPaisa <= 0) {
      setState(() {
        _errorMessage = strings.isBengali
            ? 'অনুগ্রহ করে সঠিক পরিমাণ লিখুন'
            : 'Please enter a valid positive amount';
      });
      return;
    }

    final DueContact? sharePerson = _sharesBill ? _sharePerson : null;
    final int sharePaisa = sharePerson == null
        ? 0
        : (PaisaFormatter.parseToPaisa(_shareController.text) ?? 0);
    if (sharePerson != null &&
        (sharePaisa <= 0 || sharePaisa >= amountPaisa)) {
      setState(() {
        _errorMessage = strings.isBengali
            ? '${sharePerson.name}-এর অংশ শূন্যের বেশি আর বিলের চেয়ে কম হতে হবে'
            : "${sharePerson.name}'s part must be more than zero and less than the bill";
      });
      return;
    }
    if (sharePerson != null && _splitController.isEnabled) {
      setState(() {
        _errorMessage = strings.isBengali
            ? 'বিল ভাগ করলে টাকা একটাই অ্যাকাউন্ট থেকে দিতে হবে'
            : 'A shared bill must be paid from one account';
      });
      return;
    }

    int interestPaisa = 0;
    if (_txKind == TxKind.loanRepayment &&
        _interestController.text.trim().isNotEmpty) {
      final int? parsedInterest = PaisaFormatter.parseToPaisa(
        _interestController.text,
      );
      if (parsedInterest == null || parsedInterest < 0) {
        setState(() {
          _errorMessage = strings.isBengali
              ? 'সুদের পরিমাণ সঠিক নয়'
              : 'Please enter a valid interest amount';
        });
        return;
      }
      interestPaisa = parsedInterest;
    }

    int feePaisa = 0;
    if (_txKind == TxKind.transfer && _feeController.text.trim().isNotEmpty) {
      final int? parsedFee = PaisaFormatter.parseToPaisa(_feeController.text);
      if (parsedFee == null || parsedFee < 0) {
        setState(() {
          _errorMessage = strings.isBengali
              ? 'ট্রান্সফার ফি-এর পরিমাণ সঠিক নয়'
              : 'Please enter a valid transfer fee amount';
        });
        return;
      }
      feePaisa = parsedFee;
    }

    final int totalOutflowPaisa = amountPaisa +
        (_txKind == TxKind.loanRepayment ? interestPaisa : 0) +
        (_txKind == TxKind.transfer ? feePaisa : 0);
    final bool useSplit = _supportsSplitPayment && _splitController.isEnabled;

    List<FundingSplitInput>? splitInputs;
    FamilyAccount? fromAccount;
    final FamilyAccount? toAccount = metadata.accounts
        .where((FamilyAccount a) => a.id == _toAccountId)
        .firstOrNull;

    if (useSplit) {
      final ({List<FundingSplitInput>? splits, String? error}) splitResult =
          _splitController.validate(
        totalPaisa: totalOutflowPaisa,
        strings: strings,
        forbiddenAccountId: _txKind == TxKind.transfer ? _toAccountId : null,
      );
      if (splitResult.error != null || splitResult.splits == null) {
        setState(() => _errorMessage = splitResult.error);
        return;
      }
      splitInputs = splitResult.splits;
      fromAccount = metadata.accounts
          .where((FamilyAccount a) => a.id == splitInputs!.first.accountId)
          .firstOrNull;
    } else {
      fromAccount = metadata.accounts
          .where((FamilyAccount a) => a.id == _fromAccountId)
          .firstOrNull;
    }

    if ((_txKind == TxKind.expense && toAccount == null) ||
        (_txKind == TxKind.income && fromAccount == null)) {
      setState(() {
        _errorMessage = strings.isBengali
            ? 'ক্যাটাগরি বেছে নিন'
            : 'Please choose a category';
      });
      return;
    }

    if (fromAccount == null ||
        toAccount == null ||
        (!useSplit && fromAccount.id == toAccount.id)) {
      setState(() {
        _errorMessage = strings.isBengali
            ? 'অনুগ্রহ করে সঠিক অ্যাকাউন্ট ও ক্যাটাগরি নির্বাচন করুন'
            : 'Please select valid source and destination accounts';
      });
      return;
    }

    if (_txKind == TxKind.loanRepayment &&
        interestPaisa > 0 &&
        _interestExpenseAccountId == null) {
      setState(() {
        _errorMessage = strings.isBengali
            ? 'সুদের খরচের ক্যাটাগরি নির্বাচন করুন'
            : 'Please select an interest expense category';
      });
      return;
    }

    if (_txKind == TxKind.transfer &&
        feePaisa > 0 &&
        _feeExpenseAccountId == null) {
      setState(() {
        _errorMessage = strings.isBengali
            ? 'ট্রান্সফার ফি-এর খরচ ক্যাটাগরি নির্বাচন করুন'
            : 'Please select a transfer fee expense category';
      });
      return;
    }

    if (metadata.maxLockedMonthEnd != null) {
      final DateTime entryDay = DateTime(
        _entryDate.year,
        _entryDate.month,
        _entryDate.day,
      );
      final DateTime lockDay = DateTime(
        metadata.maxLockedMonthEnd!.year,
        metadata.maxLockedMonthEnd!.month,
        metadata.maxLockedMonthEnd!.day,
      );
      if (!entryDay.isAfter(lockDay)) {
        setState(() {
          _errorMessage = strings.isBengali
              ? 'নির্বাচিত তারিখটি লক করা মাসের মধ্যে পড়েছে'
              : 'The selected date falls inside a locked month';
        });
        return;
      }
    }

    // Soft Warning 1: Negative balance check for asset outflows.
    final bool checksNegative =
        _txKind == TxKind.expense ||
        _txKind == TxKind.transfer ||
        _txKind == TxKind.loanRepayment;
    bool hasNegativeWarning = false;
    if (checksNegative) {
      if (useSplit && splitInputs != null) {
        for (final FundingSplitInput split in splitInputs) {
          final FamilyAccount? splitAcc = metadata.accounts
              .where((FamilyAccount a) => a.id == split.accountId)
              .firstOrNull;
          if (splitAcc != null &&
              willCauseNegativeBalance(splitAcc, split.amountPaisa)) {
            hasNegativeWarning = true;
            break;
          }
        }
      } else {
        hasNegativeWarning =
            willCauseNegativeBalance(fromAccount, totalOutflowPaisa);
      }
    }
    if (hasNegativeWarning) {
      final bool proceed = await _showWarningDialog(
        title: strings.negativeBalanceWarningTitle,
        body: strings.negativeBalanceWarningBody,
        strings: strings,
        cancelKey: const Key('warning_cancel_button'),
        proceedKey: const Key('warning_proceed_button'),
      );
      if (!proceed || !mounted) {
        return;
      }
    }

    // Soft Warning 2: Duplicate detection against unfiltered entries for target month.
    // Also safely load monthly budgets for soft over-budget check on expenses.
    setState(() {
      _isPreflighting = true;
      _errorMessage = null;
    });
    final String targetYearMonth = _yearMonthOf(_entryDate);
    final List<JournalEntrySummary> recentEntries =
        await _fetchRecentEntriesForDuplicateCheck(
          familyId: membership.family.id,
          entryDate: _entryDate,
        );
    final MonthlyBudgetsOverview? budgets = _txKind == TxKind.expense
        ? await _fetchMonthlyBudgetsSafely(targetYearMonth)
        : null;
    if (!mounted) {
      return;
    }
    setState(() => _isPreflighting = false);

    final String categoryOrToName = _categoryOrToNameForDuplicate(
      fromAccount: fromAccount,
      toAccount: toAccount,
    );
    if (detectSoftDuplicate(
      recentEntries,
      amountPaisa: amountPaisa,
      categoryOrToName: categoryOrToName,
      entryDate: _entryDate,
      memberId: membership.member.id,
      excludeEntryId: widget.editingEntry?.id,
    )) {
      final bool proceed = await _showWarningDialog(
        title: strings.softDuplicateWarningTitle,
        body: strings.softDuplicateWarningBody,
        strings: strings,
        cancelKey: const Key('duplicate_cancel_button'),
        proceedKey: const Key('duplicate_proceed_button'),
      );
      if (!proceed || !mounted) {
        return;
      }
    }

    // Soft Warning 3: Monthly category budget check for expenses.
    if (_txKind == TxKind.expense && budgets != null) {
      final MonthlyBudgetCategory? catBudget = budgets.categories
          .where((MonthlyBudgetCategory c) => c.accountId == toAccount.id)
          .firstOrNull;
      if (catBudget != null && catBudget.budgetPaisa > 0) {
        final int alreadyCounted = _alreadyCountedBudgetPaisa(
          editing: widget.editingEntry,
          targetYearMonth: targetYearMonth,
          categoryName: toAccount.name,
        );
        final int effectiveCurrentSpent =
            (catBudget.spentPaisa - alreadyCounted) < 0
            ? 0
            : (catBudget.spentPaisa - alreadyCounted);
        final int projectedSpentPaisa = effectiveCurrentSpent + amountPaisa - sharePaisa;
        if (projectedSpentPaisa > catBudget.budgetPaisa) {
          final bool proceed = await _showOverBudgetDialog(
            categoryName: toAccount.name,
            budgetPaisa: catBudget.budgetPaisa,
            currentSpentPaisa: catBudget.spentPaisa,
            projectedSpentPaisa: projectedSpentPaisa,
            currencySymbol: membership.family.currencySymbol,
            locale: strings.locale,
            strings: strings,
          );
          if (!proceed || !mounted) {
            return;
          }
        }
      }
    }

    setState(() {
      _isSubmitting = true;
      _errorMessage = null;
    });

    final PostTransactionRequest request = PostTransactionRequest(
      familyId: membership.family.id,
      clientTxId: _clientTxId,
      entryDate: _entryDate,
      txKind: _txKind,
      amountPaisa: amountPaisa,
      fromAccountId: fromAccount.id,
      toAccountId: toAccount.id,
      description: _noteController.text.trim(),
      interestPaisa: _txKind == TxKind.loanRepayment ? interestPaisa : 0,
      interestExpenseAccountId:
          (_txKind == TxKind.loanRepayment && interestPaisa > 0)
          ? _interestExpenseAccountId
          : null,
      attributedMemberId: membership.member.isHead
          ? (_attributedMemberId ?? membership.member.id)
          : membership.member.id,
      fundingSplits: splitInputs,
      feePaisa: _txKind == TxKind.transfer ? feePaisa : 0,
      feeExpenseAccountId:
          (_txKind == TxKind.transfer && feePaisa > 0)
              ? _feeExpenseAccountId
              : null,
    );

    try {
      final TransactionsRepository repository = ref.read(
        transactionsRepositoryProvider,
      );
      final String entryId;
      if (widget.editingEntry != null) {
        entryId = await repository.voidOrReplaceTransaction(
          entryId: widget.editingEntry!.id,
          newClientTxId: _clientTxId,
          replacement: request,
        );
      } else if (sharePerson != null) {
        entryId = await ref
            .read(duesRepositoryProvider)
            .recordSplitBill(
              familyId: request.familyId,
              clientTxId: _clientTxId,
              dueClientTxId: _shareTxId,
              contactId: sharePerson.id,
              accountId: request.fromAccountId,
              categoryId: request.toAccountId,
              totalPaisa: amountPaisa,
              lentPaisa: sharePaisa,
              date: _entryDate,
              description: request.description,
              attributedMemberId: request.attributedMemberId,
            );
        ref.invalidate(duesProvider);
        ref.invalidate(dueHistoryProvider);
      } else {
        // On a dead connection keep it on the phone instead of waiting on. The
        // same client id is used later, so it can never be saved twice.
        entryId = await repository
            .postTransaction(request)
            .timeout(const Duration(seconds: 20));
      }

      if (_txKind == TxKind.expense && _selectedProjectId != null) {
        await ref
            .read(planningRepositoryProvider)
            .tagEntryProject(
              entryId: entryId,
              projectId: _selectedProjectId,
              projectTaskId: _selectedProjectTaskId,
            );
      }

      ref.invalidate(dashboardSummaryProvider);
      ref.invalidate(transactionsListProvider);
      ref.invalidate(frequentCategoriesProvider(TxKind.expense));
      ref.invalidate(frequentCategoriesProvider(TxKind.income));
      ref.invalidate(familyLedgerMetadataProvider);
      ref.invalidate(monthlyReportProvider);
      ref.invalidate(periodReportProvider);
      ref.invalidate(monthlyBudgetsProvider);
      ref.invalidate(projectsOverviewProvider);

      _rememberRecentCategory();

      if (mounted) {
        Navigator.of(context).pop(true);
      }
    } catch (error) {
      // No connection: keep the new entry on the phone and post it later.
      if (sharePerson != null && isOfflineError(error)) {
        if (mounted) {
          setState(() {
            _isSubmitting = false;
            _errorMessage = strings.isBengali
                ? 'ভাগ করা বিল সেভ করতে ইন্টারনেট লাগবে। নেট এলে আবার সেভ চাপুন।'
                : 'A shared bill needs internet to save. Try again when you are online.';
          });
        }
        return;
      }
      if (widget.editingEntry == null && isOfflineError(error)) {
        await ref.read(offlineQueueProvider.notifier).enqueue(
          request,
          title: _txKind == TxKind.income ? fromAccount.name : toAccount.name,
        );
        _rememberRecentCategory();
        if (!mounted) {
          return;
        }
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              strings.isBengali
                  ? 'ইন্টারনেট নেই — এন্ট্রি ফোনে রাখা হলো, নেট এলে নিজে থেকে সিঙ্ক হবে'
                  : 'No internet — saved on this phone, it will sync automatically',
            ),
          ),
        );
        Navigator.of(context).pop(true);
        return;
      }
      if (!mounted) {
        return;
      }
      setState(() {
        _isSubmitting = false;
        _errorMessage = _mapError(error, strings);
      });
    }
  }

  Future<List<JournalEntrySummary>> _fetchRecentEntriesForDuplicateCheck({
    required String familyId,
    required DateTime entryDate,
  }) async {
    final Map<String, JournalEntrySummary> byId =
        <String, JournalEntrySummary>{};
    final String targetYearMonth =
        '${entryDate.year.toString().padLeft(4, '0')}-${entryDate.month.toString().padLeft(2, '0')}';

    try {
      final List<JournalEntrySummary> unfiltered = await ref
          .read(transactionsRepositoryProvider)
          .listTransactions(
            familyId,
            TransactionFilter(yearMonth: targetYearMonth),
          );
      for (final JournalEntrySummary entry in unfiltered) {
        byId[entry.id] = entry;
      }
    } catch (_) {
      // Fall back to already-loaded cache/state entries if live lookup fails.
    }

    final List<JournalEntrySummary>? listEntries = ref
        .read(transactionsListProvider)
        .value;
    if (listEntries != null) {
      for (final JournalEntrySummary entry in listEntries) {
        byId[entry.id] = entry;
      }
    }
    final String dashYm = ref.read(selectedYearMonthProvider);
    final DashboardFetchResult? dash = ref
        .read(dashboardSummaryProvider(dashYm))
        .value;
    if (dash != null) {
      for (final JournalEntrySummary entry in dash.summary.recentEntries) {
        byId[entry.id] = entry;
      }
    }
    return byId.values.toList();
  }

  String _categoryOrToNameForDuplicate({
    required FamilyAccount fromAccount,
    required FamilyAccount toAccount,
  }) {
    switch (_txKind) {
      case TxKind.expense:
      case TxKind.transfer:
      case TxKind.loanRepayment:
        return toAccount.name;
      case TxKind.income:
      case TxKind.loanBorrow:
        return fromAccount.name;
      case TxKind.openingBalance:
      case TxKind.revaluation:
        return toAccount.name;
    }
  }

  String _mapError(Object error, AppStrings strings) {
    final String msg = error is PostgrestException
        ? error.message
        : error.toString();
    if (msg.contains('MONTH_LOCKED')) {
      return strings.isBengali
          ? 'এই মাসের হিসাব লক করা আছে, পরিবর্তন করা যাবে না'
          : 'This month is locked and cannot be modified';
    }
    if (msg.contains('EDIT_WINDOW_EXPIRED')) {
      return strings.isBengali
          ? '২৪ ঘণ্টার এডিট সময়সীমা শেষ হয়ে গেছে'
          : 'The 24-hour member edit window has expired';
    }
    if (msg.contains('FORBIDDEN_')) {
      return strings.isBengali
          ? 'এই অ্যাকাউন্ট বা এন্ট্রিতে আপনার অনুমতি নেই'
          : 'You do not have permission for this account or entry';
    }
    if (msg.contains('SPLIT_SUM_MISMATCH')) {
      return strings.isBengali
          ? 'সব অ্যাকাউন্টের যোগফল মোট টাকার সমান হতে হবে'
          : 'Split payment amounts must equal the total amount';
    }
    if (msg.contains('DUPLICATE_SPLIT_ACCOUNT')) {
      return strings.isBengali
          ? 'একই অ্যাকাউন্ট একাধিকবার দেওয়া যাবে না'
          : 'Each account can only appear once in a split payment';
    }
    if (msg.contains('ALREADY_VOIDED')) {
      return strings.isBengali
          ? 'এই এন্ট্রিটি ইতিমধ্যে আপডেট বা বাতিল হয়েছে — তালিকা রিফ্রেশ করে দেখুন'
          : 'This entry was already updated or voided — please refresh the list';
    }
    if (msg.contains('ACCOUNT_ARCHIVED')) {
      return strings.isBengali
          ? 'নির্বাচিত অ্যাকাউন্টটি আর্কাইভ করা হয়েছে'
          : 'Selected account is archived';
    }
    return strings.genericError;
  }

  String _formatDatePill(DateTime date, AppStrings strings, AppLocale locale) {
    final DateTime now = DateTime.now();
    final DateTime today = DateTime(now.year, now.month, now.day);
    final DateTime target = DateTime(date.year, date.month, date.day);
    if (target == today) {
      return strings.today;
    }
    if (target == today.subtract(const Duration(days: 1))) {
      return strings.yesterday;
    }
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

  @override
  Widget build(BuildContext context) {
    final AppLocale locale = ref.watch(appLocaleProvider);
    final AppStrings strings = AppStrings.of(locale);
    final ActiveFamilyContext? membership = ref
        .watch(currentMembershipProvider)
        .value;
    final AsyncValue<FamilyLedgerMetadata> metadataAsync = ref.watch(
      familyLedgerMetadataProvider,
    );

    final double viewInsetsBottom = MediaQuery.viewInsetsOf(context).bottom;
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
          padding: EdgeInsets.only(bottom: viewInsetsBottom),
          child: SafeArea(
            top: false,
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
              child: _buildSheetBody(
                context: context,
                strings: strings,
                locale: locale,
                membership: membership,
                metadataAsync: metadataAsync,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSheetBody({
    required BuildContext context,
    required AppStrings strings,
    required AppLocale locale,
    required ActiveFamilyContext? membership,
    required AsyncValue<FamilyLedgerMetadata> metadataAsync,
  }) {
    if (membership == null) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 28),
        child: Center(child: Text(strings.genericError)),
      );
    }

    if (metadataAsync.isLoading && !metadataAsync.hasValue) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          _SheetDragHandle(),
          const SizedBox(height: 24),
          const CircularProgressIndicator(),
          const SizedBox(height: 12),
          Text(strings.loading),
          const SizedBox(height: 24),
        ],
      );
    }

    if (metadataAsync.hasError && !metadataAsync.hasValue) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          _SheetDragHandle(),
          const SizedBox(height: 20),
          Text(strings.genericError, textAlign: TextAlign.center),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: () => ref.invalidate(familyLedgerMetadataProvider),
            child: Text(strings.retry),
          ),
        ],
      );
    }

    final FamilyLedgerMetadata metadata = metadataAsync.value!;
    final FamilyMember me = membership.member;
    final String symbol = membership.family.currencySymbol;

    final List<CategoryUsageStat> frequentExpense =
        ref.watch(frequentCategoriesProvider(TxKind.expense)).value ??
            const <CategoryUsageStat>[];
    final List<CategoryUsageStat> frequentIncome =
        ref.watch(frequentCategoriesProvider(TxKind.income)).value ??
            const <CategoryUsageStat>[];
    _syncDefaultsIfNeeded(metadata, me);
    final List<FamilyAccount> fromList = _fromCandidates(metadata.accounts, me);
    final List<FamilyAccount> toList = _toCandidates(
      metadata.accounts,
      me,
      fromAccountId: _fromAccountId,
      excludedSourceIds: _splitController.isEnabled && _txKind == TxKind.transfer
          ? _splitController.selectedAccountIds
          : null,
    );
    final List<FamilyAccount> expenseCats = _activeCategories(
      metadata.accounts,
      AccountType.expense,
    );
    final List<FamilyProject> allProjects = _txKind == TxKind.expense
        ? (ref.watch(projectsOverviewProvider).value ?? const <FamilyProject>[])
        : const <FamilyProject>[];
    final List<FamilyProject> selectableProjects = allProjects
        .where((FamilyProject p) => p.isActive || p.id == _selectedProjectId)
        .toList();

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        const _SheetDragHandle(),
        const SizedBox(height: 8),
        Row(
          children: <Widget>[
            Expanded(
              child: Text(
                widget.editingEntry == null
                    ? strings.quickAddLabel
                    : (strings.isBengali ? 'এন্ট্রি এডিট করুন' : 'Edit Entry'),
                style: Theme.of(context).textTheme.titleLarge,
              ),
            ),
            IconButton(
              onPressed: () => Navigator.of(context).pop(),
              icon: const Icon(Icons.close_rounded),
              tooltip: strings.cancel,
            ),
          ],
        ),
        const SizedBox(height: 6),
        _buildPrimaryKindSwitch(strings, metadata, me),
        const SizedBox(height: 6),
        _buildHeadLoanSwitch(strings, metadata, me),
        if (widget.editingEntry == null) ...<Widget>[
          const SizedBox(height: 8),
          Row(
            children: <Widget>[
              Expanded(
                child: Material(
                  color: AppColors.tealSoft,
                  borderRadius: BorderRadius.circular(12),
                  child: InkWell(
                    key: const Key('open_ai_voice_orb_btn'),
                    borderRadius: BorderRadius.circular(12),
                    onTap: () => _openAiVoiceAssistant(
                      AiInputMode.voice,
                      metadata,
                      membership,
                    ),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 9,
                      ),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: AppColors.tealLine),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: <Widget>[
                          Icon(
                            Icons.auto_awesome_rounded,
                            size: 16,
                            color: AppColors.indigoStart,
                          ),
                          const SizedBox(width: 5),
                          Flexible(
                            child: Text(
                              strings.isBengali ? 'AI ভয়েস' : 'AI Voice',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: AppText.small,
                                fontWeight: FontWeight.w800,
                                color: AppColors.indigoStart,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Material(
                  color: AppColors.warningSoft,
                  borderRadius: BorderRadius.circular(12),
                  child: InkWell(
                    key: const Key('open_ai_receipt_orb_btn'),
                    borderRadius: BorderRadius.circular(12),
                    onTap: () => _openAiVoiceAssistant(
                      AiInputMode.receipt,
                      metadata,
                      membership,
                    ),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 9,
                      ),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: AppColors.warningLine),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: <Widget>[
                          Icon(
                            Icons.document_scanner_rounded,
                            size: 16,
                            color: AppColors.warningText,
                          ),
                          const SizedBox(width: 5),
                          Flexible(
                            child: Text(
                              strings.isBengali ? 'রিসিট' : 'Receipt',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: AppText.small,
                                fontWeight: FontWeight.w800,
                                color: AppColors.warningText,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Material(
                  color: AppColors.transferSoft,
                  borderRadius: BorderRadius.circular(12),
                  child: InkWell(
                    key: const Key('open_ai_sms_orb_btn'),
                    borderRadius: BorderRadius.circular(12),
                    onTap: () => _openAiVoiceAssistant(
                      AiInputMode.sms,
                      metadata,
                      membership,
                    ),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 9,
                      ),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: AppColors.transferLine),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: <Widget>[
                          Icon(
                            Icons.content_paste_go_rounded,
                            size: 16,
                            color: AppColors.transferBlue,
                          ),
                          const SizedBox(width: 5),
                          Flexible(
                            child: Text(
                              strings.isBengali ? 'SMS' : 'SMS',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: AppText.small,
                                fontWeight: FontWeight.w800,
                                color: AppColors.transferBlue,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
        const SizedBox(height: 10),
        _buildAmountHeroInput(strings, locale, symbol),
        const SizedBox(height: 8),
        _buildQuickAmountChips(locale, symbol),
        if (_sharesBill) ...<Widget>[
          const SizedBox(height: 8),
          _buildBillShare(strings, symbol),
        ],
        if (_txKind == TxKind.loanRepayment) ...<Widget>[
          const SizedBox(height: 14),
          _buildLoanInterestSection(
            strings: strings,
            locale: locale,
            symbol: symbol,
            expenseCats: expenseCats,
          ),
        ],
        if (_txKind == TxKind.transfer) ...<Widget>[
          const SizedBox(height: 12),
          _buildTransferFeeSection(
            strings: strings,
            locale: locale,
            symbol: symbol,
            expenseCats: expenseCats,
          ),
        ],
        const SizedBox(height: 10),
        ..._buildAccountSelectors(
          me: me,
          members: metadata.members,
          strings: strings,
          locale: locale,
          symbol: symbol,
          fromList: fromList,
          toList: toList,
          expenseCats: expenseCats,
          frequentExpense: frequentExpense,
          frequentIncome: frequentIncome,
        ),
        if (me.isHead) ...<Widget>[
          const SizedBox(height: 10),
          _buildAttributionSelector(strings, metadata.members),
        ],
        if (_txKind == TxKind.expense &&
            selectableProjects.isNotEmpty) ...<Widget>[
          const SizedBox(height: 10),
          _buildProjectTagSelector(strings, selectableProjects),
        ],
        const SizedBox(height: 10),
        Row(
          children: <Widget>[
            Expanded(
              child: TextField(
                key: const Key('quick_entry_note_input'),
                controller: _noteController,
                textInputAction: TextInputAction.done,
                decoration: InputDecoration(
                  hintText: strings.noteLabel,
                  prefixIcon: const Icon(Icons.notes_rounded, size: 18),
                ),
              ),
            ),
            const SizedBox(width: 10),
            InkWell(
              key: const Key('quick_entry_date_button'),
              borderRadius: BorderRadius.circular(16),
              onTap: () => _pickDate(strings, metadata.maxLockedMonthEnd),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 15,
                ),
                decoration: BoxDecoration(
                  color: AppColors.surfaceMuted,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: AppColors.borderSubtle),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Icon(
                      Icons.calendar_today_rounded,
                      size: 16,
                      color: AppColors.indigoStart,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      _formatDatePill(_entryDate, strings, locale),
                      style: TextStyle(
                        fontSize: AppText.label,
                        fontWeight: FontWeight.w600,
                        color: AppColors.textPrimary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
        if (_errorMessage != null) ...<Widget>[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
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
        const SizedBox(height: 16),
        FilledButton(
          key: const Key('quick_entry_save_button'),
          onPressed: (_isPreflighting || _isSubmitting)
              ? null
              : () => _submit(
                  membership: membership,
                  metadata: metadata,
                  strings: strings,
                ),
          child: _isSubmitting
              ? const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(
                    strokeWidth: 2.2,
                    color: Colors.white,
                  ),
                )
              : Text(strings.save),
        ),
      ],
    );
  }

  Widget _buildPrimaryKindSwitch(
    AppStrings strings,
    FamilyLedgerMetadata metadata,
    FamilyMember me,
  ) {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: AppColors.surfaceMuted,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: AppColors.borderSubtle),
      ),
      child: Row(
        children: <Widget>[
          _KindPill(
            key: const Key('tx_kind_expense'),
            label: strings.filterExpense,
            selected: _txKind == TxKind.expense,
            activeColor: AppColors.expenseFill,
            onTap: () => _selectTxKind(TxKind.expense, metadata, me),
          ),
          _KindPill(
            key: const Key('tx_kind_income'),
            label: strings.filterIncome,
            selected: _txKind == TxKind.income,
            activeColor: AppColors.incomeFill,
            onTap: () => _selectTxKind(TxKind.income, metadata, me),
          ),
          _KindPill(
            key: const Key('tx_kind_transfer'),
            label: strings.filterTransfer,
            selected: _txKind == TxKind.transfer,
            activeColor: AppColors.brandFill,
            onTap: () => _selectTxKind(TxKind.transfer, metadata, me),
          ),
        ],
      ),
    );
  }

  /// Hands over to the ধার-দেনা flow (person → what happened → amount).
  void _openPersonalDues() {
    final BuildContext rootContext =
        Navigator.of(context, rootNavigator: true).context;
    Navigator.of(context).pop();
    showDueQuickFlow(rootContext);
  }

  Widget _buildHeadLoanSwitch(
    AppStrings strings,
    FamilyLedgerMetadata metadata,
    FamilyMember me,
  ) {
    return Wrap(
      alignment: WrapAlignment.center,
      runSpacing: 6,
      children: <Widget>[
        if (me.isHead) ...<Widget>[
        _SubtlePill(
          key: const Key('tx_kind_loan_borrow'),
          label: strings.loanBorrow,
          selected: _txKind == TxKind.loanBorrow,
          onTap: () => _selectTxKind(TxKind.loanBorrow, metadata, me),
        ),
        const SizedBox(width: 8),
        _SubtlePill(
          key: const Key('tx_kind_loan_repayment'),
          label: strings.loanRepay,
          selected: _txKind == TxKind.loanRepayment,
          onTap: () => _selectTxKind(TxKind.loanRepayment, metadata, me),
        ),
          const SizedBox(width: 8),
        ],
        _SubtlePill(
          key: const Key('tx_kind_personal_due'),
          label: strings.isBengali ? 'ধার-দেনা' : 'Personal dues',
          selected: false,
          onTap: _openPersonalDues,
        ),
      ],
    );
  }

  Widget _buildAmountHeroInput(
    AppStrings strings,
    AppLocale locale,
    String symbol,
  ) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: BoxDecoration(
        color: AppColors.surfaceMuted,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: AppColors.borderSubtle),
      ),
      child: Column(
        children: <Widget>[
          Text(
            _txKind == TxKind.loanRepayment
                ? strings.principalAmountLabel
                : strings.amountLabel,
            style: TextStyle(
              fontSize: AppText.small,
              fontWeight: FontWeight.w600,
              color: AppColors.textSecondary,
            ),
          ),
          const SizedBox(height: 4),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: <Widget>[
              Text(
                symbol,
                style: TextStyle(
                  fontSize: AppText.display,
                  fontWeight: FontWeight.w700,
                  color: AppColors.indigoStart,
                ),
              ),
              const SizedBox(width: 6),
              IntrinsicWidth(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(
                    minWidth: 90,
                    maxWidth: 220,
                  ),
                  child: TextField(
                    key: const Key('quick_entry_amount_input'),
                    controller: _amountController,
                    textAlign: TextAlign.center,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    style: TextStyle(
                      fontSize: AppText.display,
                      fontWeight: FontWeight.w700,
                      color: AppColors.textPrimary,
                    ),
                    decoration: InputDecoration(
                      suffixIcon: CalculatorButton(
                        controller: _amountController,
                      ),
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                      filled: false,
                      contentPadding: EdgeInsets.zero,
                      hintText: PaisaFormatter.toLocalizedDigits('0', locale),
                      hintStyle: TextStyle(
                        fontSize: AppText.display,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// Only a new expense can be shared; saved ones use their details page.
  bool get _sharesBill =>
      _txKind == TxKind.expense && widget.editingEntry == null;

  Future<void> _pickSharePerson() async {
    final DueContact? person = await showLendPersonPicker(context);
    if (person != null && mounted) {
      setState(() => _sharePerson = person);
    }
  }

  /// "এই বিলের কিছু অংশ অন্যের": that part is lent, the rest is my expense.
  Widget _buildBillShare(AppStrings strings, String symbol) {
    final DueContact? person = _sharePerson;
    if (person == null) {
      return Align(
        child: TextButton.icon(
          key: const Key('share_bill_button'),
          onPressed: _pickSharePerson,
          icon: const Icon(Icons.call_split_rounded, size: 18),
          label: Text(
            strings.isBengali
                ? 'বিলের কিছু অংশ অন্যের?'
                : 'Part of the bill for someone else?',
          ),
        ),
      );
    }
    return Container(
      key: const Key('share_bill_card'),
      padding: const EdgeInsets.fromLTRB(14, 6, 6, 12),
      decoration: BoxDecoration(
        color: AppColors.surfaceMuted,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  strings.isBengali
                      ? '${person.name}-এর অংশ (ধারে থাকবে)'
                      : "${person.name}'s part (lent)",
                  style: TextStyle(
                    fontSize: AppText.label,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textPrimary,
                  ),
                ),
              ),
              IconButton(
                key: const Key('share_bill_remove'),
                onPressed: () => setState(() {
                  _sharePerson = null;
                  _shareController.clear();
                }),
                tooltip: strings.isBengali ? 'ভাগ বাদ দিন' : 'Do not split',
                icon: const Icon(Icons.close_rounded, size: 18),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: TextField(
              key: const Key('share_bill_amount_input'),
              controller: _shareController,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: InputDecoration(
                hintText: strings.amountLabel,
                prefixText: '$symbol ',
              ),
            ),
          ),
          const SizedBox(height: 8),
          ListenableBuilder(
            listenable: _amountController,
            builder: (BuildContext _, Widget? _) {
              final int bill =
                  PaisaFormatter.parseToPaisa(_amountController.text) ?? 0;
              return bill <= 0
                  ? Text(
                      strings.isBengali
                          ? 'উপরে পুরো বিলের টাকা লিখুন'
                          : 'Enter the whole bill above',
                      style: TextStyle(
                        fontSize: AppText.label,
                        color: AppColors.textSecondary,
                      ),
                    )
                  : BillShareLine(
                      billPaisa: bill,
                      controller: _shareController,
                      symbol: symbol,
                      strings: strings,
                      allowFull: false,
                    );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildQuickAmountChips(AppLocale locale, String symbol) {
    return Wrap(
      alignment: WrapAlignment.center,
      spacing: 8,
      runSpacing: 8,
      children: _quickChipTakas.map((int taka) {
        final String label = PaisaFormatter.format(
          taka * 100,
          symbol: symbol,
          locale: locale,
        );
        return ActionChip(
          key: Key('quick_chip_$taka'),
          visualDensity: VisualDensity.compact,
          materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
          label: Text(
            label,
            style: TextStyle(
              fontSize: AppText.label,
              fontWeight: FontWeight.w600,
              color: AppColors.indigoStart,
            ),
          ),
          backgroundColor: AppColors.indigoStart.withValues(alpha: 0.08),
          side: BorderSide(
            color: AppColors.indigoStart.withValues(alpha: 0.22),
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(999),
          ),
          onPressed: () => _applyQuickAmount(taka, locale),
        );
      }).toList(),
    );
  }

  Future<void> _openCategoryPicker({
    required List<FamilyAccount> categories,
    required String? selectedId,
    required AppLocale locale,
    required AccountType accountType,
    required ValueChanged<String> onSelected,
  }) async {
    final FamilyAccount? picked = await showGroupedCategoryPicker(
      context,
      categories: categories,
      selectedCategoryId: selectedId,
      locale: locale,
      accountType: accountType,
    );
    if (picked != null && mounted) {
      setState(() => onSelected(picked.id));
    }
  }

  Widget _buildLoanInterestSection({
    required AppStrings strings,
    required AppLocale locale,
    required String symbol,
    required List<FamilyAccount> expenseCats,
  }) {
    final FamilyAccount? selectedInterestCat = expenseCats
        .where((FamilyAccount c) => c.id == _interestExpenseAccountId)
        .firstOrNull;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        TextField(
          key: const Key('quick_entry_interest_input'),
          controller: _interestController,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: InputDecoration(
            suffixIcon: CalculatorButton(controller: _interestController),
            labelText: strings.interestAmountLabel,
            prefixText: '$symbol ',
          ),
        ),
        if (expenseCats.isNotEmpty) ...<Widget>[
          const SizedBox(height: 10),
          Text(
            strings.isBengali
                ? 'সুদের ক্যাটাগরি (ঐচ্ছিক)'
                : 'Interest Category (Optional)',
            style: TextStyle(
              fontSize: AppText.label,
              fontWeight: FontWeight.w600,
              color: AppColors.textSecondary,
            ),
          ),
          const SizedBox(height: 6),
          GroupedCategorySelectorField(
            selectedCategory: selectedInterestCat,
            locale: locale,
            accountType: AccountType.expense,
            onTap: () => _openCategoryPicker(
              categories: expenseCats,
              selectedId: _interestExpenseAccountId,
              locale: locale,
              accountType: AccountType.expense,
              onSelected: (String id) => _interestExpenseAccountId = id,
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildTransferFeeSection({
    required AppStrings strings,
    required AppLocale locale,
    required String symbol,
    required List<FamilyAccount> expenseCats,
  }) {
    final int feePaisa = _parsedTransferFeePaisa;
    final int amountPaisa =
        PaisaFormatter.parseToPaisa(_amountController.text) ?? 0;
    final int safeAmount = amountPaisa > 0 ? amountPaisa : 0;
    final FamilyAccount? selectedFeeCat = expenseCats
        .where((FamilyAccount c) => c.id == _feeExpenseAccountId)
        .firstOrNull;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        TextField(
          key: const Key('quick_entry_fee_input'),
          controller: _feeController,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: InputDecoration(
            suffixIcon: CalculatorButton(
              controller: _feeController,
              onApplied: () => setState(() {}),
            ),
            labelText: strings.isBengali
                ? 'ট্রান্সফার ফি (ব্যাংক / ক্যাশ-আউট চার্জ)'
                : 'Transfer Fee (Bank / MFS Charge)',
            prefixText: '$symbol ',
          ),
        ),
        if (feePaisa > 0) ...<Widget>[
          if (expenseCats.isNotEmpty) ...<Widget>[
            const SizedBox(height: 10),
            Text(
              strings.isBengali ? 'চার্জ ক্যাটাগরি' : 'Fee Category',
              style: TextStyle(
                fontSize: AppText.label,
                fontWeight: FontWeight.w600,
                color: AppColors.textSecondary,
              ),
            ),
            const SizedBox(height: 6),
            GroupedCategorySelectorField(
              key: const Key('transfer_fee_category_selector'),
              selectedCategory: selectedFeeCat,
              locale: locale,
              accountType: AccountType.expense,
              onTap: () => _openCategoryPicker(
                categories: expenseCats,
                selectedId: _feeExpenseAccountId,
                locale: locale,
                accountType: AccountType.expense,
                onSelected: (String id) {
                  _feeExpenseAccountId = id;
                  _feeCategoryManuallyChosen = true;
                },
              ),
            ),
          ],
          const SizedBox(height: 10),
          Container(
            key: const Key('transfer_total_deducted_summary'),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: AppColors.expenseSoft.withValues(alpha: 0.65),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(
              strings.isBengali
                  ? 'মোট উৎস থেকে কাটবে: ${PaisaFormatter.format(safeAmount + feePaisa, symbol: symbol, locale: locale)} (ট্রান্সফার ${PaisaFormatter.format(safeAmount, symbol: symbol, locale: locale)} + ফি ${PaisaFormatter.format(feePaisa, symbol: symbol, locale: locale)})'
                  : 'Total from source: ${PaisaFormatter.format(safeAmount + feePaisa, symbol: symbol, locale: locale)} (Transfer ${PaisaFormatter.format(safeAmount, symbol: symbol, locale: locale)} + Fee ${PaisaFormatter.format(feePaisa, symbol: symbol, locale: locale)})',
              style: TextStyle(
                fontSize: AppText.label,
                fontWeight: FontWeight.w600,
                color: AppColors.textPrimary,
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildFundingAccountSection({
    required FamilyMember me,
    required List<FamilyMember> members,
    required String title,
    required AppStrings strings,
    required AppLocale locale,
    required String symbol,
    required List<FamilyAccount> fromList,
    ValueChanged<String>? onSingleSelect,
  }) {
    int rank(FamilyAccount a) => a.ownerMemberId == me.id
        ? 0
        : (a.ownerMemberId == null ? 2 : 1);
    final List<FamilyAccount> byPerson = <FamilyAccount>[
      for (int r = 0; r < 3; r++)
        ...fromList.where((FamilyAccount a) => rank(a) == r),
    ];
    final Widget? toggleButton = fromList.length >= 2
        ? SplitPaymentToggleButton(
            isSplitEnabled: _splitController.isEnabled,
            strings: strings,
            onToggle: () {
              setState(() {
                _errorMessage = null;
                if (_splitController.isEnabled) {
                  _fromAccountId = _splitController.disable() ?? _fromAccountId;
                } else {
                  _splitController.enable(
                    accounts: byPerson,
                    primaryAccountId: _fromAccountId,
                    totalPaisa: _currentTotalOutflowPaisa,
                  );
                }
              });
            },
          )
        : null;

    if (_splitController.isEnabled) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(
                    fontSize: AppText.label,
                    fontWeight: FontWeight.w600,
                    color: AppColors.textSecondary,
                  ),
                ),
              ),
              ?toggleButton,
            ],
          ),
          const SizedBox(height: 8),
          SplitPaymentEditor(
            controller: _splitController,
            accounts: byPerson,
            totalPaisa: _currentTotalOutflowPaisa,
            strings: strings,
            locale: locale,
            symbol: symbol,
            enabled: !_isSubmitting,
          ),
        ],
      );
    }

    return _AccountSelectorBlock(
      meId: me.id,
      members: members,
      explainOthers: !me.isHead && _txKind != TxKind.loanRepayment,
      title: title,
      accounts: fromList,
      selectedId: _fromAccountId,
      locale: locale,
      symbol: symbol,
      showBalance: true,
      defaultId: _defaultAccountId,
      onSetDefault: _setDefaultAccount,
      headerTrailing: toggleButton,
      onSelect: onSingleSelect ?? (String id) => setState(() => _fromAccountId = id),
    );
  }

  List<Widget> _buildAccountSelectors({
    required FamilyMember me,
    required List<FamilyMember> members,
    required AppStrings strings,
    required AppLocale locale,
    required String symbol,
    required List<FamilyAccount> fromList,
    required List<FamilyAccount> toList,
    required List<FamilyAccount> expenseCats,
    List<CategoryUsageStat> frequentExpense = const <CategoryUsageStat>[],
    List<CategoryUsageStat> frequentIncome = const <CategoryUsageStat>[],
  }) {
    switch (_txKind) {
      case TxKind.expense:
        final FamilyAccount? selectedCategory = toList
            .where((FamilyAccount a) => a.id == _toAccountId)
            .firstOrNull;
        return <Widget>[
          _buildFundingAccountSection(
            me: me,
            members: members,
            title: strings.fromAccountLabel,
            strings: strings,
            locale: locale,
            symbol: symbol,
            fromList: fromList,
          ),
          const SizedBox(height: 10),
          _GroupedCategorySelectorSection(
            accountType: AccountType.expense,
            selectorKey: const Key('expense_category_selector'),
            allChipKey: const Key('open_all_categories_chip'),
            title: strings.categoryLabel,
            categories: toList,
            selectedCategory: selectedCategory,
            locale: locale,
            recentIds: _recentExpenseCategoryIds,
            frequentStats: frequentExpense,
            onSelect: (String id) => setState(() {
              _toAccountId = id;
              _errorMessage = null;
            }),
            onOpenAllPicker: () => _openCategoryPicker(
              categories: toList,
              selectedId: _toAccountId,
              locale: locale,
              accountType: AccountType.expense,
              onSelected: (String id) {
                _errorMessage = null;
                _toAccountId = id;
              },
            ),
          ),
        ];

      case TxKind.income:
        final FamilyAccount? selectedIncomeCategory = fromList
            .where((FamilyAccount a) => a.id == _fromAccountId)
            .firstOrNull;
        return <Widget>[
          _GroupedCategorySelectorSection(
            accountType: AccountType.income,
            selectorKey: const Key('income_category_selector'),
            allChipKey: const Key('open_all_income_categories_chip'),
            title: strings.categoryLabel,
            categories: fromList,
            selectedCategory: selectedIncomeCategory,
            locale: locale,
            recentIds: _recentIncomeCategoryIds,
            frequentStats: frequentIncome,
            onSelect: (String id) => setState(() {
              _fromAccountId = id;
              _errorMessage = null;
            }),
            onOpenAllPicker: () => _openCategoryPicker(
              categories: fromList,
              selectedId: _fromAccountId,
              locale: locale,
              accountType: AccountType.income,
              onSelected: (String id) {
                _errorMessage = null;
                _fromAccountId = id;
              },
            ),
          ),
          const SizedBox(height: 10),
          _AccountSelectorBlock(
            meId: me.id,
            members: members,
            explainOthers: !me.isHead,
            title: strings.toAccountLabel,
            accounts: toList,
            selectedId: _toAccountId,
            locale: locale,
            symbol: symbol,
            showBalance: true,
            defaultId: _defaultAccountId,
            onSetDefault: _setDefaultAccount,
            onSelect: (String id) => setState(() => _toAccountId = id),
          ),
        ];

      case TxKind.transfer:
        return <Widget>[
          _buildFundingAccountSection(
            me: me,
            members: members,
            title: strings.fromAccountLabel,
            strings: strings,
            locale: locale,
            symbol: symbol,
            fromList: fromList,
            onSingleSelect: (String id) {
              setState(() {
                _fromAccountId = id;
                if (_toAccountId == id) {
                  _toAccountId = null;
                }
                if (!_feeCategoryManuallyChosen) {
                  final FamilyAccount? src = fromList
                      .where((FamilyAccount a) => a.id == id)
                      .firstOrNull;
                  _feeExpenseAccountId =
                      _pickDefaultTransferFeeCategory(expenseCats, src)?.id;
                }
              });
            },
          ),
          const SizedBox(height: 14),
          _AccountSelectorBlock(
            meId: me.id,
            members: members,
            title: strings.toAccountLabel,
            accounts: toList,
            selectedId: _toAccountId,
            locale: locale,
            symbol: symbol,
            showBalance: true,
            onSelect: (String id) => setState(() => _toAccountId = id),
          ),
        ];

      case TxKind.loanBorrow:
        return <Widget>[
          _AccountSelectorBlock(
            meId: me.id,
            members: members,
            title: strings.isBengali ? 'ঋণ অ্যাকাউন্ট' : 'Loan Account',
            accounts: fromList,
            selectedId: _fromAccountId,
            locale: locale,
            symbol: symbol,
            showBalance: true,
            onSelect: (String id) => setState(() => _fromAccountId = id),
          ),
          const SizedBox(height: 14),
          _AccountSelectorBlock(
            meId: me.id,
            members: members,
            title: strings.toAccountLabel,
            accounts: toList,
            selectedId: _toAccountId,
            locale: locale,
            symbol: symbol,
            showBalance: true,
            onSelect: (String id) => setState(() => _toAccountId = id),
          ),
        ];

      case TxKind.loanRepayment:
        return <Widget>[
          _buildFundingAccountSection(
            me: me,
            members: members,
            title: strings.fromAccountLabel,
            strings: strings,
            locale: locale,
            symbol: symbol,
            fromList: fromList,
          ),
          const SizedBox(height: 14),
          _AccountSelectorBlock(
            meId: me.id,
            members: members,
            title: strings.isBengali ? 'ঋণ অ্যাকাউন্ট' : 'Loan Account',
            accounts: toList,
            selectedId: _toAccountId,
            locale: locale,
            symbol: symbol,
            showBalance: true,
            onSelect: (String id) => setState(() => _toAccountId = id),
          ),
        ];

      case TxKind.openingBalance:
      case TxKind.revaluation:
        return const <Widget>[];
    }
  }

  Widget _buildAttributionSelector(
    AppStrings strings,
    List<FamilyMember> members,
  ) {
    final List<FamilyMember> options = members
        .where((FamilyMember m) => m.isActive || m.id == _attributedMemberId)
        .toList();
    if (options.isEmpty) {
      return const SizedBox.shrink();
    }
    final String? effectiveValue =
        options.any((FamilyMember m) => m.id == _attributedMemberId)
        ? _attributedMemberId
        : options.first.id;

    return DropdownButtonFormField<String>(
      key: const Key('quick_entry_attributed_member_dropdown'),
      initialValue: effectiveValue,
      decoration: InputDecoration(
        labelText: strings.isBengali
            ? 'কার নামে হিসাব হবে'
            : 'Attribute to Member',
        prefixIcon: const Icon(Icons.person_outline_rounded, size: 18),
      ),
      items: options
          .map(
            (FamilyMember member) => DropdownMenuItem<String>(
              value: member.id,
              child: Text(
                member.isActive
                    ? member.displayName
                    : '${member.displayName} ${strings.formerMemberTag}',
              ),
            ),
          )
          .toList(),
      onChanged: (String? value) {
        if (value != null) {
          setState(() => _attributedMemberId = value);
        }
      },
    );
  }

  Widget _buildProjectTagSelector(
    AppStrings strings,
    List<FamilyProject> projects,
  ) {
    final FamilyProject? selectedProject = projects
        .where((FamilyProject p) => p.id == _selectedProjectId)
        .firstOrNull;
    final String? effectiveProjectId = selectedProject?.id;

    final List<ProjectTaskItem> selectableTasks = selectedProject == null
        ? const <ProjectTaskItem>[]
        : selectedProject.tasks
              .where(
                (ProjectTaskItem t) =>
                    !t.isCompleted || t.id == _selectedProjectTaskId,
              )
              .toList();
    final String? effectiveTaskId =
        selectableTasks.any(
          (ProjectTaskItem t) => t.id == _selectedProjectTaskId,
        )
        ? _selectedProjectTaskId
        : null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        DropdownButtonFormField<String?>(
          key: const Key('quick_entry_project_dropdown'),
          initialValue: effectiveProjectId,
          isExpanded: true,
          decoration: InputDecoration(
            labelText: strings.isBengali
                ? 'প্রোজেক্ট / টাস্ক (ঐচ্ছিক)'
                : 'Project / Task (Optional)',
            prefixIcon: const Icon(Icons.flag_outlined, size: 18),
          ),
          items: <DropdownMenuItem<String?>>[
            DropdownMenuItem<String?>(
              value: null,
              child: Text(
                strings.isBengali ? 'কোনো প্রোজেক্ট নয়' : 'None',
                overflow: TextOverflow.ellipsis,
              ),
            ),
            ...projects.map(
              (FamilyProject p) => DropdownMenuItem<String?>(
                value: p.id,
                child: Text(p.name, overflow: TextOverflow.ellipsis),
              ),
            ),
          ],
          onChanged: (String? value) {
            setState(() {
              _selectedProjectId = value;
              _selectedProjectTaskId = null;
            });
          },
        ),
        if (selectedProject != null && selectableTasks.isNotEmpty) ...<Widget>[
          const SizedBox(height: 8),
          DropdownButtonFormField<String?>(
            key: const Key('quick_entry_task_dropdown'),
            initialValue: effectiveTaskId,
            isExpanded: true,
            decoration: InputDecoration(
              labelText: strings.isBengali
                  ? 'প্রোজেক্টের টাস্ক (ঐচ্ছিক)'
                  : 'Project Task (Optional)',
              prefixIcon: const Icon(Icons.checklist_rounded, size: 18),
            ),
            items: <DropdownMenuItem<String?>>[
              DropdownMenuItem<String?>(
                value: null,
                child: Text(
                  strings.isBengali ? 'নির্দিষ্ট টাস্ক নয়' : 'No specific task',
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              ...selectableTasks.map(
                (ProjectTaskItem t) => DropdownMenuItem<String?>(
                  value: t.id,
                  child: Text(t.name, overflow: TextOverflow.ellipsis),
                ),
              ),
            ],
            onChanged: (String? value) {
              setState(() => _selectedProjectTaskId = value);
            },
          ),
        ],
      ],
    );
  }
}

class _BudgetWarningRow extends StatelessWidget {
  _BudgetWarningRow({
    required this.label,
    required this.value,
    Color? valueColor,
  }) : valueColor = valueColor ?? AppColors.textPrimary;

  final String label;
  final String value;
  final Color valueColor;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: <Widget>[
        Flexible(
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
        Text(
          value,
          style: TextStyle(
            fontSize: AppText.body,
            fontWeight: FontWeight.w700,
            color: valueColor,
          ),
        ),
      ],
    );
  }
}

class _SheetDragHandle extends StatelessWidget {
  const _SheetDragHandle();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Container(
        width: 40,
        height: 4,
        decoration: BoxDecoration(
          color: AppColors.borderSubtle,
          borderRadius: BorderRadius.circular(999),
        ),
      ),
    );
  }
}

class _KindPill extends StatelessWidget {
  const _KindPill({
    super.key,
    required this.label,
    required this.selected,
    required this.activeColor,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final Color activeColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          padding: const EdgeInsets.symmetric(vertical: 10),
          decoration: BoxDecoration(
            color: selected ? activeColor : Colors.transparent,
            borderRadius: BorderRadius.circular(999),
          ),
          alignment: Alignment.center,
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: AppText.body,
              fontWeight: FontWeight.w700,
              color: selected ? Colors.white : AppColors.textSecondary,
            ),
          ),
        ),
      ),
    );
  }
}

class _SubtlePill extends StatelessWidget {
  const _SubtlePill({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(999),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: selected
              ? AppColors.indigoStart.withValues(alpha: 0.14)
              : AppColors.surfaceMuted,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: selected ? AppColors.indigoStart : AppColors.borderSubtle,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: AppText.small,
            fontWeight: FontWeight.w600,
            color: selected ? AppColors.indigoStart : AppColors.textSecondary,
          ),
        ),
      ),
    );
  }
}

class _GroupedCategorySelectorSection extends StatelessWidget {
  const _GroupedCategorySelectorSection({
    required this.accountType,
    required this.selectorKey,
    required this.allChipKey,
    required this.title,
    required this.categories,
    required this.selectedCategory,
    required this.locale,
    required this.recentIds,
    this.frequentStats = const <CategoryUsageStat>[],
    required this.onSelect,
    required this.onOpenAllPicker,
  });

  static const int _maxTiles = 7;

  final AccountType accountType;
  final Key selectorKey;
  final Key allChipKey;
  final String title;
  final List<FamilyAccount> categories;
  final FamilyAccount? selectedCategory;
  final AppLocale locale;

  /// Most recently used category ids (newest first); shown before the
  /// everyday defaults so the usual choices are one tap away.
  final List<String> recentIds;
  final List<CategoryUsageStat> frequentStats;
  final ValueChanged<String> onSelect;
  final VoidCallback onOpenAllPicker;

  List<FamilyAccount> _tiles() {
    final bool isIncome = accountType == AccountType.income;
    final List<FamilyAccount> popular = isIncome
        ? selectQuickPickIncomeCategories(categories, maxCount: _maxTiles)
        : selectQuickPickExpenseCategories(categories, maxCount: _maxTiles);
    final List<FamilyAccount> picks = <FamilyAccount>[];
    void add(FamilyAccount? c) {
      if (c != null &&
          picks.length < _maxTiles &&
          !picks.any((FamilyAccount p) => p.id == c.id)) {
        picks.add(c);
      }
    }

    for (final CategoryUsageStat stat in frequentStats) {
      add(
        categories
            .where((FamilyAccount c) => c.id == stat.accountId)
            .firstOrNull,
      );
    }
    for (final String id in recentIds) {
      add(categories.where((FamilyAccount c) => c.id == id).firstOrNull);
    }
    popular.forEach(add);
    final FamilyAccount? selected = selectedCategory;
    if (selected != null && !picks.any((FamilyAccount p) => p.id == selected.id)) {
      if (picks.length >= _maxTiles) {
        picks.removeLast();
      }
      picks.insert(0, selected);
    }
    return picks;
  }

  /// "কাঁচাবাজার (সবজি, মাছ, মাংস)" -> "কাঁচাবাজার" so tiles stay readable.
  static String shortName(String name) {
    final String short = name.split(RegExp(r'\s*[(/]')).first.trim();
    return short.isEmpty ? name : short;
  }

  @override
  Widget build(BuildContext context) {
    final bool isIncome = accountType == AccountType.income;
    final Color accentColor = isIncome
        ? AppColors.incomeGreen
        : AppColors.indigoStart;
    final bool bn = locale == AppLocale.bn;
    final FamilyAccount? selected = selectedCategory;
    final String? group = selected?.categoryGroup;
    final Map<String, int> usageByAccountId = <String, int>{
      for (final CategoryUsageStat stat in frequentStats)
        stat.accountId: stat.usageCount,
    };

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          title,
          style: TextStyle(
            fontSize: AppText.label,
            fontWeight: FontWeight.w600,
            color: AppColors.textSecondary,
          ),
        ),
        const SizedBox(height: 8),
        if (categories.isEmpty)
          Text(
            bn
                ? 'কোনো অনুমোদিত অ্যাকাউন্ট পাওয়া যায়নি'
                : 'No permitted accounts available',
            style: TextStyle(fontSize: AppText.label, color: AppColors.expenseRed),
          )
        else ...<Widget>[
          LayoutBuilder(
            key: selectorKey,
            builder: (BuildContext context, BoxConstraints constraints) {
              const double gap = 8;
              final double tileWidth = (constraints.maxWidth - gap * 3) / 4;
              return Wrap(
                spacing: gap,
                runSpacing: gap,
                children: <Widget>[
                  for (final FamilyAccount cat in _tiles())
                    SizedBox(
                      width: tileWidth,
                      child: _CategoryTile(
                        key: Key('category_tile_${cat.id}'),
                        label: shortName(cat.name),
                        tooltip: cat.name,
                        icon: iconForSubCategory(
                          name: cat.name,
                          group: cat.categoryGroup,
                          accountType: cat.accountType,
                        ),
                        color: colorForSubCategory(
                          name: cat.name,
                          group: cat.categoryGroup,
                          accountType: cat.accountType,
                        ),
                        accent: accentColor,
                        selected: cat.id == selected?.id,
                        usageCount: usageByAccountId[cat.id] ?? 0,
                        usageCountKey: Key('category_tile_count_${cat.id}'),
                        locale: locale,
                        onTap: () => onSelect(cat.id),
                      ),
                    ),
                  SizedBox(
                    width: tileWidth,
                    child: _CategoryTile(
                      key: allChipKey,
                      label: bn ? 'আরও' : 'More',
                      tooltip: bn ? 'সব ক্যাটাগরি দেখুন' : 'All categories',
                      icon: Icons.grid_view_rounded,
                      color: accentColor,
                      accent: accentColor,
                      selected: false,
                      dashed: true,
                      onTap: onOpenAllPicker,
                    ),
                  ),
                ],
              );
            },
          ),
          if (selected != null) ...<Widget>[
            const SizedBox(height: 8),
            Text(
              group == null || group.isEmpty
                  ? selected.name
                  : '$group › ${selected.name}',
              key: const Key('selected_category_caption'),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: AppText.small,
                color: AppColors.textSecondary,
              ),
            ),
          ],
        ],
      ],
    );
  }
}

class _CategoryTile extends StatelessWidget {
  const _CategoryTile({
    super.key,
    required this.label,
    required this.tooltip,
    required this.icon,
    required this.color,
    required this.accent,
    required this.selected,
    required this.onTap,
    this.dashed = false,
    this.usageCount = 0,
    this.usageCountKey,
    this.locale = AppLocale.en,
  });

  final String label;
  final String tooltip;
  final IconData icon;
  final Color color;
  final Color accent;
  final bool selected;
  final bool dashed;
  final int usageCount;
  final Key? usageCountKey;
  final AppLocale locale;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          padding: const EdgeInsets.fromLTRB(4, 8, 4, 6),
          decoration: BoxDecoration(
            color: selected
                ? accent.withValues(alpha: 0.10)
                : AppColors.surfaceMuted,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: selected ? accent : AppColors.borderSubtle,
              width: selected ? 1.6 : 1,
            ),
          ),
          child: Stack(
            clipBehavior: Clip.none,
            children: <Widget>[
              if (usageCount > 0)
                Positioned(
                  top: -3,
                  right: 0,
                  child: Container(
                    key: usageCountKey,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 5,
                      vertical: 1,
                    ),
                    decoration: BoxDecoration(
                      color: selected
                          ? AppColors.filled(accent)
                          : color.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      '${PaisaFormatter.toLocalizedDigits(usageCount.toString(), locale)}×',
                      style: TextStyle(
                        fontSize: AppText.caption,
                        fontWeight: FontWeight.w700,
                        color: selected ? Colors.white : color,
                      ),
                    ),
                  ),
                ),
              Center(
                child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Stack(
                clipBehavior: Clip.none,
                children: <Widget>[
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      color: color.withValues(alpha: dashed ? 0.08 : 0.14),
                      shape: BoxShape.circle,
                    ),
                    child: Icon(icon, size: 20, color: color),
                  ),
                  if (selected)
                    Positioned(
                      right: -4,
                      top: -4,
                      child: Icon(
                        Icons.check_circle_rounded,
                        size: 16,
                        color: accent,
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                label,
                maxLines: 2,
                textAlign: TextAlign.center,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: AppText.small,
                  height: 1.2,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: AppColors.textPrimary,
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
  }
}

/// Tab key of the accounts nobody owns alone.
const String _jointTab = '';

/// "রকিবুল (প্রধান)" reads as "রকিবুল" on a tab.
String _tabName(FamilyMember m) =>
    m.displayName.replaceFirst(RegExp(r'\s*\([^)]*\)\s*$'), '').trim();

/// The accounts to choose from, one tab per person and one for joint accounts.
/// Opens on the chosen account's tab, which for a new entry is the person who
/// is writing it.
class _AccountSelectorBlock extends StatefulWidget {
  const _AccountSelectorBlock({
    required this.title,
    required this.accounts,
    required this.selectedId,
    required this.locale,
    required this.symbol,
    required this.showBalance,
    required this.onSelect,
    required this.meId,
    required this.members,
    this.explainOthers = false,
    this.defaultId,
    this.onSetDefault,
    this.headerTrailing,
  });

  final String title;
  final List<FamilyAccount> accounts;
  final String? selectedId;
  final AppLocale locale;
  final String symbol;
  final bool showBalance;
  final ValueChanged<String> onSelect;
  final String meId;
  final List<FamilyMember> members;

  /// Shows the other members' tabs even when their accounts cannot be used
  /// here, and says why.
  final bool explainOthers;

  /// The account the user marked as their usual one (shown with a star).
  final String? defaultId;

  /// When set, a "make default" action is offered for the selected account.
  final ValueChanged<String>? onSetDefault;

  /// Optional widget placed at the right end of the section header row.
  final Widget? headerTrailing;

  @override
  State<_AccountSelectorBlock> createState() => _AccountSelectorBlockState();
}

class _AccountSelectorBlockState extends State<_AccountSelectorBlock> {
  late String _tab = _tabOf(widget.selectedId) ?? widget.meId;

  String? _tabOf(String? accountId) {
    for (final FamilyAccount a in widget.accounts) {
      if (a.id == accountId) return a.ownerMemberId ?? _jointTab;
    }
    return null;
  }

  @override
  void didUpdateWidget(_AccountSelectorBlock old) {
    super.didUpdateWidget(old);
    // A new choice (default, AI, switching expense to income) shows its tab;
    // looking around in another tab does not move it back.
    if (old.selectedId != widget.selectedId) {
      _tab = _tabOf(widget.selectedId) ?? _tab;
    }
  }

  /// Me, the other members, then joint; only those with something to show.
  List<({String key, String name})> _tabs(bool bn) {
    final Set<String> used = <String>{
      for (final FamilyAccount a in widget.accounts)
        a.ownerMemberId ?? _jointTab,
    };
    final List<FamilyMember> people = <FamilyMember>[
      ...widget.members.where((FamilyMember m) => m.id == widget.meId),
      ...widget.members.where((FamilyMember m) => m.id != widget.meId),
    ];
    final Set<String> known = people.map((FamilyMember m) => m.id).toSet();
    return <({String key, String name})>[
      for (final FamilyMember m in people)
        if (used.contains(m.id) || (widget.explainOthers && m.isActive))
          (key: m.id, name: _tabName(m)),
      for (final String id in used)
        if (id != _jointTab && !known.contains(id))
          (
            key: id,
            name:
                widget.accounts
                    .firstWhere((FamilyAccount a) => a.ownerMemberId == id)
                    .ownerDisplayName ??
                (bn ? 'অন্য সদস্য' : 'Other member'),
          ),
      if (used.contains(_jointTab)) (key: _jointTab, name: bn ? 'যৌথ' : 'Joint'),
    ];
  }

  Widget _tabBar(List<({String key, String name})> tabs, String current) {
    final String? chosen = _tabOf(widget.selectedId);
    Widget tab(({String key, String name}) t) {
      final bool on = t.key == current;
      return Semantics(
        button: true,
        selected: on,
        child: InkWell(
          key: Key(
            'account_tab_${t.key == _jointTab ? 'joint' : t.key}',
          ),
          borderRadius: BorderRadius.circular(999),
          onTap: () => setState(() => _tab = t.key),
          child: Container(
            constraints: const BoxConstraints(minHeight: 40),
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              color: on ? AppColors.brandFill : null,
              borderRadius: BorderRadius.circular(999),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Flexible(
                  child: Text(
                    t.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: AppText.label,
                      fontWeight: FontWeight.w700,
                      color: on ? Colors.white : AppColors.textSecondary,
                    ),
                  ),
                ),
                // Where the chosen account is, while another tab is open.
                if (!on && t.key == chosen) ...<Widget>[
                  const SizedBox(width: 4),
                  Icon(
                    Icons.check_circle_rounded,
                    size: 13,
                    color: AppColors.indigoStart,
                  ),
                ],
              ],
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: AppColors.surfaceMuted,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: AppColors.borderSubtle),
      ),
      child: tabs.length <= 3
          ? Row(
              children: <Widget>[
                for (final ({String key, String name}) t in tabs)
                  Expanded(child: tab(t)),
              ],
            )
          : SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: <Widget>[
                  for (final ({String key, String name}) t in tabs) tab(t),
                ],
              ),
            ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final _AccountSelectorBlock(
      :title,
      :accounts,
      :selectedId,
      :locale,
      :symbol,
      :showBalance,
      :onSelect,
      :defaultId,
      :onSetDefault,
      :headerTrailing,
    ) = widget;
    final bool bn = locale == AppLocale.bn;
    final bool canSetDefault = onSetDefault != null &&
        selectedId != null &&
        selectedId != defaultId &&
        accounts.any((FamilyAccount a) => a.id == selectedId);
    final List<({String key, String name})> tabs = _tabs(bn);
    final String current =
        tabs.any((({String key, String name}) t) => t.key == _tab)
        ? _tab
        : (tabs.firstOrNull?.key ?? _jointTab);
    final List<FamilyAccount> shown = tabs.length < 2
        ? accounts
        : accounts
              .where(
                (FamilyAccount a) => (a.ownerMemberId ?? _jointTab) == current,
              )
              .toList();
    final FamilyAccount? elsewhere = accounts
        .where((FamilyAccount a) => a.id == selectedId && !shown.contains(a))
        .firstOrNull;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          children: <Widget>[
            Expanded(
              child: Text(
                title,
                style: TextStyle(
                  fontSize: AppText.label,
                  fontWeight: FontWeight.w600,
                  color: AppColors.textSecondary,
                ),
              ),
            ),
            ?headerTrailing,
          ],
        ),
        const SizedBox(height: 6),
        if (tabs.length > 1) ...<Widget>[
          _tabBar(tabs, current),
          const SizedBox(height: 8),
        ],
        if (accounts.isEmpty)
          Text(
            bn
                ? 'কোনো অনুমোদিত অ্যাকাউন্ট পাওয়া যায়নি'
                : 'No permitted accounts available',
            style: TextStyle(fontSize: AppText.label, color: AppColors.expenseRed),
          )
        else if (shown.isEmpty)
          Text(
            bn
                ? 'এখানকার অ্যাকাউন্ট শুধু মালিক নিজে বা পরিবারের প্রধান ব্যবহার করতে পারেন।'
                : 'Only the owner or the family head can use these accounts.',
            key: const Key('account_tab_locked'),
            style: TextStyle(
              fontSize: AppText.label,
              color: AppColors.textSecondary,
            ),
          )
        else
          Builder(
            builder: (BuildContext context) {
              final List<FamilyAccount> ordered = sortAccountsBankMfsCash(shown);
              final List<Widget> rows = <Widget>[];
              for (int i = 0; i < ordered.length; i += 2) {
                final FamilyAccount left = ordered[i];
                final FamilyAccount? right = i + 1 < ordered.length ? ordered[i + 1] : null;
                rows.add(
                  Padding(
                    padding: EdgeInsets.only(bottom: i + 2 < ordered.length ? 8 : 0),
                    child: Row(
                      children: <Widget>[
                        Expanded(
                          child: _ChoicePill(
                            key: Key('account_pill_${left.id}'),
                            label: left.name,
                            sublabel: showBalance
                                ? PaisaFormatter.format(
                                    left.balancePaisa,
                                    symbol: symbol,
                                    locale: locale,
                                  )
                                : null,
                            accentColor: resolveAccountCardColor(left),
                            selected: left.id == selectedId,
                            isDefault: left.id == defaultId,
                            onTap: () => onSelect(left.id),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: right != null
                              ? _ChoicePill(
                                  key: Key('account_pill_${right.id}'),
                                  label: right.name,
                                  sublabel: showBalance
                                      ? PaisaFormatter.format(
                                          right.balancePaisa,
                                          symbol: symbol,
                                          locale: locale,
                                        )
                                      : null,
                                  accentColor: resolveAccountCardColor(right),
                                  selected: right.id == selectedId,
                                  isDefault: right.id == defaultId,
                                  onTap: () => onSelect(right.id),
                                )
                              : const SizedBox.shrink(),
                        ),
                      ],
                    ),
                  ),
                );
              }
              return Column(children: rows);
            },
          ),
        if (elsewhere != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              '${bn ? 'বাছা আছে' : 'Chosen'}: ${elsewhere.name}',
              key: const Key('account_chosen_elsewhere'),
              style: TextStyle(
                fontSize: AppText.small,
                fontWeight: FontWeight.w600,
                color: AppColors.textSecondary,
              ),
            ),
          ),
        if (canSetDefault && elsewhere == null)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: TextButton.icon(
              key: const Key('set_default_account_button'),
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 6),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              onPressed: () => onSetDefault(selectedId),
              icon: const Icon(Icons.star_border_rounded, size: 18),
              label: Text(
                bn
                    ? 'এটাকে ডিফল্ট অ্যাকাউন্ট করুন'
                    : 'Make this my default account',
                style: const TextStyle(fontSize: AppText.label),
              ),
            ),
          )
        else if (onSetDefault != null &&
            defaultId != null &&
            selectedId == defaultId)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              bn ? '★ ডিফল্ট অ্যাকাউন্ট' : '★ Default account',
              key: const Key('default_account_caption'),
              style: TextStyle(
                fontSize: AppText.small,
                color: AppColors.textSecondary,
              ),
            ),
          ),
      ],
    );
  }
}

class _ChoicePill extends StatelessWidget {
  _ChoicePill({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    Color? accentColor,
    this.sublabel,
    this.isDefault = false,
  }) : accentColor = accentColor ?? AppColors.brandFill;

  final String label;
  final String? sublabel;
  final Color accentColor;
  final bool selected;
  final bool isDefault;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final Color darkAccent = darkenAccountColor(accentColor, 0.72);
    final Color fg = selected ? Colors.white : AppColors.textPrimary;
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: selected ? null : accentColor.withValues(alpha: 0.06),
          gradient: selected
              ? LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: <Color>[accentColor, darkAccent],
                )
              : null,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: selected
                ? accentColor
                : accentColor.withValues(alpha: 0.30),
            width: selected ? 1.5 : 1,
          ),
        ),
        child: IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              if (!selected)
                Container(
                  width: 4,
                  color: accentColor,
                ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 9,
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          if (isDefault) ...<Widget>[
                            Icon(
                              Icons.star_rounded,
                              size: 14,
                              color: selected
                                  ? Colors.white
                                  : const Color(0xFFF59E0B),
                            ),
                            const SizedBox(width: 4),
                          ],
                          Expanded(
                            child: Text(
                              label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: AppText.label,
                                fontWeight: selected
                                    ? FontWeight.w700
                                    : FontWeight.w600,
                                color: fg,
                              ),
                            ),
                          ),
                          if (selected) ...<Widget>[
                            const SizedBox(width: 4),
                            const Icon(
                              Icons.check_circle_rounded,
                              size: 14,
                              color: Colors.white,
                            ),
                          ],
                        ],
                      ),
                      if (sublabel != null) ...<Widget>[
                        const SizedBox(height: 2),
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Text(
                            sublabel!,
                            style: TextStyle(
                              fontSize: AppText.small,
                              fontWeight: FontWeight.w600,
                              color: selected
                                  ? Colors.white.withValues(alpha: 0.90)
                                  : AppColors.readable(accentColor),
                            ),
                          ),
                        ),
                      ],
                    ],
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
