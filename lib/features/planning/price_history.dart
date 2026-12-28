import 'package:flutter/foundation.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/money/paisa_formatter.dart';
import 'market_item_catalog.dart';
import 'planning_models.dart';

/// One past purchase of an item, as a price per kg, litre, piece...
@immutable
class PricePoint {
  const PricePoint({
    required this.date,
    required this.unitPaisa,
    required this.totalPaisa,
    required this.quantity,
    required this.unit,
  });

  final DateTime date;

  /// Price of one [unit].
  final int unitPaisa;
  final int totalPaisa;
  final double quantity;
  final MarketUnit unit;
}

/// Everything bought under one name and one kind of unit, newest first.
@immutable
class ItemPriceHistory {
  const ItemPriceHistory({required this.name, required this.points});

  final String name;
  final List<PricePoint> points;

  MarketUnit get unit => points.first.unit;
  PricePoint get latest => points.first;
  PricePoint? get previous => points.length > 1 ? points[1] : null;

  /// Change of the unit price since the purchase before, in percent.
  double? get changePercent {
    final PricePoint? p = previous;
    return p == null || p.unitPaisa <= 0
        ? null
        : (latest.unitPaisa - p.unitPaisa) * 100 / p.unitPaisa;
  }
}

const Map<String, double> _wordNumbers = <String, double>{
  'হাফ': 0.5,
  'আধা': 0.5,
  'half': 0.5,
  'এক': 1,
  'দেড়': 1.5,
  'দুই': 2,
  'আড়াই': 2.5,
  'তিন': 3,
};

const Map<String, MarketUnit> _unitWords = <String, MarketUnit>{
  'কেজি': MarketUnit.kg,
  'kg': MarketUnit.kg,
  'গ্রাম': MarketUnit.gram,
  'gm': MarketUnit.gram,
  'gram': MarketUnit.gram,
  'লিটার': MarketUnit.liter,
  'liter': MarketUnit.liter,
  'litre': MarketUnit.liter,
  'মিলি': MarketUnit.ml,
  'ml': MarketUnit.ml,
  'পিস': MarketUnit.piece,
  'pcs': MarketUnit.piece,
  'piece': MarketUnit.piece,
  'টি': MarketUnit.piece,
  'টা': MarketUnit.piece,
  'হালি': MarketUnit.hali,
  'hali': MarketUnit.hali,
  'ডজন': MarketUnit.dozen,
  'dozen': MarketUnit.dozen,
  'আঁটি': MarketUnit.bunch,
  'bunch': MarketUnit.bunch,
  'প্যাকেট': MarketUnit.pack,
  'pack': MarketUnit.pack,
  'packet': MarketUnit.pack,
  'বোতল': MarketUnit.bottle,
  'bottle': MarketUnit.bottle,
};

/// One spelling for letters Bengali keyboards type in two ways.
String _oneSpelling(String v) => v
    .toLowerCase()
    .replaceAll('\u09AF\u09BC', '\u09DF')
    .replaceAll('\u09A1\u09BC', '\u09DC')
    .replaceAll('\u09A2\u09BC', '\u09DD');

final Map<String, double> _words = <String, double>{
  for (final MapEntry<String, double> e in _wordNumbers.entries)
    _oneSpelling(e.key): e.value,
};

/// "২ কেজি", "হাফ কেজি", "৪টি": a number followed by a unit.
final RegExp _amountInText = RegExp(
  '(?:^|\\s)([0-9]+(?:\\.[0-9]+)?|${_words.keys.join('|')})\\s*'
  '(${_unitWords.keys.join('|')})(?=\\s|\$|[,()/])',
);

({double quantity, MarketUnit unit, String rest})? _amountIn(String text) {
  final String t = _oneSpelling(
    PaisaFormatter.toLocalizedDigits(text, AppLocale.en),
  );
  final RegExpMatch? m = _amountInText.firstMatch(t);
  if (m == null) return null;
  final double? q = double.tryParse(m.group(1)!) ?? _words[m.group(1)!];
  if (q == null || q <= 0) return null;
  return (
    quantity: q,
    unit: _unitWords[m.group(2)!]!,
    rest: '${t.substring(0, m.start)} ${t.substring(m.end)}',
  );
}

/// Grams count as kg, hali and dozen as pieces, so prices can be compared.
({double quantity, MarketUnit unit}) _toBase(double q, MarketUnit u) =>
    switch (u) {
      MarketUnit.gram => (quantity: q / 1000, unit: MarketUnit.kg),
      MarketUnit.ml => (quantity: q / 1000, unit: MarketUnit.liter),
      MarketUnit.hali => (quantity: q * 4, unit: MarketUnit.piece),
      MarketUnit.dozen => (quantity: q * 12, unit: MarketUnit.piece),
      _ => (quantity: q, unit: u),
    };

String _tidy(String v) => v.replaceAll(RegExp(r'\s+'), ' ').trim();

/// The item's name without an amount in it, for showing and matching.
String cleanItemName(String name) {
  final ({double quantity, MarketUnit unit, String rest})? a = _amountIn(name);
  return _tidy(a?.rest ?? _oneSpelling(name));
}

/// Same item, different wording: "পাঙ্গাস" and "পাঙ্গাস মাছ".
String _matchKey(String name) {
  final String c = cleanItemName(name).replaceAll(RegExp(r'[()/,.\-–—]+'), ' ');
  final List<String> words = c
      .split(RegExp(r'\s+'))
      .where((String w) => w.isNotEmpty && w != 'মাছ')
      .toList();
  return words.isEmpty ? _tidy(c) : words.join(' ');
}

/// Amount of [item] in a comparable unit; `null` when it has none.
///
/// Lists made by voice keep the unit in the name ("পেঁয়াজ ২ কেজি") and only a
/// bare number in the quantity.
({double quantity, MarketUnit unit})? itemAmount(ShoppingListItem item) {
  final ({double quantity, MarketUnit unit, String rest})? label = _amountIn(
    item.quantityLabel,
  );
  final ({double quantity, MarketUnit unit, String rest})? found =
      label ?? _amountIn(item.itemName);
  return found == null ? null : _toBase(found.quantity, found.unit);
}

/// Prices of everything bought, most recently bought first.
List<ItemPriceHistory> buildPriceHistory(List<FamilyShoppingList> lists) {
  final Map<String, List<PricePoint>> points = <String, List<PricePoint>>{};
  final Map<String, String> names = <String, String>{};
  final List<FamilyShoppingList> newestFirst = <FamilyShoppingList>[...lists]
    ..sort(
      (FamilyShoppingList a, FamilyShoppingList b) =>
          b.shoppingDate.compareTo(a.shoppingDate),
    );
  for (final FamilyShoppingList list in newestFirst) {
    for (final ShoppingListItem item in list.items) {
      if (!item.isBought || item.actualPaisa <= 0) continue;
      final ({double quantity, MarketUnit unit})? amount = itemAmount(item);
      if (amount == null) continue;
      final String key = '${_matchKey(item.itemName)}|${amount.unit.name}';
      names[key] ??= cleanItemName(item.itemName);
      (points[key] ??= <PricePoint>[]).add(
        PricePoint(
          date: list.shoppingDate,
          unitPaisa: (item.actualPaisa / amount.quantity).round(),
          totalPaisa: item.actualPaisa,
          quantity: amount.quantity,
          unit: amount.unit,
        ),
      );
    }
  }
  return <ItemPriceHistory>[
    for (final MapEntry<String, List<PricePoint>> e in points.entries)
      ItemPriceHistory(name: names[e.key]!, points: e.value),
  ];
}

/// Last price of the same item in another list, for the price box.
PricePoint? lastPriceOf(
  ShoppingListItem item,
  List<FamilyShoppingList> lists, {
  required String exceptListId,
}) {
  final MarketUnit? unit = itemAmount(item)?.unit;
  final String key = _matchKey(item.itemName);
  for (final ItemPriceHistory h in buildPriceHistory(
    lists.where((FamilyShoppingList l) => l.id != exceptListId).toList(),
  )) {
    if (_matchKey(h.name) == key && (unit == null || h.unit == unit)) {
      return h.latest;
    }
  }
  return null;
}
