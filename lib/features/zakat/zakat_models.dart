import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../../core/models/accounting_models.dart';

/// Standard Islamic Nisab basis.
///
/// Silver (52.5 vori / tola) is the recommended default in Bangladesh & South
/// Asia as it benefits the poor and covers mixed cash/savings/gold wealth.
enum NisabStandard {
  silver('SILVER'),
  gold('GOLD');

  const NisabStandard(this.dbValue);
  final String dbValue;

  static NisabStandard fromDb(String? raw) {
    if ((raw ?? '').toUpperCase() == 'GOLD') {
      return NisabStandard.gold;
    }
    return NisabStandard.silver;
  }
}

/// Default Nisab quantities in Bangladeshi vori (tola).
const double kSilverNisabVori = 52.5;
const double kGoldNisabVori = 7.5;

/// Sensible default Bangladesh market rates (in paisa per vori) editable by user.
const int kDefaultSilverRatePerVoriPaisa = 220000; // ৳2,200 / vori
const int kDefaultGoldRatePerVoriPaisa = 14000000; // ৳1,40,000 / vori

/// A single recorded Zakat disbursement for the selected year.
@immutable
class ZakatPaymentRecord {
  const ZakatPaymentRecord({
    required this.id,
    required this.amountPaisa,
    required this.paidDate,
    required this.recipient,
    this.accountName = '',
    this.entryId,
  });

  final String id;
  final int amountPaisa;
  final DateTime paidDate;
  final String recipient;
  final String accountName;
  final String? entryId;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'amount_paisa': amountPaisa,
        'paid_date': paidDate.toIso8601String(),
        'recipient': recipient,
        'account_name': accountName,
        'entry_id': entryId,
      };

  factory ZakatPaymentRecord.fromJson(Map<String, dynamic> json) {
    return ZakatPaymentRecord(
      id: (json['id'] as String?) ?? '',
      amountPaisa: (json['amount_paisa'] as num?)?.toInt() ?? 0,
      paidDate: DateTime.tryParse((json['paid_date'] as String?) ?? '') ??
          DateTime.now(),
      recipient: (json['recipient'] as String?) ?? '',
      accountName: (json['account_name'] as String?) ?? '',
      entryId: json['entry_id'] as String?,
    );
  }
}

/// Persisted per-family, per-year Zakat configuration and payment log.
@immutable
class ZakatConfig {
  const ZakatConfig({
    required this.year,
    this.nisabStandard = NisabStandard.silver,
    this.silverRatePerVoriPaisa = kDefaultSilverRatePerVoriPaisa,
    this.goldRatePerVoriPaisa = kDefaultGoldRatePerVoriPaisa,
    this.goldVori = 0.0,
    this.silverVori = 0.0,
    this.businessInventoryPaisa = 0,
    this.excludedAccountIds = const <String>{},
    this.payments = const <ZakatPaymentRecord>[],
  });

  final int year;
  final NisabStandard nisabStandard;
  final int silverRatePerVoriPaisa;
  final int goldRatePerVoriPaisa;
  final double goldVori;
  final double silverVori;
  final int businessInventoryPaisa;
  final Set<String> excludedAccountIds;
  final List<ZakatPaymentRecord> payments;

  int get goldValuePaisa =>
      goldVori <= 0 ? 0 : (goldVori * goldRatePerVoriPaisa).round();

  int get silverValuePaisa =>
      silverVori <= 0 ? 0 : (silverVori * silverRatePerVoriPaisa).round();

  int get nisabThresholdPaisa {
    if (nisabStandard == NisabStandard.gold) {
      return (kGoldNisabVori * goldRatePerVoriPaisa).round();
    }
    return (kSilverNisabVori * silverRatePerVoriPaisa).round();
  }

  ZakatConfig copyWith({
    int? year,
    NisabStandard? nisabStandard,
    int? silverRatePerVoriPaisa,
    int? goldRatePerVoriPaisa,
    double? goldVori,
    double? silverVori,
    int? businessInventoryPaisa,
    Set<String>? excludedAccountIds,
    List<ZakatPaymentRecord>? payments,
  }) {
    return ZakatConfig(
      year: year ?? this.year,
      nisabStandard: nisabStandard ?? this.nisabStandard,
      silverRatePerVoriPaisa:
          silverRatePerVoriPaisa ?? this.silverRatePerVoriPaisa,
      goldRatePerVoriPaisa: goldRatePerVoriPaisa ?? this.goldRatePerVoriPaisa,
      goldVori: goldVori ?? this.goldVori,
      silverVori: silverVori ?? this.silverVori,
      businessInventoryPaisa:
          businessInventoryPaisa ?? this.businessInventoryPaisa,
      excludedAccountIds: excludedAccountIds ?? this.excludedAccountIds,
      payments: payments ?? this.payments,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'year': year,
        'nisab_standard': nisabStandard.dbValue,
        'silver_rate_per_vori_paisa': silverRatePerVoriPaisa,
        'gold_rate_per_vori_paisa': goldRatePerVoriPaisa,
        'gold_vori': goldVori,
        'silver_vori': silverVori,
        'business_inventory_paisa': businessInventoryPaisa,
        'excluded_account_ids': excludedAccountIds.toList(),
        'payments': payments.map((ZakatPaymentRecord p) => p.toJson()).toList(),
      };

  String toJsonString() => jsonEncode(toJson());

  factory ZakatConfig.fromJson(Map<String, dynamic> json, {int? fallbackYear}) {
    final List<dynamic> rawExcluded =
        (json['excluded_account_ids'] as List<dynamic>?) ?? const <dynamic>[];
    final List<dynamic> rawPayments =
        (json['payments'] as List<dynamic>?) ?? const <dynamic>[];
    return ZakatConfig(
      year: (json['year'] as num?)?.toInt() ??
          fallbackYear ??
          DateTime.now().year,
      nisabStandard: NisabStandard.fromDb(json['nisab_standard'] as String?),
      silverRatePerVoriPaisa:
          (json['silver_rate_per_vori_paisa'] as num?)?.toInt() ??
              kDefaultSilverRatePerVoriPaisa,
      goldRatePerVoriPaisa:
          (json['gold_rate_per_vori_paisa'] as num?)?.toInt() ??
              kDefaultGoldRatePerVoriPaisa,
      goldVori: (json['gold_vori'] as num?)?.toDouble() ?? 0.0,
      silverVori: (json['silver_vori'] as num?)?.toDouble() ?? 0.0,
      businessInventoryPaisa:
          (json['business_inventory_paisa'] as num?)?.toInt() ?? 0,
      excludedAccountIds:
          rawExcluded.map((dynamic e) => e.toString()).toSet(),
      payments: rawPayments
          .whereType<Map<dynamic, dynamic>>()
          .map(
            (Map<dynamic, dynamic> m) =>
                ZakatPaymentRecord.fromJson(Map<String, dynamic>.from(m)),
          )
          .toList(growable: false),
    );
  }

  static ZakatConfig? tryFromJsonString(String? raw, {int? fallbackYear}) {
    if (raw == null || raw.trim().isEmpty) return null;
    try {
      final dynamic decoded = jsonDecode(raw);
      if (decoded is Map<dynamic, dynamic>) {
        return ZakatConfig.fromJson(
          Map<String, dynamic>.from(decoded),
          fallbackYear: fallbackYear,
        );
      }
    } catch (_) {
      return null;
    }
    return null;
  }
}

/// Complete calculated Zakat summary derived from live ledger accounts + [ZakatConfig].
@immutable
class ZakatSummary {
  const ZakatSummary({
    required this.config,
    required this.liquidAccounts,
    required this.savingsAccounts,
    required this.receivableAccounts,
    required this.preciousMetalAccounts,
    required this.zakatableLandAccounts,
    required this.liabilityAccounts,
    required this.fixedAssetCount,
    required this.liquidTotalPaisa,
    required this.savingsTotalPaisa,
    required this.receivablesTotalPaisa,
    required this.trackedMetalsTotalPaisa,
    required this.zakatableLandTotalPaisa,
    required this.goldValuePaisa,
    required this.silverValuePaisa,
    required this.businessInventoryPaisa,
    required this.totalZakatableAssetsPaisa,
    required this.totalDeductibleLiabilitiesPaisa,
    required this.netZakatableWealthPaisa,
    required this.nisabThresholdPaisa,
    required this.isZakatDue,
    required this.zakatPayablePaisa,
    required this.paidPaisa,
    required this.remainingPaisa,
  });

  final ZakatConfig config;
  final List<FamilyAccount> liquidAccounts;
  final List<FamilyAccount> savingsAccounts;
  final List<FamilyAccount> receivableAccounts;
  final List<FamilyAccount> preciousMetalAccounts;
  final List<FamilyAccount> zakatableLandAccounts;
  final List<FamilyAccount> liabilityAccounts;
  final int fixedAssetCount;

  final int liquidTotalPaisa;
  final int savingsTotalPaisa;
  final int receivablesTotalPaisa;
  final int trackedMetalsTotalPaisa;
  final int zakatableLandTotalPaisa;
  final int goldValuePaisa;
  final int silverValuePaisa;
  final int businessInventoryPaisa;
  final int totalZakatableAssetsPaisa;
  final int totalDeductibleLiabilitiesPaisa;
  final int netZakatableWealthPaisa;
  final int nisabThresholdPaisa;
  final bool isZakatDue;
  final int zakatPayablePaisa;
  final int paidPaisa;
  final int remainingPaisa;

  int get preciousMetalsTotalPaisa => goldValuePaisa + silverValuePaisa;

  double get paidProgress => zakatPayablePaisa <= 0
      ? 0.0
      : (paidPaisa / zakatPayablePaisa).clamp(0.0, 1.0);

  /// Computes a [ZakatSummary] from live [accounts] and [config].
  factory ZakatSummary.calculate({
    required List<FamilyAccount> accounts,
    required ZakatConfig config,
    Set<String> zakatableLandAccountIds = const <String>{},
  }) {
    final List<FamilyAccount> liquid = <FamilyAccount>[];
    final List<FamilyAccount> savings = <FamilyAccount>[];
    final List<FamilyAccount> receivables = <FamilyAccount>[];
    final List<FamilyAccount> preciousMetals = <FamilyAccount>[];
    final List<FamilyAccount> zakatableLands = <FamilyAccount>[];
    final List<FamilyAccount> liabilities = <FamilyAccount>[];
    int fixedCount = 0;

    for (final FamilyAccount acc in accounts) {
      if (acc.isArchived || acc.isSystem) continue;

      if (acc.accountType == AccountType.asset) {
        switch (acc.subtype) {
          case AccountSubtype.cash:
          case AccountSubtype.bank:
          case AccountSubtype.mfs:
            if (acc.balancePaisa > 0) liquid.add(acc);
          case AccountSubtype.savings:
            if (acc.balancePaisa > 0) savings.add(acc);
          case AccountSubtype.receivable:
            if (acc.balancePaisa > 0) receivables.add(acc);
          case AccountSubtype.preciousMetal:
            if (acc.balancePaisa > 0) preciousMetals.add(acc);
          case AccountSubtype.landProperty:
            if (acc.balancePaisa > 0) {
              if (zakatableLandAccountIds.contains(acc.id)) {
                zakatableLands.add(acc);
              } else {
                fixedCount++;
              }
            }
          case AccountSubtype.fixedAsset:
            if (acc.balancePaisa > 0) fixedCount++;
          case AccountSubtype.loan:
          case AccountSubtype.creditCard:
          case AccountSubtype.payable:
          case AccountSubtype.depositHeld:
          case AccountSubtype.systemEquity:
          case AccountSubtype.category:
            break;
        }
      } else if (acc.accountType == AccountType.liability) {
        switch (acc.subtype) {
          case AccountSubtype.creditCard:
          case AccountSubtype.loan:
          case AccountSubtype.payable:
          case AccountSubtype.depositHeld:
            if (acc.balancePaisa > 0) liabilities.add(acc);
          case AccountSubtype.cash:
          case AccountSubtype.bank:
          case AccountSubtype.mfs:
          case AccountSubtype.savings:
          case AccountSubtype.fixedAsset:
          case AccountSubtype.preciousMetal:
          case AccountSubtype.landProperty:
          case AccountSubtype.receivable:
          case AccountSubtype.systemEquity:
          case AccountSubtype.category:
            break;
        }
      }
    }

    int sumIncluded(List<FamilyAccount> list) {
      int total = 0;
      for (final FamilyAccount acc in list) {
        if (!config.excludedAccountIds.contains(acc.id)) {
          total += acc.balancePaisa;
        }
      }
      return total;
    }

    final int liquidTotal = sumIncluded(liquid);
    final int savingsTotal = sumIncluded(savings);
    final int receivablesTotal = sumIncluded(receivables);
    final int trackedMetalsTotal = sumIncluded(preciousMetals);
    final int zakatableLandTotal = sumIncluded(zakatableLands);
    final int liabilitiesTotal = sumIncluded(liabilities);

    final int goldVal = config.goldValuePaisa;
    final int silverVal = config.silverValuePaisa;
    final int businessInv =
        config.businessInventoryPaisa < 0 ? 0 : config.businessInventoryPaisa;

    final int totalAssets = liquidTotal +
        savingsTotal +
        receivablesTotal +
        trackedMetalsTotal +
        zakatableLandTotal +
        goldVal +
        silverVal +
        businessInv;

    final int netWealth =
        totalAssets > liabilitiesTotal ? totalAssets - liabilitiesTotal : 0;

    final int nisab = config.nisabThresholdPaisa;
    final bool isDue = nisab > 0 && netWealth >= nisab;

    // Exact 2.5% (25 / 1000) with half-up integer rounding in paisa.
    final int payable = isDue ? ((netWealth * 25) + 500) ~/ 1000 : 0;

    int paid = 0;
    for (final ZakatPaymentRecord p in config.payments) {
      if (p.amountPaisa > 0) paid += p.amountPaisa;
    }
    final int remaining = payable > paid ? payable - paid : 0;

    return ZakatSummary(
      config: config,
      liquidAccounts: List<FamilyAccount>.unmodifiable(liquid),
      savingsAccounts: List<FamilyAccount>.unmodifiable(savings),
      receivableAccounts: List<FamilyAccount>.unmodifiable(receivables),
      preciousMetalAccounts: List<FamilyAccount>.unmodifiable(preciousMetals),
      zakatableLandAccounts: List<FamilyAccount>.unmodifiable(zakatableLands),
      liabilityAccounts: List<FamilyAccount>.unmodifiable(liabilities),
      fixedAssetCount: fixedCount,
      liquidTotalPaisa: liquidTotal,
      savingsTotalPaisa: savingsTotal,
      receivablesTotalPaisa: receivablesTotal,
      trackedMetalsTotalPaisa: trackedMetalsTotal,
      zakatableLandTotalPaisa: zakatableLandTotal,
      goldValuePaisa: goldVal,
      silverValuePaisa: silverVal,
      businessInventoryPaisa: businessInv,
      totalZakatableAssetsPaisa: totalAssets,
      totalDeductibleLiabilitiesPaisa: liabilitiesTotal,
      netZakatableWealthPaisa: netWealth,
      nisabThresholdPaisa: nisab,
      isZakatDue: isDue,
      zakatPayablePaisa: payable,
      paidPaisa: paid,
      remainingPaisa: remaining,
    );
  }
}
