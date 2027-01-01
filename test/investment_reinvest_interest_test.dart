import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:family_finance/core/cache/local_cache_service.dart';
import 'package:family_finance/core/models/accounting_models.dart';
import 'package:family_finance/core/supabase/supabase_client_provider.dart';
import 'package:family_finance/features/investments/investment_detail_screen.dart';
import 'package:family_finance/features/investments/investment_models.dart';
import 'package:family_finance/features/investments/investment_repository.dart';
import 'package:family_finance/features/investments/investment_sheets.dart';
import 'package:family_finance/features/onboarding/onboarding_repository.dart';
import 'package:family_finance/features/transactions/transactions_repository.dart';

class _RecordingInvestmentRepo implements InvestmentRepository {
  String? lastCashAccountId;
  int? lastGrossPaisa;
  int? lastTdsPaisa;
  InvestmentPaymentKind? lastKind;

  @override
  Future<InvestmentsData> fetch(String familyId) async =>
      const InvestmentsData();

  @override
  Future<String> save({
    required String familyId,
    String? investmentId,
    required Map<String, dynamic> data,
    String? fundingAccountId,
    DateTime? purchaseDate,
    String? clientTxId,
  }) async =>
      'inv-1';

  @override
  Future<String> recordPayment({
    required String investmentId,
    required InvestmentPaymentKind kind,
    required int periodNo,
    DateTime? dueDate,
    required DateTime entryDate,
    required int grossPaisa,
    required int tdsPaisa,
    required int principalPaisa,
    required String cashAccountId,
    required String clientTxId,
    String description = '',
  }) async {
    lastKind = kind;
    lastGrossPaisa = grossPaisa;
    lastTdsPaisa = tdsPaisa;
    lastCashAccountId = cashAccountId;
    return 'entry-1';
  }

  @override
  Future<void> undoPayment(String paymentId) async {}

  @override
  Future<void> delete(String investmentId) async {}
}

void main() {
  test('grossAndTdsFromNetGain back-calculates Gross & TDS cleanly', () {
    // 1,850 gross - 15% TDS (277.50) = 1,572.50 net gain
    final res = grossAndTdsFromNetGain(
      netGainPaisa: 157250,
      tdsPercent: 15.0,
      backCalculateTds: true,
    );
    expect(res.grossPaisa, 185000);
    expect(res.tdsPaisa, 27750);

    // Without back-calculation: gross == net, tds == 0
    final resNoTds = grossAndTdsFromNetGain(
      netGainPaisa: 157250,
      tdsPercent: 15.0,
      backCalculateTds: false,
    );
    expect(resNoTds.grossPaisa, 157250);
    expect(resNoTds.tdsPaisa, 0);
  });

  testWidgets(
    'DPS InvestmentDetailScreen shows Add Interest button and Option 1 Balance Sync reinvests into DPS account at 360px',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(360, 840);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      const ActiveFamilyContext ctx = ActiveFamilyContext(
        family: Family(
          id: 'fam-1',
          name: 'Haque Family',
          currencyCode: 'BDT',
          currencySymbol: '৳',
        ),
        member: FamilyMember(
          id: 'mem-1',
          familyId: 'fam-1',
          userId: 'user-1',
          displayName: 'Rokibul',
          role: MemberRole.head,
          isActive: true,
        ),
      );

      const FamilyAccount dpsAccount = FamilyAccount(
        id: 'acc-dps-1',
        name: 'Afsana DPS',
        accountType: AccountType.asset,
        subtype: AccountSubtype.savings,
        balancePaisa: 4851200, // 48,512.00
      );

      final Investment dps = Investment(
        id: 'inv-dps-1',
        accountId: 'acc-dps-1',
        name: 'Afsana DPS',
        kind: InvestmentKind.dps,
        institution: 'Pubali Bank PLC',
        principalPaisa: 0,
        ratePercent: 8.25,
        tdsPercent: 15.0,
        frequency: PayoutFrequency.atMaturity,
        startDate: DateTime(2026, 12, 6),
        maturityDate: null,
        installmentPaisa: 0,
        expectedMaturityInterestPaisa: 0,
        payoutAccountId: null,
        incomeAccountId: 'acc-inc-1',
        tdsAccountId: 'acc-tds-1',
        status: InvestmentStatus.active,
        referenceNo: '',
        notes: '',
      );

      final _RecordingInvestmentRepo repo = _RecordingInvestmentRepo();
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final SharedPreferences prefs = await SharedPreferences.getInstance();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            localCacheServiceProvider.overrideWithValue(
              LocalCacheService(prefs),
            ),
            currentMembershipProvider.overrideWith((Ref ref) async => ctx),
            familyLedgerMetadataProvider.overrideWith(
              (Ref ref) async => FamilyLedgerMetadata(
                accounts: const <FamilyAccount>[dpsAccount],
                members: <FamilyMember>[ctx.member],
                maxLockedMonthEnd: null,
              ),
            ),
            investmentsProvider.overrideWith(
              (Ref ref) async => InvestmentsData(investments: <Investment>[dps]),
            ),
            investmentRepositoryProvider.overrideWithValue(repo),
          ],
          child: const MaterialApp(
            home: InvestmentDetailScreen(investmentId: 'inv-dps-1'),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Both Installment and Add Interest buttons appear on DPS
      expect(find.byKey(const Key('add_installment_button')), findsOneWidget);
      expect(find.byKey(const Key('add_interest_button')), findsOneWidget);

      // Open Option 1 Interest Sheet
      await tester.tap(find.byKey(const Key('add_interest_button')));
      await tester.pumpAndSettle();

      // Switch to Tab 2: New Balance Sync mode
      await tester.tap(find.byKey(const Key('interest_mode_balance')));
      await tester.pumpAndSettle();

      // Enter updated bank balance 50084.50 (+1572.50 net gain -> 1850 gross, 277.50 TDS)
      await tester.enterText(
        find.byKey(const Key('investment_new_balance_input')),
        '50084.50',
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('investment_reinvest_new_balance_text')),
        findsOneWidget,
      );

      // Submit and verify reinvestment into DPS account itself
      await tester.ensureVisible(
        find.byKey(const Key('submit_investment_payment_button')),
      );
      await tester.tap(find.byKey(const Key('submit_investment_payment_button')));
      await tester.pumpAndSettle();

      expect(repo.lastKind, InvestmentPaymentKind.interest);
      expect(repo.lastCashAccountId, 'acc-dps-1');
      expect(repo.lastGrossPaisa, 185000);
      expect(repo.lastTdsPaisa, 27750);
      expect(tester.takeException(), isNull);
    },
  );
}
