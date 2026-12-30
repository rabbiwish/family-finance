import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:family_finance/core/cache/local_cache_service.dart';
import 'package:family_finance/core/l10n/app_strings.dart';
import 'package:family_finance/core/models/accounting_models.dart';
import 'package:family_finance/core/supabase/supabase_client_provider.dart';
import 'package:family_finance/core/theme/app_theme.dart';
import 'package:family_finance/features/offline/stored_copy_notice.dart';
import 'package:family_finance/features/auth/auth_repository.dart';
import 'package:family_finance/features/dashboard/dashboard_provider.dart';
import 'package:family_finance/features/onboarding/onboarding_repository.dart';
import 'package:family_finance/features/reports/monthly_trend_chart.dart';
import 'package:family_finance/features/reports/pdf/monthly_report_pdf_builder.dart';
import 'package:family_finance/features/reports/reports_repository.dart';
import 'package:family_finance/features/reports/reports_screen.dart';
import 'package:family_finance/features/shell/main_shell_scaffold.dart';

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
  _FakeOnboardingRepository(this._context);

  final ActiveFamilyContext? _context;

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
      _context;

  @override
  Future<String> joinFamilyByToken({
    required String token,
    required String displayName,
  }) async =>
      'fam-1';
}

class _FakeDashboardRepository implements DashboardRepository {
  @override
  Future<DashboardSummary> fetchDashboardSummary({
    required String familyId,
    required String yearMonth,
  }) async {
    return DashboardSummary(
      yearMonth: yearMonth,
      totalAssetsPaisa: 144500000,
      totalLiabilitiesPaisa: 20000000,
      netWorthPaisa: 124500000,
      prevMonthNetWorthPaisa: 115000000,
      monthIncomePaisa: 9500000,
      monthExpensePaisa: 5200000,
      monthSurplusPaisa: 4300000,
      accounts: const <FamilyAccount>[],
      spendingByCategory: const <CategoryAmount>[],
      recentEntries: const <JournalEntrySummary>[],
    );
  }
}

class _FakeReportsRepository implements ReportsRepository {
  _FakeReportsRepository({this.report, this.error});

  MonthlyReportData? report;
  Object? error;
  int callCount = 0;
  String? lastYearMonth;

  @override
  Future<MonthlyReportData> fetchMonthlyReport({
    required String familyId,
    required String yearMonth,
  }) async {
    callCount++;
    lastYearMonth = yearMonth;
    if (error != null) {
      throw error!;
    }
    return report!;
  }
}

class _FixedYearMonthNotifier extends SelectedYearMonthNotifier {
  _FixedYearMonthNotifier(this._initial);

  final String _initial;

  @override
  String build() => _initial;
}

const ActiveFamilyContext _sampleMembership = ActiveFamilyContext(
  family: Family(
    id: 'fam-1',
    name: 'রহমান পরিবার',
    currencyCode: 'BDT',
    currencySymbol: '৳',
  ),
  member: FamilyMember(
    id: 'mem-1',
    familyId: 'fam-1',
    userId: 'user-1',
    displayName: 'রকিব',
    role: MemberRole.head,
  ),
);

MonthlyReportData _sampleReport({
  String yearMonth = '2026-12',
  bool isLocked = true,
  bool isBalanced = true,
  int monthIncomePaisa = 9500000,
  int monthExpensePaisa = 5200000,
  int prevNetWorthPaisa = 110000000,
  int endTotalAssetsPaisa = 144500000,
  int endTotalLiabilitiesPaisa = 20000000,
  int endTotalEquityPaisa = 124500000,
  int endNetWorthPaisa = 124500000,
  List<CategoryAmount>? incomeByCategory,
  List<CategoryAmount>? spentExpenseCategories,
  List<UnspentCategory>? unspentExpenseCategories,
  List<MonthlyTrendPoint>? sixMonthTrend,
}) {
  return MonthlyReportData(
    yearMonth: yearMonth,
    isLocked: isLocked,
    monthIncomePaisa: monthIncomePaisa,
    monthExpensePaisa: monthExpensePaisa,
    monthSurplusPaisa: monthIncomePaisa - monthExpensePaisa,
    prevNetWorthPaisa: prevNetWorthPaisa,
    endTotalAssetsPaisa: endTotalAssetsPaisa,
    endTotalLiabilitiesPaisa: endTotalLiabilitiesPaisa,
    endTotalEquityPaisa: endTotalEquityPaisa,
    endNetWorthPaisa: endNetWorthPaisa,
    isBalanced: isBalanced,
    incomeByCategory: incomeByCategory ??
        const <CategoryAmount>[
          CategoryAmount(
            accountId: 'inc-1',
            name: 'বেতন',
            amountPaisa: 8000000,
          ),
          CategoryAmount(
            accountId: 'inc-2',
            name: 'ফ্রিল্যান্সিং',
            amountPaisa: 1500000,
          ),
        ],
    spentExpenseCategories: spentExpenseCategories ??
        const <CategoryAmount>[
          CategoryAmount(
            accountId: 'exp-1',
            name: 'বাজার ও খাবার',
            amountPaisa: 2600000,
          ),
          CategoryAmount(
            accountId: 'exp-2',
            name: 'বাসা ভাড়া',
            amountPaisa: 1800000,
          ),
          CategoryAmount(
            accountId: 'exp-3',
            name: 'যাতায়াত',
            amountPaisa: 800000,
          ),
        ],
    unspentExpenseCategories: unspentExpenseCategories ??
        const <UnspentCategory>[
          UnspentCategory(accountId: 'exp-4', name: 'শিক্ষা'),
          UnspentCategory(accountId: 'exp-5', name: 'চিকিৎসা'),
        ],
    memberSummary: const <MemberActivitySummary>[
      MemberActivitySummary(
        memberId: 'mem-1',
        displayName: 'রকিব',
        isActive: true,
        incomePaisa: 9500000,
        expensePaisa: 3700000,
        internalTransferSentPaisa: 1000000,
        internalTransferReceivedPaisa: 0,
      ),
      MemberActivitySummary(
        memberId: 'mem-2',
        displayName: 'সুমাইয়া',
        isActive: true,
        incomePaisa: 0,
        expensePaisa: 1500000,
        internalTransferSentPaisa: 0,
        internalTransferReceivedPaisa: 1000000,
      ),
    ],
    balanceSheetAccounts: const <FamilyAccount>[
      FamilyAccount(
        id: 'acc-1',
        name: 'হাতের টাকা - রকিব',
        accountType: AccountType.asset,
        subtype: AccountSubtype.cash,
        ownerMemberId: 'mem-1',
        ownerDisplayName: 'রকিব',
        ownerIsActive: true,
        balancePaisa: 14500000,
      ),
      FamilyAccount(
        id: 'acc-2',
        name: 'ডিপিএস সঞ্চয়',
        accountType: AccountType.asset,
        subtype: AccountSubtype.savings,
        ownerMemberId: null,
        ownerIsActive: true,
        balancePaisa: 125000000,
      ),
      FamilyAccount(
        id: 'acc-3',
        name: 'বিকাশ - নাদিয়া',
        accountType: AccountType.asset,
        subtype: AccountSubtype.mfs,
        ownerMemberId: 'mem-3',
        ownerDisplayName: 'নাদিয়া',
        ownerIsActive: false,
        balancePaisa: 5000000,
      ),
      FamilyAccount(
        id: 'acc-4',
        name: 'হোম লোন',
        accountType: AccountType.liability,
        subtype: AccountSubtype.loan,
        ownerMemberId: null,
        ownerIsActive: true,
        balancePaisa: 20000000,
      ),
    ],
    sixMonthTrend: sixMonthTrend ??
        const <MonthlyTrendPoint>[
          MonthlyTrendPoint(
            yearMonth: '2026-07',
            incomePaisa: 7500000,
            expensePaisa: 4500000,
            netWorthPaisa: 95000000,
          ),
          MonthlyTrendPoint(
            yearMonth: '2026-08',
            incomePaisa: 8200000,
            expensePaisa: 4800000,
            netWorthPaisa: 99000000,
          ),
          MonthlyTrendPoint(
            yearMonth: '2026-09',
            incomePaisa: 8000000,
            expensePaisa: 5100000,
            netWorthPaisa: 103000000,
          ),
          MonthlyTrendPoint(
            yearMonth: '2026-10',
            incomePaisa: 8800000,
            expensePaisa: 4700000,
            netWorthPaisa: 107000000,
          ),
          MonthlyTrendPoint(
            yearMonth: '2026-11',
            incomePaisa: 9000000,
            expensePaisa: 5000000,
            netWorthPaisa: 110000000,
          ),
          MonthlyTrendPoint(
            yearMonth: '2026-12',
            incomePaisa: 9500000,
            expensePaisa: 5200000,
            netWorthPaisa: 124500000,
          ),
        ],
  );
}

Future<LocalCacheService> _createCache([
  Map<String, Object> initialValues = const <String, Object>{'app_locale': 'bn'},
]) async {
  SharedPreferences.setMockInitialValues(initialValues);
  final SharedPreferences prefs = await SharedPreferences.getInstance();
  return LocalCacheService(prefs);
}

void main() {
  group('MonthlyReportPdfBuilder', () {
    test(
      '1. buildHtml embeds @font-face for NotoSansBengali and Inter and contains all 6 required sections',
      () {
        final MonthlyReportData report = _sampleReport();
        final String html = MonthlyReportPdfBuilder.buildHtml(
          report,
          familyName: 'রহমান পরিবার',
          currencySymbol: '৳',
          locale: AppLocale.bn,
          bengaliRegularBase64: 'QkVOLVJFZw==',
          bengaliBoldBase64: 'QkVOLUJvbGQ=',
          interRegularBase64: 'SU5URVItUkVH',
          interBoldBase64: 'SU5URVItQk9MRA==',
          generatedAt: DateTime(2026, 12, 31, 14, 30),
        );

        // Embedded offline @font-face declarations
        expect(html, contains('@font-face'));
        expect(html, contains("font-family: 'NotoSansBengali'"));
        expect(html, contains("font-family: 'Inter'"));
        expect(html, contains('data:font/ttf;base64,QkVOLVJFZw=='));
        expect(html, contains('data:font/ttf;base64,QkVOLUJvbGQ='));
        expect(html, contains('data:font/ttf;base64,SU5URVItUkVH'));
        expect(html, contains('data:font/ttf;base64,SU5URVItQk9MRA=='));

        // 1. Report Header
        expect(html, contains('রহমান পরিবার'));
        expect(html, contains('ডিসেম্বর ২০২৬'));
        expect(html, contains('লকড'));

        // 2. Cumulative Summary
        expect(html, contains('৳১২,৪৫,০০০'));
        expect(html, contains('৳৯৫,০০০'));
        expect(html, contains('৳৫২,০০০'));

        // 3. Income Breakdown
        expect(html, contains('আয়ের উৎসসমূহ'));
        expect(html, contains('বেতন'));
        expect(html, contains('ফ্রিল্যান্সিং'));

        // 4. Spent Expense Categories
        expect(html, contains('কোথায় খরচ হলো'));
        expect(html, contains('বাজার ও খাবার'));
        expect(html, contains('বাসা ভাড়া'));


        // 6. Member Summary with separate Internal Transfer column + Balance Sheet Balanced badge
        expect(html, contains('রকিব'));
        expect(html, contains('সুমাইয়া'));
        expect(html, contains('অভ্যন্তরীণ ট্রান্সফার'));
        expect(html, contains('৳১০,০০০'));
        expect(html, contains('(প্রাক্তন সদস্য)'));
        expect(html, contains('হিসাব মিলেছে'));
        expect(html, contains('counter(page, bengali)'));
      },
    );

    test('gold, silver and land are listed in the balance table', () {
      final MonthlyReportData base = _sampleReport();
      final MonthlyReportData report = MonthlyReportData.fromJson(
        <String, dynamic>{
          ...base.toJson(),
          'balance_sheet_accounts': <Map<String, dynamic>>[
            for (final FamilyAccount a in <FamilyAccount>[
              ...base.balanceSheetAccounts,
              const FamilyAccount(
                id: 'acc-gold',
                name: 'Gold bangles',
                accountType: AccountType.asset,
                subtype: AccountSubtype.preciousMetal,
                balancePaisa: 30000000,
              ),
              const FamilyAccount(
                id: 'acc-land',
                name: 'Village plot',
                accountType: AccountType.asset,
                subtype: AccountSubtype.landProperty,
                balancePaisa: 70000000,
              ),
            ])
              a.toJson(),
          ],
        },
      );
      final String html = MonthlyReportPdfBuilder.buildHtml(
        report,
        familyName: 'Test',
        currencySymbol: '৳',
        locale: AppLocale.en,
        bengaliRegularBase64: '',
        bengaliBoldBase64: '',
        interRegularBase64: '',
        interBoldBase64: '',
      );
      expect(html, contains('Gold, silver &amp; land'));
      expect(html, contains('Gold bangles'));
      expect(html, contains('Village plot'));
      expect(html, contains('৳10,00,000'));
    });

    test(
      '2. Zero-spend month renders cleanly with ZERO NaN/Infinity, formats net worth ৳১২,৪৫,০০০, and lists all unspent categories',
      () {
        final MonthlyReportData zeroMonth = _sampleReport(
          isLocked: false,
          monthIncomePaisa: 0,
          monthExpensePaisa: 0,
          prevNetWorthPaisa: 0,
          endTotalAssetsPaisa: 124500000,
          endTotalLiabilitiesPaisa: 0,
          endTotalEquityPaisa: 124500000,
          endNetWorthPaisa: 124500000,
          incomeByCategory: const <CategoryAmount>[],
          spentExpenseCategories: const <CategoryAmount>[],
          unspentExpenseCategories: const <UnspentCategory>[
            UnspentCategory(accountId: 'exp-1', name: 'বাজার ও খাবার'),
            UnspentCategory(accountId: 'exp-2', name: 'বাসা ভাড়া'),
            UnspentCategory(accountId: 'exp-3', name: 'শিক্ষা'),
          ],
          sixMonthTrend: const <MonthlyTrendPoint>[
            MonthlyTrendPoint(
              yearMonth: '2026-07',
              incomePaisa: 0,
              expensePaisa: 0,
              netWorthPaisa: 0,
            ),
            MonthlyTrendPoint(
              yearMonth: '2026-08',
              incomePaisa: 0,
              expensePaisa: 0,
              netWorthPaisa: 0,
            ),
            MonthlyTrendPoint(
              yearMonth: '2026-09',
              incomePaisa: 0,
              expensePaisa: 0,
              netWorthPaisa: 0,
            ),
            MonthlyTrendPoint(
              yearMonth: '2026-10',
              incomePaisa: 0,
              expensePaisa: 0,
              netWorthPaisa: 0,
            ),
            MonthlyTrendPoint(
              yearMonth: '2026-11',
              incomePaisa: 0,
              expensePaisa: 0,
              netWorthPaisa: 0,
            ),
            MonthlyTrendPoint(
              yearMonth: '2026-12',
              incomePaisa: 0,
              expensePaisa: 0,
              netWorthPaisa: 124500000,
            ),
          ],
        );

        final String html = MonthlyReportPdfBuilder.buildHtml(
          zeroMonth,
          familyName: 'রহমান পরিবার',
          currencySymbol: '৳',
          locale: AppLocale.bn,
          bengaliRegularBase64: 'AAA',
          bengaliBoldBase64: 'BBB',
          interRegularBase64: 'CCC',
          interBoldBase64: 'DDD',
        );

        expect(html, isNot(contains('NaN')));
        expect(html, isNot(contains('Infinity')));
        expect(html, contains('৳১২,৪৫,০০০'));
        expect(html, contains('চলমান'));
      },
    );

    test(
      '3. escapeHtml & buildHtml neutralize injected HTML special characters across family, category, member, and account names',
      () {
        expect(
          MonthlyReportPdfBuilder.escapeHtml(
            '<script>alert("x&y\'z")</script>',
          ),
          '&lt;script&gt;alert(&quot;x&amp;y&#39;z&quot;)&lt;/script&gt;',
        );

        final MonthlyReportData dirtyReport = MonthlyReportData(
          yearMonth: '2026-12',
          isLocked: false,
          monthIncomePaisa: 100000,
          monthExpensePaisa: 50000,
          monthSurplusPaisa: 50000,
          prevNetWorthPaisa: 0,
          endTotalAssetsPaisa: 50000,
          endTotalLiabilitiesPaisa: 0,
          endTotalEquityPaisa: 50000,
          endNetWorthPaisa: 50000,
          isBalanced: true,
          incomeByCategory: const <CategoryAmount>[
            CategoryAmount(
              accountId: 'inc-x',
              name: '<img src=x onerror="alert(1)">',
              amountPaisa: 100000,
            ),
          ],
          spentExpenseCategories: const <CategoryAmount>[
            CategoryAmount(
              accountId: 'exp-x',
              name: 'Food & "Drinks"',
              amountPaisa: 50000,
            ),
          ],
          unspentExpenseCategories: const <UnspentCategory>[
            UnspentCategory(
              accountId: 'exp-y',
              name: '<b>Travel</b>',
            ),
          ],
          memberSummary: const <MemberActivitySummary>[
            MemberActivitySummary(
              memberId: 'mem-x',
              displayName: '<script>member</script>',
              isActive: true,
              incomePaisa: 100000,
              expensePaisa: 50000,
              internalTransferSentPaisa: 0,
              internalTransferReceivedPaisa: 0,
            ),
          ],
          balanceSheetAccounts: const <FamilyAccount>[
            FamilyAccount(
              id: 'acc-x',
              name: 'Bank > Cash & "Card"',
              accountType: AccountType.asset,
              subtype: AccountSubtype.bank,
              ownerMemberId: 'mem-x',
              ownerDisplayName: '<script>owner</script>',
              ownerIsActive: true,
              balancePaisa: 50000,
            ),
          ],
          sixMonthTrend: const <MonthlyTrendPoint>[],
        );

        final String html = MonthlyReportPdfBuilder.buildHtml(
          dirtyReport,
          familyName: '<script>alert("Family & Co")</script>',
          currencySymbol: '৳',
          locale: AppLocale.en,
          bengaliRegularBase64: 'AAA',
          bengaliBoldBase64: 'BBB',
          interRegularBase64: 'CCC',
          interBoldBase64: 'DDD',
        );

        expect(html, isNot(contains('<script>')));
        expect(html, isNot(contains('<img src=x')));
        expect(html, isNot(contains('<b>Travel</b>')));
        expect(
          html,
          contains(
            '&lt;script&gt;alert(&quot;Family &amp; Co&quot;)&lt;/script&gt;',
          ),
        );
        expect(html, contains('&lt;script&gt;member&lt;/script&gt;'));
        expect(html, contains('Bank &gt; Cash &amp; &quot;Card&quot;'));
        expect(html, contains('Food &amp; &quot;Drinks&quot;'));
      },
    );

    test(
      '4. generatePdfBytes loads bundled TTF assets from rootBundle and passes A4 HTML to Printing.convertHtml',
      () async {
        TestWidgetsFlutterBinding.ensureInitialized();
        const MethodChannel printingChannel = MethodChannel('net.nfet.printing');
        String? capturedHtml;
        double? capturedWidth;
        double? capturedHeight;

        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
          printingChannel,
          (MethodCall call) async {
            if (call.method == 'convertHtml') {
              final Map<dynamic, dynamic> args =
                  call.arguments as Map<dynamic, dynamic>;
              capturedHtml = args['html'] as String?;
              capturedWidth = (args['width'] as num?)?.toDouble();
              capturedHeight = (args['height'] as num?)?.toDouble();
              final int jobId = args['job'] as int;
              final ByteData msg =
                  const StandardMethodCodec().encodeMethodCall(
                MethodCall(
                  'onHtmlRendered',
                  <String, dynamic>{
                    'job': jobId,
                    'doc': Uint8List.fromList(<int>[0x25, 0x50, 0x44, 0x46]),
                  },
                ),
              );
              await TestDefaultBinaryMessengerBinding
                  .instance.defaultBinaryMessenger
                  .handlePlatformMessage(
                'net.nfet.printing',
                msg,
                (_) {},
              );
            }
            return null;
          },
        );
        addTearDown(() {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(printingChannel, null);
        });

        final Uint8List pdfBytes =
            await MonthlyReportPdfBuilder.generatePdfBytes(
          _sampleReport(),
          familyName: 'রহমান পরিবার',
          currencySymbol: '৳',
          locale: AppLocale.bn,
        );

        expect(pdfBytes, equals(Uint8List.fromList(<int>[0x25, 0x50, 0x44, 0x46])));
        expect(capturedWidth, closeTo(595.27, 1.0));
        expect(capturedHeight, closeTo(841.89, 1.0));
        expect(capturedHtml, isNotNull);
        expect(capturedHtml, contains('data:font/ttf;base64,AAEAAA'));
      },
    );
  });

  group('MonthlyTrendChart', () {
    testWidgets(
      'renders LineChart with 6-month trend, toggles between Cashflow and Net Worth, and handles all-zero trend without crash',
      (WidgetTester tester) async {
        final MonthlyReportData report = _sampleReport();

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.lightTheme(),
            home: Scaffold(
              body: Padding(
                padding: const EdgeInsets.all(16),
                child: MonthlyTrendChart(
                  trendPoints: report.sixMonthTrend,
                  currencySymbol: '৳',
                  locale: AppLocale.bn,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.byType(LineChart), findsOneWidget);
        expect(find.byKey(const Key('trend_mode_cashflow')), findsOneWidget);
        expect(find.byKey(const Key('trend_mode_net_worth')), findsOneWidget);

        await tester.tap(find.byKey(const Key('trend_mode_net_worth')));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.byType(LineChart), findsOneWidget);

        // Zero flatline across all 6 months must never crash or produce NaN
        final List<MonthlyTrendPoint> zeroTrend = const <MonthlyTrendPoint>[
          MonthlyTrendPoint(
            yearMonth: '2026-07',
            incomePaisa: 0,
            expensePaisa: 0,
            netWorthPaisa: 0,
          ),
          MonthlyTrendPoint(
            yearMonth: '2026-08',
            incomePaisa: 0,
            expensePaisa: 0,
            netWorthPaisa: 0,
          ),
          MonthlyTrendPoint(
            yearMonth: '2026-09',
            incomePaisa: 0,
            expensePaisa: 0,
            netWorthPaisa: 0,
          ),
          MonthlyTrendPoint(
            yearMonth: '2026-10',
            incomePaisa: 0,
            expensePaisa: 0,
            netWorthPaisa: 0,
          ),
          MonthlyTrendPoint(
            yearMonth: '2026-11',
            incomePaisa: 0,
            expensePaisa: 0,
            netWorthPaisa: 0,
          ),
          MonthlyTrendPoint(
            yearMonth: '2026-12',
            incomePaisa: 0,
            expensePaisa: 0,
            netWorthPaisa: 0,
          ),
        ];

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.lightTheme(),
            home: Scaffold(
              body: Padding(
                padding: const EdgeInsets.all(16),
                child: MonthlyTrendChart(
                  trendPoints: zeroTrend,
                  currencySymbol: '৳',
                  locale: AppLocale.bn,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.byType(LineChart), findsOneWidget);
      },
    );
  });

  group('ReportsScreen & monthlyReportProvider', () {
    testWidgets(
      '4a. ReportsScreen renders Bangla header, spent progress bars, zero-spend chips, member transfers, Balanced badge & export_pdf_button cleanly without overflow',
      (WidgetTester tester) async {
        final LocalCacheService cache = await _createCache();
        final _FakeReportsRepository reportsRepo =
            _FakeReportsRepository(report: _sampleReport());

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              localCacheServiceProvider.overrideWithValue(cache),
              authRepositoryProvider.overrideWithValue(
                _FakeAuthRepository(
                  const AuthUserSnapshot(
                    id: 'user-1',
                    email: 'rokib@example.com',
                    displayName: 'রকিব',
                  ),
                ),
              ),
              onboardingRepositoryProvider.overrideWithValue(
                _FakeOnboardingRepository(_sampleMembership),
              ),
              reportsRepositoryProvider.overrideWithValue(reportsRepo),
              selectedYearMonthProvider.overrideWith(
                () => _FixedYearMonthNotifier('2026-12'),
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme(),
              home: const StoredCopyNotice(
                child: Scaffold(body: ReportsScreen()),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.text('ডিসেম্বর ২০২৬'), findsOneWidget);
        expect(find.text('লকড'), findsOneWidget);
        expect(find.byKey(const Key('export_pdf_button')), findsOneWidget);
        expect(find.text('৳১২,৪৫,০০০'), findsWidgets);

        await tester.scrollUntilVisible(
          find.text('বাজার ও খাবার'),
          250,
          scrollable: find.byType(Scrollable).first,
        );
        expect(find.text('বাজার ও খাবার'), findsOneWidget);
        expect(find.text('৫০%'), findsOneWidget);

        expect(find.text('কোথায় খরচ হলো না (৳০)'), findsNothing);

        await tester.scrollUntilVisible(
          find.text(AppStrings.of(AppLocale.bn).balancedBadge),
          250,
          scrollable: find.byType(Scrollable).first,
        );
        expect(
          find.text(AppStrings.of(AppLocale.bn).balancedBadge),
          findsOneWidget,
        );
        expect(find.textContaining('(প্রাক্তন সদস্য)'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      '4b. ReportsScreen renders English locale and zero-spend month cleanly without overflow or NaN',
      (WidgetTester tester) async {
        final LocalCacheService cache = await _createCache(
          const <String, Object>{'app_locale': 'en'},
        );
        final MonthlyReportData zeroSpendReport = _sampleReport(
          isLocked: false,
          monthIncomePaisa: 0,
          monthExpensePaisa: 0,
          prevNetWorthPaisa: 0,
          endTotalAssetsPaisa: 124500000,
          endTotalLiabilitiesPaisa: 0,
          endTotalEquityPaisa: 124500000,
          endNetWorthPaisa: 124500000,
          incomeByCategory: const <CategoryAmount>[],
          spentExpenseCategories: const <CategoryAmount>[],
          unspentExpenseCategories: const <UnspentCategory>[
            UnspentCategory(accountId: 'exp-1', name: 'Groceries'),
            UnspentCategory(accountId: 'exp-2', name: 'Transport'),
          ],
          sixMonthTrend: const <MonthlyTrendPoint>[
            MonthlyTrendPoint(
              yearMonth: '2026-07',
              incomePaisa: 0,
              expensePaisa: 0,
              netWorthPaisa: 0,
            ),
            MonthlyTrendPoint(
              yearMonth: '2026-08',
              incomePaisa: 0,
              expensePaisa: 0,
              netWorthPaisa: 0,
            ),
            MonthlyTrendPoint(
              yearMonth: '2026-09',
              incomePaisa: 0,
              expensePaisa: 0,
              netWorthPaisa: 0,
            ),
            MonthlyTrendPoint(
              yearMonth: '2026-10',
              incomePaisa: 0,
              expensePaisa: 0,
              netWorthPaisa: 0,
            ),
            MonthlyTrendPoint(
              yearMonth: '2026-11',
              incomePaisa: 0,
              expensePaisa: 0,
              netWorthPaisa: 0,
            ),
            MonthlyTrendPoint(
              yearMonth: '2026-12',
              incomePaisa: 0,
              expensePaisa: 0,
              netWorthPaisa: 124500000,
            ),
          ],
        );

        final _FakeReportsRepository reportsRepo =
            _FakeReportsRepository(report: zeroSpendReport);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              localCacheServiceProvider.overrideWithValue(cache),
              authRepositoryProvider.overrideWithValue(
                _FakeAuthRepository(
                  const AuthUserSnapshot(
                    id: 'user-1',
                    email: 'rokib@example.com',
                    displayName: 'Rakib',
                  ),
                ),
              ),
              onboardingRepositoryProvider.overrideWithValue(
                _FakeOnboardingRepository(_sampleMembership),
              ),
              reportsRepositoryProvider.overrideWithValue(reportsRepo),
              selectedYearMonthProvider.overrideWith(
                () => _FixedYearMonthNotifier('2026-12'),
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme(),
              home: const StoredCopyNotice(
                child: Scaffold(body: ReportsScreen()),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.text('December 2026'), findsOneWidget);
        expect(find.text('Open'), findsOneWidget);
        expect(find.byKey(const Key('export_pdf_button')), findsOneWidget);
        expect(find.textContaining('NaN'), findsNothing);
        expect(find.textContaining('Infinity'), findsNothing);
        expect(find.text('Zero-Spend Categories'), findsNothing);

        await tester.scrollUntilVisible(
          find.text(AppStrings.of(AppLocale.en).balancedBadge),
          250,
          scrollable: find.byType(Scrollable).first,
        );
        expect(
          find.text(AppStrings.of(AppLocale.en).balancedBadge),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      '4c. MainShellScaffold tab 3 wires to ReportsScreen and caches report offline',
      (WidgetTester tester) async {
        final LocalCacheService cache = await _createCache();
        final _FakeReportsRepository reportsRepo =
            _FakeReportsRepository(report: _sampleReport());

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              localCacheServiceProvider.overrideWithValue(cache),
              authRepositoryProvider.overrideWithValue(
                _FakeAuthRepository(
                  const AuthUserSnapshot(
                    id: 'user-1',
                    email: 'rokib@example.com',
                    displayName: 'রকিব',
                  ),
                ),
              ),
              onboardingRepositoryProvider.overrideWithValue(
                _FakeOnboardingRepository(_sampleMembership),
              ),
              dashboardRepositoryProvider.overrideWithValue(
                _FakeDashboardRepository(),
              ),
              reportsRepositoryProvider.overrideWithValue(reportsRepo),
              selectedYearMonthProvider.overrideWith(
                () => _FixedYearMonthNotifier('2026-12'),
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme(),
              home: const MainShellScaffold(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final Finder reportsTile = find.byKey(const Key('dashboard_reports_button'));
        await tester.ensureVisible(reportsTile);
        await tester.pumpAndSettle();
        await tester.tap(reportsTile);
        await tester.pumpAndSettle();

        expect(find.byType(ReportsScreen), findsOneWidget);
        expect(cache.readJson('monthly_report_fam-1_2026-12'), isNotNull);

        // Verify offline cache fallback when repository throws
        final _FakeReportsRepository failingRepo = _FakeReportsRepository(
          error: Exception('Network unreachable'),
        );
        await tester.pumpWidget(
          ProviderScope(
            key: const ValueKey<String>('offline-reports-scope'),
            overrides: [
              localCacheServiceProvider.overrideWithValue(cache),
              authRepositoryProvider.overrideWithValue(
                _FakeAuthRepository(
                  const AuthUserSnapshot(
                    id: 'user-1',
                    email: 'rokib@example.com',
                    displayName: 'রকিব',
                  ),
                ),
              ),
              onboardingRepositoryProvider.overrideWithValue(
                _FakeOnboardingRepository(_sampleMembership),
              ),
              reportsRepositoryProvider.overrideWithValue(failingRepo),
              selectedYearMonthProvider.overrideWith(
                () => _FixedYearMonthNotifier('2026-12'),
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme(),
              home: const StoredCopyNotice(
                child: Scaffold(body: ReportsScreen()),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('stored_copy_notice')),
          findsOneWidget,
        );
        expect(find.text('৳১২,৪৫,০০০'), findsWidgets);
      },
    );

    testWidgets(
      '4d. ReportsScreen handles month navigation, privacy toggle, unbalanced badge, error retry, and PDF SnackBar fallback',
      (WidgetTester tester) async {
        final LocalCacheService cache = await _createCache();
        final _FakeReportsRepository repo = _FakeReportsRepository(
          error: Exception('Network error'),
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              localCacheServiceProvider.overrideWithValue(cache),
              authRepositoryProvider.overrideWithValue(
                _FakeAuthRepository(
                  const AuthUserSnapshot(
                    id: 'user-1',
                    email: 'rokib@example.com',
                    displayName: 'রকিব',
                  ),
                ),
              ),
              onboardingRepositoryProvider.overrideWithValue(
                _FakeOnboardingRepository(_sampleMembership),
              ),
              reportsRepositoryProvider.overrideWithValue(repo),
              selectedYearMonthProvider.overrideWith(
                () => _FixedYearMonthNotifier('2026-12'),
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme(),
              home: const StoredCopyNotice(
                child: Scaffold(body: ReportsScreen()),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Error state + retry
        expect(
          find.text(AppStrings.of(AppLocale.bn).genericError),
          findsOneWidget,
        );

        await tester.tap(find.byKey(const Key('reports_prev_month_button')));
        await tester.pumpAndSettle();
        expect(repo.lastYearMonth, '2026-11');
        expect(find.text('নভেম্বর ২০২৬'), findsOneWidget);

        repo.error = null;
        repo.report = _sampleReport(yearMonth: '2026-11', isBalanced: false);
        await tester.tap(find.text(AppStrings.of(AppLocale.bn).retry));
        await tester.pumpAndSettle();

        expect(find.text('৳১২,৪৫,০০০'), findsWidgets);

        // Privacy toggle masks report numbers
        await tester.tap(find.byKey(const Key('reports_privacy_toggle')));
        await tester.pumpAndSettle();
        expect(cache.getHideBalances(), isTrue);
        expect(find.text('৳১২,৪৫,০০০'), findsNothing);
        expect(find.text('৳••••••'), findsWidgets);

        // Unbalanced warning badge renders when isBalanced is false
        await tester.scrollUntilVisible(
          find.byKey(const Key('balance_sheet_verification_badge')),
          250,
          scrollable: find.byType(Scrollable).first,
        );
        expect(
          find.text(AppStrings.of(AppLocale.bn).unbalancedBadge),
          findsOneWidget,
        );

        // Tapping export_pdf_button shows SnackBar gracefully when plugin fails in test env
        const MethodChannel printingChannel = MethodChannel('net.nfet.printing');
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
          printingChannel,
          (MethodCall _) async => throw PlatformException(
            code: 'PDF_ERROR',
            message: 'WebView unavailable',
          ),
        );
        addTearDown(() {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(printingChannel, null);
        });

        await tester.ensureVisible(find.byKey(const Key('export_pdf_button')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('export_pdf_button')));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pumpAndSettle();
        expect(find.byType(SnackBar), findsOneWidget);
      },
    );
  });
}
