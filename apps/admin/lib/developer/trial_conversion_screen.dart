import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:school_core/school_core.dart';
import 'package:school_ui/school_ui.dart';

import 'developer_links.dart';
import 'developer_screen.dart';

/// معالج «تحويل التجربة إلى مدرسة نشطة» (§6 من الخطة): خطوات مرقّمة، لكل خطوة ماذا ولماذا، وأزرار اختصار تفتح الوجهة،
/// وأزرار نسخ للقيم الجاهزة، وخانة «تمّت».
///
/// التقدّم (قيم عامة وأرقام الخطوات) يُحفظ في الدليل فيُستأنف من أي جهاز. **لا تُحفظ أبداً** كلمات السر ولا رموز الوصول ولا
/// المفاتيح السرّية: ما يولَّد هنا يُنسخ الآن إلى GitHub ثم يُنسى بإغلاق الشاشة.
class TrialConversionScreen extends ConsumerStatefulWidget {
  const TrialConversionScreen({
    required this.account,
    required this.overview,
    required this.password,
    super.key,
  });

  final TrialAccount account;
  final DeveloperOverview overview;

  /// كلمة سر المطوّر (للدليل وحده، لا تُعرض).
  final String password;

  @override
  ConsumerState<TrialConversionScreen> createState() =>
      _TrialConversionScreenState();
}

/// عدد خطوات المعالج (من 0 إلى 13).
const int conversionSteps = 14;

class _TrialConversionScreenState extends ConsumerState<TrialConversionScreen> {
  late final TrialAccount _account = widget.account;
  late DeveloperOverview _overview = widget.overview;
  late Set<int> _done = {...widget.account.conversion.steps};
  late final _name = TextEditingController(
    text:
        widget.account.conversion.schoolName ?? widget.account.schoolName ?? '',
  );
  late final _slug = TextEditingController(
    text:
        widget.account.conversion.slug ??
        suggestSlug(
          widget.account.conversion.schoolName ??
              widget.account.schoolName ??
              widget.account.name ??
              '',
          taken: {for (final s in widget.overview.schools) s.slug},
        ),
  );
  late final _phone = TextEditingController(
    text: widget.account.conversion.ownerPhone ?? widget.account.phone ?? '',
  );
  late final _ref = TextEditingController(
    text: widget.account.conversion.projectRef ?? '',
  );
  late final _key = TextEditingController(
    text: widget.account.conversion.publishableKey ?? '',
  );
  late bool _listed = widget.account.conversion.listed ?? true;

  /// تولَّد في هذه الجلسة وتُنسى بإغلاقها.
  String? _dbPassword;
  String? _ownerPassword;

  String? _slugError;
  String? _phoneError;
  String? _refError;
  String? _keyError;
  String? _check;
  bool _busy = false;
  TrialConvertedSchool? _converted;

  @override
  void initState() {
    super.initState();
    _converted = widget.account.converted;
  }

  @override
  void dispose() {
    _name.dispose();
    _slug.dispose();
    _phone.dispose();
    _ref.dispose();
    _key.dispose();
    super.dispose();
  }

  DeveloperConsole? get _console => ref.read(developerConsoleProvider);
  UrlOpener get _open => ref.read(developerUrlOpenerProvider);

  String get slug => _slug.text.trim();
  String get projectRef => _ref.text.trim();
  String get supabaseUrl =>
      projectRef.isEmpty ? '' : 'https://$projectRef.supabase.co';

  DeveloperSchool? get _school {
    for (final s in _overview.schools) {
      if (s.slug == slug) return s;
    }
    return null;
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _copy(String value, String what) async {
    await Clipboard.setData(ClipboardData(text: value));
    _toast(tr('نُسخ {0}', [what]));
  }

  bool _validate() {
    final taken = {
      for (final s in _overview.schools)
        if (s.slug != _converted?.slug) s.slug,
    };
    setState(() {
      _slugError = !validSlug(slug)
          ? tr('حروف لاتينية صغيرة وأرقام و- (من 3 إلى 30)')
          : taken.contains(slug) && !_done.contains(9)
          ? tr('هذا الاسم مستعمل لمدرسة أخرى')
          : null;
      _phoneError = PhoneNumbers.isValid(_phone.text)
          ? null
          : tr('أدخل رقم هاتف صحيحاً (مثل 0550123456)');
      _refError = projectRef.isEmpty || validProjectRef(projectRef)
          ? null
          : tr('معرّف المشروع 20 حرفاً لاتينياً صغيراً');
      _keyError = _key.text.trim().isEmpty
          ? null
          : publishableKeyProblem(_key.text);
    });
    return _slugError == null &&
        _phoneError == null &&
        _refError == null &&
        _keyError == null;
  }

  TrialConversionProgress get _progress => TrialConversionProgress(
    slug: slug.isEmpty ? null : slug,
    schoolName: _name.text.trim().isEmpty ? null : _name.text.trim(),
    ownerPhone: _phone.text.trim().isEmpty
        ? null
        : PhoneNumbers.normalize(_phone.text),
    listed: _listed,
    projectRef: validProjectRef(projectRef) ? projectRef : null,
    publishableKey:
        _key.text.trim().isNotEmpty && publishableKeyProblem(_key.text) == null
        ? _key.text.trim()
        : null,
    steps: _done,
  );

  /// يحفظ التقدّم في الدليل (قيم عامة وخطوات فقط).
  Future<void> _save() async {
    final console = _console;
    if (console == null) return;
    try {
      final saved = await console.saveConversion(
        widget.password,
        _account.id,
        _progress,
      );
      if (mounted) setState(() => _done = {..._done, ...saved.steps});
    } on DeveloperException catch (e) {
      _toast(e.message);
    }
  }

  Future<void> _mark(int step, bool done) async {
    if (done && (step == 0 || step == 3 || step == 5) && !_validate()) return;
    setState(() {
      _done = {..._done};
      if (done) {
        _done.add(step);
      } else {
        _done.remove(step);
      }
    });
    await _save();
  }

  Future<void> _verify() async {
    final console = _console;
    if (console == null) return;
    setState(() => _busy = true);
    try {
      final overview = await console.overview(widget.password);
      if (!mounted) return;
      _overview = overview;
      final school = _school;
      setState(() {
        _check = school == null
            ? tr('لم تُسجَّل بعد؛ راجع تعليقات directory-register في GitHub.')
            : tr('سُجّلت المدرسة: شهر العربون حتى {0}', [
                _date(school.licenseUntil),
              ]);
      });
      if (school != null) await _mark(9, true);
    } on DeveloperException catch (e) {
      _toast(e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _convert() async {
    final console = _console;
    if (console == null || _school == null) {
      _toast(tr('تحقق من تسجيل المدرسة أولاً (الخطوة 9).'));
      return;
    }
    setState(() => _busy = true);
    try {
      final account = await console.convertTrial(
        widget.password,
        _account.id,
        slug,
      );
      if (!mounted) return;
      setState(() => _converted = account.converted);
      await _mark(10, true);
      _toast(
        tr('رُبط حساب التجربة بالمدرسة. ترى أجهزة الزبون «مدرستك جاهزة».'),
      );
    } on DeveloperException catch (e) {
      _toast(e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _deposit() async {
    final console = _console;
    final school = _school;
    if (console == null || school == null) {
      _toast(tr('تحقق من تسجيل المدرسة أولاً (الخطوة 9).'));
      return;
    }
    final ok = await showClayConfirm(
      context,
      title: tr('تسجيل العربون'),
      message: tr(
        'تُسجَّل دفعة عربون {0} لـ{1} دون تمديد الموعد: النشر أعطى المدرسة شهرها يوم تسجيلها.',
        [Money.format(LicenseTerms.deposit), school.name],
      ),
      confirmLabel: tr('سجّل'),
    );
    if (!ok) return;
    setState(() => _busy = true);
    try {
      await console.recordPayment(
        widget.password,
        slug: school.slug,
        amount: LicenseTerms.deposit,
        kind: PaymentKind.deposit,
        note: 'عربون (معالج تحويل التجربة)',
        extend: false,
      );
      _overview = await console.overview(widget.password);
      await _mark(11, true);
      _toast(tr('سُجّل العربون.'));
    } on DeveloperException catch (e) {
      _toast(e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// رسالة التسليم للزبون بالعربية دائماً (لغة الزبون، لا لغة واجهة المطوّر).
  String get _handoverMessage {
    final password = _ownerPassword;
    return [
      'السلام عليكم ${_account.name ?? ''}،',
      'مدرستك «${_name.text.trim()}» جاهزة.',
      'حمّل التطبيق من: ${DeveloperLinks.latestRelease}',
      'الدخول: رقم هاتفك ${PhoneNumbers.normalize(_phone.text)}',
      if (password != null)
        'كلمة السر الأولية: $password'
      else
        'كلمة السر: التي أرسلتها لك.',
      'افتح التطبيق على الجهاز الذي جرّبت عليه أكثر وادخل برقمك فتنتقل بيانات '
          'التجربة، ثم غيّر كلمة السر.',
    ].join('\n');
  }

  static String _date(DateTime? d) =>
      d == null ? '—' : '${d.year}/${d.month}/${d.day}';

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final richest = _account.devices.isEmpty
        ? null
        : (_account.devices.toList()
                ..sort((a, b) => (b.students ?? 0).compareTo(a.students ?? 0)))
              .first;
    return Scaffold(
      appBar: AppBar(title: Text(tr('تحويل التجربة إلى مدرسة نشطة'))),
      // كل الخطوات مبنية (لا قائمة كسولة): أربع عشرة بطاقة، وحقولها تحفظ ما كُتب أثناء التمرير.
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(ClaySpacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ClayCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(_account.name ?? tr('بلا اسم'), style: text.titleMedium),
                  if (_account.phone != null)
                    Text(
                      _account.phone!,
                      textDirection: TextDirection.ltr,
                      textAlign: TextAlign.end,
                    ),
                  Text(
                    tr('تمّت {0} من {1} خطوة', [_done.length, conversionSteps]),
                  ),
                  const SizedBox(height: ClaySpacing.sm),
                  Text(
                    tr(
                      'تنبيه: ما يُولَّد هنا من كلمات سر يُنسخ الآن إلى GitHub؛ لا يُحفظ في أي مكان. ولا تلصق هنا رمز الوصول ولا أي مفتاح سرّي.',
                    ),
                    key: const ValueKey('conversion-secret-warning'),
                    style: text.bodySmall,
                  ),
                ],
              ),
            ),
            _step(
              0,
              tr('بيانات المدرسة'),
              tr(
                'اسم المدرسة كما يراه التلاميذ، والاسم المختصر (اسم Environment في GitHub)، وهاتف المالك (اسم دخوله).',
              ),
              [
                ClayTextField(controller: _name, label: tr('اسم المدرسة')),
                const SizedBox(height: ClaySpacing.sm),
                ClayTextField(
                  key: const ValueKey('conversion-slug'),
                  controller: _slug,
                  label: tr('الاسم المختصر'),
                  error: _slugError,
                  textDirection: TextDirection.ltr,
                ),
                const SizedBox(height: ClaySpacing.sm),
                ClayTextField(
                  key: const ValueKey('conversion-phone'),
                  controller: _phone,
                  label: tr('هاتف المالك'),
                  error: _phoneError,
                  keyboardType: TextInputType.phone,
                  textDirection: TextDirection.ltr,
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: _listed,
                  title: Text(tr('تظهر في قائمة المدارس')),
                  onChanged: (v) => setState(() => _listed = v),
                ),
                if (_account.devices.isNotEmpty) ...[
                  Text(tr('أجهزة التجربة:'), style: text.titleSmall),
                  for (final d in _account.devices)
                    Text(
                      tr('{0}: تلاميذ {1}', [
                        d.label ?? d.platform ?? d.device,
                        d.students ?? 0,
                      ]),
                    ),
                  if (_account.devices.length > 1 && richest != null)
                    Text(
                      tr(
                        'اطلب من الزبون أن يدخل أولاً من الجهاز الأغنى ({0})؛ بياناته وحده تنتقل.',
                        [richest.label ?? richest.platform ?? richest.device],
                      ),
                      key: const ValueKey('conversion-richest'),
                    ),
                ],
              ],
            ),
            _step(
              1,
              tr('العربون'),
              tr('تأكد أن العربون ({0} دج) وصلك قبل أن تبدأ.', [
                LicenseTerms.deposit,
              ]),
              [
                _buttons([
                  _link(
                    tr('واتساب الزبون'),
                    DeveloperLinks.whatsapp(
                      _phone.text,
                      // بالعربية دائماً: رسالة إلى الزبون.
                      'السلام عليكم ${_account.name ?? ''}، لإنشاء مدرستك الحقيقية '
                      'أرسل العربون ${LicenseTerms.deposit} دج، وأخبرني حين ترسله.',
                    ),
                    icon: Icons.chat_outlined,
                  ),
                ]),
              ],
            ),
            _step(
              2,
              tr('حساب Supabase للمدرسة'),
              tr(
                'سجّل حساباً جديداً ببريد خاص بالمدرسة (OPERATIONS القسم 14) فيبقى مشروعها منفصلاً عن غيره.',
              ),
              [
                _buttons([
                  _link(tr('فتح صفحة التسجيل'), DeveloperLinks.supabaseSignUp),
                ]),
              ],
            ),
            _step(
              3,
              tr('مشروع المدرسة'),
              tr(
                'أنشئ مشروعاً باسم المدرسة المختصر في منطقة Europe بكلمة سر قوية للقاعدة، ثم الصق معرّف المشروع (20 حرفاً من رابطه).',
              ),
              [
                _buttons([
                  _link(
                    tr('فتح مشروع جديد'),
                    DeveloperLinks.supabaseNewProject,
                  ),
                  _copyButton(
                    tr('نسخ الاسم المختصر'),
                    slug,
                    tr('الاسم المختصر'),
                  ),
                  ClayButton(
                    label: tr('توليد كلمة سر قاعدة'),
                    icon: Icons.password_outlined,
                    kind: ClayButtonKind.secondary,
                    onPressed: () =>
                        setState(() => _dbPassword = generatePassword(24)),
                  ),
                ]),
                if (_dbPassword != null)
                  _secretRow('SUPABASE_DB_PASSWORD', _dbPassword!),
                const SizedBox(height: ClaySpacing.sm),
                ClayTextField(
                  key: const ValueKey('conversion-ref'),
                  controller: _ref,
                  label: tr('معرّف المشروع'),
                  error: _refError,
                  textDirection: TextDirection.ltr,
                  onChanged: (_) => setState(() {}),
                ),
                if (supabaseUrl.isNotEmpty) Text(supabaseUrl),
              ],
            ),
            _step(
              4,
              tr('رمز وصول للنشر'),
              tr(
                'أنشئ رمزاً: Name = school-deploy، Expires = Never، Project = مشروع المدرسة وحده، Full access. انسخه مباشرة إلى سرّ GitHub في الخطوة 6؛ لا تلصقه هنا.',
              ),
              [
                _buttons([
                  _link(tr('فتح الرموز'), DeveloperLinks.supabaseTokens),
                ]),
              ],
            ),
            _step(
              5,
              tr('المفتاح العام'),
              tr(
                'من مفاتيح المشروع انسخ المفتاح العام (sb_publishable_…) والصقه هنا. المفتاح السرّي لا يُلصق أبداً.',
              ),
              [
                _buttons([
                  _link(
                    tr('فتح مفاتيح المشروع'),
                    validProjectRef(projectRef)
                        ? DeveloperLinks.supabaseApiKeys(projectRef)
                        : null,
                  ),
                ]),
                const SizedBox(height: ClaySpacing.sm),
                ClayTextField(
                  key: const ValueKey('conversion-key'),
                  controller: _key,
                  label: tr('المفتاح العام'),
                  error: _keyError,
                  textDirection: TextDirection.ltr,
                ),
              ],
            ),
            _step(
              6,
              tr('Environment في GitHub'),
              tr(
                'أنشئ Environment باسم المدرسة المختصر، ثم أضف المتغيرات والأسرار التالية (زر نسخ لكلٍّ).',
              ),
              [
                _buttons([
                  _link(tr('إنشاء Environment'), DeveloperLinks.newEnvironment),
                  _copyButton(
                    tr('نسخ الاسم المختصر'),
                    slug,
                    tr('الاسم المختصر'),
                  ),
                  _link(
                    tr('فتح قائمة Environments'),
                    DeveloperLinks.environments,
                  ),
                ]),
                const SizedBox(height: ClaySpacing.sm),
                Text(tr('متغيرات (Variables):'), style: text.titleSmall),
                _valueRow('SUPABASE_PROJECT_REF', projectRef),
                _valueRow('SUPABASE_URL', supabaseUrl),
                _valueRow('SUPABASE_ANON_KEY', _key.text.trim()),
                _valueRow('OWNER_PHONE', PhoneNumbers.normalize(_phone.text)),
                _valueRow('SCHOOL_NAME', _name.text.trim()),
                _valueRow('SCHOOL_LISTED', _listed ? 'true' : 'false'),
                const SizedBox(height: ClaySpacing.sm),
                Text(tr('أسرار (Secrets):'), style: text.titleSmall),
                Text(
                  tr('SUPABASE_ACCESS_TOKEN: الصقه من صفحة الرموز (الخطوة 4).'),
                  textDirection: TextDirection.ltr,
                ),
                if (_dbPassword != null)
                  _secretRow('SUPABASE_DB_PASSWORD', _dbPassword!)
                else
                  Text(
                    tr(
                      'SUPABASE_DB_PASSWORD: كلمة سر القاعدة التي وضعتها في الخطوة 3.',
                    ),
                    textDirection: TextDirection.ltr,
                  ),
                if (_ownerPassword != null)
                  _secretRow('OWNER_INITIAL_PASSWORD', _ownerPassword!)
                else
                  _buttons([
                    ClayButton(
                      label: tr('توليد OWNER_INITIAL_PASSWORD'),
                      icon: Icons.password_outlined,
                      kind: ClayButtonKind.secondary,
                      onPressed: () =>
                          setState(() => _ownerPassword = generatePassword(10)),
                    ),
                  ]),
              ],
            ),
            _step(
              7,
              tr('فحص ما قبل النشر'),
              tr(
                'Run workflow ← school = {0} ← أصلح كل ❌ في تعليقات preflight.',
                [slug],
              ),
              [
                _buttons([
                  _link(tr('فتح preflight'), DeveloperLinks.preflight),
                  _copyButton(
                    tr('نسخ الاسم المختصر'),
                    slug,
                    tr('الاسم المختصر'),
                  ),
                ]),
              ],
            ),
            _step(
              8,
              tr('النشر'),
              tr(
                'Run workflow ← school = {0}. يطبّق الترحيلات وينشئ حساب المالك ويسجّل المدرسة في الدليل بشهر العربون.',
                [slug],
              ),
              [
                _buttons([
                  _link(tr('فتح supabase-deploy'), DeveloperLinks.deploy),
                  _copyButton(
                    tr('نسخ الاسم المختصر'),
                    slug,
                    tr('الاسم المختصر'),
                  ),
                ]),
              ],
            ),
            _step(
              9,
              tr('تحقق التسجيل'),
              tr('يبحث في الدليل عن المدرسة بالاسم المختصر.'),
              [
                _buttons([
                  ClayButton(
                    label: tr('تحقق الآن'),
                    icon: Icons.fact_check_outlined,
                    loading: _busy,
                    onPressed: _verify,
                  ),
                ]),
                if (_check != null)
                  Text(_check!, key: const ValueKey('conversion-check')),
              ],
            ),
            _step(
              10,
              tr('ربط التجربة بالمدرسة'),
              tr(
                'تُخبَر أجهزة الزبون «مدرستك جاهزة» عند فتحها التالي، فيدخل برقمه.',
              ),
              [
                if (_converted != null)
                  Text(tr('محوّلة إلى {0} ✓', [_converted!.name]))
                else
                  _buttons([
                    ClayButton(
                      label: tr('ربط حساب التجربة بهذه المدرسة'),
                      loading: _busy,
                      onPressed: _convert,
                    ),
                  ]),
              ],
            ),
            _step(
              11,
              tr('تسجيل العربون'),
              tr(
                'يُسجَّل العربون دون تمديد: النشر أعطى المدرسة شهرها يوم تسجيلها.',
              ),
              [
                _buttons([
                  ClayButton(
                    key: const ValueKey('conversion-deposit'),
                    label: tr('تسجيل العربون {0}', [
                      Money.format(LicenseTerms.deposit),
                    ]),
                    loading: _busy,
                    onPressed: _deposit,
                  ),
                ]),
                if (_school != null && _school!.paid > 0)
                  Text(tr('مدفوع {0}', [Money.format(_school!.paid)])),
              ],
            ),
            _step(
              12,
              tr('التسليم'),
              tr('أرسل للزبون رابط التحميل ورقم الدخول وكلمة السر الأولية.'),
              [
                _buttons([
                  _link(
                    tr('إرسال عبر واتساب'),
                    DeveloperLinks.whatsapp(_phone.text, _handoverMessage),
                    icon: Icons.chat_outlined,
                  ),
                  _copyButton(
                    tr('نسخ الرسالة'),
                    _handoverMessage,
                    tr('الرسالة'),
                  ),
                ]),
              ],
            ),
            _step(
              13,
              tr('متابعة الدخول'),
              tr('حين يظهر نشاط للإدارة في المدرسة الجديدة فقد دخل الزبون.'),
              [
                if (_school == null)
                  Text(tr('لم تُسجَّل المدرسة بعد.'))
                else ...[
                  Text(
                    tr('آخر نشاط للإدارة: {0}', [
                      lastSeenLabel(_school!.lastSeen.admin, _overview.now),
                    ]),
                  ),
                  if (_school!.lastSeen.admin != null)
                    Text(
                      tr('✓ دخل الزبون'),
                      key: const ValueKey('conversion-entered'),
                    ),
                ],
              ],
            ),
            const SizedBox(height: ClaySpacing.xl),
          ],
        ),
      ),
    );
  }

  Widget _step(int number, String title, String body, List<Widget> children) {
    final text = Theme.of(context).textTheme;
    final done = _done.contains(number);
    return Padding(
      padding: const EdgeInsets.only(top: ClaySpacing.md),
      child: ClayCard(
        key: ValueKey('conversion-step-$number'),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                CircleAvatar(
                  radius: 14,
                  child: done
                      ? const ClayIcon(Icons.check_outlined, size: 16)
                      : Text('$number'),
                ),
                const SizedBox(width: ClaySpacing.sm),
                Expanded(child: Text(title, style: text.titleMedium)),
              ],
            ),
            const SizedBox(height: ClaySpacing.sm),
            Text(body),
            const SizedBox(height: ClaySpacing.sm),
            ...children,
            CheckboxListTile(
              key: ValueKey('conversion-done-$number'),
              contentPadding: EdgeInsets.zero,
              value: done,
              title: Text(tr('تمّت ✓')),
              onChanged: (v) => unawaited(_mark(number, v ?? false)),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buttons(List<Widget> buttons) => Wrap(
    spacing: ClaySpacing.sm,
    runSpacing: ClaySpacing.sm,
    children: buttons,
  );

  Widget _link(
    String label,
    Uri? uri, {
    IconData icon = Icons.open_in_new_outlined,
  }) => ClayButton(
    label: label,
    icon: icon,
    kind: ClayButtonKind.secondary,
    onPressed: uri == null ? null : () => unawaited(_open(uri)),
  );

  Widget _copyButton(String label, String value, String what) => ClayButton(
    label: label,
    icon: Icons.copy_outlined,
    kind: ClayButtonKind.secondary,
    onPressed: value.isEmpty ? null : () => _copy(value, what),
  );

  Widget _valueRow(String name, String value) => Row(
    children: [
      Expanded(
        child: Text(
          value.isEmpty ? '$name = —' : '$name = $value',
          textDirection: TextDirection.ltr,
          overflow: TextOverflow.ellipsis,
        ),
      ),
      IconButton(
        tooltip: tr('نسخ {0}', [name]),
        icon: const ClayIcon(Icons.copy_outlined),
        onPressed: value.isEmpty ? null : () => _copy(value, name),
      ),
    ],
  );

  /// قيمة سرّية ولّدها المعالج: تظهر مرة مع «نسخ»، ولا تُحفظ.
  Widget _secretRow(String name, String value) => Row(
    children: [
      Expanded(
        child: SelectableText(
          '$name = $value',
          key: ValueKey('secret-$name'),
          textDirection: TextDirection.ltr,
        ),
      ),
      IconButton(
        tooltip: tr('نسخ {0}', [name]),
        icon: const ClayIcon(Icons.copy_outlined),
        onPressed: () => _copy(value, name),
      ),
    ],
  );
}
