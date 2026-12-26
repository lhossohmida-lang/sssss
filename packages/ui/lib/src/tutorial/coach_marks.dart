import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:school_core/school_core.dart';

import '../clay/clay_icons.dart';
import '../shell/providers.dart';
import '../theme/clay_theme.dart';
import '../theme/clay_tokens.dart';
import 'tutorial_progress.dart';

/// سجلّ العناصر التي تشير إليها الجولة التعليمية: لكل اسم العناصر الظاهرة به الآن.
///
/// لا مفاتيح عامة (GlobalKey): قد تُبنى الشاشة نفسها مرتين في اللحظة نفسها (انتقال بين
/// صفحتين أو صفحتان في المكدس)، فيُختار آخر عنصر ظاهر بالاسم.
abstract final class CoachKeys {
  static final Map<String, List<BuildContext>> _targets = {};

  static void _add(String id, BuildContext context) =>
      (_targets[id] ??= []).add(context);

  static void _remove(String id, BuildContext context) {
    final list = _targets[id];
    if (list == null) return;
    list.remove(context);
    if (list.isEmpty) _targets.remove(id);
  }

  /// صندوق آخر عنصر ظاهر باسم [id] (مثل `groups.add` أو `nav:/groups`)، أو `null`.
  static RenderBox? boxOf(String id) {
    final list = _targets[id];
    if (list == null) return null;
    for (final context in list.reversed) {
      if (!context.mounted) continue;
      final box = context.findRenderObject();
      if (box is RenderBox && box.attached && box.hasSize) return box;
    }
    return null;
  }
}

/// يجعل [child] عنصراً تستطيع الجولة التعليمية أن تشير إليه باسم [id].
class CoachTarget extends StatefulWidget {
  const CoachTarget({required this.id, required this.child, super.key});

  final String id;
  final Widget child;

  @override
  State<CoachTarget> createState() => _CoachTargetState();
}

class _CoachTargetState extends State<CoachTarget> {
  @override
  void initState() {
    super.initState();
    CoachKeys._add(widget.id, context);
  }

  @override
  void didUpdateWidget(CoachTarget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.id != widget.id) {
      CoachKeys._remove(oldWidget.id, context);
      CoachKeys._add(widget.id, context);
    }
  }

  @override
  void dispose() {
    CoachKeys._remove(widget.id, context);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// خطوة واحدة: العنصر الذي يجب الضغط عليه، وشرح ما يفعله.
class CoachStep {
  const CoachStep(this.target, this.message);

  final String target;
  final String message;
}

/// جولات الشرح: لكل شاشة خطواتها، تظهر أول مرة تُفتح فيها الشاشة فقط، وخطوة بعد خطوة.
/// لا تُظهر كل شيء دفعة واحدة: فقط ما يخص الشاشة التي فُتحت (طلب صاحب المشروع 2026-12-13).
abstract final class CoachTours {
  /// رمز إتمام جولة [path] في تقدّم الدليل.
  static String token(String path) => 'coach:$path';

  static Map<String, List<CoachStep>> get _admin => {
    // الرئيسية: تجبر على فتح أول خانة (الأفواج، وإلا الأقسام، وإلا التلاميذ).
    '/dashboard': [
      CoachStep(
        'nav:/groups',
        tr(
          'ابدأ من هنا: اضغط على خانة «الأفواج» لترى أفواج الدعم وتنشئ فوجاً.',
        ),
      ),
      CoachStep(
        'nav:/classes',
        tr(
          'ابدأ من هنا: اضغط على خانة «الأقسام» لترى أقسام المدرسة وبرنامجها.',
        ),
      ),
      CoachStep(
        'nav:/students',
        tr('ابدأ من هنا: اضغط على خانة «التلاميذ» لترى تلاميذك وتسجّل الجدد.'),
      ),
    ],
    '/groups': [
      CoachStep(
        'groups.add',
        tr(
          'اضغط «إنشاء فوج»: تختار المادة، ثم أستاذها، ثم الأيام والتوقيت والسعر.',
        ),
      ),
    ],
    '/groups/new': [
      CoachStep(
        'group.subject',
        tr('أولاً اختر المادة: تظهر بعدها أساتذتها فقط.'),
      ),
      CoachStep(
        'group.teacher',
        tr('ثم اختر أستاذ الفوج من أساتذة هذه المادة.'),
      ),
    ],
    '/classes': [
      CoachStep(
        'classes.add',
        tr(
          'اضغط «إضافة قسم» لكل سنة دراسية، ثم افتحه لترسم برنامجه في الرزنامة وتضيف تلاميذه.',
        ),
      ),
    ],
    '/students': [
      CoachStep(
        'students.add',
        tr('اضغط «تسجيل تلميذ» لإضافة تلميذ: الاسم والسنة والولي، ثم أفواجه.'),
      ),
    ],
    '/payments': [
      CoachStep(
        'payments.add',
        tr('اضغط «تسجيل دفعة» لتسجيل ما دفعه تلميذ وطباعة وصله.'),
      ),
    ],
  };

  /// خطوات جولة الشاشة [path] في التطبيق [app]، أو `null` إن لم تكن لها جولة.
  static List<CoachStep>? forPath(AppIdentity app, String path) =>
      app == AppIdentity.admin ? _admin[path] : null;
}

/// طبقة الجولة التعليمية فوق كل الصفحات: تُظلم الشاشة إلا العنصر المطلوب، وتحيط به حلقة
/// نابضة مع شرحه، ولا تقبل اللمس إلا عليه؛ ضغطه ينفّذ عمله وينقل إلى الخطوة التالية.
class CoachMarkLayer extends ConsumerStatefulWidget {
  const CoachMarkLayer({required this.router, super.key});

  final GoRouter router;

  @override
  ConsumerState<CoachMarkLayer> createState() => _CoachMarkLayerState();
}

class _CoachMarkLayerState extends ConsumerState<CoachMarkLayer>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  );
  final GlobalKey _layerKey = GlobalKey();
  String _path = '';
  String? _tourPath;
  List<CoachStep> _steps = const [];
  int _index = 0;
  Rect? _hole;
  Timer? _finder;
  int _waited = 0;
  bool _pointerRouted = false;

  /// المدة التي ينتظرها كل عنصر ليظهر قبل تخطّي خطوته (بلا صلاحية أو غير مفعّل).
  static const int _maxWaitTicks = 8;

  @override
  void initState() {
    super.initState();
    widget.router.routerDelegate.addListener(_onRoute);
    WidgetsBinding.instance.addPostFrameCallback((_) => _onRoute());
  }

  @override
  void dispose() {
    widget.router.routerDelegate.removeListener(_onRoute);
    _finder?.cancel();
    _unroute();
    _pulse.dispose();
    super.dispose();
  }

  String _currentPath() {
    try {
      return widget.router.routerDelegate.currentConfiguration.uri.path;
    } on Object {
      return '';
    }
  }

  void _onRoute() {
    final path = _currentPath();
    if (path == _path) return;
    _path = path;
    // مغادرة شاشة الجولة تنهيها (ضغط خانة في الشريط مثلاً هو آخر خطواتها).
    if (_tourPath != null && _tourPath != path) unawaited(_finish());
    unawaited(_maybeStart(path));
  }

  Future<void> _maybeStart(String path) async {
    if (!mounted || _tourPath != null) return;
    if (!ref.read(tutorialWelcomeEnabledProvider)) return;
    final progress = ref.read(tutorialProgressProvider);
    if (progress == null) return;
    final steps = CoachTours.forPath(ref.read(runtimeProvider).app, path);
    if (steps == null || steps.isEmpty) return;
    final state = await progress.load();
    if (!mounted || state.isDone(CoachTours.token(path)) || _path != path) {
      return;
    }
    setState(() {
      _tourPath = path;
      _steps = steps;
      _index = 0;
      _hole = null;
    });
    _seek();
  }

  /// يبحث عن عنصر الخطوة الحالية حتى يظهر، ويتخطاها إن لم يظهر.
  void _seek() {
    _finder?.cancel();
    _waited = 0;
    _finder = Timer.periodic(const Duration(milliseconds: 250), (_) {
      if (!mounted || _tourPath == null) return;
      final rect = _targetRect();
      if (rect != null) {
        _finder?.cancel();
        _route();
        if (!_pulse.isAnimating) _pulse.repeat(reverse: true);
        setState(() => _hole = rect);
        return;
      }
      if (++_waited >= _maxWaitTicks) {
        _finder?.cancel();
        _advance();
      }
    });
  }

  Rect? _targetRect() {
    if (_index >= _steps.length) return null;
    final box = CoachKeys.boxOf(_steps[_index].target);
    final layer = _layerKey.currentContext?.findRenderObject();
    if (box == null || layer is! RenderBox) return null;
    final origin = layer.globalToLocal(box.localToGlobal(Offset.zero));
    final rect = origin & box.size;
    // عنصر خارج الشاشة (في تبويب مخفي) لا يُشار إليه.
    if (!(Offset.zero & layer.size).overlaps(rect)) return null;
    return rect.inflate(6);
  }

  void _route() {
    if (_pointerRouted) return;
    GestureBinding.instance.pointerRouter.addGlobalRoute(_onPointer);
    _pointerRouted = true;
  }

  void _unroute() {
    if (!_pointerRouted) return;
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_onPointer);
    _pointerRouted = false;
  }

  /// ضغطة على العنصر المطلوب (تمر إليه لينفّذ عمله) تنقل إلى الخطوة التالية.
  void _onPointer(PointerEvent event) {
    if (event is! PointerUpEvent) return;
    final hole = _hole;
    final layer = _layerKey.currentContext?.findRenderObject();
    if (hole == null || layer is! RenderBox) return;
    if (!hole.contains(layer.globalToLocal(event.position))) return;
    // بعد أن يعالج العنصر ضغطته.
    WidgetsBinding.instance.addPostFrameCallback((_) => _advance());
  }

  void _advance() {
    if (!mounted || _tourPath == null) return;
    _unroute();
    if (_index + 1 >= _steps.length) {
      unawaited(_finish());
      return;
    }
    setState(() {
      _index++;
      _hole = null;
    });
    _seek();
  }

  Future<void> _finish() async {
    final path = _tourPath;
    _finder?.cancel();
    _unroute();
    _pulse.stop();
    if (mounted) {
      setState(() {
        _tourPath = null;
        _hole = null;
        _steps = const [];
      });
    }
    if (path != null) {
      await ref
          .read(tutorialProgressProvider)
          ?.markDone(CoachTours.token(path));
    }
    // انتهت جولة الشاشة السابقة: لعل للشاشة الحالية جولتها.
    if (mounted && path != null && path != _path) unawaited(_maybeStart(_path));
  }

  @override
  Widget build(BuildContext context) {
    // الدخول يأتي بعد فتح الرئيسية أحياناً: تبدأ جولتها حين يُعرف الحساب.
    ref.listen(tutorialProgressProvider, (_, next) {
      if (next != null) unawaited(_maybeStart(_path));
    });
    final hole = _hole;
    if (_tourPath == null || hole == null) {
      return SizedBox.expand(key: _layerKey, child: const IgnorePointer());
    }
    final p = context.palette;
    final text = Theme.of(context).textTheme;
    final size = MediaQuery.sizeOf(context);
    final below = hole.center.dy < size.height / 2;
    final step = _steps[_index];
    return Material(
      key: _layerKey,
      type: MaterialType.transparency,
      child: Stack(
        fit: StackFit.expand,
        children: [
          CoachHoleBarrier(
            hole: hole,
            child: AnimatedBuilder(
              animation: _pulse,
              builder: (context, _) => CustomPaint(
                painter: CoachScrimPainter(
                  hole: _targetRect() ?? hole,
                  pulse: _pulse.value,
                  ring: p.accent,
                ),
              ),
            ),
          ),
          PositionedDirectional(
            start: ClaySpacing.lg,
            end: ClaySpacing.lg,
            top: below ? hole.bottom + ClaySpacing.lg : null,
            bottom: below ? null : size.height - hole.top + ClaySpacing.lg,
            child: Semantics(
              liveRegion: true,
              child: Container(
                key: const Key('coach-bubble'),
                padding: const EdgeInsets.all(ClaySpacing.md),
                decoration: BoxDecoration(
                  color: p.surface,
                  borderRadius: BorderRadius.circular(ClayRadius.lg),
                  boxShadow: const [
                    BoxShadow(blurRadius: 18, color: Color(0x55000000)),
                  ],
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        ClayIcon(Icons.touch_app_outlined, color: p.accent),
                        const SizedBox(width: ClaySpacing.sm),
                        Expanded(
                          child: Text(step.message, style: text.bodyMedium),
                        ),
                      ],
                    ),
                    Align(
                      alignment: AlignmentDirectional.centerEnd,
                      child: TextButton(
                        key: const Key('coach-skip'),
                        onPressed: () => unawaited(_finish()),
                        child: Text(tr('تخطي الشرح')),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// يمنع اللمس في كل مساحته إلا داخل [hole]، فيمر اللمس هناك إلى العنصر تحته.
class CoachHoleBarrier extends SingleChildRenderObjectWidget {
  const CoachHoleBarrier({required this.hole, super.child, super.key});

  final Rect hole;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderHoleBarrier(hole);

  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject) =>
      (renderObject as _RenderHoleBarrier).hole = hole;
}

class _RenderHoleBarrier extends RenderProxyBox {
  _RenderHoleBarrier(this.hole);

  Rect hole;

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    if (!size.contains(position) || hole.contains(position)) return false;
    result.add(BoxHitTestEntry(this, position));
    return true;
  }
}

/// تظليل كل المساحة إلا [hole]، وحلقة حوله تتسع مع [pulse] (0 إلى 1).
class CoachScrimPainter extends CustomPainter {
  const CoachScrimPainter({
    required this.hole,
    required this.pulse,
    required this.ring,
    this.scrim = const Color(0xA6000000),
    this.ringWidth = 3,
  });

  final Rect hole;
  final double pulse;
  final Color ring;
  final Color scrim;
  final double ringWidth;

  @override
  void paint(Canvas canvas, Size size) {
    final radius = Radius.circular(ClayRadius.lg);
    final shade = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(Offset.zero & size)
      ..addRRect(RRect.fromRectAndRadius(hole, radius));
    canvas.drawPath(shade, Paint()..color = scrim);
    final grow = 4 + 8 * pulse;
    canvas.drawRRect(
      RRect.fromRectAndRadius(hole.inflate(grow), radius),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = ringWidth
        ..color = ring.withValues(alpha: 1 - pulse * 0.6),
    );
  }

  @override
  bool shouldRepaint(CoachScrimPainter old) =>
      old.hole != hole ||
      old.pulse != pulse ||
      old.ring != ring ||
      old.scrim != scrim ||
      old.ringWidth != ringWidth;
}
