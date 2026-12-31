/// أدوات اختبار الواجهة المشتركة بين التطبيقات الثلاثة. لا تُستعمل في كود
/// الإنتاج.
library;

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:school_core/school_core.dart';
import 'package:school_core/testing.dart';

import 'school_ui.dart';

/// يشغّل اختبار واجهة بشاشة هاتف، ثم يفكّ الشجرة ويُفرغ مؤقتات drift
/// المعلّقة (فتح استعلام متدفق يترك مؤقتاً صفرياً عند إغلاقه) قبل أن يتحقق
/// الإطار من المؤقتات. الشاشة التي ينتهي عندها كل اختبار تُقارَن أيضاً بين الشكلين ([lookDifferences]).
void appTest(String description, Future<void> Function(WidgetTester) body) {
  testWidgets(description, (tester) async {
    tester.view.physicalSize = const Size(420, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    try {
      await body(tester);
      expect(await lookDifferences(tester), isEmpty);
    } finally {
      // يُفكّ التطبيق حتى عند فشل الاختبار، وإلا علّقت الاختبارات التالية.
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(milliseconds: 10));
    }
  });
}

/// ما تغيّر مكانه أو حجمه في الشاشة المفتوحة بين الشكلين ([AppLook]). الشكل ألوان وإضاءة وحدّ وزوايا: كل بطاقة وزر
/// ونص يبقى في بلاصته، فأي سطر هنا خطأ.
Future<List<String>> lookDifferences(WidgetTester tester) async {
  final look = AppLook.current;
  final other = AppLook.values.firstWhere((l) => l != look);
  Future<List<String>> measure(AppLook shown) async {
    AppLook.current = shown;
    await tester.pump();
    // ينتهي تلاشي الألوان بين الثيمين (200 جزء من الألف).
    await tester.pump(const Duration(milliseconds: 250));
    return _places(tester);
  }

  final before = await measure(look);
  final changed = await measure(other);
  final after = await measure(look);
  // شاشة تتحرك وحدها (تحميل، بطاقة تختفي) لا تُقارَن في هذه اللحظة.
  if (!listEquals(before, after)) return const [];
  return [
    for (var i = 0; i < math.max(before.length, changed.length); i++)
      if (before.elementAtOrNull(i) != changed.elementAtOrNull(i))
        '${look.name}: ${before.elementAtOrNull(i)} | '
            '${other.name}: ${changed.elementAtOrNull(i)}',
  ].take(6).toList();
}

/// كل ما يُرى أو يُضغط في الشاشة بمكانه وحجمه، بترتيبه في الشجرة. الأيقونة بلا رسمتها: لكل شكل عائلته.
List<String> _places(WidgetTester tester) => [
  for (final element
      in find
          .byElementPredicate(
            (e) =>
                e.widget is RichText ||
                e.widget is EditableText ||
                e.widget is RawImage ||
                e.widget is InkResponse ||
                e.widget is Divider ||
                e.widget is ProgressIndicator ||
                '${e.widget.runtimeType}'.startsWith('Clay'),
          )
          .evaluate())
    if (element.renderObject case final RenderBox box
        when box.attached && box.hasSize)
      '${switch (element.widget) {
        RichText(:final text) when text.style?.fontFamily == 'MaterialIcons' => 'أيقونة',
        RichText(:final text) => '«${text.toPlainText()}»',
        final widget => widget.runtimeType,
      }} ${_place(box.localToGlobal(Offset.zero) & box.size)}',
];

String _place(Rect r) => [
  r.left,
  r.top,
  r.width,
  r.height,
].map((v) => v.toStringAsFixed(1)).join(' ');

/// يشغّل تطبيقاً من التطبيقات الثلاثة على وقت تشغيل اختباري ويتجاوز شاشة
/// البداية، فيقف عند شاشة الدخول (أو عند التبويبات إن كانت هناك جلسة).
Future<AppRuntime> bootApp(
  WidgetTester tester,
  List<AppTab> tabs, {
  required AppIdentity app,
  required List<TestAccount> accounts,
  List<AppPage> pages = const [],
  AccountProvisioner? provisioner,
  PhotoSource? photoSource,
  PdfPresenter? pdfPresenter,
  FileSource? fileSource,
  DirectorySource? directorySource,
  QrCodeSource Function()? qrCamera,
  QrCodeSource Function()? usbReader,
  ScanFeedback? scanFeedback,
  Widget? appOverlay,
  List<Override> overrides = const [],
  bool sessionCloser = false,
  bool tutorialWelcome = false,
  SchoolResetGateway? schoolReset,
}) async {
  final runtime = (await tester.runAsync(
    () => startTestRuntime(
      app: app,
      accounts: accounts,
      provisioner: provisioner,
      schoolReset: schoolReset,
    ),
  ))!;
  addTearDown(() async {
    await tester.runAsync(() async {
      await runtime.auth.dispose();
      await runtime.db.close();
    });
  });
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        runtimeProvider.overrideWithValue(runtime),
        sessionCloserEnabledProvider.overrideWithValue(sessionCloser),
        tutorialWelcomeEnabledProvider.overrideWithValue(tutorialWelcome),
        if (photoSource != null)
          photoSourceProvider.overrideWithValue(photoSource),
        if (pdfPresenter != null)
          pdfPresenterProvider.overrideWithValue(pdfPresenter),
        if (fileSource != null)
          fileSourceProvider.overrideWithValue(fileSource),
        if (directorySource != null)
          directorySourceProvider.overrideWithValue(directorySource),
        if (qrCamera != null)
          qrCameraFactoryProvider.overrideWithValue(qrCamera),
        if (usbReader != null)
          usbReaderFactoryProvider.overrideWithValue(usbReader),
        if (scanFeedback != null)
          scanFeedbackProvider.overrideWithValue(scanFeedback),
        ...overrides,
      ],
      child: SchoolApp(tabs: tabs, pages: pages, appOverlay: appOverlay),
    ),
  );
  await tester.pump(const Duration(seconds: 1));
  await tester.pumpAndSettle();
  return runtime;
}

/// يملأ شاشة الدخول ويضغط «دخول».
Future<void> loginWith(
  WidgetTester tester,
  String email,
  String password,
) async {
  Finder field(String label) => find.descendant(
    of: find
        .ancestor(of: find.text(label), matching: find.byType(Column))
        .first,
    matching: find.byType(TextField),
  );
  await tester.enterText(field('الاسم'), email);
  await tester.enterText(field('كلمة السر'), password);
  await tester.tap(find.widgetWithText(ClayButton, 'دخول'));
  await tester.pumpAndSettle();
}

/// يكتب كلمة السر في نافذة [confirmWithPassword] ويضغط [confirm].
Future<void> confirmPassword(
  WidgetTester tester,
  String password, {
  String confirm = 'حذف',
}) async {
  await tester.enterText(find.byKey(const Key('confirm-password')), password);
  await tester.tap(find.widgetWithText(ClayButton, confirm).last);
  await tester.pumpAndSettle();
}

/// ينفّذ عملية على القاعدة (بذر بيانات أو قراءة) داخل اختبار واجهة.
///
/// تُنفَّذ في منطقة الاختبار الوهمية نفسها (لا `runAsync`)، لأن استعلامات
/// drift المتدفقة في الشاشات تعيش فيها وتحجز المنفّذ حتى تُكمل بإطار؛ فلو
/// انتظرت العملية في منطقة حقيقية لبقيت معلّقة إلى الأبد. ويُدفع إطار بعدها
/// لتصل النتائج الجديدة إلى الشاشة. لا تصلح للعمليات التي تحتاج عزلاً
/// حقيقياً (اشتقاق كلمات السر).
Future<T> runDb<T>(WidgetTester tester, Future<T> Function() action) async {
  final result = await action();
  // إطاران: الأول يطلق إعادة جلب الاستعلامات، والثاني يوصل نتائجها.
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
  return result;
}

/// مصدر صور وهمي: يعيد [bytes] كأن المستخدم التقطها (أو `null` كأنه ألغى).
class FakePhotoSource implements PhotoSource {
  FakePhotoSource(this.bytes);

  Uint8List? bytes;
  int captures = 0;

  @override
  Future<Uint8List?> capture(BuildContext context) async {
    captures++;
    return bytes;
  }
}

/// منتقي ملفات وهمي: يعيد [file] كأن المستخدم اختاره (أو `null` كأنه ألغى).
class FakeFileSource implements FileSource {
  FakeFileSource(this.file);

  PickedFile? file;
  final List<List<String>> requests = [];

  @override
  Future<PickedFile?> pick(
    BuildContext context, {
    required List<String> extensions,
  }) async {
    requests.add(extensions);
    return file;
  }
}

/// منتقي مجلدات وهمي: يعيد [path] كأن المستخدم اختاره (أو `null` كأنه ألغى).
class FakeDirectorySource implements DirectorySource {
  FakeDirectorySource(this.path);

  String? path;
  int requests = 0;

  @override
  Future<String?> pick(BuildContext context, {required String title}) async {
    requests++;
    return path;
  }
}

/// مصدر رموز وهمي: يُدفع إليه الرمز بـ [emit] كأنه مُسح بالكاميرا.
class FakeQrSource implements QrCodeSource {
  FakeQrSource({this.requiresPreview = false});

  /// كالكاميرا الحقيقية (`mobile_scanner`): لا تبدأ إلا بعد أن تُبنى معاينتها على الشاشة. قارئ
  /// الحاسوب لا معاينة له.
  final bool requiresPreview;

  final StreamController<String> _controller =
      StreamController<String>.broadcast();

  bool started = false;
  bool disposed = false;

  final Completer<void> _attached = Completer<void>();

  void emit(String code) => _controller.add(code);

  @override
  Stream<String> get codes => _controller.stream;

  @override
  Widget buildPreview(BuildContext context) => _FakePreview(_attached);

  @override
  Future<void> start() async {
    if (requiresPreview) {
      await _attached.future.timeout(const Duration(milliseconds: 500));
    }
    started = true;
  }

  @override
  Future<void> dispose() async {
    disposed = true;
    await _controller.close();
  }
}

class _FakePreview extends StatefulWidget {
  const _FakePreview(this.attached);

  final Completer<void> attached;

  @override
  State<_FakePreview> createState() => _FakePreviewState();
}

class _FakePreviewState extends State<_FakePreview> {
  @override
  void initState() {
    super.initState();
    if (!widget.attached.isCompleted) widget.attached.complete();
  }

  @override
  Widget build(BuildContext context) =>
      const ColoredBox(color: Colors.black, child: SizedBox.expand());
}

/// تغذية راجعة وهمية تسجّل ما نُفّذ منها.
class RecordingScanFeedback implements ScanFeedback {
  final List<String> events = [];

  @override
  Future<void> success() async => events.add('success');

  @override
  Future<void> warning() async => events.add('warning');

  @override
  Future<void> failure() async => events.add('failure');
}

/// عارض PDF وهمي: يسجّل ما طُلب عرضه دون معاينة حقيقية.
class FakePdfPresenter implements PdfPresenter {
  final List<({Uint8List bytes, String fileName, String title})> shown = [];

  /// طابعة النوع التي مُرِّرت مع كل عرض (`null` إن لم تُعيَّن).
  final List<PrinterChoice?> printers = [];

  @override
  Future<void> show(
    BuildContext context, {
    required Uint8List bytes,
    required String fileName,
    required String title,
    PrinterChoice? printer,
  }) async {
    shown.add((bytes: bytes, fileName: fileName, title: title));
    printers.add(printer);
  }
}

/// يفتح قسماً من قائمة «المزيد»: ينتقل إلى تبويبها ثم يمرّر القائمة حتى
/// يظهر القسم (القائمة أطول من الشاشة) ويضغط عليه.
Future<void> openMoreEntry(WidgetTester tester, String label) async {
  await tester.tap(find.text('المزيد').last);
  await tester.pumpAndSettle();
  final entry = find.text(label);
  if (entry.evaluate().isEmpty) {
    await tester.scrollUntilVisible(
      entry,
      200,
      scrollable: find.byType(Scrollable).last,
    );
  }
  // يظهر القسم كاملاً (لا نصفه خلف الشريط السفلي) قبل الضغط عليه.
  await tester.ensureVisible(entry);
  await tester.pumpAndSettle();
  await tester.tap(entry);
  await tester.pumpAndSettle();
}

/// يحمّل خط الواجهة من ملفه؛ دونه تُقاس النصوص بخط الاختبار (أعرض بكثير) فيفيض ما لا يفيض في التطبيق.
Future<void> loadUiFont() async {
  final loader = FontLoader('packages/$clayFontPackage/$clayFontFamily');
  final font = File('../../packages/ui/assets/fonts/Cairo.ttf')
      .readAsBytesSync();
  loader.addFont(Future.value(ByteData.sublistView(font)));
  await loader.load();
}

/// يفتح كل شاشة من [paths] على هاتف صغير (320) ثم بخط مكبّر 1.6 مرة، ويتحقق أن لا نص يفيض، وأن كل ما يُضغط 48
/// على الأقل وله اسم يقرؤه قارئ الشاشة. ثم يفتحها كاملة الطول على هاتف وعلى حاسوب ويتحقق أن لا شيء فيها يغيّر
/// مكانه بين الشكلين ([lookDifferences]). التطبيق مفتوح على تبويباته ([tabs])، والخط محمّل بـ [loadUiFont].
Future<void> checkScreens(
  WidgetTester tester, {
  required List<String> tabs,
  required List<String> paths,
}) async {
  final semantics = tester.ensureSemantics();
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  final problems = <String>[];
  Future<void> settle() async {
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 150));
    }
  }

  void collect(String where) {
    for (
      Object? e = tester.takeException();
      e != null;
      e = tester.takeException()
    ) {
      problems.add('$where: ${'$e'.split('\n').first}');
    }
  }

  for (final (width, height, scale, looks) in [
    (320.0, 700.0, 1.0, false),
    (390.0, 700.0, 1.6, false),
    // بهذا الطول يُبنى ما تحت أسفل الشاشة أيضاً.
    (390.0, 4000.0, 1.0, true),
    (1280.0, 4000.0, 1.0, true),
  ]) {
    tester.view.physicalSize = Size(width, height);
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    await settle();
    for (final path in [...tabs, ...paths]) {
      final where = '$path (عرض $width، خط ×$scale)';
      final router = GoRouter.of(tester.element(find.byType(Scaffold).first));
      final tab = tabs.contains(path);
      if (tab) {
        router.go(path);
      } else {
        unawaited(router.push(path));
      }
      await settle();
      collect(where);
      if (looks) {
        problems.addAll([
          for (final line in await lookDifferences(tester)) '$where: $line',
        ]);
      }
      for (final guideline in [
        if (!looks) ...[androidTapTargetGuideline, labeledTapTargetGuideline],
      ]) {
        final result = await guideline.evaluate(tester);
        problems.addAll([
          for (final line in (result.reason ?? '').split('\n'))
            // رمز QR النصي يُحدَّد وينسخ بالضغط المطوّل، وليس زراً.
            if (line.startsWith('SemanticsNode') &&
                !line.contains('isReadOnly'))
              '$where: $line',
        ]);
      }
      if (!tab) {
        router.pop();
        await settle();
        collect('$where بعد الرجوع');
      }
    }
  }
  semantics.dispose();
  expect(problems, isEmpty);
}
