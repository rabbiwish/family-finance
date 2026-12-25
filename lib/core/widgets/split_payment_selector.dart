import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../l10n/app_strings.dart';
import '../models/accounting_models.dart';
import '../money/paisa_formatter.dart';
import '../theme/app_theme.dart';
import 'calculator.dart';

/// Formats paisa into a plain decimal string suitable for editing in inputs.
String formatEditableSplitPaisa(int paisa) {
  if (paisa <= 0) {
    return '';
  }
  final int whole = paisa ~/ 100;
  final int rem = paisa % 100;
  if (rem == 0) {
    return whole.toString();
  }
  return '$whole.${rem.toString().padLeft(2, '0')}';
}

/// Mutable state for a single funding account row inside [SplitPaymentEditor].
class SplitPaymentRowState {
  SplitPaymentRowState({
    required this.accountId,
    String initialAmountText = '',
  }) : amountController = TextEditingController(text: initialAmountText);

  String? accountId;
  final TextEditingController amountController;

  int? get parsedPaisaOrNull {
    final String text = amountController.text.trim();
    if (text.isEmpty) {
      return null;
    }
    return PaisaFormatter.parseToPaisa(text);
  }

  int get safePaisa {
    final int? parsed = parsedPaisaOrNull;
    return parsed != null && parsed > 0 ? parsed : 0;
  }

  void dispose() {
    amountController.dispose();
  }
}

/// Manages multi-account split funding state, auto-remainder calculation, and validation.
class SplitPaymentController extends ChangeNotifier {
  bool _enabled = false;
  bool _lastRowManuallyEdited = false;
  final List<SplitPaymentRowState> _rows = <SplitPaymentRowState>[];

  bool get isEnabled => _enabled;

  List<SplitPaymentRowState> get rows => List<SplitPaymentRowState>.unmodifiable(_rows);

  Set<String> get selectedAccountIds => _rows
      .map((SplitPaymentRowState r) => r.accountId)
      .whereType<String>()
      .toSet();

  int get allocatedPaisa => _rows.fold<int>(
        0,
        (int sum, SplitPaymentRowState r) => sum + r.safePaisa,
      );

  /// Enables split mode with two distinct accounts pre-selected when possible.
  void enable({
    required List<FamilyAccount> accounts,
    String? primaryAccountId,
    required int totalPaisa,
  }) {
    if (accounts.length < 2) {
      return;
    }
    _clearRows();

    final String firstId =
        accounts.any((FamilyAccount a) => a.id == primaryAccountId)
            ? primaryAccountId!
            : accounts.first.id;
    final String secondId = accounts
        .firstWhere(
          (FamilyAccount a) => a.id != firstId,
          orElse: () => accounts.last,
        )
        .id;

    _rows.add(SplitPaymentRowState(accountId: firstId));
    _rows.add(
      SplitPaymentRowState(
        accountId: secondId,
        initialAmountText:
            totalPaisa > 0 ? formatEditableSplitPaisa(totalPaisa) : '',
      ),
    );
    _enabled = true;
    _lastRowManuallyEdited = false;
    notifyListeners();
  }

  /// Pre-populates split mode from an existing ledger entry's credit lines.
  void prefill(List<FundingSplitDetail> splits) {
    if (splits.length < 2) {
      disable();
      return;
    }
    _clearRows();
    for (final FundingSplitDetail split in splits) {
      _rows.add(
        SplitPaymentRowState(
          accountId: split.accountId,
          initialAmountText: formatEditableSplitPaisa(split.amountPaisa),
        ),
      );
    }
    _enabled = true;
    _lastRowManuallyEdited = true;
    notifyListeners();
  }

  /// Disables split mode and returns the primary selected account ID if any.
  String? disable() {
    final String? firstAccountId =
        _rows.isNotEmpty ? _rows.first.accountId : null;
    if (!_enabled && _rows.isEmpty) {
      return firstAccountId;
    }
    _enabled = false;
    _lastRowManuallyEdited = false;
    _clearRows();
    notifyListeners();
    return firstAccountId;
  }

  /// Keeps row account selections valid when available accounts change.
  void syncAvailableAccounts(List<FamilyAccount> accounts) {
    if (!_enabled) {
      return;
    }
    if (accounts.length < 2) {
      disable();
      return;
    }
    final Set<String> validIds = accounts.map((FamilyAccount a) => a.id).toSet();
    bool changed = false;
    for (final SplitPaymentRowState row in _rows) {
      if (row.accountId == null || !validIds.contains(row.accountId)) {
        final Set<String> used = selectedAccountIds;
        final FamilyAccount? fallback = accounts
            .where((FamilyAccount a) => !used.contains(a.id))
            .firstOrNull;
        row.accountId = fallback?.id ?? accounts.first.id;
        changed = true;
      }
    }
    if (changed) {
      notifyListeners();
    }
  }

  void setAccount(int index, String? accountId) {
    if (index < 0 || index >= _rows.length) {
      return;
    }
    if (_rows[index].accountId == accountId) {
      return;
    }
    _rows[index].accountId = accountId;
    notifyListeners();
  }

  /// Updates allocation totals and auto-fills remainder into the last row when
  /// editing earlier rows (unless the user already customized the last row).
  void onAmountEdited(int index, int totalPaisa) {
    if (index < 0 || index >= _rows.length) {
      return;
    }
    if (index == _rows.length - 1) {
      _lastRowManuallyEdited = true;
      notifyListeners();
      return;
    }

    if (!_lastRowManuallyEdited && _rows.length >= 2 && totalPaisa > 0) {
      int sumBeforeLast = 0;
      for (int i = 0; i < _rows.length - 1; i++) {
        sumBeforeLast += _rows[i].safePaisa;
      }
      final int remainder = math.max(0, totalPaisa - sumBeforeLast);
      final String nextText = formatEditableSplitPaisa(remainder);
      if (_rows.last.amountController.text != nextText) {
        _rows.last.amountController.text = nextText;
      }
    }
    notifyListeners();
  }

  /// Explicitly fills the exact remaining balance into the last row.
  void fillRemainderIntoLast(int totalPaisa) {
    if (_rows.length < 2 || totalPaisa <= 0) {
      return;
    }
    int sumBeforeLast = 0;
    for (int i = 0; i < _rows.length - 1; i++) {
      sumBeforeLast += _rows[i].safePaisa;
    }
    final int remainder = math.max(0, totalPaisa - sumBeforeLast);
    _rows.last.amountController.text = formatEditableSplitPaisa(remainder);
    _lastRowManuallyEdited = false;
    notifyListeners();
  }

  void addRow(List<FamilyAccount> accounts, int totalPaisa) {
    if (accounts.isEmpty) {
      return;
    }
    final Set<String> used = selectedAccountIds;
    final FamilyAccount? unused = accounts
        .where((FamilyAccount a) => !used.contains(a.id))
        .firstOrNull;
    final int remaining = math.max(0, totalPaisa - allocatedPaisa);
    _rows.add(
      SplitPaymentRowState(
        accountId: unused?.id ?? accounts.first.id,
        initialAmountText: formatEditableSplitPaisa(remaining),
      ),
    );
    _lastRowManuallyEdited = false;
    notifyListeners();
  }

  void removeRow(int index, int totalPaisa) {
    if (_rows.length <= 2 || index < 0 || index >= _rows.length) {
      return;
    }
    final SplitPaymentRowState removed = _rows.removeAt(index);
    removed.dispose();
    if (!_lastRowManuallyEdited && _rows.length >= 2 && totalPaisa > 0) {
      int sumBeforeLast = 0;
      for (int i = 0; i < _rows.length - 1; i++) {
        sumBeforeLast += _rows[i].safePaisa;
      }
      final int remainder = math.max(0, totalPaisa - sumBeforeLast);
      _rows.last.amountController.text = formatEditableSplitPaisa(remainder);
    }
    notifyListeners();
  }

  /// Validates split rows against [totalPaisa] and returns RPC-ready payloads.
  ({List<FundingSplitInput>? splits, String? error}) validate({
    required int totalPaisa,
    required AppStrings strings,
    String? forbiddenAccountId,
  }) {
    if (!_enabled || _rows.length < 2) {
      return (
        splits: null,
        error: strings.isBengali
            ? 'একাধিক অ্যাকাউন্ট থেকে পেমেন্টের জন্য অন্তত ২টি অ্যাকাউন্ট দিন'
            : 'Select at least 2 accounts for split payment',
      );
    }

    final Set<String> seen = <String>{};
    final List<FundingSplitInput> parsed = <FundingSplitInput>[];
    int sum = 0;

    for (final SplitPaymentRowState row in _rows) {
      final String? accountId = row.accountId;
      if (accountId == null || accountId.isEmpty) {
        return (
          splits: null,
          error: strings.isBengali
              ? 'প্রতিটি লাইনের জন্য একটি অ্যাকাউন্ট নির্বাচন করুন'
              : 'Select an account for every split row',
        );
      }
      if (forbiddenAccountId != null && accountId == forbiddenAccountId) {
        return (
          splits: null,
          error: strings.isBengali
              ? 'উৎস এবং গন্তব্য অ্যাকাউন্ট একই হতে পারবে না'
              : 'Source and destination accounts must be different',
        );
      }
      if (!seen.add(accountId)) {
        return (
          splits: null,
          error: strings.isBengali
              ? 'একই অ্যাকাউন্ট একাধিকবার নির্বাচন করা যাবে না'
              : 'Each account can only appear once in a split payment',
        );
      }
      final int? amount = row.parsedPaisaOrNull;
      if (amount == null || amount <= 0) {
        return (
          splits: null,
          error: strings.isBengali
              ? 'প্রতিটি অ্যাকাউন্টের টাকার পরিমাণ শূন্যের বেশি লিখুন'
              : 'Enter a positive amount for every split account',
        );
      }
      parsed.add(FundingSplitInput(accountId: accountId, amountPaisa: amount));
      sum += amount;
    }

    if (sum != totalPaisa) {
      return (
        splits: null,
        error: strings.isBengali
            ? 'সব অ্যাকাউন্টের যোগফল অবশ্যই মোট টাকার সমান হতে হবে'
            : 'Split amounts must add up to the exact total payment',
      );
    }

    return (splits: parsed, error: null);
  }

  void _clearRows() {
    for (final SplitPaymentRowState row in _rows) {
      row.dispose();
    }
    _rows.clear();
  }

  @override
  void dispose() {
    _clearRows();
    super.dispose();
  }
}

/// Compact toggle button allowing the user to switch between single and split payment.
class SplitPaymentToggleButton extends StatelessWidget {
  const SplitPaymentToggleButton({
    super.key,
    required this.isSplitEnabled,
    required this.strings,
    required this.onToggle,
  });

  final bool isSplitEnabled;
  final AppStrings strings;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final String label = isSplitEnabled
        ? (strings.isBengali ? 'এক অ্যাকাউন্ট' : 'Single account')
        : (strings.isBengali ? 'একাধিক অ্যাকাউন্ট' : 'Split payment');

    return TextButton.icon(
      key: const Key('toggle_split_payment_button'),
      onPressed: onToggle,
      style: TextButton.styleFrom(
        visualDensity: VisualDensity.compact,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        foregroundColor:
            isSplitEnabled ? AppColors.textSecondary : AppColors.indigoStart,
        backgroundColor: isSplitEnabled
            ? AppColors.borderSubtle.withValues(alpha: 0.4)
            : AppColors.indigoStart.withValues(alpha: 0.08),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(999),
        ),
      ),
      icon: Icon(
        isSplitEnabled ? Icons.undo_rounded : Icons.call_split_rounded,
        size: 16,
      ),
      label: Text(
        label,
        style: const TextStyle(fontSize: AppText.small, fontWeight: FontWeight.w600),
      ),
    );
  }
}

/// Interactive editor allowing a payment to be funded across 2 or more accounts.
class SplitPaymentEditor extends StatelessWidget {
  const SplitPaymentEditor({
    super.key,
    required this.controller,
    required this.accounts,
    required this.totalPaisa,
    required this.strings,
    required this.locale,
    required this.symbol,
    this.enabled = true,
  });

  final SplitPaymentController controller;
  final List<FamilyAccount> accounts;
  final int totalPaisa;
  final AppStrings strings;
  final AppLocale locale;
  final String symbol;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final List<SplitPaymentRowState> rows = controller.rows;
    final int allocated = controller.allocatedPaisa;
    final int diff = totalPaisa - allocated;

    final Color statusBg;
    final Color statusFg;
    final String statusText;
    if (totalPaisa <= 0) {
      statusBg = AppColors.surfaceMuted;
      statusFg = AppColors.textSecondary;
      statusText = strings.isBengali
          ? 'উপরে মোট টাকা লিখুন'
          : 'Enter total amount above';
    } else if (diff == 0) {
      statusBg = AppColors.incomeSoft;
      statusFg = AppColors.incomeGreen;
      statusText = strings.isBengali
          ? 'মোট মিলে গেছে · ${PaisaFormatter.format(totalPaisa, symbol: symbol, locale: locale)}'
          : 'Matched · ${PaisaFormatter.format(totalPaisa, symbol: symbol, locale: locale)}';
    } else if (diff > 0) {
      statusBg = AppColors.warningSoft;
      statusFg = AppColors.warningText;
      statusText = strings.isBengali
          ? 'বাকি আছে ${PaisaFormatter.format(diff, symbol: symbol, locale: locale)}'
          : 'Remaining ${PaisaFormatter.format(diff, symbol: symbol, locale: locale)}';
    } else {
      statusBg = AppColors.expenseSoft;
      statusFg = AppColors.expenseRed;
      statusText = strings.isBengali
          ? 'বেশি হয়েছে ${PaisaFormatter.format(diff.abs(), symbol: symbol, locale: locale)}'
          : 'Over by ${PaisaFormatter.format(diff.abs(), symbol: symbol, locale: locale)}';
    }

    return Container(
      key: const Key('split_payment_editor'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.surfaceMuted,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: AppColors.indigoStart.withValues(alpha: 0.25),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          for (int i = 0; i < rows.length; i++) ...<Widget>[
            _SplitRowCard(
              index: i,
              row: rows[i],
              accounts: accounts,
              totalPaisa: totalPaisa,
              canRemove: enabled && rows.length > 2,
              enabled: enabled,
              strings: strings,
              locale: locale,
              symbol: symbol,
              onSelectAccount: (String? id) => controller.setAccount(i, id),
              onAmountChanged: () => controller.onAmountEdited(i, totalPaisa),
              onRemove: () => controller.removeRow(i, totalPaisa),
            ),
            if (i < rows.length - 1) const SizedBox(height: 10),
          ],
          const SizedBox(height: 10),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 8,
            children: <Widget>[
              Container(
                key: const Key('split_balance_status'),
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: statusBg,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  statusText,
                  style: TextStyle(
                    fontSize: AppText.small,
                    fontWeight: FontWeight.w700,
                    color: statusFg,
                  ),
                ),
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  if (enabled && diff > 0 && rows.length >= 2)
                    TextButton(
                      key: const Key('split_fill_remainder_button'),
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      onPressed: () =>
                          controller.fillRemainderIntoLast(totalPaisa),
                      child: Text(
                        strings.isBengali ? 'বাকিটা বসান' : 'Auto-fill',
                        style: const TextStyle(
                          fontSize: AppText.small,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  if (enabled && rows.length < accounts.length)
                    TextButton.icon(
                      key: const Key('split_add_row_button'),
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      onPressed: () => controller.addRow(accounts, totalPaisa),
                      icon: const Icon(Icons.add_rounded, size: 16),
                      label: Text(
                        strings.isBengali
                            ? 'আরেকটি অ্যাকাউন্ট'
                            : 'Add account',
                        style: const TextStyle(
                          fontSize: AppText.small,
                          fontWeight: FontWeight.w600,
                        ),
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

class _SplitRowCard extends StatelessWidget {
  const _SplitRowCard({
    required this.index,
    required this.row,
    required this.accounts,
    required this.totalPaisa,
    required this.canRemove,
    required this.enabled,
    required this.strings,
    required this.locale,
    required this.symbol,
    required this.onSelectAccount,
    required this.onAmountChanged,
    required this.onRemove,
  });

  final int index;
  final SplitPaymentRowState row;
  final List<FamilyAccount> accounts;
  final int totalPaisa;
  final bool canRemove;
  final bool enabled;
  final AppStrings strings;
  final AppLocale locale;
  final String symbol;
  final ValueChanged<String?> onSelectAccount;
  final VoidCallback onAmountChanged;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final String? effectiveId =
        accounts.any((FamilyAccount a) => a.id == row.accountId)
            ? row.accountId
            : accounts.firstOrNull?.id;

    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: AppColors.cardWhite,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              Text(
                strings.isBengali
                    ? 'অ্যাকাউন্ট ${PaisaFormatter.toLocalizedDigits('${index + 1}', locale)}'
                    : 'Account ${index + 1}',
                style: TextStyle(
                  fontSize: AppText.small,
                  fontWeight: FontWeight.w700,
                  color: AppColors.textSecondary,
                ),
              ),
              const Spacer(),
              if (canRemove)
                IconButton(
                  key: Key('split_remove_row_$index'),
                  onPressed: onRemove,
                  visualDensity: VisualDensity.compact,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(
                    minWidth: 28,
                    minHeight: 28,
                  ),
                  icon: Icon(
                    Icons.close_rounded,
                    size: 16,
                    color: AppColors.expenseRed,
                  ),
                  tooltip: strings.isBengali ? 'মুছুন' : 'Remove',
                ),
            ],
          ),
          const SizedBox(height: 6),
          InputDecorator(
            decoration: InputDecoration(
              isDense: true,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 10,
                vertical: 4,
              ),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            child: DropdownButtonHideUnderline(
              child: DropdownButton<String>(
                key: Key('split_account_dropdown_$index'),
                isExpanded: true,
                isDense: true,
                value: effectiveId,
                items: accounts
                    .map(
                      (FamilyAccount a) => DropdownMenuItem<String>(
                        value: a.id,
                        child: Text(
                          '${a.name} (${PaisaFormatter.format(a.balancePaisa, symbol: symbol, locale: locale)})',
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: AppText.label),
                        ),
                      ),
                    )
                    .toList(),
                onChanged: enabled ? onSelectAccount : null,
              ),
            ),
          ),
          const SizedBox(height: 8),
          TextField(
            key: Key('split_amount_input_$index'),
            controller: row.amountController,
            enabled: enabled,
            keyboardType: const TextInputType.numberWithOptions(
              decimal: true,
            ),
            onChanged: (_) => onAmountChanged(),
            decoration: InputDecoration(
              isDense: true,
              labelText: strings.isBengali ? 'পরিমাণ' : 'Amount',
              prefixText: '$symbol ',
              hintText: '0',
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 12,
                vertical: 10,
              ),
              suffixIcon: CalculatorButton(
                controller: row.amountController,
                onApplied: onAmountChanged,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
