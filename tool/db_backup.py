#!/usr/bin/env python3
"""النسخة الاحتياطية داخل القاعدة قبل أي ترحيل. `python3 tool/db_backup.py <الإصدار>` يطبع SQL."""

import sys


def backup_sql(version: str) -> str:
    """نسخة احتياطية داخل القاعدة نفسها قبل تطبيق الترحيل [version] وما بعده: مخطط خاص `backup_pre_<الإصدار>`
    لا يراه إلا مالك القاعدة، فيه كل جداول `public`، وبريد الدخول من `auth` (دون كلمات السر). لا تُنشر خارج
    القاعدة، ولا تُكتب فوق نسخة سابقة. تفشل إن اختلف عدد صفوف جدول عن أصله."""
    if not version.isdigit():
        raise ValueError(f"إصدار غير مفهوم: {version}")
    schema = f"backup_pre_{version}"
    return f"""
create schema if not exists {schema};
revoke all on schema {schema} from public;
do $$
declare t text; a bigint; b bigint;
begin
  for t in select tablename from pg_tables where schemaname = 'public' loop
    if to_regclass(format('{schema}.%I', t)) is null then
      execute format('create table {schema}.%I as table public.%I', t, t);
      execute format('select count(*) from public.%I', t) into a;
      execute format('select count(*) from {schema}.%I', t) into b;
      if a <> b then
        raise exception 'backup row count differs in %', t;
      end if;
    end if;
  end loop;
  if to_regclass('auth.users') is not null and to_regclass('{schema}.auth_users') is null then
    execute 'create table {schema}.auth_users as select id, email from auth.users';
  end if;
  if to_regclass('auth.identities') is not null and to_regclass('{schema}.auth_identities') is null then
    execute 'create table {schema}.auth_identities as '
         || 'select user_id, provider, identity_data from auth.identities';
  end if;
end
$$;
select count(*) from pg_tables where schemaname = '{schema}';
"""


if __name__ == "__main__":
    sys.stdout.write(backup_sql(sys.argv[1]))
