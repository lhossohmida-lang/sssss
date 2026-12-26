import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:school_core/school_core.dart';

import '../clay/clay_button.dart';
import '../clay/clay_icons.dart';
import '../clay/clay_inputs.dart';
import '../clay/clay_overlays.dart';
import '../theme/clay_theme.dart';
import '../theme/clay_tokens.dart';
import 'providers.dart';

/// تأكيد حذف حسّاس (الأموال): لا يعود `true` إلا بعد أن يقبل خادم المدرسة كلمة سر المستخدم نفسه.
///
/// يمنع من وجد التطبيق مفتوحاً ومن ضغط خطأً؛ وصلاحية الحذف نفسها يفحصها الخادم على كل حال.
Future<bool> confirmWithPassword(
  BuildContext context, {
  required String title,
  required String message,
  required String confirmLabel,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (_) => _PasswordDialog(
        title: title,
        message: message,
        confirmLabel: confirmLabel,
      ),
    ) ??
    false;

class _PasswordDialog extends ConsumerStatefulWidget {
  const _PasswordDialog({
    required this.title,
    required this.message,
    required this.confirmLabel,
  });

  final String title;
  final String message;
  final String confirmLabel;

  @override
  ConsumerState<_PasswordDialog> createState() => _PasswordDialogState();
}

class _PasswordDialogState extends ConsumerState<_PasswordDialog> {
  final _password = TextEditingController();
  bool _show = false;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    String? error;
    try {
      await ref.read(runtimeProvider).auth.verifyPassword(_password.text);
    } on AuthFailureException catch (e) {
      error = e.failure == AuthFailure.network
          ? tr('يلزم الإنترنت للتحقق من كلمة السر')
          : e.message;
    } on Object {
      error = tr('تعذّر التحقق من كلمة السر، أعد المحاولة');
    }
    if (!mounted) return;
    if (error == null) {
      Navigator.of(context).pop(true);
      return;
    }
    setState(() {
      _busy = false;
      _error = error;
    });
  }

  @override
  Widget build(BuildContext context) => ClayDialog(
    title: widget.title,
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(widget.message, style: Theme.of(context).textTheme.bodyMedium),
        const SizedBox(height: ClaySpacing.md),
        ClayTextField(
          key: const Key('confirm-password'),
          controller: _password,
          label: tr('كلمة سرّك'),
          error: _error,
          enabled: !_busy,
          autofocus: true,
          obscureText: !_show,
          textDirection: TextDirection.ltr,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => _submit(),
          suffix: IconButton(
            tooltip: _show ? tr('إخفاء كلمة السر') : tr('إظهار كلمة السر'),
            icon: ClayIcon(
              _show ? Icons.visibility_off_outlined : Icons.visibility_outlined,
              color: context.palette.textMuted,
            ),
            onPressed: () => setState(() => _show = !_show),
          ),
        ),
      ],
    ),
    actions: [
      ClayButton(
        label: widget.confirmLabel,
        kind: ClayButtonKind.danger,
        loading: _busy,
        onPressed: _submit,
      ),
      ClayButton(
        label: tr('إلغاء'),
        kind: ClayButtonKind.secondary,
        onPressed: _busy ? null : () => Navigator.of(context).pop(false),
      ),
    ],
  );
}
