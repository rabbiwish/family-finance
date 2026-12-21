import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:record/record.dart';
import 'package:uuid/uuid.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/models/accounting_models.dart';
import '../../core/money/paisa_formatter.dart';
import '../../core/supabase/supabase_client_provider.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/grouped_category_picker.dart';
import '../dashboard/dashboard_provider.dart';
import '../dues/dues_models.dart';
import '../dues/dues_repository.dart';
import '../goals/dream_goal_repository.dart';
import '../onboarding/onboarding_repository.dart';
import '../planning/planning_repository.dart';
import '../reports/reports_repository.dart';
import '../transactions/ai_voice_service.dart';
import '../transactions/transactions_repository.dart';
import 'ai_assistant_models.dart';
import 'ai_assistant_repository.dart';

/// Option 1 (Recommended): Dedicated Emerald Fintech AI Co-Pilot screen.
/// Supports text chat, 8kHz voice chat, receipt photo input, live financial
/// Q&A with highlight cards, and 1-tap confirm action cards for Transactions,
/// Shopping Lists, Projects, Personal Dues, and Dream Goals.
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

  Future<void> _sendRequest({
    String? text,
    Uint8List? audioWavBytes,
    Uint8List? imageBytes,
  }) async {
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
      _errorText = null;
    });
    _scrollToBottom();

    try {
      final AssistantResponse res = await ref
          .read(aiAssistantRepositoryProvider)
          .sendMessage(
            text: trimmed.isNotEmpty ? trimmed : null,
            audioWavBytes: audioWavBytes,
            imageBytes: imageBytes,
            history: prevHistory,
            locale: locale,
          );
      if (!mounted) return;

      // Replace placeholder voice bubble with actual Gemini transcript if available
      if (audioWavBytes != null && res.transcript.isNotEmpty) {
        final int idx = _messages.indexWhere(
          (AssistantMessage m) => m.id == userMsg.id,
        );
        if (idx >= 0) {
          _messages[idx] = AssistantMessage(
            id: userMsg.id,
            isUser: true,
            text: res.transcript,
            isVoice: true,
            createdAt: userMsg.createdAt,
          );
        }
      }

      final AssistantMessage aiMsg = AssistantMessage(
        id: _uuid.v4(),
        isUser: false,
        text: res.replyText.isNotEmpty
            ? res.replyText
            : (bn ? 'বুঝেছি! নিচে অ্যাকশন দেখুন:' : 'Got it! See details below:'),
        highlights: res.highlights,
        actions: res.actions,
        createdAt: DateTime.now(),
      );

      setState(() {
        _messages.add(aiMsg);
        _isSending = false;
        _lastFailedText = null;
        _lastFailedAudio = null;
        _lastFailedImage = null;
      });
      await ref.read(aiAssistantRepositoryProvider).saveHistory(_messages);
      _scrollToBottom();
    } on AiVoiceException catch (e) {
      if (!mounted) return;
      setState(() {
        _isSending = false;
        _errorText = e.code == 'GEMINI_API_KEY_NOT_CONFIGURED'
            ? (bn
                  ? 'সার্ভারে এখনো Gemini API Key সেট করা হয়নি।'
                  : 'Gemini API key is not configured on the server yet.')
            : (bn
                  ? 'AI উত্তর দিতে পারেনি: ${e.message}'
                  : 'AI request failed: ${e.message}');
      });
      _scrollToBottom();
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _isSending = false;
        _errorText = bn
            ? 'নেটওয়ার্ক সংযোগে সমস্যা হয়েছে। আপনার মেসেজ/অডিও সেভ আছে—নিচে "আবার চেষ্টা করুন" চাপুন।'
            : 'Connection issue. Your message/audio is preserved—tap Retry below.';
      });
      _scrollToBottom();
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
      await _sendRequest(audioWavBytes: wav);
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
      await _sendRequest(imageBytes: bytes);
    } catch (_) {}
  }

  Future<void> _executeAction(
    String messageId,
    int actionIndex,
    AssistantAction action,
  ) async {
    final bool bn = ref.read(appLocaleProvider) == AppLocale.bn;
    final String actionKey = '$messageId:$actionIndex';
    if (_executingActionKeys.contains(actionKey)) return;

    final ActiveFamilyContext? membership =
        ref.read(currentMembershipProvider).value;
    final FamilyLedgerMetadata? metadata =
        ref.read(familyLedgerMetadataProvider).value;
    if (membership == null || metadata == null) return;

    final String familyId = membership.family.id;
    final List<FamilyAccount> allAccounts = metadata.accounts;
    final FamilyAccount? defaultWallet = _preferredPersonalWallet(
      allAccounts,
      membership.member.id,
    );
    final FamilyAccount? defaultExpenseCat = allAccounts
        .where(
          (FamilyAccount a) =>
              !a.isArchived && a.accountType == AccountType.expense,
        )
        .firstOrNull;
    final FamilyAccount? defaultIncomeCat = allAccounts
        .where(
          (FamilyAccount a) =>
              !a.isArchived && a.accountType == AccountType.income,
        )
        .firstOrNull;

    final DateTime parsedDate =
        DateTime.tryParse(action.entryDate) ?? DateTime.now();
    final DateTime cleanDate = DateTime(
      parsedDate.year,
      parsedDate.month,
      parsedDate.day,
    );

    setState(() => _executingActionKeys.add(actionKey));
    try {
      switch (action.actionType) {
        case AssistantActionType.transaction:
          final TxKind kind = switch (action.txKind) {
            'INCOME' => TxKind.income,
            'TRANSFER' => TxKind.transfer,
            _ => TxKind.expense,
          };
          String? fromId;
          String? toId;
          if (kind == TxKind.expense) {
            fromId = action.fromAccountId.isNotEmpty
                ? action.fromAccountId
                : defaultWallet?.id;
            toId = action.categoryId.isNotEmpty
                ? action.categoryId
                : defaultExpenseCat?.id;
          } else if (kind == TxKind.income) {
            fromId = action.categoryId.isNotEmpty
                ? action.categoryId
                : defaultIncomeCat?.id;
            toId = action.toAccountId.isNotEmpty
                ? action.toAccountId
                : defaultWallet?.id;
          } else {
            fromId = action.fromAccountId.isNotEmpty
                ? action.fromAccountId
                : defaultWallet?.id;
            toId = action.toAccountId.isNotEmpty ? action.toAccountId : null;
          }
          if (fromId == null ||
              toId == null ||
              fromId == toId ||
              action.amountPaisa <= 0) {
            throw StateError(
              bn
                  ? 'অ্যাকাউন্ট বা টাকার পরিমাণ অসম্পূর্ণ।'
                  : 'Incomplete account or amount.',
            );
          }
          await ref
              .read(transactionsRepositoryProvider)
              .postTransaction(
                PostTransactionRequest(
                  familyId: familyId,
                  clientTxId: _uuid.v4(),
                  txKind: kind,
                  amountPaisa: action.amountPaisa,
                  fromAccountId: fromId,
                  toAccountId: toId,
                  entryDate: cleanDate,
                  description: action.note.isNotEmpty
                      ? action.note
                      : action.title,
                  attributedMemberId: action.attributedMemberId.isNotEmpty
                      ? action.attributedMemberId
                      : membership.member.id,
                  feePaisa: action.feePaisa,
                ),
              );
          ref.invalidate(dashboardSummaryProvider);
          ref.invalidate(monthlyReportProvider);

        case AssistantActionType.shoppingList:
          final PlanningRepository planningRepo = ref.read(
            planningRepositoryProvider,
          );
          final String listId = await planningRepo.createShoppingList(
            familyId: familyId,
            title: action.title.isNotEmpty
                ? action.title
                : (bn ? 'আজকের বাজারের লিস্ট' : 'Shopping List'),
            shoppingDate: cleanDate,
          );
          final String fallbackCatId = defaultExpenseCat?.id ?? '';
          for (final AssistantShoppingItem item in action.shoppingItems) {
            final String catId = item.categoryId.isNotEmpty
                ? item.categoryId
                : fallbackCatId;
            if (catId.isEmpty) continue;
            await planningRepo.upsertShoppingItem(
              shoppingListId: listId,
              itemName: item.name,
              quantityLabel: item.quantity,
              expenseAccountId: catId,
              estimatedPaisa: item.estimatedPaisa,
            );
          }

        case AssistantActionType.project:
          await ref
              .read(planningRepositoryProvider)
              .createProject(
                familyId: familyId,
                name: action.title.isNotEmpty
                    ? action.title
                    : (bn ? 'নতুন প্রজেক্ট' : 'New Project'),
                description: action.note,
                budgetPaisa: action.amountPaisa,
              );

        case AssistantActionType.personalDue:
          final DuesRepository duesRepo = ref.read(duesRepositoryProvider);
          final String person = action.personName.trim().isNotEmpty
              ? action.personName.trim()
              : (bn ? 'অজানা ব্যক্তি' : 'Unknown Contact');
          final List<DueContact> contacts = await duesRepo.listContacts(
            familyId,
          );
          DueContact? matched;
          for (final DueContact c in contacts) {
            if (c.name.trim().toLowerCase() == person.toLowerCase()) {
              matched = c;
              break;
            }
          }
          final String contactId =
              matched?.id ??
              await duesRepo.saveContact(
                familyId: familyId,
                data: <String, dynamic>{'name': person},
              );
          final DueAction dueAct = DueAction.fromCode(action.dueAction);
          final String? walletId = action.fromAccountId.isNotEmpty
              ? action.fromAccountId
              : (action.toAccountId.isNotEmpty
                    ? action.toAccountId
                    : defaultWallet?.id);
          await duesRepo.record(
            familyId: familyId,
            clientTxId: _uuid.v4(),
            contactId: contactId,
            action: dueAct,
            amountPaisa: action.amountPaisa,
            cashAccountId: walletId,
            date: cleanDate,
            description: action.note.isNotEmpty ? action.note : action.title,
            attributedMemberId: membership.member.id,
          );
          ref.invalidate(dashboardSummaryProvider);

        case AssistantActionType.dreamGoal:
          await ref
              .read(dreamGoalRepositoryProvider)
              .saveGoal(
                familyId: familyId,
                title: action.title.isNotEmpty
                    ? action.title
                    : (bn ? 'নতুন ড্রিম গোল' : 'New Dream Goal'),
                emoji: action.emoji.isNotEmpty ? action.emoji : '🌟',
                colorHex: '#0B6E5F',
                targetPaisa: action.amountPaisa > 0
                    ? action.amountPaisa
                    : 1000000,
                savedPaisa: 0,
                note: action.note,
                createdByMemberId: membership.member.id,
              );
      }

      if (!mounted) return;
      _updateActionStatus(messageId, actionIndex, 'executed');
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              bn ? '✓ সফলভাবে সেভ হয়েছে!' : '✓ Saved successfully!',
            ),
            backgroundColor: AppColors.indigoStart,
            behavior: SnackBarBehavior.floating,
          ),
        );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(bn ? 'সেভ করা যায়নি: $e' : 'Failed to save: $e'),
            backgroundColor: AppColors.expenseRed,
            behavior: SnackBarBehavior.floating,
          ),
        );
    } finally {
      if (mounted) {
        setState(() => _executingActionKeys.remove(actionKey));
      }
    }
  }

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

  /// Strictly prefers the logged-in member's own personal Cash/Bank/MFS wallet
  /// before falling back to any other liquid account.
  FamilyAccount? _preferredPersonalWallet(
    List<FamilyAccount> allAccounts,
    String? memberId,
  ) {
    final List<FamilyAccount> wallets = allAccounts
        .where(
          (FamilyAccount a) =>
              !a.isArchived &&
              !a.isSystem &&
              ((a.accountType == AccountType.asset &&
                      (a.subtype == AccountSubtype.cash ||
                          a.subtype == AccountSubtype.bank ||
                          a.subtype == AccountSubtype.mfs)) ||
                  (a.accountType == AccountType.liability &&
                      a.subtype == AccountSubtype.creditCard)),
        )
        .toList();
    if (wallets.isEmpty) return null;
    if (memberId != null && memberId.isNotEmpty) {
      final FamilyAccount? ownCash = wallets
          .where(
            (FamilyAccount a) =>
                a.ownerMemberId == memberId && a.subtype == AccountSubtype.cash,
          )
          .firstOrNull;
      if (ownCash != null) return ownCash;
      final FamilyAccount? ownAny = wallets
          .where((FamilyAccount a) => a.ownerMemberId == memberId)
          .firstOrNull;
      if (ownAny != null) return ownAny;
    }
    return wallets.first;
  }

  Future<void> _pickCategoryForAction(
    String messageId,
    int index,
    AssistantAction action,
  ) async {
    final AppLocale locale = ref.read(appLocaleProvider);
    final FamilyLedgerMetadata? metadata =
        ref.read(familyLedgerMetadataProvider).value;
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
      _updateAction(
        messageId,
        index,
        action.copyWith(categoryId: picked.id),
      );
    }
  }

  Future<void> _pickWalletForAction(
    String messageId,
    int index,
    AssistantAction action,
  ) async {
    final bool bn = ref.read(appLocaleProvider) == AppLocale.bn;
    final FamilyLedgerMetadata? metadata =
        ref.read(familyLedgerMetadataProvider).value;
    final ActiveFamilyContext? membership =
        ref.read(currentMembershipProvider).value;
    if (metadata == null) return;

    final String myId = membership?.member.id ?? '';
    final List<FamilyAccount> wallets = metadata.accounts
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

    final String currentWalletId = action.txKind == 'INCOME'
        ? action.toAccountId
        : action.fromAccountId;

    final FamilyAccount? picked = await showModalBottomSheet<FamilyAccount>(
      context: context,
      showDragHandle: true,
      backgroundColor: Colors.white,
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
                  fontSize: 16,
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
                  tileColor: selected ? const Color(0xFFE3F2EF) : null,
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
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  subtitle: ownerLabel.isNotEmpty
                      ? Text(ownerLabel, style: const TextStyle(fontSize: 11))
                      : null,
                  trailing: selected
                      ? const Icon(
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
        action.txKind == 'INCOME' &&
                action.actionType == AssistantActionType.transaction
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
    final FamilyLedgerMetadata? metadata =
        ref.read(familyLedgerMetadataProvider).value;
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
          ? (action.amountPaisa / 100)
                .toStringAsFixed(action.amountPaisa % 100 == 0 ? 0 : 2)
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
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (BuildContext ctx) {
        return StatefulBuilder(
          builder: (BuildContext ctx, StateSetter setSheetState) {
            final bool isTx =
                action.actionType == AssistantActionType.transaction;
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
                        fontSize: 16.5,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 12),
                    if (isTx) ...<Widget>[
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
                    if (isTx ||
                        isDue ||
                        action.actionType == AssistantActionType.project ||
                        action.actionType ==
                            AssistantActionType.dreamGoal) ...<Widget>[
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
                              fontSize: 13.5,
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
                            style: const TextStyle(
                              fontSize: 13.5,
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
                        backgroundColor: AppColors.indigoStart,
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
    setState(() {
      _messages.clear();
      _errorText = null;
      _lastFailedText = null;
      _lastFailedAudio = null;
      _lastFailedImage = null;
    });
    await ref.read(aiAssistantRepositoryProvider).clearHistory();
  }

  Widget _buildEmptyWelcome(bool bn) {
    final List<String> starters = bn
        ? const <String>[
            '📊 এই মাসের খরচ কত?',
            '🛒 বাজারের লিস্ট বানাও: ২ কেজি আলু, ১ কেজি পেঁয়াজ',
            '🤝 কার কাছে কত পাওনা?',
            '📁 নতুন প্রজেক্ট তৈরি করো',
          ]
        : const <String>[
            '📊 How much did I spend this month?',
            '🛒 Create a shopping list: 2kg potato, 1kg onion',
            '🤝 Who owes me money right now?',
            '📁 Create a new project',
          ];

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
                color: const Color(0xFFE3F2EF),
                shape: BoxShape.circle,
                border: Border.all(
                  color: AppColors.indigoStart.withValues(alpha: 0.2),
                ),
              ),
              child: const Icon(
                Icons.auto_awesome_rounded,
                color: AppColors.indigoStart,
                size: 28,
              ),
            ),
            const SizedBox(height: 14),
            Text(
              bn ? 'কীভাবে সাহায্য করতে পারি?' : 'How can I help today?',
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 19,
                fontWeight: FontWeight.w800,
                color: AppColors.textPrimary,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              bn
                  ? 'যেকোনো হিসাব জিজ্ঞেস করুন বা কমান্ড দিন — লিখে অথবা ভয়েসে'
                  : 'Ask any financial question or give a command by text or voice',
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 12.5,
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
                  backgroundColor: Colors.white,
                  side: const BorderSide(color: Color(0xFFCBD5E1)),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 4,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(999),
                  ),
                  label: Text(
                    prompt,
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF334155),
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
        badgeBg = const Color(0xFFDCFCE7);
        ctaLabel = bn ? '✓ লেজারে সেভ করুন' : '✓ Save to Ledger';
      case AssistantActionType.shoppingList:
        badge = bn ? '🛒 বাজারের লিস্ট' : '🛒 Shopping List';
        accent = const Color(0xFFD97706);
        badgeBg = const Color(0xFFFEF3C7);
        ctaLabel = bn ? '✓ বাজারের লিস্ট তৈরি করুন' : '✓ Create Shopping List';
      case AssistantActionType.project:
        badge = bn ? '📁 নতুন প্রজেক্ট' : '📁 New Project';
        accent = const Color(0xFF1D4ED8);
        badgeBg = const Color(0xFFDBEAFE);
        ctaLabel = bn ? '✓ প্রজেক্ট তৈরি করুন' : '✓ Create Project';
      case AssistantActionType.personalDue:
        badge = switch (action.dueAction) {
          'BORROW' => bn ? '🤝 ধার গ্রহণ' : '🤝 Borrowed',
          'COLLECT' => bn ? '🤝 পাওনা আদায়' : '🤝 Collected Due',
          'REPAY' => bn ? '🤝 দেনা পরিশোধ' : '🤝 Repaid Due',
          _ => bn ? '🤝 ধার প্রদান' : '🤝 Lent Money',
        };
        accent = const Color(0xFF7C3AED);
        badgeBg = const Color(0xFFF3E8FF);
        ctaLabel = bn ? '✓ ধার-দেনা রেকর্ড করুন' : '✓ Record Personal Due';
      case AssistantActionType.dreamGoal:
        badge = '${action.emoji} ${bn ? 'ড্রিম গোল' : 'Dream Goal'}';
        accent = const Color(0xFF0B6E5F);
        badgeBg = const Color(0xFFE3F2EF);
        ctaLabel = bn ? '✓ ড্রিম গোল তৈরি করুন' : '✓ Create Dream Goal';
    }

    return Container(
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.all(11),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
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
                    fontSize: 10.5,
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
                    fontSize: 14,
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
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w800,
                color: AppColors.textPrimary,
              ),
            ),
          if (action.personName.isNotEmpty)
            Text(
              bn ? 'ব্যক্তি: ${action.personName}' : 'Person: ${action.personName}',
              style: const TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: AppColors.textSecondary,
              ),
            ),
          if (action.note.isNotEmpty && action.note != action.title)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                action.note,
                style: const TextStyle(
                  fontSize: 11.5,
                  color: AppColors.textSecondary,
                ),
              ),
            ),
          if (!action.isExecuted &&
              !action.isDismissed &&
              (action.actionType == AssistantActionType.transaction ||
                  action.actionType == AssistantActionType.personalDue)) ...<Widget>[
            const SizedBox(height: 8),
            Builder(
              builder: (BuildContext context) {
                final List<FamilyAccount> allAccs =
                    ref.watch(familyLedgerMetadataProvider).value?.accounts ??
                    const <FamilyAccount>[];
                final String myId =
                    ref.watch(currentMembershipProvider).value?.member.id ?? '';
                final FamilyAccount? fallbackWallet = _preferredPersonalWallet(
                  allAccs,
                  myId,
                );
                final String rawWalletId =
                    action.actionType == AssistantActionType.transaction &&
                        action.txKind == 'INCOME'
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
                final bool showCatChip =
                    action.actionType == AssistantActionType.transaction &&
                    action.txKind != 'TRANSFER';

                return Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: <Widget>[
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
                          color: const Color(0xFFFEF3C7),
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(
                            color: const Color(0xFFF59E0B).withValues(alpha: 0.45),
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            Flexible(
                              child: Text(
                                resolvedWallet?.name ??
                                    (bn ? 'অ্যাকাউন্ট বাছুন' : 'Pick Account'),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w800,
                                  color: Color(0xFF92400E),
                                ),
                              ),
                            ),
                            const SizedBox(width: 2),
                            const Icon(
                              Icons.arrow_drop_down_rounded,
                              size: 16,
                              color: Color(0xFF92400E),
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (showCatChip)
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
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(color: AppColors.indigoStart),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: <Widget>[
                              Flexible(
                                child: Text(
                                  resolvedCat?.name ??
                                      (bn ? 'ক্যাটাগরি বাছুন' : 'Pick Category'),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w800,
                                    color: AppColors.indigoStart,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 2),
                              const Icon(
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
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: AppColors.borderSubtle),
                ),
                child: Row(
                  children: <Widget>[
                    Expanded(
                      child: Text(
                        it.name,
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: AppColors.textPrimary,
                        ),
                      ),
                    ),
                    if (it.quantity.isNotEmpty)
                      Text(
                        it.quantity,
                        style: const TextStyle(
                          fontSize: 11.5,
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
              padding: const EdgeInsets.symmetric(vertical: 7),
              decoration: BoxDecoration(
                color: const Color(0xFFDCFCE7),
                borderRadius: BorderRadius.circular(10),
              ),
              alignment: Alignment.center,
              child: Text(
                bn ? '✓ সম্পন্ন হয়েছে' : '✓ Completed',
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                  color: Color(0xFF166534),
                ),
              ),
            )
          else if (action.isDismissed)
            Text(
              bn ? 'বাদ দেওয়া হয়েছে' : 'Dismissed',
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 11.5,
                color: AppColors.textSecondary,
              ),
            )
          else
            Row(
              children: <Widget>[
                OutlinedButton(
                  onPressed: busy
                      ? null
                      : () => _updateActionStatus(
                          messageId,
                          index,
                          'dismissed',
                        ),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.textSecondary,
                    side: const BorderSide(color: AppColors.borderSubtle),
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
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                OutlinedButton(
                  key: Key('assistant_action_edit_btn_$index'),
                  onPressed: busy
                      ? null
                      : () => _openEditActionSheet(messageId, index, action),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.indigoStart,
                    backgroundColor: const Color(0xFFE3F2EF),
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
                      fontSize: 11.5,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: FilledButton(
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
                              fontSize: 12,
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
          decoration: const BoxDecoration(
            color: AppColors.indigoStart,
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
              fontSize: 13,
              fontWeight: FontWeight.w600,
              height: 1.4,
            ),
          ),
        ),
      );
    }

    return Align(
      alignment: Alignment.centerLeft,
      child: Container(
        constraints: const BoxConstraints(maxWidth: 330),
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.all(13),
        decoration: BoxDecoration(
          color: Colors.white,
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
            Text(
              msg.text,
              style: const TextStyle(
                fontSize: 13,
                color: AppColors.textPrimary,
                height: 1.45,
              ),
            ),
            if (msg.highlights.isNotEmpty) ...<Widget>[
              const SizedBox(height: 8),
              ...msg.highlights.map((AssistantHighlight h) {
                final Color valColor = switch (h.tone) {
                  'danger' => AppColors.expenseRed,
                  'success' => AppColors.incomeGreen,
                  'info' => const Color(0xFF1D4ED8),
                  _ => AppColors.indigoStart,
                };
                return Container(
                  margin: const EdgeInsets.only(bottom: 5),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 7,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF8FAFC),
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
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        h.value,
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w800,
                          color: valColor,
                        ),
                      ),
                    ],
                  ),
                );
              }),
            ],
            for (int i = 0; i < msg.actions.length; i++)
              _buildActionCard(
                msg.id,
                i,
                msg.actions[i],
                bn,
                symbol,
                locale,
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
    final ActiveFamilyContext? membership =
        ref.watch(currentMembershipProvider).value;
    final String symbol = membership?.family.currencySymbol ?? '৳';
    final bool hasInput = _inputCtrl.text.trim().isNotEmpty;

    return Scaffold(
      backgroundColor: Colors.white,
      appBar: AppBar(
        backgroundColor: Colors.white,
        foregroundColor: AppColors.textPrimary,
        surfaceTintColor: Colors.white,
        elevation: 0,
        bottom: const PreferredSize(
          preferredSize: Size.fromHeight(1),
          child: Divider(height: 1, color: Color(0xFFE2E8F0)),
        ),
        title: Row(
          children: <Widget>[
            Expanded(
              child: Text(
                bn ? '🤖 AI অ্যাসিস্ট্যান্ট' : '🤖 AI Assistant',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                  color: AppColors.textPrimary,
                ),
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: const Color(0xFFDCFCE7),
                borderRadius: BorderRadius.circular(999),
              ),
              child: const Text(
                'Gemini',
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w800,
                  color: Color(0xFF166534),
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
              icon: const Icon(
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
            child: _messages.isEmpty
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
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(color: AppColors.borderSubtle),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: <Widget>[
                                const SizedBox(
                                  width: 15,
                                  height: 15,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: AppColors.indigoStart,
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Text(
                                  bn
                                      ? 'AI হিসাব বিশ্লেষণ করছে…'
                                      : 'AI is thinking…',
                                  style: const TextStyle(
                                    fontSize: 12.5,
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
                          color: const Color(0xFFFEF2F2),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: const Color(0xFFFECACA)),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: <Widget>[
                            Text(
                              _errorText!,
                              style: const TextStyle(
                                fontSize: 12,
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
              color: const Color(0xFFFEF2F2),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              child: Row(
                children: <Widget>[
                  const Icon(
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
                      style: const TextStyle(
                        fontSize: 12,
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
              decoration: const BoxDecoration(
                color: Colors.white,
                border: Border(top: BorderSide(color: AppColors.borderSubtle)),
              ),
              child: Row(
                children: <Widget>[
                  Container(
                    decoration: const BoxDecoration(
                      color: Color(0xFFE3F2EF),
                      shape: BoxShape.circle,
                    ),
                    child: IconButton(
                      tooltip: bn ? 'রিসিট ছবি' : 'Attach receipt',
                      onPressed: (_isSending || _isRecording)
                          ? null
                          : _pickPhoto,
                      icon: const Icon(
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
                        fillColor: const Color(0xFFF1F5F9),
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
                  if (hasInput && !_isRecording)
                    IconButton.filled(
                      key: const Key('ai_assistant_send_btn'),
                      onPressed: _isSending
                          ? null
                          : () => _sendRequest(text: _inputCtrl.text),
                      style: IconButton.styleFrom(
                        backgroundColor: AppColors.indigoStart,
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
                            ? AppColors.expenseRed
                            : AppColors.indigoStart,
                        foregroundColor: Colors.white,
                      ),
                      icon: Icon(
                        _isRecording
                            ? Icons.stop_rounded
                            : Icons.mic_rounded,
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
