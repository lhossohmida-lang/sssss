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


class LimitsTest(unittest.TestCase):
    """خادم بالحدود ينجح، وخادم بلا الترحيل 0027 (أو بدوال قديمة) يفشل."""

    def run_check(self, with_limits):
        checks = suite(None)
        state = {"used": 0}

        def call(method, path, headers, body=None, timeout=30):
            if path.startswith("/rest/v1/expenses"):
                return (400, {"code": "23514"}) if with_limits else (201, [body])
            if path == "/auth/v1/user":
                return 200, {"id": "owner-1"}
            if path == "/rest/v1/rpc/server_count":
                if "secret" not in str(headers):
                    return 403, None
                state["used"] += body["p_add"]
                return 200, state["used"]
            if state["used"] >= 5:
                return 429, {"error": "too_many_attempts"}
            state["used"] += 1
            return 403, {"error": "wrong_password"}

        checks.call = call
        checks.owner = "owner-token"
        checks.check("limits", checks.limits)
        return checks.results[0]

    def test_a_server_with_the_limits_passes(self):
        self.assertEqual(self.run_check(True), ("limits", "ok", "429"))

    def test_a_server_without_them_fails(self):
        name, state, detail = self.run_check(False)
        self.assertEqual(state, "fail")
        self.assertIn("مبلغ سالب", detail)


if __name__ == "__main__":
    unittest.main()
