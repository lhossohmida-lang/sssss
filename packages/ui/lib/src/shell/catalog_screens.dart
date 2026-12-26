import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:school_core/school_core.dart';

import '../clay/clay_button.dart';
import '../clay/clay_container.dart';
import '../clay/clay_display.dart';
import '../clay/clay_icons.dart';
import '../clay/clay_inputs.dart';
import '../clay/clay_navigation.dart';
import '../clay/clay_overlays.dart';
import '../theme/clay_theme.dart';
import '../theme/clay_tokens.dart';
import 'providers.dart';

/// مصدر المحتوى العام للمدرسة (بالمفتاح العام وحده)؛ يُستبدل في الاختبارات.
final Provider<PublicCatalogSource> publicCatalogSourceProvider =
    Provider<PublicCatalogSource>(
      (ref) => HttpPublicCatalog(ref.watch(runtimeProvider).config),
    );

/// هل يستطيع هذا الجهاز عرض المدرسة لزائر (له خادم مدرسة)؟
final Provider<bool> visitorAvailableProvider = Provider<bool>(
  (ref) => ref.watch(runtimeProvider).config.isConfigured,
);

final publicCatalogProvider = FutureProvider.autoDispose<PublicCatalog>(
  (ref) => ref.watch(publicCatalogSourceProvider).fetch(),
);

/// سعر المادة الشهري كما يُعرض، أو `null` إن لم يُحدَّد.
String? catalogPrice(CatalogSubject subject) {
  if (subject.priceMax <= 0) return null;
  if (subject.priceMin == subject.priceMax) {
    return tr('{0} في الشهر', [Money.format(subject.priceMax)]);
  }
  return tr('من {0} إلى {1} في الشهر', [
    Money.format(subject.priceMin),
    Money.format(subject.priceMax),
  ]);
}

String _slotText(CatalogSlot slot) =>
    '${trWeekday(slot.weekday)} '
    '${DateKey.formatMinutes(slot.start)}–${DateKey.formatMinutes(slot.end)}';

/// المحتوى العام: نشاطات المدرسة بصورها، ثم المواد بأسعارها وأفواجها الجارية، وزر طلب التسجيل في كل
/// مادة إن مُرِّر [onRequest]. [header] يظهر أعلى القائمة.
class CatalogView extends ConsumerWidget {
  const CatalogView({this.onRequest, this.header = const [], super.key});

  final void Function(CatalogSubject subject)? onRequest;
  final List<Widget> header;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final catalog = ref.watch(publicCatalogProvider);
    final text = Theme.of(context).textTheme;
    Widget title(String label) => Padding(
      padding: const EdgeInsets.only(
        top: ClaySpacing.md,
        bottom: ClaySpacing.sm,
      ),
      child: Semantics(
        header: true,
        child: Text(label, style: text.titleLarge),
      ),
    );

    final body = catalog.when(
      skipLoadingOnReload: true,
      loading: () => <Widget>[
        const SizedBox(height: 260, child: ClaySkeletonList(count: 3)),
      ],
      error: (error, _) => <Widget>[
        ClayErrorView(
          message: error is CatalogException
              ? error.message
              : tr('تعذّر تحميل بيانات المدرسة'),
          onRetry: () => ref.invalidate(publicCatalogProvider),
        ),
      ],
      data: (data) => <Widget>[
        if (data.activities.isNotEmpty) ...[
          title(tr('النشاطات')),
          for (final activity in data.activities)
            ActivityCard(
              title: activity.title,
              body: activity.body,
              date: activity.date,
              image: activity.image == null
                  ? null
                  : MemoryImage(activity.image!),
            ),
        ],
        title(tr('المواد')),
        if (data.subjects.isEmpty)
          SizedBox(
            height: 220,
            child: ClayEmptyView(
              title: tr('لا مواد معروضة بعد'),
              icon: ClayIcons.subjects,
            ),
          )
        else
          for (final subject in data.subjects)
            _SubjectTile(
              subject: subject,
              groups: data.groupsOf(subject.id),
              onRequest: onRequest,
            ),
      ],
    );

    final children = [...header, ...body];
    return ListView.builder(
      padding: const EdgeInsets.all(ClaySpacing.screenPadding),
      itemCount: children.length,
      itemBuilder: (_, i) => children[i],
    );
  }
}

/// بطاقة نشاط: صورته إن اختارها المدير، وعنوانه وتاريخه ووصفه.
class ActivityCard extends StatelessWidget {
  const ActivityCard({
    required this.title,
    this.body = '',
    this.date,
    this.image,
    this.actions = const [],
    super.key,
  });

  final String title;
  final String body;
  final String? date;
  final ImageProvider? image;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.only(bottom: ClaySpacing.md),
      child: ClayCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (image != null) ...[
              ClipRRect(
                borderRadius: BorderRadius.circular(ClayRadius.md),
                child: AspectRatio(
                  aspectRatio: 16 / 9,
                  child: Image(
                    image: image!,
                    fit: BoxFit.cover,
                    semanticLabel: tr('صورة {0}', [title]),
                    errorBuilder: (_, _, _) => const SizedBox.shrink(),
                  ),
                ),
              ),
              const SizedBox(height: ClaySpacing.md),
            ],
            Text(title, style: text.titleMedium),
            if (date != null && date!.isNotEmpty)
              Text(date!, style: text.bodySmall!.copyWith(color: p.textMuted)),
            if (body.isNotEmpty) ...[
              const SizedBox(height: ClaySpacing.xs),
              Text(body, style: text.bodyMedium),
            ],
            if (actions.isNotEmpty) ...[
              const SizedBox(height: ClaySpacing.md),
              Wrap(
                spacing: ClaySpacing.sm,
                runSpacing: ClaySpacing.sm,
                children: actions,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _SubjectTile extends StatelessWidget {
  const _SubjectTile({
    required this.subject,
    required this.groups,
    required this.onRequest,
  });

  final CatalogSubject subject;
  final List<CatalogGroup> groups;
  final void Function(CatalogSubject subject)? onRequest;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final p = context.palette;
    final price = catalogPrice(subject);
    return Padding(
      padding: const EdgeInsets.only(bottom: ClaySpacing.sm),
      child: ClayCard(
        flat: true,
        padding: const EdgeInsets.all(ClaySpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(subject.label, style: text.titleMedium),
            if (price != null) Text(price, style: text.bodyMedium),
            for (final group in groups)
              Text(
                tr('الفوج {0}: {1}', [
                  group.number,
                  group.slots.map(_slotText).join('، '),
                ]),
                style: text.bodySmall!.copyWith(color: p.textMuted),
              ),
            if (onRequest != null) ...[
              const SizedBox(height: ClaySpacing.sm),
              ClayButton(
                label: tr('طلب تسجيل'),
                kind: ClayButtonKind.secondary,
                expand: true,
                onPressed: () => onRequest!(subject),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// واجهة الزائر: بلا اسم ولا كلمة سر. يرى النشاطات والمواد، ويرسل طلب تسجيل بهاتفه.
class VisitorScreen extends ConsumerWidget {
  const VisitorScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final school = ref.watch(publicCatalogProvider).value?.schoolName ?? '';
    return Scaffold(
      appBar: ClayAppBar(
        title: school.isEmpty ? tr('تصفّح المدرسة') : school,
        showBack: true,
        actions: [
          IconButton(
            tooltip: tr('تحديث'),
            icon: const ClayIcon(Icons.refresh_outlined),
            onPressed: () => ref.invalidate(publicCatalogProvider),
          ),
        ],
      ),
      body: SafeArea(
        child: CatalogView(onRequest: (subject) => _request(context, subject)),
      ),
    );
  }

  Future<void> _request(BuildContext context, CatalogSubject subject) async {
    final sent = await showDialog<bool>(
      context: context,
      builder: (_) => _VisitRequestDialog(subject: subject),
    );
    if (sent != true || !context.mounted) return;
    await showClayDialog<void>(
      context,
      title: tr('وصل طلبك'),
      message: tr('ستتصل بك المدرسة على الهاتف الذي كتبته.'),
      actions: [
        Builder(
          builder: (context) => ClayButton(
            label: tr('حسناً'),
            onPressed: () => Navigator.of(context).pop(),
          ),
        ),
      ],
    );
  }
}

class _VisitRequestDialog extends ConsumerStatefulWidget {
  const _VisitRequestDialog({required this.subject});

  final CatalogSubject subject;

  @override
  ConsumerState<_VisitRequestDialog> createState() =>
      _VisitRequestDialogState();
}

class _VisitRequestDialogState extends ConsumerState<_VisitRequestDialog> {
  final _phone = TextEditingController();
  final _name = TextEditingController();
  final _note = TextEditingController();
  bool _busy = false;
  String? _phoneError;
  String? _error;

  static String get _badPhone =>
      tr('اكتب رقم هاتف يبدأ بـ 05 أو 06 أو 07 ويتبعه 8 أرقام');

  @override
  void dispose() {
    _phone.dispose();
    _name.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    if (_busy) return;
    final valid = PhoneNumbers.isValid(_phone.text);
    setState(() {
      _phoneError = valid ? null : _badPhone;
      _error = null;
    });
    if (!valid) return;
    setState(() => _busy = true);
    try {
      final result = await ref
          .read(publicCatalogSourceProvider)
          .sendVisitRequest(
            subjectId: widget.subject.id,
            phone: PhoneNumbers.normalize(_phone.text),
            name: _name.text.trim(),
            note: _note.text.trim(),
          );
      if (!mounted) return;
      if (result == VisitRequestResult.sent) {
        Navigator.of(context).pop(true);
        return;
      }
      setState(() {
        if (result == VisitRequestResult.badPhone) {
          _phoneError = _badPhone;
        } else {
          _error = result == VisitRequestResult.busy
              ? tr('وصلت طلبات كثيرة. حاول بعد ساعة أو اتصل بالمدرسة')
              : tr('لم تعد هذه المادة متاحة');
        }
      });
    } on CatalogException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return ClayDialog(
      title: tr('طلب تسجيل: {0}', [widget.subject.label]),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ClayTextField(
            controller: _phone,
            label: tr('رقم هاتفك'),
            hint: '0550123456',
            error: _phoneError,
            keyboardType: TextInputType.phone,
            textDirection: TextDirection.ltr,
          ),
          const SizedBox(height: ClaySpacing.md),
          ClayTextField(
            controller: _name,
            label: tr('اسم التلميذ (اختياري)'),
            maxLength: 80,
          ),
          const SizedBox(height: ClaySpacing.md),
          ClayTextField(
            controller: _note,
            label: tr('ملاحظة (اختياري)'),
            maxLength: 300,
            maxLines: 3,
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: ClaySpacing.sm),
              child: Text(_error!, style: TextStyle(color: p.status.danger)),
            ),
        ],
      ),
      actions: [
        ClayButton(label: tr('إرسال الطلب'), loading: _busy, onPressed: _send),
        ClayButton(
          label: tr('إلغاء'),
          kind: ClayButtonKind.secondary,
          onPressed: _busy ? null : () => Navigator.of(context).pop(false),
        ),
      ],
    );
  }
}
