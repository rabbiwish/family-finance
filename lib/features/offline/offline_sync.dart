import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/cache/stored_copies.dart';
import '../../core/l10n/app_strings.dart';
import '../../core/money/paisa_formatter.dart';
import '../../core/supabase/supabase_client_provider.dart';
import '../../core/theme/app_theme.dart';
import '../auth/auth_repository.dart';
import '../onboarding/onboarding_repository.dart';
import 'offline_queue.dart';

/// Tries to post queued entries when the app starts, comes back to the
/// foreground, and every 15 seconds while anything is waiting. While stored
/// copies are on screen it also checks for a connection and then reloads them.
class OfflineSyncGate extends ConsumerStatefulWidget {
  const OfflineSyncGate({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<OfflineSyncGate> createState() => _OfflineSyncGateState();
}

class _OfflineSyncGateState extends ConsumerState<OfflineSyncGate>
    with WidgetsBindingObserver {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _timer = Timer.periodic(const Duration(seconds: 15), (_) => _sync());
    WidgetsBinding.instance.addPostFrameCallback((_) => _sync());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _sync();
    }
  }

  bool _checking = false;

  void _sync() => unawaited(_syncOnce());

  Future<void> _syncOnce() async {
    if (!mounted || _checking) {
      return;
    }
    final AuthUserSnapshot? user = ref.read(authStateProvider).value;
    if (user == null) {
      return;
    }
    final StoredCopies copies = ref.read(storedCopiesProvider);
    final bool stale = copies.shown.value.isNotEmpty;
    if (!stale && ref.read(offlineQueueProvider).isEmpty) {
      return;
    }
    _checking = true;
    try {
      if (stale) {
        await ref
            .read(onboardingRepositoryProvider)
            .fetchActiveFamilyContext(user.id)
            .timeout(const Duration(seconds: 12));
        if (!mounted) {
          return;
        }
      }
      // Entries first, so the reloaded figures already include them.
      await ref.read(offlineQueueProvider.notifier).syncNow();
      if (stale && mounted) {
        copies.markAllLive();
        // Every list depends on the family, so this reloads what is open.
        ref.invalidate(currentMembershipProvider);
      }
    } catch (_) {
      // Still no connection; the timer tries again.
    } finally {
      _checking = false;
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// "সিঙ্ক বাকি" banner shown on Home and Transactions while entries wait.
class OfflineQueueBanner extends ConsumerStatefulWidget {
  const OfflineQueueBanner({super.key});

  @override
  ConsumerState<OfflineQueueBanner> createState() => _OfflineQueueBannerState();
}

class _OfflineQueueBannerState extends ConsumerState<OfflineQueueBanner> {
  bool _busy = false;

  Future<void> _syncNow(AppStrings s) async {
    setState(() => _busy = true);
    final int n =
        await ref.read(offlineQueueProvider.notifier).syncNow(retryFailed: true);
    if (!mounted) {
      return;
    }
    setState(() => _busy = false);
    final int left = ref.read(offlineQueueProvider).length;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          s.isBengali
              ? (left == 0
                  ? 'সব এন্ট্রি সিঙ্ক হয়েছে'
                  : '$n টি সিঙ্ক হয়েছে, $left টি বাকি')
              : (left == 0 ? 'All entries synced' : '$n synced, $left waiting'),
        ),
      ),
    );
  }

  void _openList(AppStrings s) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (BuildContext ctx) => Consumer(
        builder: (BuildContext ctx, WidgetRef ref, _) {
          final List<QueuedEntry> items = ref.watch(offlineQueueProvider);
          final String symbol =
              ref.watch(currentMembershipProvider).value?.family.currencySymbol ?? '৳';
          return SafeArea(
            child: ListView(
              key: const Key('offline_queue_sheet'),
              shrinkWrap: true,
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              children: <Widget>[
                Text(
                  s.isBengali ? 'সিঙ্ক বাকি এন্ট্রি' : 'Entries waiting to sync',
                  style: Theme.of(ctx).textTheme.titleMedium,
                ),
                if (items.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(s.isBengali ? 'কিছু বাকি নেই' : 'Nothing waiting'),
                  ),
                for (final QueuedEntry e in items)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      '${e.title} · ${PaisaFormatter.format(e.request.amountPaisa, symbol: symbol, locale: s.locale)}',
                    ),
                    subtitle: Text(
                      e.error == null
                          ? (s.isBengali ? 'নেট এলে যাবে' : 'Will sync when online')
                          : '${s.isBengali ? 'আটকে গেছে' : 'Refused'}: ${e.error}',
                      style: TextStyle(
                        color: e.error == null ? AppColors.textSecondary : AppColors.expenseRed,
                      ),
                    ),
                    trailing: IconButton(
                      key: Key('offline_queue_delete_${e.id}'),
                      tooltip: s.isBengali ? 'মুছুন' : 'Delete',
                      icon: const Icon(Icons.delete_outline_rounded),
                      onPressed: () =>
                          ref.read(offlineQueueProvider.notifier).remove(e.id),
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final List<QueuedEntry> items = ref.watch(offlineQueueProvider);
    if (items.isEmpty) {
      return const SizedBox.shrink();
    }
    final AppStrings s = AppStrings.of(ref.watch(appLocaleProvider));
    final bool bn = s.isBengali;
    final int failed = items.where((QueuedEntry e) => e.error != null).length;
    final String n = PaisaFormatter.toLocalizedDigits('${items.length}', s.locale);
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Material(
        color: AppColors.warningSoft,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          key: const Key('offline_queue_banner'),
          borderRadius: BorderRadius.circular(16),
          onTap: () => _openList(s),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
            child: Row(
              children: <Widget>[
                Icon(Icons.cloud_upload_outlined, color: AppColors.warningText),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    bn
                        ? 'সিঙ্ক বাকি: $nটি এন্ট্রি${failed > 0 ? ' (${PaisaFormatter.toLocalizedDigits('$failed', s.locale)}টি আটকে আছে)' : ''}'
                        : '$n entries waiting to sync${failed > 0 ? ' ($failed refused)' : ''}',
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      color: AppColors.warningText,
                    ),
                  ),
                ),
                TextButton(
                  key: const Key('offline_queue_sync_now'),
                  onPressed: _busy ? null : () => _syncNow(s),
                  child: Text(bn ? 'এখনই সিঙ্ক' : 'Sync now'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
