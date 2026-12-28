import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';
import '../../core/widgets/calculator.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/models/accounting_models.dart';
import '../../core/money/paisa_formatter.dart';
import '../../core/supabase/supabase_client_provider.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/grouped_category_picker.dart';
import '../../core/widgets/split_payment_selector.dart';
import '../onboarding/onboarding_repository.dart';
import '../transactions/quick_entry_sheet.dart';
import '../transactions/transactions_repository.dart';
import 'market_item_catalog.dart';
import '../dues/dues_sheets.dart' show formatDueDate;
import 'planning_models.dart';
import 'price_history.dart';
import 'planning_repository.dart';
import 'planning_widgets.dart';

/// Resolves the best-matching expense category ID from [categories] for a
/// tapped [MarketItemSuggestion], mapping fruits -> ফলমূল, spices/dry basics ->
/// মুদি বাজার, fresh market items -> কাঁচাবাজার, and falling back gracefully to
/// legacy `'বাজার ও খাবার'` / `'Groceries'`.
String? smartCategoryIdForMarketSuggestion(
  MarketItemSuggestion suggestion,
  List<FamilyAccount> categories,
) {
  String? findFirstMatching(bool Function(String normalizedName) test) {
    for (final FamilyAccount category in categories) {
      final String normName = normalizeCategorySearchText(category.name);
      if (test(normName)) {
        return category.id;
      }
    }
    return null;
  }

  final String groupNorm = normalizeCategorySearchText(suggestion.groupBn);
  final String fruitGroup = normalizeCategorySearchText('ফলমূল');
  final String spiceGroup = normalizeCategorySearchText('মসলা ও শুকনা বাজার');

  if (groupNorm == fruitGroup) {
    final String fruitKey = normalizeCategorySearchText('ফলমূল');
    final String? fruitMatch = findFirstMatching(
      (String norm) => norm.contains(fruitKey) || norm.contains('fruit'),
    );
    if (fruitMatch != null) {
      return fruitMatch;
    }
  } else if (groupNorm == spiceGroup) {
    final String mudiBazarKey = normalizeCategorySearchText('মুদি বাজার');
    final String mudiKey = normalizeCategorySearchText('মুদি');
    final String? pantryMatch = findFirstMatching(
      (String norm) => norm.contains(mudiBazarKey) || norm.contains(mudiKey),
    );
    if (pantryMatch != null) {
      return pantryMatch;
    }
  } else {
    final String kachaKey = normalizeCategorySearchText('কাঁচাবাজার');
    final String? freshMatch = findFirstMatching(
      (String norm) => norm.contains(kachaKey),
    );
    if (freshMatch != null) {
      return freshMatch;
    }
  }

  final String legacyBn = normalizeCategorySearchText('বাজার ও খাবার');
  final String? legacyMatch = findFirstMatching(
    (String norm) => norm.contains(legacyBn) || norm.contains('grocer'),
  );
  if (legacyMatch != null) {
    return legacyMatch;
  }

  final String fallbackKacha = normalizeCategorySearchText('কাঁচাবাজার');
  final String fallbackBazar = normalizeCategorySearchText('বাজার');
  final String fallbackKhabar = normalizeCategorySearchText('খাবার');
  return findFirstMatching(
    (String norm) =>
        norm.contains(fallbackKacha) ||
        norm.contains(fallbackBazar) ||
        norm.contains(fallbackKhabar) ||
        norm.contains('food'),
  );
}

/// Collaborative family shopping list detail screen supporting pre-market item
/// planning, 2-tap actual price entry with category override, live category
/// totals, and 1-tap atomic multi-line ledger posting.
class ShoppingListDetailScreen extends ConsumerStatefulWidget {
  const ShoppingListDetailScreen({
    super.key,
    required this.shoppingListId,
  });

  final String shoppingListId;

  @override
  ConsumerState<ShoppingListDetailScreen> createState() =>
      _ShoppingListDetailScreenState();
}

class _ShoppingListDetailScreenState
    extends ConsumerState<ShoppingListDetailScreen> {
  String? _deletingItemId;

  Future<void> _deleteItem(
    ShoppingListItem item,
    AppStrings strings,
  ) async {
    if (_deletingItemId != null) {
      return;
    }
    setState(() => _deletingItemId = item.id);
    try {
      await ref.read(planningRepositoryProvider).deleteShoppingItem(item.id);
      invalidateAfterPlanningMutation(ref);
    } catch (error) {
      if (mounted) {
        showPlanningSnackBar(
          context,
          mapPlanningError(error, strings),
          isError: true,
        );
      }
    } finally {
      if (mounted) {
        setState(() => _deletingItemId = null);
      }
    }
  }

  void _openItemSheet({
    required FamilyShoppingList list,
    required List<FamilyAccount> expenseCategories,
    ShoppingListItem? editingItem,
  }) {
    showBlurredModalSheet<void>(
      context,
      child: _ShoppingItemSheet(
        shoppingListId: list.id,
        expenseCategories: expenseCategories,
        editingItem: editingItem,
      ),
    );
  }

  void _openQuickPriceSheet({
    required FamilyShoppingList list,
    required ShoppingListItem item,
    required List<FamilyAccount> expenseCategories,
  }) {
    if (list.isPosted) {
      return;
    }
    showBlurredModalSheet<void>(
      context,
      child: _QuickItemPriceSheet(
        shoppingListId: list.id,
        item: item,
        expenseCategories: expenseCategories,
      ),
    );
  }

  void _openPostToLedgerSheet({
    required FamilyShoppingList list,
    required FamilyLedgerMetadata metadata,
    required ActiveFamilyContext membership,
  }) {
    showBlurredModalSheet<void>(
      context,
      child: _PostShoppingListSheet(
        list: list,
        metadata: metadata,
        membership: membership,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final AppLocale locale = ref.watch(appLocaleProvider);
    final AppStrings strings = AppStrings.of(locale);
    final ActiveFamilyContext? membership =
        ref.watch(currentMembershipProvider).value;
    final AsyncValue<List<FamilyShoppingList>> listsAsync =
        ref.watch(shoppingListsProvider);
    final AsyncValue<FamilyLedgerMetadata> metadataAsync =
        ref.watch(familyLedgerMetadataProvider);
    final List<FamilyProject> projects =
        ref.watch(projectsOverviewProvider).value ?? const <FamilyProject>[];

    final String symbol = membership?.family.currencySymbol ?? r'$';
    final FamilyLedgerMetadata? metadata = metadataAsync.value;
    final List<FamilyAccount> expenseCategories = metadata != null
        ? activeExpenseCategories(metadata.accounts)
        : const <FamilyAccount>[];

    final FamilyShoppingList? list = listsAsync.value
        ?.where((FamilyShoppingList l) => l.id == widget.shoppingListId)
        .firstOrNull;

    return Scaffold(
      appBar: AppBar(
        title: Text(
          strings.isBengali ? 'বাজারের লিস্ট' : 'Shopping List',
        ),
      ),
      body: Container(
        decoration: AppTheme.canvasBackgroundDecoration,
        child: SafeArea(
          child: Column(
            children: <Widget>[
              Expanded(
                child: RefreshIndicator(
                  color: AppColors.indigoStart,
                  onRefresh: () => Future.wait<void>(<Future<void>>[
                    ref.refresh(shoppingListsProvider.future),
                    ref.refresh(familyLedgerMetadataProvider.future),
                  ]),
                  child: SingleChildScrollView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                    child: _buildScrollBody(
                      context: context,
                      listsAsync: listsAsync,
                      list: list,
                      projects: projects,
                      expenseCategories: expenseCategories,
                      strings: strings,
                      locale: locale,
                      symbol: symbol,
                    ),
                  ),
                ),
              ),
              if (list != null && list.isOpen && membership != null)
                _BottomPostBar(
                  list: list,
                  metadata: metadata,
                  strings: strings,
                  locale: locale,
                  symbol: symbol,
                  onPostTap: (list.canPostToLedger && metadata != null)
                      ? () => _openPostToLedgerSheet(
                            list: list,
                            metadata: metadata,
                            membership: membership,
                          )
                      : null,
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildScrollBody({
    required BuildContext context,
    required AsyncValue<List<FamilyShoppingList>> listsAsync,
    required FamilyShoppingList? list,
    required List<FamilyProject> projects,
    required List<FamilyAccount> expenseCategories,
    required AppStrings strings,
    required AppLocale locale,
    required String symbol,
  }) {
    if (listsAsync.isLoading && !listsAsync.hasValue) {
      return PlanningLoadingCard(message: strings.loading);
    }
    if (listsAsync.hasError && !listsAsync.hasValue) {
      return PlanningErrorCard(
        message: strings.genericError,
        retryLabel: strings.retry,
        onRetry: () => ref.invalidate(shoppingListsProvider),
      );
    }
    if (list == null) {
      return PlanningEmptyCard(
        icon: Icons.shopping_cart_outlined,
        title: strings.isBengali
            ? 'বাজারের লিস্ট পাওয়া যায়নি'
            : 'Shopping list not found',
        subtitle: strings.isBengali
            ? 'এই লিস্টটি অনুপলব্ধ বা মুছে ফেলা হয়েছে'
            : 'This shopping list is unavailable.',
      );
    }

    final FamilyProject? linkedProject = list.projectId == null
        ? null
        : projects
            .where((FamilyProject p) => p.id == list.projectId)
            .firstOrNull;
    final Map<String, int> categoryTotals = list.boughtTotalsByCategoryName;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _ShoppingHeaderCard(
          list: list,
          linkedProjectName: linkedProject?.name,
          strings: strings,
          locale: locale,
          symbol: symbol,
        ),
        if (list.isPosted) ...<Widget>[
          const SizedBox(height: 14),
          _PostedLockBanner(strings: strings),
        ],
        if (categoryTotals.isNotEmpty) ...<Widget>[
          const SizedBox(height: 14),
          _CategoryBreakdownStrip(
            totalsByCategory: categoryTotals,
            strings: strings,
            locale: locale,
            symbol: symbol,
          ),
        ],
        const SizedBox(height: 18),
        Row(
          children: <Widget>[
            Expanded(
              child: Text(
                strings.isBengali ? 'আইটেম তালিকা' : 'Checklist Items',
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            if (list.isOpen)
              FilledButton.icon(
                key: const Key('add_shopping_item_button'),
                style: FilledButton.styleFrom(
                  minimumSize: const Size(0, 40),
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                ),
                onPressed: expenseCategories.isEmpty
                    ? () => showPlanningSnackBar(
                          context,
                          strings.isBengali
                              ? 'আগে অন্তত একটি খরচের ক্যাটাগরি তৈরি করুন'
                              : 'Please create an expense category first',
                          isError: true,
                        )
                    : () => _openItemSheet(
                          list: list,
                          expenseCategories: expenseCategories,
                        ),
                icon: const Icon(Icons.add_rounded, size: 18),
                label: Text(
                  strings.isBengali ? '+ আইটেম যোগ করুন' : '+ Add Item',
                ),
              ),
          ],
        ),
        const SizedBox(height: 12),
        if (list.items.isEmpty)
          PlanningEmptyCard(
            icon: Icons.add_shopping_cart_rounded,
            title: strings.isBengali
                ? 'লিস্টে এখনো কোনো আইটেম নেই'
                : 'No items on this list yet',
            subtitle: list.isOpen
                ? (strings.isBengali
                    ? 'বাজারে যাওয়ার আগে আইটেম ও ক্যাটাগরি যোগ করুন'
                    : 'Add items and categories before heading to the market')
                : (strings.isBengali
                    ? 'এই লিস্টে কোনো আইটেম ছিল না'
                    : 'This list has no items'),
          )
        else
          ...list.items.asMap().entries.map((MapEntry<int, ShoppingListItem> entry) {
            final ShoppingListItem item = entry.value;
            final int index = entry.key;
            final Widget card = _ShoppingItemCard(
              item: item,
              index: index,
              isReadOnly: list.isPosted,
              isDeleting: _deletingItemId == item.id,
              strings: strings,
              locale: locale,
              symbol: symbol,
              onOpenPriceSheet: () => _openQuickPriceSheet(
                list: list,
                item: item,
                expenseCategories: expenseCategories,
              ),
              onEdit: () => _openItemSheet(
                list: list,
                expenseCategories: expenseCategories,
                editingItem: item,
              ),
              onDelete: () => _deleteItem(item, strings),
            );

            if (list.isPosted) {
              return Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: card,
              );
            }

            return Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Dismissible(
                key: ValueKey<String>('dismiss_item_${item.id}'),
                direction: DismissDirection.endToStart,
                background: Container(
                  alignment: Alignment.centerRight,
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  decoration: BoxDecoration(
                    color: AppColors.expenseSoft,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Icon(
                    Icons.delete_outline_rounded,
                    color: AppColors.expenseRed,
                  ),
                ),
                confirmDismiss: (_) async {
                  await _deleteItem(item, strings);
                  return false;
                },
                child: card,
              ),
            );
          }),
      ],
    );
  }
}

class _ShoppingHeaderCard extends StatelessWidget {
  const _ShoppingHeaderCard({
    required this.list,
    required this.linkedProjectName,
    required this.strings,
    required this.locale,
    required this.symbol,
  });

  final FamilyShoppingList list;
  final String? linkedProjectName;
  final AppStrings strings;
  final AppLocale locale;
  final String symbol;

  @override
  Widget build(BuildContext context) {
    final bool isPosted = list.isPosted;
    final Color badgeBg =
        isPosted ? AppColors.incomeSoft : AppColors.transferSoft;
    final Color badgeFg =
        isPosted ? AppColors.incomeGreen : AppColors.indigoStart;
    final String badgeText = isPosted
        ? (strings.isBengali ? 'লেজারে পোস্ট হয়েছে ✓' : 'Posted ✓')
        : (strings.isBengali ? 'চলমান' : 'Open');

    final double itemProgress = list.totalItems > 0
        ? (list.boughtCount * 100.0) / list.totalItems
        : 0.0;

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: AppTheme.elevatedCardDecoration(radius: 24),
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
                    Text(
                      list.title,
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: <Widget>[
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            Icon(
                              Icons.calendar_today_rounded,
                              size: 13,
                              color: AppColors.textSecondary,
                            ),
                            const SizedBox(width: 4),
                            Flexible(
                              child: Text(
                                formatPlanningDate(
                                  list.shoppingDate,
                                  strings,
                                  locale,
                                ),
                                style: TextStyle(
                                  fontSize: AppText.label,
                                  fontWeight: FontWeight.w500,
                                  color: AppColors.textSecondary,
                                ),
                              ),
                            ),
                          ],
                        ),
                        if (list.createdByName.trim().isNotEmpty)
                          Text(
                            '· ${list.createdByName}',
                            style: TextStyle(
                              fontSize: AppText.label,
                              fontWeight: FontWeight.w500,
                              color: AppColors.textSecondary,
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  color: badgeBg,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  badgeText,
                  style: TextStyle(
                    fontSize: AppText.small,
                    fontWeight: FontWeight.w700,
                    color: badgeFg,
                  ),
                ),
              ),
            ],
          ),
          if (linkedProjectName != null) ...<Widget>[
            const SizedBox(height: 10),
            Align(
              alignment: Alignment.centerLeft,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: AppColors.purpleSoft,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Icon(
                      Icons.folder_special_outlined,
                      size: 14,
                      color: AppColors.indigoStart,
                    ),
                    const SizedBox(width: 5),
                    Flexible(
                      child: Text(
                        linkedProjectName!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: AppText.small,
                          fontWeight: FontWeight.w600,
                          color: AppColors.indigoStart,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
          const SizedBox(height: 14),
          Row(
            children: <Widget>[
              Expanded(
                child: _HeaderStatBox(
                  label: strings.isBengali ? 'আনুমানিক মোট' : 'Estimated',
                  value: PaisaFormatter.format(
                    list.totalEstimatedPaisa,
                    symbol: symbol,
                    locale: locale,
                  ),
                  valueColor: AppColors.textSecondary,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _HeaderStatBox(
                  label: strings.isBengali ? 'আসল খরচ' : 'Actual Total',
                  value: PaisaFormatter.format(
                    list.totalActualPaisa,
                    symbol: symbol,
                    locale: locale,
                  ),
                  valueColor: isPosted
                      ? AppColors.incomeGreen
                      : AppColors.textPrimary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: <Widget>[
              Text(
                strings.isBengali
                    ? '${PaisaFormatter.toLocalizedDigits(list.boughtCount.toString(), locale)}/${PaisaFormatter.toLocalizedDigits(list.totalItems.toString(), locale)} আইটেম কেনা হয়েছে'
                    : '${list.boughtCount}/${list.totalItems} items bought',
                style: TextStyle(
                  fontSize: AppText.label,
                  fontWeight: FontWeight.w600,
                  color: AppColors.textSecondary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          PlanningProgressBar(
            usedPercent: itemProgress,
            hasBudget: list.totalItems > 0,
            height: 7,
            overrideColor:
                isPosted ? AppColors.incomeGreen : AppColors.indigoStart,
          ),
        ],
      ),
    );
  }
}

class _HeaderStatBox extends StatelessWidget {
  const _HeaderStatBox({
    required this.label,
    required this.value,
    required this.valueColor,
  });

  final String label;
  final String value;
  final Color valueColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: AppColors.surfaceMuted,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            label,
            style: TextStyle(
              fontSize: AppText.small,
              fontWeight: FontWeight.w500,
              color: AppColors.textSecondary,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            value,
            style: TextStyle(
              fontSize: AppText.title,
              fontWeight: FontWeight.w700,
              color: valueColor,
            ),
          ),
        ],
      ),
    );
  }
}

class _PostedLockBanner extends StatelessWidget {
  const _PostedLockBanner({required this.strings});

  final AppStrings strings;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const Key('shopping_list_posted_banner'),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: AppColors.incomeSoft,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: AppColors.incomeGreen.withValues(alpha: 0.4),
        ),
      ),
      child: Row(
        children: <Widget>[
          Icon(
            Icons.verified_rounded,
            color: AppColors.incomeGreen,
            size: 20,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              strings.isBengali
                  ? 'লেজারে পোস্ট করা হয়েছে ✓ (ডাবল এন্ট্রি লকড)'
                  : 'Posted to Ledger ✓ (Double-Entry Locked)',
              style: TextStyle(
                fontSize: AppText.body,
                fontWeight: FontWeight.w700,
                color: AppColors.incomeGreen,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _CategoryBreakdownStrip extends StatelessWidget {
  const _CategoryBreakdownStrip({
    required this.totalsByCategory,
    required this.strings,
    required this.locale,
    required this.symbol,
  });

  final Map<String, int> totalsByCategory;
  final AppStrings strings;
  final AppLocale locale;
  final String symbol;

  @override
  Widget build(BuildContext context) {
    final List<MapEntry<String, int>> entries = totalsByCategory.entries.toList();
    return Container(
      key: const Key('shopping_category_breakdown'),
      padding: const EdgeInsets.all(14),
      decoration: AppTheme.elevatedCardDecoration(radius: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            strings.isBengali
                ? 'ক্যাটাগরি অনুযায়ী কেনা খরচ'
                : 'Category Breakdown',
            style: TextStyle(
              fontSize: AppText.label,
              fontWeight: FontWeight.w700,
              color: AppColors.textSecondary,
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: entries.asMap().entries.map((MapEntry<int, MapEntry<String, int>> pair) {
              final int index = pair.key;
              final MapEntry<String, int> item = pair.value;
              final CategoryVisualStyle style = planningCategoryVisual(
                item.key,
                fallbackIndex: index,
              );
              final String formatted = PaisaFormatter.format(
                item.value,
                symbol: symbol,
                locale: locale,
              );
              return Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 7,
                ),
                decoration: BoxDecoration(
                  color: style.background,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Icon(style.icon, size: 14, color: style.foreground),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        '${item.key}: $formatted',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: AppText.label,
                          fontWeight: FontWeight.w700,
                          color: style.foreground,
                        ),
                      ),
                    ),
                  ],
                ),
              );
            }).toList(),
          ),
        ],
      ),
    );
  }
}

class _ShoppingItemCard extends StatelessWidget {
  const _ShoppingItemCard({
    required this.item,
    required this.index,
    required this.isReadOnly,
    required this.isDeleting,
    required this.strings,
    required this.locale,
    required this.symbol,
    required this.onOpenPriceSheet,
    required this.onEdit,
    required this.onDelete,
  });

  final ShoppingListItem item;
  final int index;
  final bool isReadOnly;
  final bool isDeleting;
  final AppStrings strings;
  final AppLocale locale;
  final String symbol;
  final VoidCallback onOpenPriceSheet;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final CategoryVisualStyle style = planningCategoryVisual(
      item.expenseAccountName,
      fallbackIndex: index,
    );
    final bool hasActual = item.isBought && item.actualPaisa > 0;
    final String actualText = PaisaFormatter.format(
      item.actualPaisa,
      symbol: symbol,
      locale: locale,
    );
    final String estimatedText = PaisaFormatter.format(
      item.estimatedPaisa,
      symbol: symbol,
      locale: locale,
    );

    return Container(
      key: Key('shopping_item_${item.id}'),
      decoration: AppTheme.elevatedCardDecoration(radius: 18),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: isReadOnly ? null : onOpenPriceSheet,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
          child: Row(
            children: <Widget>[
              Checkbox(
                key: Key('shopping_item_checkbox_${item.id}'),
                value: item.isBought,
                activeColor: AppColors.incomeGreen,
                visualDensity: VisualDensity.compact,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(5),
                ),
                onChanged: isReadOnly ? null : (_) => onOpenPriceSheet(),
              ),
              const SizedBox(width: 4),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      item.quantityLabel.trim().isNotEmpty
                          ? '${item.itemName} · ${item.quantityLabel}'
                          : item.itemName,
                      style: TextStyle(
                        fontSize: AppText.body,
                        fontWeight: FontWeight.w600,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 5),
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: <Widget>[
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: style.background,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: <Widget>[
                              Icon(
                                iconForSubCategory(
                                  name: item.expenseAccountName,
                                  accountType: AccountType.expense,
                                ),
                                size: 13,
                                color: style.foreground,
                              ),
                              const SizedBox(width: 4),
                              Flexible(
                                child: Text(
                                  item.expenseAccountName.isNotEmpty
                                      ? item.expenseAccountName
                                      : strings.categoryLabel,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: AppText.small,
                                    fontWeight: FontWeight.w600,
                                    color: style.foreground,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (item.estimatedPaisa > 0)
                          Text(
                            '${strings.isBengali ? 'আনুমানিক' : 'Est.'} $estimatedText',
                            style: TextStyle(
                              fontSize: AppText.small,
                              color: AppColors.textSecondary,
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              if (isReadOnly)
                Text(
                  hasActual ? actualText : '—',
                  style: TextStyle(
                    fontSize: AppText.title,
                    fontWeight: FontWeight.w700,
                    color: hasActual
                        ? AppColors.incomeGreen
                        : AppColors.textSecondary,
                  ),
                )
              else
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    InkWell(
                      key: Key('shopping_item_price_button_${item.id}'),
                      borderRadius: BorderRadius.circular(999),
                      onTap: onOpenPriceSheet,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: hasActual
                              ? AppColors.incomeSoft
                              : AppColors.indigoStart.withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          hasActual
                              ? actualText
                              : (strings.isBengali ? 'দাম দিন' : 'Add Price'),
                          style: TextStyle(
                            fontSize: AppText.label,
                            fontWeight: FontWeight.w700,
                            color: hasActual
                                ? AppColors.incomeGreen
                                : AppColors.indigoStart,
                          ),
                        ),
                      ),
                    ),
                    IconButton(
                      key: Key('edit_shopping_item_${item.id}'),
                      onPressed: isDeleting ? null : onEdit,
                      tooltip: strings.isBengali ? 'এডিট' : 'Edit',
                      visualDensity: VisualDensity.compact,
                      constraints: const BoxConstraints(
                        minWidth: 34,
                        minHeight: 34,
                      ),
                      padding: const EdgeInsets.all(4),
                      icon: Icon(
                        Icons.edit_outlined,
                        size: 18,
                        color: AppColors.textSecondary,
                      ),
                    ),
                    IconButton(
                      key: Key('delete_shopping_item_${item.id}'),
                      onPressed: isDeleting ? null : onDelete,
                      tooltip: strings.isBengali ? 'মুছুন' : 'Delete',
                      visualDensity: VisualDensity.compact,
                      constraints: const BoxConstraints(
                        minWidth: 34,
                        minHeight: 34,
                      ),
                      padding: const EdgeInsets.all(4),
                      icon: isDeleting
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : Icon(
                              Icons.delete_outline_rounded,
                              size: 18,
                              color: AppColors.textSecondary,
                            ),
                    ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _BottomPostBar extends StatelessWidget {
  const _BottomPostBar({
    required this.list,
    required this.metadata,
    required this.strings,
    required this.locale,
    required this.symbol,
    required this.onPostTap,
  });

  final FamilyShoppingList list;
  final FamilyLedgerMetadata? metadata;
  final AppStrings strings;
  final AppLocale locale;
  final String symbol;
  final VoidCallback? onPostTap;

  @override
  Widget build(BuildContext context) {
    final int postableTotal = list.postableActualTotalPaisa;
    final String formattedTotal = PaisaFormatter.format(
      postableTotal,
      symbol: symbol,
      locale: locale,
    );

    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
      decoration: BoxDecoration(
        color: AppColors.cardWhite,
        border: Border(top: BorderSide(color: AppColors.borderSubtle)),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: AppColors.navyHeader.withValues(alpha: 0.06),
            blurRadius: 16,
            offset: const Offset(0, -4),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          if (!list.canPostToLedger)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                strings.isBengali
                    ? 'পোস্ট করতে কমপক্ষে একটি কেনা আইটেমের আসল দাম দিন'
                    : 'Enter an actual price on at least one bought item to post',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: AppText.small,
                  fontWeight: FontWeight.w500,
                  color: AppColors.textSecondary,
                ),
              ),
            ),
          FilledButton.icon(
            key: const Key('post_shopping_list_button'),
            onPressed: onPostTap,
            icon: const Icon(Icons.receipt_long_rounded, size: 19),
            label: Text(
              list.canPostToLedger
                  ? (strings.isBengali
                      ? 'লেজারে খরচ হিসেবে পোস্ট করুন ($formattedTotal)'
                      : 'Post to Ledger ($formattedTotal)')
                  : (strings.isBengali
                      ? 'লেজারে খরচ হিসেবে পোস্ট করুন'
                      : 'Post to Ledger'),
            ),
          ),
        ],
      ),
    );
  }
}

class _ShoppingItemSheet extends ConsumerStatefulWidget {
  const _ShoppingItemSheet({
    required this.shoppingListId,
    required this.expenseCategories,
    this.editingItem,
  });

  final String shoppingListId;
  final List<FamilyAccount> expenseCategories;
  final ShoppingListItem? editingItem;

  @override
  ConsumerState<_ShoppingItemSheet> createState() => _ShoppingItemSheetState();
}

class _ShoppingItemSheetState extends ConsumerState<_ShoppingItemSheet> {
  static const List<String> _quickQtyValues = <String>[
    '0.5',
    '1',
    '2',
    '5',
    '250',
    '500',
  ];

  late final TextEditingController _nameController;
  late final TextEditingController _qtyController;
  late final TextEditingController _estController;
  late String _selectedCategoryId;
  late MarketUnit _selectedUnit;
  List<MarketItemSuggestion> _suggestions = const <MarketItemSuggestion>[];
  bool _showSuggestions = false;
  bool _isSaving = false;
  String? _error;

  final Map<MarketUnit, GlobalKey> _unitChipKeys = <MarketUnit, GlobalKey>{
    for (final MarketUnit unit in MarketUnit.values) unit: GlobalKey(),
  };

  bool get _isEditing => widget.editingItem != null;

  @override
  void initState() {
    super.initState();
    final ShoppingListItem? editing = widget.editingItem;
    if (editing != null) {
      final AppLocale locale = ref.read(appLocaleProvider);
      _nameController = TextEditingController(text: editing.itemName);
      final ({String quantity, MarketUnit unit}) parsed =
          parseQuantityLabel(editing.quantityLabel);
      _qtyController = TextEditingController(
        text: parsed.quantity.isNotEmpty
            ? PaisaFormatter.toLocalizedDigits(parsed.quantity, locale)
            : '',
      );
      _selectedUnit = editing.quantityLabel.trim().isNotEmpty
          ? parsed.unit
          : (_matchCatalogDefaultUnit(editing.itemName) ?? MarketUnit.kg);
      _estController = TextEditingController(
        text: formatEditablePaisa(editing.estimatedPaisa),
      );
      final bool hasCategory = widget.expenseCategories.any(
        (FamilyAccount c) => c.id == editing.expenseAccountId,
      );
      _selectedCategoryId = hasCategory
          ? editing.expenseAccountId
          : (widget.expenseCategories.firstOrNull?.id ??
              editing.expenseAccountId);
    } else {
      _nameController = TextEditingController();
      _qtyController = TextEditingController();
      _estController = TextEditingController();
      _selectedUnit = MarketUnit.kg;
      _selectedCategoryId =
          _findDefaultShoppingCategoryId(widget.expenseCategories) ??
              widget.expenseCategories.firstOrNull?.id ??
              '';
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    _qtyController.dispose();
    _estController.dispose();
    super.dispose();
  }

  MarketUnit? _matchCatalogDefaultUnit(String rawName) {
    final String trimmed = rawName.trim().toLowerCase();
    if (trimmed.isEmpty) {
      return null;
    }
    for (final MarketItemSuggestion item in bangladeshiMarketCatalog) {
      if (item.bnName.toLowerCase() == trimmed ||
          item.enName.toLowerCase() == trimmed) {
        return item.defaultUnit;
      }
    }
    return null;
  }

  String? _findDefaultShoppingCategoryId(List<FamilyAccount> categories) {
    final String kachaKey = normalizeCategorySearchText('কাঁচাবাজার');
    final String legacyKey = normalizeCategorySearchText('বাজার ও খাবার');
    for (final FamilyAccount category in categories) {
      final String norm = normalizeCategorySearchText(category.name);
      if (norm.contains(kachaKey)) {
        return category.id;
      }
    }
    for (final FamilyAccount category in categories) {
      final String norm = normalizeCategorySearchText(category.name);
      if (norm.contains(legacyKey) || norm.contains('grocer')) {
        return category.id;
      }
    }
    return null;
  }

  void _onNameChanged(String value) {
    final List<MarketItemSuggestion> matches =
        searchMarketItems(value, limit: 6);
    setState(() {
      _suggestions = matches;
      _showSuggestions = matches.isNotEmpty;
      _error = null;
    });
  }

  void _clearNameInput() {
    _nameController.clear();
    setState(() {
      _suggestions = const <MarketItemSuggestion>[];
      _showSuggestions = false;
      _error = null;
    });
  }

  void _selectSuggestion(MarketItemSuggestion suggestion, AppLocale locale) {
    final String selectedName = suggestion.localizedName(locale);
    _nameController.value = TextEditingValue(
      text: selectedName,
      selection: TextSelection.collapsed(offset: selectedName.length),
    );
    final String? matchedCategoryId = smartCategoryIdForMarketSuggestion(
      suggestion,
      widget.expenseCategories,
    );
    setState(() {
      _selectedUnit = suggestion.defaultUnit;
      if (matchedCategoryId != null) {
        _selectedCategoryId = matchedCategoryId;
      }
      _suggestions = const <MarketItemSuggestion>[];
      _showSuggestions = false;
      _error = null;
    });
    _scrollUnitChipIntoView(suggestion.defaultUnit);
  }

  Future<void> _openCategoryPicker(AppLocale locale) async {
    final FamilyAccount? picked = await showGroupedCategoryPicker(
      context,
      categories: widget.expenseCategories,
      selectedCategoryId: _selectedCategoryId,
      locale: locale,
    );
    if (picked != null && mounted) {
      setState(() => _selectedCategoryId = picked.id);
    }
  }

  void _scrollUnitChipIntoView(MarketUnit unit) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      final BuildContext? chipContext = _unitChipKeys[unit]?.currentContext;
      if (chipContext != null) {
        Scrollable.ensureVisible(
          chipContext,
          alignment: 0.5,
          duration: Duration.zero,
        );
      }
    });
  }

  void _applyQuickQuantity(String rawAsciiValue, AppLocale locale) {
    final String localized =
        PaisaFormatter.toLocalizedDigits(rawAsciiValue, locale);
    _qtyController.value = TextEditingValue(
      text: localized,
      selection: TextSelection.collapsed(offset: localized.length),
    );
    setState(() => _error = null);
  }

  Future<void> _submit(AppStrings strings, AppLocale locale) async {
    if (_isSaving) {
      return;
    }
    final String name = _nameController.text.trim();
    if (name.isEmpty) {
      setState(() {
        _error = strings.isBengali
            ? 'আইটেমের নাম লিখুন'
            : 'Please enter an item name';
      });
      return;
    }

    final String rawQty = _qtyController.text.trim();
    if (rawQty.isNotEmpty) {
      final String asciiQty =
          PaisaFormatter.toLocalizedDigits(rawQty, AppLocale.en);
      final double? parsedQty = double.tryParse(asciiQty);
      if (parsedQty == null || parsedQty <= 0) {
        setState(() {
          _error = strings.isBengali
              ? 'সঠিক পরিমাণ লিখুন'
              : 'Please enter a valid quantity';
        });
        return;
      }
    }

    int estimatedPaisa = 0;
    final String estRaw = _estController.text.trim();
    if (estRaw.isNotEmpty) {
      final int? parsed = PaisaFormatter.parseToPaisa(estRaw);
      if (parsed == null) {
        setState(() {
          _error = strings.isBengali
              ? 'সঠিক আনুমানিক দাম লিখুন'
              : 'Please enter a valid estimated price';
        });
        return;
      }
      estimatedPaisa = parsed;
    }

    final String formattedQuantityLabel = formatQuantityLabel(
      quantityText: rawQty,
      unit: _selectedUnit,
      locale: locale,
    );

    setState(() {
      _isSaving = true;
      _error = null;
    });

    try {
      await ref.read(planningRepositoryProvider).upsertShoppingItem(
            shoppingListId: widget.shoppingListId,
            itemId: widget.editingItem?.id,
            itemName: name,
            quantityLabel: formattedQuantityLabel,
            expenseAccountId: _selectedCategoryId,
            estimatedPaisa: estimatedPaisa,
            actualPaisa: widget.editingItem?.actualPaisa ?? 0,
            isBought: widget.editingItem?.isBought ?? false,
          );
      invalidateAfterPlanningMutation(ref);
      if (mounted) {
        Navigator.of(context).pop();
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _isSaving = false;
          _error = mapPlanningError(error, strings);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final AppLocale locale = ref.watch(appLocaleProvider);
    final AppStrings strings = AppStrings.of(locale);
    final String symbol =
        ref.watch(currentMembershipProvider).value?.family.currencySymbol ??
            r'$';
    final String currentAsciiQty = PaisaFormatter.toLocalizedDigits(
      _qtyController.text.trim(),
      AppLocale.en,
    );

    return PlanningSheetShell(
      title: _isEditing
          ? (strings.isBengali ? 'আইটেম এডিট করুন' : 'Edit Item')
          : (strings.isBengali ? 'নতুন আইটেম যোগ করুন' : 'Add Shopping Item'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          TextField(
            key: const Key('shopping_item_name_input'),
            controller: _nameController,
            autofocus: !_isEditing,
            onChanged: _onNameChanged,
            decoration: InputDecoration(
              labelText: strings.isBengali ? 'আইটেমের নাম' : 'Item Name',
              hintText: strings.isBengali
                  ? 'লিখুন বা খুঁজুন: আলু, ইলিশ, পালং শাক...'
                  : 'Search or type: Potato, Hilsa, Spinach...',
              prefixIcon: const Icon(Icons.search_rounded, size: 20),
              suffixIcon: _nameController.text.isNotEmpty
                  ? IconButton(
                      key: const Key('clear_shopping_item_name_button'),
                      onPressed: _clearNameInput,
                      icon: const Icon(Icons.close_rounded, size: 18),
                    )
                  : null,
            ),
          ),
          if (_showSuggestions && _suggestions.isNotEmpty) ...<Widget>[
            const SizedBox(height: 8),
            Container(
              key: const Key('market_suggestion_list'),
              decoration: BoxDecoration(
                color: AppColors.cardWhite,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: AppColors.borderSubtle),
                boxShadow: <BoxShadow>[
                  BoxShadow(
                    color: AppColors.navyHeader.withValues(alpha: 0.06),
                    blurRadius: 14,
                    offset: const Offset(0, 6),
                  ),
                ],
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: _suggestions
                      .asMap()
                      .entries
                      .map((MapEntry<int, MarketItemSuggestion> entry) {
                    final int index = entry.key;
                    final MarketItemSuggestion item = entry.value;
                    final String primaryName = item.localizedName(locale);
                    final String altName = locale == AppLocale.bn
                        ? item.enName
                        : item.bnName;
                    final String groupName = item.localizedGroup(locale);

                    return Column(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        if (index > 0) const Divider(height: 1),
                        InkWell(
                          key: Key('market_suggestion_$index'),
                          onTap: () => _selectSuggestion(item, locale),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 9,
                            ),
                            child: Row(
                              children: <Widget>[
                                Icon(
                                  Icons.shopping_basket_outlined,
                                  size: 16,
                                  color: AppColors.indigoStart,
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: <Widget>[
                                      Text(
                                        primaryName,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: AppText.body,
                                          fontWeight: FontWeight.w600,
                                          color: AppColors.textPrimary,
                                        ),
                                      ),
                                      Text(
                                        '$altName · $groupName',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: AppText.small,
                                          color: AppColors.textSecondary,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 3,
                                  ),
                                  decoration: BoxDecoration(
                                    color: AppColors.transferSoft,
                                    borderRadius: BorderRadius.circular(999),
                                  ),
                                  child: Text(
                                    item.defaultUnit.label(locale),
                                    style: TextStyle(
                                      fontSize: AppText.caption,
                                      fontWeight: FontWeight.w700,
                                      color: AppColors.indigoStart,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    );
                  }).toList(),
                ),
              ),
            ),
          ],
          const SizedBox(height: 12),
          Row(
            children: <Widget>[
              Expanded(
                child: TextField(
                  key: const Key('shopping_item_qty_input'),
                  controller: _qtyController,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  inputFormatters: <TextInputFormatter>[
                    FilteringTextInputFormatter.allow(RegExp(r'[0-9০-৯.]')),
                  ],
                  onChanged: (_) => setState(() => _error = null),
                  decoration: InputDecoration(
                    labelText: strings.isBengali ? 'পরিমাণ' : 'Quantity',
                    hintText: strings.isBengali
                        ? 'যেমন: ১, ২, ২৫০'
                        : 'e.g. 1, 2, 250',
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: TextField(
                  key: const Key('shopping_item_estimated_input'),
                  controller: _estController,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(
                    suffixIcon: CalculatorButton(controller: _estController),
                    labelText:
                        strings.isBengali ? 'আনুমানিক দাম' : 'Estimated',
                    prefixText: '$symbol ',
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: _quickQtyValues.map((String val) {
                final bool selected = currentAsciiQty == val;
                final String chipLabel =
                    PaisaFormatter.toLocalizedDigits(val, locale);
                return Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(
                    key: Key('qty_chip_$val'),
                    label: Text(chipLabel),
                    selected: selected,
                    showCheckmark: false,
                    selectedColor: AppColors.transferSoft,
                    visualDensity: VisualDensity.compact,
                    labelStyle: TextStyle(
                      fontSize: AppText.small,
                      fontWeight: FontWeight.w600,
                      color: selected
                          ? AppColors.indigoStart
                          : AppColors.textPrimary,
                    ),
                    onSelected: (_) => _applyQuickQuantity(val, locale),
                  ),
                );
              }).toList(),
            ),
          ),
          const SizedBox(height: 12),
          Text(
            strings.isBengali ? 'একক (ইউনিট)' : 'Unit',
            style: TextStyle(
              fontSize: AppText.label,
              fontWeight: FontWeight.w600,
              color: AppColors.textSecondary,
            ),
          ),
          const SizedBox(height: 6),
          SingleChildScrollView(
            key: const Key('shopping_item_unit_picker'),
            scrollDirection: Axis.horizontal,
            child: Row(
              children: MarketUnit.values.map((MarketUnit unit) {
                final bool selected = unit == _selectedUnit;
                return KeyedSubtree(
                  key: _unitChipKeys[unit],
                  child: Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      key: Key('unit_chip_${unit.name}'),
                      label: Text(unit.label(locale)),
                      selected: selected,
                      selectedColor: AppColors.brandFill,
                      checkmarkColor: Colors.white,
                      labelStyle: TextStyle(
                        fontSize: AppText.label,
                        fontWeight: FontWeight.w600,
                        color: selected ? Colors.white : AppColors.textPrimary,
                      ),
                      onSelected: (_) => setState(() => _selectedUnit = unit),
                    ),
                  ),
                );
              }).toList(),
            ),
          ),
          const SizedBox(height: 14),
          Text(
            strings.categoryLabel,
            style: TextStyle(
              fontSize: AppText.label,
              fontWeight: FontWeight.w600,
              color: AppColors.textSecondary,
            ),
          ),
          const SizedBox(height: 8),
          GroupedCategorySelectorField(
            key: const Key('shopping_item_category_picker'),
            selectedCategory: widget.expenseCategories
                .where((FamilyAccount c) => c.id == _selectedCategoryId)
                .firstOrNull,
            locale: locale,
            onTap: () => _openCategoryPicker(locale),
          ),
          if (_error != null) ...<Widget>[
            const SizedBox(height: 12),
            PlanningInlineErrorBanner(message: _error!),
          ],
          const SizedBox(height: 16),
          FilledButton(
            key: const Key('save_shopping_item_button'),
            onPressed: _isSaving ? null : () => _submit(strings, locale),
            child: _isSaving
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : Text(strings.save),
          ),
        ],
      ),
    );
  }
}

class _QuickItemPriceSheet extends ConsumerStatefulWidget {
  const _QuickItemPriceSheet({
    required this.shoppingListId,
    required this.item,
    required this.expenseCategories,
  });

  final String shoppingListId;
  final ShoppingListItem item;
  final List<FamilyAccount> expenseCategories;

  @override
  ConsumerState<_QuickItemPriceSheet> createState() =>
      _QuickItemPriceSheetState();
}

class _QuickItemPriceSheetState extends ConsumerState<_QuickItemPriceSheet> {
  late final TextEditingController _priceController;
  late String _selectedCategoryId;
  bool _isSaving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final int initialPaisa = widget.item.actualPaisa > 0
        ? widget.item.actualPaisa
        : widget.item.estimatedPaisa;
    _priceController = TextEditingController(
      text: formatEditablePaisa(initialPaisa),
    );
    final bool hasMatching = widget.expenseCategories.any(
      (FamilyAccount c) => c.id == widget.item.expenseAccountId,
    );
    _selectedCategoryId = hasMatching
        ? widget.item.expenseAccountId
        : (widget.expenseCategories.firstOrNull?.id ??
            widget.item.expenseAccountId);
  }

  @override
  void dispose() {
    _priceController.dispose();
    super.dispose();
  }

  Future<void> _save({
    required bool isBought,
    required AppStrings strings,
  }) async {
    if (_isSaving) {
      return;
    }

    int actualPaisa = 0;
    if (isBought) {
      final String raw = _priceController.text.trim();
      final int? parsed = raw.isEmpty ? 0 : PaisaFormatter.parseToPaisa(raw);
      if (parsed == null || parsed < 0) {
        setState(() {
          _error = strings.isBengali
              ? 'সঠিক আসল দাম লিখুন'
              : 'Please enter a valid actual price';
        });
        return;
      }
      actualPaisa = parsed;
    }

    setState(() {
      _isSaving = true;
      _error = null;
    });

    try {
      await ref.read(planningRepositoryProvider).upsertShoppingItem(
            shoppingListId: widget.shoppingListId,
            itemId: widget.item.id,
            itemName: widget.item.itemName,
            quantityLabel: widget.item.quantityLabel,
            expenseAccountId: _selectedCategoryId,
            estimatedPaisa: widget.item.estimatedPaisa,
            actualPaisa: actualPaisa,
            isBought: isBought,
          );
      invalidateAfterPlanningMutation(ref);
      if (mounted) {
        Navigator.of(context).pop();
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _isSaving = false;
          _error = mapPlanningError(error, strings);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final AppLocale locale = ref.watch(appLocaleProvider);
    final AppStrings strings = AppStrings.of(locale);
    final String symbol =
        ref.watch(currentMembershipProvider).value?.family.currencySymbol ??
            r'$';

    final PricePoint? last = lastPriceOf(
      widget.item,
      ref.watch(shoppingListsProvider).value ?? const <FamilyShoppingList>[],
      exceptListId: widget.shoppingListId,
    );

    return PlanningSheetShell(
      title: strings.isBengali ? 'দাম ইনপুট' : 'Enter Actual Price',
      subtitle: widget.item.quantityLabel.trim().isNotEmpty
          ? '${widget.item.itemName} · ${widget.item.quantityLabel}'
          : widget.item.itemName,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          TextField(
            key: const Key('shopping_actual_price_input'),
            controller: _priceController,
            autofocus: true,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            style: TextStyle(
              fontSize: AppText.heading,
              fontWeight: FontWeight.w700,
              color: AppColors.textPrimary,
            ),
            decoration: InputDecoration(
              suffixIcon: CalculatorButton(controller: _priceController),
              labelText: strings.isBengali ? 'আসল দাম' : 'Actual Price',
              prefixText: '$symbol ',
              hintText: PaisaFormatter.toLocalizedDigits('0', locale),
            ),
          ),
          if (last != null) ...<Widget>[
            const SizedBox(height: 8),
            Text(
              '${strings.isBengali ? 'আগেরবার' : 'Last time'} '
              '${PaisaFormatter.format(last.unitPaisa, symbol: symbol, locale: locale)}'
              '/${last.unit.label(locale)} (${formatDueDate(last.date, strings)})',
              key: const Key('shopping_last_price'),
              style: TextStyle(
                fontSize: AppText.label,
                fontWeight: FontWeight.w600,
                color: AppColors.textSecondary,
              ),
            ),
          ],
          if (widget.expenseCategories.isNotEmpty) ...<Widget>[
            const SizedBox(height: 14),
            Text(
              strings.categoryLabel,
              style: TextStyle(
                fontSize: AppText.label,
                fontWeight: FontWeight.w600,
                color: AppColors.textSecondary,
              ),
            ),
            const SizedBox(height: 8),
            GroupedCategorySelectorField(
              key: const Key('shopping_price_category_picker'),
              selectedCategory: widget.expenseCategories
                  .where((FamilyAccount c) => c.id == _selectedCategoryId)
                  .firstOrNull,
              locale: locale,
              onTap: () async {
                final FamilyAccount? picked = await showGroupedCategoryPicker(
                  context,
                  categories: widget.expenseCategories,
                  selectedCategoryId: _selectedCategoryId,
                  locale: locale,
                );
                if (picked != null && mounted) {
                  setState(() => _selectedCategoryId = picked.id);
                }
              },
            ),
          ],
          if (_error != null) ...<Widget>[
            const SizedBox(height: 12),
            PlanningInlineErrorBanner(message: _error!),
          ],
          const SizedBox(height: 16),
          FilledButton(
            key: const Key('save_shopping_price_button'),
            onPressed: _isSaving
                ? null
                : () => _save(isBought: true, strings: strings),
            child: _isSaving
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : Text(
                    strings.isBengali
                        ? 'কেনা হিসেবে সেভ করুন ✓'
                        : 'Save as Bought ✓',
                  ),
          ),
          if (widget.item.isBought) ...<Widget>[
            const SizedBox(height: 8),
            TextButton(
              onPressed: _isSaving
                  ? null
                  : () => _save(isBought: false, strings: strings),
              child: Text(
                strings.isBengali
                    ? 'অকেনা হিসেবে রাখুন'
                    : 'Mark as Not Bought',
                style: TextStyle(color: AppColors.textSecondary),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _PostShoppingListSheet extends ConsumerStatefulWidget {
  const _PostShoppingListSheet({
    required this.list,
    required this.metadata,
    required this.membership,
  });

  final FamilyShoppingList list;
  final FamilyLedgerMetadata metadata;
  final ActiveFamilyContext membership;

  @override
  ConsumerState<_PostShoppingListSheet> createState() =>
      _PostShoppingListSheetState();
}

class _PostShoppingListSheetState
    extends ConsumerState<_PostShoppingListSheet> {
  static const Uuid _uuid = Uuid();

  final SplitPaymentController _splitController = SplitPaymentController();
  late final String _clientTxId;
  late DateTime _entryDate;
  String? _fromAccountId;
  String? _attributedMemberId;
  bool _isSubmitting = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _splitController.addListener(_onSplitChanged);
    _clientTxId = _uuid.v4();
    _entryDate = _initialUnlockedDate(
      preferred: widget.list.shoppingDate,
      maxLockedMonthEnd: widget.metadata.maxLockedMonthEnd,
    );
    _attributedMemberId = widget.membership.member.id;

    final List<FamilyAccount> fundingAccounts = allowedShoppingFundingAccounts(
      widget.metadata.accounts,
      widget.membership.member,
    );
    _fromAccountId =
        _pickDefaultAccount(fundingAccounts, widget.membership.member)?.id;
  }

  @override
  void dispose() {
    _splitController.removeListener(_onSplitChanged);
    _splitController.dispose();
    super.dispose();
  }

  void _onSplitChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  DateTime _initialUnlockedDate({
    required DateTime preferred,
    required DateTime? maxLockedMonthEnd,
  }) {
    if (maxLockedMonthEnd == null) {
      return preferred;
    }
    final DateTime lockDay = DateTime(
      maxLockedMonthEnd.year,
      maxLockedMonthEnd.month,
      maxLockedMonthEnd.day,
    );
    final DateTime prefDay = DateTime(
      preferred.year,
      preferred.month,
      preferred.day,
    );
    if (prefDay.isAfter(lockDay)) {
      return preferred;
    }
    final DateTime now = DateTime.now();
    final DateTime nowDay = DateTime(now.year, now.month, now.day);
    if (nowDay.isAfter(lockDay)) {
      return now;
    }
    return DateTime(lockDay.year, lockDay.month, lockDay.day + 1);
  }

  FamilyAccount? _pickDefaultAccount(
    List<FamilyAccount> candidates,
    FamilyMember me,
  ) {
    for (final FamilyAccount a in candidates) {
      if (a.subtype == AccountSubtype.cash && a.ownerMemberId == me.id) {
        return a;
      }
    }
    for (final FamilyAccount a in candidates) {
      if (a.ownerMemberId == me.id && a.isLiquid) {
        return a;
      }
    }
    return candidates.firstOrNull;
  }

  Future<void> _pickDate(AppStrings strings) async {
    final DateTime now = DateTime.now();
    final DateTime? maxLocked = widget.metadata.maxLockedMonthEnd;
    final DateTime firstDate = maxLocked != null
        ? DateTime(maxLocked.year, maxLocked.month, maxLocked.day + 1)
        : DateTime(2020, 1, 1);
    final DateTime effectiveFirst =
        firstDate.isAfter(now) ? now : firstDate;
    final DateTime initial =
        _entryDate.isBefore(effectiveFirst) ? effectiveFirst : _entryDate;

    final DateTime? picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: effectiveFirst,
      lastDate: DateTime(now.year + 2, 12, 31),
      helpText: strings.dateLabel,
    );
    if (picked != null && mounted) {
      setState(() {
        _entryDate = picked;
        _error = null;
      });
    }
  }

  Future<bool> _confirmNegativeBalance(AppStrings strings) async {
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) {
        return AlertDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(22),
          ),
          title: Text(strings.negativeBalanceWarningTitle),
          content: Text(strings.negativeBalanceWarningBody),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: Text(strings.cancel),
            ),
            FilledButton(
              style: FilledButton.styleFrom(minimumSize: const Size(96, 42)),
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: Text(strings.confirm),
            ),
          ],
        );
      },
    );
    return confirmed ?? false;
  }

  Future<void> _submit(
    AppStrings strings,
    List<FamilyAccount> fundingAccounts,
  ) async {
    if (_isSubmitting) {
      return;
    }

    final int totalPaisa = widget.list.postableActualTotalPaisa;
    final bool useSplit = _splitController.isEnabled;
    List<FundingSplitInput>? splitInputs;
    String effectiveFromAccountId;

    if (useSplit) {
      final ({List<FundingSplitInput>? splits, String? error}) splitResult =
          _splitController.validate(
        totalPaisa: totalPaisa,
        strings: strings,
      );
      if (splitResult.error != null || splitResult.splits == null) {
        setState(() => _error = splitResult.error);
        return;
      }
      splitInputs = splitResult.splits;
      effectiveFromAccountId = splitInputs!.first.accountId;
    } else {
      final FamilyAccount? selectedAccount = fundingAccounts
          .where((FamilyAccount a) => a.id == _fromAccountId)
          .firstOrNull;

      if (selectedAccount == null) {
        setState(() {
          _error = strings.isBengali
              ? 'অনুগ্রহ করে খরচের অ্যাকাউন্ট নির্বাচন করুন'
              : 'Please select a funding account';
        });
        return;
      }
      effectiveFromAccountId = selectedAccount.id;
    }

    if (widget.metadata.maxLockedMonthEnd != null) {
      final DateTime entryDay =
          DateTime(_entryDate.year, _entryDate.month, _entryDate.day);
      final DateTime lockDay = DateTime(
        widget.metadata.maxLockedMonthEnd!.year,
        widget.metadata.maxLockedMonthEnd!.month,
        widget.metadata.maxLockedMonthEnd!.day,
      );
      if (!entryDay.isAfter(lockDay)) {
        setState(() {
          _error = strings.isBengali
              ? 'নির্বাচিত তারিখটি লক করা মাসের মধ্যে পড়েছে'
              : 'The selected date falls inside a locked month';
        });
        return;
      }
    }

    bool hasNegativeWarning = false;
    if (useSplit && splitInputs != null) {
      for (final FundingSplitInput split in splitInputs) {
        final FamilyAccount? acc = fundingAccounts
            .where((FamilyAccount a) => a.id == split.accountId)
            .firstOrNull;
        if (acc != null && willCauseNegativeBalance(acc, split.amountPaisa)) {
          hasNegativeWarning = true;
          break;
        }
      }
    } else {
      final FamilyAccount? selectedAccount = fundingAccounts
          .where((FamilyAccount a) => a.id == effectiveFromAccountId)
          .firstOrNull;
      hasNegativeWarning = selectedAccount != null &&
          willCauseNegativeBalance(selectedAccount, totalPaisa);
    }

    if (hasNegativeWarning) {
      final bool proceed = await _confirmNegativeBalance(strings);
      if (!proceed || !mounted) {
        return;
      }
    }

    setState(() {
      _isSubmitting = true;
      _error = null;
    });

    try {
      await ref.read(planningRepositoryProvider).postShoppingListToLedger(
            shoppingListId: widget.list.id,
            clientTxId: _clientTxId,
            fromAccountId: effectiveFromAccountId,
            entryDate: _entryDate,
            attributedMemberId: widget.membership.member.isHead
                ? (_attributedMemberId ?? widget.membership.member.id)
                : null,
            fundingSplits: splitInputs,
          );
      invalidateAfterPlanningMutation(ref, includeLedger: true);
      if (mounted) {
        Navigator.of(context).pop();
        showPlanningSnackBar(
          context,
          strings.isBengali
              ? 'বাজারের খরচ সফলভাবে লেজারে পোস্ট হয়েছে ✓'
              : 'Shopping list posted to ledger ✓',
        );
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _isSubmitting = false;
          _error = mapPlanningError(error, strings);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final AppLocale locale = ref.watch(appLocaleProvider);
    final AppStrings strings = AppStrings.of(locale);
    final String symbol = widget.membership.family.currencySymbol;
    final FamilyMember me = widget.membership.member;

    final List<FamilyAccount> fundingAccounts = allowedShoppingFundingAccounts(
      widget.metadata.accounts,
      me,
    );
    final Map<String, int> breakdown = widget.list.boughtTotalsByCategoryName;
    final int totalPaisa = widget.list.postableActualTotalPaisa;

    final List<FamilyMember> activeMembers = widget.metadata.members
        .where((FamilyMember m) => m.isActive)
        .toList();

    return PlanningSheetShell(
      title: strings.isBengali
          ? 'লেজারে পোস্ট নিশ্চিত করুন'
          : 'Confirm Ledger Posting',
      subtitle: widget.list.title,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: AppColors.surfaceMuted,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: AppColors.borderSubtle),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Text(
                  strings.isBengali
                      ? 'ক্যাটাগরি অনুযায়ী ডেবিট (Dr)'
                      : 'Category Breakdown (Dr)',
                  style: TextStyle(
                    fontSize: AppText.small,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textSecondary,
                  ),
                ),
                const SizedBox(height: 8),
                ...breakdown.entries.map((MapEntry<String, int> entry) {
                  final Color catColor = colorForSubCategory(
                    name: entry.key,
                    accountType: AccountType.expense,
                  );
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Row(
                      children: <Widget>[
                        Icon(
                          iconForSubCategory(
                            name: entry.key,
                            accountType: AccountType.expense,
                          ),
                          size: 15,
                          color: catColor,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            entry.key,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: AppText.body,
                              fontWeight: FontWeight.w600,
                              color: AppColors.textPrimary,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          PaisaFormatter.format(
                            entry.value,
                            symbol: symbol,
                            locale: locale,
                          ),
                          style: TextStyle(
                            fontSize: AppText.body,
                            fontWeight: FontWeight.w700,
                            color: AppColors.textPrimary,
                          ),
                        ),
                      ],
                    ),
                  );
                }),
                const Divider(height: 16),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: <Widget>[
                    Text(
                      strings.isBengali ? 'মোট পোস্ট অঙ্ক' : 'Total Posted',
                      style: TextStyle(
                        fontSize: AppText.body,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    Text(
                      PaisaFormatter.format(
                        totalPaisa,
                        symbol: symbol,
                        locale: locale,
                      ),
                      style: TextStyle(
                        fontSize: AppText.title,
                        fontWeight: FontWeight.w700,
                        color: AppColors.indigoStart,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  strings.fromAccountLabel,
                  style: TextStyle(
                    fontSize: AppText.label,
                    fontWeight: FontWeight.w600,
                    color: AppColors.textSecondary,
                  ),
                ),
              ),
              if (fundingAccounts.length >= 2)
                SplitPaymentToggleButton(
                  isSplitEnabled: _splitController.isEnabled,
                  strings: strings,
                  onToggle: () {
                    setState(() {
                      _error = null;
                      if (_splitController.isEnabled) {
                        _fromAccountId =
                            _splitController.disable() ?? _fromAccountId;
                      } else {
                        _splitController.enable(
                          accounts: fundingAccounts,
                          primaryAccountId: _fromAccountId,
                          totalPaisa: totalPaisa,
                        );
                      }
                    });
                  },
                ),
            ],
          ),
          const SizedBox(height: 8),
          if (fundingAccounts.isEmpty)
            Text(
              strings.isBengali
                  ? 'কোনো অনুমোদিত ফান্ডিং অ্যাকাউন্ট পাওয়া যায়নি'
                  : 'No permitted funding accounts available',
              style: TextStyle(
                fontSize: AppText.label,
                color: AppColors.expenseRed,
              ),
            )
          else if (_splitController.isEnabled)
            SplitPaymentEditor(
              controller: _splitController,
              accounts: fundingAccounts,
              totalPaisa: totalPaisa,
              strings: strings,
              locale: locale,
              symbol: symbol,
              enabled: !_isSubmitting,
            )
          else
            Wrap(
              key: const Key('post_shopping_funding_picker'),
              spacing: 8,
              runSpacing: 8,
              children: fundingAccounts.map((FamilyAccount acc) {
                final bool selected = acc.id == _fromAccountId;
                final String balance = PaisaFormatter.format(
                  acc.balancePaisa,
                  symbol: symbol,
                  locale: locale,
                );
                return ChoiceChip(
                  key: Key('post_funding_account_${acc.id}'),
                  label: Text('${acc.name} · $balance'),
                  selected: selected,
                  selectedColor: AppColors.brandFill,
                  labelStyle: TextStyle(
                    fontSize: AppText.label,
                    fontWeight: FontWeight.w600,
                    color: selected ? Colors.white : AppColors.textPrimary,
                  ),
                  onSelected: (_) => setState(() => _fromAccountId = acc.id),
                );
              }).toList(),
            ),
          const SizedBox(height: 14),
          OutlinedButton.icon(
            key: const Key('post_shopping_date_button'),
            onPressed: () => _pickDate(strings),
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(double.infinity, 46),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ),
            icon: const Icon(Icons.calendar_today_rounded, size: 17),
            label: Text(
              '${strings.dateLabel}: ${formatPlanningDate(_entryDate, strings, locale)}',
            ),
          ),
          if (me.isHead && activeMembers.isNotEmpty) ...<Widget>[
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              initialValue: activeMembers.any(
                (FamilyMember m) => m.id == _attributedMemberId,
              )
                  ? _attributedMemberId
                  : activeMembers.first.id,
              decoration: InputDecoration(
                labelText: strings.attributedToLabel,
                prefixIcon: const Icon(Icons.person_outline_rounded, size: 18),
              ),
              items: activeMembers
                  .map(
                    (FamilyMember member) => DropdownMenuItem<String>(
                      value: member.id,
                      child: Text(member.displayName),
                    ),
                  )
                  .toList(),
              onChanged: (String? value) {
                if (value != null) {
                  setState(() => _attributedMemberId = value);
                }
              },
            ),
          ],
          if (_error != null) ...<Widget>[
            const SizedBox(height: 12),
            PlanningInlineErrorBanner(message: _error!),
          ],
          const SizedBox(height: 16),
          FilledButton(
            key: const Key('confirm_post_shopping_list_button'),
            onPressed: (_isSubmitting || fundingAccounts.isEmpty)
                ? null
                : () => _submit(strings, fundingAccounts),
            child: _isSubmitting
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : Text(
                    strings.isBengali
                        ? 'নিশ্চিত করে লেজারে পোস্ট করুন'
                        : 'Confirm & Post to Ledger',
                  ),
          ),
        ],
      ),
    );
  }
}
