import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/models/accounting_models.dart';
import '../../core/money/paisa_formatter.dart';
import '../../core/supabase/supabase_client_provider.dart';
import '../../core/theme/app_theme.dart';
import '../investments/investment_sheets.dart';
import '../onboarding/onboarding_repository.dart';
import '../transactions/quick_entry_sheet.dart' show showBlurredModalSheet;
import '../transactions/transactions_repository.dart';
import 'tax_models.dart';
import 'tax_repository.dart';

final Uri _nbrGuide = Uri.parse(
  'https://nbr.gov.bd/uploads/news-scroller/Aykor_Nirdashikha_2026-2027_BG_Press_Modify_Copy.pdf',
);

/// Rough income tax of one member for one income year (July to June).
class TaxScreen extends ConsumerStatefulWidget {
  const TaxScreen({super.key});

  @override
  ConsumerState<TaxScreen> createState() => _TaxScreenState();
}

class _TaxScreenState extends ConsumerState<TaxScreen> {
  int _year = incomeYearOf(DateTime.now());
  String? _memberId;

  @override
  Widget build(BuildContext context) {
    final AppStrings s = AppStrings.of(ref.watch(appLocaleProvider));
    final ActiveFamilyContext? m = ref.watch(currentMembershipProvider).value;
    if (m == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    final List<FamilyMember> members = m.member.isHead
        ? (ref.watch(familyLedgerMetadataProvider).value?.members ??
                  const <FamilyMember>[])
              .where((FamilyMember x) => x.isActive)
              .toList()
        : const <FamilyMember>[];
    final String memberId = _memberId ?? m.member.id;
    final ({String memberId, int year}) key = (memberId: memberId, year: _year);
    final AsyncValue<TaxInputs> async = ref.watch(taxInputsProvider(key));
    final TaxInputs? inputs = async.value;
    final TaxRules? rules = inputs?.rules;
    String n(String v) => PaisaFormatter.toLocalizedDigits(v, s.locale);
    String money(int p) => PaisaFormatter.format(
      p,
      symbol: m.family.currencySymbol,
      locale: s.locale,
    );
    String span(int y) => n('$y-${((y + 1) % 100).toString().padLeft(2, '0')}');
    final int current = incomeYearOf(DateTime.now());

    return Scaffold(
      appBar: AppBar(title: Text(tr(s, 'আয়কর হিসাব', 'Income tax'))),
      body: ListView(
        padding: EdgeInsets.fromLTRB(
          16,
          8,
          16,
          28 + MediaQuery.viewPaddingOf(context).bottom,
        ),
        children: <Widget>[
          if (members.length > 1) ...<Widget>[
            Wrap(
              spacing: 8,
              children: <Widget>[
                for (final FamilyMember x in members)
                  ChoiceChip(
                    key: Key('tax_member_${x.id}'),
                    label: Text(x.displayName),
                    selected: x.id == memberId,
                    onSelected: (_) => setState(() => _memberId = x.id),
                  ),
              ],
            ),
            const SizedBox(height: 4),
          ],
          Row(
            children: <Widget>[
              IconButton(
                key: const Key('tax_previous_year'),
                onPressed: _year > 2025 ? () => setState(() => _year--) : null,
                tooltip: tr(s, 'আগের বছর', 'Previous year'),
                icon: const Icon(Icons.chevron_left_rounded),
              ),
              Expanded(
                child: Column(
                  children: <Widget>[
                    Text(
                      '${tr(s, 'আয়বর্ষ', 'Income year')} ${span(_year)}',
                      key: const Key('tax_year'),
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    Text(
                      tr(
                        s,
                        'জুলাই ${n('$_year')} থেকে জুন ${n('${_year + 1}')} · করবর্ষ ${span(_year + 1)}',
                        'July $_year to June ${_year + 1} · assessment year ${span(_year + 1)}',
                      ),
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: AppText.small,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                key: const Key('tax_next_year'),
                onPressed: _year < current
                    ? () => setState(() => _year++)
                    : null,
                tooltip: tr(s, 'পরের বছর', 'Next year'),
                icon: const Icon(Icons.chevron_right_rounded),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (async.isLoading && inputs == null)
            const Padding(
              padding: EdgeInsets.all(40),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (inputs == null)
            Center(
              child: OutlinedButton(
                onPressed: () => ref.invalidate(taxInputsProvider(key)),
                child: Text(
                  tr(s, 'আনা যায়নি। আবার চেষ্টা', 'Could not load. Try again'),
                ),
              ),
            )
          else if (rules == null)
            Padding(
              padding: const EdgeInsets.all(20),
              child: Text(
                tr(
                  s,
                  'এই বছরের করহার এখনো যোগ করা হয়নি।',
                  'The rates of this year have not been added yet.',
                ),
                textAlign: TextAlign.center,
              ),
            )
          else
            ..._body(inputs, rules, s, money, n, m.family.id, key),
        ],
      ),
    );
  }

  List<Widget> _body(
    TaxInputs inputs,
    TaxRules rules,
    AppStrings s,
    String Function(int) money,
    String Function(String) n,
    String familyId,
    ({String memberId, int year}) key,
  ) {
    final TaxResult r = computeTax(inputs, rules);
    final TextStyle small = TextStyle(
      fontSize: AppText.small,
      color: AppColors.textSecondary,
      height: 1.45,
    );
    Future<void> save(TaxWorksheet w) async {
      await ref
          .read(taxRepositoryProvider)
          .save(familyId, key.memberId, key.year, w);
      ref.invalidate(taxInputsProvider(key));
    }

    return <Widget>[
      _Card(
        children: <Widget>[
          Text(
            tr(s, 'আনুমানিক কর', 'Estimated tax'),
            style: TextStyle(
              fontSize: AppText.label,
              fontWeight: FontWeight.w600,
              color: AppColors.textSecondary,
            ),
          ),
          Text(
            money(r.taxPaisa),
            key: const Key('tax_total'),
            style: TextStyle(
              fontSize: AppText.display,
              fontWeight: FontWeight.w800,
              color: AppColors.indigoStart,
            ),
          ),
          Text(
            r.taxPaisa == 0
                ? tr(
                    s,
                    'করযোগ্য আয় করমুক্ত সীমার মধ্যে আছে',
                    'Taxable income is within the tax-free limit',
                  )
                : r.isMinimum
                ? tr(s, 'এটা ন্যূনতম কর', 'This is the minimum tax')
                : tr(
                    s,
                    'বিনিয়োগ রেয়াত ${money(r.rebatePaisa)} বাদ দিয়ে',
                    'After an investment rebate of ${money(r.rebatePaisa)}',
                  ),
            style: small,
          ),
          if (r.paidPaisa > 0 || r.taxPaisa > 0) ...<Widget>[
            const Divider(height: 20),
            _Row(tr(s, 'আগেই কাটা বা দেওয়া', 'Already paid'), money(r.paidPaisa)),
            _Row(
              r.duePaisa >= 0
                  ? tr(s, 'বাকি থাকতে পারে', 'May still be due')
                  : tr(s, 'বেশি দেওয়া হয়ে থাকতে পারে', 'May be overpaid'),
              money(r.duePaisa.abs()),
              bold: true,
            ),
          ],
          const SizedBox(height: 10),
          FilledButton.icon(
            key: const Key('tax_edit_button'),
            onPressed: () => showBlurredModalSheet<void>(
              context,
              child: _TaxSheet(inputs: inputs, rules: rules, onSave: save),
            ),
            icon: const Icon(Icons.edit_outlined, size: 18),
            label: Text(tr(s, 'তথ্য ঠিক করুন', 'Correct the figures')),
          ),
        ],
      ),
      const SizedBox(height: 14),
      _Card(
        title: tr(s, 'আয়', 'Income'),
        children: <Widget>[
          if (r.lines.isEmpty)
            Text(
              tr(
                s,
                'এই আয়বর্ষে করযোগ্য কোনো আয় লেখা নেই। "তথ্য ঠিক করুন" চেপে সারা বছরের আয় বসান।',
                'No taxable income is recorded for this year. Tap "Correct the figures" to enter the year\'s income.',
              ),
              key: const Key('tax_no_income'),
              style: small,
            ),
          for (final ({TaxHead head, int gross, int allowed}) l
              in r.lines) ...<Widget>[
            _Row(
              l.head.label(s),
              money(l.gross),
              note: inputs.worksheet.amounts.containsKey(l.head)
                  ? tr(s, 'আপনার বসানো অঙ্ক', 'Entered by you')
                  : null,
            ),
            if (l.allowed > 0)
              _Row(
                switch (l.head) {
                  TaxHead.salary => tr(
                    s,
                    'করমুক্ত অংশ (এক-তৃতীয়াংশ বা ${money(rules.salaryExemptCap * 100)}, যেটা কম)',
                    'Tax-free part (a third or ${money(rules.salaryExemptCap * 100)}, whichever is less)',
                  ),
                  TaxHead.agriculture => tr(s, 'করমুক্ত অংশ', 'Tax-free part'),
                  _ => tr(s, 'মেরামত ও রক্ষণাবেক্ষণ বাবদ ছাড়', 'Repair allowance'),
                },
                '-${money(l.allowed)}',
                soft: true,
              ),
          ],
          if (r.lines.isNotEmpty) ...<Widget>[
            const Divider(height: 16),
            _Row(
              tr(s, 'করযোগ্য মোট আয়', 'Total taxable income'),
              money(r.taxablePaisa),
              bold: true,
            ),
          ],
          if (r.exemptPaisa > 0)
            _Row(
              tr(s, 'ধরা হয়নি: করমুক্ত বা আয় নয়', 'Not counted: exempt or not income'),
              money(r.exemptPaisa),
              soft: true,
            ),
          if (r.specialPaisa > 0)
            _Row(
              tr(
                s,
                'ধরা হয়নি: সম্পদ বিক্রির লাভ, এর হার আলাদা',
                'Not counted: gains on selling assets have their own rates',
              ),
              money(r.specialPaisa),
              soft: true,
            ),
        ],
      ),
      if (inputs.income.isNotEmpty) ...<Widget>[
        const SizedBox(height: 14),
        _Card(
          title: tr(s, 'কোন আয় কোথায় ধরা হয়েছে', 'Where each income is counted'),
          children: <Widget>[
            Text(
              tr(s, 'ভুল হলে চেপে বদলান।', 'Tap one to change it.'),
              style: small,
            ),
            for (final TaxIncome i in inputs.income)
              Material(
                type: MaterialType.transparency,
                child: ListTile(
                  key: Key('tax_income_${i.accountId}'),
                  contentPadding: EdgeInsets.zero,
                  title: Text(i.name),
                  subtitle: Text(inputs.headOf(i).label(s)),
                  trailing: Text(
                    money(i.paisa),
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  onTap: () async {
                    final TaxHead? h = await showBlurredModalSheet<TaxHead>(
                      context,
                      child: _HeadSheet(selected: inputs.headOf(i), s: s),
                    );
                    if (h == null) return;
                    try {
                      await save(inputs.worksheet.withHead(i.accountId, h));
                    } catch (_) {
                      if (mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text(_saveError(s))),
                        );
                      }
                    }
                  },
                ),
              ),
          ],
        ),
      ],
      if (r.taxablePaisa > 0) ...<Widget>[
        const SizedBox(height: 14),
        _Card(
          title: tr(s, 'কর কীভাবে হলো', 'How the tax adds up'),
          children: <Widget>[
            for (final ({int paisa, int percent, int tax}) b in r.bands)
              _Row(
                b.percent == 0
                    ? tr(
                        s,
                        '${money(b.paisa)} করমুক্ত',
                        '${money(b.paisa)} tax-free',
                      )
                    : '${money(b.paisa)} × ${n('${b.percent}')}%',
                money(b.tax),
              ),
            if (r.rebatePaisa > 0)
              _Row(
                tr(s, 'বিনিয়োগ রেয়াত', 'Investment rebate'),
                '-${money(r.rebatePaisa)}',
                note: tr(
                  s,
                  'রেয়াতযোগ্য বিনিয়োগ ${money(r.eligiblePaisa)}',
                  'Eligible investment ${money(r.eligiblePaisa)}',
                ),
              ),
            const Divider(height: 16),
            _Row(
              r.isMinimum
                  ? tr(s, 'ন্যূনতম কর', 'Minimum tax')
                  : tr(s, 'কর', 'Tax'),
              money(r.taxPaisa),
              bold: true,
            ),
          ],
        ),
      ],
      const SizedBox(height: 14),
      Text(
        tr(
          s,
          'এটা আনুমানিক হিসাব, কর পরামর্শ নয়। সারচার্জ, টার্নওভার কর আর সম্পদ বিক্রির লাভের কর ধরা হয়নি। বেতন থেকে আগেই কর বা প্রভিডেন্ট ফান্ড কাটা হলে কাটার আগের মোট বেতন বসাবেন। আইটি বা ফ্রিল্যান্সিং আয় করমুক্ত হতে সব লেনদেন ব্যাংকে হওয়ার শর্ত আছে। রিটার্ন দেওয়ার আগে NBR-এর নিয়ম বা কর আইনজীবীর সাথে মিলিয়ে নিন।',
          'This is an estimate, not tax advice. Surcharge, turnover tax and tax on selling assets are not included. If tax or provident fund is taken from your salary, enter the salary before those cuts. IT and freelancing income is exempt only if all of it goes through a bank. Check with NBR\'s rules or a tax lawyer before filing.',
        ),
        key: const Key('tax_disclaimer'),
        style: small,
      ),
      Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          onPressed: () =>
              launchUrl(_nbrGuide, mode: LaunchMode.externalApplication),
          icon: const Icon(Icons.open_in_new_rounded, size: 16),
          label: Text(
            tr(
              s,
              'উৎস: NBR আয়কর নির্দেশিকা ২০২৬-২৭',
              'Source: NBR income tax guide 2026-27',
            ),
          ),
        ),
      ),
    ];
  }
}

String _saveError(AppStrings s) => tr(
  s,
  'সেভ হয়নি। ইন্টারনেট দেখে আবার চেষ্টা করুন।',
  'Not saved. Check the internet and try again.',
);

class _Card extends StatelessWidget {
  const _Card({this.title, required this.children});

  final String? title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(16),
    decoration: AppTheme.elevatedCardDecoration(radius: 22),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        if (title != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Text(
              title!,
              style: TextStyle(
                fontSize: AppText.title,
                fontWeight: FontWeight.w700,
                color: AppColors.textPrimary,
              ),
            ),
          ),
        ...children,
      ],
    ),
  );
}

class _Row extends StatelessWidget {
  const _Row(
    this.label,
    this.value, {
    this.note,
    this.bold = false,
    this.soft = false,
  });

  final String label;
  final String value;
  final String? note;
  final bool bold;
  final bool soft;

  @override
  Widget build(BuildContext context) {
    final TextStyle style = TextStyle(
      fontSize: soft ? AppText.label : AppText.body,
      fontWeight: bold ? FontWeight.w700 : FontWeight.w500,
      color: soft ? AppColors.textSecondary : AppColors.textPrimary,
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(label, style: style),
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
          Text(value, style: style),
        ],
      ),
    );
  }
}

class _HeadSheet extends StatelessWidget {
  const _HeadSheet({required this.selected, required this.s});

  final TaxHead selected;
  final AppStrings s;

  @override
  Widget build(BuildContext context) => SheetShell(
    title: tr(s, 'এটা কোন ধরনের আয়?', 'What kind of income is it?'),
    child: Material(
      type: MaterialType.transparency,
      child: Column(
        children: <Widget>[
          for (final TaxHead h in TaxHead.values)
            ListTile(
              key: Key('tax_head_${h.name}'),
              contentPadding: EdgeInsets.zero,
              title: Text(h.label(s)),
              trailing: h == selected
                  ? Icon(Icons.check_rounded, color: AppColors.indigoStart)
                  : null,
              onTap: () => Navigator.of(context).pop(h),
            ),
        ],
      ),
    ),
  );
}

class _TaxSheet extends ConsumerStatefulWidget {
  const _TaxSheet({
    required this.inputs,
    required this.rules,
    required this.onSave,
  });

  final TaxInputs inputs;
  final TaxRules rules;
  final Future<void> Function(TaxWorksheet) onSave;

  @override
  ConsumerState<_TaxSheet> createState() => _TaxSheetState();
}

class _TaxSheetState extends ConsumerState<_TaxSheet> {
  late final TaxWorksheet _old = widget.inputs.worksheet;
  late TaxPayerType _type = _old.payerType;
  late int _children = _old.disabledChildren;
  late bool _isNew = _old.isNewPayer;

  static TextEditingController _controller(int? paisa) =>
      TextEditingController(text: paisa == null ? '' : plainAmount(paisa));

  late final Map<TaxHead, TextEditingController> _amounts =
      <TaxHead, TextEditingController>{
        for (final TaxHead h in TaxHead.typed) h: _controller(_old.amounts[h]),
      };
  late final TextEditingController _dps = _controller(_old.dpsPaisa);
  late final TextEditingController _securities = _controller(
    _old.securitiesPaisa,
  );
  late final TextEditingController _otherInvestment = _controller(
    _old.otherInvestmentPaisa == 0 ? null : _old.otherInvestmentPaisa,
  );
  late final TextEditingController _paid = _controller(_old.taxPaidPaisa);
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    for (final TextEditingController c in <TextEditingController>[
      ..._amounts.values,
      _dps,
      _securities,
      _otherInvestment,
      _paid,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save(AppStrings s) async {
    bool wrong = false;
    int? read(TextEditingController c) {
      if (c.text.trim().isEmpty) return null;
      final int? p = PaisaFormatter.parseToPaisa(c.text);
      if (p == null || p < 0) wrong = true;
      return p;
    }

    final TaxWorksheet w = TaxWorksheet(
      payerType: _type,
      disabledChildren: _children,
      isNewPayer: _isNew,
      heads: _old.heads,
      amounts: <TaxHead, int>{
        for (final MapEntry<TaxHead, TextEditingController> e
            in _amounts.entries)
          if (read(e.value) case final int p) e.key: p,
      },
      dpsPaisa: read(_dps),
      securitiesPaisa: read(_securities),
      otherInvestmentPaisa: read(_otherInvestment) ?? 0,
      taxPaidPaisa: read(_paid),
    );
    if (wrong) {
      setState(
        () => _error = tr(s, 'সঠিক টাকার পরিমাণ লিখুন', 'Enter valid amounts'),
      );
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.onSave(w);
      if (mounted) Navigator.of(context).pop();
    } catch (_) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = _saveError(s);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final AppStrings s = AppStrings.of(ref.watch(appLocaleProvider));
    final String symbol =
        ref.watch(currentMembershipProvider).value?.family.currencySymbol ??
        r'$';
    String money(int taka) =>
        PaisaFormatter.format(taka * 100, symbol: symbol, locale: s.locale);
    String ledger(int paisa) =>
        '${tr(s, 'অ্যাপে আছে', 'In the app')}: ${PaisaFormatter.format(paisa, symbol: symbol, locale: s.locale)}';
    Widget heading(String t) => Padding(
      padding: const EdgeInsets.only(top: 14, bottom: 6),
      child: Text(t, style: const TextStyle(fontWeight: FontWeight.w700)),
    );
    Widget field(
      String key,
      TextEditingController c,
      String label, [
      String? helper,
    ]) => Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: TextField(
        key: Key(key),
        controller: c,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        decoration: InputDecoration(
          labelText: label,
          helperText: helper,
          helperMaxLines: 3,
        ),
      ),
    );

    return SheetShell(
      title: tr(s, 'তথ্য ঠিক করুন', 'Correct the figures'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Text(
            tr(
              s,
              'ঘর খালি রাখলে অ্যাপের লেনদেন থেকে হিসাব হবে। সব আয় অ্যাপে লেখা না থাকলে সারা বছরের অঙ্ক বসান।',
              'Leave a box empty to use the app\'s entries. If not all income is in the app, enter the amount for the whole year.',
            ),
            style: TextStyle(
              fontSize: AppText.label,
              color: AppColors.textSecondary,
            ),
          ),
          heading(tr(s, 'করদাতা', 'Taxpayer')),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: <Widget>[
              for (final TaxPayerType t in TaxPayerType.values)
                ChoiceChip(
                  key: Key('tax_type_${t.code}'),
                  label: Text(
                    '${t.label(s)} · ${money(widget.rules.limitFor(t))}',
                  ),
                  selected: _type == t,
                  onSelected: (_) => setState(() => _type = t),
                ),
            ],
          ),
          Material(
            type: MaterialType.transparency,
            child: SwitchListTile(
              key: const Key('tax_new_payer'),
              contentPadding: EdgeInsets.zero,
              title: Text(
                tr(s, 'প্রথমবার রিটার্ন দিচ্ছি', 'Filing for the first time'),
              ),
              value: _isNew,
              onChanged: (bool v) => setState(() => _isNew = v),
            ),
          ),
          Row(
            children: <Widget>[
              Expanded(
                child: Text(tr(s, 'প্রতিবন্ধী সন্তান বা পোষ্য', 'Disabled children or dependants')),
              ),
              IconButton(
                onPressed: _children > 0
                    ? () => setState(() => _children--)
                    : null,
                tooltip: tr(s, 'কমান', 'Fewer'),
                icon: const Icon(Icons.remove_circle_outline_rounded),
              ),
              Text(PaisaFormatter.toLocalizedDigits('$_children', s.locale)),
              IconButton(
                key: const Key('tax_child_add'),
                onPressed: _children < 9
                    ? () => setState(() => _children++)
                    : null,
                tooltip: tr(s, 'বাড়ান', 'More'),
                icon: const Icon(Icons.add_circle_outline_rounded),
              ),
            ],
          ),
          heading(tr(s, 'সারা বছরের আয়', 'Income of the whole year')),
          for (final TaxHead h in TaxHead.typed)
            field(
              'tax_amount_${h.name}',
              _amounts[h]!,
              h.label(s),
              ledger(widget.inputs.ledgerPaisa(h)),
            ),
          heading(tr(s, 'রেয়াতযোগ্য বিনিয়োগ', 'Investments with a rebate')),
          field(
            'tax_dps',
            _dps,
            'DPS',
            '${ledger(widget.inputs.dpsPaisa)}. ${tr(s, 'সর্বোচ্চ ${money(widget.rules.dpsCap)} ধরা হয়', 'Counted up to ${money(widget.rules.dpsCap)}')}',
          ),
          field(
            'tax_securities',
            _securities,
            tr(s, 'নতুন সঞ্চয়পত্র বা সরকারি বন্ড', 'New savings certificates or bonds'),
            '${ledger(widget.inputs.securitiesPaisa)}. ${tr(s, 'সর্বোচ্চ ${money(widget.rules.securitiesCap)} ধরা হয়', 'Counted up to ${money(widget.rules.securitiesCap)}')}',
          ),
          field(
            'tax_other_investment',
            _otherInvestment,
            tr(s, 'অন্যান্য', 'Other'),
            tr(
              s,
              'জীবন বীমার প্রিমিয়াম, স্বীকৃত প্রভিডেন্ট ফান্ড, তালিকাভুক্ত শেয়ার, অনুমোদিত দান',
              'Life insurance premium, recognised provident fund, listed shares, approved donations',
            ),
          ),
          heading(tr(s, 'আগেই দেওয়া কর', 'Tax already paid')),
          field(
            'tax_paid',
            _paid,
            tr(s, 'উৎসে কাটা ও অগ্রিম কর', 'Tax cut at source and advance tax'),
            ledger(widget.inputs.tdsPaisa),
          ),
          if (_error != null) SheetErrorBanner(_error!),
          const SizedBox(height: 10),
          FilledButton(
            key: const Key('tax_save_button'),
            onPressed: _saving ? null : () => _save(s),
            child: Text(s.save),
          ),
        ],
      ),
    );
  }
}
