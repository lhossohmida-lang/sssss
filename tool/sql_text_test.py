#!/usr/bin/env python3
"""لا قيمة تُلصق في نص SQL: كل قيمة تمرّ متغيراً (`?` و`Variable`)، وما يُلصق أسماء جداول وأعمدة من الكود نفسه.

python3 -m unittest discover -s tool -p '*_test.py'
"""

from __future__ import annotations

import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
CALL = re.compile(
    r"\b(?:customSelect|customStatement|customUpdate|customInsert|customWriteReturning|CustomExpression(?:<\w+>)?)\s*\("
)
# سطر فيه نص Dart بعلامتي اقتباس مزدوجتين، وداخله قيمة SQL بين علامتين مفردتين فيها متغير: "... = '$id' ..."
PASTED_IN_DOUBLE = re.compile(r"""^\s*(?:const\s+)?"(?:[^"\\]|\\.)*?'[^'"]*\$[^'"]*'""", re.M)
# والصيغة نفسها داخل نص بعلامتين مفردتين: '... = \'$id\' ...'
PASTED_IN_SINGLE = re.compile(r"\\'[^'\\\n]*\$[^'\\\n]*\\'")


def dart_files() -> list[Path]:
    return [
        path
        for base in ("apps", "packages")
        for path in sorted((ROOT / base).glob("*/lib/**/*.dart"))
        if not path.name.endswith(".g.dart")
    ]


def sql_argument(text: str, start: int) -> str:
    """نص استدعاء SQL من بعد قوسه حتى قوس إغلاقه، دون متغيراته."""
    depth, end = 1, start
    while end < len(text) and depth > 0:
        depth += {"(": 1, ")": -1}.get(text[end], 0)
        end += 1
    return re.split(r"\n\s*(?:variables|readsFrom|updates)\s*:", text[start:end])[0]


def pasted_values(text: str) -> list[int]:
    """أسطر استدعاءات SQL التي تُلصق فيها قيمة."""
    lines = []
    for call in CALL.finditer(text):
        sql = sql_argument(text, call.end())
        if PASTED_IN_DOUBLE.search(sql) or PASTED_IN_SINGLE.search(sql):
            lines.append(text.count("\n", 0, call.start()) + 1)
    return lines


class SqlTextTest(unittest.TestCase):
    def test_the_check_sees_a_pasted_value(self) -> None:
        for bad in (
            "db.customSelect(\n  \"SELECT 1 FROM t WHERE id = '$id'\",\n)",
            "db.customUpdate(\n  \"UPDATE t SET a = 1 \"\n  \"WHERE k = 'x:${row.id}' AND s = 1\",\n  updates: {},\n)",
            "db.customStatement('DELETE FROM t WHERE id = \\'$id\\'')",
        ):
            self.assertEqual(pasted_values(bad), [1], bad)
        for good in (
            "db.customSelect('SELECT 1 FROM \"$table\" WHERE id = ?',\n  variables: [Variable('x:$id')])",
            "db.customSelect(\n  \"SELECT a FROM t WHERE s = 'open' AND id = ?\",\n  variables: [Variable<String>('p:$id')],\n)",
        ):
            self.assertEqual(pasted_values(good), [], good)

    def test_no_value_is_pasted_into_sql(self) -> None:
        files = dart_files()
        self.assertGreater(len(files), 200)
        found = [
            f"{path.relative_to(ROOT)}:{line}"
            for path in files
            for line in pasted_values(path.read_text(encoding="utf-8"))
        ]
        self.assertEqual(found, [], "مرّر القيمة متغيراً (?) لا داخل نص SQL")


if __name__ == "__main__":
    unittest.main()
