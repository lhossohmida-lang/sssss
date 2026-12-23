import 'dart:async';
import 'dart:convert';

import 'package:school_core/school_core.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'assistant_models.dart';

/// عقد استدعاء النموذج؛ يمكن استبداله بعميل وهمي أو مزوّد آخر.
abstract interface class AssistantModelClient {
  Future<AssistantModelResponse> complete({
    required UserRole role,
    required List<AssistantMessage> messages,
    required List<AssistantToolDefinition> tools,
  });
}

typedef AssistantFunctionInvoker = Future<Object?> Function(
  String functionName,
  Map<String, Object?> body,
);

/// عميل Supabase Function. مفتاح النموذج يبقى في أسرار الخادم ولا يصل هنا.
class SupabaseAssistantModelClient implements AssistantModelClient {
  SupabaseAssistantModelClient(SupabaseClient client)
    : _invoke = _supabaseInvoker(client),
      _retryDelay = const Duration(seconds: 1);

  /// ينشئ عميلاً من جلسة Supabase التي هيّأها [AppRuntime] قبل فتح الشاشة.
  factory SupabaseAssistantModelClient.fromInitializedInstance() =>
      SupabaseAssistantModelClient(Supabase.instance.client);

  /// نقطة حقن لاختبارات العقد دون تهيئة Supabase أو استخدام شبكة.
  SupabaseAssistantModelClient.withInvoker(
    this._invoke, {
    this._retryDelay = Duration.zero,
  });

  final AssistantFunctionInvoker _invoke;
  final Duration _retryDelay;

  /// أطول انتظار لجواب: فوق ميزانية الدالة (100 ث)، فلا تبقى الشاشة تنتظر اتصالاً مات.
  static const Duration timeout = Duration(seconds: 115);

  /// يستدعي الدالة، ويعيد مرة واحدة إن انقطع الاتصال (شبكة هاتف تتبدّل أثناء انتظار النموذج): طلب
  /// الجواب لا يغيّر شيئاً فإعادته آمنة.
  Future<Object?> _call(Map<String, Object?> body) async {
    for (var attempt = 0; ; attempt++) {
      try {
        return await _invoke('assistant', body).timeout(timeout);
      } on TimeoutException {
        throw AssistantUnavailableException(
          tr('تأخّر النموذج في الرد. حاول مرة أخرى.'),
        );
      } on FunctionException catch (error) {
        if (error.status != 0) {
          throw AssistantUnavailableException(_unavailableMessage(error));
        }
      } on Object {
        // لم يصل الطلب أو لم يرجع جوابه: كالانقطاع.
      }
      if (attempt > 0) {
        throw AssistantUnavailableException(
          tr('انقطع الاتصال قبل وصول الجواب. تحقق من الإنترنت ثم أعد السؤال.'),
        );
      }
      await Future<void>.delayed(_retryDelay);
    }
  }

  @override
  Future<AssistantModelResponse> complete({
    required UserRole role,
    required List<AssistantMessage> messages,
    required List<AssistantToolDefinition> tools,
  }) async {
    final body = <String, Object?>{
      'role': role.code,
      'messages': [for (final message in messages) message.toJson()],
      'tools': [for (final tool in tools) tool.toJson()],
    };
    try {
      final raw = await _call(body);
      if (raw is! Map) throw const FormatException('استجابة المساعد غير صالحة');
      final content = raw['content'];
      if (content != null && content is! String) {
        throw const FormatException('نص استجابة المساعد غير صالح');
      }
      final calls = raw['toolCalls'];
      if (calls != null && calls is! List) {
        throw const FormatException('قائمة أدوات المساعد غير صالحة');
      }
      return AssistantModelResponse(
        content: content as String?,
        toolCalls: [
          for (final call in (calls as List? ?? const [])) _parseToolCall(call),
        ],
      );
    } on AssistantUnavailableException {
      rethrow;
    } on FormatException {
      rethrow;
    } on Object {
      throw const AssistantUnavailableException();
    }
  }

  AssistantToolCall _parseToolCall(Object? raw) {
    if (raw is! Map || raw['id'] is! String || raw['name'] is! String) {
      throw const FormatException('نداء أداة المساعد غير صالح');
    }
    final arguments = raw['arguments'];
    final Map<String, Object?> decoded;
    if (arguments is String) {
      final value = jsonDecode(arguments);
      if (value is! Map) {
        throw const FormatException('مدخلات أداة المساعد غير صالحة');
      }
      decoded = Map<String, Object?>.from(value);
    } else if (arguments is Map) {
      decoded = Map<String, Object?>.from(arguments);
    } else {
      throw const FormatException('مدخلات أداة المساعد غير صالحة');
    }
    return AssistantToolCall(
      id: raw['id']! as String,
      name: raw['name']! as String,
      arguments: decoded,
    );
  }
}

/// رسالة تناسب ردّ الدالة: الحدّ اليومي المجاني، وزحام النموذج، ومهلته، وإعداد ناقص.
String _unavailableMessage(FunctionException error) {
  final details = error.details;
  final code = details is Map ? details['error'] : null;
  return switch (error.status) {
    429 when code == 'model_daily_limit' => tr(
      'انتهت الأسئلة المجانية لهذا اليوم، ويعود المساعد غداً. عدد التلاميذ والمقبوضات والغيابات يجيب عنها التطبيق دائماً.',
    ),
    429 => tr('تجاوز المساعد حدّ الطلبات المسموح به مؤقتاً. حاول بعد دقيقة.'),
    504 => tr('تأخّر النموذج في الرد. حاول مرة أخرى.'),
    503 => tr('المساعد غير مهيّأ في هذه المدرسة بعد.'),
    _ => tr('المساعد غير متاح الآن. حاول لاحقاً.'),
  };
}

AssistantFunctionInvoker _supabaseInvoker(SupabaseClient client) =>
    (String functionName, Map<String, Object?> body) async =>
        (await client.functions.invoke(functionName, body: body)).data;
