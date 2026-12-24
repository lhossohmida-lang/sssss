-- حدود الدليل وسجل أحداثه، وكلمة سر المطوّر بـbcrypt.
--
-- لا يغيّر جدولاً موجوداً: جداول جديدة في app مغلقة، وتعريف جديد لدوال موجودة بأسمائها ومعاملاتها ونتائجها. كله آمن عند
-- التكرار.

-- ---------------------------------------------------------------------------
-- 1. كلمة سر المطوّر
-- ---------------------------------------------------------------------------

do $$
begin
  if to_regprocedure('extensions.crypt(text,text)') is null and to_regprocedure('public.crypt(text,text)') is null then
    create schema if not exists extensions;
    create extension if not exists pgcrypto with schema extensions;
  end if;
exception when others then
  raise notice 'pgcrypto غير متاح: تبقى بصمة كلمة سر المطوّر كما هي';
end
$$;

-- بصمة bcrypt بكلفة 10؛ null ما دامت القديمة وحدها محفوظة (SHA-256 بملح من 0005).
alter table app.developer_secret add column if not exists strong text
  check (strong is null or strong ~ '^\$2[abxy]\$\d\d\$');

-- bcrypt يقرأ أول 72 بايت فقط: تُجزَّأ الكلمة أولاً فلا يُهمل منها شيء.
create or replace function app.developer_hash(p_key text, p_setting text) returns text
language plpgsql set search_path = '' as $$
declare
  v_input text := encode(sha256(convert_to(p_key, 'UTF8')), 'base64');
  v_hash text;
begin
  if to_regprocedure('extensions.crypt(text,text)') is not null then
    execute 'select extensions.crypt($1, coalesce($2, extensions.gen_salt(''bf'', 10)))' into v_hash using v_input, p_setting;
  elsif to_regprocedure('public.crypt(text,text)') is not null then
    execute 'select public.crypt($1, coalesce($2, public.gen_salt(''bf'', 10)))' into v_hash using v_input, p_setting;
  end if;
  return v_hash;
end
$$;

create or replace function app.set_developer_password(p_password text) returns void
language plpgsql security definer set search_path = '' as $$
declare
  salt text := replace(gen_random_uuid()::text, '-', '');
  v_strong text;
begin
  if char_length(coalesce(p_password, '')) < 10 then
    raise exception 'كلمة سر المطوّر قصيرة (10 رموز على الأقل)';
  end if;
  v_strong := app.developer_hash(p_password, null);
  -- مع bcrypt لا تبقى بصمة سريعة تُخمَّن: يوضع مكانها رقم عشوائي لا يطابق كلمة.
  insert into app.developer_secret (id, salt, hash, strong, updated_at)
  values (true, salt,
          encode(sha256(convert_to(case when v_strong is null then salt || ':' || p_password
                                        else gen_random_uuid()::text || gen_random_uuid()::text end, 'UTF8')), 'hex'),
          v_strong, now())
  on conflict (id) do update
    set salt = excluded.salt, hash = excluded.hash, strong = excluded.strong, updated_at = excluded.updated_at;
end
$$;

-- ---------------------------------------------------------------------------
-- 2. سجل الأحداث وإشعار المطوّر
-- ---------------------------------------------------------------------------

-- نوع الحدث ووقته وأعداد فقط: لا كلمة سر ولا رمز ولا عنوان.
create table if not exists app.security_events (
  id bigint generated always as identity primary key,
  at timestamptz not null default now(),
  kind text not null check (kind ~ '^[a-z_]{3,40}$'),
  source text,
  detail jsonb not null default '{}'::jsonb check (octet_length(detail::text) <= 1000),
  alerted boolean not null default false
);
create index if not exists security_events_kind_idx on app.security_events (kind, at desc);
alter table app.security_events enable row level security;
revoke all on app.security_events from public, anon, authenticated;

-- يسجّل حدثاً ويوقظ إشعار المطوّر (مرة في الساعة لكل نوع). لا يرمي أبداً.
create or replace function app.security_event(p_kind text, p_detail jsonb default '{}'::jsonb) returns void
language plpgsql security definer set search_path = '' as $$
declare
  v_alert boolean;
  v_url text;
  v_secret text;
begin
  perform pg_advisory_xact_lock(hashtextextended('security|' || p_kind, 0));
  v_alert := not exists (
    select 1 from app.security_events e
     where e.kind = p_kind and e.alerted and e.at > now() - interval '1 hour');
  delete from app.security_events e where e.at < now() - interval '90 days';
  insert into app.security_events (kind, source, detail, alerted)
  values (p_kind, app.client_key(), coalesce(p_detail, '{}'::jsonb), v_alert);
  if not v_alert then
    return;
  end if;
  select c.value into v_url from app.notify_config c where c.key = 'url';
  select c.value into v_secret from app.notify_config c where c.key = 'secret';
  if v_url is null or v_secret is null then
    return;
  end if;
  perform net.http_post(
    url := v_url,
    headers := jsonb_build_object('Content-Type', 'application/json', 'x-notify-secret', v_secret),
    body := jsonb_build_object('alert', p_kind),
    timeout_milliseconds := 3000);
exception when others then
  null;
end
$$;

-- كما في 0012 (النتائج والحدود نفسها)، وفوقها: bcrypt، وأول دخول صحيح يحوّل البصمة القديمة إليها، وعشرون محاولة خاطئة
-- من كل العناوين في 10 دقائق حدث يُنبَّه إليه.
create or replace function app.developer_check(p_key text) returns text
language plpgsql security definer set search_path = '' as $$
declare
  client text := 'dev:' || coalesce(app.client_key(), 'local');
  known boolean;
  secret record;
  correct boolean;
begin
  -- طلبات العنوان الواحد واحداً بعد واحد، فلا تسبق دفعة متزامنة العدّ.
  perform pg_advisory_xact_lock(hashtextextended('attempts|' || client, 0));
  known := exists (
    select 1 from app.developer_addresses d
     where d.who = client and d.last_ok_at > now() - interval '30 days'
  );
  if app.missed_attempts(client) >= 10 then
    return case when known then 'rate_limited' else 'denied' end;
  end if;
  if not known and app.missed_attempts('dev:*') >= 100 then
    return 'denied';
  end if;
  select d.salt, d.hash, d.strong into secret from app.developer_secret d where d.id;
  if not found then
    return 'not_configured';
  end if;
  if p_key is null or char_length(p_key) > 200 then
    correct := false;
  elsif secret.strong is not null then
    correct := coalesce(app.developer_hash(p_key, secret.strong) = secret.strong, false);
  else
    correct := encode(sha256(convert_to(secret.salt || ':' || p_key, 'UTF8')), 'hex') = secret.hash;
  end if;
  if not correct then
    perform app.count_missed_attempt(client, 'dev:*');
    if app.missed_attempts('dev:*') = 20 then
      perform app.security_event('developer_password', jsonb_build_object('missed', 20));
    end if;
    return 'denied';
  end if;
  if secret.strong is null then
    perform app.set_developer_password(p_key);
  end if;
  insert into app.developer_addresses as d (who) values (client)
  on conflict (who) do update set last_ok_at = now()
    where d.last_ok_at < now() - interval '1 day';
  delete from app.developer_addresses d where d.last_ok_at < now() - interval '30 days';
  return 'ok';
end
$$;

-- ---------------------------------------------------------------------------
-- 3. رمز الاستعادة لا يبقى بعد انتهاء طلبه
-- ---------------------------------------------------------------------------

-- الرمز يحتاجه المطوّر ليضع الكلمة المؤقتة ما دام الطلب منتظراً، وخادم المدرسة يرفضه بعد 24 ساعة. بعد إنهاء الطلب يُمحى.
create or replace function app.forget_recovery_token() returns trigger
language plpgsql set search_path = '' as $$
begin
  if new.status <> 'pending' then
    new.token := repeat('0', 32);
  end if;
  return new;
end
$$;
drop trigger if exists trg_forget_token on public.recovery_requests;
create trigger trg_forget_token before update on public.recovery_requests
  for each row execute function app.forget_recovery_token();
update public.recovery_requests set token = repeat('0', 32) where status <> 'pending' and token <> repeat('0', 32);

-- ---------------------------------------------------------------------------
-- 4. عدّاد دوال الخادم (قراءة صور أوراق الحضور)
-- ---------------------------------------------------------------------------

create table if not exists app.use_counts (
  key text not null check (char_length(key) between 1 and 200),
  expires_at timestamptz not null,
  used int not null,
  primary key (key, expires_at)
);
create index if not exists use_counts_expires_idx on app.use_counts (expires_at);
alter table app.use_counts enable row level security;
revoke all on app.use_counts from public, anon, authenticated;

-- كما في خادم المدرسة (الترحيل 0027 فيه): يضيف [p_add] إلى عدّاد [p_key] في نافذته ويعيد مجموعه.
create or replace function public.server_count(p_key text, p_seconds int, p_add int) returns int
language plpgsql security definer set search_path = '' as $$
declare
  v_ends timestamptz;
  v_used int;
begin
  if p_seconds not between 10 and 86400 or p_add not between 0 and 1000 then
    raise exception 'invalid' using errcode = '22023';
  end if;
  v_ends := to_timestamp((floor(extract(epoch from now()) / p_seconds) + 1) * p_seconds);
  if p_add = 0 then
    select c.used into v_used from app.use_counts c where c.key = p_key and c.expires_at = v_ends;
    return coalesce(v_used, 0);
  end if;
  delete from app.use_counts c where c.expires_at < now();
  insert into app.use_counts as c (key, expires_at, used) values (p_key, v_ends, p_add)
  on conflict (key, expires_at) do update set used = c.used + excluded.used
  returning c.used into v_used;
  return v_used;
end
$$;
revoke all on function public.server_count(text, int, int) from public, anon, authenticated;
do $$
begin
  if exists (select 1 from pg_roles where rolname = 'service_role') then
    grant execute on function public.server_count(text, int, int) to service_role;
  end if;
end
$$;

revoke all on all functions in schema app from public, anon, authenticated;
