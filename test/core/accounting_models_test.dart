import 'package:flutter_test/flutter_test.dart';

import 'package:family_finance/core/models/accounting_models.dart';

void main() {
  group('Domain enums', () {
    test('round-trip all SQL enum values accurately', () {
      for (final value in MemberRole.values) {
        expect(MemberRole.fromDb(value.dbValue), value);
      }
      for (final value in AccountType.values) {
        expect(AccountType.fromDb(value.dbValue), value);
      }
      for (final value in AccountSubtype.values) {
        expect(AccountSubtype.fromDb(value.dbValue), value);
      }
      for (final value in TxKind.values) {
        expect(TxKind.fromDb(value.dbValue), value);
      }
      for (final value in TransferSubtype.values) {
        expect(TransferSubtype.fromDb(value.dbValue), value);
      }
      for (final value in EntryStatus.values) {
        expect(EntryStatus.fromDb(value.dbValue), value);
      }

      expect(() => MemberRole.fromDb('UNKNOWN'), throwsArgumentError);
      expect(() => AccountType.fromDb('UNKNOWN'), throwsArgumentError);
      expect(() => AccountSubtype.fromDb('UNKNOWN'), throwsArgumentError);
      expect(() => TxKind.fromDb('UNKNOWN'), throwsArgumentError);
      expect(() => TransferSubtype.fromDb('UNKNOWN'), throwsArgumentError);
      expect(() => EntryStatus.fromDb('UNKNOWN'), throwsArgumentError);
    });
  });

  group('BalanceSheetSnapshot', () {
    test('verifies Assets == Liabilities + Equity and computes net worth', () {
      const balanced = BalanceSheetSnapshot(
        totalAssetsPaisa: 124500000,
        totalLiabilitiesPaisa: 20000000,
        totalEquityPaisa: 104500000,
        accounts: [],
      );
      expect(balanced.isBalanced, isTrue);
      expect(balanced.netWorthPaisa, 104500000);

      const unbalanced = BalanceSheetSnapshot(
        totalAssetsPaisa: 124500000,
        totalLiabilitiesPaisa: 20000000,
        totalEquityPaisa: 104499999,
        accounts: [],
      );
      expect(unbalanced.isBalanced, isFalse);

      final roundTripped = BalanceSheetSnapshot.fromJson(balanced.toJson());
      expect(roundTripped, balanced);
    });
  });

  group('Supabase JSONB parity', () {
    test('Family and FamilyMember round-trip from SQL row JSON', () {
      final familyJson = <String, dynamic>{
        'id': '11111111-1111-1111-1111-111111111111',
        'name': 'রহমান পরিবার',
        'currency_code': 'BDT',
        'currency_symbol': '৳',
        'created_by': '22222222-2222-2222-2222-222222222222',
        'created_at': '2026-12-01T10:00:00Z',
      };
      final family = Family.fromJson(familyJson);
      expect(family.name, 'রহমান পরিবার');
      expect(family.currencyCode, 'BDT');
      expect(family.currencySymbol, '৳');
      expect(Family.fromJson(family.toJson()), family);

      final memberJson = <String, dynamic>{
        'id': '33333333-3333-3333-3333-333333333333',
        'family_id': '11111111-1111-1111-1111-111111111111',
        'user_id': '22222222-2222-2222-2222-222222222222',
        'display_name': 'রকিব',
        'role': 'HEAD',
        'is_active': true,
        'joined_at': '2026-12-01T10:00:00Z',
      };
      final member = FamilyMember.fromJson(memberJson);
      expect(member.role, MemberRole.head);
      expect(member.isHead, isTrue);
      expect(FamilyMember.fromJson(member.toJson()), member);
    });

    test('DashboardSummary matches get_dashboard_summary JSONB keys', () {
      final rpcPayload = <String, dynamic>{
        'year_month': '2026-12',
        'total_assets_paisa': 144500000,
        'total_liabilities_paisa': 20000000,
        'net_worth_paisa': 124500000,
        'prev_month_net_worth_paisa': 110000000,
        'month_income_paisa': 9500000,
        'month_expense_paisa': 5200000,
        'month_surplus_paisa': 4300000,
        'accounts': [
          {
            'id': 'acc-1',
            'name': 'ব্যাংক অ্যাকাউন্ট',
            'account_type': 'ASSET',
            'subtype': 'BANK',
            'owner_member_id': null,
            'owner_display_name': null,
            'owner_is_active': true,
            'is_archived': false,
            'balance_paisa': 18000000,
          },
          {
            'id': 'acc-2',
            'name': 'হাতের টাকা - প্রাক্তন',
            'account_type': 'ASSET',
            'subtype': 'CASH',
            'owner_member_id': 'mem-2',
            'owner_display_name': 'করিম',
            'owner_is_active': false,
            'is_archived': false,
            'balance_paisa': 500000,
          },
        ],
        'spending_by_category': [
          {
            'account_id': 'cat-1',
            'name': 'বাজার ও খাবার (Groceries & Food)',
            'amount_paisa': 3200000,
          },
        ],
        'recent_entries': [
          {
            'id': 'je-1',
            'entry_date': '2026-12-03',
            'tx_kind': 'TRANSFER',
            'transfer_subtype': 'MEMBER_TRANSFER',
            'description': 'হাতখরচ',
            'amount_paisa': 1000000,
            'primary_account_name': 'ব্যাংক অ্যাকাউন্ট',
            'secondary_account_name': 'হাতের টাকা - স্ত্রী',
            'attributed_member_id': 'mem-1',
            'attributed_member_name': 'রকিব',
            'created_by_member_id': 'mem-1',
            'created_at': '2026-12-03T12:30:00Z',
          },
        ],
      };

      final summary = DashboardSummary.fromJson(rpcPayload);
      expect(summary.yearMonth, '2026-12');
      expect(summary.netWorthPaisa, 124500000);
      expect(summary.accounts.length, 2);
      expect(summary.accounts.first.isJoint, isTrue);
      expect(summary.accounts.first.isSystem, isFalse);
      expect(summary.accounts[1].ownerIsActive, isFalse);
      expect(summary.spendingByCategory.single.amountPaisa, 3200000);
      expect(
        summary.recentEntries.single.transferSubtype,
        TransferSubtype.memberTransfer,
      );
      expect(summary.recentEntries.single.status, EntryStatus.posted);

      final roundTripped = DashboardSummary.fromJson(summary.toJson());
      expect(roundTripped, summary);
    });

    test('MonthlyReportData matches get_monthly_report JSONB keys', () {
      final rpcPayload = <String, dynamic>{
        'year_month': '2026-12',
        'is_locked': true,
        'month_income_paisa': 9500000,
        'month_expense_paisa': 5200000,
        'month_surplus_paisa': 4300000,
        'prev_net_worth_paisa': 110000000,
        'end_total_assets_paisa': 144500000,
        'end_total_liabilities_paisa': 20000000,
        'end_total_equity_paisa': 124500000,
        'end_net_worth_paisa': 124500000,
        'is_balanced': true,
        'income_by_category': [
          {
            'account_id': 'inc-1',
            'name': 'বেতন (Salary)',
            'amount_paisa': 9500000,
          },
        ],
        'spent_expense_categories': [
          {
            'account_id': 'exp-1',
            'name': 'বাজার ও খাবার (Groceries & Food)',
            'amount_paisa': 5200000,
          },
        ],
        'unspent_expense_categories': [
          {
            'account_id': 'exp-2',
            'name': 'শিক্ষা (Education)',
          },
        ],
        'member_summary': [
          {
            'member_id': 'mem-1',
            'display_name': 'রকিব',
            'is_active': true,
            'income_paisa': 9500000,
            'expense_paisa': 3700000,
            'internal_transfer_sent_paisa': 1000000,
            'internal_transfer_received_paisa': 0,
          },
          {
            'member_id': 'mem-2',
            'display_name': 'সুমাইয়া',
            'is_active': false,
            'income_paisa': 0,
            'expense_paisa': 1500000,
            'internal_transfer_sent_paisa': 0,
            'internal_transfer_received_paisa': 1000000,
          },
        ],
        'balance_sheet_accounts': [
          {
            'id': 'acc-2',
            'name': 'হাতের টাকা - সুমাইয়া',
            'account_type': 'ASSET',
            'subtype': 'CASH',
            'owner_member_id': 'mem-2',
            'owner_display_name': 'সুমাইয়া',
            'owner_is_active': false,
            'balance_paisa': 500000,
          },
        ],
        'six_month_trend': [
          {
            'year_month': '2026-07',
            'income_paisa': 8000000,
            'expense_paisa': 4000000,
            'net_worth_paisa': 90000000,
          },
          {
            'year_month': '2026-12',
            'income_paisa': 9500000,
            'expense_paisa': 5200000,
            'net_worth_paisa': 124500000,
          },
        ],
      };

      final report = MonthlyReportData.fromJson(rpcPayload);
      expect(report.isLocked, isTrue);
      expect(report.unspentExpenseCategories.single.name, 'শিক্ষা (Education)');
      expect(report.memberSummary[1].internalTransferReceivedPaisa, 1000000);
      expect(report.balanceSheet.isBalanced, isTrue);
      expect(report.balanceSheet.netWorthPaisa, 124500000);
      expect(report.balanceSheet.accounts.single.ownerIsActive, isFalse);
      expect(report.balanceSheet.accounts.single.isArchived, isFalse);
      expect(report.sixMonthTrend.length, 2);

      final roundTripped = MonthlyReportData.fromJson(report.toJson());
      expect(roundTripped, report);
    });
  });
}
