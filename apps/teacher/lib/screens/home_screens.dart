import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:school_core/school_core.dart';
import 'package:school_ui/school_ui.dart';

import 'classes_screens.dart';

/// حالة الحصة بالنسبة لوقت الآن.
enum SessionPhase {
  upcoming('لم تبدأ', ClayTone.neutral),
  ongoing('جارية الآن', ClayTone.success),
  finished('انتهت', ClayTone.info),
  closed('مغلقة', ClayTone.neutral),
  cancelled('ملغاة', ClayTone.danger);

  const SessionPhase(this._label, this.tone);

  final String _label;

  String get label => tr(_label);
  final ClayTone tone;

  /// حالة [s] عند [now].
  static SessionPhase of(DaySession s, DateTime now) {
    if (s.cancelled) return cancelled;
    if (s.closed) return closed;
    final minutes = DateKey.minutesOf(now);
    if (minutes < s.session.startMinutes) return upcoming;
    if (minutes < s.session.endMinutes) return ongoing;
    return finished;
  }
}

/// الرئيسية: ترحيب وحصص اليوم بحالتها (الجارية أو التالية أولاً) وعدّادات
/// حضورها، ومنها إلى ورقة الحضور.
class TeacherHomeScreen extends ConsumerWidget {
  const TeacherHomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = Theme.of(context).textTheme;
    final p = context.palette;
    final session = ref.watch(sessionProvider.select((s) => s.value));
    final school = ref.watch(schoolNameProvider).value ?? '';
    final now = DateTime.now();
    final today = DateKey.of(now);
    final sessions = ref.watch(myDaySessionsProvider(today));
    final flags = ref.watch(featureFlagsProvider);

    return ListView(
      padding: const EdgeInsets.all(ClaySpacing.screenPadding),
      children: [
        Text(
          tr('أهلاً {0}', [session?.displayName ?? '']),
          style: text.headlineSmall,
        ),
        Text(
          [
            if (school.isNotEmpty) school,
            '${trWeekday(now.weekday)} $today',
          ].join(' · '),
          style: text.bodyMedium!.copyWith(color: p.textMuted),
        ),
        const SizedBox(height: ClaySpacing.md),
        Wrap(
          spacing: ClaySpacing.sm,
          children: [
            ClayButton(
              label: tr('رمزي'),
              icon: ClayIcons.scan,
              kind: ClayButtonKind.secondary,
              onPressed: () => context.push('/my-qr'),
            ),
            ClayButton(
              label: tr('حضوري'),
              icon: ClayIcons.attendance,
              kind: ClayButtonKind.secondary,
              onPressed: () => context.push('/my-attendance'),
            ),
            // مع النوعين معاً لا مكان لـ«أقسامي» في الشريط: مدخلها هنا.
            if (flags.privateClasses && flags.supportGroups)
              ClayButton(
                key: const Key('my-classes'),
                label: tr('أقسامي'),
                icon: Icons.class_outlined,
                kind: ClayButtonKind.secondary,
                onPressed: () => context.go('/classes'),
              ),
          ],
        ),
        const SizedBox(height: ClaySpacing.lg),
        Text(tr('حصص اليوم'), style: text.titleMedium),
        const SizedBox(height: ClaySpacing.sm),
        _TodayList(
          groups: sessions,
          classes: flags.privateClasses
              ? ref.watch(myClassDayProvider(today))
              : const AsyncData(<ClassDayItem>[]),
          now: now,
          me: session?.entityId,
          onRetry: () {
            ref.invalidate(myDaySessionsProvider);
            ref.invalidate(myClassDayProvider);
          },
        ),
      ],
    );
  }
}

/// حصص الأفواج وحصص الأقسام في قائمة واحدة مرتبة بالوقت.
class _TodayList extends StatelessWidget {
  const _TodayList({
    required this.groups,
    required this.classes,
    required this.now,
    required this.me,
    required this.onRetry,
  });

  final AsyncValue<List<DaySession>> groups;
  final AsyncValue<List<ClassDayItem>> classes;
  final DateTime now;
  final String? me;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    if (groups.hasError || classes.hasError) {
      return ClayErrorView(
        message: tr('تعذّرت قراءة حصص اليوم'),
        onRetry: onRetry,
      );
    }
    final g = groups.value;
    final c = classes.value;
    if (g == null || c == null) {
      return const SizedBox(
        height: 320,
        child: ClaySkeletonList(count: 3, itemExtent: 96),
      );
    }
    if (g.isEmpty && c.isEmpty) {
      return ClayEmptyView(
        title: tr('لا حصص لك اليوم'),
        message: tr('تظهر هنا حصصك المبرمجة في هذا اليوم'),
        icon: ClayIcons.schedule,
      );
    }
    final entries = <(int, Widget)>[
      for (final item in g)
        (item.session.startMinutes, _SessionTile(item: item, now: now)),
      for (final item in c)
        (item.startMinutes, _ClassSessionTile(item: item, now: now, me: me)),
    ]..sort((a, b) => a.$1.compareTo(b.$1));
    return Column(
      children: [
        for (final entry in entries) SizedBox(height: 104, child: entry.$2),
      ],
    );
  }
}

/// حصة قسم في «حصص اليوم»: منها إلى ورقة حضورها.
class _ClassSessionTile extends StatelessWidget {
  const _ClassSessionTile({
    required this.item,
    required this.now,
    required this.me,
  });

  final ClassDayItem item;
  final DateTime now;
  final String? me;

  @override
  Widget build(BuildContext context) {
    final minutes = DateKey.minutesOf(now);
    final phase = item.cancelled
        ? SessionPhase.cancelled
        : item.closed
        ? SessionPhase.closed
        : minutes < item.startMinutes
        ? SessionPhase.upcoming
        : minutes < item.endMinutes
        ? SessionPhase.ongoing
        : SessionPhase.finished;
    final canOpen =
        !item.cancelled && item.periodId != null && item.teacherId == me;
    return ClayListTile(
      title: tr('القسم {0} · {1}', [item.className, item.subjectName]),
      subtitle: tr('{0} · {1}{2}\nحاضر {3} · غائب {4} · بلا تسجيل {5}', [
        item.timeText,
        item.roomName ?? 'بلا قاعة',
        item.substituteId == me && item.teacherId != me
            ? ' · بديلاً عن ${item.teacherName}'
            : '',
        item.present,
        item.absent,
        item.unmarked,
      ]),
      subtitleLines: 2,
      onTap: canOpen
          ? () => context.push(
              '/classes/${item.classId}/period/${item.periodId}'
              '?date=${item.date}',
            )
          : null,
      trailing: [ClayBadge(label: phase.label, tone: phase.tone)],
    );
  }
}

class _SessionTile extends StatelessWidget {
  const _SessionTile({required this.item, required this.now});

  final DaySession item;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final s = item.session;
    final phase = SessionPhase.of(item, now);
    final times =
        '${DateKey.formatMinutes(s.startMinutes)}–'
        '${DateKey.formatMinutes(s.endMinutes)}';
    return ClayListTile(
      title: tr('الفوج {0} · {1}', [item.groupNumber, item.subjectName]),
      subtitle: tr('{0} · {1}\nحاضر {2} · غائب {3} · بلا تسجيل {4}', [
        times,
        item.roomName ?? 'بلا قاعة',
        item.present,
        item.absent,
        item.unmarked < 0 ? 0 : item.unmarked,
      ]),
      subtitleLines: 2,
      onTap: item.cancelled
          ? () => context.push('/groups/${s.groupId}')
          : () => context.push('/attendance/${s.id}'),
      trailing: [ClayBadge(label: phase.label, tone: phase.tone)],
    );
  }
}

/// مجموعاتي: مجموعات الأستاذ النشطة بجدولها وعدد تلاميذها.
class TeacherGroupsScreen extends ConsumerWidget {
  const TeacherGroupsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final groups = ref.watch(myGroupsProvider);
    return groups.when(
      loading: () => const ClaySkeletonList(),
      error: (_, _) => ClayErrorView(
        message: tr('تعذّرت قراءة أفواجك'),
        onRetry: () => ref.invalidate(groupsProvider),
      ),
      data: (items) {
        if (items.isEmpty) {
          return ClayEmptyView(
            title: tr('لا أفواج لك بعد'),
            message: tr('تُنشئ الإدارة أفواجك وتظهر هنا'),
            icon: ClayIcons.groups,
          );
        }
        return ListView.builder(
          padding: const EdgeInsets.all(ClaySpacing.screenPadding),
          itemCount: items.length,
          itemExtent: 112,
          itemBuilder: (context, i) {
            final g = items[i];
            return ClayListTile(
              title: tr('الفوج {0} · {1}', [g.number, g.subjectName]),
              subtitle: tr('{0} · {1} تلميذ\n{2}', [
                g.roomName ?? 'بلا قاعة',
                g.studentCount,
                g.scheduleText,
              ]),
              subtitleLines: 2,
              onTap: () => context.push('/groups/${g.id}'),
              trailing: const [Icon(Icons.chevron_left_rounded)],
            );
          },
        );
      },
    );
  }
}

/// تفاصيل مجموعة الأستاذ: معلوماتها وشبكة حضور دورتها.
class TeacherGroupDetailsScreen extends ConsumerWidget {
  const TeacherGroupDetailsScreen({required this.groupId, super.key});

  final String groupId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = Theme.of(context).textTheme;
    final p = context.palette;
    final item = ref.watch(groupItemProvider(groupId));
    return Scaffold(
      appBar: ClayAppBar(
        title: item == null ? tr('الفوج') : tr('الفوج {0}', [item.number]),
        showBack: true,
      ),
      body: GroupGridView(
        groupId: groupId,
        header: [
          if (item != null)
            Padding(
              padding: const EdgeInsets.only(bottom: ClaySpacing.lg),
              child: ClayCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(item.subjectName, style: text.titleLarge),
                    const SizedBox(height: ClaySpacing.xs),
                    Text(
                      tr('{0} · {1} تلميذ', [
                        item.roomName ?? 'بلا قاعة',
                        item.studentCount,
                      ]),
                      style: text.bodyMedium,
                    ),
                    Text(
                      item.scheduleText,
                      style: text.bodySmall!.copyWith(color: p.textMuted),
                    ),
                    const SizedBox(height: ClaySpacing.md),
                    Row(
                      children: [
                        Expanded(
                          child: ClayButton(
                            label: tr('النتائج'),
                            icon: ClayIcons.attendance,
                            kind: ClayButtonKind.secondary,
                            onPressed: () =>
                                context.push('/groups/${item.id}/grades'),
                          ),
                        ),
                        const SizedBox(width: ClaySpacing.sm),
                        Expanded(
                          child: ClayButton(
                            label: tr('الملفات'),
                            icon: ClayIcons.files,
                            kind: ClayButtonKind.secondary,
                            onPressed: () =>
                                context.push('/groups/${item.id}/files'),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// ورقة حضور حصة للأستاذ: لحصص مجموعاته فقط، يسجّل حاضراً أو غائباً (لا
/// «برخصة»؛ هي للإدارة)، وتُغلق الحصة وتُغيَّب البقية تلقائياً عند نهايتها.
class TeacherSessionRoster extends ConsumerWidget {
  const TeacherSessionRoster({required this.sessionId, super.key});

  final String sessionId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final roster = ref.watch(sessionRosterProvider(sessionId));
    final groups = ref.watch(myGroupsProvider).value;
    final mine =
        roster.value != null &&
        groups != null &&
        groups.any((g) => g.id == roster.value!.session.groupId);
    if (roster.hasValue && groups != null && !mine) {
      return Scaffold(
        appBar: ClayAppBar(title: tr('ورقة الحضور'), showBack: true),
        body: ClayEmptyView(
          title: tr('هذه الحصة ليست من حصصك'),
          icon: ClayIcons.attendance,
        ),
      );
    }
    final groupId = roster.value?.session.groupId;
    return SessionRosterScreen(
      sessionId: sessionId,
      canWrite: true,
      canExcuse: false,
      // الضيف ليس من تلاميذ الفوج: لا ملاحظة عنه.
      studentAction: (student) => student.guest
          ? const SizedBox.shrink()
          : NoteButton(
              studentId: student.studentId,
              studentName: student.name,
              groupId: groupId,
            ),
    );
  }
}

/// رمزي: رمز QR الشخصي للأستاذ يعرضه للماسح عند الدخول والخروج.
class MyQrScreen extends ConsumerWidget {
  const MyQrScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = Theme.of(context).textTheme;
    final p = context.palette;
    final teacher = ref.watch(myTeacherProvider);
    return Scaffold(
      appBar: ClayAppBar(title: tr('رمزي'), showBack: true),
      body: teacher.when(
        loading: () => const ClayLoadingView(),
        error: (_, _) => ClayErrorView(
          message: tr('تعذّرت قراءة بياناتك'),
          onRetry: () => ref.invalidate(myTeacherProvider),
        ),
        data: (t) {
          if (t == null) {
            return ClayEmptyView(title: tr('لا بيانات لحسابك'));
          }
          return ListView(
            padding: const EdgeInsets.all(ClaySpacing.screenPadding),
            children: [
              ClayCard(
                child: Column(
                  children: [
                    Text(t.name, style: text.titleLarge),
                    const SizedBox(height: ClaySpacing.md),
                    ClayQrCode(
                      data: t.qrCode,
                      size: 240,
                      semanticLabel: tr('رمز QR للأستاذ {0}', [t.name]),
                    ),
                    const SizedBox(height: ClaySpacing.sm),
                    Directionality(
                      textDirection: TextDirection.ltr,
                      child: SelectableText(t.qrCode, style: text.bodySmall),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: ClaySpacing.md),
              Text(
                tr(
                  'اعرض هذا الرمز على الماسح عند دخولك قاعة الحصة، وعند خروجك منها: المسح الأول دخول والثاني خروج.',
                ),
                style: text.bodyMedium!.copyWith(color: p.textMuted),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// حضوري: كشف حصصي الشهري، ما حضرتُه وما غبتُ عنه وتأخري.
class MyAttendanceScreen extends ConsumerWidget {
  const MyAttendanceScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final me = ref.watch(myTeacherIdProvider);
    if (me == null) {
      return Scaffold(
        appBar: ClayAppBar(title: tr('حضوري'), showBack: true),
        body: const ClayLoadingView(),
      );
    }
    return TeacherMonthScreen(teacherId: me);
  }
}
