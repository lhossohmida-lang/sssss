-- قواعد أدق للدليل: ما يبلغه المفتاح العام، وحدود المحاولات، وحسابات التجربة، وطلبات الاستعادة.
--
-- إضافات فقط: دوال وجدول داخلي وعمودان. لا يُحذف جدول ولا عمود ولا سجل، ولا تتغير أسماء الدوال ولا معاملاتها ولا
-- أشكال ردودها، فتعمل التطبيقات المثبَّتة كما هي. كله آمن عند التكرار.

-- ---------------------------------------------------------------------------
-- 1. الامتيازات: لا جدول ولا تسلسل ولا دالة داخلية بالمفتاح العام
-- ---------------------------------------------------------------------------

do $$
declare
  t record;
begin
  for t in
    select n.nspname, c.relname, c.relkind from pg_class c join pg_namespace n on n.oid = c.relnamespace
     where n.nspname in ('public', 'app') and c.relkind in ('r', 'p', 'v', 'm', 'S')
       and c.relowner = (select oid from pg_roles where rolname = current_user)
  loop
    execute format('revoke all on %s %I.%I from public, anon, authenticated',
                   case when t.relkind = 'S' then 'sequence' else 'table' end, t.nspname, t.relname);
  end loop;
end
$$;

-- ما يُنشأ بعد هذا الملف مغلق حتى يُمنح صراحةً في ترحيله (كما تفعل كل الترحيلات هنا).
alter default privileges in schema public revoke all on tables from anon, authenticated;
alter default privileges in schema public revoke all on sequences from anon, authenticated;
alter default privileges in schema public revoke all on functions from anon, authenticated;

-- ---------------------------------------------------------------------------
-- 2. عنوان الطالب: مجزّأ، والشبكة الواحدة عنوان واحد
-- ---------------------------------------------------------------------------

-- كما في 0001، وفوقه: عنوان IPv6 يُحسب بشبكته (/64، ما يعطيه المزوّد لبيت واحد)، ولا يُحفظ العنوان نفسه بل بصمته.
create or replace function app.client_key() returns text
language plpgsql stable security definer set search_path = '' as $$
declare
  headers jsonb;
  addr text;
  ip inet;
begin
  begin
    headers := nullif(current_setting('request.headers', true), '')::jsonb;
  exception when others then
    headers := null;
  end;
  addr := nullif(btrim(coalesce(
    headers ->> 'cf-connecting-ip',
    split_part(coalesce(headers ->> 'x-forwarded-for', ''), ',', 1))), '');
  if addr is null then
    return null;
  end if;
  begin
    ip := addr::inet;
    addr := case
      when family(ip) = 6 and not ip <<= '::ffff:0:0/96'::inet then network(set_masklen(ip, 64))::text
      else host(ip)
    end;
  exception when others then
    addr := left(addr, 100);
  end;
  return 'ip:' || encode(sha256(convert_to(
    (select d.pepper from app.directory_pepper d where d.id) || '|' || addr, 'UTF8')), 'hex');
end $$;

-- محاولات [p_who] الخاطئة في نافذة 10 دقائق الجارية.
create or replace function app.missed_attempts(p_who text) returns int
language sql stable security definer set search_path = '' as $$
  select coalesce((
    select a.attempts from app.lookup_attempts a
     where a.who = p_who and a.bucket = floor(extract(epoch from now()) / 600)
  ), 0)
$$;

-- يعدّ محاولة خاطئة لعنوانها [p_who] وللمجموع [p_all].
create or replace function app.count_missed_attempt(p_who text, p_all text) returns void
language plpgsql security definer set search_path = '' as $$
declare
  slot bigint := floor(extract(epoch from now()) / 600);
begin
  delete from app.lookup_attempts t where t.bucket < slot - 1;
  insert into app.lookup_attempts as a (who, bucket, attempts) values (p_who, slot, 1)
  on conflict (who, bucket) do update set attempts = a.attempts + 1;
  insert into app.lookup_attempts as a (who, bucket, attempts) values (p_all, slot, 1)
  on conflict (who, bucket) do update set attempts = a.attempts + 1;
end $$;

-- ---------------------------------------------------------------------------
-- 3. كلمة سر المطوّر
-- ---------------------------------------------------------------------------

-- عناوين دخل منها المطوّر بكلمة سره (بصماتها): حدّ المجموع لا يوقفه عندها.
create table if not exists app.developer_addresses (
  who text primary key,
  last_ok_at timestamptz not null default now()
);
alter table app.developer_addresses enable row level security;
revoke all on app.developer_addresses from public, anon, authenticated;

-- كما في 0005: 'ok' أو 'denied' أو 'rate_limited' أو 'not_configured'، ولا يرمي. الحدود في 10 دقائق: 10 محاولات خاطئة
-- لكل عنوان، و100 لكل العناوين التي لم يدخل منها المطوّر خلال 30 يوماً. من تجاوزها منها يُجاب 'denied' كأي كلمة
-- خاطئة، و'rate_limited' للمطوّر في عنوان يعرفه الدليل.
create or replace function app.developer_check(p_key text) returns text
language plpgsql security definer set search_path = '' as $$
declare
  client text := 'dev:' || coalesce(app.client_key(), 'local');
  known boolean;
  secret record;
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
  select d.salt, d.hash into secret from app.developer_secret d where d.id;
  if not found then
    return 'not_configured';
  end if;
  if p_key is null or char_length(p_key) > 200
     or encode(sha256(convert_to(secret.salt || ':' || p_key, 'UTF8')), 'hex') <> secret.hash then
    perform app.count_missed_attempt(client, 'dev:*');
    return 'denied';
  end if;
  insert into app.developer_addresses as d (who) values (client)
  on conflict (who) do update set last_ok_at = now()
    where d.last_ok_at < now() - interval '1 day';
  delete from app.developer_addresses d where d.last_ok_at < now() - interval '30 days';
  return 'ok';
end $$;

-- ---------------------------------------------------------------------------
-- 4. حساب التجربة: يجمع أجهزته رمز الربط أو العتاد نفسه أو المطوّر
-- ---------------------------------------------------------------------------

-- كما في 0009، إلا أن حسابين بالرقم نفسه يبقيان حسابين. وتبقى التجربة مرة واحدة لكل شخص: يأخذ الحساب وقت أول بدء بهذا
-- الرقم ومدته. ويراهما المطوّر «احتمال تكرار» فيدمجهما إن شاء.
create or replace function public.trial_contact(p_device text, p_name text, p_phone text) returns boolean
language plpgsql security definer set search_path = '' as $$
declare
  clean_name text := btrim(coalesce(p_name, ''));
  clean_phone text := btrim(coalesce(p_phone, ''));
  account uuid;
  first_trial record;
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
  select t.started_at, t.trial_days into first_trial
    from public.trial_accounts t
   where t.contact_phone = clean_phone and t.merged_into is null and t.id <> account
   order by t.started_at, t.created_at
   limit 1;
  if found then
    update public.trial_accounts t
       set started_at = first_trial.started_at,
           trial_days = coalesce(first_trial.trial_days, t.trial_days)
     where t.id = account and t.started_at > first_trial.started_at;
  end if;
  return true;
end $$;

-- كما في 0009، وفوقه: البصمة تطابق بنوعها وقيمتها معاً، ووزنها وزن نوعها.
create or replace function app.find_trial_account(p_device text, p_signals jsonb) returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  account uuid;
begin
  if exists (select 1 from public.trial_devices t where t.device_hash = p_device) then
    return app.adopt_legacy_trial_device(p_device);
  end if;
  with incoming as (
    select distinct e ->> 'hash' as hash, e ->> 'kind' as kind
      from jsonb_array_elements(coalesce(p_signals, '[]'::jsonb)) e
     where app.weight_of(e ->> 'kind') > 0
    union
    select p_device, 'legacy'
  ),
  matched as (
    select distinct app.trial_root(s.account_id) as root, s.signal_hash, app.weight_of(s.kind) as weight
      from public.trial_signals s
      join incoming i on i.hash = s.signal_hash and i.kind = s.kind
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

-- كما في 0009، ومعه في «احتمال تكرار» حساب آخر بالرقم نفسه.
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
           o.contact_phone = a.contact_phone
           or exists (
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

-- ---------------------------------------------------------------------------
-- 5. رمز ربط التجربة
-- ---------------------------------------------------------------------------

-- كما في 0009، والرمز من مولّد عشوائي سرّي.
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
    -- أول 32 بتاً من معرّف عشوائي (كلها عشوائية).
    code := lpad((('x' || left(gen_random_uuid()::text, 8))::bit(32)::bigint % 1000000)::text, 6, '0');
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

-- كما في 0009، وفوقه: 100 محاولة خاطئة لكل العناوين في 10 دقائق (مع 10 لكل عنوان)، والعدّ لا تسبقه دفعة متزامنة.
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
  signals jsonb := coalesce(p_signals, '[]'::jsonb);
  clean text := left(regexp_replace(coalesce(p_code, ''), '\s', '', 'g'), 20);
  code_key text;
  code_row record;
  account uuid;
  mine uuid;
begin
  if p_device is null or p_device !~ '^[0-9a-f]{64}$' or not app.trial_signals_valid(signals) then
    return jsonb_build_object('error', 'invalid');
  end if;
  perform pg_advisory_xact_lock(hashtextextended('attempts|' || client, 0));
  if app.missed_attempts(client) >= 10 or app.missed_attempts('link:*') >= 100 then
    return jsonb_build_object('error', 'rate_limited');
  end if;
  code_key := encode(sha256(convert_to('trial-link|' || clean, 'UTF8')), 'hex');
  select * into code_row from public.trial_link_codes c
   where c.code_hash = code_key and c.used_at is null and c.expires_at > now()
   for update;
  if clean !~ '^[0-9]{6}$' or not found then
    perform app.count_missed_attempt(client, 'link:*');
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

-- ---------------------------------------------------------------------------
-- 6. مزامنة التجارب: حجم محدود
-- ---------------------------------------------------------------------------

-- حجم صفوف كل حساب كما قيس عند آخر رفع.
alter table public.trial_accounts add column if not exists sync_bytes bigint not null default 0;
update public.trial_accounts a
   set sync_bytes = m.bytes
  from (select r.account_id, sum(pg_column_size(r.data)) as bytes from public.trial_rows r group by r.account_id) m
 where m.account_id = a.id and a.sync_bytes = 0;

-- أكبر حجم لصفوف حساب تجربة ولصفوف كل التجارب (القاعدة مشتركة مع بيانات المدارس).
create or replace function app.trial_sync_limits(out per_account bigint, out everyone bigint)
language sql immutable set search_path = '' as $$
  select 67108864::bigint, 268435456::bigint
$$;

-- كما في 0010، وفوقه حدّ الحجم (app.trial_sync_limits): بعده 'full'، والتجربة تبقى تعمل على جهازها.
create or replace function public.trial_sync_push(p_device text, p_changes jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  account uuid;
  total integer;
  stored bigint;
  others bigint;
  incoming integer;
  valid integer;
  accepted integer;
  most record;
begin
  if not app.trial_sync_allowed() then
    return jsonb_build_object('error', 'rate_limited');
  end if;
  account := app.trial_sync_account(p_device);
  if account is null then
    return jsonb_build_object('error', 'no_trial');
  end if;
  if jsonb_typeof(p_changes) is distinct from 'array' or jsonb_array_length(p_changes) > 500 then
    return jsonb_build_object('error', 'invalid');
  end if;
  incoming := jsonb_array_length(p_changes);
  perform pg_advisory_xact_lock(app.trial_lock_key(account));
  select count(*), coalesce(sum(pg_column_size(r.data)), 0) + pg_column_size(p_changes) into total, stored
    from public.trial_rows r where r.account_id = account;
  select coalesce(sum(a.sync_bytes), 0) into others
    from public.trial_accounts a where a.id <> account and a.merged_into is null;
  select * into most from app.trial_sync_limits();
  if total + incoming > 200000 or stored > most.per_account or stored + others > most.everyone then
    return jsonb_build_object('error', 'full');
  end if;

  select count(*) into valid
    from jsonb_array_elements(p_changes) e
   where app.trial_change_valid(e);

  insert into public.trial_rows as r (account_id, tbl, row_key, data, updated_at)
  select account, i.tbl, i.row_key, i.data, i.updated_at
    from (
      select distinct on (e ->> 't', e ->> 'k')
             e ->> 't' as tbl, e ->> 'k' as row_key, e -> 'd' as data, (e ->> 'u')::bigint as updated_at
        from jsonb_array_elements(p_changes) e
       where app.trial_change_valid(e)
       order by e ->> 't', e ->> 'k', (e ->> 'u')::bigint desc
    ) i
  on conflict (account_id, tbl, row_key) do update
     set data = excluded.data,
         updated_at = excluded.updated_at,
         seq = nextval('public.trial_rows_seq')
   where excluded.updated_at >= r.updated_at;
  get diagnostics accepted = row_count;
  update public.trial_accounts a set sync_bytes = stored where a.id = account and a.sync_bytes <> stored;

  -- تنظيف تدريجي: صفوف تجارب انتهت قبل أكثر من 60 يوماً.
  if random() < 0.02 then
    delete from public.trial_rows r
     using public.trial_accounts a
     where a.id = r.account_id
       and a.started_at + make_interval(days => coalesce(a.trial_days, 3) + 60) < now();
    update public.trial_accounts a set sync_bytes = 0
     where a.sync_bytes <> 0
       and a.started_at + make_interval(days => coalesce(a.trial_days, 3) + 60) < now();
  end if;
  return jsonb_build_object(
    'accepted', accepted,
    'skipped', incoming - valid,
    'account', account
  );
end $$;

-- ---------------------------------------------------------------------------
-- 7. طلبات استعادة كلمة السر
-- ---------------------------------------------------------------------------

-- بصمة عنوان من أرسل الطلب (خادم المدرسة).
alter table public.recovery_requests add column if not exists source text
  check (source is null or char_length(source) <= 100);

-- كما في 0005 (عنوان المدرسة يُبحث عنه بين المدارس المسجَّلة وحدها، ولا يُحفظ ما أُرسل)، وفوقه: 200 طلب منتظر للمدرسة منها 40
-- من العنوان الواحد، والطلب الذي مضى عليه أسبوع يُطوى (رمزه لا يقبله خادم المدرسة بعد 7 أيام).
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
  client text := app.client_key();
  waiting int;
  mine int;
begin
  perform app.throttle(30);
  select s.id into school from public.schools s
   where s.url = rtrim(lower(btrim(coalesce(p_school_url, ''))), '/');
  if school is null or p_request_id is null then
    return false;
  end if;
  update public.recovery_requests r
     set status = 'dismissed', resolved_at = now()
   where r.status = 'pending' and r.created_at < now() - interval '7 days';
  select count(*), count(*) filter (where r.source = client) into waiting, mine
    from public.recovery_requests r
   where r.school_id = school and r.status = 'pending';
  if waiting >= 200 or mine >= 40 then
    return false;
  end if;
  begin
    insert into public.recovery_requests (school_id, request_id, token, account_name, role, phone, source)
    values (school, p_request_id, p_token, btrim(p_name), p_role, p_phone, client)
    on conflict (request_id) do nothing;
  exception when check_violation or not_null_violation then
    return false;
  end;
  return true;
end $$;

-- ---------------------------------------------------------------------------
-- 8. الدوال الداخلية: لا يستدعيها إلا مالك القاعدة عبر الدوال العامة
-- ---------------------------------------------------------------------------

revoke all on all functions in schema app from public, anon, authenticated;

-- الدوال العامة التي أعيد تعريفها هنا تبقى مفتوحة للتطبيقات بالمفتاح العام كما كانت، ولو طُبّق هذا الملف وحده.
revoke all on function public.trial_contact(text, text, text),
  public.trial_link_create(text),
  public.trial_link_redeem(text, text, jsonb, text, text, text),
  public.trial_sync_push(text, jsonb),
  public.submit_recovery(text, uuid, text, text, text, text) from public;
grant execute on function public.trial_contact(text, text, text),
  public.trial_link_create(text),
  public.trial_link_redeem(text, text, jsonb, text, text, text),
  public.trial_sync_push(text, jsonb),
  public.submit_recovery(text, uuid, text, text, text, text) to anon, authenticated;
