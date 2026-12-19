"""اختبارات directory_staff_sync.py: استخراج أرقام الدخول، ومزامنتها بالدليل دون المساس بمفتاح تسجيل المدرسة."""

import json
import os
import sys
import tempfile
import threading
import unittest
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import directory_staff_sync as ds  # noqa: E402
import supabase_bootstrap as sb  # noqa: E402

SERVICE_KEY = "sb_secret_SENTINEL-DIRECTORY-KEY"
NO_PUBLIC_FILE = os.path.join(tempfile.gettempdir(), "no-such-directory-public.json")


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


class State:
    def __init__(self):
        self.requests = []
        self.reply = (200, {"phones": 2, "added": 1, "removed": 1})


def make_handler(state):
    class Handler(BaseHTTPRequestHandler):
        def log_message(self, *args):
            pass

        def do_POST(self):
            length = int(self.headers.get("Content-Length") or 0)
            body = json.loads(self.rfile.read(length)) if length else None
            state.requests.append((self.path, self.headers.get("apikey"), body))
            status, payload = state.reply
            raw = json.dumps(payload).encode()
            self.send_response(status)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(raw)))
            self.end_headers()
            self.wfile.write(raw)

    return Handler


class PushPhonesTest(unittest.TestCase):
    def setUp(self):
        self.state = State()
        self.server = ThreadingHTTPServer(("127.0.0.1", 0), make_handler(self.state))
        threading.Thread(target=self.server.serve_forever, daemon=True).start()
        self.addCleanup(self.server.server_close)
        self.addCleanup(self.server.shutdown)
        self.env = {
            "DIRECTORY_URL": f"http://127.0.0.1:{self.server.server_address[1]}",
            "DIRECTORY_ANON_KEY": "sb_publishable_directory",
            "DIRECTORY_SERVICE_KEY": SERVICE_KEY,
            "DIRECTORY_PUBLIC_FILE": NO_PUBLIC_FILE,
            "SCHOOL_SLUG": "demo",
            "OWNER_PHONE": "0550000000",
        }

    def test_sends_the_whole_list_with_the_secret_key_and_never_registers_the_school(self):
        notes = ds.push_phones(self.env, ["0550000001", "0661234567"])
        (request,) = self.state.requests
        path, key, body = request
        self.assertEqual(path, "/rest/v1/rpc/admin_sync_staff_phones")
        self.assertEqual(key, SERVICE_KEY)
        self.assertEqual(body, {"p_slug": "demo", "p_phones": ["0550000001", "0661234567"]})
        self.assertNotIn("register_school", " ".join(p for p, _, _ in self.state.requests))
        self.assertEqual(notes[0][0], "notice")
        self.assertIn("أُزيل 1", notes[0][1])
        self.assertNotIn("0550000001", notes[0][1], "لا تُطبع الأرقام")

    def test_a_directory_without_the_function_asks_for_directory_deploy(self):
        self.state.reply = (404, {"message": "not found"})
        with self.assertRaises(sb.ApiError) as raised:
            ds.push_phones(self.env, ["0550000001"])
        self.assertIn("directory-deploy", str(raised.exception))

    def test_an_unregistered_school_asks_for_its_deploy(self):
        self.state.reply = (200, {"error": "no_school"})
        with self.assertRaises(sb.ApiError) as raised:
            ds.push_phones(self.env, ["0550000001"])
        self.assertIn("supabase-deploy", str(raised.exception))

    def test_a_refused_key_is_reported_without_its_value(self):
        self.state.reply = (401, {"message": "bad"})
        with self.assertRaises(sb.ApiError) as raised:
            ds.push_phones(self.env, ["0550000001"])
        self.assertNotIn(SERVICE_KEY, str(raised.exception))

    def test_a_public_key_in_place_of_the_secret_is_refused_before_any_call(self):
        self.env["DIRECTORY_SERVICE_KEY"] = "sb_publishable_wrong"
        with self.assertRaises(sb.ApiError):
            ds.push_phones(self.env, ["0550000001"])
        self.assertEqual(self.state.requests, [])

    def test_no_directory_means_nothing_to_do(self):
        env = {"DIRECTORY_PUBLIC_FILE": NO_PUBLIC_FILE, "SCHOOL_SLUG": "demo"}
        self.assertEqual(ds.push_phones(env, ["0550000001"])[0][0], "notice")


if __name__ == "__main__":
    unittest.main()
