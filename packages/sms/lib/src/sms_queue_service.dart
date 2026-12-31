import 'dart:math';

import 'package:drift/drift.dart';
import 'package:school_core/school_core.dart';

import 'sms_settings.dart';

typedef SmsSender = Future<void> Function(SmsQueueRow message);

/// نص رسالة بيانات دخول من خزنة الخادم ([AppRuntime.loginSmsText]).
typedef LoginTextReader = Future<LoginSmsText> Function(String smsId);

/// فشل الإرسال مع بيان إن كان يمكن إعادة المحاولة.
class SmsTransportException implements Exception {
  const SmsTransportException(
    this.message, {
    this.retryable = true,
    this.needsPermission = false,
  });

  final String message;
  final bool retryable;

  /// السبب إذن لم يُمنح على هذا الهاتف: يحله المدير بالمرشد لا بإعادة المحاولة.
  final bool needsPermission;

  @override
  String toString() => message;
}

enum SmsProcessKind {
  empty,
  busy,

  /// لا شيء جاهز، وأقرب موعد في [SmsProcessResult.scheduledAt].
  deferred,

  /// رسالة جاهزة تنتظر انقضاء [SmsQueueService.sendGap] عن التي قبلها.
  spaced,
  sent,
  retryScheduled,
  failed,
}

class SmsProcessResult {
  const SmsProcessResult(
    this.kind, {
    this.messageId,
    this.scheduledAt,
    this.error,
  });

  final SmsProcessKind kind;
  final String? messageId;
  final DateTime? scheduledAt;
  final String? error;
}

/// رسالة تأخر تنتظر اختيار المدير واسم تلميذها.
class LateSms {
  const LateSms({required this.message, required this.student});

  final SmsQueueRow message;
  final String student;
}

/// ساعات الهدوء المحلية: تؤجَّل الرسائل من 21:00 حتى 07:00.
abstract final class SmsQuietHours {
  static const int startsAtMinute = 21 * 60;
  static const int endsAtMinute = 7 * 60;

  static bool contains(DateTime localTime) {
    final minute = localTime.hour * 60 + localTime.minute;
    return minute >= startsAtMinute || minute < endsAtMinute;
  }

  /// يعيد الوقت نفسه خارج الهدوء، أو أقرب 07:00 مسموحة.
  static DateTime nextAllowedAt(DateTime localTime) {
    final local = localTime.toLocal();
    if (!contains(local)) return local;
    if (local.hour * 60 + local.minute >= startsAtMinute) {
      return DateTime(local.year, local.month, local.day + 1, 7);
    }
    return DateTime(local.year, local.month, local.day, 7);
  }
}

/// طابور محلي متزامن مع سياسة وقت الإرسال والحد الشهري وإعادة المحاولة.
///
/// يرسل رسالة واحدة في كل استدعاء لـ[processNext]، وهو الطريق الوحيد إلى الشريحة: فيه وحده يُفرض الفاصل
/// [sendGap] والترتيب [sendOrder]. كل انتقال حالة يُحفظ عبر [SyncWriter].
class SmsQueueService {
  SmsQueueService(
    this.db,
    this.writer, {
    SmsSettingsService? settings,
    this.loginText,
    this.sendGap = minSendGap,
    DateTime Function()? now,
  }) : settings = settings ?? SmsSettingsService(db, writer),
       _device = DevicePreferences(db),
       _now = now ?? DateTime.now;

  /// أقل مدة بين رسالتين من هاتف الإرسال (صاحب المشروع، 2026-12-31): رسائل متتابعة تجعل المتعامل يغلق الشريحة.
  static const Duration minSendGap = Duration(minutes: 5);

  /// من يخرج أولاً حين يتزاحم الطابور: ما ينتظره صاحبه الآن، ثم ما يفوت أوانه، ثم وصل المال، ثم الدخول
  /// (يموت وحده بعد ساعتين فلا يحبس غيره)، ثم كل ما سواها.
  static const List<Set<String>> sendOrder = [
    _sensitiveKinds,
    {
      SmsTemplateKeys.attendanceAbsent,
      SmsTemplateKeys.attendanceLate,
      SmsTemplateKeys.classLate,
      SmsTemplateKeys.classCancelled,
      SmsTemplateKeys.scheduleChange,
      SmsTemplateKeys.requestApproved,
    },
    {SmsTemplateKeys.paymentReceipt, SmsTemplateKeys.teacherPaid},
    {SmsTemplateKeys.attendancePresent},
  ];

  /// أطول نص تُجمع فيه رسائل رقم واحد: أربعة أجزاء SMS بالعربية (67 حرفاً للجزء).
  static const int maxJoinedLength = 4 * 67;

  static const int maxAttempts = 5;
  static const List<Duration> retryDelays = [
    Duration(minutes: 1),
    Duration(minutes: 5),
    Duration(minutes: 15),
    Duration(minutes: 60),
  ];
  static const Duration interruptedSendAge = Duration(minutes: 2);

  /// رسالة انتظرت أكثر من هذا لا تخرج وحدها: هاتف صار مرسلاً اليوم لا يفاجئ الأولياء بأخبار الأسبوع الماضي.
  /// يقرر المدير في أمرها ([sendHeld] أو [cancelHeld]).
  static const Duration staleAfter = Duration(hours: 48);
  static const String cancelledStaleMessage = 'رسالة قديمة ألغاها المدير.';
  static const String deletedMessage = 'حذفها المدير قبل إرسالها.';
  static const String interruptedSendMessage =
      'انقطع التطبيق قبل تأكيد الإرسال؛ تحقّق من وصول الرسالة قبل إعادة المحاولة.';

  static const Set<String> _sensitiveKinds = {
    SmsTemplateKeys.accountCreated,
    SmsTemplateKeys.passwordReset,
  };

  final AppDatabase db;
  final SyncWriter writer;
  final SmsSettingsService settings;

  /// `null` في الوضع المحلي: النص عندها في الطابور نفسه.
  final LoginTextReader? loginText;

  /// لا تُقصّر في التطبيق عن [minSendGap]؛ تغيّرها الاختبارات وحدها.
  final Duration sendGap;
  final DevicePreferences _device;
  final DateTime Function() _now;
  bool _processing = false;

  Future<SmsQueueRow> enqueue({
    required String phone,
    required String message,
    String kind = 'custom',
  }) async {
    if (!PhoneNumbers.isValid(phone)) {
      throw FormatException('رقم هاتف غير صالح', phone);
    }
    final body = message.trim();
    if (body.isEmpty) throw ArgumentError('نص الرسالة لا يمكن أن يكون فارغاً');

    final now = _localNow();
    final allowedAt = SmsQuietHours.nextAllowedAt(now);
    final stamp = writer.now();
    final id = writer.newId();
    await writer.save(
      db.smsQueue,
      SmsQueueCompanion.insert(
        id: id,
        createdAt: stamp,
        updatedAt: stamp,
        phone: PhoneNumbers.toInternational(phone),
        message: body,
        status: Value(SmsStatus.pending.code),
        kind: Value(kind),
        notBefore: Value(allowedAt.isAfter(now) ? _epoch(allowedAt) : null),
        createdBy: Value(writer.actor().userId),
      ),
      key: {'id': id},
    );
    return (db.select(
      db.smsQueue,
    )..where((row) => row.id.equals(id))).getSingle();
  }

  Future<SmsQueueRow> enqueueTemplate({
    required String phone,
    required String templateKey,
    required Map<String, String> values,
  }) async {
    final body = await SmsTemplateRenderer(db).render(templateKey, values);
    if (body.trim().isEmpty) {
      throw ArgumentError.value(
        templateKey,
        'templateKey',
        'القالب غير موجود أو فارغ',
      );
    }
    return enqueue(phone: phone, message: body, kind: templateKey);
  }

  Stream<List<SmsQueueRow>> watchQueue({int limit = 200}) {
    if (limit < 1) {
      throw ArgumentError.value(limit, 'limit', 'يجب أن يكون موجباً');
    }
    return (db.select(db.smsQueue)
          ..where((row) => row.deletedAt.isNull())
          ..orderBy([
            (row) => OrderingTerm.desc(row.createdAt),
            (row) => OrderingTerm.desc(row.id),
          ])
          ..limit(limit))
        .watch();
  }

  /// أعداد الحالات الدقيقة لكل الطابور، دون تحميل الرسائل إلى الذاكرة.
  Stream<Map<String, int>> watchStatusCounts() => db
      .customSelect(
        'SELECT status, COUNT(*) AS count FROM sms_queue '
        'WHERE deleted_at IS NULL GROUP BY status',
        readsFrom: {db.smsQueue},
      )
      .watch()
      .map(
        (rows) => {
          for (final row in rows)
            row.read<String>('status'): row.read<int>('count'),
        },
      );

  /// عدد الرسائل المنتظرة للإرسال، ويتحدث عند تغيّره (لا مع كل تعديل في الطابور).
  Stream<int> watchPendingCount() => db
      .customSelect(
        'SELECT COUNT(*) AS count FROM sms_queue '
        'WHERE status = ? AND deleted_at IS NULL',
        variables: [Variable<String>(SmsStatus.pending.code)],
        readsFrom: {db.smsQueue},
      )
      .watch()
      .map((rows) => rows.single.read<int>('count'))
      .distinct();

  Future<List<SmsQueueRow>> loadQueue({int limit = 200}) {
    if (limit < 1) {
      throw ArgumentError.value(limit, 'limit', 'يجب أن يكون موجباً');
    }
    return (db.select(db.smsQueue)
          ..where((row) => row.deletedAt.isNull())
          ..orderBy([
            (row) => OrderingTerm.desc(row.createdAt),
            (row) => OrderingTerm.desc(row.id),
          ])
          ..limit(limit))
        .get();
  }

  /// هل في الطابور ما يخرج دون قرار المدير (الآن أو في موعده)؟ تُلغى أولاً رسائل الأنواع الموقوفة.
  Future<bool> hasSendable() async =>
      (await _dropDisabledKinds(await _pending())).any((row) => !_isHeld(row));

  /// ما بقي في الطابور على حالة [status]، الأقدم أولاً.
  SimpleSelectStatement<$SmsQueueTable, SmsQueueRow> _live(SmsStatus status) =>
      db.select(db.smsQueue)
        ..where(
          (row) => row.status.equals(status.code) & row.deletedAt.isNull(),
        )
        ..orderBy([
          (row) => OrderingTerm.asc(row.createdAt),
          (row) => OrderingTerm.asc(row.id),
        ]);

  Future<List<SmsQueueRow>> _pending() => _live(SmsStatus.pending).get();

  /// موعدها إن كان لها موعد (ساعات الهدوء، إعادة محاولة، قرار المدير)، وإلا وقت كتابتها.
  bool _isHeld(SmsQueueRow row) {
    final since = max(row.createdAt, row.notBefore ?? 0);
    return since < _epoch(_localNow().subtract(staleAfter));
  }

  /// الرسائل القديمة التي تنتظر قرار المدير.
  Stream<List<SmsQueueRow>> watchHeld() =>
      _live(SmsStatus.pending)
          .watch()
          .map((rows) => rows.where(_isHeld).toList());

  /// قرر المدير إرسال الرسائل القديمة: تصير جاهزة الآن وتخرج كغيرها.
  Future<int> sendHeld() => _decideHeld({'not_before': _epoch(_localNow())});

  Future<int> cancelHeld() => _decideHeld({
    'status': SmsStatus.cancelled.code,
    'last_error': cancelledStaleMessage,
    'not_before': null,
  });

  Future<int> _decideHeld(Map<String, Object?> values) async =>
      _patchAll((await _pending()).where(_isHeld), values);

  Future<int> _patchAll(
    Iterable<SmsQueueRow> rows,
    Map<String, Object?> values,
  ) async {
    var changed = 0;
    for (final row in rows) {
      if (await writer.patch(
        db.smsQueue,
        key: {'id': row.id},
        values: values,
      )) {
        changed++;
      }
    }
    return changed;
  }

  static const String dismissedLateMessage = 'اختار المدير ألا تُرسل.';

  /// رسائل تأخر اليوم التي تنتظر اختيار المدير، ومع كل واحدة اسم تلميذها.
  Stream<List<LateSms>> watchLate() =>
      _live(SmsStatus.review).watch().asyncMap((rows) async {
        final now = _localNow();
        final today = _epoch(DateTime(now.year, now.month, now.day));
        final due = rows.where((row) => row.createdAt >= today).toList();
        final students = await (db.select(
          db.students,
        )..where((s) => s.id.isIn(due.map(_studentOf)))).get();
        final names = {
          for (final s in students) s.id: '${s.firstName} ${s.lastName}',
        };
        return [
          for (final row in due)
            LateSms(message: row, student: names[_studentOf(row)] ?? row.phone),
        ];
      });

  /// مفتاح حدث التأخر: نوعه وحصته وتلميذها.
  static String _studentOf(SmsQueueRow row) =>
      (row.eventKey ?? '').split(':').last;

  /// اختار المدير من نافذة المتأخرين: تُرسل رسائل [send]، ولا تُرسل رسائل [dismiss].
  Future<int> decideLate({
    Set<String> send = const {},
    Set<String> dismiss = const {},
  }) => db.transaction(() async {
    final waiting = await _live(SmsStatus.review).get();
    await _patchAll(waiting.where((row) => dismiss.contains(row.id)), {
      'status': SmsStatus.cancelled.code,
      'last_error': dismissedLateMessage,
    });
    return _patchAll(waiting.where((row) => send.contains(row.id)), {
      'status': SmsStatus.pending.code,
    });
  });

  /// يحذف رسالة لم يبدأ إرسالها. لا تعود ولو أُعيدت معالجة حدثها.
  Future<bool> delete(String id) => db.transaction(() async {
    final row =
        await (db.select(db.smsQueue)
              ..where((item) => item.id.equals(id) & item.deletedAt.isNull()))
            .getSingleOrNull();
    if (row == null || row.status == SmsStatus.sending.code) return false;
    return _remove(row);
  });

  /// يحذف كل رسائل الحالة [status] (المنتظرة أو الفاشلة) ويعيد عددها.
  Future<int> deleteAll(SmsStatus status) => db.transaction(() async {
    if (status == SmsStatus.sending) return 0;
    final rows = await _live(status).get();
    for (final row in rows) {
      await _remove(row);
    }
    return rows.length;
  });

  /// «ملغاة» قبل الحذف: هاتف إرسال لم يُحدَّث بعد يقرأ الحالة وحدها، فلا يرسل ما حُذف من جهاز آخر.
  Future<bool> _remove(SmsQueueRow row) async {
    if (row.status == SmsStatus.pending.code) {
      await _patchAll(
        [row],
        {
          'status': SmsStatus.cancelled.code,
          'last_error': deletedMessage,
          'not_before': null,
        },
      );
    }
    return writer.softDelete(db.smsQueue, key: {'id': row.id});
  }

  Future<int> pendingCount() async {
    final row = await db
        .customSelect(
          'SELECT COUNT(*) AS count FROM sms_queue '
          'WHERE status = ? AND deleted_at IS NULL',
          variables: [Variable<String>(SmsStatus.pending.code)],
          readsFrom: {db.smsQueue},
        )
        .getSingle();
    return row.read<int>('count');
  }

  /// يحوّل عمليات الإرسال القديمة إلى فشل يحتاج مراجعة يدوية.
  ///
  /// لا نعيد الإرسال تلقائياً لأن رسالة SMS قد تكون وصلت قبل أن ينقطع
  /// تأكيد Android، وإعادتها قد تكرر بيانات الحساب أو كلمة السر.
  Future<int> recoverInterruptedSends({
    Duration olderThan = interruptedSendAge,
  }) async {
    if (olderThan <= Duration.zero) {
      throw ArgumentError.value(
        olderThan,
        'olderThan',
        'يجب أن تكون المهلة موجبة',
      );
    }
    final cutoff = _epoch(_localNow().subtract(olderThan));
    final interrupted = await (db.select(
      db.smsQueue,
    )..where((row) => row.status.equals(SmsStatus.sending.code))).get();
    var recovered = 0;
    for (final row in interrupted) {
      if (row.updatedAt > cutoff) continue;
      final changed = await writer.patch(
        db.smsQueue,
        key: {'id': row.id},
        values: {
          'status': SmsStatus.failed.code,
          'last_error': interruptedSendMessage,
          'not_before': null,
        },
      );
      if (changed) recovered++;
    }
    return recovered;
  }

  /// يرسل أهم رسالة جاهزة، أو يحدّث وقتها إن وقعت في الهدوء/تجاوزت الحد. لا يرسل قبل انقضاء [sendGap].
  Future<SmsProcessResult> processNext(SmsSender send) async {
    if (_processing) return const SmsProcessResult(SmsProcessKind.busy);
    _processing = true;
    try {
      final now = _localNow();
      final nowStamp = _epoch(now);
      final pending = await _dropDisabledKinds(await _pending());

      final ready = <SmsQueueRow>[];
      int? nextStamp;
      for (final candidate in pending) {
        final notBefore = candidate.notBefore;
        if (notBefore != null && notBefore > nowStamp) {
          if (nextStamp == null || notBefore < nextStamp) nextStamp = notBefore;
        } else if (!_isHeld(candidate)) {
          ready.add(candidate);
        }
      }
      SmsQueueRow? row;
      for (final candidate in _byImportance(ready, now)) {
        if (await _cancelObsoleteEntry(candidate, now)) continue;
        row = candidate;
        break;
      }
      if (row == null) {
        if (nextStamp == null) {
          return const SmsProcessResult(SmsProcessKind.empty);
        }
        return SmsProcessResult(
          SmsProcessKind.deferred,
          scheduledAt: _fromEpoch(nextStamp),
        );
      }

      final allowedAt = SmsQuietHours.nextAllowedAt(now);
      if (allowedAt.isAfter(now)) {
        await _defer(row.id, allowedAt);
        return SmsProcessResult(
          SmsProcessKind.deferred,
          messageId: row.id,
          scheduledAt: allowedAt,
        );
      }

      final limit = await settings.monthlyLimit();
      if (limit != null && await _sentThisMonth(now) >= limit) {
        final monthStart = DateTime(now.year, now.month + 1);
        final nextMonthAllowed = SmsQuietHours.nextAllowedAt(monthStart);
        await _defer(row.id, nextMonthAllowed);
        return SmsProcessResult(
          SmsProcessKind.deferred,
          messageId: row.id,
          scheduledAt: nextMonthAllowed,
        );
      }

      final gapEnds = await _gapEnds(now);
      if (gapEnds.isAfter(now)) {
        return SmsProcessResult(
          SmsProcessKind.spaced,
          messageId: row.id,
          scheduledAt: gapEnds,
        );
      }

      final batch = await _stillPending(await _together(row, ready, now));
      final lead = batch.firstOrNull;
      // حُذفت أثناء فحصها: لا تُرسل.
      if (lead == null || lead.id != row.id) {
        return const SmsProcessResult(SmsProcessKind.empty);
      }

      final attempt = batch.map((r) => r.attempts).reduce(max) + 1;
      final claimed = await _patchAll(batch, {
        'status': SmsStatus.sending.code,
        'attempts': attempt,
        'not_before': null,
        'last_error': null,
      });
      if (claimed == 0) return const SmsProcessResult(SmsProcessKind.empty);

      try {
        final message = await _withLoginText(
          lead.copyWith(message: _joined(batch)),
        );
        // قبلها وبعدها: ينقطع التطبيق أثناء الإرسال، أو يتأخر الإرسال دقائق حتى تعود الشبكة.
        await _markSend();
        try {
          await send(message);
        } finally {
          await _markSend();
        }
      } catch (error) {
        final retryable = error is! SmsTransportException || error.retryable;
        final message = error.toString();
        if (retryable && attempt < maxAttempts) {
          final retryAt = SmsQuietHours.nextAllowedAt(
            _localNow().add(retryDelays[attempt - 1]),
          );
          await _patchAll(batch, {
            'status': SmsStatus.pending.code,
            'last_error': message,
            'not_before': _epoch(retryAt),
          });
          return SmsProcessResult(
            SmsProcessKind.retryScheduled,
            messageId: lead.id,
            scheduledAt: retryAt,
            error: message,
          );
        }
        await _patchAll(batch, {
          'status': SmsStatus.failed.code,
          'last_error': message,
          'not_before': null,
        });
        return SmsProcessResult(
          SmsProcessKind.failed,
          messageId: lead.id,
          error: message,
        );
      }

      await _patchAll(batch, {
        'status': SmsStatus.sent.code,
        'sent_at': _epoch(_localNow()),
        'last_error': null,
        'not_before': null,
        if (isLoginKind(lead.kind)) 'message': '',
      });
      return SmsProcessResult(SmsProcessKind.sent, messageId: lead.id);
    } finally {
      _processing = false;
    }
  }

  /// [rows] بترتيب [sendOrder]، والأقدم أولاً في كل درجة. قديمة أعاد المدير إرسالها لا تسبق أخبار اليوم.
  Iterable<SmsQueueRow> _byImportance(List<SmsQueueRow> rows, DateTime now) {
    final fresh = _epoch(now.subtract(staleAfter));
    int rank(SmsQueueRow row) {
      final order = sendOrder.indexWhere((kinds) => kinds.contains(row.kind));
      final old = order != 0 && row.createdAt < fresh;
      return order < 0 || old ? sendOrder.length : order;
    }

    return [
      for (var i = 0; i <= sendOrder.length; i++)
        ...rows.where((row) => rank(row) == i),
    ];
  }

  /// [row] ومعها ما جهز لرقمها نفسه: وليّ له ابنان، أو دخول ودفع معاً، تصله رسالة واحدة لا اثنتان.
  Future<List<SmsQueueRow>> _together(
    SmsQueueRow row,
    List<SmsQueueRow> ready,
    DateTime now,
  ) async {
    final batch = [row];
    if (isLoginKind(row.kind)) return batch;
    for (final other in _byImportance(ready, now)) {
      if (other.id == row.id ||
          other.phone != row.phone ||
          isLoginKind(other.kind) ||
          _joined([...batch, other]).length > maxJoinedLength ||
          await _cancelObsoleteEntry(other, now)) {
        continue;
      }
      batch.add(other);
    }
    return batch;
  }

  /// نصوص [rows] سطراً تحت سطر، واسم المدرسة في أولها وحده.
  static String _joined(List<SmsQueueRow> rows) {
    final first = rows.first.message;
    final end = first.indexOf(': ') + 2;
    final school = end < 2 ? '' : first.substring(0, end);
    return [
      first,
      for (final row in rows.skip(1))
        row.message.startsWith(school)
            ? row.message.substring(school.length)
            : row.message,
    ].join('\n');
  }

  Future<List<SmsQueueRow>> _stillPending(List<SmsQueueRow> rows) async {
    final live = {
      for (final row in await (_live(
        SmsStatus.pending,
      )..where((r) => r.id.isIn(rows.map((row) => row.id)))).get())
        row.id: row,
    };
    return [for (final row in rows) ?live[row.id]];
  }

  /// متى تجوز الرسالة التالية من هذا الهاتف؟
  Future<DateTime> _gapEnds(DateTime now) async {
    final saved = int.tryParse(
      await _device.read(DevicePreferences.smsLastSendKey) ?? '',
    );
    if (saved == null) return now;
    if (saved > _epoch(now)) {
      // أُرجعت ساعة الهاتف: يُحسب الفاصل من الآن، وإلا توقف الإرسال حتى تلحق.
      await _markSend();
      return now.add(sendGap);
    }
    return _fromEpoch(saved).add(sendGap);
  }

  Future<void> _markSend() =>
      _device.write(DevicePreferences.smsLastSendKey, '${_epoch(_localNow())}');

  /// رسالة بيانات الدخول بلا نص في الطابور: يُطلب نصها من الخادم لحظة الإرسال ولا يُحفظ على هذا الجهاز.
  Future<SmsQueueRow> _withLoginText(SmsQueueRow row) async {
    if (row.message.isNotEmpty || !isLoginKind(row.kind)) return row;
    final read = loginText;
    final LoginSmsText answer;
    try {
      answer = read == null
          ? const LoginSmsText(LoginSmsTextStatus.gone)
          : await read(row.id);
    } on RemoteException catch (error) {
      throw SmsTransportException(error.message);
    }
    return switch (answer.status) {
      LoginSmsTextStatus.ok => row.copyWith(message: answer.text),
      LoginSmsTextStatus.gone => throw const SmsTransportException(
        loginTextGoneMessage,
        retryable: false,
      ),
      LoginSmsTextStatus.denied => throw const SmsTransportException(
        loginTextDeniedMessage,
        retryable: false,
      ),
    };
  }

  /// رسالة فيها اسم الدخول وكلمة سر مؤقتة.
  static bool isLoginKind(String kind) => _sensitiveKinds.contains(kind);

  static const String loginTextGoneMessage =
      'انتهت مدة كلمة السر المؤقتة في هذه الرسالة. أنشئ كلمة سر جديدة لصاحبها فتخرج رسالة جديدة.';
  static const String loginTextDeniedMessage =
      'رسالة بيانات الدخول يرسلها هاتف الإرسال وحده: ادخل فيه بحساب صاحب المدرسة، أو بحساب له صلاحية الإعدادات.';

  /// يعيد رسالة فاشلة إلى الطابور ويبدأ عدّ محاولاتها من جديد.
  Future<bool> retry(String id) async {
    final row = await (db.select(
      db.smsQueue,
    )..where((item) => item.id.equals(id))).getSingleOrNull();
    if (row == null ||
        row.deletedAt != null ||
        row.status != SmsStatus.failed.code) {
      return false;
    }
    return writer.patch(
      db.smsQueue,
      key: {'id': id},
      values: {
        'status': SmsStatus.pending.code,
        'attempts': 0,
        'last_error': null,
        // طلبها المدير الآن: لا تُعدّ قديمة ولو كُتبت منذ أيام.
        'not_before': _epoch(_localNow()),
      },
    );
  }

  static const String disabledKindMessage =
      'أوقف المدير هذا النوع من الرسائل فلم تُرسل.';

  /// يلغي الرسائل المنتظرة من نوع أوقفه المدير (وصلت الطابور قبل الإيقاف)، ويعيد الباقي.
  Future<List<SmsQueueRow>> _dropDisabledKinds(List<SmsQueueRow> rows) async {
    final disabled = await SmsKindPolicy(db, writer).disabled();
    if (disabled.isEmpty) return rows;
    final kept = <SmsQueueRow>[];
    for (final row in rows) {
      if (!disabled.contains(row.kind)) {
        kept.add(row);
        continue;
      }
      await writer.patch(
        db.smsQueue,
        key: {'id': row.id},
        values: {
          'status': SmsStatus.cancelled.code,
          'last_error': disabledKindMessage,
          'not_before': null,
        },
      );
    }
    return kept;
  }

  /// يلغي رسالة دخول أو تأخر لم تعد صحيحة (صُحّح الحضور، أو فات وقتها). يعيد هل أُلغيت.
  Future<bool> _cancelObsoleteEntry(SmsQueueRow row, DateTime now) async {
    final reason = await SmsEventService(db, writer).obsolete(row, now);
    if (reason == null) return false;
    await writer.patch(
      db.smsQueue,
      key: {'id': row.id},
      values: {
        'status': SmsStatus.cancelled.code,
        'last_error': reason,
        'not_before': null,
      },
    );
    return true;
  }

  Future<void> _defer(String id, DateTime at) async {
    await writer.patch(
      db.smsQueue,
      key: {'id': id},
      values: {'not_before': _epoch(at)},
    );
  }

  Future<int> _sentThisMonth(DateTime localNow) async {
    final start = DateTime(localNow.year, localNow.month);
    final end = DateTime(localNow.year, localNow.month + 1);
    final row = await db
        .customSelect(
          // ما خرج معاً في رسالة واحدة له الرقم والوقت نفسهما.
          "SELECT COUNT(DISTINCT phone || ':' || sent_at) AS count "
          'FROM sms_queue '
          'WHERE status = ? AND sent_at >= ? AND sent_at < ?',
          variables: [
            Variable<String>(SmsStatus.sent.code),
            Variable<int>(_epoch(start)),
            Variable<int>(_epoch(end)),
          ],
          readsFrom: {db.smsQueue},
        )
        .getSingle();
    return row.read<int>('count');
  }

  DateTime _localNow() => _now().toLocal();

  static int _epoch(DateTime localTime) =>
      localTime.toUtc().millisecondsSinceEpoch;

  static DateTime _fromEpoch(int stamp) =>
      DateTime.fromMillisecondsSinceEpoch(stamp, isUtc: true).toLocal();
}
