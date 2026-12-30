import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:family_finance/app.dart';
import 'package:family_finance/core/cache/local_cache_service.dart';
import 'package:family_finance/core/cache/stored_copies.dart';
import 'package:family_finance/core/models/accounting_models.dart';
import 'package:family_finance/core/supabase/supabase_client_provider.dart';
import 'package:family_finance/features/auth/auth_repository.dart';
import 'package:family_finance/features/auth/login_screen.dart';
import 'package:family_finance/features/credit_cards/credit_card_emi_models.dart';
import 'package:family_finance/features/credit_cards/credit_card_models.dart';
import 'package:family_finance/features/dues/dues_models.dart';
import 'package:family_finance/features/loans/loan_models.dart';
import 'package:family_finance/features/onboarding/family_setup_screen.dart';
import 'package:family_finance/features/onboarding/onboarding_repository.dart';
import 'package:family_finance/features/recurring/recurring_bill_models.dart';
import 'package:family_finance/features/shell/main_shell_scaffold.dart';

const Object _offline = 'ClientException with SocketException: Failed host lookup';
const AuthUserSnapshot _me = AuthUserSnapshot(id: 'user-1');

ActiveFamilyContext _family([String name = 'Test Family']) =>
    ActiveFamilyContext(
      family: Family(
        id: 'fam-1',
        name: name,
        currencyCode: 'BDT',
        currencySymbol: '৳',
      ),
      member: const FamilyMember(
        id: 'mem-1',
        familyId: 'fam-1',
        userId: 'user-1',
        displayName: 'Tester',
        role: MemberRole.head,
      ),
    );

class _Auth implements AuthRepository {
  _Auth(this._user);

  AuthUserSnapshot? _user;
  final StreamController<AuthUserSnapshot?> _c =
      StreamController<AuthUserSnapshot?>.broadcast();

  void emit(AuthUserSnapshot? u) {
    _user = u;
    _c.add(u);
  }

  @override
  AuthUserSnapshot? get currentUser => _user;

  @override
  Stream<AuthUserSnapshot?> authStateChanges() async* {
    yield _user;
    yield* _c.stream;
  }

  @override
  Future<void> signOut() async => emit(null);

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _Onboarding implements OnboardingRepository {
  _Onboarding(this.answer);

  Future<ActiveFamilyContext?> Function() answer;

  @override
  Future<ActiveFamilyContext?> fetchActiveFamilyContext(String userId) =>
      answer();

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

String _storedFamily({String userId = 'user-1'}) => jsonEncode(<String, dynamic>{
  'user_id': userId,
  'family': _family().family.toJson(),
  'member': _family().member.toJson(),
});

Future<SharedPreferences> _pump(
  WidgetTester tester,
  _Auth auth,
  _Onboarding onboarding, {
  Map<String, Object> prefs = const <String, Object>{},
}) async {
  SharedPreferences.setMockInitialValues(prefs);
  final SharedPreferences p = await SharedPreferences.getInstance();
  await tester.pumpWidget(
    ProviderScope(
      key: UniqueKey(),
      overrides: [
        localCacheServiceProvider.overrideWithValue(LocalCacheService(p)),
        supabaseConfigProvider.overrideWithValue(
          const SupabaseConfig(url: 'https://demo.supabase.co', anonKey: 'k'),
        ),
        authRepositoryProvider.overrideWithValue(auth),
        onboardingRepositoryProvider.overrideWithValue(onboarding),
      ],
      child: const FamilyFinanceApp(),
    ),
  );
  for (int i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
  return p;
}

Future<void> _close(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 40));
}

void main() {
  group('start', () {
    testWidgets('signed in: Home opens while the server stays silent', (
      WidgetTester tester,
    ) async {
      await _pump(
        tester,
        _Auth(_me),
        _Onboarding(() => Completer<ActiveFamilyContext?>().future),
        prefs: <String, Object>{'cached_membership': _storedFamily()},
      );
      expect(find.byType(MainShellScaffold), findsOneWidget);
      expect(find.byType(LoginScreen), findsNothing);
      await _close(tester);
    });

    testWidgets('no connection: Home opens and says the data is stored', (
      WidgetTester tester,
    ) async {
      await _pump(
        tester,
        _Auth(_me),
        _Onboarding(() => Future<ActiveFamilyContext?>.error(_offline)),
        prefs: <String, Object>{'cached_membership': _storedFamily()},
      );
      expect(find.byType(MainShellScaffold), findsOneWidget);
      expect(find.byKey(const Key('stored_copy_notice')), findsOneWidget);
      await _close(tester);
    });

    testWidgets('the connection comes back: the bar goes and figures reload', (
      WidgetTester tester,
    ) async {
      final _Onboarding server = _Onboarding(
        () => Future<ActiveFamilyContext?>.error(_offline),
      );
      await _pump(
        tester,
        _Auth(_me),
        server,
        prefs: <String, Object>{'cached_membership': _storedFamily()},
      );
      expect(find.byKey(const Key('stored_copy_notice')), findsOneWidget);
      server.answer = () async => _family('New Name');
      await tester.pump(const Duration(seconds: 16));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byKey(const Key('stored_copy_notice')), findsNothing);
      expect(find.text('New Name'), findsOneWidget);
      await _close(tester);
    });

    testWidgets('removed from the family: the server answer wins', (
      WidgetTester tester,
    ) async {
      final SharedPreferences p = await _pump(
        tester,
        _Auth(_me),
        _Onboarding(() async => null),
        prefs: <String, Object>{'cached_membership': _storedFamily()},
      );
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byType(FamilySetupScreen), findsOneWidget);
      expect(p.containsKey('cached_membership'), isFalse);
      await _close(tester);
    });

    testWidgets("another person's stored family is not used", (
      WidgetTester tester,
    ) async {
      await _pump(
        tester,
        _Auth(_me),
        _Onboarding(() => Completer<ActiveFamilyContext?>().future),
        prefs: <String, Object>{
          'cached_membership': _storedFamily(userId: 'someone-else'),
        },
      );
      expect(find.byType(MainShellScaffold), findsNothing);
      expect(find.byKey(const Key('start_screen')), findsOneWidget);
      expect(find.byType(LoginScreen), findsNothing);
      await _close(tester);
    });

    testWidgets('a server error never leads to the setup or login page', (
      WidgetTester tester,
    ) async {
      await _pump(
        tester,
        _Auth(_me),
        _Onboarding(
          () => Future<ActiveFamilyContext?>.error(
            const PostgrestException(message: 'down', code: '503'),
          ),
        ),
      );
      expect(find.byType(FamilySetupScreen), findsNothing);
      expect(find.byType(LoginScreen), findsNothing);
      expect(find.byKey(const Key('start_retry')), findsOneWidget);
      await _close(tester);
    });

    testWidgets('signing out shows login and removes the copies', (
      WidgetTester tester,
    ) async {
      final _Auth auth = _Auth(_me);
      final SharedPreferences p = await _pump(
        tester,
        auth,
        _Onboarding(() async => _family()),
        prefs: <String, Object>{
          'cached_membership': _storedFamily(),
          'copy_dues_fam-1': '{}',
          'dashboard_fam-1_2026-12': '{}',
          'offline_tx_queue': '{"items":[]}',
          'app_locale': 'bn',
        },
      );
      expect(find.byType(MainShellScaffold), findsOneWidget);
      auth.emit(null);
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byType(LoginScreen), findsOneWidget);
      expect(p.getKeys(), containsAll(<String>['offline_tx_queue', 'app_locale']));
      expect(
        p.getKeys().where(
          (String k) =>
              k.startsWith('copy_') ||
              k.startsWith('dashboard_') ||
              k == 'cached_membership',
        ),
        isEmpty,
      );
      await _close(tester);
    });
  });

  group('StoredCopies.load', () {
    late StoredCopies copies;
    late Future<int> Function() server;
    late FutureProvider<int> provider;
    late ProviderContainer container;

    setUp(() async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'copy_x': jsonEncode(<String, dynamic>{
          'saved_at': '2026-12-30T10:30:00',
          'copy_data': 1,
        }),
      });
      copies = StoredCopies(
        LocalCacheService(await SharedPreferences.getInstance()),
      );
      provider = FutureProvider<int>(
        (Ref ref) => copies.load<int>(
          ref,
          'copy_x',
          fetch: () => server(),
          encode: (int v) => v,
          decode: (Object? d) => d! as int,
        ),
        retry: (int _, Object _) => null,
      );
      container = ProviderContainer();
    });
    Future<int> read() {
      container.listen(provider, (_, _) {}, onError: (_, _) {});
      return container.read(provider.future);
    }

    tearDown(() => container.dispose());

    test('a quick answer is used and stored', () async {
      server = () async => 2;
      expect(await read(), 2);
      expect(copies.shown.value, isEmpty);
    });

    test('a slow answer: copy first, then the new figure by itself', () async {
      final Completer<int> slow = Completer<int>();
      int calls = 0;
      server = () {
        calls++;
        return slow.future;
      };
      expect(await read(), 1);
      slow.complete(2);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(await read(), 2);
      expect(calls, 1);
    });

    test('no connection: the copy, marked with its time', () async {
      server = () => Future<int>.error(_offline);
      expect(await read(), 1);
      expect(copies.shown.value['copy_x'], DateTime(2026, 12, 30, 10, 30));
    });

    test('a refusal by the server is not hidden behind a copy', () async {
      server = () => Future<int>.error(
        const PostgrestException(message: 'NOT_ALLOWED'),
      );
      await expectLater(
        read(),
        throwsA(isA<PostgrestException>()),
      );
    });
  });

  test('asking for the family again reloads the lists that depend on it', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final ProviderContainer c = ProviderContainer(
      overrides: [
        localCacheServiceProvider.overrideWithValue(
          LocalCacheService(await SharedPreferences.getInstance()),
        ),
        authRepositoryProvider.overrideWithValue(_Auth(_me)),
        onboardingRepositoryProvider.overrideWithValue(
          _Onboarding(() async => _family()),
        ),
      ],
    );
    addTearDown(c.dispose);
    int loads = 0;
    final FutureProvider<int> list = FutureProvider<int>((Ref ref) async {
      await ref.watch(currentMembershipProvider.future);
      if (++loads == 1) {
        throw StateError('no connection');
      }
      return loads;
    }, retry: (int _, Object _) => null);
    c.listen(list, (_, _) {}, onError: (_, _) {});
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(c.read(list).hasError, isTrue);
    c.invalidate(currentMembershipProvider);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(c.read(list).value, 2);
  });

  test('stored rows come back the same', () {
    void same(
      Map<String, dynamic> json,
      Map<String, dynamic> Function(Map<String, dynamic>) roundTrip,
    ) => expect(
      roundTrip(jsonDecode(jsonEncode(json)) as Map<String, dynamic>),
      json,
    );

    final DateTime d = DateTime(2026, 12, 5);
    same(
      DueContact(
        id: 'c',
        name: 'N',
        phone: '1',
        relation: 'r',
        note: 'n',
        dueDate: d,
        isArchived: true,
        receivablePaisa: 1,
        payablePaisa: 2,
        heldPaisa: 3,
        lastActivityDate: d,
      ).toJson(),
      (Map<String, dynamic> j) => DueContact.fromJson(j).toJson(),
    );
    same(
      RecurringBill(
        id: 'b',
        familyId: 'f',
        title: 't',
        amountPaisa: 5,
        categoryAccountId: 'c',
        paymentAccountId: 'p',
        frequency: RecurringFrequency.yearly,
        dueDay: 3,
        dueMonth: 4,
        remindDaysBefore: 2,
        note: 'n',
        isActive: false,
        lastPaidOn: d,
        lastPaidEntryId: 'e',
        createdBy: 'm',
      ).toJson(),
      (Map<String, dynamic> j) => RecurringBill.fromJson(j).toJson(),
    );
    same(
      CreditCardsData(
        cards: const <CreditCard>[
          CreditCard(
            id: 'k',
            accountId: 'a',
            bankName: 'B',
            creditLimitPaisa: 9,
            statementDay: 1,
            dueDay: 15,
            notes: 'n',
          ),
        ],
        linesByAccount: <String, List<CardLine>>{
          'a': <CardLine>[
            CardLine(
              date: d,
              debitPaisa: 1,
              creditPaisa: 2,
              entryId: 'e',
              description: 'x',
              txKind: 'EXPENSE',
            ),
          ],
        },
      ).toJson(),
      (Map<String, dynamic> j) => CreditCardsData.fromJson(j).toJson(),
    );
    same(
      LoansData(
        loans: <Loan>[
          Loan(
            id: 'l',
            accountId: 'a',
            lenderName: 'L',
            principalPaisa: 1,
            ratePercent: 9.5,
            installmentPaisa: 2,
            dueDay: 3,
            startDate: d,
            endDate: null,
            notes: '',
          ),
        ],
        repaidThisMonthByAccount: const <String, int>{'a': 7},
      ).toJson(),
      (Map<String, dynamic> j) => LoansData.fromJson(j).toJson(),
    );
    final Map<String, dynamic> emi = <String, dynamic>{
      'id': 'e',
      'family_id': 'f',
      'credit_card_id': 'k',
      'card_account_id': 'a',
      'expense_account_id': 'x',
      'interest_account_id': 'i',
      'title': 't',
      'principal_paisa': 1200,
      'monthly_installment_paisa': 100,
      'default_interest_paisa': 5,
      'total_installments': 12,
      'billed_installments': 3,
      'start_date': d.toIso8601String(),
      'source_entry_id': 's',
      'is_deferred_expense': true,
      'status': 'ACTIVE',
      'updated_at': '2026-12-05T04:00:00.000Z',
      'notes': 'n',
    };
    expect(CreditCardEmi.fromJson(emi).toJson(), emi);
  });
}
