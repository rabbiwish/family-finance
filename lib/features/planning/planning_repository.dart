import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/cache/stored_copies.dart';
import '../../core/l10n/app_strings.dart';
import '../../core/models/accounting_models.dart';
import '../../core/supabase/supabase_client_provider.dart';
import '../dashboard/dashboard_provider.dart';
import '../onboarding/onboarding_repository.dart';
import '../reports/reports_repository.dart';
import '../transactions/transactions_repository.dart';
import 'planning_models.dart';

/// Contract for Monthly Budgets, Projects/Tasks, and Shopping Lists RPCs.
abstract class PlanningRepository {
  Future<MonthlyBudgetsOverview> fetchMonthlyBudgets(
    String familyId,
    String yearMonth,
  );

  Future<String?> upsertMonthlyBudget({
    required String familyId,
    required String yearMonth,
    required String accountId,
    required int budgetPaisa,
  });

  Future<int> copyPreviousMonthBudgets({
    required String familyId,
    required String targetYearMonth,
  });

  Future<List<FamilyProject>> fetchProjectsOverview(String familyId);

  Future<String> createProject({
    required String familyId,
    required String name,
    String description = '',
    int budgetPaisa = 0,
    DateTime? targetDate,
  });

  Future<void> updateProject({
    required String projectId,
    required String name,
    String description = '',
    int budgetPaisa = 0,
    DateTime? targetDate,
    required String status,
  });

  Future<String> createProjectTask({
    required String projectId,
    required String name,
    int budgetPaisa = 0,
  });

  Future<void> updateProjectTask({
    required String taskId,
    required String name,
    int budgetPaisa = 0,
    required bool isCompleted,
  });

  Future<void> tagEntryProject({
    required String entryId,
    String? projectId,
    String? projectTaskId,
  });

  Future<List<FamilyShoppingList>> fetchShoppingLists(String familyId);

  Future<String> createShoppingList({
    required String familyId,
    required String title,
    required DateTime shoppingDate,
    String? projectId,
    String? projectTaskId,
  });

  Future<String> upsertShoppingItem({
    required String shoppingListId,
    String? itemId,
    required String itemName,
    String quantityLabel = '',
    required String expenseAccountId,
    int estimatedPaisa = 0,
    int actualPaisa = 0,
    bool isBought = false,
  });

  Future<void> deleteShoppingItem(String itemId);

  /// Deletes an OPEN shopping list with all its items.
  Future<void> deleteShoppingList(String shoppingListId);

  Future<String> postShoppingListToLedger({
    required String shoppingListId,
    required String clientTxId,
    required String fromAccountId,
    required DateTime entryDate,
    String? attributedMemberId,
    List<FundingSplitInput>? fundingSplits,
  });
}

/// Supabase RPC implementation of [PlanningRepository] backed by migration
/// `202612030005_budgets_projects_shopping.sql`.
class SupabasePlanningRepository implements PlanningRepository {
  SupabasePlanningRepository(this._client);

  final SupabaseClient? _client;

  SupabaseClient _requireClient() {
    final SupabaseClient? client = _client;
    if (client == null) {
      throw StateError('SUPABASE_NOT_CONFIGURED');
    }
    return client;
  }

  static Map<String, dynamic> _asMap(dynamic raw) {
    if (raw is Map<String, dynamic>) {
      return raw;
    }
    if (raw is Map) {
      return Map<String, dynamic>.from(raw);
    }
    throw const FormatException('INVALID_PLANNING_MAP_RESPONSE');
  }

  static List<dynamic> _asList(dynamic raw) {
    if (raw is List<dynamic>) {
      return raw;
    }
    if (raw is List) {
      return List<dynamic>.from(raw);
    }
    throw const FormatException('INVALID_PLANNING_LIST_RESPONSE');
  }

  static int _asInt(dynamic raw) {
    if (raw is int) {
      return raw;
    }
    if (raw is num) {
      return raw.toInt();
    }
    if (raw is String) {
      return int.tryParse(raw) ?? 0;
    }
    return 0;
  }

  @override
  Future<MonthlyBudgetsOverview> fetchMonthlyBudgets(
    String familyId,
    String yearMonth,
  ) async {
    final SupabaseClient client = _requireClient();
    final dynamic raw = await client.rpc(
      'get_monthly_budgets',
      params: <String, dynamic>{
        'p_family_id': familyId,
        'p_year_month': yearMonth,
      },
    );
    return MonthlyBudgetsOverview.fromJson(_asMap(raw));
  }

  @override
  Future<String?> upsertMonthlyBudget({
    required String familyId,
    required String yearMonth,
    required String accountId,
    required int budgetPaisa,
  }) async {
    final SupabaseClient client = _requireClient();
    final dynamic raw = await client.rpc(
      'upsert_monthly_budget',
      params: <String, dynamic>{
        'p_family_id': familyId,
        'p_year_month': yearMonth,
        'p_account_id': accountId,
        'p_budget_paisa': budgetPaisa,
      },
    );
    return raw as String?;
  }

  @override
  Future<int> copyPreviousMonthBudgets({
    required String familyId,
    required String targetYearMonth,
  }) async {
    final SupabaseClient client = _requireClient();
    final dynamic raw = await client.rpc(
      'copy_previous_month_budgets',
      params: <String, dynamic>{
        'p_family_id': familyId,
        'p_target_year_month': targetYearMonth,
      },
    );
    return _asInt(raw);
  }

  @override
  Future<List<FamilyProject>> fetchProjectsOverview(String familyId) async {
    final SupabaseClient client = _requireClient();
    final dynamic raw = await client.rpc(
      'get_projects_overview',
      params: <String, dynamic>{
        'p_family_id': familyId,
      },
    );
    return _asList(raw)
        .map((dynamic e) => FamilyProject.fromJson(_asMap(e)))
        .toList();
  }

  @override
  Future<String> createProject({
    required String familyId,
    required String name,
    String description = '',
    int budgetPaisa = 0,
    DateTime? targetDate,
  }) async {
    final SupabaseClient client = _requireClient();
    final dynamic raw = await client.rpc(
      'create_project',
      params: <String, dynamic>{
        'p_family_id': familyId,
        'p_name': name.trim(),
        'p_description': description.trim(),
        'p_budget_paisa': budgetPaisa,
        'p_target_date': targetDate != null ? formatSqlDate(targetDate) : null,
      },
    );
    return raw as String;
  }

  @override
  Future<void> updateProject({
    required String projectId,
    required String name,
    String description = '',
    int budgetPaisa = 0,
    DateTime? targetDate,
    required String status,
  }) async {
    final SupabaseClient client = _requireClient();
    await client.rpc(
      'update_project',
      params: <String, dynamic>{
        'p_project_id': projectId,
        'p_name': name.trim(),
        'p_description': description.trim(),
        'p_budget_paisa': budgetPaisa,
        'p_target_date': targetDate != null ? formatSqlDate(targetDate) : null,
        'p_status': status,
      },
    );
  }

  @override
  Future<String> createProjectTask({
    required String projectId,
    required String name,
    int budgetPaisa = 0,
  }) async {
    final SupabaseClient client = _requireClient();
    final dynamic raw = await client.rpc(
      'create_project_task',
      params: <String, dynamic>{
        'p_project_id': projectId,
        'p_name': name.trim(),
        'p_budget_paisa': budgetPaisa,
      },
    );
    return raw as String;
  }

  @override
  Future<void> updateProjectTask({
    required String taskId,
    required String name,
    int budgetPaisa = 0,
    required bool isCompleted,
  }) async {
    final SupabaseClient client = _requireClient();
    await client.rpc(
      'update_project_task',
      params: <String, dynamic>{
        'p_task_id': taskId,
        'p_name': name.trim(),
        'p_budget_paisa': budgetPaisa,
        'p_is_completed': isCompleted,
      },
    );
  }

  @override
  Future<void> tagEntryProject({
    required String entryId,
    String? projectId,
    String? projectTaskId,
  }) async {
    final SupabaseClient client = _requireClient();
    await client.rpc(
      'tag_entry_project',
      params: <String, dynamic>{
        'p_entry_id': entryId,
        'p_project_id': projectId,
        'p_project_task_id': projectTaskId,
      },
    );
  }

  @override
  Future<List<FamilyShoppingList>> fetchShoppingLists(String familyId) async {
    final SupabaseClient client = _requireClient();
    final dynamic raw = await client.rpc(
      'get_shopping_lists',
      params: <String, dynamic>{
        'p_family_id': familyId,
      },
    );
    return _asList(raw)
        .map((dynamic e) => FamilyShoppingList.fromJson(_asMap(e)))
        .toList();
  }

  @override
  Future<String> createShoppingList({
    required String familyId,
    required String title,
    required DateTime shoppingDate,
    String? projectId,
    String? projectTaskId,
  }) async {
    final SupabaseClient client = _requireClient();
    final dynamic raw = await client.rpc(
      'create_shopping_list',
      params: <String, dynamic>{
        'p_family_id': familyId,
        'p_title': title.trim(),
        'p_shopping_date': formatSqlDate(shoppingDate),
        'p_project_id': projectId,
        'p_project_task_id': projectTaskId,
      },
    );
    return raw as String;
  }

  @override
  Future<String> upsertShoppingItem({
    required String shoppingListId,
    String? itemId,
    required String itemName,
    String quantityLabel = '',
    required String expenseAccountId,
    int estimatedPaisa = 0,
    int actualPaisa = 0,
    bool isBought = false,
  }) async {
    final SupabaseClient client = _requireClient();
    final dynamic raw = await client.rpc(
      'upsert_shopping_item',
      params: <String, dynamic>{
        'p_shopping_list_id': shoppingListId,
        'p_item_id': itemId,
        'p_item_name': itemName.trim(),
        'p_quantity_label': quantityLabel.trim(),
        'p_expense_account_id': expenseAccountId,
        'p_estimated_paisa': estimatedPaisa,
        'p_actual_paisa': actualPaisa,
        'p_is_bought': isBought,
      },
    );
    return raw as String;
  }

  @override
  Future<void> deleteShoppingItem(String itemId) async {
    final SupabaseClient client = _requireClient();
    await client.rpc(
      'delete_shopping_item',
      params: <String, dynamic>{
        'p_item_id': itemId,
      },
    );
  }

  @override
  Future<void> deleteShoppingList(String shoppingListId) async {
    final SupabaseClient client = _requireClient();
    await client.rpc(
      'delete_shopping_list',
      params: <String, dynamic>{'p_shopping_list_id': shoppingListId},
    );
  }

  @override
  Future<String> postShoppingListToLedger({
    required String shoppingListId,
    required String clientTxId,
    required String fromAccountId,
    required DateTime entryDate,
    String? attributedMemberId,
    List<FundingSplitInput>? fundingSplits,
  }) async {
    final SupabaseClient client = _requireClient();
    final dynamic raw = await client.rpc(
      'post_shopping_list_to_ledger',
      params: <String, dynamic>{
        'p_shopping_list_id': shoppingListId,
        'p_client_tx_id': clientTxId,
        'p_from_account_id': fromAccountId,
        'p_entry_date': formatSqlDate(entryDate),
        'p_attributed_member_id': attributedMemberId,
        'p_funding_splits':
            fundingSplits?.map((FundingSplitInput s) => s.toJson()).toList(),
      },
    );
    return raw as String;
  }
}

/// Provides the active [PlanningRepository].
final Provider<PlanningRepository> planningRepositoryProvider =
    Provider<PlanningRepository>(
  (Ref ref) => SupabasePlanningRepository(ref.watch(supabaseClientProvider)),
);

/// Loads monthly category budgets and actual spend for [yearMonth].
final monthlyBudgetsProvider =
    FutureProvider.family<MonthlyBudgetsOverview, String>(
  (Ref ref, String yearMonth) async {
    final ActiveFamilyContext? membership =
        await ref.watch(currentMembershipProvider.future);
    if (membership == null) {
      throw StateError('NO_ACTIVE_FAMILY');
    }
    final PlanningRepository repository = ref.watch(planningRepositoryProvider);
    return ref.read(storedCopiesProvider).load<MonthlyBudgetsOverview>(
      ref,
      'copy_budgets_${membership.family.id}_$yearMonth',
      fetch: () =>
          repository.fetchMonthlyBudgets(membership.family.id, yearMonth),
      encode: (MonthlyBudgetsOverview b) => b.toJson(),
      decode: (Object? d) =>
          MonthlyBudgetsOverview.fromJson(Map<String, dynamic>.from(d! as Map)),
    );
  },
  retry: (int _, Object _) => null,
);

/// Loads all family projects and their nested task progress.
final FutureProvider<List<FamilyProject>> projectsOverviewProvider =
    FutureProvider<List<FamilyProject>>(
  (Ref ref) async {
    final ActiveFamilyContext? membership =
        await ref.watch(currentMembershipProvider.future);
    if (membership == null) {
      throw StateError('NO_ACTIVE_FAMILY');
    }
    final PlanningRepository repository = ref.watch(planningRepositoryProvider);
    return ref.read(storedCopiesProvider).loadList<FamilyProject>(
      ref,
      'copy_projects_${membership.family.id}',
      fetch: () => repository.fetchProjectsOverview(membership.family.id),
      encode: (FamilyProject p) => p.toJson(),
      decode: FamilyProject.fromJson,
    );
  },
  retry: (int _, Object _) => null,
);

/// Loads all collaborative shopping lists and line items for the active family.
final FutureProvider<List<FamilyShoppingList>> shoppingListsProvider =
    FutureProvider<List<FamilyShoppingList>>(
  (Ref ref) async {
    final ActiveFamilyContext? membership =
        await ref.watch(currentMembershipProvider.future);
    if (membership == null) {
      throw StateError('NO_ACTIVE_FAMILY');
    }
    final PlanningRepository repository = ref.watch(planningRepositoryProvider);
    return ref.read(storedCopiesProvider).loadList<FamilyShoppingList>(
      ref,
      'copy_shopping_${membership.family.id}',
      fetch: () => repository.fetchShoppingLists(membership.family.id),
      encode: (FamilyShoppingList l) => l.toJson(),
      decode: FamilyShoppingList.fromJson,
    );
  },
  retry: (int _, Object _) => null,
);

/// Invalidates planning providers and optionally ledger/report providers after
/// posting a shopping list or tagged transaction.
void invalidateAfterPlanningMutation(
  WidgetRef ref, {
  bool includeLedger = false,
}) {
  ref.invalidate(monthlyBudgetsProvider);
  ref.invalidate(projectsOverviewProvider);
  ref.invalidate(shoppingListsProvider);
  if (includeLedger) {
    ref.invalidate(dashboardSummaryProvider);
    ref.invalidate(transactionsListProvider);
    ref.invalidate(familyLedgerMetadataProvider);
    ref.invalidate(monthlyReportProvider);
    ref.invalidate(periodReportProvider);
  }
}

/// Maps Planning RPC error codes to user-friendly localized messages.
String mapPlanningError(Object error, AppStrings strings) {
  final String msg =
      error is PostgrestException ? error.message : error.toString();

  if (msg.contains('FORBIDDEN_HEAD_ONLY')) {
    return strings.isBengali
        ? 'এই কাজটি শুধুমাত্র পরিবারের প্রধান করতে পারবেন'
        : 'Only the family head can perform this action';
  }
  if (msg.contains('MONTH_LOCKED')) {
    return strings.isBengali
        ? 'নির্বাচিত তারিখটি লক করা মাসের মধ্যে পড়েছে'
        : 'Selected date falls within a locked month';
  }
  if (msg.contains('SHOPPING_LIST_ALREADY_POSTED')) {
    return strings.isBengali
        ? 'এই বাজারের লিস্টটি ইতিমধ্যে লেজারে পোস্ট করা হয়েছে'
        : 'This shopping list has already been posted to the ledger';
  }
  if (msg.contains('NO_BOUGHT_ITEMS_WITH_PRICE')) {
    return strings.isBengali
        ? 'কমপক্ষে একটি কেনা আইটেমের আসল দাম ০-এর বেশি হতে হবে'
        : 'At least one bought item must have an actual price greater than 0';
  }
  if (msg.contains('FORBIDDEN_ACCOUNT_OR_TX') ||
      msg.contains('FORBIDDEN_ATTRIBUTION') ||
      msg.contains('FORBIDDEN_')) {
    return strings.isBengali
        ? 'এই অ্যাকাউন্ট বা কার্যক্রমে আপনার অনুমতি নেই'
        : 'You do not have permission for this account or action';
  }
  if (msg.contains('ACCOUNT_ARCHIVED')) {
    return strings.isBengali
        ? 'নির্বাচিত অ্যাকাউন্ট বা ক্যাটাগরিটি আর্কাইভ করা আছে'
        : 'Selected account or category is archived';
  }
  if (msg.contains('INVALID_AMOUNT')) {
    return strings.isBengali
        ? 'অনুগ্রহ করে সঠিক অঙ্ক লিখুন'
        : 'Please enter a valid non-negative amount';
  }
  if (msg.contains('INVALID_INPUT')) {
    return strings.isBengali
        ? 'সব প্রয়োজনীয় তথ্য সঠিকভাবে পূরণ করুন'
        : 'Please fill in all required fields';
  }
  return strings.genericError;
}
