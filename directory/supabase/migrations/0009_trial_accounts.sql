-- حسابات التجربة (10.74–10.77): التجربة مرة واحدة لكل جهاز ولو بعد الفورمات، وربط أجهزة التجربة برمز من 6 أرقام، وآخر ظهور
-- المدارس والتجارب، وتحويل التجربة إلى مدرسة نشطة من واجهة المطوّر.
--
-- - حساب التجربة (trial_accounts) شخص واحد يجرّب على جهاز أو أكثر: له وقت البدء والمدة والاسم والرقم.
-- - بصمات الجهاز (trial_signals) تجزئات SHA-256 لمعرّفات عتاده (لا المعرّفات نفسها)، بأوزان: جهاز يُعرف بمجموع أوزان ≥ 2.
-- - رموز الربط (trial_link_codes) تُخزَّن مجزّأة، صالحة 10 دقائق ولمرة واحدة.
--
-- الجداول مغلقة بالمفتاح العام؛ الدوال وحدها تقرؤها وتكتبها. إضافات فقط، وكله آمن عند التكرار (يُعاد تطبيق كل الترحيلات بالترتيب
-- عند كل نشر، فيعيد هذا الملف تعريف ما سبقه).

-- ---------------------------------------------------------------- الجداول
create table if not exists public.trial_accounts (
  id uuid primary key default gen_random_uuid(),
  started_at timestamptz not null,
  trial_days integer check (trial_days is null or trial_days between 1 and 365),
  contact_name text check (contact_name is null or char_length(contact_name) between 2 and 80),
  contact_phone text check (contact_phone is null or contact_phone ~ '^0[567][0-9]{8}$'),
  contact_at timestamptz,
  followed boolean not null default false,
  school_name text check (school_name is null or char_length(school_name) <= 80),
  last_seen_at timestamptz,
  converted_school_id uuid references public.schools(id) on delete set null,
  converted_at timestamptz,
  conversion jsonb not null default '{}'::jsonb,
  merged_into uuid references public.trial_accounts(id),
  created_at timestamptz not null default now()
);
create index if not exists trial_accounts_phone
  on public.trial_accounts (contact_phone) where merged_into is null;

alter table public.trial_devices
  add column if not exists account_id uuid references public.trial_accounts(id),
  add column if not exists platform text check (platform is null or char_length(platform) <= 20),
  add column if not exists label text check (label is null or char_length(label) <= 120),
  add column if not exists first_seen_at timestamptz default now(),
  add column if not exists last_seen_at timestamptz,
  add column if not exists app_version text check (app_version is null or char_length(app_version) <= 40),
  add column if not exists stats jsonb;
create index if not exists trial_devices_account on public.trial_devices (account_id);

-- البصمة الواحدة قد تصل من حسابين (قيمة عتاد مكرّرة لم يمسكها مرشّح التطبيق)، فالمفتاح (البصمة، الحساب)، ويُعرض
-- الحسابان للمطوّر «احتمال تكرار».
create table if not exists public.trial_signals (
  signal_hash text not null check (signal_hash ~ '^[0-9a-f]{64}$'),
  kind text not null check (char_length(kind) <= 20),
  weight integer not null check (weight between 1 and 2),
  account_id uuid not null references public.trial_accounts(id),
  device_hash text not null,
  first_seen_at timestamptz not null default now(),
  primary key (signal_hash, account_id)
);
create index if not exists trial_signals_account on public.trial_signals (account_id);

create table if not exists public.trial_link_codes (
  code_hash text primary key check (code_hash ~ '^[0-9a-f]{64}$'),
  account_id uuid not null references public.trial_accounts(id),
  created_by_device text not null,
  expires_at timestamptz not null,
  used_at timestamptz,
  used_by_device text,
  created_at timestamptz not null default now()
);
create index if not exists trial_link_codes_device on public.trial_link_codes (created_by_device, created_at desc);

alter table public.schools
  add column if not exists last_seen_at timestamptz,
  add column if not exists last_seen_admin_at timestamptz,
  add column if not exists last_seen_teacher_at timestamptz,
  add column if not exists last_seen_student_at timestamptz;

alter table public.trial_accounts enable row level security;
alter table public.trial_signals enable row level security;
alter table public.trial_link_codes enable row level security;
revoke all on public.trial_accounts from public, anon, authenticated;
revoke all on public.trial_signals from public, anon, authenticated;
revoke all on public.trial_link_codes from public, anon, authenticated;

-- ---------------------------------------------------------------- أدوات داخلية
-- وزن نوع البصمة: 2 لمعرّف يعرّف الجهاز وحده، و1 لقيمة عتاد قد تتكرر (تكفي اثنتان منها)، و0 لما لا يُخزَّن.
create or replace function app.weight_of(p_kind text) returns integer
language sql immutable set search_path = '' as $$
  select case
    when p_kind in ('legacy', 'android_id', 'widevine', 'win_machine', 'ios_vendor', 'keychain') then 2
    when p_kind in ('smbios_uuid', 'board_serial', 'bios_serial', 'disk_serial') then 1
    else 0
  end
$$;

-- بصمات مقبولة الصيغة: مصفوفة من 12 عنصراً على الأكثر، لكلٍّ hash من 64 خانة سداسية و kind نصّي.
-- الأنواع غير المعروفة تُقبل وتُتجاهل (وزنها 0) فلا يُرفض تطبيق أحدث يرسل نوعاً جديداً.
create or replace function app.trial_signals_valid(p_signals jsonb) returns boolean
language sql immutable set search_path = '' as $$
  select case
    when jsonb_typeof(p_signals) is distinct from 'array' then false
    when jsonb_array_length(p_signals) > 12 then false
    else not exists (
      select 1 from jsonb_array_elements(p_signals) e
       where jsonb_typeof(e) <> 'object'
          or coalesce(e ->> 'hash', '') !~ '^[0-9a-f]{64}$'
          or char_length(coalesce(e ->> 'kind', '')) not between 1 and 20
    )
  end
$$;

-- الحساب الحيّ لحساب مدموج (يُتبع merged_into إلى الجذر).
create or replace function app.trial_root(p_account uuid) returns uuid
language plpgsql stable security definer set search_path = '' as $$
declare
  cur uuid := p_account;
  next_id uuid;
  hops integer := 0;
begin
  if cur is null then
    return null;
  end if;
  loop
    select a.merged_into into next_id from public.trial_accounts a where a.id = cur;
    exit when next_id is null or hops > 50;
    cur := next_id;
    hops := hops + 1;
  end loop;
  return cur;
end $$;

-- ينقل جهازاً قديماً (من قبل الحسابات) إلى حساب خاص به: وقت بدئه ومدته واسمه ورقمه، وبصمته بوزن 2.
create or replace function app.adopt_legacy_trial_device(p_device text) returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  d record;
  account uuid;
begin
  select * into d from public.trial_devices t where t.device_hash = p_device for update;
  if not found then
    return null;
  end if;
  if d.account_id is not null then
    return app.trial_root(d.account_id);
  end if;
  insert into public.trial_accounts (started_at, trial_days, contact_name, contact_phone, contact_at, followed, created_at)
  values (d.started_at, d.trial_days, d.contact_name, d.contact_phone, d.contact_at, d.followed, d.started_at)
  returning id into account;
  update public.trial_devices t
     set account_id = account,
         first_seen_at = least(coalesce(t.first_seen_at, d.started_at), d.started_at)
   where t.device_hash = p_device;
  insert into public.trial_signals (signal_hash, kind, weight, account_id, device_hash)
  values (p_device, 'legacy', 2, account, p_device)
  on conflict do nothing;
  return account;
end $$;

-- ترحيل البيانات القائمة: كل جهاز قديم بلا حساب يصير حساباً.
do $$
declare
  d record;
begin
  for d in select t.device_hash from public.trial_devices t where t.account_id is null loop
    perform app.adopt_legacy_trial_device(d.device_hash);
  end loop;
end
$$;

-- حساب جهاز: بصمته نفسها، وإلا الحساب الذي مجموع أوزان بصماته المطابقة ≥ 2 (الأعلى مجموعاً، ثم الأقدم بدءاً).
-- بصمة عتاد واحدة بوزن 1 لا تكفي وحدها.
create or replace function app.find_trial_account(p_device text, p_signals jsonb) returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  account uuid;
begin
  if exists (select 1 from public.trial_devices t where t.device_hash = p_device) then
    return app.adopt_legacy_trial_device(p_device);
  end if;
  with incoming as (
    select distinct e ->> 'hash' as hash
      from jsonb_array_elements(coalesce(p_signals, '[]'::jsonb)) e
     where app.weight_of(e ->> 'kind') > 0
    union
    select p_device
  ),
  matched as (
    select distinct app.trial_root(s.account_id) as root, s.signal_hash, s.weight
      from public.trial_signals s
      join incoming i on i.hash = s.signal_hash
  ),
  scored as (
    select m.root, sum(m.weight) as score
      from (select distinct on (root, signal_hash) root, signal_hash, weight
              from matched order by root, signal_hash, weight desc) m
     group by m.root
  )
  select sc.root into account
    from scored sc
    join public.trial_accounts a on a.id = sc.root
   where sc.score >= 2
   order by sc.score desc, a.started_at, a.created_at
   limit 1;
  return account;
end $$;

-- أعداد فقط من إحصاءات الجهاز (لا أسماء ولا بيانات).
create or replace function app.trial_stats(p_stats jsonb) returns jsonb
language sql immutable set search_path = '' as $$
  select case when jsonb_typeof(p_stats) = 'object' then jsonb_strip_nulls(jsonb_build_object(
    'students', case when jsonb_typeof(p_stats -> 'students') = 'number'
                     then least(greatest((p_stats ->> 'students')::numeric, 0), 1000000)::integer end,
    'teachers', case when jsonb_typeof(p_stats -> 'teachers') = 'number'
                     then least(greatest((p_stats ->> 'teachers')::numeric, 0), 1000000)::integer end,
    'groups', case when jsonb_typeof(p_stats -> 'groups') = 'number'
                   then least(greatest((p_stats ->> 'groups')::numeric, 0), 1000000)::integer end
  )) end
$$;

-- يربط جهازاً وبصماته بحساب، ويحدّث ظهوره وما أُرسل من وصفه.
create or replace function app.attach_trial_device(
  p_account uuid,
  p_device text,
  p_signals jsonb,
  p_platform text,
  p_label text,
  p_app_version text,
  p_stats jsonb
) returns void
language plpgsql security definer set search_path = '' as $$
declare
  clean_platform text := nullif(left(btrim(coalesce(p_platform, '')), 20), '');
  clean_label text := nullif(left(btrim(coalesce(p_label, '')), 120), '');
  clean_version text := nullif(left(btrim(coalesce(p_app_version, '')), 40), '');
  clean_stats jsonb := app.trial_stats(p_stats);
begin
  insert into public.trial_devices as d
    (device_hash, account_id, platform, label, app_version, stats, first_seen_at, last_seen_at)
  values (p_device, p_account, clean_platform, clean_label, clean_version, clean_stats, now(), now())
  on conflict (device_hash) do update
    set account_id = p_account,
        platform = coalesce(excluded.platform, d.platform),
        label = coalesce(excluded.label, d.label),
        app_version = coalesce(excluded.app_version, d.app_version),
        stats = coalesce(excluded.stats, d.stats),
        last_seen_at = now();
  insert into public.trial_signals (signal_hash, kind, weight, account_id, device_hash)
  select distinct on (e ->> 'hash') e ->> 'hash', e ->> 'kind', app.weight_of(e ->> 'kind'), p_account, p_device
    from jsonb_array_elements(coalesce(p_signals, '[]'::jsonb)) e
   where app.weight_of(e ->> 'kind') > 0
  on conflict do nothing;
end $$;

-- «05•••••368» من رقم محلي.
create or replace function app.phone_hint(p_phone text) returns text
language sql immutable set search_path = '' as $$
  select case when p_phone ~ '^0[567][0-9]{8}$'
              then left(p_phone, 2) || '•••••' || right(p_phone, 3) end
$$;

-- ما يعيده الدليل لجهاز في حساب تجربة.
create or replace function app.trial_state(p_account uuid) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'state', 'trial',
    'started_at', a.started_at,
    'now', now(),
    'days', coalesce(a.trial_days, 3),
    'devices', (select count(*) from public.trial_devices d where d.account_id = a.id),
    'contact_known', a.contact_phone is not null,
    'converted', case when s.id is null then null else jsonb_build_object(
      'school', s.name,
      'phone_hint', app.phone_hint(coalesce(a.conversion ->> 'owner_phone', a.contact_phone))
    ) end
  )
  from public.trial_accounts a
  left join public.schools s on s.id = a.converted_school_id
  where a.id = p_account
$$;

-- يدمج حسابين فيبقى الأقدم بدءاً (ثم الأقدم إنشاءً): تنتقل إليه الأجهزة والبصمات والرموز، ويأخذ ما نقصه من الآخر. لا حذف.
create or replace function app.merge_trial_accounts(a uuid, b uuid) returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  ra uuid := app.trial_root(a);
  rb uuid := app.trial_root(b);
  keep record;
  gone record;
begin
  if ra is null or rb is null then
    return coalesce(ra, rb);
  end if;
  if ra = rb then
    return ra;
  end if;
  select * into keep from public.trial_accounts t where t.id = ra for update;
  select * into gone from public.trial_accounts t where t.id = rb for update;
  if (gone.started_at, gone.created_at) < (keep.started_at, keep.created_at) then
    select * into keep from public.trial_accounts t where t.id = rb;
    select * into gone from public.trial_accounts t where t.id = ra;
  end if;
  update public.trial_devices d set account_id = keep.id where d.account_id = gone.id;
  delete from public.trial_signals s
   where s.account_id = gone.id
     and exists (select 1 from public.trial_signals k where k.account_id = keep.id and k.signal_hash = s.signal_hash);
  update public.trial_signals s set account_id = keep.id where s.account_id = gone.id;
  update public.trial_link_codes c set account_id = keep.id where c.account_id = gone.id;
  update public.trial_accounts t
     set contact_name = case when keep.contact_phone is null then gone.contact_name else keep.contact_name end,
         contact_phone = coalesce(keep.contact_phone, gone.contact_phone),
         contact_at = case when keep.contact_phone is null then gone.contact_at else keep.contact_at end,
         school_name = coalesce(keep.school_name, gone.school_name),
         trial_days = coalesce(keep.trial_days, gone.trial_days),
         converted_school_id = coalesce(keep.converted_school_id, gone.converted_school_id),
         converted_at = coalesce(keep.converted_at, gone.converted_at),
         conversion = case when keep.conversion = '{}'::jsonb then gone.conversion else keep.conversion end,
         followed = keep.followed or gone.followed,
         last_seen_at = greatest(keep.last_seen_at, gone.last_seen_at)
   where t.id = keep.id;
  update public.trial_accounts t set merged_into = keep.id where t.id = gone.id;
  return keep.id;
end $$;

-- ---------------------------------------------------------------- دوال التطبيق
-- يسأل عن تجربة هذا الجهاز (ببصمته وبصمات عتاده). p_start = false لا ينشئ شيئاً (فتح التطبيق لا يستهلك تجربة) ويعيد
-- {"state":"none"} لجهاز لم يجرّب. بصمات غير صالحة تعيد null (لا قيد).
create or replace function public.claim_trial_v2(
  p_device text,
  p_signals jsonb,
  p_platform text,
  p_label text,
  p_app_version text,
  p_school_name text,
  p_stats jsonb,
  p_start boolean
) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  signals jsonb := coalesce(p_signals, '[]'::jsonb);
  account uuid;
  clean_school text := nullif(left(btrim(coalesce(p_school_name, '')), 80), '');
begin
  perform app.throttle(60);
  if p_device is null or p_device !~ '^[0-9a-f]{64}$' or not app.trial_signals_valid(signals) then
    return null;
  end if;
  account := app.find_trial_account(p_device, signals);
  if account is null then
    if not coalesce(p_start, false) then
      return jsonb_build_object('state', 'none', 'now', now());
    end if;
    insert into public.trial_accounts (started_at) values (now()) returning id into account;
  end if;
  perform app.attach_trial_device(account, p_device, signals, p_platform, p_label, p_app_version, p_stats);
  update public.trial_accounts t
     set last_seen_at = now(),
         school_name = coalesce(clean_school, t.school_name)
   where t.id = account;
  return app.trial_state(account);
end $$;

-- النسخة الأولى (لإصدارات منشورة): تبدأ التجربة إن لم تبدأ وتعيد الشكل القديم.
create or replace function public.claim_trial(p_device text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  result jsonb;
begin
  result := public.claim_trial_v2(p_device, '[]'::jsonb, null, null, null, null, null, true);
  if result is null then
    return null;
  end if;
  return jsonb_build_object('started_at', result -> 'started_at', 'now', result -> 'now', 'days', result -> 'days');
end $$;

-- يحفظ اسم صاحب التجربة ورقمه في حسابه (ويبدأ تجربة لجهاز لم يُعرف، كما في 0006). حساب حيّ آخر بالرقم نفسه يُدمج فيه
-- فيبقى الأقدم. يعيد false لمدخلات غير صالحة.
create or replace function public.trial_contact(p_device text, p_name text, p_phone text) returns boolean
language plpgsql security definer set search_path = '' as $$
declare
  clean_name text := btrim(coalesce(p_name, ''));
  clean_phone text := btrim(coalesce(p_phone, ''));
  account uuid;
  other record;
begin
  perform app.throttle(60);
  if p_device is null or p_device !~ '^[0-9a-f]{64}$'
     or char_length(clean_name) not between 2 and 80
     or clean_phone !~ '^0[567][0-9]{8}$' then
    return false;
  end if;
  account := app.find_trial_account(p_device, '[]'::jsonb);
  if account is null then
    insert into public.trial_accounts (started_at) values (now()) returning id into account;
    perform app.attach_trial_device(account, p_device, '[]'::jsonb, null, null, null, null);
  end if;
  update public.trial_accounts t
     set contact_name = clean_name, contact_phone = clean_phone, contact_at = now()
   where t.id = account;
  -- الأعمدة القديمة في الجهاز (لواجهة مطوّر قديمة).
  update public.trial_devices d
     set contact_name = clean_name, contact_phone = clean_phone, contact_at = now()
   where d.device_hash = p_device;
  for other in
    select t.id from public.trial_accounts t
     where t.contact_phone = clean_phone and t.merged_into is null and t.id <> account
  loop
    account := app.merge_trial_accounts(account, other.id);
  end loop;
  return true;
end $$;

-- ينشئ رمز ربط من 6 أرقام لحساب هذا الجهاز، صالحاً 10 دقائق ولمرة واحدة (يُلغى ما سبقه). الرمز يُعاد مرة ولا يُخزَّن.
create or replace function public.trial_link_create(p_device text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  account uuid;
  code text;
  code_key text;
  tries integer := 0;
  expires timestamptz := now() + interval '10 minutes';
begin
  perform app.throttle(30);
  if p_device is null or p_device !~ '^[0-9a-f]{64}$' then
    return jsonb_build_object('error', 'no_trial');
  end if;
  select app.trial_root(d.account_id) into account from public.trial_devices d where d.device_hash = p_device;
  if account is null then
    account := app.adopt_legacy_trial_device(p_device);
  end if;
  if account is null then
    return jsonb_build_object('error', 'no_trial');
  end if;
  delete from public.trial_link_codes c where c.created_at < now() - interval '1 day';
  delete from public.trial_link_codes c where c.account_id = account and c.used_at is null;
  loop
    code := lpad((floor(random() * 1000000))::integer::text, 6, '0');
    code_key := encode(sha256(convert_to('trial-link|' || code, 'UTF8')), 'hex');
    tries := tries + 1;
    exit when not exists (
      select 1 from public.trial_link_codes c
       where c.code_hash = code_key and c.used_at is null and c.expires_at > now()
    ) or tries > 20;
  end loop;
  delete from public.trial_link_codes c where c.code_hash = code_key;
  insert into public.trial_link_codes (code_hash, account_id, created_by_device, expires_at)
  values (code_key, account, p_device, expires);
  return jsonb_build_object('code', code, 'expires_at', expires, 'now', now());
end $$;

-- يربط هذا الجهاز بحساب صاحب الرمز (دون إنشاء تجربة جديدة)، أو يدمج حسابه فيه فيبقى الأقدم. 10 محاولات خاطئة لكل عنوان في
-- 10 دقائق ثم {"error":"rate_limited"}. لا ترمي فيُحفظ عدّ المحاولات.
create or replace function public.trial_link_redeem(
  p_device text,
  p_code text,
  p_signals jsonb,
  p_platform text,
  p_label text,
  p_app_version text
) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  client text := 'link:' || coalesce(app.client_key(), 'local');
  slot bigint := floor(extract(epoch from now()) / 600);
  used integer;
  signals jsonb := coalesce(p_signals, '[]'::jsonb);
  clean text := regexp_replace(coalesce(p_code, ''), '\s', '', 'g');
  code_key text;
  code_row record;
  account uuid;
  mine uuid;
begin
  if p_device is null or p_device !~ '^[0-9a-f]{64}$' or not app.trial_signals_valid(signals) then
    return jsonb_build_object('error', 'invalid');
  end if;
  select a.attempts into used from app.lookup_attempts a where a.who = client and a.bucket = slot;
  if coalesce(used, 0) >= 10 then
    return jsonb_build_object('error', 'rate_limited');
  end if;
  code_key := encode(sha256(convert_to('trial-link|' || clean, 'UTF8')), 'hex');
  select * into code_row from public.trial_link_codes c
   where c.code_hash = code_key and c.used_at is null and c.expires_at > now()
   for update;
  if clean !~ '^[0-9]{6}$' or not found then
    delete from app.lookup_attempts t where t.bucket < slot - 1;
    insert into app.lookup_attempts as a (who, bucket, attempts)
    values (client, slot, 1)
    on conflict (who, bucket) do update set attempts = a.attempts + 1;
    return jsonb_build_object('error', 'invalid');
  end if;
  update public.trial_link_codes c
     set used_at = now(), used_by_device = p_device
   where c.code_hash = code_key;
  account := app.trial_root(code_row.account_id);
  mine := app.find_trial_account(p_device, signals);
  if mine is not null and mine <> account then
    account := app.merge_trial_accounts(account, mine);
  end if;
  perform app.attach_trial_device(account, p_device, signals, p_platform, p_label, p_app_version, null);
  update public.trial_accounts t set last_seen_at = now() where t.id = account;
  return app.trial_state(account) || jsonb_build_object('linked', true);
end $$;

-- أجهزة حساب هذا الجهاز، وهل استُعمل آخر رمز أنشأه (ومن استعمله)، لشاشة الرمز.
create or replace function public.trial_link_status(p_device text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  account uuid;
  last_code record;
begin
  perform app.throttle(200);
  if p_device is null or p_device !~ '^[0-9a-f]{64}$' then
    return jsonb_build_object('error', 'no_trial');
  end if;
  select app.trial_root(d.account_id) into account from public.trial_devices d where d.device_hash = p_device;
  if account is null then
    return jsonb_build_object('error', 'no_trial');
  end if;
  select c.used_at, c.used_by_device into last_code
    from public.trial_link_codes c
   where c.created_by_device = p_device
   order by c.created_at desc
   limit 1;
  return jsonb_build_object(
    'devices', coalesce((
      select jsonb_agg(jsonb_build_object(
        'platform', d.platform, 'label', d.label, 'last_seen_at', d.last_seen_at
      ) order by d.first_seen_at, d.device_hash)
      from public.trial_devices d where d.account_id = account
    ), '[]'::jsonb),
    'code_used', last_code.used_at is not null,
    'used_label', (select d.label from public.trial_devices d where d.device_hash = last_code.used_by_device)
  );
end $$;

-- ترخيص المدرسة كما في 0008، ومعه آخر ظهور: العام ولكل تطبيق (admin/teacher/student)، بدقة 5 دقائق تقليلاً للكتابة.
-- p_app اختياري فتعمل الإصدارات القديمة التي ترسل p_url وحده.
drop function if exists public.school_license(text);
create or replace function public.school_license(p_url text, p_app text default null) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  lic record;
  stale timestamptz := now() - interval '5 minutes';
begin
  perform app.throttle(120);
  select s.id, s.license_state, s.license_until, s.features, s.last_seen_at,
         s.last_seen_admin_at, s.last_seen_teacher_at, s.last_seen_student_at
    into lic
  from public.schools s
  where s.url = rtrim(lower(btrim(coalesce(p_url, ''))), '/');
  if not found then
    return null;
  end if;
  if lic.last_seen_at is null or lic.last_seen_at < stale
     or (p_app = 'admin' and (lic.last_seen_admin_at is null or lic.last_seen_admin_at < stale))
     or (p_app = 'teacher' and (lic.last_seen_teacher_at is null or lic.last_seen_teacher_at < stale))
     or (p_app = 'student' and (lic.last_seen_student_at is null or lic.last_seen_student_at < stale)) then
    update public.schools s
       set last_seen_at = now(),
           last_seen_admin_at = case when p_app = 'admin' then now() else s.last_seen_admin_at end,
           last_seen_teacher_at = case when p_app = 'teacher' then now() else s.last_seen_teacher_at end,
           last_seen_student_at = case when p_app = 'student' then now() else s.last_seen_student_at end
     where s.id = lic.id;
  end if;
  return jsonb_build_object(
    'state', lic.license_state,
    'until', lic.license_until,
    'now', now(),
    'features', coalesce(lic.features, '{}'::jsonb)
  );
end $$;

-- ---------------------------------------------------------------- واجهة المطوّر
-- صورة المدرسة كما في 0008، ومعها آخر ظهور.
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
    'features', coalesce(s.features, '{}'::jsonb),
    'paid', coalesce((select sum(p.amount) from public.school_payments p where p.school_id = s.id), 0),
    'payments', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', p.id, 'amount', p.amount, 'kind', p.kind, 'note', p.note, 'paid_at', p.paid_at
      ) order by p.paid_at desc)
      from public.school_payments p where p.school_id = s.id
    ), '[]'::jsonb),
    'last_seen_at', s.last_seen_at,
    'last_seen', jsonb_build_object(
      'admin', s.last_seen_admin_at,
      'teacher', s.last_seen_teacher_at,
      'student', s.last_seen_student_at
    )
  )
  from public.schools s
  where s.id = p_school
$$;

-- حساب تجربة كما تراه واجهة المطوّر: أجهزته (بأول 8 خانات من بصمتها فقط)، وحسابات قد تكون الشخص نفسه.
create or replace function app.developer_trial(p_account uuid) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'id', a.id,
    'device', (select d.device_hash from public.trial_devices d where d.account_id = a.id
                order by d.first_seen_at, d.device_hash limit 1),
    'name', a.contact_name,
    'phone', a.contact_phone,
    'school_name', a.school_name,
    'started_at', a.started_at,
    'days', coalesce(a.trial_days, 3),
    'followed', a.followed,
    'contact_at', a.contact_at,
    'last_seen_at', a.last_seen_at,
    'converted', case when s.id is null then null
                      else jsonb_build_object('slug', s.slug, 'name', s.name, 'at', a.converted_at) end,
    'conversion', a.conversion,
    'devices', coalesce((
      select jsonb_agg(jsonb_build_object(
        'device', left(d.device_hash, 8),
        'platform', d.platform,
        'label', d.label,
        'first_seen_at', d.first_seen_at,
        'last_seen_at', d.last_seen_at,
        'app_version', d.app_version,
        'stats', d.stats
      ) order by d.first_seen_at, d.device_hash)
      from public.trial_devices d where d.account_id = a.id
    ), '[]'::jsonb),
    'suspects', coalesce((
      select jsonb_agg(distinct o.id)
        from public.trial_accounts o
       where o.merged_into is null and o.id <> a.id
         and (
           exists (
             select 1 from public.trial_signals mine
               join public.trial_signals theirs on theirs.signal_hash = mine.signal_hash
              where mine.account_id = a.id and theirs.account_id = o.id
           )
           or exists (
             select 1 from public.trial_devices mine
               join public.trial_devices theirs on theirs.label = mine.label
              where mine.account_id = a.id and theirs.account_id = o.id and mine.label is not null
                and (a.contact_name is null or o.contact_name is null
                     or lower(regexp_replace(a.contact_name, '\s', '', 'g'))
                        = lower(regexp_replace(o.contact_name, '\s', '', 'g')))
           )
         )
    ), '[]'::jsonb)
  )
  from public.trial_accounts a
  left join public.schools s on s.id = a.converted_school_id
  where a.id = p_account
$$;

-- كل ما تعرضه واجهة المطوّر. المفاتيح القديمة بشكلها (trials صف لكل حساب له رقم، و device أي جهاز منه) فتعمل واجهة قديمة،
-- ومعها trial_accounts بأجهزتها.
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
    ), '[]'::jsonb),
    'trials', coalesce((
      select jsonb_agg(jsonb_build_object(
        'device', (select d.device_hash from public.trial_devices d where d.account_id = t.id
                    order by d.first_seen_at, d.device_hash limit 1),
        'name', t.contact_name,
        'phone', t.contact_phone,
        'started_at', t.started_at,
        'contact_at', t.contact_at,
        'followed', t.followed,
        'trial_days', coalesce(t.trial_days, 3)
      ) order by t.started_at desc)
      from (
        select * from public.trial_accounts a
        where a.contact_phone is not null and a.merged_into is null
        order by a.started_at desc
        limit 500
      ) t
    ), '[]'::jsonb),
    'trial_accounts', coalesce((
      select jsonb_agg(app.developer_trial(t.id) order by t.last_seen_at desc nulls last, t.started_at desc)
      from (
        select a.id, a.last_seen_at, a.started_at from public.trial_accounts a
        where a.contact_phone is not null and a.merged_into is null
        order by a.started_at desc
        limit 500
      ) t
    ), '[]'::jsonb),
    'anonymous_trials', (
      select count(*) from public.trial_accounts a where a.contact_phone is null and a.merged_into is null
    )
  );
end $$;

-- «تمّت المتابعة» لحساب جهاز (بمعرّف الجهاز كما في 0006).
create or replace function public.dev_follow_trial(p_key text, p_device text, p_followed boolean) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  verdict text := app.developer_check(p_key);
  account uuid;
begin
  if verdict <> 'ok' then
    return jsonb_build_object('error', verdict);
  end if;
  account := app.adopt_legacy_trial_device(p_device);
  if account is null then
    return jsonb_build_object('error', 'not_found');
  end if;
  update public.trial_accounts t set followed = coalesce(p_followed, false) where t.id = account;
  update public.trial_devices d set followed = coalesce(p_followed, false) where d.account_id = account;
  return jsonb_build_object('ok', true);
end $$;

-- مدة تجربة حساب جهاز (بمعرّف الجهاز كما في 0007).
create or replace function public.dev_set_trial_days(p_key text, p_device text, p_days integer) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  verdict text := app.developer_check(p_key);
  account uuid;
begin
  if verdict <> 'ok' then
    return jsonb_build_object('error', verdict);
  end if;
  if p_days is not null and p_days not between 1 and 365 then
    return jsonb_build_object('error', 'invalid_days');
  end if;
  account := app.adopt_legacy_trial_device(p_device);
  if account is null then
    return jsonb_build_object('error', 'not_found');
  end if;
  update public.trial_accounts t set trial_days = p_days where t.id = account;
  update public.trial_devices d set trial_days = p_days where d.account_id = account;
  return jsonb_build_object('ok', true, 'days', coalesce(p_days, 3));
end $$;

-- يدمج حسابي تجربة يدوياً (المطوّر)؛ يبقى الأقدم.
create or replace function public.dev_merge_trials(p_key text, p_a uuid, p_b uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  verdict text := app.developer_check(p_key);
  kept uuid;
begin
  if verdict <> 'ok' then
    return jsonb_build_object('error', verdict);
  end if;
  if not exists (select 1 from public.trial_accounts t where t.id = p_a)
     or not exists (select 1 from public.trial_accounts t where t.id = p_b) then
    return jsonb_build_object('error', 'not_found');
  end if;
  kept := app.merge_trial_accounts(p_a, p_b);
  return jsonb_build_object('ok', true, 'account', app.developer_trial(kept));
end $$;

-- يحفظ تقدّم معالج التحويل. مفاتيح محدّدة فقط، ولا شيء يشبه سرّاً (مفتاح سرّي أو رمز وصول أو JWT).
create or replace function public.dev_trial_conversion(p_key text, p_account uuid, p_progress jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  verdict text := app.developer_check(p_key);
  account uuid;
  item record;
  saved jsonb;
begin
  if verdict <> 'ok' then
    return jsonb_build_object('error', verdict);
  end if;
  if jsonb_typeof(p_progress) <> 'object' or char_length(p_progress::text) > 4000 then
    return jsonb_build_object('error', 'invalid');
  end if;
  for item in select * from jsonb_each(p_progress) loop
    if item.key not in ('slug', 'school_name', 'owner_phone', 'listed', 'project_ref', 'publishable_key', 'steps') then
      return jsonb_build_object('error', 'invalid');
    end if;
    if item.key = 'steps' then
      if jsonb_typeof(item.value) <> 'object' or exists (
        select 1 from jsonb_each(item.value) s
         where s.key !~ '^[0-9]{1,2}$' or jsonb_typeof(s.value) <> 'boolean'
      ) then
        return jsonb_build_object('error', 'invalid');
      end if;
    elsif item.key = 'listed' then
      if jsonb_typeof(item.value) not in ('boolean', 'null') then
        return jsonb_build_object('error', 'invalid');
      end if;
    elsif jsonb_typeof(item.value) not in ('string', 'null') or char_length(coalesce(item.value #>> '{}', '')) > 200 then
      return jsonb_build_object('error', 'invalid');
    end if;
  end loop;
  if p_progress::text ~ '(sb_secret_|sbp_|eyJ|service_role)'
     or (p_progress ? 'publishable_key' and jsonb_typeof(p_progress -> 'publishable_key') = 'string'
         and p_progress ->> 'publishable_key' !~ '^sb_publishable_[A-Za-z0-9_-]+$') then
    return jsonb_build_object('error', 'invalid');
  end if;
  account := app.trial_root(p_account);
  if account is null or not exists (select 1 from public.trial_accounts t where t.id = account) then
    return jsonb_build_object('error', 'not_found');
  end if;
  update public.trial_accounts t
     set conversion = jsonb_strip_nulls(
           coalesce(t.conversion, '{}'::jsonb)
           || (p_progress - 'steps')
           || case when p_progress ? 'steps'
                   then jsonb_build_object('steps', coalesce(t.conversion -> 'steps', '{}'::jsonb) || (p_progress -> 'steps'))
                   else '{}'::jsonb end
         )
   where t.id = account
   returning t.conversion into saved;
  return jsonb_build_object('ok', true, 'conversion', saved);
end $$;

-- يربط حساب التجربة بمدرسته الحقيقية بعد تسجيلها، فترى أجهزة الزبون «مدرستك جاهزة».
create or replace function public.dev_convert_trial(p_key text, p_account uuid, p_slug text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  verdict text := app.developer_check(p_key);
  account uuid;
  school uuid;
begin
  if verdict <> 'ok' then
    return jsonb_build_object('error', verdict);
  end if;
  account := app.trial_root(p_account);
  select s.id into school from public.schools s where s.slug = p_slug;
  if account is null or school is null
     or not exists (select 1 from public.trial_accounts t where t.id = account) then
    return jsonb_build_object('error', 'not_found');
  end if;
  update public.trial_accounts t
     set converted_school_id = school, converted_at = coalesce(t.converted_at, now())
   where t.id = account;
  return jsonb_build_object('ok', true, 'account', app.developer_trial(account));
end $$;

-- تسجيل دفعة كما في 0005، مع p_extend: false مع العربون يسجّل الدفعة ولا يغيّر الموعد (مدرسة سُجّلت اليوم أخذت شهرها).
create or replace function public.dev_record_payment(
  p_key text,
  p_slug text,
  p_amount integer,
  p_kind text,
  p_note text,
  p_extend boolean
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
  if p_kind = 'deposit' and school.license_state <> 'perpetual' and coalesce(p_extend, true) then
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

create or replace function public.dev_record_payment(
  p_key text,
  p_slug text,
  p_amount integer,
  p_kind text,
  p_note text
) returns jsonb
language sql security definer set search_path = '' as $$
  select public.dev_record_payment(p_key, p_slug, p_amount, p_kind, p_note, true)
$$;

-- ---------------------------------------------------------------- الصلاحيات
revoke all on function app.weight_of(text) from public, anon, authenticated;
revoke all on function app.trial_signals_valid(jsonb) from public, anon, authenticated;
revoke all on function app.trial_root(uuid) from public, anon, authenticated;
revoke all on function app.adopt_legacy_trial_device(text) from public, anon, authenticated;
revoke all on function app.find_trial_account(text, jsonb) from public, anon, authenticated;
revoke all on function app.trial_stats(jsonb) from public, anon, authenticated;
revoke all on function app.attach_trial_device(uuid, text, jsonb, text, text, text, jsonb) from public, anon, authenticated;
revoke all on function app.phone_hint(text) from public, anon, authenticated;
revoke all on function app.trial_state(uuid) from public, anon, authenticated;
revoke all on function app.merge_trial_accounts(uuid, uuid) from public, anon, authenticated;
revoke all on function app.developer_school(uuid) from public, anon, authenticated;
revoke all on function app.developer_trial(uuid) from public, anon, authenticated;

revoke all on function public.claim_trial_v2(text, jsonb, text, text, text, text, jsonb, boolean)
  from public, anon, authenticated;
revoke all on function public.claim_trial(text) from public, anon, authenticated;
revoke all on function public.trial_contact(text, text, text) from public, anon, authenticated;
revoke all on function public.trial_link_create(text) from public, anon, authenticated;
revoke all on function public.trial_link_redeem(text, text, jsonb, text, text, text) from public, anon, authenticated;
revoke all on function public.trial_link_status(text) from public, anon, authenticated;
revoke all on function public.school_license(text, text) from public, anon, authenticated;
revoke all on function public.dev_overview(text) from public, anon, authenticated;
revoke all on function public.dev_follow_trial(text, text, boolean) from public, anon, authenticated;
revoke all on function public.dev_set_trial_days(text, text, integer) from public, anon, authenticated;
revoke all on function public.dev_merge_trials(text, uuid, uuid) from public, anon, authenticated;
revoke all on function public.dev_trial_conversion(text, uuid, jsonb) from public, anon, authenticated;
revoke all on function public.dev_convert_trial(text, uuid, text) from public, anon, authenticated;
revoke all on function public.dev_record_payment(text, text, integer, text, text, boolean) from public, anon, authenticated;
revoke all on function public.dev_record_payment(text, text, integer, text, text) from public, anon, authenticated;

grant execute on function public.claim_trial_v2(text, jsonb, text, text, text, text, jsonb, boolean)
  to anon, authenticated;
grant execute on function public.claim_trial(text) to anon, authenticated;
grant execute on function public.trial_contact(text, text, text) to anon, authenticated;
grant execute on function public.trial_link_create(text) to anon, authenticated;
grant execute on function public.trial_link_redeem(text, text, jsonb, text, text, text) to anon, authenticated;
grant execute on function public.trial_link_status(text) to anon, authenticated;
grant execute on function public.school_license(text, text) to anon, authenticated;
grant execute on function public.dev_overview(text) to anon, authenticated;
grant execute on function public.dev_follow_trial(text, text, boolean) to anon, authenticated;
grant execute on function public.dev_set_trial_days(text, text, integer) to anon, authenticated;
grant execute on function public.dev_merge_trials(text, uuid, uuid) to anon, authenticated;
grant execute on function public.dev_trial_conversion(text, uuid, jsonb) to anon, authenticated;
grant execute on function public.dev_convert_trial(text, uuid, text) to anon, authenticated;
grant execute on function public.dev_record_payment(text, text, integer, text, text, boolean) to anon, authenticated;
grant execute on function public.dev_record_payment(text, text, integer, text, text) to anon, authenticated;
do $$
begin
  if exists (select 1 from pg_roles where rolname = 'service_role') then
    grant execute on function public.claim_trial(text) to service_role;
    grant execute on function public.claim_trial_v2(text, jsonb, text, text, text, text, jsonb, boolean) to service_role;
  end if;
end
$$;
