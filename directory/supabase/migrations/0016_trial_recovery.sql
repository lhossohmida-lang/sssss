-- «نسيت كلمة السر؟» في التجربة (بطلب صاحب المشروع 2027-01-02): حساب التجربة وكلمة سره على جهاز صاحبها وحده، فلا يضع
-- الدليل كلمة ولا يراها. يطلب الجهاز إذناً، ويوافق المطوّر بعد أن يتأكد من صاحب الرقم المسجّل للتجربة، فيختار صاحبها كلمة
-- جديدة على جهازه وتصل أجهزته المربوطة بالمزامنة. بيانات التجربة ومدتها لا تُمسّ.
--
-- الموافقة لمن أرسل الطلب وحده (رمز عشوائي على جهازه، وهنا بصمته)، ولمرة واحدة، وصالحة يوماً. والطلب ينتظر 3 أيام.
--
-- إضافات فقط: جدول ودوال جديدة، ولا تتغيّر دالة قائمة، فتعمل الإصدارات المنشورة كما هي. آمن عند التكرار.

create table if not exists public.trial_recoveries (
  id uuid primary key default gen_random_uuid(),
  account_id uuid not null references public.trial_accounts (id),
  device_hash text not null check (device_hash ~ '^[0-9a-f]{64}$'),
  token_hash text not null unique check (token_hash ~ '^[0-9a-f]{64}$'),
  -- رقم قصير يقوله صاحب الطلب للمطوّر ليعرف أي طلب هو. لا يفتح شيئاً.
  code text not null check (code ~ '^[0-9]{4}$'),
  status text not null default 'pending' check (status in ('pending', 'approved', 'dismissed', 'used')),
  created_at timestamptz not null default now(),
  resolved_at timestamptz,
  used_at timestamptz
);
create index if not exists trial_recoveries_pending on public.trial_recoveries (status, created_at desc);
alter table public.trial_recoveries enable row level security;
revoke all on public.trial_recoveries from public, anon, authenticated;

-- حال طلب هذا الجهاز برمزه، أو null إن لم يُعرف.
create or replace function app.trial_recovery_state(p_device text, p_token text) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'status', case
      when r.status = 'pending' and r.created_at < now() - interval '3 days' then 'expired'
      when r.status = 'approved' and r.resolved_at < now() - interval '1 day' then 'expired'
      else r.status end,
    'code', r.code,
    'phone_hint', app.phone_hint(a.contact_phone)
  )
  from public.trial_recoveries r
  join public.trial_accounts a on a.id = app.trial_root(r.account_id)
  where r.device_hash = p_device
    and r.token_hash = encode(sha256(convert_to(p_token, 'UTF8')), 'hex')
$$;

-- يطلب إذن المطوّر لهذا الجهاز برمز [p_token] يصنعه التطبيق. إعادة الطلب بالرمز نفسه (ضاع الجواب) تعيد حاله، ورمز جديد يحلّ
-- محل طلب الجهاز المنتظر. 10 طلبات لكل عنوان في 10 دقائق.
create or replace function public.trial_recovery_request(p_device text, p_token text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  account uuid := app.trial_sync_account(p_device);
  state jsonb;
  fresh text;
  tries integer := 0;
begin
  if app.count_attempt('recover:' || coalesce(app.client_key(), 'local')) > 10 then
    return jsonb_build_object('error', 'rate_limited');
  end if;
  if account is null then
    return jsonb_build_object('error', 'no_trial');
  end if;
  if p_token is null or p_token !~ '^[0-9a-f]{64}$' then
    return jsonb_build_object('error', 'invalid');
  end if;
  state := app.trial_recovery_state(p_device, p_token);
  if state is not null then
    return state;
  end if;
  delete from public.trial_recoveries r
   where (r.device_hash = p_device and r.status = 'pending') or r.created_at < now() - interval '30 days';
  loop
    fresh := lpad(floor(random() * 10000)::integer::text, 4, '0');
    tries := tries + 1;
    exit when tries > 20 or not exists (
      select 1 from public.trial_recoveries r where r.code = fresh and r.status = 'pending');
  end loop;
  insert into public.trial_recoveries (account_id, device_hash, token_hash, code)
  values (account, p_device, encode(sha256(convert_to(p_token, 'UTF8')), 'hex'), fresh);
  return app.trial_recovery_state(p_device, p_token);
end $$;

-- حال الطلب، يسأل عنها الجهاز كل بضع ثوانٍ وهو ينتظر. {"status": "none"} لطلب لا يعرفه الدليل.
create or replace function public.trial_recovery_status(p_device text, p_token text) returns jsonb
language plpgsql security definer set search_path = '' as $$
begin
  if app.count_attempt('recover-wait:' || coalesce(app.client_key(), 'local')) > 600 then
    return jsonb_build_object('error', 'rate_limited');
  end if;
  return coalesce(app.trial_recovery_state(p_device, p_token), jsonb_build_object('status', 'none'));
end $$;

-- يستهلك الموافقة حين يحفظ الجهاز كلمته الجديدة. يُقبل تكرارها 10 دقائق، فلا يعلق من انقطع اتصاله قبل وصول الجواب.
create or replace function public.trial_recovery_use(p_device text, p_token text) returns jsonb
language plpgsql security definer set search_path = '' as $$
begin
  update public.trial_recoveries r
     set status = 'used', used_at = coalesce(r.used_at, now())
   where r.device_hash = p_device
     and r.token_hash = encode(sha256(convert_to(p_token, 'UTF8')), 'hex')
     and ((r.status = 'approved' and r.resolved_at > now() - interval '1 day')
       or (r.status = 'used' and r.used_at > now() - interval '10 minutes'));
  return jsonb_build_object('ok', found);
end $$;

-- ما ينتظر موافقة المطوّر، الأحدث أولاً: الاسم والرقم المسجّلان للتجربة، والجهاز الذي طلب.
create or replace function public.dev_trial_recoveries(p_key text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  verdict text := app.developer_check(p_key);
begin
  if verdict <> 'ok' then
    return jsonb_build_object('error', verdict);
  end if;
  return jsonb_build_object('requests', coalesce((
    select jsonb_agg(jsonb_build_object(
      'id', r.id,
      'code', r.code,
      'name', a.contact_name,
      'phone', a.contact_phone,
      'school_name', a.school_name,
      'platform', d.platform,
      'label', d.label,
      'created_at', r.created_at
    ) order by r.created_at desc)
    from public.trial_recoveries r
    join public.trial_accounts a on a.id = app.trial_root(r.account_id)
    left join public.trial_devices d on d.device_hash = r.device_hash
    where r.status = 'pending' and r.created_at > now() - interval '3 days'
  ), '[]'::jsonb));
end $$;

-- يوافق المطوّر على طلب أو يتجاهله.
create or replace function public.dev_resolve_trial_recovery(p_key text, p_id uuid, p_approve boolean) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  verdict text := app.developer_check(p_key);
begin
  if verdict <> 'ok' then
    return jsonb_build_object('error', verdict);
  end if;
  update public.trial_recoveries r
     set status = case when p_approve then 'approved' else 'dismissed' end, resolved_at = now()
   where r.id = p_id and r.status = 'pending' and r.created_at > now() - interval '3 days';
  if not found then
    return jsonb_build_object('error', 'not_found');
  end if;
  return jsonb_build_object('ok', true);
end $$;

-- يوقظ دالة إشعار المطوّر بنوع التنبيه وحده، بلا اسم ولا رقم. بلا إعداد أو بلا pg_net لا يتعطّل الطلب.
create or replace function app.notify_trial_recovery() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  endpoint text := (select c.value from app.notify_config c where c.key = 'url');
  shared text := (select c.value from app.notify_config c where c.key = 'secret');
begin
  if endpoint is not null and shared is not null then
    perform net.http_post(
      url := endpoint,
      headers := jsonb_build_object('Content-Type', 'application/json', 'x-notify-secret', shared),
      body := jsonb_build_object('alert', 'trial_recovery'),
      timeout_milliseconds := 3000
    );
  end if;
  return new;
exception when others then
  return new;
end $$;
drop trigger if exists trg_notify_trial_recovery on public.trial_recoveries;
create trigger trg_notify_trial_recovery after insert on public.trial_recoveries
  for each row execute function app.notify_trial_recovery();

revoke all on function app.trial_recovery_state(text, text) from public, anon, authenticated;
revoke all on function app.notify_trial_recovery() from public, anon, authenticated;
revoke all on function public.trial_recovery_request(text, text) from public, anon, authenticated;
revoke all on function public.trial_recovery_status(text, text) from public, anon, authenticated;
revoke all on function public.trial_recovery_use(text, text) from public, anon, authenticated;
revoke all on function public.dev_trial_recoveries(text) from public, anon, authenticated;
revoke all on function public.dev_resolve_trial_recovery(text, uuid, boolean) from public, anon, authenticated;
grant execute on function public.trial_recovery_request(text, text) to anon, authenticated;
grant execute on function public.trial_recovery_status(text, text) to anon, authenticated;
grant execute on function public.trial_recovery_use(text, text) to anon, authenticated;
grant execute on function public.dev_trial_recoveries(text) to anon, authenticated;
grant execute on function public.dev_resolve_trial_recovery(text, uuid, boolean) to anon, authenticated;
