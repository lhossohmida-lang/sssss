#!/usr/bin/env python3
"""رؤوس Cloudflare Pages (web_site/_headers) كما يفهمها الموقع: يقرأ الملف ويعطي رؤوس كل مسار.

يستعمله اختبار الدخان (tool/web_smoke.py) فيُختبر الموقع محلياً بالرؤوس نفسها التي يُنشر بها، ويستعمله
tool/web_headers_test.py للتحقق من القواعد.

الاستعمال:
  python3 tool/web_headers.py <مجلد الموقع> </admin/>     رؤوس مسار واحد
  python3 tool/web_headers.py hash <ملف html>            بصمات الأكواد المضمّنة في الصفحة (لـscript-src)
"""

from __future__ import annotations

import base64
import hashlib
import re
import sys
from dataclasses import dataclass, field
from pathlib import Path

# حدّا Cloudflare Pages: السطر الأطول منهما والقاعدة الزائدة عنه يُهمَلان عند النشر.
MAX_LINE = 2000
MAX_RULES = 100

INLINE_SCRIPT = re.compile(r"<script(?P<attributes>[^>]*)>(?P<code>.*?)</script>", re.S | re.I)


@dataclass
class HeaderRule:
    pattern: str
    headers: list[tuple[str, str]] = field(default_factory=list)

    def matches(self, path: str) -> bool:
        parts = [re.escape(part) for part in self.pattern.split("*")]
        return re.fullmatch(".*".join(parts), path) is not None


def parse(text: str) -> list[HeaderRule]:
    """سطر بلا مسافة في أوله مسار، وما تحته بمسافة رؤوسه؛ و# تعليق."""
    rules: list[HeaderRule] = []
    for number, line in enumerate(text.splitlines(), 1):
        if not line.strip() or line.lstrip().startswith("#"):
            continue
        if len(line) > MAX_LINE:
            raise ValueError(f"السطر {number} أطول من {MAX_LINE} حرف")
        if not line[0].isspace():
            rules.append(HeaderRule(line.strip()))
            continue
        name, separator, value = line.strip().partition(":")
        if not separator or not value.strip() or not rules:
            raise ValueError(f"السطر {number} ليس رأساً صالحاً")
        rules[-1].headers.append((name.strip(), value.strip()))
    if len(rules) > MAX_RULES:
        raise ValueError(f"القواعد أكثر من {MAX_RULES}")
    return rules


def headers_for(rules: list[HeaderRule], path: str) -> dict[str, str]:
    """رؤوس المسار من كل القواعد التي تطابقه؛ والرأس المكرّر تُجمع قيمه بفاصلة كما في Cloudflare."""
    result: dict[str, str] = {}
    for rule in rules:
        if not rule.matches(path):
            continue
        for name, value in rule.headers:
            known = next((key for key in result if key.lower() == name.lower()), None)
            if known is None:
                result[name] = value
            else:
                result[known] = f"{result[known]}, {value}"
    return result


def directives(policy: str) -> dict[str, list[str]]:
    """سياسة CSP مقسّمة: اسم التوجيه وقيمه."""
    result: dict[str, list[str]] = {}
    for part in policy.split(";"):
        words = part.split()
        if words:
            result.setdefault(words[0].lower(), words[1:])
    return result


def script_hash(code: str) -> str:
    digest = hashlib.sha256(code.encode("utf-8")).digest()
    return f"'sha256-{base64.b64encode(digest).decode('ascii')}'"


def inline_scripts(html: str) -> list[str]:
    """الأكواد المكتوبة داخل الصفحة نفسها (لا التي لها src)."""
    return [
        match["code"]
        for match in INLINE_SCRIPT.finditer(html)
        if not re.search(r"\ssrc\s*=", match["attributes"], re.I)
    ]


def main(argv: list[str]) -> int:
    if len(argv) != 2:
        print(__doc__)
        return 2
    if argv[0] == "hash":
        for code in inline_scripts(Path(argv[1]).read_text(encoding="utf-8")):
            print(script_hash(code))
        return 0
    rules = parse((Path(argv[0]) / "_headers").read_text(encoding="utf-8"))
    for name, value in headers_for(rules, argv[1]).items():
        print(f"{name}: {value}")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
