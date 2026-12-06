"""اختبارات keepalive.py على خادم وهمي محلي (الدليل ومدرستان في خادم واحد بمسارات مختلفة بالمفتاح)."""

import contextlib
import io
import json
import os
import sys
import tempfile
import threading
import unittest
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import keepalive as ka  # noqa: E402

SERVICE_KEY = "sb_secret_SENTINEL-DIRECTORY-KEY"
DIRECTORY_KEY = "sb_publishable_directory-public"
NO_PUBLIC_FILE = os.path.join(tempfile.gettempdir(), "no-such-directory-public.json")


class State:
    def __init__(self):
        self.requests = []
        self.admin_status = 200
        self.public_list = []
        self.admin_list = []
        # ما يردّه كل مفتاح عام لمدرسة على public_catalog (الافتراضي 200).
        self.catalog = {}
        self.settings = {}


def make_handler(state):
    class Handler(BaseHTTPRequestHandler):
        def log_message(self, *args):
            pass

        def reply(self, status, payload):
            raw = json.dumps(payload).encode()
            self.send_response(status)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(raw)))
            self.end_headers()
            self.wfile.write(raw)

        def do_GET(self):
            key = self.headers.get("apikey", "")
            state.requests.append(("GET", self.path, key))
            status, payload = state.settings.get(key, (200, []))
            self.reply(status, payload)

        def do_POST(self):
            length = int(self.headers.get("Content-Length") or 0)
            if length:
                self.rfile.read(length)
            key = self.headers.get("apikey", "")
            state.requests.append(("POST", self.path, key))
            if self.path.endswith("/admin_list_schools"):
                if state.admin_status == 200:
                    self.reply(200, state.admin_list)
                else:
                    self.reply(state.admin_status, {"message": "denied"})
            elif self.path.endswith("/list_schools"):
                self.reply(200, state.public_list)
            elif self.path.endswith("/public_catalog"):
                status, payload = state.catalog.get(key, (200, {"subjects": [], "groups": []}))
                self.reply(status, payload)
            else:
                self.reply(404, {"message": "not found"})

    return Handler


class KeepAliveTest(unittest.TestCase):
    def setUp(self):
        self.state = State()
        self.server = ThreadingHTTPServer(("127.0.0.1", 0), make_handler(self.state))
        threading.Thread(
            target=self.server.serve_forever, kwargs={"poll_interval": 0.01}, daemon=True
        ).start()
        self.addCleanup(self.server.server_close)
        self.addCleanup(self.server.shutdown)
        self.base = f"http://127.0.0.1:{self.server.server_address[1]}"
        self.slept = []

    def row(self, key):
        return {"slug": "s", "name": "اسم سرّي", "url": self.base, "publishable_key": key}

    def environ(self, **overrides):
        values = {
            "DIRECTORY_URL": self.base,
            "DIRECTORY_ANON_KEY": DIRECTORY_KEY,
            "DIRECTORY_SERVICE_KEY": SERVICE_KEY,
            "DIRECTORY_PUBLIC_FILE": NO_PUBLIC_FILE,
            "KEEPALIVE_ALLOW_LOCAL": "1",
        }
        values.update(overrides)
        return values

    def run_ka(self, environ):
        return ka.run(environ, sleep=self.slept.append)

    def run_main(self, environ):
        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            code = ka.main(environ)
        return code, out.getvalue()

    def levels(self, notes):
        return [level for level, _ in notes]

    def test_everything_alive_pings_the_directory_and_every_school(self):
        self.state.admin_list = [self.row("sb_publishable_a"), self.row("sb_publishable_b")]
        code, notes = self.run_ka(self.environ())
        self.assertEqual(code, 0, notes)
        self.assertEqual(self.levels(notes), ["notice"])
        self.assertIn("3 من 3", notes[0][1])
        posts = [(path.rsplit("/", 1)[1], key) for method, path, key in self.state.requests if method == "POST"]
        self.assertIn(("admin_list_schools", SERVICE_KEY), posts)
        self.assertIn(("list_schools", DIRECTORY_KEY), posts)
        self.assertIn(("public_catalog", "sb_publishable_a"), posts)
        self.assertIn(("public_catalog", "sb_publishable_b"), posts)

    def test_a_dead_school_fails_the_run_after_retries_and_names_no_one(self):
        self.state.admin_list = [self.row("sb_publishable_a"), self.row("sb_publishable_b")]
        self.state.catalog["sb_publishable_b"] = (503, {"message": "paused"})
        code, notes = self.run_ka(self.environ())
        self.assertEqual(code, 1)
        errors = [text for level, text in notes if level == "error"]
        self.assertEqual(len(errors), 1)
        self.assertIn("Restore project", errors[0])
        self.assertNotIn("اسم سرّي", errors[0])
        self.assertNotIn(self.base, errors[0])
        self.assertIn("2 من 3", notes[-1][1])
        tries = [1 for method, path, key in self.state.requests if key == "sb_publishable_b" and method == "POST"]
        self.assertEqual(len(tries), 3, "ثلاث محاولات ثم فشل")
        self.assertEqual(self.slept, [5, 5])

    def test_an_old_server_without_the_catalog_function_counts_alive_when_its_database_answers(self):
        self.state.admin_list = [self.row("sb_publishable_old")]
        self.state.catalog["sb_publishable_old"] = (404, {"message": "no function"})
        self.state.settings["sb_publishable_old"] = (401, {"code": "42501", "message": "permission denied"})
        code, notes = self.run_ka(self.environ())
        self.assertEqual(code, 0, notes)

    def test_an_old_server_that_does_not_answer_at_all_fails(self):
        self.state.admin_list = [self.row("sb_publishable_old")]
        self.state.catalog["sb_publishable_old"] = (404, {"message": "no function"})
        self.state.settings["sb_publishable_old"] = (502, {"message": "bad gateway"})
        code, _ = self.run_ka(self.environ())
        self.assertEqual(code, 1)

    def test_without_the_service_key_only_listed_schools_and_a_warning(self):
        self.state.public_list = [self.row("sb_publishable_a")]
        code, notes = self.run_ka(self.environ(DIRECTORY_SERVICE_KEY=""))
        self.assertEqual(code, 0)
        self.assertEqual(self.levels(notes), ["warning", "notice"])
        self.assertIn("DIRECTORY_SERVICE_KEY", notes[0][1])
        self.assertIn("2 من 2", notes[1][1])

    def test_a_rejected_service_key_falls_back_to_the_public_list_with_a_warning(self):
        self.state.admin_status = 401
        self.state.public_list = [self.row("sb_publishable_a")]
        code, notes = self.run_ka(self.environ())
        self.assertEqual(code, 0)
        self.assertEqual(self.levels(notes), ["warning", "notice"])
        self.assertIn("0002", notes[0][1])

    def test_a_secret_key_in_the_list_is_never_sent_anywhere(self):
        self.state.admin_list = [self.row("sb_secret_oops")]
        code, notes = self.run_ka(self.environ())
        self.assertEqual(code, 0)
        self.assertIn("1 من 1", notes[-1][1])
        self.assertFalse([r for r in self.state.requests if r[2] == "sb_secret_oops"])

    def test_foreign_hosts_are_ignored_without_the_local_switch(self):
        self.state.admin_list = [self.row("sb_publishable_a")]
        code, notes = self.run_ka(self.environ(KEEPALIVE_ALLOW_LOCAL=""))
        self.assertEqual(code, 0)
        self.assertIn("1 من 1", notes[-1][1])
        self.assertFalse([r for r in self.state.requests if r[2] == "sb_publishable_a"])

    def test_the_directory_itself_not_answering_fails(self):
        code, notes = self.run_ka(self.environ(DIRECTORY_URL="http://127.0.0.1:9", DIRECTORY_SERVICE_KEY=""))
        self.assertEqual(code, 1)
        self.assertEqual(self.levels(notes), ["warning", "error"] if len(notes) == 2 else ["error"])

    def test_without_a_directory_nothing_happens(self):
        code, notes = self.run_ka(self.environ(DIRECTORY_URL="", DIRECTORY_ANON_KEY=""))
        self.assertEqual(code, 0)
        self.assertEqual(self.levels(notes), ["notice"])
        self.assertEqual(self.state.requests, [])

    def test_main_prints_annotations_and_no_secret(self):
        self.state.admin_list = [self.row("sb_publishable_a")]
        code, output = self.run_main(self.environ())
        self.assertEqual(code, 0, output)
        self.assertIn("::notice title=keepalive::", output)
        self.assertNotIn(SERVICE_KEY, output)
        self.assertNotIn("sb_publishable_a", output)
        self.assertNotIn("اسم سرّي", output)

    def test_label_shows_only_the_start_of_the_project_id(self):
        text = ka.label(2, "https://abcdefghijklmnopqrst.supabase.co/")
        self.assertIn("رقم 2", text)
        self.assertIn("abcd", text)
        self.assertNotIn("abcde", text)


if __name__ == "__main__":
    unittest.main()
