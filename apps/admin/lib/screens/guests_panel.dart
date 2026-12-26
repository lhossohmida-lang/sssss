import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:school_core/school_core.dart';
import 'package:school_ui/school_ui.dart';

import 'payment_receipt.dart';
import 'student_picker.dart';

/// زر «ضيوف الحصة» تحت بطاقة ورقة الحضور: تلاميذ لمرة واحدة، أو تلاميذ منتسبون إلى فوج آخر، يحضرون
/// هذه الحصة وحدها ويدفعون ثمنها. يفتح قائمتهم بإضافتهم وتذاكرهم ودفعاتهم.
class GuestsButton extends ConsumerWidget {
  const GuestsButton({required this.roster, super.key});

  final SessionRoster roster;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sessionId = roster.session.id;
    final count =
        ref.watch(sessionGuestsProvider(sessionId)).value?.length ?? 0;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        ClaySpacing.screenPadding,
        0,
        ClaySpacing.screenPadding,
        ClaySpacing.sm,
      ),
      child: ClayButton(
        label: count == 0 ? tr('ضيوف الحصة') : tr('ضيوف الحصة ({0})', [count]),
        icon: ClayIcons.students,
        kind: ClayButtonKind.secondary,
        expand: true,
        onPressed: () => showClayBottomSheet<void>(
          context,
          title: tr('ضيوف الحصة'),
          builder: (_) => GuestsSheet(
            sessionId: sessionId,
            canAdd: !roster.closed && !roster.cancelled,
            members: {for (final s in roster.students) s.studentId},
          ),
        ),
      ),
    );
  }
}

/// قائمة ضيوف حصة وإضافتهم.
class GuestsSheet extends ConsumerWidget {
  const GuestsSheet({
    required this.sessionId,
    required this.canAdd,
    this.members = const {},
    super.key,
  });

  final String sessionId;
  final bool canAdd;

  /// من في ورقة الحصة أصلاً (تلاميذ الفوج): لا يُعرضون للاختيار ضيوفاً.
  final Set<String> members;

  Future<void> _addOneTime(BuildContext context, WidgetRef ref) async {
    final created = await showDialog<SessionGuestItem>(
      context: context,
      builder: (_) => _GuestDialog(sessionId: sessionId, oneTime: true),
    );
    if (created == null || !context.mounted) return;
    await _announcePaid(context, ref, created);
    if (!context.mounted) return;
    await showTicket(context, created);
  }

  /// ضيف دفع ثمن الحصة الآن: رسالة بزر «طباعة الوصل» (R11).
  Future<void> _announcePaid(
    BuildContext context,
    WidgetRef ref,
    SessionGuestItem guest,
  ) async {
    if (guest.paid <= 0) return;
    final payment = await ref
        .read(paymentServiceProvider)
        .latestSessionPayment(guest.guest.studentId, sessionId);
    if (payment != null && context.mounted) {
      announcePayments(context, [payment]);
    }
  }

  /// تلاميذ مسجَّلون، واحداً أو أكثر، بثمن واحد يُكتب مرة لهم جميعاً.
  Future<void> _addStudents(BuildContext context, WidgetRef ref) async {
    final guests = ref.read(sessionGuestsProvider(sessionId)).value ?? const [];
    final picked = await pickExistingStudents(
      context,
      title: tr('تلميذ مسجَّل يحضر هذه الحصة'),
      confirmLabel: tr('اختيار'),
      exclude: {...members, for (final g in guests) g.guest.studentId},
      emptyMessage: 'كل التلاميذ المسجَّلين في هذه الحصة أصلاً',
    );
    if (picked == null || picked.isEmpty || !context.mounted) return;
    final added = await showDialog<Object>(
      context: context,
      builder: (_) =>
          _GuestDialog(sessionId: sessionId, oneTime: false, students: picked),
    );
    if (!context.mounted) return;
    switch (added) {
      case final SessionGuestItem guest:
        await _announcePaid(context, ref, guest);
      case final AddedGuests many:
        _announceMany(context, many, picked);
    }
  }

  static void _announceMany(
    BuildContext context,
    AddedGuests result,
    List<StudentListItem> picked,
  ) {
    var message = result.added.isEmpty
        ? tr('لم يُضَف أحد')
        : tr('أُضيف {0} تلميذاً إلى الحصة', [result.added.length]);
    if (result.skipped.isNotEmpty) {
      message = tr('{0}. تعذّرت إضافة: {1}', [
        message,
        skippedStudents(result, picked),
      ]);
    }
    if (result.payments.isNotEmpty) {
      announcePayments(context, result.payments, message: message);
      return;
    }
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = Theme.of(context).textTheme;
    final p = context.palette;
    final guests = ref.watch(sessionGuestsProvider(sessionId));
    final canPay = ref.can(PermissionModule.receiveMoney, PermissionAction.use);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          tr(
            'تلميذ لمرة واحدة: يدفع ثمن هذه الحصة فقط ويأخذ تذكرة QR تُستعمل مرة واحدة. تلميذ مسجَّل في فوج آخر: يدخل برمزه العادي وتظهر الحصة في ملفه.',
          ),
          style: text.bodySmall!.copyWith(color: p.textMuted),
        ),
        const SizedBox(height: ClaySpacing.md),
        if (canAdd)
          Wrap(
            spacing: ClaySpacing.sm,
            runSpacing: ClaySpacing.sm,
            children: [
              ClayButton(
                label: tr('تلميذ لمرة واحدة'),
                icon: ClayIcons.add,
                onPressed: () => _addOneTime(context, ref),
              ),
              ClayButton(
                label: tr('تلميذ مسجَّل'),
                icon: ClayIcons.students,
                kind: ClayButtonKind.secondary,
                onPressed: () => _addStudents(context, ref),
              ),
            ],
          )
        else
          Text(
            tr('انتهت الحصة أو أُلغيت: لا يُضاف إليها ضيوف.'),
            style: text.bodySmall!.copyWith(color: p.textMuted),
          ),
        const SizedBox(height: ClaySpacing.md),
        guests.when(
          loading: () => const ClayLoadingView(),
          error: (_, _) => Text(tr('تعذّرت قراءة الضيوف')),
          data: (items) => items.isEmpty
              ? Text(tr('لا ضيوف بعد'), style: text.bodyMedium)
              : BoundedList(
                  count: items.length,
                  maxHeight: 480,
                  itemBuilder: (context, i) =>
                      _guestTile(context, ref, items[i], canPay: canPay),
                ),
        ),
      ],
    );
  }

  Widget _guestTile(
    BuildContext context,
    WidgetRef ref,
    SessionGuestItem guest, {
    required bool canPay,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: ClaySpacing.sm),
      child: ClayListTile(
        title: guest.studentName,
        subtitle:
            '${guest.singleUse ? tr('لمرة واحدة') : tr('من فوج آخر')}'
            ' · ${Money.format(guest.price)}'
            ' · ${guest.isPaid ? tr('مدفوع') : tr('باقي {0}', [Money.format(guest.remaining)])}'
            '${guest.present ? tr(' · حضر') : ''}',
        trailing: [
          if (guest.ticketCode != null)
            IconButton(
              tooltip: tr('تذكرة الدخول'),
              icon: const ClayIcon(Icons.qr_code_2_outlined),
              onPressed: () => showTicket(context, guest),
            ),
          if (canPay && !guest.isPaid)
            IconButton(
              tooltip: tr('تسجيل دفعة'),
              icon: const ClayIcon(ClayIcons.payments),
              onPressed: () {
                Navigator.of(context).pop();
                context.push('/payments/new?student=${guest.studentId}');
              },
            ),
          if (canAdd && !guest.present && guest.paid == 0)
            IconButton(
              tooltip: tr('حذف الضيف'),
              icon: const ClayIcon(ClayIcons.delete),
              onPressed: () => ref.read(guestServiceProvider).remove(guest.id),
            ),
        ],
      ),
    );
  }
}

/// تذكرة ضيف لمرة واحدة: رمز QR يُمسح عند الدخول فتُستعمل ولا تصلح بعدها.
Future<void> showTicket(BuildContext context, SessionGuestItem guest) {
  final code = guest.ticketCode;
  if (code == null) return Future.value();
  final text = Theme.of(context).textTheme;
  return showDialog<void>(
    context: context,
    builder: (context) => ClayDialog(
      title: tr('تذكرة {0}', [guest.studentName]),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ClayQrCode(data: code, size: 200),
          const SizedBox(height: ClaySpacing.sm),
          Directionality(
            textDirection: TextDirection.ltr,
            child: SelectableText(code, style: text.bodySmall),
          ),
          const SizedBox(height: ClaySpacing.sm),
          Text(
            tr(
              'تُمسح عند الدخول وتُستعمل مرة واحدة فقط، في يوم هذه الحصة. ثمن الحصة: {0} · {1}',
              [
                Money.format(guest.price),
                guest.isPaid
                    ? 'مدفوع'
                    : 'باقي ${Money.format(guest.remaining)}',
              ],
            ),
            textAlign: TextAlign.center,
            style: text.bodyMedium,
          ),
        ],
      ),
      actions: [
        ClayButton(
          label: tr('إغلاق'),
          onPressed: () => Navigator.of(context).pop(),
        ),
      ],
    ),
  );
}

/// إضافة ضيف: اسمه ورقمه (للتلميذ لمرة واحدة)، وثمن الحصة ومبلغ الأستاذ وما دفعه الآن. تعيد
/// [SessionGuestItem] لواحد، و[AddedGuests] لعدة تلاميذ مسجَّلين.
class _GuestDialog extends ConsumerStatefulWidget {
  const _GuestDialog({
    required this.sessionId,
    required this.oneTime,
    this.students = const [],
  });

  final String sessionId;
  final bool oneTime;

  /// التلاميذ المسجَّلون المختارون (واحد أو أكثر) حين لا يكون [oneTime]: الثمن وما يليه لكل واحد منهم.
  final List<StudentListItem> students;

  @override
  ConsumerState<_GuestDialog> createState() => _GuestDialogState();
}

class _GuestDialogState extends ConsumerState<_GuestDialog> {
  final _name = TextEditingController();
  final _phone = TextEditingController();
  final _price = TextEditingController();
  final _teacher = TextEditingController();
  final _paid = TextEditingController();
  Map<String, String> _errors = const {};
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _suggest();
  }

  Future<void> _suggest() async {
    final suggestion = await ref
        .read(guestServiceProvider)
        .suggest(widget.sessionId);
    if (!mounted) return;
    setState(() {
      _price.text = '${suggestion.price}';
      _teacher.text = '${suggestion.teacherAmount}';
      _paid.text = '${suggestion.price}';
    });
  }

  @override
  void dispose() {
    for (final c in [_name, _phone, _price, _teacher, _paid]) {
      c.dispose();
    }
    super.dispose();
  }

  int _number(TextEditingController c) => Num.tryParse(c.text) ?? 0;

  Future<void> _submit() async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _errors = const {};
    });
    final service = ref.read(guestServiceProvider);
    try {
      final students = widget.students;
      final Object guest = widget.oneTime
          ? await service.addOneTime(
              sessionId: widget.sessionId,
              name: _name.text,
              phone: _phone.text,
              price: _number(_price),
              teacherAmount: _number(_teacher),
              paidNow: _number(_paid),
            )
          : students.length == 1
          ? await service.addStudent(
              sessionId: widget.sessionId,
              studentId: students.single.id,
              price: _number(_price),
              teacherAmount: _number(_teacher),
              paidNow: _number(_paid),
            )
          : await service.addStudents(
              sessionId: widget.sessionId,
              studentIds: [for (final s in students) s.id],
              price: _number(_price),
              teacherAmount: _number(_teacher),
              paidNow: _number(_paid),
            );
      if (mounted) Navigator.of(context).pop(guest);
    } on ValidationException catch (e) {
      if (mounted) setState(() => _errors = e.errors);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    const gap = SizedBox(height: ClaySpacing.md);
    Widget amount(TextEditingController c, String label, String field) =>
        ClayTextField(
          controller: c,
          label: label,
          keyboardType: TextInputType.number,
          textDirection: TextDirection.ltr,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          error: _errors[field],
        );
    return ClayDialog(
      title: widget.oneTime ? tr('تلميذ لمرة واحدة') : tr('تلميذ مسجَّل'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (widget.oneTime) ...[
              ClayTextField(
                controller: _name,
                label: tr('الاسم'),
                autofocus: true,
                error: _errors[GuestService.fieldName],
              ),
              gap,
              ClayTextField(
                controller: _phone,
                label: tr('الهاتف (اختياري، يُسجَّل في دليل الهواتف)'),
                keyboardType: TextInputType.phone,
                textDirection: TextDirection.ltr,
                error: _errors[GuestService.fieldPhone],
              ),
              gap,
            ] else ...[
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: Text(
                  widget.students.length == 1
                      ? widget.students.single.fullName
                      : tr('{0} تلميذاً، والمبالغ لكل واحد منهم', [
                          widget.students.length,
                        ]),
                  style: Theme.of(context).textTheme.titleSmall,
                ),
              ),
              if (_errors[GuestService.fieldStudent] != null)
                Text(
                  _errors[GuestService.fieldStudent]!,
                  style: Theme.of(context).textTheme.bodySmall!
                      .copyWith(color: context.palette.status.danger),
                ),
              gap,
            ],
            amount(
              _price,
              tr('ثمن هذه الحصة ({0})', [Money.currency]),
              GuestService.fieldPrice,
            ),
            gap,
            amount(
              _teacher,
              tr('ما يأخذه الأستاذ عنه ({0})', [Money.currency]),
              GuestService.fieldTeacherAmount,
            ),
            gap,
            amount(
              _paid,
              tr('المدفوع الآن ({0})', [Money.currency]),
              GuestService.fieldPaid,
            ),
            if (_errors[GuestService.fieldSession] != null) ...[
              gap,
              Text(
                _errors[GuestService.fieldSession]!,
                style: Theme.of(context).textTheme.bodySmall!
                    .copyWith(color: context.palette.status.danger),
              ),
            ],
          ],
        ),
      ),
      actions: [
        ClayButton(label: tr('إضافة'), loading: _saving, onPressed: _submit),
        ClayButton(
          label: tr('إلغاء'),
          kind: ClayButtonKind.secondary,
          onPressed: () => Navigator.of(context).pop(),
        ),
      ],
    );
  }
}
