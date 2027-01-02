import 'dart:async';

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb, kReleaseMode;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:school_core/school_core.dart';

import '../clay/clay_button.dart';
import '../clay/clay_icons.dart';
import '../remote_help/help_customer.dart';
import '../theme/app_look.dart';
import '../theme/clay_theme.dart';
import '../theme/clay_tokens.dart';
import 'app_page.dart';
import 'app_tab.dart';
import 'auth_scaffold.dart';
import 'device_reset.dart';
import 'directory_screens.dart';
import 'license_gate.dart';
import 'pairing_screens.dart';
import 'private_error_log.dart';
import 'providers.dart';
import 'pwa_install.dart';
import 'qr_scanning.dart';
import 'school_app.dart';
import 'trial_link.dart';
import 'undo_action_scope.dart';
import 'web_error_view.dart';

/// يشغّل وقت تشغيل التطبيق لإعدادات مدرسة ([config] فارغ = تجربة محلية).
typedef RuntimeStarter = Future<AppRuntime> Function(
  AppIdentity app,
  AppConfig? config,
);

/// يوقف وقت تشغيل بعد أن فُكّت واجهته.
typedef RuntimeStopper = Future<void> Function(AppRuntime runtime);

/// يمسح ما حفظه التطبيق على الجهاز عند «مسح بيانات هذا الجهاز»، بعد إيقاف وقت التشغيل.
typedef DeviceDataWipe = Future<void> Function(AppIdentity app);

/// ما يتيحه الجذر لشاشات التطبيق المُشغَّل: أي مدرسة ربط بها الجهاز، والخروج منها.
abstract interface class SchoolConnection {
  /// ربط الجهاز بمدرسة، أو `null` في التجربة المحلية وفي بناء مضمَّن الإعداد.
  SchoolPairing? get pairing;

  /// هل يُسمح بتغيير المدرسة من التطبيق؟ لا في بناء مضمَّن الإعداد.
  bool get canChangeSchool;

  /// هل يعرف الجهاز مدرسته من دليل المدارس (دون رمز ربط)؟ فلا يُعرض رمز الربط.
  bool get usesDirectory;

  /// رمز المدرسة عند الدليل، تعطيه الإدارة لمن يحتاجه، أو `null` بلا دليل. يرمي [DirectoryException] بلا اتصال.
  Future<String?> schoolCode();

  /// يغلق التطبيق على المدرسة الحالية ويعرض شاشة الدخول أو اختيار المدرسة من جديد.
  ///
  /// قاعدة المدرسة المحلية تبقى على الجهاز وتعود عند الربط بها ثانية.
  Future<void> leaveSchool();

  /// «إعادة تعيين بيانات المصنع» للجهاز: يخرج من الحساب ويغلق التطبيق ويمسح كل ما حفظه
  /// عليه (قواعد كل المدارس وصورها وملفاتها وربط المدرسة وجلسة الدخول) ثم يبدأ كأول تشغيل.
  ///
  /// لا يمسّ شيئاً على خادم المدرسة، فتعود بياناته بعد الدخول من جديد؛ أما ما لم يُرسل إليه
  /// من هذا الجهاز بعد فيضيع.
  Future<void> factoryReset();
}

/// جذر التطبيقات الثلاثة: يحدد مدرسة الجهاز ثم يشغّل التطبيق عليها.
///
/// - إعدادات مضمَّنة وقت البناء (`--dart-define`): تُستعمل دون سؤال.
/// - وإلا مدرسة محفوظة على الجهاز (من الدليل أو من رمز ربط).
/// - وإلا، إن كان دليل المدارس مضمَّناً: الاسم وكلمة السر فقط، ويدلّ الدليل على المدرسة
///   بلا قائمة (أو قائمة المدارس لتطبيقي الأستاذ والتلميذ إن أطفأ المطوّر ذلك).
/// - وإلا شاشة الربط برمز المدرسة (بناء التطوير).
///
/// وفي تطبيق الإدارة وحده زر «تجريب البرنامج» على شاشة الدخول: مدرسة محلية على
/// الجهاز أسبوعاً بلا خادم، ثم يتوقف التطبيق حتى يدفع الزبون عربون مدرسته
/// الحقيقية. ومدرسة العربون تتوقف تطبيقاتها بعد شهر حتى يُدفع الباقي (ترخيص
/// الدليل)، أما المدارس المدفوعة كاملة فلا يظهر لها شيء من هذا.
///
/// تغيير المدرسة يفكّ واجهة التطبيق ثم يغلق وقت تشغيله ثم يبدأ وقتاً جديداً
/// بقاعدة المدرسة الجديدة، فلا تختلط بيانات مدرستين.
class SchoolBootstrap extends StatefulWidget {
  const SchoolBootstrap({
    required this.app,
    required this.tabs,
    this.pages = const [],
    this.cameraFactory,
    this.wrapApp,
    this.appOverlay,
    this.overrides = const [],
    this.bakedConfig,
    this.store,
    this.directory,
    this.passwordCheck,
    this.trial,
    this.licenseService,
    this.trialClaims,
    this.trialContacts,
    this.trialLinks,
    this.trialRelay,
    this.deviceHash,
    this.deviceIdentity,
    this.newTrialAllowed,
    this.importTrial,
    this.jsonBoxFor,
    this.urlOpener = launchExternal,
    this.licenseTick = const Duration(minutes: 1),
    this.clock,
    this.startRuntime = _defaultStart,
    this.stopRuntime = _defaultStop,
    this.wipeData = defaultWipe,
    super.key,
  });

  final AppIdentity app;
  final List<AppTab> tabs;
  final List<AppPage> pages;

  /// كاميرا مسح QR (Android)؛ `null` حيث لا كاميرا.
  final QrCodeSource Function()? cameraFactory;

  /// يلفّ التطبيق المُشغَّل (مثل نسخ Drive الاحتياطي في الإدارة).
  final Widget Function(Widget app)? wrapApp;

  /// طبقة فوق كل الصفحات بعد الدخول (بطاقة المسح في الإدارة).
  final Widget? appOverlay;

  /// تجاوزات Riverpod إضافية لكل وقت تشغيل (تُستعمل في الاختبارات).
  final List<Override> overrides;

  /// الإعدادات المضمَّنة؛ الافتراضي ما مُرِّر وقت البناء.
  final AppConfig? bakedConfig;

  /// مخزن الربط؛ الافتراضي ملف في مجلد التطبيق.
  final PairingStore? store;

  /// دليل المدارس؛ الافتراضي ما مُرِّر وقت البناء (`DIRECTORY_URL` و`DIRECTORY_KEY`)،
  /// ودونه تبقى شاشة الربط برمز المدرسة.
  final SchoolDirectory? directory;

  /// سؤال خدمة دخول المدرسة عن كلمة السر قبل الارتباط بها؛ الافتراضي سؤالها مباشرة.
  final SchoolPasswordCheck? passwordCheck;

  /// بدء التجربة المحلية (الافتراضي صندوق على الجهاز لا يمسحه تغيير المدرسة).
  final TrialStore? trial;

  /// قراءة ترخيص المدرسة من الدليل؛ الافتراضي دليل البناء، ودونه لا قيد على أحد.
  final LicenseService? licenseService;

  /// تسجيل بدء التجربة على الجهاز عند الدليل (مرة واحدة لكل جهاز)؛ الافتراضي دليل البناء، ودونه تُحسب على الجهاز وحده.
  final TrialClaimService? trialClaims;

  /// إرسال اسم صاحب التجربة ورقمه إلى الدليل؛ الافتراضي دليل البناء، ودونه لا يُسألان.
  final TrialContactService? trialContacts;

  /// ربط تجارب الأجهزة برمز عند الدليل (تطبيق الإدارة)؛ الافتراضي دليل البناء، ودونه لا يظهر الربط.
  final TrialLinkService? trialLinks;

  /// مرحّل بيانات التجارب المربوطة عند الدليل (تطبيق الإدارة)؛ الافتراضي دليل البناء، ودونه تبقى بيانات كل جهاز عليه وحده.
  final TrialRelay? trialRelay;

  /// كل كم تُسحب تغييرات أجهزة التجربة الأخرى (لا بث لحظي في التجربة).
  static const Duration trialSyncInterval = Duration(seconds: 20);

  /// بصمة هذا الجهاز لتسجيل التجربة ([trialDeviceHash])، أو `null` حيث لا معرّف ثابت للجهاز (المتصفح).
  final Future<String?> Function()? deviceHash;

  /// بصمات هذا الجهاز كاملة (البصمة الأولى وبصمات العتاد ووصفه)، أو `null` حيث لا معرّف ثابت. تُفضَّل على [deviceHash].
  final Future<TrialDeviceIdentity?> Function()? deviceIdentity;

  /// هل يبدأ هذا الجهاز تجربة جديدة؟ الافتراضي: كل المنصات عدا المتصفح (لا معرّف ثابت له، فيكفيه الربط برمز).
  final bool? newTrialAllowed;

  /// ينقل بيانات التجربة إلى مدرسة حقيقية جديدة؛ الافتراضي ينقل قاعدة التجربة على الجهاز (الاختبارات تستبدله).
  final Future<TrialTransferResult> Function(AppRuntime runtime)? importTrial;

  /// صندوق حالة صغير باسمه (التجربة وآخر ترخيص)؛ الافتراضي ملف بجانب القاعدة.
  final Future<JsonBox> Function(String name)? jsonBoxFor;

  /// فتح واتساب لطلبات الدفع.
  final UrlOpener urlOpener;

  /// كل كم تُعاد حسابات التجربة والترخيص.
  final Duration licenseTick;

  /// ساعة الجهاز في حساب الترخيص (الاختبارات).
  final DateTime Function()? clock;

  final RuntimeStarter startRuntime;
  final RuntimeStopper stopRuntime;

  /// مسح بيانات الجهاز عند إعادة التعيين؛ الافتراضي [defaultWipe]. ويمرّر تطبيق الإدارة دالة
  /// تزيد عليه مسح رموز Drive المحفوظة في التخزين الآمن.
  final DeviceDataWipe wipeData;

  /// اتصال الجهاز بمدرسته لمن هم تحت الجذر، أو `null` خارجه.
  static SchoolConnection? connectionOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<_SchoolConnectionScope>()
      ?.connection;

  static Future<AppRuntime> _defaultStart(AppIdentity app, AppConfig? config) =>
      AppRuntime.start(app: app, config: config);

  static Future<void> _defaultStop(AppRuntime runtime) => runtime.dispose();

  /// يمسح ملفات التطبيق على الجهاز (قواعد المدارس والصور والربط) وجلسات الدخول المحفوظة.
  /// يعيد ما تعذّر مسحه إلى [StateError] فيظهر للمستخدم بدل أن يبقى بيان قديم مخفياً.
  static Future<void> defaultWipe(AppIdentity app) async {
    // الجلسات أولاً: لا يبقى الحساب مفتوحاً إن تعذّر مسح ملف.
    await DeviceDataWiper.clearAuthSessions();
    final report = await DeviceDataWiper(app).wipe();
    if (!report.complete) {
      throw StateError(tr('تعذّر مسح: {0}', [report.failures.join('، ')]));
    }
  }

  @override
  State<SchoolBootstrap> createState() => _SchoolBootstrapState();
}

enum _Phase {
  loading,
  pairing,
  directorySignIn,
  schoolPicker,
  trialContact,
  trialEnded,
  running,
  failed,
}

class _SchoolBootstrapState extends State<SchoolBootstrap>
    implements SchoolConnection {
  _Phase _phase = _Phase.loading;
  PairingStore? _store;
  AppRuntime? _runtime;
  SchoolPairing? _pairing;
  bool _baked = false;
  SchoolDirectory? _directory;
  LicenseService? _licenses;
  TrialClaimService? _claims;
  TrialContactService? _contacts;
  TrialContactStore? _contactStore;
  TrialStore? _trialStore;
  TrialOffer? _trialOffer;

  /// ربط تجارب الأجهزة (تطبيق الإدارة مع دليل)، أو `null`.
  TrialLinkController? _link;

  /// مرحّل بيانات التجارب المربوطة (تطبيق الإدارة مع دليل)، أو `null`.
  TrialRelay? _relay;

  /// مزامنة التجربة الجارية مع أجهزة حسابها، أو `null` (تجربة على جهاز واحد، أو لا تجربة جارية).
  SyncCoordinator? _trialSync;

  /// انتهت التجربة ولم يترك صاحبها اسمه ورقمه: تسألهما شاشة الانتهاء.
  bool _endedNeedsContact = false;

  /// متابع التجربة أو ترخيص المدرسة الجارية، و«هل هي موقوفة الآن؟».
  LicenseController? _license;
  bool _blocked = false;

  /// ناقل بيانات التجربة إلى مدرسة الجهاز الحقيقية الجديدة (تطبيق الإدارة).
  TrialTransferWatcher? _transfer;

  /// بيانات دخول كتبها المستخدم قبل أن تُعرف مدرسته، تُجرَّب مرة واحدة حين يبدأ
  /// التطبيق على مدرسته (ولا تُحفظ).
  ({String login, String password, OpenedSession? opened})? _pendingLogin;

  /// سبب فشل الدخول التلقائي، يعرضه شاشة الدخول.
  String? _loginError;

  /// آخر إعدادات حاولنا تشغيلها (للمحاولة من جديد بعد فشل).
  AppConfig? _lastConfig;
  bool _hasLastConfig = false;

  /// يُلغي نتائج عمليات متأخرة بعد تغيّر وجهة الجهاز.
  int _epoch = 0;

  @override
  SchoolPairing? get pairing => _pairing;

  @override
  bool get canChangeSchool => !_baked;

  @override
  bool get usesDirectory => _directory != null && !_baked;

  @override
  void initState() {
    super.initState();
    installWebErrorView();
    // نسخة الإصدار وحدها: الاختبارات والتطوير يحتاجان الخطأ كاملاً.
    if (kReleaseMode) installPrivateErrorLog();
    _directory = widget.directory ?? _environmentDirectory();
    _licenses = widget.licenseService ?? _environmentLicenses();
    _claims = widget.trialClaims ?? _environmentClaims();
    _contacts = widget.app == AppIdentity.admin
        ? widget.trialContacts ?? _environmentContacts()
        : null;
    final links = widget.app == AppIdentity.admin
        ? widget.trialLinks ?? _environmentLinks()
        : null;
    _relay = widget.app == AppIdentity.admin
        ? widget.trialRelay ?? _environmentRelay()
        : null;
    if (links != null) {
      _link = TrialLinkController(
        service: links,
        identity: _deviceOrLocalIdentity,
        onLinked: _onLinked,
        refreshClaim: _refreshLinkedClaim,
        promptBox: () => _boxFor('trial_link_prompt_${widget.app.name}'),
        canCreate: _newTrialAllowed,
        ensureTrial: _ensureTrialForLink,
        afterCreate: _startTrial,
        openSchoolSignIn: _openSchoolSignIn,
        clock: widget.clock,
      );
    }
    unawaited(_loadLanguage());
    unawaited(_loadLook());
    unawaited(_boot());
  }

  /// لغة الواجهة المحفوظة في هذا الجهاز (العربية إن لم تُختر).
  Future<void> _loadLanguage() async {
    try {
      await AppLanguage.load();
    } on Object {
      // تبقى العربية.
    }
  }

  /// شكل التطبيق المختار على هذا الجهاز.
  Future<void> _loadLook() async {
    try {
      await AppLook.load();
    } on Object {
      // يبقى الشكل المعروف.
    }
  }

  /// ربط التجارب عند الدليل المضمَّن وقت البناء، أو `null` في بناء التطوير.
  static TrialLinkService? _environmentLinks() {
    final config = DirectoryConfig.fromEnvironment();
    return config.isConfigured ? HttpTrialLinkService(config) : null;
  }

  /// مرحّل التجارب عند الدليل المضمَّن وقت البناء، أو `null` في بناء التطوير.
  TrialRelay? _environmentRelay() {
    final config = DirectoryConfig.fromEnvironment();
    return config.isConfigured
        ? HttpTrialRelay(
            config,
            device: () async => (await _deviceOrLocalIdentity()).primary,
          )
        : null;
  }

  /// تبدأ مزامنة التجربة الجارية مع أجهزة حسابها حين يكون للحساب أكثر من جهاز، أو بدأت على هذه القاعدة من قبل. تتزامن
  /// كل البيانات (التلاميذ والحسابات وكلمات سرها وكل شيء) كالمدرسة الحقيقية، فلا يختلف جهاز عن آخر.
  Future<void> _maybeStartTrialSync() async {
    final runtime = _runtime;
    final relay = _relay;
    if (relay == null ||
        runtime == null ||
        _trialSync != null ||
        _phase != _Phase.running ||
        runtime.config.isConfigured) {
      return;
    }
    final linked = (_link?.devices ?? 1) > 1;
    if (!linked && !await TrialSyncEngine.isEnabled(runtime.db)) return;
    if (!mounted || _runtime != runtime || _trialSync != null) return;
    _trialSync = SyncCoordinator(
      runtime.db,
      TrialSyncEngine(runtime.db, relay),
      interval: SchoolBootstrap.trialSyncInterval,
    )..start();
  }

  Future<void> _stopTrialSync() async {
    final sync = _trialSync;
    _trialSync = null;
    try {
      await sync?.stop();
    } on Object {
      // جولة فشلت وهي تتوقف: ما لم يُرسل باقٍ في طابوره ويخرج عند متابعة التجربة.
    }
  }

  /// رُبط هذا الجهاز برمز كتبه: يتبنّى حساب التجربة (الأقدم) ثم يذهب إلى وجهته.
  Future<void> _onLinked(TrialClaim claim) async {
    await _noteClaim(claim);
    final store = await _trialStoreOf();
    final status = await store.adopt(claim.startedAt!, days: claim.days);
    if (!mounted) return;
    if (_phase == _Phase.running) {
      await _license?.refresh();
      return;
    }
    final epoch = ++_epoch;
    if (claim.converted != null) {
      // مدرسته الحقيقية جاهزة: شاشة الدخول ببطاقتها.
      await _showEntry(epoch);
      return;
    }
    if (status.phase == TrialPhase.ended) {
      await _showTrialEnded(epoch);
      return;
    }
    if (await _needsContact()) {
      if (mounted && epoch == _epoch) {
        setState(() => _phase = _Phase.trialContact);
      }
      return;
    }
    _pairing = null;
    await _start(null, epoch);
  }

  /// استُعمل رمز أنشأه هذا الجهاز: يُسأل الدليل فيتبنّى الجهاز الحساب الأقدم وعدد أجهزته.
  Future<void> _refreshLinkedClaim() async {
    final claim = await _claimDevice(start: false);
    if (claim == null) return;
    await (await _trialStoreOf()).adopt(claim.startedAt!, days: claim.days);
    await _license?.refresh();
  }

  /// «إنشاء رمز» من شاشة الدخول على جهاز بلا تجربة: تبدأ بشروطها المعتادة دون الدخول إليها بعد.
  Future<void> _ensureTrialForLink() async {
    final status = await _beginTrial();
    _link?.hasTrial = status.phase != TrialPhase.none;
  }

  /// «الدخول إلى مدرستي»: يغلق التجربة الجارية أو شاشة انتهائها ويعرض دخول الدليل.
  Future<void> _openSchoolSignIn() async {
    if (_phase == _Phase.running) {
      await leaveSchool();
      return;
    }
    await _showEntry(++_epoch);
  }

  /// إرسال أسماء من يجرّب إلى الدليل المضمَّن وقت البناء، أو `null` في بناء التطوير (لا يُسألون).
  static TrialContactService? _environmentContacts() {
    final config = DirectoryConfig.fromEnvironment();
    return config.isConfigured ? HttpTrialContactService(config) : null;
  }

  Future<TrialContactStore> _contactStoreOf() async => _contactStore ??=
      TrialContactStore(await _boxFor('trial_contact_${widget.app.name}'));

  /// هل يُسأل صاحب التجربة عن اسمه ورقمه؟ مرة واحدة، وحيث يوجد دليل يصلانه، وما لم يعرفهما الدليل من جهاز مربوط.
  Future<bool> _needsContact() async =>
      _contacts != null && !await (await _contactStoreOf()).isKnown();

  Future<void>? _sending;

  /// يرسل الاسم والرقم المحفوظين إلى الدليل إن لم يصلاه (يُعاد كلما فُتح التطبيق حتى يصلا). طلب واحد في كل مرة.
  Future<void> _sendContact() =>
      _sending ??= _deliverContact().whenComplete(() => _sending = null);

  Future<void> _deliverContact() async {
    final service = _contacts;
    if (service == null) return;
    try {
      final store = await _contactStoreOf();
      final contact = await store.read();
      if (contact == null || contact.sent) return;
      final identity = await _deviceIdentity();
      final device = identity?.primary ?? await store.localId();
      if (await service.send(
        device: device,
        name: contact.name,
        phone: contact.phone,
      )) {
        await store.markSent();
      }
    } on Object {
      // يُعاد في التشغيل التالي.
    }
  }

  /// يحفظ الاسم والرقم على الجهاز ويرسلهما.
  Future<void> _saveContact(String name, String phone) async {
    await (await _contactStoreOf()).save(name: name, phone: phone);
    await _sendContact();
  }

  /// من شاشة «قبل أن تجرّب»: يحفظهما ثم تبدأ التجربة أو تُتابَع (الإرسال لا يُنتظر).
  Future<void> _submitTrialContact(String name, String phone) async {
    final epoch = ++_epoch;
    await (await _contactStoreOf()).save(name: name, phone: phone);
    unawaited(_sendContact());
    _pairing = null;
    await _start(null, epoch);
  }

  /// شاشة انتهاء التجربة، وتسأل الاسم والرقم إن لم يُتركا.
  Future<void> _showTrialEnded(int epoch) async {
    final needs = await _needsContact();
    unawaited(_sendContact());
    if (!mounted || epoch != _epoch) return;
    setState(() {
      _endedNeedsContact = needs;
      _phase = _Phase.trialEnded;
    });
  }

  /// قراءة الترخيص من الدليل المضمَّن وقت البناء، أو `null` في بناء التطوير (لا قيد).
  static LicenseService? _environmentLicenses() {
    final config = DirectoryConfig.fromEnvironment();
    return config.isConfigured ? HttpLicenseService(config) : null;
  }

  /// تسجيل التجارب عند الدليل المضمَّن وقت البناء، أو `null` في بناء التطوير (التجربة على الجهاز وحده).
  static TrialClaimService? _environmentClaims() {
    final config = DirectoryConfig.fromEnvironment();
    return config.isConfigured ? HttpTrialClaimService(config) : null;
  }

  Future<JsonBox> _boxFor(String name) =>
      (widget.jsonBoxFor ?? AppRuntime.jsonBox)(name);

  Future<TrialStore> _trialStoreOf() async => _trialStore ??=
      widget.trial ?? TrialStore(await _boxFor('trial_${widget.app.name}'));

  void _disposeLicense() {
    unawaited(_stopTrialSync());
    _license?.removeListener(_onLicense);
    _license?.dispose();
    _license = null;
    _blocked = false;
    final transfer = _transfer;
    _transfer = null;
    if (transfer != null) unawaited(transfer.dispose());
  }

  /// من يطلب المساعدة من بعيد: المدرسة المربوطة، أو تجربة هذا الجهاز.
  Future<HelpOwner> _helpOwner() async => (
    schoolUrl: _pairing?.url,
    trialDevice: _pairing == null ? (await _deviceIdentity())?.primary : null,
  );

  /// بصمات هذا الجهاز ([SchoolBootstrap.deviceIdentity] ثم [SchoolBootstrap.deviceHash])، أو `null` حيث لا معرّف ثابت.
  Future<TrialDeviceIdentity?> _deviceIdentity() async {
    try {
      final read = widget.deviceIdentity;
      if (read != null) {
        final identity = await read();
        if (identity != null) return identity;
      }
      final hash = widget.deviceHash;
      if (hash != null) {
        final device = await hash();
        if (device != null) {
          return TrialDeviceIdentity(primary: device, platform: _platformName);
        }
      }
    } on Object {
      // لا معرّف.
    }
    return null;
  }

  /// بصمات الجهاز، أو معرّف عشوائي محفوظ عليه حيث لا معرّف ثابت (المتصفح): يكفي للربط برمز ولسؤال الدليل.
  Future<TrialDeviceIdentity> _deviceOrLocalIdentity() async =>
      await _deviceIdentity() ??
      TrialDeviceIdentity(
        primary: await (await _contactStoreOf()).localId(),
        platform: _platformName,
      );

  /// هل يبدأ هذا الجهاز تجربة جديدة (ق2: لا في المتصفح)؟
  bool get _newTrialAllowed => widget.newTrialAllowed ?? !kIsWeb;

  /// ما يُرسل مع السؤال عن تجربة جارية: أعداد قاعدتها واسم مدرستها (واجهة المطوّر).
  TrialSnapshot? _snapshot;

  /// يسأل الدليل عن حساب تجربة هذا الجهاز ([start]: يبدؤه إن لم يجده). يرمي [DirectoryException] عند تعذّر الاتصال،
  /// ويعيد `null` حيث لا دليل أو لا يدعم الدليل ذلك.
  Future<TrialClaim?> _askDirectory({required bool start}) async {
    final claims = _claims;
    if (claims == null) return null;
    final identity = await _deviceOrLocalIdentity();
    final snapshot = _snapshot;
    return claims.claim(
      identity,
      start: start,
      schoolName: snapshot?.schoolName,
      stats: snapshot?.stats,
    );
  }

  /// حساب تجربة هذا الجهاز عند الدليل، أو `null` إن لم يُعرف (لا إنترنت، دليل بلا دالة التجارب، لا تجربة له): فالعجز عن
  /// السؤال لا يوقف تجربة جارية، ويُعاد السؤال كلما شُغّلت. [start] = `false` يسأل دون أن يبدأ تجربة.
  Future<TrialClaim?> _claimDevice({bool start = true}) async {
    try {
      final claim = await _askDirectory(start: start);
      if (claim == null || !claim.isTrial) return null;
      await _noteClaim(claim);
      return claim;
    } on Object {
      return null;
    }
  }

  /// ما يحفظه الجهاز من ردّ الدليل غير الوقت: الاسم والرقم معروفان عنده.
  Future<void> _noteClaim(TrialClaim claim) async {
    _link?.noteClaim(claim);
    if (claim.devices > 1) unawaited(_maybeStartTrialSync());
    if (claim.contactKnown) {
      await (await _contactStoreOf()).markKnownRemotely();
    }
  }

  /// اسم المنصة كما يحفظه الدليل لجهاز التجربة.
  static String get _platformName => kIsWeb
      ? 'web'
      : switch (defaultTargetPlatform) {
          TargetPlatform.iOS => 'ios',
          TargetPlatform.macOS => 'macos',
          final other => other.name,
        };

  /// تجربة جارية بدأت دون أن يعرف الدليل جهازها (دون إنترنت وقتها، أو أعيد تثبيت التطبيق): يُسجَّل الآن، وإن كان أقدم بدءاً
  /// فتُقبل به فتنتهي في موعدها الحقيقي.
  Future<void> _reclaimTrial(int epoch, AppRuntime runtime) async {
    _snapshot = await TrialSnapshot.read(runtime.db) ?? _snapshot;
    if (!mounted || epoch != _epoch) return;
    final claim = await _claimDevice();
    if (claim == null || !mounted || epoch != _epoch) return;
    await (await _trialStoreOf()).adopt(claim.startedAt!, days: claim.days);
    await _license?.refresh();
  }

  /// يهيّئ ناقل بيانات التجربة لمدرسة حقيقية جديدة على هذا الجهاز (تطبيق الإدارة في بناء غير مضمَّن).
  void _watchTrialTransfer(AppConfig config, AppRuntime runtime) {
    if (widget.app != AppIdentity.admin || _baked) return;
    _transfer = TrialTransferWatcher(
      auth: runtime.auth,
      coordinator: () => runtime.sync,
      attempt: () => _transferTrial(config, runtime),
    );
  }

  /// ينقل بيانات التجربة إلى المدرسة الحقيقية الجديدة (انظر [transferTrialToSchool]).
  Future<bool> _transferTrial(AppConfig config, AppRuntime runtime) async =>
      transferTrialToSchool(
        box: await _boxFor('trial_transfer_${widget.app.name}'),
        store: await _trialStoreOf(),
        licenses: _licenses,
        schoolUrl: config.supabaseUrl,
        importTrial: () => (widget.importTrial ?? _importTrial)(runtime),
      );

  Future<TrialTransferResult> _importTrial(AppRuntime runtime) async {
    final path = await AppRuntime.trialDatabasePath(widget.app);
    if (path == null) {
      return const TrialTransferResult(TrialTransferOutcome.nothingToTransfer);
    }
    // تجربة مربوطة بأجهزة أخرى: تُسحب آخر بياناتها قبل النقل، فتنتقل إلى المدرسة كل بيانات الحساب لا ما على هذا الجهاز وحده.
    final relay = _relay;
    if (relay != null) {
      await syncTrialDatabase(path, relay);
    }
    final result = await TrialTransfer.run(runtime.db, trialDatabasePath: path);
    // ما نُقل صار في قاعدة المدرسة وطابور إرسالها؛ نسخة التجربة القديمة لا حاجة لها.
    if (result.outcome != TrialTransferOutcome.schoolHasData) {
      await TrialTransfer.discard(path);
    }
    return result;
  }

  void _onLicense() {
    final blocked = _license?.snapshot.blocked ?? false;
    if (blocked != _blocked && mounted) setState(() => _blocked = blocked);
  }

  /// متابع التجربة (الإدارة في الوضع المحلي) أو ترخيص المدرسة المربوطة، أو `null` حيث لا قيد
  /// (بناء مضمَّن الإعداد، وبناء بلا دليل).
  Future<LicenseController?> _licenseFor(AppConfig? config) async {
    if (config == null) {
      if (widget.app != AppIdentity.admin) return null;
      return LicenseController.trial(
        trialStore: await _trialStoreOf(),
        app: widget.app,
        opener: widget.urlOpener,
        tick: widget.licenseTick,
      );
    }
    final service = _licenses;
    if (_baked || service == null) return null;
    return LicenseController.school(
      keeper: LicenseKeeper(
        service: service,
        box: await _boxFor('license_${widget.app.name}_${config.schoolKey}'),
        schoolUrl: config.supabaseUrl,
        // آخر ظهور هذا التطبيق للمدرسة عند الدليل (واجهة المطوّر).
        app: widget.app.name,
        clock: widget.clock,
      ),
      app: widget.app,
      schoolName: config.schoolName,
      opener: widget.urlOpener,
      tick: widget.licenseTick,
    );
  }

  /// الدليل المضمَّن وقت البناء، أو `null` في بناء التطوير.
  static SchoolDirectory? _environmentDirectory() {
    final config = DirectoryConfig.fromEnvironment();
    return config.isConfigured ? HttpSchoolDirectory(config) : null;
  }

  @override
  void dispose() {
    _link?.dispose();
    _epoch++;
    final runtime = _runtime;
    _runtime = null;
    _disposeLicense();
    if (runtime != null) unawaited(widget.stopRuntime(runtime));
    super.dispose();
  }

  Future<void> _boot() async {
    final epoch = ++_epoch;
    try {
      final store = _store ??=
          widget.store ?? await AppRuntime.pairingStore(widget.app);
      final baked = widget.bakedConfig ?? AppConfig.fromEnvironment();
      if (baked.isConfigured) {
        _baked = true;
        await _start(baked, epoch);
        return;
      }
      _baked = false;
      final saved = await store.load();
      if (saved != null) {
        _pairing = saved;
        await _start(saved.toConfig(), epoch);
        return;
      }
      if (widget.app == AppIdentity.admin) {
        var trial = await (await _trialStoreOf()).status();
        if (trial.phase == TrialPhase.active) {
          // تجربة جارية من إصدار لم يسأل الاسم والرقم: يُسألان مرة قبل المتابعة.
          if (await _needsContact()) {
            if (mounted && epoch == _epoch) {
              setState(() => _phase = _Phase.trialContact);
            }
            return;
          }
          await _start(null, epoch);
          return;
        }
        if (trial.phase == TrialPhase.ended) {
          // قد يكون المطوّر مدّد تجربة صاحبها: يُسأل الدليل قبل الحكم بانتهائها.
          final claim = await _claimDevice();
          if (claim != null) {
            final store = await _trialStoreOf();
            trial = await store.adopt(claim.startedAt!, days: claim.days);
          }
          if (trial.phase == TrialPhase.active) {
            if (await _needsContact()) {
              if (mounted && epoch == _epoch) {
                setState(() => _phase = _Phase.trialContact);
              }
              return;
            }
            await _start(null, epoch);
            return;
          }
          await _showTrialEnded(epoch);
          return;
        }
      }
      await _showEntry(epoch);
      if (widget.app == AppIdentity.admin) {
        unawaited(_adoptForgottenTrial(epoch));
      }
    } on Object {
      _fail(epoch);
    }
  }

  /// جهاز بلا ملف تجربة (أول تثبيت، أو أعيد تثبيته، أو فُرمت): يسأل الدليل بصمت دون أن يبدأ تجربة، فإن عرف جهازه أو عتاده
  /// تبنّى تجربته القديمة فيظهر «متابعة التجربة» أو «انتهت أيام التجربة» بدل «تجريب البرنامج».
  Future<void> _adoptForgottenTrial(int epoch) async {
    if (_claims == null) return;
    final store = await _trialStoreOf();
    if ((await store.status()).phase != TrialPhase.none) return;
    final claim = await _claimDevice(start: false);
    if (claim == null || !mounted || epoch != _epoch) return;
    final status = await store.adopt(claim.startedAt!, days: claim.days);
    if (!mounted || epoch != _epoch) return;
    setState(
      () => _trialOffer = status.phase == TrialPhase.active
          ? TrialOffer.resume
          : TrialOffer.ended,
    );
  }

  /// أول شاشة بلا مدرسة: دخول الإدارة بالهاتف، أو قائمة المدارس للأستاذ والتلميذ،
  /// أو الربط برمز المدرسة حين لا دليل. وفي الإدارة معها «تجريب البرنامج».
  Future<void> _showEntry(int epoch) async {
    if (widget.app == AppIdentity.admin) {
      final status = await (await _trialStoreOf()).status();
      _trialOffer = switch (status.phase) {
        TrialPhase.none => TrialOffer.start,
        TrialPhase.active => TrialOffer.resume,
        TrialPhase.ended => TrialOffer.ended,
      };
      _link?.hasTrial = status.phase != TrialPhase.none;
    }
    final directory = _directory;
    final unified =
        directory == null ||
        widget.app == AppIdentity.admin ||
        await _unifiedLogin(directory);
    if (!mounted || epoch != _epoch) return;
    setState(
      () => _phase = switch (directory) {
        null => _Phase.pairing,
        _ when unified => _Phase.directorySignIn,
        _ => _Phase.schoolPicker,
      },
    );
  }

  /// هل يعمل الدخول بلا قائمة؟ بلا جواب يُفترض أنه يعمل: شاشته تقول إن الاتصال تعذّر حين يُضغط «دخول».
  static Future<bool> _unifiedLogin(SchoolDirectory directory) async {
    try {
      return await directory.unifiedLogin().timeout(const Duration(seconds: 6));
    } on Object {
      return true;
    }
  }

  @override
  Future<String?> schoolCode() async {
    final pairing = _pairing;
    final directory = _directory;
    if (pairing == null || directory == null || _baked) return null;
    return directory.schoolCode(pairing.url);
  }

  void _fail(int epoch) {
    if (!mounted || epoch != _epoch) return;
    setState(() => _phase = _Phase.failed);
  }

  Future<void> _start(AppConfig? config, int epoch) async {
    _lastConfig = config;
    _hasLastConfig = true;
    if (mounted && epoch == _epoch) setState(() => _phase = _Phase.loading);
    final AppRuntime runtime;
    try {
      runtime = await widget.startRuntime(widget.app, config);
    } on Object catch (error, stack) {
      // في سجل التطبيق (وحدة تحكم المتصفح في نسخة الويب) لتشخيص سبب التعذّر.
      debugPrint('school-start-failed: ${withoutPrivateData(error)} \n$stack');
      _fail(epoch);
      return;
    }
    if (!mounted || epoch != _epoch) {
      await widget.stopRuntime(runtime);
      return;
    }
    // التجربة أو الترخيص: يُقرأ المحفوظ قبل أن يظهر التطبيق، فلا يعمل ما انتهى أجله لحظة.
    final license = await _licenseFor(config);
    try {
      await license?.start();
    } on Object {
      // لا يُحجب أحد بسبب عجز عن معرفة ترخيصه.
    }
    if (!mounted || epoch != _epoch) {
      license?.dispose();
      await widget.stopRuntime(runtime);
      return;
    }
    _disposeLicense();
    _license = license?..addListener(_onLicense);
    _blocked = license?.snapshot.blocked ?? false;
    if (config == null) {
      // تجربة جارية: يعرف الدليل جهازها فلا تتجدد بإعادة التثبيت، ويصله اسم صاحبها ورقمه إن لم يصلاه.
      unawaited(_reclaimTrial(epoch, runtime));
      unawaited(_sendContact());
    } else {
      _watchTrialTransfer(config, runtime);
    }
    // الدخول التلقائي ببيانات كتبها المستخدم قبل أن تُعرف مدرسته.
    final pending = _pendingLogin;
    _pendingLogin = null;
    _loginError = null;
    if (pending != null) {
      try {
        await runtime.auth.signIn(
          email: pending.login,
          password: pending.password,
          opened: pending.opened,
        );
      } on AuthFailureException catch (e) {
        _loginError = e.message;
      } on Object {
        _loginError = tr(
          'تعذّر تسجيل الدخول، تحقق من الإنترنت ثم أعد المحاولة',
        );
      }
      if (!mounted || epoch != _epoch) {
        await widget.stopRuntime(runtime);
        return;
      }
    }
    setState(() {
      _runtime = runtime;
      _phase = _Phase.running;
    });
    if (config == null) unawaited(_maybeStartTrialSync());
  }

  Future<void> _pair(SchoolPairing pairing) async {
    final epoch = ++_epoch;
    await _store!.save(pairing);
    _pairing = pairing;
    await _start(pairing.toConfig(), epoch);
  }

  /// عُرفت المدرسة من الاسم (أو الهاتف)، فيُربط الجهاز بها ويدخل المستخدم بما كتبه دون أن يكتبه مرة ثانية.
  Future<void> _directorySignIn(
    DirectorySchool school,
    String login,
    String password,
    OpenedSession? opened,
  ) async {
    final epoch = ++_epoch;
    final pairing = school.toPairing();
    await _store!.save(pairing);
    _pairing = pairing;
    _pendingLogin = (login: login, password: password, opened: opened);
    await _start(pairing.toConfig(), epoch);
  }

  /// «تجريب البرنامج»: تبدأ التجربة المحلية (مرة واحدة على الجهاز) أو تُتابَع، وإن انتهت فشاشة انتهائها.
  ///
  /// بدء تجربة جديدة يلزمه جواب الدليل حين يكون مضمَّناً (ق2)، وإلا يكفي قطع الإنترنت لتجربة ثانية بعد الفورمات؛ ولا يبدأ
  /// المتصفح تجربة جديدة. يرمي [TrialStartRefused] برسالة تعرضها شاشة الدخول.
  Future<TrialStatus> _beginTrial() async {
    final store = await _trialStoreOf();
    final fresh = (await store.status()).phase == TrialPhase.none;
    TrialClaim? claim;
    if (fresh) {
      if (!_newTrialAllowed && _claims != null) {
        throw TrialStartRefused(
          tr(
            'التجربة الجديدة متاحة في تطبيق Android أو Windows. إن كنت تجرّب على جهاز آخر فاربط هذا المتصفح بتجربتك: «ربط تجربة الجهاز» ← «إدخال رمز».',
          ),
        );
      }
      if (_claims != null) {
        try {
          claim = await _askDirectory(start: true);
        } on DirectoryException catch (e) {
          throw TrialStartRefused(
            e.failure == DirectoryFailure.rateLimited
                ? e.message
                : _trialNeedsInternet,
          );
        } on Object {
          throw TrialStartRefused(_trialNeedsInternet);
        }
        if (claim != null && claim.isTrial) {
          await _noteClaim(claim);
        } else {
          claim = null;
        }
      }
    } else {
      // الدليل يعرف إن جُرِّب البرنامج على هذا الجهاز من قبل (ولو أعيد تثبيته) فيرجع بوقت أول بدء.
      claim = await _claimDevice();
    }
    var status = await store.start(
      firstStart: claim?.startedAt,
      days: claim?.days,
    );
    // تجربة جارية أو منتهية قد غيّر المطوّر مدتها: يطبّقها الجهاز الآن.
    if (claim != null) {
      status = await store.adopt(claim.startedAt!, days: claim.days);
    }
    return status;
  }

  /// يبدأ التجربة أو يتابعها ([_beginTrial]) ثم يدخلها، أو شاشة انتهائها، أو يسأل الاسم والرقم أولاً.
  Future<void> _startTrial() async {
    final epoch = ++_epoch;
    final status = await _beginTrial();
    if (!mounted || epoch != _epoch) return;
    if (status.phase == TrialPhase.ended) {
      await _showTrialEnded(epoch);
      return;
    }
    if (await _needsContact()) {
      if (mounted && epoch == _epoch) {
        setState(() => _phase = _Phase.trialContact);
      }
      return;
    }
    _pairing = null;
    await _start(null, epoch);
  }

  static String get _trialNeedsInternet => tr(
    'يلزم اتصال بالإنترنت لبدء التجربة أول مرة. أعد المحاولة بعد الاتصال.',
  );

  Future<void> _retry() async {
    if (!_hasLastConfig) {
      unawaited(_boot());
      return;
    }
    await _start(_lastConfig, ++_epoch);
  }

  @override
  Future<void> leaveSchool() async {
    final epoch = ++_epoch;
    final old = _runtime;
    final synced = _stopTrialSync();
    _disposeLicense();
    setState(() {
      _runtime = null;
      _pairing = null;
      _phase = _Phase.loading;
    });
    // الإطار التالي يفكّ شجرة التطبيق قبل إغلاق قاعدته، فلا تقرأ شاشة منها.
    await WidgetsBinding.instance.endOfFrame;
    // جولة مزامنة جارية تنتهي قبل إغلاق القاعدة، ولا تُنتظر شبكة معلّقة.
    await synced.timeout(const Duration(seconds: 5), onTimeout: () {});
    if (old != null) await widget.stopRuntime(old);
    await _store?.clear();
    _hasLastConfig = false;
    _pendingLogin = null;
    _loginError = null;
    await _showEntry(epoch);
  }

  @override
  Future<void> factoryReset() async {
    final epoch = ++_epoch;
    final old = _runtime;
    final synced = _stopTrialSync();
    _disposeLicense();
    setState(() {
      _runtime = null;
      _pairing = null;
      _phase = _Phase.loading;
    });
    // الإطار التالي يفكّ شجرة التطبيق قبل إغلاق قاعدته، فلا تقرأ شاشة منها.
    await WidgetsBinding.instance.endOfFrame;
    // جولة مزامنة جارية تنتهي قبل إغلاق القاعدة، ولا تُنتظر شبكة معلّقة.
    await synced.timeout(const Duration(seconds: 5), onTimeout: () {});
    if (old != null) {
      // الخروج من الحساب إن أمكن (دون إنترنت تُمحى الجلسة المحلية فقط)، ثم إغلاق القاعدة.
      try {
        await old.auth.signOut().timeout(const Duration(seconds: 5));
      } on Object {
        // لا يمنع المسح.
      }
      if (kIsWeb) {
        try {
          await eraseDeviceDatabase(old.db);
        } on Object {
          // قاعدة تالفة: يبقى حذفها كاملة أدناه.
        }
      }
      await widget.stopRuntime(old);
    }
    Object? failure;
    try {
      await widget.wipeData(widget.app);
    } on Object catch (e) {
      failure = e;
    }
    // ملف الربط يُمسح دائماً (ولو تعذّر مسح غيره) فلا يعود الجهاز إلى مدرسة قديمة.
    await _store?.clear();
    _hasLastConfig = false;
    _pendingLogin = null;
    _loginError = null;
    if (failure != null) {
      _fail(epoch);
      return;
    }
    // الإقلاع من جديد: بناء مضمَّن الإعداد يبدأ على مدرسته، وغيره يعرض أول شاشة.
    if (mounted && epoch == _epoch) unawaited(_boot());
  }

  /// تغيير اللغة يعيد بناء التطبيق كله بنصوصها واتجاهها، ويبقى الاتصال بالمدرسة.
  @override
  Widget build(BuildContext context) => ValueListenableBuilder<AppLanguage>(
    valueListenable: AppLanguage.notifier,
    builder: (context, language, _) {
      final link = _link;
      final app = _buildApp(context);
      return KeyedSubtree(
        key: ValueKey(language),
        child: link == null
            ? app
            : TrialLinkScope(controller: link, child: app),
      );
    },
  );

  Widget _buildApp(BuildContext context) {
    final runtime = _runtime;
    final license = _license;
    if (_phase == _Phase.running &&
        runtime != null &&
        _blocked &&
        license != null) {
      // موقوف: تجربة انتهت أو عربون انتهى شهره. القاعدة المحلية باقية كما هي.
      return ClayApp(
        app: widget.app,
        footer: kIsWeb ? const PwaInstallOverlay() : null,
        home: license.trialStore != null
            ? TrialEndedScreen(
                app: widget.app,
                opener: widget.urlOpener,
                onSignIn: leaveSchool,
              )
            : LicenseExpiredScreen(
                app: widget.app,
                schoolName: license.schoolName.isEmpty
                    ? tr('المدرسة')
                    : license.schoolName,
                opener: widget.urlOpener,
                onRecheck: license.refresh,
              ),
      );
    }
    if (_phase == _Phase.running && runtime != null) {
      Widget app = SchoolApp(
        tabs: widget.tabs,
        pages: widget.pages,
        appOverlay: widget.appOverlay,
      );
      final wrap = widget.wrapApp;
      if (wrap != null) app = wrap(app);
      if (license != null) app = LicenseScope(controller: license, child: app);
      return _SchoolConnectionScope(
        connection: this,
        pairing: _pairing,
        child: ProviderScope(
          key: ObjectKey(runtime),
          observers: kIsWeb ? const [WebFailureObserver()] : null,
          overrides: [
            runtimeProvider.overrideWithValue(runtime),
            initialLoginErrorProvider.overrideWithValue(_loginError),
            if (license != null)
              schoolFeatureSwitchesProvider.overrideWith((ref) {
                void changed() => ref.invalidateSelf();
                license.addListener(changed);
                ref.onDispose(() => license.removeListener(changed));
                return license.features;
              }),
            if (widget.app == AppIdentity.admin)
              helpOwnerProvider.overrideWithValue(_helpOwner),
            if (widget.cameraFactory != null)
              qrCameraFactoryProvider.overrideWithValue(widget.cameraFactory),
            ...widget.overrides,
          ],
          child: UndoActionScope(
            writer: runtime.writer,
            enabled: widget.app == AppIdentity.admin,
            child: app,
          ),
        ),
      );
    }
    // قبل الاتصال بالمدرسة (الربط ودليل المدارس واختيار المدرسة): بطاقة التثبيت على الشاشة الرئيسية في نسخة الويب.
    return ClayApp(
      app: widget.app,
      footer: kIsWeb ? const PwaInstallOverlay() : null,
      home: switch (_phase) {
        _Phase.pairing => PairingScreen(
          app: widget.app,
          onPair: _pair,
          trialOffer: widget.app == AppIdentity.admin ? _trialOffer : null,
          onTrial: widget.app == AppIdentity.admin ? _startTrial : null,
          cameraFactory: widget.cameraFactory,
          header: _link == null
              ? null
              : const TrialConvertedNotice(withButton: false),
          trialLink: _link == null ? null : const TrialLinkEntry(),
        ),
        _Phase.directorySignIn => DirectorySignInScreen(
          app: widget.app,
          directory: _directory!,
          passwordCheck: widget.passwordCheck,
          cameraFactory: widget.cameraFactory,
          onSignIn: _directorySignIn,
          onPick: _pair,
          trialOffer: _trialOffer,
          onTrial: widget.app == AppIdentity.admin ? _startTrial : null,
          header: _link == null
              ? null
              : const TrialConvertedNotice(withButton: false),
          trialLink: _link == null ? null : const TrialLinkEntry(),
        ),
        _Phase.schoolPicker => SchoolPickerScreen(
          app: widget.app,
          directory: _directory!,
          onPick: (school) => _pair(school.toPairing()),
        ),
        _Phase.trialContact => TrialContactScreen(
          app: widget.app,
          onSubmit: _submitTrialContact,
          onBack: () => _showEntry(++_epoch),
        ),
        _Phase.trialEnded => TrialEndedScreen(
          app: widget.app,
          opener: widget.urlOpener,
          onSignIn: () => _showEntry(++_epoch),
          onContact: _endedNeedsContact ? _saveContact : null,
        ),
        _Phase.failed => _StartFailureScreen(
          app: widget.app,
          onRetry: _retry,
          onChangeSchool: _baked ? null : leaveSchool,
          onReset: factoryReset,
          usesDirectory: usesDirectory,
        ),
        _ => _BootSplash(app: widget.app),
      },
    );
  }
}

class _SchoolConnectionScope extends InheritedWidget {
  const _SchoolConnectionScope({
    required this.connection,
    required this.pairing,
    required super.child,
  });

  final SchoolConnection connection;
  final SchoolPairing? pairing;

  @override
  bool updateShouldNotify(_SchoolConnectionScope oldWidget) =>
      oldWidget.pairing != pairing ||
      !identical(oldWidget.connection, connection);
}

/// شاشة انتظار أثناء تحديد المدرسة وتشغيل التطبيق.
class _BootSplash extends StatelessWidget {
  const _BootSplash({required this.app});

  final AppIdentity app;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Scaffold(
      body: Center(
        child: Semantics(
          label: tr('جارٍ تشغيل {0}', [app.displayName]),
          child: SizedBox.square(
            dimension: 32,
            child: CircularProgressIndicator(strokeWidth: 3, color: p.accent),
          ),
        ),
      ),
    );
  }
}

/// تعذّر تشغيل التطبيق على المدرسة المحددة.
class _StartFailureScreen extends StatelessWidget {
  const _StartFailureScreen({
    required this.app,
    required this.onRetry,
    required this.onChangeSchool,
    required this.onReset,
    required this.usesDirectory,
  });

  final AppIdentity app;
  final Future<void> Function() onRetry;
  final Future<void> Function()? onChangeSchool;
  final Future<void> Function() onReset;
  final bool usesDirectory;

  @override
  Widget build(BuildContext context) {
    return AuthScaffold(
      app: app,
      title: tr('تعذّر تشغيل التطبيق'),
      subtitle: usesDirectory
          ? tr(
              'تحقق من اتصال الإنترنت ثم أعد المحاولة. إن تكرر الخطأ فجرّب تغيير المدرسة.',
            )
          : tr(
              'تحقق من اتصال الإنترنت ثم أعد المحاولة. إن تكرر الخطأ فقد يكون رمز الربط قديماً أو تالفاً.',
            ),
      children: [
        ClayButton(
          label: tr('إعادة المحاولة'),
          icon: ClayIcons.check,
          expand: true,
          onPressed: onRetry,
        ),
        if (onChangeSchool != null) ...[
          const SizedBox(height: ClaySpacing.md),
          ClayButton(
            label: tr('تغيير المدرسة'),
            kind: ClayButtonKind.secondary,
            expand: true,
            onPressed: onChangeSchool,
          ),
        ],
        // قاعدة محلية تالفة أو قديمة هي من أكثر أسباب العطل، ومسحها يعيد التطبيق كأول تشغيل.
        const SizedBox(height: ClaySpacing.md),
        TextButton(
          onPressed: () async {
            if (await confirmDeviceReset(context)) await onReset();
          },
          child: Text(tr('مسح بيانات هذا الجهاز')),
        ),
      ],
    );
  }
}
