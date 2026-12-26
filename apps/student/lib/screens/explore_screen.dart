import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:school_core/school_core.dart';
import 'package:school_ui/school_ui.dart';

/// «المواد والنشاطات»: نشاطات المدرسة وموادها بأسعارها. الوليّ يطلب تسجيل أحد أبنائه في مادة، ويتابع
/// طلباته أعلى الصفحة.
class ExploreScreen extends ConsumerWidget {
  const ExploreScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final guardian = ref.watch(isGuardianProvider);
    final me = ref.watch(myParentIdProvider);
    final children = ref.watch(childrenProvider).value ?? const [];
    final requests = guardian
        ? ref.watch(joinRequestsProvider(me)).value ?? const []
        : const <JoinRequestItem>[];
    return Scaffold(
      appBar: ClayAppBar(
        title: tr('المواد والنشاطات'),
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
        child: CatalogView(
          header: [
            if (requests.isNotEmpty) ...[
              Semantics(
                header: true,
                child: Text(
                  tr('طلباتي'),
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
              const SizedBox(height: ClaySpacing.sm),
              for (final item in requests.take(10)) _RequestTile(item: item),
            ],
          ],
          onRequest: guardian && children.isNotEmpty && me != null
              ? (subject) => _request(context, me, subject, children)
              : null,
        ),
      ),
    );
  }

  Future<void> _request(
    BuildContext context,
    String parentId,
    CatalogSubject subject,
    List<StudentRow> children,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    final sent = await showDialog<bool>(
      context: context,
      builder: (_) => _ChildRequestDialog(
        parentId: parentId,
        subject: subject,
        children: children,
      ),
    );
    if (sent != true) return;
    messenger.showSnackBar(
      SnackBar(content: Text(tr('أُرسل الطلب إلى مدير المدرسة'))),
    );
  }
}

class _RequestTile extends StatelessWidget {
  const _RequestTile({required this.item});

  final JoinRequestItem item;

  @override
  Widget build(BuildContext context) {
    final (label, tone) = switch (item.request.status) {
      JoinStatus.accepted => (
        item.groupNumber == null
            ? tr('قُبل')
            : tr('قُبل: الفوج {0}', [item.groupNumber]),
        ClayTone.success,
      ),
      JoinStatus.rejected => (tr('لم يُقبل'), ClayTone.danger),
      _ => (tr('قيد المراجعة'), ClayTone.warning),
    };
    return Padding(
      padding: const EdgeInsets.only(bottom: ClaySpacing.sm),
      child: ClayCard(
        flat: true,
        padding: const EdgeInsets.all(ClaySpacing.md),
        child: Row(
          children: [
            Expanded(
              child: Text('${item.studentName ?? ''} · ${item.subjectName}'),
            ),
            const SizedBox(width: ClaySpacing.sm),
            ClayBadge(label: label, tone: tone),
          ],
        ),
      ),
    );
  }
}

class _ChildRequestDialog extends ConsumerStatefulWidget {
  const _ChildRequestDialog({
    required this.parentId,
    required this.subject,
    required this.children,
  });

  final String parentId;
  final CatalogSubject subject;
  final List<StudentRow> children;

  @override
  ConsumerState<_ChildRequestDialog> createState() =>
      _ChildRequestDialogState();
}

class _ChildRequestDialogState extends ConsumerState<_ChildRequestDialog> {
  final _note = TextEditingController();
  late String? _child = widget.children.length == 1
      ? widget.children.first.id
      : null;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    if (_busy) return;
    final child = _child;
    if (child == null) {
      setState(() => _error = tr('اختر الابن'));
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref
          .read(joinRequestServiceProvider)
          .requestForChild(
            parentId: widget.parentId,
            studentId: child,
            subjectId: widget.subject.id,
            note: _note.text,
          );
      if (mounted) Navigator.of(context).pop(true);
    } on ValidationException catch (e) {
      if (mounted) setState(() => _error = e.errors.values.join(tr('، ')));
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
          Text(tr('لأيّ ابن؟')),
          const SizedBox(height: ClaySpacing.sm),
          Wrap(
            spacing: ClaySpacing.sm,
            runSpacing: ClaySpacing.sm,
            children: [
              for (final child in widget.children)
                ClayChip(
                  label: '${child.firstName} ${child.lastName}',
                  selected: child.id == _child,
                  onTap: () => setState(() {
                    _child = child.id;
                    _error = null;
                  }),
                ),
            ],
          ),
          const SizedBox(height: ClaySpacing.md),
          ClayTextField(
            controller: _note,
            label: tr('ملاحظة للمدير (اختياري)'),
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
