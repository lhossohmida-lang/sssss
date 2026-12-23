import 'package:drift/drift.dart';

import 'tables/class_tables.dart';
import 'tables/event_tables.dart';
import 'tables/finance_tables.dart';
import 'tables/messaging_tables.dart';
import 'tables/people_tables.dart';
import 'tables/system_tables.dart';
import 'tables/teaching_tables.dart';

part 'app_database.g.dart';

/// القاعدة المحلية (SQLite). كل شاشة تقرأ منها أولاً ولا تنتظر الشبكة.
@DriftDatabase(
  tables: [
    Settings,
    Levels,
    TransportLines,
    Parents,
    Students,
    GuardianStudents,
    Activities,
    JoinRequests,
    Contacts,
    Subjects,
    Rooms,
    Teachers,
    TeacherSubjects,
    Workers,
    Groups,
    GroupSlots,
    GroupStudents,
    WaitingLists,
    WaitingEntries,
    Sessions,
    SessionGuests,
    Attendance,
    TeacherAttendance,
    WorkerAttendance,
    SessionRequests,
    Payments,
    StudentCredits,
    RegistrationFees,
    TeacherPayouts,
    TeacherPayments,
    StaffDebts,
    ExpenseCategories,
    Expenses,
    SmsQueue,
    SmsTemplates,
    ChatRooms,
    ChatMembers,
    ChatMessages,
    Grades,
    GroupFiles,
    Notifications,
    UserAccounts,
    AuditLog,
    UndoEntries,
    DeletedRecords,
    Outbox,
    SyncState,
    DeviceSession,
    LocalCredentials,
    DeviceInfo,
    UploadQueue,
    PendingAccounts,
    SchoolClasses,
    ClassPeriods,
    ClassStudents,
    ClassSessions,
    ClassAttendance,
    ClassFeePeriods,
    ClassFeePayments,
    TeacherPayRules,
    ClassTeacherPayments,
    StudentNotes,
    SchoolEvents,
    EventParticipants,
    EventPayments,
    EventExpenses,
  ],
)
class AppDatabase extends _$AppDatabase {
  AppDatabase(super.executor);

  @override
  int get schemaVersion => 17;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (m) => m.createAll(),
    onUpgrade: (m, from, to) async {
      // 2: بيانات الجهاز المحلية (بادئة الوصولات).
      if (from < 2) await m.createTable(deviceInfo);
      // 3: ربط رسائل الأحداث بمصدرها لمنع التكرار وإلغاء المؤجل منها.
      if (from < 3) {
        await m.addColumn(smsQueue, smsQueue.eventKey);
        await m.createIndex(idxSmsQueueEventKey);
      }
      // 4: ديون صاحب المدرسة لأساتذته وعماله وتسديدها.
      if (from < 4) {
        await m.createTable(staffDebts);
        await m.createIndex(idxStaffDebtsStaff);
        await m.createIndex(idxStaffDebtsDate);
        await m.createIndex(idxStaffDebtsUpdated);
      }
      // 5: سعر الشهر لكل فوج. الفوج القائم يأخذ سعر مادته ومبلغ أستاذه الحاليين فتصير لكل فوج قيمتاه
      // (ما يقرؤه الخادم بالترحيل 0010 نفسه، فتتفق الأجهزة دون مزامنة).
      if (from < 5) {
        await m.addColumn(groups, groups.monthlyPrice);
        await customStatement(
          'UPDATE groups SET monthly_price = COALESCE((SELECT s.monthly_price '
          'FROM subjects s WHERE s.id = groups.subject_id), 0) '
          'WHERE monthly_price = 0',
        );
        await customStatement(
          'UPDATE groups SET rate_per_student = (SELECT t.rate_per_student '
          'FROM teachers t WHERE t.id = groups.teacher_id) '
          'WHERE rate_per_student IS NULL',
        );
      }
      // 6: الأفواج المنتظِرة وحصص المراجعة، وما يأخذه الأستاذ عن كل تلميذ، والتلاميذ لمرة واحدة وضيوف
      // الحصص، ودليل الهواتف (الترحيل 0011 على الخادم).
      if (from < 6) {
        await m.addColumn(groups, groups.waitingTarget);
        await m.addColumn(groups, groups.startAlertedAt);
        await m.addColumn(groups, groups.isReview);
        await m.addColumn(groupStudents, groupStudents.teacherAmount);
        await m.addColumn(students, students.singleUse);
        await m.createTable(sessionGuests);
        await m.createIndex(idxSessionGuestsPair);
        await m.createIndex(idxSessionGuestsTicket);
        await m.createIndex(idxSessionGuestsStudent);
        await m.createIndex(idxSessionGuestsUpdated);
        await m.createTable(contacts);
        await m.createIndex(idxContactsPhone);
        await m.createIndex(idxContactsName);
        await m.createIndex(idxContactsUpdated);
      }
      // 7: السنة الدراسية لرقم في دليل الهواتف (الترحيل 0012 على الخادم). لمن كان على 6 فقط: من كان على
      // أقدم أُنشئ له جدول `contacts` أعلاه بتعريفه الحالي وفيه العمود أصلاً.
      if (from == 6) {
        await m.addColumn(contacts, contacts.levelId);
      }
      // 8: كل دخول وخروج للعامل في اليوم (الترحيل 0013 على الخادم).
      if (from < 8 && to >= 8) {
        await m.addColumn(workerAttendance, workerAttendance.punches);
      }
      // 9: حسابات الدخول التي أُنشئت دون إنترنت وتنتظر الخادم (محلي فقط).
      if (from < 9) await m.createTable(pendingAccounts);
      // 10: دفعات الأستاذ عن الفوج بوصولها (R12، الترحيل 0014 على الخادم).
      if (from < 10) {
        // createTable ينشئ فهارس الجدول أيضاً.
        await m.createTable(teacherPayments);
      }
      // 11: سجل التراجع المحلي، وحذف ناعم لإعدادات المدرسة.
      if (from < 11) {
        await m.createTable(undoEntries);
        final settingsColumns = await customSelect(
          'PRAGMA table_info(settings)',
        ).get();
        if (!settingsColumns.any(
          (row) => row.read<String>('name') == 'deleted_at',
        )) {
          await m.addColumn(settings, settings.deletedAt);
        }
      }
      // 12: الحضور في فوج آخر (R25)، وتاريخ بدء الدفعة (R24)، وتفاصيل وصل الأستاذ (R22)، والحذف
      // النهائي (R27)، ورقم الهاتف لم يعد فريداً (R29). (الترحيل 0016 على الخادم.) إضافات فقط: لا يُمسّ
      // أي سجل قائم.
      if (from < 12 && to >= 12) {
        await m.addColumn(attendance, attendance.attendedGroupId);
        await m.addColumn(payments, payments.startDate);
        // من كان على أقدم من 10 أُنشئ له الجدول أعلاه بتعريفه الحالي وفيه العمود.
        if (from >= 10) {
          await m.addColumn(teacherPayments, teacherPayments.details);
        }
        await m.createTable(deletedRecords);
        await m.createIndex(idxDeletedRecordsTarget);
        await m.createIndex(idxDeletedRecordsUpdated);
        await customStatement('DROP INDEX IF EXISTS idx_parents_phone');
        await m.createIndex(idxParentsPhone);
      }
      // 13: حساب الوليّ وأبناؤه، والنشاطات، وطلبات التسجيل. (الترحيل 0018 على الخادم.) إضافات فقط.
      if (from < 13 && to >= 13) {
        await m.addColumn(parents, parents.isGuardian);
        await m.createTable(guardianStudents);
        await m.createTable(activities);
        await m.createTable(joinRequests);
        for (final index in [
          idxGuardianStudentsGuardian,
          idxGuardianStudentsStudent,
          idxGuardianStudentsUpdated,
          idxActivitiesUpdated,
          idxJoinRequestsStatus,
          idxJoinRequestsParent,
          idxJoinRequestsUpdated,
        ]) {
          await m.createIndex(index);
        }
      }
      // 14: أقسام المدرسة الخاصة (الترحيل 0021 على الخادم). جداول جديدة فقط: لا يُمسّ أي جدول أو
      // سجل قائم.
      if (from < 14 && to >= 14) {
        for (final table in <TableInfo<Table, Object?>>[
          schoolClasses,
          classPeriods,
          classStudents,
          classSessions,
          classAttendance,
          classFeePeriods,
          classFeePayments,
          teacherPayRules,
          classTeacherPayments,
          studentNotes,
        ]) {
          await m.createTable(table);
        }
        // `createTable` لا ينشئ فهارس الجدول؛ وما وُجد منها (ترقية أُعيدت) يبقى.
        for (final index in [
          idxSchoolClassesLevel,
          idxSchoolClassesUpdated,
          idxClassPeriodsClass,
          idxClassPeriodsTeacher,
          idxClassPeriodsRoom,
          idxClassPeriodsUpdated,
          idxClassStudentsPair,
          idxClassStudentsStudent,
          idxClassStudentsUpdated,
          idxClassSessionsPeriod,
          idxClassSessionsClass,
          idxClassSessionsUpdated,
          idxClassAttendancePair,
          idxClassAttendanceStudent,
          idxClassAttendanceUpdated,
          idxClassFeePeriodsStudent,
          idxClassFeePeriodsClass,
          idxClassFeePeriodsUpdated,
          idxClassFeePaymentsFee,
          idxClassFeePaymentsStudent,
          idxClassFeePaymentsReceipt,
          idxClassFeePaymentsUpdated,
          idxTeacherPayRulesTeacher,
          idxTeacherPayRulesClass,
          idxTeacherPayRulesUpdated,
          idxClassTeacherPaymentsTeacher,
          idxClassTeacherPaymentsReceipt,
          idxClassTeacherPaymentsUpdated,
          idxStudentNotesStudent,
          idxStudentNotesTeacher,
          idxStudentNotesUpdated,
        ]) {
          final exists = await customSelect(
            "SELECT 1 FROM sqlite_master WHERE type = 'index' AND name = ?",
            variables: [Variable.withString(index.entityName)],
          ).get();
          if (exists.isEmpty) await m.createIndex(index);
        }
      }
      // 15: الفعاليات (الترحيل 0023 على الخادم). جداول جديدة فقط.
      if (from < 15 && to >= 15) {
        for (final table in <TableInfo<Table, Object?>>[
          schoolEvents,
          eventParticipants,
          eventPayments,
          eventExpenses,
        ]) {
          await m.createTable(table);
        }
        for (final index in [
          idxSchoolEventsDate,
          idxSchoolEventsUpdated,
          idxEventParticipantsPair,
          idxEventParticipantsStudent,
          idxEventParticipantsStatus,
          idxEventParticipantsUpdated,
          idxEventPaymentsEvent,
          idxEventPaymentsParticipant,
          idxEventPaymentsStudent,
          idxEventPaymentsReceipt,
          idxEventPaymentsUpdated,
          idxEventExpensesEvent,
          idxEventExpensesUpdated,
        ]) {
          final exists = await customSelect(
            "SELECT 1 FROM sqlite_master WHERE type = 'index' AND name = ?",
            variables: [Variable.withString(index.entityName)],
          ).get();
          if (exists.isEmpty) await m.createIndex(index);
        }
      }
      // 16: خلاص الأستاذ بالساعة في الأفواج (الترحيل 0024 على الخادم).
      if (from < 16 && to >= 16) {
        final columns = {
          for (final row in await customSelect(
            "SELECT name FROM pragma_table_info('groups')",
          ).get())
            row.read<String>('name'),
        };
        if (!columns.contains('pay_model')) {
          await m.addColumn(groups, groups.payModel);
        }
        if (!columns.contains('hourly_rate')) {
          await m.addColumn(groups, groups.hourlyRate);
        }
      }
      // 17: وقت بداية الحصة ونهايتها الفعليان (الترحيل 0025 على الخادم).
      if (from < 17 && to >= 17) {
        final columns = {
          for (final row in await customSelect(
            "SELECT name FROM pragma_table_info('sessions')",
          ).get())
            row.read<String>('name'),
        };
        if (!columns.contains('actual_start_minutes')) {
          await m.addColumn(sessions, sessions.actualStartMinutes);
        }
        if (!columns.contains('actual_end_minutes')) {
          await m.addColumn(sessions, sessions.actualEndMinutes);
        }
        // صفّ وصل من الخادم قبل هذه الترقية خُزّن بلا الأعمدة الجديدة (ومنها أعمدة 16)، ولا يعود ما لم
        // يتغيّر: يُسحب الجدولان من أولهما مرة واحدة.
        await customStatement(
          "DELETE FROM sync_state WHERE target_table IN ('sessions', 'groups')",
        );
      }
    },
    beforeOpen: (details) async {
      await customStatement('PRAGMA foreign_keys = ON');
    },
  );
}
