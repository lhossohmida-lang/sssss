import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:school_core/school_core.dart';

import '../clay/clay_button.dart';
import '../clay/clay_container.dart';
import '../clay/clay_display.dart';
import '../clay/clay_icons.dart';
import '../clay/clay_inputs.dart';
import '../clay/clay_overlays.dart';
import '../theme/clay_theme.dart';
import '../theme/clay_tokens.dart';
import '../tutorial/tutorial_screens.dart';
import 'app_updater.dart';
import 'device_reset.dart';
import 'language_choice.dart';
import 'pairing_screens.dart';
import 'providers.dart';
import 'school_bootstrap.dart';
import 'school_reset_flow.dart';
import 'trial_recovery_dialog.dart';

/// الخروج بعد التأكيد (من «حسابي» ومن القائمة الجانبية). ما لم يصل إلى المدرسة بعد يُقال قبل الخروج لا بعده.
Future<void> confirmSignOut(BuildContext context, WidgetRef ref) async {
  final unsent = await countUnsyncedChanges(ref.read(runtimeProvider).db);
  if (!context.mounted) return;
  final ok = await showClayConfirm(
    context,
    title: tr('الخروج'),
    message: [
      tr('سيُطلب منك اسمك (أو رقم هاتفك) وكلمة السر عند الدخول من جديد.'),
      if (unsent > 0 && !ref.read(runtimeProvider).isLocalMode)
        tr(
          'على هذا الجهاز {0} تغيير لم يصل إلى المدرسة بعد. الأحسن أن تتصل بالإنترنت قبل الخروج حتى يُرسل؛ وإن خرجت الآن يبقى محفوظاً هنا حتى تعود بحسابك.',
          [unsent],
        ),
    ].join('\n\n'),
    confirmLabel: tr('خروج'),
  );
  if (ok) await ref.read(pushNotificationsProvider).signOut();
}

/// سطر في بطاقة الحساب: عنوانه وقيمته.
typedef AccountDetail = ({String label, String value});

/// «حسابي»: بيانات صاحب الجلسة (الاسم والدور ورقم الدخول وما تضيفه الشاشة
/// المستضيفة)، وتغيير كلمة السر بعد التحقق من الحالية، والخروج.
///
/// مشتركة بين التطبيقات الثلاثة؛ كل تطبيق يمرّر [details] و[photo] من بياناته.
class AccountScreen extends ConsumerWidget {
  const AccountScreen({
    this.details = const [],
    this.photo,
    this.cards = const [],
    super.key,
  });

  /// بطاقات صاحب الحساب برمز QR (بطاقة الأستاذ، وبطاقة كل ابن للوليّ) تظهر تحت رأس الصفحة.
  final List<Widget> cards;

  /// بيانات إضافية تُعرض بعد رقم الدخول (هاتف، أبناء...).
  final List<AccountDetail> details;

  /// صورة صاحب الحساب إن وُجدت.
  final ImageProvider? photo;

  Future<void> _changePassword(BuildContext context, WidgetRef ref) async {
    final changed = await showClayDialog<bool>(
      context,
      title: tr('تغيير كلمة السر'),
      content: const _PasswordForm(),
    );
    if (changed == true && context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(tr('تم تغيير كلمة السر'))));
    }
  }

  Future<void> _changeLogin(BuildContext context, WidgetRef ref) async {
    final changed = await showClayDialog<bool>(
      context,
      title: tr('تغيير رقم الدخول'),
      content: const _LoginPhoneForm(),
    );
    if (changed == true && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(tr('تم تغيير رقم الدخول، استعمله في المرة القادمة')),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = Theme.of(context).textTheme;
    final p = context.palette;
    final session = ref.watch(sessionProvider.select((s) => s.value));
    final school = ref.watch(schoolNameProvider).value ?? '';
    if (session == null) return const SizedBox.shrink();
    final rows = <AccountDetail>[
      (
        label: LoginCredentials.isNameEmail(session.email)
            ? tr('اسم الدخول')
            : tr('رقم الدخول'),
        value: LoginCredentials.displayLogin(
          session.email,
          name: session.account.displayName,
        ),
      ),
      ...details,
      if (school.isNotEmpty) (label: tr('المدرسة'), value: school),
    ];
    return ListView(
      padding: const EdgeInsets.all(ClaySpacing.screenPadding),
      children: [
        ClayCard(
          child: Column(
            children: [
              ClayAvatar(name: session.displayName, image: photo, size: 88),
              const SizedBox(height: ClaySpacing.md),
              Text(session.displayName, style: text.titleLarge),
              Text(
                tr(session.role.label),
                style: text.bodyMedium!.copyWith(color: p.textMuted),
              ),
            ],
          ),
        ),
        for (final card in cards) ...[
          const SizedBox(height: ClaySpacing.md),
          card,
        ],
        const SizedBox(height: ClaySpacing.md),
        ClayCard(
          flat: true,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final row in rows)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: ClaySpacing.xs),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        row.label,
                        style: text.bodySmall!.copyWith(color: p.textMuted),
                      ),
                      Directionality(
                        textDirection: TextDirection.ltr,
                        child: Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: Text(row.value, style: text.bodyLarge),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: ClaySpacing.xl),
        const SchoolConnectionSection(),
        ClayCard(
          flat: true,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(tr('التحديث'), style: text.titleSmall),
              const SizedBox(height: ClaySpacing.sm),
              const UpdateSection(),
            ],
          ),
        ),
        const SizedBox(height: ClaySpacing.md),
        ClayCard(
          flat: true,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(tr('اللغة'), style: text.titleSmall),
              const SizedBox(height: ClaySpacing.sm),
              const LanguageChoice(),
            ],
          ),
        ),
        const SizedBox(height: ClaySpacing.md),
        ClayButton(
          label: tr('دليل الاستخدام'),
          icon: ClayIcons.help,
          kind: ClayButtonKind.secondary,
          expand: true,
          onPressed: () => context.push(HelpRoutes.list),
        ),
        const SizedBox(height: ClaySpacing.md),
        ClayButton(
          label: tr('تغيير كلمة السر'),
          icon: ClayIcons.edit,
          kind: ClayButtonKind.secondary,
          expand: true,
          onPressed: () => _changePassword(context, ref),
        ),
        // صاحب المدرسة: رقم دخوله هاتفه ويغيّره بنفسه (ومعه عامل لم يُحوَّل بعد إلى الاسم).
        if (session.role == UserRole.owner ||
            (session.role == UserRole.worker &&
                LoginCredentials.phoneOfEmail(session.email) != null)) ...[
          const SizedBox(height: ClaySpacing.md),
          ClayButton(
            label: tr('تغيير رقم الدخول'),
            icon: ClayIcons.edit,
            kind: ClayButtonKind.secondary,
            expand: true,
            onPressed: () => _changeLogin(context, ref),
          ),
        ],
        // صاحب المدرسة على خادم: مسح مدرستها كلها من الخادم ومن كل الأجهزة وإعادتها جديدة.
        if (session.role == UserRole.owner &&
            ref.watch(runtimeProvider).schoolReset != null) ...[
          const SizedBox(height: ClaySpacing.md),
          ClayButton(
            label: tr('إعادة تعيين بيانات المصنع'),
            icon: Icons.delete_forever_outlined,
            kind: ClayButtonKind.danger,
            expand: true,
            onPressed: () => runSchoolReset(context, ref),
          ),
        ],
        // داخل التطبيقات الفعلية فقط (يغيب خارج جذر المدرسة كما في بعض الاختبارات).
        if (SchoolBootstrap.connectionOf(context) != null) ...[
          const SizedBox(height: ClaySpacing.md),
          ClayButton(
            label: tr('مسح بيانات هذا الجهاز'),
            icon: Icons.restart_alt_outlined,
            kind: ClayButtonKind.secondary,
            expand: true,
            onPressed: () => runDeviceReset(context, ref),
          ),
        ],
        const SizedBox(height: ClaySpacing.md),
        ClayButton(
          label: tr('خروج'),
          icon: ClayIcons.logout,
          kind: ClayButtonKind.danger,
          expand: true,
          onPressed: () => confirmSignOut(context, ref),
        ),
      ],
    );
  }
}

/// نموذج تغيير كلمة السر: الحالية والجديدة وتأكيدها، وأخطاؤها على حقولها.
class _PasswordForm extends ConsumerStatefulWidget {
  const _PasswordForm();

  @override
  ConsumerState<_PasswordForm> createState() => _PasswordFormState();
}

class _PasswordFormState extends ConsumerState<_PasswordForm> {
  final _current = TextEditingController();
  final _new = TextEditingController();
  final _confirm = TextEditingController();
  bool _busy = false;
  bool _show = false;
  String? _currentError;
  String? _newError;
  String? _confirmError;
  String? _formError;

  @override
  void dispose() {
    _current.dispose();
    _new.dispose();
    _confirm.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    final newProblem = LoginCredentials.passwordProblem(_new.text);
    final confirmProblem = _confirm.text != _new.text
        ? tr('كلمتا السر غير متطابقتين')
        : null;
    setState(() {
      _currentError = _current.text.isEmpty
          ? tr('أدخل كلمة السر الحالية')
          : null;
      _newError = newProblem;
      _confirmError = confirmProblem;
      _formError = null;
    });
    if (_currentError != null || newProblem != null || confirmProblem != null) {
      return;
    }
    setState(() => _busy = true);
    try {
      await ref
          .read(runtimeProvider)
          .auth
          .updatePassword(
            currentPassword: _current.text,
            newPassword: _new.text,
          );
      if (mounted) Navigator.of(context).pop(true);
    } on AuthFailureException catch (e) {
      if (!mounted) return;
      setState(() {
        switch (e.failure) {
          case AuthFailure.invalidCredentials:
            _currentError = e.message;
          case AuthFailure.weakPassword:
            _newError = e.message;
          default:
            _formError = e.message;
        }
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final text = Theme.of(context).textTheme;
    final session = ref.watch(sessionProvider.select((s) => s.value));
    // في التجربة وحدها: صاحب المدرسة لا أحد فوقه يضبط له كلمة جديدة.
    final recover = session?.role == UserRole.owner
        ? trialRecoveryOpener(context, ref, accountId: session!.accountId)
        : null;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ClayTextField(
          controller: _current,
          label: tr('كلمة السر الحالية'),
          error: _currentError,
          obscureText: !_show,
          textDirection: TextDirection.ltr,
          textInputAction: TextInputAction.next,
        ),
        if (recover != null)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton(
              onPressed: _busy
                  ? null
                  : () {
                      Navigator.of(context).pop(false);
                      recover();
                    },
              child: Text(tr('نسيت كلمة السر؟')),
            ),
          ),
        const SizedBox(height: ClaySpacing.md),
        ClayTextField(
          controller: _new,
          label: tr('كلمة السر الجديدة'),
          error: _newError,
          obscureText: !_show,
          textDirection: TextDirection.ltr,
          textInputAction: TextInputAction.next,
          suffix: IconButton(
            tooltip: _show ? tr('إخفاء كلمة السر') : tr('إظهار كلمة السر'),
            icon: ClayIcon(
              _show ? Icons.visibility_off_outlined : Icons.visibility_outlined,
              color: p.textMuted,
            ),
            onPressed: () => setState(() => _show = !_show),
          ),
        ),
        const SizedBox(height: ClaySpacing.md),
        ClayTextField(
          controller: _confirm,
          label: tr('تأكيد كلمة السر الجديدة'),
          error: _confirmError,
          obscureText: !_show,
          textDirection: TextDirection.ltr,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => _submit(),
        ),
        if (_formError != null)
          Padding(
            padding: const EdgeInsets.only(top: ClaySpacing.sm),
            child: Text(
              _formError!,
              style: text.bodySmall!.copyWith(color: p.status.danger),
            ),
          ),
        const SizedBox(height: ClaySpacing.lg),
        ClayButton(
          label: tr('حفظ'),
          expand: true,
          loading: _busy,
          onPressed: _submit,
        ),
        const SizedBox(height: ClaySpacing.sm),
        ClayButton(
          label: tr('إلغاء'),
          kind: ClayButtonKind.secondary,
          expand: true,
          onPressed: _busy ? null : () => Navigator.of(context).pop(false),
        ),
      ],
    );
  }
}

/// نموذج تغيير رقم الدخول: الهاتف الجديد وكلمة السر الحالية للتحقق.
class _LoginPhoneForm extends ConsumerStatefulWidget {
  const _LoginPhoneForm();

  @override
  ConsumerState<_LoginPhoneForm> createState() => _LoginPhoneFormState();
}

class _LoginPhoneFormState extends ConsumerState<_LoginPhoneForm> {
  final _phone = TextEditingController();
  final _password = TextEditingController();
  bool _busy = false;
  bool _show = false;
  String? _phoneError;
  String? _passwordError;
  String? _formError;

  @override
  void dispose() {
    _phone.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    final phoneProblem = _phone.text.contains('@')
        ? tr('أدخل رقم هاتف لا بريداً إلكترونياً')
        : PhoneNumbers.isValid(_phone.text)
        ? null
        : _phone.text.trim().isEmpty
        ? tr('أدخل رقم الهاتف')
        : tr('رقم الهاتف غير صحيح: يبدأ بـ 05 أو 06 أو 07 ويتبعه 8 أرقام');
    setState(() {
      _phoneError = phoneProblem;
      _passwordError = _password.text.isEmpty
          ? tr('أدخل كلمة السر الحالية')
          : null;
      _formError = null;
    });
    if (_phoneError != null || _passwordError != null) return;
    setState(() => _busy = true);
    try {
      await ref
          .read(runtimeProvider)
          .auth
          .changeLoginPhone(
            currentPassword: _password.text,
            newPhone: _phone.text,
          );
      if (mounted) Navigator.of(context).pop(true);
    } on AuthFailureException catch (e) {
      if (!mounted) return;
      setState(() {
        switch (e.failure) {
          case AuthFailure.invalidCredentials:
            _passwordError = e.message;
          case AuthFailure.invalidEmail:
            _phoneError = e.message;
          default:
            _formError = e.message;
        }
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final text = Theme.of(context).textTheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          tr(
            'رقم دخولك هو رقم هاتفك. اكتب الرقم الجديد، وسيُطلب منك من الآن في تسجيل الدخول.',
          ),
          style: text.bodySmall!.copyWith(color: p.textMuted),
        ),
        const SizedBox(height: ClaySpacing.md),
        ClayTextField(
          controller: _phone,
          label: tr('رقم الهاتف الجديد'),
          hint: '0550123456',
          error: _phoneError,
          keyboardType: TextInputType.phone,
          textDirection: TextDirection.ltr,
          textInputAction: TextInputAction.next,
        ),
        const SizedBox(height: ClaySpacing.md),
        ClayTextField(
          controller: _password,
          label: tr('كلمة السر الحالية'),
          error: _passwordError,
          obscureText: !_show,
          textDirection: TextDirection.ltr,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => _submit(),
          suffix: IconButton(
            tooltip: _show ? tr('إخفاء كلمة السر') : tr('إظهار كلمة السر'),
            icon: ClayIcon(
              _show ? Icons.visibility_off_outlined : Icons.visibility_outlined,
              color: p.textMuted,
            ),
            onPressed: () => setState(() => _show = !_show),
          ),
        ),
        if (_formError != null)
          Padding(
            padding: const EdgeInsets.only(top: ClaySpacing.sm),
            child: Text(
              _formError!,
              style: text.bodySmall!.copyWith(color: p.status.danger),
            ),
          ),
        const SizedBox(height: ClaySpacing.lg),
        ClayButton(
          label: tr('حفظ'),
          expand: true,
          loading: _busy,
          onPressed: _submit,
        ),
        const SizedBox(height: ClaySpacing.sm),
        ClayButton(
          label: tr('إلغاء'),
          kind: ClayButtonKind.secondary,
          expand: true,
          onPressed: _busy ? null : () => Navigator.of(context).pop(false),
        ),
      ],
    );
  }
}
