import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../onboarding/onboarding_repository.dart';
import 'zakat_models.dart';

String _storageKey(String familyId, int year) =>
    'zakat_config_v1_${familyId}_$year';

/// Currently selected Zakat calculation year (defaults to current year).
class ZakatYearNotifier extends Notifier<int> {
  @override
  int build() => DateTime.now().year;

  void setYear(int year) {
    state = year.clamp(2020, 2100);
  }
}

final NotifierProvider<ZakatYearNotifier, int> zakatYearProvider =
    NotifierProvider<ZakatYearNotifier, int>(ZakatYearNotifier.new);

/// Persisted [ZakatConfig] notifier backed by [SharedPreferences] per family+year.
class ZakatConfigNotifier extends AsyncNotifier<ZakatConfig> {
  String _familyId = 'default';
  int _year = DateTime.now().year;

  @override
  Future<ZakatConfig> build() async {
    final ActiveFamilyContext? membership =
        await ref.watch(currentMembershipProvider.future);
    _familyId = membership?.family.id ?? 'default';
    _year = ref.watch(zakatYearProvider);

    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      final String? raw = prefs.getString(_storageKey(_familyId, _year));
      final ZakatConfig? parsed =
          ZakatConfig.tryFromJsonString(raw, fallbackYear: _year);
      if (parsed != null) return parsed;
    } catch (_) {
      // Ignore storage errors in tests / restricted environments.
    }
    return ZakatConfig(year: _year);
  }

  Future<void> _save(ZakatConfig updated) async {
    state = AsyncData<ZakatConfig>(updated);
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _storageKey(_familyId, updated.year),
        updated.toJsonString(),
      );
    } catch (_) {
      // Best-effort local persistence.
    }
  }

  ZakatConfig get _current => state.value ?? ZakatConfig(year: _year);

  Future<void> setNisabStandard(NisabStandard standard) async {
    await _save(_current.copyWith(nisabStandard: standard));
  }

  Future<void> updateMetalsAndExtra({
    double? goldVori,
    double? silverVori,
    int? goldRatePerVoriPaisa,
    int? silverRatePerVoriPaisa,
    int? businessInventoryPaisa,
  }) async {
    await _save(
      _current.copyWith(
        goldVori: goldVori,
        silverVori: silverVori,
        goldRatePerVoriPaisa: goldRatePerVoriPaisa,
        silverRatePerVoriPaisa: silverRatePerVoriPaisa,
        businessInventoryPaisa: businessInventoryPaisa,
      ),
    );
  }

  Future<void> toggleAccountInclusion(String accountId) async {
    final Set<String> next = Set<String>.from(_current.excludedAccountIds);
    if (next.contains(accountId)) {
      next.remove(accountId);
    } else {
      next.add(accountId);
    }
    await _save(_current.copyWith(excludedAccountIds: next));
  }

  Future<void> addPayment(ZakatPaymentRecord record) async {
    final List<ZakatPaymentRecord> next = <ZakatPaymentRecord>[
      record,
      ..._current.payments,
    ];
    await _save(_current.copyWith(payments: next));
  }

  Future<void> removePayment(String paymentId) async {
    final List<ZakatPaymentRecord> next = _current.payments
        .where((ZakatPaymentRecord p) => p.id != paymentId)
        .toList(growable: false);
    await _save(_current.copyWith(payments: next));
  }
}

final AsyncNotifierProvider<ZakatConfigNotifier, ZakatConfig>
    zakatConfigProvider =
    AsyncNotifierProvider<ZakatConfigNotifier, ZakatConfig>(
  ZakatConfigNotifier.new,
);
