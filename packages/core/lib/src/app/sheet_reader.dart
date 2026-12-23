import 'dart:async';
import 'dart:convert';
import 'dart:io' show SocketException;
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'school_directory.dart';

/// خانة تلميذ في عمود حصة من ورقة الحضور الورقية.
enum SheetMark {
  /// ✓ حضر.
  present,

  /// غ أو أي رمز آخر: غاب.
  absent,

  /// فارغة أو مشطوبة (لم يكن منتسباً بعد): لا شيء.
  none;

  static SheetMark parse(Object? value) => switch (value) {
    'present' => present,
    'absent' => absent,
    _ => none,
  };

  /// الخانة التالية عند النقر في شاشة المراجعة: حضر ← غاب ← لا شيء ← حضر.
  SheetMark get next => switch (this) {
    present => absent,
    absent => none,
    none => present,
  };
}

/// عدد موجب قرأه النموذج، أو `0` لما ليس عدداً معقولاً (نص، سالب، لا نهائي، أكبر من [max]).
int _positive(Object? value, int max) =>
    value is num && value.isFinite && value > 0 && value <= max
    ? value.round()
    : 0;

/// [value] نصاً لا يتجاوز [max] حرفاً، وفارغاً لما ليس نصاً أو عدداً.
String _shortText(Object? value, [int max = 120]) {
  if (value is! String && value is! num) return '';
  final text = '$value'.trim();
  return text.length <= max ? text : text.substring(0, max);
}

/// تلميذ قرأه النموذج من الورقة (أو صحّحه المستخدم في المراجعة).
class SheetStudent {
  const SheetStudent({
    required this.firstName,
    required this.lastName,
    required this.phone,
    required this.marks,
    this.registrationPaid = false,
    this.transport = false,
    this.transportPrice = 0,
    this.paidSessions = 0,
    this.freeSessions = 0,
    this.paymentDate = '',
    this.free = false,
  });

  /// من «الاسم واللقب» كما كُتب: الكلمة الأولى اسم والباقي لقب (تُصحَّح في المراجعة).
  factory SheetStudent.fromJson(Map<String, Object?> json, int dateCount) {
    final words = _shortText(json['name'])
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty)
        .toList();
    final raw = json['attendance'];
    final marks = raw is List ? raw : const <Object?>[];
    final paidSessions = _positive(json['paid_sessions'], 100);
    final freeSessions = _positive(json['free_sessions'], 100);
    final date = _shortText(json['payment_date']);
    return SheetStudent(
      firstName: words.isEmpty ? '' : words.first,
      lastName: words.length < 2 ? '' : words.skip(1).join(' '),
      phone: _shortText(json['phone'], 30).replaceAll(RegExp(r'\D'), ''),
      registrationPaid: json['registration_paid'] == true,
      transport: json['transport'] == true,
      transportPrice: _positive(json['transport_amount'], 10000000),
      paidSessions: paidSessions,
      freeSessions: freeSessions,
      paymentDate: RegExp(r'^\d{2}/\d{2}$').hasMatch(date) ? date : '',
      free: freeSessions > 0 && paidSessions == 0,
      marks: [
        for (var i = 0; i < dateCount; i++)
          SheetMark.parse(i < marks.length ? marks[i] : null),
      ],
    );
  }

  final String firstName;
  final String lastName;

  /// هاتف الوليّ بالأرقام فقط.
  final String phone;

  /// خانة لكل تاريخ من [SheetReading.dates] وبترتيبه.
  final List<SheetMark> marks;

  /// خانة «ح التسجيل» ملوّنة بالأخضر.
  final bool registrationPaid;

  /// خانة «ح النقل» فيها شيء، و[transportPrice] مبلغها إن كُتب (صفر إن لم يُقرأ).
  final bool transport;
  final int transportPrice;

  /// عدد الخانات المظللة بالأزرق (حصص مدفوعة).
  final int paidSessions;

  /// عدد الخانات المظللة بالبرتقالي (حصص مجانية لا تُطلب منه).
  final int freeSessions;

  /// «تاريخ الدفع» كما كُتب بصيغة `dd/mm`، أو فارغ.
  final String paymentDate;

  /// تلميذ مجاني: يُضاف معفىً (على المدرسة) دون حصص مدفوعة. يُفعَّل تلقائياً إن كانت له حصص مجانية
  /// ولا حصص مدفوعة، ويغيّره المراجع.
  final bool free;

  /// صفّ فيه أزرق وبرتقالي معاً: يُنبَّه المراجع ليتحقق أيهما الصحيح.
  bool get mixedShading => paidSessions > 0 && freeSessions > 0;

  String get name => '$firstName $lastName'.trim();

  /// رقم أول عمود له فيه حضور أو غياب (قبله لم يكن منتسباً)، أو `null` إن لم يكن.
  int? get firstMarked {
    final index = marks.indexWhere((m) => m != SheetMark.none);
    return index < 0 ? null : index;
  }

  SheetStudent copyWith({
    String? firstName,
    String? lastName,
    String? phone,
    List<SheetMark>? marks,
    bool? registrationPaid,
    bool? transport,
    int? transportPrice,
    int? paidSessions,
    int? freeSessions,
    String? paymentDate,
    bool? free,
  }) => SheetStudent(
    firstName: firstName ?? this.firstName,
    lastName: lastName ?? this.lastName,
    phone: phone ?? this.phone,
    marks: marks ?? this.marks,
    registrationPaid: registrationPaid ?? this.registrationPaid,
    transport: transport ?? this.transport,
    transportPrice: transportPrice ?? this.transportPrice,
    paidSessions: paidSessions ?? this.paidSessions,
    freeSessions: freeSessions ?? this.freeSessions,
    paymentDate: paymentDate ?? this.paymentDate,
    free: free ?? this.free,
  );

  /// هذا التلميذ مع ما قُرئ عنه في صورة ثانية: ما كُتب هنا يبقى، وما نقص يُكمَل. [added]: أعمدة الصورة الثانية حصص
  /// أخرى فالحصص المدفوعة فيها تُضاف؛ وإلا فهي الخانات نفسها ويؤخذ أكبر العددين.
  SheetStudent _with(SheetStudent more, {required bool added}) {
    int sum(int a, int b) => added ? a + b : (a > b ? a : b);
    final paid = sum(paidSessions, more.paidSessions);
    return copyWith(
      phone: phone.isEmpty ? more.phone : phone,
      marks: [
        for (final (i, mark) in marks.indexed)
          mark == SheetMark.none ? more.marks[i] : mark,
      ],
      registrationPaid: registrationPaid || more.registrationPaid,
      transport: transport || more.transport,
      transportPrice: transportPrice > 0 ? transportPrice : more.transportPrice,
      paidSessions: paid,
      freeSessions: sum(freeSessions, more.freeSessions),
      paymentDate: paymentDate.isEmpty ? more.paymentDate : paymentDate,
      free: paid == 0 && (free || more.free),
    );
  }
}

/// ما قُرئ من صورة ورقة حضور فوج: رأسها، وتواريخ أعمدة الحصص (`YYYY-MM-DD` مرتبة)، والتلاميذ.
class SheetReading {
  const SheetReading({
    required this.dates,
    required this.students,
    this.teacher = '',
    this.subject = '',
    this.price,
    this.time = '',
    this.group = '',
  });

  factory SheetReading.fromJson(Map<String, Object?> json) {
    final header = json['header'] is Map
        ? (json['header']! as Map).cast<String, Object?>()
        : const <String, Object?>{};
    final rawDates = json['dates'] is List
        ? json['dates']! as List
        : const <Object?>[];
    final dates = [
      for (final d in rawDates.take(maxDates))
        if (d is String && RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(d)) d,
    ];
    final rawStudents = json['students'] is List
        ? json['students']! as List
        : const <Object?>[];
    final price = _positive(header['price'], 10000000);
    return SheetReading(
      teacher: _shortText(header['teacher']),
      subject: _shortText(header['subject']),
      price: price == 0 ? null : price,
      time: _shortText(header['time']),
      group: _shortText(header['group']),
      dates: dates,
      students: [
        for (final s in rawStudents.take(maxStudents))
          if (s is Map)
            SheetStudent.fromJson(s.cast<String, Object?>(), dates.length),
      ],
    );
  }

  /// أقصى ما يُقبل من صورة واحدة: الورقة أقل من ذلك بكثير، وما زاد ردّ تالف. ليس حداً للفوج: تُقرأ
  /// أوراقه صورة بعد صورة وتُجمع ([merge]).
  static const int maxDates = 60;
  static const int maxStudents = 300;

  /// أقصى ما تعيده خدمة القراءة من صورة واحدة: من بلغه قد تكون في ورقته أسطر لم تُقرأ.
  static const int photoLimit = 80;

  /// بلغت الصورة أقصى ما يُقرأ منها ([photoLimit]).
  bool get mayBeCut => students.length >= photoLimit;

  final String teacher;
  final String subject;
  final int? price;
  final String time;
  final String group;
  final List<String> dates;
  final List<SheetStudent> students;

  /// ورقة [next] من الفوج نفسه مضافةً إلى هذه: التواريخ مجتمعة مرتبة، وخانات كل تلميذ تحت تواريخها،
  /// والرأس من الأولى. سطر ظهر في الصورتين (الاسم والهاتف نفسهما) لا يتكرر، ويُجمع ما فيهما: قد تكون الثانية
  /// تكملة التلاميذ أنفسهم بتواريخ لاحقة.
  SheetReading merge(SheetReading next) {
    final all = {...dates, ...next.dates}.toList()..sort();
    List<SheetStudent> align(SheetReading reading) {
      final at = [for (final date in all) reading.dates.indexOf(date)];
      return [
        for (final s in reading.students)
          s.copyWith(
            marks: [
              for (final i in at)
                if (i < 0 || i >= s.marks.length)
                  SheetMark.none
                else
                  s.marks[i],
            ],
          ),
      ];
    }

    // تواريخ أخرى كلها: الورقة تكملة التلاميذ أنفسهم، فالاسم وحده يكفي وإن لم يُكتب الهاتف (ما لم يتكرر الاسم).
    final continued =
        next.dates.isNotEmpty &&
        dates.isNotEmpty &&
        !next.dates.any(dates.contains);
    bool once(SheetReading reading, String name) =>
        reading.students.where((s) => s.name == name).length == 1;
    bool same(SheetStudent a, SheetStudent b) =>
        a.name == b.name &&
        (a.phone == b.phone && a.phone.isNotEmpty ||
            continued &&
                (a.phone.isEmpty || b.phone.isEmpty) &&
                once(this, a.name) &&
                once(next, a.name));
    final merged = align(this);
    for (final s in align(next)) {
      final at = merged.indexWhere((m) => same(m, s));
      if (at < 0) {
        merged.add(s);
      } else {
        merged[at] = merged[at]._with(s, added: continued);
      }
    }
    return SheetReading(
      teacher: teacher.isEmpty ? next.teacher : teacher,
      subject: subject.isEmpty ? next.subject : subject,
      price: price ?? next.price,
      time: time.isEmpty ? next.time : time,
      group: group.isEmpty ? next.group : group,
      dates: all,
      students: merged,
    );
  }

  SheetReading copyWith({List<SheetStudent>? students}) => SheetReading(
    teacher: teacher,
    subject: subject,
    price: price,
    time: time,
    group: group,
    dates: dates,
    students: students ?? this.students,
  );
}

/// سبب تعذّر قراءة الورقة، برسالة تُعرض كما هي.
enum SheetReadFailure {
  notConfigured(
    'قراءة الأوراق بالصور غير مهيّأة في هذه النسخة. أدخل التلاميذ يدوياً.',
  ),
  offline('لا اتصال بالإنترنت. أعد المحاولة بعد الاتصال.'),
  denied('هذا الحساب لا يملك قراءة الأوراق (للمدير والعمال فقط).'),
  busy('خدمة القراءة مزدحمة الآن. أعد المحاولة بعد دقيقة.'),
  dailyLimit(
    'بلغت قراءة الأوراق حدّها لهذا اليوم. أعد المحاولة غداً أو أدخل التلاميذ يدوياً.',
  ),
  tooLarge('الصورة كبيرة جداً. صوّر الورقة وحدها من مسافة أقرب.'),
  unreadable(
    'لم تُقرأ الورقة. صوّرها مستقيمة في ضوء جيد بحيث تظهر كل الأعمدة.',
  ),
  unavailable('تعذّرت قراءة الورقة الآن. أعد المحاولة بعد قليل.');

  const SheetReadFailure(this.message);

  final String message;
}

class SheetReadException implements Exception {
  const SheetReadException(this.failure);

  final SheetReadFailure failure;

  @override
  String toString() => failure.message;
}

/// يرسل صورة ورقة الحضور إلى دالة `read-attendance-sheet` في دليل المدارس برمز جلسة المدرسة.
abstract interface class SheetReader {
  /// [jpeg] صورة مضغوطة؛ [today] تاريخ اليوم `YYYY-MM-DD` (لسنة التواريخ المكتوبة دونها)؛ [sessions] عدد حصص
  /// الدورة في الفوج (0 إن لم يُعرف): يخبر القارئ أن الورقة فيها هذا العدد من أعمدة الحصص، آخرها قد يكون بلا تاريخ
  /// لأنه لم يحن بعد، وتظليله الأزرق يُعدّ في الحصص المدفوعة.
  Future<SheetReading> read(
    Uint8List jpeg, {
    required String today,
    int sessions = 0,
  });
}

class DirectorySheetReader implements SheetReader {
  DirectorySheetReader({
    required this.directory,
    required this.schoolUrl,
    required this.accessToken,
    http.Client? client,
  }) : _client = client ?? http.Client();

  final DirectoryConfig directory;
  final String schoolUrl;

  /// رمز جلسة المستخدم الحالية لدى خادم المدرسة.
  final String? Function() accessToken;
  final http.Client _client;

  static const Duration timeout = Duration(seconds: 150);

  @override
  Future<SheetReading> read(
    Uint8List jpeg, {
    required String today,
    int sessions = 0,
  }) async {
    final token = accessToken();
    if (!directory.isConfigured || token == null || token.isEmpty) {
      throw const SheetReadException(SheetReadFailure.notConfigured);
    }
    final http.Response response;
    try {
      response = await _client
          .post(
            Uri.parse(
              '${directory.url.replaceAll(RegExp(r'/$'), '')}'
              '/functions/v1/read-attendance-sheet',
            ),
            headers: {
              'apikey': directory.key,
              'Authorization': 'Bearer $token',
              'Content-Type': 'application/json',
            },
            body: jsonEncode({
              'school_url': schoolUrl.replaceAll(RegExp(r'/$'), ''),
              'mime': 'image/jpeg',
              'image': base64Encode(jpeg),
              'today': today,
              if (sessions > 0) 'sessions': sessions,
            }),
          )
          .timeout(timeout);
    } on TimeoutException {
      throw const SheetReadException(SheetReadFailure.unavailable);
    } on SocketException {
      throw const SheetReadException(SheetReadFailure.offline);
    } on http.ClientException {
      throw const SheetReadException(SheetReadFailure.offline);
    }
    final failure = switch (response.statusCode) {
      200 => null,
      401 || 403 => SheetReadFailure.denied,
      413 => SheetReadFailure.tooLarge,
      429 => SheetReadFailure.busy,
      503 => SheetReadFailure.notConfigured,
      404 => SheetReadFailure.notConfigured,
      _ => SheetReadFailure.unavailable,
    };
    Object? body;
    try {
      body = jsonDecode(utf8.decode(response.bodyBytes));
    } on FormatException {
      body = null;
    }
    if (failure != null) {
      final code = body is Map ? body['error'] : null;
      if (code == 'model_bad_response') {
        throw const SheetReadException(SheetReadFailure.unreadable);
      }
      if (code == 'model_rate_limited') {
        throw const SheetReadException(SheetReadFailure.busy);
      }
      if (code == 'model_daily_quota') {
        throw const SheetReadException(SheetReadFailure.dailyLimit);
      }
      throw SheetReadException(failure);
    }
    if (body is! Map) {
      throw const SheetReadException(SheetReadFailure.unavailable);
    }
    final reading = SheetReading.fromJson(body.cast<String, Object?>());
    if (reading.students.isEmpty) {
      throw const SheetReadException(SheetReadFailure.unreadable);
    }
    return reading;
  }

  void close() => _client.close();
}
