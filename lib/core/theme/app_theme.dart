import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Fintech design color tokens across all screens and charts.
///
/// Option B (Dec 2026): the brand colour is teal. `indigoStart`/`indigoEnd`
/// keep their historic names but now hold the teal brand shades.
class AppColors {
  const AppColors._();

  /// True while the app is drawn in its dark colours. Set only by
  /// [AppearanceScope]; every colour below follows it, so never keep one in a
  /// `const`, `final` or `static` field.
  static bool dark = false;

  /// Page background.
  static Color get canvasTop =>
      dark ? const Color(0xFF000000) : const Color(0xFFF3F6F5);
  static Color get canvasBottom =>
      dark ? const Color(0xFF000000) : const Color(0xFFEDF2F0);
  /// Cards and sheets.
  static Color get cardWhite =>
      dark ? const Color(0xFF1C1C1E) : const Color(0xFFFFFFFF);
  /// Boxes and fields inside a card.
  static Color get surfaceMuted =>
      dark ? const Color(0xFF2C2C2E) : const Color(0xFFF3F6F5);
  static Color get borderSubtle =>
      dark ? const Color(0xFF3A3A3C) : const Color(0xFFE5E7EB);
  static Color get textPrimary =>
      dark ? const Color(0xFFF5F5F7) : const Color(0xFF111827);
  static Color get textSecondary =>
      dark ? const Color(0xFFA9A9AF) : const Color(0xFF5F6673);
  /// Brand colour for text, icons and lines. Filled shapes use [brandFill].
  static Color get indigoStart =>
      dark ? const Color(0xFF4FD8BE) : const Color(0xFF0B6E5F);
  static Color get indigoEnd =>
      dark ? const Color(0xFF4FD8BE) : const Color(0xFF0E8A76);
  static Color get royalBlue =>
      dark ? const Color(0xFF4FD8BE) : const Color(0xFF0D9488);
  /// Filled buttons and badges with white on top.
  static Color get brandFill =>
      dark ? const Color(0xFF0C7A69) : const Color(0xFF0B6E5F);
  static Color get brandFillEnd =>
      dark ? const Color(0xFF0C7A69) : const Color(0xFF0E8A76);
  static Color get tealSoft =>
      dark ? const Color(0xFF1D3A35) : const Color(0xFFE3F2EF);
  static Color get tealLine =>
      dark ? const Color(0xFF2B5E54) : const Color(0xFF99F6E4);
  /// Big header blocks: teal by day, a plain card at night.
  static Color get heroDeep =>
      dark ? const Color(0xFF1C1C1E) : const Color(0xFF064E3B);
  static Color get heroStart =>
      dark ? const Color(0xFF1C1C1E) : const Color(0xFF0B6E5F);
  static Color get heroEnd =>
      dark ? const Color(0xFF1C1C1E) : const Color(0xFF0E8A76);
  /// Reads as text (4.5:1). Charts and bars use the bright pair.
  static Color get incomeGreen =>
      dark ? const Color(0xFF4ADE80) : const Color(0xFF15803D);
  static Color get incomeFill => const Color(0xFF15803D);
  static Color get incomeBright =>
      dark ? const Color(0xFF4ADE80) : const Color(0xFF16A34A);
  static Color get incomeSoft =>
      dark ? const Color(0xFF1B3526) : const Color(0xFFDCFCE7);
  static Color get incomeLine =>
      dark ? const Color(0xFF2C5A3D) : const Color(0xFFA7F3D0);
  /// Reads as text. Filled shapes use [expenseFill].
  static Color get expenseRed =>
      dark ? const Color(0xFFFF8A80) : const Color(0xFFB91C1C);
  static Color get expenseFill => const Color(0xFFB91C1C);
  static Color get expenseBright =>
      dark ? const Color(0xFFFF8A80) : const Color(0xFFEF4444);
  static Color get expenseSoft =>
      dark ? const Color(0xFF40292A) : const Color(0xFFFEE2E2);
  static Color get expenseLine =>
      dark ? const Color(0xFF6B3A39) : const Color(0xFFFECACA);
  static Color get warningText =>
      dark ? const Color(0xFFFBBF24) : const Color(0xFF92400E);
  static Color get warningBright =>
      dark ? const Color(0xFFFBBF24) : const Color(0xFFD97706);
  static Color get warningFill => const Color(0xFFB45309);
  static Color get warningSoft =>
      dark ? const Color(0xFF2A2210) : const Color(0xFFFEF3C7);
  static Color get warningLine =>
      dark ? const Color(0xFF54431A) : const Color(0xFFFDE68A);
  static Color get transferBlue =>
      dark ? const Color(0xFF8AB4FF) : const Color(0xFF1D4ED8);
  static Color get transferSoft =>
      dark ? const Color(0xFF232F45) : const Color(0xFFDBEAFE);
  static Color get transferLine =>
      dark ? const Color(0xFF37507A) : const Color(0xFFBFDBFE);
  static Color get purpleText =>
      dark ? const Color(0xFFC4B5FD) : const Color(0xFF6D28D9);
  static Color get purpleFill =>
      dark ? const Color(0xFF6D28D9) : const Color(0xFF7C3AED);
  static Color get purpleSoft =>
      dark ? const Color(0xFF302C40) : const Color(0xFFEDE9FE);
  static Color get purpleLine =>
      dark ? const Color(0xFF4F4770) : const Color(0xFFDDD6FE);
  static Color get pinkText =>
      dark ? const Color(0xFFF9A8D4) : const Color(0xFFBE185D);
  static Color get pinkSoft =>
      dark ? const Color(0xFF3D2734) : const Color(0xFFFCE7F3);
  /// Chart tooltips and other always-dark boxes.
  static Color get navyHeader =>
      dark ? const Color(0xFF2C2C2E) : const Color(0xFF141B2D);

  /// App bars: teal by day, the page colour at night.
  static Color get headerFill =>
      dark ? const Color(0xFF000000) : const Color(0xFF0B6E5F);

  /// Buttons that sit on a big header block.
  static Color get heroButton =>
      dark ? const Color(0xFF2C2C2E) : const Color(0xFFFFFFFF);

  /// Second line of text in a warning box.
  static Color get warningMuted =>
      dark ? const Color(0xFFCDB98A) : const Color(0xFF6B5A3A);

  /// Teal shadow under cards by day; no glow at night.
  static Color get shadowTint =>
      dark ? const Color(0xFF000000) : const Color(0xFF0B6E5F);

  /// Behind an open sheet.
  static Color get scrim =>
      dark ? const Color(0xFF000000) : const Color(0xFF141B2D);

  /// Empty part of a progress bar.
  static Color get track =>
      dark ? const Color(0xFF3A3A3C) : const Color(0xFFEDF2F0);

  /// A category's own colour as a filled card with white text on it.
  static Color filled(Color color) =>
      dark ? Color.lerp(color, const Color(0xFF000000), 0.42)! : color;

  /// A header block's extra gradient colour, dropped at night.
  static Color heroTint(Color color) => dark ? heroStart : color;

  static List<Color> get chartPalette => dark
      ? const <Color>[
          Color(0xFF2BB59F),
          Color(0xFFFF8A80),
          Color(0xFF4ADE80),
          Color(0xFFFBBF24),
          Color(0xFF22D3EE),
          Color(0xFFA78BFA),
          Color(0xFFF472B6),
          Color(0xFF8AB4FF),
        ]
      : const <Color>[
          Color(0xFF0B6E5F),
          Color(0xFFEF4444),
          Color(0xFF16A34A),
          Color(0xFFF59E0B),
          Color(0xFF06B6D4),
          Color(0xFF8B5CF6),
          Color(0xFFEC4899),
          Color(0xFF14B8A6),
        ];

  /// A category's or account's own colour, lightened at night until it reads
  /// on a card. Unchanged by day.
  static Color readable(Color color) {
    if (!dark) {
      return color;
    }
    final double card = cardWhite.computeLuminance() + 0.05;
    Color c = color;
    for (int i = 0; i < 12 && (c.computeLuminance() + 0.05) / card < 4.5; i++) {
      c = Color.lerp(c, const Color(0xFFFFFFFF), 0.12)!;
    }
    return c;
  }
}

/// The seven text sizes of the app. Use these, never a number.
abstract final class AppText {
  static const double caption = 11;
  static const double small = 12;
  static const double label = 13;
  static const double body = 14;
  static const double title = 16;
  static const double heading = 20;
  static const double display = 30;
}

/// Application Material 3 theme and shared fintech surface decorations.
class AppTheme {
  const AppTheme._();

  /// Theme for the colours [AppColors] shows at this moment.
  static ThemeData lightTheme() {
    final bool dark = AppColors.dark;
    final ColorScheme colorScheme = dark
        ? ColorScheme.dark(
            primary: AppColors.indigoStart,
            onPrimary: const Color(0xFF00382F),
            primaryContainer: AppColors.brandFill,
            onPrimaryContainer: Colors.white,
            secondary: AppColors.royalBlue,
            onSecondary: const Color(0xFF00382F),
            secondaryContainer: AppColors.tealSoft,
            onSecondaryContainer: AppColors.indigoStart,
            surface: AppColors.cardWhite,
            onSurface: AppColors.textPrimary,
            surfaceContainerHighest: AppColors.surfaceMuted,
            onSurfaceVariant: AppColors.textSecondary,
            error: AppColors.expenseRed,
            onError: const Color(0xFF450A0A),
            outline: AppColors.borderSubtle,
            outlineVariant: AppColors.borderSubtle,
          )
        : ColorScheme.light(
            primary: AppColors.indigoStart,
            onPrimary: Colors.white,
            secondary: AppColors.royalBlue,
            onSecondary: Colors.white,
            surface: AppColors.cardWhite,
            onSurface: AppColors.textPrimary,
            error: AppColors.expenseRed,
            onError: Colors.white,
            outline: AppColors.borderSubtle,
          );

    final TextTheme baseTextTheme = TextTheme(
      headlineMedium: TextStyle(
        fontSize: AppText.display,
        fontWeight: FontWeight.w700,
        color: AppColors.textPrimary,
        height: 1.25,
      ),
      titleLarge: TextStyle(
        fontSize: AppText.heading,
        fontWeight: FontWeight.w700,
        color: AppColors.textPrimary,
        height: 1.3,
      ),
      titleMedium: TextStyle(
        fontSize: AppText.title,
        fontWeight: FontWeight.w600,
        color: AppColors.textPrimary,
        height: 1.35,
      ),
      bodyLarge: TextStyle(
        fontSize: AppText.body,
        fontWeight: FontWeight.w400,
        color: AppColors.textPrimary,
        height: 1.45,
      ),
      bodyMedium: TextStyle(
        fontSize: AppText.body,
        fontWeight: FontWeight.w400,
        color: AppColors.textSecondary,
        height: 1.45,
      ),
      labelLarge: TextStyle(
        fontSize: AppText.body,
        fontWeight: FontWeight.w600,
        color: AppColors.textPrimary,
      ),
      labelSmall: TextStyle(
        fontSize: AppText.small,
        fontWeight: FontWeight.w500,
        color: AppColors.textSecondary,
      ),
    );

    return ThemeData(
      useMaterial3: true,
      colorScheme: colorScheme,
      fontFamily: 'NotoSansBengali',
      fontFamilyFallback: const <String>['Inter'],
      scaffoldBackgroundColor: AppColors.canvasTop,
      textTheme: baseTextTheme,
      appBarTheme: AppBarTheme(
        backgroundColor: Colors.transparent,
        foregroundColor: AppColors.textPrimary,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        systemOverlayStyle: systemBars,
      ),
      cardTheme: CardThemeData(
        color: AppColors.cardWhite,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(22),
          side: BorderSide(color: AppColors.borderSubtle, width: 0.75),
        ),
      ),
      dividerTheme: DividerThemeData(
        color: AppColors.borderSubtle,
        thickness: 0.75,
        space: 1,
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: AppColors.brandFill,
          foregroundColor: Colors.white,
          minimumSize: const Size(double.infinity, 52),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          textStyle: const TextStyle(
            fontSize: AppText.body,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: AppColors.surfaceMuted,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 14,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide(color: AppColors.borderSubtle),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide(color: AppColors.borderSubtle),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide(
            color: AppColors.indigoStart,
            width: 1.5,
          ),
        ),
      ),
    );
  }

  /// Status and navigation bar icons that read on [AppColors.canvasTop].
  static SystemUiOverlayStyle get systemBars =>
      (AppColors.dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark)
          .copyWith(
        statusBarColor: Colors.transparent,
        systemNavigationBarColor: AppColors.cardWhite,
        systemNavigationBarIconBrightness:
            AppColors.dark ? Brightness.light : Brightness.dark,
      );

  static BoxDecoration get canvasBackgroundDecoration => BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: <Color>[AppColors.canvasTop, AppColors.canvasBottom],
        ),
      );

  static BoxDecoration elevatedCardDecoration({double radius = 22}) =>
      BoxDecoration(
        color: AppColors.cardWhite,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: AppColors.borderSubtle, width: 0.75),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: AppColors.navyHeader.withValues(alpha: 0.05),
            blurRadius: 20,
            offset: const Offset(0, 8),
          ),
        ],
      );

  static BoxDecoration heroGradientDecoration({double radius = 24}) =>
      BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[
            AppColors.heroStart,
            AppColors.heroEnd,
          ],
        ),
        border: AppColors.dark
            ? Border.all(color: AppColors.borderSubtle, width: 0.75)
            : null,
        boxShadow: AppColors.dark ? null : <BoxShadow>[
          BoxShadow(
            color: AppColors.shadowTint.withValues(alpha: 0.28),
            blurRadius: 24,
            offset: const Offset(0, 12),
          ),
        ],
      );
}
