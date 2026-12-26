import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:school_core/school_core.dart';

import '../clay/clay_button.dart';
import '../clay/clay_display.dart';
import '../clay/clay_icons.dart';
import '../clay/clay_navigation.dart';
import '../theme/app_look.dart';
import '../theme/clay_theme.dart';
import '../theme/clay_tokens.dart';
import '../tutorial/coach_marks.dart';
import '../tutorial/tutorial_screens.dart';
import 'account_screen.dart';
import 'app_page.dart';
import 'app_tab.dart';
import 'app_updater.dart';
import 'assistant_screens.dart';
import 'auth_screens.dart';
import 'license_gate.dart';
import 'notifications_screen.dart';
import 'providers.dart';
import 'pwa_install.dart';

/// ينبّه الموجِّه عند تغيّر الجلسة ليعيد حساب إعادة التوجيه.
class _AuthRefresh extends ChangeNotifier {
  _AuthRefresh(AuthService auth) {
    _subscription = auth.changes.listen((_) => notifyListeners());
  }

  late final StreamSubscription<AuthSession?> _subscription;

  /// تغيّر غير الجلسة (أنواع الدراسة المفعّلة) يستدعي إعادة حساب التوجيه.
  void ping() => notifyListeners();

  @override
  void dispose() {
    unawaited(_subscription.cancel());
    super.dispose();
  }
}

/// مسارات التطبيق الثابتة.
abstract final class AppRoutes {
  static const String splash = '/splash';
  static const String login = '/login';
  static const String changePassword = '/change-password';
  static const String notifications = '/notifications';
  static const String assistant = '/assistant';

  /// «حسابي» كصفحة كاملة (يصل إليه تطبيق الإدارة من «المزيد»). مساره غير
  /// `/account` لأن تبويب «حسابي» في تطبيقي الأستاذ والوليّ يحمل ذلك المسار.
  static const String account = '/my-account';
}

FeatureFlags _allFeatures() => FeatureFlags.all;

/// يبني موجِّه تطبيق من [tabs] لكل دور يدخله.
///
/// التبويبات كلها تُسجَّل مساراتٍ، ويُخفى ما لا يملك المستخدم صلاحيته من
/// التنقل ويُمنع الوصول إليه برابط مباشر. وكذلك ما يرتبط بنوع دراسة عطّلته المدرسة ([features]).
GoRouter buildAppRouter({
  required AppRuntime runtime,
  required List<AppTab> tabs,
  required Listenable refresh,
  List<AppPage> pages = const [],
  FeatureFlags Function() features = _allFeatures,
}) {
  final auth = runtime.auth;
  assert(tabs.isNotEmpty, 'تطبيق بلا تبويبات');
  assert(
    tabs.where((t) => t.onlyWhenOff == null).length <= ClayBottomNav.maxItems,
    'الشريط السفلي يتسع لسبعة تبويبات',
  );

  AppTab? tabAt(String location) {
    for (final tab in tabs) {
      if (location == tab.path || location.startsWith('${tab.path}/')) {
        return tab;
      }
    }
    return null;
  }

  String firstTabFor(AuthSession session) {
    final flags = features();
    final tab = tabs.firstWhere(
      (t) => t.visibleTo(session.policy, flags: flags),
      orElse: () => tabs.first,
    );
    return tab.path;
  }

  String? redirect(BuildContext context, GoRouterState state) {
    final location = state.matchedLocation;
    if (location == AppRoutes.splash) return null;
    final session = auth.current;
    if (session == null) {
      return location == AppRoutes.login ? null : AppRoutes.login;
    }
    if (session.mustChangePassword) {
      return location == AppRoutes.changePassword
          ? null
          : AppRoutes.changePassword;
    }
    if (location == AppRoutes.login ||
        location == AppRoutes.changePassword ||
        location == '/') {
      return firstTabFor(session);
    }
    final flags = features();
    final tab = tabAt(location);
    if (tab != null && !tab.reachableBy(session.policy, flags: flags)) {
      return firstTabFor(session);
    }
    for (final page in pages) {
      if (page.matches(location) &&
          !page.visibleTo(session.policy, flags: flags)) {
        return firstTabFor(session);
      }
    }
    return null;
  }

  return GoRouter(
    initialLocation: AppRoutes.splash,
    refreshListenable: refresh,
    redirect: redirect,
    routes: [
      GoRoute(
        path: AppRoutes.splash,
        builder: (context, state) =>
            SplashScreen(app: runtime.app, onFinished: () => context.go('/')),
      ),
      GoRoute(path: '/', redirect: (_, _) => AppRoutes.login),
      GoRoute(
        path: AppRoutes.login,
        builder: (context, state) => LoginScreen(app: runtime.app),
      ),
      GoRoute(
        path: AppRoutes.changePassword,
        builder: (context, state) => ChangePasswordScreen(app: runtime.app),
      ),
      for (final (path, builder) in <(String, GoRouterWidgetBuilder)>[
        (AppRoutes.notifications, (_, _) => const NotificationsScreen()),
        (AppRoutes.assistant, (_, _) => const AssistantScreen()),
        (HelpRoutes.list, (_, _) => const HelpScreen()),
        (
          HelpRoutes.lessonPattern,
          (_, state) => LessonScreen(lessonId: state.pathParameters['id']!),
        ),
        (
          AppRoutes.account,
          (_, _) => Scaffold(
            appBar: ClayAppBar(title: tr('حسابي'), showBack: true),
            body: const AccountScreen(),
          ),
        ),
      ])
        GoRoute(
          path: path,
          builder: (context, state) => _PageWidth(
            max: AppPage.formWidth,
            child: builder(context, state),
          ),
        ),
      for (final page in pages)
        GoRoute(
          path: page.path,
          builder: (context, state) => _PageWidth(
            max: page.maxWidth,
            child: page.builder(context, state),
          ),
        ),
      StatefulShellRoute.indexedStack(
        builder: (context, state, shell) => ShellPage(tabs: tabs, shell: shell),
        branches: [
          for (final tab in tabs)
            StatefulShellBranch(
              routes: [
                GoRoute(
                  path: tab.path,
                  builder: (context, state) => tab.builder(context),
                ),
              ],
            ),
        ],
      ),
    ],
  );
}

/// هيكل التنقل بعد الدخول: شريط سفلي أو قائمة جانبية، وجرس الإشعارات.
class ShellPage extends ConsumerWidget {
  const ShellPage({required this.tabs, required this.shell, super.key});

  final List<AppTab> tabs;
  final StatefulNavigationShell shell;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(sessionProvider.select((s) => s.value));
    if (session == null) return const SizedBox.shrink();
    final flags = ref.watch(featureFlagsProvider);
    final wide = MediaQuery.sizeOf(context).width >= ClayBreakpoints.desktop;

    final visible = [
      for (var i = 0; i < tabs.length; i++)
        if (tabs[i].visibleTo(session.policy, flags: flags, wide: wide)) i,
    ];
    var current = visible.indexOf(shell.currentIndex);
    // تبويب مفتوح من «المزيد» لا مكان له في الشريط: يُضاء «المزيد».
    if (current < 0) {
      current = visible.lastIndexWhere((i) => tabs[i].path == '/more');
    }
    final tab = tabs[shell.currentIndex];
    final school = ref.watch(schoolNameProvider).value ?? '';
    final unread = ref.watch(unreadCountProvider).value ?? 0;
    final hasChat =
        session.role == UserRole.teacher || session.role == UserRole.parent;
    final chatUnread = hasChat
        ? ref.watch(chatUnreadCountProvider).value ?? 0
        : 0;
    final assistantOn = ref
        .watch(schoolFeatureSwitchesProvider)
        .isOn(SchoolFeatureKeys.assistant);
    final p = context.palette;

    return ClayAdaptiveScaffold(
      destinations: [
        for (final i in visible)
          _withCoachKey(tabs[i].destinationFor(flags), tabs[i].path),
      ],
      currentIndex: current < 0 ? 0 : current,
      onSelected: (index) => shell.goBranch(
        visible[index],
        initialLocation: visible[index] == shell.currentIndex,
      ),
      appBar: ClayAppBar(
        title: tab.destinationFor(flags).label,
        // الرئيسية وحدها: لا يزاحم الأيقونات في بقية التبويبات، ومكان زر الرجوع فيها فارغ.
        leading: shell.currentIndex == 0 ? const LookSwitch() : null,
        actions: [
          if (hasChat)
            IconButton(
              tooltip: chatUnread > 0
                  ? tr('المحادثات ({0} غير مقروءة)', [chatUnread])
                  : tr('المحادثات'),
              icon: Badge(
                isLabelVisible: chatUnread > 0,
                label: Text(chatUnread > 99 ? '99+' : '$chatUnread'),
                child: ClayIcon(ClayIcons.chat, color: p.text),
              ),
              onPressed: () => context.push('/chat'),
            ),
          IconButton(
            tooltip: unread > 0
                ? tr('الإشعارات ({0} غير مقروءة)', [unread])
                : tr('الإشعارات'),
            icon: Badge(
              isLabelVisible: unread > 0,
              label: Text(unread > 99 ? '99+' : '$unread'),
              child: ClayIcon(ClayIcons.notifications, color: p.text),
            ),
            onPressed: () => context.push(AppRoutes.notifications),
          ),
          if (assistantOn)
            IconButton(
              tooltip: tr('المساعد'),
              icon: ClayIcon(ClayIcons.assistant, color: p.text),
              onPressed: () => context.push(AppRoutes.assistant),
            ),
          HelpButton(tabPath: tab.path),
        ],
      ),
      sidebarHeader: Builder(
        builder: (context) => Text(
          school.isEmpty ? session.role.label : school,
          style: Theme.of(context).textTheme.titleLarge,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
      ),
      sidebarFooter: Builder(
        builder: (context) {
          final text = Theme.of(context).textTheme;
          final who = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                session.displayName,
                style: text.titleSmall,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              Text(session.role.label, style: text.bodySmall),
            ],
          );
          if (context.palette.classic) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                who,
                const SizedBox(height: ClaySpacing.sm),
                ClayButton(
                  label: tr('خروج'),
                  icon: ClayIcons.logout,
                  kind: ClayButtonKind.secondary,
                  onPressed: () => confirmSignOut(context, ref),
                ),
              ],
            );
          }
          return Row(
            children: [
              Expanded(child: who),
              IconButton(
                tooltip: tr('خروج'),
                icon: ClayIcon(ClayIcons.logout, color: context.palette.text),
                onPressed: () => confirmSignOut(context, ref),
              ),
            ],
          );
        },
      ),
      body: Column(
        children: [
          const LicenseBanner(),
          const TutorialWelcomeBanner(),
          Expanded(child: shell),
        ],
      ),
    );
  }
}

/// زر تبديل الشكل أعلى الرئيسية: ضغطة للجديد وأخرى للمعروف، والصفحة تبقى مفتوحة.
class LookSwitch extends StatelessWidget {
  const LookSwitch({super.key});

  Future<void> _switch(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      await AppLook.choose(
        AppLook.isClassic ? AppLook.modern : AppLook.classic,
      );
    } on Object {
      messenger.showSnackBar(
        SnackBar(
          content: Text(tr('تعذّر تبديل الشكل. تأكد من الإنترنت ثم أعد.')),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) => IconButton(
    key: const ValueKey('look-switch'),
    tooltip: context.palette.classic
        ? tr('جرّب الشكل الجديد')
        : tr('ارجع إلى الشكل المعروف'),
    icon: ClayIcon(Icons.palette_outlined, color: context.palette.text),
    onPressed: () => unawaited(_switch(context)),
  );
}

/// صفحة لا تمتد نماذجها وفقراتها بعرض شاشة الحاسوب: تتوسّطها بعرض مقروء ([AppPage.maxWidth]) في الشكل
/// الجديد، وفي المعروف تملأ الشاشة كما كانت.
class _PageWidth extends StatelessWidget {
  const _PageWidth({required this.max, required this.child});

  final double max;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (context.palette.classic || MediaQuery.sizeOf(context).width <= max) {
      return child;
    }
    return ColoredBox(
      color: context.palette.background,
      child: Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: max),
          child: child,
        ),
      ),
    );
  }
}

/// وجهة الشريط بمفتاح تشير إليه الجولة التعليمية (`nav:/groups`).
ClayDestination _withCoachKey(ClayDestination d, String path) =>
    ClayDestination(
      label: d.label,
      icon: d.icon,
      badge: d.badge,
      coachId: 'nav:$path',
    );

/// صفحة تبويب لم تُبنَ شاشتها بعد: تُستبدل في مراحل الخطة اللاحقة.
class TabPlaceholder extends StatelessWidget {
  const TabPlaceholder({required this.title, super.key});

  final String title;

  @override
  Widget build(BuildContext context) => ClayEmptyView(
    title: title,
    message: tr('تُبنى هذه الشاشة في مرحلة لاحقة من الخطة'),
    icon: Icons.construction_outlined,
  );
}

/// جذر أي من التطبيقات الثلاثة.
///
/// يُركَّب داخل `ProviderScope` يمرِّر [runtimeProvider]. وللمستخدم الخروج
/// من أي شاشة: خروجه يعيده إلى الدخول عبر إعادة توجيه الموجِّه.
class SchoolApp extends ConsumerStatefulWidget {
  const SchoolApp({
    required this.tabs,
    this.pages = const [],
    this.appOverlay,
    super.key,
  });

  final List<AppTab> tabs;

  /// صفحات بملء الشاشة خارج التبويبات.
  final List<AppPage> pages;

  /// طبقة خاصة بالتطبيق فوق كل الصفحات والنوافذ (بطاقة المسح في تطبيق الإدارة). لا تمنع
  /// اللمس خارج ما ترسمه.
  final Widget? appOverlay;

  @override
  ConsumerState<SchoolApp> createState() => _SchoolAppState();
}

class _SchoolAppState extends ConsumerState<SchoolApp> {
  late final AppRuntime _runtime = ref.read(runtimeProvider);
  late final _AuthRefresh _refresh = _AuthRefresh(_runtime.auth);
  late final GoRouter _router = buildAppRouter(
    runtime: _runtime,
    tabs: widget.tabs,
    refresh: _refresh,
    pages: widget.pages,
    features: () => ref.read(featureFlagsProvider),
  );

  @override
  void dispose() {
    _router.dispose();
    _refresh.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // مهام الخلفية (التغييب التلقائي) تعيش ما دام التطبيق مفتوحاً.
    ref.watch(sessionCloserProvider);
    // تفعيل نوع دراسة أو تعطيله يبدّل التبويبات ويمنع صفحاته فوراً.
    ref.listen(featureFlagsProvider, (_, _) => _refresh.ping());
    ref.watch(attendanceWorkbookSyncProvider);
    ref.read(pushNavigationHandlerProvider).value = _router.go;
    ref.watch(pushNotificationsProvider);
    // يبدأ فحص النسخ الجديدة وتنزيلها في الخلفية ما دام التطبيق مفتوحاً (معطَّل في بناء التطوير).
    ref.watch(updateControllerProvider);
    // بطاقة التحديث فوق كل شيء، من شاشة الدخول إلى الصفحات المفتوحة. وفي نسخة الويب يتحدّث التطبيق وحده
    // (عامل الخدمة)، فتحل محلها بطاقة التثبيت على الشاشة الرئيسية.
    final layers = <Widget>[
      if (!kIsWeb) const UpdateOverlay(),
      // فوق المتصفّح (Navigator)، فيُعطى الموجّه ليعرف الصفحة المفتوحة.
      if (widget.appOverlay != null)
        InheritedGoRouter(goRouter: _router, child: widget.appOverlay!),
      CoachMarkLayer(router: _router),
    ];
    return ClayApp(
      app: _runtime.app,
      routerConfig: _router,
      overlay: layers.isEmpty
          ? null
          : layers.length == 1
          ? layers.single
          : LayoutBuilder(
              // نافذة عائمة صغيرة (مرشد إذن الرسائل): لا بطاقة فوق ما تعرضه.
              builder: (context, box) => box.biggest.shortestSide < 240
                  ? const SizedBox.shrink()
                  : Stack(fit: StackFit.expand, children: layers),
            ),
      footer: kIsWeb ? const PwaInstallOverlay() : null,
    );
  }
}
