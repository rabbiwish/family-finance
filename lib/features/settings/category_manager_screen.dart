import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/models/accounting_models.dart';
import '../../core/supabase/supabase_client_provider.dart';
import '../../core/theme/app_theme.dart';
import '../assets/assets_repository.dart';
import '../assets/head_account_sheets.dart';
import '../onboarding/onboarding_repository.dart';
import '../transactions/quick_entry_sheet.dart';
import '../transactions/transactions_repository.dart';

/// Head-only screen for managing Expense and Income categories (add, rename,
/// archive/unarchive).
class CategoryManagerScreen extends ConsumerStatefulWidget {
  const CategoryManagerScreen({super.key});

  @override
  ConsumerState<CategoryManagerScreen> createState() =>
      _CategoryManagerScreenState();
}

class _CategoryManagerScreenState extends ConsumerState<CategoryManagerScreen> {
  AccountType _selectedType = AccountType.expense;
  String? _busyAccountId;

  Future<void> _openCategorySheet({
    required String familyId,
    FamilyAccount? existing,
  }) {
    return showBlurredModalSheet<void>(
      context,
      child: _CategoryEditSheet(
        familyId: familyId,
        accountType: _selectedType,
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

  @override
  Widget build(BuildContext context) {
    final AppLocale locale = ref.watch(appLocaleProvider);
    final AppStrings strings = AppStrings.of(locale);
    final ActiveFamilyContext? membership =
        ref.watch(currentMembershipProvider).value;
    final AsyncValue<FamilyLedgerMetadata> metadataAsync =
        ref.watch(familyLedgerMetadataProvider);

    final bool isHead = membership?.member.role == MemberRole.head;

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
                          ),
                          icon: const Icon(Icons.add_rounded),
                          label: Text(
                            strings.isBengali
                                ? 'নতুন ক্যাটাগরি যোগ করুন'
                                : 'Add New Category',
                          ),
                        ),
                        const SizedBox(height: 16),
                        ..._buildCategorySections(
                          context: context,
                          familyId: membership!.family.id,
                          metadataAsync: metadataAsync,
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
                  final bool isBusy = busyAccountId == category.id;
                  return Column(
                    children: <Widget>[
                      Padding(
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
                                  decoration: category.isArchived
                                      ? TextDecoration.lineThrough
                                      : null,
                                ),
                              ),
                            ),
                            IconButton(
                              key: Key('rename_category_${category.id}'),
                              tooltip: strings.edit,
                              onPressed:
                                  isBusy ? null : () => onRename(category),
                              icon: const Icon(
                                Icons.edit_outlined,
                                size: 19,
                                color: AppColors.indigoStart,
                              ),
                            ),
                            IconButton(
                              key: Key('toggle_archive_category_${category.id}'),
                              tooltip: category.isArchived
                                  ? (strings.isBengali
                                      ? 'সক্রিয় করুন'
                                      : 'Unarchive')
                                  : strings.archiveAccount,
                              onPressed: isBusy
                                  ? null
                                  : () => onToggleArchive(category),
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

class _CategoryEditSheet extends ConsumerStatefulWidget {
  const _CategoryEditSheet({
    required this.familyId,
    required this.accountType,
    this.existing,
  });

  final String familyId;
  final AccountType accountType;
  final FamilyAccount? existing;

  @override
  ConsumerState<_CategoryEditSheet> createState() => _CategoryEditSheetState();
}

class _CategoryEditSheetState extends ConsumerState<_CategoryEditSheet> {
  late final TextEditingController _controller;
  bool _isSaving = false;
  String? _errorMsg;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.existing?.name ?? '');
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
      if (existing == null) {
        await repo.createAccount(
          familyId: widget.familyId,
          name: name,
          accountType: widget.accountType,
          subtype: AccountSubtype.category,
        );
      } else {
        await repo.updateAccount(
          accountId: existing.id,
          name: name,
          isArchived: existing.isArchived,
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
                          ? 'ক্যাটাগরির নাম পরিবর্তন'
                          : 'Rename Category'),
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 14),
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
