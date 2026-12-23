import 'package:school_core/school_core.dart';

/// يجمع بيانات ورقة الفوج من الشبكة والمستحقات والخلاص، بالخدمات مباشرة لا بالمزوّدات، فيستعمله
/// زر الطباعة في صفحة الفوج ورفع أوراق الحضور إلى Drive في الخلفية (NEXT_PLAN §3).
class GroupSheetCollector {
  GroupSheetCollector({
    required this.settings,
    required this.payouts,
    required this.dues,
  });

  final SettingsService settings;
  final PayoutService payouts;
  final DuesService dues;

  /// [item] للعنوان (المادة والأستاذ والمواعيد)؛ و[printedAt] تاريخ الطباعة (الآن إن لم يُعطَ).
  Future<GroupSheetData> collect(
    GroupGrid grid, {
    GroupItem? item,
    DateTime? printedAt,
  }) async {
    final group = grid.group;
    final cycle = grid.cycleNumber;
    final school = await settings.load();
    final payout = await payouts.compute(group.id, cycle);
    final money = await payouts.groupMoney(group.id, cycle);
    final cycleDues = {
      for (final due in await dues.cycleDues(
        groupId: group.id,
        cycleNumber: cycle,
      ))
        due.studentId: due,
    };
    final earned = {for (final l in payout.lines) l.studentId: l.earned};
    final sessions = [
      for (final s in grid.sessions)
        if (SessionStatus.fromCode(s.status).countsInCycle) s,
    ];
    // الحضور في فوج آخر يُكتب معه رقمه (R25).
    String visit(GridStudent student, String sessionId) =>
        student.otherGroups.containsKey(sessionId)
        ? tr(' ف{0}', [student.otherGroups[sessionId] ?? '؟'])
        : '';
    String mark(AttendanceStatus? status) => switch (status) {
      AttendanceStatus.present => tr('ح'),
      AttendanceStatus.absent => tr('غ'),
      AttendanceStatus.excused => tr('ر'),
      null => '',
    };
    final rows = <GroupSheetRow>[
      for (final student in grid.students)
        GroupSheetRow(
          name: student.name,
          marks: [
            for (var i = 0; i < sessions.length; i++)
              // غاب عن حصة لم يدفعها: خانة فارغة كما في الشبكة.
              student.cells[sessions[i].id] == AttendanceStatus.absent &&
                      student.paidFor(sessions[i].id, i) == false
                  ? ''
                  : '${mark(student.cells[sessions[i].id])}'
                        '${visit(student, sessions[i].id)}',
          ],
          times: [
            for (final s in sessions)
              switch (student.enteredAt[s.id]) {
                final at? => DateKey.formatMinutes(
                  DateKey.minutesOf(DateTime.fromMillisecondsSinceEpoch(at)),
                ),
                null => '',
              },
          ],
          paidSessions: {
            for (var i = 0; i < sessions.length; i++)
              if (student.paidFor(sessions[i].id, i) ?? false) i,
          },
          present: student.countIn(sessions, AttendanceStatus.present),
          paid: cycleDues[student.studentId]?.paid ?? 0,
          teacherAmount: earned[student.studentId] ?? 0,
          note: student.leftGroup
              ? tr('غادر')
              : (cycleDues[student.studentId]?.exempt ?? false)
              ? tr('مجاني')
              : '',
        ),
    ];
    final now = printedAt ?? DateTime.now();
    return GroupSheetData(
      schoolName: school.schoolName.isEmpty ? 'المدرسة' : school.schoolName,
      title: item == null
          ? 'الفوج ${group.number}'
          : '${item.subjectName} · الفوج ${group.number}',
      subtitle: [
        if (item != null) '${item.teacherName} · ${item.scheduleText}',
        // فوج «بالساعة»: حق الأستاذ بساعات الحصص المنعقدة لا عن كل تلميذ.
        if (payout.payModel == GroupPayModel.perHour)
          tr('أجر الأستاذ بالساعة: {0} × {1}', [
            PayoutLine.durationLabel(payout.minutes),
            Money.format(payout.hourlyRate),
          ]),
      ].join(' · '),
      cycleNumber: cycle,
      sessionLabels: [
        for (var i = 0; i < sessions.length; i++)
          '${i + 1}\n${sessions[i].date.substring(8)}/${sessions[i].date.substring(5, 7)}'
              '\n${DateKey.formatMinutes(sessions[i].startMinutes)}',
      ],
      rows: rows,
      paidTotal: money.paid,
      teacherTotal: money.teacher,
      teacherPending: money.teacherPending,
      hourly: payout.payModel == GroupPayModel.perHour,
      dateText:
          '${DateKey.of(now)} '
          '${now.hour.toString().padLeft(2, '0')}:'
          '${now.minute.toString().padLeft(2, '0')}',
    );
  }
}
