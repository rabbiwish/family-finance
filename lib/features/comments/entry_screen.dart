import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/models/accounting_models.dart';
import '../../core/supabase/supabase_client_provider.dart';
import '../../core/theme/app_theme.dart';
import '../investments/investment_sheets.dart' show tr;
import '../onboarding/onboarding_repository.dart';
import '../transactions/transaction_detail_sheet.dart';
import '../transactions/transactions_repository.dart';
import 'entry_comments_repository.dart';

/// The entry behind `/entry/:id`, following later edits; `null` if removed.
final entryByIdProvider = FutureProvider.autoDispose
    .family<JournalEntrySummary?, String>((Ref ref, String id) async {
      final ActiveFamilyContext? membership = await ref.watch(
        currentMembershipProvider.future,
      );
      if (membership == null) {
        return null;
      }
      final ({String id, DateTime entryDate})? now = await ref
          .watch(entryCommentsRepositoryProvider)
          .locate(id);
      if (now == null) {
        return null;
      }
      final List<JournalEntrySummary> month = await ref
          .watch(transactionsRepositoryProvider)
          .listTransactions(
            membership.family.id,
            TransactionFilter(
              yearMonth:
                  '${now.entryDate.year}-${now.entryDate.month.toString().padLeft(2, '0')}',
            ),
          );
      return month
          .where((JournalEntrySummary e) => e.id == now.id)
          .firstOrNull;
    }, retry: (int _, Object _) => null);

/// One transaction with its comments, opened from a notification.
class EntryScreen extends ConsumerWidget {
  const EntryScreen({super.key, required this.entryId});

  final String entryId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AppStrings s = AppStrings.of(ref.watch(appLocaleProvider));
    final AsyncValue<JournalEntrySummary?> async = ref.watch(
      entryByIdProvider(entryId),
    );
    final JournalEntrySummary? entry = async.value;
    return Scaffold(
      appBar: AppBar(
        title: Text(tr(s, 'লেনদেন', 'Transaction')),
        leading: context.canPop()
            ? null
            : IconButton(
                onPressed: () => context.go('/home'),
                tooltip: tr(s, 'হোম', 'Home'),
                icon: const Icon(Icons.home_outlined),
              ),
      ),
      body: async.isLoading
          ? const Center(child: CircularProgressIndicator())
          : entry != null
          ? Align(
              alignment: Alignment.topCenter,
              child: TransactionDetailSheet(entry: entry),
            )
          : Center(
              child: Padding(
                padding: const EdgeInsets.all(28),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Text(
                      async.hasError
                          ? tr(
                              s,
                              'লেনদেনটি আনা যায়নি। ইন্টারনেট দেখে আবার চেষ্টা করুন।',
                              'Could not load the transaction. Check the internet and try again.',
                            )
                          : tr(
                              s,
                              'এই লেনদেনটি মুছে ফেলা হয়েছে।',
                              'This transaction was removed.',
                            ),
                      key: const Key('entry_screen_message'),
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: AppText.body,
                        color: AppColors.textSecondary,
                      ),
                    ),
                    if (async.hasError) ...<Widget>[
                      const SizedBox(height: 14),
                      OutlinedButton(
                        onPressed: () =>
                            ref.invalidate(entryByIdProvider(entryId)),
                        child: Text(tr(s, 'আবার চেষ্টা', 'Try again')),
                      ),
                    ],
                  ],
                ),
              ),
            ),
    );
  }
}
