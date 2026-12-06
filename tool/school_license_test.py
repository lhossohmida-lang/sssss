"""اختبارات school_license.py على دليل وهمي محلي."""

import contextlib
import datetime as dt
import io
import json
import os
import sys
import tempfile
import threading
import unittest
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import school_license as sl  # noqa: E402

SERVICE_KEY = "sb_secret_SENTINEL-DIRECTORY-KEY"
NO_PUBLIC_FILE = os.path.join(tempfile.gettempdir(), "no-such-directory-public.json")


class State:
    def __init__(self):
        self.requests = []
        self.status = 200
        self.reply = None
        self.rows = []


def make_handler(state):
    class Handler(BaseHTTPRequestHandler):
        def log_message(self, *args):
            pass

        def do_POST(self):
            length = int(self.headers.get("Content-Length") or 0)
            body = json.loads(self.rfile.read(length)) if length else None
            state.requests.append((self.path, self.headers.get("apikey", ""), body))
            if self.path.endswith("/admin_list_schools"):
                payload = state.rows
            else:
                payload = state.reply if state.reply is not None else {
                    "slug": body["p_slug"], "state": body["p_state"], "until": body["p_until"]}
            raw = json.dumps(payload).encode()
            self.send_response(state.status)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(raw)))
            self.end_headers()
            self.wfile.write(raw)

    return Handler


class SchoolLicenseTest(unittest.TestCase):
    def setUp(self):
        self.state = State()
        self.server = ThreadingHTTPServer(("127.0.0.1", 0), make_handler(self.state))
        threading.Thread(target=self.server.serve_forever, kwargs={"poll_interval": 0.01}, daemon=True).start()
        self.addCleanup(self.server.server_close)
        self.addCleanup(self.server.shutdown)

    def environ(self, **overrides):
        values = {
            "DIRECTORY_URL": f"http://127.0.0.1:{self.server.server_address[1]}",
            "DIRECTORY_ANON_KEY": "sb_publishable_directory-public",
            "DIRECTORY_SERVICE_KEY": SERVICE_KEY,
            "DIRECTORY_PUBLIC_FILE": NO_PUBLIC_FILE,
            "SCHOOL_SLUG": "alnour",
            "LICENSE_STATE": "perpetual",
        }
        values.update(overrides)
        return values

    def run_main(self, command, environ):
        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            code = sl.main(["school_license.py", command], environ)
        return code, out.getvalue()

    def test_perpetual_sends_no_date_and_uses_the_secret_key(self):
        code, output = self.run_main("set", self.environ())
        self.assertEqual(code, 0, output)
        path, key, body = self.state.requests[0]
        self.assertEqual(path, "/rest/v1/rpc/set_school_license")
        self.assertEqual(key, SERVICE_KEY)
        self.assertEqual(body, {"p_slug": "alnour", "p_state": "perpetual", "p_until": None})
        self.assertIn("::notice title=school-license::", output)
        self.assertNotIn(SERVICE_KEY, output)

    def test_deposit_defaults_to_thirty_days(self):
        now = dt.datetime(2026, 12, 6, 10, 0, 5, 999, tzinfo=dt.timezone.utc)
        code, notes = sl.set_license(self.environ(LICENSE_STATE="deposit"), now=now)
        self.assertEqual(code, 0, notes)
        self.assertEqual(self.state.requests[0][2]["p_until"], "2027-01-05T10:00:05+00:00")

    def test_deposit_days_are_validated(self):
        for days in ("0", "-3", "x", "401", "1.5"):
            code, notes = sl.set_license(self.environ(LICENSE_STATE="deposit", LICENSE_DAYS=days))
            self.assertEqual(code, 1, days)
        self.assertEqual(self.state.requests, [])
        code, _ = sl.set_license(self.environ(LICENSE_STATE="deposit", LICENSE_DAYS="45"))
        self.assertEqual(code, 0)

    def test_bad_inputs_are_errors_before_any_request(self):
        for overrides in (
            {"SCHOOL_SLUG": ""},
            {"LICENSE_STATE": "trial"},
            {"LICENSE_STATE": ""},
            {"DIRECTORY_SERVICE_KEY": ""},
            {"DIRECTORY_SERVICE_KEY": "sb_publishable_oops"},
        ):
            code, notes = sl.set_license(self.environ(**overrides))
            self.assertEqual(code, 1, overrides)
            self.assertEqual(notes[0][0], "error")
        self.assertEqual(self.state.requests, [])

    def test_directory_rejections_have_clear_messages(self):
        self.state.status = 401
        code, notes = sl.set_license(self.environ())
        self.assertEqual(code, 1)
        self.assertIn("DIRECTORY_SERVICE_KEY", notes[0][1])
        self.state.status = 404
        code, notes = sl.set_license(self.environ())
        self.assertIn("directory-deploy", notes[0][1])
        self.state.status = 400
        self.state.reply = {"message": "لا توجد مدرسة بهذا الاسم المختصر"}
        code, notes = sl.set_license(self.environ())
        self.assertEqual(code, 1)
        self.assertIn("لا توجد مدرسة", notes[0][1])

    def test_list_shows_slug_state_and_date_but_no_names(self):
        self.state.rows = [
            {"slug": "demo", "name": "اسم سرّي", "url": "u", "publishable_key": "k",
             "license_state": "perpetual", "license_until": None},
            {"slug": "alnour", "name": "اسم آخر", "url": "u", "publishable_key": "k",
             "license_state": "deposit", "license_until": "2027-01-05T10:00:00+00:00"},
        ]
        code, output = self.run_main("list", self.environ())
        self.assertEqual(code, 0, output)
        self.assertIn("2 مدرسة", output)
        self.assertIn("demo: perpetual", output)
        self.assertIn("alnour: deposit حتى 2027-01-05", output)
        self.assertNotIn("اسم سرّي", output)

    def test_usage(self):
        err = io.StringIO()
        with contextlib.redirect_stderr(err):
            self.assertEqual(sl.main(["school_license.py"], {}), 2)
            self.assertEqual(sl.main(["school_license.py", "other"], {}), 2)

    def test_without_a_directory_it_is_an_error(self):
        code, notes = sl.set_license(self.environ(DIRECTORY_URL="", DIRECTORY_ANON_KEY=""))
        self.assertEqual(code, 1)


if __name__ == "__main__":
    unittest.main()
