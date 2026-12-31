import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:school_core/school_core.dart';
import 'package:school_sms/school_sms.dart';
import 'package:school_ui/school_ui.dart';

/// ساعة الرسائل: الوقت الذي تُحسب به ساعات الهدوء (21:00–07:00) وموعد المؤجَّل. الوقت الحقيقي
/// دائماً في التطبيق، وتثبّتها الاختبارات حتى لا تتأثر بوقت تشغيلها من اليوم.
final Provider<DateTime Function()> smsClockProvider =
    Provider<DateTime Function()>((ref) => DateTime.now);

/// طابور الرسائل لهذه المدرسة: نسخة واحدة يتقاسمها الإرسال التلقائي وشاشة الرسائل.
final Provider<SmsQueueService> smsQueueServiceProvider =
    Provider<SmsQueueService>((ref) {
      final runtime = ref.watch(runtimeProvider);
      final read = runtime.loginSmsText;
      return SmsQueueService(
        runtime.db,
        runtime.writer,
        loginText: read == null
            ? null
            : (id) => _readLoginText(ref, runtime, read, id),
        now: ref.watch(smsClockProvider),
      );
    });

/// نص رسالة بيانات الدخول. هاتف الإرسال نفسه قد يتبدّل عليه الحساب ولا يعرف الخادم إلا من عيّنه: من له
/// الإعدادات يعيد تعيينه مرة ثم يُعاد الطلب.
Future<LoginSmsText> _readLoginText(
  Ref ref,
  AppRuntime runtime,
  LoginTextReader read,
  String smsId,
) async {
  final answer = await read(smsId);
  if (answer.status != LoginSmsTextStatus.denied) return answer;
  final canClaim =
      runtime.auth.current?.can(
        PermissionModule.settings,
        PermissionAction.edit,
      ) ??
      false;
  final sender = ref.read(smsSenderDeviceProvider);
  if (!canClaim || !await sender.isThisDevice()) return answer;
  await sender.claim();
  await runtime.sync?.syncNow();
  return read(smsId);
}

/// منصة الإرسال على هذا الجهاز: Android فقط (فيه الشريحة)، وغيره `null`.
/// تستبدلها الاختبارات بمنصة وهمية.
final Provider<SmsDispatchPlatform?> smsPlatformProvider =
    Provider<SmsDispatchPlatform?>(
      (ref) => !kIsWeb && Platform.isAndroid ? AndroidSmsPlatform() : null,
    );

final Provider<SmsSenderDevice> smsSenderDeviceProvider =
    Provider<SmsSenderDevice>((ref) {
      final runtime = ref.watch(runtimeProvider);
      return SmsSenderDevice(runtime.db, runtime.writer);
    });

/// معرّف جهاز الإرسال المعيَّن، أو `null` إن لم يُعيَّن أحد بعد.
final smsSenderDesignatedProvider = StreamProvider.autoDispose<String?>(
  (ref) => ref.watch(smsSenderDeviceProvider).watchDesignated(),
);

/// هل هذا الجهاز هو المعيَّن للإرسال؟
final smsIsSenderDeviceProvider = StreamProvider.autoDispose<bool>(
  (ref) => ref.watch(smsSenderDeviceProvider).watchIsThisDevice(),
);

/// الإرسال التلقائي على هذا الجهاز: يعمل على هاتف Android لمن يملك صلاحية استعمال
/// الرسائل، ولا يرسل منه إلا الجهاز المعيَّن (أول هاتف يفتح الإدارة بصلاحية الإعدادات
/// يصير هو المعيَّن إن لم يوجد). `null` على غير Android أو دون صلاحية.
final Provider<SmsAutoDispatcher?> smsAutoDispatcherProvider =
    Provider<SmsAutoDispatcher?>((ref) {
      final platform = ref.watch(smsPlatformProvider);
      if (platform == null) return null;
      final allowed = ref.watch(
        sessionProvider.select(
          (s) =>
              s.value?.can(PermissionModule.sms, PermissionAction.use) ?? false,
        ),
      );
      if (!allowed) return null;
      final canClaim = ref.watch(
        sessionProvider.select(
          (s) =>
              s.value?.can(PermissionModule.settings, PermissionAction.edit) ??
              false,
        ),
      );
      final runtime = ref.watch(runtimeProvider);
      final queue = ref.watch(smsQueueServiceProvider);
      final clock = ref.watch(smsClockProvider);
      final sender = ref.watch(smsSenderDeviceProvider);
      final preferences = DevicePreferences(runtime.db);
      final worker = SmsDispatchWorker(
        queue: queue,
        settings: SmsSettingsService(runtime.db, runtime.writer),
        platform: platform,
        isSender: sender.isThisDevice,
        now: clock,
        // لا نبقي الخدمة الأمامية ساعات في انتظار موعد بعيد: المُرسِل يستأنف بمؤقّت.
        maxScheduledWait: SmsQueueService.minSendGap,
      );

      Future<bool> isSender() async {
        var mine = await sender.isThisDevice();
        if (!mine && canClaim) mine = await sender.claimIfUnassigned();
        // بأي طريق صار هو المرسل، لا تخرج رسالة قبل أن يُقرأ شرحها ([SmsExplainWindow]).
        if (mine &&
            await preferences.read(DevicePreferences.smsExplainedKey) == null) {
          return false;
        }
        if (mine &&
            await preferences.read(DevicePreferences.smsPermissionAskedKey) ==
                null &&
            // حيث قد يمنعه أندرويد يتولاه المرشد: الطلب بلا شرح يستهلك نافذة المنع الوحيدة.
            !(await platform.permissionStatus()).mayBeRestricted) {
          // مرة واحدة في وقت هادئ بدل أن تظهر نافذة الإذن أثناء عمل المدير.
          await preferences.write(DevicePreferences.smsPermissionAskedKey, '1');
          await platform.requestPermissions();
          ref.invalidate(smsPermissionStatusProvider);
        }
        return mine;
      }

      final dispatcher = SmsAutoDispatcher(
        pendingCounts: queue.watchPendingCount(),
        isSender: isSender,
        run: worker.start,
        stop: worker.stop,
        now: clock,
      )..start();
      ref.onDispose(dispatcher.dispose);
      return dispatcher;
    });

/// أذونات الإرسال كما يعرفها النظام الآن، أو `null` حيث لا إرسال. تُقرأ من جديد عند كل رجوع إلى التطبيق
/// ولا تُحفظ.
final smsPermissionStatusProvider =
    FutureProvider.autoDispose<SmsPermissionStatus?>(
      (ref) async => ref.watch(smsPlatformProvider)?.permissionStatus(),
    );

/// هاتف الإرسال ينقصه إذن الرسائل أو الهاتف، ومستعمله يملك صلاحية الإرسال.
final smsNeedsPermissionProvider = Provider.autoDispose<bool>((ref) {
  if (ref.watch(smsAutoDispatcherProvider) == null) return false;
  if (!(ref.watch(smsIsSenderDeviceProvider).value ?? false)) return false;
  final status = ref.watch(smsPermissionStatusProvider).value;
  return status != null && !status.canSend;
});

/// كم يستغرق خروج [messages] رسالة عادية، والفاصل بين كل رسالتين [SmsQueueService.minSendGap]، وفي [limits] حد
/// اليوم. بداية الشريحة الجديدة لا يعرفها إلا هاتفها.
String smsSendingTime(int messages, SmsLimits? limits) {
  final perDay = [
    ?limits?.daily,
    ?limits?.newSim,
  ].map(SmsQueueService.ordinaryPerDay).fold(messages, min);
  if (perDay < messages) return tr('{0} يوماً', [(messages / perDay).ceil()]);
  final time = SmsQueueService.minSendGap * messages;
  return time.inHours == 0
      ? tr('{0} د', [time.inMinutes])
      : tr('{0} س {1} د', [time.inHours, time.inMinutes % 60]);
}

/// عدد كل ما في الطابور لم يُرسل بعد، ومنه [smsHeldProvider].
final smsPendingCountProvider = StreamProvider.autoDispose<int>(
  (ref) => ref.watch(smsQueueServiceProvider).watchPendingCount(),
);

/// رسائل انتظرت أكثر من يومين وتنتظر قرار المدير.
final smsHeldProvider = StreamProvider.autoDispose<List<SmsQueueRow>>(
  (ref) => ref.watch(smsQueueServiceProvider).watchHeld(),
);

/// حالة الإرسال التلقائي لشاشة الرسائل.
final smsAutoStatusProvider = StreamProvider.autoDispose<SmsAutoStatus>((
  ref,
) async* {
  final dispatcher = ref.watch(smsAutoDispatcherProvider);
  if (dispatcher == null) {
    yield const SmsAutoStatus(SmsAutoState.stopped);
    return;
  }
  yield dispatcher.status;
  yield* dispatcher.statuses;
});

/// هل قُرئ على هذا الهاتف شرح رسائل SMS؟
final smsExplainedProvider = StreamProvider.autoDispose<bool>(
  (ref) =>
      DevicePreferences(ref.watch(runtimeProvider).db)
          .watch(DevicePreferences.smsExplainedKey)
          .map((value) => value != null),
);

/// شرح رسائل SMS للمدير حين يصير هاتفه هو المرسل: مرة واحدة لكل هاتف، فوق كل الصفحات، ولا تخرج رسالة قبل
/// أن يضغط «فهمت».
class SmsExplainWindow extends ConsumerWidget {
  const SmsExplainWindow({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final needed =
        ref.watch(smsAutoDispatcherProvider) != null &&
        (ref.watch(smsIsSenderDeviceProvider).value ?? false) &&
        ref.watch(smsExplainedProvider).value == false &&
        ref.watch(
          sessionProvider.select((s) => s.value?.mustChangePassword == false),
        );
    if (!needed) return const SizedBox.shrink();
    final text = Theme.of(context).textTheme;
    return Stack(
      fit: StackFit.expand,
      children: [
        const ModalBarrier(dismissible: false, color: Colors.black54),
        Center(
          child: SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(ClaySpacing.screenPadding),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: Material(
                  color: context.palette.surface,
                  elevation: 8,
                  borderRadius: BorderRadius.circular(ClayRadius.lg),
                  clipBehavior: Clip.antiAlias,
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(ClaySpacing.lg),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(tr('كيف تعمل رسائل SMS'), style: text.titleLarge),
                        for (final line in [
                          tr(
                            'الحضور: يظهر للولي في التطبيق تلقائياً، بدون SMS.',
                          ),
                          tr(
                            'التأخر: أنت تختار التلاميذ وترسل، وليس تلقائياً.',
                          ),
                          tr('الغياب وباقي الرسائل: تُرسل SMS تلقائياً.'),
                          tr(
                            'تخرج رسالة واحدة كل 5 دقائق، لا أكثر، حتى لا يغلق المتعامل شريحتك.',
                          ),
                        ]) ...[
                          const SizedBox(height: ClaySpacing.md),
                          Text(line, style: text.bodyLarge),
                        ],
                        const SizedBox(height: ClaySpacing.lg),
                        ClayButton(
                          label: tr('فهمت'),
                          expand: true,
                          onPressed: () async {
                            final dispatcher = ref.read(
                              smsAutoDispatcherProvider,
                            );
                            await DevicePreferences(
                              ref.read(runtimeProvider).db,
                            ).write(DevicePreferences.smsExplainedKey, '1');
                            dispatcher?.kick();
                          },
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// يشغّل الإرسال التلقائي مع التطبيق ويستأنفه كلما عاد إلى الواجهة.
class SmsAutoSenderLifecycle extends ConsumerStatefulWidget {
  const SmsAutoSenderLifecycle({required this.child, super.key});

  final Widget child;

  @override
  ConsumerState<SmsAutoSenderLifecycle> createState() =>
      _SmsAutoSenderLifecycleState();
}

class _SmsAutoSenderLifecycleState extends ConsumerState<SmsAutoSenderLifecycle>
    with WidgetsBindingObserver {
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
    if (state == AppLifecycleState.resumed) {
      ref
        ..invalidate(smsPermissionStatusProvider)
        ..invalidate(smsSimCardsProvider);
      ref.read(smsAutoDispatcherProvider)?.kick();
    }
  }

  @override
  Widget build(BuildContext context) {
    // المراقبة تبقى حيّة ما دام التطبيق مفتوحاً (ويعيد بناءها تغيّر الصلاحيات).
    ref.watch(smsAutoDispatcherProvider);
    return widget.child;
  }
}

/// بطاقة تشرح للمدير ماذا يفعل الإرسال التلقائي الآن وما المطلوب منه إن توقف.
class SmsAutoStatusCard extends ConsumerWidget {
  const SmsAutoStatusCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final platform = ref.watch(smsPlatformProvider);
    final status =
        ref.watch(smsAutoStatusProvider).value ??
        const SmsAutoStatus(SmsAutoState.stopped);
    final designated = ref.watch(smsSenderDesignatedProvider);
    final hasSender = designated.value != null;
    final isSender = ref.watch(smsIsSenderDeviceProvider).value ?? false;
    final canClaim = ref.can(PermissionModule.settings, PermissionAction.edit);
    final dispatcher = ref.watch(smsAutoDispatcherProvider);
    final text = Theme.of(context).textTheme;

    final (ClayTone tone, String title, String? detail) = _describe(
      platform: platform != null,
      status: status,
      hasSender: hasSender,
      senderKnown: !designated.isLoading,
    );

    return ClayCard(
      flat: true,
      child: Padding(
        padding: const EdgeInsets.all(ClaySpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: ClaySpacing.sm,
              runSpacing: ClaySpacing.xs,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(title, style: text.titleSmall),
                ClayBadge(label: _badge(tone), tone: tone),
              ],
            ),
            if (detail != null) ...[
              const SizedBox(height: ClaySpacing.xs),
              Text(detail, style: text.bodySmall),
            ],
            if (dispatcher != null && isSender && platform != null) ...[
              const SizedBox(height: ClaySpacing.md),
              SmsSimChooser(platform: platform),
            ],
            if (dispatcher != null && isSender && status.needsPermission) ...[
              const SizedBox(height: ClaySpacing.md),
              ClayButton(
                label: tr('فعّل إرسال الرسائل'),
                icon: ClayIcons.sms,
                expand: true,
                onPressed: () => context.push('/sms/permission'),
              ),
            ] else if (dispatcher != null && isSender) ...[
              const SizedBox(height: ClaySpacing.md),
              ClayButton(
                label: status.state == SmsAutoState.blocked
                    ? tr('إعادة المحاولة')
                    : tr('أرسل الآن'),
                icon: ClayIcons.sms,
                kind: ClayButtonKind.secondary,
                expand: true,
                onPressed: status.state == SmsAutoState.sending
                    ? null
                    : dispatcher.kick,
              ),
            ] else if (platform != null &&
                canClaim &&
                status.state == SmsAutoState.otherDevice) ...[
              const SizedBox(height: ClaySpacing.md),
              ClayButton(
                label: tr('اجعل هذا الهاتف هو المرسل'),
                icon: ClayIcons.sms,
                kind: ClayButtonKind.secondary,
                expand: true,
                onPressed: () async {
                  await ref.read(smsSenderDeviceProvider).claim();
                  ref.read(smsAutoDispatcherProvider)?.kick();
                },
              ),
            ],
          ],
        ),
      ),
    );
  }

  static String _badge(ClayTone tone) => switch (tone) {
    ClayTone.success => tr('يعمل'),
    ClayTone.danger => tr('متوقف'),
    ClayTone.warning => tr('يحتاج انتباهك'),
    _ => tr('تلقائي'),
  };

  static (ClayTone, String, String?) _describe({
    required bool platform,
    required SmsAutoStatus status,
    required bool hasSender,
    required bool senderKnown,
  }) {
    if (!platform) {
      if (senderKnown && !hasSender) {
        return (
          ClayTone.warning,
          tr('لا يوجد هاتف مُعيَّن لإرسال الرسائل'),
          tr(
            'افتح تطبيق الإدارة على هاتف Android فيه شريحة المدرسة ليبدأ الإرسال التلقائي. إلى ذلك الحين تنتظر الرسائل في الطابور.',
          ),
        );
      }
      return (
        ClayTone.info,
        tr('الرسائل تُرسل تلقائياً من هاتف الإدارة'),
        tr('هذا الجهاز لا يرسل رسائل SMS؛ تظهر هنا حالة كل رسالة بعد إرسالها.'),
      );
    }
    return switch (status.state) {
      SmsAutoState.idle => (
        ClayTone.success,
        tr('الإرسال التلقائي يعمل'),
        tr(
          'تُرسل أي رسالة جديدة وحدها، وبين كل رسالتين 5 دقائق على الأقل حمايةً للشريحة. أبقِ التطبيق مفتوحاً أو في الخلفية، واستثنه من توفير البطارية.',
        ),
      ),
      SmsAutoState.sending => (
        ClayTone.info,
        tr('جارٍ إرسال الرسائل'),
        tr(
          'تخرج رسالة كل 5 دقائق حمايةً للشريحة، والأهم أولاً. أبقِ التطبيق مفتوحاً أو في الخلفية والهاتف مشحوناً.',
        ),
      ),
      SmsAutoState.waiting => (
        ClayTone.info,
        tr('رسائل مؤجلة حتى {0}', [_time(status.until)]),
        tr(
          'لا تُرسل رسائل بين الساعة 21:00 و07:00، ولا بعد بلوغ حد اليوم؛ تُرسل تلقائياً عند الموعد.',
        ),
      ),
      SmsAutoState.otherDevice => (
        ClayTone.info,
        tr('هاتف إدارة آخر هو المرسل'),
        tr('تُرسل الرسائل تلقائياً من ذلك الهاتف.'),
      ),
      SmsAutoState.blocked => (
        ClayTone.danger,
        tr('توقف الإرسال التلقائي'),
        status.message ?? tr('تعذّر الإرسال'),
      ),
      SmsAutoState.stopped => (
        ClayTone.neutral,
        tr('الإرسال التلقائي متوقف على هذا الجهاز'),
        tr('يلزم صلاحية استعمال الرسائل لحسابك.'),
      ),
    };
  }

  static String _time(DateTime? time) => time == null
      ? tr('الصباح')
      : '${time.day}/${time.month} '
            '${time.hour.toString().padLeft(2, '0')}:'
            '${time.minute.toString().padLeft(2, '0')}';
}

/// شرائح هذا الهاتف (المرسل)؛ تُقرأ بعد إذن الرسائل.
final smsSimCardsProvider = FutureProvider.autoDispose<List<SmsSimCard>>((
  ref,
) async {
  final platform = ref.watch(smsPlatformProvider);
  if (platform == null) return const [];
  if (!await platform.hasPermissions()) return const [];
  return platform.availableSimCards();
});

/// الشريحة المحفوظة للإرسال، أو `null` إن لم تُختر.
final smsSimSlotProvider = StreamProvider.autoDispose<int?>((ref) {
  final db = ref.watch(runtimeProvider).db;
  return (db.select(db.settings)
        ..where((s) => s.key.equals(SettingKeys.smsSimSlotIndex)))
      .watchSingleOrNull()
      .map((row) {
        final value = int.tryParse(row?.value ?? '');
        return value == null || value < 0 ? null : value;
      });
});

/// اختيار شريحة الإرسال على الهاتف المرسل حين يكون فيه أكثر من شريحة. قبل هذا لم يكن في
/// التطبيق مكان لاختيارها، فيتوقف الإرسال على هاتف بشريحتين برسالة «اختر شريحة الإرسال».
class SmsSimChooser extends ConsumerWidget {
  const SmsSimChooser({required this.platform, super.key});

  final SmsDispatchPlatform platform;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sims = ref.watch(smsSimCardsProvider).value ?? const <SmsSimCard>[];
    if (sims.length < 2) return const SizedBox.shrink();
    final selected = ref.watch(smsSimSlotProvider).value;
    final text = Theme.of(context).textTheme;
    final canEdit = ref.can(PermissionModule.sms, PermissionAction.use);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(tr('شريحة الإرسال'), style: text.titleSmall),
        if (selected == null || !sims.any((s) => s.slotIndex == selected))
          Text(
            tr('في هذا الهاتف أكثر من شريحة: اختر التي تُرسل منها الرسائل.'),
            style: text.bodySmall,
          ),
        const SizedBox(height: ClaySpacing.xs),
        Wrap(
          spacing: ClaySpacing.sm,
          runSpacing: ClaySpacing.sm,
          children: [
            for (final sim in sims)
              ChoiceChip(
                key: Key('sms-sim-${sim.slotIndex}'),
                label: Text(_simLabel(sim)),
                selected: sim.slotIndex == selected,
                onSelected: !canEdit
                    ? null
                    : (_) async {
                        final runtime = ref.read(runtimeProvider);
                        await SmsSettingsService(
                          runtime.db,
                          runtime.writer,
                        ).saveSimSlotIndex(sim.slotIndex);
                        ref.read(smsAutoDispatcherProvider)?.kick();
                      },
              ),
          ],
        ),
      ],
    );
  }

  static String _simLabel(SmsSimCard sim) {
    final name = [
      sim.carrierName.trim(),
      sim.displayName.trim(),
    ].where((part) => part.isNotEmpty).toSet().join(' · ');
    return name.isEmpty
        ? tr('الشريحة {0}', [sim.slotIndex + 1])
        : tr('الشريحة {0} · {1}', [sim.slotIndex + 1, name]);
  }
}

/// حدود الشريحة وكم خرج منها اليوم.
final smsLimitsProvider = StreamProvider.autoDispose<SmsLimits>(
  (ref) => ref.watch(smsQueueServiceProvider).watchLimits(),
);

/// بطاقة حدود الشريحة: ما خرج اليوم، والحد اليومي والشهري، وبداية الشريحة الجديدة بالشوية.
class SmsLimitsCard extends ConsumerWidget {
  const SmsLimitsCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final limits = ref.watch(smsLimitsProvider).value;
    if (limits == null) return const SizedBox.shrink();
    final text = Theme.of(context).textTheme;
    final canEdit = ref.can(PermissionModule.settings, PermissionAction.edit);
    // بداية الشريحة تخص الهاتف الذي هي فيه.
    final isSender =
        ref.watch(smsAutoDispatcherProvider) != null &&
        (ref.watch(smsIsSenderDeviceProvider).value ?? false);
    final (:sentToday, :daily, :monthly, :newSim) = limits;

    Future<void> startSim(DateTime since) async {
      await ref.read(smsQueueServiceProvider).setSimSince(since);
      ref.read(smsAutoDispatcherProvider)?.kick();
    }

    return Padding(
      padding: const EdgeInsets.only(top: ClaySpacing.sm),
      child: ClayCard(
        flat: true,
        child: Padding(
          padding: const EdgeInsets.all(ClaySpacing.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(tr('حدود الشريحة'), style: text.titleSmall),
              const SizedBox(height: ClaySpacing.xs),
              Text(
                [
                  tr('خرجت اليوم {0} رسالة.', [sentToday]),
                  daily == null
                      ? tr('لا حد يومي.')
                      : tr('الحد اليومي {0}.', [daily]),
                  if (monthly != null) tr('الحد الشهري {0}.', [monthly]),
                ].join(' '),
                style: text.bodySmall,
              ),
              if (newSim != null)
                Text(
                  tr(
                    'شريحة جديدة: {0} رسالة في اليوم هذا الأسبوع، وتزيد كل أسبوع حتى الأسبوع الرابع. الغياب وتغيير الحصص يخرجان دائماً.',
                    [newSim],
                  ),
                  style: text.bodySmall,
                ),
              if (canEdit) ...[
                const SizedBox(height: ClaySpacing.sm),
                Wrap(
                  spacing: ClaySpacing.sm,
                  runSpacing: ClaySpacing.sm,
                  children: [
                    ClayButton(
                      label: tr('غيّر الحدود'),
                      kind: ClayButtonKind.secondary,
                      onPressed: () => showDialog<void>(
                        context: context,
                        builder: (_) => _SmsLimitsDialog(limits),
                      ),
                    ),
                    if (isSender)
                      ClayButton(
                        label: newSim == null
                            ? tr('الشريحة جديدة')
                            : tr('الشريحة قديمة'),
                        kind: ClayButtonKind.secondary,
                        onPressed: () => startSim(
                          newSim == null
                              ? ref.read(smsClockProvider)()
                              : DateTime(2000),
                        ),
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _SmsLimitsDialog extends ConsumerStatefulWidget {
  const _SmsLimitsDialog(this.limits);

  final SmsLimits limits;

  @override
  ConsumerState<_SmsLimitsDialog> createState() => _SmsLimitsDialogState();
}

class _SmsLimitsDialogState extends ConsumerState<_SmsLimitsDialog> {
  late final _daily = TextEditingController(
    text: '${widget.limits.daily ?? ''}',
  );
  late final _monthly = TextEditingController(
    text: '${widget.limits.monthly ?? ''}',
  );

  @override
  void dispose() {
    _daily.dispose();
    _monthly.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final runtime = ref.read(runtimeProvider);
    final settings = SmsSettingsService(runtime.db, runtime.writer);
    await settings.saveDailyLimit(int.tryParse(_daily.text));
    await settings.saveMonthlyLimit(int.tryParse(_monthly.text));
    ref.read(smsAutoDispatcherProvider)?.kick();
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    Widget field(TextEditingController controller, String label) => Padding(
      padding: const EdgeInsets.only(bottom: ClaySpacing.md),
      child: ClayTextField(
        controller: controller,
        label: label,
        hint: tr('بلا حد'),
        keyboardType: TextInputType.number,
        textDirection: TextDirection.ltr,
        inputFormatters: [
          FilteringTextInputFormatter.digitsOnly,
          LengthLimitingTextInputFormatter(6),
        ],
      ),
    );
    return ClayDialog(
      title: tr('حدود الشريحة'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            field(_daily, tr('أكثر ما يخرج في اليوم')),
            field(_monthly, tr('أكثر ما يخرج في الشهر')),
            Text(
              tr(
                'الغياب والتأخر وتغيير الحصص تخرج ولو بلغت الحد. وآخر 20 رسالة من حد اليوم محجوزة لبيانات الدخول والوصولات ورسائل الأساتذة والمدير. لا يعلن المتعاملون رقماً مسموحاً، فاسأل متعاملك.',
              ),
              style: text.bodySmall,
            ),
          ],
        ),
      ),
      actions: [
        ClayButton(label: tr('حفظ'), onPressed: _save),
        ClayButton(
          label: tr('إلغاء'),
          kind: ClayButtonKind.secondary,
          onPressed: () => Navigator.of(context).pop(),
        ),
      ],
    );
  }
}

/// أرقام لا يريد أصحابها رسائل SMS.
final smsOptOutsProvider = StreamProvider.autoDispose<Set<String>>((ref) {
  final runtime = ref.watch(runtimeProvider);
  return SmsOptOuts(runtime.db, runtime.writer).watch();
});

/// في ملف التلميذ: هل يريد وليّه [phone] رسائل المدرسة؟ لمن يعدّل الرسائل، ولرقم يستقبلها.
class ParentSmsToggle extends ConsumerWidget {
  const ParentSmsToggle({required this.phone, super.key});

  final String phone;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!PhoneNumbers.isValid(phone) ||
        !ref.can(PermissionModule.sms, PermissionAction.add) ||
        !ref.can(PermissionModule.sms, PermissionAction.edit)) {
      return const SizedBox.shrink();
    }
    final text = Theme.of(context).textTheme;
    final wants = !(ref.watch(smsOptOutsProvider).value ?? const {}).contains(
      PhoneNumbers.toInternational(phone),
    );
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(tr('يستقبل رسائل SMS'), style: text.bodyMedium),
              if (!wants)
                Text(
                  tr('لا يصله شيء، ولا الغياب. بيانات الدخول وحدها تصله.'),
                  style: text.bodySmall,
                ),
            ],
          ),
        ),
        ClayToggle(
          value: wants,
          semanticLabel: tr('يستقبل رسائل SMS'),
          onChanged: (on) {
            final runtime = ref.read(runtimeProvider);
            SmsOptOuts(runtime.db, runtime.writer).set(phone, optedOut: !on);
          },
        ),
      ],
    );
  }
}

/// بطاقة الرسائل القديمة المحبوسة: كم هي ومن أي يوم وعن ماذا، وقرار المدير فيها. لا تظهر حيث لا رسالة قديمة.
class SmsHeldCard extends ConsumerWidget {
  const SmsHeldCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final held = ref.watch(smsHeldProvider).value ?? const <SmsQueueRow>[];
    if (held.isEmpty || !ref.can(PermissionModule.sms, PermissionAction.edit)) {
      return const SizedBox.shrink();
    }
    final text = Theme.of(context).textTheme;
    final since = DateTime.fromMillisecondsSinceEpoch(held.first.createdAt);
    final limits = ref.watch(smsLimitsProvider).value;
    final kinds = {for (final row in held) row.kind};
    final titles = [
      for (final definition in SmsTemplateCatalog.definitions)
        if (kinds.contains(definition.key)) tr(definition.title),
    ];
    final queue = ref.read(smsQueueServiceProvider);

    Future<void> decide({required bool send}) async {
      final confirmed = await showClayConfirm(
        context,
        title: send
            ? tr('إرسال {0} رسالة قديمة؟', [held.length])
            : tr('إلغاء {0} رسالة قديمة؟', [held.length]),
        message: send
            ? tr(
                'تصل إلى الأولياء أخبار من {0}، وتُحسب من رصيد الشريحة. لا يمكن استرجاعها بعد الإرسال. تخرج رسالة كل 5 دقائق، فتحتاج كلها نحو {1} من الإرسال.',
                [DateKey.of(since), smsSendingTime(held.length, limits)],
              )
            : tr('لن تُرسل إلى أحد، وتبقى في السجل ملغاة.'),
        confirmLabel: send ? tr('أرسلها') : tr('ألغها'),
        cancelLabel: tr('رجوع'),
        danger: !send,
      );
      if (!confirmed) return;
      await (send ? queue.sendHeld() : queue.cancelHeld());
      ref.read(smsAutoDispatcherProvider)?.kick();
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: ClaySpacing.lg),
      child: ClayCard(
        flat: true,
        child: Padding(
          padding: const EdgeInsets.all(ClaySpacing.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                tr('{0} رسالة قديمة تنتظر قرارك', [held.length]),
                style: text.titleSmall,
              ),
              const SizedBox(height: ClaySpacing.xs),
              Text(
                [
                  tr('منذ {0}.', [DateKey.of(since)]),
                  if (titles.isNotEmpty) '${titles.join(tr('، '))}.',
                  tr('لا تُرسل وحدها لأنها تأخرت أكثر من يومين.'),
                ].join(' '),
                style: text.bodySmall,
              ),
              const SizedBox(height: ClaySpacing.md),
              Wrap(
                spacing: ClaySpacing.sm,
                runSpacing: ClaySpacing.sm,
                children: [
                  ClayButton(
                    label: tr('ألغها'),
                    kind: ClayButtonKind.secondary,
                    onPressed: () => decide(send: false),
                  ),
                  ClayButton(
                    label: tr('أرسلها'),
                    kind: ClayButtonKind.secondary,
                    onPressed: () => decide(send: true),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// أعلى الرئيسية على هاتف الإرسال: ما يوقف رسائل الأولياء ويحله المدير بضغطة.
class SmsSenderPrompts extends ConsumerWidget {
  const SmsSenderPrompts({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isSender =
        ref.watch(smsAutoDispatcherProvider) != null &&
        (ref.watch(smsIsSenderDeviceProvider).value ?? false);
    if (!isSender) return const SizedBox.shrink();
    final text = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (ref.watch(smsNeedsPermissionProvider))
          Padding(
            padding: const EdgeInsets.only(bottom: ClaySpacing.lg),
            child: ClayCard(
              flat: true,
              child: Padding(
                padding: const EdgeInsets.all(ClaySpacing.md),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      tr('رسائل الأولياء متوقفة. فعّلها في دقيقة'),
                      style: text.titleSmall,
                    ),
                    const SizedBox(height: ClaySpacing.md),
                    ClayButton(
                      label: tr('ابدأ'),
                      icon: ClayIcons.sms,
                      expand: true,
                      onPressed: () => context.push('/sms/permission'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        const SmsHeldCard(),
      ],
    );
  }
}
