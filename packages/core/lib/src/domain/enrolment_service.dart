import 'package:drift/drift.dart';

import '../data/local/app_database.dart';
import '../data/local/sync_writer.dart';
import 'catalog_service.dart';
import 'cycle_service.dart';
import 'dues_service.dart';
import 'enums.dart';
import 'existing_students.dart';
import 'group_price.dart';
import 'money.dart';
import 'pricing.dart';
import 'stable_id.dart';
import 'waiting_group_service.dart';
import 'waiting_service.dart';

/// مجموعة تُعرض للاختيار عند التسجيل: أستاذها وعدد تلاميذها.
class GroupOption {
  const GroupOption({
    required this.group,
    required this.teacherName,
    required this.studentCount,
  });

  final GroupRow group;
  final String teacherName;
  final int studentCount;

  String get id => group.id;

  /// الاسم الظاهر، مثل «المجموعة 2 · الأستاذ كمال».
  String get label => 'الفوج ${group.number} · $teacherName';
}

/// انتساب التلاميذ إلى المجموعات وقوائم الانتظار.
class EnrolmentService {
  EnrolmentService(this.db, this.writer, this.dues, this.cycles);

  final AppDatabase db;
  final SyncWriter writer;
  final DuesService dues;
  final CycleService cycles;

  late final WaitingService _waiting = WaitingService(db, writer);
  late final WaitingGroupService _waitingGroups = WaitingGroupService(
    db,
    writer,
  );

  static const String fieldPrice = 'price';
  static const String fieldDiscount = 'discount';
  static const String fieldGroup = 'group';
  static const String fieldTeacherAmount = 'teacher_amount';

  /// أخطاء السعر والتخفيض: اسم الحقل ← الرسالة. فارغة إن كانا سليمين.
  static Map<String, String> priceErrors({
    required int price,
    required DiscountType discountType,
    required int discountValue,
  }) {
    final errors = <String, String>{};
    if (price < 0) {
      errors[fieldPrice] = 'السعر لا يكون سالباً';
    } else if (price % 10 != 0) {
      errors[fieldPrice] = 'السعر من مضاعفات 10 دج';
    }
    switch (discountType) {
      case DiscountType.none || DiscountType.exempt:
        break;
      case DiscountType.percent:
        if (discountValue < 1 || discountValue > 100) {
          errors[fieldDiscount] = 'النسبة من 1 إلى 100';
        }
      case DiscountType.fixed:
        if (discountValue < 10 || discountValue % 10 != 0) {
          errors[fieldDiscount] = 'مبلغ التخفيض من مضاعفات 10 دج';
        } else if (discountValue > price) {
          errors[fieldDiscount] = 'التخفيض أكبر من السعر';
        }
    }
    return errors;
  }

  /// المجموعات النشطة لمادة، مرتبة برقمها.
  Future<List<GroupOption>> groupsForSubject(String subjectId) async {
    final rows = await db
        .customSelect(
          'SELECT g.*, t.name AS teacher_name, '
          '(SELECT COUNT(*) FROM group_students gs WHERE gs.group_id = g.id '
          'AND gs.deleted_at IS NULL AND gs.left_at IS NULL) AS student_count '
          'FROM groups g JOIN teachers t ON t.id = g.teacher_id '
          'WHERE g.subject_id = ? AND g.deleted_at IS NULL '
          'AND g.archived_at IS NULL ORDER BY g.number',
          variables: [Variable<String>(subjectId)],
          readsFrom: {db.groups, db.teachers, db.groupStudents},
        )
        .get();
    return [
      for (final row in rows)
        GroupOption(
          group: db.groups.map(row.data),
          teacherName: row.read<String>('teacher_name'),
          studentCount: row.read<int>('student_count'),
        ),
    ];
  }

  /// أساتذة المادة الأحياء، مرتبين بالاسم.
  Future<List<TeacherRow>> teachersOfSubject(String subjectId) async {
    final rows = await db
        .customSelect(
          'SELECT t.* FROM teachers t '
          'JOIN teacher_subjects ts ON ts.teacher_id = t.id '
          'WHERE ts.subject_id = ? AND ts.deleted_at IS NULL '
          'AND t.deleted_at IS NULL ORDER BY t.name',
          variables: [Variable<String>(subjectId)],
          readsFrom: {db.teachers, db.teacherSubjects},
        )
        .get();
    return [for (final row in rows) db.teachers.map(row.data)];
  }

  /// أخطاء مبلغ الأستاذ لتلميذ: من مضاعفات 10، ولا يزيد عن نصيبه في الفوج [groupRate].
  static Map<String, String> teacherAmountErrors({
    required int? teacherAmount,
    required int groupRate,
  }) {
    if (teacherAmount == null) return const {};
    if (teacherAmount < 0 || teacherAmount % 10 != 0) {
      return {fieldTeacherAmount: 'مبلغ الأستاذ من مضاعفات 10 دج'};
    }
    if (teacherAmount > groupRate) {
      return {
        fieldTeacherAmount:
            'مبلغ الأستاذ لا يزيد عن نصيبه في الفوج (${Money.format(groupRate)})',
      };
    }
    return const {};
  }

  /// أخطاء مبلغ الأستاذ لتلميذ بتخفيضه: يُطلب المبلغ إن اختار المدير «مبلغاً أحدده»، وإلا يُفحص ما
  /// يأخذه الأستاذ ([teacherAmountErrors]). تُفحص قبل أي كتابة فلا يُنشأ حساب لاستمارة مرفوضة.
  static Map<String, String> bearerErrors({
    required DiscountBearer bearer,
    required int? customTeacherAmount,
    required int? teacherAmount,
    required int groupRate,
  }) {
    if (bearer == DiscountBearer.custom && customTeacherAmount == null) {
      return {fieldTeacherAmount: 'أدخل ما يأخذه الأستاذ عن هذا التلميذ'};
    }
    // الأستاذ يعطي المدرسة نصيبها من حقه: ما يأخذه قد يكون سالباً.
    if (bearer == DiscountBearer.teacherFull) {
      return const {};
    }
    return teacherAmountErrors(
      teacherAmount: teacherAmount,
      groupRate: groupRate,
    );
  }

  /// نصيب الأستاذ عن كل تلميذ في [group]: مبلغ الفوج الذي عُيِّن عند إنشائه، وإلا مبلغ أستاذه.
  Future<int> groupRate(GroupRow group) async {
    final own = group.ratePerStudent;
    if (own != null) return own;
    final teacher = await (db.select(
      db.teachers,
    )..where((t) => t.id.equals(group.teacherId))).getSingleOrNull();
    return teacher?.ratePerStudent ?? 0;
  }

  /// ينسب التلميذ إلى المجموعة بسعرها وتخفيضه.
  ///
  /// - [bearer] من يتحمل التخفيض أو الإعفاء: **المدرسة** (الأصل): الأستاذ يأخذ نصيبه كاملاً من مالها،
  ///   أو **الأستاذ**: يُخصم التخفيض من نصيبه (وللإعفاء الكامل لا يأخذ شيئاً، أي تأخذ المدرسة من حقه)،
  ///   أو **مبلغ** [customTeacherAmount] يحدده المدير. يُعيَّن عند الانتساب فقط ويُحفظ مع التلميذ.
  ///
  /// - السعر هو سعر شهر الفوج الذي عُيِّن عند إنشائه (انظر [GroupPrice])؛ لا تُدخله الشاشات من جديد.
  ///   [monthlyPrice] تجاوز برمجي قديم لا تستعمله الواجهات.
  /// - دورة الالتحاق هي الدورة الحالية، وأول حصة له هي التالية لما انعقد
  ///   منها، فيُنشأ رصيد الحصص الفائتة (إجابة 49) إن التحق في منتصفها.
  /// - من غادر ثم عاد يُعاد انتسابه بنفس السجل.
  /// - يُزال من قائمة انتظار مادة المجموعة إن كان فيها.
  ///
  /// يرمي [ValidationException] إن كان منتسباً أصلاً، أو المجموعة مؤرشفة، أو
  /// السعر والتخفيض غير صالحين.
  Future<GroupStudentRow> enrol({
    required String studentId,
    required String groupId,
    int? monthlyPrice,
    DiscountType discountType = DiscountType.none,
    int discountValue = 0,
    DiscountBearer bearer = DiscountBearer.school,
    int? customTeacherAmount,
    int? firstSession,
  }) {
    return db.transaction(() async {
      final group = await _openGroup(groupId);
      final price = monthlyPrice ?? await GroupPrice.of(db, group);
      final errors = priceErrors(
        price: price,
        discountType: discountType,
        discountValue: discountValue,
      );
      final rate = await groupRate(group);
      final teacherAmount = Pricing.teacherAmountFor(
        bearer,
        rate: rate,
        price: price,
        net: Pricing.netPrice(
          price: price,
          discountType: discountType,
          discountValue: discountValue,
        ),
        custom: customTeacherAmount,
      );
      errors.addAll(
        bearerErrors(
          bearer: bearer,
          customTeacherAmount: customTeacherAmount,
          teacherAmount: teacherAmount,
          groupRate: rate,
        ),
      );
      if (errors.isNotEmpty) throw ValidationException(errors);
      final existing =
          await (db.select(db.groupStudents)..where(
                (e) =>
                    e.groupId.equals(groupId) & e.studentId.equals(studentId),
              ))
              .getSingleOrNull();
      if (existing != null && _isMember(existing)) {
        throw ValidationException.field(fieldGroup, _alreadyMember);
      }
      final id = await _saveEnrolment(
        group,
        studentId,
        existing: existing,
        price: price,
        start: await _firstSession(group, firstSession),
        discountType: discountType,
        discountValue: discountValue,
        teacherAmount: teacherAmount == rate ? null : teacherAmount,
      );
      await dues.createMidJoinCredit(studentId: studentId, groupId: groupId);
      await _leaveWaiting({studentId}, group.subjectId);
      // فوج منتظِر بلغ عدد تلاميذه المطلوب: يُنبَّه المدير ليحدد تاريخ أول حصة.
      await _waitingGroups.checkReady(groupId);
      return (db.select(
        db.groupStudents,
      )..where((e) => e.id.equals(id))).getSingle();
    });
  }

  /// ينسب [studentIds] إلى الفوج بسعره دون تخفيض، مهما كثروا، في معاملة وعملية تراجع واحدة.
  ///
  /// ما لا يختلف بينهم (الفوج وسعره وما انعقد من دورته ومن فيه الآن) يُقرأ مرة واحدة لا لكل تلميذ. من
  /// تعذّرت إضافته لا يوقف الباقين: يأتي في [ExistingStudentsResult.skipped] بسببه. ما عدا ذلك كما في
  /// [enrol]: رصيد من التحق في منتصف الدورة، والخروج من قائمة الانتظار، وتنبيه الفوج المنتظِر إن اكتمل.
  Future<ExistingStudentsResult> enrolAll({
    required String groupId,
    required Iterable<String> studentIds,
    int? firstSession,
  }) async {
    final wanted = studentIds.toSet();
    final group = await _openGroup(groupId);
    return writer.runUndoGroup(
      'إضافة تلاميذ إلى الفوج ${group.number}',
      () => db.transaction(() async {
        final price = await GroupPrice.of(db, group);
        final errors = priceErrors(
          price: price,
          discountType: DiscountType.none,
          discountValue: 0,
        );
        final rate = await groupRate(group);
        errors.addAll(
          teacherAmountErrors(teacherAmount: rate, groupRate: rate),
        );
        if (errors.isNotEmpty) throw ValidationException(errors);
        final start = await _firstSession(group, firstSession);
        final known = await liveStudents(db, wanted);
        // من في الفوج الآن، ومن غادره أو حُذف منه (يعود بسطره نفسه).
        final enrolled = {
          for (final row in await (db.select(
            db.groupStudents,
          )..where((e) => e.groupId.equals(groupId))).get())
            row.studentId: row,
        };
        final added = <String>[];
        final skipped = <String, String>{};
        for (final id in wanted) {
          final existing = enrolled[id];
          if (!known.containsKey(id)) {
            skipped[id] = missingStudentReason;
          } else if (existing != null && _isMember(existing)) {
            skipped[id] = _alreadyMember;
          } else {
            await _saveEnrolment(
              group,
              id,
              existing: existing,
              price: price,
              start: start,
            );
            added.add(id);
          }
        }
        if (added.isEmpty) {
          return ExistingStudentsResult(added: added, skipped: skipped);
        }
        await dues.createMidJoinCredits(groupId: groupId, studentIds: added);
        await _leaveWaiting(added.toSet(), group.subjectId);
        await _waitingGroups.checkReady(groupId);
        return ExistingStudentsResult(added: added, skipped: skipped);
      }),
    );
  }

  static const String _alreadyMember = 'التلميذ منتسب إلى هذا الفوج';

  /// هل هو في الفوج الآن (لم يغادره ولم يُحذف منه)؟
  static bool _isMember(GroupStudentRow row) =>
      row.deletedAt == null && row.leftAt == null;

  /// الفوج الذي يقبل تلاميذ (حيّ غير مؤرشف)، أو يرمي [ValidationException].
  Future<GroupRow> _openGroup(String groupId) async {
    final group = await (db.select(
      db.groups,
    )..where((g) => g.id.equals(groupId))).getSingleOrNull();
    if (group == null || group.deletedAt != null || group.archivedAt != null) {
      throw ValidationException.field(fieldGroup, 'الفوج غير متاح');
    }
    return group;
  }

  /// أول حصة للملتحق الآن: ما اختاره المدير (يبدأ من الحصة 3 مثلاً)، وإلا التالية لما انعقد. ما قبلها من
  /// حصص الدورة رصيد يُخصم من الدورة التالية (يظهر فيها مدفوعاً مقدَّماً).
  Future<int> _firstSession(GroupRow group, int? chosen) async {
    if (chosen != null) return chosen.clamp(1, group.sessionsPerCycle);
    final held = await cycles.countedSessions(
      group.id,
      group.currentCycleNumber,
      closedOnly: true,
    );
    return held + 1 > group.sessionsPerCycle
        ? group.sessionsPerCycle
        : held + 1;
  }

  /// يكتب سطر الانتساب ويعيد معرّفه. من غادر ثم عاد ([existing]) يُعاد بالسطر نفسه. [teacherAmount]
  /// الفارغ نصيب الفوج كاملاً.
  Future<String> _saveEnrolment(
    GroupRow group,
    String studentId, {
    required GroupStudentRow? existing,
    required int price,
    required int start,
    DiscountType discountType = DiscountType.none,
    int discountValue = 0,
    int? teacherAmount,
  }) async {
    final id = existing?.id ?? StableId.groupStudent(group.id, studentId);
    final stamp = writer.now();
    await writer.save(
      db.groupStudents,
      GroupStudentsCompanion.insert(
        id: id,
        createdAt: stamp,
        updatedAt: stamp,
        groupId: group.id,
        studentId: studentId,
        joinedAt: stamp,
        joinedAtCycleNumber: Value(group.currentCycleNumber),
        joinedAtSessionNumber: Value(start),
        monthlyPrice: price,
        discountType: Value(discountType.code),
        discountValue: Value(
          discountType == DiscountType.none ||
                  discountType == DiscountType.exempt
              ? 0
              : discountValue,
        ),
        teacherAmount: Value(teacherAmount),
        leftAt: const Value(null),
        deletedAt: const Value(null),
      ),
      key: {'id': id},
    );
    return id;
  }

  /// يغيّر شروط انتساب قائم: التخفيض ومن يتحمّله (منها التلميذ المجاني بأنواعه الثلاثة).
  Future<void> updateTerms({
    required String studentId,
    required String groupId,
    required DiscountType discountType,
    int discountValue = 0,
    DiscountBearer bearer = DiscountBearer.school,
    int? customTeacherAmount,
  }) {
    return db.transaction(() async {
      final id = StableId.groupStudent(groupId, studentId);
      final row =
          await (db.select(db.groupStudents)
                ..where((e) => e.id.equals(id) & e.deletedAt.isNull()))
              .getSingleOrNull();
      final group = await (db.select(
        db.groups,
      )..where((g) => g.id.equals(groupId))).getSingleOrNull();
      if (row == null || group == null) {
        throw ValidationException.field(fieldGroup, 'الانتساب غير موجود');
      }
      final price = row.monthlyPrice;
      final errors = priceErrors(
        price: price,
        discountType: discountType,
        discountValue: discountValue,
      );
      final rate = await groupRate(group);
      final teacherAmount = Pricing.teacherAmountFor(
        bearer,
        rate: rate,
        price: price,
        net: Pricing.netPrice(
          price: price,
          discountType: discountType,
          discountValue: discountValue,
        ),
        custom: customTeacherAmount,
      );
      errors.addAll(
        bearerErrors(
          bearer: bearer,
          customTeacherAmount: customTeacherAmount,
          teacherAmount: teacherAmount,
          groupRate: rate,
        ),
      );
      if (errors.isNotEmpty) throw ValidationException(errors);
      await writer.patch(
        db.groupStudents,
        key: {'id': id},
        values: {
          'discount_type': discountType.code,
          'discount_value':
              discountType == DiscountType.none ||
                  discountType == DiscountType.exempt
              ? 0
              : discountValue,
          'teacher_amount': teacherAmount == rate ? null : teacherAmount,
        },
      );
    });
  }

  /// يضيف التلميذ إلى قائمة انتظار المادة في مستواه (تُنشأ القائمة إن لم
  /// توجد). يعيد معرّف القائمة. من كان فيها أصلاً لا يتكرر.
  Future<String> addToWaiting({
    required String studentId,
    required String subjectId,
    String? levelId,
    String? preferredTeacherId,
  }) {
    return db.transaction(() async {
      final listId = StableId.waitingList(subjectId, levelId);
      final list = await (db.select(
        db.waitingLists,
      )..where((l) => l.id.equals(listId))).getSingleOrNull();
      final stamp = writer.now();
      if (list == null || list.deletedAt != null) {
        await writer.save(
          db.waitingLists,
          WaitingListsCompanion.insert(
            id: listId,
            createdAt: stamp,
            updatedAt: stamp,
            subjectId: subjectId,
            levelId: Value(levelId),
            preferredTeacherId: Value(preferredTeacherId),
            deletedAt: const Value(null),
          ),
          key: {'id': listId},
        );
      } else if (list.preferredTeacherId == null &&
          preferredTeacherId != null) {
        await writer.patch(
          db.waitingLists,
          key: {'id': listId},
          values: {'preferred_teacher_id': preferredTeacherId},
        );
      }
      final entryId = StableId.waitingEntry(listId, studentId);
      final entry = await (db.select(
        db.waitingEntries,
      )..where((e) => e.id.equals(entryId))).getSingleOrNull();
      if (entry == null || entry.deletedAt != null) {
        await writer.save(
          db.waitingEntries,
          WaitingEntriesCompanion.insert(
            id: entryId,
            createdAt: stamp,
            updatedAt: stamp,
            waitingListId: listId,
            studentId: studentId,
            addedAt: stamp,
            deletedAt: const Value(null),
          ),
          key: {'id': entryId},
        );
      }
      await _waiting.checkThreshold(listId);
      return listId;
    });
  }

  /// يزيل [studentIds] من قوائم انتظار المادة (بعد انتسابهم إلى مجموعة فيها).
  Future<void> _leaveWaiting(Set<String> studentIds, String subjectId) async {
    final only = studentIds.length == 1 ? studentIds.single : null;
    final rows = await db
        .customSelect(
          'SELECT e.id, e.student_id, e.waiting_list_id FROM waiting_entries e '
          'JOIN waiting_lists l ON l.id = e.waiting_list_id '
          'WHERE ${only == null ? '' : 'e.student_id = ? AND '}'
          'e.deleted_at IS NULL AND ('
          'l.subject_id = ? OR l.subject_id IN ('
          // قائمة انتظار المادة العامة التي تحمل اسم مادة الفوج (فوج سنة خاصة من مادة عامة).
          'SELECT g.id FROM subjects g JOIN subjects sp ON sp.name = g.name '
          'WHERE sp.id = ? AND sp.level_id IS NOT NULL AND g.level_id IS NULL '
          'AND g.deleted_at IS NULL))',
          variables: [
            if (only != null) Variable<String>(only),
            Variable<String>(subjectId),
            Variable<String>(subjectId),
          ],
          readsFrom: {db.waitingEntries, db.waitingLists, db.subjects},
        )
        .get();
    final lists = <String>{};
    for (final row in rows) {
      if (!studentIds.contains(row.read<String>('student_id'))) continue;
      await writer.softDelete(
        db.waitingEntries,
        key: {'id': row.read<String>('id')},
      );
      lists.add(row.read<String>('waiting_list_id'));
    }
    for (final listId in lists) {
      await _waiting.checkThreshold(listId);
    }
  }
}
