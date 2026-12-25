import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:record/record.dart';
import 'package:uuid/uuid.dart';

import '../../../core/l10n/app_strings.dart';
import '../../../core/models/accounting_models.dart';
import '../../../core/money/paisa_formatter.dart';
import '../../../core/supabase/supabase_client_provider.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/category_icon_resolver.dart';
import '../../dashboard/dashboard_provider.dart';
import '../../onboarding/onboarding_repository.dart';
import '../../receipts/receipt_repository.dart';
import '../../reports/reports_repository.dart';
import '../ai_voice_service.dart';
import '../quick_entry_sheet.dart';
import '../transactions_repository.dart';

enum AiInputMode { voice, receipt, sms }

@immutable
class AiVoiceSheetOutcome {
  const AiVoiceSheetOutcome.saved(this.savedCount) : editEntry = null;
  const AiVoiceSheetOutcome.edit(this.editEntry) : savedCount = 0;

  final int savedCount;
  final AiParsedEntryItem? editEntry;
}

/// Opens the Option 1 Gemini AI Voice Orb & Smart Action Card bottom sheet.
Future<AiVoiceSheetOutcome?> showAiVoiceOrbSheet(
  BuildContext context, {
  required FamilyLedgerMetadata metadata,
  required ActiveFamilyContext membership,
  AiInputMode initialMode = AiInputMode.voice,
}) {
  return showBlurredModalSheet<AiVoiceSheetOutcome>(
    context,
    child: AiVoiceOrbSheet(
      metadata: metadata,
      membership: membership,
      initialMode: initialMode,
    ),
  );
}

class AiVoiceOrbSheet extends ConsumerStatefulWidget {
  const AiVoiceOrbSheet({
    super.key,
    required this.metadata,
    required this.membership,
    this.initialMode = AiInputMode.voice,
  });

  final FamilyLedgerMetadata metadata;
  final ActiveFamilyContext membership;
  final AiInputMode initialMode;

  @override
  ConsumerState<AiVoiceOrbSheet> createState() => _AiVoiceOrbSheetState();
}

class _AiVoiceOrbSheetState extends ConsumerState<AiVoiceOrbSheet>
    with SingleTickerProviderStateMixin {
  static const Uuid _uuid = Uuid();

  final AudioRecorder _recorder = AudioRecorder();
  final ImagePicker _imagePicker = ImagePicker();
  final TextEditingController _textController = TextEditingController();
  late final AnimationController _pulseController;

  late AiInputMode _mode;
  bool _isRecording = false;
  bool _isAnalyzing = false;
  bool _isSaving = false;
  int _recordSeconds = 0;
  Timer? _recordTimer;
  StreamSubscription<Uint8List>? _audioSub;
  BytesBuilder? _pcmBuffer;

  // Phase 3 Option 5: Receipt image + Warranty tracker state
  Uint8List? _receiptBytes;
  bool _saveReceiptToVault = true;
  int? _warrantyMonths;

  AiParseResult? _result;
  String? _errorText;
  Uint8List? _lastAudioWavBytes;
  Uint8List? _lastImageBytes;
  String? _lastText;

  @override
  void initState() {
    super.initState();
    _mode = widget.initialMode;
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 950),
    );
  }

  @override
  void dispose() {
    _recordTimer?.cancel();
    unawaited(_audioSub?.cancel());
    unawaited(_recorder.dispose());
    _pulseController.dispose();
    _textController.dispose();
    super.dispose();
  }

  Future<void> _toggleRecording() async {
    final bool bn = ref.read(appLocaleProvider) == AppLocale.bn;
    if (_isAnalyzing || _isSaving) return;

    if (_isRecording) {
      await _stopRecordingAndAnalyze();
      return;
    }

    setState(() {
      _errorText = null;
      _result = null;
    });

    try {
      final bool hasPerm = await _recorder.hasPermission();
      if (!hasPerm) {
        if (mounted) {
          setState(() {
            _errorText = bn
                ? 'মাইক্রোফোন পারমিশন অনুমতি দিন, তারপর আবার চেষ্টা করুন।'
                : 'Please allow microphone permission and try again.';
          });
        }
        return;
      }

      _pcmBuffer = BytesBuilder(copy: false);
      final Stream<Uint8List> stream = await _recorder.startStream(
        const RecordConfig(
          encoder: AudioEncoder.pcm16bits,
          sampleRate: 8000,
          numChannels: 1,
        ),
      );

      _audioSub = stream.listen(
        (Uint8List chunk) => _pcmBuffer?.add(chunk),
        onError: (_) {},
      );

      _recordSeconds = 0;
      _recordTimer?.cancel();
      _recordTimer = Timer.periodic(const Duration(seconds: 1), (Timer t) {
        if (!mounted) {
          t.cancel();
          return;
        }
        setState(() => _recordSeconds++);
        if (_recordSeconds >= 25) {
          unawaited(_stopRecordingAndAnalyze());
        }
      });

      if (mounted && !MediaQuery.disableAnimationsOf(context)) {
        _pulseController.repeat(reverse: true);
      }
      if (mounted) {
        setState(() => _isRecording = true);
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isRecording = false;
          _errorText = bn
              ? 'মাইক্রোফোন চালু করা যায়নি ($e)। নিচের SMS/টেক্সট ট্যাবে লিখে চেষ্টা করুন।'
              : 'Could not start microphone ($e). Try the SMS / Text tab.';
        });
      }
    }
  }

  Future<void> _stopRecordingAndAnalyze() async {
    final bool bn = ref.read(appLocaleProvider) == AppLocale.bn;
    _recordTimer?.cancel();
    _pulseController.stop();
    _pulseController.reset();

    try {
      await _recorder.stop();
    } catch (_) {}
    await _audioSub?.cancel();
    _audioSub = null;

    final Uint8List pcmBytes = _pcmBuffer?.takeBytes() ?? Uint8List(0);
    _pcmBuffer = null;

    if (!mounted) return;
    setState(() => _isRecording = false);

    if (pcmBytes.length < 1600) {
      setState(() {
        _errorText = bn
            ? 'খুব ছোট অডিও — একটু স্পষ্ট করে ১–২ সেকেন্ড বলুন।'
            : 'Audio too short — please speak clearly for at least 1–2 seconds.';
      });
      return;
    }

    final Uint8List wavBytes = wrapPcm16AsWav(pcmBytes, sampleRate: 8000);
    await _runAiParse(audioWavBytes: wavBytes);
  }

  Future<void> _pasteAndAnalyzeSms() async {
    String? clip;
    try {
      final ClipboardData? data = await Clipboard.getData(Clipboard.kTextPlain)
          .timeout(const Duration(milliseconds: 500));
      clip = data?.text?.trim();
    } catch (_) {
      clip = null;
    }
    if (clip != null && clip.isNotEmpty) {
      _textController.text = clip;
      await _runAiParse(text: clip);
    }
  }

  Future<void> _pickReceiptImage(ImageSource source) async {
    final bool bn = ref.read(appLocaleProvider) == AppLocale.bn;
    if (_isAnalyzing || _isSaving) return;

    try {
      final XFile? file = await _imagePicker.pickImage(
        source: source,
        maxWidth: 1280,
        imageQuality: 72,
      );
      if (file == null) return;
      final Uint8List bytes = await file.readAsBytes();
      if (!mounted || bytes.isEmpty) return;

      setState(() {
        _receiptBytes = bytes;
        _errorText = null;
      });
      await _runAiParse(imageBytes: bytes);
    } catch (e) {
      if (mounted) {
        setState(() {
          _errorText = bn
              ? 'ছবি নেওয়া যায়নি: $e'
              : 'Could not pick receipt image: $e';
        });
      }
    }
  }

  Future<void> _runAiParse({
    Uint8List? audioWavBytes,
    Uint8List? imageBytes,
    String? text,
  }) async {
    final AppLocale locale = ref.read(appLocaleProvider);
    final bool bn = locale == AppLocale.bn;

    _lastAudioWavBytes = audioWavBytes;
    _lastImageBytes = imageBytes;
    _lastText = text;

    setState(() {
      _isAnalyzing = true;
      _errorText = null;
      _result = null;
    });

    try {
      final AiParseResult res =
          await ref.read(aiVoiceRepositoryProvider).parseWithAi(
                audioWavBytes: audioWavBytes,
                imageBytes: imageBytes,
                text: text,
                accounts: widget.metadata.accounts,
                members: widget.metadata.members,
                locale: locale,
              );
      if (!mounted) return;
      if (res.entries.isEmpty) {
        setState(() {
          _isAnalyzing = false;
          _result = res;
          _errorText = bn
              ? 'কোনো লেনদেন শনাক্ত করা যায়নি। অ্যামাউন্ট ও খাতের নাম স্পষ্ট করে আবার বলুন।'
              : 'No transaction detected. Please mention the amount and category clearly.';
        });
        return;
      }
      setState(() {
        _isAnalyzing = false;
        _result = res;
      });
    } on AiVoiceException catch (e) {
      if (!mounted) return;
      setState(() {
        _isAnalyzing = false;
        if (e.code == 'GEMINI_API_KEY_NOT_CONFIGURED') {
          _errorText = bn
              ? 'সার্ভারে এখনো Gemini API Key সেট করা হয়নি।'
              : 'Gemini API key is not configured on the server yet.';
        } else {
          _errorText = bn
              ? 'AI বিশ্লেষণ ব্যর্থ হয়েছে: ${e.message}'
              : 'AI analysis failed: ${e.message}';
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isAnalyzing = false;
        _errorText = bn
            ? 'AI-এর সাথে সংযোগ করা যায়নি। ইন্টারনেট চেক করে আবার চেষ্টা করুন।'
            : 'Could not reach AI service. Check internet and try again.';
      });
    }
  }

  Future<void> _directSaveAll() async {
    final List<AiParsedEntryItem> entries =
        _result?.entries ?? const <AiParsedEntryItem>[];
    if (entries.isEmpty || _isSaving) return;

    final bool bn = ref.read(appLocaleProvider) == AppLocale.bn;
    final List<FamilyAccount> allAccounts = widget.metadata.accounts;
    final FamilyAccount? defaultWallet = allAccounts
        .where(
          (FamilyAccount a) =>
              !a.isArchived &&
              a.accountType == AccountType.asset &&
              (a.subtype == AccountSubtype.cash ||
                  a.subtype == AccountSubtype.bank ||
                  a.subtype == AccountSubtype.mfs),
        )
        .firstOrNull;
    final FamilyAccount? defaultExpenseCat = allAccounts
        .where(
          (FamilyAccount a) =>
              !a.isArchived && a.accountType == AccountType.expense,
        )
        .firstOrNull;
    // Checked for every entry first, so nothing is half-saved. A category is
    // never guessed.
    if (entries.any(
      (AiParsedEntryItem e) =>
          e.txKind != TxKind.transfer && e.categoryId == null,
    )) {
      setState(() {
        _errorText = bn
            ? 'ক্যাটাগরি বোঝা যায়নি — "এডিট" চেপে বেছে নিন।'
            : 'Category not recognised — tap Edit to choose it.';
      });
      return;
    }

    setState(() {
      _isSaving = true;
      _errorText = null;
    });

    try {
      final TransactionsRepository txRepo =
          ref.read(transactionsRepositoryProvider);
      int posted = 0;

      for (final AiParsedEntryItem item in entries) {
        String? fromId;
        String? toId;
        if (item.txKind == TxKind.expense) {
          fromId = item.fromAccountId ??
              (item.isSplit ? item.fundingSplits.first.accountId : null) ??
              defaultWallet?.id;
          toId = item.categoryId;
        } else if (item.txKind == TxKind.income) {
          fromId = item.categoryId;
          toId = item.toAccountId ?? defaultWallet?.id;
        } else {
          fromId = item.fromAccountId ?? defaultWallet?.id;
          toId = item.toAccountId;
        }

        if (fromId == null || toId == null || fromId == toId) {
          throw StateError(
            bn
                ? 'অ্যাকাউন্ট বা ক্যাটাগরি অসম্পূর্ণ — "এডিট" চেপে একবার চেক করে সেভ করুন।'
                : 'Missing account or category — tap Edit to complete before saving.',
          );
        }

        String? feeCatId;
        if (item.txKind == TxKind.transfer && item.feePaisa > 0) {
          feeCatId = allAccounts
                  .where(
                    (FamilyAccount a) =>
                        !a.isArchived &&
                        a.accountType == AccountType.expense &&
                        (a.name.contains('চার্জ') ||
                            a.name.toLowerCase().contains('charge') ||
                            a.name.toLowerCase().contains('fee')),
                  )
                  .firstOrNull
                  ?.id ??
              defaultExpenseCat?.id;
        }

        final String postedEntryId = await txRepo.postTransaction(
          PostTransactionRequest(
            familyId: widget.membership.family.id,
            clientTxId: _uuid.v4(),
            txKind: item.txKind,
            amountPaisa: item.amountPaisa,
            fromAccountId: fromId,
            toAccountId: toId,
            entryDate: item.entryDate,
            attributedMemberId:
                item.attributedMemberId ?? widget.membership.member.id,
            description:
                item.note.isNotEmpty ? item.note : item.summary,
            fundingSplits: item.isSplit ? item.fundingSplits : null,
            feePaisa: item.txKind == TxKind.transfer ? item.feePaisa : 0,
            feeExpenseAccountId: feeCatId,
          ),
        );
        // If a receipt photo was scanned and vault saving is enabled, upload &
        // attach to the first posted transaction with optional warranty expiry.
        if (posted == 0 && _receiptBytes != null && _saveReceiptToVault) {
          await ref.read(receiptRepositoryProvider).uploadAndSaveReceipt(
                familyId: widget.membership.family.id,
                entryId: postedEntryId,
                imageBytes: _receiptBytes!,
                merchantName: _result?.transcript.isNotEmpty == true
                    ? _result!.transcript
                    : item.note,
                amountPaisa: item.amountPaisa,
                entryDate: item.entryDate,
                warrantyMonths: _warrantyMonths,
                note: item.note.isNotEmpty ? item.note : item.summary,
              );
          ref.invalidate(familyReceiptsProvider);
        }
        posted++;
      }

      ref.invalidate(familyLedgerMetadataProvider);
      ref.invalidate(dashboardSummaryProvider);
      ref.invalidate(transactionsListProvider);
      ref.invalidate(monthlyReportProvider);
      ref.invalidate(periodReportProvider);

      if (mounted) {
        Navigator.of(context).pop(AiVoiceSheetOutcome.saved(posted));
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isSaving = false;
          _errorText = e.toString().replaceFirst('Bad state: ', '');
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final AppLocale locale = ref.watch(appLocaleProvider);
    final bool bn = locale == AppLocale.bn;
    final String symbol = widget.membership.family.currencySymbol;
    final double keyboardInset = MediaQuery.of(context).viewInsets.bottom;
    final double navInset = MediaQuery.of(context).viewPadding.bottom;
    final double bottomPad =
        (keyboardInset > 0 ? keyboardInset : navInset) + 18;

    final Map<String, FamilyAccount> accountById = <String, FamilyAccount>{
      for (final FamilyAccount a in widget.metadata.accounts) a.id: a,
    };
    final Map<String, FamilyMember> memberById = <String, FamilyMember>{
      for (final FamilyMember m in widget.metadata.members) m.id: m,
    };

    final List<AiParsedEntryItem> entries =
        _result?.entries ?? const <AiParsedEntryItem>[];

    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.90,
      ),
      child: Container(
        decoration: BoxDecoration(
          color: AppColors.surfaceMuted,
          borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            // Option 1 Dark-Teal AI Header + Pulsing Mic Orb
            Container(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: <Color>[AppColors.heroDeep, AppColors.heroStart],
                ),
              ),
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 18),
              child: Column(
                children: <Widget>[
                  Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.35),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: <Widget>[
                      const Icon(
                        Icons.auto_awesome_rounded,
                        color: Colors.white,
                        size: 20,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          bn ? 'AI ভয়েস ও SMS অ্যাসিস্ট্যান্ট' : 'AI Voice & SMS Assistant',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: AppText.title,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.16),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: const Text(
                          'Gemini AI',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: AppText.caption,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
                      IconButton(
                        onPressed: () => Navigator.of(context).pop(),
                        icon: const Icon(
                          Icons.close_rounded,
                          color: Colors.white,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  // 3-mode pill toggle: Voice | Receipt | SMS
                  Container(
                    padding: const EdgeInsets.all(3),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Row(
                      children: <Widget>[
                        Expanded(
                          child: _ModeTab(
                            label: bn ? '🎙️ ভয়েস' : '🎙️ Voice',
                            selected: _mode == AiInputMode.voice,
                            onTap: () =>
                                setState(() => _mode = AiInputMode.voice),
                          ),
                        ),
                        Expanded(
                          child: _ModeTab(
                            label: bn ? '📷 রিসিট' : '📷 Receipt',
                            selected: _mode == AiInputMode.receipt,
                            onTap: () =>
                                setState(() => _mode = AiInputMode.receipt),
                          ),
                        ),
                        Expanded(
                          child: _ModeTab(
                            label: bn ? '📋 SMS' : '📋 SMS',
                            selected: _mode == AiInputMode.sms,
                            onTap: () =>
                                setState(() => _mode = AiInputMode.sms),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  if (_mode == AiInputMode.voice)
                    _buildVoiceOrbSection(bn)
                  else if (_mode == AiInputMode.receipt)
                    _buildReceiptCaptureSection(bn)
                  else
                    _buildSmsInputSection(bn),
                ],
              ),
            ),

            // Lower area: AI Transcript + Smart Action Cards
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    if (_isAnalyzing) ...<Widget>[
                      const SizedBox(height: 16),
                      Center(
                        child: CircularProgressIndicator(
                          color: AppColors.indigoStart,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        bn
                            ? '✨ Gemini AI আপনার কথা বুঝে এন্ট্রি সাজাচ্ছে…'
                            : '✨ Gemini AI is understanding your entry…',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: AppText.label,
                          fontWeight: FontWeight.w600,
                          color: AppColors.indigoStart,
                        ),
                      ),
                      const SizedBox(height: 16),
                    ],
                    if (_errorText != null) ...<Widget>[
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: AppColors.expenseSoft,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: AppColors.expenseLine),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: <Widget>[
                            Text(
                              _errorText!,
                              style: TextStyle(
                                color: AppColors.expenseRed,
                                fontSize: AppText.label,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            if (_lastAudioWavBytes != null ||
                                _lastImageBytes != null ||
                                (_lastText != null &&
                                    _lastText!.isNotEmpty)) ...<Widget>[
                              const SizedBox(height: 8),
                              OutlinedButton.icon(
                                onPressed: _isAnalyzing
                                    ? null
                                    : () => _runAiParse(
                                        audioWavBytes: _lastAudioWavBytes,
                                        imageBytes: _lastImageBytes,
                                        text: _lastText,
                                      ),
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: AppColors.indigoStart,
                                  side: BorderSide(
                                    color: AppColors.indigoStart,
                                  ),
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 8,
                                  ),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                ),
                                icon: const Icon(
                                  Icons.refresh_rounded,
                                  size: 16,
                                ),
                                label: Text(
                                  bn
                                      ? 'আবার চেষ্টা করুন (অডিও সেভ আছে)'
                                      : 'Retry (Audio Preserved)',
                                  style: const TextStyle(
                                    fontSize: AppText.small,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(height: 10),
                    ],
                    if (_result != null &&
                        _result!.transcript.isNotEmpty) ...<Widget>[
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 9,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.cardWhite,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: AppColors.borderSubtle),
                        ),
                        child: Text(
                          '“${_result!.transcript}”',
                          style: TextStyle(
                            fontSize: AppText.label,
                            fontStyle: FontStyle.italic,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                    ],
                    for (final AiParsedEntryItem entry in entries) ...<Widget>[
                      _SmartActionCard(
                        entry: entry,
                        accountById: accountById,
                        memberById: memberById,
                        symbol: symbol,
                        locale: locale,
                      ),
                      const SizedBox(height: 10),
                    ],
                    if (_receiptBytes != null && entries.isNotEmpty) ...<Widget>[
                      _buildWarrantyTrackerCard(bn, locale),
                      const SizedBox(height: 10),
                    ],
                    if (!_isAnalyzing && entries.isEmpty && _errorText == null)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        child: Text(
                          bn
                              ? 'উদাহরণ: “ব্র্যাক ব্যাংক থেকে ২ হাজার ৪৫০ টাকা বিদ্যুৎ বিল দিয়েছি গতকাল” বা “বিকাশ থেকে ৫ হাজার ক্যাশ আউট করলাম ৯২ টাকা ৫০ পয়সা ফি”'
                              : 'Example: "Paid 2,450 electricity bill from Brac Bank yesterday" or "Cash out 5,000 from bKash with 92.50 fee"',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: AppText.label,
                            color: AppColors.textSecondary,
                            height: 1.45,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),

            // Sticky safe-area footer when AI has produced action card(s)
            if (entries.isNotEmpty)
              Container(
                padding: EdgeInsets.fromLTRB(16, 10, 16, bottomPad),
                decoration: BoxDecoration(
                  color: AppColors.cardWhite,
                  border: Border(top: BorderSide(color: AppColors.borderSubtle)),
                ),
                child: Row(
                  children: <Widget>[
                    if (entries.length == 1) ...<Widget>[
                      Expanded(
                        child: OutlinedButton.icon(
                          key: const Key('ai_voice_edit_btn'),
                          onPressed: _isSaving
                              ? null
                              : () => Navigator.of(context).pop(
                                    AiVoiceSheetOutcome.edit(entries.first),
                                  ),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: AppColors.textPrimary,
                            side: BorderSide(color: AppColors.borderSubtle),
                            padding: const EdgeInsets.symmetric(vertical: 13),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                          ),
                          icon: const Icon(Icons.edit_outlined, size: 17),
                          label: Text(
                            bn ? 'এডিট' : 'Edit',
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                    ],
                    Expanded(
                      flex: 2,
                      child: FilledButton.icon(
                        key: const Key('ai_voice_direct_save_btn'),
                        onPressed: _isSaving ? null : _directSaveAll,
                        style: FilledButton.styleFrom(
                          backgroundColor: AppColors.brandFill,
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 13),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                        icon: _isSaving
                            ? const SizedBox(
                                width: 17,
                                height: 17,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                            : const Icon(Icons.check_circle_rounded, size: 18),
                        label: Text(
                          entries.length > 1
                              ? (bn
                                    ? 'সবগুলো সেভ করুন (${PaisaFormatter.toLocalizedDigits(entries.length.toString(), locale)})'
                                    : 'Save all (${entries.length})')
                              : (_receiptBytes != null && _saveReceiptToVault
                                    ? (bn
                                          ? (_warrantyMonths != null
                                                ? 'রিসিট ও ওয়ারেন্টি সেভ'
                                                : 'রিসিটসহ সেভ করুন')
                                          : (_warrantyMonths != null
                                                ? 'Save Receipt & Warranty'
                                                : 'Save with Receipt'))
                                    : (bn ? 'সরাসরি সেভ করুন' : 'Save directly')),
                          style: const TextStyle(
                            fontSize: AppText.body,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              )
            else
              SizedBox(height: bottomPad - 10),
          ],
        ),
      ),
    );
  }

  Widget _buildVoiceOrbSection(bool bn) {
    final String timerText =
        '0:${_recordSeconds.toString().padLeft(2, '0')}';

    return Column(
      children: <Widget>[
        GestureDetector(
          key: const Key('ai_voice_mic_orb'),
          onTap: _toggleRecording,
          child: AnimatedBuilder(
            animation: _pulseController,
            builder: (BuildContext context, Widget? child) {
              final double spread =
                  _isRecording ? 8 + (_pulseController.value * 14) : 6;
              return Container(
                width: 76,
                height: 76,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: _isRecording ? AppColors.expenseFill : AppColors.cardWhite,
                  boxShadow: <BoxShadow>[
                    BoxShadow(
                      color: (_isRecording ? AppColors.expenseRed : Colors.white)
                          .withValues(alpha: 0.28),
                      blurRadius: spread,
                      spreadRadius: spread * 0.6,
                    ),
                  ],
                ),
                child: Icon(
                  _isRecording ? Icons.stop_rounded : Icons.mic_rounded,
                  size: 36,
                  color: _isRecording ? Colors.white : AppColors.indigoStart,
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 12),
        Text(
          _isRecording
              ? (bn
                    ? '🔴 শুনছি ($timerText) — শেষ হলে আবার ট্যাপ করুন'
                    : '🔴 Listening ($timerText) — tap again when done')
              : (bn
                    ? 'মাইকে ট্যাপ করে স্বাভাবিকভাবে বাংলায় বলুন'
                    : 'Tap the mic and speak naturally'),
          textAlign: TextAlign.center,
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.94),
            fontSize: AppText.label,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }

  Widget _buildReceiptCaptureSection(bool bn) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.white.withValues(alpha: 0.32)),
      ),
      child: Column(
        children: <Widget>[
          if (_receiptBytes != null) ...<Widget>[
            ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: Image.memory(
                _receiptBytes!,
                height: 82,
                width: 82,
                fit: BoxFit.cover,
              ),
            ),
            const SizedBox(height: 8),
          ] else ...<Widget>[
            const Icon(
              Icons.receipt_long_rounded,
              color: Colors.white,
              size: 32,
            ),
            const SizedBox(height: 6),
            Text(
              bn
                  ? 'ক্যাশমেমো, বিল বা ওয়ারেন্টি স্লিপের ছবি দিন'
                  : 'Capture or choose a cash memo or bill photo',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.94),
                fontSize: AppText.small,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 10),
          ],
          Row(
            children: <Widget>[
              Expanded(
                child: FilledButton.icon(
                  key: const Key('ai_receipt_camera_btn'),
                  onPressed: _isAnalyzing
                      ? null
                      : () => _pickReceiptImage(ImageSource.camera),
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.heroButton,
                    foregroundColor: AppColors.indigoStart,
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  icon: const Icon(Icons.camera_alt_rounded, size: 17),
                  label: Text(
                    bn ? 'ক্যামেরা' : 'Camera',
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton.icon(
                  key: const Key('ai_receipt_gallery_btn'),
                  onPressed: _isAnalyzing
                      ? null
                      : () => _pickReceiptImage(ImageSource.gallery),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.white,
                    side: BorderSide(
                      color: Colors.white.withValues(alpha: 0.45),
                    ),
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  icon: const Icon(Icons.photo_library_rounded, size: 17),
                  label: Text(
                    bn ? 'গ্যালারি' : 'Gallery',
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildWarrantyTrackerCard(bool bn, AppLocale locale) {
    final List<({int? months, String bnLabel, String enLabel})> options =
        <({int? months, String bnLabel, String enLabel})>[
      (months: null, bnLabel: 'নেই', enLabel: 'None'),
      (months: 6, bnLabel: '৬ মাস', enLabel: '6m'),
      (months: 12, bnLabel: '১ বছর', enLabel: '1 yr'),
      (months: 24, bnLabel: '২ বছর', enLabel: '2 yrs'),
      (months: 36, bnLabel: '৩ বছর', enLabel: '3 yrs'),
    ];

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.warningSoft,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.warningLine),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(
                Icons.verified_user_rounded,
                color: AppColors.warningText,
                size: 18,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  bn
                      ? 'রিসিট ভল্ট ও ওয়ারেন্টি ট্র্যাকার'
                      : 'Receipt Vault & Warranty Tracker',
                  style: TextStyle(
                    fontSize: AppText.label,
                    fontWeight: FontWeight.w800,
                    color: AppColors.warningText,
                  ),
                ),
              ),
              Switch.adaptive(
                value: _saveReceiptToVault,
                activeThumbColor: AppColors.indigoStart,
                onChanged: (bool v) => setState(() {
                  _saveReceiptToVault = v;
                  if (!v) _warrantyMonths = null;
                }),
              ),
            ],
          ),
          if (_saveReceiptToVault) ...<Widget>[
            Text(
              bn
                  ? 'ওয়ারেন্টি মেয়াদ (ঐচ্ছিক — শেষ হওয়ার ৩০ দিন আগে রিমাইন্ডার পাবেন):'
                  : 'Warranty duration (optional — reminded 30 days before expiry):',
              style: TextStyle(
                fontSize: AppText.small,
                color: AppColors.warningText,
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: options.map((opt) {
                final bool selected = _warrantyMonths == opt.months;
                return ChoiceChip(
                  label: Text(
                    bn ? opt.bnLabel : opt.enLabel,
                    style: TextStyle(
                      fontSize: AppText.small,
                      fontWeight: FontWeight.w700,
                      color: selected ? Colors.white : AppColors.warningText,
                    ),
                  ),
                  selected: selected,
                  selectedColor: AppColors.brandFill,
                  backgroundColor: AppColors.cardWhite,
                  side: BorderSide(
                    color: selected
                        ? AppColors.indigoStart
                        : AppColors.warningLine,
                  ),
                  onSelected: (_) => setState(() => _warrantyMonths = opt.months),
                );
              }).toList(),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildSmsInputSection(bool bn) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Container(
          decoration: BoxDecoration(
            color: AppColors.cardWhite,
            borderRadius: BorderRadius.circular(14),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          child: TextField(
            key: const Key('ai_sms_input_field'),
            controller: _textController,
            maxLines: 3,
            minLines: 2,
            style: TextStyle(fontSize: AppText.label, color: AppColors.textPrimary),
            decoration: InputDecoration(
              border: InputBorder.none,
              hintText: bn
                  ? 'ব্যাংক/বিকাশ SMS পেস্ট করুন অথবা বাংলায় লিখুন…'
                  : 'Paste bank/bKash SMS or type a sentence…',
            ),
          ),
        ),
        const SizedBox(height: 10),
        Row(
          children: <Widget>[
            Expanded(
              child: OutlinedButton.icon(
                key: const Key('ai_sms_clipboard_btn'),
                onPressed: _isAnalyzing ? null : _pasteAndAnalyzeSms,
                style: OutlinedButton.styleFrom(
                  foregroundColor: Colors.white,
                  side: BorderSide(color: Colors.white.withValues(alpha: 0.4)),
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                icon: const Icon(Icons.content_paste_rounded, size: 16),
                label: Text(
                  bn ? 'পেস্ট করুন' : 'Paste',
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              flex: 2,
              child: FilledButton.icon(
                key: const Key('ai_sms_analyze_btn'),
                onPressed: _isAnalyzing
                    ? null
                    : () {
                        if (_textController.text.trim().isNotEmpty) {
                          _runAiParse(text: _textController.text.trim());
                        }
                      },
                style: FilledButton.styleFrom(
                  backgroundColor: AppColors.heroButton,
                  foregroundColor: AppColors.indigoStart,
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                icon: const Icon(Icons.auto_awesome_rounded, size: 16),
                label: Text(
                  bn ? 'AI বিশ্লেষণ করুন' : 'Analyze with AI',
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _ModeTab extends StatelessWidget {
  const _ModeTab({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 7),
        decoration: BoxDecoration(
          color: selected ? AppColors.cardWhite : Colors.transparent,
          borderRadius: BorderRadius.circular(9),
        ),
        child: Text(
          label,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: AppText.small,
            fontWeight: FontWeight.w700,
            color: selected ? AppColors.indigoStart : Colors.white,
          ),
        ),
      ),
    );
  }
}

class _SmartActionCard extends StatelessWidget {
  const _SmartActionCard({
    required this.entry,
    required this.accountById,
    required this.memberById,
    required this.symbol,
    required this.locale,
  });

  final AiParsedEntryItem entry;
  final Map<String, FamilyAccount> accountById;
  final Map<String, FamilyMember> memberById;
  final String symbol;
  final AppLocale locale;

  @override
  Widget build(BuildContext context) {
    final bool bn = locale == AppLocale.bn;
    final FamilyAccount? category =
        entry.categoryId != null ? accountById[entry.categoryId] : null;
    final FamilyAccount? fromAcc =
        entry.fromAccountId != null ? accountById[entry.fromAccountId] : null;
    final FamilyAccount? toAcc =
        entry.toAccountId != null ? accountById[entry.toAccountId] : null;
    final FamilyMember? member = entry.attributedMemberId != null
        ? memberById[entry.attributedMemberId]
        : null;

    final String title;
    final IconData icon;
    final Color iconColor;
    final Color amountColor;
    final String amountPrefix;

    if (entry.txKind == TxKind.transfer) {
      title =
          '${fromAcc?.name ?? (bn ? 'উৎস' : 'From')} → ${toAcc?.name ?? (bn ? 'গন্তব্য' : 'To')}';
      icon = Icons.swap_horiz_rounded;
      iconColor = AppColors.transferBlue;
      amountColor = AppColors.indigoStart;
      amountPrefix = '⇄ ';
    } else if (entry.txKind == TxKind.income) {
      title = category?.name ?? (bn ? 'আয় — ক্যাটাগরি বাকি' : 'Income — no category');
      icon = iconForSubCategory(
        name: title,
        group: category?.categoryGroup,
        accountType: AccountType.income,
      );
      iconColor = colorForSubCategory(
        name: title,
        group: category?.categoryGroup,
        accountType: AccountType.income,
      );
      amountColor = AppColors.incomeGreen;
      amountPrefix = '+';
    } else {
      title = category?.name ?? (bn ? 'খরচ' : 'Expense');
      icon = iconForSubCategory(
        name: title,
        group: category?.categoryGroup,
        accountType: AccountType.expense,
      );
      iconColor = colorForSubCategory(
        name: title,
        group: category?.categoryGroup,
        accountType: AccountType.expense,
      );
      amountColor = AppColors.expenseRed;
      amountPrefix = '-';
    }

    final String amountText =
        '$amountPrefix${PaisaFormatter.format(entry.amountPaisa, symbol: symbol, locale: locale)}';
    final String dateStr = PaisaFormatter.toLocalizedDigits(
      '${entry.entryDate.day}/${entry.entryDate.month}/${entry.entryDate.year}',
      locale,
    );

    final List<String> chips = <String>[
      entry.txKind == TxKind.expense
          ? (bn ? 'খরচ' : 'Expense')
          : (entry.txKind == TxKind.income
                ? (bn ? 'আয়' : 'Income')
                : (bn ? 'ট্রান্সফার' : 'Transfer')),
      dateStr,
      if (entry.txKind == TxKind.expense && fromAcc != null && !entry.isSplit)
        fromAcc.name,
      if (entry.txKind == TxKind.income && toAcc != null) toAcc.name,
      if (entry.feePaisa > 0)
        '${bn ? 'ফি' : 'Fee'}: ${PaisaFormatter.format(entry.feePaisa, symbol: symbol, locale: locale)}',
      if (member != null) member.displayName,
    ];

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.cardWhite,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppColors.indigoStart.withValues(alpha: 0.25)),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: AppColors.navyHeader.withValues(alpha: 0.06),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: iconColor.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(icon, color: iconColor, size: 22),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      title,
                      style: TextStyle(
                        fontSize: AppText.body,
                        fontWeight: FontWeight.w800,
                        color: AppColors.textPrimary,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (entry.note.isNotEmpty) ...<Widget>[
                      const SizedBox(height: 2),
                      Text(
                        entry.note,
                        style: TextStyle(
                          fontSize: AppText.small,
                          color: AppColors.textSecondary,
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Text(
                amountText,
                style: TextStyle(
                  fontSize: AppText.title,
                  fontWeight: FontWeight.w800,
                  color: amountColor,
                ),
              ),
            ],
          ),
          if (entry.isSplit) ...<Widget>[
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: AppColors.tealSoft,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    bn ? 'স্প্লিট পেমেন্ট:' : 'Split payment:',
                    style: TextStyle(
                      fontSize: AppText.caption,
                      fontWeight: FontWeight.w700,
                      color: AppColors.indigoStart,
                    ),
                  ),
                  const SizedBox(height: 3),
                  for (final FundingSplitInput s in entry.fundingSplits)
                    Text(
                      '• ${accountById[s.accountId]?.name ?? s.accountId}: ${PaisaFormatter.format(s.amountPaisa, symbol: symbol, locale: locale)}',
                      style: TextStyle(
                        fontSize: AppText.small,
                        fontWeight: FontWeight.w600,
                        color: AppColors.textPrimary,
                      ),
                    ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 10),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: chips
                .map(
                  (String c) => Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: AppColors.tealSoft,
                      borderRadius: BorderRadius.circular(7),
                    ),
                    child: Text(
                      c,
                      style: TextStyle(
                        fontSize: AppText.caption,
                        fontWeight: FontWeight.w700,
                        color: AppColors.indigoStart,
                      ),
                    ),
                  ),
                )
                .toList(),
          ),
        ],
      ),
    );
  }
}
