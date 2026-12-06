#!/usr/bin/env python3
"""يضبط ترخيص مدرسة في دليل المدارس أو يعرض تراخيص المدارس (مفتاح الدليل السرّي وحده).

الاستعمال (مسار school-license):
  python3 tool/school_license.py set      # SCHOOL_SLUG وLICENSE_STATE وLICENSE_DAYS (للعربون)
  python3 tool/school_license.py list     # حالة كل المدارس

الحالات:
  perpetual  المدرسة دفعت الثمن كاملاً: لا يظهر لها دفع ولا تتوقف تطبيقاتها أبداً.
  deposit    دفعت العربون: تعمل LICENSE_DAYS يوماً (الافتراضي 30) من الآن ثم تتوقف تطبيقاتها حتى يُضبط perpetual.

المفتاح السرّي من DIRECTORY_SERVICE_KEY (سرّ المستودع) أو يُجلب برمز Supabase الذي يصل إلى مشروع الدليل. لا يُطبع أي سرّ،
ولا اسم مدرسة ولا هاتف (السجل عام): المعرّف المختصر وحالته وموعده فقط.
"""

from __future__ import annotations

import datetime as dt
import os
import sys
from typing import Callable, Optional

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import directory_register as dr  # noqa: E402
import supabase_bootstrap as sb  # noqa: E402

TITLE = "school-license"
STATES = ("perpetual", "deposit")
DEFAULT_DAYS = 30
MAX_DAYS = 400

Call = Callable[..., "tuple[int, object]"]
Notes = list[tuple[str, str]]


def setup(environ: dict[str, str]) -> tuple[Optional[tuple[str, str]], Notes]:
    """(عنوان الدليل ومفتاحه السرّي) أو None مع رسائل الخطأ."""
    url, _ = dr.public_config(environ)
    if not url:
        return None, [("error", "لا دليل مدارس مضبوط (DIRECTORY_URL أو directory/public.json)")]
    try:
        key = dr.service_key_for(environ, url)
    except sb.ApiError as error:
        return None, [("error", f"تعذّر جلب مفتاح الدليل السرّي: {error}")]
    if not (key.startswith("sb_secret_") or sb.jwt_like(key)):
        return None, [
            (
                "error",
                "لا مفتاح سرّي للدليل: ضع سرّ المستودع DIRECTORY_SERVICE_KEY، "
                "أو رمز Supabase يصل إلى مشروع الدليل في Environment المدرسة",
            )
        ]
    return (url, key), []


def set_license(environ: dict[str, str], call: Call = sb.call, now: Optional[dt.datetime] = None) -> tuple[int, Notes]:
    slug = environ.get("SCHOOL_SLUG", "").strip()
    state = environ.get("LICENSE_STATE", "").strip()
    if not slug:
        return 1, [("error", "SCHOOL_SLUG مطلوب (اسم المدرسة المختصر)")]
    if state not in STATES:
        return 1, [("error", "LICENSE_STATE يجب أن يكون perpetual أو deposit")]
    days_text = environ.get("LICENSE_DAYS", "").strip() or str(DEFAULT_DAYS)
    if not days_text.isdigit() or not 1 <= int(days_text) <= MAX_DAYS:
        return 1, [("error", f"LICENSE_DAYS عدد أيام بين 1 و{MAX_DAYS}")]
    ready, notes = setup(environ)
    if ready is None:
        return 1, notes
    url, key = ready
    until: Optional[str] = None
    if state == "deposit":
        moment = (now or dt.datetime.now(dt.timezone.utc)) + dt.timedelta(days=int(days_text))
        until = moment.replace(microsecond=0).isoformat()
    try:
        status, payload = call(
            "POST",
            f"{url}/rest/v1/rpc/set_school_license",
            dr.admin_headers(key),
            {"p_slug": slug, "p_state": state, "p_until": until},
        )
    except sb.ApiError as error:
        return 1, [("error", f"تعذّر الاتصال بالدليل: {error}")]
    if status in (401, 403):
        return 1, [("error", "الدليل رفض المفتاح السرّي: راجع DIRECTORY_SERVICE_KEY")]
    if status == 404:
        return 1, [("error", "الدالة set_school_license غير موجودة: شغّل directory-deploy لتطبيق ترحيل الترخيص")]
    if status != 200 or not isinstance(payload, dict):
        return 1, [("error", f"رفض الدليل الضبط ({status}): {sb.reason(payload)}")]
    when = f" حتى {payload.get('until')}" if payload.get("until") else ""
    return 0, [("notice", f"ضُبط ترخيص «{payload.get('slug')}»: {payload.get('state')}{when}")]


def list_licenses(environ: dict[str, str], call: Call = sb.call) -> tuple[int, Notes]:
    ready, notes = setup(environ)
    if ready is None:
        return 1, notes
    url, key = ready
    try:
        status, rows = call("POST", f"{url}/rest/v1/rpc/admin_list_schools", dr.admin_headers(key), {})
    except sb.ApiError as error:
        return 1, [("error", f"تعذّر الاتصال بالدليل: {error}")]
    if status == 404:
        return 1, [("error", "الدالة admin_list_schools غير موجودة: شغّل directory-deploy لتطبيق ترحيل الترخيص")]
    if status != 200 or not isinstance(rows, list):
        return 1, [("error", f"رفض الدليل القراءة ({status}): {sb.reason(rows)}")]
    lines = []
    for row in rows:
        if not isinstance(row, dict):
            continue
        until = f" حتى {row.get('license_until')}" if row.get("license_until") else ""
        lines.append(f"{row.get('slug')}: {row.get('license_state')}{until}")
    return 0, [("notice", f"{len(lines)} مدرسة: " + "؛ ".join(lines))]


def main(argv: list[str], environ: Optional[dict[str, str]] = None) -> int:
    environ = dict(os.environ) if environ is None else environ
    if len(argv) != 2 or argv[1] not in ("set", "list"):
        print("الاستعمال: school_license.py set|list", file=sys.stderr)
        return 2
    if hasattr(sys.stdout, "reconfigure"):
        sys.stdout.reconfigure(encoding="utf-8")
    code, notes = (set_license if argv[1] == "set" else list_licenses)(environ)
    for level, text in notes:
        print(f"::{level} title={TITLE}::{sb.escape(text)}")
    return code


if __name__ == "__main__":
    sys.exit(main(sys.argv))
