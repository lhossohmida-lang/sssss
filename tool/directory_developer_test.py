"""اختبارات directory_developer.py بـManagement API وهمي."""

import contextlib
import io
import json
import os
import sys
import tempfile
import unittest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import directory_developer as dd  # noqa: E402
import supabase_bootstrap as sb  # noqa: E402

REF = "directorydirectorydi"
PASSWORD = "Dev$pass'word$tag$-0123"
ACCOUNT = {
    "client_email": "push@school.iam.gserviceaccount.com",
    "private_key": "-----BEGIN PRIVATE KEY-----\nSENTINEL\n-----END PRIVATE KEY-----\n",
    "project_id": "school",
}


class FakeApi:
    def __init__(self, projects=None, secrets_status=201):
        self.projects = projects if projects is not None else [{"name": "directory", "ref": REF}]
        self.queries = []
        self.secrets = []
        self.deleted = []
        self.secrets_status = secrets_status

    def find(self, name):
        found = [p for p in self.projects if p["name"] == name]
        return found[0] if found else None

    def run_sql(self, ref, sql, sleep, poll):
        self.queries.append((ref, sql))

    def request(self, method, path, body=None, timeout=60):
        if method == "DELETE":
            self.deleted.append((path, body))
            return 200, {}
        self.secrets.append((method, path, body))
        return self.secrets_status, {}


def env(**extra):
    base = {"SUPABASE_ACCESS_TOKEN": "sbp_SENTINEL-TOKEN"}
    base.update(extra)
    return base


def run(argv, environ, api):
    out = io.StringIO()
    with contextlib.redirect_stdout(out):
        code = dd.main(argv, environ, api)
    return code, out.getvalue()


class LiteralTest(unittest.TestCase):
    def test_dollar_quoting_keeps_any_value(self):
        quoted = dd.literal(PASSWORD)
        tag = quoted[: quoted.index("$", 1) + 1]
        self.assertTrue(quoted.startswith(tag) and quoted.endswith(tag))
        self.assertEqual(quoted[len(tag) : -len(tag)], PASSWORD)
        self.assertNotIn(tag, PASSWORD)


class ConfigureTest(unittest.TestCase):
    def test_password_and_notifications(self):
        api = FakeApi()
        code, output = run(
            ["x", "configure"],
            env(DEVELOPER_PASSWORD=PASSWORD, FIREBASE_SERVICE_ACCOUNT=json.dumps(ACCOUNT, indent=2)),
            api,
        )
        self.assertEqual(code, 0, output)
        self.assertEqual(len(api.queries), 2)
        self.assertIn("app.set_developer_password(", api.queries[0][1])
        self.assertIn(PASSWORD, api.queries[0][1])
        method, path, body = api.secrets[0]
        self.assertEqual((method, path), ("POST", f"/v1/projects/{REF}/secrets"))
        values = {item["name"]: item["value"] for item in body}
        self.assertEqual(json.loads(values["FIREBASE_SERVICE_ACCOUNT"]), ACCOUNT)
        self.assertNotIn("\n  ", values["FIREBASE_SERVICE_ACCOUNT"])
        secret = values["NOTIFY_SECRET"]
        self.assertEqual(len(secret), 64)
        notify = api.queries[1][1]
        self.assertIn(f"https://{REF}.supabase.co/functions/v1/notify-developer", notify)
        self.assertIn(secret, notify)
        # لا سرّ في المخرجات.
        for value in (PASSWORD, secret, "SENTINEL"):
            self.assertNotIn(value, output)

    def test_missing_or_weak_values_only_warn(self):
        api = FakeApi()
        code, output = run(["x", "configure"], env(), api)
        self.assertEqual(code, 0)
        self.assertEqual(api.queries, [])
        self.assertIn("DEVELOPER_PASSWORD", output)
        self.assertIn("::warning", output)

        api = FakeApi()
        code, output = run(
            ["x", "configure"],
            env(DEVELOPER_PASSWORD="short", FIREBASE_SERVICE_ACCOUNT="{not json"),
            api,
        )
        self.assertEqual(code, 0)
        self.assertEqual(api.queries, [])
        self.assertEqual(api.secrets, [])
        self.assertNotIn("short", output.replace("أقصر", ""))

    def test_sheet_reader_key(self):
        api = FakeApi()
        code, output = run(
            ["x", "configure"],
            env(LLM_API_KEY="sk-or-SENTINEL", LLM_VISION_MODEL="vision/model:free", LLM_BASE_URL=""),
            api,
        )
        self.assertEqual(code, 0, output)
        self.assertEqual(len(api.secrets), 1)
        values = {item["name"]: item["value"] for item in api.secrets[0][2]}
        self.assertEqual(values, {"LLM_API_KEY": "sk-or-SENTINEL", "LLM_VISION_MODEL": "vision/model:free"})
        self.assertIn("vision/model:free", output)
        self.assertNotIn("SENTINEL", output)

        api = FakeApi()
        code, output = run(["x", "configure"], env(), api)
        self.assertIn("LLM_API_KEY", output)
        self.assertEqual(api.secrets, [])

    def test_gemini_sheet_key(self):
        api = FakeApi()
        code, output = run(
            ["x", "configure"],
            env(GEMINI_API_KEY="AIza-SENTINEL", LLM_API_KEY="sk-or-SENTINEL"),
            api,
        )
        self.assertEqual(code, 0, output)
        self.assertEqual(len(api.secrets), 1, "مفتاح المساعد لا يُنسخ إلى الدليل مع Gemini")
        values = {item["name"]: item["value"] for item in api.secrets[0][2]}
        self.assertEqual(
            values, {"GEMINI_API_KEY": "AIza-SENTINEL", "GEMINI_MODEL": "gemini-3.5-flash-lite,gemini-3.1-flash-lite,gemini-3-flash-preview"}
        )
        self.assertIn("ضُبطت قراءة الأوراق بـ Gemini (gemini-3.5-flash-lite,gemini-3.1-flash-lite,gemini-3-flash-preview)", output)
        self.assertNotIn("gemini-2.x", output)
        self.assertEqual(api.deleted, [])
        self.assertNotIn("SENTINEL", output)

        api = FakeApi()
        code, output = run(
            ["x", "configure"],
            env(GEMINI_API_KEY="AIza-SENTINEL", GEMINI_MODEL="gemini-2.5-flash,gemini-2.5-flash-lite"),
            api,
        )
        self.assertEqual(code, 0, output)
        values = {item["name"]: item["value"] for item in api.secrets[0][2]}
        self.assertEqual(
            values, {"GEMINI_API_KEY": "AIza-SENTINEL", "GEMINI_MODEL": "gemini-2.5-flash,gemini-2.5-flash-lite"}
        )
        self.assertIn("أوقفته Google", output)

    def test_gemini_secret_is_deleted_without_key(self):
        api = FakeApi()
        code, output = run(["x", "configure"], env(GEMINI_MODEL="gemini-2.5-pro"), api)
        self.assertEqual(code, 0, output)
        self.assertEqual(api.deleted, [(f"/v1/projects/{REF}/secrets", ["GEMINI_API_KEY", "GEMINI_MODEL"])])
        self.assertEqual(api.secrets, [])

        class Refusing(FakeApi):
            def request(self, method, path, body=None, timeout=60):
                return (403, {}) if method == "DELETE" else super().request(method, path, body, timeout)

        code, output = run(["x", "configure"], env(), Refusing())
        self.assertEqual(code, 0, output)
        self.assertIn("Gemini", output)

    def test_failures_are_errors(self):
        code, output = run(["x", "configure"], env(DEVELOPER_PASSWORD=PASSWORD), FakeApi(projects=[]))
        self.assertEqual(code, 1)
        self.assertIn("::error", output)
        code, output = run(
            ["x", "configure"],
            env(FIREBASE_SERVICE_ACCOUNT=json.dumps(ACCOUNT)),
            FakeApi(secrets_status=403),
        )
        self.assertEqual(code, 1)
        self.assertNotIn("SENTINEL", output)
        code, output = run(["x", "configure"], {}, FakeApi())
        self.assertEqual(code, 1)


class RefTest(unittest.TestCase):
    def test_exports_the_directory_ref(self):
        with tempfile.TemporaryDirectory() as folder:
            path = os.path.join(folder, "env")
            code, output = run(["x", "ref"], env(GITHUB_ENV=path), FakeApi())
            self.assertEqual(code, 0, output)
            with open(path, encoding="utf-8") as f:
                self.assertEqual(f.read(), f"DIRECTORY_REF={REF}\n")

    def test_usage(self):
        with contextlib.redirect_stderr(io.StringIO()):
            self.assertEqual(dd.main(["x"], env(), FakeApi()), 2)


if __name__ == "__main__":
    unittest.main()
