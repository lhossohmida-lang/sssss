#!/usr/bin/env python3
"""فحص قراءة فقط لقاعدة مدرسة: هل تصل بيانات الإدارة إلى الخادم؟ وهل حسابات الدخول سليمة؟

يطبع أعداداً وأوقاتاً فقط (لا أسماء ولا هواتف ولا بريد ولا معرّفات)، فالسجل العام في GitHub آمن. يتصل كما يتصل
tool/db_apply_migrations.py (كلمة سر القاعدة عبر مجمّع الاتصالات) ولا يكتب شيئاً: كل استعلام SELECT داخل معاملة
للقراءة فقط.
"""

from __future__ import annotations

import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from db_apply_migrations import connection_env, pooler_hosts, psql  # noqa: E402

TABLES = [
    "user_accounts", "workers", "teachers", "parents", "students", "groups", "group_slots",
    "group_students", "sessions", "attendance", "payments", "teacher_payouts", "teacher_payments",
    "staff_debts", "settings", "expenses", "sms_queue", "audit_log",
]

CHECKS = {
    "accounts_by_role":
        "select coalesce(string_agg(role || '=' || n, ' '), '-') from ("
        "select role, count(*) n from public.user_accounts where deleted_at is null group by role order by role) t",
    "auth_users": "select count(*) from auth.users",
    "accounts_without_auth_user":
        "select coalesce(string_agg(role || '=' || n, ' '), '0') from ("
        "select a.role, count(*) n from public.user_accounts a left join auth.users u on u.id::text = a.id "
        "where a.deleted_at is null and u.id is null group by a.role) t",
    "auth_users_without_account":
        "select count(*) from auth.users u left join public.user_accounts a on a.id = u.id::text "
        "and a.deleted_at is null where a.id is null",
    "worker_accounts_without_worker":
        "select count(*) from public.user_accounts a left join public.workers w on w.id = a.entity_id "
        "and w.deleted_at is null where a.role = 'worker' and a.deleted_at is null and w.id is null",
    "teacher_accounts_without_teacher":
        "select count(*) from public.user_accounts a left join public.teachers t on t.id = a.entity_id "
        "and t.deleted_at is null where a.role = 'teacher' and a.deleted_at is null and t.id is null",
    "parent_accounts_without_parent":
        "select count(*) from public.user_accounts a left join public.parents p on p.id = a.entity_id "
        "and p.deleted_at is null where a.role = 'parent' and a.deleted_at is null and p.id is null",
    "teachers_without_account":
        "select count(*) from public.teachers t where t.deleted_at is null and not exists ("
        "select 1 from public.user_accounts a where a.role = 'teacher' and a.entity_id = t.id "
        "and a.deleted_at is null)",
    "workers_without_account":
        "select count(*) from public.workers w where w.deleted_at is null and not exists ("
        "select 1 from public.user_accounts a where a.role = 'worker' and a.entity_id = w.id "
        "and a.deleted_at is null)",
    "workers_empty_permissions":
        "select count(*) from public.workers where deleted_at is null and "
        "(permissions is null or permissions in ('', '{}', 'null'))",
    "students_without_parent_account":
        "select count(*) from public.students s where s.deleted_at is null and ("
        "s.parent_account_id is null or not exists (select 1 from public.parents p "
        "where p.id = s.parent_account_id and p.deleted_at is null))",
    "groups_teacher_missing":
        "select count(*) from public.groups g where g.deleted_at is null and not exists ("
        "select 1 from public.teachers t where t.id = g.teacher_id and t.deleted_at is null)",
    "auth_email_mismatch_by_role":
        "select coalesce(string_agg(role || '=' || n, ' '), '0') from ("
        "select a.role, count(*) n from public.user_accounts a join auth.users u on u.id::text = a.id "
        "where a.deleted_at is null and lower(coalesce(u.email, '')) <> lower(coalesce(a.email, '')) "
        "group by a.role) t",
    "auth_unconfirmed_by_role":
        "select coalesce(string_agg(role || '=' || n, ' '), '0') from ("
        "select a.role, count(*) n from public.user_accounts a join auth.users u on u.id::text = a.id "
        "where a.deleted_at is null and u.email_confirmed_at is null group by a.role) t",
    "auth_banned_by_role":
        "select coalesce(string_agg(role || '=' || n, ' '), '0') from ("
        "select a.role, count(*) n from public.user_accounts a join auth.users u on u.id::text = a.id "
        "where a.deleted_at is null and u.banned_until > now() group by a.role) t",
    "auth_never_signed_in_by_role":
        "select coalesce(string_agg(role || '=' || n, ' '), '0') from ("
        "select a.role, count(*) n from public.user_accounts a join auth.users u on u.id::text = a.id "
        "where a.deleted_at is null and u.last_sign_in_at is null group by a.role) t",
    "auth_signed_in_last_7d_by_role":
        "select coalesce(string_agg(role || '=' || n, ' '), '0') from ("
        "select a.role, count(*) n from public.user_accounts a join auth.users u on u.id::text = a.id "
        "where a.deleted_at is null and u.last_sign_in_at > now() - interval '7 days' group by a.role) t",
    "worker_accounts_worker_deleted":
        "select count(*) from public.user_accounts a join public.workers w on w.id = a.entity_id "
        "where a.role = 'worker' and a.deleted_at is null and w.deleted_at is not null",
    "deleted_accounts_by_role":
        "select coalesce(string_agg(role || '=' || n, ' '), '0') from ("
        "select role, count(*) n from public.user_accounts where deleted_at is not null group by role) t",
    "worker_email_domains":
        "select coalesce(string_agg(d || '=' || n, ' '), '-') from ("
        "select split_part(a.email, '@', 2) d, count(*) n from public.user_accounts a "
        "where a.role in ('worker', 'owner') and a.deleted_at is null group by 1) t",
    "migrations":
        "select coalesce(string_agg(version, ',' order by version), '-') "
        "from supabase_migrations.schema_migrations",
    "functions_rls":
        "select count(*) from pg_proc p join pg_namespace n on n.oid = p.pronamespace "
        "where n.nspname = 'app' and p.proname in ('uid','role','entity_id','can')",
    "school_epoch":
        "select case when to_regclass('public.school_epoch') is null then 'n/a' else 'present' end",
}


def table_line(name: str) -> str:
    return (
        f"select '{name}', (select count(*) from public.\"{name}\" where deleted_at is null), "
        f"(select count(*) from public.\"{name}\"), "
        f"coalesce(to_char(to_timestamp(max(synced_at) / 1000.0) at time zone 'Africa/Algiers', "
        f"'YYYY-MM-DD HH24:MI'), '-'), "
        f"coalesce(to_char(to_timestamp(max(updated_at) / 1000.0) at time zone 'Africa/Algiers', "
        f"'YYYY-MM-DD HH24:MI'), '-') from public.\"{name}\""
    )


def main() -> int:
    ref = os.environ.get("SUPABASE_PROJECT_REF", "").strip()
    password = os.environ.get("SUPABASE_DB_PASSWORD", "")
    if not ref or not password:
        print("diagnose: missing SUPABASE_PROJECT_REF or SUPABASE_DB_PASSWORD")
        return 2
    env = None
    for host in pooler_hosts(os.environ.get("DB_REGION") or "eu-west-1",
                             os.environ.get("DB_POOLER_HOSTS") or ""):
        candidate = connection_env(host, ref, password)
        probe = psql(candidate, "-c", "select 1")
        if probe.returncode == 0:
            env = candidate
            break
        print(f"cannot connect: {probe.stderr.strip()[:160]}")
    if env is None:
        print("diagnose: could not connect")
        return 3
    env["PGOPTIONS"] = "-c default_transaction_read_only=on"
    print("table | live | all | last synced (Algiers) | last updated")
    for name in TABLES:
        exists = psql(env, "-c", f"select to_regclass('public.\"{name}\"') is not null")
        if exists.stdout.strip() != "t":
            print(f"{name} | missing")
            continue
        out = psql(env, "-F", " | ", "-c", table_line(name))
        print(out.stdout.strip() or f"{name} | error {out.stderr.strip()[:120]}")
    for key, sql in CHECKS.items():
        out = psql(env, "-c", sql)
        value = out.stdout.strip() if out.returncode == 0 else "error " + out.stderr.strip()[:120]
        print(f"{key}: {value}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
