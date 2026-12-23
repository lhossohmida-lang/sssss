#!/usr/bin/env python3
"""اختبارات رؤوس نسخة الويب: python3 -m unittest discover -s tool -p '*_test.py'"""

from __future__ import annotations

import re
import tempfile
import unittest
import urllib.request
from pathlib import Path

import web_headers
import web_smoke

ROOT = Path(__file__).resolve().parent.parent
APPS = ("admin", "teacher", "student")

# كود الطباعة الذي تضيفه حزمة printing إلى الصفحة (printing_web.dart).
PRINT_FRAME = "__net_nfet_printing__"
PRINT_SCRIPT = (
    f"function {PRINT_FRAME}_print(){{var f=document.getElementById('{PRINT_FRAME}');"
    "f.focus();f.contentWindow.print();}"
)


def site_rules() -> list[web_headers.HeaderRule]:
    return web_headers.parse((ROOT / "web_site/_headers").read_text(encoding="utf-8"))


def index_html(app: str) -> str:
    return (ROOT / f"apps/{app}/web/index.html").read_text(encoding="utf-8")


def report_only() -> dict[str, list[str]]:
    headers = web_headers.headers_for(site_rules(), "/admin/")
    return web_headers.directives(headers["Content-Security-Policy-Report-Only"])


class ParserTest(unittest.TestCase):
    def test_reads_rules_and_joins_a_repeated_header(self) -> None:
        rules = web_headers.parse("# تعليق\n/*\n  A: 1\n\n/x/*.js\n  a: 2\n  B: x: y\n")
        self.assertEqual(web_headers.headers_for(rules, "/"), {"A": "1"})
        self.assertEqual(web_headers.headers_for(rules, "/x/a.js"), {"A": "1, 2", "B": "x: y"})
        self.assertEqual(web_headers.headers_for(rules, "/x/a.jsx"), {"A": "1"})

    def test_refuses_what_the_host_would_drop(self) -> None:
        for text in ("  A: 1", "/*\n  A", "/*\n  A:", "/*\n  A: " + "x" * web_headers.MAX_LINE):
            with self.subTest(text=text[:12]), self.assertRaises(ValueError):
                web_headers.parse(text)
        with self.assertRaises(ValueError):
            web_headers.parse("/a\n  A: 1\n" * (web_headers.MAX_RULES + 1))


class SiteHeadersTest(unittest.TestCase):
    PATHS = ("/", "/index.html", "/admin/", "/admin/index.html", "/teacher/main.dart.wasm", "/student/sw.js")

    def test_every_path_has_the_page_rules(self) -> None:
        rules = site_rules()
        for path in self.PATHS:
            with self.subTest(path=path):
                headers = web_headers.headers_for(rules, path)
                self.assertEqual(headers["X-Content-Type-Options"], "nosniff")
                self.assertEqual(headers["Referrer-Policy"], "strict-origin-when-cross-origin")
                # المفروضة قاعدة واحدة؛ والسياسة الكاملة للمراقبة فقط.
                self.assertEqual(headers["Content-Security-Policy"], "frame-ancestors 'self'")
                self.assertIn("Content-Security-Policy-Report-Only", headers)

    def test_the_scanner_keeps_the_camera(self) -> None:
        policy = web_headers.headers_for(site_rules(), "/admin/")["Permissions-Policy"]
        values = dict(part.strip().split("=", 1) for part in policy.split(","))
        self.assertEqual(values["camera"], "(self)")
        # الصوت في المساعد للهاتف فقط (assistant_screens.dart): إن فُتح للويب افتح الميكروفون هنا وفي _headers.
        for closed in ("microphone", "geolocation", "payment", "usb", "serial", "bluetooth"):
            self.assertEqual(values[closed], "()")

    def test_the_older_rules_stay(self) -> None:
        rules = site_rules()
        for path in ("/admin/", "/admin/index.html", "/admin/sw.js", "/admin/manifest.json"):
            self.assertEqual(web_headers.headers_for(rules, path)["Cache-Control"], "no-cache", path)
        self.assertNotIn("Cache-Control", web_headers.headers_for(rules, "/admin/main.dart.wasm"))
        self.assertEqual(
            web_headers.headers_for(rules, "/admin/sqlite3.wasm")["Content-Type"], "application/wasm"
        )


class ReportOnlyPolicyTest(unittest.TestCase):
    def test_closed_by_default(self) -> None:
        policy = report_only()
        self.assertEqual(policy["default-src"], ["'self'"])
        self.assertEqual(policy["object-src"], ["'none'"])
        self.assertEqual(policy["base-uri"], ["'self'"])
        self.assertEqual(policy["frame-ancestors"], ["'self'"])
        self.assertNotIn("'unsafe-inline'", policy["script-src"])
        for name, values in policy.items():
            for value in values:
                self.assertNotIn(value, ("*", "https:", "http:"), name)
                self.assertFalse(value.startswith("http://"), f"{name} {value}")

    def test_knows_the_inline_code_of_the_pages_and_of_printing(self) -> None:
        allowed = report_only()["script-src"]
        for app in APPS:
            codes = web_headers.inline_scripts(index_html(app))
            self.assertTrue(codes, app)
            for code in codes:
                self.assertIn(
                    web_headers.script_hash(code),
                    allowed,
                    f"تغيّر كود apps/{app}/web/index.html: ضع هذه البصمة في web_site/_headers",
                )
        self.assertIn(web_headers.script_hash(PRINT_SCRIPT), allowed)
        self.assertEqual(
            web_headers.inline_scripts((ROOT / "web_site/index.html").read_text(encoding="utf-8")), []
        )

    def test_knows_the_outside_addresses_of_the_pages(self) -> None:
        policy = report_only()
        for app in APPS:
            for url in re.findall(r"https://[^'\"\s]+", index_html(app)):
                for name in ("script-src", "connect-src"):
                    self.assertTrue(
                        any(url.startswith(value) for value in policy[name] if value.startswith("https://")),
                        f"{app}: {url} ليس في {name}",
                    )
        for name in ("https://*.supabase.co", "wss://*.supabase.co"):
            self.assertIn(name, policy["connect-src"])


class LocalServerTest(unittest.TestCase):
    """خادم اختبار الدخان يعطي رؤوس الموقع نفسها."""

    def setUp(self) -> None:
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.site = Path(folder.name)
        (self.site / "admin").mkdir()
        (self.site / "admin/index.html").write_text("<p>ok</p>", encoding="utf-8")
        (self.site / "admin/sqlite3.wasm").write_bytes(b"\0asm")

    def fetch(self, path: str):
        server, base = web_smoke.serve(self.site)
        try:
            # بلا وكيل: الخادم محلي.
            opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))
            with opener.open(base + path, timeout=10) as response:
                return response.headers, response.read()
        finally:
            server.shutdown()
            server.server_close()

    def test_sends_the_site_headers(self) -> None:
        (self.site / "_headers").write_text(
            (ROOT / "web_site/_headers").read_text(encoding="utf-8"), encoding="utf-8"
        )
        headers, body = self.fetch("/admin/")
        self.assertEqual(body, b"<p>ok</p>")
        self.assertEqual(headers.get_all("X-Content-Type-Options"), ["nosniff"])
        self.assertEqual(headers.get_all("Content-Security-Policy"), ["frame-ancestors 'self'"])
        self.assertIn("camera=(self)", headers["Permissions-Policy"])
        self.assertEqual(headers["Cache-Control"], "no-cache")
        self.assertIn("default-src 'self'", headers["Content-Security-Policy-Report-Only"])
        headers, _ = self.fetch("/admin/sqlite3.wasm?v=1")
        self.assertEqual(headers.get_all("Content-Type"), ["application/wasm"])
        self.assertEqual(headers["X-Content-Type-Options"], "nosniff")

    def test_a_site_without_the_file_still_opens(self) -> None:
        headers, body = self.fetch("/admin/")
        self.assertEqual(body, b"<p>ok</p>")
        self.assertIsNone(headers["Content-Security-Policy"])

    def test_policy_reports_become_warnings_once(self) -> None:
        text = "Loading the script 'https://x.example/a.js' violates the following Content Security Policy directive"
        self.assertEqual(
            web_smoke.policy_warnings(["school-start-ms", text, text + "\n"]), [f"سياسة المحتوى: {text}"]
        )
        self.assertEqual(web_smoke.policy_warnings(["school-start-ms"]), [])


if __name__ == "__main__":
    unittest.main()
