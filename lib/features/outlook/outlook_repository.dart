import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/supabase/supabase_client_provider.dart';
import '../credit_cards/credit_card_emi_repository.dart';
import '../credit_cards/credit_card_repository.dart';
import '../dashboard/dashboard_provider.dart';
import '../dues/dues_repository.dart';
import '../loans/loan_repository.dart';
import '../onboarding/onboarding_repository.dart';
import '../recurring/recurring_bill_repository.dart';
import '../settings/member_limits_screen.dart' show currentYearMonth;
import '../transactions/transactions_repository.dart';
import 'outlook_models.dart';

abstract class OutlookRepository {
  /// `null` when there is no server to ask.
  Future<OutlookInputs?> inputs(String familyId, DateTime today);

  /// Head of the family only.
  Future<void> saveSettings(String familyId, OutlookSettings settings);
}

class SupabaseOutlookRepository implements OutlookRepository {
  SupabaseOutlookRepository(this._client);

  final SupabaseClient? _client;

  @override
  Future<OutlookInputs?> inputs(String familyId, DateTime today) async {
    final SupabaseClient? c = _client;
    if (c == null) {
      return null;
    }
    final dynamic raw = await c.rpc(
      'get_outlook_inputs',
      params: <String, dynamic>{
        'p_family_id': familyId,
        'p_today': formatSqlDate(today),
      },
    );
    return OutlookInputs.fromJson(Map<String, dynamic>.from(raw as Map));
  }

  @override
  Future<void> saveSettings(String familyId, OutlookSettings s) async {
    final SupabaseClient? c = _client;
    if (c == null) {
      throw StateError('SUPABASE_NOT_CONFIGURED');
    }
    await c.rpc(
      'save_outlook_settings',
      params: <String, dynamic>{
        'p_family_id': familyId,
        'p_monthly_income_paisa': s.monthlyIncomePaisa,
        'p_target_months': s.targetMonths,
        'p_monthly_need_paisa': s.monthlyNeedPaisa,
        'p_fund_account_ids': s.fundAccountIds?.toList(),
      },
    );
  }
}

/// For the offline demo build and widget tests.
class InMemoryOutlookRepository implements OutlookRepository {
  InMemoryOutlookRepository(this.current);

  OutlookInputs current;

  @override
  Future<OutlookInputs?> inputs(String familyId, DateTime today) async =>
      current;

  @override
  Future<void> saveSettings(String familyId, OutlookSettings settings) async {
    current = current.withSettings(settings);
  }
}

final Provider<OutlookRepository> outlookRepositoryProvider =
    Provider<OutlookRepository>(
      (Ref ref) => SupabaseOutlookRepository(ref.watch(supabaseClientProvider)),
    );

/// All data for the outlook, or `null` without a family or server. Fails as a
/// whole when any part cannot be loaded.
final FutureProvider<OutlookData?> outlookProvider =
    FutureProvider<OutlookData?>((Ref ref) async {
      final ActiveFamilyContext? membership = await ref.watch(
        currentMembershipProvider.future,
      );
      if (membership == null) {
        return null;
      }
      // Every saved entry reloads the dashboard; follow it.
      ref.watch(dashboardSummaryProvider(currentYearMonth()));
      final OutlookInputs? inputs = await ref
          .watch(outlookRepositoryProvider)
          .inputs(membership.family.id, DateTime.now());
      if (inputs == null) {
        return null;
      }
      final (meta, bills, loans, cards, emis, dues) = await (
        ref.watch(familyLedgerMetadataProvider.future),
        ref.watch(recurringBillsProvider.future),
        ref.watch(loansProvider.future),
        ref.watch(creditCardsProvider.future),
        ref.watch(creditCardEmisProvider.future),
        ref.watch(duesProvider.future),
      ).wait;
      return OutlookData(
        inputs: inputs,
        accounts: meta.accounts,
        bills: bills,
        loans: loans,
        cards: cards,
        emis: emis,
        dues: dues.contacts,
      );
    }, retry: (int _, Object _) => null);
