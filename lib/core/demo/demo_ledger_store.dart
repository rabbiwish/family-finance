import 'dart:async';
import 'dart:math';

import 'package:uuid/uuid.dart';

import '../../features/assets/account_statement_models.dart';
import '../../features/assets/assets_repository.dart';
import '../../features/auth/auth_repository.dart';
import '../../features/dashboard/dashboard_provider.dart';
import '../../features/onboarding/onboarding_repository.dart';
import '../../features/planning/planning_models.dart';
import '../../features/planning/planning_repository.dart';
import '../../features/reports/reports_repository.dart';
import '../../features/reports/report_period.dart';
import '../../features/transactions/transactions_repository.dart';
import '../models/accounting_models.dart';

class _DemoLine {
  const _DemoLine({
    required this.accountId,
    this.debitPaisa = 0,
    this.creditPaisa = 0,
  });

  final String accountId;
  final int debitPaisa;
  final int creditPaisa;
}

class _DemoEntry {
  _DemoEntry({
    required this.id,
    required this.clientTxId,
    required this.entryDate,
    required this.txKind,
    required this.transferSubtype,
    required this.description,
    required this.createdByMemberId,
    required this.attributedMemberId,
    required this.createdAt,
    required this.lines,
  });

  final String id;
  final String clientTxId;
  final DateTime entryDate;
  final TxKind txKind;
  final TransferSubtype? transferSubtype;
  final String description;
  final String createdByMemberId;
  final String attributedMemberId;
  DateTime createdAt;
  final List<_DemoLine> lines;
  EntryStatus status = EntryStatus.posted;
}

class _DemoAccountRecord {
  _DemoAccountRecord({
    required this.id,
    required this.name,
    required this.accountType,
    required this.subtype,
    this.categoryGroup,
    this.ownerMemberId,
    this.isSystem = false,
    this.sortOrder = 0,
    this.cardColor,
  });

  final String id;
  String name;
  final AccountType accountType;
  final AccountSubtype subtype;
  String? categoryGroup;
  final String? ownerMemberId;
  final bool isSystem;
  bool isArchived = false;
  final int sortOrder;
  String? cardColor;
}

/// Fully interactive, strictly balanced in-memory double-entry ledger used when
/// launching with `--dart-define=DEMO_MODE=true` for offline emulator preview.
class DemoLedgerStore
    implements
        AuthRepository,
        OnboardingRepository,
        DashboardRepository,
        TransactionsRepository,
        AssetsAndSettingsRepository,
        ReportsRepository,
        PeriodReportsRepository,
        PlanningRepository {
  DemoLedgerStore() {
    _seedRealisticBangladeshiFamily();
  }

  static const Uuid _uuid = Uuid();

  final StreamController<AuthUserSnapshot?> _authController =
      StreamController<AuthUserSnapshot?>.broadcast();

  AuthUserSnapshot? _currentUser = const AuthUserSnapshot(
    id: 'demo-user-head',
    email: 'rokib@familyfinance.demo',
    displayName: 'রকিবুল ইসলাম',
  );

  late Family _family;
  final List<FamilyMember> _members = <FamilyMember>[];
  final List<_DemoAccountRecord> _accounts = <_DemoAccountRecord>[];
  final List<_DemoEntry> _entries = <_DemoEntry>[];
  final Set<String> _lockedYearMonths = <String>{'2026-10'};
  final Map<String, DateTime> _activeInvites = <String, DateTime>{};

  void _seedRealisticBangladeshiFamily() {
    final DateTime now = DateTime.now();
    final DateTime thisMonth = DateTime(now.year, now.month, 1);

    _family = Family(
      id: 'demo-family-1',
      name: 'রকিবের পরিবার',
      currencyCode: 'BDT',
      currencySymbol: '৳',
      createdBy: 'demo-user-head',
      createdAt: DateTime.utc(2026, 6, 1),
    );

    _members.addAll(<FamilyMember>[
      FamilyMember(
        id: 'member-head',
        familyId: _family.id,
        userId: 'demo-user-head',
        displayName: 'রকিব (প্রধান)',
        role: MemberRole.head,
        isActive: true,
        joinedAt: DateTime.utc(2026, 6, 1),
      ),
      FamilyMember(
        id: 'member-wife',
        familyId: _family.id,
        userId: 'demo-user-wife',
        displayName: 'তানজিলা',
        role: MemberRole.member,
        isActive: true,
        joinedAt: DateTime.utc(2026, 6, 2),
      ),
      FamilyMember(
        id: 'member-father',
        familyId: _family.id,
        userId: 'demo-user-father',
        displayName: 'আব্বু',
        role: MemberRole.member,
        isActive: true,
        joinedAt: DateTime.utc(2026, 6, 3),
      ),
    ]);

    _accounts.addAll(<_DemoAccountRecord>[
      // Liquid Assets
      _DemoAccountRecord(
        id: 'acc-bank',
        name: 'ইসলামী ব্যাংক',
        accountType: AccountType.asset,
        subtype: AccountSubtype.bank,
        ownerMemberId: 'member-head',
        sortOrder: 1,
      ),
      _DemoAccountRecord(
        id: 'acc-cash-head',
        name: 'হাতের টাকা - রকিব',
        accountType: AccountType.asset,
        subtype: AccountSubtype.cash,
        ownerMemberId: 'member-head',
        sortOrder: 2,
      ),
      _DemoAccountRecord(
        id: 'acc-cash-wife',
        name: 'হাতের টাকা - তানজিলা',
        accountType: AccountType.asset,
        subtype: AccountSubtype.cash,
        ownerMemberId: 'member-wife',
        sortOrder: 3,
      ),
      _DemoAccountRecord(
        id: 'acc-bkash',
        name: 'বিকাশ (যৌথ)',
        accountType: AccountType.asset,
        subtype: AccountSubtype.mfs,
        ownerMemberId: null,
        sortOrder: 4,
      ),
      // Savings & Fixed Assets
      _DemoAccountRecord(
        id: 'acc-dps',
        name: 'মাসিক DPS (ডাচ-বাংলা)',
        accountType: AccountType.asset,
        subtype: AccountSubtype.savings,
        ownerMemberId: null,
        sortOrder: 5,
      ),
      _DemoAccountRecord(
        id: 'acc-gold',
        name: 'পারিবারিক স্বর্ণালঙ্কার',
        accountType: AccountType.asset,
        subtype: AccountSubtype.fixedAsset,
        ownerMemberId: null,
        sortOrder: 6,
      ),
      // Liabilities
      _DemoAccountRecord(
        id: 'acc-loan',
        name: 'হোম রেনোভেশন লোন',
        accountType: AccountType.liability,
        subtype: AccountSubtype.loan,
        ownerMemberId: 'member-head',
        sortOrder: 7,
      ),
      // System Equity
      _DemoAccountRecord(
        id: 'acc-open-eq',
        name: 'Opening Balance Equity',
        accountType: AccountType.equity,
        subtype: AccountSubtype.systemEquity,
        isSystem: true,
        sortOrder: 1,
      ),
      _DemoAccountRecord(
        id: 'acc-reval-eq',
        name: 'Asset Revaluation Reserve',
        accountType: AccountType.equity,
        subtype: AccountSubtype.systemEquity,
        isSystem: true,
        sortOrder: 2,
      ),
      // Income Categories
      _DemoAccountRecord(
        id: 'inc-salary',
        name: 'বেতন (Salary)',
        accountType: AccountType.income,
        subtype: AccountSubtype.category,
        categoryGroup: 'চাকরি ও বেতনভিত্তিক আয়',
        sortOrder: 1,
      ),
      _DemoAccountRecord(
        id: 'inc-business',
        name: 'ব্যবসা (Business)',
        accountType: AccountType.income,
        subtype: AccountSubtype.category,
        categoryGroup: 'ব্যবসা ও স্ব-কর্মসংস্থান আয়',
        sortOrder: 2,
      ),
      _DemoAccountRecord(
        id: 'inc-side',
        name: 'ফ্রিল্যান্সিং ও অতিরিক্ত আয়',
        accountType: AccountType.income,
        subtype: AccountSubtype.category,
        categoryGroup: 'ফ্রিল্যান্সিং ও ডিজিটাল আয়',
        sortOrder: 3,
      ),
      _DemoAccountRecord(
        id: 'inc-rent',
        name: 'ভাড়া আয়',
        accountType: AccountType.income,
        subtype: AccountSubtype.category,
        categoryGroup: 'ভাড়া ও সম্পদভিত্তিক আয়',
        sortOrder: 4,
      ),
      // Expense Categories
      _DemoAccountRecord(
        id: 'exp-grocery',
        name: 'বাজার ও খাবার',
        accountType: AccountType.expense,
        subtype: AccountSubtype.category,
        categoryGroup: 'খাবার ও বাজার খরচ',
        sortOrder: 1,
      ),
      _DemoAccountRecord(
        id: 'exp-rent',
        name: 'বাসা ভাড়া ও ইউটিলিটি',
        accountType: AccountType.expense,
        subtype: AccountSubtype.category,
        categoryGroup: 'আবাসন ও ঘরবাড়ি',
        sortOrder: 2,
      ),
      _DemoAccountRecord(
        id: 'exp-edu',
        name: 'শিক্ষা',
        accountType: AccountType.expense,
        subtype: AccountSubtype.category,
        categoryGroup: 'শিক্ষা ও দক্ষতা উন্নয়ন',
        sortOrder: 3,
      ),
      _DemoAccountRecord(
        id: 'exp-med',
        name: 'চিকিৎসা ও ওষুধ',
        accountType: AccountType.expense,
        subtype: AccountSubtype.category,
        categoryGroup: 'স্বাস্থ্য ও চিকিৎসা',
        sortOrder: 4,
      ),
      _DemoAccountRecord(
        id: 'exp-transport',
        name: 'যাতায়াত ও জ্বালানি',
        accountType: AccountType.expense,
        subtype: AccountSubtype.category,
        categoryGroup: 'যাতায়াত ও যানবাহন',
        sortOrder: 5,
      ),
      _DemoAccountRecord(
        id: 'exp-shopping',
        name: 'পোশাক ও শপিং',
        accountType: AccountType.expense,
        subtype: AccountSubtype.category,
        categoryGroup: 'পোশাক ও ফ্যাশন',
        sortOrder: 6,
      ),
      _DemoAccountRecord(
        id: 'exp-maintenance',
        name: 'মেরামত ও রক্ষণাবেক্ষণ',
        accountType: AccountType.expense,
        subtype: AccountSubtype.category,
        categoryGroup: 'আবাসন ও ঘরবাড়ি',
        sortOrder: 7,
      ),
      _DemoAccountRecord(
        id: 'exp-interest',
        name: 'ঋণের সুদ ও ব্যাংক চার্জ',
        accountType: AccountType.expense,
        subtype: AccountSubtype.category,
        categoryGroup: 'আর্থিক, ব্যাংকিং ও আইনি খরচ',
        sortOrder: 8,
      ),
      _DemoAccountRecord(
        id: 'exp-charity',
        name: 'দান ও যাকাত',
        accountType: AccountType.expense,
        subtype: AccountSubtype.category,
        categoryGroup: 'সামাজিকতা, উপহার ও দান',
        sortOrder: 9,
      ),
    ]);

    // 1. Opening balances 6 months ago (strictly balanced via Opening Balance Equity)
    final DateTime start = DateTime(thisMonth.year, thisMonth.month - 5, 1);
    _addBalanced(
      date: start,
      kind: TxKind.openingBalance,
      desc: 'প্রারম্ভিক ব্যাংক ব্যালেন্স',
      by: 'member-head',
      dr: 'acc-bank',
      cr: 'acc-open-eq',
      paisa: 12000000, // ৳1,20,000
    );
    _addBalanced(
      date: start,
      kind: TxKind.openingBalance,
      desc: 'প্রারম্ভিক DPS সঞ্চয়',
      by: 'member-head',
      dr: 'acc-dps',
      cr: 'acc-open-eq',
      paisa: 42000000, // ৳4,20,000
    );
    _addBalanced(
      date: start,
      kind: TxKind.openingBalance,
      desc: 'পারিবারিক স্বর্ণালঙ্কার',
      by: 'member-head',
      dr: 'acc-gold',
      cr: 'acc-open-eq',
      paisa: 62000000, // ৳6,20,000
    );
    _addBalanced(
      date: start,
      kind: TxKind.openingBalance,
      desc: 'প্রারম্ভিক হোম লোন দায়',
      by: 'member-head',
      dr: 'acc-open-eq',
      cr: 'acc-loan',
      paisa: 11000000, // ৳1,10,000
    );
    _addBalanced(
      date: start,
      kind: TxKind.openingBalance,
      desc: 'প্রারম্ভিক ক্যাশ ও বিকাশ',
      by: 'member-head',
      dr: 'acc-cash-head',
      cr: 'acc-open-eq',
      paisa: 1500000,
    );
    _addBalanced(
      date: start,
      kind: TxKind.openingBalance,
      desc: 'প্রারম্ভিক বিকাশ',
      by: 'member-head',
      dr: 'acc-bkash',
      cr: 'acc-open-eq',
      paisa: 1200000,
    );

    // 2. Five historical months for realistic 6-month spline chart & Net Worth growth
    final List<int> histIncomes = <int>[7800000, 8200000, 8000000, 8800000, 9100000];
    final List<int> histExpenses = <int>[5600000, 6100000, 5400000, 5900000, 5700000];
    for (int i = 0; i < 5; i++) {
      final DateTime m = DateTime(thisMonth.year, thisMonth.month - (5 - i), 5);
      _addBalanced(
        date: m,
        kind: TxKind.income,
        desc: 'মাসিক বেতন',
        by: 'member-head',
        dr: 'acc-bank',
        cr: 'inc-salary',
        paisa: histIncomes[i],
      );
      _addBalanced(
        date: DateTime(m.year, m.month, 10),
        kind: TxKind.expense,
        desc: 'মাসিক বাজার ও পারিবারিক খরচ',
        by: 'member-wife',
        dr: 'exp-grocery',
        cr: 'acc-bank',
        paisa: histExpenses[i],
      );
      _addBalanced(
        date: DateTime(m.year, m.month, 15),
        kind: TxKind.transfer,
        transferSubtype: TransferSubtype.savingsContribution,
        desc: 'মাসিক DPS কিস্তি',
        by: 'member-head',
        dr: 'acc-dps',
        cr: 'acc-bank',
        paisa: 500000, // ৳5,000
      );
      // Loan installment (principal ৳6,000 + interest ৳500)
      _entries.add(
        _DemoEntry(
          id: _uuid.v4(),
          clientTxId: _uuid.v4(),
          entryDate: DateTime(m.year, m.month, 20),
          txKind: TxKind.loanRepayment,
          transferSubtype: null,
          description: 'হোম লোন কিস্তি',
          createdByMemberId: 'member-head',
          attributedMemberId: 'member-head',
          createdAt: DateTime.utc(m.year, m.month, 20, 10),
          lines: const <_DemoLine>[
            _DemoLine(accountId: 'acc-loan', debitPaisa: 600000),
            _DemoLine(accountId: 'exp-interest', debitPaisa: 50000),
            _DemoLine(accountId: 'acc-bank', creditPaisa: 650000),
          ],
        ),
      );
    }

    // 3. Current month rich transactions (leave পোশাক, মেরামত, দান at ৳0 for Zero-Spend showcase!)
    final DateTime d1 = DateTime(now.year, now.month, 1);
    final DateTime d2 = DateTime(now.year, now.month, now.day > 1 ? now.day - 1 : 1);
    final DateTime today = DateTime(now.year, now.month, now.day);

    _addBalanced(
      date: d1,
      kind: TxKind.income,
      desc: 'মাসিক বেতন — ডিসেম্বর',
      by: 'member-head',
      dr: 'acc-bank',
      cr: 'inc-salary',
      paisa: 7500000, // ৳75,000
    );
    _addBalanced(
      date: d1,
      kind: TxKind.income,
      desc: 'ফ্রিল্যান্স প্রোজেক্ট পেমেন্ট',
      by: 'member-head',
      dr: 'acc-bkash',
      cr: 'inc-side',
      paisa: 2000000, // ৳20,000
    );
    // Internal family transfer (ZERO double calculation!)
    _addBalanced(
      date: d1,
      kind: TxKind.transfer,
      transferSubtype: TransferSubtype.memberTransfer,
      desc: 'সংসার ও বাজারের জন্য তানজিলাকে দেওয়া',
      by: 'member-head',
      dr: 'acc-cash-wife',
      cr: 'acc-bank',
      paisa: 2500000, // ৳25,000
    );
    _addBalanced(
      date: d1,
      kind: TxKind.transfer,
      transferSubtype: TransferSubtype.savingsContribution,
      desc: 'মাসিক DPS জমা',
      by: 'member-head',
      dr: 'acc-dps',
      cr: 'acc-bank',
      paisa: 500000, // ৳5,000
    );
    _addBalanced(
      date: d2,
      kind: TxKind.expense,
      desc: 'সাপ্তাহিক কাঁচাবাজার ও মুদি',
      by: 'member-wife',
      dr: 'exp-grocery',
      cr: 'acc-cash-wife',
      paisa: 1850000, // ৳18,500
    );
    _addBalanced(
      date: d2,
      kind: TxKind.expense,
      desc: 'বাসা ভাড়া, বিদ্যুৎ ও ইন্টারনেট বিল',
      by: 'member-head',
      dr: 'exp-rent',
      cr: 'acc-bank',
      paisa: 1650000, // ৳16,500
    );
    _addBalanced(
      date: d2,
      kind: TxKind.expense,
      desc: 'স্কুল টিউশন ও বইখাতা',
      by: 'member-wife',
      dr: 'exp-edu',
      cr: 'acc-bkash',
      paisa: 650000, // ৳6,500
    );
    _addBalanced(
      date: today,
      kind: TxKind.expense,
      desc: 'আব্বুর নিয়মিত ওষুধ ও চেকআপ',
      by: 'member-father',
      dr: 'exp-med',
      cr: 'acc-bkash',
      paisa: 520000, // ৳5,200
    );
    _addBalanced(
      date: today,
      kind: TxKind.expense,
      desc: 'অফিস যাতায়াত ও সিএনজি',
      by: 'member-head',
      dr: 'exp-transport',
      cr: 'acc-cash-head',
      paisa: 420000, // ৳4,200
    );
    // Gold appreciation revaluation (+৳34,000 via Revaluation Reserve, NOT monthly income!)
    _addBalanced(
      date: today,
      kind: TxKind.revaluation,
      desc: 'স্বর্ণের বর্তমান বাজারমূল্য সমন্বয়',
      by: 'member-head',
      dr: 'acc-gold',
      cr: 'acc-reval-eq',
      paisa: 3400000,
    );
  }

  void _addBalanced({
    required DateTime date,
    required TxKind kind,
    required String desc,
    required String by,
    required String dr,
    required String cr,
    required int paisa,
    TransferSubtype? transferSubtype,
  }) {
    _entries.add(
      _DemoEntry(
        id: _uuid.v4(),
        clientTxId: _uuid.v4(),
        entryDate: DateTime(date.year, date.month, date.day),
        txKind: kind,
        transferSubtype: transferSubtype,
        description: desc,
        createdByMemberId: by,
        attributedMemberId: by,
        createdAt: DateTime.utc(date.year, date.month, date.day, 12),
        lines: <_DemoLine>[
          _DemoLine(accountId: dr, debitPaisa: paisa),
          _DemoLine(accountId: cr, creditPaisa: paisa),
        ],
      ),
    );
  }

  // ---- AuthRepository ----

  @override
  Stream<AuthUserSnapshot?> authStateChanges() async* {
    yield _currentUser;
    yield* _authController.stream;
  }

  @override
  AuthUserSnapshot? get currentUser => _currentUser;

  @override
  Future<void> signInWithGoogle() async {
    _currentUser = const AuthUserSnapshot(
      id: 'demo-user-head',
      email: 'rokib@familyfinance.demo',
      displayName: 'রকিবুল ইসলাম',
    );
    _authController.add(_currentUser);
  }

  @override
  Future<void> signInWithEmail(String email, String password) => signInWithGoogle();

  @override
  Future<void> signUpWithEmail(String email, String password, {String? displayName}) =>
      signInWithGoogle();

  @override
  Future<void> signOut() async {
    _currentUser = null;
    _authController.add(null);
  }

  // ---- OnboardingRepository ----

  @override
  Future<ActiveFamilyContext?> fetchActiveFamilyContext(String userId) async {
    final FamilyMember head = _members.first;
    return ActiveFamilyContext(family: _family, member: head);
  }

  @override
  Future<String> createFamily({
    required String familyName,
    required String displayName,
    String currencyCode = 'USD',
    String currencySymbol = r'$',
  }) async {
    _family = Family(
      id: _family.id,
      name: familyName,
      currencyCode: currencyCode,
      currencySymbol: currencySymbol,
      createdBy: _family.createdBy,
      createdAt: _family.createdAt,
    );
    return _family.id;
  }

  @override
  Future<String> joinFamilyByToken({
    required String token,
    required String displayName,
  }) async =>
      _family.id;

  // ---- Helpers for Balance & Reporting Math ----

  DateTime _monthStart(String ym) {
    final List<String> p = ym.split('-');
    return DateTime(int.parse(p[0]), int.parse(p[1]), 1);
  }

  DateTime _monthEnd(String ym) {
    final DateTime s = _monthStart(ym);
    return DateTime(s.year, s.month + 1, 0);
  }

  _DemoAccountRecord _accById(String id) =>
      _accounts.firstWhere((_DemoAccountRecord a) => a.id == id);

  FamilyMember? _memberById(String? id) {
    if (id == null) return null;
    for (final FamilyMember m in _members) {
      if (m.id == id) return m;
    }
    return null;
  }

  int _accountBalanceAsOf(String accountId, DateTime asOf) {
    final _DemoAccountRecord acc = _accById(accountId);
    int dr = 0;
    int cr = 0;
    for (final _DemoEntry e in _entries) {
      if (e.status != EntryStatus.posted) continue;
      if (e.entryDate.isAfter(asOf)) continue;
      for (final _DemoLine l in e.lines) {
        if (l.accountId == accountId) {
          dr += l.debitPaisa;
          cr += l.creditPaisa;
        }
      }
    }
    if (acc.accountType == AccountType.asset ||
        acc.accountType == AccountType.expense) {
      return dr - cr;
    }
    return cr - dr;
  }

  FamilyAccount _toFamilyAccount(_DemoAccountRecord a, DateTime asOf) {
    final FamilyMember? owner = _memberById(a.ownerMemberId);
    return FamilyAccount(
      id: a.id,
      name: a.name,
      accountType: a.accountType,
      subtype: a.subtype,
      categoryGroup: a.categoryGroup,
      ownerMemberId: a.ownerMemberId,
      ownerDisplayName: owner?.displayName,
      ownerIsActive: owner?.isActive ?? true,
      isSystem: a.isSystem,
      isArchived: a.isArchived,
      balancePaisa: _accountBalanceAsOf(a.id, asOf),
      cardColor: a.cardColor,
    );
  }

  JournalEntrySummary _toSummary(_DemoEntry e, {int? accountDeltaPaisa}) {
    final int totalDebit = e.lines.fold<int>(0, (int s, _DemoLine l) => s + l.debitPaisa);
    String primary = '';
    String secondary = '';
    final _DemoLine firstDr = e.lines.firstWhere(
      (_DemoLine l) => l.debitPaisa > 0,
      orElse: () => e.lines.first,
    );
    final _DemoLine firstCr = e.lines.firstWhere(
      (_DemoLine l) => l.creditPaisa > 0,
      orElse: () => e.lines.last,
    );
    final List<FundingSplitDetail> fundingSplits = (e.txKind == TxKind.expense ||
            e.txKind == TxKind.transfer ||
            e.txKind == TxKind.loanRepayment)
        ? (e.lines
            .where((_DemoLine l) => l.creditPaisa > 0)
            .toList()
          ..sort((_DemoLine a, _DemoLine b) =>
              b.creditPaisa.compareTo(a.creditPaisa)))
            .map(
              (_DemoLine l) => FundingSplitDetail(
                accountId: l.accountId,
                accountName: _accById(l.accountId).name,
                amountPaisa: l.creditPaisa,
              ),
            )
            .toList()
        : const <FundingSplitDetail>[];

    final List<_DemoLine> transferFeeLines = e.txKind == TxKind.transfer
        ? (e.lines
              .where(
                (_DemoLine l) =>
                    l.debitPaisa > 0 &&
                    _accById(l.accountId).accountType == AccountType.expense,
              )
              .toList()
            ..sort(
              (_DemoLine a, _DemoLine b) =>
                  b.debitPaisa.compareTo(a.debitPaisa),
            ))
        : const <_DemoLine>[];
    final int feePaisa = transferFeeLines.fold<int>(
      0,
      (int s, _DemoLine l) => s + l.debitPaisa,
    );
    final String? feeAccountId =
        transferFeeLines.isNotEmpty ? transferFeeLines.first.accountId : null;
    final String feeAccountName = feeAccountId != null
        ? _accById(feeAccountId).name
        : '';

    final int nonExpenseDebit = e.txKind == TxKind.transfer
        ? e.lines
            .where(
              (_DemoLine l) =>
                  _accById(l.accountId).accountType != AccountType.expense,
            )
            .fold<int>(0, (int s, _DemoLine l) => s + l.debitPaisa)
        : totalDebit;
    final int displayAmount =
        (e.txKind == TxKind.transfer && nonExpenseDebit > 0)
            ? nonExpenseDebit
            : totalDebit;

    switch (e.txKind) {
      case TxKind.income:
        primary = _accById(firstCr.accountId).name;
        secondary = _accById(firstDr.accountId).name;
      case TxKind.expense:
        primary = _accById(firstDr.accountId).name;
        secondary = fundingSplits.length > 1
            ? formatFundingSplitNames(fundingSplits)
            : _accById(firstCr.accountId).name;
      case TxKind.transfer:
        final _DemoLine destLine = e.lines.firstWhere(
          (_DemoLine l) =>
              l.debitPaisa > 0 &&
              _accById(l.accountId).accountType != AccountType.expense,
          orElse: () => firstDr,
        );
        primary = fundingSplits.length > 1
            ? formatFundingSplitNames(fundingSplits)
            : _accById(firstCr.accountId).name;
        secondary = _accById(destLine.accountId).name;
      case TxKind.loanBorrow:
        primary = _accById(firstCr.accountId).name;
        secondary = _accById(firstDr.accountId).name;
      case TxKind.loanRepayment:
        final _DemoLine liabLine = e.lines.firstWhere(
          (_DemoLine l) => _accById(l.accountId).accountType == AccountType.liability,
          orElse: () => firstDr,
        );
        primary = _accById(liabLine.accountId).name;
        secondary = fundingSplits.length > 1
            ? formatFundingSplitNames(fundingSplits)
            : _accById(firstCr.accountId).name;
      case TxKind.openingBalance:
      case TxKind.revaluation:
        primary = _accById(firstDr.accountId).name;
        secondary = _accById(firstCr.accountId).name;
    }

    final FamilyMember? attr = _memberById(e.attributedMemberId);
    return JournalEntrySummary(
      id: e.id,
      entryDate: e.entryDate,
      txKind: e.txKind,
      transferSubtype: e.transferSubtype,
      description: e.description,
      amountPaisa: displayAmount,
      primaryAccountName: primary,
      secondaryAccountName: secondary,
      attributedMemberId: e.attributedMemberId,
      attributedMemberName: attr?.displayName ?? '',
      createdByMemberId: e.createdByMemberId,
      createdAt: e.createdAt,
      status: e.status,
      fundingSplits: fundingSplits,
      feePaisa: feePaisa,
      feeAccountId: feeAccountId,
      feeAccountName: feeAccountName,
      accountDeltaPaisa: accountDeltaPaisa,
    );
  }

  // ---- DashboardRepository ----

  @override
  Future<DashboardSummary> fetchDashboardSummary({
    required String familyId,
    required String yearMonth,
  }) async {
    final DateTime start = _monthStart(yearMonth);
    final DateTime end = _monthEnd(yearMonth);
    final DateTime prevEnd = start.subtract(const Duration(days: 1));

    int totalAssets = 0;
    int totalLiabilities = 0;
    int prevAssets = 0;
    int prevLiabilities = 0;
    final List<FamilyAccount> bsAccounts = <FamilyAccount>[];

    for (final _DemoAccountRecord a in _accounts) {
      if (a.accountType == AccountType.asset ||
          a.accountType == AccountType.liability) {
        final int bal = _accountBalanceAsOf(a.id, end);
        final int pBal = _accountBalanceAsOf(a.id, prevEnd);
        if (a.accountType == AccountType.asset) {
          totalAssets += bal;
          prevAssets += pBal;
        } else {
          totalLiabilities += bal;
          prevLiabilities += pBal;
        }
        if (!a.isArchived || bal != 0) {
          bsAccounts.add(_toFamilyAccount(a, end));
        }
      }
    }

    int monthIncome = 0;
    int monthExpense = 0;
    final Map<String, int> spendMap = <String, int>{};

    for (final _DemoEntry e in _entries) {
      if (e.status != EntryStatus.posted) continue;
      if (e.entryDate.isBefore(start) || e.entryDate.isAfter(end)) continue;
      for (final _DemoLine l in e.lines) {
        final _DemoAccountRecord acc = _accById(l.accountId);
        if (acc.accountType == AccountType.income) {
          monthIncome += l.creditPaisa - l.debitPaisa;
        } else if (acc.accountType == AccountType.expense) {
          final int net = l.debitPaisa - l.creditPaisa;
          monthExpense += net;
          spendMap[acc.id] = (spendMap[acc.id] ?? 0) + net;
        }
      }
    }

    final List<CategoryAmount> spendingByCat = spendMap.entries
        .where((MapEntry<String, int> e) => e.value > 0)
        .map((MapEntry<String, int> e) => CategoryAmount(
              accountId: e.key,
              name: _accById(e.key).name,
              amountPaisa: e.value,
            ))
        .toList()
      ..sort((CategoryAmount a, CategoryAmount b) =>
          b.amountPaisa.compareTo(a.amountPaisa));

    final List<JournalEntrySummary> recent = _entries
        .where((_DemoEntry e) => e.status == EntryStatus.posted)
        .map(_toSummary)
        .toList()
      ..sort((JournalEntrySummary a, JournalEntrySummary b) {
        final int cmp = b.entryDate.compareTo(a.entryDate);
        return cmp != 0 ? cmp : b.createdAt.compareTo(a.createdAt);
      });

    return DashboardSummary(
      yearMonth: yearMonth,
      totalAssetsPaisa: totalAssets,
      totalLiabilitiesPaisa: totalLiabilities,
      netWorthPaisa: totalAssets - totalLiabilities,
      prevMonthNetWorthPaisa: prevAssets - prevLiabilities,
      monthIncomePaisa: monthIncome,
      monthExpensePaisa: monthExpense,
      monthSurplusPaisa: monthIncome - monthExpense,
      accounts: bsAccounts,
      spendingByCategory: spendingByCat,
      recentEntries: recent.take(10).toList(),
    );
  }

  // ---- TransactionsRepository ----

  @override
  Future<FamilyLedgerMetadata> fetchLedgerMetadata(String familyId) async {
    final DateTime farFuture = DateTime(2100, 1, 1);
    final List<FamilyAccount> all = _accounts
        .map((_DemoAccountRecord a) => _toFamilyAccount(a, farFuture))
        .toList();
    DateTime? maxLocked;
    if (_lockedYearMonths.isNotEmpty) {
      final List<String> sorted = _lockedYearMonths.toList()..sort();
      maxLocked = _monthEnd(sorted.last);
    }
    return FamilyLedgerMetadata(
      accounts: all,
      members: List<FamilyMember>.from(_members),
      maxLockedMonthEnd: maxLocked,
    );
  }

  @override
  Future<List<JournalEntrySummary>> listTransactions(
    String familyId,
    TransactionFilter filter,
  ) async {
    final DateTime start = _monthStart(filter.yearMonth);
    final DateTime end = _monthEnd(filter.yearMonth);
    final String q = filter.searchQuery.trim().toLowerCase();
    final String? filterAccountId =
        (filter.accountId != null && filter.accountId!.isNotEmpty)
            ? filter.accountId
            : null;
    final _DemoAccountRecord? filterAccount = filterAccountId != null
        ? _accounts.cast<_DemoAccountRecord?>().firstWhere(
              (_DemoAccountRecord? a) => a?.id == filterAccountId,
              orElse: () => null,
            )
        : null;
    final bool isFilterLiability =
        filterAccount?.accountType == AccountType.liability;

    final List<JournalEntrySummary> list = <JournalEntrySummary>[];
    for (final _DemoEntry e in _entries) {
      if (e.status != EntryStatus.posted) continue;
      if (e.entryDate.isBefore(start) || e.entryDate.isAfter(end)) continue;
      if (filter.txKind != null && e.txKind != filter.txKind) continue;
      if (filter.memberId != null && e.attributedMemberId != filter.memberId) {
        continue;
      }

      int? accountDeltaPaisa;
      if (filterAccountId != null) {
        final List<_DemoLine> matching = e.lines
            .where((_DemoLine l) => l.accountId == filterAccountId)
            .toList();
        if (matching.isEmpty) {
          continue;
        }
        accountDeltaPaisa = matching.fold<int>(
          0,
          (int sum, _DemoLine l) =>
              sum +
              (isFilterLiability
                  ? (l.creditPaisa - l.debitPaisa)
                  : (l.debitPaisa - l.creditPaisa)),
        );
      }

      final JournalEntrySummary summary = _toSummary(
        e,
        accountDeltaPaisa: accountDeltaPaisa,
      );
      if (q.isNotEmpty) {
        final bool matches = summary.description.toLowerCase().contains(q) ||
            summary.primaryAccountName.toLowerCase().contains(q) ||
            summary.secondaryAccountName.toLowerCase().contains(q) ||
            summary.attributedMemberName.toLowerCase().contains(q) ||
            summary.feeAccountName.toLowerCase().contains(q) ||
            summary.fundingSplits.any(
              (FundingSplitDetail s) =>
                  s.accountName.toLowerCase().contains(q),
            );
        if (!matches) {
          continue;
        }
      }
      list.add(summary);
    }

    list.sort((JournalEntrySummary a, JournalEntrySummary b) {
      final int cmp = b.entryDate.compareTo(a.entryDate);
      return cmp != 0 ? cmp : b.createdAt.compareTo(a.createdAt);
    });
    return list;
  }

  /// Computes a bank-style account statement matching SQL `get_account_statement`.
  AccountStatementData getAccountStatement({
    required String accountId,
    required DateTime startDate,
    required DateTime endDate,
  }) {
    final _DemoAccountRecord acc = _accById(accountId);
    final bool isLiability = acc.accountType == AccountType.liability;
    final DateTime normStart = DateTime(
      startDate.year,
      startDate.month,
      startDate.day,
    );
    final DateTime normEnd = DateTime(endDate.year, endDate.month, endDate.day);

    int lineDelta(_DemoLine l) =>
        isLiability ? (l.creditPaisa - l.debitPaisa) : (l.debitPaisa - l.creditPaisa);

    int openingPaisa = 0;
    final List<_DemoEntry> inRange = <_DemoEntry>[];
    for (final _DemoEntry e in _entries) {
      if (e.status != EntryStatus.posted) continue;
      final List<_DemoLine> matching = e.lines
          .where((_DemoLine l) => l.accountId == accountId)
          .toList();
      if (matching.isEmpty) continue;

      final DateTime d = DateTime(
        e.entryDate.year,
        e.entryDate.month,
        e.entryDate.day,
      );
      if (d.isBefore(normStart)) {
        openingPaisa += matching.fold<int>(0, (int s, _DemoLine l) => s + lineDelta(l));
      } else if (!d.isAfter(normEnd)) {
        inRange.add(e);
      }
    }

    inRange.sort((_DemoEntry a, _DemoEntry b) {
      final int cmpDate = a.entryDate.compareTo(b.entryDate);
      if (cmpDate != 0) return cmpDate;
      final int cmpCreated = a.createdAt.compareTo(b.createdAt);
      if (cmpCreated != 0) return cmpCreated;
      return a.id.compareTo(b.id);
    });

    int running = openingPaisa;
    int totalIn = 0;
    int totalOut = 0;
    final List<AccountStatementEntry> built = <AccountStatementEntry>[];

    for (final _DemoEntry e in inRange) {
      final int delta = e.lines
          .where((_DemoLine l) => l.accountId == accountId)
          .fold<int>(0, (int s, _DemoLine l) => s + lineDelta(l));
      running += delta;
      if (delta > 0) {
        totalIn += delta;
      } else if (delta < 0) {
        totalOut += -delta;
      }

      // Resolve counterparty name using the exact priority of get_account_statement.
      final List<_DemoLine> otherLines = e.lines
          .where((_DemoLine l) => l.accountId != accountId)
          .toList()
        ..sort((_DemoLine a, _DemoLine b) {
          int rank(_DemoLine l) {
            final AccountType t = _accById(l.accountId).accountType;
            if (e.txKind == TxKind.expense && t == AccountType.expense) return 0;
            if (e.txKind == TxKind.income && t == AccountType.income) return 0;
            if (e.txKind == TxKind.transfer && t != AccountType.expense) return 0;
            if (t != AccountType.equity && t != AccountType.expense) return 1;
            if (t == AccountType.expense) return 2;
            return 3;
          }

          final int r = rank(a).compareTo(rank(b));
          if (r != 0) return r;
          final int aMax = a.debitPaisa > a.creditPaisa ? a.debitPaisa : a.creditPaisa;
          final int bMax = b.debitPaisa > b.creditPaisa ? b.debitPaisa : b.creditPaisa;
          final int m = bMax.compareTo(aMax);
          if (m != 0) return m;
          return _accById(a.accountId).name.compareTo(_accById(b.accountId).name);
        });
      final String counterparty = otherLines.isNotEmpty
          ? _accById(otherLines.first.accountId).name
          : acc.name;

      final int feePaisa = e.txKind == TxKind.transfer
          ? e.lines
              .where(
                (_DemoLine l) =>
                    l.debitPaisa > 0 &&
                    _accById(l.accountId).accountType == AccountType.expense,
              )
              .fold<int>(0, (int s, _DemoLine l) => s + l.debitPaisa)
          : 0;
      final Set<String> creditFundingAccounts = e.lines
          .where((_DemoLine l) {
            final AccountType t = _accById(l.accountId).accountType;
            return l.creditPaisa > 0 &&
                (t == AccountType.asset || t == AccountType.liability);
          })
          .map((_DemoLine l) => l.accountId)
          .toSet();

      built.add(
        AccountStatementEntry(
          id: e.id,
          entryDate: e.entryDate,
          createdAt: e.createdAt,
          txKind: e.txKind,
          counterpartyName: counterparty,
          description: e.description,
          attributedMemberId: e.attributedMemberId,
          memberName: _memberById(e.attributedMemberId)?.displayName ?? '',
          deltaPaisa: delta,
          runningBalancePaisa: running,
          feePaisa: feePaisa,
          isSplit: creditFundingAccounts.length > 1,
        ),
      );
    }

    final DateTime farFuture = DateTime(2100, 1, 1);
    return AccountStatementData(
      account: StatementAccountSummary(
        id: acc.id,
        name: acc.name,
        accountType: acc.accountType,
        subtype: acc.subtype,
        balancePaisa: _accountBalanceAsOf(acc.id, farFuture),
        isArchived: acc.isArchived,
      ),
      startDate: normStart,
      endDate: normEnd,
      openingBalancePaisa: openingPaisa,
      totalInPaisa: totalIn,
      totalOutPaisa: totalOut,
      closingBalancePaisa: running,
      entries: built.reversed.toList(growable: false),
    );
  }

  /// Computes frequent categories ranked by `COUNT DESC, lastDate DESC, lastCreatedAt DESC`.
  List<CategoryUsageStat> getFrequentCategories({
    required TxKind txKind,
    int limit = 12,
  }) {
    final AccountType targetType =
        txKind == TxKind.income ? AccountType.income : AccountType.expense;
    final Map<String, ({int count, DateTime lastDate, DateTime lastCreated})>
        stats = <String, ({int count, DateTime lastDate, DateTime lastCreated})>{};

    for (final _DemoEntry e in _entries) {
      if (e.status != EntryStatus.posted || e.txKind != txKind) continue;
      for (final _DemoLine l in e.lines) {
        final _DemoAccountRecord acc = _accById(l.accountId);
        if (acc.accountType != targetType || acc.isArchived || acc.isSystem) {
          continue;
        }
        final bool relevant = (targetType == AccountType.expense && l.debitPaisa > 0) ||
            (targetType == AccountType.income && l.creditPaisa > 0);
        if (!relevant) continue;

        final prev = stats[acc.id];
        if (prev == null) {
          stats[acc.id] = (
            count: 1,
            lastDate: e.entryDate,
            lastCreated: e.createdAt,
          );
        } else {
          final DateTime maxDate =
              e.entryDate.isAfter(prev.lastDate) ? e.entryDate : prev.lastDate;
          final DateTime maxCreated = e.createdAt.isAfter(prev.lastCreated)
              ? e.createdAt
              : prev.lastCreated;
          stats[acc.id] = (
            count: prev.count + 1,
            lastDate: maxDate,
            lastCreated: maxCreated,
          );
        }
      }
    }

    final List<MapEntry<String, ({int count, DateTime lastDate, DateTime lastCreated})>>
        sorted = stats.entries.toList()
          ..sort((a, b) {
            final int c = b.value.count.compareTo(a.value.count);
            if (c != 0) return c;
            final int d = b.value.lastDate.compareTo(a.value.lastDate);
            if (d != 0) return d;
            return b.value.lastCreated.compareTo(a.value.lastCreated);
          });

    return sorted
        .take(limit)
        .map(
          (e) => CategoryUsageStat(
            accountId: e.key,
            usageCount: e.value.count,
          ),
        )
        .toList(growable: false);
  }

  @override
  Future<String> postTransaction(PostTransactionRequest request) async {
    for (final _DemoEntry existing in _entries) {
      if (existing.clientTxId == request.clientTxId) {
        return existing.id;
      }
    }
    final List<FundingSplitInput>? splits = request.fundingSplits;
    final bool hasSplits = splits != null && splits.isNotEmpty;
    final _DemoAccountRecord fromAcc =
        _accById(hasSplits ? splits.first.accountId : request.fromAccountId);
    final _DemoAccountRecord toAcc = _accById(request.toAccountId);
    TransferSubtype? tSub;
    final List<_DemoLine> lines = <_DemoLine>[];

    void addCreditLines(int defaultTotalPaisa) {
      if (hasSplits) {
        for (final FundingSplitInput s in splits) {
          lines.add(_DemoLine(accountId: s.accountId, creditPaisa: s.amountPaisa));
        }
      } else {
        lines.add(
          _DemoLine(
            accountId: request.fromAccountId,
            creditPaisa: defaultTotalPaisa,
          ),
        );
      }
    }

    switch (request.txKind) {
      case TxKind.income:
      case TxKind.loanBorrow:
        lines.add(_DemoLine(accountId: toAcc.id, debitPaisa: request.amountPaisa));
        lines.add(_DemoLine(accountId: fromAcc.id, creditPaisa: request.amountPaisa));
      case TxKind.expense:
        lines.add(_DemoLine(accountId: toAcc.id, debitPaisa: request.amountPaisa));
        addCreditLines(request.amountPaisa);
      case TxKind.transfer:
        if (toAcc.subtype == AccountSubtype.creditCard) {
          tSub = TransferSubtype.creditCardPayment;
        } else if (toAcc.subtype == AccountSubtype.savings ||
            fromAcc.subtype == AccountSubtype.savings) {
          tSub = TransferSubtype.savingsContribution;
        } else if (toAcc.subtype == AccountSubtype.fixedAsset ||
            fromAcc.subtype == AccountSubtype.fixedAsset) {
          tSub = TransferSubtype.assetPurchase;
        } else if (hasSplits) {
          final bool anyDiffOwner = splits.any(
            (FundingSplitInput s) =>
                _accById(s.accountId).ownerMemberId != toAcc.ownerMemberId,
          );
          tSub = anyDiffOwner
              ? TransferSubtype.memberTransfer
              : TransferSubtype.selfTransfer;
        } else if (fromAcc.ownerMemberId == toAcc.ownerMemberId) {
          tSub = TransferSubtype.selfTransfer;
        } else {
          tSub = TransferSubtype.memberTransfer;
        }
        lines.add(_DemoLine(accountId: toAcc.id, debitPaisa: request.amountPaisa));
        if (request.feePaisa > 0 && request.feeExpenseAccountId != null) {
          lines.add(
            _DemoLine(
              accountId: request.feeExpenseAccountId!,
              debitPaisa: request.feePaisa,
            ),
          );
        }
        addCreditLines(request.amountPaisa + request.feePaisa);
      case TxKind.loanRepayment:
        lines.add(_DemoLine(accountId: toAcc.id, debitPaisa: request.amountPaisa));
        if (request.interestPaisa > 0 && request.interestExpenseAccountId != null) {
          lines.add(_DemoLine(
            accountId: request.interestExpenseAccountId!,
            debitPaisa: request.interestPaisa,
          ));
        }
        addCreditLines(request.amountPaisa + request.interestPaisa);
      case TxKind.openingBalance:
      case TxKind.revaluation:
        throw StateError('USE_DEDICATED_RPC');
    }

    final String id = _uuid.v4();
    _entries.add(
      _DemoEntry(
        id: id,
        clientTxId: request.clientTxId,
        entryDate: DateTime(
          request.entryDate.year,
          request.entryDate.month,
          request.entryDate.day,
        ),
        txKind: request.txKind,
        transferSubtype: tSub,
        description: request.description,
        createdByMemberId: 'member-head',
        attributedMemberId: request.attributedMemberId ?? 'member-head',
        createdAt: DateTime.now().toUtc(),
        lines: lines,
      ),
    );
    return id;
  }

  @override
  Future<String> voidOrReplaceTransaction({
    required String entryId,
    String? newClientTxId,
    PostTransactionRequest? replacement,
  }) async {
    final _DemoEntry target =
        _entries.firstWhere((_DemoEntry e) => e.id == entryId);
    target.status = EntryStatus.voided;
    if (replacement == null) {
      return entryId;
    }
    final String newId = await postTransaction(
      PostTransactionRequest(
        familyId: replacement.familyId,
        clientTxId: newClientTxId ?? replacement.clientTxId,
        entryDate: replacement.entryDate,
        txKind: replacement.txKind,
        amountPaisa: replacement.amountPaisa,
        fromAccountId: replacement.fromAccountId,
        toAccountId: replacement.toAccountId,
        description: replacement.description,
        interestPaisa: replacement.interestPaisa,
        interestExpenseAccountId: replacement.interestExpenseAccountId,
        attributedMemberId:
            replacement.attributedMemberId ?? target.attributedMemberId,
        fundingSplits: replacement.fundingSplits,
        feePaisa: replacement.feePaisa,
        feeExpenseAccountId: replacement.feeExpenseAccountId,
      ),
    );
    final _DemoEntry created =
        _entries.firstWhere((_DemoEntry e) => e.id == newId);
    created.createdAt = target.createdAt;
    return newId;
  }

  // ---- AssetsAndSettingsRepository ----

  @override
  Future<String> createAccount({
    required String familyId,
    required String name,
    required AccountType accountType,
    required AccountSubtype subtype,
    String? ownerMemberId,
    int openingBalancePaisa = 0,
    DateTime? openingDate,
    String? clientTxId,
    String? categoryGroup,
    String? cardColor,
  }) async {
    final String id = _uuid.v4();
    final String? trimmedGroup = categoryGroup?.trim();
    final String? trimmedColor = cardColor?.trim();
    _accounts.add(
      _DemoAccountRecord(
        id: id,
        name: name.trim(),
        accountType: accountType,
        subtype: subtype,
        categoryGroup: (trimmedGroup == null || trimmedGroup.isEmpty)
            ? null
            : trimmedGroup,
        ownerMemberId: ownerMemberId,
        sortOrder: _accounts.length + 1,
        cardColor: (trimmedColor == null || trimmedColor.isEmpty)
            ? null
            : trimmedColor.toUpperCase(),
      ),
    );
    if (openingBalancePaisa > 0) {
      final DateTime dt = openingDate ?? DateTime.now();
      if (accountType == AccountType.asset) {
        _addBalanced(
          date: dt,
          kind: TxKind.openingBalance,
          desc: 'প্রারম্ভিক ব্যালেন্স — $name',
          by: 'member-head',
          dr: id,
          cr: 'acc-open-eq',
          paisa: openingBalancePaisa,
        );
      } else if (accountType == AccountType.liability) {
        _addBalanced(
          date: dt,
          kind: TxKind.openingBalance,
          desc: 'প্রারম্ভিক দায় — $name',
          by: 'member-head',
          dr: 'acc-open-eq',
          cr: id,
          paisa: openingBalancePaisa,
        );
      }
    }
    return id;
  }

  @override
  Future<void> updateAccount({
    required String accountId,
    required String name,
    required bool isArchived,
    String? categoryGroup,
    String? cardColor,
    String? ownerMemberId,
    bool updateOwner = false,
  }) async {
    final _DemoAccountRecord acc = _accById(accountId);
    acc.name = name.trim();
    acc.isArchived = isArchived;
    if (categoryGroup != null) {
      final String trimmedGroup = categoryGroup.trim();
      acc.categoryGroup = trimmedGroup.isEmpty ? null : trimmedGroup;
    }
    if (cardColor != null) {
      final String trimmedColor = cardColor.trim();
      acc.cardColor =
          trimmedColor.isEmpty ? null : trimmedColor.toUpperCase();
    }
  }

  @override
  Future<String> revalueAsset({
    required String accountId,
    required String clientTxId,
    required DateTime entryDate,
    required int newValuePaisa,
    String description = '',
  }) async {
    final int current = _accountBalanceAsOf(accountId, entryDate);
    final int delta = newValuePaisa - current;
    if (delta == 0) {
      throw StateError('NO_VALUE_CHANGE');
    }
    _addBalanced(
      date: entryDate,
      kind: TxKind.revaluation,
      desc: description.isEmpty ? 'সম্পদের বাজারমূল্য আপডেট' : description,
      by: 'member-head',
      dr: delta > 0 ? accountId : 'acc-reval-eq',
      cr: delta > 0 ? 'acc-reval-eq' : accountId,
      paisa: delta.abs(),
    );
    return _entries.last.id;
  }

  @override
  Future<FamilyInvitePayload> createFamilyInvite(String familyId) async {
    final Random rng = Random.secure();
    final String token = List<String>.generate(
      64,
      (_) => rng.nextInt(16).toRadixString(16),
    ).join();
    final String inviteId = _uuid.v4();
    final DateTime expiresAt = DateTime.now().toUtc().add(const Duration(minutes: 15));
    _activeInvites[inviteId] = expiresAt;
    return FamilyInvitePayload(
      inviteId: inviteId,
      token: token,
      expiresAt: expiresAt,
    );
  }

  @override
  Future<void> revokeFamilyInvite(String inviteId) async {
    _activeInvites.remove(inviteId);
  }

  @override
  Future<void> removeFamilyMember(String memberId) async {
    final int idx = _members.indexWhere((FamilyMember m) => m.id == memberId);
    if (idx != -1 && _members[idx].role != MemberRole.head) {
      final FamilyMember old = _members[idx];
      _members[idx] = FamilyMember(
        id: old.id,
        familyId: old.familyId,
        userId: old.userId,
        displayName: old.displayName,
        role: old.role,
        isActive: false,
        joinedAt: old.joinedAt,
      );
    }
  }

  @override
  Future<void> updateFamilySettings({
    required String familyId,
    required String name,
    required String currencyCode,
    required String currencySymbol,
  }) async {
    _family = Family(
      id: _family.id,
      name: name.trim(),
      currencyCode: currencyCode.trim(),
      currencySymbol: currencySymbol.trim(),
      createdBy: _family.createdBy,
      createdAt: _family.createdAt,
    );
  }

  @override
  Future<FamilyLockSummary> fetchLockedMonths(String familyId) async {
    final List<String> sorted = _lockedYearMonths.toList()..sort();
    return FamilyLockSummary(lockedYearMonths: sorted);
  }

  @override
  Future<void> toggleMonthLock({
    required String familyId,
    required String yearMonth,
    required bool lock,
  }) async {
    if (lock) {
      _lockedYearMonths.add(yearMonth);
    } else {
      _lockedYearMonths.remove(yearMonth);
    }
  }

  @override
  Future<void> deleteAccount(String accountId) async {
    final _DemoAccountRecord acc = _accById(accountId);
    if (acc.isSystem) {
      throw StateError('CANNOT_DELETE_SYSTEM_ACCOUNT');
    }
    _entries.removeWhere((_DemoEntry e) =>
        e.lines.any((_DemoLine l) => l.accountId == accountId));
    _accounts.removeWhere((_DemoAccountRecord a) => a.id == accountId);
    _demoBudgets.remove(accountId);
  }

  @override
  Future<void> resetAllFinancialData(String familyId) async {
    _entries.clear();
    _accounts.removeWhere((_DemoAccountRecord a) =>
        !a.isSystem &&
        (a.accountType == AccountType.asset ||
            a.accountType == AccountType.liability));
    _lockedYearMonths.clear();
    _demoBudgets.clear();
  }

  // ---- ReportsRepository ----

  @override
  Future<MonthlyReportData> fetchMonthlyReport({
    required String familyId,
    required String yearMonth,
  }) async =>
      _buildReport(ReportRange.month(yearMonth));

  @override
  Future<MonthlyReportData> fetchPeriodReport({
    required String familyId,
    required ReportRange range,
  }) async =>
      _buildReport(range);

  String _trendKey(ReportRange r) => switch (r.period) {
        ReportPeriod.month => r.yearMonth,
        ReportPeriod.year => '${r.start.year}',
        _ => r.startIso,
      };

  MonthlyReportData _buildReport(ReportRange range) {
    final bool isMonth = range.period == ReportPeriod.month;
    final String yearMonth = range.yearMonth;
    final DateTime start = range.start;
    final DateTime end = range.end;
    final DateTime prevEnd = start.subtract(const Duration(days: 1));

    int endAssets = 0;
    int endLiabilities = 0;
    int endEquity = 0;
    int prevAssets = 0;
    int prevLiabilities = 0;
    final List<FamilyAccount> bsAccounts = <FamilyAccount>[];

    for (final _DemoAccountRecord a in _accounts) {
      final int bal = _accountBalanceAsOf(a.id, end);
      final int pBal = _accountBalanceAsOf(a.id, prevEnd);
      switch (a.accountType) {
        case AccountType.asset:
          endAssets += bal;
          prevAssets += pBal;
          if (!a.isArchived || bal != 0) {
            bsAccounts.add(_toFamilyAccount(a, end));
          }
        case AccountType.liability:
          endLiabilities += bal;
          prevLiabilities += pBal;
          if (!a.isArchived || bal != 0) {
            bsAccounts.add(_toFamilyAccount(a, end));
          }
        case AccountType.equity:
          endEquity += bal;
        case AccountType.income:
          endEquity += bal;
        case AccountType.expense:
          endEquity -= bal;
      }
    }

    int monthIncome = 0;
    int monthExpense = 0;
    final Map<String, int> incMap = <String, int>{};
    final Map<String, int> expMap = <String, int>{};
    final Map<String, int> memInc = <String, int>{};
    final Map<String, int> memExp = <String, int>{};
    final Map<String, int> memSent = <String, int>{};
    final Map<String, int> memRecv = <String, int>{};

    for (final _DemoEntry e in _entries) {
      if (e.status != EntryStatus.posted) continue;
      if (e.entryDate.isBefore(start) || e.entryDate.isAfter(end)) continue;
      for (final _DemoLine l in e.lines) {
        final _DemoAccountRecord acc = _accById(l.accountId);
        if (acc.accountType == AccountType.income) {
          final int net = l.creditPaisa - l.debitPaisa;
          monthIncome += net;
          incMap[acc.id] = (incMap[acc.id] ?? 0) + net;
          memInc[e.attributedMemberId] =
              (memInc[e.attributedMemberId] ?? 0) + net;
        } else if (acc.accountType == AccountType.expense) {
          final int net = l.debitPaisa - l.creditPaisa;
          monthExpense += net;
          expMap[acc.id] = (expMap[acc.id] ?? 0) + net;
          memExp[e.attributedMemberId] =
              (memExp[e.attributedMemberId] ?? 0) + net;
        } else if (e.txKind == TxKind.transfer &&
            e.transferSubtype == TransferSubtype.memberTransfer &&
            acc.ownerMemberId != null) {
          if (l.creditPaisa > 0) {
            memSent[acc.ownerMemberId!] =
                (memSent[acc.ownerMemberId!] ?? 0) + l.creditPaisa;
          }
          if (l.debitPaisa > 0) {
            memRecv[acc.ownerMemberId!] =
                (memRecv[acc.ownerMemberId!] ?? 0) + l.debitPaisa;
          }
        }
      }
    }

    final List<CategoryAmount> incomeByCat = incMap.entries
        .where((MapEntry<String, int> e) => e.value > 0)
        .map((MapEntry<String, int> e) => CategoryAmount(
              accountId: e.key,
              name: _accById(e.key).name,
              amountPaisa: e.value,
            ))
        .toList()
      ..sort((CategoryAmount a, CategoryAmount b) =>
          b.amountPaisa.compareTo(a.amountPaisa));

    final List<CategoryAmount> spentExp = expMap.entries
        .where((MapEntry<String, int> e) => e.value > 0)
        .map((MapEntry<String, int> e) => CategoryAmount(
              accountId: e.key,
              name: _accById(e.key).name,
              amountPaisa: e.value,
            ))
        .toList()
      ..sort((CategoryAmount a, CategoryAmount b) =>
          b.amountPaisa.compareTo(a.amountPaisa));

    final List<UnspentCategory> unspentExp = _accounts
        .where((_DemoAccountRecord a) =>
            a.accountType == AccountType.expense &&
            !a.isArchived &&
            (expMap[a.id] ?? 0) == 0)
        .map((_DemoAccountRecord a) =>
            UnspentCategory(accountId: a.id, name: a.name))
        .toList();

    final List<MemberActivitySummary> memberSummary = _members
        .where((FamilyMember m) =>
            m.isActive ||
            (memInc[m.id] ?? 0) != 0 ||
            (memExp[m.id] ?? 0) != 0)
        .map((FamilyMember m) => MemberActivitySummary(
              memberId: m.id,
              displayName: m.displayName,
              isActive: m.isActive,
              incomePaisa: memInc[m.id] ?? 0,
              expensePaisa: memExp[m.id] ?? 0,
              internalTransferSentPaisa: memSent[m.id] ?? 0,
              internalTransferReceivedPaisa: memRecv[m.id] ?? 0,
            ))
        .toList();

    final List<MonthlyTrendPoint> trend = <MonthlyTrendPoint>[];
    for (int offset = 5; offset >= 0; offset--) {
      final ReportRange bucket = range.shift(-offset);
      final DateTime mStart = bucket.start;
      final DateTime mEnd = bucket.end;
      int mInc = 0;
      int mExp = 0;
      for (final _DemoEntry e in _entries) {
        if (e.status != EntryStatus.posted) continue;
        if (e.entryDate.isBefore(mStart) || e.entryDate.isAfter(mEnd)) continue;
        for (final _DemoLine l in e.lines) {
          final _DemoAccountRecord acc = _accById(l.accountId);
          if (acc.accountType == AccountType.income) {
            mInc += l.creditPaisa - l.debitPaisa;
          } else if (acc.accountType == AccountType.expense) {
            mExp += l.debitPaisa - l.creditPaisa;
          }
        }
      }
      int aSum = 0;
      int lSum = 0;
      for (final _DemoAccountRecord a in _accounts) {
        if (a.accountType == AccountType.asset) {
          aSum += _accountBalanceAsOf(a.id, mEnd);
        } else if (a.accountType == AccountType.liability) {
          lSum += _accountBalanceAsOf(a.id, mEnd);
        }
      }
      trend.add(
        MonthlyTrendPoint(
          yearMonth: _trendKey(bucket),
          incomePaisa: mInc,
          expensePaisa: mExp,
          netWorthPaisa: aSum - lSum,
        ),
      );
    }

    return MonthlyReportData(
      yearMonth: yearMonth,
      isLocked: isMonth && _lockedYearMonths.contains(yearMonth),
      monthIncomePaisa: monthIncome,
      monthExpensePaisa: monthExpense,
      monthSurplusPaisa: monthIncome - monthExpense,
      prevNetWorthPaisa: prevAssets - prevLiabilities,
      endTotalAssetsPaisa: endAssets,
      endTotalLiabilitiesPaisa: endLiabilities,
      endTotalEquityPaisa: endEquity,
      endNetWorthPaisa: endAssets - endLiabilities,
      isBalanced: endAssets == (endLiabilities + endEquity),
      incomeByCategory: incomeByCat,
      spentExpenseCategories: spentExp,
      unspentExpenseCategories: unspentExp,
      memberSummary: memberSummary,
      balanceSheetAccounts: bsAccounts,
      sixMonthTrend: trend,
      period: range.period.code,
      periodStart: isMonth ? null : range.startIso,
      periodEnd: isMonth ? null : range.endIso,
    );
  }

  // ---- PlanningRepository (Demo Data) ----

  final Map<String, int> _demoBudgets = <String, int>{
    'exp-grocery': 2000000, // ৳20,000
    'exp-rent': 1700000, // ৳17,000
    'exp-edu': 800000, // ৳8,000
    'exp-med': 500000, // ৳5,000 (over budget -> red!)
    'exp-transport': 500000, // ৳5,000 (near limit -> amber!)
  };

  @override
  Future<MonthlyBudgetsOverview> fetchMonthlyBudgets(
    String familyId,
    String yearMonth,
  ) async {
    final DateTime start = _monthStart(yearMonth);
    final DateTime end = _monthEnd(yearMonth);
    final Map<String, int> spent = <String, int>{};
    for (final _DemoEntry e in _entries) {
      if (e.status != EntryStatus.posted) continue;
      if (e.entryDate.isBefore(start) || e.entryDate.isAfter(end)) continue;
      for (final _DemoLine l in e.lines) {
        final _DemoAccountRecord acc = _accById(l.accountId);
        if (acc.accountType == AccountType.expense) {
          spent[acc.id] = (spent[acc.id] ?? 0) + (l.debitPaisa - l.creditPaisa);
        }
      }
    }
    final List<MonthlyBudgetCategory> cats = _accounts
        .where((_DemoAccountRecord a) =>
            a.accountType == AccountType.expense && !a.isArchived)
        .map((_DemoAccountRecord a) => MonthlyBudgetCategory(
              accountId: a.id,
              name: a.name,
              budgetPaisa: _demoBudgets[a.id] ?? 0,
              spentPaisa: spent[a.id] ?? 0,
            ))
        .toList()
      ..sort((MonthlyBudgetCategory a, MonthlyBudgetCategory b) {
        final int c = b.budgetPaisa.compareTo(a.budgetPaisa);
        return c != 0 ? c : b.spentPaisa.compareTo(a.spentPaisa);
      });
    final int totalBudget =
        cats.fold<int>(0, (int s, MonthlyBudgetCategory c) => s + c.budgetPaisa);
    final int totalSpent =
        cats.fold<int>(0, (int s, MonthlyBudgetCategory c) => s + c.spentPaisa);
    return MonthlyBudgetsOverview(
      yearMonth: yearMonth,
      totalBudgetPaisa: totalBudget,
      totalSpentPaisa: totalSpent,
      categories: cats,
    );
  }

  @override
  Future<String?> upsertMonthlyBudget({
    required String familyId,
    required String yearMonth,
    required String accountId,
    required int budgetPaisa,
  }) async {
    if (budgetPaisa <= 0) {
      _demoBudgets.remove(accountId);
      return null;
    }
    _demoBudgets[accountId] = budgetPaisa;
    return 'budget-$accountId';
  }

  @override
  Future<int> copyPreviousMonthBudgets({
    required String familyId,
    required String targetYearMonth,
  }) async =>
      _demoBudgets.length;

  @override
  Future<List<FamilyProject>> fetchProjectsOverview(String familyId) async {
    return <FamilyProject>[
      FamilyProject(
        id: 'proj-coxsbazar',
        name: 'কক্সবাজার ফ্যামিলি ট্যুর',
        description: 'ডিসেম্বরের ৩ দিনের পারিবারিক ভ্রমণ পরিকল্পনা',
        budgetPaisa: 5000000, // ৳50,000
        spentPaisa: 2850000, // ৳28,500
        targetDate: DateTime(2026, 12, 25),
        status: 'ACTIVE',
        createdAt: DateTime.utc(2026, 12, 1),
        tasks: const <ProjectTaskItem>[
          ProjectTaskItem(
            id: 'task-hotel',
            name: 'রিসোর্ট ও হোটেল বুকিং',
            budgetPaisa: 1800000,
            spentPaisa: 1650000,
            isCompleted: true,
            sortOrder: 1,
          ),
          ProjectTaskItem(
            id: 'task-transport',
            name: 'বিমান / বাস টিকেট',
            budgetPaisa: 1400000,
            spentPaisa: 1200000,
            isCompleted: true,
            sortOrder: 2,
          ),
          ProjectTaskItem(
            id: 'task-food',
            name: 'খাবার ও ঘোরাঘুরি',
            budgetPaisa: 1800000,
            spentPaisa: 0,
            isCompleted: false,
            sortOrder: 3,
          ),
        ],
      ),
      FamilyProject(
        id: 'proj-home',
        name: 'বাসা রঙ ও মেরামত',
        description: 'ড্রয়িং রুম ও বারান্দা রঙের কাজ',
        budgetPaisa: 2500000,
        spentPaisa: 2200000,
        targetDate: DateTime(2026, 11, 20),
        status: 'COMPLETED',
        createdAt: DateTime.utc(2026, 11, 1),
        tasks: const <ProjectTaskItem>[],
      ),
    ];
  }

  @override
  Future<String> createProject({
    required String familyId,
    required String name,
    String description = '',
    int budgetPaisa = 0,
    DateTime? targetDate,
  }) async =>
      _uuid.v4();

  @override
  Future<void> updateProject({
    required String projectId,
    required String name,
    String description = '',
    int budgetPaisa = 0,
    DateTime? targetDate,
    required String status,
  }) async {}

  @override
  Future<String> createProjectTask({
    required String projectId,
    required String name,
    int budgetPaisa = 0,
  }) async =>
      _uuid.v4();

  @override
  Future<void> updateProjectTask({
    required String taskId,
    required String name,
    int budgetPaisa = 0,
    required bool isCompleted,
  }) async {}

  @override
  Future<void> tagEntryProject({
    required String entryId,
    String? projectId,
    String? projectTaskId,
  }) async {}

  @override
  Future<List<FamilyShoppingList>> fetchShoppingLists(String familyId) async {
    return <FamilyShoppingList>[
      FamilyShoppingList(
        id: 'shop-friday',
        title: 'শুক্রবারের কাঁচাবাজার',
        shoppingDate: DateTime(2026, 12, 5),
        status: 'OPEN',
        projectId: null,
        projectTaskId: null,
        postedJournalEntryId: null,
        createdByName: 'তানজিলা',
        totalEstimatedPaisa: 245000,
        totalActualPaisa: 186000,
        boughtCount: 3,
        totalItems: 4,
        items: const <ShoppingListItem>[
          ShoppingListItem(
            id: 'si-1',
            itemName: 'ইলিশ',
            quantityLabel: '১ কেজি',
            expenseAccountId: 'exp-grocery',
            expenseAccountName: 'বাজার ও খাবার',
            estimatedPaisa: 140000,
            actualPaisa: 135000,
            isBought: true,
            sortOrder: 1,
          ),
          ShoppingListItem(
            id: 'si-2',
            itemName: 'পালং শাক',
            quantityLabel: '২ আঁটি',
            expenseAccountId: 'exp-grocery',
            expenseAccountName: 'বাজার ও খাবার',
            estimatedPaisa: 6000,
            actualPaisa: 6000,
            isBought: true,
            sortOrder: 2,
          ),
          ShoppingListItem(
            id: 'si-3',
            itemName: 'নাপা এক্সট্রা ও অ্যান্টাসিড',
            quantityLabel: '২ পাতা',
            expenseAccountId: 'exp-med',
            expenseAccountName: 'চিকিৎসা ও ওষুধ',
            estimatedPaisa: 45000,
            actualPaisa: 45000,
            isBought: true,
            sortOrder: 3,
          ),
          ShoppingListItem(
            id: 'si-4',
            itemName: 'সয়াবিন তেল',
            quantityLabel: '৫ লিটার',
            expenseAccountId: 'exp-grocery',
            expenseAccountName: 'বাজার ও খাবার',
            estimatedPaisa: 85000,
            actualPaisa: 0,
            isBought: false,
            sortOrder: 4,
          ),
        ],
      ),
    ];
  }

  @override
  Future<String> createShoppingList({
    required String familyId,
    required String title,
    required DateTime shoppingDate,
    String? projectId,
    String? projectTaskId,
  }) async =>
      _uuid.v4();

  @override
  Future<String> upsertShoppingItem({
    required String shoppingListId,
    String? itemId,
    required String itemName,
    String quantityLabel = '',
    required String expenseAccountId,
    int estimatedPaisa = 0,
    int actualPaisa = 0,
    bool isBought = false,
  }) async =>
      itemId ?? _uuid.v4();

  @override
  Future<void> deleteShoppingItem(String itemId) async {}

  @override
  Future<void> deleteShoppingList(String shoppingListId) async {}

  @override
  Future<String> postShoppingListToLedger({
    required String shoppingListId,
    required String clientTxId,
    required String fromAccountId,
    required DateTime entryDate,
    String? attributedMemberId,
    List<FundingSplitInput>? fundingSplits,
  }) async =>
      _uuid.v4();
}
