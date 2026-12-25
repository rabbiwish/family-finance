import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:family_finance/core/cache/local_cache_service.dart';
import 'package:family_finance/core/supabase/supabase_client_provider.dart';
import 'package:family_finance/core/theme/app_theme.dart';
import 'package:family_finance/core/theme/appearance.dart';

double _contrast(Color a, Color b) {
  final double x = a.computeLuminance() + 0.05;
  final double y = b.computeLuminance() + 0.05;
  return x > y ? x / y : y / x;
}

class _Swatch extends StatelessWidget {
  const _Swatch();

  @override
  Widget build(BuildContext context) =>
      ColoredBox(key: const Key('swatch'), color: AppColors.cardWhite);
}

void main() {
  tearDown(() => AppColors.dark = false);

  for (final bool dark in <bool>[false, true]) {
    test('text reads on its background, ${dark ? 'dark' : 'light'}', () {
      AppColors.dark = dark;
      final Map<String, (Color, Color)> pairs = <String, (Color, Color)>{
        for (final (String n, Color bg) in <(String, Color)>[
          ('page', AppColors.canvasTop),
          ('card', AppColors.cardWhite),
          ('inner', AppColors.surfaceMuted),
        ]) ...<String, (Color, Color)>{
          '$n text': (AppColors.textPrimary, bg),
          '$n muted': (AppColors.textSecondary, bg),
          '$n teal': (AppColors.indigoStart, bg),
          '$n income': (AppColors.incomeGreen, bg),
          '$n expense': (AppColors.expenseRed, bg),
          '$n warning': (AppColors.warningText, bg),
          '$n blue': (AppColors.transferBlue, bg),
          '$n purple': (AppColors.purpleText, bg),
          '$n pink': (AppColors.pinkText, bg),
        },
        'teal box': (AppColors.indigoStart, AppColors.tealSoft),
        'income box': (AppColors.incomeGreen, AppColors.incomeSoft),
        'expense box': (AppColors.expenseRed, AppColors.expenseSoft),
        'warning box': (AppColors.warningText, AppColors.warningSoft),
        'blue box': (AppColors.transferBlue, AppColors.transferSoft),
        'purple box': (AppColors.purpleText, AppColors.purpleSoft),
        'pink box': (AppColors.pinkText, AppColors.pinkSoft),
        'teal button': (Colors.white, AppColors.brandFill),
        'income button': (Colors.white, AppColors.incomeFill),
        'expense button': (Colors.white, AppColors.expenseFill),
        'warning button': (Colors.white, AppColors.warningFill),
        'purple button': (Colors.white, AppColors.purpleFill),
        'header': (Colors.white, AppColors.heroStart),
        'header button': (AppColors.indigoStart, AppColors.heroButton),
      };
      final List<String> weak = <String>[
        for (final MapEntry<String, (Color, Color)> p in pairs.entries)
          if (_contrast(p.value.$1, p.value.$2) < 4.5)
            '${p.key} ${_contrast(p.value.$1, p.value.$2).toStringAsFixed(2)}',
      ];
      expect(weak, isEmpty);
    });
  }

  test('any category or account colour reads on a dark card', () {
    AppColors.dark = true;
    for (final int c in <int>[0xFF4338CA, 0xFF475569, 0xFF334155, 0xFF0B6E5F]) {
      expect(
        _contrast(AppColors.readable(Color(c)), AppColors.cardWhite),
        greaterThanOrEqualTo(4.5),
      );
    }
  });

  testWidgets('follows the phone, obeys the setting, repaints const widgets', (
    WidgetTester tester,
  ) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final LocalCacheService cache = LocalCacheService(
      await SharedPreferences.getInstance(),
    );
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [localCacheServiceProvider.overrideWithValue(cache)],
        child: AppearanceScope(
          builder: (BuildContext context) => MaterialApp(
            theme: AppTheme.lightTheme(),
            home: const Scaffold(
              body: Column(
                children: <Widget>[
                  ThemeChoiceTile(isBengali: true),
                  TextField(key: Key('field')),
                  Expanded(child: _Swatch()),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    Color swatch() =>
        tester.widget<ColoredBox>(find.byKey(const Key('swatch'))).color;
    expect(swatch(), const Color(0xFF1C1C1E));

    await tester.enterText(find.byKey(const Key('field')), 'লেখা');
    await tester.tap(find.text('লাইট'));
    await tester.pumpAndSettle();
    expect(swatch(), const Color(0xFFFFFFFF));
    expect(find.text('লেখা'), findsOneWidget);
    expect(cache.readJson('app_theme')!['mode'], 'light');

    await tester.tap(find.text('ফোনের মতো'));
    await tester.pumpAndSettle();
    expect(swatch(), const Color(0xFF1C1C1E));
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
    await tester.pumpAndSettle();
    expect(swatch(), const Color(0xFFFFFFFF));
  });

  test('screens use named text sizes and never store a live colour', () {
    final List<String> bad = <String>[];
    for (final File f
        in Directory('lib').listSync(recursive: true).whereType<File>()) {
      final String path = f.path.replaceAll(r'\', '/');
      if (!path.endsWith('.dart') || path.contains('pdf')) {
        continue;
      }
      final String code = f.readAsStringSync();
      for (final RegExp rule in <RegExp>[
        RegExp(r'fontSize: ?\d'),
        RegExp(r'^(  static )?(late )?final [^;(]*= [^;]*AppColors\.', multiLine: true),
      ]) {
        for (final RegExpMatch m in rule.allMatches(code)) {
          bad.add('$path: ${m.group(0)}');
        }
      }
    }
    expect(bad, isEmpty);
  });
}
