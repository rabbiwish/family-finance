import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:record/record.dart';
import 'package:share_plus/share_plus.dart';
import 'package:uuid/uuid.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/models/accounting_models.dart';
import '../../core/money/paisa_formatter.dart';
import '../../core/network/offline_error.dart';
import '../../core/supabase/supabase_client_provider.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/grouped_category_picker.dart';
import '../dashboard/dashboard_provider.dart';
import '../onboarding/onboarding_repository.dart';
import '../transactions/ai_voice_service.dart';
import '../transactions/transaction_detail_sheet.dart';
import '../transactions/transactions_repository.dart';
import 'ai_assistant_models.dart';
import 'ai_assistant_repository.dart';
import 'assistant_action_runner.dart';
import 'assistant_answer_widgets.dart';

/// The AI assistant chat: text, voice or receipt photo in; an answer that
/// appears while it is written, with figures, a chart and tappable entries,
/// plus cards that change the ledger only after the user confirms them.
class AiAssistantScreen extends ConsumerStatefulWidget {
  const AiAssistantScreen({super.key});

  @override
  ConsumerState<AiAssistantScreen> createState() => _AiAssistantScreenState();
}

class _AiAssistantScreenState extends ConsumerState<AiAssistantScreen> {
  static const Uuid _uuid = Uuid();

  final TextEditingController _inputCtrl = TextEditingController();
  final ScrollController _scrollCtrl = ScrollController();
  final AudioRecorder _recorder = AudioRecorder();
  final ImagePicker _imagePicker = ImagePicker();

  List<AssistantMessage> _messages = <AssistantMessage>[];
  bool _isSending = false;
  bool _isRecording = false;
  int _recordSeconds = 0;
  Timer? _recordTimer;
  StreamSubscription<Uint8List>? _audioSub;
  BytesBuilder? _pcmBuffer;

  String? _errorText;
  String? _lastFailedText;
  Uint8List? _lastFailedAudio;
  Uint8List? _lastFailedImage;
  final Set<String> _executingActionKeys = <String>{};

  /// The answer being written right now.
  StreamSubscription<AssistantEvent>? _answerSub;
  String _liveText = '';
  bool _lookingUp = false;

  /// One id per card, kept across retries so nothing is saved twice.
  final Map<String, String> _clientTxIds = <String, String>{};
  final Map<String, AssistantUndo> _undo = <String, AssistantUndo>{};

  final AssistantSpeaker _speaker = AssistantSpeaker();
  String? _speakingId;

  @override
  void initState() {
    super.initState();
    _messages = List<AssistantMessage>.from(
      ref.read(aiAssistantRepositoryProvider).loadHistory(),
    );
    _inputCtrl.addListener(() {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _recordTimer?.cancel();
    unawaited(_answerSub?.cancel());
    unawaited(_speaker.stop());
    unawaited(_audioSub?.cancel());
    unawaited(_recorder.dispose());
    _inputCtrl.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollCtrl.hasClients) {
        _scrollCtrl.animateTo(
          _scrollCtrl.position.maxScrollExtent,
          duration: const Duration(milliseconds: 260),
          curve: Curves.easeOut,
        );
      }
    });
  }

  void _sendRequest({
    String? text,
    Uint8List? audioWavBytes,
    Uint8List? imageBytes,
  }) {
    final AppLocale locale = ref.read(appLocaleProvider);
    final bool bn = locale == AppLocale.bn;
    final String trimmed = (text ?? '').trim();
    if (trimmed.isEmpty && audioWavBytes == null && imageBytes == null) return;
    if (_isSending) return;

    final String userBubbleText = trimmed.isNotEmpty
        ? trimmed
        : audioWavBytes != null
        ? (bn ? '🎙️ ভয়েস মেসেজ…' : '🎙️ Voice message…')
        : (bn ? '📷 রিসিট/ছবি পাঠানো হয়েছে' : '📷 Photo sent');

    final AssistantMessage userMsg = AssistantMessage(
      id: _uuid.v4(),
      isUser: true,
      text: userBubbleText,
      isVoice: audioWavBytes != null,
      createdAt: DateTime.now(),
    );

    final List<AssistantMessage> prevHistory = List<AssistantMessage>.from(
      _messages,
    );

    _inputCtrl.clear();
    _lastFailedText = text;
    _lastFailedAudio = audioWavBytes;
    _lastFailedImage = imageBytes;

    setState(() {
      _messages.add(userMsg);
      _isSending = true;
      _liveText = '';
      _lookingUp = false;
      _errorText = null;
    });
    _scrollToBottom();

    _answerSub = ref
        .read(aiAssistantRepositoryProvider)
        .ask(
          text: trimmed.isNotEmpty ? trimmed : null,
          audioWavBytes: audioWavBytes,
          imageBytes: imageBytes,
          history: prevHistory,
          locale: locale,
        )
        .listen(
          (AssistantEvent event) {
            if (!mounted) return;
            switch (event) {
              case AssistantDelta(:final String text):
                setState(() => _liveText += text);
                _followAnswer();
              case AssistantReset():
                setState(() => _liveText = '');
              case AssistantLookingUp():
                setState(() => _lookingUp = true);
              case AssistantDone(:final AssistantResponse response):
                _finishAnswer(response, userMsg, bn);
            }
          },
          onError: (Object e) => _failAnswer(e, userMsg, bn),
          cancelOnError: true,
        );
  }

  void _finishAnswer(AssistantResponse res, AssistantMessage userMsg, bool bn) {
    // Show what was heard instead of the voice placeholder.
    if (userMsg.isVoice && res.transcript.isNotEmpty) {
      final int idx = _messages.indexWhere(
        (AssistantMessage m) => m.id == userMsg.id,
      );
      if (idx >= 0) _messages[idx] = userMsg.copyWith(text: res.transcript);
    }
    String text = res.replyText.isNotEmpty
        ? res.replyText
        : (bn ? 'বুঝেছি! নিচে দেখে নিন:' : 'Got it! See below:');
    if (res.incomplete) {
      text += bn ? '\n\nসব কার্ড তৈরি করা যায়নি। বাদ পড়াটা আরেকবার বলুন।' : '\n\nNot every card could be prepared. Please repeat what is missing.';
    }
    setState(() {
      _messages.add(
        AssistantMessage(
          id: _uuid.v4(),
          isUser: false,
          text: text,
          highlights: res.highlights,
          actions: res.actions,
          chart: res.chart,
          entries: res.entries,
          followUps: res.followUps,
          requestId: res.requestId,
          createdAt: DateTime.now(),
        ),
      );
      _isSending = false;
      _liveText = '';
      _lastFailedText = null;
      _lastFailedAudio = null;
      _lastFailedImage = null;
    });
    unawaited(ref.read(aiAssistantRepositoryProvider).saveHistory(_messages));
    _scrollToBottom();
  }

  void _failAnswer(Object e, AssistantMessage userMsg, bool bn) {
    if (!mounted) return;
    setState(() {
      // Retry adds the question again, so it must not stay twice.
      _messages.removeWhere((AssistantMessage m) => m.id == userMsg.id);
      if (_inputCtrl.text.isEmpty && (_lastFailedText ?? '').isNotEmpty) {
        _inputCtrl.text = _lastFailedText!;
      }
      _isSending = false;
      _liveText = '';
      _errorText = _answerError(e, bn);
    });
    _scrollToBottom();
  }

  String _answerError(Object e, bool bn) {
    final String code = e is AiVoiceException ? e.code : '';
    switch (code) {
      case 'GEMINI_API_KEY_NOT_CONFIGURED':
        return bn
            ? 'সার্ভারে এখনো Gemini API Key বসানো হয়নি।'
            : 'Gemini API key is not configured on the server yet.';
      case 'AI_KEY_REJECTED':
        return bn
            ? 'Gemini চাবিটা কাজ করছে না। Super Admin থেকে চাবি দেখুন।'
            : 'The Gemini key was rejected. Check it in Super Admin.';
      case 'AI_QUOTA':
        return bn
            ? 'AI-এর এখনকার সীমা শেষ। এক মিনিট পর আবার চেষ্টা করুন।'
            : 'The AI limit is used up for now. Try again in a minute.';
      case 'UNAUTHORIZED':
      case 'NO_ACTIVE_FAMILY':
        return bn
            ? 'লগইনের মেয়াদ শেষ। একবার লগআউট করে আবার লগইন করুন।'
            : 'Your session has expired. Sign out and in again.';
    }
    if (code.isEmpty && isOfflineError(e)) {
      return bn
          ? 'ইন্টারনেট নেই। আপনার প্রশ্ন রাখা আছে, সংযোগ এলে আবার চেষ্টা করুন।'
          : 'No internet. Your message is kept; retry when connected.';
    }
    return bn
        ? 'AI এখন ব্যস্ত, উত্তর আসেনি। আপনার প্রশ্ন রাখা আছে, আবার চেষ্টা করুন।'
        : 'The AI is busy and did not answer. Your message is kept; retry.';
  }

  Future<void> _stopAnswer() async {
    final StreamSubscription<AssistantEvent>? sub = _answerSub;
    _answerSub = null;
    setState(() {
      if (_liveText.trim().isNotEmpty) {
        _messages.add(
          AssistantMessage(
            id: _uuid.v4(),
            isUser: false,
            text: _liveText.trim(),
            createdAt: DateTime.now(),
          ),
        );
      }
      _isSending = false;
      _liveText = '';
    });
    await sub?.cancel();
  }

  /// Keeps the growing answer in view unless the user scrolled up to read.
  void _followAnswer() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scrollCtrl.hasClients) return;
      final ScrollPosition p = _scrollCtrl.position;
      if (p.maxScrollExtent - p.pixels < 160) {
        _scrollCtrl.jumpTo(p.maxScrollExtent);
      }
    });
  }

  void _say(String text, {bool error = false, SnackBarAction? action}) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(text),
          backgroundColor: error ? AppColors.expenseFill : AppColors.brandFill,
          behavior: SnackBarBehavior.floating,
          persist: false,
          action: action,
        ),
      );
  }

  Future<void> _toggleSpeak(AssistantMessage msg, bool bn) async {
    final bool wasThis = _speakingId == msg.id;
    setState(() => _speakingId = null);
    await _speaker.stop();
    if (wasThis || !mounted) return;
    setState(() => _speakingId = msg.id);
    bool ok = false;
    try {
      ok = await _speaker.speak(
        msg.text,
        bengali: bn,
        onDone: () {
          if (mounted && _speakingId == msg.id) {
            setState(() => _speakingId = null);
          }
        },
      );
    } catch (_) {}
    if (!ok && mounted) {
      setState(() => _speakingId = null);
      _say(
        bn
            ? 'এই ফোনে বাংলা ভয়েস নেই। ফোনের Text-to-speech সেটিংসে বাংলা যোগ করুন।'
            : 'This phone has no English voice installed.',
        error: true,
      );
    }
  }

  void _rate(AssistantMessage msg, int value) {
    final int next = msg.rating == value ? 0 : value;
    final int i = _messages.indexWhere((AssistantMessage m) => m.id == msg.id);
    if (i < 0) return;
    setState(() => _messages[i] = msg.copyWith(rating: next));
    final AiAssistantRepository repo = ref.read(aiAssistantRepositoryProvider);
    unawaited(repo.saveHistory(_messages));
    unawaited(repo.rate(msg.requestId, next).catchError((Object _) {}));
  }

  /// Opens the ordinary detail sheet, with its own edit and void buttons.
  Future<void> _openEntry(String id, String date) async {
    final bool bn = ref.read(appLocaleProvider) == AppLocale.bn;
    final ActiveFamilyContext? membership = ref
        .read(currentMembershipProvider)
        .value;
    if (membership == null || date.length < 7) return;
    try {
      final JournalEntrySummary? entry =
          (await ref
                  .read(transactionsRepositoryProvider)
                  .listTransactions(
                    membership.family.id,
                    TransactionFilter(yearMonth: date.substring(0, 7)),
                  ))
              .where((JournalEntrySummary e) => e.id == id)
              .firstOrNull;
      if (!mounted) return;
      if (entry == null) {
        _say(
          bn
              ? 'এন্ট্রিটা আগেই বদলানো বা বাতিল হয়েছে।'
              : 'This entry was already changed or cancelled.',
          error: true,
        );
        return;
      }
      await showTransactionDetailSheet(context, entry: entry);
    } catch (e) {
      if (mounted) _say(assistantSaveError(e, bn: bn), error: true);
    }
  }

  Future<void> _toggleVoiceRecording() async {
    final bool bn = ref.read(appLocaleProvider) == AppLocale.bn;
    if (_isSending) return;

    if (_isRecording) {
      _recordTimer?.cancel();
      try {
        await _recorder.stop();
      } catch (_) {}
      await _audioSub?.cancel();
      _audioSub = null;
      final Uint8List pcm = _pcmBuffer?.takeBytes() ?? Uint8List(0);
      _pcmBuffer = null;
      if (!mounted) return;
      setState(() => _isRecording = false);

      if (pcm.length < 1600) {
        setState(() {
          _errorText = bn
              ? 'খুব ছোট অডিও — একটু স্পষ্ট করে ১–২ সেকেন্ড বলুন।'
              : 'Audio too short — speak clearly for at least 1–2 seconds.';
        });
        return;
      }
      final Uint8List wav = wrapPcm16AsWav(pcm, sampleRate: 8000);
      _sendRequest(audioWavBytes: wav);
      return;
    }

    try {
      final bool hasPerm = await _recorder.hasPermission();
      if (!hasPerm) {
        if (mounted) {
          setState(() {
            _errorText = bn
                ? 'মাইক্রোফোন পারমিশন অনুমতি দিন।'
                : 'Please grant microphone permission.';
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
          unawaited(_toggleVoiceRecording());
        }
      });
      setState(() {
        _isRecording = true;
        _errorText = null;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _isRecording = false;
          _errorText = bn
              ? 'মাইক্রোফোন চালু করা যায়নি: $e'
              : 'Could not start microphone: $e';
        });
      }
    }
  }

  Future<void> _pickPhoto() async {
    if (_isSending || _isRecording) return;
    try {
      final XFile? file = await _imagePicker.pickImage(
        source: ImageSource.gallery,
        maxWidth: 1280,
        imageQuality: 72,
      );
      if (file == null) return;
      final Uint8List bytes = await file.readAsBytes();
      if (bytes.isEmpty || !mounted) return;
      _sendRequest(imageBytes: bytes);
    } catch (_) {}
  }

  /// Returns whether the card was saved. [quiet] is used by "save all".
  Future<bool> _executeAction(
    String messageId,
    int actionIndex,
    AssistantAction action, {
    bool quiet = false,
  }) async {
    final bool bn = ref.read(appLocaleProvider) == AppLocale.bn;
    final String key = '$messageId:$actionIndex';
    if (_executingActionKeys.contains(key)) return false;
    if (action.actionType == AssistantActionType.editEntry &&
        !action.isSimpleEntry) {
      await _openEntry(action.entryId, action.original['date'].toString());
      return false;
    }

    setState(() => _executingActionKeys.add(key));
    try {
      final AssistantUndo? undo = await AssistantActionRunner(
        ref,
        bn: bn,
      ).run(action, _clientTxIds.putIfAbsent(key, _uuid.v4));
      if (!mounted) return true;
      if (undo != null) _undo[key] = undo;
      _updateActionStatus(messageId, actionIndex, 'executed');
      if (!quiet) {
        _say(
          bn ? '✓ সেভ হয়েছে' : '✓ Saved',
          action: undo == null
              ? null
              : SnackBarAction(
                  label: bn ? 'ফিরিয়ে নিন' : 'Undo',
                  textColor: Colors.white,
                  onPressed: () => _undoAction(messageId, actionIndex),
                ),
        );
      }
      return true;
    } catch (e) {
      if (mounted) _say(assistantSaveError(e, bn: bn), error: true);
      return false;
    } finally {
      if (mounted) setState(() => _executingActionKeys.remove(key));
    }
  }

  Future<void> _undoAction(String messageId, int actionIndex) async {
    if (!mounted) return;
    final bool bn = ref.read(appLocaleProvider) == AppLocale.bn;
    final String key = '$messageId:$actionIndex';
    final AssistantUndo? undo = _undo.remove(key);
    if (undo == null) return;
    setState(() => _executingActionKeys.add(key));
    try {
      await undo();
      _clientTxIds.remove(key); // saving again is a new entry
      if (!mounted) return;
      _updateActionStatus(messageId, actionIndex, 'pending');
      _say(bn ? 'ফিরিয়ে নেওয়া হয়েছে' : 'Undone');
    } catch (e) {
      _undo[key] = undo;
      if (mounted) _say(assistantSaveError(e, bn: bn), error: true);
    } finally {
      if (mounted) setState(() => _executingActionKeys.remove(key));
    }
  }

  Future<void> _confirmAll(AssistantMessage msg, bool bn) async {
    int saved = 0;
    for (int i = 0; i < msg.actions.length; i++) {
      final AssistantAction a = msg.actions[i];
      if (!_canConfirmTogether(a)) continue;
      if (!await _executeAction(msg.id, i, a, quiet: true)) return;
      if (!mounted) return;
      saved++;
    }
    final String n = PaisaFormatter.toLocalizedDigits(
      '$saved',
      bn ? AppLocale.bn : AppLocale.en,
    );
    _say(bn ? '✓ $nটা সেভ হয়েছে' : '✓ Saved $n');
  }

  /// Changing or cancelling an existing entry always takes its own tap.
  bool _canConfirmTogether(AssistantAction a) =>
      a.isPending &&
      a.actionType != AssistantActionType.voidEntry &&
      a.actionType != AssistantActionType.editEntry;

  void _updateAction(
    String messageId,
    int actionIndex,
    AssistantAction nextAction,
  ) {
    final int mIdx = _messages.indexWhere(
      (AssistantMessage m) => m.id == messageId,
    );
    if (mIdx < 0) return;
    final List<AssistantAction> updated = List<AssistantAction>.from(
      _messages[mIdx].actions,
    );
    if (actionIndex >= 0 && actionIndex < updated.length) {
      updated[actionIndex] = nextAction;
      setState(() {
        _messages[mIdx] = _messages[mIdx].copyWith(actions: updated);
      });
      unawaited(ref.read(aiAssistantRepositoryProvider).saveHistory(_messages));
    }
  }

  void _updateActionStatus(String messageId, int actionIndex, String status) {
    final int mIdx = _messages.indexWhere(
      (AssistantMessage m) => m.id == messageId,
    );
    if (mIdx < 0) return;
    if (actionIndex >= 0 && actionIndex < _messages[mIdx].actions.length) {
      _updateAction(
        messageId,
        actionIndex,
        _messages[mIdx].actions[actionIndex].copyWith(status: status),
      );
    }
  }

  Future<void> _pickCategoryForAction(
    String messageId,
    int index,
    AssistantAction action,
  ) async {
    final AppLocale locale = ref.read(appLocaleProvider);
    final FamilyLedgerMetadata? metadata = ref
        .read(familyLedgerMetadataProvider)
        .value;
    if (metadata == null) return;

    final AccountType targetType = action.txKind == 'INCOME'
        ? AccountType.income
        : AccountType.expense;
    final List<FamilyAccount> categories = metadata.accounts
        .where(
          (FamilyAccount a) => !a.isArchived && a.accountType == targetType,
        )
        .toList();
    if (categories.isEmpty) return;

    final FamilyAccount? picked = await showGroupedCategoryPicker(
      context,
      categories: categories,
      selectedCategoryId: action.categoryId.isNotEmpty
          ? action.categoryId
          : null,
      locale: locale,
      accountType: targetType,
    );
    if (picked != null && mounted) {
      _updateAction(messageId, index, action.copyWith(categoryId: picked.id));
    }
  }

  Future<void> _pickWalletForAction(
    String messageId,
    int index,
    AssistantAction action, {
    bool toDestination = false,
  }) async {
    final bool bn = ref.read(appLocaleProvider) == AppLocale.bn;
    final FamilyLedgerMetadata? metadata = ref
        .read(familyLedgerMetadataProvider)
        .value;
    final ActiveFamilyContext? membership = ref
        .read(currentMembershipProvider)
        .value;
    if (metadata == null) return;

    final String myId = membership?.member.id ?? '';
    final List<FamilyAccount> wallets =
        metadata.accounts.where(isAssistantWallet).toList()
          ..sort((FamilyAccount a, FamilyAccount b) {
            final int aOwn = a.ownerMemberId == myId ? 0 : (a.isJoint ? 1 : 2);
            final int bOwn = b.ownerMemberId == myId ? 0 : (b.isJoint ? 1 : 2);
            if (aOwn != bOwn) return aOwn.compareTo(bOwn);
            return a.name.compareTo(b.name);
          });

    final String currentWalletId = toDestination || action.txKind == 'INCOME'
        ? action.toAccountId
        : action.fromAccountId;

    final FamilyAccount? picked = await showModalBottomSheet<FamilyAccount>(
      context: context,
      showDragHandle: true,
      backgroundColor: AppColors.cardWhite,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (BuildContext ctx) {
        return SafeArea(
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
            children: <Widget>[
              Text(
                bn ? 'অ্যাকাউন্ট নির্বাচন করুন' : 'Select Account',
                style: const TextStyle(
                  fontSize: AppText.title,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 10),
              ...wallets.map((FamilyAccount w) {
                final bool selected = w.id == currentWalletId;
                final String ownerLabel = w.isJoint
                    ? (bn ? 'যৌথ' : 'Joint')
                    : (w.ownerMemberId == myId
                          ? (bn ? 'আমার' : 'Mine')
                          : (w.ownerDisplayName ?? ''));
                return ListTile(
                  dense: true,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  tileColor: selected ? AppColors.tealSoft : null,
                  leading: Icon(
                    w.subtype == AccountSubtype.bank
                        ? Icons.account_balance_rounded
                        : w.subtype == AccountSubtype.mfs
                        ? Icons.phone_android_rounded
                        : w.subtype == AccountSubtype.creditCard
                        ? Icons.credit_card_rounded
                        : Icons.payments_rounded,
                    color: AppColors.indigoStart,
                    size: 20,
                  ),
                  title: Text(
                    w.name,
                    style: const TextStyle(
                      fontSize: AppText.body,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  subtitle: ownerLabel.isNotEmpty
                      ? Text(ownerLabel, style: const TextStyle(fontSize: AppText.caption))
                      : null,
                  trailing: selected
                      ? Icon(
                          Icons.check_circle_rounded,
                          color: AppColors.indigoStart,
                        )
                      : null,
                  onTap: () => Navigator.of(ctx).pop(w),
                );
              }),
            ],
          ),
        );
      },
    );

    if (picked != null && mounted) {
      _updateAction(
        messageId,
        index,
        toDestination || (action.txKind == 'INCOME' && action.isLedgerEntry)
            ? action.copyWith(toAccountId: picked.id)
            : action.copyWith(fromAccountId: picked.id),
      );
    }
  }

  Future<void> _openEditActionSheet(
    String messageId,
    int index,
    AssistantAction action,
  ) async {
    final AppLocale locale = ref.read(appLocaleProvider);
    final bool bn = locale == AppLocale.bn;
    final FamilyLedgerMetadata? metadata = ref
        .read(familyLedgerMetadataProvider)
        .value;
    final List<FamilyAccount> allAccounts =
        metadata?.accounts ?? const <FamilyAccount>[];

    final TextEditingController titleCtrl = TextEditingController(
      text: action.title,
    );
    final TextEditingController noteCtrl = TextEditingController(
      text: action.note,
    );
    final TextEditingController personCtrl = TextEditingController(
      text: action.personName,
    );
    final TextEditingController amountCtrl = TextEditingController(
      text: action.amountPaisa > 0
          ? (action.amountPaisa / 100).toStringAsFixed(
              action.amountPaisa % 100 == 0 ? 0 : 2,
            )
          : '',
    );

    String txKind = action.txKind;
    String fromAccountId = action.fromAccountId;
    String toAccountId = action.toAccountId;
    String categoryId = action.categoryId;

    String accountName(String id) {
      if (id.isEmpty) return bn ? 'নির্বাচন করুন' : 'Select';
      return allAccounts
              .where((FamilyAccount a) => a.id == id)
              .firstOrNull
              ?.name ??
          (bn ? 'নির্বাচন করুন' : 'Select');
    }

    final AssistantAction? edited = await showModalBottomSheet<AssistantAction>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: AppColors.cardWhite,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (BuildContext ctx) {
        return StatefulBuilder(
          builder: (BuildContext ctx, StateSetter setSheetState) {
            final bool isTx = action.isLedgerEntry;
            final bool isDue =
                action.actionType == AssistantActionType.personalDue;
            final String activeWalletId = isTx && txKind == 'INCOME'
                ? toAccountId
                : fromAccountId;

            return Padding(
              padding: EdgeInsets.fromLTRB(
                18,
                4,
                18,
                MediaQuery.of(ctx).viewInsets.bottom + 18,
              ),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Text(
                      bn ? 'এন্ট্রি এডিট করুন' : 'Edit Action',
                      style: const TextStyle(
                        fontSize: AppText.title,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 12),
                    if (action.actionType ==
                        AssistantActionType.transaction) ...<Widget>[
                      SegmentedButton<String>(
                        segments: <ButtonSegment<String>>[
                          ButtonSegment<String>(
                            value: 'EXPENSE',
                            label: Text(bn ? 'খরচ' : 'Expense'),
                          ),
                          ButtonSegment<String>(
                            value: 'INCOME',
                            label: Text(bn ? 'আয়' : 'Income'),
                          ),
                          ButtonSegment<String>(
                            value: 'TRANSFER',
                            label: Text(bn ? 'ট্রান্সফার' : 'Transfer'),
                          ),
                        ],
                        selected: <String>{txKind},
                        onSelectionChanged: (Set<String> s) =>
                            setSheetState(() => txKind = s.first),
                      ),
                      const SizedBox(height: 12),
                    ],
                    if (action.actionType !=
                        AssistantActionType.shoppingList) ...<Widget>[
                      TextField(
                        controller: amountCtrl,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        decoration: InputDecoration(
                          labelText: bn ? 'টাকার পরিমাণ' : 'Amount',
                          isDense: true,
                        ),
                      ),
                      const SizedBox(height: 10),
                    ],
                    if (isDue) ...<Widget>[
                      TextField(
                        controller: personCtrl,
                        decoration: InputDecoration(
                          labelText: bn ? 'ব্যক্তির নাম' : 'Person Name',
                          isDense: true,
                        ),
                      ),
                      const SizedBox(height: 10),
                    ],
                    if (isTx || isDue) ...<Widget>[
                      InkWell(
                        borderRadius: BorderRadius.circular(12),
                        onTap: () async {
                          final List<FamilyAccount> wallets = allAccounts
                              .where(
                                (FamilyAccount a) =>
                                    !a.isArchived &&
                                    !a.isSystem &&
                                    ((a.accountType == AccountType.asset &&
                                            (a.subtype == AccountSubtype.bank ||
                                                a.subtype ==
                                                    AccountSubtype.mfs ||
                                                a.subtype ==
                                                    AccountSubtype.cash)) ||
                                        (a.accountType ==
                                                AccountType.liability &&
                                            a.subtype ==
                                                AccountSubtype.creditCard)),
                              )
                              .toList();
                          final FamilyAccount? w =
                              await showModalBottomSheet<FamilyAccount>(
                                context: ctx,
                                showDragHandle: true,
                                builder: (BuildContext wCtx) => ListView(
                                  shrinkWrap: true,
                                  children: wallets
                                      .map(
                                        (FamilyAccount acc) => ListTile(
                                          title: Text(acc.name),
                                          onTap: () =>
                                              Navigator.of(wCtx).pop(acc),
                                        ),
                                      )
                                      .toList(),
                                ),
                              );
                          if (w != null) {
                            setSheetState(() {
                              if (isTx && txKind == 'INCOME') {
                                toAccountId = w.id;
                              } else {
                                fromAccountId = w.id;
                              }
                            });
                          }
                        },
                        child: InputDecorator(
                          decoration: InputDecoration(
                            labelText: bn ? 'অ্যাকাউন্ট' : 'Account',
                            isDense: true,
                            suffixIcon: const Icon(
                              Icons.arrow_drop_down_rounded,
                            ),
                          ),
                          child: Text(
                            accountName(activeWalletId),
                            style: const TextStyle(
                              fontSize: AppText.body,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                    ],
                    if (isTx && txKind != 'TRANSFER') ...<Widget>[
                      InkWell(
                        borderRadius: BorderRadius.circular(12),
                        onTap: () async {
                          final AccountType t = txKind == 'INCOME'
                              ? AccountType.income
                              : AccountType.expense;
                          final List<FamilyAccount> cats = allAccounts
                              .where(
                                (FamilyAccount a) =>
                                    !a.isArchived && a.accountType == t,
                              )
                              .toList();
                          final FamilyAccount? picked =
                              await showGroupedCategoryPicker(
                                ctx,
                                categories: cats,
                                selectedCategoryId: categoryId.isNotEmpty
                                    ? categoryId
                                    : null,
                                locale: locale,
                                accountType: t,
                              );
                          if (picked != null) {
                            setSheetState(() => categoryId = picked.id);
                          }
                        },
                        child: InputDecorator(
                          decoration: InputDecoration(
                            labelText: bn
                                ? 'ক্যাটাগরি (সার্চ করুন)'
                                : 'Category (Searchable)',
                            isDense: true,
                            suffixIcon: const Icon(Icons.search_rounded),
                          ),
                          child: Text(
                            accountName(categoryId),
                            style: TextStyle(
                              fontSize: AppText.body,
                              fontWeight: FontWeight.w700,
                              color: AppColors.indigoStart,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                    ],
                    TextField(
                      controller: titleCtrl,
                      decoration: InputDecoration(
                        labelText: bn ? 'শিরোনাম' : 'Title',
                        isDense: true,
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: noteCtrl,
                      decoration: InputDecoration(
                        labelText: bn ? 'বিবরণ / নোট' : 'Note',
                        isDense: true,
                      ),
                    ),
                    const SizedBox(height: 14),
                    FilledButton(
                      onPressed: () {
                        final int parsedPaisa =
                            PaisaFormatter.parseToPaisa(amountCtrl.text) ??
                            action.amountPaisa;
                        Navigator.of(ctx).pop(
                          action.copyWith(
                            title: titleCtrl.text.trim(),
                            note: noteCtrl.text.trim(),
                            personName: personCtrl.text.trim(),
                            txKind: txKind,
                            amountPaisa: parsedPaisa,
                            fromAccountId: fromAccountId,
                            toAccountId: toAccountId,
                            categoryId: categoryId,
                          ),
                        );
                      },
                      style: FilledButton.styleFrom(
                        backgroundColor: AppColors.brandFill,
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      child: Text(
                        bn ? '✓ পরিবর্তন আপডেট করুন' : '✓ Apply Changes',
                        style: const TextStyle(fontWeight: FontWeight.w800),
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

    titleCtrl.dispose();
    noteCtrl.dispose();
    personCtrl.dispose();
    amountCtrl.dispose();

    if (edited != null && mounted) {
      _updateAction(messageId, index, edited);
    }
  }

  Future<void> _clearChat() async {
    unawaited(_answerSub?.cancel());
    unawaited(_speaker.stop());
    setState(() {
      _isSending = false;
      _liveText = '';
      _speakingId = null;
      _messages.clear();
      _errorText = null;
      _lastFailedText = null;
      _lastFailedAudio = null;
      _lastFailedImage = null;
    });
    await ref.read(aiAssistantRepositoryProvider).clearHistory();
  }

  /// Questions built from this family's own month, then the general ones.
  List<String> _starters(bool bn) {
    final List<CategoryAmount> top =
        ref
            .watch(
              dashboardSummaryProvider(
                formatSqlDate(DateTime.now()).substring(0, 7),
              ),
            )
            .value
            ?.summary
            .spendingByCategory ??
        const <CategoryAmount>[];
    final String? first = top.firstOrNull?.name;
    return bn
        ? <String>[
            if (first != null) '📊 $first: গত মাসের চেয়ে বেশি?',
            '📅 এই সপ্তাহে কোথায় কত খরচ হলো?',
            '🔎 এই বছরের সবচেয়ে বড় ৫টা খরচ',
            '💡 কোথায় খরচ কমানো যায়?',
            '🤝 কার কাছে কত পাওনা?',
            '🛒 বাজারের লিস্ট বানাও: ২ কেজি আলু, ১ কেজি পেঁয়াজ',
            '✏️ শেষ খরচটা ঠিক করতে চাই',
          ]
        : <String>[
            if (first != null) '📊 $first: more than last month?',
            '📅 Where did money go this week?',
            '🔎 Five biggest expenses this year',
            '💡 Where can I cut back?',
            '🤝 Who owes me money right now?',
            '🛒 Create a shopping list: 2kg potato, 1kg onion',
            '✏️ I want to correct my last expense',
          ];
  }

  Widget _buildEmptyWelcome(bool bn) {
    final List<String> starters = _starters(bn);

    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Container(
              width: 58,
              height: 58,
              decoration: BoxDecoration(
                color: AppColors.tealSoft,
                shape: BoxShape.circle,
                border: Border.all(
                  color: AppColors.indigoStart.withValues(alpha: 0.2),
                ),
              ),
              child: Icon(
                Icons.auto_awesome_rounded,
                color: AppColors.indigoStart,
                size: 28,
              ),
            ),
            const SizedBox(height: 14),
            Text(
              bn ? 'কীভাবে সাহায্য করতে পারি?' : 'How can I help today?',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: AppText.heading,
                fontWeight: FontWeight.w800,
                color: AppColors.textPrimary,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              bn ? 'যেকোনো হিসাব জিজ্ঞেস করুন বা কমান্ড দিন — লিখে অথবা ভয়েসে' : 'Ask any financial question or give a command by text or voice',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: AppText.label,
                color: AppColors.textSecondary,
                height: 1.45,
              ),
            ),
            const SizedBox(height: 20),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.center,
              children: starters.map((String prompt) {
                return ActionChip(
                  onPressed: () => _sendRequest(text: prompt),
                  backgroundColor: AppColors.cardWhite,
                  side: BorderSide(color: AppColors.borderSubtle),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 4,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(999),
                  ),
                  label: Text(
                    prompt,
                    style: TextStyle(
                      fontSize: AppText.small,
                      fontWeight: FontWeight.w700,
                      color: AppColors.textPrimary,
                    ),
                  ),
                );
              }).toList(),
            ),
          ],
        ),
      ),
    );
  }

  /// The details a user must see before confirming, line by line.
  List<String> _actionFacts(
    AssistantAction a,
    bool bn,
    String symbol,
    AppLocale locale,
  ) {
    String money(int p) =>
        PaisaFormatter.format(p, symbol: symbol, locale: locale);
    String digits(Object? v) => PaisaFormatter.toLocalizedDigits('$v', locale);
    final Map<String, dynamic> o = a.original;
    switch (a.actionType) {
      case AssistantActionType.voidEntry:
        return <String>[
          _dateLabel(a.entryDate, locale),
          '${o['from'] ?? ''} → ${o['to'] ?? ''}',
          bn
              ? 'টাকা আগের জায়গায় ফিরে যাবে।'
              : 'The money goes back where it was.',
        ];
      case AssistantActionType.editEntry:
        return <String>[
          '${bn ? 'আগে' : 'Before'}: '
              '${money((o['amount_paisa'] as num?)?.toInt() ?? 0)} · '
              '${_dateLabel(o['date'].toString(), locale)} · '
              '${o['from'] ?? ''} → ${o['to'] ?? ''}',
          '${bn ? 'এখন' : 'Now'}: ${money(a.amountPaisa)} · '
              '${_dateLabel(a.entryDate, locale)}',
          if (!a.isSimpleEntry)
            bn ? 'এটা ভাগ করা বা বিশেষ এন্ট্রি, নিজের পেজ থেকে বদলাতে হবে।' : 'This is a split or special entry; change it on its own page.',
        ];
      case AssistantActionType.transaction:
      case AssistantActionType.personalDue:
      case AssistantActionType.goalSave:
        return <String>[_dateLabel(a.entryDate, locale)];
      case AssistantActionType.setBudget:
        return <String>[digits(a.yearMonth)];
      case AssistantActionType.setMemberLimit:
        return <String>[
          ref
                  .watch(familyLedgerMetadataProvider)
                  .value
                  ?.members
                  .where((FamilyMember m) => m.id == a.attributedMemberId)
                  .firstOrNull
                  ?.displayName ??
              '',
        ];
      case AssistantActionType.recurringBill:
        const List<String> bnDays = <String>[
          'সোমবার',
          'মঙ্গলবার',
          'বুধবার',
          'বৃহস্পতিবার',
          'শুক্রবার',
          'শনিবার',
          'রবিবার',
        ];
        const List<String> enDays = <String>[
          'Monday',
          'Tuesday',
          'Wednesday',
          'Thursday',
          'Friday',
          'Saturday',
          'Sunday',
        ];
        final int weekday = (a.dueDay - 1).clamp(0, 6);
        final String day = digits(a.dueDay);
        final String month = digits(a.extra['due_month'] ?? 1);
        return <String>[
          switch (a.extra['frequency']) {
            'WEEKLY' =>
              bn ? 'প্রতি ${bnDays[weekday]}' : 'Every ${enDays[weekday]}',
            'YEARLY' =>
              bn
                  ? 'প্রতি বছর, $month নম্বর মাসের $day তারিখ'
                  : 'Every year, day $day of month $month',
            _ => bn ? 'প্রতি মাসের $day তারিখ' : 'Every month on day $day',
          },
        ];
      case AssistantActionType.shoppingBought:
        return <String>[
          for (final Map<String, dynamic> i in a.boughtItems)
            '• ${i['name']} ${i['quantity'] ?? ''}'.trimRight(),
        ];
      case AssistantActionType.shoppingList:
      case AssistantActionType.project:
      case AssistantActionType.dreamGoal:
        return const <String>[];
    }
  }

  String _dateLabel(String iso, AppLocale locale) {
    final DateTime? d = DateTime.tryParse(iso);
    if (d == null) return '';
    const List<String> bnMonths = <String>[
      'জানু', 'ফেব্রু', 'মার্চ', 'এপ্রিল', 'মে', 'জুন', //
      'জুলাই', 'আগস্ট', 'সেপ্টে', 'অক্টো', 'নভে', 'ডিসে',
    ];
    const List<String> enMonths = <String>[
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    final String m = (locale == AppLocale.bn
        ? bnMonths
        : enMonths)[d.month - 1];
    return PaisaFormatter.toLocalizedDigits('${d.day} $m ${d.year}', locale);
  }

  Widget _buildActionCard(
    String messageId,
    int index,
    AssistantAction action,
    bool bn,
    String symbol,
    AppLocale locale,
  ) {
    final String actionKey = '$messageId:$index';
    final bool busy = _executingActionKeys.contains(actionKey);

    late final String badge;
    late final Color accent;
    late final Color badgeBg;
    late final String ctaLabel;

    switch (action.actionType) {
      case AssistantActionType.transaction:
        badge = action.txKind == 'INCOME'
            ? (bn ? '💰 আয় এন্ট্রি' : '💰 Income')
            : action.txKind == 'TRANSFER'
            ? (bn ? '⇄ ট্রান্সফার' : '⇄ Transfer')
            : (bn ? '💸 খরচ এন্ট্রি' : '💸 Expense');
        accent = action.txKind == 'INCOME'
            ? AppColors.incomeGreen
            : AppColors.indigoStart;
        badgeBg = AppColors.incomeSoft;
        ctaLabel = bn ? '✓ লেজারে সেভ করুন' : '✓ Save to Ledger';
      case AssistantActionType.shoppingList:
        badge = bn ? '🛒 বাজারের লিস্ট' : '🛒 Shopping List';
        accent = AppColors.warningBright;
        badgeBg = AppColors.warningSoft;
        ctaLabel = bn ? '✓ বাজারের লিস্ট তৈরি করুন' : '✓ Create Shopping List';
      case AssistantActionType.project:
        badge = bn ? '📁 নতুন প্রজেক্ট' : '📁 New Project';
        accent = AppColors.transferBlue;
        badgeBg = AppColors.transferSoft;
        ctaLabel = bn ? '✓ প্রজেক্ট তৈরি করুন' : '✓ Create Project';
      case AssistantActionType.personalDue:
        badge = switch (action.dueAction) {
          'BORROW' => bn ? '🤝 ধার গ্রহণ' : '🤝 Borrowed',
          'COLLECT' => bn ? '🤝 পাওনা আদায়' : '🤝 Collected Due',
          'REPAY' => bn ? '🤝 দেনা পরিশোধ' : '🤝 Repaid Due',
          _ => bn ? '🤝 ধার প্রদান' : '🤝 Lent Money',
        };
        accent = AppColors.purpleText;
        badgeBg = AppColors.purpleSoft;
        ctaLabel = bn ? '✓ ধার-দেনা রেকর্ড করুন' : '✓ Record Personal Due';
      case AssistantActionType.dreamGoal:
        badge = '${action.emoji} ${bn ? 'ড্রিম গোল' : 'Dream Goal'}';
        accent = AppColors.indigoStart;
        badgeBg = AppColors.tealSoft;
        ctaLabel = bn ? '✓ ড্রিম গোল তৈরি করুন' : '✓ Create Dream Goal';
      case AssistantActionType.editEntry:
        badge = bn ? '✏️ এন্ট্রি বদল' : '✏️ Change entry';
        accent = AppColors.transferBlue;
        badgeBg = AppColors.transferSoft;
        ctaLabel = action.isSimpleEntry
            ? (bn ? '✓ বদলে দিন' : '✓ Apply change')
            : (bn ? 'এন্ট্রি খুলুন' : 'Open entry');
      case AssistantActionType.voidEntry:
        badge = bn ? '🗑️ এন্ট্রি বাতিল' : '🗑️ Cancel entry';
        accent = AppColors.expenseRed;
        badgeBg = AppColors.expenseSoft;
        ctaLabel = bn ? 'হ্যাঁ, বাতিল করুন' : 'Yes, cancel it';
      case AssistantActionType.shoppingBought:
        badge = bn ? '🛒 কেনা হয়েছে' : '🛒 Mark bought';
        accent = AppColors.warningText;
        badgeBg = AppColors.warningSoft;
        ctaLabel = bn ? '✓ কেনা হয়েছে দাগ দিন' : '✓ Mark as bought';
      case AssistantActionType.setBudget:
        badge = bn ? '🎯 মাসিক বাজেট' : '🎯 Monthly budget';
        accent = AppColors.indigoStart;
        badgeBg = AppColors.tealSoft;
        ctaLabel = action.amountPaisa > 0
            ? (bn ? '✓ বাজেট বসান' : '✓ Set budget')
            : (bn ? '✓ বাজেট তুলে দিন' : '✓ Remove budget');
      case AssistantActionType.setMemberLimit:
        badge = bn ? '👤 সদস্যের সীমা' : '👤 Member limit';
        accent = AppColors.indigoStart;
        badgeBg = AppColors.tealSoft;
        ctaLabel = action.amountPaisa > 0
            ? (bn ? '✓ সীমা বসান' : '✓ Set limit')
            : (bn ? '✓ সীমা তুলে দিন' : '✓ Remove limit');
      case AssistantActionType.recurringBill:
        badge = bn ? '🔁 নিয়মিত বিল' : '🔁 Recurring bill';
        accent = AppColors.purpleText;
        badgeBg = AppColors.purpleSoft;
        ctaLabel = bn ? '✓ বিল যোগ করুন' : '✓ Add bill';
      case AssistantActionType.goalSave:
        badge = bn ? '🌟 লক্ষ্যে জমা' : '🌟 Save to goal';
        accent = AppColors.indigoStart;
        badgeBg = AppColors.tealSoft;
        ctaLabel = bn ? '✓ জমা করুন' : '✓ Add savings';
    }

    return Container(
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.all(11),
      decoration: BoxDecoration(
        color: AppColors.surfaceMuted,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: accent.withValues(alpha: 0.45)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: badgeBg,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  badge,
                  style: TextStyle(
                    fontSize: AppText.caption,
                    fontWeight: FontWeight.w800,
                    color: accent,
                  ),
                ),
              ),
              const Spacer(),
              if (action.amountPaisa > 0)
                Text(
                  PaisaFormatter.format(
                    action.amountPaisa,
                    symbol: symbol,
                    locale: locale,
                  ),
                  style: TextStyle(
                    fontSize: AppText.body,
                    fontWeight: FontWeight.w900,
                    color: accent,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 6),
          if (action.title.isNotEmpty)
            Text(
              action.title,
              style: TextStyle(
                fontSize: AppText.label,
                fontWeight: FontWeight.w800,
                color: AppColors.textPrimary,
              ),
            ),
          for (final String line in _actionFacts(action, bn, symbol, locale))
            Text(
              line,
              style: TextStyle(
                fontSize: AppText.small,
                fontWeight: FontWeight.w600,
                color: AppColors.textSecondary,
              ),
            ),
          if (action.personName.isNotEmpty)
            Text(
              bn
                  ? 'ব্যক্তি: ${action.personName}'
                  : 'Person: ${action.personName}',
              style: TextStyle(
                fontSize: AppText.small,
                fontWeight: FontWeight.w600,
                color: AppColors.textSecondary,
              ),
            ),
          if (action.note.isNotEmpty && action.note != action.title)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                action.note,
                style: TextStyle(
                  fontSize: AppText.small,
                  color: AppColors.textSecondary,
                ),
              ),
            ),
          if (!action.isExecuted &&
              !action.isDismissed &&
              (action.usesWallet || action.usesCategory)) ...<Widget>[
            const SizedBox(height: 8),
            Builder(
              builder: (BuildContext context) {
                final List<FamilyAccount> allAccs =
                    ref.watch(familyLedgerMetadataProvider).value?.accounts ??
                    const <FamilyAccount>[];
                final String myId =
                    ref.watch(currentMembershipProvider).value?.member.id ?? '';
                final FamilyAccount? fallbackWallet = preferredPersonalWallet(
                  allAccs,
                  myId,
                );
                final String rawWalletId =
                    action.isLedgerEntry && action.txKind == 'INCOME'
                    ? action.toAccountId
                    : action.fromAccountId;
                final FamilyAccount? resolvedWallet = rawWalletId.isNotEmpty
                    ? allAccs
                              .where((FamilyAccount a) => a.id == rawWalletId)
                              .firstOrNull ??
                          fallbackWallet
                    : fallbackWallet;
                final FamilyAccount? resolvedCat = action.categoryId.isNotEmpty
                    ? allAccs
                          .where((FamilyAccount a) => a.id == action.categoryId)
                          .firstOrNull
                    : null;
                final bool isTransfer =
                    action.isLedgerEntry && action.txKind == 'TRANSFER';

                return Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: <Widget>[
                    if (action.usesWallet)
                      InkWell(
                        key: Key('assistant_action_wallet_chip_$index'),
                        borderRadius: BorderRadius.circular(999),
                        onTap: busy
                            ? null
                            : () => _pickWalletForAction(
                                messageId,
                                index,
                                action,
                              ),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 9,
                            vertical: 4.5,
                          ),
                          decoration: BoxDecoration(
                            color: AppColors.warningSoft,
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(
                              color: AppColors.warningLine
                                  .withValues(alpha: 0.45),
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: <Widget>[
                              Flexible(
                                child: Text(
                                  resolvedWallet?.name ??
                                      (bn
                                          ? 'অ্যাকাউন্ট বাছুন'
                                          : 'Pick Account'),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: AppText.caption,
                                    fontWeight: FontWeight.w800,
                                    color: AppColors.warningText,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 2),
                              Icon(
                                Icons.arrow_drop_down_rounded,
                                size: 16,
                                color: AppColors.warningText,
                              ),
                            ],
                          ),
                        ),
                      ),
                    if (isTransfer)
                      ActionChip(
                        key: Key('assistant_action_dest_chip_$index'),
                        visualDensity: VisualDensity.compact,
                        avatar: const Icon(
                          Icons.arrow_forward_rounded,
                          size: 14,
                        ),
                        label: Text(
                          allAccs
                                  .where(
                                    (FamilyAccount a) =>
                                        a.id == action.toAccountId,
                                  )
                                  .firstOrNull
                                  ?.name ??
                              (bn ? 'কোথায় যাবে?' : 'To which account?'),
                          style: const TextStyle(
                            fontSize: AppText.caption,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        onPressed: busy
                            ? null
                            : () => _pickWalletForAction(
                                messageId,
                                index,
                                action,
                                toDestination: true,
                              ),
                      ),
                    if (action.usesCategory)
                      InkWell(
                        key: Key('assistant_action_cat_chip_$index'),
                        borderRadius: BorderRadius.circular(999),
                        onTap: busy
                            ? null
                            : () => _pickCategoryForAction(
                                messageId,
                                index,
                                action,
                              ),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 9,
                            vertical: 4.5,
                          ),
                          decoration: BoxDecoration(
                            color: AppColors.cardWhite,
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(color: AppColors.indigoStart),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: <Widget>[
                              Flexible(
                                child: Text(
                                  resolvedCat?.name ??
                                      (bn
                                          ? 'ক্যাটাগরি বাছুন'
                                          : 'Pick Category'),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: AppText.caption,
                                    fontWeight: FontWeight.w800,
                                    color: AppColors.indigoStart,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 2),
                              Icon(
                                Icons.arrow_drop_down_rounded,
                                size: 16,
                                color: AppColors.indigoStart,
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                );
              },
            ),
          ],
          if (action.shoppingItems.isNotEmpty) ...<Widget>[
            const SizedBox(height: 6),
            ...action.shoppingItems.map(
              (AssistantShoppingItem it) => Container(
                margin: const EdgeInsets.only(bottom: 4),
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                decoration: BoxDecoration(
                  color: AppColors.cardWhite,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: AppColors.borderSubtle),
                ),
                child: Row(
                  children: <Widget>[
                    Expanded(
                      child: Text(
                        it.name,
                        style: TextStyle(
                          fontSize: AppText.small,
                          fontWeight: FontWeight.w700,
                          color: AppColors.textPrimary,
                        ),
                      ),
                    ),
                    if (it.quantity.isNotEmpty)
                      Text(
                        it.quantity,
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
          const SizedBox(height: 8),
          if (action.isExecuted)
            Container(
              padding: const EdgeInsets.fromLTRB(10, 2, 4, 2),
              constraints: const BoxConstraints(minHeight: 40),
              decoration: BoxDecoration(
                color: AppColors.incomeSoft,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      bn ? '✓ সম্পন্ন হয়েছে' : '✓ Completed',
                      style: TextStyle(
                        fontSize: AppText.small,
                        fontWeight: FontWeight.w800,
                        color: AppColors.incomeGreen,
                      ),
                    ),
                  ),
                  if (_undo.containsKey(actionKey))
                    TextButton(
                      key: Key('assistant_action_undo_btn_$index'),
                      onPressed: busy
                          ? null
                          : () => _undoAction(messageId, index),
                      child: Text(bn ? 'ফিরিয়ে নিন' : 'Undo'),
                    ),
                ],
              ),
            )
          else if (action.isDismissed)
            Text(
              bn ? 'বাদ দেওয়া হয়েছে' : 'Dismissed',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: AppText.small,
                color: AppColors.textSecondary,
              ),
            )
          else
            Row(
              children: <Widget>[
                OutlinedButton(
                  onPressed: busy
                      ? null
                      : () =>
                            _updateActionStatus(messageId, index, 'dismissed'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.textSecondary,
                    side: BorderSide(color: AppColors.borderSubtle),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 8,
                    ),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  child: Text(
                    bn ? 'বাদ' : 'Skip',
                    style: const TextStyle(
                      fontSize: AppText.small,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                if (action.canEditCard) ...<Widget>[
                  OutlinedButton(
                    key: Key('assistant_action_edit_btn_$index'),
                    onPressed: busy
                        ? null
                        : () => _openEditActionSheet(messageId, index, action),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppColors.indigoStart,
                      backgroundColor: AppColors.tealSoft,
                      side: BorderSide(
                        color: AppColors.indigoStart.withValues(alpha: 0.35),
                      ),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 8,
                      ),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    child: Text(
                      bn ? 'এডিট' : 'Edit',
                      style: const TextStyle(
                        fontSize: AppText.small,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                ],
                Expanded(
                  child: FilledButton(
                    key: Key('assistant_action_confirm_btn_$index'),
                    onPressed: busy
                        ? null
                        : () => _executeAction(messageId, index, action),
                    style: FilledButton.styleFrom(
                      backgroundColor: accent,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 9),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    child: busy
                        ? const SizedBox(
                            width: 15,
                            height: 15,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : Text(
                            ctaLabel,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: AppText.small,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                  ),
                ),
              ],
            ),
        ],
      ),
    );
  }

  Widget _buildMessageBubble(
    AssistantMessage msg,
    bool bn,
    String symbol,
    AppLocale locale,
  ) {
    if (msg.isUser) {
      return Align(
        alignment: Alignment.centerRight,
        child: Container(
          constraints: const BoxConstraints(maxWidth: 290),
          margin: const EdgeInsets.only(bottom: 10),
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
          decoration: BoxDecoration(
            color: AppColors.brandFill,
            borderRadius: BorderRadius.only(
              topLeft: Radius.circular(16),
              topRight: Radius.circular(16),
              bottomLeft: Radius.circular(16),
              bottomRight: Radius.circular(4),
            ),
          ),
          child: Text(
            msg.isVoice && !msg.text.startsWith('🎙️')
                ? '🎙️ ${msg.text}'
                : msg.text,
            style: const TextStyle(
              color: Colors.white,
              fontSize: AppText.label,
              fontWeight: FontWeight.w600,
              height: 1.4,
            ),
          ),
        ),
      );
    }

    String money(int p) =>
        PaisaFormatter.format(p, symbol: symbol, locale: locale);
    return Align(
      alignment: Alignment.centerLeft,
      child: Container(
        constraints: const BoxConstraints(maxWidth: 420),
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.all(13),
        decoration: BoxDecoration(
          color: AppColors.cardWhite,
          borderRadius: const BorderRadius.only(
            topLeft: Radius.circular(16),
            topRight: Radius.circular(16),
            bottomRight: Radius.circular(16),
            bottomLeft: Radius.circular(4),
          ),
          border: Border.all(color: AppColors.borderSubtle),
          boxShadow: <BoxShadow>[
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.04),
              blurRadius: 8,
              offset: const Offset(0, 3),
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            AssistantAnswerText(msg.text),
            if (msg.highlights.isNotEmpty) ...<Widget>[
              const SizedBox(height: 8),
              ...msg.highlights.map((AssistantHighlight h) {
                final Color valColor = switch (h.tone) {
                  'danger' => AppColors.expenseRed,
                  'success' => AppColors.incomeGreen,
                  'info' => AppColors.transferBlue,
                  _ => AppColors.indigoStart,
                };
                return Container(
                  margin: const EdgeInsets.only(bottom: 5),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 7,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.surfaceMuted,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: AppColors.borderSubtle),
                  ),
                  child: Row(
                    children: <Widget>[
                      Expanded(
                        child: Text(
                          h.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: AppText.small,
                            fontWeight: FontWeight.w600,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        h.value,
                        style: TextStyle(
                          fontSize: AppText.label,
                          fontWeight: FontWeight.w800,
                          color: valColor,
                        ),
                      ),
                    ],
                  ),
                );
              }),
            ],
            if (msg.chart != null)
              AssistantChartView(chart: msg.chart!, money: money),
            for (final AssistantEntryRef e in msg.entries)
              AssistantEntryTile(
                key: Key('assistant_entry_${e.id}'),
                entry: e,
                dateLabel: _dateLabel(e.date, locale),
                money: money,
                onTap: () => _openEntry(e.id, e.date),
              ),
            for (int i = 0; i < msg.actions.length; i++)
              _buildActionCard(msg.id, i, msg.actions[i], bn, symbol, locale),
            if (msg.actions.where(_canConfirmTogether).length > 1) ...<Widget>[
              const SizedBox(height: 8),
              FilledButton.icon(
                key: const Key('assistant_confirm_all_btn'),
                onPressed: _executingActionKeys.isNotEmpty
                    ? null
                    : () => _confirmAll(msg, bn),
                style: FilledButton.styleFrom(
                  backgroundColor: AppColors.brandFill,
                ),
                icon: const Icon(Icons.done_all_rounded, size: 18),
                label: Text(bn ? 'সব একসাথে সেভ করুন' : 'Save all'),
              ),
            ],
            AssistantAnswerBar(
              bn: bn,
              rating: msg.rating,
              canRate: msg.requestId.isNotEmpty,
              speaking: _speakingId == msg.id,
              onCopy: () {
                unawaited(
                  Clipboard.setData(
                    ClipboardData(text: msg.text.replaceAll('**', '')),
                  ),
                );
                _say(bn ? 'কপি হয়েছে' : 'Copied');
              },
              onShare: () => unawaited(
                SharePlus.instance.share(
                  ShareParams(text: msg.text.replaceAll('**', '')),
                ),
              ),
              onSpeak: () => unawaited(_toggleSpeak(msg, bn)),
              onRate: (int v) => _rate(msg, v),
            ),
            if (msg.followUps.isNotEmpty &&
                !_isSending &&
                msg.id == _messages.last.id)
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: <Widget>[
                  for (final String f in msg.followUps)
                    ActionChip(
                      onPressed: () => _sendRequest(text: f),
                      backgroundColor: AppColors.tealSoft,
                      side: BorderSide.none,
                      shape: const StadiumBorder(),
                      label: Text(
                        f,
                        maxLines: 2,
                        style: TextStyle(
                          fontSize: AppText.small,
                          fontWeight: FontWeight.w700,
                          color: AppColors.indigoStart,
                        ),
                      ),
                    ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final AppLocale locale = ref.watch(appLocaleProvider);
    final bool bn = locale == AppLocale.bn;
    final ActiveFamilyContext? membership = ref
        .watch(currentMembershipProvider)
        .value;
    final String symbol = membership?.family.currencySymbol ?? '৳';
    final bool hasInput = _inputCtrl.text.trim().isNotEmpty;

    return Scaffold(
      backgroundColor: AppColors.cardWhite,
      appBar: AppBar(
        backgroundColor: AppColors.cardWhite,
        foregroundColor: AppColors.textPrimary,
        surfaceTintColor: AppColors.cardWhite,
        elevation: 0,
        bottom: PreferredSize(
          preferredSize: Size.fromHeight(1),
          child: Divider(height: 1, color: AppColors.borderSubtle),
        ),
        title: Row(
          children: <Widget>[
            Expanded(
              child: Text(
                bn ? '🤖 AI অ্যাসিস্ট্যান্ট' : '🤖 AI Assistant',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: AppText.title,
                  fontWeight: FontWeight.w800,
                  color: AppColors.textPrimary,
                ),
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: AppColors.incomeSoft,
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text(
                'Gemini',
                style: TextStyle(
                  fontSize: AppText.caption,
                  fontWeight: FontWeight.w800,
                  color: AppColors.incomeGreen,
                ),
              ),
            ),
          ],
        ),
        actions: <Widget>[
          if (_messages.isNotEmpty)
            IconButton(
              tooltip: bn ? 'নতুন চ্যাট' : 'New chat',
              onPressed: _clearChat,
              icon: Icon(
                Icons.edit_square,
                size: 20,
                color: AppColors.indigoStart,
              ),
            ),
        ],
      ),
      body: Column(
        children: <Widget>[
          Expanded(
            child: _messages.isEmpty && _errorText == null
                ? _buildEmptyWelcome(bn)
                : ListView.builder(
                    controller: _scrollCtrl,
                    padding: const EdgeInsets.fromLTRB(12, 14, 12, 10),
                    itemCount:
                        _messages.length +
                        (_isSending ? 1 : 0) +
                        (_errorText != null ? 1 : 0),
                    itemBuilder: (BuildContext context, int index) {
                      if (index < _messages.length) {
                        return _buildMessageBubble(
                          _messages[index],
                          bn,
                          symbol,
                          locale,
                        );
                      }
                      if (_isSending && index == _messages.length) {
                        return Align(
                          alignment: Alignment.centerLeft,
                          child: Container(
                            margin: const EdgeInsets.only(bottom: 10),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 10,
                            ),
                            decoration: BoxDecoration(
                              color: AppColors.cardWhite,
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(color: AppColors.borderSubtle),
                            ),
                            child: _liveText.trim().isNotEmpty
                                ? AssistantAnswerText(_liveText)
                                : Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: <Widget>[
                                      SizedBox(
                                        width: 15,
                                        height: 15,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                          color: AppColors.indigoStart,
                                        ),
                                      ),
                                      const SizedBox(width: 10),
                                      Text(
                                        _lookingUp
                                            ? (bn
                                                  ? 'আপনার খাতা খুঁজে দেখছে…'
                                                  : 'Looking through your ledger…')
                                            : (bn ? 'ভাবছে…' : 'Thinking…'),
                                        style: TextStyle(
                                          fontSize: AppText.label,
                                          fontWeight: FontWeight.w600,
                                          color: AppColors.indigoStart,
                                        ),
                                      ),
                                    ],
                                  ),
                          ),
                        );
                      }
                      return Container(
                        margin: const EdgeInsets.only(bottom: 10),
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
                                fontSize: AppText.small,
                                fontWeight: FontWeight.w600,
                                color: AppColors.expenseRed,
                              ),
                            ),
                            if (_lastFailedText != null ||
                                _lastFailedAudio != null ||
                                _lastFailedImage != null) ...<Widget>[
                              const SizedBox(height: 8),
                              OutlinedButton.icon(
                                onPressed: () => _sendRequest(
                                  text: _lastFailedText,
                                  audioWavBytes: _lastFailedAudio,
                                  imageBytes: _lastFailedImage,
                                ),
                                icon: const Icon(
                                  Icons.refresh_rounded,
                                  size: 16,
                                ),
                                label: Text(
                                  bn ? 'আবার চেষ্টা করুন' : 'Retry',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      );
                    },
                  ),
          ),

          // Live recording indicator strip
          if (_isRecording)
            Container(
              color: AppColors.expenseSoft,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              child: Row(
                children: <Widget>[
                  Icon(
                    Icons.fiber_manual_record_rounded,
                    color: AppColors.expenseRed,
                    size: 14,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      bn
                          ? 'শুনছি… ($_recordSecondsসে.) · শেষ হলে লাল বাটনে ট্যাপ করুন'
                          : 'Listening… (${_recordSeconds}s) · Tap Stop when done',
                      style: TextStyle(
                        fontSize: AppText.small,
                        fontWeight: FontWeight.w700,
                        color: AppColors.expenseRed,
                      ),
                    ),
                  ),
                ],
              ),
            ),

          // Bottom Composer Bar (Option 1: Photo + Text Field + Send / Voice Mic)
          SafeArea(
            top: false,
            child: Container(
              padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
              decoration: BoxDecoration(
                color: AppColors.cardWhite,
                border: Border(top: BorderSide(color: AppColors.borderSubtle)),
              ),
              child: Row(
                children: <Widget>[
                  Container(
                    decoration: BoxDecoration(
                      color: AppColors.tealSoft,
                      shape: BoxShape.circle,
                    ),
                    child: IconButton(
                      tooltip: bn ? 'রিসিট ছবি' : 'Attach receipt',
                      onPressed: (_isSending || _isRecording)
                          ? null
                          : _pickPhoto,
                      icon: Icon(
                        Icons.photo_camera_outlined,
                        color: AppColors.indigoStart,
                        size: 20,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      key: const Key('ai_assistant_input_field'),
                      controller: _inputCtrl,
                      enabled: !_isRecording,
                      minLines: 1,
                      maxLines: 3,
                      textInputAction: TextInputAction.send,
                      onSubmitted: (String v) => _sendRequest(text: v),
                      decoration: InputDecoration(
                        hintText: bn ? 'মেসেজ লিখুন…' : 'Message AI…',
                        isDense: true,
                        filled: true,
                        fillColor: AppColors.surfaceMuted,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 10,
                        ),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(24),
                          borderSide: BorderSide.none,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  if (_isSending)
                    IconButton.filled(
                      key: const Key('ai_assistant_stop_btn'),
                      tooltip: bn ? 'থামান' : 'Stop',
                      onPressed: () => unawaited(_stopAnswer()),
                      style: IconButton.styleFrom(
                        backgroundColor: AppColors.textSecondary,
                        foregroundColor: Colors.white,
                      ),
                      icon: const Icon(Icons.stop_rounded, size: 21),
                    )
                  else if (hasInput && !_isRecording)
                    IconButton.filled(
                      key: const Key('ai_assistant_send_btn'),
                      onPressed: _isSending
                          ? null
                          : () => _sendRequest(text: _inputCtrl.text),
                      style: IconButton.styleFrom(
                        backgroundColor: AppColors.brandFill,
                        foregroundColor: Colors.white,
                      ),
                      icon: const Icon(Icons.send_rounded, size: 19),
                    )
                  else
                    IconButton.filled(
                      key: const Key('ai_assistant_mic_btn'),
                      onPressed: _isSending ? null : _toggleVoiceRecording,
                      style: IconButton.styleFrom(
                        backgroundColor: _isRecording
                            ? AppColors.expenseFill
                            : AppColors.brandFill,
                        foregroundColor: Colors.white,
                      ),
                      icon: Icon(
                        _isRecording ? Icons.stop_rounded : Icons.mic_rounded,
                        size: 21,
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
