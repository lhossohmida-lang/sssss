import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:school_core/school_core.dart';
import 'package:school_ui/school_ui.dart';

import 'event_providers.dart';

/// تصفية قائمة الفعاليات.
enum _EventFilter { current, finished, cancelled }

/// «الفعاليات»: رحلات وحفلات وخرجات بحقوقها ومشاركيها وفائدتها.
class EventsTab extends ConsumerStatefulWidget {
  const EventsTab({super.key});

  @override
  ConsumerState<EventsTab> createState() => _EventsTabState();
}

class _EventsTabState extends ConsumerState<EventsTab> {
  _EventFilter _filter = _EventFilter.current;

  bool _matches(EventListItem item) => switch (_filter) {
    _EventFilter.current =>
      item.status == SchoolEventStatus.open ||
          item.status == SchoolEventStatus.closed,
    _EventFilter.finished => item.status == SchoolEventStatus.finished,
    _EventFilter.cancelled => item.status == SchoolEventStatus.cancelled,
  };

  @override
  Widget build(BuildContext context) {
    final canAdd = ref.can(PermissionModule.events, PermissionAction.add);
    final events = ref.watch(eventsListProvider);
    return events.when(
      loading: () => const ClaySkeletonList(),
      error: (_, _) => ClayErrorView(
        message: tr('تعذّرت قراءة الفعاليات'),
        onRetry: () => ref.invalidate(eventsListProvider),
      ),
      data: (all) {
        final items = all.where(_matches).toList();
        return ListView(
          padding: const EdgeInsets.all(ClaySpacing.screenPadding),
          children: [
            if (canAdd) ...[
              ClayButton(
                label: tr('فعالية جديدة'),
                icon: ClayIcons.add,
                expand: true,
                onPressed: () => context.push('/events/new'),
              ),
              const SizedBox(height: ClaySpacing.md),
            ],
            Wrap(
              spacing: ClaySpacing.sm,
              runSpacing: ClaySpacing.sm,
              children: [
                for (final filter in _EventFilter.values)
                  ClayChip(
                    label: switch (filter) {
                      _EventFilter.current => tr('جارية'),
                      _EventFilter.finished => tr('منتهية'),
                      _EventFilter.cancelled => tr('ملغاة'),
                    },
                    selected: _filter == filter,
                    onTap: () => setState(() => _filter = filter),
                  ),
              ],
            ),
            const SizedBox(height: ClaySpacing.md),
            if (items.isEmpty)
              SizedBox(
                height: 260,
                child: ClayEmptyView(
                  title: _filter == _EventFilter.current
                      ? tr('لا فعاليات جارية')
                      : tr('لا فعاليات هنا'),
                  message: tr(
                    'رحلة، حفل، خرجة... لكل فعالية حقوقها ومشاركوها ومصاريفها وفائدتها',
                  ),
                ),
              ),
            for (final item in items) EventCard(item: item),
          ],
        );
      },
    );
  }
}

/// بطاقة فعالية في القائمة: تاريخها ومكانها وحقوقها وعدد مشاركيها وما حُصّل والفائدة.
class EventCard extends StatelessWidget {
  const EventCard({required this.item, super.key});

  final EventListItem item;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final p = context.palette;
    final event = item.event;
    final capacity = event.capacity;
    final image = event.image;
    return Padding(
      padding: const EdgeInsets.only(bottom: ClaySpacing.md),
      child: ClayCard(
        key: ValueKey('event-${event.id}'),
        onTap: () => context.push('/events/${event.id}'),
        semanticLabel: event.title,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (image != null) ...[
              ClipRRect(
                borderRadius: BorderRadius.circular(ClayRadius.md),
                child: Image(
                  image:
                      encodedImage(image, width: imagePixels(context, 64)) ??
                      MemoryImage(Uint8List(0)),
                  width: 64,
                  height: 64,
                  fit: BoxFit.cover,
                  excludeFromSemantics: true,
                  errorBuilder: (_, _, _) =>
                      const SizedBox(width: 64, height: 64),
                ),
              ),
              const SizedBox(width: ClaySpacing.md),
            ],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(event.title, style: text.titleMedium),
                  Text(
                    eventWhenText(event),
                    style: text.bodySmall!.copyWith(color: p.textMuted),
                  ),
                  const SizedBox(height: ClaySpacing.xs),
                  Text(
                    event.fee == 0
                        ? tr('مجانية')
                        : tr('الحقوق {0}', [Money.format(event.fee)]),
                    style: text.bodyMedium,
                  ),
                  Text(
                    capacity == null
                        ? tr('مؤكد {0} · مؤقت {1}', [
                            item.confirmed,
                            item.pending,
                          ])
                        : tr('مؤكد {0} · مؤقت {1} / السعة {2}', [
                            item.confirmed,
                            item.pending,
                            capacity,
                          ]),
                    style: text.bodySmall,
                  ),
                  Text(
                    tr('المحصَّل {0} من {1}', [
                      Money.format(item.collected),
                      Money.format(item.expected),
                    ]),
                    style: text.bodySmall,
                  ),
                  const SizedBox(height: ClaySpacing.sm),
                  Wrap(
                    spacing: ClaySpacing.xs,
                    runSpacing: ClaySpacing.xs,
                    children: [
                      ClayBadge(
                        label: tr('الفائدة {0}', [Money.signed(item.profit)]),
                        tone: item.profit < 0
                            ? ClayTone.danger
                            : ClayTone.success,
                      ),
                      ClayBadge(
                        label: tr(item.status.label),
                        tone: eventStatusTone(item.status),
                      ),
                      if (event.published)
                        ClayBadge(
                          label: tr('منشورة للأولياء'),
                          tone: ClayTone.info,
                        ),
                    ],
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

/// لون شارة حالة الفعالية.
ClayTone eventStatusTone(SchoolEventStatus status) => switch (status) {
  SchoolEventStatus.open => ClayTone.success,
  SchoolEventStatus.closed => ClayTone.warning,
  SchoolEventStatus.finished => ClayTone.neutral,
  SchoolEventStatus.cancelled => ClayTone.danger,
};
