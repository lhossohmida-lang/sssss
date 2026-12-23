import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:school_assistant/school_assistant.dart';
import 'package:school_core/school_core.dart';

void main() {
  late AppDatabase db;
  late SyncWriter writer;
  late AuthSession session;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    writer = SyncWriter(
      db,
      actor: () => const Actor(userId: 'parent-1', userName: 'ولي'),
      clock: () => 100,
      idGenerator: () => 'test-id',
    );
    session = AuthSession(
      const AccountRecord(
        id: 'parent-1',
        email: 'parent@school.local',
        role: UserRole.parent,
      ),
    );
  });

  tearDown(() => db.close());

  AssistantService createAssistant(
    _QueueModel model,
    Iterable<AssistantTool> tools,
  ) => AssistantService(
    session: session,
    db: db,
    writer: writer,
    model: model,
    tools: tools,
    clock: () => DateTime(2026, 11, 14),
  );

  test(
    'does not perform a write before confirmation and cancellation is final',
    () async {
      final model = _QueueModel([
        const AssistantModelResponse(
          toolCalls: [
            AssistantToolCall(
              id: 'call-1',
              name: 'request_change',
              arguments: {},
            ),
          ],
        ),
        const AssistantModelResponse(content: 'تم الإلغاء دون تغيير.'),
      ]);
      final tool = _ActionTool();
      final assistant = createAssistant(model, [tool]);

      final reply = await assistant.ask('أرسل طلباً');
      expect(reply.actions, hasLength(1));
      expect(tool.writes, 0);
      await expectLater(assistant.ask('سؤال آخر'), throwsStateError);

      final cancelled = await assistant.confirmAction(
        reply.actions.single.id,
        confirmed: false,
      );
      expect(cancelled.text, contains('أُلغي'));
      expect(tool.writes, 0);
      await expectLater(
        assistant.confirmAction(reply.actions.single.id, confirmed: true),
        throwsStateError,
      );
      await assistant.ask('تابع');
      expect(
        model.lastMessages
            .lastWhere((message) => message.role == 'tool')
            .toolCallId,
        'call-1',
      );
    },
  );

  test('executes a pending action once after confirmation', () async {
    final model = _QueueModel([
      const AssistantModelResponse(
        toolCalls: [
          AssistantToolCall(
            id: 'call-2',
            name: 'request_change',
            arguments: {},
          ),
        ],
      ),
      const AssistantModelResponse(content: 'اكتمل الطلب.'),
    ]);
    final tool = _ActionTool();
    final assistant = createAssistant(model, [tool]);

    final pending = await assistant.ask('اقترح تغييراً');
    expect(tool.writes, 0);
    await assistant.confirmAction(pending.actions.single.id, confirmed: true);
    expect(tool.writes, 1);
    await expectLater(
      assistant.confirmAction(pending.actions.single.id, confirmed: true),
      throwsStateError,
    );

    final reply = await assistant.ask('تابع');
    expect(reply.text, 'اكتمل الطلب.');
    expect(
      model.lastMessages
          .lastWhere((message) => message.role == 'tool')
          .toolCallId,
      'call-2',
    );
  });

  test('rejects multiple tool calls without executing any', () async {
    final model = _QueueModel([
      const AssistantModelResponse(
        toolCalls: [
          AssistantToolCall(
            id: 'call-a',
            name: 'request_change',
            arguments: {},
          ),
          AssistantToolCall(
            id: 'call-b',
            name: 'request_change',
            arguments: {},
          ),
        ],
      ),
      const AssistantModelResponse(content: 'أعد المحاولة بأداة واحدة.'),
    ]);
    final tool = _ActionTool();
    final reply = await createAssistant(model, [tool]).ask('غيّر الموعد');

    expect(reply.text, 'أعد المحاولة بأداة واحدة.');
    expect(tool.executions, 0);
    expect(
      model.lastMessages.where((message) => message.role == 'tool'),
      hasLength(2),
    );
  });

  test('limits prompt size before contacting the model', () async {
    final model = _QueueModel([]);
    final assistant = createAssistant(model, const []);

    await expectLater(
      assistant.ask('س' * (AssistantService.maxInputLength + 1)),
      throwsArgumentError,
    );
    expect(model.requests, 0);
  });

  test(
    'shrinks old tool results so the conversation fits the server limit',
    () async {
      AssistantModelResponse call(String id) => AssistantModelResponse(
        toolCalls: [AssistantToolCall(id: id, name: 'big_read', arguments: {})],
      );
      final model = _QueueModel([
        call('c1'),
        call('c2'),
        call('c3'),
        call('c4'),
        const AssistantModelResponse(content: 'انتهيت'),
      ]);
      final assistant = createAssistant(model, [_BigTool()]);

      final reply = await assistant.ask('اقرأ كل شيء');

      expect(reply.text, 'انتهيت');
      final messages = model.lastMessages;
      final results = messages.where((m) => m.role == 'tool').toList();
      expect(results, hasLength(4));
      // أحدث نتيجة كاملة، وما قبلها اختُصر حتى اتسعت المحادثة.
      expect(results.last.content, hasLength(_BigTool.size));
      expect(results.first.content, contains('omitted'));
      final total = messages.fold<int>(
        0,
        (sum, m) =>
            sum +
            (m.content?.length ?? 0) +
            m.toolCalls.fold<int>(0, (s, c) => s + c.name.length + 2),
      );
      expect(total, lessThanOrEqualTo(AssistantService.maxHistoryChars));
      // كل نتيجة ما زالت مقترنة بنداء، فلا يرفض الخادم الترتيب.
      final callIds = {
        for (final m in messages)
          for (final c in m.toolCalls) c.id,
      };
      expect({for (final m in results) m.toolCallId}, callIds);
    },
  );

  group('الجواب المحلي وأرقام المدرسة مع السؤال', () {
    var now = DateTime(2026, 11, 14, 10);
    AssistantService staff(AssistantModelClient model) => AssistantService(
      session: AuthSession(
        const AccountRecord(
          id: 'owner-1',
          email: 'owner@school.local',
          role: UserRole.owner,
        ),
      ),
      db: db,
      writer: writer,
      model: model,
      tools: createLocalAssistantTools(),
      quickAnswers: const QuickAnswers(),
      clock: () => now,
    );

    test('سؤال معروف: جواب بلا طلب للنموذج، ويبقى في المحادثة', () async {
      final model = _QueueModel([const AssistantModelResponse(content: 'نعم')]);
      final assistant = staff(model);

      expect(
        (await assistant.ask('شحال من تلميذ عندنا')).text,
        'عدد التلاميذ المسجَّلين: 0.',
      );
      expect(model.requests, 0);

      await assistant.ask('هل هذا كثير؟');
      expect(model.requests, 1);
      expect(
        model.lastMessages.map((m) => m.content),
        containsAllInOrder([
          'شحال من تلميذ عندنا',
          'عدد التلاميذ المسجَّلين: 0.',
        ]),
      );
    });

    test(
      'سؤال آخر: الأرقام مرفقة فيكفي طلب واحد، وتُجدَّد بعد مدتها',
      () async {
        now = DateTime(2026, 11, 14, 10);
        final model = _QueueModel([
          for (var i = 0; i < 3; i++)
            const AssistantModelResponse(content: 'رد'),
        ]);
        final assistant = staff(model);
        int overviews() => model.lastMessages
            .where(
              (m) =>
                  m.role == 'tool' &&
                  (m.content?.contains('received_today_dzd') ?? false),
            )
            .length;

        await assistant.ask('كيف حال المدرسة هذا الأسبوع؟');
        expect((model.requests, overviews()), (1, 1));
        final messages = model.lastMessages;
        expect(messages.map((m) => m.role), ['user', 'assistant', 'tool']);
        expect(messages[1].toolCalls.single.name, 'school_overview');
        expect(messages[2].toolCallId, messages[1].toolCalls.single.id);

        now = now.add(const Duration(minutes: 1));
        await assistant.ask('ولماذا؟');
        expect((model.requests, overviews()), (2, 1));

        now = now.add(const Duration(minutes: 5));
        await assistant.ask('والآن؟');
        expect((model.requests, overviews()), (3, 2));
      },
    );

    test('سؤال فشل لا يبقى في المحادثة ولا يتكرر عند إعادته', () async {
      now = DateTime(2026, 11, 14, 10);
      final model = _FailingOnce();
      final assistant = staff(model);
      await expectLater(
        assistant.ask('كيف حال المدرسة؟'),
        throwsA(isA<AssistantUnavailableException>()),
      );
      await assistant.ask('كيف حال المدرسة؟');
      expect(model.lastMessages.where((m) => m.role == 'user'), hasLength(1));
      // الأرقام أُرفقت مع المحاولة الثانية أيضاً.
      expect(model.lastMessages.where((m) => m.role == 'tool'), hasLength(1));
    });
  });
}

class _FailingOnce implements AssistantModelClient {
  var _failed = false;
  List<AssistantMessage> lastMessages = const [];

  @override
  Future<AssistantModelResponse> complete({
    required UserRole role,
    required List<AssistantMessage> messages,
    required List<AssistantToolDefinition> tools,
  }) async {
    lastMessages = List.of(messages);
    if (!_failed) {
      _failed = true;
      throw const AssistantUnavailableException('انقطع');
    }
    return const AssistantModelResponse(content: 'رد');
  }
}

class _BigTool implements AssistantTool {
  static const int size = 14000;

  @override
  AssistantToolDefinition get definition => const AssistantToolDefinition(
    name: 'big_read',
    description: 'قراءة كبيرة',
    parameters: {
      'type': 'object',
      'properties': {},
      'additionalProperties': false,
    },
  );

  @override
  bool availableTo(AuthSession session) => true;

  @override
  Future<AssistantToolResult> execute(
    AssistantContext context,
    Map<String, Object?> arguments,
  ) async => AssistantToolResult.data('س' * (size - 2));
}

class _QueueModel implements AssistantModelClient {
  _QueueModel(this.responses);

  final List<AssistantModelResponse> responses;
  int requests = 0;
  List<AssistantMessage> lastMessages = const [];

  @override
  Future<AssistantModelResponse> complete({
    required UserRole role,
    required List<AssistantMessage> messages,
    required List<AssistantToolDefinition> tools,
  }) async {
    requests++;
    lastMessages = List.of(messages);
    return responses.removeAt(0);
  }
}

class _ActionTool implements AssistantTool {
  int executions = 0;
  int writes = 0;

  @override
  AssistantToolDefinition get definition => const AssistantToolDefinition(
    name: 'request_change',
    description: 'اقتراح تغيير ينتظر التأكيد',
    parameters: {
      'type': 'object',
      'properties': {},
      'additionalProperties': false,
    },
  );

  @override
  bool availableTo(AuthSession session) => session.role == UserRole.parent;

  @override
  Future<AssistantToolResult> execute(
    AssistantContext context,
    Map<String, Object?> arguments,
  ) async {
    executions++;
    return AssistantToolResult.action(
      AssistantActionDraft(
        title: 'تأكيد',
        summary: 'طلب تغيير',
        confirm: () async {
          writes++;
          return {'accepted': true};
        },
      ),
    );
  }
}
