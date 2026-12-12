import 'package:flutter/material.dart';
import 'package:school_core/school_core.dart';
import 'package:school_ui/school_ui.dart';

import 'screens/account_screen.dart';
import 'screens/classes_screens.dart';
import 'screens/files_screens.dart';
import 'screens/grades_screens.dart';
import 'screens/home_screens.dart';
import 'screens/payout_screens.dart';
import 'screens/requests_screens.dart';

/// تبويبات تطبيق الأستاذ.
final List<AppTab> teacherTabs = [
  AppTab(
    path: '/home',
    destination: const ClayDestination(label: 'الرئيسية', icon: ClayIcons.home),
    builder: (_) => const TeacherHomeScreen(),
  ),
  AppTab(
    path: '/groups',
    destination: const ClayDestination(label: 'أفواجي', icon: ClayIcons.groups),
    feature: SchoolFeature.supportGroups,
    // مع الأقسام يتميّز عن «أقسامي».
    labelWhenOn: (feature: SchoolFeature.privateClasses, label: 'أفواج الدعم'),
    builder: (_) => const TeacherGroupsScreen(),
  ),
  // مدرسة خاصة بلا أفواج دعم: «أقسامي» مكان «أفواجي». ومع النوعين تُفتح من الرئيسية.
  AppTab(
    path: '/classes',
    destination: const ClayDestination(
      label: 'أقسامي',
      icon: Icons.class_outlined,
    ),
    feature: SchoolFeature.privateClasses,
    onlyWhenOff: SchoolFeature.supportGroups,
    builder: (_) => const TeacherClassesScreen(),
  ),
  AppTab(
    path: '/requests',
    destination: const ClayDestination(
      label: 'طلباتي',
      icon: ClayIcons.schedule,
    ),
    // الطلبات لحصص الأفواج وحدها (طلبات حصص الأقسام خارج هذه النسخة).
    feature: SchoolFeature.supportGroups,
    builder: (_) => const TeacherRequestsScreen(),
  ),
  AppTab(
    path: '/payout',
    destination: const ClayDestination(
      label: 'خلاصي',
      icon: ClayIcons.payments,
    ),
    builder: (_) => const TeacherPayoutScreen(),
  ),
  AppTab(
    path: '/account',
    destination: const ClayDestination(
      label: 'حسابي',
      icon: ClayIcons.teachers,
    ),
    builder: (_) => const TeacherAccountScreen(),
  ),
];

/// صفحات بملء الشاشة خارج التبويبات؛ كل مهمة لاحقة تضيف صفحتها هنا.
final List<AppPage> teacherPages = [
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
  AppPage(
    path: '/groups/:id/files',
    builder: (context, state) =>
        GroupFilesScreen(groupId: state.pathParameters['id']!),
  ),
  AppPage(
    path: '/groups/:id/files/new',
    builder: (context, state) =>
        AddGroupFileScreen(groupId: state.pathParameters['id']!),
  ),
  AppPage(
    path: '/groups/:id/grades',
    builder: (context, state) =>
        GradesScreen(groupId: state.pathParameters['id']!),
  ),
  AppPage(
    path: '/groups/:id/grades/edit',
    builder: (context, state) => AssessmentFormScreen(
      groupId: state.pathParameters['id']!,
      title: state.uri.queryParameters['title'],
      date: state.uri.queryParameters['date'],
      maxScore: state.uri.queryParameters['max'],
    ),
  ),
  AppPage(
    path: '/payouts/:id',
    builder: (context, state) =>
        TeacherPayoutDetailsScreen(payoutId: state.pathParameters['id']!),
  ),
  AppPage(
    path: '/requests/new',
    builder: (context, state) => const NewRequestScreen(),
  ),
  AppPage(path: '/my-qr', builder: (context, state) => const MyQrScreen()),
  AppPage(
    path: '/my-attendance',
    builder: (context, state) => const MyAttendanceScreen(),
  ),
  AppPage(
    path: '/attendance/:id',
    builder: (context, state) =>
        TeacherSessionRoster(sessionId: state.pathParameters['id']!),
  ),
  AppPage(
    path: '/classes/:id',
    feature: SchoolFeature.privateClasses,
    builder: (context, state) =>
        TeacherClassDetailsScreen(classId: state.pathParameters['id']!),
  ),
  AppPage(
    path: '/classes/:id/period/:periodId',
    feature: SchoolFeature.privateClasses,
    builder: (context, state) => TeacherClassRoster(
      classId: state.pathParameters['id']!,
      periodId: state.pathParameters['periodId']!,
      date: state.uri.queryParameters['date'],
    ),
  ),
  AppPage(
    path: '/groups/:id',
    builder: (context, state) =>
        TeacherGroupDetailsScreen(groupId: state.pathParameters['id']!),
  ),
];
