-- المساعدة من بعيد: المطوّر يرى شاشة التطبيق عند صاحب المدرسة ويتحكم فيها، بعد أن يقبل صاحبها على بطاقة في تطبيقه.
--
-- الدليل لا يمرّ به إلا الطلب والقبول والانتهاء؛ والصورة واللمس يمرّان في قناة بثّ (Realtime) خاصة، اسمها عشوائي لكل جلسة ولا
-- يعرفه إلا الطرفان. لا يُسجَّل ولا يُخزَّن شيء مما يُعرض: هنا أوقات الجلسة وحجمها وحدهما.
--
--   waiting: صاحب المدرسة فتح «مساعدة من المطوّر» وينتظر. asked: طلب المطوّر التحكم (برقم من 4 أرقام يراه الطرفان).
--   live: قبل صاحب المدرسة (ربع ساعة، ويمدّدها هو). ended: انتهت ولا تعود.
--
-- لا تعمل لمدرسة إلا إذا شغّل المطوّر لها مفتاح الميزة remote_help (0008). كله آمن عند التكرار.

create table if not exists app.help_config (
  id boolean primary key default true check (id),
  enabled boolean not null default false, -- يشغّلها المطوّر من شاشته بعد التجربة
  trials boolean not null default true,
  month_bytes bigint not null default 2147483648
);
insert into app.help_config (id) values (true) on conflict (id) do nothing;

create table if not exists app.help_sessions (
  id uuid primary key default gen_random_uuid(),
  secret_hash text not null,
  school_id uuid references public.schools(id) on delete cascade,
  trial_id uuid references public.trial_accounts(id) on delete cascade,
  label text not null default '',
  stage text not null default 'waiting' check (stage in ('waiting', 'asked', 'live', 'ended')),
  number text,
  topic text unique,
  opened_at timestamptz not null default now(),
  seen_at timestamptz not null default now(),
  asked_at timestamptz,
  started_at timestamptz,
  live_until timestamptz,
  ended_at timestamptz,
  reason text,
  bytes bigint not null default 0,
  messages integer not null default 0,
  check ((school_id is null) <> (trial_id is null))
);
create index if not exists help_sessions_open on app.help_sessions (opened_at) where stage <> 'ended';

alter table app.help_config enable row level security;
alter table app.help_sessions enable row level security;
revoke all on app.help_config from public, anon, authenticated;
revoke all on app.help_sessions from public, anon, authenticated;

-- ما انتهى وقته: منتظِر أغلق تطبيقه، وطلب لم يُجب عليه خلال دقيقتين، وجلسة انتهت مدتها أو انقطع صاحبها.
create or replace function app.help_tidy() returns void
language sql security definer set search_path = '' as $$
  update app.help_sessions s
     set stage = 'ended', ended_at = now(), topic = null,
         reason = case when s.stage = 'live' and s.live_until < now() then 'time' else 'lost' end
   where (s.stage in ('waiting', 'asked') and s.seen_at < now() - interval '60 seconds')
      or (s.stage = 'live' and (s.live_until < now() or s.seen_at < now() - interval '90 seconds'));
  update app.help_sessions s
     set stage = 'waiting', number = null, asked_at = null
   where s.stage = 'asked' and s.asked_at < now() - interval '2 minutes';
  delete from app.help_sessions s where s.opened_at < now() - interval '180 days';
$$;

-- صورة الجلسة للطرفين. اسم القناة لا يخرج إلا بعد القبول.
create or replace function app.help_state(s app.help_sessions) returns jsonb
language sql stable set search_path = '' as $$
  select jsonb_build_object(
    'stage', s.stage,
    'number', s.number,
    'topic', case when s.stage = 'live' then s.topic end,
    'seconds_left', case when s.stage = 'live' then greatest(0, floor(extract(epoch from s.live_until - now()))::int) end,
    'reason', s.reason)
$$;

-- صاحب المدرسة (أو صاحب التجربة) فتح شاشة المساعدة: تبدأ جلسة منتظِرة. السرّ يبقى في ذاكرة جهازه.
create or replace function public.help_open(p_school text, p_device text, p_label text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  conf record;
  school uuid;
  trial uuid;
  secret text := replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', '');
  session uuid;
begin
  perform app.throttle(60);
  perform app.help_tidy();
  select * into conf from app.help_config c where c.id;
  if p_school is not null then
    select s.id into school from public.schools s
     where s.url = rtrim(lower(btrim(p_school)), '/') and s.features ->> 'remote_help' = 'true';
  elsif p_device ~ '^[0-9a-f]{64}$' and conf.trials then
    select app.trial_root(d.account_id) into trial from public.trial_devices d where d.device_hash = p_device;
  end if;
  if not conf.enabled or (school is null and trial is null) then
    return jsonb_build_object('error', 'off');
  end if;
  if (select count(*) from app.help_sessions s
       where s.stage <> 'ended' and (s.school_id = school or s.trial_id = trial)) >= 5 then
    return jsonb_build_object('error', 'busy');
  end if;
  insert into app.help_sessions (secret_hash, school_id, trial_id, label)
  values (encode(sha256(convert_to(secret, 'UTF8')), 'hex'), school, trial, left(btrim(coalesce(p_label, '')), 60))
  returning id into session;
  return jsonb_build_object('id', session, 'secret', secret);
end $$;

-- جهاز صاحب المدرسة: يسأل عن حاله ويخبر أنه ما زال موجوداً، ومعه ما أرسله (للسقف الشهري)، وقراره إن وُجد:
-- accept وrefuse وextend وend.
create or replace function public.help_sync(
  p_id uuid, p_secret text, p_do text default null, p_bytes bigint default 0, p_messages integer default 0
) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  s app.help_sessions;
begin
  perform app.help_tidy();
  select * into s from app.help_sessions h
   where h.id = p_id and h.secret_hash = encode(sha256(convert_to(coalesce(p_secret, ''), 'UTF8')), 'hex')
   for update;
  if not found then
    perform app.throttle(60);
    return jsonb_build_object('stage', 'ended', 'reason', 'lost');
  end if;
  if s.stage = 'ended' then
    return app.help_state(s);
  end if;
  if p_do = 'accept' and s.stage = 'asked' then
    s.stage := 'live';
    s.topic := replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', '');
    s.started_at := now();
    s.live_until := now() + interval '15 minutes';
  elsif p_do = 'extend' and s.stage = 'live' then
    s.live_until := least(now() + interval '15 minutes', s.started_at + interval '2 hours');
  elsif p_do in ('refuse', 'end') then
    s.reason := case when p_do = 'refuse' then 'refused' else 'customer' end;
    s.stage := 'ended';
    s.topic := null;
    s.ended_at := now();
  end if;
  update app.help_sessions h
     set stage = s.stage, topic = s.topic, started_at = s.started_at, live_until = s.live_until, reason = s.reason,
         ended_at = s.ended_at, seen_at = now(),
         bytes = greatest(h.bytes, least(coalesce(p_bytes, 0), 1000000000)),
         messages = greatest(h.messages, least(coalesce(p_messages, 0), 1000000))
   where h.id = s.id
   returning * into s;
  return app.help_state(s);
end $$;

-- حجم ما مرّ هذا الشهر في جلسات المساعدة.
create or replace function app.help_month_bytes() returns bigint
language sql stable security definer set search_path = '' as $$
  select coalesce(sum(s.bytes), 0)::bigint from app.help_sessions s where s.opened_at >= date_trunc('month', now())
$$;

-- المطوّر: من ينتظر المساعدة الآن، وما استُهلك من السقف الشهري.
create or replace function public.dev_help_list(p_key text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  verdict text := app.developer_check(p_key);
  conf record;
begin
  if verdict <> 'ok' then
    return jsonb_build_object('error', verdict);
  end if;
  perform app.help_tidy();
  select * into conf from app.help_config c where c.id;
  return jsonb_build_object(
    'enabled', conf.enabled,
    'trials', conf.trials,
    'month_bytes', app.help_month_bytes(),
    'month_limit', conf.month_bytes,
    'sessions', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', s.id, 'stage', s.stage, 'label', s.label, 'trial', s.trial_id is not null, 'opened_at', s.opened_at,
        'name', coalesce(sc.name, t.school_name, t.contact_name, '')
      ) order by s.opened_at)
        from app.help_sessions s
        left join public.schools sc on sc.id = s.school_id
        left join public.trial_accounts t on t.id = s.trial_id
       where s.stage <> 'ended'), '[]'::jsonb));
end $$;

-- المطوّر: ask يطلب التحكم، وend ينهي، ودونهما يسأل عن الحال. جلسة واحدة حية في الوقت نفسه.
create or replace function public.dev_help(p_key text, p_id uuid, p_do text default null) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  verdict text := app.developer_check(p_key);
  conf record;
  s app.help_sessions;
begin
  if verdict <> 'ok' then
    return jsonb_build_object('error', verdict);
  end if;
  perform app.help_tidy();
  select * into s from app.help_sessions h where h.id = p_id for update;
  if not found then
    return jsonb_build_object('error', 'not_found');
  end if;
  if p_do = 'ask' and s.stage = 'waiting' then
    select * into conf from app.help_config c where c.id;
    if not conf.enabled then
      return jsonb_build_object('error', 'off');
    end if;
    if exists (select 1 from app.help_sessions h where h.stage = 'live' and h.id <> p_id) then
      return jsonb_build_object('error', 'busy');
    end if;
    if app.help_month_bytes() >= conf.month_bytes then
      return jsonb_build_object('error', 'limit');
    end if;
    update app.help_sessions h
       set stage = 'asked', asked_at = now(), number = lpad(floor(random() * 10000)::int::text, 4, '0')
     where h.id = p_id returning * into s;
  elsif p_do = 'end' and s.stage <> 'ended' then
    update app.help_sessions h
       set stage = 'ended', reason = 'developer', ended_at = now(), topic = null
     where h.id = p_id returning * into s;
  end if;
  return app.help_state(s);
end $$;

-- المطوّر: يوقف المساعدة كلها أو يوقفها عن التجارب. null يترك القيمة كما هي.
create or replace function public.dev_help_config(p_key text, p_enabled boolean, p_trials boolean) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  verdict text := app.developer_check(p_key);
begin
  if verdict <> 'ok' then
    return jsonb_build_object('error', verdict);
  end if;
  update app.help_config c set enabled = coalesce(p_enabled, c.enabled), trials = coalesce(p_trials, c.trials) where c.id;
  if p_enabled is false then
    update app.help_sessions s set stage = 'ended', reason = 'developer', ended_at = now(), topic = null
     where s.stage <> 'ended';
  end if;
  return public.dev_help_list(p_key);
end $$;

-- لقاعدة قناة البث: هل الاسم لجلسة حية الآن؟ الاسم 64 خانة عشوائية، فالسؤال عنه لا يكشف شيئاً.
create or replace function public.help_topic_open(p_topic text) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from app.help_sessions s
     where s.stage = 'live' and s.live_until > now() and p_topic = 'help:' || s.topic)
$$;

revoke all on all functions in schema app from public, anon, authenticated;
revoke all on function public.help_open(text, text, text), public.help_sync(uuid, text, text, bigint, integer),
  public.dev_help_list(text), public.dev_help(text, uuid, text), public.dev_help_config(text, boolean, boolean),
  public.help_topic_open(text) from public, anon, authenticated;
grant execute on function public.help_open(text, text, text), public.help_sync(uuid, text, text, bigint, integer),
  public.dev_help_list(text), public.dev_help(text, uuid, text), public.dev_help_config(text, boolean, boolean),
  public.help_topic_open(text) to anon, authenticated;

-- القناة الخاصة: لا يدخلها ولا يبثّ فيها إلا من يعرف اسم جلسة حية. (المخطط realtime من Supabase؛ لا وجود له في الاختبار المحلي
-- إلا إذا أنشأه الاختبار.)
do $$
begin
  if to_regclass('realtime.messages') is not null then
    drop policy if exists help_receive on realtime.messages;
    create policy help_receive on realtime.messages for select to anon, authenticated
      using (extension = 'broadcast' and public.help_topic_open((select realtime.topic())));
    drop policy if exists help_send on realtime.messages;
    create policy help_send on realtime.messages for insert to anon, authenticated
      with check (extension = 'broadcast' and public.help_topic_open((select realtime.topic())));
  end if;
end
$$;
