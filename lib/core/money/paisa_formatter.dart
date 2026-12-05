import '../l10n/app_strings.dart';
import 'world_currencies.dart';

/// Pure integer paisa formatter and parser with smart South Asian and
/// international digit grouping.
class PaisaFormatter {
  const PaisaFormatter._();

  static const String _bengaliDigits = '০১২৩৪৫৬৭৮৯';
  static final BigInt _maxInt64 = BigInt.parse('9223372036854775807');
  static final RegExp _stripSpacesAndCommas = RegExp(r'[\s,]');
  static final RegExp _validDecimal =
      RegExp(r'^(?:\d+(?:\.\d{1,2})?|\.\d{1,2})$');
  static final List<String> _currencyTokens = _buildCurrencyTokens();

  static const Set<String> _southAsianSymbols = <String>{
    '৳',
    '₹',
    'Rs',
    'Rs.',
    '₨',
    'रू',
  };

  /// Formats integer [paisa] using pure integer division (`~/` and `% 100`).
  ///
  /// Uses South Asian `3, 2, 2` Lakh/Crore grouping for South Asian symbols
  /// (`৳`, `₹`, `Rs`) or [AppLocale.bn], and standard international `3, 3, 3`
  /// grouping for all other currencies in [AppLocale.en].
  static String format(
    int paisa, {
    required String symbol,
    required AppLocale locale,
    bool showSign = false,
    bool hideAmount = false,
  }) {
    if (hideAmount) {
      return '$symbol••••••';
    }

    final bool isNegative = paisa < 0;
    final int absPaisa = paisa.abs();
    final int taka = absPaisa ~/ 100;
    final int remPaisa = absPaisa % 100;

    final bool useSouthAsian =
        locale == AppLocale.bn || _isSouthAsianSymbol(symbol);
    final String groupedTaka = useSouthAsian
        ? _groupSouthAsian(taka.toString())
        : _groupInternational(taka.toString());
    final String rawNumber = remPaisa == 0
        ? groupedTaka
        : '$groupedTaka.${remPaisa.toString().padLeft(2, '0')}';

    final String localized = toLocalizedDigits(rawNumber, locale);
    final String sign = isNegative ? '-' : (paisa > 0 && showSign ? '+' : '');
    return '$sign$symbol$localized';
  }

  /// Parses localized Bengali (`০-৯`) or ASCII (`0-9`) monetary text into exact
  /// non-negative integer paisa, safely stripping any world currency symbol or
  /// ISO code prefix/suffix. Rejects negatives, empty strings, >2 decimals,
  /// and invalid text by returning `null`.
  static int? parseToPaisa(String input) {
    final String trimmed = input.trim();
    if (trimmed.isEmpty) {
      return null;
    }

    final String ascii = toLocalizedDigits(trimmed, AppLocale.en);
    final String withoutCurrency = _stripCurrencyAffixes(ascii);
    final String cleaned = withoutCurrency.replaceAll(_stripSpacesAndCommas, '');
    if (cleaned.isEmpty || !_validDecimal.hasMatch(cleaned)) {
      return null;
    }

    final List<String> parts = cleaned.split('.');
    if (parts.length > 2) {
      return null;
    }

    final String wholeStr = parts[0];
    final String fracStr = parts.length == 2 ? parts[1] : '';

    final BigInt whole = wholeStr.isEmpty
        ? BigInt.zero
        : (BigInt.tryParse(wholeStr) ?? BigInt.from(-1));
    if (whole < BigInt.zero) {
      return null;
    }

    int frac = 0;
    if (fracStr.isNotEmpty) {
      final int? parsedFrac = int.tryParse(fracStr);
      if (parsedFrac == null) {
        return null;
      }
      frac = fracStr.length == 1 ? parsedFrac * 10 : parsedFrac;
    }

    final BigInt totalPaisa = whole * BigInt.from(100) + BigInt.from(frac);
    if (totalPaisa > _maxInt64) {
      return null;
    }
    return totalPaisa.toInt();
  }

  static bool _isSouthAsianSymbol(String symbol) =>
      _southAsianSymbols.contains(symbol.trim());

  static List<String> _buildCurrencyTokens() {
    final Set<String> tokens = <String>{
      'US\$',
      'Rs.',
      'Tk',
      '৳',
      r'$',
      '€',
      '£',
      '₹',
      '¥',
      '₽',
      '﷼',
      '₨',
      'रू',
    };
    for (final WorldCurrency currency in worldCurrencies) {
      tokens.add(currency.code);
      tokens.add(currency.symbol);
    }
    final List<String> sorted = tokens
        .map((String t) => t.trim())
        .where((String t) => t.isNotEmpty)
        .toSet()
        .toList()
      ..sort((String a, String b) => b.length.compareTo(a.length));
    return sorted;
  }

  static bool _isAsciiLetter(int codeUnit) =>
      (codeUnit >= 0x41 && codeUnit <= 0x5A) ||
      (codeUnit >= 0x61 && codeUnit <= 0x7A);

  static String _stripCurrencyAffixes(String input) {
    String current = input.trim();
    for (int pass = 0; pass < 2; pass++) {
      if (current.isEmpty || current.startsWith('-')) {
        break;
      }
      final String lower = current.toLowerCase();
      bool stripped = false;
      for (final String token in _currencyTokens) {
        final String tokenLower = token.toLowerCase();
        if (lower.startsWith(tokenLower)) {
          final int endIdx = token.length;
          if (endIdx < current.length &&
              _isAsciiLetter(token.codeUnitAt(token.length - 1)) &&
              _isAsciiLetter(current.codeUnitAt(endIdx))) {
            continue;
          }
          current = current.substring(endIdx).trim();
          stripped = true;
          break;
        }
      }
      if (!stripped) {
        break;
      }
    }

    for (int pass = 0; pass < 2; pass++) {
      if (current.isEmpty || current.startsWith('-')) {
        break;
      }
      final String lower = current.toLowerCase();
      bool stripped = false;
      for (final String token in _currencyTokens) {
        final String tokenLower = token.toLowerCase();
        if (lower.endsWith(tokenLower)) {
          final int startIdx = current.length - token.length;
          if (startIdx > 0 &&
              _isAsciiLetter(token.codeUnitAt(0)) &&
              _isAsciiLetter(current.codeUnitAt(startIdx - 1))) {
            continue;
          }
          current = current.substring(0, startIdx).trim();
          stripped = true;
          break;
        }
      }
      if (!stripped) {
        break;
      }
    }

    return current;
  }

  /// Safely computes percentage share `[0.0, ...]` without `NaN` or `Infinity`.
  static double safeSharePercent(int partPaisa, int totalPaisa) {
    if (totalPaisa <= 0 || partPaisa <= 0) {
      return 0.0;
    }
    return (partPaisa * 100.0) / totalPaisa;
  }

  /// Converts ASCII digits `0-9` to Bengali `০-৯` for [AppLocale.bn],
  /// or Bengali digits `০-৯` to ASCII `0-9` for [AppLocale.en].
  static String toLocalizedDigits(String input, AppLocale locale) {
    if (input.isEmpty) {
      return input;
    }
    final StringBuffer buffer = StringBuffer();
    for (int i = 0; i < input.length; i++) {
      final int code = input.codeUnitAt(i);
      if (locale == AppLocale.bn) {
        if (code >= 0x30 && code <= 0x39) {
          buffer.write(_bengaliDigits[code - 0x30]);
        } else {
          buffer.writeCharCode(code);
        }
      } else {
        if (code >= 0x09E6 && code <= 0x09EF) {
          buffer.writeCharCode(0x30 + (code - 0x09E6));
        } else {
          buffer.writeCharCode(code);
        }
      }
    }
    return buffer.toString();
  }

  static String _groupSouthAsian(String digits) {
    if (digits.length <= 3) {
      return digits;
    }
    final String lastThree = digits.substring(digits.length - 3);
    final String remaining = digits.substring(0, digits.length - 3);
    final List<String> groups = <String>[];
    for (int end = remaining.length; end > 0; end -= 2) {
      final int start = end - 2 < 0 ? 0 : end - 2;
      groups.add(remaining.substring(start, end));
    }
    return '${groups.reversed.join(',')},$lastThree';
  }

  static String _groupInternational(String digits) {
    if (digits.length <= 3) {
      return digits;
    }
    final List<String> groups = <String>[];
    for (int end = digits.length; end > 0; end -= 3) {
      final int start = end - 3 < 0 ? 0 : end - 3;
      groups.add(digits.substring(start, end));
    }
    return groups.reversed.join(',');
  }
}
