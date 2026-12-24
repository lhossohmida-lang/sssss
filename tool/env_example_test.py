"""`.env.example` يذكر كل إعداد تقرؤه دوال الخادم، بلا أي قيمة، والملفات التي تحمل القيم لا تدخل المستودع."""

from __future__ import annotations

import re
import subprocess
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
LINES = (ROOT / ".env.example").read_text(encoding="utf-8").splitlines()


class EnvExampleTest(unittest.TestCase):
    def test_holds_names_only(self) -> None:
        for line in LINES:
            if line and not line.startswith("#"):
                self.assertRegex(line, r"^[A-Z][A-Z0-9_]*=$", "اسم بلا قيمة")

    def test_names_every_setting_the_functions_read(self) -> None:
        named = {line[:-1] for line in LINES if line.endswith("=")}
        read = {
            name
            for path in (ROOT / "supabase/functions").rglob("*.ts")
            if not path.name.endswith("_test.ts")
            for name in re.findall(r'(?:Deno\.env\.get|envObject)\("([A-Z0-9_]+)"\)', path.read_text(encoding="utf-8"))
        }
        self.assertGreater(len(read), 10)
        self.assertEqual(sorted(read - named), [])

    def test_real_values_stay_out_of_the_repository(self) -> None:
        for name in (".env", ".env.local", ".env.production", "apps/admin/.env", "key.jks", "service-account.json"):
            code = subprocess.run(["git", "check-ignore", "-q", name], cwd=ROOT, check=False).returncode
            self.assertEqual(code, 0, f"{name} غير مستثنى في .gitignore")
        tracked = subprocess.run(["git", "ls-files"], cwd=ROOT, capture_output=True, text=True, check=True).stdout
        self.assertEqual([p for p in tracked.splitlines() if re.search(r"(^|/)\.env(?!\.example$)", p)], [])


if __name__ == "__main__":
    unittest.main()
