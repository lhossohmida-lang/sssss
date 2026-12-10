import 'package:flutter/widgets.dart';
import 'package:school_core/school_core.dart';

import '../clay/clay_navigation.dart';

/// تبويب في هيكل التنقل: وجهته وصفحته والصلاحية التي يشترطها.
class AppTab {
  const AppTab({
    required this.path,
    required this.destination,
    required this.builder,
    this.requires,
    this.roles,
    this.feature,
    this.onlyWhenOff,
  });

  /// مسار التبويب، مثل `/students`.
  final String path;
  final ClayDestination destination;
  final WidgetBuilder builder;

  /// الوحدة التي يجب أن يملك المستخدم فعلاً فيها على الأقل؛ دونها يظهر
  /// التبويب لكل من يدخل التطبيق.
  final PermissionModule? requires;

  /// الأدوار المسموح لها؛ `null` لكل الأدوار التي تدخل التطبيق.
  final Set<UserRole>? roles;

  /// الميزة التي يتبعها التبويب؛ يختفي إن عُطِّلت من الإعدادات.
  final SchoolFeature? feature;

  /// يظهر التبويب **فقط** حين تكون هذه الميزة معطَّلة (حدّ الشريط السفلي خمس وجهات: تبويب «الأقسام» يحل محل
  /// «أفواج الدعم» إذا لم تكن الأفواج مفعّلة، وإلا دخل المستخدم الأقسام من «المزيد»).
  final SchoolFeature? onlyWhenOff;

  /// هل يظهر التبويب لهذا المستخدم؟ [flags] الميزات المفعّلة (الافتراضي كلها).
  bool visibleTo(
    AccessPolicy policy, {
    FeatureFlags flags = FeatureFlags.all,
  }) {
    final allowed = roles;
    if (allowed != null && !allowed.contains(policy.role)) return false;
    if (!flags.has(feature)) return false;
    final off = onlyWhenOff;
    if (off != null && flags.has(off)) return false;
    final module = requires;
    return module == null || policy.canAnyOf(module);
  }
}
