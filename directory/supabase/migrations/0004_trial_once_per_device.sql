-- «تجريب البرنامج» مرة واحدة لكل جهاز: يسجّل الدليل بصمة الجهاز (تشفير أحادي الاتجاه يحسبه التطبيق، لا معرّف الجهاز نفسه) عند
-- أول طلب، فيعرف تطبيق أعيد تثبيته على الجهاز نفسه أن تجربته بدأت من قبل ولا تتجدد.
--
-- الجدول مغلق بالمفتاح العام؛ الدالة وحدها تقرؤه وتكتبه. كله آمن عند التكرار.
create table if not exists public.trial_devices (
  device_hash text primary key check (device_hash ~ '^[0-9a-f]{64}$'),
  started_at timestamptz not null default now()
);
alter table public.trial_devices enable row level security;
revoke all on public.trial_devices from public, anon, authenticated;

-- يسجّل بدء التجربة على هذا الجهاز إن لم تُسجَّل ويعيد وقت أول بدء ووقت الدليل. بصمة غير صالحة تعيد null (لا قيد).
create or replace function public.claim_trial(p_device text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  first_start timestamptz;
begin
  perform app.throttle(60);
  if p_device is null or p_device !~ '^[0-9a-f]{64}$' then
    return null;
  end if;
  insert into public.trial_devices as t (device_hash)
  values (p_device)
  on conflict (device_hash) do nothing;
  select t.started_at into first_start from public.trial_devices t where t.device_hash = p_device;
  return jsonb_build_object('started_at', first_start, 'now', now());
end $$;

revoke all on function public.claim_trial(text) from public, anon, authenticated;
grant execute on function public.claim_trial(text) to anon, authenticated;
do $$
begin
  if exists (select 1 from pg_roles where rolname = 'service_role') then
    grant execute on function public.claim_trial(text) to service_role;
  end if;
end
$$;
