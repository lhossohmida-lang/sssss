-- ترخيص المدارس (0002): ما قبله مدفوع للأبد، والجديد شهر عربون، ولا تعدّله إلا مفاتيح الدليل السرّية.

-- مدرسة سُجّلت قبل الترخيص (تُحاكى بإدراج حالتها صراحة) وأخرى جديدة بالدالة.
insert into public.schools (slug, name, url, publishable_key, license_state)
values ('old-school', 'مدرسة قديمة', 'https://cccccccccccccccccccc.supabase.co',
        'sb_publishable_' || repeat('c', 30), 'perpetual');
select public.register_school(
  'fresh', 'مدرسة جديدة', 'https://dddddddddddddddddddd.supabase.co',
  'sb_publishable_' || repeat('d', 30), true, repeat('f', 40), null);

do $$
declare
  fresh jsonb;
  old jsonb;
  unknown jsonb;
  days numeric;
begin
  set local role anon;
  fresh := public.school_license('https://dddddddddddddddddddd.supabase.co');
  old := public.school_license('https://cccccccccccccccccccc.supabase.co/');
  unknown := public.school_license('https://eeeeeeeeeeeeeeeeeeee.supabase.co');
  reset role;
  perform test.expect(fresh ->> 'state' = 'deposit', 'المدرسة الجديدة عربون');
  days := extract(epoch from ((fresh ->> 'until')::timestamptz - (fresh ->> 'now')::timestamptz)) / 86400;
  perform test.expect(days between 27 and 32, 'شهر من التسجيل: ' || days);
  perform test.expect(old ->> 'state' = 'perpetual', 'القديمة للأبد');
  perform test.expect(old -> 'until' = 'null'::jsonb, 'لا موعد للأبد');
  perform test.expect(unknown is null, 'خادم غير مسجَّل بلا ترخيص');
  perform test.expect(public.school_license(null) is null, 'null لا يرمي');
end $$;

-- إعادة تسجيل المدرسة لا تجدّد شهرها ولا تلغي ما دفعته.
update public.schools set license_state = 'perpetual', license_until = null where slug = 'fresh';
select public.register_school(
  'fresh', 'مدرسة جديدة', 'https://dddddddddddddddddddd.supabase.co',
  'sb_publishable_' || repeat('d', 30), true, repeat('g', 40), null);
do $$
begin
  perform test.expect(
    (select license_state from public.schools where slug = 'fresh') = 'perpetual',
    'إعادة التسجيل لا تغيّر الترخيص');
end $$;

-- المفتاح العام لا يعدّل الترخيص ولا يقرأ كل المدارس.
do $$
declare
  set_denied boolean := false;
  list_denied boolean := false;
begin
  set local role anon;
  begin
    perform public.set_school_license('fresh', 'perpetual', null);
  exception when insufficient_privilege then
    set_denied := true;
  end;
  begin
    perform * from public.admin_list_schools();
  exception when insufficient_privilege then
    list_denied := true;
  end;
  reset role;
  perform test.expect(set_denied, 'anon لا يضبط الترخيص');
  perform test.expect(list_denied, 'anon لا يقرأ كل المدارس');
end $$;

-- الضبط بالمفتاح السرّي (يُحاكى هنا بمالك القاعدة): عربون بموعد، وللأبد تمسحه، وحالة خاطئة تُرفض.
do $$
declare
  result jsonb;
  bad_state boolean := false;
  no_date boolean := false;
  no_school boolean := false;
  listed int;
begin
  result := public.set_school_license('fresh', 'deposit', now() + interval '10 days');
  perform test.expect(result ->> 'state' = 'deposit', 'ضبط عربون');
  result := public.set_school_license('fresh', 'perpetual', now());
  perform test.expect(result ->> 'state' = 'perpetual' and result -> 'until' = 'null'::jsonb,
    'للأبد تمسح الموعد');
  begin
    perform public.set_school_license('fresh', 'trial', null);
  exception when others then
    bad_state := true;
  end;
  begin
    perform public.set_school_license('fresh', 'deposit', null);
  exception when others then
    no_date := true;
  end;
  begin
    perform public.set_school_license('nope', 'perpetual', null);
  exception when others then
    no_school := true;
  end;
  select count(*) into listed from public.admin_list_schools();
  perform test.expect(bad_state, 'حالة مجهولة تُرفض');
  perform test.expect(no_date, 'العربون بلا موعد يُرفض');
  perform test.expect(no_school, 'مدرسة مجهولة تُرفض');
  perform test.expect(listed >= 2, 'القائمة الكاملة فيها المعلنة وغيرها');
end $$;
