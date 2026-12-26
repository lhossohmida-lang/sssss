import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:school_core/school_core.dart' show tr;

import '../theme/clay_colors.dart';
import '../theme/clay_theme.dart';
import '../theme/clay_tokens.dart';
import 'clay_classic.dart';
import 'clay_icons.dart';
import 'clay_overlays.dart';
import 'search_text.dart';

/// تسمية الحقل فوقه ورسالة الخطأ تحته، بنفس الشكل في كل الحقول.
class _FieldFrame extends StatelessWidget {
  const _FieldFrame({
    required this.label,
    required this.error,
    required this.helper,
    required this.child,
  });

  final String? label;
  final String? error;
  final String? helper;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final p = context.palette;
    final below = error ?? helper;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (label != null)
          Padding(
            padding: EdgeInsetsDirectional.only(
              start: p.classic ? ClaySpacing.xs : 0,
              bottom: ClaySpacing.xs,
            ),
            child: Text(
              label!,
              style: text.labelMedium!.copyWith(color: p.text),
            ),
          ),
        child,
        if (below != null)
          Padding(
            padding: EdgeInsetsDirectional.only(
              start: p.classic ? ClaySpacing.xs : 0,
              top: ClaySpacing.xs,
            ),
            child: Text(
              below,
              style: text.bodySmall!.copyWith(
                color: error != null ? p.status.danger : p.textMuted,
              ),
            ),
          ),
      ],
    );
  }
}

/// حدّ الحقل: رقيق في العادة ([color] غائب)، وبلون التطبيق أو الخطأ وأسمك حين يُنتبه إليه.
OutlineInputBorder _border(Color? color, ClayPalette p, {double? width}) =>
    OutlineInputBorder(
      borderRadius: BorderRadius.circular(ClayRadius.md),
      borderSide: BorderSide(
        color: color ?? p.outlineStrong,
        width: width ?? (color == null ? 1 : 2),
      ),
    );

/// مجرى الحقل الغائر في الشكل المعروف، وحوله حدّ أحمر عند الخطأ.
Widget _classicField(
  ClayPalette p,
  Widget child, {
  required bool hasError,
}) => ClassicSurface(
  depth: ClayDepth.pressed,
  radius: ClayRadius.md,
  elevation: 3,
  child: DecoratedBox(
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(ClayRadius.md),
      border: hasError ? Border.all(color: p.status.danger, width: 1.5) : null,
    ),
    child: ConstrainedBox(
      constraints: const BoxConstraints(minHeight: ClaySpacing.minTouchTarget),
      child: child,
    ),
  ),
);

/// حقل نص. الخطأ يظهر تحته بالأحمر، وللأرقام والبريد يُفرض
/// اتجاه يسار-يمين عبر [textDirection] لتُقرأ كما تُكتب.
class ClayTextField extends StatelessWidget {
  const ClayTextField({
    this.controller,
    this.label,
    this.hint,
    this.error,
    this.helper,
    this.keyboardType,
    this.textInputAction,
    this.textDirection,
    this.obscureText = false,
    this.enabled = true,
    this.readOnly = false,
    this.autofocus = false,
    this.maxLines = 1,
    this.maxLength,
    this.inputFormatters,
    this.prefixIcon,
    this.suffix,
    this.onChanged,
    this.onSubmitted,
    this.onTap,
    this.focusNode,
    super.key,
  });

  final TextEditingController? controller;
  final String? label;
  final String? hint;

  /// رسالة الخطأ؛ وجودها يلوّن الحدّ بالأحمر.
  final String? error;

  /// نص مساعد يظهر تحت الحقل ما دام لا خطأ.
  final String? helper;
  final TextInputType? keyboardType;
  final TextInputAction? textInputAction;

  /// اتجاه النص؛ `TextDirection.ltr` للهاتف والبريد والأرقام.
  final TextDirection? textDirection;
  final bool obscureText;
  final bool enabled;
  final bool readOnly;
  final bool autofocus;
  final int maxLines;
  final int? maxLength;
  final List<TextInputFormatter>? inputFormatters;
  final IconData? prefixIcon;
  final Widget? suffix;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final VoidCallback? onTap;
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final text = Theme.of(context).textTheme;
    final hasError = error != null;
    final classic = p.classic;
    final field = TextField(
      controller: controller,
      focusNode: focusNode,
      enabled: enabled,
      readOnly: readOnly,
      autofocus: autofocus,
      obscureText: obscureText,
      maxLines: obscureText ? 1 : maxLines,
      maxLength: maxLength,
      keyboardType: keyboardType,
      textInputAction: textInputAction,
      textDirection: textDirection,
      textAlign: textDirection == TextDirection.ltr
          ? TextAlign.left
          : TextAlign.start,
      inputFormatters: inputFormatters,
      onChanged: onChanged,
      onSubmitted: onSubmitted,
      onTap: onTap,
      cursorColor: p.accent,
      style: text.bodyLarge!.copyWith(color: enabled ? p.text : p.textMuted),
      decoration: InputDecoration(
        hintText: hint,
        hintStyle: text.bodyLarge!.copyWith(color: p.textMuted),
        counterText: '',
        filled: !classic,
        fillColor: enabled ? p.surface : p.surfacePressed,
        hoverColor: Colors.transparent,
        constraints: classic
            ? null
            : const BoxConstraints(minHeight: ClaySpacing.minTouchTarget),
        border: classic ? InputBorder.none : null,
        enabledBorder: classic
            ? InputBorder.none
            : _border(hasError ? p.status.danger : null, p),
        focusedBorder: classic
            ? InputBorder.none
            : _border(hasError ? p.status.danger : p.accent, p),
        disabledBorder: classic
            ? InputBorder.none
            : _border(p.outline, p, width: 1),
        contentPadding: EdgeInsets.symmetric(
          horizontal: classic ? ClaySpacing.lg : ClaySpacing.md,
          vertical: ClaySpacing.md,
        ),
        prefixIcon: prefixIcon == null
            ? null
            : ClayIcon(prefixIcon, color: p.textMuted, size: 22),
        suffixIcon: suffix,
      ),
    );
    return _FieldFrame(
      label: label,
      error: error,
      helper: helper,
      child: classic ? _classicField(p, field, hasError: hasError) : field,
    );
  }
}

/// خيار في [ClayDropdown].
class ClayOption<T> {
  const ClayOption({required this.value, required this.label, this.subtitle});

  final T value;
  final String label;

  /// سطر ثانٍ يميّز الخيارات المتشابهة (مستوى التلميذ، هاتف الوليّ...). يُبحث فيه أيضاً.
  final String? subtitle;
}

/// قائمة اختيار بنفس شكل [ClayTextField].
///
/// الافتراضي [searchable]: تفتح بنقرة ورقة سفلية فيها خانة بحث وقائمة تُصفّى أثناء الكتابة
/// (يُبحث بالاسم وبسطره الثاني، بإهمال التشكيل وصور الألف والتاء المربوطة)، لتخدم كل خانة
/// تطلب اختيار اسم (تلميذ، أستاذ، مادة، فوج، قاعة...) مهما كثرت خياراتها. وما ليس اسماً
/// (أيام، أرقام، أنواع قليلة) يُعطَّل فيه البحث فتبقى القائمة المنسدلة العادية.
class ClayDropdown<T> extends StatelessWidget {
  const ClayDropdown({
    required this.options,
    required this.onChanged,
    this.value,
    this.label,
    this.hint,
    this.error,
    this.helper,
    this.searchable = true,
    super.key,
  });

  final List<ClayOption<T>> options;
  final T? value;
  final ValueChanged<T?>? onChanged;
  final String? label;
  final String? hint;
  final String? error;
  final String? helper;

  /// تفتح الخانة قائمة ببحث بدل القائمة المنسدلة العادية.
  final bool searchable;

  Future<void> _open(BuildContext context) async {
    final picked = await showClayBottomSheet<_Picked<T>>(
      context,
      title: label ?? hint,
      builder: (_) => _SearchPicker<T>(options: options, value: value),
    );
    if (picked != null) onChanged?.call(picked.value);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final text = Theme.of(context).textTheme;
    final hasError = error != null;
    final enabled = onChanged != null && options.isNotEmpty;
    final canSearch = searchable && enabled;
    Widget dropdown = DropdownButtonHideUnderline(
      child: DropdownButton<T>(
        isExpanded: true,
        value: options.any((o) => o.value == value) ? value : null,
        hint: hint == null
            ? null
            : Text(hint!, style: text.bodyLarge!.copyWith(color: p.textMuted)),
        icon: ClayIcon(
          Icons.keyboard_arrow_down_outlined,
          color: enabled ? p.textMuted : p.outline,
        ),
        dropdownColor: p.surface,
        borderRadius: BorderRadius.circular(ClayRadius.md),
        style: text.bodyLarge!.copyWith(color: p.text),
        onChanged: enabled ? onChanged : null,
        items: [
          for (final option in options)
            DropdownMenuItem<T>(
              value: option.value,
              child: Text(
                option.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
        ],
      ),
    );
    if (canSearch) {
      // المظهر هو مظهر القائمة المنسدلة نفسه، لكن النقر والتركيز بالمفاتيح يفتحان البحث.
      dropdown = ExcludeFocus(child: IgnorePointer(child: dropdown));
    }
    Widget field = Padding(
      padding: EdgeInsets.symmetric(
        horizontal: p.classic ? ClaySpacing.lg : ClaySpacing.md,
      ),
      child: dropdown,
    );
    if (canSearch) {
      final selected = options.where((o) => o.value == value).firstOrNull;
      field = Semantics(
        button: true,
        label: label ?? hint,
        value: selected?.label,
        onTap: () => _open(context),
        excludeSemantics: true,
        child: InkWell(
          borderRadius: BorderRadius.circular(ClayRadius.md),
          onTap: () => _open(context),
          child: field,
        ),
      );
    }
    return _FieldFrame(
      label: label,
      error: error,
      helper: helper,
      child: p.classic
          ? _classicField(p, field, hasError: hasError)
          : DecoratedBox(
              decoration: BoxDecoration(
                color: enabled ? p.surface : p.surfacePressed,
                borderRadius: BorderRadius.circular(ClayRadius.md),
                border: Border.all(
                  color: hasError
                      ? p.status.danger
                      : enabled
                      ? p.outlineStrong
                      : p.outline,
                  width: hasError ? 2 : 1,
                ),
              ),
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  minHeight: ClaySpacing.minTouchTarget,
                ),
                child: field,
              ),
            ),
    );
  }
}

/// الخيار المختار من ورقة البحث؛ يُغلَّف ليتميّز خيار قيمته `null` من إغلاق الورقة دون اختيار.
class _Picked<T> {
  const _Picked(this.value);

  final T value;
}

/// ورقة اختيار ببحث: خانة بحث وقائمة خيارات تُصفّى أثناء الكتابة.
class _SearchPicker<T> extends StatefulWidget {
  const _SearchPicker({required this.options, required this.value});

  final List<ClayOption<T>> options;
  final T? value;

  @override
  State<_SearchPicker<T>> createState() => _SearchPickerState<T>();
}

class _SearchPickerState<T> extends State<_SearchPicker<T>> {
  final _controller = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  List<ClayOption<T>> _filter(String query) => [
    for (final option in widget.options)
      if (SearchText.matches(query, [option.label, option.subtitle])) option,
  ];

  void _pick(ClayOption<T> option) =>
      Navigator.of(context).pop(_Picked<T>(option.value));

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final text = Theme.of(context).textTheme;
    final matches = _filter(_query);
    final desktop = const {
      TargetPlatform.windows,
      TargetPlatform.linux,
      TargetPlatform.macOS,
    }.contains(Theme.of(context).platform);
    final maxList = (MediaQuery.sizeOf(context).height * 0.45).clamp(
      200.0,
      480.0,
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ClayTextField(
          controller: _controller,
          hint: tr('ابحث بالاسم'),
          prefixIcon: ClayIcons.search,
          autofocus: desktop,
          textInputAction: TextInputAction.search,
          onChanged: (value) => setState(() => _query = value),
          // Enter يختار الخيار الوحيد المطابق.
          onSubmitted: (value) {
            final found = _filter(value);
            if (found.length == 1) _pick(found.single);
          },
          suffix: _query.isEmpty
              ? null
              : IconButton(
                  tooltip: tr('مسح البحث'),
                  icon: const ClayIcon(Icons.close_outlined),
                  onPressed: () {
                    _controller.clear();
                    setState(() => _query = '');
                  },
                ),
        ),
        const SizedBox(height: ClaySpacing.md),
        Flexible(
          child: matches.isEmpty
              ? Padding(
                  padding: const EdgeInsets.all(ClaySpacing.xl),
                  child: Center(
                    child: Text(
                      tr('لا نتائج مطابقة للبحث'),
                      style: text.bodyMedium!.copyWith(color: p.textMuted),
                    ),
                  ),
                )
              : ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: maxList),
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: matches.length,
                    itemBuilder: (context, i) {
                      final option = matches[i];
                      final selected = option.value == widget.value;
                      return Semantics(
                        button: true,
                        selected: selected,
                        child: InkWell(
                          borderRadius: BorderRadius.circular(ClayRadius.md),
                          onTap: () => _pick(option),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: ClaySpacing.md,
                              vertical: ClaySpacing.sm,
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        option.label,
                                        style: text.bodyLarge!.copyWith(
                                          color: selected ? p.accent : p.text,
                                          fontWeight: selected
                                              ? FontWeight.w700
                                              : null,
                                        ),
                                      ),
                                      if (option.subtitle != null)
                                        Text(
                                          option.subtitle!,
                                          style: text.bodySmall!.copyWith(
                                            color: p.textMuted,
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                                if (selected)
                                  ClayIcon(
                                    Icons.check_outlined,
                                    color: p.accent,
                                  ),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
        ),
      ],
    );
  }
}
