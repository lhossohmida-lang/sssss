-- الدخول بلا اختيار المدرسة: يدلّ الدليل على مدرسة صاحب الاسم، وخدمة دخول المدرسة نفسها تتحقق من كلمة السر.
--
-- لا تصل الدليل كلمة سر ولا بصمتها، ولا اسم ولا هاتف: يصله من التطبيق ومن خادم المدرسة sha256 لاسم الدخول الداخلي،
-- ويحفظ بصمة هذا بالملح السرّي (app.directory_pepper). list_schools وresolve_school كما هما للتطبيقات المثبَّتة.
--
-- إضافات فقط، ومطفأ حتى يُشغَّل بـ admin_set_unified_login(true)؛ وإطفاؤه يعيد التطبيقات إلى الطريقة القديمة بلا تحديث.
-- آمن عند التكرار.

-- ---------------------------------------------------------------------------
-- 1. المدرسة: رمزها، ومفتاح مزامنة بصماتها، وهل اكتملت
-- ---------------------------------------------------------------------------

alter table public.schools
  add column if not exists code text,
  add column if not exists login_key_hash text,
  add column if not exists logins_ready boolean not null default false,
  add column if not exists logins_synced_at timestamptz,
  add column if not exists login_run bigint,
  add column if not exists login_parts integer not null default 0;

-- ستة رموز بلا الملتبسة (0 و O، 1 و I و L)، يكتبها الناس بيدهم.
create or replace function app.new_school_code() returns text
language plpgsql volatile security definer set search_path = '' as $$
declare
  letters constant text := 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';
  bytes bytea;
  fresh text;
begin
  loop
    bytes := decode(replace(gen_random_uuid()::text, '-', ''), 'hex');
    -- أول ستة بايتات من المعرّف العشوائي عشوائية كلها.
    select string_agg(substr(letters, get_byte(bytes, i) % 31 + 1, 1), '') into fresh from generate_series(0, 5) i;
    exit when not exists (select 1 from public.schools s where s.code = fresh);
  end loop;
  return fresh;
end $$;

update public.schools s set code = app.new_school_code() where s.code is null;
alter table public.schools alter column code set default app.new_school_code();
alter table public.schools alter column code set not null;
create unique index if not exists schools_code_idx on public.schools (code);

-- ---------------------------------------------------------------------------
-- 2. بصمات أسماء الدخول
-- ---------------------------------------------------------------------------

create table if not exists public.login_prints (
  print text not null,
  school_id uuid not null references public.schools (id) on delete cascade,
  run bigint not null default 0,
  primary key (print, school_id)
);
create index if not exists login_prints_school_idx on public.login_prints (school_id, run);
alter table public.login_prints enable row level security;
revoke all on public.login_prints from public, anon, authenticated;

-- زر الرجوع: مطفأ يعني الطريقة القديمة.
create table if not exists app.unified_login (
  only_row boolean primary key default true check (only_row),
  enabled boolean not null default false,
  changed_at timestamptz not null default now()
);
insert into app.unified_login (only_row) values (true) on conflict do nothing;
alter table app.unified_login enable row level security;
revoke all on app.unified_login from public, anon, authenticated;

-- بصمة [p_login] (sha256 لاسم الدخول)، أو null لغيره.
create or replace function app.login_print(p_login text) returns text
language sql stable security definer set search_path = '' as $$
  select case when p_login ~ '^[0-9a-f]{64}$' then
    encode(sha256(convert_to((select d.pepper from app.directory_pepper d where d.id) || ':login:' || p_login, 'UTF8')), 'hex')
  end
$$;

-- يعدّ محاولة [p_who] في نافذة 10 دقائق ويعيد عددها.
create or replace function app.count_attempt(p_who text) returns integer
language plpgsql security definer set search_path = '' as $$
declare
  slot bigint := floor(extract(epoch from now()) / 600);
  used integer;
begin
  delete from app.lookup_attempts t where t.bucket < slot - 1;
  insert into app.lookup_attempts as a (who, bucket, attempts) values (p_who, slot, 1)
  on conflict (who, bucket) do update set attempts = a.attempts + 1
  returning a.attempts into used;
  return used;
end $$;

-- ---------------------------------------------------------------------------
-- 3. ما تسأله التطبيقات
-- ---------------------------------------------------------------------------

-- هل تعمل الطريقة الجديدة؟ يسأل عنها جهاز بلا مدرسة عند فتحه.
create or replace function public.unified_login_enabled() returns boolean
language sql stable security definer set search_path = '' as $$
  select u.enabled from app.unified_login u
$$;

-- خوادم المدارس المحتملة لاسم الدخول (حتى خمسة): العنوان والمفتاح العام وحدهما، بلا اسم مدرسة. null = الطريقة مطفأة.
--
-- اسم لا يعرفه الدليل يُجاب عنه بمدرسة ثابتة له، فترفضه خدمة دخولها كما ترفض كلمة سر خاطئة: لا يعرف السائل من الجواب
-- هل الاسم موجود. الحد 300 لكل عنوان في 10 دقائق (تلاميذ مدرسة كاملة على شبكة واحدة)، وكثرة السؤال عن اسم واحد حدث
-- يُنبَّه إليه ولا يُقفل به الاسم على صاحبه.
create or replace function public.resolve_login(p_login text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_print text := app.login_print(p_login);
  v_client text := app.client_key();
  v_found jsonb;
begin
  if not (select u.enabled from app.unified_login u) then
    return null;
  end if;
  if v_client is not null and app.count_attempt('login:' || v_client) > 300 then
    raise exception 'rate_limited';
  end if;
  if v_print is null then
    return '[]'::jsonb;
  end if;
  if app.count_attempt('name:' || v_print) = 40 then
    perform app.security_event('login_name_storm');
  end if;
  select jsonb_agg(jsonb_build_object('id', m.id, 'url', m.url, 'publishable_key', m.publishable_key)) into v_found
    from (select s.id, s.url, s.publishable_key
            from public.login_prints p join public.schools s on s.id = p.school_id
           where p.print = v_print and s.logins_ready
           order by s.created_at, s.id limit 5) m;
  if v_found is null then
    select jsonb_agg(jsonb_build_object('id', m.id, 'url', m.url, 'publishable_key', m.publishable_key)) into v_found
      from (select s.id, s.url, s.publishable_key from public.schools s
             where s.logins_ready
             order by encode(sha256(convert_to(v_print || s.id::text, 'UTF8')), 'hex') limit 1) m;
  end if;
  return coalesce(v_found, '[]'::jsonb);
end $$;

-- مدرسة الرمز (لمن فتح اسمه وكلمة سره أكثر من مدرسة، وللزائر)، أو لا شيء.
create or replace function public.resolve_school_code(p_code text)
returns table (id uuid, name text, url text, publishable_key text)
language plpgsql security definer set search_path = '' as $$
declare
  v_client text := app.client_key();
begin
  if v_client is not null and app.count_attempt('code:' || v_client) > 60 then
    raise exception 'rate_limited';
  end if;
  return query
    select s.id, s.name, s.url, s.publishable_key from public.schools s
     where s.code = upper(regexp_replace(coalesce(p_code, ''), '[\s-]', '', 'g'));
end $$;

-- رمز مدرسة هذا الخادم، تعرضه إعدادات الإدارة ليُعطى للناس.
create or replace function public.school_code(p_url text) returns text
language plpgsql security definer set search_path = '' as $$
declare
  v_client text := app.client_key();
begin
  if v_client is not null and app.count_attempt('code:' || v_client) > 60 then
    raise exception 'rate_limited';
  end if;
  return (select s.code from public.schools s where s.url = rtrim(lower(btrim(coalesce(p_url, ''))), '/'));
end $$;

-- ---------------------------------------------------------------------------
-- 4. ما يبعثه خادم المدرسة
-- ---------------------------------------------------------------------------

-- يضيف بصمات ويزيل أخرى بمفتاح مزامنة المدرسة. ومع [p_run] دفعة من جرد كامل قسمُه [p_parts]: حين تصل أقسامه كلها يُزال
-- ما لم يُذكر فيه وتصير المدرسة جاهزة. الجواب: عدد ما وصل، أو -1 لمفتاح لا يصلح.
create or replace function public.school_sync_logins(
  p_slug text,
  p_key text,
  p_add text[],
  p_remove text[] default '{}',
  p_run bigint default null,
  p_parts integer default null
) returns integer
language plpgsql security definer set search_path = '' as $$
declare
  v_client text := 'sync:' || coalesce(app.client_key(), 'local');
  v_school public.schools%rowtype;
begin
  if app.missed_attempts(v_client) >= 20 then
    raise exception 'rate_limited';
  end if;
  select s.* into v_school from public.schools s
   where s.slug = p_slug
     and s.login_key_hash = encode(sha256(convert_to(coalesce(p_key, ''), 'UTF8')), 'hex')
   for update;
  if not found then
    perform app.count_missed_attempt(v_client, 'sync:*');
    return -1;
  end if;
  if cardinality(coalesce(p_add, '{}')) > 2000 or cardinality(coalesce(p_remove, '{}')) > 2000 then
    raise exception 'too_many';
  end if;
  insert into public.login_prints as p (print, school_id, run)
  select distinct app.login_print(l), v_school.id, coalesce(p_run, v_school.login_run, 0)
    from unnest(coalesce(p_add, '{}')) l where app.login_print(l) is not null
  on conflict (print, school_id) do update set run = greatest(p.run, excluded.run);
  delete from public.login_prints p
   where p.school_id = v_school.id
     and p.print in (select app.login_print(l) from unnest(coalesce(p_remove, '{}')) l);
  -- جرد أقدم من آخر جرد بدأ: وصل متأخراً ولا يُحسب.
  if p_run is not null and p_parts is not null and p_run >= coalesce(v_school.login_run, 0) then
    update public.schools s
       set login_run = p_run,
           login_parts = case when s.login_run is distinct from p_run then 1 else s.login_parts + 1 end
     where s.id = v_school.id
    returning s.* into v_school;
    if v_school.login_parts = p_parts then
      delete from public.login_prints p where p.school_id = v_school.id and p.run < p_run;
      update public.schools s set logins_ready = true, logins_synced_at = now() where s.id = v_school.id;
    end if;
  end if;
  return cardinality(coalesce(p_add, '{}'));
end $$;

-- ---------------------------------------------------------------------------
-- 5. للمطوّر بالمفتاح السرّي
-- ---------------------------------------------------------------------------

-- يضع مفتاح مزامنة المدرسة (بصمته وحدها). true إن وُجدت المدرسة.
create or replace function public.admin_set_login_key(p_slug text, p_key text) returns boolean
language plpgsql security definer set search_path = '' as $$
begin
  if length(coalesce(p_key, '')) < 32 then
    raise exception 'مفتاح المزامنة قصير';
  end if;
  update public.schools s set login_key_hash = encode(sha256(convert_to(p_key, 'UTF8')), 'hex') where s.slug = p_slug;
  return found;
end $$;

-- يشغّل الطريقة الجديدة أو يطفئها. الجواب: المدارس المعلنة التي لم تكتمل بصماتها (يدخل أهلها برمز المدرسة).
create or replace function public.admin_set_unified_login(p_enabled boolean) returns text[]
language plpgsql security definer set search_path = '' as $$
begin
  update app.unified_login u set enabled = p_enabled, changed_at = now() where u.enabled is distinct from p_enabled;
  return array(select s.slug from public.schools s where s.listed and not s.logins_ready order by 1);
end $$;

revoke all on function app.new_school_code(), app.login_print(text), app.count_attempt(text)
  from public, anon, authenticated;
revoke all on function public.unified_login_enabled(), public.resolve_login(text), public.resolve_school_code(text),
  public.school_code(text), public.school_sync_logins(text, text, text[], text[], bigint, integer),
  public.admin_set_login_key(text, text), public.admin_set_unified_login(boolean) from public, anon, authenticated;
grant execute on function public.unified_login_enabled(), public.resolve_login(text), public.resolve_school_code(text),
  public.school_code(text), public.school_sync_logins(text, text, text[], text[], bigint, integer)
  to anon, authenticated;
do $$
begin
  if exists (select 1 from pg_roles where rolname = 'service_role') then
    grant execute on function public.admin_set_login_key(text, text), public.admin_set_unified_login(boolean)
      to service_role;
  end if;
end
$$;
