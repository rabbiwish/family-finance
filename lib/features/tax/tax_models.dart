import 'package:flutter/foundation.dart';

import '../../core/l10n/app_strings.dart';

int _int(Object? v) =>
    v is num ? v.toInt() : int.tryParse(v?.toString() ?? '') ?? 0;

int? _intOrNull(Object? v) => v == null ? null : _int(v);

/// Where an income goes on the tax page.
enum TaxHead {
  salary('চাকরি', 'Salary'),
  rentHome('বাসা ভাড়া', 'House rent'),
  rentShop('দোকান বা অফিস ভাড়া', 'Shop or office rent'),
  rentOther('জমি, গাড়ি বা অন্য ভাড়া', 'Land, vehicle or other rent'),
  business('ব্যবসা বা পেশা', 'Business or profession'),
  agriculture('কৃষি', 'Agriculture'),
  financial('ব্যাংক, সঞ্চয়পত্র, লভ্যাংশ', 'Bank, savings certificates, dividends'),
  other('অন্যান্য', 'Other'),
  itExempt('আইটি বা ফ্রিল্যান্সিং (শর্তে করমুক্ত)', 'IT or freelancing (conditionally exempt)'),
  exempt('করমুক্ত বা আয় নয়', 'Exempt or not income'),
  special('সম্পদ বিক্রির লাভ (আলাদা হার)', 'Gain on selling assets (own rates)');

  const TaxHead(this.bn, this.en);
  final String bn;
  final String en;

  String label(AppStrings s) => s.isBengali ? bn : en;

  /// Heads whose yearly amount can be typed in.
  static const List<TaxHead> typed = <TaxHead>[
    salary,
    rentHome,
    rentShop,
    rentOther,
    business,
    agriculture,
    financial,
    other,
  ];

  static TaxHead? byName(String? n) =>
      values.where((TaxHead h) => h.name == n).firstOrNull;
}

enum TaxPayerType {
  general('GENERAL', 'সাধারণ', 'General'),
  womanOr65('WOMAN_OR_65', 'নারী, বা বয়স ৬৫ বা বেশি', 'Woman, or 65 and older'),
  disabledOrThirdGender(
    'DISABLED_OR_THIRD_GENDER',
    'প্রতিবন্ধী বা তৃতীয় লিঙ্গ',
    'Person with disability or third gender',
  ),
  warWounded(
    'WAR_WOUNDED',
    'গেজেটভুক্ত যুদ্ধাহত মুক্তিযোদ্ধা বা জুলাই যোদ্ধা',
    'Gazetted war-wounded freedom fighter or July fighter',
  );

  const TaxPayerType(this.code, this.bn, this.en);
  final String code;
  final String bn;
  final String en;

  String label(AppStrings s) => s.isBengali ? bn : en;

  static TaxPayerType fromCode(String? c) => values.firstWhere(
    (TaxPayerType t) => t.code == c,
    orElse: () => general,
  );
}

/// One spelling for letters Bengali keyboards type in two ways.
String _oneSpelling(String v) => v
    .replaceAll('\u09AF\u09BC', '\u09DF')
    .replaceAll('\u09A1\u09BC', '\u09DC')
    .replaceAll('\u09A2\u09BC', '\u09DD');

/// First guess from the income category; the user can change it.
TaxHead defaultTaxHead(String name, String? group) {
  final String n = _oneSpelling(name);
  final String g = _oneSpelling(group ?? '');
  bool has(List<String> words) =>
      words.any((String w) => n.contains(_oneSpelling(w)));
  bool inGroup(String start) => g.startsWith(_oneSpelling(start));
  if (has(<String>['উপহার', 'রেমিট্যান্স', 'হাতখরচ', 'রিফান্ড', 'ফেরত', 'জামানত'])) {
    return TaxHead.exempt;
  }
  if (inGroup('চাকরি')) {
    return has(<String>['পেনশন', 'গ্র্যাচুইটি', 'প্রভিডেন্ট', 'TA/DA'])
        ? TaxHead.exempt
        : TaxHead.salary;
  }
  if (inGroup('ভাড়া')) {
    if (has(<String>['দোকান', 'অফিস'])) return TaxHead.rentShop;
    if (has(<String>['জমি', 'গাড়ি', 'যন্ত্রপাতি'])) return TaxHead.rentOther;
    return TaxHead.rentHome;
  }
  if (inGroup('ফ্রিল্যান্সিং')) {
    return has(<String>['ফ্রিল্যান্সিং', 'সফটওয়্যার', 'কনটেন্ট'])
        ? TaxHead.itExempt
        : TaxHead.business;
  }
  if (inGroup('ব্যবসা')) {
    return has(<String>['কৃষি']) ? TaxHead.agriculture : TaxHead.business;
  }
  if (inGroup('বিনিয়োগ')) {
    return has(<String>['মূলধনী', 'বিক্রির'])
        ? TaxHead.special
        : TaxHead.financial;
  }
  if (inGroup('পারিবারিক') || inGroup('রিফান্ড')) {
    return TaxHead.exempt;
  }
  return TaxHead.other;
}

/// Rates of one income year, in taka. The server's copy wins over [fallback].
@immutable
class TaxRules {
  const TaxRules({
    required this.limits,
    required this.disabledChildExtra,
    required this.slabs,
    required this.minTax,
    required this.minTaxNew,
    required this.salaryExemptCap,
    required this.rebateIncomePct,
    required this.rebateInvestmentPct,
    required this.rebateCap,
    required this.dpsCap,
    required this.securitiesCap,
    required this.agricultureExempt,
    required this.rentHomePct,
    required this.rentShopPct,
    required this.itExempt,
  });

  factory TaxRules.fromJson(Map<String, dynamic> j) => TaxRules(
    limits: <String, int>{
      for (final MapEntry<dynamic, dynamic> e in (j['limits'] as Map).entries)
        e.key.toString(): _int(e.value),
    },
    disabledChildExtra: _int(j['disabled_child_extra']),
    slabs: (j['slabs'] as List<dynamic>)
        .map(
          (dynamic s) => (
            size: _intOrNull((s as List<dynamic>)[0]),
            percent: _int(s[1]),
          ),
        )
        .toList(),
    minTax: _int(j['min_tax']),
    minTaxNew: _int(j['min_tax_new']),
    salaryExemptCap: _int(j['salary_exempt_cap']),
    rebateIncomePct: _int(j['rebate_income_pct']),
    rebateInvestmentPct: _int(j['rebate_investment_pct']),
    rebateCap: _int(j['rebate_cap']),
    dpsCap: _int(j['dps_cap']),
    securitiesCap: _int(j['securities_cap']),
    agricultureExempt: _int(j['agriculture_exempt']),
    rentHomePct: _int(j['rent_home_pct']),
    rentShopPct: _int(j['rent_shop_pct']),
    itExempt: j['it_exempt'] == true,
  );

  final Map<String, int> limits;
  final int disabledChildExtra;

  /// Taxed bands above the tax-free limit; the last one has no size.
  final List<({int? size, int percent})> slabs;
  final int minTax;
  final int minTaxNew;
  final int salaryExemptCap;
  final int rebateIncomePct;
  final int rebateInvestmentPct;
  final int rebateCap;
  final int dpsCap;
  final int securitiesCap;
  final int agricultureExempt;
  final int rentHomePct;
  final int rentShopPct;
  final bool itExempt;

  int limitFor(TaxPayerType t) => limits[t.code] ?? limits['GENERAL'] ?? 0;
}

/// What the member typed for one income year.
@immutable
class TaxWorksheet {
  const TaxWorksheet({
    this.payerType = TaxPayerType.general,
    this.disabledChildren = 0,
    this.isNewPayer = false,
    this.heads = const <String, TaxHead>{},
    this.amounts = const <TaxHead, int>{},
    this.dpsPaisa,
    this.securitiesPaisa,
    this.otherInvestmentPaisa = 0,
    this.taxPaidPaisa,
  });

  factory TaxWorksheet.fromJson(Map<String, dynamic>? j) {
    if (j == null) return const TaxWorksheet();
    Map<dynamic, dynamic> map(String k) =>
        j[k] is Map ? j[k] as Map<dynamic, dynamic> : const <dynamic, dynamic>{};
    return TaxWorksheet(
      payerType: TaxPayerType.fromCode(j['payer_type'] as String?),
      disabledChildren: _int(j['disabled_children']),
      isNewPayer: j['is_new_payer'] == true,
      heads: <String, TaxHead>{
        for (final MapEntry<dynamic, dynamic> e in map('heads').entries)
          if (TaxHead.byName(e.value.toString()) case final TaxHead h)
            e.key.toString(): h,
      },
      amounts: <TaxHead, int>{
        for (final MapEntry<dynamic, dynamic> e in map('amounts').entries)
          if (TaxHead.byName(e.key.toString()) case final TaxHead h)
            h: _int(e.value),
      },
      dpsPaisa: _intOrNull(j['dps_paisa']),
      securitiesPaisa: _intOrNull(j['securities_paisa']),
      otherInvestmentPaisa: _int(j['other_investment_paisa']),
      taxPaidPaisa: _intOrNull(j['tax_paid_paisa']),
    );
  }

  final TaxPayerType payerType;
  final int disabledChildren;
  final bool isNewPayer;

  /// Chosen head per income category, where it differs from the first guess.
  final Map<String, TaxHead> heads;

  /// Typed yearly amounts; they replace what the ledger has for that head.
  final Map<TaxHead, int> amounts;

  /// `null` = use what the ledger has.
  final int? dpsPaisa;
  final int? securitiesPaisa;
  final int otherInvestmentPaisa;
  final int? taxPaidPaisa;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'payer_type': payerType.code,
    'disabled_children': disabledChildren,
    'is_new_payer': isNewPayer,
    'heads': <String, String>{
      for (final MapEntry<String, TaxHead> e in heads.entries)
        e.key: e.value.name,
    },
    'amounts': <String, int>{
      for (final MapEntry<TaxHead, int> e in amounts.entries)
        e.key.name: e.value,
    },
    'dps_paisa': dpsPaisa,
    'securities_paisa': securitiesPaisa,
    'other_investment_paisa': otherInvestmentPaisa,
    'tax_paid_paisa': taxPaidPaisa,
  };

  TaxWorksheet withHead(String accountId, TaxHead head) => TaxWorksheet(
    payerType: payerType,
    disabledChildren: disabledChildren,
    isNewPayer: isNewPayer,
    heads: <String, TaxHead>{...heads, accountId: head},
    amounts: amounts,
    dpsPaisa: dpsPaisa,
    securitiesPaisa: securitiesPaisa,
    otherInvestmentPaisa: otherInvestmentPaisa,
    taxPaidPaisa: taxPaidPaisa,
  );
}

@immutable
class TaxIncome {
  const TaxIncome({
    required this.accountId,
    required this.name,
    required this.group,
    required this.paisa,
  });

  factory TaxIncome.fromJson(Map<String, dynamic> j) => TaxIncome(
    accountId: j['account_id'] as String,
    name: (j['name'] as String?) ?? '',
    group: j['group'] as String?,
    paisa: _int(j['paisa']),
  );

  final String accountId;
  final String name;
  final String? group;
  final int paisa;
}

@immutable
class TaxInputs {
  const TaxInputs({
    this.income = const <TaxIncome>[],
    this.dpsPaisa = 0,
    this.securitiesPaisa = 0,
    this.tdsPaisa = 0,
    this.worksheet = const TaxWorksheet(),
    this.rules,
  });

  factory TaxInputs.fromJson(Map<String, dynamic> j) => TaxInputs(
    income: (j['income'] as List<dynamic>? ?? const <dynamic>[])
        .map(
          (dynamic e) => TaxIncome.fromJson(Map<String, dynamic>.from(e as Map)),
        )
        .toList(),
    dpsPaisa: _int(j['dps_paisa']),
    securitiesPaisa: _int(j['securities_paisa']),
    tdsPaisa: _int(j['tds_paisa']),
    worksheet: TaxWorksheet.fromJson(
      j['worksheet'] is Map
          ? Map<String, dynamic>.from(j['worksheet'] as Map)
          : null,
    ),
    rules: j['rules'] is Map
        ? TaxRules.fromJson(Map<String, dynamic>.from(j['rules'] as Map))
        : null,
  );

  final List<TaxIncome> income;
  final int dpsPaisa;
  final int securitiesPaisa;

  /// Tax the bank already took from investment profit.
  final int tdsPaisa;
  final TaxWorksheet worksheet;

  /// `null` when the rates of that year are not known.
  final TaxRules? rules;

  TaxInputs withWorksheet(TaxWorksheet w) => TaxInputs(
    income: income,
    dpsPaisa: dpsPaisa,
    securitiesPaisa: securitiesPaisa,
    tdsPaisa: tdsPaisa,
    worksheet: w,
    rules: rules,
  );

  TaxHead headOf(TaxIncome i) =>
      worksheet.heads[i.accountId] ?? defaultTaxHead(i.name, i.group);

  /// What the ledger has for [head] this income year.
  int ledgerPaisa(TaxHead head) => income
      .where((TaxIncome i) => headOf(i) == head)
      .fold<int>(0, (int s, TaxIncome i) => s + i.paisa);
}

@immutable
class TaxResult {
  const TaxResult({
    required this.lines,
    required this.taxablePaisa,
    required this.limitPaisa,
    required this.bands,
    required this.grossTaxPaisa,
    required this.eligiblePaisa,
    required this.rebatePaisa,
    required this.taxPaisa,
    required this.isMinimum,
    required this.paidPaisa,
    required this.exemptPaisa,
    required this.specialPaisa,
  });

  /// Counted income per head: received, and the part that is not taxed.
  final List<({TaxHead head, int gross, int allowed})> lines;
  final int taxablePaisa;
  final int limitPaisa;

  /// Income in each band and the tax on it; the first is the tax-free part.
  final List<({int paisa, int percent, int tax})> bands;
  final int grossTaxPaisa;
  final int eligiblePaisa;
  final int rebatePaisa;
  final int taxPaisa;
  final bool isMinimum;
  final int paidPaisa;
  final int exemptPaisa;
  final int specialPaisa;

  /// Still to pay; below zero when more was paid than due.
  int get duePaisa => taxPaisa - paidPaisa;
}

TaxResult computeTax(TaxInputs inputs, TaxRules r) {
  final TaxWorksheet w = inputs.worksheet;
  int amount(TaxHead h) =>
      w.amounts[h] ??
      inputs.ledgerPaisa(h) +
          // Outside its exempt years IT income is ordinary business income.
          (h == TaxHead.business && !r.itExempt
              ? inputs.ledgerPaisa(TaxHead.itExempt)
              : 0);
  int least(int a, int b) => a < b ? a : b;

  final bool farmsOnly = <TaxHead>[
    TaxHead.salary,
    TaxHead.rentHome,
    TaxHead.rentShop,
    TaxHead.rentOther,
    TaxHead.business,
    TaxHead.other,
  ].every((TaxHead h) => amount(h) == 0);

  final List<({TaxHead head, int gross, int allowed})> lines =
      <({TaxHead head, int gross, int allowed})>[];
  int taxable = 0;
  for (final TaxHead h in TaxHead.typed) {
    final int gross = amount(h);
    if (gross <= 0) continue;
    final int allowed = switch (h) {
      TaxHead.salary => least(gross ~/ 3, r.salaryExemptCap * 100),
      TaxHead.rentHome => gross * r.rentHomePct ~/ 100,
      TaxHead.rentShop => gross * r.rentShopPct ~/ 100,
      TaxHead.agriculture =>
        farmsOnly ? least(gross, r.agricultureExempt * 100) : 0,
      _ => 0,
    };
    lines.add((head: h, gross: gross, allowed: allowed));
    taxable += gross - allowed;
  }

  final int limit =
      (r.limitFor(w.payerType) + r.disabledChildExtra * w.disabledChildren) *
      100;
  final List<({int paisa, int percent, int tax})> bands =
      <({int paisa, int percent, int tax})>[
        (paisa: least(taxable, limit), percent: 0, tax: 0),
      ];
  int left = taxable - limit;
  int gross = 0;
  for (final ({int? size, int percent}) s in r.slabs) {
    if (left <= 0) break;
    final int part = s.size == null ? left : least(left, s.size! * 100);
    final int tax = part * s.percent ~/ 100;
    bands.add((paisa: part, percent: s.percent, tax: tax));
    gross += tax;
    left -= part;
  }

  final int eligible =
      least(w.dpsPaisa ?? inputs.dpsPaisa, r.dpsCap * 100) +
      least(w.securitiesPaisa ?? inputs.securitiesPaisa, r.securitiesCap * 100) +
      w.otherInvestmentPaisa;
  final int rebate = least(
    gross,
    least(
      least(
        taxable * r.rebateIncomePct ~/ 100,
        eligible * r.rebateInvestmentPct ~/ 100,
      ),
      r.rebateCap * 100,
    ),
  );
  final int minimum = (w.isNewPayer ? r.minTaxNew : r.minTax) * 100;
  final bool overLimit = taxable > limit;
  final bool isMinimum = overLimit && gross - rebate < minimum;
  return TaxResult(
    lines: lines,
    taxablePaisa: taxable,
    limitPaisa: limit,
    bands: bands,
    grossTaxPaisa: gross,
    eligiblePaisa: eligible,
    rebatePaisa: rebate,
    taxPaisa: !overLimit ? 0 : (isMinimum ? minimum : gross - rebate),
    isMinimum: isMinimum,
    paidPaisa: w.taxPaidPaisa ?? inputs.tdsPaisa,
    exemptPaisa:
        inputs.ledgerPaisa(TaxHead.exempt) +
        (r.itExempt ? inputs.ledgerPaisa(TaxHead.itExempt) : 0),
    specialPaisa: inputs.ledgerPaisa(TaxHead.special),
  );
}

/// The income year (its July) that [d] falls in.
int incomeYearOf(DateTime d) => d.month >= 7 ? d.year : d.year - 1;
