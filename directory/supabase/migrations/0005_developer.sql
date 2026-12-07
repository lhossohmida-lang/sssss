-- واجهة المطوّر: يرى صاحب البرنامج كل المدارس المسجَّلة وما دفعته كل واحدة، ويسجّل الدفعات من تطبيق الإدارة
-- (العربون يعطي شهراً، والباقي يجعل البرنامج نهائياً)، ويتلقى طلبات استعادة كلمة السر من خوادم المدارس.
--
-- لا حساب للمطوّر في أي مدرسة: يدخل بكلمة سر المطوّر وحدها، وتُحفظ بصمتها (SHA-256 بملح) هنا فقط ويضبطها مسار
-- directory-deploy من سرّ GitHub باسم DEVELOPER_PASSWORD. كل دالة للمطوّر تتحقق منها أولاً، ومحاولات الخطأ
-- محدودة لكل عنوان IP (10 في 10 دقائق). الجداول مغلقة بالمفتاح العام. كله آمن عند التكرار.

do $$
begin
  create extension if not exists pg_net;
exception when others then
  raise notice 'pg_net غير متاح: لا إشعارات للمطوّر من هذا الدليل';
end $$;

-- بصمة كلمة سر المطوّر (صف واحد).
create table if not exists app.developer_secret (
  id boolean primary key default true check (id),
  salt text not null,
  hash text not null check (hash ~ '^[0-9a-f]{64}$'),
  updated_at timestamptz not null default now()
);

-- دفعات المدارس كما يسجّلها المطوّر.
create table if not exists public.school_payments (
  id uuid primary key default gen_random_uuid(),
  school_id uuid not null references public.schools (id) on delete cascade,
  amount integer not null check (amount > 0 and amount <= 100000000),
  kind text not null check (kind in ('deposit', 'remainder', 'other')),
  note text check (note is null or char_length(note) <= 200),
  -- clock_timestamp لا now: دفعتان في معاملة واحدة تبقيان مرتّبتين.
  paid_at timestamptz not null default clock_timestamp()
);
create index if not exists school_payments_school_idx on public.school_payments (school_id, paid_at desc);

-- طلبات استعادة كلمة السر: يرسلها خادم المدرسة (pg_net) بعد أن يطابق الاسم ورقم الهاتف حساباً عنده. الرمز
-- يثبت للمدرسة أن الطلب منها، ولا يصل إلا إلى المطوّر (dev_overview) الذي يضبط به كلمة السر المؤقتة.
create table if not exists public.recovery_requests (
  id uuid primary key default gen_random_uuid(),
  school_id uuid not null references public.schools (id) on delete cascade,
  request_id uuid not null unique,
  token text not null check (char_length(token) between 32 and 200),
  account_name text not null check (char_length(account_name) between 1 and 120),
  role text not null check (role in ('owner', 'worker', 'teacher', 'parent')),
  phone text not null check (phone ~ '^0[567][0-9]{8}$'),
  status text not null default 'pending' check (status in ('pending', 'done', 'dismissed')),
  created_at timestamptz not null default now(),
  resolved_at timestamptz
);
create index if not exists recovery_requests_pending_idx
  on public.recovery_requests (status, created_at desc);

-- أجهزة المطوّر (معرّف تثبيت Firebase) التي تصلها الإشعارات.
create table if not exists public.developer_devices (
  installation_id text primary key check (char_length(installation_id) between 10 and 256),
  created_at timestamptz not null default now()
);

-- عنوان دالة إشعار المطوّر وسرّها المشترك (يضبطهما مسار directory-deploy).
create table if not exists app.notify_config (
  key text primary key check (key in ('url', 'secret')),
  value text not null
);

alter table app.developer_secret enable row level security;
alter table public.school_payments enable row level security;
alter table public.recovery_requests enable row level security;
alter table public.developer_devices enable row level security;
alter table app.notify_config enable row level security;
revoke all on app.developer_secret from public, anon, authenticated;
revoke all on public.school_payments from public, anon, authenticated;
revoke all on public.recovery_requests from public, anon, authenticated;
revoke all on public.developer_devices from public, anon, authenticated;
revoke all on app.notify_config from public, anon, authenticated;

-- يضبط كلمة سر المطوّر (يستدعيه مسار النشر بصلاحية مالك القاعدة؛ لا يصله أي مفتاح).
create or replace function app.set_developer_password(p_password text) returns void
language plpgsql security definer set search_path = '' as $$
declare
  salt text := replace(gen_random_uuid()::text, '-', '');
begin
  if char_length(coalesce(p_password, '')) < 10 then
    raise exception 'كلمة سر المطوّر قصيرة (10 رموز على الأقل)';
  end if;
  insert into app.developer_secret (id, salt, hash, updated_at)
  values (true, salt, encode(sha256(convert_to(salt || ':' || p_password, 'UTF8')), 'hex'), now())
  on conflict (id) do update
    set salt = excluded.salt, hash = excluded.hash, updated_at = excluded.updated_at;
end $$;

-- يضبط عنوان دالة الإشعار وسرّها (مسار النشر وحده).
create or replace function app.set_notify_config(p_url text, p_secret text) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if p_url !~ '^https://[^/]+/' or char_length(coalesce(p_secret, '')) < 32 then
    raise exception 'إعداد إشعار المطوّر غير صالح';
  end if;
  insert into app.notify_config (key, value)
  values ('url', p_url), ('secret', p_secret)
  on conflict (key) do update set value = excluded.value;
end $$;

-- يتحقق من كلمة سر المطوّر: 'ok' أو 'denied' أو 'rate_limited' أو 'not_configured'. لا يرمي، فيُحفظ عدّ
-- المحاولات الخاطئة (الرمي يلغي المعاملة كلها).
create or replace function app.developer_check(p_key text) returns text
language plpgsql security definer set search_path = '' as $$
declare
  client text := 'dev:' || coalesce(app.client_key(), 'local');
  slot bigint := floor(extract(epoch from now()) / 600);
  used int;
  secret record;
begin
  select a.attempts into used from app.lookup_attempts a where a.who = client and a.bucket = slot;
  if coalesce(used, 0) >= 10 then
    return 'rate_limited';
  end if;
  select d.salt, d.hash into secret from app.developer_secret d where d.id;
  if not found then
    return 'not_configured';
  end if;
  if p_key is null
     or encode(sha256(convert_to(secret.salt || ':' || p_key, 'UTF8')), 'hex') <> secret.hash then
    insert into app.lookup_attempts as a (who, bucket, attempts)
    values (client, slot, 1)
    on conflict (who, bucket) do update set attempts = a.attempts + 1;
    return 'denied';
  end if;
  return 'ok';
end $$;

-- صورة المدرسة كما تراها واجهة المطوّر.
create or replace function app.developer_school(p_school uuid) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'slug', s.slug,
    'name', s.name,
    'url', s.url,
    'key', s.publishable_key,
    'listed', s.listed,
    'created_at', s.created_at,
    'license_state', s.license_state,
    'license_until', s.license_until,
    'paid', coalesce((select sum(p.amount) from public.school_payments p where p.school_id = s.id), 0),
    'payments', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', p.id, 'amount', p.amount, 'kind', p.kind, 'note', p.note, 'paid_at', p.paid_at
      ) order by p.paid_at desc)
      from public.school_payments p where p.school_id = s.id
    ), '[]'::jsonb)
  )
  from public.schools s
  where s.id = p_school
$$;

-- كل ما تعرضه واجهة المطوّر: المدارس بدفعاتها وترخيصها، وطلبات استعادة كلمة السر المنتظِرة، ووقت الدليل.
create or replace function public.dev_overview(p_key text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  verdict text := app.developer_check(p_key);
begin
  if verdict <> 'ok' then
    return jsonb_build_object('error', verdict);
  end if;
  delete from public.recovery_requests r
   where r.status <> 'pending' and r.created_at < now() - interval '30 days';
  return jsonb_build_object(
    'now', now(),
    'schools', coalesce((
      select jsonb_agg(app.developer_school(s.id) order by s.created_at desc) from public.schools s
    ), '[]'::jsonb),
    'recoveries', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', r.id,
        'request_id', r.request_id,
        'token', r.token,
        'name', r.account_name,
        'role', r.role,
        'phone', r.phone,
        'created_at', r.created_at,
        'school_name', s.name,
        'school_url', s.url,
        'school_key', s.publishable_key
      ) order by r.created_at desc)
      from public.recovery_requests r
      join public.schools s on s.id = r.school_id
      where r.status = 'pending'
    ), '[]'::jsonb)
  );
end $$;

-- يسجّل دفعة: العربون يعطي شهراً (من اليوم، أو من نهاية الشهر الجاري إن لم ينتهِ)، والباقي يجعل البرنامج نهائياً،
-- و«أخرى» تُسجَّل فقط. مدرسة نهائية لا يُنقص ترخيصها عربون.
create or replace function public.dev_record_payment(
  p_key text,
  p_slug text,
  p_amount integer,
  p_kind text,
  p_note text
) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  verdict text := app.developer_check(p_key);
  school record;
begin
  if verdict <> 'ok' then
    return jsonb_build_object('error', verdict);
  end if;
  if p_kind not in ('deposit', 'remainder', 'other') or coalesce(p_amount, 0) <= 0 then
    return jsonb_build_object('error', 'invalid');
  end if;
  select s.id, s.license_state, s.license_until into school
  from public.schools s where s.slug = p_slug for update;
  if not found then
    return jsonb_build_object('error', 'not_found');
  end if;
  insert into public.school_payments (school_id, amount, kind, note)
  values (school.id, p_amount, p_kind, nullif(btrim(coalesce(p_note, '')), ''));
  if p_kind = 'deposit' and school.license_state <> 'perpetual' then
    update public.schools s
       set license_state = 'deposit',
           license_until = greatest(coalesce(school.license_until, now()), now()) + interval '1 month'
     where s.id = school.id;
  elsif p_kind = 'remainder' then
    update public.schools s
       set license_state = 'perpetual', license_until = null
     where s.id = school.id;
  end if;
  return jsonb_build_object('ok', true, 'school', app.developer_school(school.id));
end $$;

-- يحذف دفعة سُجّلت خطأً (لا يمسّ الترخيص: يُصحَّح بـ dev_set_license).
create or replace function public.dev_delete_payment(p_key text, p_id uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  verdict text := app.developer_check(p_key);
  school uuid;
begin
  if verdict <> 'ok' then
    return jsonb_build_object('error', verdict);
  end if;
  delete from public.school_payments p where p.id = p_id returning p.school_id into school;
  if school is null then
    return jsonb_build_object('error', 'not_found');
  end if;
  return jsonb_build_object('ok', true, 'school', app.developer_school(school));
end $$;

-- يضبط ترخيص مدرسة يدوياً: 'perpetual' نهائي، و'deposit' حتى p_until (إيقافها الآن = موعد مضى).
create or replace function public.dev_set_license(
  p_key text,
  p_slug text,
  p_state text,
  p_until timestamptz
) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  verdict text := app.developer_check(p_key);
  school uuid;
begin
  if verdict <> 'ok' then
    return jsonb_build_object('error', verdict);
  end if;
  if p_state not in ('deposit', 'perpetual') or (p_state = 'deposit' and p_until is null) then
    return jsonb_build_object('error', 'invalid');
  end if;
  update public.schools s
     set license_state = p_state,
         license_until = case when p_state = 'perpetual' then null else p_until end
   where s.slug = p_slug
   returning s.id into school;
  if school is null then
    return jsonb_build_object('error', 'not_found');
  end if;
  return jsonb_build_object('ok', true, 'school', app.developer_school(school));
end $$;

-- ينهي طلب استعادة (أُرسلت كلمة السر المؤقتة، أو تُجوهل).
create or replace function public.dev_resolve_recovery(p_key text, p_id uuid, p_status text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  verdict text := app.developer_check(p_key);
begin
  if verdict <> 'ok' then
    return jsonb_build_object('error', verdict);
  end if;
  if p_status not in ('done', 'dismissed') then
    return jsonb_build_object('error', 'invalid');
  end if;
  update public.recovery_requests r
     set status = p_status, resolved_at = now()
   where r.id = p_id;
  return jsonb_build_object('ok', found);
end $$;

-- يسجّل جهاز المطوّر لتصله إشعارات طلبات الاستعادة.
create or replace function public.dev_register_device(p_key text, p_installation text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  verdict text := app.developer_check(p_key);
begin
  if verdict <> 'ok' then
    return jsonb_build_object('error', verdict);
  end if;
  if char_length(coalesce(p_installation, '')) not between 10 and 256 then
    return jsonb_build_object('error', 'invalid');
  end if;
  insert into public.developer_devices (installation_id) values (p_installation)
  on conflict (installation_id) do nothing;
  return jsonb_build_object('ok', true);
end $$;

-- يستقبل طلب استعادة من خادم مدرسة مسجَّلة. يعيد false لمدرسة غير معروفة أو عند كثرة الطلبات المنتظِرة.
create or replace function public.submit_recovery(
  p_school_url text,
  p_request_id uuid,
  p_token text,
  p_name text,
  p_role text,
  p_phone text
) returns boolean
language plpgsql security definer set search_path = '' as $$
declare
  school uuid;
  waiting int;
begin
  perform app.throttle(30);
  select s.id into school from public.schools s
   where s.url = rtrim(lower(btrim(coalesce(p_school_url, ''))), '/');
  if school is null or p_request_id is null then
    return false;
  end if;
  select count(*) into waiting from public.recovery_requests r
   where r.school_id = school and r.status = 'pending';
  if waiting >= 50 then
    return false;
  end if;
  begin
    insert into public.recovery_requests (school_id, request_id, token, account_name, role, phone)
    values (school, p_request_id, p_token, btrim(p_name), p_role, p_phone)
    on conflict (request_id) do nothing;
  exception when check_violation or not_null_violation then
    return false;
  end;
  return true;
end $$;

-- يوقظ دالة إشعار المطوّر بعد كل طلب جديد. دون إعداد أو دون pg_net لا يحدث شيء ولا يتعطل الإدراج.
create or replace function app.notify_developer() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  endpoint text;
  shared text;
begin
  select value into endpoint from app.notify_config where key = 'url';
  select value into shared from app.notify_config where key = 'secret';
  if endpoint is null or shared is null then
    return new;
  end if;
  begin
    perform net.http_post(
      url := endpoint,
      headers := jsonb_build_object('Content-Type', 'application/json', 'x-notify-secret', shared),
      body := jsonb_build_object('id', new.id),
      timeout_milliseconds := 3000
    );
  exception when others then
    null;
  end;
  return new;
end $$;
drop trigger if exists trg_notify_developer on public.recovery_requests;
create trigger trg_notify_developer after insert on public.recovery_requests
  for each row execute function app.notify_developer();

revoke all on function app.set_developer_password(text) from public, anon, authenticated;
revoke all on function app.set_notify_config(text, text) from public, anon, authenticated;
revoke all on function app.developer_check(text) from public, anon, authenticated;
revoke all on function app.developer_school(uuid) from public, anon, authenticated;
revoke all on function public.dev_overview(text) from public, anon, authenticated;
revoke all on function public.dev_record_payment(text, text, integer, text, text) from public, anon, authenticated;
revoke all on function public.dev_delete_payment(text, uuid) from public, anon, authenticated;
revoke all on function public.dev_set_license(text, text, text, timestamptz) from public, anon, authenticated;
revoke all on function public.dev_resolve_recovery(text, uuid, text) from public, anon, authenticated;
revoke all on function public.dev_register_device(text, text) from public, anon, authenticated;
revoke all on function public.submit_recovery(text, uuid, text, text, text, text) from public, anon, authenticated;
grant execute on function public.dev_overview(text) to anon, authenticated;
grant execute on function public.dev_record_payment(text, text, integer, text, text) to anon, authenticated;
grant execute on function public.dev_delete_payment(text, uuid) to anon, authenticated;
grant execute on function public.dev_set_license(text, text, text, timestamptz) to anon, authenticated;
grant execute on function public.dev_resolve_recovery(text, uuid, text) to anon, authenticated;
grant execute on function public.dev_register_device(text, text) to anon, authenticated;
grant execute on function public.submit_recovery(text, uuid, text, text, text, text) to anon, authenticated;
do $$
begin
  if exists (select 1 from pg_roles where rolname = 'service_role') then
    grant select, delete on public.developer_devices to service_role;
    grant select on public.recovery_requests to service_role;
    grant select on public.schools to service_role;
  end if;
end
$$;
