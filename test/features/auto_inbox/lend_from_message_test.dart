import 'package:family_finance/core/cache/local_cache_service.dart';
import 'package:family_finance/core/l10n/app_strings.dart';
import 'package:family_finance/core/models/accounting_models.dart';
import 'package:family_finance/core/supabase/supabase_client_provider.dart';
import 'package:family_finance/features/dues/dues_models.dart';
import 'package:family_finance/features/dues/dues_repository.dart';
import 'package:family_finance/features/onboarding/onboarding_repository.dart';
import 'package:family_finance/features/sms_automation/cloud_sms_inbox_banner.dart';
import 'package:family_finance/features/sms_automation/sms_automation_models.dart';
import 'package:family_finance/features/sms_automation/sms_automation_repository.dart';
import 'package:family_finance/features/transactions/quick_entry_sheet.dart';
import 'package:family_finance/features/transactions/transaction_detail_sheet.dart';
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

final FamilyLedgerMetadata _meta = FamilyLedgerMetadata(
  accounts: const <FamilyAccount>[
    FamilyAccount(
      id: 'acc-cash',
      name: 'Cash',
      accountType: AccountType.asset,
      subtype: AccountSubtype.cash,
      balancePaisa: 5000000,
    ),
    FamilyAccount(
      id: 'acc-card',
      name: 'City Card',
      accountType: AccountType.liability,
      subtype: AccountSubtype.creditCard,
    ),
    FamilyAccount(
      id: 'cat-first',
      name: 'First category',
      accountType: AccountType.expense,
      subtype: AccountSubtype.category,
    ),
    FamilyAccount(
      id: 'cat-shop',
      name: 'Shop category',
      accountType: AccountType.expense,
      subtype: AccountSubtype.category,
    ),
  ],
  members: <FamilyMember>[_membership.member],
  maxLockedMonthEnd: null,
);

class _FakeSms implements SmsAutomationRepository {
  _FakeSms(this.items, {this.hints = const <String, MessageHint>{}});

  final List<PendingSmsEntry> items;
  final Map<String, MessageHint> hints;
  final Map<String, String> approved = <String, String>{};

  @override
  Future<List<PendingSmsEntry>> listPending(String familyId) async => items
      .where((PendingSmsEntry e) => !approved.containsKey(e.id))
      .toList();

  @override
  Future<void> markApproved(String entryId, String journalEntryId) async {
    approved[entryId] = journalEntryId;
  }

  @override
  Future<Map<String, MessageHint>> reviewMessages(
    String familyId,
    List<MessageReviewItem> items,
  ) async => hints;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeLedger implements TransactionsRepository {
  final List<PostTransactionRequest> posted = <PostTransactionRequest>[];

  @override
  Future<FamilyLedgerMetadata> fetchLedgerMetadata(String familyId) async =>
      _meta;

  @override
  Future<List<JournalEntrySummary>> listTransactions(
    String familyId,
    TransactionFilter filter,
  ) async => const <JournalEntrySummary>[];

  @override
  Future<String> postTransaction(PostTransactionRequest request) async {
    posted.add(request);
    return 'entry-${posted.length}';
  }

  @override
  Future<String> voidOrReplaceTransaction({
    required String entryId,
    String? newClientTxId,
    PostTransactionRequest? replacement,
  }) async => entryId;
}

class _ConvertingDues extends InMemoryDuesRepository {
  _ConvertingDues({super.seed});

  final List<(String, String, int?)> converted = <(String, String, int?)>[];

  @override
  Future<String> convertExpense({
    required String entryId,
    required String clientTxId,
    required String contactId,
    int? lentPaisa,
  }) async {
    converted.add((entryId, contactId, lentPaisa));
    return 'loan-1';
  }
}

PendingSmsEntry _message({String? from = 'acc-card', String? to}) =>
    PendingSmsEntry(
      id: 'sms-1',
      familyId: 'fam-1',
      sender: 'BANK',
      rawMessage: 'Card charged at SHOP for BDT 2,500.00',
      txKind: TxKind.expense,
      amountPaisa: 250000,
      fromAccountId: from,
      toAccountId: to,
      description: 'SHOP',
      merchant: 'SHOP',
      entryDate: DateTime(2026, 12, 20),
    );

Future<void> _pump(
  WidgetTester tester, {
  required Widget child,
  required _FakeLedger ledger,
  required InMemoryDuesRepository dues,
  _FakeSms? sms,
}) async {
  tester.view.physicalSize = const Size(360, 800);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues(<String, Object>{});
  final LocalCacheService cache = LocalCacheService(
    await SharedPreferences.getInstance(),
  );
  await cache.setLocale(AppLocale.bn);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        supabaseClientProvider.overrideWithValue(null),
        localCacheServiceProvider.overrideWithValue(cache),
        currentMembershipProvider.overrideWith((Ref ref) async => _membership),
        familyLedgerMetadataProvider.overrideWith((Ref ref) async => _meta),
        transactionsRepositoryProvider.overrideWithValue(ledger),
        duesRepositoryProvider.overrideWithValue(dues),
        smsAutomationRepositoryProvider.overrideWithValue(
          sms ?? _FakeSms(const <PendingSmsEntry>[]),
        ),
      ],
      child: MaterialApp(home: Scaffold(body: child)),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, String key) async {
  final Finder f = find.byKey(Key(key));
  await tester.ensureVisible(f);
  await tester.pumpAndSettle();
  await tester.tap(f);
  await tester.pumpAndSettle();
}

InMemoryDuesRepository _dues() => InMemoryDuesRepository(
  seed: const <DueContact>[DueContact(id: 'p-1', name: 'Karim')],
);

void main() {
  testWidgets('a card message is saved as money lent and closed', (
    WidgetTester tester,
  ) async {
    final _FakeSms sms = _FakeSms(<PendingSmsEntry>[_message()]);
    final _FakeLedger ledger = _FakeLedger();
    final InMemoryDuesRepository dues = _dues();
    await _pump(
      tester,
      child: const CloudSmsInboxBanner(),
      ledger: ledger,
      dues: dues,
      sms: sms,
    );
    await _tap(tester, 'cloud_sms_inbox_banner');
    await _tap(tester, 'cloud_sms_lend_btn_sms-1');
    await _tap(tester, 'due_picker_p-1');

    expect(find.text('2500'), findsOneWidget);
    expect(find.textContaining('City Card'), findsWidgets);
    expect(sms.approved, isEmpty);

    await _tap(tester, 'save_due_entry_button');

    final DueContact person = (await dues.listContacts('fam-1')).single;
    expect(person.receivablePaisa, 250000);
    final DueHistoryItem saved = (await dues.history('fam-1', 'p-1')).single;
    expect(saved.accountId, 'acc-card');
    expect(saved.date, DateTime(2026, 12, 20));
    expect(sms.approved['sms-1'], saved.entryId);
    expect(ledger.posted, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('cancelling, or an unknown account, leaves the message waiting', (
    WidgetTester tester,
  ) async {
    final _FakeSms sms = _FakeSms(<PendingSmsEntry>[_message(from: null)]);
    final InMemoryDuesRepository dues = _dues();
    await _pump(
      tester,
      child: const CloudSmsInboxBanner(),
      ledger: _FakeLedger(),
      dues: dues,
      sms: sms,
    );
    await _tap(tester, 'cloud_sms_inbox_banner');
    await _tap(tester, 'cloud_sms_lend_btn_sms-1');
    await _tap(tester, 'due_picker_p-1');
    // The message did not say which account: no silent default.
    await _tap(tester, 'save_due_entry_button');
    expect((await dues.listContacts('fam-1')).single.receivablePaisa, 0);

    Navigator.of(
      tester.element(find.byKey(const Key('save_due_entry_button'))),
    ).pop();
    await tester.pumpAndSettle();
    expect(sms.approved, isEmpty);
    expect(find.byKey(const Key('cloud_sms_lend_btn_sms-1')), findsOneWidget);
  });

  testWidgets('an unknown category is asked for, never filled in', (
    WidgetTester tester,
  ) async {
    final _FakeLedger ledger = _FakeLedger();
    final _FakeSms sms = _FakeSms(<PendingSmsEntry>[_message()]);
    await _pump(
      tester,
      child: const CloudSmsInboxBanner(),
      ledger: ledger,
      dues: _dues(),
      sms: sms,
    );
    await _tap(tester, 'cloud_sms_inbox_banner');
    await _tap(tester, 'cloud_sms_add_btn_sms-1');
    await _tap(tester, 'cloud_sms_edit_save_btn');

    expect(find.text('ক্যাটাগরি বেছে নিন'), findsOneWidget);
    expect(ledger.posted, isEmpty);
    expect(sms.approved, isEmpty);
  });

  testWidgets('the shop category is used and a duplicate is pointed out', (
    WidgetTester tester,
  ) async {
    final _FakeLedger ledger = _FakeLedger();
    final _FakeSms sms = _FakeSms(
      <PendingSmsEntry>[_message(to: 'cat-first')],
      hints: <String, MessageHint>{
        'sms-1': MessageHint(
          categoryAccountId: 'cat-shop',
          duplicate: MessageDuplicate(
            id: 'other',
            isEntry: true,
            entryDate: DateTime(2026, 12, 20),
          ),
        ),
      },
    );
    await _pump(
      tester,
      child: const CloudSmsInboxBanner(),
      ledger: ledger,
      dues: _dues(),
      sms: sms,
    );
    await _tap(tester, 'cloud_sms_inbox_banner');
    expect(find.byKey(const Key('duplicate_notice_other')), findsOneWidget);
    expect(find.text('Shop category'), findsOneWidget);

    await _tap(tester, 'cloud_sms_add_btn_sms-1');
    expect(ledger.posted.single.toAccountId, 'cat-shop');
    expect(ledger.posted.single.fromAccountId, 'acc-card');
  });

  JournalEntrySummary expense({int feePaisa = 0}) => JournalEntrySummary(
    id: 'e-1',
    entryDate: DateTime(2026, 12, 20),
    txKind: TxKind.expense,
    amountPaisa: 250000,
    primaryAccountName: 'Shop category',
    secondaryAccountName: 'Cash',
    attributedMemberId: 'mem-1',
    attributedMemberName: 'Head',
    createdByMemberId: 'mem-1',
    createdAt: DateTime.utc(2026, 12, 20),
    feePaisa: feePaisa,
  );

  testWidgets('a saved expense can be changed to a loan', (
    WidgetTester tester,
  ) async {
    final _ConvertingDues dues = _ConvertingDues(
      seed: const <DueContact>[DueContact(id: 'p-1', name: 'Karim')],
    );
    await _pump(
      tester,
      child: TransactionDetailSheet(entry: expense()),
      ledger: _FakeLedger(),
      dues: dues,
    );
    await _tap(tester, 'tx_detail_convert_loan_button');
    await _tap(tester, 'due_picker_p-1');
    expect(dues.converted, isEmpty);
    await _tap(tester, 'confirm_convert_loan_button');
    expect(dues.converted, <(String, String, int?)>[('e-1', 'p-1', null)]);
  });

  testWidgets('only part of a saved expense can become a loan', (
    WidgetTester tester,
  ) async {
    final _ConvertingDues dues = _ConvertingDues(
      seed: const <DueContact>[DueContact(id: 'p-1', name: 'Karim')],
    );
    await _pump(
      tester,
      child: TransactionDetailSheet(entry: expense()),
      ledger: _FakeLedger(),
      dues: dues,
    );
    await _tap(tester, 'tx_detail_convert_loan_button');
    await _tap(tester, 'due_picker_p-1');
    final Finder amount = find.byKey(const Key('convert_loan_amount_input'));
    // More than the expense is not possible.
    await tester.enterText(amount, '2600');
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<FilledButton>(
            find.byKey(const Key('confirm_convert_loan_button')),
          )
          .onPressed,
      isNull,
    );
    await tester.enterText(amount, '500');
    await tester.pumpAndSettle();
    expect(find.textContaining('২,০০০'), findsOneWidget);
    await _tap(tester, 'confirm_convert_loan_button');
    expect(dues.converted, <(String, String, int?)>[('e-1', 'p-1', 50000)]);
  });

  testWidgets('part of a message is lent and the rest is my expense', (
    WidgetTester tester,
  ) async {
    final _FakeSms sms = _FakeSms(<PendingSmsEntry>[_message(to: 'cat-shop')]);
    final _FakeLedger ledger = _FakeLedger();
    final InMemoryDuesRepository dues = InMemoryDuesRepository(
      seed: const <DueContact>[DueContact(id: 'p-1', name: 'Karim')],
      postExpense: ledger.postTransaction,
    );
    await _pump(
      tester,
      child: const CloudSmsInboxBanner(),
      ledger: ledger,
      dues: dues,
      sms: sms,
    );
    await _tap(tester, 'cloud_sms_inbox_banner');
    await _tap(tester, 'cloud_sms_lend_btn_sms-1');
    await _tap(tester, 'due_picker_p-1');
    expect(find.byKey(const Key('my_share_category_button')), findsNothing);
    await tester.enterText(find.byKey(const Key('due_amount_input')), '1000');
    await tester.pumpAndSettle();
    expect(find.textContaining('Shop category'), findsWidgets);
    await _tap(tester, 'save_due_entry_button');

    expect((await dues.listContacts('fam-1')).single.receivablePaisa, 100000);
    expect(ledger.posted.single.amountPaisa, 150000);
    expect(ledger.posted.single.toAccountId, 'cat-shop');
    expect(ledger.posted.single.fromAccountId, 'acc-card');
    expect(sms.approved['sms-1'], 'entry-1');
  });

  testWidgets('my part of a message needs a category', (
    WidgetTester tester,
  ) async {
    final _FakeSms sms = _FakeSms(<PendingSmsEntry>[_message()]);
    final _FakeLedger ledger = _FakeLedger();
    final InMemoryDuesRepository dues = _dues();
    await _pump(
      tester,
      child: const CloudSmsInboxBanner(),
      ledger: ledger,
      dues: dues,
      sms: sms,
    );
    await _tap(tester, 'cloud_sms_inbox_banner');
    await _tap(tester, 'cloud_sms_lend_btn_sms-1');
    await _tap(tester, 'due_picker_p-1');
    await _tap(tester, 'bill_share_half');
    await _tap(tester, 'save_due_entry_button');
    expect((await dues.listContacts('fam-1')).single.receivablePaisa, 0);
    expect(sms.approved, isEmpty);
  });

  testWidgets('a new expense is shared from quick entry', (
    WidgetTester tester,
  ) async {
    final _FakeLedger ledger = _FakeLedger();
    final InMemoryDuesRepository dues = InMemoryDuesRepository(
      seed: const <DueContact>[DueContact(id: 'p-1', name: 'Karim')],
      postExpense: ledger.postTransaction,
    );
    await _pump(
      tester,
      child: const QuickEntrySheet(
        initialKind: TxKind.expense,
        initialAmountPaisa: 200000,
        initialAccountId: 'acc-cash',
        initialCategoryId: 'cat-shop',
      ),
      ledger: ledger,
      dues: dues,
    );
    await _tap(tester, 'share_bill_button');
    await _tap(tester, 'due_picker_p-1');
    // Nothing is saved until the other person's part makes sense.
    await _tap(tester, 'quick_entry_save_button');
    expect(ledger.posted, isEmpty);
    await tester.enterText(
      find.byKey(const Key('share_bill_amount_input')),
      '500',
    );
    await tester.pumpAndSettle();
    await _tap(tester, 'quick_entry_save_button');
    expect(ledger.posted.single.amountPaisa, 150000);
    expect((await dues.listContacts('fam-1')).single.receivablePaisa, 50000);
    expect(tester.takeException(), isNull);
  });

  testWidgets('an expense with a fee cannot be changed to a loan', (
    WidgetTester tester,
  ) async {
    await _pump(
      tester,
      child: TransactionDetailSheet(entry: expense(feePaisa: 500)),
      ledger: _FakeLedger(),
      dues: _dues(),
    );
    expect(find.byKey(const Key('tx_detail_void_button')), findsOneWidget);
    expect(
      find.byKey(const Key('tx_detail_convert_loan_button')),
      findsNothing,
    );
  });
}
