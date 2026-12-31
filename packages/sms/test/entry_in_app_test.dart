import 'package:drift/drift.dart' hide isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:school_core/school_core.dart';
import 'package:school_sms/school_sms.dart';

/// «دخل» في تطبيق الوليّ بدل SMS: لمن وصلت علامة هاتفه وحده، وكل شك يعيد الرسالة.
void main() {
  late AppDatabase db;
  late DateTime now;
  late List<String> sent;
  var user = 'owner';

  SyncWriter writer() => SyncWriter(
    db,
    actor: () => Actor(userId: user, userName: user),
    clock: () => now.millisecondsSinceEpoch,
  );
  SmsQueueService queue() =>
      SmsQueueService(db, writer(), sendGap: Duration.zero, now: () => now);

  Future<void> account(String id, UserRole role, {String? entity}) => db
      .into(db.userAccounts)
      .insert(
        UserAccountsCompanion.insert(
          id: id,
          createdAt: 1,
          updatedAt: 1,
          email: '$id@school.local',
          role: role.code,
          entityId: Value(entity),
        ),
      );

  Future<void> parent(String id, String phone, {bool? guardian}) async {
    await db
        .into(db.parents)
        .insert(
          ParentsCompanion.insert(
            id: id,
            createdAt: 1,
            updatedAt: 1,
            phone: phone,
            email: '$id@school.local',
            isGuardian: Value(guardian),
          ),
        );
    await account('acc-$id', UserRole.parent, entity: id);
  }

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    now = DateTime(2026, 12, 7, 8);
    sent = [];
    user = 'owner';
    await account('owner', UserRole.owner);
    await account('worker', UserRole.worker);
    await parent('mother', '0550123401', guardian: true);
    await parent('student', '0550123402');
  });
  tearDown(() => db.close());

  var events = 0;
  Future<SmsQueueRow> enter(int number) async {
    final row = await queue().enqueue(
      phone: '055012340$number',
      message: 'مدرسة: دخل الابن',
      kind: SmsTemplateKeys.attendancePresent,
    );
    await writer().patch(
      db.smsQueue,
      key: {'id': row.id},
      values: {'event_key': 'student_entry:session${++events}:child'},
    );
    return row;
  }

  Future<SmsProcessResult> next() =>
      queue().processNext((m) async => sent.add(m.phone));
  Future<List<NotificationRow>> notices() => db.select(db.notifications).get();

  /// وصل ما كُتب إلى الخادم.
  Future<void> upload() => db.delete(db.outbox).go();

  /// تطبيق الوليّ على هاتف تصله الإشعارات فُتح الآن.
  Future<void> parentOpensApp() async {
    await EntryNotices(db, writer()).acknowledge(await notices());
    await upload();
  }

  Future<String?> reason(SmsQueueRow row) async => (await (db.select(
    db.smsQueue,
  )..where((r) => r.id.equals(row.id))).getSingle()).lastError;

  /// أول دخول برسالة، ثم فُتح التطبيق ووصلت علامته.
  Future<void> known() async {
    await enter(1);
    await next();
    await upload();
    await parentOpensApp();
    sent.clear();
  }

  test('أول مرة: رسالة وإشعار معاً، ثم الإشعار وحده', () async {
    await enter(1);
    expect((await next()).kind, SmsProcessKind.sent);
    final notice = (await notices()).single;
    expect(notice.userId, 'acc-mother');
    expect(notice.senderId, 'owner');
    expect(notice.body, 'مدرسة: دخل الابن');
    await parentOpensApp();

    now = now.add(const Duration(days: 1));
    final second = await enter(1);
    final waiting = await next();
    expect(waiting.kind, SmsProcessKind.deferred, reason: 'لم يُرفع بعد');
    expect(waiting.scheduledAt, now.add(EntryNotices.uploadWait));
    await upload();
    expect((await next()).kind, SmsProcessKind.empty);
    expect(await reason(second), EntryNotices.toldInAppMessage);
    expect(sent, ['+213550123401'], reason: 'الأولى وحدها');
    expect(await notices(), hasLength(2));
  });

  test('الهاتف بلا إنترنت: الرسالة تخرج بعد دقيقتين', () async {
    await known();
    now = now.add(const Duration(days: 1));
    await enter(1);
    expect((await next()).kind, SmsProcessKind.deferred);
    now = now.add(EntryNotices.uploadWait);
    expect((await next()).kind, SmsProcessKind.sent);
  });

  test('لم يُفتح التطبيق أكثر من أسبوع: ترجع الرسالة', () async {
    await known();
    now = now.add(const Duration(days: 9));
    await enter(1);
    await next();
    expect(sent, hasLength(1));
  });

  test('من يقرأ في الموقع ولا يصله إشعار: تبقى له الرسالة', () async {
    await enter(1);
    await next();
    now = now.add(const Duration(minutes: 3));
    await writer().patch(
      db.notifications,
      key: {'id': (await notices()).single.id},
      values: {'read_at': now.millisecondsSinceEpoch},
    );
    await upload();
    sent.clear();
    await enter(1);
    await next();
    expect(sent, hasLength(1));
  });

  test('الغياب SMS دائماً، والمدير يوقف الإشعار', () async {
    await known();
    await queue().enqueue(
      phone: '0550123401',
      message: 'غاب',
      kind: SmsTemplateKeys.attendanceAbsent,
    );
    await next();
    expect(sent, hasLength(1));

    final settings = SmsSettingsService(db, writer());
    await settings.saveEntryInApp(on: false);
    await enter(1);
    await next();
    expect(sent, hasLength(2));
    expect(await notices(), hasLength(1), reason: 'لا إشعار بعد الإيقاف');
  });

  test('حساب التلميذ لا يُحسب وليّاً، ولا يكتب العامل إشعاراً', () async {
    await enter(2);
    await next();
    user = 'worker';
    await enter(1);
    await next();
    expect(sent, hasLength(2));
    expect(await notices(), isEmpty);
  });
}
