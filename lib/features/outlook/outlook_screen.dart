import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/models/accounting_models.dart';
import '../../core/money/paisa_formatter.dart';
import '../../core/supabase/supabase_client_provider.dart';
import '../../core/theme/app_theme.dart';
import '../dashboard/dashboard_provider.dart';
import '../dashboard/widgets/home_sections.dart' show openAppRoute;
import '../dues/dues_sheets.dart' show formatDueDate;
import '../investments/investment_sheets.dart';
import '../onboarding/onboarding_repository.dart';
import '../transactions/quick_entry_sheet.dart' show showBlurredModalSheet;
import 'outlook_models.dart';
import 'outlook_repository.dart';

/// "সামনের হিসাব": what is left at the end of the month, and how long the
/// emergency fund lasts.
class OutlookScreen extends ConsumerStatefulWidget {
  const OutlookScreen({super.key});

  @override
  ConsumerState<OutlookScreen> createState() => _OutlookScreenState();
}

class _OutlookScreenState extends ConsumerState<OutlookScreen> {
  late bool _nextMonth = prefersNextMonth(DateTime.now());

  @override
  Widget build(BuildContext context) {
    final AppStrings s = AppStrings.of(ref.watch(appLocaleProvider));
    final ActiveFamilyContext? membership = ref
        .watch(currentMembershipProvider)
        .value;
    final AsyncValue<OutlookData?> async = ref.watch(outlookProvider);
    final OutlookData? data = async.value;
    final bool hide = ref.watch(privacyHideBalancesProvider);
    final String symbol = membership?.family.currencySymbol ?? r'$';
    String money(int p) => PaisaFormatter.format(
      p,
      symbol: symbol,
      locale: s.locale,
      hideAmount: hide,
    );

    return Scaffold(
      appBar: AppBar(title: Text(tr(s, 'সামনের হিসাব', 'Looking ahead'))),
      body: data == null
          ? Center(
              child: async.isLoading
                  ? const CircularProgressIndicator()
                  : Padding(
                      padding: const EdgeInsets.all(28),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Text(
                            tr(
                              s,
                              'হিসাবটা আনা যায়নি। ইন্টারনেট দেখে আবার চেষ্টা করুন।',
                              'Could not load this. Check the internet and try again.',
                            ),
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 14),
                          OutlinedButton(
                            onPressed: () => ref.invalidate(outlookProvider),
                            child: Text(tr(s, 'আবার চেষ্টা', 'Try again')),
                          ),
                        ],
                      ),
                    ),
            )
          : RefreshIndicator(
              onRefresh: () => ref.refresh(outlookProvider.future),
              child: ListView(
                padding: EdgeInsets.fromLTRB(
                  16,
                  12,
                  16,
                  28 + MediaQuery.viewPaddingOf(context).bottom,
                ),
                children: <Widget>[
                  SegmentedButton<bool>(
                    key: const Key('outlook_period'),
                    showSelectedIcon: false,
                    segments: <ButtonSegment<bool>>[
                      ButtonSegment<bool>(
                        value: false,
                        label: Text(tr(s, 'এই মাস শেষে', 'This month end')),
                      ),
                      ButtonSegment<bool>(
                        value: true,
                        label: Text(tr(s, 'পরের মাস শেষে', 'Next month end')),
                      ),
                    ],
                    selected: <bool>{_nextMonth},
                    onSelectionChanged: (Set<bool> v) =>
                        setState(() => _nextMonth = v.first),
                  ),
                  const SizedBox(height: 12),
                  _LeftCard(
                    outlook: computeOutlook(
                      data,
                      DateTime.now(),
                      nextMonth: _nextMonth,
                    ),
                    inputs: data.inputs,
                    money: money,
                    s: s,
                    canEdit: membership?.member.isHead ?? false,
                    onEditIncome: () => _editIncome(data.inputs.settings),
                  ),
                  const SizedBox(height: 16),
                  _FundCard(
                    fund: computeEmergencyFund(data),
                    money: money,
                    s: s,
                    canEdit: membership?.member.isHead ?? false,
                    onEdit: () => _editFund(data),
                  ),
                ],
              ),
            ),
    );
  }

  Future<void> _editIncome(OutlookSettings settings) =>
      showBlurredModalSheet<void>(
        context,
        child: _IncomeSheet(settings: settings),
      );

  Future<void> _editFund(OutlookData data) => showBlurredModalSheet<void>(
    context,
    child: _FundSheet(data: data),
  );
}

class _Line extends StatelessWidget {
  const _Line({
    required this.label,
    required this.value,
    this.note,
    this.color,
    this.indent = false,
  });

  final String label;
  final String value;
  final String? note;
  final Color? color;
  final bool indent;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(indent ? 12 : 0, 5, 0, 5),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                label,
                style: TextStyle(
                  fontSize: indent ? AppText.label : AppText.body,
                  fontWeight: FontWeight.w500,
                  color: indent
                      ? AppColors.textSecondary
                      : AppColors.textPrimary,
                ),
              ),
              if (note != null)
                Text(
                  note!,
                  style: TextStyle(
                    fontSize: AppText.small,
                    color: AppColors.textSecondary,
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(width: 10),
        Text(
          value,
          style: TextStyle(
            fontSize: indent ? AppText.label : AppText.body,
            fontWeight: FontWeight.w600,
            color: color ?? AppColors.textPrimary,
          ),
        ),
      ],
    ),
  );
}

class _LeftCard extends StatefulWidget {
  const _LeftCard({
    required this.outlook,
    required this.inputs,
    required this.money,
    required this.s,
    required this.canEdit,
    required this.onEditIncome,
  });

  final MoneyOutlook outlook;
  final OutlookInputs inputs;
  final String Function(int) money;
  final AppStrings s;
  final bool canEdit;
  final VoidCallback onEditIncome;

  @override
  State<_LeftCard> createState() => _LeftCardState();
}

class _LeftCardState extends State<_LeftCard> {
  bool _open = false;

  String _kind(OutlookPayment p, AppStrings s) => switch (p.kind) {
    OutlookKind.bill => p.title,
    OutlookKind.loan =>
      '${tr(s, 'ঋণের কিস্তি', 'Loan installment')}${p.title.isEmpty ? '' : ' · ${p.title}'}',
    OutlookKind.card => '${p.title} · ${tr(s, 'কার্ডের বিল', 'card bill')}',
    OutlookKind.nextCard =>
      '${p.title} · ${tr(s, 'পরের বিল (আনুমানিক)', 'next bill (estimate)')}',
    OutlookKind.due => '${p.title} · ${tr(s, 'ধার শোধ', 'repay debt')}',
  };

  @override
  Widget build(BuildContext context) {
    final AppStrings s = widget.s;
    final MoneyOutlook o = widget.outlook;
    final OutlookInputs inputs = widget.inputs;
    String n(int v) => PaisaFormatter.toLocalizedDigits('$v', s.locale);
    final String Function(int) money = widget.money;
    final bool short = o.leftPaisa < 0;
    final TextStyle small = TextStyle(
      fontSize: AppText.small,
      color: AppColors.textSecondary,
      height: 1.4,
    );

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: AppTheme.elevatedCardDecoration(radius: 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Text(
            '${formatDueDate(o.end, s)} ${tr(s, 'তারিখে থাকতে পারে', 'you may have')}',
            style: TextStyle(
              fontSize: AppText.label,
              fontWeight: FontWeight.w600,
              color: AppColors.textSecondary,
            ),
          ),
          Text(
            '${short ? '-' : ''}${tr(s, 'প্রায়', 'about')} ${money(o.leftPaisa.abs())}',
            key: const Key('outlook_left'),
            style: TextStyle(
              fontSize: AppText.display,
              fontWeight: FontWeight.w800,
              color: short ? AppColors.expenseRed : AppColors.indigoStart,
            ),
          ),
          if (short)
            Text(
              tr(
                s,
                'এভাবে চললে টাকা কম পড়তে পারে।',
                'At this rate the money may run short.',
              ),
              style: TextStyle(
                fontSize: AppText.label,
                fontWeight: FontWeight.w600,
                color: AppColors.expenseRed,
              ),
            ),
          const SizedBox(height: 10),
          const Divider(height: 1),
          const SizedBox(height: 6),
          _Line(
            label: tr(s, 'এখন হাতে আছে', 'In hand now'),
            note: tr(s, 'ক্যাশ, ব্যাংক, ওয়ালেট', 'Cash, bank, wallets'),
            value: money(o.startPaisa),
          ),
          if (o.incomePaisa != null)
            _Line(
              label: tr(s, 'আয় আসবে', 'Income to come'),
              value: '+${money(o.incomePaisa!)}',
              color: AppColors.incomeGreen,
            ),
          _Line(
            label: tr(s, 'রোজকার খরচ', 'Everyday spending'),
            note: inputs.hasUsualDay
                ? '${n(o.days)} ${tr(s, 'দিন', 'days')} × ${money(o.dailyPaisa)}'
                : tr(
                    s,
                    'এক সপ্তাহের হিসাব জমলে ধরা হবে',
                    'Counted after a week of entries',
                  ),
            value: '-${money(o.dailyTotalPaisa)}',
            color: AppColors.expenseRed,
          ),
          _Line(
            label: tr(s, 'বিল, কিস্তি ও কার্ড', 'Bills, installments, cards'),
            value: '-${money(o.paymentsPaisa)}',
            color: AppColors.expenseRed,
          ),
          if (o.payments.isNotEmpty)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                key: const Key('outlook_payments_toggle'),
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                ),
                onPressed: () => setState(() => _open = !_open),
                child: Text(
                  _open
                      ? tr(s, 'তালিকা লুকান', 'Hide the list')
                      : tr(
                          s,
                          '${n(o.payments.length)}টি পেমেন্ট দেখুন',
                          'See ${o.payments.length} payments',
                        ),
                ),
              ),
            ),
          if (_open)
            for (final OutlookPayment p in o.payments)
              _Line(
                indent: true,
                label: _kind(p, s),
                note: formatDueDate(p.date, s),
                value: p.amountPaisa == null
                    ? tr(s, 'জানা নেই', 'not known')
                    : money(p.amountPaisa!),
              ),
          const SizedBox(height: 4),
          if (o.incomePaisa == null)
            _Notice(
              text: tr(
                s,
                'মাসের আয় জানা নেই, তাই সামনের আয় এখানে ধরা হয়নি।',
                'Your monthly income is not known, so income to come is not counted.',
              ),
            ),
          if (o.unknownPayments > 0)
            _Notice(
              text: tr(
                s,
                '${n(o.unknownPayments)}টি বিলের টাকা জানা নেই, সেগুলো বাদ আছে।',
                '${o.unknownPayments} bills have no known amount and are left out.',
              ),
            ),
          if (widget.canEdit)
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                key: const Key('outlook_income_button'),
                onPressed: widget.onEditIncome,
                icon: const Icon(Icons.edit_outlined, size: 18),
                label: Text(
                  o.incomePaisa == null
                      ? tr(s, 'মাসের আয় বসান', 'Enter monthly income')
                      : tr(s, 'মাসের আয় বদলান', 'Change monthly income'),
                ),
              ),
            ),
          const SizedBox(height: 8),
          Text(
            <String>[
              if (inputs.hasUsualDay)
                tr(
                  s,
                  'রোজকার খরচ গত ${n(inputs.sampleDays)} দিনের গড়, বিল ছাড়া।',
                  'Everyday spending is the average of the last ${inputs.sampleDays} days, without bills.',
                ),
              if (inputs.oneOffCount > 0)
                tr(
                  s,
                  '${n(inputs.oneOffCount)}টি বড় এককালীন খরচ (${money(inputs.oneOffPaisa)}) গড়ে ধরা হয়নি।',
                  '${inputs.oneOffCount} big one-off purchases (${money(inputs.oneOffPaisa)}) are not in the average.',
                ),
              if (o.owedToUsPaisa > 0)
                tr(
                  s,
                  'এর মধ্যে ${money(o.owedToUsPaisa)} ফেরত পাওয়ার কথা, সেটাও ধরা হয়নি।',
                  '${money(o.owedToUsPaisa)} is due back to you by then; it is not counted.',
                ),
              tr(s, 'এটা আনুমানিক হিসাব।', 'This is an estimate.'),
            ].join(' '),
            style: small,
          ),
        ],
      ),
    );
  }
}

class _Notice extends StatelessWidget {
  const _Notice({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.only(bottom: 8),
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
    decoration: BoxDecoration(
      color: AppColors.warningSoft,
      borderRadius: BorderRadius.circular(12),
    ),
    child: Text(
      text,
      style: TextStyle(
        fontSize: AppText.small,
        fontWeight: FontWeight.w600,
        color: AppColors.warningText,
      ),
    ),
  );
}

/// "২.৫" months, one decimal, without a trailing zero.
String monthsText(double m, AppLocale locale) {
  final String v = m >= 100 ? '99+' : ((m * 10).floor() / 10).toString();
  return PaisaFormatter.toLocalizedDigits(
    v.endsWith('.0') ? v.substring(0, v.length - 2) : v,
    locale,
  );
}

class _FundCard extends StatelessWidget {
  const _FundCard({
    required this.fund,
    required this.money,
    required this.s,
    required this.canEdit,
    required this.onEdit,
  });

  final EmergencyFund fund;
  final String Function(int) money;
  final AppStrings s;
  final bool canEdit;
  final VoidCallback onEdit;

  @override
  Widget build(BuildContext context) {
    final double? months = fund.months;
    final bool done = months != null && fund.missingPaisa == 0;
    final String target = PaisaFormatter.toLocalizedDigits(
      '${fund.targetMonths}',
      s.locale,
    );
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: AppTheme.elevatedCardDecoration(radius: 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Text(
            tr(s, 'জরুরি তহবিল', 'Emergency fund'),
            style: TextStyle(
              fontSize: AppText.title,
              fontWeight: FontWeight.w700,
              color: AppColors.textPrimary,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            months == null
                ? tr(
                    s,
                    'মাসে কত লাগে জানা নেই',
                    'Your monthly need is not known yet',
                  )
                : tr(
                    s,
                    'আয় বন্ধ হলেও প্রায় ${monthsText(months, s.locale)} মাস চলবে',
                    'Lasts about ${monthsText(months, s.locale)} months without income',
                  ),
            key: const Key('fund_months'),
            style: TextStyle(
              fontSize: AppText.heading,
              fontWeight: FontWeight.w800,
              color: done ? AppColors.incomeGreen : AppColors.textPrimary,
            ),
          ),
          if (months != null) ...<Widget>[
            const SizedBox(height: 10),
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: LinearProgressIndicator(
                value: fund.progress,
                minHeight: 8,
                color: AppColors.incomeBright,
                backgroundColor: AppColors.track,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              done
                  ? tr(
                      s,
                      '$target মাসের লক্ষ্য পূরণ হয়েছে।',
                      'Your $target-month target is reached.',
                    )
                  : tr(
                      s,
                      'লক্ষ্য $target মাস (${money(fund.targetPaisa)}), আরও ${money(fund.missingPaisa)} লাগবে।',
                      'Target $target months (${money(fund.targetPaisa)}); ${money(fund.missingPaisa)} to go.',
                    ),
              style: TextStyle(
                fontSize: AppText.label,
                color: AppColors.textSecondary,
              ),
            ),
          ],
          const SizedBox(height: 8),
          const Divider(height: 1),
          const SizedBox(height: 6),
          _Line(
            label: tr(s, 'তহবিলে আছে', 'In the fund'),
            note: fund.accounts.isEmpty
                ? tr(s, 'কোনো অ্যাকাউন্ট বাছা নেই', 'No account chosen')
                : fund.accounts.map((FamilyAccount a) => a.name).join(', '),
            value: money(fund.savedPaisa),
          ),
          _Line(
            label: tr(s, 'মাসে লাগে', 'Needed per month'),
            note: fund.typedNeedPaisa != null
                ? tr(s, 'আপনার বসানো অঙ্ক', 'Entered by you')
                : <String>[
                    '${tr(s, 'রোজকার খরচ', 'everyday')} ${money(fund.everydayPaisa)}',
                    if (fund.billsPaisa > 0)
                      '${tr(s, 'বিল', 'bills')} ${money(fund.billsPaisa)}',
                    if (fund.installmentsPaisa > 0)
                      '${tr(s, 'কিস্তি', 'installments')} ${money(fund.installmentsPaisa)}',
                  ].join(' + '),
            value: money(fund.needPaisa),
          ),
          if (canEdit)
            Align(
              alignment: Alignment.centerLeft,
              child: Padding(
                padding: const EdgeInsets.only(top: 6),
                child: OutlinedButton.icon(
                  key: const Key('fund_edit_button'),
                  onPressed: onEdit,
                  icon: const Icon(Icons.tune_rounded, size: 18),
                  label: Text(
                    tr(s, 'লক্ষ্য ও অ্যাকাউন্ট', 'Target and accounts'),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Saves [settings]; returns an error text, or `null` when saved.
Future<String?> _saveSettings(
  WidgetRef ref,
  OutlookSettings settings,
  AppStrings s,
) async {
  final ActiveFamilyContext? membership = ref
      .read(currentMembershipProvider)
      .value;
  if (membership == null) {
    return s.genericError;
  }
  try {
    await ref
        .read(outlookRepositoryProvider)
        .saveSettings(membership.family.id, settings);
    ref.invalidate(outlookProvider);
    return null;
  } catch (e) {
    return e.toString().contains('FORBIDDEN_HEAD_ONLY')
        ? tr(
            s,
            'শুধু পরিবারের প্রধান এটা বদলাতে পারেন',
            'Only the family head can change this',
          )
        : tr(
            s,
            'সেভ হয়নি। ইন্টারনেট দেখে আবার চেষ্টা করুন।',
            'Not saved. Check the internet and try again.',
          );
  }
}

/// Paisa typed in [text]; `(null, true)` when empty, `(null, false)` if wrong.
(int?, bool) _optionalAmount(String text) {
  if (text.trim().isEmpty) return (null, true);
  final int? p = PaisaFormatter.parseToPaisa(text);
  return p == null || p < 0 ? (null, false) : (p == 0 ? null : p, true);
}

class _IncomeSheet extends ConsumerStatefulWidget {
  const _IncomeSheet({required this.settings});

  final OutlookSettings settings;

  @override
  ConsumerState<_IncomeSheet> createState() => _IncomeSheetState();
}

class _IncomeSheetState extends ConsumerState<_IncomeSheet> {
  late final TextEditingController _amount = TextEditingController(
    text: widget.settings.monthlyIncomePaisa == null
        ? ''
        : plainAmount(widget.settings.monthlyIncomePaisa!),
  );
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  Future<void> _save(AppStrings s) async {
    final (int? paisa, bool ok) = _optionalAmount(_amount.text);
    if (!ok) {
      setState(
        () => _error = tr(s, 'সঠিক টাকার পরিমাণ লিখুন', 'Enter a valid amount'),
      );
      return;
    }
    setState(() => _saving = true);
    final OutlookSettings old = widget.settings;
    final String? error = await _saveSettings(
      ref,
      OutlookSettings(
        monthlyIncomePaisa: paisa,
        targetMonths: old.targetMonths,
        monthlyNeedPaisa: old.monthlyNeedPaisa,
        fundAccountIds: old.fundAccountIds,
      ),
      s,
    );
    if (!mounted) return;
    if (error == null) {
      Navigator.of(context).pop();
    } else {
      setState(() {
        _saving = false;
        _error = error;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final AppStrings s = AppStrings.of(ref.watch(appLocaleProvider));
    return SheetShell(
      title: tr(s, 'মাসে সাধারণত কত আয় হয়?', 'Usual income in a month'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Text(
            tr(
              s,
              'পরিবারের সবার আয় মিলিয়ে লিখুন। এই মাসে যা এসে গেছে সেটা অ্যাপ নিজে বাদ দেবে। খালি রাখলে সামনের আয় ধরা হবে না।',
              'Add up everyone in the family. Income already received this month is taken off for you. Leave empty to not count income to come.',
            ),
            style: TextStyle(
              fontSize: AppText.label,
              color: AppColors.textSecondary,
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const Key('monthly_income_input'),
            controller: _amount,
            autofocus: true,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(labelText: s.amountLabel),
          ),
          if (_error != null) ...<Widget>[
            const SizedBox(height: 12),
            SheetErrorBanner(_error!),
          ],
          const SizedBox(height: 18),
          FilledButton(
            key: const Key('save_monthly_income'),
            onPressed: _saving ? null : () => _save(s),
            child: Text(s.save),
          ),
        ],
      ),
    );
  }
}

class _FundSheet extends ConsumerStatefulWidget {
  const _FundSheet({required this.data});

  final OutlookData data;

  @override
  ConsumerState<_FundSheet> createState() => _FundSheetState();
}

class _FundSheetState extends ConsumerState<_FundSheet> {
  late final OutlookSettings _old = widget.data.inputs.settings;
  late int _months = _old.targetMonths;
  late final Set<String> _chosen = computeEmergencyFund(
    widget.data,
  ).accounts.map((FamilyAccount a) => a.id).toSet();
  late final TextEditingController _need = TextEditingController(
    text: _old.monthlyNeedPaisa == null
        ? ''
        : plainAmount(_old.monthlyNeedPaisa!),
  );
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _need.dispose();
    super.dispose();
  }

  Future<void> _save(AppStrings s) async {
    final (int? need, bool ok) = _optionalAmount(_need.text);
    if (!ok || _chosen.isEmpty) {
      setState(
        () => _error = ok
            ? tr(s, 'অন্তত একটি অ্যাকাউন্ট বাছুন', 'Choose at least one account')
            : tr(s, 'সঠিক টাকার পরিমাণ লিখুন', 'Enter a valid amount'),
      );
      return;
    }
    setState(() => _saving = true);
    final String? error = await _saveSettings(
      ref,
      OutlookSettings(
        monthlyIncomePaisa: _old.monthlyIncomePaisa,
        targetMonths: _months,
        monthlyNeedPaisa: need,
        fundAccountIds: _chosen,
      ),
      s,
    );
    if (!mounted) return;
    if (error == null) {
      Navigator.of(context).pop();
    } else {
      setState(() {
        _saving = false;
        _error = error;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final AppStrings s = AppStrings.of(ref.watch(appLocaleProvider));
    final String symbol =
        ref.watch(currentMembershipProvider).value?.family.currencySymbol ??
        r'$';
    final TextStyle heading = TextStyle(
      fontSize: AppText.label,
      fontWeight: FontWeight.w700,
      color: AppColors.textPrimary,
    );
    return SheetShell(
      title: tr(s, 'জরুরি তহবিল', 'Emergency fund'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Text(tr(s, 'কত মাসের খরচ জমাতে চান?', 'Months to cover'), style: heading),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: <Widget>[
              for (final int m in <int>{3, 6, 9, 12, _old.targetMonths})
                ChoiceChip(
                  key: Key('fund_target_$m'),
                  label: Text(
                    tr(
                      s,
                      '${PaisaFormatter.toLocalizedDigits('$m', s.locale)} মাস',
                      '$m months',
                    ),
                  ),
                  selected: _months == m,
                  onSelected: (_) => setState(() => _months = m),
                ),
            ],
          ),
          const SizedBox(height: 16),
          Text(
            tr(
              s,
              'কোন টাকা জরুরি তহবিল হিসেবে ধরব?',
              'Which money counts as the fund?',
            ),
            style: heading,
          ),
          for (final FamilyAccount a in fundCandidates(widget.data.accounts))
            Material(
              type: MaterialType.transparency,
              child: CheckboxListTile(
                key: Key('fund_account_${a.id}'),
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                value: _chosen.contains(a.id),
                onChanged: (bool? v) => setState(
                  () => v == true ? _chosen.add(a.id) : _chosen.remove(a.id),
                ),
                title: Text(a.name),
                subtitle: Text(
                  PaisaFormatter.format(
                    a.balancePaisa,
                    symbol: symbol,
                    locale: s.locale,
                    hideAmount: ref.watch(privacyHideBalancesProvider),
                  ),
                ),
              ),
            ),
          const SizedBox(height: 12),
          TextField(
            key: const Key('fund_need_input'),
            controller: _need,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(
              labelText: tr(
                s,
                'মাসে কত লাগে (ঐচ্ছিক)',
                'Needed per month (optional)',
              ),
              helperText: tr(
                s,
                'খালি রাখলে অ্যাপ নিজে হিসাব করবে',
                'Leave empty and the app works it out',
              ),
            ),
          ),
          if (_error != null) ...<Widget>[
            const SizedBox(height: 12),
            SheetErrorBanner(_error!),
          ],
          const SizedBox(height: 18),
          FilledButton(
            key: const Key('save_fund_settings'),
            onPressed: _saving ? null : () => _save(s),
            child: Text(s.save),
          ),
        ],
      ),
    );
  }
}

/// One line on Home; hidden until the whole estimate is there.
class OutlookHomeCard extends ConsumerWidget {
  const OutlookHomeCard({super.key, required this.hideAmount});

  final bool hideAmount;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final OutlookData? data = ref.watch(outlookProvider).value;
    if (data == null) {
      return const SizedBox.shrink();
    }
    final AppStrings s = AppStrings.of(ref.watch(appLocaleProvider));
    final DateTime now = DateTime.now();
    final bool next = prefersNextMonth(now);
    final MoneyOutlook o = computeOutlook(data, now, nextMonth: next);
    final bool short = o.leftPaisa < 0;
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Material(
        key: const Key('outlook_home_card'),
        color: AppColors.cardWhite,
        borderRadius: BorderRadius.circular(18),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => openAppRoute(
            context,
            '/outlook',
            (_) => const OutlookScreen(),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            child: Row(
              children: <Widget>[
                Icon(
                  Icons.insights_rounded,
                  color: short ? AppColors.expenseRed : AppColors.indigoStart,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        next
                            ? tr(
                                s,
                                'পরের মাস শেষে থাকতে পারে',
                                'Left at next month end',
                              )
                            : tr(
                                s,
                                'মাস শেষে থাকতে পারে',
                                'Left at month end',
                              ),
                        style: TextStyle(
                          fontSize: AppText.label,
                          color: AppColors.textSecondary,
                        ),
                      ),
                      Text(
                        '${short ? '-' : ''}${tr(s, 'প্রায়', 'about')} ${PaisaFormatter.format(o.leftPaisa.abs(), symbol: ref.watch(currentMembershipProvider).value?.family.currencySymbol ?? r'$', locale: s.locale, hideAmount: hideAmount)}',
                        style: TextStyle(
                          fontSize: AppText.title,
                          fontWeight: FontWeight.w700,
                          color: short
                              ? AppColors.expenseRed
                              : AppColors.textPrimary,
                        ),
                      ),
                      if (o.incomePaisa == null)
                        Text(
                          tr(
                            s,
                            'সামনের আয় ধরা হয়নি',
                            'Income to come is not counted',
                          ),
                          style: TextStyle(
                            fontSize: AppText.small,
                            color: AppColors.textSecondary,
                          ),
                        ),
                    ],
                  ),
                ),
                Icon(
                  Icons.chevron_right_rounded,
                  color: AppColors.textSecondary,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
