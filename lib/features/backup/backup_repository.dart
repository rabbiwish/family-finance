import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/supabase/supabase_client_provider.dart';
import '../assets/assets_repository.dart';
import '../assets/head_account_sheets.dart';
import '../comments/entry_comments_repository.dart';
import '../credit_cards/credit_card_emi_repository.dart';
import '../credit_cards/credit_card_repository.dart';
import '../dues/dues_repository.dart';
import '../goals/dream_goal_repository.dart';
import '../investments/investment_repository.dart';
import '../loans/loan_repository.dart';
import '../onboarding/onboarding_repository.dart';
import '../outlook/outlook_repository.dart';
import '../planning/planning_repository.dart';
import '../receipts/receipt_repository.dart';
import '../recurring/recurring_bill_repository.dart';
import '../settings/member_limits_screen.dart';
import '../sms_automation/sms_automation_repository.dart';
import '../wealth/wealth_repository.dart';

int _int(Object? v) =>
    v is num ? v.toInt() : int.tryParse(v?.toString() ?? '') ?? 0;

DateTime _time(Object? v) => DateTime.parse(v.toString()).toLocal();

List<Map<String, dynamic>> _maps(Object? v) => (v as List<dynamic>? ?? const <dynamic>[])
    .map((dynamic e) => Map<String, dynamic>.from(e as Map))
    .toList();

enum BackupKind {
  nightly('NIGHTLY'),
  beforeRestore('BEFORE_RESTORE'),
  beforeReset('BEFORE_RESET');

  const BackupKind(this.code);
  final String code;

  static BackupKind fromCode(String? c) => BackupKind.values.firstWhere(
    (BackupKind k) => k.code == c,
    orElse: () => BackupKind.nightly,
  );
}

/// A copy kept on the server.
@immutable
class BackupCopy {
  const BackupCopy({
    required this.id,
    required this.kind,
    required this.createdAt,
    required this.entries,
    required this.accounts,
  });

  factory BackupCopy.fromJson(Map<String, dynamic> j) {
    final Map<dynamic, dynamic> counts =
        j['counts'] as Map<dynamic, dynamic>? ?? const <dynamic, dynamic>{};
    return BackupCopy(
      id: j['id'] as String,
      kind: BackupKind.fromCode(j['kind'] as String?),
      createdAt: _time(j['created_at']),
      entries: _int(counts['entries']),
      accounts: _int(counts['accounts']),
    );
  }

  final String id;
  final BackupKind kind;
  final DateTime createdAt;
  final int entries;
  final int accounts;
}

/// What to restore: a copy on the server, or a file the head picked.
@immutable
class BackupSource {
  const BackupSource.copy(String this.id) : file = null;
  const BackupSource.file(Map<String, dynamic> this.file) : id = null;

  final String? id;
  final Map<String, dynamic>? file;
}

@immutable
class RestoreEntry {
  const RestoreEntry({
    required this.date,
    required this.title,
    required this.amountPaisa,
    required this.txKind,
  });

  factory RestoreEntry.fromJson(Map<String, dynamic> j) => RestoreEntry(
    date: DateTime.parse(j['entry_date'] as String),
    title: (j['title'] as String?) ?? '',
    amountPaisa: _int(j['amount_paisa']),
    txKind: (j['tx_kind'] as String?) ?? '',
  );

  final DateTime date;
  final String title;
  final int amountPaisa;
  final String txKind;
}

/// What a restore would change; nothing has changed yet.
@immutable
class RestorePreview {
  const RestorePreview({
    required this.createdAt,
    this.entries = 0,
    this.same = false,
    this.comingBack = const <RestoreEntry>[],
    this.comingBackCount = 0,
    this.goingAway = const <RestoreEntry>[],
    this.goingAwayCount = 0,
    this.balances = const <({String name, int now, int then})>[],
    this.otherChanged = const <String>[],
  });

  factory RestorePreview.fromJson(Map<String, dynamic> j) {
    final Map<String, dynamic> back = Map<String, dynamic>.from(
      j['coming_back'] as Map,
    );
    final Map<String, dynamic> gone = Map<String, dynamic>.from(
      j['going_away'] as Map,
    );
    return RestorePreview(
      createdAt: _time(j['created_at']),
      entries: _int((j['counts'] as Map?)?['entries']),
      same: j['same'] == true,
      comingBack: _maps(back['items']).map(RestoreEntry.fromJson).toList(),
      comingBackCount: _int(back['count']),
      goingAway: _maps(gone['items']).map(RestoreEntry.fromJson).toList(),
      goingAwayCount: _int(gone['count']),
      balances: _maps(j['balances'])
          .map(
            (Map<String, dynamic> b) => (
              name: (b['name'] as String?) ?? '',
              now: _int(b['now_paisa']),
              then: _int(b['then_paisa']),
            ),
          )
          .toList(),
      otherChanged: (j['other_changed'] as List<dynamic>? ?? const <dynamic>[])
          .map((dynamic e) => e.toString())
          .toList(),
    );
  }

  final DateTime createdAt;
  final int entries;
  final bool same;

  /// The first hundred of each; the counts are complete.
  final List<RestoreEntry> comingBack;
  final int comingBackCount;
  final List<RestoreEntry> goingAway;
  final int goingAwayCount;
  final List<({String name, int now, int then})> balances;

  /// Tables besides the entries that differ, e.g. `recurring_bills`.
  final List<String> otherChanged;
}

/// Head of the family only; the server checks it.
abstract class BackupRepository {
  Future<List<BackupCopy>> list(String familyId);
  Future<Map<String, dynamic>> file(String familyId);
  Future<RestorePreview> preview(String familyId, BackupSource source);
  Future<void> restore(String familyId, BackupSource source);
}

class SupabaseBackupRepository implements BackupRepository {
  SupabaseBackupRepository(this._client);

  final SupabaseClient? _client;

  Future<dynamic> _rpc(String name, Map<String, dynamic> params) async {
    final SupabaseClient? c = _client;
    if (c == null) {
      throw StateError('SUPABASE_NOT_CONFIGURED');
    }
    return c.rpc(name, params: params);
  }

  Map<String, dynamic> _params(String familyId, BackupSource s) =>
      <String, dynamic>{
        'p_family_id': familyId,
        'p_backup_id': s.id,
        'p_file': s.file,
      };

  @override
  Future<List<BackupCopy>> list(String familyId) async => _maps(
    await _rpc('list_family_backups', <String, dynamic>{
      'p_family_id': familyId,
    }),
  ).map(BackupCopy.fromJson).toList();

  @override
  Future<Map<String, dynamic>> file(String familyId) async =>
      Map<String, dynamic>.from(
        await _rpc('get_family_backup_file', <String, dynamic>{
              'p_family_id': familyId,
            })
            as Map,
      );

  @override
  Future<RestorePreview> preview(String familyId, BackupSource source) async =>
      RestorePreview.fromJson(
        Map<String, dynamic>.from(
          await _rpc('preview_family_restore', _params(familyId, source)) as Map,
        ),
      );

  @override
  Future<void> restore(String familyId, BackupSource source) =>
      _rpc('restore_family_backup', _params(familyId, source));
}

/// For the offline demo build and widget tests: shows, but changes nothing.
class InMemoryBackupRepository implements BackupRepository {
  InMemoryBackupRepository({required this.copies, required this.sample});

  final List<BackupCopy> copies;
  final RestorePreview sample;
  final List<BackupSource> restored = <BackupSource>[];

  @override
  Future<List<BackupCopy>> list(String familyId) async => copies;

  @override
  Future<Map<String, dynamic>> file(String familyId) async => <String, dynamic>{
    'format': 'family-finance-backup',
    'version': 2,
  };

  @override
  Future<RestorePreview> preview(String familyId, BackupSource source) async =>
      sample;

  @override
  Future<void> restore(String familyId, BackupSource source) async {
    restored.add(source);
  }
}

InMemoryBackupRepository demoBackupRepository() {
  final DateTime now = DateTime.now();
  DateTime night(int daysAgo) =>
      DateTime(now.year, now.month, now.day - daysAgo, 3);
  return InMemoryBackupRepository(
    copies: <BackupCopy>[
      for (final (int day, int entries) in <(int, int)>[(0, 14), (1, 12), (2, 9)])
        BackupCopy(
          id: 'demo-$day',
          kind: BackupKind.nightly,
          createdAt: night(day),
          entries: entries,
          accounts: 8,
        ),
    ],
    sample: RestorePreview(
      createdAt: night(1),
      entries: 12,
      comingBackCount: 1,
      comingBack: <RestoreEntry>[
        RestoreEntry(
          date: night(2),
          title: 'ইন্টারনেট বিল',
          amountPaisa: 120000,
          txKind: 'EXPENSE',
        ),
      ],
      goingAwayCount: 2,
      goingAway: <RestoreEntry>[
        RestoreEntry(
          date: night(0),
          title: 'চিকিৎসা ও ওষুধ',
          amountPaisa: 520000,
          txKind: 'EXPENSE',
        ),
        RestoreEntry(
          date: night(0),
          title: 'যাতায়াত ও জ্বালানি',
          amountPaisa: 420000,
          txKind: 'EXPENSE',
        ),
      ],
      balances: const <({String name, int now, int then})>[
        (name: 'হাতের টাকা', now: 1080000, then: 1500000),
      ],
      otherChanged: const <String>['monthly_budgets'],
    ),
  );
}

final Provider<BackupRepository> backupRepositoryProvider =
    Provider<BackupRepository>(
      (Ref ref) => SupabaseBackupRepository(ref.watch(supabaseClientProvider)),
    );

final backupCopiesProvider = FutureProvider.autoDispose<List<BackupCopy>>((
  Ref ref,
) async {
  final ActiveFamilyContext? membership = await ref.watch(
    currentMembershipProvider.future,
  );
  if (membership == null || !membership.member.isHead) {
    return const <BackupCopy>[];
  }
  return ref.watch(backupRepositoryProvider).list(membership.family.id);
}, retry: (int _, Object _) => null);

/// Reloads everything a restore or "delete all data" can change.
void invalidateAllFamilyData(WidgetRef ref) {
  invalidateAfterAccountMutation(ref);
  ref.invalidate(lockedMonthsProvider);
  ref.invalidate(monthlyBudgetsProvider);
  ref.invalidate(projectsOverviewProvider);
  ref.invalidate(shoppingListsProvider);
  ref.invalidate(recurringBillsProvider);
  ref.invalidate(creditCardsProvider);
  ref.invalidate(creditCardEmisProvider);
  ref.invalidate(loansProvider);
  ref.invalidate(investmentsProvider);
  ref.invalidate(wealthPortfolioProvider);
  ref.invalidate(dreamGoalsProvider);
  ref.invalidate(duesProvider);
  ref.invalidate(dueHistoryProvider);
  ref.invalidate(familyReceiptsProvider);
  ref.invalidate(entryCommentCountsProvider);
  ref.invalidate(pendingCloudSmsProvider);
  ref.invalidate(memberSpendingProvider);
  ref.invalidate(outlookProvider);
}
