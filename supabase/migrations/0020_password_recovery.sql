-- استعادة كلمة السر: من نسي كلمة سره يكتب اسمه ورقم هاتفه في شاشة الدخول. إن طابقا حساباً في هذه المدرسة سُجّل
-- طلب بـرمز سرّي عشوائي، وأُرسل (pg_net) إلى دليل المدارس فيصل المطوّر إشعار. يضع المطوّر من واجهته كلمة سر مؤقتة
-- بالرمز نفسه (complete_password_recovery) ويرسلها لصاحبها، فيدخل بها ويُطلب منه تغييرها فوراً
-- (must_change_password). الرمز لا يصل إلى طالب الاستعادة، فلا يستطيع أحد يعرف اسماً ورقماً أن يضع كلمة سر بنفسه.
-- كله آمن عند التكرار.
do $$
begin
  create extension if not exists pg_net;
exception when others then
  raise notice 'pg_net غير متاح: لا تصل طلبات الاستعادة إلى المطوّر من هذا الخادم';
end $$;

create schema if not exists app;

create table if not exists app.password_recovery (
  id uuid primary key default gen_random_uuid(),
  account_id text not null,
  token_hash text not null check (token_hash ~ '^[0-9a-f]{64}$'),
  created_at timestamptz not null default now(),
  used_at timestamptz
);
create index if not exists password_recovery_account_idx on app.password_recovery (account_id, created_at desc);
alter table app.password_recovery enable row level security;
revoke all on app.password_recovery from public, anon, authenticated;

-- دليل المدارس الذي تصله الطلبات (عنوانه ومفتاحه العام، قيمتان عامتان مضمَّنتان في التطبيقات أيضاً).
create table if not exists app.directory_link (
  id boolean primary key default true check (id),
  url text not null check (url ~ '^https://[a-z0-9]{20}\.supabase\.co$'),
  anon_key text not null
);
alter table app.directory_link enable row level security;
revoke all on app.directory_link from public, anon, authenticated;
insert into app.directory_link (id, url, anon_key)
values (true, 'https://smlygpzdndtousbngdod.supabase.co', 'sb_publishable_H4sdn1QKk7FgZptX6jmIDw_BkH8XDzy')
on conflict (id) do update set url = excluded.url, anon_key = excluded.anon_key;

-- الاسم كما يُقارن: دون مسافات زائدة ولا تشكيل ولا تطويل، والهمزات والتاء المربوطة والياء موحّدة.
create or replace function app.recovery_name(p_name text) returns text
language sql immutable as $$
  select nullif(
    translate(
      regexp_replace(
        regexp_replace(lower(btrim(coalesce(p_name, ''))), '[ًٌٍَُِّْـ]', '', 'g'),
        '\s+', ' ', 'g'),
      'أإآٱةى', 'ااااهي'),
    '')
$$;

-- رقم هاتف جزائري بصيغته المحلية (0XXXXXXXXX) أو null.
create or replace function app.recovery_phone(p_phone text) returns text
language plpgsql immutable as $$
declare
  digits text := regexp_replace(coalesce(p_phone, ''), '[\s\-.()]', '', 'g');
begin
  if digits like '+213%' then
    digits := '0' || substr(digits, 5);
  elsif digits like '00213%' then
    digits := '0' || substr(digits, 6);
  end if;
  if digits !~ '^0[567][0-9]{8}$' then
    return null;
  end if;
  return digits;
end $$;

-- يطلب الاستعادة. يعيد:
--  'sent'        طابق حساباً وأُرسل الطلب إلى المطوّر.
--  'no_match'    لا حساب بهذا الاسم وهذا الرقم معاً.
--  'already'     أُرسل طلب لهذا الحساب قبل أقل من 10 دقائق.
--  'busy'        طلبات كثيرة في هذه المدرسة الآن.
--  'unavailable' لا يستطيع هذا الخادم إيصال الطلب (دون pg_net)؛ يتواصل صاحبه مع المطوّر مباشرة.
create or replace function public.request_password_recovery(
  p_name text,
  p_phone text,
  p_school_url text
) returns text
language plpgsql security definer set search_path = '' as $$
declare
  wanted_name text := app.recovery_name(p_name);
  wanted_phone text := app.recovery_phone(p_phone);
  school_url text := rtrim(lower(btrim(coalesce(p_school_url, ''))), '/');
  account record;
  link record;
  token text;
  request uuid;
  recent int;
begin
  if wanted_name is null or wanted_phone is null or school_url !~ '^https://[a-z0-9]{20}\.supabase\.co$' then
    return 'no_match';
  end if;
  select count(*) into recent from app.password_recovery r where r.created_at > now() - interval '10 minutes';
  if recent >= 20 then
    return 'busy';
  end if;
  select u.id, u.display_name, u.role into account
  from public.user_accounts u
  left join public.teachers t on u.role = 'teacher' and t.id = u.entity_id
  left join public.workers w on u.role = 'worker' and w.id = u.entity_id
  left join public.parents pa on u.role = 'parent' and pa.id = u.entity_id
  where u.deleted_at is null
    and u.email !~ '@disabled\.school\.local$'
    and app.recovery_name(u.display_name) = wanted_name
    and wanted_phone = case u.role
      when 'owner' then app.recovery_phone(split_part(u.email, '@', 1))
      when 'teacher' then app.recovery_phone(t.phone)
      when 'worker' then app.recovery_phone(w.phone)
      when 'parent' then app.recovery_phone(pa.phone)
    end
  order by case u.role when 'owner' then 0 when 'worker' then 1 when 'teacher' then 2 else 3 end
  limit 1;
  if not found then
    return 'no_match';
  end if;
  if exists (
    select 1 from app.password_recovery r
    where r.account_id = account.id and r.used_at is null and r.created_at > now() - interval '10 minutes'
  ) then
    return 'already';
  end if;
  select l.url, l.anon_key into link from app.directory_link l where l.id;
  if not found or not exists (
    select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'net' and p.proname = 'http_post'
  ) then
    return 'unavailable';
  end if;
  token := replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', '');
  insert into app.password_recovery (account_id, token_hash)
  values (account.id, encode(sha256(convert_to(token, 'UTF8')), 'hex'))
  returning id into request;
  perform net.http_post(
    url := link.url || '/rest/v1/rpc/submit_recovery',
    headers := jsonb_build_object(
      'Content-Type', 'application/json',
      'apikey', link.anon_key
    ),
    body := jsonb_build_object(
      'p_school_url', school_url,
      'p_request_id', request,
      'p_token', token,
      'p_name', account.display_name,
      'p_role', account.role,
      'p_phone', wanted_phone
    ),
    timeout_milliseconds := 5000
  );
  return 'sent';
end $$;

-- يضع المطوّر كلمة السر المؤقتة بالرمز الذي وصله من الدليل. ينجح مرة واحدة خلال 7 أيام، ويرفع علامة «يجب تغيير
-- كلمة السر» فيُطلب من صاحب الحساب تغييرها فور دخوله. يعيد اسمه وبريد دخوله ودوره ورقم هاتفه (من هذه القاعدة لا من
-- الدليل، فيُرسَل كلمة السر إلى صاحبها الحقيقي).
create or replace function public.complete_password_recovery(
  p_request uuid,
  p_token text,
  p_password text
) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  pending record;
  account record;
  phone text;
  hashed text;
begin
  if char_length(coalesce(p_password, '')) < 8 then
    return jsonb_build_object('error', 'weak');
  end if;
  select r.id, r.account_id, r.token_hash, r.created_at, r.used_at into pending
  from app.password_recovery r where r.id = p_request for update;
  if not found
     or pending.used_at is not null
     or pending.created_at < now() - interval '7 days'
     or pending.token_hash <> encode(sha256(convert_to(coalesce(p_token, ''), 'UTF8')), 'hex') then
    return jsonb_build_object('error', 'invalid');
  end if;
  select u.id, u.email, u.role, u.display_name, u.entity_id into account
  from public.user_accounts u where u.id = pending.account_id and u.deleted_at is null;
  if not found then
    return jsonb_build_object('error', 'invalid');
  end if;
  if to_regclass('auth.users') is not null then
    if exists (
      select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
      where n.nspname = 'extensions' and p.proname = 'crypt'
    ) then
      execute 'select extensions.crypt($1, extensions.gen_salt(''bf''))' into hashed using p_password;
    elsif exists (
      select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
      where n.nspname = 'public' and p.proname = 'crypt'
    ) then
      execute 'select public.crypt($1, public.gen_salt(''bf''))' into hashed using p_password;
    else
      return jsonb_build_object('error', 'unavailable');
    end if;
    execute 'update auth.users set encrypted_password = $1 where id::text = $2'
      using hashed, account.id;
  end if;
  update public.user_accounts u
     set must_change_password = true,
         updated_at = greatest(u.updated_at + 1, (extract(epoch from clock_timestamp()) * 1000)::bigint)
   where u.id = account.id;
  update app.password_recovery r set used_at = now() where r.id = pending.id;
  phone := case account.role
    when 'owner' then app.recovery_phone(split_part(account.email, '@', 1))
    when 'teacher' then (select app.recovery_phone(t.phone) from public.teachers t where t.id = account.entity_id)
    when 'worker' then (select app.recovery_phone(w.phone) from public.workers w where w.id = account.entity_id)
    when 'parent' then (select app.recovery_phone(pa.phone) from public.parents pa where pa.id = account.entity_id)
  end;
  return jsonb_build_object(
    'ok', true,
    'name', account.display_name,
    'email', account.email,
    'role', account.role,
    'phone', phone
  );
end $$;

revoke all on function app.recovery_name(text) from public, anon, authenticated;
revoke all on function app.recovery_phone(text) from public, anon, authenticated;
revoke all on function public.request_password_recovery(text, text, text) from public, anon, authenticated;
revoke all on function public.complete_password_recovery(uuid, text, text) from public, anon, authenticated;
grant execute on function public.request_password_recovery(text, text, text) to anon, authenticated;
grant execute on function public.complete_password_recovery(uuid, text, text) to anon, authenticated;
