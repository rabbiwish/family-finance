import 'package:material_ui/material_ui.dart';

import '../../../core/l10n/app_strings.dart';
import '../../../core/models/accounting_models.dart';
import '../../../core/money/paisa_formatter.dart';
import '../../../core/theme/app_theme.dart';

/// Consolidated personal liquid balance breakdown for the currently logged-in
/// member across strictly personal `BANK`, `MFS`, and `CASH` asset accounts.
///
/// Joint accounts (`ownerMemberId == null`), other family members' accounts,
/// and non-liquid assets (land, gold, savings/DPS, investments) are ALWAYS
/// excluded.
@immutable
class PersonalLiquidBreakdown {
  const PersonalLiquidBreakdown({
    required this.bankPaisa,
    required this.mfsPaisa,
    required this.cashPaisa,
    required this.bankCount,
    required this.mfsCount,
    required this.cashCount,
    required this.bankColor,
    required this.mfsColor,
    required this.cashColor,
  });

  final int bankPaisa;
  final int mfsPaisa;
  final int cashPaisa;
  final int bankCount;
  final int mfsCount;
  final int cashCount;
  final Color bankColor;
  final Color mfsColor;
  final Color cashColor;

  int get totalPaisa => bankPaisa + mfsPaisa + cashPaisa;

  int get _positiveTotal {
    final int b = bankPaisa > 0 ? bankPaisa : 0;
    final int m = mfsPaisa > 0 ? mfsPaisa : 0;
    final int c = cashPaisa > 0 ? cashPaisa : 0;
    return b + m + c;
  }

  double get bankShare =>
      _positiveTotal > 0 && bankPaisa > 0 ? bankPaisa / _positiveTotal : 0.0;
  double get mfsShare =>
      _positiveTotal > 0 && mfsPaisa > 0 ? mfsPaisa / _positiveTotal : 0.0;
  double get cashShare =>
      _positiveTotal > 0 && cashPaisa > 0 ? cashPaisa / _positiveTotal : 0.0;

  static const Color defaultBankColor = Color(0xFF6EE7B7);
  static const Color defaultMfsColor = Color(0xFFF472B6);
  static const Color defaultCashColor = Color(0xFFFBBF24);

  factory PersonalLiquidBreakdown.compute({
    required List<FamilyAccount> accounts,
    required String? currentMemberId,
  }) {
    if (currentMemberId == null || currentMemberId.trim().isEmpty) {
      return const PersonalLiquidBreakdown(
        bankPaisa: 0,
        mfsPaisa: 0,
        cashPaisa: 0,
        bankCount: 0,
        mfsCount: 0,
        cashCount: 0,
        bankColor: defaultBankColor,
        mfsColor: defaultMfsColor,
        cashColor: defaultCashColor,
      );
    }

    int bankPaisa = 0;
    int mfsPaisa = 0;
    int cashPaisa = 0;
    int bankCount = 0;
    int mfsCount = 0;
    int cashCount = 0;

    FamilyAccount? primaryBank;
    FamilyAccount? primaryMfs;
    FamilyAccount? primaryCash;

    for (final FamilyAccount a in accounts) {
      if (a.isArchived || a.isSystem) continue;
      if (a.accountType != AccountType.asset) continue;
      // Strictly personal: NEVER joint (`ownerMemberId == null`) and NEVER other members.
      if (a.ownerMemberId != currentMemberId) continue;

      switch (a.subtype) {
        case AccountSubtype.bank:
          bankPaisa += a.balancePaisa;
          bankCount++;
          if (primaryBank == null ||
              a.balancePaisa > primaryBank.balancePaisa) {
            primaryBank = a;
          }
        case AccountSubtype.mfs:
          mfsPaisa += a.balancePaisa;
          mfsCount++;
          if (primaryMfs == null || a.balancePaisa > primaryMfs.balancePaisa) {
            primaryMfs = a;
          }
        case AccountSubtype.cash:
          cashPaisa += a.balancePaisa;
          cashCount++;
          if (primaryCash == null ||
              a.balancePaisa > primaryCash.balancePaisa) {
            primaryCash = a;
          }
        default:
          break;
      }
    }

    return PersonalLiquidBreakdown(
      bankPaisa: bankPaisa,
      mfsPaisa: mfsPaisa,
      cashPaisa: cashPaisa,
      bankCount: bankCount,
      mfsCount: mfsCount,
      cashCount: cashCount,
      bankColor: _resolveHeroColor(primaryBank?.cardColor, defaultBankColor),
      mfsColor: _resolveHeroColor(primaryMfs?.cardColor, defaultMfsColor),
      cashColor: _resolveHeroColor(primaryCash?.cardColor, defaultCashColor),
    );
  }

  /// Parses an account's custom hex `cardColor` and ensures high visibility
  /// against the deep emerald hero background.
  static Color _resolveHeroColor(String? hex, Color fallback) {
    if (hex == null || hex.trim().isEmpty) return fallback;
    final String cleaned = hex.trim().replaceFirst('#', '');
    final int? parsed = int.tryParse(
      cleaned.length == 6 ? 'FF$cleaned' : cleaned,
      radix: 16,
    );
    if (parsed == null) return fallback;
    final Color raw = Color(parsed);
    final HSLColor hsl = HSLColor.fromColor(raw);
    // Keep the exact hue of the user's bank/MFS/cash color, lifting lightness
    // gently if very dark so the segment pops cleanly on the dark emerald hero.
    if (hsl.lightness < 0.56) {
      return hsl
          .withLightness(0.64)
          .withSaturation((hsl.saturation + 0.1).clamp(0.45, 0.92))
          .toColor();
    }
    return raw;
  }
}

/// Option 5 Home Hero Card: Displays ONLY the logged-in member's personal
/// liquid balance (consolidated Bank + MFS + Cash) with a color-coded visual
/// share bar and percentage/balance legend — zero emojis.
class NetWorthHeroCard extends StatelessWidget {
  const NetWorthHeroCard({
    super.key,
    required this.summary,
    required this.currencySymbol,
    required this.locale,
    required this.hideAmount,
    required this.onTogglePrivacy,
    this.currentMemberId,
    this.flat = false,
  });

  /// Drawn without its own gradient box, for placing inside the teal Home
  /// header band.
  final bool flat;

  final DashboardSummary summary;
  final String currencySymbol;
  final AppLocale locale;
  final bool hideAmount;
  final VoidCallback onTogglePrivacy;

  /// Active logged-in family member ID used to strictly isolate personal
  /// Bank, MFS, and Cash accounts.
  final String? currentMemberId;

  String _formatPct(double share) {
    final double pct = share * 100.0;
    final String raw = pct > 0 && pct < 1
        ? pct.toStringAsFixed(1)
        : pct.round().toString();
    return '${PaisaFormatter.toLocalizedDigits(raw, locale)}%';
  }

  Widget _buildShareBar(PersonalLiquidBreakdown b) {
    if (hideAmount || b._positiveTotal <= 0) {
      return Container(
        key: const Key('personal_liquid_share_bar'),
        height: 8,
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.20),
          borderRadius: BorderRadius.circular(999),
        ),
      );
    }

    final List<({int flex, Color color})> segments =
        <({int flex, Color color})>[
          if (b.bankPaisa > 0)
            (
              flex: (b.bankShare * 1000).round().clamp(18, 1000),
              color: b.bankColor,
            ),
          if (b.mfsPaisa > 0)
            (
              flex: (b.mfsShare * 1000).round().clamp(18, 1000),
              color: b.mfsColor,
            ),
          if (b.cashPaisa > 0)
            (
              flex: (b.cashShare * 1000).round().clamp(18, 1000),
              color: b.cashColor,
            ),
        ];

    return ClipRRect(
      key: const Key('personal_liquid_share_bar'),
      borderRadius: BorderRadius.circular(999),
      child: Container(
        height: 8,
        color: Colors.white.withValues(alpha: 0.16),
        child: Row(
          children: <Widget>[
            for (int i = 0; i < segments.length; i++) ...<Widget>[
              if (i > 0) const SizedBox(width: 2),
              Expanded(
                flex: segments[i].flex,
                child: Container(color: segments[i].color),
              ),
            ],
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final AppStrings strings = AppStrings.of(locale);
    final bool bn = strings.isBengali;
    final PersonalLiquidBreakdown breakdown = PersonalLiquidBreakdown.compute(
      accounts: summary.accounts,
      currentMemberId: currentMemberId,
    );

    return ClipRRect(
      borderRadius: BorderRadius.circular(22),
      child: Container(
        decoration: flat ? null : AppTheme.heroGradientDecoration(radius: 24),
        child: Stack(
          children: <Widget>[
            if (!flat)
              Positioned(
                top: -36,
                right: -28,
                child: IgnorePointer(
                  child: Container(
                    width: 148,
                    height: 148,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: Colors.white.withValues(alpha: 0.08),
                    ),
                  ),
                ),
              ),
            if (!flat)
              Positioned(
                bottom: -52,
                left: -34,
                child: IgnorePointer(
                  child: Container(
                    width: 132,
                    height: 132,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: Colors.white.withValues(alpha: 0.06),
                    ),
                  ),
                ),
              ),
            Padding(
              padding: EdgeInsets.all(flat ? 0 : 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: Row(
                          children: <Widget>[
                            Flexible(
                              child: Text(
                                bn
                                    ? 'আমার ব্যক্তিগত ব্যালেন্স'
                                    : 'My Personal Balance',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: AppText.body,
                                  fontWeight: FontWeight.w600,
                                  color: Colors.white.withValues(alpha: 0.92),
                                ),
                              ),
                            ),
                            const SizedBox(width: 4),
                            IconButton(
                              key: const Key('privacy_eye_toggle'),
                              onPressed: onTogglePrivacy,
                              padding: const EdgeInsets.all(4),
                              constraints: const BoxConstraints(
                                minWidth: 44,
                                minHeight: 44,
                              ),
                              tooltip: bn
                                  ? 'ব্যালেন্স দেখান/লুকান'
                                  : 'Toggle balance visibility',
                              icon: Icon(
                                hideAmount
                                    ? Icons.visibility_off_outlined
                                    : Icons.visibility_outlined,
                                color: Colors.white.withValues(alpha: 0.92),
                                size: 20,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.16),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: Colors.white.withValues(alpha: 0.24),
                          ),
                        ),
                        child: const Icon(
                          Icons.account_balance_wallet_rounded,
                          color: Colors.white,
                          size: 20,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(
                      PaisaFormatter.format(
                        breakdown.totalPaisa,
                        symbol: currencySymbol,
                        locale: locale,
                        hideAmount: hideAmount,
                      ),
                      key: const Key('personal_liquid_total_amount'),
                      style: const TextStyle(
                        fontSize: AppText.display,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                        letterSpacing: -0.5,
                        height: 1.15,
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  // Option 5: Visual Segmented Share Bar (Bank / MFS / Cash)
                  _buildShareBar(breakdown),
                  const SizedBox(height: 10),
                  // Consolidated 3-column Bank / MFS / Cash Legend (Zero Emojis)
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: _LiquidBucketLegendItem(
                          dotColor: breakdown.bankColor,
                          label: bn ? 'ব্যাংক' : 'Bank',
                          pctLabel: hideAmount
                              ? ''
                              : _formatPct(breakdown.bankShare),
                          amountText: PaisaFormatter.format(
                            breakdown.bankPaisa,
                            symbol: currencySymbol,
                            locale: locale,
                            hideAmount: hideAmount,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _LiquidBucketLegendItem(
                          dotColor: breakdown.mfsColor,
                          label: bn ? 'এমএফএস' : 'MFS',
                          pctLabel: hideAmount
                              ? ''
                              : _formatPct(breakdown.mfsShare),
                          amountText: PaisaFormatter.format(
                            breakdown.mfsPaisa,
                            symbol: currencySymbol,
                            locale: locale,
                            hideAmount: hideAmount,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _LiquidBucketLegendItem(
                          dotColor: breakdown.cashColor,
                          label: bn ? 'ক্যাশ' : 'Cash',
                          pctLabel: hideAmount
                              ? ''
                              : _formatPct(breakdown.cashShare),
                          amountText: PaisaFormatter.format(
                            breakdown.cashPaisa,
                            symbol: currencySymbol,
                            locale: locale,
                            hideAmount: hideAmount,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 12,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.20),
                      ),
                    ),
                    child: Row(
                      children: <Widget>[
                        Expanded(
                          child: _HeroMetricItem(
                            label: strings.monthlyIncome,
                            value: PaisaFormatter.format(
                              summary.monthIncomePaisa,
                              symbol: currencySymbol,
                              locale: locale,
                              showSign: summary.monthIncomePaisa > 0,
                              hideAmount: hideAmount,
                            ),
                            accentColor: const Color(0xFFBBF7D0),
                          ),
                        ),
                        const _GlassVerticalDivider(),
                        Expanded(
                          child: _HeroMetricItem(
                            label: strings.monthlyExpense,
                            value: PaisaFormatter.format(
                              summary.monthExpensePaisa,
                              symbol: currencySymbol,
                              locale: locale,
                              hideAmount: hideAmount,
                            ),
                            accentColor: const Color(0xFFFECACA),
                          ),
                        ),
                        const _GlassVerticalDivider(),
                        Expanded(
                          child: _HeroMetricItem(
                            label: strings.monthlySurplus,
                            value: PaisaFormatter.format(
                              summary.monthSurplusPaisa,
                              symbol: currencySymbol,
                              locale: locale,
                              showSign: true,
                              hideAmount: hideAmount,
                            ),
                            accentColor: Colors.white,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LiquidBucketLegendItem extends StatelessWidget {
  const _LiquidBucketLegendItem({
    required this.dotColor,
    required this.label,
    required this.pctLabel,
    required this.amountText,
  });

  final Color dotColor;
  final String label;
  final String pctLabel;
  final String amountText;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.11),
        borderRadius: BorderRadius.circular(11),
        border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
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
              const SizedBox(width: 5),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: AppText.small,
                    fontWeight: FontWeight.w600,
                    color: Colors.white.withValues(alpha: 0.88),
                  ),
                ),
              ),
              if (pctLabel.isNotEmpty) ...<Widget>[
                const SizedBox(width: 3),
                Text(
                  pctLabel,
                  style: TextStyle(
                    fontSize: AppText.caption,
                    fontWeight: FontWeight.w700,
                    color: dotColor,
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 3),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              amountText,
              style: const TextStyle(
                fontSize: AppText.label,
                fontWeight: FontWeight.w800,
                color: Colors.white,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _HeroMetricItem extends StatelessWidget {
  const _HeroMetricItem({
    required this.label,
    required this.value,
    required this.accentColor,
  });

  final String label;
  final String value;
  final Color accentColor;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: AppText.caption,
              fontWeight: FontWeight.w500,
              color: Colors.white.withValues(alpha: 0.80),
            ),
          ),
          const SizedBox(height: 3),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              value,
              style: TextStyle(
                fontSize: AppText.body,
                fontWeight: FontWeight.w700,
                color: accentColor,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _GlassVerticalDivider extends StatelessWidget {
  const _GlassVerticalDivider();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 1,
      height: 28,
      color: Colors.white.withValues(alpha: 0.22),
    );
  }
}
