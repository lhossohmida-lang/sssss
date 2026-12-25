import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:school_core/school_core.dart';

import '../clay/clay_button.dart';
import '../clay/clay_inputs.dart';
import '../clay/clay_overlays.dart';
import '../theme/clay_tokens.dart';
import 'auth_scaffold.dart';

/// عميل طلبات استعادة كلمة السر (يُستبدل في الاختبارات).
final Provider<PasswordRecoveryClient> passwordRecoveryClientProvider =
    Provider<PasswordRecoveryClient>((ref) {
      final client = PasswordRecoveryClient();
      ref.onDispose(client.close);
      return client;
    });

/// «نسيت كلمة السر؟»: يكتب اسمه ورقم هاتفه، فإن طابقا حسابه وصل المطوّر طلب ليرسل
/// له كلمة سر مؤقتة يدخل بها ثم يغيّرها.
Future<void> showPasswordRecoveryDialog(
  BuildContext context, {
  required String schoolUrl,
  required String schoolKey,
}) => showDialog<void>(
  context: context,
  builder: (_) =>
      PasswordRecoveryDialog(schoolUrl: schoolUrl, schoolKey: schoolKey),
);

class PasswordRecoveryDialog extends ConsumerStatefulWidget {
  const PasswordRecoveryDialog({
    required this.schoolUrl,
    required this.schoolKey,
    super.key,
  });

  final String schoolUrl;
  final String schoolKey;

  @override
  ConsumerState<PasswordRecoveryDialog> createState() =>
      _PasswordRecoveryDialogState();
}

class _PasswordRecoveryDialogState
    extends ConsumerState<PasswordRecoveryDialog> {
  final _name = TextEditingController();
  final _phone = TextEditingController();
  bool _busy = false;
  String? _nameError;
  String? _phoneError;
  RecoveryResult? _result;

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    if (_busy) return;
    final digits = _phone.text.replaceAll(RegExp(r'[\s\-.()]'), '');
    setState(() {
      _nameError = _name.text.trim().length < 2 ? tr('اكتب اسمك الكامل') : null;
      _phoneError = RegExp(r'^(\+213|00213|0)[567]\d{8}$').hasMatch(digits)
          ? null
          : tr('اكتب رقم هاتفك (مثل 0550123456)');
    });
    if (_nameError != null || _phoneError != null) return;
    setState(() => _busy = true);
    final result = await ref
        .read(passwordRecoveryClientProvider)
        .request(
          schoolUrl: widget.schoolUrl,
          key: widget.schoolKey,
          name: _name.text,
          phone: _phone.text,
        );
    if (!mounted) return;
    setState(() {
      _busy = false;
      _result = result;
    });
  }

  @override
  Widget build(BuildContext context) {
    final result = _result;
    if (result != null && result.success) {
      return ClayDialog(
        title: tr('استلمنا طلبك'),
        message: tr(result.message),
        actions: [
          ClayButton(
            label: tr('حسناً'),
            onPressed: () => Navigator.of(context).pop(),
          ),
        ],
      );
    }
    return ClayDialog(
      title: tr('نسيت كلمة السر؟'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            tr(
              'اكتب اسمك كما سجّلته المدرسة ورقم هاتفك. إن طابقا حسابك يصل طلبك إلى المطوّر فيرسل لك كلمة سر مؤقتة تدخل بها ثم تختار كلمة جديدة.',
            ),
          ),
          const SizedBox(height: ClaySpacing.md),
          ClayTextField(
            controller: _name,
            label: tr('الاسم'),
            hint: tr('اسمك كما سُجّل في المدرسة'),
            error: _nameError,
            textInputAction: TextInputAction.next,
          ),
          const SizedBox(height: ClaySpacing.md),
          ClayTextField(
            controller: _phone,
            label: tr('رقم الهاتف'),
            hint: '0550123456',
            error: _phoneError,
            keyboardType: TextInputType.phone,
            textDirection: TextDirection.ltr,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _send(),
          ),
          if (result != null) ...[
            const SizedBox(height: ClaySpacing.md),
            FormErrorText(tr(result.message)),
          ],
        ],
      ),
      actions: [
        ClayButton(label: tr('إرسال الطلب'), loading: _busy, onPressed: _send),
        ClayButton(
          label: tr('إلغاء'),
          kind: ClayButtonKind.secondary,
          onPressed: _busy ? null : () => Navigator.of(context).pop(),
        ),
      ],
    );
  }
}
