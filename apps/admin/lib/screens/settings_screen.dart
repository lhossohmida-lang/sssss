import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:school_core/school_core.dart';
import 'package:school_ui/school_ui.dart';

import 'name_login_dialog.dart';
import 'new_year_section.dart';
import 'workers_screens.dart' show durationText;

/// تاريخ `YYYY-MM-DD` بصيغة العرض `DD/MM/YYYY` بأرقام لاتينية.
String displayDate(String key) {
  final parts = key.split('-');
  return parts.length == 3 ? '${parts[2]}/${parts[1]}/${parts[0]}' : key;
}

/// شاشة الإعدادات: بيانات المدرسة، حقوق التسجيل، الفصول، المستويات، وهوامش
/// الحضور. تُحفظ عبر زر واحد، أما المستويات فتُحفظ فور تعديلها.
class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  final _name = TextEditingController();
  final _address = TextEditingController();
  final _phone = TextEditingController();
  final _fee = TextEditingController();
  final _margin = TextEditingController();
  final _grace = TextEditingController();
  final _threshold = TextEditingController();
  final _workerHalf = TextEditingController();
  final _workerFull = TextEditingController();
  final _classGrace = TextEditingController();
  bool _supportGroups = true;
  bool _privateClasses = false;
  bool _classFeeAutoReminder = false;

  SchoolSettings? _loaded;
  File? _logo;
  FeePeriod _period = FeePeriod.year;
  List<Semester> _semesters = const [];
  Map<String, String> _errors = const {};
  bool _saving = false;
  String? _message;

  @override
  void initState() {
    super.initState();
    _loadLogo();
    ref.read(settingsServiceProvider).load().then((settings) {
      if (mounted) setState(() => _show(settings));
    });
  }

  /// يملأ الخانات بما هو محفوظ: عند الفتح، وبعد كل حفظ (قد يكون جهاز آخر غيّر ما لم يُلمس هنا).
  void _show(SchoolSettings settings) {
    void put(TextEditingController field, String value) {
      if (field.text != value) field.text = value;
    }

    _loaded = settings;
    put(_name, settings.schoolName);
    put(_address, settings.schoolAddress);
    put(_phone, settings.schoolPhone);
    put(_fee, '${settings.registrationFee}');
    put(_margin, '${settings.scanMarginMinutes}');
    put(_grace, '${settings.graceMinutes}');
    put(_threshold, '${settings.duesSessionThreshold}');
    put(_workerHalf, '${settings.workerHalfDayMinutes}');
    put(_workerFull, '${settings.workerFullDayMinutes}');
    put(_classGrace, '${settings.classFeeGraceDays}');
    _supportGroups = settings.supportGroupsEnabled;
    _privateClasses = settings.privateClassesEnabled;
    _classFeeAutoReminder = settings.classFeeAutoReminder;
    _period = settings.registrationFeePeriod;
    _semesters = settings.semesters;
  }

  Future<void> _loadLogo() async {
    final file = await ref.read(logoServiceProvider).resolve();
    if (mounted) setState(() => _logo = file);
  }

  /// يحفظ الشعار فور اختياره (كالمستويات) ولا ينتظر زر الحفظ.
  Future<void> _setLogo(Uint8List? bytes) async {
    if (bytes == null) return;
    try {
      await ref.read(logoServiceProvider).set(bytes);
      await _loadLogo();
    } on FormatException catch (e) {
      if (mounted) {
        setState(() => _message = tr('تعذّر حفظ الشعار: {0}', [e.message]));
      }
    }
  }

  Future<void> _removeLogo() async {
    await ref.read(logoServiceProvider).clear();
    await _loadLogo();
  }

  @override
  void dispose() {
    for (final c in [
      _name,
      _address,
      _phone,
      _fee,
      _margin,
      _grace,
      _threshold,
      _workerHalf,
      _workerFull,
      _classGrace,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  bool get _canEdit =>
      ref
          .read(sessionProvider)
          .value
          ?.can(PermissionModule.settings, PermissionAction.edit) ??
      false;

  /// يقرأ الحقول إلى إعدادات، ويعيد `null` مع أخطاء إن كان رقم غير صالح.
  SchoolSettings? _collect() {
    final errors = <String, String>{};
    int? number(
      TextEditingController c,
      String key, {
      bool allowEmpty = false,
    }) {
      final text = c.text.trim();
      if (text.isEmpty && allowEmpty) return 0;
      final value = Num.tryParse(text);
      if (value == null) errors[key] = tr('أدخل رقماً صحيحاً');
      return value;
    }

    final fee = number(_fee, SettingKeys.registrationFee, allowEmpty: true);
    final margin = number(_margin, SettingKeys.scanMarginMinutes);
    final grace = number(_grace, SettingKeys.graceMinutes);
    final threshold = number(_threshold, SettingKeys.duesSessionThreshold);
    final workerHalf = number(_workerHalf, SettingKeys.workerHalfDayMinutes);
    final workerFull = number(_workerFull, SettingKeys.workerFullDayMinutes);
    final classGrace = number(_classGrace, SettingKeys.classFeeGraceDays);
    if (errors.isNotEmpty) {
      setState(() => _errors = errors);
      return null;
    }
    return SchoolSettings(
      schoolName: _name.text,
      schoolAddress: _address.text,
      schoolPhone: _phone.text,
      registrationFee: fee!,
      registrationFeePeriod: _period,
      semesters: _semesters,
      scanMarginMinutes: margin!,
      graceMinutes: grace!,
      duesSessionThreshold: threshold!,
      workerHalfDayMinutes: workerHalf!,
      workerFullDayMinutes: workerFull!,
      supportGroupsEnabled: _supportGroups,
      privateClassesEnabled: _privateClasses,
      // من حفظ الإعدادات اختار أنواع الدراسة، فلا يُسأل عنها مرة أخرى.
      featuresChosen: true,
      classFeeGraceDays: classGrace!,
      classFeeAutoReminder: _classFeeAutoReminder,
    );
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() {
      _message = null;
      _errors = const {};
    });
    // الخطأ يُكتب تحت خانته، وقد تكون أعلى الصفحة بعيداً عن زر الحفظ: يُقال هنا أيضاً إن شيئاً لم يُحفظ.
    final notSaved = tr(
      'لم تُحفظ الإعدادات. صحّح الخانة المكتوب تحتها بالأحمر.',
    );
    final settings = _collect();
    if (settings == null) {
      setState(() => _message = notSaved);
      return;
    }
    setState(() => _saving = true);
    try {
      final service = ref.read(settingsServiceProvider);
      await service.save(settings, base: _loaded);
      final saved = await service.load();
      if (mounted) {
        setState(() {
          _show(saved);
          _message = tr('تم حفظ الإعدادات');
        });
      }
    } on SettingsValidationException catch (e) {
      if (mounted) {
        setState(() {
          _errors = e.errors;
          _message = notSaved;
        });
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  /// يغيّر نوع دراسة بعد تأكيد إيقافه (البيانات تبقى، والشاشات تختفي).
  Future<void> _setFeature({bool? support, bool? classes}) async {
    final turningOff = support == false || classes == false;
    if (turningOff) {
      final name = support == false
          ? tr('أفواج الدعم')
          : tr('أقسام المدرسة الخاصة');
      final ok = await showClayConfirm(
        context,
        title: tr('إيقاف {0}', [name]),
        message: tr(
          'ستختفي شاشات {0} بعد الحفظ، وتبقى بياناتها كلها محفوظة. يمكنك تفعيلها مرة أخرى متى شئت.',
          [name],
        ),
        confirmLabel: tr('إيقاف'),
      );
      if (!ok || !mounted) return;
    }
    setState(() {
      if (support != null) _supportGroups = support;
      if (classes != null) _privateClasses = classes;
    });
  }

  Future<void> _editSemester(int? index) async {
    final result = await showDialog<Semester>(
      context: context,
      builder: (_) =>
          _SemesterDialog(initial: index == null ? null : _semesters[index]),
    );
    if (result == null) return;
    setState(() {
      final list = [..._semesters];
      if (index == null) {
        list.add(result);
      } else {
        list[index] = result;
      }
      _semesters = list;
    });
  }

  Future<void> _editLevel(LevelRow? level) async {
    final result = await showDialog<_LevelInput>(
      context: context,
      builder: (_) => _LevelDialog(initial: level),
    );
    if (result == null) return;
    final service = ref.read(levelServiceProvider);
    try {
      if (level == null) {
        await service.add(name: result.name, stage: result.stage);
      } else {
        await service.rename(level.id, result.name);
      }
    } on ArgumentError catch (e) {
      if (mounted) setState(() => _message = '${e.message}');
    }
  }

  Future<void> _removeLevel(LevelRow level) async {
    final ok = await showClayConfirm(
      context,
      title: tr('حذف المستوى'),
      message: tr(
        'سيختفي «{0}» من القوائم، ويبقى اسمه في سجلات التلاميذ المرتبطين به.',
        [level.name],
      ),
      confirmLabel: tr('حذف'),
      danger: true,
    );
    if (ok) await ref.read(levelServiceProvider).remove(level.id);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final text = Theme.of(context).textTheme;
    final canEdit = _canEdit;
    final levels = ref.watch(levelsProvider).value ?? const <LevelRow>[];

    Widget section(String title, List<Widget> children) => Padding(
      padding: const EdgeInsets.only(bottom: ClaySpacing.lg),
      child: ClayCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              header: true,
              child: Text(title, style: text.titleMedium),
            ),
            const SizedBox(height: ClaySpacing.md),
            ...children,
          ],
        ),
      ),
    );

    Widget gap() => const SizedBox(height: ClaySpacing.md);

    return Scaffold(
      appBar: ClayAppBar(title: tr('الإعدادات'), showBack: true),
      body: _loaded == null
          ? const ClayLoadingView()
          : Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 720),
                child: ListView(
                  padding: const EdgeInsets.all(ClaySpacing.screenPadding),
                  children: [
                    // رقم الدخول وكلمة السر يغيّرهما صاحبهما من «حسابي».
                    ClayListTile(
                      leading: ClayIcon(
                        Icons.account_circle_outlined,
                        color: p.accent,
                      ),
                      title: tr('حسابي'),
                      subtitle: tr('رقم الدخول وكلمة السر والخروج'),
                      onTap: () => context.push(AppRoutes.account),
                      trailing: const [ClayIcon(Icons.chevron_left_outlined)],
                    ),
                    const SizedBox(height: ClaySpacing.sm),
                    ClayListTile(
                      key: const ValueKey('print-settings'),
                      leading: ClayIcon(Icons.print_outlined, color: p.accent),
                      title: tr('إعدادات الطباعة'),
                      subtitle: tr('طابعة لكل ورقة، ومقاسها، وتصميمها بالسحب'),
                      onTap: () => context.push('/settings/printing'),
                      trailing: const [ClayIcon(Icons.chevron_left_outlined)],
                    ),
                    if (ref.watch(sessionProvider).value?.role ==
                        UserRole.owner) ...[
                      const SizedBox(height: ClaySpacing.sm),
                      ClayListTile(
                        leading: ClayIcon(
                          Icons.badge_outlined,
                          color: p.accent,
                        ),
                        title: tr('الدخول بالاسم'),
                        subtitle: tr('تحويل الحسابات القائمة (مرة واحدة)'),
                        onTap: () =>
                            unawaited(convertToNameLogin(context, ref)),
                        trailing: const [ClayIcon(Icons.chevron_left_outlined)],
                      ),
                    ],
                    const SizedBox(height: ClaySpacing.lg),
                    if (!canEdit)
                      Padding(
                        padding: const EdgeInsets.only(bottom: ClaySpacing.lg),
                        child: ClayBadge(
                          label: tr(
                            'عرض فقط: ليست لديك صلاحية تعديل الإعدادات',
                          ),
                          tone: ClayTone.info,
                        ),
                      ),
                    section(tr('بيانات المدرسة'), [
                      Row(
                        children: [
                          Expanded(
                            child: ClayPhotoField(
                              name: _name.text,
                              current: _logo == null ? null : FileImage(_logo!),
                              enabled: canEdit,
                              onChanged: _setLogo,
                            ),
                          ),
                          if (_logo != null && canEdit)
                            IconButton(
                              tooltip: tr('إزالة الشعار'),
                              icon: const ClayIcon(ClayIcons.delete),
                              onPressed: _removeLogo,
                            ),
                        ],
                      ),
                      gap(),
                      ClayTextField(
                        controller: _name,
                        label: tr('اسم المدرسة'),
                        enabled: canEdit,
                        error: _errors[SettingKeys.schoolName],
                      ),
                      gap(),
                      ClayTextField(
                        controller: _address,
                        label: tr('العنوان'),
                        enabled: canEdit,
                        maxLines: 2,
                      ),
                      gap(),
                      ClayTextField(
                        controller: _phone,
                        label: tr('هاتف المدرسة'),
                        helper: tr(
                          'يظهر في الوصولات والرسائل؛ لا يغيّر رقم دخول المدير',
                        ),
                        enabled: canEdit,
                        keyboardType: TextInputType.phone,
                        textDirection: TextDirection.ltr,
                        error: _errors[SettingKeys.schoolPhone],
                      ),
                    ]),
                    section(tr('حقوق التسجيل'), [
                      ClayTextField(
                        controller: _fee,
                        label: tr('المبلغ ({0})', [Money.currency]),
                        enabled: canEdit,
                        keyboardType: TextInputType.number,
                        textDirection: TextDirection.ltr,
                        inputFormatters: [
                          FilteringTextInputFormatter.digitsOnly,
                        ],
                        helper: tr('0 يعني بلا حقوق تسجيل'),
                        error: _errors[SettingKeys.registrationFee],
                      ),
                      gap(),
                      ClayDropdown<FeePeriod>(
                        label: tr('مدتها'),
                        searchable: false,
                        value: _period,
                        options: [
                          for (final period in FeePeriod.values)
                            ClayOption(value: period, label: period.label),
                        ],
                        onChanged: canEdit
                            ? (value) =>
                                  setState(() => _period = value ?? _period)
                            : null,
                      ),
                    ]),
                    section(tr('الفصول الدراسية'), [
                      if (_semesters.isEmpty)
                        Text(
                          tr('لم تُضف فصول بعد'),
                          style: text.bodyMedium!.copyWith(color: p.textMuted),
                        ),
                      for (var i = 0; i < _semesters.length; i++)
                        _SemesterRow(
                          semester: _semesters[i],
                          onEdit: canEdit ? () => _editSemester(i) : null,
                          onRemove: canEdit
                              ? () => setState(
                                  () => _semesters = [
                                    for (var j = 0; j < _semesters.length; j++)
                                      if (j != i) _semesters[j],
                                  ],
                                )
                              : null,
                        ),
                      if (_errors[SettingKeys.semesters] != null)
                        Padding(
                          padding: const EdgeInsets.only(top: ClaySpacing.sm),
                          child: Text(
                            _errors[SettingKeys.semesters]!,
                            style: text.bodySmall!.copyWith(
                              color: p.status.danger,
                            ),
                          ),
                        ),
                      gap(),
                      ClayButton(
                        label: tr('إضافة فصل'),
                        icon: ClayIcons.add,
                        kind: ClayButtonKind.secondary,
                        onPressed: canEdit ? () => _editSemester(null) : null,
                      ),
                    ]),
                    section(tr('المستويات الدراسية'), [
                      Text(
                        tr(
                          'للدورات والمواد التي لا ترتبط بسنة دراسية ولا بعمر (لغات، حاسوب...) اختر الطور «أخرى» عند إضافة مستوى واكتب له اسماً خاصاً.',
                        ),
                        style: text.bodySmall!.copyWith(color: p.textMuted),
                      ),
                      gap(),
                      for (final stage in EducationStage.values) ...[
                        Text(
                          stage.label,
                          style: text.labelLarge!.copyWith(color: p.textMuted),
                        ),
                        Wrap(
                          spacing: ClaySpacing.sm,
                          children: [
                            for (final level in levels.where(
                              (l) => l.stage == stage.code,
                            ))
                              _LevelChip(
                                level: level,
                                onEdit: canEdit
                                    ? () => _editLevel(level)
                                    : null,
                                onRemove: canEdit
                                    ? () => _removeLevel(level)
                                    : null,
                              ),
                          ],
                        ),
                        gap(),
                      ],
                      ClayButton(
                        label: tr('إضافة مستوى'),
                        icon: ClayIcons.add,
                        kind: ClayButtonKind.secondary,
                        onPressed: canEdit ? () => _editLevel(null) : null,
                      ),
                    ]),
                    section(tr('الحضور والمسح'), [
                      ClayTextField(
                        controller: _margin,
                        label: tr('هامش المسح قبل الحصة (دقيقة)'),
                        enabled: canEdit,
                        keyboardType: TextInputType.number,
                        textDirection: TextDirection.ltr,
                        inputFormatters: [
                          FilteringTextInputFormatter.digitsOnly,
                        ],
                        helper: tr(
                          'يُقبل مسح التلميذ قبل بداية حصته بهذه المدة',
                        ),
                        error: _errors[SettingKeys.scanMarginMinutes],
                      ),
                      gap(),
                      ClayTextField(
                        controller: _grace,
                        label: tr('مهلة السماح للتأخر (دقيقة)'),
                        enabled: canEdit,
                        keyboardType: TextInputType.number,
                        textDirection: TextDirection.ltr,
                        inputFormatters: [
                          FilteringTextInputFormatter.digitsOnly,
                        ],
                        helper: tr('للعرض فقط عند العمال، بلا أثر مالي'),
                        error: _errors[SettingKeys.graceMinutes],
                      ),
                      gap(),
                      ClayTextField(
                        controller: _threshold,
                        label: tr('مستحقات الدورة الحالية بعد حصة رقم'),
                        enabled: canEdit,
                        keyboardType: TextInputType.number,
                        textDirection: TextDirection.ltr,
                        inputFormatters: [
                          FilteringTextInputFormatter.digitsOnly,
                        ],
                        helper: tr(
                          'يُنبَّه إلى «عليه مستحقات» إن لم يدفع التلميذ دورته الحالية بعد هذا العدد من الحصص',
                        ),
                        error: _errors[SettingKeys.duesSessionThreshold],
                      ),
                    ]),
                    section(tr('العمال'), [
                      Text(
                        tr(
                          'العمال بلا أيام محددة: يأتي العامل يوماً نصف يوم وبعد أسبوع يوماً كاملاً. يُمسح دخوله وخروجه بالماسح، ويُحسب يومه من مدة بقائه: نصف يوم أو يوم كامل حسب المدتين أدناه.',
                        ),
                        style: text.bodySmall!.copyWith(color: p.textMuted),
                      ),
                      gap(),
                      ClayTextField(
                        controller: _workerHalf,
                        label: tr('مدة نصف اليوم (دقيقة)'),
                        enabled: canEdit,
                        keyboardType: TextInputType.number,
                        textDirection: TextDirection.ltr,
                        inputFormatters: [
                          FilteringTextInputFormatter.digitsOnly,
                        ],
                        onChanged: (_) => setState(() {}),
                        helper: _minutesHelper(
                          _workerHalf.text,
                          tr('من أمضى هذه المدة على الأقل حُسب له نصف يوم'),
                        ),
                        error: _errors[SettingKeys.workerHalfDayMinutes],
                      ),
                      gap(),
                      ClayTextField(
                        controller: _workerFull,
                        label: tr('مدة اليوم الكامل (دقيقة)'),
                        enabled: canEdit,
                        keyboardType: TextInputType.number,
                        textDirection: TextDirection.ltr,
                        inputFormatters: [
                          FilteringTextInputFormatter.digitsOnly,
                        ],
                        onChanged: (_) => setState(() {}),
                        helper: _minutesHelper(
                          _workerFull.text,
                          tr('من أمضى هذه المدة على الأقل حُسب له يوم كامل'),
                        ),
                        error: _errors[SettingKeys.workerFullDayMinutes],
                      ),
                    ]),
                    section(tr('أنواع الدراسة في المدرسة'), [
                      Text(
                        tr(
                          'فعّل ما تقدّمه المدرسة. إيقاف نوع يخفي شاشاته فقط، وتبقى كل بياناته محفوظة وتعود عند تفعيله.',
                        ),
                        style: text.bodySmall!.copyWith(color: p.textMuted),
                      ),
                      gap(),
                      _FeatureSwitch(
                        key: const Key('feature-support-groups'),
                        title: tr('أفواج الدعم'),
                        subtitle: tr('دروس دعم بأفواج ودورات وحضور بالحصة'),
                        value: _supportGroups,
                        onChanged: canEdit
                            ? (value) => _setFeature(support: value)
                            : null,
                      ),
                      _FeatureSwitch(
                        key: const Key('feature-private-classes'),
                        title: tr('أقسام المدرسة الخاصة'),
                        subtitle: tr(
                          'سنوات دراسية وأقسام ببرنامج أسبوعي من الأحد إلى الخميس',
                        ),
                        value: _privateClasses,
                        onChanged: canEdit
                            ? (value) => _setFeature(classes: value)
                            : null,
                      ),
                      // المفتاح هنا لا يُطبَّق إلا بالحفظ: من شغّله وخرج لم يتغيّر عنده شيء.
                      if (_supportGroups != _loaded!.supportGroupsEnabled ||
                          _privateClasses != _loaded!.privateClassesEnabled)
                        Text(
                          tr(
                            'اضغط «حفظ الإعدادات» أسفل الصفحة ليُطبَّق هذا التغيير.',
                          ),
                          style: text.bodySmall!.copyWith(
                            color: p.status.warning,
                          ),
                        ),
                      if (_errors[SettingKeys.featureSupportGroups] != null)
                        Text(
                          _errors[SettingKeys.featureSupportGroups]!,
                          style: text.bodySmall!.copyWith(
                            color: p.status.danger,
                          ),
                        ),
                      if (_privateClasses) ...[
                        gap(),
                        ClayTextField(
                          controller: _classGrace,
                          label: tr('مهلة دفع رسوم الأقسام (يوم)'),
                          enabled: canEdit,
                          keyboardType: TextInputType.number,
                          textDirection: TextDirection.ltr,
                          inputFormatters: [
                            FilteringTextInputFormatter.digitsOnly,
                          ],
                          helper: tr(
                            'بعد هذه المدة من بداية فترة الرسوم يظهر التلميذ في قائمة المتأخرين',
                          ),
                          error: _errors[SettingKeys.classFeeGraceDays],
                        ),
                        gap(),
                        _FeatureSwitch(
                          key: const Key('class-fee-auto-reminder'),
                          title: tr('تذكير أسبوعي برسوم الأقسام'),
                          subtitle: tr(
                            'كل يوم أحد تُرسل رسالة تذكير لأولياء المتأخرين في دفع رسوم الأقسام',
                          ),
                          value: _classFeeAutoReminder,
                          onChanged: canEdit
                              ? (value) => setState(
                                  () => _classFeeAutoReminder = value,
                                )
                              : null,
                        ),
                      ],
                    ]),
                    section(tr('النسخ الاحتياطي التلقائي: PDF'), [
                      _AttendanceArchiveField(canEdit: canEdit),
                    ]),
                    section(tr('النسخ الاحتياطي التلقائي: Excel'), [
                      _AttendanceWorkbookField(canEdit: canEdit),
                    ]),
                    if (_message != null)
                      Padding(
                        padding: const EdgeInsets.only(bottom: ClaySpacing.md),
                        child: Semantics(
                          liveRegion: true,
                          child: Text(
                            _message!,
                            textAlign: TextAlign.center,
                            style: text.bodyMedium!.copyWith(
                              color: _message!.startsWith('تم')
                                  ? p.status.success
                                  : p.status.danger,
                            ),
                          ),
                        ),
                      ),
                    ClayButton(
                      label: tr('حفظ الإعدادات'),
                      expand: true,
                      loading: _saving,
                      onPressed: canEdit ? _save : null,
                    ),
                    const SizedBox(height: ClaySpacing.xl),
                    NewYearSection(canEdit: canEdit),
                    const SizedBox(height: ClaySpacing.xl),
                  ],
                ),
              ),
            ),
    );
  }
}

/// مفتاح تفعيل نوع دراسة بعنوانه ووصفه.
class _FeatureSwitch extends StatelessWidget {
  const _FeatureSwitch({
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
    super.key,
  });

  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: ClaySpacing.xs),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: text.titleSmall),
                Text(
                  subtitle,
                  style: text.bodySmall!.copyWith(color: p.textMuted),
                ),
              ],
            ),
          ),
          ClayToggle(value: value, onChanged: onChanged, semanticLabel: title),
        ],
      ),
    );
  }
}

/// «= 4 ساعات» تحت حقل دقائق، مع [hint] عن معناه.
String _minutesHelper(String raw, String hint) {
  final minutes = Num.tryParse(raw);
  if (minutes == null) return hint;
  return '$hint (= ${durationText(minutes)})';
}

/// مجلد أرشيف سجل الحضور PDF على هذا الجهاز: نسخة جديدة من سجل كل حصة تنتهي، ولا تُحدَّث نسخة قائمة.
/// المجلد خاص بهذا الجهاز لا يُزامَن مع غيره.
class _AttendanceArchiveField extends ConsumerStatefulWidget {
  const _AttendanceArchiveField({required this.canEdit});

  final bool canEdit;

  @override
  ConsumerState<_AttendanceArchiveField> createState() =>
      _AttendanceArchiveFieldState();
}

class _AttendanceArchiveFieldState
    extends ConsumerState<_AttendanceArchiveField> {
  String? _message;
  bool _busy = false;

  Future<void> _choose() async {
    final path = await ref
        .read(directorySourceProvider)
        .pick(context, title: tr('اختر مجلد أرشيف سجل الحضور'));
    if (path == null || !mounted) return;
    await _set(path);
  }

  Future<void> _set(String? path) async {
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      await ref.read(attendanceArchiveServiceProvider).setFolder(path);
      if (mounted) {
        setState(
          () => _message = path == null
              ? tr('أُوقفت الأرشفة')
              : tr('تم ضبط المجلد؛ تُنسخ الحصص التي تنتهي من الآن'),
        );
      }
    } on FileSystemException catch (e) {
      if (mounted) {
        setState(
          () => _message = tr('تعذّرت الكتابة في المجلد: {0}', [e.message]),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final p = context.palette;
    final folder = ref.watch(attendanceArchiveFolderProvider).value;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          tr(
            'تلقائي دائماً: نسخة PDF جديدة من سجل حضور كل حصة بعد انتهائها، لكل الأفواج، في هذا المجلد، وترفع أوراق الأفواج إلى Drive. يمكنك تغيير مكان المجلد فقط.',
          ),
          style: text.bodySmall!.copyWith(color: p.textMuted),
        ),
        const SizedBox(height: ClaySpacing.md),
        Directionality(
          textDirection: TextDirection.ltr,
          child: SelectableText(
            folder ?? tr('يُجهَّز المجلد تلقائياً عند تشغيل التطبيق'),
            style: text.bodyMedium,
          ),
        ),
        const SizedBox(height: ClaySpacing.sm),
        Wrap(
          spacing: ClaySpacing.sm,
          runSpacing: ClaySpacing.sm,
          children: [
            ClayButton(
              label: folder == null ? tr('اختيار المجلد') : tr('تغيير المجلد'),
              icon: Icons.folder_open_outlined,
              kind: ClayButtonKind.secondary,
              loading: _busy,
              onPressed: widget.canEdit && !_busy ? _choose : null,
            ),
          ],
        ),
        if (_message != null)
          Padding(
            padding: const EdgeInsets.only(top: ClaySpacing.sm),
            child: Semantics(
              liveRegion: true,
              child: Text(_message!, style: text.bodySmall),
            ),
          ),
      ],
    );
  }
}

/// مجلد نسخ إكسل لأوراق الحضور على هذا الجهاز: ملف لكل فوج ولكل شهر منه، يُعاد كتابته فور كل تغيير.
/// المجلد خاص بهذا الجهاز لا يُزامَن مع غيره.
class _AttendanceWorkbookField extends ConsumerStatefulWidget {
  const _AttendanceWorkbookField({required this.canEdit});

  final bool canEdit;

  @override
  ConsumerState<_AttendanceWorkbookField> createState() =>
      _AttendanceWorkbookFieldState();
}

class _AttendanceWorkbookFieldState
    extends ConsumerState<_AttendanceWorkbookField> {
  String? _message;
  bool _busy = false;

  Future<void> _choose() async {
    final path = await ref
        .read(directorySourceProvider)
        .pick(context, title: tr('اختر مجلد نسخ إكسل لأوراق الحضور'));
    if (path == null || !mounted) return;
    await _set(path);
  }

  Future<void> _set(String? path) async {
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      await ref.read(attendanceWorkbookServiceProvider).setFolder(path);
      if (mounted) {
        setState(
          () => _message = path == null
              ? tr('أُوقفت نسخ الإكسل')
              : tr(
                  'تم ضبط المجلد؛ تُكتب أوراق كل الأفواج وتُحدَّث مع كل تغيير',
                ),
        );
      }
    } on FileSystemException catch (e) {
      if (mounted) {
        setState(
          () => _message = tr('تعذّرت الكتابة في المجلد: {0}', [e.message]),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final p = context.palette;
    final folder = ref.watch(attendanceWorkbookFolderProvider).value;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          tr(
            'يُحفظ في هذا المجلد ملف إكسل لورقة حضور كل فوج وكل شهر منه (مجلد لكل فوج، وملف لكل شهر)، ويُحدَّث خلال ثوانٍ من أي تغيير في الحضور أو التلاميذ أو الحصص. اغلق الملف في إكسل قبل التغيير وإلا أُعيدت كتابته لاحقاً. وفيه مجلد «بيانات المدرسة» بملف Excel يومي لكل بيانات المدرسة يُرفع إلى Drive. تلقائي دائماً؛ يمكنك تغيير مكان المجلد فقط.',
          ),
          style: text.bodySmall!.copyWith(color: p.textMuted),
        ),
        const SizedBox(height: ClaySpacing.md),
        Directionality(
          textDirection: TextDirection.ltr,
          child: SelectableText(
            folder ?? tr('يُجهَّز المجلد تلقائياً عند تشغيل التطبيق'),
            style: text.bodyMedium,
          ),
        ),
        const SizedBox(height: ClaySpacing.sm),
        Wrap(
          spacing: ClaySpacing.sm,
          runSpacing: ClaySpacing.sm,
          children: [
            ClayButton(
              label: folder == null
                  ? tr('اختيار مجلد الإكسل')
                  : tr('تغيير مجلد الإكسل'),
              icon: Icons.table_chart_outlined,
              kind: ClayButtonKind.secondary,
              loading: _busy,
              onPressed: widget.canEdit && !_busy ? _choose : null,
            ),
          ],
        ),
        if (_message != null)
          Padding(
            padding: const EdgeInsets.only(top: ClaySpacing.sm),
            child: Semantics(
              liveRegion: true,
              child: Text(_message!, style: text.bodySmall),
            ),
          ),
      ],
    );
  }
}

class _SemesterRow extends StatelessWidget {
  const _SemesterRow({required this.semester, this.onEdit, this.onRemove});

  final Semester semester;
  final VoidCallback? onEdit;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: ClaySpacing.xs),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(semester.name, style: text.titleSmall),
                Directionality(
                  textDirection: TextDirection.ltr,
                  child: Text(
                    '${displayDate(semester.start)}  →  ${displayDate(semester.end)}',
                    style: text.bodySmall,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: tr('تعديل {0}', [semester.name]),
            icon: const ClayIcon(ClayIcons.edit),
            onPressed: onEdit,
          ),
          IconButton(
            tooltip: tr('حذف {0}', [semester.name]),
            icon: const ClayIcon(ClayIcons.delete),
            onPressed: onRemove,
          ),
        ],
      ),
    );
  }
}

class _LevelChip extends StatelessWidget {
  const _LevelChip({required this.level, this.onEdit, this.onRemove});

  final LevelRow level;
  final VoidCallback? onEdit;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: ClaySpacing.xs),
      child: ClayContainer.flat(
        radius: ClayRadius.pill,
        padding: const EdgeInsetsDirectional.only(
          start: ClaySpacing.md,
          end: ClaySpacing.xs,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(level.name, style: text.labelMedium),
            IconButton(
              tooltip: tr('تعديل {0}', [level.name]),
              icon: ClayIcon(ClayIcons.edit, size: 18, color: p.textMuted),
              onPressed: onEdit,
            ),
            IconButton(
              tooltip: tr('حذف {0}', [level.name]),
              icon: ClayIcon(ClayIcons.close, size: 18, color: p.textMuted),
              onPressed: onRemove,
            ),
          ],
        ),
      ),
    );
  }
}

class _LevelInput {
  const _LevelInput(this.name, this.stage);

  final String name;
  final EducationStage stage;
}

class _LevelDialog extends StatefulWidget {
  const _LevelDialog({this.initial});

  final LevelRow? initial;

  @override
  State<_LevelDialog> createState() => _LevelDialogState();
}

class _LevelDialogState extends State<_LevelDialog> {
  late final TextEditingController _name = TextEditingController(
    text: widget.initial?.name ?? '',
  );
  late EducationStage _stage = widget.initial == null
      ? EducationStage.primary
      : EducationStage.fromCode(widget.initial!.stage);
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _submit() {
    if (_name.text.trim().isEmpty) {
      setState(() => _error = tr('أدخل اسم المستوى'));
      return;
    }
    Navigator.of(context).pop(_LevelInput(_name.text.trim(), _stage));
  }

  @override
  Widget build(BuildContext context) {
    final editing = widget.initial != null;
    return ClayDialog(
      title: editing ? tr('تعديل المستوى') : tr('إضافة مستوى'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ClayTextField(
            controller: _name,
            label: tr('الاسم'),
            hint: tr('مثال: 5 متوسط'),
            error: _error,
            autofocus: true,
            onSubmitted: (_) => _submit(),
          ),
          const SizedBox(height: ClaySpacing.md),
          ClayDropdown<EducationStage>(
            label: tr('الطور'),
            searchable: false,
            value: _stage,
            options: [
              for (final stage in EducationStage.values)
                ClayOption(value: stage, label: stage.label),
            ],
            // الطور لا يتغير بعد الإنشاء لأن الترتيب مبني عليه.
            onChanged: editing
                ? null
                : (value) => setState(() => _stage = value ?? _stage),
          ),
        ],
      ),
      actions: [
        ClayButton(label: tr('حفظ'), onPressed: _submit),
        ClayButton(
          label: tr('إلغاء'),
          kind: ClayButtonKind.secondary,
          onPressed: () => Navigator.of(context).pop(),
        ),
      ],
    );
  }
}

class _SemesterDialog extends StatefulWidget {
  const _SemesterDialog({this.initial});

  final Semester? initial;

  @override
  State<_SemesterDialog> createState() => _SemesterDialogState();
}

class _SemesterDialogState extends State<_SemesterDialog> {
  late final TextEditingController _name = TextEditingController(
    text: widget.initial?.name ?? '',
  );
  late String? _start = widget.initial?.start;
  late String? _end = widget.initial?.end;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _pick({required bool start}) async {
    final current = start ? _start : _end;
    final picked = await showClayDatePicker(
      context,
      title: start ? tr('بداية الفصل') : tr('نهاية الفصل'),
      initial: current == null ? null : DateKey.parse(current),
    );
    if (picked == null) return;
    setState(() {
      final key = DateKey.of(picked);
      if (start) {
        _start = key;
      } else {
        _end = key;
      }
    });
  }

  void _submit() {
    if (_name.text.trim().isEmpty) {
      setState(() => _error = tr('أدخل اسم الفصل'));
    } else if (_start == null || _end == null) {
      setState(() => _error = tr('اختر تاريخي البداية والنهاية'));
    } else if (_start!.compareTo(_end!) > 0) {
      setState(() => _error = tr('بداية الفصل بعد نهايته'));
    } else {
      Navigator.of(context)
          .pop(Semester(name: _name.text.trim(), start: _start!, end: _end!));
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return ClayDialog(
      title: widget.initial == null ? tr('إضافة فصل') : tr('تعديل الفصل'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ClayTextField(
            controller: _name,
            label: tr('الاسم'),
            hint: tr('مثال: الفصل الأول'),
            autofocus: true,
          ),
          const SizedBox(height: ClaySpacing.md),
          ClayButton(
            label: _start == null
                ? tr('تاريخ البداية')
                : tr('البداية: {0}', [displayDate(_start!)]),
            icon: ClayIcons.schedule,
            kind: ClayButtonKind.secondary,
            onPressed: () => _pick(start: true),
          ),
          const SizedBox(height: ClaySpacing.sm),
          ClayButton(
            label: _end == null
                ? tr('تاريخ النهاية')
                : tr('النهاية: {0}', [displayDate(_end!)]),
            icon: ClayIcons.schedule,
            kind: ClayButtonKind.secondary,
            onPressed: () => _pick(start: false),
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: ClaySpacing.md),
              child: Text(
                _error!,
                style: Theme.of(context).textTheme.bodySmall!
                    .copyWith(color: p.status.danger),
              ),
            ),
        ],
      ),
      actions: [
        ClayButton(label: tr('حفظ'), onPressed: _submit),
        ClayButton(
          label: tr('إلغاء'),
          kind: ClayButtonKind.secondary,
          onPressed: () => Navigator.of(context).pop(),
        ),
      ],
    );
  }
}
