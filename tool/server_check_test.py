"""اختبارات server_check.py دون خادم: فحص الجلسات القديمة بعد تغيير كلمة السر."""

import os
import sys
import unittest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import server_check as sc  # noqa: E402
import supabase_bootstrap as sb  # noqa: E402


def suite(answer):
    config = sb.Config(token="t", ref="r", api_base="https://api.example.test", url="https://school.example.test")
    checks = sc.Suite(config, "secret")
    checks.asked = []

    def call(method, path, headers, body=None, timeout=30):
        checks.asked.append((method, path, body))
        return answer

    checks.call = call
    return checks


class OldSessionTest(unittest.TestCase):
    def run_check(self, answer, refresh="refresh-1"):
        checks = suite(answer)
        checks.teacher_refresh = refresh
        checks.check("old-session", checks.old_session_is_closed)
        return checks, checks.results[0]

    def test_a_refused_refresh_means_the_old_session_is_closed(self):
        checks, (_, state, detail) = self.run_check((400, {"error_code": "refresh_token_not_found"}))
        self.assertEqual((state, detail), ("ok", "closed"))
        self.assertEqual(
            checks.asked, [("POST", "/auth/v1/token?grant_type=refresh_token", {"refresh_token": "refresh-1"})]
        )

    def test_a_session_that_stays_open_is_reported_without_stopping_the_deploy(self):
        _, (_, state, detail) = self.run_check((200, {"access_token": "x"}))
        self.assertEqual(state, "skip")
        self.assertIn("مفتوحة", detail)

    def test_a_failing_service_or_a_missing_session_is_a_failure(self):
        self.assertEqual(self.run_check((500, None))[1][1], "fail")
        self.assertEqual(self.run_check((400, None), refresh="")[1][1], "fail")


if __name__ == "__main__":
    unittest.main()
