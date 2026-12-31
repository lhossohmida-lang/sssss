import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:school_core/school_core.dart';

import '../support/fixtures.dart';

/// صيغ الرسائل: المعلومات نفسها في كل صيغة، والتناوب، وما عدّلته المدرسة.
void main() {
  late TestEnv env;
  late SmsTemplateRenderer renderer;

  setUp(() {
    env = TestEnv();
    renderer = SmsTemplateRenderer(env.db);
  });
  tearDown(() => env.close());

  const absent = SmsTemplateKeys.attendanceAbsent;
  Map<String, String> values(String name) => {
    'school': 'مدرسة النجاح',
    'name': name,
    'subject': 'الرياضيات',
    'date': '2026-12-31',
    'time': '08:00',
  };

  Future<void> store(String key, String body) => env.writer.save(
    env.db.smsTemplates,
    SmsTemplatesCompanion.insert(
      key: key,
      body: body,
      updatedAt: env.writer.now(),
    ),
    key: {'key': key},
  );

  /// يكتب رسالة ويضعها في الطابور، ويعيد نصها.
  Future<String> queue(String phone, {String kind = absent}) async {
    final text = await renderer.render(kind, values('أمين'), phone: phone);
    final id = env.writer.newId();
    final stamp = env.writer.now();
    await env.writer.save(
      env.db.smsQueue,
      SmsQueueCompanion.insert(
        id: id,
        createdAt: stamp,
        updatedAt: stamp,
        phone: PhoneNumbers.toInternational(phone),
        message: text,
        kind: Value(kind),
      ),
      key: {'id': id},
    );
    return text;
  }

  test('كل صيغة تحمل معلومات الافتراضية كلها وتبدأ باسم المدرسة', () {
    final variable = RegExp(r'\{\w+\}');
    Set<String?> facts(String text) => {
      for (final m in variable.allMatches(text)) m.group(0),
    };
    for (final MapEntry(key: kind, value: wordings)
        in SmsTemplateKeys.moreWordings.entries) {
      final all = [SmsTemplateKeys.defaults[kind]!, ...wordings];
      expect(all.toSet(), hasLength(all.length), reason: kind);
      expect(wordings.length, greaterThanOrEqualTo(2), reason: kind);
      for (final text in wordings) {
        expect(facts(text), facts(all.first), reason: text);
        expect(text, startsWith('{school}: '));
        // لا حروف خفية ولا روابط.
        expect(text, isNot(matches(RegExp('[\u200B-\u200F\u202A-\u202E]'))));
        expect(text, isNot(contains('http')));
      }
    }
    expect(
      SmsTemplateKeys.defaults.keys.toSet().difference(
        SmsTemplateKeys.moreWordings.keys.toSet(),
      ),
      {SmsTemplateKeys.broadcast},
      reason: 'نص الجماعية يكتبه المدير',
    );
  });

  test('لا صيغة تزيد على ما يحسبه المتعامل للافتراضية', () {
    final sample = {
      ...values('أمين بن علي'),
      'minutes': '12',
      'amount': '2000',
      'item': 'الدورة 1',
      'receipt': 'AAA-000001',
      'phone': '0550123456',
      'password': 'abcd2345',
      'teacher': 'ليلى قاسم',
      'note': 'يرجى مراجعة الدرس',
      'group': '1',
      'count': '12',
      'target': '12',
      'schedule': 'الأحد 09:00–10:30',
      'room': '1',
      'summary': 'الأحد 09:00',
      'request': 'تغيير الموعد',
    };
    int parts(String text) =>
        SmsWording.parts(SmsTemplateRenderer.fill(text, sample));
    for (final MapEntry(key: kind, value: wordings)
        in SmsTemplateKeys.moreWordings.entries) {
      for (final text in wordings) {
        expect(
          parts(text),
          lessThanOrEqualTo(parts(SmsTemplateKeys.defaults[kind]!)),
          reason: SmsTemplateRenderer.fill(text, sample),
        );
      }
    }
    for (final kind in [absent, SmsTemplateKeys.attendancePresent]) {
      for (final w in SmsWording.builtIn(kind)) {
        expect(parts(w.text), 1, reason: w.text);
      }
    }
  });

  test('كل رسالة بصيغة غير التي قبلها، ولا يرى الوليّ صيغة مرتين', () async {
    final all = <String>[];
    final byPhone = <String, List<String>>{};
    // ترتيب يجعل دور الوليّ الأول يعود عند الصيغة التي وصلته.
    for (final n in [1, 2, 3, 4, 1, 1, 2, 3, 1, 4, 4, 2, 1, 3, 3, 1]) {
      final phone = '055012340$n';
      final text = await queue(phone);
      all.add(text);
      byPhone.putIfAbsent(phone, () => []).add(text);
    }
    expect(
      all.first,
      'مدرسة النجاح: لم يحضر أمين حصة الرياضيات يوم 2026-12-31.',
    );
    expect(all.toSet(), hasLength(4));
    for (final texts in [all, ...byPhone.values]) {
      for (var i = 1; i < texts.length; i++) {
        expect(texts[i], isNot(texts[i - 1]));
      }
    }
  });

  test('بيانات الدخول تتناوب وإن أخفى الخادم نصها', () async {
    const kind = SmsTemplateKeys.passwordReset;
    final seen = <String>[];
    for (var i = 0; i < 4; i++) {
      seen.add(await queue('0550123401', kind: kind));
      await env.db.customStatement("UPDATE sms_queue SET message = ''");
    }
    expect(seen.toSet(), hasLength(3));
    expect(seen[3], seen[0]);
  });

  test('قالب عدّلته المدرسة من قبل يبقى وحده حتى تفعّل غيره', () async {
    await store(absent, '{school}: {name} غائب اليوم. اتصلوا بنا.');
    final wordings = await renderer.wordings(absent);
    expect(wordings.first.text, contains('اتصلوا بنا'));
    expect(
      [for (final w in wordings) w.on],
      [true, false, false, false, false],
    );
    final texts = {await queue('0550123401'), await queue('0550123402')};
    expect(texts, {'مدرسة النجاح: أمين غائب اليوم. اتصلوا بنا.'});

    await store(
      SmsWording.rowKey(absent),
      SmsWording.encode([
        wordings[0],
        SmsWording(wordings[2].text),
        const SmsWording('مطفأة', on: false),
      ]),
    );
    final next = [for (var i = 0; i < 4; i++) await queue('055012340$i')];
    expect(next.toSet(), hasLength(2));
    expect(next[0], isNot(next[1]));
    expect(next, isNot(contains('مطفأة')));
  });

  test('قائمة تالفة أو قالب افتراضي محفوظ: صيغ التطبيق', () async {
    await store(absent, SmsTemplateKeys.defaults[absent]!);
    await store(SmsWording.rowKey(absent), '{تالف');
    final wordings = await renderer.wordings(absent);
    expect(wordings, hasLength(4));
    expect(wordings.every((w) => w.on), isTrue);
  });
}
