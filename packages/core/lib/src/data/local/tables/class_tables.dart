import 'package:drift/drift.dart';

import 'people_tables.dart';
import 'sync_columns.dart';
import 'teaching_tables.dart';

/// قسم في المدرسة الخاصة («1 متوسط – قسم أ»): ينتمي لمستوى دراسي واحد ويحمل رسومه الشهرية.
@DataClassName('SchoolClassRow')
@TableIndex(name: 'idx_school_classes_level', columns: {#levelId})
@TableIndex(name: 'idx_school_classes_updated', columns: {#updatedAt})
class SchoolClasses extends Table with SyncColumns {
  /// المستوى = «السنة الدراسية» (جدول `levels` القائم).
  TextColumn get levelId => text().references(Levels, #id)();

  TextColumn get name => text()();

  /// القاعة الافتراضية للقسم.
  TextColumn get roomId => text().nullable().references(Rooms, #id)();

  IntColumn get sortOrder => integer().withDefault(const Constant(0))();

  /// وقت الأرشفة؛ `null` يعني أن القسم نشط.
  IntColumn get archivedAt => integer().nullable()();

  /// رسوم الدراسة لكل فترة بالدينار (يُقترح عند توليد الفترات).
  IntColumn get monthlyFee => integer().withDefault(const Constant(0))();

  /// جدول الفترات: `monthly` أو `trimester` أو `yearly`.
  TextColumn get feeSchedule => text().withDefault(const Constant('monthly'))();

  /// حقوق تسجيل خاصة بالقسم؛ `null` تعني إعداد المدرسة العام.
  IntColumn get registrationFee => integer().nullable()();

  /// السنة الدراسية النصية، مثل `2026-2027`.
  TextColumn get academicYear => text().withDefault(const Constant(''))();
}

/// حصة في البرنامج الأسبوعي للقسم: يوم ووقت ومادة وأستاذ (وقاعة اختيارية).
@DataClassName('ClassPeriodRow')
@TableIndex(name: 'idx_class_periods_class', columns: {#classId, #weekday})
@TableIndex(name: 'idx_class_periods_teacher', columns: {#teacherId, #weekday})
@TableIndex(name: 'idx_class_periods_room', columns: {#roomId, #weekday})
@TableIndex(name: 'idx_class_periods_updated', columns: {#updatedAt})
class ClassPeriods extends Table with SyncColumns {
  TextColumn get classId => text().references(SchoolClasses, #id)();

  /// 1 = الاثنين … 7 = الأحد (ترقيم `DateTime.weekday`)؛ الجمعة والسبت عطلة.
  IntColumn get weekday => integer()();

  IntColumn get startMinutes => integer()();

  IntColumn get endMinutes => integer()();

  TextColumn get subjectId => text().references(Subjects, #id)();

  TextColumn get teacherId => text().references(Teachers, #id)();

  TextColumn get roomId => text().nullable().references(Rooms, #id)();
}

/// انتساب تلميذ إلى قسم (قسم نشط واحد للتلميذ، تفرضه الخدمة).
@DataClassName('ClassStudentRow')
@TableIndex(
  name: 'idx_class_students_pair',
  columns: {#classId, #studentId},
  unique: true,
)
@TableIndex(name: 'idx_class_students_student', columns: {#studentId})
@TableIndex(name: 'idx_class_students_updated', columns: {#updatedAt})
class ClassStudents extends Table with SyncColumns {
  TextColumn get classId => text().references(SchoolClasses, #id)();

  TextColumn get studentId => text().references(Students, #id)();

  IntColumn get joinedAt => integer()();

  IntColumn get leftAt => integer().nullable()();
}

/// حدوث حصة قسم في تاريخ بعينه. المعرّف حتمي (`StableId.classSession`) فيلتقي الجهازان على الصف نفسه.
@DataClassName('ClassSessionRow')
@TableIndex(
  name: 'idx_class_sessions_period_date',
  columns: {#periodId, #date},
  unique: true,
)
@TableIndex(name: 'idx_class_sessions_class_date', columns: {#classId, #date})
@TableIndex(name: 'idx_class_sessions_updated', columns: {#updatedAt})
class ClassSessions extends Table with SyncColumns {
  /// `null` لحصة تعويضية أو إضافية بلا خانة أسبوعية.
  TextColumn get periodId => text().nullable().references(ClassPeriods, #id)();

  TextColumn get classId => text().references(SchoolClasses, #id)();

  /// `YYYY-MM-DD`.
  TextColumn get date => text()();

  IntColumn get startMinutes => integer()();

  IntColumn get endMinutes => integer()();

  TextColumn get subjectId => text().references(Subjects, #id)();

  /// الأستاذ وقت الحدوث (نسخة، فلا يتغير التاريخ القديم بتعديل البرنامج).
  TextColumn get teacherId => text().references(Teachers, #id)();

  /// `normal` أو `cancelled` أو `makeup`.
  TextColumn get status => text().withDefault(const Constant('normal'))();

  /// حضور الأستاذ: `scheduled` أو `present` أو `late` أو `absent` أو `excused` أو `substitute`.
  TextColumn get teacherStatus =>
      text().withDefault(const Constant('scheduled'))();

  IntColumn get teacherLateMinutes =>
      integer().withDefault(const Constant(0))();

  TextColumn get substituteTeacherId =>
      text().nullable().references(Teachers, #id)();

  /// وقت اعتماد انعقاد الحصة؛ `null` لم تُعتمد بعد.
  IntColumn get heldAt => integer().nullable()();

  /// وقت إغلاق الحصة (تغييب من لم يُسجَّل)؛ `null` مفتوحة.
  IntColumn get closedAt => integer().nullable()();
}

/// حضور تلميذ في حصة قسم.
@DataClassName('ClassAttendanceRow')
@TableIndex(
  name: 'idx_class_attendance_pair',
  columns: {#sessionId, #studentId},
  unique: true,
)
@TableIndex(
  name: 'idx_class_attendance_student',
  columns: {#studentId, #status},
)
@TableIndex(name: 'idx_class_attendance_updated', columns: {#updatedAt})
class ClassAttendance extends Table with SyncColumns {
  TextColumn get sessionId => text().references(ClassSessions, #id)();

  TextColumn get studentId => text().references(Students, #id)();

  /// `present` أو `absent` أو `excused`.
  TextColumn get status => text()();

  /// `manual` أو `qr` أو `auto`.
  TextColumn get method => text().withDefault(const Constant('manual'))();

  TextColumn get markedBy => text().withDefault(const Constant(''))();

  /// دقائق التأخر عن بداية الحصة (0 = في الوقت).
  IntColumn get lateMinutes => integer().withDefault(const Constant(0))();
}

/// فترة رسوم لتلميذ في قسم: من تاريخ إلى تاريخ بمبلغ، وعليها دفعات.
@DataClassName('ClassFeePeriodRow')
@TableIndex(name: 'idx_class_fee_periods_student', columns: {#studentId})
@TableIndex(name: 'idx_class_fee_periods_class', columns: {#classId})
@TableIndex(name: 'idx_class_fee_periods_updated', columns: {#updatedAt})
class ClassFeePeriods extends Table with SyncColumns {
  TextColumn get classId => text().references(SchoolClasses, #id)();

  TextColumn get studentId => text().references(Students, #id)();

  TextColumn get fromDate => text()();

  TextColumn get toDate => text()();

  /// المبلغ قبل التخفيض.
  IntColumn get amount => integer()();

  /// `none` أو `percent` أو `fixed` أو `exempt`.
  TextColumn get discountType => text().withDefault(const Constant('none'))();

  IntColumn get discountValue => integer().withDefault(const Constant(0))();

  /// المستحق بعد التخفيض (هو ما يُدفع).
  IntColumn get dueAmount => integer().withDefault(const Constant(0))();

  TextColumn get note => text().withDefault(const Constant(''))();
}

/// دفعة على فترة رسوم قسم، بوصل مرقَّم.
@DataClassName('ClassFeePaymentRow')
@TableIndex(name: 'idx_class_fee_payments_fee', columns: {#feeId})
@TableIndex(name: 'idx_class_fee_payments_student', columns: {#studentId})
@TableIndex(
  name: 'idx_class_fee_payments_receipt',
  columns: {#receiptNumber},
  unique: true,
)
@TableIndex(name: 'idx_class_fee_payments_updated', columns: {#updatedAt})
class ClassFeePayments extends Table with SyncColumns {
  TextColumn get feeId => text().references(ClassFeePeriods, #id)();

  TextColumn get studentId => text().references(Students, #id)();

  IntColumn get amount => integer()();

  TextColumn get receiptNumber => text()();

  IntColumn get paidAt => integer()();

  TextColumn get paidBy => text()();

  TextColumn get note => text().withDefault(const Constant(''))();
}

/// قاعدة أجر أستاذ في الأقسام (راتب/بالساعة/بالحصة/على التلميذ/شرائح/نسبة…).
@DataClassName('TeacherPayRuleRow')
@TableIndex(
  name: 'idx_teacher_pay_rules_teacher',
  columns: {#teacherId, #validFrom},
)
@TableIndex(name: 'idx_teacher_pay_rules_class', columns: {#classId})
@TableIndex(name: 'idx_teacher_pay_rules_updated', columns: {#updatedAt})
class TeacherPayRules extends Table with SyncColumns {
  TextColumn get teacherId => text().references(Teachers, #id)();

  /// نطاق القاعدة: قسم و/أو مادة؛ `null` يعني الكل.
  TextColumn get classId => text().nullable().references(SchoolClasses, #id)();

  TextColumn get subjectId => text().nullable().references(Subjects, #id)();

  /// `monthlySalary` أو `perHour` أو `perSession` أو `perStudentPerSession` أو `perSessionByCount`
  /// أو `perStudentPerMonth` أو `percentOfFees`.
  TextColumn get model => text()();

  IntColumn get rate => integer().withDefault(const Constant(0))();

  /// أساس عدد التلاميذ: `present` أو `enrolled`.
  TextColumn get countBasis => text().withDefault(const Constant('present'))();

  /// شرائح `perSessionByCount` (JSON).
  TextColumn get tiersJson => text().nullable()();

  IntColumn get percent => integer().nullable()();

  IntColumn get baseAmount => integer().withDefault(const Constant(0))();

  IntColumn get absenceDeduction =>
      integer().withDefault(const Constant(0))();

  IntColumn get lateDeductionPerMinute =>
      integer().withDefault(const Constant(0))();

  IntColumn get minPerSession => integer().nullable()();

  IntColumn get maxPerSession => integer().nullable()();

  BoolColumn get weightByHours => boolean().withDefault(const Constant(true))();

  /// `YYYY-MM-DD`: تسري القاعدة من هذا التاريخ.
  TextColumn get validFrom => text()();

  TextColumn get validTo => text().nullable()();

  TextColumn get note => text().withDefault(const Constant(''))();
}

/// دفعة لأستاذ عن عمله في الأقسام، بوصل مرقَّم (`{prefix}-K00001`).
@DataClassName('ClassTeacherPaymentRow')
@TableIndex(name: 'idx_class_teacher_payments_teacher', columns: {#teacherId})
@TableIndex(
  name: 'idx_class_teacher_payments_receipt',
  columns: {#receiptNumber},
  unique: true,
)
@TableIndex(name: 'idx_class_teacher_payments_updated', columns: {#updatedAt})
class ClassTeacherPayments extends Table with SyncColumns {
  TextColumn get teacherId => text().references(Teachers, #id)();

  IntColumn get amount => integer()();

  TextColumn get receiptNumber => text()();

  /// الباقي له قبل هذه الدفعة.
  IntColumn get dueBefore => integer().withDefault(const Constant(0))();

  IntColumn get paidAt => integer()();

  TextColumn get paidBy => text()();

  TextColumn get note => text().withDefault(const Constant(''))();

  /// لقطة JSON بالبنود وقت الدفع.
  TextColumn get details => text().withDefault(const Constant(''))();

  /// `2026-09` إن دُفع عن شهر بعينه.
  TextColumn get periodKey => text().nullable()();
}

/// ملاحظة من الأستاذ لولي أمر تلميذ يدرّسه؛ تصل فوراً بلا موافقة، والإدارة تراقب بعد الإرسال.
@DataClassName('StudentNoteRow')
@TableIndex(name: 'idx_student_notes_student', columns: {#studentId, #createdAt})
@TableIndex(name: 'idx_student_notes_teacher', columns: {#teacherId})
@TableIndex(name: 'idx_student_notes_updated', columns: {#updatedAt})
class StudentNotes extends Table with SyncColumns {
  TextColumn get studentId => text().references(Students, #id)();

  TextColumn get teacherId => text().references(Teachers, #id)();

  TextColumn get groupId => text().nullable().references(Groups, #id)();

  TextColumn get classId => text().nullable().references(SchoolClasses, #id)();

  /// `study` أو `behavior` أو `praise` أو `homework` أو `other`.
  TextColumn get kind => text()();

  /// حتى 500 حرف.
  TextColumn get body => text()();

  /// وقت قراءة الولي؛ `null` لم تُقرأ.
  IntColumn get readAt => integer().nullable()();

  /// وقت إخفاء الإدارة لها؛ `null` ظاهرة.
  IntColumn get hiddenAt => integer().nullable()();
}
