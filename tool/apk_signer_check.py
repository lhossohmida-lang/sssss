#!/usr/bin/env python3
"""يمنع نشر نسخة أندرويد موقَّعة بالمفتاح التجريبي المحفوظ في المستودع (tool/signing/preview.jks).

البناء يوقّع بمفتاح المدرسة من أسرار المستودع، ويرجع إلى المفتاح التجريبي إن غاب السر. المفتاح التجريبي عام، فمن
يملكه يوقّع نسخة تُثبَّت فوق تطبيقنا؛ فيفشل النشر هنا قبل أن تصل نسخة كهذه إلى أي جهاز.

الاستعمال: python3 tool/apk_signer_check.py <ملف.apk> [...]
يقرأ شهادة كل ملف من كتلة توقيعه (APK Signature Scheme v2 وv3) ويطبع أول بصمتها فقط.
"""

from __future__ import annotations

import hashlib
import struct
import sys
from pathlib import Path

# بصمة SHA-256 لشهادة tool/signing/preview.jks (يتحقق منها tool/apk_signer_check_test.py).
PREVIEW_CERTIFICATE = "444f19496566b54ff0bf72968d64c8cf525f64490a805de330f0a413d87e489a"

MAGIC = b"APK Sig Block 42"
SCHEMES = (0x7109871A, 0xF05368C0, 0x1B93AD61)  # v2 وv3 وv3.1


class SignatureError(ValueError):
    """ملف بلا توقيع يُقرأ."""


def _prefixed(data: bytes, at: int) -> tuple[bytes, int]:
    if at + 4 > len(data):
        raise SignatureError("كتلة التوقيع ناقصة")
    size = struct.unpack_from("<I", data, at)[0]
    end = at + 4 + size
    if end > len(data):
        raise SignatureError("كتلة التوقيع ناقصة")
    return data[at + 4 : end], end


def _signing_block(apk: bytes) -> bytes:
    end = apk.rfind(b"PK\x05\x06")
    if end < 0 or end + 20 > len(apk):
        raise SignatureError("ليس ملف APK")
    directory = struct.unpack_from("<I", apk, end + 16)[0]
    if directory < 32 or apk[directory - 16 : directory] != MAGIC:
        raise SignatureError("الملف غير موقَّع (v2 أو v3)")
    size = struct.unpack_from("<Q", apk, directory - 24)[0]
    if size < 24 or size > directory - 8:
        raise SignatureError("كتلة التوقيع ناقصة")
    return apk[directory - size : directory - 24]


def certificates(apk: bytes) -> set[str]:
    """بصمات SHA-256 لشهادات كل الموقّعين في الملف."""
    block = _signing_block(apk)
    found: set[str] = set()
    at = 0
    while at + 12 <= len(block):
        size, scheme = struct.unpack_from("<QI", block, at)
        value = block[at + 12 : at + 8 + size]
        at += 8 + size
        if scheme not in SCHEMES:
            continue
        signers, _ = _prefixed(value, 0)
        position = 0
        while position < len(signers):
            signer, position = _prefixed(signers, position)
            signed, _ = _prefixed(signer, 0)
            _, after = _prefixed(signed, 0)  # بصمات المحتوى
            chain, _ = _prefixed(signed, after)
            certificate, _ = _prefixed(chain, 0)
            found.add(hashlib.sha256(certificate).hexdigest())
    if not found:
        raise SignatureError("الملف غير موقَّع (v2 أو v3)")
    return found


def problems(name: str, apk: bytes) -> list[str]:
    try:
        found = certificates(apk)
    except SignatureError as error:
        return [f"{name}: {error}"]
    if PREVIEW_CERTIFICATE in found:
        return [f"{name}: موقَّع بالمفتاح التجريبي العام. ضع سر SCHOOL_KEYSTORE_BASE64 ثم أعد البناء"]
    return []


def main(argv: list[str]) -> int:
    if not argv:
        print(__doc__)
        return 2
    failed = False
    for path in map(Path, argv):
        apk = path.read_bytes()
        found = problems(path.name, apk)
        for problem in found:
            print(f"::error title=apk-signer::{problem}")
        if not found:
            names = ", ".join(sorted(c[:12] for c in certificates(apk)))
            print(f"::notice title=apk-signer::{path.name}: توقيع خاص ({names}…)")
        failed = failed or bool(found)
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
