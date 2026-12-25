import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/models/accounting_models.dart';
import '../../core/money/paisa_formatter.dart';
import '../../core/supabase/supabase_client_provider.dart';
import '../../core/theme/app_theme.dart';
import '../onboarding/onboarding_repository.dart';
import '../transactions/transaction_detail_sheet.dart';
import '../transactions/transactions_repository.dart';
import 'sms_automation_models.dart';

/// "একই কেনাকাটা হতে পারে": another message or saved entry has this amount.
/// Only a warning; tapping opens the saved entry.
class DuplicateMessageNotice extends ConsumerWidget {
  const DuplicateMessageNotice({super.key, required this.duplicate});

  final MessageDuplicate duplicate;

  Future<void> _open(BuildContext context, WidgetRef ref) async {
    final bool bn = ref.read(appLocaleProvider) == AppLocale.bn;
    final ActiveFamilyContext? membership = ref
        .read(currentMembershipProvider)
        .value;
    if (membership == null) return;
    JournalEntrySummary? entry;
    try {
      final List<JournalEntrySummary> month = await ref
          .read(transactionsRepositoryProvider)
          .listTransactions(
            membership.family.id,
            TransactionFilter(
              yearMonth:
                  '${duplicate.entryDate.year}-'
                  '${duplicate.entryDate.month.toString().padLeft(2, '0')}',
            ),
          );
      entry = month
          .where((JournalEntrySummary e) => e.id == duplicate.id)
          .firstOrNull;
    } catch (_) {
      // Reported below.
    }
    if (!context.mounted) return;
    if (entry == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            bn ? 'এন্ট্রিটি খোলা গেল না' : 'Could not open the entry',
          ),
        ),
      );
      return;
    }
    await showTransactionDetailSheet(context, entry: entry);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AppLocale locale = ref.watch(appLocaleProvider);
    final AppStrings s = AppStrings.of(locale);
    final bool bn = s.isBengali;
    final String day = PaisaFormatter.toLocalizedDigits(
      '${duplicate.entryDate.day}',
      locale,
    );
    final String detail = <String>[
      if (duplicate.isEntry)
        bn ? 'সেভ করা এন্ট্রি' : 'Saved entry'
      else
        bn ? 'আরেকটি মেসেজ' : 'Another message',
      if (duplicate.description.isNotEmpty) duplicate.description,
      '$day ${s.monthName(duplicate.entryDate.month)}',
    ].join(' · ');
    final Color ink = AppColors.warningText;

    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Material(
        color: AppColors.warningSoft,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          key: Key('duplicate_notice_${duplicate.id}'),
          borderRadius: BorderRadius.circular(10),
          onTap: duplicate.isEntry ? () => _open(context, ref) : null,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            child: Row(
              children: <Widget>[
                Icon(Icons.content_copy_rounded, size: 16, color: ink),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        bn
                            ? 'একই কেনাকাটা হতে পারে'
                            : 'May be the same purchase',
                        style: TextStyle(
                          fontSize: AppText.small,
                          fontWeight: FontWeight.w800,
                          color: ink,
                        ),
                      ),
                      Text(
                        detail,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: AppText.small, color: ink),
                      ),
                    ],
                  ),
                ),
                if (duplicate.isEntry)
                  Icon(Icons.chevron_right_rounded, size: 18, color: ink),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// "ধারে দিয়েছি": this purchase was for someone who will pay it back.
class LendMessageButton extends StatelessWidget {
  const LendMessageButton({
    super.key,
    required this.bengali,
    required this.onPressed,
  });

  final bool bengali;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: SizedBox(
        width: double.infinity,
        child: OutlinedButton.icon(
          onPressed: onPressed,
          style: OutlinedButton.styleFrom(
            foregroundColor: AppColors.indigoStart,
            minimumSize: const Size(0, 44),
            side: BorderSide(color: AppColors.borderSubtle),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
            ),
          ),
          icon: const Icon(Icons.handshake_outlined, size: 17),
          label: Text(
            bengali ? 'ধারে দিয়েছি' : 'Lent to someone',
            style: const TextStyle(fontSize: AppText.label, fontWeight: FontWeight.w700),
          ),
        ),
      ),
    );
  }
}
