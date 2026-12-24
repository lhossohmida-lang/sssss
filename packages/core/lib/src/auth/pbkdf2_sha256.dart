import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

/// PBKDF2-HMAC-SHA256 بمفتاح من 32 بايتاً (كتلة واحدة).
///
/// الناتج هو ناتج HMAC من حزمة `crypto` نفسه (يقارنهما الاختبار)، وأسرع منه بمرات: يُحسب أول المفتاح مرة واحدة لا في كل
/// تكرار، ولا يُنشأ كائن في كل تكرار. فيُستعمل عدد تكرارات أكبر في الزمن نفسه.
Uint8List pbkdf2Sha256(String password, Uint8List salt, int iterations) {
  var key = utf8.encode(password);
  if (key.length > 64) key = Uint8List.fromList(sha256.convert(key).bytes);

  // التكرار الأول بالحزمة: رسالته الملح ورقم الكتلة، بأي طول.
  final block = Uint8List(salt.length + 4)
    ..setRange(0, salt.length, salt)
    ..[salt.length + 3] = 1;
  final first = Uint8List.fromList(Hmac(sha256, key).convert(block).bytes);

  final words = Uint32List(64);
  final inner = _padded(key, 0x36, words);
  final outer = _padded(key, 0x5c, words);
  final view = ByteData.sublistView(first);
  final u = Uint32List(8);
  final result = Uint32List(8);
  for (var i = 0; i < 8; i++) {
    result[i] = u[i] = view.getUint32(i * 4);
  }
  final state = Uint32List(8);
  for (var i = 1; i < iterations; i++) {
    _digest(inner, u, state, words);
    _digest(outer, state, u, words);
    for (var j = 0; j < 8; j++) {
      result[j] ^= u[j];
    }
  }
  final out = ByteData(32);
  for (var i = 0; i < 8; i++) {
    out.setUint32(i * 4, result[i]);
  }
  return out.buffer.asUint8List();
}

/// حالة SHA-256 بعد كتلة المفتاح ممزوجاً بـ[pad].
Uint32List _padded(List<int> key, int pad, Uint32List words) {
  for (var i = 0; i < 16; i++) {
    var word = 0;
    for (var j = 0; j < 4; j++) {
      final at = i * 4 + j;
      word = (word << 8) | ((at < key.length ? key[at] : 0) ^ pad);
    }
    words[i] = word;
  }
  final state = Uint32List.fromList(_initial);
  _compress(state, words);
  return state;
}

/// SHA-256 لرسالة من 32 بايتاً ([message]) بعد كتلة حالتها [start]، إلى [out].
void _digest(
  Uint32List start,
  Uint32List message,
  Uint32List out,
  Uint32List words,
) {
  for (var i = 0; i < 8; i++) {
    words[i] = message[i];
    out[i] = start[i];
  }
  words[8] = 0x80000000;
  for (var i = 9; i < 15; i++) {
    words[i] = 0;
  }
  words[15] = (64 + 32) * 8;
  _compress(out, words);
}

const int _mask = 0xffffffff;

int _rotate(int x, int n) => ((x >>> n) | (x << (32 - n))) & _mask;

/// دالة الضغط في SHA-256 (FIPS 180-4) على أول 16 كلمة من [w].
void _compress(Uint32List state, Uint32List w) {
  for (var i = 16; i < 64; i++) {
    final x = w[i - 15];
    final y = w[i - 2];
    final s0 = _rotate(x, 7) ^ _rotate(x, 18) ^ (x >>> 3);
    final s1 = _rotate(y, 17) ^ _rotate(y, 19) ^ (y >>> 10);
    w[i] = (w[i - 16] + s0 + w[i - 7] + s1) & _mask;
  }
  var a = state[0], b = state[1], c = state[2], d = state[3];
  var e = state[4], f = state[5], g = state[6], h = state[7];
  for (var i = 0; i < 64; i++) {
    final s1 = _rotate(e, 6) ^ _rotate(e, 11) ^ _rotate(e, 25);
    final choice = (e & f) ^ ((e ^ _mask) & g);
    final t1 = (h + s1 + choice + _constants[i] + w[i]) & _mask;
    final s0 = _rotate(a, 2) ^ _rotate(a, 13) ^ _rotate(a, 22);
    final majority = (a & b) ^ (a & c) ^ (b & c);
    h = g;
    g = f;
    f = e;
    e = (d + t1) & _mask;
    d = c;
    c = b;
    b = a;
    a = (t1 + s0 + majority) & _mask;
  }
  state[0] = (state[0] + a) & _mask;
  state[1] = (state[1] + b) & _mask;
  state[2] = (state[2] + c) & _mask;
  state[3] = (state[3] + d) & _mask;
  state[4] = (state[4] + e) & _mask;
  state[5] = (state[5] + f) & _mask;
  state[6] = (state[6] + g) & _mask;
  state[7] = (state[7] + h) & _mask;
}

const List<int> _initial = [
  0x6a09e667,
  0xbb67ae85,
  0x3c6ef372,
  0xa54ff53a,
  0x510e527f,
  0x9b05688c,
  0x1f83d9ab,
  0x5be0cd19,
];

final Uint32List _constants = Uint32List.fromList(const [
  0x428a2f98,
  0x71374491,
  0xb5c0fbcf,
  0xe9b5dba5,
  0x3956c25b,
  0x59f111f1,
  0x923f82a4,
  0xab1c5ed5,
  0xd807aa98,
  0x12835b01,
  0x243185be,
  0x550c7dc3,
  0x72be5d74,
  0x80deb1fe,
  0x9bdc06a7,
  0xc19bf174,
  0xe49b69c1,
  0xefbe4786,
  0x0fc19dc6,
  0x240ca1cc,
  0x2de92c6f,
  0x4a7484aa,
  0x5cb0a9dc,
  0x76f988da,
  0x983e5152,
  0xa831c66d,
  0xb00327c8,
  0xbf597fc7,
  0xc6e00bf3,
  0xd5a79147,
  0x06ca6351,
  0x14292967,
  0x27b70a85,
  0x2e1b2138,
  0x4d2c6dfc,
  0x53380d13,
  0x650a7354,
  0x766a0abb,
  0x81c2c92e,
  0x92722c85,
  0xa2bfe8a1,
  0xa81a664b,
  0xc24b8b70,
  0xc76c51a3,
  0xd192e819,
  0xd6990624,
  0xf40e3585,
  0x106aa070,
  0x19a4c116,
  0x1e376c08,
  0x2748774c,
  0x34b0bcb5,
  0x391c0cb3,
  0x4ed8aa4a,
  0x5b9cca4f,
  0x682e6ff3,
  0x748f82ee,
  0x78a5636f,
  0x84c87814,
  0x8cc70208,
  0x90befffa,
  0xa4506ceb,
  0xbef9a3f7,
  0xc67178f2,
]);
