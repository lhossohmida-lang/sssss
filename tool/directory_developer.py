#!/usr/bin/env python3
"""يضبط في دليل المدارس ما تحتاجه واجهة المطوّر وإشعارات استعادة كلمة السر.

الاستعمال (مسار directory-deploy بعد تطبيق ترحيلات الدليل):
  python3 tool/directory_developer.py ref         # يصدّر DIRECTORY_REF (معرّف مشروع الدليل) إلى GITHUB_ENV
  python3 tool/directory_developer.py configure   # كلمة سر المطوّر، وأسرار دالتي notify-developer وread-attendance-sheet

configure:
- DEVELOPER_PASSWORD (سرّ في GitHub يضعه المطوّر بنفسه، 10 أحرف على الأقل): تُخزَّن بصمته (sha256 بملح) في الدليل، فتفتح
  واجهة المطوّر في تطبيق الإدارة. دونه تبقى كلمة السر السابقة (أو تبقى الواجهة مقفلة إن لم تُضبط قط).
- FIREBASE_SERVICE_ACCOUNT (سرّ المستودع نفسه الذي تستعمله الإشعارات): يوضع مع سرّ مشترك جديد NOTIFY_SECRET في أسرار
  دالة notify-developer في مشروع الدليل، ويُكتب عنوانها والسرّ نفسه في قاعدة الدليل (app.set_notify_config) فيستدعيها مشغِّل
  الطلبات الجديدة. دونه تصل الطلبات إلى الواجهة دون إشعار.
- GEMINI_API_KEY (مفتاح Google AI Studio لقراءة أوراق الحضور وحدها، يبدأ بـAQ. أو AIza، سرّ مستودع لا Environment: الدالة
  مشتركة بين المدارس، وتشغيل هذا المسار لمدرسة لا ترى المفتاح يحذفه منها) ومعه اختيارياً GEMINI_MODEL (الافتراضي
  gemini-3.5-flash-lite,gemini-3.1-flash-lite,gemini-3-flash-preview، والدالة تُلحقها دائماً بعد ما يُضبط): توضع في أسرار دالة read-attendance-sheet
  فتقرأ به الأوراق (10.70).
- LLM_API_KEY (سرّ المساعد نفسه) ومعه اختيارياً LLM_VISION_MODEL وLLM_BASE_URL: قراءة الأوراق القديمة عبر OpenRouter، لا
  تُستعمل إلا إن لم يوجد GEMINI_API_KEY. دون المفتاحين يردّ الزر بأن القراءة غير مهيّأة.

لا يُطبع أي سرّ: الرسائل فيها الأسباب فقط.
"""

from __future__ import annotations

import json
import os
import re
import secrets as randomness
import sys
import time
from typing import Any, Callable, Optional

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import directory_setup as ds  # noqa: E402
import supabase_bootstrap as sb  # noqa: E402

TITLE = "directory-developer"
FUNCTION = "notify-developer"
MIN_PASSWORD = 10
DEFAULT_GEMINI_MODEL = "gemini-3.5-flash-lite,gemini-3.1-flash-lite,gemini-3-flash-preview"
GEMINI_SECRETS = ("GEMINI_API_KEY", "GEMINI_MODEL")


def literal(value: str) -> str:
    """نصّ SQL بعلامات دولار بوسم عشوائي لا يظهر في القيمة، فلا تكسرها أي علامة فيها."""
    while True:
        tag = "v" + randomness.token_hex(6)
        if f"${tag}$" not in value:
            return f"${tag}${value}${tag}$"


def find_ref(api: "ds.Management") -> str:
    found = api.find(ds.NAME)
    if found is None:
        raise sb.ApiError("لا مشروع باسم directory يصل إليه الرمز: شغّل directory-deploy أولاً")
    ref = str(found.get("ref", ""))
    if not re.fullmatch(r"[a-z]{20}", ref):
        raise sb.ApiError("معرّف مشروع الدليل غير صالح")
    return ref


def compact_account(raw: str) -> Optional[str]:
    try:
        account = json.loads(raw)
    except ValueError:
        return None
    if not isinstance(account, dict) or not all(
        isinstance(account.get(k), str) and account[k] for k in ("client_email", "private_key", "project_id")
    ):
        return None
    return json.dumps(account, separators=(",", ":"))


def set_secrets(api: "ds.Management", ref: str, values: dict[str, str]) -> None:
    status, payload = api.request(
        "POST",
        f"/v1/projects/{ref}/secrets",
        [{"name": k, "value": v} for k, v in values.items()],
    )
    if status not in (200, 201, 204):
        raise sb.ApiError(f"تعذّر ضبط أسرار دوال الدليل ({status}) {sb.reason(payload)}", status)


def delete_secrets(api: "ds.Management", ref: str, names: list[str]) -> bool:
    """يحذف أسرار دوال الدليل بأسمائها (حذف اسم غير موجود لا يضر). يعيد False إن رفضه الخادم."""
    status, _ = api.request("DELETE", f"/v1/projects/{ref}/secrets", names)
    return status in (200, 204, 404)


def configure(
    environ: dict[str, str],
    *,
    api: Optional["ds.Management"] = None,
    sleep: Callable[[float], None] = time.sleep,
    poll: float = 5.0,
) -> list[tuple[str, str]]:
    config = sb.Config.from_env(environ)
    if not config.token:
        raise sb.ApiError("SUPABASE_ACCESS_TOKEN ناقص في Environment المدرسة")
    api = api or ds.Management(config)
    ref = find_ref(api)
    notes: list[tuple[str, str]] = []

    password = environ.get("DEVELOPER_PASSWORD", "")
    if not password:
        notes.append((
            "warning",
            "لا سرّ DEVELOPER_PASSWORD في GitHub: تبقى كلمة سر المطوّر كما كانت (أو الواجهة مقفلة). أنشئه ثم أعد التشغيل",
        ))
    elif len(password) < MIN_PASSWORD:
        notes.append(("warning", f"DEVELOPER_PASSWORD أقصر من {MIN_PASSWORD} أحرف فلم يُضبط: اختر كلمة أطول"))
    else:
        api.run_sql(ref, f"select app.set_developer_password({literal(password)});", sleep, poll)
        notes.append(("notice", "ضُبطت كلمة سر المطوّر في الدليل (تُحفظ بصمتها فقط)"))

    raw = environ.get("FIREBASE_SERVICE_ACCOUNT", "")
    account = compact_account(raw) if raw else None
    if not raw:
        notes.append((
            "warning",
            "لا FIREBASE_SERVICE_ACCOUNT: تصل طلبات استعادة كلمة السر إلى واجهة المطوّر دون إشعار على الهاتف",
        ))
    elif account is None:
        notes.append(("warning", "FIREBASE_SERVICE_ACCOUNT ليس حساب خدمة صالحاً: لا إشعارات للمطوّر"))
    else:
        secret = randomness.token_hex(32)
        set_secrets(api, ref, {"FIREBASE_SERVICE_ACCOUNT": account, "NOTIFY_SECRET": secret})
        url = f"{ds.project_url(ref)}/functions/v1/{FUNCTION}"
        api.run_sql(ref, f"select app.set_notify_config({literal(url)}, {literal(secret)});", sleep, poll)
        notes.append(("notice", "ضُبطت إشعارات المطوّر: كل طلب استعادة جديد يصل إلى أجهزته المسجّلة"))

    # قراءة صورة ورقة الحضور (دالة read-attendance-sheet): مفتاح Gemini الخاص بها، وإلا مفتاح المساعد عبر OpenRouter.
    gemini_key = environ.get("GEMINI_API_KEY", "").strip()
    if gemini_key:
        model = environ.get("GEMINI_MODEL", "").strip() or DEFAULT_GEMINI_MODEL
        set_secrets(api, ref, {"GEMINI_API_KEY": gemini_key, "GEMINI_MODEL": model})
        notes.append(("notice", f"ضُبطت قراءة الأوراق بـ Gemini ({model})"))
        if re.search(r"(^|,)\s*gemini-2", model):
            notes.append((
                "warning",
                "GEMINI_MODEL فيه gemini-2.x وقد أوقفته Google للمفاتيح الجديدة (404): الدالة تنتقل بعده إلى "
                "النماذج السريعة الافتراضية، فاحذف المتغير أو ضع فيه gemini-3.5-flash-lite",
            ))
    elif not delete_secrets(api, ref, list(GEMINI_SECRETS)):
        notes.append(("warning", "تعذّر حذف مفتاح Gemini القديم من أسرار الدليل: احذفه يدوياً من Edge Functions → Secrets"))
    llm_key = environ.get("LLM_API_KEY", "")
    if not llm_key:
        if not gemini_key:
            notes.append((
                "warning",
                "لا GEMINI_API_KEY ولا LLM_API_KEY في أسرار المستودع أو Environment المدرسة: زر «إدخال من صورة ورقة الحضور» يردّ بأن "
                "القراءة غير مهيّأة",
            ))
    elif gemini_key:
        pass  # Gemini يقرأ الأوراق؛ مفتاح المساعد لا يُنسخ إلى الدليل.
    else:
        values = {"LLM_API_KEY": llm_key}
        for name in ("LLM_VISION_MODEL", "LLM_BASE_URL"):
            value = environ.get(name, "").strip()
            if value:
                values[name] = value
        set_secrets(api, ref, values)
        model = values.get("LLM_VISION_MODEL", "openrouter/free")
        notes.append((
            "warning",
            f"أوراق الحضور تُقرأ عبر OpenRouter ({model}): أضف سرّ GEMINI_API_KEY لقراءة أسرع وأدق بـgemini-3.5-flash-lite",
        ))
    return notes


def export_ref(environ: dict[str, str], api: Optional["ds.Management"] = None) -> str:
    config = sb.Config.from_env(environ)
    if not config.token:
        raise sb.ApiError("SUPABASE_ACCESS_TOKEN ناقص في Environment المدرسة")
    ref = find_ref(api or ds.Management(config))
    path = environ.get("GITHUB_ENV")
    if path:
        with open(path, "a", encoding="utf-8") as f:
            f.write(f"DIRECTORY_REF={ref}\n")
    return ref


def main(argv: list[str], environ: Optional[dict[str, str]] = None, api: Optional[Any] = None) -> int:
    environ = dict(os.environ) if environ is None else environ
    if len(argv) != 2 or argv[1] not in ("ref", "configure"):
        print("الاستعمال: directory_developer.py ref|configure", file=sys.stderr)
        return 2
    if hasattr(sys.stdout, "reconfigure"):
        sys.stdout.reconfigure(encoding="utf-8")
    try:
        if argv[1] == "ref":
            ref = export_ref(environ, api)
            print(f"::notice title={TITLE}::مشروع الدليل {ref}")
            return 0
        notes = configure(environ, api=api)
    except sb.ApiError as error:
        print(f"::error title={TITLE}::{sb.escape(masked(str(error), environ))}")
        return 1
    for level, text in notes:
        print(f"::{level} title={TITLE}::{sb.escape(masked(text, environ))}")
    return 0


def masked(text: str, environ: dict[str, str]) -> str:
    """يستبدل *** بقيم الأسرار المسمّاة في MASK_ENV قبل نشر النص في تعليقات المسار العامة."""
    for name in environ.get("MASK_ENV", "").split(","):
        value = environ.get(name.strip(), "") if name.strip() else ""
        if len(value) >= 4:
            text = text.replace(value, "***")
    return text


if __name__ == "__main__":
    sys.exit(main(sys.argv))
