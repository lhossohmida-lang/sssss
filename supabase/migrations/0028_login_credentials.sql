-- دورة حياة بيانات الدخول: كلمة السر المؤقتة لا تبقى في طابور الرسائل، والحساب المعطَّل يُغلق دخوله على الخادم.
--
-- إضافات فقط: جدولان داخليان ودوال ومشغّلات. لا يُحذف جدول ولا عمود ولا سجل، ولا تُمسّ رسالة موجودة من قبل (تنتقل
-- إلى الخزنة حين يغيّرها جهاز). آمن عند التكرار.

-- ---------------------------------------------------------------------------
-- 1. نص رسائل بيانات الدخول في خزنة مغلقة
-- ---------------------------------------------------------------------------

-- لا يصل إليها أحد عبر الواجهة: لا القراءة ولا البث اللحظي ولا تصدير الجداول.
create table if not exists app.login_texts (
  sms_id text primary key,
  body text not null,
  created_by text,
  expires_at timestamptz not null default now() + interval '7 days'
);
create index if not exists login_texts_expires_idx on app.login_texts (expires_at);
alter table app.login_texts enable row level security;
revoke all on app.login_texts from public, anon, authenticated;

-- حساب هاتف الإرسال: من عيّن الهاتف من تطبيقه. صف واحد.
create table if not exists app.sms_sender (
  only_row boolean primary key default true check (only_row),
  account_id text not null,
  at timestamptz not null default now()
);
alter table app.sms_sender enable row level security;
revoke all on app.sms_sender from public, anon, authenticated;

create or replace function app.remember_sms_sender() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if app.uid() is null then
    return null;
  end if;
  if btrim(coalesce(new.value, '')) = '' or new.deleted_at is not null then
    delete from app.sms_sender;
  else
    insert into app.sms_sender (account_id) values (app.uid())
    on conflict (only_row) do update set account_id = excluded.account_id, at = now();
  end if;
  return null;
end
$$;
drop trigger if exists trg_sms_sender on public.settings;
create trigger trg_sms_sender after insert or update on public.settings
  for each row when (new.key = 'sms_sender_device') execute function app.remember_sms_sender();

-- يسبق ختم المزامنة: النص لا يُكتب في الطابور أصلاً، فلا يصل جهازاً غير الذي كتبه، ثم يُمحى منه عند أول سحب.
create or replace function app.hide_login_text() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  v_done boolean;
begin
  -- رسالة بيانات دخول تبقى كذلك وإلى رقمها: تغيير الرقم قبل الإرسال يوصل كلمة السر إلى غير صاحبها.
  if tg_op = 'UPDATE' and old.kind in ('account_created', 'password_reset') then
    new.kind := old.kind;
    new.phone := old.phone;
  end if;
  if new.kind not in ('account_created', 'password_reset') then
    return new;
  end if;
  delete from app.login_texts t where t.expires_at < now();
  -- أُرسلت أو أُلغيت: ما يصل بعدها من جهاز متأخر لا يعيد كلمة السر.
  v_done := new.status in ('sent', 'cancelled') or new.deleted_at is not null
    or exists (select 1 from public.sms_queue q
                where q.id = new.id and (q.status in ('sent', 'cancelled') or q.deleted_at is not null));
  if v_done then
    delete from app.login_texts t where t.sms_id = new.id;
  elsif new.message <> '' then
    insert into app.login_texts (sms_id, body, created_by)
    values (new.id, new.message, coalesce(app.uid(), new.created_by))
    on conflict (sms_id) do nothing;
  end if;
  new.message := '';
  return new;
end
$$;
drop trigger if exists trg_hide_login_text on public.sms_queue;
create trigger trg_hide_login_text before insert or update on public.sms_queue
  for each row execute function app.hide_login_text();

-- نص رسالة تُرسل الآن، لحساب هاتف الإرسال أو من كتبها أو صاحب المدرسة. كل قراءة حدث أمان (بلا نص ولا رقم).
-- الحالة: `ok` ومعها النص، أو `gone` (أُرسلت أو انتهت مدتها)، أو `denied`.
create or replace function public.login_sms_text(p_id text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_uid text := app.uid();
  v_sender text;
  v_text app.login_texts%rowtype;
begin
  if v_uid is null or not (app.can('sms', 'use') or app.can('sms', 'edit')) then
    return jsonb_build_object('status', 'denied');
  end if;
  select t.* into v_text
    from app.login_texts t join public.sms_queue q on q.id = t.sms_id
   where t.sms_id = p_id and t.expires_at >= now()
     and q.deleted_at is null and q.status not in ('sent', 'cancelled');
  if not found then
    return jsonb_build_object('status', 'gone');
  end if;
  select s.account_id into v_sender from app.sms_sender s;
  -- مدرسة لم يُعيَّن فيها هاتف بعد هذا الترحيل: من له إرسال الرسائل، كما كان.
  if app.role() <> 'owner' and v_uid is distinct from v_text.created_by
     and v_sender is not null and v_uid <> v_sender then
    perform app.security_event('login_text_denied', v_uid, jsonb_build_object('sms', p_id));
    return jsonb_build_object('status', 'denied');
  end if;
  perform app.security_event('login_text_read', v_uid, jsonb_build_object('sms', p_id));
  return jsonb_build_object('status', 'ok', 'text', v_text.body);
end
$$;
revoke all on function app.hide_login_text(), app.remember_sms_sender() from public, anon, authenticated;
revoke all on function public.login_sms_text(text) from public, anon;
grant execute on function public.login_sms_text(text) to authenticated;

-- ---------------------------------------------------------------------------
-- 2. الحساب المعطَّل لا يفتح جلسة
-- ---------------------------------------------------------------------------

-- القواعد ترفض كل ما يطلبه حساب معطَّل؛ وهذا يغلق جلساته ويمنع دخوله في خدمة الدخول نفسها، ويفتحه إن أُعيد.
create or replace function app.close_login(p_id text, p_closed boolean) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if to_regclass('auth.users') is null then
    return;
  end if;
  -- نصّ ديناميكي: مخطط auth من خدمة Supabase، وقد لا يكون في قاعدة اختبار.
  execute 'update auth.users set banned_until = $2 where id::text = $1 and banned_until is distinct from $2'
    using p_id, case when p_closed then timestamptz '2999-01-01 00:00:00+00' end;
  if p_closed and to_regclass('auth.sessions') is not null then
    execute 'delete from auth.sessions where user_id::text = $1' using p_id;
  end if;
exception when others then
  -- تعذّر الإغلاق لا يوقف التعطيل: القواعد تمنع الحساب، ويبقى أثر لمراجعته.
  perform app.security_event('login_close_failed', p_id);
end
$$;
revoke all on function app.close_login(text, boolean) from public, anon, authenticated;

create or replace function app.follow_account_state() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if tg_op = 'INSERT' then
    if new.deleted_at is not null then perform app.close_login(new.id, true); end if;
  elsif (new.deleted_at is null) <> (old.deleted_at is null) then
    perform app.close_login(new.id, new.deleted_at is not null);
  end if;
  return null;
end
$$;
revoke all on function app.follow_account_state() from public, anon, authenticated;
drop trigger if exists trg_account_login on public.user_accounts;
create trigger trg_account_login after insert or update on public.user_accounts
  for each row execute function app.follow_account_state();

-- ما عُطّل من قبل.
do $$
declare
  account record;
begin
  for account in select u.id from public.user_accounts u where u.deleted_at is not null loop
    perform app.close_login(account.id, true);
  end loop;
end
$$;

-- كما في 0026، بجواب واحد: من يطلب استعادة كلمة السر لا يعرف من الجواب هل طابق الاسم والرقم حساباً. فحص قدرة
-- الخادم على الإرسال قبل البحث عن الحساب، وإلا كشف 'unavailable' وجوده.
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
  own_url text;
  client text := app.client_key();
  account record;
  link record;
  token text;
  request uuid;
  recent int;
  missed int;
begin
  if school_url !~ '^https://[a-z0-9]{20}\.supabase\.co$' then
    return 'unavailable';
  end if;
  if client is not null and app.count_recovery_attempt(client) > 20 then
    return 'busy';
  end if;
  select coalesce(sum(t.attempts), 0) into missed from app.recovery_attempts t
   where t.who = 'missed' and t.bucket = floor(extract(epoch from now()) / 600);
  if missed >= 100 then
    return 'busy';
  end if;
  select substring(c.value from '^https://[a-z0-9]{20}\.supabase\.co') into own_url
    from app.push_config c where c.key = 'url';
  school_url := coalesce(own_url, school_url);
  select count(*) into recent from app.password_recovery r where r.created_at > now() - interval '10 minutes';
  if recent >= 20 then
    return 'busy';
  end if;
  select l.url, l.anon_key into link from app.directory_link l where l.id;
  if not found or not exists (
    select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'net' and p.proname = 'http_post'
  ) then
    return 'unavailable';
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
    perform app.count_recovery_attempt('missed');
    return 'sent';
  end if;
  if exists (
    select 1 from app.password_recovery r
    where r.account_id = account.id and r.used_at is null and r.created_at > now() - interval '10 minutes'
  ) then
    return 'sent';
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
