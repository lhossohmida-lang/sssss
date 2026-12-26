import 'dart:async';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:school_core/school_core.dart';
import 'package:school_sms/school_sms.dart';
import 'package:school_ui/school_ui.dart';

import 'sms_auto_sender.dart';

/// طراز الهاتف وإصدار أندرويد، ينسخهما الزبون لمن باعه التطبيق.
final smsPhoneLabelProvider = FutureProvider.autoDispose<String>((ref) async {
  final info = await DeviceInfoPlugin().androidInfo;
  return '${info.manufacturer} ${info.model} · Android ${info.version.release}';
});

/// كلمات أندرويد كما تظهر في الهاتف: بلغة الهاتف لا بلغة التطبيق. نصوص أندرويد الأصلية.
class _PhoneWords {
  const _PhoneWords({
    required this.appInfo,
    required this.restricted,
    required this.blocked,
    required this.close,
    required this.permissions,
    required this.phone,
    required this.askSms,
    required this.askPhone,
    required this.askNotifications,
    required this.allow,
    required this.deny,
    this.restrictedNote = '',
    this.direction = TextDirection.ltr,
  });

  final String appInfo;
  final String restricted;

  /// اسم آخر للسطر نفسه في هواتف بعض الشركات.
  final String restrictedNote;
  final String blocked;
  final String close;
  final String permissions;
  final String phone;
  final String askSms;
  final String askPhone;
  final String askNotifications;
  final String allow;
  final String deny;
  final TextDirection direction;

  /// اسم التطبيق تحت أيقونته (`android:label`): واحد بكل اللغات.
  static const String app = 'الإدارة';

  static const _ar = _PhoneWords(
    appInfo: 'معلومات التطبيق',
    restricted: 'السماح بالإعدادات المحظورة',
    restrictedNote: ' (أو المقيَّدة)',
    blocked: 'تم منع التطبيق من الوصول إلى SMS',
    close: 'إغلاق',
    permissions: 'الأذونات',
    phone: 'الهاتف',
    askSms: 'هل مطلوب السماح لتطبيق $app بإرسال رسائل SMS وعرضها؟',
    askPhone: 'هل تريد السماح لتطبيق $app بإجراء المكالمات الهاتفية وإدارتها؟',
    askNotifications: 'هل تريد السماح لتطبيق $app بإرسال إشعارات إليك؟',
    allow: 'سماح',
    deny: 'عدم السماح',
    direction: TextDirection.rtl,
  );
  static const _fr = _PhoneWords(
    appInfo: "Infos sur l'appli",
    restricted: 'Autoriser les paramètres restreints',
    blocked: "L'appli s'est vu refuser l'accès à SMS",
    close: 'Fermer',
    permissions: 'Autorisations',
    phone: 'Téléphone',
    askSms: 'Autoriser $app à envoyer et afficher des SMS ?',
    askPhone: 'Autoriser $app à passer et gérer des appels téléphoniques ?',
    askNotifications: 'Autoriser $app à vous envoyer des notifications ?',
    allow: 'Autoriser',
    deny: 'Ne pas autoriser',
  );
  static const _en = _PhoneWords(
    appInfo: 'App info',
    restricted: 'Allow restricted settings',
    blocked: 'App was denied access to SMS',
    close: 'Close',
    permissions: 'Permissions',
    phone: 'Phone',
    askSms: 'Allow $app to send and view SMS messages?',
    askPhone: 'Allow $app to make and manage phone calls?',
    askNotifications: 'Allow $app to send you notifications?',
    allow: 'Allow',
    deny: "Don't allow",
  );

  static _PhoneWords get current =>
      switch (WidgetsBinding.instance.platformDispatcher.locale.languageCode) {
        'ar' => _ar,
        'fr' => _fr,
        _ => _en,
      };
}

/// نماذج مبسّطة لصفحات أندرويد ونوافذه، وفي كل نموذج عنصر واحد مقصود.
enum _Mock {
  blocked,
  dots,
  menu,
  lock,
  permissionsRow,
  permissionRow,
  choice,
  askSms,
  askPhone,
  askNotifications,
}

enum _Page {
  loading,
  notHere,
  intro,
  blocked,
  dots,
  menu,
  lock,
  goSettings,
  allowSms,
  allowPhone,
  allowNotifications,
  notYet,
  noDots,
  fallbackPermissions,
  fallbackRow,
  fallbackChoice,
  fallbackGo,
  numbered,
  done,
}

/// يقود المدير باللمس حتى يعمل إرسال رسائل SMS من هذا الهاتف: نموذج لكل ما سيراه في هاتفه، وحلقة وإصبع على
/// المكان المطلوب، ولا ينتقل إلا بضغطه. ثم نافذة عائمة فوق الإعدادات الحقيقية تعيد له الضغطات نفسها.
///
/// القرار بعد كل طلب أو رجوع في [smsAfterRequest]، ولا يُقال «تم» إلا بعد أن يؤكد النظام الإذن.
class SmsPermissionGuide extends ConsumerStatefulWidget {
  const SmsPermissionGuide({super.key});

  @override
  ConsumerState<SmsPermissionGuide> createState() => _SmsPermissionGuideState();
}

class _SmsPermissionGuideState extends ConsumerState<SmsPermissionGuide>
    with WidgetsBindingObserver {
  final List<_Page> _history = [];
  _Page _page = _Page.loading;
  String? _note;
  bool _busy = false;
  int _failedReturns = 0;
  int _tip = 0;

  /// عاد من الإعدادات مرة على الأقل.
  bool _returned = false;
  bool _askedNotifications = false;

  /// الإذن الذي يُمنح من صفحة الأذونات، أو `null` ما دام الطريق فك المنع.
  SmsPermission? _fallback;

  /// التطبيق الآن نافذة عائمة فوق الإعدادات.
  bool _floating = false;
  bool _awaitingReturn = false;

  SmsDispatchPlatform? get _platform => ref.read(smsPlatformProvider);

  _PhoneWords get _words => _PhoneWords.current;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_start());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> _start() async {
    final isSender =
        ref.read(smsAutoDispatcherProvider) != null &&
        await ref.read(smsSenderDeviceProvider).isThisDevice();
    if (!isSender) {
      if (mounted) setState(() => _page = _Page.notHere);
      return;
    }
    await _guard(() async => _next(await _platform!.permissionStatus()));
  }

  /// خطوة واحدة في كل مرة؛ وفشل القناة يُقال ولا يحبس الزبون.
  Future<void> _guard(Future<void> Function() step) async {
    if (_busy) return;
    _busy = true;
    try {
      await step();
    } on SmsTransportException catch (error) {
      if (mounted) setState(() => _note = error.message);
    } finally {
      _busy = false;
    }
  }

  void _open(_Page page, {String? note}) {
    if (!mounted) return;
    setState(() {
      // لا رجوع إلى شاشة التحميل، ولا من النجاح إلى ما قبله.
      if (page == _Page.done) {
        _history.clear();
      } else if (_page != _Page.loading && _page != page) {
        _history.add(_page);
      }
      _page = page;
      _note = note;
      _tip = 0;
    });
  }

  void _back() {
    if (_history.isEmpty) {
      context.pop();
      return;
    }
    setState(() {
      _page = _history.removeLast();
      _note = null;
    });
  }

  /// أول ما ينقص، أو النجاح.
  void _next(SmsPermissionStatus status) {
    ref.invalidate(smsPermissionStatusProvider);
    if (!status.sms) {
      _open(
        status.mayBeRestricted && !status.smsRationale
            ? _Page.intro
            : _Page.allowSms,
      );
    } else if (!status.phone) {
      _open(_Page.allowPhone);
    } else if (!status.notifications && !_askedNotifications) {
      _open(_Page.allowNotifications);
    } else {
      ref.invalidate(smsSimCardsProvider);
      ref.read(smsAutoDispatcherProvider)?.kick();
      _open(_Page.done);
    }
  }

  Future<void> _request(SmsPermission permission) => _guard(() async {
    final platform = _platform!;
    await platform.requestPermission(permission);
    final status = await platform.permissionStatus();
    switch (permission) {
      case SmsPermission.sms:
        // الطلب من نموذج المنع يُظهر النافذة الحقيقية فقط؛ المحاولات تُعدّ بعد الرجوع من الإعدادات.
        if (_returned) _failedReturns++;
        switch (smsAfterRequest(status, failedReturns: _failedReturns)) {
          case SmsPermissionStep.granted:
            _next(status);
          case SmsPermissionStep.askAgain:
            _open(
              _Page.allowSms,
              note: tr('ضغطت «{0}». لا بأس، نعيدها.', [_words.deny]),
            );
          case SmsPermissionStep.stillRestricted:
            _open(_returned ? _Page.notYet : _Page.dots);
          case SmsPermissionStep.fromSettings:
            _openFallback(SmsPermission.sms);
        }
      case SmsPermission.phone:
        if (status.phone) {
          _next(status);
        } else if (status.phoneRationale) {
          _open(
            _Page.allowPhone,
            note: tr('ضغطت «{0}». لا بأس، نعيدها.', [_words.deny]),
          );
        } else {
          _openFallback(SmsPermission.phone);
        }
      case SmsPermission.notifications:
        _askedNotifications = true;
        _next(status);
    }
  });

  void _openFallback(SmsPermission permission) {
    _fallback = permission;
    _open(_Page.fallbackPermissions);
  }

  Future<void> _openSettings({required bool floating}) => _guard(() async {
    // قبل الطلب: أول إطار في النافذة العائمة هو المرشد المصغّر لا التطبيق كله.
    setState(() => _floating = floating);
    var opened = false;
    try {
      opened = await _platform!.openAppSettings(floating: floating);
    } finally {
      if (mounted) {
        setState(() {
          _floating = floating && opened;
          _awaitingReturn = opened;
        });
      }
    }
    if (!opened) _open(_Page.numbered);
  });

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed || _platform == null) return;
    if (_awaitingReturn) {
      setState(() {
        _awaitingReturn = false;
        _floating = false;
        _returned = true;
      });
      unawaited(_guard(_afterReturn));
    } else if (_page != _Page.done && _page != _Page.notHere) {
      // منحه بنفسه من الإعدادات دون زر المرشد.
      unawaited(
        _guard(() async {
          final status = await _platform!.permissionStatus();
          if (status.canSend) _next(status);
        }),
      );
    }
  }

  Future<void> _afterReturn() async {
    final status = await _platform!.permissionStatus();
    final wanted = _fallback ?? SmsPermission.sms;
    final granted = wanted == SmsPermission.phone ? status.phone : status.sms;
    if (granted) {
      _fallback = null;
      _next(status);
    } else {
      // لا يُعرف هل فُك المنع إلا بطلب الإذن من جديد.
      _open(_fallback == null ? _Page.allowSms : _Page.notYet);
    }
  }

  List<(_Mock, String)> get _settingsTaps => _fallback == null
      ? [
          (_Mock.dots, tr('اضغط على النقاط الثلاث.')),
          (_Mock.menu, _tapRestricted),
          (_Mock.lock, tr('أدخل رمز القفل أو البصمة إن طُلب منك.')),
        ]
      : [
          (_Mock.permissionsRow, tr('اضغط على «{0}».', [_words.permissions])),
          (_Mock.permissionRow, _tapPermissionRow),
          (_Mock.choice, tr('اضغط على «{0}».', [_words.allow])),
        ];

  String get _tapRestricted =>
      tr('اضغط على «{0}»{1}.', [_words.restricted, _words.restrictedNote]);

  String get _tapPermissionRow => _fallback == SmsPermission.phone
      ? tr('اضغط على «{0}».', [_words.phone])
      : tr('اضغط على «SMS» (أو الرسائل).');

  @override
  Widget build(BuildContext context) {
    // تُبقي المُرسِل وحالته حيّين ما دام المرشد مفتوحاً.
    ref.watch(smsAutoDispatcherProvider);
    if (_floating) {
      return _FloatingGuide(
        taps: _settingsTaps,
        fallback: _fallback,
        isGranted: () async {
          final status = await _platform!.permissionStatus();
          return _fallback == SmsPermission.phone ? status.phone : status.sms;
        },
      );
    }
    final text = Theme.of(context).textTheme;
    final step = _step();
    return PopScope(
      canPop: _history.isEmpty,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back();
      },
      child: Scaffold(
        appBar: ClayAppBar(title: tr('تفعيل رسائل الأولياء'), showBack: true),
        body: SafeArea(
          child: Column(
            children: [
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(ClaySpacing.screenPadding),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 420),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (step.count case (final index, final total)) ...[
                            Text(
                              tr('الخطوة {0} من {1}', [index, total]),
                              style: text.labelLarge,
                            ),
                            const SizedBox(height: ClaySpacing.xs),
                          ],
                          Semantics(
                            liveRegion: true,
                            child: Text(step.title, style: text.titleLarge),
                          ),
                          if (_note != null || step.detail != null) ...[
                            const SizedBox(height: ClaySpacing.sm),
                            Text(
                              [?_note, ?step.detail].join('\n'),
                              style: text.bodyMedium,
                            ),
                          ],
                          const SizedBox(height: ClaySpacing.lg),
                          if (step.mock case final mock?)
                            _GuideTouch(
                              key: ValueKey(_page),
                              mock: mock,
                              permission: _fallback ?? SmsPermission.sms,
                              label: step.title,
                              onTap: step.onTap!,
                            ),
                          ...step.children,
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              if (_page != _Page.done && _page != _Page.loading)
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: ClaySpacing.screenPadding,
                    vertical: ClaySpacing.sm,
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      if (_history.isEmpty)
                        const SizedBox.shrink()
                      else
                        TextButton(
                          key: const Key('sms-guide-back'),
                          onPressed: _back,
                          child: Text(tr('رجوع')),
                        ),
                      TextButton(
                        key: const Key('sms-guide-later'),
                        onPressed: () => context.pop(),
                        child: Text(tr('لاحقاً')),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _button(String label, VoidCallback onPressed, {bool main = true}) =>
      Padding(
        padding: const EdgeInsets.only(bottom: ClaySpacing.md),
        child: ClayButton(
          label: label,
          kind: main ? ClayButtonKind.primary : ClayButtonKind.secondary,
          expand: true,
          onPressed: onPressed,
        ),
      );

  Widget get _noDotsButton => _button(
    tr('لم أجد النقاط الثلاث'),
    () => _open(_Page.noDots),
    main: false,
  );

  _Step _step() {
    switch (_page) {
      case _Page.loading:
        return const _Step('', children: [ClayLoadingView()]);
      case _Page.notHere:
        return _Step(
          tr('هذا الجهاز لا يرسل الرسائل'),
          detail: tr('افتح هذه الصفحة على هاتف الإدارة المعيَّن للإرسال.'),
        );
      case _Page.intro:
        return _Step(
          tr(
            'هاتفك يمنع التطبيق من إرسال الرسائل. سنحلها معاً: اتبع الإصبع فقط.',
          ),
          children: [_button(tr('ابدأ'), () => _open(_Page.blocked))],
        );
      case _Page.blocked:
        return _Step(
          tr('قد تظهر لك نافذة كهذه من أندرويد. هذا عادي، اضغط «{0}».', [
            _words.close,
          ]),
          count: (1, 5),
          mock: _Mock.blocked,
          onTap: () => _request(SmsPermission.sms),
        );
      case _Page.dots:
        return _Step(
          tr('اضغط على النقاط الثلاث.'),
          count: (2, 5),
          mock: _Mock.dots,
          onTap: () => _open(_Page.menu),
        );
      case _Page.menu:
        return _Step(
          _tapRestricted,
          count: (3, 5),
          mock: _Mock.menu,
          onTap: () => _open(_Page.lock),
        );
      case _Page.lock:
        return _Step(
          tr('قد يطلب هاتفك رمز القفل أو البصمة. أدخله كما تفتح هاتفك كل يوم.'),
          count: (4, 5),
          children: [
            const _PhoneMock(mock: _Mock.lock, permission: SmsPermission.sms),
            const SizedBox(height: ClaySpacing.lg),
            _button(tr('فهمت'), () => _open(_Page.goSettings)),
          ],
        );
      case _Page.goSettings:
        return _Step(
          tr(
            'أحسنت! الآن نفس الشيء في الإعدادات الحقيقية. ستبقى معك نافذة صغيرة تريك أين تضغط.',
          ),
          count: (5, 5),
          children: [_settingsButton],
        );
      case _Page.allowSms:
        return _Step(
          tr('بقيت ضغطة واحدة: اضغط «{0}».', [_words.allow]),
          detail: tr(
            'يكتب أندرويد «إرسال وعرض» معاً، لكن تطبيقنا لا يطلب إذن قراءة رسائلك.',
          ),
          mock: _Mock.askSms,
          onTap: () => _request(SmsPermission.sms),
          children: [
            if (_returned && _fallback == null) ...[
              const SizedBox(height: ClaySpacing.lg),
              _noDotsButton,
            ],
          ],
        );
      case _Page.allowPhone:
        return _Step(
          tr('اضغط «{0}»: نحتاجه لمعرفة شريحة الإرسال فقط.', [_words.allow]),
          detail: tr('يكتب أندرويد «المكالمات»، لكن التطبيق لا يتصل بأحد.'),
          mock: _Mock.askPhone,
          onTap: () => _request(SmsPermission.phone),
        );
      case _Page.allowNotifications:
        return _Step(
          tr('اضغط «{0}» لترى أن الإرسال يعمل.', [_words.allow]),
          mock: _Mock.askNotifications,
          onTap: () => _request(SmsPermission.notifications),
        );
      case _Page.notYet:
        return _Step(
          tr('لم تكتمل الخطوة بعد'),
          detail: tr('نعيدها معاً: يحدث هذا كثيراً في المرة الأولى.'),
          children: [
            _button(
              tr('أعد المحاولة'),
              () => _open(
                _fallback == null ? _Page.goSettings : _Page.fallbackGo,
              ),
            ),
            if (_fallback == null) _noDotsButton,
          ],
        );
      case _Page.noDots:
        return _noDots();
      case _Page.fallbackPermissions:
        return _Step(
          tr('سنسمح من صفحة الأذونات. اضغط على «{0}».', [_words.permissions]),
          count: (1, 4),
          mock: _Mock.permissionsRow,
          onTap: () => _open(_Page.fallbackRow),
        );
      case _Page.fallbackRow:
        return _Step(
          _tapPermissionRow,
          count: (2, 4),
          mock: _Mock.permissionRow,
          onTap: () => _open(_Page.fallbackChoice),
        );
      case _Page.fallbackChoice:
        return _Step(
          tr('اضغط على «{0}».', [_words.allow]),
          count: (3, 4),
          mock: _Mock.choice,
          onTap: () => _open(_Page.fallbackGo),
        );
      case _Page.fallbackGo:
        return _Step(
          tr(
            'أحسنت! الآن نفس الشيء في الإعدادات الحقيقية. ستبقى معك نافذة صغيرة تريك أين تضغط.',
          ),
          count: (4, 4),
          children: [_settingsButton],
        );
      case _Page.numbered:
        final taps = [for (final (_, tap) in _settingsTaps) tap, _comeBack];
        return _Step(
          tr('اقرأ الضغطات ثم افتح الإعدادات'),
          children: [
            for (final (index, tap) in taps.indexed)
              Padding(
                padding: const EdgeInsets.only(bottom: ClaySpacing.md),
                child: Text(
                  '${index + 1}. $tap',
                  style: Theme.of(context).textTheme.bodyLarge,
                ),
              ),
            _button(tr('افتح الإعدادات'), () => _openSettings(floating: false)),
          ],
        );
      case _Page.done:
        final pending = ref.watch(smsPendingCountProvider).value ?? 0;
        final held = ref.watch(smsHeldProvider).value?.length ?? 0;
        final waiting = pending - held;
        return _Step(
          tr('تم! الرسائل تُرسل الآن وحدها.'),
          detail: waiting > 0 ? tr('{0} رسالة تنتظر دورها.', [waiting]) : null,
          children: [
            SmsSimChooser(platform: _platform!),
            const SizedBox(height: ClaySpacing.lg),
            const SmsHeldCard(),
            _button(tr('إنهاء'), () => context.pop()),
          ],
        );
    }
  }

  Widget get _settingsButton =>
      _button(tr('افتح الإعدادات'), () => _openSettings(floating: true));

  static String get _comeBack => tr('ارجع إلى التطبيق من أيقونته.');

  _Step _noDots() {
    final tips = [
      tr('انزل إلى آخر الصفحة نفسها، قد تجد السطر هناك.'),
      tr(
        'من الصفحة نفسها اضغط «{0}»، ثم «SMS»، ثم «{1}». ستظهر نافذة المنع: اضغط «{2}» وارجع إلى الصفحة الأولى، فتظهر النقاط الثلاث.',
        [_words.permissions, _words.allow, _words.close],
      ),
      tr('انسخ طراز هاتفك وأرسله إلى من باعك التطبيق ليساعدك.'),
    ];
    final last = _tip == tips.length - 1;
    return _Step(
      tips[_tip],
      count: (_tip + 1, tips.length),
      children: [
        if (last)
          _button(tr('انسخ طراز الهاتف'), () async {
            final messenger = ScaffoldMessenger.of(context);
            String label;
            try {
              label = await ref.read(smsPhoneLabelProvider.future);
              await Clipboard.setData(ClipboardData(text: label));
              label = tr('نُسخ: {0}', [label]);
            } on PlatformException {
              label = tr('تعذّر النسخ');
            }
            messenger.showSnackBar(SnackBar(content: Text(label)));
          })
        else
          _settingsButton,
        if (!last)
          _button(
            tr('لم ينفع، حل آخر'),
            () => setState(() => _tip++),
            main: false,
          ),
      ],
    );
  }
}

/// ما تعرضه شاشة واحدة: جملة، ثم نموذج يُضغط أو أزرار.
class _Step {
  const _Step(
    this.title, {
    this.detail,
    this.count,
    this.mock,
    this.onTap,
    this.children = const [],
  });

  final String title;
  final String? detail;
  final (int, int)? count;
  final _Mock? mock;
  final VoidCallback? onTap;
  final List<Widget> children;
}

/// نموذج صفحة الهاتف وفوقه الحلقة والإصبع. الضغط على الهدف ينقل، والضغط خارجه يقوّي الحلقة ولا ينقل.
class _GuideTouch extends StatefulWidget {
  const _GuideTouch({
    required this.mock,
    required this.permission,
    required this.label,
    this.onTap,
    super.key,
  });

  final _Mock mock;
  final SmsPermission permission;
  final String label;

  /// `null` في النافذة العائمة: تري فقط.
  final VoidCallback? onTap;

  @override
  State<_GuideTouch> createState() => _GuideTouchState();
}

class _GuideTouchState extends State<_GuideTouch>
    with SingleTickerProviderStateMixin {
  late final AnimationController _finger = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 3),
  );
  final GlobalKey _layer = GlobalKey();
  final GlobalKey _target = GlobalKey();
  Rect? _hole;
  bool _missed = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _finger
        ..stop()
        ..value = 0.5;
    } else if (!_finger.isAnimating) {
      _finger.repeat();
    }
  }

  @override
  void dispose() {
    _finger.dispose();
    super.dispose();
  }

  void _measure() {
    if (!mounted) return;
    final layer = _layer.currentContext?.findRenderObject();
    final target = _target.currentContext?.findRenderObject();
    if (layer is! RenderBox || target is! RenderBox) return;
    final rect =
        target.localToGlobal(Offset.zero, ancestor: layer) & target.size;
    if (rect != _hole) setState(() => _hole = rect);
  }

  void _miss() {
    setState(() => _missed = true);
    // تعيد الإصبع حركة الضغط فوراً.
    if (!MediaQuery.disableAnimationsOf(context)) {
      _finger
        ..value = 0
        ..repeat();
    }
  }

  @override
  Widget build(BuildContext context) {
    WidgetsBinding.instance.addPostFrameCallback((_) => _measure());
    final hole = _hole;
    return Stack(
      key: _layer,
      children: [
        _PhoneMock(
          mock: widget.mock,
          permission: widget.permission,
          target: (child) => Semantics(
            button: true,
            label: widget.label,
            onTap: widget.onTap,
            excludeSemantics: true,
            child: GestureDetector(
              key: const Key('sms-guide-target'),
              behavior: HitTestBehavior.opaque,
              onTap: widget.onTap,
              child: ConstrainedBox(
                key: _target,
                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                child: child,
              ),
            ),
          ),
        ),
        if (hole != null)
          Positioned.fill(
            child: Listener(
              key: const Key('sms-guide-barrier'),
              onPointerDown: (_) => _miss(),
              child: CoachHoleBarrier(
                hole: hole,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(ClayRadius.lg),
                  child: AnimatedBuilder(
                    animation: _finger,
                    builder: (context, _) => _pointer(context, hole),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  /// الإصبع يقترب (حتى 0.4) فيضغط (حتى 0.6) ثم يبتعد، والحلقة تنبض معه.
  Widget _pointer(BuildContext context, Rect hole) {
    final p = context.palette;
    final t = _finger.value;
    final away = t < 0.4
        ? 1 - Curves.easeOut.transform(t / 0.4)
        : t < 0.6
        ? 0.0
        : Curves.easeIn.transform((t - 0.6) / 0.4);
    final pressed = t >= 0.4 && t < 0.6;
    const size = 44.0;
    return CustomPaint(
      painter: CoachScrimPainter(
        hole: hole,
        pulse: pressed ? 1 - ((t - 0.5).abs() * 10) : 0,
        ring: p.accent,
        scrim: const Color(0x66000000),
        ringWidth: _missed ? 7 : 4,
      ),
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned(
            // رأس الإصبع على أسفل الهدف: لا يغطي الكلمة المطلوبة.
            left: hole.center.dx - size * 0.35 + 28 * away,
            top: hole.bottom - size * 0.3 + 36 * away,
            child: Transform.scale(
              scale: pressed ? 0.85 : 1,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: p.surface,
                  shape: BoxShape.circle,
                ),
                child: ClayIcon(
                  Icons.touch_app_outlined,
                  size: size,
                  color: p.accent,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// صفحة أندرويد مبسّطة بلغة الهاتف واتجاهه: العنصر المقصود بنصه، والباقي أشرطة رمادية كي لا يربك الزبونَ
/// اختلاف شكل هاتفه.
class _PhoneMock extends StatelessWidget {
  const _PhoneMock({
    required this.mock,
    required this.permission,
    this.target = _plain,
  });

  final _Mock mock;
  final SmsPermission permission;
  final Widget Function(Widget child) target;

  static Widget _plain(Widget child) => child;

  static const double minHeight = 340;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final words = _PhoneWords.current;
    return ExcludeSemantics(
      excluding: target == _plain,
      child: MediaQuery.withClampedTextScaling(
        maxScaleFactor: 1.2,
        child: Directionality(
          textDirection: words.direction,
          child: Container(
            key: const Key('sms-guide-mock'),
            constraints: const BoxConstraints(minHeight: minHeight),
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: p.surface,
              borderRadius: BorderRadius.circular(ClayRadius.lg),
              border: Border.all(color: p.outline),
            ),
            child: _content(context, words),
          ),
        ),
      ),
    );
  }

  Widget _content(BuildContext context, _PhoneWords words) => switch (mock) {
    _Mock.dots => _infoPage(context, words),
    _Mock.menu => Stack(
      children: [
        _infoPage(context, words),
        PositionedDirectional(
          top: 8,
          end: 8,
          child: Material(
            elevation: 6,
            color: context.palette.surface,
            borderRadius: BorderRadius.circular(ClayRadius.sm),
            child: target(
              Padding(
                padding: const EdgeInsets.all(ClaySpacing.lg),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 220),
                  child: Text(
                    words.restricted,
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    ),
    _Mock.permissionsRow => _infoPage(context, words),
    _Mock.lock => const _LockMock(),
    _Mock.permissionRow => _page(context, words.permissions, [
      const _Bars(count: 2),
      target(
        _row(
          context,
          permission == SmsPermission.phone
              ? Icons.call_outlined
              : Icons.sms_outlined,
          permission == SmsPermission.phone ? words.phone : 'SMS',
        ),
      ),
      const _Bars(count: 2),
    ]),
    _Mock.choice => _page(
      context,
      permission == SmsPermission.phone ? words.phone : 'SMS',
      [
        const _Bars(count: 1),
        target(_row(context, Icons.radio_button_checked_outlined, words.allow)),
        _row(context, Icons.radio_button_unchecked_outlined, words.deny),
      ],
    ),
    _Mock.blocked => _dialog(
      context,
      icon: Icons.shield_outlined,
      title: words.blocked,
      body: const _Bars(count: 2),
      actions: Align(
        alignment: AlignmentDirectional.centerEnd,
        child: target(_word(context, words.close)),
      ),
    ),
    _Mock.askSms => _ask(context, words, Icons.sms_outlined, words.askSms),
    _Mock.askPhone => _ask(context, words, Icons.call_outlined, words.askPhone),
    _Mock.askNotifications => _ask(
      context,
      words,
      Icons.notifications_outlined,
      words.askNotifications,
    ),
  };

  Widget _infoPage(BuildContext context, _PhoneWords words) {
    final dots = ClayIcon(
      Icons.more_vert_outlined,
      size: 28,
      color: context.palette.text,
    );
    return _page(
      context,
      words.appInfo,
      [
        Column(
          children: [
            ClayIcon(
              Icons.school_outlined,
              size: 40,
              color: context.palette.accent,
            ),
            Text(
              _PhoneWords.app,
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ],
        ),
        const _Bars(count: 1),
        if (mock == _Mock.permissionsRow)
          target(_row(context, Icons.tune_outlined, words.permissions))
        else
          const _Bars(count: 1),
        const _Bars(count: 1),
      ],
      action: mock == _Mock.dots
          ? target(Center(widthFactor: 1, heightFactor: 1, child: dots))
          : dots,
    );
  }

  Widget _page(
    BuildContext context,
    String title,
    List<Widget> children, {
    Widget? action,
  }) => Padding(
    padding: const EdgeInsets.all(ClaySpacing.md),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: 48,
          child: Row(
            children: [
              ClayIcon(
                Icons.arrow_back_outlined,
                color: context.palette.textMuted,
              ),
              const SizedBox(width: ClaySpacing.sm),
              Expanded(
                child: Text(
                  title,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              ?action,
            ],
          ),
        ),
        for (final child in children) ...[
          const SizedBox(height: ClaySpacing.md),
          child,
        ],
      ],
    ),
  );

  Widget _row(BuildContext context, IconData icon, String label) => Padding(
    padding: const EdgeInsets.symmetric(vertical: ClaySpacing.md),
    child: Row(
      children: [
        ClayIcon(icon, color: context.palette.text),
        const SizedBox(width: ClaySpacing.md),
        Expanded(
          child: Text(label, style: Theme.of(context).textTheme.titleSmall),
        ),
      ],
    ),
  );

  Widget _word(BuildContext context, String label) => Padding(
    padding: const EdgeInsets.all(ClaySpacing.md),
    child: Text(
      label,
      textAlign: TextAlign.center,
      style: Theme.of(context).textTheme.titleMedium!
          .copyWith(color: context.palette.accent),
    ),
  );

  Widget _ask(
    BuildContext context,
    _PhoneWords words,
    IconData icon,
    String question,
  ) => _dialog(
    context,
    icon: icon,
    title: question,
    actions: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        target(_word(context, words.allow)),
        _word(context, words.deny),
      ],
    ),
  );

  Widget _dialog(
    BuildContext context, {
    required IconData icon,
    required String title,
    required Widget actions,
    Widget? body,
  }) => ColoredBox(
    color: context.palette.outline.withValues(alpha: 0.35),
    child: Center(
      child: Container(
        margin: const EdgeInsets.all(ClaySpacing.lg),
        padding: const EdgeInsets.all(ClaySpacing.lg),
        decoration: BoxDecoration(
          color: context.palette.surface,
          borderRadius: BorderRadius.circular(ClayRadius.lg),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: ClayIcon(icon, size: 32, color: context.palette.accent),
            ),
            const SizedBox(height: ClaySpacing.sm),
            Text(
              title,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: ClaySpacing.md),
            if (body != null) ...[body, const SizedBox(height: ClaySpacing.md)],
            actions,
          ],
        ),
      ),
    ),
  );
}

class _LockMock extends StatelessWidget {
  const _LockMock();

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Column(
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      children: [
        ClayIcon(Icons.lock_outlined, size: 40, color: p.text),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            for (var i = 0; i < 4; i++)
              Container(
                width: 16,
                height: 16,
                margin: const EdgeInsets.all(ClaySpacing.sm),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: p.text, width: 2),
                ),
              ),
          ],
        ),
        ClayIcon(Icons.fingerprint_outlined, size: 56, color: p.accent),
      ],
    );
  }
}

/// أشرطة رمادية مكان ما لا يهم الزبون في الصفحة.
class _Bars extends StatelessWidget {
  const _Bars({required this.count});

  final int count;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      for (var i = 0; i < count; i++)
        FractionallySizedBox(
          widthFactor: i.isEven ? 0.9 : 0.6,
          alignment: AlignmentDirectional.centerStart,
          child: Container(
            height: 12,
            margin: const EdgeInsets.symmetric(vertical: ClaySpacing.xs),
            decoration: BoxDecoration(
              color: context.palette.outline,
              borderRadius: BorderRadius.circular(6),
            ),
          ),
        ),
    ],
  );
}

/// المرشد المصغّر في النافذة العائمة فوق الإعدادات: ضغطة واحدة كبيرة في كل مرة، وتدور وحدها لأن التطبيق
/// لا يعرف ما يضغطه الزبون هناك. لا تُضغط: لمسها يخص نظام أندرويد.
class _FloatingGuide extends StatefulWidget {
  const _FloatingGuide({
    required this.taps,
    required this.fallback,
    required this.isGranted,
  });

  final List<(_Mock, String)> taps;
  final SmsPermission? fallback;
  final Future<bool> Function() isGranted;

  @override
  State<_FloatingGuide> createState() => _FloatingGuideState();
}

class _FloatingGuideState extends State<_FloatingGuide> {
  Timer? _turn;
  Timer? _check;
  int _index = 0;
  bool _granted = false;

  @override
  void initState() {
    super.initState();
    _turn = Timer.periodic(const Duration(seconds: 4), (_) {
      setState(() => _index = (_index + 1) % (widget.taps.length + 1));
    });
    // فك المنع لا يُعرف من هنا؛ أما الإذن الممنوح من صفحة الأذونات فيُعرف فوراً.
    if (widget.fallback != null) {
      _check = Timer.periodic(const Duration(seconds: 1), (_) async {
        final granted = await widget.isGranted();
        if (mounted && granted != _granted) setState(() => _granted = granted);
      });
    }
  }

  @override
  void dispose() {
    _turn?.cancel();
    _check?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final style = Theme.of(context).textTheme.headlineSmall!
        .copyWith(fontSize: 26);
    final last = _granted || _index == widget.taps.length;
    return ColoredBox(
      color: p.background,
      child: FittedBox(
        child: SizedBox(
          width: 360,
          height: 480,
          child: Padding(
            padding: const EdgeInsets.all(ClaySpacing.md),
            child: MediaQuery.withNoTextScaling(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisAlignment: MainAxisAlignment.center,
                children: last
                    ? [
                        Text(
                          _granted
                              ? tr('تم، ارجع إلى التطبيق')
                              : tr('أكملت؟ ارجع إلى التطبيق'),
                          textAlign: TextAlign.center,
                          style: style,
                        ),
                        const SizedBox(height: ClaySpacing.lg),
                        Text(
                          tr(
                            'اضغط هذه النافذة ثم علامة التكبير، أو افتح التطبيق من أيقونته.',
                          ),
                          textAlign: TextAlign.center,
                          style: style.copyWith(fontSize: 22),
                        ),
                        const SizedBox(height: ClaySpacing.lg),
                        Text(
                          tr('إن غطّت النافذة ما تبحث عنه فاسحبها بإصبعك.'),
                          textAlign: TextAlign.center,
                          style: style.copyWith(fontSize: 20),
                        ),
                      ]
                    : [
                        Expanded(
                          child: Center(
                            child: Text(
                              widget.taps[_index].$2,
                              textAlign: TextAlign.center,
                              style: style,
                            ),
                          ),
                        ),
                        _GuideTouch(
                          key: ValueKey(_index),
                          mock: widget.taps[_index].$1,
                          permission: widget.fallback ?? SmsPermission.sms,
                          label: widget.taps[_index].$2,
                        ),
                      ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
