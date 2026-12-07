-- من جرّب البرنامج يترك اسمه ورقمه مرة واحدة (عند بدء التجربة، أو عند فتح التطبيق المحدَّث في تجربة جارية أو منتهية)،
-- فيراهما المطوّر في واجهته مع وقت أول بدء لتجربته ويتصل به، ويعلّم من تابعه (10.69).
--
-- يُحفظان مع بصمة الجهاز في trial_devices (مغلق بالمفتاح العام)؛ الدالة trial_contact وحدها تكتبهما. كله آمن عند التكرار.
alter table public.trial_devices
  add column if not exists contact_name text
    check (contact_name is null or char_length(contact_name) between 2 and 80),
  add column if not exists contact_phone text
    check (contact_phone is null or contact_phone ~ '^0[567][0-9]{8}$'),
  add column if not exists contact_at timestamptz,
  add column if not exists followed boolean not null default false;

-- يحفظ اسم صاحب التجربة ورقمه لهذا الجهاز (ويسجّل الجهاز إن لم يُعرف). يعيد false لمدخلات غير صالحة.
create or replace function public.trial_contact(p_device text, p_name text, p_phone text) returns boolean
language plpgsql security definer set search_path = '' as $$
declare
  clean_name text := btrim(coalesce(p_name, ''));
  clean_phone text := btrim(coalesce(p_phone, ''));
begin
  perform app.throttle(60);
  if p_device is null or p_device !~ '^[0-9a-f]{64}$'
     or char_length(clean_name) not between 2 and 80
     or clean_phone !~ '^0[567][0-9]{8}$' then
    return false;
  end if;
  insert into public.trial_devices as t (device_hash, contact_name, contact_phone, contact_at)
  values (p_device, clean_name, clean_phone, now())
  on conflict (device_hash) do update
    set contact_name = excluded.contact_name,
        contact_phone = excluded.contact_phone,
        contact_at = excluded.contact_at;
  return true;
end $$;

-- كل ما تعرضه واجهة المطوّر (يحلّ محل نسخة 0005): المدارس، وطلبات الاستعادة، ومن جرّب بأسمائهم وأرقامهم، وعدد
-- التجارب بلا اسم.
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
        'followed', t.followed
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

-- يعلّم من جرّب «تمّت المتابعة» أو يلغيه.
create or replace function public.dev_follow_trial(p_key text, p_device text, p_followed boolean) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  verdict text := app.developer_check(p_key);
begin
  if verdict <> 'ok' then
    return jsonb_build_object('error', verdict);
  end if;
  update public.trial_devices t
     set followed = coalesce(p_followed, false)
   where t.device_hash = p_device;
  if not found then
    return jsonb_build_object('error', 'not_found');
  end if;
  return jsonb_build_object('ok', true);
end $$;

revoke all on function public.trial_contact(text, text, text) from public, anon, authenticated;
revoke all on function public.dev_overview(text) from public, anon, authenticated;
revoke all on function public.dev_follow_trial(text, text, boolean) from public, anon, authenticated;
grant execute on function public.trial_contact(text, text, text) to anon, authenticated;
grant execute on function public.dev_overview(text) to anon, authenticated;
grant execute on function public.dev_follow_trial(text, text, boolean) to anon, authenticated;
