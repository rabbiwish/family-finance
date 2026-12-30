import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/cache/stored_copies.dart';
import '../../core/l10n/app_strings.dart';
import '../../core/money/paisa_formatter.dart';
import '../../core/supabase/supabase_client_provider.dart';
import '../../core/theme/app_theme.dart';

/// "10:30" today, "29/12 10:30" on another day.
String storedCopyTime(DateTime at, DateTime now, AppLocale locale) {
  String two(int n) => n.toString().padLeft(2, '0');
  final String time = '${two(at.hour)}:${two(at.minute)}';
  final bool today =
      at.year == now.year && at.month == now.month && at.day == now.day;
  return PaisaFormatter.toLocalizedDigits(
    today ? time : '${two(at.day)}/${two(at.month)} $time',
    locale,
  );
}

/// Thin bar over every screen while stored figures are shown for want of a
/// connection. Gives the oldest time, so nothing looks newer than it is.
class StoredCopyNotice extends ConsumerWidget {
  const StoredCopyNotice({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ValueListenable<Map<String, DateTime?>> shown = ref
        .watch(storedCopiesProvider)
        .shown;
    final AppLocale locale = ref.watch(appLocaleProvider);
    return ValueListenableBuilder<Map<String, DateTime?>>(
      valueListenable: shown,
      child: child,
      builder: (BuildContext context, Map<String, DateTime?> copies, Widget? c) {
        final bool visible = copies.isNotEmpty;
        DateTime? oldest;
        for (final DateTime? d in copies.values) {
          if (d != null && (oldest == null || d.isBefore(oldest))) {
            oldest = d;
          }
        }
        final bool bn = locale == AppLocale.bn;
        final String? at = oldest == null
            ? null
            : storedCopyTime(oldest, DateTime.now(), locale);
        // The same Column in both cases, so the screens below keep their state.
        return Column(
          children: <Widget>[
            if (visible)
              Material(
                key: const Key('stored_copy_notice'),
                color: AppColors.warningSoft,
                child: SafeArea(
                  bottom: false,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 6,
                    ),
                    child: Row(
                      children: <Widget>[
                        Icon(
                          Icons.cloud_off_rounded,
                          size: 16,
                          color: AppColors.warningText,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            bn
                                ? 'নেট নেই, ${at == null ? 'আগের' : '$at-এর'} তথ্য দেখাচ্ছে'
                                : 'No connection, showing data from ${at ?? 'earlier'}',
                            style: TextStyle(
                              fontSize: AppText.caption,
                              fontWeight: FontWeight.w600,
                              color: AppColors.warningText,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            Expanded(
              key: const ValueKey<String>('stored_copy_child'),
              child: MediaQuery.removePadding(
                context: context,
                removeTop: visible,
                child: c!,
              ),
            ),
          ],
        );
      },
    );
  }
}
