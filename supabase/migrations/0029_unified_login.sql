-- الدخول بلا اختيار المدرسة: كل حساب يُنشأ أو يتغيّر اسم دخوله أو يُعطَّل تصل بصمته إلى دليل المدارس في الحين، وجرد
-- كامل كل ساعة يصلح ما فات. يصل الدليل sha256 لاسم الدخول الداخلي وحده: لا اسم ولا هاتف ولا كلمة سر.
--
-- إضافات فقط، وبلا مفتاح مزامنة (set_directory_login) لا يُبعث شيء. آمن عند التكرار.

alter table app.directory_link
  add column if not exists slug text,
  add column if not exists login_key text;

-- حساب يدخل به صاحبه: قائم واسم دخوله غير معطَّل.
create or replace function app.login_print(p_email text, p_deleted_at bigint) returns text
language sql immutable set search_path = '' as $$
  select case when p_deleted_at is null and p_email ~ '@' and p_email !~* '@disabled\.school\.local$' then
    encode(sha256(convert_to(lower(btrim(p_email)), 'UTF8')), 'hex')
  end
$$;

-- يبعث البصمات إلى الدليل. لا يرمي أبداً: تعذّر الإرسال لا يوقف حفظ حساب، ويصلحه الجرد.
create or replace function app.push_logins(
  p_add text[],
  p_remove text[] default '{}',
  p_run bigint default null,
  p_parts integer default null
) returns void
language plpgsql security definer set search_path = '' as $$
declare
  link record;
begin
  select l.url, l.anon_key, l.slug, l.login_key into link from app.directory_link l where l.id;
  if not found or link.slug is null or link.login_key is null then
    return;
  end if;
  perform net.http_post(
    url := link.url || '/rest/v1/rpc/school_sync_logins',
    headers := jsonb_build_object('Content-Type', 'application/json', 'apikey', link.anon_key),
    body := jsonb_build_object(
      'p_slug', link.slug, 'p_key', link.login_key,
      'p_add', to_jsonb(p_add), 'p_remove', to_jsonb(p_remove), 'p_run', p_run, 'p_parts', p_parts),
    timeout_milliseconds := 10000);
exception when others then
  null;
end
$$;

-- الجرد الكامل: كل الحسابات في أقسام، يعرف الدليل من عددها أنه وصل كله.
create or replace function app.push_all_logins() returns void
language plpgsql security definer set search_path = '' as $$
declare
  part constant integer := 1000;
  prints text[] := array(
    select distinct app.login_print(u.email, u.deleted_at) from public.user_accounts u
     where app.login_print(u.email, u.deleted_at) is not null);
  parts integer := greatest(1, ceil(cardinality(prints)::numeric / part)::integer);
  run bigint := floor(extract(epoch from clock_timestamp()) * 1000);
begin
  for i in 0 .. parts - 1 loop
    perform app.push_logins(coalesce(prints[i * part + 1 : (i + 1) * part], '{}'), '{}', run, parts);
  end loop;
end
$$;

create or replace function app.follow_logins() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  added text[] := '{}';
  removed text[] := '{}';
begin
  if tg_op = 'UPDATE' then
    select coalesce(array_agg(x.now_print) filter (where x.now_print is not null), '{}'),
           coalesce(array_agg(x.old_print) filter (where x.old_print is not null), '{}')
      into added, removed
      from (select app.login_print(n.email, n.deleted_at) as now_print, app.login_print(o.email, o.deleted_at) as old_print
              from new_rows n join old_rows o on o.id = n.id) x
     where x.now_print is distinct from x.old_print;
  elsif tg_op = 'INSERT' then
    select coalesce(array_agg(app.login_print(n.email, n.deleted_at)), '{}') into added
      from new_rows n where app.login_print(n.email, n.deleted_at) is not null;
  else
    select coalesce(array_agg(app.login_print(o.email, o.deleted_at)), '{}') into removed
      from old_rows o where app.login_print(o.email, o.deleted_at) is not null;
  end if;
  -- اسم دخول انتقل إلى حساب آخر لا يُزال.
  removed := array(
    select r from unnest(removed) r
     where not exists (select 1 from public.user_accounts u where app.login_print(u.email, u.deleted_at) = r));
  if cardinality(added) > 1000 or cardinality(removed) > 1000 then
    perform app.push_all_logins();
  elsif cardinality(added) + cardinality(removed) > 0 then
    perform app.push_logins(added, removed);
  end if;
  return null;
end
$$;

drop trigger if exists trg_logins_insert on public.user_accounts;
create trigger trg_logins_insert after insert on public.user_accounts
  referencing new table as new_rows for each statement execute function app.follow_logins();
drop trigger if exists trg_logins_update on public.user_accounts;
create trigger trg_logins_update after update on public.user_accounts
  referencing old table as old_rows new table as new_rows for each statement execute function app.follow_logins();
drop trigger if exists trg_logins_delete on public.user_accounts;
create trigger trg_logins_delete after delete on public.user_accounts
  referencing old table as old_rows for each statement execute function app.follow_logins();

-- يضع اسم المدرسة ومفتاح مزامنتها ويبعث الجرد الأول. للمفتاح السرّي وحده.
create or replace function public.set_directory_login(p_slug text, p_key text) returns integer
language plpgsql security definer set search_path = '' as $$
begin
  if length(coalesce(p_key, '')) < 32 or coalesce(p_slug, '') !~ '^[a-z0-9][a-z0-9-]{0,38}[a-z0-9]$' then
    raise exception 'مفتاح المزامنة أو الاسم المختصر غير صالح';
  end if;
  update app.directory_link l set slug = p_slug, login_key = p_key where l.id;
  if not found then
    raise exception 'لا دليل مضبوط في هذه المدرسة';
  end if;
  perform app.push_all_logins();
  return (select count(*)::integer from public.user_accounts u where app.login_print(u.email, u.deleted_at) is not null);
end
$$;

revoke all on function app.login_print(text, bigint), app.push_logins(text[], text[], bigint, integer),
  app.push_all_logins(), app.follow_logins(), public.set_directory_login(text, text)
  from public, anon, authenticated;
do $$
begin
  if exists (select 1 from pg_roles where rolname = 'service_role') then
    grant execute on function public.set_directory_login(text, text) to service_role;
  end if;
end
$$;

-- الجرد كل ساعة حيث يتوفر المجدول؛ ودونه تبقى المزامنة عند كل تغيير.
do $$
begin
  if exists (select 1 from pg_available_extensions where name = 'pg_cron') then
    create extension if not exists pg_cron;
    execute $job$select cron.schedule('directory-logins', '23 * * * *', 'select app.push_all_logins()')$job$;
  end if;
exception when others then
  raise notice 'pg_cron غير متاح: لا جرد كل ساعة';
end
$$;
