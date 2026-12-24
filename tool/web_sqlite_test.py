"""python3 -m unittest discover -s tool -p '*_test.py'"""

import hashlib
import tempfile
import unittest
from pathlib import Path
from unittest import mock

import web_sqlite


class WebSqliteTest(unittest.TestCase):
    def test_the_digest_is_for_the_version_in_the_lock_file(self) -> None:
        self.assertEqual(
            web_sqlite.locked_version(web_sqlite.LOCK.read_text(encoding="utf-8")),
            web_sqlite.VERSION,
            "رُفعت حزمة sqlite3: حدّث VERSION وSHA256 في tool/web_sqlite.py",
        )

    def test_only_the_known_file_passes(self) -> None:
        lock = web_sqlite.LOCK.read_text(encoding="utf-8")
        good = b"\0asm known"
        with mock.patch.object(web_sqlite, "SHA256", hashlib.sha256(good).hexdigest()):
            self.assertIsNone(web_sqlite.problem(good, lock))
            self.assertIn("بصمة", web_sqlite.problem(good + b"!", lock))
            self.assertIn("إصدار", web_sqlite.problem(good, lock.replace(f'"{web_sqlite.VERSION}"', '"0.0.1"')))

    def test_a_changed_file_stops_the_workflow(self) -> None:
        with tempfile.TemporaryDirectory() as folder, mock.patch("builtins.print"):
            file = Path(folder) / "sqlite3.wasm"
            file.write_bytes(b"\0asm other")
            self.assertEqual(web_sqlite.main([str(file)]), 1)


if __name__ == "__main__":
    unittest.main()
