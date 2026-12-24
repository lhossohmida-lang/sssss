import 'package:flutter_test/flutter_test.dart';
import 'package:school_assistant/school_assistant.dart';
import 'package:school_core/school_core.dart';
import 'package:supabase_flutter/supabase_flutter.dart'
    show FunctionException, FunctionsFetchException;

void main() {
  test(
    'sends only the conversation contract to the Supabase function',
    () async {
      String? functionName;
      Map<String, Object?>? sentBody;
      final client = SupabaseAssistantModelClient.withInvoker((
        name,
        body,
      ) async {
        functionName = name;
        sentBody = body;
        return {
          'content': 'وجدت النتيجة.',
          'toolCalls': [
            {
              'id': 'call-1',
              'name': 'search_students',
              'arguments': '{"query":"أمين"}',
            },
          ],
        };
      });

      final result = await client.complete(
        role: UserRole.parent,
        messages: const [
          AssistantMessage(role: 'user', content: 'ابحث عن أمين'),
        ],
        tools: const [
          AssistantToolDefinition(
            name: 'search_students',
            description: 'بحث ضمن نطاق الحساب',
            parameters: {'type': 'object'},
          ),
        ],
      );

      expect(functionName, 'assistant');
      expect(sentBody, containsPair('role', 'parent'));
      expect(sentBody, isNot(contains('apiKey')));
      expect(result.content, 'وجدت النتيجة.');
      expect(result.toolCalls.single.arguments, {'query': 'أمين'});
    },
  );

  test('maps network failures to an unavailable state', () async {
    final client = SupabaseAssistantModelClient.withInvoker((_, _) async {
      throw StateError('offline');
    });

    await expectLater(
      client.complete(
        role: UserRole.owner,
        messages: const [AssistantMessage(role: 'user', content: 'مرحبا')],
        tools: const [],
      ),
      throwsA(isA<AssistantUnavailableException>()),
    );
  });

  test(
    'explains rate limits, timeouts and an unconfigured assistant',
    () async {
      Future<String> messageFor(int status) async {
        final client = SupabaseAssistantModelClient.withInvoker((_, _) async {
          throw FunctionException(status: status);
        });
        try {
          await client.complete(
            role: UserRole.parent,
            messages: const [AssistantMessage(role: 'user', content: 'مرحبا')],
            tools: const [],
          );
        } on AssistantUnavailableException catch (error) {
          return error.message;
        }
        fail('لم يُرمَ استثناء');
      }

      expect(await messageFor(429), contains('بزاف أسئلة'));
      expect(await messageFor(503), contains('ما تركّبش'));
      expect(await messageFor(504), contains('طوّل'));
      expect(await messageFor(502), contains('ما نقدرش نجاوبك'));
    },
  );

  group('انقطاع الاتصال', () {
    Future<AssistantModelResponse> ask(AssistantFunctionInvoker invoke) =>
        SupabaseAssistantModelClient.withInvoker(invoke).complete(
          role: UserRole.owner,
          messages: const [AssistantMessage(role: 'user', content: 'مرحبا')],
          tools: const [],
        );

    test('يُعاد الطلب مرة واحدة فيصل الجواب', () async {
      var calls = 0;
      final reply = await ask((_, _) async {
        if (++calls == 1) throw const FunctionsFetchException();
        return {'content': 'أهلاً'};
      });
      expect((reply.content, calls), ('أهلاً', 2));
    });

    test('انقطاع ثانٍ يقول السبب الصحيح', () async {
      var calls = 0;
      await expectLater(
        ask((_, _) async {
          calls++;
          throw const FunctionsFetchException();
        }),
        throwsA(
          isA<AssistantUnavailableException>().having(
            (e) => e.message,
            'message',
            contains('تقطع الاتصال'),
          ),
        ),
      );
      expect(calls, 2);
    });

    test('ردّ الدالة بخطأ لا يُعاد: يستهلك من الحد', () async {
      var calls = 0;
      await expectLater(
        ask((_, _) async {
          calls++;
          throw const FunctionException(
            status: 429,
            details: {'error': 'model_daily_limit'},
          );
        }),
        throwsA(
          isA<AssistantUnavailableException>().having(
            (e) => e.message,
            'message',
            contains('تاع اليوم'),
          ),
        ),
      );
      expect(calls, 1);
    });
  });

  test('rejects malformed tool arguments', () async {
    final client = SupabaseAssistantModelClient.withInvoker((_, _) async {
      return {
        'toolCalls': [
          {'id': 'call-1', 'name': 'search_students', 'arguments': '[]'},
        ],
      };
    });

    await expectLater(
      client.complete(
        role: UserRole.parent,
        messages: const [AssistantMessage(role: 'user', content: 'ابحث')],
        tools: const [],
      ),
      throwsFormatException,
    );
  });
}
