import 'package:family_finance/core/l10n/app_strings.dart';
import 'package:family_finance/core/models/accounting_models.dart';
import 'package:family_finance/features/transactions/smart_entry_parser.dart';
import 'package:family_finance/features/transactions/widgets/smart_entry_pill_bar.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  final List<FamilyAccount> sampleAccounts = <FamilyAccount>[
    const FamilyAccount(
      id: 'acc-brac',
      name: 'Brac Bank--Rokibul',
      accountType: AccountType.asset,
      subtype: AccountSubtype.bank,
      balancePaisa: 50000000,
    ),
    const FamilyAccount(
      id: 'acc-bkash',
      name: 'Bkash Rokibul',
      accountType: AccountType.asset,
      subtype: AccountSubtype.mfs,
      balancePaisa: 500000,
    ),
    const FamilyAccount(
      id: 'acc-cash',
      name: 'Cash- Rabbi',
      accountType: AccountType.asset,
      subtype: AccountSubtype.cash,
      balancePaisa: 120000,
    ),
    const FamilyAccount(
      id: 'acc-ucb',
      name: 'UCB ক্রেডিট কার্ড',
      accountType: AccountType.liability,
      subtype: AccountSubtype.creditCard,
      balancePaisa: 6900000,
    ),
    const FamilyAccount(
      id: 'cat-bazar',
      name: 'কাঁচাবাজার (সবজি, মাছ, মাংস)',
      accountType: AccountType.expense,
      subtype: AccountSubtype.category,
      balancePaisa: 0,
    ),
    const FamilyAccount(
      id: 'cat-electric',
      name: 'বিদ্যুৎ বিল',
      accountType: AccountType.expense,
      subtype: AccountSubtype.category,
      balancePaisa: 0,
    ),
    const FamilyAccount(
      id: 'cat-salary',
      name: 'বেতন ও ভাতা',
      accountType: AccountType.income,
      subtype: AccountSubtype.category,
      balancePaisa: 0,
    ),
  ];

  final DateTime fixedNow = DateTime(2026, 12, 20, 15, 30);

  group('SmartEntryParser', () {
    test('parses Bengali voice expense with amount, category, account, and today', () {
      final SmartParsedEntry parsed = SmartEntryParser.parse(
        'আজ ৪৫০ টাকা কাঁচাবাজার করেছি ক্যাশ থেকে',
        accounts: sampleAccounts,
        now: fixedNow,
      );

      expect(parsed.txKind, TxKind.expense);
      expect(parsed.amountPaisa, 45000);
      expect(parsed.category?.id, 'cat-bazar');
      expect(parsed.fromAccount?.id, 'acc-cash');
      expect(parsed.entryDate, DateTime(2026, 12, 20));
    });

    test('parses Bengali yesterday utility bill from bKash', () {
      final SmartParsedEntry parsed = SmartEntryParser.parse(
        'গতকাল বিকাশ থেকে ১২০০ টাকা বিদ্যুৎ বিল দিয়েছি',
        accounts: sampleAccounts,
        now: fixedNow,
      );

      expect(parsed.txKind, TxKind.expense);
      expect(parsed.amountPaisa, 120000);
      expect(parsed.category?.id, 'cat-electric');
      expect(parsed.fromAccount?.id, 'acc-bkash');
      expect(parsed.entryDate, DateTime(2026, 12, 19));
    });

    test('parses Bengali salary income into Brac Bank', () {
      final SmartParsedEntry parsed = SmartEntryParser.parse(
        '৫০০০০ টাকা বেতন পেলাম ব্র্যাক ব্যাংকে',
        accounts: sampleAccounts,
        now: fixedNow,
      );

      expect(parsed.txKind, TxKind.income);
      expect(parsed.amountPaisa, 5000000);
      expect(parsed.category?.id, 'cat-salary');
      expect(parsed.toAccount?.id, 'acc-brac');
    });

    test('parses bKash Cash Out SMS with transfer fee and ignores Balance & phone', () {
      final SmartParsedEntry parsed = SmartEntryParser.parse(
        'Cash Out Tk 5,000.00 to 01712345678 successful. Fee Tk 92.50. Balance Tk 4,200.00. TrxID ABC123 (bKash)',
        accounts: sampleAccounts,
        now: fixedNow,
      );

      expect(parsed.isSms, isTrue);
      expect(parsed.txKind, TxKind.transfer);
      expect(parsed.amountPaisa, 500000);
      expect(parsed.feePaisa, 9250);
      expect(parsed.fromAccount?.id, 'acc-bkash');
      expect(parsed.toAccount?.id, 'acc-cash');
    });

    test('parses UCB Credit Card POS SMS with merchant, date, and category', () {
      final SmartParsedEntry parsed = SmartEntryParser.parse(
        'Your UCB Card **4521 spent BDT 1,470.00 at SHWAPNO on 20-Dec-26.',
        accounts: sampleAccounts,
        now: fixedNow,
      );

      expect(parsed.isSms, isTrue);
      expect(parsed.txKind, TxKind.expense);
      expect(parsed.amountPaisa, 147000);
      expect(parsed.fromAccount?.id, 'acc-ucb');
      expect(parsed.category?.id, 'cat-bazar');
      expect(parsed.entryDate, DateTime(2026, 12, 20));
      expect(parsed.note, 'SHWAPNO');
    });
  });

  testWidgets(
    'SmartEntryPillBar renders at 360px without overflow and auto-fills from pasted SMS',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      SmartParsedEntry? captured;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(16),
              child: SmartEntryPillBar(
                accounts: sampleAccounts,
                locale: AppLocale.bn,
                currencySymbol: '৳',
                onParsed: (SmartParsedEntry p) => captured = p,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('smart_voice_entry_btn')), findsOneWidget);
      expect(find.byKey(const Key('smart_sms_paste_btn')), findsOneWidget);

      // Tap SMS Paste (empty clipboard in test) -> opens manual paste box.
      await tester.tap(find.byKey(const Key('smart_sms_paste_btn')));
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('smart_manual_input_field')), findsOneWidget);
      await tester.enterText(
        find.byKey(const Key('smart_manual_input_field')),
        'Your UCB Card **4521 spent BDT 1,470.00 at SHWAPNO on 20-Dec-26.',
      );
      await tester.tap(find.byKey(const Key('smart_parse_submit_btn')));
      await tester.pumpAndSettle();

      expect(captured, isNotNull);
      expect(captured!.amountPaisa, 147000);
      expect(captured!.fromAccount?.id, 'acc-ucb');
      expect(captured!.category?.id, 'cat-bazar');
      expect(tester.takeException(), isNull);
    },
  );
}
