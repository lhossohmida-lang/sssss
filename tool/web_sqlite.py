#!/usr/bin/env python3
"""يتحقق أن sqlite3.wasm الذي ينزّله مسار الويب هو الملف المعروف لإصدار حزمة sqlite3 المستعمل، ببصمته.

الملف يعمل في متصفح كل مستخدم ويقرأ قاعدته كلها، فلا يُنشر ملف تغيّر في مصدره. عند رفع حزمة sqlite3 نزّل ملفها من
إصدارات simolus3/sqlite3.dart، واحسب بصمته (sha256sum)، وضعها هنا مع الإصدار.

الاستعمال: python3 tool/web_sqlite.py <sqlite3.wasm>
"""

from __future__ import annotations

import hashlib
import re
import sys
from pathlib import Path

VERSION = "3.9.1"
SHA256 = "e7451780e78c56ff864fe9317a0fbcd6aeb2e8de3beba7f5efd963202f7ec3d9"

LOCK = Path(__file__).resolve().parent.parent / "pubspec.lock"


def locked_version(text: str) -> str | None:
    match = re.search(r'\n  sqlite3:\n(?:    .*\n)*?    version: "([^"]+)"', text)
    return match.group(1) if match else None


def problem(data: bytes, lock: str) -> str | None:
    """سبب الرفض، أو None."""
    used = locked_version(lock)
    if used != VERSION:
        return f"إصدار sqlite3 صار {used} والبصمة لإصدار {VERSION}: حدّث VERSION وSHA256 في tool/web_sqlite.py"
    if hashlib.sha256(data).hexdigest() != SHA256:
        return f"بصمة sqlite3.wasm ليست بصمة الإصدار {VERSION} المعروفة: لا يُنشر"
    return None


def main(argv: list[str]) -> int:
    if len(argv) != 1:
        print(__doc__)
        return 2
    found = problem(Path(argv[0]).read_bytes(), LOCK.read_text(encoding="utf-8"))
    if found:
        print(f"::error title=web-sqlite::{found}")
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
