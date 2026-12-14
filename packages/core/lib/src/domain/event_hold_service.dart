import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import 'stable_id.dart';

/// نتيجة طلب الوليّ تسجيل ابنه مؤقتاً في فعالية أو إلغاء تسجيله.
enum EventHoldResult {
  ok(
    'ok',
    'سُجّل ابنك مؤقتاً. ادفع حقوق الفعالية في المدرسة قبل انتهاء المهلة.',
  ),
  confirmed('confirmed', 'سُجّل ابنك في الفعالية.'),
  exists('exists', 'ابنك مسجّل في هذه الفعالية من قبل.'),
  full('full', 'اكتملت الأماكن'),
  closed('closed', 'التسجيل مغلق في هذه الفعالية'),
  level('level', 'هذه الفعالية لا تخص مستوى ابنك'),
  limit(
    'limit',
    'لا يمكن حجز مكان جديد لهذا الابن في هذه الفعالية؛ تواصل مع المدرسة',
  ),
  denied('denied', 'لا يمكنك تسجيل هذا التلميذ'),
  cancelled('cancelled', 'أُلغي التسجيل المؤقت.'),
  notFound('not_found', 'لا تسجيل مؤقت لإلغائه'),
  paid('paid', 'دُفع من حقوق الفعالية؛ الإلغاء من المدرسة'),
  offline('offline', 'يلزم اتصال بالإنترنت للتسجيل'),
  unavailable('unavailable', 'هذه الميزة غير متاحة بعد في مدرستك');

  const EventHoldResult(this.code, this.message);

  final String code;
  final String message;

  /// هل تغيّر شيء على الخادم (فتلزم مزامنة لتظهر الحالة الجديدة)؟
  bool get success => this == ok || this == confirmed || this == cancelled;

  /// نتيجة الخادم؛ ما لا يُعرف «غير متاح».
  static EventHoldResult fromCode(Object? code) {
    for (final value in values) {
      if (value.code == code) return value;
    }
    return unavailable;
  }
}

/// يستدعي دالة على خادم المدرسة ويعيد نصها (أو يرمي [EventHoldFailure]).
typedef EventHoldRpc = Future<Object?> Function(
  String function,
  Map<String, Object?> params,
);

/// فشل استدعاء دالة التسجيل المؤقت.
class EventHoldFailure implements Exception {
  const EventHoldFailure(this.result);

  final EventHoldResult result;
}

/// تسجيل الوليّ ابنه مؤقتاً في فعالية (وإلغاؤه) عبر دالتي الخادم `register_event_hold` و`cancel_event_hold`.
///
/// الوليّ لا يكتب صف المشارك بنفسه: الخادم يتحقق من النشر والسعة والمستوى ويحسب المهلة بوقته. بعد
/// النجاح يطلب [onChanged] مزامنة فورية ليظهر الصف في التطبيق.
class EventHoldService {
  EventHoldService(this._rpc, {this.onChanged});

  /// عميل HTTP لخادم المدرسة بجلسة المستخدم الحالية.
  factory EventHoldService.remote({
    required String url,
    required String apiKey,
    required String? Function() accessToken,
    http.Client? client,
    Duration timeout = const Duration(seconds: 15),
    Future<void> Function()? onChanged,
  }) {
    final httpClient = client ?? http.Client();
    final base = url.trim().replaceAll(RegExp(r'/+$'), '');
    Future<Object?> rpc(String function, Map<String, Object?> params) async {
      final token = accessToken();
      if (base.isEmpty || apiKey.isEmpty || token == null) {
        throw const EventHoldFailure(EventHoldResult.unavailable);
      }
      final http.Response response;
      try {
        response = await httpClient
            .post(
              Uri.parse('$base/rest/v1/rpc/$function'),
              headers: {
                'apikey': apiKey,
                'Authorization': 'Bearer $token',
                'Content-Type': 'application/json',
                'Accept': 'application/json',
              },
              body: jsonEncode(params),
            )
            .timeout(timeout);
      } on TimeoutException {
        throw const EventHoldFailure(EventHoldResult.offline);
      } on SocketException {
        throw const EventHoldFailure(EventHoldResult.offline);
      } on http.ClientException {
        throw const EventHoldFailure(EventHoldResult.offline);
      }
      // 404: خادم لم يُرحَّل إلى 0023 بعد.
      if (response.statusCode != 200) {
        throw const EventHoldFailure(EventHoldResult.unavailable);
      }
      try {
        return jsonDecode(utf8.decode(response.bodyBytes));
      } on FormatException {
        throw const EventHoldFailure(EventHoldResult.unavailable);
      }
    }

    return EventHoldService(rpc, onChanged: onChanged);
  }

  final EventHoldRpc _rpc;
  final Future<void> Function()? onChanged;

  /// يطلب تسجيل [studentId] مؤقتاً في [eventId]. معرّف الصف محسوم فيلتقي بإضافة المدير إن سبقت.
  Future<EventHoldResult> register(String eventId, String studentId) =>
      _call('register_event_hold', {
        'p_event_id': eventId,
        'p_student_id': studentId,
        'p_participant_id': StableId.eventParticipant(eventId, studentId),
      });

  /// يلغي تسجيلاً مؤقتاً لم يُدفع منه شيء.
  Future<EventHoldResult> cancel(String eventId, String studentId) async {
    final result = await _call('cancel_event_hold', {
      'p_event_id': eventId,
      'p_student_id': studentId,
    });
    return result == EventHoldResult.ok ? EventHoldResult.cancelled : result;
  }

  /// الأماكن الباقية في فعاليات منشورة ذات سعة (من الخادم: الوليّ لا يرى مشاركات غير أبنائه)؛
  /// `null` دون اتصال أو على خادم قديم، فتُخفى الأرقام.
  Future<Map<String, int>?> seatsLeft(List<String> eventIds) async {
    if (eventIds.isEmpty) return const {};
    try {
      final value = await _rpc('event_seats_left', {'p_event_ids': eventIds});
      if (value is! Map) return null;
      return {
        for (final entry in value.entries)
          if (entry.value is num) '${entry.key}': (entry.value as num).toInt(),
      };
    } on EventHoldFailure {
      return null;
    }
  }

  Future<EventHoldResult> _call(
    String function,
    Map<String, Object?> params,
  ) async {
    EventHoldResult result;
    try {
      result = EventHoldResult.fromCode(await _rpc(function, params));
    } on EventHoldFailure catch (e) {
      result = e.result;
    }
    if (result.success || result == EventHoldResult.exists) {
      try {
        await onChanged?.call();
      } on Object {
        // المزامنة الدورية تُظهر الصف لاحقاً.
      }
    }
    return result;
  }
}
