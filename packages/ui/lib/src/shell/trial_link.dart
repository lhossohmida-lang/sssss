import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:school_core/school_core.dart';

import '../clay/clay_button.dart';
import '../clay/clay_container.dart';
import '../clay/clay_icons.dart';
import '../clay/clay_inputs.dart';
import '../clay/clay_overlays.dart';
import '../theme/clay_theme.dart';
import '../theme/clay_tokens.dart';
import 'license_gate.dart';

/// ربط تجارب عدة أجهزة بحساب تجربة واحد (الأقدم) برمز من 6 أرقام (§4 من الخطة): ما يحتاجه كل ما في هذا الملف من الجذر.
///
/// يوفّره [SchoolBootstrap] في تطبيق الإدارة حين يكون الدليل مضمَّناً.
class TrialLinkController extends ChangeNotifier {
  TrialLinkController({
    required this.service,
    required this.identity,
    required this.onLinked,
    required this.refreshClaim,
    required this.promptBox,
    this.canCreate = true,
    this.ensureTrial,
    this.afterCreate,
    this.openSchoolSignIn,
    this.pollEvery = const Duration(seconds: 6),
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final TrialLinkService service;

  /// بصمات هذا الجهاز (أو معرّفه المحفوظ في المتصفح).
  final Future<TrialDeviceIdentity> Function() identity;

  /// رُبط هذا الجهاز برمز: يتبنّى الحساب ويقرّر وجهته (تجربة، منتهية، مدرسة جاهزة).
  final Future<void> Function(TrialClaim claim) onLinked;

  /// استُعمل رمز أنشأه هذا الجهاز: يسأل الدليل من جديد فيتبنّى الحساب الأقدم.
  final Future<void> Function() refreshClaim;

  /// صندوق «لا تُظهرها ثانية» وآخر يوم ظهرت فيه دعوة الربط.
  final Future<JsonBox> Function() promptBox;

  /// يُنشئ هذا الجهاز رمزاً؟ لا في المتصفح (لا يبدأ تجربة)، فيكفيه «إدخال رمز».
  final bool canCreate;

  /// من شاشة الدخول: يبدأ التجربة على هذا الجهاز إن لم تبدأ (بشروط البدء المعتادة) قبل إنشاء الرمز. يرمي
  /// [TrialStartRefused] برسالة. `null` داخل التجربة.
  final Future<void> Function()? ensureTrial;

  /// من شاشة الدخول: بعد إغلاق حوار الرمز يدخل الجهاز تجربته.
  final Future<void> Function()? afterCreate;

  /// «الدخول إلى مدرستي» من داخل التجربة أو شاشة انتهائها: يعرض دخول الدليل.
  final Future<void> Function()? openSchoolSignIn;

  /// كل كم يُسأل الدليل هل استُعمل الرمز.
  final Duration pollEvery;

  final DateTime Function() _clock;

  int _devices = 1;
  TrialConversion? _converted;
  bool _hasTrial = false;

  /// عدد أجهزة حساب التجربة كما أعاده الدليل آخر مرة.
  int get devices => _devices;

  /// المدرسة الحقيقية التي حُوِّل إليها الحساب (§4.5)، أو `null`.
  TrialConversion? get converted => _converted;

  /// هل لهذا الجهاز تجربة (جارية أو منتهية)؟ وإلا يسأل «إنشاء رمز» عن بدئها أولاً.
  bool get hasTrial => _hasTrial;

  set hasTrial(bool value) {
    if (value == _hasTrial) return;
    _hasTrial = value;
    notifyListeners();
  }

  /// يحفظ ما أعاده الدليل عن الحساب.
  void noteClaim(TrialClaim claim) {
    if (!claim.isTrial) return;
    final devices = claim.devices < 1 ? 1 : claim.devices;
    final converted = claim.converted;
    final changed =
        devices != _devices ||
        converted?.school != _converted?.school ||
        converted?.phoneHint != _converted?.phoneHint ||
        !_hasTrial;
    _devices = devices;
    _converted = converted;
    _hasTrial = true;
    if (changed) notifyListeners();
  }

  Future<TrialLinkCode> create() async =>
      service.create((await identity()).primary);

  Future<TrialLinkStatus> status() async =>
      service.status((await identity()).primary);

  /// يستعمل رمزاً كتبه المستخدم؛ عند النجاح يتبنّى الجهاز الحساب ([onLinked]).
  Future<TrialLinkOutcome> redeem(String code) async {
    final TrialLinkOutcome outcome;
    try {
      outcome = await service.redeem(await identity(), code);
    } on TrialLinkException catch (e) {
      return TrialLinkOutcome.failed(e.failure);
    } on Object {
      return const TrialLinkOutcome.failed(TrialLinkFailure.offline);
    }
    final claim = outcome.claim;
    if (claim != null) {
      noteClaim(claim);
      await onLinked(claim);
    }
    return outcome;
  }

  static String _today(DateTime now) =>
      '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';

  /// تظهر دعوة الربط مرة في اليوم على الأكثر ما دام للحساب جهاز واحد ولم يُختر «لا تُظهرها ثانية».
  Future<bool> shouldPrompt() async {
    if (!canCreate || _devices > 1 || _converted != null) return false;
    try {
      final saved = await (await promptBox()).read();
      if (saved?['never'] == true) return false;
      return saved?['day'] != _today(_clock());
    } on Object {
      return false;
    }
  }

  /// ظهرت الدعوة اليوم ([never]: «لا تُظهرها ثانية»).
  Future<void> markPrompted({bool never = false}) async {
    try {
      final box = await promptBox();
      final saved = await box.read() ?? const {};
      await box.write({
        ...saved,
        'v': 1,
        'day': _today(_clock()),
        if (never) 'never': true,
      });
    } on Object {
      // تظهر غداً.
    }
  }
}

/// يوفّر [TrialLinkController] لما تحته (شاشات الدخول والتطبيق في التجربة).
class TrialLinkScope extends InheritedNotifier<TrialLinkController> {
  const TrialLinkScope({
    required TrialLinkController controller,
    required super.child,
    super.key,
  }) : super(notifier: controller);

  static TrialLinkController? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<TrialLinkScope>()?.notifier;
}

/// الرمز بخط كبير وعدّه التنازلي، ويسأل الدليل كل بضع ثوانٍ هل استُعمل.
class TrialLinkCodeDialog extends StatefulWidget {
  const TrialLinkCodeDialog({required this.controller, super.key});

  final TrialLinkController controller;

  @override
  State<TrialLinkCodeDialog> createState() => _TrialLinkCodeDialogState();
}

class _TrialLinkCodeDialogState extends State<TrialLinkCodeDialog> {
  TrialLinkCode? _code;
  String? _error;
  Duration _left = Duration.zero;
  DateTime? _deadline;
  Timer? _tick;
  Timer? _poll;
  bool _checking = false;
  String? _linkedLabel;
  bool _linked = false;

  TrialLinkController get _c => widget.controller;

  @override
  void initState() {
    super.initState();
    unawaited(_create());
  }

  Future<void> _create() async {
    setState(() {
      _error = null;
      _code = null;
      _linked = false;
    });
    try {
      final code = await _c.create();
      if (!mounted) return;
      _deadline = DateTime.now().add(code.validFor);
      setState(() {
        _code = code;
        _left = code.validFor;
      });
      _tick?.cancel();
      _tick = Timer.periodic(const Duration(seconds: 1), (_) => _onTick());
      _poll?.cancel();
      _poll = Timer.periodic(_c.pollEvery, (_) => unawaited(_check()));
    } on TrialLinkException catch (e) {
      if (mounted) setState(() => _error = tr(e.failure.message));
    } on Object {
      if (mounted) {
        setState(() => _error = tr(TrialLinkFailure.offline.message));
      }
    }
  }

  void _onTick() {
    final deadline = _deadline;
    if (!mounted || deadline == null) return;
    final left = deadline.difference(DateTime.now());
    if (left <= Duration.zero) {
      _stop();
      setState(() => _left = Duration.zero);
      return;
    }
    setState(() => _left = left);
  }

  Future<void> _check() async {
    if (_checking || _linked) return;
    _checking = true;
    try {
      final status = await _c.status();
      if (!mounted || !status.codeUsed) return;
      _stop();
      setState(() {
        _linked = true;
        _linkedLabel = status.usedLabel;
      });
      await _c.refreshClaim();
    } on Object {
      // يُعاد في الدورة التالية.
    } finally {
      _checking = false;
    }
  }

  void _stop() {
    _tick?.cancel();
    _poll?.cancel();
    _tick = null;
    _poll = null;
  }

  @override
  void dispose() {
    _stop();
    super.dispose();
  }

  static String _clockText(Duration d) {
    final seconds = d.inSeconds < 0 ? 0 : d.inSeconds;
    return '${(seconds ~/ 60).toString().padLeft(2, '0')}:${(seconds % 60).toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final p = context.palette;
    final code = _code;
    final List<Widget> body;
    if (_linked) {
      body = [
        ClayIcon(
          Icons.check_circle_outline_outlined,
          color: p.accent,
          size: 48,
        ),
        const SizedBox(height: ClaySpacing.md),
        Text(
          tr(
            '✓ رُبط {0}. صار حساب تجربتك واحداً على {1} أجهزة، وتتزامن بياناتها بينها.',
            [
              _linkedLabel ?? tr('الجهاز الآخر'),
              _c.devices < 2 ? 2 : _c.devices,
            ],
          ),
          key: const ValueKey('trial-link-done'),
          textAlign: TextAlign.center,
        ),
      ];
    } else if (_error != null) {
      body = [
        Text(_error!, key: const ValueKey('trial-link-error')),
        const SizedBox(height: ClaySpacing.md),
        ClayButton(
          label: tr('إعادة المحاولة'),
          kind: ClayButtonKind.secondary,
          onPressed: _create,
        ),
      ];
    } else if (code == null) {
      body = [const Center(child: CircularProgressIndicator())];
    } else {
      final expired = _left <= Duration.zero;
      body = [
        Directionality(
          textDirection: TextDirection.ltr,
          child: SelectableText(
            code.display,
            key: const ValueKey('trial-link-code'),
            textAlign: TextAlign.center,
            style: text.displaySmall?.copyWith(
              fontWeight: FontWeight.w700,
              letterSpacing: 4,
              color: expired ? p.textMuted : null,
            ),
          ),
        ),
        const SizedBox(height: ClaySpacing.sm),
        Text(
          expired
              ? tr('انتهت صلاحية الرمز')
              : tr('صالح {0}', [_clockText(_left)]),
          textAlign: TextAlign.center,
          style: text.bodySmall?.copyWith(color: p.textMuted),
        ),
        const SizedBox(height: ClaySpacing.md),
        Text(
          tr(
            'في الجهاز الآخر افتح تطبيق الإدارة ← «ربط تجربة الجهاز» ← «إدخال رمز» ← اكتب هذا الرمز.',
          ),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: ClaySpacing.md),
        if (expired)
          ClayButton(
            label: tr('رمز جديد'),
            kind: ClayButtonKind.secondary,
            onPressed: _create,
          )
        else
          ClayButton(
            label: tr('نسخ'),
            icon: Icons.copy_outlined,
            kind: ClayButtonKind.secondary,
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: code.code));
              if (!context.mounted) return;
              ScaffoldMessenger.maybeOf(context)
                  ?.showSnackBar(SnackBar(content: Text(tr('نُسخ الرمز'))));
            },
          ),
      ];
    }
    return ClayDialog(
      title: tr('رمز ربط التجربة'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: body,
      ),
      actions: [
        Builder(
          builder: (context) => ClayButton(
            label: _linked ? tr('تم') : tr('إغلاق'),
            kind: _linked ? ClayButtonKind.primary : ClayButtonKind.secondary,
            onPressed: () => Navigator.of(context).pop(_linked),
          ),
        ),
      ],
    );
  }
}

/// يعرض رمز الربط؛ يعيد `true` إن استُعمل في الجهاز الآخر.
Future<bool> showTrialLinkCode(
  BuildContext context,
  TrialLinkController controller,
) async =>
    await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => TrialLinkCodeDialog(controller: controller),
    ) ??
    false;

/// حقل الرمز من 6 أرقام وزر «ربط».
class TrialLinkCodeField extends StatefulWidget {
  const TrialLinkCodeField({required this.controller, super.key});

  final TrialLinkController controller;

  @override
  State<TrialLinkCodeField> createState() => _TrialLinkCodeFieldState();
}

class _TrialLinkCodeFieldState extends State<TrialLinkCodeField> {
  final _text = TextEditingController();
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    final code = normalizeLinkCode(_text.text);
    if (code == null) {
      setState(() => _error = tr('اكتب الرمز من 6 أرقام'));
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final navigator = Navigator.of(context);
    final outcome = await widget.controller.redeem(code);
    if (!mounted) return;
    if (outcome.linked) {
      navigator.pop(true);
      return;
    }
    setState(() {
      _busy = false;
      _error = tr((outcome.failure ?? TrialLinkFailure.unavailable).message);
    });
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          tr(
            'اكتب الرمز الذي ظهر في الجهاز الآخر (صالح 10 دقائق). يصير هذا الجهاز من حساب تجربتك نفسه.',
          ),
        ),
        const SizedBox(height: ClaySpacing.md),
        ClayTextField(
          controller: _text,
          label: tr('رمز الربط'),
          hint: '123 456',
          error: _error,
          keyboardType: TextInputType.number,
          textDirection: TextDirection.ltr,
          textInputAction: TextInputAction.done,
          autofocus: true,
          onSubmitted: (_) => _submit(),
        ),
        const SizedBox(height: ClaySpacing.md),
        ClayButton(
          label: tr('ربط'),
          expand: true,
          loading: _busy,
          onPressed: _submit,
        ),
      ],
    );
  }
}

/// خانة «ربط تجربة الجهاز» في شاشة الدخول: ورقة بزرّين «إنشاء رمز» و«إدخال رمز» (المتصفح: الإدخال وحده).
class TrialLinkEntry extends StatelessWidget {
  const TrialLinkEntry({super.key});

  static Future<void> open(BuildContext context, TrialLinkController c) async {
    final choice = await showClayBottomSheet<String>(
      context,
      title: tr('ربط تجربة الجهاز'),
      builder: (sheet) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            tr(
              'تجرّب على أكثر من جهاز؟ اربطها فتصير كلها حساب تجربة واحداً (الأقدم بدءاً) وتتزامن بياناتها: التلاميذ والحسابات وكل شيء نفسه على كل جهاز.',
            ),
          ),
          const SizedBox(height: ClaySpacing.md),
          if (c.canCreate) ...[
            ClayButton(
              label: tr('إنشاء رمز'),
              expand: true,
              onPressed: () => Navigator.of(sheet).pop('create'),
            ),
            const SizedBox(height: ClaySpacing.sm),
          ],
          ClayButton(
            label: tr('إدخال رمز'),
            kind: c.canCreate
                ? ClayButtonKind.secondary
                : ClayButtonKind.primary,
            expand: true,
            onPressed: () => Navigator.of(sheet).pop('enter'),
          ),
        ],
      ),
    );
    if (!context.mounted) return;
    switch (choice) {
      case 'enter':
        await showClayDialog<bool>(
          context,
          title: tr('إدخال رمز الربط'),
          content: TrialLinkCodeField(controller: c),
        );
      case 'create':
        await _create(context, c);
    }
  }

  static Future<void> _create(
    BuildContext context,
    TrialLinkController c,
  ) async {
    final ensure = c.ensureTrial;
    if (!c.hasTrial && ensure != null) {
      final ok = await showClayConfirm(
        context,
        title: tr('إنشاء رمز'),
        message: tr('ستبدأ التجربة على هذا الجهاز ثم يظهر الرمز.'),
        confirmLabel: tr('ابدأ التجربة'),
      );
      if (!ok || !context.mounted) return;
      try {
        await ensure();
      } on TrialStartRefused catch (e) {
        if (context.mounted) {
          await showClayDialog<void>(
            context,
            title: tr('تعذّر بدء التجربة'),
            message: e.message,
            actions: [
              Builder(
                builder: (d) => ClayButton(
                  label: tr('حسناً'),
                  onPressed: () => Navigator.of(d).pop(),
                ),
              ),
            ],
          );
        }
        return;
      }
      if (!context.mounted) return;
    }
    await showTrialLinkCode(context, c);
    await c.afterCreate?.call();
  }

  @override
  Widget build(BuildContext context) {
    final c = TrialLinkScope.maybeOf(context);
    if (c == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: ClaySpacing.sm),
      child: TextButton.icon(
        icon: const ClayIcon(Icons.devices_outlined),
        label: Text(tr('ربط تجربة الجهاز')),
        onPressed: () => open(context, c),
      ),
    );
  }
}

/// دعوة «اربط تجربتك بجهاز آخر» داخل التجربة (§4.1): تظهر مرة في اليوم على الأكثر ما دام للحساب جهاز واحد.
class TrialLinkPrompt extends StatefulWidget {
  const TrialLinkPrompt({super.key});

  @override
  State<TrialLinkPrompt> createState() => _TrialLinkPromptState();
}

class _TrialLinkPromptState extends State<TrialLinkPrompt> {
  /// مرة واحدة في كل تشغيل للتطبيق مهما تبدّلت الصفحات.
  static final Set<TrialLinkController> _shown = {};

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final c = TrialLinkScope.maybeOf(context);
    if (c == null || _shown.contains(c)) return;
    _shown.add(c);
    unawaited(_maybeShow(c));
  }

  Future<void> _maybeShow(TrialLinkController c) async {
    if (!await c.shouldPrompt() || !mounted) return;
    await c.markPrompted();
    if (!mounted) return;
    final choice = await showClayDialog<String>(
      context,
      title: tr('اربط تجربتك بجهاز آخر'),
      message: tr(
        'تجرّب على الحاسوب والهاتف؟ أنشئ رمزاً من 6 أرقام واكتبه في الجهاز الآخر، فتصير الأجهزة كلها حساب تجربة واحداً وتتزامن بياناتها بينها.',
      ),
      actions: [
        Builder(
          builder: (d) => ClayButton(
            label: tr('إنشاء رمز الربط'),
            onPressed: () => Navigator.of(d).pop('create'),
          ),
        ),
        Builder(
          builder: (d) => ClayButton(
            label: tr('لاحقاً'),
            kind: ClayButtonKind.secondary,
            onPressed: () => Navigator.of(d).pop('later'),
          ),
        ),
        Builder(
          builder: (d) => TextButton(
            onPressed: () => Navigator.of(d).pop('never'),
            child: Text(tr('لا تُظهرها ثانية')),
          ),
        ),
      ],
    );
    if (choice == 'never') await c.markPrompted(never: true);
    if (choice == 'create' && mounted) await showTrialLinkCode(context, c);
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

/// «مدرستك الحقيقية جاهزة» (§4.5): حوّل المطوّر حساب التجربة إلى مدرسة، فيدخل الزبون إليها برقمه.
class TrialConvertedCard extends StatelessWidget {
  const TrialConvertedCard({
    required this.conversion,
    this.onSignIn,
    super.key,
  });

  final TrialConversion conversion;

  /// «الدخول إلى مدرستي»، أو `null` في شاشة الدخول نفسها.
  final Future<void> Function()? onSignIn;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final hint = conversion.phoneHint;
    return ClayCard(
      key: const ValueKey('trial-converted'),
      flat: true,
      padding: const EdgeInsets.all(ClaySpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              ClayIcon(Icons.verified_outlined, color: p.accent),
              const SizedBox(width: ClaySpacing.sm),
              Expanded(
                child: Text(
                  tr('مدرستك الحقيقية «{0}» جاهزة.', [conversion.school]),
                  style: Theme.of(context).textTheme.titleSmall,
                ),
              ),
            ],
          ),
          const SizedBox(height: ClaySpacing.sm),
          Text(
            hint == null
                ? tr(
                    'ادخل برقم هاتفك وكلمة السر التي وصلتك؛ تنتقل بيانات تجربتك كلها إليها تلقائياً إن كانت المدرسة فارغة.',
                  )
                : tr(
                    'ادخل برقم هاتفك ({0}) وكلمة السر التي وصلتك؛ تنتقل بيانات تجربتك كلها إليها تلقائياً إن كانت المدرسة فارغة.',
                    [hint],
                  ),
          ),
          if (onSignIn != null) ...[
            const SizedBox(height: ClaySpacing.md),
            ClayButton(
              label: tr('الدخول إلى مدرستي'),
              expand: true,
              onPressed: onSignIn,
            ),
          ],
        ],
      ),
    );
  }
}

/// بطاقة «مدرستك جاهزة» حين حوّل المطوّر حساب التجربة، وإلا لا شيء. [withButton]: زر «الدخول إلى مدرستي».
class TrialConvertedNotice extends StatelessWidget {
  const TrialConvertedNotice({this.withButton = true, super.key});

  final bool withButton;

  @override
  Widget build(BuildContext context) {
    final c = TrialLinkScope.maybeOf(context);
    final conversion = c?.converted;
    if (c == null || conversion == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: ClaySpacing.md),
      child: TrialConvertedCard(
        conversion: conversion,
        onSignIn: withButton ? c.openSchoolSignIn : null,
      ),
    );
  }
}
