import 'package:family_finance/core/cache/local_cache_service.dart';
import 'package:family_finance/core/supabase/supabase_client_provider.dart';
import 'package:family_finance/core/theme/app_theme.dart';
import 'package:family_finance/features/onboarding/onboarding_repository.dart';
import 'package:family_finance/features/reports/year_review_screen.dart';
import 'package:family_finance/features/settings/member_limits_screen.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('member spending', () {
    test('parses and computes the share of the limit', () {
      final MemberSpending m = MemberSpending.fromJson(<String, dynamic>{
        'member_id': 'm1',
        'display_name': 'Afsana',
        'role': 'MEMBER',
        'limit_paisa': 1000000,
        'spent_paisa': 850000,
      });
      expect(m.isHead, isFalse);
      expect(m.ratio, closeTo(0.85, 1e-9));
      expect(memberLimitColor(m.ratio), isNot(AppColors.incomeGreen));
      expect(memberLimitColor(1.2), AppColors.expenseRed);
      expect(memberLimitColor(0.3), AppColors.incomeGreen);
    });

    test('no limit means ratio 0', () {
      final MemberSpending m = MemberSpending.fromJson(<String, dynamic>{
        'member_id': 'm2',
        'display_name': 'Head',
        'role': 'HEAD',
        'limit_paisa': null,
        'spent_paisa': 500,
      });
      expect(m.isHead, isTrue);
      expect(m.limitPaisa, isNull);
      expect(m.ratio, 0);
    });

    test('current year-month is zero padded', () {
      expect(currentYearMonth(DateTime(2027, 3, 9)), '2027-03');
    });
  });

  group('year review', () {
    Map<String, dynamic> json() => <String, dynamic>{
          'year': 2026,
          'income_paisa': 1000000,
          'expense_paisa': 750000,
          'prev_income_paisa': 0,
          'prev_expense_paisa': 600000,
          'entry_count': 42,
          'months': <Map<String, dynamic>>[
            for (int m = 1; m <= 12; m++)
              <String, dynamic>{
                'month': m,
                'income_paisa': 0,
                'expense_paisa': m == 3 ? 200000 : (m == 7 ? 10000 : (m == 1 ? 0 : 60000)),
              },
          ],
          'top_categories': <Map<String, dynamic>>[
            <String, dynamic>{'name': 'বাজার', 'spent_paisa': 300000},
            <String, dynamic>{'name': 'বিদ্যুৎ', 'spent_paisa': 90000},
          ],
          'biggest_expense': <String, dynamic>{
            'date': '2026-03-14',
            'description': 'ফ্রিজ',
            'category': 'আসবাব',
            'amount_paisa': 150000,
          },
          'busiest_member': <String, dynamic>{'name': 'Afsana', 'entries': 30, 'spent_paisa': 400000},
        };

    test('parses totals, savings and the change from last year', () {
      final YearReview r = YearReview.fromJson(json());
      expect(r.savingsPaisa, 250000);
      expect(r.savingsRate, closeTo(0.25, 1e-9));
      expect(r.expenseChange, closeTo(0.25, 1e-9));
      expect(r.topCategories.first.key, 'বাজার');
      expect(r.biggestPaisa, 150000);
      expect(r.biggestDate, DateTime(2026, 3, 14));
      expect(r.busiestName, 'Afsana');
      expect(r.busiestEntries, 30);
    });

    test('highest and lowest months skip empty months', () {
      final YearReview r = YearReview.fromJson(json());
      expect(r.highestMonth!.month, 3);
      expect(r.lowestMonth!.month, 7);
    });

    test('no income and no last year give null rates', () {
      final Map<String, dynamic> j = json()
        ..['income_paisa'] = 0
        ..['prev_expense_paisa'] = 0
        ..['biggest_expense'] = null
        ..['busiest_member'] = null;
      final YearReview r = YearReview.fromJson(j);
      expect(r.savingsRate, isNull);
      expect(r.expenseChange, isNull);
      expect(r.biggestPaisa, isNull);
      expect(r.busiestName, isNull);
    });

    test('home card season and default year', () {
      expect(isYearReviewSeason(DateTime(2026, 12, 24)), isFalse);
      expect(isYearReviewSeason(DateTime(2026, 12, 25)), isTrue);
      expect(isYearReviewSeason(DateTime(2027, 1, 31)), isTrue);
      expect(isYearReviewSeason(DateTime(2027, 2, 1)), isFalse);
      expect(defaultReviewYear(DateTime(2027, 1, 10)), 2026);
      expect(defaultReviewYear(DateTime(2026, 12, 28)), 2026);
    });
  });

  testWidgets('year review screen fits a 360 px phone', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    final YearReview sample = YearReview.fromJson(<String, dynamic>{
      'year': 2026,
      'income_paisa': 123456789,
      'expense_paisa': 98765432,
      'prev_income_paisa': 0,
      'prev_expense_paisa': 50000000,
      'entry_count': 1234,
      'months': <Map<String, dynamic>>[
        for (int m = 1; m <= 12; m++)
          <String, dynamic>{'month': m, 'income_paisa': 0, 'expense_paisa': m * 700000},
      ],
      'top_categories': <Map<String, dynamic>>[
        for (int i = 0; i < 5; i++)
          <String, dynamic>{'name': 'অনেক লম্বা খাতের নাম নম্বর $i যা কাটতে পারে', 'spent_paisa': 9000000 - i * 1000000},
      ],
      'biggest_expense': <String, dynamic>{'date': '2026-03-14', 'description': 'ফ্রিজ কেনা', 'category': 'আসবাব', 'amount_paisa': 15000000},
      'busiest_member': <String, dynamic>{'name': 'Afsana', 'entries': 300, 'spent_paisa': 400000},
    });
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          localCacheServiceProvider.overrideWithValue(LocalCacheService(prefs)),
          currentMembershipProvider.overrideWith((Ref ref) async => null),
          yearReviewProvider.overrideWith((Ref ref, int year) async => sample),
        ],
        child: MaterialApp(
          theme: AppTheme.lightTheme(),
          home: const YearReviewScreen(initialYear: 2026),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('year_review_totals')), findsOneWidget);
    expect(find.byKey(const Key('year_review_months')), findsOneWidget);
    await tester.scrollUntilVisible(find.byKey(const Key('year_review_highlights')), 200);
    expect(find.textContaining('Afsana'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
