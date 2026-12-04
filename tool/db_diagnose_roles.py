#!/usr/bin/env python3
"""فحص قراءة فقط: ماذا يرى حساب أستاذ ووليّ وعامل عبر صلاحيات الخادم (RLS)، وهل في ما يراه صف يشير إلى صف لا
يراه (فيفشل حفظه في قاعدة الجهاز ذات الروابط ويقف السحب كله). يطبع أعداداً فقط، دون أسماء أو معرّفات.
"""

from __future__ import annotations

import os
import subprocess
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from db_apply_migrations import connection_env, pooler_hosts, psql  # noqa: E402

ORDER = ["settings", "levels", "subjects", "rooms", "transport_lines", "user_accounts", "parents", "teachers", "workers", "students", "teacher_subjects", "groups", "group_slots", "group_students", "waiting_lists", "waiting_entries", "sessions", "attendance", "teacher_attendance", "worker_attendance", "session_requests", "payments", "student_credits", "registration_fees", "teacher_payouts", "teacher_payments", "expense_categories", "expenses", "sms_templates", "sms_queue", "chat_rooms", "chat_members", "chat_messages", "grades", "group_files", "notifications", "staff_debts", "session_guests", "contacts", "deleted_records", "guardian_students", "activities", "join_requests", "audit_log"]
FKS = [["students", "parent_account_id", "parents"], ["students", "transport_line_id", "transport_lines"], ["students", "level_id", "levels"], ["contacts", "level_id", "levels"], ["subjects", "level_id", "levels"], ["teacher_subjects", "subject_id", "subjects"], ["teacher_subjects", "teacher_id", "teachers"], ["groups", "room_id", "rooms"], ["groups", "teacher_id", "teachers"], ["groups", "subject_id", "subjects"], ["group_slots", "room_id", "rooms"], ["group_slots", "group_id", "groups"], ["group_students", "student_id", "students"], ["group_students", "group_id", "groups"], ["waiting_lists", "preferred_teacher_id", "teachers"], ["waiting_lists", "level_id", "levels"], ["waiting_lists", "subject_id", "subjects"], ["waiting_entries", "student_id", "students"], ["waiting_entries", "waiting_list_id", "waiting_lists"], ["sessions", "room_id", "rooms"], ["sessions", "group_id", "groups"], ["session_guests", "student_id", "students"], ["session_guests", "session_id", "sessions"], ["attendance", "student_id", "students"], ["attendance", "session_id", "sessions"], ["teacher_attendance", "session_id", "sessions"], ["teacher_attendance", "teacher_id", "teachers"], ["worker_attendance", "worker_id", "workers"], ["session_requests", "new_room_id", "rooms"], ["session_requests", "session_id", "sessions"], ["session_requests", "group_id", "groups"], ["session_requests", "teacher_id", "teachers"], ["payments", "group_id", "groups"], ["payments", "student_id", "students"], ["student_credits", "session_id", "sessions"], ["student_credits", "group_id", "groups"], ["student_credits", "student_id", "students"], ["registration_fees", "student_id", "students"], ["teacher_payouts", "group_id", "groups"], ["teacher_payouts", "teacher_id", "teachers"], ["teacher_payments", "group_id", "groups"], ["teacher_payments", "teacher_id", "teachers"], ["expenses", "worker_id", "workers"], ["expenses", "category_id", "expense_categories"], ["chat_rooms", "group_id", "groups"], ["chat_members", "room_id", "chat_rooms"], ["chat_messages", "room_id", "chat_rooms"], ["grades", "group_id", "groups"], ["grades", "student_id", "students"], ["group_files", "group_id", "groups"]]

# الأستاذ والوليّ يسحبان بعض الجداول من عروض محدودة.
VIEWS = {
    "teacher": {"user_accounts": "chat_user_accounts"},
    "parent": {
        "user_accounts": "chat_user_accounts",
        "teachers": "teacher_cards",
        "groups": "group_cards",
    },
}

PICK = {
    "teacher": "select a.id from public.user_accounts a where a.role = 'teacher' and a.deleted_at is null "
    "order by (select count(*) from public.groups g where g.teacher_id = a.entity_id) desc limit 2",
    "parent": "select a.id from public.user_accounts a where a.role = 'parent' and a.deleted_at is null "
    "order by (select count(*) from public.students s where s.parent_account_id = a.entity_id) desc limit 2",
    "worker": "select a.id from public.user_accounts a where a.role = 'worker' and a.deleted_at is null "
    "order by a.updated_at desc limit 3",
}

Q = '"'


def run(env, sql):
    return subprocess.run(
        ["psql", "-X", "-A", "-t", "-q"], input=sql, env=env, capture_output=True, text=True, timeout=300
    )


def script(role: str, account: str) -> str:
    views = VIEWS.get(role, {})
    lines = [
        "begin read only;",
        "select null from (select set_config('request.jwt.claims', json_build_object('sub', '"
        + account
        + "', 'role', 'authenticated')::text, true)) t;",
        "set local role authenticated;",
        "select 'who|' || coalesce(app.role(), 'NULL') || '|entity=' || (app.entity_id() is not null);",
    ]
    for table in ORDER:
        name = views.get(table, table)
        lines.append("select 'T|" + name + "|' || count(*) from public." + Q + name + Q + ";")
    for table, column, target in FKS:
        a = views.get(table, table)
        b = views.get(target, target)
        lines.append(
            "select 'F|" + a + "." + column + "->" + b + "|' || count(*) from public." + Q + a + Q
            + " x where x." + Q + column + Q + " is not null and not exists (select 1 from public."
            + Q + b + Q + " r where r.id = x." + Q + column + Q + ");"
        )
    if role == "worker":
        lines.append(
            "select 'perm-keys|' || coalesce((select count(*) from jsonb_object_keys((select "
            "permissions::jsonb from public.workers w where w.id = app.entity_id()))), -1);"
        )
    lines.append("rollback;")
    return "\n".join(lines)


def main() -> int:
    ref = os.environ.get("SUPABASE_PROJECT_REF", "").strip()
    password = os.environ.get("SUPABASE_DB_PASSWORD", "")
    env = None
    for host in pooler_hosts(os.environ.get("DB_REGION") or "eu-west-1", os.environ.get("DB_POOLER_HOSTS") or ""):
        candidate = connection_env(host, ref, password)
        if psql(candidate, "-c", "select 1").returncode == 0:
            env = candidate
            break
    if env is None:
        print("could not connect")
        return 3
    for role, pick in PICK.items():
        ids = [x for x in psql(env, "-c", pick).stdout.split() if x]
        for n, account in enumerate(ids, 1):
            out = run(env, script(role, account))
            shown = [
                line.strip()
                for line in out.stdout.splitlines()
                if line.strip() and not ((line.startswith("T|") or line.startswith("F|")) and line.endswith("|0"))
            ]
            print(f"== {role} #{n}: " + " ; ".join(shown))
            errors = [line for line in out.stderr.splitlines() if "ERROR" in line]
            if errors:
                print(f"   errors: {len(errors)}; first: {errors[0][:200]}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
