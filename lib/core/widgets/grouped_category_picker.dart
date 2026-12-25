import 'dart:ui';

import 'package:material_ui/material_ui.dart';

import '../l10n/app_strings.dart';
import '../models/accounting_models.dart';
import '../money/paisa_formatter.dart';
import '../theme/app_theme.dart';
import 'category_icon_resolver.dart';

export 'category_icon_resolver.dart';

/// Grouped bucket of [FamilyAccount] categories for hierarchical pickers and
/// category managers.
class CategoryGroupSection {
  const CategoryGroupSection({
    required this.key,
    required this.rawGroup,
    required this.displayTitle,
    required this.items,
  });

  final String key;
  final String? rawGroup;
  final String displayTitle;
  final List<FamilyAccount> items;
}

/// Groups [categories] in standard group order (13 expense groups or 7 income
/// groups depending on [accountType] / inferred category type), followed by
/// custom groups and ungrouped categories at the end.
List<CategoryGroupSection> groupCategoriesByGroup(
  List<FamilyAccount> categories,
  AppLocale locale, {
  AccountType? accountType,
}) {
  final AccountType effectiveType = accountType ??
      (categories.isNotEmpty
          ? categories.first.accountType
          : AccountType.expense);
  final List<String> standardGroups = effectiveType == AccountType.income
      ? standardIncomeCategoryGroups
      : standardExpenseCategoryGroups;

  final Map<String, List<FamilyAccount>> buckets = <String, List<FamilyAccount>>{};
  final Map<String, String?> rawTitles = <String, String?>{};

  for (final FamilyAccount cat in categories) {
    final String? canonical = canonicalizeCategoryGroup(cat.categoryGroup);
    final String key =
        canonical == null ? '' : normalizeCategorySearchText(canonical);
    buckets.putIfAbsent(key, () => <FamilyAccount>[]).add(cat);
    rawTitles.putIfAbsent(key, () => canonical);
  }

  final List<CategoryGroupSection> sections = <CategoryGroupSection>[];
  final Set<String> consumedKeys = <String>{};

  for (final String standardGroup in standardGroups) {
    final String key = normalizeCategorySearchText(standardGroup);
    final List<FamilyAccount>? items = buckets[key];
    if (items != null && items.isNotEmpty) {
      consumedKeys.add(key);
      sections.add(
        CategoryGroupSection(
          key: key,
          rawGroup: standardGroup,
          displayTitle: standardGroup,
          items: items,
        ),
      );
    }
  }

  for (final MapEntry<String, List<FamilyAccount>> entry in buckets.entries) {
    if (entry.key.isEmpty || consumedKeys.contains(entry.key)) {
      continue;
    }
    final String title = rawTitles[entry.key] ?? entry.key;
    sections.add(
      CategoryGroupSection(
        key: entry.key,
        rawGroup: title,
        displayTitle: title,
        items: entry.value,
      ),
    );
  }

  final List<FamilyAccount>? ungrouped = buckets[''];
  if (ungrouped != null && ungrouped.isNotEmpty) {
    sections.add(
      CategoryGroupSection(
        key: '',
        rawGroup: null,
        displayTitle:
            locale == AppLocale.bn ? 'অন্যান্য ক্যাটাগরি' : 'Other Categories',
        items: ungrouped,
      ),
    );
  }

  return sections;
}

List<FamilyAccount> _selectQuickPickCategories(
  List<FamilyAccount> categories, {
  required List<String> popularKeywords,
  required int maxCount,
}) {
  if (categories.isEmpty || maxCount <= 0) {
    return const <FamilyAccount>[];
  }

  final List<FamilyAccount> picked = <FamilyAccount>[];
  final Set<String> pickedIds = <String>{};

  for (final String keyword in popularKeywords) {
    if (picked.length >= maxCount) {
      break;
    }
    final String normalizedKeyword = normalizeCategorySearchText(keyword);
    for (final FamilyAccount cat in categories) {
      if (pickedIds.contains(cat.id)) {
        continue;
      }
      if (normalizeCategorySearchText(cat.name).contains(normalizedKeyword)) {
        picked.add(cat);
        pickedIds.add(cat.id);
        break;
      }
    }
  }

  for (final FamilyAccount cat in categories) {
    if (picked.length >= maxCount) {
      break;
    }
    if (pickedIds.add(cat.id)) {
      picked.add(cat);
    }
  }

  return picked;
}

/// Selects up to [maxCount] quick-pick expense sub-categories, prioritizing
/// popular everyday Bangladeshi categories before filling from [categories].
List<FamilyAccount> selectQuickPickExpenseCategories(
  List<FamilyAccount> categories, {
  int maxCount = 6,
}) {
  const List<String> popularKeywords = <String>[
    'কাঁচাবাজার',
    'মুদি বাজার',
    'দৈনন্দিন যাতায়াত',
    'বিদ্যুৎ বিল',
    'ওষুধ ও ফার্মেসি',
    'নাশতা',
  ];
  return _selectQuickPickCategories(
    categories,
    popularKeywords: popularKeywords,
    maxCount: maxCount,
  );
}

/// Selects up to [maxCount] quick-pick income sub-categories, prioritizing
/// everyday Bangladeshi income categories (and legacy `বেতন`/`ব্যবসা` fallbacks).
List<FamilyAccount> selectQuickPickIncomeCategories(
  List<FamilyAccount> incomeCategories, {
  int maxCount = 6,
}) {
  const List<String> popularKeywords = <String>[
    'মূল মাসিক বেতন',
    'ফ্রিল্যান্সিং প্রজেক্ট',
    'খুচরা বা পাইকারি',
    'বাসা বা ফ্ল্যাট ভাড়া',
    'উৎসব বোনাস',
    'ক্যাশব্যাক',
    'বেতন',
    'ব্যবসা',
  ];
  return _selectQuickPickCategories(
    incomeCategories,
    popularKeywords: popularKeywords,
    maxCount: maxCount,
  );
}

/// Rounded selector card showing the currently selected Category Group and
/// Sub-category with pastel group icon and dropdown chevron.
class GroupedCategorySelectorField extends StatelessWidget {
  const GroupedCategorySelectorField({
    super.key,
    required this.selectedCategory,
    required this.locale,
    this.accountType,
    this.onTap,
    this.placeholder,
  });

  final FamilyAccount? selectedCategory;
  final AppLocale locale;
  final AccountType? accountType;
  final VoidCallback? onTap;
  final String? placeholder;

  @override
  Widget build(BuildContext context) {
    final FamilyAccount? selected = selectedCategory;
    final String? group = canonicalizeCategoryGroup(selected?.categoryGroup);
    final AccountType effectiveType =
        accountType ?? selected?.accountType ?? AccountType.expense;
    final IconData icon = selected != null
        ? iconForSubCategory(
            name: selected.name,
            group: group,
            accountType: selected.accountType,
          )
        : iconForCategoryGroup(group);
    final Color badgeColor = selected != null
        ? colorForSubCategory(
            name: selected.name,
            group: group,
            accountType: selected.accountType,
          )
        : colorForCategoryGroup(group);

    final String groupLabel = group ??
        (effectiveType == AccountType.income
            ? (locale == AppLocale.bn ? 'আয়ের ক্যাটাগরি' : 'Income Category')
            : (locale == AppLocale.bn ? 'খরচের ক্যাটাগরি' : 'Expense Category'));
    final String subCategoryLabel = selected?.name ??
        placeholder ??
        (locale == AppLocale.bn ? 'ক্যাটাগরি নির্বাচন করুন' : 'Select category');

    return Material(
      color: AppColors.surfaceMuted,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: AppColors.borderSubtle),
          ),
          child: Row(
            children: <Widget>[
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: badgeColor.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(9),
                ),
                child: Icon(icon, color: badgeColor, size: 17),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Text(
                      groupLabel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: AppText.small,
                        fontWeight: FontWeight.w500,
                        color: AppColors.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subCategoryLabel,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: AppText.title,
                        fontWeight: FontWeight.w700,
                        color: selectedCategory != null
                            ? AppColors.textPrimary
                            : AppColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Icon(
                Icons.keyboard_arrow_down_rounded,
                color: AppColors.textSecondary,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Opens a rounded modal bottom sheet (`82%` max height) with instant search
/// and collapsible Category Group cards for selecting an expense or income
/// sub-category.
Future<FamilyAccount?> showGroupedCategoryPicker(
  BuildContext context, {
  required List<FamilyAccount> categories,
  String? selectedCategoryId,
  required AppLocale locale,
  AccountType? accountType,
}) {
  return showModalBottomSheet<FamilyAccount>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    barrierColor: AppColors.scrim.withValues(alpha: 0.28),
    builder: (BuildContext sheetContext) {
      return Stack(
        children: <Widget>[
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => Navigator.of(sheetContext).pop(),
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 6, sigmaY: 6),
                child: const ColoredBox(color: Colors.transparent),
              ),
            ),
          ),
          Align(
            alignment: Alignment.bottomCenter,
            child: _GroupedCategoryPickerSheet(
              categories: categories,
              selectedCategoryId: selectedCategoryId,
              locale: locale,
              accountType: accountType,
            ),
          ),
        ],
      );
    },
  );
}

class _GroupedCategoryPickerSheet extends StatefulWidget {
  const _GroupedCategoryPickerSheet({
    required this.categories,
    required this.selectedCategoryId,
    required this.locale,
    this.accountType,
  });

  final List<FamilyAccount> categories;
  final String? selectedCategoryId;
  final AppLocale locale;
  final AccountType? accountType;

  @override
  State<_GroupedCategoryPickerSheet> createState() =>
      _GroupedCategoryPickerSheetState();
}

class _GroupedCategoryPickerSheetState
    extends State<_GroupedCategoryPickerSheet> {
  late final TextEditingController _searchController;
  late final AccountType _effectiveAccountType;
  late final List<CategoryGroupSection> _sections;
  late final Set<String> _expandedGroups;
  String _searchQuery = '';

  @override
  void initState() {
    super.initState();
    _searchController = TextEditingController();
    _effectiveAccountType = widget.accountType ??
        widget.categories.firstOrNull?.accountType ??
        AccountType.expense;
    _sections = groupCategoriesByGroup(
      widget.categories,
      widget.locale,
      accountType: _effectiveAccountType,
    );
    _expandedGroups = <String>{};

    final String? selectedId = widget.selectedCategoryId;
    if (selectedId != null && selectedId.isNotEmpty) {
      for (final CategoryGroupSection section in _sections) {
        if (section.items.any((FamilyAccount c) => c.id == selectedId)) {
          _expandedGroups.add(section.key);
          break;
        }
      }
    }
    if (_expandedGroups.isEmpty && _sections.isNotEmpty) {
      _expandedGroups.add(_sections.first.key);
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  void _toggleGroup(String key) {
    setState(() {
      if (!_expandedGroups.add(key)) {
        _expandedGroups.remove(key);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final double maxHeight = MediaQuery.sizeOf(context).height * 0.82;
    final double viewInsetsBottom = MediaQuery.viewInsetsOf(context).bottom;
    final String normalizedQuery = normalizeCategorySearchText(_searchQuery);
    final bool isSearching = normalizedQuery.isNotEmpty;

    final List<FamilyAccount> searchResults = isSearching
        ? widget.categories.where((FamilyAccount cat) {
            final String nameNorm = normalizeCategorySearchText(cat.name);
            final String groupNorm =
                normalizeCategorySearchText(cat.categoryGroup ?? '');
            return nameNorm.contains(normalizedQuery) ||
                groupNorm.contains(normalizedQuery);
          }).toList()
        : const <FamilyAccount>[];

    return Material(
      color: Colors.transparent,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: Container(
          decoration: BoxDecoration(
            color: AppColors.cardWhite,
            borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
          ),
          padding: EdgeInsets.only(bottom: viewInsetsBottom),
          child: SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Padding(
                  padding: const EdgeInsets.only(top: 10, bottom: 6),
                  child: Center(
                    child: Container(
                      width: 40,
                      height: 4,
                      decoration: BoxDecoration(
                        color: AppColors.borderSubtle,
                        borderRadius: BorderRadius.circular(999),
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 2, 12, 10),
                  child: Row(
                    children: <Widget>[
                      Expanded(
                        child: Text(
                          _effectiveAccountType == AccountType.income
                              ? (widget.locale == AppLocale.bn
                                  ? 'আয়ের ক্যাটাগরি নির্বাচন'
                                  : 'Select Income Category')
                              : (widget.locale == AppLocale.bn
                                  ? 'খরচের ক্যাটাগরি নির্বাচন'
                                  : 'Select Expense Category'),
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                      ),
                      IconButton(
                        onPressed: () => Navigator.of(context).pop(),
                        icon: const Icon(Icons.close_rounded),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                  child: TextField(
                    key: const Key('category_picker_search'),
                    controller: _searchController,
                    onChanged: (String value) =>
                        setState(() => _searchQuery = value),
                    decoration: InputDecoration(
                      hintText: widget.locale == AppLocale.bn
                          ? 'ক্যাটাগরি বা গ্রুপ খুঁজুন...'
                          : 'Search category or group...',
                      prefixIcon: const Icon(Icons.search_rounded, size: 20),
                      suffixIcon: _searchQuery.isNotEmpty
                          ? IconButton(
                              onPressed: () {
                                _searchController.clear();
                                setState(() => _searchQuery = '');
                              },
                              icon: const Icon(Icons.close_rounded, size: 18),
                            )
                          : null,
                    ),
                  ),
                ),
                Flexible(
                  child: widget.categories.isEmpty
                      ? _PickerEmptyMessage(
                          message: _effectiveAccountType == AccountType.income
                              ? (widget.locale == AppLocale.bn
                                  ? 'কোনো আয়ের ক্যাটাগরি পাওয়া যায়নি'
                                  : 'No income categories available')
                              : (widget.locale == AppLocale.bn
                                  ? 'কোনো খরচের ক্যাটাগরি পাওয়া যায়নি'
                                  : 'No expense categories available'),
                        )
                      : isSearching
                          ? _buildSearchResultsList(searchResults)
                          : _buildGroupedList(),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSearchResultsList(List<FamilyAccount> results) {
    if (results.isEmpty) {
      return _PickerEmptyMessage(
        message: widget.locale == AppLocale.bn
            ? 'মিলে যায় এমন কোনো ক্যাটাগরি পাওয়া যায়নি'
            : 'No matching categories found',
      );
    }

    return ListView.separated(
      shrinkWrap: true,
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
      itemCount: results.length,
      separatorBuilder: (_, _) => const SizedBox(height: 8),
      itemBuilder: (BuildContext context, int index) {
        final FamilyAccount cat = results[index];
        final bool isSelected = cat.id == widget.selectedCategoryId;
        final String? group = canonicalizeCategoryGroup(cat.categoryGroup);
        final Color groupColor = colorForCategoryGroup(group);
        final IconData subIcon = iconForSubCategory(
          name: cat.name,
          group: group,
          accountType: cat.accountType,
        );
        final Color subColor = colorForSubCategory(
          name: cat.name,
          group: group,
          accountType: cat.accountType,
        );
        final String groupLabel = group ??
            (widget.locale == AppLocale.bn
                ? 'অন্যান্য ক্যাটাগরি'
                : 'Other Categories');

        return Material(
          color: isSelected
              ? AppColors.indigoStart.withValues(alpha: 0.08)
              : AppColors.surfaceMuted,
          borderRadius: BorderRadius.circular(16),
          child: InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: () => Navigator.of(context).pop(cat),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: isSelected
                      ? AppColors.indigoStart
                      : AppColors.borderSubtle,
                ),
              ),
              child: Row(
                children: <Widget>[
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: subColor.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(subIcon, color: subColor, size: 16),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Text(
                          cat.name,
                          style: TextStyle(
                            fontSize: AppText.body,
                            fontWeight: FontWeight.w700,
                            color: AppColors.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: groupColor.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            groupLabel,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: AppText.caption,
                              fontWeight: FontWeight.w600,
                              color: groupColor,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (isSelected)
                    Padding(
                      padding: EdgeInsets.only(left: 8),
                      child: Icon(
                        Icons.check_circle_rounded,
                        color: AppColors.indigoStart,
                        size: 20,
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildGroupedList() {
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: List<Widget>.generate(_sections.length, (int index) {
          final CategoryGroupSection section = _sections[index];
          final bool isExpanded = _expandedGroups.contains(section.key);
          final Color groupColor = colorForCategoryGroup(section.rawGroup);
          final IconData groupIcon = iconForCategoryGroup(section.rawGroup);
          final String countDigits = PaisaFormatter.toLocalizedDigits(
            section.items.length.toString(),
            widget.locale,
          );
          final String countLabel =
              widget.locale == AppLocale.bn ? '$countDigitsটি' : countDigits;

          return Padding(
            padding: EdgeInsets.only(
              bottom: index < _sections.length - 1 ? 10 : 0,
            ),
            child: Container(
              decoration: BoxDecoration(
                color: AppColors.surfaceMuted,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: isExpanded
                      ? groupColor.withValues(alpha: 0.45)
                      : AppColors.borderSubtle,
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  InkWell(
                    borderRadius: BorderRadius.circular(16),
                    onTap: () => _toggleGroup(section.key),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 12,
                      ),
                      child: Row(
                        children: <Widget>[
                          Container(
                            width: 36,
                            height: 36,
                            decoration: BoxDecoration(
                              color: groupColor.withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Icon(groupIcon, color: groupColor, size: 19),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              section.displayTitle,
                              style: TextStyle(
                                fontSize: AppText.body,
                                fontWeight: FontWeight.w700,
                                color: AppColors.textPrimary,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: groupColor.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              countLabel,
                              style: TextStyle(
                                fontSize: AppText.small,
                                fontWeight: FontWeight.w700,
                                color: groupColor,
                              ),
                            ),
                          ),
                          const SizedBox(width: 4),
                          Icon(
                            isExpanded
                                ? Icons.keyboard_arrow_up_rounded
                                : Icons.keyboard_arrow_down_rounded,
                            color: AppColors.textSecondary,
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (isExpanded)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: section.items.map((FamilyAccount cat) {
                          final bool selected =
                              cat.id == widget.selectedCategoryId;
                          final IconData subIcon = iconForSubCategory(
                            name: cat.name,
                            group: section.rawGroup,
                            accountType: cat.accountType,
                          );
                          return ChoiceChip(
                            avatar: Icon(
                              subIcon,
                              size: 16,
                              color: selected ? Colors.white : groupColor,
                            ),
                            label: Text(
                              cat.name,
                              softWrap: true,
                            ),
                            selected: selected,
                            showCheckmark: false,
                            selectedColor: AppColors.filled(groupColor),
                            backgroundColor: AppColors.cardWhite,
                            side: BorderSide(
                              color: selected
                                  ? groupColor
                                  : AppColors.borderSubtle,
                            ),
                            labelStyle: TextStyle(
                              fontSize: AppText.label,
                              fontWeight:
                                  selected ? FontWeight.w600 : FontWeight.w500,
                              color: selected
                                  ? Colors.white
                                  : AppColors.textPrimary,
                            ),
                            onSelected: (_) => Navigator.of(context).pop(cat),
                          );
                        }).toList(),
                      ),
                    ),
                ],
              ),
            ),
          );
        }),
      ),
    );
  }
}

class _PickerEmptyMessage extends StatelessWidget {
  const _PickerEmptyMessage({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 28),
      child: Text(
        message,
        textAlign: TextAlign.center,
        style: Theme.of(context).textTheme.bodyMedium,
      ),
    );
  }
}
