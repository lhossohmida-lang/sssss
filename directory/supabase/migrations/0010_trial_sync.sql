-- مزامنة التجارب المربوطة (طلب صاحب المشروع 2026-12-15): أجهزة حساب التجربة الواحد ترى البيانات نفسها (التلاميذ والحسابات
-- وكل شيء) كالمدرسة الحقيقية. التجربة تبقى قاعدة محلية على كل جهاز، ويحمل هذا الدليل نسخة صفوفها مرحّلة: كل صف بجدوله ومفتاحه
-- ونصّه JSON ووقت تعديله، و«آخر تعديل يفوز» كما في خوادم المدارس.
--
-- - trial_rows: صف لكل (حساب، جدول، مفتاح). seq رقم متزايد من تسلسل عام: الجهاز يسحب ما بعد آخر رقم رآه.
-- - الدفع والسحب لحساب واحد لا يتداخلان (قفل استشاري لكل حساب: الدفع حصري والسحب مشترك)، فلا يفوت جهازاً رقمٌ أصغر
--   يُثبَّت بعد رقم أكبر.
-- - دمج حسابين (ربط برمز أو بالرقم) ينقل صفوف الحساب الزائل إلى الباقي بأرقام جديدة؛ والجهاز الذي تغيّر حسابه يعرف ذلك من
--   حقل account في السحب فيسحب من أوله.
-- - الجهاز يُعرف ببصمته الأولى كبقية دوال التجربة. حدود: 500 صف في الدفعة، 64 KB للصف، 200000 صف للحساب، و900 طلب لكل
--   عنوان في 10 دقائق. صفوف تجربة انتهت قبل أكثر من 60 يوماً تُحذف تدريجياً.
--
-- إضافات فقط وآمن عند التكرار. يعيد تعريف app.merge_trial_accounts من 0009 بزيادة نقل الصفوف.

-- ---------------------------------------------------------------- الجدول
create sequence if not exists public.trial_rows_seq;

create table if not exists public.trial_rows (
  account_id uuid not null references public.trial_accounts(id),
  tbl text not null check (tbl ~ '^[a-z_]{1,40}$'),
  row_key text not null check (char_length(row_key) between 1 and 400),
  data jsonb not null,
  updated_at bigint not null,
  seq bigint not null default nextval('public.trial_rows_seq'),
  primary key (account_id, tbl, row_key)
);
create index if not exists trial_rows_account_seq on public.trial_rows (account_id, seq);

alter table public.trial_rows enable row level security;
revoke all on public.trial_rows from public, anon, authenticated;
revoke all on sequence public.trial_rows_seq from public, anon, authenticated;

-- ---------------------------------------------------------------- أدوات داخلية
-- مفتاح القفل الاستشاري لحساب.
create or replace function app.trial_lock_key(p_account uuid) returns bigint
language sql immutable set search_path = '' as $$
  select hashtextextended('trial-rows|' || p_account::text, 0)
$$;

-- الحساب الحيّ لجهاز تجربة ببصمته الأولى، أو null.
create or replace function app.trial_sync_account(p_device text) returns uuid
language plpgsql stable security definer set search_path = '' as $$
declare
  account uuid;
begin
  if p_device is null or p_device !~ '^[0-9a-f]{64}$' then
    return null;
  end if;
  select app.trial_root(d.account_id) into account from public.trial_devices d where d.device_hash = p_device;
  return account;
end $$;

-- حدّ طلبات المزامنة لكل عنوان (عدّ مستقل عن app.throttle فلا تستهلك المزامنة حدّ بقية الدوال). لا يرمي.
create or replace function app.trial_sync_allowed() returns boolean
language plpgsql security definer set search_path = '' as $$
declare
  client text := app.client_key();
  slot bigint := floor(extract(epoch from now()) / 600);
  used integer;
begin
  if client is null then
    return true;
  end if;
  insert into app.lookup_attempts as a (who, bucket, attempts)
  values ('sync:' || client, slot, 1)
  on conflict (who, bucket) do update set attempts = a.attempts + 1
  returning a.attempts into used;
  return used <= 900;
end $$;

-- عنصر دفع صالح: جدول باسم صحيح، ومفتاح، ووقت تعديل رقمي، وصف كائن JSON لا يتجاوز 64 KB.
create or replace function app.trial_change_valid(e jsonb) returns boolean
language sql immutable set search_path = '' as $$
  select jsonb_typeof(e) = 'object'
     and coalesce(e ->> 't', '') ~ '^[a-z_]{1,40}$'
     and char_length(coalesce(e ->> 'k', '')) between 1 and 400
     and jsonb_typeof(e -> 'd') = 'object'
     and coalesce(e ->> 'u', '') ~ '^[0-9]{1,16}$'
     and octet_length((e -> 'd')::text) <= 65536
$$;

-- ينقل صفوف حساب إلى آخر بأرقام جديدة («آخر تعديل يفوز» عند تكرار المفتاح) ثم يحذفها من الأول.
create or replace function app.move_trial_rows(p_from uuid, p_to uuid) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if p_from is null or p_to is null or p_from = p_to then
    return;
  end if;
  -- بترتيب ثابت فلا يتعانق قفلان.
  if p_from < p_to then
    perform pg_advisory_xact_lock(app.trial_lock_key(p_from));
    perform pg_advisory_xact_lock(app.trial_lock_key(p_to));
  else
    perform pg_advisory_xact_lock(app.trial_lock_key(p_to));
    perform pg_advisory_xact_lock(app.trial_lock_key(p_from));
  end if;
  insert into public.trial_rows as r (account_id, tbl, row_key, data, updated_at)
  select p_to, f.tbl, f.row_key, f.data, f.updated_at
    from public.trial_rows f
   where f.account_id = p_from
  on conflict (account_id, tbl, row_key) do update
     set data = excluded.data,
         updated_at = excluded.updated_at,
         seq = nextval('public.trial_rows_seq')
   where excluded.updated_at > r.updated_at;
  delete from public.trial_rows f where f.account_id = p_from;
end $$;

-- دمج حسابين كما في 0009، وتنتقل معه صفوف المزامنة إلى الحساب الباقي.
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
  perform app.move_trial_rows(gone.id, keep.id);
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
-- يرفع تغييرات هذا الجهاز: [{"t": جدول, "k": مفتاح, "u": وقت التعديل, "d": الصف}]. «آخر تعديل يفوز»، والعنصر غير الصالح
-- يُتجاهل ويُعدّ في skipped. يعيد {"accepted", "skipped", "account"} أو {"error": no_trial | invalid | full | rate_limited}.
create or replace function public.trial_sync_push(p_device text, p_changes jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  account uuid;
  total integer;
  incoming integer;
  valid integer;
  accepted integer;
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
  select count(*) into total from public.trial_rows r where r.account_id = account;
  if total + incoming > 200000 then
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

  -- تنظيف تدريجي: صفوف تجارب انتهت قبل أكثر من 60 يوماً.
  if random() < 0.02 then
    delete from public.trial_rows r
     using public.trial_accounts a
     where a.id = r.account_id
       and a.started_at + make_interval(days => coalesce(a.trial_days, 3) + 60) < now();
  end if;
  return jsonb_build_object(
    'accepted', accepted,
    'skipped', incoming - valid,
    'account', account
  );
end $$;

-- يسحب صفوف حساب هذا الجهاز بعد الرقم p_after مرتبة، p_limit (1–500) على الأكثر:
-- {"account", "rows": [{"t", "k", "d", "s"}], "more": bool} أو {"error": no_trial | rate_limited}.
create or replace function public.trial_sync_pull(p_device text, p_after bigint, p_limit integer) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  account uuid;
  lim integer := least(greatest(coalesce(p_limit, 500), 1), 500);
  found_rows jsonb;
begin
  if not app.trial_sync_allowed() then
    return jsonb_build_object('error', 'rate_limited');
  end if;
  account := app.trial_sync_account(p_device);
  if account is null then
    return jsonb_build_object('error', 'no_trial');
  end if;
  perform pg_advisory_xact_lock_shared(app.trial_lock_key(account));
  select coalesce(jsonb_agg(jsonb_build_object('t', x.tbl, 'k', x.row_key, 'd', x.data, 's', x.seq) order by x.seq),
                  '[]'::jsonb)
    into found_rows
    from (
      select r.tbl, r.row_key, r.data, r.seq from public.trial_rows r
       where r.account_id = account and r.seq > coalesce(p_after, 0)
       order by r.seq
       limit lim
    ) x;
  return jsonb_build_object(
    'account', account,
    'rows', found_rows,
    'more', jsonb_array_length(found_rows) = lim
  );
end $$;

-- ---------------------------------------------------------------- الصلاحيات
revoke all on function app.trial_lock_key(uuid) from public, anon, authenticated;
revoke all on function app.trial_sync_account(text) from public, anon, authenticated;
revoke all on function app.trial_sync_allowed() from public, anon, authenticated;
revoke all on function app.trial_change_valid(jsonb) from public, anon, authenticated;
revoke all on function app.move_trial_rows(uuid, uuid) from public, anon, authenticated;
revoke all on function app.merge_trial_accounts(uuid, uuid) from public, anon, authenticated;
revoke all on function public.trial_sync_push(text, jsonb) from public, anon, authenticated;
revoke all on function public.trial_sync_pull(text, bigint, integer) from public, anon, authenticated;
grant execute on function public.trial_sync_push(text, jsonb) to anon, authenticated;
grant execute on function public.trial_sync_pull(text, bigint, integer) to anon, authenticated;
