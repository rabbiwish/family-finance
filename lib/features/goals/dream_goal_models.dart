import 'package:material_ui/material_ui.dart';

int _asInt(dynamic v) => v is int
    ? v
    : (v is num ? v.toInt() : int.tryParse(v?.toString() ?? '') ?? 0);

/// Quick preset template for creating a new Dream Goal in 1 tap.
@immutable
class DreamGoalPreset {
  const DreamGoalPreset({
    required this.emoji,
    required this.titleBn,
    required this.titleEn,
    required this.colorHex,
  });

  final String emoji;
  final String titleBn;
  final String titleEn;
  final String colorHex;
}

const List<DreamGoalPreset> kDreamGoalPresets = <DreamGoalPreset>[
  DreamGoalPreset(
    emoji: '🕋',
    titleBn: 'ওমরাহ / হজ্ব ফান্ড',
    titleEn: 'Umrah / Hajj Fund',
    colorHex: '#0B6E5F',
  ),
  DreamGoalPreset(
    emoji: '🚨',
    titleBn: 'ইমার্জেন্সি ফান্ড',
    titleEn: 'Emergency Fund',
    colorHex: '#16A34A',
  ),
  DreamGoalPreset(
    emoji: '🏠',
    titleBn: 'ফ্ল্যাট / বাড়ি ডিপোজিট',
    titleEn: 'Home Downpayment',
    colorHex: '#D97706',
  ),
  DreamGoalPreset(
    emoji: '🎓',
    titleBn: 'সন্তানের শিক্ষা ফান্ড',
    titleEn: 'Education Fund',
    colorHex: '#7C3AED',
  ),
  DreamGoalPreset(
    emoji: '🚗',
    titleBn: 'ফ্যামিলি গাড়ি',
    titleEn: 'Family Car',
    colorHex: '#0284C7',
  ),
  DreamGoalPreset(
    emoji: '✈️',
    titleBn: 'ফ্যামিলি ট্যুর',
    titleEn: 'Family Vacation',
    colorHex: '#E11D48',
  ),
];

const List<String> kDreamGoalColorPalette = <String>[
  '#0B6E5F',
  '#16A34A',
  '#D97706',
  '#7C3AED',
  '#0284C7',
  '#E11D48',
];

Color parseGoalColor(String hex) {
  final String clean = hex.trim().replaceFirst('#', '');
  if (clean.length == 6) {
    final int? val = int.tryParse('FF$clean', radix: 16);
    if (val != null) return Color(val);
  }
  return const Color(0xFF0B6E5F);
}

/// A family savings Dream Goal (optionally linked to a live ledger account).
@immutable
class DreamGoal {
  const DreamGoal({
    required this.id,
    required this.familyId,
    required this.title,
    this.emoji = '🌟',
    this.colorHex = '#0B6E5F',
    required this.targetPaisa,
    this.savedPaisa = 0,
    this.targetDate,
    this.linkedAccountId,
    this.note = '',
    this.isArchived = false,
  });

  final String id;
  final String familyId;
  final String title;
  final String emoji;
  final String colorHex;
  final int targetPaisa;
  final int savedPaisa;
  final DateTime? targetDate;
  final String? linkedAccountId;
  final String note;
  final bool isArchived;

  Color get color => parseGoalColor(colorHex);

  /// Returns live linked account balance if linked and found in [accountBalances],
  /// otherwise returns [savedPaisa].
  int effectiveSavedPaisa(Map<String, int> accountBalances) {
    if (linkedAccountId != null &&
        accountBalances.containsKey(linkedAccountId)) {
      final int bal = accountBalances[linkedAccountId]!;
      return bal < 0 ? 0 : bal;
    }
    return savedPaisa < 0 ? 0 : savedPaisa;
  }

  double progress(Map<String, int> accountBalances) {
    if (targetPaisa <= 0) return 0.0;
    return (effectiveSavedPaisa(accountBalances) / targetPaisa).clamp(0.0, 1.0);
  }

  int percentInt(Map<String, int> accountBalances) =>
      (progress(accountBalances) * 100).round();

  int remainingPaisa(Map<String, int> accountBalances) {
    final int saved = effectiveSavedPaisa(accountBalances);
    return targetPaisa > saved ? targetPaisa - saved : 0;
  }

  bool isCompleted(Map<String, int> accountBalances) =>
      targetPaisa > 0 && effectiveSavedPaisa(accountBalances) >= targetPaisa;

  /// Months remaining until [targetDate] (minimum 1 when target date is in the future).
  int? monthsRemaining({DateTime? now}) {
    final DateTime? td = targetDate;
    if (td == null) return null;
    final DateTime ref = now ?? DateTime.now();
    final int diffMonths = (td.year - ref.year) * 12 + (td.month - ref.month);
    return diffMonths <= 0 ? 1 : diffMonths;
  }

  /// Suggested monthly deposit in paisa to reach [targetPaisa] by [targetDate].
  int? suggestedMonthlyPaisa(
    Map<String, int> accountBalances, {
    DateTime? now,
  }) {
    final int rem = remainingPaisa(accountBalances);
    if (rem <= 0) return 0;
    final int? months = monthsRemaining(now: now);
    if (months == null || months <= 0) return null;
    return (rem / months).ceil();
  }

  factory DreamGoal.fromJson(Map<String, dynamic> json) {
    final String? rawDate = json['target_date'] as String?;
    return DreamGoal(
      id: (json['id'] as String?) ?? '',
      familyId: (json['family_id'] as String?) ?? '',
      title: (json['title'] as String?) ?? '',
      emoji: (json['emoji'] as String?) ?? '🌟',
      colorHex: (json['color_hex'] as String?) ?? '#0B6E5F',
      targetPaisa: _asInt(json['target_paisa']),
      savedPaisa: _asInt(json['saved_paisa']),
      targetDate: rawDate != null && rawDate.isNotEmpty
          ? DateTime.tryParse(rawDate)
          : null,
      linkedAccountId: json['linked_account_id'] as String?,
      note: (json['note'] as String?) ?? '',
      isArchived: (json['is_archived'] as bool?) ?? false,
    );
  }
}

/// A single recorded deposit toward a [DreamGoal].
@immutable
class DreamGoalContribution {
  const DreamGoalContribution({
    required this.id,
    required this.goalId,
    required this.amountPaisa,
    required this.contributedOn,
    this.memberId,
    this.note = '',
  });

  final String id;
  final String goalId;
  final int amountPaisa;
  final DateTime contributedOn;
  final String? memberId;
  final String note;

  factory DreamGoalContribution.fromJson(Map<String, dynamic> json) {
    return DreamGoalContribution(
      id: (json['id'] as String?) ?? '',
      goalId: (json['goal_id'] as String?) ?? '',
      amountPaisa: _asInt(json['amount_paisa']),
      contributedOn:
          DateTime.tryParse((json['contributed_on'] as String?) ?? '') ??
              DateTime.now(),
      memberId: json['member_id'] as String?,
      note: (json['note'] as String?) ?? '',
    );
  }
}
