import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:school_core/school_core.dart';
import 'package:school_ui/school_ui.dart';
import 'package:school_ui/testing.dart';

import '../support/golden_support.dart';

int _at(int hour, int minute) =>
    DateTime(2026, 11, 14, hour, minute).millisecondsSinceEpoch;

void main() {
  setUpAll(setUpGoldens);

  late FakeQrSource source;
  late RecordingScanFeedback feedback;
  late List<String> scanned;
  late Map<String, CardScanResult> answers;

  setUp(() {
    feedback = RecordingScanFeedback();
    scanned = [];
    answers = {
      'S-A': CardScanResult(
        CardScanOutcome.present,
        studentId: 'a',
        name: 'أحمد بن علي',
        enteredAt: _at(10, 7),
      ),
    };
  });

  Future<void> open(
    WidgetTester tester, {
    bool during = true,
    bool timed = true,
    Size size = const Size(360, 640),
    double textScale = 1,
    Future<CardScanResult> Function(String code)? onScan,
  }) async {
    // كالكاميرا الحقيقية: لا تبدأ قبل أن تُبنى معاينتها.
    source = FakeQrSource(requiresPreview: true);
    tester.view.physicalSize = size;
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [scanFeedbackProvider.overrideWithValue(feedback)],
        child: ClayApp(
          app: AppIdentity.teacher,
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                child: const Text('افتح'),
                onPressed: () => unawaited(
                  Navigator.of(context).push<void>(
                    MaterialPageRoute(
                      builder: (_) => AttendanceScanScreen(
                        source: source,
                        onScan: (code) async {
                          scanned.add(code);
                          if (onScan != null) return onScan(code);
                          return answers[code] ??
                              const CardScanResult(CardScanOutcome.unknown);
                        },
                        counts: (_) => (present: scanned.length, total: 30),
                        isDuring: timed ? (_) => during : null,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('افتح'));
    await tester.pumpAndSettle();
  }

  Future<void> scan(WidgetTester tester, String code) async {
    source.emit(code);
    await tester.pump();
    await tester.pump();
  }

  Color panel(WidgetTester tester) =>
      tester.widget<Container>(find.byKey(const Key('scan-result'))).color!;

  final light = ClayPalette.of(AppIdentity.teacher, Brightness.light);

  appTest('بطاقة بعد بطاقة: الاسم بالأخضر والعدد وآخر الأسماء', (tester) async {
    answers['S-B'] = CardScanResult(
      CardScanOutcome.present,
      studentId: 'b',
      name: 'إيمان حاجي',
      enteredAt: _at(10, 8),
    );
    await open(tester);
    expect(source.started, isTrue);
    expect(find.text('وجّه الكاميرا نحو بطاقة التلميذ'), findsOneWidget);
    await scan(tester, 'S-A');
    expect(find.text('أحمد بن علي'), findsOneWidget);
    expect(find.text('دخل 10:07'), findsOneWidget);
    expect(panel(tester), light.status.success);
    expect(feedback.events, ['success']);
    expect(find.text('دخل بالمسح: 1 · الحاضرون 1 من 30'), findsOneWidget);
    await scan(tester, 'S-B');
    expect(find.text('دخل 10:08'), findsOneWidget);
    // من سبقه يبقى في القائمة تحته.
    expect(find.text('أحمد بن علي'), findsOneWidget);
    expect(find.text('دخل بالمسح: 2 · الحاضرون 2 من 30'), findsOneWidget);
    // الكاميرا مفتوحة حتى يغلقها الأستاذ.
    expect(find.text('مسح البطاقات'), findsOneWidget);
    expect(source.disposed, isFalse);
    await tester.tap(find.byKey(const Key('scan-close')));
    await tester.pumpAndSettle();
    expect(find.text('افتح'), findsOneWidget);
    expect(source.disposed, isTrue);
  });

  appTest('البطاقة أمام الكاميرا تُقرأ مرة، ثم من جديد بعد أن تُرفع', (
    tester,
  ) async {
    await open(tester);
    for (var i = 0; i < 20; i++) {
      await scan(tester, 'S-A');
      await tester.pump(const Duration(milliseconds: 500));
    }
    // عشر ثوانٍ أمام الكاميرا: مرة واحدة.
    expect(scanned, ['S-A']);
    answers['S-A'] = CardScanResult(
      CardScanOutcome.alreadyPresent,
      studentId: 'a',
      name: 'أحمد بن علي',
      enteredAt: _at(10, 7),
    );
    await tester.pump(const Duration(seconds: 5));
    await scan(tester, 'S-A');
    expect(scanned, ['S-A', 'S-A']);
    expect(find.text('مسجَّل من قبل: دخل 10:07'), findsOneWidget);
    expect(panel(tester), light.status.info);
    expect(feedback.events, ['success', 'warning']);
    expect(find.textContaining('دخل بالمسح: 1'), findsOneWidget);
  });

  appTest('ليس من الحصة، وبرخصة، وليست بطاقة تلميذ، ومجهولة', (tester) async {
    answers.addAll(const {
      'S-X': CardScanResult(
        CardScanOutcome.notInSession,
        studentId: 'x',
        name: 'سمير حداد',
      ),
      'S-E': CardScanResult(
        CardScanOutcome.excused,
        studentId: 'e',
        name: 'ليلى سعيد',
      ),
      'T-T': CardScanResult(CardScanOutcome.notStudent),
      'S-N': CardScanResult(
        CardScanOutcome.alreadyPresent,
        studentId: 'n',
        name: 'نور بن علي',
      ),
    });
    await open(tester);
    await scan(tester, 'S-X');
    expect(find.text('سمير حداد'), findsOneWidget);
    expect(find.text('ليس من تلاميذ هذه الحصة، ولم يُسجَّل'), findsOneWidget);
    expect(panel(tester), light.status.danger);
    await scan(tester, 'S-E');
    expect(find.text('ليلى سعيد'), findsOneWidget);
    expect(
      find.text('غائب برخصة من الإدارة، وهي وحدها تغيّرها'),
      findsOneWidget,
    );
    expect(panel(tester), light.status.warning);
    await scan(tester, 'T-T');
    expect(find.text('ليست بطاقة تلميذ'), findsOneWidget);
    await scan(tester, 'xyz');
    expect(find.text('بطاقة غير معروفة'), findsOneWidget);
    await scan(tester, 'S-N');
    expect(find.text('مسجَّل حاضراً من قبل'), findsOneWidget);
    expect(find.textContaining('دخل بالمسح: 0'), findsOneWidget);
    expect(feedback.events, [
      'failure',
      'warning',
      'failure',
      'failure',
      'warning',
    ]);
  });

  appTest('خارج وقت الحصة: يقول إن الحضور بلا وقت؛ والقسم بلا وقت أصلاً', (
    tester,
  ) async {
    answers['S-A'] = const CardScanResult(
      CardScanOutcome.present,
      studentId: 'a',
      name: 'أحمد بن علي',
    );
    await open(tester, during: false);
    expect(
      find.text('خارج وقت الحصة: يُسجَّل الحضور بلا وقت دخول'),
      findsOneWidget,
    );
    await scan(tester, 'S-A');
    expect(find.text('حاضر بلا وقت دخول: خارج وقت الحصة'), findsOneWidget);
    expect(panel(tester), light.status.success);
    await tester.tap(find.byKey(const Key('scan-close')));
    await tester.pumpAndSettle();

    await open(tester, timed: false);
    expect(find.textContaining('خارج وقت الحصة'), findsNothing);
    await scan(tester, 'S-A');
    expect(find.text('حاضر'), findsOneWidget);
  });

  appTest('تعذّر التسجيل: يقول ذلك، وتُقرأ البطاقة من جديد فوراً', (
    tester,
  ) async {
    var fail = true;
    await open(
      tester,
      onScan: (code) async {
        if (fail) throw StateError('disk');
        return answers[code]!;
      },
    );
    await scan(tester, 'S-A');
    expect(find.text('أعد البطاقة أمام الكاميرا'), findsOneWidget);
    fail = false;
    await scan(tester, 'S-A');
    expect(find.text('دخل 10:07'), findsOneWidget);
    // خطأ له سبب (أُلغيت الحصة): يظهر سببه.
    await tester.tap(find.byKey(const Key('scan-close')));
    await tester.pumpAndSettle();
    await open(
      tester,
      onScan: (_) async =>
          throw ValidationException.field('attendance', 'الحصة ملغاة'),
    );
    await scan(tester, 'S-A');
    expect(find.textContaining('الحصة ملغاة'), findsOneWidget);
  });

  appTest('الهاتف بالعرض: بلا فيض', (tester) async {
    await open(tester, during: false, size: const Size(640, 360));
    await scan(tester, 'S-A');
    expect(tester.takeException(), isNull);
    expect(find.text('أحمد بن علي').hitTestable(), findsOneWidget);
  });

  for (final scale in [1.0, 1.3]) {
    appTest('هاتف صغير 360×640 وخط $scale: بلا فيض', (tester) async {
      answers['S-A'] = CardScanResult(
        CardScanOutcome.alreadyPresent,
        studentId: 'a',
        name: 'عبد الرحمان عبد القادر بن عبد الله',
        enteredAt: _at(10, 7),
        timeAdded: true,
      );
      await open(tester, during: false, textScale: scale);
      await scan(tester, 'S-A');
      await scan(tester, 'S-Z');
      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('scan-count')).hitTestable(), findsOneWidget);
    });
  }
}
