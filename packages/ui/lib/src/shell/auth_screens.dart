import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:school_core/school_core.dart';

import '../clay/clay_button.dart';
import '../clay/clay_container.dart';
import '../clay/clay_display.dart';
import '../clay/clay_icons.dart';
import '../clay/clay_inputs.dart';
import '../theme/clay_theme.dart';
import '../theme/clay_tokens.dart';
import 'auth_scaffold.dart';
import 'catalog_screens.dart';
import 'device_reset.dart';
import 'password_recovery_dialog.dart';
import 'providers.dart';
import 'school_bootstrap.dart';

/// شاشة البداية: اسم التطبيق واسم المدرسة. لا انتظار مصطنع فيها: تنتقل حالما تُرسم.
class SplashScreen extends ConsumerStatefulWidget {
  const SplashScreen({
    required this.app,
    required this.onFinished,
    this.duration = Duration.zero,
    super.key,
  });

  final AppIdentity app;
  final VoidCallback onFinished;
  final Duration duration;

  @override
  ConsumerState<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends ConsumerState<SplashScreen> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer(widget.duration, widget.onFinished);
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Widget _classic(BuildContext context, String school) {
    final text = Theme.of(context).textTheme;
    final p = context.palette;
    return Scaffold(
      body: Center(
        child: Semantics(
          label: widget.app.displayName,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ClayContainer(
                radius: ClayRadius.xl,
                padding: const EdgeInsets.all(ClaySpacing.xl),
                child: ClayIcon(ClayIcons.students, size: 56, color: p.accent),
              ),
              const SizedBox(height: ClaySpacing.xl),
              Text(widget.app.displayName, style: text.displaySmall),
              if (school.isNotEmpty) ...[
                const SizedBox(height: ClaySpacing.sm),
                Text(
                  school,
                  style: text.titleMedium!.copyWith(color: p.textMuted),
                ),
              ],
              const SizedBox(height: ClaySpacing.xl),
              SizedBox.square(
                dimension: 28,
                child: CircularProgressIndicator(
                  strokeWidth: 3,
                  color: p.accent,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final school = ref.watch(schoolNameProvider).value ?? '';
    if (context.palette.classic) return _classic(context, school);
    return Scaffold(
      body: SizedBox.expand(
        child: ClayInk(
          child: Builder(
            builder: (context) {
              final text = Theme.of(context).textTheme;
              final p = context.palette;
              return Semantics(
                label: widget.app.displayName,
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    SizedBox(
                      width: 32,
                      height: 4,
                      child: ColoredBox(color: p.marker),
                    ),
                    const SizedBox(height: ClaySpacing.lg),
                    Text(widget.app.displayName, style: text.displaySmall),
                    if (school.isNotEmpty) ...[
                      const SizedBox(height: ClaySpacing.sm),
                      Text(
                        school,
                        style: text.titleMedium!.copyWith(color: p.textMuted),
                      ),
                    ],
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

/// تسجيل الدخول بالاسم وكلمة السر (وصاحب المدرسة برقم هاتفه). وفي الوضع المحلي على جهاز بلا حسابات
/// يتحول إلى إنشاء حساب صاحب المدرسة.
class LoginScreen extends ConsumerStatefulWidget {
  const LoginScreen({required this.app, super.key});

  final AppIdentity app;

  @override
  ConsumerState<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends ConsumerState<LoginScreen> {
  final _name = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _confirm = TextEditingController();

  bool _busy = false;
  bool _showPassword = false;
  String? _formError;
  String? _nameError;
  String? _emailError;
  String? _passwordError;
  String? _confirmError;

  @override
  void initState() {
    super.initState();
    // سبب فشل الدخول التلقائي بعد أن عرف الدليل المدرسة (تطبيق الإدارة).
    _formError = ref.read(initialLoginErrorProvider);
  }

  @override
  void dispose() {
    _name.dispose();
    _email.dispose();
    _password.dispose();
    _confirm.dispose();
    super.dispose();
  }

  bool _validate({required bool setup}) {
    final nameEmpty = _name.text.trim().isEmpty;
    final address = LoginCredentials.emailFromIdentifier(_email.text);
    // صاحب المدرسة يُنشأ حسابه برقم هاتفه، لا باسم.
    final emailProblem =
        setup && address != null && LoginCredentials.isNameEmail(address)
        ? tr('أدخل رقم هاتف صحيحاً')
        : LoginCredentials.identifierProblem(_email.text);
    final passwordProblem = setup
        ? LoginCredentials.passwordProblem(_password.text)
        : (_password.text.isEmpty ? tr('أدخل كلمة السر') : null);
    final confirmProblem = setup && _confirm.text != _password.text
        ? tr('كلمتا السر غير متطابقتين')
        : null;
    setState(() {
      _nameError = setup && nameEmpty ? tr('أدخل اسم صاحب المدرسة') : null;
      _emailError = emailProblem;
      _passwordError = passwordProblem;
      _confirmError = confirmProblem;
      _formError = null;
    });
    return !(setup && nameEmpty) &&
        emailProblem == null &&
        passwordProblem == null &&
        confirmProblem == null;
  }

  Future<void> _submit({required bool setup}) async {
    if (_busy || !_validate(setup: setup)) return;
    final runtime = ref.read(runtimeProvider);
    setState(() => _busy = true);
    try {
      if (setup) {
        await runtime.localGateway!.createFirstOwner(
          email: _email.text,
          displayName: _name.text,
          password: _password.text,
        );
      }
      await runtime.auth.signIn(email: _email.text, password: _password.text);
      // الانتقال تتولاه إعادة توجيه الموجِّه عند تغيّر الجلسة.
    } on AuthFailureException catch (e) {
      if (mounted) setState(() => _formError = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final runtime = ref.watch(runtimeProvider);
    final needsSetup = ref.watch(needsOwnerSetupProvider).value ?? false;
    final setup = needsSetup && runtime.isLocalMode;
    final p = context.palette;

    final visibility = IconButton(
      tooltip: _showPassword ? tr('إخفاء كلمة السر') : tr('إظهار كلمة السر'),
      icon: ClayIcon(
        _showPassword
            ? Icons.visibility_off_outlined
            : Icons.visibility_outlined,
        color: p.textMuted,
      ),
      onPressed: () => setState(() => _showPassword = !_showPassword),
    );

    return AuthScaffold(
      app: widget.app,
      title: setup ? tr('إعداد أول مرة') : tr('تسجيل الدخول'),
      subtitle: setup
          ? tr('أنشئ حساب صاحب المدرسة على هذا الجهاز')
          : tr(
              'أدخل اسمك وكلمة السر اللذين وصلاك برسالة قصيرة. صاحب المدرسة يكتب رقم هاتفه.',
            ),
      children: [
        if (setup) ...[
          ClayTextField(
            controller: _name,
            label: tr('اسمك'),
            error: _nameError,
            textInputAction: TextInputAction.next,
          ),
          const SizedBox(height: ClaySpacing.md),
        ],
        ClayTextField(
          controller: _email,
          label: setup ? tr('رقم الهاتف') : tr('الاسم'),
          hint: setup ? '0550123456' : tr('اسمك كما سُجّل في المدرسة'),
          error: _emailError,
          keyboardType: setup ? TextInputType.phone : TextInputType.text,
          textDirection: setup ? TextDirection.ltr : null,
          textInputAction: TextInputAction.next,
        ),
        const SizedBox(height: ClaySpacing.md),
        ClayTextField(
          controller: _password,
          label: tr('كلمة السر'),
          error: _passwordError,
          obscureText: !_showPassword,
          textDirection: TextDirection.ltr,
          suffix: visibility,
          textInputAction: setup ? TextInputAction.next : TextInputAction.done,
          onSubmitted: setup ? null : (_) => _submit(setup: false),
        ),
        if (setup) ...[
          const SizedBox(height: ClaySpacing.md),
          ClayTextField(
            controller: _confirm,
            label: tr('تأكيد كلمة السر'),
            error: _confirmError,
            obscureText: !_showPassword,
            textDirection: TextDirection.ltr,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _submit(setup: true),
          ),
        ],
        const SizedBox(height: ClaySpacing.xl),
        if (_formError != null) FormErrorText(_formError!),
        ClayButton(
          label: setup ? tr('إنشاء الحساب') : tr('دخول'),
          expand: true,
          loading: _busy,
          onPressed: () => _submit(setup: setup),
        ),
        if (!setup && !runtime.isLocalMode && runtime.config.isConfigured)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton(
              onPressed: _busy
                  ? null
                  : () => showPasswordRecoveryDialog(
                      context,
                      schoolUrl: runtime.config.supabaseUrl,
                      schoolKey: runtime.config.supabaseAnonKey,
                    ),
              child: Text(tr('نسيت كلمة السر؟')),
            ),
          ),
        if (!setup &&
            widget.app == AppIdentity.student &&
            ref.watch(visitorAvailableProvider)) ...[
          const SizedBox(height: ClaySpacing.md),
          ClayButton(
            label: tr('تصفّح المدرسة كزائر'),
            kind: ClayButtonKind.secondary,
            expand: true,
            onPressed: _busy
                ? null
                : () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const VisitorScreen(),
                    ),
                  ),
          ),
        ],
        if (runtime.isLocalMode) ...[
          const SizedBox(height: ClaySpacing.lg),
          Center(
            child: ClayBadge(
              label: tr('وضع محلي: دون خادم'),
              tone: ClayTone.info,
            ),
          ),
        ],
        if (_canChangeSchool(context)) ...[
          const SizedBox(height: ClaySpacing.lg),
          Center(
            child: TextButton(
              onPressed: _busy ? null : () => _changeSchool(context),
              child: Text(_changeSchoolLabel(context)),
            ),
          ),
        ],
        if (SchoolBootstrap.connectionOf(context) != null) ...[
          const SizedBox(height: ClaySpacing.sm),
          Center(
            child: TextButton(
              onPressed: _busy ? null : () => runDeviceReset(context, ref),
              child: Text(tr('مسح بيانات هذا الجهاز')),
            ),
          ),
        ],
      ],
    );
  }

  /// يظهر الرابط حين يستطيع المستخدم تغيير مدرسة جهازه دون دخول: أخطأ في اختيارها من
  /// الدليل، أو ربط الجهاز برمز قديم أو بمدرسة غيرها فيحتاج إعادة الربط. لا يظهر في بناء
  /// مضمَّن الإعداد ولا في المعاينة المحلية.
  bool _canChangeSchool(BuildContext context) {
    final connection = SchoolBootstrap.connectionOf(context);
    return connection != null &&
        connection.canChangeSchool &&
        !ref.read(runtimeProvider).isLocalMode;
  }

  /// مع الدليل «تغيير المدرسة»، ومع الربط بالرمز «ربط الجهاز بمدرسة أخرى».
  String _changeSchoolLabel(BuildContext context) =>
      SchoolBootstrap.connectionOf(context)?.usesDirectory ?? false
      ? tr('تغيير المدرسة')
      : tr('ربط الجهاز بمدرسة أخرى');

  Future<void> _changeSchool(BuildContext context) async {
    final connection = SchoolBootstrap.connectionOf(context);
    if (connection == null) return;
    await connection.leaveSchool();
  }
}

/// تغيير كلمة السر المولَّدة عند أول دخول (إجباري قبل استعمال التطبيق).
class ChangePasswordScreen extends ConsumerStatefulWidget {
  const ChangePasswordScreen({required this.app, super.key});

  final AppIdentity app;

  @override
  ConsumerState<ChangePasswordScreen> createState() =>
      _ChangePasswordScreenState();
}

class _ChangePasswordScreenState extends ConsumerState<ChangePasswordScreen> {
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  bool _busy = false;
  bool _showPassword = false;
  String? _formError;
  String? _passwordError;
  String? _confirmError;

  @override
  void dispose() {
    _password.dispose();
    _confirm.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    final passwordProblem = LoginCredentials.passwordProblem(_password.text);
    final confirmProblem = _confirm.text != _password.text
        ? tr('كلمتا السر غير متطابقتين')
        : null;
    setState(() {
      _passwordError = passwordProblem;
      _confirmError = confirmProblem;
      _formError = null;
    });
    if (passwordProblem != null || confirmProblem != null) return;
    setState(() => _busy = true);
    try {
      await ref
          .read(runtimeProvider)
          .auth
          .changePassword(newPassword: _password.text);
    } on AuthFailureException catch (e) {
      if (mounted) setState(() => _formError = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return AuthScaffold(
      app: widget.app,
      title: tr('اختر كلمة سر جديدة'),
      subtitle: tr(
        'كلمة السر التي وصلتك مؤقتة. اختر كلمة سر خاصة بك ({0} رموز على الأقل).',
        [LoginCredentials.minPasswordLength],
      ),
      children: [
        ClayTextField(
          controller: _password,
          label: tr('كلمة السر الجديدة'),
          error: _passwordError,
          obscureText: !_showPassword,
          textDirection: TextDirection.ltr,
          textInputAction: TextInputAction.next,
          suffix: IconButton(
            tooltip: _showPassword
                ? tr('إخفاء كلمة السر')
                : tr('إظهار كلمة السر'),
            icon: ClayIcon(
              _showPassword
                  ? Icons.visibility_off_outlined
                  : Icons.visibility_outlined,
              color: p.textMuted,
            ),
            onPressed: () => setState(() => _showPassword = !_showPassword),
          ),
        ),
        const SizedBox(height: ClaySpacing.md),
        ClayTextField(
          controller: _confirm,
          label: tr('تأكيد كلمة السر'),
          error: _confirmError,
          obscureText: !_showPassword,
          textDirection: TextDirection.ltr,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => _submit(),
        ),
        const SizedBox(height: ClaySpacing.xl),
        if (_formError != null) FormErrorText(_formError!),
        ClayButton(
          label: tr('حفظ ومتابعة'),
          expand: true,
          loading: _busy,
          onPressed: _submit,
        ),
        const SizedBox(height: ClaySpacing.md),
        ClayButton(
          label: tr('خروج'),
          kind: ClayButtonKind.secondary,
          expand: true,
          onPressed: _busy
              ? null
              : () => ref.read(pushNotificationsProvider).signOut(),
        ),
      ],
    );
  }
}
