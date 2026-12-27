import 'package:material_ui/material_ui.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/money/paisa_formatter.dart';
import '../../core/theme/app_theme.dart';
import '../investments/investment_sheets.dart' show plainAmount, tr;

/// "বিল ৳২,০০০ · আমার খরচ ৳১,৫০০" under the amount someone else owes, with
/// buttons for all of it or half. Rebuilds as [controller] is typed in.
class BillShareLine extends StatelessWidget {
  const BillShareLine({
    super.key,
    required this.billPaisa,
    required this.controller,
    required this.symbol,
    required this.strings,
    this.allowFull = true,
  });

  final int billPaisa;
  final TextEditingController controller;
  final String symbol;
  final AppStrings strings;

  /// Whether the whole bill may belong to the other person.
  final bool allowFull;

  @override
  Widget build(BuildContext context) {
    String money(int p) =>
        PaisaFormatter.format(p, symbol: symbol, locale: strings.locale);
    return ListenableBuilder(
      listenable: controller,
      builder: (BuildContext _, Widget? _) {
        final int lent = PaisaFormatter.parseToPaisa(controller.text) ?? 0;
        final int mine = billPaisa - lent;
        final bool tooMuch = mine < 0 || (!allowFull && mine == 0 && lent > 0);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              tooMuch
                  ? tr(
                      strings,
                      'বিল ${money(billPaisa)}, অংশটা এর কম হতে হবে',
                      'The bill is ${money(billPaisa)}; the share must be less',
                    )
                  : '${tr(strings, 'বিল', 'Bill')} ${money(billPaisa)} · '
                        '${tr(strings, 'আমার খরচ', 'My expense')} ${money(mine)}',
              key: const Key('bill_share_text'),
              style: TextStyle(
                fontSize: AppText.label,
                fontWeight: FontWeight.w600,
                color: tooMuch ? AppColors.expenseRed : AppColors.textSecondary,
              ),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              children: <Widget>[
                if (allowFull)
                  ActionChip(
                    key: const Key('bill_share_full'),
                    label: Text(tr(strings, 'পুরো বিল', 'Whole bill')),
                    onPressed: () => controller.text = plainAmount(billPaisa),
                  ),
                ActionChip(
                  key: const Key('bill_share_half'),
                  label: Text(tr(strings, 'অর্ধেক', 'Half')),
                  onPressed: () => controller.text = plainAmount(billPaisa ~/ 2),
                ),
              ],
            ),
          ],
        );
      },
    );
  }
}
