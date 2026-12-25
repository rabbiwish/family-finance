import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/money/paisa_formatter.dart';
import '../../core/supabase/supabase_client_provider.dart';
import '../../core/theme/app_theme.dart';
import '../dashboard/dashboard_provider.dart';
import '../investments/investment_sheets.dart';
import '../onboarding/onboarding_repository.dart';
import 'dues_models.dart';
import 'dues_repository.dart';
import 'dues_sheets.dart';

Color get _kGetColor => AppColors.incomeGreen;
Color get _kGiveColor => AppColors.expenseRed;
Color get _kHeldColor => AppColors.warningText;

/// ধার-দেনা: everyone we lent to, borrowed from, or keep money for.
class DuesScreen extends ConsumerStatefulWidget {
  const DuesScreen({super.key});

  @override
  ConsumerState<DuesScreen> createState() => _DuesScreenState();
}

class _DuesScreenState extends ConsumerState<DuesScreen> {
  String _query = '';
  bool _showSettled = false;

  Future<void> _addPerson() async {
    final String? id = await showDueContactSheet(context);
    if (id == null || !mounted) {
      return;
    }
    final DuesSummary data = await ref.read(duesProvider.future);
    final DueContact? created = data.contacts
        .where((DueContact c) => c.id == id)
        .firstOrNull;
    if (created != null && mounted) {
      await openDuePerson(context, created.id);
    }
  }

  @override
  Widget build(BuildContext context) {
    final AppLocale locale = ref.watch(appLocaleProvider);
    final AppStrings s = AppStrings.of(locale);
    final bool hide = ref.watch(privacyHideBalancesProvider);
    final String symbol =
        ref.watch(currentMembershipProvider).value?.family.currencySymbol ??
        r'$';
    final AsyncValue<DuesSummary> async = ref.watch(duesProvider);

    String money(int p) => PaisaFormatter.format(
      p,
      symbol: symbol,
      locale: locale,
      hideAmount: hide,
    );

    return Scaffold(
      appBar: AppBar(title: Text(tr(s, 'ধার-দেনা ও আমানত', 'Dues & deposits'))),
      floatingActionButton: FloatingActionButton.extended(
        key: const Key('add_due_person_button'),
        onPressed: _addPerson,
        icon: const Icon(Icons.person_add_alt_1_rounded),
        label: Text(tr(s, 'নতুন মানুষ', 'Add person')),
      ),
      body: Container(
        decoration: AppTheme.canvasBackgroundDecoration,
        child: SafeArea(
          child: RefreshIndicator(
            color: AppColors.indigoStart,
            onRefresh: () async {
              ref.invalidate(duesProvider);
              await ref.read(duesProvider.future);
            },
            child: async.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (Object e, StackTrace _) => ListView(
                children: <Widget>[
                  const SizedBox(height: 60),
                  Center(child: Text(s.genericError)),
                  const SizedBox(height: 12),
                  Center(
                    child: FilledButton(
                      onPressed: () => ref.invalidate(duesProvider),
                      child: Text(s.retry),
                    ),
                  ),
                ],
              ),
              data: (DuesSummary data) {
                final String q = _query.trim().toLowerCase();
                bool match(DueContact c) =>
                    q.isEmpty ||
                    c.name.toLowerCase().contains(q) ||
                    c.phone.contains(q) ||
                    c.relation.toLowerCase().contains(q);
                final List<DueContact> open = data.open.where(match).toList();
                final List<DueContact> settled = data.settled
                    .where(match)
                    .toList();
                final DateTime now = DateTime.now();

                return ListView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
                  children: <Widget>[
                    _TotalsCard(
                      key: const Key('dues_totals_card'),
                      get: money(data.receivablePaisa),
                      give: money(data.payablePaisa),
                      held: money(data.heldPaisa),
                      s: s,
                    ),
                    const SizedBox(height: 14),
                    TextField(
                      key: const Key('dues_search_input'),
                      onChanged: (String v) => setState(() => _query = v),
                      decoration: InputDecoration(
                        prefixIcon: const Icon(Icons.search_rounded),
                        hintText: tr(
                          s,
                          'নাম বা মোবাইল দিয়ে খুঁজুন',
                          'Search name or phone',
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    if (data.contacts.isEmpty)
                      _EmptyState(s: s)
                    else ...<Widget>[
                      if (open.isEmpty)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 24),
                          child: Center(
                            child: Text(
                              tr(
                                s,
                                'কারো সাথে কোনো বাকি হিসাব নেই',
                                'Nothing open with anyone',
                              ),
                              style: TextStyle(
                                color: AppColors.textSecondary,
                              ),
                            ),
                          ),
                        )
                      else
                        _ContactsCard(
                          contacts: open,
                          money: money,
                          s: s,
                          today: now,
                        ),
                      if (settled.isNotEmpty) ...<Widget>[
                        const SizedBox(height: 12),
                        TextButton.icon(
                          key: const Key('dues_toggle_settled'),
                          onPressed: () =>
                              setState(() => _showSettled = !_showSettled),
                          icon: Icon(
                            _showSettled
                                ? Icons.expand_less_rounded
                                : Icons.expand_more_rounded,
                          ),
                          label: Text(
                            '${tr(s, 'হিসাব মিটে গেছে', 'Settled')} (${PaisaFormatter.toLocalizedDigits('${settled.length}', locale)})',
                          ),
                        ),
                        if (_showSettled)
                          _ContactsCard(
                            contacts: settled,
                            money: money,
                            s: s,
                            today: now,
                          ),
                      ],
                    ],
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _TotalsCard extends StatelessWidget {
  const _TotalsCard({
    super.key,
    required this.get,
    required this.give,
    required this.held,
    required this.s,
  });

  final String get;
  final String give;
  final String held;
  final AppStrings s;

  @override
  Widget build(BuildContext context) {
    Widget cell(String label, String value, Color color, Key key) => Expanded(
      child: Column(
        key: key,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            label,
            style: TextStyle(
              fontSize: AppText.small,
              color: AppColors.textSecondary,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 4),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              value,
              style: TextStyle(
                fontSize: AppText.title,
                fontWeight: FontWeight.w800,
                color: color,
              ),
            ),
          ),
        ],
      ),
    );
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: AppTheme.elevatedCardDecoration(radius: 20),
      child: Row(
        children: <Widget>[
          cell(
            tr(s, 'মোট পাবো', 'To get'),
            get,
            _kGetColor,
            const Key('dues_total_get'),
          ),
          cell(
            tr(s, 'মোট দেবো', 'To give'),
            give,
            _kGiveColor,
            const Key('dues_total_give'),
          ),
          cell(
            tr(s, 'আমানত (অন্যের)', 'Held for others'),
            held,
            _kHeldColor,
            const Key('dues_total_held'),
          ),
        ],
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.s});

  final AppStrings s;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(22),
      decoration: AppTheme.elevatedCardDecoration(radius: 20),
      child: Column(
        children: <Widget>[
          Icon(
            Icons.handshake_rounded,
            size: 40,
            color: AppColors.indigoStart,
          ),
          const SizedBox(height: 10),
          Text(
            tr(
              s,
              'কাউকে ধার দিয়েছেন, ধার নিয়েছেন, বা কারো টাকা রেখেছেন?',
              'Lent money, borrowed, or keeping someone\'s money?',
            ),
            textAlign: TextAlign.center,
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 6),
          Text(
            tr(
              s,
              'নিচের "নতুন মানুষ" চেপে শুরু করুন। প্রতিজনের হিসাব আলাদা থাকবে।',
              'Tap "Add person" below. Each person keeps a separate account.',
            ),
            textAlign: TextAlign.center,
            style: TextStyle(color: AppColors.textSecondary),
          ),
        ],
      ),
    );
  }
}

class _ContactsCard extends StatelessWidget {
  const _ContactsCard({
    required this.contacts,
    required this.money,
    required this.s,
    required this.today,
  });

  final List<DueContact> contacts;
  final String Function(int) money;
  final AppStrings s;
  final DateTime today;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      decoration: AppTheme.elevatedCardDecoration(radius: 20),
      child: Column(
        children: <Widget>[
          for (int i = 0; i < contacts.length; i++) ...<Widget>[
            _ContactRow(contact: contacts[i], money: money, s: s, today: today),
            if (i < contacts.length - 1) const Divider(height: 1),
          ],
        ],
      ),
    );
  }
}

class _ContactRow extends StatelessWidget {
  const _ContactRow({
    required this.contact,
    required this.money,
    required this.s,
    required this.today,
  });

  final DueContact contact;
  final String Function(int) money;
  final AppStrings s;
  final DateTime today;

  @override
  Widget build(BuildContext context) {
    final DueContact c = contact;
    final bool overdue = c.isOverdue(today);
    final List<Widget> pills = <Widget>[
      if (c.receivablePaisa > 0)
        DueAmountPill(
          label: tr(s, 'পাবো', 'Get'),
          value: money(c.receivablePaisa),
          color: _kGetColor,
        ),
      if (c.payablePaisa > 0)
        DueAmountPill(
          label: tr(s, 'দেবো', 'Give'),
          value: money(c.payablePaisa),
          color: _kGiveColor,
        ),
      if (c.heldPaisa > 0)
        DueAmountPill(
          label: tr(s, 'আমানত', 'Held'),
          value: money(c.heldPaisa),
          color: _kHeldColor,
        ),
      if (c.isSettled)
        DueAmountPill(
          label: tr(s, 'মিটে গেছে', 'Settled'),
          value: '✓',
          color: AppColors.textSecondary,
        ),
    ];
    return InkWell(
      key: Key('due_contact_${c.id}'),
      onTap: () => openDuePerson(context, c.id),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Row(
          children: <Widget>[
            CircleAvatar(
              radius: 20,
              backgroundColor: AppColors.indigoStart.withValues(alpha: 0.12),
              child: Text(
                c.name.isEmpty ? '?' : c.name.characters.first.toUpperCase(),
                style: TextStyle(
                  fontWeight: FontWeight.w800,
                  color: AppColors.indigoStart,
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    c.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: AppText.title,
                      fontWeight: FontWeight.w700,
                      color: AppColors.textPrimary,
                    ),
                  ),
                  if (c.dueDate != null || c.relation.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(
                        <String>[
                          if (c.relation.isNotEmpty) c.relation,
                          if (c.dueDate != null)
                            '${overdue ? tr(s, 'সময় পেরিয়েছে', 'Overdue') : tr(s, 'ফেরত', 'Due')}: ${formatDueDate(c.dueDate!, s)}',
                        ].join(' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: AppText.small,
                          fontWeight: overdue
                              ? FontWeight.w700
                              : FontWeight.w500,
                          color: overdue
                              ? _kGiveColor
                              : AppColors.textSecondary,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 150),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: <Widget>[
                  for (int i = 0; i < pills.length; i++) ...<Widget>[
                    if (i > 0) const SizedBox(height: 4),
                    pills[i],
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Small coloured "label amount" pill.
class DueAmountPill extends StatelessWidget {
  const DueAmountPill({
    super.key,
    required this.label,
    required this.value,
    required this.color,
  });

  final String label;
  final String value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(999),
      ),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Text.rich(
          TextSpan(
            children: <InlineSpan>[
              TextSpan(
                text: '$label ',
                style: TextStyle(
                  fontSize: AppText.caption,
                  fontWeight: FontWeight.w600,
                  color: color,
                ),
              ),
              TextSpan(
                text: value,
                style: TextStyle(
                  fontSize: AppText.label,
                  fontWeight: FontWeight.w800,
                  color: color,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Opens one person's page.
Future<void> openDuePerson(BuildContext context, String contactId) {
  return Navigator.of(context).push<void>(
    MaterialPageRoute<void>(
      builder: (_) => DuePersonScreen(contactId: contactId),
    ),
  );
}

/// One person: balances, action buttons and full history.
class DuePersonScreen extends ConsumerWidget {
  const DuePersonScreen({super.key, required this.contactId});

  final String contactId;

  static const List<DueAction> _primary = <DueAction>[
    DueAction.lend,
    DueAction.collect,
    DueAction.borrow,
    DueAction.repay,
  ];

  static const List<DueAction> _more = <DueAction>[
    DueAction.holdIn,
    DueAction.holdOut,
    DueAction.depositGive,
    DueAction.depositReceive,
    DueAction.writeOff,
    DueAction.forgiven,
  ];

  bool _enabled(DueAction a, DueContact c) => switch (a) {
    DueAction.collect ||
    DueAction.depositReceive ||
    DueAction.writeOff => c.receivablePaisa > 0,
    DueAction.repay || DueAction.forgiven => c.payablePaisa > 0,
    DueAction.holdOut => c.heldPaisa > 0,
    _ => true,
  };

  String _reminderText(DueContact c, AppStrings s, String Function(int) money) {
    final List<String> lines = <String>[
      tr(s, 'আসসালামু আলাইকুম ${c.name},', 'Hello ${c.name},'),
    ];
    if (c.receivablePaisa > 0) {
      lines.add(
        tr(
          s,
          'আপনার কাছে আমার ${money(c.receivablePaisa)} পাওনা আছে।',
          'You owe me ${money(c.receivablePaisa)}.',
        ),
      );
    }
    if (c.payablePaisa > 0) {
      lines.add(
        tr(
          s,
          'আমার কাছে আপনার ${money(c.payablePaisa)} পাওনা আছে।',
          'I owe you ${money(c.payablePaisa)}.',
        ),
      );
    }
    if (c.heldPaisa > 0) {
      lines.add(
        tr(
          s,
          'আপনার ${money(c.heldPaisa)} আমানত আমার কাছে আছে।',
          'I am keeping ${money(c.heldPaisa)} of yours.',
        ),
      );
    }
    if (c.dueDate != null && c.receivablePaisa > 0) {
      lines.add(
        tr(
          s,
          'ফেরতের তারিখ: ${formatDueDate(c.dueDate!, s)}।',
          'Due date: ${formatDueDate(c.dueDate!, s)}.',
        ),
      );
    }
    lines.add(tr(s, 'ধন্যবাদ।', 'Thank you.'));
    return lines.join('\n');
  }

  Future<void> _record(BuildContext context, DueContact c, DueAction a) async {
    await showDueEntrySheet(context, contact: c, action: a);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AppLocale locale = ref.watch(appLocaleProvider);
    final AppStrings s = AppStrings.of(locale);
    final bool hide = ref.watch(privacyHideBalancesProvider);
    final String symbol =
        ref.watch(currentMembershipProvider).value?.family.currencySymbol ??
        r'$';
    final DueContact? c = ref
        .watch(duesProvider)
        .value
        ?.contacts
        .where((DueContact x) => x.id == contactId)
        .firstOrNull;
    final AsyncValue<List<DueHistoryItem>> history = ref.watch(
      dueHistoryProvider(contactId),
    );

    String money(int p) => PaisaFormatter.format(
      p,
      symbol: symbol,
      locale: locale,
      hideAmount: hide,
    );
    String plainMoney(int p) =>
        PaisaFormatter.format(p, symbol: symbol, locale: locale);

    if (c == null) {
      return Scaffold(
        appBar: AppBar(),
        body: const Center(child: CircularProgressIndicator()),
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: Text(c.name, overflow: TextOverflow.ellipsis),
        actions: <Widget>[
          IconButton(
            key: const Key('share_due_reminder_button'),
            tooltip: tr(s, 'মনে করিয়ে দিন (শেয়ার)', 'Share reminder'),
            onPressed: c.isSettled
                ? null
                : () => SharePlus.instance.share(
                    ShareParams(text: _reminderText(c, s, plainMoney)),
                  ),
            icon: const Icon(Icons.share_rounded),
          ),
          IconButton(
            key: const Key('edit_due_contact_button'),
            tooltip: tr(s, 'সংশোধন', 'Edit'),
            onPressed: () => showDueContactSheet(context, contact: c),
            icon: const Icon(Icons.edit_rounded),
          ),
        ],
      ),
      body: Container(
        decoration: AppTheme.canvasBackgroundDecoration,
        child: SafeArea(
          child: RefreshIndicator(
            color: AppColors.indigoStart,
            onRefresh: () async {
              ref.invalidate(duesProvider);
              ref.invalidate(dueHistoryProvider(contactId));
              await ref.read(dueHistoryProvider(contactId).future);
            },
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
              children: <Widget>[
                _TotalsCard(
                  key: const Key('due_person_totals'),
                  get: money(c.receivablePaisa),
                  give: money(c.payablePaisa),
                  held: money(c.heldPaisa),
                  s: s,
                ),
                if (c.dueDate != null || c.phone.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: <Widget>[
                      if (c.phone.isNotEmpty)
                        Chip(
                          avatar: const Icon(Icons.phone_rounded, size: 16),
                          label: Text(c.phone),
                        ),
                      if (c.dueDate != null)
                        Chip(
                          avatar: Icon(
                            Icons.alarm_rounded,
                            size: 16,
                            color: c.isOverdue(DateTime.now())
                                ? _kGiveColor
                                : null,
                          ),
                          label: Text(
                            '${tr(s, 'ফেরতের তারিখ', 'Due')}: ${formatDueDate(c.dueDate!, s)}',
                          ),
                        ),
                    ],
                  ),
                ],
                const SizedBox(height: 14),
                GridView.count(
                  crossAxisCount: 2,
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  mainAxisSpacing: 8,
                  crossAxisSpacing: 8,
                  childAspectRatio: 3.2,
                  children: <Widget>[
                    for (final DueAction a in _primary)
                      FilledButton.tonalIcon(
                        key: Key('due_action_${a.code}'),
                        onPressed: _enabled(a, c)
                            ? () => _record(context, c, a)
                            : null,
                        icon: Icon(
                          a.isCashIn
                              ? Icons.south_west_rounded
                              : Icons.north_east_rounded,
                          size: 18,
                        ),
                        label: Text(
                          a.label(s),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: <Widget>[
                    for (final DueAction a in _more)
                      ActionChip(
                        key: Key('due_action_${a.code}'),
                        label: Text(a.label(s)),
                        onPressed: _enabled(a, c)
                            ? () => _record(context, c, a)
                            : null,
                      ),
                  ],
                ),
                const SizedBox(height: 18),
                Text(
                  tr(s, 'লেনদেনের ইতিহাস', 'History'),
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 8),
                history.when(
                  loading: () => const Padding(
                    padding: EdgeInsets.all(20),
                    child: Center(child: CircularProgressIndicator()),
                  ),
                  error: (Object e, StackTrace _) => Text(s.genericError),
                  data: (List<DueHistoryItem> items) => items.isEmpty
                      ? Padding(
                          padding: const EdgeInsets.symmetric(vertical: 16),
                          child: Text(
                            tr(s, 'এখনো কোনো লেনদেন নেই', 'No entries yet'),
                            style: TextStyle(
                              color: AppColors.textSecondary,
                            ),
                          ),
                        )
                      : Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 4,
                          ),
                          decoration: AppTheme.elevatedCardDecoration(
                            radius: 20,
                          ),
                          child: Column(
                            children: <Widget>[
                              for (
                                int i = 0;
                                i < items.length;
                                i++
                              ) ...<Widget>[
                                _HistoryRow(
                                  item: items[i],
                                  money: money,
                                  s: s,
                                  onTap: () => showDueEntryActions(
                                    context,
                                    contact: c,
                                    item: items[i],
                                  ),
                                ),
                                if (i < items.length - 1)
                                  const Divider(height: 1),
                              ],
                            ],
                          ),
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

class _HistoryRow extends StatelessWidget {
  const _HistoryRow({
    required this.item,
    required this.money,
    required this.s,
    this.onTap,
  });

  final DueHistoryItem item;
  final String Function(int) money;
  final AppStrings s;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final bool cashIn = item.action.isCashIn;
    final bool noCash = !item.action.needsCashAccount;
    final Color color = noCash
        ? AppColors.textSecondary
        : (cashIn ? _kGetColor : _kGiveColor);
    final String sub = <String>[
      formatDueDate(item.date, s),
      if (item.accountName.isNotEmpty) item.accountName,
      if (item.memberName.isNotEmpty) item.memberName,
    ].join(' · ');
    return InkWell(
      key: Key('due_history_${item.entryId}'),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Row(
          children: <Widget>[
            Icon(
              noCash
                  ? Icons.do_not_disturb_on_outlined
                  : (cashIn
                        ? Icons.south_west_rounded
                        : Icons.north_east_rounded),
              size: 20,
              color: color,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    item.description.isEmpty
                        ? item.action.label(s)
                        : '${item.action.label(s)} — ${item.description}',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      color: AppColors.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    sub,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: AppText.small,
                      color: AppColors.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Text(
              '${noCash ? '' : (cashIn ? '+' : '-')}${money(item.amountPaisa)}',
              style: TextStyle(fontWeight: FontWeight.w800, color: color),
            ),
          ],
        ),
      ),
    );
  }
}

/// Edit or delete one history entry.
Future<void> showDueEntryActions(
  BuildContext context, {
  required DueContact contact,
  required DueHistoryItem item,
}) async {
  final ProviderContainer container = ProviderScope.containerOf(context);
  final AppStrings s = AppStrings.of(container.read(appLocaleProvider));
  final String? choice = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    builder: (BuildContext ctx) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          ListTile(
            key: const Key('due_entry_edit'),
            leading: const Icon(Icons.edit_rounded),
            title: Text(tr(s, 'সংশোধন করুন', 'Edit')),
            subtitle: Text(
              tr(
                s,
                'টাকা, অ্যাকাউন্ট, তারিখ বা নোট বদলান',
                'Change amount, account, date or note',
              ),
            ),
            onTap: () => Navigator.of(ctx).pop('edit'),
          ),
          ListTile(
            key: const Key('due_entry_delete'),
            leading: Icon(
              Icons.delete_outline_rounded,
              color: AppColors.expenseRed,
            ),
            title: Text(
              tr(s, 'মুছে ফেলুন', 'Delete'),
              style: TextStyle(color: AppColors.expenseRed),
            ),
            onTap: () => Navigator.of(ctx).pop('delete'),
          ),
        ],
      ),
    ),
  );
  if (!context.mounted || choice == null) {
    return;
  }
  if (choice == 'edit') {
    await showDueEntrySheet(
      context,
      contact: contact,
      action: item.action,
      editing: item,
    );
    return;
  }
  final bool? ok = await showDialog<bool>(
    context: context,
    builder: (BuildContext ctx) => AlertDialog(
      title: Text(tr(s, 'এন্ট্রি মুছবেন?', 'Delete this entry?')),
      content: Text(
        tr(
          s,
          'হিসাব এমনভাবে ফিরে যাবে যেন এই লেনদেন হয়নি।',
          'Balances go back as if this never happened.',
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(false),
          child: Text(s.cancel),
        ),
        FilledButton(
          key: const Key('confirm_delete_due_entry'),
          style: FilledButton.styleFrom(backgroundColor: AppColors.expenseFill),
          onPressed: () => Navigator.of(ctx).pop(true),
          child: Text(tr(s, 'মুছুন', 'Delete')),
        ),
      ],
    ),
  );
  if (ok != true || !context.mounted) {
    return;
  }
  try {
    await container.read(duesRepositoryProvider).delete(item.entryId);
    invalidateDuesInContainer(container);
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(mapDueError(e, s))));
    }
  }
}
