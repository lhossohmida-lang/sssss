import 'dart:async';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:school_core/school_core.dart';
import 'package:school_sms/school_sms.dart';
import 'package:school_sms/testing.dart';

void main() {
  late _Harness h;

  setUp(() {
    h = _Harness(DateTime(2026, 11, 13, 10));
  });
  tearDown(() => h.close());

  group('SmsQueueService', () {
    test('normalizes Algerian numbers and queues through SyncWriter', () async {
      final row = await h.queue.enqueue(
        phone: '0550 123 456',
        message: '  رسالة قصيرة  ',
      );

      expect(row.phone, '+213550123456');
      expect(row.message, 'رسالة قصيرة');
      expect(row.status, SmsStatus.pending.code);
      expect(row.notBefore, isNull);
      expect(row.createdBy, 'owner');
      expect(
        await (h.db.select(
          h.db.outbox,
        )..where((item) => item.targetTable.equals('sms_queue'))).get(),
        hasLength(1),
      );
    });

    test('rejects invalid numbers and empty messages', () async {
      await expectLater(
        h.queue.enqueue(phone: '021123456', message: 'رسالة'),
        throwsFormatException,
      );
      await expectLater(
        h.queue.enqueue(phone: '0550123456', message: '   '),
        throwsArgumentError,
      );
      expect(await h.db.select(h.db.smsQueue).get(), isEmpty);
    });

    test(
      'queue views are bounded and status counts include the full queue',
      () async {
        await h.queue.enqueue(phone: '0550123456', message: 'رسالة 1');
        await h.queue.enqueue(phone: '0550123457', message: 'رسالة 2');
        await h.insertSent(h.now);

        expect(await h.queue.loadQueue(limit: 1), hasLength(1));
        expect(await h.queue.watchQueue(limit: 1).first, hasLength(1));
        expect(await h.queue.watchStatusCounts().first, {
          SmsStatus.pending.code: 2,
          SmsStatus.sent.code: 1,
        });
      },
    );

    test('defers a message enqueued during night quiet hours', () async {
      h.now = DateTime(2026, 11, 13, 22, 15);
      final row = await h.queue.enqueue(
        phone: '0550123456',
        message: 'رسالة ليلية',
      );

      expect(_local(row.notBefore!), DateTime(2026, 11, 14, 7));
      var called = false;
      final result = await h.queue.processNext((_) async => called = true);
      expect(result.kind, SmsProcessKind.deferred);
      expect(result.messageId, isNull);
      expect(called, isFalse);
    });

    test('defers messages received before 07:00 until that morning', () async {
      h.now = DateTime(2026, 11, 13, 6, 59);
      final row = await h.queue.enqueue(
        phone: '0550123456',
        message: 'رسالة صباحية',
      );
      expect(_local(row.notBefore!), DateTime(2026, 11, 13, 7));
    });

    test('sends a due message and records the sent time', () async {
      final row = await h.queue.enqueue(
        phone: '0550123456',
        message: 'وصل الدفع',
      );
      final result = await h.queue.processNext((message) async {
        expect(message.id, row.id);
        expect(message.phone, '+213550123456');
        expect(message.message, 'وصل الدفع');
      });

      final saved = await h.message(row.id);
      expect(result.kind, SmsProcessKind.sent);
      expect(saved.status, SmsStatus.sent.code);
      expect(saved.attempts, 1);
      expect(_local(saved.sentAt!), h.now);
      expect(saved.lastError, isNull);
    });

    test('cancels queued messages of a kind the manager turned off', () async {
      final blocked = await h.queue.enqueue(
        phone: '0550123456',
        message: 'وصل الدفع',
        kind: SmsTemplateKeys.paymentReceipt,
      );
      final other = await h.queue.enqueue(
        phone: '0550123457',
        message: 'تذكير',
        kind: SmsTemplateKeys.paymentReminder,
      );
      await SmsKindPolicy(
        h.db,
        h.writer,
      ).setEnabled(SmsTemplateKeys.paymentReceipt, enabled: false);

      final sent = <String>[];
      final result = await h.queue.processNext((m) async => sent.add(m.id));

      expect(result.kind, SmsProcessKind.sent);
      expect(sent, [other.id]);
      final skipped = await h.message(blocked.id);
      expect(skipped.status, SmsStatus.cancelled.code);
      expect(skipped.lastError, SmsQueueService.disabledKindMessage);
      expect(skipped.attempts, 0);

      // إن لم يبقَ غيرها فالطابور فارغ ولا إرسال.
      final again = await h.queue.processNext((_) async => fail('no send'));
      expect(again.kind, SmsProcessKind.empty);
    });

    group('deleting', () {
      Future<SmsQueueRow> add(String phone, [SmsStatus? status]) async {
        final row = await h.queue.enqueue(phone: phone, message: 'رسالة');
        if (status != null) {
          await h.writer.patch(
            h.db.smsQueue,
            key: {'id': row.id},
            values: {'status': status.code},
          );
        }
        return row;
      }

      test('a deleted message is neither listed, counted nor sent', () async {
        final gone = await add('0550123456');
        final kept = await add('0550123457');
        expect(await h.queue.delete(gone.id), isTrue);
        expect(await h.queue.delete(gone.id), isFalse);
        expect((await h.queue.loadQueue()).map((m) => m.id), [kept.id]);
        expect((await h.queue.watchQueue().first).single.id, kept.id);
        expect(await h.queue.watchStatusCounts().first, {
          SmsStatus.pending.code: 1,
        });
        expect(await h.queue.pendingCount(), 1);
        expect(await h.queue.watchPendingCount().first, 1);
        final sent = <String>[];
        await h.queue.processNext((m) async => sent.add(m.id));
        await h.queue.processNext((m) async => sent.add(m.id));
        expect(sent, [kept.id]);
        // هاتف لم يُحدَّث لا يعرف الحذف، ويقرأ الحالة: يجب ألا يجدها منتظرة.
        final row = await (h.db.select(
          h.db.smsQueue,
        )..where((m) => m.id.equals(gone.id))).getSingle();
        expect(row.status, SmsStatus.cancelled.code);
      });

      test('all pending go at once; sending, sent and failed stay', () async {
        await add('0550123456');
        await add('0550123457');
        final sending = await add('0550123458', SmsStatus.sending);
        await add('0550123459', SmsStatus.sent);
        final failed = await add('0550123450', SmsStatus.failed);
        expect(await h.queue.deleteAll(SmsStatus.pending), 2);
        expect(await h.queue.deleteAll(SmsStatus.sending), 0);
        expect(await h.queue.delete(sending.id), isFalse);
        expect(await h.queue.watchStatusCounts().first, {
          SmsStatus.sending.code: 1,
          SmsStatus.sent.code: 1,
          SmsStatus.failed.code: 1,
        });
        expect(await h.queue.deleteAll(SmsStatus.failed), 1);
        expect(await h.queue.retry(failed.id), isFalse);
      });
    });

    group('late students', () {
      Future<String> late(String student, {DateTime? at}) async {
        final now = h.now;
        h.now = at ?? now;
        final row = await h.queue.enqueue(
          phone: '0550123456',
          message: 'تأخر $student',
          kind: SmsTemplateKeys.attendanceLate,
        );
        await h.writer.patch(
          h.db.smsQueue,
          key: {'id': row.id},
          values: {
            'event_key': 'student_late:se1:$student',
            'status': SmsStatus.review.code,
          },
        );
        h.now = now;
        return row.id;
      }

      test('nothing goes out until the manager chooses', () async {
        await late('s1');
        final result = await h.queue.processNext((_) async => fail('no send'));
        expect(result.kind, SmsProcessKind.empty);
        expect(await h.queue.pendingCount(), 0);
      });

      test('only today is asked about', () async {
        await late('s1', at: h.now.subtract(const Duration(days: 1)));
        final today = await late('s2');
        final asked = await h.queue.watchLate().first;
        expect(asked.single.message.id, today);
        expect(asked.single.student, '+213550123456', reason: 'تلميذ محذوف');
      });

      test('chosen ones are sent, the others never', () async {
        final a = await late('s1');
        final b = await late('s2');
        expect(await h.queue.decideLate(send: {a}, dismiss: {b}), 1);
        expect(await h.queue.watchLate().first, isEmpty);
        final sent = <String>[];
        await h.queue.processNext((m) async => sent.add(m.id));
        await h.queue.processNext((m) async => sent.add(m.id));
        expect(sent, [a]);
        final left = await h.message(b);
        expect(left.status, SmsStatus.cancelled.code);
        expect(left.lastError, SmsQueueService.dismissedLateMessage);
        // قرار جهاز آخر سبق: لا يُعاد.
        expect(await h.queue.decideLate(send: {b}), 0);
      });
    });

    group('entry messages', () {
      Future<SmsQueueRow> entry({
        required DateTime queuedAt,
        String kind = SmsTemplateKeys.attendancePresent,
        String eventKey = 'student_entry:se1:s1',
      }) async {
        final now = h.now;
        h.now = queuedAt;
        final row = await h.queue.enqueue(
          phone: '0550123456',
          message: 'دخل سمير',
          kind: kind,
        );
        await h.writer.patch(
          h.db.smsQueue,
          key: {'id': row.id},
          values: {'event_key': eventKey},
        );
        h.now = now;
        return row;
      }

      Future<void> purgeAttendance() async {
        final target = StableId.attendance('se1', 's1');
        await h.db
            .into(h.db.deletedRecords)
            .insert(
              DeletedRecordsCompanion.insert(
                id: StableId.deletedRecord('attendance', target),
                createdAt: 1,
                updatedAt: 1,
                entity: 'attendance',
                targetId: target,
                deletedBy: 'owner',
              ),
            );
      }

      test('a fresh one is sent', () async {
        final row = await entry(queuedAt: DateTime(2026, 11, 13, 9, 59));
        final result = await h.queue.processNext((_) async {});
        expect(result.kind, SmsProcessKind.sent);
        expect((await h.message(row.id)).status, SmsStatus.sent.code);
      });

      test('one older than two hours is cancelled, the next is sent', () async {
        final old = await entry(queuedAt: DateTime(2026, 11, 13, 7, 30));
        final other = await h.queue.enqueue(
          phone: '0550123457',
          message: 'وصل الدفع',
        );
        final sent = <String>[];
        final result = await h.queue.processNext((m) async => sent.add(m.id));
        expect(result.kind, SmsProcessKind.sent);
        expect(sent, [other.id]);
        final cancelled = await h.message(old.id);
        expect(cancelled.status, SmsStatus.cancelled.code);
        expect(cancelled.lastError, SmsEventService.expiredEntryMessage);
        expect(cancelled.attempts, 0);
      });

      test(
        'a removed attendance cancels it and leaves nothing to send',
        () async {
          final row = await entry(queuedAt: DateTime(2026, 11, 13, 9, 59));
          await purgeAttendance();
          final result = await h.queue.processNext(
            (_) async => fail('no send'),
          );
          expect(result.kind, SmsProcessKind.empty);
          expect(
            (await h.message(row.id)).lastError,
            SmsEventService.correctedEntryMessage,
          );
        },
      );

      test('an evening one held by quiet hours is not sent at 07:00', () async {
        h.now = DateTime(2026, 11, 13, 20, 59);
        final row = await entry(queuedAt: h.now);
        h.now = DateTime(2026, 11, 13, 21, 1);
        expect(
          (await h.queue.processNext((_) async => fail('quiet'))).kind,
          SmsProcessKind.deferred,
        );
        h.now = DateTime(2026, 11, 14, 7, 1);
        expect(
          (await h.queue.processNext((_) async => fail('stale'))).kind,
          SmsProcessKind.empty,
        );
        expect(
          (await h.message(row.id)).lastError,
          SmsEventService.expiredEntryMessage,
        );
      });

      test('a late message does not expire', () async {
        await entry(
          queuedAt: DateTime(2026, 11, 13, 7, 30),
          kind: SmsTemplateKeys.attendanceLate,
        );
        final result = await h.queue.processNext((_) async {});
        expect(result.kind, SmsProcessKind.sent);
      });
    });

    test('clears account credentials after successful delivery', () async {
      final row = await h.queue.enqueue(
        phone: '0550123456',
        message: 'البريد: a@school.local، كلمة السر: secret',
        kind: SmsTemplateKeys.accountCreated,
      );

      await h.queue.processNext((_) async {});

      final saved = await h.message(row.id);
      expect(saved.status, SmsStatus.sent.code);
      expect(saved.message, isEmpty);
    });

    test(
      'defers messages when the configured monthly cap is reached',
      () async {
        await h.settings.saveMonthlyLimit(1);
        await h.insertSent(h.now.subtract(const Duration(days: 1)));
        final row = await h.queue.enqueue(
          phone: '0550123456',
          message: 'وصل آخر',
        );
        var called = false;

        final result = await h.queue.processNext((_) async => called = true);

        expect(result.kind, SmsProcessKind.deferred);
        expect(result.messageId, row.id);
        expect(result.scheduledAt, DateTime(2026, 12, 1, 7));
        expect(
          _local((await h.message(row.id)).notBefore!),
          result.scheduledAt,
        );
        expect(called, isFalse);
      },
    );

    group('بيانات الدخول من خزنة الخادم', () {
      Future<SmsQueueRow> hidden(LoginTextReader? read) async {
        h.queue = SmsQueueService(
          h.db,
          h.writer,
          settings: h.settings,
          now: () => h.now,
          loginText: read,
        );
        final row = await h.queue.enqueue(
          phone: '0550123456',
          message: 'نص يُمحى',
          kind: SmsTemplateKeys.accountCreated,
        );
        // كما يصل من الخادم: النص في الخزنة لا في الطابور.
        await h.writer.patch(
          h.db.smsQueue,
          key: {'id': row.id},
          values: {'message': ''},
        );
        return row;
      }

      test('يُطلب النص لحظة الإرسال ولا يُكتب على الجهاز', () async {
        String? asked;
        final row = await hidden((id) async {
          asked = id;
          return const LoginSmsText(LoginSmsTextStatus.ok, 'كلمة السر: 4821');
        });
        String? sent;
        final result = await h.queue.processNext(
          (message) async => sent = message.message,
        );
        expect(result.kind, SmsProcessKind.sent);
        expect(asked, row.id);
        expect(sent, 'كلمة السر: 4821');
        expect((await h.message(row.id)).message, isEmpty);
        final written = await h.db.select(h.db.outbox).get();
        expect(written.where((o) => o.payload.contains('4821')), isEmpty);
      });

      test(
        'انتهت مدتها أو رُفض الحساب: تفشل بسبب واضح ولا تخرج رسالة فارغة',
        () async {
          for (final (status, reason) in [
            (LoginSmsTextStatus.gone, SmsQueueService.loginTextGoneMessage),
            (LoginSmsTextStatus.denied, SmsQueueService.loginTextDeniedMessage),
          ]) {
            final row = await hidden((_) async => LoginSmsText(status));
            var calls = 0;
            final result = await h.queue.processNext((_) async => calls++);
            expect(result.kind, SmsProcessKind.failed);
            expect(calls, 0);
            expect((await h.message(row.id)).lastError, reason);
          }
        },
      );

      test('انقطاع الإنترنت: تُعاد لاحقاً', () async {
        await hidden(
          (_) async => throw const RemoteException('انقطع', permanent: false),
        );
        final result = await h.queue.processNext((_) async {});
        expect(result.kind, SmsProcessKind.retryScheduled);
      });
    });

    test('counts only sent messages in the current calendar month', () async {
      await h.settings.saveMonthlyLimit(1);
      await h.insertSent(DateTime(2026, 10, 31, 23));
      final row = await h.queue.enqueue(
        phone: '0550123456',
        message: 'تُرسل في نوفمبر',
      );

      final result = await h.queue.processNext((_) async {});

      expect(result.kind, SmsProcessKind.sent);
      expect((await h.message(row.id)).status, SmsStatus.sent.code);
    });

    test(
      'retries transient failures with increasing delays then fails',
      () async {
        final row = await h.queue.enqueue(
          phone: '0550123456',
          message: 'إشعار',
        );
        final expectedMinutes = [1, 5, 15, 60];

        for (final minutes in expectedMinutes) {
          final before = h.now;
          final result = await h.queue.processNext((_) async {
            h.now = h.now.add(const Duration(seconds: 30));
            throw StateError('انقطاع مؤقت');
          });
          final saved = await h.message(row.id);
          expect(result.kind, SmsProcessKind.retryScheduled);
          expect(saved.status, SmsStatus.pending.code);
          expect(saved.attempts, expectedMinutes.indexOf(minutes) + 1);
          expect(saved.lastError, contains('انقطاع مؤقت'));
          expect(
            saved.notBefore,
            _epoch(
              before.add(
                const Duration(seconds: 30) + Duration(minutes: minutes),
              ),
            ),
          );
          h.now = _local(saved.notBefore!);
        }

        final finalResult = await h.queue.processNext(
          (_) async => throw StateError('فشل نهائي بعد المحاولات'),
        );
        final saved = await h.message(row.id);
        expect(finalResult.kind, SmsProcessKind.failed);
        expect(saved.status, SmsStatus.failed.code);
        expect(saved.attempts, SmsQueueService.maxAttempts);
        expect(saved.notBefore, isNull);
      },
    );

    test('permanent transport failures do not retry', () async {
      final row = await h.queue.enqueue(phone: '0550123456', message: 'إشعار');

      final result = await h.queue.processNext(
        (_) async => throw const SmsTransportException(
          'رقم غير مدعوم',
          retryable: false,
        ),
      );

      final saved = await h.message(row.id);
      expect(result.kind, SmsProcessKind.failed);
      expect(saved.status, SmsStatus.failed.code);
      expect(saved.attempts, 1);
      expect(saved.lastError, 'رقم غير مدعوم');
    });

    test(
      'manual retry resets a failed row and preserves its message',
      () async {
        final row = await h.queue.enqueue(
          phone: '0550123456',
          message: 'إشعار',
        );
        await h.writer.patch(
          h.db.smsQueue,
          key: {'id': row.id},
          values: {
            'status': SmsStatus.failed.code,
            'attempts': 5,
            'last_error': 'فشل',
          },
        );

        expect(await h.queue.retry(row.id), isTrue);
        final saved = await h.message(row.id);
        expect(saved.status, SmsStatus.pending.code);
        expect(saved.attempts, 0);
        expect(saved.lastError, isNull);
        expect(saved.notBefore, _epoch(h.now), reason: 'لا تُعدّ قديمة');
        expect(saved.message, 'إشعار');
        expect(await h.queue.retry('missing'), isFalse);
      },
    );

    test('does not send again while another call is in progress', () async {
      await h.queue.enqueue(phone: '0550123456', message: 'إشعار');
      final started = Completer<void>();
      final finish = Completer<void>();
      final first = h.queue.processNext((_) async {
        started.complete();
        await finish.future;
      });
      await started.future;

      final concurrent = await h.queue.processNext((_) async {});
      finish.complete();
      final sent = await first;

      expect(concurrent.kind, SmsProcessKind.busy);
      expect(sent.kind, SmsProcessKind.sent);
    });

    test(
      'marks stale sends uncertain without automatically retrying',
      () async {
        final interrupted = await h.queue.enqueue(
          phone: '0550123456',
          message: 'بيانات الدخول',
          kind: SmsTemplateKeys.accountCreated,
        );
        await h.writer.patch(
          h.db.smsQueue,
          key: {'id': interrupted.id},
          values: {'status': SmsStatus.sending.code, 'attempts': 1},
        );
        h.now = h.now.add(const Duration(minutes: 3));

        final recovered = await h.queue.recoverInterruptedSends();
        final saved = await h.message(interrupted.id);

        expect(recovered, 1);
        expect(saved.status, SmsStatus.failed.code);
        expect(saved.attempts, 1);
        expect(saved.message, 'بيانات الدخول');
        expect(saved.lastError, SmsQueueService.interruptedSendMessage);
        expect(saved.notBefore, isNull);
        expect(await h.queue.pendingCount(), 0);
      },
    );

    test('does not recover a send that is still within its timeout', () async {
      final row = await h.queue.enqueue(phone: '0550123456', message: 'رسالة');
      await h.writer.patch(
        h.db.smsQueue,
        key: {'id': row.id},
        values: {'status': SmsStatus.sending.code, 'attempts': 1},
      );

      expect(await h.queue.recoverInterruptedSends(), 0);
      expect((await h.message(row.id)).status, SmsStatus.sending.code);
    });
  });

  group('SmsSettingsService', () {
    test(
      'missing and zero limits mean unlimited; positive limits persist',
      () async {
        expect(await h.settings.monthlyLimit(), isNull);
        await h.settings.saveMonthlyLimit(0);
        expect(await h.settings.monthlyLimit(), isNull);
        await h.settings.saveMonthlyLimit(120);
        expect(await h.settings.monthlyLimit(), 120);
      },
    );

    test('rejects a negative limit and malformed stored value', () async {
      await expectLater(h.settings.saveMonthlyLimit(-1), throwsArgumentError);
      await h.writer.save(
        h.db.settings,
        SettingsCompanion.insert(
          key: SettingKeys.smsMonthlyLimit,
          value: 'unlimited-ish',
          updatedAt: h.writer.now(),
        ),
        key: {'key': SettingKeys.smsMonthlyLimit},
      );
      await expectLater(h.settings.monthlyLimit(), throwsFormatException);
    });

    test('stores the chosen SIM slot and clears it explicitly', () async {
      expect(await h.settings.simSlotIndex(), isNull);
      await h.settings.saveSimSlotIndex(1);
      expect(await h.settings.simSlotIndex(), 1);
      await h.settings.saveSimSlotIndex(null);
      expect(await h.settings.simSlotIndex(), isNull);
      await expectLater(h.settings.saveSimSlotIndex(-1), throwsArgumentError);
    });
  });

  group('SmsDispatchWorker', () {
    test('uses selected SIM and waits five minutes between messages', () async {
      h.useRealGap();
      await h.settings.saveSimSlotIndex(1);
      await h.queue.enqueue(phone: '0550123456', message: 'الأولى');
      await h.queue.enqueue(phone: '0550123457', message: 'الثانية');
      final platform = _FakeSmsPlatform();
      final delays = <Duration>[];
      final worker = SmsDispatchWorker(
        queue: h.queue,
        settings: h.settings,
        platform: platform,
        now: () => h.now,
        delay: (duration) async {
          delays.add(duration);
          h.now = h.now.add(duration);
        },
      );

      final report = await worker.start();

      expect(report.sent, 2);
      expect(report.failed, 0);
      expect(platform.sentSlots, [1, 1]);
      expect(platform.started, 1);
      expect(platform.stopped, 1);
      expect(delays, [const Duration(minutes: 5)]);
    });

    test(
      'requires an explicit SIM choice when multiple SIMs are active',
      () async {
        await h.queue.enqueue(phone: '0550123456', message: 'رسالة');
        final platform = _FakeSmsPlatform();
        final worker = SmsDispatchWorker(
          queue: h.queue,
          settings: h.settings,
          platform: platform,
          now: () => h.now,
          delay: (_) async {},
        );

        await expectLater(
          worker.start(),
          throwsA(isA<SmsTransportException>()),
        );
        expect(platform.started, 0);
        expect(platform.sentRows, isEmpty);
      },
    );

    test(
      'automatically uses the only SIM and waits through a retry delay',
      () async {
        h.useRealGap();
        await h.queue.enqueue(phone: '0550123456', message: 'رسالة');
        final platform = _FakeSmsPlatform(
          sims: const [
            SmsSimCard(
              slotIndex: 0,
              subscriptionId: 12,
              displayName: 'SIM 1',
              carrierName: 'Carrier',
            ),
          ],
          failuresRemaining: 1,
        );
        final delays = <Duration>[];
        final worker = SmsDispatchWorker(
          queue: h.queue,
          settings: h.settings,
          platform: platform,
          now: () => h.now,
          delay: (duration) async {
            delays.add(duration);
            h.now = h.now.add(duration);
          },
        );

        final report = await worker.start();

        expect(report.sent, 1);
        expect(report.retried, 1);
        expect(platform.sentSlots, [0, 0]);
        // موعد إعادة المحاولة دقيقة، والفاصل بين رسالتين خمس.
        expect(delays, [
          const Duration(minutes: 1),
          const Duration(minutes: 4),
        ]);
      },
    );

    test('does not start Android components when the queue is empty', () async {
      final platform = _FakeSmsPlatform();
      final worker = SmsDispatchWorker(
        queue: h.queue,
        settings: h.settings,
        platform: platform,
      );

      final report = await worker.start();

      expect(report.sent, 0);
      expect(platform.permissionRequests, 0);
      expect(platform.started, 0);
    });

    test(
      'recovers a stale send before requesting Android permissions',
      () async {
        final row = await h.queue.enqueue(
          phone: '0550123456',
          message: 'رسالة',
        );
        await h.writer.patch(
          h.db.smsQueue,
          key: {'id': row.id},
          values: {'status': SmsStatus.sending.code, 'attempts': 1},
        );
        h.now = h.now.add(const Duration(minutes: 3));
        final platform = _FakeSmsPlatform();
        final worker = SmsDispatchWorker(
          queue: h.queue,
          settings: h.settings,
          platform: platform,
        );

        final report = await worker.start();

        expect(report.sent, 0);
        expect((await h.message(row.id)).status, SmsStatus.failed.code);
        expect(platform.permissionRequests, 0);
        expect(platform.started, 0);
      },
    );
  });

  group('SmsTemplateService', () {
    test(
      'lists defaults and renders variables while preserving unknown ones',
      () async {
        final templates = SmsTemplateService(h.db, h.writer);
        final listed = await templates.load();
        expect(listed, hasLength(SmsTemplateCatalog.definitions.length));
        expect({
          for (final item in listed) item.definition.key,
        }, SmsTemplateKeys.defaults.keys.toSet());
        expect(
          listed
              .firstWhere(
                (item) => item.definition.key == SmsTemplateKeys.accountCreated,
              )
              .isCustomized,
          isFalse,
        );

        await templates.save(
          SmsTemplateKeys.attendanceAbsent,
          'إشعار إلى {name}: {unknown}',
        );
        final view = await templates.get(SmsTemplateKeys.attendanceAbsent);
        expect(view.isCustomized, isTrue);
        expect(view.definition.variables, contains('name'));
        expect(
          await templates.render(SmsTemplateKeys.attendanceAbsent, {
            'name': 'أمين',
          }),
          'إشعار إلى أمين: {unknown}',
        );
      },
    );

    test(
      'requires known templates and non-empty text; reset restores default',
      () async {
        final templates = SmsTemplateService(h.db, h.writer);
        await expectLater(templates.save('unknown', 'نص'), throwsArgumentError);
        await expectLater(
          templates.save(SmsTemplateKeys.groupCreated, '   '),
          throwsArgumentError,
        );
        await templates.save(SmsTemplateKeys.groupCreated, 'نص معدل');
        await templates.reset(SmsTemplateKeys.groupCreated);
        final view = await templates.get(SmsTemplateKeys.groupCreated);
        expect(
          view.body,
          SmsTemplateKeys.defaults[SmsTemplateKeys.groupCreated],
        );
        expect(view.isCustomized, isFalse);
      },
    );
  });

  group('SmsBroadcastService', () {
    test(
      'deduplicates parents, groups siblings, and skips invalid contacts',
      () async {
        await h.db.batch((batch) {
          batch.insertAll(h.db.students, [
            _student('s1', 'سمير', 'بن علي', '0550123456'),
            _student('s2', 'نور', 'بن علي', '+213550123456'),
            _student('s3', 'أمين', 'بن علي', '021123456'),
            _student('s4', 'محذوف', 'بن علي', '0550123457', deletedAt: 10),
          ]);
        });
        final service = SmsBroadcastService(
          h.db,
          h.queue,
          SmsTemplateService(h.db, h.writer),
        );

        final result = await service.preview(SmsBroadcastAudience.parents);

        expect(result.recipients, hasLength(1));
        expect(result.recipients.single.phone, '+213550123456');
        expect(result.recipients.single.name, 'سمير بن علي، نور بن علي');
        expect(result.invalidContacts, 1);
      },
    );

    test('class parents: only current students of that class', () async {
      await h.db.batch((batch) {
        batch.insertAll(h.db.students, [
          _student('s1', 'سمير', 'بن علي', '0550123456'),
          _student('s2', 'نور', 'قاسم', '0550123457'),
          _student('s3', 'أمين', 'سعدي', '0550123458'),
        ]);
        batch.insert(
          h.db.levels,
          LevelsCompanion.insert(
            id: 'l1',
            createdAt: 1,
            updatedAt: 1,
            name: '1 متوسط',
            stage: 'middle',
            sortOrder: 1,
          ),
        );
        batch.insert(
          h.db.schoolClasses,
          SchoolClassesCompanion.insert(
            id: 'c1',
            createdAt: 1,
            updatedAt: 1,
            levelId: 'l1',
            name: 'أ',
          ),
        );
        batch.insertAll(h.db.classStudents, [
          ClassStudentsCompanion.insert(
            id: 'cs1',
            createdAt: 1,
            updatedAt: 1,
            classId: 'c1',
            studentId: 's1',
            joinedAt: 1,
          ),
          // غادر القسم: لا يصله شيء.
          ClassStudentsCompanion.insert(
            id: 'cs2',
            createdAt: 1,
            updatedAt: 1,
            classId: 'c1',
            studentId: 's2',
            joinedAt: 1,
            leftAt: const Value(5),
          ),
        ]);
      });
      final service = SmsBroadcastService(
        h.db,
        h.queue,
        SmsTemplateService(h.db, h.writer),
      );

      final result = await service.preview(
        SmsBroadcastAudience.classParents,
        classId: 'c1',
      );
      expect(result.recipients.map((r) => r.name), ['سمير بن علي']);
      expect(
        (await service.preview(SmsBroadcastAudience.classParents)).recipients,
        isEmpty,
      );
      expect(SmsBroadcastAudience.classParents.forClasses, isTrue);
      expect(SmsBroadcastAudience.parents.forClasses, isFalse);
    });

    test('renders personalized broadcast messages before queueing', () async {
      await h.db
          .into(h.db.teachers)
          .insert(
            TeachersCompanion.insert(
              id: 't1',
              createdAt: 1,
              updatedAt: 1,
              name: 'الأستاذة ليلى',
              phone: '0660123456',
              email: 'laila@school.local',
              qrCode: 'T1',
            ),
          );
      final templates = SmsTemplateService(h.db, h.writer);
      await templates.save(
        SmsTemplateKeys.broadcast,
        '{school}: مرحباً {name}',
      );
      final service = SmsBroadcastService(h.db, h.queue, templates);

      final result = await service.enqueue(
        audience: SmsBroadcastAudience.teachers,
        schoolName: 'مدرسة النجاح',
      );
      final queued = await h.db.select(h.db.smsQueue).getSingle();

      expect(result.queued, 1);
      expect(result.failed, 0);
      expect(queued.phone, '+213660123456');
      expect(queued.kind, SmsTemplateKeys.broadcast);
      expect(queued.message, 'مدرسة النجاح: مرحباً الأستاذة ليلى');
    });
  });
}

StudentsCompanion _student(
  String id,
  String firstName,
  String lastName,
  String phone, {
  int? deletedAt,
}) => StudentsCompanion.insert(
  id: id,
  createdAt: 1,
  updatedAt: 1,
  firstName: firstName,
  lastName: lastName,
  parentPhone: phone,
  qrCode: 'QR-$id',
  deletedAt: Value(deletedAt),
);

class _Harness {
  _Harness(this.now) : db = AppDatabase(NativeDatabase.memory()) {
    writer = SyncWriter(
      db,
      actor: () => const Actor(userId: 'owner', userName: 'المدير'),
      clock: () => _epoch(now),
      idGenerator: () => 'sms-${++_ids}',
    );
    settings = SmsSettingsService(db, writer);
    // الفاصل بين الرسائل له اختباراته: sms_spacing_test.dart.
    queue = SmsQueueService(
      db,
      writer,
      settings: settings,
      sendGap: Duration.zero,
      now: () => now,
    );
  }

  /// طابور بفاصل التطبيق الحقيقي بين الرسائل.
  void useRealGap() =>
      queue = SmsQueueService(db, writer, settings: settings, now: () => now);

  final AppDatabase db;
  late final SyncWriter writer;
  late final SmsSettingsService settings;
  late SmsQueueService queue;
  DateTime now;
  int _ids = 0;

  Future<SmsQueueRow> message(String id) =>
      (db.select(db.smsQueue)..where((row) => row.id.equals(id))).getSingle();

  Future<void> insertSent(DateTime sentAt) async {
    await db
        .into(db.smsQueue)
        .insert(
          SmsQueueCompanion.insert(
            id: 'sent-${++_ids}',
            createdAt: 1,
            updatedAt: 1,
            phone: '+213550123456',
            message: 'أُرسلت سابقاً',
            status: Value(SmsStatus.sent.code),
            attempts: const Value(1),
            sentAt: Value(_epoch(sentAt)),
          ),
        );
  }

  Future<void> close() => db.close();
}

class _FakeSmsPlatform with GrantedSmsPermissions {
  _FakeSmsPlatform({
    this.sims = const [
      SmsSimCard(
        slotIndex: 0,
        subscriptionId: 11,
        displayName: 'SIM 1',
        carrierName: 'Carrier',
      ),
      SmsSimCard(
        slotIndex: 1,
        subscriptionId: 22,
        displayName: 'SIM 2',
        carrierName: 'Carrier',
      ),
    ],
    this.failuresRemaining = 0,
  });

  final List<SmsSimCard> sims;
  int failuresRemaining;
  int permissionRequests = 0;
  int started = 0;
  int stopped = 0;
  final List<SmsQueueRow> sentRows = [];
  final List<int> sentSlots = [];

  @override
  Future<List<SmsSimCard>> availableSimCards() async => sims;

  @override
  Future<bool> requestPermissions() async {
    permissionRequests++;
    return true;
  }

  @override
  Future<void> send(SmsQueueRow message, {required int simSlotIndex}) async {
    sentRows.add(message);
    sentSlots.add(simSlotIndex);
    if (failuresRemaining > 0) {
      failuresRemaining--;
      throw StateError('انقطاع مؤقت');
    }
  }

  @override
  Future<void> startForegroundService() async {
    started++;
  }

  @override
  Future<void> stopForegroundService() async {
    stopped++;
  }
}

int _epoch(DateTime local) => local.toUtc().millisecondsSinceEpoch;

DateTime _local(int stamp) =>
    DateTime.fromMillisecondsSinceEpoch(stamp, isUtc: true).toLocal();
