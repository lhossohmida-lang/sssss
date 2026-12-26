#!/usr/bin/env python3
"""يسجّل مدرسة في دليل المدارس ويصدّر مفتاح تسجيلها لخطوات مسار النشر التالية.

الاستعمال:
  python3 tool/directory_register.py register   # يسجّل مدرسة (مسار supabase-deploy)
  python3 tool/directory_register.py logins     # يربط خادم المدرسة بالدليل ليبعث بصمات أسماء الدخول (0014 و0029)
  python3 tool/directory_register.py verify     # يفحص الدليل بمفتاحه العام (مسار directory-deploy)

المدخلات من البيئة:
  DIRECTORY_URL وDIRECTORY_ANON_KEY (عنوان الدليل ومفتاحه العام، وهما عامّان): يُؤخذان من البيئة إن وُجدا وإلا من
  ملف المستودع `directory/public.json` الذي يُنشئه مسار directory-deploy. دون عنوان لا يحدث شيء (مدرسة بلا دليل).
  DIRECTORY_SERVICE_KEY (مفتاح الدليل السرّي): من البيئة إن وُجد، وإلا يُجلب في أثناء التشغيل بالرمز الشخصي
  SUPABASE_ACCESS_TOKEN (Management API) فلا يلزم حفظه في أسرار المستودع.
  SCHOOL_SLUG (اسم Environment المدرسة) وSCHOOL_NAME (اسمها الظاهر، وإلا الاسم المختصر) وSCHOOL_LISTED
  (true|false، الافتراضي true)، وSUPABASE_URL وSUPABASE_ANON_KEY (خادم المدرسة ومفتاحه العام)
  وOWNER_PHONE (رقم المالك ليعرف تطبيق الإدارة مدرسته منه).

يولّد مفتاح تسجيل عشوائياً لهذه المدرسة: يحفظ الدليل بصمته، ويُصدَّر المفتاح نفسه إلى GITHUB_ENV باسم
DIRECTORY_REGISTER_KEY (بعد إخفائه من السجل) ليضعه المسار في أسرار دوال المدرسة؛ بذلك تسجّل دالة
إنشاء الحسابات أرقام العمال الجدد في الدليل. لا يُطبع أي سرّ؛ الرسائل فيها الأسباب فقط.
"""

from __future__ import annotations

import json
import os
import re
import secrets as randomness
import sys
from typing import Optional

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import supabase_bootstrap as sb  # noqa: E402

SLUG = re.compile(r"^[a-z0-9][a-z0-9-]{0,38}[a-z0-9]$")
TITLE = "directory-register"

# ملف العنوان والمفتاح العام للدليل (لا سرّ فيهما: يُضمَّنان في كل تطبيق عام)، يضعه المطوّر بعد directory-deploy.
PUBLIC_FILE = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "directory", "public.json")
URL_PATTERN = re.compile(r"^https://([a-z]{20})\.supabase\.co$")
# الاسم الظاهر الافتراضي لمدرسة بلا SCHOOL_NAME في Environment: مدرسة العرض باسم بياناتها الوهمية.
DEFAULT_NAMES = {"demo": "أكاديمية أثينة"}


def public_config(environ: dict[str, str]) -> tuple[str, str]:
    """(عنوان الدليل، مفتاحه العام): من البيئة إن وُجد أيٌّ منهما، وإلا من directory/public.json.

    يعيد سلسلتين فارغتين إن لم يوجد دليل. الملف غير الصالح يُتجاهل (يبقى البناء بلا دليل).
    """
    url = environ.get("DIRECTORY_URL", "").strip().rstrip("/")
    key = (environ.get("DIRECTORY_ANON_KEY") or environ.get("DIRECTORY_KEY") or "").strip()
    if url or key:
        return url, key
    path = environ.get("DIRECTORY_PUBLIC_FILE") or PUBLIC_FILE
    try:
        with open(path, encoding="utf-8") as f:
            data = json.load(f)
    except (OSError, ValueError):
        return "", ""
    if not isinstance(data, dict):
        return "", ""
    file_url = str(data.get("url", "")).strip().rstrip("/")
    file_key = str(data.get("anon_key", "")).strip()
    if not URL_PATTERN.fullmatch(file_url) or not file_key.startswith("sb_publishable_"):
        return "", ""
    return file_url, file_key


def service_key_for(environ: dict[str, str], directory_url: str) -> str:
    """مفتاح الدليل السرّي: من البيئة، وإلا يُجلب برمز Supabase الشخصي (دون حفظه في أي مكان)."""
    key = environ.get("DIRECTORY_SERVICE_KEY", "")
    if key:
        return key
    token = environ.get("SUPABASE_ACCESS_TOKEN", "")
    match = URL_PATTERN.fullmatch(directory_url)
    if not token or not match:
        return ""
    config = sb.Config(
        token=token,
        ref=match.group(1),
        api_base=environ.get("SUPABASE_API_BASE", "https://api.supabase.com").rstrip("/"),
    )
    return sb.Bootstrap(config).secret_key()


def admin_headers(key: str) -> dict[str, str]:
    """المفتاح الجديد ليس JWT فيُرسل في apikey وحده؛ والقديم JWT يُرسل في الرأسين."""
    headers = {"apikey": key}
    if sb.jwt_like(key):
        headers["Authorization"] = f"Bearer {key}"
    return headers


def register(environ: dict[str, str]) -> tuple[Optional[str], list[tuple[str, str]]]:
    """يسجّل المدرسة. يعيد (مفتاح التسجيل أو None، رسائل (مستوى، نص)) ويرمي ApiError."""
    directory_url, _ = public_config(environ)
    if not directory_url:
        return None, [("notice", "لا دليل مدارس مضبوط (DIRECTORY_URL): لم تُسجَّل المدرسة")]

    service_key = service_key_for(environ, directory_url)
    if not service_key:
        raise sb.ApiError(
            "DIRECTORY_URL مضبوط لكن DIRECTORY_SERVICE_KEY غير موجود في أسرار المستودع "
            "(ولا SUPABASE_ACCESS_TOKEN ليُجلب منه)"
        )
    if service_key.startswith("sb_publishable_"):
        raise sb.ApiError("DIRECTORY_SERVICE_KEY مفتاح عام؛ المطلوب المفتاح السرّي (sb_secret_…) للدليل")

    slug = environ.get("SCHOOL_SLUG", "")
    if not SLUG.fullmatch(slug):
        raise sb.ApiError(
            "اسم Environment المدرسة يجب أن يكون أحرفاً لاتينية صغيرة وأرقاماً وشرطة (حتى 40 حرفاً) "
            "ليُسجَّل في الدليل"
        )
    school_url = environ.get("SUPABASE_URL", "").strip().rstrip("/")
    school_key = environ.get("SUPABASE_ANON_KEY", "")
    if not school_url or not school_key:
        raise sb.ApiError("SUPABASE_URL وSUPABASE_ANON_KEY مطلوبان لتسجيل المدرسة في الدليل")

    notes: list[tuple[str, str]] = []
    name = environ.get("SCHOOL_NAME", "").strip() or DEFAULT_NAMES.get(slug, "")
    if not name:
        name = slug
        notes.append(
            (
                "warning",
                "SCHOOL_NAME غير مضبوط في Environment المدرسة: ظهرت باسمها المختصر في قائمة المدارس",
            )
        )
    listed = environ.get("SCHOOL_LISTED", "true").strip().lower() != "false"
    owner_phone = environ.get("OWNER_PHONE", "").strip() or None

    register_key = randomness.token_hex(32)
    status, payload = sb.call(
        "POST",
        f"{directory_url}/rest/v1/rpc/register_school",
        admin_headers(service_key),
        {
            "p_slug": slug,
            "p_name": name,
            "p_url": school_url,
            "p_key": school_key,
            "p_listed": listed,
            "p_register_key": register_key,
            "p_owner_phone": owner_phone,
        },
    )
    if status in (401, 403):
        raise sb.ApiError(f"الدليل رفض المفتاح السرّي ({status}): تحقق من DIRECTORY_SERVICE_KEY", status)
    if status == 404:
        raise sb.ApiError("دالة register_school غير موجودة في الدليل: شغّل مسار directory-deploy أولاً", status)
    if status not in (200, 201):
        raise sb.ApiError(f"تعذّر تسجيل المدرسة في الدليل ({status}) {sb.reason(payload)}", status)

    visibility = "معلنة" if listed else "غير معلنة"
    notes.append(("notice", f"سُجّلت المدرسة {slug} في الدليل ({visibility}) وأُصدر مفتاح تسجيل جديد لها"))
    return register_key, notes


def link_logins(environ: dict[str, str]) -> list[tuple[str, str]]:
    """مفتاح مزامنة جديد لبصمات أسماء الدخول: بصمته في الدليل، وهو نفسه في قاعدة المدرسة وحدها، ثم الجرد الأول."""
    directory_url, _ = public_config(environ)
    if not directory_url:
        return [("notice", "لا دليل مدارس مضبوط: لا بصمات تُبعث")]
    slug = environ.get("SCHOOL_SLUG", "")
    school_url = environ.get("SUPABASE_URL", "").strip().rstrip("/")
    match = URL_PATTERN.fullmatch(school_url)
    token = environ.get("SUPABASE_ACCESS_TOKEN", "")
    directory_key = service_key_for(environ, directory_url)
    if not SLUG.fullmatch(slug) or not match or not token or not directory_key:
        raise sb.ApiError("SCHOOL_SLUG وSUPABASE_URL وSUPABASE_ACCESS_TOKEN ومفتاح الدليل مطلوبة لمزامنة أسماء الدخول")
    school_key = sb.Bootstrap(
        sb.Config(
            token=token,
            ref=match.group(1),
            api_base=environ.get("SUPABASE_API_BASE", "https://api.supabase.com").rstrip("/"),
        )
    ).secret_key()
    login_key = randomness.token_hex(32)
    status, payload = sb.call(
        "POST",
        f"{directory_url}/rest/v1/rpc/admin_set_login_key",
        admin_headers(directory_key),
        {"p_slug": slug, "p_key": login_key},
    )
    if status == 404:
        return [("warning", "الدليل بلا الترحيل 0014: شغّل directory-deploy ثم أعد")]
    if status != 200 or payload is not True:
        raise sb.ApiError(f"لم يقبل الدليل مفتاح مزامنة المدرسة {slug} ({status}) {sb.reason(payload)}", status)
    status, payload = sb.call(
        "POST",
        f"{environ.get('SCHOOL_API_BASE', school_url)}/rest/v1/rpc/set_directory_login",
        admin_headers(school_key),
        {"p_slug": slug, "p_key": login_key},
    )
    if status != 200 or not isinstance(payload, int):
        raise sb.ApiError(f"لم يقبل خادم المدرسة مفتاح المزامنة ({status}) {sb.reason(payload)}", status)
    return [("notice", f"بُعثت بصمات {payload} حساباً من {slug} إلى الدليل")]


def verify(environ: dict[str, str]) -> list[str]:
    """يفحص الدليل بمفتاحه العام كما تراه التطبيقات: القراءة تعمل، والتسجيل والجداول مغلقة."""
    url = environ.get("DIRECTORY_URL", "").strip().rstrip("/")
    anon = environ.get("DIRECTORY_ANON_KEY", "")
    if not url or not anon:
        raise sb.ApiError("DIRECTORY_URL وDIRECTORY_ANON_KEY مطلوبان لفحص الدليل")
    if anon.startswith("sb_secret_"):
        raise sb.ApiError("DIRECTORY_ANON_KEY مفتاح سرّي؛ المطلوب المفتاح العام (sb_publishable_…)")
    headers = admin_headers(anon)

    def rpc(name: str, body: dict) -> tuple[int, object]:
        return sb.call("POST", f"{url}/rest/v1/rpc/{name}", headers, body)

    status, payload = rpc("list_schools", {})
    if status != 200 or not isinstance(payload, list):
        raise sb.ApiError(
            f"دالة list_schools لا تعمل ({status}) {sb.reason(payload)}: شغّل directory-deploy", status
        )
    schools = len(payload)
    status, payload = rpc("resolve_school", {"p_phone": "0000000000"})
    if status != 200 or payload != []:
        raise sb.ApiError(f"دالة resolve_school لا تعمل كما يجب ({status}) {sb.reason(payload)}", status)
    status, _ = rpc(
        "register_school",
        {
            "p_slug": "verify-probe",
            "p_name": "فحص",
            "p_url": "https://aaaaaaaaaaaaaaaaaaaa.supabase.co",
            "p_key": "sb_publishable_verify-probe-key",
            "p_listed": False,
            "p_register_key": "x" * 40,
            "p_owner_phone": None,
        },
    )
    if status not in (401, 403, 404):
        raise sb.ApiError(f"تسجيل المدارس مفتوح بالمفتاح العام ({status})! راجع صلاحيات register_school", status)
    # الدوال الإدارية (الترخيص 0002 ومزامنة أرقام الطاقم 0011) مغلقة بالمفتاح العام؛ غيابها (404) مقبول قبل تطبيق ترحيلها.
    for name, body in (
        ("set_school_license", {"p_slug": "verify-probe", "p_state": "perpetual", "p_until": None}),
        ("admin_list_schools", {}),
        ("admin_sync_staff_phones", {"p_slug": "verify-probe", "p_phones": ["0550000000"]}),
        ("admin_set_login_key", {"p_slug": "verify-probe", "p_key": "x" * 40}),
        ("admin_set_unified_login", {"p_enabled": False}),
    ):
        status, _ = rpc(name, body)
        if status not in (401, 403, 404):
            raise sb.ApiError(f"الدالة {name} مفتوحة بالمفتاح العام ({status})! راجع صلاحياتها", status)
    status, _ = sb.call("GET", f"{url}/rest/v1/schools?select=id&limit=1", headers)
    if status == 200:
        raise sb.ApiError("جدول schools مقروء بالمفتاح العام! يجب أن تبقى الجداول مغلقة", status)
    # وبقية الجداول: مغلقة بالمفتاح العام؛ غيابها (404) مقبول قبل تطبيق ترحيلها.
    for table, column in (
        ("staff_phones", "phone_hash"),
        ("login_prints", "print"),
        ("school_payments", "id"),
        ("recovery_requests", "id"),
        ("developer_devices", "installation_id"),
        ("trial_devices", "device_hash"),
        ("trial_accounts", "id"),
        ("trial_signals", "signal_hash"),
        ("trial_link_codes", "code_hash"),
        ("trial_rows", "row_key"),
    ):
        status, _ = sb.call("GET", f"{url}/rest/v1/{table}?select={column}&limit=1", headers)
        if status == 200:
            raise sb.ApiError(f"جدول {table} مقروء بالمفتاح العام! يجب أن تبقى الجداول مغلقة", status)
    return [f"الدليل سليم: القائمة تعمل ({schools} مدرسة معلنة) والبحث يعمل والتسجيل والجداول مغلقة"]


def main(argv: list[str], environ: Optional[dict[str, str]] = None) -> int:
    environ = dict(os.environ) if environ is None else environ
    if len(argv) != 2 or argv[1] not in ("register", "verify", "logins"):
        print("الاستعمال: directory_register.py register|logins|verify", file=sys.stderr)
        return 2
    if hasattr(sys.stdout, "reconfigure"):
        sys.stdout.reconfigure(encoding="utf-8")
    if argv[1] == "verify":
        try:
            lines = verify(environ)
        except sb.ApiError as error:
            print(f"::error title=directory-verify::{sb.escape(str(error))}")
            return 1
        for line in lines:
            print(f"::notice title=directory-verify::{sb.escape(line)}")
        return 0
    if argv[1] == "logins":
        try:
            notes = link_logins(environ)
        except sb.ApiError as error:
            print(f"::error title=directory-logins::{sb.escape(str(error))}")
            return 1
        for level, text in notes:
            print(f"::{level} title=directory-logins::{sb.escape(text)}")
        return 0
    try:
        key, notes = register(environ)
    except sb.ApiError as error:
        print(f"::error title={TITLE}::{sb.escape(str(error))}")
        return 1
    if key:
        print(f"::add-mask::{key}")
        path = environ.get("GITHUB_ENV")
        if path:
            url, anon = public_config(environ)
            with open(path, "a", encoding="utf-8") as f:
                f.write(f"DIRECTORY_REGISTER_KEY={key}\n")
                # العنوان والمفتاح العام (لا سرّ فيهما) للخطوات التالية إن لم يكونا في متغيرات المستودع.
                if url and anon:
                    f.write(f"DIRECTORY_URL={url}\nDIRECTORY_ANON_KEY={anon}\n")
    for level, text in notes:
        print(f"::{level} title={TITLE}::{sb.escape(text)}")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
