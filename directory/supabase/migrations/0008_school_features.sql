-- مفاتيح الميزات لكل مدرسة: المطوّر يشغّل ميزة أو يوقفها لمدرسة بعينها دون إصدار نسخة خاصة بها.
--
-- features في schools: كائن {"اسم_الميزة": true|false}. ميزة غائبة عنه تأخذ قيمتها الافتراضية في التطبيق.
-- school_license يعيدها مع الترخيص، فيقرؤها كل تطبيق مربوط بالمدرسة عند فحص ترخيصه ويحفظها لوقت انقطاع الشبكة.
-- كله آمن عند التكرار.
alter table public.schools
  add column if not exists features jsonb not null default '{}'::jsonb;

-- ترخيص المدرسة كما في 0002، ومعه مفاتيح ميزاتها.
create or replace function public.school_license(p_url text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  lic record;
begin
  perform app.throttle(120);
  select s.license_state, s.license_until, s.features into lic
  from public.schools s
  where s.url = rtrim(lower(btrim(coalesce(p_url, ''))), '/');
  if not found then
    return null;
  end if;
  return jsonb_build_object(
    'state', lic.license_state,
    'until', lic.license_until,
    'now', now(),
    'features', coalesce(lic.features, '{}'::jsonb)
  );
end $$;

-- صورة المدرسة في واجهة المطوّر كما في 0005، ومعها مفاتيح ميزاتها.
create or replace function app.developer_school(p_school uuid) returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'slug', s.slug,
    'name', s.name,
    'url', s.url,
    'key', s.publishable_key,
    'listed', s.listed,
    'created_at', s.created_at,
    'license_state', s.license_state,
    'license_until', s.license_until,
    'features', coalesce(s.features, '{}'::jsonb),
    'paid', coalesce((select sum(p.amount) from public.school_payments p where p.school_id = s.id), 0),
    'payments', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', p.id, 'amount', p.amount, 'kind', p.kind, 'note', p.note, 'paid_at', p.paid_at
      ) order by p.paid_at desc)
      from public.school_payments p where p.school_id = s.id
    ), '[]'::jsonb)
  )
  from public.schools s
  where s.id = p_school
$$;

-- يشغّل ميزة لمدرسة أو يوقفها (المطوّر وحده). p_value = null يحذف الاستثناء فتعود الميزة إلى قيمتها الافتراضية.
create or replace function public.dev_set_feature(
  p_key text,
  p_slug text,
  p_feature text,
  p_value boolean
) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  verdict text := app.developer_check(p_key);
  school uuid;
begin
  if verdict <> 'ok' then
    return jsonb_build_object('error', verdict);
  end if;
  if p_feature is null or p_feature !~ '^[a-z][a-z0-9_]{0,39}$' then
    return jsonb_build_object('error', 'invalid');
  end if;
  update public.schools s
     set features = case
           when p_value is null then coalesce(s.features, '{}'::jsonb) - p_feature
           else coalesce(s.features, '{}'::jsonb) || jsonb_build_object(p_feature, p_value)
         end
   where s.slug = p_slug
   returning s.id into school;
  if school is null then
    return jsonb_build_object('error', 'not_found');
  end if;
  return jsonb_build_object('ok', true, 'school', app.developer_school(school));
end $$;

revoke all on function public.school_license(text) from public, anon, authenticated;
revoke all on function app.developer_school(uuid) from public, anon, authenticated;
revoke all on function public.dev_set_feature(text, text, text, boolean) from public, anon, authenticated;
grant execute on function public.school_license(text) to anon, authenticated;
grant execute on function public.dev_set_feature(text, text, text, boolean) to anon, authenticated;
