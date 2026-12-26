import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:school_core/school_core.dart';
import 'package:url_launcher/url_launcher.dart';

import '../clay/clay_button.dart';
import '../clay/clay_container.dart';
import '../clay/clay_icons.dart';
import '../clay/clay_inputs.dart';
import '../clay/clay_overlays.dart';
import '../theme/clay_theme.dart';
import '../theme/clay_tokens.dart';
import 'auth_scaffold.dart';
import 'trial_link.dart';

/// يفتح رابطاً خارج التطبيق (واتساب)؛ يعيد `false` إن تعذّر.
typedef UrlOpener = Future<bool> Function(Uri uri);

/// الافتتاح الحقيقي بالمتصفح أو واتساب.
Future<bool> launchExternal(Uri uri) async {
  try {
    return await launchUrl(uri, mode: LaunchMode.externalApplication);
  } on Object {
    return false;
  }
}

/// ما تعرضه شاشة الدخول من «تجريب البرنامج».
enum TrialOffer {
  /// لم تُجرَّب على هذا الجهاز: يُشرح الشرط ثم تبدأ.
  start('تجريب البرنامج'),

  /// جارية: متابعتها.
  resume('متابعة التجربة'),

  /// انتهت أيامها.
  ended('انتهت أيام التجربة');

  const TrialOffer(this._label);

  final String _label;

  String get label => tr(_label);
}

/// ما يخصّ التقييد الآن: لا قيد، أو تجربة محلية، أو عربون مدرسة حقيقية.
enum LicenseMode { none, trial, deposit }

/// لقطة ما يُعرض للمستخدم من حال التجربة أو الترخيص.
class LicenseSnapshot {
  const LicenseSnapshot(this.mode, {this.daysLeft = 0, this.blocked = false});

  static const LicenseSnapshot none = LicenseSnapshot(LicenseMode.none);

  final LicenseMode mode;
  final int daysLeft;
  final bool blocked;

  @override
  bool operator ==(Object other) =>
      other is LicenseSnapshot &&
      other.mode == mode &&
      other.daysLeft == daysLeft &&
      other.blocked == blocked;

  @override
  int get hashCode => Object.hash(mode, daysLeft, blocked);
}

/// يتابع تجربة التطبيق المحلية أو ترخيص مدرسته طوال تشغيله: يقرأ ما حُفظ فوراً (فيُحجب المنتهي قبل أن يعمل)، ثم يسأل
/// الدليل في الخلفية كل ساعة، ويعيد الحساب كل دقيقة بساعة الجهاز المحروسة. ما يعجز عن معرفته لا يحجب أحداً.
class LicenseController extends ChangeNotifier {
  LicenseController.trial({
    required TrialStore this.trialStore,
    required this.app,
    this.opener = launchExternal,
    this.tick = const Duration(minutes: 1),
    this.refreshEvery = const Duration(hours: 1),
  }) : keeper = null,
       schoolName = '';

  LicenseController.school({
    required LicenseKeeper this.keeper,
    required this.app,
    required this.schoolName,
    this.opener = launchExternal,
    this.tick = const Duration(minutes: 1),
    this.refreshEvery = const Duration(hours: 1),
  }) : trialStore = null;

  final AppIdentity app;
  final UrlOpener opener;
  final Duration tick;
  final Duration refreshEvery;

  /// اسم المدرسة في رسالة الدفع (فارغ في التجربة).
  final String schoolName;

  /// أحدهما فقط غير فارغ: التجربة المحلية، أو ترخيص مدرسة مربوطة.
  final TrialStore? trialStore;
  final LicenseKeeper? keeper;

  LicenseSnapshot _snapshot = LicenseSnapshot.none;
  Timer? _timer;
  Duration _sinceRefresh = Duration.zero;
  bool _disposed = false;

  LicenseSnapshot get snapshot => _snapshot;

  SchoolFeatureSwitches _features = SchoolFeatureSwitches.none;

  /// مفاتيح ميزات المدرسة التي ضبطها المطوّر لها (لا استثناء في التجربة المحلية).
  SchoolFeatureSwitches get features => _features;

  /// الدفع من تطبيق الإدارة وحده؛ الأستاذ والوليّ يُحالان إلى الإدارة.
  bool get canPay => app == AppIdentity.admin;

  /// يقرأ المحفوظ ثم يبدأ المتابعة. السؤال عن الدليل لا يُنتظر.
  Future<void> start() async {
    await _evaluate();
    _timer = Timer.periodic(tick, (_) => unawaited(_onTick()));
    if (keeper != null) unawaited(refresh());
  }

  Future<void> _onTick() async {
    await _evaluate();
    _sinceRefresh += tick;
    if (keeper != null && _sinceRefresh >= refreshEvery) await refresh();
  }

  /// يسأل الدليل الآن. يعيد `true` إن وصل الجواب (ولو لم يتغيّر شيء)، و`false` إن تعذّر الاتصال.
  Future<bool> refresh() async {
    final source = keeper;
    if (source == null) {
      // التجربة: يعاد حسابها الآن (تبنّى الجهاز وقتاً أقدم أو مدة جديدة من الدليل).
      await _evaluate();
      return true;
    }
    _sinceRefresh = Duration.zero;
    try {
      await source.refresh();
    } on Object {
      return false;
    }
    await _evaluate();
    return true;
  }

  Future<void> _evaluate() async {
    final LicenseSnapshot next;
    final trial = trialStore;
    final source = keeper;
    if (trial != null) {
      final status = await trial.status();
      next = switch (status.phase) {
        TrialPhase.none => LicenseSnapshot.none,
        TrialPhase.active => LicenseSnapshot(
          LicenseMode.trial,
          daysLeft: status.daysLeft,
        ),
        TrialPhase.ended => const LicenseSnapshot(
          LicenseMode.trial,
          blocked: true,
        ),
      };
    } else if (source != null) {
      final standing = await source.restore();
      next = switch (standing?.phase) {
        null || LicensePhase.perpetual => LicenseSnapshot.none,
        LicensePhase.active => LicenseSnapshot(
          LicenseMode.deposit,
          daysLeft: standing!.daysLeft,
        ),
        LicensePhase.expired => const LicenseSnapshot(
          LicenseMode.deposit,
          blocked: true,
        ),
      };
    } else {
      next = LicenseSnapshot.none;
    }
    final features = source?.features ?? SchoolFeatureSwitches.none;
    if (_disposed || (next == _snapshot && features == _features)) return;
    _snapshot = next;
    _features = features;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    super.dispose();
  }
}

/// يمرّر [LicenseController] إلى الشاشات تحت الجذر (البطاقة العليا).
class LicenseScope extends InheritedNotifier<LicenseController> {
  const LicenseScope({
    required LicenseController controller,
    required super.child,
    super.key,
  }) : super(notifier: controller);

  static LicenseController? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<LicenseScope>()?.notifier;
}

/// نصّ يتّسع لعرض الرسالة وإرسالها: يفتح واتساب، وإن تعذّر عرض الرسالة والرقم لنسخها.
Future<void> sendWhatsAppRequest(
  BuildContext context,
  String message,
  UrlOpener opener,
) async {
  final opened = await opener(LicenseTerms.whatsappLink(message));
  if (opened || !context.mounted) return;
  await showClayDialog<void>(
    context,
    title: tr('تعذّر فتح واتساب'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          tr('أرسل هذه الرسالة بنفسك إلى الرقم {0}:', [
            LicenseTerms.whatsappDisplay,
          ]),
        ),
        const SizedBox(height: ClaySpacing.md),
        SelectableText(message),
      ],
    ),
    actions: [
      Builder(
        builder: (context) => ClayButton(
          label: tr('نسخ الرسالة'),
          onPressed: () async {
            await Clipboard.setData(ClipboardData(text: message));
            if (context.mounted) Navigator.of(context).pop();
          },
        ),
      ),
      Builder(
        builder: (context) => ClayButton(
          label: tr('إغلاق'),
          kind: ClayButtonKind.secondary,
          onPressed: () => Navigator.of(context).pop(),
        ),
      ),
    ],
  );
}

/// طلب إنشاء مدرسة حقيقية بعد التجربة: يسأل اسم المدرسة وهاتف المدير ثم يفتح واتساب برسالة العربون.
Future<void> requestRealSchool(BuildContext context, UrlOpener opener) async {
  final answer = await showClayDialog<({String name, String phone})>(
    context,
    title: tr('طلب مدرسة حقيقية'),
    content: const _DepositRequestForm(),
  );
  if (answer == null || !context.mounted) return;
  await sendWhatsAppRequest(
    context,
    LicenseTerms.depositRequest(
      schoolName: answer.name,
      ownerPhone: answer.phone,
    ),
    opener,
  );
}

/// طلب دفع الباقي: يعرض المبلغ ثم يفتح واتساب برسالته.
Future<void> requestRemainder(
  BuildContext context, {
  required String schoolName,
  required UrlOpener opener,
}) async {
  final ok = await showClayConfirm(
    context,
    title: tr('دفع الباقي'),
    message: tr(
      'الباقي {0} دج من ثمن البرنامج {1} دج (دُفع منه العربون {2} دج). بعد الدفع يصير البرنامج لمدرستك للأبد ولا يظهر هذا التنبيه. سيُفتح واتساب برسالة جاهزة تُرسَل إلى {3}.',
      [
        LicenseTerms.remainder,
        LicenseTerms.price,
        LicenseTerms.deposit,
        LicenseTerms.whatsappDisplay,
      ],
    ),
    confirmLabel: tr('فتح واتساب'),
  );
  if (!ok || !context.mounted) return;
  await sendWhatsAppRequest(
    context,
    LicenseTerms.remainderRequest(schoolName: schoolName),
    opener,
  );
}

class _DepositRequestForm extends StatefulWidget {
  const _DepositRequestForm();

  @override
  State<_DepositRequestForm> createState() => _DepositRequestFormState();
}

class _DepositRequestFormState extends State<_DepositRequestForm> {
  final _name = TextEditingController();
  final _phone = TextEditingController();
  String? _nameError;
  String? _phoneError;

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    super.dispose();
  }

  void _submit() {
    final name = _name.text.trim();
    final nameProblem = name.length < 2 ? tr('أدخل اسم مدرستك') : null;
    final phoneProblem = PhoneNumbers.isValid(_phone.text)
        ? null
        : tr('أدخل رقم هاتف صحيحاً');
    setState(() {
      _nameError = nameProblem;
      _phoneError = phoneProblem;
    });
    if (nameProblem != null || phoneProblem != null) return;
    Navigator.of(context).pop((name: name, phone: _phone.text.trim()));
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          tr(
            'ادفع العربون {0} دج ({1}% من {2} دج) فتُنشأ لك مدرسة حقيقية مربوطة بالتطبيقات الثلاثة لمدة شهر، ثم تدفع الباقي {3} دج فيصير البرنامج لك للأبد، وتنتقل إليها كل بيانات التجربة.',
            [
              LicenseTerms.deposit,
              LicenseTerms.depositPercent,
              LicenseTerms.price,
              LicenseTerms.remainder,
            ],
          ),
        ),
        const SizedBox(height: ClaySpacing.md),
        ClayTextField(
          controller: _name,
          label: tr('اسم المدرسة'),
          error: _nameError,
          textInputAction: TextInputAction.next,
        ),
        const SizedBox(height: ClaySpacing.md),
        ClayTextField(
          controller: _phone,
          label: tr('هاتف المدير'),
          error: _phoneError,
          keyboardType: TextInputType.phone,
          textDirection: TextDirection.ltr,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => _submit(),
        ),
        const SizedBox(height: ClaySpacing.lg),
        ClayButton(label: tr('فتح واتساب'), expand: true, onPressed: _submit),
        const SizedBox(height: ClaySpacing.sm),
        ClayButton(
          label: tr('إلغاء'),
          kind: ClayButtonKind.secondary,
          expand: true,
          onPressed: () => Navigator.of(context).pop(),
        ),
      ],
    );
  }
}

/// رفض بدء التجربة برسالة للمستخدم (لا إنترنت عند أول بدء، أو متصفح لا يبدأ تجربة جديدة).
class TrialStartRefused implements Exception {
  const TrialStartRefused(this.message);

  final String message;

  @override
  String toString() => 'TrialStartRefused($message)';
}

/// زر «تجريب البرنامج» في شاشتي الدخول (تطبيق الإدارة وحده) مع تعريفه.
class TrialEntry extends StatelessWidget {
  const TrialEntry({
    required this.offer,
    required this.onStart,
    this.busy = false,
    super.key,
  });

  final TrialOffer offer;
  final Future<void> Function() onStart;
  final bool busy;

  Future<void> _tap(BuildContext context) async {
    if (offer == TrialOffer.start) {
      final ok = await showClayConfirm(
        context,
        title: tr('تجريب البرنامج'),
        message: tr(
          'تُنشأ مدرسة تجريبية على هذا الجهاز لمدة {0} أيام، بتطبيق الإدارة وحده، وكل بياناتها على هذا الجهاز، وإن ربطتها بجهاز آخر تتزامن بياناتها بينهما عبر خادم البرنامج. بعد الأيام الثلاثة تختار: تدفع العربون فتُنشأ لك مدرسة حقيقية تنتقل إليها بيانات التجربة تلقائياً، أو يتوقف التطبيق. التجربة مرة واحدة فقط لكل جهاز، ولا تتجدد بحذف التطبيق وإعادة تثبيته.',
          [LicenseTerms.trialDays],
        ),
        confirmLabel: tr('ابدأ التجربة'),
      );
      if (!ok) return;
    }
    await onStart();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Divider(color: p.textMuted.withValues(alpha: 0.3)),
        const SizedBox(height: ClaySpacing.sm),
        Text(
          tr(
            'لم تشترِ البرنامج بعد؟ جرّبه {0} أيام مجاناً على هذا الجهاز، بلا خادم وبلا حساب.',
            [LicenseTerms.trialDays],
          ),
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.bodySmall!
              .copyWith(color: p.textMuted),
        ),
        const SizedBox(height: ClaySpacing.sm),
        ClayButton(
          label: offer.label,
          kind: ClayButtonKind.secondary,
          expand: true,
          onPressed: busy ? null : () => _tap(context),
        ),
      ],
    );
  }
}

/// حقلا الاسم ورقم الهاتف لمن يجرّب، وزر الإرسال (10.69).
class TrialContactForm extends StatefulWidget {
  const TrialContactForm({
    required this.onSubmit,
    required this.submitLabel,
    super.key,
  });

  final Future<void> Function(String name, String phone) onSubmit;
  final String submitLabel;

  @override
  State<TrialContactForm> createState() => _TrialContactFormState();
}

class _TrialContactFormState extends State<TrialContactForm> {
  final _name = TextEditingController();
  final _phone = TextEditingController();
  String? _nameError;
  String? _phoneError;
  bool _busy = false;

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    final nameProblem = TrialContact.nameProblem(_name.text);
    final phoneProblem = TrialContact.phoneProblem(_phone.text);
    setState(() {
      _nameError = nameProblem;
      _phoneError = phoneProblem;
    });
    if (nameProblem != null || phoneProblem != null) return;
    setState(() => _busy = true);
    try {
      await widget.onSubmit(
        _name.text.trim(),
        PhoneNumbers.normalize(_phone.text),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ClayTextField(
          controller: _name,
          label: tr('اسمك'),
          error: _nameError,
          textInputAction: TextInputAction.next,
        ),
        const SizedBox(height: ClaySpacing.md),
        ClayTextField(
          controller: _phone,
          label: tr('رقم هاتفك'),
          error: _phoneError,
          keyboardType: TextInputType.phone,
          textDirection: TextDirection.ltr,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => _submit(),
        ),
        const SizedBox(height: ClaySpacing.lg),
        ClayButton(
          label: widget.submitLabel,
          expand: true,
          loading: _busy,
          onPressed: _submit,
        ),
      ],
    );
  }
}

/// قبل التجربة (أو عند أول فتح للتطبيق المحدَّث في تجربة جارية): الاسم ورقم الهاتف مرة واحدة.
class TrialContactScreen extends StatelessWidget {
  const TrialContactScreen({
    required this.app,
    required this.onSubmit,
    required this.onBack,
    super.key,
  });

  final AppIdentity app;
  final Future<void> Function(String name, String phone) onSubmit;
  final Future<void> Function() onBack;

  @override
  Widget build(BuildContext context) {
    return AuthScaffold(
      app: app,
      title: tr('قبل أن تجرّب'),
      subtitle: tr(
        'اكتب اسمك ورقم هاتفك مرة واحدة، ليتصل بك صاحب البرنامج إن احتجت مساعدة أو شرحاً. لا يظهران لأحد غيره.',
      ),
      children: [
        TrialContactForm(onSubmit: onSubmit, submitLabel: tr('متابعة التجربة')),
        const SizedBox(height: ClaySpacing.sm),
        ClayButton(
          label: tr('رجوع'),
          kind: ClayButtonKind.secondary,
          expand: true,
          onPressed: onBack,
        ),
      ],
    );
  }
}

/// شاشة انتهاء التجربة: بيانات التجربة تبقى على الجهاز لكن التطبيق متوقف، والزبون يطلب مدرسته الحقيقية أو يدخل بحسابه.
class TrialEndedScreen extends StatefulWidget {
  const TrialEndedScreen({
    required this.app,
    required this.opener,
    required this.onSignIn,
    this.onContact,
    super.key,
  });

  final AppIdentity app;
  final UrlOpener opener;

  /// «لدي مدرسة»: يعرض شاشة الدخول.
  final Future<void> Function() onSignIn;

  /// حفظ الاسم والرقم لمن انتهت تجربته دون أن يتركهما (إصدار سابق)، أو `null` إن تركهما.
  final Future<void> Function(String name, String phone)? onContact;

  @override
  State<TrialEndedScreen> createState() => _TrialEndedScreenState();
}

class _TrialEndedScreenState extends State<TrialEndedScreen> {
  bool _contactSaved = false;

  @override
  Widget build(BuildContext context) {
    final onContact = widget.onContact;
    final opener = widget.opener;
    return AuthScaffold(
      app: widget.app,
      title: tr('انتهت أيام التجربة'),
      subtitle: tr(
        'توقّف التطبيق. لمتابعة العمل أنشئ مدرستك الحقيقية بدفع العربون {0} دج ({1}% من {2} دج): تعمل لك تطبيقات الإدارة والأستاذ والوليّ على خادم مدرستك شهراً، ثم تدفع الباقي {3} دج فيصير البرنامج لك للأبد. بيانات التجربة بقيت على هذا الجهاز، وتنتقل تلقائياً إلى مدرستك الحقيقية حين تدخل إليها من هذا الجهاز بعد الدفع.',
        [
          LicenseTerms.deposit,
          LicenseTerms.depositPercent,
          LicenseTerms.price,
          LicenseTerms.remainder,
        ],
      ),
      children: [
        const TrialConvertedNotice(),
        if (onContact != null) ...[
          ClayCard(
            flat: true,
            padding: const EdgeInsets.all(ClaySpacing.md),
            child: _contactSaved
                ? Text(
                    tr('شكراً، وصل اسمك ورقمك. سيتصل بك صاحب البرنامج قريباً.'),
                    key: const ValueKey('trial-contact-thanks'),
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        tr(
                          'اترك اسمك ورقم هاتفك ليتصل بك صاحب البرنامج ويجيب عن أسئلتك.',
                        ),
                      ),
                      const SizedBox(height: ClaySpacing.md),
                      TrialContactForm(
                        submitLabel: tr('أرسل اسمي ورقمي'),
                        onSubmit: (name, phone) async {
                          await onContact(name, phone);
                          if (mounted) setState(() => _contactSaved = true);
                        },
                      ),
                    ],
                  ),
          ),
          const SizedBox(height: ClaySpacing.md),
        ],
        ClayButton(
          label: tr('اطلب مدرستك الحقيقية (واتساب)'),
          expand: true,
          onPressed: () => requestRealSchool(context, opener),
        ),
        const SizedBox(height: ClaySpacing.md),
        ClayButton(
          label: tr('لدي مدرسة: تسجيل الدخول'),
          kind: ClayButtonKind.secondary,
          expand: true,
          onPressed: widget.onSignIn,
        ),
      ],
    );
  }
}

/// شاشة انتهاء شهر العربون: التطبيقات الثلاثة متوقفة حتى يُدفع الباقي.
class LicenseExpiredScreen extends StatefulWidget {
  const LicenseExpiredScreen({
    required this.app,
    required this.schoolName,
    required this.opener,
    required this.onRecheck,
    super.key,
  });

  final AppIdentity app;
  final String schoolName;
  final UrlOpener opener;

  /// يسأل الدليل من جديد؛ يعيد `false` إن تعذّر الاتصال. عند رفع الحجب تزول الشاشة وحدها.
  final Future<bool> Function() onRecheck;

  @override
  State<LicenseExpiredScreen> createState() => _LicenseExpiredScreenState();
}

class _LicenseExpiredScreenState extends State<LicenseExpiredScreen> {
  bool _busy = false;
  String? _message;

  Future<void> _recheck() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    final reached = await widget.onRecheck();
    if (!mounted) return;
    setState(() {
      _busy = false;
      _message = reached
          ? tr('لم يصل تأكيد الدفع بعد. إن دفعت فانتظر قليلاً ثم أعد التحقق.')
          : tr('تعذّر الاتصال بالإنترنت، تحقق منه ثم أعد المحاولة.');
    });
  }

  @override
  Widget build(BuildContext context) {
    final admin = widget.app == AppIdentity.admin;
    return AuthScaffold(
      app: widget.app,
      title: tr('انتهى شهر العربون'),
      subtitle: admin
          ? tr(
              'توقّفت التطبيقات الثلاثة. ادفع الباقي {0} دج من ثمن البرنامج {1} دج فيعود كل شيء ويصير البرنامج لمدرستك للأبد. بياناتك كلها محفوظة ولم يُمسّ منها شيء.',
              [LicenseTerms.remainder, LicenseTerms.price],
            )
          : tr(
              'توقّف التطبيق مؤقتاً. أبلغ إدارة المدرسة ليجدّدوا الاشتراك، وستعود بياناتك كاملة بعد ذلك.',
            ),
      children: [
        if (_message != null) FormErrorText(_message!),
        if (admin) ...[
          ClayButton(
            label: tr('ادفع الباقي (واتساب)'),
            expand: true,
            onPressed: () => requestRemainder(
              context,
              schoolName: widget.schoolName,
              opener: widget.opener,
            ),
          ),
          const SizedBox(height: ClaySpacing.md),
        ],
        ClayButton(
          label: tr('تحقق من الدفع'),
          kind: admin ? ClayButtonKind.secondary : ClayButtonKind.primary,
          expand: true,
          loading: _busy,
          onPressed: _recheck,
        ),
      ],
    );
  }
}

/// بطاقة أعلى صفحات تطبيق الإدارة: أيام التجربة المتبقية، أو اقتراب نهاية شهر العربون. لا تظهر لمدرسة مدفوعة.
class LicenseBanner extends StatelessWidget {
  const LicenseBanner({super.key});

  /// تظهر بطاقة العربون في آخر هذه الأيام.
  static const int depositWarnDays = 7;

  @override
  Widget build(BuildContext context) {
    final controller = LicenseScope.maybeOf(context);
    if (controller == null || !controller.canPay) {
      return const SizedBox.shrink();
    }
    final snapshot = controller.snapshot;
    final trial = snapshot.mode == LicenseMode.trial;
    final soon =
        snapshot.mode == LicenseMode.deposit &&
        snapshot.daysLeft <= depositWarnDays;
    if (snapshot.blocked || !(trial || soon)) return const SizedBox.shrink();
    final link = trial ? TrialLinkScope.maybeOf(context) : null;
    if (link?.converted != null) {
      return const Padding(
        padding: EdgeInsets.fromLTRB(
          ClaySpacing.screenPadding,
          ClaySpacing.sm,
          ClaySpacing.screenPadding,
          0,
        ),
        child: TrialConvertedNotice(),
      );
    }
    final text = Theme.of(context).textTheme;
    final p = context.palette;
    final days = _days(snapshot.daysLeft);
    final devices = link?.devices ?? 1;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        ClaySpacing.screenPadding,
        ClaySpacing.sm,
        ClaySpacing.screenPadding,
        0,
      ),
      child: ClayCard(
        flat: true,
        padding: const EdgeInsets.all(ClaySpacing.md),
        child: Row(
          children: [
            if (link != null) const TrialLinkPrompt(),
            ClayIcon(
              trial ? Icons.science_outlined : Icons.hourglass_bottom_outlined,
              color: p.accent,
            ),
            const SizedBox(width: ClaySpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    trial
                        ? devices > 1
                              ? tr(
                                  'تجربة: بقي {0} · مرتبطة بـ{1} أجهزة · البيانات متزامنة بينها',
                                  [days, devices],
                                )
                              : tr('تجربة محلية: بقي {0}', [days])
                        : tr('ينتهي شهر العربون بعد {0}', [days]),
                    style: text.titleSmall,
                  ),
                  Text(
                    trial
                        ? tr(
                            'بياناتها على هذا الجهاز وتنتقل تلقائياً إلى مدرستك الحقيقية بعد الدفع.',
                          )
                        : tr(
                            'ادفع الباقي {0} دج ليصير البرنامج لمدرستك للأبد.',
                            [LicenseTerms.remainder],
                          ),
                    style: text.bodySmall,
                  ),
                  if (link != null && link.canCreate)
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: TextButton.icon(
                        icon: const ClayIcon(Icons.devices_outlined, size: 18),
                        label: Text(tr('ربط جهاز')),
                        onPressed: () => showTrialLinkCode(context, link),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: ClaySpacing.sm),
            ClayButton(
              label: trial ? tr('اطلب مدرستك') : tr('ادفع الباقي'),
              onPressed: () => trial
                  ? requestRealSchool(context, controller.opener)
                  : requestRemainder(
                      context,
                      schoolName: controller.schoolName,
                      opener: controller.opener,
                    ),
            ),
          ],
        ),
      ),
    );
  }

  static String _days(int days) => switch (days) {
    <= 1 => tr('يوم واحد'),
    2 => tr('يومان'),
    <= 10 => tr('{0} أيام', [days]),
    _ => tr('{0} يوماً', [days]),
  };
}
