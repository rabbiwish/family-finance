import 'package:flutter_test/flutter_test.dart';

import 'package:family_finance/core/l10n/app_strings.dart';
import 'package:family_finance/core/money/paisa_formatter.dart';

void main() {
  group('PaisaFormatter.format', () {
    test('formats zero paisa cleanly without decimal places', () {
      expect(
        PaisaFormatter.format(0, symbol: '৳', locale: AppLocale.bn),
        '৳০',
      );
      expect(
        PaisaFormatter.format(0, symbol: '৳', locale: AppLocale.en),
        '৳0',
      );
      expect(
        PaisaFormatter.format(
          0,
          symbol: '৳',
          locale: AppLocale.bn,
          showSign: true,
        ),
        '৳০',
      );
    });

    test('formats under-thousand amounts with optional fractional paisa', () {
      expect(
        PaisaFormatter.format(50000, symbol: '৳', locale: AppLocale.bn),
        '৳৫০০',
      );
      expect(
        PaisaFormatter.format(15050, symbol: '৳', locale: AppLocale.bn),
        '৳১৫০.৫০',
      );
      expect(
        PaisaFormatter.format(15050, symbol: '৳', locale: AppLocale.en),
        '৳150.50',
      );
      expect(
        PaisaFormatter.format(15005, symbol: '৳', locale: AppLocale.en),
        '৳150.05',
      );
      expect(
        PaisaFormatter.format(50, symbol: '৳', locale: AppLocale.bn),
        '৳০.৫০',
      );
    });

    test('formats South Asian Lakh and Crore grouping in Bangla and English', () {
      expect(
        PaisaFormatter.format(125000, symbol: '৳', locale: AppLocale.bn),
        '৳১,২৫০',
      );
      expect(
        PaisaFormatter.format(1250000, symbol: '৳', locale: AppLocale.en),
        '৳12,500',
      );
      expect(
        PaisaFormatter.format(124500000, symbol: '৳', locale: AppLocale.bn),
        '৳১২,৪৫,০০০',
      );
      expect(
        PaisaFormatter.format(124500000, symbol: '৳', locale: AppLocale.en),
        '৳12,45,000',
      );
      expect(
        PaisaFormatter.format(1050000000, symbol: '৳', locale: AppLocale.bn),
        '৳১,০৫,০০,০০০',
      );
      expect(
        PaisaFormatter.format(124500075, symbol: '৳', locale: AppLocale.en),
        '৳12,45,000.75',
      );
    });

    test('handles negative balances, showSign, and hideAmount mask', () {
      expect(
        PaisaFormatter.format(-50000, symbol: '৳', locale: AppLocale.bn),
        '-৳৫০০',
      );
      expect(
        PaisaFormatter.format(-124500050, symbol: '৳', locale: AppLocale.bn),
        '-৳১২,৪৫,০০০.৫০',
      );
      expect(
        PaisaFormatter.format(
          50000,
          symbol: '৳',
          locale: AppLocale.bn,
          showSign: true,
        ),
        '+৳৫০০',
      );
      expect(
        PaisaFormatter.format(
          -50000,
          symbol: '৳',
          locale: AppLocale.en,
          showSign: true,
        ),
        '-৳500',
      );
      expect(
        PaisaFormatter.format(
          124500000,
          symbol: '৳',
          locale: AppLocale.bn,
          hideAmount: true,
        ),
        '৳••••••',
      );
      expect(
        PaisaFormatter.format(
          -50000,
          symbol: r'$',
          locale: AppLocale.en,
          hideAmount: true,
        ),
        r'$••••••',
      );
    });
  });

  group('PaisaFormatter.parseToPaisa', () {
    test('parses Bangla and English digits with commas and symbols', () {
      expect(PaisaFormatter.parseToPaisa('১,২৫০.৫০'), 125050);
      expect(PaisaFormatter.parseToPaisa('৳ ১,২৫০.৫'), 125050);
      expect(PaisaFormatter.parseToPaisa('12,45,000'), 124500000);
      expect(PaisaFormatter.parseToPaisa('0.05'), 5);
      expect(PaisaFormatter.parseToPaisa('০'), 0);
      expect(PaisaFormatter.parseToPaisa('.50'), 50);
    });

    test('rejects negative, blank, non-numeric, or >2 decimal inputs', () {
      expect(PaisaFormatter.parseToPaisa('10.999'), isNull);
      expect(PaisaFormatter.parseToPaisa('-50'), isNull);
      expect(PaisaFormatter.parseToPaisa('-৳৫০০'), isNull);
      expect(PaisaFormatter.parseToPaisa(''), isNull);
      expect(PaisaFormatter.parseToPaisa('   '), isNull);
      expect(PaisaFormatter.parseToPaisa('abc'), isNull);
      expect(PaisaFormatter.parseToPaisa('10.'), isNull);
      expect(PaisaFormatter.parseToPaisa('10..5'), isNull);
    });
  });

  group('PaisaFormatter.safeSharePercent & digits', () {
    test('handles zero-spend percentage safely without NaN or Infinity', () {
      final zeroZero = PaisaFormatter.safeSharePercent(0, 0);
      expect(zeroZero, 0.0);
      expect(zeroZero.isNaN, isFalse);
      expect(zeroZero.isFinite, isTrue);

      expect(PaisaFormatter.safeSharePercent(5000, 0), 0.0);
      expect(PaisaFormatter.safeSharePercent(0, 10000), 0.0);
      expect(PaisaFormatter.safeSharePercent(-100, 10000), 0.0);
      expect(PaisaFormatter.safeSharePercent(2500, 10000), closeTo(25.0, 1e-9));
    });

    test('converts digits to localized representation', () {
      expect(
        PaisaFormatter.toLocalizedDigits('2026-12', AppLocale.bn),
        '২০২৬-১২',
      );
      expect(
        PaisaFormatter.toLocalizedDigits('২০২৬-১২', AppLocale.en),
        '2026-12',
      );
    });
  });
}
