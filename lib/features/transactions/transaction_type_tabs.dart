import 'package:material_ui/material_ui.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/models/accounting_models.dart';
import '../../core/theme/app_theme.dart';

/// All / income / expense / transfer switch, used by the list and the calendar.
class TransactionTypeTabs extends StatelessWidget {
  const TransactionTypeTabs({
    super.key,
    required this.selectedKind,
    required this.strings,
    required this.onChanged,
    this.keyPrefix = 'tx_filter',
  });

  final TxKind? selectedKind;
  final AppStrings strings;
  final ValueChanged<TxKind?> onChanged;
  final String keyPrefix;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: AppColors.cardWhite,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: AppColors.borderSubtle),
      ),
      child: Row(
        children: <Widget>[
          _TypeFilterPill(
            key: Key('${keyPrefix}_all'),
            label: strings.filterAll,
            selected: selectedKind == null,
            onTap: () => onChanged(null),
          ),
          _TypeFilterPill(
            key: Key('${keyPrefix}_income'),
            label: strings.filterIncome,
            selected: selectedKind == TxKind.income,
            onTap: () => onChanged(TxKind.income),
          ),
          _TypeFilterPill(
            key: Key('${keyPrefix}_expense'),
            label: strings.filterExpense,
            selected: selectedKind == TxKind.expense,
            onTap: () => onChanged(TxKind.expense),
          ),
          _TypeFilterPill(
            key: Key('${keyPrefix}_transfer'),
            label: strings.filterTransfer,
            selected: selectedKind == TxKind.transfer,
            onTap: () => onChanged(TxKind.transfer),
          ),
        ],
      ),
    );
  }
}

class _TypeFilterPill extends StatelessWidget {
  const _TypeFilterPill({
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
    return Expanded(
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          constraints: const BoxConstraints(minHeight: 44),
          padding: const EdgeInsets.symmetric(vertical: 9),
          decoration: BoxDecoration(
            color: selected ? AppColors.brandFill : Colors.transparent,
            borderRadius: BorderRadius.circular(999),
          ),
          alignment: Alignment.center,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              label,
              maxLines: 1,
              style: TextStyle(
                fontSize: AppText.label,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                color: selected ? Colors.white : AppColors.textSecondary,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
