import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:school_core/school_core.dart';

import '../clay/clay_button.dart';
import '../clay/clay_container.dart';
import '../clay/clay_icons.dart';
import '../clay/clay_navigation.dart';
import '../clay/clay_overlays.dart';
import '../shell/providers.dart';
import '../theme/clay_theme.dart';
import '../theme/clay_tokens.dart';
import 'help_surface.dart';
import 'help_video.dart';
import 'help_zones.dart';

/// دليل المدارس للمساعدة من بعيد، أو `null` في بناء بلا دليل.
final Provider<HelpDirectory?> helpDirectoryProvider = Provider((ref) {
  final config = DirectoryConfig.fromEnvironment();
  if (!config.isConfigured) return null;
  final directory = HelpDirectory(config);
  ref.onDispose(directory.close);
  return directory;
});

/// يفتح قناة الجلسة باسمها.
final Provider<HelpLink Function(String topic)> helpLinkProvider = Provider(
  (_) =>
      (topic) => RealtimeHelpLink(DirectoryConfig.fromEnvironment(), topic),
);

/// من يطلب المساعدة: رابط مدرسته، أو بصمة جهاز التجربة. يضبطه الإقلاع في تطبيق الإدارة.
typedef HelpOwner = ({String? schoolUrl, String? trialDevice});

final Provider<Future<HelpOwner> Function()?> helpOwnerProvider = Provider(
  (_) => null,
);

final Provider<RemoteHelpController?> remoteHelpProvider = Provider((ref) {
  final directory = ref.watch(helpDirectoryProvider);
  final owner = ref.watch(helpOwnerProvider);
  if (kIsWeb || directory == null || owner == null) return null;
  final controller = RemoteHelpController(
    directory: directory,
    openLink: ref.watch(helpLinkProvider),
    owner: owner,
    writer: ref.watch(runtimeProvider).writer,
  );
  ref
    ..onDispose(controller.dispose)
    // من خرج من حسابه لا يبقى المطوّر في تطبيقه.
    ..listen(sessionProvider, (_, session) {
      if (session.hasValue && session.value == null) {
        unawaited(controller.stop());
      }
    });
  return controller;
});

/// هل تظهر «مساعدة من المطوّر»؟ لمدرسة شغّلها لها المطوّر، أو لتجربة (والدليل يجيب آخراً).
final Provider<bool> helpAvailableProvider = Provider(
  (ref) =>
      ref.watch(remoteHelpProvider) != null &&
      (ref.watch(runtimeProvider).isLocalMode ||
          ref
              .watch(schoolFeatureSwitchesProvider)
              .isOn(SchoolFeatureKeys.remoteHelp)),
);

enum HelpPhase { idle, waiting, asked, live }

/// طرف صاحب المدرسة: ينتظر المطوّر، ويقبل أو يرفض، ويوقف متى شاء.
class RemoteHelpController extends ChangeNotifier {
  RemoteHelpController({
    required this.directory,
    required this.openLink,
    required this.owner,
    required this.writer,
    this.openEncoder = openHelpEncoder,
  });

  final HelpDirectory directory;
  final HelpLink Function(String topic) openLink;
  final Future<HelpOwner> Function() owner;
  final SyncWriter writer;
  final Future<HelpEncoder> Function(Set<HelpCodec> codecs) openEncoder;

  /// مساحة التطبيق المصوَّرة، وزر الرجوع فيها. يضبطهما [RemoteHelpFrame].
  final GlobalKey boundary = GlobalKey();
  Future<void> Function() onBack = () async {};

  HelpPhase get phase => _phase;
  HelpPhase _phase = HelpPhase.idle;

  /// الرقم الذي يتأكد به الطرفان.
  String? get number => _number;
  String? _number;

  /// آخر ما يقال لصاحب المدرسة: سبب النهاية أو الفشل.
  String? get message => _message;
  String? _message;

  bool get busy => _busy;
  bool _busy = false;

  int get minutesLeft =>
      ((_until?.difference(DateTime.now()).inSeconds ?? 0) / 60).ceil();

  HelpTicket? _ticket;
  HelpHost? _host;
  HelpSurface? _surface;
  DateTime? _until;
  DateTime? _startedAt;
  Actor? _who;
  Timer? _timer;
  bool _polling = false;
  bool _disposed = false;

  void _tell() {
    if (!_disposed) notifyListeners();
  }

  /// يفتح الانتظار: المطوّر يرى المدرسة في قائمته.
  Future<void> start() async {
    if (_phase != HelpPhase.idle || _busy) return;
    _busy = true;
    _message = null;
    _tell();
    try {
      final who = await owner();
      _ticket = await directory.open(
        schoolUrl: who.schoolUrl,
        trialDevice: who.trialDevice,
        label: switch (defaultTargetPlatform) {
          TargetPlatform.android || TargetPlatform.iOS => 'هاتف',
          _ => 'حاسوب',
        },
      );
      if (_disposed) return;
      _phase = HelpPhase.waiting;
      _every(const Duration(seconds: 3));
    } on HelpException catch (e) {
      _message = e.failure.message;
    } finally {
      _busy = false;
      _tell();
    }
  }

  void _every(Duration time) {
    _timer?.cancel();
    _timer = Timer.periodic(time, (_) => unawaited(_sync()));
  }

  Future<void> accept() => _sync(action: 'accept');

  Future<void> refuse() => _sync(action: 'refuse');

  /// ربع ساعة أخرى.
  Future<void> extend() => _sync(action: 'extend');

  /// يوقف حالاً على هذا الجهاز، ثم يخبر الدليل.
  Future<void> stop() async {
    final ticket = _ticket;
    if (ticket == null) return;
    final (bytes, messages) = (_host?.bytes ?? 0, _host?.messages ?? 0);
    _finish('customer');
    try {
      await directory.sync(
        ticket,
        action: 'end',
        bytes: bytes,
        messages: messages,
      );
    } on HelpException {
      // الدليل ينهيها وحده بعد دقيقة ونصف من الصمت.
    }
  }

  Future<void> _sync({String? action}) async {
    final ticket = _ticket;
    if (ticket == null || (_polling && action == null)) return;
    final until = _until;
    if (until != null && DateTime.now().isAfter(until)) {
      _finish('time');
      return;
    }
    _polling = true;
    if (action != null) {
      _busy = true;
      _tell();
    }
    try {
      final status = await directory.sync(
        ticket,
        action: action,
        bytes: _host?.bytes ?? 0,
        messages: _host?.messages ?? 0,
      );
      if (_disposed || ticket != _ticket) return;
      _apply(status);
    } on HelpException catch (e) {
      // السؤال الدوري يعاد وحده؛ والضغطة يُقال لصاحبها إنها لم تصل.
      if (action != null) _message = e.failure.message;
    } finally {
      _polling = false;
      _busy = false;
      _tell();
    }
  }

  void _apply(HelpStatus status) {
    _number = status.number;
    switch (status.stage) {
      case HelpStage.waiting:
        _phase = HelpPhase.waiting;
      case HelpStage.asked:
        _phase = HelpPhase.asked;
      case HelpStage.live:
        _until = DateTime.now().add(Duration(seconds: status.secondsLeft ?? 0));
        if (_host == null && status.topic != null) _begin(status.topic!);
      case HelpStage.ended:
        _finish(status.reason ?? 'lost');
    }
  }

  void _begin(String topic) {
    _phase = HelpPhase.live;
    _startedAt = DateTime.now();
    _who = writer.actor();
    final surface = _surface = HelpSurface(
      boundary: boundary,
      onBack: () => onBack(),
    );
    final host = _host = HelpHost(
      link: openLink(topic),
      screen: surface,
      openEncoder: openEncoder,
      onEnd: (reason) => _finish(reason),
      secondsLeft: () => _until?.difference(DateTime.now()).inSeconds,
    );
    writer.guard = (table) {
      if (!HelpSurface.lastInputRemote ||
          !HelpSurface.ownerTables.contains(table)) {
        return null;
      }
      host.refuse(HelpRefusal.ownerOnly);
      return tr('عمليات المال يضغطها صاحب الجهاز وحده أثناء المساعدة');
    };
    _every(const Duration(seconds: 15));
    unawaited(helpKeepAwake(on: true));
    unawaited(_log('remote_help_start'));
  }

  Future<void> _log(String action, [Map<String, Object?>? details]) async {
    try {
      await writer.logEvent(
        action,
        'remote_help',
        _ticket?.id ?? '',
        who: _who!,
        details: details,
      );
    } on Object catch (e) {
      debugPrint('help-log: ${withoutPrivateData(e)}');
    }
  }

  void _finish(String reason) {
    final host = _host;
    if (host != null) {
      writer.guard = null;
      unawaited(host.close());
      _surface?.dispose();
      unawaited(helpKeepAwake(on: false));
      unawaited(
        _log('remote_help_end', {
          'minutes': DateTime.now().difference(_startedAt!).inMinutes,
          'reason': reason,
        }),
      );
    }
    _timer?.cancel();
    _host = null;
    _surface = null;
    _ticket = null;
    _until = null;
    _number = null;
    _phase = HelpPhase.idle;
    _message = switch (reason) {
      'refused' => null,
      'customer' when host == null => null,
      'customer' || 'developer' => tr('انتهت المساعدة من المطوّر.'),
      'time' => tr('انتهى وقت المساعدة. اطلبها من جديد إذا احتجتها.'),
      _ => tr('انقطع الاتصال فتوقفت المساعدة.'),
    };
    _tell();
  }

  @override
  void dispose() {
    if (_ticket != null) unawaited(stop());
    _disposed = true;
    _timer?.cancel();
    super.dispose();
  }
}

/// حول التطبيق كله في تطبيق الإدارة: بطاقة القبول، وشريط الجلسة فوق التطبيق لا داخله، فلا يبلغهما المطوّر.
///
/// الشجرة نفسها قبل الجلسة وأثناءها، فلا تُبنى الصفحات من جديد.
class RemoteHelpFrame extends StatelessWidget {
  const RemoteHelpFrame({
    required this.controller,
    required this.onBack,
    required this.child,
    super.key,
  });

  final RemoteHelpController controller;
  final Future<void> Function() onBack;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    controller.onBack = onBack;
    return ListenableBuilder(
      listenable: controller,
      builder: (context, app) {
        final live = controller.phase == HelpPhase.live;
        return Stack(
          fit: StackFit.expand,
          children: [
            Column(
              children: [
                if (live)
                  _LiveBar(controller)
                else
                  const SizedBox(width: double.infinity),
                Expanded(
                  child: MediaQuery.removePadding(
                    context: context,
                    removeTop: live,
                    child: app!,
                  ),
                ),
              ],
            ),
            if (controller._surface case final surface? when live)
              _TouchMark(surface.mark),
            if (controller.phase == HelpPhase.asked) _AskCard(controller),
          ],
        );
      },
      child: HelpBoundary(key: controller.boundary, child: child),
    );
  }
}

/// دائرة حيث يلمس المطوّر، ليرى صاحب الجهاز ما يفعله. خارج ما يُصوَّر.
class _TouchMark extends StatelessWidget {
  const _TouchMark(this.at);

  static const double _size = 36;

  final ValueListenable<Offset?> at;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: ExcludeSemantics(
      child: ValueListenableBuilder(
        valueListenable: at,
        builder: (context, value, _) {
          if (value == null) return const SizedBox.shrink();
          final color = context.palette.status.danger;
          return CustomSingleChildLayout(
            delegate: _Around(value),
            child: DecoratedBox(
              key: const Key('help-touch'),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: color.withValues(alpha: 0.25),
                border: Border.all(color: color, width: 2),
              ),
              child: const SizedBox.square(dimension: _size),
            ),
          );
        },
      ),
    ),
  );
}

class _Around extends SingleChildLayoutDelegate {
  const _Around(this.at);

  final Offset at;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      constraints.loosen();

  @override
  Offset getPositionForChild(Size size, Size childSize) =>
      at - childSize.center(Offset.zero);

  @override
  bool shouldRelayout(_Around oldDelegate) => oldDelegate.at != at;
}

class _LiveBar extends StatelessWidget {
  const _LiveBar(this.controller);

  final RemoteHelpController controller;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final text = Theme.of(context).textTheme;
    final minutes = controller.minutesLeft;
    return Material(
      color: p.status.danger,
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: ClaySpacing.md,
            vertical: ClaySpacing.xs,
          ),
          child: Row(
            children: [
              ClayIcon(Icons.screen_share_outlined, color: p.onAccent),
              const SizedBox(width: ClaySpacing.sm),
              Expanded(
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    tr('المطوّر يرى تطبيقك ويتحكم فيه (باقي {0} د)', [minutes]),
                    style: text.labelLarge!.copyWith(color: p.onAccent),
                  ),
                ),
              ),
              if (minutes <= 5)
                TextButton(
                  onPressed: controller.busy ? null : controller.extend,
                  style: TextButton.styleFrom(foregroundColor: p.onAccent),
                  child: Text(tr('زد الوقت')),
                ),
              const SizedBox(width: ClaySpacing.sm),
              ClayButton(
                key: const Key('help-stop'),
                label: tr('أوقف'),
                kind: ClayButtonKind.secondary,
                onPressed: controller.stop,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AskCard extends StatelessWidget {
  const _AskCard(this.controller);

  final RemoteHelpController controller;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Material(
      color: Colors.black54,
      child: SafeArea(
        child: Center(
          child: ClayDialog(
            title: tr('المطوّر يطلب الدخول إلى تطبيقك'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  tr(
                    'إذا قبلت، يرى شاشة ديكو سكول وحدها ويضغط فيها ليساعدك. لا يرى كلمات السر ولا المحادثات ولا بقية هاتفك، ولا يحذف ولا يسجّل مالاً. وتوقفه متى شئت.',
                  ),
                  style: text.bodyMedium,
                ),
                const SizedBox(height: ClaySpacing.lg),
                Text(
                  tr('تأكد أن المطوّر يرى الرقم نفسه:'),
                  textAlign: TextAlign.center,
                  style: text.bodySmall,
                ),
                Text(
                  controller.number ?? '',
                  textAlign: TextAlign.center,
                  textDirection: TextDirection.ltr,
                  style: text.displaySmall,
                ),
                if (controller.message case final message?)
                  Text(
                    message,
                    textAlign: TextAlign.center,
                    style: text.bodySmall!.copyWith(
                      color: context.palette.status.danger,
                    ),
                  ),
              ],
            ),
            actions: [
              ClayButton(
                key: const Key('help-accept'),
                label: tr('أقبل'),
                loading: controller.busy,
                onPressed: controller.accept,
              ),
              ClayButton(
                label: tr('لا'),
                kind: ClayButtonKind.secondary,
                onPressed: controller.busy ? null : controller.refuse,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// «المزيد» ← «مساعدة من المطوّر».
class RemoteHelpPage extends ConsumerWidget {
  const RemoteHelpPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.watch(remoteHelpProvider);
    final text = Theme.of(context).textTheme;
    return Scaffold(
      appBar: ClayAppBar(title: tr('مساعدة من المطوّر'), showBack: true),
      body: controller == null
          ? const SizedBox.shrink()
          : ListenableBuilder(
              listenable: controller,
              builder: (context, _) {
                final waiting =
                    controller.phase == HelpPhase.waiting ||
                    controller.phase == HelpPhase.asked;
                return ListView(
                  padding: const EdgeInsets.all(ClaySpacing.screenPadding),
                  children: [
                    ClayCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            tr(
                              'المطوّر يرى شاشة ديكو سكول عندك ويضغط فيها من هاتفه، بعد أن تقبل. لا يرى إلا هذا التطبيق، ولا يُسجَّل شيء.',
                            ),
                            style: text.bodyMedium,
                          ),
                          const SizedBox(height: ClaySpacing.md),
                          for (final line in [
                            tr(
                              'لا يرى كلمات السر ولا المحادثات ولا دليل الهواتف.',
                            ),
                            tr(
                              'الحذف والمال والرسائل والحسابات لا يضغطها إلا أنت.',
                            ),
                            tr('شريط أحمر يبقى فوق ما دام معك، وفيه «أوقف».'),
                          ])
                            Padding(
                              padding: const EdgeInsets.only(
                                bottom: ClaySpacing.sm,
                              ),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  ClayIcon(
                                    Icons.verified_user_outlined,
                                    size: 20,
                                    color: context.palette.status.success,
                                  ),
                                  const SizedBox(width: ClaySpacing.sm),
                                  Expanded(
                                    child: Text(line, style: text.bodyMedium),
                                  ),
                                ],
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: ClaySpacing.lg),
                    if (controller.message case final message?) ...[
                      Text(
                        message,
                        textAlign: TextAlign.center,
                        style: text.bodyMedium,
                      ),
                      const SizedBox(height: ClaySpacing.lg),
                    ],
                    if (waiting) ...[
                      const Center(child: CircularProgressIndicator()),
                      const SizedBox(height: ClaySpacing.md),
                      Text(
                        tr('ننتظر المطوّر. اترك التطبيق مفتوحاً واتصل به.'),
                        textAlign: TextAlign.center,
                        style: text.bodyMedium,
                      ),
                      const SizedBox(height: ClaySpacing.lg),
                      ClayButton(
                        label: tr('إلغاء'),
                        kind: ClayButtonKind.secondary,
                        expand: true,
                        onPressed: controller.stop,
                      ),
                    ] else if (controller.phase == HelpPhase.idle)
                      HelpOwnerOnly(
                        child: ClayButton(
                          key: const Key('help-start'),
                          label: tr('اطلب المساعدة'),
                          expand: true,
                          loading: controller.busy,
                          onPressed: controller.start,
                        ),
                      ),
                  ],
                );
              },
            ),
    );
  }
}
