import 'package:family_finance/core/cache/local_cache_service.dart';
import 'package:family_finance/core/l10n/app_strings.dart';
import 'package:family_finance/core/models/accounting_models.dart';
import 'package:family_finance/core/supabase/supabase_client_provider.dart';
import 'package:family_finance/features/onboarding/onboarding_repository.dart';
import 'package:family_finance/features/sms_automation/iphone_shortcut_screen.dart';
import 'package:family_finance/features/sms_automation/sms_automation_models.dart';
import 'package:family_finance/features/sms_automation/sms_automation_repository.dart';
import 'package:family_finance/features/transactions/transactions_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  test('SmsWebhookConfig formats personal webhook URL cleanly', () {
    const SmsWebhookConfig cfg = SmsWebhookConfig(
      token: 'ff_sms_abc123',
      autoPost: false,
    );
    expect(
      cfg.webhookUrl,
      '$kIphoneSmsWebhookBaseUrl?t=ff_sms_abc123',
    );
  });

  testWidgets('IphoneShortcutScreen renders Option 1 cleanly at 360px with pending SMS', (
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

    const SmsWebhookConfig cfg = SmsWebhookConfig(
      token: 'ff_sms_test_token_99',
      autoPost: false,
    );

    final List<PendingSmsEntry> pending = <PendingSmsEntry>[
      PendingSmsEntry(
        id: 'sms_1',
        familyId: 'fam_1',
        sender: 'UCB',
        rawMessage: 'Spent BDT 1250 at LAZZ PHARMA',
        txKind: TxKind.expense,
        amountPaisa: 125000,
        description: 'LAZZ PHARMA',
        entryDate: DateTime(2026, 12, 20),
      ),
    ];

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          localCacheServiceProvider.overrideWithValue(cache),
          currentMembershipProvider.overrideWith((Ref ref) async => ctx),
          familyLedgerMetadataProvider.overrideWith(
            (Ref ref) async => FamilyLedgerMetadata(
              accounts: const <FamilyAccount>[],
              members: <FamilyMember>[ctx.member],
              maxLockedMonthEnd: null,
            ),
          ),
          smsWebhookConfigProvider.overrideWith((Ref ref) async => cfg),
          pendingCloudSmsProvider.overrideWith((Ref ref) async => pending),
        ],
        child: const MaterialApp(
          home: IphoneShortcutScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('iphone_shortcut_hero')), findsOneWidget);
    expect(find.byKey(const Key('iphone_copy_url_btn')), findsOneWidget);
    expect(find.byKey(const Key('iphone_test_sms_btn')), findsOneWidget);
    expect(find.text('bKash'), findsOneWidget);
  });
}
