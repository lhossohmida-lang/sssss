#!/usr/bin/env python3
"""يسجّل أرقام طاقم المدرسة (المالك والعمال) في دليل المدارس ليدخلوا من تطبيق الإدارة بأرقامهم.

تطبيق الإدارة العام يعرف مدرسة من يدخل من رقم هاتفه عبر الدليل. دالة إنشاء الحسابات تسجّل رقم كل عامل جديد
في الدليل فقط إن وُضعت أسرار الدليل في دوال المدرسة (خطوة في supabase-deploy). إن تعذّر ذلك (رمز Supabase لا يصل
إلى مشروع المدرسة) بقي العمال خارج الدليل فيرفض التطبيق أرقامهم: «هذا الرقم غير مسجّل في أي مدرسة».

هذه الأداة تسدّ الفجوة دون الرمز على مشروع المدرسة: تقرأ أرقام الحسابات الحيّة للمالك والعمال من قاعدة المدرسة
بكلمة سرها (كما tool/db_apply_migrations.py) ثم تجعلها أرقام المدرسة في الدليل بالضبط بدالته admin_sync_staff_phones
ومفتاحه السرّي (يُجلب برمز يصل إلى مشروع الدليل، كما tool/directory_register.py): تضيف الناقص وتزيل رقم مالك غيّر رقمه
أو عامل حُذف. لا تعيد تسجيل المدرسة: مفتاح تسجيلها في الدليل هو الذي تحمله دوالها، وتبديله كان يُفشل تغيير رقم
المالك من «حسابي» وتسجيل أرقام العمال الجدد. آمنة للتكرار. لا تطبع أرقاماً ولا مفاتيح: أعداداً فقط.

المدخلات من البيئة: SUPABASE_PROJECT_REF وSUPABASE_DB_PASSWORD (قاعدة المدرسة) وSCHOOL_SLUG، وعنوان الدليل
(DIRECTORY_URL أو directory/public.json) ومفتاحه السرّي (DIRECTORY_SERVICE_KEY أو SUPABASE_ACCESS_TOKEN ليُجلب).
"""

from __future__ import annotations

import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import directory_register as dr  # noqa: E402
import supabase_bootstrap as sb  # noqa: E402
from db_apply_migrations import connection_env, pooler_hosts, psql  # noqa: E402

TITLE = "directory-staff-sync"
LOGIN = re.compile(r"^(0[567][0-9]{8})@school\.local$", re.IGNORECASE)
STAFF_SQL = (
    "select email from public.user_accounts "
    "where role in ('owner', 'worker') and deleted_at is null and email is not null"
)


def staff_phones(emails: list[str]) -> list[str]:
    """أرقام الدخول من بريد الدخول المولَّد `0550123456@school.local`، بلا تكرار وبترتيب ثابت."""
    phones = {m.group(1) for e in emails if (m := LOGIN.fullmatch(e.strip()))}
    return sorted(phones)


def read_emails(environ: dict[str, str]) -> list[str]:
    ref = environ.get("SUPABASE_PROJECT_REF", "").strip()
    password = environ.get("SUPABASE_DB_PASSWORD", "")
    if not ref or not password:
        raise sb.ApiError("SUPABASE_PROJECT_REF وSUPABASE_DB_PASSWORD مطلوبان لقراءة أرقام الطاقم")
    hosts = pooler_hosts(environ.get("DB_REGION") or "eu-west-1", environ.get("DB_POOLER_HOSTS") or "")
    for host in hosts:
        env = connection_env(host, ref, password)
        if psql(env, "-c", "select 1").returncode != 0:
            continue
        env["PGOPTIONS"] = "-c default_transaction_read_only=on"
        out = psql(env, "-c", STAFF_SQL)
        if out.returncode != 0:
            raise sb.ApiError("تعذّرت قراءة حسابات الطاقم من قاعدة المدرسة")
        return [line for line in out.stdout.split() if line]
    raise sb.ApiError("تعذّر الاتصال بقاعدة المدرسة (كلمة السر أو المنطقة)")


def push_phones(environ: dict[str, str], phones: list[str]) -> list[tuple[str, str]]:
    """يجعل [phones] أرقام المدرسة في الدليل (إضافة وإزالة) دون المساس بمفتاح تسجيلها."""
    url, _ = dr.public_config(environ)
    if not url:
        return [("notice", "لا دليل مدارس مضبوط (DIRECTORY_URL): لم تُزامَن الأرقام")]
    service_key = dr.service_key_for(environ, url)
    if not service_key:
        raise sb.ApiError(
            "DIRECTORY_SERVICE_KEY غير موجود في أسرار المستودع (ولا SUPABASE_ACCESS_TOKEN ليُجلب منه)"
        )
    if service_key.startswith("sb_publishable_"):
        raise sb.ApiError("DIRECTORY_SERVICE_KEY مفتاح عام؛ المطلوب المفتاح السرّي (sb_secret_…) للدليل")
    slug = environ.get("SCHOOL_SLUG", "")
    if not dr.SLUG.fullmatch(slug):
        raise sb.ApiError("اسم Environment المدرسة غير صالح لمزامنة أرقامها في الدليل")
    status, payload = sb.call(
        "POST",
        f"{url}/rest/v1/rpc/admin_sync_staff_phones",
        dr.admin_headers(service_key),
        {"p_slug": slug, "p_phones": phones},
    )
    if status in (401, 403):
        raise sb.ApiError(f"الدليل رفض المفتاح السرّي ({status}): تحقق من DIRECTORY_SERVICE_KEY", status)
    if status == 404:
        raise sb.ApiError(
            "دالة admin_sync_staff_phones غير موجودة في الدليل: شغّل مسار directory-deploy أولاً", status
        )
    if status != 200 or not isinstance(payload, dict):
        raise sb.ApiError(f"تعذّرت مزامنة أرقام الطاقم ({status}) {sb.reason(payload)}", status)
    error = payload.get("error")
    if error == "no_school":
        raise sb.ApiError(f"المدرسة {slug} غير مسجّلة في الدليل: شغّل supabase-deploy لها أولاً")
    if error is not None:
        raise sb.ApiError(f"رفض الدليل مزامنة الأرقام: {error}")
    return [
        (
            "notice",
            f"أرقام الطاقم في الدليل: {payload.get('phones')} "
            f"(أُضيف {payload.get('added')}، أُزيل {payload.get('removed')})",
        )
    ]


def sync(environ: dict[str, str]) -> list[tuple[str, str]]:
    phones = staff_phones(read_emails(environ))
    if not phones:
        return [("warning", "لا أرقام طاقم في قاعدة المدرسة")]
    return push_phones(environ, phones)


def main() -> int:
    if hasattr(sys.stdout, "reconfigure"):
        sys.stdout.reconfigure(encoding="utf-8")
    try:
        notes = sync(dict(os.environ))
    except sb.ApiError as error:
        print(f"::error title={TITLE}::{sb.escape(str(error))}")
        return 1
    failed = False
    for level, text in notes:
        print(f"::{level} title={TITLE}::{sb.escape(text)}")
        failed = failed or level == "error"
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
