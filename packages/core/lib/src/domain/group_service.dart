import 'package:drift/drift.dart';

import '../data/local/app_database.dart';
import '../data/local/sync_writer.dart';
import 'catalog_service.dart';
import 'cycle_service.dart';
import 'date_key.dart';
import 'dues_service.dart';
import 'enums.dart';
import 'group_kind.dart';
import 'group_price.dart';
import 'group_sql.dart';
import 'payout_service.dart';
import 'schedule_service.dart';
import 'sms_event_service.dart';

/// خانة أسبوعية في جدول المجموعة. [weekday] بترقيم `DateTime.weekday`
/// (1 = الاثنين … 7 = الأحد).
class GroupSlotInput {
  const GroupSlotInput({
    required this.weekday,
    required this.startMinutes,
    required this.endMinutes,
    this.roomId,
  });

  final int weekday;
  final int startMinutes;
  final int endMinutes;

  /// قاعة الخانة؛ `null` يعني قاعة المجموعة الافتراضية.
  final String? roomId;

  @override
  bool operator ==(Object other) =>
      other is GroupSlotInput &&
      other.weekday == weekday &&
      other.startMinutes == startMinutes &&
      other.endMinutes == endMinutes &&
      other.roomId == roomId;

  @override
  int get hashCode => Object.hash(weekday, startMinutes, endMinutes, roomId);
}

/// مجموعة مع بياناتها المعروضة في القوائم.
class GroupItem {
  const GroupItem({
    required this.group,
    required this.subjectName,
    required this.teacherName,
    required this.studentCount,
    required this.slots,
    this.roomName,
    String? baseSubjectName,
    this.levelId,
    this.levelName,
  }) : baseSubjectName = baseSubjectName ?? subjectName;

  final GroupRow group;

  /// اسم المادة بمستواها («رياضيات (3 ثانوي)») لوسم الفوج بلا التباس بين المستويات.
  final String subjectName;

  /// اسم المادة وحده («رياضيات»)؛ تتجمع به أفواج المستويات في شاشة الأفواج.
  final String baseSubjectName;

  /// مستوى المادة (السنة)، أو `null` لمادة عامة لكل المستويات.
  final String? levelId;
  final String? levelName;

  /// مفتاح المقطع (المادة والسنة) الذي يُرقَّم فيه الفوج من 1.
  String get scope => GroupService.scopeKey(baseSubjectName, levelId);

  final String teacherName;
  final String? roomName;
  final int studentCount;
  final List<GroupSlotRow> slots;

  String get id => group.id;
  int get number => group.number;

  /// نص الجدول مثل «السبت 10:00–11:30، الثلاثاء 16:00–17:30».
  String get scheduleText => [
    for (final s in slots)
      '${GroupService.weekdayName(s.weekday)} '
          '${DateKey.formatMinutes(s.startMinutes)}–'
          '${DateKey.formatMinutes(s.endMinutes)}',
  ].join('، ');
}

/// المجموعات: إنشاؤها بجدول أسبوعي دون تعارض، وتوليد حصص دورتها الأولى،
/// وتعديلها وأرشفتها.
class GroupService {
  GroupService(
    this.db,
    this.writer,
    this.schedule,
    this.cycles, {
    SmsEventService? sms,
  }) : sms = sms ?? SmsEventService(db, writer);

  final AppDatabase db;
  final SyncWriter writer;
  final ScheduleService schedule;
  final CycleService cycles;
  final SmsEventService sms;

  static const String fieldGroup = 'group';
  static const String fieldSubject = 'subject';
  static const String fieldTeacher = 'teacher';
  static const String fieldCycleSize = 'sessions_per_cycle';
  static const String fieldRate = 'rate';

  /// أجر الساعة في فوج خلاص أستاذه «بالساعة».
  static const String fieldHourlyRate = 'hourly_rate';

  /// نوع خلاص الأستاذ في الفوج.
  static const String fieldPayModel = 'pay_model';

  /// سعر الشهر للتلميذ في الفوج.
  static const String fieldPrice = 'price';
  static const String fieldSlots = 'slots';

  /// عدد التلاميذ المطلوب لبدء فوج منتظِر.
  static const String fieldWaitingTarget = 'waiting_target';

  /// تاريخ أول حصة لفوج منتظِر، وتاريخ حصة المراجعة.
  static const String fieldFirstDate = 'first_date';
  static const String fieldDate = 'date';

  /// أخطاء خانة محددة: `slot:<رقمها من صفر>`.
  static String slotField(int index) => 'slot:$index';

  /// أيام الأسبوع بترتيب العرض (يبدأ بالسبت) وأرقامها في `DateTime.weekday`.
  static const List<int> displayWeekdays = [6, 7, 1, 2, 3, 4, 5];

  static const Map<int, String> _weekdayNames = {
    6: 'السبت',
    7: 'الأحد',
    1: 'الاثنين',
    2: 'الثلاثاء',
    3: 'الأربعاء',
    4: 'الخميس',
    5: 'الجمعة',
  };

  /// اسم اليوم ([weekday] بترقيم `DateTime.weekday`).
  static String weekdayName(int weekday) =>
      _weekdayNames[weekday] ?? '$weekday';

  /// المجموعات النشطة (أو المؤرشفة) مع أساتذتها وموادها وجداولها وعدد
  /// تلاميذها، مرتبة برقمها. يعيدها استعلام واحد متزامن كي تتحدّث بعد الإنشاء
  /// أو تعديل الجدول فوراً في صفحة الفوج.
  Stream<List<GroupItem>> watchAll({bool archived = false}) {
    return db
        .customSelect(
          'SELECT g.*, ${GroupSql.subjectLabel} AS subject_name, '
          'sub.name AS base_name, sub.level_id AS level_id, '
          'lvl.name AS level_name, t.name AS teacher_name, '
          'r.name AS room_name, '
          '(SELECT COUNT(*) FROM group_students gs WHERE gs.group_id = g.id '
          'AND gs.deleted_at IS NULL AND gs.left_at IS NULL) AS student_count, '
          'slot.id AS slot_id, slot.created_at AS slot_created_at, '
          'slot.updated_at AS slot_updated_at, slot.deleted_at AS slot_deleted_at, '
          'slot.group_id AS slot_group_id, slot.weekday AS slot_weekday, '
          'slot.start_minutes AS slot_start_minutes, '
          'slot.end_minutes AS slot_end_minutes, slot.room_id AS slot_room_id '
          'FROM groups g JOIN subjects sub ON sub.id = g.subject_id '
          'LEFT JOIN levels lvl ON lvl.id = sub.level_id '
          'JOIN teachers t ON t.id = g.teacher_id '
          'LEFT JOIN rooms r ON r.id = g.room_id '
          'LEFT JOIN group_slots slot ON slot.group_id = g.id '
          'AND slot.deleted_at IS NULL '
          'WHERE g.deleted_at IS NULL AND g.archived_at IS '
          '${archived ? 'NOT NULL' : 'NULL'} '
          'ORDER BY g.number, slot.weekday, slot.start_minutes',
          readsFrom: {
            db.groups,
            db.subjects,
            db.levels,
            db.teachers,
            db.rooms,
            db.groupStudents,
            db.groupSlots,
          },
        )
        .watch()
        .map((rows) {
          final byGroup = <String, List<QueryRow>>{};
          for (final row in rows) {
            byGroup.putIfAbsent(row.read<String>('id'), () => []).add(row);
          }
          final items = <GroupItem>[];
          for (final groupRows in byGroup.values) {
            final row = groupRows.first;
            final slots = <GroupSlotRow>[];
            for (final slotRow in groupRows) {
              final slotId = slotRow.read<String?>('slot_id');
              if (slotId == null) continue;
              slots.add(
                GroupSlotRow(
                  id: slotId,
                  createdAt: slotRow.read<int>('slot_created_at'),
                  updatedAt: slotRow.read<int>('slot_updated_at'),
                  deletedAt: slotRow.read<int?>('slot_deleted_at'),
                  groupId: slotRow.read<String>('slot_group_id'),
                  weekday: slotRow.read<int>('slot_weekday'),
                  startMinutes: slotRow.read<int>('slot_start_minutes'),
                  endMinutes: slotRow.read<int>('slot_end_minutes'),
                  roomId: slotRow.read<String?>('slot_room_id'),
                ),
              );
            }
            items.add(
              GroupItem(
                group: db.groups.map(row.data),
                subjectName: row.read<String>('subject_name'),
                baseSubjectName: row.read<String>('base_name'),
                levelId: row.read<String?>('level_id'),
                levelName: row.read<String?>('level_name'),
                teacherName: row.read<String>('teacher_name'),
                roomName: row.read<String?>('room_name'),
                studentCount: row.read<int>('student_count'),
                slots: _displayOrder(slots),
              ),
            );
          }
          return items;
        });
  }

  /// الخانات بترتيب العرض (السبت أولاً) ثم بالوقت.
  static List<GroupSlotRow> _displayOrder(List<GroupSlotRow> slots) {
    int rank(int weekday) => displayWeekdays.indexOf(weekday);
    return [...slots]..sort((a, b) {
      final byDay = rank(a.weekday).compareTo(rank(b.weekday));
      return byDay != 0 ? byDay : a.startMinutes.compareTo(b.startMinutes);
    });
  }

  /// خانات المجموعة الحية.
  Future<List<GroupSlotRow>> slotsOf(String groupId) async {
    final rows = await (db.select(
      db.groupSlots,
    )..where((s) => s.groupId.equals(groupId) & s.deletedAt.isNull())).get();
    return _displayOrder(rows);
  }

  /// أخطاء الجدول والبيانات دون كتابة شيء؛ فارغة إن كانت سليمة. تشمل التعارض
  /// مع جداول المجموعات الأخرى (القاعة والأستاذ).
  Future<Map<String, String>> validate({
    required String subjectId,
    required String teacherId,
    required String? roomId,
    required int sessionsPerCycle,
    required int? ratePerStudent,
    int? monthlyPrice,
    required List<GroupSlotInput> slots,
    String? excludeGroupId,
    bool requireSlots = true,
    GroupPayModel payModel = GroupPayModel.perStudent,
    int? hourlyRate,
  }) async {
    final errors = <String, String>{};
    final hourlyError = hourlyRateError(payModel, hourlyRate);
    if (hourlyError != null) errors[fieldHourlyRate] = hourlyError;
    final subject =
        await (db.select(db.subjects)
              ..where((s) => s.id.equals(subjectId) & s.deletedAt.isNull()))
            .getSingleOrNull();
    if (subject == null) errors[fieldSubject] = 'اختر المادة';
    final teacher =
        await (db.select(db.teachers)
              ..where((t) => t.id.equals(teacherId) & t.deletedAt.isNull()))
            .getSingleOrNull();
    if (teacher == null) {
      errors[fieldTeacher] = 'اختر الأستاذ';
    } else if (subject != null) {
      final teaches =
          await (db.select(db.teacherSubjects)..where(
                (t) =>
                    t.teacherId.equals(teacherId) &
                    t.subjectId.equals(subjectId) &
                    t.deletedAt.isNull(),
              ))
              .getSingleOrNull();
      if (teaches == null) {
        errors[fieldTeacher] = 'هذا الأستاذ لا يدرّس هذه المادة';
      }
    }
    // الأستاذ بالساعة يجعل الفوج فوج دورة: عدد حصصه عدد حصص الدورة كلها، وسعره سعرها كلها.
    final course = payModel == GroupPayModel.perHour;
    if (course) {
      if (sessionsPerCycle < 1 || sessionsPerCycle > maxCourseSessions) {
        errors[fieldCycleSize] =
            'عدد حصص الدورة كاملة من 1 إلى $maxCourseSessions';
      }
    } else if (sessionsPerCycle < 1 || sessionsPerCycle > 31) {
      errors[fieldCycleSize] = 'عدد حصص الدورة من 1 إلى 31';
    }
    if (ratePerStudent != null) {
      if (ratePerStudent < 0) {
        errors[fieldRate] = 'المبلغ لا يكون سالباً';
      } else if (ratePerStudent % 10 != 0) {
        errors[fieldRate] = 'المبلغ من مضاعفات 10 دج';
      }
    }
    if (monthlyPrice != null) {
      if (monthlyPrice <= 0) {
        errors[fieldPrice] = course ? 'أدخل سعر الدورة' : 'أدخل سعر الشهر';
      } else if (monthlyPrice % 10 != 0) {
        errors[fieldPrice] = 'السعر من مضاعفات 10 دج';
      }
    }
    if (slots.isEmpty && requireSlots) {
      errors[fieldSlots] = 'أضف خانة أسبوعية واحدة على الأقل';
    }
    for (var i = 0; i < slots.length; i++) {
      final slot = slots[i];
      final field = slotField(i);
      if (slot.weekday < 1 || slot.weekday > 7) {
        errors[field] = 'يوم غير صالح';
        continue;
      }
      if (slot.startMinutes < 0 ||
          slot.endMinutes > 24 * 60 ||
          slot.startMinutes >= slot.endMinutes) {
        errors[field] = 'وقت النهاية بعد وقت البداية';
        continue;
      }
      // تداخل خانتين من المجموعة نفسها في نفس اليوم.
      for (var j = 0; j < i; j++) {
        final other = slots[j];
        if (other.weekday == slot.weekday &&
            slot.startMinutes < other.endMinutes &&
            other.startMinutes < slot.endMinutes) {
          errors[field] =
              'تتداخل مع خانة ${j + 1} في ${weekdayName(slot.weekday)}';
          break;
        }
      }
      if (errors.containsKey(field) || teacher == null) continue;
      final conflicts = await schedule.slotConflicts(
        weekday: slot.weekday,
        startMinutes: slot.startMinutes,
        endMinutes: slot.endMinutes,
        teacherId: teacherId,
        roomId: slot.roomId ?? roomId,
        excludeGroupId: excludeGroupId,
      );
      if (conflicts.isNotEmpty) {
        errors[field] = conflicts.map((c) => c.message).join('، ');
      }
    }
    return errors;
  }

  /// مفتاح المقطع الذي يُرقَّم فيه الفوج من 1: اسم المادة (مقصوصاً بأحرف صغيرة) ومعرّف مستواها.
  /// فمادتان باسم واحد في مستويين مقطعان، وأفواج كل منهما فوج 1، فوج 2...
  static String scopeKey(String subjectName, String? levelId) =>
      '${subjectName.trim().toLowerCase()}|${levelId ?? ''}';

  /// رقم الفوج الجديد: التالي لأكبر رقم في مقطع مادته وسنته (المؤرشفة تُحسب فلا يتكرر رقمها).
  Future<int> _nextNumber(String subjectId) async {
    final subject = await (db.select(
      db.subjects,
    )..where((s) => s.id.equals(subjectId))).getSingle();
    final top = await db
        .customSelect(
          'SELECT COALESCE(MAX(g.number), 0) AS n FROM groups g '
          'JOIN subjects s ON s.id = g.subject_id '
          'WHERE g.deleted_at IS NULL AND lower(trim(s.name)) = ? '
          "AND COALESCE(s.level_id, '') = ?",
          variables: [
            Variable<String>(subject.name.trim().toLowerCase()),
            Variable<String>(subject.levelId ?? ''),
          ],
          readsFrom: {db.groups, db.subjects},
        )
        .getSingle();
    return top.read<int>('n') + 1;
  }

  /// يرقّم أفواج كل مادة وسنة من 1 بالتتابع (بترتيب رقمها الحالي ثم إنشائها ثم معرّفها)، ولا
  /// يكتب إلا ما تغيّر. يُصلح أفواجاً رُقّمت عالمياً قبل ترقيم المقاطع، ويفضّ رقماً تكرر
  /// حين أنشأ جهازان فوجين معاً دون اتصال. يعيد عدد الأفواج التي تغيّر رقمها.
  Future<int> normalizeNumbers() {
    return db.transaction(() async {
      final rows = await db
          .customSelect(
            'SELECT g.id, g.number, g.created_at, lower(trim(s.name)) AS name, '
            "COALESCE(s.level_id, '') AS level FROM groups g "
            'JOIN subjects s ON s.id = g.subject_id WHERE g.deleted_at IS NULL',
            readsFrom: {db.groups, db.subjects},
          )
          .get();
      final scopes = <String, List<QueryRow>>{};
      for (final row in rows) {
        scopes
            .putIfAbsent(
              '${row.read<String>('name')}|${row.read<String>('level')}',
              () => [],
            )
            .add(row);
      }
      var changed = 0;
      for (final list in scopes.values) {
        list.sort((a, b) {
          final byNumber = a
              .read<int>('number')
              .compareTo(b.read<int>('number'));
          if (byNumber != 0) return byNumber;
          final byCreated = a
              .read<int>('created_at')
              .compareTo(b.read<int>('created_at'));
          return byCreated != 0
              ? byCreated
              : a.read<String>('id').compareTo(b.read<String>('id'));
        });
        for (var i = 0; i < list.length; i++) {
          if (list[i].read<int>('number') == i + 1) continue;
          await writer.patch(
            db.groups,
            key: {'id': list[i].read<String>('id')},
            values: {'number': i + 1},
          );
          changed++;
        }
      }
      return changed;
    });
  }

  /// ينشئ مجموعة بجدولها ويولّد حصص دورتها الأولى بدءاً من [startDate]
  /// (`YYYY-MM-DD`). يرمي [ValidationException] إن لم تصلح البيانات.
  ///
  /// [monthlyPrice] سعر الشهر الذي يدفعه كل تلميذ في هذا الفوج، و[ratePerStudent] ما يأخذه الأستاذ عن
  /// كل تلميذ فيه: يُعيَّنان **هنا فقط** (لكل فوج قيمتاه بحسب مادته وسنته)، وبهما يُربط التلاميذ
  /// والأستاذ. دون قيمة (استعمال برمجي قديم) يأخذ الفوج سعر مادته ومبلغ أستاذه الحاليين، فلا يبقى
  /// فوج بلا قيمتيه.
  Future<GroupRow> create({
    required String subjectId,
    required String teacherId,
    String? roomId,
    int sessionsPerCycle = 8,
    int? monthlyPrice,
    int? ratePerStudent,
    required List<GroupSlotInput> slots,
    required String startDate,
    GroupPayModel payModel = GroupPayModel.perStudent,
    int? hourlyRate,
  }) async {
    final errors = await validate(
      subjectId: subjectId,
      teacherId: teacherId,
      roomId: roomId,
      sessionsPerCycle: sessionsPerCycle,
      ratePerStudent: ratePerStudent,
      monthlyPrice: monthlyPrice,
      slots: slots,
      payModel: payModel,
      hourlyRate: hourlyRate,
    );
    if (errors.isNotEmpty) throw ValidationException(errors);

    return db.transaction(() async {
      final number = await _nextNumber(subjectId);
      final subject = await (db.select(
        db.subjects,
      )..where((s) => s.id.equals(subjectId))).getSingle();
      final teacher = await (db.select(
        db.teachers,
      )..where((t) => t.id.equals(teacherId))).getSingle();
      final id = writer.newId();
      await writer.save(
        db.groups,
        GroupsCompanion.insert(
          id: id,
          createdAt: 0,
          updatedAt: 0,
          number: number,
          subjectId: subjectId,
          teacherId: teacherId,
          roomId: Value(roomId),
          sessionsPerCycle: Value(sessionsPerCycle),
          monthlyPrice: Value(monthlyPrice ?? subject.monthlyPrice),
          ratePerStudent: Value(ratePerStudent ?? teacher.ratePerStudent),
          payModel: Value(payModel.code),
          hourlyRate: Value(
            payModel == GroupPayModel.perHour ? hourlyRate : null,
          ),
        ),
        key: {'id': id},
      );
      for (final slot in slots) {
        await _saveSlot(id, slot);
      }
      await cycles.topUp(id, fromDate: startDate);
      await sms.groupCreated(id);
      return (db.select(db.groups)..where((g) => g.id.equals(id))).getSingle();
    });
  }

  /// خطأ أجر الساعة لفوج «بالساعة» (موجب ومن مضاعفات 10 دج)، أو `null`.
  static String? hourlyRateError(GroupPayModel model, int? hourlyRate) {
    if (model != GroupPayModel.perHour) return null;
    if (hourlyRate == null || hourlyRate <= 0) return 'أدخل أجر الساعة للأستاذ';
    if (hourlyRate % 10 != 0) return 'المبلغ من مضاعفات 10 دج';
    return null;
  }

  /// عدد التلاميذ المطلوب لبدء الفوج المنتظِر: من 1 إلى 500.
  static String? waitingTargetError(int? target) =>
      target == null || target < 1 || target > 500
      ? 'أدخل عدد التلاميذ المطلوب لبدء الفوج (من 1 إلى 500)'
      : null;

  /// ينشئ فوجاً **منتظِراً**: ينسب إليه المدير تلاميذه دون موعد لأول حصة، وينتظر حتى يبلغ عددهم
  /// [waitingTarget] (يُحدَّد هنا فقط). عند بلوغه يُنبَّه المدير في التطبيق وبرسالة SMS ليحدد تاريخ أول
  /// حصة ([startWaiting]). لا جدول ولا حصص له قبل ذلك، فلا تُنشأ له حصة تلقائياً.
  ///
  /// [monthlyPrice] و[ratePerStudent] كما في [create]: يُعيَّنان هنا فقط.
  Future<GroupRow> createWaiting({
    required String subjectId,
    required String teacherId,
    String? roomId,
    int sessionsPerCycle = 8,
    int? monthlyPrice,
    int? ratePerStudent,
    required int waitingTarget,
    GroupPayModel payModel = GroupPayModel.perStudent,
    int? hourlyRate,
  }) async {
    final errors = await validate(
      subjectId: subjectId,
      teacherId: teacherId,
      roomId: roomId,
      sessionsPerCycle: sessionsPerCycle,
      ratePerStudent: ratePerStudent,
      monthlyPrice: monthlyPrice,
      slots: const [],
      requireSlots: false,
      payModel: payModel,
      hourlyRate: hourlyRate,
    );
    final targetError = waitingTargetError(waitingTarget);
    if (targetError != null) errors[fieldWaitingTarget] = targetError;
    if (errors.isNotEmpty) throw ValidationException(errors);

    return db.transaction(() async {
      final number = await _nextNumber(subjectId);
      final subject = await (db.select(
        db.subjects,
      )..where((s) => s.id.equals(subjectId))).getSingle();
      final teacher = await (db.select(
        db.teachers,
      )..where((t) => t.id.equals(teacherId))).getSingle();
      final id = writer.newId();
      await writer.save(
        db.groups,
        GroupsCompanion.insert(
          id: id,
          createdAt: 0,
          updatedAt: 0,
          number: number,
          subjectId: subjectId,
          teacherId: teacherId,
          roomId: Value(roomId),
          sessionsPerCycle: Value(sessionsPerCycle),
          monthlyPrice: Value(monthlyPrice ?? subject.monthlyPrice),
          ratePerStudent: Value(ratePerStudent ?? teacher.ratePerStudent),
          waitingTarget: Value(waitingTarget),
          payModel: Value(payModel.code),
          hourlyRate: Value(
            payModel == GroupPayModel.perHour ? hourlyRate : null,
          ),
        ),
        key: {'id': id},
      );
      return (db.select(db.groups)..where((g) => g.id.equals(id))).getSingle();
    });
  }

  /// معرّف أول حصة (غير محذوفة) للفوج بترتيب التاريخ، أو `null` إن لم تكن له حصة.
  Future<String?> firstSessionId(String groupId) async {
    final row = await db
        .customSelect(
          'SELECT id FROM sessions WHERE group_id = ? AND deleted_at IS NULL '
          'ORDER BY date, start_minutes LIMIT 1',
          variables: [Variable<String>(groupId)],
          readsFrom: {db.sessions},
        )
        .getSingleOrNull();
    return row?.read<String>('id');
  }

  /// هل للفوج حصص (غير محذوفة)؟ فالفوج المنتظِر لا حصص له حتى يُحدَّد تاريخ أول حصة.
  Future<bool> _hasSessions(String groupId) async {
    final row = await db
        .customSelect(
          'SELECT 1 FROM sessions WHERE group_id = ? AND deleted_at IS NULL '
          'LIMIT 1',
          variables: [Variable<String>(groupId)],
          readsFrom: {db.sessions},
        )
        .getSingleOrNull();
    return row != null;
  }

  /// يحدد تاريخ أول حصة لفوج منتظِر: يحفظ جدوله الأسبوعي ويولّد حصص دورته الأولى من [startDate]
  /// (أول يوم من الجدول يوافق التاريخ أو يليه)، ثم يخبر أولياء تلاميذه بالموعد. [today] اليوم
  /// (`YYYY-MM-DD`): لا يُبدأ الفوج في الماضي. يعيد `false` إن لم يوجد فوج منتظِر بهذا المعرّف.
  Future<bool> startWaiting(
    String groupId, {
    required List<GroupSlotInput> slots,
    required String startDate,
    required String today,
  }) async {
    final group =
        await (db.select(db.groups)..where(
              (g) =>
                  g.id.equals(groupId) &
                  g.deletedAt.isNull() &
                  g.archivedAt.isNull(),
            ))
            .getSingleOrNull();
    if (group == null || group.waitingTarget == null) return false;
    final errors = await validate(
      subjectId: group.subjectId,
      teacherId: group.teacherId,
      roomId: group.roomId,
      sessionsPerCycle: group.sessionsPerCycle,
      ratePerStudent: null,
      monthlyPrice: null,
      slots: slots,
      excludeGroupId: groupId,
    );
    if (await _hasSessions(groupId)) {
      errors[fieldGroup] = 'بدأ هذا الفوج من قبل';
    }
    if (startDate.compareTo(today) < 0) {
      errors[fieldFirstDate] = 'اختر تاريخاً من اليوم فصاعداً';
    }
    if (errors.isNotEmpty) throw ValidationException(errors);

    return db.transaction(() async {
      for (final old in await slotsOf(groupId)) {
        await writer.softDelete(db.groupSlots, key: {'id': old.id});
      }
      for (final slot in slots) {
        await _saveSlot(groupId, slot);
      }
      final created = await cycles.topUp(groupId, fromDate: startDate);
      await sms.groupStarted(
        groupId: groupId,
        firstDate: created.isEmpty ? startDate : created.first.date,
      );
      return true;
    });
  }

  /// ينشئ **حصة مراجعة**: فوجاً من حصة واحدة في [date] من [startMinutes] إلى [endMinutes]. [fee] ثمن
  /// الحصة لمن يحضرها، و[teacherAmount] ما يأخذه الأستاذ عن كل حاضر. لا جدول أسبوعي ولا دورة ثانية؛
  /// تُؤرشف بعد انتهائها. يحضرها تلاميذ لمرة واحدة أو تلاميذ فوج آخر كضيوف (انظر `GuestService`).
  Future<GroupRow> createReview({
    required String subjectId,
    required String teacherId,
    String? roomId,
    required String date,
    required int startMinutes,
    required int endMinutes,
    required int fee,
    required int teacherAmount,
    required String today,
  }) async {
    final errors = await validate(
      subjectId: subjectId,
      teacherId: teacherId,
      roomId: roomId,
      sessionsPerCycle: 1,
      ratePerStudent: teacherAmount,
      monthlyPrice: fee,
      slots: [
        GroupSlotInput(
          weekday: DateKey.weekday(date),
          startMinutes: startMinutes,
          endMinutes: endMinutes,
          roomId: roomId,
        ),
      ],
    );
    // الرسائل هنا لثمن الحصة لا لسعر الشهر.
    if (errors.containsKey(fieldPrice)) errors[fieldPrice] = 'أدخل ثمن الحصة';
    if (date.compareTo(today) < 0) {
      errors[fieldDate] = 'اختر تاريخاً من اليوم فصاعداً';
    }
    if (errors.isNotEmpty) throw ValidationException(errors);

    return db.transaction(() async {
      final number = await _nextNumber(subjectId);
      final id = writer.newId();
      await writer.save(
        db.groups,
        GroupsCompanion.insert(
          id: id,
          createdAt: 0,
          updatedAt: 0,
          number: number,
          subjectId: subjectId,
          teacherId: teacherId,
          roomId: Value(roomId),
          sessionsPerCycle: const Value(1),
          monthlyPrice: Value(fee),
          ratePerStudent: Value(teacherAmount),
          isReview: const Value(true),
        ),
        key: {'id': id},
      );
      await cycles.addSession(
        groupId: id,
        date: date,
        startMinutes: startMinutes,
        endMinutes: endMinutes,
        roomId: roomId,
        status: SessionStatus.normal,
      );
      return (db.select(db.groups)..where((g) => g.id.equals(id))).getSingle();
    });
  }

  /// يعدّل أستاذ المجموعة وقاعتها وجدولها، وسعرها ومبلغ الأستاذ إن لم يُربط بها تلميذ بعد. عدد
  /// حصص الدورة لا يُعدَّل لأنه أساس المستحقات.
  ///
  /// السعر ومبلغ الأستاذ يُعيَّنان عند الإنشاء فقط: [monthlyPrice] و[ratePerStudent] اللذان يخالفان
  /// قيمتي الفوج الحاليتين يُرفضان ([ValidationException]) متى كان فيه تلاميذ، فلا يتغيّر ما كُتب عند
  /// إنشائه ولا ما ظهر لمن رُبط به؛ و`null` يعني ترك القيمة كما هي. ويُصحَّح خطأ الكتابة ما دام
  /// الفوج بلا تلاميذ.
  ///
  /// عند تغيّر الجدول تُحذف حصص الدورة الحالية القادمة التي لم تنعقد ولا
  /// حضور فيها (من [today])، وتُولَّد من جديد من الجدول الجديد؛ وما انعقد
  /// أو سُجّل فيه حضور أو وقته الفعلي يبقى. يعيد `false` إن لم توجد المجموعة. والفوج المؤرشف (دورة انتهت) لا يُعدَّل.
  Future<bool> update(
    String groupId, {
    required String teacherId,
    String? roomId,
    int? monthlyPrice,
    int? ratePerStudent,
    required List<GroupSlotInput> slots,
    required String today,
    bool requireSlots = true,
    GroupPayModel? payModel,
    int? hourlyRate,
  }) async {
    final group =
        await (db.select(db.groups)
              ..where((g) => g.id.equals(groupId) & g.deletedAt.isNull()))
            .getSingleOrNull();
    if (group == null) return false;
    if (group.archivedAt != null) {
      throw ValidationException.field(
        fieldGroup,
        'الفوج مؤرشف، فلا يتغيّر جدوله ولا أستاذه',
      );
    }
    final currentModel = GroupPayModel.of(group.payModel);
    final model = payModel ?? currentModel;
    final hourly = model == GroupPayModel.perHour
        ? (hourlyRate ?? group.hourlyRate)
        : null;
    final errors = await validate(
      subjectId: group.subjectId,
      teacherId: teacherId,
      roomId: roomId,
      sessionsPerCycle: group.sessionsPerCycle,
      ratePerStudent: ratePerStudent,
      monthlyPrice: monthlyPrice,
      slots: slots,
      excludeGroupId: groupId,
      requireSlots: requireSlots,
      payModel: model,
      hourlyRate: hourly,
    );
    final modelChanged = model != currentModel;
    final hourlyChanged = hourly != group.hourlyRate;
    // تغيير النوع بعد دفع شيء للأستاذ عن الفوج يخلط ما سُلِّم عن التلاميذ بما يُحسب عن الحصص.
    if (modelChanged && await _teacherWasPaid(groupId)) {
      errors[fieldPayModel] =
          'لا يتغيّر نوع خلاص الأستاذ بعد دفع شيء له عن هذا الفوج';
    } else if (modelChanged &&
        (await _hasStudents(groupId) || group.currentCycleNumber > 1)) {
      // «بالساعة» يجعله فوج دورة يُدفع مرة واحدة: تغييره يبدّل ما على تلاميذه أو أشهره الماضية.
      errors[fieldPayModel] = group.currentCycleNumber > 1
          ? 'لا يصير الفوج فوج دورة بعد أن بدأ شهره الثاني'
          : 'لا يتغيّر نوع خلاص الأستاذ (ومعه نوع الفوج) بعد ربط تلاميذه به';
    }
    final currentPrice = await GroupPrice.of(db, group);
    final currentRate =
        group.ratePerStudent ??
        (await (db.select(
              db.teachers,
            )..where((t) => t.id.equals(group.teacherId))).getSingleOrNull())
            ?.ratePerStudent;
    final priceChanged = monthlyPrice != null && monthlyPrice != currentPrice;
    final rateChanged = ratePerStudent != null && ratePerStudent != currentRate;
    if ((priceChanged || rateChanged) && await _hasStudents(groupId)) {
      if (priceChanged) {
        errors[fieldPrice] = 'لا يتغيّر سعر الفوج بعد ربط تلاميذه به';
      }
      if (rateChanged) {
        errors[fieldRate] = 'لا يتغيّر مبلغ الأستاذ بعد ربط تلاميذ بالفوج';
      }
    }
    if (errors.isNotEmpty) throw ValidationException(errors);

    return db.transaction(() async {
      await writer.patch(
        db.groups,
        key: {'id': groupId},
        values: {
          'teacher_id': teacherId,
          'room_id': roomId,
          if (priceChanged) 'monthly_price': monthlyPrice,
          if (rateChanged) 'rate_per_student': ratePerStudent,
          if (modelChanged) 'pay_model': model.code,
          if (hourlyChanged) 'hourly_rate': hourly,
        },
      );
      // ما لم يُسلَّم للأستاذ يُعاد حسابه بالنوع أو الأجر الجديد (R26).
      if (modelChanged || hourlyChanged) {
        await PayoutService(
          db,
          writer,
          DuesService(db, writer),
        ).syncOpenPayouts(groupId);
      }
      final current = await slotsOf(groupId);
      final wanted = slots.toSet();
      final have = {
        for (final s in current)
          GroupSlotInput(
            weekday: s.weekday,
            startMinutes: s.startMinutes,
            endMinutes: s.endMinutes,
            roomId: s.roomId,
          ): s,
      };
      final changed =
          wanted.length != have.length || !wanted.every(have.containsKey);
      if (changed) {
        for (final entry in have.entries) {
          if (!wanted.contains(entry.key)) {
            await writer.softDelete(db.groupSlots, key: {'id': entry.value.id});
          }
        }
        for (final slot in wanted) {
          if (!have.containsKey(slot)) await _saveSlot(groupId, slot);
        }
        await _regenerate(group, today);
      }
      return true;
    });
  }

  /// هل دُفع للأستاذ شيء عن الفوج (دفعة «دفع الأستاذ» أو خلاصة مسلَّمة)؟
  Future<bool> _teacherWasPaid(String groupId) async {
    final row = await db
        .customSelect(
          'SELECT EXISTS (SELECT 1 FROM teacher_payments WHERE group_id = ? '
          'AND deleted_at IS NULL) OR EXISTS (SELECT 1 FROM teacher_payouts '
          'WHERE group_id = ? AND deleted_at IS NULL AND paid_at IS NOT NULL) '
          'AS paid',
          variables: [Variable<String>(groupId), Variable<String>(groupId)],
          readsFrom: {db.teacherPayments, db.teacherPayouts},
        )
        .getSingle();
    return row.read<bool>('paid');
  }

  /// هل في الفوج تلميذ منتسب حالياً؟ (بعدها لا يتغيّر سعره ولا مبلغ أستاذه).
  Future<bool> _hasStudents(String groupId) async {
    final row = await db
        .customSelect(
          'SELECT COUNT(*) AS c FROM group_students WHERE group_id = ? '
          'AND deleted_at IS NULL AND left_at IS NULL',
          variables: [Variable<String>(groupId)],
          readsFrom: {db.groupStudents},
        )
        .getSingle();
    return row.read<int>('c') > 0;
  }

  /// يؤرشف المجموعة: تخرج من القوائم النشطة وتبقى سجلاتها. يعيد `false` إن
  /// لم توجد أو كانت مؤرشفة.
  Future<bool> archive(String groupId) async {
    final group =
        await (db.select(db.groups)
              ..where((g) => g.id.equals(groupId) & g.deletedAt.isNull()))
            .getSingleOrNull();
    if (group == null || group.archivedAt != null) return false;
    return writer.patch(
      db.groups,
      key: {'id': groupId},
      values: {'archived_at': writer.now()},
    );
  }

  /// يحذف المجموعة حذفاً ناعماً مع جدولها وحصصها المبرمجة وانتساب تلاميذها وملفاتها
  /// وغرفة محادثتها وطلباتها؛ ويبقى التلاميذ أنفسهم.
  ///
  /// يرفض ([ValidationException]) حذف مجموعة لها سجلات لا يصح فقدها: مدفوعات أو خلاص
  /// أساتذة أو أرصدة تلاميذ أو نتائج، أو حصص انعقدت أو سُجّل فيها حضور؛ فتُؤرشف بدل
  /// ذلك وتبقى سجلاتها. يعيد `false` إن لم توجد المجموعة أو حُذفت من قبل.
  Future<bool> delete(String groupId) async {
    final group =
        await (db.select(db.groups)
              ..where((g) => g.id.equals(groupId) & g.deletedAt.isNull()))
            .getSingleOrNull();
    if (group == null) return false;
    return db.transaction(() async {
      final blockers = await _deleteBlockers(groupId);
      if (blockers.isNotEmpty) {
        throw ValidationException.field(
          fieldGroup,
          'لا يمكن حذف الفوج ${group.number}: ${blockers.join('، ')}. '
          'أرشفه بدل حذفه فتبقى سجلاته.',
        );
      }
      final children = <TableInfo<Table, Object?>>[
        db.groupSlots,
        db.sessions,
        db.groupStudents,
        db.groupFiles,
        db.chatRooms,
        db.sessionRequests,
      ];
      for (final table in children) {
        final rows = await db
            .customSelect(
              'SELECT id FROM "${table.actualTableName}" '
              'WHERE group_id = ? AND deleted_at IS NULL',
              variables: [Variable<String>(groupId)],
            )
            .get();
        for (final row in rows) {
          await writer.softDelete(table, key: {'id': row.read<String>('id')});
        }
      }
      return writer.softDelete(db.groups, key: {'id': groupId});
    });
  }

  /// ما يمنع حذف المجموعة (نصوص عربية)، أو فارغة إن جاز حذفها.
  Future<List<String>> _deleteBlockers(String groupId) async {
    Future<int> count(String sql) async {
      final row = await db
          .customSelect(sql, variables: [Variable<String>(groupId)])
          .getSingle();
      return row.read<int>('c');
    }

    Future<bool> has(String table) async =>
        await count(
          'SELECT COUNT(*) AS c FROM $table '
          'WHERE group_id = ? AND deleted_at IS NULL',
        ) >
        0;

    return [
      if (await has('payments')) 'لها مدفوعات مسجَّلة',
      if (await has('teacher_payouts')) 'لها خلاص أساتذة',
      if (await has('student_credits')) 'لها أرصدة تلاميذ',
      if (await has('grades')) 'لها نتائج مسجَّلة',
      if (await count(
            'SELECT COUNT(*) AS c FROM sessions s '
            'WHERE s.group_id = ? AND s.deleted_at IS NULL AND '
            '(s.closed_at IS NOT NULL OR EXISTS ('
            'SELECT 1 FROM attendance a WHERE a.session_id = s.id '
            'AND a.deleted_at IS NULL))',
          ) >
          0)
        'انعقدت منها حصص أو سُجّل فيها حضور',
    ];
  }

  Future<void> _saveSlot(String groupId, GroupSlotInput slot) async {
    final id = writer.newId();
    await writer.save(
      db.groupSlots,
      GroupSlotsCompanion.insert(
        id: id,
        createdAt: 0,
        updatedAt: 0,
        groupId: groupId,
        weekday: slot.weekday,
        startMinutes: slot.startMinutes,
        endMinutes: slot.endMinutes,
        roomId: Value(slot.roomId),
      ),
      key: {'id': id},
    );
  }

  /// يحذف الحصص القادمة غير المنعقدة وبلا حضور ولا وقت مسجَّل (من الدورة الحالية وما كُتب بعدها) ثم يعيد
  /// توليدها من الجدول الحالي.
  Future<void> _regenerate(GroupRow group, String today) async {
    final stale = await db
        .customSelect(
          'SELECT s.id FROM sessions s WHERE s.group_id = ? '
          'AND s.cycle_number >= ? AND s.date >= ? AND s.deleted_at IS NULL '
          'AND s.closed_at IS NULL AND s.actual_start_minutes IS NULL '
          'AND NOT EXISTS (SELECT 1 FROM attendance a '
          'WHERE a.session_id = s.id AND a.deleted_at IS NULL)',
          variables: [
            Variable<String>(group.id),
            Variable<int>(group.currentCycleNumber),
            Variable<String>(today),
          ],
          readsFrom: {db.sessions, db.attendance},
        )
        .get();
    for (final row in stale) {
      await writer.softDelete(db.sessions, key: {'id': row.read<String>('id')});
    }
    await cycles.renumber(group.id, group.currentCycleNumber);
    await cycles.topUp(group.id, fromDate: today);
  }
}
