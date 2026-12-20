import 'package:material_ui/material_ui.dart';

import '../../core/models/accounting_models.dart';

/// Named preset color option for custom account card styling.
class AccountColorPreset {
  const AccountColorPreset({
    required this.hex,
    required this.labelEn,
    required this.labelBn,
  });

  final String hex;
  final String labelEn;
  final String labelBn;

  Color get color => parseAccountHexColor(hex) ?? const Color(0xFF0B6E5F);
}

/// Curated 12-color fintech palette (covers popular BD banks/MFS + modern accents).
const List<AccountColorPreset> kAccountColorPresets = <AccountColorPreset>[
  AccountColorPreset(hex: '#0284C7', labelEn: 'Sky Blue', labelBn: 'আকাশী নীল'),
  AccountColorPreset(hex: '#059669', labelEn: 'Emerald', labelBn: 'সবুজ'),
  AccountColorPreset(hex: '#0B6E5F', labelEn: 'Brand Teal', labelBn: 'টিল'),
  AccountColorPreset(hex: '#E2136E', labelEn: 'bKash Pink', labelBn: 'বিকাশ গোলাপি'),
  AccountColorPreset(hex: '#EA580C', labelEn: 'Nagad Orange', labelBn: 'কমলা'),
  AccountColorPreset(hex: '#D97706', labelEn: 'Cash Amber', labelBn: 'সোনালী'),
  AccountColorPreset(hex: '#4F46E5', labelEn: 'Royal Indigo', labelBn: 'ইন্ডিগো'),
  AccountColorPreset(hex: '#7C3AED', labelEn: 'Violet', labelBn: 'বেগুনি'),
  AccountColorPreset(hex: '#DC2626', labelEn: 'Crimson', labelBn: 'লাল'),
  AccountColorPreset(hex: '#9D174D', labelEn: 'Berry', labelBn: 'মেরুন'),
  AccountColorPreset(hex: '#0891B2', labelEn: 'Ocean Cyan', labelBn: 'সায়ান'),
  AccountColorPreset(hex: '#334155', labelEn: 'Charcoal', labelBn: 'চারকোল'),
];

/// Parses a `#RRGGBB` string into a Flutter [Color], or returns `null`.
Color? parseAccountHexColor(String? raw) {
  if (raw == null) return null;
  final String cleaned = raw.trim().replaceFirst('#', '');
  if (!RegExp(r'^[0-9A-Fa-f]{6}$').hasMatch(cleaned)) {
    return null;
  }
  final int? rgb = int.tryParse(cleaned, radix: 16);
  if (rgb == null) return null;
  return Color(0xFF000000 | rgb);
}

/// Returns a smart default hex color for an account when `cardColor` is unset,
/// recognizing popular Bangladesh MFS/bank names and falling back by subtype.
String defaultAccountHexColor(FamilyAccount account) {
  final String lower = account.name.toLowerCase();
  if (lower.contains('bkash') || lower.contains('বিকাশ')) return '#E2136E';
  if (lower.contains('nagad') || lower.contains('নগদ')) return '#EA580C';
  if (lower.contains('rocket') || lower.contains('রকেট')) return '#7C3AED';
  if (lower.contains('upay') || lower.contains('উপায়')) return '#0891B2';
  if (lower.contains('brac') || lower.contains('ব্র্যাক')) return '#0284C7';
  if (lower.contains('pubali') || lower.contains('পূবালী')) return '#059669';
  if (lower.contains('city') || lower.contains('সিটি')) return '#DC2626';
  if (lower.contains('dbbl') || lower.contains('dutch')) return '#059669';
  if (lower.contains('ucb') || lower.contains('ইসলামী') || lower.contains('islami')) {
    return '#0B6E5F';
  }

  switch (account.subtype) {
    case AccountSubtype.bank:
      return '#0284C7';
    case AccountSubtype.mfs:
      return '#E2136E';
    case AccountSubtype.cash:
      return '#D97706';
    case AccountSubtype.savings:
      return '#0B6E5F';
    case AccountSubtype.fixedAsset:
      return '#4F46E5';
    case AccountSubtype.preciousMetal:
      return '#D97706';
    case AccountSubtype.landProperty:
      return '#047857';
    case AccountSubtype.creditCard:
      return '#7C3AED';
    case AccountSubtype.loan:
      return '#DC2626';
    case AccountSubtype.receivable:
    case AccountSubtype.payable:
    case AccountSubtype.depositHeld:
    case AccountSubtype.systemEquity:
    case AccountSubtype.category:
      return '#334155';
  }
}

/// Resolves the active accent color for [account] (custom [FamilyAccount.cardColor]
/// if set, otherwise [defaultAccountHexColor]).
Color resolveAccountCardColor(FamilyAccount account) {
  return parseAccountHexColor(account.cardColor) ??
      parseAccountHexColor(defaultAccountHexColor(account)) ??
      const Color(0xFF0B6E5F);
}

/// Darkens [base] slightly to form the trailing stop of a smooth gradient header.
Color darkenAccountColor(Color base, [double factor = 0.72]) {
  return Color.from(
    alpha: base.a,
    red: (base.r * factor).clamp(0.0, 1.0),
    green: (base.g * factor).clamp(0.0, 1.0),
    blue: (base.b * factor).clamp(0.0, 1.0),
  );
}

/// Consistent display ordering across the entire app:
/// Bank -> MFS -> Cash -> Credit Card -> Savings -> Fixed Asset -> Loan -> Other.
int accountDisplayOrderRank(AccountSubtype subtype) {
  switch (subtype) {
    case AccountSubtype.bank:
      return 0;
    case AccountSubtype.mfs:
      return 1;
    case AccountSubtype.cash:
      return 2;
    case AccountSubtype.creditCard:
      return 3;
    case AccountSubtype.savings:
      return 4;
    case AccountSubtype.fixedAsset:
      return 5;
    case AccountSubtype.preciousMetal:
      return 5;
    case AccountSubtype.landProperty:
      return 5;
    case AccountSubtype.loan:
      return 6;
    case AccountSubtype.receivable:
    case AccountSubtype.payable:
    case AccountSubtype.depositHeld:
    case AccountSubtype.systemEquity:
    case AccountSubtype.category:
      return 7;
  }
}

/// Returns a new list sorted consistently: Bank -> MFS -> Cash -> Credit Card -> others.
List<FamilyAccount> sortAccountsBankMfsCash(Iterable<FamilyAccount> accounts) {
  final List<FamilyAccount> sorted = accounts.toList();
  sorted.sort((FamilyAccount a, FamilyAccount b) {
    final int r = accountDisplayOrderRank(a.subtype)
        .compareTo(accountDisplayOrderRank(b.subtype));
    if (r != 0) return r;
    return a.name.toLowerCase().compareTo(b.name.toLowerCase());
  });
  return sorted;
}
