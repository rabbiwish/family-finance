import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/models/accounting_models.dart';
import '../../core/money/paisa_formatter.dart';
import '../../core/supabase/supabase_client_provider.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/grouped_category_picker.dart';
import '../assets/assets_repository.dart';
import '../assets/head_account_sheets.dart';
import '../onboarding/onboarding_repository.dart';
import '../transactions/quick_entry_sheet.dart';
import '../transactions/transactions_repository.dart';

/// Head-only screen for managing Expense and Income categories (add, rename,
/// group, archive/unarchive).
class CategoryManagerScreen extends ConsumerStatefulWidget {
  const CategoryManagerScreen({super.key});

  @override
  ConsumerState<CategoryManagerScreen> createState() =>
      _CategoryManagerScreenState();
}

class _CategoryManagerScreenState extends ConsumerState<CategoryManagerScreen> {
  late final TextEditingController _searchController;
  AccountType _selectedType = AccountType.expense;
  String? _busyAccountId;
  String _searchQuery = '';
  final Set<String> _expandedGroupKeys = <String>{};
  bool _initializedExpandedGroups = false;

  @override
  void initState() {
    super.initState();
    _searchController = TextEditingController();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  List<String> _collectCustomExpenseGroups(List<FamilyAccount> accounts) {
    final Set<String> standardNormalized = <String>{
      for (final String g in standardExpenseCategoryGroups)
        normalizeCategorySearchText(g),
    };
    final List<String> custom = <String>[];
    final Set<String> seenCustom = <String>{};

    for (final FamilyAccount acc in accounts) {
      if (acc.isSystem ||
          acc.subtype != AccountSubtype.category ||
          acc.accountType != AccountType.expense) {
        continue;
      }
      final String? canonical = canonicalizeCategoryGroup(acc.categoryGroup);
      if (canonical == null) {
        continue;
      }
      final String norm = normalizeCategorySearchText(canonical);
      if (!standardNormalized.contains(norm) && seenCustom.add(norm)) {
        custom.add(canonical);
      }
    }
    return custom;
  }

  Future<void> _openCategorySheet({
    required String familyId,
    required List<String> customGroups,
    FamilyAccount? existing,
  }) {
    return showBlurredModalSheet<void>(
      context,
      child: _CategoryEditSheet(
        familyId: familyId,
        accountType: _selectedType,
        availableGroups: <String>[
          ...standardExpenseCategoryGroups,
          ...customGroups,
        ],
        existing: existing,
      ),
    );
  }

  Future<void> _toggleArchive(
    FamilyAccount category,
    AppStrings strings,
  ) async {
    if (_busyAccountId != null) {
      return;
    }
    setState(() => _busyAccountId = category.id);
    try {
      await ref.read(assetsAndSettingsRepositoryProvider).updateAccount(
            accountId: category.id,
            name: category.name,
            isArchived: !category.isArchived,
            categoryGroup: category.categoryGroup,
          );
      invalidateAfterAccountMutation(ref);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text(mapHeadAdminError(error, strings)),
              backgroundColor: AppColors.expenseRed,
              behavior: SnackBarBehavior.floating,
            ),
          );
      }
    } finally {
      if (mounted) {
        setState(() => _busyAccountId = null);
      }
    }
  }

  void _toggleGroupExpansion(String groupKey) {
    setState(() {
      if (!_expandedGroupKeys.add(groupKey)) {
        _expandedGroupKeys.remove(groupKey);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final AppLocale locale = ref.watch(appLocaleProvider);
    final AppStrings strings = AppStrings.of(locale);
    final ActiveFamilyContext? membership =
        ref.watch(currentMembershipProvider).value;
    final AsyncValue<FamilyLedgerMetadata> metadataAsync =
        ref.watch(familyLedgerMetadataProvider);

    final bool isHead = membership?.member.role == MemberRole.head;
    final List<String> customGroups = metadataAsync.hasValue
        ? _collectCustomExpenseGroups(metadataAsync.value!.accounts)
        : const <String>[];

    return Scaffold(
      appBar: AppBar(title: Text(strings.categoryManagerTitle)),
      body: Container(
        decoration: AppTheme.canvasBackgroundDecoration,
        child: SafeArea(
          child: !isHead
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Container(
                      padding: const EdgeInsets.all(24),
                      decoration: AppTheme.elevatedCardDecoration(),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          const Icon(
                            Icons.lock_outline_rounded,
                            color: AppColors.expenseRed,
                            size: 36,
                          ),
                          const SizedBox(height: 12),
                          Text(
                            strings.isBengali
                                ? 'শুধুমাত্র পরিবারের প্রধান ক্যাটাগরি ম্যানেজ করতে পারবেন'
                                : 'Only the family head can manage categories',
                            textAlign: TextAlign.center,
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                        ],
                      ),
                    ),
                  ),
                )
              : RefreshIndicator(
                  color: AppColors.indigoStart,
                  onRefresh: () =>
                      ref.refresh(familyLedgerMetadataProvider.future),
                  child: SingleChildScrollView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        _CategoryTypeTabs(
                          selectedType: _selectedType,
                          strings: strings,
                          onChanged: (AccountType type) =>
                              setState(() => _selectedType = type),
                        ),
                        const SizedBox(height: 14),
                        FilledButton.icon(
                          key: const Key('add_category_button'),
                          onPressed: () => _openCategorySheet(
                            familyId: membership!.family.id,
                            customGroups: customGroups,
                          ),
                          icon: const Icon(Icons.add_rounded),
                          label: Text(
                            strings.isBengali
                                ? 'নতুন ক্যাটাগরি যোগ করুন'
                                : 'Add New Category',
                          ),
                        ),
                        if (_selectedType == AccountType.expense) ...<Widget>[
                          const SizedBox(height: 12),
                          TextField(
                            key: const Key('category_manager_search'),
                            controller: _searchController,
                            onChanged: (String value) =>
                                setState(() => _searchQuery = value),
                            decoration: InputDecoration(
                              hintText: strings.isBengali
                                  ? 'খরচের ক্যাটাগরি বা গ্রুপ খুঁজুন...'
                                  : 'Search expense category or group...',
                              prefixIcon:
                                  const Icon(Icons.search_rounded, size: 20),
                              suffixIcon: _searchQuery.isNotEmpty
                                  ? IconButton(
                                      onPressed: () {
                                        _searchController.clear();
                                        setState(() => _searchQuery = '');
                                      },
                                      icon: const Icon(
                                        Icons.close_rounded,
                                        size: 18,
                                      ),
                                    )
                                  : null,
                            ),
                          ),
                        ],
                        const SizedBox(height: 16),
                        ..._buildCategorySections(
                          context: context,
                          familyId: membership!.family.id,
                          metadataAsync: metadataAsync,
                          customGroups: customGroups,
                          locale: locale,
                          strings: strings,
                        ),
                      ],
                    ),
                  ),
                ),
        ),
      ),
    );
  }

  List<Widget> _buildCategorySections({
    required BuildContext context,
    required String familyId,
    required AsyncValue<FamilyLedgerMetadata> metadataAsync,
    required List<String> customGroups,
    required AppLocale locale,
    required AppStrings strings,
  }) {
    if (metadataAsync.hasValue) {
      final List<FamilyAccount> categories = metadataAsync.value!.accounts
          .where(
            (FamilyAccount a) =>
                !a.isSystem &&
                a.subtype == AccountSubtype.category &&
                a.accountType == _selectedType,
          )
          .toList();

      if (_selectedType == AccountType.expense) {
        return _buildGroupedExpenseSections(
          context: context,
          familyId: familyId,
          categories: categories,
          customGroups: customGroups,
          locale: locale,
          strings: strings,
        );
      }

      final List<FamilyAccount> active =
          categories.where((FamilyAccount c) => !c.isArchived).toList();
      final List<FamilyAccount> archived =
          categories.where((FamilyAccount c) => c.isArchived).toList();

      return <Widget>[
        _CategoryGroupCard(
          title: strings.isBengali ? 'সক্রিয় ক্যাটাগরি' : 'Active Categories',
          categories: active,
          strings: strings,
          busyAccountId: _busyAccountId,
          onRename: (FamilyAccount cat) => _openCategorySheet(
            familyId: familyId,
            customGroups: customGroups,
            existing: cat,
          ),
          onToggleArchive: (FamilyAccount cat) =>
              _toggleArchive(cat, strings),
        ),
        if (archived.isNotEmpty) ...<Widget>[
          const SizedBox(height: 16),
          _CategoryGroupCard(
            title:
                strings.isBengali ? 'আর্কাইভ করা' : 'Archived Categories',
            categories: archived,
            strings: strings,
            busyAccountId: _busyAccountId,
            onRename: (FamilyAccount cat) => _openCategorySheet(
              familyId: familyId,
              customGroups: customGroups,
              existing: cat,
            ),
            onToggleArchive: (FamilyAccount cat) =>
                _toggleArchive(cat, strings),
          ),
        ],
      ];
    }

    if (metadataAsync.hasError) {
      return <Widget>[
        Container(
          padding: const EdgeInsets.all(20),
          decoration: AppTheme.elevatedCardDecoration(),
          child: Column(
            children: <Widget>[
              Text(strings.genericError),
              const SizedBox(height: 10),
              FilledButton(
                onPressed: () => ref.invalidate(familyLedgerMetadataProvider),
                child: Text(strings.retry),
              ),
            ],
          ),
        ),
      ];
    }

    return const <Widget>[
      Padding(
        padding: EdgeInsets.symmetric(vertical: 32),
        child: Center(
          child: CircularProgressIndicator(color: AppColors.indigoStart),
        ),
      ),
    ];
  }

  List<Widget> _buildGroupedExpenseSections({
    required BuildContext context,
    required String familyId,
    required List<FamilyAccount> categories,
    required List<String> customGroups,
    required AppLocale locale,
    required AppStrings strings,
  }) {
    final String normalizedQuery = normalizeCategorySearchText(_searchQuery);
    final bool isSearching = normalizedQuery.isNotEmpty;

    final List<FamilyAccount> filtered = isSearching
        ? categories.where((FamilyAccount cat) {
            final String nameNorm = normalizeCategorySearchText(cat.name);
            final String groupNorm =
                normalizeCategorySearchText(cat.categoryGroup ?? '');
            return nameNorm.contains(normalizedQuery) ||
                groupNorm.contains(normalizedQuery);
          }).toList()
        : categories;

    final List<FamilyAccount> ordered = <FamilyAccount>[
      ...filtered.where((FamilyAccount c) => !c.isArchived),
      ...filtered.where((FamilyAccount c) => c.isArchived),
    ];

    final List<CategoryGroupSection> sections =
        groupCategoriesByGroup(ordered, locale);

    if (sections.isEmpty) {
      return <Widget>[
        Container(
          padding: const EdgeInsets.all(22),
          decoration: AppTheme.elevatedCardDecoration(radius: 22),
          child: Text(
            isSearching
                ? (strings.isBengali
                    ? 'মিলে যায় এমন কোনো ক্যাটাগরি পাওয়া যায়নি'
                    : 'No matching categories found')
                : (strings.isBengali
                    ? 'কোনো ক্যাটাগরি নেই'
                    : 'No categories found'),
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodyMedium,
          ),
        ),
      ];
    }

    if (!_initializedExpandedGroups && !isSearching) {
      _initializedExpandedGroups = true;
      if (sections.length <= 2) {
        _expandedGroupKeys.addAll(
          sections.map((CategoryGroupSection s) => s.key),
        );
      } else {
        _expandedGroupKeys.add(sections.first.key);
      }
    }

    return sections.asMap().entries.map((MapEntry<int, CategoryGroupSection> entry) {
      final int idx = entry.key;
      final CategoryGroupSection section = entry.value;
      final bool isExpanded =
          isSearching || _expandedGroupKeys.contains(section.key);

      return Padding(
        padding: EdgeInsets.only(bottom: idx < sections.length - 1 ? 12 : 0),
        child: _CollapsibleExpenseGroupCard(
          section: section,
          isExpanded: isExpanded,
          locale: locale,
          strings: strings,
          busyAccountId: _busyAccountId,
          onToggleExpand: () => _toggleGroupExpansion(section.key),
          onRename: (FamilyAccount cat) => _openCategorySheet(
            familyId: familyId,
            customGroups: customGroups,
            existing: cat,
          ),
          onToggleArchive: (FamilyAccount cat) =>
              _toggleArchive(cat, strings),
        ),
      );
    }).toList();
  }
}

class _CategoryTypeTabs extends StatelessWidget {
  const _CategoryTypeTabs({
    required this.selectedType,
    required this.strings,
    required this.onChanged,
  });

  final AccountType selectedType;
  final AppStrings strings;
  final ValueChanged<AccountType> onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: AppColors.cardWhite,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.borderSubtle),
      ),
      child: Row(
        children: <Widget>[
          Expanded(
            child: _SegmentButton(
              key: const Key('category_tab_expense'),
              label: strings.isBengali
                  ? 'খরচের ক্যাটাগরি'
                  : 'Expense Categories',
              selected: selectedType == AccountType.expense,
              onTap: () => onChanged(AccountType.expense),
            ),
          ),
          Expanded(
            child: _SegmentButton(
              key: const Key('category_tab_income'),
              label: strings.isBengali
                  ? 'আয়ের ক্যাটাগরি'
                  : 'Income Categories',
              selected: selectedType == AccountType.income,
              onTap: () => onChanged(AccountType.income),
            ),
          ),
        ],
      ),
    );
  }
}

class _SegmentButton extends StatelessWidget {
  const _SegmentButton({
    super.key,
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
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
        decoration: BoxDecoration(
          color: selected ? AppColors.indigoStart : Colors.transparent,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Text(
          label,
          textAlign: TextAlign.center,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 13.5,
            fontWeight: FontWeight.w600,
            color: selected ? Colors.white : AppColors.textSecondary,
          ),
        ),
      ),
    );
  }
}

class _CollapsibleExpenseGroupCard extends StatelessWidget {
  const _CollapsibleExpenseGroupCard({
    required this.section,
    required this.isExpanded,
    required this.locale,
    required this.strings,
    required this.busyAccountId,
    required this.onToggleExpand,
    required this.onRename,
    required this.onToggleArchive,
  });

  final CategoryGroupSection section;
  final bool isExpanded;
  final AppLocale locale;
  final AppStrings strings;
  final String? busyAccountId;
  final VoidCallback onToggleExpand;
  final ValueChanged<FamilyAccount> onRename;
  final ValueChanged<FamilyAccount> onToggleArchive;

  @override
  Widget build(BuildContext context) {
    final Color groupColor = colorForCategoryGroup(section.rawGroup);
    final IconData groupIcon = iconForCategoryGroup(section.rawGroup);
    final String countDigits = PaisaFormatter.toLocalizedDigits(
      section.items.length.toString(),
      locale,
    );
    final String countBadge =
        strings.isBengali ? '$countDigitsটি' : countDigits;

    return Container(
      decoration: AppTheme.elevatedCardDecoration(radius: 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          InkWell(
            borderRadius: BorderRadius.circular(22),
            onTap: onToggleExpand,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              child: Row(
                children: <Widget>[
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      color: groupColor.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(11),
                    ),
                    child: Icon(groupIcon, color: groupColor, size: 20),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Text(
                          section.displayTitle,
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            color: AppColors.textPrimary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: groupColor.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      countBadge,
                      style: TextStyle(
                        fontSize: 12,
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
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: Column(
                children: <Widget>[
                  const Divider(height: 1),
                  const SizedBox(height: 4),
                  ...List<Widget>.generate(
                    section.items.length,
                    (int index) {
                      final FamilyAccount category = section.items[index];
                      return Column(
                        children: <Widget>[
                          _CategoryItemRow(
                            category: category,
                            strings: strings,
                            isBusy: busyAccountId == category.id,
                            onRename: () => onRename(category),
                            onToggleArchive: () => onToggleArchive(category),
                          ),
                          if (index < section.items.length - 1)
                            const Divider(height: 1),
                        ],
                      );
                    },
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _CategoryGroupCard extends StatelessWidget {
  const _CategoryGroupCard({
    required this.title,
    required this.categories,
    required this.strings,
    required this.busyAccountId,
    required this.onRename,
    required this.onToggleArchive,
  });

  final String title;
  final List<FamilyAccount> categories;
  final AppStrings strings;
  final String? busyAccountId;
  final ValueChanged<FamilyAccount> onRename;
  final ValueChanged<FamilyAccount> onToggleArchive;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: AppTheme.elevatedCardDecoration(radius: 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Text(title, style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 10),
          if (categories.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(
                strings.isBengali
                    ? 'কোনো ক্যাটাগরি নেই'
                    : 'No categories found',
                style: Theme.of(context).textTheme.bodyMedium,
              ),
            )
          else
            Column(
              children: List<Widget>.generate(
                categories.length,
                (int index) {
                  final FamilyAccount category = categories[index];
                  return Column(
                    children: <Widget>[
                      _CategoryItemRow(
                        category: category,
                        strings: strings,
                        isBusy: busyAccountId == category.id,
                        onRename: () => onRename(category),
                        onToggleArchive: () => onToggleArchive(category),
                      ),
                      if (index < categories.length - 1)
                        const Divider(height: 1),
                    ],
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}

class _CategoryItemRow extends StatelessWidget {
  const _CategoryItemRow({
    required this.category,
    required this.strings,
    required this.isBusy,
    required this.onRename,
    required this.onToggleArchive,
  });

  final FamilyAccount category;
  final AppStrings strings;
  final bool isBusy;
  final VoidCallback onRename;
  final VoidCallback onToggleArchive;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Text(
              category.name,
              style: TextStyle(
                fontSize: 14.5,
                fontWeight: FontWeight.w600,
                color: category.isArchived
                    ? AppColors.textSecondary
                    : AppColors.textPrimary,
                decoration:
                    category.isArchived ? TextDecoration.lineThrough : null,
              ),
            ),
          ),
          IconButton(
            key: Key('rename_category_${category.id}'),
            tooltip: strings.edit,
            onPressed: isBusy ? null : onRename,
            icon: const Icon(
              Icons.edit_outlined,
              size: 19,
              color: AppColors.indigoStart,
            ),
          ),
          IconButton(
            key: Key('toggle_archive_category_${category.id}'),
            tooltip: category.isArchived
                ? (strings.isBengali ? 'সক্রিয় করুন' : 'Unarchive')
                : strings.archiveAccount,
            onPressed: isBusy ? null : onToggleArchive,
            icon: Icon(
              category.isArchived
                  ? Icons.unarchive_outlined
                  : Icons.archive_outlined,
              size: 19,
              color: category.isArchived
                  ? AppColors.incomeGreen
                  : AppColors.textSecondary,
            ),
          ),
        ],
      ),
    );
  }
}

class _CategoryEditSheet extends ConsumerStatefulWidget {
  const _CategoryEditSheet({
    required this.familyId,
    required this.accountType,
    required this.availableGroups,
    this.existing,
  });

  final String familyId;
  final AccountType accountType;
  final List<String> availableGroups;
  final FamilyAccount? existing;

  @override
  ConsumerState<_CategoryEditSheet> createState() => _CategoryEditSheetState();
}

class _CategoryEditSheetState extends ConsumerState<_CategoryEditSheet> {
  late final TextEditingController _controller;
  late final List<String> _groupOptions;
  String? _selectedCategoryGroup;
  bool _isSaving = false;
  String? _errorMsg;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.existing?.name ?? '');

    final Set<String> seen = <String>{};
    _groupOptions = <String>[];
    for (final String g in widget.availableGroups) {
      final String? canonical = canonicalizeCategoryGroup(g);
      if (canonical != null &&
          seen.add(normalizeCategorySearchText(canonical))) {
        _groupOptions.add(canonical);
      }
    }

    if (widget.accountType == AccountType.expense) {
      if (widget.existing != null) {
        final String? existingGroup =
            canonicalizeCategoryGroup(widget.existing!.categoryGroup);
        if (existingGroup != null &&
            seen.add(normalizeCategorySearchText(existingGroup))) {
          _groupOptions.add(existingGroup);
        }
        _selectedCategoryGroup = existingGroup;
      } else {
        _selectedCategoryGroup = _groupOptions.firstOrNull;
      }
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _save(AppStrings strings) async {
    if (_isSaving) {
      return;
    }
    final String name = _controller.text.trim();
    if (name.isEmpty) {
      setState(() {
        _errorMsg = strings.isBengali
            ? 'ক্যাটাগরির নাম লিখুন'
            : 'Please enter a category name';
      });
      return;
    }

    setState(() {
      _isSaving = true;
      _errorMsg = null;
    });

    try {
      final AssetsAndSettingsRepository repo =
          ref.read(assetsAndSettingsRepositoryProvider);
      final FamilyAccount? existing = widget.existing;
      final String? groupToSave = widget.accountType == AccountType.expense
          ? _selectedCategoryGroup
          : null;

      if (existing == null) {
        await repo.createAccount(
          familyId: widget.familyId,
          name: name,
          accountType: widget.accountType,
          subtype: AccountSubtype.category,
          categoryGroup: groupToSave,
        );
      } else {
        await repo.updateAccount(
          accountId: existing.id,
          name: name,
          isArchived: existing.isArchived,
          categoryGroup: groupToSave,
        );
      }
      invalidateAfterAccountMutation(ref);
      if (mounted) {
        Navigator.of(context).pop();
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _isSaving = false;
          _errorMsg = mapHeadAdminError(error, strings);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final AppLocale locale = ref.watch(appLocaleProvider);
    final AppStrings strings = AppStrings.of(locale);
    final double bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    final bool isExpense = widget.accountType == AccountType.expense;

    return Material(
      color: Colors.transparent,
      child: Container(
        decoration: const BoxDecoration(
          color: AppColors.cardWhite,
          borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        ),
        padding: EdgeInsets.only(bottom: bottomInset),
        child: SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 22),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: AppColors.borderSubtle,
                      borderRadius: BorderRadius.circular(999),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                Text(
                  widget.existing == null
                      ? (strings.isBengali
                          ? 'নতুন ক্যাটাগরি যোগ করুন'
                          : 'Add New Category')
                      : (strings.isBengali
                          ? 'ক্যাটাগরি এডিট করুন'
                          : 'Edit Category'),
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 14),
                if (isExpense) ...<Widget>[
                  DropdownButtonFormField<String?>(
                    key: const Key('category_group_dropdown'),
                    initialValue: _selectedCategoryGroup,
                    isExpanded: true,
                    decoration: InputDecoration(
                      labelText: strings.isBengali
                          ? 'ক্যাটাগরি গ্রুপ'
                          : 'Category Group',
                      prefixIcon: Icon(
                        iconForCategoryGroup(_selectedCategoryGroup),
                        size: 19,
                        color: colorForCategoryGroup(_selectedCategoryGroup),
                      ),
                    ),
                    items: <DropdownMenuItem<String?>>[
                      if (_selectedCategoryGroup == null)
                        DropdownMenuItem<String?>(
                          value: null,
                          child: Text(
                            strings.isBengali
                                ? 'গ্রুপ নেই (অন্যান্য)'
                                : 'No Group (Uncategorized)',
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ..._groupOptions.map(
                        (String group) => DropdownMenuItem<String?>(
                          value: group,
                          child: Row(
                            children: <Widget>[
                              Icon(
                                iconForCategoryGroup(group),
                                size: 17,
                                color: colorForCategoryGroup(group),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  group,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                    onChanged: (String? value) =>
                        setState(() => _selectedCategoryGroup = value),
                  ),
                  const SizedBox(height: 12),
                ],
                TextField(
                  key: const Key('category_name_input'),
                  controller: _controller,
                  decoration: InputDecoration(
                    labelText: strings.categoryLabel,
                    hintText: strings.isBengali
                        ? 'যেমন: ইন্টারনেট বিল'
                        : 'e.g. Internet Bill',
                  ),
                  onSubmitted: (_) => _save(strings),
                ),
                if (_errorMsg != null) ...<Widget>[
                  const SizedBox(height: 10),
                  Text(
                    _errorMsg!,
                    style: const TextStyle(
                      fontSize: 12.5,
                      color: AppColors.expenseRed,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
                const SizedBox(height: 16),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: OutlinedButton(
                        onPressed: _isSaving
                            ? null
                            : () => Navigator.of(context).pop(),
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size(0, 48),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(16),
                          ),
                        ),
                        child: Text(strings.cancel),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: FilledButton(
                        key: const Key('save_category_button'),
                        onPressed: _isSaving ? null : () => _save(strings),
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(0, 48),
                        ),
                        child: Text(strings.save),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
