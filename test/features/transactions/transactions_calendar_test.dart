import 'package:family_finance/core/cache/local_cache_service.dart';
import 'package:family_finance/core/l10n/app_strings.dart';
import 'package:family_finance/core/models/accounting_models.dart';
import 'package:family_finance/core/theme/app_theme.dart';
import 'package:family_finance/core/supabase/supabase_client_provider.dart';
import 'package:family_finance/features/onboarding/onboarding_repository.dart';
import 'package:family_finance/features/transactions/transactions_calendar_screen.dart';
import 'package:family_finance/features/transactions/transactions_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

final DateTime _month = DateTime(2026, 11);

JournalEntrySummary _e(String id, int day, TxKind kind, int paisa) =>
    JournalEntrySummary(
      id: id,
      entryDate: DateTime(2026, 11, day),
      txKind: kind,
      amountPaisa: paisa,
      primaryAccountName: 'entry-$id',
      secondaryAccountName: 'cash',
      attributedMemberId: 'm1',
      attributedMemberName: '',
      createdByMemberId: 'm1',
      createdAt: _month,
      description: '',
      status: EntryStatus.posted,
    );

/// Filters by type like the server does.
class _Repo implements TransactionsRepository {
  @override
  Future<List<JournalEntrySummary>> listTransactions(
    String familyId,
    TransactionFilter filter,
  ) async =>
      <JournalEntrySummary>[
        _e('pay', 5, TxKind.income, 5000000),
        _e('food', 5, TxKind.expense, 120000),
        _e('move', 5, TxKind.transfer, 300000),
        _e('bus', 9, TxKind.expense, 3000),
      ]
          .where((JournalEntrySummary e) =>
              filter.txKind == null || e.txKind == filter.txKind)
          .toList();

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

const ActiveFamilyContext _family = ActiveFamilyContext(
  family: Family(
    id: 'f1',
    name: 'Test',
    currencyCode: 'BDT',
    currencySymbol: '৳',
  ),
  member: FamilyMember(
    id: 'm1',
    familyId: 'f1',
    userId: 'u1',
    displayName: 'Member One',
    role: MemberRole.head,
    isActive: true,
  ),
);

class _Bn extends AppLocaleNotifier {
  @override
  AppLocale build() => AppLocale.bn;
}

Future<ProviderContainer> _open(
  WidgetTester tester, {
  TxKind? listTab,
  double textScale = 1,
}) async {
  tester.view.physicalSize = const Size(360, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues(<String, Object>{});
  final SharedPreferences prefs = await SharedPreferences.getInstance();
  final ProviderContainer c = ProviderContainer(
    overrides: [
      localCacheServiceProvider.overrideWithValue(LocalCacheService(prefs)),
      appLocaleProvider.overrideWith(_Bn.new),
      transactionsRepositoryProvider.overrideWithValue(_Repo()),
      currentMembershipProvider.overrideWith((Ref ref) async => _family),
      familyLedgerMetadataProvider.overrideWith(
        (Ref ref) async => FamilyLedgerMetadata(
          accounts: const <FamilyAccount>[],
          members: <FamilyMember>[_family.member],
          maxLockedMonthEnd: null,
        ),
      ),
    ],
  );
  addTearDown(c.dispose);
  c.read(transactionFilterProvider.notifier)
    ..setYearMonth('2026-11')
    ..setTxKind(listTab);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: c,
      child: MaterialApp(
        theme: AppTheme.lightTheme(),
        home: MediaQuery(
          data: MediaQueryData(
            size: const Size(360, 900),
            textScaler: TextScaler.linear(textScale),
          ),
          child: const TransactionsCalendarScreen(),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return c;
}

Finder _inDay(int day, String text) => find.descendant(
      of: find.byKey(Key('calendar_day_$day')),
      matching: find.text(text),
    );

void main() {
  testWidgets('all types: income, expense and a transfer dot in one day',
      (WidgetTester tester) async {
    await _open(tester);
    expect(_inDay(5, '+৫০k'), findsOneWidget);
    expect(_inDay(5, '-১.২k'), findsOneWidget);
    expect(find.byKey(const Key('calendar_transfer_dot_5')), findsOneWidget);
    expect(find.byKey(const Key('calendar_transfer_dot_9')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('opened from the income tab, every type is still there',
      (WidgetTester tester) async {
    final ProviderContainer c = await _open(tester, listTab: TxKind.income);
    expect(_inDay(5, '৫০k'), findsOneWidget);

    await tester.tap(find.byKey(const Key('calendar_filter_expense')));
    await tester.pumpAndSettle();
    expect(_inDay(5, '১.২k'), findsOneWidget);
    expect(_inDay(9, '৩০'), findsOneWidget);

    await tester.tap(find.byKey(const Key('calendar_filter_transfer')));
    await tester.pumpAndSettle();
    expect(_inDay(5, '৩k'), findsOneWidget);
    expect(_inDay(9, '৩০'), findsNothing);
    // The list keeps its own tab.
    expect(c.read(transactionFilterProvider).txKind, TxKind.income);
  });

  testWidgets('a day opens only the chosen type', (WidgetTester tester) async {
    await _open(tester, listTab: TxKind.transfer);
    await tester.tap(find.byKey(const Key('calendar_day_5')));
    await tester.pumpAndSettle();
    expect(find.text('entry-move'), findsOneWidget);
    expect(find.text('entry-food'), findsNothing);
  });

  testWidgets('says when a member filter narrows the month',
      (WidgetTester tester) async {
    final ProviderContainer c = await _open(tester);
    expect(find.byKey(const Key('calendar_filter_note')), findsNothing);
    c.read(transactionFilterProvider.notifier).setMemberId('m1');
    await tester.pumpAndSettle();
    expect(find.textContaining('Member One'), findsOneWidget);
  });

  testWidgets('large text does not overflow at 360 px',
      (WidgetTester tester) async {
    await _open(tester, textScale: 1.6);
    expect(tester.takeException(), isNull);
  });
}
