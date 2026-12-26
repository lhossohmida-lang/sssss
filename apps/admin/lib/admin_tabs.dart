import 'package:school_core/school_core.dart';
import 'package:school_ui/school_ui.dart';

import 'developer/developer_screen.dart';

import 'screens/attendance_screens.dart';
import 'screens/audit_log_screen.dart';
import 'screens/bulk_people_screen.dart';
import 'screens/catalog_screens.dart';
import 'screens/class_payouts_screens.dart';
import 'screens/classes_screens.dart';
import 'screens/contacts_screen.dart';
import 'screens/dashboard_screen.dart';
import 'screens/drive_screen.dart';
import 'screens/dues_screen.dart';
import 'screens/events/activities_and_events_screen.dart';
import 'screens/events/event_details_screen.dart';
import 'screens/events/event_form_screen.dart';
import 'screens/expenses_screen.dart';
import 'screens/fees_screen.dart';
import 'screens/group_details_screen.dart';
import 'screens/groups_screens.dart';
import 'screens/guardians_screen.dart';
import 'screens/join_requests_screen.dart';
import 'screens/monthly_report_screen.dart';
import 'screens/more_page.dart';
import 'screens/payments_screens.dart';
import 'screens/payouts_screens.dart';
import 'screens/print_layout_editor.dart';
import 'screens/print_settings_screen.dart';
import 'screens/registration_screen.dart';
import 'screens/requests_screens.dart';
import 'screens/scanner_screen.dart';
import 'screens/schedule_screen.dart';
import 'screens/settings_screen.dart';
import 'screens/sms_permission_guide.dart';
import 'screens/sms_screen.dart';
import 'screens/staff_debts_card.dart';
import 'screens/statistics_screen.dart';
import 'screens/student_notes_screen.dart';
import 'screens/student_profile_screen.dart';
import 'screens/students_screen.dart';
import 'screens/teacher_attendance_screens.dart';
import 'screens/teachers_screens.dart';
import 'screens/transport_screens.dart';
import 'screens/waiting_screens.dart';
import 'screens/worker_attendance_screens.dart';
import 'screens/workers_screens.dart';

/// تبويبات تطبيق الإدارة. العامل لا يرى إلا ما فعّله له المدير؛ وبقية
/// الأقسام (الأساتذة، القاعات، المصاريف...) تحت «المزيد» (المهمة 2.26).
final List<AppTab> adminTabs = [
  AppTab(
    path: '/dashboard',
    destination: ClayDestination(label: tr('الرئيسية'), icon: ClayIcons.home),
    builder: (_) => const DashboardScreen(),
  ),
  AppTab(
    path: '/students',
    destination: ClayDestination(
      label: tr('التلاميذ'),
      icon: ClayIcons.students,
    ),
    requires: PermissionModule.students,
    builder: (_) => const StudentsScreen(),
  ),
  AppTab(
    path: '/groups',
    destination: ClayDestination(
      label: tr('أفواج الدعم'),
      icon: ClayIcons.groups,
    ),
    requires: PermissionModule.groups,
    feature: SchoolFeature.supportGroups,
    builder: (_) => const GroupsScreen(),
  ),
  // تظهر الأقسام في الشريط متى فُعّلت (مع أفواج الدعم أو دونها)، وتصغر البقية لتتسع.
  AppTab(
    path: '/classes',
    destination: ClayDestination(label: tr('الأقسام'), icon: ClayIcons.classes),
    requires: PermissionModule.classes,
    feature: SchoolFeature.privateClasses,
    builder: (_) => const ClassesScreen(),
  ),
  // المدفوعات في القائمة الجانبية للحاسوب؛ على الهاتف تُفتح من «المزيد» (بطلب صاحب المشروع 2026-12-14).
  AppTab(
    path: '/payments',
    destination: ClayDestination(
      label: tr('المدفوعات'),
      icon: ClayIcons.payments,
    ),
    requires: PermissionModule.payments,
    wideOnly: true,
    builder: (_) => const PaymentsScreen(),
  ),
  // الماسح في شريط الهاتف (كاميرا الهاتف أو ماسحه)؛ على الحاسوب يُفتح من «المزيد».
  AppTab(
    path: '/scan',
    destination: ClayDestination(label: tr('الماسح'), icon: ClayIcons.scan),
    requires: PermissionModule.scanner,
    phoneOnly: true,
    builder: (_) => const ScannerScreen(embedded: true),
  ),
  AppTab(
    path: '/more',
    destination: ClayDestination(label: tr('المزيد'), icon: ClayIcons.more),
    builder: (_) => const MorePage(),
  ),
];

/// صفحات بملء الشاشة خارج التبويبات؛ كل مهمة لاحقة تضيف صفحتها هنا.
final List<AppPage> adminPages = [
  // واجهة المطوّر: محمية بكلمة سره في الدليل لا بصلاحيات المدرسة. يفتحها إشعار طلب
  // استعادة كلمة سر، أو ضغطة مطوّلة على الترحيب في اللوحة أو على اسم التطبيق عند الدخول.
  // داخل التطبيق لمن يملك الإعدادات (المطوّر يدخل مدرسته مالكاً)؛ ومن شاشة الدخول تُفتح دون جلسة.
  AppPage(
    path: '/developer',
    requires: PermissionModule.settings,
    builder: (context, state) => const DeveloperScreen(),
  ),
  AppPage(
    path: '/join-requests',
    maxWidth: AppPage.listWidth,
    requires: PermissionModule.requests,
    builder: (context, state) => const JoinRequestsScreen(),
  ),
  AppPage(
    path: '/guardians',
    maxWidth: AppPage.listWidth,
    requires: PermissionModule.students,
    builder: (context, state) => const GuardiansScreen(),
  ),
  AppPage(
    path: '/notes',
    maxWidth: AppPage.listWidth,
    requires: PermissionModule.students,
    builder: (context, state) => const StudentNotesScreen(),
  ),
  // «النشاطات والفعاليات» لكل مدرسة (لا تشترط الأفواج): النشاطات المدرسية لمن يملك الفعاليات أو
  // الأفواج، وتبويب الفعاليات لمن يملك عرضها.
  AppPage(
    path: '/activities',
    maxWidth: AppPage.listWidth,
    anyPermissions: {
      PermissionModule.events: PermissionAction.view,
      PermissionModule.groups: PermissionAction.view,
    },
    builder: (context, state) => ActivitiesAndEventsScreen(
      initialTab: state.uri.queryParameters['tab'] == 'events' ? 1 : 0,
    ),
  ),
  // `/events/new` قبل `/events/:id` حتى لا يُقرأ «new» معرّفاً.
  AppPage(
    path: '/events/new',
    requires: PermissionModule.events,
    action: PermissionAction.add,
    builder: (context, state) => const EventFormScreen(),
  ),
  AppPage(
    path: '/events/:id',
    requires: PermissionModule.events,
    action: PermissionAction.view,
    builder: (context, state) =>
        EventDetailsScreen(eventId: state.pathParameters['id']!),
  ),
  AppPage(
    path: '/events/:id/edit',
    requires: PermissionModule.events,
    action: PermissionAction.edit,
    builder: (context, state) =>
        EventFormScreen(eventId: state.pathParameters['id']!),
  ),
  AppPage(
    path: '/requests',
    maxWidth: AppPage.listWidth,
    requires: PermissionModule.requests,
    builder: (context, state) => const RequestsScreen(),
  ),
  AppPage(
    path: '/requests/:id',
    requires: PermissionModule.requests,
    builder: (context, state) =>
        RequestDetailsScreen(requestId: state.pathParameters['id']!),
  ),
  AppPage(
    path: '/teacher-attendance',
    maxWidth: AppPage.listWidth,
    requires: PermissionModule.teachers,
    builder: (context, state) => const TeacherSheetScreen(),
  ),
  AppPage(
    path: '/teacher-attendance/:id',
    requires: PermissionModule.teachers,
    builder: (context, state) => AdminTeacherMonth(
      teacherId: state.pathParameters['id']!,
      month: state.uri.queryParameters['month'],
    ),
  ),
  AppPage(
    path: '/bulk/students',
    maxWidth: AppPage.listWidth,
    requires: PermissionModule.students,
    builder: (context, state) =>
        const BulkPeopleScreen(kind: PersonKind.student),
  ),
  AppPage(
    path: '/bulk/teachers',
    maxWidth: AppPage.listWidth,
    requires: PermissionModule.teachers,
    builder: (context, state) =>
        const BulkPeopleScreen(kind: PersonKind.teacher),
  ),
  AppPage(
    path: '/bulk/workers',
    maxWidth: AppPage.listWidth,
    requires: PermissionModule.workers,
    builder: (context, state) =>
        const BulkPeopleScreen(kind: PersonKind.worker),
  ),
  AppPage(
    path: '/worker-attendance',
    maxWidth: AppPage.listWidth,
    requires: PermissionModule.workers,
    builder: (context, state) => const WorkersScreen(initialTab: 1),
  ),
  AppPage(
    path: '/worker-attendance/:id',
    requires: PermissionModule.workers,
    builder: (context, state) => WorkerMonthScreen(
      workerId: state.pathParameters['id']!,
      month: state.uri.queryParameters['month'],
    ),
  ),
  AppPage(
    path: '/workers',
    maxWidth: AppPage.listWidth,
    requires: PermissionModule.workers,
    builder: (context, state) => WorkersScreen(
      initialTab: state.uri.queryParameters['tab'] == 'attendance' ? 1 : 0,
    ),
  ),
  // الخادم لا يقبل إضافة عامل أو تعديل صفّه (أجره وصلاحياته) إلا من صاحب المدرسة، فهذه الصفحات له وحده.
  AppPage(
    path: '/workers/new',
    requires: PermissionModule.workers,
    action: PermissionAction.add,
    ownerOnly: true,
    builder: (context, state) => const WorkerFormScreen(),
  ),
  // بعد `/workers/new` حتى لا يُقرأ «new» معرّفاً لعامل.
  AppPage(
    path: '/workers/:id',
    requires: PermissionModule.workers,
    builder: (context, state) =>
        WorkerProfileScreen(workerId: state.pathParameters['id']!),
  ),
  AppPage(
    path: '/workers/:id/edit',
    requires: PermissionModule.workers,
    action: PermissionAction.edit,
    ownerOnly: true,
    builder: (context, state) =>
        WorkerFormScreen(workerId: state.pathParameters['id']),
  ),
  AppPage(
    path: '/workers/:id/permissions',
    requires: PermissionModule.workers,
    action: PermissionAction.edit,
    ownerOnly: true,
    builder: (context, state) =>
        WorkerPermissionsScreen(workerId: state.pathParameters['id']!),
  ),
  AppPage(
    path: '/payouts',
    maxWidth: AppPage.listWidth,
    requires: PermissionModule.payouts,
    builder: (context, state) => const PayoutsScreen(),
  ),
  AppPage(
    path: '/staff-debts',
    maxWidth: AppPage.listWidth,
    requires: PermissionModule.payouts,
    ownerOnly: true,
    builder: (context, state) => const StaffDebtsScreen(),
  ),
  AppPage(
    path: '/payouts/:id',
    maxWidth: AppPage.listWidth,
    requires: PermissionModule.payouts,
    builder: (context, state) =>
        PayoutDetailsScreen(payoutId: state.pathParameters['id']!),
  ),
  AppPage(
    path: '/payouts/classes/:teacherId',
    maxWidth: AppPage.listWidth,
    requires: PermissionModule.payouts,
    feature: SchoolFeature.privateClasses,
    builder: (context, state) =>
        ClassTeacherPayScreen(teacherId: state.pathParameters['teacherId']!),
  ),
  AppPage(
    path: '/fees',
    maxWidth: AppPage.listWidth,
    requires: PermissionModule.payments,
    builder: (context, state) => const FeesScreen(),
  ),
  AppPage(
    path: '/dues',
    maxWidth: AppPage.listWidth,
    requires: PermissionModule.payments,
    builder: (context, state) => const DuesScreen(),
  ),
  AppPage(
    path: '/expenses',
    maxWidth: AppPage.listWidth,
    requires: PermissionModule.expenses,
    anyActions: {
      PermissionAction.view,
      PermissionAction.add,
      PermissionAction.edit,
      PermissionAction.delete,
    },
    builder: (context, state) => const ExpensesScreen(),
  ),
  AppPage(
    path: '/monthly-report',
    maxWidth: AppPage.listWidth,
    requires: PermissionModule.payments,
    action: PermissionAction.view,
    requiredPermissions: {
      PermissionModule.expenses: PermissionAction.view,
      PermissionModule.payouts: PermissionAction.view,
    },
    builder: (context, state) => const MonthlyReportScreen(),
  ),
  AppPage(
    path: '/transport',
    maxWidth: AppPage.listWidth,
    requires: PermissionModule.transport,
    anyActions: {
      PermissionAction.view,
      PermissionAction.add,
      PermissionAction.edit,
      PermissionAction.delete,
    },
    builder: (context, state) => const TransportScreen(),
  ),
  AppPage(
    path: '/transport/new',
    requires: PermissionModule.transport,
    action: PermissionAction.add,
    builder: (context, state) => const TransportLineFormScreen(),
  ),
  AppPage(
    path: '/transport/:id/edit',
    requires: PermissionModule.transport,
    action: PermissionAction.edit,
    builder: (context, state) =>
        TransportLineFormScreen(lineId: state.pathParameters['id']),
  ),
  AppPage(
    path: '/transport/:id',
    maxWidth: AppPage.listWidth,
    requires: PermissionModule.transport,
    action: PermissionAction.view,
    builder: (context, state) =>
        TransportLineDetailsScreen(lineId: state.pathParameters['id']!),
  ),
  AppPage(
    path: '/payments/new',
    requires: PermissionModule.receiveMoney,
    action: PermissionAction.use,
    builder: (context, state) =>
        PaymentFormScreen(studentId: state.uri.queryParameters['student']),
  ),
  // بعد `/payments/new` حتى لا يُقرأ «new» معرّفاً لدفعة.
  AppPage(
    path: '/payments/:id',
    requires: PermissionModule.payments,
    builder: (context, state) =>
        PaymentDetailsScreen(paymentId: state.pathParameters['id']!),
  ),
  AppPage(
    path: '/scanner',
    requires: PermissionModule.scanner,
    action: PermissionAction.use,
    // `?phone=1` يفتح ماسح الهاتف الأصلي مباشرة (زر «ماسح الهاتف» في اللوحة).
    builder: (context, state) => ScannerScreen(
      openPhoneScanner: state.uri.queryParameters['phone'] == '1',
    ),
  ),
  AppPage(
    path: '/waiting',
    maxWidth: AppPage.listWidth,
    requires: PermissionModule.waiting,
    feature: SchoolFeature.supportGroups,
    builder: (context, state) => const WaitingListsScreen(),
  ),
  AppPage(
    path: '/waiting/:id',
    maxWidth: AppPage.listWidth,
    requires: PermissionModule.waiting,
    feature: SchoolFeature.supportGroups,
    builder: (context, state) =>
        WaitingDetailsScreen(listId: state.pathParameters['id']!),
  ),
  AppPage(
    path: '/classes/late',
    maxWidth: AppPage.listWidth,
    requires: PermissionModule.classes,
    feature: SchoolFeature.privateClasses,
    builder: (context, state) => const LateClassFeesScreen(),
  ),
  // بعد `/classes/late` حتى لا يُقرأ «late» معرّفاً لقسم.
  AppPage(
    path: '/classes/:id',
    maxWidth: AppPage.full,
    requires: PermissionModule.classes,
    feature: SchoolFeature.privateClasses,
    builder: (context, state) =>
        ClassDetailsScreen(classId: state.pathParameters['id']!),
  ),
  AppPage(
    path: '/classes/:id/period/:periodId',
    maxWidth: AppPage.full,
    requires: PermissionModule.classes,
    feature: SchoolFeature.privateClasses,
    builder: (context, state) => ClassAttendanceScreen(
      classId: state.pathParameters['id']!,
      periodId: state.pathParameters['periodId']!,
    ),
  ),
  AppPage(
    path: '/classes/:id/session/:sessionId',
    maxWidth: AppPage.listWidth,
    requires: PermissionModule.classes,
    feature: SchoolFeature.privateClasses,
    builder: (context, state) => ClassAttendanceScreen(
      classId: state.pathParameters['id']!,
      sessionId: state.pathParameters['sessionId']!,
    ),
  ),
  AppPage(
    path: '/schedule',
    maxWidth: AppPage.full,
    requires: PermissionModule.groups,
    feature: SchoolFeature.supportGroups,
    builder: (context, state) => const ScheduleScreen(),
  ),
  AppPage(
    path: '/attendance',
    maxWidth: AppPage.listWidth,
    requires: PermissionModule.attendance,
    builder: (context, state) => const AttendanceScreen(),
  ),
  AppPage(
    path: '/attendance/:id',
    maxWidth: AppPage.listWidth,
    requires: PermissionModule.attendance,
    builder: (context, state) =>
        AdminSessionRoster(sessionId: state.pathParameters['id']!),
  ),
  AppPage(
    path: '/groups/new',
    requires: PermissionModule.groups,
    feature: SchoolFeature.supportGroups,
    action: PermissionAction.add,
    builder: (context, state) => GroupFormScreen(
      initialSubjectId: state.uri.queryParameters['subject'],
      initialTeacherId: state.uri.queryParameters['teacher'],
      initialLevelId: state.uri.queryParameters['level'],
    ),
  ),
  AppPage(
    path: '/statistics',
    maxWidth: AppPage.listWidth,
    anyPermissions: {
      PermissionModule.payments: PermissionAction.view,
      PermissionModule.expenses: PermissionAction.view,
      PermissionModule.payouts: PermissionAction.view,
      PermissionModule.attendance: PermissionAction.view,
      PermissionModule.students: PermissionAction.view,
      PermissionModule.groups: PermissionAction.view,
    },
    builder: (context, state) => const StatisticsScreen(),
  ),
  AppPage(
    path: '/audit',
    maxWidth: AppPage.listWidth,
    requires: PermissionModule.audit,
    action: PermissionAction.view,
    builder: (context, state) => const AuditLogScreen(),
  ),
  AppPage(
    path: '/groups/:id/edit',
    requires: PermissionModule.groups,
    feature: SchoolFeature.supportGroups,
    action: PermissionAction.edit,
    builder: (context, state) =>
        GroupFormScreen(groupId: state.pathParameters['id']),
  ),
  AppPage(
    path: '/groups/review',
    requires: PermissionModule.groups,
    feature: SchoolFeature.supportGroups,
    action: PermissionAction.add,
    builder: (context, state) => const ReviewSessionFormScreen(),
  ),
  AppPage(
    path: '/groups/:id/start',
    requires: PermissionModule.groups,
    feature: SchoolFeature.supportGroups,
    action: PermissionAction.edit,
    builder: (context, state) =>
        WaitingGroupStartScreen(groupId: state.pathParameters['id']!),
  ),
  // بعد `/groups/new` حتى لا يُقرأ «new» معرّفاً لمجموعة.
  AppPage(
    path: '/groups/:id',
    maxWidth: AppPage.full,
    requires: PermissionModule.groups,
    feature: SchoolFeature.supportGroups,
    builder: (context, state) => GroupDetailsScreen(
      groupId: state.pathParameters['id']!,
      initialPastDate: state.uri.queryParameters['pastFrom'],
    ),
  ),
  AppPage(
    path: '/students/new',
    requires: PermissionModule.students,
    action: PermissionAction.add,
    builder: (context, state) => const RegistrationScreen(),
  ),
  // بعد `/students/new` حتى لا يُقرأ «new» معرّفاً لتلميذ.
  AppPage(
    path: '/students/:id',
    requires: PermissionModule.students,
    builder: (context, state) =>
        StudentProfileScreen(studentId: state.pathParameters['id']!),
  ),
  AppPage(
    path: '/contacts',
    maxWidth: AppPage.listWidth,
    requires: PermissionModule.students,
    builder: (context, state) => const ContactsScreen(),
  ),
  AppPage(
    path: '/teachers',
    maxWidth: AppPage.listWidth,
    requires: PermissionModule.teachers,
    builder: (context, state) => const TeachersScreen(),
  ),
  AppPage(
    path: '/teachers/:id',
    requires: PermissionModule.teachers,
    builder: (context, state) =>
        TeacherProfileScreen(teacherId: state.pathParameters['id']!),
  ),
  AppPage(
    path: '/subjects',
    maxWidth: AppPage.listWidth,
    requires: PermissionModule.subjects,
    builder: (context, state) => const SubjectsScreen(),
  ),
  AppPage(
    path: '/rooms',
    maxWidth: AppPage.listWidth,
    requires: PermissionModule.rooms,
    builder: (context, state) => const RoomsScreen(),
  ),
  AppPage(
    path: '/sms',
    maxWidth: AppPage.listWidth,
    requires: PermissionModule.sms,
    builder: (context, state) => const SmsCenterScreen(),
  ),
  AppPage(
    path: '/sms/permission',
    requires: PermissionModule.sms,
    action: PermissionAction.use,
    builder: (context, state) => const SmsPermissionGuide(),
  ),
  AppPage(
    path: '/chat',
    requires: PermissionModule.chat,
    anyActions: {PermissionAction.view, PermissionAction.edit},
    builder: (context, state) => const ChatInboxScreen(),
  ),
  AppPage(
    path: '/chat/new',
    requires: PermissionModule.chat,
    anyActions: {PermissionAction.add, PermissionAction.edit},
    builder: (context, state) => const ChatCreateScreen(),
  ),
  AppPage(
    path: '/chat/:roomId',
    requires: PermissionModule.chat,
    anyActions: {PermissionAction.view, PermissionAction.edit},
    builder: (context, state) =>
        ChatRoomScreen(roomId: state.pathParameters['roomId']!),
  ),
  AppPage(
    path: '/settings',
    requires: PermissionModule.settings,
    builder: (context, state) => const SettingsScreen(),
  ),
  AppPage(
    path: '/settings/printing',
    requires: PermissionModule.settings,
    builder: (context, state) => const PrintSettingsScreen(),
  ),
  AppPage(
    path: '/settings/printing/:kind',
    maxWidth: AppPage.full,
    requires: PermissionModule.settings,
    action: PermissionAction.edit,
    builder: (context, state) => PrintLayoutEditorScreen(
      kind:
          PrintDocKind.tryOf(state.pathParameters['kind']) ??
          PrintDocKind.studentReceipt,
    ),
  ),
  AppPage(
    path: '/drive',
    requires: PermissionModule.settings,
    ownerOnly: true,
    builder: (context, state) => const DriveScreen(),
  ),
];
