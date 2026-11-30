import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'qr_scanning.dart';

/// الحرف الذي يكتبه المفتاح الفعلي [key] في لوحة مفاتيح إنجليزية (US)، أياً كانت لغة الإدخال المضبوطة
/// في النظام. قارئ USB يرسل **أرقام مفاتيح** على أنه لوحة إنجليزية؛ فإن كانت لغة النظام عربية أو
/// فرنسية ترجمها النظام إلى حروف أخرى (على الفرنسية يصير `1234567890` هكذا `&é"'(-è_çà`، وتبدّل A وQ
/// وZ وW)، فنقرأ المفتاح نفسه لا الحرف المترجَم. [shift] إن كان Shift مضغوطاً، و[capsLock] إن كان
/// Caps Lock مفعَّلاً (يقلب حالة الأحرف وحدها). يعيد `null` لمفتاح لا حرف له.
String? usKeyboardCharacter(
  PhysicalKeyboardKey key, {
  bool shift = false,
  bool capsLock = false,
}) {
  final letter = _usLetters[key];
  if (letter != null) return shift != capsLock ? letter.toUpperCase() : letter;
  final pair = _usSymbols[key];
  if (pair == null) return null;
  return shift ? pair.$2 : pair.$1;
}

final Map<PhysicalKeyboardKey, String> _usLetters = {
  PhysicalKeyboardKey.keyA: 'a',
  PhysicalKeyboardKey.keyB: 'b',
  PhysicalKeyboardKey.keyC: 'c',
  PhysicalKeyboardKey.keyD: 'd',
  PhysicalKeyboardKey.keyE: 'e',
  PhysicalKeyboardKey.keyF: 'f',
  PhysicalKeyboardKey.keyG: 'g',
  PhysicalKeyboardKey.keyH: 'h',
  PhysicalKeyboardKey.keyI: 'i',
  PhysicalKeyboardKey.keyJ: 'j',
  PhysicalKeyboardKey.keyK: 'k',
  PhysicalKeyboardKey.keyL: 'l',
  PhysicalKeyboardKey.keyM: 'm',
  PhysicalKeyboardKey.keyN: 'n',
  PhysicalKeyboardKey.keyO: 'o',
  PhysicalKeyboardKey.keyP: 'p',
  PhysicalKeyboardKey.keyQ: 'q',
  PhysicalKeyboardKey.keyR: 'r',
  PhysicalKeyboardKey.keyS: 's',
  PhysicalKeyboardKey.keyT: 't',
  PhysicalKeyboardKey.keyU: 'u',
  PhysicalKeyboardKey.keyV: 'v',
  PhysicalKeyboardKey.keyW: 'w',
  PhysicalKeyboardKey.keyX: 'x',
  PhysicalKeyboardKey.keyY: 'y',
  PhysicalKeyboardKey.keyZ: 'z',
};

/// المفتاح ← (حرفه دون Shift، حرفه مع Shift) في اللوحة الإنجليزية.
final Map<PhysicalKeyboardKey, (String, String)> _usSymbols = {
  PhysicalKeyboardKey.digit1: ('1', '!'),
  PhysicalKeyboardKey.digit2: ('2', '@'),
  PhysicalKeyboardKey.digit3: ('3', '#'),
  PhysicalKeyboardKey.digit4: ('4', r'$'),
  PhysicalKeyboardKey.digit5: ('5', '%'),
  PhysicalKeyboardKey.digit6: ('6', '^'),
  PhysicalKeyboardKey.digit7: ('7', '&'),
  PhysicalKeyboardKey.digit8: ('8', '*'),
  PhysicalKeyboardKey.digit9: ('9', '('),
  PhysicalKeyboardKey.digit0: ('0', ')'),
  PhysicalKeyboardKey.minus: ('-', '_'),
  PhysicalKeyboardKey.equal: ('=', '+'),
  PhysicalKeyboardKey.bracketLeft: ('[', '{'),
  PhysicalKeyboardKey.bracketRight: (']', '}'),
  PhysicalKeyboardKey.backslash: (r'', '|'),
  PhysicalKeyboardKey.semicolon: (';', ':'),
  PhysicalKeyboardKey.quote: ("'", '"'),
  PhysicalKeyboardKey.backquote: ('`', '~'),
  PhysicalKeyboardKey.comma: (',', '<'),
  PhysicalKeyboardKey.period: ('.', '>'),
  PhysicalKeyboardKey.slash: ('/', '?'),
  PhysicalKeyboardKey.numpad0: ('0', '0'),
  PhysicalKeyboardKey.numpad1: ('1', '1'),
  PhysicalKeyboardKey.numpad2: ('2', '2'),
  PhysicalKeyboardKey.numpad3: ('3', '3'),
  PhysicalKeyboardKey.numpad4: ('4', '4'),
  PhysicalKeyboardKey.numpad5: ('5', '5'),
  PhysicalKeyboardKey.numpad6: ('6', '6'),
  PhysicalKeyboardKey.numpad7: ('7', '7'),
  PhysicalKeyboardKey.numpad8: ('8', '8'),
  PhysicalKeyboardKey.numpad9: ('9', '9'),
  PhysicalKeyboardKey.numpadSubtract: ('-', '-'),
  PhysicalKeyboardKey.numpadDecimal: ('.', '.'),
};

/// قارئ رموز USB أو Bluetooth: يعمل كلوحة مفاتيح تكتب الرمز بسرعة ثم Enter.
///
/// يستمع لأحداث لوحة المفاتيح العامة، فيعمل أياً كان العنصر المركَّز. تُفرَّق كتابة القارئ عن كتابة
/// الإنسان بالسرعة: يُقبل رمزاً ما بلغ [minLength] حرفاً، ولم يزد فاصل بين حرفين فيه على [maxGap]،
/// ولم يزد متوسط فواصله على [maxAverageGap] (القارئ يكتب حرفاً كل بضعة أجزاء من الثانية، والإنسان
/// أبطأ بكثير). فاصل أكبر من [maxGap] يبدأ رمزاً جديداً. الـ Enter (أو Tab) الذي يُتمّ رمزاً صالحاً
/// يُستهلك فلا ينشّط زراً مركَّزاً ولا يرسل نموذجاً. والقارئ الذي لا يرسل Enter يُقبل رمزه بعد
/// [maxGap] من آخر حرف.
///
/// مع [guardFocusedField] لا تبقى أحرف الرمز في الحقل الذي فيه المؤشر: كل حرف يصل بعد سابقه بأقل
/// من [burstGap] يُستهلك فلا يكتبه النظام، والحرف الأول (الذي لا يُعرف عنده أنه رمز) يُمحى حين
/// يكتمل الرمز بإعادة الحقل إلى ما كان عليه قبله. وإن تبيّن أن الأحرف المستهلكة كتابةُ إنسان سريعة
/// لم تكتمل رمزاً، أُعيدت إلى الحقل في موضعها وبترتيبها.
///
/// تُقرأ **المفاتيح الفعلية كأنها لوحة إنجليزية** ([usKeyboardCharacter]) لا الحروف التي يترجمها
/// النظام، فيُقرأ الرمز كما هو ولو كانت لغة الإدخال عربية أو فرنسية.
class KeyboardWedgeSource implements QrCodeSource {
  KeyboardWedgeSource({
    this.maxGap = const Duration(milliseconds: 120),
    this.minLength = 6,
    this.maxAverageGap = const Duration(milliseconds: 60),
    this.burstGap = const Duration(milliseconds: 40),
    this.guardFocusedField = false,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final Duration maxGap;
  final int minLength;
  final Duration maxAverageGap;
  final Duration burstGap;
  final bool guardFocusedField;
  final DateTime Function() _clock;

  final StreamController<String> _controller =
      StreamController<String>.broadcast();
  final StringBuffer _buffer = StringBuffer();

  /// الأحرف المستهلكة كما كان النظام سيكتبها (تُعاد إلى الحقل إن لم تكن رمزاً).
  final StringBuffer _held = StringBuffer();
  DateTime? _lastKey;
  DateTime? _lastChar;
  Duration _gapTotal = Duration.zero;
  int _gapCount = 0;
  FocusedTextSnapshot? _snapshot;
  Timer? _settle;
  bool _listening = false;

  @override
  Stream<String> get codes => _controller.stream;

  /// لا معاينة للقارئ.
  @override
  Widget buildPreview(BuildContext context) => const SizedBox.shrink();

  @override
  Future<void> start() async {
    if (_listening) return;
    _listening = true;
    HardwareKeyboard.instance.addHandler(_onKey);
  }

  @override
  Future<void> dispose() async {
    if (_listening) HardwareKeyboard.instance.removeHandler(_onKey);
    _listening = false;
    _settle?.cancel();
    _settle = null;
    await _controller.close();
  }

  static final Set<LogicalKeyboardKey> _terminators = {
    LogicalKeyboardKey.enter,
    LogicalKeyboardKey.numpadEnter,
    LogicalKeyboardKey.tab,
  };

  static final Set<LogicalKeyboardKey> _modifiers = {
    LogicalKeyboardKey.shiftLeft,
    LogicalKeyboardKey.shiftRight,
    LogicalKeyboardKey.capsLock,
    LogicalKeyboardKey.altRight,
  };

  bool _onKey(KeyEvent event) {
    if (event is! KeyDownEvent) return false;
    final now = _clock();
    final last = _lastKey;
    if (last != null && now.difference(last) > maxGap) _reset(release: true);
    _lastKey = now;

    final key = event.logicalKey;
    if (_terminators.contains(key)) {
      if (_completes()) {
        _emit();
        return true;
      }
      _reset(release: true);
      return false;
    }
    final character = _characterOf(event);
    if (character == null) {
      // Shift يرافق أحرف القارئ الكبيرة؛ غيره (حذف، أسهم...) يُنهي ما تجمّع.
      if (!_modifiers.contains(key)) _reset(release: true);
      return false;
    }
    final previous = _lastChar;
    if (previous == null) {
      _snapshot = guardFocusedField ? FocusedTextSnapshot.capture() : null;
    } else {
      _gapTotal += now.difference(previous);
      _gapCount++;
    }
    _lastChar = now;
    _buffer.write(character);
    _armSettle();
    final fast = previous != null && now.difference(previous) <= burstGap;
    if (guardFocusedField && fast) {
      _held.write(event.character ?? '');
      return true;
    }
    // حرف بطيء بعد أحرف مستهلكة: تُعاد تلك أولاً فيبقى الترتيب.
    _releaseHeld();
    return false;
  }

  String? _characterOf(KeyEvent event) {
    final keyboard = HardwareKeyboard.instance;
    var character = usKeyboardCharacter(
      event.physicalKey,
      shift: keyboard.isShiftPressed,
      capsLock: keyboard.lockModesEnabled.contains(KeyboardLockMode.capsLock),
    );
    // مفتاح خارج الجدول: يُؤخذ حرفه إن كان ASCII (لا عربياً ولا مترجَماً إلى لغة أخرى).
    final typed = event.character;
    if (character == null &&
        typed != null &&
        typed.length == 1 &&
        typed.codeUnitAt(0) < 127) {
      character = typed;
    }
    if (character == null || character.isEmpty) return null;
    return character.codeUnitAt(0) > 32 ? character : null;
  }

  /// هل ما تجمّع رمز قارئ؟ طول كافٍ ومتوسط فواصل لا يقدر عليه إنسان.
  bool _completes() {
    if (_buffer.toString().trim().length < minLength || _gapCount == 0) {
      return false;
    }
    final average = _gapTotal ~/ _gapCount;
    return average <= maxAverageGap;
  }

  void _emit() {
    final code = _buffer.toString().trim();
    final snapshot = _snapshot;
    _held.clear();
    _reset(release: false);
    // الحرف الأول كتبه النظام في الحقل قبل أن يُعرف أنه رمز: يعود الحقل إلى ما كان عليه.
    snapshot?.restore();
    _controller.add(code);
  }

  void _armSettle() {
    _settle?.cancel();
    _settle = Timer(maxGap, () {
      _settle = null;
      if (_completes()) {
        _emit();
      } else {
        _reset(release: true);
      }
    });
  }

  void _releaseHeld() {
    if (_held.isEmpty) return;
    final text = _held.toString();
    _held.clear();
    if (text.isNotEmpty) FocusedTextSnapshot.insertIntoFocused(text);
  }

  void _reset({required bool release}) {
    if (release) _releaseHeld();
    _held.clear();
    _buffer.clear();
    _lastChar = null;
    _gapTotal = Duration.zero;
    _gapCount = 0;
    _snapshot = null;
    _settle?.cancel();
    _settle = null;
  }
}

/// الحقل النصي المركَّز وقيمته لحظة بدء الكتابة، لإعادته إليها بعد رمز ممسوح.
class FocusedTextSnapshot {
  FocusedTextSnapshot._(this._field, this.value);

  final EditableTextState _field;

  /// النص والتحديد قبل أول حرف.
  final TextEditingValue value;

  /// الحقل الذي فيه المؤشر الآن، إن كان حقلاً نصياً.
  static EditableTextState? focusedField() {
    final context = FocusManager.instance.primaryFocus?.context;
    if (context == null || !context.mounted) return null;
    if (context is StatefulElement && context.state is EditableTextState) {
      return context.state as EditableTextState;
    }
    return context.findAncestorStateOfType<EditableTextState>();
  }

  static FocusedTextSnapshot? capture() {
    final field = focusedField();
    if (field == null) return null;
    return FocusedTextSnapshot._(field, field.textEditingValue);
  }

  /// يعيد الحقل إلى قيمته المحفوظة (ويُبلغ `onChanged` إن تغيّر نصه).
  void restore() {
    if (!_field.mounted || _field.textEditingValue == value) return;
    _field.userUpdateTextEditingValue(value, SelectionChangedCause.keyboard);
  }

  /// يكتب [text] في الحقل المركَّز مكان التحديد، كما لو كتبه المستخدم.
  static void insertIntoFocused(String text) {
    final field = focusedField();
    if (field == null || field.widget.readOnly) return;
    final current = field.textEditingValue;
    final selection = current.selection.isValid
        ? current.selection
        : TextSelection.collapsed(offset: current.text.length);
    field.userUpdateTextEditingValue(
      current.replaced(selection, text),
      SelectionChangedCause.keyboard,
    );
  }
}

/// مصنع قارئ USB؛ الافتراضي لوحة المفاتيح الفعلية مع حماية الحقل المركَّز، وتبدّله الاختبارات.
final Provider<QrCodeSource Function()> usbReaderFactoryProvider =
    Provider<QrCodeSource Function()>(
      (ref) =>
          () => KeyboardWedgeSource(guardFocusedField: true),
    );
