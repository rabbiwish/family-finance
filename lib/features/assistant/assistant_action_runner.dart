import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/models/accounting_models.dart';
import '../../core/network/offline_error.dart';
import '../../core/supabase/supabase_client_provider.dart';
import '../dashboard/dashboard_provider.dart';
import '../dues/dues_models.dart';
import '../dues/dues_repository.dart';
import '../goals/dream_goal_repository.dart';
import '../onboarding/onboarding_repository.dart';
import '../planning/planning_models.dart';
import '../planning/planning_repository.dart';
import '../recurring/recurring_bill_models.dart';
import '../recurring/recurring_bill_repository.dart';
import '../reports/reports_repository.dart';
import '../settings/member_limits_screen.dart';
import '../transactions/transactions_repository.dart';
import 'ai_assistant_models.dart';

/// Takes back what one confirmed card saved.
typedef AssistantUndo = Future<void> Function();

/// The card cannot be saved as it stands; the text is ready for the user.
class AssistantActionException implements Exception {
  const AssistantActionException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// The signed-in member's own cash, else any own wallet, else any wallet.
FamilyAccount? preferredPersonalWallet(
  List<FamilyAccount> accounts,
  String? memberId,
) {
  final List<FamilyAccount> wallets = accounts
      .where(isAssistantWallet)
      .toList();
  final Iterable<FamilyAccount> own = wallets.where(
    (FamilyAccount a) => a.ownerMemberId == memberId && memberId != null,
  );
  return own
          .where((FamilyAccount a) => a.subtype == AccountSubtype.cash)
          .firstOrNull ??
      own.firstOrNull ??
      wallets.firstOrNull;
}

bool isAssistantWallet(FamilyAccount a) =>
    !a.isArchived &&
    !a.isSystem &&
    ((a.accountType == AccountType.asset &&
            (a.subtype == AccountSubtype.cash ||
                a.subtype == AccountSubtype.bank ||
                a.subtype == AccountSubtype.mfs)) ||
        (a.accountType == AccountType.liability &&
            a.subtype == AccountSubtype.creditCard));

/// Saves a card the user confirmed. Everything goes through the same
/// repositories as the rest of the app, so roles and month locks apply.
class AssistantActionRunner {
  AssistantActionRunner(this._ref, {required this.bn});

  final WidgetRef _ref;
  final bool bn;

  /// [clientTxId] must stay the same when one card is tried again, so a lost
  /// reply can never record the entry twice. Returns how to undo, if possible.
  Future<AssistantUndo?> run(AssistantAction action, String clientTxId) async {
    final ActiveFamilyContext? membership = _ref
        .read(currentMembershipProvider)
        .value;
    final FamilyLedgerMetadata? metadata = _ref
        .read(familyLedgerMetadataProvider)
        .value;
    if (membership == null || metadata == null) {
      throw AssistantActionException(
        bn
            ? 'পরিবারের তথ্য এখনো আসেনি, একটু পরে চেষ্টা করুন।'
            : 'Family data is still loading. Try again shortly.',
      );
    }
    final AssistantUndo? undo = await _save(
      action,
      clientTxId,
      membership,
      metadata,
    );
    _refresh();
    return undo == null
        ? null
        : () async {
            await undo();
            _refresh();
          };
  }

  Future<AssistantUndo?> _save(
    AssistantAction action,
    String clientTxId,
    ActiveFamilyContext membership,
    FamilyLedgerMetadata metadata,
  ) async {
    final String familyId = membership.family.id;
    final String memberId = membership.member.id;
    final String? wallet = preferredPersonalWallet(
      metadata.accounts,
      memberId,
    )?.id;
    final DateTime parsed =
        DateTime.tryParse(action.entryDate) ?? DateTime.now();
    final DateTime date = DateTime(parsed.year, parsed.month, parsed.day);
    final TransactionsRepository ledger = _ref.read(
      transactionsRepositoryProvider,
    );
    final PlanningRepository planning = _ref.read(planningRepositoryProvider);

    AssistantUndo voidEntry(String id) =>
        () async => ledger.voidOrReplaceTransaction(entryId: id);

    switch (action.actionType) {
      case AssistantActionType.transaction:
        final String id = await ledger.postTransaction(
          _entry(action, clientTxId, familyId, date, wallet, memberId),
        );
        return voidEntry(id);

      case AssistantActionType.editEntry:
        await ledger.voidOrReplaceTransaction(
          entryId: action.entryId,
          newClientTxId: clientTxId,
          replacement: _entry(
            action,
            clientTxId,
            familyId,
            date,
            wallet,
            memberId,
          ),
        );
        return null;

      case AssistantActionType.voidEntry:
        await ledger.voidOrReplaceTransaction(entryId: action.entryId);
        return null;

      case AssistantActionType.shoppingList:
        final String fallback =
            metadata.accounts
                .where(
                  (FamilyAccount a) =>
                      !a.isArchived && a.accountType == AccountType.expense,
                )
                .firstOrNull
                ?.id ??
            '';
        final String listId = await planning.createShoppingList(
          familyId: familyId,
          title: action.title.isNotEmpty
              ? action.title
              : (bn ? 'আজকের বাজারের লিস্ট' : 'Shopping List'),
          shoppingDate: date,
        );
        try {
          for (final AssistantShoppingItem item in action.shoppingItems) {
            await planning.upsertShoppingItem(
              shoppingListId: listId,
              itemName: item.name,
              quantityLabel: item.quantity,
              expenseAccountId: item.categoryId.isNotEmpty
                  ? item.categoryId
                  : fallback,
              estimatedPaisa: item.estimatedPaisa,
            );
          }
        } catch (_) {
          // No half-made lists: trying again would create a second one.
          await planning.deleteShoppingList(listId);
          rethrow;
        }
        return () => planning.deleteShoppingList(listId);

      case AssistantActionType.shoppingBought:
        Future<void> mark(bool bought) async {
          for (final Map<String, dynamic> i in action.boughtItems) {
            await planning.upsertShoppingItem(
              shoppingListId: i['list_id'].toString(),
              itemId: i['id'].toString(),
              itemName: i['name'].toString(),
              quantityLabel: (i['quantity'] ?? '').toString(),
              expenseAccountId: i['category_id'].toString(),
              estimatedPaisa: (i['estimated_paisa'] as num?)?.toInt() ?? 0,
              actualPaisa: (i['actual_paisa'] as num?)?.toInt() ?? 0,
              isBought: bought,
            );
          }
        }

        await mark(true);
        return () => mark(false);

      case AssistantActionType.project:
        await planning.createProject(
          familyId: familyId,
          name: action.title.isNotEmpty
              ? action.title
              : (bn ? 'নতুন প্রজেক্ট' : 'New Project'),
          description: action.note,
          budgetPaisa: action.amountPaisa,
        );
        return null;

      case AssistantActionType.personalDue:
        final String person = action.personName.trim();
        if (person.isEmpty) {
          throw AssistantActionException(
            bn ? 'কার সাথে, সেই নামটা লিখুন।' : 'Add the person\'s name.',
          );
        }
        _requireAmount(action);
        final DuesRepository dues = _ref.read(duesRepositoryProvider);
        final DueContact? known = (await dues.listContacts(familyId))
            .where(
              (DueContact c) =>
                  c.name.trim().toLowerCase() == person.toLowerCase(),
            )
            .firstOrNull;
        final String id = await dues.record(
          familyId: familyId,
          clientTxId: clientTxId,
          contactId:
              known?.id ??
              await dues.saveContact(
                familyId: familyId,
                data: <String, dynamic>{'name': person},
              ),
          action: DueAction.fromCode(action.dueAction),
          amountPaisa: action.amountPaisa,
          cashAccountId: action.fromAccountId.isNotEmpty
              ? action.fromAccountId
              : (action.toAccountId.isNotEmpty ? action.toAccountId : wallet),
          date: date,
          description: action.note.isNotEmpty ? action.note : action.title,
          attributedMemberId: memberId,
        );
        return voidEntry(id);

      case AssistantActionType.dreamGoal:
        _requireAmount(action);
        final DreamGoalRepository goals = _ref.read(
          dreamGoalRepositoryProvider,
        );
        final String id = await goals.saveGoal(
          familyId: familyId,
          title: action.title.isNotEmpty
              ? action.title
              : (bn ? 'নতুন ড্রিম গোল' : 'New Dream Goal'),
          emoji: action.emoji.isNotEmpty ? action.emoji : '🌟',
          colorHex: '#0B6E5F',
          targetPaisa: action.amountPaisa,
          savedPaisa: 0,
          note: action.note,
          createdByMemberId: memberId,
        );
        return () => goals.deleteGoal(id);

      case AssistantActionType.goalSave:
        _requireAmount(action);
        await _ref
            .read(dreamGoalRepositoryProvider)
            .contribute(
              goalId: action.goalId,
              amountPaisa: action.amountPaisa,
              contributedOn: date,
              note: action.note,
              fromAccountId: action.fromAccountId.isNotEmpty
                  ? action.fromAccountId
                  : null,
            );
        return null;

      case AssistantActionType.setBudget:
        final int before =
            (await planning.fetchMonthlyBudgets(familyId, action.yearMonth))
                .categories
                .where(
                  (MonthlyBudgetCategory c) => c.accountId == action.categoryId,
                )
                .firstOrNull
                ?.budgetPaisa ??
            0;
        Future<void> set(int paisa) => planning.upsertMonthlyBudget(
          familyId: familyId,
          yearMonth: action.yearMonth,
          accountId: action.categoryId,
          budgetPaisa: paisa,
        );
        await set(action.amountPaisa);
        return () => set(before);

      case AssistantActionType.setMemberLimit:
        final SupabaseClient? client = _ref.read(supabaseClientProvider);
        if (client == null) return null;
        final List<MemberSpending>? rows = await _ref.read(
          memberSpendingProvider.future,
        );
        final MemberSpending? before = rows
            ?.where(
              (MemberSpending m) => m.memberId == action.attributedMemberId,
            )
            .firstOrNull;
        Future<void> set(int paisa) => client.rpc(
          'set_member_monthly_limit',
          params: <String, dynamic>{
            'p_member_id': action.attributedMemberId,
            'p_limit_paisa': paisa,
          },
        );
        await set(action.amountPaisa);
        return before == null ? null : () => set(before.limitPaisa ?? 0);

      case AssistantActionType.recurringBill:
        final String from = action.fromAccountId.isNotEmpty
            ? action.fromAccountId
            : (wallet ?? '');
        if (from.isEmpty || action.categoryId.isEmpty) {
          throw AssistantActionException(
            bn ? 'খাত আর অ্যাকাউন্ট বেছে নিন।' : 'Pick a category and account.',
          );
        }
        final RecurringBillRepository bills = _ref.read(
          recurringBillRepositoryProvider,
        );
        final RecurringBill bill = await bills.createBill(
          familyId: familyId,
          title: action.title,
          amountPaisa: action.amountPaisa,
          categoryAccountId: action.categoryId,
          paymentAccountId: from,
          frequency: RecurringFrequency.fromCode(
            action.extra['frequency']?.toString(),
          ),
          dueDay: action.dueDay,
          dueMonth: (action.extra['due_month'] as num?)?.toInt(),
          note: action.note,
        );
        return () => bills.deleteBill(bill.id);
    }
  }

  void _requireAmount(AssistantAction action) {
    if (action.amountPaisa <= 0) {
      throw AssistantActionException(
        bn ? 'টাকার পরিমাণ লিখুন।' : 'Enter the amount.',
      );
    }
  }

  PostTransactionRequest _entry(
    AssistantAction action,
    String clientTxId,
    String familyId,
    DateTime date,
    String? wallet,
    String memberId,
  ) {
    _requireAmount(action);
    String? pick(String id, [String? fallback]) =>
        id.isNotEmpty ? id : fallback;
    final TxKind kind = switch (action.txKind) {
      'INCOME' => TxKind.income,
      'TRANSFER' => TxKind.transfer,
      _ => TxKind.expense,
    };
    final String? from = kind == TxKind.income
        ? pick(action.categoryId)
        : pick(action.fromAccountId, wallet);
    final String? to = switch (kind) {
      TxKind.income => pick(action.toAccountId, wallet),
      TxKind.transfer => pick(action.toAccountId),
      _ => pick(action.categoryId),
    };
    if (from == null || to == null || from == to) {
      throw AssistantActionException(
        kind == TxKind.transfer
            ? (bn
                  ? 'কোন অ্যাকাউন্ট থেকে কোথায়, দুটোই বেছে নিন।'
                  : 'Pick both the source and destination accounts.')
            : (bn ? 'আগে খাতটা বেছে নিন।' : 'Pick the category first.'),
      );
    }
    return PostTransactionRequest(
      familyId: familyId,
      clientTxId: clientTxId,
      txKind: kind,
      amountPaisa: action.amountPaisa,
      fromAccountId: from,
      toAccountId: to,
      entryDate: date,
      description: action.note.isNotEmpty || action.entryId.isNotEmpty
          ? action.note
          : action.title,
      attributedMemberId: action.attributedMemberId.isNotEmpty
          ? action.attributedMemberId
          : memberId,
      feePaisa: action.feePaisa,
    );
  }

  void _refresh() {
    _ref
      ..invalidate(dashboardSummaryProvider)
      ..invalidate(familyLedgerMetadataProvider)
      ..invalidate(transactionsListProvider)
      ..invalidate(monthlyReportProvider)
      ..invalidate(periodReportProvider)
      ..invalidate(monthlyBudgetsProvider)
      ..invalidate(projectsOverviewProvider)
      ..invalidate(shoppingListsProvider)
      ..invalidate(duesProvider)
      ..invalidate(dueHistoryProvider)
      ..invalidate(dreamGoalsProvider)
      ..invalidate(dreamGoalContributionsProvider)
      ..invalidate(recurringBillsProvider)
      ..invalidate(memberSpendingProvider);
  }
}

/// Plain words for the reasons the server refuses a change.
String assistantSaveError(Object e, {required bool bn}) {
  if (e is AssistantActionException) return e.message;
  final String m = e is PostgrestException ? e.message : e.toString();
  bool has(String code) => m.contains(code);
  if (has('MONTH_LOCKED')) {
    return bn ? 'এই মাস লক করা আছে।' : 'This month is locked.';
  }
  if (has('FORBIDDEN_HEAD_ONLY')) {
    return bn
        ? 'এটা শুধু পরিবার-প্রধান বদলাতে পারেন।'
        : 'Only the family head can change this.';
  }
  if (has('FORBIDDEN_OTHER_MEMBER_ENTRY')) {
    return bn
        ? 'অন্যের লেখা এন্ট্রি বদলানো যায় না।'
        : 'You cannot change someone else\'s entry.';
  }
  if (has('EDIT_WINDOW_EXPIRED')) {
    return bn
        ? '২৪ ঘণ্টা পার হয়ে গেছে, প্রধানকে বদলাতে বলুন।'
        : 'More than 24 hours have passed. Ask the family head.';
  }
  if (has('ALREADY_VOIDED')) {
    return bn
        ? 'এন্ট্রিটা আগেই বদলানো বা বাতিল হয়েছে।'
        : 'This entry was already changed or cancelled.';
  }
  if (isOfflineError(e)) {
    return bn
        ? 'ইন্টারনেট নেই। সংযোগ এলে আবার চাপুন।'
        : 'No internet. Tap again when you are connected.';
  }
  return bn
      ? 'সেভ করা যায়নি, আবার চেষ্টা করুন।'
      : 'Could not save. Try again.';
}
