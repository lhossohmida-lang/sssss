import 'package:flutter/material.dart';
import 'package:school_core/school_core.dart';

import '../clay/clay_container.dart';
import '../theme/clay_theme.dart';
import '../theme/clay_tokens.dart';
import 'language_choice.dart';

/// هيكل شاشات الدخول: بطاقة في الوسط في الشكل المعروف؛ وفي الجديد رأس بحبر التطبيق فيه العنوان وتحته الخانات،
/// وعلى الشاشة العريضة الحبر بجانب النموذج.
class AuthScaffold extends StatelessWidget {
  const AuthScaffold({
    required this.app,
    required this.title,
    required this.children,
    this.subtitle,
    super.key,
  });

  final AppIdentity app;
  final String title;
  final String? subtitle;
  final List<Widget> children;

  /// يفتح واجهة المطوّر بضغطة مطوّلة على اسم التطبيق (يضبطه تطبيق الإدارة في `main`).
  static void Function(BuildContext context)? developerEntry;

  /// من هذا العرض يصير الحبر بجانب النموذج.
  static const double _wideFrom = 840;

  /// اسم التطبيق، وضغطته المطوّلة تفتح [developerEntry].
  Widget _name({required Widget child}) {
    final entry = developerEntry;
    return entry == null
        ? child
        : Builder(
            builder: (context) => GestureDetector(
              onLongPress: () => entry(context),
              child: child,
            ),
          );
  }

  /// بطاقة واحدة في الوسط بعرض مريح للحاسوب: الشكل المعروف.
  Widget _classic(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final p = context.palette;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(ClaySpacing.xl),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: ClayContainer(
                radius: ClayRadius.xl,
                padding: const EdgeInsets.all(ClaySpacing.xl),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _name(
                      child: Text(
                        tr(app.displayName),
                        textAlign: TextAlign.center,
                        style: text.bodyMedium!.copyWith(color: p.accent),
                      ),
                    ),
                    const SizedBox(height: ClaySpacing.xs),
                    Semantics(
                      header: true,
                      child: Text(
                        title,
                        textAlign: TextAlign.center,
                        style: text.headlineMedium,
                      ),
                    ),
                    if (subtitle != null) ...[
                      const SizedBox(height: ClaySpacing.sm),
                      Text(
                        subtitle!,
                        textAlign: TextAlign.center,
                        style: text.bodyMedium!.copyWith(color: p.textMuted),
                      ),
                    ],
                    const SizedBox(height: ClaySpacing.xl),
                    ...children,
                    const SizedBox(height: ClaySpacing.lg),
                    const LanguageChoice(center: true),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _header(BuildContext context, {required bool wide}) {
    return ClayInk(
      child: Builder(
        builder: (context) {
          final text = Theme.of(context).textTheme;
          final p = context.palette;
          return SafeArea(
            bottom: wide,
            child: Padding(
              padding: EdgeInsets.all(wide ? ClaySpacing.xxl : ClaySpacing.xl),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: wide ? MainAxisSize.max : MainAxisSize.min,
                children: [
                  _name(
                    child: Text(tr(app.displayName), style: text.titleMedium),
                  ),
                  if (wide)
                    const Spacer()
                  else
                    const SizedBox(height: ClaySpacing.xl),
                  // علامة المكان الحالي نفسها التي في قوائم التطبيق.
                  SizedBox(
                    width: 32,
                    height: 4,
                    child: ColoredBox(color: p.marker),
                  ),
                  const SizedBox(height: ClaySpacing.md),
                  Semantics(
                    header: true,
                    child: Text(title, style: text.displaySmall),
                  ),
                  if (subtitle != null) ...[
                    const SizedBox(height: ClaySpacing.sm),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 460),
                      child: Text(
                        subtitle!,
                        style: text.bodyMedium!.copyWith(color: p.textMuted),
                      ),
                    ),
                  ],
                  if (wide) const Spacer(flex: 2),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) =>
      context.palette.classic ? _classic(context) : _modern();

  Widget _modern() => Scaffold(
    body: LayoutBuilder(
      builder: (context, box) {
        final wide = box.maxWidth >= _wideFrom;
        final form = Padding(
          padding: const EdgeInsets.all(ClaySpacing.xl),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ...children,
                const SizedBox(height: ClaySpacing.lg),
                const LanguageChoice(center: true),
              ],
            ),
          ),
        );
        if (wide) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(flex: 2, child: _header(context, wide: true)),
              Expanded(
                flex: 3,
                child: SafeArea(
                  child: Center(child: SingleChildScrollView(child: form)),
                ),
              ),
            ],
          );
        }
        return SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _header(context, wide: false),
              SafeArea(top: false, child: Center(child: form)),
            ],
          ),
        );
      },
    ),
  );
}

/// رسالة خطأ عامة فوق الزر (خطأ الخادم أو الشبكة).
class FormErrorText extends StatelessWidget {
  const FormErrorText(this.message, {super.key});

  final String message;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.only(bottom: ClaySpacing.md),
      child: Semantics(
        liveRegion: true,
        child: Text(
          message,
          textAlign: p.classic ? TextAlign.center : null,
          style: Theme.of(context).textTheme.bodyMedium!
              .copyWith(color: p.status.danger),
        ),
      ),
    );
  }
}
