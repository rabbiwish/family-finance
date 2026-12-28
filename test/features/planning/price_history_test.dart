import 'package:family_finance/features/planning/market_item_catalog.dart';
import 'package:family_finance/features/planning/planning_models.dart';
import 'package:family_finance/features/planning/price_history.dart';
import 'package:flutter_test/flutter_test.dart';

ShoppingListItem _item(
  String name,
  String quantity,
  int taka, {
  bool bought = true,
}) => ShoppingListItem(
  id: '$name$quantity$taka',
  itemName: name,
  quantityLabel: quantity,
  expenseAccountId: 'c',
  actualPaisa: taka * 100,
  isBought: bought,
);

FamilyShoppingList _list(String id, DateTime date, List<ShoppingListItem> i) =>
    FamilyShoppingList(id: id, title: id, shoppingDate: date, items: i);

void main() {
  test('reads the amount from the quantity or from the name', () {
    ({double quantity, MarketUnit unit})? amount(String n, String q) =>
        itemAmount(_item(n, q, 1));
    expect(amount('জিরা', '৫০ গ্রাম'), (quantity: 0.05, unit: MarketUnit.kg));
    expect(amount('ডিম', '২ হালি'), (quantity: 8.0, unit: MarketUnit.piece));
    expect(amount('তেল', '500 ml'), (quantity: 0.5, unit: MarketUnit.liter));
    expect(amount('পেঁয়াজ ২ কেজি', '2'), (quantity: 2.0, unit: MarketUnit.kg));
    expect(amount('রসুন হাফ কেজি', '0.5'), (quantity: 0.5, unit: MarketUnit.kg));
    expect(amount('চিনি দেড় কেজি', ''), (quantity: 1.5, unit: MarketUnit.kg));
    expect(amount('রিফিল ১টি', '1'), (quantity: 1.0, unit: MarketUnit.piece));
    expect(amount('চিনি', '2'), isNull, reason: 'two of what?');
    expect(amount('চিনি', '০ কেজি'), isNull);
    expect(cleanItemName('করলা ছোট সাইজ ৪ পিস'), 'করলা ছোট সাইজ');
  });

  final List<FamilyShoppingList> lists = <FamilyShoppingList>[
    _list('old', DateTime(2026, 12, 6), <ShoppingListItem>[
      _item('পেঁয়াজ', '১ কেজি', 50),
      _item('পাঙ্গাস', '১ পিস', 600),
    ]),
    _list('new', DateTime(2026, 12, 25), <ShoppingListItem>[
      _item('পেঁয়াজ ২ কেজি', '2', 130),
      _item('পাঙ্গাস মাছ ৩ কেজি', '3', 1680),
      _item('লবণ', '১ কেজি', 40, bought: false),
      _item('আলু', '১ কেজি', 0),
    ]),
  ];

  test('compares the same unit only, newest first', () {
    final List<ItemPriceHistory> h = buildPriceHistory(lists);
    final ItemPriceHistory onion = h.firstWhere(
      (ItemPriceHistory x) => x.points.length == 2,
    );
    expect(onion.latest.unitPaisa, 6500);
    expect(onion.changePercent, 30);
    // A whole fish and three kilos of it are not the same price.
    expect(
      h.where((ItemPriceHistory x) => x.name.startsWith('পাঙ্গাস')),
      hasLength(2),
    );
    expect(h, hasLength(3), reason: 'not bought or without a price is left out');
  });

  test('the price box shows the last price from another list', () {
    final PricePoint? p = lastPriceOf(
      _item('পেঁয়াজ', '৩ কেজি', 0),
      lists,
      exceptListId: 'new',
    );
    expect(p?.unitPaisa, 5000);
    expect(
      lastPriceOf(_item('পাঙ্গাস', '২ কেজি', 0), lists, exceptListId: 'x')?.unitPaisa,
      56000,
    );
    expect(
      lastPriceOf(_item('নতুন জিনিস', '১ কেজি', 0), lists, exceptListId: 'x'),
      isNull,
    );
  });
}
