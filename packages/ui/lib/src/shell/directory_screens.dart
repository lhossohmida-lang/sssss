import 'dart:async';

import 'package:flutter/material.dart';
import 'package:school_core/school_core.dart';

import '../clay/clay_button.dart';
import '../clay/clay_icons.dart';
import '../clay/clay_inputs.dart';
import '../clay/clay_overlays.dart';
import '../theme/clay_theme.dart';
import '../theme/clay_tokens.dart';
import 'auth_scaffold.dart';
import 'license_gate.dart';
import 'pairing_screens.dart';
import 'qr_scanning.dart';

String get _connectFailure =>
    tr('تعذّر تشغيل التطبيق على هذه المدرسة، تحقق من الإنترنت ثم أعد المحاولة');

/// الدخول قبل أن يعرف الجهاز مدرسته: الاسم وكلمة السر فقط، في التطبيقات الثلاثة. يدلّ الدليل على خادم المدرسة
/// من بصمة الاسم، ثم تتحقق خدمة دخول المدرسة نفسها من كلمة السر، فيرتبط الجهاز بها ويدخل. لا تظهر أسماء مدارس.
///
/// اسم وكلمة سر يفتحان مدرستين: يُطلب رمز المدرسة ولا تُختار واحدة. وإن أطفأ المطوّر هذه الطريقة في الدليل عادت القديمة:
/// رقم صاحب المدرسة، وقائمة المدارس لغيره.
class DirectorySignInScreen extends StatefulWidget {
  const DirectorySignInScreen({
    required this.app,
    required this.directory,
    required this.onSignIn,
    required this.onPick,
    this.passwordCheck,
    this.cameraFactory,
    this.trialOffer,
    this.onTrial,
    this.header,
    this.trialLink,
    super.key,
  });

  final AppIdentity app;
  final SchoolDirectory directory;

  /// خدمة دخول المدرسة؛ الافتراضي سؤالها مباشرة.
  final SchoolPasswordCheck? passwordCheck;

  /// يربط الجهاز بمدرسة رمز كتبه المستخدم أو مسحه، ثم تظهر شاشة دخولها.
  final Future<void> Function(SchoolPairing school) onPick;

  /// كاميرا مسح رمز المدرسة؛ `null` حيث لا كاميرا.
  final QrCodeSource Function()? cameraFactory;

  /// يُستدعى بعد معرفة المدرسة: يربط الجهاز بها ثم يدخل بالبيانات. ما يرميه
  /// يظهر خطأً على الشاشة.
  final Future<void> Function(
    DirectorySchool school,
    String login,
    String password,
    OpenedSession? opened,
  )
  onSignIn;

  /// «تجريب البرنامج»؛ `null` يخفي الزر.
  final TrialOffer? trialOffer;
  final Future<void> Function()? onTrial;

  /// فوق الحقول (بطاقة «مدرستك جاهزة» لمن حُوِّلت تجربته).
  final Widget? header;

  /// تحت «تجريب البرنامج» («ربط تجربة الجهاز»).
  final Widget? trialLink;

  @override
  State<DirectorySignInScreen> createState() => _DirectorySignInScreenState();
}

class _DirectorySignInScreenState extends State<DirectorySignInScreen> {
  late final SchoolPasswordCheck _check =
      widget.passwordCheck ?? HttpSchoolPasswordCheck();
  final _phone = TextEditingController();
  final _password = TextEditingController();
  bool _busy = false;
  bool _showPassword = false;
  String? _phoneError;
  String? _passwordError;
  String? _formError;

  @override
  void dispose() {
    _phone.dispose();
    _password.dispose();
    super.dispose();
  }

  String? _phoneProblem() {
    final text = _phone.text.trim();
    if (text.contains('@')) return tr('أدخل اسمك لا بريداً إلكترونياً');
    return LoginCredentials.identifierProblem(text);
  }

  Future<DirectorySchool?> _choose(List<DirectorySchool> schools) =>
      showClayDialog<DirectorySchool>(
        context,
        title: tr('اختر المدرسة'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(tr('أي مدرسة تريد؟')),
            const SizedBox(height: ClaySpacing.md),
            for (final school in schools) ...[
              ClayButton(
                label: school.name,
                kind: ClayButtonKind.secondary,
                expand: true,
                onPressed: () => Navigator.of(context).pop(school),
              ),
              const SizedBox(height: ClaySpacing.sm),
            ],
          ],
        ),
      );

  Future<void> _submit() async {
    if (_busy) return;
    final phoneProblem = _phoneProblem();
    final passwordProblem = _password.text.isEmpty
        ? tr('أدخل كلمة السر')
        : null;
    setState(() {
      _phoneError = phoneProblem;
      _passwordError = passwordProblem;
      _formError = null;
    });
    if (phoneProblem != null || passwordProblem != null) return;

    setState(() => _busy = true);
    try {
      final byPhone = PhoneNumbers.isValid(_phone.text);
      final candidates = await widget.directory.resolveByLogin(
        LoginCredentials.emailFromIdentifier(_phone.text)!,
      );
      if (!mounted) return;
      if (candidates != null) {
        // رقم صاحب المدرسة معروف في الدليل من قبل: يُسأل أيضاً عن مدرسة لم تكتمل بصماتها بعد.
        final byStaff = byPhone
            ? await widget.directory.resolveByPhone(_phone.text)
            : const <DirectorySchool>[];
        if (!mounted) return;
        await _unified(
          {
            for (final school in [...candidates, ...byStaff])
              school.url: school,
          }.values.toList(),
        );
        return;
      }
      // الطريقة القديمة: صاحب المدرسة برقمه تُعرف مدرسته؛ ومن يدخل باسمه يختارها من القائمة مرة واحدة.
      final schools = byPhone
          ? await widget.directory.resolveByPhone(_phone.text)
          : await widget.directory.listSchools();
      if (!mounted) return;
      if (schools.isEmpty) {
        setState(
          () => _formError = byPhone
              ? tr(
                  'هذا الرقم غير مسجّل في أي مدرسة. تأكد من الرقم، أو اطلب من مدرستك إضافة حسابك.',
                )
              : tr('لا مدارس في الدليل بعد.'),
        );
        return;
      }
      final school = schools.length == 1
          ? schools.single
          : await _choose(schools);
      if (school == null || !mounted) return;
      await widget.onSignIn(school, _phone.text, _password.text, null);
    } on DirectoryException catch (e) {
      if (mounted) setState(() => _formError = e.message);
    } on Object {
      if (mounted) setState(() => _formError = _connectFailure);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// يسأل خدمة دخول كل مدرسة محتملة عن كلمة السر. واحدة قبلت: يدخل إليها. أكثر من واحدة، أو واحدة قبلت وأخرى لم تجب:
  /// لا يُخمَّن.
  Future<void> _unified(List<DirectorySchool> candidates) async {
    final email = LoginCredentials.emailFromIdentifier(_phone.text)!;
    final password = _password.text;
    final answers = await Future.wait([
      for (final school in candidates)
        _check.check(school, email: email, password: password),
    ]);
    final accepted = {
      for (final (i, answer) in answers.indexed)
        if (answer is PasswordAccepted) candidates[i]: answer.session,
    };
    final silent = answers.any((a) => a is PasswordUnreachable);
    DirectorySchool? chosen;
    if (accepted.length == 1 && !silent) {
      chosen = accepted.keys.single;
    } else if (accepted.length > 1 && mounted) {
      chosen = await showDialog<DirectorySchool>(
        context: context,
        builder: (_) => _SchoolCodeDialog(
          message: tr(
            'اسمك وكلمة سرك في أكثر من مدرسة. اكتب رمز المدرسة التي تريدها، تعطيه لك إدارتها.',
          ),
          resolve: (code) async {
            final school = await widget.directory.resolveByCode(code);
            return accepted.keys
                .where((known) => known.url == school?.url)
                .firstOrNull;
          },
        ),
      );
    }
    for (final MapEntry(key: school, value: session) in accepted.entries) {
      if (school != chosen) unawaited(_check.close(school, session));
    }
    if (!mounted) return;
    if (chosen != null) {
      await widget.onSignIn(chosen, _phone.text, password, accepted[chosen]);
      return;
    }
    if (accepted.length > 1) return;
    setState(
      () => _formError = switch (null) {
        _ when silent => tr(
          'لم تجب خدمة الدخول. تحقق من الإنترنت ثم أعد المحاولة، أو ادخل برمز المدرسة.',
        ),
        _ when answers.any((a) => a is PasswordLimited) => tr(
          DirectoryFailure.rateLimited.message,
        ),
        // جواب واحد: اسم لا وجود له كاسم أُخطئت كلمة سره.
        _ => tr('الاسم أو كلمة السر غير صحيحة'),
      },
    );
  }

  /// «عندي رمز المدرسة»: للزائر، ولمن لم يدلّ عليه الدليل.
  Future<void> _byCode() async {
    if (_busy) return;
    final school = await showDialog<SchoolPairing>(
      context: context,
      builder: (_) => _SchoolCodeDialog(
        message: tr('اكتب رمز المدرسة الذي أعطته لك إدارتها.'),
        cameraFactory: widget.cameraFactory,
        resolve: (code) async =>
            (await widget.directory.resolveByCode(code))?.toPairing(),
      ),
    );
    if (school == null || !mounted) return;
    setState(() {
      _busy = true;
      _formError = null;
    });
    try {
      await widget.onPick(school);
    } on Object {
      if (mounted) setState(() => _formError = _connectFailure);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _trial() async {
    final action = widget.onTrial;
    if (action == null || _busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } on TrialStartRefused catch (e) {
      if (mounted) setState(() => _formError = e.message);
    } on Object {
      if (mounted) setState(() => _formError = _connectFailure);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return AuthScaffold(
      app: widget.app,
      title: tr('تسجيل الدخول'),
      subtitle: widget.app == AppIdentity.admin
          ? tr('أدخل اسمك وكلمة السر. صاحب المدرسة يكتب رقم هاتفه.')
          : tr('أدخل اسمك وكلمة السر اللذين وصلاك برسالة قصيرة.'),
      children: [
        ?widget.header,
        ClayTextField(
          controller: _phone,
          label: tr('الاسم'),
          hint: tr('اسمك كما سُجّل في المدرسة'),
          error: _phoneError,
          textInputAction: TextInputAction.next,
        ),
        const SizedBox(height: ClaySpacing.md),
        ClayTextField(
          controller: _password,
          label: tr('كلمة السر'),
          error: _passwordError,
          obscureText: !_showPassword,
          textDirection: TextDirection.ltr,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => _submit(),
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
        const SizedBox(height: ClaySpacing.xl),
        if (_formError != null) FormErrorText(_formError!),
        ClayButton(
          label: tr('دخول'),
          expand: true,
          loading: _busy,
          onPressed: _submit,
        ),
        const SizedBox(height: ClaySpacing.sm),
        Center(
          child: TextButton(
            key: const Key('school-code'),
            onPressed: _busy ? null : _byCode,
            child: Text(tr('عندي رمز المدرسة')),
          ),
        ),
        if (widget.onTrial != null && widget.trialOffer != null) ...[
          const SizedBox(height: ClaySpacing.lg),
          TrialEntry(offer: widget.trialOffer!, busy: _busy, onStart: _trial),
        ],
        if (widget.onTrial != null) ?widget.trialLink,
      ],
    );
  }
}

/// يطلب رمز المدرسة ويعيد ما يدلّ عليه [resolve]؛ رمز لا يدلّ على شيء يبقى الحوار مفتوحاً برسالة.
class _SchoolCodeDialog<T extends Object> extends StatefulWidget {
  const _SchoolCodeDialog({
    required this.message,
    required this.resolve,
    this.cameraFactory,
  });

  final String message;
  final Future<T?> Function(String code) resolve;

  /// مسح رمز QR الذي تعرضه الإدارة: يحمل المدرسة نفسها.
  final QrCodeSource Function()? cameraFactory;

  @override
  State<_SchoolCodeDialog<T>> createState() => _SchoolCodeDialogState<T>();
}

class _SchoolCodeDialogState<T extends Object>
    extends State<_SchoolCodeDialog<T>> {
  final _code = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    if (_code.text.trim().isEmpty) {
      setState(() => _error = tr('اكتب رمز المدرسة'));
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    String? problem;
    T? found;
    try {
      found = await widget.resolve(_code.text);
      if (found == null) problem = tr('رمز غير صحيح. راجعه مع إدارة المدرسة.');
    } on DirectoryException catch (e) {
      problem = e.message;
    }
    if (!mounted) return;
    if (found != null) {
      Navigator.of(context).pop(found);
      return;
    }
    setState(() {
      _busy = false;
      _error = problem;
    });
  }

  Future<void> _scan() async {
    final school = await Navigator.of(context).push<SchoolPairing>(
      MaterialPageRoute(
        builder: (_) => PairingScannerScreen(source: widget.cameraFactory!()),
      ),
    );
    if (school != null && mounted) Navigator.of(context).pop(school);
  }

  @override
  Widget build(BuildContext context) => ClayDialog(
    title: tr('رمز المدرسة'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(widget.message),
        const SizedBox(height: ClaySpacing.md),
        ClayTextField(
          key: const Key('school-code-field'),
          controller: _code,
          label: tr('رمز المدرسة'),
          hint: 'ABC234',
          error: _error,
          autofocus: true,
          textDirection: TextDirection.ltr,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => _submit(),
        ),
      ],
    ),
    actions: [
      ClayButton(label: tr('متابعة'), loading: _busy, onPressed: _submit),
      if (widget.cameraFactory != null)
        ClayButton(
          label: tr('مسح رمز QR'),
          icon: ClayIcons.scan,
          kind: ClayButtonKind.secondary,
          onPressed: _busy ? null : _scan,
        ),
      ClayButton(
        label: tr('إلغاء'),
        kind: ClayButtonKind.secondary,
        onPressed: () => Navigator.of(context).pop(),
      ),
    ],
  );
}

/// الطريقة القديمة (يعيدها زر الرجوع في الدليل): قائمة المدارس المُعلنة في الدليل، يضغط المستخدم
/// مدرسته ثم يسجّل الدخول باسمه وكلمة سره. ينجح الدخول إن كان حسابه
/// في تلك المدرسة، وإلا يرفضه خادمها.
class SchoolPickerScreen extends StatefulWidget {
  const SchoolPickerScreen({
    required this.app,
    required this.directory,
    required this.onPick,
    super.key,
  });

  final AppIdentity app;
  final SchoolDirectory directory;

  /// يُستدعى بالمدرسة المختارة: يربط الجهاز بها ويشغّل التطبيق. ما يرميه
  /// يظهر خطأً على الشاشة.
  final Future<void> Function(DirectorySchool school) onPick;

  @override
  State<SchoolPickerScreen> createState() => _SchoolPickerScreenState();
}

class _SchoolPickerScreenState extends State<SchoolPickerScreen> {
  late Future<List<DirectorySchool>> _schools = widget.directory.listSchools();
  final _search = TextEditingController();
  String _query = '';
  bool _busy = false;
  String? _error;

  /// تظهر خانة البحث حين تكثر المدارس.
  static const int _searchFrom = 6;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _retry() {
    setState(() {
      _error = null;
      _schools = widget.directory.listSchools();
    });
  }

  Future<void> _pick(DirectorySchool school) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.onPick(school);
    } on Object {
      if (mounted) setState(() => _error = _connectFailure);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final text = Theme.of(context).textTheme;
    return AuthScaffold(
      app: widget.app,
      title: tr('اختر مدرستك'),
      subtitle: tr(
        'اضغط المدرسة التي تنتسب إليها، ثم سجّل الدخول باسمك وكلمة السر.',
      ),
      children: [
        FutureBuilder<List<DirectorySchool>>(
          future: _schools,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: ClaySpacing.xl),
                child: Center(
                  child: Semantics(
                    label: tr('جارٍ تحميل المدارس'),
                    child: CircularProgressIndicator(
                      strokeWidth: 3,
                      color: p.accent,
                    ),
                  ),
                ),
              );
            }
            final error = snapshot.error;
            if (error != null) {
              final message = error is DirectoryException
                  ? error.message
                  : tr(DirectoryFailure.unavailable.message);
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  FormErrorText(message),
                  ClayButton(
                    label: tr('إعادة المحاولة'),
                    expand: true,
                    onPressed: _retry,
                  ),
                ],
              );
            }
            final all = snapshot.data ?? const <DirectorySchool>[];
            if (all.isEmpty) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    tr(
                      'لا توجد مدارس في القائمة بعد. اطلب من مدرستك تفعيل التطبيق.',
                    ),
                    textAlign: TextAlign.center,
                    style: text.bodyMedium!.copyWith(color: p.textMuted),
                  ),
                  const SizedBox(height: ClaySpacing.md),
                  ClayButton(
                    label: tr('تحديث'),
                    kind: ClayButtonKind.secondary,
                    expand: true,
                    onPressed: _retry,
                  ),
                ],
              );
            }
            final query = _query.trim();
            final shown = query.isEmpty
                ? all
                : [
                    for (final school in all)
                      if (school.name.toLowerCase().contains(
                        query.toLowerCase(),
                      ))
                        school,
                  ];
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (all.length >= _searchFrom) ...[
                  ClayTextField(
                    controller: _search,
                    label: tr('ابحث عن مدرستك'),
                    onChanged: (value) => setState(() => _query = value),
                  ),
                  const SizedBox(height: ClaySpacing.md),
                ],
                if (_error != null) FormErrorText(_error!),
                if (shown.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      vertical: ClaySpacing.md,
                    ),
                    child: Text(
                      tr('لا مدرسة بهذا الاسم'),
                      textAlign: TextAlign.center,
                      style: text.bodyMedium!.copyWith(color: p.textMuted),
                    ),
                  ),
                for (final school in shown) ...[
                  ClayButton(
                    label: school.name,
                    kind: ClayButtonKind.secondary,
                    expand: true,
                    onPressed: _busy ? null : () => _pick(school),
                  ),
                  const SizedBox(height: ClaySpacing.sm),
                ],
              ],
            );
          },
        ),
      ],
    );
  }
}
