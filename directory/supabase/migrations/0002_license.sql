-- ترخيص المدارس: يعرف كل تطبيق من الدليل هل مدرسته «مدفوعة للأبد» أم في شهر العربون.
--
-- الدليل مشروع المطوّر لا مشروع المدرسة، فلا تستطيع المدرسة (ولو كان مشروعها في حسابها هي) أن تعدّل
-- ترخيصها: التعديل بمفتاح الدليل السرّي وحده (مسار school-license). كله آمن عند التكرار.
--
--  * perpetual: المدرسة دفعت ثمن البرنامج كاملاً، لا يظهر لها دفع ولا ينتهي عملها. وكل المدارس
--    المسجَّلة قبل هذا الترحيل تأخذها (ما أُنشئ قبله مدفوع).
--  * deposit: دفعت العربون (20% من الثمن) فتعمل حتى license_until، ثم تتوقف التطبيقات إلى أن يُدفع
--    الباقي فتصير perpetual. وكل مدرسة تُسجَّل بعد الآن تبدأ بشهر من تسجيلها.

alter table public.schools
  add column if not exists license_state text not null default 'perpetual'
  check (license_state in ('deposit', 'perpetual'));
alter table public.schools add column if not exists license_until timestamptz;

-- ما يُسجَّل بعد هذا الترحيل عربون ما لم يُعلَن غير ذلك. المدارس القائمة أخذت 'perpetual' عند إضافة العمود.
alter table public.schools alter column license_state set default 'deposit';

-- تسجيل مدرسة (أو تحديثها): المدرسة الجديدة تبدأ بشهر العربون، وإعادة التسجيل لا تمسّ ترخيصها.
create or replace function public.register_school(
  p_slug text,
  p_name text,
  p_url text,
  p_key text,
  p_listed boolean,
  p_register_key text,
  p_owner_phone text
) returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  school uuid;
  hashed text := app.phone_key(p_owner_phone);
begin
  if length(coalesce(p_register_key, '')) < 32 then
    raise exception 'مفتاح التسجيل قصير';
  end if;
  insert into public.schools as s
    (slug, name, url, publishable_key, listed, register_key_hash, license_state, license_until)
  values (
    p_slug,
    btrim(p_name),
    p_url,
    p_key,
    coalesce(p_listed, true),
    encode(sha256(convert_to(p_register_key, 'UTF8')), 'hex'),
    'deposit',
    now() + interval '1 month'
  )
  on conflict (slug) do update set
    name = excluded.name,
    url = excluded.url,
    publishable_key = excluded.publishable_key,
    listed = excluded.listed,
    register_key_hash = excluded.register_key_hash
  returning s.id into school;
  if hashed is not null then
    insert into public.staff_phones (phone_hash, school_id)
    values (hashed, school)
    on conflict do nothing;
  end if;
  return school;
end $$;

-- ترخيص مدرسة بعنوان خادمها (يعرفه كل تطبيق مربوط)، أو null لخادم غير مسجَّل (فلا قيد عليه).
-- يعيد وقت الدليل ليُقارَن به لا بساعة الجهاز وحدها.
create or replace function public.school_license(p_url text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  lic record;
begin
  perform app.throttle(120);
  select s.license_state, s.license_until into lic
  from public.schools s
  where s.url = rtrim(lower(btrim(coalesce(p_url, ''))), '/');
  if not found then
    return null;
  end if;
  return jsonb_build_object(
    'state', lic.license_state,
    'until', lic.license_until,
    'now', now()
  );
end $$;

-- يضبط ترخيص مدرسة (مفتاح الدليل السرّي وحده). perpetual تمسح الموعد؛ وdeposit تحتاج موعداً.
create or replace function public.set_school_license(
  p_slug text,
  p_state text,
  p_until timestamptz
) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  updated record;
begin
  if p_state not in ('deposit', 'perpetual') then
    raise exception 'حالة الترخيص غير معروفة';
  end if;
  if p_state = 'deposit' and p_until is null then
    raise exception 'ترخيص العربون يحتاج موعد انتهاء';
  end if;
  update public.schools s
     set license_state = p_state,
         license_until = case when p_state = 'perpetual' then null else p_until end
   where s.slug = p_slug
   returning s.slug, s.license_state, s.license_until into updated;
  if not found then
    raise exception 'لا توجد مدرسة بهذا الاسم المختصر';
  end if;
  return jsonb_build_object(
    'slug', updated.slug,
    'state', updated.license_state,
    'until', updated.license_until
  );
end $$;

-- كل مدارس الدليل بترخيصها (مفتاح الدليل السرّي وحده): تقرؤها أدوات الصيانة وإبقاء الخوادم حيّة، ومنها غير المعلنة.
create or replace function public.admin_list_schools()
returns table (slug text, name text, url text, publishable_key text, license_state text, license_until timestamptz)
language sql stable security definer set search_path = '' as $$
  select s.slug, s.name, s.url, s.publishable_key, s.license_state, s.license_until
  from public.schools s
  order by s.slug
$$;

revoke all on function public.register_school(text, text, text, text, boolean, text, text)
  from public, anon, authenticated;
revoke all on function public.school_license(text) from public, anon, authenticated;
revoke all on function public.set_school_license(text, text, timestamptz) from public, anon, authenticated;
revoke all on function public.admin_list_schools() from public, anon, authenticated;
grant execute on function public.school_license(text) to anon, authenticated;
do $$
begin
  if exists (select 1 from pg_roles where rolname = 'service_role') then
    grant execute on function public.register_school(text, text, text, text, boolean, text, text)
      to service_role;
    grant execute on function public.set_school_license(text, text, timestamptz) to service_role;
    grant execute on function public.admin_list_schools() to service_role;
    grant usage on schema app to service_role;
  end if;
end
$$;
