import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:family_finance/core/cache/local_cache_service.dart';
import 'package:family_finance/core/l10n/app_strings.dart';
import 'package:family_finance/core/models/accounting_models.dart';
import 'package:family_finance/core/supabase/supabase_client_provider.dart';
import 'package:family_finance/core/theme/app_theme.dart';
import 'package:family_finance/features/auth/auth_repository.dart';
import 'package:family_finance/features/dashboard/dashboard_provider.dart';
import 'package:family_finance/features/onboarding/onboarding_repository.dart';
import 'package:family_finance/features/shell/main_shell_scaffold.dart';
import 'package:family_finance/features/transactions/quick_entry_sheet.dart';
import 'package:family_finance/features/transactions/transaction_detail_sheet.dart';
import 'package:family_finance/features/transactions/transactions_repository.dart';
import 'package:family_finance/features/transactions/transactions_screen.dart';

class _FakeAuthRepository implements AuthRepository {
  _FakeAuthRepository(this._user);

  final AuthUserSnapshot? _user;

  @override
  Stream<AuthUserSnapshot?> authStateChanges() =>
      Stream<AuthUserSnapshot?>.value(_user);

  @override
  AuthUserSnapshot? get currentUser => _user;

  @override
  Future<void> signInWithEmail(String email, String password) async {}

  @override
  Future<void> signInWithGoogle() async {}

  @override
  Future<void> signOut() async {}

  @override
  Future<void> signUpWithEmail(
    String email,
    String password, {
    String? displayName,
  }) async {}
}

class _FakeOnboardingRepository implements OnboardingRepository {
  _FakeOnboardingRepository(this.context);

  final ActiveFamilyContext? context;

  @override
  Future<String> createFamily({
    required String familyName,
    required String displayName,
    String currencyCode = 'BDT',
    String currencySymbol = '৳',
  }) async =>
      'fam-1';

  @override
  Future<ActiveFamilyContext?> fetchActiveFamilyContext(String userId) async =>
      context;

  @override
  Future<String> joinFamilyByToken({
    required String token,
    required String displayName,
  }) async =>
      'fam-1';
}

class _FakeDashboardRepository implements DashboardRepository {
  _FakeDashboardRepository(this.summary);

  final DashboardSummary summary;

  @override
  Future<DashboardSummary> fetchDashboardSummary({
    required String familyId,
    required String yearMonth,
  }) async =>
      summary;
}

class _FakeTransactionsRepository implements TransactionsRepository {
  _FakeTransactionsRepository({
    required this.metadata,
    List<JournalEntrySummary>? entries,
  }) : _entries = entries ?? <JournalEntrySummary>[];

  FamilyLedgerMetadata metadata;
  final List<JournalEntrySummary> _entries;
  final List<PostTransactionRequest> postedRequests = <PostTransactionRequest>[];
  final List<({String entryId, String? newClientTxId, PostTransactionRequest? replacement})>
      voidOrReplaceCalls =
      <({String entryId, String? newClientTxId, PostTransactionRequest? replacement})>[];
  Object? postError;
  Object? voidError;
  TransactionFilter? lastFilter;

  @override
  Future<FamilyLedgerMetadata> fetchLedgerMetadata(String familyId) async =>
      metadata;

  @override
  Future<List<JournalEntrySummary>> listTransactions(
    String familyId,
    TransactionFilter filter,
  ) async {
    lastFilter = filter;
    return _entries.where((JournalEntrySummary entry) {
      if (entry.status != EntryStatus.posted) {
        return false;
      }
      final String ym =
          '${entry.entryDate.year.toString().padLeft(4, '0')}-${entry.entryDate.month.toString().padLeft(2, '0')}';
      if (ym != filter.yearMonth) {
        return false;
      }
      if (filter.txKind != null && entry.txKind != filter.txKind) {
        return false;
      }
      if (filter.memberId != null &&
          filter.memberId!.isNotEmpty &&
          entry.attributedMemberId != filter.memberId) {
        return false;
      }
      final String q = filter.searchQuery.trim().toLowerCase();
      if (q.isNotEmpty) {
        final bool matched = entry.description.toLowerCase().contains(q) ||
            entry.primaryAccountName.toLowerCase().contains(q) ||
            entry.secondaryAccountName.toLowerCase().contains(q) ||
            entry.attributedMemberName.toLowerCase().contains(q);
        if (!matched) {
          return false;
        }
      }
      return true;
    }).toList();
  }

  @override
  Future<String> postTransaction(PostTransactionRequest request) async {
    postedRequests.add(request);
    if (postError != null) {
      throw postError!;
    }
    return 'je-new-${postedRequests.length}';
  }

  @override
  Future<String> voidOrReplaceTransaction({
    required String entryId,
    String? newClientTxId,
    PostTransactionRequest? replacement,
  }) async {
    voidOrReplaceCalls.add((
      entryId: entryId,
      newClientTxId: newClientTxId,
      replacement: replacement,
    ));
    if (voidError != null) {
      throw voidError!;
    }
    return replacement == null ? entryId : 'je-replaced-1';
  }
}

const Family _family = Family(
  id: 'fam-1',
  name: 'রহমান পরিবার',
  currencyCode: 'BDT',
  currencySymbol: '৳',
);

const FamilyMember _headMember = FamilyMember(
  id: 'mem-head',
  familyId: 'fam-1',
  userId: 'user-head',
  displayName: 'রকিব',
  role: MemberRole.head,
);

const FamilyMember _regularMember = FamilyMember(
  id: 'mem-1',
  familyId: 'fam-1',
  userId: 'user-1',
  displayName: 'নাদিয়া',
  role: MemberRole.member,
);

const FamilyMember _otherMember = FamilyMember(
  id: 'mem-2',
  familyId: 'fam-1',
  userId: 'user-2',
  displayName: 'তানভীর',
  role: MemberRole.member,
);

List<FamilyAccount> _sampleAccounts() => const <FamilyAccount>[
      FamilyAccount(
        id: 'acc-head-cash',
        name: 'হাতের টাকা - রকিব',
        accountType: AccountType.asset,
        subtype: AccountSubtype.cash,
        ownerMemberId: 'mem-head',
        ownerDisplayName: 'রকিব',
        balancePaisa: 100000,
      ),
      FamilyAccount(
        id: 'acc-mem1-cash',
        name: 'হাতের টাকা - নাদিয়া',
        accountType: AccountType.asset,
        subtype: AccountSubtype.cash,
        ownerMemberId: 'mem-1',
        ownerDisplayName: 'নাদিয়া',
        balancePaisa: 20000, // ৳200
      ),
      FamilyAccount(
        id: 'acc-mem1-mfs',
        name: 'বিকাশ - নাদিয়া',
        accountType: AccountType.asset,
        subtype: AccountSubtype.mfs,
        ownerMemberId: 'mem-1',
        ownerDisplayName: 'নাদিয়া',
        balancePaisa: 300000,
      ),
      FamilyAccount(
        id: 'acc-joint-bank',
        name: 'যৌথ ব্যাংক',
        accountType: AccountType.asset,
        subtype: AccountSubtype.bank,
        ownerMemberId: null,
        balancePaisa: 500000,
      ),
      FamilyAccount(
        id: 'acc-mem2-cash',
        name: 'হাতের টাকা - তানভীর',
        accountType: AccountType.asset,
        subtype: AccountSubtype.cash,
        ownerMemberId: 'mem-2',
        ownerDisplayName: 'তানভীর',
        balancePaisa: 80000,
      ),
      FamilyAccount(
        id: 'acc-dps',
        name: 'সোনালী DPS',
        accountType: AccountType.asset,
        subtype: AccountSubtype.savings,
        balancePaisa: 1200000,
      ),
      FamilyAccount(
        id: 'acc-gold',
        name: 'স্বর্ণালংকার',
        accountType: AccountType.asset,
        subtype: AccountSubtype.fixedAsset,
        balancePaisa: 2500000,
      ),
      FamilyAccount(
        id: 'acc-cc',
        name: 'সিটি ক্রেডিট কার্ড',
        accountType: AccountType.liability,
        subtype: AccountSubtype.creditCard,
        balancePaisa: 150000,
      ),
      FamilyAccount(
        id: 'acc-loan',
        name: 'হোম লোন',
        accountType: AccountType.liability,
        subtype: AccountSubtype.loan,
        balancePaisa: 5000000,
      ),
      FamilyAccount(
        id: 'acc-archived',
        name: 'পুরনো ওয়ালেট',
        accountType: AccountType.asset,
        subtype: AccountSubtype.cash,
        ownerMemberId: 'mem-1',
        isArchived: true,
        balancePaisa: 0,
      ),
      FamilyAccount(
        id: 'acc-equity',
        name: 'Opening Balance Equity',
        accountType: AccountType.equity,
        subtype: AccountSubtype.systemEquity,
        isSystem: true,
        balancePaisa: 1000000,
      ),
      FamilyAccount(
        id: 'cat-exp-food',
        name: 'বাজার ও খাবার',
        accountType: AccountType.expense,
        subtype: AccountSubtype.category,
      ),
      FamilyAccount(
        id: 'cat-exp-interest',
        name: 'ঋণের সুদ ও ব্যাংক চার্জ',
        accountType: AccountType.expense,
        subtype: AccountSubtype.category,
      ),
      FamilyAccount(
        id: 'cat-inc-salary',
        name: 'বেতন',
        accountType: AccountType.income,
        subtype: AccountSubtype.category,
      ),
    ];

Future<LocalCacheService> _createCache([
  Map<String, Object> initialValues = const <String, Object>{'app_locale': 'bn'},
]) async {
  SharedPreferences.setMockInitialValues(initialValues);
  final SharedPreferences prefs = await SharedPreferences.getInstance();
  return LocalCacheService(prefs);
}

class _FixedYearMonthNotifier extends SelectedYearMonthNotifier {
  _FixedYearMonthNotifier(this._initial);

  final String _initial;

  @override
  String build() => _initial;
}

Widget _wrapWithProviders({
  required LocalCacheService cache,
  required FamilyMember activeMember,
  required _FakeTransactionsRepository txRepo,
  required Widget child,
  String yearMonth = '2026-12',
}) {
  return ProviderScope(
    overrides: [
      localCacheServiceProvider.overrideWithValue(cache),
      authRepositoryProvider.overrideWithValue(
        _FakeAuthRepository(
          AuthUserSnapshot(
            id: activeMember.userId,
            email: '${activeMember.id}@example.com',
            displayName: activeMember.displayName,
          ),
        ),
      ),
      onboardingRepositoryProvider.overrideWithValue(
        _FakeOnboardingRepository(
          ActiveFamilyContext(family: _family, member: activeMember),
        ),
      ),
      dashboardRepositoryProvider.overrideWithValue(
        _FakeDashboardRepository(
          DashboardSummary(
            yearMonth: yearMonth,
            totalAssetsPaisa: 1000000,
            totalLiabilitiesPaisa: 150000,
            netWorthPaisa: 850000,
            prevMonthNetWorthPaisa: 800000,
            monthIncomePaisa: 500000,
            monthExpensePaisa: 200000,
            monthSurplusPaisa: 300000,
            accounts: _sampleAccounts(),
            spendingByCategory: const <CategoryAmount>[],
            recentEntries: const <JournalEntrySummary>[],
          ),
        ),
      ),
      transactionsRepositoryProvider.overrideWithValue(txRepo),
      selectedYearMonthProvider.overrideWith(
        () => _FixedYearMonthNotifier(yearMonth),
      ),
    ],
    child: MaterialApp(
      theme: AppTheme.lightTheme(),
      home: child,
    ),
  );
}

void main() {
  group('Pure domain helpers', () {
    test(
      '1. filterAllowedSourceAccounts for MEMBER returns only own + joint liquid accounts; for HEAD returns all active funding accounts',
      () {
        final List<FamilyAccount> all = _sampleAccounts();

        final List<String> memberIds =
            filterAllowedSourceAccounts(all, _regularMember)
                .map((FamilyAccount a) => a.id)
                .toList();
        expect(
          memberIds,
          unorderedEquals(<String>[
            'acc-mem1-cash',
            'acc-mem1-mfs',
            'acc-joint-bank',
          ]),
        );
        expect(memberIds, isNot(contains('acc-mem2-cash')));
        expect(memberIds, isNot(contains('acc-head-cash')));
        expect(memberIds, isNot(contains('acc-dps')));
        expect(memberIds, isNot(contains('acc-gold')));
        expect(memberIds, isNot(contains('acc-cc')));
        expect(memberIds, isNot(contains('acc-loan')));
        expect(memberIds, isNot(contains('acc-archived')));
        expect(memberIds, isNot(contains('acc-equity')));
        expect(memberIds, isNot(contains('cat-exp-food')));
        expect(memberIds, isNot(contains('cat-inc-salary')));

        final List<String> headIds =
            filterAllowedSourceAccounts(all, _headMember)
                .map((FamilyAccount a) => a.id)
                .toList();
        expect(
          headIds,
          unorderedEquals(<String>[
            'acc-head-cash',
            'acc-mem1-cash',
            'acc-mem1-mfs',
            'acc-joint-bank',
            'acc-mem2-cash',
            'acc-dps',
            'acc-gold',
            'acc-cc',
            'acc-loan',
          ]),
        );
      },
    );

    test(
      'filterAllowedTransferDestinations excludes source & archived, restricts MEMBER to liquid family accounts, allows HEAD assets + credit cards',
      () {
        final List<FamilyAccount> all = _sampleAccounts();

        final List<String> memberDestIds = filterAllowedTransferDestinations(
          all,
          _regularMember,
          excludeAccountId: 'acc-mem1-cash',
        ).map((FamilyAccount a) => a.id).toList();

        expect(
          memberDestIds,
          unorderedEquals(<String>[
            'acc-head-cash',
            'acc-mem1-mfs',
            'acc-joint-bank',
            'acc-mem2-cash',
          ]),
        );
        expect(memberDestIds, isNot(contains('acc-mem1-cash')));
        expect(memberDestIds, isNot(contains('acc-dps')));
        expect(memberDestIds, isNot(contains('acc-gold')));
        expect(memberDestIds, isNot(contains('acc-cc')));
        expect(memberDestIds, isNot(contains('acc-loan')));

        final List<String> headDestIds = filterAllowedTransferDestinations(
          all,
          _headMember,
          excludeAccountId: 'acc-head-cash',
        ).map((FamilyAccount a) => a.id).toList();

        expect(
          headDestIds,
          unorderedEquals(<String>[
            'acc-mem1-cash',
            'acc-mem1-mfs',
            'acc-joint-bank',
            'acc-mem2-cash',
            'acc-dps',
            'acc-gold',
            'acc-cc',
          ]),
        );
        expect(headDestIds, isNot(contains('acc-loan')));
      },
    );

    test(
      '3a. willCauseNegativeBalance returns true only when asset amount exceeds current balance',
      () {
        const FamilyAccount cash = FamilyAccount(
          id: 'c1',
          name: 'ক্যাশ',
          accountType: AccountType.asset,
          subtype: AccountSubtype.cash,
          balancePaisa: 20000,
        );
        const FamilyAccount creditCard = FamilyAccount(
          id: 'cc1',
          name: 'ক্রেডিট কার্ড',
          accountType: AccountType.liability,
          subtype: AccountSubtype.creditCard,
          balancePaisa: 10000,
        );

        expect(willCauseNegativeBalance(cash, 20000), isFalse);
        expect(willCauseNegativeBalance(cash, 20001), isTrue);
        expect(willCauseNegativeBalance(creditCard, 50000), isFalse);
      },
    );

    test(
      '4. detectSoftDuplicate returns true within 5 minutes for matching member/amount/category/date and false after 5 minutes',
      () {
        final DateTime created = DateTime.utc(2026, 12, 3, 10, 0, 0);
        final List<JournalEntrySummary> recent = <JournalEntrySummary>[
          JournalEntrySummary(
            id: 'je-1',
            entryDate: DateTime(2026, 12, 3),
            txKind: TxKind.expense,
            description: 'সবজি',
            amountPaisa: 50000,
            primaryAccountName: 'বাজার ও খাবার',
            secondaryAccountName: 'হাতের টাকা - নাদিয়া',
            attributedMemberId: 'mem-1',
            attributedMemberName: 'নাদিয়া',
            createdByMemberId: 'mem-1',
            createdAt: created,
          ),
          JournalEntrySummary(
            id: 'je-voided',
            entryDate: DateTime(2026, 12, 3),
            txKind: TxKind.expense,
            description: 'বাতিল',
            amountPaisa: 90000,
            primaryAccountName: 'বাজার ও খাবার',
            secondaryAccountName: 'হাতের টাকা - নাদিয়া',
            attributedMemberId: 'mem-1',
            attributedMemberName: 'নাদিয়া',
            createdByMemberId: 'mem-1',
            createdAt: created,
            status: EntryStatus.voided,
          ),
        ];

        // Exactly 5 minutes later -> true
        expect(
          detectSoftDuplicate(
            recent,
            amountPaisa: 50000,
            categoryOrToName: 'বাজার ও খাবার',
            entryDate: DateTime(2026, 12, 3),
            memberId: 'mem-1',
            now: created.add(const Duration(minutes: 5)),
          ),
          isTrue,
        );

        // 5 minutes + 1 second later -> false
        expect(
          detectSoftDuplicate(
            recent,
            amountPaisa: 50000,
            categoryOrToName: 'বাজার ও খাবার',
            entryDate: DateTime(2026, 12, 3),
            memberId: 'mem-1',
            now: created.add(const Duration(minutes: 5, seconds: 1)),
          ),
          isFalse,
        );

        // Different member or voided entry -> false
        expect(
          detectSoftDuplicate(
            recent,
            amountPaisa: 50000,
            categoryOrToName: 'বাজার ও খাবার',
            entryDate: DateTime(2026, 12, 3),
            memberId: 'mem-2',
            now: created.add(const Duration(minutes: 2)),
          ),
          isFalse,
        );
        expect(
          detectSoftDuplicate(
            recent,
            amountPaisa: 90000,
            categoryOrToName: 'বাজার ও খাবার',
            entryDate: DateTime(2026, 12, 3),
            memberId: 'mem-1',
            now: created.add(const Duration(minutes: 1)),
          ),
          isFalse,
        );
      },
    );

    test(
      '5. canMemberEditOrVoid enforces 24h window & ownership for MEMBER, lock cutoff for all, and allows HEAD on unlocked entries',
      () {
        final DateTime created = DateTime.utc(2026, 12, 3, 10, 0);
        final JournalEntrySummary memberEntry = JournalEntrySummary(
          id: 'je-m1',
          entryDate: DateTime(2026, 12, 3),
          txKind: TxKind.expense,
          amountPaisa: 50000,
          primaryAccountName: 'বাজার ও খাবার',
          secondaryAccountName: 'হাতের টাকা - নাদিয়া',
          attributedMemberId: 'mem-1',
          attributedMemberName: 'নাদিয়া',
          createdByMemberId: 'mem-1',
          createdAt: created,
        );
        final JournalEntrySummary voidedEntry = JournalEntrySummary(
          id: 'je-v',
          entryDate: DateTime(2026, 12, 3),
          txKind: TxKind.expense,
          amountPaisa: 50000,
          primaryAccountName: 'বাজার ও খাবার',
          secondaryAccountName: 'হাতের টাকা - নাদিয়া',
          attributedMemberId: 'mem-1',
          attributedMemberName: 'নাদিয়া',
          createdByMemberId: 'mem-1',
          createdAt: created,
          status: EntryStatus.voided,
        );

        // Within 24h -> creator MEMBER allowed, other MEMBER denied, HEAD allowed
        expect(
          canMemberEditOrVoid(
            entry: memberEntry,
            me: _regularMember,
            maxLockedMonthEnd: DateTime(2026, 11, 30),
            now: created.add(const Duration(hours: 24)),
          ),
          isTrue,
        );
        expect(
          canMemberEditOrVoid(
            entry: memberEntry,
            me: _otherMember,
            maxLockedMonthEnd: DateTime(2026, 11, 30),
            now: created.add(const Duration(hours: 1)),
          ),
          isFalse,
        );

        // Past 24h -> MEMBER denied, HEAD still allowed
        expect(
          canMemberEditOrVoid(
            entry: memberEntry,
            me: _regularMember,
            maxLockedMonthEnd: DateTime(2026, 11, 30),
            now: created.add(const Duration(hours: 24, minutes: 1)),
          ),
          isFalse,
        );
        expect(
          canMemberEditOrVoid(
            entry: memberEntry,
            me: _headMember,
            maxLockedMonthEnd: DateTime(2026, 11, 30),
            now: created.add(const Duration(days: 15)),
          ),
          isTrue,
        );

        // Month locked on or after entryDate -> denied for BOTH MEMBER and HEAD
        expect(
          canMemberEditOrVoid(
            entry: memberEntry,
            me: _headMember,
            maxLockedMonthEnd: DateTime(2026, 12, 31),
            now: created.add(const Duration(minutes: 5)),
          ),
          isFalse,
        );
        expect(
          canMemberEditOrVoid(
            entry: memberEntry,
            me: _regularMember,
            maxLockedMonthEnd: DateTime(2026, 12, 3),
            now: created.add(const Duration(minutes: 5)),
          ),
          isFalse,
        );

        // Voided entry -> always false
        expect(
          canMemberEditOrVoid(
            entry: voidedEntry,
            me: _headMember,
            maxLockedMonthEnd: null,
            now: created.add(const Duration(minutes: 1)),
          ),
          isFalse,
        );
      },
    );
  });

  group('QuickEntrySheet widget & flow tests', () {
    testWidgets(
      '2. QuickEntrySheet hides Loan Borrow/Repayment controls for MEMBER and displays them for HEAD',
      (WidgetTester tester) async {
        final LocalCacheService cache = await _createCache();
        final _FakeTransactionsRepository txRepo = _FakeTransactionsRepository(
          metadata: FamilyLedgerMetadata(
            accounts: _sampleAccounts(),
            members: const <FamilyMember>[
              _headMember,
              _regularMember,
              _otherMember,
            ],
            maxLockedMonthEnd: null,
          ),
        );

        await tester.pumpWidget(
          _wrapWithProviders(
            cache: cache,
            activeMember: _regularMember,
            txRepo: txRepo,
            child: const Scaffold(body: QuickEntrySheet()),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('tx_kind_expense')), findsOneWidget);
        expect(find.byKey(const Key('tx_kind_income')), findsOneWidget);
        expect(find.byKey(const Key('tx_kind_transfer')), findsOneWidget);
        expect(find.byKey(const Key('tx_kind_loan_borrow')), findsNothing);
        expect(find.byKey(const Key('tx_kind_loan_repayment')), findsNothing);

        await tester.pumpWidget(
          _wrapWithProviders(
            cache: cache,
            activeMember: _headMember,
            txRepo: txRepo,
            child: const Scaffold(body: QuickEntrySheet()),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('tx_kind_loan_borrow')), findsOneWidget);
        expect(find.byKey(const Key('tx_kind_loan_repayment')), findsOneWidget);
      },
    );

    testWidgets(
      '3b. submitting expense exceeding asset balance displays negative-balance warning dialog and posts on confirm',
      (WidgetTester tester) async {
        final LocalCacheService cache = await _createCache();
        final _FakeTransactionsRepository txRepo = _FakeTransactionsRepository(
          metadata: FamilyLedgerMetadata(
            accounts: _sampleAccounts(),
            members: const <FamilyMember>[_headMember, _regularMember],
            maxLockedMonthEnd: null,
          ),
        );

        await tester.pumpWidget(
          _wrapWithProviders(
            cache: cache,
            activeMember: _regularMember, // own CASH balance is ৳200 (20000 paisa)
            txRepo: txRepo,
            child: Builder(
              builder: (BuildContext context) {
                return Scaffold(
                  body: ElevatedButton(
                    onPressed: () => showQuickEntrySheet(context),
                    child: const Text('Open'),
                  ),
                );
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();

        // Tap ৳500 quick chip (50000 > 20000 balance of নাদিয়া's CASH)
        await tester.tap(find.byKey(const Key('quick_chip_500')));
        await tester.pumpAndSettle();

        // Saving without a category is refused: it is never guessed.
        await tester.ensureVisible(find.byKey(const Key('quick_entry_save_button')));
        await tester.tap(find.byKey(const Key('quick_entry_save_button')));
        await tester.pumpAndSettle();
        expect(
          find.textContaining(RegExp('ক্যাটাগরি বেছে নিন|choose a category')),
          findsOneWidget,
        );
        await tester.ensureVisible(find.byKey(const Key('category_tile_cat-exp-food')));
        await tester.tap(find.byKey(const Key('category_tile_cat-exp-food')));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.byKey(const Key('quick_entry_save_button')));
        await tester.tap(find.byKey(const Key('quick_entry_save_button')));
        await tester.pumpAndSettle();

        expect(
          find.text(AppStrings.of(AppLocale.bn).negativeBalanceWarningTitle),
          findsOneWidget,
        );
        expect(txRepo.postedRequests, isEmpty);

        await tester.tap(find.byKey(const Key('warning_proceed_button')));
        await tester.pumpAndSettle();

        expect(txRepo.postedRequests, hasLength(1));
        expect(txRepo.postedRequests.single.amountPaisa, 50000);
        expect(txRepo.postedRequests.single.fromAccountId, 'acc-mem1-cash');
        expect(txRepo.postedRequests.single.txKind, TxKind.expense);
      },
    );

    testWidgets(
      '6. tapping quick-amount chip ৳৫০০ populates amount field and preserves exact same clientTxId across failed attempt + retry',
      (WidgetTester tester) async {
        final LocalCacheService cache = await _createCache();
        final _FakeTransactionsRepository txRepo = _FakeTransactionsRepository(
          metadata: FamilyLedgerMetadata(
            accounts: _sampleAccounts(),
            members: const <FamilyMember>[_headMember, _regularMember],
            maxLockedMonthEnd: null,
          ),
        )..postError = Exception('Temporary network timeout');

        await tester.pumpWidget(
          _wrapWithProviders(
            cache: cache,
            activeMember: _headMember, // head CASH has ৳1000 so no neg balance dialog
            txRepo: txRepo,
            child: Builder(
              builder: (BuildContext context) {
                return Scaffold(
                  body: ElevatedButton(
                    onPressed: () => showQuickEntrySheet(context),
                    child: const Text('Open'),
                  ),
                );
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('quick_chip_500')));
        await tester.pumpAndSettle();

        final TextField amountField = tester.widget<TextField>(
          find.byKey(const Key('quick_entry_amount_input')),
        );
        expect(amountField.controller?.text, '৫০০');

        // First attempt (fails)
        await tester.ensureVisible(find.byKey(const Key('category_tile_cat-exp-food')));
        await tester.tap(find.byKey(const Key('category_tile_cat-exp-food')));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.byKey(const Key('quick_entry_save_button')));
        await tester.tap(find.byKey(const Key('quick_entry_save_button')));
        await tester.pumpAndSettle();

        expect(txRepo.postedRequests, hasLength(1));
        final String firstClientTxId = txRepo.postedRequests.first.clientTxId;
        expect(firstClientTxId, isNotEmpty);
        // Sheet stays open for retry
        expect(find.byType(QuickEntrySheet), findsOneWidget);

        // Retry (succeeds)
        txRepo.postError = null;
        await tester.ensureVisible(find.byKey(const Key('quick_entry_save_button')));
        await tester.tap(find.byKey(const Key('quick_entry_save_button')));
        await tester.pumpAndSettle();

        expect(txRepo.postedRequests, hasLength(2));
        expect(txRepo.postedRequests[1].clientTxId, firstClientTxId);
        expect(txRepo.postedRequests[1].amountPaisa, 50000);
        expect(find.byType(QuickEntrySheet), findsNothing);
      },
    );

    testWidgets(
      'HEAD Loan Repayment sends principal, interest, and interest expense category',
      (WidgetTester tester) async {
        final LocalCacheService cache = await _createCache();
        final _FakeTransactionsRepository txRepo = _FakeTransactionsRepository(
          metadata: FamilyLedgerMetadata(
            accounts: _sampleAccounts(),
            members: const <FamilyMember>[_headMember, _regularMember],
            maxLockedMonthEnd: null,
          ),
        );

        await tester.pumpWidget(
          _wrapWithProviders(
            cache: cache,
            activeMember: _headMember,
            txRepo: txRepo,
            child: Builder(
              builder: (BuildContext context) {
                return Scaffold(
                  body: ElevatedButton(
                    onPressed: () => showQuickEntrySheet(context),
                    child: const Text('Open'),
                  ),
                );
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('tx_kind_loan_repayment')));
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const Key('quick_entry_amount_input')),
          '900',
        );
        await tester.enterText(
          find.byKey(const Key('quick_entry_interest_input')),
          '100',
        );
        await tester.pumpAndSettle();

        await tester.ensureVisible(find.byKey(const Key('quick_entry_save_button')));
        await tester.tap(find.byKey(const Key('quick_entry_save_button')));
        await tester.pumpAndSettle();

        // Since 900 + 100 = 1000 == head CASH balance (100000 paisa), no neg balance warning!
        expect(txRepo.postedRequests, hasLength(1));
        final PostTransactionRequest req = txRepo.postedRequests.single;
        expect(req.txKind, TxKind.loanRepayment);
        expect(req.amountPaisa, 90000);
        expect(req.interestPaisa, 10000);
        expect(req.toAccountId, 'acc-loan');
        expect(req.interestExpenseAccountId, 'cat-exp-interest');
      },
    );

    testWidgets(
      'displays soft duplicate confirmation dialog within 5 minutes and posts only after confirmation',
      (WidgetTester tester) async {
        final LocalCacheService cache = await _createCache();
        final DateTime now = DateTime.now();
        final DateTime today = DateTime(now.year, now.month, now.day);
        final String currentYm =
            '${today.year.toString().padLeft(4, '0')}-${today.month.toString().padLeft(2, '0')}';

        final _FakeTransactionsRepository txRepo = _FakeTransactionsRepository(
          metadata: FamilyLedgerMetadata(
            accounts: _sampleAccounts(),
            members: const <FamilyMember>[_headMember, _regularMember],
            maxLockedMonthEnd: null,
          ),
          entries: <JournalEntrySummary>[
            JournalEntrySummary(
              id: 'je-recent',
              entryDate: today,
              txKind: TxKind.expense,
              description: 'চা-নাস্তা',
              amountPaisa: 50000,
              primaryAccountName: 'বাজার ও খাবার',
              secondaryAccountName: 'হাতের টাকা - রকিব',
              attributedMemberId: 'mem-head',
              attributedMemberName: 'রকিব',
              createdByMemberId: 'mem-head',
              createdAt: DateTime.now().toUtc().subtract(
                    const Duration(minutes: 2),
                  ),
            ),
          ],
        );

        await tester.pumpWidget(
          _wrapWithProviders(
            cache: cache,
            activeMember: _headMember,
            txRepo: txRepo,
            yearMonth: currentYm,
            child: Builder(
              builder: (BuildContext context) {
                return Scaffold(
                  body: ElevatedButton(
                    onPressed: () => showQuickEntrySheet(context),
                    child: const Text('Open'),
                  ),
                );
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('quick_chip_500')));
        await tester.pumpAndSettle();

        await tester.ensureVisible(find.byKey(const Key('category_tile_cat-exp-food')));
        await tester.tap(find.byKey(const Key('category_tile_cat-exp-food')));
        await tester.pumpAndSettle();
        await tester.ensureVisible(
          find.byKey(const Key('quick_entry_save_button')),
        );
        await tester.tap(find.byKey(const Key('quick_entry_save_button')));
        await tester.pumpAndSettle();

        expect(
          find.text(AppStrings.of(AppLocale.bn).softDuplicateWarningTitle),
          findsOneWidget,
        );
        expect(txRepo.postedRequests, isEmpty);

        // Cancel first -> stays on sheet, nothing posted
        await tester.tap(find.byKey(const Key('duplicate_cancel_button')));
        await tester.pumpAndSettle();
        expect(txRepo.postedRequests, isEmpty);
        expect(find.byType(QuickEntrySheet), findsOneWidget);

        // Save again and proceed -> posts
        await tester.tap(find.byKey(const Key('quick_entry_save_button')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('duplicate_proceed_button')));
        await tester.pumpAndSettle();

        expect(txRepo.postedRequests, hasLength(1));
        expect(txRepo.postedRequests.single.amountPaisa, 50000);
      },
    );

    testWidgets(
      'triggers soft duplicate warning dialog even when transactionFilterProvider is filtered to TxKind.income',
      (WidgetTester tester) async {
        final LocalCacheService cache = await _createCache();
        final DateTime now = DateTime.now();
        final DateTime today = DateTime(now.year, now.month, now.day);
        final String currentYm =
            '${today.year.toString().padLeft(4, '0')}-${today.month.toString().padLeft(2, '0')}';

        final _FakeTransactionsRepository txRepo = _FakeTransactionsRepository(
          metadata: FamilyLedgerMetadata(
            accounts: _sampleAccounts(),
            members: const <FamilyMember>[_headMember, _regularMember],
            maxLockedMonthEnd: null,
          ),
          entries: <JournalEntrySummary>[
            JournalEntrySummary(
              id: 'je-recent-exp',
              entryDate: today,
              txKind: TxKind.expense,
              description: 'চা-নাস্তা',
              amountPaisa: 50000,
              primaryAccountName: 'বাজার ও খাবার',
              secondaryAccountName: 'হাতের টাকা - রকিব',
              attributedMemberId: 'mem-head',
              attributedMemberName: 'রকিব',
              createdByMemberId: 'mem-head',
              createdAt: DateTime.now().toUtc().subtract(
                    const Duration(minutes: 2),
                  ),
            ),
          ],
        );

        await tester.pumpWidget(
          _wrapWithProviders(
            cache: cache,
            activeMember: _headMember,
            txRepo: txRepo,
            yearMonth: currentYm,
            child: Consumer(
              builder: (BuildContext context, WidgetRef ref, Widget? _) {
                // Keep TransactionsScreen's filter actively pinned to INCOME.
                ref.watch(transactionsListProvider);
                return Scaffold(
                  body: Column(
                    children: <Widget>[
                      ElevatedButton(
                        onPressed: () => ref
                            .read(transactionFilterProvider.notifier)
                            .setTxKind(TxKind.income),
                        child: const Text('FilterIncome'),
                      ),
                      ElevatedButton(
                        onPressed: () => showQuickEntrySheet(context),
                        child: const Text('Open'),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Filter ledger to INCOME so transactionsListProvider excludes the EXPENSE entry.
        await tester.tap(find.text('FilterIncome'));
        await tester.pumpAndSettle();

        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('quick_chip_500')));
        await tester.pumpAndSettle();

        await tester.ensureVisible(find.byKey(const Key('category_tile_cat-exp-food')));
        await tester.tap(find.byKey(const Key('category_tile_cat-exp-food')));
        await tester.pumpAndSettle();
        await tester.ensureVisible(
          find.byKey(const Key('quick_entry_save_button')),
        );
        await tester.tap(find.byKey(const Key('quick_entry_save_button')));
        await tester.pumpAndSettle();

        // Must STILL detect the unfiltered EXPENSE duplicate and show warning dialog.
        expect(
          find.text(AppStrings.of(AppLocale.bn).softDuplicateWarningTitle),
          findsOneWidget,
        );
        expect(txRepo.postedRequests, isEmpty);

        await tester.tap(find.byKey(const Key('duplicate_proceed_button')));
        await tester.pumpAndSettle();

        expect(txRepo.postedRequests, hasLength(1));
        expect(txRepo.postedRequests.single.txKind, TxKind.expense);
        expect(txRepo.postedRequests.single.amountPaisa, 50000);
      },
    );
  });

  group('TransactionsScreen, TransactionDetailSheet & Shell wiring', () {
    testWidgets(
      'groups entries by Today/Yesterday/Date, filters by type/search, and gates Void/Edit by canMemberEditOrVoid',
      (WidgetTester tester) async {
        final LocalCacheService cache = await _createCache();
        final DateTime now = DateTime.now();
        final DateTime today = DateTime(now.year, now.month, now.day);
        final DateTime yesterday = today.subtract(const Duration(days: 1));
        final bool yesterdayInSameMonth = yesterday.month == today.month;
        final String currentYm =
            '${today.year.toString().padLeft(4, '0')}-${today.month.toString().padLeft(2, '0')}';

        final List<JournalEntrySummary> entries = <JournalEntrySummary>[
          JournalEntrySummary(
            id: 'je-today',
            entryDate: today,
            txKind: TxKind.expense,
            description: 'দুপুরের খাবার',
            amountPaisa: 35000,
            primaryAccountName: 'বাজার ও খাবার',
            secondaryAccountName: 'হাতের টাকা - নাদিয়া',
            attributedMemberId: 'mem-1',
            attributedMemberName: 'নাদিয়া',
            createdByMemberId: 'mem-1',
            createdAt: DateTime.now().toUtc().subtract(const Duration(hours: 2)),
          ),
          JournalEntrySummary(
            id: 'je-yesterday',
            entryDate: yesterdayInSameMonth ? yesterday : today,
            txKind: TxKind.income,
            description: 'মাসিক বেতন',
            amountPaisa: 5000000,
            primaryAccountName: 'বেতন',
            secondaryAccountName: 'যৌথ ব্যাংক',
            attributedMemberId: 'mem-head',
            attributedMemberName: 'রকিব',
            createdByMemberId: 'mem-head',
            createdAt: DateTime.now().toUtc().subtract(const Duration(hours: 30)),
          ),
        ];

        final _FakeTransactionsRepository txRepo = _FakeTransactionsRepository(
          metadata: FamilyLedgerMetadata(
            accounts: _sampleAccounts(),
            members: const <FamilyMember>[_headMember, _regularMember],
            maxLockedMonthEnd: null,
          ),
          entries: entries,
        );

        await tester.pumpWidget(
          _wrapWithProviders(
            cache: cache,
            activeMember: _regularMember,
            txRepo: txRepo,
            yearMonth: currentYm,
            child: const Scaffold(body: TransactionsScreen()),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text(AppStrings.of(AppLocale.bn).today), findsOneWidget);
        if (yesterdayInSameMonth) {
          expect(
            find.text(AppStrings.of(AppLocale.bn).yesterday),
            findsOneWidget,
          );
        }
        expect(find.text('-৳৩৫০'), findsOneWidget);
        expect(find.text('+৳৫০,০০০'), findsOneWidget);

        // Filter to Income only
        await tester.tap(find.byKey(const Key('tx_filter_income')));
        await tester.pumpAndSettle();
        expect(find.text('+৳৫০,০০০'), findsOneWidget);
        expect(find.text('-৳৩৫০'), findsNothing);

        // Back to All, tap HEAD's entry as MEMBER -> Edit/Void hidden
        await tester.tap(find.byKey(const Key('tx_filter_all')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('+৳৫০,০০০'));
        await tester.pumpAndSettle();

        expect(find.byType(TransactionDetailSheet), findsOneWidget);
        expect(find.byKey(const Key('tx_detail_void_button')), findsNothing);
        expect(find.byKey(const Key('tx_detail_edit_button')), findsNothing);

        Navigator.of(tester.element(find.byType(TransactionDetailSheet))).pop();
        await tester.pumpAndSettle();

        // Tap MEMBER's own recent entry (<24h) -> Edit/Void visible and Void calls RPC
        await tester.tap(find.text('-৳৩৫০'));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('tx_detail_edit_button')), findsOneWidget);
        expect(find.byKey(const Key('tx_detail_void_button')), findsOneWidget);

        await tester.tap(find.byKey(const Key('tx_detail_void_button')));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('confirm_void_button')));
        await tester.pumpAndSettle();

        expect(txRepo.voidOrReplaceCalls, hasLength(1));
        expect(txRepo.voidOrReplaceCalls.single.entryId, 'je-today');
        expect(txRepo.voidOrReplaceCalls.single.replacement, isNull);
      },
    );

    testWidgets(
      'MainShellScaffold wires tab 1 to TransactionsScreen and center + FAB to showQuickEntrySheet',
      (WidgetTester tester) async {
        final LocalCacheService cache = await _createCache();
        final _FakeTransactionsRepository txRepo = _FakeTransactionsRepository(
          metadata: FamilyLedgerMetadata(
            accounts: _sampleAccounts(),
            members: const <FamilyMember>[_headMember, _regularMember],
            maxLockedMonthEnd: null,
          ),
        );

        await tester.pumpWidget(
          _wrapWithProviders(
            cache: cache,
            activeMember: _headMember,
            txRepo: txRepo,
            child: const MainShellScaffold(),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text(AppStrings.of(AppLocale.bn).navTransactions));
        await tester.pumpAndSettle();
        expect(find.byType(TransactionsScreen), findsOneWidget);

        await tester.tap(find.byKey(const Key('center_quick_entry_fab')));
        await tester.pumpAndSettle();
        expect(find.byType(QuickEntrySheet), findsOneWidget);
      },
    );

    testWidgets(
      'TransactionsScreen search filter narrows rows and TransactionDetailSheet Edit triggers Void+Replace',
      (WidgetTester tester) async {
        final LocalCacheService cache = await _createCache();
        final DateTime now = DateTime.now();
        final DateTime olderDay = DateTime(now.year, now.month, 1);
        final String currentYm =
            '${now.year.toString().padLeft(4, '0')}-${now.month.toString().padLeft(2, '0')}';

        final List<JournalEntrySummary> entries = <JournalEntrySummary>[
          JournalEntrySummary(
            id: 'je-edit-me',
            entryDate: olderDay,
            txKind: TxKind.expense,
            description: 'মুদিখানা',
            amountPaisa: 40000,
            primaryAccountName: 'বাজার ও খাবার',
            secondaryAccountName: 'হাতের টাকা - রকিব',
            attributedMemberId: 'mem-1',
            attributedMemberName: 'নাদিয়া',
            createdByMemberId: 'mem-1',
            createdAt: DateTime.now().toUtc().subtract(const Duration(days: 5)),
          ),
          JournalEntrySummary(
            id: 'je-other-row',
            entryDate: olderDay,
            txKind: TxKind.income,
            description: 'ফ্রিল্যান্স প্রজেক্ট',
            amountPaisa: 120000,
            primaryAccountName: 'বেতন',
            secondaryAccountName: 'যৌথ ব্যাংক',
            attributedMemberId: 'mem-head',
            attributedMemberName: 'রকিব',
            createdByMemberId: 'mem-head',
            createdAt: DateTime.now().toUtc().subtract(const Duration(days: 5)),
          ),
        ];

        final _FakeTransactionsRepository txRepo = _FakeTransactionsRepository(
          metadata: FamilyLedgerMetadata(
            accounts: _sampleAccounts(),
            members: const <FamilyMember>[_headMember, _regularMember],
            maxLockedMonthEnd: null,
          ),
          entries: entries,
        );

        await tester.pumpWidget(
          _wrapWithProviders(
            cache: cache,
            activeMember: _headMember,
            txRepo: txRepo,
            yearMonth: currentYm,
            child: const Scaffold(body: TransactionsScreen()),
          ),
        );
        await tester.pumpAndSettle();

        // Both visible initially
        expect(find.text('-৳৪০০'), findsOneWidget);
        expect(find.text('+৳১,২০০'), findsOneWidget);

        // Search narrows to grocery entry
        await tester.enterText(
          find.byKey(const Key('tx_search_input')),
          'মুদিখানা',
        );
        await tester.pumpAndSettle();
        expect(find.text('-৳৪০০'), findsOneWidget);
        expect(find.text('+৳১,২০০'), findsNothing);

        // Tap row -> open Detail sheet -> tap Edit -> opens prefilled QuickEntrySheet
        await tester.tap(find.text('-৳৪০০'));
        await tester.pumpAndSettle();
        expect(find.byType(TransactionDetailSheet), findsOneWidget);

        await tester.tap(find.byKey(const Key('tx_detail_edit_button')));
        await tester.pumpAndSettle();
        expect(find.byType(QuickEntrySheet), findsOneWidget);

        await tester.tap(find.byKey(const Key('quick_chip_500')));
        await tester.pumpAndSettle();
        await tester.ensureVisible(
          find.byKey(const Key('quick_entry_save_button')),
        );
        await tester.tap(find.byKey(const Key('quick_entry_save_button')));
        await tester.pumpAndSettle();

        expect(txRepo.voidOrReplaceCalls, hasLength(1));
        final call = txRepo.voidOrReplaceCalls.single;
        expect(call.entryId, 'je-edit-me');
        expect(call.replacement, isNotNull);
        expect(call.replacement!.amountPaisa, 50000);
        // Preserves original attributed member ('mem-1') when HEAD edits!
        expect(call.replacement!.attributedMemberId, 'mem-1');
      },
    );
  });
}
