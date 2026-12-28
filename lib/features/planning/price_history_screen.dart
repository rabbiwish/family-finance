import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/money/paisa_formatter.dart';
import '../../core/supabase/supabase_client_provider.dart';
import '../../core/theme/app_theme.dart';
import '../dues/dues_sheets.dart' show formatDueDate;
import '../investments/investment_sheets.dart' show tr;
import '../onboarding/onboarding_repository.dart';
import 'planning_models.dart';
import 'planning_repository.dart';
import 'price_history.dart';

/// "২.৫ কেজি" without a trailing zero.
String amountText(PricePoint p, AppLocale locale) {
  String q = p.quantity.toStringAsFixed(3);
  q = q.replaceFirst(RegExp(r'\.?0+$'), '');
  return '${PaisaFormatter.toLocalizedDigits(q, locale)} ${p.unit.label(locale)}';
}

/// What each bazar item cost before, and how much it went up or down.
class PriceHistoryScreen extends ConsumerStatefulWidget {
  const PriceHistoryScreen({super.key});

  @override
  ConsumerState<PriceHistoryScreen> createState() => _PriceHistoryScreenState();
}

class _PriceHistoryScreenState extends ConsumerState<PriceHistoryScreen> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final AppStrings s = AppStrings.of(ref.watch(appLocaleProvider));
    final AsyncValue<List<FamilyShoppingList>> async = ref.watch(
      shoppingListsProvider,
    );
    final String symbol =
        ref.watch(currentMembershipProvider).value?.family.currencySymbol ??
        r'$';
    final List<ItemPriceHistory> all = buildPriceHistory(
      async.value ?? const <FamilyShoppingList>[],
    );
    final String q = _query.trim().toLowerCase();
    final List<ItemPriceHistory> shown = all
        .where(
          (ItemPriceHistory h) => q.isEmpty || h.name.toLowerCase().contains(q),
        )
        .toList();
    String money(int p) =>
        PaisaFormatter.format(p, symbol: symbol, locale: s.locale);

    return Scaffold(
      appBar: AppBar(title: Text(tr(s, 'বাজারের দাম', 'Bazar prices'))),
      body: async.isLoading && !async.hasValue
          ? const Center(child: CircularProgressIndicator())
          : async.hasError && !async.hasValue
          ? Center(
              child: OutlinedButton(
                onPressed: () => ref.invalidate(shoppingListsProvider),
                child: Text(tr(s, 'আনা যায়নি। আবার চেষ্টা', 'Try again')),
              ),
            )
          : all.isEmpty
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(28),
                child: Text(
                  tr(
                    s,
                    'বাজারের লিস্টে পরিমাণ আর দাম লিখলে এখানে দামের ইতিহাস জমবে।',
                    'Add amounts and prices to your shopping lists and the price history builds up here.',
                  ),
                  key: const Key('price_history_empty'),
                  textAlign: TextAlign.center,
                ),
              ),
            )
          : ListView(
              padding: EdgeInsets.fromLTRB(
                16,
                12,
                16,
                28 + MediaQuery.viewPaddingOf(context).bottom,
              ),
              children: <Widget>[
                TextField(
                  key: const Key('price_history_search'),
                  onChanged: (String v) => setState(() => _query = v),
                  decoration: InputDecoration(
                    prefixIcon: const Icon(Icons.search_rounded),
                    hintText: tr(s, 'জিনিস খুঁজুন', 'Search an item'),
                  ),
                ),
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  decoration: AppTheme.elevatedCardDecoration(radius: 22),
                  child: Column(
                    children: <Widget>[
                      for (final ItemPriceHistory h in shown)
                        _ItemTile(history: h, money: money, s: s),
                      if (shown.isEmpty)
                        Padding(
                          padding: const EdgeInsets.all(20),
                          child: Text(tr(s, 'কিছু পাওয়া যায়নি', 'Nothing found')),
                        ),
                    ],
                  ),
                ),
              ],
            ),
    );
  }
}

class _ItemTile extends StatelessWidget {
  const _ItemTile({required this.history, required this.money, required this.s});

  final ItemPriceHistory history;
  final String Function(int) money;
  final AppStrings s;

  @override
  Widget build(BuildContext context) {
    final String unit = history.unit.label(s.locale);
    final double? change = history.changePercent;
    final int percent = change?.round() ?? 0;
    final String percentText = PaisaFormatter.toLocalizedDigits(
      '${percent.abs()}',
      s.locale,
    );
    return Material(
      type: MaterialType.transparency,
      child: ExpansionTile(
        key: Key('price_item_${history.name}_${history.unit.name}'),
        shape: const Border(),
        title: Text(
          history.name,
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
        subtitle: Text(
          change == null
              ? '${formatDueDate(history.latest.date, s)} · ${tr(s, 'একবার কেনা', 'bought once')}'
              : percent == 0
              ? '${formatDueDate(history.latest.date, s)} · ${tr(s, 'দাম একই', 'same price')}'
              : percent > 0
              ? tr(s, 'আগের চেয়ে $percentText% বেশি', '$percentText% more than before')
              : tr(s, 'আগের চেয়ে $percentText% কম', '$percentText% less than before'),
          style: TextStyle(
            color: percent > 0
                ? AppColors.expenseRed
                : percent < 0
                ? AppColors.incomeGreen
                : AppColors.textSecondary,
          ),
        ),
        trailing: Text(
          '${money(history.latest.unitPaisa)}/$unit',
          style: const TextStyle(
            fontSize: AppText.body,
            fontWeight: FontWeight.w700,
          ),
        ),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        children: <Widget>[
          for (final PricePoint p in history.points)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      '${formatDueDate(p.date, s)} · ${amountText(p, s.locale)}, ${money(p.totalPaisa)}',
                      style: TextStyle(
                        fontSize: AppText.label,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    '${money(p.unitPaisa)}/$unit',
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
