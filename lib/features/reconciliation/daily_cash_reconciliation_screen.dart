import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';
import '../../core/widgets/calculator.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/models/accounting_models.dart';
import '../../core/money/paisa_formatter.dart';
import '../../core/supabase/supabase_client_provider.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/grouped_category_picker.dart';
import '../assets/account_card_colors.dart';
import '../dashboard/dashboard_provider.dart';
import '../onboarding/onboarding_repository.dart';
import '../planning/planning_repository.dart';
import '../planning/planning_widgets.dart';
import '../reports/reports_repository.dart';
import '../transactions/quick_entry_sheet.dart';
import '../transactions/transactions_repository.dart';
import 'reconciliation_logic.dart';

final _reconciliationMonthEntriesProvider =
    FutureProvider.autoDispose.family<List<JournalEntrySummary>, String>(
  (Ref ref, String yearMonth) async {
    final ActiveFamilyContext? membership =
        await ref.watch(currentMembershipProvider.future);
    if (membership == null) {
      return const <JournalEntrySummary>[];
    }
    try {
      return await ref.watch(transactionsRepositoryProvider).listTransactions(
            membership.family.id,
            TransactionFilter(yearMonth: yearMonth),
          );
    } catch (_) {
      return const <JournalEntrySummary>[];
    }
  },
  retry: (int _, Object _) => null,
);

/// Guided workflow for reconciling a liquid cash/bank/MFS wallet's opening
/// and closing balance for a single day by logging explicitly categorized
/// missing expenses and income entries.
class DailyCashReconciliationScreen extends ConsumerStatefulWidget {
  const DailyCashReconciliationScreen({super.key});

  @override
  ConsumerState<DailyCashReconciliationScreen> createState() =>
      _DailyCashReconciliationScreenState();
}

class _DailyCashReconciliationScreenState
    extends ConsumerState<DailyCashReconciliationScreen> {
  late final TextEditingController _openingController;
  late final TextEditingController _closingController;
  late DateTime _entryDate;

  String? _selectedCashAccountId;
  String? _selectedOwnerTab;
  String? _attributedMemberId;
  bool _initializedDefaults = false;

  static const String _jointTabKey = '__joint__';

  String _formatBalanceForInput(int paisa) {
    if (paisa % 100 == 0) {
      return (paisa ~/ 100).toString();
    }
    return (paisa / 100.0).toStringAsFixed(2);
  }

  void _applyOpeningFromAccount(FamilyAccount? account) {
    if (account == null) return;
    final String formatted = _formatBalanceForInput(account.balancePaisa);
    if (_openingController.text != formatted) {
      _openingController.text = formatted;
    }
  }

  final List<ReconciliationDraftItem> _items = <ReconciliationDraftItem>[];
  final Set<String> _postedClientTxIds = <String>{};

  @override
  void initState() {
    super.initState();
    final DateTime now = DateTime.now();
    _entryDate = DateTime(now.year, now.month, now.day);
    _openingController = TextEditingController()..addListener(_onBalanceChanged);
    _closingController = TextEditingController()..addListener(_onBalanceChanged);
  }

  @override
  void dispose() {
    _openingController.removeListener(_onBalanceChanged);
    _closingController.removeListener(_onBalanceChanged);
    _openingController.dispose();
    _closingController.dispose();
    super.dispose();
  }

  void _onBalanceChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  void _syncDefaults(
    FamilyLedgerMetadata metadata,
    FamilyMember me,
    List<FamilyAccount> liquidAccounts,
  ) {
    if (!_initializedDefaults) {
      _initializedDefaults = true;
      _attributedMemberId = me.id;
      final FamilyAccount? initial = pickDefaultCashAccount(liquidAccounts, me);
      _selectedCashAccountId = initial?.id;
      _selectedOwnerTab = initial != null
          ? (initial.ownerMemberId ?? _jointTabKey)
          : me.id;
      _applyOpeningFromAccount(initial);
      return;
    }

    if (_selectedCashAccountId == null ||
        !liquidAccounts.any((FamilyAccount a) => a.id == _selectedCashAccountId)) {
      final FamilyAccount? fallback = pickDefaultCashAccount(liquidAccounts, me);
      _selectedCashAccountId = fallback?.id;
      _selectedOwnerTab = fallback != null
          ? (fallback.ownerMemberId ?? _jointTabKey)
          : me.id;
      _applyOpeningFromAccount(fallback);
    }

    if (_attributedMemberId == null ||
        !metadata.members.any((FamilyMember m) => m.id == _attributedMemberId)) {
      _attributedMemberId = me.id;
    }
  }

  void _handleSelectAccount(
    FamilyAccount account,
    FamilyLedgerMetadata metadata,
    FamilyMember me,
  ) {
    setState(() {
      _selectedCashAccountId = account.id;
      _selectedOwnerTab = account.ownerMemberId ?? _jointTabKey;
      _applyOpeningFromAccount(account);
      if (me.isHead &&
          account.ownerMemberId != null &&
          metadata.members.any(
            (FamilyMember m) => m.id == account.ownerMemberId && m.isActive,
          )) {
        _attributedMemberId = account.ownerMemberId;
      }
    });
  }

  void _handleSelectOwnerTab(
    String tabKey,
    List<FamilyAccount> liquidAccounts,
    FamilyLedgerMetadata metadata,
    FamilyMember me,
  ) {
    final List<FamilyAccount> tabAccounts = sortAccountsBankMfsCash(
      liquidAccounts
          .where(
            (FamilyAccount a) => (a.ownerMemberId ?? _jointTabKey) == tabKey,
          )
          .toList(),
    );
    setState(() {
      _selectedOwnerTab = tabKey;
      if (tabAccounts.isNotEmpty &&
          !tabAccounts.any((FamilyAccount a) => a.id == _selectedCashAccountId)) {
        final FamilyAccount nextAcc = tabAccounts.first;
        _selectedCashAccountId = nextAcc.id;
        _applyOpeningFromAccount(nextAcc);
        if (me.isHead &&
            nextAcc.ownerMemberId != null &&
            metadata.members.any(
              (FamilyMember m) => m.id == nextAcc.ownerMemberId && m.isActive,
            )) {
          _attributedMemberId = nextAcc.ownerMemberId;
        }
      }
    });
  }

  Future<void> _pickDate(
    AppStrings strings,
    DateTime? maxLockedMonthEnd,
  ) async {
    if (_postedClientTxIds.isNotEmpty) {
      return;
    }
    final DateTime now = DateTime.now();
    final DateTime today = DateTime(now.year, now.month, now.day);
    final DateTime firstDate = maxLockedMonthEnd != null
        ? DateTime(
            maxLockedMonthEnd.year,
            maxLockedMonthEnd.month,
            maxLockedMonthEnd.day + 1,
          )
        : DateTime(2020, 1, 1);
    final DateTime lastDate = DateTime(today.year + 2, 12, 31);
    final DateTime effectiveFirst =
        firstDate.isAfter(lastDate) ? lastDate : firstDate;
    final DateTime initial = _entryDate.isBefore(effectiveFirst)
        ? effectiveFirst
        : (_entryDate.isAfter(lastDate) ? lastDate : _entryDate);

    final DateTime? picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: effectiveFirst,
      lastDate: lastDate,
      helpText: strings.dateLabel,
    );
    if (picked != null && mounted) {
      setState(() {
        _entryDate = DateTime(picked.year, picked.month, picked.day);
      });
    }
  }

  Future<void> _openDraftItemSheet({
    required TxKind txKind,
    required List<FamilyAccount> categories,
    required String currencySymbol,
    required AppLocale locale,
    required AppStrings strings,
    required int? currentRemainingPaisa,
    ReconciliationDraftItem? existingItem,
    int? existingIndex,
  }) async {
    int? effectiveRemaining = currentRemainingPaisa;
    if (effectiveRemaining != null && existingItem != null) {
      effectiveRemaining += existingItem.txKind == TxKind.expense
          ? -existingItem.amountPaisa
          : existingItem.amountPaisa;
    }

    final ReconciliationDraftItem? saved =
        await showBlurredModalSheet<ReconciliationDraftItem>(
      context,
      child: _ReconciliationDraftItemSheet(
        txKind: txKind,
        categories: categories,
        currencySymbol: currencySymbol,
        locale: locale,
        strings: strings,
        effectiveRemainingPaisa: effectiveRemaining,
        existingItem: existingItem,
      ),
    );

    if (saved == null || !mounted) {
      return;
    }

    setState(() {
      if (existingIndex != null &&
          existingIndex >= 0 &&
          existingIndex < _items.length) {
        _items[existingIndex] = saved;
      } else {
        _items.add(saved);
      }
    });
  }

  Future<void> _openConfirmSheet({
    required ActiveFamilyContext membership,
    required FamilyAccount cashAccount,
    required ReconciliationCalculation calc,
    required AppStrings strings,
    required AppLocale locale,
  }) async {
    final String attributedId = membership.member.isHead
        ? (_attributedMemberId ?? membership.member.id)
        : membership.member.id;

    final bool? savedAll = await showBlurredModalSheet<bool>(
      context,
      child: _ReconciliationConfirmSheet(
        familyId: membership.family.id,
        entryDate: _entryDate,
        cashAccount: cashAccount,
        attributedMemberId: attributedId,
        calc: calc,
        items: List<ReconciliationDraftItem>.unmodifiable(_items),
        postedClientTxIds: _postedClientTxIds,
        onItemPosted: (String clientTxId) {
          if (mounted) {
            setState(() {
              _postedClientTxIds.add(clientTxId);
            });
          } else {
            _postedClientTxIds.add(clientTxId);
          }
        },
        currencySymbol: membership.family.currencySymbol,
        locale: locale,
        strings: strings,
      ),
    );

    if (savedAll == true && mounted) {
      final int postedCount = _items.length;
      showPlanningSnackBar(
        context,
        strings.reconcileSaveSuccess(postedCount, locale),
      );
      final GoRouter? router = GoRouter.maybeOf(context);
      if (router != null && router.canPop()) {
        router.pop(true);
      } else {
        Navigator.of(context).maybePop(true);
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

    return Scaffold(
      appBar: AppBar(
        title: Text(strings.reconcileCashTitle),
      ),
      body: Container(
        decoration: AppTheme.canvasBackgroundDecoration,
        child: _buildScaffoldBody(
          context: context,
          membership: membership,
          metadataAsync: metadataAsync,
          strings: strings,
          locale: locale,
        ),
      ),
    );
  }

  Widget _buildScaffoldBody({
    required BuildContext context,
    required ActiveFamilyContext? membership,
    required AsyncValue<FamilyLedgerMetadata> metadataAsync,
    required AppStrings strings,
    required AppLocale locale,
  }) {
    if (membership == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(strings.genericError, textAlign: TextAlign.center),
        ),
      );
    }

    if (metadataAsync.isLoading && !metadataAsync.hasValue) {
      return Padding(
        padding: const EdgeInsets.all(16),
        child: PlanningLoadingCard(message: strings.loading),
      );
    }

    if (metadataAsync.hasError && !metadataAsync.hasValue) {
      return Padding(
        padding: const EdgeInsets.all(16),
        child: PlanningErrorCard(
          message: strings.genericError,
          retryLabel: strings.retry,
          onRetry: () => ref.invalidate(familyLedgerMetadataProvider),
        ),
      );
    }

    final FamilyLedgerMetadata metadata = metadataAsync.value!;
    final FamilyMember me = membership.member;
    final String symbol = membership.family.currencySymbol;

    final List<FamilyAccount> liquidAccounts =
        filterReconcilableCashAccounts(metadata.accounts, me);
    _syncDefaults(metadata, me, liquidAccounts);

    final FamilyAccount? selectedAccount = liquidAccounts
        .where((FamilyAccount a) => a.id == _selectedCashAccountId)
        .firstOrNull;

    final List<FamilyAccount> expenseCats = metadata.accounts
        .where(
          (FamilyAccount a) =>
              !a.isArchived &&
              !a.isSystem &&
              a.accountType == AccountType.expense &&
              a.subtype == AccountSubtype.category,
        )
        .toList();

    final List<FamilyAccount> incomeCats = metadata.accounts
        .where(
          (FamilyAccount a) =>
              !a.isArchived &&
              !a.isSystem &&
              a.accountType == AccountType.income &&
              a.subtype == AccountSubtype.category,
        )
        .toList();

    final int? openingPaisa =
        PaisaFormatter.parseToPaisa(_openingController.text);
    final int? closingPaisa =
        PaisaFormatter.parseToPaisa(_closingController.text);

    final bool hasInvalidOpening =
        _openingController.text.trim().isNotEmpty && openingPaisa == null;
    final bool hasInvalidClosing =
        _closingController.text.trim().isNotEmpty && closingPaisa == null;

    final bool isDateLocked =
        isReconciliationDateLocked(_entryDate, metadata.maxLockedMonthEnd);

    final ReconciliationCalculation? calc =
        (openingPaisa != null && closingPaisa != null)
            ? computeReconciliation(
                openingPaisa: openingPaisa,
                closingPaisa: closingPaisa,
                items: _items,
              )
            : null;

    final bool alreadyBalancedNoEntries = isAlreadyBalancedWithNoEntries(
      openingPaisa: openingPaisa,
      closingPaisa: closingPaisa,
      items: _items,
    );

    final bool canReviewAndSave = canSubmitReconciliation(
      selectedCashAccount: selectedAccount,
      openingPaisa: openingPaisa,
      closingPaisa: closingPaisa,
      items: _items,
      isDateLocked: isDateLocked,
    );

    final String entryYearMonth =
        '${_entryDate.year.toString().padLeft(4, '0')}-${_entryDate.month.toString().padLeft(2, '0')}';
    final List<JournalEntrySummary> monthEntries =
        ref.watch(_reconciliationMonthEntriesProvider(entryYearMonth)).value ??
            const <JournalEntrySummary>[];
    final int existingCountOnDate = selectedAccount == null
        ? 0
        : monthEntries.where((JournalEntrySummary e) {
            if (e.status != EntryStatus.posted) {
              return false;
            }
            if (e.entryDate.year != _entryDate.year ||
                e.entryDate.month != _entryDate.month ||
                e.entryDate.day != _entryDate.day) {
              return false;
            }
            final String target = selectedAccount.name.trim();
            return e.primaryAccountName.trim() == target ||
                e.secondaryAccountName.trim() == target;
          }).length;

    final bool batchLocked = _postedClientTxIds.isNotEmpty;

    return Column(
      children: <Widget>[
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                _Step1SetupCard(
                  strings: strings,
                  locale: locale,
                  symbol: symbol,
                  liquidAccounts: liquidAccounts,
                  selectedAccount: selectedAccount,
                  entryDate: _entryDate,
                  isDateLocked: isDateLocked,
                  batchLocked: batchLocked,
                  openingController: _openingController,
                  closingController: _closingController,
                  hasInvalidOpening: hasInvalidOpening,
                  hasInvalidClosing: hasInvalidClosing,
                  existingCountOnDate: existingCountOnDate,
                  members: metadata.members,
                  currentMemberId: me.id,
                  isHead: me.isHead,
                  selectedOwnerTab: _selectedOwnerTab ?? _jointTabKey,
                  attributedMemberId: _attributedMemberId,
                  onSelectOwnerTab: batchLocked
                      ? null
                      : (String tabKey) => _handleSelectOwnerTab(
                            tabKey,
                            liquidAccounts,
                            metadata,
                            me,
                          ),
                  onSelectAccount: batchLocked
                      ? null
                      : (FamilyAccount acc) =>
                          _handleSelectAccount(acc, metadata, me),
                  onPickDate: () =>
                      _pickDate(strings, metadata.maxLockedMonthEnd),
                  onChangedMember: batchLocked
                      ? null
                      : (String? id) =>
                          setState(() => _attributedMemberId = id),
                ),
                const SizedBox(height: 14),
                _Step2StatusHeroCard(
                  strings: strings,
                  locale: locale,
                  symbol: symbol,
                  calc: calc,
                  alreadyBalancedNoEntries: alreadyBalancedNoEntries,
                ),
                const SizedBox(height: 14),
                _Step3MissingTransactionsSection(
                  strings: strings,
                  locale: locale,
                  symbol: symbol,
                  items: _items,
                  postedClientTxIds: _postedClientTxIds,
                  hasExpenseCategories: expenseCats.isNotEmpty,
                  hasIncomeCategories: incomeCats.isNotEmpty,
                  onAddExpense: () => _openDraftItemSheet(
                    txKind: TxKind.expense,
                    categories: expenseCats,
                    currencySymbol: symbol,
                    locale: locale,
                    strings: strings,
                    currentRemainingPaisa: calc?.remainingDifferencePaisa,
                  ),
                  onAddIncome: () => _openDraftItemSheet(
                    txKind: TxKind.income,
                    categories: incomeCats,
                    currencySymbol: symbol,
                    locale: locale,
                    strings: strings,
                    currentRemainingPaisa: calc?.remainingDifferencePaisa,
                  ),
                  onEditItem: (int index, ReconciliationDraftItem item) =>
                      _openDraftItemSheet(
                    txKind: item.txKind,
                    categories: item.txKind == TxKind.income
                        ? incomeCats
                        : expenseCats,
                    currencySymbol: symbol,
                    locale: locale,
                    strings: strings,
                    currentRemainingPaisa: calc?.remainingDifferencePaisa,
                    existingItem: item,
                    existingIndex: index,
                  ),
                  onDeleteItem: (int index) {
                    setState(() {
                      _items.removeAt(index);
                    });
                  },
                ),
              ],
            ),
          ),
        ),
        _BottomReviewCtaBar(
          strings: strings,
          alreadyBalancedNoEntries: alreadyBalancedNoEntries,
          canReviewAndSave: canReviewAndSave,
          onReviewTap: () {
            if (!canReviewAndSave ||
                selectedAccount == null ||
                calc == null) {
              return;
            }
            _openConfirmSheet(
              membership: membership,
              cashAccount: selectedAccount,
              calc: calc,
              strings: strings,
              locale: locale,
            );
          },
        ),
      ],
    );
  }
}

class _Step1SetupCard extends StatelessWidget {
  const _Step1SetupCard({
    required this.strings,
    required this.locale,
    required this.symbol,
    required this.liquidAccounts,
    required this.selectedAccount,
    required this.entryDate,
    required this.isDateLocked,
    required this.batchLocked,
    required this.openingController,
    required this.closingController,
    required this.hasInvalidOpening,
    required this.hasInvalidClosing,
    required this.existingCountOnDate,
    required this.members,
    required this.currentMemberId,
    required this.isHead,
    required this.selectedOwnerTab,
    required this.attributedMemberId,
    required this.onSelectOwnerTab,
    required this.onSelectAccount,
    required this.onPickDate,
    required this.onChangedMember,
  });

  final AppStrings strings;
  final AppLocale locale;
  final String symbol;
  final List<FamilyAccount> liquidAccounts;
  final FamilyAccount? selectedAccount;
  final DateTime entryDate;
  final bool isDateLocked;
  final bool batchLocked;
  final TextEditingController openingController;
  final TextEditingController closingController;
  final bool hasInvalidOpening;
  final bool hasInvalidClosing;
  final int existingCountOnDate;
  final List<FamilyMember> members;
  final String currentMemberId;
  final bool isHead;
  final String selectedOwnerTab;
  final String? attributedMemberId;
  final ValueChanged<String>? onSelectOwnerTab;
  final ValueChanged<FamilyAccount>? onSelectAccount;
  final VoidCallback onPickDate;
  final ValueChanged<String?>? onChangedMember;

  static const String _jointTabKey = '__joint__';

  List<({String key, String name})> _buildOwnerTabs() {
    final bool bn = locale == AppLocale.bn;
    final Set<String> used = <String>{
      for (final FamilyAccount a in liquidAccounts)
        a.ownerMemberId ?? _jointTabKey,
    };
    final List<({String key, String name})> tabs = <({String key, String name})>[];
    if (used.contains(currentMemberId)) {
      final FamilyMember? self = members
          .where((FamilyMember m) => m.id == currentMemberId)
          .firstOrNull;
      tabs.add((
        key: currentMemberId,
        name: self?.displayName ?? (bn ? 'আমার' : 'Mine'),
      ));
    }
    for (final FamilyMember m in members) {
      if (m.id != currentMemberId && used.contains(m.id)) {
        tabs.add((key: m.id, name: m.displayName));
      }
    }
    for (final String id in used) {
      if (id != _jointTabKey && !tabs.any((t) => t.key == id)) {
        final String fallback = liquidAccounts
                .where((FamilyAccount a) => a.ownerMemberId == id)
                .firstOrNull
                ?.ownerDisplayName ??
            (bn ? 'অন্য সদস্য' : 'Other');
        tabs.add((key: id, name: fallback));
      }
    }
    if (used.contains(_jointTabKey)) {
      tabs.add((key: _jointTabKey, name: bn ? 'যৌথ' : 'Joint'));
    }
    return tabs;
  }

  IconData _iconForLiquidSubtype(AccountSubtype subtype) {
    switch (subtype) {
      case AccountSubtype.cash:
        return Icons.payments_outlined;
      case AccountSubtype.bank:
        return Icons.account_balance_rounded;
      case AccountSubtype.mfs:
        return Icons.phone_android_rounded;
      case AccountSubtype.savings:
      case AccountSubtype.fixedAsset:
      case AccountSubtype.preciousMetal:
      case AccountSubtype.landProperty:
      case AccountSubtype.loan:
      case AccountSubtype.creditCard:
      case AccountSubtype.receivable:
      case AccountSubtype.payable:
      case AccountSubtype.depositHeld:
      case AccountSubtype.systemEquity:
      case AccountSubtype.category:
        return Icons.account_balance_wallet_outlined;
    }
  }

  @override
  Widget build(BuildContext context) {
    final List<FamilyMember> memberOptions = members
        .where((FamilyMember m) => m.isActive || m.id == attributedMemberId)
        .toList();
    final String? effectiveMemberId =
        memberOptions.any((FamilyMember m) => m.id == attributedMemberId)
            ? attributedMemberId
            : memberOptions.firstOrNull?.id;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: AppTheme.elevatedCardDecoration(radius: 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  strings.reconcileStep1Title,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              const SizedBox(width: 8),
              InkWell(
                key: const Key('reconcile_date_button'),
                borderRadius: BorderRadius.circular(999),
                onTap: batchLocked ? null : onPickDate,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 11,
                    vertical: 7,
                  ),
                  decoration: BoxDecoration(
                    color: isDateLocked
                        ? AppColors.expenseSoft
                        : AppColors.surfaceMuted,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(
                      color: isDateLocked
                          ? AppColors.expenseRed
                          : AppColors.borderSubtle,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Icon(
                        Icons.calendar_today_rounded,
                        size: 14,
                        color: isDateLocked
                            ? AppColors.expenseRed
                            : AppColors.indigoStart,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        formatPlanningDate(entryDate, strings, locale),
                        style: TextStyle(
                          fontSize: AppText.label,
                          fontWeight: FontWeight.w600,
                          color: isDateLocked
                              ? AppColors.expenseRed
                              : AppColors.textPrimary,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            strings.reconcileSelectAccount,
            style: TextStyle(
              fontSize: AppText.label,
              fontWeight: FontWeight.w600,
              color: AppColors.textSecondary,
            ),
          ),
          const SizedBox(height: 8),
          if (liquidAccounts.isEmpty)
            PlanningInlineErrorBanner(message: strings.reconcileNoLiquidAccounts)
          else ...<Widget>[
            Builder(
              builder: (BuildContext context) {
                final List<({String key, String name})> ownerTabs =
                    _buildOwnerTabs();
                final String activeTab = ownerTabs.any(
                  (t) => t.key == selectedOwnerTab,
                )
                    ? selectedOwnerTab
                    : (ownerTabs.firstOrNull?.key ?? _jointTabKey);
                final List<FamilyAccount> shown = ownerTabs.length < 2
                    ? sortAccountsBankMfsCash(liquidAccounts)
                    : sortAccountsBankMfsCash(
                        liquidAccounts
                            .where(
                              (FamilyAccount a) =>
                                  (a.ownerMemberId ?? _jointTabKey) == activeTab,
                            )
                            .toList(),
                      );

                Widget buildOwnerPill(({String key, String name}) t) {
                  final bool isOn = t.key == activeTab;
                  return InkWell(
                    key: Key('reconcile_owner_tab_${t.key}'),
                    borderRadius: BorderRadius.circular(999),
                    onTap: onSelectOwnerTab == null
                        ? null
                        : () => onSelectOwnerTab!(t.key),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 140),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 7,
                      ),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: isOn ? AppColors.brandFill : Colors.transparent,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        t.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: AppText.label,
                          fontWeight: isOn ? FontWeight.w700 : FontWeight.w500,
                          color: isOn ? Colors.white : AppColors.textSecondary,
                        ),
                      ),
                    ),
                  );
                }

                Widget buildAccountCard(FamilyAccount acc) {
                  final bool selected = acc.id == selectedAccount?.id;
                  final Color accent = resolveAccountCardColor(acc);
                  final String balance = PaisaFormatter.format(
                    acc.balancePaisa,
                    symbol: symbol,
                    locale: locale,
                  );
                  return InkWell(
                    key: Key('reconcile_account_${acc.id}'),
                    borderRadius: BorderRadius.circular(14),
                    onTap: onSelectAccount == null
                        ? null
                        : () => onSelectAccount!(acc),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 140),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 9,
                      ),
                      decoration: BoxDecoration(
                        color: selected
                            ? accent
                            : accent.withValues(alpha: 0.08),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: selected
                              ? accent
                              : accent.withValues(alpha: 0.35),
                          width: selected ? 1.5 : 1,
                        ),
                      ),
                      child: Row(
                        children: <Widget>[
                          Container(
                            width: 4,
                            height: 28,
                            decoration: BoxDecoration(
                              color: selected
                                  ? Colors.white.withValues(alpha: 0.85)
                                  : accent,
                              borderRadius: BorderRadius.circular(999),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                                Text(
                                  acc.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: AppText.label,
                                    fontWeight: FontWeight.w700,
                                    color: selected
                                        ? Colors.white
                                        : AppColors.textPrimary,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Row(
                                  children: <Widget>[
                                    Icon(
                                      _iconForLiquidSubtype(acc.subtype),
                                      size: 12,
                                      color: selected
                                          ? Colors.white.withValues(alpha: 0.9)
                                          : accent,
                                    ),
                                    const SizedBox(width: 4),
                                    Expanded(
                                      child: Text(
                                        balance,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: AppText.small,
                                          fontWeight: FontWeight.w700,
                                          color: selected
                                              ? Colors.white
                                              : accent,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                          if (selected) ...<Widget>[
                            const SizedBox(width: 4),
                            const Icon(
                              Icons.check_circle_rounded,
                              size: 16,
                              color: Colors.white,
                            ),
                          ],
                        ],
                      ),
                    ),
                  );
                }

                final List<Widget> gridRows = <Widget>[];
                for (int i = 0; i < shown.length; i += 2) {
                  final FamilyAccount left = shown[i];
                  final FamilyAccount? right =
                      i + 1 < shown.length ? shown[i + 1] : null;
                  gridRows.add(
                    Padding(
                      padding: EdgeInsets.only(
                        bottom: i + 2 < shown.length ? 8 : 0,
                      ),
                      child: Row(
                        children: <Widget>[
                          Expanded(child: buildAccountCard(left)),
                          const SizedBox(width: 8),
                          Expanded(
                            child: right != null
                                ? buildAccountCard(right)
                                : const SizedBox.shrink(),
                          ),
                        ],
                      ),
                    ),
                  );
                }

                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    if (ownerTabs.length > 1) ...<Widget>[
                      Container(
                        padding: const EdgeInsets.all(3),
                        decoration: BoxDecoration(
                          color: AppColors.surfaceMuted,
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(color: AppColors.borderSubtle),
                        ),
                        child: ownerTabs.length <= 3
                            ? Row(
                                children: <Widget>[
                                  for (final ({String key, String name}) t
                                      in ownerTabs)
                                    Expanded(child: buildOwnerPill(t)),
                                ],
                              )
                            : SingleChildScrollView(
                                scrollDirection: Axis.horizontal,
                                child: Row(
                                  children: <Widget>[
                                    for (final ({String key, String name}) t
                                        in ownerTabs)
                                      buildOwnerPill(t),
                                  ],
                                ),
                              ),
                      ),
                      const SizedBox(height: 10),
                    ],
                    ...gridRows,
                  ],
                );
              },
            ),
            if (selectedAccount != null) ...<Widget>[
              const SizedBox(height: 6),
              Text(
                '${strings.reconcileLedgerBalanceHint}: ${PaisaFormatter.format(selectedAccount!.balancePaisa, symbol: symbol, locale: locale)}',
                style: TextStyle(
                  fontSize: AppText.small,
                  fontWeight: FontWeight.w500,
                  color: AppColors.textSecondary,
                ),
              ),
            ],
          ],
          if (isHead && memberOptions.length > 1) ...<Widget>[
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              key: const Key('reconcile_attributed_member_dropdown'),
              initialValue: effectiveMemberId,
              isExpanded: true,
              decoration: InputDecoration(
                labelText: strings.attributedToLabel,
                prefixIcon: const Icon(Icons.person_outline_rounded, size: 18),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
              ),
              items: memberOptions
                  .map(
                    (FamilyMember m) => DropdownMenuItem<String>(
                      value: m.id,
                      child: Text(
                        m.isActive
                            ? m.displayName
                            : '${m.displayName} ${strings.formerMemberTag}',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  )
                  .toList(),
              onChanged: onChangedMember,
            ),
          ],
          const SizedBox(height: 14),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Expanded(
                child: _BalanceInputColumn(
                  label: strings.reconcileOpeningBalance,
                  fieldKey: const Key('reconcile_opening_input'),
                  controller: openingController,
                  symbol: symbol,
                  locale: locale,
                  enabled: !batchLocked,
                  errorText:
                      hasInvalidOpening ? strings.reconcileInvalidAmount : null,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _BalanceInputColumn(
                  label: strings.reconcileClosingBalance,
                  fieldKey: const Key('reconcile_closing_input'),
                  controller: closingController,
                  symbol: symbol,
                  locale: locale,
                  enabled: !batchLocked,
                  errorText:
                      hasInvalidClosing ? strings.reconcileInvalidAmount : null,
                ),
              ),
            ],
          ),
          if (isDateLocked) ...<Widget>[
            const SizedBox(height: 12),
            PlanningInlineErrorBanner(
              message: strings.reconcileLockedDateWarning,
            ),
          ],
          if (batchLocked) ...<Widget>[
            const SizedBox(height: 12),
            _SubtleInfoPill(
              icon: Icons.lock_clock_rounded,
              color: AppColors.warningText,
              background: AppColors.warningSoft,
              message: strings.reconcilePartialSaveLockHint,
            ),
          ],
          if (existingCountOnDate > 0 && selectedAccount != null) ...<Widget>[
            const SizedBox(height: 10),
            _SubtleInfoPill(
              key: const Key('reconcile_existing_entries_pill'),
              icon: Icons.info_outline_rounded,
              color: AppColors.royalBlue,
              background: AppColors.transferSoft,
              message: strings.reconcileExistingEntriesNotice(
                existingCountOnDate,
                selectedAccount!.name,
                locale,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _BalanceInputColumn extends StatelessWidget {
  const _BalanceInputColumn({
    required this.label,
    required this.fieldKey,
    required this.controller,
    required this.symbol,
    required this.locale,
    required this.enabled,
    this.errorText,
  });

  final String label;
  final Key fieldKey;
  final TextEditingController controller;
  final String symbol;
  final AppLocale locale;
  final bool enabled;
  final String? errorText;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: AppText.label,
            fontWeight: FontWeight.w600,
            color: AppColors.textSecondary,
          ),
        ),
        const SizedBox(height: 6),
        TextField(
          key: fieldKey,
          controller: controller,
          enabled: enabled,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          style: TextStyle(
            fontSize: AppText.title,
            fontWeight: FontWeight.w700,
            color: AppColors.textPrimary,
          ),
          decoration: InputDecoration(
            suffixIcon: enabled ? CalculatorButton(controller: controller) : null,
            prefixText: '$symbol ',
            prefixStyle: TextStyle(
              fontSize: AppText.title,
              fontWeight: FontWeight.w700,
              color: AppColors.indigoStart,
            ),
            hintText: PaisaFormatter.toLocalizedDigits('0', locale),
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 12,
              vertical: 12,
            ),
          ),
        ),
        if (errorText != null) ...<Widget>[
          const SizedBox(height: 4),
          Text(
            errorText!,
            style: TextStyle(
              fontSize: AppText.caption,
              fontWeight: FontWeight.w600,
              color: AppColors.expenseRed,
            ),
          ),
        ],
      ],
    );
  }
}

class _Step2StatusHeroCard extends StatelessWidget {
  const _Step2StatusHeroCard({
    required this.strings,
    required this.locale,
    required this.symbol,
    required this.calc,
    required this.alreadyBalancedNoEntries,
  });

  final AppStrings strings;
  final AppLocale locale;
  final String symbol;
  final ReconciliationCalculation? calc;
  final bool alreadyBalancedNoEntries;

  @override
  Widget build(BuildContext context) {
    final ReconciliationCalculation? current = calc;

    final ({
      Color bg,
      Color border,
      Color fg,
      IconData icon,
      String message,
      String amountText,
    }) badge = _resolveBadgeStyle(current);

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: AppTheme.elevatedCardDecoration(radius: 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Text(
            strings.reconcileStep2Title,
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 12),
          Row(
            children: <Widget>[
              Expanded(
                child: _MetricTile(
                  label: strings.reconcileExpectedMovement,
                  value: current == null
                      ? '—'
                      : PaisaFormatter.format(
                          current.expectedNetMovementPaisa,
                          symbol: symbol,
                          locale: locale,
                          showSign: true,
                        ),
                  valueColor: current == null
                      ? AppColors.textSecondary
                      : (current.expectedNetMovementPaisa > 0
                          ? AppColors.incomeGreen
                          : (current.expectedNetMovementPaisa < 0
                              ? AppColors.expenseRed
                              : AppColors.textPrimary)),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _MetricTile(
                  label: strings.reconcileCalculatedClosing,
                  value: current == null
                      ? '—'
                      : PaisaFormatter.format(
                          current.calculatedClosingPaisa,
                          symbol: symbol,
                          locale: locale,
                        ),
                  valueColor: AppColors.textPrimary,
                ),
              ),
            ],
          ),
          if (current != null &&
              (current.totalAddedIncomePaisa > 0 ||
                  current.totalAddedExpensePaisa > 0)) ...<Widget>[
            const SizedBox(height: 10),
            Row(
              children: <Widget>[
                Expanded(
                  child: _MetricTile(
                    label: strings.reconcileAddedIncome,
                    value: PaisaFormatter.format(
                      current.totalAddedIncomePaisa,
                      symbol: symbol,
                      locale: locale,
                      showSign: current.totalAddedIncomePaisa > 0,
                    ),
                    valueColor: AppColors.incomeGreen,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _MetricTile(
                    label: strings.reconcileAddedExpense,
                    value: current.totalAddedExpensePaisa > 0
                        ? '-${PaisaFormatter.format(current.totalAddedExpensePaisa, symbol: symbol, locale: locale)}'
                        : PaisaFormatter.format(
                            0,
                            symbol: symbol,
                            locale: locale,
                          ),
                    valueColor: AppColors.expenseRed,
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: 12),
          Container(
            key: const Key('reconcile_remaining_badge'),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: badge.bg,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: badge.border),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Icon(badge.icon, color: badge.fg, size: 18),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        strings.reconcileRemainingLabel,
                        style: TextStyle(
                          fontSize: AppText.small,
                          fontWeight: FontWeight.w600,
                          color: badge.fg,
                        ),
                      ),
                    ),
                    if (badge.amountText.isNotEmpty) ...<Widget>[
                      const SizedBox(width: 8),
                      Text(
                        badge.amountText,
                        style: TextStyle(
                          fontSize: AppText.title,
                          fontWeight: FontWeight.w800,
                          color: badge.fg,
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 5),
                Text(
                  badge.message,
                  style: TextStyle(
                    fontSize: AppText.label,
                    fontWeight: FontWeight.w600,
                    color: badge.fg,
                  ),
                ),
              ],
            ),
          ),
          if (alreadyBalancedNoEntries) ...<Widget>[
            const SizedBox(height: 10),
            _SubtleInfoPill(
              key: const Key('reconcile_already_balanced_pill'),
              icon: Icons.check_circle_outline_rounded,
              color: AppColors.incomeGreen,
              background: AppColors.incomeSoft,
              message: strings.reconcileAlreadyBalancedMessage,
            ),
          ],
        ],
      ),
    );
  }

  ({
    Color bg,
    Color border,
    Color fg,
    IconData icon,
    String message,
    String amountText,
  }) _resolveBadgeStyle(ReconciliationCalculation? current) {
    if (current == null) {
      return (
        bg: AppColors.surfaceMuted,
        border: AppColors.borderSubtle,
        fg: AppColors.textSecondary,
        icon: Icons.calculate_outlined,
        message: strings.reconcileEnterBalancesHint,
        amountText: '',
      );
    }
    if (current.isReconciled) {
      return (
        bg: AppColors.incomeSoft,
        border: AppColors.incomeLine.withValues(alpha: 0.45),
        fg: AppColors.incomeGreen,
        icon: Icons.check_circle_rounded,
        message: strings.reconcileBalancedBadge,
        amountText: PaisaFormatter.format(0, symbol: symbol, locale: locale),
      );
    }
    if (current.hasUnexplainedShortage) {
      final String formatted = PaisaFormatter.format(
        current.remainingDifferencePaisa,
        symbol: symbol,
        locale: locale,
      );
      return (
        bg: AppColors.expenseSoft,
        border: AppColors.expenseRed.withValues(alpha: 0.45),
        fg: AppColors.expenseRed,
        icon: Icons.warning_rounded,
        message: strings.reconcileShortageBadge(formatted),
        amountText: formatted,
      );
    }
    final String formatted = PaisaFormatter.format(
      current.remainingDifferencePaisa,
      symbol: symbol,
      locale: locale,
      showSign: true,
    );
    return (
      bg: AppColors.warningSoft,
      border: AppColors.warningLine.withValues(alpha: 0.5),
      fg: AppColors.warningText,
      icon: Icons.info_rounded,
      message: strings.reconcileSurplusBadge(formatted),
      amountText: formatted,
    );
  }
}

class _MetricTile extends StatelessWidget {
  const _MetricTile({
    required this.label,
    required this.value,
    required this.valueColor,
  });

  final String label;
  final String value;
  final Color valueColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: AppColors.surfaceMuted,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            label,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: AppText.small,
              fontWeight: FontWeight.w500,
              color: AppColors.textSecondary,
            ),
          ),
          const SizedBox(height: 4),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              value,
              style: TextStyle(
                fontSize: AppText.title,
                fontWeight: FontWeight.w700,
                color: valueColor,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Step3MissingTransactionsSection extends StatelessWidget {
  const _Step3MissingTransactionsSection({
    required this.strings,
    required this.locale,
    required this.symbol,
    required this.items,
    required this.postedClientTxIds,
    required this.hasExpenseCategories,
    required this.hasIncomeCategories,
    required this.onAddExpense,
    required this.onAddIncome,
    required this.onEditItem,
    required this.onDeleteItem,
  });

  final AppStrings strings;
  final AppLocale locale;
  final String symbol;
  final List<ReconciliationDraftItem> items;
  final Set<String> postedClientTxIds;
  final bool hasExpenseCategories;
  final bool hasIncomeCategories;
  final VoidCallback onAddExpense;
  final VoidCallback onAddIncome;
  final void Function(int index, ReconciliationDraftItem item) onEditItem;
  final ValueChanged<int> onDeleteItem;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Row(
          children: <Widget>[
            Expanded(
              child: Text(
                strings.reconcileStep3Title,
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            if (items.isNotEmpty)
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 9,
                  vertical: 3,
                ),
                decoration: BoxDecoration(
                  color: AppColors.indigoStart.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  PaisaFormatter.toLocalizedDigits(
                    items.length.toString(),
                    locale,
                  ),
                  style: TextStyle(
                    fontSize: AppText.small,
                    fontWeight: FontWeight.w700,
                    color: AppColors.indigoStart,
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: <Widget>[
            Expanded(
              child: OutlinedButton(
                key: const Key('reconcile_add_expense_btn'),
                onPressed: hasExpenseCategories ? onAddExpense : null,
                style: OutlinedButton.styleFrom(
                  backgroundColor: AppColors.expenseSoft.withValues(alpha: 0.55),
                  foregroundColor: AppColors.expenseRed,
                  side: BorderSide(
                    color: AppColors.expenseRed.withValues(alpha: 0.35),
                  ),
                  minimumSize: const Size(0, 46),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    strings.reconcileAddExpense,
                    style: const TextStyle(
                      fontSize: AppText.body,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: OutlinedButton(
                key: const Key('reconcile_add_income_btn'),
                onPressed: hasIncomeCategories ? onAddIncome : null,
                style: OutlinedButton.styleFrom(
                  backgroundColor: AppColors.incomeSoft.withValues(alpha: 0.6),
                  foregroundColor: AppColors.incomeGreen,
                  side: BorderSide(
                    color: AppColors.incomeGreen.withValues(alpha: 0.35),
                  ),
                  minimumSize: const Size(0, 46),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    strings.reconcileAddIncome,
                    style: const TextStyle(
                      fontSize: AppText.body,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (items.isEmpty)
          Container(
            padding: const EdgeInsets.all(20),
            decoration: AppTheme.elevatedCardDecoration(radius: 22),
            child: Column(
              children: <Widget>[
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: AppColors.indigoStart.withValues(alpha: 0.1),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    Icons.playlist_add_check_rounded,
                    color: AppColors.indigoStart,
                    size: 22,
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  strings.reconcileNoItemsYet,
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
              ],
            ),
          )
        else
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            decoration: AppTheme.elevatedCardDecoration(radius: 22),
            child: Column(
              children: List<Widget>.generate(items.length, (int index) {
                final ReconciliationDraftItem item = items[index];
                final bool alreadyPosted =
                    postedClientTxIds.contains(item.clientTxId);
                return Column(
                  children: <Widget>[
                    _DraftItemTile(
                      item: item,
                      symbol: symbol,
                      locale: locale,
                      strings: strings,
                      alreadyPosted: alreadyPosted,
                      onEdit: alreadyPosted
                          ? null
                          : () => onEditItem(index, item),
                      onDelete:
                          alreadyPosted ? null : () => onDeleteItem(index),
                    ),
                    if (index < items.length - 1) const Divider(height: 1),
                  ],
                );
              }),
            ),
          ),
      ],
    );
  }
}

class _DraftItemTile extends StatelessWidget {
  const _DraftItemTile({
    required this.item,
    required this.symbol,
    required this.locale,
    required this.strings,
    required this.alreadyPosted,
    required this.onEdit,
    required this.onDelete,
  });

  final ReconciliationDraftItem item;
  final String symbol;
  final AppLocale locale;
  final AppStrings strings;
  final bool alreadyPosted;
  final VoidCallback? onEdit;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final bool isIncome = item.txKind == TxKind.income;
    final AccountType accountType =
        isIncome ? AccountType.income : AccountType.expense;
    final IconData icon = iconForSubCategory(
      name: item.categoryName,
      group: item.categoryGroup,
      accountType: accountType,
    );
    final Color catColor = colorForSubCategory(
      name: item.categoryName,
      group: item.categoryGroup,
      accountType: accountType,
    );
    final String baseAmount = PaisaFormatter.format(
      item.amountPaisa,
      symbol: symbol,
      locale: locale,
    );
    final String signedAmount = isIncome ? '+$baseAmount' : '-$baseAmount';
    final Color amountColor =
        isIncome ? AppColors.incomeGreen : AppColors.expenseRed;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: <Widget>[
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: catColor.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(icon, color: catColor, size: 19),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  item.categoryName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: AppText.body,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textPrimary,
                  ),
                ),
                const SizedBox(height: 2),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: <Widget>[
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 1.5,
                      ),
                      decoration: BoxDecoration(
                        color: isIncome
                            ? AppColors.incomeSoft
                            : AppColors.expenseSoft,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        isIncome ? strings.filterIncome : strings.filterExpense,
                        style: TextStyle(
                          fontSize: AppText.caption,
                          fontWeight: FontWeight.w700,
                          color: amountColor,
                        ),
                      ),
                    ),
                    if (alreadyPosted)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 1.5,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.incomeSoft,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          strings.reconcilePostedTag,
                          style: TextStyle(
                            fontSize: AppText.caption,
                            fontWeight: FontWeight.w700,
                            color: AppColors.incomeGreen,
                          ),
                        ),
                      ),
                    if (item.description.trim().isNotEmpty)
                      Text(
                        item.description.trim(),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: AppText.small,
                          color: AppColors.textSecondary,
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 6),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: <Widget>[
              Text(
                signedAmount,
                style: TextStyle(
                  fontSize: AppText.body,
                  fontWeight: FontWeight.w700,
                  color: amountColor,
                ),
              ),
              if (!alreadyPosted)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    IconButton(
                      key: Key('reconcile_edit_item_${item.clientTxId}'),
                      visualDensity: VisualDensity.compact,
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(
                        minWidth: 28,
                        minHeight: 28,
                      ),
                      tooltip: strings.edit,
                      onPressed: onEdit,
                      icon: Icon(
                        Icons.edit_outlined,
                        size: 17,
                        color: AppColors.textSecondary,
                      ),
                    ),
                    IconButton(
                      key: Key('reconcile_delete_item_${item.clientTxId}'),
                      visualDensity: VisualDensity.compact,
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(
                        minWidth: 28,
                        minHeight: 28,
                      ),
                      tooltip: strings.cancel,
                      onPressed: onDelete,
                      icon: Icon(
                        Icons.delete_outline_rounded,
                        size: 17,
                        color: AppColors.expenseRed,
                      ),
                    ),
                  ],
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _BottomReviewCtaBar extends StatelessWidget {
  const _BottomReviewCtaBar({
    required this.strings,
    required this.alreadyBalancedNoEntries,
    required this.canReviewAndSave,
    required this.onReviewTap,
  });

  final AppStrings strings;
  final bool alreadyBalancedNoEntries;
  final bool canReviewAndSave;
  final VoidCallback onReviewTap;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
      decoration: BoxDecoration(
        color: AppColors.cardWhite,
        border: Border(top: BorderSide(color: AppColors.borderSubtle)),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: AppColors.navyHeader.withValues(alpha: 0.05),
            blurRadius: 16,
            offset: const Offset(0, -4),
          ),
        ],
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            if (alreadyBalancedNoEntries) ...<Widget>[
              Text(
                strings.reconcileAlreadyBalancedMessage,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: AppText.small,
                  fontWeight: FontWeight.w600,
                  color: AppColors.incomeGreen,
                ),
              ),
              const SizedBox(height: 6),
            ],
            FilledButton(
              key: const Key('reconcile_review_btn'),
              onPressed: canReviewAndSave ? onReviewTap : null,
              child: Text(strings.reconcileReviewAndSave),
            ),
          ],
        ),
      ),
    );
  }
}

class _SubtleInfoPill extends StatelessWidget {
  const _SubtleInfoPill({
    super.key,
    required this.icon,
    required this.color,
    required this.background,
    required this.message,
  });

  final IconData icon;
  final Color color;
  final Color background;
  final String message;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Icon(icon, size: 16, color: color),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: TextStyle(
                fontSize: AppText.small,
                fontWeight: FontWeight.w600,
                color: color,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ReconciliationDraftItemSheet extends StatefulWidget {
  const _ReconciliationDraftItemSheet({
    required this.txKind,
    required this.categories,
    required this.currencySymbol,
    required this.locale,
    required this.strings,
    required this.effectiveRemainingPaisa,
    this.existingItem,
  });

  final TxKind txKind;
  final List<FamilyAccount> categories;
  final String currencySymbol;
  final AppLocale locale;
  final AppStrings strings;
  final int? effectiveRemainingPaisa;
  final ReconciliationDraftItem? existingItem;

  @override
  State<_ReconciliationDraftItemSheet> createState() =>
      _ReconciliationDraftItemSheetState();
}

class _ReconciliationDraftItemSheetState
    extends State<_ReconciliationDraftItemSheet> {
  static const Uuid _uuid = Uuid();

  late final String _clientTxId;
  late final TextEditingController _amountController;
  late final TextEditingController _noteController;

  FamilyAccount? _selectedCategory;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    final ReconciliationDraftItem? existing = widget.existingItem;
    _clientTxId = existing?.clientTxId ?? _uuid.v4();
    _amountController = TextEditingController(
      text: existing != null
          ? PaisaFormatter.toLocalizedDigits(
              formatEditablePaisa(existing.amountPaisa),
              widget.locale,
            )
          : '',
    );
    _noteController = TextEditingController(text: existing?.description ?? '');
    if (existing != null) {
      _selectedCategory = widget.categories
          .where((FamilyAccount c) => c.id == existing.categoryAccountId)
          .firstOrNull;
    }
  }

  @override
  void dispose() {
    _amountController.dispose();
    _noteController.dispose();
    super.dispose();
  }

  int? _relevantFillAmountPaisa() {
    final int? remaining = widget.effectiveRemainingPaisa;
    if (remaining == null || remaining == 0) {
      return null;
    }
    if (widget.txKind == TxKind.expense && remaining < 0) {
      return remaining.abs();
    }
    if (widget.txKind == TxKind.income && remaining > 0) {
      return remaining;
    }
    return null;
  }

  Future<void> _pickCategory() async {
    final AccountType accountType = widget.txKind == TxKind.income
        ? AccountType.income
        : AccountType.expense;
    final FamilyAccount? picked = await showGroupedCategoryPicker(
      context,
      categories: widget.categories,
      selectedCategoryId: _selectedCategory?.id,
      locale: widget.locale,
      accountType: accountType,
    );
    if (picked != null && mounted) {
      setState(() {
        _selectedCategory = picked;
        _errorMessage = null;
      });
    }
  }

  void _saveItem() {
    final FamilyAccount? category = _selectedCategory;
    if (category == null) {
      setState(() => _errorMessage = widget.strings.reconcileSelectCategoryError);
      return;
    }
    final int? amountPaisa = PaisaFormatter.parseToPaisa(_amountController.text);
    if (amountPaisa == null || amountPaisa <= 0) {
      setState(() => _errorMessage = widget.strings.reconcilePositiveAmountError);
      return;
    }

    Navigator.of(context).pop(
      ReconciliationDraftItem(
        clientTxId: _clientTxId,
        txKind: widget.txKind,
        categoryAccountId: category.id,
        categoryName: category.name,
        categoryGroup: category.categoryGroup,
        amountPaisa: amountPaisa,
        description: _noteController.text.trim(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bool isIncome = widget.txKind == TxKind.income;
    final bool isEditing = widget.existingItem != null;
    final String title = isIncome
        ? (isEditing
            ? widget.strings.reconcileEditIncomeTitle
            : widget.strings.reconcileAddIncomeTitle)
        : (isEditing
            ? widget.strings.reconcileEditExpenseTitle
            : widget.strings.reconcileAddExpenseTitle);

    final int? fillPaisa = _relevantFillAmountPaisa();

    return PlanningSheetShell(
      title: title,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Text(
            widget.strings.categoryLabel,
            style: TextStyle(
              fontSize: AppText.label,
              fontWeight: FontWeight.w600,
              color: AppColors.textSecondary,
            ),
          ),
          const SizedBox(height: 6),
          GroupedCategorySelectorField(
            key: const Key('reconcile_item_category_selector'),
            selectedCategory: _selectedCategory,
            locale: widget.locale,
            accountType:
                isIncome ? AccountType.income : AccountType.expense,
            onTap: _pickCategory,
          ),
          const SizedBox(height: 12),
          Text(
            widget.strings.amountLabel,
            style: TextStyle(
              fontSize: AppText.label,
              fontWeight: FontWeight.w600,
              color: AppColors.textSecondary,
            ),
          ),
          const SizedBox(height: 6),
          TextField(
            key: const Key('reconcile_item_amount_input'),
            controller: _amountController,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            style: TextStyle(
              fontSize: AppText.heading,
              fontWeight: FontWeight.w700,
              color: AppColors.textPrimary,
            ),
            decoration: InputDecoration(
              suffixIcon: CalculatorButton(controller: _amountController),
              prefixText: '${widget.currencySymbol} ',
              prefixStyle: TextStyle(
                fontSize: AppText.heading,
                fontWeight: FontWeight.w700,
                color: AppColors.indigoStart,
              ),
              hintText: PaisaFormatter.toLocalizedDigits('0', widget.locale),
            ),
          ),
          if (fillPaisa != null && fillPaisa > 0) ...<Widget>[
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: ActionChip(
                key: const Key('reconcile_fill_remaining_btn'),
                visualDensity: VisualDensity.compact,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                avatar: Icon(
                  Icons.auto_fix_high_rounded,
                  size: 15,
                  color: AppColors.indigoStart,
                ),
                backgroundColor: AppColors.indigoStart.withValues(alpha: 0.08),
                side: BorderSide(
                  color: AppColors.indigoStart.withValues(alpha: 0.24),
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(999),
                ),
                label: Text(
                  widget.strings.reconcileFillRemaining(
                    PaisaFormatter.format(
                      fillPaisa,
                      symbol: widget.currencySymbol,
                      locale: widget.locale,
                    ),
                  ),
                  style: TextStyle(
                    fontSize: AppText.small,
                    fontWeight: FontWeight.w600,
                    color: AppColors.indigoStart,
                  ),
                ),
                onPressed: () {
                  setState(() {
                    _amountController.text = PaisaFormatter.toLocalizedDigits(
                      formatEditablePaisa(fillPaisa),
                      widget.locale,
                    );
                    _errorMessage = null;
                  });
                },
              ),
            ),
          ],
          const SizedBox(height: 12),
          TextField(
            key: const Key('reconcile_item_note_input'),
            controller: _noteController,
            textInputAction: TextInputAction.done,
            decoration: InputDecoration(
              hintText: widget.strings.noteLabel,
              prefixIcon: const Icon(Icons.notes_rounded, size: 18),
            ),
          ),
          if (_errorMessage != null) ...<Widget>[
            const SizedBox(height: 12),
            PlanningInlineErrorBanner(message: _errorMessage!),
          ],
          const SizedBox(height: 16),
          FilledButton(
            key: const Key('reconcile_item_save_btn'),
            onPressed: _saveItem,
            child: Text(widget.strings.save),
          ),
        ],
      ),
    );
  }
}

class _ReconciliationConfirmSheet extends ConsumerStatefulWidget {
  const _ReconciliationConfirmSheet({
    required this.familyId,
    required this.entryDate,
    required this.cashAccount,
    required this.attributedMemberId,
    required this.calc,
    required this.items,
    required this.postedClientTxIds,
    required this.onItemPosted,
    required this.currencySymbol,
    required this.locale,
    required this.strings,
  });

  final String familyId;
  final DateTime entryDate;
  final FamilyAccount cashAccount;
  final String? attributedMemberId;
  final ReconciliationCalculation calc;
  final List<ReconciliationDraftItem> items;
  final Set<String> postedClientTxIds;
  final ValueChanged<String> onItemPosted;
  final String currencySymbol;
  final AppLocale locale;
  final AppStrings strings;

  @override
  ConsumerState<_ReconciliationConfirmSheet> createState() =>
      _ReconciliationConfirmSheetState();
}

class _ReconciliationConfirmSheetState
    extends ConsumerState<_ReconciliationConfirmSheet> {
  bool _isSaving = false;
  String? _errorMessage;

  String _mapError(Object error) {
    final String msg =
        error is PostgrestException ? error.message : error.toString();
    if (msg.contains('MONTH_LOCKED')) {
      return widget.strings.reconcileLockedDateWarning;
    }
    if (msg.contains('FORBIDDEN_')) {
      return widget.strings.isBengali
          ? 'এই অ্যাকাউন্টে এন্ট্রি করার অনুমতি নেই'
          : 'You do not have permission for this account';
    }
    if (msg.contains('ACCOUNT_ARCHIVED')) {
      return widget.strings.isBengali
          ? 'নির্বাচিত অ্যাকাউন্ট বা ক্যাটাগরি আর্কাইভ করা হয়েছে'
          : 'Selected account or category is archived';
    }
    return widget.strings.genericError;
  }

  Future<void> _confirmAndSave() async {
    if (_isSaving) {
      return;
    }
    setState(() {
      _isSaving = true;
      _errorMessage = null;
    });

    final TransactionsRepository repository =
        ref.read(transactionsRepositoryProvider);

    try {
      for (final ReconciliationDraftItem item in widget.items) {
        if (widget.postedClientTxIds.contains(item.clientTxId)) {
          continue;
        }
        final PostTransactionRequest request = buildReconciliationPostRequest(
          familyId: widget.familyId,
          entryDate: widget.entryDate,
          cashAccountId: widget.cashAccount.id,
          item: item,
          attributedMemberId: widget.attributedMemberId,
        );
        await repository.postTransaction(request);
        widget.onItemPosted(item.clientTxId);
        if (mounted) {
          setState(() {});
        }
      }

      ref.invalidate(dashboardSummaryProvider);
      ref.invalidate(transactionsListProvider);
      ref.invalidate(familyLedgerMetadataProvider);
      ref.invalidate(monthlyReportProvider);
      ref.invalidate(periodReportProvider);
      ref.invalidate(monthlyBudgetsProvider);
      ref.invalidate(projectsOverviewProvider);
      ref.invalidate(_reconciliationMonthEntriesProvider);

      if (mounted) {
        Navigator.of(context).pop(true);
      }
    } catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _isSaving = false;
        _errorMessage = _mapError(error);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    String fmt(int paisa, {bool showSign = false}) => PaisaFormatter.format(
          paisa,
          symbol: widget.currencySymbol,
          locale: widget.locale,
          showSign: showSign,
        );

    final int postedCount = widget.items
        .where(
          (ReconciliationDraftItem item) =>
              widget.postedClientTxIds.contains(item.clientTxId),
        )
        .length;

    final double maxHeight = MediaQuery.sizeOf(context).height * 0.90;
    final double viewInsetsBottom = MediaQuery.viewInsetsOf(context).bottom;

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
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 10, 12, 8),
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
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                                Text(
                                  widget.strings.reconcileSummaryTitle,
                                  style: Theme.of(context).textTheme.titleLarge,
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  widget.strings.reconcileSummarySubtitle,
                                  style: Theme.of(context).textTheme.bodyMedium,
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            onPressed: _isSaving
                                ? null
                                : () => Navigator.of(context).pop(),
                            icon: const Icon(Icons.close_rounded),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                Flexible(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: AppColors.surfaceMuted,
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(color: AppColors.borderSubtle),
                          ),
                          child: Column(
                            children: <Widget>[
                              _SummaryRow(
                                label: widget.strings.accountLabel,
                                value: widget.cashAccount.name,
                              ),
                              const SizedBox(height: 6),
                              _SummaryRow(
                                label: widget.strings.dateLabel,
                                value: formatPlanningDate(
                                  widget.entryDate,
                                  widget.strings,
                                  widget.locale,
                                ),
                              ),
                              const Divider(height: 16),
                              _SummaryRow(
                                label: widget.strings.reconcileOpeningBalance,
                                value: fmt(widget.calc.openingPaisa),
                              ),
                              const SizedBox(height: 6),
                              _SummaryRow(
                                label: widget.strings.reconcileAddedIncome,
                                value: fmt(
                                  widget.calc.totalAddedIncomePaisa,
                                  showSign:
                                      widget.calc.totalAddedIncomePaisa > 0,
                                ),
                                valueColor: AppColors.incomeGreen,
                              ),
                              const SizedBox(height: 6),
                              _SummaryRow(
                                label: widget.strings.reconcileAddedExpense,
                                value: widget.calc.totalAddedExpensePaisa > 0
                                    ? '-${fmt(widget.calc.totalAddedExpensePaisa)}'
                                    : fmt(0),
                                valueColor: AppColors.expenseRed,
                              ),
                              const Divider(height: 16),
                              _SummaryRow(
                                label:
                                    '${widget.strings.reconcileCalculatedClosing} = ${widget.strings.reconcileActualClosing}',
                                value:
                                    '${fmt(widget.calc.calculatedClosingPaisa)} = ${fmt(widget.calc.closingPaisa)} ✓',
                                valueColor: AppColors.incomeGreen,
                                bold: true,
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 14),
                        Text(
                          widget.strings.reconcileEntriesCountLabel(
                            widget.items.length,
                            widget.locale,
                          ),
                          style: TextStyle(
                            fontSize: AppText.label,
                            fontWeight: FontWeight.w700,
                            color: AppColors.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: AppColors.surfaceMuted,
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(color: AppColors.borderSubtle),
                          ),
                          child: Column(
                            children: List<Widget>.generate(
                              widget.items.length,
                              (int index) {
                                final ReconciliationDraftItem item =
                                    widget.items[index];
                                final bool isIncome =
                                    item.txKind == TxKind.income;
                                final AccountType accType = isIncome
                                    ? AccountType.income
                                    : AccountType.expense;
                                final IconData icon = iconForSubCategory(
                                  name: item.categoryName,
                                  group: item.categoryGroup,
                                  accountType: accType,
                                );
                                final Color color = colorForSubCategory(
                                  name: item.categoryName,
                                  group: item.categoryGroup,
                                  accountType: accType,
                                );
                                final bool alreadyPosted = widget
                                    .postedClientTxIds
                                    .contains(item.clientTxId);
                                final String amountText = isIncome
                                    ? '+${fmt(item.amountPaisa)}'
                                    : '-${fmt(item.amountPaisa)}';

                                return Column(
                                  children: <Widget>[
                                    Padding(
                                      padding: const EdgeInsets.symmetric(
                                        vertical: 8,
                                      ),
                                      child: Row(
                                        children: <Widget>[
                                          Container(
                                            width: 32,
                                            height: 32,
                                            decoration: BoxDecoration(
                                              color: color.withValues(
                                                alpha: 0.14,
                                              ),
                                              borderRadius:
                                                  BorderRadius.circular(9),
                                            ),
                                            child: Icon(
                                              icon,
                                              color: color,
                                              size: 16,
                                            ),
                                          ),
                                          const SizedBox(width: 10),
                                          Expanded(
                                            child: Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              children: <Widget>[
                                                Text(
                                                  item.categoryName,
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: TextStyle(
                                                    fontSize: AppText.body,
                                                    fontWeight: FontWeight.w600,
                                                    color: AppColors.textPrimary,
                                                  ),
                                                ),
                                                if (item.description
                                                        .trim()
                                                        .isNotEmpty ||
                                                    alreadyPosted)
                                                  Text(
                                                    <String>[
                                                      if (alreadyPosted)
                                                        widget.strings
                                                            .reconcilePostedTag,
                                                      if (item.description
                                                          .trim()
                                                          .isNotEmpty)
                                                        item.description.trim(),
                                                    ].join(' · '),
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: TextStyle(
                                                      fontSize: AppText.small,
                                                      fontWeight: alreadyPosted
                                                          ? FontWeight.w600
                                                          : FontWeight.w400,
                                                      color: alreadyPosted
                                                          ? const Color(
                                                              0xFF065F46,
                                                            )
                                                          : AppColors
                                                              .textSecondary,
                                                    ),
                                                  ),
                                              ],
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          Text(
                                            amountText,
                                            style: TextStyle(
                                              fontSize: AppText.body,
                                              fontWeight: FontWeight.w700,
                                              color: isIncome
                                                  ? AppColors.incomeGreen
                                                  : AppColors.expenseRed,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    if (index < widget.items.length - 1)
                                      const Divider(height: 1),
                                  ],
                                );
                              },
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                Container(
                  padding: const EdgeInsets.fromLTRB(20, 10, 20, 16),
                  decoration: BoxDecoration(
                    color: AppColors.cardWhite,
                    border: Border(
                      top: BorderSide(color: AppColors.borderSubtle),
                    ),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      if (_errorMessage != null) ...<Widget>[
                        PlanningInlineErrorBanner(message: _errorMessage!),
                        if (postedCount > 0) ...<Widget>[
                          const SizedBox(height: 8),
                          _SubtleInfoPill(
                            icon: Icons.check_circle_outline_rounded,
                            color: AppColors.warningText,
                            background: AppColors.warningSoft,
                            message: widget.strings.reconcilePartialFailureHint(
                              postedCount,
                              widget.items.length,
                              widget.locale,
                            ),
                          ),
                        ],
                        const SizedBox(height: 10),
                      ],
                      FilledButton(
                        key: const Key('reconcile_confirm_save_btn'),
                        onPressed: _isSaving ? null : _confirmAndSave,
                        child: _isSaving
                            ? const SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2.2,
                                  color: Colors.white,
                                ),
                              )
                            : Text(widget.strings.reconcileConfirmAndSaveAll),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SummaryRow extends StatelessWidget {
  _SummaryRow({
    required this.label,
    required this.value,
    Color? valueColor,
    this.bold = false,
  }) : valueColor = valueColor ?? AppColors.textPrimary;

  final String label;
  final String value;
  final Color valueColor;
  final bool bold;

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
              fontWeight: bold ? FontWeight.w700 : FontWeight.w500,
              color: bold ? AppColors.textPrimary : AppColors.textSecondary,
            ),
          ),
        ),
        const SizedBox(width: 8),
        Flexible(
          child: Text(
            value,
            textAlign: TextAlign.end,
            style: TextStyle(
              fontSize: bold ? 13.5 : 13,
              fontWeight: FontWeight.w700,
              color: valueColor,
            ),
          ),
        ),
      ],
    );
  }
}
