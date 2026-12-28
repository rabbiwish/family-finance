import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/supabase/supabase_client_provider.dart';
import '../onboarding/onboarding_repository.dart';
import 'tax_models.dart';

abstract class TaxRepository {
  Future<TaxInputs> inputs(String familyId, String memberId, int incomeYear);

  Future<void> save(
    String familyId,
    String memberId,
    int incomeYear,
    TaxWorksheet worksheet,
  );
}

class SupabaseTaxRepository implements TaxRepository {
  SupabaseTaxRepository(this._client);

  final SupabaseClient? _client;

  SupabaseClient _require() =>
      _client ?? (throw StateError('SUPABASE_NOT_CONFIGURED'));

  @override
  Future<TaxInputs> inputs(
    String familyId,
    String memberId,
    int incomeYear,
  ) async => TaxInputs.fromJson(
    Map<String, dynamic>.from(
      await _require().rpc(
            'get_tax_inputs',
            params: <String, dynamic>{
              'p_family_id': familyId,
              'p_member_id': memberId,
              'p_income_year': incomeYear,
            },
          )
          as Map,
    ),
  );

  @override
  Future<void> save(
    String familyId,
    String memberId,
    int incomeYear,
    TaxWorksheet worksheet,
  ) async {
    await _require().rpc(
      'save_tax_worksheet',
      params: <String, dynamic>{
        'p_family_id': familyId,
        'p_member_id': memberId,
        'p_income_year': incomeYear,
        'p_data': worksheet.toJson(),
      },
    );
  }
}

/// For the offline demo build and widget tests.
class InMemoryTaxRepository implements TaxRepository {
  InMemoryTaxRepository(this.current);

  TaxInputs current;

  @override
  Future<TaxInputs> inputs(
    String familyId,
    String memberId,
    int incomeYear,
  ) async => current;

  @override
  Future<void> save(
    String familyId,
    String memberId,
    int incomeYear,
    TaxWorksheet worksheet,
  ) async {
    current = current.withWorksheet(worksheet);
  }
}

/// NBR rates for assessment years 2026-27 and 2027-28, used by the demo and
/// tests. The app itself reads them from the server.
const TaxRules sampleTaxRules = TaxRules(
  limits: <String, int>{
    'GENERAL': 400000,
    'WOMAN_OR_65': 450000,
    'DISABLED_OR_THIRD_GENDER': 525000,
    'WAR_WOUNDED': 550000,
  },
  disabledChildExtra: 50000,
  slabs: <({int? size, int percent})>[
    (size: 300000, percent: 10),
    (size: 400000, percent: 15),
    (size: 500000, percent: 20),
    (size: 2000000, percent: 25),
    (size: null, percent: 30),
  ],
  minTax: 5000,
  minTaxNew: 1000,
  salaryExemptCap: 500000,
  rebateIncomePct: 3,
  rebateInvestmentPct: 10,
  rebateCap: 750000,
  dpsCap: 120000,
  securitiesCap: 500000,
  agricultureExempt: 500000,
  rentHomePct: 25,
  rentShopPct: 30,
  itExempt: true,
);

InMemoryTaxRepository demoTaxRepository() => InMemoryTaxRepository(
  const TaxInputs(
    income: <TaxIncome>[
      TaxIncome(
        accountId: 'demo-salary',
        name: 'মূল মাসিক বেতন',
        group: 'চাকরি ও বেতনভিত্তিক আয়',
        paisa: 90000000,
      ),
      TaxIncome(
        accountId: 'demo-bank',
        name: 'ব্যাংক সেভিংসের মুনাফা',
        group: 'বিনিয়োগ ও আর্থিক মুনাফা',
        paisa: 1400000,
      ),
      TaxIncome(
        accountId: 'demo-gift',
        name: 'নগদ উপহার',
        group: 'পারিবারিক ও সামাজিক প্রাপ্তি',
        paisa: 1000000,
      ),
    ],
    dpsPaisa: 6000000,
    tdsPaisa: 140000,
    rules: sampleTaxRules,
  ),
);

final Provider<TaxRepository> taxRepositoryProvider = Provider<TaxRepository>(
  (Ref ref) => SupabaseTaxRepository(ref.watch(supabaseClientProvider)),
);

final taxInputsProvider = FutureProvider.autoDispose
    .family<TaxInputs, ({String memberId, int year})>((
      Ref ref,
      ({String memberId, int year}) key,
    ) async {
      final ActiveFamilyContext? m = await ref.watch(
        currentMembershipProvider.future,
      );
      if (m == null) {
        throw StateError('NO_ACTIVE_FAMILY');
      }
      return ref
          .watch(taxRepositoryProvider)
          .inputs(m.family.id, key.memberId, key.year);
    }, retry: (int _, Object _) => null);
