import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/money/paisa_formatter.dart';
import '../../core/supabase/supabase_client_provider.dart';
import '../../core/theme/app_theme.dart';
import '../dashboard/dashboard_provider.dart';
import '../onboarding/onboarding_repository.dart';

const List<String> _bnMonths = <String>[
  'জানুয়ারি', 'ফেব্রুয়ারি', 'মার্চ', 'এপ্রিল', 'মে', 'জুন',
  'জুলাই', 'আগস্ট', 'সেপ্টেম্বর', 'অক্টোবর', 'নভেম্বর', 'ডিসেম্বর',
];
const List<String> _enMonths = <String>[
  'January', 'February', 'March', 'April', 'May', 'June',
  'July', 'August', 'September', 'October', 'November', 'December',
];

@immutable
class YearReviewMonth {
  const YearReviewMonth(this.month, this.incomePaisa, this.expensePaisa);
  final int month;
  final int incomePaisa;
  final int expensePaisa;
}

/// Parsed `get_year_review` result (PLAN #18).
@immutable
class YearReview {
  const YearReview({
    required this.year,
    required this.incomePaisa,
    required this.expensePaisa,
    required this.prevIncomePaisa,
    required this.prevExpensePaisa,
    required this.entryCount,
    required this.months,
    required this.topCategories,
    this.biggestDescription,
    this.biggestCategory,
    this.biggestDate,
    this.biggestPaisa,
    this.busiestName,
    this.busiestEntries,
  });

  factory YearReview.fromJson(Map<String, dynamic> j) {
    int n(Object? v) => (v as num?)?.toInt() ?? 0;
    final Map<String, dynamic>? big =
        (j['biggest_expense'] as Map?)?.cast<String, dynamic>();
    final Map<String, dynamic>? busy =
        (j['busiest_member'] as Map?)?.cast<String, dynamic>();
    return YearReview(
      year: n(j['year']),
      incomePaisa: n(j['income_paisa']),
      expensePaisa: n(j['expense_paisa']),
      prevIncomePaisa: n(j['prev_income_paisa']),
      prevExpensePaisa: n(j['prev_expense_paisa']),
      entryCount: n(j['entry_count']),
      months: ((j['months'] as List?) ?? const <dynamic>[])
          .whereType<Map<dynamic, dynamic>>()
          .map((Map<dynamic, dynamic> m) => YearReviewMonth(
                n(m['month']),
                n(m['income_paisa']),
                n(m['expense_paisa']),
              ))
          .toList(growable: false),
      topCategories: ((j['top_categories'] as List?) ?? const <dynamic>[])
          .whereType<Map<dynamic, dynamic>>()
          .map((Map<dynamic, dynamic> m) =>
              MapEntry<String, int>((m['name'] as String?) ?? '', n(m['spent_paisa'])))
          .toList(growable: false),
      biggestDescription: big?['description'] as String?,
      biggestCategory: big?['category'] as String?,
      biggestDate: DateTime.tryParse((big?['date'] as String?) ?? ''),
      biggestPaisa: big == null ? null : n(big['amount_paisa']),
      busiestName: busy?['name'] as String?,
      busiestEntries: busy == null ? null : n(busy['entries']),
    );
  }

  final int year;
  final int incomePaisa;
  final int expensePaisa;
  final int prevIncomePaisa;
  final int prevExpensePaisa;
  final int entryCount;
  final List<YearReviewMonth> months;
  final List<MapEntry<String, int>> topCategories;
  final String? biggestDescription;
  final String? biggestCategory;
  final DateTime? biggestDate;
  final int? biggestPaisa;
  final String? busiestName;
  final int? busiestEntries;

  int get savingsPaisa => incomePaisa - expensePaisa;

  /// Savings as a share of income, null without income.
  double? get savingsRate => incomePaisa > 0 ? savingsPaisa / incomePaisa : null;

  /// Expense change vs the previous year (null when last year had none).
  double? get expenseChange => prevExpensePaisa > 0
      ? (expensePaisa - prevExpensePaisa) / prevExpensePaisa
      : null;

  /// Month with the highest / lowest spending among months that had any.
  YearReviewMonth? get highestMonth {
    final List<YearReviewMonth> s =
        months.where((YearReviewMonth m) => m.expensePaisa > 0).toList();
    if (s.isEmpty) return null;
    s.sort((YearReviewMonth a, YearReviewMonth b) => b.expensePaisa.compareTo(a.expensePaisa));
    return s.first;
  }

  YearReviewMonth? get lowestMonth {
    final List<YearReviewMonth> s =
        months.where((YearReviewMonth m) => m.expensePaisa > 0).toList();
    if (s.length < 2) return null;
    s.sort((YearReviewMonth a, YearReviewMonth b) => a.expensePaisa.compareTo(b.expensePaisa));
    return s.first;
  }
}

final yearReviewProvider =
    FutureProvider.family<YearReview?, int>((Ref ref, int year) async {
  final SupabaseClient? client = ref.watch(supabaseClientProvider);
  final ActiveFamilyContext? membership =
      await ref.watch(currentMembershipProvider.future);
  if (client == null || membership == null) {
    return null;
  }
  final dynamic v = await client.rpc(
    'get_year_review',
    params: <String, dynamic>{
      'p_family_id': membership.family.id,
      'p_year': year,
    },
  );
  if (v is! Map) {
    return null;
  }
  return YearReview.fromJson(Map<String, dynamic>.from(v));
});

/// The year the review should open on: last year in January, else this year.
int defaultReviewYear([DateTime? now]) {
  final DateTime d = now ?? DateTime.now();
  return d.month == 1 ? d.year - 1 : d.year;
}

/// Home shows the year-review card from 25 December to 31 January.
bool isYearReviewSeason([DateTime? now]) {
  final DateTime d = now ?? DateTime.now();
  return (d.month == 12 && d.day >= 25) || d.month == 1;
}

class YearReviewHomeCard extends ConsumerWidget {
  const YearReviewHomeCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!isYearReviewSeason()) {
      return const SizedBox.shrink();
    }
    final bool bn = ref.watch(appLocaleProvider) == AppLocale.bn;
    final int year = defaultReviewYear();
    final String y = PaisaFormatter.toLocalizedDigits('$year',
        bn ? AppLocale.bn : AppLocale.en);
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Material(
        key: const Key('year_review_home_card'),
        borderRadius: BorderRadius.circular(18),
        clipBehavior: Clip.antiAlias,
        child: Ink(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: <Color>[AppColors.heroStart, AppColors.heroEnd],
            ),
          ),
          child: InkWell(
            onTap: () => context.push('/year-review'),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: <Widget>[
                  const Icon(Icons.celebration_outlined, color: Colors.white, size: 30),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          bn ? '$y সালের সারাংশ তৈরি' : 'Your $y in review is ready',
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w800,
                            fontSize: AppText.title,
                          ),
                        ),
                        Text(
                          bn
                              ? 'আয়, খরচ, সঞ্চয় আর শীর্ষ খাত এক নজরে'
                              : 'Income, spending, savings and top categories',
                          style: const TextStyle(color: Colors.white70, fontSize: AppText.label),
                        ),
                      ],
                    ),
                  ),
                  const Icon(Icons.chevron_right_rounded, color: Colors.white),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class YearReviewScreen extends ConsumerStatefulWidget {
  const YearReviewScreen({super.key, this.initialYear});

  final int? initialYear;

  @override
  ConsumerState<YearReviewScreen> createState() => _YearReviewScreenState();
}

class _YearReviewScreenState extends ConsumerState<YearReviewScreen> {
  late int _year = widget.initialYear ?? defaultReviewYear();
  final GlobalKey _captureKey = GlobalKey();
  bool _sharing = false;

  Future<void> _shareImage(bool bn) async {
    final RenderObject? ro = _captureKey.currentContext?.findRenderObject();
    if (ro is! RenderRepaintBoundary) {
      return;
    }
    setState(() => _sharing = true);
    try {
      final ui.Image image = await ro.toImage(pixelRatio: 2.5);
      final ByteData? data = await image.toByteData(format: ui.ImageByteFormat.png);
      if (data == null) {
        return;
      }
      final String name = 'year-review-$_year.png';
      await SharePlus.instance.share(
        ShareParams(
          files: <XFile>[
            XFile.fromData(data.buffer.asUint8List(), mimeType: 'image/png', name: name),
          ],
          fileNameOverrides: <String>[name],
          subject: bn ? '$_year সালের সারাংশ' : '$_year in review',
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(bn ? 'শেয়ার হয়নি: $e' : 'Could not share: $e')),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _sharing = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final AppLocale locale = ref.watch(appLocaleProvider);
    final bool bn = locale == AppLocale.bn;
    final bool hide = ref.watch(privacyHideBalancesProvider);
    final String symbol =
        ref.watch(currentMembershipProvider).value?.family.currencySymbol ?? '৳';
    final AsyncValue<YearReview?> async = ref.watch(yearReviewProvider(_year));
    String money(int p) =>
        PaisaFormatter.format(p, symbol: symbol, locale: locale, hideAmount: hide);
    String digits(String s) => PaisaFormatter.toLocalizedDigits(s, locale);
    final int thisYear = DateTime.now().year;

    return Scaffold(
      appBar: AppBar(
        title: Text(bn ? 'বছরের সারাংশ' : 'Year in review'),
        actions: <Widget>[
          IconButton(
            key: const Key('year_review_share'),
            tooltip: bn ? 'ছবি শেয়ার' : 'Share image',
            onPressed: _sharing || async.value == null ? null : () => _shareImage(bn),
            icon: const Icon(Icons.ios_share_rounded),
          ),
        ],
      ),
      body: Column(
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: <Widget>[
                IconButton(
                  key: const Key('year_review_prev'),
                  onPressed: _year > 2000 ? () => setState(() => _year--) : null,
                  icon: const Icon(Icons.chevron_left_rounded),
                ),
                Text(
                  digits('$_year'),
                  style: Theme.of(context)
                      .textTheme
                      .titleLarge
                      ?.copyWith(fontWeight: FontWeight.w800),
                ),
                IconButton(
                  key: const Key('year_review_next'),
                  onPressed: _year < thisYear ? () => setState(() => _year++) : null,
                  icon: const Icon(Icons.chevron_right_rounded),
                ),
              ],
            ),
          ),
          Expanded(
            child: async.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (Object e, _) => Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(
                    bn ? 'সারাংশ আনা যায়নি। ইন্টারনেট দেখুন।' : 'Could not load. Check the internet.',
                    textAlign: TextAlign.center,
                  ),
                ),
              ),
              data: (YearReview? r) {
                if (r == null) {
                  return Center(
                    child: Text(bn ? 'ইন্টারনেট সংযোগ লাগবে' : 'Needs an internet connection'),
                  );
                }
                return SingleChildScrollView(
                  padding: const EdgeInsets.all(16),
                  child: RepaintBoundary(
                    key: _captureKey,
                    child: ColoredBox(
                      color: Theme.of(context).scaffoldBackgroundColor,
                      child: _YearReviewBody(r: r, bn: bn, money: money, digits: digits),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _YearReviewBody extends StatelessWidget {
  const _YearReviewBody({
    required this.r,
    required this.bn,
    required this.money,
    required this.digits,
  });

  final YearReview r;
  final bool bn;
  final String Function(int) money;
  final String Function(String) digits;

  String _month(int m) => (bn ? _bnMonths : _enMonths)[m - 1];

  String _pct(double v) => digits('${(v * 100).abs().round()}%');

  @override
  Widget build(BuildContext context) {
    final TextTheme t = Theme.of(context).textTheme;
    if (r.entryCount == 0) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 48),
        child: Center(
          child: Text(
            bn ? 'এই বছরে কোনো লেনদেন নেই' : 'No transactions in this year',
            style: t.bodyLarge,
          ),
        ),
      );
    }
    final double? change = r.expenseChange;
    final YearReviewMonth? hi = r.highestMonth;
    final YearReviewMonth? lo = r.lowestMonth;
    final int maxMonth = r.months.fold<int>(
        1, (int m, YearReviewMonth x) => x.expensePaisa > m ? x.expensePaisa : m);
    final int maxCat = r.topCategories.isEmpty ? 1 : r.topCategories.first.value;

    Widget card({required Widget child, Key? key}) => Card(
          key: key,
          margin: const EdgeInsets.only(bottom: 12),
          child: Padding(padding: const EdgeInsets.all(14), child: child),
        );

    Widget stat(String label, String value, Color color) => Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(label, style: t.labelMedium),
              const SizedBox(height: 2),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  value,
                  style: t.titleMedium?.copyWith(fontWeight: FontWeight.w800, color: color),
                ),
              ),
            ],
          ),
        );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        card(
          key: const Key('year_review_totals'),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  stat(bn ? 'মোট আয়' : 'Income', money(r.incomePaisa), AppColors.incomeGreen),
                  stat(bn ? 'মোট খরচ' : 'Spending', money(r.expensePaisa), AppColors.expenseRed),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: <Widget>[
                  stat(
                    bn ? 'সঞ্চয়' : 'Savings',
                    money(r.savingsPaisa),
                    r.savingsPaisa >= 0 ? AppColors.indigoStart : AppColors.expenseRed,
                  ),
                  stat(
                    bn ? 'আয়ের কত ভাগ সঞ্চয়' : 'Savings rate',
                    r.savingsRate == null
                        ? '—'
                        : '${r.savingsRate! < 0 ? '-' : ''}${_pct(r.savingsRate!)}',
                    AppColors.indigoStart,
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                bn
                    ? 'মোট ${digits('${r.entryCount}')}টি লেনদেন'
                    : '${r.entryCount} transactions',
                style: t.bodySmall,
              ),
              if (change != null)
                Text(
                  bn
                      ? 'আগের বছরের চেয়ে খরচ ${_pct(change)} ${change >= 0 ? 'বেশি' : 'কম'}'
                      : 'Spending ${_pct(change)} ${change >= 0 ? 'higher' : 'lower'} than last year',
                  style: t.bodySmall?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: change > 0 ? AppColors.expenseRed : AppColors.incomeGreen,
                  ),
                ),
            ],
          ),
        ),
        card(
          key: const Key('year_review_months'),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(bn ? 'মাসভিত্তিক খরচ' : 'Spending by month',
                  style: t.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
              const SizedBox(height: 10),
              SizedBox(
                height: 110,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: <Widget>[
                    for (final YearReviewMonth m in r.months)
                      Expanded(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: <Widget>[
                            Flexible(
                              child: FractionallySizedBox(
                                heightFactor: m.expensePaisa <= 0
                                    ? 0.02
                                    : (m.expensePaisa / maxMonth).clamp(0.02, 1.0),
                                child: Container(
                                  margin: const EdgeInsets.symmetric(horizontal: 2),
                                  decoration: BoxDecoration(
                                    color: m.month == hi?.month
                                        ? AppColors.expenseFill
                                        : AppColors.expenseRed.withValues(alpha: 0.35),
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(digits('${m.month}'), style: t.labelSmall),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              if (hi != null)
                Text(
                  bn
                      ? 'সবচেয়ে বেশি খরচ: ${_month(hi.month)} (${money(hi.expensePaisa)})'
                      : 'Highest: ${_month(hi.month)} (${money(hi.expensePaisa)})',
                  style: t.bodySmall,
                ),
              if (lo != null)
                Text(
                  bn
                      ? 'সবচেয়ে কম খরচ: ${_month(lo.month)} (${money(lo.expensePaisa)})'
                      : 'Lowest: ${_month(lo.month)} (${money(lo.expensePaisa)})',
                  style: t.bodySmall,
                ),
            ],
          ),
        ),
        if (r.topCategories.isNotEmpty)
          card(
            key: const Key('year_review_categories'),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(bn ? 'শীর্ষ ৫ খাত' : 'Top 5 categories',
                    style: t.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                const SizedBox(height: 8),
                for (int i = 0; i < r.topCategories.length; i++) ...<Widget>[
                  Row(
                    children: <Widget>[
                      Text(digits('${i + 1}. '), style: t.bodyMedium),
                      Expanded(
                        child: Text(r.topCategories[i].key,
                            overflow: TextOverflow.ellipsis, style: t.bodyMedium),
                      ),
                      Text(money(r.topCategories[i].value),
                          style: t.bodyMedium?.copyWith(fontWeight: FontWeight.w700)),
                    ],
                  ),
                  const SizedBox(height: 4),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(
                      value: (r.topCategories[i].value / maxCat).clamp(0, 1).toDouble(),
                      minHeight: 6,
                      color: AppColors.indigoStart,
                      backgroundColor: AppColors.indigoStart.withValues(alpha: 0.12),
                    ),
                  ),
                  const SizedBox(height: 8),
                ],
              ],
            ),
          ),
        if (r.biggestPaisa != null || r.busiestName != null)
          card(
            key: const Key('year_review_highlights'),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                if (r.biggestPaisa != null) ...<Widget>[
                  Text(bn ? 'বছরের সবচেয়ে বড় খরচ' : 'Biggest single expense',
                      style: t.labelMedium),
                  Text(
                    money(r.biggestPaisa!),
                    style: t.titleMedium?.copyWith(
                        fontWeight: FontWeight.w800, color: AppColors.expenseRed),
                  ),
                  Text(
                    <String>[
                      if ((r.biggestDescription ?? '').trim().isNotEmpty)
                        r.biggestDescription!.trim(),
                      if (r.biggestCategory != null) r.biggestCategory!,
                      if (r.biggestDate != null)
                        '${digits('${r.biggestDate!.day}')} ${_month(r.biggestDate!.month)}',
                    ].join(' · '),
                    style: t.bodySmall,
                  ),
                  const SizedBox(height: 10),
                ],
                if (r.busiestName != null) ...<Widget>[
                  Text(bn ? 'সবচেয়ে বেশি খরচ লিখেছেন' : 'Most expenses recorded by',
                      style: t.labelMedium),
                  Text(
                    bn
                        ? '${r.busiestName} (${digits('${r.busiestEntries ?? 0}')}টি)'
                        : '${r.busiestName} (${r.busiestEntries ?? 0})',
                    style: t.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                  ),
                ],
              ],
            ),
          ),
        Text(
          bn ? 'Family Finance · ${digits('${r.year}')} সালের সারাংশ' : 'Family Finance · ${r.year} in review',
          textAlign: TextAlign.center,
          style: t.labelSmall,
        ),
      ],
    );
  }
}
