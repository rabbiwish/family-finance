import '../../core/l10n/app_strings.dart';
import '../../core/money/paisa_formatter.dart';

/// Standard measurement units used in Bangladeshi kitchen markets (কাঁচাবাজার).
enum MarketUnit {
  kg(bnLabel: 'কেজি', enLabel: 'kg'),
  gram(bnLabel: 'গ্রাম', enLabel: 'g'),
  liter(bnLabel: 'লিটার', enLabel: 'L'),
  ml(bnLabel: 'মিলি', enLabel: 'ml'),
  piece(bnLabel: 'পিস', enLabel: 'pcs'),
  hali(bnLabel: 'হালি', enLabel: 'hali'),
  dozen(bnLabel: 'ডজন', enLabel: 'dozen'),
  bunch(bnLabel: 'আঁটি', enLabel: 'bunch'),
  pack(bnLabel: 'প্যাকেট', enLabel: 'pack'),
  bottle(bnLabel: 'বোতল', enLabel: 'bottle');

  const MarketUnit({
    required this.bnLabel,
    required this.enLabel,
  });

  final String bnLabel;
  final String enLabel;

  /// Returns the localized unit label for [locale].
  String label(AppLocale locale) => locale == AppLocale.bn ? bnLabel : enLabel;
}

/// A searchable Bangladeshi কাঁচাবাজার catalog item with smart default unit.
class MarketItemSuggestion {
  const MarketItemSuggestion({
    required this.bnName,
    required this.enName,
    required this.groupBn,
    required this.groupEn,
    required this.defaultUnit,
  });

  final String bnName;
  final String enName;
  final String groupBn;
  final String groupEn;
  final MarketUnit defaultUnit;

  /// Returns the item display name for [locale].
  String localizedName(AppLocale locale) =>
      locale == AppLocale.bn ? bnName : enName;

  /// Returns the group label for [locale].
  String localizedGroup(AppLocale locale) =>
      locale == AppLocale.bn ? groupBn : groupEn;
}

const String _groupVegBn = 'সবজি';
const String _groupVegEn = 'Vegetables';
const String _groupGreensBn = 'শাক ও পাতা';
const String _groupGreensEn = 'Leafy Greens & Herbs';
const String _groupFishBn = 'মাছ';
const String _groupFishEn = 'Fish';
const String _groupDryFishBn = 'শুঁটকি মাছ';
const String _groupDryFishEn = 'Dried Fish';
const String _groupMeatBn = 'মাংস ও ডিম';
const String _groupMeatEn = 'Meat & Eggs';
const String _groupFruitBn = 'ফলমূল';
const String _groupFruitEn = 'Fruits';
const String _groupSpiceBn = 'মসলা ও শুকনা বাজার';
const String _groupSpiceEn = 'Spices, Lentils & Dry Basics';

/// Complete 250-item Bangladeshi কাঁচাবাজার catalog across 7 market groups.
const List<MarketItemSuggestion> bangladeshiMarketCatalog =
    <MarketItemSuggestion>[
  // 1. সবজি / Vegetables (65 items)
  MarketItemSuggestion(
    bnName: 'আলু (ডায়মন্ড/কার্ডিনাল)',
    enName: 'Potato',
    groupBn: _groupVegBn,
    groupEn: _groupVegEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'লাল আলু / দেশি আলু',
    enName: 'Red Potato',
    groupBn: _groupVegBn,
    groupEn: _groupVegEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'মিষ্টি আলু',
    enName: 'Sweet Potato',
    groupBn: _groupVegBn,
    groupEn: _groupVegEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'পেঁয়াজ (দেশি/আমদানিকৃত)',
    enName: 'Onion',
    groupBn: _groupVegBn,
    groupEn: _groupVegEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'রসুন (দেশি/চায়না)',
    enName: 'Garlic',
    groupBn: _groupVegBn,
    groupEn: _groupVegEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'আদা',
    enName: 'Ginger',
    groupBn: _groupVegBn,
    groupEn: _groupVegEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'কাঁচা মরিচ',
    enName: 'Green Chili',
    groupBn: _groupVegBn,
    groupEn: _groupVegEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'টমেটো',
    enName: 'Tomato',
    groupBn: _groupVegBn,
    groupEn: _groupVegEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'কাঁচা টমেটো',
    enName: 'Raw Tomato',
    groupBn: _groupVegBn,
    groupEn: _groupVegEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'বেগুন (লম্বা/গোল)',
    enName: 'Eggplant / Brinjal',
    groupBn: _groupVegBn,
    groupEn: _groupVegEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'সাদা বেগুন',
    enName: 'White Brinjal',
    groupBn: _groupVegBn,
    groupEn: _groupVegEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'ঢেঁড়স',
    enName: "Okra / Lady's Finger",
    groupBn: _groupVegBn,
    groupEn: _groupVegEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'পটল',
    enName: 'Pointed Gourd',
    groupBn: _groupVegBn,
    groupEn: _groupVegEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'ঝিঙা',
    enName: 'Ridge Gourd',
    groupBn: _groupVegBn,
    groupEn: _groupVegEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'ধুন্দল',
    enName: 'Sponge Gourd',
    groupBn: _groupVegBn,
    groupEn: _groupVegEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'চিচিঙ্গা',
    enName: 'Snake Gourd',
    groupBn: _groupVegBn,
    groupEn: _groupVegEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'করলা',
    enName: 'Bitter Gourd',
    groupBn: _groupVegBn,
    groupEn: _groupVegEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'উচ্ছে',
    enName: 'Small Bitter Gourd',
    groupBn: _groupVegBn,
    groupEn: _groupVegEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'লাউ',
    enName: 'Bottle Gourd',
    groupBn: _groupVegBn,
    groupEn: _groupVegEn,
    defaultUnit: MarketUnit.piece,
  ),
  MarketItemSuggestion(
    bnName: 'চালকুমড়া',
    enName: 'Ash Gourd / Wax Gourd',
    groupBn: _groupVegBn,
    groupEn: _groupVegEn,
    defaultUnit: MarketUnit.piece,
  ),
  MarketItemSuggestion(
    bnName: 'মিষ্টি কুমড়া',
    enName: 'Sweet Pumpkin',
    groupBn: _groupVegBn,
    groupEn: _groupVegEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'কাঁচা পেঁপে',
    enName: 'Papaya',
    groupBn: _groupVegBn,
    groupEn: _groupVegEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'কাঁচকলা',
    enName: 'Raw Banana / Plantain',
    groupBn: _groupVegBn,
    groupEn: _groupVegEn,
    defaultUnit: MarketUnit.hali,
  ),
  MarketItemSuggestion(
    bnName: 'শসা',
    enName: 'Cucumber',
    groupBn: _groupVegBn,
    groupEn: _groupVegEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'ক্ষীরা',
    enName: 'Khira',
    groupBn: _groupVegBn,
    groupEn: _groupVegEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'গাজর',
    enName: 'Carrot',
    groupBn: _groupVegBn,
    groupEn: _groupVegEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'মুলা',
    enName: 'Radish',
    groupBn: _groupVegBn,
    groupEn: _groupVegEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'ফুলকপি',
    enName: 'Cauliflower',
    groupBn: _groupVegBn,
    groupEn: _groupVegEn,
    defaultUnit: MarketUnit.piece,
  ),
  MarketItemSuggestion(
    bnName: 'বাঁধাকপি',
    enName: 'Cabbage',
    groupBn: _groupVegBn,
    groupEn: _groupVegEn,
    defaultUnit: MarketUnit.piece,
  ),
  MarketItemSuggestion(
    bnName: 'লাল বাঁধাকপি',
    enName: 'Red Cabbage',
    groupBn: _groupVegBn,
    groupEn: _groupVegEn,
    defaultUnit: MarketUnit.piece,
  ),
  MarketItemSuggestion(
    bnName: 'ব্রকলি',
    enName: 'Broccoli',
    groupBn: _groupVegBn,
    groupEn: _groupVegEn,
    defaultUnit: MarketUnit.piece,
  ),
  MarketItemSuggestion(
    bnName: 'ক্যাপসিকাম (সবুজ/লাল/হলুদ)',
    enName: 'Capsicum / Bell Pepper',
    groupBn: _groupVegBn,
    groupEn: _groupVegEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'শিম',
    enName: 'Hyacinth Bean',
    groupBn: _groupVegBn,
    groupEn: _groupVegEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'বরবটি',
    enName: 'Yardlong Bean',
    groupBn: _groupVegBn,
    groupEn: _groupVegEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'ফ্রেঞ্চ বিন / ঝাড় শিম',
    enName: 'French Bean',
    groupBn: _groupVegBn,
    groupEn: _groupVegEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'মটরশুঁটি',
    enName: 'Green Peas',
    groupBn: _groupVegBn,
    groupEn: _groupVegEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'সজনে ডাঁটা',
    enName: 'Drumstick',
    groupBn: _groupVegBn,
    groupEn: _groupVegEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'কাঁকরোল',
    enName: 'Teasel Gourd',
    groupBn: _groupVegBn,
    groupEn: _groupVegEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'কচুর মুখী',
    enName: 'Taro Root / Eddoe',
    groupBn: _groupVegBn,
    groupEn: _groupVegEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'ওলকচু',
    enName: 'Elephant Foot Yam',
    groupBn: _groupVegBn,
    groupEn: _groupVegEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'কচুর লতি',
    enName: 'Taro Stolon',
    groupBn: _groupVegBn,
    groupEn: _groupVegEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'মানকচু',
    enName: 'Giant Taro',
    groupBn: _groupVegBn,
    groupEn: _groupVegEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'ওলকপি / শালগম',
    enName: 'Kohlrabi / Turnip',
    groupBn: _groupVegBn,
    groupEn: _groupVegEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'বিটরুট',
    enName: 'Beetroot',
    groupBn: _groupVegBn,
    groupEn: _groupVegEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'কলার মোচা',
    enName: 'Banana Blossom',
    groupBn: _groupVegBn,
    groupEn: _groupVegEn,
    defaultUnit: MarketUnit.piece,
  ),
  MarketItemSuggestion(
    bnName: 'থোড়',
    enName: 'Banana Stem',
    groupBn: _groupVegBn,
    groupEn: _groupVegEn,
    defaultUnit: MarketUnit.piece,
  ),
  MarketItemSuggestion(
    bnName: 'কাঁঠাল / এঁচোড় (কাঁচা)',
    enName: 'Jackfruit',
    groupBn: _groupVegBn,
    groupEn: _groupVegEn,
    defaultUnit: MarketUnit.piece,
  ),
  MarketItemSuggestion(
    bnName: 'আমড়া',
    enName: 'Hog Plum',
    groupBn: _groupVegBn,
    groupEn: _groupVegEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'জলপাই',
    enName: 'Olive',
    groupBn: _groupVegBn,
    groupEn: _groupVegEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'কামরাঙা',
    enName: 'Carambola / Starfruit',
    groupBn: _groupVegBn,
    groupEn: _groupVegEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'চালতা',
    enName: 'Elephant Apple',
    groupBn: _groupVegBn,
    groupEn: _groupVegEn,
    defaultUnit: MarketUnit.piece,
  ),
  MarketItemSuggestion(
    bnName: 'কাঁচা তেঁতুল',
    enName: 'Tamarind',
    groupBn: _groupVegBn,
    groupEn: _groupVegEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'কাঁচা আম',
    enName: 'Raw Mango',
    groupBn: _groupVegBn,
    groupEn: _groupVegEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'লেবু (কাগজি/এলাচি/কলম্বো)',
    enName: 'Lemon',
    groupBn: _groupVegBn,
    groupEn: _groupVegEn,
    defaultUnit: MarketUnit.hali,
  ),
  MarketItemSuggestion(
    bnName: 'মাশরুম',
    enName: 'Mushroom',
    groupBn: _groupVegBn,
    groupEn: _groupVegEn,
    defaultUnit: MarketUnit.pack,
  ),
  MarketItemSuggestion(
    bnName: 'বেবি কর্ন',
    enName: 'Baby Corn',
    groupBn: _groupVegBn,
    groupEn: _groupVegEn,
    defaultUnit: MarketUnit.pack,
  ),
  MarketItemSuggestion(
    bnName: 'মিষ্টি ভুট্টা',
    enName: 'Sweet Corn',
    groupBn: _groupVegBn,
    groupEn: _groupVegEn,
    defaultUnit: MarketUnit.piece,
  ),
  MarketItemSuggestion(
    bnName: 'স্কোয়াশ',
    enName: 'Chayote',
    groupBn: _groupVegBn,
    groupEn: _groupVegEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'তেলাকুচা ফল',
    enName: 'Ivy Gourd',
    groupBn: _groupVegBn,
    groupEn: _groupVegEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'আলকুশি / শিম জাতীয় সবজি',
    enName: 'Velvet Bean',
    groupBn: _groupVegBn,
    groupEn: _groupVegEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'গুচ্ছ শিম',
    enName: 'Cluster Beans',
    groupBn: _groupVegBn,
    groupEn: _groupVegEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'কাঁঠালের বিচি',
    enName: 'Green Jackfruit Seeds',
    groupBn: _groupVegBn,
    groupEn: _groupVegEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'পদ্ম ডাঁটা / শাপলা',
    enName: 'Lotus Stem',
    groupBn: _groupVegBn,
    groupEn: _groupVegEn,
    defaultUnit: MarketUnit.bunch,
  ),
  MarketItemSuggestion(
    bnName: 'শাপলা',
    enName: 'Water Lily Stem',
    groupBn: _groupVegBn,
    groupEn: _groupVegEn,
    defaultUnit: MarketUnit.bunch,
  ),
  MarketItemSuggestion(
    bnName: 'মাটির নিচের আলু / গাঁটি কচু',
    enName: 'Wild Yam',
    groupBn: _groupVegBn,
    groupEn: _groupVegEn,
    defaultUnit: MarketUnit.kg,
  ),

  // 2. শাক ও পাতা / Leafy Greens & Herbs (30 items)
  MarketItemSuggestion(
    bnName: 'লাল শাক',
    enName: 'Red Amaranth',
    groupBn: _groupGreensBn,
    groupEn: _groupGreensEn,
    defaultUnit: MarketUnit.bunch,
  ),
  MarketItemSuggestion(
    bnName: 'সবুজ ডাঁটা শাক',
    enName: 'Green Amaranth',
    groupBn: _groupGreensBn,
    groupEn: _groupGreensEn,
    defaultUnit: MarketUnit.bunch,
  ),
  MarketItemSuggestion(
    bnName: 'পুঁই শাক',
    enName: 'Malabar Spinach',
    groupBn: _groupGreensBn,
    groupEn: _groupGreensEn,
    defaultUnit: MarketUnit.bunch,
  ),
  MarketItemSuggestion(
    bnName: 'কলমি শাক',
    enName: 'Water Spinach',
    groupBn: _groupGreensBn,
    groupEn: _groupGreensEn,
    defaultUnit: MarketUnit.bunch,
  ),
  MarketItemSuggestion(
    bnName: 'পালং শাক',
    enName: 'Spinach',
    groupBn: _groupGreensBn,
    groupEn: _groupGreensEn,
    defaultUnit: MarketUnit.bunch,
  ),
  MarketItemSuggestion(
    bnName: 'লাউ শাক',
    enName: 'Bottle Gourd Leaves',
    groupBn: _groupGreensBn,
    groupEn: _groupGreensEn,
    defaultUnit: MarketUnit.bunch,
  ),
  MarketItemSuggestion(
    bnName: 'কুমড়া শাক',
    enName: 'Pumpkin Leaves',
    groupBn: _groupGreensBn,
    groupEn: _groupGreensEn,
    defaultUnit: MarketUnit.bunch,
  ),
  MarketItemSuggestion(
    bnName: 'পাট শাক',
    enName: 'Jute Leaves',
    groupBn: _groupGreensBn,
    groupEn: _groupGreensEn,
    defaultUnit: MarketUnit.bunch,
  ),
  MarketItemSuggestion(
    bnName: 'কচু শাক',
    enName: 'Taro Leaves',
    groupBn: _groupGreensBn,
    groupEn: _groupGreensEn,
    defaultUnit: MarketUnit.bunch,
  ),
  MarketItemSuggestion(
    bnName: 'মুলা শাক',
    enName: 'Radish Leaves',
    groupBn: _groupGreensBn,
    groupEn: _groupGreensEn,
    defaultUnit: MarketUnit.bunch,
  ),
  MarketItemSuggestion(
    bnName: 'সরিষা শাক',
    enName: 'Mustard Greens',
    groupBn: _groupGreensBn,
    groupEn: _groupGreensEn,
    defaultUnit: MarketUnit.bunch,
  ),
  MarketItemSuggestion(
    bnName: 'মেথি শাক',
    enName: 'Fenugreek Leaves',
    groupBn: _groupGreensBn,
    groupEn: _groupGreensEn,
    defaultUnit: MarketUnit.bunch,
  ),
  MarketItemSuggestion(
    bnName: 'বথুয়া শাক',
    enName: "Bathua / Lamb's Quarters",
    groupBn: _groupGreensBn,
    groupEn: _groupGreensEn,
    defaultUnit: MarketUnit.bunch,
  ),
  MarketItemSuggestion(
    bnName: 'ঢেঁকি শাক',
    enName: 'Dheki Shak / Fern',
    groupBn: _groupGreensBn,
    groupEn: _groupGreensEn,
    defaultUnit: MarketUnit.bunch,
  ),
  MarketItemSuggestion(
    bnName: 'হেলেঞ্চা শাক',
    enName: 'Helencha / Buffalo Spinach',
    groupBn: _groupGreensBn,
    groupEn: _groupGreensEn,
    defaultUnit: MarketUnit.bunch,
  ),
  MarketItemSuggestion(
    bnName: 'মালঞ্চ শাক',
    enName: 'Malancha Shak',
    groupBn: _groupGreensBn,
    groupEn: _groupGreensEn,
    defaultUnit: MarketUnit.bunch,
  ),
  MarketItemSuggestion(
    bnName: 'থানকুনি পাতা',
    enName: 'Brahmi / Thankuni Leaves',
    groupBn: _groupGreensBn,
    groupEn: _groupGreensEn,
    defaultUnit: MarketUnit.bunch,
  ),
  MarketItemSuggestion(
    bnName: 'নিম পাতা',
    enName: 'Neem Leaves',
    groupBn: _groupGreensBn,
    groupEn: _groupGreensEn,
    defaultUnit: MarketUnit.bunch,
  ),
  MarketItemSuggestion(
    bnName: 'ধনেপাতা',
    enName: 'Coriander Leaves',
    groupBn: _groupGreensBn,
    groupEn: _groupGreensEn,
    defaultUnit: MarketUnit.bunch,
  ),
  MarketItemSuggestion(
    bnName: 'বিলাতি ধনেপাতা',
    enName: 'Culantro / Mexican Coriander',
    groupBn: _groupGreensBn,
    groupEn: _groupGreensEn,
    defaultUnit: MarketUnit.bunch,
  ),
  MarketItemSuggestion(
    bnName: 'পুদিনা পাতা',
    enName: 'Mint Leaves',
    groupBn: _groupGreensBn,
    groupEn: _groupGreensEn,
    defaultUnit: MarketUnit.bunch,
  ),
  MarketItemSuggestion(
    bnName: 'পেঁয়াজ কলি / পেঁয়াজ পাতা',
    enName: 'Spring Onion / Scallion',
    groupBn: _groupGreensBn,
    groupEn: _groupGreensEn,
    defaultUnit: MarketUnit.bunch,
  ),
  MarketItemSuggestion(
    bnName: 'রসুন পাতা',
    enName: 'Garlic Chives',
    groupBn: _groupGreensBn,
    groupEn: _groupGreensEn,
    defaultUnit: MarketUnit.bunch,
  ),
  MarketItemSuggestion(
    bnName: 'কারি পাতা',
    enName: 'Curry Leaves',
    groupBn: _groupGreensBn,
    groupEn: _groupGreensEn,
    defaultUnit: MarketUnit.bunch,
  ),
  MarketItemSuggestion(
    bnName: 'কাঁচা তেজপাতা',
    enName: 'Bay Leaves',
    groupBn: _groupGreensBn,
    groupEn: _groupGreensEn,
    defaultUnit: MarketUnit.bunch,
  ),
  MarketItemSuggestion(
    bnName: 'লেমনগ্রাস',
    enName: 'Lemongrass',
    groupBn: _groupGreensBn,
    groupEn: _groupGreensEn,
    defaultUnit: MarketUnit.bunch,
  ),
  MarketItemSuggestion(
    bnName: 'লেটুস পাতা',
    enName: 'Lettuce',
    groupBn: _groupGreensBn,
    groupEn: _groupGreensEn,
    defaultUnit: MarketUnit.bunch,
  ),
  MarketItemSuggestion(
    bnName: 'সেলারি পাতা',
    enName: 'Celery',
    groupBn: _groupGreensBn,
    groupEn: _groupGreensEn,
    defaultUnit: MarketUnit.bunch,
  ),
  MarketItemSuggestion(
    bnName: 'পার্সলে পাতা',
    enName: 'Parsley',
    groupBn: _groupGreensBn,
    groupEn: _groupGreensEn,
    defaultUnit: MarketUnit.bunch,
  ),
  MarketItemSuggestion(
    bnName: 'চুকাই পাতা / টক পাতা',
    enName: 'Sorrel Leaves',
    groupBn: _groupGreensBn,
    groupEn: _groupGreensEn,
    defaultUnit: MarketUnit.bunch,
  ),

  // 3. মাছ / Fish (55 items)
  MarketItemSuggestion(
    bnName: 'ইলিশ',
    enName: 'Hilsa',
    groupBn: _groupFishBn,
    groupEn: _groupFishEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'রুই',
    enName: 'Rohu',
    groupBn: _groupFishBn,
    groupEn: _groupFishEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'কাতলা',
    enName: 'Catla',
    groupBn: _groupFishBn,
    groupEn: _groupFishEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'মৃগেল',
    enName: 'Mrigal',
    groupBn: _groupFishBn,
    groupEn: _groupFishEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'কালবাউশ',
    enName: 'Kalibaus',
    groupBn: _groupFishBn,
    groupEn: _groupFishEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'পাঙ্গাস',
    enName: 'Pangasius',
    groupBn: _groupFishBn,
    groupEn: _groupFishEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'তেলাপিয়া',
    enName: 'Tilapia',
    groupBn: _groupFishBn,
    groupEn: _groupFishEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'কই মাছ (দেশি/ফার্ম)',
    enName: 'Climbing Perch',
    groupBn: _groupFishBn,
    groupEn: _groupFishEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'শিং মাছ',
    enName: 'Stinging Catfish',
    groupBn: _groupFishBn,
    groupEn: _groupFishEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'মাগুর মাছ',
    enName: 'Walking Catfish',
    groupBn: _groupFishBn,
    groupEn: _groupFishEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'পাবদা মাছ',
    enName: 'Pabda / Butter Catfish',
    groupBn: _groupFishBn,
    groupEn: _groupFishEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'গুলশা মাছ',
    enName: 'Gulsha / Gangetic Mystus',
    groupBn: _groupFishBn,
    groupEn: _groupFishEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'টেংরা মাছ',
    enName: 'Tengra',
    groupBn: _groupFishBn,
    groupEn: _groupFishEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'বুজুরি টেংরা',
    enName: 'Mystus / Buzuri Tengra',
    groupBn: _groupFishBn,
    groupEn: _groupFishEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'বোয়াল মাছ',
    enName: 'Wallago Catfish',
    groupBn: _groupFishBn,
    groupEn: _groupFishEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'আইড় মাছ',
    enName: 'Giant River-Catfish',
    groupBn: _groupFishBn,
    groupEn: _groupFishEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'রিটা মাছ',
    enName: 'Rita Fish',
    groupBn: _groupFishBn,
    groupEn: _groupFishEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'চিতল মাছ',
    enName: 'Featherback',
    groupBn: _groupFishBn,
    groupEn: _groupFishEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'ফলি মাছ',
    enName: 'Bronze Featherback',
    groupBn: _groupFishBn,
    groupEn: _groupFishEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'শোল মাছ',
    enName: 'Snakehead Murrel',
    groupBn: _groupFishBn,
    groupEn: _groupFishEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'টাকি মাছ',
    enName: 'Spotted Snakehead',
    groupBn: _groupFishBn,
    groupEn: _groupFishEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'গজার মাছ',
    enName: 'Great Snakehead',
    groupBn: _groupFishBn,
    groupEn: _groupFishEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'বাইম মাছ',
    enName: 'Spiny Eel',
    groupBn: _groupFishBn,
    groupEn: _groupFishEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'তারা বাইম',
    enName: 'Tire Track Eel',
    groupBn: _groupFishBn,
    groupEn: _groupFishEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'মলা মাছ',
    enName: 'Mola Carplet',
    groupBn: _groupFishBn,
    groupEn: _groupFishEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'ঢেলা মাছ',
    enName: 'Dhela Fish',
    groupBn: _groupFishBn,
    groupEn: _groupFishEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'কাচকি মাছ',
    enName: 'Kachki / Ganges River Sprat',
    groupBn: _groupFishBn,
    groupEn: _groupFishEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'বাতাসি মাছ',
    enName: 'Batasio',
    groupBn: _groupFishBn,
    groupEn: _groupFishEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'কাজলি',
    enName: 'Kajoli',
    groupBn: _groupFishBn,
    groupEn: _groupFishEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'চাপিলা মাছ',
    enName: 'Chapila',
    groupBn: _groupFishBn,
    groupEn: _groupFishEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'পুঁটি মাছ',
    enName: 'Puti / Barb',
    groupBn: _groupFishBn,
    groupEn: _groupFishEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'সরপুঁটি',
    enName: 'Olive Barb',
    groupBn: _groupFishBn,
    groupEn: _groupFishEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'বেলে মাছ',
    enName: 'Bele / Tank Goby',
    groupBn: _groupFishBn,
    groupEn: _groupFishEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'বাটা মাছ',
    enName: 'Bata Fish',
    groupBn: _groupFishBn,
    groupEn: _groupFishEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'খরসুলা মাছ',
    enName: 'Khorsula / Mullet',
    groupBn: _groupFishBn,
    groupEn: _groupFishEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'গ্রাস কার্প',
    enName: 'Grass Carp',
    groupBn: _groupFishBn,
    groupEn: _groupFishEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'সিলভার কার্প',
    enName: 'Silver Carp',
    groupBn: _groupFishBn,
    groupEn: _groupFishEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'কার্পু মাছ',
    enName: 'Common Carp',
    groupBn: _groupFishBn,
    groupEn: _groupFishEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'মিরর কার্প',
    enName: 'Mirror Carp',
    groupBn: _groupFishBn,
    groupEn: _groupFishEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'রূপচাঁদা মাছ',
    enName: 'Rupchanda / Pomfret',
    groupBn: _groupFishBn,
    groupEn: _groupFishEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'কোরাল / ভেটকি মাছ',
    enName: 'Koral / Barramundi',
    groupBn: _groupFishBn,
    groupEn: _groupFishEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'পোয়া মাছ',
    enName: 'Poa / Croaker',
    groupBn: _groupFishBn,
    groupEn: _groupFishEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'লইট্টা মাছ',
    enName: 'Loitta / Bombay Duck',
    groupBn: _groupFishBn,
    groupEn: _groupFishEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'টুনা মাছ',
    enName: 'Tuna',
    groupBn: _groupFishBn,
    groupEn: _groupFishEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'সুরমা মাছ',
    enName: 'Surma / King Mackerel',
    groupBn: _groupFishBn,
    groupEn: _groupFishEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'লাক্ষা মাছ',
    enName: 'Lakka / Indian Salmon',
    groupBn: _groupFishBn,
    groupEn: _groupFishEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'ছুরি মাছ',
    enName: 'Churi / Ribbon Fish',
    groupBn: _groupFishBn,
    groupEn: _groupFishEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'তপসে মাছ',
    enName: 'Taposi / Paradise Threadfin',
    groupBn: _groupFishBn,
    groupEn: _groupFishEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'বাগদা চিংড়ি',
    enName: 'Giant Tiger Prawn',
    groupBn: _groupFishBn,
    groupEn: _groupFishEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'গলদা চিংড়ি',
    enName: 'Giant Freshwater Prawn',
    groupBn: _groupFishBn,
    groupEn: _groupFishEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'কুঁচো চিংড়ি / হরিণা চিংড়ি',
    enName: 'Small Shrimp',
    groupBn: _groupFishBn,
    groupEn: _groupFishEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'চাকা চিংড়ি',
    enName: 'Chaka Chingri',
    groupBn: _groupFishBn,
    groupEn: _groupFishEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'কাঁকড়া',
    enName: 'Crab',
    groupBn: _groupFishBn,
    groupEn: _groupFishEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'স্কুইড',
    enName: 'Squid',
    groupBn: _groupFishBn,
    groupEn: _groupFishEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'চেলা মাছ',
    enName: 'Chela Fish',
    groupBn: _groupFishBn,
    groupEn: _groupFishEn,
    defaultUnit: MarketUnit.kg,
  ),

  // 4. শুঁটকি মাছ / Dried Fish (15 items)
  MarketItemSuggestion(
    bnName: 'লইট্টা শুঁটকি',
    enName: 'Dried Bombay Duck',
    groupBn: _groupDryFishBn,
    groupEn: _groupDryFishEn,
    defaultUnit: MarketUnit.gram,
  ),
  MarketItemSuggestion(
    bnName: 'ছুরি শুঁটকি',
    enName: 'Dried Ribbon Fish',
    groupBn: _groupDryFishBn,
    groupEn: _groupDryFishEn,
    defaultUnit: MarketUnit.gram,
  ),
  MarketItemSuggestion(
    bnName: 'চিংড়ি শুঁটকি / বালাচাও',
    enName: 'Dried Shrimp',
    groupBn: _groupDryFishBn,
    groupEn: _groupDryFishEn,
    defaultUnit: MarketUnit.gram,
  ),
  MarketItemSuggestion(
    bnName: 'কাচকি শুঁটকি',
    enName: 'Dried Kachki',
    groupBn: _groupDryFishBn,
    groupEn: _groupDryFishEn,
    defaultUnit: MarketUnit.gram,
  ),
  MarketItemSuggestion(
    bnName: 'মলা শুঁটকি',
    enName: 'Dried Mola',
    groupBn: _groupDryFishBn,
    groupEn: _groupDryFishEn,
    defaultUnit: MarketUnit.gram,
  ),
  MarketItemSuggestion(
    bnName: 'পুঁটি শুঁটকি',
    enName: 'Dried Puti',
    groupBn: _groupDryFishBn,
    groupEn: _groupDryFishEn,
    defaultUnit: MarketUnit.gram,
  ),
  MarketItemSuggestion(
    bnName: 'চ্যাপা শুঁটকি',
    enName: 'Fermented Puti',
    groupBn: _groupDryFishBn,
    groupEn: _groupDryFishEn,
    defaultUnit: MarketUnit.gram,
  ),
  MarketItemSuggestion(
    bnName: 'বাঁশপাতা শুঁটকি',
    enName: 'Dried Fermented Puti in Bamboo',
    groupBn: _groupDryFishBn,
    groupEn: _groupDryFishEn,
    defaultUnit: MarketUnit.gram,
  ),
  MarketItemSuggestion(
    bnName: 'রূপচাঁদা শুঁটকি',
    enName: 'Dried Pomfret',
    groupBn: _groupDryFishBn,
    groupEn: _groupDryFishEn,
    defaultUnit: MarketUnit.gram,
  ),
  MarketItemSuggestion(
    bnName: 'পোয়া শুঁটকি',
    enName: 'Dried Croaker',
    groupBn: _groupDryFishBn,
    groupEn: _groupDryFishEn,
    defaultUnit: MarketUnit.gram,
  ),
  MarketItemSuggestion(
    bnName: 'ফলি শুঁটকি',
    enName: 'Dried Featherback',
    groupBn: _groupDryFishBn,
    groupEn: _groupDryFishEn,
    defaultUnit: MarketUnit.gram,
  ),
  MarketItemSuggestion(
    bnName: 'বাইম শুঁটকি',
    enName: 'Dried Baim',
    groupBn: _groupDryFishBn,
    groupEn: _groupDryFishEn,
    defaultUnit: MarketUnit.gram,
  ),
  MarketItemSuggestion(
    bnName: 'টেংরা শুঁটকি',
    enName: 'Dried Tengra',
    groupBn: _groupDryFishBn,
    groupEn: _groupDryFishEn,
    defaultUnit: MarketUnit.gram,
  ),
  MarketItemSuggestion(
    bnName: 'নোনা ইলিশ',
    enName: 'Dried Hilsa / Salted Hilsa',
    groupBn: _groupDryFishBn,
    groupEn: _groupDryFishEn,
    defaultUnit: MarketUnit.gram,
  ),
  MarketItemSuggestion(
    bnName: 'ফাইস্যা শুঁটকি',
    enName: 'Dried Faissa',
    groupBn: _groupDryFishBn,
    groupEn: _groupDryFishEn,
    defaultUnit: MarketUnit.gram,
  ),

  // 5. মাংস ও ডিম / Meat & Eggs (20 items)
  MarketItemSuggestion(
    bnName: 'ব্রয়লার মুরগি',
    enName: 'Broiler Chicken',
    groupBn: _groupMeatBn,
    groupEn: _groupMeatEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'সোনালী মুরগি',
    enName: 'Sonali Chicken',
    groupBn: _groupMeatBn,
    groupEn: _groupMeatEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'দেশি মুরগি',
    enName: 'Deshi / Country Chicken',
    groupBn: _groupMeatBn,
    groupEn: _groupMeatEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'লেয়ার মুরগি',
    enName: 'Layer Chicken',
    groupBn: _groupMeatBn,
    groupEn: _groupMeatEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'কক মুরগি',
    enName: 'Cock / Rooster',
    groupBn: _groupMeatBn,
    groupEn: _groupMeatEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'হাঁস (পাতিহাঁস/রাজহাঁস)',
    enName: 'Duck',
    groupBn: _groupMeatBn,
    groupEn: _groupMeatEn,
    defaultUnit: MarketUnit.piece,
  ),
  MarketItemSuggestion(
    bnName: 'কবুতর',
    enName: 'Pigeon',
    groupBn: _groupMeatBn,
    groupEn: _groupMeatEn,
    defaultUnit: MarketUnit.piece,
  ),
  MarketItemSuggestion(
    bnName: 'কোয়েল পাখি',
    enName: 'Quail',
    groupBn: _groupMeatBn,
    groupEn: _groupMeatEn,
    defaultUnit: MarketUnit.piece,
  ),
  MarketItemSuggestion(
    bnName: 'গরুর মাংস (হাড়সহ)',
    enName: 'Beef - Regular',
    groupBn: _groupMeatBn,
    groupEn: _groupMeatEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'গরুর সলিড মাংস',
    enName: 'Boneless Beef',
    groupBn: _groupMeatBn,
    groupEn: _groupMeatEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'গরুর কলিজা',
    enName: 'Beef Liver',
    groupBn: _groupMeatBn,
    groupEn: _groupMeatEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'গরুর ভুঁড়ি / বট',
    enName: 'Beef Tripe',
    groupBn: _groupMeatBn,
    groupEn: _groupMeatEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'গরুর পায়া / নলি',
    enName: 'Beef Trotters / Paya',
    groupBn: _groupMeatBn,
    groupEn: _groupMeatEn,
    defaultUnit: MarketUnit.piece,
  ),
  MarketItemSuggestion(
    bnName: 'গরুর মগজ',
    enName: 'Beef Brain',
    groupBn: _groupMeatBn,
    groupEn: _groupMeatEn,
    defaultUnit: MarketUnit.piece,
  ),
  MarketItemSuggestion(
    bnName: 'খাসির মাংস',
    enName: 'Mutton / Goat Meat',
    groupBn: _groupMeatBn,
    groupEn: _groupMeatEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'খাসির কলিজা',
    enName: 'Mutton Liver',
    groupBn: _groupMeatBn,
    groupEn: _groupMeatEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'খাসির পায়া',
    enName: 'Mutton Trotters',
    groupBn: _groupMeatBn,
    groupEn: _groupMeatEn,
    defaultUnit: MarketUnit.piece,
  ),
  MarketItemSuggestion(
    bnName: 'ফার্মের মুরগির ডিম (লাল/সাদা)',
    enName: 'Farm Chicken Eggs',
    groupBn: _groupMeatBn,
    groupEn: _groupMeatEn,
    defaultUnit: MarketUnit.dozen,
  ),
  MarketItemSuggestion(
    bnName: 'দেশি মুরগির ডিম',
    enName: 'Deshi Chicken Eggs',
    groupBn: _groupMeatBn,
    groupEn: _groupMeatEn,
    defaultUnit: MarketUnit.hali,
  ),
  MarketItemSuggestion(
    bnName: 'হাঁসের ডিম',
    enName: 'Duck Eggs',
    groupBn: _groupMeatBn,
    groupEn: _groupMeatEn,
    defaultUnit: MarketUnit.hali,
  ),

  // 6. ফলমূল / Fruits (40 items)
  MarketItemSuggestion(
    bnName: 'সাগর কলা',
    enName: 'Banana - Sagar',
    groupBn: _groupFruitBn,
    groupEn: _groupFruitEn,
    defaultUnit: MarketUnit.hali,
  ),
  MarketItemSuggestion(
    bnName: 'সবরি কলা',
    enName: 'Banana - Sabri',
    groupBn: _groupFruitBn,
    groupEn: _groupFruitEn,
    defaultUnit: MarketUnit.hali,
  ),
  MarketItemSuggestion(
    bnName: 'চাঁপা কলা',
    enName: 'Banana - Champa',
    groupBn: _groupFruitBn,
    groupEn: _groupFruitEn,
    defaultUnit: MarketUnit.hali,
  ),
  MarketItemSuggestion(
    bnName: 'বাংলা কলা',
    enName: 'Banana - Bangla',
    groupBn: _groupFruitBn,
    groupEn: _groupFruitEn,
    defaultUnit: MarketUnit.hali,
  ),
  MarketItemSuggestion(
    bnName: 'পাকা পেঁপে',
    enName: 'Ripe Papaya',
    groupBn: _groupFruitBn,
    groupEn: _groupFruitEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'পেয়ারা (কাজী/থাই/দেশি)',
    enName: 'Guava',
    groupBn: _groupFruitBn,
    groupEn: _groupFruitEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'আপেল (ফুজি/গালা/সবুজ)',
    enName: 'Apple',
    groupBn: _groupFruitBn,
    groupEn: _groupFruitEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'কমলা (দেশি/চায়না/দার্জিলিং)',
    enName: 'Orange',
    groupBn: _groupFruitBn,
    groupEn: _groupFruitEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'মাল্টা',
    enName: 'Malta / Sweet Orange',
    groupBn: _groupFruitBn,
    groupEn: _groupFruitEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'আনারস (জলডুগি/ক্যালেন্ডার)',
    enName: 'Pineapple',
    groupBn: _groupFruitBn,
    groupEn: _groupFruitEn,
    defaultUnit: MarketUnit.piece,
  ),
  MarketItemSuggestion(
    bnName: 'তরমুজ',
    enName: 'Watermelon',
    groupBn: _groupFruitBn,
    groupEn: _groupFruitEn,
    defaultUnit: MarketUnit.piece,
  ),
  MarketItemSuggestion(
    bnName: 'বাঙ্গি',
    enName: 'Muskmelon / Bangi',
    groupBn: _groupFruitBn,
    groupEn: _groupFruitEn,
    defaultUnit: MarketUnit.piece,
  ),
  MarketItemSuggestion(
    bnName: 'পাকা আম (হিমসাগর/ল্যাংড়া/আম্রপালি/হাড়িভাঙ্গা)',
    enName: 'Ripe Mango',
    groupBn: _groupFruitBn,
    groupEn: _groupFruitEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'পাকা কাঁঠাল',
    enName: 'Ripe Jackfruit',
    groupBn: _groupFruitBn,
    groupEn: _groupFruitEn,
    defaultUnit: MarketUnit.piece,
  ),
  MarketItemSuggestion(
    bnName: 'লিচু',
    enName: 'Lychee',
    groupBn: _groupFruitBn,
    groupEn: _groupFruitEn,
    defaultUnit: MarketUnit.piece,
  ),
  MarketItemSuggestion(
    bnName: 'কালোজাম',
    enName: 'Black Plum / Jamun',
    groupBn: _groupFruitBn,
    groupEn: _groupFruitEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'আনার / ডালিম',
    enName: 'Pomegranate',
    groupBn: _groupFruitBn,
    groupEn: _groupFruitEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'আঙুর (সবুজ/কালো)',
    enName: 'Grapes',
    groupBn: _groupFruitBn,
    groupEn: _groupFruitEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'ড্রাগন ফল',
    enName: 'Dragon Fruit',
    groupBn: _groupFruitBn,
    groupEn: _groupFruitEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'জাম্বুরা / বাতাবি লেবু',
    enName: 'Pomelo',
    groupBn: _groupFruitBn,
    groupEn: _groupFruitEn,
    defaultUnit: MarketUnit.piece,
  ),
  MarketItemSuggestion(
    bnName: 'কুল / বরই',
    enName: 'Jujube / Boroi',
    groupBn: _groupFruitBn,
    groupEn: _groupFruitEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'বেল',
    enName: 'Wood Apple',
    groupBn: _groupFruitBn,
    groupEn: _groupFruitEn,
    defaultUnit: MarketUnit.piece,
  ),
  MarketItemSuggestion(
    bnName: 'কদবেল',
    enName: 'Elephant Apple / Kodbel',
    groupBn: _groupFruitBn,
    groupEn: _groupFruitEn,
    defaultUnit: MarketUnit.piece,
  ),
  MarketItemSuggestion(
    bnName: 'আতা ফল / শরিফা',
    enName: 'Custard Apple',
    groupBn: _groupFruitBn,
    groupEn: _groupFruitEn,
    defaultUnit: MarketUnit.piece,
  ),
  MarketItemSuggestion(
    bnName: 'সফেদা',
    enName: 'Sapodilla',
    groupBn: _groupFruitBn,
    groupEn: _groupFruitEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'তালশাঁস',
    enName: 'Palm Fruit / Ice Apple',
    groupBn: _groupFruitBn,
    groupEn: _groupFruitEn,
    defaultUnit: MarketUnit.piece,
  ),
  MarketItemSuggestion(
    bnName: 'পাকা তাল',
    enName: 'Ripe Palmyra Palm',
    groupBn: _groupFruitBn,
    groupEn: _groupFruitEn,
    defaultUnit: MarketUnit.piece,
  ),
  MarketItemSuggestion(
    bnName: 'ডাব',
    enName: 'Green Coconut',
    groupBn: _groupFruitBn,
    groupEn: _groupFruitEn,
    defaultUnit: MarketUnit.piece,
  ),
  MarketItemSuggestion(
    bnName: 'নারকেল',
    enName: 'Mature Coconut',
    groupBn: _groupFruitBn,
    groupEn: _groupFruitEn,
    defaultUnit: MarketUnit.piece,
  ),
  MarketItemSuggestion(
    bnName: 'আমলকী',
    enName: 'Indian Gooseberry',
    groupBn: _groupFruitBn,
    groupEn: _groupFruitEn,
    defaultUnit: MarketUnit.gram,
  ),
  MarketItemSuggestion(
    bnName: 'জামরুল',
    enName: 'Wax Apple / Jamrul',
    groupBn: _groupFruitBn,
    groupEn: _groupFruitEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'লটকন',
    enName: 'Lotkon / Burmese Grape',
    groupBn: _groupFruitBn,
    groupEn: _groupFruitEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'পার্সিমন',
    enName: 'Persimmon',
    groupBn: _groupFruitBn,
    groupEn: _groupFruitEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'খেজুর (কাঁচা/পাকা)',
    enName: 'Dates',
    groupBn: _groupFruitBn,
    groupEn: _groupFruitEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'স্ট্রবেরি',
    enName: 'Strawberry',
    groupBn: _groupFruitBn,
    groupEn: _groupFruitEn,
    defaultUnit: MarketUnit.pack,
  ),
  MarketItemSuggestion(
    bnName: 'নাশপাতি',
    enName: 'Pear',
    groupBn: _groupFruitBn,
    groupEn: _groupFruitEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'বেদানা',
    enName: 'Pomegranate / Bedana',
    groupBn: _groupFruitBn,
    groupEn: _groupFruitEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'আখ / গেন্ডারি',
    enName: 'Sugar Cane',
    groupBn: _groupFruitBn,
    groupEn: _groupFruitEn,
    defaultUnit: MarketUnit.piece,
  ),
  MarketItemSuggestion(
    bnName: 'পানিফল',
    enName: 'Water Chestnut',
    groupBn: _groupFruitBn,
    groupEn: _groupFruitEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'ডেউয়া',
    enName: 'Monkey Jack',
    groupBn: _groupFruitBn,
    groupEn: _groupFruitEn,
    defaultUnit: MarketUnit.kg,
  ),

  // 7. মসলা ও শুকনা বাজার / Spices, Lentils & Dry Basics (25 items)
  MarketItemSuggestion(
    bnName: 'শুকনা মরিচ',
    enName: 'Dried Red Chili',
    groupBn: _groupSpiceBn,
    groupEn: _groupSpiceEn,
    defaultUnit: MarketUnit.gram,
  ),
  MarketItemSuggestion(
    bnName: 'হলুদ গুঁড়া / কাঁচা হলুদ',
    enName: 'Turmeric Powder / Root',
    groupBn: _groupSpiceBn,
    groupEn: _groupSpiceEn,
    defaultUnit: MarketUnit.gram,
  ),
  MarketItemSuggestion(
    bnName: 'মরিচ গুঁড়া',
    enName: 'Chili Powder',
    groupBn: _groupSpiceBn,
    groupEn: _groupSpiceEn,
    defaultUnit: MarketUnit.gram,
  ),
  MarketItemSuggestion(
    bnName: 'ধনে গুঁড়া / আস্ত ধনে',
    enName: 'Coriander Powder / Seeds',
    groupBn: _groupSpiceBn,
    groupEn: _groupSpiceEn,
    defaultUnit: MarketUnit.gram,
  ),
  MarketItemSuggestion(
    bnName: 'জিরা / জিরা গুঁড়া',
    enName: 'Cumin Seeds / Powder',
    groupBn: _groupSpiceBn,
    groupEn: _groupSpiceEn,
    defaultUnit: MarketUnit.gram,
  ),
  MarketItemSuggestion(
    bnName: 'এলাচ (ছোট/বড়)',
    enName: 'Cardamom',
    groupBn: _groupSpiceBn,
    groupEn: _groupSpiceEn,
    defaultUnit: MarketUnit.gram,
  ),
  MarketItemSuggestion(
    bnName: 'দারুচিনি',
    enName: 'Cinnamon',
    groupBn: _groupSpiceBn,
    groupEn: _groupSpiceEn,
    defaultUnit: MarketUnit.gram,
  ),
  MarketItemSuggestion(
    bnName: 'লবঙ্গ',
    enName: 'Cloves',
    groupBn: _groupSpiceBn,
    groupEn: _groupSpiceEn,
    defaultUnit: MarketUnit.gram,
  ),
  MarketItemSuggestion(
    bnName: 'গোলমরিচ',
    enName: 'Black Pepper',
    groupBn: _groupSpiceBn,
    groupEn: _groupSpiceEn,
    defaultUnit: MarketUnit.gram,
  ),
  MarketItemSuggestion(
    bnName: 'পাঁচফোড়ন',
    enName: 'Panch Phoron',
    groupBn: _groupSpiceBn,
    groupEn: _groupSpiceEn,
    defaultUnit: MarketUnit.gram,
  ),
  MarketItemSuggestion(
    bnName: 'সরিষা (লাল/সাদা)',
    enName: 'Mustard Seeds',
    groupBn: _groupSpiceBn,
    groupEn: _groupSpiceEn,
    defaultUnit: MarketUnit.gram,
  ),
  MarketItemSuggestion(
    bnName: 'কালোজিরা',
    enName: 'Black Cumin / Nigella Seeds',
    groupBn: _groupSpiceBn,
    groupEn: _groupSpiceEn,
    defaultUnit: MarketUnit.gram,
  ),
  MarketItemSuggestion(
    bnName: 'মেথি',
    enName: 'Fenugreek Seeds',
    groupBn: _groupSpiceBn,
    groupEn: _groupSpiceEn,
    defaultUnit: MarketUnit.gram,
  ),
  MarketItemSuggestion(
    bnName: 'মসুর ডাল',
    enName: 'Red Lentils',
    groupBn: _groupSpiceBn,
    groupEn: _groupSpiceEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'মুগ ডাল',
    enName: 'Mung Beans',
    groupBn: _groupSpiceBn,
    groupEn: _groupSpiceEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'ছোলার ডাল',
    enName: 'Chickpea Lentils',
    groupBn: _groupSpiceBn,
    groupEn: _groupSpiceEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'খেসারি ডাল',
    enName: 'Grass Pea Lentils',
    groupBn: _groupSpiceBn,
    groupEn: _groupSpiceEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'মাষকলাই ডাল',
    enName: 'Black Gram Lentils',
    groupBn: _groupSpiceBn,
    groupEn: _groupSpiceEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'আস্ত ছোলা / বুট',
    enName: 'Whole Chickpeas',
    groupBn: _groupSpiceBn,
    groupEn: _groupSpiceEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'অ্যাংকর ডাল',
    enName: 'Anchovy / Dabri Dal',
    groupBn: _groupSpiceBn,
    groupEn: _groupSpiceEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'চাল (মিনিকেট/নাজিরশাইল/পোলাও চাল)',
    enName: 'Rice',
    groupBn: _groupSpiceBn,
    groupEn: _groupSpiceEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'সয়াবিন তেল',
    enName: 'Soybean Oil',
    groupBn: _groupSpiceBn,
    groupEn: _groupSpiceEn,
    defaultUnit: MarketUnit.liter,
  ),
  MarketItemSuggestion(
    bnName: 'সরিষার তেল',
    enName: 'Mustard Oil',
    groupBn: _groupSpiceBn,
    groupEn: _groupSpiceEn,
    defaultUnit: MarketUnit.liter,
  ),
  MarketItemSuggestion(
    bnName: 'লবণ',
    enName: 'Salt',
    groupBn: _groupSpiceBn,
    groupEn: _groupSpiceEn,
    defaultUnit: MarketUnit.kg,
  ),
  MarketItemSuggestion(
    bnName: 'চিনি / গুড় (আখের বা খেজুরের)',
    enName: 'Sugar / Jaggery',
    groupBn: _groupSpiceBn,
    groupEn: _groupSpiceEn,
    defaultUnit: MarketUnit.kg,
  ),
];

final RegExp _wordSplitRegExp = RegExp(r'[\s/()\-–—,]+');
final RegExp _qtyLabelRegExp =
    RegExp(r'^((?:[0-9০-৯]+(?:\.[0-9০-৯]+)?)|(?:\.[0-9০-৯]+))\s*(.*)$');

String _normalizeSearchText(String input) {
  return input
      .trim()
      .toLowerCase()
      .replaceAll('\u09AF\u09BC', '\u09DF') // য + ় -> য়
      .replaceAll('\u09A1\u09BC', '\u09DC') // ড + ় -> ড়
      .replaceAll('\u09A2\u09BC', '\u09DD'); // ঢ + ় -> ঢ়
}

bool _hasWordPrefix(String normalizedField, String normalizedQuery) {
  final List<String> words = normalizedField.split(_wordSplitRegExp);
  for (final String word in words) {
    if (word.isNotEmpty && word.startsWith(normalizedQuery)) {
      return true;
    }
  }
  return false;
}

/// Searches [bangladeshiMarketCatalog] case-insensitively across `bnName`,
/// `enName`, `groupBn`, and `groupEn`, prioritizing prefix matches before
/// substring matches.
List<MarketItemSuggestion> searchMarketItems(
  String query, {
  int limit = 8,
}) {
  final String normalizedQuery = _normalizeSearchText(query);
  if (normalizedQuery.isEmpty || limit <= 0) {
    return const <MarketItemSuggestion>[];
  }

  final List<MarketItemSuggestion> exactPrefix = <MarketItemSuggestion>[];
  final List<MarketItemSuggestion> wordPrefix = <MarketItemSuggestion>[];
  final List<MarketItemSuggestion> nameSubstring = <MarketItemSuggestion>[];
  final List<MarketItemSuggestion> groupPrefix = <MarketItemSuggestion>[];
  final List<MarketItemSuggestion> groupSubstring = <MarketItemSuggestion>[];

  for (final MarketItemSuggestion item in bangladeshiMarketCatalog) {
    final String bn = _normalizeSearchText(item.bnName);
    final String en = _normalizeSearchText(item.enName);
    final String gBn = _normalizeSearchText(item.groupBn);
    final String gEn = _normalizeSearchText(item.groupEn);

    if (bn.startsWith(normalizedQuery) || en.startsWith(normalizedQuery)) {
      exactPrefix.add(item);
    } else if (_hasWordPrefix(bn, normalizedQuery) ||
        _hasWordPrefix(en, normalizedQuery)) {
      wordPrefix.add(item);
    } else if (bn.contains(normalizedQuery) || en.contains(normalizedQuery)) {
      nameSubstring.add(item);
    } else if (gBn.startsWith(normalizedQuery) ||
        gEn.startsWith(normalizedQuery) ||
        _hasWordPrefix(gBn, normalizedQuery) ||
        _hasWordPrefix(gEn, normalizedQuery)) {
      groupPrefix.add(item);
    } else if (gBn.contains(normalizedQuery) || gEn.contains(normalizedQuery)) {
      groupSubstring.add(item);
    }
  }

  final List<MarketItemSuggestion> combined = <MarketItemSuggestion>[
    ...exactPrefix,
    ...wordPrefix,
    ...nameSubstring,
    ...groupPrefix,
    ...groupSubstring,
  ];
  if (combined.length <= limit) {
    return combined;
  }
  return combined.sublist(0, limit);
}

/// Formats numeric [quantityText] and [unit] into a localized label such as
/// `'২ কেজি'` (`bn`) or `'2 kg'` (`en`). Returns `''` when [quantityText] is empty.
String formatQuantityLabel({
  required String quantityText,
  required MarketUnit unit,
  required AppLocale locale,
}) {
  final String trimmed = quantityText.trim();
  if (trimmed.isEmpty) {
    return '';
  }
  final String localizedQty = PaisaFormatter.toLocalizedDigits(trimmed, locale);
  return '$localizedQty ${unit.label(locale)}';
}

/// Parses a stored [rawLabel] (e.g. `'২ কেজি'` or `'2.5 kg'`) back into an
/// ASCII numeric quantity string and matching [MarketUnit] for editing.
({String quantity, MarketUnit unit}) parseQuantityLabel(String rawLabel) {
  final String trimmed = rawLabel.trim();
  if (trimmed.isEmpty) {
    return (quantity: '', unit: MarketUnit.kg);
  }

  final RegExpMatch? match = _qtyLabelRegExp.firstMatch(trimmed);
  if (match == null) {
    final MarketUnit? directUnit = _parseMarketUnitToken(trimmed);
    return (
      quantity: '',
      unit: directUnit ?? MarketUnit.piece,
    );
  }

  final String rawQty = match.group(1) ?? '';
  final String normalizedQty =
      PaisaFormatter.toLocalizedDigits(rawQty, AppLocale.en);
  final String asciiQty =
      normalizedQty.startsWith('.') ? '0$normalizedQty' : normalizedQty;
  final String unitToken = (match.group(2) ?? '').trim();
  final MarketUnit unit =
      _parseMarketUnitToken(unitToken) ?? MarketUnit.piece;

  return (quantity: asciiQty, unit: unit);
}

MarketUnit? _parseMarketUnitToken(String rawUnit) {
  final String normalized = _normalizeSearchText(rawUnit);
  if (normalized.isEmpty) {
    return null;
  }

  for (final MarketUnit unit in MarketUnit.values) {
    if (_normalizeSearchText(unit.bnLabel) == normalized ||
        _normalizeSearchText(unit.enLabel) == normalized) {
      return unit;
    }
  }

  switch (normalized) {
    case 'kilo':
    case 'kilogram':
    case 'kilograms':
    case 'kgs':
      return MarketUnit.kg;
    case 'gm':
    case 'gram':
    case 'grams':
      return MarketUnit.gram;
    case 'ltr':
    case 'liter':
    case 'liters':
    case 'litre':
    case 'litres':
      return MarketUnit.liter;
    case 'milliliter':
    case 'milliliters':
    case 'millilitre':
    case 'millilitres':
      return MarketUnit.ml;
    case 'pc':
    case 'piece':
    case 'pieces':
    case 'টি':
    case 'টা':
      return MarketUnit.piece;
    case 'doz':
    case 'dozens':
      return MarketUnit.dozen;
    case 'bunches':
      return MarketUnit.bunch;
    case 'pkt':
    case 'packet':
    case 'packets':
    case 'packs':
      return MarketUnit.pack;
    case 'btl':
    case 'bottles':
      return MarketUnit.bottle;
    default:
      return null;
  }
}
