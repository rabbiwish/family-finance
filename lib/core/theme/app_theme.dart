import 'package:material_ui/material_ui.dart';

/// Fintech design color tokens across all screens and charts.
///
/// Option B (Dec 2026): the brand colour is teal. `indigoStart`/`indigoEnd`
/// keep their historic names but now hold the teal brand shades.
class AppColors {
  const AppColors._();

  static const Color canvasTop = Color(0xFFF3F6F5);
  static const Color canvasBottom = Color(0xFFEDF2F0);
  static const Color cardWhite = Color(0xFFFFFFFF);
  static const Color indigoStart = Color(0xFF0B6E5F);
  static const Color indigoEnd = Color(0xFF0E8A76);
  static const Color royalBlue = Color(0xFF0D9488);
  /// Dark enough to read as text (4.5:1). Charts and bars use the bright pair.
  static const Color incomeGreen = Color(0xFF15803D);
  static const Color incomeBright = Color(0xFF16A34A);
  static const Color incomeSoft = Color(0xFFDCFCE7);
  static const Color expenseRed = Color(0xFFB91C1C);
  static const Color expenseBright = Color(0xFFEF4444);
  static const Color warningText = Color(0xFF92400E);
  static const Color warningBright = Color(0xFFD97706);
  static const Color expenseSoft = Color(0xFFFEE2E2);
  static const Color transferBlue = Color(0xFF1D4ED8);
  static const Color transferSoft = Color(0xFFDBEAFE);
  static const Color navyHeader = Color(0xFF141B2D);
  static const Color textPrimary = Color(0xFF111827);
  static const Color textSecondary = Color(0xFF5F6673);
  static const Color borderSubtle = Color(0xFFE5E7EB);

  static const List<Color> chartPalette = <Color>[
    Color(0xFF0B6E5F),
    Color(0xFFEF4444),
    Color(0xFF16A34A),
    Color(0xFFF59E0B),
    Color(0xFF06B6D4),
    Color(0xFF8B5CF6),
    Color(0xFFEC4899),
    Color(0xFF14B8A6),
  ];
}

/// Application Material 3 theme and shared fintech surface decorations.
class AppTheme {
  const AppTheme._();

  static ThemeData lightTheme() {
    const ColorScheme colorScheme = ColorScheme.light(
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

    const TextTheme baseTextTheme = TextTheme(
      headlineMedium: TextStyle(
        fontSize: 26,
        fontWeight: FontWeight.w700,
        color: AppColors.textPrimary,
        height: 1.25,
      ),
      titleLarge: TextStyle(
        fontSize: 20,
        fontWeight: FontWeight.w700,
        color: AppColors.textPrimary,
        height: 1.3,
      ),
      titleMedium: TextStyle(
        fontSize: 16,
        fontWeight: FontWeight.w600,
        color: AppColors.textPrimary,
        height: 1.35,
      ),
      bodyLarge: TextStyle(
        fontSize: 15,
        fontWeight: FontWeight.w400,
        color: AppColors.textPrimary,
        height: 1.45,
      ),
      bodyMedium: TextStyle(
        fontSize: 14,
        fontWeight: FontWeight.w400,
        color: AppColors.textSecondary,
        height: 1.45,
      ),
      labelLarge: TextStyle(
        fontSize: 14,
        fontWeight: FontWeight.w600,
        color: AppColors.textPrimary,
      ),
      labelSmall: TextStyle(
        fontSize: 12,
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
      appBarTheme: const AppBarTheme(
        backgroundColor: Colors.transparent,
        foregroundColor: AppColors.textPrimary,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
      ),
      cardTheme: CardThemeData(
        color: AppColors.cardWhite,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(22),
          side: const BorderSide(color: AppColors.borderSubtle, width: 0.75),
        ),
      ),
      dividerTheme: const DividerThemeData(
        color: AppColors.borderSubtle,
        thickness: 0.75,
        space: 1,
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: AppColors.indigoStart,
          foregroundColor: Colors.white,
          minimumSize: const Size(double.infinity, 52),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          textStyle: const TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: AppColors.canvasTop,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 14,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: const BorderSide(color: AppColors.borderSubtle),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: const BorderSide(color: AppColors.borderSubtle),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: const BorderSide(
            color: AppColors.indigoStart,
            width: 1.5,
          ),
        ),
      ),
    );
  }

  static BoxDecoration get canvasBackgroundDecoration => const BoxDecoration(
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
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[
            AppColors.indigoStart,
            AppColors.indigoEnd,
          ],
        ),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: AppColors.indigoStart.withValues(alpha: 0.28),
            blurRadius: 24,
            offset: const Offset(0, 12),
          ),
        ],
      );
}
