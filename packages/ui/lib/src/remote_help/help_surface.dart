import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:school_core/school_core.dart';

import 'help_zones.dart';

/// مساحة التطبيق التي تُصوَّر وتُلمس أثناء المساعدة من بعيد. دونها يُرسم ما بداخلها كما هو.
class HelpBoundary extends SingleChildRenderObjectWidget {
  const HelpBoundary({required Widget super.child, super.key});

  @override
  RenderHelpBoundary createRenderObject(BuildContext context) =>
      RenderHelpBoundary();
}

class RenderHelpBoundary extends RenderRepaintBoundary {
  Future<ui.Image>? grab(Rect bounds, double ratio) =>
      (layer as OffsetLayer?)?.toImage(bounds, pixelRatio: ratio);
}

/// شاشة التطبيق أمام المطوّر: صورتها من طبقة رسم التطبيق نفسه ولمساته تُعاد داخله، فلا يبلغ شيئاً خارج التطبيق.
class HelpSurface implements HelpTarget {
  HelpSurface({required this.boundary, required this.onBack}) {
    GestureBinding.instance.pointerRouter.addGlobalRoute(_watch);
    HardwareKeyboard.instance.addHandler(_watchKeys);
    // لا يُزال هذا النداء بعد تسجيله، فيُسجَّل مرة واحدة للتطبيق كله.
    if (!_framesWatched) {
      _framesWatched = true;
      SchedulerBinding.instance.addPersistentFrameCallback((_) => _painted++);
    }
  }

  /// أقصى عرض للصورة: هاتف واقف، أو شاشة عريضة (حاسوب).
  static const int phoneWidth = 544;
  static const int wideWidth = 1280;

  static bool _framesWatched = false;
  static int _painted = 0;

  /// جهاز اللمس المصنوع: يميّز لمسات المطوّر عن لمسات صاحب الجهاز.
  static const int _device = 0x48454c50;

  /// آخر ما ضغط في التطبيق هو المطوّر. يمنع به كاتب القاعدة عمليات المال ([ownerTables]).
  static bool lastInputRemote = false;

  /// جداول لا يكتبها إلا ضغط صاحب الجهاز، ولو فات الواجهة زر منها.
  static const Set<String> ownerTables = {
    'payments',
    'teacher_payments',
    'staff_debts',
    'class_fee_payments',
    'class_teacher_payments',
    'event_payments',
  };

  final GlobalKey boundary;
  final Future<void> Function() onBack;

  int _seen = -1;
  int _pointer = 1 << 28;

  /// لمسة للمطوّر بدأت ولم تنتهِ.
  Offset? _at;

  /// أين لمس المطوّر، ليراه صاحب الجهاز: تبقى نصف ثانية بعد رفعها.
  final ValueNotifier<Offset?> mark = ValueNotifier(null);
  Timer? _markOff;

  void _show(Offset at) {
    mark.value = at;
    _markOff?.cancel();
    _markOff = Timer(const Duration(milliseconds: 500), () {
      mark.value = null;
    });
  }

  /// بدأت على ما لا يضغطه إلا صاحب الجهاز: تمرّر الصفحة ولا تضغط.
  Offset? _heldFrom;
  bool _dragged = false;
  Timer? _ownerBusy;

  void dispose() {
    release();
    _ownerBusy?.cancel();
    _markOff?.cancel();
    mark.dispose();
    lastInputRemote = false;
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_watch);
    HardwareKeyboard.instance.removeHandler(_watchKeys);
  }

  /// صاحب الجهاز يلمس: له الأولوية، وتُرفع لمسة المطوّر، وتُترك لمساته ثانيةً بعده.
  void _watch(PointerEvent event) {
    if (event.device == _device || event is! PointerDownEvent) return;
    _ownerActed();
    scheduleMicrotask(release);
  }

  bool _watchKeys(KeyEvent event) {
    _ownerActed();
    return false;
  }

  void _ownerActed() {
    lastInputRemote = false;
    _ownerBusy?.cancel();
    _ownerBusy = Timer(const Duration(seconds: 1), () {});
  }

  RenderHelpBoundary? get _box {
    final box = boundary.currentContext?.findRenderObject();
    return box is RenderHelpBoundary && box.attached && box.hasSize
        ? box
        : null;
  }

  /// الشاشة مخفية: فيها سرّ، أو التطبيق ليس أمام صاحبه.
  @override
  bool get hidden {
    final state = SchedulerBinding.instance.lifecycleState;
    return HelpHidden.active ||
        (state != null &&
            state != AppLifecycleState.resumed &&
            state != AppLifecycleState.inactive);
  }

  @override
  bool takeChanged() {
    if (_seen == _painted) return false;
    _seen = _painted;
    return true;
  }

  @override
  Future<HelpImage?> capture() async {
    if (hidden) return null;
    if (SchedulerBinding.instance.hasScheduledFrame) {
      await SchedulerBinding.instance.endOfFrame;
    }
    final box = _box;
    if (box == null || hidden || box.size.isEmpty) return null;
    final size = box.size;
    final view = View.of(boundary.currentContext!);
    final limit = size.width > size.height ? wideWidth : phoneWidth;
    final pixels = size.width * view.devicePixelRatio;
    final width = (pixels < limit ? pixels : limit) ~/ 16 * 16;
    if (width == 0) return null;
    // toImage تقرّب إلى أعلى، فيُنقص شعرة لتخرج الأبعاد من مضاعفات 16 كما يريدها المرمِّز.
    final ratio = (width - 0.01) / size.width;
    final content = (size.height * ratio).ceil();
    final height = (content + 15) ~/ 16 * 16;
    final image = await box.grab(
      Offset.zero & Size(size.width, (height - 0.01) / ratio),
      ratio,
    );
    if (image == null) return null;
    try {
      final data = await image.toByteData();
      if (data == null) return null;
      return HelpImage(
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
        image.width,
        image.height,
        content,
      );
    } finally {
      image.dispose();
    }
  }

  @override
  HelpRefusal? touch(HelpTouch kind, double x, double y, Duration at) {
    final box = _box;
    if (box == null) return null;
    if (kind == HelpTouch.down) {
      if (hidden) return HelpRefusal.hidden;
      if (_ownerBusy?.isActive ?? false) return HelpRefusal.ownerBusy;
      release();
    } else if (_at == null) {
      // تتمة لمسة رُفعت أو رُفضت.
      return null;
    }
    final size = box.size;
    final to = box.localToGlobal(Offset(x * size.width, y * size.height));
    final viewId = View.of(boundary.currentContext!).viewId;
    _show(to);
    switch (kind) {
      case HelpTouch.down:
        lastInputRemote = true;
        final hit = HitTestResult();
        WidgetsBinding.instance.hitTestInView(hit, to, viewId);
        _at = to;
        if (hit.path.any((entry) => entry.target is RenderHelpOwnerOnly)) {
          _heldFrom = to;
          _dragged = false;
          return null;
        }
        _pointer++;
        _dispatch(
          PointerDownEvent(
            viewId: viewId,
            timeStamp: at,
            pointer: _pointer,
            device: _device,
            position: to,
          ),
        );
      case HelpTouch.move:
        final from = _at!;
        _at = to;
        final held = _heldFrom;
        if (held != null) {
          _dragged |= (to - held).distance > kTouchSlop;
          if (_dragged) {
            _dispatch(
              PointerScrollEvent(
                viewId: viewId,
                timeStamp: at,
                device: _device,
                position: held,
                scrollDelta: from - to,
              ),
            );
          }
          return null;
        }
        _dispatch(
          PointerMoveEvent(
            viewId: viewId,
            timeStamp: at,
            pointer: _pointer,
            device: _device,
            position: to,
            delta: to - from,
          ),
        );
      case HelpTouch.up:
        final held = _heldFrom != null;
        _at = _heldFrom = null;
        if (held) return _dragged ? null : HelpRefusal.ownerOnly;
        _dispatch(
          PointerUpEvent(
            viewId: viewId,
            timeStamp: at,
            pointer: _pointer,
            device: _device,
            position: to,
          ),
        );
      case HelpTouch.cancel:
        release();
    }
    return null;
  }

  void _dispatch(PointerEvent event) =>
      GestureBinding.instance.handlePointerEvent(event);

  @override
  void release() {
    final at = _at;
    final held = _heldFrom != null;
    _at = _heldFrom = null;
    if (at == null || held) return;
    _dispatch(
      PointerCancelEvent(pointer: _pointer, device: _device, position: at),
    );
  }

  /// الحقل المفتوح للكتابة، أو سبب رفضها.
  (EditableTextState?, HelpRefusal?) get _field {
    if (hidden) return (null, HelpRefusal.hidden);
    final focus = FocusManager.instance.primaryFocus?.context;
    final field = focus?.findAncestorStateOfType<EditableTextState>();
    if (field == null || field.widget.readOnly) {
      return (null, HelpRefusal.noField);
    }
    if (field.widget.obscureText) return (null, HelpRefusal.hidden);
    return (field, null);
  }

  HelpRefusal? _edit(TextEditingValue Function(TextEditingValue value) change) {
    final (field, refusal) = _field;
    if (field == null) return refusal;
    lastInputRemote = true;
    field.userUpdateTextEditingValue(
      change(field.textEditingValue),
      SelectionChangedCause.keyboard,
    );
    return null;
  }

  static TextEditingValue _put(
    TextEditingValue value,
    TextRange range,
    String text,
  ) => TextEditingValue(
    text: range.textBefore(value.text) + text + range.textAfter(value.text),
    selection: TextSelection.collapsed(offset: range.start + text.length),
  );

  static TextRange _selected(TextEditingValue value) => value.selection.isValid
      ? value.selection
      : TextRange.collapsed(value.text.length);

  @override
  HelpRefusal? type(String text) =>
      _edit((value) => _put(value, _selected(value), text));

  @override
  HelpRefusal? erase() => _edit((value) {
    final range = _selected(value);
    if (!range.isCollapsed) return _put(value, range, '');
    final before = range.textBefore(value.text).characters;
    if (before.isEmpty) return value;
    final start = before.skipLast(1).string.length;
    return _put(value, TextRange(start: start, end: range.start), '');
  });

  @override
  HelpRefusal? enter() {
    final (field, refusal) = _field;
    if (field == null) return refusal;
    if (field.widget.maxLines != 1) return type('\n');
    if (field.context.findAncestorRenderObjectOfType<RenderHelpOwnerOnly>() !=
        null) {
      return HelpRefusal.ownerOnly;
    }
    lastInputRemote = true;
    field.performAction(field.widget.textInputAction ?? TextInputAction.done);
    return null;
  }

  @override
  HelpRefusal? back() {
    if (_ownerBusy?.isActive ?? false) return HelpRefusal.ownerBusy;
    lastInputRemote = true;
    unawaited(onBack());
    return null;
  }
}
