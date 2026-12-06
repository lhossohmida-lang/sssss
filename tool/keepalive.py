#!/usr/bin/env python3
"""يبقي مشاريع Supabase المجانية حيّة: طلب قصير لكل مدرسة وللدليل يومياً، فلا يوقفها Supabase بعد أسبوع بلا نشاط.

الاستعمال (مسار keepalive، يومياً وعند الطلب):
  python3 tool/keepalive.py

المدخلات من البيئة:
  DIRECTORY_URL وDIRECTORY_ANON_KEY (أو الملف directory/public.json) كما في directory_register.py.
  DIRECTORY_SERVICE_KEY (اختياري، سرّ المستودع) أو SUPABASE_ACCESS_TOKEN يصل إلى مشروع الدليل (يُجلب به المفتاح): بمفتاح
  الدليل السرّي تُقرأ كل المدارس حتى غير المعلنة؛ دونه تُقرأ المعلنة وحدها بالمفتاح العام، وتظهر ملاحظة بذلك.

لكل مدرسة طلب `public_catalog` بمفتاحها العام (يقرأ قاعدتها فعلاً فيُحسب نشاطاً)، وإن لم تكن دالته عندها بعد (خادم قبل
الترحيل 0018) فقراءة جدول الإعدادات المحمي، فإن ردّ Postgres برفض الصلاحية فالقاعدة تعمل. الدليل نفسه يُطلب بـ`list_schools`.
فشل أي مشروع (متوقف أو محذوف أو غير مستجيب) يُفشل المسار فيصل صاحب المستودع بريد GitHub بفشل التشغيل.

لا يُطبع اسم مدرسة ولا عنوانها كاملاً (السجل عام): رقمها في الترتيب وأول أربعة أحرف من معرّف مشروعها.
"""

from __future__ import annotations

import os
import re
import sys
import time
from typing import Callable, Optional

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import directory_register as dr  # noqa: E402
import supabase_bootstrap as sb  # noqa: E402

TITLE = "keepalive"
REF = re.compile(r"^https://([a-z0-9]{20})\.supabase\.co$")
# للاختبار وحده: خادم محلي بدل supabase.co (لا يُضبط في المسار).
LOCAL = re.compile(r"^http://127\.0\.0\.1:\d+$")

Call = Callable[..., "tuple[int, object]"]


def label(index: int, url: str) -> str:
    match = REF.fullmatch(url.rstrip("/"))
    ref = match.group(1)[:4] + "…" if match else "؟"
    return f"المدرسة رقم {index} (معرّف يبدأ بـ{ref})"


def ping(url: str, key: str, function: str, call: Call, sleep: Callable[[float], None]) -> Optional[str]:
    """يطلب [function] من مشروع؛ يعيد None عند النجاح أو سبب الفشل (يُعاد الطلب مرتين عند الانقطاع)."""
    base = url.rstrip("/")
    headers = dr.admin_headers(key)
    failure = "تعذّر الاتصال بالخادم"
    for attempt in range(3):
        try:
            status, payload = call("POST", f"{base}/rest/v1/rpc/{function}", headers, {}, timeout=30)
            if status in (200, 206):
                return None
            if status == 404:
                # لا الدالة عند هذا الخادم: قراءة جدول محمي تمرّ بقاعدته (42501 «رفض الصلاحية» تعني أنها استجابت).
                status, payload = call("GET", f"{base}/rest/v1/settings?select=key&limit=1", headers, None, timeout=30)
                denied = isinstance(payload, dict) and str(payload.get("code", "")) == "42501"
                if status in (200, 206, 401, 403) or denied:
                    return None
            failure = f"رد الخادم {status}: {sb.reason(payload)}"
        except sb.ApiError as error:
            failure = str(error)
        if attempt < 2:
            sleep(5)
    return failure


def allowed(url: str, environ: dict[str, str]) -> bool:
    base = url.rstrip("/")
    return bool(REF.fullmatch(base)) or (environ.get("KEEPALIVE_ALLOW_LOCAL") == "1" and bool(LOCAL.fullmatch(base)))


def targets(environ: dict[str, str], call: Call) -> tuple[list[tuple[str, str]], list[tuple[str, str]]]:
    """(الدليل ثم المدارس) كأزواج (عنوان، مفتاح عام)، ورسائل (مستوى، نص). يرمي ApiError إن تعذّر الدليل نفسه."""
    directory_url, directory_key = dr.public_config(environ)
    if not directory_url:
        return [], [("notice", "لا دليل مدارس مضبوط: لا شيء يُبقى حيّاً")]
    notes: list[tuple[str, str]] = []
    schools: list[tuple[str, str]] = []
    try:
        service_key = dr.service_key_for(environ, directory_url).strip()
    except sb.ApiError:
        service_key = ""
    rows: object = None
    if service_key.startswith("sb_secret_") or sb.jwt_like(service_key):
        status, rows = call("POST", f"{directory_url}/rest/v1/rpc/admin_list_schools", dr.admin_headers(service_key), {})
        if status != 200 or not isinstance(rows, list):
            notes.append(
                (
                    "warning",
                    f"تعذّرت قراءة كل المدارس بمفتاح الدليل السرّي ({status}): "
                    "تُقرأ المعلنة وحدها (راجع DIRECTORY_SERVICE_KEY وطبّق ترحيل الدليل 0002)",
                )
            )
            rows = None
    else:
        notes.append(
            (
                "warning",
                "لا مفتاح سرّي للدليل (DIRECTORY_SERVICE_KEY أو رمز Supabase يصل إليه): تُبقى حيّة المدارس المعلنة وحدها، "
                "وغير المعلنة لا تُرى",
            )
        )
    if rows is None:
        status, rows = call("POST", f"{directory_url}/rest/v1/rpc/list_schools", dr.admin_headers(directory_key), {})
        if status != 200 or not isinstance(rows, list):
            raise sb.ApiError(f"تعذّرت قراءة قائمة المدارس من الدليل ({status}) {sb.reason(rows)}", status)
    for row in rows:
        if not isinstance(row, dict):
            continue
        url, key = str(row.get("url", "")), str(row.get("publishable_key", ""))
        if allowed(url, environ) and key and not key.startswith("sb_secret_"):
            schools.append((url, key))
    return [(directory_url, directory_key)] + schools, notes


def run(
    environ: dict[str, str],
    call: Call = sb.call,
    sleep: Callable[[float], None] = time.sleep,
) -> tuple[int, list[tuple[str, str]]]:
    """يعيد (رمز الخروج، رسائل (مستوى، نص))."""
    try:
        pairs, notes = targets(environ, call)
    except sb.ApiError as error:
        return 1, [("error", f"الدليل نفسه لا يستجيب: {error}")]
    if not pairs:
        return 0, notes
    failures = 0
    for index, (url, key) in enumerate(pairs):
        is_directory = index == 0
        text = "الدليل" if is_directory else label(index, url)
        reason = ping(url, key, "list_schools" if is_directory else "public_catalog", call, sleep)
        if reason is not None:
            failures += 1
            notes.append(
                (
                    "error",
                    f"{text} لا يستجيب: {reason}. إن كان متوقفاً فاستأنفه من لوحة Supabase (Restore project) "
                    "ثم أعد تشغيل هذا المسار",
                )
            )
    alive = len(pairs) - failures
    notes.append(("notice", f"الخوادم الحيّة {alive} من {len(pairs)} (الدليل و{len(pairs) - 1} مدرسة)"))
    return (1 if failures else 0), notes


def main(environ: Optional[dict[str, str]] = None) -> int:
    environ = dict(os.environ) if environ is None else environ
    if hasattr(sys.stdout, "reconfigure"):
        sys.stdout.reconfigure(encoding="utf-8")
    code, notes = run(environ)
    for level, text in notes:
        print(f"::{level} title={TITLE}::{sb.escape(text)}")
    return code


if __name__ == "__main__":
    sys.exit(main())
