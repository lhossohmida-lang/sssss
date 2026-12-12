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
    this.labelWhenOn,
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

  /// نوع الدراسة الذي يرتبط به التبويب؛ يختفي (ويُمنع مساره) إن عطّلته المدرسة.
  final SchoolFeature? feature;

  /// يظهر في الشريط فقط إن كانت هذه الميزة معطّلة (الشريط يتسع لخمسة)، ويبقى مساره مفتوحاً
  /// من «المزيد» حين لا يظهر.
  final SchoolFeature? onlyWhenOff;

  /// اسم آخر للتبويب حين تكون ميزة مفعّلة (مثل «أفواجي» ← «أفواج الدعم» إن وُجدت الأقسام).
  final ({SchoolFeature feature, String label})? labelWhenOn;

  /// وجهة التبويب بالاسم الذي يناسب ميزات المدرسة.
  ClayDestination destinationFor(FeatureFlags flags) {
    final alt = labelWhenOn;
    if (alt == null || !flags.has(alt.feature)) return destination;
    return ClayDestination(
      label: alt.label,
      icon: destination.icon,
      selectedIcon: destination.selectedIcon,
      badge: destination.badge,
    );
  }

  /// هل يصل المستخدم إلى مسار التبويب (ظهر في الشريط أم لا)؟
  bool reachableBy(
    AccessPolicy policy, {
    FeatureFlags flags = FeatureFlags.all,
  }) {
    final allowed = roles;
    if (allowed != null && !allowed.contains(policy.role)) return false;
    if (!flags.has(feature)) return false;
    final module = requires;
    return module == null || policy.canAnyOf(module);
  }

  /// هل يظهر التبويب في الشريط لهذا المستخدم؟
  bool visibleTo(AccessPolicy policy, {FeatureFlags flags = FeatureFlags.all}) {
    final off = onlyWhenOff;
    if (off != null && flags.has(off)) return false;
    return reachableBy(policy, flags: flags);
  }
}
