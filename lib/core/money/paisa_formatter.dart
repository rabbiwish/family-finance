import '../l10n/app_strings.dart';

/// Pure integer paisa formatter and parser with South Asian Lakh/Crore grouping.
class PaisaFormatter {
  const PaisaFormatter._();

  static const String _bengaliDigits = '০১২৩৪৫৬৭৮৯';
  static final BigInt _maxInt64 = BigInt.from(0x7FFFFFFFFFFFFFFF);
  static final RegExp _stripChars = RegExp(r'[\s,৳\$€£₹¥]');
  static final RegExp _validDecimal = RegExp(r'^(?:\d+(?:\.\d{1,2})?|\.\d{1,2})$');

  /// Formats integer [paisa] using pure integer division (`~/` and `% 100`)
  /// and South Asian `3, 2, 2` digit grouping.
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

    final String groupedTaka = _groupSouthAsian(taka.toString());
    final String rawNumber = remPaisa == 0
        ? groupedTaka
        : '$groupedTaka.${remPaisa.toString().padLeft(2, '0')}';

    final String localized = toLocalizedDigits(rawNumber, locale);
    final String sign = isNegative ? '-' : (paisa > 0 && showSign ? '+' : '');
    return '$sign$symbol$localized';
  }

  /// Parses localized Bengali (`০-৯`) or ASCII (`0-9`) monetary text into exact
  /// non-negative integer paisa. Rejects negatives, empty strings, >2 decimals,
  /// and invalid text by returning `null`.
  static int? parseToPaisa(String input) {
    final String trimmed = input.trim();
    if (trimmed.isEmpty) {
      return null;
    }

    final String ascii = toLocalizedDigits(trimmed, AppLocale.en);
    final String cleaned = ascii.replaceAll(_stripChars, '');
    if (cleaned.isEmpty || !_validDecimal.hasMatch(cleaned)) {
      return null;
    }

    final List<String> parts = cleaned.split('.');
    if (parts.length > 2) {
      return null;
    }

    final String wholeStr = parts[0];
    final String fracStr = parts.length == 2 ? parts[1] : '';

    final BigInt whole =
        wholeStr.isEmpty ? BigInt.zero : (BigInt.tryParse(wholeStr) ?? BigInt.from(-1));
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
}
