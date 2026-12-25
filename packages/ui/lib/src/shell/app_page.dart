import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';
import 'package:school_core/school_core.dart';

/// صفحة بملء الشاشة خارج التبويبات (الإعدادات، تفاصيل تلميذ...). يُمنع
/// الوصول إليها، حتى برابط مباشر، إن لم يملك المستخدم صلاحية [requires].
class AppPage {
  const AppPage({
    required this.path,
    required this.builder,
    this.requires,
    this.action,
    this.anyActions,
    this.requiredPermissions = const {},
    this.anyPermissions,
    this.ownerOnly = false,
    this.feature,
    this.maxWidth = formWidth,
  });

  /// مسار الصفحة، ويقبل معاملات مثل `/students/:id`.
  final String path;
  final Widget Function(BuildContext context, GoRouterState state) builder;

  /// الوحدة التي يشترط فيها فعلاً واحداً على الأقل؛ دونها لأي مستخدم.
  final PermissionModule? requires;

  /// الفعل المشترط على [requires] بالتحديد (مثل «إضافة» لصفحة التسجيل)؛
  /// دونه يكفي أي فعل.
  final PermissionAction? action;

  /// أحد هذه الأفعال يكفي للوصول إلى الصفحة.
  final Set<PermissionAction>? anyActions;

  /// صلاحيات إضافية مطلوبة مع [requires] عند جمع الصفحة لعدة وحدات حساسة.
  final Map<PermissionModule, PermissionAction> requiredPermissions;

  /// أحد هذه الأذونات يكفي لفتح صفحة تعرض أقساماً بحسب كل إذن.
  final Map<PermissionModule, PermissionAction>? anyPermissions;

  /// يقصر الصفحة على صاحب المدرسة حتى لو منح العامل صلاحية الوحدة.
  final bool ownerOnly;

  /// نوع الدراسة الذي ترتبط به الصفحة؛ تُمنع إن عطّلته المدرسة.
  final SchoolFeature? feature;

  /// أقصى عرض للصفحة على الشاشات العريضة: [formWidth] للنماذج والتفاصيل، و[listWidth] للقوائم، و[full] للجداول
  /// والشبكات.
  final double maxWidth;

  static const double formWidth = 760;
  static const double listWidth = 1120;
  static const double full = double.infinity;

  /// هل تنطبق هذه الصفحة على [location]؟ (للتحقق من الصلاحية)
  bool matches(String location) {
    final pattern = path.split('/');
    final actual = location.split('?').first.split('/');
    if (pattern.length != actual.length) return false;
    for (var i = 0; i < pattern.length; i++) {
      if (!pattern[i].startsWith(':') && pattern[i] != actual[i]) return false;
    }
    return true;
  }

  bool visibleTo(AccessPolicy policy, {FeatureFlags flags = FeatureFlags.all}) {
    if (!flags.has(feature)) return false;
    if (ownerOnly && policy.role != UserRole.owner) return false;
    if (!requiredPermissions.entries.every(
      (entry) => policy.can(entry.key, entry.value),
    )) {
      return false;
    }
    final permissionAlternatives = anyPermissions;
    if (permissionAlternatives != null &&
        !permissionAlternatives.entries.any(
          (entry) => policy.can(entry.key, entry.value),
        )) {
      return false;
    }
    final module = requires;
    if (module == null) return true;
    final alternatives = anyActions;
    if (alternatives != null) {
      return alternatives.any((action) => policy.can(module, action));
    }
    final needed = action;
    return needed == null
        ? policy.canAnyOf(module)
        : policy.can(module, needed);
  }
}
