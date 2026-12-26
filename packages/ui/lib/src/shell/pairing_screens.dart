import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:school_core/school_core.dart';

import '../clay/clay_button.dart';
import '../clay/clay_icons.dart';
import '../clay/clay_inputs.dart';
import '../clay/clay_navigation.dart';
import '../clay/clay_overlays.dart';
import '../clay/clay_qr.dart';
import '../theme/clay_theme.dart';
import '../theme/clay_tokens.dart';
import 'auth_scaffold.dart';
import 'license_gate.dart';
import 'providers.dart';
import 'qr_scanning.dart';
import 'school_bootstrap.dart';

/// شاشة ربط جهاز بمدرسة: يُلصق رمز الربط الذي سلّمته الإدارة أو يُمسح بالكاميرا.
///
/// تظهر قبل أي اتصال بخادم، فلا تعتمد على وقت تشغيل التطبيق.
class PairingScreen extends StatefulWidget {
  const PairingScreen({
    required this.app,
    required this.onPair,
    this.trialOffer,
    this.onTrial,
    this.cameraFactory,
    this.header,
    this.trialLink,
    super.key,
  });

  final AppIdentity app;

  /// يُستدعى بالربط الصحيح؛ ما يرميه يظهر خطأً على الشاشة.
  final Future<void> Function(SchoolPairing pairing) onPair;

  /// «تجريب البرنامج» (تطبيق الإدارة)؛ `null` يخفي الزر.
  final TrialOffer? trialOffer;
  final Future<void> Function()? onTrial;

  /// كاميرا المسح؛ `null` يخفي زر المسح (Windows).
  final QrCodeSource Function()? cameraFactory;

  /// فوق الحقول (بطاقة «مدرستك جاهزة»).
  final Widget? header;

  /// تحت «تجريب البرنامج» («ربط تجربة الجهاز»).
  final Widget? trialLink;

  @override
  State<PairingScreen> createState() => _PairingScreenState();
}

class _PairingScreenState extends State<PairingScreen> {
  final _code = TextEditingController();
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    final SchoolPairing pairing;
    try {
      pairing = SchoolPairing.parse(_code.text);
    } on PairingException catch (e) {
      setState(() => _error = e.message);
      return;
    }
    await _connect(pairing);
  }

  Future<void> _connect(SchoolPairing pairing) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.onPair(pairing);
    } on Object {
      if (mounted) setState(() => _error = _connectFailure);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text ?? '';
    if (!mounted) return;
    if (text.trim().isEmpty) {
      setState(() => _error = PairingFailure.empty.message);
      return;
    }
    _code.text = text.trim();
    await _submit();
  }

  Future<void> _scan() async {
    final factory = widget.cameraFactory;
    if (factory == null || _busy) return;
    final pairing = await Navigator.of(context).push<SchoolPairing>(
      MaterialPageRoute(
        builder: (_) => PairingScannerScreen(source: factory()),
      ),
    );
    if (pairing != null && mounted) await _connect(pairing);
  }

  Future<void> _trial() async {
    final action = widget.onTrial;
    if (action == null || _busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } on TrialStartRefused catch (e) {
      if (mounted) setState(() => _error = e.message);
    } on Object {
      if (mounted) setState(() => _error = _connectFailure);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  static final _connectFailure = tr(
    'تعذّر تشغيل التطبيق على هذه المدرسة، تحقق من الإنترنت ثم أعد المحاولة',
  );

  @override
  Widget build(BuildContext context) {
    return AuthScaffold(
      app: widget.app,
      title: tr('ربط التطبيق بمدرستك'),
      subtitle: tr(
        'الصق رمز الربط الذي سلّمته لك إدارة المدرسة، أو امسح رمز QR الخاص بها. تُربط هذه الخطوة مرة واحدة فقط.',
      ),
      children: [
        ?widget.header,
        ClayTextField(
          controller: _code,
          label: tr('رمز الربط'),
          hint: 'SCH1.…',
          error: _error,
          textDirection: TextDirection.ltr,
          keyboardType: TextInputType.multiline,
          maxLines: 3,
          onChanged: (_) {
            if (_error != null) setState(() => _error = null);
          },
        ),
        const SizedBox(height: ClaySpacing.lg),
        ClayButton(
          label: tr('ربط'),
          expand: true,
          loading: _busy,
          onPressed: _submit,
        ),
        const SizedBox(height: ClaySpacing.md),
        ClayButton(
          label: tr('لصق الرمز من الحافظة'),
          icon: ClayIcons.share,
          kind: ClayButtonKind.secondary,
          expand: true,
          onPressed: _busy ? null : _paste,
        ),
        if (widget.cameraFactory != null) ...[
          const SizedBox(height: ClaySpacing.md),
          ClayButton(
            label: tr('مسح رمز QR'),
            icon: ClayIcons.scan,
            kind: ClayButtonKind.secondary,
            expand: true,
            onPressed: _busy ? null : _scan,
          ),
        ],
        if (widget.onTrial != null && widget.trialOffer != null) ...[
          const SizedBox(height: ClaySpacing.xl),
          TrialEntry(offer: widget.trialOffer!, busy: _busy, onStart: _trial),
        ],
        if (widget.onTrial != null) ?widget.trialLink,
      ],
    );
  }
}

/// مسح رمز ربط بالكاميرا: يُعيد أول رمز مدرسة صالح ويتجاهل غيره.
class PairingScannerScreen extends StatefulWidget {
  const PairingScannerScreen({required this.source, super.key});

  final QrCodeSource source;

  @override
  State<PairingScannerScreen> createState() => _PairingScannerScreenState();
}

class _PairingScannerScreenState extends State<PairingScannerScreen> {
  StreamSubscription<String>? _subscription;
  String? _hint;
  bool _done = false;

  @override
  void initState() {
    super.initState();
    _subscription = widget.source.codes.listen(_onCode);
    unawaited(widget.source.start().catchError((Object _) {}));
  }

  void _onCode(String raw) {
    if (_done) return;
    try {
      final pairing = SchoolPairing.parse(raw);
      _done = true;
      Navigator.of(context).pop(pairing);
    } on PairingException catch (e) {
      if (mounted) setState(() => _hint = e.message);
    }
  }

  @override
  void dispose() {
    unawaited(_subscription?.cancel());
    unawaited(widget.source.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final text = Theme.of(context).textTheme;
    return Scaffold(
      appBar: ClayAppBar(title: tr('امسح رمز المدرسة'), showBack: true),
      body: Column(
        children: [
          Expanded(child: widget.source.buildPreview(context)),
          Padding(
            padding: const EdgeInsets.all(ClaySpacing.lg),
            child: Semantics(
              liveRegion: true,
              child: Text(
                _hint ??
                    tr('وجّه الكاميرا إلى رمز QR الذي تعرضه إدارة المدرسة'),
                textAlign: TextAlign.center,
                style: text.bodyMedium!.copyWith(
                  color: _hint == null ? p.textMuted : p.status.danger,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// حوار رمز ربط المدرسة (QR والنص) لتُربط به أجهزة أخرى.
///
/// مع دليل المدارس يظهر فوقه [schoolCode]، الرمز القصير الذي يُكتب باليد.
Future<void> showPairingCode(
  BuildContext context,
  SchoolPairing pairing, {
  String? schoolCode,
}) {
  return showClayDialog<void>(
    context,
    title: schoolCode == null ? tr('رمز ربط الأجهزة') : tr('رمز المدرسة'),
    content: _PairingCodeView(pairing: pairing, schoolCode: schoolCode),
  );
}

class _PairingCodeView extends StatelessWidget {
  const _PairingCodeView({required this.pairing, this.schoolCode});

  final SchoolPairing pairing;
  final String? schoolCode;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final text = Theme.of(context).textTheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (schoolCode case final code?) ...[
          SelectableText(
            code,
            key: const Key('school-code-value'),
            textAlign: TextAlign.center,
            textDirection: TextDirection.ltr,
            style: text.headlineMedium!.copyWith(letterSpacing: 6),
          ),
          const SizedBox(height: ClaySpacing.sm),
        ],
        Text(
          schoolCode == null
              ? tr(
                  'يمسحه الأساتذة والأولياء من تطبيقاتهم عند أول فتح، أو يُرسَل لهم نصّه. لا يكشف كلمات سر ولا بيانات، لكن لا تنشره خارج مدرستك.',
                )
              : tr(
                  'أعطه للزائر، ولمن طلب منه التطبيق رمز المدرسة عند الدخول: يكتبه أو يمسح QR. غيرهما يدخل باسمه وكلمة سره وحدهما.',
                ),
          textAlign: TextAlign.center,
          style: text.bodySmall!.copyWith(color: p.textMuted),
        ),
        const SizedBox(height: ClaySpacing.md),
        Center(
          child: ClayQrCode(
            data: pairing.code,
            size: 240,
            semanticLabel: tr('رمز QR لربط الأجهزة بالمدرسة'),
          ),
        ),
        const SizedBox(height: ClaySpacing.md),
        ClayButton(
          label: tr('نسخ الرمز'),
          icon: ClayIcons.share,
          kind: ClayButtonKind.secondary,
          expand: true,
          onPressed: () async {
            await Clipboard.setData(
              ClipboardData(text: schoolCode ?? pairing.code),
            );
            if (context.mounted) {
              ScaffoldMessenger.of(context)
                  .showSnackBar(SnackBar(content: Text(tr('نُسخ رمز الربط'))));
            }
          },
        ),
        const SizedBox(height: ClaySpacing.sm),
        ClayButton(
          label: tr('إغلاق'),
          kind: ClayButtonKind.secondary,
          expand: true,
          onPressed: () => Navigator.of(context).pop(),
        ),
      ],
    );
  }
}

/// قسم «المدرسة» في «حسابي»: رمز ربط الأجهزة (الإدارة) وتغيير المدرسة.
///
/// لا يظهر خارج [SchoolBootstrap] (اختبارات الشاشات) ولا في بناء مضمَّن الإعداد.
class SchoolConnectionSection extends ConsumerWidget {
  const SchoolConnectionSection({super.key});

  Future<void> _showCode(
    BuildContext context,
    SchoolConnection connection,
    SchoolPairing pairing,
  ) async {
    String? code;
    if (connection.usesDirectory) {
      final messenger = ScaffoldMessenger.of(context);
      try {
        code = await connection.schoolCode();
      } on DirectoryException catch (e) {
        messenger.showSnackBar(SnackBar(content: Text(e.message)));
        return;
      }
    }
    if (context.mounted) {
      await showPairingCode(context, pairing, schoolCode: code);
    }
  }

  Future<void> _changeSchool(
    BuildContext context,
    WidgetRef ref,
    SchoolConnection connection,
  ) async {
    final admin = ref.read(runtimeProvider).app == AppIdentity.admin;
    final leaving = admin
        ? tr('سيخرج هذا الجهاز من الحساب، ثم تدخل من جديد باسمك أو برقم هاتفك.')
        : tr('سيخرج هذا الجهاز من الحساب، ثم تدخل من جديد باسمك وكلمة سرك.');
    final ok = await showClayConfirm(
      context,
      title: connection.pairing == null
          ? tr('ربط بمدرسة')
          : tr('تغيير المدرسة'),
      message: [
        connection.usesDirectory
            ? leaving
            : tr('سيخرج هذا الجهاز من الحساب ويطلب رمز ربط مدرسة.'),
        // جهاز الإدارة يتناوب عليه عمّال المدرسة فتبقى بياناته؛ وجهاز الأستاذ والتلميذ تُمسح منه عند الخروج.
        admin
            ? tr(
                'بيانات المدرسة الحالية تبقى على الجهاز ولا يراها غير حسابات مدرستها، وتعود كما كانت إن دخلت إليها من جديد.',
              )
            : tr(
                'بيانات حسابك تُمسح من هذا الجهاز عند الخروج، وتعود كلها من المدرسة إن دخلت إليها من جديد.',
              ),
      ].join(' '),
      confirmLabel: tr('متابعة'),
      danger: true,
    );
    if (!ok) return;
    // يُلغى تسجيل الجهاز لإشعارات المدرسة قبل مغادرتها.
    await ref.read(pushNotificationsProvider).signOut();
    await connection.leaveSchool();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final connection = SchoolBootstrap.connectionOf(context);
    if (connection == null) return const SizedBox.shrink();
    final pairing = connection.pairing;
    final app = ref.watch(runtimeProvider.select((r) => r.app));
    final schoolName = ref.watch(schoolNameProvider).value ?? '';
    final showCode = app == AppIdentity.admin && pairing != null;
    if (!showCode && !connection.canChangeSchool) {
      return const SizedBox.shrink();
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (showCode) ...[
          ClayButton(
            // مع دليل المدارس يدخل الناس بأسمائهم، والرمز لمن يحتاجه منهم.
            label: connection.usesDirectory
                ? tr('رمز المدرسة')
                : tr('رمز ربط الأجهزة الأخرى'),
            icon: ClayIcons.qr,
            kind: ClayButtonKind.secondary,
            expand: true,
            onPressed: () => _showCode(
              context,
              connection,
              pairing.name.isEmpty && schoolName.isNotEmpty
                  ? SchoolPairing(
                      url: pairing.url,
                      key: pairing.key,
                      name: schoolName,
                    )
                  : pairing,
            ),
          ),
          const SizedBox(height: ClaySpacing.md),
        ],
        if (connection.canChangeSchool) ...[
          ClayButton(
            label: pairing == null ? tr('ربط بمدرسة') : tr('تغيير المدرسة'),
            icon: ClayIcons.settings,
            kind: ClayButtonKind.secondary,
            expand: true,
            onPressed: () => _changeSchool(context, ref, connection),
          ),
          const SizedBox(height: ClaySpacing.md),
        ],
      ],
    );
  }
}
