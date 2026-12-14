import 'package:drift/drift.dart';

import '../data/local/app_database.dart';
import '../data/local/sync_writer.dart';
import 'catalog_service.dart';
import 'date_key.dart';

/// مصاريف الفعالية (NEXT_PLAN §2.4): مبلغ وتاريخ وملاحظة إلزامية. دفتر مستقل عن مصاريف المدرسة.
class EventExpenseService {
  EventExpenseService(this.db, this.writer);

  final AppDatabase db;
  final SyncWriter writer;

  static const String fieldAmount = 'amount';
  static const String fieldDate = 'date';
  static const String fieldNote = 'note';
  static const int minNote = 2;
  static const int maxNote = 300;

  /// مصاريف الفعالية، الأحدث أولاً.
  Stream<List<EventExpenseRow>> watch(String eventId) =>
      (db.select(db.eventExpenses)
            ..where((x) => x.eventId.equals(eventId) & x.deletedAt.isNull())
            ..orderBy([
              (x) => OrderingTerm.desc(x.date),
              (x) => OrderingTerm.desc(x.createdAt),
              (x) => OrderingTerm.asc(x.id),
            ]))
          .watch();

  /// يضيف مصروفاً ويعيد معرّفه.
  Future<String> add({
    required String eventId,
    required int amount,
    required String date,
    required String note,
  }) async {
    final text = _validate(amount, date, note);
    final id = writer.newId();
    await writer.runUndoGroup('مصروف فعالية', () async {
      await writer.save(
        db.eventExpenses,
        EventExpensesCompanion.insert(
          id: id,
          createdAt: 0,
          updatedAt: 0,
          eventId: eventId,
          amount: amount,
          date: date,
          note: text,
          createdBy: writer.actor().userId,
        ),
        key: {'id': id},
      );
    });
    return id;
  }

  /// يعدّل مصروفاً.
  Future<void> update(
    String id, {
    required int amount,
    required String date,
    required String note,
  }) async {
    final text = _validate(amount, date, note);
    await writer.runUndoGroup('تعديل مصروف فعالية', () async {
      final changed = await writer.patch(
        db.eventExpenses,
        key: {'id': id},
        values: {'amount': amount, 'date': date, 'note': text},
      );
      if (!changed) {
        throw ValidationException.field(fieldNote, 'المصروف غير موجود');
      }
    });
  }

  /// يحذف مصروفاً (حذفاً ناعماً).
  Future<void> remove(String id) async {
    await writer.runUndoGroup('حذف مصروف فعالية', () async {
      await writer.softDelete(db.eventExpenses, key: {'id': id});
    });
  }

  String _validate(int amount, String date, String note) {
    final errors = <String, String>{};
    if (amount <= 0) errors[fieldAmount] = 'اكتب مبلغ المصروف';
    try {
      if (DateKey.of(DateKey.parse(date)) != date) {
        errors[fieldDate] = 'اختر تاريخ المصروف';
      }
    } on FormatException {
      errors[fieldDate] = 'اختر تاريخ المصروف';
    }
    final text = note.trim();
    if (text.length < minNote) {
      errors[fieldNote] = 'اكتب ملاحظة تشرح المصروف';
    } else if (text.length > maxNote) {
      errors[fieldNote] = 'الملاحظة أطول من $maxNote حرف';
    }
    if (errors.isNotEmpty) throw ValidationException(errors);
    return text;
  }
}
