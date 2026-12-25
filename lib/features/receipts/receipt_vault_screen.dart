import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/money/paisa_formatter.dart';
import '../../core/supabase/supabase_client_provider.dart';
import '../../core/theme/app_theme.dart';
import '../dashboard/dashboard_provider.dart';
import '../onboarding/onboarding_repository.dart';
import '../transactions/transactions_repository.dart';
import '../transactions/widgets/ai_voice_orb_sheet.dart';
import 'receipt_models.dart';
import 'receipt_repository.dart';

enum _VaultFilter { all, warranty, expiring }

/// Opens a full-screen pinch-to-zoom viewer for a saved [EntryReceipt].
Future<void> showReceiptImageViewer(
  BuildContext context,
  WidgetRef ref,
  EntryReceipt receipt, {
  required AppLocale locale,
  required String symbol,
}) async {
  final bool bn = locale == AppLocale.bn;
  final String? signedUrl = receipt.localBytes == null
      ? await ref.read(receiptRepositoryProvider).getSignedUrl(receipt.storagePath)
      : null;
  if (!context.mounted) return;

  await showDialog<void>(
    context: context,
    barrierColor: Colors.black87,
    builder: (BuildContext dialogContext) {
      final WarrantyStatus? ws = receipt.warrantyStatus(DateTime.now());
      return Dialog.fullscreen(
        backgroundColor: Colors.black,
        child: Scaffold(
          backgroundColor: Colors.black,
          appBar: AppBar(
            backgroundColor: Colors.black,
            foregroundColor: Colors.white,
            title: Text(
              receipt.merchantName?.trim().isNotEmpty == true
                  ? receipt.merchantName!
                  : (bn ? 'রিসিট ছবি' : 'Receipt Photo'),
              style: const TextStyle(fontSize: AppText.title, fontWeight: FontWeight.w700),
            ),
            actions: <Widget>[
              IconButton(
                tooltip: bn ? 'ডিলিট' : 'Delete',
                icon: const Icon(Icons.delete_outline_rounded, color: Colors.redAccent),
                onPressed: () async {
                  await ref.read(receiptRepositoryProvider).deleteReceipt(receipt);
                  ref.invalidate(familyReceiptsProvider);
                  if (dialogContext.mounted) {
                    Navigator.of(dialogContext).pop();
                  }
                },
              ),
            ],
          ),
          body: Column(
            children: <Widget>[
              Expanded(
                child: InteractiveViewer(
                  minScale: 0.8,
                  maxScale: 4.0,
                  child: Center(
                    child: receipt.localBytes != null
                        ? Image.memory(receipt.localBytes!, fit: BoxFit.contain)
                        : (signedUrl != null
                            ? Image.network(
                                signedUrl,
                                fit: BoxFit.contain,
                                loadingBuilder: (
                                  BuildContext _,
                                  Widget child,
                                  ImageChunkEvent? progress,
                                ) {
                                  if (progress == null) return child;
                                  return const CircularProgressIndicator(
                                    color: Colors.white,
                                  );
                                },
                              )
                            : Text(
                                bn ? 'ছবি লোড করা যায়নি' : 'Could not load image',
                                style: const TextStyle(color: Colors.white70),
                              )),
                  ),
                ),
              ),
              Container(
                width: double.infinity,
                color: const Color(0xFF111827),
                padding: EdgeInsets.fromLTRB(
                  16,
                  12,
                  16,
                  16 + MediaQuery.of(dialogContext).viewPadding.bottom,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: <Widget>[
                        Text(
                          PaisaFormatter.format(
                            receipt.amountPaisa,
                            symbol: symbol,
                            locale: locale,
                          ),
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: AppText.title,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        Text(
                          PaisaFormatter.toLocalizedDigits(
                            '${receipt.entryDate.day}/${receipt.entryDate.month}/${receipt.entryDate.year}',
                            locale,
                          ),
                          style: const TextStyle(
                            color: Colors.white70,
                            fontSize: AppText.label,
                          ),
                        ),
                      ],
                    ),
                    if (ws != null) ...<Widget>[
                      const SizedBox(height: 6),
                      Text(
                        ws.isExpired
                            ? (bn ? '🛡️ ওয়ারেন্টি মেয়াদ শেষ' : '🛡️ Warranty expired')
                            : (bn
                                  ? '🛡️ ওয়ারেন্টি শেষ: ${PaisaFormatter.toLocalizedDigits('${ws.expiresOn.day}/${ws.expiresOn.month}/${ws.expiresOn.year}', locale)} (${PaisaFormatter.toLocalizedDigits(ws.daysRemaining.toString(), locale)} দিন বাকি)'
                                  : '🛡️ Warranty expires: ${ws.expiresOn.day}/${ws.expiresOn.month}/${ws.expiresOn.year} (${ws.daysRemaining}d left)'),
                        style: TextStyle(
                          color: ws.isExpired
                              ? Colors.redAccent
                              : (ws.isExpiringSoon
                                    ? Colors.amberAccent
                                    : const Color(0xFF6EE7B7)),
                          fontSize: AppText.label,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}

class ReceiptVaultScreen extends ConsumerStatefulWidget {
  const ReceiptVaultScreen({super.key});

  @override
  ConsumerState<ReceiptVaultScreen> createState() => _ReceiptVaultScreenState();
}

class _ReceiptVaultScreenState extends ConsumerState<ReceiptVaultScreen> {
  _VaultFilter _filter = _VaultFilter.all;

  @override
  Widget build(BuildContext context) {
    final AppLocale locale = ref.watch(appLocaleProvider);
    final bool bn = locale == AppLocale.bn;
    final bool hideAmount = ref.watch(privacyHideBalancesProvider);
    final ActiveFamilyContext? membership =
        ref.watch(currentMembershipProvider).value;
    final FamilyLedgerMetadata? meta =
        ref.watch(familyLedgerMetadataProvider).value;
    final String symbol = membership?.family.currencySymbol ?? r'$';
    final AsyncValue<List<EntryReceipt>> receiptsAsync =
        ref.watch(familyReceiptsProvider);

    return Scaffold(
      backgroundColor: AppColors.canvasTop,
      appBar: AppBar(
        backgroundColor: AppColors.headerFill,
        systemOverlayStyle: SystemUiOverlayStyle.light,
        foregroundColor: Colors.white,
        elevation: 0,
        title: Text(
          bn ? 'রিসিট ও ওয়ারেন্টি ভল্ট' : 'Receipt & Warranty Vault',
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
      ),
      floatingActionButton: FloatingActionButton.extended(
        key: const Key('scan_new_receipt_fab'),
        backgroundColor: AppColors.brandFill,
        foregroundColor: Colors.white,
        icon: const Icon(Icons.document_scanner_rounded),
        label: Text(
          bn ? 'রিসিট স্ক্যান' : 'Scan Receipt',
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
        onPressed: membership == null || meta == null
            ? null
            : () async {
                final AiVoiceSheetOutcome? out = await showAiVoiceOrbSheet(
                  context,
                  metadata: meta,
                  membership: membership,
                  initialMode: AiInputMode.receipt,
                );
                if (out != null && out.savedCount > 0) {
                  ref.invalidate(familyReceiptsProvider);
                }
              },
      ),
      body: Column(
        children: <Widget>[
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
            child: Row(
              children: <Widget>[
                _FilterChip(
                  label: bn ? 'সব রিসিট' : 'All',
                  selected: _filter == _VaultFilter.all,
                  onTap: () => setState(() => _filter = _VaultFilter.all),
                ),
                const SizedBox(width: 8),
                _FilterChip(
                  label: bn ? '🛡️ ওয়ারেন্টি' : '🛡️ Warranty',
                  selected: _filter == _VaultFilter.warranty,
                  onTap: () => setState(() => _filter = _VaultFilter.warranty),
                ),
                const SizedBox(width: 8),
                _FilterChip(
                  label: bn ? '⚠️ মেয়াদ আসন্ন' : '⚠️ Expiring',
                  selected: _filter == _VaultFilter.expiring,
                  onTap: () => setState(() => _filter = _VaultFilter.expiring),
                ),
              ],
            ),
          ),
          Expanded(
            child: RefreshIndicator(
              color: AppColors.indigoStart,
              onRefresh: () async {
                final List<EntryReceipt> _ =
                    await ref.refresh(familyReceiptsProvider.future);
              },
              child: receiptsAsync.when(
                loading: () => Center(
                  child: CircularProgressIndicator(color: AppColors.indigoStart),
                ),
                error: (Object e, StackTrace _) => ListView(
                  padding: const EdgeInsets.all(24),
                  children: <Widget>[
                    Text(
                      bn
                          ? 'রিসিট লোড করা যায়নি। নিচে টেনে আবার চেষ্টা করুন।'
                          : 'Could not load receipts. Pull to retry.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: AppColors.expenseRed),
                    ),
                  ],
                ),
                data: (List<EntryReceipt> all) {
                  final DateTime today = DateTime.now();
                  final List<EntryReceipt> filtered = all.where((EntryReceipt r) {
                    if (_filter == _VaultFilter.all) return true;
                    final WarrantyStatus? ws = r.warrantyStatus(today);
                    if (_filter == _VaultFilter.warranty) return ws != null;
                    return ws != null && (ws.isExpiringSoon || ws.isExpired);
                  }).toList();

                  if (filtered.isEmpty) {
                    return ListView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: const EdgeInsets.fromLTRB(24, 60, 24, 120),
                      children: <Widget>[
                        Center(
                          child: Container(
                            width: 72,
                            height: 72,
                            decoration: BoxDecoration(
                              color: AppColors.indigoStart.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(22),
                            ),
                            child: Icon(
                              Icons.receipt_long_rounded,
                              size: 36,
                              color: AppColors.indigoStart,
                            ),
                          ),
                        ),
                        const SizedBox(height: 16),
                        Text(
                          bn ? 'কোনো রিসিট সংরক্ষিত নেই' : 'No saved receipts yet',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: AppText.title,
                            fontWeight: FontWeight.w800,
                            color: AppColors.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          bn
                              ? 'ক্যাশমেমো, ডাক্তারের বিল বা ইলেকট্রনিক্সের ওয়ারেন্টি স্লিপ স্ক্যান করে রাখুন — Gemini AI অটো এন্ট্রি দেবে এবং মেয়াদ শেষের আগে রিমাইন্ডার পাবেন।'
                              : 'Scan cash memos, medical bills, or appliance warranties — Gemini AI auto-fills the entry and reminds you before warranty expires.',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: AppText.label,
                            color: AppColors.textSecondary,
                            height: 1.45,
                          ),
                        ),
                      ],
                    );
                  }

                  return ListView.separated(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 100),
                    itemCount: filtered.length,
                    separatorBuilder: (BuildContext _, int _) =>
                        const SizedBox(height: 10),
                    itemBuilder: (BuildContext context, int index) {
                      final EntryReceipt r = filtered[index];
                      final WarrantyStatus? ws = r.warrantyStatus(today);
                      final String dateStr = PaisaFormatter.toLocalizedDigits(
                        '${r.entryDate.day}/${r.entryDate.month}/${r.entryDate.year}',
                        locale,
                      );

                      return Container(
                        decoration: BoxDecoration(
                          color: AppColors.cardWhite,
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(
                            color: (ws?.isExpiringSoon == true)
                                ? AppColors.warningLine
                                : AppColors.borderSubtle,
                          ),
                        ),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(18),
                          onTap: () => showReceiptImageViewer(
                            context,
                            ref,
                            r,
                            locale: locale,
                            symbol: symbol,
                          ),
                          child: Padding(
                            padding: const EdgeInsets.all(14),
                            child: Row(
                              children: <Widget>[
                                Container(
                                  width: 44,
                                  height: 52,
                                  decoration: BoxDecoration(
                                    color: AppColors.warningSoft,
                                    borderRadius: BorderRadius.circular(10),
                                    border: Border.all(
                                      color: AppColors.borderSubtle,
                                    ),
                                  ),
                                  child: Icon(
                                    r.hasWarranty
                                        ? Icons.verified_user_rounded
                                        : Icons.receipt_long_rounded,
                                    color: r.hasWarranty
                                        ? AppColors.warningText
                                        : AppColors.indigoStart,
                                    size: 22,
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: <Widget>[
                                      Text(
                                        r.merchantName?.trim().isNotEmpty == true
                                            ? r.merchantName!
                                            : (r.note?.trim().isNotEmpty == true
                                                  ? r.note!
                                                  : (bn ? 'রিসিট' : 'Receipt')),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: AppText.body,
                                          fontWeight: FontWeight.w700,
                                          color: AppColors.textPrimary,
                                        ),
                                      ),
                                      const SizedBox(height: 3),
                                      Text(
                                        dateStr,
                                        style: TextStyle(
                                          fontSize: AppText.small,
                                          color: AppColors.textSecondary,
                                        ),
                                      ),
                                      if (ws != null) ...<Widget>[
                                        const SizedBox(height: 5),
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 8,
                                            vertical: 3,
                                          ),
                                          decoration: BoxDecoration(
                                            color: ws.isExpired
                                                ? AppColors.expenseSoft
                                                : (ws.isExpiringSoon
                                                      ? AppColors.warningSoft
                                                      : AppColors.tealSoft),
                                            borderRadius:
                                                BorderRadius.circular(7),
                                          ),
                                          child: Text(
                                            ws.isExpired
                                                ? (bn
                                                      ? '🛡️ ওয়ারেন্টি শেষ'
                                                      : '🛡️ Expired')
                                                : (bn
                                                      ? '🛡️ ${PaisaFormatter.toLocalizedDigits(ws.daysRemaining.toString(), locale)} দিন বাকি'
                                                      : '🛡️ ${ws.daysRemaining} days left'),
                                            style: TextStyle(
                                              fontSize: AppText.caption,
                                              fontWeight: FontWeight.w700,
                                              color: ws.isExpired
                                                  ? AppColors.expenseRed
                                                  : (ws.isExpiringSoon
                                                        ? AppColors.warningText
                                                        : AppColors.indigoStart),
                                            ),
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Column(
                                  crossAxisAlignment: CrossAxisAlignment.end,
                                  children: <Widget>[
                                    Text(
                                      PaisaFormatter.format(
                                        r.amountPaisa,
                                        symbol: symbol,
                                        locale: locale,
                                        hideAmount: hideAmount,
                                      ),
                                      style: TextStyle(
                                        fontSize: AppText.body,
                                        fontWeight: FontWeight.w800,
                                        color: AppColors.textPrimary,
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    Icon(
                                      Icons.zoom_in_rounded,
                                      size: 18,
                                      color: AppColors.textSecondary,
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _FilterChip extends StatelessWidget {
  const _FilterChip({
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
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: selected ? AppColors.brandFill : AppColors.cardWhite,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected ? AppColors.indigoStart : AppColors.borderSubtle,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: AppText.small,
            fontWeight: FontWeight.w700,
            color: selected ? Colors.white : AppColors.textPrimary,
          ),
        ),
      ),
    );
  }
}
