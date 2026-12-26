import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:google_sign_in_desktop/google_sign_in_desktop.dart';
import 'package:google_sign_in_platform_interface/google_sign_in_platform_interface.dart';
import 'package:school_core/school_core.dart';

import 'package:school_ui/school_ui.dart';

import 'drive_sheets.dart';

const String _driveScope = 'https://www.googleapis.com/auth/drive.file';
const List<String> _driveScopes = [_driveScope];

/// بريد المالك الافتراضي من وقت البناء (بناء خاص بمدرسة). الإصدار العام يتركه فارغاً فيضبطه المالك
/// على جهازه، فلا يُضمَّن بريد شخصي في ملف APK علني.
const String _buildOwnerEmail = String.fromEnvironment(
  'GOOGLE_DRIVE_OWNER_EMAIL',
);

/// هوية حساب Drive الذي صودق به على الجهاز.
class DriveAccount {
  const DriveAccount({
    required this.email,
    required this.isOwner,
    this.displayName,
  });

  final String email;
  final bool isOwner;
  final String? displayName;
}

/// العقد الذي تستعمله الشاشة، ويمكن استبداله في اختبارات الواجهة.
abstract interface class DriveController {
  bool get isConfigured;
  String get configurationMessage;

  /// بريد حساب Google المالك المعتمد لربط Drive على هذا الجهاز (فارغ إن لم يُضبط).
  String get ownerEmail;

  /// يحفظ بريد المالك لهذا الجهاز (لا يُزامَن)؛ يرمي [FormatException] إن لم يكن صالحاً.
  Future<void> setOwnerEmail(String email);
  Stream<DriveAccount?> get accountChanges;
  Stream<List<UploadQueueRow>> get queueChanges;
  Stream<String?> get backupStatusChanges;
  Future<void> initialize();
  Future<void> signIn();
  Future<void> signOut();
  Future<int> addFiles(List<PlatformFile> files, DriveUploadKind kind);
  Future<int> uploadPending();
  Future<int> retryFailed();

  /// أوراق حضور الأفواج PDF في مجلد «أوراق الحضور» (NEXT_PLAN §3): هل الرفع مفعّل على هذا الجهاز؟
  Future<bool> attendanceSheetsEnabled();
  Future<void> setAttendanceSheetsEnabled(bool enabled);

  /// يضع في الطابور أوراق الأفواج التي تغيّرت ([force]: كلها) ويعيد عددها.
  Future<int> enqueueAttendanceSheets({bool force = false});
  Future<void> dispose();
}

final Provider<DriveController> driveControllerProvider =
    Provider<DriveController>((ref) {
      final controller = GoogleDriveController(ref.watch(runtimeProvider));
      ref.onDispose(() => unawaited(controller.dispose()));
      return controller;
    });

final StreamProvider<DriveAccount?> driveAccountProvider =
    StreamProvider<DriveAccount?>((ref) {
      return ref.watch(driveControllerProvider).accountChanges;
    });

final StreamProvider<List<UploadQueueRow>> driveQueueProvider =
    StreamProvider<List<UploadQueueRow>>((ref) {
      return ref.watch(driveControllerProvider).queueChanges;
    });

final StreamProvider<String?> driveBackupStatusProvider =
    StreamProvider<String?>((ref) {
      return ref.watch(driveControllerProvider).backupStatusChanges;
    });

/// يهيّئ النسخ اليومية مرة عند بدء تطبيق الإدارة، حتى إن لم تُفتح شاشة Drive.
class DriveBackupLifecycle extends ConsumerStatefulWidget {
  const DriveBackupLifecycle({required this.child, super.key});

  final Widget child;

  @override
  ConsumerState<DriveBackupLifecycle> createState() =>
      _DriveBackupLifecycleState();
}

class _DriveBackupLifecycleState extends ConsumerState<DriveBackupLifecycle> {
  @override
  void initState() {
    super.initState();
    unawaited(
      ref.read(driveControllerProvider).initialize().catchError((Object _) {}),
    );
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// ربط Google Sign-In على Android وiPhone وتدفق PKCE ذي loopback على Windows.
/// رموز سطح المكتب تبقى في التخزين الآمن للنظام، ورمز Drive قصير العمر لا
/// يُكتب في قاعدة التطبيق أو في سجل العمليات.
class GoogleDriveController implements DriveController {
  GoogleDriveController(this.runtime)
    : _windowsClientId = const String.fromEnvironment(
        'GOOGLE_DRIVE_WINDOWS_CLIENT_ID',
      ),
      _windowsClientSecret = const String.fromEnvironment(
        'GOOGLE_DRIVE_WINDOWS_CLIENT_SECRET',
      ),
      _serverClientId = const String.fromEnvironment('GOOGLE_SERVER_CLIENT_ID'),
      _iosClientId = const String.fromEnvironment(
        'GOOGLE_DRIVE_IOS_CLIENT_ID',
      ) {
    _preferences = DevicePreferences(runtime.db);
    // في المتصفح لا مجلدات (ولا Drive): `parent` يستعمل Platform فيرمي هناك.
    final staging = kIsWeb
        ? Directory('drive_uploads')
        : Directory(
            '${runtime.photosDirectory.parent.path}${platformPathSeparator}drive_uploads',
          );
    _queue = DriveQueueService(
      runtime.db,
      runtime.writer,
      stagingDirectory: staging,
    );
    _store = GoogleDriveFileStore(accessToken: _accessToken);
    _worker = UploadWorker(runtime.db, runtime.writer, _store);
    _sheets = DriveSheetsUploader.forRuntime(runtime, _queue);
    // النسخة الاحتياطية اليومية: ملف Excel لكل بيانات المدرسة (مع أوراق الحضور PDF)، لا نسخة SQLite.
    _data = kIsWeb || runtime.databaseFile == null
        ? null
        : SchoolDataWorkbook(db: runtime.db, preferences: _preferences);
  }

  final AppRuntime runtime;

  /// بريد المالك المعتمد: ما ضبطه المالك على هذا الجهاز، وإلا الافتراضي من وقت البناء.
  String _ownerEmail = _buildOwnerEmail;
  late final DevicePreferences _preferences;
  final String _windowsClientId;
  final String _windowsClientSecret;

  /// معرّف عميل Web في Google Cloud: يلزم تسجيل الدخول على Android (Credential
  /// Manager) إن لم يضمّنه ملف google-services.json.
  final String _serverClientId;

  /// معرّف عميل iOS في Google Cloud (نوع iOS، معرّف الحزمة dz.school.admin): يلزم Drive على iPhone، ويضيف
  /// مسار ios في CI مخطّطه المعكوس إلى Info.plist.
  final String _iosClientId;
  final FlutterSecureStorage _secureStorage = const FlutterSecureStorage();
  final StreamController<DriveAccount?> _accountController =
      StreamController<DriveAccount?>.broadcast();
  late final DriveQueueService _queue;
  late final GoogleDriveFileStore _store;
  late final UploadWorker _worker;
  late final DriveSheetsUploader _sheets;
  final StreamController<String?> _backupStatusController =
      StreamController<String?>.broadcast();
  late final SchoolDataWorkbook? _data;
  StreamSubscription<GoogleSignInAuthenticationEvent>? _authSubscription;
  Timer? _uploadTimer;
  Timer? _dailyBackupTimer;
  GoogleSignInAccount? _googleAccount;
  DriveAccount? _account;
  Future<void>? _initializing;
  Future<int>? _uploading;
  Future<void>? _googleInit;
  bool _initialized = false;
  bool _googleReady = false;
  bool _closed = false;
  bool _creatingBackup = false;
  String? _backupStatus;

  @override
  bool get isConfigured =>
      _ownerEmail.trim().isNotEmpty &&
      (_isAndroid ||
          (_isIOS && _iosClientId.trim().isNotEmpty) ||
          (_isWindows &&
              _windowsClientId.trim().isNotEmpty &&
              _windowsClientSecret.trim().isNotEmpty));

  @override
  String get configurationMessage {
    if (_ownerEmail.trim().isEmpty) {
      return tr('أدخل بريد حساب Google المالك (زر «ضبط البريد») لتفعيل الربط.');
    }
    if (_isWindows &&
        (_windowsClientId.trim().isEmpty ||
            _windowsClientSecret.trim().isEmpty)) {
      return tr('بيانات OAuth لنسخة Windows لم تُضبط بعد.');
    }
    if (_isIOS && _iosClientId.trim().isEmpty) {
      return tr(
        'معرّف عميل iOS لـGoogle (GOOGLE_DRIVE_IOS_CLIENT_ID) لم يُضبط في هذا البناء.',
      );
    }
    if (!_isWindows && !_isAndroid && !_isIOS) {
      return tr(
        'Google Drive متاح في تطبيق الإدارة المثبّت على Android وiPhone وWindows، لا في نسخة المتصفح.',
      );
    }
    return tr('أضف إعداد OAuth الخاص بتطبيق Android إلى بناء الإدارة.');
  }

  @override
  String get ownerEmail => _ownerEmail;

  @override
  Future<void> setOwnerEmail(String email) async {
    final saved = await _preferences.saveDriveOwnerEmail(email);
    _ownerEmail = saved ?? _buildOwnerEmail;
    // أهلية الحساب المتصل تتبع البريد الجديد، ثم يُهيَّأ الربط إن صار ممكناً.
    if (_googleAccount != null) _setAccount(_googleAccount);
    await _ensureGoogle();
  }

  @override
  Stream<DriveAccount?> get accountChanges async* {
    yield _account;
    yield* _accountController.stream;
  }

  @override
  Stream<List<UploadQueueRow>> get queueChanges => _queue.watchQueue();

  @override
  Stream<String?> get backupStatusChanges async* {
    yield _backupStatus;
    yield* _backupStatusController.stream;
  }

  @override
  Future<void> initialize() {
    return _initializing ??= _initialize();
  }

  Future<void> _initialize() async {
    if (_initialized) return;
    _ownerEmail = await _preferences.driveOwnerEmail() ?? _buildOwnerEmail;
    if (_data != null) {
      try {
        await AutoBackupFolders.ensure(_preferences);
      } on Object catch (error) {
        _setBackupStatus(
          tr('تعذّر تجهيز مجلدات النسخ على هذا الجهاز: {0}', [error]),
        );
      }
    }
    await _maybeCreateDailyBackup();
    // الأوراق تُبنى في الخلفية كي لا تؤخّر فتح التطبيق.
    unawaited(_maybeEnqueueSheets());
    _dailyBackupTimer ??= Timer.periodic(
      const Duration(hours: 1),
      (_) => unawaited(_hourly()),
    );
    _initialized = true;
    await _ensureGoogle();
  }

  /// يهيّئ Google Sign-In مرة واحدة حين يصير الربط ممكناً (بعد ضبط بريد المالك على الأقل).
  Future<void> _ensureGoogle() async {
    if (_googleReady || !isConfigured) return;
    try {
      await (_googleInit ??= _initializeGoogle());
    } on Object {
      _googleInit = null;
      rethrow;
    }
  }

  Future<void> _initializeGoogle() async {
    final google = GoogleSignIn.instance;
    if (_isWindows) {
      final platform = GoogleSignInPlatform.instance;
      if (platform is! GoogleSignInDesktop) {
        throw StateError(tr('مكوّن Google Sign-In لنسخة Windows غير مسجّل.'));
      }
      platform
        ..clientSecret = _windowsClientSecret
        ..tokenDataStore = _SecureDriveTokenStore(
          _secureStorage,
          runtime.config.schoolKey,
        );
    }
    await google.initialize(
      clientId: _isWindows
          ? _windowsClientId
          : _isIOS
          ? _iosClientId
          : null,
      serverClientId: _isAndroid && _serverClientId.isNotEmpty
          ? _serverClientId
          : null,
    );
    _authSubscription = google.authenticationEvents.listen(
      (event) {
        if (event is GoogleSignInAuthenticationEventSignIn) {
          _setAccount(event.user);
        } else if (event is GoogleSignInAuthenticationEventSignOut) {
          _setAccount(null);
        }
      },
      onError: (Object error, StackTrace stack) {
        if (!_accountController.isClosed) {
          _accountController.addError(error, stack);
        }
      },
    );
    _googleReady = true;
    final lightweight = google.attemptLightweightAuthentication();
    if (lightweight != null) {
      final account = await lightweight;
      if (account != null) _setAccount(account);
    }
  }

  @override
  Future<void> signIn() async {
    if (!isConfigured) throw StateError(configurationMessage);
    await initialize();
    await _ensureGoogle();
    if (_account case final current? when !current.isOwner) {
      await GoogleSignIn.instance.signOut();
    }
    final account = await GoogleSignIn.instance.authenticate();
    if (!_matchesOwner(account.email)) {
      await GoogleSignIn.instance.signOut();
      _setAccount(null);
      throw StateError(tr('استخدم حساب Google المالك: {0}', [_ownerEmail]));
    }
    await account.authorizationClient.authorizeScopes(_driveScopes);
    _setAccount(account);
    _startUploadTimer();
    await uploadPending();
  }

  @override
  Future<void> signOut() async {
    _uploadTimer?.cancel();
    _uploadTimer = null;
    if (_googleReady) await GoogleSignIn.instance.signOut();
    _setAccount(null);
  }

  @override
  Future<int> addFiles(List<PlatformFile> files, DriveUploadKind kind) async {
    var added = 0;
    for (final file in files) {
      if (await _queue.enqueueStream(
        bytes: file.readAsByteStream(),
        fileName: file.name,
        kind: kind,
      )) {
        added++;
      }
    }
    if (_account?.isOwner == true) unawaited(uploadPending());
    return added;
  }

  @override
  Future<int> uploadPending() {
    if (_account?.isOwner != true) return Future.value(0);
    final running = _uploading;
    if (running != null) return running;
    final upload = _uploadAndRetain().whenComplete(() => _uploading = null);
    _uploading = upload;
    return upload;
  }

  @override
  Future<int> retryFailed() async {
    final count = await _queue.retryFailed();
    if (_account?.isOwner == true) await uploadPending();
    return count;
  }

  /// نسخة اليوم من بيانات المدرسة (Excel) في مجلد Excel على هذا الجهاز، ثم في طابور Drive.
  Future<bool> _enqueueDailyBackup() async {
    final data = _data;
    if (data == null || _creatingBackup) return false;
    _creatingBackup = true;
    try {
      final folder = await _preferences.read(
        AttendanceWorkbookService.folderKey,
      );
      if (folder == null) return false;
      final file = await data.runDaily(folder) ?? data.todayFile(folder);
      if (!await file.exists()) return false;
      final fileName = file.uri.pathSegments.last;
      final remotePath = '${DriveUploadKind.backup.folder}/$fileName';
      if (await _queue.hasQueuedRemotePath(remotePath)) return false;
      return await _queue.enqueueFile(
        sourcePath: file.path,
        fileName: fileName,
        kind: DriveUploadKind.backup,
      );
    } finally {
      _creatingBackup = false;
    }
  }

  Future<void> _hourly() async {
    await _maybeCreateDailyBackup();
    await _maybeEnqueueSheets();
  }

  @override
  Future<bool> attendanceSheetsEnabled() => _sheets.isEnabled();

  @override
  Future<void> setAttendanceSheetsEnabled(bool enabled) async {
    await _sheets.setEnabled(enabled);
    if (enabled) unawaited(_maybeEnqueueSheets());
  }

  @override
  Future<int> enqueueAttendanceSheets({bool force = false}) async {
    if (kIsWeb) return 0;
    final added = await _sheets.run(force: force);
    await _queue.cleanupUploadedSheetFiles();
    if (_account?.isOwner == true) unawaited(uploadPending());
    return added;
  }

  /// رفع أوراق الحضور الساعي: لا يوقف النسخة الاحتياطية إن فشل، ويُكتب سببه في حالة النسخ.
  Future<void> _maybeEnqueueSheets() async {
    // مثل النسخة اليومية: لا تلقائياً إلا لتطبيق بقاعدة على القرص (لا المتصفح ولا قاعدة الاختبار في الذاكرة).
    if (kIsWeb || _closed || runtime.databaseFile == null) return;
    try {
      if (!await _sheets.isEnabled()) return;
      final added = await enqueueAttendanceSheets();
      if (added > 0) {
        _setBackupStatus(
          tr('جُهّزت {0} من أوراق الحضور وتنتظر الرفع إلى Drive.', [added]),
        );
      }
    } on Object catch (error) {
      _setBackupStatus(tr('تعذّر تجهيز أوراق الحضور: {0}', [error]));
    }
  }

  Future<void> _maybeCreateDailyBackup() async {
    if (_data == null || _closed) return;
    try {
      final created = await _enqueueDailyBackup();
      if (created) {
        _setBackupStatus(
          tr('جُهّزت نسخة اليوم (Excel) وتنتظر الرفع إلى Drive.'),
        );
      }
    } on Object catch (error) {
      _setBackupStatus(tr('تعذّر إنشاء النسخة اليومية: {0}', [error]));
    }
  }

  Future<int> _uploadAndRetain() async {
    final uploaded = await _worker.processPending(
      buckets: const {DriveQueueService.bucket},
    );
    if (_account?.isOwner == true) {
      try {
        await _queue.cleanupUploadedBackupFiles();
        await _queue.cleanupUploadedSheetFiles();
        if (uploaded > 0) await _pruneBackups();
      } on Object catch (error) {
        _setBackupStatus(
          tr('رُفعت الملفات، وتعذّر تطبيق الاحتفاظ: {0}', [error]),
        );
      }
    }
    return uploaded;
  }

  Future<void> _pruneBackups() async {
    final backups = (await _store.listDirectory(
      DriveUploadKind.backup.folder,
    )).where(_isDatedBackup).toList()..sort((a, b) => b.name.compareTo(a.name));
    for (final old in backups.skip(30)) {
      await _store.deleteFile(old.id);
      await _queue.discardUploadedBackup(
        '${DriveUploadKind.backup.folder}/${old.name}',
      );
    }
  }

  bool _isDatedBackup(DriveFileInfo file) {
    final match = RegExp(r'^بيانات-(\d{4}-\d{2}-\d{2})\.xlsx$')
        .firstMatch(file.name);
    return match != null && DateTime.tryParse(match.group(1)!) != null;
  }

  void _setBackupStatus(String? value) {
    _backupStatus = value;
    if (!_backupStatusController.isClosed) _backupStatusController.add(value);
  }

  Future<String?> _accessToken() async {
    final account = _googleAccount;
    if (account == null || !_matchesOwner(account.email)) return null;
    final authorization = await account.authorizationClient
        .authorizationForScopes(_driveScopes);
    return authorization?.accessToken;
  }

  bool _matchesOwner(String email) =>
      email.trim().toLowerCase() == _ownerEmail.trim().toLowerCase();

  void _setAccount(GoogleSignInAccount? account) {
    _googleAccount = account;
    final email = account?.email;
    _account = email == null
        ? null
        : DriveAccount(
            email: email,
            displayName: account?.displayName,
            isOwner: _matchesOwner(email),
          );
    if (_account?.isOwner == true) {
      _startUploadTimer();
    } else {
      _uploadTimer?.cancel();
      _uploadTimer = null;
    }
    if (!_accountController.isClosed) _accountController.add(_account);
  }

  void _startUploadTimer() {
    if (_uploadTimer != null || _account?.isOwner != true) return;
    _uploadTimer = Timer.periodic(
      const Duration(minutes: 1),
      (_) => unawaited(uploadPending()),
    );
    unawaited(uploadPending());
  }

  @override
  Future<void> dispose() async {
    if (_closed) return;
    _closed = true;
    _uploadTimer?.cancel();
    _dailyBackupTimer?.cancel();
    await _authSubscription?.cancel();
    await _uploading;
    _store.dispose();
    await _accountController.close();
    await _backupStatusController.close();
  }
}

class _SecureDriveTokenStore
    implements GoogleSignInDesktopStore<GoogleSignInDesktopTokenData> {
  _SecureDriveTokenStore(this.storage, String school)
    : _key = school.isEmpty ? _baseKey : '${_baseKey}_$school';

  final FlutterSecureStorage storage;
  static const String _baseKey = 'google_drive_desktop_tokens';

  /// رموز كل مدرسة بمفتاح خاص بها، فلا يستعمل جهازٌ بُدّل ربطُه رموزَ مدرسة سابقة.
  final String _key;

  @override
  Future<GoogleSignInDesktopTokenData?> get() async {
    final encoded = await storage.read(key: _key);
    if (encoded == null || encoded.isEmpty) return null;
    final decoded = jsonDecode(encoded);
    if (decoded is! Map<String, dynamic>) return null;
    return GoogleSignInDesktopTokenData.fromJson(decoded);
  }

  @override
  Future<void> set(GoogleSignInDesktopTokenData? value) async {
    if (value == null) {
      await storage.delete(key: _key);
    } else {
      await storage.write(key: _key, value: jsonEncode(value.toJson()));
    }
  }
}

class DriveScreen extends ConsumerStatefulWidget {
  const DriveScreen({super.key});

  @override
  ConsumerState<DriveScreen> createState() => _DriveScreenState();
}

class _DriveScreenState extends ConsumerState<DriveScreen> {
  DriveUploadKind _kind = DriveUploadKind.file;
  bool _busy = false;
  String? _message;
  late final DriveController _controller;
  bool? _sheetsEnabled;

  @override
  void initState() {
    super.initState();
    _controller = ref.read(driveControllerProvider);
    unawaited(_initialize());
  }

  Future<void> _initialize() async {
    try {
      final sheets = await _controller.attendanceSheetsEnabled();
      if (mounted) setState(() => _sheetsEnabled = sheets);
      await _controller.initialize();
    } on Object catch (error) {
      if (mounted) {
        setState(() => _message = tr('تعذّر تهيئة Google Drive: {0}', [error]));
      }
    }
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      await action();
    } on Object catch (error) {
      if (mounted) setState(() => _message = _userMessage(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _userMessage(Object error) => switch (error) {
    StateError() => error.message.toString(),
    FormatException() => error.message,
    _ => tr('تعذّرت العملية: {0}', [error]),
  };

  Future<void> _editOwnerEmail() async {
    final entered = await showDialog<String>(
      context: context,
      builder: (context) => _OwnerEmailDialog(initial: _controller.ownerEmail),
    );
    if (entered == null || !mounted) return;
    await _run(() => _controller.setOwnerEmail(entered));
  }

  Future<void> _pickFiles() async {
    final files = await FilePicker.pickFiles();
    if (files.isEmpty) return;
    await _run(() async {
      final added = await _controller.addFiles(files, _kind);
      if (mounted) {
        setState(() {
          _message = added == 0
              ? tr('الملفات موجودة في الطابور من قبل')
              : tr('أُضيف {0} ملف إلى طابور الرفع', [added]);
        });
      }
    });
  }

  Future<void> _setSheetsEnabled(bool enabled) async {
    await _run(() async {
      await _controller.setAttendanceSheetsEnabled(enabled);
      if (mounted) setState(() => _sheetsEnabled = enabled);
    });
  }

  Future<void> _uploadSheets() async {
    await _run(() async {
      final added = await _controller.enqueueAttendanceSheets(force: true);
      if (mounted) {
        setState(() {
          _message = added == 0
              ? tr('أوراق الحضور في الطابور من قبل كما هي')
              : tr('أُضيفت {0} من أوراق الحضور إلى طابور الرفع', [added]);
        });
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final account = ref.watch(driveAccountProvider);
    final queue = ref.watch(driveQueueProvider);
    final backupStatus = ref.watch(driveBackupStatusProvider);
    final current = account.value;
    final rows = queue.value ?? const <UploadQueueRow>[];
    final failed = rows
        .where((row) => row.status == UploadWorker.statusFailed)
        .length;
    final pending = rows
        .where((row) => row.status == UploadWorker.statusPending)
        .length;
    final sheetRows = rows.where(
      (row) => row.kind == DriveUploadKind.attendanceSheets.code,
    );
    final sheetsDone = sheetRows
        .where((row) => row.status == UploadWorker.statusDone)
        .length;
    final sheetsWaiting = sheetRows.length - sheetsDone;

    return Scaffold(
      appBar: const ClayAppBar(title: 'Google Drive', showBack: true),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      current == null
                          ? tr('لم يُسجّل الدخول')
                          : current.isOwner
                          ? tr('حساب المالك: {0}', [current.email])
                          : tr('الحساب غير مخوّل: {0}', [current.email]),
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            _controller.ownerEmail.isEmpty
                                ? tr('بريد المالك غير مضبوط')
                                : tr('بريد المالك المعتمد: {0}', [
                                    _controller.ownerEmail,
                                  ]),
                          ),
                        ),
                        TextButton.icon(
                          onPressed: _busy ? null : _editOwnerEmail,
                          icon: const ClayIcon(Icons.edit_outlined),
                          label: Text(
                            _controller.ownerEmail.isEmpty
                                ? tr('ضبط البريد')
                                : tr('تغيير البريد'),
                          ),
                        ),
                      ],
                    ),
                    if (!_controller.isConfigured) ...[
                      const SizedBox(height: 8),
                      Text(_controller.configurationMessage),
                    ],
                    if (_message != null) ...[
                      const SizedBox(height: 8),
                      Text(
                        _message!,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    ],
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        FilledButton.icon(
                          onPressed: _busy || !_controller.isConfigured
                              ? null
                              : () => _run(_controller.signIn),
                          icon: const ClayIcon(Icons.login_outlined),
                          label: Text(
                            current?.isOwner == true
                                ? tr('تحديث الاتصال')
                                : tr('تسجيل الدخول'),
                          ),
                        ),
                        if (current != null)
                          OutlinedButton.icon(
                            onPressed: _busy
                                ? null
                                : () => _run(_controller.signOut),
                            icon: const ClayIcon(Icons.logout_outlined),
                            label: Text(tr('تسجيل الخروج')),
                          ),
                        OutlinedButton.icon(
                          onPressed: _busy || current?.isOwner != true
                              ? null
                              : () => _run(() async {
                                  await _controller.uploadPending();
                                }),
                          icon: const ClayIcon(Icons.cloud_sync_outlined),
                          label: Text(tr('رفع المنتظر ({0})', [pending])),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      tr('إضافة ملفات إلى Drive'),
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 8),
                    DropdownButtonFormField<DriveUploadKind>(
                      initialValue: _kind,
                      // بعرض البطاقة كله: وهي معطّلة أثناء عملية جارية كانت تفيض.
                      isExpanded: true,
                      decoration: InputDecoration(labelText: tr('المجلد')),
                      items: [
                        for (final kind in DriveUploadKind.values)
                          DropdownMenuItem(
                            value: kind,
                            child: Text(kind.folder),
                          ),
                      ],
                      onChanged: _busy
                          ? null
                          : (value) => setState(() => _kind = value ?? _kind),
                    ),
                    const SizedBox(height: 10),
                    FilledButton.icon(
                      onPressed: _busy ? null : _pickFiles,
                      icon: const ClayIcon(Icons.attach_file_outlined),
                      label: Text(tr('اختيار ملفات')),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      tr(
                        'تُحفظ الملفات محلياً أولاً، ثم تُرفع عند اتصال حساب المالك بالإنترنت.',
                      ),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      tr('النسخ الاحتياطية'),
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 6),
                    Text(
                      tr(
                        'تلقائية بالكامل: كل يوم ملف Excel لكل بيانات المدرسة (ورقة لكل جدول) في مجلد «النسخ الاحتياطية»، مع أوراق الحضور PDF. يحتفظ Drive بآخر 30 يوماً.',
                      ),
                    ),
                    if (backupStatus.value != null) ...[
                      const SizedBox(height: 6),
                      Text(backupStatus.value!),
                    ],
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            Card(
              key: const ValueKey('drive-attendance-sheets'),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SwitchListTile(
                      key: const ValueKey('drive-sheets-enabled'),
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        tr('أوراق الحضور PDF'),
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      subtitle: Text(
                        tr(
                          'ورقة كل فوج في مجلد «أوراق الحضور»، تُحدَّث كل ساعة إن تغيّرت ويُستبدل الملف القديم بها.',
                        ),
                      ),
                      value: _sheetsEnabled ?? true,
                      onChanged: _busy || _sheetsEnabled == null
                          ? null
                          : _setSheetsEnabled,
                    ),
                    Text(
                      tr('رُفعت {0} · تنتظر {1}', [sheetsDone, sheetsWaiting]),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    const SizedBox(height: 10),
                    OutlinedButton.icon(
                      key: const ValueKey('drive-sheets-upload-now'),
                      onPressed: _busy || _sheetsEnabled != true
                          ? null
                          : _uploadSheets,
                      icon: const ClayIcon(Icons.picture_as_pdf_outlined),
                      label: Text(tr('رفع أوراق الحضور الآن')),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: Text(
                    tr('طابور الرفع ({0})', [rows.length]),
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                if (failed > 0)
                  TextButton.icon(
                    onPressed: _busy
                        ? null
                        : () => _run(() async {
                            await _controller.retryFailed();
                          }),
                    icon: const ClayIcon(Icons.refresh_outlined),
                    label: Text(tr('إعادة المحاولة ({0})', [failed])),
                  ),
              ],
            ),
            if (queue.isLoading && rows.isEmpty)
              const Center(
                child: Padding(
                  padding: EdgeInsets.all(24),
                  child: CircularProgressIndicator(),
                ),
              ),
            if (rows.isEmpty && !queue.isLoading)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(18),
                  child: Text(tr('لا توجد ملفات في طابور Google Drive.')),
                ),
              ),
            for (final row in rows)
              Card(
                child: ListTile(
                  leading: ClayIcon(_statusIcon(row.status)),
                  title: Text(
                    row.remotePath,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(_statusLabel(row)),
                  trailing: row.status == UploadWorker.statusPending
                      ? const ClayIcon(Icons.schedule_outlined)
                      : row.status == UploadWorker.statusDone
                      ? const ClayIcon(Icons.cloud_done_outlined)
                      : const ClayIcon(Icons.error_outline_outlined),
                ),
              ),
          ],
        ),
      ),
    );
  }

  IconData _statusIcon(String status) => switch (status) {
    UploadWorker.statusDone => Icons.cloud_done_outlined,
    UploadWorker.statusFailed => Icons.cloud_off_outlined,
    _ => Icons.cloud_upload_outlined,
  };

  String _statusLabel(UploadQueueRow row) => switch (row.status) {
    UploadWorker.statusDone => tr('رُفع بنجاح'),
    UploadWorker.statusFailed => row.lastError ?? tr('فشل الرفع'),
    _ =>
      row.attempts == 0
          ? tr('بانتظار الاتصال')
          : tr('إعادة المحاولة {0} — {1}', [row.attempts, row.lastError ?? '']),
  };
}

/// نافذة ضبط بريد حساب Google المالك (يُتحقق منه هنا قبل الحفظ).
class _OwnerEmailDialog extends StatefulWidget {
  const _OwnerEmailDialog({required this.initial});

  final String initial;

  @override
  State<_OwnerEmailDialog> createState() => _OwnerEmailDialogState();
}

class _OwnerEmailDialogState extends State<_OwnerEmailDialog> {
  late final TextEditingController _text = TextEditingController(
    text: widget.initial,
  );
  String? _error;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _save() {
    try {
      Navigator.pop(context, GoogleAccountEmail.normalize(_text.text) ?? '');
    } on FormatException catch (error) {
      setState(() => _error = error.message);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(tr('بريد حساب Google المالك')),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          tr(
            'الحساب الذي تُحفظ فيه نسخ المدرسة الاحتياطية. يبقى على هذا الجهاز ولا يراه المعلمون ولا الأولياء.',
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _text,
          autofocus: true,
          keyboardType: TextInputType.emailAddress,
          textDirection: TextDirection.ltr,
          decoration: InputDecoration(
            labelText: tr('البريد الإلكتروني'),
            errorText: _error,
          ),
          onSubmitted: (_) => _save(),
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(tr('إلغاء')),
      ),
      FilledButton(onPressed: _save, child: Text(tr('حفظ'))),
    ],
  );
}

/// المنصة دون `Platform` في المتصفح (نسخة الويب: لا Drive فيها).
bool get _isAndroid => !kIsWeb && Platform.isAndroid;
bool get _isIOS => !kIsWeb && Platform.isIOS;
bool get _isWindows => !kIsWeb && Platform.isWindows;
