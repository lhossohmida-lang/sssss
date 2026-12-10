import 'date_key.dart';
import 'dues_service.dart';
import 'enums.dart';
import 'group_grid.dart';
import 'group_service.dart';
import 'group_sheet_pdf.dart';
import 'payout_service.dart';
import 'settings_service.dart';

/// يجمع بيانات ورقة الفوج من الشبكة والمستحقات والخلاص. بلا واجهة، فيستعمله زر الطباعة ورفع الأوراق
/// اليومي إلى Drive. [item] وصف الفوج (المادة والأستاذ والمواعيد)، و[now] لتاريخ الطباعة (يُحقن في الاختبار).
Future<GroupSheetData> collectGroupSheetData({
  required GroupGrid grid,
  required GroupItem? item,
  required SettingsService settings,
  required PayoutService payouts,
  required DuesService dues,
  DateTime? now,
}) async {
  final group = grid.group;
  final cycle = grid.cycleNumber;
  final loaded = await settings.load();
  final payout = await payouts.compute(group.id, cycle);
  final money = await payouts.groupMoney(group.id, cycle);
  final duesByStudent = {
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
      ? ' ف${student.otherGroups[sessionId] ?? '؟'}'
      : '';
  String mark(AttendanceStatus? status) => switch (status) {
    AttendanceStatus.present => 'ح',
    AttendanceStatus.absent => 'غ',
    AttendanceStatus.excused => 'ر',
    null => '',
  };
  final rows = <GroupSheetRow>[
    for (final student in grid.students)
      GroupSheetRow(
        name: student.name,
        marks: [
          for (final s in sessions)
            '${mark(student.cells[s.id])}${visit(student, s.id)}',
        ],
        paidSessions: {
          for (var i = 0; i < sessions.length; i++)
            if (student.paidFor(sessions[i].id, i) ?? false) i,
        },
        present: student.countIn(sessions, AttendanceStatus.present),
        paid: duesByStudent[student.studentId]?.paid ?? 0,
        teacherAmount: earned[student.studentId] ?? 0,
        note: student.leftGroup
            ? 'غادر'
            : (duesByStudent[student.studentId]?.exempt ?? false)
            ? 'مجاني'
            : '',
      ),
  ];
  final stamp = now ?? DateTime.now();
  return GroupSheetData(
    schoolName: loaded.schoolName.isEmpty ? 'المدرسة' : loaded.schoolName,
    title: item == null
        ? 'الفوج ${group.number}'
        : '${item.subjectName} · الفوج ${group.number}',
    subtitle: item == null ? '' : '${item.teacherName} · ${item.scheduleText}',
    cycleNumber: cycle,
    sessionLabels: [
      for (var i = 0; i < sessions.length; i++)
        '${i + 1}\n${sessions[i].date.substring(8)}/${sessions[i].date.substring(5, 7)}',
    ],
    rows: rows,
    paidTotal: money.paid,
    teacherTotal: money.teacher,
    teacherPending: money.teacherPending,
    dateText:
        '${DateKey.of(stamp)} '
        '${stamp.hour.toString().padLeft(2, '0')}:'
        '${stamp.minute.toString().padLeft(2, '0')}',
  );
}

