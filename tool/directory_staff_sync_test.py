"""اختبارات directory_staff_sync.py: استخراج أرقام الدخول من بريد الطاقم."""

import os
import sys
import unittest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import directory_staff_sync as ds  # noqa: E402


class StaffPhonesTest(unittest.TestCase):
    def test_keeps_generated_logins_only(self):
        emails = [
            "0550123456@school.local",
            "0661234567@SCHOOL.LOCAL",
            "0550123456@school.local",
            "owner@example.com",
            "0450123456@school.local",
            "",
        ]
        self.assertEqual(ds.staff_phones(emails), ["0550123456", "0661234567"])

    def test_empty(self):
        self.assertEqual(ds.staff_phones([]), [])


if __name__ == "__main__":
    unittest.main()
