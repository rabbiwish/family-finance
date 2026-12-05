import 'package:flutter/foundation.dart';

import '../../core/money/paisa_formatter.dart';

int _asInt(dynamic value, {int fallback = 0}) {
  if (value == null) {
    return fallback;
  }
  if (value is int) {
    return value;
  }
  if (value is num) {
    return value.toInt();
  }
  if (value is String) {
    return int.tryParse(value) ?? fallback;
  }
  return fallback;
}

String _formatDateOnly(DateTime date) {
  final String y = date.year.toString().padLeft(4, '0');
  final String m = date.month.toString().padLeft(2, '0');
  final String d = date.day.toString().padLeft(2, '0');
  return '$y-$m-$d';
}

DateTime _parseDateOnly(String value) {
  final String datePart = value.split('T').first;
  final List<String> parts = datePart.split('-');
  if (parts.length == 3) {
    final int? y = int.tryParse(parts[0]);
    final int? m = int.tryParse(parts[1]);
    final int? d = int.tryParse(parts[2]);
    if (y != null && m != null && d != null) {
      return DateTime(y, m, d);
    }
  }
  return DateTime.parse(value);
}

DateTime? _parseNullableDateOnly(dynamic value) {
  if (value == null) {
    return null;
  }
  final String raw = value.toString().trim();
  if (raw.isEmpty) {
    return null;
  }
  return _parseDateOnly(raw);
}

Map<String, dynamic> _asMap(dynamic value) {
  if (value is Map<String, dynamic>) {
    return value;
  }
  if (value is Map) {
    return Map<String, dynamic>.from(value);
  }
  throw const FormatException('INVALID_JSON_OBJECT');
}

/// Budget vs. actual spending for a single `EXPENSE` category in a month.
@immutable
class MonthlyBudgetCategory {
  const MonthlyBudgetCategory({
    required this.accountId,
    required this.name,
    required this.budgetPaisa,
    required this.spentPaisa,
  });

  final String accountId;
  final String name;
  final int budgetPaisa;
  final int spentPaisa;

  bool get hasBudget => budgetPaisa > 0;

  int get remainingPaisa => budgetPaisa - spentPaisa;

  double get usedPercent =>
      PaisaFormatter.safeSharePercent(spentPaisa, budgetPaisa);

  bool get isOverBudget => budgetPaisa > 0 && spentPaisa > budgetPaisa;

  bool get isNearLimit =>
      budgetPaisa > 0 && !isOverBudget && usedPercent >= 80.0;

  factory MonthlyBudgetCategory.fromJson(Map<String, dynamic> json) {
    return MonthlyBudgetCategory(
      accountId: json['account_id'] as String,
      name: (json['name'] as String?) ?? '',
      budgetPaisa: _asInt(json['budget_paisa']),
      spentPaisa: _asInt(json['spent_paisa']),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'account_id': accountId,
        'name': name,
        'budget_paisa': budgetPaisa,
        'spent_paisa': spentPaisa,
      };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is MonthlyBudgetCategory &&
          runtimeType == other.runtimeType &&
          accountId == other.accountId &&
          name == other.name &&
          budgetPaisa == other.budgetPaisa &&
          spentPaisa == other.spentPaisa;

  @override
  int get hashCode => Object.hash(accountId, name, budgetPaisa, spentPaisa);
}

/// Monthly budget summary and per-category breakdown returned by `get_monthly_budgets`.
@immutable
class MonthlyBudgetsOverview {
  const MonthlyBudgetsOverview({
    required this.yearMonth,
    required this.totalBudgetPaisa,
    required this.totalSpentPaisa,
    required this.categories,
  });

  final String yearMonth;
  final int totalBudgetPaisa;
  final int totalSpentPaisa;
  final List<MonthlyBudgetCategory> categories;

  int get remainingPaisa => totalBudgetPaisa - totalSpentPaisa;

  double get usedPercent =>
      PaisaFormatter.safeSharePercent(totalSpentPaisa, totalBudgetPaisa);

  bool get isOverBudget =>
      totalBudgetPaisa > 0 && totalSpentPaisa > totalBudgetPaisa;

  bool get isNearLimit =>
      totalBudgetPaisa > 0 && !isOverBudget && usedPercent >= 80.0;

  factory MonthlyBudgetsOverview.fromJson(Map<String, dynamic> json) {
    final List<dynamic> rawCats =
        (json['categories'] as List<dynamic>?) ?? const <dynamic>[];
    return MonthlyBudgetsOverview(
      yearMonth: (json['year_month'] as String?) ?? '',
      totalBudgetPaisa: _asInt(json['total_budget_paisa']),
      totalSpentPaisa: _asInt(json['total_spent_paisa']),
      categories: rawCats
          .map((dynamic e) => MonthlyBudgetCategory.fromJson(_asMap(e)))
          .toList(),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'year_month': yearMonth,
        'total_budget_paisa': totalBudgetPaisa,
        'total_spent_paisa': totalSpentPaisa,
        'categories': categories.map((MonthlyBudgetCategory c) => c.toJson()).toList(),
      };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is MonthlyBudgetsOverview &&
          runtimeType == other.runtimeType &&
          yearMonth == other.yearMonth &&
          totalBudgetPaisa == other.totalBudgetPaisa &&
          totalSpentPaisa == other.totalSpentPaisa &&
          listEquals(categories, other.categories);

  @override
  int get hashCode => Object.hash(
        yearMonth,
        totalBudgetPaisa,
        totalSpentPaisa,
        Object.hashAll(categories),
      );
}

/// Task item belonging to a [FamilyProject].
@immutable
class ProjectTaskItem {
  const ProjectTaskItem({
    required this.id,
    required this.name,
    this.budgetPaisa = 0,
    this.spentPaisa = 0,
    this.isCompleted = false,
    this.sortOrder = 0,
  });

  final String id;
  final String name;
  final int budgetPaisa;
  final int spentPaisa;
  final bool isCompleted;
  final int sortOrder;

  int get remainingPaisa => budgetPaisa - spentPaisa;

  double get usedPercent =>
      PaisaFormatter.safeSharePercent(spentPaisa, budgetPaisa);

  bool get isOverBudget => budgetPaisa > 0 && spentPaisa > budgetPaisa;

  bool get isNearLimit =>
      budgetPaisa > 0 && !isOverBudget && usedPercent >= 80.0;

  factory ProjectTaskItem.fromJson(Map<String, dynamic> json) {
    return ProjectTaskItem(
      id: json['id'] as String,
      name: (json['name'] as String?) ?? '',
      budgetPaisa: _asInt(json['budget_paisa']),
      spentPaisa: _asInt(json['spent_paisa']),
      isCompleted: (json['is_completed'] as bool?) ?? false,
      sortOrder: _asInt(json['sort_order']),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'name': name,
        'budget_paisa': budgetPaisa,
        'spent_paisa': spentPaisa,
        'is_completed': isCompleted,
        'sort_order': sortOrder,
      };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ProjectTaskItem &&
          runtimeType == other.runtimeType &&
          id == other.id &&
          name == other.name &&
          budgetPaisa == other.budgetPaisa &&
          spentPaisa == other.spentPaisa &&
          isCompleted == other.isCompleted &&
          sortOrder == other.sortOrder;

  @override
  int get hashCode =>
      Object.hash(id, name, budgetPaisa, spentPaisa, isCompleted, sortOrder);
}

/// Multi-month family project or event with target budget, actual spend, and tasks.
@immutable
class FamilyProject {
  const FamilyProject({
    required this.id,
    required this.name,
    this.description = '',
    this.budgetPaisa = 0,
    this.spentPaisa = 0,
    this.targetDate,
    this.status = 'ACTIVE',
    required this.createdAt,
    this.tasks = const <ProjectTaskItem>[],
  });

  final String id;
  final String name;
  final String description;
  final int budgetPaisa;
  final int spentPaisa;
  final DateTime? targetDate;
  final String status;
  final DateTime createdAt;
  final List<ProjectTaskItem> tasks;

  bool get isActive => status == 'ACTIVE';

  bool get isCompleted => status == 'COMPLETED';

  int get remainingPaisa => budgetPaisa - spentPaisa;

  double get usedPercent =>
      PaisaFormatter.safeSharePercent(spentPaisa, budgetPaisa);

  bool get isOverBudget => budgetPaisa > 0 && spentPaisa > budgetPaisa;

  bool get isNearLimit =>
      budgetPaisa > 0 && !isOverBudget && usedPercent >= 80.0;

  int get completedTasksCount =>
      tasks.where((ProjectTaskItem t) => t.isCompleted).length;

  int get totalTasksCount => tasks.length;

  factory FamilyProject.fromJson(Map<String, dynamic> json) {
    final List<dynamic> rawTasks =
        (json['tasks'] as List<dynamic>?) ?? const <dynamic>[];
    final String? createdRaw = json['created_at'] as String?;
    return FamilyProject(
      id: json['id'] as String,
      name: (json['name'] as String?) ?? '',
      description: (json['description'] as String?) ?? '',
      budgetPaisa: _asInt(json['budget_paisa']),
      spentPaisa: _asInt(json['spent_paisa']),
      targetDate: _parseNullableDateOnly(json['target_date']),
      status: ((json['status'] as String?) ?? 'ACTIVE').toUpperCase(),
      createdAt: createdRaw != null
          ? DateTime.parse(createdRaw).toUtc()
          : DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
      tasks: rawTasks
          .map((dynamic e) => ProjectTaskItem.fromJson(_asMap(e)))
          .toList(),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'name': name,
        'description': description,
        'budget_paisa': budgetPaisa,
        'spent_paisa': spentPaisa,
        'target_date': targetDate != null ? _formatDateOnly(targetDate!) : null,
        'status': status,
        'created_at': createdAt.toUtc().toIso8601String(),
        'tasks': tasks.map((ProjectTaskItem t) => t.toJson()).toList(),
      };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is FamilyProject &&
          runtimeType == other.runtimeType &&
          id == other.id &&
          name == other.name &&
          description == other.description &&
          budgetPaisa == other.budgetPaisa &&
          spentPaisa == other.spentPaisa &&
          targetDate == other.targetDate &&
          status == other.status &&
          createdAt == other.createdAt &&
          listEquals(tasks, other.tasks);

  @override
  int get hashCode => Object.hash(
        id,
        name,
        description,
        budgetPaisa,
        spentPaisa,
        targetDate,
        status,
        createdAt,
        Object.hashAll(tasks),
      );
}

/// Line item inside a collaborative [FamilyShoppingList].
@immutable
class ShoppingListItem {
  const ShoppingListItem({
    required this.id,
    required this.itemName,
    this.quantityLabel = '',
    required this.expenseAccountId,
    this.expenseAccountName = '',
    this.estimatedPaisa = 0,
    this.actualPaisa = 0,
    this.isBought = false,
    this.sortOrder = 0,
  });

  final String id;
  final String itemName;
  final String quantityLabel;
  final String expenseAccountId;
  final String expenseAccountName;
  final int estimatedPaisa;
  final int actualPaisa;
  final bool isBought;
  final int sortOrder;

  factory ShoppingListItem.fromJson(Map<String, dynamic> json) {
    return ShoppingListItem(
      id: json['id'] as String,
      itemName: (json['item_name'] as String?) ?? '',
      quantityLabel: (json['quantity_label'] as String?) ?? '',
      expenseAccountId: json['expense_account_id'] as String,
      expenseAccountName: (json['expense_account_name'] as String?) ?? '',
      estimatedPaisa: _asInt(json['estimated_paisa']),
      actualPaisa: _asInt(json['actual_paisa']),
      isBought: (json['is_bought'] as bool?) ?? false,
      sortOrder: _asInt(json['sort_order']),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'item_name': itemName,
        'quantity_label': quantityLabel,
        'expense_account_id': expenseAccountId,
        'expense_account_name': expenseAccountName,
        'estimated_paisa': estimatedPaisa,
        'actual_paisa': actualPaisa,
        'is_bought': isBought,
        'sort_order': sortOrder,
      };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ShoppingListItem &&
          runtimeType == other.runtimeType &&
          id == other.id &&
          itemName == other.itemName &&
          quantityLabel == other.quantityLabel &&
          expenseAccountId == other.expenseAccountId &&
          expenseAccountName == other.expenseAccountName &&
          estimatedPaisa == other.estimatedPaisa &&
          actualPaisa == other.actualPaisa &&
          isBought == other.isBought &&
          sortOrder == other.sortOrder;

  @override
  int get hashCode => Object.hash(
        id,
        itemName,
        quantityLabel,
        expenseAccountId,
        expenseAccountName,
        estimatedPaisa,
        actualPaisa,
        isBought,
        sortOrder,
      );
}

/// Collaborative family shopping list that posts multi-category expenses to the ledger.
@immutable
class FamilyShoppingList {
  const FamilyShoppingList({
    required this.id,
    required this.title,
    required this.shoppingDate,
    this.status = 'OPEN',
    this.projectId,
    this.projectTaskId,
    this.postedJournalEntryId,
    this.createdByName = '',
    this.totalEstimatedPaisa = 0,
    this.totalActualPaisa = 0,
    this.boughtCount = 0,
    this.totalItems = 0,
    this.items = const <ShoppingListItem>[],
  });

  final String id;
  final String title;
  final DateTime shoppingDate;
  final String status;
  final String? projectId;
  final String? projectTaskId;
  final String? postedJournalEntryId;
  final String createdByName;
  final int totalEstimatedPaisa;
  final int totalActualPaisa;
  final int boughtCount;
  final int totalItems;
  final List<ShoppingListItem> items;

  bool get isOpen => status == 'OPEN';

  bool get isPosted => status == 'POSTED';

  /// Live sum of bought items with `actualPaisa > 0`, grouped by expense category name.
  Map<String, int> get boughtTotalsByCategoryName {
    final Map<String, int> totals = <String, int>{};
    for (final ShoppingListItem item in items) {
      if (!item.isBought || item.actualPaisa <= 0) {
        continue;
      }
      final String categoryKey = item.expenseAccountName.trim().isNotEmpty
          ? item.expenseAccountName.trim()
          : item.expenseAccountId;
      totals[categoryKey] = (totals[categoryKey] ?? 0) + item.actualPaisa;
    }
    return totals;
  }

  /// Total actual paisa across bought items that carry a positive price.
  int get postableActualTotalPaisa => items
      .where((ShoppingListItem item) => item.isBought && item.actualPaisa > 0)
      .fold<int>(0, (int sum, ShoppingListItem item) => sum + item.actualPaisa);

  bool get canPostToLedger => isOpen && postableActualTotalPaisa > 0;

  factory FamilyShoppingList.fromJson(Map<String, dynamic> json) {
    final List<dynamic> rawItems =
        (json['items'] as List<dynamic>?) ?? const <dynamic>[];
    final String? dateRaw = json['shopping_date'] as String?;
    return FamilyShoppingList(
      id: json['id'] as String,
      title: (json['title'] as String?) ?? '',
      shoppingDate: dateRaw != null
          ? _parseDateOnly(dateRaw)
          : DateTime.now(),
      status: ((json['status'] as String?) ?? 'OPEN').toUpperCase(),
      projectId: json['project_id'] as String?,
      projectTaskId: json['project_task_id'] as String?,
      postedJournalEntryId: json['posted_journal_entry_id'] as String?,
      createdByName: (json['created_by_name'] as String?) ?? '',
      totalEstimatedPaisa: _asInt(json['total_estimated_paisa']),
      totalActualPaisa: _asInt(json['total_actual_paisa']),
      boughtCount: _asInt(json['bought_count']),
      totalItems: _asInt(json['total_items']),
      items: rawItems
          .map((dynamic e) => ShoppingListItem.fromJson(_asMap(e)))
          .toList(),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'title': title,
        'shopping_date': _formatDateOnly(shoppingDate),
        'status': status,
        'project_id': projectId,
        'project_task_id': projectTaskId,
        'posted_journal_entry_id': postedJournalEntryId,
        'created_by_name': createdByName,
        'total_estimated_paisa': totalEstimatedPaisa,
        'total_actual_paisa': totalActualPaisa,
        'bought_count': boughtCount,
        'total_items': totalItems,
        'items': items.map((ShoppingListItem i) => i.toJson()).toList(),
      };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is FamilyShoppingList &&
          runtimeType == other.runtimeType &&
          id == other.id &&
          title == other.title &&
          shoppingDate == other.shoppingDate &&
          status == other.status &&
          projectId == other.projectId &&
          projectTaskId == other.projectTaskId &&
          postedJournalEntryId == other.postedJournalEntryId &&
          createdByName == other.createdByName &&
          totalEstimatedPaisa == other.totalEstimatedPaisa &&
          totalActualPaisa == other.totalActualPaisa &&
          boughtCount == other.boughtCount &&
          totalItems == other.totalItems &&
          listEquals(items, other.items);

  @override
  int get hashCode => Object.hash(
        id,
        title,
        shoppingDate,
        status,
        projectId,
        projectTaskId,
        postedJournalEntryId,
        createdByName,
        totalEstimatedPaisa,
        totalActualPaisa,
        boughtCount,
        totalItems,
        Object.hashAll(items),
      );
}
