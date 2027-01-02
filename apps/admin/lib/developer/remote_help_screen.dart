import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:school_core/school_core.dart';
import 'package:school_ui/school_ui.dart';

/// واجهة المطوّر ← «مساعدة من بعيد»: من ينتظر الآن، وما استُهلك من سقف الشهر، ومفتاحا الإيقاف.
class RemoteHelpListScreen extends ConsumerStatefulWidget {
  const RemoteHelpListScreen({required this.password, super.key});

  final String password;

  @override
  ConsumerState<RemoteHelpListScreen> createState() =>
      _RemoteHelpListScreenState();
}

class _RemoteHelpListScreenState extends ConsumerState<RemoteHelpListScreen> {
  HelpOverview? _overview;
  String? _error;
  bool _busy = false;
  late final Timer _timer;

  @override
  void initState() {
    super.initState();
    unawaited(_overviewNow());
    _timer = Timer.periodic(
      const Duration(seconds: 4),
      (_) => unawaited(_load()),
    );
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    // جلسة مفتوحة فوق القائمة: لا داعي للسؤال.
    if (_busy || ModalRoute.of(context)?.isCurrent == false) return;
    await _overviewNow();
  }

  Future<void> _overviewNow() =>
      _run((directory) => directory.overview(widget.password));

  Future<void> _run(Future<HelpOverview> Function(HelpDirectory) call) async {
    final directory = ref.read(helpDirectoryProvider);
    if (directory == null) return;
    _busy = true;
    try {
      final overview = await call(directory);
      if (mounted) {
        setState(() {
          _overview = overview;
          _error = null;
        });
      }
    } on HelpException catch (e) {
      if (mounted) setState(() => _error = e.failure.message);
    } finally {
      _busy = false;
    }
  }

  void _open(HelpWaiting waiting) => unawaited(
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) =>
            RemoteViewerScreen(password: widget.password, waiting: waiting),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final overview = _overview;
    String gigabytes(int bytes) => (bytes / (1 << 30)).toStringAsFixed(2);
    return Scaffold(
      appBar: ClayAppBar(title: tr('مساعدة من بعيد'), showBack: true),
      body: ListView(
        padding: const EdgeInsets.all(ClaySpacing.screenPadding),
        children: [
          if (_error case final error?) FormErrorText(error),
          if (overview == null && _error == null)
            const Center(child: CircularProgressIndicator()),
          if (overview != null) ...[
            if (overview.waiting.isEmpty)
              ClayCard(
                child: Text(
                  tr(
                    'لا أحد ينتظر. اطلب من صاحب المدرسة أن يفتح «المزيد» ثم «مساعدة من المطوّر» ويضغط «اطلب المساعدة».',
                  ),
                  style: text.bodyMedium,
                ),
              ),
            for (final waiting in overview.waiting)
              Padding(
                padding: const EdgeInsets.only(bottom: ClaySpacing.md),
                child: ClayCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        waiting.name.isEmpty
                            ? tr('تجربة بلا اسم')
                            : waiting.name,
                        style: text.titleMedium,
                      ),
                      Text(
                        waiting.trial
                            ? tr('تجربة، من {0}', [tr(waiting.label)])
                            : tr('مدرسة، من {0}', [tr(waiting.label)]),
                        style: text.bodySmall,
                      ),
                      const SizedBox(height: ClaySpacing.md),
                      ClayButton(
                        label: tr('اطلب التحكم'),
                        icon: Icons.screen_share_outlined,
                        onPressed: () => _open(waiting),
                      ),
                    ],
                  ),
                ),
              ),
            const SizedBox(height: ClaySpacing.lg),
            Text(
              tr('هذا الشهر: {0} من {1} غيغابايت', [
                gigabytes(overview.monthBytes),
                gigabytes(overview.monthLimit),
              ]),
              style: text.bodySmall,
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(tr('المساعدة من بعيد تعمل')),
              value: overview.enabled,
              onChanged: (value) => _run(
                (directory) =>
                    directory.configure(widget.password, enabled: value),
              ),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(tr('وللتجارب المجانية أيضاً')),
              value: overview.trials,
              onChanged: overview.enabled
                  ? (value) => _run(
                      (directory) =>
                          directory.configure(widget.password, trials: value),
                    )
                  : null,
            ),
          ],
        ],
      ),
    );
  }
}

/// يطلب التحكم، ثم يعرض تطبيق صاحب المدرسة ويرسل لمسات المطوّر.
class RemoteViewerScreen extends ConsumerStatefulWidget {
  const RemoteViewerScreen({
    required this.password,
    required this.waiting,
    super.key,
  });

  final String password;
  final HelpWaiting waiting;

  @override
  ConsumerState<RemoteViewerScreen> createState() => _RemoteViewerScreenState();
}

class _RemoteViewerScreenState extends ConsumerState<RemoteViewerScreen> {
  late final HelpDirectory? _directory = ref.read(helpDirectoryProvider);
  late final HelpPlayer _player = HelpPlayer(onBroken: _broken);
  Timer? _timer;
  HelpViewer? _viewer;
  String? _number;
  String? _over;
  int _breaks = 0;
  int _refusals = 0;

  final _typed = TextEditingController();
  final _typing = FocusNode();
  String _sent = '';

  @override
  void initState() {
    super.initState();
    unawaited(_ask());
  }

  @override
  void dispose() {
    _timer?.cancel();
    if (_over == null) unawaited(_end());
    unawaited(_viewer?.close());
    _viewer?.dispose();
    _player.dispose();
    _typed.dispose();
    _typing.dispose();
    unawaited(helpKeepAwake(on: false));
    super.dispose();
  }

  Future<void> _ask() async {
    await _sync(action: 'ask');
    if (!mounted || _over != null) return;
    _timer = Timer.periodic(const Duration(seconds: 2), (_) {
      // بعد الوصل القناة نفسها تخبر بالنهاية.
      if (_viewer == null) unawaited(_sync());
    });
  }

  Future<void> _end() async {
    try {
      await _directory?.developer(
        widget.password,
        widget.waiting.id,
        action: 'end',
      );
    } on HelpException {
      // تنتهي وحدها بانتهاء وقتها أو بإيقاف صاحب المدرسة.
    }
  }

  Future<void> _sync({String? action}) async {
    final HelpStatus? status;
    try {
      status = await _directory?.developer(
        widget.password,
        widget.waiting.id,
        action: action,
      );
    } on HelpException catch (e) {
      if (mounted && (action != null || e.failure != HelpFailure.offline)) {
        _finish(e.failure.message);
      }
      return;
    }
    if (!mounted || status == null || _viewer != null) return;
    switch (status.stage) {
      case HelpStage.asked:
        setState(() => _number = status!.number);
      case HelpStage.live:
        _begin(status.topic!);
      case HelpStage.waiting:
        _finish(tr('لم يُجب. اطلب من جديد حين يكون أمام التطبيق.'));
      case HelpStage.ended:
        _finish(
          status.reason == 'refused'
              ? tr('رفض صاحب المدرسة الطلب.')
              : tr('انتهت الجلسة.'),
        );
    }
  }

  void _begin(String topic) {
    final viewer = HelpViewer(
      link: ref.read(helpLinkProvider)(topic),
      codecs: HelpPlayer.supported,
      onFrame: _player.show,
      onEnd: () => _finish(tr('انتهت الجلسة.')),
    );
    viewer.addListener(_refused);
    setState(() => _viewer = viewer);
    unawaited(helpKeepAwake(on: true));
  }

  void _finish(String why) {
    _timer?.cancel();
    if (mounted && _over == null) setState(() => _over = why);
  }

  void _broken() {
    // فاكّ الفيديو في هذا الهاتف لا يلحق: بعد ثلاث مرات نكمل بـJPEG.
    if (++_breaks >= 3) _viewer?.codecs = {HelpCodec.jpeg};
    _viewer?.restart();
  }

  void _refused() {
    final viewer = _viewer!;
    if (viewer.refusals == _refusals) return;
    _refusals = viewer.refusals;
    final message = switch (viewer.refusal) {
      HelpRefusal.ownerOnly => tr('هذا الزر يضغطه صاحب المدرسة وحده.'),
      HelpRefusal.hidden => tr('الشاشة مخفية الآن (كلمة سر أو محادثة).'),
      HelpRefusal.ownerBusy => tr('صاحب المدرسة يلمس الشاشة الآن.'),
      HelpRefusal.noField => tr('اضغط على خانة الكتابة أولاً.'),
      null => null,
    };
    if (message == null || !mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(message), duration: const Duration(seconds: 2)),
      );
  }

  /// يرسل ما تغيّر في خانة الكتابة وحده: حذف ما زال، ثم إضافة ما زاد.
  void _type(String value) {
    var same = 0;
    while (same < value.length &&
        same < _sent.length &&
        value[same] == _sent[same]) {
      same++;
    }
    for (final _ in _sent.substring(same).characters) {
      _viewer?.erase();
    }
    if (same < value.length) _viewer?.type(value.substring(same));
    _sent = value;
  }

  void _clearTyped() {
    _typed.clear();
    _sent = '';
  }

  @override
  Widget build(BuildContext context) {
    final viewer = _viewer;
    final over = _over;
    return Scaffold(
      backgroundColor: Colors.black,
      resizeToAvoidBottomInset: true,
      body: SafeArea(
        child: over != null || viewer == null
            ? _Before(over: over, number: _number, name: widget.waiting.name)
            : ListenableBuilder(
                listenable: viewer,
                builder: (context, _) => Column(
                  children: [
                    Expanded(
                      child: _Screen(
                        viewer: viewer,
                        player: _player,
                        onTouch: _clearTyped,
                      ),
                    ),
                    _bar(viewer),
                  ],
                ),
              ),
      ),
    );
  }

  Widget _bar(HelpViewer viewer) {
    final left = viewer.secondsLeft;
    return Material(
      color: const Color(0xff202124),
      child: IconTheme(
        data: const IconThemeData(color: Colors.white),
        child: Row(
          children: [
            IconButton(
              key: const Key('viewer-back'),
              color: Colors.white,
              tooltip: tr('رجوع في تطبيقه'),
              icon: const ClayIcon(ClayIcons.back),
              onPressed: viewer.back,
            ),
            Expanded(
              child: TextField(
                key: const Key('viewer-type'),
                controller: _typed,
                focusNode: _typing,
                style: const TextStyle(color: Colors.white),
                autocorrect: false,
                enableSuggestions: false,
                decoration: InputDecoration(
                  hintText: tr('اكتب في خانته'),
                  hintStyle: const TextStyle(color: Colors.white70),
                  border: InputBorder.none,
                ),
                onChanged: _type,
                onSubmitted: (_) {
                  viewer.enter();
                  _clearTyped();
                },
              ),
            ),
            IconButton(
              color: Colors.white,
              tooltip: tr('امسح حرفاً'),
              icon: const ClayIcon(Icons.backspace_outlined),
              onPressed: () {
                if (_typed.text.isEmpty) return viewer.erase();
                _typed.text = _typed.text.characters.skipLast(1).string;
                _type(_typed.text);
              },
            ),
            if (left != null)
              Text(
                tr('{0} د', [(left / 60).ceil()]),
                style: const TextStyle(color: Colors.white70),
              ),
            TextButton(
              key: const Key('viewer-end'),
              style: TextButton.styleFrom(foregroundColor: Colors.redAccent),
              onPressed: () => Navigator.of(context).pop(),
              child: Text(tr('إنهاء')),
            ),
          ],
        ),
      ),
    );
  }
}

class _Before extends StatelessWidget {
  const _Before({required this.over, required this.number, required this.name});

  final String? over;
  final String? number;
  final String name;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final white = text.bodyLarge!.copyWith(color: Colors.white);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(ClaySpacing.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (over case final why?)
              Text(why, textAlign: TextAlign.center, style: white)
            else ...[
              const CircularProgressIndicator(),
              const SizedBox(height: ClaySpacing.lg),
              Text(
                tr('ننتظر قبول {0}', [name]),
                textAlign: TextAlign.center,
                style: white,
              ),
              if (number case final value?) ...[
                const SizedBox(height: ClaySpacing.lg),
                Text(tr('قل له: الرقم عندك هو'), style: white),
                Text(
                  value,
                  textDirection: TextDirection.ltr,
                  style: text.displayMedium!.copyWith(color: Colors.white),
                ),
              ],
            ],
            const SizedBox(height: ClaySpacing.xl),
            ClayButton(
              label: over == null ? tr('إلغاء') : tr('رجوع'),
              kind: ClayButtonKind.secondary,
              onPressed: () => Navigator.of(context).pop(),
            ),
          ],
        ),
      ),
    );
  }
}

/// صورة التطبيق البعيد: إصبع واحد يلمس فيه، وإصبعان يكبّران الصورة عند المطوّر وحده.
class _Screen extends StatefulWidget {
  const _Screen({
    required this.viewer,
    required this.player,
    required this.onTouch,
  });

  final HelpViewer viewer;
  final HelpPlayer player;
  final VoidCallback onTouch;

  @override
  State<_Screen> createState() => _ScreenState();
}

class _ScreenState extends State<_Screen> {
  final _fingers = <int>{};
  int? _active;
  Size _size = Size.zero;

  void _send(HelpTouch kind, Offset at) =>
      widget.viewer.touch(kind, at.dx / _size.width, at.dy / _size.height);

  void _down(PointerDownEvent event) {
    _fingers.add(event.pointer);
    if (_fingers.length == 1) {
      _active = event.pointer;
      widget.onTouch();
      _send(HelpTouch.down, event.localPosition);
    } else if (_active != null) {
      // إصبع ثانٍ: تكبير عندي، فتُلغى اللمسة عنده.
      _active = null;
      _send(HelpTouch.cancel, event.localPosition);
    }
  }

  void _up(PointerEvent event, HelpTouch kind) {
    _fingers.remove(event.pointer);
    if (event.pointer != _active) return;
    _active = null;
    _send(kind, event.localPosition);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.player,
    builder: (context, _) {
      final content = widget.player.content;
      final note = widget.viewer.lost
          ? tr('ننتظر الصورة من عنده…')
          : widget.viewer.hidden
          ? tr('الشاشة مخفية: فيها كلمة سر أو محادثة، أو تطبيقه في الخلفية.')
          : content == null
          ? tr('ننتظر الصورة من عنده…')
          : null;
      return Stack(
        fit: StackFit.expand,
        children: [
          if (content != null)
            InteractiveViewer(
              panEnabled: false,
              maxScale: 5,
              child: Center(
                child: AspectRatio(
                  aspectRatio: content.width / content.height,
                  child: LayoutBuilder(
                    builder: (context, box) {
                      _size = box.biggest;
                      return Listener(
                        key: const Key('viewer-screen'),
                        behavior: HitTestBehavior.opaque,
                        onPointerDown: _down,
                        onPointerMove: (event) {
                          if (event.pointer == _active) {
                            _send(HelpTouch.move, event.localPosition);
                          }
                        },
                        onPointerUp: (event) => _up(event, HelpTouch.up),
                        onPointerCancel: (event) =>
                            _up(event, HelpTouch.cancel),
                        child: HelpPlayerView(widget.player),
                      );
                    },
                  ),
                ),
              ),
            ),
          if (note != null)
            ColoredBox(
              color: const Color(0xff5f6368),
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.all(ClaySpacing.xl),
                  child: Text(
                    note,
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.bodyLarge!
                        .copyWith(color: Colors.white),
                  ),
                ),
              ),
            ),
        ],
      );
    },
  );
}
