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
import 'sms_automation_models.dart';
import 'sms_automation_repository.dart';

/// Option 1 — 3-Step Guided iPhone Apple Shortcuts SMS Setup + Live Test +
/// Review/Auto-Save Mode Toggle + Pending SMS 1-Tap Approval.
class IphoneShortcutScreen extends ConsumerStatefulWidget {
  const IphoneShortcutScreen({super.key});

  @override
  ConsumerState<IphoneShortcutScreen> createState() =>
      _IphoneShortcutScreenState();
}

class _IphoneShortcutScreenState extends ConsumerState<IphoneShortcutScreen> {
  bool _isTesting = false;
  bool _isUpdatingAutoPost = false;
  bool _isRegenerating = false;
  final Set<String> _approvingIds = <String>{};

  Future<void> _copyText(String value, String toast) async {
    await Clipboard.setData(ClipboardData(text: value));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(toast), duration: const Duration(seconds: 2)),
    );
  }

  Future<void> _sendTestSms(SmsWebhookConfig config, AppLocale locale) async {
    final bool bn = locale == AppLocale.bn;
    setState(() => _isTesting = true);
    try {
      final Map<String, dynamic> res = await ref
          .read(smsAutomationRepositoryProvider)
          .sendTestSms(
            webhookUrl: config.webhookUrl,
            sender: 'UCB',
            message:
                'Test SMS: Spent BDT 450.00 at LAZZ PHARMA using UCB Credit Card on ${DateTime.now().toIso8601String().slice(0, 10)}.',
          );
      ref.invalidate(pendingCloudSmsProvider);
      ref.invalidate(familyLedgerMetadataProvider);
      if (mounted) {
        final String status = (res['status'] as String?) ?? 'OK';
        final String desc = (res['description'] as String?) ?? '';
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              bn
                  ? '✓ টেস্ট সফল! ($status${desc.isNotEmpty ? ' · $desc' : ''})'
                  : '✓ Test succeeded! ($status${desc.isNotEmpty ? ' · $desc' : ''})',
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              bn ? 'টেস্ট পাঠানো যায়নি: $e' : 'Test failed: $e',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isTesting = false);
    }
  }

  Future<void> _approveEntry(
    PendingSmsEntry entry,
    ActiveFamilyContext membership,
    FamilyLedgerMetadata? meta,
    AppLocale locale,
  ) async {
    final bool bn = locale == AppLocale.bn;
    final List<FamilyAccount> accounts =
        meta?.accounts ?? const <FamilyAccount>[];
    String? fromId = entry.fromAccountId;
    String? toId = entry.toAccountId;

    if (fromId == null) {
      for (final FamilyAccount a in accounts) {
        if (!a.isArchived &&
            !a.isSystem &&
            a.accountType == AccountType.asset &&
            a.isLiquid) {
          fromId = a.id;
          break;
        }
      }
    }
    if (toId == null) {
      for (final FamilyAccount a in accounts) {
        if (!a.isArchived &&
            !a.isSystem &&
            a.accountType ==
                (entry.txKind == TxKind.income
                    ? AccountType.income
                    : AccountType.expense)) {
          toId = a.id;
          break;
        }
      }
    }

    if (fromId == null || toId == null || entry.amountPaisa <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            bn
                ? 'অ্যাকাউন্ট বা খাত পাওয়া যায়নি।'
                : 'Matching account or category not found.',
          ),
        ),
      );
      return;
    }

    setState(() => _approvingIds.add(entry.id));
    try {
      await approvePendingCloudSms(
        ref,
        entry: entry,
        membership: membership,
        fromAccountId: fromId,
        toAccountId: toId,
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              bn ? '✓ লেজারে সফলভাবে যুক্ত হয়েছে!' : '✓ Added to ledger!',
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.toString())),
        );
      }
    } finally {
      if (mounted) setState(() => _approvingIds.remove(entry.id));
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
    final AsyncValue<SmsWebhookConfig?> configAsync =
        ref.watch(smsWebhookConfigProvider);
    final AsyncValue<List<PendingSmsEntry>> pendingAsync =
        ref.watch(pendingCloudSmsProvider);

    final String symbol = membership?.family.currencySymbol ?? '৳';
    final Map<String, String> accNames = <String, String>{
      for (final FamilyAccount a in (meta?.accounts ?? const <FamilyAccount>[]))
        a.id: a.name,
    };
    final double bottomBarPad = MediaQuery.of(context).viewPadding.bottom + 12;

    return Scaffold(
      backgroundColor: AppColors.canvasTop,
      appBar: AppBar(
        backgroundColor: AppColors.indigoStart,
        foregroundColor: Colors.white,
        elevation: 0,
        title: Text(
          bn ? '🍎 iPhone SMS শর্টকাট' : '🍎 iPhone SMS Shortcut',
          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
        ),
      ),
      body: configAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (Object err, StackTrace _) => Center(
          child: Text(
            bn ? 'সেটআপ তথ্য লোড করা যায়নি।' : 'Unable to load webhook config.',
          ),
        ),
        data: (SmsWebhookConfig? config) {
          if (config == null || membership == null) {
            return Center(
              child: Text(
                bn
                    ? 'শর্টকাট সেটআপের জন্য সাইন-ইন প্রয়োজন।'
                    : 'Sign in to configure iPhone SMS shortcut.',
              ),
            );
          }

          final List<PendingSmsEntry> pending =
              pendingAsync.value ?? const <PendingSmsEntry>[];

          return Column(
            children: <Widget>[
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 20),
                  children: <Widget>[
                    // Hero Banner (Option 1)
                    Container(
                      key: const Key('iphone_shortcut_hero'),
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: <Color>[Color(0xFF0F172A), Color(0xFF0B6E5F)],
                        ),
                        borderRadius: BorderRadius.circular(18),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Row(
                            children: <Widget>[
                              Expanded(
                                child: Text(
                                  '🍎 Apple Shortcuts + Gemini AI',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                    color: Colors.white.withValues(alpha: 0.9),
                                  ),
                                ),
                              ),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 9,
                                  vertical: 3,
                                ),
                                decoration: BoxDecoration(
                                  color: Colors.white.withValues(alpha: 0.2),
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Text(
                                  bn ? '● সক্রিয়' : '● Active',
                                  style: const TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w800,
                                    color: Colors.white,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          Text(
                            bn
                                ? 'কপি-পেস্ট ছাড়াই অটো SMS এন্ট্রি'
                                : 'Auto SMS Entries Without Copy-Paste',
                            style: const TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w800,
                              color: Color(0xFFFDE68A),
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            bn
                                ? 'OTP অটো বাদ যাবে · Gemini AI নিজেই আপনার অ্যাকাউন্ট ও খরচের খাত বুঝে নেবে।'
                                : 'OTPs auto-ignored · Gemini AI automatically matches your account & category.',
                            style: TextStyle(
                              fontSize: 12,
                              color: Colors.white.withValues(alpha: 0.9),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),

                    // Step 1: Secret Webhook URL
                    _StepCard(
                      stepNum: bn ? '১' : '1',
                      title: bn
                          ? 'আপনার গোপন Webhook URL কপি করুন'
                          : 'Copy Your Secret Webhook URL',
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: <Widget>[
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 9,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0xFFF1F5F9),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: const Color(0xFFCBD5E1),
                              ),
                            ),
                            child: Row(
                              children: <Widget>[
                                Expanded(
                                  child: Text(
                                    config.webhookUrl,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 11.5,
                                      fontFamily: 'monospace',
                                      color: AppColors.textPrimary,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                ElevatedButton(
                                  key: const Key('iphone_copy_url_btn'),
                                  onPressed: () => _copyText(
                                    config.webhookUrl,
                                    bn
                                        ? '✓ Webhook URL কপি হয়েছে!'
                                        : '✓ Webhook URL copied!',
                                  ),
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: AppColors.indigoStart,
                                    foregroundColor: Colors.white,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                      vertical: 6,
                                    ),
                                    minimumSize: Size.zero,
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                  ),
                                  child: Text(
                                    bn ? 'কপি' : 'Copy',
                                    style: const TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 6),
                          Align(
                            alignment: Alignment.centerRight,
                            child: TextButton.icon(
                              onPressed: _isRegenerating
                                  ? null
                                  : () async {
                                      setState(() => _isRegenerating = true);
                                      try {
                                        await ref
                                            .read(
                                                smsAutomationRepositoryProvider)
                                            .getOrCreateToken(
                                              membership.family.id,
                                              regenerate: true,
                                            );
                                        ref.invalidate(
                                            smsWebhookConfigProvider);
                                      } finally {
                                        if (mounted) {
                                          setState(
                                              () => _isRegenerating = false);
                                        }
                                      }
                                    },
                              icon: const Icon(Icons.refresh_rounded, size: 15),
                              label: Text(
                                bn ? 'নতুন টোকেন তৈরি' : 'Regenerate Token',
                                style: const TextStyle(fontSize: 11.5),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),

                    // Step 2: Apple Shortcuts 1-Minute Setup Guide
                    _StepCard(
                      stepNum: bn ? '২' : '2',
                      title: bn
                          ? 'iPhone-এর Shortcuts অ্যাপে ১ মিনিটের সেটআপ'
                          : '1-Minute Setup in iPhone Shortcuts App',
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          _GuideLine(
                            bn
                                ? '• iPhone-এ "Shortcuts" অ্যাপ খুলুন → নিচে Automation → "+" → Message'
                                : '• Open "Shortcuts" app → Automation → "+" → Message',
                          ),
                          _GuideLine(
                            bn
                                ? '• Sender-এ নিচের ব্যাংক/বিকাশ নাম দিন → "Run Immediately" অন করুন → Next'
                                : '• Add Bank/bKash sender below → enable "Run Immediately" → Next',
                          ),
                          _GuideLine(
                            bn
                                ? '• "New Blank Automation" → Add Action → "Get Contents of URL"'
                                : '• "New Blank Automation" → Add Action → "Get Contents of URL"',
                          ),
                          _GuideLine(
                            bn
                                ? '• URL ঘরে ধাপ ১-এর লিঙ্ক পেস্ট করুন → Method: POST → Request Body: JSON → Key: "message", Value: "Shortcut Input" → Done!'
                                : '• Paste Step 1 URL → Method: POST → Body: JSON → Key: "message", Value: "Shortcut Input" → Done!',
                          ),
                          const SizedBox(height: 8),
                          Text(
                            bn
                                ? 'ব্যাংক/বিকাশ সেন্ডার (ট্যাপ করলে কপি হবে):'
                                : 'Tap any Bank/MFS sender to copy:',
                            style: const TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              color: AppColors.textSecondary,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: kBdBankSenders.map((String s) {
                              return ActionChip(
                                label: Text(
                                  s,
                                  style: const TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w700,
                                    color: AppColors.indigoStart,
                                  ),
                                ),
                                backgroundColor: const Color(0xFFE3F2EF),
                                side: BorderSide.none,
                                onPressed: () => _copyText(
                                  s,
                                  bn ? '✓ "$s" কপি হয়েছে' : '✓ Copied "$s"',
                                ),
                              );
                            }).toList(),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),

                    // Mode Toggle: Review vs 100% Auto-Save
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.cardWhite,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: AppColors.borderSubtle),
                      ),
                      child: SwitchListTile(
                        key: const Key('iphone_auto_post_switch'),
                        contentPadding: EdgeInsets.zero,
                        title: Text(
                          bn
                              ? '⚡ সরাসরি লেজারে অটো-সেভ'
                              : '⚡ Hands-Free Auto-Save to Ledger',
                          style: const TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w800,
                            color: AppColors.textPrimary,
                          ),
                        ),
                        subtitle: Text(
                          config.autoPost
                              ? (bn
                                  ? 'চালু আছে: SMS এলেই আপনার ক্লিক ছাড়াই লেজারে সেভ হবে'
                                  : 'ON: SMS posts straight to ledger without review')
                              : (bn
                                  ? 'বন্ধ আছে (রেকমেন্ডেড): হোম স্ক্রিনে ১-ট্যাপ রিভিউ ব্যানার দেখাবে'
                                  : 'OFF (Recommended): Shows 1-tap review banner on Home'),
                          style: const TextStyle(fontSize: 11.5),
                        ),
                        value: config.autoPost,
                        activeThumbColor: AppColors.indigoStart,
                        onChanged: _isUpdatingAutoPost
                            ? null
                            : (bool v) async {
                                setState(() => _isUpdatingAutoPost = true);
                                try {
                                  await ref
                                      .read(smsAutomationRepositoryProvider)
                                      .setAutoPost(membership.family.id, v);
                                  ref.invalidate(smsWebhookConfigProvider);
                                } finally {
                                  if (mounted) {
                                    setState(() => _isUpdatingAutoPost = false);
                                  }
                                }
                              },
                      ),
                    ),

                    // Pending Cloud SMS Queue (if any)
                    if (pending.isNotEmpty) ...<Widget>[
                      const SizedBox(height: 16),
                      Text(
                        bn
                            ? '📲 রিভিউয়ের অপেক্ষায় (${PaisaFormatter.toLocalizedDigits(pending.length.toString(), locale)}টি)'
                            : '📲 Pending SMS Review (${pending.length})',
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w800,
                          color: AppColors.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 8),
                      for (final PendingSmsEntry item in pending)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: Container(
                            padding: const EdgeInsets.all(13),
                            decoration: BoxDecoration(
                              color: AppColors.cardWhite,
                              borderRadius: BorderRadius.circular(15),
                              border: Border.all(color: AppColors.borderSubtle),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                                Row(
                                  children: <Widget>[
                                    Expanded(
                                      child: Text(
                                        '${item.sender} · ${accNames[item.toAccountId] ?? item.description}',
                                        style: const TextStyle(
                                          fontSize: 13.5,
                                          fontWeight: FontWeight.w800,
                                        ),
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                    Text(
                                      PaisaFormatter.format(
                                        item.amountPaisa,
                                        symbol: symbol,
                                        locale: locale,
                                      ),
                                      style: TextStyle(
                                        fontSize: 14.5,
                                        fontWeight: FontWeight.w800,
                                        color: item.txKind == TxKind.income
                                            ? AppColors.incomeGreen
                                            : AppColors.expenseRed,
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  '${accNames[item.fromAccountId] ?? ''} · ${item.description}',
                                  style: const TextStyle(
                                    fontSize: 11.5,
                                    color: AppColors.textSecondary,
                                  ),
                                ),
                                const SizedBox(height: 10),
                                Row(
                                  children: <Widget>[
                                    OutlinedButton(
                                      onPressed: () async {
                                        await ref
                                            .read(
                                                smsAutomationRepositoryProvider)
                                            .dismissEntry(item.id);
                                        ref.invalidate(pendingCloudSmsProvider);
                                      },
                                      style: OutlinedButton.styleFrom(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 12,
                                          vertical: 8,
                                        ),
                                      ),
                                      child: Text(
                                        bn ? 'বাদ দিন' : 'Dismiss',
                                        style: const TextStyle(fontSize: 12),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: ElevatedButton(
                                        onPressed:
                                            _approvingIds.contains(item.id)
                                                ? null
                                                : () => _approveEntry(
                                                      item,
                                                      membership,
                                                      meta,
                                                      locale,
                                                    ),
                                        style: ElevatedButton.styleFrom(
                                          backgroundColor:
                                              AppColors.indigoStart,
                                          foregroundColor: Colors.white,
                                          padding: const EdgeInsets.symmetric(
                                            vertical: 8,
                                          ),
                                        ),
                                        child: Text(
                                          bn ? '✓ লেজারে অ্যাড' : '✓ Add to Ledger',
                                          style: const TextStyle(
                                            fontSize: 12.5,
                                            fontWeight: FontWeight.w800,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ],
                ),
              ),

              // Step 3 Sticky CTA: Live Test SMS Button
              Container(
                padding: EdgeInsets.fromLTRB(16, 10, 16, bottomBarPad),
                decoration: const BoxDecoration(
                  color: AppColors.cardWhite,
                  border: Border(
                    top: BorderSide(color: AppColors.borderSubtle),
                  ),
                ),
                child: SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    key: const Key('iphone_test_sms_btn'),
                    onPressed: _isTesting
                        ? null
                        : () => _sendTestSms(config, locale),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.indigoStart,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    icon: _isTesting
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Icon(Icons.science_rounded, size: 19),
                    label: Text(
                      bn
                          ? '🧪 টেস্ট SMS পাঠিয়ে যাচাই করুন'
                          : '🧪 Send Test SMS to Verify',
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

extension _SafeSlice on String {
  String slice(int start, int end) =>
      length >= end ? substring(start, end) : this;
}

class _StepCard extends StatelessWidget {
  const _StepCard({
    required this.stepNum,
    required this.title,
    required this.child,
  });

  final String stepNum;
  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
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
              Container(
                width: 22,
                height: 22,
                decoration: const BoxDecoration(
                  color: AppColors.indigoStart,
                  shape: BoxShape.circle,
                ),
                alignment: Alignment.center,
                child: Text(
                  stepNum,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    color: Colors.white,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w800,
                    color: AppColors.textPrimary,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          child,
        ],
      ),
    );
  }
}

class _GuideLine extends StatelessWidget {
  const _GuideLine(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 5),
      child: Text(
        text,
        style: const TextStyle(
          fontSize: 12.5,
          color: AppColors.textPrimary,
          height: 1.4,
        ),
      ),
    );
  }
}
