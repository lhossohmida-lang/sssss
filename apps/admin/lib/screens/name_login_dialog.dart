import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:school_core/school_core.dart';
import 'package:school_ui/school_ui.dart';

/// R28: تحويل الحسابات القائمة إلى الدخول بالاسم، بعد تأكيد، ثم عرض النتيجة وطباعة كلمات سر
/// التلاميذ الجديدة (لا تظهر ثانية).
Future<void> convertToNameLogin(BuildContext context, WidgetRef ref) async {
  final sure = await showClayConfirm(
    context,
    title: tr('الدخول بالاسم'),
    message: tr(
      'يدخل الأساتذة والعمال بأسمائهم بكلمات سرهم نفسها. ويأخذ كل تلميذ حساباً باسمه بكلمة سر جديدة تُرسل برسالة وتُطبع، وتتوقف الحسابات المشتركة القديمة. بعدها يجب تحديث كل التطبيقات. لا يمكن الرجوع عن هذا.',
    ),
    confirmLabel: tr('حوّل الآن'),
    danger: true,
  );
  if (!sure || !context.mounted) return;
  final messenger = ScaffoldMessenger.of(context);
  final NameLoginReport report;
  try {
    report = await ref.read(accountServiceProvider).convertToNameLogin();
  } on ValidationException catch (e) {
    messenger.showSnackBar(SnackBar(content: Text(e.errors.values.first)));
    return;
  }
  if (!context.mounted) return;
  await showClayDialog<void>(
    context,
    title: tr('تم التحويل'),
    content: HelpHidden(
      child: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                tr('أساتذة وعمال صار دخولهم بالاسم: {0}', [
                  report.staff.length,
                ]),
              ),
              Text(tr('حسابات تلاميذ جديدة: {0}', [report.students.length])),
              if (report.students.isNotEmpty) ...[
                const SizedBox(height: ClaySpacing.sm),
                Text(tr('اطبع كلمات السر الآن فلن تظهر ثانية:')),
                BoundedList(
                  count: report.students.length,
                  itemBuilder: (_, i) => SelectableText(
                    '${report.students[i].name}: ${report.students[i].password}',
                  ),
                ),
                const SizedBox(height: ClaySpacing.sm),
                ClayButton(
                  label: tr('طباعة كلمات السر'),
                  icon: ClayIcons.print,
                  expand: true,
                  onPressed: () => _print(context, ref, report),
                ),
                const SizedBox(height: ClaySpacing.sm),
                ClayButton(
                  label: tr('نسخ الكل'),
                  icon: Icons.copy_outlined,
                  kind: ClayButtonKind.secondary,
                  expand: true,
                  onPressed: () => Clipboard.setData(
                    ClipboardData(
                      text: [
                        for (final l in report.students)
                          '${l.name}: ${l.password}',
                      ].join('\n'),
                    ),
                  ),
                ),
              ],
              if (report.skipped.isNotEmpty) ...[
                const SizedBox(height: ClaySpacing.sm),
                Text(tr('لم يُحوَّلوا (صحّح ثم أعد التحويل):')),
                BoundedList(
                  count: report.skipped.length,
                  itemBuilder: (_, i) => Text(report.skipped[i]),
                ),
              ],
            ],
          ),
        ),
      ),
    ),
  );
}

Future<void> _print(
  BuildContext context,
  WidgetRef ref,
  NameLoginReport report,
) async {
  final settings = await ref.read(settingsServiceProvider).load();
  final font = await rootBundle.load(
    'packages/school_ui/assets/fonts/Cairo.ttf',
  );
  final bytes = await LoginListPdf.build(
    schoolName: settings.schoolName.isEmpty
        ? tr('المدرسة')
        : settings.schoolName,
    logins: report.students,
    fontData: font.buffer.asUint8List(font.offsetInBytes, font.lengthInBytes),
  );
  if (!context.mounted) return;
  await ref
      .read(pdfPresenterProvider)
      .show(
        context,
        bytes: bytes,
        fileName: 'logins.pdf',
        title: tr('أسماء الدخول'),
      );
}
