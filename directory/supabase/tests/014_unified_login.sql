-- الدخول بلا اختيار المدرسة (0014). كل ما فيه داخل معاملة تُلغى في آخره.
begin;
create or replace function test.u_is(p_got text, p_want text, p_what text) returns void language plpgsql as $$
begin
  if p_got is distinct from p_want then raise exception '%: % بدل %', p_what, p_got, p_want; end if;
end $$;
create or replace function test.u_from(p_addr text) returns void language sql as $$
  select set_config('request.headers', json_build_object('cf-connecting-ip', p_addr)::text, true)
$$;
create function test.u_login(p text) returns text language sql as $$ select encode(sha256(convert_to(p, 'UTF8')), 'hex') $$;
-- حروف المدارس التي يدلّ عليها الدليل، بترتيبها.
create function test.u_schools(p_login text) returns text language sql as $$
  select string_agg(substr(e ->> 'url', 9, 1), ',') from jsonb_array_elements(public.resolve_login(test.u_login(p_login))) e
$$;
delete from app.lookup_attempts;
delete from app.security_events;
delete from schools;
select test.u_from('10.14.0.1');
insert into schools (slug, name, url, publishable_key, created_at)
select 'u-' || c, 'مدرسة ' || c, 'https://' || repeat(c, 20) || '.supabase.co', 'sb_publishable_' || repeat(c, 31),
       timestamptz '2026-01-01' + ascii(c) * interval '1 day'
  from unnest(array['a', 'b', 'c']) c;
select test.u_is((select bool_and(code ~ '^[A-HJKMNP-Z2-9]{6}$')::text || count(distinct code) from schools), 'true3',
  'لكل مدرسة رمز وحدها');

-- مطفأ: null فيرجع التطبيق إلى الطريقة القديمة.
select test.u_is(public.unified_login_enabled()::text, 'false', 'مطفأ في أول تطبيق');
select test.u_is(public.resolve_login(test.u_login('x'))::text, null, 'مطفأ');
select test.u_is(array_to_string(public.admin_set_unified_login(true), ','), 'u-a,u-b,u-c', 'من لم يكتمل بعد');
select test.u_is(public.resolve_login(test.u_login('x'))::text, '[]', 'لا مدرسة جاهزة');

-- المزامنة: بمفتاح المدرسة وحده.
select public.admin_set_login_key('u-' || c, repeat(c, 40)) from unnest(array['a', 'b', 'c']) c;
select test.u_is(public.school_sync_logins('u-a', repeat('b', 40), array[test.u_login('ali')])::text, '-1', 'مفتاح مدرسة أخرى');
select test.u_is(public.school_sync_logins('u-a', null, array[test.u_login('ali')])::text, '-1', 'بلا مفتاح');
select test.u_is((select count(*)::text from login_prints), '0', 'ولم يُكتب شيء');
select public.school_sync_logins('u-a', repeat('a', 40), array[test.u_login('ali'), test.u_login('sara')], '{}', 100, 1);
select public.school_sync_logins('u-b', repeat('b', 40), array[test.u_login('ali')], '{}', 100, 1);
select test.u_is((select count(*)::text from login_prints where print in (test.u_login('ali'), test.u_login('sara'))), '0',
  'المحفوظ ليس ما وصل');

select test.u_is(test.u_schools('sara'), 'a', 'في مدرسة واحدة');
select test.u_is(test.u_schools('ali'), 'a,b', 'في مدرستين');
select test.u_is((select string_agg(distinct k, ',' order by k) from jsonb_array_elements(public.resolve_login(test.u_login('ali'))) e,
  jsonb_object_keys(e) k), 'id,publishable_key,url', 'بلا اسم مدرسة');
-- اسم لا وجود له: مدرسة ثابتة له، كجواب اسم موجود.
select test.u_is((test.u_schools('nobody') in ('a', 'b'))::text, 'true', 'اسم مجهول كاسم معروف');
select test.u_is(test.u_schools('nobody'), test.u_schools('nobody'), 'والجواب نفسه كل مرة');
select test.u_is(public.resolve_login('ali@name.school.local')::text, '[]', 'ما ليس بصمة');
select test.u_is(public.resolve_login(null)::text, '[]', 'فارغ');

-- مدرسة لم تكتمل بصماتها لا يُدلّ عليها.
select public.school_sync_logins('u-c', repeat('c', 40), array[test.u_login('omar')], '{}', 100, 2);
select test.u_is((test.u_schools('omar') = 'c')::text, 'false', 'نصف جرد');
select public.school_sync_logins('u-c', repeat('c', 40), array[test.u_login('nadia')], '{}', 100, 2);
select test.u_is(test.u_schools('omar'), 'c', 'اكتمل الجرد');

-- تغيير وحده، ثم جرد يزيل ما لم يُذكر، وجرد أقدم وصل متأخراً لا يزيل شيئاً.
select public.school_sync_logins('u-c', repeat('c', 40), array[test.u_login('new')], array[test.u_login('nadia')]);
select test.u_is(test.u_schools('new'), 'c', 'حساب جديد');
select test.u_is((select count(*)::text from login_prints where print = app.login_print(test.u_login('nadia'))), '0', 'أزيل');
select public.school_sync_logins('u-c', repeat('c', 40), array[test.u_login('omar'), test.u_login('new')], '{}', 200, 1);
select public.school_sync_logins('u-c', repeat('c', 40), array[test.u_login('nadia')], '{}', 150, 1);
select test.u_is(test.u_schools('omar') || test.u_schools('new'), 'cc', 'الجرد الأحدث باقٍ');
select public.school_sync_logins('u-c', repeat('c', 40), '{}', '{}', 300, 1);
select test.u_is((select count(*)::text from login_prints p join schools s on s.id = p.school_id where s.slug = 'u-c'), '0', 'جرد فارغ');

-- الرمز: كما يكتبه الناس.
update schools set code = 'ABC234' where slug = 'u-a';
select test.u_is((select name from public.resolve_school_code(' abc-234 ')), 'مدرسة a', 'رمز بحروف صغيرة وفراغ');
select test.u_is((select count(*)::text from public.resolve_school_code('ABC235')), '0', 'رمز خاطئ');
select test.u_is(public.school_code('https://aaaaaaaaaaaaaaaaaaaa.supabase.co/'), 'ABC234', 'رمز الخادم');

-- الحدود: 300 سؤال للعنوان، وكثرة السؤال عن اسم واحد من عناوين كثيرة تنبيه بلا إقفال.
delete from app.lookup_attempts;
do $$
declare refused text;
begin
  perform test.u_from('10.14.9.9');
  for i in 1..300 loop perform public.resolve_login(test.u_login('g' || i)); end loop;
  begin
    perform public.resolve_login(test.u_login('g301'));
  exception when raise_exception then refused := sqlerrm;
  end;
  perform test.u_is(refused, 'rate_limited', 'حد العنوان');
  for i in 1..60 loop
    perform test.u_from('10.14.1.' || i);
    perform public.resolve_login(test.u_login('sara'));
  end loop;
end $$;
select test.u_is((select count(*)::text from app.security_events where kind = 'login_name_storm'), '1', 'تنبيه واحد');
select test.u_is(test.u_schools('sara'), 'a', 'والاسم لم يُقفل');
delete from app.lookup_attempts;
do $$
declare refused text;
begin
  perform test.u_from('10.14.9.8');
  for i in 1..20 loop perform public.school_sync_logins('u-a', 'wrong' || i, '{}'); end loop;
  begin
    perform public.school_sync_logins('u-a', repeat('a', 40), '{}');
  exception when raise_exception then refused := sqlerrm;
  end;
  perform test.u_is(refused, 'rate_limited', 'تخمين مفتاح المزامنة');
end $$;

-- الرجوع بزر واحد، والطريقة القديمة كما هي.
select public.admin_set_unified_login(false);
select test.u_is(public.resolve_login(test.u_login('sara'))::text, null, 'أُطفئ');
select test.u_is((select count(*)::text from public.list_schools()), '3', 'القائمة القديمة تعمل');
rollback;
