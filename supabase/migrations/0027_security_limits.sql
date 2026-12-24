-- حدود الاستعمال وسجل أحداث الأمان.
--
-- لا يغيّر جدولاً موجوداً ولا صفاً محفوظاً: جداول جديدة في app لا يراها أي حساب، ومشغّلات على الكتابات الجديدة، ودالتان
-- لمفتاح الخادم السرّي وحده. كله آمن عند التكرار.
--
-- 1. سجل أحداث الأمان، وتنبيه صاحب المدرسة بالمهم منها.
-- 2. عدّادات تستعملها دوال الخادم (حدّ أسئلة المساعد، وتخمين كلمة السر الحالية).
-- 3. استعادة كلمة السر: الطلب صالح 24 ساعة، وبصمة bcrypt بكلفة 10.
-- 4. المبالغ والنقاط في مجالها.
-- 5. حدّ لما يكتبه حساب وليّ أو أستاذ في وقت قصير، ولما يرفعه في اليوم.
-- 6. قواعد الإعدادات كما في 0002 (خادم نُشر قبلها يحمل صيغة أقدم).

-- ---------------------------------------------------------------------------
-- 1. سجل أحداث الأمان
-- ---------------------------------------------------------------------------

-- لا يُكتب هنا كلمة سر ولا رمز ولا نص رسالة ولا رقم هاتف: نوع الحدث وصاحبه ووقته وأعداد فقط.
create table if not exists app.security_events (
  id bigint generated always as identity primary key,
  at timestamptz not null default now(),
  kind text not null check (kind ~ '^[a-z_]{3,40}$'),
  account_id text,
  role text,
  -- بصمة عنوان الطالب إن عُرف (لا العنوان نفسه).
  source text,
  detail jsonb not null default '{}'::jsonb check (octet_length(detail::text) <= 1000),
  alerted boolean not null default false
);
create index if not exists security_events_at_idx on app.security_events (at desc);
create index if not exists security_events_kind_idx on app.security_events (kind, at desc);
alter table app.security_events enable row level security;
revoke all on app.security_events from public, anon, authenticated;

-- نص التنبيه لأنواع الأحداث المهمة؛ null لما يُسجَّل فقط.
create or replace function app.security_alert_text(p_kind text, p_name text) returns text
language sql immutable set search_path = '' as $$
  select case p_kind
    when 'password_guessing' then
      'محاولات متكررة بكلمة سر خاطئة من حساب «' || p_name || '». إن لم يكن صاحبه فغيّر كلمة سره.'
    when 'recovery_flood' then
      'محاولات كثيرة لاستعادة كلمات السر بأسماء وأرقام لا تطابق أي حساب.'
    when 'write_flood' then
      'حساب «' || p_name || '» يرسل بيانات كثيرة في وقت قصير. إن لم يكن هذا عمله فغيّر كلمة سره.'
    when 'forbidden_calls' then
      'حساب «' || p_name || '» حاول مرات متكررة ما ليس من صلاحيته.'
  end
$$;

-- يسجّل حدثاً، وينبّه أصحاب المدرسة إن كان مهماً (مرة في الساعة لكل نوع وحساب) بإشعار يصل كبقية الإشعارات. لا يرمي
-- أبداً: تعذّر التسجيل لا يوقف ما كان يجري.
create or replace function app.security_event(p_kind text, p_account text, p_detail jsonb default '{}'::jsonb)
returns void language plpgsql security definer set search_path = '' as $$
declare
  v_name text;
  v_role text;
  v_text text;
  v_alert boolean := false;
  v_now bigint := (extract(epoch from clock_timestamp()) * 1000)::bigint;
begin
  select left(u.display_name, 60), u.role into v_name, v_role
    from public.user_accounts u where u.id = p_account;
  v_text := app.security_alert_text(p_kind, coalesce(nullif(btrim(v_name), ''), 'غير معروف'));
  if v_text is not null then
    perform pg_advisory_xact_lock(hashtextextended('security|' || p_kind || '|' || coalesce(p_account, ''), 0));
    v_alert := not exists (
      select 1 from app.security_events e
       where e.kind = p_kind and e.alerted and e.at > now() - interval '1 hour'
         and e.account_id is not distinct from p_account);
  end if;
  delete from app.security_events e where e.at < now() - interval '90 days';
  insert into app.security_events (kind, account_id, role, source, detail, alerted)
  values (p_kind, p_account, v_role, app.client_key(), coalesce(p_detail, '{}'::jsonb), v_alert);
  if v_alert then
    insert into public.notifications (id, created_at, updated_at, user_id, title, body, kind)
    select gen_random_uuid()::text, v_now, v_now, u.id, 'تنبيه أمان', v_text, 'security_alert'
      from public.user_accounts u where u.role = 'owner' and u.deleted_at is null;
  end if;
exception when others then
  null;
end
$$;
revoke all on function app.security_event(text, text, jsonb), app.security_alert_text(text, text)
  from public, anon, authenticated;

-- كما في 0026، وفوقها: خمسون محاولة لا تطابق حساباً في 10 دقائق حدث يُنبَّه إليه.
create or replace function app.count_recovery_attempt(p_who text) returns int
language plpgsql security definer set search_path = '' as $$
declare
  slot bigint := floor(extract(epoch from now()) / 600);
  used int;
begin
  delete from app.recovery_attempts t where t.bucket < slot - 1;
  insert into app.recovery_attempts as a (who, bucket, attempts)
  values (p_who, slot, 1)
  on conflict (who, bucket) do update set attempts = a.attempts + 1
  returning a.attempts into used;
  if p_who = 'missed' and used = 50 then
    perform app.security_event('recovery_flood', null, jsonb_build_object('missed', used));
  end if;
  return used;
end
$$;
revoke all on function app.count_recovery_attempt(text) from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- 2. عدّادات دوال الخادم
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

-- يضيف [p_add] إلى عدّاد [p_key] في نافذته الجارية ([p_seconds] ثانية) ويعيد ما صار إليه. صفر يقرأ دون أن يزيد.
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

-- تسجّل دوال الخادم به حدثاً.
create or replace function public.server_security_event(p_kind text, p_account text, p_detail jsonb)
returns void language sql security definer set search_path = '' as $$
  select app.security_event(p_kind, p_account, p_detail)
$$;
revoke all on function public.server_count(text, int, int), public.server_security_event(text, text, jsonb)
  from public, anon, authenticated;
do $$
begin
  if exists (select 1 from pg_roles where rolname = 'service_role') then
    grant execute on function public.server_count(text, int, int),
      public.server_security_event(text, text, jsonb) to service_role;
  end if;
end
$$;

-- ---------------------------------------------------------------------------
-- 3. استعادة كلمة السر
-- ---------------------------------------------------------------------------

-- كما في 0026، إلا أن الطلب صالح 24 ساعة (كان أسبوعاً)، وبصمة الكلمة المؤقتة بكلفة bcrypt نفسها التي تستعملها خدمة
-- الدخول (10، وكانت 6)، والرمز المرفوض يُسجَّل.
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
     or pending.created_at < now() - interval '24 hours'
     or pending.token_hash <> encode(sha256(convert_to(coalesce(p_token, ''), 'UTF8')), 'hex') then
    -- رمز خاطئ أو منتهٍ أو مستعمل: يُسجَّل (20 سطراً في 10 دقائق على الأكثر).
    if app.count_recovery_attempt('bad_token') <= 20 then
      perform app.security_event('recovery_bad_token', pending.account_id);
    end if;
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
      execute 'select extensions.crypt($1, extensions.gen_salt(''bf'', 10))' into hashed using p_password;
    elsif exists (
      select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
      where n.nspname = 'public' and p.proname = 'crypt'
    ) then
      execute 'select public.crypt($1, public.gen_salt(''bf'', 10))' into hashed using p_password;
    else
      return jsonb_build_object('error', 'unavailable');
    end if;
    execute 'update auth.users set encrypted_password = $1 where id::text = $2'
      using hashed, account.id;
  end if;
  if to_regclass('auth.sessions') is not null then
    begin
      execute 'delete from auth.sessions where user_id::text = $1' using account.id;
    exception when others then
      null; -- تعذّر إغلاق الجلسات لا يُفشل الاستعادة
    end;
  end if;
  update public.user_accounts u
     set must_change_password = true,
         updated_at = greatest(u.updated_at + 1, (extract(epoch from clock_timestamp()) * 1000)::bigint)
   where u.id = account.id;
  update app.password_recovery r set used_at = now()
   where r.account_id = account.id and r.used_at is null;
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
revoke all on function public.complete_password_recovery(uuid, text, text) from public, anon, authenticated;
grant execute on function public.complete_password_recovery(uuid, text, text) to anon, authenticated;

-- ---------------------------------------------------------------------------
-- 4. المبالغ والنقاط في مجالها
-- ---------------------------------------------------------------------------

-- التطبيقات ترفض مبلغاً سالباً ونقطة خارج السلّم قبل الحفظ؛ وهنا يرفضها الخادم ممن يكتب إليه مباشرة. ما هو محفوظ لا
-- يُمسّ، وتعديل عمود آخر من صف قديم يمرّ.
create or replace function app.check_amount() returns trigger
language plpgsql set search_path = '' as $$
begin
  if current_user <> 'authenticated' or (tg_op = 'UPDATE' and new.amount is not distinct from old.amount) then
    return new;
  end if;
  if new.amount < 0 or new.amount > 1000000000 then
    raise exception 'مبلغ غير صالح' using errcode = '23514';
  end if;
  return new;
end
$$;

create or replace function app.check_grade() returns trigger
language plpgsql set search_path = '' as $$
begin
  if current_user <> 'authenticated'
     or (tg_op = 'UPDATE' and new.score is not distinct from old.score
         and new.max_score is not distinct from old.max_score) then
    return new;
  end if;
  -- «ليست بين» ترفض NaN أيضاً: أكبر من كل عدد في PostgreSQL.
  if new.max_score <= 0 or new.max_score > 1000 or new.score < 0 or new.score > new.max_score then
    raise exception 'نقطة خارج السلّم' using errcode = '23514';
  end if;
  return new;
end
$$;
revoke all on function app.check_amount(), app.check_grade() from public, anon;

do $$
declare
  t text;
begin
  foreach t in array array['payments', 'registration_fees', 'expenses', 'event_payments', 'event_expenses',
                           'class_fee_payments', 'class_teacher_payments', 'teacher_payments', 'staff_debts'] loop
    execute format('drop trigger if exists trg_check_amount on public.%I', t);
    execute format('create trigger trg_check_amount before insert or update on public.%I '
                   'for each row execute function app.check_amount()', t);
  end loop;
end
$$;
drop trigger if exists trg_check_grade on public.grades;
create trigger trg_check_grade before insert or update on public.grades
  for each row execute function app.check_grade();

-- ---------------------------------------------------------------------------
-- 5. حدّ ما يكتبه حساب وليّ أو أستاذ
-- ---------------------------------------------------------------------------

-- قاعدة المدرسة 500 ميغابايت: حساب واحد لا يملؤها. الحدود أوسع بكثير من أي عمل حقيقي، ومن بلغها يُجاب 429 فيعيد
-- التطبيق المحاولة وحده في النافذة التالية ولا يضيع شيء.
create table if not exists app.write_budget (
  account_id text not null,
  span int not null,
  bucket bigint not null,
  rows int not null,
  bytes bigint not null,
  warned boolean not null default false,
  primary key (account_id, span, bucket)
);
alter table app.write_budget enable row level security;
revoke all on app.write_budget from public, anon, authenticated;

create or replace function app.spend_write_budget() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  v_uid text := app.uid();
  v_role text;
  v_rows int;
  v_bytes bigint;
  v_limit record;
  v_kept record;
begin
  if v_uid is null then
    return null;
  end if;
  v_role := app.role();
  if v_role is null or v_role not in ('teacher', 'parent') then
    return null;
  end if;
  select count(*), coalesce(sum(octet_length(w::text)), 0) into v_rows, v_bytes from written w;
  if v_rows = 0 then
    return null;
  end if;
  for v_limit in
    select * from (values
      ('parent', 600, 600, 2000000::bigint), ('parent', 86400, 6000, 6000000),
      ('teacher', 600, 12000, 20000000), ('teacher', 86400, 100000, 80000000)
    ) l(role, span, max_rows, max_bytes) where l.role = v_role
  loop
    delete from app.write_budget b
     where b.account_id = v_uid and b.span = v_limit.span
       and b.bucket < floor(extract(epoch from now()) / v_limit.span);
    insert into app.write_budget as b (account_id, span, bucket, rows, bytes)
    values (v_uid, v_limit.span, floor(extract(epoch from now()) / v_limit.span), v_rows, v_bytes)
    on conflict (account_id, span, bucket) do update
      set rows = b.rows + excluded.rows, bytes = b.bytes + excluded.bytes
    returning b.rows, b.bytes, b.warned into v_kept;
    if v_kept.rows > v_limit.max_rows or v_kept.bytes > v_limit.max_bytes then
      raise exception 'rate_limited' using errcode = 'PT429';
    end if;
    -- الرفض يلغي معاملته فلا يُسجَّل معها: يُسجَّل الاقتراب من الحد، مرة في النافذة.
    if not v_kept.warned
       and (v_kept.rows > v_limit.max_rows * 0.8 or v_kept.bytes > v_limit.max_bytes * 0.8) then
      update app.write_budget b set warned = true
       where b.account_id = v_uid and b.span = v_limit.span
         and b.bucket = floor(extract(epoch from now()) / v_limit.span);
      perform app.security_event('write_flood', v_uid,
        jsonb_build_object('table', tg_table_name, 'rows', v_kept.rows, 'bytes', v_kept.bytes, 'span', v_limit.span));
    end if;
  end loop;
  return null;
end
$$;
revoke all on function app.spend_write_budget() from public, anon, authenticated;

-- كل جدول مزامَن؛ الموظفون يخرجون من أول الدالة.
do $$
declare
  t text;
begin
  for t in
    select c.relname from pg_class c
     where c.relnamespace = 'public'::regnamespace and c.relkind = 'r'
       and exists (select 1 from pg_trigger g where g.tgrelid = c.oid and g.tgname = 'trg_sync_stamp')
  loop
    execute format('drop trigger if exists trg_budget_insert on public.%I', t);
    execute format('create trigger trg_budget_insert after insert on public.%I '
                   'referencing new table as written for each statement '
                   'execute function app.spend_write_budget()', t);
    execute format('drop trigger if exists trg_budget_update on public.%I', t);
    execute format('create trigger trg_budget_update after update on public.%I '
                   'referencing new table as written for each statement '
                   'execute function app.spend_write_budget()', t);
  end loop;
end
$$;

-- ما يرفعه الوليّ والأستاذ من ملفات في 24 ساعة (المخزن المجاني 1 غيغابايت للمدرسة كلها).
create or replace function app.may_upload_more() returns boolean
language plpgsql stable security definer set search_path = '' as $$
declare
  v_role text := app.role();
  v_files int;
  v_bytes bigint;
begin
  if v_role in ('owner', 'worker') then
    return true;
  end if;
  if v_role is null then
    return false;
  end if;
  execute 'select count(*), coalesce(sum((o.metadata ->> ''size'')::bigint), 0) from storage.objects o '
          'where o.owner = auth.uid() and o.created_at > now() - interval ''24 hours'''
    into v_files, v_bytes;
  return case v_role
    when 'teacher' then v_files < 100 and v_bytes < 300000000
    else v_files < 30 and v_bytes < 100000000
  end;
end
$$;
revoke all on function app.may_upload_more() from public, anon;
grant execute on function app.may_upload_more() to authenticated;

create or replace function app.apply_upload_limit() returns void
language plpgsql as $$
begin
  if to_regclass('storage.objects') is null then
    return;
  end if;
  drop policy if exists school_files_limit on storage.objects;
  create policy school_files_limit on storage.objects as restrictive for insert to authenticated
    with check (bucket_id <> 'files' or app.may_upload_more());
end
$$;
revoke all on function app.apply_upload_limit() from public, anon, authenticated;
select app.apply_upload_limit();

-- ---------------------------------------------------------------------------
-- 6. قواعد الإعدادات
-- ---------------------------------------------------------------------------

select app.staff_rules('settings', 'settings', 'true');
