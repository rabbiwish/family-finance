import 'dart:ui';

import 'package:material_ui/material_ui.dart';

import '../l10n/app_strings.dart';
import '../theme/app_theme.dart';

/// Metadata for a world currency supported in family setup and settings.
@immutable
class WorldCurrency {
  const WorldCurrency({
    required this.code,
    required this.symbol,
    required this.nameEn,
    required this.nameBn,
    required this.flag,
    this.isPopular = false,
  });

  final String code;
  final String symbol;
  final String nameEn;
  final String nameBn;
  final String flag;
  final bool isPopular;

  String localizedName(AppLocale locale) =>
      locale == AppLocale.bn ? nameBn : nameEn;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is WorldCurrency &&
          runtimeType == other.runtimeType &&
          code == other.code &&
          symbol == other.symbol &&
          nameEn == other.nameEn &&
          nameBn == other.nameBn &&
          flag == other.flag &&
          isPopular == other.isPopular;

  @override
  int get hashCode =>
      Object.hash(code, symbol, nameEn, nameBn, flag, isPopular);
}

/// 60 major world currencies with localized English and Bengali names.
const List<WorldCurrency> worldCurrencies = <WorldCurrency>[
  // Popular currencies (14)
  WorldCurrency(
    code: 'USD',
    symbol: r'$',
    nameEn: 'US Dollar',
    nameBn: 'মার্কিন ডলার',
    flag: '🇺🇸',
    isPopular: true,
  ),
  WorldCurrency(
    code: 'EUR',
    symbol: '€',
    nameEn: 'Euro',
    nameBn: 'ইউরো',
    flag: '🇪🇺',
    isPopular: true,
  ),
  WorldCurrency(
    code: 'GBP',
    symbol: '£',
    nameEn: 'British Pound',
    nameBn: 'ব্রিটিশ পাউন্ড',
    flag: '🇬🇧',
    isPopular: true,
  ),
  WorldCurrency(
    code: 'RUB',
    symbol: '₽',
    nameEn: 'Russian Ruble',
    nameBn: 'রুশ রুবল',
    flag: '🇷🇺',
    isPopular: true,
  ),
  WorldCurrency(
    code: 'SAR',
    symbol: '﷼',
    nameEn: 'Saudi Riyal',
    nameBn: 'সৌদি রিয়াল',
    flag: '🇸🇦',
    isPopular: true,
  ),
  WorldCurrency(
    code: 'AED',
    symbol: 'د.إ',
    nameEn: 'UAE Dirham',
    nameBn: 'আমিরাতি দিরহাম',
    flag: '🇦🇪',
    isPopular: true,
  ),
  WorldCurrency(
    code: 'BDT',
    symbol: '৳',
    nameEn: 'Bangladeshi Taka',
    nameBn: 'বাংলাদেশি টাকা',
    flag: '🇧🇩',
    isPopular: true,
  ),
  WorldCurrency(
    code: 'INR',
    symbol: '₹',
    nameEn: 'Indian Rupee',
    nameBn: 'ভারতীয় রুপি',
    flag: '🇮🇳',
    isPopular: true,
  ),
  WorldCurrency(
    code: 'CAD',
    symbol: r'CA$',
    nameEn: 'Canadian Dollar',
    nameBn: 'কানাডিয়ান ডলার',
    flag: '🇨🇦',
    isPopular: true,
  ),
  WorldCurrency(
    code: 'AUD',
    symbol: r'A$',
    nameEn: 'Australian Dollar',
    nameBn: 'অস্ট্রেলিয়ান ডলার',
    flag: '🇦🇺',
    isPopular: true,
  ),
  WorldCurrency(
    code: 'JPY',
    symbol: '¥',
    nameEn: 'Japanese Yen',
    nameBn: 'জাপানি ইয়েন',
    flag: '🇯🇵',
    isPopular: true,
  ),
  WorldCurrency(
    code: 'CNY',
    symbol: '¥',
    nameEn: 'Chinese Yuan',
    nameBn: 'চীনা ইউয়ান',
    flag: '🇨🇳',
    isPopular: true,
  ),
  WorldCurrency(
    code: 'SGD',
    symbol: r'S$',
    nameEn: 'Singapore Dollar',
    nameBn: 'সিঙ্গাপুর ডলার',
    flag: '🇸🇬',
    isPopular: true,
  ),
  WorldCurrency(
    code: 'MYR',
    symbol: 'RM',
    nameEn: 'Malaysian Ringgit',
    nameBn: 'মালয়েশিয়ান রিঙ্গিত',
    flag: '🇲🇾',
    isPopular: true,
  ),

  // Additional 46 major world currencies
  WorldCurrency(
    code: 'QAR',
    symbol: 'ر.ق',
    nameEn: 'Qatari Riyal',
    nameBn: 'কাতারি রিয়াল',
    flag: '🇶🇦',
  ),
  WorldCurrency(
    code: 'KWD',
    symbol: 'د.ك',
    nameEn: 'Kuwaiti Dinar',
    nameBn: 'কুয়েতি দিনার',
    flag: '🇰🇼',
  ),
  WorldCurrency(
    code: 'OMR',
    symbol: 'ر.ع.',
    nameEn: 'Omani Rial',
    nameBn: 'ওমানি রিয়াল',
    flag: '🇴🇲',
  ),
  WorldCurrency(
    code: 'BHD',
    symbol: 'د.ب',
    nameEn: 'Bahraini Dinar',
    nameBn: 'বাহরাইনি দিনার',
    flag: '🇧🇭',
  ),
  WorldCurrency(
    code: 'CHF',
    symbol: 'CHF',
    nameEn: 'Swiss Franc',
    nameBn: 'সুইস ফ্রাঁ',
    flag: '🇨🇭',
  ),
  WorldCurrency(
    code: 'KRW',
    symbol: '₩',
    nameEn: 'South Korean Won',
    nameBn: 'দক্ষিণ কোরিয়ান ওন',
    flag: '🇰🇷',
  ),
  WorldCurrency(
    code: 'TRY',
    symbol: '₺',
    nameEn: 'Turkish Lira',
    nameBn: 'তুর্কি লিরা',
    flag: '🇹🇷',
  ),
  WorldCurrency(
    code: 'THB',
    symbol: '฿',
    nameEn: 'Thai Baht',
    nameBn: 'থাই বাত',
    flag: '🇹🇭',
  ),
  WorldCurrency(
    code: 'IDR',
    symbol: 'Rp',
    nameEn: 'Indonesian Rupiah',
    nameBn: 'ইন্দোনেশিয়ান রুপিয়া',
    flag: '🇮🇩',
  ),
  WorldCurrency(
    code: 'PKR',
    symbol: 'Rs',
    nameEn: 'Pakistani Rupee',
    nameBn: 'পাকিস্তানি রুপি',
    flag: '🇵🇰',
  ),
  WorldCurrency(
    code: 'LKR',
    symbol: 'Rs',
    nameEn: 'Sri Lankan Rupee',
    nameBn: 'শ্রীলঙ্কান রুপি',
    flag: '🇱🇰',
  ),
  WorldCurrency(
    code: 'NPR',
    symbol: 'रू',
    nameEn: 'Nepalese Rupee',
    nameBn: 'নেপালি রুপি',
    flag: '🇳🇵',
  ),
  WorldCurrency(
    code: 'NZD',
    symbol: r'NZ$',
    nameEn: 'New Zealand Dollar',
    nameBn: 'নিউজিল্যান্ড ডলার',
    flag: '🇳🇿',
  ),
  WorldCurrency(
    code: 'HKD',
    symbol: r'HK$',
    nameEn: 'Hong Kong Dollar',
    nameBn: 'হংকং ডলার',
    flag: '🇭🇰',
  ),
  WorldCurrency(
    code: 'SEK',
    symbol: 'kr',
    nameEn: 'Swedish Krona',
    nameBn: 'সুইডিশ ক্রোনা',
    flag: '🇸🇪',
  ),
  WorldCurrency(
    code: 'NOK',
    symbol: 'kr',
    nameEn: 'Norwegian Krone',
    nameBn: 'নরওয়েজিয়ান ক্রোন',
    flag: '🇳🇴',
  ),
  WorldCurrency(
    code: 'DKK',
    symbol: 'kr',
    nameEn: 'Danish Krone',
    nameBn: 'ড্যানিশ ক্রোন',
    flag: '🇩🇰',
  ),
  WorldCurrency(
    code: 'PLN',
    symbol: 'zł',
    nameEn: 'Polish Zloty',
    nameBn: 'পোলিশ জ্লটি',
    flag: '🇵🇱',
  ),
  WorldCurrency(
    code: 'BRL',
    symbol: r'R$',
    nameEn: 'Brazilian Real',
    nameBn: 'ব্রাজিলিয়ান রিয়াল',
    flag: '🇧🇷',
  ),
  WorldCurrency(
    code: 'MXN',
    symbol: r'MX$',
    nameEn: 'Mexican Peso',
    nameBn: 'মেক্সিকান পেসো',
    flag: '🇲🇽',
  ),
  WorldCurrency(
    code: 'ZAR',
    symbol: 'R',
    nameEn: 'South African Rand',
    nameBn: 'দক্ষিণ আফ্রিকান র‍্যান্ড',
    flag: '🇿🇦',
  ),
  WorldCurrency(
    code: 'EGP',
    symbol: 'E£',
    nameEn: 'Egyptian Pound',
    nameBn: 'মিশরীয় পাউন্ড',
    flag: '🇪🇬',
  ),
  WorldCurrency(
    code: 'PHP',
    symbol: '₱',
    nameEn: 'Philippine Peso',
    nameBn: 'ফিলিপাইন পেসো',
    flag: '🇵🇭',
  ),
  WorldCurrency(
    code: 'VND',
    symbol: '₫',
    nameEn: 'Vietnamese Dong',
    nameBn: 'ভিয়েতনামি ডং',
    flag: '🇻🇳',
  ),
  WorldCurrency(
    code: 'TWD',
    symbol: r'NT$',
    nameEn: 'New Taiwan Dollar',
    nameBn: 'তাইওয়ান ডলার',
    flag: '🇹🇼',
  ),
  WorldCurrency(
    code: 'ILS',
    symbol: '₪',
    nameEn: 'Israeli New Shekel',
    nameBn: 'ইসরায়েলি শেকেল',
    flag: '🇮🇱',
  ),
  WorldCurrency(
    code: 'NGN',
    symbol: '₦',
    nameEn: 'Nigerian Naira',
    nameBn: 'নাইজেরিয়ান নাইরা',
    flag: '🇳🇬',
  ),
  WorldCurrency(
    code: 'KES',
    symbol: 'KSh',
    nameEn: 'Kenyan Shilling',
    nameBn: 'কেনিয়ান শিলিং',
    flag: '🇰🇪',
  ),
  WorldCurrency(
    code: 'ARS',
    symbol: r'AR$',
    nameEn: 'Argentine Peso',
    nameBn: 'আর্জেন্টাইন পেসো',
    flag: '🇦🇷',
  ),
  WorldCurrency(
    code: 'CLP',
    symbol: r'CL$',
    nameEn: 'Chilean Peso',
    nameBn: 'চিলিয়ান পেসো',
    flag: '🇨🇱',
  ),
  WorldCurrency(
    code: 'COP',
    symbol: r'CO$',
    nameEn: 'Colombian Peso',
    nameBn: 'কলম্বিয়ান পেসো',
    flag: '🇨🇴',
  ),
  WorldCurrency(
    code: 'CZK',
    symbol: 'Kč',
    nameEn: 'Czech Koruna',
    nameBn: 'চেক কোরুনা',
    flag: '🇨🇿',
  ),
  WorldCurrency(
    code: 'HUF',
    symbol: 'Ft',
    nameEn: 'Hungarian Forint',
    nameBn: 'হাঙ্গেরিয়ান ফোরিন্ট',
    flag: '🇭🇺',
  ),
  WorldCurrency(
    code: 'RON',
    symbol: 'lei',
    nameEn: 'Romanian Leu',
    nameBn: 'রোমানিয়ান লিউ',
    flag: '🇷🇴',
  ),
  WorldCurrency(
    code: 'UAH',
    symbol: '₴',
    nameEn: 'Ukrainian Hryvnia',
    nameBn: 'ইউক্রেনীয় রিভনিয়া',
    flag: '🇺🇦',
  ),
  WorldCurrency(
    code: 'KZT',
    symbol: '₸',
    nameEn: 'Kazakhstani Tenge',
    nameBn: 'কাজাখস্তানি টেঙ্গে',
    flag: '🇰🇿',
  ),
  WorldCurrency(
    code: 'MAD',
    symbol: 'د.م.',
    nameEn: 'Moroccan Dirham',
    nameBn: 'মরোক্কান দিরহাম',
    flag: '🇲🇦',
  ),
  WorldCurrency(
    code: 'JOD',
    symbol: 'د.أ',
    nameEn: 'Jordanian Dinar',
    nameBn: 'জর্ডানি দিনার',
    flag: '🇯🇴',
  ),
  WorldCurrency(
    code: 'IQD',
    symbol: 'ع.د',
    nameEn: 'Iraqi Dinar',
    nameBn: 'ইরাকি দিনার',
    flag: '🇮🇶',
  ),
  WorldCurrency(
    code: 'MVR',
    symbol: 'Rf',
    nameEn: 'Maldivian Rufiyaa',
    nameBn: 'মালদ্বীপিয়ান রুফিয়া',
    flag: '🇲🇻',
  ),
  WorldCurrency(
    code: 'MMK',
    symbol: 'Ks',
    nameEn: 'Myanmar Kyat',
    nameBn: 'মিয়ানমার কিয়াট',
    flag: '🇲🇲',
  ),
  WorldCurrency(
    code: 'KHR',
    symbol: '៛',
    nameEn: 'Cambodian Riel',
    nameBn: 'কম্বোডিয়ান রিয়েল',
    flag: '🇰🇭',
  ),
  WorldCurrency(
    code: 'BND',
    symbol: r'B$',
    nameEn: 'Brunei Dollar',
    nameBn: 'ব্রুনেই ডলার',
    flag: '🇧🇳',
  ),
  WorldCurrency(
    code: 'GHS',
    symbol: '₵',
    nameEn: 'Ghanaian Cedi',
    nameBn: 'ঘানাইয়ান সেডি',
    flag: '🇬🇭',
  ),
  WorldCurrency(
    code: 'TZS',
    symbol: 'TSh',
    nameEn: 'Tanzanian Shilling',
    nameBn: 'তানজানিয়ান শিলিং',
    flag: '🇹🇿',
  ),
  WorldCurrency(
    code: 'PEN',
    symbol: 'S/',
    nameEn: 'Peruvian Sol',
    nameBn: 'পেরুভিয়ান সোল',
    flag: '🇵🇪',
  ),
];

/// Looks up a [WorldCurrency] by ISO [code] (case-insensitive), or `null`.
WorldCurrency? findCurrencyByCode(String code) {
  final String normalized = code.trim().toUpperCase();
  if (normalized.isEmpty) {
    return null;
  }
  for (final WorldCurrency currency in worldCurrencies) {
    if (currency.code == normalized) {
      return currency;
    }
  }
  return null;
}

/// Filters [worldCurrencies] by matching [query] case-insensitively across
/// `code`, `symbol`, `nameEn`, and `nameBn`.
List<WorldCurrency> searchWorldCurrencies(String query) {
  final String normalized = query.trim().toLowerCase();
  if (normalized.isEmpty) {
    return worldCurrencies;
  }

  final List<WorldCurrency> matches = worldCurrencies.where((WorldCurrency c) {
    return c.code.toLowerCase().contains(normalized) ||
        c.symbol.toLowerCase().contains(normalized) ||
        c.nameEn.toLowerCase().contains(normalized) ||
        c.nameBn.toLowerCase().contains(normalized);
  }).toList();

  int score(WorldCurrency c) {
    final String codeLower = c.code.toLowerCase();
    final String nameEnLower = c.nameEn.toLowerCase();
    final String nameBnLower = c.nameBn.toLowerCase();
    if (codeLower == normalized) {
      return 0;
    }
    if (codeLower.startsWith(normalized)) {
      return 1;
    }
    if (nameEnLower.startsWith(normalized) ||
        nameBnLower.startsWith(normalized)) {
      return 2;
    }
    if (c.isPopular) {
      return 3;
    }
    return 4;
  }

  matches.sort((WorldCurrency a, WorldCurrency b) => score(a).compareTo(score(b)));
  return matches;
}

/// Shared tappable selector card displaying the chosen currency flag, code,
/// localized name, and symbol badge.
class WorldCurrencySelectorCard extends StatelessWidget {
  const WorldCurrencySelectorCard({
    super.key,
    required this.currencyCode,
    required this.currencySymbol,
    required this.locale,
    required this.onTap,
    this.enabled = true,
  });

  final String currencyCode;
  final String currencySymbol;
  final AppLocale locale;
  final VoidCallback? onTap;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final String normalizedCode = currencyCode.trim().toUpperCase();
    final WorldCurrency? matched = findCurrencyByCode(normalizedCode);
    final String displayCode =
        normalizedCode.isEmpty ? 'USD' : normalizedCode;
    final String displaySymbol =
        currencySymbol.trim().isEmpty ? r'$' : currencySymbol.trim();
    final String displayName = matched != null
        ? matched.localizedName(locale)
        : (locale == AppLocale.bn ? 'কাস্টম কারেন্সি' : 'Custom Currency');
    final String flag = matched?.flag ?? '💱';

    return Material(
      color: AppColors.surfaceMuted,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: enabled ? onTap : null,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: AppColors.borderSubtle),
          ),
          child: Row(
            children: <Widget>[
              Container(
                width: 40,
                height: 40,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: AppColors.cardWhite,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppColors.borderSubtle),
                ),
                child: Text(flag, style: const TextStyle(fontSize: AppText.heading)),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      displayCode,
                      style: TextStyle(
                        fontSize: AppText.title,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      displayName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: AppText.label,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  color: AppColors.indigoStart.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  displaySymbol,
                  style: TextStyle(
                    fontSize: AppText.body,
                    fontWeight: FontWeight.w700,
                    color: AppColors.indigoStart,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Icon(
                Icons.unfold_more_rounded,
                size: 20,
                color: AppColors.textSecondary,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Opens a rounded modal bottom sheet (`82%` max height) with instant search,
/// a "Popular Currencies" section, and the full 60-currency catalog.
Future<WorldCurrency?> showWorldCurrencyPicker(
  BuildContext context, {
  String? selectedCode,
  required AppLocale locale,
}) {
  return showModalBottomSheet<WorldCurrency>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    barrierColor: AppColors.scrim.withValues(alpha: 0.28),
    builder: (BuildContext sheetContext) {
      return Stack(
        children: <Widget>[
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => Navigator.of(sheetContext).pop(),
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 6, sigmaY: 6),
                child: const ColoredBox(color: Colors.transparent),
              ),
            ),
          ),
          Align(
            alignment: Alignment.bottomCenter,
            child: _WorldCurrencyPickerSheet(
              selectedCode: selectedCode,
              locale: locale,
            ),
          ),
        ],
      );
    },
  );
}

class _WorldCurrencyPickerSheet extends StatefulWidget {
  const _WorldCurrencyPickerSheet({
    required this.selectedCode,
    required this.locale,
  });

  final String? selectedCode;
  final AppLocale locale;

  @override
  State<_WorldCurrencyPickerSheet> createState() =>
      _WorldCurrencyPickerSheetState();
}

class _WorldCurrencyPickerSheetState extends State<_WorldCurrencyPickerSheet> {
  late final TextEditingController _searchController;
  String _searchQuery = '';

  @override
  void initState() {
    super.initState();
    _searchController = TextEditingController();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bool isBn = widget.locale == AppLocale.bn;
    final double maxHeight = MediaQuery.sizeOf(context).height * 0.82;
    final double viewInsetsBottom = MediaQuery.viewInsetsOf(context).bottom;
    final String normalizedSelected =
        widget.selectedCode?.trim().toUpperCase() ?? '';
    final bool isSearching = _searchQuery.trim().isNotEmpty;
    final List<WorldCurrency> filtered = searchWorldCurrencies(_searchQuery);
    final List<WorldCurrency> popular =
        worldCurrencies.where((WorldCurrency c) => c.isPopular).toList();

    return Material(
      color: Colors.transparent,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: Container(
          decoration: BoxDecoration(
            color: AppColors.cardWhite,
            borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
          ),
          padding: EdgeInsets.only(bottom: viewInsetsBottom),
          child: SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Padding(
                  padding: const EdgeInsets.only(top: 10, bottom: 6),
                  child: Center(
                    child: Container(
                      width: 40,
                      height: 4,
                      decoration: BoxDecoration(
                        color: AppColors.borderSubtle,
                        borderRadius: BorderRadius.circular(999),
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 2, 12, 10),
                  child: Row(
                    children: <Widget>[
                      Expanded(
                        child: Text(
                          isBn ? 'কারেন্সি নির্বাচন করুন' : 'Select Currency',
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                      ),
                      IconButton(
                        onPressed: () => Navigator.of(context).pop(),
                        icon: const Icon(Icons.close_rounded),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                  child: TextField(
                    key: const Key('currency_picker_search'),
                    controller: _searchController,
                    onChanged: (String value) =>
                        setState(() => _searchQuery = value),
                    decoration: InputDecoration(
                      hintText: isBn
                          ? 'দেশ, নাম বা কোড খুঁজুন (যেমন USD, Euro)...'
                          : 'Search currency name, code, or symbol...',
                      prefixIcon: const Icon(Icons.search_rounded, size: 20),
                      suffixIcon: isSearching
                          ? IconButton(
                              onPressed: () {
                                _searchController.clear();
                                setState(() => _searchQuery = '');
                              },
                              icon: const Icon(Icons.close_rounded, size: 18),
                            )
                          : null,
                    ),
                  ),
                ),
                Flexible(
                  child: isSearching && filtered.isEmpty
                      ? Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 24,
                            vertical: 36,
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: <Widget>[
                              Icon(
                                Icons.currency_exchange_rounded,
                                size: 36,
                                color: AppColors.textSecondary,
                              ),
                              const SizedBox(height: 10),
                              Text(
                                isBn
                                    ? 'মিলে যায় এমন কোনো কারেন্সি পাওয়া যায়নি'
                                    : 'No matching currencies found',
                                textAlign: TextAlign.center,
                                style: Theme.of(context).textTheme.bodyMedium,
                              ),
                            ],
                          ),
                        )
                      : ListView.builder(
                          shrinkWrap: true,
                          padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
                          itemCount: isSearching
                              ? filtered.length
                              : 1 + worldCurrencies.length,
                          itemBuilder: (BuildContext context, int index) {
                            if (!isSearching && index == 0) {
                              return Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: <Widget>[
                                  Text(
                                    isBn
                                        ? 'জনপ্রিয় কারেন্সি'
                                        : 'Popular Currencies',
                                    style: Theme.of(context)
                                        .textTheme
                                        .labelLarge
                                        ?.copyWith(
                                          color: AppColors.textSecondary,
                                        ),
                                  ),
                                  const SizedBox(height: 10),
                                  Wrap(
                                    spacing: 8,
                                    runSpacing: 8,
                                    children: popular.map((WorldCurrency c) {
                                      final bool selected =
                                          c.code == normalizedSelected;
                                      return _PopularCurrencyChip(
                                        key: Key('popular_currency_${c.code}'),
                                        currency: c,
                                        selected: selected,
                                        onTap: () =>
                                            Navigator.of(context).pop(c),
                                      );
                                    }).toList(),
                                  ),
                                  const SizedBox(height: 18),
                                  Text(
                                    isBn ? 'সব কারেন্সি' : 'All Currencies',
                                    style: Theme.of(context)
                                        .textTheme
                                        .labelLarge
                                        ?.copyWith(
                                          color: AppColors.textSecondary,
                                        ),
                                  ),
                                  const SizedBox(height: 10),
                                ],
                              );
                            }

                            final WorldCurrency currency = isSearching
                                ? filtered[index]
                                : worldCurrencies[index - 1];
                            final bool selected =
                                currency.code == normalizedSelected;
                            return Padding(
                              padding: const EdgeInsets.only(bottom: 8),
                              child: _CurrencyOptionTile(
                                key: Key('currency_picker_item_${currency.code}'),
                                currency: currency,
                                locale: widget.locale,
                                selected: selected,
                                onTap: () =>
                                    Navigator.of(context).pop(currency),
                              ),
                            );
                          },
                        ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _PopularCurrencyChip extends StatelessWidget {
  const _PopularCurrencyChip({
    super.key,
    required this.currency,
    required this.selected,
    required this.onTap,
  });

  final WorldCurrency currency;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected
          ? AppColors.indigoStart.withValues(alpha: 0.12)
          : AppColors.surfaceMuted,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color:
                  selected ? AppColors.indigoStart : AppColors.borderSubtle,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(currency.flag, style: const TextStyle(fontSize: AppText.body)),
              const SizedBox(width: 6),
              Text(
                currency.code,
                style: TextStyle(
                  fontSize: AppText.label,
                  fontWeight: FontWeight.w700,
                  color:
                      selected ? AppColors.indigoStart : AppColors.textPrimary,
                ),
              ),
              const SizedBox(width: 4),
              Text(
                currency.symbol,
                style: TextStyle(
                  fontSize: AppText.label,
                  fontWeight: FontWeight.w700,
                  color: selected
                      ? AppColors.indigoStart
                      : AppColors.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CurrencyOptionTile extends StatelessWidget {
  const _CurrencyOptionTile({
    super.key,
    required this.currency,
    required this.locale,
    required this.selected,
    required this.onTap,
  });

  final WorldCurrency currency;
  final AppLocale locale;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected
          ? AppColors.indigoStart.withValues(alpha: 0.08)
          : AppColors.surfaceMuted,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color:
                  selected ? AppColors.indigoStart : AppColors.borderSubtle,
            ),
          ),
          child: Row(
            children: <Widget>[
              Container(
                width: 38,
                height: 38,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: AppColors.cardWhite,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppColors.borderSubtle),
                ),
                child: Text(
                  currency.flag,
                  style: const TextStyle(fontSize: AppText.heading),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      currency.code,
                      style: TextStyle(
                        fontSize: AppText.title,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      currency.localizedName(locale),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: AppText.label,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  color: selected
                      ? AppColors.brandFill
                      : AppColors.indigoStart.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  currency.symbol,
                  style: TextStyle(
                    fontSize: AppText.body,
                    fontWeight: FontWeight.w700,
                    color: selected ? Colors.white : AppColors.indigoStart,
                  ),
                ),
              ),
              if (selected) ...<Widget>[
                const SizedBox(width: 8),
                Icon(
                  Icons.check_circle_rounded,
                  size: 20,
                  color: AppColors.indigoStart,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
