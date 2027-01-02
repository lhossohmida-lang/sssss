import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

/// ما يبلغه المطوّر من صفحة أثناء المساعدة من بعيد.
enum HelpAccess {
  /// يراها ويضغط.
  open,

  /// يراها ويمرّر فيها، والضغط لصاحب الجهاز وحده (مال، رسائل، حسابات).
  ownerOnly,

  /// لا يراها أصلاً (محادثات، دليل الهواتف).
  hidden;

  Widget wrap(Widget child) => switch (this) {
    open => child,
    ownerOnly => HelpOwnerOnly(child: child),
    hidden => HelpHidden(child: child),
  };
}

/// ما بداخله لا يضغطه المطوّر أثناء المساعدة من بعيد؛ صاحب الجهاز يضغطه كالعادة.
class HelpOwnerOnly extends SingleChildRenderObjectWidget {
  const HelpOwnerOnly({required Widget super.child, super.key});

  @override
  RenderHelpOwnerOnly createRenderObject(BuildContext context) =>
      RenderHelpOwnerOnly();
}

/// يعرفه [HelpSurface] في مسار اللمسة.
class RenderHelpOwnerOnly extends RenderProxyBox {}

/// ما دام ظاهراً في الشجرة تُخفى شاشة التطبيق كلها عن المطوّر.
class HelpHidden extends StatefulWidget {
  const HelpHidden({required this.child, super.key});

  final Widget child;

  static final ValueNotifier<int> _count = ValueNotifier(0);

  /// هل في التطبيق الآن ما يجب ألا يُرى؟
  static bool get active => _count.value > 0;

  static void _add() => _count.value++;

  /// بعد رسم الإطار الذي زالت منه، فلا تبقى صورته.
  static void _remove() => SchedulerBinding.instance
    ..addPostFrameCallback((_) => _count.value--)
    ..scheduleFrame();

  @override
  State<HelpHidden> createState() => _HelpHiddenState();
}

class _HelpHiddenState extends State<HelpHidden> {
  @override
  void initState() {
    super.initState();
    HelpHidden._add();
  }

  @override
  void dispose() {
    HelpHidden._remove();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// حول كل حقل نص: حقل كلمة سر (ولو أُظهرت حروفه بعد ذلك) يخفي الشاشة عن المطوّر ما دام مفتوحاً.
class HelpSecretField extends StatefulWidget {
  const HelpSecretField({
    required this.obscured,
    required this.child,
    super.key,
  });

  final bool obscured;
  final Widget child;

  @override
  State<HelpSecretField> createState() => _HelpSecretFieldState();
}

class _HelpSecretFieldState extends State<HelpSecretField> {
  bool _secret = false;

  void _check() {
    if (_secret || !widget.obscured) return;
    _secret = true;
    HelpHidden._add();
  }

  @override
  void initState() {
    super.initState();
    _check();
  }

  @override
  void didUpdateWidget(HelpSecretField old) {
    super.didUpdateWidget(old);
    _check();
  }

  @override
  void dispose() {
    if (_secret) HelpHidden._remove();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
