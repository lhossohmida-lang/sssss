import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:school_core/school_core.dart';

import '../clay/clay_container.dart';
import '../clay/clay_display.dart';
import '../clay/clay_icons.dart';
import '../clay/clay_layout.dart';
import '../clay/clay_navigation.dart';
import '../clay/clay_overlays.dart';
import '../theme/clay_theme.dart';
import '../theme/clay_tokens.dart';
import 'providers.dart';

/// شاشة الإشعارات: الأحدث أولاً، والضغط على إشعار يعلّمه مقروءاً (وإشعار فعالية يفتح صفحتها). لكل إشعار زر
/// حذف، وفي الأعلى «حذف الكل».
class NotificationsScreen extends ConsumerWidget {
  const NotificationsScreen({super.key});

  /// تاريخ ووقت بأرقام لاتينية، مثل `10/11/2026 14:30` (المواصفات 71).
  static String formatTime(int millis) {
    final t = DateTime.fromMillisecondsSinceEpoch(
      millis,
      isUtc: true,
    ).toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(t.day)}/${two(t.month)}/${t.year} ${two(t.hour)}:${two(t.minute)}';
  }

  Future<void> _markRead(WidgetRef ref, NotificationRow row) async {
    if (row.readAt != null) return;
    final writer = ref.read(runtimeProvider).writer;
    await writer.patch(
      writer.db.notifications,
      key: {'id': row.id},
      values: {'read_at': writer.now()},
    );
  }

  /// الصفحة التي يفتحها الضغط على [row]؛ `null` لإشعار يُقرأ في مكانه. إشعارات الفعاليات تفتح الفعالية في
  /// الإدارة (من صف المشارك إن وصل، وإلا قائمة الفعاليات) و«الفعاليات» في تطبيق الوليّ.
  static Future<String?> destinationOf(
    AppRuntime runtime,
    NotificationRow row,
  ) async {
    if (!row.kind.startsWith('event_')) return null;
    switch (runtime.app) {
      case AppIdentity.student:
        return '/events';
      case AppIdentity.admin:
        final id = row.entityId;
        final participant = id == null
            ? null
            : await (runtime.db.select(
                runtime.db.eventParticipants,
              )..where((p) => p.id.equals(id))).getSingleOrNull();
        return participant == null
            ? '/activities?tab=events'
            : '/events/${Uri.encodeComponent(participant.eventId)}';
      case AppIdentity.teacher:
        return null;
    }
  }

  Future<void> _open(
    BuildContext context,
    WidgetRef ref,
    NotificationRow row,
  ) async {
    await _markRead(ref, row);
    final path = await destinationOf(ref.read(runtimeProvider), row);
    if (path != null && context.mounted) await context.push(path);
  }

  /// حذف ناعم يُزامَن: يختفي من هذا الجهاز وبقية أجهزة الحساب.
  Future<void> _delete(WidgetRef ref, NotificationRow row) async {
    final writer = ref.read(runtimeProvider).writer;
    await writer.softDelete(writer.db.notifications, key: {'id': row.id});
  }

  Future<void> _deleteAll(
    BuildContext context,
    WidgetRef ref,
    List<NotificationRow> rows,
  ) async {
    final ok = await showClayConfirm(
      context,
      title: tr('حذف كل الإشعارات'),
      message: tr('سيُحذف {0} إشعاراً من هذا الحساب على كل أجهزته.', [
        rows.length,
      ]),
      confirmLabel: tr('حذف الكل'),
      danger: true,
    );
    if (!ok) return;
    for (final row in rows) {
      await _delete(ref, row);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final notifications = ref.watch(notificationsProvider);
    final rows = notifications.value ?? const <NotificationRow>[];
    return Scaffold(
      appBar: ClayAppBar(
        title: tr('الإشعارات'),
        showBack: true,
        actions: [
          if (rows.isNotEmpty)
            IconButton(
              key: const ValueKey('notifications-delete-all'),
              tooltip: tr('حذف الكل'),
              icon: const ClayIcon(Icons.delete_sweep_outlined),
              onPressed: () => _deleteAll(context, ref, rows),
            ),
        ],
      ),
      body: notifications.when(
        loading: () => const ClayLoadingView(),
        error: (error, _) => ClayErrorView(
          message: tr('تعذّرت قراءة الإشعارات'),
          onRetry: () => ref.invalidate(notificationsProvider),
        ),
        data: (rows) {
          if (rows.isEmpty) {
            return ClayEmptyView(
              title: tr('لا توجد إشعارات'),
              message: ref.watch(runtimeProvider).app == AppIdentity.student
                  ? tr('ستظهر هنا أخبار ابنك: دخوله إلى المدرسة وتنبيهاتها')
                  : tr('ستظهر هنا طلبات الأساتذة وتنبيهات النظام'),
              icon: ClayIcons.notifications,
            );
          }
          return ListView.builder(
            padding: const EdgeInsets.symmetric(
              horizontal: ClaySpacing.screenPadding,
              vertical: ClaySpacing.sm,
            ),
            itemCount: rows.length,
            itemExtent: ClayRows.scaled(context, 92),
            itemBuilder: (context, i) => _NotificationTile(
              row: rows[i],
              onTap: () => _open(context, ref, rows[i]),
              onDelete: () => _delete(ref, rows[i]),
            ),
          );
        },
      ),
    );
  }
}

class _NotificationTile extends StatelessWidget {
  const _NotificationTile({
    required this.row,
    required this.onTap,
    required this.onDelete,
  });

  final NotificationRow row;
  final VoidCallback onTap;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final text = Theme.of(context).textTheme;
    final unread = row.readAt == null;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: ClaySpacing.xs),
      child: Semantics(
        button: true,
        label: '${unread ? tr('غير مقروء: ') : ''}${row.title}',
        excludeSemantics: true,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: ClayContainer.flat(
            padding: const EdgeInsets.all(ClaySpacing.md),
            child: Row(
              children: [
                Container(
                  width: 10,
                  height: 10,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: unread ? p.accent : Colors.transparent,
                  ),
                ),
                const SizedBox(width: ClaySpacing.md),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        row.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: unread ? text.titleSmall : text.bodyMedium,
                      ),
                      Text(
                        row.body,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: text.bodySmall,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: ClaySpacing.sm),
                Directionality(
                  textDirection: TextDirection.ltr,
                  child: Text(
                    NotificationsScreen.formatTime(row.createdAt),
                    style: text.labelSmall,
                  ),
                ),
                IconButton(
                  tooltip: tr('حذف'),
                  icon: const ClayIcon(Icons.delete_outline_outlined),
                  onPressed: onDelete,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
