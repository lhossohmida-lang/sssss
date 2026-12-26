import contextlib
import hashlib
import io
import json
import struct
import tempfile
import unittest
from pathlib import Path

import apk_smoke as smoke

CRASH = (
    "11-16 12:00:01.100  1234  1234 E AndroidRuntime: FATAL EXCEPTION: main\n"
    "11-16 12:00:01.100  1234  1234 E AndroidRuntime: Process: dz.school.admin, PID: 1234\n"
    "11-16 12:00:01.100  1234  1234 E AndroidRuntime: java.lang.IllegalStateException: Default FirebaseApp is not initialized\n"
    "11-16 12:00:01.100  1234  1234 E AndroidRuntime: \tat com.example.Foo.bar(Foo.java:1)\n"
)
DUMPSYS = (
    "ACTIVITY MANAGER ACTIVITIES (dumpsys activity activities)\n"
    "  topResumedActivity=ActivityRecord{12f3d71 u0 dz.school.admin/.MainActivity t12}\n"
    "  ResumedActivity: ActivityRecord{12f3d71 u0 dz.school.admin/.MainActivity t12}\n"
)
XML = (
    "<?xml version='1.0' encoding='UTF-8' standalone='yes' ?>"
    '<hierarchy rotation="0">'
    '<node text="" content-desc="ربط التطبيق بمدرستك" class="android.view.View"/>'
    '<node text="الصق الرمز" content-desc="" class="android.widget.EditText"/>'
    '<node text="الصق الرمز" content-desc="" class="android.widget.EditText"/>'
    "</hierarchy>UI hierchary dumped to: /sdcard/smoke_ui.xml"
)


def screen(*texts: str) -> str:
    """شجرة واجهة فيها هذه النصوص بالترتيب."""
    nodes = "".join(f'<node text="{text}" content-desc="" class="android.view.View"/>' for text in texts)
    return f"<?xml version='1.0' ?><hierarchy>{nodes}</hierarchy>"


# الشاشات الأولى كما ظهرت فعلاً على محاكي Android لبناء preview-10 الذي يضمّن دليل المدارس (قبل أن تُسجَّل فيه مدرسة).
ADMIN_DIRECTORY_XML = screen(
    "الإدارة", "تسجيل الدخول", "أدخل اسمك وكلمة السر. صاحب المدرسة يكتب رقم هاتفه.", "رقم الهاتف", "كلمة السر"
)
TEACHER_DIRECTORY_XML = screen(
    "الأستاذ",
    "اختر مدرستك",
    "اضغط المدرسة التي تنتسب إليها، ثم سجّل الدخول باسمك وكلمة السر.",
    "لا توجد مدارس في القائمة بعد. اطلب من مدرستك تفعيل التطبيق.",
    "تحديث",
)
STUDENT_DIRECTORY_XML = screen("وليّ التلميذ", "اختر مدرستك", "لا توجد مدارس في القائمة بعد.", "تحديث")


def raw_screen(colors: int, width: int = 40, height: int = 30) -> bytes:
    """لقطة خام: رأس من 4 أعداد صحيحة (واجهة Android 12+) ثم بكسلات تتناوب بين [colors] لوناً."""
    header = struct.pack("<IIII", width, height, 1, 0)
    palette = [bytes([i * 10 % 256, i * 20 % 256, i * 30 % 256, 255]) for i in range(max(colors, 1))]
    return header + b"".join(palette[i % len(palette)] for i in range(width * height))


class FakeAdb:
    def __init__(
        self,
        install="Performing Streamed Install\nSuccess\n",
        launch="Events injected: 1\n",
        pid="4242\n",
        logcat="",
        dumpsys=DUMPSYS,
        raw=None,
        xml=XML,
    ):
        self.install_output = install
        self.launch = launch
        self.pid = pid
        self.logcat = logcat
        self.dumpsys = dumpsys
        self.raw = raw if raw is not None else raw_screen(8)
        # قائمة: كل قراءة للشاشة تأخذ التالية، وتبقى الأخيرة.
        self.xml = list(xml) if isinstance(xml, (list, tuple)) else [xml]
        self.calls = []

    def uninstall(self, package):
        self.calls.append(("uninstall", package))

    def install(self, apk):
        self.calls.append(("install", apk))
        return self.install_output

    def logcat_clear(self):
        self.calls.append(("logcat_clear",))

    def logcat_dump(self):
        return self.logcat

    def shell(self, *args, timeout=60):
        self.calls.append(("shell",) + args)
        head = args[0]
        if head == "monkey":
            return self.launch
        if head == "pidof":
            return self.pid
        if head == "dumpsys":
            return self.dumpsys
        if head == "cat":
            return self.xml.pop(0) if len(self.xml) > 1 else self.xml[0]
        return ""

    def screencap_raw(self):
        return self.raw

    def screencap_png(self):
        return b"\x89PNG-fake"


class PureFunctionsTest(unittest.TestCase):
    def test_parse_pid(self):
        self.assertEqual(smoke.parse_pid("1234\n"), 1234)
        self.assertEqual(smoke.parse_pid("1234 5678\n"), 1234)
        self.assertIsNone(smoke.parse_pid(""))
        self.assertIsNone(smoke.parse_pid("pidof: not found"))

    def test_resumed_package(self):
        self.assertEqual(smoke.resumed_package(DUMPSYS), "dz.school.admin")
        self.assertIsNone(smoke.resumed_package("nothing here"))
        launcher = "  topResumedActivity=ActivityRecord{ab12 u0 com.google.android.apps.nexuslauncher/.NexusLauncherActivity t1}\n"
        self.assertEqual(smoke.resumed_package(launcher), "com.google.android.apps.nexuslauncher")

    def test_crash_reasons_finds_the_exception_of_our_package(self):
        reasons = smoke.crash_reasons(CRASH, "dz.school.admin")
        self.assertEqual(len(reasons), 1)
        self.assertIn("FirebaseApp", reasons[0])

    def test_crash_reasons_ignores_other_packages_and_quiet_logs(self):
        self.assertEqual(smoke.crash_reasons(CRASH, "dz.school.teacher"), [])
        self.assertEqual(smoke.crash_reasons("I ActivityManager: Start proc dz.school.admin\n", "dz.school.admin"), [])

    def test_crash_reasons_anr_and_native_signal(self):
        anr = "11-16 12:00:01.100  500  600 E ActivityManager: ANR in dz.school.student (dz.school.student/.MainActivity)\n"
        self.assertEqual(len(smoke.crash_reasons(anr, "dz.school.student")), 1)
        native = "11-16 12:00:01.100  900  900 F libc: Fatal signal 11 (SIGSEGV), code 1 in tid 900 (1.ui), pid 900 (dz.school.teacher)\n"
        self.assertEqual(len(smoke.crash_reasons(native, "dz.school.teacher")), 1)
        self.assertEqual(smoke.crash_reasons(native, "dz.school.admin"), [])

    def test_hierarchy_and_texts(self):
        xml = smoke.extract_hierarchy(XML)
        self.assertTrue(xml.startswith("<?xml"))
        self.assertTrue(xml.endswith("</hierarchy>"))
        self.assertEqual(smoke.ui_texts(xml), ["ربط التطبيق بمدرستك", "الصق الرمز"])
        self.assertEqual(smoke.extract_hierarchy("no xml"), "")
        self.assertEqual(smoke.ui_texts(""), [])
        self.assertEqual(smoke.ui_texts("<hierarchy><node"), [])

    def test_distinct_colors(self):
        self.assertEqual(smoke.distinct_colors(raw_screen(1)), 1)
        self.assertGreaterEqual(smoke.distinct_colors(raw_screen(8)), 8)
        self.assertEqual(smoke.distinct_colors(b""), 0)
        self.assertEqual(smoke.distinct_colors(raw_screen(8)[:-100]), 0)
        # رأس من 3 أعداد (قبل Android 12)
        short = struct.pack("<III", 4, 4, 1) + bytes(range(64))
        self.assertGreater(smoke.distinct_colors(short), 1)

    def test_escape(self):
        self.assertEqual(smoke.escape("a%b\nc\r"), "a%25b%0Ac%0D")

    def test_first_screens_follow_whether_the_build_embeds_the_directory(self):
        self.assertEqual(smoke.first_screens("admin", True), ["أدخل اسمك وكلمة السر"])
        self.assertEqual(smoke.first_screens("teacher", True), ["أدخل اسمك وكلمة السر", "اختر مدرستك"])
        self.assertEqual(smoke.first_screens("student", False), ["ربط التطبيق بمدرستك"])
        self.assertEqual(smoke.first_screens("student", None), ["ربط التطبيق بمدرستك", "أدخل اسمك وكلمة السر", "اختر مدرستك"])

    def test_the_directory_switch_comes_from_the_environment(self):
        self.assertIs(smoke.directory_expectation({"SMOKE_DIRECTORY": "1"}), True)
        self.assertIs(smoke.directory_expectation({"SMOKE_DIRECTORY": " 0\n"}), False)
        for unset in ({}, {"SMOKE_DIRECTORY": ""}, {"SMOKE_DIRECTORY": "yes"}):
            self.assertIsNone(smoke.directory_expectation(unset))


class SmokeAppTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.out = Path(self.tmp.name) / "out"
        self.sleeps = []

    def smoke(self, adb, settle=10, app="admin", directory=None):
        return smoke.smoke_app(
            adb,
            app,
            f"dz.school.{app}",
            Path(f"school-{app}.apk"),
            self.out,
            sleep=self.sleeps.append,
            settle=settle,
            poll=5,
            directory=directory,
        )

    def smoke_xml(self, xml, app="admin", directory=None):
        return self.smoke(FakeAdb(xml=xml, dumpsys=DUMPSYS.replace("admin", app)), app=app, directory=directory)

    def test_a_healthy_app_passes_and_leaves_a_screenshot(self):
        adb = FakeAdb()
        outcome = self.smoke(adb)
        self.assertTrue(outcome.ok, outcome.problems)
        self.assertEqual(outcome.pid, 4242)
        self.assertEqual(outcome.resumed, "dz.school.admin")
        self.assertGreaterEqual(outcome.colors, 5)
        self.assertEqual(outcome.texts, ["ربط التطبيق بمدرستك", "الصق الرمز"])
        self.assertEqual((self.out / "admin.png").read_bytes(), b"\x89PNG-fake")
        self.assertEqual(self.sleeps, [5, 5])
        self.assertIn(("shell", "am", "force-stop", "dz.school.admin"), adb.calls)
        # يُمسح التثبيت السابق أولاً وتُمنح الصلاحيات عند التثبيت
        self.assertEqual(adb.calls[0], ("uninstall", "dz.school.admin"))

    def test_install_failure_stops_before_launching(self):
        adb = FakeAdb(install="Failure [INSTALL_FAILED_NO_MATCHING_ABIS]\n")
        outcome = self.smoke(adb)
        self.assertFalse(outcome.installed)
        self.assertIn("INSTALL_FAILED_NO_MATCHING_ABIS", outcome.problems[0])
        self.assertFalse(any(call[:2] == ("shell", "monkey") for call in adb.calls))

    def test_launch_failure(self):
        outcome = self.smoke(FakeAdb(launch="** No activities found to run, monkey aborted.\n"))
        self.assertTrue(outcome.installed)
        self.assertIn("تعذّر تشغيل التطبيق", outcome.problems[0])

    def test_a_crash_is_reported_and_stops_waiting(self):
        outcome = self.smoke(FakeAdb(logcat=CRASH, pid=""), settle=30)
        self.assertFalse(outcome.ok)
        self.assertTrue(any("FirebaseApp" in p for p in outcome.problems))
        self.assertEqual(self.sleeps, [5])  # لم ينتظر بقية المهلة
        self.assertTrue(any("العملية انتهت" in p for p in outcome.problems))

    def test_a_process_that_dies_silently(self):
        outcome = self.smoke(FakeAdb(pid=""))
        self.assertTrue(any("العملية انتهت" in p for p in outcome.problems))

    def test_wrong_foreground_app(self):
        launcher = "  topResumedActivity=ActivityRecord{ab12 u0 com.android.launcher3/.Launcher t1}\n"
        outcome = self.smoke(FakeAdb(dumpsys=launcher))
        self.assertTrue(any("ليست التطبيق" in p and "launcher3" in p for p in outcome.problems))

    def test_blank_screen(self):
        outcome = self.smoke(FakeAdb(raw=raw_screen(1)))
        self.assertTrue(any("فارغة" in p for p in outcome.problems))

    def test_a_system_not_responding_dialog_is_closed_then_the_app_is_checked(self):
        dialog = (
            "<?xml version='1.0' ?><hierarchy>"
            '<node text="Pixel Launcher isn\'t responding" content-desc="" bounds="[60,800][1020,900]"/>'
            '<node text="Close app" content-desc="" bounds="[60,950][1020,1050]"/>'
            '<node text="Wait" content-desc="" bounds="[60,1100][1020,1200]"/>'
            "</hierarchy>"
        )
        adb = FakeAdb(xml=[dialog, XML])
        outcome = self.smoke(adb)
        self.assertTrue(outcome.ok, outcome.problems)
        # «Close app» يُنهي التطبيق العالق فلا تعود نافذته (أفضل من «Wait»).
        self.assertIn(("shell", "input", "tap", "540", "1000"), adb.calls)
        self.assertEqual(outcome.texts, ["ربط التطبيق بمدرستك", "الصق الرمز"])
        self.assertTrue(any("Pixel Launcher" in note for note in outcome.notes))

    def test_a_dialog_that_never_closes_still_fails(self):
        stuck = (
            "<?xml version='1.0' ?><hierarchy>"
            '<node text="System UI isn\'t responding" content-desc=""/>'
            "</hierarchy>"
        )
        adb = FakeAdb(xml=stuck)
        outcome = self.smoke(adb)
        self.assertFalse(outcome.ok)
        self.assertEqual(
            sum(1 for c in adb.calls if c[:3] == ("shell", "am", "broadcast")), 3
        )

    def test_an_unexpected_first_screen_fails(self):
        error_screen = (
            "<?xml version='1.0' ?><hierarchy>"
            '<node text="تعذّر التحميل" content-desc="" class="android.view.View"/>'
            '<node text="إعادة المحاولة" content-desc="" class="android.view.View"/>'
            "</hierarchy>"
        )
        outcome = self.smoke(FakeAdb(xml=error_screen))
        self.assertTrue(any("الشاشة الأولى" in p and "تعذّر التحميل" in p for p in outcome.problems), outcome.problems)

    def test_a_build_with_the_directory_opens_on_its_own_screens(self):
        # الإدارة على تسجيل الدخول بالهاتف، والأستاذ والتلميذ على اختيار المدرسة (لا رمز ربط).
        for app, xml in (
            ("admin", ADMIN_DIRECTORY_XML),
            ("teacher", TEACHER_DIRECTORY_XML),
            ("student", STUDENT_DIRECTORY_XML),
            ("teacher", ADMIN_DIRECTORY_XML),
            ("student", ADMIN_DIRECTORY_XML),
        ):
            outcome = self.smoke_xml(xml, app=app, directory=True)
            self.assertTrue(outcome.ok, (app, outcome.problems))

    def test_the_pairing_screen_fails_a_build_that_embeds_the_directory(self):
        outcome = self.smoke_xml(XML, directory=True)
        self.assertTrue(any("الشاشة الأولى" in p and "أدخل اسمك وكلمة السر" in p for p in outcome.problems), outcome.problems)

    def test_the_directory_screens_fail_a_build_without_the_directory(self):
        outcome = self.smoke_xml(TEACHER_DIRECTORY_XML, app="teacher", directory=False)
        self.assertTrue(any("الشاشة الأولى" in p and "ربط التطبيق بمدرستك" in p for p in outcome.problems), outcome.problems)
        self.assertTrue(self.smoke_xml(XML, directory=False).ok)

    def test_an_unknown_build_accepts_either_first_screen(self):
        # ملفات منشورة سابقاً (release-smoke): لا يُعرف أضمّنت الدليل أم لا.
        self.assertTrue(self.smoke_xml(XML).ok)
        self.assertTrue(self.smoke_xml(ADMIN_DIRECTORY_XML).ok)
        self.assertFalse(self.smoke_xml(screen("تعذّر التحميل")).ok)

    def test_an_error_screen_still_fails_with_the_directory(self):
        outcome = self.smoke_xml(screen("تعذّر الاتصال", "إعادة المحاولة"), app="student", directory=True)
        self.assertTrue(any("اختر مدرستك" in p and "تعذّر الاتصال" in p for p in outcome.problems), outcome.problems)

    def test_a_missing_ui_tree_is_not_a_failure(self):
        outcome = self.smoke(FakeAdb(xml="ERROR: null root node returned by UiTestAutomationBridge."))
        self.assertTrue(outcome.ok, outcome.problems)
        self.assertEqual(outcome.texts, [])


class RunAndReportTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)
        self.apks = self.root / "apks"
        self.apks.mkdir()

    def test_run_reports_missing_files_and_writes_the_summary(self):
        (self.apks / "school-admin.apk").write_bytes(b"apk")
        out = self.root / "out"
        with contextlib.redirect_stdout(io.StringIO()):
            code = smoke.run(self.apks, out, adb=FakeAdb(), sleep=lambda _s: None, settle=5)
        self.assertEqual(code, 1)
        data = json.loads((out / "summary.json").read_text(encoding="utf-8"))
        self.assertEqual([item["app"] for item in data], ["admin", "teacher", "student"])
        self.assertEqual(data[0]["problems"], [])
        self.assertIn("school-teacher.apk", data[1]["problems"][0])

    def test_run_quiets_system_error_dialogs_first(self):
        adb = FakeAdb()
        with contextlib.redirect_stdout(io.StringIO()):
            smoke.run(self.apks, self.root / "out", adb=adb, sleep=lambda _s: None, settle=5)
        self.assertEqual(adb.calls[0], ("shell", "settings", "put", "global", "hide_error_dialogs", "1"))
        self.assertIn(("shell", "settings", "put", "secure", "anr_show_background", "0"), adb.calls)

    def test_run_succeeds_when_every_app_is_healthy(self):
        for name in ("school-admin.apk", "school-teacher.apk", "school-student.apk"):
            (self.apks / name).write_bytes(b"apk")
        out = self.root / "out"

        class PerAppAdb(FakeAdb):
            """كل تطبيق يظهر في المقدمة بعد تثبيته."""

            current = ""

            def install(self, apk):
                self.current = {
                    "school-admin.apk": "dz.school.admin",
                    "school-teacher.apk": "dz.school.teacher",
                    "school-student.apk": "dz.school.student",
                }[Path(apk).name]
                return super().install(apk)

            def shell(self, *args, timeout=60):
                if args[0] == "dumpsys":
                    return "  topResumedActivity=ActivityRecord{1 u0 %s/.MainActivity t1}\n" % self.current
                return super().shell(*args, timeout=timeout)

        with contextlib.redirect_stdout(io.StringIO()):
            code = smoke.run(self.apks, out, adb=PerAppAdb(), sleep=lambda _s: None, settle=5)
        self.assertEqual(code, 0)

    def test_an_exception_in_one_app_does_not_stop_the_others(self):
        for name in ("school-admin.apk", "school-teacher.apk", "school-student.apk"):
            (self.apks / name).write_bytes(b"apk")

        class Broken(FakeAdb):
            def install(self, apk):
                if apk.endswith("school-teacher.apk"):
                    raise TimeoutError("adb hung")
                return super().install(apk)

        with contextlib.redirect_stdout(io.StringIO()):
            code = smoke.run(self.apks, self.root / "out", adb=Broken(), sleep=lambda _s: None, settle=5)
        data = json.loads((self.root / "out" / "summary.json").read_text(encoding="utf-8"))
        self.assertEqual(code, 1)
        self.assertIn("خطأ أثناء الفحص", data[1]["problems"][0])
        self.assertEqual(len(data), 3)

    def test_report_prints_notices_and_errors(self):
        summary = self.root / "summary.json"
        smoke.write_summary(
            summary,
            [
                smoke.Outcome("admin", "dz.school.admin", True, 7, "dz.school.admin", 9, ["ربط التطبيق بمدرستك"]),
                smoke.Outcome("teacher", "dz.school.teacher", True, None, None, 1, [], ["انهيار\nسطر ثانٍ"]),
            ],
        )
        buffer = io.StringIO()
        with contextlib.redirect_stdout(buffer):
            code = smoke.report(summary)
        out = buffer.getvalue()
        self.assertEqual(code, 1)
        self.assertIn("::notice title=apk-smoke-admin::ok pid=7", out)
        self.assertIn("ربط التطبيق بمدرستك", out)
        self.assertIn("::error title=apk-smoke-teacher::انهيار%0Aسطر ثانٍ", out)

    def test_report_without_a_summary_fails(self):
        buffer = io.StringIO()
        with contextlib.redirect_stdout(buffer):
            code = smoke.report(self.root / "missing.json")
        self.assertEqual(code, 1)
        self.assertIn("::error title=apk-smoke::", buffer.getvalue())


class DigestTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.dir = Path(self.tmp.name)
        self.release = {"assets": []}
        for _app, _package, name in smoke.APPS:
            data = name.encode()
            (self.dir / name).write_bytes(data)
            self.release["assets"].append(
                {"name": name, "size": len(data), "digest": "sha256:" + hashlib.sha256(data).hexdigest()}
            )

    def test_matching_files_have_no_problems(self):
        self.assertEqual(smoke.digest_problems(self.dir, self.release), [])

    def test_a_changed_file_is_caught(self):
        (self.dir / "school-student.apk").write_bytes(b"tampered")
        found = smoke.digest_problems(self.dir, self.release)
        self.assertTrue(any("school-student.apk" in p and "البصمة" in p for p in found))

    def test_missing_asset_and_missing_file(self):
        self.release["assets"].pop()
        (self.dir / "school-admin.apk").unlink()
        found = smoke.digest_problems(self.dir, self.release)
        self.assertTrue(any("school-student.apk: ليس في الإصدار" in p for p in found))
        self.assertTrue(any("school-admin.apk: لم يُنزَّل" in p for p in found))

    def test_unreadable_release(self):
        self.assertEqual(smoke.digest_problems(self.dir, None), ["الإصدار غير موجود أو تعذّرت قراءته"])


if __name__ == "__main__":
    unittest.main()
