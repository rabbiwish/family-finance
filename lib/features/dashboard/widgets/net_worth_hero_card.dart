import 'package:material_ui/material_ui.dart';

import '../../../core/l10n/app_strings.dart';
import '../../../core/models/accounting_models.dart';
import '../../../core/money/paisa_formatter.dart';
import '../../../core/theme/app_theme.dart';

/// Teal gradient hero card displaying Net Worth, privacy toggle, monthly
/// delta badge, and frosted-glass income/expense/surplus metrics.
class NetWorthHeroCard extends StatelessWidget {
  const NetWorthHeroCard({
    super.key,
    required this.summary,
    required this.currencySymbol,
    required this.locale,
    required this.hideAmount,
    required this.onTogglePrivacy,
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

  String _deltaBadgeText(AppStrings strings) {
    if (hideAmount) {
      return '$currencySymbol•••••• ${strings.vsLastMonth}';
    }

    final int deltaPaisa =
        summary.netWorthPaisa - summary.prevMonthNetWorthPaisa;
    if (summary.prevMonthNetWorthPaisa > 0) {
      final double pct =
          (deltaPaisa.abs() * 100.0) / summary.prevMonthNetWorthPaisa;
      final String arrow = deltaPaisa > 0 ? '↑' : (deltaPaisa < 0 ? '↓' : '•');
      final String pctFormatted = PaisaFormatter.toLocalizedDigits(
        pct.toStringAsFixed(1),
        locale,
      );
      return '$arrow $pctFormatted% ${strings.vsLastMonth}';
    }

    final String formattedDelta = PaisaFormatter.format(
      deltaPaisa,
      symbol: currencySymbol,
      locale: locale,
      showSign: true,
    );
    return '$formattedDelta ${strings.vsLastMonth}';
  }

  @override
  Widget build(BuildContext context) {
    final AppStrings strings = AppStrings.of(locale);
    final int deltaPaisa =
        summary.netWorthPaisa - summary.prevMonthNetWorthPaisa;
    final Color deltaIndicatorColor = hideAmount
        ? Colors.white70
        : (deltaPaisa >= 0 ? const Color(0xFF86EFAC) : const Color(0xFFFCA5A5));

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
                                strings.netWorthLabel,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w500,
                                  color: Colors.white.withValues(alpha: 0.90),
                                ),
                              ),
                            ),
                            const SizedBox(width: 4),
                            IconButton(
                              key: const Key('privacy_eye_toggle'),
                              onPressed: onTogglePrivacy,
                              visualDensity: VisualDensity.compact,
                              padding: const EdgeInsets.all(4),
                              constraints: const BoxConstraints(
                                minWidth: 32,
                                minHeight: 32,
                              ),
                              tooltip: strings.isBengali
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
                  const SizedBox(height: 8),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(
                      PaisaFormatter.format(
                        summary.netWorthPaisa,
                        symbol: currencySymbol,
                        locale: locale,
                        hideAmount: hideAmount,
                      ),
                      style: const TextStyle(
                        fontSize: 32,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                        letterSpacing: -0.5,
                        height: 1.15,
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.20),
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Container(
                          width: 7,
                          height: 7,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: deltaIndicatorColor,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            _deltaBadgeText(strings),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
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
              fontSize: 11,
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
                fontSize: 14,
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
