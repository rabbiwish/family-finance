import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/models/accounting_models.dart';
import '../../core/money/paisa_formatter.dart';
import '../../core/supabase/supabase_client_provider.dart';
import '../../core/theme/app_theme.dart';
import '../dashboard/dashboard_provider.dart';
import '../dues/dues_sheets.dart';
import '../onboarding/onboarding_repository.dart';
import '../reports/reports_repository.dart';
import '../sms_automation/message_hint_widgets.dart';
import '../sms_automation/sms_automation_models.dart';
import '../sms_automation/sms_automation_repository.dart';
import '../transactions/ai_voice_service.dart';
import '../transactions/quick_entry_sheet.dart';
import '../transactions/smart_entry_parser.dart';
import '../transactions/transactions_repository.dart';
import 'bank_notification_service.dart';

SmartParsedEntry _parseNotification(
  CapturedBankNotification item,
  List<FamilyAccount> accounts,
) => SmartEntryParser.parse(
  '${item.source} ${item.title} ${item.text}',
  accounts: accounts,
  now: item.timestamp,
);

DateTime _entryDateOf(CapturedBankNotification item, SmartParsedEntry parsed) =>
    parsed.entryDate ??
    DateTime(item.timestamp.year, item.timestamp.month, item.timestamp.day);

String _descriptionOf(CapturedBankNotification item, SmartParsedEntry parsed) =>
    parsed.note?.isNotEmpty == true
    ? '${item.source} · ${parsed.note}'
    : item.source;

/// [parsed] with the category last used for the same shop, when known.
SmartParsedEntry _withKnownCategory(
  SmartParsedEntry parsed,
  MessageHint? hint,
  List<FamilyAccount> accounts,
) {
  final FamilyAccount? known = accounts
      .where((FamilyAccount a) => a.id == hint?.categoryAccountId)
      .firstOrNull;
  final AccountType wanted = parsed.txKind == TxKind.income
      ? AccountType.income
      : AccountType.expense;
  if (known == null ||
      known.accountType != wanted ||
      parsed.txKind == TxKind.transfer) {
    return parsed;
  }
  return SmartParsedEntry(
    rawText: parsed.rawText,
    isSms: parsed.isSms,
    txKind: parsed.txKind,
    amountPaisa: parsed.amountPaisa,
    feePaisa: parsed.feePaisa,
    fromAccount: parsed.fromAccount,
    toAccount: parsed.toAccount,
    category: known,
    entryDate: parsed.entryDate,
    note: parsed.note,
  );
}

/// Shop category and possible duplicates for the waiting phone messages.
final FutureProvider<Map<String, MessageHint>> pendingBankHintsProvider =
    FutureProvider<Map<String, MessageHint>>((Ref ref) async {
      final ActiveFamilyContext? membership = await ref.watch(
        currentMembershipProvider.future,
      );
      final List<CapturedBankNotification> items = await ref.watch(
        pendingBankNotificationsProvider.future,
      );
      if (membership == null || items.isEmpty) {
        return const <String, MessageHint>{};
      }
      final FamilyLedgerMetadata meta = await ref.watch(
        familyLedgerMetadataProvider.future,
      );
      return ref
          .watch(smsAutomationRepositoryProvider)
          .reviewMessages(
            membership.family.id,
            items.map((CapturedBankNotification item) {
              final SmartParsedEntry p = _parseNotification(
                item,
                meta.accounts,
              );
              return MessageReviewItem(
                key: item.id,
                txKind: p.txKind ?? TxKind.expense,
                amountPaisa: p.amountPaisa ?? 0,
                entryDate: _entryDateOf(item, p),
                merchant: p.note ?? '',
              );
            }).toList(),
          );
    }, retry: (int _, Object _) => null);

/// Option 1: Non-intrusive Home Dashboard banner shown only when 1+ Android
/// Bank/bKash/Nagad transaction notifications are waiting for 1-tap approval.
class AutoBankInboxBanner extends ConsumerWidget {
  const AutoBankInboxBanner({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final List<CapturedBankNotification> pending =
        ref.watch(pendingBankNotificationsProvider).value ??
            const <CapturedBankNotification>[];
    if (pending.isEmpty) {
      return const SizedBox.shrink();
    }

    final AppLocale locale = ref.watch(appLocaleProvider);
    final bool bn = locale == AppLocale.bn;
    final String countStr =
        PaisaFormatter.toLocalizedDigits(pending.length.toString(), locale);

    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(18),
        child: InkWell(
          key: const Key('auto_bank_inbox_banner'),
          borderRadius: BorderRadius.circular(18),
          onTap: () => showAutoBankReviewSheet(context),
          child: Ink(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: <Color>[AppColors.heroStart, AppColors.heroTint(const Color(0xFF0369A1))],
              ),
              borderRadius: BorderRadius.circular(18),
              boxShadow: <BoxShadow>[
                BoxShadow(
                  color: (AppColors.dark ? Colors.black : const Color(0xFF0369A1)).withValues(alpha: 0.22),
                  blurRadius: 12,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: Row(
              children: <Widget>[
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.20),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Icon(
                    Icons.bolt_rounded,
                    color: Colors.white,
                    size: 22,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        bn
                            ? '$countStrটি ব্যাংক/বিকাশ লেনদেন পাওয়া গেছে'
                            : '$countStr bank/MFS transaction(s) detected',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: AppText.body,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        bn
                            ? 'ট্যাপ করে ১ ক্লিকে লেজারে যোগ করুন'
                            : 'Tap to review & post in 1 tap',
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.90),
                          fontSize: AppText.small,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                ),
                const Icon(
                  Icons.chevron_right_rounded,
                  color: Colors.white,
                  size: 24,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Opens the Option 1 Pending Bank/bKash Review Sheet.
Future<void> showAutoBankReviewSheet(BuildContext context) {
  return showBlurredModalSheet<void>(
    context,
    child: const AutoBankReviewSheet(),
  );
}

class AutoBankReviewSheet extends ConsumerStatefulWidget {
  const AutoBankReviewSheet({super.key});

  @override
  ConsumerState<AutoBankReviewSheet> createState() =>
      _AutoBankReviewSheetState();
}

class _AutoBankReviewSheetState extends ConsumerState<AutoBankReviewSheet> {
  static const Uuid _uuid = Uuid();
  final Set<String> _busyIds = <String>{};
  final Set<String> _aiBusyIds = <String>{};
  final Map<String, SmartParsedEntry> _aiParsedCache =
      <String, SmartParsedEntry>{};
  String? _error;

  Future<void> _enrichWithAi(
    CapturedBankNotification item,
    FamilyLedgerMetadata meta,
    AppLocale locale,
  ) async {
    if (_aiBusyIds.contains(item.id)) return;
    setState(() {
      _aiBusyIds.add(item.id);
      _error = null;
    });
    try {
      final AiParseResult res = await ref
          .read(aiVoiceRepositoryProvider)
          .parseWithAi(
            text: '${item.source}: ${item.title} ${item.text}',
            accounts: meta.accounts,
            members: meta.members,
            locale: locale,
          );
      if (res.entries.isNotEmpty) {
        final AiParsedEntryItem first = res.entries.first;
        final Map<String, FamilyAccount> byId = <String, FamilyAccount>{
          for (final FamilyAccount a in meta.accounts) a.id: a,
        };
        final FamilyAccount? src = first.fromAccountId != null
            ? byId[first.fromAccountId!]
            : null;
        final FamilyAccount? dst = first.toAccountId != null
            ? byId[first.toAccountId!]
            : null;
        final FamilyAccount? cat = first.categoryId != null
            ? byId[first.categoryId!]
            : null;
        if (mounted) {
          setState(() {
            _aiParsedCache[item.id] = SmartParsedEntry(
              rawText: item.text,
              isSms: true,
              txKind: first.txKind,
              amountPaisa: first.amountPaisa,
              feePaisa: first.feePaisa > 0 ? first.feePaisa : null,
              fromAccount: src,
              toAccount: dst,
              category: cat,
              note: first.note.isNotEmpty ? first.note : first.summary,
              entryDate: first.entryDate,
            );
          });
        }
      }
    } catch (_) {
      // Keep offline parsed entry on transient AI errors.
    } finally {
      if (mounted) setState(() => _aiBusyIds.remove(item.id));
    }
  }

  Future<void> _dismiss(String id) async {
    await ref.read(bankNotificationServiceProvider).removeNotification(id);
    ref.invalidate(pendingBankNotificationsProvider);
  }

  Future<void> _approveAndPost(
    CapturedBankNotification item,
    SmartParsedEntry parsed,
    ActiveFamilyContext membership,
    FamilyLedgerMetadata meta,
  ) async {
    final bool bn = ref.read(appLocaleProvider) == AppLocale.bn;
    final int amountPaisa = parsed.amountPaisa ?? 0;
    if (amountPaisa <= 0) {
      setState(() {
        _error = bn
            ? 'টাকার পরিমাণ শনাক্ত হয়নি — "এডিট" চেপে ম্যানুয়ালি বসান।'
            : 'Amount not detected — tap Edit to enter manually.';
      });
      return;
    }

    final TxKind kind = parsed.txKind ?? TxKind.expense;
    final List<FamilyAccount> accounts = meta.accounts;
    final FamilyAccount? defaultExpenseCat = accounts
        .where(
          (FamilyAccount a) =>
              !a.isArchived && a.accountType == AccountType.expense,
        )
        .firstOrNull;

    String? fromId;
    String? toId;
    // Nothing is guessed: what is missing has to be chosen in Edit.
    if (kind == TxKind.expense) {
      fromId = parsed.fromAccount?.id;
      toId = parsed.category?.id;
    } else if (kind == TxKind.income) {
      fromId = parsed.category?.id;
      toId = parsed.toAccount?.id;
    } else {
      fromId = parsed.fromAccount?.id;
      toId = parsed.toAccount?.id;
    }

    if (fromId == null || toId == null || fromId == toId) {
      setState(() {
        _error = bn
            ? 'ক্যাটাগরি বা অ্যাকাউন্ট বোঝা যায়নি — "এডিট" চেপে বেছে নিন।'
            : 'Category or account not recognised — tap Edit to choose.';
      });
      return;
    }

    String? feeCatId;
    final int feePaisa = kind == TxKind.transfer ? (parsed.feePaisa ?? 0) : 0;
    if (feePaisa > 0) {
      feeCatId = accounts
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

    setState(() {
      _busyIds.add(item.id);
      _error = null;
    });

    try {
      await ref.read(transactionsRepositoryProvider).postTransaction(
            PostTransactionRequest(
              familyId: membership.family.id,
              clientTxId: _uuid.v4(),
              txKind: kind,
              amountPaisa: amountPaisa,
              fromAccountId: fromId,
              toAccountId: toId,
              entryDate: _entryDateOf(item, parsed),
              attributedMemberId: membership.member.id,
              description: _descriptionOf(item, parsed),
              feePaisa: feePaisa,
              feeExpenseAccountId: feeCatId,
            ),
          );

      await ref.read(bankNotificationServiceProvider).removeNotification(item.id);
      ref.invalidate(pendingBankNotificationsProvider);
      ref.invalidate(familyLedgerMetadataProvider);
      ref.invalidate(dashboardSummaryProvider);
      ref.invalidate(transactionsListProvider);
      ref.invalidate(monthlyReportProvider);
      ref.invalidate(periodReportProvider);
    } catch (e) {
      if (mounted) {
        setState(() => _error = e.toString());
      }
    } finally {
      if (mounted) {
        setState(() => _busyIds.remove(item.id));
      }
    }
  }

  Future<void> _openInQuickEntry(
    CapturedBankNotification item,
    SmartParsedEntry parsed,
  ) async {
    final bool? posted = await showQuickEntrySheet(
      context,
      initialKind: parsed.txKind ?? TxKind.expense,
      initialAmountPaisa: parsed.amountPaisa,
      initialAccountId: parsed.txKind == TxKind.income
          ? parsed.toAccount?.id
          : parsed.fromAccount?.id,
      initialCategoryId: parsed.category?.id,
      initialNote: _descriptionOf(item, parsed),
      initialDate: _entryDateOf(item, parsed),
    );
    if (posted == true) {
      await _dismiss(item.id);
    }
  }

  /// Saves the message as money lent; it stays waiting if cancelled.
  Future<void> _lend(
    CapturedBankNotification item,
    SmartParsedEntry parsed,
  ) async {
    final bool saved = await showLendFromMessage(
      context,
      prefill: DuePrefill(
        amountPaisa: parsed.amountPaisa ?? 0,
        accountId: parsed.fromAccount?.id,
        categoryId: parsed.category?.id,
        date: _entryDateOf(item, parsed),
        note: _descriptionOf(item, parsed),
      ),
    );
    if (saved && mounted) {
      await _dismiss(item.id);
    }
  }

  @override
  Widget build(BuildContext context) {
    final AppLocale locale = ref.watch(appLocaleProvider);
    final bool bn = locale == AppLocale.bn;
    final ActiveFamilyContext? membership =
        ref.watch(currentMembershipProvider).value;
    final FamilyLedgerMetadata? meta =
        ref.watch(familyLedgerMetadataProvider).value;
    final List<CapturedBankNotification> items =
        ref.watch(pendingBankNotificationsProvider).value ??
            const <CapturedBankNotification>[];
    final Map<String, MessageHint> hints =
        ref.watch(pendingBankHintsProvider).value ??
            const <String, MessageHint>{};
    final String symbol = membership?.family.currencySymbol ?? r'$';
    final double bottomPad = MediaQuery.of(context).viewPadding.bottom + 16;

    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.85,
      ),
      child: Container(
        decoration: BoxDecoration(
          color: AppColors.surfaceMuted,
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
              child: Row(
                children: <Widget>[
                  Icon(
                    Icons.bolt_rounded,
                    color: AppColors.indigoStart,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      bn
                          ? 'অটো-ডিটেক্টেড ব্যাংক/বিকাশ (${PaisaFormatter.toLocalizedDigits(items.length.toString(), locale)})'
                          : 'Auto-Detected Transactions (${items.length})',
                      style: TextStyle(
                        fontSize: AppText.title,
                        fontWeight: FontWeight.w800,
                        color: AppColors.textPrimary,
                      ),
                    ),
                  ),
                  if (items.isNotEmpty)
                    TextButton(
                      onPressed: () async {
                        await ref
                            .read(bankNotificationServiceProvider)
                            .clearAll();
                        ref.invalidate(pendingBankNotificationsProvider);
                      },
                      child: Text(
                        bn ? 'সব মুছুন' : 'Clear all',
                        style: TextStyle(color: AppColors.expenseRed),
                      ),
                    ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Text(
                  _error!,
                  style: TextStyle(
                    color: AppColors.expenseRed,
                    fontSize: AppText.small,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            Flexible(
              child: items.isEmpty
                  ? Padding(
                      padding: EdgeInsets.fromLTRB(24, 28, 24, bottomPad + 16),
                      child: Text(
                        bn
                            ? 'সব ব্যাংক/বিকাশ লেনদেন রিভিউ হয়ে গেছে ✓'
                            : 'All bank/MFS alerts reviewed ✓',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: AppText.body,
                          fontWeight: FontWeight.w600,
                          color: AppColors.indigoStart,
                        ),
                      ),
                    )
                  : ListView.separated(
                      shrinkWrap: true,
                      padding: EdgeInsets.fromLTRB(16, 4, 16, bottomPad),
                      itemCount: items.length,
                      separatorBuilder: (BuildContext _, int _) =>
                          const SizedBox(height: 10),
                      itemBuilder: (BuildContext context, int index) {
                        final CapturedBankNotification item = items[index];
                        final List<FamilyAccount> accounts =
                            meta?.accounts ?? const <FamilyAccount>[];
                        final MessageHint? hint = hints[item.id];
                        final SmartParsedEntry parsed = _withKnownCategory(
                          _aiParsedCache[item.id] ??
                              _parseNotification(item, accounts),
                          hint,
                          accounts,
                        );
                        final bool busy = _busyIds.contains(item.id);
                        final bool aiBusy = _aiBusyIds.contains(item.id);
                        final bool aiMatched =
                            _aiParsedCache.containsKey(item.id);
                        return _PendingBankCard(
                          item: item,
                          parsed: parsed,
                          symbol: symbol,
                          locale: locale,
                          busy: busy,
                          aiBusy: aiBusy,
                          aiMatched: aiMatched,
                          duplicate: hint?.duplicate,
                          onLend: membership == null
                              ? null
                              : () => _lend(item, parsed),
                          onAiMatch: meta == null
                              ? null
                              : () => _enrichWithAi(item, meta, locale),
                          onDismiss: () => _dismiss(item.id),
                          onEdit: () => _openInQuickEntry(item, parsed),
                          onApprove: membership == null || meta == null
                              ? null
                              : () => _approveAndPost(
                                  item,
                                  parsed,
                                  membership,
                                  meta,
                                ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PendingBankCard extends StatelessWidget {
  const _PendingBankCard({
    required this.item,
    required this.parsed,
    required this.symbol,
    required this.locale,
    required this.busy,
    this.aiBusy = false,
    this.aiMatched = false,
    this.onAiMatch,
    this.duplicate,
    this.onLend,
    required this.onDismiss,
    required this.onEdit,
    required this.onApprove,
  });

  final CapturedBankNotification item;
  final SmartParsedEntry parsed;
  final String symbol;
  final AppLocale locale;
  final bool busy;
  final bool aiBusy;
  final bool aiMatched;
  final VoidCallback? onAiMatch;
  final MessageDuplicate? duplicate;
  final VoidCallback? onLend;
  final VoidCallback onDismiss;
  final VoidCallback onEdit;
  final VoidCallback? onApprove;

  @override
  Widget build(BuildContext context) {
    final bool bn = locale == AppLocale.bn;
    final TxKind kind = parsed.txKind ?? TxKind.expense;
    final bool isMfs = item.source.toLowerCase().contains('bkash') ||
        item.source.toLowerCase().contains('nagad') ||
        item.source.toLowerCase().contains('rocket');

    final String title;
    final Color amountColor;
    final String prefix;
    if (kind == TxKind.transfer) {
      title =
          '${parsed.fromAccount?.name ?? item.source} → ${parsed.toAccount?.name ?? (bn ? 'ক্যাশ' : 'Cash')}';
      amountColor = AppColors.indigoStart;
      prefix = '⇄ ';
    } else if (kind == TxKind.income) {
      title = parsed.category?.name ?? (bn ? 'আয়' : 'Income');
      amountColor = AppColors.incomeGreen;
      prefix = '+';
    } else {
      title = parsed.category?.name ??
          (parsed.note?.isNotEmpty == true ? parsed.note! : item.source);
      amountColor = AppColors.expenseRed;
      prefix = '-';
    }

    final String amountText = parsed.amountPaisa != null
        ? '$prefix${PaisaFormatter.format(parsed.amountPaisa!, symbol: symbol, locale: locale)}'
        : '—';

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.cardWhite,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: isMfs
                                ? AppColors.pinkSoft
                                : AppColors.transferSoft,
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            item.source,
                            style: TextStyle(
                              fontSize: AppText.caption,
                              fontWeight: FontWeight.w800,
                              color: isMfs
                                  ? AppColors.pinkText
                                  : AppColors.transferBlue,
                            ),
                          ),
                        ),
                        if (onAiMatch != null) ...<Widget>[
                          const SizedBox(width: 6),
                          InkWell(
                            onTap: aiBusy ? null : onAiMatch,
                            borderRadius: BorderRadius.circular(6),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: aiMatched
                                    ? AppColors.incomeSoft
                                    : AppColors.purpleSoft,
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                aiBusy
                                    ? '...'
                                    : (aiMatched
                                        ? (bn ? '✨ AI মিলেছে' : '✨ AI Matched')
                                        : (bn ? '✨ AI খাত' : '✨ AI Match')),
                                style: TextStyle(
                                  fontSize: AppText.caption,
                                  fontWeight: FontWeight.w800,
                                  color: aiMatched
                                      ? AppColors.incomeGreen
                                      : AppColors.purpleText,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 5),
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: AppText.body,
                        fontWeight: FontWeight.w800,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    if (parsed.feePaisa != null &&
                        parsed.feePaisa! > 0) ...<Widget>[
                      const SizedBox(height: 2),
                      Text(
                        '${bn ? 'ফি' : 'Fee'}: ${PaisaFormatter.format(parsed.feePaisa!, symbol: symbol, locale: locale)}',
                        style: TextStyle(
                          fontSize: AppText.small,
                          fontWeight: FontWeight.w700,
                          color: AppColors.indigoStart,
                        ),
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
          const SizedBox(height: 6),
          Text(
            item.text,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: AppText.small,
              color: AppColors.textSecondary,
              height: 1.35,
            ),
          ),
          if (duplicate != null) DuplicateMessageNotice(duplicate: duplicate!),
          const SizedBox(height: 10),
          Row(
            children: <Widget>[
              OutlinedButton(
                key: Key('dismiss_bank_notif_${item.id}'),
                onPressed: busy ? null : onDismiss,
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppColors.expenseRed,
                  side: BorderSide(color: AppColors.expenseLine),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 9,
                  ),
                  minimumSize: Size.zero,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
                child: const Icon(Icons.close_rounded, size: 17),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton(
                  onPressed: busy ? null : onEdit,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.textPrimary,
                    side: BorderSide(color: AppColors.borderSubtle),
                    padding: const EdgeInsets.symmetric(vertical: 9),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  child: Text(
                    bn ? 'এডিট' : 'Edit',
                    style: const TextStyle(
                      fontSize: AppText.label,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                flex: 2,
                child: FilledButton.icon(
                  key: Key('approve_bank_notif_${item.id}'),
                  onPressed: busy ? null : onApprove,
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.brandFill,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 9),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  icon: busy
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Icon(Icons.check_rounded, size: 17),
                  label: Text(
                    bn ? 'লেজারে অ্যাড' : 'Add to Ledger',
                    style: const TextStyle(
                      fontSize: AppText.label,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ),
            ],
          ),
          if (kind == TxKind.expense)
            LendMessageButton(
              key: Key('lend_bank_notif_${item.id}'),
              bengali: bn,
              onPressed: busy ? null : onLend,
            ),
        ],
      ),
    );
  }
}
