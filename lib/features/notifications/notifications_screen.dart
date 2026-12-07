import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/supabase/supabase_client_provider.dart';
import '../../core/theme/app_theme.dart';
import '../admin_control/app_control_models.dart';
import '../admin_control/app_control_repository.dart';

/// In-app Notification Inbox displaying admin broadcasts, updates, and alerts.
class NotificationsScreen extends ConsumerStatefulWidget {
  const NotificationsScreen({super.key});

  @override
  ConsumerState<NotificationsScreen> createState() =>
      _NotificationsScreenState();
}

class _NotificationsScreenState extends ConsumerState<NotificationsScreen> {
  bool _markingAll = false;

  Future<void> _markAllRead() async {
    setState(() => _markingAll = true);
    try {
      await ref.read(appControlRepositoryProvider).markNotificationRead();
      ref.invalidate(myNotificationsProvider);
      ref.invalidate(appControlStateProvider);
    } finally {
      if (mounted) {
        setState(() => _markingAll = false);
      }
    }
  }

  Future<void> _onTapItem(AppNotificationItem item) async {
    if (!item.isRead) {
      await ref
          .read(appControlRepositoryProvider)
          .markNotificationRead(notificationId: item.id);
      ref.invalidate(myNotificationsProvider);
      ref.invalidate(appControlStateProvider);
    }
    if (!mounted) {
      return;
    }
    final String route = (item.actionRoute ?? '').trim();
    if (route.isNotEmpty &&
        route != '/notifications' &&
        GoRouter.maybeOf(context) != null) {
      context.push(route);
    }
  }

  @override
  Widget build(BuildContext context) {
    final AppLocale locale = ref.watch(appLocaleProvider);
    final bool isBn = locale == AppLocale.bn;
    final AsyncValue<List<AppNotificationItem>> listAsync = ref.watch(
      myNotificationsProvider,
    );

    final List<AppNotificationItem> items =
        listAsync.value ?? const <AppNotificationItem>[];
    final bool hasUnread = items.any((AppNotificationItem n) => !n.isRead);

    return Scaffold(
      appBar: AppBar(
        title: Text(isBn ? 'নোটিফিকেশন ইনবক্স' : 'Notifications'),
        actions: <Widget>[
          if (hasUnread)
            TextButton.icon(
              key: const Key('notifications_mark_all_read'),
              onPressed: _markingAll ? null : _markAllRead,
              icon: const Icon(Icons.done_all_rounded, size: 18),
              label: Text(isBn ? 'সব পঠিত' : 'Mark all read'),
            ),
        ],
      ),
      body: Container(
        decoration: AppTheme.canvasBackgroundDecoration,
        child: SafeArea(
          child: RefreshIndicator(
            color: AppColors.indigoStart,
            onRefresh: () async {
              ref.invalidate(myNotificationsProvider);
              ref.invalidate(appControlStateProvider);
              await ref.read(myNotificationsProvider.future);
            },
            child: listAsync.isLoading && !listAsync.hasValue
                ? const Center(child: CircularProgressIndicator())
                : items.isEmpty
                    ? ListView(
                        physics: const AlwaysScrollableScrollPhysics(),
                        padding: const EdgeInsets.all(24),
                        children: <Widget>[
                          const SizedBox(height: 60),
                          Container(
                            key: const Key('notifications_empty_state'),
                            padding: const EdgeInsets.all(24),
                            decoration:
                                AppTheme.elevatedCardDecoration(radius: 22),
                            child: Column(
                              children: <Widget>[
                                Container(
                                  width: 56,
                                  height: 56,
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFE3F2EF),
                                    borderRadius: BorderRadius.circular(16),
                                  ),
                                  child: const Icon(
                                    Icons.notifications_none_rounded,
                                    color: AppColors.indigoStart,
                                    size: 28,
                                  ),
                                ),
                                const SizedBox(height: 14),
                                Text(
                                  isBn
                                      ? 'কোনো নতুন নোটিফিকেশন নেই'
                                      : 'No notifications yet',
                                  style:
                                      Theme.of(context).textTheme.titleMedium,
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  isBn
                                      ? 'অ্যাডমিন কোনো বার্তা বা আপডেট পাঠালে এখানে দেখা যাবে।'
                                      : 'Announcements, app updates, and alerts will appear here.',
                                  textAlign: TextAlign.center,
                                  style: Theme.of(context).textTheme.bodyMedium,
                                ),
                              ],
                            ),
                          ),
                        ],
                      )
                    : ListView.separated(
                        physics: const AlwaysScrollableScrollPhysics(),
                        padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
                        itemCount: items.length,
                        separatorBuilder: (BuildContext _, int _) =>
                            const SizedBox(height: 10),
                        itemBuilder: (BuildContext context, int index) {
                          final AppNotificationItem item = items[index];
                          return _NotificationCard(
                            item: item,
                            isBengali: isBn,
                            onTap: () => _onTapItem(item),
                          );
                        },
                      ),
          ),
        ),
      ),
    );
  }
}

class _NotificationCard extends StatelessWidget {
  const _NotificationCard({
    required this.item,
    required this.isBengali,
    required this.onTap,
  });

  final AppNotificationItem item;
  final bool isBengali;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final (IconData icon, Color bg, Color fg, String label) =
        switch (item.category) {
      NotificationCategory.update => (
          Icons.system_update_rounded,
          const Color(0xFFE3F2EF),
          AppColors.indigoStart,
          isBengali ? 'আপডেট' : 'Update',
        ),
      NotificationCategory.reminder => (
          Icons.alarm_rounded,
          const Color(0xFFEDEBFB),
          const Color(0xFF5B4BC4),
          isBengali ? 'রিমাইন্ডার' : 'Reminder',
        ),
      NotificationCategory.familyActivity => (
          Icons.group_rounded,
          AppColors.incomeSoft,
          AppColors.incomeGreen,
          isBengali ? 'পরিবার' : 'Family',
        ),
      NotificationCategory.alert => (
          Icons.warning_amber_rounded,
          const Color(0xFFFEF3C7),
          const Color(0xFFD97706),
          isBengali ? 'সতর্কতা' : 'Alert',
        ),
      NotificationCategory.announcement => (
          Icons.campaign_rounded,
          AppColors.transferSoft,
          AppColors.transferBlue,
          isBengali ? 'ঘোষণা' : 'Announcement',
        ),
    };

    final String formattedDate = DateFormat(
      'dd MMM, hh:mm a',
    ).format(item.createdAt.toLocal());

    return InkWell(
      key: Key('notification_item_${item.id}'),
      onTap: onTap,
      borderRadius: BorderRadius.circular(20),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: item.isRead
              ? AppColors.cardWhite
              : const Color(0xFFF0FAF8),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: item.isRead
                ? AppColors.borderSubtle
                : AppColors.indigoStart.withValues(alpha: 0.4),
          ),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: bg,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(icon, color: fg, size: 20),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: bg,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          label,
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                            color: fg,
                          ),
                        ),
                      ),
                      const Spacer(),
                      Text(
                        formattedDate,
                        style: Theme.of(context).textTheme.labelSmall,
                      ),
                      if (!item.isRead) ...<Widget>[
                        const SizedBox(width: 6),
                        Container(
                          width: 8,
                          height: 8,
                          decoration: const BoxDecoration(
                            color: AppColors.indigoStart,
                            shape: BoxShape.circle,
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    item.title,
                    style: TextStyle(
                      fontSize: 14.5,
                      fontWeight:
                          item.isRead ? FontWeight.w600 : FontWeight.w700,
                      color: AppColors.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    item.body,
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
