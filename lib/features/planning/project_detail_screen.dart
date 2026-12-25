import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import '../../core/widgets/calculator.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/money/paisa_formatter.dart';
import '../../core/supabase/supabase_client_provider.dart';
import '../../core/theme/app_theme.dart';
import '../onboarding/onboarding_repository.dart';
import '../transactions/quick_entry_sheet.dart';
import 'planning_models.dart';
import 'planning_repository.dart';
import 'planning_widgets.dart';

/// Optional callback used to launch a quick expense entry pre-tagged to
/// [project] and [task].
typedef ProjectTaskExpenseLauncher = Future<void> Function(
  BuildContext context,
  FamilyProject project,
  ProjectTaskItem task,
);

/// Detailed project/event tracker with overall budget card, Head-only edit &
/// completion controls, task checklist, and per-task `+ খরচ` quick entry.
class ProjectDetailScreen extends ConsumerStatefulWidget {
  const ProjectDetailScreen({
    super.key,
    required this.projectId,
    this.onAddTaskExpense,
  });

  final String projectId;
  final ProjectTaskExpenseLauncher? onAddTaskExpense;

  @override
  ConsumerState<ProjectDetailScreen> createState() =>
      _ProjectDetailScreenState();
}

class _ProjectDetailScreenState extends ConsumerState<ProjectDetailScreen> {
  bool _isUpdatingProjectStatus = false;
  String? _busyTaskId;

  Future<void> _toggleProjectStatus(
    FamilyProject project,
    AppStrings strings,
  ) async {
    if (_isUpdatingProjectStatus) {
      return;
    }
    setState(() => _isUpdatingProjectStatus = true);
    final String nextStatus = project.isCompleted ? 'ACTIVE' : 'COMPLETED';
    try {
      await ref.read(planningRepositoryProvider).updateProject(
            projectId: project.id,
            name: project.name,
            description: project.description,
            budgetPaisa: project.budgetPaisa,
            targetDate: project.targetDate,
            status: nextStatus,
          );
      invalidateAfterPlanningMutation(ref);
      if (mounted) {
        showPlanningSnackBar(
          context,
          nextStatus == 'COMPLETED'
              ? (strings.isBengali
                  ? 'প্রোজেক্টটি সম্পন্ন হিসেবে চিহ্নিত হয়েছে'
                  : 'Project marked as completed')
              : (strings.isBengali
                  ? 'প্রোজেক্টটি আবার চালু করা হয়েছে'
                  : 'Project reopened'),
        );
      }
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
        setState(() => _isUpdatingProjectStatus = false);
      }
    }
  }

  Future<void> _toggleTaskCompletion(
    ProjectTaskItem task,
    AppStrings strings,
  ) async {
    if (_busyTaskId != null) {
      return;
    }
    setState(() => _busyTaskId = task.id);
    try {
      await ref.read(planningRepositoryProvider).updateProjectTask(
            taskId: task.id,
            name: task.name,
            budgetPaisa: task.budgetPaisa,
            isCompleted: !task.isCompleted,
          );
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
        setState(() => _busyTaskId = null);
      }
    }
  }

  Future<void> _handleAddTaskExpense(
    FamilyProject project,
    ProjectTaskItem task,
  ) async {
    if (widget.onAddTaskExpense != null) {
      await widget.onAddTaskExpense!(context, project, task);
      return;
    }
    final bool? posted = await showQuickEntrySheet(
      context,
      initialProjectId: project.id,
      initialProjectTaskId: task.id,
    );
    if (posted == true && mounted) {
      invalidateAfterPlanningMutation(ref);
    }
  }

  void _openEditProjectSheet(FamilyProject project) {
    showBlurredModalSheet<void>(
      context,
      child: _EditProjectSheet(project: project),
    );
  }

  void _openTaskFormSheet({
    required FamilyProject project,
    ProjectTaskItem? existingTask,
  }) {
    showBlurredModalSheet<void>(
      context,
      child: _TaskFormSheet(
        projectId: project.id,
        existingTask: existingTask,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final AppLocale locale = ref.watch(appLocaleProvider);
    final AppStrings strings = AppStrings.of(locale);
    final ActiveFamilyContext? membership =
        ref.watch(currentMembershipProvider).value;
    final AsyncValue<List<FamilyProject>> projectsAsync =
        ref.watch(projectsOverviewProvider);

    final bool isHead = membership?.member.isHead ?? false;
    final String symbol = membership?.family.currencySymbol ?? r'$';

    return Scaffold(
      appBar: AppBar(
        title: Text(
          strings.isBengali ? 'প্রোজেক্টের বিস্তারিত' : 'Project Details',
        ),
      ),
      body: Container(
        decoration: AppTheme.canvasBackgroundDecoration,
        child: SafeArea(
          child: RefreshIndicator(
            color: AppColors.indigoStart,
            onRefresh: () => ref.refresh(projectsOverviewProvider.future),
            child: SingleChildScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 36),
              child: _buildBody(
                context: context,
                projectsAsync: projectsAsync,
                strings: strings,
                locale: locale,
                symbol: symbol,
                isHead: isHead,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildBody({
    required BuildContext context,
    required AsyncValue<List<FamilyProject>> projectsAsync,
    required AppStrings strings,
    required AppLocale locale,
    required String symbol,
    required bool isHead,
  }) {
    if (projectsAsync.isLoading && !projectsAsync.hasValue) {
      return PlanningLoadingCard(message: strings.loading);
    }
    if (projectsAsync.hasError && !projectsAsync.hasValue) {
      return PlanningErrorCard(
        message: strings.genericError,
        retryLabel: strings.retry,
        onRetry: () => ref.invalidate(projectsOverviewProvider),
      );
    }

    final List<FamilyProject> projects =
        projectsAsync.value ?? const <FamilyProject>[];
    final FamilyProject? project = projects
        .where((FamilyProject p) => p.id == widget.projectId)
        .firstOrNull;

    if (project == null) {
      return PlanningEmptyCard(
        icon: Icons.folder_off_outlined,
        title: strings.isBengali
            ? 'প্রোজেক্টটি খুঁজে পাওয়া যায়নি'
            : 'Project not found',
        subtitle: strings.isBengali
            ? 'এই প্রোজেক্টটি মুছে ফেলা হয়েছে বা অনুপলব্ধ'
            : 'This project may have been removed or is unavailable.',
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _ProjectOverviewCard(
          project: project,
          strings: strings,
          locale: locale,
          symbol: symbol,
          isHead: isHead,
          isUpdatingStatus: _isUpdatingProjectStatus,
          onEdit: () => _openEditProjectSheet(project),
          onToggleStatus: () => _toggleProjectStatus(project, strings),
        ),
        const SizedBox(height: 18),
        Row(
          children: <Widget>[
            Expanded(
              child: Text(
                strings.isBengali
                    ? 'প্রোজেক্টের টাস্কসমূহ'
                    : 'Project Tasks',
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            if (isHead)
              FilledButton.icon(
                key: const Key('create_task_button'),
                style: FilledButton.styleFrom(
                  minimumSize: const Size(0, 40),
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                ),
                onPressed: () => _openTaskFormSheet(project: project),
                icon: const Icon(Icons.add_rounded, size: 18),
                label: Text(
                  strings.isBengali ? '+ নতুন টাস্ক' : '+ New Task',
                ),
              ),
          ],
        ),
        const SizedBox(height: 12),
        if (project.tasks.isEmpty)
          PlanningEmptyCard(
            icon: Icons.checklist_rounded,
            title: strings.isBengali
                ? 'এখনো কোনো টাস্ক নেই'
                : 'No tasks yet',
            subtitle: isHead
                ? (strings.isBengali
                    ? 'বাজেট ভাগ করতে নতুন টাস্ক যোগ করুন'
                    : 'Add tasks to break down this project budget')
                : (strings.isBengali
                    ? 'পরিবার প্রধান এখনো এই প্রোজেক্টে কোনো টাস্ক যোগ করেননি'
                    : 'No tasks have been added to this project yet'),
          )
        else
          ...project.tasks.map((ProjectTaskItem task) {
            return Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: _ProjectTaskCard(
                project: project,
                task: task,
                strings: strings,
                locale: locale,
                symbol: symbol,
                isHead: isHead,
                isBusy: _busyTaskId == task.id,
                onToggleCompleted: () => _toggleTaskCompletion(task, strings),
                onEdit: () =>
                    _openTaskFormSheet(project: project, existingTask: task),
                onAddExpense: () => _handleAddTaskExpense(project, task),
              ),
            );
          }),
      ],
    );
  }
}

class _ProjectOverviewCard extends StatelessWidget {
  const _ProjectOverviewCard({
    required this.project,
    required this.strings,
    required this.locale,
    required this.symbol,
    required this.isHead,
    required this.isUpdatingStatus,
    required this.onEdit,
    required this.onToggleStatus,
  });

  final FamilyProject project;
  final AppStrings strings;
  final AppLocale locale;
  final String symbol;
  final bool isHead;
  final bool isUpdatingStatus;
  final VoidCallback onEdit;
  final VoidCallback onToggleStatus;

  @override
  Widget build(BuildContext context) {
    final bool hasBudget = project.budgetPaisa > 0;
    final int remaining = project.remainingPaisa;
    final Color statusBg =
        project.isCompleted ? AppColors.incomeSoft : AppColors.transferSoft;
    final Color statusFg =
        project.isCompleted ? AppColors.incomeGreen : AppColors.indigoStart;
    final String statusLabel = project.isCompleted
        ? (strings.isBengali ? 'সম্পন্ন ✓' : 'Completed ✓')
        : (strings.isBengali ? 'চলমান' : 'Active');

    return Container(
      padding: const EdgeInsets.all(20),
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
                      project.name,
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: <Widget>[
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: statusBg,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            statusLabel,
                            style: TextStyle(
                              fontSize: AppText.small,
                              fontWeight: FontWeight.w700,
                              color: statusFg,
                            ),
                          ),
                        ),
                        if (project.targetDate != null)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: AppColors.surfaceMuted,
                              borderRadius: BorderRadius.circular(999),
                              border: Border.all(color: AppColors.borderSubtle),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: <Widget>[
                                Icon(
                                  Icons.event_outlined,
                                  size: 13,
                                  color: AppColors.textSecondary,
                                ),
                                const SizedBox(width: 4),
                                Text(
                                  formatPlanningDate(
                                    project.targetDate!,
                                    strings,
                                    locale,
                                  ),
                                  style: TextStyle(
                                    fontSize: AppText.small,
                                    fontWeight: FontWeight.w600,
                                    color: AppColors.textSecondary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              if (isHead)
                IconButton(
                  key: const Key('edit_project_button'),
                  onPressed: onEdit,
                  tooltip: strings.edit,
                  icon: Icon(
                    Icons.edit_outlined,
                    color: AppColors.indigoStart,
                  ),
                ),
            ],
          ),
          if (project.description.trim().isNotEmpty) ...<Widget>[
            const SizedBox(height: 10),
            Text(
              project.description,
              style: Theme.of(context).textTheme.bodyMedium,
            ),
          ],
          const SizedBox(height: 16),
          Row(
            children: <Widget>[
              Expanded(
                child: _ProjectMetricTile(
                  label: strings.isBengali ? 'মোট খরচ' : 'Spent',
                  value: PaisaFormatter.format(
                    project.spentPaisa,
                    symbol: symbol,
                    locale: locale,
                  ),
                  valueColor: project.isOverBudget
                      ? AppColors.expenseRed
                      : AppColors.textPrimary,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _ProjectMetricTile(
                  label: strings.isBengali ? 'লক্ষ্য বাজেট' : 'Target Budget',
                  value: hasBudget
                      ? PaisaFormatter.format(
                          project.budgetPaisa,
                          symbol: symbol,
                          locale: locale,
                        )
                      : (strings.isBengali ? 'নির্ধারিত নয়' : 'Not set'),
                  valueColor: AppColors.textPrimary,
                ),
              ),
            ],
          ),
          if (hasBudget) ...<Widget>[
            const SizedBox(height: 14),
            PlanningProgressBar(
              usedPercent: project.usedPercent,
              hasBudget: true,
              height: 10,
            ),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: <Widget>[
                Text(
                  '${PaisaFormatter.toLocalizedDigits(project.usedPercent.round().toString(), locale)}% ${strings.isBengali ? 'ব্যবহৃত' : 'used'}',
                  style: TextStyle(
                    fontSize: AppText.label,
                    fontWeight: FontWeight.w600,
                    color: planningProgressColor(project.usedPercent),
                  ),
                ),
                Text(
                  remaining >= 0
                      ? '${strings.isBengali ? 'বাকি' : 'Remaining'}: ${PaisaFormatter.format(remaining, symbol: symbol, locale: locale)}'
                      : '${strings.isBengali ? 'বাজেট অতিক্রম' : 'Over budget'}: ${PaisaFormatter.format(remaining.abs(), symbol: symbol, locale: locale)}',
                  style: TextStyle(
                    fontSize: AppText.label,
                    fontWeight: FontWeight.w700,
                    color: remaining >= 0
                        ? AppColors.incomeGreen
                        : AppColors.expenseRed,
                  ),
                ),
              ],
            ),
          ],
          if (isHead) ...<Widget>[
            const SizedBox(height: 16),
            OutlinedButton.icon(
              key: const Key('toggle_project_status_button'),
              onPressed: isUpdatingStatus ? null : onToggleStatus,
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(double.infinity, 44),
                side: BorderSide(
                  color: project.isCompleted
                      ? AppColors.indigoStart
                      : AppColors.incomeGreen,
                ),
                foregroundColor: project.isCompleted
                    ? AppColors.indigoStart
                    : AppColors.incomeGreen,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
              icon: isUpdatingStatus
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Icon(
                      project.isCompleted
                          ? Icons.replay_rounded
                          : Icons.check_circle_outline_rounded,
                      size: 18,
                    ),
              label: Text(
                project.isCompleted
                    ? (strings.isBengali
                        ? 'পুনরায় চালু করুন'
                        : 'Reopen Project')
                    : (strings.isBengali
                        ? 'সম্পন্ন হিসেবে চিহ্নিত করুন'
                        : 'Mark as Completed'),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _ProjectMetricTile extends StatelessWidget {
  const _ProjectMetricTile({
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
          const SizedBox(height: 3),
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

class _ProjectTaskCard extends StatelessWidget {
  const _ProjectTaskCard({
    required this.project,
    required this.task,
    required this.strings,
    required this.locale,
    required this.symbol,
    required this.isHead,
    required this.isBusy,
    required this.onToggleCompleted,
    required this.onEdit,
    required this.onAddExpense,
  });

  final FamilyProject project;
  final ProjectTaskItem task;
  final AppStrings strings;
  final AppLocale locale;
  final String symbol;
  final bool isHead;
  final bool isBusy;
  final VoidCallback onToggleCompleted;
  final VoidCallback onEdit;
  final VoidCallback onAddExpense;

  @override
  Widget build(BuildContext context) {
    final bool hasBudget = task.budgetPaisa > 0;
    final String spentText = PaisaFormatter.format(
      task.spentPaisa,
      symbol: symbol,
      locale: locale,
    );
    final String budgetText = hasBudget
        ? PaisaFormatter.format(
            task.budgetPaisa,
            symbol: symbol,
            locale: locale,
          )
        : '';

    return Container(
      key: Key('project_task_${task.id}'),
      padding: const EdgeInsets.all(14),
      decoration: AppTheme.elevatedCardDecoration(radius: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: <Widget>[
              if (isHead)
                Checkbox(
                  key: Key('task_checkbox_${task.id}'),
                  value: task.isCompleted,
                  activeColor: AppColors.incomeGreen,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(5),
                  ),
                  onChanged: isBusy ? null : (_) => onToggleCompleted(),
                )
              else
                Padding(
                  padding: const EdgeInsets.only(right: 10),
                  child: Icon(
                    task.isCompleted
                        ? Icons.check_circle_rounded
                        : Icons.radio_button_unchecked_rounded,
                    color: task.isCompleted
                        ? AppColors.incomeGreen
                        : AppColors.textSecondary,
                    size: 22,
                  ),
                ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      task.name,
                      style: TextStyle(
                        fontSize: AppText.body,
                        fontWeight: FontWeight.w600,
                        color: task.isCompleted
                            ? AppColors.textSecondary
                            : AppColors.textPrimary,
                        decoration: task.isCompleted
                            ? TextDecoration.lineThrough
                            : null,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      hasBudget
                          ? '${strings.isBengali ? 'খরচ' : 'Spent'}: $spentText / $budgetText'
                          : '${strings.isBengali ? 'খরচ' : 'Spent'}: $spentText',
                      style: TextStyle(
                        fontSize: AppText.label,
                        fontWeight: FontWeight.w500,
                        color: task.isOverBudget
                            ? AppColors.expenseRed
                            : AppColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              if (!task.isCompleted) ...<Widget>[
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  key: Key('add_task_expense_${task.id}'),
                  onPressed: onAddExpense,
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(0, 34),
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    side: BorderSide(
                      color: AppColors.indigoStart.withValues(alpha: 0.45),
                    ),
                    foregroundColor: AppColors.indigoStart,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(999),
                    ),
                  ),
                  icon: const Icon(Icons.add_rounded, size: 15),
                  label: Text(
                    strings.isBengali ? 'খরচ' : 'Expense',
                    style: const TextStyle(
                      fontSize: AppText.small,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
              if (isHead)
                IconButton(
                  key: Key('edit_task_${task.id}'),
                  onPressed: onEdit,
                  tooltip: strings.edit,
                  icon: Icon(
                    Icons.edit_outlined,
                    size: 18,
                    color: AppColors.textSecondary,
                  ),
                ),
            ],
          ),
          if (hasBudget) ...<Widget>[
            const SizedBox(height: 10),
            PlanningProgressBar(
              usedPercent: task.usedPercent,
              hasBudget: true,
              height: 6,
            ),
          ],
        ],
      ),
    );
  }
}

class _EditProjectSheet extends ConsumerStatefulWidget {
  const _EditProjectSheet({required this.project});

  final FamilyProject project;

  @override
  ConsumerState<_EditProjectSheet> createState() => _EditProjectSheetState();
}

class _EditProjectSheetState extends ConsumerState<_EditProjectSheet> {
  late final TextEditingController _nameController;
  late final TextEditingController _budgetController;
  late final TextEditingController _descController;
  DateTime? _targetDate;
  late String _status;
  bool _isSaving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(text: widget.project.name);
    _budgetController = TextEditingController(
      text: formatEditablePaisa(widget.project.budgetPaisa),
    );
    _descController = TextEditingController(text: widget.project.description);
    _targetDate = widget.project.targetDate;
    _status = widget.project.status;
  }

  @override
  void dispose() {
    _nameController.dispose();
    _budgetController.dispose();
    _descController.dispose();
    super.dispose();
  }

  Future<void> _pickTargetDate(AppStrings strings) async {
    final DateTime now = DateTime.now();
    final DateTime? picked = await showDatePicker(
      context: context,
      initialDate: _targetDate ?? now,
      firstDate: DateTime(2020, 1, 1),
      lastDate: DateTime(now.year + 10, 12, 31),
      helpText: strings.isBengali ? 'লক্ষ্য তারিখ' : 'Target Date',
    );
    if (picked != null && mounted) {
      setState(() => _targetDate = picked);
    }
  }

  Future<void> _submit(AppStrings strings) async {
    if (_isSaving) {
      return;
    }
    final String name = _nameController.text.trim();
    if (name.isEmpty) {
      setState(() {
        _error = strings.isBengali
            ? 'প্রোজেক্টের নাম লিখুন'
            : 'Please enter a project name';
      });
      return;
    }

    int budgetPaisa = 0;
    final String budgetRaw = _budgetController.text.trim();
    if (budgetRaw.isNotEmpty) {
      final int? parsed = PaisaFormatter.parseToPaisa(budgetRaw);
      if (parsed == null) {
        setState(() {
          _error = strings.isBengali
              ? 'সঠিক বাজেট অঙ্ক লিখুন'
              : 'Please enter a valid budget amount';
        });
        return;
      }
      budgetPaisa = parsed;
    }

    setState(() {
      _isSaving = true;
      _error = null;
    });

    try {
      await ref.read(planningRepositoryProvider).updateProject(
            projectId: widget.project.id,
            name: name,
            description: _descController.text.trim(),
            budgetPaisa: budgetPaisa,
            targetDate: _targetDate,
            status: _status,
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

    return PlanningSheetShell(
      title: strings.isBengali ? 'প্রোজেক্ট সম্পাদনা' : 'Edit Project',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          TextField(
            key: const Key('edit_project_name_input'),
            controller: _nameController,
            decoration: InputDecoration(
              labelText: strings.isBengali ? 'প্রোজেক্টের নাম' : 'Project Name',
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const Key('edit_project_budget_input'),
            controller: _budgetController,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(
              suffixIcon: CalculatorButton(controller: _budgetController),
              labelText: strings.isBengali
                  ? 'লক্ষ্য বাজেট (ঐচ্ছিক)'
                  : 'Target Budget (Optional)',
              prefixText: '$symbol ',
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const Key('edit_project_description_input'),
            controller: _descController,
            maxLines: 2,
            decoration: InputDecoration(
              labelText: strings.isBengali
                  ? 'বিবরণ (ঐচ্ছিক)'
                  : 'Description (Optional)',
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: <Widget>[
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => _pickTargetDate(strings),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(0, 48),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  icon: const Icon(Icons.event_outlined, size: 18),
                  label: Text(
                    _targetDate != null
                        ? formatPlanningDate(_targetDate!, strings, locale)
                        : (strings.isBengali
                            ? 'লক্ষ্য তারিখ (ঐচ্ছিক)'
                            : 'Target Date (Optional)'),
                  ),
                ),
              ),
              if (_targetDate != null) ...<Widget>[
                const SizedBox(width: 8),
                IconButton(
                  onPressed: () => setState(() => _targetDate = null),
                  icon: const Icon(Icons.clear_rounded),
                ),
              ],
            ],
          ),
          if (_error != null) ...<Widget>[
            const SizedBox(height: 12),
            PlanningInlineErrorBanner(message: _error!),
          ],
          const SizedBox(height: 16),
          FilledButton(
            key: const Key('save_edit_project_button'),
            onPressed: _isSaving ? null : () => _submit(strings),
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

class _TaskFormSheet extends ConsumerStatefulWidget {
  const _TaskFormSheet({
    required this.projectId,
    this.existingTask,
  });

  final String projectId;
  final ProjectTaskItem? existingTask;

  @override
  ConsumerState<_TaskFormSheet> createState() => _TaskFormSheetState();
}

class _TaskFormSheetState extends ConsumerState<_TaskFormSheet> {
  late final TextEditingController _nameController;
  late final TextEditingController _budgetController;
  late bool _isCompleted;
  bool _isSaving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final ProjectTaskItem? existing = widget.existingTask;
    _nameController = TextEditingController(text: existing?.name ?? '');
    _budgetController = TextEditingController(
      text: existing != null ? formatEditablePaisa(existing.budgetPaisa) : '',
    );
    _isCompleted = existing?.isCompleted ?? false;
  }

  @override
  void dispose() {
    _nameController.dispose();
    _budgetController.dispose();
    super.dispose();
  }

  Future<void> _submit(AppStrings strings) async {
    if (_isSaving) {
      return;
    }
    final String name = _nameController.text.trim();
    if (name.isEmpty) {
      setState(() {
        _error = strings.isBengali
            ? 'টাস্কের নাম লিখুন'
            : 'Please enter a task name';
      });
      return;
    }

    int budgetPaisa = 0;
    final String budgetRaw = _budgetController.text.trim();
    if (budgetRaw.isNotEmpty) {
      final int? parsed = PaisaFormatter.parseToPaisa(budgetRaw);
      if (parsed == null) {
        setState(() {
          _error = strings.isBengali
              ? 'সঠিক বাজেট অঙ্ক লিখুন'
              : 'Please enter a valid budget amount';
        });
        return;
      }
      budgetPaisa = parsed;
    }

    setState(() {
      _isSaving = true;
      _error = null;
    });

    try {
      final PlanningRepository repo = ref.read(planningRepositoryProvider);
      if (widget.existingTask == null) {
        await repo.createProjectTask(
          projectId: widget.projectId,
          name: name,
          budgetPaisa: budgetPaisa,
        );
      } else {
        await repo.updateProjectTask(
          taskId: widget.existingTask!.id,
          name: name,
          budgetPaisa: budgetPaisa,
          isCompleted: _isCompleted,
        );
      }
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
    final bool isEditing = widget.existingTask != null;

    return PlanningSheetShell(
      title: isEditing
          ? (strings.isBengali ? 'টাস্ক সম্পাদনা' : 'Edit Task')
          : (strings.isBengali ? 'নতুন টাস্ক যোগ করুন' : 'Add Project Task'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          TextField(
            key: const Key('task_name_input'),
            controller: _nameController,
            decoration: InputDecoration(
              labelText: strings.isBengali ? 'টাস্কের নাম' : 'Task Name',
              hintText: strings.isBengali
                  ? 'যেমন: যাতায়াত বা হোটেল বুকিং'
                  : 'e.g. Hotel booking',
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const Key('task_budget_input'),
            controller: _budgetController,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(
              suffixIcon: CalculatorButton(controller: _budgetController),
              labelText: strings.isBengali
                  ? 'পরিকল্পিত বাজেট (ঐচ্ছিক)'
                  : 'Planned Budget (Optional)',
              prefixText: '$symbol ',
            ),
          ),
          if (isEditing) ...<Widget>[
            const SizedBox(height: 8),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(
                strings.isBengali ? 'সম্পন্ন হয়েছে' : 'Completed',
              ),
              value: _isCompleted,
              activeThumbColor: AppColors.incomeGreen,
              onChanged: (bool value) => setState(() => _isCompleted = value),
            ),
          ],
          if (_error != null) ...<Widget>[
            const SizedBox(height: 12),
            PlanningInlineErrorBanner(message: _error!),
          ],
          const SizedBox(height: 16),
          FilledButton(
            key: const Key('save_task_button'),
            onPressed: _isSaving ? null : () => _submit(strings),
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
