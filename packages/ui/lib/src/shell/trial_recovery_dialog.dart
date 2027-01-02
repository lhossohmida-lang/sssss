import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:school_core/school_core.dart';

import '../clay/clay_button.dart';
import '../clay/clay_icons.dart';
import '../clay/clay_inputs.dart';
import '../clay/clay_overlays.dart';
import '../remote_help/help_zones.dart';
import '../theme/clay_theme.dart';
import '../theme/clay_tokens.dart';
import 'auth_scaffold.dart';
import 'license_gate.dart';
import 'providers.dart';
import 'trial_link.dart';

/// عميل طلبات «نسيت كلمة السر؟» في التجربة، أو `null` في بناء بلا دليل (يُستبدل في الاختبارات).
final Provider<TrialRecoveryClient?> trialRecoveryClientProvider =
    Provider<TrialRecoveryClient?>((ref) {
      final config = DirectoryConfig.fromEnvironment();
      if (!config.isConfigured) return null;
      final client = TrialRecoveryClient(config);
      ref.onDispose(client.close);
      return client;
    });

/// يفتح «نسيت كلمة السر؟» للتجربة، أو `null` حيث لا تجربة يعرفها الدليل (مدرسة على خادم، وبناء التطوير).
///
/// [accountId]: حساب صاحب الجلسة، لمن نسي كلمته وهو داخل.
VoidCallback? trialRecoveryOpener(
  BuildContext context,
  WidgetRef ref, {
  String? accountId,
}) {
  final link = TrialLinkScope.maybeOf(context);
  if (link == null ||
      !ref.watch(runtimeProvider).isLocalMode ||
      ref.watch(trialRecoveryClientProvider) == null) {
    return null;
  }
  // يبقى صالحاً بعد إغلاق نموذج «تغيير كلمة السر» الذي فُتح منه.
  final navigator = Navigator.of(context, rootNavigator: true);
  return () => unawaited(
    showDialog<void>(
      context: navigator.context,
      barrierDismissible: false,
      builder: (_) =>
          TrialRecoveryDialog(identity: link.identity, accountId: accountId),
    ),
  );
}

/// طلب الإذن، ثم انتظار موافقة المطوّر، ثم كلمة السر الجديدة والدخول بها. إغلاقها لا يلغي الطلب: تُكمل من حيث وقفت.
class TrialRecoveryDialog extends ConsumerStatefulWidget {
  const TrialRecoveryDialog({
    required this.identity,
    this.accountId,
    this.opener = launchExternal,
    super.key,
  });

  final Future<TrialDeviceIdentity> Function() identity;
  final String? accountId;
  final UrlOpener opener;

  /// كل كم يُسأل الدليل هل وافق المطوّر.
  static const Duration pollEvery = Duration(seconds: 6);

  @override
  ConsumerState<TrialRecoveryDialog> createState() =>
      _TrialRecoveryDialogState();
}

class _TrialRecoveryDialogState extends ConsumerState<TrialRecoveryDialog> {
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  late final AppRuntime _runtime = ref.read(runtimeProvider);
  late final _preferences = DevicePreferences(_runtime.db);
  late final TrialRecoveryClient _client = ref.read(
    trialRecoveryClientProvider,
  )!;

  String? _token;
  TrialRecovery? _request;
  List<UserAccountRow> _owners = const [];
  String? _owner;
  Timer? _poll;
  bool _busy = false;
  bool _show = false;
  String? _error;
  String? _passwordError;
  String? _confirmError;

  @override
  void initState() {
    super.initState();
    unawaited(_resume());
  }

  @override
  void dispose() {
    _poll?.cancel();
    _password.dispose();
    _confirm.dispose();
    super.dispose();
  }

  Future<String> _device() async => (await widget.identity()).primary;

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } on DirectoryException catch (e) {
      if (mounted) setState(() => _error = _reason(e));
    } on AuthFailureException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  static String _reason(DirectoryException e) => switch (e.failure) {
    DirectoryFailure.offline => tr(TrialLinkFailure.offline.message),
    DirectoryFailure.rateLimited => tr(TrialLinkFailure.rateLimited.message),
    DirectoryFailure.unavailable => tr(
      'الخدمة غير متاحة الآن. أعد المحاولة بعد قليل، أو راسل المطوّر على واتساب: {0}',
      [LicenseTerms.whatsappDisplay],
    ),
  };

  /// يتابع طلباً سابقاً من هذا الجهاز إن وُجد.
  Future<void> _resume() => _run(() async {
    _token = await _preferences.read(DevicePreferences.trialRecoveryKey);
    if (_token != null) await _refresh();
  });

  Future<void> _send() => _run(() async {
    final token = TrialRecoveryClient.newToken();
    // يُحفظ قبل الإرسال: جواب ضاع في الطريق لا يضيع معه الطلب.
    await _preferences.write(DevicePreferences.trialRecoveryKey, token);
    _token = token;
    await _apply(await _client.request(await _device(), token));
  });

  Future<void> _refresh() async =>
      _apply(await _client.status(await _device(), _token!));

  Future<void> _apply(TrialRecovery request) async {
    if (request.status == TrialRecoveryStatus.approved && _owners.isEmpty) {
      final owners = await _runtime.localGateway!.owners();
      _owners = [
        for (final o in owners)
          if (widget.accountId == null || o.id == widget.accountId) o,
      ];
      _owner = _owners.firstOrNull?.id;
    }
    if (!mounted) return;
    setState(() {
      _request = request;
      _error = null;
    });
    _poll?.cancel();
    if (request.status == TrialRecoveryStatus.pending) _wait();
  }

  void _wait() => _poll = Timer(TrialRecoveryDialog.pollEvery, () async {
    try {
      await _refresh();
    } on DirectoryException catch (e) {
      if (!mounted) return;
      setState(() => _error = _reason(e));
      _wait();
    }
  });

  Future<void> _save() async {
    final owner = _owners.where((o) => o.id == _owner).firstOrNull;
    if (owner == null) return;
    setState(() {
      _passwordError = LoginCredentials.passwordProblem(_password.text);
      _confirmError = _confirm.text == _password.text
          ? null
          : tr('كلمتا السر غير متطابقتين');
    });
    if (_passwordError != null || _confirmError != null) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    final navigator = Navigator.of(context);
    await _run(() async {
      if (!await _client.use(await _device(), _token!)) {
        await _refresh();
        return;
      }
      await _runtime.localGateway!.setPassword(owner.id, _password.text);
      await _preferences.write(DevicePreferences.trialRecoveryKey, null);
      await _runtime.auth.signIn(email: owner.email, password: _password.text);
      // من شاشة الدخول يفتح الموجِّه التطبيق فتُغلق وحدها، ومن «حسابي» تُغلق هنا.
      if (mounted) navigator.pop();
      messenger?.showSnackBar(
        SnackBar(content: Text(tr('تم تغيير كلمة السر'))),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final status = _request?.status;
    return HelpHidden(
      child: ClayDialog(
        title: tr('نسيت كلمة السر؟'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ...switch (status) {
              TrialRecoveryStatus.pending => _waiting(context),
              TrialRecoveryStatus.approved => _newPassword(context),
              TrialRecoveryStatus.dismissed => [
                Text(
                  tr(
                    'لم يوافق المطوّر على هذا الطلب. أرسل طلباً جديداً ثم راسله من الرقم الذي بدأت به التجربة.',
                  ),
                ),
              ],
              TrialRecoveryStatus.expired => [
                Text(tr('انتهت صلاحية هذا الطلب. أرسل طلباً جديداً.')),
              ],
              TrialRecoveryStatus.none || null => [
                Text(
                  tr(
                    'أرسل طلباً إلى المطوّر. يتأكد أنك صاحب هذه التجربة ثم يوافق، فتختار هنا كلمة سر جديدة. بياناتك وأيام تجربتك تبقى كما هي، فلا تمسح بيانات هذا الجهاز.',
                  ),
                ),
              ],
            },
            if (_error != null) ...[
              const SizedBox(height: ClaySpacing.md),
              FormErrorText(_error!),
            ],
          ],
        ),
        actions: [
          switch (status) {
            TrialRecoveryStatus.pending => ClayButton(
              label: tr('إرسال الرقم عبر واتساب'),
              icon: Icons.chat_outlined,
              onPressed: () => unawaited(
                sendWhatsAppRequest(context, _request!.message, widget.opener),
              ),
            ),
            TrialRecoveryStatus.approved => ClayButton(
              label: tr('حفظ ودخول'),
              loading: _busy,
              onPressed: _save,
            ),
            // طلب سابق لم يُعرف حاله (انقطع الاتصال): يُسأل عنه قبل أن يحلّ محله غيره.
            null when _token != null => ClayButton(
              label: tr('إعادة المحاولة'),
              loading: _busy,
              onPressed: _resume,
            ),
            _ => ClayButton(
              label: status == null || status == TrialRecoveryStatus.none
                  ? tr('إرسال الطلب')
                  : tr('طلب جديد'),
              loading: _busy,
              onPressed: _send,
            ),
          },
          ClayButton(
            label: tr('إغلاق'),
            kind: ClayButtonKind.secondary,
            onPressed: () => Navigator.of(context).pop(),
          ),
        ],
      ),
    );
  }

  List<Widget> _waiting(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final p = context.palette;
    final hint = _request!.phoneHint;
    return [
      Text(
        hint == null
            ? tr('وصل طلبك. أرسل رقمه إلى المطوّر على واتساب ليوافق:')
            : tr(
                'وصل طلبك. أرسل رقمه إلى المطوّر من واتساب الرقم الذي بدأت به التجربة ({0}) ليوافق:',
                ['\u2066$hint\u2069'],
              ),
      ),
      const SizedBox(height: ClaySpacing.md),
      SelectableText(
        _request!.code,
        key: const ValueKey('trial-recovery-code'),
        textAlign: TextAlign.center,
        textDirection: TextDirection.ltr,
        style: text.displaySmall?.copyWith(
          fontWeight: FontWeight.w700,
          letterSpacing: 4,
        ),
      ),
      const SizedBox(height: ClaySpacing.md),
      Text(
        tr(
          'حين يوافق تظهر هنا خانة كلمة السر الجديدة. إن تأخر الرد فأغلق التطبيق وارجع إلى «نسيت كلمة السر؟» لاحقاً: يبقى طلبك 3 أيام. رقم المطوّر: {0}',
          ['\u2066${LicenseTerms.whatsappDisplay}\u2069'],
        ),
        style: text.bodySmall?.copyWith(color: p.textMuted),
      ),
    ];
  }

  List<Widget> _newPassword(BuildContext context) => [
    Text(tr('وافق المطوّر. اختر كلمة سر جديدة.')),
    const SizedBox(height: ClaySpacing.md),
    if (_owners.length > 1)
      ClayDropdown<String>(
        label: tr('رقم الدخول'),
        searchable: false,
        value: _owner,
        options: [
          for (final o in _owners)
            ClayOption(
              value: o.id,
              label:
                  '${LoginCredentials.displayLogin(o.email)} · ${o.displayName}',
            ),
        ],
        onChanged: (v) => setState(() => _owner = v),
      )
    else if (_owners.isNotEmpty)
      Text(
        tr('رقم دخولك: {0}', [
          '\u2066${LoginCredentials.displayLogin(_owners.single.email)}\u2069',
        ]),
      ),
    const SizedBox(height: ClaySpacing.md),
    ClayTextField(
      controller: _password,
      label: tr('كلمة السر الجديدة'),
      error: _passwordError,
      obscureText: !_show,
      textDirection: TextDirection.ltr,
      textInputAction: TextInputAction.next,
      suffix: IconButton(
        tooltip: _show ? tr('إخفاء كلمة السر') : tr('إظهار كلمة السر'),
        icon: ClayIcon(
          _show ? Icons.visibility_off_outlined : Icons.visibility_outlined,
          color: context.palette.textMuted,
        ),
        onPressed: () => setState(() => _show = !_show),
      ),
    ),
    const SizedBox(height: ClaySpacing.md),
    ClayTextField(
      controller: _confirm,
      label: tr('تأكيد كلمة السر الجديدة'),
      error: _confirmError,
      obscureText: !_show,
      textDirection: TextDirection.ltr,
      textInputAction: TextInputAction.done,
      onSubmitted: (_) => _save(),
    ),
  ];
}
