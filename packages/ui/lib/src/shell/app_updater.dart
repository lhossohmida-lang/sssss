import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:open_filex/open_filex.dart';
import 'package:school_core/school_core.dart';
import 'package:url_launcher/url_launcher.dart';

import '../clay/clay_button.dart';
import '../clay/clay_container.dart';
import '../clay/clay_icons.dart';
import '../theme/clay_theme.dart';
import '../theme/clay_tokens.dart';
import 'providers.dart';

/// إعداد التحديث التلقائي من وقت البناء. يمرّره مسار الإصدار للبناء العام وحده؛ وغيابه (التطوير وبناء مدرسة
/// خاص) يعطّل التحديث التلقائي فلا يستبدل جهازٌ بناءَه الخاص بنسخة عامة.
abstract final class UpdateBuildConfig {
  /// وسم الإصدار المثبَّت، مثل `preview-7`.
  static const String release = String.fromEnvironment('APP_RELEASE');

  /// مستودع الإصدارات `المالك/المستودع`.
  static const String repo = String.fromEnvironment('UPDATE_REPO');
}

/// اسم ملف هذا التطبيق في الإصدار على النظام الحالي، أو `null` حيث لا تحديث تلقائي.
String? updateAssetName(AppIdentity app, {TargetPlatform? platform}) {
  final target = platform ?? defaultTargetPlatform;
  if (target == TargetPlatform.android) return 'school-${app.name}.apk';
  // iPhone: يُعلَن الإصدار الجديد فقط، ويُثبَّت ملفه من حاسوب (Sideloadly).
  if (target == TargetPlatform.iOS) return 'school-${app.name}.ipa';
  if (target == TargetPlatform.windows && app == AppIdentity.admin) {
    return 'school-admin-setup.exe';
  }
  return null;
}

/// Android: يفتح نافذة تثبيت النظام للملف المنزَّل (لا تثبيت صامتاً خارج المتجر؛ يوافق المستخدم).
class AndroidApkInstaller implements UpdateInstaller {
  const AndroidApkInstaller();

  @override
  File? logFor(UpdateRelease release) => null;

  @override
  Future<void> install(
    File file,
    UpdateRelease release, {
    bool visible = false,
  }) async {
    final result = await OpenFilex.open(
      file.path,
      type: 'application/vnd.android.package-archive',
    );
    switch (result.type) {
      case ResultType.done:
        return;
      case ResultType.permissionDenied:
        throw const UpdateException(
          'اسمح لهذا التطبيق بتثبيت التطبيقات من إعدادات الهاتف ثم اضغط «تثبيت» من جديد',
        );
      case ResultType.fileNotFound:
        throw const UpdateException('ملف التحديث لم يعد موجوداً');
      case ResultType.noAppToOpen:
      case ResultType.error:
        throw const UpdateException('تعذّر فتح مثبّت النظام');
    }
  }
}

/// وسائط مثبّت Inno Setup للتحديث من داخل التطبيق.
///
/// المثبّت يكتب فوق **مجلد النسخة التي تعمل الآن** ([installDir]) لا فوق المجلد الافتراضي: كانت النسخة الجديدة
/// تُثبَّت أحياناً في مجلد آخر (نسخة محمولة من الملف المضغوط، أو تثبيت «لكل المستخدمين» في Program Files ثم تحديث
/// صامت بنمط المستخدم الواحد) فيبقى المستخدم يفتح النسخة القديمة ولا يرى فرقاً. [allUsers] يطابق نمط ذلك المجلد
/// (لا يُكتب فيه دون صلاحيات مدير ⇐ تثبيت لكل المستخدمين). [log] سجلّ المثبّت لتشخيص تحديث لم يُطبَّق.
/// [visible]: بعد محاولة لم تُطبَّق يظهر المثبّت ورسائل أخطائه بدل الصمت التام.
@visibleForTesting
List<String> windowsSetupArguments({
  required String installDir,
  required bool allUsers,
  String? log,
  bool visible = false,
}) => [
  if (visible) '/SILENT' else '/VERYSILENT',
  if (!visible) '/SUPPRESSMSGBOXES',
  '/NORESTART',
  '/CLOSEAPPLICATIONS',
  '/SP-',
  if (allUsers) '/ALLUSERS' else '/CURRENTUSER',
  '/DIR=$installDir',
  '/relaunch=1',
  if (log != null) '/LOG=$log',
];

/// Windows: يشغّل مثبّت النسخة الجديدة فوق مجلد النسخة التي تعمل ثم يغلق التطبيق ليحلّ محلّه ويُعاد تشغيله
/// (`/relaunch=1`). المثبّت يحذف ملفات البرنامج القديمة قبل نسخ الجديدة (`[InstallDelete]` في admin.iss).
class WindowsSetupInstaller implements UpdateInstaller {
  const WindowsSetupInstaller({required this.logDirectory, this.executable});

  /// مجلد سجلّات المثبّت (مجلد التحديثات).
  final Directory logDirectory;

  /// مسار admin.exe الذي يعمل؛ الافتراضي [Platform.resolvedExecutable].
  final String? executable;

  @override
  File? logFor(UpdateRelease release) => File(
    '${logDirectory.path}${platformPathSeparator}install-${release.tag}.log',
  );

  @override
  Future<void> install(
    File file,
    UpdateRelease release, {
    bool visible = false,
  }) async {
    final installDir = File(executable ?? Platform.resolvedExecutable).parent;
    final log = logFor(release)!;
    try {
      if (await log.exists()) await log.delete();
    } on FileSystemException {
      // سجلّ قديم مقفل: يكتب المثبّت فوقه.
    }
    await Process.start(
      file.path,
      windowsSetupArguments(
        installDir: installDir.path,
        allUsers: !_canWrite(installDir),
        log: log.path,
        visible: visible,
      ),
      mode: ProcessStartMode.detached,
    );
    // يُمهَل المثبّت لحظة ليبدأ قبل أن يغلق التطبيق نفسه.
    await Future<void>.delayed(const Duration(milliseconds: 800));
    exit(0);
  }

  /// هل يكتب هذا المستخدم في المجلد دون صلاحيات مدير؟ (Program Files لا، ومجلد المستخدم نعم.)
  static bool _canWrite(Directory directory) {
    final probe = File(
      '${directory.path}$platformPathSeparator.update-write-test-$pid',
    );
    try {
      probe.writeAsStringSync('');
      probe.deleteSync();
      return true;
    } on FileSystemException {
      return false;
    }
  }
}

/// iPhone: لا تثبيت من التطبيق (Apple تمنعه خارج المتجر)؛ يُعرض الإصدار الجديد مع خطوات Sideloadly.
class ManualIosInstaller implements UpdateInstaller {
  const ManualIosInstaller();

  @override
  File? logFor(UpdateRelease release) => null;

  @override
  Future<void> install(
    File file,
    UpdateRelease release, {
    bool visible = false,
  }) async => throw UpdateException(
    tr('ثبّت النسخة الجديدة من الحاسوب ببرنامج Sideloadly'),
  );
}

/// صفحة خطوات تثبيت نسخة iPhone (وتحديثها) في المستودع.
Uri iosInstallGuide(String repo) =>
    Uri.parse('https://github.com/$repo/blob/main/IOS.md');

/// متحكم التحديث التلقائي لهذا التطبيق، أو `null` إن كان معطّلاً (بناء تطوير/خاص أو نظام بلا تحديث).
final Provider<UpdateController?>
updateControllerProvider = Provider<UpdateController?>((ref) {
  // نسخة الويب يحدّثها عامل الخدمة عند الفتح (ملفات الموقع الجديدة)، لا ملف تثبيت.
  if (kIsWeb) return null;
  final runtime = ref.watch(runtimeProvider);
  final asset = updateAssetName(runtime.app);
  if (asset == null ||
      UpdateBuildConfig.repo.isEmpty ||
      ReleaseVersion.tryParse(UpdateBuildConfig.release) == null) {
    return null;
  }
  final support = runtime.photosDirectory.parent.path;
  final updates = Directory('$support${platformPathSeparator}updates');
  final controller = UpdateController(
    currentTag: UpdateBuildConfig.release,
    source: GitHubUpdateSource(repo: UpdateBuildConfig.repo, assetName: asset),
    downloader: UpdateDownloader(directory: updates),
    // أول فتح بعد التحديث: يُمسح ما نُزِّل للنسخة السابقة، ويُكشف تحديث لم يُطبَّق (ما زالت النسخة القديمة تعمل).
    housekeeping: ReleaseHousekeeping(
      ledger: File(
        '$support${platformPathSeparator}release_state_${runtime.app.name}.json',
      ),
      versionBound: [updates],
    ),
    installer: switch (defaultTargetPlatform) {
      TargetPlatform.windows => WindowsSetupInstaller(logDirectory: updates),
      TargetPlatform.iOS => const ManualIosInstaller(),
      _ => const AndroidApkInstaller(),
    },
    // التحديث يُنزَّل وحده متى وُجد (على أي شبكة)، والتثبيت بقرار المستخدم من البطاقة.
    canDownload: defaultTargetPlatform != TargetPlatform.iOS,
  )..start();
  ref.onDispose(controller.dispose);
  return controller;
});

String _megabytes(int bytes) =>
    tr('{0} ميغابايت', [(bytes / (1024 * 1024)).toStringAsFixed(0)]);

/// بطاقة التحديث: تنزيل جارٍ، أو نسخة جاهزة للتثبيت، أو نسخة متاحة (على iPhone تُثبَّت من الحاسوب).
class UpdateBanner extends ConsumerWidget {
  const UpdateBanner({
    this.controller,
    this.onHide,
    this.floating = false,
    this.platform,
    super.key,
  });

  /// للاختبار؛ الافتراضي متحكم [updateControllerProvider].
  final UpdateController? controller;

  /// «لاحقاً»: يخفي البطاقة حتى الفتح التالي للتطبيق (يمرّره [UpdateOverlay]).
  final VoidCallback? onHide;

  /// بطاقة بارزة بظل فوق كل الشاشات.
  final bool floating;

  /// للاختبار؛ الافتراضي النظام الحالي.
  final TargetPlatform? platform;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final update = controller ?? ref.watch(updateControllerProvider);
    if (update == null) return const SizedBox.shrink();
    final target = platform ?? defaultTargetPlatform;
    final hideLabel = onHide == null ? null : tr('لاحقاً');
    return ValueListenableBuilder<UpdateState>(
      valueListenable: update.state,
      builder: (context, state, _) => switch (state) {
        UpdateDownloading(:final release, :final fraction) => _Card(
          floating: floating,
          icon: Icons.downloading_outlined,
          title: tr('جارٍ تنزيل النسخة الجديدة {0}', [release.tag]),
          progress: fraction,
          detail: tr('{0}٪ · ستُعرض عليك للتثبيت عند اكتمالها', [
            (fraction * 100).round(),
          ]),
          dismissLabel: hideLabel,
          onDismiss: onHide,
        ),
        UpdateReady(:final release) => _Card(
          floating: floating,
          icon: Icons.system_update_outlined,
          title: tr('نسخة جديدة ({0}) جاهزة للتثبيت', [release.tag]),
          detail: target == TargetPlatform.windows
              ? tr('نُزِّلت. سيُغلق التطبيق ثم يُفتح من جديد بعد التثبيت')
              : tr('نُزِّلت. ستظهر نافذة تثبيت النظام للموافقة'),
          actionLabel: tr('تثبيت الآن'),
          onAction: () => unawaited(update.install()),
          dismissLabel: hideLabel,
          onDismiss: onHide,
        ),
        UpdateAvailable(:final release) when target == TargetPlatform.iOS =>
          _Card(
            floating: floating,
            icon: Icons.system_update_outlined,
            title: tr('نسخة جديدة ({0}) متاحة', [release.tag]),
            detail: tr(
              'على iPhone تُثبَّت من الحاسوب ببرنامج Sideloadly فوق النسخة الحالية (تبقى بياناتك): نزّل ملف {0} من صفحة الإصدار',
              [release.assetName],
            ),
            actionLabel: tr('خطوات التحديث'),
            onAction: () => unawaited(
              launchUrl(
                iosInstallGuide(UpdateBuildConfig.repo),
                mode: LaunchMode.externalApplication,
              ),
            ),
            dismissLabel: hideLabel,
            onDismiss: onHide,
          ),
        UpdateAvailable(:final release) => _Card(
          floating: floating,
          icon: Icons.cloud_download_outlined,
          title: tr('نسخة جديدة ({0}) متاحة', [release.tag]),
          detail: tr('حجمها {0}؛ اضغط «تنزيل» لتنزيلها', [
            _megabytes(release.size),
          ]),
          actionLabel: tr('تنزيل'),
          onAction: () => unawaited(update.downloadNow()),
          dismissLabel: tr('لاحقاً'),
          onDismiss: update.dismiss,
        ),
        UpdateInstalling() => _Card(
          floating: floating,
          icon: Icons.install_mobile_outlined,
          title: tr('جارٍ بدء التثبيت…'),
          progress: null,
          busy: true,
        ),
        UpdateNotApplied(:final tag, :final log) => _Card(
          floating: floating,
          icon: Icons.error_outline_outlined,
          title: tr('لم تُثبَّت النسخة {0}', [tag]),
          detail: tr(
            'ما زالت النسخة {0} تعمل بعد التثبيت. اضغط «تثبيت من جديد»: سيظهر المثبّت هذه المرة لترى أي رسالة منه{1}',
            [
              update.currentTag,
              log == null ? '' : '. سجلّ المثبّت: ${log.path}',
            ],
          ),
          error: true,
          actionLabel: tr('تثبيت من جديد'),
          onAction: () => unawaited(update.retryInstall()),
          dismissLabel: tr('إخفاء'),
          onDismiss: update.dismiss,
        ),
        UpdateFailed(:final message, release: != null) => _Card(
          floating: floating,
          icon: Icons.error_outline_outlined,
          title: message,
          error: true,
          actionLabel: tr('إعادة المحاولة'),
          // الملف المنزَّل سابقاً يُعاد استعماله فوراً، فالمحاولة الثانية تعيد «تثبيت الآن» عادةً.
          onAction: () => unawaited(update.downloadNow()),
          dismissLabel: tr('إخفاء'),
          onDismiss: update.dismiss,
        ),
        _ => const SizedBox.shrink(),
      },
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({
    required this.floating,
    required this.icon,
    required this.title,
    this.detail,
    this.progress = -1,
    this.busy = false,
    this.error = false,
    this.actionLabel,
    this.onAction,
    this.dismissLabel,
    this.onDismiss,
  });

  final bool floating;
  final IconData icon;
  final String title;
  final String? detail;

  /// `-1` بلا شريط، `null` شريط غير محدد، وإلا نسبة من 0 إلى 1.
  final double? progress;
  final bool busy;
  final bool error;
  final String? actionLabel;
  final VoidCallback? onAction;
  final String? dismissLabel;
  final VoidCallback? onDismiss;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        ClaySpacing.screenPadding,
        ClaySpacing.sm,
        ClaySpacing.screenPadding,
        0,
      ),
      child: ClayCard(
        flat: !floating,
        padding: const EdgeInsets.all(ClaySpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                if (busy)
                  const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                else
                  ClayIcon(icon, color: error ? p.status.danger : p.accent),
                const SizedBox(width: ClaySpacing.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: text.titleSmall),
                      if (detail != null) Text(detail!, style: text.bodySmall),
                    ],
                  ),
                ),
              ],
            ),
            if (progress != -1 && !busy) ...[
              const SizedBox(height: ClaySpacing.sm),
              LinearProgressIndicator(value: progress),
            ],
            if (actionLabel != null || dismissLabel != null) ...[
              const SizedBox(height: ClaySpacing.sm),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  if (dismissLabel != null)
                    Padding(
                      padding: const EdgeInsetsDirectional.only(
                        end: ClaySpacing.sm,
                      ),
                      child: ClayButton(
                        label: dismissLabel!,
                        kind: ClayButtonKind.secondary,
                        onPressed: onDismiss,
                      ),
                    ),
                  if (actionLabel != null)
                    ClayButton(label: actionLabel!, onPressed: onAction),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// بطاقة التحديث فوق كل الشاشات (تسجيل الدخول والصفحات المفتوحة والنوافذ). تظهر عند كل فتح للتطبيق ما دامت
/// نسخة جديدة تُنزَّل أو جاهزة أو متاحة؛ «لاحقاً» يخفيها حتى العودة إلى التطبيق، فيُفحص من جديد وتعود.
class UpdateOverlay extends ConsumerStatefulWidget {
  const UpdateOverlay({this.controller, super.key});

  /// للاختبار؛ الافتراضي متحكم [updateControllerProvider].
  final UpdateController? controller;

  @override
  ConsumerState<UpdateOverlay> createState() => _UpdateOverlayState();
}

class _UpdateOverlayState extends ConsumerState<UpdateOverlay>
    with WidgetsBindingObserver {
  bool _hidden = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    if (_hidden) setState(() => _hidden = false);
    final update = widget.controller ?? ref.read(updateControllerProvider);
    if (update != null) unawaited(update.checkNow());
  }

  @override
  Widget build(BuildContext context) {
    if (_hidden) return const SizedBox.shrink();
    final update = widget.controller ?? ref.watch(updateControllerProvider);
    if (update == null) return const SizedBox.shrink();
    return Align(
      alignment: Alignment.topCenter,
      child: SafeArea(
        bottom: false,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: Material(
            type: MaterialType.transparency,
            child: UpdateBanner(
              controller: update,
              floating: true,
              onHide: () => setState(() => _hidden = true),
            ),
          ),
        ),
      ),
    );
  }
}

/// قسم «التحديث» في شاشة الحساب: النسخة الحالية وفحص يدوي.
class UpdateSection extends ConsumerWidget {
  const UpdateSection({this.controller, super.key});

  final UpdateController? controller;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final update = controller ?? ref.watch(updateControllerProvider);
    final text = Theme.of(context).textTheme;
    const tag = UpdateBuildConfig.release;
    if (update == null) {
      return Text(
        tag.isEmpty
            ? tr('التحديث التلقائي غير مفعّل في هذا البناء')
            : tr('الإصدار الحالي: {0}', [tag]),
        style: text.bodySmall,
      );
    }
    return ValueListenableBuilder<UpdateState>(
      valueListenable: update.state,
      builder: (context, state, _) {
        final busy = state is UpdateChecking || state is UpdateDownloading;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              tr('الإصدار الحالي: {0}', [update.currentTag]),
              style: text.bodyMedium,
            ),
            const SizedBox(height: ClaySpacing.xs),
            Text(_status(state), style: text.bodySmall),
            const SizedBox(height: ClaySpacing.sm),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: ClayButton(
                label: tr('التحقق من وجود تحديث'),
                icon: Icons.refresh_outlined,
                kind: ClayButtonKind.secondary,
                loading: busy,
                onPressed: () => unawaited(update.checkNow(manual: true)),
              ),
            ),
          ],
        );
      },
    );
  }

  static String _status(UpdateState state) => switch (state) {
    UpdateChecking() => tr('جارٍ البحث عن تحديث…'),
    UpdateUpToDate() => tr('أنت على أحدث نسخة'),
    UpdateAvailable(:final release) => tr('نسخة جديدة متاحة: {0}', [
      release.tag,
    ]),
    UpdateDownloading(:final release) => tr('جارٍ تنزيل {0}…', [release.tag]),
    UpdateReady(:final release) => tr('نسخة جديدة جاهزة للتثبيت: {0}', [
      release.tag,
    ]),
    UpdateInstalling() => tr('جارٍ بدء التثبيت…'),
    UpdateNotApplied(:final tag) => tr(
      'لم تُثبَّت النسخة {0} في المحاولة السابقة',
      [tag],
    ),
    UpdateFailed(:final message) => message,
    UpdateIdle() => tr('تُفحص النسخ الجديدة تلقائياً وتُنزَّل في الخلفية'),
  };
}
