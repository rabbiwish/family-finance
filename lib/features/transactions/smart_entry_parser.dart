import 'package:flutter/foundation.dart';

import '../../core/models/accounting_models.dart';
import '../../core/money/paisa_formatter.dart';

/// Structured result produced by [SmartEntryParser.parse] from either a spoken
/// Bengali/English transcript or a pasted Bangladeshi Bank/MFS SMS.
@immutable
class SmartParsedEntry {
  const SmartParsedEntry({
    required this.rawText,
    required this.isSms,
    this.txKind,
    this.amountPaisa,
    this.feePaisa,
    this.fromAccount,
    this.toAccount,
    this.category,
    this.entryDate,
    this.note,
  });

  final String rawText;
  final bool isSms;
  final TxKind? txKind;
  final int? amountPaisa;
  final int? feePaisa;
  final FamilyAccount? fromAccount;
  final FamilyAccount? toAccount;
  final FamilyAccount? category;
  final DateTime? entryDate;
  final String? note;

  bool get hasAnyMatch =>
      amountPaisa != null ||
      fromAccount != null ||
      toAccount != null ||
      category != null ||
      entryDate != null ||
      (note != null && note!.isNotEmpty);
}

/// 100% offline, zero-cost Bengali/English Voice & Bank/MFS SMS parser.
///
/// Extracts transaction kind, amount, transfer fee, source/destination
/// accounts, category, date, and merchant/note against the family's live
/// [FamilyAccount] list.
class SmartEntryParser {
  SmartEntryParser._();

  static const Map<String, List<String>> _categoryKeywordMap =
      <String, List<String>>{
    'কাঁচাবাজার': <String>[
      'কাঁচাবাজার', 'কাচাবাজার', 'সবজি', 'মাছ', 'মাংস', 'মুরগি', 'গরুর', 'বাজার',
      'shwapno', 'স্বপ্ন', 'agora', 'আগোরা', 'meena', 'chaldal', 'চালডাল',
      'vegetable', 'fish', 'meat', 'bazar', 'bazaar',
    ],
    'মুদি': <String>[
      'মুদি', 'চাল', 'ডাল', 'তেল', 'মসলা', 'আটা', 'চিনি', 'লবণ', 'grocery',
      'supermarket', 'unimart', 'lavendar', 'prince bazar',
    ],
    'রেস্টুরেন্ট': <String>[
      'রেস্টুরেন্ট', 'হোটেল', 'খাবার', 'বিরিয়ানি', 'বিরিয়ানি', 'পিজ্জা', 'বার্গার',
      'restaurant', 'kfc', 'pizza', 'burger', 'cafe', 'coffee', 'foodpanda',
      'pathao food', 'dining', 'lunch', 'dinner', 'খাওয়া', 'খাওয়া',
    ],
    'নাশতা': <String>[
      'নাশতা', 'নাস্তা', 'চা', 'কফি', 'বিস্কুট', 'স্নাক্স', 'snacks', 'tea',
      'bakery', 'মিষ্টি', 'সকালের', 'বিকালের',
    ],
    'যাতায়াত': <String>[
      'যাতায়াত', 'যাতায়াত', 'রিকশা', 'রিক্সা', 'বাস', 'সিএনজি', 'ভাড়া', 'ভাড়া',
      'উবার', 'পাঠাও', 'uber', 'pathao', 'cng', 'rickshaw', 'bus', 'metro',
      'মেট্রো', 'transport', 'fare', 'অটো',
    ],
    'জ্বালানি': <String>[
      'জ্বালানি', 'পেট্রোল', 'অকটেন', 'ডিজেল', 'ফুয়েল', 'fuel', 'petrol',
      'octane', 'pump', 'গ্যাস সিলিন্ডার',
    ],
    'ওষুধ': <String>[
      'ওষুধ', 'ঔষধ', 'ফার্মেসি', 'ডাক্তার', 'হাসপাতাল', 'টেস্ট', 'মেডিসিন',
      'pharmacy', 'lazz', 'arogga', 'medicine', 'doctor', 'hospital',
      'diagnostic', 'popular', 'ibn sina', 'labaid', 'medical',
    ],
    'বিদ্যুৎ': <String>[
      'বিদ্যুৎ', 'কারেন্ট', 'ইলেকট্রিসিটি', 'desco', 'dpdc', 'nesco', 'wzpdcl',
      'bpdb', 'electricity', 'power bill', 'পল্লী বিদ্যুৎ', 'ডেসকো', 'ডিপিডিসি',
    ],
    'গ্যাস': <String>[
      'গ্যাস', 'তিতাস', 'সিলিন্ডার', 'titas', 'gas bill', 'lpg', 'বসুন্ধরা গ্যাস',
    ],
    'পানি': <String>['পানি', 'ওয়াসা', 'ওয়াসা', 'wasa', 'water bill'],
    'ইন্টারনেট': <String>[
      'ইন্টারনেট', 'ওয়াইফাই', 'ওয়াইফাই', 'ব্রডব্যান্ড', 'wifi', 'internet',
      'broadband', 'amber it', 'link3', 'carnival', 'dot internet',
    ],
    'মোবাইল': <String>[
      'রিচার্জ', 'ফ্লেক্সিলোড', 'মোবাইল', 'সিম', 'এমবি', 'recharge', 'flexiload',
      'grameenphone', 'robi', 'banglalink', 'airtel', 'teletalk', 'gp',
    ],
    'বাসা ভাড়া': <String>[
      'বাসা ভাড়া', 'বাসা ভাড়া', 'বাড়ি ভাড়া', 'বাড়ি ভাড়া', 'house rent', 'rent',
    ],
    'স্কুল': <String>[
      'স্কুল', 'কলেজ', 'টিউশন', 'বেতন', 'পড়াশোনা', 'পড়াশোনা', 'school',
      'tuition', 'college', 'coaching', 'কোচিং', 'বই', 'খাতা', 'স্টেশনারি',
    ],
    'পোশাক': <String>[
      'পোশাক', 'জামা', 'কাপড়', 'কাপড়', 'জুতা', 'শাড়ি', 'পাঞ্জাবি', 'aarong',
      'আড়ং', 'yellow', 'ecstasy', 'bata', 'apex', 'cloth', 'dress', 'shoe',
    ],
    'বেতন': <String>[
      'বেতন', 'স্যালারি', 'salary', 'payroll', 'বোনাস', 'bonus',
    ],
    'ভাড়া আয়': <String>[
      'দোকান ভাড়া', 'দোকান ভাড়া', 'ফ্ল্যাট ভাড়া', 'ভাড়া পেলাম', 'ভাড়া পেলাম',
      'rent received',
    ],
  };

  /// Converts Bengali digits `০-৯` to ASCII `0-9` and normalizes whitespace.
  static String normalizeDigits(String input) {
    const String bn = '০১২৩৪৫৬৭৮৯';
    final StringBuffer out = StringBuffer();
    for (int i = 0; i < input.length; i++) {
      final int idx = bn.indexOf(input[i]);
      out.write(idx >= 0 ? idx.toString() : input[i]);
    }
    return out.toString();
  }

  /// Parses raw voice transcript or bank/MFS SMS into a [SmartParsedEntry].
  static SmartParsedEntry parse(
    String rawInput, {
    required List<FamilyAccount> accounts,
    DateTime? now,
  }) {
    final String trimmed = rawInput.trim();
    if (trimmed.isEmpty) {
      return SmartParsedEntry(rawText: rawInput, isSms: false);
    }

    final DateTime refNow = now ?? DateTime.now();
    final DateTime today = DateTime(refNow.year, refNow.month, refNow.day);
    final String ascii = normalizeDigits(trimmed);
    final String lower = ascii.toLowerCase();

    final bool isSms = _looksLikeSms(lower);
    final TxKind? kind = _detectKind(lower, isSms: isSms);
    final ({int? amountPaisa, int? feePaisa}) money = _extractAmounts(
      ascii,
      lower,
      isSms: isSms,
    );
    final DateTime? date = _extractDate(lower, today);
    final ({FamilyAccount? from, FamilyAccount? to}) matchedAccounts =
        _matchAccounts(
      lower,
      accounts: accounts,
      kind: kind ?? TxKind.expense,
    );

    FamilyAccount? category;
    if (kind != TxKind.transfer) {
      final AccountType targetType =
          kind == TxKind.income ? AccountType.income : AccountType.expense;
      category = _matchCategory(lower, accounts: accounts, type: targetType);
    }

    final String? note = _extractNote(
      trimmed,
      ascii,
      lower,
      isSms: isSms,
    );

    return SmartParsedEntry(
      rawText: trimmed,
      isSms: isSms,
      txKind: kind,
      amountPaisa: money.amountPaisa,
      feePaisa: money.feePaisa,
      fromAccount: matchedAccounts.from,
      toAccount: matchedAccounts.to,
      category: category,
      entryDate: date,
      note: note,
    );
  }

  static bool _looksLikeSms(String lower) {
    return RegExp(
      r'\b(trxid|txnid|bal|balance|avl\s*bal|bdt|tk\.?|cash\s*out|cash\s*in|send\s*money|credited|debited|card\s*\*|a/c|bkash|nagad|rocket|ucb|brac\s*bank|pubali)\b',
    ).hasMatch(lower);
  }

  static TxKind? _detectKind(String lower, {required bool isSms}) {
    // 1. Transfer / Cash Out / ATM withdrawal
    if (RegExp(
      r'(cash\s*out|ক্যাশ\s*আউট|টাকা\s*তুলে|তুলেছি|ট্রান্সফার|transfer|atm\s*withdraw|উত্তোলন|থেকে\s+.*\s+(তে|এ)\s+পাঠা|বিকাশ\s+থেকে\s+ক্যাশ|ব্যাংক\s+থেকে\s+ক্যাশ|ক্যাশ\s+থেকে\s+ব্যাংক|ক্যাশ\s+থেকে\s+বিকাশ)',
    ).hasMatch(lower)) {
      return TxKind.transfer;
    }

    // 2. Income / Received / Credited
    if (RegExp(
      r'(credited|received\s+(tk|bdt|taka)|cash\s*in|ক্যাশ\s*ইন|বেতন\s*পে|পেয়েছি|পেয়েছি|পেলাম|আয়|আয়|ইনকাম|income|salary\s*credited|জমা\s*হয়েছে|জমা\s*হয়েছে|বোনাস\s*পে)',
    ).hasMatch(lower)) {
      return TxKind.income;
    }

    // 3. Expense / Payment / Debited / Spent
    if (RegExp(
      r'(payment|paid|spent|debited|purchase|pos|bill\s*pay|খরচ|কিনেছি|কিনলাম|দিয়েছি|দিয়েছি|বিল|বাজার|ভাড়া|ভাড়া|কেনাকাটা|খাওয়া|খাওয়া|bought|expense)',
    ).hasMatch(lower)) {
      return TxKind.expense;
    }

    return isSms ? TxKind.expense : null;
  }

  static ({int? amountPaisa, int? feePaisa}) _extractAmounts(
    String ascii,
    String lower, {
    required bool isSms,
  }) {
    int? feePaisa;
    final RegExp feeRegex = RegExp(
      r'(?:fee|charge|charges|ফি|চার্জ)\s*(?:is|:|-|of)?\s*(?:tk\.?|bdt|৳)?\s*([0-9][0-9,]*(?:\.[0-9]{1,2})?)',
      caseSensitive: false,
    );
    final RegExpMatch? feeMatch = feeRegex.firstMatch(ascii);
    if (feeMatch != null) {
      final int? parsed = PaisaFormatter.parseToPaisa(feeMatch.group(1)!);
      if (parsed != null && parsed > 0) {
        feePaisa = parsed;
      }
    }

    // Strip balance, fee, phone numbers (01xxxxxxxxx), masked card digits (**4521),
    // and dates (20-Dec-26, 20/12/2026) before picking the primary transaction amount.
    String cleaned = ascii;
    cleaned = cleaned.replaceAll(
      RegExp(
        r'(?:avl\.?\s*bal(?:ance)?|balance|current\s*bal(?:ance)?|new\s*bal(?:ance)?|limit|ব্যালেন্স)\s*(?:is|:|-)?\s*(?:tk\.?|bdt|৳)?\s*[0-9][0-9,]*(?:\.[0-9]{1,2})?',
        caseSensitive: false,
      ),
      ' ',
    );
    cleaned = cleaned.replaceAll(feeRegex, ' ');
    cleaned = cleaned.replaceAll(RegExp(r'\b01[3-9][0-9]{8}\b'), ' ');
    cleaned = cleaned.replaceAll(RegExp(r'\*+[0-9]{2,6}'), ' ');
    cleaned = cleaned.replaceAll(
      RegExp(r'\b[0-9]{1,2}[-/][0-9]{1,2}[-/][0-9]{2,4}\b'),
      ' ',
    );
    cleaned = cleaned.replaceAll(
      RegExp(r'\b[0-9]{1,2}[-/\s](?:jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*[-/\s][0-9]{2,4}\b', caseSensitive: false),
      ' ',
    );
    cleaned = cleaned.replaceAll(RegExp(r'\b[0-9]{1,2}:[0-9]{2}(?::[0-9]{2})?\b'), ' ');

    // Priority 1: Currency-tagged number (Tk 1,250.00 / BDT 500 / ৳450 / 450 টাকা / 450 tk)
    final RegExp prefixCurrency = RegExp(
      r'(?:tk\.?|bdt|৳)\s*([0-9][0-9,]*(?:\.[0-9]{1,2})?)',
      caseSensitive: false,
    );
    final RegExpMatch? m1 = prefixCurrency.firstMatch(cleaned);
    if (m1 != null) {
      final int? p = PaisaFormatter.parseToPaisa(m1.group(1)!);
      if (p != null && p > 0) {
        return (amountPaisa: p, feePaisa: feePaisa);
      }
    }

    final RegExp suffixCurrency = RegExp(
      r'([0-9][0-9,]*(?:\.[0-9]{1,2})?)\s*(?:টাকা|taka|tk\.?|bdt|৳)',
      caseSensitive: false,
    );
    final RegExpMatch? m2 = suffixCurrency.firstMatch(cleaned);
    if (m2 != null) {
      final int? p = PaisaFormatter.parseToPaisa(m2.group(1)!);
      if (p != null && p > 0) {
        return (amountPaisa: p, feePaisa: feePaisa);
      }
    }

    // Priority 2: First standalone positive number in voice/free text.
    final RegExp plainNum = RegExp(r'\b([0-9][0-9,]*(?:\.[0-9]{1,2})?)\b');
    for (final RegExpMatch m in plainNum.allMatches(cleaned)) {
      final int? p = PaisaFormatter.parseToPaisa(m.group(1)!);
      if (p != null && p > 0 && p <= 99999999900) {
        return (amountPaisa: p, feePaisa: feePaisa);
      }
    }

    return (amountPaisa: null, feePaisa: feePaisa);
  }

  static DateTime? _extractDate(String lower, DateTime today) {
    if (lower.contains('গতকাল') || lower.contains('yesterday')) {
      return today.subtract(const Duration(days: 1));
    }
    if (lower.contains('পরশু') || lower.contains('গত পরশু')) {
      return today.subtract(const Duration(days: 2));
    }
    if (lower.contains('আজ') || lower.contains('today')) {
      return today;
    }

    // DD-Mon-YY or DD-Mon-YYYY (common in Bangladeshi bank SMS, e.g. 20-Dec-26)
    final RegExp monRegex = RegExp(
      r'\b([0-9]{1,2})[-/\s](jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*[-/\s]([0-9]{2,4})\b',
    );
    final RegExpMatch? monMatch = monRegex.firstMatch(lower);
    if (monMatch != null) {
      const Map<String, int> months = <String, int>{
        'jan': 1, 'feb': 2, 'mar': 3, 'apr': 4, 'may': 5, 'jun': 6,
        'jul': 7, 'aug': 8, 'sep': 9, 'oct': 10, 'nov': 11, 'dec': 12,
      };
      final int day = int.tryParse(monMatch.group(1)!) ?? 1;
      final int month = months[monMatch.group(2)!] ?? 1;
      int year = int.tryParse(monMatch.group(3)!) ?? today.year;
      if (year < 100) year += 2000;
      if (day >= 1 && day <= 31 && year >= 2020 && year <= 2035) {
        return DateTime(year, month, day);
      }
    }

    // DD/MM/YYYY or DD-MM-YYYY
    final RegExp slashRegex = RegExp(r'\b([0-9]{1,2})[-/]([0-9]{1,2})[-/]([0-9]{2,4})\b');
    final RegExpMatch? sm = slashRegex.firstMatch(lower);
    if (sm != null) {
      final int day = int.tryParse(sm.group(1)!) ?? 1;
      final int month = int.tryParse(sm.group(2)!) ?? 1;
      int year = int.tryParse(sm.group(3)!) ?? today.year;
      if (year < 100) year += 2000;
      if (day >= 1 && day <= 31 && month >= 1 && month <= 12 && year >= 2020 && year <= 2035) {
        return DateTime(year, month, day);
      }
    }

    return null;
  }

  static ({FamilyAccount? from, FamilyAccount? to}) _matchAccounts(
    String lower, {
    required List<FamilyAccount> accounts,
    required TxKind kind,
  }) {
    final List<FamilyAccount> wallets = accounts
        .where(
          (FamilyAccount a) =>
              !a.isArchived &&
              ((a.accountType == AccountType.asset &&
                      (a.subtype == AccountSubtype.bank ||
                          a.subtype == AccountSubtype.mfs ||
                          a.subtype == AccountSubtype.cash)) ||
                  (a.accountType == AccountType.liability &&
                      a.subtype == AccountSubtype.creditCard)),
        )
        .toList();

    if (wallets.isEmpty) {
      return (from: null, to: null);
    }

    // Score every wallet by direct name tokens + Bengali/English aliases.
    final List<({FamilyAccount acc, int score, int pos})> hits =
        <({FamilyAccount acc, int score, int pos})>[];

    for (final FamilyAccount acc in wallets) {
      final String accLower = acc.name.toLowerCase();
      int score = 0;
      int firstPos = 999999;

      // Exact account name match
      final int exactIdx = lower.indexOf(accLower);
      if (exactIdx >= 0) {
        score += 100;
        if (exactIdx < firstPos) firstPos = exactIdx;
      }

      // Word token match from account name (e.g. "brac", "pubali", "bkash", "ucb", "mim", "rabbi")
      final List<String> tokens = accLower
          .split(RegExp(r'[\s\-_.,/()]+'))
          .where((String t) => t.length >= 3)
          .toList();
      for (final String token in tokens) {
        final int idx = lower.indexOf(token);
        if (idx >= 0) {
          score += 35;
          if (idx < firstPos) firstPos = idx;
        }
      }

      // Bengali / English aliases by subtype & institution
      final List<String> aliases = _aliasesForAccount(accLower, acc.subtype);
      for (final String alias in aliases) {
        final int idx = lower.indexOf(alias);
        if (idx >= 0) {
          score += 25;
          if (idx < firstPos) firstPos = idx;
        }
      }

      if (score > 0) {
        hits.add((acc: acc, score: score, pos: firstPos));
      }
    }

    if (hits.isEmpty) {
      return (from: null, to: null);
    }

    if (kind == TxKind.transfer) {
      // Cash Out from bKash/Nagad implies destination is Cash!
      if (RegExp(r'(cash\s*out|ক্যাশ\s*আউট|atm\s*withdraw|উত্তোলন)').hasMatch(lower)) {
        hits.sort((a, b) => b.score.compareTo(a.score));
        final FamilyAccount source = hits
            .where((h) => h.acc.subtype != AccountSubtype.cash)
            .firstOrNull
            ?.acc ?? hits.first.acc;
        final FamilyAccount? cashDest = wallets
            .where((FamilyAccount a) => a.subtype == AccountSubtype.cash && a.id != source.id)
            .firstOrNull;
        return (from: source, to: cashDest);
      }

      // Otherwise order distinct matched wallets by where they appear in the sentence ("X থেকে Y-তে")
      hits.sort((a, b) {
        final int posCmp = a.pos.compareTo(b.pos);
        return posCmp != 0 ? posCmp : b.score.compareTo(a.score);
      });
      final FamilyAccount first = hits.first.acc;
      final FamilyAccount? second = hits
          .where((h) => h.acc.id != first.id)
          .firstOrNull
          ?.acc;
      return (from: first, to: second);
    }

    hits.sort((a, b) => b.score.compareTo(a.score));
    final FamilyAccount best = hits.first.acc;
    if (kind == TxKind.income) {
      return (from: null, to: best);
    }
    return (from: best, to: null);
  }

  static List<String> _aliasesForAccount(String accLower, AccountSubtype subtype) {
    final List<String> out = <String>[];
    if (accLower.contains('bkash') || accLower.contains('বিকাশ')) {
      out.addAll(<String>['bkash', 'বিকাশ', 'বিকাশে']);
    }
    if (accLower.contains('nagad') || accLower.contains('নগদ')) {
      out.addAll(<String>['nagad', 'নগদ', 'নগদে']);
    }
    if (accLower.contains('rocket') || accLower.contains('রকেট')) {
      out.addAll(<String>['rocket', 'রকেট']);
    }
    if (accLower.contains('brac') || accLower.contains('ব্র্যাক')) {
      out.addAll(<String>['brac', 'ব্র্যাক', 'ব্রাক']);
    }
    if (accLower.contains('pubali') || accLower.contains('পূবালী')) {
      out.addAll(<String>['pubali', 'পূবালী', 'পুবালী']);
    }
    if (accLower.contains('ucb') || accLower.contains('ইউসিবি')) {
      out.addAll(<String>['ucb', 'ইউসিবি']);
    }
    if (subtype == AccountSubtype.creditCard) {
      out.addAll(<String>['credit card', 'ক্রেডিট কার্ড', 'ক্রেডিট', 'card']);
    }
    if (subtype == AccountSubtype.cash) {
      out.addAll(<String>['cash', 'ক্যাশ', 'ক্যাশে', 'হাতের টাকা']);
    }
    return out;
  }

  static FamilyAccount? _matchCategory(
    String lower, {
    required List<FamilyAccount> accounts,
    required AccountType type,
  }) {
    final List<FamilyAccount> cats = accounts
        .where((FamilyAccount a) => !a.isArchived && a.accountType == type)
        .toList();
    if (cats.isEmpty) return null;

    FamilyAccount? best;
    int bestScore = 0;

    for (final FamilyAccount cat in cats) {
      final String catLower = cat.name.toLowerCase();
      int score = 0;

      if (lower.contains(catLower)) {
        score += 100;
      }

      // Direct word match from category name
      final List<String> words = catLower
          .split(RegExp(r'[\s,()/\-]+'))
          .where((String w) => w.length >= 3)
          .toList();
      for (final String w in words) {
        if (lower.contains(w)) {
          score += 30;
        }
      }

      // Synonym/merchant dictionary boost
      for (final MapEntry<String, List<String>> entry
          in _categoryKeywordMap.entries) {
        final bool catMatchesBucket = catLower.contains(entry.key) ||
            entry.value.any((String kw) => catLower.contains(kw));
        if (!catMatchesBucket) continue;
        for (final String kw in entry.value) {
          if (lower.contains(kw)) {
            score += 40;
          }
        }
      }

      if (score > bestScore) {
        bestScore = score;
        best = cat;
      }
    }

    return bestScore > 0 ? best : null;
  }

  static String? _extractNote(
    String trimmed,
    String ascii,
    String lower, {
    required bool isSms,
  }) {
    if (isSms) {
      // Extract merchant after "at " or "to " in Bank/bKash SMS (e.g. "at SHWAPNO on")
      final RegExp merchantRegex = RegExp(
        r'\b(?:at|to)\s+([A-Za-z0-9][A-Za-z0-9\s.&\-]{1,32}?)(?=\s+(?:on|for|successful|fee|trxid|ref|bal|tk|bdt|\.)|$)',
        caseSensitive: false,
      );
      final RegExpMatch? m = merchantRegex.firstMatch(ascii);
      if (m != null) {
        final String candidate = m.group(1)!.trim();
        if (candidate.isNotEmpty && !RegExp(r'^01[3-9][0-9]{8}$').hasMatch(candidate)) {
          return candidate;
        }
      }
      return null;
    }

    // For short spoken notes, keep the original concise phrase (max 80 chars).
    if (trimmed.length <= 80) {
      return trimmed;
    }
    return trimmed.substring(0, 80);
  }
}
