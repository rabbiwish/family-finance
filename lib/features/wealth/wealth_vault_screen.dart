import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/models/accounting_models.dart';
import '../../core/money/paisa_formatter.dart';
import '../../core/supabase/supabase_client_provider.dart';
import '../../core/theme/app_theme.dart';
import '../onboarding/onboarding_repository.dart';
import '../transactions/transactions_repository.dart';
import 'wealth_models.dart';
import 'wealth_repository.dart';

/// Option 1 (Recommended — Unified Wealth Vault):
/// Emerald-Gold Summary Card + 2-Tab switcher (Gold/Silver | Land & Property),
/// BAJUS market rate revaluation, Bangladesh vori/ana/roti & katha/decimal units,
/// and 100% live sync with Net Worth and Auto Zakat Calculator.
class WealthVaultScreen extends ConsumerStatefulWidget {
  const WealthVaultScreen({super.key, this.initialTab = 0});

  final int initialTab;

  @override
  ConsumerState<WealthVaultScreen> createState() => _WealthVaultScreenState();
}

class _WealthVaultScreenState extends ConsumerState<WealthVaultScreen> {
  late int _tabIndex; // 0 = Gold & Silver, 1 = Land & Property

  @override
  void initState() {
    super.initState();
    _tabIndex = widget.initialTab.clamp(0, 1);
  }

  String _fmt(int paisa, String symbol, AppLocale locale) =>
      PaisaFormatter.format(paisa, symbol: symbol, locale: locale);

  String _fmtNum(double v, AppLocale locale) {
    final String s =
        v == v.roundToDouble() ? v.toInt().toString() : v.toStringAsFixed(2);
    return PaisaFormatter.toLocalizedDigits(s, locale);
  }

  Future<void> _openAddOrEditMetalSheet({
    PreciousMetalItem? existing,
    required ActiveFamilyContext membership,
    required FamilyLedgerMetadata? meta,
    required AppLocale locale,
  }) async {
    final bool bn = locale == AppLocale.bn;
    final String symbol = membership.family.currencySymbol;
    final TextEditingController nameCtrl =
        TextEditingController(text: existing?.name ?? '');
    final TextEditingController voriCtrl = TextEditingController(
      text: existing != null ? existing.weightVori.toString() : '',
    );
    final TextEditingController anaCtrl = TextEditingController();
    final TextEditingController rateCtrl = TextEditingController(
      text: existing != null && existing.currentRatePerVoriPaisa > 0
          ? (existing.currentRatePerVoriPaisa ~/ 100).toString()
          : '140000',
    );
    final TextEditingController ownerCtrl =
        TextEditingController(text: existing?.ownerName ?? '');
    final TextEditingController lockerCtrl =
        TextEditingController(text: existing?.storageLocation ?? '');
    final TextEditingController noteCtrl =
        TextEditingController(text: existing?.note ?? '');

    MetalType metalType = existing?.metalType ?? MetalType.gold;
    MetalKarat karat = existing?.karat ?? MetalKarat.k22;
    bool deductFromAccount = false;
    final List<FamilyAccount> fundingAccounts = meta == null
        ? const <FamilyAccount>[]
        : filterAllowedSourceAccounts(meta.accounts, membership.member)
            .where((FamilyAccount a) => a.accountType == AccountType.asset)
            .toList();
    FamilyAccount? selectedFunding =
        fundingAccounts.isNotEmpty ? fundingAccounts.first : null;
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

            final double parsedVori = double.tryParse(
                  PaisaFormatter.toLocalizedDigits(
                    voriCtrl.text.trim(),
                    AppLocale.en,
                  ),
                ) ??
                0;
            final double parsedAna = double.tryParse(
                  PaisaFormatter.toLocalizedDigits(
                    anaCtrl.text.trim(),
                    AppLocale.en,
                  ),
                ) ??
                0;
            final double totalVori = WealthUnits.voriAnaRotiToVori(
              vori: parsedVori < 0 ? 0 : parsedVori,
              ana: parsedAna < 0 ? 0 : parsedAna,
            );
            final int ratePaisa =
                PaisaFormatter.parseToPaisa(rateCtrl.text) ?? 0;
            final int estValuePaisa = (totalVori * ratePaisa).round();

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
                      existing == null
                          ? (bn ? '🪙 নতুন স্বর্ণ বা রূপা যোগ করুন' : '🪙 Add Gold or Silver')
                          : (bn ? '🪙 স্বর্ণ/রূপা এডিট করুন' : '🪙 Edit Gold/Silver'),
                      style: TextStyle(
                        fontSize: AppText.title,
                        fontWeight: FontWeight.w800,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 14),
                    // Gold vs Silver selector
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: ChoiceChip(
                            label: Text(bn ? '🪙 স্বর্ণ (Gold)' : '🪙 Gold'),
                            selected: metalType == MetalType.gold,
                            onSelected: (_) => setModalState(() {
                              metalType = MetalType.gold;
                              if (existing == null && rateCtrl.text == '2200') {
                                rateCtrl.text = '140000';
                              }
                            }),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: ChoiceChip(
                            label: Text(bn ? '⚪ রূপা (Silver)' : '⚪ Silver'),
                            selected: metalType == MetalType.silver,
                            onSelected: (_) => setModalState(() {
                              metalType = MetalType.silver;
                              if (existing == null &&
                                  rateCtrl.text == '140000') {
                                rateCtrl.text = '2200';
                              }
                            }),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      key: const Key('wealth_metal_name_input'),
                      controller: nameCtrl,
                      decoration: InputDecoration(
                        labelText: bn
                            ? 'নাম (যেমন: বিয়ের গলার হার, চুড়ি)'
                            : 'Name (e.g., Gold Necklace, Bangles)',
                      ),
                    ),
                    const SizedBox(height: 10),
                    DropdownButtonFormField<MetalKarat>(
                      initialValue: karat,
                      decoration: InputDecoration(
                        labelText: bn ? 'ক্যারেট / মান' : 'Karat / Purity',
                      ),
                      items: MetalKarat.values
                          .map(
                            (MetalKarat k) => DropdownMenuItem<MetalKarat>(
                              value: k,
                              child: Text(k.label(bn: bn)),
                            ),
                          )
                          .toList(),
                      onChanged: (MetalKarat? k) {
                        if (k != null) setModalState(() => karat = k);
                      },
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: TextField(
                            key: const Key('wealth_metal_vori_input'),
                            controller: voriCtrl,
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: true,
                            ),
                            onChanged: (_) => setModalState(() {}),
                            decoration: InputDecoration(
                              labelText: bn ? 'ভরি' : 'Vori',
                              hintText: '0',
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: TextField(
                            controller: anaCtrl,
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: true,
                            ),
                            onChanged: (_) => setModalState(() {}),
                            decoration: InputDecoration(
                              labelText: bn ? 'আনা (ঐচ্ছিক)' : 'Ana (opt)',
                              hintText: '0',
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      key: const Key('wealth_metal_rate_input'),
                      controller: rateCtrl,
                      keyboardType: TextInputType.number,
                      onChanged: (_) => setModalState(() {}),
                      decoration: InputDecoration(
                        labelText: bn
                            ? 'বর্তমান দর ($symbol/ভরি)'
                            : 'Current Rate ($symbol/vori)',
                      ),
                    ),
                    const SizedBox(height: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 9,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.warningSoft,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: AppColors.warningLine),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: <Widget>[
                          Text(
                            bn
                                ? 'ওজন: ${_fmtNum(WealthUnits.voriToGrams(totalVori), locale)} গ্রাম'
                                : 'Weight: ${_fmtNum(WealthUnits.voriToGrams(totalVori), locale)} g',
                            style: TextStyle(
                              fontSize: AppText.small,
                              fontWeight: FontWeight.w600,
                              color: AppColors.warningText,
                            ),
                          ),
                          Text(
                            _fmt(estValuePaisa, symbol, locale),
                            style: TextStyle(
                              fontSize: AppText.body,
                              fontWeight: FontWeight.w800,
                              color: AppColors.warningText,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: TextField(
                            controller: ownerCtrl,
                            decoration: InputDecoration(
                              labelText: bn ? 'মালিক (ঐচ্ছিক)' : 'Owner (opt)',
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: TextField(
                            controller: lockerCtrl,
                            decoration: InputDecoration(
                              labelText:
                                  bn ? 'লকার / স্থান' : 'Locker / Location',
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (existing == null &&
                        fundingAccounts.isNotEmpty) ...<Widget>[
                      const SizedBox(height: 8),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(
                          bn
                              ? 'নতুন ক্রয় (অ্যাকাউন্ট থেকে টাকা কাটবে)'
                              : 'New Purchase (deduct from account)',
                          style: const TextStyle(
                            fontSize: AppText.label,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        subtitle: Text(
                          bn
                              ? 'অফ রাখলে আগের থাকা গহনা হিসেবে নেট ওয়ার্থে যোগ হবে'
                              : 'Off = add existing jewelry without deducting cash/bank',
                          style: const TextStyle(fontSize: AppText.caption),
                        ),
                        value: deductFromAccount,
                        activeThumbColor: AppColors.indigoStart,
                        onChanged: (bool v) =>
                            setModalState(() => deductFromAccount = v),
                      ),
                      if (deductFromAccount)
                        DropdownButtonFormField<FamilyAccount>(
                          initialValue: selectedFunding,
                          isExpanded: true,
                          decoration: InputDecoration(
                            labelText:
                                bn ? 'যে অ্যাকাউন্ট থেকে পেমেন্ট' : 'Pay From',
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
                    ],
                    const SizedBox(height: 16),
                    ElevatedButton(
                      key: const Key('wealth_save_metal_btn'),
                      onPressed: isSaving
                          ? null
                          : () async {
                              if (nameCtrl.text.trim().isEmpty ||
                                  totalVori <= 0) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text(
                                      bn
                                          ? 'নাম এবং সঠিক ওজন (ভরি) লিখুন।'
                                          : 'Enter name and weight in vori.',
                                    ),
                                  ),
                                );
                                return;
                              }
                              setModalState(() => isSaving = true);
                              try {
                                await ref
                                    .read(wealthRepositoryProvider)
                                    .savePreciousMetal(
                                      familyId: membership.family.id,
                                      accountId: existing?.accountId,
                                      name: nameCtrl.text.trim(),
                                      metalType: metalType,
                                      karat: karat,
                                      weightVori: totalVori,
                                      purchaseRatePerVoriPaisa:
                                          existing?.purchaseRatePerVoriPaisa ??
                                              ratePaisa,
                                      currentRatePerVoriPaisa: ratePaisa,
                                      purchaseValuePaisa:
                                          existing?.purchaseValuePaisa ??
                                              estValuePaisa,
                                      currentValuePaisa: estValuePaisa,
                                      ownerName: ownerCtrl.text.trim(),
                                      storageLocation: lockerCtrl.text.trim(),
                                      note: noteCtrl.text.trim(),
                                      fundingAccountId: deductFromAccount
                                          ? selectedFunding?.id
                                          : null,
                                    );
                                invalidateAfterWealthMutation(ref);
                                if (ctx.mounted) Navigator.of(ctx).pop();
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
                              bn ? 'সংরক্ষণ করুন' : 'Save Asset',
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

    nameCtrl.dispose();
    voriCtrl.dispose();
    anaCtrl.dispose();
    rateCtrl.dispose();
    ownerCtrl.dispose();
    lockerCtrl.dispose();
    noteCtrl.dispose();
  }

  Future<void> _openAddOrEditLandSheet({
    LandPropertyItem? existing,
    required ActiveFamilyContext membership,
    required FamilyLedgerMetadata? meta,
    required AppLocale locale,
  }) async {
    final bool bn = locale == AppLocale.bn;
    final String symbol = membership.family.currencySymbol;
    final TextEditingController nameCtrl =
        TextEditingController(text: existing?.name ?? '');
    final TextEditingController areaCtrl = TextEditingController(
      text: existing != null ? existing.areaValue.toString() : '',
    );
    final TextEditingController valueCtrl = TextEditingController(
      text: existing != null
          ? (existing.currentValuePaisa ~/ 100).toString()
          : '',
    );
    final TextEditingController mouzaCtrl =
        TextEditingController(text: existing?.locationMouza ?? '');
    final TextEditingController dagCtrl =
        TextEditingController(text: existing?.dagNo ?? '');
    final TextEditingController khatianCtrl =
        TextEditingController(text: existing?.khatianNo ?? '');
    final TextEditingController deedCtrl =
        TextEditingController(text: existing?.deedNo ?? '');
    final TextEditingController shareCtrl = TextEditingController(
      text: existing != null ? existing.ownershipSharePct.toString() : '100',
    );

    LandPropertyType propType =
        existing?.propertyType ?? LandPropertyType.plot;
    LandAreaUnit areaUnit = existing?.areaUnit ?? LandAreaUnit.katha;
    LandPurpose purpose = existing?.purpose ?? LandPurpose.personalUse;
    bool deductFromAccount = false;
    final List<FamilyAccount> fundingAccounts = meta == null
        ? const <FamilyAccount>[]
        : filterAllowedSourceAccounts(meta.accounts, membership.member)
            .where((FamilyAccount a) => a.accountType == AccountType.asset)
            .toList();
    FamilyAccount? selectedFunding =
        fundingAccounts.isNotEmpty ? fundingAccounts.first : null;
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
                      existing == null
                          ? (bn ? '🏞️ নতুন জমি বা ফ্ল্যাট যোগ করুন' : '🏞️ Add Land or Property')
                          : (bn ? '🏞️ জমি/ফ্ল্যাট এডিট করুন' : '🏞️ Edit Land/Property'),
                      style: TextStyle(
                        fontSize: AppText.title,
                        fontWeight: FontWeight.w800,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      key: const Key('wealth_land_name_input'),
                      controller: nameCtrl,
                      decoration: InputDecoration(
                        labelText: bn
                            ? 'নাম (যেমন: পূর্বাচল ৩ কাঠা প্লট, গ্রামের জমি)'
                            : 'Name (e.g., Purbachal 3 Katha Plot)',
                      ),
                    ),
                    const SizedBox(height: 10),
                    DropdownButtonFormField<LandPropertyType>(
                      initialValue: propType,
                      decoration: InputDecoration(
                        labelText: bn ? 'সম্পত্তির ধরন' : 'Property Type',
                      ),
                      items: LandPropertyType.values
                          .map(
                            (LandPropertyType t) =>
                                DropdownMenuItem<LandPropertyType>(
                              value: t,
                              child: Text(t.label(bn: bn)),
                            ),
                          )
                          .toList(),
                      onChanged: (LandPropertyType? t) {
                        if (t != null) setModalState(() => propType = t);
                      },
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: TextField(
                            key: const Key('wealth_land_area_input'),
                            controller: areaCtrl,
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: true,
                            ),
                            decoration: InputDecoration(
                              labelText: bn ? 'জমির পরিমাণ' : 'Area Size',
                              hintText: '0',
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: DropdownButtonFormField<LandAreaUnit>(
                            initialValue: areaUnit,
                            decoration: InputDecoration(
                              labelText: bn ? 'একক' : 'Unit',
                            ),
                            items: LandAreaUnit.values
                                .map(
                                  (LandAreaUnit u) =>
                                      DropdownMenuItem<LandAreaUnit>(
                                    value: u,
                                    child: Text(u.label(bn: bn)),
                                  ),
                                )
                                .toList(),
                            onChanged: (LandAreaUnit? u) {
                              if (u != null) setModalState(() => areaUnit = u);
                            },
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      key: const Key('wealth_land_value_input'),
                      controller: valueCtrl,
                      keyboardType: TextInputType.number,
                      decoration: InputDecoration(
                        labelText: bn
                            ? 'বর্তমান বাজারমূল্য ($symbol)'
                            : 'Current Market Value ($symbol)',
                      ),
                    ),
                    const SizedBox(height: 10),
                    DropdownButtonFormField<LandPurpose>(
                      initialValue: purpose,
                      isExpanded: true,
                      decoration: InputDecoration(
                        labelText: bn
                            ? 'ব্যবহারের উদ্দেশ্য (যাকাতের জন্য)'
                            : 'Purpose (for Auto Zakat)',
                      ),
                      items: LandPurpose.values
                          .map(
                            (LandPurpose p) => DropdownMenuItem<LandPurpose>(
                              value: p,
                              child: Text(
                                p.label(bn: bn),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          )
                          .toList(),
                      onChanged: (LandPurpose? p) {
                        if (p != null) setModalState(() => purpose = p);
                      },
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: TextField(
                            controller: mouzaCtrl,
                            decoration: InputDecoration(
                              labelText: bn ? 'মৌজা / এলাকা' : 'Location / Mouza',
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: TextField(
                            controller: shareCtrl,
                            keyboardType: TextInputType.number,
                            decoration: InputDecoration(
                              labelText: bn ? 'শেয়ার (%)' : 'Share (%)',
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: TextField(
                            controller: dagCtrl,
                            decoration: InputDecoration(
                              labelText: bn ? 'দাগ নং' : 'Dag No',
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: khatianCtrl,
                            decoration: InputDecoration(
                              labelText: bn ? 'খতিয়ান নং' : 'Khatian No',
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: deedCtrl,
                            decoration: InputDecoration(
                              labelText: bn ? 'দলিল নং' : 'Deed No',
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (existing == null &&
                        fundingAccounts.isNotEmpty) ...<Widget>[
                      const SizedBox(height: 8),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(
                          bn
                              ? 'নতুন ক্রয় (অ্যাকাউন্ট থেকে টাকা কাটবে)'
                              : 'New Purchase (deduct from account)',
                          style: const TextStyle(
                            fontSize: AppText.label,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        subtitle: Text(
                          bn
                              ? 'অফ রাখলে পৈতৃক/আগের থাকা সম্পত্তি হিসেবে নেট ওয়ার্থে যোগ হবে'
                              : 'Off = add existing/inherited property via Opening Equity',
                          style: const TextStyle(fontSize: AppText.caption),
                        ),
                        value: deductFromAccount,
                        activeThumbColor: AppColors.indigoStart,
                        onChanged: (bool v) =>
                            setModalState(() => deductFromAccount = v),
                      ),
                      if (deductFromAccount)
                        DropdownButtonFormField<FamilyAccount>(
                          initialValue: selectedFunding,
                          isExpanded: true,
                          decoration: InputDecoration(
                            labelText:
                                bn ? 'যে অ্যাকাউন্ট থেকে পেমেন্ট' : 'Pay From',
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
                    ],
                    const SizedBox(height: 16),
                    ElevatedButton(
                      key: const Key('wealth_save_land_btn'),
                      onPressed: isSaving
                          ? null
                          : () async {
                              final int? valPaisa =
                                  PaisaFormatter.parseToPaisa(valueCtrl.text);
                              final double area = double.tryParse(
                                    PaisaFormatter.toLocalizedDigits(
                                      areaCtrl.text.trim(),
                                      AppLocale.en,
                                    ),
                                  ) ??
                                  0;
                              final double share = double.tryParse(
                                    PaisaFormatter.toLocalizedDigits(
                                      shareCtrl.text.trim(),
                                      AppLocale.en,
                                    ),
                                  ) ??
                                  100.0;
                              if (nameCtrl.text.trim().isEmpty ||
                                  valPaisa == null ||
                                  valPaisa <= 0) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text(
                                      bn
                                          ? 'সম্পত্তির নাম ও বাজারমূল্য লিখুন।'
                                          : 'Enter property name and market value.',
                                    ),
                                  ),
                                );
                                return;
                              }
                              setModalState(() => isSaving = true);
                              try {
                                await ref
                                    .read(wealthRepositoryProvider)
                                    .saveLandProperty(
                                      familyId: membership.family.id,
                                      accountId: existing?.accountId,
                                      name: nameCtrl.text.trim(),
                                      propertyType: propType,
                                      areaValue: area < 0 ? 0 : area,
                                      areaUnit: areaUnit,
                                      purpose: purpose,
                                      purchaseValuePaisa:
                                          existing?.purchaseValuePaisa ??
                                              valPaisa,
                                      currentValuePaisa: valPaisa,
                                      locationMouza: mouzaCtrl.text.trim(),
                                      dagNo: dagCtrl.text.trim(),
                                      khatianNo: khatianCtrl.text.trim(),
                                      deedNo: deedCtrl.text.trim(),
                                      ownershipSharePct: share.clamp(1.0, 100.0),
                                      fundingAccountId: deductFromAccount
                                          ? selectedFunding?.id
                                          : null,
                                    );
                                invalidateAfterWealthMutation(ref);
                                if (ctx.mounted) Navigator.of(ctx).pop();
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
                              bn ? 'সংরক্ষণ করুন' : 'Save Property',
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

    nameCtrl.dispose();
    areaCtrl.dispose();
    valueCtrl.dispose();
    mouzaCtrl.dispose();
    dagCtrl.dispose();
    khatianCtrl.dispose();
    deedCtrl.dispose();
    shareCtrl.dispose();
  }

  Future<void> _openRevalueMetalSheet(
    PreciousMetalItem item,
    String symbol,
    AppLocale locale,
  ) async {
    final bool bn = locale == AppLocale.bn;
    final TextEditingController rateCtrl = TextEditingController(
      text: (item.currentRatePerVoriPaisa ~/ 100).toString(),
    );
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
              child: Padding(
                padding: EdgeInsets.fromLTRB(20, 16, 20, bottomInset),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Text(
                      bn
                          ? '📈 বাজারদর আপডেট — ${item.name}'
                          : '📈 Update Market Rate — ${item.name}',
                      style: const TextStyle(
                        fontSize: AppText.title,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: rateCtrl,
                      keyboardType: TextInputType.number,
                      decoration: InputDecoration(
                        labelText: bn
                            ? 'নতুন BAJUS দর ($symbol/ভরি)'
                            : 'New Rate ($symbol/vori)',
                      ),
                    ),
                    const SizedBox(height: 14),
                    ElevatedButton(
                      onPressed: isSaving
                          ? null
                          : () async {
                              final int? ratePaisa =
                                  PaisaFormatter.parseToPaisa(rateCtrl.text);
                              if (ratePaisa == null || ratePaisa <= 0) return;
                              setModalState(() => isSaving = true);
                              try {
                                await ref
                                    .read(wealthRepositoryProvider)
                                    .revaluePreciousMetal(
                                      accountId: item.accountId,
                                      newRatePerVoriPaisa: ratePaisa,
                                      description: bn
                                          ? 'BAJUS বাজারদর আপডেট'
                                          : 'BAJUS market rate update',
                                    );
                                invalidateAfterWealthMutation(ref);
                                if (ctx.mounted) Navigator.of(ctx).pop();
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
                      child: Text(bn ? 'বাজারদর আপডেট করুন' : 'Update Rate'),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
    rateCtrl.dispose();
  }

  Future<void> _openRevalueLandSheet(
    LandPropertyItem item,
    String symbol,
    AppLocale locale,
  ) async {
    final bool bn = locale == AppLocale.bn;
    final TextEditingController valCtrl = TextEditingController(
      text: (item.currentValuePaisa ~/ 100).toString(),
    );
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
              child: Padding(
                padding: EdgeInsets.fromLTRB(20, 16, 20, bottomInset),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Text(
                      bn
                          ? '📈 বাজারমূল্য আপডেট — ${item.name}'
                          : '📈 Update Value — ${item.name}',
                      style: const TextStyle(
                        fontSize: AppText.title,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: valCtrl,
                      keyboardType: TextInputType.number,
                      decoration: InputDecoration(
                        labelText: bn
                            ? 'নতুন আনুমানিক বাজারমূল্য ($symbol)'
                            : 'New Estimated Market Value ($symbol)',
                      ),
                    ),
                    const SizedBox(height: 14),
                    ElevatedButton(
                      onPressed: isSaving
                          ? null
                          : () async {
                              final int? newVal =
                                  PaisaFormatter.parseToPaisa(valCtrl.text);
                              if (newVal == null || newVal <= 0) return;
                              setModalState(() => isSaving = true);
                              try {
                                await ref
                                    .read(wealthRepositoryProvider)
                                    .revalueLandProperty(
                                      accountId: item.accountId,
                                      newMarketValuePaisa: newVal,
                                      description: bn
                                          ? 'জমি/ফ্ল্যাট বাজারমূল্য আপডেট'
                                          : 'Property valuation update',
                                    );
                                invalidateAfterWealthMutation(ref);
                                if (ctx.mounted) Navigator.of(ctx).pop();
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
                      child: Text(bn ? 'মূল্য আপডেট করুন' : 'Update Value'),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
    valCtrl.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final AppLocale locale = ref.watch(appLocaleProvider);
    final bool bn = locale == AppLocale.bn;
    final ActiveFamilyContext? membership =
        ref.watch(currentMembershipProvider).value;
    final FamilyLedgerMetadata? meta =
        ref.watch(familyLedgerMetadataProvider).value;
    final AsyncValue<WealthPortfolio> portfolioAsync =
        ref.watch(wealthPortfolioProvider);

    final String symbol = membership?.family.currencySymbol ?? '৳';
    final bool isHead = membership?.member.role == MemberRole.head;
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
          bn ? '💎 স্বর্ণ ও জমি-জমা' : '💎 Gold & Land Vault',
          style: const TextStyle(fontSize: AppText.title, fontWeight: FontWeight.w800),
        ),
        actions: <Widget>[
          if (isHead && membership != null)
            IconButton(
              key: const Key('wealth_appbar_add_btn'),
              icon: const Icon(Icons.add_circle_outline_rounded),
              onPressed: () {
                if (_tabIndex == 0) {
                  _openAddOrEditMetalSheet(
                    membership: membership,
                    meta: meta,
                    locale: locale,
                  );
                } else {
                  _openAddOrEditLandSheet(
                    membership: membership,
                    meta: meta,
                    locale: locale,
                  );
                }
              },
            ),
        ],
      ),
      body: portfolioAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (Object err, StackTrace _) => Center(
          child: Text(
            bn ? 'সম্পদ তথ্য লোড করা যায়নি।' : 'Unable to load wealth assets.',
          ),
        ),
        data: (WealthPortfolio portfolio) {
          return Column(
            children: <Widget>[
              Expanded(
                child: RefreshIndicator(
                  color: AppColors.indigoStart,
                  onRefresh: () => ref.refresh(wealthPortfolioProvider.future),
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(16, 14, 16, 20),
                    children: <Widget>[
                      // 1. Emerald-Gold Unified Wealth Hero Card (Option 1)
                      _WealthHeroCard(
                        portfolio: portfolio,
                        symbol: symbol,
                        locale: locale,
                      ),
                      const SizedBox(height: 14),

                      // 2. 2-Tab Segmented Switcher
                      Container(
                        padding: const EdgeInsets.all(4),
                        decoration: BoxDecoration(
                          color: AppColors.borderSubtle,
                          borderRadius: BorderRadius.circular(13),
                        ),
                        child: Row(
                          children: <Widget>[
                            Expanded(
                              child: GestureDetector(
                                key: const Key('wealth_tab_metals'),
                                onTap: () => setState(() => _tabIndex = 0),
                                child: Container(
                                  padding:
                                      const EdgeInsets.symmetric(vertical: 9),
                                  decoration: BoxDecoration(
                                    color: _tabIndex == 0
                                        ? AppColors.cardWhite
                                        : Colors.transparent,
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: Text(
                                    bn
                                        ? '🪙 স্বর্ণ ও রূপা (${PaisaFormatter.toLocalizedDigits(portfolio.preciousMetals.length.toString(), locale)})'
                                        : '🪙 Gold & Silver (${portfolio.preciousMetals.length})',
                                    textAlign: TextAlign.center,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: AppText.label,
                                      fontWeight: FontWeight.w800,
                                      color: _tabIndex == 0
                                          ? AppColors.indigoStart
                                          : AppColors.textSecondary,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            Expanded(
                              child: GestureDetector(
                                key: const Key('wealth_tab_lands'),
                                onTap: () => setState(() => _tabIndex = 1),
                                child: Container(
                                  padding:
                                      const EdgeInsets.symmetric(vertical: 9),
                                  decoration: BoxDecoration(
                                    color: _tabIndex == 1
                                        ? AppColors.cardWhite
                                        : Colors.transparent,
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: Text(
                                    bn
                                        ? '🏞️ জমি ও ফ্ল্যাট (${PaisaFormatter.toLocalizedDigits(portfolio.landProperties.length.toString(), locale)})'
                                        : '🏞️ Land & Flat (${portfolio.landProperties.length})',
                                    textAlign: TextAlign.center,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: AppText.label,
                                      fontWeight: FontWeight.w800,
                                      color: _tabIndex == 1
                                          ? AppColors.indigoStart
                                          : AppColors.textSecondary,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),

                      // 3. Active Tab List
                      if (_tabIndex == 0) ...<Widget>[
                        if (portfolio.preciousMetals.isEmpty)
                          _EmptyWealthCard(
                            emoji: '🪙',
                            title: bn
                                ? 'এখনো কোনো স্বর্ণ বা রূপা যোগ করা হয়নি'
                                : 'No Gold or Silver added yet',
                            subtitle: bn
                                ? 'পরিবারের গহনা বা স্বর্ণের বার যোগ করলে নেট ওয়ার্থ এবং যাকাত ক্যালকুলেটর স্বয়ংক্রিয়ভাবে আপডেট হবে।'
                                : 'Add family jewelry or gold bars to sync live with Net Worth and Zakat Calculator.',
                          )
                        else
                          for (final PreciousMetalItem item
                              in portfolio.preciousMetals)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 10),
                              child: _MetalItemCard(
                                item: item,
                                symbol: symbol,
                                locale: locale,
                                isHead: isHead,
                                onRevalue: () =>
                                    _openRevalueMetalSheet(item, symbol, locale),
                                onEdit: membership == null
                                    ? null
                                    : () => _openAddOrEditMetalSheet(
                                          existing: item,
                                          membership: membership,
                                          meta: meta,
                                          locale: locale,
                                        ),
                              ),
                            ),
                      ] else ...<Widget>[
                        if (portfolio.landProperties.isEmpty)
                          _EmptyWealthCard(
                            emoji: '🏞️',
                            title: bn
                                ? 'এখনো কোনো জমি বা ফ্ল্যাট যোগ করা হয়নি'
                                : 'No Land or Property added yet',
                            subtitle: bn
                                ? 'প্লট, কৃষি জমি বা ফ্ল্যাট যোগ করুন (কাঠা/শতাংশ, দাগ-খতিয়ান ও যাকাত স্ট্যাটাসসহ)।'
                                : 'Add plots, agricultural land, or flats with Katha/Decimal units and deed info.',
                          )
                        else
                          for (final LandPropertyItem item
                              in portfolio.landProperties)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 10),
                              child: _LandItemCard(
                                item: item,
                                symbol: symbol,
                                locale: locale,
                                isHead: isHead,
                                onRevalue: () =>
                                    _openRevalueLandSheet(item, symbol, locale),
                                onEdit: membership == null
                                    ? null
                                    : () => _openAddOrEditLandSheet(
                                          existing: item,
                                          membership: membership,
                                          meta: meta,
                                          locale: locale,
                                        ),
                              ),
                            ),
                      ],
                    ],
                  ),
                ),
              ),

              // 4. Sticky Bottom Action Bar (Option 1)
              if (isHead && membership != null)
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
                        child: OutlinedButton.icon(
                          key: const Key('wealth_add_metal_footer_btn'),
                          onPressed: () => _openAddOrEditMetalSheet(
                            membership: membership,
                            meta: meta,
                            locale: locale,
                          ),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: AppColors.warningText,
                            side: BorderSide(color: AppColors.warningLine),
                            backgroundColor: AppColors.warningSoft,
                            padding: const EdgeInsets.symmetric(vertical: 13),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(13),
                            ),
                          ),
                          icon: const Icon(Icons.diamond_outlined, size: 18),
                          label: Text(
                            bn ? '+ স্বর্ণ / রূপা' : '+ Gold/Silver',
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: AppText.label,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: ElevatedButton.icon(
                          key: const Key('wealth_add_land_footer_btn'),
                          onPressed: () => _openAddOrEditLandSheet(
                            membership: membership,
                            meta: meta,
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
                          icon: const Icon(Icons.landscape_rounded, size: 18),
                          label: Text(
                            bn ? '+ জমি / ফ্ল্যাট' : '+ Land/Flat',
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: AppText.label,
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

class _WealthHeroCard extends StatelessWidget {
  const _WealthHeroCard({
    required this.portfolio,
    required this.symbol,
    required this.locale,
  });

  final WealthPortfolio portfolio;
  final String symbol;
  final AppLocale locale;

  @override
  Widget build(BuildContext context) {
    final bool bn = locale == AppLocale.bn;
    final double pct = portfolio.totalGainPercent;
    final String pctStr = PaisaFormatter.toLocalizedDigits(
      '${pct >= 0 ? '+' : ''}${pct.toStringAsFixed(1)}%',
      locale,
    );

    return Container(
      key: const Key('wealth_hero_card'),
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
            color: (AppColors.dark ? Colors.black : const Color(0xFF064E3B)).withValues(alpha: 0.24),
            blurRadius: 16,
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
                  bn
                      ? 'মোট স্থাবর ও স্বর্ণ সম্পদ'
                      : 'Total Gold & Land Wealth',
                  style: TextStyle(
                    fontSize: AppText.label,
                    fontWeight: FontWeight.w600,
                    color: Colors.white.withValues(alpha: 0.92),
                  ),
                ),
              ),
              if (portfolio.totalGainPaisa != 0)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.2),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    bn ? '$pctStr বৃদ্ধি' : '$pctStr gain',
                    style: const TextStyle(
                      fontSize: AppText.caption,
                      fontWeight: FontWeight.w800,
                      color: Colors.white,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            PaisaFormatter.format(
              portfolio.totalValuePaisa,
              symbol: symbol,
              locale: locale,
            ),
            style: const TextStyle(
              fontSize: AppText.display,
              fontWeight: FontWeight.w800,
              color: Color(0xFFFDE68A),
              height: 1.1,
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  bn
                      ? '🪙 স্বর্ণ/রূপা: ${PaisaFormatter.format(portfolio.totalMetalsValuePaisa, symbol: symbol, locale: locale)}'
                      : '🪙 Metals: ${PaisaFormatter.format(portfolio.totalMetalsValuePaisa, symbol: symbol, locale: locale)}',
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
                      ? '🏞️ জমি: ${PaisaFormatter.format(portfolio.totalLandsValuePaisa, symbol: symbol, locale: locale)}'
                      : '🏞️ Land: ${PaisaFormatter.format(portfolio.totalLandsValuePaisa, symbol: symbol, locale: locale)}',
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.end,
                  style: TextStyle(
                    fontSize: AppText.small,
                    fontWeight: FontWeight.w600,
                    color: Colors.white.withValues(alpha: 0.94),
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

class _MetalItemCard extends StatelessWidget {
  const _MetalItemCard({
    required this.item,
    required this.symbol,
    required this.locale,
    required this.isHead,
    required this.onRevalue,
    required this.onEdit,
  });

  final PreciousMetalItem item;
  final String symbol;
  final AppLocale locale;
  final bool isHead;
  final VoidCallback onRevalue;
  final VoidCallback? onEdit;

  @override
  Widget build(BuildContext context) {
    final bool bn = locale == AppLocale.bn;
    final String voriStr = PaisaFormatter.toLocalizedDigits(
      item.weightVori == item.weightVori.roundToDouble()
          ? item.weightVori.toInt().toString()
          : item.weightVori.toStringAsFixed(2),
      locale,
    );
    final String metaParts = <String>[
      '$voriStr ${bn ? 'ভরি' : 'vori'} · ${item.karat.label(bn: bn)}',
      if (item.ownerName.isNotEmpty) item.ownerName,
      if (item.storageLocation.isNotEmpty) item.storageLocation,
    ].join(' · ');

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.cardWhite,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Text(
                item.metalType == MetalType.gold ? '🪙' : '⚪',
                style: const TextStyle(fontSize: AppText.heading),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  item.name,
                  style: TextStyle(
                    fontSize: AppText.body,
                    fontWeight: FontWeight.w800,
                    color: AppColors.textPrimary,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 8),
              Text(
                PaisaFormatter.format(
                  item.currentValuePaisa,
                  symbol: symbol,
                  locale: locale,
                ),
                style: TextStyle(
                  fontSize: AppText.title,
                  fontWeight: FontWeight.w800,
                  color: AppColors.warningText,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  metaParts,
                  style: TextStyle(
                    fontSize: AppText.small,
                    color: AppColors.textSecondary,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 6),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: AppColors.warningSoft,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  bn ? 'যাকাতযোগ্য' : 'Zakatable',
                  style: TextStyle(
                    fontSize: AppText.caption,
                    fontWeight: FontWeight.w800,
                    color: AppColors.warningText,
                  ),
                ),
              ),
            ],
          ),
          if (isHead) ...<Widget>[
            const SizedBox(height: 10),
            Row(
              children: <Widget>[
                Expanded(
                  child: OutlinedButton(
                    onPressed: onRevalue,
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      side: BorderSide(color: AppColors.borderSubtle),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    child: Text(
                      bn ? '📈 দর আপডেট' : '📈 Update Rate',
                      style: const TextStyle(
                        fontSize: AppText.small,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                OutlinedButton(
                  onPressed: onEdit,
                  style: OutlinedButton.styleFrom(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                    side: BorderSide(color: AppColors.borderSubtle),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  child: Text(
                    bn ? 'এডিট' : 'Edit',
                    style: const TextStyle(
                      fontSize: AppText.small,
                      fontWeight: FontWeight.w700,
                    ),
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

class _LandItemCard extends StatelessWidget {
  const _LandItemCard({
    required this.item,
    required this.symbol,
    required this.locale,
    required this.isHead,
    required this.onRevalue,
    required this.onEdit,
  });

  final LandPropertyItem item;
  final String symbol;
  final AppLocale locale;
  final bool isHead;
  final VoidCallback onRevalue;
  final VoidCallback? onEdit;

  @override
  Widget build(BuildContext context) {
    final bool bn = locale == AppLocale.bn;
    final String areaStr = PaisaFormatter.toLocalizedDigits(
      item.areaValue == item.areaValue.roundToDouble()
          ? item.areaValue.toInt().toString()
          : item.areaValue.toStringAsFixed(2),
      locale,
    );
    final String subtitle = <String>[
      if (item.areaValue > 0) '$areaStr ${item.areaUnit.label(bn: bn)}',
      if (item.locationMouza.isNotEmpty) item.locationMouza,
      if (item.dagNo.isNotEmpty) '${bn ? 'দাগ' : 'Dag'}: ${item.dagNo}',
      if (item.khatianNo.isNotEmpty)
        '${bn ? 'খতিয়ান' : 'Khatian'}: ${item.khatianNo}',
    ].join(' · ');

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.cardWhite,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              const Text('🏞️', style: TextStyle(fontSize: AppText.heading)),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  item.name,
                  style: TextStyle(
                    fontSize: AppText.body,
                    fontWeight: FontWeight.w800,
                    color: AppColors.textPrimary,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 8),
              Text(
                PaisaFormatter.format(
                  item.currentValuePaisa,
                  symbol: symbol,
                  locale: locale,
                ),
                style: TextStyle(
                  fontSize: AppText.title,
                  fontWeight: FontWeight.w800,
                  color: AppColors.indigoStart,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  subtitle.isEmpty
                      ? item.propertyType.label(bn: bn)
                      : subtitle,
                  style: TextStyle(
                    fontSize: AppText.small,
                    color: AppColors.textSecondary,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 6),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: item.isZakatable
                      ? AppColors.transferSoft
                      : AppColors.surfaceMuted,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  item.isZakatable
                      ? (bn ? 'যাকাতযোগ্য' : 'Zakatable')
                      : (bn ? 'যাকাতমুক্ত' : 'Exempt'),
                  style: TextStyle(
                    fontSize: AppText.caption,
                    fontWeight: FontWeight.w800,
                    color: item.isZakatable
                        ? AppColors.transferBlue
                        : AppColors.textSecondary,
                  ),
                ),
              ),
            ],
          ),
          if (isHead) ...<Widget>[
            const SizedBox(height: 10),
            Row(
              children: <Widget>[
                Expanded(
                  child: OutlinedButton(
                    onPressed: onRevalue,
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      side: BorderSide(color: AppColors.borderSubtle),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    child: Text(
                      bn ? '📈 মূল্য আপডেট' : '📈 Update Value',
                      style: const TextStyle(
                        fontSize: AppText.small,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                OutlinedButton(
                  onPressed: onEdit,
                  style: OutlinedButton.styleFrom(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                    side: BorderSide(color: AppColors.borderSubtle),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  child: Text(
                    bn ? 'এডিট' : 'Edit',
                    style: const TextStyle(
                      fontSize: AppText.small,
                      fontWeight: FontWeight.w700,
                    ),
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

class _EmptyWealthCard extends StatelessWidget {
  const _EmptyWealthCard({
    required this.emoji,
    required this.title,
    required this.subtitle,
  });

  final String emoji;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 28),
      decoration: BoxDecoration(
        color: AppColors.cardWhite,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppColors.borderSubtle),
      ),
      child: Column(
        children: <Widget>[
          Text(emoji, style: const TextStyle(fontSize: AppText.display)),
          const SizedBox(height: 10),
          Text(
            title,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: AppText.body,
              fontWeight: FontWeight.w800,
              color: AppColors.textPrimary,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            subtitle,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: AppText.label,
              color: AppColors.textSecondary,
              height: 1.4,
            ),
          ),
        ],
      ),
    );
  }
}
