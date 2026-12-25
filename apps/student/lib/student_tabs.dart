import 'package:school_core/school_core.dart' show tr;
import 'package:school_ui/school_ui.dart';

import 'screens/account_screen.dart';
import 'screens/attendance_screen.dart';
import 'screens/class_views.dart';
import 'screens/events_screen.dart';
import 'screens/explore_screen.dart';
import 'screens/home_screen.dart';
import 'screens/payments_screen.dart';
import 'screens/qr_screen.dart';
import 'screens/schedule_screen.dart';
import 'screens/subject_screen.dart';

/// تبويبات تطبيق الوليّ والتلميذ.
final List<AppTab> studentTabs = [
  AppTab(
    path: '/home',
    destination: ClayDestination(label: tr('الرئيسية'), icon: ClayIcons.home),
    builder: (_) => const ParentHomeScreen(),
  ),
  AppTab(
    path: '/attendance',
    destination: ClayDestination(
      label: tr('الحضور'),
      icon: ClayIcons.attendance,
    ),
    builder: (_) => const ParentAttendanceScreen(),
  ),
  AppTab(
    path: '/schedule',
    destination: ClayDestination(label: tr('الجدول'), icon: ClayIcons.schedule),
    builder: (_) => const ParentScheduleScreen(),
  ),
  AppTab(
    path: '/payments',
    destination: ClayDestination(
      label: tr('المدفوعات'),
      icon: ClayIcons.payments,
    ),
    builder: (_) => const ParentPaymentsScreen(),
  ),
  AppTab(
    path: '/account',
    destination: ClayDestination(label: tr('حسابي'), icon: ClayIcons.parents),
    builder: (_) => const ParentAccountScreen(),
  ),
];

/// صفحات بملء الشاشة خارج التبويبات؛ كل مهمة لاحقة تضيف صفحتها هنا.
final List<AppPage> studentPages = [
  AppPage(path: '/chat', builder: (context, state) => const ChatInboxScreen()),
  AppPage(
    path: '/chat/new',
    builder: (context, state) => const ChatCreateScreen(),
  ),
  AppPage(
    path: '/chat/:roomId',
    builder: (context, state) =>
        ChatRoomScreen(roomId: state.pathParameters['roomId']!),
  ),
  AppPage(path: '/qr', builder: (context, state) => const ChildQrScreen()),
  AppPage(
    path: '/explore',
    maxWidth: AppPage.listWidth,
    builder: (context, state) => const ExploreScreen(),
  ),
  AppPage(
    path: '/events',
    maxWidth: AppPage.listWidth,
    builder: (context, state) => const ParentEventsScreen(),
  ),
  AppPage(
    path: '/notes',
    builder: (context, state) => const ChildNotesScreen(),
  ),
  AppPage(
    path: '/subjects/:groupId',
    maxWidth: AppPage.listWidth,
    builder: (context, state) =>
        SubjectScreen(groupId: state.pathParameters['groupId']!),
  ),
];
