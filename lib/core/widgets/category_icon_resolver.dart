import 'package:material_ui/material_ui.dart';

import '../models/accounting_models.dart';
import '../theme/app_theme.dart';

/// Exact 13 Bangladeshi expense category group names seeded by Migration 0006.
const List<String> standardExpenseCategoryGroups = <String>[
  'আবাসন ও ঘরবাড়ি',
  'ইউটিলিটি ও মাসিক বিল',
  'খাবার ও বাজার খরচ',
  'যাতায়াত ও যানবাহন',
  'স্বাস্থ্য ও চিকিৎসা',
  'ব্যক্তিগত পরিচর্যা ও প্রসাধনী',
  'পোশাক ও ফ্যাশন',
  'শিক্ষা ও দক্ষতা উন্নয়ন',
  'পরিবার, সন্তান ও পোষা প্রাণী',
  'আর্থিক, ব্যাংকিং ও আইনি খরচ',
  'বিনোদন ও সাবস্ক্রিপশন',
  'সামাজিকতা, উপহার ও দান',
  'গ্যাজেট ও বিবিধ খরচ',
];

/// Exact 7 Bangladeshi income category group names seeded by Migration 0007.
const List<String> standardIncomeCategoryGroups = <String>[
  'চাকরি ও বেতনভিত্তিক আয়',
  'ব্যবসা ও স্ব-কর্মসংস্থান আয়',
  'ফ্রিল্যান্সিং ও ডিজিটাল আয়',
  'ভাড়া ও সম্পদভিত্তিক আয়',
  'বিনিয়োগ ও আর্থিক মুনাফা',
  'পারিবারিক ও সামাজিক প্রাপ্তি',
  'রিফান্ড ও বিবিধ আয়',
];

class _CategoryGroupVisual {
  const _CategoryGroupVisual(this.icon, this.color);

  final IconData icon;
  final Color color;
}

class _SubCategoryRule {
  const _SubCategoryRule(
    this.icon,
    this.group, {
    this.accountType,
  });

  final IconData icon;
  final String group;
  final AccountType? accountType;
}

class _KeywordSubCategoryRule {
  const _KeywordSubCategoryRule(
    this.keywords,
    this.icon,
    this.group, {
    this.accountType,
  });

  final List<String> keywords;
  final IconData icon;
  final String group;
  final AccountType? accountType;
}

const _CategoryGroupVisual _defaultGroupVisual = _CategoryGroupVisual(
  Icons.category_rounded,
  Color(0xFF6366F1),
);

const Color _defaultIncomeFallbackColor = Color(0xFF059669);

/// Normalizes [input] for case-insensitive, whitespace-clean, and Bangla
/// nukta / two-part vowel-sign NFC-safe matching across search, grouping, and
/// icon resolution.
String normalizeCategorySearchText(String input) {
  return input
      .trim()
      .toLowerCase()
      .replaceAll('\u09AF\u09BC', '\u09DF') // য + ় -> য়
      .replaceAll('\u09A1\u09BC', '\u09DC') // ড + ় -> ড়
      .replaceAll('\u09A2\u09BC', '\u09DD') // ঢ + ় -> ঢ়
      .replaceAll('\u09C7\u09BE', '\u09CB') // ে + া -> ো
      .replaceAll('\u09C7\u09D7', '\u09CC') // ে + ৗ -> ৌ
      .replaceAll(RegExp(r'\s+'), ' ');
}

final Map<String, _CategoryGroupVisual> _visualByNormalizedGroup =
    <String, _CategoryGroupVisual>{
  normalizeCategorySearchText('আবাসন ও ঘরবাড়ি'): const _CategoryGroupVisual(
    Icons.home_work_rounded,
    Color(0xFF4F5DF5),
  ),
  normalizeCategorySearchText('ইউটিলিটি ও মাসিক বিল'):
      const _CategoryGroupVisual(
    Icons.bolt_rounded,
    Color(0xFFD97706),
  ),
  normalizeCategorySearchText('খাবার ও বাজার খরচ'): const _CategoryGroupVisual(
    Icons.shopping_basket_rounded,
    Color(0xFF16A34A),
  ),
  normalizeCategorySearchText('যাতায়াত ও যানবাহন'): const _CategoryGroupVisual(
    Icons.directions_bus_rounded,
    Color(0xFF0284C7),
  ),
  normalizeCategorySearchText('স্বাস্থ্য ও চিকিৎসা'):
      const _CategoryGroupVisual(
    Icons.medical_services_rounded,
    Color(0xFFEF4444),
  ),
  normalizeCategorySearchText('ব্যক্তিগত পরিচর্যা ও প্রসাধনী'):
      const _CategoryGroupVisual(
    Icons.spa_rounded,
    Color(0xFFEC4899),
  ),
  normalizeCategorySearchText('পোশাক ও ফ্যাশন'): const _CategoryGroupVisual(
    Icons.checkroom_rounded,
    Color(0xFF9333EA),
  ),
  normalizeCategorySearchText('শিক্ষা ও দক্ষতা উন্নয়ন'):
      const _CategoryGroupVisual(
    Icons.school_rounded,
    Color(0xFF7C3AED),
  ),
  normalizeCategorySearchText('পরিবার, সন্তান ও পোষা প্রাণী'):
      const _CategoryGroupVisual(
    Icons.family_restroom_rounded,
    Color(0xFF0D9488),
  ),
  normalizeCategorySearchText('আর্থিক, ব্যাংকিং ও আইনি খরচ'):
      const _CategoryGroupVisual(
    Icons.account_balance_rounded,
    Color(0xFF475569),
  ),
  normalizeCategorySearchText('বিনোদন ও সাবস্ক্রিপশন'):
      const _CategoryGroupVisual(
    Icons.movie_filter_rounded,
    Color(0xFF0891B2),
  ),
  normalizeCategorySearchText('সামাজিকতা, উপহার ও দান'):
      const _CategoryGroupVisual(
    Icons.volunteer_activism_rounded,
    Color(0xFFE11D48),
  ),
  normalizeCategorySearchText('গ্যাজেট ও বিবিধ খরচ'):
      const _CategoryGroupVisual(
    Icons.devices_other_rounded,
    Color(0xFFEA580C),
  ),
  // 7 Standard Income Category Groups
  normalizeCategorySearchText('চাকরি ও বেতনভিত্তিক আয়'):
      const _CategoryGroupVisual(
    Icons.work_rounded,
    Color(0xFF059669),
  ),
  normalizeCategorySearchText('ব্যবসা ও স্ব-কর্মসংস্থান আয়'):
      const _CategoryGroupVisual(
    Icons.storefront_rounded,
    Color(0xFF0F766E),
  ),
  normalizeCategorySearchText('ফ্রিল্যান্সিং ও ডিজিটাল আয়'):
      const _CategoryGroupVisual(
    Icons.laptop_mac_rounded,
    Color(0xFF4338CA),
  ),
  normalizeCategorySearchText('ভাড়া ও সম্পদভিত্তিক আয়'):
      const _CategoryGroupVisual(
    Icons.apartment_rounded,
    Color(0xFF14B8A6),
  ),
  normalizeCategorySearchText('বিনিয়োগ ও আর্থিক মুনাফা'):
      const _CategoryGroupVisual(
    Icons.trending_up_rounded,
    Color(0xFFB45309),
  ),
  normalizeCategorySearchText('পারিবারিক ও সামাজিক প্রাপ্তি'):
      const _CategoryGroupVisual(
    Icons.card_giftcard_rounded,
    Color(0xFF10B981),
  ),
  normalizeCategorySearchText('রিফান্ড ও বিবিধ আয়'):
      const _CategoryGroupVisual(
    Icons.currency_exchange_rounded,
    Color(0xFFF59E0B),
  ),
};

final Map<String, String> _canonicalGroupByNormalized = <String, String>{
  for (final String group in standardExpenseCategoryGroups)
    normalizeCategorySearchText(group): group,
  for (final String group in standardIncomeCategoryGroups)
    normalizeCategorySearchText(group): group,
};

/// Returns the distinct icon associated with [group].
IconData iconForCategoryGroup(String? group) {
  if (group == null || group.trim().isEmpty) {
    return _defaultGroupVisual.icon;
  }
  return (_visualByNormalizedGroup[normalizeCategorySearchText(group)] ??
          _defaultGroupVisual)
      .icon;
}

/// Returns the harmonious accent/pastel base color associated with [group].
Color colorForCategoryGroup(String? group) {
  if (group == null || group.trim().isEmpty) {
    return AppColors.readable(_defaultGroupVisual.color);
  }
  return AppColors.readable(
    (_visualByNormalizedGroup[normalizeCategorySearchText(group)] ??
            _defaultGroupVisual)
        .color,
  );
}

/// Returns the canonical standard group string if [group] matches one of
/// [standardExpenseCategoryGroups] or [standardIncomeCategoryGroups] after
/// Bangla nukta normalization.
String? canonicalizeCategoryGroup(String? group) {
  if (group == null) {
    return null;
  }
  final String trimmed = group.trim();
  if (trimmed.isEmpty) {
    return null;
  }
  return _canonicalGroupByNormalized[normalizeCategorySearchText(trimmed)] ??
      trimmed;
}

MapEntry<String, _SubCategoryRule> _exactRule(
  String name,
  IconData icon,
  String group, {
  AccountType? accountType,
}) {
  return MapEntry<String, _SubCategoryRule>(
    normalizeCategorySearchText(name),
    _SubCategoryRule(icon, group, accountType: accountType),
  );
}

final Map<String, _SubCategoryRule> _exactSubCategoryRules =
    Map<String, _SubCategoryRule>.fromEntries(<MapEntry<String, _SubCategoryRule>>[
  // -------------------------------------------------------------------------
  // 91 Standard Expense Sub-categories (Migration 0006)
  // -------------------------------------------------------------------------
  // 1. আবাসন ও ঘরবাড়ি (9)
  _exactRule('বাসা ভাড়া', Icons.home_rounded, 'আবাসন ও ঘরবাড়ি',
      accountType: AccountType.expense),
  _exactRule('সার্ভিস চার্জ ও রক্ষণাবেক্ষণ',
      Icons.home_repair_service_rounded, 'আবাসন ও ঘরবাড়ি',
      accountType: AccountType.expense),
  _exactRule(
      'হোল্ডিং ট্যাক্স ও খাজনা', Icons.assured_workload_rounded, 'আবাসন ও ঘরবাড়ি',
      accountType: AccountType.expense),
  _exactRule('বাসা মেরামত (প্লাম্বিং ও ইলেকট্রিক্যাল)', Icons.plumbing_rounded,
      'আবাসন ও ঘরবাড়ি',
      accountType: AccountType.expense),
  _exactRule('আসবাবপত্র ও ঘর সাজানো', Icons.chair_rounded, 'আবাসন ও ঘরবাড়ি',
      accountType: AccountType.expense),
  _exactRule('গৃহস্থালি ইলেকট্রনিক্স ও যন্ত্রপাতি', Icons.kitchen_rounded,
      'আবাসন ও ঘরবাড়ি',
      accountType: AccountType.expense),
  _exactRule('বিছানার চাদর ও পর্দা', Icons.bed_rounded, 'আবাসন ও ঘরবাড়ি',
      accountType: AccountType.expense),
  _exactRule('পরিষ্কার সামগ্রী ও ডিটারজেন্ট', Icons.cleaning_services_rounded,
      'আবাসন ও ঘরবাড়ি',
      accountType: AccountType.expense),
  _exactRule('গৃহকর্মী ও দারোয়ানের বেতন', Icons.badge_rounded, 'আবাসন ও ঘরবাড়ি',
      accountType: AccountType.expense),

  // 2. ইউটিলিটি ও মাসিক বিল (7)
  _exactRule('বিদ্যুৎ বিল', Icons.bolt_rounded, 'ইউটিলিটি ও মাসিক বিল',
      accountType: AccountType.expense),
  _exactRule('গ্যাস বিল (লাইন/সিলিন্ডার)', Icons.local_fire_department_rounded,
      'ইউটিলিটি ও মাসিক বিল',
      accountType: AccountType.expense),
  _exactRule('পানি ও পয়ঃনিষ্কাশন বিল', Icons.water_drop_rounded,
      'ইউটিলিটি ও মাসিক বিল',
      accountType: AccountType.expense),
  _exactRule('ইন্টারনেট / ওয়াই-ফাই বিল', Icons.wifi_rounded,
      'ইউটিলিটি ও মাসিক বিল',
      accountType: AccountType.expense),
  _exactRule('মোবাইল রিচার্জ ও পোস্টপেইড বিল', Icons.smartphone_rounded,
      'ইউটিলিটি ও মাসিক বিল',
      accountType: AccountType.expense),
  _exactRule('ডিশ / ক্যাবল টিভি বিল', Icons.tv_rounded, 'ইউটিলিটি ও মাসিক বিল',
      accountType: AccountType.expense),
  _exactRule('ময়লা অপসারণ বিল', Icons.delete_sweep_rounded,
      'ইউটিলিটি ও মাসিক বিল',
      accountType: AccountType.expense),

  // 3. খাবার ও বাজার খরচ (10)
  _exactRule('কাঁচাবাজার (সবজি, মাছ, মাংস)', Icons.shopping_basket_rounded,
      'খাবার ও বাজার খরচ',
      accountType: AccountType.expense),
  _exactRule('মুদি বাজার (চাল, ডাল, তেল, মসলা)', Icons.storefront_rounded,
      'খাবার ও বাজার খরচ',
      accountType: AccountType.expense),
  _exactRule('ফলমূল ও বাদাম', Icons.eco_rounded, 'খাবার ও বাজার খরচ',
      accountType: AccountType.expense),
  _exactRule('দুগ্ধজাত ও বেকারি (দুধ, পাউরুটি, ডিম)',
      Icons.bakery_dining_rounded, 'খাবার ও বাজার খরচ',
      accountType: AccountType.expense),
  _exactRule('খাবার পানি / পানির জার', Icons.local_drink_rounded,
      'খাবার ও বাজার খরচ',
      accountType: AccountType.expense),
  _exactRule('নাশতা, চা, কফি ও বিস্কুট', Icons.local_cafe_rounded,
      'খাবার ও বাজার খরচ',
      accountType: AccountType.expense),
  _exactRule('রেস্টুরেন্টে খাওয়া', Icons.restaurant_rounded, 'খাবার ও বাজার খরচ',
      accountType: AccountType.expense),
  _exactRule('অনলাইন ফুড ডেলিভারি', Icons.delivery_dining_rounded,
      'খাবার ও বাজার খরচ',
      accountType: AccountType.expense),
  _exactRule('স্ট্রিট ফুড ও ফাস্ট ফুড', Icons.fastfood_rounded,
      'খাবার ও বাজার খরচ',
      accountType: AccountType.expense),
  _exactRule('অফিস/স্কুল টিফিন ও লাঞ্চ', Icons.lunch_dining_rounded,
      'খাবার ও বাজার খরচ',
      accountType: AccountType.expense),

  // 4. যাতায়াত ও যানবাহন (8)
  _exactRule('দৈনন্দিন যাতায়াত (বাস, রিকশা, সিএনজি)',
      Icons.directions_bus_rounded, 'যাতায়াত ও যানবাহন',
      accountType: AccountType.expense),
  _exactRule('রাইড শেয়ারিং (বাইক/কার)', Icons.local_taxi_rounded,
      'যাতায়াত ও যানবাহন',
      accountType: AccountType.expense),
  _exactRule('জ্বালানি (পেট্রোল, অকটেন, ডিজেল, সিএনজি)',
      Icons.local_gas_station_rounded, 'যাতায়াত ও যানবাহন',
      accountType: AccountType.expense),
  _exactRule('গাড়ি/বাইক সার্ভিসিং ও ওয়াশ', Icons.car_repair_rounded,
      'যাতায়াত ও যানবাহন',
      accountType: AccountType.expense),
  _exactRule('পার্কিং ফি ও টোল চার্জ', Icons.local_parking_rounded,
      'যাতায়াত ও যানবাহন',
      accountType: AccountType.expense),
  _exactRule('যানবাহন ইনস্যুরেন্স ও ট্যাক্স টোকেন',
      Icons.directions_car_rounded, 'যাতায়াত ও যানবাহন',
      accountType: AccountType.expense),
  _exactRule('ড্রাইভারের বেতন', Icons.assignment_ind_rounded, 'যাতায়াত ও যানবাহন',
      accountType: AccountType.expense),
  _exactRule('দূরপাল্লার ভ্রমণ (ট্রেন, বাস, লঞ্চ, বিমান)',
      Icons.flight_rounded, 'যাতায়াত ও যানবাহন',
      accountType: AccountType.expense),

  // 5. স্বাস্থ্য ও চিকিৎসা (8)
  _exactRule('ডাক্তারের ভিজিট ও পরামর্শ ফি', Icons.medical_services_rounded,
      'স্বাস্থ্য ও চিকিৎসা',
      accountType: AccountType.expense),
  _exactRule('ওষুধ ও ফার্মেসি খরচ', Icons.medication_rounded,
      'স্বাস্থ্য ও চিকিৎসা',
      accountType: AccountType.expense),
  _exactRule('প্যাথলজি ও ডায়াগনস্টিক টেস্ট', Icons.biotech_rounded,
      'স্বাস্থ্য ও চিকিৎসা',
      accountType: AccountType.expense),
  _exactRule('হাসপাতাল ও অপারেশন খরচ', Icons.local_hospital_rounded,
      'স্বাস্থ্য ও চিকিৎসা',
      accountType: AccountType.expense),
  _exactRule('দাঁত ও চোখের চিকিৎসা (চশমা)', Icons.visibility_rounded,
      'স্বাস্থ্য ও চিকিৎসা',
      accountType: AccountType.expense),
  _exactRule('ভিটামিন ও হেলথ সাপ্লিমেন্ট', Icons.medication_liquid_rounded,
      'স্বাস্থ্য ও চিকিৎসা',
      accountType: AccountType.expense),
  _exactRule('ফার্স্ট এইড ও মেডিকেল ডিভাইস', Icons.monitor_heart_rounded,
      'স্বাস্থ্য ও চিকিৎসা',
      accountType: AccountType.expense),
  _exactRule('স্বাস্থ্য বীমা প্রিমিয়াম', Icons.health_and_safety_rounded,
      'স্বাস্থ্য ও চিকিৎসা',
      accountType: AccountType.expense),

  // 6. ব্যক্তিগত পরিচর্যা ও প্রসাধনী (5)
  _exactRule('টয়লেট্রিজ (সাবান, শ্যাম্পু, টুথপেস্ট)', Icons.soap_rounded,
      'ব্যক্তিগত পরিচর্যা ও প্রসাধনী',
      accountType: AccountType.expense),
  _exactRule('স্কিনকেয়ার ও কসমেটিকস', Icons.face_retouching_natural_rounded,
      'ব্যক্তিগত পরিচর্যা ও প্রসাধনী',
      accountType: AccountType.expense),
  _exactRule('সেলুন, পার্লার ও চুল কাটা', Icons.content_cut_rounded,
      'ব্যক্তিগত পরিচর্যা ও প্রসাধনী',
      accountType: AccountType.expense),
  _exactRule('পারফিউম ও বডি স্প্রে', Icons.auto_awesome_rounded,
      'ব্যক্তিগত পরিচর্যা ও প্রসাধনী',
      accountType: AccountType.expense),
  _exactRule('জিম ও ফিটনেস ক্লাব ফি', Icons.fitness_center_rounded,
      'ব্যক্তিগত পরিচর্যা ও প্রসাধনী',
      accountType: AccountType.expense),

  // 7. পোশাক ও ফ্যাশন (8)
  _exactRule('দৈনন্দিন ও ক্যাজুয়াল পোশাক', Icons.checkroom_rounded,
      'পোশাক ও ফ্যাশন',
      accountType: AccountType.expense),
  _exactRule('অফিস ও ফরমাল পোশাক', Icons.dry_cleaning_rounded, 'পোশাক ও ফ্যাশন',
      accountType: AccountType.expense),
  _exactRule('উৎসব ও ঐতিহ্যবাহী পোশাক', Icons.style_rounded, 'পোশাক ও ফ্যাশন',
      accountType: AccountType.expense),
  _exactRule('বাচ্চাদের পোশাক', Icons.child_friendly_rounded, 'পোশাক ও ফ্যাশন',
      accountType: AccountType.expense),
  _exactRule('জুতা ও স্যান্ডেল', Icons.hiking_rounded, 'পোশাক ও ফ্যাশন',
      accountType: AccountType.expense),
  _exactRule('দর্জি ও কাপড় সেলাই', Icons.design_services_rounded,
      'পোশাক ও ফ্যাশন',
      accountType: AccountType.expense),
  _exactRule('লন্ড্রি ও ড্রাই ক্লিনিং', Icons.local_laundry_service_rounded,
      'পোশাক ও ফ্যাশন',
      accountType: AccountType.expense),
  _exactRule('ব্যাগ, ঘড়ি ও অনুষঙ্গ', Icons.watch_rounded, 'পোশাক ও ফ্যাশন',
      accountType: AccountType.expense),

  // 8. শিক্ষা ও দক্ষতা উন্নয়ন (6)
  _exactRule('স্কুল/কলেজ/বিশ্ববিদ্যালয় বেতন', Icons.school_rounded,
      'শিক্ষা ও দক্ষতা উন্নয়ন',
      accountType: AccountType.expense),
  _exactRule('প্রাইভেট টিউটর ও কোচিং ফি', Icons.co_present_rounded,
      'শিক্ষা ও দক্ষতা উন্নয়ন',
      accountType: AccountType.expense),
  _exactRule('বই, খাতা ও স্টেশনারি', Icons.menu_book_rounded,
      'শিক্ষা ও দক্ষতা উন্নয়ন',
      accountType: AccountType.expense),
  _exactRule('অনলাইন কোর্স ও সার্টিফিকেশন', Icons.ondemand_video_rounded,
      'শিক্ষা ও দক্ষতা উন্নয়ন',
      accountType: AccountType.expense),
  _exactRule('পরীক্ষা ও আবেদন ফি', Icons.assignment_rounded,
      'শিক্ষা ও দক্ষতা উন্নয়ন',
      accountType: AccountType.expense),
  _exactRule('সংবাদপত্র ও ম্যাগাজিন', Icons.newspaper_rounded,
      'শিক্ষা ও দক্ষতা উন্নয়ন',
      accountType: AccountType.expense),

  // 9. পরিবার, সন্তান ও পোষা প্রাণী (6)
  _exactRule('শিশুখাদ্য, গুঁড়া দুধ ও ডায়াপার', Icons.child_care_rounded,
      'পরিবার, সন্তান ও পোষা প্রাণী',
      accountType: AccountType.expense),
  _exactRule('খেলনা ও গেমস', Icons.toys_rounded, 'পরিবার, সন্তান ও পোষা প্রাণী',
      accountType: AccountType.expense),
  _exactRule('ডেকেয়ার বা শিশু পরিচর্যা', Icons.stroller_rounded,
      'পরিবার, সন্তান ও পোষা প্রাণী',
      accountType: AccountType.expense),
  _exactRule('হাতখরচ (পকেট মানি)', Icons.account_balance_wallet_rounded,
      'পরিবার, সন্তান ও পোষা প্রাণী',
      accountType: AccountType.expense),
  _exactRule('বাবা-মা ও আত্মীয়দের আর্থিক সহায়তা',
      Icons.family_restroom_rounded, 'পরিবার, সন্তান ও পোষা প্রাণী',
      accountType: AccountType.expense),
  _exactRule('পোষা প্রাণীর খাবার ও চিকিৎসা', Icons.pets_rounded,
      'পরিবার, সন্তান ও পোষা প্রাণী',
      accountType: AccountType.expense),

  // 10. আর্থিক, ব্যাংকিং ও আইনি খরচ (6)
  _exactRule('ব্যাংক অ্যাকাউন্ট ও কার্ড চার্জ', Icons.credit_card_rounded,
      'আর্থিক, ব্যাংকিং ও আইনি খরচ',
      accountType: AccountType.expense),
  _exactRule('মোবাইল ব্যাংকিং ক্যাশ-আউট চার্জ', Icons.send_to_mobile_rounded,
      'আর্থিক, ব্যাংকিং ও আইনি খরচ',
      accountType: AccountType.expense),
  _exactRule('ঋণের সুদ ও ব্যাংক চার্জ', Icons.percent_rounded,
      'আর্থিক, ব্যাংকিং ও আইনি খরচ',
      accountType: AccountType.expense),
  _exactRule('আয়কর ও ভ্যাট', Icons.request_quote_rounded,
      'আর্থিক, ব্যাংকিং ও আইনি খরচ',
      accountType: AccountType.expense),
  _exactRule('জীবন বীমা প্রিমিয়াম', Icons.verified_user_rounded,
      'আর্থিক, ব্যাংকিং ও আইনি খরচ',
      accountType: AccountType.expense),
  _exactRule('আইনি, নোটারি ও কাগজপত্র ফি', Icons.balance_rounded,
      'আর্থিক, ব্যাংকিং ও আইনি খরচ',
      accountType: AccountType.expense),

  // 11. বিনোদন ও সাবস্ক্রিপশন (6)
  _exactRule('ওটিটি ও স্ট্রিমিং সাবস্ক্রিপশন', Icons.live_tv_rounded,
      'বিনোদন ও সাবস্ক্রিপশন',
      accountType: AccountType.expense),
  _exactRule('সফটওয়্যার ও ক্লাউড স্টোরেজ বিল', Icons.cloud_rounded,
      'বিনোদন ও সাবস্ক্রিপশন',
      accountType: AccountType.expense),
  _exactRule('সিনেমা, থিয়েটার ও কনসার্ট', Icons.movie_rounded,
      'বিনোদন ও সাবস্ক্রিপশন',
      accountType: AccountType.expense),
  _exactRule('খেলাধুলা, টার্ফ ও ক্লাব ফি', Icons.sports_soccer_rounded,
      'বিনোদন ও সাবস্ক্রিপশন',
      accountType: AccountType.expense),
  _exactRule('ভ্রমণ, রিসোর্ট ও হোটেল ভাড়া', Icons.beach_access_rounded,
      'বিনোদন ও সাবস্ক্রিপশন',
      accountType: AccountType.expense),
  _exactRule('শখ ও বাগান করার খরচ', Icons.local_florist_rounded,
      'বিনোদন ও সাবস্ক্রিপশন',
      accountType: AccountType.expense),

  // 12. সামাজিকতা, উপহার ও দান (6)
  _exactRule('বিয়ে, জন্মদিন ও উপহার', Icons.cake_rounded,
      'সামাজিকতা, উপহার ও দান',
      accountType: AccountType.expense),
  _exactRule('উৎসবের খরচ (ঈদ, পূজা, নববর্ষ)', Icons.festival_rounded,
      'সামাজিকতা, উপহার ও দান',
      accountType: AccountType.expense),
  _exactRule('মেহমানদারি ও দাওয়াত খরচ', Icons.dinner_dining_rounded,
      'সামাজিকতা, উপহার ও দান',
      accountType: AccountType.expense),
  _exactRule('যাকাত, ফিতরা ও সদকা', Icons.volunteer_activism_rounded,
      'সামাজিকতা, উপহার ও দান',
      accountType: AccountType.expense),
  _exactRule('দান-খয়রাত ও অনুদান', Icons.favorite_rounded,
      'সামাজিকতা, উপহার ও দান',
      accountType: AccountType.expense),
  _exactRule('ধর্মীয় প্রতিষ্ঠানে অনুদান', Icons.mosque_rounded,
      'সামাজিকতা, উপহার ও দান',
      accountType: AccountType.expense),

  // 13. গ্যাজেট ও বিবিধ খরচ (6)
  _exactRule('মোবাইল, ল্যাপটপ ও অনুষঙ্গ', Icons.devices_rounded,
      'গ্যাজেট ও বিবিধ খরচ',
      accountType: AccountType.expense),
  _exactRule('ইলেকট্রনিক্স ও গ্যাজেট মেরামত', Icons.build_rounded,
      'গ্যাজেট ও বিবিধ খরচ',
      accountType: AccountType.expense),
  _exactRule('কুরিয়ার ও ডাক খরচ', Icons.local_shipping_rounded,
      'গ্যাজেট ও বিবিধ খরচ',
      accountType: AccountType.expense),
  _exactRule('ফটোকপি, প্রিন্টিং ও স্ক্যানিং', Icons.print_rounded,
      'গ্যাজেট ও বিবিধ খরচ',
      accountType: AccountType.expense),
  _exactRule('জরিমানা ও পেনাল্টি', Icons.gavel_rounded, 'গ্যাজেট ও বিবিধ খরচ',
      accountType: AccountType.expense),
  _exactRule('খুচরা ও বিবিধ খরচ', Icons.shopping_bag_rounded,
      'গ্যাজেট ও বিবিধ খরচ',
      accountType: AccountType.expense),

  // -------------------------------------------------------------------------
  // 51 Standard Income Sub-categories (Migration 0007)
  // -------------------------------------------------------------------------
  // 14. চাকরি ও বেতনভিত্তিক আয় (10)
  _exactRule('মূল মাসিক বেতন / মজুরি', Icons.payments_rounded,
      'চাকরি ও বেতনভিত্তিক আয়',
      accountType: AccountType.income),
  _exactRule('বাড়ি ভাড়া, চিকিৎসা ও যাতায়াত ভাতা',
      Icons.card_membership_rounded, 'চাকরি ও বেতনভিত্তিক আয়',
      accountType: AccountType.income),
  _exactRule('ওভারটাইম ও অতিরিক্ত শিফট ভাতা', Icons.more_time_rounded,
      'চাকরি ও বেতনভিত্তিক আয়',
      accountType: AccountType.income),
  _exactRule('উৎসব বোনাস (ঈদ, পূজা, নববর্ষ)', Icons.celebration_rounded,
      'চাকরি ও বেতনভিত্তিক আয়',
      accountType: AccountType.income),
  _exactRule('পারফরম্যান্স বোনাস ও বকেয়া বেতন', Icons.military_tech_rounded,
      'চাকরি ও বেতনভিত্তিক আয়',
      accountType: AccountType.income),
  _exactRule('বিক্রয় কমিশন ও টার্গেট ইনসেনটিভ', Icons.trending_up_rounded,
      'চাকরি ও বেতনভিত্তিক আয়',
      accountType: AccountType.income),
  _exactRule('ভ্রমণ ভাতা ও দৈনিক ভাতা (TA/DA)', Icons.luggage_rounded,
      'চাকরি ও বেতনভিত্তিক আয়',
      accountType: AccountType.income),
  _exactRule('সম্মানী ও প্রশিক্ষণ/সভা ভাতা', Icons.record_voice_over_rounded,
      'চাকরি ও বেতনভিত্তিক আয়',
      accountType: AccountType.income),
  _exactRule('গ্র্যাচুইটি ও প্রভিডেন্ট ফান্ড প্রাপ্তি', Icons.shield_rounded,
      'চাকরি ও বেতনভিত্তিক আয়',
      accountType: AccountType.income),
  _exactRule('পেনশন ও অবসরকালীন ভাতা', Icons.elderly_rounded,
      'চাকরি ও বেতনভিত্তিক আয়',
      accountType: AccountType.income),

  // 15. ব্যবসা ও স্ব-কর্মসংস্থান আয় (7)
  _exactRule('খুচরা বা পাইকারি ব্যবসার মুনাফা', Icons.store_rounded,
      'ব্যবসা ও স্ব-কর্মসংস্থান আয়',
      accountType: AccountType.income),
  _exactRule('সেবামূলক ব্যবসার আয়', Icons.business_center_rounded,
      'ব্যবসা ও স্ব-কর্মসংস্থান আয়',
      accountType: AccountType.income),
  _exactRule('ই-কমার্স ও অনলাইন বিক্রয় আয়', Icons.shopping_cart_checkout_rounded,
      'ব্যবসা ও স্ব-কর্মসংস্থান আয়',
      accountType: AccountType.income),
  _exactRule('ডিলারশিপ বা ডিস্ট্রিবিউশন আয়', Icons.inventory_2_rounded,
      'ব্যবসা ও স্ব-কর্মসংস্থান আয়',
      accountType: AccountType.income),
  _exactRule('অংশীদারি ব্যবসার লভ্যাংশ', Icons.groups_rounded,
      'ব্যবসা ও স্ব-কর্মসংস্থান আয়',
      accountType: AccountType.income),
  _exactRule('ঠিকাদারি বা সরবরাহ বিল থেকে আয়', Icons.engineering_rounded,
      'ব্যবসা ও স্ব-কর্মসংস্থান আয়',
      accountType: AccountType.income),
  _exactRule('কৃষি, মৎস্য ও খামার থেকে আয়', Icons.agriculture_rounded,
      'ব্যবসা ও স্ব-কর্মসংস্থান আয়',
      accountType: AccountType.income),

  // 16. ফ্রিল্যান্সিং ও ডিজিটাল আয় (8)
  _exactRule('ফ্রিল্যান্সিং প্রজেক্ট থেকে আয়', Icons.laptop_mac_rounded,
      'ফ্রিল্যান্সিং ও ডিজিটাল আয়',
      accountType: AccountType.income),
  _exactRule('সফটওয়্যার, ওয়েব ও অ্যাপ ডেভেলপমেন্ট আয়', Icons.code_rounded,
      'ফ্রিল্যান্সিং ও ডিজিটাল আয়',
      accountType: AccountType.income),
  _exactRule('কনটেন্ট ক্রিয়েশন (ইউটিউব ও ফেসবুক)', Icons.play_circle_rounded,
      'ফ্রিল্যান্সিং ও ডিজিটাল আয়',
      accountType: AccountType.income),
  _exactRule('ব্লগিং, অ্যাফিলিয়েট ও অ্যাডসেন্স', Icons.ads_click_rounded,
      'ফ্রিল্যান্সিং ও ডিজিটাল আয়',
      accountType: AccountType.income),
  _exactRule('অনলাইন টিউশনি ও কোর্স বিক্রি', Icons.cast_for_education_rounded,
      'ফ্রিল্যান্সিং ও ডিজিটাল আয়',
      accountType: AccountType.income),
  _exactRule('লেখালেখি ও বইয়ের রয়্যালটি', Icons.auto_stories_rounded,
      'ফ্রিল্যান্সিং ও ডিজিটাল আয়',
      accountType: AccountType.income),
  _exactRule('পার্ট-টাইম টিউশনি বা কোচিং', Icons.edit_note_rounded,
      'ফ্রিল্যান্সিং ও ডিজিটাল আয়',
      accountType: AccountType.income),
  _exactRule('রাইড শেয়ারিং বা ডেলিভারি পার্টনার আয়',
      Icons.two_wheeler_rounded, 'ফ্রিল্যান্সিং ও ডিজিটাল আয়',
      accountType: AccountType.income),

  // 17. ভাড়া ও সম্পদভিত্তিক আয় (5)
  _exactRule('বাসা বা ফ্ল্যাট ভাড়া', Icons.apartment_rounded,
      'ভাড়া ও সম্পদভিত্তিক আয়',
      accountType: AccountType.income),
  _exactRule('দোকান বা অফিস স্পেস ভাড়া', Icons.domain_rounded,
      'ভাড়া ও সম্পদভিত্তিক আয়',
      accountType: AccountType.income),
  _exactRule('জমি বা কৃষিজমি ইজারা/বর্গা আয়', Icons.landscape_rounded,
      'ভাড়া ও সম্পদভিত্তিক আয়',
      accountType: AccountType.income),
  _exactRule('গাড়ি বা যন্ত্রপাতি ভাড়া', Icons.car_rental_rounded,
      'ভাড়া ও সম্পদভিত্তিক আয়',
      accountType: AccountType.income),
  _exactRule('সাবলেট বা মেস/হোস্টেল ভাড়া', Icons.meeting_room_rounded,
      'ভাড়া ও সম্পদভিত্তিক আয়',
      accountType: AccountType.income),

  // 18. বিনিয়োগ ও আর্থিক মুনাফা (8)
  _exactRule('ব্যাংক সেভিংস অ্যাকাউন্টের সুদ বা মুনাফা', Icons.savings_rounded,
      'বিনিয়োগ ও আর্থিক মুনাফা',
      accountType: AccountType.income),
  _exactRule('এফডিআর বা স্থায়ী আমানতের মুনাফা', Icons.savings_rounded,
      'বিনিয়োগ ও আর্থিক মুনাফা',
      accountType: AccountType.income),
  _exactRule('ডিপিএস মেয়াদপূর্তি বা মুনাফা', Icons.savings_rounded,
      'বিনিয়োগ ও আর্থিক মুনাফা',
      accountType: AccountType.income),
  _exactRule('সঞ্চয়পত্র বা সরকারি বন্ডের মুনাফা',
      Icons.account_balance_rounded, 'বিনিয়োগ ও আর্থিক মুনাফা',
      accountType: AccountType.income),
  _exactRule('শেয়ার বাজারের লভ্যাংশ / ডিভিডেন্ড', Icons.show_chart_rounded,
      'বিনিয়োগ ও আর্থিক মুনাফা',
      accountType: AccountType.income),
  _exactRule('শেয়ার বা সম্পদ বিক্রির মূলধনী লাভ',
      Icons.candlestick_chart_rounded, 'বিনিয়োগ ও আর্থিক মুনাফা',
      accountType: AccountType.income),
  _exactRule('মিউচুয়াল ফান্ড বা সুকুক বন্ড আয়', Icons.pie_chart_rounded,
      'বিনিয়োগ ও আর্থিক মুনাফা',
      accountType: AccountType.income),
  _exactRule('স্বর্ণ বা জমি বিক্রির মুনাফা', Icons.diamond_rounded,
      'বিনিয়োগ ও আর্থিক মুনাফা',
      accountType: AccountType.income),

  // 19. পারিবারিক ও সামাজিক প্রাপ্তি (5)
  _exactRule('পরিবার থেকে প্রাপ্ত হাতখরচ', Icons.family_restroom_rounded,
      'পারিবারিক ও সামাজিক প্রাপ্তি',
      accountType: AccountType.income),
  _exactRule('প্রবাসী আত্মীয়ের পাঠানো রেমিট্যান্স', Icons.public_rounded,
      'পারিবারিক ও সামাজিক প্রাপ্তি',
      accountType: AccountType.income),
  _exactRule('স্বামী/স্ত্রী বা সদস্যের যৌথ অবদান', Icons.diversity_1_rounded,
      'পারিবারিক ও সামাজিক প্রাপ্তি',
      accountType: AccountType.income),
  _exactRule('নগদ উপহার (বিয়ে, জন্মদিন, ঈদ সালামি)', Icons.card_giftcard_rounded,
      'পারিবারিক ও সামাজিক প্রাপ্তি',
      accountType: AccountType.income),
  _exactRule('বৃত্তি, উপবৃত্তি বা আর্থিক সহায়তা',
      Icons.workspace_premium_rounded, 'পারিবারিক ও সামাজিক প্রাপ্তি',
      accountType: AccountType.income),

  // 20. রিফান্ড ও বিবিধ আয় (8)
  _exactRule('ধার দেওয়া টাকা ফেরত পাওয়া', Icons.handshake_rounded,
      'রিফান্ড ও বিবিধ আয়',
      accountType: AccountType.income),
  _exactRule('বাসা বা ইউটিলিটির জামানত ফেরত', Icons.assignment_return_rounded,
      'রিফান্ড ও বিবিধ আয়',
      accountType: AccountType.income),
  _exactRule('পণ্য বা টিকিট বাতিলের টাকা ফেরত', Icons.replay_rounded,
      'রিফান্ড ও বিবিধ আয়',
      accountType: AccountType.income),
  _exactRule('ক্যাশব্যাক ও কার্ড রিওয়ার্ড', Icons.redeem_rounded,
      'রিফান্ড ও বিবিধ আয়',
      accountType: AccountType.income),
  _exactRule('বীমা দাবির টাকা প্রাপ্তি', Icons.policy_rounded,
      'রিফান্ড ও বিবিধ আয়',
      accountType: AccountType.income),
  _exactRule('আয়কর রিফান্ড', Icons.receipt_long_rounded, 'রিফান্ড ও বিবিধ আয়',
      accountType: AccountType.income),
  _exactRule('পুরনো আসবাবপত্র বা ব্যবহৃত জিনিস বিক্রি', Icons.sell_rounded,
      'রিফান্ড ও বিবিধ আয়',
      accountType: AccountType.income),
  _exactRule('পুরনো খবরের কাগজ ও ভাঙারি বিক্রি', Icons.recycling_rounded,
      'রিফান্ড ও বিবিধ আয়',
      accountType: AccountType.income),

  // -------------------------------------------------------------------------
  // 17 Legacy Migration 0002 Names (11 Expense + 6 Income)
  // -------------------------------------------------------------------------
  _exactRule('বাজার ও খাবার (Groceries & Food)', Icons.shopping_basket_rounded,
      'খাবার ও বাজার খরচ',
      accountType: AccountType.expense),
  _exactRule('বাসা ভাড়া ও ইউটিলিটি (Rent & Utilities)',
      Icons.home_work_rounded, 'আবাসন ও ঘরবাড়ি',
      accountType: AccountType.expense),
  _exactRule('শিক্ষা (Education)', Icons.school_rounded,
      'শিক্ষা ও দক্ষতা উন্নয়ন',
      accountType: AccountType.expense),
  _exactRule('চিকিৎসা ও ওষুধ (Medical & Health)', Icons.medical_services_rounded,
      'স্বাস্থ্য ও চিকিৎসা',
      accountType: AccountType.expense),
  _exactRule('যাতায়াত ও জ্বালানি (Transport & Fuel)',
      Icons.directions_bus_rounded, 'যাতায়াত ও যানবাহন',
      accountType: AccountType.expense),
  _exactRule('পোশাক ও শপিং (Clothing & Shopping)', Icons.checkroom_rounded,
      'পোশাক ও ফ্যাশন',
      accountType: AccountType.expense),
  _exactRule('পরিবার ও আপ্যায়ন (Family & Guests)', Icons.dinner_dining_rounded,
      'সামাজিকতা, উপহার ও দান',
      accountType: AccountType.expense),
  _exactRule('মেরামত ও রক্ষণাবেক্ষণ (Maintenance)',
      Icons.home_repair_service_rounded, 'আবাসন ও ঘরবাড়ি',
      accountType: AccountType.expense),
  _exactRule('ঋণের সুদ ও ব্যাংক চার্জ (Interest & Bank Charges)',
      Icons.percent_rounded, 'আর্থিক, ব্যাংকিং ও আইনি খরচ',
      accountType: AccountType.expense),
  _exactRule('দান ও যাকাত (Charity & Zakat)', Icons.volunteer_activism_rounded,
      'সামাজিকতা, উপহার ও দান',
      accountType: AccountType.expense),
  _exactRule('অন্যান্য (Other)', Icons.more_horiz_rounded, 'গ্যাজেট ও বিবিধ খরচ',
      accountType: AccountType.expense),

  _exactRule('বেতন (Salary)', Icons.payments_rounded, 'চাকরি ও বেতনভিত্তিক আয়',
      accountType: AccountType.income),
  _exactRule(
      'ব্যবসা (Business)', Icons.store_rounded, 'ব্যবসা ও স্ব-কর্মসংস্থান আয়',
      accountType: AccountType.income),
  _exactRule('ফ্রিল্যান্সিং ও অতিরিক্ত আয় (Side Income)',
      Icons.laptop_mac_rounded, 'ফ্রিল্যান্সিং ও ডিজিটাল আয়',
      accountType: AccountType.income),
  _exactRule('ভাড়া আয় (Rental Income)', Icons.apartment_rounded,
      'ভাড়া ও সম্পদভিত্তিক আয়',
      accountType: AccountType.income),
  _exactRule('মুনাফা ও সুদ (Profit & Return)', Icons.trending_up_rounded,
      'বিনিয়োগ ও আর্থিক মুনাফা',
      accountType: AccountType.income),
  _exactRule('উপহার ও অন্যান্য (Gifts & Other)', Icons.card_giftcard_rounded,
      'পারিবারিক ও সামাজিক প্রাপ্তি',
      accountType: AccountType.income),
]);

final List<_KeywordSubCategoryRule> _keywordSubCategoryRules =
    <_KeywordSubCategoryRule>[
  // Specific multi-word & disambiguated rules first (safe even when accountType is null)
  const _KeywordSubCategoryRule(
    <String>['ধার দেওয়া টাকা ফেরত', 'loan repayment received'],
    Icons.handshake_rounded,
    'রিফান্ড ও বিবিধ আয়',
    accountType: AccountType.income,
  ),
  const _KeywordSubCategoryRule(
    <String>['জামানত ফেরত', 'security deposit refund'],
    Icons.assignment_return_rounded,
    'রিফান্ড ও বিবিধ আয়',
    accountType: AccountType.income,
  ),
  const _KeywordSubCategoryRule(
    <String>['টাকা ফেরত', 'রিফান্ড', 'refund'],
    Icons.receipt_long_rounded,
    'রিফান্ড ও বিবিধ আয়',
    accountType: AccountType.income,
  ),
  const _KeywordSubCategoryRule(
    <String>['ক্যাশব্যাক', 'কার্ড রিওয়ার্ড', 'cashback'],
    Icons.redeem_rounded,
    'রিফান্ড ও বিবিধ আয়',
    accountType: AccountType.income,
  ),
  const _KeywordSubCategoryRule(
    <String>['ভাঙারি', 'খবরের কাগজ ও ভাঙারি', 'scrap', 'recycl'],
    Icons.recycling_rounded,
    'রিফান্ড ও বিবিধ আয়',
    accountType: AccountType.income,
  ),
  const _KeywordSubCategoryRule(
    <String>['রেমিট্যান্স', 'প্রবাসী', 'remittance'],
    Icons.public_rounded,
    'পারিবারিক ও সামাজিক প্রাপ্তি',
    accountType: AccountType.income,
  ),
  const _KeywordSubCategoryRule(
    <String>['বৃত্তি', 'উপবৃত্তি', 'scholarship'],
    Icons.workspace_premium_rounded,
    'পারিবারিক ও সামাজিক প্রাপ্তি',
    accountType: AccountType.income,
  ),
  const _KeywordSubCategoryRule(
    <String>['ভ্রমণ ভাতা', 'ta/da'],
    Icons.luggage_rounded,
    'চাকরি ও বেতনভিত্তিক আয়',
    accountType: AccountType.income,
  ),
  const _KeywordSubCategoryRule(
    <String>['স্কুল', 'কলেজ', 'বিশ্ববিদ্যালয়', 'শিক্ষা', 'school', 'education'],
    Icons.school_rounded,
    'শিক্ষা ও দক্ষতা উন্নয়ন',
    accountType: AccountType.expense,
  ),
  const _KeywordSubCategoryRule(
    <String>['ওভারটাইম', 'শিফট ভাতা', 'overtime'],
    Icons.more_time_rounded,
    'চাকরি ও বেতনভিত্তিক আয়',
    accountType: AccountType.income,
  ),
  const _KeywordSubCategoryRule(
    <String>['পেনশন', 'অবসরকালীন', 'pension'],
    Icons.elderly_rounded,
    'চাকরি ও বেতনভিত্তিক আয়',
    accountType: AccountType.income,
  ),
  const _KeywordSubCategoryRule(
    <String>['বোনাস', 'bonus'],
    Icons.celebration_rounded,
    'চাকরি ও বেতনভিত্তিক আয়',
    accountType: AccountType.income,
  ),
  const _KeywordSubCategoryRule(
    <String>['কমিশন', 'ইনসেনটিভ', 'commission'],
    Icons.trending_up_rounded,
    'চাকরি ও বেতনভিত্তিক আয়',
    accountType: AccountType.income,
  ),
  const _KeywordSubCategoryRule(
    <String>['বেতন', 'মজুরি', 'salary'],
    Icons.payments_rounded,
    'চাকরি ও বেতনভিত্তিক আয়',
    accountType: AccountType.income,
  ),
  const _KeywordSubCategoryRule(
    <String>['ই-কমার্স', 'অনলাইন বিক্রয়', 'ecommerce'],
    Icons.shopping_cart_checkout_rounded,
    'ব্যবসা ও স্ব-কর্মসংস্থান আয়',
    accountType: AccountType.income,
  ),
  const _KeywordSubCategoryRule(
    <String>['কৃষি', 'মৎস্য', 'খামার', 'farm', 'agricultur'],
    Icons.agriculture_rounded,
    'ব্যবসা ও স্ব-কর্মসংস্থান আয়',
    accountType: AccountType.income,
  ),
  const _KeywordSubCategoryRule(
    <String>['ব্যবসা', 'খুচরা', 'পাইকারি', 'business', 'retail'],
    Icons.store_rounded,
    'ব্যবসা ও স্ব-কর্মসংস্থান আয়',
    accountType: AccountType.income,
  ),
  const _KeywordSubCategoryRule(
    <String>['সফটওয়্যার ও ক্লাউড', 'ক্লাউড স্টোরেজ'],
    Icons.cloud_rounded,
    'বিনোদন ও সাবস্ক্রিপশন',
    accountType: AccountType.expense,
  ),
  const _KeywordSubCategoryRule(
    <String>['সফটওয়্যার', 'অ্যাপ ডেভেলপমেন্ট', 'software'],
    Icons.code_rounded,
    'ফ্রিল্যান্সিং ও ডিজিটাল আয়',
    accountType: AccountType.income,
  ),
  const _KeywordSubCategoryRule(
    <String>['ইউটিউব', 'ফেসবুক', 'কনটেন্ট', 'youtube'],
    Icons.play_circle_rounded,
    'ফ্রিল্যান্সিং ও ডিজিটাল আয়',
    accountType: AccountType.income,
  ),
  const _KeywordSubCategoryRule(
    <String>['টিউশনি', 'কোচিং', 'tutor'],
    Icons.cast_for_education_rounded,
    'ফ্রিল্যান্সিং ও ডিজিটাল আয়',
    accountType: AccountType.income,
  ),
  const _KeywordSubCategoryRule(
    <String>['ফ্রিল্যান্স', 'freelanc', 'side income'],
    Icons.laptop_mac_rounded,
    'ফ্রিল্যান্সিং ও ডিজিটাল আয়',
    accountType: AccountType.income,
  ),
  const _KeywordSubCategoryRule(
    <String>['দোকান বা অফিস', 'অফিস স্পেস', 'shop rent'],
    Icons.domain_rounded,
    'ভাড়া ও সম্পদভিত্তিক আয়',
    accountType: AccountType.income,
  ),
  const _KeywordSubCategoryRule(
    <String>['জমি', 'ইজারা', 'বর্গা', 'land lease'],
    Icons.landscape_rounded,
    'ভাড়া ও সম্পদভিত্তিক আয়',
    accountType: AccountType.income,
  ),
  const _KeywordSubCategoryRule(
    <String>['বাসা ভাড়া', 'house rent'],
    Icons.home_rounded,
    'আবাসন ও ঘরবাড়ি',
    accountType: AccountType.expense,
  ),
  const _KeywordSubCategoryRule(
    <String>['ফ্ল্যাট ভাড়া', 'ভাড়া আয়', 'rental'],
    Icons.apartment_rounded,
    'ভাড়া ও সম্পদভিত্তিক আয়',
    accountType: AccountType.income,
  ),
  const _KeywordSubCategoryRule(
    <String>['ডিভিডেন্ড', 'শেয়ার বাজার', 'dividend'],
    Icons.show_chart_rounded,
    'বিনিয়োগ ও আর্থিক মুনাফা',
    accountType: AccountType.income,
  ),
  const _KeywordSubCategoryRule(
    <String>['স্বর্ণ', 'gold'],
    Icons.diamond_rounded,
    'বিনিয়োগ ও আর্থিক মুনাফা',
    accountType: AccountType.income,
  ),
  const _KeywordSubCategoryRule(
    <String>['ঋণের সুদ', 'ব্যাংক চার্জ', 'interest', 'bank charge'],
    Icons.percent_rounded,
    'আর্থিক, ব্যাংকিং ও আইনি খরচ',
    accountType: AccountType.expense,
  ),
  const _KeywordSubCategoryRule(
    <String>['সেভিংস', 'এফডিআর', 'ডিপিএস', 'fdr', 'dps', 'savings', 'মুনাফা', 'সুদ'],
    Icons.savings_rounded,
    'বিনিয়োগ ও আর্থিক মুনাফা',
    accountType: AccountType.income,
  ),
  const _KeywordSubCategoryRule(
    <String>['নগদ উপহার', 'সালামি', 'cash gift'],
    Icons.card_giftcard_rounded,
    'পারিবারিক ও সামাজিক প্রাপ্তি',
    accountType: AccountType.income,
  ),

  // Expense utilities & housing
  const _KeywordSubCategoryRule(
    <String>['বিদ্যুৎ', 'electric'],
    Icons.bolt_rounded,
    'ইউটিলিটি ও মাসিক বিল',
    accountType: AccountType.expense,
  ),
  const _KeywordSubCategoryRule(
    <String>['গ্যাস', 'সিলিন্ডার', 'gas'],
    Icons.local_fire_department_rounded,
    'ইউটিলিটি ও মাসিক বিল',
    accountType: AccountType.expense,
  ),
  const _KeywordSubCategoryRule(
    <String>['খাবার পানি', 'পানির জার', 'drinking water'],
    Icons.local_drink_rounded,
    'খাবার ও বাজার খরচ',
    accountType: AccountType.expense,
  ),
  const _KeywordSubCategoryRule(
    <String>['পানি', 'পয়ঃনিষ্কাশন', 'water'],
    Icons.water_drop_rounded,
    'ইউটিলিটি ও মাসিক বিল',
    accountType: AccountType.expense,
  ),
  const _KeywordSubCategoryRule(
    <String>['ইন্টারনেট', 'ওয়াই-ফাই', 'wifi', 'internet'],
    Icons.wifi_rounded,
    'ইউটিলিটি ও মাসিক বিল',
    accountType: AccountType.expense,
  ),
  const _KeywordSubCategoryRule(
    <String>['মোবাইল রিচার্জ', 'পোস্টপেইড', 'recharge'],
    Icons.smartphone_rounded,
    'ইউটিলিটি ও মাসিক বিল',
    accountType: AccountType.expense,
  ),
  const _KeywordSubCategoryRule(
    <String>['ডিশ', 'ক্যাবল টিভি', 'cable'],
    Icons.tv_rounded,
    'ইউটিলিটি ও মাসিক বিল',
    accountType: AccountType.expense,
  ),
  const _KeywordSubCategoryRule(
    <String>['ময়লা', 'garbage', 'waste'],
    Icons.delete_sweep_rounded,
    'ইউটিলিটি ও মাসিক বিল',
    accountType: AccountType.expense,
  ),
  const _KeywordSubCategoryRule(
    <String>['rent'],
    Icons.home_rounded,
    'আবাসন ও ঘরবাড়ি',
    accountType: AccountType.expense,
  ),
  const _KeywordSubCategoryRule(
    <String>['মেরামত', 'রক্ষণাবেক্ষণ', 'প্লাম্বিং', 'maintenance', 'repair'],
    Icons.home_repair_service_rounded,
    'আবাসন ও ঘরবাড়ি',
    accountType: AccountType.expense,
  ),
  const _KeywordSubCategoryRule(
    <String>['আসবাবপত্র', 'furniture'],
    Icons.chair_rounded,
    'আবাসন ও ঘরবাড়ি',
    accountType: AccountType.expense,
  ),

  // Food & groceries
  const _KeywordSubCategoryRule(
    <String>['কাঁচাবাজার', 'সবজি', 'মাছ', 'মাংস', 'বাজার', 'grocer'],
    Icons.shopping_basket_rounded,
    'খাবার ও বাজার খরচ',
    accountType: AccountType.expense,
  ),
  const _KeywordSubCategoryRule(
    <String>['মুদি', 'চাল', 'ডাল', 'মসলা'],
    Icons.storefront_rounded,
    'খাবার ও বাজার খরচ',
    accountType: AccountType.expense,
  ),
  const _KeywordSubCategoryRule(
    <String>['ফলমূল', 'বাদাম', 'fruit'],
    Icons.eco_rounded,
    'খাবার ও বাজার খরচ',
    accountType: AccountType.expense,
  ),
  const _KeywordSubCategoryRule(
    <String>['বেকারি', 'দুগ্ধ', 'দুধ', 'পাউরুটি', 'ডিম', 'bakery', 'milk'],
    Icons.bakery_dining_rounded,
    'খাবার ও বাজার খরচ',
    accountType: AccountType.expense,
  ),
  const _KeywordSubCategoryRule(
    <String>['ফুড ডেলিভারি', 'delivery'],
    Icons.delivery_dining_rounded,
    'খাবার ও বাজার খরচ',
    accountType: AccountType.expense,
  ),
  const _KeywordSubCategoryRule(
    <String>['ফাস্ট ফুড', 'স্ট্রিট ফুড', 'fast food'],
    Icons.fastfood_rounded,
    'খাবার ও বাজার খরচ',
    accountType: AccountType.expense,
  ),
  const _KeywordSubCategoryRule(
    <String>['নাশতা', 'চা', 'কফি', 'বিস্কুট', 'coffee'],
    Icons.local_cafe_rounded,
    'খাবার ও বাজার খরচ',
    accountType: AccountType.expense,
  ),
  const _KeywordSubCategoryRule(
    <String>['টিফিন', 'লাঞ্চ', 'lunch'],
    Icons.lunch_dining_rounded,
    'খাবার ও বাজার খরচ',
    accountType: AccountType.expense,
  ),
  const _KeywordSubCategoryRule(
    <String>['রেস্টুরেন্ট', 'খাবার', 'restaurant', 'food'],
    Icons.restaurant_rounded,
    'খাবার ও বাজার খরচ',
    accountType: AccountType.expense,
  ),

  // Transport
  const _KeywordSubCategoryRule(
    <String>['রাইড শেয়ারিং', 'uber', 'taxi'],
    Icons.local_taxi_rounded,
    'যাতায়াত ও যানবাহন',
    accountType: AccountType.expense,
  ),
  const _KeywordSubCategoryRule(
    <String>['জ্বালানি', 'পেট্রোল', 'অকটেন', 'ডিজেল', 'fuel'],
    Icons.local_gas_station_rounded,
    'যাতায়াত ও যানবাহন',
    accountType: AccountType.expense,
  ),
  const _KeywordSubCategoryRule(
    <String>['বিমান', 'দূরপাল্লার', 'flight'],
    Icons.flight_rounded,
    'যাতায়াত ও যানবাহন',
    accountType: AccountType.expense,
  ),
  const _KeywordSubCategoryRule(
    <String>['পার্কিং', 'টোল', 'parking', 'toll'],
    Icons.local_parking_rounded,
    'যাতায়াত ও যানবাহন',
    accountType: AccountType.expense,
  ),
  const _KeywordSubCategoryRule(
    <String>['যাতায়াত', 'বাস', 'রিকশা', 'সিএনজি', 'transport', 'commute'],
    Icons.directions_bus_rounded,
    'যাতায়াত ও যানবাহন',
    accountType: AccountType.expense,
  ),

  // Health
  const _KeywordSubCategoryRule(
    <String>['ওষুধ', 'ফার্মেসি', 'medicine', 'pharmacy'],
    Icons.medication_rounded,
    'স্বাস্থ্য ও চিকিৎসা',
    accountType: AccountType.expense,
  ),
  const _KeywordSubCategoryRule(
    <String>['প্যাথলজি', 'ডায়াগনস্টিক', 'diagnostic', 'lab'],
    Icons.biotech_rounded,
    'স্বাস্থ্য ও চিকিৎসা',
    accountType: AccountType.expense,
  ),
  const _KeywordSubCategoryRule(
    <String>['হাসপাতাল', 'অপারেশন', 'hospital'],
    Icons.local_hospital_rounded,
    'স্বাস্থ্য ও চিকিৎসা',
    accountType: AccountType.expense,
  ),
  const _KeywordSubCategoryRule(
    <String>['চোখ', 'চশমা', 'দাঁত', 'eye', 'dental'],
    Icons.visibility_rounded,
    'স্বাস্থ্য ও চিকিৎসা',
    accountType: AccountType.expense,
  ),
  const _KeywordSubCategoryRule(
    <String>['ডাক্তার', 'চিকিৎসা', 'স্বাস্থ্য', 'doctor', 'medical', 'health'],
    Icons.medical_services_rounded,
    'স্বাস্থ্য ও চিকিৎসা',
    accountType: AccountType.expense,
  ),

  // Personal care & Fashion
  const _KeywordSubCategoryRule(
    <String>['সেলুন', 'পার্লার', 'চুল', 'salon'],
    Icons.content_cut_rounded,
    'ব্যক্তিগত পরিচর্যা ও প্রসাধনী',
    accountType: AccountType.expense,
  ),
  const _KeywordSubCategoryRule(
    <String>['জিম', 'ফিটনেস', 'gym', 'fitness'],
    Icons.fitness_center_rounded,
    'ব্যক্তিগত পরিচর্যা ও প্রসাধনী',
    accountType: AccountType.expense,
  ),
  const _KeywordSubCategoryRule(
    <String>['জুতা', 'স্যান্ডেল', 'shoe'],
    Icons.hiking_rounded,
    'পোশাক ও ফ্যাশন',
    accountType: AccountType.expense,
  ),
  const _KeywordSubCategoryRule(
    <String>['লন্ড্রি', 'ড্রাই ক্লিনিং', 'laundry'],
    Icons.local_laundry_service_rounded,
    'পোশাক ও ফ্যাশন',
    accountType: AccountType.expense,
  ),
  const _KeywordSubCategoryRule(
    <String>['পোশাক', 'শপিং', 'কাপড়', 'cloth', 'fashion'],
    Icons.checkroom_rounded,
    'পোশাক ও ফ্যাশন',
    accountType: AccountType.expense,
  ),

  // Education, Family & Pets
  const _KeywordSubCategoryRule(
    <String>['বই', 'খাতা', 'স্টেশনারি', 'book'],
    Icons.menu_book_rounded,
    'শিক্ষা ও দক্ষতা উন্নয়ন',
    accountType: AccountType.expense,
  ),
  const _KeywordSubCategoryRule(
    <String>['শিশু', 'ডায়াপার', 'baby'],
    Icons.child_care_rounded,
    'পরিবার, সন্তান ও পোষা প্রাণী',
    accountType: AccountType.expense,
  ),
  const _KeywordSubCategoryRule(
    <String>['খেলনা', 'গেমস', 'toy'],
    Icons.toys_rounded,
    'পরিবার, সন্তান ও পোষা প্রাণী',
    accountType: AccountType.expense,
  ),
  const _KeywordSubCategoryRule(
    <String>['পোষা', 'pet'],
    Icons.pets_rounded,
    'পরিবার, সন্তান ও পোষা প্রাণী',
    accountType: AccountType.expense,
  ),

  // Entertainment, Social & Misc
  const _KeywordSubCategoryRule(
    <String>['ওটিটি', 'স্ট্রিমিং', 'ott', 'stream'],
    Icons.live_tv_rounded,
    'বিনোদন ও সাবস্ক্রিপশন',
    accountType: AccountType.expense,
  ),
  const _KeywordSubCategoryRule(
    <String>['সিনেমা', 'থিয়েটার', 'কনসার্ট', 'movie'],
    Icons.movie_rounded,
    'বিনোদন ও সাবস্ক্রিপশন',
    accountType: AccountType.expense,
  ),
  const _KeywordSubCategoryRule(
    <String>['ভ্রমণ', 'রিসোর্ট', 'হোটেল', 'travel', 'resort'],
    Icons.beach_access_rounded,
    'বিনোদন ও সাবস্ক্রিপশন',
    accountType: AccountType.expense,
  ),
  const _KeywordSubCategoryRule(
    <String>['বিয়ে', 'জন্মদিন', 'wedding', 'birthday'],
    Icons.cake_rounded,
    'সামাজিকতা, উপহার ও দান',
    accountType: AccountType.expense,
  ),
  const _KeywordSubCategoryRule(
    <String>['উপহার', 'gift'],
    Icons.card_giftcard_rounded,
    'পারিবারিক ও সামাজিক প্রাপ্তি',
    accountType: AccountType.income,
  ),
  const _KeywordSubCategoryRule(
    <String>['যাকাত', 'সদকা', 'ফিতরা', 'দান', 'zakat', 'charity'],
    Icons.volunteer_activism_rounded,
    'সামাজিকতা, উপহার ও দান',
    accountType: AccountType.expense,
  ),
  const _KeywordSubCategoryRule(
    <String>['ধর্মীয়', 'মসজিদ', 'mosque'],
    Icons.mosque_rounded,
    'সামাজিকতা, উপহার ও দান',
    accountType: AccountType.expense,
  ),
  const _KeywordSubCategoryRule(
    <String>['গ্যাজেট', 'ল্যাপটপ', 'gadget'],
    Icons.devices_rounded,
    'গ্যাজেট ও বিবিধ খরচ',
    accountType: AccountType.expense,
  ),
  const _KeywordSubCategoryRule(
    <String>['কুরিয়ার', 'ডাক', 'courier'],
    Icons.local_shipping_rounded,
    'গ্যাজেট ও বিবিধ খরচ',
    accountType: AccountType.expense,
  ),
  const _KeywordSubCategoryRule(
    <String>['প্রিন্টিং', 'ফটোকপি', 'স্ক্যানিং', 'print'],
    Icons.print_rounded,
    'গ্যাজেট ও বিবিধ খরচ',
    accountType: AccountType.expense,
  ),
  const _KeywordSubCategoryRule(
    <String>['জরিমানা', 'পেনাল্টি', 'fine'],
    Icons.gavel_rounded,
    'গ্যাজেট ও বিবিধ খরচ',
    accountType: AccountType.expense,
  ),
];

_SubCategoryRule? _resolveSubCategoryRule(
  String name, {
  AccountType? accountType,
}) {
  final String norm = normalizeCategorySearchText(name);
  if (norm.isEmpty) {
    return null;
  }

  final _SubCategoryRule? exact = _exactSubCategoryRules[norm];
  if (exact != null &&
      (accountType == null ||
          exact.accountType == null ||
          exact.accountType == accountType)) {
    return exact;
  }

  for (final _KeywordSubCategoryRule rule in _keywordSubCategoryRules) {
    if (accountType != null &&
        rule.accountType != null &&
        rule.accountType != accountType) {
      continue;
    }
    for (final String keyword in rule.keywords) {
      if (norm.contains(normalizeCategorySearchText(keyword))) {
        return _SubCategoryRule(
          rule.icon,
          rule.group,
          accountType: rule.accountType,
        );
      }
    }
  }

  return exact;
}

/// Returns a specific, intuitive Material icon for the sub-category [name],
/// falling back cleanly to [iconForCategoryGroup] for unknown custom names.
IconData iconForSubCategory({
  required String name,
  String? group,
  AccountType? accountType,
}) {
  final _SubCategoryRule? matched = _resolveSubCategoryRule(
    name,
    accountType: accountType,
  );
  if (matched != null) {
    return matched.icon;
  }
  return iconForCategoryGroup(group);
}

/// Returns a harmonious accent color for the sub-category [name], preferring
/// the canonical [group] color when known and inferring the matching parent
/// group color from [name] when [group] is omitted.
Color colorForSubCategory({
  required String name,
  String? group,
  AccountType? accountType,
}) {
  if (group != null && group.trim().isNotEmpty) {
    final _CategoryGroupVisual? groupVisual =
        _visualByNormalizedGroup[normalizeCategorySearchText(group)];
    if (groupVisual != null) {
      return AppColors.readable(groupVisual.color);
    }
  }

  final _SubCategoryRule? matched = _resolveSubCategoryRule(
    name,
    accountType: accountType,
  );
  if (matched != null) {
    return colorForCategoryGroup(matched.group);
  }

  if (accountType == AccountType.income) {
    return AppColors.readable(_defaultIncomeFallbackColor);
  }
  return colorForCategoryGroup(group);
}
