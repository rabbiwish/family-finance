import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/models/accounting_models.dart';
import '../../core/money/paisa_formatter.dart';
import '../../core/supabase/supabase_client_provider.dart';
import '../../core/theme/app_theme.dart';
import '../onboarding/onboarding_repository.dart';
import '../transactions/transactions_repository.dart';
import 'dream_goal_models.dart';
import 'dream_goal_repository.dart';

/// Option 2 — 2-Column Visual Circular Progress Ring Grid for Family Dream Goals.
class DreamGoalsScreen extends ConsumerStatefulWidget {
  const DreamGoalsScreen({super.key});

  @override
  ConsumerState<DreamGoalsScreen> createState() => _DreamGoalsScreenState();
}

class _DreamGoalsScreenState extends ConsumerState<DreamGoalsScreen> {
  String _fmt(int paisa, String symbol, AppLocale locale) =>
      PaisaFormatter.format(paisa, symbol: symbol, locale: locale);

  String _fmtCompact(int paisa, String symbol, AppLocale locale) {
    final bool bn = locale == AppLocale.bn;
    final double taka = paisa / 100.0;
    if (taka >= 100000) {
      final double lakh = taka / 100000.0;
      final String s = lakh == lakh.roundToDouble()
          ? lakh.toInt().toString()
          : lakh.toStringAsFixed(1);
      return '$symbol${PaisaFormatter.toLocalizedDigits(s, locale)}${bn ? 'L' : 'L'}';
    }
    if (taka >= 1000) {
      final double k = taka / 1000.0;
      final String s =
          k == k.roundToDouble() ? k.toInt().toString() : k.toStringAsFixed(1);
      return '$symbol${PaisaFormatter.toLocalizedDigits(s, locale)}k';
    }
    return _fmt(paisa, symbol, locale);
  }

  Future<void> _openCreateOrEditGoalSheet({
    DreamGoal? existing,
    required ActiveFamilyContext membership,
    required FamilyLedgerMetadata? meta,
    required AppLocale locale,
  }) async {
    final bool bn = locale == AppLocale.bn;
    final String symbol = membership.family.currencySymbol;
    final TextEditingController titleCtrl =
        TextEditingController(text: existing?.title ?? '');
    final TextEditingController targetCtrl = TextEditingController(
      text: existing != null ? (existing.targetPaisa ~/ 100).toString() : '',
    );
    final TextEditingController savedCtrl = TextEditingController(
      text: existing != null && existing.savedPaisa > 0
          ? (existing.savedPaisa ~/ 100).toString()
          : '',
    );
    final TextEditingController noteCtrl =
        TextEditingController(text: existing?.note ?? '');

    String emoji = existing?.emoji ?? '🕋';
    String colorHex = existing?.colorHex ?? '#0B6E5F';
    DateTime? targetDate = existing?.targetDate;
    String? linkedAccountId = existing?.linkedAccountId;
    bool isSaving = false;

    final List<FamilyAccount> linkableAccounts = meta == null
        ? const <FamilyAccount>[]
        : meta.accounts
            .where(
              (FamilyAccount a) =>
                  !a.isArchived &&
                  !a.isSystem &&
                  a.accountType == AccountType.asset &&
                  (a.subtype == AccountSubtype.savings ||
                      a.subtype == AccountSubtype.bank ||
                      a.subtype == AccountSubtype.mfs ||
                      a.subtype == AccountSubtype.cash),
            )
            .toList();

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.cardWhite,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (BuildContext ctx) {
        return StatefulBuilder(
          builder: (BuildContext ctx, StateSetter setModalState) {
            final MediaQueryData mq = MediaQuery.of(ctx);
            final double bottomInset = (mq.viewInsets.bottom > 0
                    ? mq.viewInsets.bottom
                    : mq.viewPadding.bottom) +
                18;

            return SafeArea(
              top: false,
              child: SingleChildScrollView(
                padding: EdgeInsets.fromLTRB(20, 16, 20, bottomInset),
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
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Text(
                      existing == null
                          ? (bn ? '🌟 নতুন ড্রিম গোল তৈরি করুন' : '🌟 Create Dream Goal')
                          : (bn ? '🌟 ড্রিম গোল এডিট করুন' : '🌟 Edit Dream Goal'),
                      style: TextStyle(
                        fontSize: AppText.title,
                        fontWeight: FontWeight.w800,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    if (existing == null) ...<Widget>[
                      const SizedBox(height: 10),
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: kDreamGoalPresets.map((DreamGoalPreset p) {
                            return Padding(
                              padding: const EdgeInsets.only(right: 8),
                              child: ActionChip(
                                label: Text(
                                  '${p.emoji} ${bn ? p.titleBn : p.titleEn}',
                                  style: const TextStyle(
                                    fontSize: AppText.small,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                onPressed: () => setModalState(() {
                                  emoji = p.emoji;
                                  titleCtrl.text = bn ? p.titleBn : p.titleEn;
                                  colorHex = p.colorHex;
                                }),
                              ),
                            );
                          }).toList(),
                        ),
                      ),
                    ],
                    const SizedBox(height: 12),
                    TextField(
                      key: const Key('goal_title_input'),
                      controller: titleCtrl,
                      decoration: InputDecoration(
                        prefixText: '$emoji ',
                        labelText: bn ? 'গোলের নাম' : 'Goal Title',
                        hintText: bn ? 'যেমন: ওমরাহ ফান্ড ২০২৭' : 'e.g., Umrah Fund 2027',
                      ),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: TextField(
                            key: const Key('goal_target_input'),
                            controller: targetCtrl,
                            keyboardType: TextInputType.number,
                            decoration: InputDecoration(
                              labelText: bn
                                  ? 'লক্ষ্য পরিমাণ ($symbol)'
                                  : 'Target ($symbol)',
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: TextField(
                            key: const Key('goal_saved_input'),
                            controller: savedCtrl,
                            enabled: linkedAccountId == null,
                            keyboardType: TextInputType.number,
                            decoration: InputDecoration(
                              labelText: bn
                                  ? 'ইতিমধ্যে জমানো ($symbol)'
                                  : 'Saved So Far ($symbol)',
                              hintText: '0',
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    // Optional Target Date picker
                    InkWell(
                      onTap: () async {
                        final DateTime now = DateTime.now();
                        final DateTime? picked = await showDatePicker(
                          context: ctx,
                          initialDate: targetDate ??
                              DateTime(now.year + 1, now.month, now.day),
                          firstDate: now,
                          lastDate: DateTime(now.year + 25, 12, 31),
                        );
                        if (picked != null) {
                          setModalState(() => targetDate = picked);
                        }
                      },
                      borderRadius: BorderRadius.circular(12),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 12,
                        ),
                        decoration: BoxDecoration(
                          border: Border.all(color: AppColors.borderSubtle),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Row(
                          children: <Widget>[
                            Icon(
                              Icons.calendar_today_rounded,
                              size: 16,
                              color: AppColors.indigoStart,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                targetDate == null
                                    ? (bn
                                        ? 'লক্ষ্য তারিখ নির্ধারণ করুন (ঐচ্ছিক)'
                                        : 'Set Target Date (Optional)')
                                    : '${bn ? 'লক্ষ্য তারিখ:' : 'Target Date:'} ${PaisaFormatter.toLocalizedDigits('${targetDate!.day}/${targetDate!.month}/${targetDate!.year}', locale)}',
                                style: const TextStyle(
                                  fontSize: AppText.label,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            if (targetDate != null)
                              GestureDetector(
                                onTap: () =>
                                    setModalState(() => targetDate = null),
                                child: Icon(
                                  Icons.close_rounded,
                                  size: 18,
                                  color: AppColors.textSecondary,
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                    if (linkableAccounts.isNotEmpty) ...<Widget>[
                      const SizedBox(height: 10),
                      DropdownButtonFormField<String?>(
                        initialValue: linkedAccountId,
                        isExpanded: true,
                        decoration: InputDecoration(
                          labelText: bn
                              ? 'ব্যাংক / DPS অ্যাকাউন্ট লিঙ্ক (ঐচ্ছিক)'
                              : 'Link Bank / DPS Account (Optional)',
                        ),
                        items: <DropdownMenuItem<String?>>[
                          DropdownMenuItem<String?>(
                            value: null,
                            child: Text(
                              bn
                                  ? 'আলাদা গোল পট (ম্যানুয়াল জমা)'
                                  : 'Standalone Goal Pot (Manual)',
                            ),
                          ),
                          ...linkableAccounts.map(
                            (FamilyAccount a) => DropdownMenuItem<String?>(
                              value: a.id,
                              child: Text(
                                '🔗 ${a.name} (${_fmt(a.balancePaisa, symbol, locale)})',
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ),
                        ],
                        onChanged: (String? v) =>
                            setModalState(() => linkedAccountId = v),
                      ),
                    ],
                    const SizedBox(height: 12),
                    // Ring Color Picker
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: kDreamGoalColorPalette.map((String hex) {
                        final bool sel = hex == colorHex;
                        final Color c = parseGoalColor(hex);
                        return GestureDetector(
                          onTap: () => setModalState(() => colorHex = hex),
                          child: Container(
                            width: 34,
                            height: 34,
                            decoration: BoxDecoration(
                              color: c,
                              shape: BoxShape.circle,
                              border: sel
                                  ? Border.all(color: AppColors.textPrimary, width: 3)
                                  : null,
                            ),
                            child: sel
                                ? const Icon(
                                    Icons.check_rounded,
                                    color: Colors.white,
                                    size: 18,
                                  )
                                : null,
                          ),
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 16),
                    ElevatedButton(
                      key: const Key('goal_save_btn'),
                      onPressed: isSaving
                          ? null
                          : () async {
                              final int? targetPaisa =
                                  PaisaFormatter.parseToPaisa(targetCtrl.text);
                              final int savedPaisa =
                                  PaisaFormatter.parseToPaisa(savedCtrl.text) ??
                                      0;
                              if (titleCtrl.text.trim().isEmpty ||
                                  targetPaisa == null ||
                                  targetPaisa <= 0) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text(
                                      bn
                                          ? 'গোলের নাম এবং সঠিক লক্ষ্য পরিমাণ লিখুন।'
                                          : 'Enter goal title and valid target amount.',
                                    ),
                                  ),
                                );
                                return;
                              }
                              setModalState(() => isSaving = true);
                              try {
                                await ref
                                    .read(dreamGoalRepositoryProvider)
                                    .saveGoal(
                                      familyId: membership.family.id,
                                      goalId: existing?.id,
                                      title: titleCtrl.text.trim(),
                                      emoji: emoji,
                                      colorHex: colorHex,
                                      targetPaisa: targetPaisa,
                                      savedPaisa: savedPaisa,
                                      targetDate: targetDate,
                                      linkedAccountId: linkedAccountId,
                                      note: noteCtrl.text.trim(),
                                      createdByMemberId: membership.member.id,
                                    );
                                invalidateAfterGoalMutation(ref);
                                if (ctx.mounted) Navigator.of(ctx).pop();
                              } catch (e) {
                                setModalState(() => isSaving = false);
                                if (mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(content: Text(e.toString())),
                                  );
                                }
                              }
                            },
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.brandFill,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      child: isSaving
                          ? const SizedBox(
                              height: 18,
                              width: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : Text(
                              bn ? 'গোল সংরক্ষণ করুন' : 'Save Goal',
                              style: const TextStyle(
                                fontSize: AppText.title,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );

    titleCtrl.dispose();
    targetCtrl.dispose();
    savedCtrl.dispose();
    noteCtrl.dispose();
  }

  Future<void> _openGoalDetailAndDepositSheet({
    required DreamGoal goal,
    required Map<String, int> accountBalances,
    required ActiveFamilyContext membership,
    required FamilyLedgerMetadata? meta,
    required AppLocale locale,
  }) async {
    final bool bn = locale == AppLocale.bn;
    final String symbol = membership.family.currencySymbol;
    final int saved = goal.effectiveSavedPaisa(accountBalances);
    final int remaining = goal.remainingPaisa(accountBalances);
    final double prog = goal.progress(accountBalances);
    final int pct = goal.percentInt(accountBalances);
    final int? monthly = goal.suggestedMonthlyPaisa(accountBalances);
    final int? monthsLeft = goal.monthsRemaining();

    final TextEditingController amountCtrl = TextEditingController();
    final TextEditingController noteCtrl = TextEditingController();

    final List<FamilyAccount> fundingAccounts = meta == null
        ? const <FamilyAccount>[]
        : filterAllowedSourceAccounts(meta.accounts, membership.member)
            .where(
              (FamilyAccount a) =>
                  a.accountType == AccountType.asset &&
                  a.id != goal.linkedAccountId,
            )
            .toList();
    String? fromAccountId =
        goal.linkedAccountId != null && fundingAccounts.isNotEmpty
            ? fundingAccounts.first.id
            : null;
    bool isDepositing = false;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.cardWhite,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (BuildContext ctx) {
        return StatefulBuilder(
          builder: (BuildContext ctx, StateSetter setModalState) {
            final MediaQueryData mq = MediaQuery.of(ctx);
            final double bottomInset = (mq.viewInsets.bottom > 0
                    ? mq.viewInsets.bottom
                    : mq.viewPadding.bottom) +
                18;

            return SafeArea(
              top: false,
              child: SingleChildScrollView(
                padding: EdgeInsets.fromLTRB(20, 16, 20, bottomInset),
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
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: <Widget>[
                        _CircularGoalRing(
                          progress: prog,
                          color: goal.color,
                          emoji: goal.emoji,
                          size: 64,
                          strokeWidth: 6,
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Text(
                                goal.title,
                                style: TextStyle(
                                  fontSize: AppText.title,
                                  fontWeight: FontWeight.w800,
                                  color: AppColors.textPrimary,
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                '${_fmt(saved, symbol, locale)} / ${_fmt(goal.targetPaisa, symbol, locale)} (${PaisaFormatter.toLocalizedDigits(pct.toString(), locale)}%)',
                                style: TextStyle(
                                  fontSize: AppText.label,
                                  fontWeight: FontWeight.w700,
                                  color: goal.color,
                                ),
                              ),
                              if (remaining > 0)
                                Text(
                                  '${bn ? 'বাকি:' : 'Remaining:'} ${_fmt(remaining, symbol, locale)}',
                                  style: TextStyle(
                                    fontSize: AppText.small,
                                    color: AppColors.textSecondary,
                                  ),
                                ),
                            ],
                          ),
                        ),
                        IconButton(
                          tooltip: bn ? 'এডিট' : 'Edit',
                          icon: const Icon(Icons.edit_outlined, size: 20),
                          onPressed: () {
                            Navigator.of(ctx).pop();
                            _openCreateOrEditGoalSheet(
                              existing: goal,
                              membership: membership,
                              meta: meta,
                              locale: locale,
                            );
                          },
                        ),
                        IconButton(
                          tooltip: bn ? 'ডিলিট' : 'Delete',
                          icon: Icon(
                            Icons.delete_outline_rounded,
                            size: 20,
                            color: AppColors.expenseRed,
                          ),
                          onPressed: () async {
                            await ref
                                .read(dreamGoalRepositoryProvider)
                                .deleteGoal(goal.id);
                            invalidateAfterGoalMutation(ref, goalId: goal.id);
                            if (ctx.mounted) Navigator.of(ctx).pop();
                          },
                        ),
                      ],
                    ),
                    if (monthly != null &&
                        monthly > 0 &&
                        monthsLeft != null) ...<Widget>[
                      const SizedBox(height: 12),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 9,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.tealSoft,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: AppColors.tealLine),
                        ),
                        child: Text(
                          bn
                              ? '💡 প্রতি মাসে ${_fmt(monthly, symbol, locale)} জমালে ${PaisaFormatter.toLocalizedDigits(monthsLeft.toString(), locale)} মাসে লক্ষ্য পূর্ণ হবে!'
                              : '💡 Save ${_fmt(monthly, symbol, locale)}/month to reach your goal in $monthsLeft month(s)!',
                          style: TextStyle(
                            fontSize: AppText.small,
                            fontWeight: FontWeight.w700,
                            color: AppColors.indigoStart,
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(height: 14),
                    Text(
                      bn ? '+ টাকা জমান' : '+ Add Deposit',
                      style: TextStyle(
                        fontSize: AppText.body,
                        fontWeight: FontWeight.w800,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      key: const Key('goal_deposit_amount_input'),
                      controller: amountCtrl,
                      keyboardType: TextInputType.number,
                      decoration: InputDecoration(
                        labelText: bn ? 'জমার পরিমাণ ($symbol)' : 'Amount ($symbol)',
                        hintText: '0',
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: noteCtrl,
                      decoration: InputDecoration(
                        labelText: bn ? 'নোট (ঐচ্ছিক)' : 'Note (Optional)',
                      ),
                    ),
                    if (goal.linkedAccountId != null &&
                        fundingAccounts.isNotEmpty) ...<Widget>[
                      const SizedBox(height: 10),
                      DropdownButtonFormField<String?>(
                        initialValue: fromAccountId,
                        isExpanded: true,
                        decoration: InputDecoration(
                          labelText: bn
                              ? 'যে অ্যাকাউন্ট থেকে ট্রান্সফার হবে'
                              : 'Transfer From Account',
                        ),
                        items: fundingAccounts
                            .map(
                              (FamilyAccount a) => DropdownMenuItem<String?>(
                                value: a.id,
                                child: Text(
                                  '${a.name} (${_fmt(a.balancePaisa, symbol, locale)})',
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            )
                            .toList(),
                        onChanged: (String? v) =>
                            setModalState(() => fromAccountId = v),
                      ),
                    ],
                    const SizedBox(height: 16),
                    ElevatedButton(
                      key: const Key('goal_confirm_deposit_btn'),
                      onPressed: isDepositing
                          ? null
                          : () async {
                              final int? paisa =
                                  PaisaFormatter.parseToPaisa(amountCtrl.text);
                              if (paisa == null || paisa <= 0) return;
                              setModalState(() => isDepositing = true);
                              try {
                                await ref
                                    .read(dreamGoalRepositoryProvider)
                                    .contribute(
                                      goalId: goal.id,
                                      amountPaisa: paisa,
                                      note: noteCtrl.text.trim(),
                                      fromAccountId: fromAccountId,
                                    );
                                invalidateAfterGoalMutation(
                                  ref,
                                  goalId: goal.id,
                                );
                                if (ctx.mounted) Navigator.of(ctx).pop();
                              } catch (e) {
                                setModalState(() => isDepositing = false);
                                if (mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(content: Text(e.toString())),
                                  );
                                }
                              }
                            },
                      style: ElevatedButton.styleFrom(
                        backgroundColor: goal.color,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      child: isDepositing
                          ? const SizedBox(
                              height: 18,
                              width: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : Text(
                              bn ? '✓ টাকা জমা করুন' : '✓ Confirm Deposit',
                              style: const TextStyle(
                                fontSize: AppText.title,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );

    amountCtrl.dispose();
    noteCtrl.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final AppLocale locale = ref.watch(appLocaleProvider);
    final bool bn = locale == AppLocale.bn;
    final ActiveFamilyContext? membership =
        ref.watch(currentMembershipProvider).value;
    final FamilyLedgerMetadata? meta =
        ref.watch(familyLedgerMetadataProvider).value;
    final AsyncValue<List<DreamGoal>> goalsAsync =
        ref.watch(dreamGoalsProvider);

    final String symbol = membership?.family.currencySymbol ?? '৳';
    final Map<String, int> accountBalances = <String, int>{
      for (final FamilyAccount a in (meta?.accounts ?? const <FamilyAccount>[]))
        a.id: a.balancePaisa,
    };

    final MediaQueryData mq = MediaQuery.of(context);
    final double bottomBarPad = mq.viewPadding.bottom + 12;

    return Scaffold(
      backgroundColor: AppColors.canvasTop,
      appBar: AppBar(
        backgroundColor: AppColors.headerFill,
        systemOverlayStyle: SystemUiOverlayStyle.light,
        foregroundColor: Colors.white,
        elevation: 0,
        title: Text(
          bn ? '🌟 ড্রিম গোলস' : '🌟 Dream Goals',
          style: const TextStyle(fontSize: AppText.title, fontWeight: FontWeight.w800),
        ),
        actions: <Widget>[
          if (membership != null)
            IconButton(
              key: const Key('goals_appbar_add_btn'),
              icon: const Icon(Icons.add_circle_outline_rounded),
              onPressed: () => _openCreateOrEditGoalSheet(
                membership: membership,
                meta: meta,
                locale: locale,
              ),
            ),
        ],
      ),
      body: goalsAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (Object err, StackTrace _) => Center(
          child: Text(
            bn ? 'ড্রিম গোলস লোড করা যায়নি।' : 'Unable to load dream goals.',
          ),
        ),
        data: (List<DreamGoal> goals) {
          final int totalSaved = goals.fold<int>(
            0,
            (int sum, DreamGoal g) =>
                sum + g.effectiveSavedPaisa(accountBalances),
          );
          final int totalTarget = goals.fold<int>(
            0,
            (int sum, DreamGoal g) => sum + g.targetPaisa,
          );
          final int overallPct = totalTarget > 0
              ? ((totalSaved / totalTarget).clamp(0.0, 1.0) * 100).round()
              : 0;

          return Column(
            children: <Widget>[
              Expanded(
                child: RefreshIndicator(
                  color: AppColors.indigoStart,
                  onRefresh: () => ref.refresh(dreamGoalsProvider.future),
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(16, 14, 16, 20),
                    children: <Widget>[
                      // Compact Summary Banner
                      Container(
                        key: const Key('goals_summary_card'),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 14,
                        ),
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: <Color>[
                              AppColors.heroDeep,
                              AppColors.heroStart,
                              AppColors.heroTint(const Color(0xFF0284C7)),
                            ],
                          ),
                          borderRadius: BorderRadius.circular(18),
                        ),
                        child: Row(
                          children: <Widget>[
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: <Widget>[
                                  Text(
                                    bn
                                        ? 'মোট ড্রিম ফান্ড (${PaisaFormatter.toLocalizedDigits(goals.length.toString(), locale)}টি গোল)'
                                        : 'Total Dream Fund (${goals.length} goals)',
                                    style: TextStyle(
                                      fontSize: AppText.small,
                                      fontWeight: FontWeight.w600,
                                      color:
                                          Colors.white.withValues(alpha: 0.92),
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    _fmt(totalSaved, symbol, locale),
                                    style: const TextStyle(
                                      fontSize: AppText.heading,
                                      fontWeight: FontWeight.w800,
                                      color: Color(0xFFFDE68A),
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    '${bn ? 'লক্ষ্য:' : 'Target:'} ${_fmt(totalTarget, symbol, locale)}',
                                    style: TextStyle(
                                      fontSize: AppText.small,
                                      color:
                                          Colors.white.withValues(alpha: 0.88),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 8,
                              ),
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(alpha: 0.18),
                                borderRadius: BorderRadius.circular(14),
                              ),
                              child: Text(
                                '${PaisaFormatter.toLocalizedDigits(overallPct.toString(), locale)}%',
                                style: const TextStyle(
                                  fontSize: AppText.heading,
                                  fontWeight: FontWeight.w800,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 16),

                      // Option 2: 2-Column Circular Progress Ring Grid
                      if (goals.isEmpty)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 20,
                            vertical: 30,
                          ),
                          decoration: BoxDecoration(
                            color: AppColors.cardWhite,
                            borderRadius: BorderRadius.circular(18),
                            border: Border.all(color: AppColors.borderSubtle),
                          ),
                          child: Column(
                            children: <Widget>[
                              const Text('🌟', style: TextStyle(fontSize: AppText.display)),
                              const SizedBox(height: 10),
                              Text(
                                bn
                                    ? 'এখনো কোনো ড্রিম গোল যোগ করা হয়নি'
                                    : 'No Dream Goals yet',
                                style: TextStyle(
                                  fontSize: AppText.title,
                                  fontWeight: FontWeight.w800,
                                  color: AppColors.textPrimary,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                bn
                                    ? 'ওমরাহ, ফ্ল্যাট ডিপোজিট, গাড়ি বা ইমার্জেন্সি ফান্ড — আপনার পরিবারের প্রথম স্বপ্নটি তৈরি করুন!'
                                    : 'Umrah, Home, Car, or Emergency Fund — start your first family savings goal!',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: AppText.label,
                                  color: AppColors.textSecondary,
                                  height: 1.4,
                                ),
                              ),
                            ],
                          ),
                        )
                      else
                        GridView.builder(
                          key: const Key('goals_ring_grid'),
                          shrinkWrap: true,
                          physics: const NeverScrollableScrollPhysics(),
                          itemCount: goals.length,
                          gridDelegate:
                              const SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: 2,
                            crossAxisSpacing: 12,
                            mainAxisSpacing: 12,
                            childAspectRatio: 0.76,
                          ),
                          itemBuilder: (BuildContext _, int i) {
                            final DreamGoal g = goals[i];
                            final int saved =
                                g.effectiveSavedPaisa(accountBalances);
                            final double prog = g.progress(accountBalances);
                            final int pct = g.percentInt(accountBalances);
                            final bool done = g.isCompleted(accountBalances);

                            return InkWell(
                              key: Key('goal_ring_card_${g.id}'),
                              borderRadius: BorderRadius.circular(18),
                              onTap: membership == null
                                  ? null
                                  : () => _openGoalDetailAndDepositSheet(
                                        goal: g,
                                        accountBalances: accountBalances,
                                        membership: membership,
                                        meta: meta,
                                        locale: locale,
                                      ),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 11,
                                ),
                                decoration: BoxDecoration(
                                  color: AppColors.cardWhite,
                                  borderRadius: BorderRadius.circular(18),
                                  border: Border.all(
                                    color: done
                                        ? g.color.withValues(alpha: 0.5)
                                        : AppColors.borderSubtle,
                                    width: done ? 1.5 : 1,
                                  ),
                                  boxShadow: <BoxShadow>[
                                    BoxShadow(
                                      color: Colors.black.withValues(alpha: 0.03),
                                      blurRadius: 10,
                                      offset: const Offset(0, 4),
                                    ),
                                  ],
                                ),
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: <Widget>[
                                    _CircularGoalRing(
                                      progress: prog,
                                      color: g.color,
                                      emoji: g.emoji,
                                      size: 68,
                                      strokeWidth: 6.5,
                                    ),
                                    const SizedBox(height: 10),
                                    Text(
                                      g.title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      textAlign: TextAlign.center,
                                      style: TextStyle(
                                        fontSize: AppText.body,
                                        fontWeight: FontWeight.w800,
                                        color: AppColors.textPrimary,
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      done
                                          ? '🎉 ${PaisaFormatter.toLocalizedDigits('100', locale)}%'
                                          : '${PaisaFormatter.toLocalizedDigits(pct.toString(), locale)}%',
                                      style: TextStyle(
                                        fontSize: AppText.body,
                                        fontWeight: FontWeight.w800,
                                        color: g.color,
                                      ),
                                    ),
                                    const SizedBox(height: 3),
                                    Text(
                                      '${_fmtCompact(saved, symbol, locale)} / ${_fmtCompact(g.targetPaisa, symbol, locale)}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: AppText.small,
                                        fontWeight: FontWeight.w600,
                                        color: AppColors.textSecondary,
                                      ),
                                    ),
                                    if (g.linkedAccountId != null) ...<Widget>[
                                      const SizedBox(height: 4),
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 6,
                                          vertical: 2,
                                        ),
                                        decoration: BoxDecoration(
                                          color: AppColors.tealSoft,
                                          borderRadius:
                                              BorderRadius.circular(999),
                                        ),
                                        child: Text(
                                          bn ? '🔗 লাইভ' : '🔗 Live',
                                          style: TextStyle(
                                            fontSize: AppText.caption,
                                            fontWeight: FontWeight.w700,
                                            color: AppColors.indigoStart,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
                    ],
                  ),
                ),
              ),

              // Sticky Bottom CTA
              if (membership != null)
                Container(
                  padding: EdgeInsets.fromLTRB(16, 10, 16, bottomBarPad),
                  decoration: BoxDecoration(
                    color: AppColors.cardWhite,
                    border: Border(
                      top: BorderSide(color: AppColors.borderSubtle),
                    ),
                  ),
                  child: SizedBox(
                    width: double.infinity,
                    child: ElevatedButton.icon(
                      key: const Key('goals_add_footer_btn'),
                      onPressed: () => _openCreateOrEditGoalSheet(
                        membership: membership,
                        meta: meta,
                        locale: locale,
                      ),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.brandFill,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      icon: const Icon(Icons.add_rounded, size: 20),
                      label: Text(
                        bn ? 'নতুন গোল যোগ করুন' : 'Add New Goal',
                        style: const TextStyle(
                          fontSize: AppText.body,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

class _CircularGoalRing extends StatelessWidget {
  const _CircularGoalRing({
    required this.progress,
    required this.color,
    required this.emoji,
    required this.size,
    required this.strokeWidth,
  });

  final double progress;
  final Color color;
  final String emoji;
  final double size;
  final double strokeWidth;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _GoalRingPainter(
          progress: progress,
          color: color,
          strokeWidth: strokeWidth,
        ),
        child: Center(
          child: Text(
            emoji,
            style: TextStyle(fontSize: size * 0.36),
          ),
        ),
      ),
    );
  }
}

class _GoalRingPainter extends CustomPainter {
  _GoalRingPainter({
    required this.progress,
    required this.color,
    required this.strokeWidth,
  });

  final double progress;
  final Color color;
  final double strokeWidth;

  @override
  void paint(Canvas canvas, Size size) {
    final Offset center = Offset(size.width / 2, size.height / 2);
    final double radius = (math.min(size.width, size.height) - strokeWidth) / 2;

    final Paint trackPaint = Paint()
      ..color = AppColors.borderSubtle
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth;

    canvas.drawCircle(center, radius, trackPaint);

    if (progress > 0) {
      final Paint progressPaint = Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth
        ..strokeCap = StrokeCap.round;

      final double sweep = 2 * math.pi * progress.clamp(0.0, 1.0);
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: radius),
        -math.pi / 2,
        sweep,
        false,
        progressPaint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _GoalRingPainter old) =>
      old.progress != progress ||
      old.color != color ||
      old.strokeWidth != strokeWidth;
}
