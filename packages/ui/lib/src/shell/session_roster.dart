import 'dart:async';
import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:school_core/school_core.dart';

import '../clay/clay_button.dart';
import '../clay/clay_container.dart';
import '../clay/clay_display.dart';
import '../clay/clay_icons.dart';
import '../clay/clay_navigation.dart';
import '../clay/clay_overlays.dart';
import '../clay/clay_selection.dart';
import '../theme/clay_theme.dart';
import '../theme/clay_tokens.dart';
import 'attendance_batch.dart';
import 'attendance_excel.dart';
import 'attendance_scan.dart';
import 'providers.dart';
import 'qr_scanning.dart';

/// ورقة حضور حصة: حالة كل تلميذ بنقرة، وتسجيل عدة تلاميذ أو الكل دفعة واحدة، ومسح البطاقات بالكاميرا.
class SessionRosterScreen extends ConsumerStatefulWidget {
  const SessionRosterScreen({
    required this.sessionId,
    required this.canWrite,
    required this.canExcuse,
    this.belowHeader,
    this.studentAction,
    super.key,
  });

  final String sessionId;

  /// زر إضافي في صف كل تلميذ (تطبيق الأستاذ: «ملاحظة لولي الأمر»).
  final Widget Function(RosterStudent student)? studentAction;

  /// ما يُعرض تحت بطاقة الحصة (تطبيق الإدارة: زر ضيوف الحصة).
  final Widget Function(SessionRoster roster)? belowHeader;

  /// هل يسجّل المستخدم الحضور (وإلا عرض فقط)؟
  final bool canWrite;

  /// هل يمنح «غائب برخصة»؟ للإدارة فقط (قرار 44).
  final bool canExcuse;

  @override
  ConsumerState<SessionRosterScreen> createState() =>
      _SessionRosterScreenState();
}

class _SessionRosterScreenState extends ConsumerState<SessionRosterScreen> {
  bool _busy = false;

  /// «تسجيل عدة تلاميذ» مفتوحة مكان الورقة.
  bool _batch = false;

  /// هل يُكتب لمن يُسجَّل الآن وقت دخول؟ القاعدة والهامش كما في الخدمة.
  bool _isDuring(SessionRow session, DateTime now) =>
      AttendanceService.isDuring(
        session,
        now,
        ref.read(schoolSettingsProvider).value?.scanMarginMinutes ??
            SchoolSettings.defaultScanMargin,
      );

  SessionRoster? _batchRoster;
  List<BatchStudent> _batchStudents = const [];

  /// تلاميذ الورقة لشاشة التحديد؛ القائمة نفسها ما دامت الورقة نفسها.
  List<BatchStudent> _studentsOf(SessionRoster roster) {
    if (!identical(roster, _batchRoster)) {
      _batchRoster = roster;
      _batchStudents = [
        for (final s in roster.students)
          BatchStudent(
            id: s.studentId,
            name: s.name,
            status: s.status,
            enteredAt: s.enteredAt,
            guest: s.guest,
            locked: !widget.canExcuse && s.status == AttendanceStatus.excused,
          ),
      ];
    }
    return _batchStudents;
  }

  Widget _batchView(SessionRoster roster) {
    final session = roster.session;
    return AttendanceBatchView(
      students: _studentsOf(roster),
      statuses: [
        for (final status in AttendanceStatus.values)
          if (widget.canExcuse || status != AttendanceStatus.excused) status,
      ],
      entryTime: BatchEntryTime(
        date: session.date,
        startMinutes: session.startMinutes,
        isDuring: (now) => _isDuring(session, now),
      ),
      onRecord: (students, status, enteredAt) => ref
          .read(attendanceServiceProvider)
          .markMany(
            sessionId: session.id,
            studentIds: students,
            status: status,
            canExcuse: widget.canExcuse,
            enteredAt: enteredAt,
          ),
      onClose: () => setState(() => _batch = false),
    );
  }

  void _scan(SessionRow session, QrCodeSource Function() camera) {
    final service = ref.read(attendanceServiceProvider);
    unawaited(
      Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => AttendanceScanScreen(
            source: camera(),
            onScan: (code) => service.scanCard(
              sessionId: session.id,
              code: code,
              canExcuse: widget.canExcuse,
            ),
            isDuring: (now) => _isDuring(session, now),
            counts: (ref) {
              final roster = ref.watch(sessionRosterProvider(session.id)).value;
              return roster == null
                  ? null
                  : (
                      present: roster.count(AttendanceStatus.present),
                      total: roster.students.length,
                    );
            },
          ),
        ),
      ),
    );
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    setState(() => _busy = true);
    try {
      await action();
    } on ValidationException catch (e) {
      messenger?.showSnackBar(SnackBar(content: Text(e.toString())));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _export(SessionRoster roster) async {
    if (_busy) return;
    final controller = TextEditingController(
      text: AttendanceExcelExporter.defaultFileName(
        AttendanceExcelData.fromRoster(roster),
      ),
    );
    try {
      final requestedName = await showClayDialog<String>(
        context,
        title: tr('تصدير ورقة الحضور'),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLength: 100,
          textDirection: TextDirection.rtl,
          decoration: InputDecoration(labelText: tr('اسم الملف')),
          onSubmitted: (value) => Navigator.of(context).pop(value),
        ),
        actions: [
          ClayButton(
            label: tr('إلغاء'),
            kind: ClayButtonKind.secondary,
            onPressed: () => Navigator.of(context).pop(),
          ),
          ClayButton(
            label: tr('متابعة'),
            icon: Icons.file_download_outlined,
            onPressed: () => Navigator.of(context).pop(controller.text),
          ),
        ],
      );
      if (requestedName == null || !mounted) return;

      final fileName = AttendanceExcelExporter.normalizeFileName(requestedName);
      setState(() => _busy = true);
      final bytes = await AttendanceExcelExporter.generate(
        AttendanceExcelData.fromRoster(roster),
      );
      if (!mounted) return;
      final savedPath = await FilePicker.saveFile(
        dialogTitle: tr('حفظ كشف الحضور'),
        fileName: fileName,
        type: FileType.custom,
        allowedExtensions: const ['xlsx'],
        bytes: bytes,
      );
      if (savedPath == null || !mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tr('حُفظ ملف Excel: {0}', [fileName]))),
      );
    } on FormatException catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.message.toString())));
      }
    } on Exception {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(tr('تعذّر إنشاء ملف Excel أو حفظه'))),
        );
      }
    } finally {
      controller.dispose();
      if (mounted && _busy) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final p = context.palette;
    final roster = ref.watch(sessionRosterProvider(widget.sessionId));
    final currentRoster = roster.value;
    final canWrite = widget.canWrite;
    final service = ref.watch(attendanceServiceProvider);
    // الهامش يُقرأ من الإعدادات عند التسجيل، فتُحمَّل مع الورقة.
    ref.watch(schoolSettingsProvider);
    if (_batch &&
        canWrite &&
        currentRoster != null &&
        !currentRoster.cancelled) {
      return _batchView(currentRoster);
    }

    return Scaffold(
      appBar: ClayAppBar(
        title: tr('ورقة الحضور'),
        showBack: true,
        actions: [
          IconButton(
            tooltip: tr('تصدير Excel'),
            onPressed: _busy || currentRoster == null
                ? null
                : () => _export(currentRoster),
            icon: _busy
                ? const SizedBox.square(
                    dimension: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const ClayIcon(Icons.file_download_outlined),
          ),
        ],
      ),
      body: roster.when(
        loading: () => const ClayLoadingView(),
        error: (_, _) => ClayErrorView(
          message: tr('تعذّرت قراءة ورقة الحضور'),
          onRetry: () => ref.invalidate(sessionRosterProvider),
        ),
        data: (r) {
          if (r == null) {
            return ClayEmptyView(title: tr('هذه الحصة غير موجودة'));
          }
          final s = r.session;
          final editable = canWrite && !r.cancelled;
          // البطاقة والأزرار تُمرَّر مع القائمة، فلا تضيق على التلاميذ في هاتف صغير.
          return CustomScrollView(
            slivers: [
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.all(ClaySpacing.screenPadding),
                  child: ClayCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                tr('الفوج {0} · {1}', [
                                  r.groupNumber,
                                  r.subjectName,
                                ]),
                                style: text.titleMedium,
                              ),
                            ),
                            if (r.cancelled)
                              ClayBadge(
                                label: tr('ملغاة'),
                                tone: ClayTone.danger,
                              )
                            else if (r.closed)
                              ClayBadge(
                                label: tr('مغلقة'),
                                tone: ClayTone.neutral,
                              ),
                          ],
                        ),
                        const SizedBox(height: ClaySpacing.xs),
                        Directionality(
                          textDirection: TextDirection.ltr,
                          child: Text(
                            '${s.date}  '
                            '${DateKey.formatMinutes(s.startMinutes)}'
                            '–${DateKey.formatMinutes(s.endMinutes)}',
                            style: text.bodySmall!.copyWith(color: p.textMuted),
                          ),
                        ),
                        Text(r.teacherName, style: text.bodyMedium),
                        const SizedBox(height: ClaySpacing.sm),
                        Text(
                          tr(
                            'حاضر {0} · غائب {1} · برخصة {2} · بلا تسجيل {3}',
                            [
                              r.count(AttendanceStatus.present),
                              r.count(AttendanceStatus.absent),
                              r.count(AttendanceStatus.excused),
                              r.unmarked,
                            ],
                          ),
                          style: text.bodySmall,
                        ),
                        if (editable && r.students.isNotEmpty)
                          ..._batchButtons(r, service),
                      ],
                    ),
                  ),
                ),
              ),
              if (widget.belowHeader case final below?)
                SliverToBoxAdapter(child: below(r)),
              if (r.students.isEmpty)
                SliverToBoxAdapter(
                  child: SizedBox(
                    height: 280,
                    child: ClayEmptyView(
                      title: tr('لا تلاميذ في هذه الحصة'),
                      message: tr('يُنسب التلاميذ إلى الفوج من ملفهم'),
                      icon: ClayIcons.students,
                    ),
                  ),
                )
              else
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(
                    ClaySpacing.screenPadding,
                    0,
                    ClaySpacing.screenPadding,
                    ClaySpacing.lg,
                  ),
                  sliver: SliverFixedExtentList.builder(
                    itemCount: r.students.length,
                    // تكبر مع خط الجهاز.
                    itemExtent: math.max(
                      112,
                      MediaQuery.textScalerOf(context).scale(112),
                    ),
                    itemBuilder: (context, i) => _StudentRow(
                      student: r.students[i],
                      editable: editable,
                      canExcuse: widget.canExcuse,
                      closed: r.closed && !widget.canExcuse,
                      busy: _busy,
                      action: widget.studentAction?.call(r.students[i]),
                      onMark: (status) => _run(
                        () => service.mark(
                          sessionId: s.id,
                          studentId: r.students[i].studentId,
                          status: status,
                          canExcuse: widget.canExcuse,
                        ),
                      ),
                      onClear: () async {
                        final sure = await showClayConfirm(
                          context,
                          title: tr('حذف الحضور'),
                          message: tr('يُمحى تسجيل {0} في هذه الحصة نهائياً.', [
                            r.students[i].name,
                          ]),
                          confirmLabel: tr('حذف نهائي'),
                          danger: true,
                        );
                        if (!sure || !mounted) return;
                        await _run(
                          () => service.clear(
                            sessionId: s.id,
                            studentId: r.students[i].studentId,
                            allowClosed: widget.canExcuse,
                          ),
                        );
                      },
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }

  /// أزرار الدفعة: تحديد عدة تلاميذ، ومسح بطاقاتهم (حصة اليوم حيث توجد كاميرا)، والكل حاضراً. لا تظهر
  /// للأستاذ قبل يوم الحصة: لا يقبل الخادم منه تسجيلاً قبله.
  List<Widget> _batchButtons(SessionRoster r, AttendanceService service) {
    final session = r.session;
    final today = DateKey.of(DateTime.now());
    if (!widget.canExcuse && session.date.compareTo(today) > 0) return const [];
    final camera = ref.watch(qrCameraFactoryProvider);
    final buttons = [
      ClayButton(
        key: const Key('batch-open'),
        label: tr('تسجيل عدة تلاميذ'),
        icon: Icons.checklist_outlined,
        expand: true,
        onPressed: _busy ? null : () => setState(() => _batch = true),
      ),
      if (camera != null && session.date == today)
        ClayButton(
          key: const Key('scan-open'),
          label: tr('مسح البطاقات'),
          icon: ClayIcons.scan,
          kind: ClayButtonKind.secondary,
          expand: true,
          onPressed: _busy ? null : () => _scan(session, camera),
        ),
      if ((!r.closed || widget.canExcuse) && r.unmarked > 0)
        ClayButton(
          label: tr('تسجيل الكل حاضراً'),
          icon: ClayIcons.check,
          kind: ClayButtonKind.secondary,
          expand: true,
          loading: _busy,
          onPressed: () => _run(
            () async =>
                service.markAllPresent(session.id, canExcuse: widget.canExcuse),
          ),
        ),
    ];
    return [
      const SizedBox(height: ClaySpacing.sm),
      LayoutBuilder(
        builder: (context, box) => Wrap(
          spacing: ClaySpacing.sm,
          runSpacing: ClaySpacing.sm,
          children: [
            for (final button in buttons)
              SizedBox(
                width: box.maxWidth < 480 ? box.maxWidth : 230,
                child: button,
              ),
          ],
        ),
      ),
    ];
  }
}

class _StudentRow extends StatelessWidget {
  const _StudentRow({
    required this.student,
    required this.editable,
    required this.canExcuse,
    required this.closed,
    required this.busy,
    required this.onMark,
    required this.onClear,
    this.action,
  });

  final RosterStudent student;
  final Widget? action;
  final bool editable;
  final bool canExcuse;
  final bool closed;
  final bool busy;
  final ValueChanged<AttendanceStatus> onMark;
  final VoidCallback onClear;

  static const _tones = {
    AttendanceStatus.present: ClayTone.success,
    AttendanceStatus.absent: ClayTone.danger,
    AttendanceStatus.excused: ClayTone.excused,
  };

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final current = student.status;
    final entered = student.enteredAt;
    final time = entered == null
        ? null
        : DateKey.formatMinutes(
            DateKey.minutesOf(DateTime.fromMillisecondsSinceEpoch(entered)),
          );
    final scanned = current != null && student.method == AttendanceMethod.qr;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: ClaySpacing.xs),
      child: ClayCard(
        flat: true,
        padding: const EdgeInsets.symmetric(
          horizontal: ClaySpacing.md,
          vertical: ClaySpacing.xs,
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    student.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: text.titleSmall,
                  ),
                ),
                if (current != null &&
                    (!editable ||
                        (!canExcuse && current == AttendanceStatus.excused)))
                  ClayBadge(label: current.label, tone: _tones[current]!),
                if (student.guest)
                  ClayBadge(label: tr('ضيف'), tone: ClayTone.info),
                if (time != null)
                  Semantics(
                    label: tr('دخل {0}', [time]),
                    excludeSemantics: true,
                    child: ClayBadge(
                      label: time,
                      icon: scanned ? ClayIcons.scan : Icons.schedule_outlined,
                      tone: ClayTone.info,
                    ),
                  )
                else if (scanned && editable)
                  ClayBadge(label: tr('مسح الرمز'), tone: ClayTone.info),
                ?action,
              ],
            ),
            // من منحته الإدارة رخصة لا يغيّرها من لا يملكها.
            if (editable && (canExcuse || current != AttendanceStatus.excused))
              Wrap(
                spacing: ClaySpacing.sm,
                children: [
                  for (final status in AttendanceStatus.values)
                    if (canExcuse || status != AttendanceStatus.excused)
                      ClayChip(
                        label: status.label,
                        selected: current == status,
                        onTap: busy
                            ? null
                            : () {
                                if (current != status) {
                                  onMark(status);
                                } else if (!closed) {
                                  onClear();
                                }
                              },
                      ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}
