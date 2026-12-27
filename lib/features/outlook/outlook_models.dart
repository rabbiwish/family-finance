import 'package:flutter/foundation.dart';

import '../../core/models/accounting_models.dart';
import '../credit_cards/credit_card_emi_models.dart';
import '../credit_cards/credit_card_models.dart';
import '../dues/dues_models.dart';
import '../loans/loan_models.dart';
import '../recurring/recurring_bill_models.dart';

int _int(Object? v) =>
    v is num ? v.toInt() : int.tryParse(v?.toString() ?? '') ?? 0;

int? _intOrNull(Object? v) => v == null ? null : _int(v);

Map<String, int> _intMap(Object? v) => <String, int>{
  if (v is Map)
    for (final MapEntry<dynamic, dynamic> e in v.entries)
      e.key.toString(): _int(e.value),
};

/// The few numbers only the family knows. The head can change them.
@immutable
class OutlookSettings {
  const OutlookSettings({
    this.monthlyIncomePaisa,
    this.targetMonths = 3,
    this.monthlyNeedPaisa,
    this.fundAccountIds,
  });

  factory OutlookSettings.fromJson(Map<String, dynamic> j) => OutlookSettings(
    monthlyIncomePaisa: _intOrNull(j['monthly_income_paisa']),
    targetMonths: _intOrNull(j['target_months']) ?? 3,
    monthlyNeedPaisa: _intOrNull(j['monthly_need_paisa']),
    fundAccountIds: (j['fund_account_ids'] as List<dynamic>?)
        ?.map((dynamic e) => e.toString())
        .toSet(),
  );

  /// Usual income of a month; `null` until someone enters it.
  final int? monthlyIncomePaisa;

  /// Emergency fund target, in months of spending.
  final int targetMonths;

  /// Typed-in need of a month; `null` = worked out from the ledger.
  final int? monthlyNeedPaisa;

  /// Accounts that count as the emergency fund; `null` = cash, bank, wallet.
  final Set<String>? fundAccountIds;
}

/// What the server works out from the ledger (`get_outlook_inputs`).
@immutable
class OutlookInputs {
  const OutlookInputs({
    this.sampleDays = 0,
    this.liquidSpentPaisa = 0,
    this.cardSpentPaisa = const <String, int>{},
    this.oneOffCount = 0,
    this.oneOffPaisa = 0,
    this.monthIncomePaisa = 0,
    this.lastBillPaisa = const <String, int>{},
    this.settings = const OutlookSettings(),
  });

  factory OutlookInputs.fromJson(Map<String, dynamic> j) => OutlookInputs(
    sampleDays: _int(j['sample_days']),
    liquidSpentPaisa: _int(j['liquid_paisa']),
    cardSpentPaisa: _intMap(j['card_paisa']),
    oneOffCount: _int(j['one_off_count']),
    oneOffPaisa: _int(j['one_off_paisa']),
    monthIncomePaisa: _int(j['month_income_paisa']),
    lastBillPaisa: _intMap(j['bill_paisa']),
    settings: j['settings'] is Map
        ? OutlookSettings.fromJson(
            Map<String, dynamic>.from(j['settings'] as Map),
          )
        : const OutlookSettings(),
  );

  /// Fewer days than this say too little about a usual day.
  static const int minDays = 7;

  final int sampleDays;

  /// Everyday spending from cash, bank and wallets over [sampleDays].
  final int liquidSpentPaisa;

  /// The same, paid by credit card, per card account.
  final Map<String, int> cardSpentPaisa;

  /// Unusually big single purchases left out of the two above.
  final int oneOffCount;
  final int oneOffPaisa;
  final int monthIncomePaisa;

  /// Last known amount of bills without a fixed amount, per bill.
  final Map<String, int> lastBillPaisa;
  final OutlookSettings settings;

  bool get hasUsualDay => sampleDays >= minDays;
  int get dailyLiquidPaisa => hasUsualDay ? liquidSpentPaisa ~/ sampleDays : 0;
  int dailyCardPaisa(String accountId) =>
      hasUsualDay ? (cardSpentPaisa[accountId] ?? 0) ~/ sampleDays : 0;
  int get dailyAllPaisa =>
      dailyLiquidPaisa +
      cardSpentPaisa.keys.fold<int>(0, (int s, String k) => s + dailyCardPaisa(k));

  OutlookInputs withSettings(OutlookSettings s) => OutlookInputs(
    sampleDays: sampleDays,
    liquidSpentPaisa: liquidSpentPaisa,
    cardSpentPaisa: cardSpentPaisa,
    oneOffCount: oneOffCount,
    oneOffPaisa: oneOffPaisa,
    monthIncomePaisa: monthIncomePaisa,
    lastBillPaisa: lastBillPaisa,
    settings: s,
  );
}

/// Everything both calculations need, loaded together: an estimate that
/// silently misses the cards or loans would look better than it is.
@immutable
class OutlookData {
  const OutlookData({
    required this.inputs,
    this.accounts = const <FamilyAccount>[],
    this.bills = const <RecurringBill>[],
    this.loans = const LoansData(),
    this.cards = const CreditCardsData(),
    this.emis = const <CreditCardEmi>[],
    this.dues = const <DueContact>[],
  });

  final OutlookInputs inputs;
  final List<FamilyAccount> accounts;
  final List<RecurringBill> bills;
  final LoansData loans;
  final CreditCardsData cards;
  final List<CreditCardEmi> emis;
  final List<DueContact> dues;

  int balanceOf(String accountId) =>
      accounts
          .where((FamilyAccount a) => a.id == accountId)
          .firstOrNull
          ?.balancePaisa ??
      0;

  bool isCard(String accountId) => accounts.any(
    (FamilyAccount a) =>
        a.id == accountId && a.subtype == AccountSubtype.creditCard,
  );
}

enum OutlookKind { bill, loan, card, nextCard, due }

/// Money that has to be paid before the end of the period.
@immutable
class OutlookPayment {
  const OutlookPayment({
    required this.kind,
    required this.title,
    required this.date,
    required this.amountPaisa,
  });

  final OutlookKind kind;
  final String title;
  final DateTime date;

  /// `null` when nobody knows the amount yet (a bill without one).
  final int? amountPaisa;
}

@immutable
class MoneyOutlook {
  const MoneyOutlook({
    required this.end,
    required this.startPaisa,
    required this.incomePaisa,
    required this.payments,
    required this.dailyPaisa,
    required this.days,
    required this.owedToUsPaisa,
  });

  final DateTime end;

  /// Cash, bank and wallet balances now.
  final int startPaisa;

  /// Income still to come; `null` when the usual income is not known.
  final int? incomePaisa;
  final List<OutlookPayment> payments;
  final int dailyPaisa;

  /// Days after today until [end].
  final int days;

  /// Promised back to us in the period. Shown, but not counted on.
  final int owedToUsPaisa;

  int get dailyTotalPaisa => dailyPaisa * days;
  int get paymentsPaisa => payments.fold<int>(
    0,
    (int s, OutlookPayment p) => s + (p.amountPaisa ?? 0),
  );
  int get unknownPayments =>
      payments.where((OutlookPayment p) => p.amountPaisa == null).length;
  int get leftPaisa =>
      startPaisa + (incomePaisa ?? 0) - paymentsPaisa - dailyTotalPaisa;
}

DateTime dateOnly(DateTime d) => DateTime(d.year, d.month, d.day);

/// Whole days between two dates, safe across daylight-saving changes.
int daysBetween(DateTime a, DateTime b) => DateTime.utc(
  b.year,
  b.month,
  b.day,
).difference(DateTime.utc(a.year, a.month, a.day)).inDays;

/// Last day of this month, or of the next one.
DateTime outlookEnd(DateTime today, {bool nextMonth = false}) =>
    DateTime(today.year, today.month + (nextMonth ? 2 : 1), 0);

/// In the last week "this month" says little, so the next one opens first.
bool prefersNextMonth(DateTime today) =>
    daysBetween(today, outlookEnd(today)) < 7;

DateTime _billAfter(RecurringBill b, DateTime due) => switch (b.frequency) {
  RecurringFrequency.weekly => DateTime(due.year, due.month, due.day + 7),
  RecurringFrequency.monthly => clampedDay(due.year, due.month + 1, b.dueDay),
  RecurringFrequency.yearly => clampedDay(due.year + 1, due.month, b.dueDay),
};

int? _billAmount(RecurringBill b, OutlookInputs inputs) =>
    b.isVariableAmount ? inputs.lastBillPaisa[b.id] : b.amountPaisa;

/// Estimates what is left in cash, bank and wallets on [outlookEnd].
MoneyOutlook computeOutlook(
  OutlookData data,
  DateTime now, {
  bool nextMonth = false,
}) {
  final DateTime today = dateOnly(now);
  final DateTime end = outlookEnd(today, nextMonth: nextMonth);
  final OutlookInputs inputs = data.inputs;
  final List<OutlookPayment> payments = <OutlookPayment>[];

  // Bills, each on its own dates. One paid by card reaches us as card bill.
  final Map<String, List<OutlookPayment>> onCard =
      <String, List<OutlookPayment>>{};
  for (final RecurringBill b in data.bills) {
    if (!b.isActive) continue;
    DateTime due = computeRecurringBillStatus(b, today).nextDueDate;
    while (!due.isAfter(end)) {
      final OutlookPayment p = OutlookPayment(
        kind: OutlookKind.bill,
        title: b.title,
        date: due,
        amountPaisa: _billAmount(b, inputs),
      );
      if (data.isCard(b.paymentAccountId)) {
        (onCard[b.paymentAccountId] ??= <OutlookPayment>[]).add(p);
      } else {
        payments.add(p);
      }
      due = _billAfter(b, due);
    }
  }

  for (final Loan loan in data.loans.loans) {
    final LoanStatus st = computeLoanStatus(
      loan,
      data.balanceOf(loan.accountId),
      data.loans.repaidThisMonthByAccount[loan.accountId] ?? 0,
      today,
    );
    int owed = st.owedPaisa;
    DateTime? due = st.nextDueDate;
    // Part of this month's installment may be paid already.
    int part = st.installmentPaid
        ? loan.installmentPaisa
        : loan.installmentPaisa - st.paidThisMonthPaisa;
    while (due != null && !due.isAfter(end) && owed > 0) {
      final int pay = part < owed ? part : owed;
      payments.add(
        OutlookPayment(
          kind: OutlookKind.loan,
          title: loan.lenderName,
          date: due,
          amountPaisa: pay,
        ),
      );
      owed -= pay;
      part = loan.installmentPaisa;
      due = clampedDay(due.year, due.month + 1, loan.dueDay);
    }
  }

  for (final CreditCard c in data.cards.cards) {
    final CardStatus st = computeCardStatus(
      c,
      data.balanceOf(c.accountId),
      data.cards.linesByAccount[c.accountId] ?? const <CardLine>[],
      today,
      emis: data.emis,
    );
    final String title =
        data.accounts
            .where((FamilyAccount a) => a.id == c.accountId)
            .firstOrNull
            ?.name ??
        c.bankName;
    if (st.billOutstandingPaisa > 0 && !st.dueDate.isAfter(end)) {
      payments.add(
        OutlookPayment(
          kind: OutlookKind.card,
          title: title,
          date: st.dueDate,
          amountPaisa: st.billOutstandingPaisa,
        ),
      );
    }
    // The next statement, when it also has to be paid in this period: what is
    // on the card now, this month's EMIs and the usual use until then.
    final DateTime nextDue = dueDateFor(st.nextStatement, c.dueDay);
    if (nextDue.isAfter(end)) continue;
    final Iterable<CreditCardEmi> emis = data.emis.where(
      (CreditCardEmi e) => e.creditCardId == c.id && e.isActive,
    );
    int bill = st.nextBillBasePaisa;
    for (final CreditCardEmi e in emis) {
      bill += e.monthlyInstallmentPaisa + e.defaultInterestPaisa;
    }
    for (final OutlookPayment p
        in onCard[c.accountId] ?? const <OutlookPayment>[]) {
      if (!p.date.isAfter(st.nextStatement)) bill += p.amountPaisa ?? 0;
    }
    bill +=
        inputs.dailyCardPaisa(c.accountId) *
        daysBetween(today, st.nextStatement);
    if (bill > 0) {
      payments.add(
        OutlookPayment(
          kind: OutlookKind.nextCard,
          title: title,
          date: nextDue,
          amountPaisa: bill,
        ),
      );
    }
  }

  int owedToUs = 0;
  for (final DueContact d in data.dues) {
    final DateTime? due = d.dueDate;
    if (due == null || due.isAfter(end)) continue;
    owedToUs += d.receivablePaisa;
    if (d.payablePaisa > 0) {
      payments.add(
        OutlookPayment(
          kind: OutlookKind.due,
          title: d.name,
          date: due,
          amountPaisa: d.payablePaisa,
        ),
      );
    }
  }
  payments.sort(
    (OutlookPayment a, OutlookPayment b) => a.date.compareTo(b.date),
  );

  final int? usual = inputs.settings.monthlyIncomePaisa;
  int? income;
  if (usual != null) {
    final int rest = usual - inputs.monthIncomePaisa;
    income = (rest > 0 ? rest : 0) + (nextMonth ? usual : 0);
  }

  return MoneyOutlook(
    end: end,
    startPaisa: data.accounts
        .where((FamilyAccount a) => a.isLiquid && !a.isArchived)
        .fold<int>(0, (int s, FamilyAccount a) => s + a.balancePaisa),
    incomePaisa: income,
    payments: payments,
    dailyPaisa: inputs.dailyLiquidPaisa,
    days: daysBetween(today, end),
    owedToUsPaisa: owedToUs,
  );
}

@immutable
class EmergencyFund {
  const EmergencyFund({
    required this.savedPaisa,
    required this.everydayPaisa,
    required this.billsPaisa,
    required this.installmentsPaisa,
    required this.typedNeedPaisa,
    required this.targetMonths,
    required this.accounts,
  });

  final int savedPaisa;

  /// 30 usual days, bills per month and installments per month.
  final int everydayPaisa;
  final int billsPaisa;
  final int installmentsPaisa;
  final int? typedNeedPaisa;
  final int targetMonths;
  final List<FamilyAccount> accounts;

  int get needPaisa =>
      typedNeedPaisa ?? everydayPaisa + billsPaisa + installmentsPaisa;
  int get targetPaisa => needPaisa * targetMonths;
  int get missingPaisa =>
      targetPaisa > savedPaisa ? targetPaisa - savedPaisa : 0;

  /// Months the money lasts; `null` when the need is not known.
  double? get months => needPaisa <= 0
      ? null
      : (savedPaisa <= 0 ? 0 : savedPaisa / needPaisa);
  double get progress => targetPaisa <= 0
      ? 0
      : (savedPaisa / targetPaisa).clamp(0.0, 1.0).toDouble();
}

/// Accounts that may be part of the emergency fund.
List<FamilyAccount> fundCandidates(List<FamilyAccount> accounts) => accounts
    .where(
      (FamilyAccount a) =>
          !a.isArchived &&
          a.accountType == AccountType.asset &&
          (a.isLiquid || a.subtype == AccountSubtype.savings),
    )
    .toList();

EmergencyFund computeEmergencyFund(OutlookData data) {
  final OutlookInputs inputs = data.inputs;
  final Set<String>? chosen = inputs.settings.fundAccountIds;
  final List<FamilyAccount> accounts = fundCandidates(data.accounts)
      .where(
        (FamilyAccount a) =>
            chosen == null ? a.isLiquid : chosen.contains(a.id),
      )
      .toList();
  int bills = 0;
  for (final RecurringBill b in data.bills) {
    if (!b.isActive) continue;
    final int amount = _billAmount(b, inputs) ?? 0;
    bills += switch (b.frequency) {
      RecurringFrequency.weekly => amount * 52 ~/ 12,
      RecurringFrequency.monthly => amount,
      RecurringFrequency.yearly => amount ~/ 12,
    };
  }
  int installments = 0;
  for (final Loan l in data.loans.loans) {
    if (data.balanceOf(l.accountId) > 0) installments += l.installmentPaisa;
  }
  for (final CreditCardEmi e in data.emis) {
    if (e.isActive) {
      installments += e.monthlyInstallmentPaisa + e.defaultInterestPaisa;
    }
  }
  return EmergencyFund(
    savedPaisa: accounts.fold<int>(
      0,
      (int s, FamilyAccount a) => s + a.balancePaisa,
    ),
    everydayPaisa: inputs.dailyAllPaisa * 30,
    billsPaisa: bills,
    installmentsPaisa: installments,
    typedNeedPaisa: inputs.settings.monthlyNeedPaisa,
    targetMonths: inputs.settings.targetMonths,
    accounts: accounts,
  );
}
