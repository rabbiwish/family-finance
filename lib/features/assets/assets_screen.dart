import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/models/accounting_models.dart';
import '../../core/money/paisa_formatter.dart';
import '../../core/supabase/supabase_client_provider.dart';
import '../../core/theme/app_theme.dart';
import '../dashboard/dashboard_provider.dart';
import '../onboarding/onboarding_repository.dart';
import '../reports/reports_repository.dart';
import '../transactions/transactions_repository.dart';
import 'account_card_colors.dart';
import 'account_statement_screen.dart';
import 'head_account_sheets.dart';

/// Assets & Liabilities overview tab displaying Net Worth ratio, grouped
/// elevated account cards, former-member tags, and Head-only controls.
class AssetsScreen extends ConsumerStatefulWidget {
  const AssetsScreen({super.key});

  @override
  ConsumerState<AssetsScreen> createState() => _AssetsScreenState();
}

class _AssetsScreenState extends ConsumerState<AssetsScreen> {
  bool _showArchived = false;

  @override
  Widget build(BuildContext context) {
    final AppLocale locale = ref.watch(appLocaleProvider);
    final AppStrings strings = AppStrings.of(locale);
    final bool hideBalances = ref.watch(privacyHideBalancesProvider);
    final ActiveFamilyContext? membership = ref
        .watch(currentMembershipProvider)
        .value;
    final AsyncValue<FamilyLedgerMetadata> metadataAsync = ref.watch(
      familyLedgerMetadataProvider,
    );

    final String currencySymbol = membership?.family.currencySymbol ?? r'$';
    final bool isHead = membership?.member.role == MemberRole.head;

    return SafeArea(
      bottom: false,
      child: RefreshIndicator(
        color: AppColors.indigoStart,
        onRefresh: () {
          ref.invalidate(dashboardSummaryProvider);
          ref.invalidate(transactionsListProvider);
          ref.invalidate(monthlyReportProvider);
          ref.invalidate(periodReportProvider);
          return ref.refresh(familyLedgerMetadataProvider.future);
        },
        child: SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 112),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              _AssetsHeader(
                title: strings.assetsAndLiabilitiesTitle,
                hideBalances: hideBalances,
                onTogglePrivacy: () =>
                    ref.read(privacyHideBalancesProvider.notifier).toggle(),
                isBengali: strings.isBengali,
              ),
              const SizedBox(height: 14),
              ..._buildBody(
                context: context,
                metadataAsync: metadataAsync,
                strings: strings,
                locale: locale,
                currencySymbol: currencySymbol,
                hideBalances: hideBalances,
                isHead: isHead,
              ),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _buildBody({
    required BuildContext context,
    required AsyncValue<FamilyLedgerMetadata> metadataAsync,
    required AppStrings strings,
    required AppLocale locale,
    required String currencySymbol,
    required bool hideBalances,
    required bool isHead,
  }) {
    if (metadataAsync.hasValue) {
      final FamilyLedgerMetadata metadata = metadataAsync.value!;
      final List<FamilyAccount> balanceAccounts = metadata.accounts
          .where(
            (FamilyAccount a) =>
                !a.isSystem &&
                (a.accountType == AccountType.asset ||
                    a.accountType == AccountType.liability),
          )
          .toList();

      final int totalAssetsPaisa = balanceAccounts
          .where((FamilyAccount a) => a.accountType == AccountType.asset)
          .fold<int>(0, (int sum, FamilyAccount a) => sum + a.balancePaisa);
      final int totalLiabilitiesPaisa = balanceAccounts
          .where((FamilyAccount a) => a.accountType == AccountType.liability)
          .fold<int>(0, (int sum, FamilyAccount a) => sum + a.balancePaisa);
      final int netWorthPaisa = totalAssetsPaisa - totalLiabilitiesPaisa;

      final bool hasHiddenArchived = balanceAccounts.any(
        (FamilyAccount a) => a.isArchived && a.balancePaisa == 0,
      );

      final List<FamilyAccount> visibleAccounts = balanceAccounts
          .where(
            (FamilyAccount a) =>
                _showArchived || !a.isArchived || a.balancePaisa != 0,
          )
          .toList();

      final List<FamilyAccount> liquidAccounts = sortAccountsBankMfsCash(
        visibleAccounts.where(
          (FamilyAccount a) =>
              a.accountType == AccountType.asset &&
              (a.subtype == AccountSubtype.cash ||
                  a.subtype == AccountSubtype.bank ||
                  a.subtype == AccountSubtype.mfs),
        ),
      );
      final List<FamilyAccount> savingsAndFixedAccounts = sortAccountsBankMfsCash(
        visibleAccounts.where(
          (FamilyAccount a) =>
              a.accountType == AccountType.asset &&
              (a.subtype == AccountSubtype.savings ||
                  a.subtype == AccountSubtype.fixedAsset ||
                  a.subtype == AccountSubtype.preciousMetal ||
                  a.subtype == AccountSubtype.landProperty),
        ),
      );
      final List<FamilyAccount> liabilityAccounts = sortAccountsBankMfsCash(
        visibleAccounts.where(
          (FamilyAccount a) =>
              a.accountType == AccountType.liability &&
              (a.subtype == AccountSubtype.loan ||
                  a.subtype == AccountSubtype.creditCard),
        ),
      );

      return <Widget>[
        _NetWorthRatioCard(
          netWorthPaisa: netWorthPaisa,
          totalAssetsPaisa: totalAssetsPaisa,
          totalLiabilitiesPaisa: totalLiabilitiesPaisa,
          currencySymbol: currencySymbol,
          locale: locale,
          strings: strings,
          hideBalances: hideBalances,
        ),
        const SizedBox(height: 14),
        _AccountGroupTiles(
          strings: strings,
          locale: locale,
          currencySymbol: currencySymbol,
          hideBalances: hideBalances,
          liquidCount: liquidAccounts.length,
          liquidPaisa: liquidAccounts.fold<int>(
            0,
            (int s, FamilyAccount a) => s + a.balancePaisa,
          ),
          investCount: savingsAndFixedAccounts.length,
          investPaisa: savingsAndFixedAccounts.fold<int>(
            0,
            (int s, FamilyAccount a) => s + a.balancePaisa,
          ),
          cardCount: liabilityAccounts
              .where(
                (FamilyAccount a) => a.subtype == AccountSubtype.creditCard,
              )
              .length,
          cardPaisa: liabilityAccounts
              .where(
                (FamilyAccount a) => a.subtype == AccountSubtype.creditCard,
              )
              .fold<int>(0, (int s, FamilyAccount a) => s + a.balancePaisa),
          loanCount: liabilityAccounts
              .where((FamilyAccount a) => a.subtype == AccountSubtype.loan)
              .length,
          loanPaisa: liabilityAccounts
              .where((FamilyAccount a) => a.subtype == AccountSubtype.loan)
              .fold<int>(0, (int s, FamilyAccount a) => s + a.balancePaisa),
          duesGetPaisa: visibleAccounts
              .where((FamilyAccount a) => a.subtype == AccountSubtype.receivable)
              .fold<int>(0, (int s, FamilyAccount a) => s + a.balancePaisa),
          duesGivePaisa: visibleAccounts
              .where((FamilyAccount a) => a.subtype == AccountSubtype.payable)
              .fold<int>(0, (int s, FamilyAccount a) => s + a.balancePaisa),
        ),
        if (isHead) ...<Widget>[
          const SizedBox(height: 14),
          FilledButton(
            key: const Key('add_account_button'),
            onPressed: () => showAddAccountSheet(context),
            style: FilledButton.styleFrom(
              minimumSize: const Size(double.infinity, 48),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
            ),
            child: Text(strings.addAccountButton),
          ),
        ],
        if (hasHiddenArchived && isHead) ...<Widget>[
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerRight,
            child: FilterChip(
              selected: _showArchived,
              label: Text(
                strings.isBengali
                    ? 'আর্কাইভ করা অ্যাকাউন্ট দেখান'
                    : 'Show archived accounts',
              ),
              onSelected: (bool value) => setState(() => _showArchived = value),
            ),
          ),
        ],
        const SizedBox(height: 16),
        _LiquidMoneySection(
          accounts: liquidAccounts,
          members: metadata.members,
          currentMemberId: ref
              .watch(currentMembershipProvider)
              .value
              ?.member
              .id,
          currencySymbol: currencySymbol,
          locale: locale,
          strings: strings,
          hideBalances: hideBalances,
          isHead: isHead,
        ),
        const SizedBox(height: 16),
        _AccountGroupCard(
          title: strings.savingsAndFixedGroup,
          icon: Icons.savings_rounded,
          accentColor: AppColors.incomeGreen,
          accentSoftColor: AppColors.incomeSoft,
          accounts: savingsAndFixedAccounts,
          currencySymbol: currencySymbol,
          locale: locale,
          strings: strings,
          hideBalances: hideBalances,
          isHead: isHead,
        ),
        const SizedBox(height: 16),
        _AccountGroupCard(
          title: strings.loansAndDebtGroup,
          icon: Icons.credit_card_rounded,
          accentColor: AppColors.expenseRed,
          accentSoftColor: AppColors.expenseSoft,
          accounts: liabilityAccounts,
          currencySymbol: currencySymbol,
          locale: locale,
          strings: strings,
          hideBalances: hideBalances,
          isHead: isHead,
          isLiabilityGroup: true,
        ),
      ];
    }

    if (metadataAsync.hasError) {
      return <Widget>[
        Container(
          padding: const EdgeInsets.all(22),
          decoration: AppTheme.elevatedCardDecoration(radius: 22),
          child: Column(
            children: <Widget>[
              Icon(
                Icons.cloud_off_rounded,
                color: AppColors.expenseRed,
                size: 32,
              ),
              const SizedBox(height: 10),
              Text(
                strings.genericError,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodyMedium,
              ),
              const SizedBox(height: 14),
              FilledButton(
                style: FilledButton.styleFrom(minimumSize: const Size(140, 44)),
                onPressed: () => ref.invalidate(familyLedgerMetadataProvider),
                child: Text(strings.retry),
              ),
            ],
          ),
        ),
      ];
    }

    return <Widget>[
      Container(
        padding: const EdgeInsets.all(28),
        decoration: AppTheme.elevatedCardDecoration(radius: 22),
        child: Column(
          children: <Widget>[
            CircularProgressIndicator(color: AppColors.indigoStart),
            const SizedBox(height: 12),
            Text(
              strings.loading,
              style: Theme.of(context).textTheme.bodyMedium,
            ),
          ],
        ),
      ),
    ];
  }
}

class _AssetsHeader extends StatelessWidget {
  const _AssetsHeader({
    required this.title,
    required this.hideBalances,
    required this.onTogglePrivacy,
    required this.isBengali,
  });

  final String title;
  final bool hideBalances;
  final VoidCallback onTogglePrivacy;
  final bool isBengali;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: <Widget>[
        Expanded(
          child: Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.titleLarge,
          ),
        ),
        Container(
          decoration: BoxDecoration(
            color: AppColors.cardWhite,
            shape: BoxShape.circle,
            border: Border.all(color: AppColors.borderSubtle),
          ),
          child: IconButton(
            key: const Key('assets_privacy_toggle'),
            onPressed: onTogglePrivacy,
            tooltip: isBengali
                ? 'ব্যালেন্স দেখান/লুকান'
                : 'Toggle balance visibility',
            icon: Icon(
              hideBalances
                  ? Icons.visibility_off_outlined
                  : Icons.visibility_outlined,
              size: 20,
              color: AppColors.textPrimary,
            ),
          ),
        ),
      ],
    );
  }
}

class _NetWorthRatioCard extends StatelessWidget {
  const _NetWorthRatioCard({
    required this.netWorthPaisa,
    required this.totalAssetsPaisa,
    required this.totalLiabilitiesPaisa,
    required this.currencySymbol,
    required this.locale,
    required this.strings,
    required this.hideBalances,
  });

  final int netWorthPaisa;
  final int totalAssetsPaisa;
  final int totalLiabilitiesPaisa;
  final String currencySymbol;
  final AppLocale locale;
  final AppStrings strings;
  final bool hideBalances;

  @override
  Widget build(BuildContext context) {
    final int assetWeight = math.max(0, totalAssetsPaisa);
    final int liabilityWeight = math.max(0, totalLiabilitiesPaisa);
    final int totalWeight = assetWeight + liabilityWeight;

    final double assetRatio = totalWeight > 0 ? assetWeight / totalWeight : 0.0;
    final double liabilityRatio = totalWeight > 0
        ? liabilityWeight / totalWeight
        : 0.0;

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: AppTheme.elevatedCardDecoration(radius: 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            strings.netWorthLabel,
            style: Theme.of(context).textTheme.bodyMedium,
          ),
          const SizedBox(height: 6),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              PaisaFormatter.format(
                netWorthPaisa,
                symbol: currencySymbol,
                locale: locale,
                hideAmount: hideBalances,
              ),
              style: Theme.of(context).textTheme.headlineMedium
                  ?.copyWith(fontSize: AppText.display, color: AppColors.textPrimary),
            ),
          ),
          const SizedBox(height: 16),
          Row(
            children: <Widget>[
              Expanded(
                child: _SummaryMetricTile(
                  label: strings.totalAssetsLabel,
                  value: PaisaFormatter.format(
                    totalAssetsPaisa,
                    symbol: currencySymbol,
                    locale: locale,
                    hideAmount: hideBalances,
                  ),
                  dotColor: AppColors.incomeGreen,
                  valueColor: hideBalances
                      ? AppColors.textSecondary
                      : AppColors.incomeGreen,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _SummaryMetricTile(
                  label: strings.totalLiabilitiesLabel,
                  value: PaisaFormatter.format(
                    totalLiabilitiesPaisa,
                    symbol: currencySymbol,
                    locale: locale,
                    hideAmount: hideBalances,
                  ),
                  dotColor: AppColors.expenseRed,
                  valueColor: hideBalances
                      ? AppColors.textSecondary
                      : AppColors.expenseRed,
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: SizedBox(
              height: 10,
              width: double.infinity,
              child: totalWeight == 0
                  ? ColoredBox(color: AppColors.borderSubtle)
                  : LayoutBuilder(
                      builder: (BuildContext context, BoxConstraints box) {
                        final double totalW = box.maxWidth;
                        final double assetW = totalW * assetRatio;
                        final double liabW = totalW * liabilityRatio;
                        return Row(
                          children: <Widget>[
                            AnimatedContainer(
                              duration: const Duration(milliseconds: 280),
                              curve: Curves.easeOutCubic,
                              width: assetW,
                              height: 10,
                              color: AppColors.incomeFill,
                            ),
                            AnimatedContainer(
                              duration: const Duration(milliseconds: 280),
                              curve: Curves.easeOutCubic,
                              width: liabW,
                              height: 10,
                              color: AppColors.expenseFill,
                            ),
                          ],
                        );
                      },
                    ),
            ),
          ),
          if (totalWeight > 0) ...<Widget>[
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: <Widget>[
                Flexible(
                  child: Text(
                    '${strings.totalAssetsLabel}: ${PaisaFormatter.toLocalizedDigits(PaisaFormatter.safeSharePercent(assetWeight, totalWeight).toStringAsFixed(0), locale)}%',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelSmall,
                  ),
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    '${strings.totalLiabilitiesLabel}: ${PaisaFormatter.toLocalizedDigits(PaisaFormatter.safeSharePercent(liabilityWeight, totalWeight).toStringAsFixed(0), locale)}%',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelSmall,
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _SummaryMetricTile extends StatelessWidget {
  const _SummaryMetricTile({
    required this.label,
    required this.value,
    required this.dotColor,
    required this.valueColor,
  });

  final String label;
  final String value;
  final Color dotColor;
  final Color valueColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.surfaceMuted,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  color: dotColor,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelSmall,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              value,
              style: TextStyle(
                fontSize: AppText.title,
                fontWeight: FontWeight.w700,
                color: valueColor,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

IconData _subtypeIcon(AccountSubtype subtype) {
  switch (subtype) {
    case AccountSubtype.bank:
      return Icons.account_balance_rounded;
    case AccountSubtype.mfs:
      return Icons.phone_android_rounded;
    case AccountSubtype.cash:
      return Icons.payments_outlined;
    case AccountSubtype.savings:
      return Icons.savings_outlined;
    case AccountSubtype.fixedAsset:
      return Icons.home_work_outlined;
    case AccountSubtype.preciousMetal:
      return Icons.diamond_outlined;
    case AccountSubtype.landProperty:
      return Icons.landscape_rounded;
    case AccountSubtype.creditCard:
      return Icons.credit_card_rounded;
    case AccountSubtype.loan:
      return Icons.receipt_long_rounded;
    case AccountSubtype.receivable:
    case AccountSubtype.payable:
    case AccountSubtype.depositHeld:
    case AccountSubtype.systemEquity:
    case AccountSubtype.category:
      return Icons.account_balance_wallet_outlined;
  }
}

void _openStatement(BuildContext context, FamilyAccount account) {
  final GoRouter? router = GoRouter.maybeOf(context);
  if (router != null) {
    router.push('/accounts/${account.id}/statement');
  } else {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => AccountStatementScreen(accountId: account.id),
      ),
    );
  }
}

/// Liquid money grouped by owner: the signed-in member first, then the other
/// members, then joint accounts. Each owner has a total and one plain list.
class _LiquidMoneySection extends StatelessWidget {
  const _LiquidMoneySection({
    required this.accounts,
    required this.members,
    required this.currentMemberId,
    required this.currencySymbol,
    required this.locale,
    required this.strings,
    required this.hideBalances,
    required this.isHead,
  });

  final List<FamilyAccount> accounts;
  final List<FamilyMember> members;
  final String? currentMemberId;
  final String currencySymbol;
  final AppLocale locale;
  final AppStrings strings;
  final bool hideBalances;
  final bool isHead;

  static const Color _jointColor = Color(0xFF9A3412);
  static const List<Color> _memberColors = <Color>[
    Color(0xFF0B6E5F),
    Color(0xFF4F46E5),
    Color(0xFF0369A1),
    Color(0xFFBE185D),
    Color(0xFF7C3AED),
    Color(0xFF334155),
  ];

  String _money(int paisa) => PaisaFormatter.format(
    paisa,
    symbol: currencySymbol,
    locale: locale,
    hideAmount: hideBalances,
  );

  static int _sum(List<FamilyAccount> list) =>
      list.fold<int>(0, (int sum, FamilyAccount a) => sum + a.balancePaisa);

  @override
  Widget build(BuildContext context) {
    final Map<String?, List<FamilyAccount>> byOwner =
        <String?, List<FamilyAccount>>{};
    for (final FamilyAccount a in accounts) {
      (byOwner[a.ownerMemberId] ??= <FamilyAccount>[]).add(a);
    }
    final List<String> memberIds = members
        .map((FamilyMember m) => m.id)
        .toList();
    final List<String?> owners = <String?>[
      if (byOwner.containsKey(currentMemberId) && currentMemberId != null)
        currentMemberId,
      for (final String id in memberIds)
        if (id != currentMemberId && byOwner.containsKey(id)) id,
      // Former members may be missing from the member list.
      for (final String? id in byOwner.keys)
        if (id != null && id != currentMemberId && !memberIds.contains(id)) id,
      if (byOwner.containsKey(null)) null,
    ];
    final Color totalColor = hideBalances
        ? AppColors.textSecondary
        : AppColors.textPrimary;

    return Column(
      key: const Key('liquid_money_section'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Semantics(
            header: true,
            child: _NameAndAmount(
              name: strings.liquidMoneyGroup,
              amount: _money(_sum(accounts)),
              nameStyle: TextStyle(
                fontSize: AppText.heading,
                fontWeight: FontWeight.w700,
                color: AppColors.textPrimary,
              ),
              amountStyle: TextStyle(
                fontSize: AppText.heading,
                fontWeight: FontWeight.w700,
                color: totalColor,
              ),
            ),
          ),
        ),
        if (accounts.isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 10, 4, 0),
            child: Text(
              strings.isBengali
                  ? 'এই বিভাগে কোনো অ্যাকাউন্ট নেই'
                  : 'No accounts in this group',
              style: Theme.of(context).textTheme.bodyMedium,
            ),
          ),
        for (final String? owner in owners)
          ..._ownerGroup(owner, byOwner[owner]!, memberIds, totalColor),
      ],
    );
  }

  List<Widget> _ownerGroup(
    String? owner,
    List<FamilyAccount> list,
    List<String> memberIds,
    Color totalColor,
  ) {
    final bool joint = owner == null;
    final String name = joint
        ? strings.jointAccountTag
        : (members
                  .where((FamilyMember m) => m.id == owner)
                  .firstOrNull
                  ?.displayName ??
              list.first.ownerDisplayName ??
              '');
    final int index = joint ? 0 : memberIds.indexOf(owner);
    final Color color = joint
        ? _jointColor
        : (index < 0
              ? AppColors.textSecondary
              : _memberColors[index % _memberColors.length]);
    return <Widget>[
      Padding(
        key: Key('liquid_owner_${owner ?? 'joint'}'),
        padding: const EdgeInsets.fromLTRB(4, 16, 4, 10),
        child: Row(
          children: <Widget>[
            ExcludeSemantics(
              child: CircleAvatar(
                radius: 16,
                backgroundColor: color,
                child: joint || name.trim().isEmpty
                    ? Icon(
                        joint ? Icons.group_rounded : Icons.person_rounded,
                        size: 18,
                        color: Colors.white,
                      )
                    : Text(
                        name.trim().characters.first.toUpperCase(),
                        textScaler: TextScaler.noScaling,
                        style: const TextStyle(
                          fontSize: AppText.body,
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                        ),
                      ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Semantics(
                header: true,
                child: _NameAndAmount(
                  name: name,
                  // One account: its own row already shows the amount.
                  amount: list.length > 1 ? _money(_sum(list)) : null,
                  nameStyle: TextStyle(
                    fontSize: AppText.title,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textPrimary,
                  ),
                  amountStyle: TextStyle(
                    fontSize: AppText.title,
                    fontWeight: FontWeight.w700,
                    color: totalColor,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
      if (list.any((FamilyAccount a) => !joint && !a.ownerIsActive))
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
          child: Align(
            alignment: Alignment.centerLeft,
            child: _SubtleBadge(label: strings.formerMemberTag),
          ),
        ),
      Material(
        color: AppColors.cardWhite,
        borderRadius: BorderRadius.circular(20),
        clipBehavior: Clip.antiAlias,
        child: Column(
          children: <Widget>[
            for (int i = 0; i < list.length; i++) ...<Widget>[
              if (i > 0)
                Divider(
                  height: 1,
                  thickness: 1,
                  indent: 62,
                  color: AppColors.borderSubtle,
                ),
              _LiquidAccountRow(
                account: list[i],
                amount: _money(list[i].balancePaisa),
                amountColor: totalColor,
                strings: strings,
                isHead: isHead,
              ),
            ],
          ],
        ),
      ),
    ];
  }
}

/// Name on the left, amount on the right; the amount moves to the next line
/// when both do not fit, so neither is cut off.
class _NameAndAmount extends StatelessWidget {
  const _NameAndAmount({
    required this.name,
    required this.amount,
    required this.nameStyle,
    required this.amountStyle,
  });

  final String name;
  final String? amount;
  final TextStyle nameStyle;
  final TextStyle amountStyle;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 10,
        children: <Widget>[
          Text(name, style: nameStyle),
          if (amount != null) Text(amount!, style: amountStyle),
        ],
      ),
    );
  }
}

class _LiquidAccountRow extends StatelessWidget {
  const _LiquidAccountRow({
    required this.account,
    required this.amount,
    required this.amountColor,
    required this.strings,
    required this.isHead,
  });

  final FamilyAccount account;
  final String amount;
  final Color amountColor;
  final AppStrings strings;
  final bool isHead;

  @override
  Widget build(BuildContext context) {
    return Row(
      key: Key('account_card_${account.id}'),
      children: <Widget>[
        Expanded(
          child: InkWell(
            key: Key('account_row_${account.id}'),
            onTap: () => _openStatement(context, account),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 58),
              child: Padding(
                padding: EdgeInsets.fromLTRB(14, 8, isHead ? 0 : 14, 8),
                child: Row(
                  children: <Widget>[
                    Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: resolveAccountCardColor(account),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Icon(
                        _subtypeIcon(account.subtype),
                        size: 20,
                        color: Colors.white,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          _NameAndAmount(
                            name: account.name,
                            amount: amount,
                            nameStyle: TextStyle(
                              fontSize: AppText.body,
                              height: 1.3,
                              color: AppColors.textPrimary,
                            ),
                            amountStyle: TextStyle(
                              fontSize: AppText.title,
                              fontWeight: FontWeight.w700,
                              color: amountColor,
                            ),
                          ),
                          if (account.isArchived)
                            Padding(
                              padding: const EdgeInsets.only(top: 4),
                              child: _SubtleBadge(
                                label: strings.isBengali
                                    ? 'আর্কাইভড'
                                    : 'Archived',
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        if (isHead)
          IconButton(
            key: Key('edit_account_${account.id}'),
            constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
            padding: EdgeInsets.zero,
            tooltip: strings.edit,
            onPressed: () => showEditAccountSheet(context, account: account),
            icon: Icon(
              Icons.more_vert_rounded,
              size: 20,
              color: AppColors.textSecondary,
            ),
          ),
      ],
    );
  }
}

class _AccountGroupCard extends StatelessWidget {
  const _AccountGroupCard({
    required this.title,
    required this.icon,
    required this.accentColor,
    required this.accentSoftColor,
    required this.accounts,
    required this.currencySymbol,
    required this.locale,
    required this.strings,
    required this.hideBalances,
    required this.isHead,
    this.isLiabilityGroup = false,
  });

  final String title;
  final IconData icon;
  final Color accentColor;
  final Color accentSoftColor;
  final List<FamilyAccount> accounts;
  final String currencySymbol;
  final AppLocale locale;
  final AppStrings strings;
  final bool hideBalances;
  final bool isHead;
  final bool isLiabilityGroup;

  @override
  Widget build(BuildContext context) {
    final int groupTotalPaisa = accounts.fold<int>(
      0,
      (int sum, FamilyAccount a) => sum + a.balancePaisa,
    );

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: AppTheme.elevatedCardDecoration(radius: 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: accentSoftColor,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(icon, color: accentColor, size: 19),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  title,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              Text(
                PaisaFormatter.format(
                  groupTotalPaisa,
                  symbol: currencySymbol,
                  locale: locale,
                  hideAmount: hideBalances,
                ),
                style: TextStyle(
                  fontSize: AppText.title,
                  fontWeight: FontWeight.w700,
                  color: hideBalances
                      ? AppColors.textSecondary
                      : (isLiabilityGroup && groupTotalPaisa > 0
                            ? AppColors.expenseRed
                            : AppColors.textPrimary),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (accounts.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(
                strings.isBengali
                    ? 'এই বিভাগে কোনো অ্যাকাউন্ট নেই'
                    : 'No accounts in this group',
                style: Theme.of(context).textTheme.bodyMedium,
              ),
            )
          else
            LayoutBuilder(
              builder: (BuildContext context, BoxConstraints constraints) {
                final int cols = constraints.maxWidth >= 660 ? 3 : 2;
                final int positiveTotal = accounts.fold<int>(
                  0,
                  (int sum, FamilyAccount a) =>
                      sum + (a.balancePaisa > 0 ? a.balancePaisa : 0),
                );
                final List<Widget> gridRows = <Widget>[];
                for (int i = 0; i < accounts.length; i += cols) {
                  final List<Widget> rowChildren = <Widget>[];
                  for (int c = 0; c < cols; c++) {
                    final int idx = i + c;
                    if (c > 0) {
                      rowChildren.add(const SizedBox(width: 10));
                    }
                    if (idx < accounts.length) {
                      rowChildren.add(
                        Expanded(
                          child: _AccountRow(
                            account: accounts[idx],
                            groupPositiveTotalPaisa: positiveTotal,
                            currencySymbol: currencySymbol,
                            locale: locale,
                            strings: strings,
                            hideBalances: hideBalances,
                            isHead: isHead,
                            isLiability: isLiabilityGroup,
                          ),
                        ),
                      );
                    } else {
                      rowChildren.add(const Expanded(child: SizedBox.shrink()));
                    }
                  }
                  gridRows.add(
                    Padding(
                      padding: EdgeInsets.only(
                        bottom: i + cols < accounts.length ? 10 : 0,
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: rowChildren,
                      ),
                    ),
                  );
                }
                return Column(children: gridRows);
              },
            ),
        ],
      ),
    );
  }
}

/// Hybrid D Dual-Zone account card: custom gradient header + crisp white
/// balance body with percentage share and colored progress bar.
class _AccountRow extends StatelessWidget {
  const _AccountRow({
    required this.account,
    required this.groupPositiveTotalPaisa,
    required this.currencySymbol,
    required this.locale,
    required this.strings,
    required this.hideBalances,
    required this.isHead,
    required this.isLiability,
  });

  final FamilyAccount account;
  final int groupPositiveTotalPaisa;
  final String currencySymbol;
  final AppLocale locale;
  final AppStrings strings;
  final bool hideBalances;
  final bool isHead;
  final bool isLiability;

  @override
  Widget build(BuildContext context) {
    final bool isRevaluable =
        isHead &&
        !account.isArchived &&
        account.accountType == AccountType.asset &&
        (account.subtype == AccountSubtype.savings ||
            account.subtype == AccountSubtype.fixedAsset ||
            account.subtype == AccountSubtype.preciousMetal ||
            account.subtype == AccountSubtype.landProperty);

    final Color cardColor = resolveAccountCardColor(account);
    final Color cardColorDark = darkenAccountColor(cardColor, 0.72);
    final String subtypeLabel = subtypeDisplayLabel(account.subtype, strings);
    final String ownerLabel = account.isJoint
        ? strings.jointAccountTag
        : (account.ownerDisplayName?.trim() ?? '');
    final String metaLabel =
        ownerLabel.isNotEmpty ? ownerLabel : subtypeLabel;
    final bool showFormerBadge =
        account.ownerMemberId != null && !account.ownerIsActive;

    final double rawFraction =
        (groupPositiveTotalPaisa > 0 && account.balancePaisa > 0)
            ? (account.balancePaisa / groupPositiveTotalPaisa).clamp(0.0, 1.0)
            : 0.0;
    final double barFraction =
        rawFraction > 0 ? math.max(0.04, rawFraction) : 0.0;
    final double pct = rawFraction * 100;
    final String pctText = pct > 0 && pct < 0.1
        ? '<0.1%'
        : '${PaisaFormatter.toLocalizedDigits(pct.toStringAsFixed(1), locale)}%';

    void openStatement() => _openStatement(context, account);

    return Container(
      key: Key('account_card_${account.id}'),
      decoration: BoxDecoration(
        color: AppColors.cardWhite,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: cardColor.withValues(alpha: 0.22),
        ),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: cardColor.withValues(alpha: 0.08),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          // Zone 1: Custom Gradient Header
          Container(
            padding: EdgeInsets.fromLTRB(10, 8, isHead ? 4 : 10, 8),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: <Color>[cardColor, cardColorDark],
              ),
            ),
            child: Row(
              children: <Widget>[
                Icon(_subtypeIcon(account.subtype), size: 15, color: Colors.white),
                const SizedBox(width: 6),
                Expanded(
                  child: GestureDetector(
                    onTap: openStatement,
                    child: Text(
                      account.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: AppText.label,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),
                if (isHead)
                  IconButton(
                    key: Key('edit_account_${account.id}'),
                    visualDensity: VisualDensity.compact,
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(
                      minWidth: 28,
                      minHeight: 28,
                    ),
                    tooltip: strings.edit,
                    onPressed: () =>
                        showEditAccountSheet(context, account: account),
                    icon: const Icon(
                      Icons.more_vert_rounded,
                      size: 17,
                      color: Colors.white,
                    ),
                  ),
              ],
            ),
          ),
          // Zone 2: Crisp White Balance Body + Share Bar
          InkWell(
            key: Key('account_row_${account.id}'),
            onTap: openStatement,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(11, 10, 11, 11),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: Text(
                          metaLabel,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: AppText.small,
                            color: AppColors.textSecondary,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                      if (!hideBalances && groupPositiveTotalPaisa > 0) ...<Widget>[
                        const SizedBox(width: 4),
                        Text(
                          pctText,
                          key: Key('account_share_pct_${account.id}'),
                          style: TextStyle(
                            fontSize: AppText.small,
                            fontWeight: FontWeight.w700,
                            color: AppColors.readable(cardColor),
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 5),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(
                      PaisaFormatter.format(
                        account.balancePaisa,
                        symbol: currencySymbol,
                        locale: locale,
                        hideAmount: hideBalances,
                      ),
                      style: TextStyle(
                        fontSize: AppText.title,
                        fontWeight: FontWeight.w800,
                        color: hideBalances
                            ? AppColors.textSecondary
                            : (isLiability && account.balancePaisa > 0
                                  ? AppColors.expenseRed
                                  : AppColors.textPrimary),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(999),
                    child: LinearProgressIndicator(
                      key: Key('account_share_bar_${account.id}'),
                      value: hideBalances ? 0 : barFraction,
                      minHeight: 5.5,
                      backgroundColor: cardColor.withValues(alpha: 0.14),
                      valueColor: AlwaysStoppedAnimation<Color>(
                        AppColors.readable(cardColor),
                      ),
                    ),
                  ),
                  if (account.isArchived || showFormerBadge) ...<Widget>[
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 4,
                      runSpacing: 4,
                      children: <Widget>[
                        if (account.isArchived)
                          _SubtleBadge(
                            label:
                                strings.isBengali ? 'আর্কাইভড' : 'Archived',
                          ),
                        if (showFormerBadge)
                          _SubtleBadge(label: strings.formerMemberTag),
                      ],
                    ),
                  ],
                  if (isRevaluable) ...<Widget>[
                    const SizedBox(height: 8),
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        key: Key('revalue_asset_${account.id}'),
                        onPressed: () =>
                            showRevalueAssetSheet(context, account: account),
                        style: OutlinedButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                          side: BorderSide(
                            color: cardColor.withValues(alpha: 0.45),
                          ),
                          foregroundColor: AppColors.readable(cardColor),
                        ),
                        icon: const Icon(Icons.trending_up_rounded, size: 14),
                        label: Text(
                          strings.updateValueButton,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: AppText.small,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SubtleBadge extends StatelessWidget {
  const _SubtleBadge({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: AppColors.track,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: AppColors.borderSubtle),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: AppText.caption,
          fontWeight: FontWeight.w600,
          color: AppColors.textSecondary,
        ),
      ),
    );
  }
}

/// 2×2 overview tiles (design option B): money, investments, credit cards and
/// loans, each with its count and total; investments and cards open their
/// dedicated screens.
class _AccountGroupTiles extends StatelessWidget {
  const _AccountGroupTiles({
    required this.strings,
    required this.locale,
    required this.currencySymbol,
    required this.hideBalances,
    required this.liquidCount,
    required this.liquidPaisa,
    required this.investCount,
    required this.investPaisa,
    required this.cardCount,
    required this.cardPaisa,
    required this.loanCount,
    required this.loanPaisa,
    this.duesGetPaisa = 0,
    this.duesGivePaisa = 0,
  });

  final AppStrings strings;
  final AppLocale locale;
  final String currencySymbol;
  final bool hideBalances;
  final int liquidCount;
  final int liquidPaisa;
  final int investCount;
  final int investPaisa;
  final int cardCount;
  final int cardPaisa;
  final int loanCount;
  final int loanPaisa;
  final int duesGetPaisa;
  final int duesGivePaisa;

  @override
  Widget build(BuildContext context) {
    final bool bn = strings.isBengali;
    String money(int p) => PaisaFormatter.format(
      p,
      symbol: currencySymbol,
      locale: locale,
      hideAmount: hideBalances,
    );
    String count(int n) => PaisaFormatter.toLocalizedDigits('$n', locale);
    Widget tile({
      Key? key,
      required IconData icon,
      required Color bg,
      required Color fg,
      required String label,
      required String amount,
      Color? amountColor,
      VoidCallback? onTap,
    }) {
      return Material(
        color: AppColors.cardWhite,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          key: key,
          borderRadius: BorderRadius.circular(16),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: bg,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Icon(icon, color: fg, size: 20),
                    ),
                    const Spacer(),
                    if (onTap != null)
                      Icon(
                        Icons.chevron_right_rounded,
                        color: AppColors.textSecondary,
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: AppText.label,
                    color: AppColors.textSecondary,
                  ),
                ),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    amount,
                    style: TextStyle(
                      fontSize: AppText.title,
                      fontWeight: FontWeight.w700,
                      color: amountColor,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final List<Widget> tiles = <Widget>[
      tile(
        icon: Icons.account_balance_wallet_rounded,
        bg: AppColors.tealSoft,
        fg: AppColors.indigoStart,
        label: bn ? 'টাকা · ${count(liquidCount)}টি' : 'Money · $liquidCount',
        amount: money(liquidPaisa),
      ),
      tile(
        key: const Key('open_investments_button'),
        icon: Icons.trending_up_rounded,
        bg: AppColors.purpleSoft,
        fg: AppColors.purpleText,
        label: bn
            ? 'বিনিয়োগ · ${count(investCount)}টি'
            : 'Investments · $investCount',
        amount: money(investPaisa),
        onTap: () => context.push('/investments'),
      ),
      tile(
        key: const Key('open_credit_cards_button'),
        icon: Icons.credit_card_rounded,
        bg: AppColors.warningSoft,
        fg: AppColors.warningText,
        label: bn
            ? 'ক্রেডিট কার্ড · ${count(cardCount)}টি'
            : 'Credit cards · $cardCount',
        amount: money(cardPaisa),
        amountColor: cardPaisa > 0
            ? AppColors.expenseRed
            : AppColors.textPrimary,
        onTap: () => context.push('/credit-cards'),
      ),
      tile(
        icon: Icons.request_quote_rounded,
        bg: AppColors.expenseSoft,
        fg: AppColors.expenseRed,
        label: bn ? 'লোন · ${count(loanCount)}টি' : 'Loans · $loanCount',
        amount: money(loanPaisa),
        amountColor: loanPaisa > 0
            ? AppColors.expenseRed
            : AppColors.textPrimary,
      ),
      tile(
        key: const Key('open_dues_button'),
        icon: Icons.handshake_rounded,
        bg: AppColors.incomeSoft,
        fg: AppColors.incomeGreen,
        label: bn
            ? 'ধার-দেনা · পাবো ${money(duesGetPaisa)}'
            : 'Dues · to get ${money(duesGetPaisa)}',
        amount: bn
            ? 'দেবো ${money(duesGivePaisa)}'
            : 'to give ${money(duesGivePaisa)}',
        amountColor: duesGivePaisa > 0
            ? AppColors.expenseRed
            : AppColors.textPrimary,
        onTap: () => context.push('/dues'),
      ),
    ];

    return Column(
      children: <Widget>[
        Row(
          children: <Widget>[
            Expanded(child: tiles[0]),
            const SizedBox(width: 12),
            Expanded(child: tiles[1]),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          children: <Widget>[
            Expanded(child: tiles[2]),
            const SizedBox(width: 12),
            Expanded(child: tiles[3]),
          ],
        ),
        const SizedBox(height: 12),
        tiles[4],
      ],
    );
  }
}
