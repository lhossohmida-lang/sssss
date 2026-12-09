-- مدة التجربة لكل شخص: افتراضياً ثلاثة أيام، ويغيّرها المطوّر من واجهته لتجربة بعينها (يمدّدها أو يقصّرها).
--
-- trial_days في trial_devices (مغلق بالمفتاح العام): null = المدة الافتراضية. claim_trial يعيد المدة السارية لهذا الجهاز مع وقت
-- أول بدء، فيطبّقها التطبيق في المرة القادمة التي يفتح فيها، ولو كانت تجربته انتهت. كله آمن عند التكرار.
alter table public.trial_devices
  add column if not exists trial_days integer
    check (trial_days is null or trial_days between 1 and 365);

-- يسجّل بدء التجربة على هذا الجهاز إن لم تُسجَّل ويعيد وقت أول بدء ووقت الدليل ومدة التجربة بالأيام.
create or replace function public.claim_trial(p_device text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  first_start timestamptz;
  days integer;
begin
  perform app.throttle(60);
  if p_device is null or p_device !~ '^[0-9a-f]{64}$' then
    return null;
  end if;
  insert into public.trial_devices as t (device_hash)
  values (p_device)
  on conflict (device_hash) do nothing;
  select t.started_at, coalesce(t.trial_days, 3) into first_start, days
    from public.trial_devices t where t.device_hash = p_device;
  return jsonb_build_object('started_at', first_start, 'now', now(), 'days', days);
end $$;

-- واجهة المطوّر: كما في 0006، ومعها مدة تجربة كل شخص.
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
        'device', t.device_hash,
        'name', t.contact_name,
        'phone', t.contact_phone,
        'started_at', t.started_at,
        'contact_at', t.contact_at,
        'followed', t.followed,
        'trial_days', coalesce(t.trial_days, 3)
      ) order by t.started_at desc)
      from (
        select * from public.trial_devices d
        where d.contact_phone is not null
        order by d.started_at desc
        limit 500
      ) t
    ), '[]'::jsonb),
    'anonymous_trials', (
      select count(*) from public.trial_devices d where d.contact_phone is null
    )
  );
end $$;

-- يضبط مدة تجربة شخص بالأيام (من 1 إلى 365)، أو يعيدها إلى الافتراضية إن كانت null.
create or replace function public.dev_set_trial_days(p_key text, p_device text, p_days integer) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  verdict text := app.developer_check(p_key);
begin
  if verdict <> 'ok' then
    return jsonb_build_object('error', verdict);
  end if;
  if p_days is not null and p_days not between 1 and 365 then
    return jsonb_build_object('error', 'invalid_days');
  end if;
  update public.trial_devices t
     set trial_days = p_days
   where t.device_hash = p_device;
  if not found then
    return jsonb_build_object('error', 'not_found');
  end if;
  return jsonb_build_object('ok', true, 'days', coalesce(p_days, 3));
end $$;

revoke all on function public.claim_trial(text) from public, anon, authenticated;
revoke all on function public.dev_overview(text) from public, anon, authenticated;
revoke all on function public.dev_set_trial_days(text, text, integer) from public, anon, authenticated;
grant execute on function public.claim_trial(text) to anon, authenticated;
grant execute on function public.dev_overview(text) to anon, authenticated;
grant execute on function public.dev_set_trial_days(text, text, integer) to anon, authenticated;
do $$
begin
  if exists (select 1 from pg_roles where rolname = 'service_role') then
    grant execute on function public.claim_trial(text) to service_role;
  end if;
end
$$;
