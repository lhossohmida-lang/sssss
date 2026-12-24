"""python3 -m unittest discover -s tool -p '*_test.py'"""

import hashlib
import re
import shutil
import struct
import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest import mock

import apk_signer_check as check

ROOT = Path(__file__).resolve().parent.parent


def prefixed(data: bytes) -> bytes:
    return struct.pack("<I", len(data)) + data


def apk(certificate: bytes, scheme: int = check.SCHEMES[0]) -> bytes:
    """أصغر ملف له كتلة توقيع بشهادة [certificate] (بلا محتوى ولا توقيع حقيقي)."""
    signed = prefixed(b"digests") + prefixed(prefixed(certificate)) + prefixed(b"")
    signer = prefixed(signed) + prefixed(b"signatures") + prefixed(b"key")
    value = prefixed(prefixed(signer))
    pair = struct.pack("<QI", len(value) + 4, scheme) + value
    size = len(pair) + 24
    entries = b"entries!"
    block = struct.pack("<Q", size) + pair + struct.pack("<Q", size) + check.MAGIC
    directory = len(entries) + len(block)
    return entries + block + b"PK\x05\x06" + b"\0" * 12 + struct.pack("<IH", directory, 0)


class ApkSignerTest(unittest.TestCase):
    def test_reads_the_certificate_of_each_scheme(self) -> None:
        for scheme in check.SCHEMES:
            self.assertEqual(
                check.certificates(apk(b"private", scheme)), {hashlib.sha256(b"private").hexdigest()}
            )

    def test_the_public_preview_key_is_refused(self) -> None:
        with mock.patch.object(check, "PREVIEW_CERTIFICATE", hashlib.sha256(b"preview").hexdigest()):
            self.assertEqual(check.problems("a.apk", apk(b"private")), [])
            self.assertIn("التجريبي", check.problems("a.apk", apk(b"preview"))[0])

    def test_a_file_without_a_signature_is_refused(self) -> None:
        for data in (b"", b"PK\x05\x06" + b"\0" * 18, apk(b"x", scheme=7), apk(b"x")[:60]):
            self.assertEqual(len(check.problems("a.apk", data)), 1)

    def test_one_bad_file_fails_the_run(self) -> None:
        with tempfile.TemporaryDirectory() as folder, mock.patch("builtins.print"), mock.patch.object(
            check, "PREVIEW_CERTIFICATE", hashlib.sha256(b"preview").hexdigest()
        ):
            good, bad = Path(folder) / "good.apk", Path(folder) / "bad.apk"
            good.write_bytes(apk(b"private"))
            bad.write_bytes(apk(b"preview"))
            self.assertEqual(check.main([str(good)]), 0)
            self.assertEqual(check.main([str(good), str(bad)]), 1)

    @unittest.skipUnless(shutil.which("keytool"), "keytool غير موجود")
    def test_the_known_digest_is_the_preview_key(self) -> None:
        gradle = (ROOT / "apps/admin/android/app/build.gradle.kts").read_text(encoding="utf-8")
        password = re.search(r'preview\.jks"\)\s*storePassword = "([^"]+)"', gradle).group(1)
        listed = subprocess.run(
            ["keytool", "-list", "-v", "-keystore", str(ROOT / "tool/signing/preview.jks"), "-storepass", password],
            capture_output=True,
            text=True,
            check=True,
        ).stdout
        digest = re.search(r"SHA256: ([0-9A-F:]{95})", listed).group(1).replace(":", "").lower()
        self.assertEqual(digest, check.PREVIEW_CERTIFICATE)


if __name__ == "__main__":
    unittest.main()
