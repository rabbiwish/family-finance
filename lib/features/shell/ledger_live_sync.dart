import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/supabase/supabase_client_provider.dart';
import '../auto_inbox/bank_notification_service.dart';
import '../credit_cards/credit_card_emi_repository.dart';
import '../credit_cards/credit_card_repository.dart';
import '../dashboard/dashboard_provider.dart';
import '../onboarding/onboarding_repository.dart';
import '../planning/planning_repository.dart';
import '../receipts/receipt_repository.dart';
import '../recurring/recurring_bill_repository.dart';
import '../reports/reports_repository.dart';
import '../transactions/transactions_repository.dart';
import 'web_visibility_listener.dart';

/// Invalidates every ledger-derived provider so Dashboard, Transactions,
/// Accounts, Planning, Credit Cards, and Reports stay synchronized across
/// pull-to-refresh, tab changes, app resume, month rollovers, and Realtime.
void invalidateAllLedgerViews(WidgetRef ref) {
  ref.invalidate(dashboardSummaryProvider);
  ref.invalidate(familyLedgerMetadataProvider);
  ref.invalidate(transactionsListProvider);
  ref.invalidate(monthlyReportProvider);
  ref.invalidate(periodReportProvider);
  ref.invalidate(monthlyBudgetsProvider);
  ref.invalidate(creditCardsProvider);
  ref.invalidate(creditCardEmisProvider);
  ref.invalidate(recurringBillsProvider);
  ref.invalidate(familyReceiptsProvider);
  ref.invalidate(pendingBankNotificationsProvider);
  ref.invalidate(bankListenerEnabledProvider);
}

/// Observes Supabase Realtime (`journal_entries` & `accounts`) and app
/// lifecycle foreground resume inside [MainShellScaffold] so transactions made
/// on another family member's device update all local screens automatically.
class LedgerLiveSyncHost extends ConsumerStatefulWidget {
  const LedgerLiveSyncHost({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<LedgerLiveSyncHost> createState() => _LedgerLiveSyncHostState();
}

class _LedgerLiveSyncHostState extends ConsumerState<LedgerLiveSyncHost>
    with WidgetsBindingObserver {
  SupabaseClient? _boundClient;
  String? _boundFamilyId;
  RealtimeChannel? _channel;
  Timer? _debounceTimer;
  DateTime _lastResumeRefresh = DateTime.fromMillisecondsSinceEpoch(0);
  void Function()? _disposeWebResume;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _disposeWebResume = registerWebResumeListener(_handleForegroundResume);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _disposeWebResume?.call();
    _disposeWebResume = null;
    _teardownChannel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed || !mounted) {
      return;
    }
    _handleForegroundResume();
  }

  void _handleForegroundResume() {
    if (!mounted) {
      return;
    }
    // Always check for a calendar month rollover (e.g. Dec 2026 -> Jan 2027)
    // on foreground resume, even in offline/demo mode.
    final bool rolledOver = ref
        .read(selectedYearMonthProvider.notifier)
        .syncIfCalendarMonthRolledOver();

    if (ref.read(supabaseClientProvider) == null) {
      return;
    }
    final DateTime now = DateTime.now();
    if (!rolledOver &&
        now.difference(_lastResumeRefresh) < const Duration(seconds: 3)) {
      return;
    }
    _lastResumeRefresh = now;
    invalidateAllLedgerViews(ref);
  }

  void _syncSubscription(SupabaseClient? client, String? familyId) {
    if (_boundClient == client && _boundFamilyId == familyId) {
      return;
    }
    _teardownChannel();
    _boundClient = client;
    _boundFamilyId = familyId;

    if (client == null || familyId == null || familyId.isEmpty) {
      return;
    }

    final RealtimeChannel channel = client.channel('family_ledger_sync_$familyId');
    channel
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'journal_entries',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'family_id',
            value: familyId,
          ),
          callback: (PostgresChangePayload _) => _scheduleInvalidation(),
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'accounts',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'family_id',
            value: familyId,
          ),
          callback: (PostgresChangePayload _) => _scheduleInvalidation(),
        )
        .subscribe();

    _channel = channel;
  }

  void _scheduleInvalidation() {
    _debounceTimer?.cancel();
    _debounceTimer = Timer(const Duration(milliseconds: 350), () {
      if (mounted) {
        invalidateAllLedgerViews(ref);
      }
    });
  }

  void _teardownChannel() {
    _debounceTimer?.cancel();
    _debounceTimer = null;
    final SupabaseClient? client = _boundClient;
    final RealtimeChannel? channel = _channel;
    _channel = null;
    if (client != null && channel != null) {
      unawaited(client.removeChannel(channel));
    }
  }

  @override
  Widget build(BuildContext context) {
    final SupabaseClient? client = ref.watch(supabaseClientProvider);
    final String? familyId = ref.watch(currentMembershipProvider).value?.family.id;
    _syncSubscription(client, familyId);
    return widget.child;
  }
}
