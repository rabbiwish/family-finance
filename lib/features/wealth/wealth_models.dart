import 'package:flutter/foundation.dart';

/// Precious metal category.
enum MetalType {
  gold('GOLD'),
  silver('SILVER');

  const MetalType(this.dbValue);
  final String dbValue;

  static MetalType fromDb(String? raw) =>
      (raw ?? '').toUpperCase() == 'SILVER' ? MetalType.silver : MetalType.gold;
}

/// Standard Bangladeshi gold/silver purity tiers.
enum MetalKarat {
  bar24k('24K_BAR'),
  k22('22K'),
  k21('21K'),
  k18('18K'),
  traditional('TRADITIONAL');

  const MetalKarat(this.dbValue);
  final String dbValue;

  static MetalKarat fromDb(String? raw) {
    switch ((raw ?? '').toUpperCase()) {
      case '24K_BAR':
        return MetalKarat.bar24k;
      case '21K':
        return MetalKarat.k21;
      case '18K':
        return MetalKarat.k18;
      case 'TRADITIONAL':
        return MetalKarat.traditional;
      default:
        return MetalKarat.k22;
    }
  }

  String label({required bool bn}) {
    switch (this) {
      case MetalKarat.bar24k:
        return bn ? '২৪K বার/কয়েন' : '24K Bar/Coin';
      case MetalKarat.k22:
        return bn ? '২২ ক্যারেট' : '22 Karat';
      case MetalKarat.k21:
        return bn ? '২১ ক্যারেট' : '21 Karat';
      case MetalKarat.k18:
        return bn ? '১৮ ক্যারেট' : '18 Karat';
      case MetalKarat.traditional:
        return bn ? 'সনাতনী' : 'Traditional';
    }
  }
}

/// Real estate / land property category.
enum LandPropertyType {
  plot('PLOT'),
  agricultural('AGRICULTURAL'),
  flat('FLAT'),
  commercial('COMMERCIAL');

  const LandPropertyType(this.dbValue);
  final String dbValue;

  static LandPropertyType fromDb(String? raw) {
    switch ((raw ?? '').toUpperCase()) {
      case 'AGRICULTURAL':
        return LandPropertyType.agricultural;
      case 'FLAT':
        return LandPropertyType.flat;
      case 'COMMERCIAL':
        return LandPropertyType.commercial;
      default:
        return LandPropertyType.plot;
    }
  }

  String label({required bool bn}) {
    switch (this) {
      case LandPropertyType.plot:
        return bn ? 'আবাসিক প্লট / জমি' : 'Residential Plot';
      case LandPropertyType.agricultural:
        return bn ? 'কৃষি জমি' : 'Agricultural Land';
      case LandPropertyType.flat:
        return bn ? 'ফ্ল্যাট / বাড়ি' : 'Flat / House';
      case LandPropertyType.commercial:
        return bn ? 'দোকান / কমার্শিয়াল' : 'Shop / Commercial';
    }
  }
}

/// Bangladesh & international land/flat measurement units.
enum LandAreaUnit {
  katha('KATHA'),
  decimal('DECIMAL'),
  bigha('BIGHA'),
  acre('ACRE'),
  sqft('SQFT');

  const LandAreaUnit(this.dbValue);
  final String dbValue;

  static LandAreaUnit fromDb(String? raw) {
    switch ((raw ?? '').toUpperCase()) {
      case 'DECIMAL':
        return LandAreaUnit.decimal;
      case 'BIGHA':
        return LandAreaUnit.bigha;
      case 'ACRE':
        return LandAreaUnit.acre;
      case 'SQFT':
        return LandAreaUnit.sqft;
      default:
        return LandAreaUnit.katha;
    }
  }

  String label({required bool bn}) {
    switch (this) {
      case LandAreaUnit.katha:
        return bn ? 'কাঠা' : 'Katha';
      case LandAreaUnit.decimal:
        return bn ? 'শতাংশ' : 'Decimal';
      case LandAreaUnit.bigha:
        return bn ? 'বিঘা' : 'Bigha';
      case LandAreaUnit.acre:
        return bn ? 'একর' : 'Acre';
      case LandAreaUnit.sqft:
        return bn ? 'বর্গফুট' : 'Sq.ft';
    }
  }
}

/// Ownership purpose — determines automatic Zakat eligibility.
enum LandPurpose {
  personalUse('PERSONAL_USE'),
  rentalHold('RENTAL_HOLD'),
  resaleInvestment('RESALE_INVESTMENT');

  const LandPurpose(this.dbValue);
  final String dbValue;

  static LandPurpose fromDb(String? raw) {
    switch ((raw ?? '').toUpperCase()) {
      case 'RENTAL_HOLD':
        return LandPurpose.rentalHold;
      case 'RESALE_INVESTMENT':
        return LandPurpose.resaleInvestment;
      default:
        return LandPurpose.personalUse;
    }
  }

  /// Islamic Zakat rule: only land/property held with intention to resell
  /// (trading inventory) is zakatable at current market value.
  bool get isZakatable => this == LandPurpose.resaleInvestment;

  String label({required bool bn}) {
    switch (this) {
      case LandPurpose.personalUse:
        return bn ? 'নিজস্ব বসবাস / ব্যবহার' : 'Personal Use';
      case LandPurpose.rentalHold:
        return bn ? 'ভাড়া / দীর্ঘমেয়াদী সঞ্চয়' : 'Rental / Long-Term Hold';
      case LandPurpose.resaleInvestment:
        return bn ? 'বিক্রির উদ্দেশ্যে (যাকাতযোগ্য)' : 'For Resale (Zakatable)';
    }
  }
}

/// Bangladesh precious metal & land unit conversions.
class WealthUnits {
  const WealthUnits._();

  static const double gramsPerVori = 11.664;

  static double voriAnaRotiToVori({
    required double vori,
    double ana = 0,
    double roti = 0,
  }) =>
      vori + (ana / 16.0) + (roti / 96.0);

  static double voriToGrams(double vori) => vori * gramsPerVori;

  /// Converts Bangladesh land measurement units into Decimals (শতাংশ).
  static double toDecimals(double area, LandAreaUnit unit) {
    switch (unit) {
      case LandAreaUnit.decimal:
        return area;
      case LandAreaUnit.katha:
        return area * 1.65;
      case LandAreaUnit.bigha:
        return area * 33.0;
      case LandAreaUnit.acre:
        return area * 100.0;
      case LandAreaUnit.sqft:
        return area / 435.6;
    }
  }
}

int _toInt(dynamic v) => v is int
    ? v
    : (v is num ? v.toInt() : int.tryParse(v?.toString() ?? '') ?? 0);

double _toDouble(dynamic v) => v is double
    ? v
    : (v is num ? v.toDouble() : double.tryParse(v?.toString() ?? '') ?? 0.0);

/// A tracked Gold or Silver asset linked 1:1 to a `PRECIOUS_METAL` account.
@immutable
class PreciousMetalItem {
  const PreciousMetalItem({
    required this.id,
    required this.familyId,
    required this.accountId,
    required this.name,
    required this.metalType,
    required this.karat,
    required this.weightVori,
    required this.purchaseRatePerVoriPaisa,
    required this.currentRatePerVoriPaisa,
    required this.purchaseValuePaisa,
    required this.currentValuePaisa,
    this.ownerName = '',
    this.storageLocation = '',
    this.note = '',
    this.isArchived = false,
  });

  final String id;
  final String familyId;
  final String accountId;
  final String name;
  final MetalType metalType;
  final MetalKarat karat;
  final double weightVori;
  final int purchaseRatePerVoriPaisa;
  final int currentRatePerVoriPaisa;
  final int purchaseValuePaisa;
  final int currentValuePaisa;
  final String ownerName;
  final String storageLocation;
  final String note;
  final bool isArchived;

  int get gainPaisa =>
      purchaseValuePaisa > 0 ? currentValuePaisa - purchaseValuePaisa : 0;

  double get gainPercent => purchaseValuePaisa > 0
      ? (gainPaisa / purchaseValuePaisa) * 100.0
      : 0.0;

  double get weightGrams => WealthUnits.voriToGrams(weightVori);

  factory PreciousMetalItem.fromJson(Map<String, dynamic> json) {
    return PreciousMetalItem(
      id: (json['id'] as String?) ?? '',
      familyId: (json['family_id'] as String?) ?? '',
      accountId: (json['account_id'] as String?) ?? '',
      name: (json['name'] as String?) ?? '',
      metalType: MetalType.fromDb(json['metal_type'] as String?),
      karat: MetalKarat.fromDb(json['karat'] as String?),
      weightVori: _toDouble(json['weight_vori']),
      purchaseRatePerVoriPaisa: _toInt(json['purchase_rate_per_vori_paisa']),
      currentRatePerVoriPaisa: _toInt(json['current_rate_per_vori_paisa']),
      purchaseValuePaisa: _toInt(json['purchase_value_paisa']),
      currentValuePaisa: _toInt(json['current_value_paisa']),
      ownerName: (json['owner_name'] as String?) ?? '',
      storageLocation: (json['storage_location'] as String?) ?? '',
      note: (json['note'] as String?) ?? '',
      isArchived: (json['is_archived'] as bool?) ?? false,
    );
  }
}

/// A tracked Land / Plot / Flat asset linked 1:1 to a `LAND_PROPERTY` account.
@immutable
class LandPropertyItem {
  const LandPropertyItem({
    required this.id,
    required this.familyId,
    required this.accountId,
    required this.name,
    required this.propertyType,
    required this.areaValue,
    required this.areaUnit,
    required this.purpose,
    required this.purchaseValuePaisa,
    required this.currentValuePaisa,
    this.locationMouza = '',
    this.dagNo = '',
    this.khatianNo = '',
    this.deedNo = '',
    this.ownershipSharePct = 100.0,
    this.note = '',
    this.isArchived = false,
  });

  final String id;
  final String familyId;
  final String accountId;
  final String name;
  final LandPropertyType propertyType;
  final double areaValue;
  final LandAreaUnit areaUnit;
  final LandPurpose purpose;
  final int purchaseValuePaisa;
  final int currentValuePaisa;
  final String locationMouza;
  final String dagNo;
  final String khatianNo;
  final String deedNo;
  final double ownershipSharePct;
  final String note;
  final bool isArchived;

  bool get isZakatable => purpose.isZakatable;

  int get gainPaisa =>
      purchaseValuePaisa > 0 ? currentValuePaisa - purchaseValuePaisa : 0;

  double get gainPercent => purchaseValuePaisa > 0
      ? (gainPaisa / purchaseValuePaisa) * 100.0
      : 0.0;

  double get areaInDecimals => WealthUnits.toDecimals(areaValue, areaUnit);

  factory LandPropertyItem.fromJson(Map<String, dynamic> json) {
    return LandPropertyItem(
      id: (json['id'] as String?) ?? '',
      familyId: (json['family_id'] as String?) ?? '',
      accountId: (json['account_id'] as String?) ?? '',
      name: (json['name'] as String?) ?? '',
      propertyType: LandPropertyType.fromDb(json['property_type'] as String?),
      areaValue: _toDouble(json['area_value']),
      areaUnit: LandAreaUnit.fromDb(json['area_unit'] as String?),
      purpose: LandPurpose.fromDb(json['purpose'] as String?),
      purchaseValuePaisa: _toInt(json['purchase_value_paisa']),
      currentValuePaisa: _toInt(json['current_value_paisa']),
      locationMouza: (json['location_mouza'] as String?) ?? '',
      dagNo: (json['dag_no'] as String?) ?? '',
      khatianNo: (json['khatian_no'] as String?) ?? '',
      deedNo: (json['deed_no'] as String?) ?? '',
      ownershipSharePct: _toDouble(json['ownership_share_pct']) == 0
          ? 100.0
          : _toDouble(json['ownership_share_pct']),
      note: (json['note'] as String?) ?? '',
      isArchived: (json['is_archived'] as bool?) ?? false,
    );
  }
}

/// Combined portfolio summary for Option 1 Unified Wealth Vault.
@immutable
class WealthPortfolio {
  const WealthPortfolio({
    this.preciousMetals = const <PreciousMetalItem>[],
    this.landProperties = const <LandPropertyItem>[],
  });

  final List<PreciousMetalItem> preciousMetals;
  final List<LandPropertyItem> landProperties;

  int get totalMetalsValuePaisa => preciousMetals.fold<int>(
        0,
        (int sum, PreciousMetalItem m) => sum + m.currentValuePaisa,
      );

  int get totalLandsValuePaisa => landProperties.fold<int>(
        0,
        (int sum, LandPropertyItem l) => sum + l.currentValuePaisa,
      );

  int get totalValuePaisa => totalMetalsValuePaisa + totalLandsValuePaisa;

  int get totalPurchasePaisa =>
      preciousMetals.fold<int>(
        0,
        (int sum, PreciousMetalItem m) =>
            sum +
            (m.purchaseValuePaisa > 0
                ? m.purchaseValuePaisa
                : m.currentValuePaisa),
      ) +
      landProperties.fold<int>(
        0,
        (int sum, LandPropertyItem l) =>
            sum +
            (l.purchaseValuePaisa > 0
                ? l.purchaseValuePaisa
                : l.currentValuePaisa),
      );

  int get totalGainPaisa => totalValuePaisa - totalPurchasePaisa;

  double get totalGainPercent => totalPurchasePaisa > 0
      ? (totalGainPaisa / totalPurchasePaisa) * 100.0
      : 0.0;

  double get totalGoldVori => preciousMetals
      .where((PreciousMetalItem m) => m.metalType == MetalType.gold)
      .fold<double>(0.0, (double s, PreciousMetalItem m) => s + m.weightVori);

  double get totalSilverVori => preciousMetals
      .where((PreciousMetalItem m) => m.metalType == MetalType.silver)
      .fold<double>(0.0, (double s, PreciousMetalItem m) => s + m.weightVori);

  /// Set of `LAND_PROPERTY` account IDs marked for Resale (Zakatable).
  Set<String> get zakatableLandAccountIds => landProperties
      .where((LandPropertyItem l) => l.isZakatable)
      .map((LandPropertyItem l) => l.accountId)
      .toSet();
}
