import 'package:drift/drift.dart';

import '../data/local/app_database.dart';
import 'cycle_service.dart';
import 'date_key.dart';
import 'dues_service.dart';
import 'enums.dart';
import 'group_kind.dart';
import 'pricing.dart';
import 'stable_id.dart';

/// خلية في شبكة الحضور: حالة التلميذ في حصة، أو `null` إن لم تُسجَّل.
typedef GridCells = Map<String, AttendanceStatus>;

/// من يتحمّل ثمن التلميذ المجاني في فوج (R7/R9): على الإدارة (الأستاذ يأخذ حقه من مال المدرسة)، أو على
/// الأستاذ (لا يأخذ عنه شيئاً ويُخصم من حقه نصيب المدرسة)، أو لا يُحسب على أحد.
enum FreeKind {
  school('مجاني على الإدارة'),
  teacher('مجاني على الأستاذ'),
  none('مجاني لا يُحسب على أحد');

  const FreeKind(this.label);

  final String label;

  /// نوع المجاني من الانتساب: إعفاء كامل، ونصيب الأستاذ يميّزه (`null` على الإدارة، و0 لا أحد،
  /// والسالب على الأستاذ). `null` لمن يدفع.
  static FreeKind? of(String discountType, int? teacherAmount) {
    if (discountType != 'exempt') return null;
    if (teacherAmount == null || teacherAmount > 0) return FreeKind.school;
    if (teacherAmount == 0) return FreeKind.none;
    return FreeKind.teacher;
  }
}

/// تلميذ في شبكة الدورة مع حالاته في حصصها.
class GridStudent {
  const GridStudent({
    required this.studentId,
    required this.name,
    required this.cells,
    required this.leftGroup,
    this.coveredSessions,
    this.creditSessions = 0,
    this.reviewSessionIds = const {},
    this.paidSessionIds,
    this.creditSessionIds,
    this.free,
    this.otherGroups = const {},
    this.enteredAt = const {},
  });

  /// معرّف الحصة ← وقت دخوله إليها (مللي ثانية)، للحاضر الذي سُجّل وقته وحده.
  final Map<String, int> enteredAt;

  /// معرّف الحصة ← رقم الفوج الآخر الذي حضرها معه (R25)؛ `null` إن لم يكن ذلك الفوج ظاهراً لهذا
  /// الحساب.
  final Map<String, int?> otherGroups;

  /// نوع المجاني في هذا الفوج، أو `null` لمن يدفع.
  final FreeKind? free;

  /// معرّفات حصص الدورة المدفوعة؛ `null` إن لم تُحسب بالمعرّفات (فتُحسب بالترتيب من [coveredSessions]).
  final Set<String>? paidSessionIds;

  /// معرّفات الحصص المدفوعة من رصيد الشهر السابق.
  final Set<String>? creditSessionIds;

  /// هل الحصة [sessionId] (ترتيبها [index] بين المحسوبة) مدفوعة؟ `null` إن لم تُحسب المدفوعات.
  bool? paidFor(String sessionId, int index) {
    if (coveredSessions == null) return null;
    return paidSessionIds?.contains(sessionId) ?? paidAt(index);
  }

  /// هل الحصة [sessionId] مدفوعة من رصيد الشهر السابق؟
  bool creditFor(String sessionId, int index) =>
      creditSessionIds?.contains(sessionId) ?? creditAt(index);

  final String studentId;
  final String name;

  /// عدد حصص الدورة التي يغطيها ما دفعه التلميذ (كلها إن كان معفى أو سعره صفر)؛ `null` إن لم تُحسب
  /// المدفوعات (تطبيق الأستاذ لا يقرأ المدفوعات) أو لم يكن ملزَماً بهذه الدورة.
  final int? coveredSessions;

  /// حصص من أول الدورة دُفعت في دورة سابقة (رصيد التحاق في منتصفها أو غياب برخصة): تظهر بالأزرق.
  final int creditSessions;

  /// هل حصة ترتيبها [index] مدفوعة من رصيد دورة سابقة؟
  bool creditAt(int index) => index < creditSessions;

  /// هل حصة ترتيبها [index] بين حصص الدورة المحسوبة (غير الملغاة، بالترتيب الزمني) مدفوعة؟ فمن
  /// دفع شهره تظهر حصصه كلها مدفوعة حتى قبل أن يحضرها. `null` إن لم تُحسب المدفوعات.
  bool? paidAt(int index) {
    final covered = coveredSessions;
    return covered == null ? null : index < covered;
  }

  /// معرّف الحصة ← حالة حضوره فيها.
  final GridCells cells;

  /// هل غادر المجموعة (يظهر لأن له حضوراً في هذه الدورة)؟
  final bool leftGroup;

  /// حصص المراجعة التي هو ضيف فيها: تُعدّ حصصاً من دورته، فتظهر بين حصصها بحسب تاريخها ويدخل حضورها
  /// في مجموعه (يظهر حضوره فيها في [cells]).
  final Set<String> reviewSessionIds;

  int count(AttendanceStatus status) =>
      cells.values.where((s) => s == status).length;

  /// عدد حصص [sessions] التي كانت حالته فيها [status] (حصص الدورة العامة دون حصص المراجعة).
  int countIn(Iterable<SessionRow> sessions, AttendanceStatus status) =>
      sessions.where((s) => cells[s.id] == status).length;

  /// عدد حصص المراجعة التي حضرها ضيفاً وكانت حالته فيها [status].
  int reviewCountIn(AttendanceStatus status) =>
      reviewSessionIds.where((id) => cells[id] == status).length;

  /// ما يُعدّ له من حصص الدورة: حصصها المحسوبة [counted] وحصص المراجعة التي هو ضيف فيها.
  int sessionsTotal(int counted) => counted + reviewSessionIds.length;

  /// عدد ما حضره من حصص دورته: حصصها العامة [sessions] وحصص المراجعة التي حضرها.
  int presentTotal(Iterable<SessionRow> sessions) =>
      countIn(sessions, AttendanceStatus.present) +
      reviewCountIn(AttendanceStatus.present);
}

/// شبكة حضور دورة: حصصها بالترتيب الزمني، وتلاميذها بحالاتهم فيها.
class GroupGrid {
  const GroupGrid({
    required this.group,
    required this.cycleNumber,
    required this.sessions,
    required this.students,
    this.reviewSessions = const [],
  });

  final GroupRow group;
  final int cycleNumber;

  /// حصص مراجعة (فوج من حصة واحدة في مادة هذا الفوج) حضرها تلاميذه ضيوفاً في أيام هذه الدورة (من أول
  /// حصة فيها حتى أول حصة في الدورة التالية، وللدورة الحالية بلا نهاية): تُعدّ حصصاً من دورتهم فتظهر
  /// بين حصصها بحسب تاريخها ويدخل حضورها في مجموعهم؛ ولا تدخل [countedSessions] لأنها لا تخص بقية
  /// تلاميذ الفوج ولا تغيّر عدد حصص دورته.
  final List<SessionRow> reviewSessions;

  /// حصص الدورة بالترتيب الزمني، وفيها الملغاة (تُعرض باهتة).
  final List<SessionRow> sessions;
  final List<GridStudent> students;

  /// هل هذه الدورة الحالية للمجموعة؟
  bool get isCurrent => cycleNumber == group.currentCycleNumber;

  /// شهر لم يبدأ بعد (R5): حصصه مواعيد متوقَّعة من أيام الفوج، وتُكتب في القاعدة عند أول تسجيل
  /// فيه (R26)، ويُدفع له مسبقاً.
  bool get isFuture => cycleNumber > group.currentCycleNumber;

  /// الحصص المحسوبة (غير الملغاة).
  int get countedSessions => sessions
      .where((s) => SessionStatus.fromCode(s.status).countsInCycle)
      .length;

  /// الحصص المنعقدة (المُغلقة المحسوبة).
  int get heldSessions => sessions
      .where(
        (s) =>
            SessionStatus.fromCode(s.status).countsInCycle &&
            s.closedAt != null,
      )
      .length;
}

/// استعلام شبكة الحضور لدورة من دورات مجموعة، باستعلامات مجمّعة لا لكل خلية.
class GroupGridQueries {
  /// [dues] يُمرَّر في تطبيق الإدارة وحده (المدفوعات لا تصل الأستاذ)، فتُحسب حصص كل تلميذ المدفوعة.
  /// [cycles] لعرض الأشهر التي لم تبدأ بمواعيدها المتوقَّعة.
  GroupGridQueries(this.db, {this.dues, this.cycles});

  final AppDatabase db;
  final DuesService? dues;
  final CycleService? cycles;

  /// أقصى عدد أشهر قادمة يُعرض.
  static const int maxAhead = 12;

  /// الشبكة، وتتحدث مع كل تغيّر في الحصص أو الحضور أو الانتساب. يعيد `null`
  /// إن لم توجد المجموعة. [cycleNumber] الافتراضي هو الدورة الحالية.
  Stream<GroupGrid?> watch(String groupId, {int? cycleNumber}) {
    return db
        .customSelect(
          // نص خاص بالشبكة: drift يتشارك البث بين استعلامين بالنص نفسه، فلا يُعتدّ حينها إلا بجداول أولهما.
          'SELECT 1 AS group_grid',
          readsFrom: {
            db.groups,
            db.sessions,
            db.attendance,
            db.groupStudents,
            db.students,
            db.payments,
            db.studentCredits,
            // خانة الضيف تُلوَّن من هنا: بدونه لا يتغير لونها عند تسجيل ضيف.
            db.sessionGuests,
          },
        )
        .watch()
        .asyncMap((_) => load(groupId, cycleNumber: cycleNumber));
  }

  Future<GroupGrid?> load(String groupId, {int? cycleNumber}) async {
    final group =
        await (db.select(db.groups)
              ..where((g) => g.id.equals(groupId) & g.deletedAt.isNull()))
            .getSingleOrNull();
    if (group == null) return null;
    final cycle = cycleNumber ?? group.currentCycleNumber;

    // شهر قادم بلا حصص مكتوبة: مواعيده المتوقَّعة.
    final real = await _sessionsOf(groupId, cycle);
    final sessions = real.isEmpty && cycle > group.currentCycleNumber
        ? await planned(group, cycle)
        : real;
    return _build(group, cycle, sessions);
  }

  Future<List<SessionRow>> _sessionsOf(String groupId, int cycle) async {
    return await (db.select(db.sessions)
          ..where(
            (s) =>
                s.groupId.equals(groupId) &
                s.cycleNumber.equals(cycle) &
                s.deletedAt.isNull(),
          )
          ..orderBy([
            (s) => OrderingTerm(expression: s.date),
            (s) => OrderingTerm(expression: s.startMinutes),
          ]))
        .get();
  }

  /// مواعيد شهر لم يبدأ (بعد [GroupRow.currentCycleNumber]) من الجدول الأسبوعي، بعد آخر حصص الشهر
  /// الحالي والأشهر التي قبله، دون كتابة شيء. معرّفاتها هي التي ستأخذها حين تُنشأ، ولا صفوف لها بعد.
  Future<List<SessionRow>> planned(GroupRow group, int cycle) async {
    final service = cycles;
    final current = group.currentCycleNumber;
    // فوج الدورة دورة واحدة: لا أشهر قادمة.
    if (cycle <= current || cycle - current > maxAhead || group.isCourse) {
      return const [];
    }
    // شهر كُتبت حصصه من قبل (سُجّل فيه حضور).
    final stored = await _sessionsOf(group.id, cycle);
    if (stored.isNotEmpty) return stored;
    if (service == null) return const [];
    final last = await db
        .customSelect(
          'SELECT MAX(date) AS d, MAX(cycle_number) AS c FROM sessions '
          'WHERE group_id = ? AND deleted_at IS NULL',
          variables: [Variable<String>(group.id)],
          readsFrom: {db.sessions},
        )
        .getSingle();
    final lastDate = last.read<String?>('d');
    // ما بعد آخر شهر مكتوب.
    final written = last.read<int?>('c') ?? current;
    final ahead = cycle - (written > current ? written : current);
    if (ahead <= 0) return const [];
    final from = lastDate == null
        ? DateKey.of(DateTime.now())
        : DateKey.next(lastDate);
    final size = group.sessionsPerCycle;
    final all = await service.occurrences(
      group.id,
      fromDate: from,
      count: size * ahead,
    );
    final mine = all.skip(size * (ahead - 1)).toList();
    return [
      for (var i = 0; i < mine.length; i++)
        SessionRow(
          id: StableId.session(group.id, mine[i].date, mine[i].startMinutes),
          createdAt: 0,
          updatedAt: 0,
          groupId: group.id,
          cycleNumber: cycle,
          date: mine[i].date,
          startMinutes: mine[i].startMinutes,
          endMinutes: mine[i].endMinutes,
          roomId: mine[i].roomId,
          status: SessionStatus.normal.code,
          sessionNumber: i + 1,
        ),
    ];
  }

  /// أشهر الفوج كرزنامة: ما مضى منها والحالي بتواريخ حصصها، و[ahead] أشهر قادمة بتواريخها المتوقَّعة.
  Future<List<CycleSpan>> spans(String groupId, {int ahead = 2}) async {
    final group =
        await (db.select(db.groups)
              ..where((g) => g.id.equals(groupId) & g.deletedAt.isNull()))
            .getSingleOrNull();
    if (group == null) return const [];
    final rows = await db
        .customSelect(
          'SELECT cycle_number AS c, MIN(date) AS f, MAX(date) AS t '
          'FROM sessions WHERE group_id = ? AND deleted_at IS NULL '
          "AND status <> 'cancelled' GROUP BY cycle_number ORDER BY cycle_number",
          variables: [Variable<String>(groupId)],
          readsFrom: {db.sessions},
        )
        .get();
    final spans = <CycleSpan>[
      for (final row in rows)
        if (row.read<int>('c') <= group.currentCycleNumber)
          CycleSpan(
            number: row.read<int>('c'),
            from: row.read<String>('f'),
            to: row.read<String>('t'),
            state: row.read<int>('c') == group.currentCycleNumber
                ? CycleState.current
                : CycleState.past,
          ),
    ];
    for (var k = 1; k <= ahead; k++) {
      final cycle = group.currentCycleNumber + k;
      final sessions = await planned(group, cycle);
      if (sessions.isEmpty) break;
      spans.add(
        CycleSpan(
          number: cycle,
          from: sessions.first.date,
          to: sessions.last.date,
          state: CycleState.future,
        ),
      );
    }
    return spans;
  }

  Future<GroupGrid?> _build(
    GroupRow group,
    int cycle,
    List<SessionRow> sessions,
  ) async {
    final groupId = group.id;

    // التلاميذ: من انتسب حتى هذه الدورة، ومن غادر وله حضور فيها.
    final studentRows = await db
        .customSelect(
          'SELECT s.id, s.first_name, s.last_name, gs.left_at, '
          'gs.discount_type, gs.teacher_amount FROM students s '
          'JOIN group_students gs ON gs.student_id = s.id '
          'WHERE gs.group_id = ? AND gs.deleted_at IS NULL '
          'AND s.deleted_at IS NULL AND gs.joined_at_cycle_number <= ? '
          'AND (gs.left_at IS NULL OR EXISTS ('
          'SELECT 1 FROM attendance a JOIN sessions se ON se.id = a.session_id '
          'WHERE a.student_id = s.id AND se.group_id = gs.group_id '
          'AND se.cycle_number = ? AND a.deleted_at IS NULL)) '
          'ORDER BY s.last_name, s.first_name, s.id',
          variables: [
            Variable<String>(groupId),
            Variable<int>(cycle),
            Variable<int>(cycle),
          ],
          readsFrom: {
            db.students,
            db.groupStudents,
            db.attendance,
            db.sessions,
          },
        )
        .get();

    final attendanceRows = await db
        .customSelect(
          'SELECT a.session_id, a.student_id, a.status, a.attended_group_id, '
          'a.scanned_at, se.date, '
          '(SELECT number FROM groups WHERE id = a.attended_group_id) AS other '
          'FROM attendance a '
          'JOIN sessions se ON se.id = a.session_id '
          'WHERE se.group_id = ? AND se.cycle_number = ? '
          'AND se.deleted_at IS NULL AND a.deleted_at IS NULL',
          variables: [Variable<String>(groupId), Variable<int>(cycle)],
          readsFrom: {db.attendance, db.sessions, db.groups},
        )
        .get();
    final byStudent = <String, GridCells>{};
    final visits = <String, Map<String, int?>>{};
    final entries = <String, Map<String, int>>{};
    // وقت الدخول للحاضر وحده، وفي يوم الحصة: وقت من يوم آخر (غُيّر تاريخ الحصة بعده) لا يخصها. ومن
    // حضرها في فوج آخر دخل في يوم حصة ذلك الفوج.
    void enter(QueryRow row) {
      final at = row.read<int?>('scanned_at');
      if (at == null ||
          row.read<String>('status') != AttendanceStatus.present.code) {
        return;
      }
      final day = DateKey.of(DateTime.fromMillisecondsSinceEpoch(at));
      if (day != row.read<String>('date') &&
          row.read<String?>('attended_group_id') == null) {
        return;
      }
      entries.putIfAbsent(
        row.read<String>('student_id'),
        () => {},
      )[row.read<String>('session_id')] = at;
    }

    for (final row in attendanceRows) {
      enter(row);
      if (row.read<String?>('attended_group_id') != null) {
        visits.putIfAbsent(row.read<String>('student_id'), () => {})[row
            .read<String>('session_id')] = row.read<int?>(
          'other',
        );
      }
      byStudent.putIfAbsent(row.read<String>('student_id'), () => {})[row
          .read<String>('session_id')] = AttendanceStatus.fromCode(
        row.read<String>('status'),
      );
    }

    // حصص المراجعة التي حضرها تلاميذ الفوج ضيوفاً (في مادته)، وتقع في أيام هذه الدورة: من أول حصة فيها
    // حتى أول حصة في الدورة التالية (غير شاملة)، وللدورة الحالية بلا نهاية (فلا تضيع مراجعة تلي آخر
    // حصصها قبل أن تبدأ دورة جديدة).
    final reviewSessions = <SessionRow>[];
    final reviewGuests = <String, Set<String>>{};
    if (sessions.isNotEmpty) {
      final nextStart = await db
          .customSelect(
            'SELECT MIN(date) AS d FROM sessions WHERE group_id = ? '
            'AND cycle_number > ? AND deleted_at IS NULL',
            variables: [Variable<String>(groupId), Variable<int>(cycle)],
            readsFrom: {db.sessions},
          )
          .getSingle();
      final String? endExclusive =
          nextStart.read<String?>('d') ??
          (cycle == group.currentCycleNumber
              ? null
              : DateKey.of(
                  DateKey.parse(sessions.last.date)
                      .add(const Duration(days: 1)),
                ));
      final reviewRows = await db
          .customSelect(
            'SELECT DISTINCT se.id, se.date, se.start_minutes '
            'FROM session_guests sg '
            'JOIN sessions se ON se.id = sg.session_id AND se.deleted_at IS NULL '
            "AND se.status <> 'cancelled' "
            'JOIN groups rg ON rg.id = se.group_id AND rg.is_review = 1 '
            'AND rg.deleted_at IS NULL AND rg.subject_id = ? '
            'JOIN group_students gs ON gs.student_id = sg.student_id '
            'AND gs.group_id = ? AND gs.deleted_at IS NULL '
            'WHERE sg.deleted_at IS NULL AND se.date >= ? '
            '${endExclusive == null ? '' : 'AND se.date < ? '}'
            'ORDER BY se.date, se.start_minutes, se.id',
            variables: [
              Variable<String>(group.subjectId),
              Variable<String>(groupId),
              Variable<String>(sessions.first.date),
              if (endExclusive != null) Variable<String>(endExclusive),
            ],
            readsFrom: {
              db.sessionGuests,
              db.sessions,
              db.groups,
              db.groupStudents,
            },
          )
          .get();
      final reviewIds = [for (final row in reviewRows) row.read<String>('id')];
      if (reviewIds.isNotEmpty) {
        final marks = List.filled(reviewIds.length, '?').join(', ');
        final ids = [for (final id in reviewIds) Variable<String>(id)];
        final rows = await (db.select(
          db.sessions,
        )..where((s) => s.id.isIn(reviewIds))).get();
        final byId = {for (final row in rows) row.id: row};
        reviewSessions.addAll([
          for (final id in reviewIds)
            if (byId[id] != null) byId[id]!,
        ]);
        final guestRows = await db
            .customSelect(
              'SELECT sg.session_id, sg.student_id FROM session_guests sg '
              'WHERE sg.session_id IN ($marks) AND sg.deleted_at IS NULL',
              variables: ids,
              readsFrom: {db.sessionGuests},
            )
            .get();
        for (final row in guestRows) {
          reviewGuests
              .putIfAbsent(row.read<String>('student_id'), () => {})
              .add(row.read<String>('session_id'));
        }
        final reviewAttendance = await db
            .customSelect(
              'SELECT a.session_id, a.student_id, a.status, a.scanned_at, '
              'a.attended_group_id, se.date FROM attendance a '
              'JOIN sessions se ON se.id = a.session_id '
              'WHERE a.session_id IN ($marks) AND a.deleted_at IS NULL',
              variables: ids,
              readsFrom: {db.attendance, db.sessions},
            )
            .get();
        for (final row in reviewAttendance) {
          enter(row);
          byStudent.putIfAbsent(row.read<String>('student_id'), () => {})[row
              .read<String>('session_id')] = AttendanceStatus.fromCode(
            row.read<String>('status'),
          );
        }
      }
    }

    final service = dues;
    final tags = service == null
        ? const <String, PaymentTags>{}
        : await service.monthPaymentTags(groupId, cycle);
    final counted = [
      for (final s in sessions)
        if (SessionStatus.fromCode(s.status).countsInCycle) s.id,
    ];
    SessionCoverage? coverageOf(String studentId, CycleDue? due) {
      if (due == null) return null;
      final tag = tags[studentId];
      return SessionCoverage.compute(
        counted: counted,
        due: due,
        sessionsPerCycle: group.sessionsPerCycle,
        tagged: tag?.sessions ?? const {},
        untagged: tag?.untagged ?? false,
      );
    }

    final dueByStudent = <String, CycleDue>{
      if (service != null)
        for (final due in await service.cycleDues(
          groupId: groupId,
          cycleNumber: cycle,
        ))
          due.studentId: due,
    };

    return GroupGrid(
      group: group,
      cycleNumber: cycle,
      sessions: sessions,
      reviewSessions: reviewSessions,
      students: [
        for (final row in studentRows)
          GridStudent(
            studentId: row.read<String>('id'),
            name:
                '${row.read<String>('first_name')} '
                '${row.read<String>('last_name')}',
            cells: byStudent[row.read<String>('id')] ?? const {},
            otherGroups: visits[row.read<String>('id')] ?? const {},
            enteredAt: entries[row.read<String>('id')] ?? const {},
            leftGroup: row.read<int?>('left_at') != null,
            free: FreeKind.of(
              row.read<String>('discount_type'),
              row.read<int?>('teacher_amount'),
            ),
            coveredSessions: dueByStudent[row.read<String>('id')]
                ?.coveredSessions(group.sessionsPerCycle),
            creditSessions:
                dueByStudent[row.read<String>('id')]?.creditSessions(
                  group.sessionsPerCycle,
                ) ??
                0,
            reviewSessionIds: reviewGuests[row.read<String>('id')] ?? const {},
            paidSessionIds: coverageOf(
              row.read<String>('id'),
              dueByStudent[row.read<String>('id')],
            )?.paid,
            creditSessionIds: coverageOf(
              row.read<String>('id'),
              dueByStudent[row.read<String>('id')],
            )?.credit,
          ),
      ],
    );
  }
}

/// حال شهر من أشهر الفوج.
enum CycleState { past, current, future }

/// شهر في رزنامة الفوج: رقمه وتاريخ أول حصصه وآخرها.
class CycleSpan {
  const CycleSpan({
    required this.number,
    required this.from,
    required this.to,
    required this.state,
  });

  final int number;

  /// `YYYY-MM-DD`.
  final String from;
  final String to;
  final CycleState state;
}
