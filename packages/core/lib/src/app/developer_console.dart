import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../auth/credentials.dart';
import '../domain/phone.dart';
import 'school_directory.dart';
import 'school_feature_keys.dart';
import 'school_license.dart';

/// سبب رفض طلب من واجهة المطوّر.
enum DeveloperFailure {
  denied('كلمة سر المطوّر غير صحيحة'),
  rateLimited('محاولات خاطئة كثيرة، انتظر عشر دقائق ثم أعد المحاولة'),
  notConfigured(
    'لم تُضبط كلمة سر المطوّر بعد: أنشئ سرّ DEVELOPER_PASSWORD في GitHub ثم شغّل directory-deploy',
  ),
  invalid('البيانات غير صالحة'),
  notFound('لم يُعثر عليها (ربما حُذفت)'),
  offline('تعذّر الاتصال، تحقق من الإنترنت ثم أعد المحاولة'),
  unavailable('الخادم غير متاح الآن، أعد المحاولة بعد قليل');

  const DeveloperFailure(this.message);

  final String message;

  static DeveloperFailure fromCode(String code) => switch (code) {
    'denied' => denied,
    'rate_limited' => rateLimited,
    'not_configured' => notConfigured,
    'invalid' || 'weak' || 'invalid_days' => invalid,
    'not_found' => notFound,
    _ => unavailable,
  };
}

class DeveloperException implements Exception {
  const DeveloperException(this.failure);

  final DeveloperFailure failure;

  String get message => failure.message;

  @override
  String toString() => 'DeveloperException(${failure.name})';
}

/// نوع دفعة مدرسة: العربون (شهر)، والباقي (نهائي)، وأخرى (تُسجَّل فقط).
enum PaymentKind {
  deposit('deposit', 'عربون'),
  remainder('remainder', 'الباقي'),
  other('other', 'دفعة أخرى');

  const PaymentKind(this.code, this.label);

  final String code;
  final String label;

  static PaymentKind fromCode(Object? code) =>
      values.firstWhere((k) => k.code == code, orElse: () => other);
}

/// دفعة سجّلها المطوّر لمدرسة.
class SchoolPayment {
  const SchoolPayment({
    required this.id,
    required this.amount,
    required this.kind,
    required this.paidAt,
    this.note,
  });

  final String id;
  final int amount;
  final PaymentKind kind;
  final DateTime paidAt;
  final String? note;
}

/// مدرسة كما تراها واجهة المطوّر: ترخيصها وما دفعته.
class DeveloperSchool {
  const DeveloperSchool({
    required this.slug,
    required this.name,
    required this.url,
    required this.key,
    required this.perpetual,
    required this.paid,
    required this.payments,
    this.licenseUntil,
    this.createdAt,
    this.features = SchoolFeatureSwitches.none,
  });

  final String slug;
  final String name;
  final String url;

  /// المفتاح العام لخادم المدرسة.
  final String key;
  final bool perpetual;
  final DateTime? licenseUntil;
  final DateTime? createdAt;

  /// مجموع ما دفعته (دج).
  final int paid;
  final List<SchoolPayment> payments;

  /// ما غيّره المطوّر لهذه المدرسة من الميزات.
  final SchoolFeatureSwitches features;

  /// هل انتهى شهر العربون (التطبيقات متوقفة)؟
  bool expiredAt(DateTime now) =>
      !perpetual && licenseUntil != null && !licenseUntil!.isAfter(now);

  static DeveloperSchool? tryParse(Object? row) {
    if (row is! Map) return null;
    final slug = row['slug'];
    final name = row['name'];
    final url = row['url'];
    final key = row['key'];
    if (slug is! String ||
        name is! String ||
        url is! String ||
        key is! String) {
      return null;
    }
    final payments = row['payments'];
    return DeveloperSchool(
      slug: slug,
      name: name,
      url: url,
      key: key,
      perpetual: row['license_state'] == 'perpetual',
      licenseUntil: _time(row['license_until']),
      createdAt: _time(row['created_at']),
      paid: (row['paid'] as num?)?.toInt() ?? 0,
      features: SchoolFeatureSwitches.parse(row['features']),
      payments: [
        if (payments is List)
          for (final p in payments)
            if (p is Map && p['id'] is String && p['amount'] is num)
              SchoolPayment(
                id: p['id'] as String,
                amount: (p['amount'] as num).toInt(),
                kind: PaymentKind.fromCode(p['kind']),
                paidAt: _time(p['paid_at']) ?? DateTime(2000),
                note: p['note'] as String?,
              ),
      ],
    );
  }
}

/// طلب استعادة كلمة سر وصل المطوّر من خادم مدرسة.
class RecoveryRequest {
  const RecoveryRequest({
    required this.id,
    required this.requestId,
    required this.token,
    required this.name,
    required this.role,
    required this.phone,
    required this.createdAt,
    required this.schoolName,
    required this.schoolUrl,
    required this.schoolKey,
  });

  final String id;
  final String requestId;
  final String token;
  final String name;
  final String role;
  final String phone;
  final DateTime createdAt;
  final String schoolName;
  final String schoolUrl;
  final String schoolKey;

  String get roleLabel => switch (role) {
    'owner' => 'صاحب المدرسة',
    'worker' => 'عامل',
    'teacher' => 'أستاذ',
    'parent' => 'وليّ',
    _ => role,
  };

  static RecoveryRequest? tryParse(Object? row) {
    if (row is! Map) return null;
    final fields = [
      'id',
      'request_id',
      'token',
      'name',
      'role',
      'phone',
      'school_name',
      'school_url',
      'school_key',
    ];
    if (fields.any((f) => row[f] is! String)) return null;
    return RecoveryRequest(
      id: row['id'] as String,
      requestId: row['request_id'] as String,
      token: row['token'] as String,
      name: row['name'] as String,
      role: row['role'] as String,
      phone: row['phone'] as String,
      createdAt: _time(row['created_at']) ?? DateTime(2000),
      schoolName: row['school_name'] as String,
      schoolUrl: row['school_url'] as String,
      schoolKey: row['school_key'] as String,
    );
  }
}

/// من جرّب البرنامج وترك اسمه ورقمه (10.69).
class TrialLead {
  const TrialLead({
    required this.device,
    required this.name,
    required this.phone,
    required this.startedAt,
    required this.followed,
    this.contactAt,
    this.trialDays = LicenseTerms.trialDays,
  });

  /// بصمة الجهاز عند الدليل (لتعليم المتابعة).
  final String device;
  final String name;
  final String phone;

  /// أول بدء للتجربة على جهازه.
  final DateTime startedAt;
  final DateTime? contactAt;

  /// علّمه المطوّر «تمّت المتابعة».
  final bool followed;

  /// مدة تجربته بالأيام (الافتراضية ثلاثة، ويغيّرها المطوّر لهذا الشخص).
  final int trialDays;

  /// موعد انتهاء تجربته.
  DateTime get endsAt => startedAt.add(Duration(days: trialDays));

  bool activeAt(DateTime now) => endsAt.isAfter(now);

  /// رسالة واتساب جاهزة له.
  String get message =>
      'السلام عليكم $name،\n'
      'معك صاحب برنامج إدارة المدرسة. رأيت أنك جرّبت البرنامج، كيف وجدته؟ '
      'هل تحتاج مساعدة أو لديك سؤال؟';

  /// رابط واتساب إلى رقمه (بصيغة 213)، أو `null` لرقم غير صالح.
  Uri? get whatsapp {
    if (!PhoneNumbers.isValid(phone)) return null;
    final local = PhoneNumbers.normalize(phone);
    return Uri.https('wa.me', '/213${local.substring(1)}', {'text': message});
  }

  static TrialLead? tryParse(Object? row) {
    if (row is! Map) return null;
    final device = row['device'];
    final name = row['name'];
    final phone = row['phone'];
    final started = _time(row['started_at']);
    if (device is! String ||
        name is! String ||
        phone is! String ||
        started == null) {
      return null;
    }
    return TrialLead(
      device: device,
      name: name,
      phone: phone,
      startedAt: started,
      contactAt: _time(row['contact_at']),
      followed: row['followed'] == true,
      trialDays:
          TrialStore.validDays((row['trial_days'] as num?)?.toInt()) ??
          LicenseTerms.trialDays,
    );
  }
}

/// كل ما تعرضه واجهة المطوّر.
class DeveloperOverview {
  const DeveloperOverview({
    required this.now,
    required this.schools,
    required this.recoveries,
    this.trials = const [],
    this.anonymousTrials = 0,
  });

  /// وقت الدليل (لا ساعة الجهاز).
  final DateTime now;
  final List<DeveloperSchool> schools;
  final List<RecoveryRequest> recoveries;

  /// من جرّبوا وتركوا أسماءهم وأرقامهم، الأحدث أولاً.
  final List<TrialLead> trials;

  /// تجارب بلا اسم ولا رقم (من إصدار سابق ولم يفتحوا التطبيق بعده، أو لم يكملوا).
  final int anonymousTrials;

  int get totalPaid => schools.fold(0, (sum, s) => sum + s.paid);
}

/// الحساب الذي وُضعت له كلمة سر مؤقتة.
class RecoveredAccount {
  const RecoveredAccount({
    required this.name,
    required this.login,
    required this.phone,
    required this.password,
  });

  final String name;

  /// ما يكتبه في خانة الدخول (اسمه، أو رقم هاتفه لصاحب المدرسة).
  final String login;
  final String? phone;
  final String password;

  /// رسالة واتساب جاهزة لصاحب الحساب.
  String get message =>
      'السلام عليكم $name،\n'
      'كلمة السر المؤقتة لدخولك: $password\n'
      'ادخل بـ «$login» وهذه الكلمة، ثم اختر كلمة سر جديدة فوراً.';

  /// رابط واتساب إلى رقمه (بصيغة 213)، أو `null` دون رقم.
  Uri? get whatsapp {
    final local = phone;
    if (local == null || local.length != 10 || !local.startsWith('0')) {
      return null;
    }
    return Uri.https('wa.me', '/213${local.substring(1)}', {'text': message});
  }
}

/// واجهة المطوّر عبر دليل المدارس: كل دالة تتحقق من كلمة سر المطوّر.
class DeveloperConsole {
  DeveloperConsole(
    this.config, {
    http.Client? client,
    this.timeout = const Duration(seconds: 20),
  }) : _client = client ?? http.Client();

  final DirectoryConfig config;
  final Duration timeout;
  final http.Client _client;

  Future<DeveloperOverview> overview(String password) async {
    final json = await _call('dev_overview', {'p_key': password});
    return DeveloperOverview(
      now: _time(json['now']) ?? DateTime.now(),
      schools: [
        if (json['schools'] is List)
          for (final row in json['schools'] as List)
            ?DeveloperSchool.tryParse(row),
      ],
      recoveries: [
        if (json['recoveries'] is List)
          for (final row in json['recoveries'] as List)
            ?RecoveryRequest.tryParse(row),
      ],
      trials: [
        if (json['trials'] is List)
          for (final row in json['trials'] as List) ?TrialLead.tryParse(row),
      ],
      anonymousTrials: (json['anonymous_trials'] as num?)?.toInt() ?? 0,
    );
  }

  /// يعلّم من جرّب «تمّت المتابعة» (أو يلغيه).
  Future<void> followTrial(
    String password,
    String device, {
    required bool followed,
  }) => _call('dev_follow_trial', {
    'p_key': password,
    'p_device': device,
    'p_followed': followed,
  });

  /// يضبط مدة تجربة شخص بالأيام (1–365). يطبّقها تطبيقه حين يفتحه وهو متصل بالإنترنت، ولو كانت تجربته انتهت.
  Future<void> setTrialDays(String password, String device, int days) => _call(
    'dev_set_trial_days',
    {'p_key': password, 'p_device': device, 'p_days': days},
  );

  /// يسجّل دفعة: العربون يعطي شهراً، والباقي يجعل البرنامج نهائياً.
  Future<DeveloperSchool> recordPayment(
    String password, {
    required String slug,
    required int amount,
    required PaymentKind kind,
    String? note,
  }) async => _school(
    await _call('dev_record_payment', {
      'p_key': password,
      'p_slug': slug,
      'p_amount': amount,
      'p_kind': kind.code,
      'p_note': note,
    }),
  );

  Future<DeveloperSchool> deletePayment(String password, String id) async =>
      _school(
        await _call('dev_delete_payment', {'p_key': password, 'p_id': id}),
      );

  /// يشغّل ميزة لمدرسة أو يوقفها؛ `null` يعيدها إلى قيمتها الافتراضية. تصل التطبيقات عند فحص ترخيصها التالي.
  Future<DeveloperSchool> setFeature(
    String password, {
    required String slug,
    required SchoolFeatureKey feature,
    required bool? value,
  }) async => _school(
    await _call('dev_set_feature', {
      'p_key': password,
      'p_slug': slug,
      'p_feature': feature.id,
      'p_value': value,
    }),
  );

  /// يضبط الترخيص يدوياً: نهائي، أو حتى [until] (موعد مضى يوقف المدرسة الآن).
  Future<DeveloperSchool> setLicense(
    String password, {
    required String slug,
    required bool perpetual,
    DateTime? until,
  }) async => _school(
    await _call('dev_set_license', {
      'p_key': password,
      'p_slug': slug,
      'p_state': perpetual ? 'perpetual' : 'deposit',
      'p_until': perpetual ? null : until?.toUtc().toIso8601String(),
    }),
  );

  Future<void> resolveRecovery(
    String password,
    String id, {
    required bool done,
  }) => _call('dev_resolve_recovery', {
    'p_key': password,
    'p_id': id,
    'p_status': done ? 'done' : 'dismissed',
  });

  /// يسجّل هذا الجهاز (معرّف تثبيت Firebase) لتصله إشعارات الطلبات.
  Future<void> registerDevice(String password, String installationId) => _call(
    'dev_register_device',
    {'p_key': password, 'p_installation': installationId},
  );

  /// يضع كلمة سر مؤقتة لصاحب الطلب على خادم مدرسته، ثم يُنهي الطلب في الدليل.
  Future<RecoveredAccount> completeRecovery(
    String password,
    RecoveryRequest request, {
    String? temporaryPassword,
  }) async {
    final chosen = temporaryPassword ?? LoginCredentials.generatePassword();
    final result = await _rpc(
      request.schoolUrl,
      request.schoolKey,
      'complete_password_recovery',
      {
        'p_request': request.requestId,
        'p_token': request.token,
        'p_password': chosen,
      },
    );
    if (result is! Map || result['ok'] != true) {
      final code = result is Map ? result['error'] : null;
      throw DeveloperException(
        code == 'invalid'
            ? DeveloperFailure.notFound
            : DeveloperFailure.fromCode('$code'),
      );
    }
    await resolveRecovery(password, request.id, done: true);
    final email = result['email'] as String? ?? '';
    final name = result['name'] as String? ?? request.name;
    return RecoveredAccount(
      name: name,
      login: LoginCredentials.displayLogin(email, name: name),
      phone: result['phone'] as String? ?? request.phone,
      password: chosen,
    );
  }

  DeveloperSchool _school(Map<String, Object?> json) {
    final school = DeveloperSchool.tryParse(json['school']);
    if (school == null) {
      throw const DeveloperException(DeveloperFailure.unavailable);
    }
    return school;
  }

  Future<Map<String, Object?>> _call(
    String name,
    Map<String, Object?> body,
  ) async {
    final result = await _rpc(config.url, config.key, name, body);
    if (result is! Map) {
      throw const DeveloperException(DeveloperFailure.unavailable);
    }
    final error = result['error'];
    if (error is String) {
      throw DeveloperException(DeveloperFailure.fromCode(error));
    }
    return result.cast<String, Object?>();
  }

  Future<Object?> _rpc(
    String url,
    String key,
    String name,
    Map<String, Object?> body,
  ) async {
    final http.Response response;
    try {
      response = await _client
          .post(
            Uri.parse(
              '${url.replaceAll(RegExp(r'/+$'), '')}/rest/v1/rpc/$name',
            ),
            headers: {
              'apikey': key,
              if (key.startsWith('eyJ')) 'Authorization': 'Bearer $key',
              'Content-Type': 'application/json',
              'Accept': 'application/json',
            },
            body: jsonEncode(body),
          )
          .timeout(timeout);
    } on TimeoutException {
      throw const DeveloperException(DeveloperFailure.offline);
    } on SocketException {
      throw const DeveloperException(DeveloperFailure.offline);
    } on http.ClientException {
      throw const DeveloperException(DeveloperFailure.offline);
    }
    if (response.statusCode == 429 || response.body.contains('rate_limited')) {
      throw const DeveloperException(DeveloperFailure.rateLimited);
    }
    if (response.statusCode != 200) {
      throw const DeveloperException(DeveloperFailure.unavailable);
    }
    try {
      return jsonDecode(utf8.decode(response.bodyBytes));
    } on FormatException {
      throw const DeveloperException(DeveloperFailure.unavailable);
    }
  }

  void close() => _client.close();
}

DateTime? _time(Object? value) =>
    value is String ? DateTime.tryParse(value)?.toLocal() : null;
