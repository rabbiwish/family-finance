import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/l10n/app_strings.dart';
import '../../../core/models/accounting_models.dart';
import '../../../core/money/paisa_formatter.dart';
import '../../../core/theme/app_theme.dart';
import '../../admin_control/app_control_models.dart';
import '../../admin_control/app_control_repository.dart';
import '../../credit_cards/credit_card_emi_models.dart';
import '../../credit_cards/credit_card_emi_repository.dart';
import '../../credit_cards/credit_card_models.dart';
import '../../credit_cards/credit_card_repository.dart';
import '../../credit_cards/credit_cards_screen.dart';
import '../../investments/investment_detail_screen.dart';
import '../../investments/investment_models.dart';
import '../../investments/investment_repository.dart';
import '../../investments/investments_screen.dart';
import '../../dues/dues_models.dart';
import '../../dues/dues_repository.dart';
import '../../dues/dues_screen.dart';
import '../../loans/loan_models.dart';
import '../../loans/loan_repository.dart';
import '../../loans/loans_screen.dart';
import '../../planning/planning_hub_screen.dart';
import '../../planning/planning_models.dart';
import '../../planning/planning_repository.dart';
import '../../receipts/receipt_models.dart';
import '../../receipts/receipt_repository.dart';
import '../../receipts/receipt_vault_screen.dart';
import '../../reconciliation/daily_cash_reconciliation_screen.dart';
import '../../recurring/recurring_bill_models.dart';
import '../../recurring/recurring_bill_repository.dart';
import '../../recurring/recurring_bills_screen.dart';
import '../../assistant/ai_assistant_screen.dart';
import '../../goals/dream_goals_screen.dart';
import '../../outlook/outlook_screen.dart';
import '../../reports/reports_screen.dart';
import '../../tax/tax_screen.dart';
import '../../wealth/wealth_vault_screen.dart';
import '../home_shortcuts.dart';
import '../../zakat/zakat_calculator_screen.dart';

/// Pushes [path] with go_router when available, otherwise [fallback] with a
/// plain [Navigator] (widget tests mount screens without a router).
void openAppRoute(BuildContext context, String path, WidgetBuilder fallback) {
  if (GoRouter.maybeOf(context) != null) {
    context.push(path);
  } else {
    Navigator.of(context)
        .push<void>(MaterialPageRoute<void>(builder: fallback));
  }
}

/// Home feature grid (design option B): every feature one tap away.
class HomeFeatureGrid extends ConsumerWidget {
  const HomeFeatureGrid({super.key, required this.strings});

  final AppStrings strings;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bool bn = strings.isBengali;
    final AppRemoteConfig config =
        ref.watch(appControlStateProvider).value?.config ??
        AppRemoteConfig.defaults();

    final List<_Feature> allFeatures = <_Feature>[
      _Feature(
        flagKey: 'planning',
        key: 'quick_action_budgets',
        icon: Icons.pie_chart_rounded,
        bg: AppColors.tealSoft,
        fg: AppColors.indigoStart,
        label: bn ? 'মাসিক বাজেট' : 'Budgets',
        onTap: () => openAppRoute(
          context,
          '/planning?tab=0',
          (_) => const PlanningHubScreen(initialTab: 0),
        ),
      ),
      _Feature(
        flagKey: 'planning',
        key: 'quick_action_shopping',
        icon: Icons.shopping_basket_rounded,
        bg: AppColors.tealSoft,
        fg: AppColors.indigoStart,
        label: bn ? 'বাজারের লিস্ট' : 'Shopping',
        onTap: () => openAppRoute(
          context,
          '/planning?tab=2',
          (_) => const PlanningHubScreen(initialTab: 2),
        ),
      ),
      _Feature(
        flagKey: 'planning',
        key: 'quick_action_projects',
        icon: Icons.flag_rounded,
        bg: AppColors.tealSoft,
        fg: AppColors.indigoStart,
        label: bn ? 'প্রোজেক্ট' : 'Projects',
        onTap: () => openAppRoute(
          context,
          '/planning?tab=1',
          (_) => const PlanningHubScreen(initialTab: 1),
        ),
      ),
      _Feature(
        flagKey: 'reconciliation',
        key: 'quick_action_reconcile',
        icon: Icons.fact_check_rounded,
        bg: AppColors.tealSoft,
        fg: AppColors.indigoStart,
        label: strings.reconcileQuickAction,
        onTap: () => openAppRoute(
          context,
          '/reconcile-cash',
          (_) => const DailyCashReconciliationScreen(),
        ),
      ),
      _Feature(
        flagKey: 'investments',
        key: 'quick_action_investments',
        icon: Icons.trending_up_rounded,
        bg: AppColors.tealSoft,
        fg: AppColors.indigoStart,
        label: bn ? 'বিনিয়োগ' : 'Invest',
        onTap: () => openAppRoute(
          context,
          '/investments',
          (_) => const InvestmentsScreen(),
        ),
      ),
      _Feature(
        flagKey: 'credit_cards',
        key: 'quick_action_credit_cards',
        icon: Icons.credit_card_rounded,
        bg: AppColors.tealSoft,
        fg: AppColors.indigoStart,
        label: bn ? 'ক্রেডিট কার্ড' : 'Credit cards',
        onTap: () => openAppRoute(
          context,
          '/credit-cards',
          (_) => const CreditCardsScreen(),
        ),
      ),
      _Feature(
        flagKey: 'loans',
        key: 'quick_action_loans',
        icon: Icons.request_quote_rounded,
        bg: AppColors.tealSoft,
        fg: AppColors.indigoStart,
        label: bn ? 'লোন' : 'Loans',
        onTap: () =>
            openAppRoute(context, '/loans', (_) => const LoansScreen()),
      ),
      _Feature(
        flagKey: 'reports_pdf',
        key: 'quick_action_reports',
        icon: Icons.bar_chart_rounded,
        bg: AppColors.tealSoft,
        fg: AppColors.indigoStart,
        label: bn ? 'রিপোর্ট' : 'Reports',
        onTap: () =>
            openAppRoute(context, '/reports', (_) => const ReportsPage()),
      ),
      _Feature(
        flagKey: 'personal_dues',
        key: 'quick_action_dues',
        icon: Icons.handshake_rounded,
        bg: AppColors.tealSoft,
        fg: AppColors.indigoStart,
        label: bn ? 'ধার-দেনা' : 'Dues',
        onTap: () => openAppRoute(context, '/dues', (_) => const DuesScreen()),
      ),
      _Feature(
        flagKey: 'planning',
        key: 'quick_action_recurring_bills',
        icon: Icons.event_repeat_rounded,
        bg: AppColors.tealSoft,
        fg: AppColors.indigoStart,
        label: bn ? 'রেকারিং বিল' : 'Bills',
        onTap: () => openAppRoute(
          context,
          '/recurring-bills',
          (_) => const RecurringBillsScreen(),
        ),
      ),
      _Feature(
        flagKey: 'planning',
        key: 'quick_action_receipts',
        icon: Icons.verified_user_rounded,
        bg: AppColors.tealSoft,
        fg: AppColors.indigoStart,
        label: bn ? 'রিসিট ভল্ট' : 'Receipts',
        onTap: () => openAppRoute(
          context,
          '/receipts',
          (_) => const ReceiptVaultScreen(),
        ),
      ),
      _Feature(
        flagKey: 'planning',
        key: 'quick_action_zakat',
        icon: Icons.mosque_rounded,
        bg: AppColors.tealSoft,
        fg: AppColors.indigoStart,
        label: bn ? 'যাকাত' : 'Zakat',
        onTap: () => openAppRoute(
          context,
          '/zakat',
          (_) => const ZakatCalculatorScreen(),
        ),
      ),
      _Feature(
        flagKey: 'planning',
        key: 'quick_action_wealth',
        icon: Icons.diamond_rounded,
        bg: AppColors.tealSoft,
        fg: AppColors.indigoStart,
        label: bn ? 'স্বর্ণ ও জমি' : 'Gold & Land',
        onTap: () =>
            openAppRoute(context, '/wealth', (_) => const WealthVaultScreen()),
      ),
      _Feature(
        flagKey: 'planning',
        key: 'quick_action_outlook',
        icon: Icons.insights_rounded,
        bg: AppColors.tealSoft,
        fg: AppColors.indigoStart,
        label: bn ? 'সামনের হিসাব' : 'Look ahead',
        onTap: () =>
            openAppRoute(context, '/outlook', (_) => const OutlookScreen()),
      ),
      _Feature(
        flagKey: 'planning',
        key: 'quick_action_tax',
        icon: Icons.request_quote_rounded,
        bg: AppColors.tealSoft,
        fg: AppColors.indigoStart,
        label: bn ? 'আয়কর' : 'Tax',
        onTap: () => openAppRoute(context, '/tax', (_) => const TaxScreen()),
      ),
      _Feature(
        flagKey: 'planning',
        key: 'quick_action_goals',
        icon: Icons.auto_awesome_rounded,
        bg: AppColors.tealSoft,
        fg: AppColors.indigoStart,
        label: bn ? 'ড্রিম গোলস' : 'Goals',
        onTap: () =>
            openAppRoute(context, '/goals', (_) => const DreamGoalsScreen()),
      ),
      _Feature(
        flagKey: 'planning',
        key: 'quick_action_ai_assistant',
        icon: Icons.smart_toy_rounded,
        bg: AppColors.tealSoft,
        fg: AppColors.indigoStart,
        label: bn ? 'AI অ্যাসিস্ট্যান্ট' : 'AI Chat',
        onTap: () => openAppRoute(
          context,
          '/assistant',
          (_) => const AiAssistantScreen(),
        ),
      ),
    ];

    final List<_Feature> features = orderedByKeys(
      allFeatures
          .where((_Feature f) => config.isFeatureEnabled(f.flagKey))
          .toList(growable: false),
      ref.watch(homeShortcutOrderProvider),
      (_Feature f) => f.key,
    );
    if (features.isEmpty) {
      return const SizedBox.shrink();
    }

    final List<_Feature> onHome = features.length <= 8
        ? features
        : <_Feature>[
            ...features.take(7),
            _Feature(
              flagKey: '',
              key: 'quick_action_all',
              icon: Icons.apps_rounded,
              bg: AppColors.surfaceMuted,
              fg: AppColors.textPrimary,
              label: bn ? 'সব' : 'All',
              onTap: () => _openAll(context, features, bn),
            ),
          ];

    return Container(
      padding: const EdgeInsets.fromLTRB(6, 14, 6, 10),
      decoration: BoxDecoration(
        color: AppColors.cardWhite,
        borderRadius: BorderRadius.circular(22),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: AppColors.shadowTint.withValues(alpha: 0.10),
            blurRadius: 20,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: _featureRows(onHome),
    );
  }

  void _openAll(BuildContext context, List<_Feature> features, bool bn) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: AppColors.cardWhite,
      builder: (_) => _AllShortcutsSheet(features: features, bn: bn),
    );
  }
}

Widget _featureRows(List<_Feature> items) => Column(
  mainAxisSize: MainAxisSize.min,
  children: <Widget>[
    for (int start = 0; start < items.length; start += 4) ...<Widget>[
      if (start > 0) const SizedBox(height: 8),
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          for (int i = start; i < start + 4; i++)
            Expanded(
              child: i < items.length
                  ? _FeatureTile(items[i])
                  : const SizedBox.shrink(),
            ),
        ],
      ),
    ],
  ],
);

/// Every shortcut, and the place to choose which seven sit on Home.
class _AllShortcutsSheet extends ConsumerStatefulWidget {
  const _AllShortcutsSheet({required this.features, required this.bn});

  final List<_Feature> features;
  final bool bn;

  @override
  ConsumerState<_AllShortcutsSheet> createState() => _AllShortcutsSheetState();
}

class _AllShortcutsSheetState extends ConsumerState<_AllShortcutsSheet> {
  late final List<_Feature> _items = List<_Feature>.of(widget.features);
  bool _arranging = false;

  @override
  Widget build(BuildContext context) {
    final bool bn = widget.bn;
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.75,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 8, 4),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      bn ? 'সব ফিচার' : 'All features',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                  TextButton(
                    key: const Key('shortcuts_arrange'),
                    onPressed: () => setState(() => _arranging = !_arranging),
                    child: Text(
                      _arranging
                          ? (bn ? 'শেষ' : 'Done')
                          : (bn ? 'সাজান' : 'Arrange'),
                    ),
                  ),
                ],
              ),
            ),
            if (_arranging)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
                child: Text(
                  bn
                      ? 'টেনে ওপর-নিচ করুন। প্রথম ৭টা হোমে থাকবে।'
                      : 'Drag to reorder. The first 7 stay on Home.',
                  style: Theme.of(context).textTheme.labelSmall,
                ),
              ),
            Flexible(
              child: _arranging
                  ? ReorderableListView.builder(
                      shrinkWrap: true,
                      itemCount: _items.length,
                      onReorderItem: (int from, int to) {
                        setState(
                          () => _items.insert(to, _items.removeAt(from)),
                        );
                        ref.read(homeShortcutOrderProvider.notifier).save(
                          <String>[for (final _Feature f in _items) f.key],
                        );
                      },
                      itemBuilder: (BuildContext context, int i) => ListTile(
                        key: ValueKey<String>(_items[i].key),
                        leading: Icon(_items[i].icon, color: _items[i].fg),
                        title: Text(_items[i].label),
                        subtitle: i < 7
                            ? Text(bn ? 'হোমে আছে' : 'On Home')
                            : null,
                        trailing: const Icon(Icons.drag_handle_rounded),
                      ),
                    )
                  : SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(6, 4, 6, 12),
                      child: _featureRows(<_Feature>[
                        for (final _Feature f in _items)
                          _Feature(
                            flagKey: f.flagKey,
                            key: 'sheet_${f.key}',
                            icon: f.icon,
                            bg: f.bg,
                            fg: f.fg,
                            label: f.label,
                            onTap: () {
                              Navigator.of(context).pop();
                              f.onTap();
                            },
                          ),
                      ]),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Feature {
  const _Feature({
    required this.flagKey,
    required this.key,
    required this.icon,
    required this.bg,
    required this.fg,
    required this.label,
    required this.onTap,
  });

  final String flagKey;
  final String key;
  final IconData icon;
  final Color bg;
  final Color fg;
  final String label;
  final VoidCallback onTap;
}

class _FeatureTile extends StatelessWidget {
  const _FeatureTile(this.feature);

  final _Feature feature;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      key: Key(feature.key),
      borderRadius: BorderRadius.circular(14),
      onTap: feature.onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Container(
              width: 46,
              height: 46,
              decoration: BoxDecoration(
                color: feature.bg,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Icon(feature.icon, color: feature.fg, size: 22),
            ),
            const SizedBox(height: 6),
            Text(
              feature.label,
              maxLines: 2,
              textAlign: TextAlign.center,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: AppText.small,
                fontWeight: FontWeight.w600,
                height: 1.2,
                color: AppColors.textPrimary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// "What needs doing" card: card bills due within a week (or overdue) and
/// DPS accounts with no deposit yet this month. Hidden when nothing is due or
/// while the data is unavailable.
class HomeTodoCard extends ConsumerStatefulWidget {
  const HomeTodoCard({
    super.key,
    required this.accounts,
    required this.strings,
    required this.locale,
    required this.currencySymbol,
    required this.hideAmount,
  });

  final List<FamilyAccount> accounts;
  final AppStrings strings;
  final AppLocale locale;
  final String currencySymbol;
  final bool hideAmount;

  @override
  ConsumerState<HomeTodoCard> createState() => _HomeTodoCardState();
}

class _HomeTodoCardState extends ConsumerState<HomeTodoCard> {
  static const int _shown = 4;
  bool _all = false;

  @override
  Widget build(BuildContext context) {
    final HomeTodoCard(
      :accounts,
      :currencySymbol,
      :locale,
      :hideAmount,
      :strings,
    ) = widget;
    final bool bn = strings.isBengali;
    final CreditCardsData? cards = ref.watch(creditCardsProvider).value;
    final List<CreditCardEmi> allEmis =
        ref.watch(creditCardEmisProvider).value ?? const <CreditCardEmi>[];
    final InvestmentsData? investments = ref.watch(investmentsProvider).value;
    final LoansData? loans = ref.watch(loansProvider).value;
    final DuesSummary? dues = ref.watch(duesProvider).value;
    final DateTime nowForBudget = DateTime.now();
    final MonthlyBudgetsOverview? budgets = ref
        .watch(
          monthlyBudgetsProvider(
            '${nowForBudget.year.toString().padLeft(4, '0')}-${nowForBudget.month.toString().padLeft(2, '0')}',
          ),
        )
        .value;
    final List<RecurringBill> recurringBills =
        ref.watch(recurringBillsProvider).value ?? const <RecurringBill>[];
    final List<EntryReceipt> receipts =
        ref.watch(familyReceiptsProvider).value ?? const <EntryReceipt>[];
    final DateTime now = DateTime.now();
    final DateTime today = DateTime(now.year, now.month, now.day);
    final Map<String, FamilyAccount> byId = <String, FamilyAccount>{
      for (final FamilyAccount a in accounts) a.id: a,
    };
    String money(int paisa) => PaisaFormatter.format(
      paisa,
      symbol: currencySymbol,
      locale: locale,
      hideAmount: hideAmount,
    );
    String digits(int n) =>
        PaisaFormatter.toLocalizedDigits(n.toString(), locale);

    final List<_TodoItem> items = <_TodoItem>[];
    if (cards != null && allEmis.isNotEmpty) {
      for (final CreditCard c in cards.cards) {
        final List<CreditCardEmi> cardEmis = allEmis
            .where((CreditCardEmi e) => e.creditCardId == c.id && e.isActive)
            .toList();
        if (cardEmis.isEmpty) continue;
        final DateTime stmt = clampedDay(
          today.year,
          today.month,
          c.statementDay,
        );
        final int diff = stmt.difference(today).inDays.abs();
        if (diff <= 3) {
          final String cardTitle = byId[c.accountId]?.name ?? c.bankName;
          items.add(
            _TodoItem(
              icon: Icons.credit_score_rounded,
              urgent: diff == 0,
              title: bn
                  ? '$cardTitle — ${digits(cardEmis.length)}টি EMI কিস্তি বিল করুন'
                  : '$cardTitle — Bill ${cardEmis.length} active EMIs',
              subtitle: bn
                  ? 'স্টেটমেন্ট তারিখ ${digits(c.statementDay)} · ট্যাপ করে ১-ক্লিকে পোস্ট করুন'
                  : 'Statement day ${c.statementDay} · Tap to post monthly installments',
              onTap: () => openAppRoute(
                context,
                '/credit-cards',
                (_) => const CreditCardsScreen(),
              ),
            ),
          );
        }
      }
    }
    for (final RecurringBill bill in recurringBills) {
      if (!bill.isActive) {
        continue;
      }
      final RecurringBillStatus status = computeRecurringBillStatus(
        bill,
        today,
      );
      if (!status.shouldHighlightOnHome(bill.remindDaysBefore)) {
        continue;
      }
      final String when = status.isOverdue
          ? (bn ? 'তারিখ পেরিয়ে গেছে' : 'overdue')
          : (status.daysUntilDue == 0
                ? (bn ? 'আজই শেষ দিন' : 'due today')
                : (bn
                      ? '${digits(status.daysUntilDue)} দিন বাকি'
                      : '${status.daysUntilDue} days left'));
      items.add(
        _TodoItem(
          icon: Icons.event_repeat_rounded,
          urgent: status.isOverdue || status.daysUntilDue == 0,
          title: '${bill.title} — $when',
          subtitle: bill.isVariableAmount
              ? (bn
                    ? 'ভেরিয়েবল বিল · ট্যাপ করে টাকা বসিয়ে পে করুন'
                    : 'Variable bill · Tap to enter & pay')
              : (bn
                    ? 'বিল ${money(bill.amountPaisa)} · ১-ট্যাপে পে করুন'
                    : 'Bill ${money(bill.amountPaisa)} · Tap to pay'),
          onTap: () => openAppRoute(
            context,
            '/recurring-bills',
            (_) => const RecurringBillsScreen(),
          ),
        ),
      );
    }
    for (final EntryReceipt r in receipts) {
      final WarrantyStatus? ws = r.warrantyStatus(today);
      if (ws == null || !ws.isExpiringSoon) {
        continue;
      }
      final String name = (r.merchantName?.trim().isNotEmpty == true)
          ? r.merchantName!.trim()
          : (r.note?.trim().isNotEmpty == true
                ? r.note!.trim()
                : (bn ? 'রিসিট' : 'Receipt'));
      items.add(
        _TodoItem(
          icon: Icons.verified_user_rounded,
          urgent: ws.daysRemaining <= 7,
          title: bn
              ? '$name — ওয়ারেন্টি ${digits(ws.daysRemaining)} দিন বাকি'
              : '$name — warranty ${ws.daysRemaining}d left',
          subtitle: bn
              ? 'রিসিট ভল্টে ছবি সংরক্ষিত আছে'
              : 'Receipt saved in your vault',
          onTap: () => openAppRoute(
            context,
            '/receipts',
            (_) => const ReceiptVaultScreen(),
          ),
        ),
      );
    }
    for (final CreditCard card in cards?.cards ?? const <CreditCard>[]) {
      final CardStatus status = computeCardStatus(
        card,
        byId[card.accountId]?.balancePaisa ?? 0,
        cards!.linesByAccount[card.accountId] ?? const <CardLine>[],
        today,
        emis: allEmis,
      );
      if (status.billOutstandingPaisa <= 0 ||
          (!status.isOverdue && status.daysToDue > 7)) {
        continue;
      }
      final String name =
          byId[card.accountId]?.name ??
          (card.bankName.isEmpty
              ? (bn ? 'ক্রেডিট কার্ড' : 'Credit card')
              : card.bankName);
      final String when = status.isOverdue
          ? (bn ? 'তারিখ পেরিয়ে গেছে' : 'overdue')
          : (status.daysToDue == 0
                ? (bn ? 'আজই শেষ দিন' : 'due today')
                : (bn
                      ? '${digits(status.daysToDue)} দিন বাকি'
                      : '${status.daysToDue} days left'));
      items.add(
        _TodoItem(
          icon: Icons.credit_card_rounded,
          urgent: status.isOverdue,
          title: bn ? '$name — বিল $when' : '$name — bill $when',
          subtitle: bn
              ? 'বকেয়া ${money(status.billOutstandingPaisa)}'
              : 'Due ${money(status.billOutstandingPaisa)}',
          onTap: () => openAppRoute(
            context,
            '/credit-cards',
            (_) => const CreditCardsScreen(),
          ),
        ),
      );
    }
    for (final Loan loan in loans?.loans ?? const <Loan>[]) {
      final LoanStatus status = computeLoanStatus(
        loan,
        byId[loan.accountId]?.balancePaisa ?? 0,
        loans!.repaidThisMonthByAccount[loan.accountId] ?? 0,
        today,
      );
      if (status.nextDueDate == null ||
          status.installmentPaid ||
          (!status.isOverdue && status.daysToDue > 7)) {
        continue;
      }
      final String name = byId[loan.accountId]?.name ?? loan.lenderName;
      final String when = status.isOverdue
          ? (bn ? 'তারিখ পেরিয়ে গেছে' : 'overdue')
          : (status.daysToDue == 0
                ? (bn ? 'আজই শেষ দিন' : 'due today')
                : (bn
                      ? '${digits(status.daysToDue)} দিন বাকি'
                      : '${status.daysToDue} days left'));
      items.add(
        _TodoItem(
          icon: Icons.request_quote_rounded,
          urgent: status.isOverdue,
          title: bn ? '$name — কিস্তি $when' : '$name — installment $when',
          subtitle: bn
              ? 'কিস্তি ${money(loan.installmentPaisa)}'
              : 'Installment ${money(loan.installmentPaisa)}',
          onTap: () =>
              openAppRoute(context, '/loans', (_) => const LoansScreen()),
        ),
      );
    }
    // Budget alerts: categories at 80 % or more of this month's budget.
    for (final MonthlyBudgetCategory b
        in budgets?.categories ?? const <MonthlyBudgetCategory>[]) {
      if (!b.hasBudget || b.usedPercent < 80.0) {
        continue;
      }
      final bool over = b.spentPaisa >= b.budgetPaisa;
      final String pct = digits(b.usedPercent.floor());
      items.add(
        _TodoItem(
          icon: Icons.pie_chart_outline_rounded,
          urgent: over,
          title: over
              ? (bn ? 'বাজেট শেষ: ${b.name}' : 'Budget used up: ${b.name}')
              : (bn
                    ? 'বাজেটের $pct% খরচ: ${b.name}'
                    : '$pct% of budget spent: ${b.name}'),
          subtitle: bn
              ? 'খরচ ${money(b.spentPaisa)} / বাজেট ${money(b.budgetPaisa)}'
              : 'Spent ${money(b.spentPaisa)} of ${money(b.budgetPaisa)}',
          onTap: () => openAppRoute(
            context,
            '/planning?tab=0',
            (_) => const PlanningHubScreen(initialTab: 0),
          ),
        ),
      );
    }
    for (final DueContact c in dues?.contacts ?? const <DueContact>[]) {
      if (c.dueDate == null ||
          (c.receivablePaisa <= 0 && c.payablePaisa <= 0)) {
        continue;
      }
      final int days = c.dueDate!.difference(today).inDays;
      if (days > 3) {
        continue;
      }
      final bool overdue = days < 0;
      final String when = overdue
          ? (bn ? 'তারিখ পেরিয়ে গেছে' : 'overdue')
          : (days == 0
                ? (bn ? 'আজ ফেরতের দিন' : 'due today')
                : (bn ? '${digits(days)} দিন বাকি' : '$days days left'));
      final bool weGet = c.receivablePaisa > 0;
      items.add(
        _TodoItem(
          icon: Icons.handshake_rounded,
          urgent: overdue,
          title: bn
              ? '${c.name} — ${weGet ? 'পাওনা' : 'দেনা'} $when'
              : '${c.name} — ${weGet ? 'to collect' : 'to repay'} $when',
          subtitle: weGet
              ? (bn
                    ? 'পাবো ${money(c.receivablePaisa)}'
                    : 'To get ${money(c.receivablePaisa)}')
              : (bn
                    ? 'দেবো ${money(c.payablePaisa)}'
                    : 'To give ${money(c.payablePaisa)}'),
          onTap: () => openDuePerson(context, c.id),
        ),
      );
    }
    for (final Investment inv
        in investments?.investments ?? const <Investment>[]) {
      if (inv.kind != InvestmentKind.dps ||
          inv.status != InvestmentStatus.active) {
        continue;
      }
      final bool paidThisMonth = investments!.payments.any(
        (InvestmentPayment p) =>
            p.investmentId == inv.id &&
            p.kind == InvestmentPaymentKind.installment &&
            p.entryDate.year == today.year &&
            p.entryDate.month == today.month,
      );
      if (paidThisMonth) {
        continue;
      }
      final String name = byId[inv.accountId]?.name ?? inv.name;
      items.add(
        _TodoItem(
          icon: Icons.savings_rounded,
          urgent: false,
          title: bn
              ? '$name — এই মাসের কিস্তি'
              : '$name — this month\'s deposit',
          subtitle: bn ? 'এখনো জমা হয়নি' : 'Not deposited yet',
          onTap: () => openAppRoute(
            context,
            '/investments/${inv.id}',
            (_) => InvestmentDetailScreen(investmentId: inv.id),
          ),
        ),
      );
    }

    if (items.isEmpty) {
      return const SizedBox.shrink();
    }
    // Overdue and used-up items first; the order inside each group stays.
    final List<_TodoItem> ordered = <_TodoItem>[
      ...items.where((_TodoItem i) => i.urgent),
      ...items.where((_TodoItem i) => !i.urgent),
    ];
    final int hidden = ordered.length - _shown;
    return Container(
      key: const Key('home_todo_card'),
      decoration: BoxDecoration(
        color: AppColors.warningSoft,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.warningLine),
      ),
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 6, 14, 2),
            child: Text(
              bn ? 'যা করতে হবে' : 'To do',
              style: TextStyle(
                fontSize: AppText.label,
                fontWeight: FontWeight.w700,
                color: AppColors.warningText,
              ),
            ),
          ),
          for (final _TodoItem item in _all ? ordered : ordered.take(_shown))
            InkWell(
              onTap: item.onTap,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 8,
                ),
                child: Row(
                  children: <Widget>[
                    Icon(
                      item.icon,
                      size: 20,
                      color: item.urgent
                          ? AppColors.expenseRed
                          : AppColors.warningText,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            item.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: AppText.body,
                              fontWeight: FontWeight.w600,
                              color: AppColors.textPrimary,
                            ),
                          ),
                          Text(
                            item.subtitle,
                            style: TextStyle(
                              fontSize: AppText.small,
                              color: AppColors.warningMuted,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Icon(
                      Icons.chevron_right_rounded,
                      color: AppColors.warningText,
                    ),
                  ],
                ),
              ),
            ),
          if (hidden > 0)
            TextButton(
              key: const Key('home_todo_more'),
              onPressed: () => setState(() => _all = !_all),
              style: TextButton.styleFrom(
                foregroundColor: AppColors.warningText,
                minimumSize: const Size(44, 44),
              ),
              child: Text(
                _all
                    ? (bn ? 'কম দেখুন' : 'Show less')
                    : (bn
                          ? 'আরও ${digits(hidden)}টা দেখুন'
                          : 'Show $hidden more'),
              ),
            ),
        ],
      ),
    );
  }
}

class _TodoItem {
  const _TodoItem({
    required this.icon,
    required this.urgent,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final bool urgent;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
}
