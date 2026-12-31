import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:school_core/school_core.dart';

class _Clock {
  _Clock(this.now);

  DateTime now;

  DateTime call() => now;
}

class _FakeService implements LicenseService {
  LicenseInfo? info;
  Object? failure;
  int calls = 0;

  @override
  Future<LicenseInfo?> fetch(String schoolUrl, {String? app}) async {
    calls++;
    final failure = this.failure;
    if (failure != null) throw failure;
    return info;
  }
}

const _url = 'https://aaaaaaaaaaaaaaaaaaaa.supabase.co';

void main() {
  group('LicenseTerms', () {
    test('الأرقام: ثمن 45000 وعربون 20% = 9000 والباقي 36000', () {
      expect(LicenseTerms.price, 45000);
      expect(LicenseTerms.deposit, 9000);
      expect(LicenseTerms.remainder, 36000);
      expect(LicenseTerms.trialDays, 7);
    });

    test('رابط واتساب للرقم المطلوب بنص مرمَّز', () {
      final uri = LicenseTerms.whatsappLink('مرحبا 1 & 2');
      expect(uri.host, 'wa.me');
      expect(uri.path, '/213774752368');
      expect(uri.queryParameters['text'], 'مرحبا 1 & 2');
      expect(LicenseTerms.whatsappDisplay, '+213774752368');
    });

    test('نصّا الطلب يذكران المبلغ والمدرسة', () {
      final deposit = LicenseTerms.depositRequest(
        schoolName: ' مدرسة النور ',
        ownerPhone: '0550123456',
      );
      expect(deposit, contains('مدرسة النور'));
      expect(deposit, contains('0550123456'));
      expect(deposit, contains('9000'));
      expect(deposit, contains('45000'));
      final rest = LicenseTerms.remainderRequest(schoolName: 'مدرسة النور');
      expect(rest, contains('36000'));
      expect(rest, contains('مدرسة النور'));
    });
  });

  group('TrialStore', () {
    late MemoryJsonBox box;
    late _Clock clock;
    late TrialStore store;

    setUp(() {
      box = MemoryJsonBox();
      clock = _Clock(DateTime.utc(2026, 12, 6, 10));
      store = TrialStore(box, clock: clock.call);
    });

    test('قبل البدء لا تجربة', () async {
      expect((await store.status()).phase, TrialPhase.none);
    });

    test('تبدأ سبعة أيام وتنقص وتنتهي', () async {
      final started = await store.start();
      expect(started.phase, TrialPhase.active);
      expect(started.remaining, const Duration(days: 7));
      expect(started.daysLeft, 7);

      clock.now = clock.now.add(const Duration(days: 6, hours: 5));
      final later = await store.status();
      expect(later.phase, TrialPhase.active);
      expect(later.remaining, const Duration(hours: 19));
      expect(later.daysLeft, 1);

      clock.now = clock.now.add(const Duration(hours: 19));
      expect((await store.status()).phase, TrialPhase.ended);
      expect((await store.status()).daysLeft, 0);
    });

    test('البدء مرة واحدة: لا يتجدد بعد الانتهاء ولا يعيد العدّ', () async {
      await store.start();
      clock.now = clock.now.add(const Duration(days: 1));
      final again = await store.start();
      expect(again.remaining, const Duration(days: 6));
      clock.now = clock.now.add(const Duration(days: 6));
      expect((await store.start()).phase, TrialPhase.ended);
    });

    test('إرجاع ساعة الجهاز لا يطيل التجربة', () async {
      await store.start();
      clock.now = clock.now.add(const Duration(days: 6));
      expect((await store.status()).daysLeft, 1);
      clock.now = clock.now.subtract(const Duration(days: 6));
      final back = await store.status();
      expect(back.remaining, const Duration(days: 1), reason: 'يبقى ما رآه');
      clock.now = clock.now.add(const Duration(days: 7));
      expect((await store.status()).phase, TrialPhase.ended);
    });

    test('يعمل من صندوق جديد بالقيمة المحفوظة (إعادة تشغيل التطبيق)', () async {
      await store.start();
      clock.now = clock.now.add(const Duration(days: 8));
      final reopened = TrialStore(box, clock: clock.call);
      expect((await reopened.status()).phase, TrialPhase.ended);
    });

    test(
      'بدء بوقت أول بدء قديم من الدليل (إعادة تثبيت): تعود إلى حالها',
      () async {
        final first = clock.now.subtract(const Duration(days: 6));
        final started = await store.start(firstStart: first);
        expect(started.phase, TrialPhase.active);
        expect(started.remaining, const Duration(days: 1));
        final ended = TrialStore(MemoryJsonBox(), clock: clock.call);
        expect(
          (await ended.start(
            firstStart: clock.now.subtract(const Duration(days: 8)),
          )).phase,
          TrialPhase.ended,
        );
      },
    );

    test('وقت أول بدء في المستقبل لا يطيل التجربة', () async {
      final started = await store.start(
        firstStart: clock.now.add(const Duration(days: 9)),
      );
      expect(started.remaining, const Duration(days: 7));
    });

    test('adopt يقبل الأقدم فقط', () async {
      await store.start();
      final older = clock.now.subtract(const Duration(days: 1));
      expect((await store.adopt(older)).remaining, const Duration(days: 6));
      // أحدث من المحفوظ: لا يغيّر شيئاً.
      expect((await store.adopt(clock.now)).remaining, const Duration(days: 6));
    });

    test('adopt على جهاز لم يبدأ يبدأ من الوقت المسجَّل', () async {
      final status = await store.adopt(
        clock.now.subtract(const Duration(days: 8)),
      );
      expect(status.phase, TrialPhase.ended);
    });

    test(
      'مدة التجربة يغيّرها الدليل لصاحبها: تمديد تجربة منتهية وتقصير',
      () async {
        await store.start(days: 7);
        expect((await store.status()).remaining, const Duration(days: 7));
        clock.now = clock.now.add(const Duration(days: 2));
        expect((await store.status()).remaining, const Duration(days: 5));
        // المدة تبقى بعد حفظ «آخر وقت رُئي» وإعادة فتح التطبيق.
        final reopened = TrialStore(box, clock: clock.call);
        expect((await reopened.status()).remaining, const Duration(days: 5));
        // تنتهي بعد سبعة أيام.
        clock.now = clock.now.add(const Duration(days: 5));
        expect((await store.status()).phase, TrialPhase.ended);
        // يمدّدها المطوّر إلى عشرة أيام: تعود جارية من أول بدء نفسه.
        final first = clock.now.subtract(const Duration(days: 7));
        final extended = await store.adopt(first, days: 10);
        expect(extended.phase, TrialPhase.active);
        expect(extended.remaining, const Duration(days: 3));
        // ويقصّرها إلى يومين: تنتهي.
        expect((await store.adopt(first, days: 2)).phase, TrialPhase.ended);
        // دليل لا يعيد المدة لا يمحو المحفوظة.
        expect((await store.adopt(first)).phase, TrialPhase.ended);
      },
    );

    test('مدة غير صالحة تُهمَل والافتراضية سبعة أيام', () async {
      await store.start(days: 0);
      expect((await store.status()).remaining, const Duration(days: 7));
      await store.adopt(clock.now, days: 999);
      expect((await store.status()).remaining, const Duration(days: 7));
    });

    test('تجربة قديمة مدتها ثلاثة تبقى ثلاثة على نسخة جديدة', () async {
      final first = clock.now.subtract(const Duration(days: 4));
      expect((await store.adopt(first, days: 3)).phase, TrialPhase.ended);
      final reopened = TrialStore(box, clock: clock.call);
      expect((await reopened.status()).phase, TrialPhase.ended);
    });

    test('تجربة استُهلكت لا تمدّها المدة', () async {
      await store.start();
      await store.consume();
      expect((await store.adopt(clock.now, days: 30)).phase, TrialPhase.ended);
    });

    test('consume ينهي التجربة نهائياً ولو بقيت أيامها', () async {
      await store.start();
      await store.consume();
      expect((await store.status()).phase, TrialPhase.ended);
      expect((await store.start()).phase, TrialPhase.ended);
      expect((await store.adopt(clock.now)).phase, TrialPhase.ended);
      final fresh = TrialStore(box, clock: clock.call);
      expect((await fresh.status()).phase, TrialPhase.ended);
    });

    test('قيمة تالفة تُعدّ لا تجربة', () async {
      box.value = {'start': 'x'};
      expect((await store.status()).phase, TrialPhase.none);
    });
  });

  group('LicenseInfo.tryParse', () {
    test('عربون وللأبد', () {
      final deposit = LicenseInfo.tryParse({
        'state': 'deposit',
        'until': '2027-01-05T10:00:00+00:00',
        'now': '2026-12-06T10:00:00+00:00',
      });
      expect(deposit?.kind, LicenseKind.deposit);
      expect(deposit?.until, DateTime.utc(2027, 1, 5, 10));
      final perpetual = LicenseInfo.tryParse({
        'state': 'perpetual',
        'until': null,
        'now': '2026-12-06T10:00:00Z',
      });
      expect(perpetual?.kind, LicenseKind.perpetual);
      expect(perpetual?.until, isNull);
    });

    test('تالف أو null أو عربون بلا موعد لا يُحجب به أحد', () {
      expect(LicenseInfo.tryParse(null), isNull);
      expect(LicenseInfo.tryParse('x'), isNull);
      expect(
        LicenseInfo.tryParse({'state': 'other', 'now': '2026-12-06'}),
        isNull,
      );
      expect(
        LicenseInfo.tryParse({'state': 'deposit', 'now': '2026-12-06'}),
        isNull,
      );
      expect(LicenseInfo.tryParse({'state': 'perpetual'}), isNull);
    });
  });

  group('SchoolFeatureSwitches', () {
    test('يقرأ القيم المنطقية بأسماء صالحة ويترك غيرها', () {
      final switches = SchoolFeatureSwitches.parse({
        'assistant': false,
        'sheet_import': true,
        'Bad-Name': false,
        'text_value': 'no',
      });
      expect(switches.overrides, {'assistant': false, 'sheet_import': true});
      expect(SchoolFeatureSwitches.parse(null), SchoolFeatureSwitches.none);
      expect(SchoolFeatureSwitches.parse('x'), SchoolFeatureSwitches.none);
    });

    test('مفتاح غائب يأخذ قيمته الافتراضية', () {
      const switches = SchoolFeatureSwitches({'assistant': false});
      expect(switches.isOn(SchoolFeatureKeys.assistant), isFalse);
      expect(switches.isOn(SchoolFeatureKeys.sheetImport), isTrue);
      expect(
        SchoolFeatureKeys.byId('sheet_import'),
        SchoolFeatureKeys.sheetImport,
      );
      for (final key in SchoolFeatureKeys.all) {
        expect(
          SchoolFeatureKey.validId.hasMatch(key.id),
          isTrue,
          reason: key.id,
        );
      }
    });

    test('LicenseInfo يقرأ المفاتيح، ودليل قديم بلا مفاتيح لا يرمي', () {
      final info = LicenseInfo.tryParse({
        'state': 'perpetual',
        'until': null,
        'now': '2026-12-13T10:00:00Z',
        'features': {'assistant': false},
      })!;
      expect(info.features.isOn(SchoolFeatureKeys.assistant), isFalse);
      final old = LicenseInfo.tryParse({
        'state': 'perpetual',
        'until': null,
        'now': '2026-12-13T10:00:00Z',
      })!;
      expect(old.features, SchoolFeatureSwitches.none);
    });
  });

  group('LicenseKeeper', () {
    late MemoryJsonBox box;
    late _Clock clock;
    late _FakeService service;
    late LicenseKeeper keeper;

    LicenseKeeper make() => LicenseKeeper(
      service: service,
      box: box,
      schoolUrl: _url,
      clock: clock.call,
    );

    setUp(() {
      box = MemoryJsonBox();
      clock = _Clock(DateTime.utc(2026, 12, 6, 10));
      service = _FakeService();
      keeper = make();
    });

    LicenseInfo deposit({
      required Duration left,
      Duration skew = Duration.zero,
    }) => LicenseInfo(
      kind: LicenseKind.deposit,
      until: clock.now.add(skew).add(left),
      serverNow: clock.now.add(skew),
    );

    test('جهاز لم يقرأ ترخيصاً ولا اتصال: لا قيد', () async {
      expect(await keeper.restore(), isNull);
      service.failure = const DirectoryException(DirectoryFailure.offline);
      await expectLater(keeper.refresh(), throwsA(isA<DirectoryException>()));
      expect(keeper.standing(), isNull);
    });

    test('خادم غير مسجَّل في الدليل: لا قيد ويُمسح المحفوظ', () async {
      service.info = deposit(left: const Duration(days: 5));
      await keeper.refresh();
      service.info = null;
      expect(await keeper.refresh(), isNull);
      expect(await make().restore(), isNull);
    });

    test('مفاتيح الميزات تُحفظ مع الترخيص وتبقى دون إنترنت', () async {
      expect(keeper.features, SchoolFeatureSwitches.none);
      service.info = LicenseInfo(
        kind: LicenseKind.perpetual,
        serverNow: clock.now,
        features: const SchoolFeatureSwitches({'assistant': false}),
      );
      await keeper.refresh();
      expect(keeper.features.isOn(SchoolFeatureKeys.assistant), isFalse);

      final offline = make();
      await offline.restore();
      expect(offline.features.isOn(SchoolFeatureKeys.assistant), isFalse);
      expect(offline.features.isOn(SchoolFeatureKeys.sheetImport), isTrue);

      // المطوّر أعادها إلى الافتراضي.
      service.info = LicenseInfo(
        kind: LicenseKind.perpetual,
        serverNow: clock.now,
      );
      await offline.refresh();
      expect(offline.features, SchoolFeatureSwitches.none);
      expect(box.value?.containsKey('f'), isFalse);

      // مدرسة حُذفت من الدليل: لا استثناء.
      service.info = LicenseInfo(
        kind: LicenseKind.perpetual,
        serverNow: clock.now,
        features: const SchoolFeatureSwitches({'sheet_import': false}),
      );
      await offline.refresh();
      service.info = null;
      await offline.refresh();
      expect(offline.features, SchoolFeatureSwitches.none);
    });

    test('للأبد: لا شيء يظهر ولا يُحجب', () async {
      service.info = LicenseInfo(
        kind: LicenseKind.perpetual,
        serverNow: clock.now,
      );
      final standing = await keeper.refresh();
      expect(standing?.phase, LicensePhase.perpetual);
      expect(standing?.blocked, isFalse);
      clock.now = clock.now.add(const Duration(days: 900));
      expect(keeper.standing()?.phase, LicensePhase.perpetual);
    });

    test('عربون: ينقص ثم يتوقف عند الموعد، حتى دون إنترنت', () async {
      service.info = deposit(left: const Duration(days: 30));
      final standing = await keeper.refresh();
      expect(standing?.phase, LicensePhase.active);
      expect(standing?.daysLeft, 30);

      service.failure = const DirectoryException(DirectoryFailure.offline);
      clock.now = clock.now.add(const Duration(days: 29, hours: 12));
      final reopened = make();
      final near = await reopened.restore();
      expect(near?.phase, LicensePhase.active);
      expect(near?.daysLeft, 1);
      await expectLater(reopened.refresh(), throwsA(isA<DirectoryException>()));

      clock.now = clock.now.add(const Duration(days: 1));
      final expired = reopened.standing();
      expect(expired?.phase, LicensePhase.expired);
      expect(expired?.blocked, isTrue);
    });

    test('الدفع يرفع الحجب عند الفحص التالي', () async {
      service.info = deposit(left: const Duration(days: 1));
      await keeper.refresh();
      clock.now = clock.now.add(const Duration(days: 2));
      expect(keeper.standing()?.blocked, isTrue);
      service.info = LicenseInfo(
        kind: LicenseKind.perpetual,
        serverNow: clock.now,
      );
      expect((await keeper.refresh())?.phase, LicensePhase.perpetual);
      expect(keeper.standing()?.blocked, isFalse);
    });

    test('ساعة جهاز متأخرة عن الدليل: الموعد بوقت الدليل', () async {
      // ساعة الجهاز متأخرة يومين عن الدليل: العربون ينتهي بعد يوم بوقت الدليل.
      service.info = LicenseInfo(
        kind: LicenseKind.deposit,
        until: clock.now.add(const Duration(days: 1)),
        serverNow: clock.now.add(const Duration(days: 2)),
      );
      expect((await keeper.refresh())?.blocked, isTrue);
    });

    test('إرجاع ساعة الجهاز بعد الانتهاء لا يفك الحجب', () async {
      service.info = deposit(left: const Duration(days: 2));
      await keeper.refresh();
      clock.now = clock.now.add(const Duration(days: 3));
      expect(keeper.standing()?.blocked, isTrue);
      clock.now = clock.now.subtract(const Duration(days: 3));
      expect(keeper.standing()?.blocked, isTrue);
    });

    test('محفوظ تالف يُعدّ لا ترخيص', () async {
      box.value = {'k': 'deposit', 'u': 'x', 'o': 0, 's': 0};
      expect(await keeper.restore(), isNull);
    });
  });

  group('HttpLicenseService', () {
    const config = DirectoryConfig(
      url: 'https://directorydirectorydi.supabase.co',
      key: 'sb_publishable_directory-key-1234',
    );

    HttpLicenseService serviceFor(
      Future<http.Response> Function(http.Request) handler,
    ) => HttpLicenseService(config, client: MockClient(handler));

    test('يطلب school_license بعنوان المدرسة ويقرأ الجواب', () async {
      late http.Request seen;
      final service = serviceFor((request) async {
        seen = request;
        return http.Response(
          jsonEncode({
            'state': 'deposit',
            'until': '2027-01-05T10:00:00+00:00',
            'now': '2026-12-06T10:00:00+00:00',
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      });
      final info = await service.fetch(_url);
      expect(info?.kind, LicenseKind.deposit);
      expect(seen.url.path, '/rest/v1/rpc/school_license');
      expect(seen.headers['apikey'], config.key);
      expect(seen.headers.containsKey('Authorization'), isFalse);
      expect(jsonDecode(seen.body), {'p_url': _url});
    });

    test('null (خادم غير مسجَّل) و404 (دليل بلا ترخيص بعد): لا قيد', () async {
      expect(
        await serviceFor((_) async => http.Response('null', 200)).fetch(_url),
        isNull,
      );
      expect(
        await serviceFor((_) async => http.Response('{}', 404)).fetch(_url),
        isNull,
      );
    });

    test('أعطال الشبكة والدليل تُرمى استثناءات دليل', () async {
      Future<void> expectFailure(
        Future<http.Response> Function(http.Request) handler,
        DirectoryFailure failure,
      ) async {
        try {
          await serviceFor(handler).fetch(_url);
          fail('كان يجب أن يرمي');
        } on DirectoryException catch (e) {
          expect(e.failure, failure);
        }
      }

      await expectFailure(
        (_) async => throw const SocketException('x'),
        DirectoryFailure.offline,
      );
      await expectFailure(
        (_) async => http.Response('{}', 429),
        DirectoryFailure.rateLimited,
      );
      await expectFailure(
        (_) async => http.Response('{}', 500),
        DirectoryFailure.unavailable,
      );
      await expectFailure(
        (_) async => http.Response('not json', 200),
        DirectoryFailure.unavailable,
      );
    });
  });

  group('trialDeviceHash', () {
    test('بصمة ثابتة من 64 خانة لا تكشف المعرّف', () {
      final hash = trialDeviceHash(platform: 'android', deviceId: 'abc123');
      expect(hash, matches(RegExp(r'^[0-9a-f]{64}$')));
      expect(hash, isNot(contains('abc123')));
      expect(trialDeviceHash(platform: 'android', deviceId: 'abc123'), hash);
      expect(
        trialDeviceHash(platform: 'windows', deviceId: 'abc123'),
        isNot(hash),
      );
    });
  });

  group('TrialContactStore', () {
    test('يحفظ الاسم والرقم موحَّداً ثم يعلّم وصولهما', () async {
      final box = MemoryJsonBox();
      final store = TrialContactStore(box);
      expect(await store.read(), isNull);
      await store.save(name: '  كريم ', phone: '+213 550 12 34 56');
      var contact = (await store.read())!;
      expect(contact.name, 'كريم');
      expect(contact.phone, '0550123456');
      expect(contact.sent, isFalse);
      await store.markSent();
      contact = (await store.read())!;
      expect(contact.sent, isTrue);
    });

    test('معرّف محلي ثابت لا يمسحه حفظ الاسم', () async {
      final store = TrialContactStore(MemoryJsonBox());
      final id = await store.localId();
      expect(id, matches(RegExp(r'^[0-9a-f]{64}$')));
      await store.save(name: 'سعاد', phone: '0661234567');
      expect(await store.localId(), id);
    });

    test('شروط الاسم والرقم', () {
      expect(TrialContact.nameProblem(' أ '), isNotNull);
      expect(TrialContact.nameProblem('سعاد'), isNull);
      expect(TrialContact.phoneProblem('12345'), isNotNull);
      expect(TrialContact.phoneProblem('0661234567'), isNull);
    });
  });

  group('HttpTrialContactService', () {
    const config = DirectoryConfig(
      url: 'https://directorydirectorydi.supabase.co',
      key: 'sb_publishable_directory-key-1234',
    );

    test('يطلب trial_contact بالبصمة والاسم والرقم', () async {
      late http.Request seen;
      final service = HttpTrialContactService(
        config,
        client: MockClient((request) async {
          seen = request;
          return http.Response('true', 200);
        }),
      );
      final ok = await service.send(
        device: 'a' * 64,
        name: 'كريم',
        phone: '0550123456',
      );
      expect(ok, isTrue);
      expect(seen.url.path, '/rest/v1/rpc/trial_contact');
      expect(jsonDecode(seen.body), {
        'p_device': 'a' * 64,
        'p_name': 'كريم',
        'p_phone': '0550123456',
      });
    });

    test('رفض الدليل وأعطال الشبكة', () async {
      final refused = HttpTrialContactService(
        config,
        client: MockClient((_) async => http.Response('false', 200)),
      );
      expect(
        await refused.send(device: 'a' * 64, name: 'x', phone: '0'),
        isFalse,
      );
      final offline = HttpTrialContactService(
        config,
        client: MockClient((_) async => throw const SocketException('x')),
      );
      await expectLater(
        offline.send(device: 'a' * 64, name: 'كريم', phone: '0550123456'),
        throwsA(
          isA<DirectoryException>().having(
            (e) => e.failure,
            'failure',
            DirectoryFailure.offline,
          ),
        ),
      );
    });
  });

  group('HttpTrialClaimService', () {
    const config = DirectoryConfig(
      url: 'https://directorydirectorydi.supabase.co',
      key: 'sb_publishable_directory-key-1234',
    );
    final hash = trialDeviceHash(platform: 'android', deviceId: 'x');
    final identity = TrialDeviceIdentity(primary: hash, platform: 'android');

    HttpTrialClaimService serviceFor(
      Future<http.Response> Function(http.Request) handler,
    ) => HttpTrialClaimService(config, client: MockClient(handler));

    test('دليل قديم: يرجع إلى claim_trial بالبصمة ويقرأ وقت أول بدء', () async {
      late http.Request seen;
      final service = serviceFor((request) async {
        if (request.url.path.endsWith('claim_trial_v2')) {
          return http.Response('{}', 404);
        }
        seen = request;
        return http.Response(
          jsonEncode({
            'started_at': '2026-12-01T10:00:00+00:00',
            'now': '2026-12-06T10:00:00+00:00',
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      });
      final first = await service.claim(identity, start: true);
      expect(first?.startedAt, DateTime.utc(2026, 12, 1, 10));
      expect(first?.days, isNull, reason: 'دليل لا يعيد المدة');
      expect(seen.url.path, '/rest/v1/rpc/claim_trial');
      expect(seen.headers['apikey'], config.key);
      expect(jsonDecode(seen.body), {'p_device': hash});
    });

    test('يقرأ مدة التجربة التي يقرّرها المطوّر', () async {
      final service = serviceFor(
        (_) async => http.Response(
          jsonEncode({
            'started_at': '2026-12-01T10:00:00+00:00',
            'now': '2026-12-06T10:00:00+00:00',
            'days': 14,
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        ),
      );
      expect((await service.claim(identity, start: true))?.days, 14);
      final bad = serviceFor(
        (_) async => http.Response(
          jsonEncode({'started_at': '2026-12-01T10:00:00+00:00', 'days': 0}),
          200,
        ),
      );
      expect((await bad.claim(identity, start: true))?.days, isNull);
    });

    test('404 وnull: لا قيد', () async {
      expect(
        await serviceFor((_) async => http.Response('{}', 404))
            .claim(identity, start: true),
        isNull,
      );
      expect(
        await serviceFor((_) async => http.Response('null', 200))
            .claim(identity, start: true),
        isNull,
      );
    });

    test('أعطال الشبكة والدليل تُرمى استثناءات دليل', () async {
      Future<void> expectFailure(
        Future<http.Response> Function(http.Request) handler,
        DirectoryFailure failure,
      ) async {
        try {
          await serviceFor(handler).claim(identity, start: true);
          fail('كان يجب أن يرمي');
        } on DirectoryException catch (e) {
          expect(e.failure, failure);
        }
      }

      await expectFailure(
        (_) async => throw const SocketException('x'),
        DirectoryFailure.offline,
      );
      await expectFailure(
        (_) async => http.Response('{}', 429),
        DirectoryFailure.rateLimited,
      );
      await expectFailure(
        (_) async => http.Response('{}', 500),
        DirectoryFailure.unavailable,
      );
    });
  });

  group('FileJsonBox', () {
    test('يكتب ويقرأ ولا يترك ملفاً مؤقتاً، والتالف يُقرأ null', () async {
      final dir = Directory.systemTemp.createTempSync('json_box_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final file = File('${dir.path}/sub/state.json');
      final box = FileJsonBox(file);
      expect(await box.read(), isNull);
      await box.write({'a': 1});
      expect(await box.read(), {'a': 1});
      expect(File('${file.path}.tmp').existsSync(), isFalse);
      await file.writeAsString('{bad');
      expect(await box.read(), isNull);
    });
  });
}
