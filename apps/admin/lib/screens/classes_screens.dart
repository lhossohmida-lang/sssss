import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:school_core/school_core.dart';
import 'package:school_ui/school_ui.dart';

// ---------------------------------------------------------------------------
// مزوّدات الشاشات
// ---------------------------------------------------------------------------

final _classProvider = StreamProvider.autoDispose.family<ClassItem?, String>(
  (ref, id) => ref.watch(classServiceProvider).watchOne(id),
);

final _periodsProvider = StreamProvider.autoDispose
    .family<List<ClassPeriodItem>, String>(
      (ref, id) => ref.watch(classServiceProvider).watchPeriods(id),
    );

final _studentsProvider = StreamProvider.autoDispose
    .family<List<ClassStudentItem>, String>(
      (ref, id) => ref.watch(classServiceProvider).watchStudents(id),
    );

final _absencesProvider = StreamProvider.autoDispose
    .family<Map<String, int>, String>(
      (ref, id) =>
          ref.watch(classAttendanceServiceProvider).watchAbsenceCounts(id),
    );

final _feeStatusProvider = StreamProvider.autoDispose
    .family<Map<String, ClassFeeStatus>, String>(
      (ref, id) => ref
          .watch(classFeeServiceProvider)
          .watchStatuses(id, graceDays: ref.watch(classFeeGraceDaysProvider)),
    );

typedef _AccountKey = ({String classId, String studentId});

final _accountProvider = StreamProvider.autoDispose
    .family<List<ClassFeeItem>, _AccountKey>(
      (ref, key) => ref
          .watch(classFeeServiceProvider)
          .watchAccount(key.classId, key.studentId),
    );

final _rosterProvider = StreamProvider.autoDispose
    .family<List<ClassAttendanceItem>, String>(
      (ref, sessionId) =>
          ref.watch(classAttendanceServiceProvider).watchRoster(sessionId),
    );

/// يعرض رسالة خطأ التحقق أو نجاح العملية أسفل الشاشة.
void _say(BuildContext context, String message) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));
}

/// ينفّذ [action] ويعرض رسالة الخطأ إن رفضه التحقق.
Future<bool> _run(
  BuildContext context,
  Future<Object?> Function() action,
) async {
  try {
    await action();
    return true;
  } on ValidationException catch (e) {
    if (context.mounted) _say(context, e.toString());
    return false;
  }
}

ClayTone _feeTone(ClassFeeState state) => switch (state) {
  ClassFeeState.paid => ClayTone.success,
  ClassFeeState.partial => ClayTone.warning,
  ClassFeeState.unpaid => ClayTone.info,
  ClassFeeState.late => ClayTone.danger,
  ClassFeeState.none => ClayTone.neutral,
};

// ---------------------------------------------------------------------------
// قائمة الأقسام
// ---------------------------------------------------------------------------

/// أقسام المدرسة الخاصة: السنوات الدراسية وأقسام كل سنة.
class ClassesScreen extends ConsumerStatefulWidget {
  const ClassesScreen({super.key});

  @override
  ConsumerState<ClassesScreen> createState() => _ClassesScreenState();
}

class _ClassesScreenState extends ConsumerState<ClassesScreen> {
  String? _levelId;

  Future<void> _add(List<LevelRow> levels) async {
    if (levels.isEmpty) {
      _say(context, 'أضف السنوات الدراسية أولاً من الإعدادات');
      return;
    }
    final id = await showDialog<String>(
      context: context,
      builder: (_) => _ClassDialog(levels: levels, levelId: _levelId),
    );
    if (id != null && mounted) unawaited(context.push('/classes/$id'));
  }

  @override
  Widget build(BuildContext context) {
    final levels = ref.watch(levelsProvider).value ?? const <LevelRow>[];
    final canAdd = ref.can(PermissionModule.classes, PermissionAction.add);
    final canPay = ref.can(PermissionModule.classes, PermissionAction.view);
    final late = ref.watch(lateClassFeesProvider).value?.length ?? 0;
    final data = ref
        .watch(classesProvider)
        .whenData(
          (items) => [
            for (final item in items)
              if (_levelId == null || item.row.levelId == _levelId) item,
          ],
        );
    return Scaffold(
      appBar: ClayAppBar(
        title: 'أقسام المدرسة',
        showBack: true,
        actions: [
          if (canPay)
            IconButton(
              tooltip: late == 0
                  ? 'المتأخرون في الرسوم'
                  : 'المتأخرون في الرسوم ($late)',
              icon: Badge(
                isLabelVisible: late > 0,
                label: Text('$late'),
                child: const Icon(Icons.money_off_outlined),
              ),
              onPressed: () => context.push('/classes/late'),
            ),
        ],
      ),
      body: Column(
        children: [
          if (levels.isNotEmpty)
            SizedBox(
              height: 56,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(
                  horizontal: ClaySpacing.screenPadding,
                  vertical: ClaySpacing.sm,
                ),
                children: [
                  ClayChip(
                    label: 'كل السنوات',
                    selected: _levelId == null,
                    onTap: () => setState(() => _levelId = null),
                  ),
                  for (final level in levels) ...[
                    const SizedBox(width: ClaySpacing.sm),
                    ClayChip(
                      label: level.name,
                      selected: _levelId == level.id,
                      onTap: () => setState(() => _levelId = level.id),
                    ),
                  ],
                ],
              ),
            ),
          Expanded(
            child: ClayListPage<ClassItem>(
              title: 'أقسام المدرسة',
              embedded: true,
              data: data,
              emptyTitle: 'لا توجد أقسام بعد',
              emptyMessage: 'أنشئ أقسام كل سنة دراسية، ثم برنامج دراستها الأسبوعي وتلاميذها',
              searchHint: 'ابحث عن قسم',
              matches: (item, query) => item.fullName.contains(query),
              onRetry: () => ref.invalidate(classesProvider),
              addLabel: 'إضافة قسم',
              onAdd: canAdd ? () => _add(levels) : null,
              itemBuilder: (context, item) => ClayListTile(
                leading: const Icon(Icons.class_outlined),
                title: item.fullName,
                subtitle:
                    '${item.studentCount} تلميذ · '
                    '${item.periodCount} حصة في الأسبوع'
                    '${item.roomName == null ? '' : ' · ${item.roomName}'}',
                onTap: () => context.push('/classes/${item.id}'),
                trailing: const [Icon(Icons.chevron_left_rounded)],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// إضافة قسم أو تعديله.
class _ClassDialog extends ConsumerStatefulWidget {
  const _ClassDialog({required this.levels, this.levelId, this.initial});

  final List<LevelRow> levels;
  final String? levelId;
  final ClassItem? initial;

  @override
  ConsumerState<_ClassDialog> createState() => _ClassDialogState();
}

class _ClassDialogState extends ConsumerState<_ClassDialog> {
  late final _name = TextEditingController(text: widget.initial?.name ?? '');
  late final _fee = TextEditingController(
    text: widget.initial == null ? '' : '${widget.initial!.row.monthlyFee}',
  );
  late String? _levelId =
      widget.initial?.row.levelId ??
      widget.levelId ??
      widget.levels.firstOrNull?.id;
  late String? _roomId = widget.initial?.row.roomId;
  Map<String, String> _errors = const {};
  bool _saving = false;

  @override
  void dispose() {
    _name.dispose();
    _fee.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_saving) return;
    final fee = _fee.text.trim().isEmpty ? 0 : Num.tryParse(_fee.text);
    if (fee == null) {
      setState(() => _errors = {'monthlyFee': 'أدخل رقماً صحيحاً'});
      return;
    }
    if (_levelId == null) {
      setState(() => _errors = {'level': 'اختر السنة الدراسية'});
      return;
    }
    setState(() {
      _saving = true;
      _errors = const {};
    });
    final service = ref.read(classServiceProvider);
    try {
      final initial = widget.initial;
      final id = initial == null
          ? await service.create(
              levelId: _levelId!,
              name: _name.text,
              roomId: _roomId,
              monthlyFee: fee,
            )
          : await service
                .update(
                  initial.id,
                  name: _name.text,
                  roomId: _roomId,
                  monthlyFee: fee,
                )
                .then((_) => initial.id);
      if (mounted) Navigator.of(context).pop(id);
    } on ValidationException catch (e) {
      if (mounted) setState(() => _errors = e.errors);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final rooms = ref.watch(roomsProvider).value ?? const <RoomRow>[];
    return ClayDialog(
      title: widget.initial == null ? 'إضافة قسم' : 'تعديل القسم',
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (widget.initial == null) ...[
            ClayDropdown<String>(
              label: 'السنة الدراسية',
              value: _levelId,
              searchable: false,
              error: _errors['level'],
              options: [
                for (final level in widget.levels)
                  ClayOption(value: level.id, label: level.name),
              ],
              onChanged: (value) => setState(() => _levelId = value),
            ),
            const SizedBox(height: ClaySpacing.md),
          ],
          ClayTextField(
            key: const Key('class-name'),
            controller: _name,
            label: 'اسم القسم',
            hint: 'مثل: أ، ب، 1',
            autofocus: true,
            error: _errors['name'],
          ),
          const SizedBox(height: ClaySpacing.md),
          ClayDropdown<String?>(
            label: 'قاعة القسم',
            value: _roomId,
            options: [
              const ClayOption(value: null, label: 'بلا قاعة ثابتة'),
              for (final room in rooms)
                ClayOption(value: room.id, label: room.name),
            ],
            onChanged: (value) => setState(() => _roomId = value),
          ),
          const SizedBox(height: ClaySpacing.md),
          ClayTextField(
            controller: _fee,
            label: 'رسوم الشهر (${Money.currency})',
            keyboardType: TextInputType.number,
            textDirection: TextDirection.ltr,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            helper: 'المبلغ المقترح عند تسجيل رسوم تلميذ',
            error: _errors['monthlyFee'],
            onSubmitted: (_) => _submit(),
          ),
        ],
      ),
      actions: [
        ClayButton(label: 'حفظ', loading: _saving, onPressed: _submit),
        ClayButton(
          label: 'إلغاء',
          kind: ClayButtonKind.secondary,
          onPressed: () => Navigator.of(context).pop(),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// تفاصيل القسم: برنامج الدراسة والتلاميذ
// ---------------------------------------------------------------------------

class ClassDetailsScreen extends ConsumerWidget {
  const ClassDetailsScreen({required this.classId, super.key});

  final String classId;

  Future<void> _edit(BuildContext context, WidgetRef ref, ClassItem item) =>
      showDialog<String>(
        context: context,
        builder: (_) => _ClassDialog(
          levels: ref.read(levelsProvider).value ?? const [],
          initial: item,
        ),
      );

  Future<void> _delete(
    BuildContext context,
    WidgetRef ref,
    ClassItem item,
  ) async {
    final ok = await showClayConfirm(
      context,
      title: 'حذف القسم',
      message:
          'سيختفي القسم «${item.fullName}» وبرنامجه. يبقى حضور تلاميذه '
          'ورسومهم في السجل.',
      confirmLabel: 'حذف',
      danger: true,
    );
    if (!ok || !context.mounted) return;
    final done = await _run(
      context,
      () => ref.read(classServiceProvider).delete(item.id),
    );
    if (done && context.mounted) context.pop();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final item = ref.watch(_classProvider(classId));
    final canEdit = ref.can(PermissionModule.classes, PermissionAction.edit);
    final canDelete = ref.can(
      PermissionModule.classes,
      PermissionAction.delete,
    );
    return item.when(
      loading: () => const Scaffold(body: ClayLoadingView()),
      error: (_, _) => Scaffold(
        appBar: const ClayAppBar(title: 'القسم', showBack: true),
        body: ClayErrorView(
          message: 'تعذّرت قراءة القسم',
          onRetry: () => ref.invalidate(_classProvider(classId)),
        ),
      ),
      data: (item) {
        if (item == null) {
          return const Scaffold(
            appBar: ClayAppBar(title: 'القسم', showBack: true),
            body: ClayEmptyView(title: 'القسم غير موجود'),
          );
        }
        return DefaultTabController(
          length: 2,
          child: Scaffold(
            appBar: ClayAppBar(
              title: item.fullName,
              showBack: true,
              actions: [
                if (canEdit)
                  IconButton(
                    tooltip: 'تعديل القسم',
                    icon: const Icon(ClayIcons.edit),
                    onPressed: () => _edit(context, ref, item),
                  ),
                if (canDelete)
                  IconButton(
                    tooltip: 'حذف القسم',
                    icon: const Icon(ClayIcons.delete),
                    onPressed: () => _delete(context, ref, item),
                  ),
              ],
            ),
            body: Column(
              children: [
                const TabBar(
                  tabs: [
                    Tab(text: 'برنامج الدراسة'),
                    Tab(text: 'التلاميذ'),
                  ],
                ),
                Expanded(
                  child: TabBarView(
                    children: [
                      _TimetableTab(item: item),
                      _StudentsTab(item: item),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// برنامج الدراسة الأسبوعي: عمود لكل يوم من الأحد إلى الخميس.
class _TimetableTab extends ConsumerWidget {
  const _TimetableTab({required this.item});

  final ClassItem item;

  Future<void> _editPeriod(
    BuildContext context,
    WidgetRef ref, {
    ClassPeriodItem? period,
    int weekday = 7,
  }) => showDialog<void>(
    context: context,
    builder: (_) =>
        _PeriodDialog(item: item, initial: period, weekday: weekday),
  );

  Future<void> _remove(
    BuildContext context,
    WidgetRef ref,
    ClassPeriodItem period,
  ) async {
    final ok = await showClayConfirm(
      context,
      title: 'حذف الحصة',
      message:
          'حذف حصة ${period.subjectName} يوم '
          '${GroupService.weekdayName(period.weekday)} ${period.timeText}؟ '
          'يبقى الحضور المسجل فيها.',
      confirmLabel: 'حذف',
      danger: true,
    );
    if (ok && context.mounted) {
      await _run(
        context,
        () => ref.read(classServiceProvider).removePeriod(period.id),
      );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = Theme.of(context).textTheme;
    final p = context.palette;
    final canEdit = ref.can(PermissionModule.classes, PermissionAction.edit);
    final canAttend =
        ref.can(PermissionModule.attendance, PermissionAction.add) || canEdit;
    final periods = ref.watch(_periodsProvider(item.id));
    return periods.when(
      loading: () => const ClayLoadingView(),
      error: (_, _) => ClayErrorView(
        message: 'تعذّرت قراءة برنامج الدراسة',
        onRetry: () => ref.invalidate(_periodsProvider(item.id)),
      ),
      data: (periods) => ListView(
        padding: const EdgeInsets.all(ClaySpacing.screenPadding),
        children: [
          Text(
            'أيام الدراسة من الأحد إلى الخميس، وعطلة: الجمعة والسبت.',
            style: text.bodySmall!.copyWith(color: p.textMuted),
          ),
          const SizedBox(height: ClaySpacing.md),
          for (final day in ClassService.studyWeekdays) ...[
            Row(
              children: [
                Expanded(
                  child: Semantics(
                    header: true,
                    child: Text(
                      GroupService.weekdayName(day),
                      style: text.titleSmall,
                    ),
                  ),
                ),
                if (canEdit)
                  IconButton(
                    tooltip: 'إضافة حصة يوم ${GroupService.weekdayName(day)}',
                    icon: const Icon(ClayIcons.add),
                    onPressed: () => _editPeriod(context, ref, weekday: day),
                  ),
              ],
            ),
            if (!periods.any((period) => period.weekday == day))
              Padding(
                padding: const EdgeInsets.only(bottom: ClaySpacing.sm),
                child: Text(
                  'لا حصص',
                  style: text.bodySmall!.copyWith(color: p.textMuted),
                ),
              ),
            for (final period in periods.where((p) => p.weekday == day))
              Padding(
                padding: const EdgeInsets.only(bottom: ClaySpacing.sm),
                child: ClayListTile(
                  title: '${period.timeText}  ${period.subjectName}',
                  subtitle: [
                    period.teacherName,
                    period.roomName ?? item.roomName,
                  ].whereType<String>().join(' · '),
                  onTap: canEdit
                      ? () => _editPeriod(context, ref, period: period)
                      : null,
                  trailing: [
                    if (canAttend)
                      IconButton(
                        tooltip: 'الحضور',
                        icon: const Icon(Icons.fact_check_outlined),
                        onPressed: () => context.push(
                          '/classes/${item.id}/period/${period.id}',
                        ),
                      ),
                    if (canEdit)
                      IconButton(
                        tooltip: 'حذف الحصة',
                        icon: const Icon(ClayIcons.delete),
                        onPressed: () => _remove(context, ref, period),
                      ),
                  ],
                ),
              ),
            const Divider(),
          ],
        ],
      ),
    );
  }
}

/// إضافة حصة أسبوعية أو تعديلها، مع رسالة التعارض إن وُجد.
class _PeriodDialog extends ConsumerStatefulWidget {
  const _PeriodDialog({
    required this.item,
    required this.weekday,
    this.initial,
  });

  final ClassItem item;
  final int weekday;
  final ClassPeriodItem? initial;

  @override
  ConsumerState<_PeriodDialog> createState() => _PeriodDialogState();
}

class _PeriodDialogState extends ConsumerState<_PeriodDialog> {
  late int _weekday = widget.initial?.weekday ?? widget.weekday;
  late int _start = widget.initial?.startMinutes ?? 480;
  late int _end = widget.initial?.endMinutes ?? 540;
  late String? _subjectId = widget.initial?.row.subjectId;
  late String? _teacherId = widget.initial?.row.teacherId;
  late String? _roomId = widget.initial?.row.roomId;
  Map<String, String> _errors = const {};
  bool _saving = false;

  Future<void> _pickTime({required bool start}) async {
    final picked = await showClayTimePicker(
      context,
      title: start ? 'بداية الحصة' : 'نهاية الحصة',
      initial: start ? _start : _end,
    );
    if (picked == null) return;
    setState(() {
      if (start) {
        final length = _end - _start;
        _start = picked;
        _end = (picked + (length > 0 ? length : 60)).clamp(0, 24 * 60);
      } else {
        _end = picked;
      }
    });
  }

  Future<void> _submit() async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _errors = const {};
    });
    final service = ref.read(classServiceProvider);
    try {
      final initial = widget.initial;
      if (initial == null) {
        await service.addPeriod(
          classId: widget.item.id,
          weekday: _weekday,
          startMinutes: _start,
          endMinutes: _end,
          subjectId: _subjectId ?? '',
          teacherId: _teacherId ?? '',
          roomId: _roomId,
        );
      } else {
        await service.updatePeriod(
          initial.id,
          weekday: _weekday,
          startMinutes: _start,
          endMinutes: _end,
          subjectId: _subjectId ?? '',
          teacherId: _teacherId ?? '',
          roomId: _roomId,
        );
      }
      if (mounted) Navigator.of(context).pop();
    } on ValidationException catch (e) {
      if (mounted) setState(() => _errors = e.errors);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final p = context.palette;
    final subjects = [
      for (final subject
          in ref.watch(subjectsProvider).value ?? const <SubjectItem>[])
        if (subject.subject.levelId == null ||
            subject.subject.levelId == widget.item.row.levelId)
          subject,
    ];
    final teachers = ref.watch(teachersProvider).value ?? const <TeacherItem>[];
    final rooms = ref.watch(roomsProvider).value ?? const <RoomRow>[];
    final timeError = _errors['time'];
    return ClayDialog(
      title: widget.initial == null ? 'إضافة حصة' : 'تعديل الحصة',
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ClayDropdown<int>(
            label: 'اليوم',
            value: _weekday,
            searchable: false,
            error: _errors['weekday'],
            options: [
              for (final day in ClassService.studyWeekdays)
                ClayOption(value: day, label: GroupService.weekdayName(day)),
            ],
            onChanged: (value) => setState(() => _weekday = value ?? _weekday),
          ),
          const SizedBox(height: ClaySpacing.md),
          Row(
            children: [
              Expanded(
                child: ClayButton(
                  key: const Key('period-start'),
                  label: 'من ${DateKey.formatMinutes(_start)}',
                  kind: ClayButtonKind.secondary,
                  onPressed: () => _pickTime(start: true),
                ),
              ),
              const SizedBox(width: ClaySpacing.sm),
              Expanded(
                child: ClayButton(
                  key: const Key('period-end'),
                  label: 'إلى ${DateKey.formatMinutes(_end)}',
                  kind: ClayButtonKind.secondary,
                  onPressed: () => _pickTime(start: false),
                ),
              ),
            ],
          ),
          if (timeError != null)
            Padding(
              padding: const EdgeInsets.only(top: ClaySpacing.sm),
              child: Semantics(
                liveRegion: true,
                child: Text(
                  timeError,
                  style: text.bodySmall!.copyWith(color: p.status.danger),
                ),
              ),
            ),
          const SizedBox(height: ClaySpacing.md),
          ClayDropdown<String>(
            label: 'المادة',
            value: _subjectId,
            error: _errors['subject'],
            options: [
              for (final subject in subjects)
                ClayOption(value: subject.id, label: subject.name),
            ],
            onChanged: (value) => setState(() => _subjectId = value),
          ),
          const SizedBox(height: ClaySpacing.md),
          ClayDropdown<String>(
            label: 'الأستاذ',
            value: _teacherId,
            error: _errors['teacher'],
            options: [
              for (final teacher in teachers)
                ClayOption(value: teacher.id, label: teacher.name),
            ],
            onChanged: (value) => setState(() => _teacherId = value),
          ),
          const SizedBox(height: ClaySpacing.md),
          ClayDropdown<String?>(
            label: 'القاعة',
            value: _roomId,
            options: [
              ClayOption(
                value: null,
                label: widget.item.roomName == null
                    ? 'بلا قاعة'
                    : 'قاعة القسم (${widget.item.roomName})',
              ),
              for (final room in rooms)
                ClayOption(value: room.id, label: room.name),
            ],
            onChanged: (value) => setState(() => _roomId = value),
          ),
        ],
      ),
      actions: [
        ClayButton(label: 'حفظ', loading: _saving, onPressed: _submit),
        ClayButton(
          label: 'إلغاء',
          kind: ClayButtonKind.secondary,
          onPressed: () => Navigator.of(context).pop(),
        ),
      ],
    );
  }
}

/// تلاميذ القسم مع غياباتهم وحال رسومهم.
class _StudentsTab extends ConsumerWidget {
  const _StudentsTab({required this.item});

  final ClassItem item;

  Future<void> _add(BuildContext context, WidgetRef ref) async {
    final student = await showClayBottomSheet<StudentListItem>(
      context,
      title: 'إضافة تلميذ إلى ${item.fullName}',
      builder: (_) => const SizedBox(height: 480, child: _StudentPicker()),
    );
    if (student == null || !context.mounted) return;
    final done = await _run(
      context,
      () => ref.read(classServiceProvider).addStudent(item.id, student.id),
    );
    if (done && context.mounted) {
      _say(context, 'أُضيف ${student.fullName} إلى القسم');
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final canAdd = ref.can(PermissionModule.classes, PermissionAction.add);
    final absences = ref.watch(_absencesProvider(item.id)).value ?? const {};
    final fees = ref.watch(_feeStatusProvider(item.id)).value ?? const {};
    return ClayListPage<ClassStudentItem>(
      title: 'التلاميذ',
      embedded: true,
      data: ref.watch(_studentsProvider(item.id)),
      emptyTitle: 'لا تلاميذ في القسم بعد',
      emptyMessage: 'أضف تلاميذ القسم ليظهروا في الحضور والرسوم',
      searchHint: 'ابحث عن تلميذ',
      matches: (student, query) =>
          student.name.contains(query) || student.parentPhone.contains(query),
      onRetry: () => ref.invalidate(_studentsProvider(item.id)),
      addLabel: 'إضافة تلميذ',
      onAdd: canAdd ? () => _add(context, ref) : null,
      itemBuilder: (context, student) {
        final status = fees[student.studentId];
        final absent = absences[student.studentId] ?? 0;
        return ClayListTile(
          leading: ClayAvatar(name: student.name),
          title: student.name,
          subtitle: absent == 0 ? 'لا غيابات' : 'الغيابات: $absent',
          onTap: () => showClayBottomSheet<void>(
            context,
            title: student.name,
            builder: (_) => _StudentAccount(item: item, student: student),
          ),
          trailing: [
            ClayBadge(
              label: (status?.state ?? ClassFeeState.none).label,
              tone: _feeTone(status?.state ?? ClassFeeState.none),
            ),
          ],
        );
      },
    );
  }
}

/// بحث عن تلميذ لاختياره.
class _StudentPicker extends ConsumerStatefulWidget {
  const _StudentPicker();

  @override
  ConsumerState<_StudentPicker> createState() => _StudentPickerState();
}

class _StudentPickerState extends ConsumerState<_StudentPicker> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final page = ref.watch(studentPageProvider((query: _query, limit: 30)));
    return Column(
      children: [
        ClayTextField(
          hint: 'ابحث عن التلميذ بالاسم أو هاتف الوليّ',
          prefixIcon: ClayIcons.search,
          autofocus: true,
          onChanged: (value) => setState(() => _query = value.trim()),
        ),
        const SizedBox(height: ClaySpacing.sm),
        Expanded(
          child: page.when(
            loading: () => const ClayLoadingView(),
            error: (_, _) => ClayErrorView(
              message: 'تعذّرت قراءة التلاميذ',
              onRetry: () => ref.invalidate(studentPageProvider),
            ),
            data: (data) => data.items.isEmpty
                ? ClayEmptyView(
                    title: _query.isEmpty
                        ? 'لا يوجد تلاميذ بعد'
                        : 'لا نتائج مطابقة للبحث',
                    icon: ClayIcons.students,
                  )
                : ListView.builder(
                    itemCount: data.items.length,
                    itemExtent: 72,
                    itemBuilder: (context, i) {
                      final student = data.items[i];
                      return ClayListTile(
                        leading: ClayAvatar(name: student.fullName),
                        title: student.fullName,
                        subtitle: [
                          student.levelName,
                          student.student.parentPhone,
                        ].whereType<String>().join(' · '),
                        onTap: () => Navigator.of(context).pop(student),
                      );
                    },
                  ),
          ),
        ),
      ],
    );
  }
}

/// حساب التلميذ في القسم: فترات الرسوم ودفعاتها، وإخراجه من القسم.
class _StudentAccount extends ConsumerWidget {
  const _StudentAccount({required this.item, required this.student});

  final ClassItem item;
  final ClassStudentItem student;

  _AccountKey get _key => (classId: item.id, studentId: student.studentId);

  Future<void> _addFee(BuildContext context) => showDialog<void>(
    context: context,
    builder: (_) => _FeeDialog(item: item, studentId: student.studentId),
  );

  Future<void> _pay(
    BuildContext context,
    WidgetRef ref,
    ClassFeeItem fee,
  ) async {
    final controller = TextEditingController(text: '${fee.remaining}');
    final amount = await showDialog<int>(
      context: context,
      builder: (dialogContext) => ClayDialog(
        title: 'دفع الرسوم',
        content: ClayTextField(
          key: const Key('class-fee-amount'),
          controller: controller,
          label: 'المبلغ (${Money.currency})',
          helper: 'الباقي ${Money.format(fee.remaining)}',
          autofocus: true,
          keyboardType: TextInputType.number,
          textDirection: TextDirection.ltr,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
        ),
        actions: [
          ClayButton(
            label: 'تسجيل الدفع',
            onPressed: () =>
                Navigator.of(dialogContext)
                    .pop(Num.tryParse(controller.text) ?? 0),
          ),
          ClayButton(
            label: 'إلغاء',
            kind: ClayButtonKind.secondary,
            onPressed: () => Navigator.of(dialogContext).pop(),
          ),
        ],
      ),
    );
    controller.dispose();
    if (amount == null || !context.mounted) return;
    String? receipt;
    final done = await _run(context, () async {
      receipt = await ref.read(classFeeServiceProvider).pay(fee.fee.id, amount);
      return receipt;
    });
    if (done && context.mounted) _say(context, 'سُجّل الدفع بالوصل $receipt');
  }

  Future<void> _removeFromClass(BuildContext context, WidgetRef ref) async {
    final ok = await showClayConfirm(
      context,
      title: 'إخراج التلميذ من القسم',
      message:
          'سيخرج ${student.name} من ${item.fullName}، ويبقى حضوره ورسومه في السجل.',
      confirmLabel: 'إخراج',
      danger: true,
    );
    if (!ok || !context.mounted) return;
    await ref
        .read(classServiceProvider)
        .removeStudent(item.id, student.studentId);
    if (context.mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = Theme.of(context).textTheme;
    final p = context.palette;
    final canAdd = ref.can(PermissionModule.classes, PermissionAction.add);
    final canEdit = ref.can(PermissionModule.classes, PermissionAction.edit);
    final grace = ref.watch(classFeeGraceDaysProvider);
    final today = ref.read(classFeeServiceProvider).today;
    final fees = ref.watch(_accountProvider(_key)).value ?? const [];
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('الرسوم', style: text.titleSmall),
        const SizedBox(height: ClaySpacing.sm),
        if (fees.isEmpty)
          Text(
            'لا رسوم مسجلة بعد',
            style: text.bodySmall!.copyWith(color: p.textMuted),
          ),
        for (final fee in fees)
          ClayListTile(
            title: '${fee.fee.fromDate} ← ${fee.fee.toDate}',
            subtitle:
                '${Money.format(fee.due)} · دُفع ${Money.format(fee.paid)}',
            trailing: [
              ClayBadge(
                label: fee.state(today, grace).label,
                tone: _feeTone(fee.state(today, grace)),
              ),
              if (canAdd && fee.remaining > 0)
                IconButton(
                  tooltip: 'دفع',
                  icon: const Icon(ClayIcons.payments),
                  onPressed: () => _pay(context, ref, fee),
                ),
            ],
          ),
        const SizedBox(height: ClaySpacing.md),
        if (canAdd)
          ClayButton(
            label: 'تسجيل رسوم',
            icon: ClayIcons.add,
            kind: ClayButtonKind.secondary,
            onPressed: () => _addFee(context),
          ),
        if (canEdit) ...[
          const SizedBox(height: ClaySpacing.sm),
          ClayButton(
            label: 'إخراج من القسم',
            kind: ClayButtonKind.secondary,
            onPressed: () => _removeFromClass(context, ref),
          ),
        ],
      ],
    );
  }
}

/// تسجيل فترة رسوم: شهر يبدأ اليوم افتراضياً، بمبلغ رسوم القسم.
class _FeeDialog extends ConsumerStatefulWidget {
  const _FeeDialog({required this.item, required this.studentId});

  final ClassItem item;
  final String studentId;

  @override
  ConsumerState<_FeeDialog> createState() => _FeeDialogState();
}

class _FeeDialogState extends ConsumerState<_FeeDialog> {
  late final _amount = TextEditingController(
    text: widget.item.row.monthlyFee > 0 ? '${widget.item.row.monthlyFee}' : '',
  );
  late String _from = DateKey.of(DateTime.now());
  late String _to = _monthEnd(_from);
  Map<String, String> _errors = const {};
  bool _saving = false;

  /// اليوم الذي يسبق اليوم نفسه من الشهر التالي.
  static String _monthEnd(String from) {
    final start = DateKey.parse(from);
    final next = DateTime(start.year, start.month + 1, start.day);
    return DateKey.of(next.subtract(const Duration(days: 1)));
  }

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  Future<void> _pick({required bool from}) async {
    final picked = await showClayDatePicker(
      context,
      title: from ? 'بداية الفترة' : 'نهاية الفترة',
      initial: DateKey.parse(from ? _from : _to),
    );
    if (picked == null) return;
    setState(() {
      if (from) {
        _from = DateKey.of(picked);
        _to = _monthEnd(_from);
      } else {
        _to = DateKey.of(picked);
      }
    });
  }

  Future<void> _submit() async {
    if (_saving) return;
    final amount = Num.tryParse(_amount.text);
    if (amount == null) {
      setState(() => _errors = {'amount': 'أدخل المبلغ'});
      return;
    }
    setState(() {
      _saving = true;
      _errors = const {};
    });
    try {
      await ref
          .read(classFeeServiceProvider)
          .addFeePeriod(
            classId: widget.item.id,
            studentId: widget.studentId,
            fromDate: _from,
            toDate: _to,
            amount: amount,
          );
      if (mounted) Navigator.of(context).pop();
    } on ValidationException catch (e) {
      if (mounted) setState(() => _errors = e.errors);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final p = context.palette;
    final dateError = _errors['fromDate'] ?? _errors['toDate'];
    return ClayDialog(
      title: 'تسجيل رسوم',
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: ClayButton(
                  label: 'من $_from',
                  kind: ClayButtonKind.secondary,
                  onPressed: () => _pick(from: true),
                ),
              ),
              const SizedBox(width: ClaySpacing.sm),
              Expanded(
                child: ClayButton(
                  label: 'إلى $_to',
                  kind: ClayButtonKind.secondary,
                  onPressed: () => _pick(from: false),
                ),
              ),
            ],
          ),
          if (dateError != null)
            Padding(
              padding: const EdgeInsets.only(top: ClaySpacing.sm),
              child: Text(
                dateError,
                style: text.bodySmall!.copyWith(color: p.status.danger),
              ),
            ),
          const SizedBox(height: ClaySpacing.md),
          ClayTextField(
            controller: _amount,
            label: 'المبلغ (${Money.currency})',
            keyboardType: TextInputType.number,
            textDirection: TextDirection.ltr,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            error: _errors['amount'],
            onSubmitted: (_) => _submit(),
          ),
        ],
      ),
      actions: [
        ClayButton(label: 'حفظ', loading: _saving, onPressed: _submit),
        ClayButton(
          label: 'إلغاء',
          kind: ClayButtonKind.secondary,
          onPressed: () => Navigator.of(context).pop(),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// حضور حصة قسم
// ---------------------------------------------------------------------------

class ClassAttendanceScreen extends ConsumerStatefulWidget {
  const ClassAttendanceScreen({
    required this.classId,
    required this.periodId,
    super.key,
  });

  final String classId;
  final String periodId;

  @override
  ConsumerState<ClassAttendanceScreen> createState() =>
      _ClassAttendanceScreenState();
}

class _ClassAttendanceScreenState extends ConsumerState<ClassAttendanceScreen> {
  String? _date;
  String? _sessionId;
  String? _error;

  /// آخر يوم (اليوم أو قبله) يوافق يوم الحصة.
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
    final periods = ref.watch(_periodsProvider(widget.classId)).value;
    final period = periods?.where((p) => p.id == widget.periodId).firstOrNull;
    final item = ref.watch(_classProvider(widget.classId)).value;
    if (period != null && _date == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _date == null) _open(_lastDateOf(period.weekday));
      });
    }
    final text = Theme.of(context).textTheme;
    return Scaffold(
      appBar: ClayAppBar(
        title: period == null
            ? 'الحضور'
            : 'حضور ${period.subjectName}${item == null ? '' : ' · ${item.fullName}'}',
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
                        tooltip: 'الأسبوع السابق',
                        icon: const Icon(Icons.chevron_right_rounded),
                        onPressed: _date == null ? null : () => _shift(-7),
                      ),
                      Expanded(
                        child: Text(
                          _date == null
                              ? ''
                              : '${GroupService.weekdayName(period.weekday)} '
                                    '$_date · ${period.timeText}',
                          textAlign: TextAlign.center,
                          style: text.titleSmall,
                        ),
                      ),
                      IconButton(
                        tooltip: 'الأسبوع التالي',
                        icon: const Icon(Icons.chevron_left_rounded),
                        onPressed: _date == null ? null : () => _shift(7),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: _error != null
                      ? ClayErrorView(message: _error!)
                      : _sessionId == null
                      ? const ClayLoadingView()
                      : _Roster(sessionId: _sessionId!),
                ),
              ],
            ),
    );
  }
}

class _Roster extends ConsumerWidget {
  const _Roster({required this.sessionId});

  final String sessionId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final service = ref.read(classAttendanceServiceProvider);
    final roster = ref.watch(_rosterProvider(sessionId));
    return roster.when(
      loading: () => const ClayLoadingView(),
      error: (_, _) => ClayErrorView(
        message: 'تعذّرت قراءة قائمة الحضور',
        onRetry: () => ref.invalidate(_rosterProvider(sessionId)),
      ),
      data: (items) {
        if (items.isEmpty) {
          return const ClayEmptyView(
            title: 'لا تلاميذ في القسم في هذا اليوم',
            icon: ClayIcons.students,
          );
        }
        final rest = items.where((item) => item.status == null).length;
        return Column(
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.symmetric(
                  horizontal: ClaySpacing.screenPadding,
                ),
                children: [
                  for (final item in items)
                    Padding(
                      padding: const EdgeInsets.only(bottom: ClaySpacing.sm),
                      child: ClayCard(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(item.name),
                            const SizedBox(height: ClaySpacing.sm),
                            Wrap(
                              spacing: ClaySpacing.sm,
                              children: [
                                for (final status in AttendanceStatus.values)
                                  ClayChip(
                                    label: status.label,
                                    selected: item.status == status,
                                    onTap: () => item.status == status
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
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
            if (rest > 0)
              Padding(
                padding: const EdgeInsets.all(ClaySpacing.screenPadding),
                child: ClayButton(
                  label: 'الباقون ($rest) حاضرون',
                  expand: true,
                  onPressed: () =>
                      service.markRest(sessionId, AttendanceStatus.present),
                ),
              ),
          ],
        );
      },
    );
  }
}

// ---------------------------------------------------------------------------
// المتأخرون في الرسوم
// ---------------------------------------------------------------------------

class LateClassFeesScreen extends ConsumerWidget {
  const LateClassFeesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final grace = ref.watch(classFeeGraceDaysProvider);
    return ClayListPage<LateClassFee>(
      title: 'المتأخرون في رسوم الأقسام',
      data: ref.watch(lateClassFeesProvider),
      emptyTitle: 'لا متأخرين',
      emptyMessage: 'يظهر هنا من مضت $grace أيام على بداية رسومه ولم يدفعها',
      searchHint: 'ابحث عن تلميذ أو قسم',
      matches: (item, query) =>
          item.studentName.contains(query) || item.className.contains(query),
      onRetry: () => ref.invalidate(lateClassFeesProvider),
      itemBuilder: (context, item) => ClayListTile(
        leading: ClayAvatar(name: item.studentName),
        title: item.studentName,
        subtitle: '${item.className} · منذ ${item.since}',
        onTap: () => context.push('/classes/${item.classId}'),
        trailing: [
          ClayBadge(label: Money.format(item.owed), tone: ClayTone.danger),
        ],
      ),
    );
  }
}
