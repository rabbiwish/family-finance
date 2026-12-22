import 'package:family_finance/core/cache/local_cache_service.dart';
import 'package:family_finance/core/models/accounting_models.dart';
import 'package:family_finance/core/supabase/supabase_client_provider.dart';
import 'package:family_finance/features/home_widget/home_widget_sync.dart';
import 'package:family_finance/features/loans/payoff_planner.dart';
import 'package:family_finance/features/offline/offline_queue.dart';
import 'package:family_finance/features/transactions/transactions_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _FakeTxRepo implements TransactionsRepository {
  final List<String> posted = <String>[];
  Object? nextError;
  Set<String> refuse = <String>{};

  @override
  Future<String> postTransaction(PostTransactionRequest request) async {
    if (nextError != null) {
      final Object e = nextError!;
      nextError = null;
      throw e;
    }
    if (refuse.contains(request.clientTxId)) {
      throw const PostgrestException(message: 'MONTH_LOCKED: locked');
    }
    posted.add(request.clientTxId);
    return 'entry-${request.clientTxId}';
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

PostTransactionRequest _req(String id, {int amount = 10000}) => PostTransactionRequest(
      familyId: 'f1',
      clientTxId: id,
      entryDate: DateTime(2026, 12, 20),
      txKind: TxKind.expense,
      amountPaisa: amount,
      fromAccountId: 'cash',
      toAccountId: 'food',
      description: 'চা',
      fundingSplits: const <FundingSplitInput>[
        FundingSplitInput(accountId: 'cash', amountPaisa: 10000),
      ],
    );

void main() {
  group('payoff planner', () {
    const List<PayoffDebt> debts = <PayoffDebt>[
      PayoffDebt(id: 'card', name: 'Card', balancePaisa: 5000000, annualRatePercent: 25, minPaymentPaisa: 250000),
      PayoffDebt(id: 'loan', name: 'Loan', balancePaisa: 2000000, annualRatePercent: 9, minPaymentPaisa: 200000),
    ];

    test('both strategies finish; avalanche pays no more interest', () {
      final PayoffResult av = simulatePayoff(debts, PayoffStrategy.avalanche);
      final PayoffResult sn = simulatePayoff(debts, PayoffStrategy.snowball);
      expect(av.finishes, isTrue);
      expect(sn.finishes, isTrue);
      expect(av.totalInterestPaisa, lessThanOrEqualTo(sn.totalInterestPaisa));
      // Snowball clears the smaller loan first.
      expect(sn.payoffMonthByDebt['loan']!, lessThan(sn.payoffMonthByDebt['card']!));
    });

    test('extra payment finishes sooner and saves interest', () {
      final PayoffResult base = simulatePayoff(debts, PayoffStrategy.avalanche);
      final PayoffResult extra =
          simulatePayoff(debts, PayoffStrategy.avalanche, extraPaisa: 500000);
      expect(extra.months, lessThan(base.months));
      expect(extra.totalInterestPaisa, lessThan(base.totalInterestPaisa));
    });

    test('a minimum below the interest never finishes', () {
      final PayoffResult r = simulatePayoff(
        const <PayoffDebt>[
          PayoffDebt(id: 'x', name: 'X', balancePaisa: 10000000, annualRatePercent: 36, minPaymentPaisa: 100000),
        ],
        PayoffStrategy.avalanche,
      );
      expect(r.finishes, isFalse);
      expect(r.months, kPayoffMaxMonths);
    });
  });

  group('offline queue', () {
    test('request survives a JSON round trip', () {
      final PostTransactionRequest r = _req('a');
      expect(postRequestFromJson(postRequestToJson(r)), r);
    });

    test('offline errors are told apart from server refusals', () {
      expect(isOfflineError(Exception('SocketException: Failed host lookup')), isTrue);
      expect(isOfflineError(Exception('ClientException: XMLHttpRequest error')), isTrue);
      expect(isOfflineError(const PostgrestException(message: 'MONTH_LOCKED')), isFalse);
      expect(isOfflineError(Exception('INVALID_AMOUNT')), isFalse);
    });

    test('sync posts in order, stops offline, keeps refused items', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      final _FakeTxRepo repo = _FakeTxRepo();
      final ProviderContainer c = ProviderContainer(
        overrides: [
          localCacheServiceProvider.overrideWithValue(LocalCacheService(prefs)),
          transactionsRepositoryProvider.overrideWithValue(repo),
        ],
      );
      addTearDown(c.dispose);
      final OfflineQueueNotifier q = c.read(offlineQueueProvider.notifier);
      await q.enqueue(_req('a'), title: 'চা');
      await q.enqueue(_req('b'), title: 'বাজার');
      await q.enqueue(_req('c'), title: 'রিকশা');
      expect(c.read(offlineQueueProvider).length, 3);

      // Still offline on the first try: nothing posted, queue kept.
      repo.nextError = Exception('SocketException: Network is unreachable');
      expect(await q.syncNow(), 0);
      expect(c.read(offlineQueueProvider).length, 3);

      // Back online; "b" is refused by the server.
      repo.refuse = <String>{'b'};
      expect(await q.syncNow(), 2);
      expect(repo.posted, <String>['a', 'c']);
      final List<QueuedEntry> left = c.read(offlineQueueProvider);
      expect(left.single.id, 'b');
      expect(left.single.error, contains('MONTH_LOCKED'));

      // Survives an app restart (read back from storage).
      final ProviderContainer c2 = ProviderContainer(
        overrides: [
          localCacheServiceProvider.overrideWithValue(LocalCacheService(prefs)),
          transactionsRepositoryProvider.overrideWithValue(repo),
        ],
      );
      addTearDown(c2.dispose);
      expect(c2.read(offlineQueueProvider).single.title, 'বাজার');
      await c2.read(offlineQueueProvider.notifier).remove('b');
      expect(c2.read(offlineQueueProvider), isEmpty);
    });
  });

  test('home widget figures', () {
    final DateTime today = DateTime(2026, 12, 22);
    JournalEntrySummary e(String id, DateTime d, TxKind k, int p) => JournalEntrySummary(
          id: id,
          entryDate: d,
          txKind: k,
          amountPaisa: p,
          primaryAccountName: 'x',
          secondaryAccountName: 'y',
          attributedMemberId: 'm',
          attributedMemberName: 'm',
          createdByMemberId: 'm',
          createdAt: d,
        );
    expect(
      todaySpentPaisa(<JournalEntrySummary>[
        e('1', today, TxKind.expense, 5000),
        e('2', today, TxKind.expense, 2500),
        e('3', today, TxKind.income, 90000),
        e('4', DateTime(2026, 12, 21), TxKind.expense, 7000),
      ], today),
      7500,
    );
    expect(
      cashInHandPaisa(const <FamilyAccount>[
        FamilyAccount(id: 'c1', name: 'হাতের টাকা', accountType: AccountType.asset, subtype: AccountSubtype.cash, balancePaisa: 120000),
        FamilyAccount(id: 'c2', name: 'পুরনো', accountType: AccountType.asset, subtype: AccountSubtype.cash, balancePaisa: 5000, isArchived: true),
        FamilyAccount(id: 'b1', name: 'ব্যাংক', accountType: AccountType.asset, subtype: AccountSubtype.bank, balancePaisa: 999999),
      ]),
      120000,
    );
  });
}
