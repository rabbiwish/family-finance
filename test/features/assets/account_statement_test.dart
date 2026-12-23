import 'package:family_finance/core/cache/local_cache_service.dart';
import 'package:family_finance/core/demo/demo_ledger_store.dart';
import 'package:family_finance/core/l10n/app_strings.dart';
import 'package:family_finance/core/models/accounting_models.dart';
import 'package:family_finance/core/supabase/supabase_client_provider.dart';
import 'package:family_finance/features/assets/account_statement_models.dart';
import 'package:family_finance/features/assets/account_statement_pdf_builder.dart';
import 'package:family_finance/features/assets/account_statement_repository.dart';
import 'package:family_finance/features/onboarding/onboarding_repository.dart';
import 'package:family_finance/features/transactions/transactions_repository.dart';
import 'package:family_finance/features/transactions/transactions_screen.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FixedLocaleNotifier extends AppLocaleNotifier {
  _FixedLocaleNotifier(this._locale);

  final AppLocale _locale;

  @override
  AppLocale build() => _locale;
}

void main() {
  group('DemoLedgerStore account filter & statement accuracy', () {
    test(
        'Split Payment shows exact per-account delta and Transfer Fee includes fee on source',
        () async {
      final DemoLedgerStore store = DemoLedgerStore();
      final FamilyLedgerMetadata meta =
          await store.fetchLedgerMetadata('demo-family-1');

      final FamilyAccount bank = meta.accounts.firstWhere(
        (FamilyAccount a) =>
            a.accountType == AccountType.asset &&
            a.subtype == AccountSubtype.bank,
      );
      final FamilyAccount cash = meta.accounts.firstWhere(
        (FamilyAccount a) =>
            a.accountType == AccountType.asset &&
            a.subtype == AccountSubtype.cash,
      );
      final FamilyAccount expenseCat = meta.accounts.firstWhere(
        (FamilyAccount a) => a.accountType == AccountType.expense,
      );

      final DateTime now = DateTime.now();
      final String ym =
          '${now.year.toString().padLeft(4, '0')}-${now.month.toString().padLeft(2, '0')}';

      // 1) Split Expense: ৳10,000 total (৳7,000 Bank + ৳3,000 Cash)
      final String splitId = await store.postTransaction(
        PostTransactionRequest(
          familyId: 'demo-family-1',
          clientTxId: 'split-test-1',
          entryDate: DateTime(now.year, now.month, 15),
          txKind: TxKind.expense,
          amountPaisa: 1000000,
          fromAccountId: bank.id,
          toAccountId: expenseCat.id,
          description: 'Split furniture purchase',
          fundingSplits: <FundingSplitInput>[
            FundingSplitInput(accountId: bank.id, amountPaisa: 700000),
            FundingSplitInput(accountId: cash.id, amountPaisa: 300000),
          ],
        ),
      );

      // 2) Transfer with Fee: ৳10,000 from Bank -> Cash + ৳185 fee
      final String feeTransferId = await store.postTransaction(
        PostTransactionRequest(
          familyId: 'demo-family-1',
          clientTxId: 'fee-transfer-test-1',
          entryDate: DateTime(now.year, now.month, 16),
          txKind: TxKind.transfer,
          amountPaisa: 1000000,
          fromAccountId: bank.id,
          toAccountId: cash.id,
          description: 'ATM cash withdrawal',
          feePaisa: 18500,
          feeExpenseAccountId: expenseCat.id,
        ),
      );

      // Verify Transactions account filter for Bank
      final List<JournalEntrySummary> bankFiltered =
          await store.listTransactions(
        'demo-family-1',
        TransactionFilter(yearMonth: ym, accountId: bank.id),
      );
      final JournalEntrySummary splitRow =
          bankFiltered.firstWhere((JournalEntrySummary e) => e.id == splitId);
      expect(splitRow.accountDeltaPaisa, -700000);

      final JournalEntrySummary transferRow = bankFiltered
          .firstWhere((JournalEntrySummary e) => e.id == feeTransferId);
      expect(transferRow.accountDeltaPaisa, -1018500);

      // Verify Bank Statement running balance and Closing == live balance
      final AccountStatementData bankStatement = store.getAccountStatement(
        accountId: bank.id,
        startDate: DateTime(now.year, now.month, 1),
        endDate: DateTime(now.year, now.month + 1, 0),
      );
      final AccountStatementEntry stmtSplit = bankStatement.entries
          .firstWhere((AccountStatementEntry e) => e.id == splitId);
      expect(stmtSplit.deltaPaisa, -700000);
      expect(stmtSplit.isSplit, isTrue);

      final AccountStatementEntry stmtTransfer = bankStatement.entries
          .firstWhere((AccountStatementEntry e) => e.id == feeTransferId);
      expect(stmtTransfer.deltaPaisa, -1018500);
      expect(stmtTransfer.feePaisa, 18500);

      expect(
        bankStatement.openingBalancePaisa +
            bankStatement.totalInPaisa -
            bankStatement.totalOutPaisa,
        bankStatement.closingBalancePaisa,
      );
      expect(
        bankStatement.closingBalancePaisa,
        bankStatement.account.balancePaisa,
      );

      // Verify Cash received +৳10,000 (not ৳10,185) on the transfer
      final AccountStatementData cashStatement = store.getAccountStatement(
        accountId: cash.id,
        startDate: DateTime(now.year, now.month, 1),
        endDate: DateTime(now.year, now.month + 1, 0),
      );
      final AccountStatementEntry cashTransfer = cashStatement.entries
          .firstWhere((AccountStatementEntry e) => e.id == feeTransferId);
      expect(cashTransfer.deltaPaisa, 1000000);

      // Verify empty future month carries forward Opening == Closing
      final AccountStatementData futureStatement = store.getAccountStatement(
        accountId: bank.id,
        startDate: DateTime(now.year + 1, 1, 1),
        endDate: DateTime(now.year + 1, 1, 31),
      );
      expect(futureStatement.entries, isEmpty);
      expect(futureStatement.totalInPaisa, 0);
      expect(futureStatement.totalOutPaisa, 0);
      expect(
        futureStatement.openingBalancePaisa,
        bankStatement.account.balancePaisa,
      );
      expect(
        futureStatement.closingBalancePaisa,
        futureStatement.openingBalancePaisa,
      );

      // Verify voided entry is excluded from statement
      await store.voidOrReplaceTransaction(entryId: splitId);
      final AccountStatementData afterVoid = store.getAccountStatement(
        accountId: bank.id,
        startDate: DateTime(now.year, now.month, 1),
        endDate: DateTime(now.year, now.month + 1, 0),
      );
      expect(
        afterVoid.entries.any((AccountStatementEntry e) => e.id == splitId),
        isFalse,
      );
    });

    test('Liability (Credit Card) statement tracks charges and payments accurately',
        () async {
      final DemoLedgerStore store = DemoLedgerStore();
      final FamilyLedgerMetadata meta =
          await store.fetchLedgerMetadata('demo-family-1');

      final String cardId = await store.createAccount(
        familyId: 'demo-family-1',
        name: 'UCB Credit Card',
        accountType: AccountType.liability,
        subtype: AccountSubtype.creditCard,
      );
      final FamilyLedgerMetadata updatedMeta =
          await store.fetchLedgerMetadata('demo-family-1');
      final FamilyAccount card = updatedMeta.accounts.firstWhere(
        (FamilyAccount a) => a.id == cardId,
      );
      final FamilyAccount bank = meta.accounts.firstWhere(
        (FamilyAccount a) =>
            a.accountType == AccountType.asset &&
            a.subtype == AccountSubtype.bank,
      );
      final FamilyAccount expenseCat = meta.accounts.firstWhere(
        (FamilyAccount a) => a.accountType == AccountType.expense,
      );

      final DateTime now = DateTime.now();
      final String chargeId = await store.postTransaction(
        PostTransactionRequest(
          familyId: 'demo-family-1',
          clientTxId: 'cc-charge-1',
          entryDate: DateTime(now.year, now.month, 10),
          txKind: TxKind.expense,
          amountPaisa: 500000, // ৳5,000 charge
          fromAccountId: card.id,
          toAccountId: expenseCat.id,
          description: 'Online shopping',
        ),
      );
      final String repayId = await store.postTransaction(
        PostTransactionRequest(
          familyId: 'demo-family-1',
          clientTxId: 'cc-repay-1',
          entryDate: DateTime(now.year, now.month, 12),
          txKind: TxKind.transfer,
          amountPaisa: 300000, // ৳3,000 payment
          fromAccountId: bank.id,
          toAccountId: card.id,
          description: 'Card bill payment',
        ),
      );

      final AccountStatementData stmt = store.getAccountStatement(
        accountId: card.id,
        startDate: DateTime(now.year, now.month, 1),
        endDate: DateTime(now.year, now.month + 1, 0),
      );
      expect(stmt.account.isLiability, isTrue);
      expect(
        stmt.entries
            .firstWhere((AccountStatementEntry e) => e.id == chargeId)
            .deltaPaisa,
        500000,
      );
      expect(
        stmt.entries
            .firstWhere((AccountStatementEntry e) => e.id == repayId)
            .deltaPaisa,
        -300000,
      );
      expect(stmt.closingBalancePaisa, stmt.account.balancePaisa);
    });

    test(
        'Editing (void + replace) an earlier same-day transaction preserves original createdAt and chronological order',
        () async {
      final DemoLedgerStore store = DemoLedgerStore();
      final FamilyLedgerMetadata meta =
          await store.fetchLedgerMetadata('demo-family-1');
      final FamilyAccount cash = meta.accounts.firstWhere(
        (FamilyAccount a) =>
            a.accountType == AccountType.asset &&
            a.subtype == AccountSubtype.cash,
      );
      final FamilyAccount expenseCat = meta.accounts.firstWhere(
        (FamilyAccount a) => a.accountType == AccountType.expense,
      );

      final DateTime day = DateTime(2026, 12, 19);
      final String firstId = await store.postTransaction(
        PostTransactionRequest(
          familyId: 'demo-family-1',
          clientTxId: 'order-tx-1',
          entryDate: day,
          txKind: TxKind.expense,
          amountPaisa: 10000,
          fromAccountId: cash.id,
          toAccountId: expenseCat.id,
          description: 'Morning tea',
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 15));
      final String secondId = await store.postTransaction(
        PostTransactionRequest(
          familyId: 'demo-family-1',
          clientTxId: 'order-tx-2',
          entryDate: day,
          txKind: TxKind.expense,
          amountPaisa: 25000,
          fromAccountId: cash.id,
          toAccountId: expenseCat.id,
          description: 'Evening dinner',
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 15));

      final List<JournalEntrySummary> before = await store.listTransactions(
        'demo-family-1',
        const TransactionFilter(yearMonth: '2026-12'),
      );
      final DateTime origCreatedAt =
          before.firstWhere((e) => e.id == firstId).createdAt;

      // Edit the earlier "Morning tea" transaction
      final String replacedId = await store.voidOrReplaceTransaction(
        entryId: firstId,
        newClientTxId: 'order-tx-1-edited',
        replacement: PostTransactionRequest(
          familyId: 'demo-family-1',
          clientTxId: 'order-tx-1-edited',
          entryDate: day,
          txKind: TxKind.expense,
          amountPaisa: 12000,
          fromAccountId: cash.id,
          toAccountId: expenseCat.id,
          description: 'Morning tea (edited)',
        ),
      );

      final List<JournalEntrySummary> after = await store.listTransactions(
        'demo-family-1',
        const TransactionFilter(yearMonth: '2026-12'),
      );
      final JournalEntrySummary editedRow =
          after.firstWhere((e) => e.id == replacedId);
      expect(editedRow.createdAt, origCreatedAt);

      // Evening dinner (secondId) must still appear BEFORE Morning tea (replacedId) in newest-first order
      final int idxSecond = after.indexWhere((e) => e.id == secondId);
      final int idxEditedFirst = after.indexWhere((e) => e.id == replacedId);
      expect(idxSecond, lessThan(idxEditedFirst));
    });
  });

  group('AccountStatementPdfBuilder & UI widgets', () {
    test('generateHtml produces classic statement table with Opening & Closing',
        () {
      final DemoLedgerStore store = DemoLedgerStore();
      final DateTime now = DateTime.now();
      final AccountStatementData stmt = store.getAccountStatement(
        accountId: 'acc-bank',
        startDate: DateTime(now.year, now.month, 1),
        endDate: DateTime(now.year, now.month + 1, 0),
      );
      final String html = AccountStatementPdfBuilder.generateHtml(
        stmt,
        familyName: 'Rahman Family',
        currencySymbol: '৳',
        locale: AppLocale.en,
      );
      expect(html, contains('Rahman Family'));
      expect(html, contains(stmt.account.name));
      expect(html, contains('Opening Balance'));
      expect(html, contains('Closing Balance'));
    });

    testWidgets(
        'TransactionsScreen account filter opens summary strip & AccountStatementScreen at 360px',
        (WidgetTester tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      SharedPreferences.setMockInitialValues(<String, Object>{});
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      final LocalCacheService cacheService = LocalCacheService(prefs);
      final DemoLedgerStore store = DemoLedgerStore();
      final ActiveFamilyContext? ctx =
          await store.fetchActiveFamilyContext('demo-user-head');

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            localCacheServiceProvider.overrideWithValue(cacheService),
            appLocaleProvider.overrideWith(
              () => _FixedLocaleNotifier(AppLocale.en),
            ),
            currentMembershipProvider.overrideWith((Ref ref) async => ctx),
            transactionsRepositoryProvider.overrideWithValue(store),
            accountStatementRepositoryProvider.overrideWithValue(
              DemoAccountStatementRepository(store),
            ),
          ],
          child: const MaterialApp(
            home: Scaffold(body: TransactionsScreen()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('tx_filter_button')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('account_filter_chip_all')), findsOneWidget);
      expect(find.byKey(const Key('account_filter_chip_acc-bank')),
          findsOneWidget);
      expect(find.byKey(const Key('account_filter_summary_strip')),
          findsNothing);

      // Tap Bank account filter chip
      await tester.tap(find.byKey(const Key('account_filter_chip_acc-bank')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('tx_filter_done')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('account_filter_summary_strip')),
          findsOneWidget);
      expect(find.byKey(const Key('open_account_statement_button')),
          findsOneWidget);

      // Tap "Full Statement" -> opens AccountStatementScreen cleanly at 360px
      await tester.tap(find.byKey(const Key('open_account_statement_button')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('account_statement_screen')), findsOneWidget);
      expect(find.byKey(const Key('statement_summary_card')), findsOneWidget);
      expect(find.byKey(const Key('statement_pdf_button')), findsOneWidget);
      expect(find.byKey(const Key('statement_date_range_button')),
          findsOneWidget);
      // Day-by-day grouped slot headers are rendered
      expect(
        find.byWidgetPredicate(
          (Widget w) =>
              w.key is ValueKey<String> &&
              (w.key as ValueKey<String>).value.startsWith('statement_day_header_'),
        ),
        findsAtLeastNWidgets(1),
      );
    });
  });
}
