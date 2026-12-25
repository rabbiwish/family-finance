import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pdf/pdf.dart';
import 'package:printing/printing.dart';
import 'package:uuid/uuid.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/models/accounting_models.dart';
import '../../core/money/paisa_formatter.dart';
import '../../core/pdf/formal_pdf_document.dart';
import '../../core/supabase/supabase_client_provider.dart';
import '../../core/theme/app_theme.dart';
import '../dashboard/dashboard_provider.dart';
import '../onboarding/onboarding_repository.dart';
import '../reports/pdf/html_print.dart';
import '../reports/reports_repository.dart';
import '../transactions/transactions_repository.dart';
import '../wealth/wealth_models.dart';
import '../wealth/wealth_repository.dart';
import 'zakat_models.dart';
import 'zakat_pdf_builder.dart';
import 'zakat_provider.dart';

/// Option 1 (Recommended — Premium Islamic Fintech) Auto Zakat Calculator screen.
class ZakatCalculatorScreen extends ConsumerStatefulWidget {
  const ZakatCalculatorScreen({super.key});

  @override
  ConsumerState<ZakatCalculatorScreen> createState() =>
      _ZakatCalculatorScreenState();
}

class _ZakatCalculatorScreenState extends ConsumerState<ZakatCalculatorScreen> {
  bool _expandLiquid = false;
  bool _expandSavings = false;
  bool _expandReceivables = false;
  bool _expandTrackedMetals = false;
  bool _expandZakatableLand = false;
  bool _expandLiabilities = false;
  bool _isExportingPdf = false;

  String _fmt(int paisa, String symbol, AppLocale locale) =>
      PaisaFormatter.format(paisa, symbol: symbol, locale: locale);

  String _fmtShortDate(DateTime d, AppLocale locale) {
    final String dd = d.day.toString().padLeft(2, '0');
    final String mm = d.month.toString().padLeft(2, '0');
    final String yyyy = d.year.toString();
    return PaisaFormatter.toLocalizedDigits('$dd/$mm/$yyyy', locale);
  }

  String _fmtVori(double v, AppLocale locale) {
    final String s =
        v == v.roundToDouble() ? v.toInt().toString() : v.toStringAsFixed(2);
    return PaisaFormatter.toLocalizedDigits(s, locale);
  }

  Future<void> _exportPdf({
    required ZakatSummary summary,
    required String familyName,
    required String currencySymbol,
    required AppLocale locale,
  }) async {
    if (_isExportingPdf) return;
    setState(() => _isExportingPdf = true);
    try {
      final String filename = 'zakat_statement_${summary.config.year}.pdf';
      if (kIsWeb) {
        final String html = ZakatPdfBuilder.generateHtml(
          summary,
          familyName: familyName,
          currencySymbol: currencySymbol,
          locale: locale,
          fonts: await FormalPdfFonts.load(),
        );
        await printHtmlDocument(Future<String>.value(html));
        return;
      }
      final Uint8List pdfBytes = await ZakatPdfBuilder.generatePdfBytes(
        summary,
        familyName: familyName,
        currencySymbol: currencySymbol,
        locale: locale,
      );
      if (!mounted) return;
      await Printing.layoutPdf(
        name: filename,
        format: PdfPageFormat.a4,
        onLayout: (PdfPageFormat _) async => pdfBytes,
      );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              locale == AppLocale.bn
                  ? 'যাকাত PDF তৈরি করা যায়নি।'
                  : 'Unable to generate Zakat PDF.',
            ),
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isExportingPdf = false);
      }
    }
  }

  Future<void> _openMetalsAndRatesSheet(
    ZakatConfig config,
    String symbol,
    AppLocale locale,
  ) async {
    final bool bn = locale == AppLocale.bn;
    final TextEditingController goldVoriCtrl = TextEditingController(
      text: config.goldVori > 0 ? config.goldVori.toString() : '',
    );
    final TextEditingController silverVoriCtrl = TextEditingController(
      text: config.silverVori > 0 ? config.silverVori.toString() : '',
    );
    final TextEditingController goldRateCtrl = TextEditingController(
      text: (config.goldRatePerVoriPaisa ~/ 100).toString(),
    );
    final TextEditingController silverRateCtrl = TextEditingController(
      text: (config.silverRatePerVoriPaisa ~/ 100).toString(),
    );
    final TextEditingController businessCtrl = TextEditingController(
      text: config.businessInventoryPaisa > 0
          ? (config.businessInventoryPaisa ~/ 100).toString()
          : '',
    );

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.cardWhite,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (BuildContext ctx) {
        final MediaQueryData mq = MediaQuery.of(ctx);
        final double bottomInset =
            (mq.viewInsets.bottom > 0 ? mq.viewInsets.bottom : mq.viewPadding.bottom) +
                18;

        return SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(20, 16, 20, bottomInset),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: AppColors.borderSubtle,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                Row(
                  children: <Widget>[
                    const Text('🪙', style: TextStyle(fontSize: AppText.heading)),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        bn
                            ? 'স্বর্ণ, রূপা ও বাজারদর (ভরি)'
                            : 'Gold, Silver & Market Rates (Vori)',
                        style: TextStyle(
                          fontSize: AppText.title,
                          fontWeight: FontWeight.w800,
                          color: AppColors.textPrimary,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  bn
                      ? 'পরিবারের গহনা বা ব্যবসায়িক পণ্য থাকলে এখানে যোগ করুন এবং বাজারদর আপডেট করুন।'
                      : 'Add family gold/silver jewelry (in vori) or business inventory and adjust market rates.',
                  style: TextStyle(
                    fontSize: AppText.label,
                    color: AppColors.textSecondary,
                  ),
                ),
                const SizedBox(height: 16),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: TextField(
                        key: const Key('zakat_gold_vori_input'),
                        controller: goldVoriCtrl,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        decoration: InputDecoration(
                          labelText: bn ? 'স্বর্ণ (ভরি)' : 'Gold (vori)',
                          hintText: '0',
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: TextField(
                        key: const Key('zakat_gold_rate_input'),
                        controller: goldRateCtrl,
                        keyboardType: TextInputType.number,
                        decoration: InputDecoration(
                          labelText:
                              bn ? 'স্বর্ণের দর ($symbol/ভরি)' : 'Gold Rate ($symbol/vori)',
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: TextField(
                        key: const Key('zakat_silver_vori_input'),
                        controller: silverVoriCtrl,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        decoration: InputDecoration(
                          labelText: bn ? 'রূপা (ভরি)' : 'Silver (vori)',
                          hintText: '0',
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: TextField(
                        key: const Key('zakat_silver_rate_input'),
                        controller: silverRateCtrl,
                        keyboardType: TextInputType.number,
                        decoration: InputDecoration(
                          labelText: bn
                              ? 'রূপার দর ($symbol/ভরি)'
                              : 'Silver Rate ($symbol/vori)',
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                TextField(
                  key: const Key('zakat_business_inventory_input'),
                  controller: businessCtrl,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(
                    labelText: bn
                        ? 'ব্যবসায়িক পণ্য / অন্যান্য নগদ ($symbol)'
                        : 'Business Inventory / Other Cash ($symbol)',
                    hintText: '0',
                  ),
                ),
                const SizedBox(height: 18),
                ElevatedButton(
                  key: const Key('zakat_save_metals_btn'),
                  onPressed: () async {
                    final double goldVori = double.tryParse(
                          PaisaFormatter.toLocalizedDigits(
                            goldVoriCtrl.text.trim(),
                            AppLocale.en,
                          ),
                        ) ??
                        0.0;
                    final double silverVori = double.tryParse(
                          PaisaFormatter.toLocalizedDigits(
                            silverVoriCtrl.text.trim(),
                            AppLocale.en,
                          ),
                        ) ??
                        0.0;
                    final int goldRatePaisa =
                        PaisaFormatter.parseToPaisa(goldRateCtrl.text) ??
                            config.goldRatePerVoriPaisa;
                    final int silverRatePaisa =
                        PaisaFormatter.parseToPaisa(silverRateCtrl.text) ??
                            config.silverRatePerVoriPaisa;
                    final int businessPaisa =
                        PaisaFormatter.parseToPaisa(businessCtrl.text) ?? 0;

                    await ref
                        .read(zakatConfigProvider.notifier)
                        .updateMetalsAndExtra(
                          goldVori: goldVori < 0 ? 0 : goldVori,
                          silverVori: silverVori < 0 ? 0 : silverVori,
                          goldRatePerVoriPaisa:
                              goldRatePaisa > 0 ? goldRatePaisa : config.goldRatePerVoriPaisa,
                          silverRatePerVoriPaisa: silverRatePaisa > 0
                              ? silverRatePaisa
                              : config.silverRatePerVoriPaisa,
                          businessInventoryPaisa: businessPaisa,
                        );
                    if (ctx.mounted) Navigator.of(ctx).pop();
                  },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.brandFill,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  child: Text(
                    bn ? 'সংরক্ষণ করুন' : 'Save Values',
                    style: const TextStyle(
                      fontSize: AppText.title,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );

    goldVoriCtrl.dispose();
    silverVoriCtrl.dispose();
    goldRateCtrl.dispose();
    silverRateCtrl.dispose();
    businessCtrl.dispose();
  }

  Future<void> _openPayZakatSheet({
    required ZakatSummary summary,
    required FamilyLedgerMetadata meta,
    required ActiveFamilyContext membership,
    required AppLocale locale,
  }) async {
    final bool bn = locale == AppLocale.bn;
    final String symbol = membership.family.currencySymbol;

    final List<FamilyAccount> fundingAccounts = filterAllowedSourceAccounts(
      meta.accounts,
      membership.member,
    ).where((FamilyAccount a) => a.accountType == AccountType.asset).toList();

    final List<FamilyAccount> expenseCategories = meta.accounts
        .where(
          (FamilyAccount a) =>
              !a.isArchived &&
              !a.isSystem &&
              a.accountType == AccountType.expense,
        )
        .toList();

    // Auto-select a Zakat / Charity / Donation category if present.
    FamilyAccount? selectedCategory;
    for (final FamilyAccount cat in expenseCategories) {
      final String lower = cat.name.toLowerCase();
      if (lower.contains('যাকাত') ||
          lower.contains('জাকাত') ||
          lower.contains('zakat') ||
          lower.contains('দান') ||
          lower.contains('সদকা') ||
          lower.contains('charity') ||
          lower.contains('donation')) {
        selectedCategory = cat;
        break;
      }
    }
    selectedCategory ??=
        expenseCategories.isNotEmpty ? expenseCategories.first : null;

    FamilyAccount? selectedFunding =
        fundingAccounts.isNotEmpty ? fundingAccounts.first : null;

    final int defaultPaisa = summary.remainingPaisa > 0
        ? summary.remainingPaisa
        : summary.zakatPayablePaisa;
    final TextEditingController amountCtrl = TextEditingController(
      text: defaultPaisa > 0 ? (defaultPaisa / 100).toStringAsFixed(0) : '',
    );
    final TextEditingController recipientCtrl = TextEditingController();
    bool postToLedger =
        selectedFunding != null && selectedCategory != null;
    bool isSaving = false;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.cardWhite,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (BuildContext ctx) {
        return StatefulBuilder(
          builder: (BuildContext ctx, StateSetter setModalState) {
            final MediaQueryData mq = MediaQuery.of(ctx);
            final double bottomInset = (mq.viewInsets.bottom > 0
                    ? mq.viewInsets.bottom
                    : mq.viewPadding.bottom) +
                18;

            return SafeArea(
              top: false,
              child: SingleChildScrollView(
                padding: EdgeInsets.fromLTRB(20, 16, 20, bottomInset),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Center(
                      child: Container(
                        width: 40,
                        height: 4,
                        decoration: BoxDecoration(
                          color: AppColors.borderSubtle,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Text(
                      bn ? '🌙 যাকাত পরিশোধ রেকর্ড করুন' : '🌙 Record Zakat Payment',
                      style: TextStyle(
                        fontSize: AppText.title,
                        fontWeight: FontWeight.w800,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 14),
                    TextField(
                      key: const Key('zakat_pay_amount_input'),
                      controller: amountCtrl,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: InputDecoration(
                        labelText: bn ? 'পরিমাণ ($symbol)' : 'Amount ($symbol)',
                        hintText: '0',
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      key: const Key('zakat_pay_recipient_input'),
                      controller: recipientCtrl,
                      decoration: InputDecoration(
                        labelText: bn
                            ? 'প্রাপক / বিবরণ (যেমন: এতিমখানা, গরিব আত্মীয়)'
                            : 'Recipient / Note (e.g., Orphanage, Relative)',
                      ),
                    ),
                    if (fundingAccounts.isNotEmpty &&
                        expenseCategories.isNotEmpty) ...<Widget>[
                      const SizedBox(height: 12),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(
                          bn
                              ? 'লেজারে খরচ হিসেবে এন্ট্রি দিন'
                              : 'Also record as expense in Ledger',
                          style: const TextStyle(
                            fontSize: AppText.body,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        subtitle: Text(
                          bn
                              ? 'আপনার নির্বাচিত অ্যাকাউন্ট থেকে টাকা স্বয়ংক্রিয়ভাবে বিয়োগ হবে'
                              : 'Automatically deducts balance from the selected account',
                          style: const TextStyle(fontSize: AppText.small),
                        ),
                        value: postToLedger,
                        activeThumbColor: AppColors.indigoStart,
                        onChanged: (bool v) =>
                            setModalState(() => postToLedger = v),
                      ),
                      if (postToLedger) ...<Widget>[
                        const SizedBox(height: 8),
                        DropdownButtonFormField<FamilyAccount>(
                          initialValue: selectedFunding,
                          isExpanded: true,
                          decoration: InputDecoration(
                            labelText:
                                bn ? 'যে অ্যাকাউন্ট থেকে' : 'Pay From Account',
                          ),
                          items: fundingAccounts
                              .map(
                                (FamilyAccount a) =>
                                    DropdownMenuItem<FamilyAccount>(
                                  value: a,
                                  child: Text(
                                    '${a.name} (${_fmt(a.balancePaisa, symbol, locale)})',
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              )
                              .toList(),
                          onChanged: (FamilyAccount? a) =>
                              setModalState(() => selectedFunding = a),
                        ),
                        const SizedBox(height: 10),
                        DropdownButtonFormField<FamilyAccount>(
                          initialValue: selectedCategory,
                          isExpanded: true,
                          decoration: InputDecoration(
                            labelText: bn ? 'খরচের খাত' : 'Expense Category',
                          ),
                          items: expenseCategories
                              .map(
                                (FamilyAccount c) =>
                                    DropdownMenuItem<FamilyAccount>(
                                  value: c,
                                  child: Text(
                                    c.name,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              )
                              .toList(),
                          onChanged: (FamilyAccount? c) =>
                              setModalState(() => selectedCategory = c),
                        ),
                      ],
                    ],
                    const SizedBox(height: 18),
                    ElevatedButton(
                      key: const Key('zakat_confirm_pay_btn'),
                      onPressed: isSaving
                          ? null
                          : () async {
                              final int? paisa = PaisaFormatter.parseToPaisa(
                                amountCtrl.text,
                              );
                              if (paisa == null || paisa <= 0) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text(
                                      bn
                                          ? 'সঠিক পরিমাণ লিখুন।'
                                          : 'Enter a valid amount.',
                                    ),
                                  ),
                                );
                                return;
                              }

                              setModalState(() => isSaving = true);
                              String? postedEntryId;
                              final String recipient =
                                  recipientCtrl.text.trim();
                              final DateTime now = DateTime.now();

                              try {
                                if (postToLedger &&
                                    selectedFunding != null &&
                                    selectedCategory != null) {
                                  final String desc = recipient.isEmpty
                                      ? (bn
                                          ? 'যাকাত পরিশোধ (${summary.config.year})'
                                          : 'Zakat Payment (${summary.config.year})')
                                      : (bn
                                          ? 'যাকাত: $recipient'
                                          : 'Zakat: $recipient');
                                  postedEntryId = await ref
                                      .read(transactionsRepositoryProvider)
                                      .postTransaction(
                                        PostTransactionRequest(
                                          familyId: membership.family.id,
                                          clientTxId: const Uuid().v4(),
                                          entryDate: now,
                                          txKind: TxKind.expense,
                                          amountPaisa: paisa,
                                          fromAccountId: selectedFunding!.id,
                                          toAccountId: selectedCategory!.id,
                                          description: desc,
                                          attributedMemberId:
                                              membership.member.id,
                                        ),
                                      );
                                  ref.invalidate(familyLedgerMetadataProvider);
                                  ref.invalidate(transactionsListProvider);
                                  ref.invalidate(dashboardSummaryProvider);
                                  ref.invalidate(monthlyReportProvider);
                                }

                                await ref
                                    .read(zakatConfigProvider.notifier)
                                    .addPayment(
                                      ZakatPaymentRecord(
                                        id: const Uuid().v4(),
                                        amountPaisa: paisa,
                                        paidDate: now,
                                        recipient: recipient.isEmpty
                                            ? (bn
                                                ? 'যাকাত পরিশোধ'
                                                : 'Zakat Payment')
                                            : recipient,
                                        accountName: postToLedger
                                            ? (selectedFunding?.name ?? '')
                                            : '',
                                        entryId: postedEntryId,
                                      ),
                                    );

                                if (ctx.mounted) Navigator.of(ctx).pop();
                                if (mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                      content: Text(
                                        bn
                                            ? '✓ যাকাত পরিশোধ সফলভাবে সংরক্ষিত হয়েছে!'
                                            : '✓ Zakat payment recorded successfully!',
                                      ),
                                    ),
                                  );
                                }
                              } catch (e) {
                                setModalState(() => isSaving = false);
                                if (mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(content: Text(e.toString())),
                                  );
                                }
                              }
                            },
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.brandFill,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      child: isSaving
                          ? const SizedBox(
                              height: 18,
                              width: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : Text(
                              bn ? '✓ যাকাত পরিশোধ নিশ্চিত করুন' : '✓ Confirm Zakat Payment',
                              style: const TextStyle(
                                fontSize: AppText.title,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );

    amountCtrl.dispose();
    recipientCtrl.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final AppLocale locale = ref.watch(appLocaleProvider);
    final bool bn = locale == AppLocale.bn;
    final int selectedYear = ref.watch(zakatYearProvider);
    final AsyncValue<ActiveFamilyContext?> membershipAsync =
        ref.watch(currentMembershipProvider);
    final AsyncValue<FamilyLedgerMetadata> metaAsync =
        ref.watch(familyLedgerMetadataProvider);
    final AsyncValue<ZakatConfig> configAsync = ref.watch(zakatConfigProvider);
    final WealthPortfolio wealthPortfolio =
        ref.watch(wealthPortfolioProvider).value ?? const WealthPortfolio();

    final ActiveFamilyContext? membership = membershipAsync.value;
    final String symbol = membership?.family.currencySymbol ?? '৳';
    final String familyName = membership?.family.name ?? 'Family Finance';

    final ZakatConfig rawConfig =
        configAsync.value ?? ZakatConfig(year: selectedYear);
    // Auto-sync per-vori Gold/Silver Nisab rates from tracked Wealth Vault items
    // when the user hasn't manually overridden them in Zakat Rates.
    int effectiveGoldRate = rawConfig.goldRatePerVoriPaisa;
    int effectiveSilverRate = rawConfig.silverRatePerVoriPaisa;
    if (effectiveGoldRate == kDefaultGoldRatePerVoriPaisa) {
      for (final PreciousMetalItem m in wealthPortfolio.preciousMetals) {
        if (m.metalType == MetalType.gold && m.currentRatePerVoriPaisa > 0) {
          effectiveGoldRate = m.currentRatePerVoriPaisa;
          break;
        }
      }
    }
    if (effectiveSilverRate == kDefaultSilverRatePerVoriPaisa) {
      for (final PreciousMetalItem m in wealthPortfolio.preciousMetals) {
        if (m.metalType == MetalType.silver && m.currentRatePerVoriPaisa > 0) {
          effectiveSilverRate = m.currentRatePerVoriPaisa;
          break;
        }
      }
    }
    final ZakatConfig config = rawConfig.copyWith(
      goldRatePerVoriPaisa: effectiveGoldRate,
      silverRatePerVoriPaisa: effectiveSilverRate,
    );
    final FamilyLedgerMetadata? meta = metaAsync.value;
    final ZakatSummary? summary = meta == null
        ? null
        : ZakatSummary.calculate(
            accounts: meta.accounts,
            config: config,
            zakatableLandAccountIds: wealthPortfolio.zakatableLandAccountIds,
          );

    final MediaQueryData mq = MediaQuery.of(context);
    final double bottomBarPad = mq.viewPadding.bottom + 12;

    return Scaffold(
      backgroundColor: AppColors.canvasTop,
      appBar: AppBar(
        backgroundColor: AppColors.headerFill,
        systemOverlayStyle: SystemUiOverlayStyle.light,
        foregroundColor: Colors.white,
        elevation: 0,
        title: Text(
          bn ? '🌙 যাকাত ক্যালকুলেটর' : '🌙 Zakat Calculator',
          style: const TextStyle(fontSize: AppText.title, fontWeight: FontWeight.w800),
        ),
        actions: <Widget>[
          PopupMenuButton<int>(
            key: const Key('zakat_year_selector'),
            initialValue: selectedYear,
            onSelected: (int y) =>
                ref.read(zakatYearProvider.notifier).setYear(y),
            itemBuilder: (BuildContext _) {
              final int nowYear = DateTime.now().year;
              return List<int>.generate(5, (int i) => nowYear - 2 + i)
                  .map(
                    (int y) => PopupMenuItem<int>(
                      value: y,
                      child: Text(
                        PaisaFormatter.toLocalizedDigits(y.toString(), locale),
                      ),
                    ),
                  )
                  .toList();
            },
            child: Container(
              margin: const EdgeInsets.symmetric(vertical: 10),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.18),
                borderRadius: BorderRadius.circular(999),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Text(
                    PaisaFormatter.toLocalizedDigits(
                      selectedYear.toString(),
                      locale,
                    ),
                    style: const TextStyle(
                      fontSize: AppText.label,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                    ),
                  ),
                  const Icon(
                    Icons.arrow_drop_down_rounded,
                    color: Colors.white,
                    size: 18,
                  ),
                ],
              ),
            ),
          ),
          IconButton(
            key: const Key('zakat_appbar_pdf_btn'),
            tooltip: bn ? 'PDF রিপোর্ট' : 'PDF Report',
            onPressed: summary == null || _isExportingPdf
                ? null
                : () => _exportPdf(
                      summary: summary,
                      familyName: familyName,
                      currencySymbol: symbol,
                      locale: locale,
                    ),
            icon: _isExportingPdf
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Icon(Icons.picture_as_pdf_rounded),
          ),
        ],
      ),
      body: metaAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (Object err, StackTrace _) => Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text(
              bn
                  ? 'অ্যাকাউন্ট তথ্য লোড করা যায়নি।'
                  : 'Unable to load ledger accounts.',
              textAlign: TextAlign.center,
            ),
          ),
        ),
        data: (FamilyLedgerMetadata loadedMeta) {
          final ZakatSummary calc = ZakatSummary.calculate(
            accounts: loadedMeta.accounts,
            config: config,
            zakatableLandAccountIds: wealthPortfolio.zakatableLandAccountIds,
          );

          return Column(
            children: <Widget>[
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 20),
                  children: <Widget>[
                    // 1. Emerald-Gold Hero Card (Option 1 centerpiece)
                    _ZakatHeroCard(
                      summary: calc,
                      symbol: symbol,
                      locale: locale,
                    ),
                    const SizedBox(height: 12),

                    // 2. Compact Nisab Switcher + Rate Edit
                    _NisabSwitcherBar(
                      config: config,
                      symbol: symbol,
                      locale: locale,
                      onSelectStandard: (NisabStandard s) => ref
                          .read(zakatConfigProvider.notifier)
                          .setNisabStandard(s),
                      onEditRates: () =>
                          _openMetalsAndRatesSheet(config, symbol, locale),
                    ),
                    const SizedBox(height: 14),

                    // 3. Auto-Filled Asset & Liability Breakdown Card
                    Container(
                      decoration: BoxDecoration(
                        color: AppColors.cardWhite,
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(color: AppColors.borderSubtle),
                      ),
                      child: Column(
                        children: <Widget>[
                          _BreakdownGroupTile(
                            key: const Key('zakat_group_liquid'),
                            emoji: '🏦',
                            title: bn
                                ? 'ক্যাশ, ব্যাংক ও MFS'
                                : 'Cash, Bank & MFS',
                            amountText:
                                _fmt(calc.liquidTotalPaisa, symbol, locale),
                            amountColor: AppColors.incomeGreen,
                            accounts: calc.liquidAccounts,
                            excludedIds: config.excludedAccountIds,
                            expanded: _expandLiquid,
                            symbol: symbol,
                            locale: locale,
                            onToggleExpand: () => setState(
                              () => _expandLiquid = !_expandLiquid,
                            ),
                            onToggleAccount: (String id) => ref
                                .read(zakatConfigProvider.notifier)
                                .toggleAccountInclusion(id),
                          ),
                          Divider(height: 1, color: AppColors.borderSubtle),
                          _BreakdownGroupTile(
                            key: const Key('zakat_group_savings'),
                            emoji: '📈',
                            title: bn ? 'FDR / DPS সঞ্চয়' : 'FDR / DPS Savings',
                            amountText:
                                _fmt(calc.savingsTotalPaisa, symbol, locale),
                            amountColor: AppColors.incomeGreen,
                            accounts: calc.savingsAccounts,
                            excludedIds: config.excludedAccountIds,
                            expanded: _expandSavings,
                            symbol: symbol,
                            locale: locale,
                            onToggleExpand: () => setState(
                              () => _expandSavings = !_expandSavings,
                            ),
                            onToggleAccount: (String id) => ref
                                .read(zakatConfigProvider.notifier)
                                .toggleAccountInclusion(id),
                          ),
                          if (calc.receivableAccounts.isNotEmpty) ...<Widget>[
                            Divider(
                              height: 1,
                              color: AppColors.borderSubtle,
                            ),
                            _BreakdownGroupTile(
                              key: const Key('zakat_group_receivables'),
                              emoji: '🤝',
                              title: bn ? 'পাওনা (Receivable)' : 'Receivables',
                              amountText: _fmt(
                                calc.receivablesTotalPaisa,
                                symbol,
                                locale,
                              ),
                              amountColor: AppColors.incomeGreen,
                              accounts: calc.receivableAccounts,
                              excludedIds: config.excludedAccountIds,
                              expanded: _expandReceivables,
                              symbol: symbol,
                              locale: locale,
                              onToggleExpand: () => setState(
                                () => _expandReceivables = !_expandReceivables,
                              ),
                              onToggleAccount: (String id) => ref
                                  .read(zakatConfigProvider.notifier)
                                  .toggleAccountInclusion(id),
                            ),
                          ],
                          if (calc.preciousMetalAccounts.isNotEmpty) ...<Widget>[
                            Divider(
                              height: 1,
                              color: AppColors.borderSubtle,
                            ),
                            _BreakdownGroupTile(
                              key: const Key('zakat_group_tracked_metals'),
                              emoji: '🪙',
                              title: bn
                                  ? 'অ্যাসেট: স্বর্ণ ও রূপা'
                                  : 'Assets: Gold & Silver',
                              amountText: _fmt(
                                calc.trackedMetalsTotalPaisa,
                                symbol,
                                locale,
                              ),
                              amountColor: AppColors.warningText,
                              accounts: calc.preciousMetalAccounts,
                              excludedIds: config.excludedAccountIds,
                              expanded: _expandTrackedMetals,
                              symbol: symbol,
                              locale: locale,
                              onToggleExpand: () => setState(
                                () => _expandTrackedMetals =
                                    !_expandTrackedMetals,
                              ),
                              onToggleAccount: (String id) => ref
                                  .read(zakatConfigProvider.notifier)
                                  .toggleAccountInclusion(id),
                            ),
                          ],
                          if (calc.zakatableLandAccounts.isNotEmpty) ...<Widget>[
                            Divider(
                              height: 1,
                              color: AppColors.borderSubtle,
                            ),
                            _BreakdownGroupTile(
                              key: const Key('zakat_group_zakatable_land'),
                              emoji: '🏞️',
                              title: bn
                                  ? 'বিক্রির জমি (যাকাতযোগ্য)'
                                  : 'Resale Land (Zakatable)',
                              amountText: _fmt(
                                calc.zakatableLandTotalPaisa,
                                symbol,
                                locale,
                              ),
                              amountColor: AppColors.incomeGreen,
                              accounts: calc.zakatableLandAccounts,
                              excludedIds: config.excludedAccountIds,
                              expanded: _expandZakatableLand,
                              symbol: symbol,
                              locale: locale,
                              onToggleExpand: () => setState(
                                () => _expandZakatableLand =
                                    !_expandZakatableLand,
                              ),
                              onToggleAccount: (String id) => ref
                                  .read(zakatConfigProvider.notifier)
                                  .toggleAccountInclusion(id),
                            ),
                          ],
                          Divider(height: 1, color: AppColors.borderSubtle),
                          // Gold, Silver & Business Inventory Row
                          InkWell(
                            key: const Key('zakat_metals_row'),
                            onTap: () => _openMetalsAndRatesSheet(
                              config,
                              symbol,
                              locale,
                            ),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 13,
                              ),
                              child: Row(
                                children: <Widget>[
                                  const Text('🪙', style: TextStyle(fontSize: AppText.title)),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: <Widget>[
                                        Text(
                                          bn
                                              ? 'অতিরিক্ত স্বর্ণ/রূপা ও ব্যবসায়িক পণ্য'
                                              : 'Extra Gold/Silver & Business Stock',
                                          style: TextStyle(
                                            fontSize: AppText.body,
                                            fontWeight: FontWeight.w700,
                                            color: AppColors.textPrimary,
                                          ),
                                        ),
                                        if (config.goldVori > 0 ||
                                            config.silverVori > 0 ||
                                            config.businessInventoryPaisa > 0)
                                          Text(
                                            <String>[
                                              if (config.goldVori > 0)
                                                bn
                                                    ? 'স্বর্ণ ${_fmtVori(config.goldVori, locale)} ভরি'
                                                    : 'Gold ${_fmtVori(config.goldVori, locale)} vori',
                                              if (config.silverVori > 0)
                                                bn
                                                    ? 'রূপা ${_fmtVori(config.silverVori, locale)} ভরি'
                                                    : 'Silver ${_fmtVori(config.silverVori, locale)} vori',
                                              if (config.businessInventoryPaisa > 0)
                                                bn ? 'ব্যবসায়িক পণ্য' : 'Inventory',
                                            ].join(' · '),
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
                                    (calc.preciousMetalsTotalPaisa +
                                                calc.businessInventoryPaisa) >
                                            0
                                        ? _fmt(
                                            calc.preciousMetalsTotalPaisa +
                                                calc.businessInventoryPaisa,
                                            symbol,
                                            locale,
                                          )
                                        : (bn ? '+ যোগ করুন' : '+ Add'),
                                    style: TextStyle(
                                      fontSize: AppText.body,
                                      fontWeight: FontWeight.w800,
                                      color: AppColors.indigoStart,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          Divider(height: 1, color: AppColors.borderSubtle),
                          _BreakdownGroupTile(
                            key: const Key('zakat_group_liabilities'),
                            emoji: '💳',
                            title: bn
                                ? 'বাদ: কার্ড, ঋণ ও দায়'
                                : 'Less: Cards, Loans & Dues',
                            amountText:
                                '-${_fmt(calc.totalDeductibleLiabilitiesPaisa, symbol, locale)}',
                            amountColor: AppColors.expenseRed,
                            accounts: calc.liabilityAccounts,
                            excludedIds: config.excludedAccountIds,
                            expanded: _expandLiabilities,
                            symbol: symbol,
                            locale: locale,
                            onToggleExpand: () => setState(
                              () => _expandLiabilities = !_expandLiabilities,
                            ),
                            onToggleAccount: (String id) => ref
                                .read(zakatConfigProvider.notifier)
                                .toggleAccountInclusion(id),
                          ),
                        ],
                      ),
                    ),

                    if (calc.fixedAssetCount > 0) ...<Widget>[
                      const SizedBox(height: 10),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 9,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.tealSoft,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: AppColors.tealLine),
                        ),
                        child: Row(
                          children: <Widget>[
                            Icon(
                              Icons.info_outline_rounded,
                              size: 16,
                              color: AppColors.indigoStart,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                bn
                                    ? 'আপনার ${PaisaFormatter.toLocalizedDigits(calc.fixedAssetCount.toString(), locale)}টি স্থায়ী সম্পদ (বাড়ি/গাড়ি) স্বয়ংক্রিয়ভাবে যাকাতের বাইরে রাখা হয়েছে।'
                                    : '${calc.fixedAssetCount} fixed asset(s) (home/car) are automatically excluded from Zakat.',
                                style: TextStyle(
                                  fontSize: AppText.small,
                                  color: AppColors.indigoStart,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],

                    // 4. Recorded Payments Section
                    if (config.payments.isNotEmpty) ...<Widget>[
                      const SizedBox(height: 16),
                      Text(
                        bn
                            ? 'পরিশোধিত যাকাত (${PaisaFormatter.toLocalizedDigits(config.payments.length.toString(), locale)}টি)'
                            : 'Recorded Payments (${config.payments.length})',
                        style: TextStyle(
                          fontSize: AppText.body,
                          fontWeight: FontWeight.w800,
                          color: AppColors.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Container(
                        decoration: BoxDecoration(
                          color: AppColors.cardWhite,
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: AppColors.borderSubtle),
                        ),
                        child: Column(
                          children: <Widget>[
                            for (int i = 0; i < config.payments.length; i++)
                              ...<Widget>[
                                if (i > 0)
                                  Divider(
                                    height: 1,
                                    color: AppColors.borderSubtle,
                                  ),
                                Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 14,
                                    vertical: 10,
                                  ),
                                  child: Row(
                                    children: <Widget>[
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: <Widget>[
                                            Text(
                                              config.payments[i].recipient,
                                              style: TextStyle(
                                                fontSize: AppText.body,
                                                fontWeight: FontWeight.w700,
                                                color: AppColors.textPrimary,
                                              ),
                                            ),
                                            const SizedBox(height: 2),
                                            Text(
                                              <String>[
                                                _fmtShortDate(
                                                  config.payments[i].paidDate,
                                                  locale,
                                                ),
                                                if (config.payments[i]
                                                    .accountName.isNotEmpty)
                                                  config
                                                      .payments[i].accountName,
                                              ].join(' · '),
                                              style: TextStyle(
                                                fontSize: AppText.small,
                                                color: AppColors.textSecondary,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      Text(
                                        _fmt(
                                          config.payments[i].amountPaisa,
                                          symbol,
                                          locale,
                                        ),
                                        style: TextStyle(
                                          fontSize: AppText.body,
                                          fontWeight: FontWeight.w800,
                                          color: AppColors.incomeGreen,
                                        ),
                                      ),
                                      const SizedBox(width: 4),
                                      IconButton(
                                        visualDensity: VisualDensity.compact,
                                        icon: Icon(
                                          Icons.close_rounded,
                                          size: 18,
                                          color: AppColors.textSecondary,
                                        ),
                                        onPressed: () => ref
                                            .read(zakatConfigProvider.notifier)
                                            .removePayment(
                                              config.payments[i].id,
                                            ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),

              // 5. Sticky Bottom Action Row (Option 1: PDF Report + Pay Zakat)
              Container(
                padding: EdgeInsets.fromLTRB(16, 10, 16, bottomBarPad),
                decoration: BoxDecoration(
                  color: AppColors.cardWhite,
                  border: Border(
                    top: BorderSide(color: AppColors.borderSubtle),
                  ),
                ),
                child: Row(
                  children: <Widget>[
                    Expanded(
                      flex: 2,
                      child: OutlinedButton.icon(
                        key: const Key('zakat_pdf_btn'),
                        onPressed: _isExportingPdf
                            ? null
                            : () => _exportPdf(
                                  summary: calc,
                                  familyName: familyName,
                                  currencySymbol: symbol,
                                  locale: locale,
                                ),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: AppColors.textPrimary,
                          side: BorderSide(color: AppColors.borderSubtle),
                          padding: const EdgeInsets.symmetric(vertical: 13),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(13),
                          ),
                        ),
                        icon: const Icon(Icons.picture_as_pdf_rounded, size: 18),
                        label: Text(
                          bn ? 'PDF রিপোর্ট' : 'PDF Report',
                          style: const TextStyle(
                            fontSize: AppText.label,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      flex: 3,
                      child: ElevatedButton.icon(
                        key: const Key('zakat_pay_btn'),
                        onPressed: membership == null
                            ? null
                            : () => _openPayZakatSheet(
                                  summary: calc,
                                  meta: loadedMeta,
                                  membership: membership,
                                  locale: locale,
                                ),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.brandFill,
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 13),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(13),
                          ),
                        ),
                        icon: const Icon(Icons.check_circle_rounded, size: 18),
                        label: Text(
                          bn ? 'যাকাত পে করুন' : 'Pay Zakat',
                          style: const TextStyle(
                            fontSize: AppText.body,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _ZakatHeroCard extends StatelessWidget {
  const _ZakatHeroCard({
    required this.summary,
    required this.symbol,
    required this.locale,
  });

  final ZakatSummary summary;
  final String symbol;
  final AppLocale locale;

  @override
  Widget build(BuildContext context) {
    final bool bn = locale == AppLocale.bn;
    final String nisabBasis = summary.config.nisabStandard == NisabStandard.silver
        ? (bn ? 'রূপার নিসাব' : 'Silver Nisab')
        : (bn ? 'স্বর্ণের নিসাব' : 'Gold Nisab');

    return Container(
      key: const Key('zakat_hero_card'),
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[
            AppColors.heroDeep,
            AppColors.heroStart,
            AppColors.heroTint(const Color(0xFFB45309)),
          ],
          stops: <double>[0.0, 0.62, 1.0],
        ),
        borderRadius: BorderRadius.circular(20),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: (AppColors.dark ? Colors.black : const Color(0xFF064E3B)).withValues(alpha: 0.25),
            blurRadius: 18,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  bn ? 'প্রদেয় যাকাত (২.৫%)' : 'Zakat Payable (2.5%)',
                  style: TextStyle(
                    fontSize: AppText.label,
                    fontWeight: FontWeight.w600,
                    color: Colors.white.withValues(alpha: 0.92),
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.2),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  summary.isZakatDue
                      ? (bn ? '✓ নিসাব পূর্ণ' : '✓ Above Nisab')
                      : (bn ? 'নিসাব পূর্ণ হয়নি' : 'Below Nisab'),
                  style: const TextStyle(
                    fontSize: AppText.caption,
                    fontWeight: FontWeight.w800,
                    color: Colors.white,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            PaisaFormatter.format(
              summary.zakatPayablePaisa,
              symbol: symbol,
              locale: locale,
            ),
            key: const Key('zakat_payable_amount'),
            style: const TextStyle(
              fontSize: AppText.display,
              fontWeight: FontWeight.w800,
              color: Color(0xFFFDE68A),
              height: 1.1,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            bn
                ? 'নিট যাকাতযোগ্য সম্পদ: ${PaisaFormatter.format(summary.netZakatableWealthPaisa, symbol: symbol, locale: locale)} · $nisabBasis (${PaisaFormatter.format(summary.nisabThresholdPaisa, symbol: symbol, locale: locale)})'
                : 'Net Zakatable Wealth: ${PaisaFormatter.format(summary.netZakatableWealthPaisa, symbol: symbol, locale: locale)} · $nisabBasis (${PaisaFormatter.format(summary.nisabThresholdPaisa, symbol: symbol, locale: locale)})',
            style: TextStyle(
              fontSize: AppText.small,
              color: Colors.white.withValues(alpha: 0.9),
            ),
          ),
          const SizedBox(height: 12),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: LinearProgressIndicator(
              value: summary.paidProgress,
              minHeight: 6,
              backgroundColor: Colors.white.withValues(alpha: 0.22),
              valueColor: const AlwaysStoppedAnimation<Color>(Color(0xFFFDE68A)),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  bn
                      ? 'পরিশোধিত: ${PaisaFormatter.format(summary.paidPaisa, symbol: symbol, locale: locale)}'
                      : 'Paid: ${PaisaFormatter.format(summary.paidPaisa, symbol: symbol, locale: locale)}',
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: AppText.small,
                    fontWeight: FontWeight.w600,
                    color: Colors.white.withValues(alpha: 0.94),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  bn
                      ? 'বাকি: ${PaisaFormatter.format(summary.remainingPaisa, symbol: symbol, locale: locale)}'
                      : 'Remaining: ${PaisaFormatter.format(summary.remainingPaisa, symbol: symbol, locale: locale)}',
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.end,
                  style: const TextStyle(
                    fontSize: AppText.small,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFFFDE68A),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _NisabSwitcherBar extends StatelessWidget {
  const _NisabSwitcherBar({
    required this.config,
    required this.symbol,
    required this.locale,
    required this.onSelectStandard,
    required this.onEditRates,
  });

  final ZakatConfig config;
  final String symbol;
  final AppLocale locale;
  final ValueChanged<NisabStandard> onSelectStandard;
  final VoidCallback onEditRates;

  @override
  Widget build(BuildContext context) {
    final bool bn = locale == AppLocale.bn;
    final bool isSilver = config.nisabStandard == NisabStandard.silver;

    final int silverNisabPaisa =
        (kSilverNisabVori * config.silverRatePerVoriPaisa).round();
    final int goldNisabPaisa =
        (kGoldNisabVori * config.goldRatePerVoriPaisa).round();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.only(left: 2, bottom: 6),
          child: Text(
            bn
                ? 'নিসাবের মানদণ্ড (যাকাত ফরজের ন্যূনতম সীমা)'
                : 'Nisab Standard (Minimum Zakat Threshold)',
            style: TextStyle(
              fontSize: AppText.small,
              fontWeight: FontWeight.w700,
              color: AppColors.textSecondary,
            ),
          ),
        ),
        Row(
          children: <Widget>[
            Expanded(
              child: Container(
                padding: const EdgeInsets.all(3),
                decoration: BoxDecoration(
                  color: AppColors.borderSubtle,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  children: <Widget>[
                    Expanded(
                      child: GestureDetector(
                        key: const Key('zakat_nisab_silver_tab'),
                        onTap: () => onSelectStandard(NisabStandard.silver),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            vertical: 7,
                            horizontal: 4,
                          ),
                          decoration: BoxDecoration(
                            color: isSilver ? AppColors.cardWhite : Colors.transparent,
                            borderRadius: BorderRadius.circular(9),
                          ),
                          child: Column(
                            children: <Widget>[
                              Text(
                                bn ? 'রূপার নিসাব (৫২.৫ ভরি)' : 'Silver (52.5v)',
                                textAlign: TextAlign.center,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: AppText.caption,
                                  fontWeight: FontWeight.w800,
                                  color: isSilver
                                      ? AppColors.indigoStart
                                      : AppColors.textSecondary,
                                ),
                              ),
                              const SizedBox(height: 1),
                              Text(
                                PaisaFormatter.format(
                                  silverNisabPaisa,
                                  symbol: symbol,
                                  locale: locale,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: AppText.caption,
                                  fontWeight: FontWeight.w600,
                                  color: isSilver
                                      ? AppColors.indigoStart
                                      : AppColors.textSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    Expanded(
                      child: GestureDetector(
                        key: const Key('zakat_nisab_gold_tab'),
                        onTap: () => onSelectStandard(NisabStandard.gold),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            vertical: 7,
                            horizontal: 4,
                          ),
                          decoration: BoxDecoration(
                            color: !isSilver ? AppColors.cardWhite : Colors.transparent,
                            borderRadius: BorderRadius.circular(9),
                          ),
                          child: Column(
                            children: <Widget>[
                              Text(
                                bn ? 'স্বর্ণের নিসাব (৭.৫ ভরি)' : 'Gold (7.5v)',
                                textAlign: TextAlign.center,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: AppText.caption,
                                  fontWeight: FontWeight.w800,
                                  color: !isSilver
                                      ? AppColors.indigoStart
                                      : AppColors.textSecondary,
                                ),
                              ),
                              const SizedBox(height: 1),
                              Text(
                                PaisaFormatter.format(
                                  goldNisabPaisa,
                                  symbol: symbol,
                                  locale: locale,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: AppText.caption,
                                  fontWeight: FontWeight.w600,
                                  color: !isSilver
                                      ? AppColors.indigoStart
                                      : AppColors.textSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 8),
            InkWell(
              key: const Key('zakat_edit_rates_btn'),
              onTap: onEditRates,
              borderRadius: BorderRadius.circular(12),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 13),
                decoration: BoxDecoration(
                  color: AppColors.cardWhite,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppColors.borderSubtle),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Icon(
                      Icons.tune_rounded,
                      size: 16,
                      color: AppColors.indigoStart,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      bn ? 'দর' : 'Rates',
                      style: TextStyle(
                        fontSize: AppText.small,
                        fontWeight: FontWeight.w700,
                        color: AppColors.indigoStart,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _BreakdownGroupTile extends StatelessWidget {
  const _BreakdownGroupTile({
    super.key,
    required this.emoji,
    required this.title,
    required this.amountText,
    required this.amountColor,
    required this.accounts,
    required this.excludedIds,
    required this.expanded,
    required this.symbol,
    required this.locale,
    required this.onToggleExpand,
    required this.onToggleAccount,
  });

  final String emoji;
  final String title;
  final String amountText;
  final Color amountColor;
  final List<FamilyAccount> accounts;
  final Set<String> excludedIds;
  final bool expanded;
  final String symbol;
  final AppLocale locale;
  final VoidCallback onToggleExpand;
  final ValueChanged<String> onToggleAccount;

  @override
  Widget build(BuildContext context) {
    final bool bn = locale == AppLocale.bn;
    final int includedCount = accounts
        .where((FamilyAccount a) => !excludedIds.contains(a.id))
        .length;

    return Column(
      children: <Widget>[
        InkWell(
          onTap: accounts.isEmpty ? null : onToggleExpand,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
            child: Row(
              children: <Widget>[
                Text(emoji, style: const TextStyle(fontSize: AppText.title)),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        title,
                        style: TextStyle(
                          fontSize: AppText.body,
                          fontWeight: FontWeight.w700,
                          color: AppColors.textPrimary,
                        ),
                      ),
                      if (accounts.isNotEmpty)
                        Text(
                          bn
                              ? '${PaisaFormatter.toLocalizedDigits(includedCount.toString(), locale)}/${PaisaFormatter.toLocalizedDigits(accounts.length.toString(), locale)} অ্যাকাউন্ট অন্তর্ভুক্ত'
                              : '$includedCount/${accounts.length} account(s) included',
                          style: TextStyle(
                            fontSize: AppText.caption,
                            color: AppColors.textSecondary,
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  amountText,
                  style: TextStyle(
                    fontSize: AppText.body,
                    fontWeight: FontWeight.w800,
                    color: amountColor,
                  ),
                ),
                if (accounts.isNotEmpty) ...<Widget>[
                  const SizedBox(width: 4),
                  Icon(
                    expanded
                        ? Icons.keyboard_arrow_up_rounded
                        : Icons.keyboard_arrow_down_rounded,
                    size: 20,
                    color: AppColors.textSecondary,
                  ),
                ],
              ],
            ),
          ),
        ),
        if (expanded && accounts.isNotEmpty)
          Container(
            color: AppColors.surfaceMuted,
            padding: const EdgeInsets.fromLTRB(12, 4, 14, 8),
            child: Column(
              children: accounts.map((FamilyAccount acc) {
                final bool included = !excludedIds.contains(acc.id);
                return InkWell(
                  onTap: () => onToggleAccount(acc.id),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Row(
                      children: <Widget>[
                        SizedBox(
                          width: 24,
                          height: 24,
                          child: Checkbox(
                            value: included,
                            activeColor: AppColors.indigoStart,
                            onChanged: (_) => onToggleAccount(acc.id),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            acc.name,
                            style: TextStyle(
                              fontSize: AppText.label,
                              fontWeight: FontWeight.w600,
                              color: included
                                  ? AppColors.textPrimary
                                  : AppColors.textSecondary,
                              decoration: included
                                  ? TextDecoration.none
                                  : TextDecoration.lineThrough,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          PaisaFormatter.format(
                            acc.balancePaisa,
                            symbol: symbol,
                            locale: locale,
                          ),
                          style: TextStyle(
                            fontSize: AppText.label,
                            fontWeight: FontWeight.w700,
                            color: included
                                ? AppColors.textPrimary
                                : AppColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              }).toList(),
            ),
          ),
      ],
    );
  }
}
