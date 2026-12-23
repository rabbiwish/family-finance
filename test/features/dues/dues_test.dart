import 'package:family_finance/core/cache/local_cache_service.dart';
import 'package:family_finance/core/models/accounting_models.dart';
import 'package:family_finance/core/supabase/supabase_client_provider.dart';
import 'package:family_finance/core/theme/app_theme.dart';
import 'package:family_finance/features/dues/dues_models.dart';
import 'package:family_finance/features/dues/dues_repository.dart';
import 'package:family_finance/features/dues/dues_screen.dart';
import 'package:family_finance/features/onboarding/onboarding_repository.dart';
import 'package:family_finance/features/transactions/transactions_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

const ActiveFamilyContext _membership = ActiveFamilyContext(
  family: Family(
    id: 'fam-1',
    name: 'Test family',
    currencyCode: 'BDT',
    currencySymbol: '৳',
  ),
  member: FamilyMember(
    id: 'mem-1',
    familyId: 'fam-1',
    userId: 'user-1',
    displayName: 'Head',
    role: MemberRole.head,
  ),
);

const FamilyLedgerMetadata _meta = FamilyLedgerMetadata(
  accounts: <FamilyAccount>[
    FamilyAccount(
      id: 'acc-cash',
      name: 'হাতের টাকা',
      accountType: AccountType.asset,
      subtype: AccountSubtype.cash,
      balancePaisa: 5000000,
    ),
    FamilyAccount(
      id: 'acc-bkash',
      name: 'বিকাশ',
      accountType: AccountType.asset,
      subtype: AccountSubtype.mfs,
      balancePaisa: 2000000,
    ),
    FamilyAccount(
      id: 'acc-card',
      name: 'City Card',
      accountType: AccountType.liability,
      subtype: AccountSubtype.creditCard,
      balancePaisa: 0,
    ),
  ],
  members: <FamilyMember>[
    FamilyMember(
      id: 'mem-1',
      familyId: 'fam-1',
      userId: 'user-1',
      displayName: 'Head',
      role: MemberRole.head,
    ),
  ],
  maxLockedMonthEnd: null,
);

void main() {
  group('InMemoryDuesRepository', () {
    test('lend, partial return, write-off, borrow and deposits keep balances',
        () async {
      final InMemoryDuesRepository repo = InMemoryDuesRepository();
      final String id = await repo.saveContact(
        familyId: 'f',
        data: <String, dynamic>{'name': 'Karim'},
      );
      final DateTime d = DateTime(2026, 12, 13);
      Future<void> rec(DueAction a, int paisa, {DateTime? due}) => repo
          .record(
            familyId: 'f',
            clientTxId: '$a-$paisa',
            contactId: id,
            action: a,
            amountPaisa: paisa,
            cashAccountId: 'acc-cash',
            date: d,
            dueDate: due,
          )
          .then((_) {});

      await rec(DueAction.lend, 50000, due: DateTime(2026, 12, 20));
      await rec(DueAction.collect, 20000);
      await rec(DueAction.writeOff, 5000);
      await rec(DueAction.borrow, 10000);
      await rec(DueAction.holdIn, 7000);

      DueContact c = (await repo.listContacts('f')).single;
      expect(c.receivablePaisa, 25000);
      expect(c.payablePaisa, 10000);
      expect(c.heldPaisa, 7000);
      expect(c.dueDate, DateTime(2026, 12, 20));
      expect(c.isOverdue(DateTime(2026, 12, 21)), isTrue);
      expect(c.isOverdue(DateTime(2026, 12, 19)), isFalse);

      // Cannot collect more than is open.
      expect(
        () => rec(DueAction.collect, 30000),
        throwsA(isA<StateError>()),
      );

      await rec(DueAction.collect, 25000);
      await rec(DueAction.repay, 10000);
      c = (await repo.listContacts('f')).single;
      expect(c.receivablePaisa, 0);
      expect(c.payablePaisa, 0);
      expect(c.dueDate, isNull, reason: 'due date clears once nothing is owed');
      expect(c.isSettled, isFalse, reason: 'আমানত is still held');

      await rec(DueAction.holdOut, 7000);
      c = (await repo.listContacts('f')).single;
      expect(c.isSettled, isTrue);
      expect((await repo.history('f', id)).length, 8);
    });

    test('summary totals and action rules', () {
      const DuesSummary sum = DuesSummary(<DueContact>[
        DueContact(id: 'a', name: 'A', receivablePaisa: 100),
        DueContact(id: 'b', name: 'B', payablePaisa: 40, heldPaisa: 5),
        DueContact(id: 'c', name: 'C'),
      ]);
      expect(sum.receivablePaisa, 100);
      expect(sum.payablePaisa, 40);
      expect(sum.heldPaisa, 5);
      expect(sum.open.length, 2);
      expect(sum.settled.single.id, 'c');
      expect(DueAction.writeOff.needsCashAccount, isFalse);
      expect(DueAction.collect.reducesBalance, isTrue);
      expect(DueAction.borrow.isCashIn, isTrue);
      expect(DueAction.fromCode('HOLD_OUT'), DueAction.holdOut);
    });
  });

  group('DuesScreen', () {
    late InMemoryDuesRepository repo;

    Future<void> pump(WidgetTester tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'app_locale': 'bn',
      });
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            localCacheServiceProvider
                .overrideWithValue(LocalCacheService(prefs)),
            currentMembershipProvider.overrideWith((Ref ref) async => _membership),
            familyLedgerMetadataProvider.overrideWith((Ref ref) async => _meta),
            duesRepositoryProvider.overrideWithValue(repo),
          ],
          child: MaterialApp(
            theme: AppTheme.lightTheme(),
            home: const DuesScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('shows totals and people, opens a person and records a return',
        (WidgetTester tester) async {
      repo = InMemoryDuesRepository(
        seed: const <DueContact>[
          DueContact(id: 'p1', name: 'করিম', receivablePaisa: 500000),
          DueContact(id: 'p2', name: 'মামা', payablePaisa: 100000),
          DueContact(id: 'p3', name: 'পুরনো'),
        ],
      );
      await pump(tester);

      expect(find.byKey(const Key('dues_totals_card')), findsOneWidget);
      expect(find.text('করিম'), findsOneWidget);
      expect(find.text('মামা'), findsOneWidget);
      // Settled people are folded away.
      expect(find.text('পুরনো'), findsNothing);
      await tester.tap(find.byKey(const Key('dues_toggle_settled')));
      await tester.pumpAndSettle();
      expect(find.text('পুরনো'), findsOneWidget);

      await tester.tap(find.byKey(const Key('due_contact_p1')));
      await tester.pumpAndSettle();
      expect(find.byType(DuePersonScreen), findsOneWidget);

      await tester.tap(find.byKey(const Key('due_action_COLLECT')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('due_amount_input')), '2000');
      await tester.tap(find.byKey(const Key('save_due_entry_button')));
      await tester.pumpAndSettle();

      final DueContact karim = (await repo.listContacts('fam-1'))
          .firstWhere((DueContact c) => c.id == 'p1');
      expect(karim.receivablePaisa, 300000);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a credit card can be picked to lend, but not to borrow',
        (WidgetTester tester) async {
      repo = InMemoryDuesRepository(
        seed: const <DueContact>[
          DueContact(id: 'p1', name: 'করিম', receivablePaisa: 500000),
        ],
      );
      await pump(tester);
      await tester.tap(find.byKey(const Key('due_contact_p1')));
      await tester.pumpAndSettle();

      for (final (String action, bool hasCard) in <(String, bool)>[
        ('LEND', true),
        ('BORROW', false),
      ]) {
        await tester.tap(find.byKey(Key('due_action_$action')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('due_cash_account_dropdown')));
        await tester.pumpAndSettle();
        expect(
          find.textContaining('City Card (ক্রেডিট কার্ড)'),
          hasCard ? findsWidgets : findsNothing,
          reason: action,
        );
        // Close the menu, then the sheet.
        await tester.tapAt(const Offset(5, 5));
        await tester.pumpAndSettle();
        await tester.tapAt(const Offset(5, 5));
        await tester.pumpAndSettle();
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('adds a new person from the empty state',
        (WidgetTester tester) async {
      repo = InMemoryDuesRepository();
      await pump(tester);

      await tester.tap(find.byKey(const Key('add_due_person_button')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('due_contact_name_input')),
        'সাব্বির',
      );
      await tester.tap(find.byKey(const Key('save_due_contact_button')));
      await tester.pumpAndSettle();

      expect((await repo.listContacts('fam-1')).single.name, 'সাব্বির');
      // Lands on the new person's page.
      expect(find.byType(DuePersonScreen), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('history row: edit moves the entry to another account, delete restores',
        (WidgetTester tester) async {
      repo = InMemoryDuesRepository(
        seed: const <DueContact>[DueContact(id: 'p1', name: 'একরাম ভাই')],
      );
      final String entryId = await repo.record(
        familyId: 'fam-1',
        clientTxId: 'c1',
        contactId: 'p1',
        action: DueAction.lend,
        amountPaisa: 1000000,
        cashAccountId: 'acc-bkash',
        date: DateTime(2026, 12, 13),
      );
      await pump(tester);
      await tester.tap(find.byKey(const Key('due_contact_p1')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(Key('due_history_$entryId')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('due_entry_edit')));
      await tester.pumpAndSettle();

      // Prefilled with the old values.
      expect(find.text('10000'), findsOneWidget);
      await tester.tap(find.byKey(const Key('due_cash_account_dropdown')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('হাতের টাকা').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('save_due_entry_button')));
      await tester.pumpAndSettle();

      List<DueHistoryItem> h = await repo.history('fam-1', 'p1');
      expect(h.single.accountId, 'acc-cash');
      expect(h.single.amountPaisa, 1000000);
      expect((await repo.listContacts('fam-1')).single.receivablePaisa, 1000000);

      await tester.tap(find.byKey(Key('due_history_${h.single.entryId}')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('due_entry_delete')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('confirm_delete_due_entry')));
      await tester.pumpAndSettle();

      h = await repo.history('fam-1', 'p1');
      expect(h, isEmpty);
      expect((await repo.listContacts('fam-1')).single.receivablePaisa, 0);
      expect(tester.takeException(), isNull);
    });
  });
}
