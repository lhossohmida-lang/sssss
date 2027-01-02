import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:school_core/school_core.dart';
import 'package:school_ui/school_ui.dart';

import 'payment_receipt.dart';
import 'student_card_action.dart' show offerNoGuardianCard;
import 'teachers_screens.dart' show showCredentialsDialog;

/// مسودة مادة قبل الحفظ (في استمارة التسجيل وفي «إضافة مادة» من الملف).
class ChoiceDraft {
  ChoiceDraft();

  String? subjectId;

  /// `null` يعني قائمة الانتظار.
  String? groupId;
  String? preferredTeacherId;

  /// سعر شهر الفوج المختار كما عُيِّن عند إنشائه (للعرض وحساب المجموع)؛ لا يُكتب باليد.
  final price = TextEditingController();
  DiscountType discountType = DiscountType.none;
  final discount = TextEditingController();

  /// من يتحمل التخفيض: المدرسة (الأصل)، أو الأستاذ، أو مبلغ يحدده المدير للأستاذ ([teacherAmount]).
  DiscountBearer bearer = DiscountBearer.school;
  final teacherAmount = TextEditingController();

  /// أول حصة له في الدورة الحالية؛ `null` يعني التالية لما انعقد منها.
  int? firstSession;

  /// عدد الحصص التي يدفعها الآن عند الانتساب (من أول حصة له)؛ 0 لا شيء الآن.
  int payNow = 0;

  /// المبلغ الذي كتبه المدير للأستاذ، أو `null` إن لم يكتب شيئاً.
  int? get customTeacherAmount => teacherAmount.text.trim().isEmpty
      ? null
      : Num.tryParse(teacherAmount.text);

  void dispose() {
    price.dispose();
    discount.dispose();
    teacherAmount.dispose();
  }
}

/// استمارة تسجيل تلميذ جديد: بياناته وصورته، وليّه، مواده (مجموعة أو قائمة
/// انتظار بسعر وتخفيض)، النقل، وحقوق التسجيل. عند الحفظ يُنشأ رمز QR وحساب
/// الوليّ أو يُربط بحسابه القائم بنفس الهاتف. دون اسم وليّ ولا هاتف يُسجَّل بلا حساب وتُعرض بطاقته
/// للطباعة.
class RegistrationScreen extends ConsumerStatefulWidget {
  const RegistrationScreen({super.key});

  @override
  ConsumerState<RegistrationScreen> createState() => _RegistrationScreenState();
}

class _RegistrationScreenState extends ConsumerState<RegistrationScreen> {
  final _first = TextEditingController();
  final _last = TextEditingController();
  final _parentName = TextEditingController();
  final _phone = TextEditingController();
  final _transportPrice = TextEditingController();
  final List<ChoiceDraft> _choices = [ChoiceDraft()];

  String? _levelId;
  bool _transport = false;
  String? _lineId;
  Uint8List? _photo;
  Map<String, String> _errors = const {};
  String? _formError;
  bool _saving = false;

  @override
  void dispose() {
    for (final c in [_first, _last, _parentName, _phone, _transportPrice]) {
      c.dispose();
    }
    for (final choice in _choices) {
      choice.dispose();
    }
    super.dispose();
  }

  RegistrationRequest _request() => RegistrationRequest(
    firstName: _first.text,
    lastName: _last.text,
    parentName: _parentName.text,
    parentPhone: _phone.text,
    levelId: _levelId,
    date: DateKey.of(DateTime.now()),
    usesTransport: _transport,
    transportPrice: Num.tryParse(_transportPrice.text) ?? 0,
    transportLineId: _lineId,
    choices: [
      for (final c in _choices)
        if (c.subjectId != null)
          SubjectChoice(
            subjectId: c.subjectId!,
            groupId: c.groupId,
            preferredTeacherId: c.preferredTeacherId,
            // السعر سعر الفوج الذي عُيِّن عند إنشائه: تأخذه الخدمة منه.
            discountType: c.discountType,
            discountValue: Num.tryParse(c.discount.text) ?? 0,
            bearer: c.discountType == DiscountType.none
                ? DiscountBearer.school
                : c.bearer,
            customTeacherAmount: c.customTeacherAmount,
            firstSession: c.groupId == null ? null : c.firstSession,
          ),
    ],
  );

  Future<void> _submit() async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _errors = const {};
      _formError = null;
    });
    final messenger = ScaffoldMessenger.of(context);
    try {
      final settings = await ref.read(settingsServiceProvider).load();
      final result = await ref
          .read(registrationServiceProvider)
          .register(_request(), settings: settings);
      // الدفع عند الانتساب: ما اختير لكل فوج («يدفع الآن»).
      final paidNow = <PaymentRow>[];
      for (final c in _choices) {
        final groupId = c.groupId;
        if (groupId == null ||
            c.payNow <= 0 ||
            c.discountType == DiscountType.exempt ||
            !result.enrolledGroupIds.contains(groupId)) {
          continue;
        }
        try {
          final payment = await ref
              .read(paymentServiceProvider)
              .payAtEnrolment(
                studentId: result.student.id,
                groupId: groupId,
                sessions: c.payNow,
              );
          if (payment != null) paidNow.add(payment);
        } on ValidationException catch (e) {
          messenger.showSnackBar(
            SnackBar(
              content: Text(
                tr('سُجّل التلميذ لكن تعذّر تسجيل الدفعة: {0}', [
                  e.errors.values.isEmpty ? '' : e.errors.values.first,
                ]),
              ),
            ),
          );
        }
      }
      if (paidNow.isNotEmpty && mounted) announcePayments(context, paidNow);
      final photo = _photo;
      if (photo != null) {
        try {
          await ref
              .read(photoServiceProvider)
              .attach(PhotoOwner.student, result.student.id, photo);
        } on FormatException catch (e) {
          messenger.showSnackBar(
            SnackBar(
              content: Text(
                tr('سُجّل التلميذ لكن تعذّر حفظ صورته: {0}', [e.message]),
              ),
            ),
          );
        }
      }
      if (!mounted) return;
      // انتهى الحفظ: يتوقف مؤشر التحميل قبل عرض بيانات الدخول.
      setState(() => _saving = false);
      final account = result.parentAccount;
      if (account == null) {
        // بلا وليّ: لا بيانات دخول، بل بطاقة تُطبع.
        await offerNoGuardianCard(context, ref, result.student);
      } else if (account.created) {
        await showCredentialsDialog(
          context,
          account: account,
          ownerName: account.name,
          phone: result.student.parentPhone,
        );
      } else {
        messenger.showSnackBar(SnackBar(content: Text(tr('سُجّل التلميذ'))));
      }
      if (mounted) context.pop();
    } on ValidationException catch (e) {
      if (mounted) setState(() => _errors = e.errors);
    } on AuthFailureException catch (e) {
      if (mounted) setState(() => _formError = e.message);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _addChoice() => setState(() => _choices.add(ChoiceDraft()));

  void _removeChoice(int index) => setState(() {
    _choices.removeAt(index).dispose();
  });

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final p = context.palette;
    final levels = ref.watch(levelsProvider).value ?? const <LevelRow>[];
    final subjects = ref.watch(subjectsProvider).value ?? const <SubjectItem>[];
    final lines =
        ref.watch(transportLinesProvider).value ?? const <TransportLineRow>[];
    final settings = ref.watch(schoolSettingsProvider).value;
    // مواد مستوى التلميذ والمواد العامة (دون العامة التي لها مادة بالاسم نفسه في مستواه)؛ دون مستوى تُعرض كلها.
    final offered = SubjectItem.offeredFor(subjects, _levelId);
    // مجموع الدورة بعد التخفيض للأفواج المختارة، وسعر النقل الشهري إن استعمله.
    var groupCount = 0;
    var groupsNet = 0;
    for (final c in _choices) {
      if (c.subjectId == null || c.groupId == null) continue;
      final price = Num.tryParse(c.price.text) ?? 0;
      groupCount++;
      groupsNet += price < 0
          ? 0
          : Pricing.netPrice(
              price: price,
              discountType: c.discountType,
              discountValue: Num.tryParse(c.discount.text) ?? 0,
            );
    }
    final transportMonthly = _transport
        ? (Num.tryParse(_transportPrice.text) ?? 0)
        : 0;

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
    const gap = SizedBox(height: ClaySpacing.md);

    return Scaffold(
      appBar: ClayAppBar(title: tr('تسجيل تلميذ'), showBack: true),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: ListView(
            padding: const EdgeInsets.all(ClaySpacing.screenPadding),
            children: [
              section(tr('التلميذ'), [
                ClayPhotoField(
                  name: '${_first.text} ${_last.text}',
                  pending: _photo,
                  enabled: !_saving,
                  onChanged: (bytes) => setState(() => _photo = bytes),
                ),
                gap,
                ClayTextField(
                  controller: _first,
                  label: tr('الاسم'),
                  error: _errors[RegistrationService.fieldFirstName],
                  textInputAction: TextInputAction.next,
                ),
                gap,
                ClayTextField(
                  controller: _last,
                  label: tr('اللقب'),
                  error: _errors[RegistrationService.fieldLastName],
                  textInputAction: TextInputAction.next,
                ),
                gap,
                ClayDropdown<String?>(
                  label: tr('المستوى'),
                  value: _levelId,
                  options: [
                    ClayOption(value: null, label: tr('غير محدد')),
                    for (final level in levels)
                      ClayOption(value: level.id, label: level.name),
                  ],
                  onChanged: (value) => setState(() => _levelId = value),
                ),
              ]),
              section(tr('الوليّ'), [
                ClayTextField(
                  controller: _parentName,
                  label: tr('اسم الوليّ'),
                  error: _errors[RegistrationService.fieldParentName],
                  textInputAction: TextInputAction.next,
                ),
                gap,
                ClayTextField(
                  controller: _phone,
                  label: tr('هاتف الوليّ'),
                  keyboardType: TextInputType.phone,
                  textDirection: TextDirection.ltr,
                  helper: tr(
                    'يُنشأ للتلميذ حساب باسمه، وتصل بياناته إلى هذا الرقم برسالة. يمكن أن يتكرر الرقم بين الإخوة. اترك الاسم والهاتف فارغين ليُسجَّل دون حساب ويدخل ببطاقته',
                  ),
                  error: _errors[RegistrationService.fieldPhone],
                ),
              ]),
              section(tr('المواد'), [
                for (var i = 0; i < _choices.length; i++)
                  SubjectChoiceCard(
                    key: ObjectKey(_choices[i]),
                    index: i,
                    draft: _choices[i],
                    subjects: offered,
                    errors: _errors,
                    onChanged: () => setState(() {}),
                    onRemove: _choices.length > 1
                        ? () => _removeChoice(i)
                        : null,
                  ),
                if (_errors[RegistrationService.fieldSubjects] != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: ClaySpacing.sm),
                    child: Text(
                      _errors[RegistrationService.fieldSubjects]!,
                      style: text.bodySmall!.copyWith(color: p.status.danger),
                    ),
                  ),
                ClayButton(
                  label: tr('إضافة مادة أخرى'),
                  icon: ClayIcons.add,
                  kind: ClayButtonKind.secondary,
                  onPressed: _addChoice,
                ),
              ]),
              section(tr('النقل'), [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        tr('يستعمل نقل المدرسة'),
                        style: text.bodyLarge,
                      ),
                    ),
                    ClayToggle(
                      value: _transport,
                      semanticLabel: tr('يستعمل نقل المدرسة'),
                      onChanged: (value) => setState(() => _transport = value),
                    ),
                  ],
                ),
                if (_transport) ...[
                  gap,
                  ClayTextField(
                    controller: _transportPrice,
                    label: tr('سعر النقل الشهري ({0})', [Money.currency]),
                    keyboardType: TextInputType.number,
                    textDirection: TextDirection.ltr,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    error: _errors[RegistrationService.fieldTransport],
                    onChanged: (_) => setState(() {}),
                  ),
                  if (lines.isNotEmpty) ...[
                    gap,
                    ClayDropdown<String?>(
                      label: tr('خط النقل'),
                      value: _lineId,
                      options: [
                        ClayOption(value: null, label: tr('غير محدد')),
                        for (final line in lines)
                          ClayOption(value: line.id, label: line.name),
                      ],
                      onChanged: (value) => setState(() => _lineId = value),
                    ),
                  ],
                ],
              ]),
              // ما يدفعه التلميذ في الدورة: أسعار الأفواج كما عُيِّنت عند إنشائها بعد التخفيض، ويُضاف إليها
              // سعر النقل الشهري إن كان يستعمله.
              if (groupCount > 0)
                section(tr('ما يدفعه التلميذ شهرياً'), [
                  Text(
                    tr('الأفواج: {0}', [Money.format(groupsNet)]),
                    style: text.bodyMedium,
                  ),
                  if (transportMonthly > 0)
                    Text(
                      tr('النقل: {0}', [Money.format(transportMonthly)]),
                      style: text.bodyMedium,
                    ),
                  const SizedBox(height: ClaySpacing.xs),
                  Text(
                    tr('المجموع: {0}', [
                      Money.format(groupsNet + transportMonthly),
                    ]),
                    style: text.titleSmall!.copyWith(color: p.accent),
                  ),
                ]),
              section(tr('حقوق التسجيل'), [
                Text(
                  settings == null || settings.registrationFee == 0
                      ? tr('لا حقوق تسجيل محددة في الإعدادات')
                      : tr(
                          '{0} عن كل {1}، تُسجَّل مستحقة على التلميذ مرة واحدة مهما كان عدد مواده',
                          [
                            Money.format(settings.registrationFee),
                            settings.registrationFeePeriod.label,
                          ],
                        ),
                  style: text.bodyMedium,
                ),
              ]),
              if (_formError != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: ClaySpacing.md),
                  child: Semantics(
                    liveRegion: true,
                    child: Text(
                      _formError!,
                      textAlign: TextAlign.center,
                      style: text.bodyMedium!.copyWith(color: p.status.danger),
                    ),
                  ),
                ),
              ClayButton(
                label: tr('تسجيل التلميذ'),
                expand: true,
                ownerOnly: true,
                loading: _saving,
                onPressed: _submit,
              ),
              const SizedBox(height: ClaySpacing.xl),
            ],
          ),
        ),
      ),
    );
  }
}

/// بطاقة اختيار مادة: المادة، ثم مجموعة بسعر وتخفيض أو قائمة الانتظار.
/// أخطاؤها تُقرأ من [errors] بمفاتيح `RegistrationService.choiceField`.
class SubjectChoiceCard extends ConsumerWidget {
  const SubjectChoiceCard({
    required this.index,
    required this.draft,
    required this.subjects,
    required this.errors,
    required this.onChanged,
    required this.onRemove,
    this.transportPrice = 0,
    super.key,
  });

  final int index;
  final ChoiceDraft draft;
  final List<SubjectItem> subjects;
  final Map<String, String> errors;
  final VoidCallback onChanged;
  final VoidCallback? onRemove;

  /// سعر نقل التلميذ الشهري إن كان يستعمله (في «إضافة مادة» من ملفه)، يُعرض مضافاً إلى ما يدفعه.
  final int transportPrice;

  void _pickSubject(String? id) {
    draft
      ..subjectId = id
      ..groupId = null
      ..preferredTeacherId = null;
    // السعر يأتي من الفوج الذي يُختار لا من المادة.
    draft.price.clear();
    onChanged();
  }

  /// سعر شهر الفوج كما عُيِّن عند إنشائه؛ وفوج قديم لم يُملأ سعره يأخذ سعر مادته.
  int _priceOf(GroupOption option) {
    final price = option.group.monthlyPrice;
    if (price > 0) return price;
    return subjects
            .where((s) => s.id == option.group.subjectId)
            .firstOrNull
            ?.monthlyPrice ??
        0;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = Theme.of(context).textTheme;
    final p = context.palette;
    final subjectId = draft.subjectId;
    final groups = subjectId == null
        ? const <GroupOption>[]
        : ref.watch(groupOptionsProvider(subjectId)).value ??
              const <GroupOption>[];
    final teachers = subjectId == null
        ? const <TeacherRow>[]
        : ref.watch(subjectTeachersProvider(subjectId)).value ??
              const <TeacherRow>[];
    const gap = SizedBox(height: ClaySpacing.md);
    final price = Num.tryParse(draft.price.text) ?? 0;
    final discountValue = Num.tryParse(draft.discount.text) ?? 0;
    final net = price < 0
        ? 0
        : Pricing.netPrice(
            price: price,
            discountType: draft.discountType,
            discountValue: discountValue,
          );
    final needsValue =
        draft.discountType == DiscountType.percent ||
        draft.discountType == DiscountType.fixed;

    return Padding(
      padding: const EdgeInsets.only(bottom: ClaySpacing.md),
      child: ClayContainer.flat(
        padding: const EdgeInsets.all(ClaySpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    tr('المادة {0}', [index + 1]),
                    style: text.titleSmall,
                  ),
                ),
                if (onRemove != null)
                  IconButton(
                    tooltip: tr('إزالة المادة {0}', [index + 1]),
                    icon: const ClayIcon(ClayIcons.close),
                    onPressed: onRemove,
                  ),
              ],
            ),
            ClayDropdown<String>(
              hint: subjects.isEmpty
                  ? tr('لا توجد مواد لهذا المستوى')
                  : tr('اختر المادة'),
              value: subjectId,
              options: [
                for (final s in subjects)
                  ClayOption(
                    value: s.id,
                    label: s.levelName == null
                        ? s.name
                        : '${s.name} (${s.levelName})',
                  ),
              ],
              onChanged: _pickSubject,
            ),
            if (subjectId != null) ...[
              gap,
              ClayDropdown<String?>(
                label: tr('الفوج'),
                value: draft.groupId,
                options: [
                  ClayOption(value: null, label: tr('قائمة الانتظار')),
                  for (final g in groups)
                    ClayOption(
                      value: g.id,
                      label: tr('{0} ({1} تلميذ)', [g.label, g.studentCount]),
                    ),
                ],
                helper: groups.isEmpty
                    ? tr('لا أفواج لهذه المادة بعد؛ يُضاف إلى قائمة الانتظار')
                    : null,
                onChanged: (value) {
                  draft.groupId = value;
                  draft.firstSession = null;
                  final chosen = groups.where((g) => g.id == value).firstOrNull;
                  draft.price.text = chosen == null
                      ? ''
                      : '${_priceOf(chosen)}';
                  onChanged();
                },
              ),
              gap,
              if (draft.groupId == null)
                ClayDropdown<String?>(
                  label: tr('الأستاذ المفضّل (اختياري)'),
                  value: draft.preferredTeacherId,
                  options: [
                    ClayOption(value: null, label: tr('دون تفضيل')),
                    for (final t in teachers)
                      ClayOption(value: t.id, label: t.name),
                  ],
                  onChanged: (value) {
                    draft.preferredTeacherId = value;
                    onChanged();
                  },
                )
              else ...[
                // سعر الفوج كما كُتب عند إنشائه: يظهر هنا ولا يُدخَل من جديد.
                Text(
                  tr('سعر الشهر في هذا الفوج: {0}', [Money.format(price)]),
                  style: text.titleSmall,
                ),
                Text(
                  tr('عُيِّن عند إنشاء الفوج'),
                  style: text.bodySmall!.copyWith(color: p.textMuted),
                ),
                if (errors[RegistrationService.choiceField(
                      index,
                      EnrolmentService.fieldPrice,
                    )] !=
                    null)
                  Text(
                    errors[RegistrationService.choiceField(
                      index,
                      EnrolmentService.fieldPrice,
                    )]!,
                    style: text.bodySmall!.copyWith(color: p.status.danger),
                  ),
                gap,
                FreeModeField(draft: draft, onChanged: onChanged),
                gap,
                ClayDropdown<int?>(
                  label: tr('يبدأ من الحصة'),
                  searchable: false,
                  value: draft.firstSession,
                  options: [
                    ClayOption(
                      value: null,
                      label: tr('تلقائياً (التالية لما انعقد)'),
                    ),
                    for (
                      var n = 1;
                      n <=
                          (groups
                                  .where((g) => g.id == draft.groupId)
                                  .firstOrNull
                                  ?.group
                                  .sessionsPerCycle ??
                              0);
                      n++
                    )
                      ClayOption(value: n, label: tr('الحصة {0}', [n])),
                  ],
                  helper: tr(
                    'ما قبلها من حصص هذا الشهر يُحسب مدفوعاً، ويظهر بالأزرق في الشهر التالي',
                  ),
                  onChanged: (value) {
                    draft.firstSession = value;
                    onChanged();
                  },
                ),
                if (draft.discountType != DiscountType.exempt) ...[
                  gap,
                  _PayNowField(
                    draft: draft,
                    sessionsPerCycle:
                        groups
                            .where((g) => g.id == draft.groupId)
                            .firstOrNull
                            ?.group
                            .sessionsPerCycle ??
                        0,
                    onChanged: onChanged,
                  ),
                ],
                gap,
                ClayDropdown<DiscountType>(
                  label: tr('التخفيض'),
                  searchable: false,
                  value: draft.discountType,
                  options: [
                    for (final type in DiscountType.values)
                      ClayOption(value: type, label: type.label),
                  ],
                  onChanged: (value) {
                    draft.discountType = value ?? DiscountType.none;
                    onChanged();
                  },
                ),
                if (needsValue) ...[
                  gap,
                  ClayTextField(
                    controller: draft.discount,
                    label: draft.discountType == DiscountType.percent
                        ? tr('النسبة (%)')
                        : tr('مبلغ التخفيض ({0})', [Money.currency]),
                    keyboardType: TextInputType.number,
                    textDirection: TextDirection.ltr,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    error:
                        errors[RegistrationService.choiceField(
                          index,
                          EnrolmentService.fieldDiscount,
                        )],
                    onChanged: (_) => onChanged(),
                  ),
                ],
                if (draft.discountType != DiscountType.none) ...[
                  gap,
                  _BearerField(
                    draft: draft,
                    errors: errors,
                    index: index,
                    rate:
                        groups
                            .where((g) => g.id == draft.groupId)
                            .firstOrNull
                            ?.group
                            .ratePerStudent ??
                        0,
                    price: price,
                    net: net,
                    onChanged: onChanged,
                  ),
                ],
                gap,
                Text(
                  tr('يدفع عن كل دورة: {0}', [Money.format(net)]),
                  style: text.bodyMedium!.copyWith(color: p.accent),
                ),
                // تلميذ يستعمل النقل (من ملفه): يُضاف سعر نقله الشهري إلى ما يدفعه.
                if (transportPrice > 0) ...[
                  const SizedBox(height: ClaySpacing.xs),
                  Text(
                    tr('النقل الشهري: {0} · المجموع مع النقل: {1}', [
                      Money.format(transportPrice),
                      Money.format(net + transportPrice),
                    ]),
                    style: text.bodyMedium!.copyWith(color: p.accent),
                  ),
                ],
              ],
            ],
          ],
        ),
      ),
    );
  }
}

/// تلميذ مجاني بنقرة: لا يُحسب على أحد، أو على الإدارة (الأستاذ يأخذ حقه)، أو على الأستاذ (لا يأخذ
/// شيئاً ويعطي المدرسة نصيبها). كل زر يضبط التخفيض «إعفاء كامل» ومن يتحمّله.
class FreeModeField extends StatelessWidget {
  const FreeModeField({
    required this.draft,
    required this.onChanged,
    super.key,
  });

  final ChoiceDraft draft;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final exempt = draft.discountType == DiscountType.exempt;
    final noOne =
        exempt &&
        draft.bearer == DiscountBearer.custom &&
        draft.teacherAmount.text.trim() == '0';
    final onSchool = exempt && draft.bearer == DiscountBearer.school;
    final onTeacher = exempt && draft.bearer == DiscountBearer.teacherFull;
    void pick(DiscountType type, DiscountBearer bearer, [String amount = '']) {
      draft
        ..discountType = type
        ..bearer = bearer;
      draft.teacherAmount.text = amount;
      onChanged();
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          tr('يدفع أم يدرس مجاناً؟'),
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: ClaySpacing.xs),
        Wrap(
          spacing: ClaySpacing.sm,
          runSpacing: ClaySpacing.xs,
          children: [
            ClayChip(
              label: tr('يدفع'),
              selected: !exempt,
              onTap: () => pick(DiscountType.none, DiscountBearer.school),
            ),
            ClayChip(
              label: tr('مجاني لا يُحسب على أحد'),
              selected: noOne,
              onTap: () =>
                  pick(DiscountType.exempt, DiscountBearer.custom, '0'),
            ),
            ClayChip(
              label: tr('مجاني على الإدارة'),
              selected: onSchool,
              onTap: () => pick(DiscountType.exempt, DiscountBearer.school),
            ),
            ClayChip(
              label: tr('مجاني على الأستاذ'),
              selected: onTeacher,
              onTap: () =>
                  pick(DiscountType.exempt, DiscountBearer.teacherFull),
            ),
          ],
        ),
      ],
    );
  }
}

/// «يدفع الآن»: لا شيء، أو عدد من الحصص من أول حصة له، أو الشهر كله. تُسجَّل الدفعة بوصل بعد الحفظ.
class _PayNowField extends StatelessWidget {
  const _PayNowField({
    required this.draft,
    required this.sessionsPerCycle,
    required this.onChanged,
  });

  final ChoiceDraft draft;
  final int sessionsPerCycle;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    if (sessionsPerCycle <= 0) return const SizedBox.shrink();
    void pick(int n) {
      draft.payNow = n;
      onChanged();
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          tr('يدفع الآن (من أول حصة له)'),
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: ClaySpacing.xs),
        Wrap(
          spacing: ClaySpacing.sm,
          runSpacing: ClaySpacing.xs,
          children: [
            ClayChip(
              label: tr('لا شيء الآن'),
              selected: draft.payNow == 0,
              onTap: () => pick(0),
            ),
            for (var n = 1; n < sessionsPerCycle; n++)
              ClayChip(
                label: SessionCount.label(n),
                selected: draft.payNow == n,
                onTap: () => pick(n),
              ),
            ClayChip(
              label: tr('الشهر كله'),
              selected: draft.payNow >= sessionsPerCycle,
              onTap: () => pick(sessionsPerCycle),
            ),
          ],
        ),
      ],
    );
  }
}

/// «من يتحمّل التخفيض؟»: المدرسة (الأستاذ يأخذ نصيبه كاملاً من مالها)، أو الأستاذ (يُخصم التخفيض من
/// نصيبه)، أو مبلغ يحدده المدير للأستاذ. تحته ما يأخذه الأستاذ فعلاً عن هذا التلميذ.
class _BearerField extends StatelessWidget {
  const _BearerField({
    required this.draft,
    required this.errors,
    required this.index,
    required this.rate,
    required this.price,
    required this.net,
    required this.onChanged,
  });

  final ChoiceDraft draft;
  final Map<String, String> errors;
  final int index;

  /// نصيب الأستاذ لكل تلميذ في الفوج، وسعر الفوج، وما يدفعه التلميذ بعد التخفيض.
  final int rate;
  final int price;
  final int net;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final p = context.palette;
    final amount =
        Pricing.teacherAmountFor(
          draft.bearer,
          rate: rate,
          price: price,
          net: net,
          custom: draft.customTeacherAmount,
        ) ??
        rate;
    final error =
        errors[RegistrationService.choiceField(
          index,
          EnrolmentService.fieldTeacherAmount,
        )];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ClayDropdown<DiscountBearer>(
          label: tr('من يتحمّل التخفيض؟'),
          searchable: false,
          value: draft.bearer,
          options: [
            for (final bearer in DiscountBearer.values)
              ClayOption(value: bearer, label: bearer.label),
          ],
          helper: draft.bearer.help,
          onChanged: (value) {
            draft.bearer = value ?? DiscountBearer.school;
            onChanged();
          },
        ),
        if (draft.bearer == DiscountBearer.custom) ...[
          const SizedBox(height: ClaySpacing.md),
          ClayTextField(
            controller: draft.teacherAmount,
            label: tr('ما يأخذه الأستاذ عن هذا التلميذ ({0})', [
              Money.currency,
            ]),
            keyboardType: TextInputType.number,
            textDirection: TextDirection.ltr,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            error: error,
            onChanged: (_) => onChanged(),
          ),
        ],
        const SizedBox(height: ClaySpacing.xs),
        Text(
          tr('يأخذ الأستاذ عن هذا التلميذ: {0}{1}', [
            Money.format(amount),
            rate > 0 ? ' من نصيبه ${Money.format(rate)}' : '',
          ]),
          style: text.bodySmall!.copyWith(color: p.textMuted),
        ),
        if (error != null && draft.bearer != DiscountBearer.custom)
          Text(error, style: text.bodySmall!.copyWith(color: p.status.danger)),
      ],
    );
  }
}
