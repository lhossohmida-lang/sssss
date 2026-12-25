import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../app/app_config.dart';
import '../i18n/app_language.dart';

/// مادة كما يراها الزائر والوليّ: اسمها ومستواها وسعرها الشهري (`0` غير محدد).
class CatalogSubject {
  const CatalogSubject({
    required this.id,
    required this.name,
    required this.level,
    required this.priceMin,
    required this.priceMax,
  });

  final String id;
  final String name;
  final String level;
  final int priceMin;
  final int priceMax;

  /// الاسم مع المستوى دون تكراره.
  String get label =>
      level.isEmpty || name.contains(level) ? name : '$name ($level)';
}

/// موعد أسبوعي: يوم ISO (1 الاثنين) ودقائق البداية والنهاية.
typedef CatalogSlot = ({int weekday, int start, int end});

/// فوج جارٍ بمواعيده.
class CatalogGroup {
  const CatalogGroup({
    required this.subjectId,
    required this.number,
    required this.slots,
  });

  final String subjectId;
  final int number;
  final List<CatalogSlot> slots;
}

/// نشاط كتبه المدير.
class CatalogActivity {
  const CatalogActivity({
    required this.id,
    required this.title,
    required this.body,
    required this.date,
    required this.image,
  });

  final String id;
  final String title;
  final String body;
  final String? date;
  final Uint8List? image;
}

/// محتوى المدرسة العام.
class PublicCatalog {
  const PublicCatalog({
    required this.schoolName,
    required this.subjects,
    required this.groups,
    required this.activities,
  });

  factory PublicCatalog.fromJson(Map<String, Object?> json) {
    List<Map<String, Object?>> items(Object? value) => [
      for (final item in (value as List?) ?? const [])
        (item as Map).cast<String, Object?>(),
    ];
    int number(Object? value) => (value as num?)?.toInt() ?? 0;
    Uint8List? image(Object? value) {
      if (value is! String || value.isEmpty) return null;
      try {
        return base64Decode(value);
      } on FormatException {
        return null;
      }
    }

    return PublicCatalog(
      schoolName: json['school'] as String? ?? '',
      subjects: [
        for (final s in items(json['subjects']))
          CatalogSubject(
            id: s['id']! as String,
            name: s['name'] as String? ?? '',
            level: s['level'] as String? ?? '',
            priceMin: number(s['price_min']),
            priceMax: number(s['price_max']),
          ),
      ],
      groups: [
        for (final g in items(json['groups']))
          CatalogGroup(
            subjectId: g['subject_id']! as String,
            number: number(g['number']),
            slots: [
              for (final t in items(g['slots']))
                (
                  weekday: number(t['weekday']),
                  start: number(t['start']),
                  end: number(t['end']),
                ),
            ],
          ),
      ],
      activities: [
        for (final a in items(json['activities']))
          CatalogActivity(
            id: a['id']! as String,
            title: a['title'] as String? ?? '',
            body: a['body'] as String? ?? '',
            date: a['date'] as String?,
            image: image(a['image']),
          ),
      ],
    );
  }

  final String schoolName;
  final List<CatalogSubject> subjects;
  final List<CatalogGroup> groups;
  final List<CatalogActivity> activities;

  List<CatalogGroup> groupsOf(String subjectId) => [
    for (final g in groups)
      if (g.subjectId == subjectId) g,
  ];
}

/// ردّ الخادم على طلب الزائر.
enum VisitRequestResult { sent, badPhone, badSubject, busy }

/// تعذّر الوصول إلى خادم المدرسة؛ [message] للعرض.
class CatalogException implements Exception {
  const CatalogException(this._message);

  final String _message;

  /// بلغة التطبيق.
  String get message => tr(_message);

  @override
  String toString() => message;
}

/// ما يتاح بلا دخول: قراءة المحتوى العام وإرسال طلب زائر.
abstract interface class PublicCatalogSource {
  Future<PublicCatalog> fetch();

  Future<VisitRequestResult> sendVisitRequest({
    required String subjectId,
    required String phone,
    String name = '',
    String note = '',
  });
}

/// بالمفتاح العام للمدرسة وحده (دالتا `public_catalog` و`submit_visit_request`).
class HttpPublicCatalog implements PublicCatalogSource {
  HttpPublicCatalog(
    this.config, {
    http.Client? client,
    this.timeout = const Duration(seconds: 25),
  }) : _client = client ?? http.Client();

  final AppConfig config;
  final http.Client _client;
  final Duration timeout;

  static const String _offline = 'تعذّر الاتصال بالمدرسة. تحقق من الإنترنت';

  Future<Object?> _call(String function, Map<String, Object?> body) async {
    if (!config.isConfigured) {
      throw const CatalogException('هذا الجهاز غير مربوط بمدرسة');
    }
    final base = config.supabaseUrl.replaceAll(RegExp(r'/+$'), '');
    final http.Response response;
    try {
      response = await _client
          .post(
            Uri.parse('$base/rest/v1/rpc/$function'),
            headers: {
              'apikey': config.supabaseAnonKey,
              // مفاتيح `sb_publishable_` ليست رمز JWT فلا تُرسل في Authorization.
              if (config.supabaseAnonKey.startsWith('eyJ'))
                'Authorization': 'Bearer ${config.supabaseAnonKey}',
              'Content-Type': 'application/json',
            },
            body: jsonEncode(body),
          )
          .timeout(timeout);
    } on Object {
      throw const CatalogException(_offline);
    }
    if (response.statusCode == 404) {
      throw const CatalogException('لم تُفعِّل المدرسة هذه الصفحة بعد');
    }
    if (response.statusCode != 200) {
      throw const CatalogException('تعذّر تحميل بيانات المدرسة. أعد المحاولة');
    }
    try {
      return jsonDecode(utf8.decode(response.bodyBytes));
    } on FormatException {
      throw const CatalogException('ردّ غير مفهوم من خادم المدرسة');
    }
  }

  @override
  Future<PublicCatalog> fetch() async {
    final json = await _call('public_catalog', const {});
    if (json is! Map) {
      throw const CatalogException('ردّ غير مفهوم من خادم المدرسة');
    }
    return PublicCatalog.fromJson(json.cast<String, Object?>());
  }

  @override
  Future<VisitRequestResult> sendVisitRequest({
    required String subjectId,
    required String phone,
    String name = '',
    String note = '',
  }) async {
    final reply = await _call('submit_visit_request', {
      'p_subject_id': subjectId,
      'p_name': name,
      'p_phone': phone,
      'p_note': note,
    });
    return switch (reply) {
      'ok' => VisitRequestResult.sent,
      'phone' => VisitRequestResult.badPhone,
      'subject' => VisitRequestResult.badSubject,
      'busy' => VisitRequestResult.busy,
      _ => throw const CatalogException('ردّ غير مفهوم من خادم المدرسة'),
    };
  }
}
