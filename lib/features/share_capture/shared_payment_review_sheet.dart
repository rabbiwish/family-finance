import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/models/accounting_models.dart';
import '../../core/money/paisa_formatter.dart';
import '../../core/supabase/supabase_client_provider.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/grouped_category_picker.dart';
import '../dashboard/dashboard_provider.dart';
import '../onboarding/onboarding_repository.dart';
import '../receipts/receipt_repository.dart';
import '../reports/reports_repository.dart';
import '../transactions/ai_voice_service.dart';
import '../transactions/transactions_repository.dart';
import 'share_intent_service.dart';

/// Opens the Option 1 Emerald Screenshot Hero & 1-Tap Review Sheet for a
/// shared payment screenshot (bKash, Nagad, BRAC, Pubali, UCB) or shared text.
Future<bool?> showSharedPaymentReviewSheet(
  BuildContext context, {
  required SharedCapturePayload payload,
}) {
  return showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (BuildContext _) => SharedPaymentReviewSheet(payload: payload),
  );
}

class SharedPaymentReviewSheet extends ConsumerStatefulWidget {
  const SharedPaymentReviewSheet({super.key, required this.payload});

  final SharedCapturePayload payload;

  @override
  ConsumerState<SharedPaymentReviewSheet> createState() =>
      _SharedPaymentReviewSheetState();
}

class _SharedPaymentReviewSheetState
    extends ConsumerState<SharedPaymentReviewSheet> {
  static const Uuid _uuid = Uuid();

  final TextEditingController _amountCtrl = TextEditingController();
  final TextEditingController _feeCtrl = TextEditingController();
  final TextEditingController _noteCtrl = TextEditingController();

  bool _analyzing = true;
  bool _saving = false;
  bool _saveToVault = true;
  String? _error;

  TxKind _txKind = TxKind.expense;
  String? _fromAccountId;
  String? _toAccountId;
  String? _categoryId;
  DateTime _entryDate = DateTime.now();
  String _summaryTitle = '';

  @override
  void initState() {
    super.initState();
    _saveToVault = widget.payload.hasImage;
    WidgetsBinding.instance.addPostFrameCallback((_) => _analyzePayload());
  }

  @override
  void dispose() {
    _amountCtrl.dispose();
    _feeCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  FamilyAccount? _preferredPersonalWallet(
    List<FamilyAccount> all,
    String? memberId,
  ) {
    final List<FamilyAccount> wallets = all
        .where(
          (FamilyAccount a) =>
              !a.isArchived &&
              !a.isSystem &&
              ((a.accountType == AccountType.asset &&
                      (a.subtype == AccountSubtype.bank ||
                          a.subtype == AccountSubtype.mfs ||
                          a.subtype == AccountSubtype.cash)) ||
                  (a.accountType == AccountType.liability &&
                      a.subtype == AccountSubtype.creditCard)),
        )
        .toList();
    if (wallets.isEmpty) return null;
    if (memberId != null && memberId.isNotEmpty) {
      final FamilyAccount? own = wallets
          .where((FamilyAccount a) => a.ownerMemberId == memberId)
          .firstOrNull;
      if (own != null) return own;
    }
    return wallets.first;
  }

  Future<void> _analyzePayload() async {
    final AppLocale locale = ref.read(appLocaleProvider);
    final bool bn = locale == AppLocale.bn;
    final FamilyLedgerMetadata? metadata =
        ref.read(familyLedgerMetadataProvider).value;
    final ActiveFamilyContext? membership =
        ref.read(currentMembershipProvider).value;

    setState(() {
      _analyzing = true;
      _error = null;
    });

    try {
      final List<FamilyAccount> accounts =
          metadata?.accounts ?? const <FamilyAccount>[];
      final List<FamilyMember> members =
          metadata?.members ?? const <FamilyMember>[];

      final AiParseResult res = await ref
          .read(aiVoiceRepositoryProvider)
          .parseWithAi(
            imageBytes: widget.payload.imageBytes,
            imageMimeType: widget.payload.mimeType,
            text: widget.payload.text,
            accounts: accounts,
            members: members,
            locale: locale,
          );
      if (!mounted) return;

      final AiParsedEntryItem? first = res.entries.firstOrNull;
      final FamilyAccount? defaultWallet = _preferredPersonalWallet(
        accounts,
        membership?.member.id,
      );
      if (first != null) {
        _txKind = first.txKind;
        _amountCtrl.text = (first.amountPaisa / 100)
            .toStringAsFixed(first.amountPaisa % 100 == 0 ? 0 : 2);
        if (first.feePaisa > 0) {
          _feeCtrl.text = (first.feePaisa / 100)
              .toStringAsFixed(first.feePaisa % 100 == 0 ? 0 : 2);
        }
        _fromAccountId = first.fromAccountId ?? defaultWallet?.id;
        _toAccountId = first.toAccountId ??
            (first.txKind == TxKind.income ? defaultWallet?.id : null);
        _categoryId = first.categoryId;
        _entryDate = first.entryDate;
        _noteCtrl.text = first.note.isNotEmpty ? first.note : res.transcript;
        _summaryTitle = first.summary.isNotEmpty
            ? first.summary
            : (first.note.isNotEmpty ? first.note : res.transcript);
      } else {
        _fromAccountId = defaultWallet?.id;
        _categoryId = null;
        _noteCtrl.text = res.transcript;
        _summaryTitle = res.transcript.isNotEmpty
            ? res.transcript
            : (bn ? 'শেয়ার্ড পেমেন্ট' : 'Shared Payment');
      }

      setState(() => _analyzing = false);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _analyzing = false;
        _error = bn
            ? 'স্ক্রিনশট বিশ্লেষণ করা যায়নি। নিচে "আবার চেষ্টা করুন" চাপুন অথবা ম্যানুয়ালি লিখুন।'
            : 'Could not analyze screenshot. Tap Retry below or fill manually.';
      });
    }
  }

  Future<void> _pickWallet({required bool isDestination}) async {
    final bool bn = ref.read(appLocaleProvider) == AppLocale.bn;
    final FamilyLedgerMetadata? metadata =
        ref.read(familyLedgerMetadataProvider).value;
    final String myId =
        ref.read(currentMembershipProvider).value?.member.id ?? '';
    final List<FamilyAccount> wallets =
        (metadata?.accounts ?? const <FamilyAccount>[])
            .where(
              (FamilyAccount a) =>
                  !a.isArchived &&
                  !a.isSystem &&
                  ((a.accountType == AccountType.asset &&
                          (a.subtype == AccountSubtype.bank ||
                              a.subtype == AccountSubtype.mfs ||
                              a.subtype == AccountSubtype.cash)) ||
                      (a.accountType == AccountType.liability &&
                          a.subtype == AccountSubtype.creditCard)),
            )
            .toList()
          ..sort((FamilyAccount a, FamilyAccount b) {
            final int aOwn = a.ownerMemberId == myId ? 0 : (a.isJoint ? 1 : 2);
            final int bOwn = b.ownerMemberId == myId ? 0 : (b.isJoint ? 1 : 2);
            if (aOwn != bOwn) return aOwn.compareTo(bOwn);
            return a.name.compareTo(b.name);
          });

    final String? currentId = isDestination ? _toAccountId : _fromAccountId;
    final FamilyAccount? picked = await showModalBottomSheet<FamilyAccount>(
      context: context,
      showDragHandle: true,
      backgroundColor: AppColors.cardWhite,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (BuildContext ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
          children: <Widget>[
            Text(
              bn ? 'অ্যাকাউন্ট নির্বাচন করুন' : 'Select Account',
              style: const TextStyle(fontSize: AppText.title, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 10),
            ...wallets.map(
              (FamilyAccount w) => ListTile(
                dense: true,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                tileColor: w.id == currentId ? AppColors.tealSoft : null,
                title: Text(
                  w.name,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                trailing: w.id == currentId
                    ? Icon(
                        Icons.check_circle_rounded,
                        color: AppColors.indigoStart,
                      )
                    : null,
                onTap: () => Navigator.of(ctx).pop(w),
              ),
            ),
          ],
        ),
      ),
    );
    if (picked != null && mounted) {
      setState(() {
        if (isDestination) {
          _toAccountId = picked.id;
        } else {
          _fromAccountId = picked.id;
        }
      });
    }
  }

  Future<void> _pickCategory() async {
    final AppLocale locale = ref.read(appLocaleProvider);
    final FamilyLedgerMetadata? metadata =
        ref.read(familyLedgerMetadataProvider).value;
    if (metadata == null) return;
    final AccountType target = _txKind == TxKind.income
        ? AccountType.income
        : AccountType.expense;
    final List<FamilyAccount> cats = metadata.accounts
        .where((FamilyAccount a) => !a.isArchived && a.accountType == target)
        .toList();
    final FamilyAccount? picked = await showGroupedCategoryPicker(
      context,
      categories: cats,
      selectedCategoryId: _categoryId,
      locale: locale,
      accountType: target,
    );
    if (picked != null && mounted) {
      setState(() => _categoryId = picked.id);
    }
  }

  void _openFullPreview() {
    if (!widget.payload.hasImage) return;
    showDialog<void>(
      context: context,
      builder: (BuildContext ctx) => Dialog(
        backgroundColor: Colors.black,
        insetPadding: const EdgeInsets.all(14),
        child: Stack(
          children: <Widget>[
            InteractiveViewer(
              child: Image.memory(
                widget.payload.imageBytes!,
                fit: BoxFit.contain,
              ),
            ),
            Positioned(
              top: 8,
              right: 8,
              child: IconButton.filled(
                onPressed: () => Navigator.of(ctx).pop(),
                style: IconButton.styleFrom(backgroundColor: Colors.black54),
                icon: const Icon(Icons.close_rounded, color: Colors.white),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _saveToLedger() async {
    final bool bn = ref.read(appLocaleProvider) == AppLocale.bn;
    final ActiveFamilyContext? membership =
        ref.read(currentMembershipProvider).value;
    final FamilyLedgerMetadata? metadata =
        ref.read(familyLedgerMetadataProvider).value;
    if (membership == null || metadata == null || _saving) return;

    final int amountPaisa = PaisaFormatter.parseToPaisa(_amountCtrl.text) ?? 0;
    final int feePaisa = PaisaFormatter.parseToPaisa(_feeCtrl.text) ?? 0;
    if (amountPaisa <= 0) {
      setState(() {
        _error = bn ? 'সঠিক টাকার পরিমাণ লিখুন' : 'Please enter a valid amount';
      });
      return;
    }

    String? fromId;
    String? toId;
    if (_txKind == TxKind.expense) {
      fromId = _fromAccountId;
      toId = _categoryId;
    } else if (_txKind == TxKind.income) {
      fromId = _categoryId;
      toId = _toAccountId ?? _fromAccountId;
    } else {
      fromId = _fromAccountId;
      toId = _toAccountId;
    }

    if (fromId == null || toId == null || fromId == toId) {
      setState(() {
        _error = bn
            ? 'অ্যাকাউন্ট এবং খাত সঠিকভাবে নির্বাচন করুন'
            : 'Please select valid account and category';
      });
      return;
    }

    setState(() {
      _saving = true;
      _error = null;
    });

    try {
      String? feeCatId;
      if (_txKind == TxKind.transfer && feePaisa > 0) {
        feeCatId = metadata.accounts
            .where(
              (FamilyAccount a) =>
                  !a.isArchived &&
                  a.accountType == AccountType.expense &&
                  (a.name.contains('চার্জ') ||
                      a.name.toLowerCase().contains('charge')),
            )
            .firstOrNull
            ?.id;
      }

      final String entryId = await ref
          .read(transactionsRepositoryProvider)
          .postTransaction(
            PostTransactionRequest(
              familyId: membership.family.id,
              clientTxId: _uuid.v4(),
              txKind: _txKind,
              amountPaisa: amountPaisa,
              fromAccountId: fromId,
              toAccountId: toId,
              entryDate: DateTime(
                _entryDate.year,
                _entryDate.month,
                _entryDate.day,
              ),
              description: _noteCtrl.text.trim(),
              attributedMemberId: membership.member.id,
              feePaisa: feePaisa,
              feeExpenseAccountId: feeCatId,
            ),
          );

      if (_saveToVault && widget.payload.hasImage) {
        try {
          await ref
              .read(receiptRepositoryProvider)
              .uploadAndSaveReceipt(
                familyId: membership.family.id,
                entryId: entryId,
                imageBytes: widget.payload.imageBytes!,
                merchantName: _summaryTitle.isNotEmpty
                    ? _summaryTitle
                    : _noteCtrl.text.trim(),
                amountPaisa: amountPaisa,
                entryDate: _entryDate,
                note: _noteCtrl.text.trim(),
              );
          ref.invalidate(familyReceiptsProvider);
        } catch (_) {
          // Best-effort vault upload; ledger entry is already saved.
        }
      }

      ref.invalidate(dashboardSummaryProvider);
      ref.invalidate(transactionsListProvider);
      ref.invalidate(monthlyReportProvider);

      if (!mounted) return;
      Navigator.of(context).pop(true);
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              bn
                  ? '✓ শেয়ার্ড পেমেন্ট লেজারে সেভ হয়েছে!'
                  : '✓ Shared payment saved to ledger!',
            ),
            backgroundColor: AppColors.brandFill,
            behavior: SnackBarBehavior.floating,
          ),
        );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = bn ? 'সেভ করা যায়নি: $e' : 'Failed to save: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final AppLocale locale = ref.watch(appLocaleProvider);
    final bool bn = locale == AppLocale.bn;
    final ActiveFamilyContext? membership =
        ref.watch(currentMembershipProvider).value;
    final List<FamilyAccount> allAccs =
        ref.watch(familyLedgerMetadataProvider).value?.accounts ??
        const <FamilyAccount>[];
    final String symbol = membership?.family.currencySymbol ?? '৳';

    String accName(String? id) {
      if (id == null || id.isEmpty) return bn ? 'নির্বাচন করুন' : 'Select';
      return allAccs
              .where((FamilyAccount a) => a.id == id)
              .firstOrNull
              ?.name ??
          (bn ? 'নির্বাচন করুন' : 'Select');
    }

    final int previewPaisa = PaisaFormatter.parseToPaisa(_amountCtrl.text) ?? 0;

    return Container(
      decoration: BoxDecoration(
        color: AppColors.cardWhite,
        borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.of(context).viewInsets.bottom,
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              // Option 1: Emerald Screenshot Hero Header
              Container(
                key: const Key('shared_payment_hero_header'),
                padding: const EdgeInsets.fromLTRB(16, 16, 14, 16),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: <Color>[AppColors.heroDeep, AppColors.heroStart],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                ),
                child: Row(
                  children: <Widget>[
                    if (widget.payload.hasImage)
                      GestureDetector(
                        onTap: _openFullPreview,
                        child: Container(
                          width: 52,
                          height: 64,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: Colors.white.withValues(alpha: 0.55),
                              width: 1.5,
                            ),
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: Image.memory(
                            widget.payload.imageBytes!,
                            fit: BoxFit.cover,
                          ),
                        ),
                      )
                    else
                      Container(
                        width: 48,
                        height: 48,
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.16),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: const Icon(
                          Icons.receipt_long_rounded,
                          color: Color(0xFFFDE68A),
                        ),
                      ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            bn
                                ? 'শেয়ার্ড পেমেন্ট শনাক্ত'
                                : 'Shared Payment Detected',
                            style: TextStyle(
                              fontSize: AppText.caption,
                              fontWeight: FontWeight.w700,
                              color: Colors.white.withValues(alpha: 0.85),
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            _analyzing
                                ? (bn ? 'বিশ্লেষণ হচ্ছে…' : 'Scanning…')
                                : PaisaFormatter.format(
                                    previewPaisa,
                                    symbol: symbol,
                                    locale: locale,
                                  ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: AppText.heading,
                              fontWeight: FontWeight.w900,
                              color: Color(0xFFFDE68A),
                            ),
                          ),
                          if (_summaryTitle.isNotEmpty && !_analyzing)
                            Text(
                              _summaryTitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: AppText.small,
                                fontWeight: FontWeight.w600,
                                color: Colors.white.withValues(alpha: 0.9),
                              ),
                            ),
                        ],
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.of(context).pop(false),
                      icon: const Icon(
                        Icons.close_rounded,
                        color: Colors.white,
                      ),
                    ),
                  ],
                ),
              ),

              Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    if (_analyzing) ...<Widget>[
                      const SizedBox(height: 18),
                      Center(
                        child: CircularProgressIndicator(
                          color: AppColors.indigoStart,
                        ),
                      ),
                      const SizedBox(height: 12),
                      Text(
                        bn
                            ? 'Gemini AI স্ক্রিনশট থেকে অ্যামাউন্ট, অ্যাকাউন্ট ও খাত বের করছে…'
                            : 'Gemini AI is reading amount, account & category…',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: AppText.label,
                          fontWeight: FontWeight.w600,
                          color: AppColors.indigoStart,
                        ),
                      ),
                      const SizedBox(height: 20),
                    ] else ...<Widget>[
                      if (_error != null) ...<Widget>[
                        Container(
                          margin: const EdgeInsets.only(bottom: 10),
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: AppColors.expenseSoft,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: AppColors.expenseLine),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: <Widget>[
                              Text(
                                _error!,
                                style: TextStyle(
                                  fontSize: AppText.small,
                                  fontWeight: FontWeight.w600,
                                  color: AppColors.expenseRed,
                                ),
                              ),
                              const SizedBox(height: 6),
                              OutlinedButton.icon(
                                onPressed: _analyzePayload,
                                icon: const Icon(
                                  Icons.refresh_rounded,
                                  size: 15,
                                ),
                                label: Text(
                                  bn ? 'আবার চেষ্টা করুন' : 'Retry Scan',
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                      SegmentedButton<TxKind>(
                        segments: <ButtonSegment<TxKind>>[
                          ButtonSegment<TxKind>(
                            value: TxKind.expense,
                            label: Text(bn ? 'খরচ' : 'Expense'),
                          ),
                          ButtonSegment<TxKind>(
                            value: TxKind.income,
                            label: Text(bn ? 'আয়' : 'Income'),
                          ),
                          ButtonSegment<TxKind>(
                            value: TxKind.transfer,
                            label: Text(bn ? 'ট্রান্সফার' : 'Transfer'),
                          ),
                        ],
                        selected: <TxKind>{_txKind},
                        onSelectionChanged: (Set<TxKind> s) =>
                            setState(() {
                              // An expense category is not an income one.
                              if (_txKind != s.first) _categoryId = null;
                              _txKind = s.first;
                            }),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: <Widget>[
                          Expanded(
                            flex: 3,
                            child: TextField(
                              key: const Key('shared_payment_amount_field'),
                              controller: _amountCtrl,
                              onChanged: (_) => setState(() {}),
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                    decimal: true,
                                  ),
                              decoration: InputDecoration(
                                labelText: bn
                                    ? 'পরিমাণ ($symbol)'
                                    : 'Amount ($symbol)',
                                isDense: true,
                              ),
                            ),
                          ),
                          if (_txKind == TxKind.transfer ||
                              _feeCtrl.text.isNotEmpty) ...<Widget>[
                            const SizedBox(width: 8),
                            Expanded(
                              flex: 2,
                              child: TextField(
                                controller: _feeCtrl,
                                keyboardType:
                                    const TextInputType.numberWithOptions(
                                      decimal: true,
                                    ),
                                decoration: InputDecoration(
                                  labelText: bn ? 'ফি / চার্জ' : 'Fee',
                                  isDense: true,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 10),
                      InkWell(
                        borderRadius: BorderRadius.circular(12),
                        onTap: () => _pickWallet(
                          isDestination: _txKind == TxKind.income,
                        ),
                        child: InputDecorator(
                          decoration: InputDecoration(
                            labelText: _txKind == TxKind.transfer
                                ? (bn ? 'কোন অ্যাকাউন্ট থেকে' : 'From Account')
                                : (bn ? 'অ্যাকাউন্ট' : 'Account'),
                            isDense: true,
                            suffixIcon: const Icon(
                              Icons.arrow_drop_down_rounded,
                            ),
                          ),
                          child: Text(
                            accName(
                              _txKind == TxKind.income
                                  ? (_toAccountId ?? _fromAccountId)
                                  : _fromAccountId,
                            ),
                            style: const TextStyle(
                              fontSize: AppText.body,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      if (_txKind == TxKind.transfer)
                        InkWell(
                          borderRadius: BorderRadius.circular(12),
                          onTap: () => _pickWallet(isDestination: true),
                          child: InputDecorator(
                            decoration: InputDecoration(
                              labelText: bn
                                  ? 'কোন অ্যাকাউন্টে যাবে'
                                  : 'To Account',
                              isDense: true,
                              suffixIcon: const Icon(
                                Icons.arrow_drop_down_rounded,
                              ),
                            ),
                            child: Text(
                              accName(_toAccountId),
                              style: const TextStyle(
                                fontSize: AppText.body,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        )
                      else
                        InkWell(
                          key: const Key('shared_payment_category_picker'),
                          borderRadius: BorderRadius.circular(12),
                          onTap: _pickCategory,
                          child: InputDecorator(
                            decoration: InputDecoration(
                              labelText: bn
                                  ? 'ক্যাটাগরি (সার্চ করুন)'
                                  : 'Category (Searchable)',
                              isDense: true,
                              suffixIcon: const Icon(Icons.search_rounded),
                            ),
                            child: Text(
                              accName(_categoryId),
                              style: TextStyle(
                                fontSize: AppText.body,
                                fontWeight: FontWeight.w700,
                                color: AppColors.indigoStart,
                              ),
                            ),
                          ),
                        ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: _noteCtrl,
                        decoration: InputDecoration(
                          labelText: bn ? 'বিবরণ / নোট' : 'Note / Merchant',
                          isDense: true,
                        ),
                      ),
                      if (widget.payload.hasImage) ...<Widget>[
                        const SizedBox(height: 8),
                        Container(
                          decoration: BoxDecoration(
                            color: AppColors.surfaceMuted,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: AppColors.borderSubtle),
                          ),
                          child: Material(
                            type: MaterialType.transparency,
                            child: SwitchListTile(
                              dense: true,
                              value: _saveToVault,
                              activeThumbColor: AppColors.indigoStart,
                              title: Text(
                                bn
                                    ? 'স্ক্রিনশট রিসিট ভল্টে রাখুন'
                                    : 'Save screenshot to Receipt Vault',
                                style: const TextStyle(
                                  fontSize: AppText.label,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              onChanged: (bool v) =>
                                  setState(() => _saveToVault = v),
                            ),
                          ),
                        ),
                      ],
                      const SizedBox(height: 14),
                      Row(
                        children: <Widget>[
                          OutlinedButton(
                            onPressed: _saving
                                ? null
                                : () => Navigator.of(context).pop(false),
                            style: OutlinedButton.styleFrom(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 12,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                            child: Text(bn ? 'বাতিল' : 'Cancel'),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: FilledButton(
                              key: const Key('shared_payment_save_btn'),
                              onPressed: _saving ? null : _saveToLedger,
                              style: FilledButton.styleFrom(
                                backgroundColor: AppColors.brandFill,
                                foregroundColor: Colors.white,
                                padding: const EdgeInsets.symmetric(
                                  vertical: 13,
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12),
                                ),
                              ),
                              child: _saving
                                  ? const SizedBox(
                                      width: 17,
                                      height: 17,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: Colors.white,
                                      ),
                                    )
                                  : Text(
                                      bn
                                          ? '✓ লেজারে সেভ করুন'
                                          : '✓ Save to Ledger',
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
