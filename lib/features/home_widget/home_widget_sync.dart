import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:home_widget/home_widget.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/models/accounting_models.dart';
import '../../core/money/paisa_formatter.dart';
import '../../core/supabase/supabase_client_provider.dart';
import '../dashboard/dashboard_provider.dart';
import '../onboarding/onboarding_repository.dart';
import '../transactions/transactions_repository.dart';

const String kWidgetProviderClass =
    'com.familyfinance.family_finance.FamilyFinanceWidgetProvider';

bool get homeWidgetSupported =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

/// Today's posted expenses and the balance of all cash (CASH) accounts.
@immutable
class HomeWidgetData {
  const HomeWidgetData({required this.todaySpentPaisa, required this.cashPaisa});

  final int todaySpentPaisa;
  final int cashPaisa;
}

int todaySpentPaisa(List<JournalEntrySummary> entries, DateTime today) => entries
    .where(
      (JournalEntrySummary e) =>
          e.status == EntryStatus.posted &&
          e.txKind == TxKind.expense &&
          e.entryDate.year == today.year &&
          e.entryDate.month == today.month &&
          e.entryDate.day == today.day,
    )
    .fold<int>(0, (int s, JournalEntrySummary e) => s + e.amountPaisa);

int cashInHandPaisa(List<FamilyAccount> accounts) => accounts
    .where(
      (FamilyAccount a) =>
          a.accountType == AccountType.asset &&
          a.subtype == AccountSubtype.cash &&
          !a.isArchived,
    )
    .fold<int>(0, (int s, FamilyAccount a) => s + a.balancePaisa);

/// Recomputed whenever accounts change (every posted entry refreshes them).
final FutureProvider<HomeWidgetData?> homeWidgetDataProvider =
    FutureProvider<HomeWidgetData?>((Ref ref) async {
  if (!homeWidgetSupported) {
    return null;
  }
  final ActiveFamilyContext? membership =
      await ref.watch(currentMembershipProvider.future);
  if (membership == null) {
    return null;
  }
  final FamilyLedgerMetadata meta =
      await ref.watch(familyLedgerMetadataProvider.future);
  final DateTime now = DateTime.now();
  final String ym =
      '${now.year.toString().padLeft(4, '0')}-${now.month.toString().padLeft(2, '0')}';
  int today = 0;
  try {
    final List<JournalEntrySummary> entries = await ref
        .read(transactionsRepositoryProvider)
        .listTransactions(membership.family.id, TransactionFilter(yearMonth: ym));
    today = todaySpentPaisa(entries, now);
  } catch (_) {
    // Offline: keep the cash figure, today's spend shows as 0.
  }
  return HomeWidgetData(todaySpentPaisa: today, cashPaisa: cashInHandPaisa(meta.accounts));
});

/// Writes the texts the Android widget shows and asks it to redraw.
Future<void> pushHomeWidget({
  required HomeWidgetData data,
  required String symbol,
  required AppLocale locale,
  required bool hide,
}) async {
  if (!homeWidgetSupported) {
    return;
  }
  final bool bn = locale == AppLocale.bn;
  String money(int p) =>
      PaisaFormatter.format(p, symbol: symbol, locale: locale, hideAmount: hide);
  final DateTime now = DateTime.now();
  final String time = PaisaFormatter.toLocalizedDigits(
    '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}',
    locale,
  );
  try {
    await HomeWidget.saveWidgetData<String>('today_label', bn ? 'আজকের খরচ' : 'Spent today');
    await HomeWidget.saveWidgetData<String>('today_value', money(data.todaySpentPaisa));
    await HomeWidget.saveWidgetData<String>('cash_label', bn ? 'হাতের টাকা' : 'Cash in hand');
    await HomeWidget.saveWidgetData<String>('cash_value', money(data.cashPaisa));
    await HomeWidget.saveWidgetData<String>('add_label', bn ? '+ খরচ' : '+ Expense');
    await HomeWidget.saveWidgetData<String>('updated', bn ? 'আপডেট $time' : 'Updated $time');
    await HomeWidget.updateWidget(qualifiedAndroidName: kWidgetProviderClass);
  } catch (e) {
    debugPrint('Home widget update failed: $e');
  }
}

/// Opens quick entry when the app is started or resumed from the widget's
/// "+ খরচ" button (`familyfinance://quick-entry`).
bool _launchListening = false;

Future<void> listenHomeWidgetLaunches(void Function() openQuickEntry) async {
  if (!homeWidgetSupported) {
    return;
  }
  if (_launchListening) {
    return;
  }
  _launchListening = true;
  void handle(Uri? uri) {
    if (uri != null && uri.host == 'quick-entry') {
      openQuickEntry();
    }
  }

  try {
    HomeWidget.widgetClicked.listen(handle);
    handle(await HomeWidget.initiallyLaunchedFromHomeWidget());
  } catch (e) {
    debugPrint('Home widget launch listener failed: $e');
  }
}

/// Keeps the widget in step with the app's data and privacy switch.
void wireHomeWidget(WidgetRef ref) {
  if (!homeWidgetSupported) {
    return;
  }
  void push() {
    final HomeWidgetData? d = ref.read(homeWidgetDataProvider).value;
    if (d == null) {
      return;
    }
    unawaited(
      pushHomeWidget(
        data: d,
        symbol: ref.read(currentMembershipProvider).value?.family.currencySymbol ?? '৳',
        locale: ref.read(appLocaleProvider),
        hide: ref.read(privacyHideBalancesProvider),
      ),
    );
  }

  ref.listen<AsyncValue<HomeWidgetData?>>(homeWidgetDataProvider, (_, _) => push());
  ref.listen<bool>(privacyHideBalancesProvider, (_, _) => push());
  ref.listen<AppLocale>(appLocaleProvider, (_, _) => push());
}
