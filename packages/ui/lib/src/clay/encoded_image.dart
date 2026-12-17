import 'dart:collection';
import 'dart:convert';

import 'package:flutter/widgets.dart';

/// صورة محفوظة في القاعدة نصاً (base64)، كصور النشاطات والفعاليات.
///
/// `Image.memory(base64Decode(…))` داخل `build` يفك النص في كل إعادة رسم، وينشئ بايتات جديدة فلا
/// يتعرّف عليها مخزن الصور في Flutter (مفتاحه هوية البايتات)، فتُفك الصورة نفسها من جديد مع كل إعادة
/// رسم للشاشة. هنا يُفك النص مرة واحدة ويُعاد المزوّد نفسه ما دام النص لم يتغير، فيبقى في المخزن.
///
/// [width] بالبكسل الفعلي للشاشة: الصورة تُفك بهذا العرض بدل حجمها الكامل (صورة مصغّرة في قائمة لا
/// تحتاج 1080 بكسلاً في الذاكرة). يعيد `null` إن كان النص تالفاً.
ImageProvider? encodedImage(String data, {int? width}) {
  final MemoryImage base;
  final cached = _cache.remove(data);
  if (cached != null) {
    base = cached;
  } else {
    try {
      base = MemoryImage(base64Decode(data));
    } on FormatException {
      return null;
    }
  }
  _cache[data] = base;
  while (_cache.length > _cacheSize) {
    _cache.remove(_cache.keys.first);
  }
  return ResizeImage.resizeIfNeeded(width, null, base);
}

/// عرض الصورة بالبكسل الفعلي لعرض [logical] على هذه الشاشة.
int imagePixels(BuildContext context, double logical) =>
    (logical * MediaQuery.devicePixelRatioOf(context)).ceil();

/// آخر الصور المفكوكة (الأحدث استعمالاً في الآخر).
final LinkedHashMap<String, MemoryImage> _cache = LinkedHashMap();
const int _cacheSize = 64;
