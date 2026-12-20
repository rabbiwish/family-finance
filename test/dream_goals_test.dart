import 'package:family_finance/core/cache/local_cache_service.dart';
import 'package:family_finance/core/l10n/app_strings.dart';
import 'package:family_finance/core/models/accounting_models.dart';
import 'package:family_finance/core/supabase/supabase_client_provider.dart';
import 'package:family_finance/features/goals/dream_goal_models.dart';
import 'package:family_finance/features/goals/dream_goal_repository.dart';
import 'package:family_finance/features/goals/dream_goals_screen.dart';
import 'package:family_finance/features/onboarding/onboarding_repository.dart';
import 'package:family_finance/features/transactions/transactions_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  group('DreamGoal calculations', () {
    test('uses linked account live balance when linked and computes monthly guide', () {
      final DreamGoal goal = DreamGoal(
        id: 'g1',
        familyId: 'fam_1',
        title: 'ওমরাহ ফান্ড ২০২৭',
        emoji: '🕋',
        colorHex: '#0B6E5F',
        targetPaisa: 40000000, // ৳4,00,000
        savedPaisa: 5000000,
        linkedAccountId: 'acc_dps',
        targetDate: DateTime(2027, 10, 1),
      );

      final Map<String, int> balances = <String, int>{
        'acc_dps': 25000000, // ৳2,50,000 live DPS balance
      };

      expect(goal.effectiveSavedPaisa(balances), 25000000);
      expect(goal.remainingPaisa(balances), 15000000);
      expect(goal.percentInt(balances), 63);
      expect(goal.isCompleted(balances), isFalse);

      // From 2026-12-01 to 2027-10-01 = 10 months -> 1,50,000 / 10 = 15,000/month
      final int? monthly = goal.suggestedMonthlyPaisa(
        balances,
        now: DateTime(2026, 12, 1),
      );
      expect(monthly, 1500000);
    });
  });

  testWidgets('DreamGoalsScreen renders Option 2 2-column ring grid cleanly at 360px', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final SharedPreferences prefs = await SharedPreferences.getInstance();
    final LocalCacheService cache = LocalCacheService(prefs);
    await cache.setLocale(AppLocale.bn);

    const ActiveFamilyContext ctx = ActiveFamilyContext(
      family: Family(
        id: 'fam_1',
        name: 'Test Family',
        currencyCode: 'BDT',
        currencySymbol: '৳',
      ),
      member: FamilyMember(
        id: 'mem_1',
        familyId: 'fam_1',
        userId: 'user_1',
        displayName: 'Rabbi',
        role: MemberRole.head,
      ),
    );

    final List<DreamGoal> sampleGoals = <DreamGoal>[
      DreamGoal(
        id: 'g1',
        familyId: 'fam_1',
        title: 'ওমরাহ ফান্ড',
        emoji: '🕋',
        colorHex: '#0B6E5F',
        targetPaisa: 40000000,
        savedPaisa: 25000000,
        targetDate: DateTime(2027, 10, 1),
      ),
      const DreamGoal(
        id: 'g2',
        familyId: 'fam_1',
        title: 'ইমার্জেন্সি',
        emoji: '🚨',
        colorHex: '#16A34A',
        targetPaisa: 30000000,
        savedPaisa: 23500000,
        linkedAccountId: 'acc_bank',
      ),
    ];

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          localCacheServiceProvider.overrideWithValue(cache),
          currentMembershipProvider.overrideWith((Ref ref) async => ctx),
          familyLedgerMetadataProvider.overrideWith(
            (Ref ref) async => FamilyLedgerMetadata(
              accounts: const <FamilyAccount>[
                FamilyAccount(
                  id: 'acc_bank',
                  name: 'Pubali Bank',
                  accountType: AccountType.asset,
                  subtype: AccountSubtype.bank,
                  balancePaisa: 23500000,
                ),
              ],
              members: <FamilyMember>[ctx.member],
              maxLockedMonthEnd: null,
            ),
          ),
          dreamGoalsProvider.overrideWith((Ref ref) async => sampleGoals),
        ],
        child: const MaterialApp(
          home: DreamGoalsScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('goals_summary_card')), findsOneWidget);
    expect(find.byKey(const Key('goals_ring_grid')), findsOneWidget);
    expect(find.byKey(const Key('goal_ring_card_g1')), findsOneWidget);
    expect(find.byKey(const Key('goal_ring_card_g2')), findsOneWidget);
    expect(find.text('ওমরাহ ফান্ড'), findsOneWidget);
    expect(find.text('ইমার্জেন্সি'), findsOneWidget);

    // Tap g1 to open detail & deposit sheet cleanly without overflow
    await tester.tap(find.byKey(const Key('goal_ring_card_g1')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('goal_confirm_deposit_btn')), findsOneWidget);
  });
}
