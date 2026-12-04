import 'package:drift/drift.dart';

import '../data/local/app_database.dart';
import '../data/local/sync_writer.dart';
import 'account_service.dart';
import 'catalog_service.dart';
import 'enums.dart';
import 'person_names.dart';
import 'phone.dart';
import 'stable_id.dart';

/// حساب وليّ: صفّه، وحساب دخوله (`null` ما دام ينتظر الاتصال)، وأبناؤه.
class GuardianItem {
  const GuardianItem({
    required this.parent,
    required this.account,
    required this.children,
  });

  final ParentRow parent;
  final UserAccountRow? account;
  final List<StudentRow> children;

  String get id => parent.id;
}

/// حسابات الأولياء المستقلة: للوليّ دخوله الخاص، والمدير يختار أبناءه. حسابات التلاميذ لا تتغيّر.
/// لا يُربط ابن تلقائياً برقم الهاتف (يشترك فيه غير الإخوة): يُقترح فقط.
class GuardianService {
  GuardianService(this.db, this.writer, this.accounts);

  final AppDatabase db;
  final SyncWriter writer;
  final AccountService accounts;

  Stream<List<GuardianItem>> watch() => db
      .customSelect(
        'SELECT 1',
        readsFrom: {
          db.parents,
          db.guardianStudents,
          db.students,
          db.userAccounts,
        },
      )
      .watch()
      .asyncMap((_) => list());

  Future<List<GuardianItem>> list() async {
    final parents =
        await (db.select(db.parents)
              ..where((p) => p.deletedAt.isNull() & p.isGuardian.equals(true))
              ..orderBy([
                (p) => OrderingTerm.asc(p.name),
                (p) => OrderingTerm.asc(p.id),
              ]))
            .get();
    return [
      for (final parent in parents)
        GuardianItem(
          parent: parent,
          account:
              await (db.select(db.userAccounts)
                    ..where(
                      (a) =>
                          a.entityId.equals(parent.id) & a.deletedAt.isNull(),
                    )
                    ..limit(1))
                  .getSingleOrNull(),
          children: await childrenOf(parent.id),
        ),
    ];
  }

  /// أبناء الوليّ المربوطون الأحياء.
  Future<List<StudentRow>> childrenOf(String guardianId) async {
    final rows = await db
        .customSelect(
          'SELECT s.* FROM students s JOIN guardian_students l '
          'ON l.student_id = s.id AND l.deleted_at IS NULL '
          'WHERE l.guardian_id = ? AND s.deleted_at IS NULL '
          'ORDER BY s.first_name, s.last_name, s.id',
          variables: [Variable<String>(guardianId)],
          readsFrom: {db.students, db.guardianStudents},
        )
        .get();
    return [for (final row in rows) db.students.map(row.data)];
  }

  /// تلاميذ يمكن ربطهم: كل الأحياء عدا تذاكر المرة الواحدة، ومن هاتف وليّه [phone] أولاً.
  Future<List<StudentRow>> candidates(String phone) async {
    final normalized = PhoneNumbers.normalize(phone);
    final students =
        await (db.select(db.students)
              ..where((s) => s.deletedAt.isNull() & s.singleUse.equals(false))
              ..orderBy([
                (s) => OrderingTerm.asc(s.firstName),
                (s) => OrderingTerm.asc(s.lastName),
                (s) => OrderingTerm.asc(s.id),
              ]))
            .get();
    bool samePhone(StudentRow s) =>
        normalized.isNotEmpty && s.parentPhone == normalized;
    return [
      ...students.where(samePhone),
      ...students.where((s) => !samePhone(s)),
    ];
  }

  static String _name(String raw) {
    final name = raw.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (PersonNames.fold(name).isEmpty) {
      throw ValidationException.field(
        AccountService.fieldName,
        'أدخل اسم الوليّ',
      );
    }
    return name;
  }

  Future<void> _checkName(String name, {String? guardianId}) async {
    final taken = await PersonNames.problem(db, name, personId: guardianId);
    if (taken != null) {
      throw ValidationException.field(AccountService.fieldName, taken);
    }
  }

  /// ينشئ حساب وليّ ويربط [studentIds] به. اسم الدخول اسمه فلا يتكرر مع غيره.
  Future<ProvisionedAccount> create({
    required String name,
    required String phone,
    Set<String> studentIds = const {},
  }) async {
    final trimmed = _name(name);
    AccountService.checkPhone(phone);
    await _checkName(trimmed);
    final id = writer.newId();
    final account = await accounts.create(
      role: UserRole.parent,
      entityId: id,
      displayName: trimmed,
      phone: phone,
    );
    await db.transaction(() async {
      await accounts.saveParent(
        id: id,
        phone: phone,
        name: trimmed,
        account: account,
      );
      await writer.patch(
        db.parents,
        key: {'id': id},
        values: {'is_guardian': 1},
      );
      await setChildren(id, studentIds);
    });
    return account;
  }

  /// يعدّل اسم الوليّ (واسم دخوله يتبعه) وهاتفه.
  Future<void> update(
    String guardianId, {
    required String name,
    required String phone,
  }) async {
    final trimmed = _name(name);
    AccountService.checkPhone(phone);
    await db.transaction(() async {
      await _checkName(trimmed, guardianId: guardianId);
      await accounts.rename(guardianId, trimmed);
      await writer.patch(
        db.parents,
        key: {'id': guardianId},
        values: {'name': trimmed, 'phone': PhoneNumbers.normalize(phone)},
      );
    });
  }

  /// يجعل أبناء الوليّ [studentIds] بالضبط: يربط الجدد ويفكّ من أُزيل.
  Future<void> setChildren(String guardianId, Set<String> studentIds) {
    return db.transaction(() async {
      final links = await (db.select(
        db.guardianStudents,
      )..where((l) => l.guardianId.equals(guardianId))).get();
      final live = {
        for (final l in links)
          if (l.deletedAt == null) l.studentId: l.id,
      };
      for (final entry in live.entries) {
        if (!studentIds.contains(entry.key)) {
          await writer.softDelete(
            db.guardianStudents,
            key: {'id': entry.value},
          );
        }
      }
      for (final studentId in studentIds) {
        if (live.containsKey(studentId)) continue;
        final id = StableId.guardianStudent(guardianId, studentId);
        final stamp = writer.now();
        await writer.save(
          db.guardianStudents,
          GuardianStudentsCompanion.insert(
            id: id,
            createdAt: stamp,
            updatedAt: stamp,
            guardianId: guardianId,
            studentId: studentId,
            deletedAt: const Value(null),
          ),
          key: {'id': id},
        );
      }
    });
  }

  /// يحذف حساب الوليّ: يُعطَّل دخوله ويُفكّ ربط أبنائه. بيانات الأبناء لا تُمس.
  Future<void> remove(String guardianId) {
    return db.transaction(() async {
      await setChildren(guardianId, const {});
      await accounts.release(guardianId);
      await writer.softDelete(db.parents, key: {'id': guardianId});
    });
  }
}
