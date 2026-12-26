import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:school_core/school_core.dart';
import 'package:school_ui/school_ui.dart';

/// حساب الأستاذ في الأقسام (كشفه الشهري ودفعاته)، يُعاد كلما تغيّرت حصة أو حضور أو دفعة.
final myClassAccountProvider = StreamProvider.autoDispose<ClassTeacherAccount?>(
  (ref) {
    final me = ref.watch(myTeacherIdProvider);
    if (me == null) return Stream.value(null);
    final service = ref.watch(classPayoutServiceProvider);
    return service.watchChanges().asyncMap((_) => service.account(me));
  },
);

/// قائمة حضور حصة قسم.
final _rosterProvider = StreamProvider.autoDispose
    .family<List<ClassAttendanceItem>, String>(
      (ref, sessionId) =>
          ref.watch(classAttendanceServiceProvider).watchRoster(sessionId),
    );

final _sessionProvider = StreamProvider.autoDispose
    .family<ClassSessionRow?, String>(
      (ref, sessionId) =>
          ref.watch(classAttendanceServiceProvider).watchSession(sessionId),
    );

void _say(BuildContext context, String message) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));
}

/// أقسامي: الأقسام التي يدرّس فيها الأستاذ حصة على الأقل.
class TeacherClassesScreen extends ConsumerWidget {
  const TeacherClassesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ref
        .watch(myClassesProvider)
        .when(
          loading: () => const ClaySkeletonList(),
          error: (_, _) => ClayErrorView(
            message: tr('تعذّرت قراءة أقسامك'),
            onRetry: () => ref.invalidate(myClassesProvider),
          ),
          data: (items) {
            if (items.isEmpty) {
              return ClayEmptyView(
                title: tr('لا أقسام لك بعد'),
                message: tr('تضعك الإدارة في برنامج قسم فيظهر هنا'),
                icon: Icons.class_outlined,
              );
            }
            return ClayRows(
              padding: const EdgeInsets.all(ClaySpacing.screenPadding),
              itemCount: items.length,
              itemExtent: 96,
              itemBuilder: (context, i) {
                final c = items[i];
                return ClayListTile(
                  title: c.fullName,
                  subtitle: tr('{0} · {1} تلميذ', [
                    c.roomName ?? 'بلا قاعة',
                    c.studentCount,
                  ]),
                  onTap: () => context.push('/classes/${c.id}'),
                  trailing: const [ClayIcon(Icons.chevron_left_outlined)],
                );
              },
            );
          },
        );
  }
}

/// قسم من أقسام الأستاذ: حصصه فيه أسبوعياً (يفتح منها الحضور) وتلاميذه.
class TeacherClassDetailsScreen extends ConsumerWidget {
  const TeacherClassDetailsScreen({required this.classId, super.key});

  final String classId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = Theme.of(context).textTheme;
    final p = context.palette;
    final me = ref.watch(myTeacherIdProvider);
    final item = ref
        .watch(myClassesProvider)
        .value
        ?.where((c) => c.id == classId)
        .firstOrNull;
    final periods = ref.watch(classPeriodsProvider(classId)).value;
    final students = ref.watch(classStudentsProvider(classId));
    final mine = [
      for (final weekday in ClassService.studyWeekdays)
        for (final period in periods ?? const <ClassPeriodItem>[])
          if (period.weekday == weekday && period.row.teacherId == me) period,
    ];
    return Scaffold(
      appBar: ClayAppBar(title: item?.fullName ?? tr('القسم'), showBack: true),
      body: ListView(
        padding: const EdgeInsets.all(ClaySpacing.screenPadding),
        children: [
          Text(tr('حصصي في القسم'), style: text.titleMedium),
          const SizedBox(height: ClaySpacing.sm),
          if (periods == null)
            const SizedBox(height: 96, child: ClayLoadingView())
          else if (mine.isEmpty)
            Text(
              tr('لا حصص لك في برنامج هذا القسم'),
              style: text.bodySmall!.copyWith(color: p.textMuted),
            ),
          for (final period in mine)
            Padding(
              padding: const EdgeInsets.only(bottom: ClaySpacing.sm),
              child: ClayListTile(
                title:
                    '${trWeekday(period.weekday)} · '
                    '${period.subjectName}',
                subtitle: '${period.timeText} · ${period.roomName ?? ''}',
                onTap: () =>
                    context.push('/classes/$classId/period/${period.id}'),
                trailing: [ClayBadge(label: tr('الحضور'), tone: ClayTone.info)],
              ),
            ),
          const SizedBox(height: ClaySpacing.lg),
          Text(tr('التلاميذ'), style: text.titleMedium),
          const SizedBox(height: ClaySpacing.sm),
          ...students.when(
            loading: () => const [
              SizedBox(height: 96, child: ClayLoadingView()),
            ],
            error: (_, _) => [
              ClayErrorView(message: tr('تعذّرت قراءة تلاميذ القسم')),
            ],
            data: (list) => [
              if (list.isEmpty)
                Text(
                  tr('لا تلاميذ في القسم بعد'),
                  style: text.bodySmall!.copyWith(color: p.textMuted),
                ),
              for (final student in list)
                Padding(
                  padding: const EdgeInsets.only(bottom: ClaySpacing.sm),
                  child: ClayListTile(
                    title: student.name,
                    trailing: [
                      NoteButton(
                        studentId: student.studentId,
                        studentName: student.name,
                        classId: classId,
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// ورقة حضور حصة قسم للأستاذ: حاضر، غائب، غائب برخصة لتلاميذ حصته، أسبوعاً أسبوعاً حتى اليوم.
class TeacherClassRoster extends ConsumerStatefulWidget {
  const TeacherClassRoster({
    required this.classId,
    required this.periodId,
    this.date,
    super.key,
  });

  final String classId;
  final String periodId;

  /// يوم الحصة؛ آخر يوم يوافقها (اليوم أو قبله) إن غاب.
  final String? date;

  @override
  ConsumerState<TeacherClassRoster> createState() => _TeacherClassRosterState();
}

class _TeacherClassRosterState extends ConsumerState<TeacherClassRoster> {
  String? _date;
  String? _sessionId;
  String? _error;

  /// «تسجيل عدة تلاميذ» مفتوحة مكان الورقة.
  bool _batch = false;

  static String _lastDateOf(int weekday) {
    var day = DateTime.now();
    while (day.weekday != weekday) {
      day = day.subtract(const Duration(days: 1));
    }
    return DateKey.of(day);
  }

  Future<void> _open(String date) async {
    setState(() {
      _date = date;
      _sessionId = null;
      _error = null;
    });
    try {
      final id = await ref
          .read(classAttendanceServiceProvider)
          .sessionFor(widget.periodId, date);
      if (mounted && _date == date) setState(() => _sessionId = id);
    } on ValidationException catch (e) {
      if (mounted) setState(() => _error = e.toString());
    }
  }

  void _shift(int days) {
    final date = DateKey.parse(_date!).add(Duration(days: days));
    _open(DateKey.of(date));
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final me = ref.watch(myTeacherIdProvider);
    final periods = ref.watch(classPeriodsProvider(widget.classId)).value;
    final period = periods?.where((p) => p.id == widget.periodId).firstOrNull;
    final item = ref
        .watch(myClassesProvider)
        .value
        ?.where((c) => c.id == widget.classId)
        .firstOrNull;
    if (periods != null && (period == null || period.row.teacherId != me)) {
      return Scaffold(
        appBar: ClayAppBar(title: tr('ورقة الحضور'), showBack: true),
        body: ClayEmptyView(
          title: tr('هذه الحصة ليست من حصصك'),
          icon: ClayIcons.attendance,
        ),
      );
    }
    if (period != null && _date == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _date == null) {
          _open(widget.date ?? _lastDateOf(period.weekday));
        }
      });
    }
    final today = DateKey.of(DateTime.now());
    final canNext =
        _date != null &&
        DateKey.of(DateKey.parse(_date!).add(const Duration(days: 7)))
                .compareTo(today) <=
            0;
    final session = _sessionId == null
        ? null
        : ref.watch(_sessionProvider(_sessionId!)).value;
    if (_batch && session != null && session.status != 'cancelled') {
      return _ClassBatch(
        sessionId: session.id,
        onClose: () => setState(() => _batch = false),
      );
    }
    return Scaffold(
      appBar: ClayAppBar(
        title: period == null
            ? tr('الحضور')
            : tr('حضور {0}{1}', [
                period.subjectName,
                item == null ? '' : ' · ${item.fullName}',
              ]),
        showBack: true,
      ),
      body: period == null
          ? const ClayLoadingView()
          : Column(
              children: [
                Padding(
                  padding: const EdgeInsets.all(ClaySpacing.sm),
                  child: Row(
                    children: [
                      IconButton(
                        tooltip: tr('الأسبوع السابق'),
                        icon: const ClayIcon(Icons.chevron_right_outlined),
                        onPressed: _date == null ? null : () => _shift(-7),
                      ),
                      Expanded(
                        child: Text(
                          _date == null
                              ? ''
                              : '${trWeekday(period.weekday)} '
                                    '$_date · ${period.timeText}',
                          textAlign: TextAlign.center,
                          style: text.titleSmall,
                        ),
                      ),
                      IconButton(
                        tooltip: tr('الأسبوع التالي'),
                        icon: const ClayIcon(Icons.chevron_left_outlined),
                        onPressed: canNext ? () => _shift(7) : null,
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: _error != null
                      ? ClayErrorView(message: _error!)
                      : session == null
                      ? const ClayLoadingView()
                      : session.status == 'cancelled'
                      ? ClayEmptyView(
                          title: tr('الحصة ملغاة'),
                          message: tr('لا يُسجَّل فيها حضور'),
                          icon: ClayIcons.close,
                        )
                      : _Roster(
                          sessionId: session.id,
                          classId: widget.classId,
                          today: _date == today,
                          onBatch: () => setState(() => _batch = true),
                        ),
                ),
              ],
            ),
    );
  }
}

/// «تسجيل عدة تلاميذ» من القسم: حاضر أو غائب (حضور الأقسام بلا وقت دخول).
class _ClassBatch extends ConsumerStatefulWidget {
  const _ClassBatch({required this.sessionId, required this.onClose});

  final String sessionId;
  final VoidCallback onClose;

  @override
  ConsumerState<_ClassBatch> createState() => _ClassBatchState();
}

class _ClassBatchState extends ConsumerState<_ClassBatch> {
  List<ClassAttendanceItem>? _items;
  List<BatchStudent> _students = const [];

  @override
  Widget build(BuildContext context) {
    final items = ref.watch(_rosterProvider(widget.sessionId)).value;
    if (items != null && !identical(items, _items)) {
      _items = items;
      _students = [
        for (final item in items)
          BatchStudent(
            id: item.studentId,
            name: item.name,
            status: item.status,
          ),
      ];
    }
    if (_items == null) return const Scaffold(body: ClayLoadingView());
    return AttendanceBatchView(
      students: _students,
      statuses: const [AttendanceStatus.present, AttendanceStatus.absent],
      onRecord: (students, status, _) => ref
          .read(classAttendanceServiceProvider)
          .markMany(widget.sessionId, students, status),
      onClose: widget.onClose,
    );
  }
}

class _Roster extends ConsumerWidget {
  const _Roster({
    required this.sessionId,
    required this.classId,
    required this.today,
    required this.onBatch,
  });

  final String sessionId;
  final String classId;

  /// حصة اليوم: يُعرض مسح البطاقات.
  final bool today;
  final VoidCallback onBatch;

  void _scan(
    BuildContext context,
    ClassAttendanceService service,
    QrCodeSource Function() camera,
  ) {
    unawaited(
      Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => AttendanceScanScreen(
            source: camera(),
            onScan: (code) => service.scanCard(sessionId, code),
            counts: (ref) {
              final items = ref.watch(_rosterProvider(sessionId)).value;
              return items == null
                  ? null
                  : (
                      present: items
                          .where((i) => i.status == AttendanceStatus.present)
                          .length,
                      total: items.length,
                    );
            },
          ),
        ),
      ),
    );
  }

  static const _tones = {
    AttendanceStatus.present: ClayTone.success,
    AttendanceStatus.absent: ClayTone.danger,
    AttendanceStatus.excused: ClayTone.excused,
  };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final service = ref.read(classAttendanceServiceProvider);
    final text = Theme.of(context).textTheme;
    final camera = today ? ref.watch(qrCameraFactoryProvider) : null;
    Future<void> run(Future<void> Function() action) async {
      try {
        await action();
      } on ValidationException catch (e) {
        if (context.mounted) _say(context, e.toString());
      }
    }

    return ref
        .watch(_rosterProvider(sessionId))
        .when(
          loading: () => const ClayLoadingView(),
          error: (_, _) => ClayErrorView(
            message: tr('تعذّرت قراءة قائمة الحضور'),
            onRetry: () => ref.invalidate(_rosterProvider(sessionId)),
          ),
          data: (items) {
            if (items.isEmpty) {
              return ClayEmptyView(
                title: tr('لا تلاميذ في القسم في هذا اليوم'),
                icon: ClayIcons.students,
              );
            }
            final rest = items.where((item) => item.status == null).length;
            return Column(
              children: [
                Expanded(
                  child: ListView.builder(
                    padding: const EdgeInsets.symmetric(
                      horizontal: ClaySpacing.screenPadding,
                    ),
                    itemCount: items.length + 1,
                    itemBuilder: (context, i) {
                      if (i == 0) {
                        return Column(
                          children: [
                            ClayButton(
                              key: const Key('batch-open'),
                              label: tr('تسجيل عدة تلاميذ'),
                              icon: Icons.checklist_outlined,
                              expand: true,
                              onPressed: onBatch,
                            ),
                            if (camera != null)
                              ClayButton(
                                key: const Key('scan-open'),
                                label: tr('مسح البطاقات'),
                                icon: ClayIcons.scan,
                                kind: ClayButtonKind.secondary,
                                expand: true,
                                onPressed: () =>
                                    _scan(context, service, camera),
                              ),
                            const SizedBox(height: ClaySpacing.sm),
                          ],
                        );
                      }
                      final item = items[i - 1];
                      return Padding(
                        padding: const EdgeInsets.only(bottom: ClaySpacing.sm),
                        child: ClayCard(
                          flat: true,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      item.name,
                                      style: text.titleSmall,
                                    ),
                                  ),
                                  if (item.status != null)
                                    ClayBadge(
                                      label: item.status!.label,
                                      tone: _tones[item.status!]!,
                                    ),
                                  NoteButton(
                                    studentId: item.studentId,
                                    studentName: item.name,
                                    classId: classId,
                                  ),
                                ],
                              ),
                              Wrap(
                                spacing: ClaySpacing.sm,
                                children: [
                                  for (final status in AttendanceStatus.values)
                                    ClayChip(
                                      key: Key(
                                        'class-mark-${item.studentId}-'
                                        '${status.code}',
                                      ),
                                      label: status.label,
                                      selected: item.status == status,
                                      onTap: () => run(
                                        () => item.status == status
                                            ? service.clear(
                                                sessionId,
                                                item.studentId,
                                              )
                                            : service.mark(
                                                sessionId,
                                                item.studentId,
                                                status,
                                              ),
                                      ),
                                    ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
                if (rest > 0)
                  Padding(
                    padding: const EdgeInsets.all(ClaySpacing.screenPadding),
                    child: ClayButton(
                      key: const Key('class-mark-rest'),
                      label: tr('الباقون ({0}) حاضرون', [rest]),
                      expand: true,
                      onPressed: () => run(
                        () => service
                            .markRest(sessionId, AttendanceStatus.present)
                            .then((_) {}),
                      ),
                    ),
                  ),
              ],
            );
          },
        );
  }
}

/// زر «ملاحظة لولي الأمر» في صف تلميذ (قائمة القسم وقائمة الفوج).
class NoteButton extends ConsumerWidget {
  const NoteButton({
    required this.studentId,
    required this.studentName,
    this.classId,
    this.groupId,
    super.key,
  });

  final String studentId;
  final String studentName;
  final String? classId;
  final String? groupId;

  @override
  Widget build(BuildContext context, WidgetRef ref) => IconButton(
    key: Key('note-$studentId'),
    tooltip: tr('ملاحظة لولي الأمر'),
    icon: const ClayIcon(Icons.edit_note_outlined),
    onPressed: () => showDialog<void>(
      context: context,
      builder: (_) => StudentNoteDialog(
        studentId: studentId,
        studentName: studentName,
        classId: classId,
        groupId: groupId,
      ),
    ),
  );
}

/// نافذة ملاحظة الأستاذ لولي الأمر: النوع والنص، وتحتها ما كتبه سابقاً عن التلميذ.
/// تصل الوليّ فوراً دون موافقة الإدارة (والإدارة تراقب وتُخفي ما لا يصلح).
class StudentNoteDialog extends ConsumerStatefulWidget {
  const StudentNoteDialog({
    required this.studentId,
    required this.studentName,
    this.classId,
    this.groupId,
    super.key,
  });

  final String studentId;
  final String studentName;
  final String? classId;
  final String? groupId;

  @override
  ConsumerState<StudentNoteDialog> createState() => _StudentNoteDialogState();
}

class _StudentNoteDialogState extends ConsumerState<StudentNoteDialog> {
  final _body = TextEditingController();
  StudentNoteKind _kind = StudentNoteKind.study;
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _body.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final me = ref.read(myTeacherIdProvider);
    if (me == null || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref
          .read(studentNoteServiceProvider)
          .add(
            teacherId: me,
            studentId: widget.studentId,
            kind: _kind,
            body: _body.text,
            classId: widget.classId,
            groupId: widget.groupId,
          );
      if (!mounted) return;
      Navigator.of(context).pop();
      _say(
        context,
        tr('أُرسلت الملاحظة إلى ولي أمر {0}', [widget.studentName]),
      );
    } on ValidationException catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final p = context.palette;
    final previous =
        ref.watch(myNotesForStudentProvider(widget.studentId)).value ??
        const <StudentNoteItem>[];
    return ClayDialog(
      title: tr('ملاحظة لولي أمر {0}', [widget.studentName]),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: ClaySpacing.sm,
              runSpacing: ClaySpacing.sm,
              children: [
                for (final kind in StudentNoteKind.values)
                  ClayChip(
                    key: Key('note-kind-${kind.code}'),
                    label: kind.label,
                    selected: _kind == kind,
                    onTap: () => setState(() => _kind = kind),
                  ),
              ],
            ),
            const SizedBox(height: ClaySpacing.md),
            ClayTextField(
              key: const Key('note-body'),
              controller: _body,
              label: tr('الملاحظة'),
              maxLines: 4,
              maxLength: StudentNoteService.maxLength,
              error: _error,
            ),
            Text(
              tr('تصل ولي الأمر فوراً في التطبيق وبرسالة نصية.'),
              style: text.bodySmall!.copyWith(color: p.textMuted),
            ),
            if (previous.isNotEmpty) ...[
              const SizedBox(height: ClaySpacing.md),
              Text(tr('ملاحظاتي لهذا التلميذ'), style: text.titleSmall),
              for (final note in previous.take(5))
                Padding(
                  padding: const EdgeInsets.only(top: ClaySpacing.xs),
                  child: Text(
                    '${paymentDateText(note.row.createdAt)} · '
                    '${note.kind.label}${note.hidden ? tr(' (أخفتها الإدارة)') : ''}'
                    '\n${note.row.body}',
                    style: text.bodySmall,
                  ),
                ),
            ],
          ],
        ),
      ),
      actions: [
        ClayButton(
          label: tr('إلغاء'),
          kind: ClayButtonKind.secondary,
          onPressed: () => Navigator.of(context).pop(),
        ),
        ClayButton(
          key: const Key('note-send'),
          label: tr('إرسال'),
          onPressed: _busy ? null : _send,
        ),
      ],
    );
  }
}

/// «أقسامي» في خلاصي: كشف الأجر الشهري عن حصص الأقسام ودفعات الإدارة (قراءة فقط).
class MyClassPayPanel extends ConsumerStatefulWidget {
  const MyClassPayPanel({super.key});

  @override
  ConsumerState<MyClassPayPanel> createState() => _MyClassPayPanelState();
}

class _MyClassPayPanelState extends ConsumerState<MyClassPayPanel> {
  late String _month = DateKey.of(DateTime.now()).substring(0, 7);

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final p = context.palette;
    return ref
        .watch(myClassAccountProvider)
        .when(
          loading: () => const ClaySkeletonList(),
          error: (_, _) => ClayErrorView(
            message: tr('تعذّر حساب أجرك في الأقسام'),
            onRetry: () => ref.invalidate(myClassAccountProvider),
          ),
          data: (account) {
            if (account == null) return const ClayLoadingView();
            final lines = account.statement.lines
                .where((line) => line.month == _month)
                .toList();
            final months = {
              ...account.byMonth.keys,
              DateKey.of(DateTime.now()).substring(0, 7),
            }.toList()..sort((a, b) => b.compareTo(a));
            return ListView(
              padding: const EdgeInsets.all(ClaySpacing.screenPadding),
              children: [
                ClayCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(tr('الباقي لي من الأقسام'), style: text.bodyMedium),
                      Text(
                        Money.format(account.remaining),
                        key: const Key('my-class-remaining'),
                        style: text.headlineSmall!.copyWith(
                          color: account.remaining > 0
                              ? p.status.warning
                              : p.text,
                        ),
                      ),
                      Text(
                        tr('استحققت {0} · استلمت {1}', [
                          Money.format(account.earned),
                          Money.format(account.paid),
                        ]),
                        style: text.bodySmall!.copyWith(color: p.textMuted),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: ClaySpacing.md),
                Wrap(
                  spacing: ClaySpacing.sm,
                  runSpacing: ClaySpacing.sm,
                  children: [
                    for (final month in months.take(6))
                      ClayChip(
                        label: trMonthLabel(month),
                        selected: month == _month,
                        onTap: () => setState(() => _month = month),
                      ),
                  ],
                ),
                const SizedBox(height: ClaySpacing.md),
                Text(
                  tr('كشف {0}: {1}', [
                    trMonthLabel(_month),
                    Money.format(account.byMonth[_month] ?? 0),
                  ]),
                  style: text.titleSmall,
                ),
                const SizedBox(height: ClaySpacing.sm),
                if (lines.isEmpty)
                  Text(
                    tr('لا حصص منعقدة ولا أجر في هذا الشهر'),
                    style: text.bodySmall!.copyWith(color: p.textMuted),
                  ),
                for (final line in lines)
                  Padding(
                    padding: const EdgeInsets.only(bottom: ClaySpacing.sm),
                    child: ClayListTile(
                      title: line.label,
                      subtitle: [
                        if (line.sessions > 0 && line.kind == 'sessions')
                          tr('{0} حصة · {1}', [
                            line.sessions,
                            trDuration(line.minutes),
                          ]),
                        line.detail,
                      ].where((part) => part.isNotEmpty).join(' · '),
                      subtitleLines: 2,
                      trailing: [
                        ClayBadge(
                          label: Money.format(line.amount),
                          tone: line.amount < 0
                              ? ClayTone.danger
                              : ClayTone.neutral,
                        ),
                      ],
                    ),
                  ),
                const SizedBox(height: ClaySpacing.md),
                Text(tr('ما استلمته'), style: text.titleSmall),
                const SizedBox(height: ClaySpacing.sm),
                if (account.payments.isEmpty)
                  Text(
                    tr('لم تُسلَّم لك دفعة بعد'),
                    style: text.bodySmall!.copyWith(color: p.textMuted),
                  ),
                for (final payment in account.payments)
                  Padding(
                    padding: const EdgeInsets.only(bottom: ClaySpacing.sm),
                    child: ClayListTile(
                      title: Money.format(payment.amount),
                      subtitle: tr('{0} · وصل {1}', [
                        paymentDateText(payment.paidAt),
                        payment.receiptNumber,
                      ]),
                    ),
                  ),
              ],
            );
          },
        );
  }
}
