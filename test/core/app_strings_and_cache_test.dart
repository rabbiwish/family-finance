import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:family_finance/core/cache/local_cache_service.dart';
import 'package:family_finance/core/l10n/app_strings.dart';
import 'package:family_finance/core/theme/app_theme.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  group('AppStrings', () {
    test('formats month-year in Bangla and English cleanly', () {
      final bn = AppStrings.of(AppLocale.bn);
      final en = AppStrings.of(AppLocale.en);

      expect(bn.formatMonthYear('2026-12'), 'ডিসেম্বর ২০২৬');
      expect(en.formatMonthYear('2026-12'), 'December 2026');
      expect(bn.formatMonthYear('2026-01'), 'জানুয়ারি ২০২৬');
      expect(en.formatMonthYear('2026-01'), 'January 2026');
      expect(bn.navHome, 'হোম');
      expect(en.navHome, 'Home');
      expect(bn.whereNotSpentTitleForSymbol(r'$'), 'কোথায় খরচ হলো না (\$০)');
      expect(bn.whereNotSpentTitleForSymbol('৳'), 'কোথায় খরচ হলো না (৳০)');
      expect(en.whereNotSpentTitleForSymbol(r'$'), 'Zero-Spend Categories');
      expect(AppLocale.fromCode(null), AppLocale.en);
      expect(AppLocale.fromCode('en'), AppLocale.en);
      expect(AppLocale.fromCode('bn'), AppLocale.bn);
    });
  });

  group('AppTheme & AppColors', () {
    test('exposes exact fintech design tokens and 8-color chart palette', () {
      expect(AppColors.canvasTop, const Color(0xFFF3F6F5));
      expect(AppColors.canvasBottom, const Color(0xFFEDF2F0));
      expect(AppColors.cardWhite, const Color(0xFFFFFFFF));
      expect(AppColors.indigoStart, const Color(0xFF0B6E5F));
      expect(AppColors.indigoEnd, const Color(0xFF0E8A76));
      expect(AppColors.royalBlue, const Color(0xFF0D9488));
      expect(AppColors.incomeGreen, const Color(0xFF16A34A));
      expect(AppColors.incomeSoft, const Color(0xFFDCFCE7));
      expect(AppColors.expenseRed, const Color(0xFFEF4444));
      expect(AppColors.expenseSoft, const Color(0xFFFEE2E2));
      expect(AppColors.transferBlue, const Color(0xFF3B82F6));
      expect(AppColors.transferSoft, const Color(0xFFDBEAFE));
      expect(AppColors.navyHeader, const Color(0xFF141B2D));
      expect(AppColors.textPrimary, const Color(0xFF111827));
      expect(AppColors.textSecondary, const Color(0xFF6B7280));
      expect(AppColors.borderSubtle, const Color(0xFFE5E7EB));
      expect(AppColors.chartPalette.length, 8);

      final theme = AppTheme.lightTheme();
      expect(theme.useMaterial3, isTrue);
      expect(theme.scaffoldBackgroundColor, AppColors.canvasTop);
      expect(AppTheme.elevatedCardDecoration().borderRadius, isNotNull);
      expect(AppTheme.heroGradientDecoration().gradient, isA<LinearGradient>());
      expect(
        AppTheme.canvasBackgroundDecoration.gradient,
        isA<LinearGradient>(),
      );
    });
  });

  group('LocalCacheService', () {
    test('persists locale, privacy toggle, and JSON payloads safely', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final cache = LocalCacheService(prefs);

      expect(cache.getLocale(), AppLocale.en);
      expect(cache.getHideBalances(), isFalse);
      expect(cache.readJson('missing'), isNull);

      await cache.setLocale(AppLocale.bn);
      expect(cache.getLocale(), AppLocale.bn);

      await cache.setLocale(AppLocale.en);
      await cache.setHideBalances(true);
      await cache.saveJson('dashboard_2026-12', {'net_worth_paisa': 124500000});

      expect(cache.getLocale(), AppLocale.en);
      expect(cache.getHideBalances(), isTrue);
      expect(cache.readJson('dashboard_2026-12'), {'net_worth_paisa': 124500000});

      await prefs.setString('corrupt', '{invalid json');
      expect(cache.readJson('corrupt'), isNull);
    });
  });

  group('Bundled font assets', () {
    test('loads all 4 authentic TTF font files from rootBundle', () async {
      const fontPaths = <String>[
        'assets/fonts/NotoSansBengali-Regular.ttf',
        'assets/fonts/NotoSansBengali-Bold.ttf',
        'assets/fonts/Inter-Regular.ttf',
        'assets/fonts/Inter-Bold.ttf',
      ];
      for (final path in fontPaths) {
        final ByteData data = await rootBundle.load(path);
        expect(data.lengthInBytes, greaterThan(10 * 1024), reason: path);
        final Uint8List bytes = data.buffer.asUint8List();
        final bool isTtf = bytes[0] == 0x00 &&
            bytes[1] == 0x01 &&
            bytes[2] == 0x00 &&
            bytes[3] == 0x00;
        final bool isOtf = bytes[0] == 0x4F &&
            bytes[1] == 0x54 &&
            bytes[2] == 0x54 &&
            bytes[3] == 0x4F;
        expect(isTtf || isOtf, isTrue, reason: 'Invalid font header for $path');
      }
    });
  });
}
