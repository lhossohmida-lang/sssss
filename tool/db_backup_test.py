"""اختبارات `db_backup.py` (تنفيذه على قاعدة يُجرَّب في tool/pg_test.sh)."""

import pathlib
import sys
import unittest

sys.path.insert(0, str(pathlib.Path(__file__).parent))

import db_backup as m  # noqa: E402


class BackupTest(unittest.TestCase):
    def test_backup_goes_to_a_private_schema_named_after_the_version(self):
        sql = m.backup_sql("0016")
        self.assertIn("create schema if not exists backup_pre_0016", sql)
        self.assertIn("revoke all on schema backup_pre_0016 from public", sql)
        # بريد الدخول وحده من auth: لا كلمات سر.
        self.assertIn("select id, email from auth.users", sql)
        self.assertNotIn("password", sql)

    def test_odd_version_is_rejected(self):
        with self.assertRaises(ValueError):
            m.backup_sql("0016; drop")


if __name__ == "__main__":
    unittest.main()
