import 'package:drift/drift.dart';

import 'people_tables.dart';
import 'sync_columns.dart';

// أقسام المدرسة الخاصة (NEXT_PLAN §4): دراسة يومية كالمدرسة العادية. «السنة الدراسية» في الواجهة هي
// المستوى ([Levels])، والقسم ينتمي لمستوى واحد. كل الجداول هنا تُزامَن (الترحيل 0021 على الخادم)
// وحذفها ناعم فقط.

/// قسم دراسي مثل «1 متوسط – قسم أ».
@DataClassName('SchoolClassRow')
@TableIndex(name: 'idx_school_classes_level', columns: {#levelId})
@TableIndex(name: 'idx_school_classes_updated', columns: {#updatedAt})
class SchoolClasses extends Table with SyncColumns {
  TextColumn get levelId => text().references(Levels, #id)();

  TextColumn get name => text()();

  /// القاعة الافتراضية للقسم.
  TextColumn get roomId => text().nullable().references(Rooms, #id)();

  IntColumn get sortOrder => integer().withDefault(const Constant(0))();

  /// وقت الأرشفة؛ `null` قسم نشط.
  IntColumn get archivedAt => integer().nullable()();

  /// مبلغ الشهر الافتراضي لتلميذ القسم بالدينار (يُقترح عند إضافة فترة رسوم).
  IntColumn get monthlyFee => integer().withDefault(const Constant(0))();

  /// جدول الرسوم المقترح: `monthly` / `trimester` / `yearly`.
  TextColumn get feeSchedule => text().withDefault(const Constant('monthly'))();

  /// حقوق التسجيل لهذا القسم؛ `null` يعني مبلغ إعدادات المدرسة.
  IntColumn get registrationFee => integer().nullable()();

  /// السنة الدراسية مثل `2026-2027` (للعرض والتصفية؛ فارغة لقسم لم تُحدَّد سنته).
  TextColumn get academicYear => text().withDefault(const Constant(''))();
}

/// حصة في البرنامج الأسبوعي للقسم: يوم ووقت ومادة وأستاذ. عدة مواد في اليوم = عدة صفوف.
@DataClassName('ClassPeriodRow')
@TableIndex(name: 'idx_class_periods_class', columns: {#classId, #weekday})
@TableIndex(name: 'idx_class_periods_teacher', columns: {#teacherId, #weekday})
@TableIndex(name: 'idx_class_periods_room', columns: {#roomId, #weekday})
@TableIndex(name: 'idx_class_periods_updated', columns: {#updatedAt})
class ClassPeriods extends Table with SyncColumns {
  TextColumn get classId => text().references(SchoolClasses, #id)();

  /// 1 = الاثنين … 7 = الأحد (ترقيم `DateTime.weekday`). الجمعة والسبت عطلة.
  IntColumn get weekday => integer()();

  IntColumn get startMinutes => integer()();

  IntColumn get endMinutes => integer()();

  TextColumn get subjectId => text().references(Subjects, #id)();

  TextColumn get teacherId => text().references(Teachers, #id)();

  /// قاعة الحصة؛ `null` يعني قاعة القسم الافتراضية.
  TextColumn get roomId => text().nullable().references(Rooms, #id)();
}

/// انتساب تلميذ إلى قسم. التلميذ في قسم نشط واحد فقط (تفرضه الخدمة). الخروج يضع [leftAt] ولا يحذف
/// السطر، فيبقى تاريخ حضوره ورسومه.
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

/// حدوث حصة قسم في تاريخ. معرّفه محسوم من الحصة والتاريخ فيلتقي جهازان على الصف نفسه. المادة والأستاذ
/// والوقت نسخة وقت الحدوث، فلا يتغير التاريخ القديم بتعديل البرنامج.
@DataClassName('ClassSessionRow')
@TableIndex(
  name: 'idx_class_sessions_period',
  columns: {#periodId, #date},
  unique: true,
)
@TableIndex(name: 'idx_class_sessions_class', columns: {#classId, #date})
@TableIndex(name: 'idx_class_sessions_updated', columns: {#updatedAt})
class ClassSessions extends Table with SyncColumns {
  /// خانة البرنامج؛ `null` لحصة تعويضية أو إضافية بلا خانة أسبوعية.
  TextColumn get periodId => text().nullable().references(ClassPeriods, #id)();

  TextColumn get classId => text().references(SchoolClasses, #id)();

  /// `YYYY-MM-DD`.
  TextColumn get date => text()();

  IntColumn get startMinutes => integer()();

  IntColumn get endMinutes => integer()();

  TextColumn get subjectId => text().references(Subjects, #id)();

  TextColumn get teacherId => text().references(Teachers, #id)();

  /// `normal` / `cancelled` / `makeup`.
  TextColumn get status => text().withDefault(const Constant('normal'))();

  /// حضور الأستاذ: `scheduled` / `present` / `late` / `absent` / `excused` / `substitute`.
  TextColumn get teacherStatus =>
      text().withDefault(const Constant('scheduled'))();

  IntColumn get teacherLateMinutes =>
      integer().withDefault(const Constant(0))();

  /// الأستاذ البديل لهذا اليوم.
  TextColumn get substituteTeacherId =>
      text().nullable().references(Teachers, #id)();

  /// وقت اعتماد انعقاد الحصة (أول تسجيل حضور أو يدوياً).
  IntColumn get heldAt => integer().nullable()();

  /// وقت إغلاق الحصة (تغييب من لم يُسجَّل).
  IntColumn get closedAt => integer().nullable()();
}

/// حضور تلميذ في حدوث حصة قسم.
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

  /// `present` / `absent` / `excused`.
  TextColumn get status => text()();

  /// `manual` / `qr` / `auto`.
  TextColumn get method => text().withDefault(const Constant('manual'))();

  /// معرّف من سجّل.
  TextColumn get markedBy => text().withDefault(const Constant(''))();

  /// دقائق التأخر عند المسح بعد مهلة السماح.
  IntColumn get lateMinutes => integer().withDefault(const Constant(0))();
}

/// فترة رسوم دراسة لتلميذ في قسم: من تاريخ إلى تاريخ بمبلغ، ثم دفعات (جزئية ممكنة) عليها.
@DataClassName('ClassFeePeriodRow')
@TableIndex(name: 'idx_class_fee_periods_student', columns: {#studentId})
@TableIndex(name: 'idx_class_fee_periods_class', columns: {#classId})
@TableIndex(name: 'idx_class_fee_periods_updated', columns: {#updatedAt})
class ClassFeePeriods extends Table with SyncColumns {
  TextColumn get classId => text().references(SchoolClasses, #id)();

  TextColumn get studentId => text().references(Students, #id)();

  /// `YYYY-MM-DD` شاملان.
  TextColumn get fromDate => text()();

  TextColumn get toDate => text()();

  /// المبلغ قبل التخفيض بالدينار.
  IntColumn get amount => integer()();

  TextColumn get note => text().withDefault(const Constant(''))();

  /// `none` / `percent` / `fixed` / `exempt` (مثل تخفيض الأفواج).
  TextColumn get discountType => text().withDefault(const Constant('none'))();

  IntColumn get discountValue => integer().withDefault(const Constant(0))();

  /// المستحق بعد التخفيض.
  IntColumn get dueAmount => integer().withDefault(const Constant(0))();
}

/// دفعة على فترة رسوم قسم، بوصل.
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

  /// بادئة الجهاز ثم `C` ورقم متسلسل.
  TextColumn get receiptNumber => text()();

  IntColumn get paidAt => integer()();

  TextColumn get paidBy => text()();

  TextColumn get note => text().withDefault(const Constant(''))();
}

/// قاعدة أجر أستاذ عن حصص الأقسام (NEXT_PLAN §4.11).
@DataClassName('TeacherPayRuleRow')
@TableIndex(
  name: 'idx_teacher_pay_rules_teacher',
  columns: {#teacherId, #validFrom},
)
@TableIndex(name: 'idx_teacher_pay_rules_class', columns: {#classId})
@TableIndex(name: 'idx_teacher_pay_rules_updated', columns: {#updatedAt})
class TeacherPayRules extends Table with SyncColumns {
  TextColumn get teacherId => text().references(Teachers, #id)();

  /// نطاق القاعدة: قسم أو مادة أو كلاهما؛ `null` لكل الأقسام أو المواد.
  TextColumn get classId => text().nullable().references(SchoolClasses, #id)();

  TextColumn get subjectId => text().nullable().references(Subjects, #id)();

  /// نموذج الأجر (`monthlySalary`، `perHour`، `perSession`...).
  TextColumn get model => text()();

  IntColumn get rate => integer().withDefault(const Constant(0))();

  /// `present` أو `enrolled`.
  TextColumn get countBasis => text().withDefault(const Constant('present'))();

  /// شرائح العدد (JSON).
  TextColumn get tiersJson => text().nullable()();

  IntColumn get percent => integer().nullable()();

  IntColumn get baseAmount => integer().withDefault(const Constant(0))();

  IntColumn get absenceDeduction => integer().withDefault(const Constant(0))();

  IntColumn get lateDeductionPerMinute =>
      integer().withDefault(const Constant(0))();

  IntColumn get minPerSession => integer().nullable()();

  IntColumn get maxPerSession => integer().nullable()();

  BoolColumn get weightByHours => boolean().withDefault(const Constant(true))();

  /// `YYYY-MM-DD`.
  TextColumn get validFrom => text()();

  TextColumn get validTo => text().nullable()();

  TextColumn get note => text().withDefault(const Constant(''))();
}

/// ما دفعته المدرسة للأستاذ عن حصص الأقسام، بوصل.
@DataClassName('ClassTeacherPaymentRow')
@TableIndex(
  name: 'idx_class_teacher_payments_teacher',
  columns: {#teacherId, #paidAt},
)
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

  IntColumn get dueBefore => integer().withDefault(const Constant(0))();

  IntColumn get paidAt => integer()();

  TextColumn get paidBy => text()();

  TextColumn get note => text().withDefault(const Constant(''))();

  /// لقطة JSON لما يظهر في الوصل.
  TextColumn get details => text().nullable()();

  /// الشهر المدفوع عنه (`2026-09`) إن كان شهراً بعينه.
  TextColumn get periodKey => text().nullable()();
}

/// ملاحظة من أستاذ لوليّ أمر تلميذ يدرّسه (NEXT_PLAN §4.16). تصل دون موافقة الإدارة، والإدارة تُخفيها
/// بعد الإرسال إن لزم.
@DataClassName('StudentNoteRow')
@TableIndex(
  name: 'idx_student_notes_student',
  columns: {#studentId, #createdAt},
)
@TableIndex(name: 'idx_student_notes_teacher', columns: {#teacherId})
@TableIndex(name: 'idx_student_notes_updated', columns: {#updatedAt})
class StudentNotes extends Table with SyncColumns {
  TextColumn get studentId => text().references(Students, #id)();

  TextColumn get teacherId => text().references(Teachers, #id)();

  TextColumn get groupId => text().nullable()();

  TextColumn get classId => text().nullable()();

  /// `study` / `behavior` / `praise` / `homework` / `other`.
  TextColumn get kind => text().withDefault(const Constant('other'))();

  TextColumn get body => text()();

  /// وقت قراءة الوليّ.
  IntColumn get readAt => integer().nullable()();

  /// وقت إخفاء الإدارة.
  IntColumn get hiddenAt => integer().nullable()();
}
