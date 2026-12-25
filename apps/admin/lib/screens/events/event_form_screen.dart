import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:school_core/school_core.dart';
import 'package:school_ui/school_ui.dart';

import 'event_providers.dart';

/// إنشاء فعالية أو تعديلها: العنوان والتاريخ والحقوق ومهلة التسجيل المؤقت ومن تخصّهم.
class EventFormScreen extends ConsumerStatefulWidget {
  const EventFormScreen({this.eventId, super.key});

  /// `null` لفعالية جديدة.
  final String? eventId;

  @override
  ConsumerState<EventFormScreen> createState() => _EventFormScreenState();
}

class _EventFormScreenState extends ConsumerState<EventFormScreen> {
  final _title = TextEditingController();
  final _description = TextEditingController();
  final _location = TextEditingController();
  final _fee = TextEditingController();
  final _capacity = TextEditingController();
  final _customHold = TextEditingController();

  bool get _editing => widget.eventId != null;
  bool _loaded = false;
  SchoolEventRow? _existing;

  String? _startDate;
  String? _endDate;
  int? _startMinutes;
  int _holdHours = 48;
  bool _customHoldOn = false;
  String? _deadline;
  final Set<String> _levels = {};
  bool _published = false;
  String? _image;

  bool _busy = false;
  Map<String, String> _errors = const {};
  String? _error;

  @override
  void initState() {
    super.initState();
    if (!_editing) {
      _loaded = true;
      return;
    }
    unawaited(_load());
  }

  Future<void> _load() async {
    final event = await ref.read(eventServiceProvider).find(widget.eventId!);
    if (!mounted) return;
    setState(() {
      _loaded = true;
      _existing = event;
      if (event == null) return;
      _title.text = event.title;
      _description.text = event.description;
      _location.text = event.location;
      _fee.text = '${event.fee}';
      _capacity.text = event.capacity == null ? '' : '${event.capacity}';
      _startDate = event.startDate;
      _endDate = event.endDate;
      _startMinutes = event.startMinutes;
      _holdHours = event.holdHours;
      _customHoldOn = !EventService.holdPresets.contains(event.holdHours);
      _customHold.text = '${event.holdHours}';
      _deadline = event.registrationDeadline;
      _levels.addAll(EventService.levelIdsOf(event));
      _published = event.published;
      _image = event.image;
    });
  }

  @override
  void dispose() {
    _title.dispose();
    _description.dispose();
    _location.dispose();
    _fee.dispose();
    _capacity.dispose();
    _customHold.dispose();
    super.dispose();
  }

  Future<String?> _pickDate(String title, String? current) async {
    final picked = await showClayDatePicker(
      context,
      title: title,
      initial: current == null ? null : DateTime.tryParse(current),
    );
    return picked == null ? null : DateKey.of(picked);
  }

  Future<void> _pickImage() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final file = await ref
          .read(fileSourceProvider)
          .pick(context, extensions: const ['jpg', 'jpeg', 'png', 'webp']);
      if (file == null) return;
      final image = await ActivityService.encodeImage(file.bytes);
      if (mounted) setState(() => _image = image);
    } on ValidationException catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } on FileSystemException {
      if (mounted) setState(() => _error = tr('تعذّرت قراءة الملف'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _save() async {
    if (_busy) return;
    final errors = <String, String>{};
    final fee = _fee.text.trim().isEmpty ? 0 : Num.tryParse(_fee.text);
    if (fee == null) errors[EventService.fieldFee] = tr('اكتب الحقوق بالأرقام');
    final capacityText = _capacity.text.trim();
    final capacity = capacityText.isEmpty ? null : Num.tryParse(capacityText);
    if (capacityText.isNotEmpty && capacity == null) {
      errors[EventService.fieldCapacity] = tr('اكتب عدد الأماكن بالأرقام');
    }
    var hold = _holdHours;
    if (_customHoldOn) {
      final custom = Num.tryParse(_customHold.text);
      if (custom == null) {
        errors[EventService.fieldHold] = tr('اكتب المهلة بالساعات');
      } else {
        hold = custom;
      }
    }
    if (errors.isNotEmpty) {
      setState(() {
        _errors = errors;
        _error = errors.values.join(tr('، '));
      });
      return;
    }
    setState(() {
      _busy = true;
      _errors = const {};
      _error = null;
    });
    try {
      final id = await ref
          .read(eventServiceProvider)
          .save(
            id: widget.eventId,
            title: _title.text,
            description: _description.text,
            startDate: _startDate ?? '',
            endDate: _endDate,
            startMinutes: _startMinutes,
            location: _location.text,
            fee: fee!,
            capacity: capacity,
            holdHours: hold,
            registrationDeadline: _deadline,
            levelIds: _levels.toList(),
            published: _published,
            image: _image,
          );
      if (!mounted) return;
      if (_editing) {
        context.pop();
      } else {
        context.pushReplacement('/events/$id');
      }
    } on ValidationException catch (e) {
      if (mounted) {
        setState(() {
          _errors = {
            for (final entry in e.errors.entries) entry.key: tr(entry.value),
          };
          // تلخيص بجوار زر الحفظ: قد يكون الحقل المرفوض أعلى الصفحة خارج النظر.
          _error = _errors.values.join(tr('، '));
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final p = context.palette;
    final levels = ref.watch(levelsProvider).value ?? const <LevelRow>[];
    const gap = SizedBox(height: ClaySpacing.md);

    Widget card(String title, List<Widget> children) => Padding(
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

    Widget fieldError(String field) {
      final message = _errors[field];
      if (message == null) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsets.only(top: ClaySpacing.xs),
        child: Text(
          message,
          style: text.bodySmall!.copyWith(color: p.status.danger),
        ),
      );
    }

    final digits = [FilteringTextInputFormatter.digitsOnly];

    final body = !_loaded
        ? const ClayLoadingView()
        : _editing && _existing == null
        ? ClayEmptyView(title: tr('الفعالية غير موجودة'))
        : Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 720),
              child: ListView(
                padding: const EdgeInsets.all(ClaySpacing.screenPadding),
                children: [
                  card(tr('الفعالية'), [
                    ClayTextField(
                      key: const ValueKey('event-title'),
                      controller: _title,
                      label: tr('العنوان'),
                      hint: tr('مثال: رحلة إلى حديقة التجارب'),
                      error: _errors[EventService.fieldTitle],
                      maxLength: EventService.maxTitle,
                    ),
                    gap,
                    ClayTextField(
                      controller: _description,
                      label: tr('الوصف (اختياري)'),
                      maxLines: 4,
                      maxLength: 1000,
                    ),
                    gap,
                    ClayButton(
                      key: const ValueKey('event-date'),
                      label: _startDate == null
                          ? tr('اختيار تاريخ الفعالية')
                          : tr('التاريخ: {0}', [_startDate]),
                      icon: ClayIcons.schedule,
                      kind: ClayButtonKind.secondary,
                      expand: true,
                      onPressed: _busy
                          ? null
                          : () async {
                              final date = await _pickDate(
                                tr('تاريخ الفعالية'),
                                _startDate,
                              );
                              if (date != null && mounted) {
                                setState(() => _startDate = date);
                              }
                            },
                    ),
                    const SizedBox(height: ClaySpacing.sm),
                    Row(
                      children: [
                        Expanded(
                          child: ClayButton(
                            label: _endDate == null
                                ? tr('آخر يوم (لعدة أيام)')
                                : tr('إلى: {0}', [_endDate]),
                            kind: ClayButtonKind.secondary,
                            onPressed: _busy
                                ? null
                                : () async {
                                    final date = await _pickDate(
                                      tr('آخر يوم في الفعالية'),
                                      _endDate ?? _startDate,
                                    );
                                    if (date != null && mounted) {
                                      setState(() => _endDate = date);
                                    }
                                  },
                          ),
                        ),
                        const SizedBox(width: ClaySpacing.sm),
                        Expanded(
                          child: ClayButton(
                            label: _startMinutes == null
                                ? tr('ساعة الانطلاق')
                                : tr('الانطلاق: {0}', [
                                    _minutesText(_startMinutes!),
                                  ]),
                            kind: ClayButtonKind.secondary,
                            onPressed: _busy
                                ? null
                                : () async {
                                    final minutes = await showClayTimePicker(
                                      context,
                                      title: tr('ساعة الانطلاق'),
                                      initial: _startMinutes ?? 8 * 60,
                                    );
                                    if (minutes != null && mounted) {
                                      setState(() => _startMinutes = minutes);
                                    }
                                  },
                          ),
                        ),
                      ],
                    ),
                    if (_endDate != null || _startMinutes != null)
                      Wrap(
                        children: [
                          if (_endDate != null)
                            TextButton(
                              onPressed: () => setState(() => _endDate = null),
                              child: Text(tr('يوم واحد')),
                            ),
                          if (_startMinutes != null)
                            TextButton(
                              onPressed: () =>
                                  setState(() => _startMinutes = null),
                              child: Text(tr('بلا ساعة')),
                            ),
                        ],
                      ),
                    fieldError(EventService.fieldDate),
                    gap,
                    ClayTextField(
                      controller: _location,
                      label: tr('المكان (اختياري)'),
                      maxLength: 200,
                    ),
                  ]),
                  card(tr('الحقوق والأماكن'), [
                    ClayTextField(
                      key: const ValueKey('event-fee'),
                      controller: _fee,
                      label: tr('حقوق الفعالية'),
                      helper: tr('ما يدفعه كل مشارك؛ 0 لفعالية مجانية'),
                      keyboardType: TextInputType.number,
                      inputFormatters: digits,
                      error: _errors[EventService.fieldFee],
                      suffix: Center(widthFactor: 1.6, child: Text(tr('دج'))),
                    ),
                    gap,
                    ClayTextField(
                      key: const ValueKey('event-capacity'),
                      controller: _capacity,
                      label: tr('عدد الأماكن (اختياري)'),
                      helper: tr('اتركه فارغاً بلا حد'),
                      keyboardType: TextInputType.number,
                      inputFormatters: digits,
                      error: _errors[EventService.fieldCapacity],
                    ),
                  ]),
                  card(tr('التسجيل من تطبيق التلميذ'), [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            tr('تظهر للأولياء ويمكنهم التسجيل المؤقت'),
                            style: text.bodyLarge,
                          ),
                        ),
                        ClayToggle(
                          key: const ValueKey('event-published'),
                          value: _published,
                          semanticLabel: tr(
                            'تظهر للأولياء ويمكنهم التسجيل المؤقت',
                          ),
                          onChanged: _busy
                              ? null
                              : (value) => setState(() => _published = value),
                        ),
                      ],
                    ),
                    gap,
                    Text(tr('مهلة التسجيل المؤقت'), style: text.titleSmall),
                    const SizedBox(height: ClaySpacing.xs),
                    Text(
                      tr(
                        'من يسجّل ابنه من تطبيق التلميذ يُحجز مكانه هذه المدة؛ إن لم تُدفع الحقوق خلالها يُحذف اسمه تلقائياً.',
                      ),
                      style: text.bodySmall!.copyWith(color: p.textMuted),
                    ),
                    const SizedBox(height: ClaySpacing.sm),
                    Wrap(
                      spacing: ClaySpacing.sm,
                      runSpacing: ClaySpacing.sm,
                      children: [
                        for (final hours in EventService.holdPresets)
                          ClayChip(
                            label: eventHoldText(hours),
                            selected: !_customHoldOn && _holdHours == hours,
                            onTap: () => setState(() {
                              _customHoldOn = false;
                              _holdHours = hours;
                            }),
                          ),
                        ClayChip(
                          label: tr('عدد آخر من الساعات'),
                          selected: _customHoldOn,
                          onTap: () => setState(() {
                            _customHoldOn = true;
                            if (_customHold.text.isEmpty) {
                              _customHold.text = '$_holdHours';
                            }
                          }),
                        ),
                      ],
                    ),
                    if (_customHoldOn) ...[
                      const SizedBox(height: ClaySpacing.sm),
                      ClayTextField(
                        key: const ValueKey('event-hold'),
                        controller: _customHold,
                        label: tr('المهلة بالساعات'),
                        keyboardType: TextInputType.number,
                        inputFormatters: digits,
                      ),
                    ],
                    fieldError(EventService.fieldHold),
                    gap,
                    ClayButton(
                      label: _deadline == null
                          ? tr('آخر يوم للتسجيل (اختياري)')
                          : tr('آخر يوم للتسجيل: {0}', [_deadline]),
                      kind: ClayButtonKind.secondary,
                      expand: true,
                      onPressed: _busy
                          ? null
                          : () async {
                              final date = await _pickDate(
                                tr('آخر يوم للتسجيل'),
                                _deadline ?? _startDate,
                              );
                              if (date != null && mounted) {
                                setState(() => _deadline = date);
                              }
                            },
                    ),
                    if (_deadline != null)
                      Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: TextButton(
                          onPressed: () => setState(() => _deadline = null),
                          child: Text(tr('حتى يوم الفعالية')),
                        ),
                      ),
                    fieldError(EventService.fieldDeadline),
                    if (levels.isNotEmpty) ...[
                      gap,
                      Text(
                        tr('المستويات المعنية (اختياري)'),
                        style: text.titleSmall,
                      ),
                      Text(
                        _levels.isEmpty
                            ? tr('كل المستويات')
                            : tr('{0} مستوى', [_levels.length]),
                        style: text.bodySmall!.copyWith(color: p.textMuted),
                      ),
                      const SizedBox(height: ClaySpacing.sm),
                      Wrap(
                        spacing: ClaySpacing.sm,
                        runSpacing: ClaySpacing.sm,
                        children: [
                          for (final level in levels)
                            ClayChip(
                              label: level.name,
                              selected: _levels.contains(level.id),
                              onTap: () => setState(() {
                                if (!_levels.remove(level.id)) {
                                  _levels.add(level.id);
                                }
                              }),
                            ),
                        ],
                      ),
                    ],
                  ]),
                  card(tr('الصورة (اختياري)'), [
                    if (_image != null) ...[
                      ClipRRect(
                        borderRadius: BorderRadius.circular(ClayRadius.md),
                        child: Image(
                          image:
                              encodedImage(_image!) ??
                              MemoryImage(Uint8List(0)),
                          height: 160,
                          fit: BoxFit.cover,
                          semanticLabel: tr('صورة الفعالية'),
                          errorBuilder: (_, _, _) => const SizedBox.shrink(),
                        ),
                      ),
                      TextButton(
                        onPressed: _busy
                            ? null
                            : () => setState(() => _image = null),
                        child: Text(tr('إزالة الصورة')),
                      ),
                    ],
                    ClayButton(
                      label: _image == null
                          ? tr('إضافة صورة')
                          : tr('تغيير الصورة'),
                      kind: ClayButtonKind.secondary,
                      expand: true,
                      onPressed: _busy ? null : _pickImage,
                    ),
                  ]),
                  if (_error != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: ClaySpacing.md),
                      child: Text(
                        _error!,
                        style: TextStyle(color: p.status.danger),
                      ),
                    ),
                  ClayButton(
                    key: const ValueKey('event-save'),
                    label: _editing
                        ? tr('حفظ التعديلات')
                        : tr('إنشاء الفعالية'),
                    icon: ClayIcons.check,
                    expand: true,
                    loading: _busy,
                    onPressed: _save,
                  ),
                ],
              ),
            ),
          );

    return Scaffold(
      appBar: ClayAppBar(
        title: _editing ? tr('تعديل الفعالية') : tr('فعالية جديدة'),
        showBack: true,
      ),
      body: body,
    );
  }
}

String _minutesText(int minutes) {
  final h = (minutes ~/ 60).toString().padLeft(2, '0');
  final m = (minutes % 60).toString().padLeft(2, '0');
  return '$h:$m';
}
