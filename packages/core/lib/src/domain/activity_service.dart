import 'dart:convert';

import 'package:drift/drift.dart';

import '../data/local/app_database.dart';
import '../data/local/sync_writer.dart';
import 'catalog_service.dart';
import 'photo_processor.dart';

/// نشاطات المدرسة التي يكتبها المدير ويراها الأولياء والزوار. صورة النشاط تُصغَّر وتُحفظ في السجل
/// نفسه فتصل الزائر مع النشاط دون ملف على التخزين.
class ActivityService {
  ActivityService(this.db, this.writer);

  final AppDatabase db;
  final SyncWriter writer;

  static const String fieldTitle = 'title';
  static const String fieldImage = 'image';
  static const int imageSide = 720;
  static const int imageQuality = 65;

  /// أكبر صورة بعد التصغير (الزائر ينزّلها كلها).
  static const int maxImageBytes = 220 * 1024;

  Stream<List<ActivityRow>> watch() =>
      (db.select(db.activities)
            ..where((a) => a.deletedAt.isNull())
            ..orderBy([
              (a) => OrderingTerm.desc(a.createdAt),
              (a) => OrderingTerm.asc(a.id),
            ]))
          .watch();

  /// يصغّر صورة اختارها المدير ويعيدها Base64.
  static Future<String> encodeImage(Uint8List bytes) async {
    Uint8List small;
    try {
      small = await PhotoProcessor.compress(
        bytes,
        maxSide: imageSide,
        quality: imageQuality,
      );
      if (small.length > maxImageBytes) {
        small = await PhotoProcessor.compress(bytes, maxSide: 480, quality: 55);
      }
    } on FormatException catch (e) {
      throw ValidationException.field(fieldImage, e.message);
    }
    return base64Encode(small);
  }

  /// يضيف نشاطاً أو يعدّل [id]. [image] الصورة المرمَّزة كما تُحفظ، و`null` بلا صورة.
  Future<void> save({
    String? id,
    required String title,
    String body = '',
    String? eventDate,
    String? image,
  }) {
    final name = title.trim();
    if (name.isEmpty) {
      throw ValidationException.field(fieldTitle, 'أدخل عنوان النشاط');
    }
    return db.transaction(() async {
      final rowId = id ?? writer.newId();
      final existing = await (db.select(
        db.activities,
      )..where((a) => a.id.equals(rowId))).getSingleOrNull();
      final stamp = writer.now();
      await writer.save(
        db.activities,
        ActivitiesCompanion.insert(
          id: rowId,
          createdAt: existing?.createdAt ?? stamp,
          updatedAt: stamp,
          title: name,
          body: Value(body.trim()),
          eventDate: Value(eventDate),
          image: Value(image),
        ),
        key: {'id': rowId},
      );
    });
  }

  Future<bool> remove(String id) =>
      writer.softDelete(db.activities, key: {'id': id});
}
