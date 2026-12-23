import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:sqlite3/sqlite3.dart';

import 'read_only_query_exception.dart';

/// ينفّذ [sql] (جملة قراءة واحدة) على اتصال ثانٍ بملف [database]، للقراءة فقط وفي isolate مستقل، ويعيد
/// [maxRows] صفاً على الأكثر.
///
/// بعد [timeout] يُقطع الاستعلام داخل SQLite نفسها، ثم يُرمى [TimeoutException] برسالة عربية: حين يعود
/// الخطأ يكون الاستعلام قد توقف والاتصال في طريقه إلى الإغلاق. وما رفضته القاعدة يُرمى
/// [ReadOnlyQueryException].
///
/// `Isolate.kill` وحده لا يكفي: لا يوقف نداءً جارياً داخل مكتبة أصلية. القطع بـ`sqlite3_interrupt` على
/// مقبض الاتصال من هنا، وهذا آمن من خيط آخر ما دام الاتصال مفتوحاً؛ لذلك لا يغلقه الـisolate إلا بعد أن
/// يأذن له هذا الجانب، ولا يأذن إلا بعد آخر قطع. وإن لم يستجب خلال [_grace] بعد المهلة (دالة واحدة طويلة
/// لا تفحص طلب القطع) عاد الخطأ إلى المستدعي، وأُغلق الاتصال وحده حين تنتهي.
Future<List<Map<String, Object?>>> runReadOnlyQuery(
  File database,
  String sql, {
  required int maxRows,
  Duration timeout = const Duration(seconds: 10),
}) async {
  final events = ReceivePort('read-only query');
  final done = Completer<List<Map<String, Object?>>>();
  int? handle;
  SendPort? release;
  var expired = false;
  Timer? interrupts;
  Timer? grace;

  void interrupt() {
    final address = handle;
    if (address == null || release == null) return;
    sqlite3
        .fromPointer(Pointer<Void>.fromAddress(address), borrowed: true)
        .interrupt();
  }

  /// ينهي الانتظار ويأذن بإغلاق الاتصال؛ لا قطع بعده.
  void finish(void Function() complete) {
    interrupts?.cancel();
    grace?.cancel();
    final port = release;
    release = null;
    port?.send(null);
    events.close();
    if (!done.isCompleted) complete();
  }

  void fail(Object error) => finish(
    () => done.completeError(
      expired
          ? TimeoutException(readOnlyQueryTimeoutMessage(timeout), timeout)
          : error,
    ),
  );

  events.listen((event) {
    switch (event) {
      case _Opened(:final address, :final closePort):
        handle = address;
        release = closePort;
        if (expired) interrupt();
      case _Rows(:final rows):
        // نتيجة وصلت مع انتهاء المهلة تُقبل: الاستعلام اكتمل.
        finish(() => done.complete(rows));
      case _Failed(:final message):
        fail(ReadOnlyQueryException(message));
      default:
        // خطأ غير ملتقط أو خروج الـisolate قبل أن يجيب (ذاكرة لا تكفي مثلاً).
        fail(const ReadOnlyQueryException('توقف الاستعلام قبل أن يكتمل'));
    }
  });

  final clock = Timer(timeout, () {
    expired = true;
    interrupt();
    // قطع يسبق بدء الجملة لا يوقفها، فيتكرر حتى يجيب الـisolate.
    interrupts = Timer.periodic(
      const Duration(milliseconds: 50),
      (_) => interrupt(),
    );
    grace = Timer(
      _grace,
      () => fail(const ReadOnlyQueryException('لم يتوقف الاستعلام')),
    );
  });
  try {
    await Isolate.spawn(
      _run,
      _Request(
        path: database.path,
        sql: sql,
        maxRows: maxRows,
        events: events.sendPort,
      ),
      onError: events.sendPort,
      onExit: events.sendPort,
      debugName: 'read-only query',
    );
    return await done.future;
  } finally {
    clock.cancel();
    interrupts?.cancel();
    grace?.cancel();
    events.close();
  }
}

/// أقصى انتظار لتوقف الاستعلام بعد أول طلب قطع.
const Duration _grace = Duration(seconds: 3);

class _Request {
  const _Request({
    required this.path,
    required this.sql,
    required this.maxRows,
    required this.events,
  });

  final String path;
  final String sql;
  final int maxRows;
  final SendPort events;
}

class _Opened {
  const _Opened(this.address, this.closePort);

  final int address;
  final SendPort closePort;
}

class _Rows {
  const _Rows(this.rows);

  final List<Map<String, Object?>> rows;
}

class _Failed {
  const _Failed(this.message);

  final String message;
}

Future<void> _run(_Request request) async {
  final Database database;
  try {
    database = sqlite3.open(request.path, mode: OpenMode.readOnly);
  } on SqliteException catch (e) {
    request.events.send(_Failed(e.message));
    return;
  }
  final closePort = ReceivePort();
  request.events.send(_Opened(database.handle.address, closePort.sendPort));
  try {
    request.events.send(_Rows(_select(database, request)));
  } on SqliteException catch (e) {
    request.events.send(_Failed(e.message));
  } on Object catch (e) {
    request.events.send(_Failed('$e'));
  }
  // المقبض عند الجانب الآخر: لا إغلاق قبل إذنه (ينهي `first` المنفذ نفسه).
  await closePort.first;
  database.close();
}

List<Map<String, Object?>> _select(Database database, _Request request) {
  database.execute('PRAGMA query_only = ON');
  database.execute('PRAGMA busy_timeout = 2000');
  final statement = database.prepare(request.sql, checkNoTail: true);
  try {
    final rows = <Map<String, Object?>>[];
    // صفاً صفاً: لا يُقرأ من القاعدة أكثر من الحد مهما كبرت النتيجة.
    final cursor = statement.selectCursor(const []);
    while (rows.length < request.maxRows && cursor.moveNext()) {
      rows.add({...cursor.current});
    }
    return rows;
  } finally {
    statement.close();
  }
}
