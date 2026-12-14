import 'package:drift/drift.dart';

import 'people_tables.dart';
import 'sync_columns.dart';

// «الفعاليات» (NEXT_PLAN §2): رحلات وخرجات وحفلات للتلاميذ. الفعالية هي المجموعة نفسها: قائمة
// مشاركين واحدة بحقوقها ودفعاتها ومصاريفها. كل الجداول هنا تُزامَن (الترحيل 0022 على الخادم)،
// ومالها دفتر مستقل لا يُكتب في `payments` ولا في `expenses`. الحذف ناعم فقط.

/// فعالية للتلاميذ (رحلة، خرجة، حفل...).
@DataClassName('SchoolEventRow')
@TableIndex(name: 'idx_school_events_date', columns: {#startDate})
@TableIndex(name: 'idx_school_events_updated', columns: {#updatedAt})
class SchoolEvents extends Table with SyncColumns {
  TextColumn get title => text()();

  TextColumn get description => text().withDefault(const Constant(''))();

  /// صورة الفعالية Base64 (بنفس ضغط صور النشاطات)؛ `null` بلا صورة.
  TextColumn get image => text().nullable()();

  /// يوم الفعالية `YYYY-MM-DD`.
  TextColumn get startDate => text()();

  /// آخر يوم لفعالية تمتد أياماً؛ `null` ليوم واحد.
  TextColumn get endDate => text().nullable()();

  /// ساعة الانطلاق بالدقائق من منتصف الليل؛ `null` غير محددة.
  IntColumn get startMinutes => integer().nullable()();

  TextColumn get location => text().withDefault(const Constant(''))();

  /// حقوق الفعالية على كل مشارك بالدينار.
  IntColumn get fee => integer()();

  /// عدد الأماكن؛ `null` بلا حد.
  IntColumn get capacity => integer().nullable()();

  /// مهلة الدفع للتسجيل المؤقت بالساعات (1–720)، يحددها المدير عند الإنشاء.
  IntColumn get holdHours => integer().withDefault(const Constant(48))();

  /// آخر يوم يقبل التسجيل المؤقت من تطبيق التلميذ؛ `null` حتى يوم الفعالية.
  TextColumn get registrationDeadline => text().nullable()();

  /// مصفوفة JSON لمعرّفات المستويات المعنية؛ `null` لكل المستويات.
  TextColumn get levelIds => text().nullable()();

  /// منشورة للأولياء: تظهر في تطبيق التلميذ ويُقبل فيها التسجيل المؤقت.
  BoolColumn get published => boolean().withDefault(const Constant(false))();

  /// `open` / `closed` / `finished` / `cancelled`.
  TextColumn get status => text().withDefault(const Constant('open'))();

  TextColumn get createdBy => text()();
}

/// تلميذ في مجموعة فعالية. معرّفه محسوم (`StableId.eventParticipant`) فيلتقي سجل المدير وسجل
/// الوليّ على صف واحد.
@DataClassName('EventParticipantRow')
@TableIndex(
  name: 'idx_event_participants_pair',
  columns: {#eventId, #studentId},
  unique: true,
)
@TableIndex(name: 'idx_event_participants_student', columns: {#studentId})
@TableIndex(name: 'idx_event_participants_status', columns: {#eventId, #status})
@TableIndex(name: 'idx_event_participants_updated', columns: {#updatedAt})
class EventParticipants extends Table with SyncColumns {
  TextColumn get eventId => text().references(SchoolEvents, #id)();

  TextColumn get studentId => text().references(Students, #id)();

  /// `pending` (تسجيل مؤقت) / `confirmed` / `cancelled` / `expired`.
  TextColumn get status => text()();

  /// `admin` / `parent`.
  TextColumn get source => text()();

  /// حساب الوليّ الذي سجّل مؤقتاً؛ `null` لتسجيل الإدارة.
  TextColumn get requestedBy => text().nullable()();

  /// نهاية مهلة الدفع (ميلي ثانية UTC) لتسجيل مؤقت؛ `null` لغيره.
  IntColumn get expiresAt => integer().nullable()();

  /// الحقوق على هذا المشارك (تُنسخ من الفعالية وتقبل التخفيض أو الإعفاء).
  IntColumn get feeDue => integer()();

  /// عدد مرات التسجيل المؤقت من تطبيق التلميذ (لا يتجاوز 2).
  IntColumn get holdCount => integer().withDefault(const Constant(0))();

  TextColumn get note => text().withDefault(const Constant(''))();

  IntColumn get confirmedAt => integer().nullable()();

  /// وقت الإلغاء أو انتهاء المهلة.
  IntColumn get endedAt => integer().nullable()();
}

/// دفعة من حقوق فعالية بوصل مرقّم.
@DataClassName('EventPaymentRow')
@TableIndex(name: 'idx_event_payments_event', columns: {#eventId})
@TableIndex(name: 'idx_event_payments_participant', columns: {#participantId})
@TableIndex(name: 'idx_event_payments_student', columns: {#studentId})
@TableIndex(
  name: 'idx_event_payments_receipt',
  columns: {#receiptNumber},
  unique: true,
)
@TableIndex(name: 'idx_event_payments_updated', columns: {#updatedAt})
class EventPayments extends Table with SyncColumns {
  TextColumn get eventId => text().references(SchoolEvents, #id)();

  TextColumn get participantId => text().references(EventParticipants, #id)();

  TextColumn get studentId => text().references(Students, #id)();

  IntColumn get amount => integer()();

  TextColumn get receiptNumber => text()();

  IntColumn get paidAt => integer()();

  TextColumn get paidBy => text()();

  TextColumn get note => text().withDefault(const Constant(''))();
}

/// مصروف فعالية (نقل، تذاكر، أكل...) بملاحظة إلزامية.
@DataClassName('EventExpenseRow')
@TableIndex(name: 'idx_event_expenses_event', columns: {#eventId, #date})
@TableIndex(name: 'idx_event_expenses_updated', columns: {#updatedAt})
class EventExpenses extends Table with SyncColumns {
  TextColumn get eventId => text().references(SchoolEvents, #id)();

  IntColumn get amount => integer()();

  /// يوم المصروف `YYYY-MM-DD`.
  TextColumn get date => text()();

  TextColumn get note => text()();

  TextColumn get createdBy => text()();
}
