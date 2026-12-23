"""قواعد مسارات GitHub: أقل الصلاحيات، ومدخلات التشغيل عبر env، وقائمة ما يأتي من خارج GitHub.

مسار أو إجراء جديد يخالفها يُفشل هذا الاختبار حتى يُصحَّح أو يُذكر هنا.
"""

import glob
import os
import re
import unittest

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", ".github")
WORKFLOWS = sorted(glob.glob(os.path.join(ROOT, "workflows", "*.yml")))
ACTIONS = sorted(glob.glob(os.path.join(ROOT, "actions", "*", "action.yml")))

# المهام التي تكتب في المستودع، وما تكتبه.
WRITERS = {("build.yml", "release"): {"contents": "write"}}

# إجراءات من خارج GitHub بوسومها. تُثبَّت على SHA كامل متى تُحقق منه (الوسم في تعليق)، فتُحذف من هنا.
TAGGED = {
    "denoland/setup-deno@v2",
    "reactivecircus/android-emulator-runner@v2",
    "softprops/action-gh-release@v2",
    "subosito/flutter-action@v2",
}
PINNED = re.compile(r"^[\w.-]+/[\w./-]+@[0-9a-f]{40}$")


def lines_of(path):
    with open(path, encoding="utf-8") as f:
        return f.read().split("\n")


def indent(line):
    return len(line) - len(line.lstrip())


def mapping(lines, start, parent):
    """مفاتيح الكتلة التي تلي السطر [start] (بإزاحة أكبر من [parent]) وقيمها."""
    out = {}
    for line in lines[start:]:
        if not line.strip() or line.lstrip().startswith("#"):
            continue
        if indent(line) <= parent:
            break
        key, _, value = line.strip().partition(":")
        out[key] = value.split("#")[0].strip()
    return out


def permissions(lines, level):
    """كل كتلة permissions بإزاحة [level]: (رقم سطرها، ما فيها)."""
    found = []
    for i, line in enumerate(lines):
        if indent(line) == level and re.match(r"^\s*permissions:", line):
            inline = line.split(":", 1)[1].strip()
            found.append((i, {"*": inline} if inline else mapping(lines, i + 1, level)))
    return found


def job_at(lines, index):
    """اسم المهمة التي يقع فيها السطر [index]."""
    for line in reversed(lines[:index]):
        match = re.match(r"^  ([\w-]+):\s*$", line)
        if match:
            return match.group(1)
    return None


def scripts(lines):
    """كل سطر داخل run أو script: (رقمه، نصه)."""
    i = 0
    while i < len(lines):
        match = re.match(r"^(\s*)(?:- )?(?:run|script):\s*(.*)$", lines[i])
        if not match:
            i += 1
            continue
        yield i + 1, match.group(2)
        level = len(match.group(1))
        i += 1
        if match.group(2).strip() in ("|", ">", "|-", ">-"):
            while i < len(lines) and (not lines[i].strip() or indent(lines[i]) > level):
                yield i + 1, lines[i]
                i += 1


class WorkflowRulesTest(unittest.TestCase):
    def test_the_files_are_found(self):
        self.assertGreater(len(WORKFLOWS), 10)
        self.assertTrue(ACTIONS)

    def test_every_workflow_starts_from_read_only(self):
        for path in WORKFLOWS:
            name = os.path.basename(path)
            top = permissions(lines_of(path), 0)
            self.assertEqual([p for _, p in top], [{"contents": "read"}], name)

    def test_only_the_known_jobs_may_write(self):
        writers = {}
        for path in WORKFLOWS:
            lines = lines_of(path)
            for index, granted in permissions(lines, 4):
                writers[(os.path.basename(path), job_at(lines, index))] = granted
        self.assertEqual(writers, WRITERS)

    def test_a_job_that_may_write_leaves_no_token_in_its_checkout(self):
        for (name, job), _ in WRITERS.items():
            text = "\n".join(lines_of(os.path.join(ROOT, "workflows", name)))
            body = re.search(rf"^  {job}:\n((?:    .*\n|\s*\n|  #.*\n)*)", text, re.M).group(1)
            self.assertEqual(body.count("actions/checkout@"), body.count("persist-credentials: false"), job)

    def test_values_from_outside_reach_a_script_through_env(self):
        for path in WORKFLOWS + ACTIONS:
            for number, line in scripts(lines_of(path)):
                for expression in re.findall(r"\$\{\{\s*(.*?)\s*\}\}", line):
                    if expression == "matrix.app":
                        continue  # قائمة ثابتة في الملف نفسه.
                    if path in ACTIONS and expression in ("inputs.directory", "inputs.apk-dir"):
                        continue  # إجراء محلي لا يستدعيه إلا build وrelease-smoke بقيم ثابتة.
                    self.fail(f"{os.path.relpath(path, ROOT)}:{number}: {expression}")

    def test_pull_requests_never_run_with_the_repository_secrets(self):
        for path in WORKFLOWS:
            text = "\n".join(lines_of(path))
            self.assertNotIn("pull_request_target", text, path)
            self.assertNotIn("workflow_run", text, path)
            if re.search(r"^  pull_request:", text, re.M):
                self.assertNotIn("secrets.", text, path)

    def test_actions_from_outside_github_are_known(self):
        tagged = set()
        for path in WORKFLOWS + ACTIONS:
            for line in lines_of(path):
                match = re.match(r"^\s*(?:- )?uses:\s*(\S+)", line)
                if not match or match.group(1).startswith(("./", "actions/")):
                    continue
                if not PINNED.match(match.group(1)):
                    tagged.add(match.group(1))
        self.assertEqual(tagged, TAGGED)


if __name__ == "__main__":
    unittest.main()
