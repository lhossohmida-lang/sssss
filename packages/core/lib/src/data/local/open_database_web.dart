import 'dart:io';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:drift/drift.dart';
import 'package:drift/wasm.dart';

import 'app_database.dart';

final Uri _sqlite3 = Uri.parse('sqlite3.wasm');
final Uri _worker = Uri.parse('drift_worker.js');

/// على الهاتف والحاسوب وحدهما؛ في المتصفح [openWebAppDatabase].
AppDatabase openAppDatabase(File file) =>
    throw UnsupportedError('ملف القاعدة لا يوجد في المتصفح');

/// يفتح القاعدة المحلية في المتصفح: SQLite مترجَم إلى WebAssembly (`sqlite3.wasm`) يعمل في عامل
/// خلفي (`drift_worker.js`) ويحفظ في ذاكرة المتصفح الدائمة (OPFS، أو IndexedDB في المتصفحات الأقدم)،
/// فتبقى البيانات بعد الإغلاق ويعمل التطبيق دون إنترنت كما على الهاتف. الملفان بجانب `index.html`.
AppDatabase openWebAppDatabase(String name) => AppDatabase(
  DatabaseConnection.delayed(
    Future(() async {
      final result = await WasmDatabase.open(
        databaseName: name,
        sqlite3Uri: _sqlite3,
        driftWorkerUri: _worker,
      );
      return result.resolvedExecutor;
    }),
  ),
);

/// يحذف من المتصفح كل قاعدة يقبل اسمها [matches] (في OPFS وIndexedDB)، ويعيد عدد ما حُذف وأسماء ما
/// تعذّر حذفه (مفتوحة في لسان آخر مثلاً).
Future<({int deleted, List<String> failures})> deleteBrowserDatabases(
  bool Function(String name) matches,
) async {
  final probe = await WasmDatabase.probe(
    sqlite3Uri: _sqlite3,
    driftWorkerUri: _worker,
  );
  final found = {
    for (final database in probe.existingDatabases)
      if (matches(database.$2)) database,
    for (final name in await _indexedDbNames())
      if (matches(name)) (WebStorageApi.indexedDb, name),
  };
  var deleted = 0;
  final failures = <String>[];
  for (final database in found) {
    try {
      await probe.deleteDatabase(database).timeout(const Duration(seconds: 10));
      deleted++;
    } on Object {
      failures.add(database.$2);
    }
  }
  return (deleted: deleted, failures: failures);
}

/// أسماء قواعد IndexedDB لهذا الموقع؛ فارغة في متصفح لا يعدّدها.
Future<List<String>> _indexedDbNames() async {
  final factory = globalContext.getProperty<JSObject?>('indexedDB'.toJS);
  if (factory == null || !factory.has('databases')) return const [];
  final list = await factory
      .callMethod<JSPromise<JSArray<JSObject>>>('databases'.toJS)
      .toDart;
  return [
    for (final entry in list.toDart)
      ?entry.getProperty<JSString?>('name'.toJS)?.toDart,
  ];
}
