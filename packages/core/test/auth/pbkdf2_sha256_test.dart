import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:school_core/src/auth/password_hasher.dart';
import 'package:school_core/src/auth/pbkdf2_sha256.dart';

/// التعريف كما في RFC 8018 حرفياً، بـHMAC من حزمة `crypto`: المرجع الذي تُقارَن به النسخة السريعة.
Uint8List reference(String password, Uint8List salt, int iterations) {
  final hmac = Hmac(sha256, utf8.encode(password));
  var u = hmac.convert([...salt, 0, 0, 0, 1]).bytes;
  final result = Uint8List.fromList(u);
  for (var i = 1; i < iterations; i++) {
    u = hmac.convert(u).bytes;
    for (var j = 0; j < 32; j++) {
      result[j] ^= u[j];
    }
  }
  return result;
}

String hex(List<int> bytes) =>
    bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

void main() {
  test('متجهات معروفة لـPBKDF2-HMAC-SHA256', () {
    final salt = Uint8List.fromList('salt'.codeUnits);
    expect(
      hex(pbkdf2Sha256('password', salt, 1)),
      '120fb6cffcf8b32c43e7225256c4f837a86548c92ccc35480805987cb70be17b',
    );
    expect(
      hex(pbkdf2Sha256('password', salt, 2)),
      'ae4d0c95af6b46d32d0adff928f06dd02a303f8ef3c251dfd6e2d85a95474c43',
    );
    expect(
      hex(pbkdf2Sha256('password', salt, 4096)),
      'c5e478d59288c841aa530db6845c4c8d962893a001ce4e11a4963873aa98134a',
    );
  });

  test('تساوي المرجع لكل طول كلمة وملح وعدد تكرارات', () {
    final random = Random(7);
    for (var i = 0; i < 300; i++) {
      final password = String.fromCharCodes([
        for (var c = random.nextInt(90); c > 0; c--)
          random.nextBool()
              ? 0x20 + random.nextInt(95)
              : 0x621 + random.nextInt(40),
      ]);
      final salt = Uint8List.fromList([
        for (var c = random.nextInt(100); c > 0; c--) random.nextInt(256),
      ]);
      final iterations = 1 + random.nextInt(40);
      expect(
        pbkdf2Sha256(password, salt, iterations),
        reference(password, salt, iterations),
        reason:
            'كلمة من ${utf8.encode(password).length} بايت، $iterations تكراراً',
      );
    }
  });

  test(
    'كلمة حُفظت بعدد التكرارات القديم تبقى صالحة، والجديدة بالعدد الجديد',
    () async {
      final salt = Uint8List.fromList(List.generate(16, (i) => i * 3));
      final saved = PasswordDigest(
        salt: base64Encode(salt),
        hash: base64Encode(reference('كلمة-Sentinel-1', salt, 60000)),
        iterations: 60000,
      );
      expect(await PasswordHasher.verify('كلمة-Sentinel-1', saved), isTrue);
      expect(await PasswordHasher.verify('كلمة-Sentinel-2', saved), isFalse);
      expect(PasswordHasher.defaultIterations, greaterThanOrEqualTo(600000));
    },
  );
}
