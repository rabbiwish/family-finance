import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:family_finance/core/l10n/app_strings.dart';
import 'package:family_finance/core/money/paisa_formatter.dart';
import 'package:family_finance/core/money/world_currencies.dart';
import 'package:family_finance/core/theme/app_theme.dart';

void main() {
  group('worldCurrencies catalog & search', () {
    test('contains 60+ unique world currencies including key major currencies', () {
      expect(worldCurrencies.length, greaterThanOrEqualTo(60));
      final Set<String> codes =
          worldCurrencies.map((WorldCurrency c) => c.code).toSet();
      expect(codes.length, worldCurrencies.length);

      const List<String> requiredCodes = <String>[
        'USD',
        'EUR',
        'RUB',
        'GBP',
        'SAR',
        'BDT',
        'AED',
        'INR',
        'JPY',
        'CAD',
        'AUD',
        'CNY',
        'SGD',
        'MYR',
        'QAR',
        'KWD',
        'OMR',
        'BHD',
        'CHF',
        'PEN',
      ];
      for (final String code in requiredCodes) {
        final WorldCurrency? found = findCurrencyByCode(code);
        expect(found, isNotNull, reason: 'Missing $code');
        expect(found!.symbol, isNotEmpty);
        expect(found.nameEn, isNotEmpty);
        expect(found.nameBn, isNotEmpty);
        expect(found.flag, isNotEmpty);
      }

      expect(findCurrencyByCode('usd')?.code, 'USD');
      expect(findCurrencyByCode('rub')?.symbol, '₽');
      expect(findCurrencyByCode('unknown'), isNull);

      const Set<String> expectedPopular = <String>{
        'USD',
        'EUR',
        'GBP',
        'RUB',
        'SAR',
        'AED',
        'BDT',
        'INR',
        'CAD',
        'AUD',
        'JPY',
        'CNY',
        'SGD',
        'MYR',
      };
      final Set<String> actualPopular = worldCurrencies
          .where((WorldCurrency c) => c.isPopular)
          .map((WorldCurrency c) => c.code)
          .toSet();
      expect(actualPopular, expectedPopular);
    });

    test('searchWorldCurrencies matches English, Bangla, codes, and symbols', () {
      expect(searchWorldCurrencies('').length, worldCurrencies.length);

      final List<WorldCurrency> rubleMatches = searchWorldCurrencies('ruble');
      expect(rubleMatches.map((WorldCurrency c) => c.code), contains('RUB'));

      final List<WorldCurrency> riyalMatches = searchWorldCurrencies('riyal');
      expect(riyalMatches.map((WorldCurrency c) => c.code), contains('SAR'));

      final List<WorldCurrency> euroBnMatches = searchWorldCurrencies('ইউরো');
      expect(euroBnMatches.map((WorldCurrency c) => c.code), contains('EUR'));

      final List<WorldCurrency> poundMatches = searchWorldCurrencies('pound');
      expect(poundMatches.map((WorldCurrency c) => c.code), contains('GBP'));

      final List<WorldCurrency> symbolMatches = searchWorldCurrencies('₽');
      expect(symbolMatches.single.code, 'RUB');

      expect(searchWorldCurrencies('nonexistent-xyz'), isEmpty);
    });
  });

  group('PaisaFormatter smart grouping & world currency parsing', () {
    test('uses 3,3,3 grouping for international symbols in en and 3,2,2 for South Asian/bn', () {
      expect(
        PaisaFormatter.format(124500000, symbol: r'$', locale: AppLocale.en),
        r'$1,245,000',
      );
      expect(
        PaisaFormatter.format(124500000, symbol: '€', locale: AppLocale.en),
        '€1,245,000',
      );
      expect(
        PaisaFormatter.format(124500000, symbol: '₽', locale: AppLocale.en),
        '₽1,245,000',
      );
      expect(
        PaisaFormatter.format(124500000, symbol: '﷼', locale: AppLocale.en),
        '﷼1,245,000',
      );
      expect(
        PaisaFormatter.format(124500000, symbol: '৳', locale: AppLocale.en),
        '৳12,45,000',
      );
      expect(
        PaisaFormatter.format(124500000, symbol: '৳', locale: AppLocale.bn),
        '৳১২,৪৫,০০০',
      );
      expect(
        PaisaFormatter.format(124500000, symbol: '₹', locale: AppLocale.en),
        '₹12,45,000',
      );
      expect(
        PaisaFormatter.format(124500000, symbol: 'Rs', locale: AppLocale.en),
        'Rs12,45,000',
      );
      expect(
        PaisaFormatter.format(124500000, symbol: r'$', locale: AppLocale.bn),
        r'$১২,৪৫,০০০',
      );
    });

    test('parseToPaisa strips world currency symbols and ISO codes safely', () {
      expect(PaisaFormatter.parseToPaisa(r'$1,250.50'), 125050);
      expect(PaisaFormatter.parseToPaisa('₽500'), 50000);
      expect(PaisaFormatter.parseToPaisa('SAR 250'), 25000);
      expect(PaisaFormatter.parseToPaisa('sar 250.75'), 25075);
      expect(PaisaFormatter.parseToPaisa('د.إ 1,500.25'), 150025);
      expect(PaisaFormatter.parseToPaisa('S/ 99.50'), 9950);
      expect(PaisaFormatter.parseToPaisa('CA\$ 1,200'), 120000);
      expect(PaisaFormatter.parseToPaisa('100 USD'), 10000);

      expect(PaisaFormatter.parseToPaisa(r'-$500'), isNull);
      expect(PaisaFormatter.parseToPaisa('SAR'), isNull);
      expect(PaisaFormatter.parseToPaisa('random 50'), isNull);
    });
  });

  group('showWorldCurrencyPicker widget', () {
    testWidgets(
      'displays Popular Currencies when idle, searches, and returns picked currency',
      (WidgetTester tester) async {
        WorldCurrency? picked;

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.lightTheme(),
            home: Builder(
              builder: (BuildContext context) => Scaffold(
                body: Center(
                  child: FilledButton(
                    key: const Key('open_currency_picker'),
                    onPressed: () async {
                      picked = await showWorldCurrencyPicker(
                        context,
                        selectedCode: 'USD',
                        locale: AppLocale.en,
                      );
                    },
                    child: const Text('Pick Currency'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.byKey(const Key('open_currency_picker')));
        await tester.pumpAndSettle();

        expect(find.text('Popular Currencies'), findsOneWidget);
        expect(find.text('All Currencies'), findsOneWidget);
        expect(find.byKey(const Key('currency_picker_search')), findsOneWidget);
        expect(find.byKey(const Key('popular_currency_USD')), findsOneWidget);

        // Search for Russian Ruble
        await tester.enterText(
          find.byKey(const Key('currency_picker_search')),
          'ruble',
        );
        await tester.pumpAndSettle();

        expect(find.text('Popular Currencies'), findsNothing);
        expect(find.text('RUB'), findsOneWidget);
        expect(find.text('Russian Ruble'), findsOneWidget);
        expect(find.text('₽'), findsOneWidget);

        await tester.tap(find.byKey(const Key('currency_picker_item_RUB')));
        await tester.pumpAndSettle();

        expect(picked?.code, 'RUB');
        expect(picked?.symbol, '₽');
      },
    );

    testWidgets(
      'supports Bangla labels and picking from Popular Currencies on 360px screen',
      (WidgetTester tester) async {
        await tester.binding.setSurfaceSize(const Size(360, 780));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        WorldCurrency? picked;

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.lightTheme(),
            home: Builder(
              builder: (BuildContext context) => Scaffold(
                body: Center(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: WorldCurrencySelectorCard(
                      currencyCode: 'OMR',
                      currencySymbol: 'ر.ع.',
                      locale: AppLocale.bn,
                      onTap: () async {
                        picked = await showWorldCurrencyPicker(
                          context,
                          selectedCode: 'BDT',
                          locale: AppLocale.bn,
                        );
                      },
                    ),
                  ),
                ),
              ),
            ),
          ),
        );

        expect(tester.takeException(), isNull);
        await tester.tap(find.byType(WorldCurrencySelectorCard));
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.text('জনপ্রিয় কারেন্সি'), findsOneWidget);
        await tester.tap(find.byKey(const Key('popular_currency_SAR')));
        await tester.pumpAndSettle();

        expect(picked?.code, 'SAR');
        expect(picked?.symbol, '﷼');
        expect(tester.takeException(), isNull);
      },
    );
  });
}
