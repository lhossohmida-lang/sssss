import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:school_core/school_core.dart';

/// ما يصل من خارج التطبيق (رمز ممسوح، نص ملصوق، ردّ خادم، اسم ملف) قد يكون تالفاً أو ضخماً: يُرفض برسالة
/// أو يُقلَّم، ولا يوقف التطبيق.
void main() {
  /// نصوص تالفة أو ضخمة تُجرَّب على كل قارئ.
  final junk = [
    '',
    ' ',
    '\u0000',
    'SCH1.',
    'SCH1.%%%',
    'SCH1.AAAA',
    'SCH1.${'A' * 200000}',
    'SCH1.${base64Url.encode(utf8.encode('[' * 5000))}',
    'SCH1.${base64Url.encode(utf8.encode('[]'))}',
    'SCH1.${base64Url.encode(utf8.encode('{"v":1}'))}',
    'SCH1.${base64Url.encode(utf8.encode('{"v":1,"u":5,"k":[]}'))}',
    'SCH1.${base64Url.encode([0xff, 0xfe, 0xfd])}',
    '../../../etc/passwd',
    'https://example.com/?a=1',
    'S-' * 100000,
    '🙂' * 1000,
    "'; DROP TABLE students; --",
  ];

  group('رمز ربط المدرسة', () {
    test('كل نص تالف يُرفض برسالة عربية', () {
      for (final text in junk) {
        expect(
          () => SchoolPairing.parse(text),
          throwsA(
            isA<PairingException>().having(
              (e) => e.message,
              'message',
              matches(RegExp('[\u0621-\u064a]')),
            ),
          ),
          reason: text.length > 40 ? text.substring(0, 40) : text,
        );
      }
    });

    test('عنوان ليس https خالصاً يُرفض', () {
      String code(String url) =>
          'SCH1.${base64Url.encode(utf8.encode(jsonEncode({'v': 1, 'u': url, 'k': 'sb_publishable_${'x' * 20}'})))}';
      for (final url in [
        'http://school.supabase.co',
        'file:///C:/x',
        'javascript:alert(1)',
        'https://user:pass@school.supabase.co',
        'https://school.supabase.co/path',
        'https://school.supabase.co?x=1',
        'https://',
      ]) {
        expect(
          () => SchoolPairing.parse(code(url)),
          throwsA(isA<PairingException>()),
          reason: url,
        );
      }
      expect(
        SchoolPairing.parse(code('https://school.supabase.co')).url,
        'https://school.supabase.co',
      );
    });
  });

  test('رمز QR ورمز ربط التجربة: التالف ليس رمزاً، ولا يرمي', () {
    for (final text in junk) {
      expect(QrCodes.parse(text), isNull);
      expect(normalizeLinkCode(text), isNull);
    }
  });

  test('دليل المدارس: صف تالف يُتجاهل، وردّ ليس قائمة خطأ مفهوم', () async {
    Future<List<DirectorySchool>> answer(Object body, {int status = 200}) =>
        HttpSchoolDirectory(
          const DirectoryConfig(
            url: 'https://directory.example',
            key: 'sb_publishable_directory',
          ),
          client: MockClient(
            (_) async => http.Response.bytes(
              body is String
                  ? utf8.encode(body)
                  : utf8.encode(jsonEncode(body)),
              status,
            ),
          ),
        ).listSchools();

    final good = {
      'id': '1',
      'name': 'مدرسة',
      'url': 'https://a.supabase.co',
      'publishable_key': 'sb_publishable_${'x' * 20}',
    };
    final schools = await answer([
      good,
      null,
      5,
      'x',
      {'id': 1},
      {...good, 'url': 'http://a.supabase.co'},
      {...good, 'url': 'https://a.supabase.co/x'},
      {...good, 'publishable_key': 'sb_secret_${'x' * 20}'},
      {...good, 'name': 'م' * 500},
    ]);
    expect(schools, hasLength(1));
    for (final body in <Object>['<html>', '{}', '"x"', 'null', '']) {
      await expectLater(answer(body), throwsA(isA<DirectoryException>()));
    }
  });

  group('قراءة ورقة الحضور', () {
    Future<SheetReading> read(String body) => DirectorySheetReader(
      directory: const DirectoryConfig(
        url: 'https://directory.example',
        key: 'sb_publishable_directory',
      ),
      schoolUrl: 'https://a.supabase.co',
      accessToken: () => 'token',
      client: MockClient(
        (_) async => http.Response.bytes(utf8.encode(body), 200),
      ),
    ).read(utf8.encode('jpeg'), today: '2026-11-14');

    test('أرقام غير معقولة وأنواع خاطئة لا ترمي ولا تُقبل', () async {
      final reading = await read(
        '{"header":{"teacher":5,"subject":{"a":1},"price":1e999,"time":null},'
        '"dates":["2026-11-01",7,"x"],'
        '"students":[{"name":["x"],"phone":{"a":1},"attendance":"present",'
        '"paid_sessions":1e999,"free_sessions":-3,"transport_amount":1e300},'
        '{"name":"${'ا' * 5000}","phone":"${'5' * 5000}","paid_sessions":4,'
        '"attendance":["present","absent","present"]},7,null]}',
      );
      expect(reading.price, isNull);
      expect(reading.subject, isEmpty);
      expect(reading.dates, ['2026-11-01']);
      expect(reading.students, hasLength(2));
      final broken = reading.students.first;
      expect(broken.name, isEmpty);
      expect(broken.phone, isEmpty);
      expect(broken.paidSessions, 0);
      expect(broken.freeSessions, 0);
      expect(broken.transportPrice, 0);
      final long = reading.students.last;
      expect(long.name.length, lessThanOrEqualTo(120));
      expect(long.phone.length, lessThanOrEqualTo(30));
      expect(long.paidSessions, 4);
      expect(long.marks, [SheetMark.present]);
    });

    test('ردّ ضخم يُقلَّم إلى حجم ورقة', () async {
      final reading = await read(
        jsonEncode({
          'dates': List.filled(5000, '2026-11-01'),
          'students': List.filled(5000, {'name': 'أحمد ب'}),
        }),
      );
      expect(reading.dates.length, SheetReading.maxDates);
      expect(reading.students.length, SheetReading.maxStudents);
    });

    test('ردّ ليس قراءة: رسالة عربية', () async {
      for (final body in ['', '[]', '"x"', '{}', '{"students":5}', '<html>']) {
        await expectLater(
          read(body),
          throwsA(isA<SheetReadException>()),
          reason: body,
        );
      }
    });
  });

  group('اسم ملف من شخص آخر', () {
    test('اسم واحد بلا مجلدات ولا رموز يرفضها النظام', () {
      const cases = {
        'درس 1.pdf': 'درس 1.pdf',
        '../../files/x.pdf': 'x.pdf',
        r'..\..\Desktop\x.pdf': 'x.pdf',
        'C:/Windows/x.pdf': 'x.pdf',
        'a:b*c?.pdf': 'a_b_c_.pdf',
        '...pdf': 'pdf',
        'x.pdf. . ': 'x.pdf',
        'line\nbreak\u0000.pdf': 'linebreak.pdf',
        'CON.pdf': '_CON.pdf',
        'nul': '_nul',
        'ملف\u202efdp.exe': 'ملفfdp.exe',
      };
      for (final entry in cases.entries) {
        expect(safeFileName(entry.key), entry.value, reason: entry.key);
      }
    });

    test('الفارغ بديله، والطويل يُقصّ ويبقى امتداده', () {
      for (final name in ['', '..', '/', r'a\', ' . ']) {
        expect(safeFileName(name, fallback: 'document.pdf'), 'document.pdf');
      }
      final long = safeFileName('${'ا' * 500}.pdf');
      expect(long.length, 120);
      expect(long, endsWith('.pdf'));
    });
  });
}
