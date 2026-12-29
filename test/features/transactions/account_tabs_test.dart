import 'package:family_finance/core/cache/local_cache_service.dart';
import 'package:family_finance/core/l10n/app_strings.dart';
import 'package:family_finance/core/models/accounting_models.dart';
import 'package:family_finance/core/supabase/supabase_client_provider.dart';
import 'package:family_finance/features/onboarding/onboarding_repository.dart';
import 'package:family_finance/features/transactions/quick_entry_sheet.dart';
import 'package:family_finance/features/transactions/transactions_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

const FamilyMember _head = FamilyMember(
  id: 'head',
  familyId: 'f',
  userId: 'u1',
  displayName: 'Hasan (প্রধান)',
  role: MemberRole.head,
);
const FamilyMember _wife = FamilyMember(
  id: 'wife',
  familyId: 'f',
  userId: 'u2',
  displayName: 'Lina',
  role: MemberRole.member,
);

FamilyAccount _cash(String id, String? owner) => FamilyAccount(
  id: id,
  name: id,
  accountType: AccountType.asset,
  subtype: AccountSubtype.cash,
  ownerMemberId: owner,
  balancePaisa: 100000,
);

final FamilyLedgerMetadata _meta = FamilyLedgerMetadata(
  accounts: <FamilyAccount>[
    _cash('joint-cash', null),
    _cash('wife-cash', 'wife'),
    _cash('head-cash', 'head'),
    const FamilyAccount(
      id: 'cat',
      name: 'Food',
      accountType: AccountType.expense,
      subtype: AccountSubtype.category,
    ),
  ],
  members: const <FamilyMember>[_wife, _head],
  maxLockedMonthEnd: null,
);

Future<void> _pump(
  WidgetTester tester,
  FamilyMember me, {
  TxKind kind = TxKind.expense,
  String? accountId,
}) async {
  tester.view.physicalSize = const Size(360, 1800);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues(<String, Object>{});
  final LocalCacheService cache = LocalCacheService(
    await SharedPreferences.getInstance(),
  );
  await cache.setLocale(AppLocale.bn);
  await tester.pumpWidget(
    ProviderScope(
      key: UniqueKey(),
      overrides: [
        supabaseClientProvider.overrideWithValue(null),
        localCacheServiceProvider.overrideWithValue(cache),
        currentMembershipProvider.overrideWith(
          (Ref ref) async => ActiveFamilyContext(
            family: const Family(
              id: 'f',
              name: 'Test',
              currencyCode: 'BDT',
              currencySymbol: '৳',
            ),
            member: me,
          ),
        ),
        familyLedgerMetadataProvider.overrideWith((Ref ref) async => _meta),
      ],
      child: MaterialApp(
        home: Scaffold(
          body: QuickEntrySheet(initialKind: kind, initialAccountId: accountId),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Finder _pill(String id) => find.byKey(Key('account_pill_$id'));
Finder _tab(String id) => find.byKey(Key('account_tab_$id'));

void main() {
  testWidgets('opens on the tab of whoever writes the entry', (
    WidgetTester tester,
  ) async {
    await _pump(tester, _head);
    expect(_pill('head-cash'), findsOneWidget);
    expect(_pill('wife-cash'), findsNothing);
    expect(_pill('joint-cash'), findsNothing);
    // Me first, joint last; the role is not part of the name.
    expect(find.text('Hasan'), findsOneWidget);
    expect(
      tester.getCenter(_tab('head')).dx,
      lessThan(tester.getCenter(_tab('wife')).dx),
    );
    expect(
      tester.getCenter(_tab('wife')).dx,
      lessThan(tester.getCenter(_tab('joint')).dx),
    );

    await _pump(tester, _wife);
    expect(_pill('wife-cash'), findsOneWidget);
    expect(_pill('head-cash'), findsNothing);
    expect(
      tester.getCenter(_tab('wife')).dx,
      lessThan(tester.getCenter(_tab('head')).dx),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('looking in another tab keeps the choice and says so', (
    WidgetTester tester,
  ) async {
    await _pump(tester, _head);
    await tester.tap(_tab('joint'));
    await tester.pumpAndSettle();
    expect(_pill('joint-cash'), findsOneWidget);
    expect(find.textContaining('বাছা আছে: head-cash'), findsOneWidget);

    await tester.tap(_pill('joint-cash'));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const Key('account_chosen_elsewhere')),
      findsNothing,
    );
  });

  testWidgets('a member sees why others\' accounts cannot be used', (
    WidgetTester tester,
  ) async {
    await _pump(tester, _wife);
    await tester.tap(_tab('head'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('account_tab_locked')), findsOneWidget);
    expect(_pill('head-cash'), findsNothing);
  });

  testWidgets('an account a message already knows opens its own tab', (
    WidgetTester tester,
  ) async {
    await _pump(tester, _head, accountId: 'joint-cash');
    expect(_pill('joint-cash'), findsOneWidget);
  });

  testWidgets('income uses the same tabs', (WidgetTester tester) async {
    await _pump(tester, _wife, kind: TxKind.income);
    expect(_pill('wife-cash'), findsOneWidget);
    expect(_tab('joint'), findsOneWidget);
  });
}
