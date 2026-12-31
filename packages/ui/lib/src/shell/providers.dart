import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:school_assistant/school_assistant.dart';
import 'package:school_chat/school_chat.dart';
import 'package:school_core/school_core.dart';

import 'assistant_voice.dart';
import 'push_notifications.dart';
import 'session_closer.dart';

/// وقت التشغيل (قاعدة، مصادقة، مزامنة). يُمرَّر في `main` عبر
/// `ProviderScope(overrides: [runtimeProvider.overrideWithValue(runtime)])`.
final Provider<AppRuntime> runtimeProvider = Provider<AppRuntime>(
  (ref) => throw StateError(tr('runtimeProvider لم يُمرَّر في ProviderScope')),
);

/// سبب فشل الدخول التلقائي بعد أن عرف دليل المدارس مدرسة المستخدم (تطبيق
/// الإدارة)؛ تعرضه شاشة الدخول ليصحّح ما كتبه. `null` في الحالة العادية.
final Provider<String?> initialLoginErrorProvider = Provider<String?>(
  (ref) => null,
);

/// الجلسة الحالية؛ `null` دون تسجيل دخول.
final StreamProvider<AuthSession?> sessionProvider =
    StreamProvider<AuthSession?>((ref) async* {
      final auth = ref.watch(runtimeProvider).auth;
      yield auth.current;
      yield* auth.changes;
    });

/// المساعد متاح عند وجود جلسة وخادم Supabase مهيّأ؛ ويستعمل بيانات الجهاز
/// المحلي مع نطاق الأدوات الموافق للدور الحالي.
final Provider<AssistantService?> assistantServiceProvider =
    Provider.autoDispose<AssistantService?>((ref) {
      final session = ref.watch(sessionProvider).value;
      if (session == null) return null;
      final runtime = ref.watch(runtimeProvider);
      if (runtime.fileStore == null) return null;
      return AssistantService(
        session: session,
        db: runtime.db,
        databaseFile: runtime.databaseFile,
        writer: runtime.writer,
        model: SupabaseAssistantModelClient.fromInitializedInstance(),
        tools: createLocalAssistantTools(),
        quickAnswers: const QuickAnswers(),
      );
    });

/// محرك صوت واحد يعاد استخدامه داخل التطبيق؛ منصة الصوت تخص Android فقط.
final Provider<AssistantVoiceEngine> assistantVoiceProvider = Provider((ref) {
  final voice = PluginAssistantVoiceEngine();
  ref.onDispose(voice.dispose);
  return voice;
});

/// واجهة تمرير مسارات إشعارات FCM إلى الموجّه بعد إنشائه.
final Provider<ValueNotifier<void Function(String)?>>
pushNavigationHandlerProvider = Provider((ref) {
  final handler = ValueNotifier<void Function(String)?>(null);
  ref.onDispose(handler.dispose);
  return handler;
});

/// يربط رمز FCM بالحساب الحالي ويتعامل مع فتح الإشعار.
final Provider<PushNotificationCoordinator> pushNotificationsProvider =
    Provider((ref) {
      final runtime = ref.watch(runtimeProvider);
      final navigator = ref.watch(pushNavigationHandlerProvider);
      // خبر دخول التلميذ: علامة وصوله من هاتف وليّ تصله الإشعارات تُغني مدرسته عن رسالة SMS.
      StreamSubscription<List<NotificationRow>>? arrivals;
      final notices = EntryNotices(runtime.db, runtime.writer);
      final coordinator = PushNotificationCoordinator(
        installationStore: runtime.pushInstallationStore,
        isLocalMode: runtime.isLocalMode,
        signOutAction: runtime.auth.signOut,
        navigate: (path) {
          navigator.value?.call(path);
        },
        onReachable: (accountId) {
          unawaited(arrivals?.cancel());
          arrivals = accountId == null
              ? null
              : runtime.db
                    .watchNotifications(accountId)
                    .listen((rows) => unawaited(notices.acknowledge(rows)));
        },
      );
      ref.listen(sessionProvider, (_, next) {
        unawaited(coordinator.updateSession(next.value));
      });
      unawaited(coordinator.updateSession(runtime.auth.current));
      ref.onDispose(() {
        unawaited(arrivals?.cancel());
        unawaited(coordinator.dispose());
      });
      return coordinator;
    });

/// خدمة المحادثات المقيّدة بالجلسة الحالية.
final Provider<ChatService> chatServiceProvider = Provider.autoDispose((ref) {
  final session = ref.watch(sessionProvider).value;
  if (session == null) {
    throw StateError(tr('خدمة المحادثات تتطلب جلسة مسجّلة'));
  }
  final runtime = ref.watch(runtimeProvider);
  return ChatService(
    runtime.db,
    runtime.writer,
    ChatPrincipal.fromSession(session),
  );
});

/// الغرف الظاهرة للمستخدم الحالي.
final chatRoomsProvider = StreamProvider.autoDispose
    .family<List<ChatRoomListItem>, int>(
      (ref, limit) => ref.watch(chatServiceProvider).watchRooms(limit: limit),
    );

/// غرفة واحدة مع إعادة تحقق العضوية خلال البث.
final chatRoomProvider = StreamProvider.autoDispose
    .family<ChatRoomRow?, String>(
      (ref, roomId) => ref.watch(chatServiceProvider).watchRoom(roomId),
    );

/// عضوية الحساب الحالي وحالة كتمه للغرفة.
final chatMembershipProvider = StreamProvider.autoDispose
    .family<ChatMemberRow?, String>(
      (ref, roomId) => ref.watch(chatServiceProvider).watchMyMembership(roomId),
    );

/// أسماء أعضاء غرفة ظاهرة للمشرفين لإدارة العضويات ونسبة الرسائل لأصحابها.
final chatRoomMembersProvider = FutureProvider.autoDispose
    .family<List<ChatRoomMemberItem>, String>(
      (ref, roomId) => ref.watch(chatServiceProvider).roomMembers(roomId),
    );

typedef ChatMessagesKey = ({String roomId, int limit});

/// أحدث الرسائل، بحد أقصى 50 رسالة.
final chatMessagesProvider = StreamProvider.autoDispose
    .family<List<ChatMessageRow>, ChatMessagesKey>(
      (ref, key) => ref
          .watch(chatServiceProvider)
          .watchLatestMessages(key.roomId, limit: key.limit),
    );

typedef ChatContactSearchKey = ({String query, int limit});

/// جهات الاتصال التي يسمح السياق الحالي بمراسلتها.
final chatContactsProvider = FutureProvider.autoDispose
    .family<List<ChatContact>, ChatContactSearchKey>(
      (ref, key) => ref
          .watch(chatServiceProvider)
          .privateContacts(query: key.query, limit: key.limit),
    );

/// اسم المدرسة من الإعدادات؛ فارغ إن لم يُحدَّد بعد.
final StreamProvider<String> schoolNameProvider = StreamProvider<String>(
  (ref) => ref.watch(runtimeProvider).db.watchSetting(SettingKeys.schoolName),
);

/// عدد الإشعارات غير المقروءة للمستخدم الحالي.
final StreamProvider<int> unreadCountProvider = StreamProvider.autoDispose<int>(
  (ref) {
    final accountId = ref.watch(
      sessionProvider.select((s) => s.value?.accountId),
    );
    if (accountId == null) return Stream.value(0);
    return ref
        .watch(runtimeProvider)
        .db
        .watchUnreadNotificationCount(accountId);
  },
);

/// إجمالي المحادثات غير المقروءة في تطبيقي الأستاذ والوليّ.
final StreamProvider<int> chatUnreadCountProvider =
    StreamProvider.autoDispose<int>((ref) {
      return ref
          .watch(chatServiceProvider)
          .watchRooms()
          .map(
            (rooms) => rooms.fold(0, (total, room) => total + room.unreadCount),
          );
    });

/// إشعارات المستخدم الحالي، الأحدث أولاً (آخر 200).
final StreamProvider<List<NotificationRow>> notificationsProvider =
    StreamProvider.autoDispose<List<NotificationRow>>((ref) {
      final accountId = ref.watch(
        sessionProvider.select((s) => s.value?.accountId),
      );
      if (accountId == null) return Stream.value(const []);
      return ref.watch(runtimeProvider).db.watchNotifications(accountId);
    });

/// هل يحتاج الجهاز إلى إنشاء حساب صاحب المدرسة؟ (الوضع المحلي دون حسابات)
final FutureProvider<bool> needsOwnerSetupProvider =
    FutureProvider.autoDispose<bool>((ref) async {
      final local = ref.watch(runtimeProvider).localGateway;
      if (local == null) return false;
      return local.hasNoAccounts();
    });

/// خدمة إعدادات المدرسة.
final Provider<SettingsService> settingsServiceProvider =
    Provider<SettingsService>((ref) {
      final runtime = ref.watch(runtimeProvider);
      return SettingsService(runtime.db, runtime.writer);
    });

/// خدمة المستويات الدراسية.
final Provider<LevelService> levelServiceProvider = Provider<LevelService>((
  ref,
) {
  final runtime = ref.watch(runtimeProvider);
  return LevelService(runtime.db, runtime.writer);
});

/// إعدادات المدرسة، وتتحدث مع كل تغيير (حتى القادم من جهاز آخر).
final StreamProvider<SchoolSettings> schoolSettingsProvider =
    StreamProvider<SchoolSettings>(
      (ref) => ref.watch(settingsServiceProvider).watch(),
    );

/// مفاتيح الميزات التي ضبطها المطوّر لهذه المدرسة من الدليل. دون ترخيص مقروء: كل ميزة على قيمتها الافتراضية.
/// يستبدلها الإقلاع بما يقرؤه متابع الترخيص ويتابع تغيّرها.
final Provider<SchoolFeatureSwitches> schoolFeatureSwitchesProvider =
    Provider<SchoolFeatureSwitches>((ref) => SchoolFeatureSwitches.none);

/// أنواع الدراسة المفعّلة (أفواج الدعم وأقسام المدرسة الخاصة). أثناء التحميل كل شيء ظاهر كي لا تومض
/// التبويبات.
final Provider<FeatureFlags> featureFlagsProvider = Provider<FeatureFlags>((
  ref,
) {
  // قبل الدخول لا تبويبات: لا حاجة لمراقبة الإعدادات (ولا لاستعلام حيّ على قاعدة شاشة الإعداد الأول).
  final signedIn = ref.watch(sessionProvider.select((s) => s.value != null));
  if (!signedIn) return FeatureFlags.all;
  final settings = ref.watch(schoolSettingsProvider);
  return settings.hasValue ? settings.requireValue.features : FeatureFlags.all;
});

/// المستويات الدراسية الحية مرتبة.
final StreamProvider<List<LevelRow>> levelsProvider =
    StreamProvider<List<LevelRow>>(
      (ref) => ref.watch(levelServiceProvider).watchAll(),
    );

/// خدمة المواد، وقائمتها الحية مع أسماء المستويات.
final Provider<SubjectService> subjectServiceProvider =
    Provider<SubjectService>((ref) {
      final runtime = ref.watch(runtimeProvider);
      return SubjectService(runtime.db, runtime.writer);
    });

final StreamProvider<List<SubjectItem>> subjectsProvider =
    StreamProvider<List<SubjectItem>>(
      (ref) => ref.watch(subjectServiceProvider).watchAll(),
    );

/// خدمة القاعات، وقائمتها الحية.
final Provider<RoomService> roomServiceProvider = Provider<RoomService>((ref) {
  final runtime = ref.watch(runtimeProvider);
  return RoomService(runtime.db, runtime.writer);
});

final StreamProvider<List<RoomRow>> roomsProvider =
    StreamProvider<List<RoomRow>>(
      (ref) => ref.watch(roomServiceProvider).watchAll(),
    );

/// هل يملك المستخدم الحالي [action] على [module]؟ يعيد بناء الودجت عند تغيّر
/// الصلاحية فقط (`select`)، لا مع كل تغيّر في الجلسة.
extension AccessRef on WidgetRef {
  bool can(PermissionModule module, PermissionAction action) => watch(
    sessionProvider.select((s) => s.value?.can(module, action) ?? false),
  );
}

/// منشئ حسابات الدخول (تطبيق الإدارة فقط). يرمي إن لم يكن متاحاً في هذا
/// التطبيق أو دون خادم مهيّأ.
final Provider<AccountService> accountServiceProvider =
    Provider<AccountService>((ref) {
      final runtime = ref.watch(runtimeProvider);
      final provisioner = runtime.provisioner;
      if (provisioner == null) {
        throw StateError(tr('إنشاء الحسابات غير متاح في هذا التطبيق'));
      }
      return AccountService(runtime.db, runtime.writer, provisioner);
    });

/// خدمة الأساتذة وقائمتهم الحية.
final Provider<TeacherService> teacherServiceProvider =
    Provider<TeacherService>((ref) {
      final runtime = ref.watch(runtimeProvider);
      return TeacherService(
        runtime.db,
        runtime.writer,
        ref.watch(accountServiceProvider),
      );
    });

final StreamProvider<List<TeacherItem>> teachersProvider =
    StreamProvider<List<TeacherItem>>(
      (ref) => ref.watch(teacherServiceProvider).watchAll(),
    );

/// استعلامات قائمة التلاميذ.
final Provider<StudentQueries> studentQueriesProvider =
    Provider<StudentQueries>(
      (ref) => StudentQueries(ref.watch(runtimeProvider).db),
    );

/// مفتاح صفحة التلاميذ: نص البحث وعدد ما يُحمَّل.
typedef StudentPageKey = ({String query, int limit});

/// صفحة من التلاميذ مطابقة للبحث، وتتحدث مع كل تغيير.
final studentPageProvider = StreamProvider.family<StudentPage, StudentPageKey>(
  (ref, key) => ref
      .watch(studentQueriesProvider)
      .watchPage(query: key.query, limit: key.limit),
);

/// حفظ صور التلاميذ والأساتذة (ضغط، تخزين محلي، رفع لاحق).
final Provider<PhotoService> photoServiceProvider = Provider<PhotoService>((
  ref,
) {
  final runtime = ref.watch(runtimeProvider);
  return PhotoService(
    runtime.db,
    runtime.writer,
    directory: runtime.photosDirectory,
    files: runtime.fileStore,
  );
});

/// المصاريف وأنواعها ومجاميعها.
final Provider<ExpenseService> expenseServiceProvider =
    Provider<ExpenseService>((ref) {
      final runtime = ref.watch(runtimeProvider);
      return ExpenseService(runtime.db, runtime.writer);
    });

/// استعلامات التقرير المالي الشهري.
final Provider<MonthlyFinanceReports> monthlyFinanceReportsProvider =
    Provider<MonthlyFinanceReports>((ref) {
      final runtime = ref.watch(runtimeProvider);
      return MonthlyFinanceReports(runtime.db);
    });

final monthlyFinanceReportProvider = StreamProvider.autoDispose
    .family<MonthlyFinanceReport, String>(
      (ref, month) => ref.watch(monthlyFinanceReportsProvider).watch(month),
    );

final StreamProvider<List<ExpenseCategory>> expenseCategoriesProvider =
    StreamProvider<List<ExpenseCategory>>(
      (ref) => ref.watch(expenseServiceProvider).watchCategories(),
    );

typedef ExpenseMonthKey = ({int year, int month});

final expenseMonthProvider = StreamProvider.autoDispose
    .family<List<ExpenseItem>, ExpenseMonthKey>(
      (ref, key) => ref
          .watch(expenseServiceProvider)
          .watchMonth(year: key.year, month: key.month),
    );

final expenseTotalsProvider = StreamProvider.autoDispose
    .family<ExpenseTotals, ExpenseMonthKey>(
      (ref, key) => ref
          .watch(expenseServiceProvider)
          .watchTotals(year: key.year, month: key.month),
    );

/// ملفات المجموعات (نسخة محلية، سجل مزامَن، رفع لاحق). تُحفظ في مجلد
/// فرعي من مجلد صور التطبيق.
final Provider<GroupFileService> groupFileServiceProvider =
    Provider<GroupFileService>((ref) {
      final runtime = ref.watch(runtimeProvider);
      return GroupFileService(
        runtime.db,
        runtime.writer,
        directory: Directory(
          '${runtime.photosDirectory.path}$platformPathSeparator'
          'group_files',
        ),
      );
    });

/// ملفات مجموعة، الأحدث أولاً، ولحظياً.
final groupFilesProvider = StreamProvider.autoDispose
    .family<List<GroupFileItem>, String>(
      (ref, groupId) => ref.watch(groupFileServiceProvider).watchFiles(groupId),
    );

/// خدمات المستحقات والانتساب والتسجيل (تطبيق الإدارة).
final Provider<DuesService> duesServiceProvider = Provider<DuesService>((ref) {
  final runtime = ref.watch(runtimeProvider);
  return DuesService(runtime.db, runtime.writer);
});

final Provider<EnrolmentService> enrolmentServiceProvider =
    Provider<EnrolmentService>((ref) {
      final runtime = ref.watch(runtimeProvider);
      return EnrolmentService(
        runtime.db,
        runtime.writer,
        ref.watch(duesServiceProvider),
        CycleService(runtime.db, runtime.writer),
      );
    });

final Provider<RegistrationService> registrationServiceProvider =
    Provider<RegistrationService>((ref) {
      final runtime = ref.watch(runtimeProvider);
      return RegistrationService(
        runtime.db,
        runtime.writer,
        accounts: ref.watch(accountServiceProvider),
        enrolments: ref.watch(enrolmentServiceProvider),
        dues: ref.watch(duesServiceProvider),
      );
    });

/// المجموعات النشطة لمادة (لاختيار المجموعة عند التسجيل).
final groupOptionsProvider = FutureProvider.autoDispose
    .family<List<GroupOption>, String>(
      (ref, subjectId) =>
          ref.watch(enrolmentServiceProvider).groupsForSubject(subjectId),
    );

/// أساتذة مادة (للأستاذ المفضّل في قائمة الانتظار).
final subjectTeachersProvider = FutureProvider.autoDispose
    .family<List<TeacherRow>, String>(
      (ref, subjectId) =>
          ref.watch(enrolmentServiceProvider).teachersOfSubject(subjectId),
    );

/// خطوط النقل الحية مرتبة بالاسم.
final StreamProvider<List<TransportLineRow>> transportLinesProvider =
    StreamProvider<List<TransportLineRow>>(
      (ref) => ref.watch(runtimeProvider).db.watchTransportLines(),
    );

/// إدارة خطوط النقل وربط التلاميذ.
final Provider<TransportService> transportServiceProvider =
    Provider<TransportService>((ref) {
      final runtime = ref.watch(runtimeProvider);
      return TransportService(runtime.db, runtime.writer);
    });

final transportLineSummariesProvider =
    StreamProvider.autoDispose<List<TransportLineItem>>(
      (ref) => ref.watch(transportServiceProvider).watchLines(),
    );

final transportLineProvider = StreamProvider.autoDispose
    .family<TransportLineItem?, String>(
      (ref, id) => ref.watch(transportServiceProvider).watchLine(id),
    );

final transportStudentsProvider = StreamProvider.autoDispose
    .family<List<TransportStudentItem>, String>(
      (ref, id) => ref.watch(transportServiceProvider).watchStudents(id),
    );

typedef TransportStudentSearchKey = ({String lineId, String query});

final transportOtherStudentsProvider = StreamProvider.autoDispose
    .family<List<TransportStudentItem>, TransportStudentSearchKey>(
      (ref, key) => ref
          .watch(transportServiceProvider)
          .watchOtherStudents(key.lineId, query: key.query),
    );

/// إحصائيات سنة واحدة، والاستعلامات محصورة بالوحدات التي يراها المستخدم.
typedef StatisticsKey = ({
  int year,
  bool payments,
  bool expenses,
  bool payouts,
  bool attendance,
  bool students,
  bool groups,
});

final Provider<StatisticsService> statisticsServiceProvider =
    Provider<StatisticsService>(
      (ref) => StatisticsService(ref.watch(runtimeProvider).db),
    );

final statisticsProvider = StreamProvider.autoDispose
    .family<StatisticsSnapshot, StatisticsKey>((ref, key) {
      final scope = StatisticsScope(
        payments: key.payments,
        expenses: key.expenses,
        payouts: key.payouts,
        attendance: key.attendance,
        students: key.students,
        groups: key.groups,
      );
      return ref.watch(statisticsServiceProvider).watch(key.year, scope);
    });

/// صفحة سجل العمليات المسموح بعرضها للمستخدم الحالي.
typedef AuditLogQueryKey = ({String action, String query, int page});

final Provider<AuditLogService> auditLogServiceProvider =
    Provider<AuditLogService>(
      (ref) => AuditLogService(ref.watch(runtimeProvider).db),
    );

final Provider<UndoService> undoServiceProvider = Provider<UndoService>((ref) {
  final runtime = ref.watch(runtimeProvider);
  return UndoService(runtime.db, runtime.writer);
});

final StreamProvider<UndoOperation?> latestUndoOperationProvider =
    StreamProvider.autoDispose<UndoOperation?>((ref) {
      ref.watch(sessionProvider);
      return ref.watch(undoServiceProvider).watchLatest();
    });

class UndoInProgress extends Notifier<bool> {
  @override
  bool build() => false;

  void setBusy(bool busy) => state = busy;
}

final NotifierProvider<UndoInProgress, bool> undoInProgressProvider =
    NotifierProvider<UndoInProgress, bool>(UndoInProgress.new);

final auditLogProvider = StreamProvider.autoDispose
    .family<AuditLogPage, AuditLogQueryKey>((ref, key) {
      final action = key.action.isEmpty ? null : key.action;
      return ref
          .watch(auditLogServiceProvider)
          .watch(
            filters: AuditLogFilters(action: action, query: key.query),
            page: key.page,
          );
    });

/// خدمة ملف التلميذ.
final Provider<StudentService> studentServiceProvider =
    Provider<StudentService>((ref) {
      final runtime = ref.watch(runtimeProvider);
      return StudentService(
        runtime.db,
        runtime.writer,
        ref.watch(duesServiceProvider),
      );
    });

/// ملف تلميذ، ويتحدث مع كل تغيير؛ `null` إن حُذف أو لم يوجد.
final studentProfileProvider = StreamProvider.autoDispose
    .family<StudentProfile?, String>((ref, studentId) {
      final now = DateTime.now();
      final month =
          '${now.year.toString().padLeft(4, '0')}-'
          '${now.month.toString().padLeft(2, '0')}';
      return ref.watch(studentServiceProvider).watch(studentId, month: month);
    });

/// شعار المدرسة (ضغط وحفظ ورفع وجلب).
final Provider<LogoService> logoServiceProvider = Provider<LogoService>((ref) {
  final runtime = ref.watch(runtimeProvider);
  return LogoService(
    runtime.db,
    runtime.writer,
    directory: runtime.photosDirectory,
    files: runtime.fileStore,
  );
});

/// كشف تعارض الجدول وخدمة المجموعات وقائمتها الحية.
final Provider<ScheduleService> scheduleServiceProvider =
    Provider<ScheduleService>(
      (ref) => ScheduleService(ref.watch(runtimeProvider).db),
    );

final Provider<GroupService> groupServiceProvider = Provider<GroupService>((
  ref,
) {
  final runtime = ref.watch(runtimeProvider);
  return GroupService(
    runtime.db,
    runtime.writer,
    ref.watch(scheduleServiceProvider),
    CycleService(runtime.db, runtime.writer),
  );
});

/// المجموعات النشطة مع أساتذتها وموادها وجداولها.
final StreamProvider<List<GroupItem>> groupsProvider =
    StreamProvider<List<GroupItem>>(
      (ref) => ref.watch(groupServiceProvider).watchAll(),
    );

/// الأفواج المؤرشفة، ومنها دورات انتهت.
final StreamProvider<List<GroupItem>> archivedGroupsProvider =
    StreamProvider.autoDispose<List<GroupItem>>(
      (ref) => ref.watch(groupServiceProvider).watchAll(archived: true),
    );

/// دورات انتهت: أفواج الدورة المؤرشفة وحدها، الأحدث أولاً.
final Provider<List<GroupItem>> endedCoursesProvider =
    Provider.autoDispose<List<GroupItem>>((ref) {
      final archived = ref.watch(archivedGroupsProvider).value;
      return [
        for (final item in archived ?? const <GroupItem>[])
          if (item.group.isCourse) item,
      ]..sort(
        (a, b) => (b.group.archivedAt ?? 0).compareTo(a.group.archivedAt ?? 0),
      );
    });

/// أقسام المدرسة الخاصة: الأقسام وبرامجها وتلاميذها.
final Provider<ClassService> classServiceProvider = Provider<ClassService>((
  ref,
) {
  final runtime = ref.watch(runtimeProvider);
  return ClassService(
    runtime.db,
    runtime.writer,
    ref.watch(scheduleServiceProvider),
  );
});

/// حضور حصص الأقسام.
final Provider<ClassAttendanceService> classAttendanceServiceProvider =
    Provider<ClassAttendanceService>((ref) {
      final runtime = ref.watch(runtimeProvider);
      return ClassAttendanceService(runtime.db, runtime.writer);
    });

/// قواعد أجر أساتذة الأقسام وحساباتهم ودفعاتهم.
final Provider<ClassPayoutService> classPayoutServiceProvider =
    Provider<ClassPayoutService>((ref) {
      final runtime = ref.watch(runtimeProvider);
      return ClassPayoutService(runtime.db, runtime.writer);
    });

/// ملاحظات الأساتذة لأولياء الأمور.
final Provider<StudentNoteService> studentNoteServiceProvider =
    Provider<StudentNoteService>((ref) {
      final runtime = ref.watch(runtimeProvider);
      return StudentNoteService(runtime.db, runtime.writer);
    });

/// رسوم الأقسام ووصولاتها.
final Provider<ClassFeeService> classFeeServiceProvider =
    Provider<ClassFeeService>((ref) {
      final runtime = ref.watch(runtimeProvider);
      return ClassFeeService(
        runtime.db,
        runtime.writer,
        device: DeviceInfoStore(runtime.db),
      );
    });

/// الأقسام النشطة كلها.
final StreamProvider<List<ClassItem>> classesProvider =
    StreamProvider<List<ClassItem>>(
      (ref) => ref.watch(classServiceProvider).watchAll(),
    );

/// قراءات تطبيقي الأستاذ والوليّ للأقسام.
final Provider<ClassViewQueries> classViewQueriesProvider =
    Provider<ClassViewQueries>(
      (ref) => ClassViewQueries(ref.watch(runtimeProvider).db),
    );

/// أقسام الأستاذ صاحب الجلسة (تطبيق الأستاذ).
final StreamProvider<List<ClassItem>> myClassesProvider =
    StreamProvider.autoDispose<List<ClassItem>>((ref) {
      final me = ref.watch(myTeacherIdProvider);
      if (me == null) return Stream.value(const <ClassItem>[]);
      return ref.watch(classServiceProvider).watchAll(teacherId: me);
    });

/// حصص أقسام الأستاذ في يوم (`YYYY-MM-DD`).
final myClassDayProvider = StreamProvider.autoDispose
    .family<List<ClassDayItem>, String>((ref, date) {
      final me = ref.watch(myTeacherIdProvider);
      if (me == null) return Stream.value(const <ClassDayItem>[]);
      return ref.watch(classViewQueriesProvider).watchTeacherDay(me, date);
    });

/// برنامج قسم أسبوعي بأساتذته ومواده.
final classPeriodsProvider = StreamProvider.autoDispose
    .family<List<ClassPeriodItem>, String>(
      (ref, classId) => ref.watch(classServiceProvider).watchPeriods(classId),
    );

/// تلاميذ قسم الحاليون.
final classStudentsProvider = StreamProvider.autoDispose
    .family<List<ClassStudentItem>, String>(
      (ref, classId) => ref.watch(classServiceProvider).watchStudents(classId),
    );

/// ما يحدّد حصص تلميذ في يوم.
typedef ChildDayKey = ({String studentId, String date});

/// حصص قسم التلميذ في يوم بحاله فيها (تطبيق الوليّ).
final childClassDayProvider = StreamProvider.autoDispose
    .family<List<ClassDayItem>, ChildDayKey>(
      (ref, key) => ref
          .watch(classViewQueriesProvider)
          .watchStudentDay(key.studentId, key.date),
    );

/// برنامج قسم التلميذ الأسبوعي (تطبيق الوليّ).
final childClassWeekProvider = StreamProvider.autoDispose
    .family<List<StudentClassPeriod>, String>(
      (ref, studentId) =>
          ref.watch(classViewQueriesProvider).watchStudentWeek(studentId),
    );

/// سجل حضور التلميذ في قسمه (تطبيق الوليّ).
final childClassAttendanceProvider = StreamProvider.autoDispose
    .family<List<ClassAttendanceRecord>, String>(
      (ref, studentId) =>
          ref.watch(classViewQueriesProvider).watchStudentAttendance(studentId),
    );

/// فترات رسوم أقسام التلميذ بما دُفع منها (تطبيق الوليّ).
final childClassFeesProvider = StreamProvider.autoDispose
    .family<List<ClassFeeItem>, String>(
      (ref, studentId) =>
          ref.watch(classFeeServiceProvider).watchForStudent(studentId),
    );

/// ملاحظات الأساتذة عن التلميذ (غير المخفية)، الأحدث أولاً.
final childNotesProvider = StreamProvider.autoDispose
    .family<List<StudentNoteItem>, String>(
      (ref, studentId) =>
          ref.watch(studentNoteServiceProvider).watchForStudent(studentId),
    );

/// عدد ملاحظات الأساتذة غير المقروءة عن التلميذ.
final childUnreadNotesProvider = StreamProvider.autoDispose.family<int, String>(
  (ref, studentId) =>
      ref.watch(studentNoteServiceProvider).watchUnread(studentId),
);

/// ملاحظات الأستاذ صاحب الجلسة عن تلميذ.
final myNotesForStudentProvider = StreamProvider.autoDispose
    .family<List<StudentNoteItem>, String>((ref, studentId) {
      final me = ref.watch(myTeacherIdProvider);
      if (me == null) return Stream.value(const <StudentNoteItem>[]);
      return ref
          .watch(studentNoteServiceProvider)
          .watchByTeacher(me, studentId: studentId);
    });

/// مهلة دفع رسوم الأقسام بالأيام (من الإعدادات).
final Provider<int> classFeeGraceDaysProvider = Provider<int>(
  (ref) =>
      ref.watch(schoolSettingsProvider).value?.classFeeGraceDays ??
      SchoolSettings.defaultClassFeeGraceDays,
);

/// المتأخرون في رسوم الأقسام.
final StreamProvider<List<LateClassFee>> lateClassFeesProvider =
    StreamProvider<List<LateClassFee>>(
      (ref) => ref
          .watch(classFeeServiceProvider)
          .watchLate(graceDays: ref.watch(classFeeGraceDaysProvider)),
    );

/// دورات الأفواج وحصصها.
final Provider<CycleService> cycleServiceProvider = Provider<CycleService>((
  ref,
) {
  final runtime = ref.watch(runtimeProvider);
  return CycleService(runtime.db, runtime.writer);
});

/// شبكة حضور دورة من دورات مجموعة (الدورة الحالية إن لم تُحدَّد).
typedef GroupGridKey = ({String groupId, int? cycle});

final groupGridProvider = StreamProvider.autoDispose
    .family<GroupGrid?, GroupGridKey>(
      (ref, key) => GroupGridQueries(
        ref.watch(runtimeProvider).db,
        cycles: CycleService(
          ref.watch(runtimeProvider).db,
          ref.watch(runtimeProvider).writer,
        ),
        // المدفوعات لا تصل الأستاذ: لونا «مدفوعة» و«حضر ولم يدفع» للإدارة وحدها.
        dues: ref.watch(runtimeProvider).app == AppIdentity.admin
            ? DuesService(
                ref.watch(runtimeProvider).db,
                ref.watch(runtimeProvider).writer,
              )
            : null,
      ).watch(key.groupId, cycleNumber: key.cycle),
    );

/// أشهر الفوج كرزنامة (R5): ما مضى والحالي وشهران قادمان بتواريخها.
final groupCycleSpansProvider = StreamProvider.autoDispose
    .family<List<CycleSpan>, String>((ref, groupId) {
      final runtime = ref.watch(runtimeProvider);
      final queries = GroupGridQueries(
        runtime.db,
        cycles: CycleService(runtime.db, runtime.writer),
      );
      return runtime.db
          .customSelect(
            'SELECT 1',
            readsFrom: {runtime.db.sessions, runtime.db.groups},
          )
          .watch()
          .asyncMap((_) => queries.spans(groupId));
    });

/// تغيير تاريخ حصة وتحريك ما بعدها (R2–R4).
final Provider<SessionRescheduleService> sessionRescheduleServiceProvider =
    Provider<SessionRescheduleService>((ref) {
      final runtime = ref.watch(runtimeProvider);
      return SessionRescheduleService(
        runtime.db,
        runtime.writer,
        CycleService(runtime.db, runtime.writer),
        payouts: ref.watch(payoutServiceProvider),
      );
    });

/// معلومات مجموعة واحدة (للعنوان وأزرار الشاشة)، ولو كانت مؤرشفة: دورة انتهت تبقى صفحتها باسمها ورقمها.
final groupItemProvider = Provider.autoDispose.family<GroupItem?, String>((
  ref,
  groupId,
) {
  final groups = ref.watch(groupsProvider).value;
  if (groups == null) return null;
  final active = groups.where((g) => g.id == groupId).firstOrNull;
  if (active != null) return active;
  final archived = ref.watch(archivedGroupsProvider).value;
  return archived?.where((g) => g.id == groupId).firstOrNull;
});

/// الحضور اليدوي والتغييب التلقائي (تطبيق الإدارة).
final Provider<AttendanceService> attendanceServiceProvider =
    Provider<AttendanceService>((ref) {
      final runtime = ref.watch(runtimeProvider);
      return AttendanceService(
        runtime.db,
        runtime.writer,
        CycleService(runtime.db, runtime.writer),
        ref.watch(duesServiceProvider),
      );
    });

/// تسجيل حصص الدورة الحالية التي انعقدت قبل استعمال النظام (تطبيق الإدارة).
final Provider<PastSessionsService> pastSessionsServiceProvider =
    Provider<PastSessionsService>((ref) {
      final runtime = ref.watch(runtimeProvider);
      return PastSessionsService(
        runtime.db,
        runtime.writer,
        CycleService(runtime.db, runtime.writer),
        ref.watch(attendanceServiceProvider),
      );
    });

/// حصص يوم (مفتاحه `YYYY-MM-DD`) بعدّادات حضورها.
final daySessionsProvider = StreamProvider.autoDispose
    .family<List<DaySession>, String>(
      (ref, date) => ref.watch(attendanceServiceProvider).watchDay(date),
    );

/// ورقة حضور حصة.
final sessionRosterProvider = StreamProvider.autoDispose
    .family<SessionRoster?, String>(
      (ref, sessionId) =>
          ref.watch(attendanceServiceProvider).watchRoster(sessionId),
    );

/// هل تعمل مهمة التغييب التلقائي؟ تعطّلها الاختبارات التي لا تريد مؤقتاً
/// في الخلفية.
final Provider<bool> sessionCloserEnabledProvider = Provider<bool>(
  (ref) => true,
);

/// أرشيف سجل الحضور PDF: نسخة جديدة من سجل كل حصة تنتهي في مجلد يحدده المدير (تطبيق الإدارة).
final Provider<AttendanceArchiveService> attendanceArchiveServiceProvider =
    Provider<AttendanceArchiveService>((ref) {
      final runtime = ref.watch(runtimeProvider);
      return AttendanceArchiveService(
        db: runtime.db,
        attendance: ref.watch(attendanceServiceProvider),
        settings: SettingsService(runtime.db, runtime.writer),
        preferences: DevicePreferences(runtime.db),
        fontLoader: () async {
          final font = await rootBundle.load(
            'packages/school_ui/assets/fonts/Cairo.ttf',
          );
          return font.buffer.asUint8List(
            font.offsetInBytes,
            font.lengthInBytes,
          );
        },
      );
    });

/// مجلد أرشيف الحضور المضبوط على هذا الجهاز، أو `null`.
final StreamProvider<String?> attendanceArchiveFolderProvider =
    StreamProvider.autoDispose<String?>(
      (ref) => ref.watch(attendanceArchiveServiceProvider).watchFolder(),
    );

/// نسخة إكسل من ورقة حضور كل فوج وكل شهر، تُحدَّث فور كل تغيير (تطبيق الإدارة، في مجلد على هذا الجهاز).
final Provider<AttendanceWorkbookService> attendanceWorkbookServiceProvider =
    Provider<AttendanceWorkbookService>((ref) {
      final runtime = ref.watch(runtimeProvider);
      final service = AttendanceWorkbookService(
        db: runtime.db,
        grids: GroupGridQueries(
          runtime.db,
          cycles: CycleService(runtime.db, runtime.writer),
        ),
        preferences: DevicePreferences(runtime.db),
      );
      ref.onDispose(service.dispose);
      return service;
    });

/// مجلد نسخ الإكسل المضبوط على هذا الجهاز، أو `null`.
final StreamProvider<String?> attendanceWorkbookFolderProvider =
    StreamProvider.autoDispose<String?>(
      (ref) => ref.watch(attendanceWorkbookServiceProvider).watchFolder(),
    );

/// يتابع تغييرات الحضور ويحدّث ملفات الإكسل (تطبيق الإدارة، لمن يملك صلاحية الحضور أو الماسح).
final Provider<void> attendanceWorkbookSyncProvider = Provider<void>((ref) {
  if (!ref.watch(sessionCloserEnabledProvider)) return;
  final runtime = ref.watch(runtimeProvider);
  if (runtime.app != AppIdentity.admin) return;
  final eligible = ref.watch(
    sessionProvider.select((s) {
      final session = s.value;
      if (session == null || !session.allowsApp(AppIdentity.admin)) {
        return false;
      }
      return session.policy.canAnyOf(PermissionModule.attendance) ||
          session.policy.canAnyOf(PermissionModule.scanner);
    }),
  );
  if (!eligible) return;
  ref.watch(attendanceWorkbookServiceProvider).start();
});

/// مهمة الخلفية: تغلق الحصص المنتهية وتغيّب من لم يُسجَّل (تطبيق الإدارة،
/// لمن يملك صلاحية الحضور أو الماسح فقط).
final Provider<void> sessionCloserProvider = Provider<void>((ref) {
  if (!ref.watch(sessionCloserEnabledProvider)) return;
  final runtime = ref.watch(runtimeProvider);
  if (runtime.app != AppIdentity.admin) return;
  final eligible = ref.watch(
    sessionProvider.select((s) {
      final session = s.value;
      if (session == null || !session.allowsApp(AppIdentity.admin)) {
        return false;
      }
      return session.policy.canAnyOf(PermissionModule.attendance) ||
          session.policy.canAnyOf(PermissionModule.scanner);
    }),
  );
  if (!eligible) return;
  final sms = SmsEventService(runtime.db, runtime.writer);
  final closer = SessionCloser(
    ref.watch(attendanceServiceProvider),
    classes: ref.watch(classAttendanceServiceProvider),
    classFeeReminders: sms.classFeeAutoReminders,
    teacherNotes: sms.teacherNotesDue,
    studentEntries: sms.studentEntriesDue,
    beforeClosing: () async => runtime.sync?.waitForFullRound(),
    afterClosing: ref.watch(attendanceArchiveServiceProvider).archiveNew,
  )..start();
  ref.onDispose(closer.dispose);
});

/// الجدول الأسبوعي الثابت لكل المجموعات النشطة.
final StreamProvider<WeeklySchedule> weeklyScheduleProvider =
    StreamProvider.autoDispose<WeeklySchedule>(
      (ref) => WeeklyScheduleQueries(ref.watch(runtimeProvider).db).watch(),
    );

/// قوائم الانتظار (تطبيق الإدارة).
final Provider<WaitingService> waitingServiceProvider =
    Provider<WaitingService>((ref) {
      final runtime = ref.watch(runtimeProvider);
      return WaitingService(runtime.db, runtime.writer);
    });

final StreamProvider<List<WaitingListItem>> waitingListsProvider =
    StreamProvider.autoDispose<List<WaitingListItem>>(
      (ref) => ref.watch(waitingServiceProvider).watchLists(),
    );

/// قائمة انتظار واحدة (`null` إن لم يبقَ فيها منتظر).
final waitingListProvider = StreamProvider.autoDispose
    .family<WaitingListItem?, String>(
      (ref, listId) => ref.watch(waitingServiceProvider).watchList(listId),
    );

/// منتظرو قائمة، الأقدم أولاً.
final waitingStudentsProvider = StreamProvider.autoDispose
    .family<List<WaitingStudent>, String>(
      (ref, listId) => ref.watch(waitingServiceProvider).watchStudents(listId),
    );

/// منطق ماسح المدخل بإعدادات المدرسة (الهامش والمهلة وحد المستحقات).
///
/// يُبنى من جديد عند تغيّر الإعدادات؛ وفهرس الرموز يحمّله من يفتح الماسح.
final Provider<ScanService> scanServiceProvider =
    Provider.autoDispose<ScanService>((ref) {
      final runtime = ref.watch(runtimeProvider);
      final settings = ref.watch(schoolSettingsProvider).value;
      return ScanService(
        runtime.db,
        runtime.writer,
        CycleService(runtime.db, runtime.writer),
        ref.watch(duesServiceProvider),
        config: settings == null
            ? const ScanConfig()
            : ScanConfig(
                marginMinutes: settings.scanMarginMinutes,
                graceMinutes: settings.graceMinutes,
                duesGraceSessions: settings.duesSessionThreshold,
                classFeeGraceDays: settings.classFeeGraceDays,
              ),
      );
    });

/// المسحات الحديثة القادمة من أي جهاز (شاشة المدخل).
final Provider<RecentScanFeed> recentScanFeedProvider =
    Provider.autoDispose<RecentScanFeed>((ref) {
      final runtime = ref.watch(runtimeProvider);
      return RecentScanFeed(runtime.db, ref.watch(duesServiceProvider));
    });

/// المدفوعات وتسجيلها بوصل مرقَّم (تطبيق الإدارة).
/// الأفواج المنتظِرة: لها تلاميذ ولا موعد لأول حصة بعد (تطبيق الإدارة).
final Provider<WaitingGroupService> waitingGroupServiceProvider =
    Provider<WaitingGroupService>((ref) {
      final runtime = ref.watch(runtimeProvider);
      return WaitingGroupService(runtime.db, runtime.writer);
    });

final StreamProvider<List<WaitingGroupItem>> waitingGroupsProvider =
    StreamProvider.autoDispose<List<WaitingGroupItem>>(
      (ref) => ref.watch(waitingGroupServiceProvider).watch(),
    );

/// ضيوف الحصص: تلاميذ لمرة واحدة وتلاميذ فوج آخر يحضرون حصة واحدة (تطبيق الإدارة).
final Provider<GuestService> guestServiceProvider = Provider<GuestService>((
  ref,
) {
  final runtime = ref.watch(runtimeProvider);
  return GuestService(
    runtime.db,
    runtime.writer,
    ref.watch(paymentServiceProvider),
  );
});

/// ضيوف حصة، وتتحدث لحظياً.
final sessionGuestsProvider = StreamProvider.autoDispose
    .family<List<SessionGuestItem>, String>(
      (ref, sessionId) => ref.watch(guestServiceProvider).watch(sessionId),
    );

/// دليل الهواتف (تطبيق الإدارة).
final Provider<ContactService> contactServiceProvider =
    Provider<ContactService>((ref) {
      final runtime = ref.watch(runtimeProvider);
      return ContactService(runtime.db, runtime.writer);
    });

final contactsProvider = StreamProvider.autoDispose
    .family<List<ContactRow>, String>(
      (ref, query) => ref.watch(contactServiceProvider).watchAll(query: query),
    );

final studentPhonesProvider = StreamProvider.autoDispose
    .family<List<StudentPhone>, String>(
      (ref, query) =>
          ref.watch(contactServiceProvider).watchStudentPhones(query: query),
    );

final Provider<PaymentService> paymentServiceProvider =
    Provider<PaymentService>((ref) {
      final runtime = ref.watch(runtimeProvider);
      return PaymentService(
        runtime.db,
        runtime.writer,
        ref.watch(duesServiceProvider),
        DeviceInfoStore(runtime.db),
      );
    });

/// إعداد الفوج من صفحة واحدة: تلاميذه بحساباتهم ودفعات دورتهم الحالية.
final Provider<GroupSetupService> groupSetupServiceProvider =
    Provider<GroupSetupService>((ref) {
      final runtime = ref.watch(runtimeProvider);
      return GroupSetupService(
        runtime.db,
        // عند إضافة تلميذ فقط: قراءة القائمة لا تحتاج إلى إنشاء الحسابات.
        () => ref.read(registrationServiceProvider),
        ref.watch(paymentServiceProvider),
        ref.watch(duesServiceProvider),
        CycleService(runtime.db, runtime.writer),
        enrolments: () => ref.read(enrolmentServiceProvider),
      );
    });

typedef PaymentPageKey = ({String query, PaymentType? type, int limit});

/// صفحة من قائمة المدفوعات للبحث والنوع والحد.
final paymentPageProvider = StreamProvider.autoDispose
    .family<PaymentPage, PaymentPageKey>(
      (ref, key) => ref
          .watch(paymentServiceProvider)
          .watchPayments(query: key.query, type: key.type, limit: key.limit),
    );

/// مجموع ما استُلم اليوم.
final StreamProvider<int> receivedTodayProvider =
    StreamProvider.autoDispose<int>(
      (ref) =>
          ref.watch(paymentServiceProvider).watchReceivedOn(DateTime.now()),
    );

/// ما يمكن لتلميذ دفعه الآن؛ يُعاد حسابه بعد كل دفعة.
final payablesProvider = FutureProvider.autoDispose
    .family<List<PayableItem>, String>(
      (ref, studentId) => ref
          .watch(paymentServiceProvider)
          .payables(studentId, now: DateTime.now()),
    );

/// دفعة بتفاصيلها (شاشة الوصل).
final paymentDetailProvider = FutureProvider.autoDispose
    .family<PaymentDetail?, String>(
      (ref, id) => ref.watch(paymentServiceProvider).detail(id),
    );

/// تقرير المستحقات (تطبيق الإدارة).
final Provider<DuesReports> duesReportsProvider = Provider<DuesReports>((ref) {
  final runtime = ref.watch(runtimeProvider);
  return DuesReports(runtime.db, ref.watch(duesServiceProvider));
});

typedef DuesReportKey = ({String? groupId, String query});

/// من عليهم مستحقات، بمجموعة وبحث اختياريين.
final duesReportProvider = StreamProvider.autoDispose
    .family<DuesReport, DuesReportKey>(
      (ref, key) => ref
          .watch(duesReportsProvider)
          .watch(groupId: key.groupId, query: key.query),
    );

/// حقوق التسجيل: فتراتها وتقريرها (تطبيق الإدارة).
final Provider<RegistrationFeeReports> feeReportsProvider =
    Provider<RegistrationFeeReports>(
      (ref) => RegistrationFeeReports(ref.watch(runtimeProvider).db),
    );

final FutureProvider<List<String>> feePeriodsProvider =
    FutureProvider.autoDispose<List<String>>(
      (ref) => ref.watch(feeReportsProvider).periods(),
    );

typedef FeeReportKey = ({String period, bool unpaidOnly, String query});

final feeReportProvider = StreamProvider.autoDispose
    .family<FeeReport, FeeReportKey>(
      (ref, key) => ref
          .watch(feeReportsProvider)
          .watch(
            periodKey: key.period,
            unpaidOnly: key.unpaidOnly,
            query: key.query,
          ),
    );

/// خلاص الأساتذة (تطبيق الإدارة).
final Provider<PayoutService> payoutServiceProvider = Provider<PayoutService>((
  ref,
) {
  final runtime = ref.watch(runtimeProvider);
  return PayoutService(
    runtime.db,
    runtime.writer,
    ref.watch(duesServiceProvider),
  );
});

final Provider<PayoutQueries> payoutQueriesProvider = Provider<PayoutQueries>(
  (ref) => PayoutQueries(
    ref.watch(runtimeProvider).db,
    ref.watch(payoutServiceProvider),
  ),
);

typedef PayoutKey = ({PayoutStatus status, String? teacherId});

final payoutsProvider = StreamProvider.autoDispose
    .family<List<PayoutItem>, PayoutKey>(
      (ref, key) => ref
          .watch(payoutQueriesProvider)
          .watch(status: key.status, teacherId: key.teacherId),
    );

/// ملخص الخلاصات (لأستاذ أو للكل).
final payoutSummaryProvider = StreamProvider.autoDispose
    .family<PayoutSummary, String?>(
      (ref, teacherId) =>
          ref.watch(payoutQueriesProvider).watchSummary(teacherId: teacherId),
    );

/// تفصيل خلاص؛ يُعاد حسابه بعد التسليم.
final payoutDetailProvider = FutureProvider.autoDispose
    .family<PayoutDetail?, String>(
      (ref, id) => ref.watch(payoutQueriesProvider).detail(id),
    );

/// ديون صاحب المدرسة لأساتذته وعماله (تطبيق الإدارة، لصاحب المدرسة وحده).
final Provider<StaffDebtService> staffDebtServiceProvider =
    Provider<StaffDebtService>((ref) {
      final runtime = ref.watch(runtimeProvider);
      return StaffDebtService(runtime.db, runtime.writer);
    });

typedef StaffDebtKey = ({StaffKind kind, String staffId});

/// دفتر دين أستاذ أو عامل.
final staffDebtProvider = StreamProvider.autoDispose
    .family<StaffDebtSummary, StaffDebtKey>(
      (ref, key) =>
          ref.watch(staffDebtServiceProvider).watch(key.kind, key.staffId),
    );

/// كل من له دين متبقٍّ على المدرسة.
final StreamProvider<List<StaffDebtBalance>> staffOutstandingProvider =
    StreamProvider.autoDispose<List<StaffDebtBalance>>(
      (ref) => ref.watch(staffDebtServiceProvider).watchOutstanding(),
    );

/// أساتذة المدرسة للاختيار في المرشِّحات (قراءة خفيفة بلا خدمة الحسابات).
final StreamProvider<List<TeacherRow>> teacherOptionsProvider =
    StreamProvider.autoDispose<List<TeacherRow>>(
      (ref) => ref.watch(runtimeProvider).db.watchTeachers(),
    );

/// خدمة العمال وقائمتهم الحية.
final Provider<WorkerService> workerServiceProvider = Provider<WorkerService>((
  ref,
) {
  final runtime = ref.watch(runtimeProvider);
  return WorkerService(
    runtime.db,
    runtime.writer,
    ref.watch(accountServiceProvider),
  );
});

final StreamProvider<List<WorkerItem>> workersProvider =
    StreamProvider<List<WorkerItem>>(
      (ref) => ref.watch(workerServiceProvider).watchAll(),
    );

/// أجور العمال وكشف حضورهم الشهري.
final Provider<WageService> wageServiceProvider = Provider<WageService>((ref) {
  final runtime = ref.watch(runtimeProvider);
  return WageService(runtime.db, runtime.writer);
});

/// كشف شهر (`YYYY-MM`) لكل العمال.
final workerSheetProvider = StreamProvider.autoDispose
    .family<List<WorkerMonthSummary>, String>(
      (ref, month) => ref.watch(wageServiceProvider).watchSheet(month),
    );

/// كشف حضور الأساتذة والحصص التي لم يحضرها أستاذها.
final Provider<TeacherAttendanceQueries> teacherAttendanceProvider =
    Provider<TeacherAttendanceQueries>((ref) {
      final runtime = ref.watch(runtimeProvider);
      return TeacherAttendanceQueries(runtime.db, runtime.writer);
    });

/// كشف شهر (`YYYY-MM`) لكل الأساتذة.
final teacherSheetProvider = StreamProvider.autoDispose
    .family<List<TeacherMonth>, String>(
      (ref, month) => ref.watch(teacherAttendanceProvider).watchSheet(month),
    );

/// حصص لم يحضرها أستاذها منذ [since] (مفتاح تاريخ).
final missedSessionsProvider = StreamProvider.autoDispose
    .family<List<MissedSession>, String>(
      (ref, since) =>
          ref.watch(teacherAttendanceProvider).watchMissed(since: since),
    );

/// أرقام لوحة التحكم.
final StreamProvider<DashboardStats> dashboardProvider =
    StreamProvider.autoDispose<DashboardStats>((ref) {
      final runtime = ref.watch(runtimeProvider);
      return DashboardQueries(runtime.db, runtime.writer).watch();
    });

/// معرّف الأستاذ صاحب الجلسة (تطبيق الأستاذ)، أو `null`.
final Provider<String?> myTeacherIdProvider = Provider<String?>(
  (ref) => ref.watch(
    sessionProvider.select(
      (s) => s.value?.role == UserRole.teacher ? s.value?.entityId : null,
    ),
  ),
);

/// مجموعات الأستاذ غير المؤرشفة (تطبيق الأستاذ).
final Provider<AsyncValue<List<GroupItem>>> myGroupsProvider =
    Provider.autoDispose<AsyncValue<List<GroupItem>>>((ref) {
      final me = ref.watch(myTeacherIdProvider);
      return ref
          .watch(groupsProvider)
          .whenData(
            (all) => [
              for (final g in all)
                if (g.group.teacherId == me) g,
            ],
          );
    });

/// حصص أستاذ في يوم (مفتاحه `YYYY-MM-DD`) بعدّادات حضورها.
final myDaySessionsProvider = StreamProvider.autoDispose
    .family<List<DaySession>, String>((ref, date) {
      final me = ref.watch(myTeacherIdProvider);
      if (me == null) return Stream.value(const <DaySession>[]);
      return ref.watch(attendanceServiceProvider).watchDay(date, teacherId: me);
    });

/// صف الأستاذ صاحب الجلسة (رمزه واسمه)، أو `null`.
final StreamProvider<TeacherRow?> myTeacherProvider =
    StreamProvider.autoDispose<TeacherRow?>((ref) {
      final me = ref.watch(myTeacherIdProvider);
      if (me == null) return Stream.value(null);
      return ref.watch(runtimeProvider).db.watchTeacher(me);
    });

/// طلبات الأستاذ لتغيير الحصص.
final Provider<RequestService> requestServiceProvider =
    Provider<RequestService>((ref) {
      final runtime = ref.watch(runtimeProvider);
      return RequestService(
        runtime.db,
        runtime.writer,
        ScheduleService(runtime.db),
        CycleService(runtime.db, runtime.writer),
      );
    });

/// طلبات الأستاذ صاحب الجلسة، الأحدث أولاً.
final StreamProvider<List<RequestItem>> myRequestsProvider =
    StreamProvider.autoDispose<List<RequestItem>>((ref) {
      final me = ref.watch(myTeacherIdProvider);
      if (me == null) return Stream.value(const <RequestItem>[]);
      return ref.watch(requestServiceProvider).watchMine(me);
    });

/// حصص مجموعة التي يمكن طلب تغييرها، من اليوم.
final openSessionsProvider = FutureProvider.autoDispose
    .family<List<SessionRow>, String>(
      (ref, groupId) => ref
          .watch(requestServiceProvider)
          .openSessions(groupId, fromDate: DateKey.of(DateTime.now())),
    );

/// طلبات الأساتذة في الإدارة، بحصرها بحالة (`null` للكل).
final allRequestsProvider = StreamProvider.autoDispose
    .family<List<RequestItem>, SessionRequestStatus?>(
      (ref, status) =>
          ref.watch(requestServiceProvider).watchAll(status: status),
    );

/// عدد الطلبات المعلّقة (شارة الإدارة).
final StreamProvider<int> pendingRequestsCountProvider =
    StreamProvider.autoDispose<int>(
      (ref) => ref.watch(requestServiceProvider).watchPendingCount(),
    );

/// طلب واحد بوصفه؛ يُعاد حسابه بعد البتّ فيه.
final requestItemProvider = FutureProvider.autoDispose
    .family<RequestItem?, String>(
      (ref, id) => ref.watch(requestServiceProvider).find(id),
    );

/// نتائج المجموعات (تطبيق الأستاذ).
final Provider<GradeService> gradeServiceProvider = Provider<GradeService>((
  ref,
) {
  final runtime = ref.watch(runtimeProvider);
  return GradeService(runtime.db, runtime.writer);
});

/// اختبارات مجموعة بمتوسطاتها.
final assessmentsProvider = StreamProvider.autoDispose
    .family<List<AssessmentSummary>, String>(
      (ref, groupId) =>
          ref.watch(gradeServiceProvider).watchAssessments(groupId),
    );

typedef AssessmentKey = ({String groupId, String title, String date});

/// تلاميذ اختبار بنتائجهم (فارغ العنوان لاختبار جديد).
final gradeEntriesProvider = FutureProvider.autoDispose
    .family<List<GradeEntry>, AssessmentKey>(
      (ref, key) => ref
          .watch(gradeServiceProvider)
          .entries(key.groupId, title: key.title, date: key.date),
    );

/// معرّف الوليّ صاحب الجلسة (تطبيق الوليّ)، أو `null`.
final Provider<String?> myParentIdProvider = Provider<String?>(
  (ref) => ref.watch(
    sessionProvider.select(
      (s) => s.value?.role == UserRole.parent ? s.value?.entityId : null,
    ),
  ),
);

/// أبناء الوليّ مرتبين بالاسم، ولحظياً.
final StreamProvider<List<StudentRow>> childrenProvider =
    StreamProvider.autoDispose<List<StudentRow>>((ref) {
      final me = ref.watch(myParentIdProvider);
      if (me == null) return Stream.value(const <StudentRow>[]);
      return ref.watch(runtimeProvider).db.watchChildren(me);
    });

/// الابن الذي اختاره الوليّ في مبدّل الأبناء (يشترك فيه كل تبويب).
class SelectedChild extends Notifier<String?> {
  @override
  String? build() => null;

  void select(String? studentId) => state = studentId;
}

final NotifierProvider<SelectedChild, String?> selectedChildIdProvider =
    NotifierProvider<SelectedChild, String?>(SelectedChild.new);

/// الابن المعروض الآن: المختار إن كان من أبناء الوليّ، وإلا أولهم؛ و`null`
/// إن لم يكن له أبناء بعد.
final Provider<StudentRow?> selectedChildProvider =
    Provider.autoDispose<StudentRow?>((ref) {
      final children = ref.watch(childrenProvider).value ?? const [];
      if (children.isEmpty) return null;
      final id = ref.watch(selectedChildIdProvider);
      for (final child in children) {
        if (child.id == id) return child;
      }
      return children.first;
    });

/// كشف حضور التلميذ في مجموعاته (تطبيق الوليّ).
final Provider<ChildAttendanceService> childAttendanceServiceProvider =
    Provider<ChildAttendanceService>(
      (ref) => ChildAttendanceService(ref.watch(runtimeProvider).db),
    );

/// ما يحدّد كشفاً: التلميذ والمجموعة والشهر `YYYY-MM`.
typedef ChildMonthKey = ({String studentId, String groupId, String month});

/// حصص مجموعة لتلميذ في شهر بحاله في كل منها، ولحظياً.
final childMonthProvider = StreamProvider.autoDispose
    .family<List<ChildSession>, ChildMonthKey>(
      (ref, key) => ref
          .watch(childAttendanceServiceProvider)
          .watchMonth(key.studentId, key.groupId, key.month),
    );

/// الحصص القادمة لتلميذ (أول 10) بمواعيدها الفعلية، ولحظياً.
final childUpcomingProvider = StreamProvider.autoDispose
    .family<List<UpcomingSession>, String>(
      (ref, studentId) =>
          ChildScheduleQueries(ref.watch(runtimeProvider).db)
              .watchUpcoming(studentId),
    );

/// الجدول الأسبوعي لمجموعات تلميذ، ولحظياً.
final childWeeklyProvider = StreamProvider.autoDispose
    .family<WeeklySchedule, String>(
      (ref, studentId) =>
          WeeklyScheduleQueries(ref.watch(runtimeProvider).db)
              .watch(studentId: studentId),
    );

typedef ChildPaymentsKey = ({String studentId, int limit});

/// دفعات تلميذ، الأحدث أولاً، ولحظياً (كشف الوليّ).
final childPaymentsProvider = StreamProvider.autoDispose
    .family<PaymentPage, ChildPaymentsKey>(
      (ref, key) => ref
          .watch(paymentServiceProvider)
          .watchPayments(studentId: key.studentId, limit: key.limit),
    );

/// ما يحدّد نتائج تلميذ: هو ومجموعته.
typedef ChildGradesKey = ({String studentId, String groupId});

/// نتائج تلميذ في مجموعة، الأحدث أولاً، ولحظياً (كشف الوليّ).
final childGradesProvider = StreamProvider.autoDispose
    .family<List<ChildGrade>, ChildGradesKey>(
      (ref, key) => ref
          .watch(gradeServiceProvider)
          .watchForStudent(key.studentId, key.groupId),
    );

/// صف الوليّ صاحب الجلسة (هاتفه)، أو `null`.
final StreamProvider<ParentRow?> myParentProvider =
    StreamProvider.autoDispose<ParentRow?>((ref) {
      final me = ref.watch(myParentIdProvider);
      if (me == null) return Stream.value(null);
      return ref.watch(runtimeProvider).db.watchParent(me);
    });

/// هل الداخل حساب وليّ مستقل (يطلب تسجيل أبنائه)، لا حساب تلميذ؟
final isGuardianProvider = Provider.autoDispose<bool>(
  (ref) => ref.watch(myParentProvider).value?.isGuardian ?? false,
);

/// طلبات التسجيل. أفعال المدير (الوضع في فوج) في تطبيق الإدارة وحده.
final Provider<JoinRequestService> joinRequestServiceProvider =
    Provider<JoinRequestService>((ref) {
      final runtime = ref.watch(runtimeProvider);
      return JoinRequestService(
        runtime.db,
        runtime.writer,
        runtime.app == AppIdentity.admin
            ? ref.watch(enrolmentServiceProvider)
            : null,
      );
    });

/// طلبات التسجيل: كلها (`null`) أو طلبات وليّ بعينه.
final joinRequestsProvider = StreamProvider.autoDispose
    .family<List<JoinRequestItem>, String?>(
      (ref, parentId) =>
          ref.watch(joinRequestServiceProvider).watch(parentId: parentId),
    );

/// «سنة جديدة»: أرشفة كل المجموعات النشطة مع بقاء التلاميذ والسجل المالي.
final Provider<NewYearService> newYearServiceProvider =
    Provider<NewYearService>((ref) {
      final runtime = ref.watch(runtimeProvider);
      return NewYearService(
        runtime.db,
        runtime.writer,
        ref.watch(groupServiceProvider),
      );
    });

/// وقت آخر «سنة جديدة» بالمللي ثانية، أو `null` إن لم تُنفَّذ.
final StreamProvider<int?> lastNewYearAtProvider =
    StreamProvider.autoDispose<int?>(
      (ref) => ref
          .watch(runtimeProvider)
          .db
          .watchSetting(SettingKeys.lastNewYearAt)
          .map(int.tryParse),
    );
