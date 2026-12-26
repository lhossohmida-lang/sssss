import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:school_core/school_core.dart';
import 'package:school_ui/school_ui.dart';

import 'group_students_panel.dart';
import 'payment_receipt.dart';

/// يقرأ صورة ورقة الحضور في دليل المدارس؛ `null` في الوضع المحلي أو دون دليل مهيّأ.
final Provider<SheetReader?> sheetReaderProvider = Provider<SheetReader?>((
  ref,
) {
  final runtime = ref.watch(runtimeProvider);
  final directory = DirectoryConfig.fromEnvironment();
  if (runtime.isLocalMode ||
      !runtime.config.isConfigured ||
      !directory.isConfigured) {
    return null;
  }
  final reader = DirectorySheetReader(
    directory: directory,
    schoolUrl: runtime.config.supabaseUrl,
    accessToken: () => runtime.accessToken,
  );
  ref.onDispose(reader.close);
  return reader;
});

final Provider<SheetImportService> sheetImportServiceProvider =
    Provider<SheetImportService>(
      (ref) => SheetImportService(
        groupSetup: ref.watch(groupSetupServiceProvider),
        payments: ref.watch(paymentServiceProvider),
        pastSessions: ref.watch(pastSessionsServiceProvider),
      ),
    );

/// يفتح «إدخال من صورة ورقة الحضور» لفوج فارغ في نافذة كاملة.
Future<void> openSheetImport(BuildContext context, String groupId) =>
    showDialog<void>(
      context: context,
      useSafeArea: false,
      builder: (_) =>
          Dialog.fullscreen(child: SheetImportScreen(groupId: groupId)),
    );

/// يضغط صورة الورقة قبل إرسالها (يُستبدل في الاختبارات).
final Provider<Future<Uint8List> Function(Uint8List)>
sheetImageCompressorProvider = Provider<Future<Uint8List> Function(Uint8List)>(
  (_) =>
      (raw) async => kIsWeb
      // الويب بلا isolates: يُضغط مباشرة (ثانية أو اثنتان).
      ? PhotoProcessor.compressSync(raw, sheetImageSide, sheetImageQuality)
      : PhotoProcessor.compress(
          raw,
          maxSide: sheetImageSide,
          quality: sheetImageQuality,
        ),
);

/// أطول ضلع لصورة الورقة المرسلة وجودتها: تكفي لقراءة الخط اليدوي وتبقى نحو نصف ميغابايت.
const int sheetImageSide = 2000;
const int sheetImageQuality = 80;

/// تاريخ عمود الحصة كما في الورقة: يوم/شهر.
String _short(String date) => '${date.substring(8)}/${date.substring(5, 7)}';

enum _Stage { pick, reading, review, saving, done }

/// إدخال تلاميذ فوج فارغ وحضورهم من صورة ورقة الحضور الورقية: صورة ← قراءة ← مراجعة وتصحيح ← إدخال. فوج
/// في أكثر من ورقة: تُضاف صورها واحدة بعد واحدة قبل الإدخال، مهما كثرت.
class SheetImportScreen extends ConsumerStatefulWidget {
  const SheetImportScreen({required this.groupId, super.key});

  final String groupId;

  @override
  ConsumerState<SheetImportScreen> createState() => _SheetImportScreenState();
}

class _SheetImportScreenState extends ConsumerState<SheetImportScreen> {
  _Stage _stage = _Stage.pick;
  String? _error;
  SheetReading? _reading;
  int _sessionCount = 0;

  /// الصورة التالية تُضاف إلى ما قُرئ (ورقة أخرى للفوج) بدل أن تحل محله.
  bool _appending = false;

  /// صورة بلغت أقصى ما يُقرأ من صورة واحدة: قد تكون فيها أسطر لم تُقرأ.
  bool _maybeCut = false;

  /// بطاقات المراجعة صفحات: مئات البطاقات بحقولها في صفحة واحدة تُثقل كل نقرة.
  static const int _pageSize = 40;
  int _page = 0;
  final _scroll = ScrollController();
  final List<_Row> _rows = [];
  Map<int, String> _rowErrors = const {};

  /// سبب عدم الإدخال، قرب زر الإدخال.
  String? _saveError;
  SheetImportResult? _result;

  @override
  void dispose() {
    for (final row in _rows) {
      row.dispose();
    }
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _take({required bool camera}) async {
    final reader = ref.read(sheetReaderProvider);
    if (reader == null) {
      setState(() => _error = SheetReadFailure.notConfigured.message);
      return;
    }
    Uint8List? raw;
    try {
      if (camera) {
        raw = await ref.read(photoSourceProvider).capture(context);
      } else {
        raw =
            (await ref
                    .read(fileSourceProvider)
                    .pick(
                      context,
                      extensions: const ['jpg', 'jpeg', 'png', 'webp'],
                    ))
                ?.bytes;
      }
    } on Exception {
      raw = null;
      if (mounted) setState(() => _error = tr('تعذّرت قراءة الصورة من الجهاز'));
      return;
    }
    if (raw == null || !mounted) return;
    setState(() {
      _stage = _Stage.reading;
      _error = null;
    });
    try {
      final jpeg = await ref.read(sheetImageCompressorProvider)(raw);
      final reading = await reader.read(
        jpeg,
        today: DateKey.of(DateTime.now()),
      );
      if (!mounted) return;
      final appending = _appending && _reading != null;
      final before = appending ? _rows.length : 0;
      // ما صُحِّح في المراجعة يبقى، وتُضاف إليه أسطر الورقة الجديدة تحت تواريخها.
      final all = appending ? _edited().merge(reading) : reading;
      for (final row in _rows) {
        row.dispose();
      }
      _rows
        ..clear()
        ..addAll(all.students.map(_Row.new));
      setState(() {
        _reading = all;
        _appending = false;
        _maybeCut = reading.mayBeCut;
        _page = before < _rows.length ? before ~/ _pageSize : 0;
        _sessionCount = _sheetSessions(all);
        _rowErrors = const {};
        _saveError = null;
        _stage = _Stage.review;
      });
    } on FormatException catch (e) {
      if (mounted) {
        setState(() {
          _stage = _Stage.pick;
          _error = e.message;
        });
      }
    } on SheetReadException catch (e) {
      if (mounted) {
        setState(() {
          _stage = _Stage.pick;
          _error = e.failure.message;
        });
      }
    }
  }

  /// عدد حصص الورقة: أكبر عدد من الخانات الزرقاء في سطر واحد (وتواريخ الأعمدة إن زادت عليه). آخر
  /// عمود قد يكون مظللاً دون تاريخ لأنه لم يحن بعد. لا يُؤخذ من عدد حصص الفوج المبرمجة.
  static int _sheetSessions(SheetReading reading) {
    var most = reading.dates.length;
    for (final student in reading.students) {
      if (student.paidSessions > most) most = student.paidSessions;
    }
    return most;
  }

  SheetReading _edited() =>
      _reading!.copyWith(students: [for (final r in _rows) r.value]);

  Future<void> _save() async {
    final reading = _edited();
    final errors = SheetImportService.check(reading);
    if (errors.isNotEmpty) {
      final first = errors.keys.first;
      final name = reading.students[first].name.trim();
      setState(() {
        _rowErrors = errors;
        _page = first ~/ _pageSize;
        // ظاهرة قرب الزر: الأخطاء على البطاقات وحدها قد تكون خارج الشاشة فيبدو أن الزر لا يعمل.
        _saveError = tr(
          'لم يُدخل أحد بعد: صحّح {0} من التلاميذ المعلَّمين بالأحمر أو احذفهم. أولهم {1}: {2}',
          [
            errors.length,
            name.isEmpty ? 'السطر ${first + 1}' : name,
            errors[first],
          ],
        );
      });
      // انتقال إلى أول بطاقة فيها خطأ.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final target = _rows[first].key.currentContext;
        if (target != null && target.mounted) {
          unawaited(
            Scrollable.ensureVisible(
              target,
              duration: const Duration(milliseconds: 300),
              alignment: 0.1,
            ),
          );
        }
      });
      return;
    }
    setState(() {
      _rowErrors = const {};
      _saveError = null;
      _stage = _Stage.saving;
    });
    try {
      final settings = await ref.read(settingsServiceProvider).load();
      final result = await ref
          .read(sheetImportServiceProvider)
          .apply(
            widget.groupId,
            reading,
            settings: settings,
            now: DateTime.now(),
            canPay: ref.can(
              PermissionModule.receiveMoney,
              PermissionAction.use,
            ),
          );
      ref.invalidate(groupSetupRowsProvider(widget.groupId));
      if (!mounted) return;
      setState(() {
        _result = result;
        _stage = _Stage.done;
      });
    } on ValidationException catch (e) {
      if (mounted) {
        setState(() {
          _stage = _Stage.review;
          _saveError = e.toString();
        });
      }
    } on Object catch (e) {
      // خطأ غير متوقَّع: لا تبقى الشاشة تدور، ويُعرض سببه (ما أُدخل قبله يبقى).
      if (mounted) {
        setState(() {
          _stage = _Stage.review;
          _saveError = tr('تعذّر الإدخال: {0}', [e]);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: ClayAppBar(
        title: tr('إدخال من صورة ورقة الحضور'),
        showBack: true,
      ),
      body: SafeArea(
        child: switch (_stage) {
          _Stage.pick => _pick(context),
          _Stage.reading => ClayLoadingView(
            message: tr('جارٍ قراءة الورقة… قد يستغرق ذلك دقيقة'),
          ),
          _Stage.review => _review(context),
          _Stage.saving => ClayLoadingView(
            message: tr('جارٍ إدخال التلاميذ والحضور…'),
          ),
          _Stage.done => _done(context),
        },
      ),
    );
  }

  Widget _pick(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return ListView(
      padding: const EdgeInsets.all(ClaySpacing.lg),
      children: [
        Text(
          tr(
            'صوّر ورقة حضور هذا الفوج مستقيمة وفي ضوء جيد بحيث تظهر كل الأعمدة. يُقرأ منها كل تلميذ وهاتفه، وحضوره (✓ حضر، وغ أو أي رمز آخر غاب)، وحقوق التسجيل (الخانة الخضراء)، والنقل، والحصص المدفوعة (المظللة بالأزرق). تراجع كل شيء وتصحّحه قبل الإدخال.',
          ),
          style: text.bodyLarge,
        ),
        if (_error != null) ...[
          const SizedBox(height: ClaySpacing.lg),
          FormErrorText(_error!),
        ],
        const SizedBox(height: ClaySpacing.xl),
        ClayButton(
          label: tr('تصوير الورقة'),
          icon: ClayIcons.camera,
          expand: true,
          onPressed: () => _take(camera: true),
        ),
        const SizedBox(height: ClaySpacing.md),
        ClayButton(
          label: tr('اختيار صورة من الجهاز'),
          icon: Icons.image_outlined,
          kind: ClayButtonKind.secondary,
          expand: true,
          onPressed: () => _take(camera: false),
        ),
        if (_appending) ...[
          const SizedBox(height: ClaySpacing.md),
          ClayButton(
            label: tr('رجوع'),
            kind: ClayButtonKind.secondary,
            expand: true,
            onPressed: () => setState(() {
              _appending = false;
              _error = null;
              _stage = _Stage.review;
            }),
          ),
        ],
      ],
    );
  }

  /// يفتح اختيار صورة: ورقة أخرى تُضاف إلى ما قُرئ ([append])، أو صورة تحل محله.
  void _again({required bool append}) => setState(() {
    _appending = append;
    _stage = _Stage.pick;
    _error = null;
  });

  void _goTo(int page) {
    setState(() => _page = page);
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  Widget _pager(int from, int to) => Row(
    children: [
      IconButton(
        key: const ValueKey('sheet-page-previous'),
        tooltip: tr('السابق'),
        icon: const ClayIcon(Icons.chevron_left_outlined),
        onPressed: from == 0 ? null : () => _goTo(_page - 1),
      ),
      Expanded(
        child: Text(
          tr('التلاميذ {0} إلى {1} من {2}', [from + 1, to, _rows.length]),
          textAlign: TextAlign.center,
        ),
      ),
      IconButton(
        key: const ValueKey('sheet-page-next'),
        tooltip: tr('التالي'),
        icon: const ClayIcon(Icons.chevron_right_outlined),
        onPressed: to >= _rows.length ? null : () => _goTo(_page + 1),
      ),
    ],
  );

  Widget _review(BuildContext context) {
    final reading = _reading!;
    final text = Theme.of(context).textTheme;
    final header = [
      if (reading.subject.isNotEmpty) reading.subject,
      if (reading.teacher.isNotEmpty) tr('الأستاذ {0}', [reading.teacher]),
      if (reading.group.isNotEmpty) tr('الفوج {0}', [reading.group]),
      if (reading.time.isNotEmpty) reading.time,
    ].join(' · ');
    final lastPage = _rows.isEmpty ? 0 : (_rows.length - 1) ~/ _pageSize;
    final from = math.min(_page, lastPage) * _pageSize;
    final to = math.min(from + _pageSize, _rows.length);
    // آخر عمود قد يكون مظللاً دون تاريخ لأنه لم يحن بعد: العدد أكبر الخانات الزرقاء في سطر.
    final maxPaid = _rows.fold<int>(
      _sessionCount,
      (most, r) => math.max(most, r.paidSessions),
    );
    return Column(
      children: [
        Expanded(
          // عمود في تمرير واحد (لا ListView كسول) كي تُبنى بطاقات الصفحة فيمكن الانتقال إلى أول خطأ.
          child: SingleChildScrollView(
            controller: _scroll,
            padding: const EdgeInsets.all(ClaySpacing.lg),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (header.isNotEmpty) Text(header, style: text.titleMedium),
                const SizedBox(height: ClaySpacing.sm),
                Text(
                  tr(
                    'قُرئ {0} تلميذاً و{1} حصة. انقر خانة الحصة لتغييرها (✓ حضر ← غ غاب ← — لم يكن منتسباً). الحصص قبل اليوم تُسجَّل منعقدة بحضورها، والعمود الفارغ يُترك.',
                    [_rows.length, _sessionCount],
                  ),
                  style: text.bodyMedium,
                ),
                if (_error != null) ...[
                  const SizedBox(height: ClaySpacing.md),
                  FormErrorText(_error!),
                ],
                if (_maybeCut) ...[
                  const SizedBox(height: ClaySpacing.md),
                  Text(
                    tr(
                      'قُرئ من هذه الصورة {0} تلميذاً، وهو أقصى ما يُقرأ من صورة واحدة. إن بقي في الورقة غيرهم فصوّر بقيتها بزر «إضافة ورقة أخرى».',
                      [SheetReading.photoLimit],
                    ),
                    key: const ValueKey('sheet-may-be-cut'),
                    style: text.bodyMedium!.copyWith(
                      color: context.palette.status.warning,
                    ),
                  ),
                ],
                if (lastPage > 0) _pager(from, to),
                for (var i = from; i < to; i++) ...[
                  const SizedBox(height: ClaySpacing.md),
                  _StudentCard(
                    key: _rows[i].key,
                    row: _rows[i],
                    dates: reading.dates,
                    maxPaid: maxPaid,
                    error: _rowErrors[i],
                    onChanged: () => setState(() {}),
                    onRemove: () => setState(() {
                      _rows.removeAt(i).dispose();
                      _rowErrors = const {};
                      _saveError = null;
                    }),
                  ),
                ],
                if (lastPage > 0) _pager(from, to),
              ],
            ),
          ),
        ),
        if (_saveError != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(
              ClaySpacing.lg,
              ClaySpacing.md,
              ClaySpacing.lg,
              0,
            ),
            child: FormErrorText(
              _saveError!,
              key: const ValueKey('sheet-save-error'),
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(
            ClaySpacing.lg,
            ClaySpacing.md,
            ClaySpacing.lg,
            0,
          ),
          child: ClayButton(
            key: const ValueKey('sheet-add-page'),
            label: tr('إضافة ورقة أخرى'),
            icon: ClayIcons.camera,
            kind: ClayButtonKind.secondary,
            expand: true,
            onPressed: () => _again(append: true),
          ),
        ),
        Padding(
          padding: const EdgeInsets.all(ClaySpacing.lg),
          child: Row(
            children: [
              Expanded(
                child: ClayButton(
                  label: tr('صورة أخرى'),
                  kind: ClayButtonKind.secondary,
                  expand: true,
                  onPressed: () => _again(append: false),
                ),
              ),
              const SizedBox(width: ClaySpacing.md),
              Expanded(
                child: ClayButton(
                  label: tr('إدخال {0} تلميذ', [_rows.length]),
                  icon: ClayIcons.add,
                  expand: true,
                  onPressed: _rows.isEmpty ? null : _save,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _done(BuildContext context) {
    final result = _result!;
    final text = Theme.of(context).textTheme;
    return ListView(
      padding: const EdgeInsets.all(ClaySpacing.lg),
      children: [
        Text(
          tr('أُضيف {0} تلميذاً، وسُجِّلت {1} حصة ماضية بحضورها{2}.', [
            result.added.length,
            result.sessions,
            result.payments.isEmpty
                ? ''
                : '، و${result.payments.length} دفعة بوصولها',
          ]),
          style: text.titleMedium,
        ),
        if (result.sessionsError != null) ...[
          const SizedBox(height: ClaySpacing.md),
          FormErrorText(
            tr('لم تُسجَّل الحصص الماضية: {0}', [result.sessionsError]),
          ),
        ],
        for (final entry in result.failed.entries) ...[
          const SizedBox(height: ClaySpacing.sm),
          FormErrorText('${entry.key}: ${entry.value}'),
        ],
        for (final entry in result.skippedDates.entries) ...[
          const SizedBox(height: ClaySpacing.sm),
          Text(
            tr('حصة {0} لم تُسجَّل: {1}', [_short(entry.key), entry.value]),
            style: text.bodyMedium,
          ),
        ],
        const SizedBox(height: ClaySpacing.xl),
        if (result.payments.isNotEmpty) ...[
          ClayButton(
            label: tr('وصولات الدفعات'),
            icon: Icons.receipt_long_outlined,
            kind: ClayButtonKind.secondary,
            expand: true,
            onPressed: () => announcePayments(
              context,
              result.payments,
              message: tr('دفعات ورقة الحضور'),
            ),
          ),
          const SizedBox(height: ClaySpacing.md),
        ],
        ClayButton(
          label: tr('تم'),
          expand: true,
          onPressed: () => Navigator.of(context).pop(),
        ),
      ],
    );
  }
}

/// سطر تلميذ قيد المراجعة: حقوله النصية وما يُختار بالنقر.
class _Row {
  _Row(SheetStudent s)
    : first = TextEditingController(text: s.firstName),
      last = TextEditingController(text: s.lastName),
      phone = TextEditingController(text: s.phone),
      transportPrice = TextEditingController(
        text: s.transportPrice > 0 ? '${s.transportPrice}' : '',
      ),
      marks = [...s.marks],
      registrationPaid = s.registrationPaid,
      transport = s.transport,
      paidSessions = s.paidSessions,
      freeSessions = s.freeSessions,
      paymentDate = s.paymentDate,
      free = s.free;

  /// مفتاح بطاقة التلميذ: للانتقال إليها عند خطئها.
  final GlobalKey key = GlobalKey();
  final TextEditingController first;
  final TextEditingController last;
  final TextEditingController phone;
  final TextEditingController transportPrice;
  final List<SheetMark> marks;
  bool registrationPaid;
  bool transport;
  int paidSessions;

  /// ما قُرئ من الورقة ويُعرض للمراجع: الخانات البرتقالية و«تاريخ الدفع».
  final int freeSessions;
  final String paymentDate;

  /// مجاني: يُضاف معفىً على المدرسة دون حصص مدفوعة.
  bool free;

  SheetStudent get value => SheetStudent(
    firstName: first.text.trim(),
    lastName: last.text.trim(),
    phone: phone.text.replaceAll(RegExp(r'\D'), ''),
    marks: marks,
    registrationPaid: registrationPaid,
    transport: transport,
    transportPrice: int.tryParse(transportPrice.text.trim()) ?? 0,
    paidSessions: paidSessions,
    freeSessions: freeSessions,
    paymentDate: paymentDate,
    free: free,
  );

  void dispose() {
    first.dispose();
    last.dispose();
    phone.dispose();
    transportPrice.dispose();
  }
}

class _StudentCard extends StatelessWidget {
  const _StudentCard({
    required this.row,
    required this.dates,
    required this.maxPaid,
    required this.onChanged,
    required this.onRemove,
    this.error,
    super.key,
  });

  final _Row row;
  final List<String> dates;

  /// أقصى الحصص المدفوعة: أكبر من عدد التواريخ وعدد حصص الدورة.
  final int maxPaid;
  final String? error;
  final VoidCallback onChanged;
  final VoidCallback onRemove;

  static String _symbol(SheetMark mark) => switch (mark) {
    SheetMark.present => '✓',
    SheetMark.absent => tr('غ'),
    SheetMark.none => '—',
  };

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return ClayCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: ClayTextField(controller: row.first, label: tr('الاسم')),
              ),
              const SizedBox(width: ClaySpacing.sm),
              Expanded(
                child: ClayTextField(controller: row.last, label: tr('اللقب')),
              ),
              IconButton(
                tooltip: tr('حذف من الإدخال'),
                icon: const ClayIcon(ClayIcons.delete),
                onPressed: onRemove,
              ),
            ],
          ),
          const SizedBox(height: ClaySpacing.sm),
          ClayTextField(
            controller: row.phone,
            label: tr('هاتف الوليّ'),
            keyboardType: TextInputType.phone,
            textDirection: TextDirection.ltr,
          ),
          const SizedBox(height: ClaySpacing.sm),
          _Switch(
            label: tr('دفع حقوق التسجيل'),
            value: row.registrationPaid,
            onChanged: (v) {
              row.registrationPaid = v;
              onChanged();
            },
          ),
          _Switch(
            label: tr('يستعمل النقل'),
            value: row.transport,
            onChanged: (v) {
              row.transport = v;
              onChanged();
            },
          ),
          if (row.transport)
            ClayTextField(
              controller: row.transportPrice,
              label: tr('سعر النقل الشهري (دج)'),
              keyboardType: TextInputType.number,
            ),
          if (row.freeSessions > 0 || row.paymentDate.isNotEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: ClaySpacing.xs),
              child: Text(
                [
                  if (row.freeSessions > 0)
                    tr('حصص مجانية: {0}', [row.freeSessions]),
                  if (row.paymentDate.isNotEmpty)
                    tr('تاريخ الدفع: {0}', [row.paymentDate]),
                ].join('   ·   '),
                style: TextStyle(color: p.textMuted),
              ),
            ),
          if (row.paidSessions > 0 && row.freeSessions > 0)
            Padding(
              key: const ValueKey('sheet-mixed-shading'),
              padding: const EdgeInsets.symmetric(vertical: ClaySpacing.xs),
              child: Text(
                tr(
                  'في هذا الصف خانات زرقاء وبرتقالية معاً: تحقّق في الورقة من الحصص المدفوعة والمجانية.',
                ),
                style: TextStyle(color: p.status.warning),
              ),
            ),
          _Switch(
            label: tr('مجاني'),
            value: row.free,
            onChanged: (v) {
              row.free = v;
              onChanged();
            },
          ),
          if (!row.free)
            Row(
              children: [
                Expanded(child: Text(tr('حصص مدفوعة (المظللة بالأزرق)'))),
                IconButton(
                  tooltip: tr('أقل'),
                  icon: const ClayIcon(Icons.remove_outlined),
                  onPressed: row.paidSessions == 0
                      ? null
                      : () {
                          row.paidSessions--;
                          onChanged();
                        },
                ),
                Text('${row.paidSessions}'),
                IconButton(
                  key: const ValueKey('sheet-paid-more'),
                  tooltip: tr('أكثر'),
                  icon: const ClayIcon(Icons.add_outlined),
                  onPressed: row.paidSessions >= maxPaid
                      ? null
                      : () {
                          row.paidSessions++;
                          onChanged();
                        },
                ),
              ],
            ),
          if (dates.isNotEmpty || maxPaid > 0)
            Wrap(
              spacing: ClaySpacing.xs,
              runSpacing: ClaySpacing.xs,
              children: [
                for (var i = 0; i < dates.length; i++)
                  ClayChip(
                    label: '${_short(dates[i])} ${_symbol(row.marks[i])}',
                    selected: row.marks[i] == SheetMark.present,
                    color: row.marks[i] == SheetMark.absent
                        ? p.status.danger
                        : null,
                    onTap: () {
                      row.marks[i] = row.marks[i].next;
                      onChanged();
                    },
                  ),
                // حصص الدورة التي لم تحن بعد (عمود بلا تاريخ): تُعدّ في المدفوعة ولا حضور لها.
                for (var i = dates.length; i < maxPaid; i++)
                  ClayChip(label: tr('الحصة {0} · لم تحن', [i + 1])),
              ],
            ),
          if (error != null) ...[
            const SizedBox(height: ClaySpacing.sm),
            FormErrorText(error!),
          ],
        ],
      ),
    );
  }
}

class _Switch extends StatelessWidget {
  const _Switch({
    required this.label,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: ClaySpacing.xs),
    child: Row(
      children: [
        Expanded(child: Text(label)),
        ClayToggle(value: value, onChanged: onChanged, semanticLabel: label),
      ],
    ),
  );
}
