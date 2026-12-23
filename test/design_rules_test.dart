import 'dart:io';

import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:family_finance/core/cache/local_cache_service.dart';
import 'package:family_finance/core/demo/demo_ledger_store.dart';
import 'package:family_finance/core/supabase/supabase_client_provider.dart';
import 'package:family_finance/core/theme/app_theme.dart';
import 'package:family_finance/features/auth/auth_repository.dart';
import 'package:family_finance/features/dashboard/dashboard_provider.dart';
import 'package:family_finance/features/dashboard/dashboard_screen.dart';
import 'package:family_finance/features/dashboard/home_shortcuts.dart';
import 'package:family_finance/features/dues/dues_repository.dart';
import 'package:family_finance/features/onboarding/onboarding_repository.dart';
import 'package:family_finance/features/planning/planning_repository.dart';
import 'package:family_finance/features/reports/reports_repository.dart';
import 'package:family_finance/features/reports/reports_screen.dart';
import 'package:family_finance/features/transactions/transactions_repository.dart';
import 'package:family_finance/features/transactions/transactions_screen.dart';

Future<LocalCacheService> _open(
  WidgetTester tester,
  Widget page, {
  double textScale = 1,
}) async {
  SharedPreferences.setMockInitialValues(<String, Object>{'app_locale': 'bn'});
  final LocalCacheService cache = LocalCacheService(
    await SharedPreferences.getInstance(),
  );
  final DemoLedgerStore store = DemoLedgerStore();
  tester.view
    ..physicalSize = const Size(390, 4200)
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        localCacheServiceProvider.overrideWithValue(cache),
        authRepositoryProvider.overrideWithValue(store),
        onboardingRepositoryProvider.overrideWithValue(store),
        dashboardRepositoryProvider.overrideWithValue(store),
        transactionsRepositoryProvider.overrideWithValue(store),
        reportsRepositoryProvider.overrideWithValue(store),
        planningRepositoryProvider.overrideWithValue(store),
        duesRepositoryProvider.overrideWithValue(demoDuesRepository()),
      ],
      child: MaterialApp(
        theme: AppTheme.lightTheme(),
        builder: (BuildContext c, Widget? child) => MediaQuery(
          data: MediaQuery.of(
            c,
          ).copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: Scaffold(body: page),
      ),
    ),
  );
  for (int i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 200));
  }
  return cache;
}

/// Lets the timers of the demo data finish.
Future<void> _close(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 61));
}

List<String> _smallTargets(WidgetTester tester) {
  final List<String> small = <String>[];
  void walk(SemanticsNode node) {
    final SemanticsData d = node.getSemanticsData();
    if (d.hasAction(SemanticsAction.tap) &&
        (node.rect.width < 43.9 || node.rect.height < 43.9)) {
      small.add('${d.label} ${d.tooltip} ${node.rect.size}');
    }
    node.visitChildren((SemanticsNode c) {
      walk(c);
      return true;
    });
  }

  walk(tester.binding.renderViews.first.owner!.semanticsOwner!.rootSemanticsNode!);
  return small;
}

void main() {
  // Real fonts: the test's placeholder font is far wider than any phone font.
  setUpAll(() async {
    for (final String family in <String>['NotoSansBengali', 'Inter']) {
      final FontLoader loader = FontLoader(family);
      for (final String weight in <String>['Regular', 'Bold']) {
        final File file = File('assets/fonts/$family-$weight.ttf');
        loader.addFont(
          Future<ByteData>.value(
            ByteData.sublistView(file.readAsBytesSync()),
          ),
        );
      }
      await loader.load();
    }
  });
  final Map<String, Widget> pages = <String, Widget>{
    'Home': const DashboardScreen(),
    'Transactions': const TransactionsScreen(),
    'Reports': const ReportsScreen(),
  };

  for (final MapEntry<String, Widget> page in pages.entries) {
    testWidgets('${page.key}: every touch area is at least 44 pt', (
      WidgetTester tester,
    ) async {
      final SemanticsHandle handle = tester.ensureSemantics();
      await _open(tester, page.value);
      final List<String> small = _smallTargets(tester);
      handle.dispose();
      await _close(tester);
      expect(small, isEmpty);
    });

    testWidgets('${page.key}: nothing overflows at double text size', (
      WidgetTester tester,
    ) async {
      await _open(tester, page.value, textScale: 2);
      expect(tester.takeException(), isNull);
      await _close(tester);
    });
  }

  testWidgets('to-do: the used-up budget is shown first, the rest one tap away', (
    WidgetTester tester,
  ) async {
    await _open(tester, const DashboardScreen());
    final Finder card = find.byKey(const Key('home_todo_card'));
    final Finder over = find.descendant(
      of: card,
      matching: find.textContaining('বাজেট শেষ'),
    );
    expect(over, findsWidgets);
    final Finder warning = find.descendant(
      of: card,
      matching: find.textContaining('বাজেটের'),
    );
    expect(
      tester.getTopLeft(over.first).dy,
      lessThan(tester.getTopLeft(warning.first).dy),
    );
    final int before = find
        .descendant(of: card, matching: find.byType(InkWell))
        .evaluate()
        .length;
    await tester.tap(find.byKey(const Key('home_todo_more')));
    await tester.pump(const Duration(milliseconds: 300));
    expect(
      find.descendant(of: card, matching: find.byType(InkWell)).evaluate().length,
      greaterThan(before),
    );
    await _close(tester);
  });

  testWidgets('shortcuts: seven and "all"; arranging changes which seven', (
    WidgetTester tester,
  ) async {
    final LocalCacheService cache = await _open(
      tester,
      const DashboardScreen(),
    );
    expect(find.byKey(const Key('quick_action_budgets')), findsOneWidget);
    expect(find.byKey(const Key('quick_action_zakat')), findsNothing);
    await tester.tap(find.byKey(const Key('quick_action_all')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('sheet_quick_action_zakat')), findsOneWidget);
    final ProviderContainer container = ProviderScope.containerOf(
      tester.element(find.byKey(const Key('shortcuts_arrange'))),
    );
    await container.read(homeShortcutOrderProvider.notifier).save(<String>[
      'quick_action_zakat',
    ]);
    await tester.pump();
    expect(find.byKey(const Key('quick_action_zakat')), findsOneWidget);
    expect(cache.readJson('home_shortcut_order')!['keys'], <String>[
      'quick_action_zakat',
    ]);
    await _close(tester);
  });

  test('saved order first, then defaults, unknown keys ignored', () {
    expect(
      orderedByKeys<String>(
        <String>['x', 'quick_action_loans', 'quick_action_budgets'],
        <String>['gone', 'x'],
        (String s) => s,
      ),
      <String>['x', 'quick_action_budgets', 'quick_action_loans'],
    );
  });
}
