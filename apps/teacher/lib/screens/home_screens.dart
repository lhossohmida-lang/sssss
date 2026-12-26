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
        const SizedBox(height: ClaySpacing.lg),
        _TodayList(
          groups: sessions,
          classes: flags.privateClasses
              ? ref.watch(myClassDayProvider(today))
              : const AsyncData(<ClassDayItem>[]),
          now: now,
          me: session?.entityId,
          shortcuts: Wrap(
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
          onRetry: () {
            ref.invalidate(myDaySessionsProvider);
            ref.invalidate(myClassDayProvider);
          },
        ),
      ],
    );
  }
}

/// حصة اليوم أياً كان نوعها (فوج أو قسم)، بما يُعرض منها وأين تُفتح.
typedef _Lesson = ({
  int start,
  String title,
  String place,
  String counts,
  SessionPhase phase,
  String? path,
});

/// يوم الأستاذ: الحصة الجارية (أو التالية) في لوحة الحبر ومنها إلى ورقة حضورها بضغطة، ثم اختصاراته، ثم بقية
/// حصص اليوم مرتبة بالوقت. حصص الأفواج والأقسام معاً.
class _TodayList extends StatelessWidget {
  const _TodayList({
    required this.groups,
    required this.classes,
    required this.now,
    required this.me,
    required this.shortcuts,
    required this.onRetry,
  });

  final AsyncValue<List<DaySession>> groups;
  final AsyncValue<List<ClassDayItem>> classes;
  final DateTime now;
  final String? me;
  final Widget shortcuts;
  final VoidCallback onRetry;

  _Lesson _ofGroup(DaySession item) {
    final s = item.session;
    return (
      start: s.startMinutes,
      title: tr('الفوج {0} · {1}', [item.groupNumber, item.subjectName]),
      place:
          '${DateKey.formatMinutes(s.startMinutes)}–'
          '${DateKey.formatMinutes(s.endMinutes)} · '
          '${item.roomName ?? tr('بلا قاعة')}',
      counts: tr('حاضر {0} · غائب {1} · بلا تسجيل {2}', [
        item.present,
        item.absent,
        item.unmarked < 0 ? 0 : item.unmarked,
      ]),
      phase: SessionPhase.of(item, now),
      path: item.cancelled ? '/groups/${s.groupId}' : '/attendance/${s.id}',
    );
  }

  _Lesson _ofClass(ClassDayItem item) {
    final minutes = DateKey.minutesOf(now);
    return (
      start: item.startMinutes,
      title: tr('القسم {0} · {1}', [item.className, item.subjectName]),
      place: [
        item.timeText,
        item.roomName ?? tr('بلا قاعة'),
        if (item.substituteId == me && item.teacherId != me)
          tr('بديلاً عن {0}', [item.teacherName]),
      ].join(' · '),
      counts: tr('حاضر {0} · غائب {1} · بلا تسجيل {2}', [
        item.present,
        item.absent,
        item.unmarked,
      ]),
      phase: item.cancelled
          ? SessionPhase.cancelled
          : item.closed
          ? SessionPhase.closed
          : minutes < item.startMinutes
          ? SessionPhase.upcoming
          : minutes < item.endMinutes
          ? SessionPhase.ongoing
          : SessionPhase.finished,
      path: !item.cancelled && item.periodId != null && item.teacherId == me
          ? '/classes/${item.classId}/period/${item.periodId}?date=${item.date}'
          : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    if (groups.hasError || classes.hasError) {
      return ClayErrorView(
        message: tr('تعذّرت قراءة حصص اليوم'),
        onRetry: onRetry,
      );
    }
    final g = groups.value;
    final c = classes.value;
    final lessons = [...?g?.map(_ofGroup), ...?c?.map(_ofClass)]
      ..sort((a, b) => a.start.compareTo(b.start));
    _Lesson? firstIn(SessionPhase phase) =>
        lessons.where((l) => l.phase == phase && l.path != null).firstOrNull;
    final loading = g == null || c == null;
    // في الشكل المعروف قائمة واحدة بالوقت، بلا لوحة للحصة الجارية.
    final focus = loading || context.palette.classic
        ? null
        : firstIn(SessionPhase.ongoing) ?? firstIn(SessionPhase.upcoming);
    final rest = [
      for (final lesson in lessons)
        if (lesson != focus) lesson,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (focus != null) ...[
          _FocusLesson(lesson: focus),
          const SizedBox(height: ClaySpacing.lg),
        ],
        shortcuts,
        const SizedBox(height: ClaySpacing.xl),
        if (focus == null || rest.isNotEmpty) ...[
          Text(
            focus == null ? tr('حصص اليوم') : tr('بقية حصص اليوم'),
            style: text.titleMedium,
          ),
          const SizedBox(height: ClaySpacing.sm),
        ],
        if (loading)
          const SizedBox(
            height: 320,
            child: ClaySkeletonList(count: 3, itemExtent: 96),
          )
        else if (lessons.isEmpty)
          ClayEmptyView(
            title: tr('لا حصص لك اليوم'),
            message: tr('تظهر هنا حصصك المبرمجة في هذا اليوم'),
            icon: ClayIcons.schedule,
          )
        else
          for (final lesson in rest)
            Padding(
              padding: const EdgeInsets.only(bottom: ClaySpacing.sm),
              child: ClayListTile(
                title: lesson.title,
                subtitle: '${lesson.place}\n${lesson.counts}',
                subtitleLines: 2,
                onTap: lesson.path == null
                    ? null
                    : () => context.push(lesson.path!),
                trailing: [
                  ClayBadge(label: lesson.phase.label, tone: lesson.phase.tone),
                ],
              ),
            ),
      ],
    );
  }
}

/// الحصة التي يعمل عليها الأستاذ الآن (أو التي تليها): إجراؤها الوحيد ورقة حضورها.
class _FocusLesson extends StatelessWidget {
  const _FocusLesson({required this.lesson});

  final _Lesson lesson;

  @override
  Widget build(BuildContext context) => ClayPanel(
    child: Builder(
      builder: (context) {
        final text = Theme.of(context).textTheme;
        void open() => context.push(lesson.path!);
        // اللوحة كلها تُضغط كبقية الحصص؛ وقارئ الشاشة يكفيه الزر.
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          excludeFromSemantics: true,
          onTap: open,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClayBadge(label: lesson.phase.label, tone: lesson.phase.tone),
              const SizedBox(height: ClaySpacing.sm),
              Text(lesson.title, style: text.titleLarge),
              Text(lesson.place, style: text.bodyMedium),
              const SizedBox(height: ClaySpacing.xs),
              Text(lesson.counts, style: text.bodySmall),
              const SizedBox(height: ClaySpacing.md),
              ClayButton(
                label: tr('ورقة الحضور'),
                icon: ClayIcons.attendance,
                expand: true,
                onPressed: open,
              ),
            ],
          ),
        );
      },
    ),
  );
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
        return ClayRows(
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
              trailing: const [ClayIcon(Icons.chevron_left_outlined)],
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
