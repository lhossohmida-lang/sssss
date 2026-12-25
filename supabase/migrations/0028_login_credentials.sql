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
