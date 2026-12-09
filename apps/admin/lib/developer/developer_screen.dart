import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:school_core/school_core.dart';
import 'package:school_ui/school_ui.dart';

/// مكان حفظ كلمة سر المطوّر على جهازه (التخزين الآمن)، فلا يكتبها كل مرة.
abstract interface class DeveloperKeyStore {
  Future<String?> read();
  Future<void> write(String password);
  Future<void> clear();
}

class SecureDeveloperKeyStore implements DeveloperKeyStore {
  const SecureDeveloperKeyStore();

  static const _name = 'developer_password';
  static const _storage = FlutterSecureStorage();

  @override
  Future<String?> read() async {
    try {
      return await _storage.read(key: _name);
    } on Object {
      return null;
    }
  }

  @override
  Future<void> write(String password) async {
    try {
      await _storage.write(key: _name, value: password);
    } on Object {
      // يبقى الدخول صالحاً لهذه الجلسة وحدها.
    }
  }

  @override
  Future<void> clear() async {
    try {
      await _storage.delete(key: _name);
    } on Object {
      // لا شيء محفوظ.
    }
  }
}

/// للاختبارات.
class MemoryDeveloperKeyStore implements DeveloperKeyStore {
  MemoryDeveloperKeyStore([this.value]);

  String? value;

  @override
  Future<String?> read() async => value;

  @override
  Future<void> write(String password) async => value = password;

  @override
  Future<void> clear() async => value = null;
}

final Provider<DeveloperKeyStore> developerKeyStoreProvider =
    Provider<DeveloperKeyStore>((_) => const SecureDeveloperKeyStore());

final Provider<DeveloperConsole?> developerConsoleProvider =
    Provider<DeveloperConsole?>((ref) {
      final config = DirectoryConfig.fromEnvironment();
      if (!config.isConfigured) return null;
      final console = DeveloperConsole(config);
      ref.onDispose(console.close);
      return console;
    });

/// يفتح رابط واتساب (يُستبدل في الاختبارات).
final Provider<UrlOpener> developerUrlOpenerProvider = Provider<UrlOpener>(
  (_) => launchExternal,
);

/// معرّف تثبيت Firebase لهذا الجهاز لتصله إشعارات طلبات الاستعادة.
final Provider<Future<String?> Function()> developerDeviceIdProvider =
    Provider<Future<String?> Function()>((_) => currentPushInstallationId);

/// يفتح واجهة المطوّر فوق الشاشة الحالية (من شاشة الدخول أو لوحة التحكم).
void openDeveloperScreen(BuildContext context) {
  unawaited(
    Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => const DeveloperScreen())),
  );
}

/// واجهة المطوّر: المدارس المسجلة في الدليل وما دفعته كل واحدة، وتسجيل الدفعات
/// (العربون شهر، والباقي نهائي)، وطلبات استعادة كلمة السر.
class DeveloperScreen extends ConsumerStatefulWidget {
  const DeveloperScreen({super.key});

  @override
  ConsumerState<DeveloperScreen> createState() => _DeveloperScreenState();
}

class _DeveloperScreenState extends ConsumerState<DeveloperScreen> {
  final _passwordField = TextEditingController();
  String? _password;
  DeveloperOverview? _overview;
  bool _starting = true;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_start());
  }

  @override
  void dispose() {
    _passwordField.dispose();
    super.dispose();
  }

  DeveloperConsole? get _console => ref.read(developerConsoleProvider);

  Future<void> _start() async {
    final saved = await ref.read(developerKeyStoreProvider).read();
    if (!mounted) return;
    if (saved != null && saved.isNotEmpty) {
      await _signIn(saved, remember: false);
    }
    if (mounted) setState(() => _starting = false);
  }

  Future<void> _signIn(String password, {required bool remember}) async {
    final console = _console;
    if (console == null || password.isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final overview = await console.overview(password);
      if (remember) await ref.read(developerKeyStoreProvider).write(password);
      if (!mounted) return;
      setState(() {
        _password = password;
        _overview = overview;
      });
    } on DeveloperException catch (e) {
      if (e.failure == DeveloperFailure.denied) {
        await ref.read(developerKeyStoreProvider).clear();
      }
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _refresh() async {
    final password = _password;
    final console = _console;
    if (password == null || console == null) return;
    try {
      final overview = await console.overview(password);
      if (mounted) setState(() => _overview = overview);
    } on DeveloperException catch (e) {
      _toast(e.message);
    }
  }

  Future<void> _signOut() async {
    await ref.read(developerKeyStoreProvider).clear();
    if (!mounted) return;
    setState(() {
      _password = null;
      _overview = null;
      _passwordField.clear();
    });
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  /// ينفّذ عملية على الدليل ثم يحدّث الشاشة، ويعرض سبب الفشل.
  Future<T?> _run<T>(
    Future<T> Function(DeveloperConsole console, String password) action, {
    String? done,
  }) async {
    final password = _password;
    final console = _console;
    if (password == null || console == null) return null;
    try {
      final result = await action(console, password);
      if (done != null) _toast(done);
      await _refresh();
      return result;
    } on DeveloperException catch (e) {
      _toast(e.message);
      return null;
    }
  }

  Future<void> _registerDevice() async {
    final id = await ref.read(developerDeviceIdProvider)();
    if (id == null) {
      _toast(
        'الإشعارات غير متاحة على هذا الجهاز (تعمل على هاتف Android مع إذن الإشعارات).',
      );
      return;
    }
    await _run(
      (console, password) => console.registerDevice(password, id),
      done: 'سُجّل هذا الجهاز: تصله إشعارات طلبات استعادة كلمة السر.',
    );
  }

  @override
  Widget build(BuildContext context) {
    final console = ref.watch(developerConsoleProvider);
    if (console == null) {
      return const _Message(
        'دليل المدارس غير مضبوط في هذا البناء، فلا تعمل واجهة المطوّر.',
      );
    }
    if (_starting) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    final overview = _overview;
    if (overview == null) return _passwordForm();
    final recoveries = overview.recoveries;
    return DefaultTabController(
      length: 3,
      initialIndex: recoveries.isEmpty ? 0 : 1,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('واجهة المطوّر'),
          actions: [
            IconButton(
              tooltip: 'تحديث',
              icon: const Icon(Icons.refresh_rounded),
              onPressed: _refresh,
            ),
            IconButton(
              tooltip: 'إشعارات هذا الجهاز',
              icon: const Icon(Icons.notifications_active_outlined),
              onPressed: _registerDevice,
            ),
            IconButton(
              tooltip: 'خروج المطوّر',
              icon: const Icon(Icons.logout_rounded),
              onPressed: _signOut,
            ),
          ],
          bottom: TabBar(
            tabs: [
              Tab(text: 'المدارس (${overview.schools.length})'),
              Tab(text: 'كلمات السر (${recoveries.length})'),
              Tab(text: 'التجارب (${overview.trials.length})'),
            ],
          ),
        ),
        body: TabBarView(
          children: [
            RefreshIndicator(
              onRefresh: _refresh,
              child: _SchoolsList(
                overview: overview,
                onPayment: _payment,
                onDeletePayment: _deletePayment,
                onLicense: _license,
              ),
            ),
            RefreshIndicator(
              onRefresh: _refresh,
              child: _RecoveriesList(
                recoveries: recoveries,
                onComplete: _complete,
                onDismiss: (r) => _run(
                  (console, password) =>
                      console.resolveRecovery(password, r.id, done: false),
                  done: 'أُخفي الطلب.',
                ),
              ),
            ),
            RefreshIndicator(
              onRefresh: _refresh,
              child: _TrialsList(
                overview: overview,
                open: ref.read(developerUrlOpenerProvider),
                onFollow: (lead) => _run(
                  (console, password) => console.followTrial(
                    password,
                    lead.device,
                    followed: !lead.followed,
                  ),
                ),
                onDays: _trialDays,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _passwordForm() => Scaffold(
    appBar: AppBar(title: const Text('واجهة المطوّر')),
    body: Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(ClaySpacing.xl),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: ClayCard(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text(
                  'للمطوّر وحده: المدارس المسجلة وما دفعته كل واحدة، وطلبات '
                  'استعادة كلمة السر.',
                ),
                const SizedBox(height: ClaySpacing.lg),
                ClayTextField(
                  controller: _passwordField,
                  label: 'كلمة سر المطوّر',
                  obscureText: true,
                  textDirection: TextDirection.ltr,
                  textInputAction: TextInputAction.done,
                  onSubmitted: (v) => _signIn(v, remember: true),
                ),
                const SizedBox(height: ClaySpacing.lg),
                if (_error != null) FormErrorText(_error!),
                ClayButton(
                  label: 'دخول',
                  expand: true,
                  loading: _busy,
                  onPressed: () => _signIn(_passwordField.text, remember: true),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );

  Future<void> _payment(DeveloperSchool school, PaymentKind kind) async {
    final suggested = switch (kind) {
      PaymentKind.deposit => LicenseTerms.deposit,
      PaymentKind.remainder => (LicenseTerms.price - school.paid).clamp(
        1,
        LicenseTerms.remainder,
      ),
      PaymentKind.other => null,
    };
    final entry = await showDialog<_PaymentEntry>(
      context: context,
      builder: (_) =>
          _PaymentDialog(school: school, kind: kind, suggested: suggested),
    );
    if (entry == null) return;
    await _run(
      (console, password) => console.recordPayment(
        password,
        slug: school.slug,
        amount: entry.amount,
        kind: kind,
        note: entry.note,
      ),
      done: switch (kind) {
        PaymentKind.deposit => 'سُجّل العربون: تعمل ${school.name} شهراً.',
        PaymentKind.remainder =>
          'سُجّل الباقي: صار البرنامج نهائياً لـ${school.name}.',
        PaymentKind.other => 'سُجّلت الدفعة.',
      },
    );
  }

  Future<void> _deletePayment(SchoolPayment payment) async {
    final sure = await showClayConfirm(
      context,
      title: 'حذف الدفعة',
      message:
          'تُحذف دفعة ${Money.format(payment.amount)} من السجل. لا يتغيّر الترخيص '
          '(اضبطه يدوياً إن لزم).',
      confirmLabel: 'احذف',
      danger: true,
    );
    if (!sure) return;
    await _run(
      (console, password) => console.deletePayment(password, payment.id),
      done: 'حُذفت الدفعة.',
    );
  }

  /// يغيّر مدة تجربة هذا الشخص بالأيام (يمدّدها أو يقصّرها)؛ يطبّقها تطبيقه حين يفتحه متصلاً بالإنترنت.
  Future<void> _trialDays(TrialLead lead) async {
    final days = await showDialog<int>(
      context: context,
      builder: (_) => _TrialDaysDialog(lead: lead),
    );
    if (days == null || days == lead.trialDays) return;
    await _run(
      (console, password) => console.setTrialDays(password, lead.device, days),
      done: 'صارت تجربة ${lead.name} $days يوماً.',
    );
  }

  Future<void> _license(DeveloperSchool school) async {
    final choice = await showDialog<_LicenseChoice>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text('ترخيص ${school.name}'),
        children: [
          for (final c in _LicenseChoice.values)
            SimpleDialogOption(
              onPressed: () => Navigator.of(context).pop(c),
              child: Text(c.label),
            ),
        ],
      ),
    );
    if (choice == null) return;
    final now = _overview?.now ?? DateTime.now();
    await _run(
      (console, password) => console.setLicense(
        password,
        slug: school.slug,
        perpetual: choice == _LicenseChoice.perpetual,
        until: switch (choice) {
          _LicenseChoice.perpetual => null,
          _LicenseChoice.month => DateTime(now.year, now.month + 1, now.day),
          _LicenseChoice.stop => now.subtract(const Duration(minutes: 1)),
        },
      ),
      done: 'ضُبط الترخيص.',
    );
  }

  Future<void> _complete(RecoveryRequest request) async {
    final account = await _run(
      (console, password) => console.completeRecovery(password, request),
    );
    if (account == null || !mounted) return;
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _RecoveredDialog(
        account: account,
        open: ref.read(developerUrlOpenerProvider),
      ),
    );
  }
}

class _Message extends StatelessWidget {
  const _Message(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('واجهة المطوّر')),
    body: Center(
      child: Padding(
        padding: const EdgeInsets.all(ClaySpacing.xl),
        child: Text(text, textAlign: TextAlign.center),
      ),
    ),
  );
}

String _day(DateTime d) => '${d.year}/${d.month}/${d.day}';

String _moment(DateTime d) =>
    '${_day(d)} ${d.hour.toString().padLeft(2, '0')}:'
    '${d.minute.toString().padLeft(2, '0')}';

class _SchoolsList extends StatelessWidget {
  const _SchoolsList({
    required this.overview,
    required this.onPayment,
    required this.onDeletePayment,
    required this.onLicense,
  });

  final DeveloperOverview overview;
  final Future<void> Function(DeveloperSchool, PaymentKind) onPayment;
  final Future<void> Function(SchoolPayment) onDeletePayment;
  final Future<void> Function(DeveloperSchool) onLicense;

  @override
  Widget build(BuildContext context) {
    final schools = overview.schools;
    final perpetual = schools.where((s) => s.perpetual).length;
    return ListView(
      padding: const EdgeInsets.all(ClaySpacing.lg),
      children: [
        ClayCard(
          child: Wrap(
            spacing: ClaySpacing.xl,
            runSpacing: ClaySpacing.sm,
            children: [
              Text('المدارس: ${schools.length}'),
              Text('نهائية: $perpetual'),
              Text('مجموع المدفوع: ${Money.format(overview.totalPaid)}'),
            ],
          ),
        ),
        const SizedBox(height: ClaySpacing.md),
        if (schools.isEmpty)
          const Padding(
            padding: EdgeInsets.all(ClaySpacing.xl),
            child: Text(
              'لا مدارس مسجلة في الدليل بعد.',
              textAlign: TextAlign.center,
            ),
          ),
        for (final school in schools) ...[
          _SchoolCard(
            school: school,
            now: overview.now,
            onPayment: onPayment,
            onDeletePayment: onDeletePayment,
            onLicense: onLicense,
          ),
          const SizedBox(height: ClaySpacing.md),
        ],
      ],
    );
  }
}

class _SchoolCard extends StatelessWidget {
  const _SchoolCard({
    required this.school,
    required this.now,
    required this.onPayment,
    required this.onDeletePayment,
    required this.onLicense,
  });

  final DeveloperSchool school;
  final DateTime now;
  final Future<void> Function(DeveloperSchool, PaymentKind) onPayment;
  final Future<void> Function(SchoolPayment) onDeletePayment;
  final Future<void> Function(DeveloperSchool) onLicense;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final until = school.licenseUntil;
    final (label, tone) = school.perpetual
        ? ('نهائي', ClayTone.success)
        : school.expiredAt(now)
        ? ('متوقفة منذ ${_day(until!)}', ClayTone.danger)
        : until == null
        ? ('دون موعد', ClayTone.warning)
        : ('حتى ${_day(until)}', ClayTone.warning);
    return ClayCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: Text(school.name, style: text.titleMedium)),
              ClayBadge(label: label, tone: tone),
            ],
          ),
          const SizedBox(height: ClaySpacing.xs),
          Text(
            'دفعت ${Money.format(school.paid)} من '
            '${Money.format(LicenseTerms.price)}',
          ),
          if (school.payments.isNotEmpty) ...[
            const SizedBox(height: ClaySpacing.sm),
            for (final payment in school.payments)
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '${payment.kind.label}: ${Money.format(payment.amount)} · '
                      '${_day(payment.paidAt)}'
                      '${payment.note == null ? '' : ' · ${payment.note}'}',
                    ),
                  ),
                  IconButton(
                    tooltip: 'حذف الدفعة',
                    icon: const Icon(Icons.delete_outline_rounded),
                    onPressed: () => onDeletePayment(payment),
                  ),
                ],
              ),
          ],
          const SizedBox(height: ClaySpacing.sm),
          Wrap(
            spacing: ClaySpacing.sm,
            runSpacing: ClaySpacing.sm,
            children: [
              if (!school.perpetual)
                ClayButton(
                  label: 'تسجيل العربون (شهر)',
                  onPressed: () => onPayment(school, PaymentKind.deposit),
                ),
              if (!school.perpetual)
                ClayButton(
                  label: 'تسجيل الباقي (نهائي)',
                  onPressed: () => onPayment(school, PaymentKind.remainder),
                ),
              ClayButton(
                label: 'دفعة أخرى',
                kind: ClayButtonKind.secondary,
                onPressed: () => onPayment(school, PaymentKind.other),
              ),
              ClayButton(
                label: 'ضبط الترخيص',
                kind: ClayButtonKind.secondary,
                onPressed: () => onLicense(school),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _RecoveriesList extends StatelessWidget {
  const _RecoveriesList({
    required this.recoveries,
    required this.onComplete,
    required this.onDismiss,
  });

  final List<RecoveryRequest> recoveries;
  final Future<void> Function(RecoveryRequest) onComplete;
  final Future<void> Function(RecoveryRequest) onDismiss;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    if (recoveries.isEmpty) {
      return ListView(
        children: const [
          Padding(
            padding: EdgeInsets.all(ClaySpacing.xl),
            child: Text(
              'لا طلبات استعادة كلمة سر الآن.',
              textAlign: TextAlign.center,
            ),
          ),
        ],
      );
    }
    return ListView(
      padding: const EdgeInsets.all(ClaySpacing.lg),
      children: [
        for (final r in recoveries) ...[
          ClayCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(r.name, style: text.titleMedium),
                Text('${r.roleLabel} · ${r.schoolName}'),
                Text(
                  '${r.phone} · ${_moment(r.createdAt)}',
                  textDirection: TextDirection.ltr,
                  textAlign: TextAlign.end,
                ),
                const SizedBox(height: ClaySpacing.sm),
                Wrap(
                  spacing: ClaySpacing.sm,
                  runSpacing: ClaySpacing.sm,
                  children: [
                    ClayButton(
                      label: 'إنشاء كلمة سر مؤقتة',
                      icon: Icons.key_rounded,
                      onPressed: () => onComplete(r),
                    ),
                    ClayButton(
                      label: 'تجاهل',
                      kind: ClayButtonKind.secondary,
                      onPressed: () => onDismiss(r),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: ClaySpacing.md),
        ],
      ],
    );
  }
}

/// من جرّب البرنامج وترك اسمه ورقمه: الأحدث أولاً، مع واتساب واتصال وتعليم المتابعة (10.69).
class _TrialsList extends StatelessWidget {
  const _TrialsList({
    required this.overview,
    required this.open,
    required this.onFollow,
    required this.onDays,
  });

  final DeveloperOverview overview;
  final UrlOpener open;
  final Future<void> Function(TrialLead) onFollow;
  final Future<void> Function(TrialLead) onDays;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final now = overview.now;
    final trials = overview.trials;
    final active = trials.where((t) => t.activeAt(now)).length;
    final waiting = trials.where((t) => !t.followed).length;
    return ListView(
      padding: const EdgeInsets.all(ClaySpacing.lg),
      children: [
        ClayCard(
          child: Wrap(
            spacing: ClaySpacing.xl,
            runSpacing: ClaySpacing.sm,
            children: [
              Text('بأسمائهم: ${trials.length}'),
              Text('جارية: $active'),
              Text('لم تُتابَع: $waiting'),
              Text('بلا اسم: ${overview.anonymousTrials}'),
            ],
          ),
        ),
        if (overview.anonymousTrials > 0) ...[
          const SizedBox(height: ClaySpacing.sm),
          Text(
            '«بلا اسم»: جرّبوا بإصدار سابق ولم يفتحوا التطبيق المحدَّث بعد، فلا '
            'يُعرف عنهم شيء. يظهرون هنا حين يفتحونه ويكتبون اسمهم ورقمهم.',
            style: text.bodySmall,
          ),
        ],
        const SizedBox(height: ClaySpacing.md),
        if (trials.isEmpty)
          const Padding(
            padding: EdgeInsets.all(ClaySpacing.xl),
            child: Text(
              'لم يترك أحد اسمه ورقمه بعد.',
              textAlign: TextAlign.center,
            ),
          ),
        for (final lead in trials) ...[
          _TrialCard(
            lead: lead,
            now: now,
            open: open,
            onFollow: onFollow,
            onDays: onDays,
          ),
          const SizedBox(height: ClaySpacing.md),
        ],
      ],
    );
  }
}

class _TrialCard extends StatelessWidget {
  const _TrialCard({
    required this.lead,
    required this.now,
    required this.open,
    required this.onFollow,
    required this.onDays,
  });

  final TrialLead lead;
  final DateTime now;
  final UrlOpener open;
  final Future<void> Function(TrialLead) onFollow;
  final Future<void> Function(TrialLead) onDays;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final whatsapp = lead.whatsapp;
    final (label, tone) = lead.activeAt(now)
        ? ('جارية حتى ${_day(lead.endsAt)}', ClayTone.success)
        : ('انتهت ${_day(lead.endsAt)}', ClayTone.warning);
    return ClayCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: Text(lead.name, style: text.titleMedium)),
              ClayBadge(label: label, tone: tone),
            ],
          ),
          Text(
            lead.phone,
            textDirection: TextDirection.ltr,
            textAlign: TextAlign.end,
          ),
          Text('بدأ التجربة ${_moment(lead.startedAt)}'),
          Text('مدة التجربة: ${lead.trialDays} يوماً'),
          const SizedBox(height: ClaySpacing.sm),
          Wrap(
            spacing: ClaySpacing.sm,
            runSpacing: ClaySpacing.sm,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (whatsapp != null)
                ClayButton(
                  label: 'واتساب',
                  icon: Icons.chat_rounded,
                  onPressed: () => unawaited(open(whatsapp)),
                ),
              ClayButton(
                label: 'اتصال',
                icon: Icons.call_rounded,
                kind: ClayButtonKind.secondary,
                onPressed: () =>
                    unawaited(open(Uri(scheme: 'tel', path: lead.phone))),
              ),
              ClayButton(
                key: ValueKey('trial-days-${lead.device}'),
                label: 'مدة التجربة',
                icon: Icons.timer_outlined,
                kind: ClayButtonKind.secondary,
                onPressed: () => unawaited(onDays(lead)),
              ),
              FilterChip(
                label: const Text('تمّت المتابعة'),
                selected: lead.followed,
                onSelected: (_) => onFollow(lead),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// مدة تجربة شخص بالأيام: أرقام جاهزة أو رقم يكتبه المطوّر (1–365).
class _TrialDaysDialog extends StatefulWidget {
  const _TrialDaysDialog({required this.lead});

  final TrialLead lead;

  @override
  State<_TrialDaysDialog> createState() => _TrialDaysDialogState();
}

class _TrialDaysDialogState extends State<_TrialDaysDialog> {
  late final _days = TextEditingController(text: '${widget.lead.trialDays}');
  String? _error;

  @override
  void dispose() {
    _days.dispose();
    super.dispose();
  }

  void _save() {
    final days = int.tryParse(_days.text.trim());
    if (days == null || days < 1 || days > 365) {
      setState(() => _error = 'اكتب عدد الأيام من 1 إلى 365');
      return;
    }
    Navigator.of(context).pop(days);
  }

  @override
  Widget build(BuildContext context) {
    final lead = widget.lead;
    return ClayDialog(
      title: 'مدة تجربة ${lead.name}',
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'تُحسب من بدء تجربته (${_moment(lead.startedAt)})، وتصل جهازه حين '
            'يفتح التطبيق متصلاً بالإنترنت، ولو كانت تجربته انتهت. الافتراضية '
            '${LicenseTerms.trialDays} أيام.',
          ),
          const SizedBox(height: ClaySpacing.md),
          Wrap(
            spacing: ClaySpacing.sm,
            children: [
              for (final d in const [3, 7, 14, 30])
                ActionChip(
                  label: Text('$d'),
                  onPressed: () => setState(() {
                    _days.text = '$d';
                    _error = null;
                  }),
                ),
            ],
          ),
          const SizedBox(height: ClaySpacing.sm),
          ClayTextField(
            controller: _days,
            label: 'عدد الأيام',
            error: _error,
            keyboardType: TextInputType.number,
            textDirection: TextDirection.ltr,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          ),
        ],
      ),
      actions: [
        ClayButton(label: 'حفظ', onPressed: _save),
        ClayButton(
          label: 'إلغاء',
          kind: ClayButtonKind.secondary,
          onPressed: () => Navigator.of(context).pop(),
        ),
      ],
    );
  }
}

class _RecoveredDialog extends StatelessWidget {
  const _RecoveredDialog({required this.account, required this.open});

  final RecoveredAccount account;
  final UrlOpener open;

  @override
  Widget build(BuildContext context) {
    final whatsapp = account.whatsapp;
    return ClayDialog(
      title: 'كلمة سر مؤقتة لـ${account.name}',
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text('أرسلها لصاحبها الآن، فلن تظهر ثانية:'),
          const SizedBox(height: ClaySpacing.sm),
          SelectableText('الدخول: ${account.login}'),
          SelectableText(
            account.password,
            textDirection: TextDirection.ltr,
            style: Theme.of(context).textTheme.headlineSmall,
          ),
          const SizedBox(height: ClaySpacing.sm),
          const Text('يُطلب منه اختيار كلمة سر جديدة فور دخوله.'),
        ],
      ),
      actions: [
        if (whatsapp != null)
          ClayButton(
            label: 'إرسال عبر واتساب',
            icon: Icons.chat_rounded,
            onPressed: () => unawaited(open(whatsapp)),
          ),
        ClayButton(
          label: 'نسخ الرسالة',
          icon: Icons.copy_rounded,
          kind: ClayButtonKind.secondary,
          onPressed: () =>
              Clipboard.setData(ClipboardData(text: account.message)),
        ),
        ClayButton(
          label: 'تم',
          kind: ClayButtonKind.secondary,
          onPressed: () => Navigator.of(context).pop(),
        ),
      ],
    );
  }
}

enum _LicenseChoice {
  perpetual('نهائي'),
  month('شهر من اليوم'),
  stop('إيقاف الآن');

  const _LicenseChoice(this.label);

  final String label;
}

class _PaymentEntry {
  const _PaymentEntry(this.amount, this.note);

  final int amount;
  final String? note;
}

class _PaymentDialog extends StatefulWidget {
  const _PaymentDialog({
    required this.school,
    required this.kind,
    required this.suggested,
  });

  final DeveloperSchool school;
  final PaymentKind kind;
  final int? suggested;

  @override
  State<_PaymentDialog> createState() => _PaymentDialogState();
}

class _PaymentDialogState extends State<_PaymentDialog> {
  late final _amount = TextEditingController(
    text: widget.suggested?.toString() ?? '',
  );
  final _note = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  void _save() {
    final amount = int.tryParse(_amount.text.replaceAll(RegExp(r'\s'), ''));
    if (amount == null || amount <= 0) {
      setState(() => _error = 'اكتب المبلغ بالدينار');
      return;
    }
    final note = _note.text.trim();
    Navigator.of(context)
        .pop(_PaymentEntry(amount, note.isEmpty ? null : note));
  }

  @override
  Widget build(BuildContext context) {
    final effect = switch (widget.kind) {
      PaymentKind.deposit =>
        'يعمل البرنامج شهراً إضافياً من اليوم (أو من نهاية شهره الحالي).',
      PaymentKind.remainder => 'يصير البرنامج نهائياً لهذه المدرسة.',
      PaymentKind.other => 'تُسجَّل الدفعة فقط ولا يتغيّر الترخيص.',
    };
    return ClayDialog(
      title: '${widget.kind.label}: ${widget.school.name}',
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(effect),
          const SizedBox(height: ClaySpacing.md),
          ClayTextField(
            controller: _amount,
            label: 'المبلغ (دج)',
            error: _error,
            keyboardType: TextInputType.number,
            textDirection: TextDirection.ltr,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          ),
          const SizedBox(height: ClaySpacing.md),
          ClayTextField(controller: _note, label: 'ملاحظة (اختيارية)'),
        ],
      ),
      actions: [
        ClayButton(label: 'تسجيل', onPressed: _save),
        ClayButton(
          label: 'إلغاء',
          kind: ClayButtonKind.secondary,
          onPressed: () => Navigator.of(context).pop(),
        ),
      ],
    );
  }
}
