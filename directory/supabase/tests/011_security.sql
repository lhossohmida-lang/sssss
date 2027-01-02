-- قفل صلاحيات الدليل (0012): بنية القاعدة من فهرسها نفسه، ثم الدوال المفتوحة بالمفتاح العام.
--
-- قائم بنفسه: بياناته كلها بالبادئة z (لا يعتمد إلا على test.expect من 001 وtest.h وtest.account_of من 008)، وكل
-- ما فيه داخل معاملة تُلغى في آخره.
--
-- جدول جديد أو دالة جديدة تُفشل هذا الملف حتى تُذكر هنا بما يُتوقع منها: هذا هو المقصود.
begin;

-- ===========================================================================
-- B1. البنية
-- ===========================================================================

create or replace function test.same_list(label text, actual text[], expected text[])
returns void language plpgsql as $$
declare
  extra text[] := array(select unnest(actual) except select unnest(expected) order by 1);
  missing text[] := array(select unnest(expected) except select unnest(actual) order by 1);
begin
  if cardinality(extra) + cardinality(missing) > 0 then
    raise exception '[%] زائد: % — ناقص: %', label, extra, missing;
  end if;
end
$$;

-- الجداول كلها خلف دوال: RLS مفعّلة، بلا أي قاعدة، ولا امتياز لأحد من أصحاب المفتاح العام.
select test.same_list('جداول الدليل',
  array(select c.oid::regclass::text from pg_class c
         where c.relnamespace in ('public'::regnamespace, 'app'::regnamespace) and c.relkind in ('r', 'p')),
  array['app.developer_addresses', 'app.developer_secret', 'app.directory_pepper', 'app.lookup_attempts',
        'app.help_config', 'app.help_sessions', 'app.notify_config', 'app.security_events', 'app.unified_login', 'app.use_counts', 'developer_devices', 'login_prints', 'recovery_requests', 'school_payments', 'schools',
        'staff_phones', 'trial_accounts', 'trial_devices', 'trial_link_codes', 'trial_recoveries', 'trial_rows', 'trial_signals']);
select test.same_list('جداول بلا RLS',
  array(select c.oid::regclass::text from pg_class c
         where c.relnamespace in ('public'::regnamespace, 'app'::regnamespace) and c.relkind in ('r', 'p')
           and not c.relrowsecurity),
  '{}');
select test.same_list('قواعد تفتح جدولاً',
  array(select p.polrelid::regclass || '.' || p.polname from pg_policy p join pg_class c on c.oid = p.polrelid
         where c.relnamespace in ('public'::regnamespace, 'app'::regnamespace)),
  '{}');
select test.same_list('عروض',
  array(select c.oid::regclass::text from pg_class c
         where c.relnamespace in ('public'::regnamespace, 'app'::regnamespace) and c.relkind in ('v', 'm', 'f')),
  '{}');
select test.same_list('ما يبلغه المفتاح العام من الجداول',
  array(select r || ':' || c.oid::regclass from pg_class c, unnest(array['anon', 'authenticated']) r
         where c.relnamespace in ('public'::regnamespace, 'app'::regnamespace)
           and c.relkind in ('r', 'p', 'v', 'm', 'f')
           and has_table_privilege(r, c.oid,
             'select, insert, update, delete, truncate, references, trigger')),
  '{}');
select test.same_list('امتيازات أعمدة على حدة',
  array(select distinct c.oid::regclass::text from pg_class c
          join pg_attribute a on a.attrelid = c.oid and a.attacl is not null
         where c.relnamespace in ('public'::regnamespace, 'app'::regnamespace)),
  '{}');
select test.same_list('ما يبلغه المفتاح العام من التسلسلات',
  array(select r || ':' || c.oid::regclass from pg_class c, unnest(array['anon', 'authenticated']) r
         where c.relnamespace in ('public'::regnamespace, 'app'::regnamespace)
           and case when c.relkind = 'S' then has_sequence_privilege(r, c.oid, 'usage, select, update') end),
  '{}');

-- مخطط app لا يدخله أحد بالمفتاح العام، ولا يُنشئ أحد شيئاً.
select test.same_list('مخططات يدخلها المفتاح العام',
  array(select n.nspname::text from pg_namespace n
         where n.nspname !~ '^pg_' and n.nspname <> 'information_schema'
           and (has_schema_privilege('authenticated', n.oid, 'usage')
             or has_schema_privilege('anon', n.oid, 'usage'))),
  array['auth', 'public', 'test']);
select test.same_list('مخططات يُنشأ فيها',
  array(select n.nspname::text from pg_namespace n
         where has_schema_privilege('authenticated', n.oid, 'create')
            or has_schema_privilege('anon', n.oid, 'create')),
  '{}');
select test.same_list('امتيازات افتراضية للمفتاح العام',
  array(select d.defaclobjtype::text || ':' || a.grantee::regrole::text
          from pg_default_acl d, aclexplode(d.defaclacl) a
         where d.defaclnamespace = 'public'::regnamespace
           and a.grantee in ('anon'::regrole, 'authenticated'::regrole)),
  '{}');

-- كل دالة بصلاحية مالكها لها مسار بحث فارغ.
select test.same_list('دوال بصلاحية مالكها دون مسار بحث مثبَّت',
  array(select p.oid::regprocedure::text from pg_proc p
         where p.pronamespace in ('public'::regnamespace, 'app'::regnamespace)
           and p.prosecdef and not coalesce(p.proconfig @> array['search_path=""'], false)),
  '{}');
select test.same_list('دوال app يبلغها المفتاح العام',
  array(select p.oid::regprocedure::text from pg_proc p
         where p.pronamespace = 'app'::regnamespace
           and (has_function_privilege('anon', p.oid, 'execute')
             or has_function_privilege('authenticated', p.oid, 'execute'))),
  '{}');

-- دوال المفتاح العام بأسمائها ومعاملاتها، ولماذا هي مفتوحة:
--   list_schools: قائمة المدارس المعلنة لتطبيقي الأستاذ والتلميذ. resolve_school: مدرسة صاحب الرقم قبل الدخول.
--   unified_login_enabled وresolve_login وresolve_school_code وschool_code (0014): الدخول بلا قائمة (013_unified_login.sql).
--   school_sync_logins: بمفتاح مزامنة المدرسة. school_license: ترخيص المدرسة وميزاتها لكل تطبيق مربوط بها.
--   school_register_phone وschool_unregister_phone: بمفتاح تسجيل المدرسة. submit_recovery: من خادم المدرسة.
--   help_open وhelp_sync وhelp_topic_open (0017): المساعدة من بعيد، بسرّ الجلسة واسم قناتها (015_remote_help.sql).
--   claim_trial وclaim_trial_v2 وtrial_*: ببصمة الجهاز نفسه. dev_*: بكلمة سر المطوّر.
select test.same_list('دوال المفتاح العام',
  array(select p.oid::regprocedure::text from pg_proc p
         where p.pronamespace = 'public'::regnamespace and has_function_privilege('anon', p.oid, 'execute')),
  array['claim_trial(text)',
        'claim_trial_v2(text,jsonb,text,text,text,text,jsonb,boolean)',
        'dev_convert_trial(text,uuid,text)',
        'dev_delete_payment(text,uuid)',
        'dev_follow_trial(text,text,boolean)',
        'dev_help(text,uuid,text)',
        'dev_help_config(text,boolean,boolean)',
        'dev_help_list(text)',
        'dev_merge_trials(text,uuid,uuid)',
        'dev_overview(text)',
        'dev_record_payment(text,text,integer,text,text)',
        'dev_record_payment(text,text,integer,text,text,boolean)',
        'dev_register_device(text,text)',
        'dev_resolve_recovery(text,uuid,text)',
        'dev_resolve_trial_recovery(text,uuid,boolean)',
        'dev_set_feature(text,text,text,boolean)',
        'dev_set_license(text,text,text,timestamp with time zone)',
        'dev_set_trial_days(text,text,integer)',
        'dev_trial_conversion(text,uuid,jsonb)',
        'help_open(text,text,text)',
        'help_sync(uuid,text,text,bigint,integer)',
        'help_topic_open(text)',
        'dev_trial_recoveries(text)',
        'list_schools()',
        'resolve_login(text)',
        'resolve_school(text)',
        'resolve_school_code(text)',
        'school_code(text)',
        'school_license(text,text)',
        'school_register_phone(text,text,text)',
        'school_sync_logins(text,text,text[],text[],bigint,integer)',
        'school_unregister_phone(text,text,text)',
        'submit_recovery(text,uuid,text,text,text,text)',
        'trial_contact(text,text,text)',
        'trial_link_create(text)',
        'trial_link_redeem(text,text,jsonb,text,text,text)',
        'trial_link_status(text)',
        'trial_recovery_request(text,text)',
        'trial_recovery_status(text,text)',
        'trial_recovery_use(text,text)',
        'trial_sync_pull(text,bigint,integer)',
        'trial_sync_push(text,jsonb)',
        'unified_login_enabled()']);
select test.same_list('دوال الجلسات غير دوال المفتاح العام',
  array(select p.oid::regprocedure::text from pg_proc p
         where p.pronamespace = 'public'::regnamespace
           and has_function_privilege('authenticated', p.oid, 'execute')
               is distinct from has_function_privilege('anon', p.oid, 'execute')),
  '{}');
-- وما بقي في public لمفتاح الدليل السرّي وحده.
select test.same_list('دوال المفتاح السرّي',
  array(select p.oid::regprocedure::text from pg_proc p
         where p.pronamespace = 'public'::regnamespace and not has_function_privilege('anon', p.oid, 'execute')),
  array['admin_list_schools()',
        'admin_set_login_key(text,text)',
        'admin_set_unified_login(boolean)',
        'admin_sync_staff_phones(text,text[])',
        'register_school(text,text,text,text,boolean,text,text)',
        'server_count(text,integer,integer)',
        'set_school_license(text,text,timestamp with time zone)']);

-- كل دالة للمطوّر تتحقق من كلمة سره قبل أي عمل (النسخة الخماسية من dev_record_payment تستدعي السداسية).
select test.same_list('دوال المطوّر دون تحقق في أولها',
  array(select p.oid::regprocedure::text from pg_proc p
         where p.pronamespace = 'public'::regnamespace and p.proname ~ '^dev_'
           and p.prosrc !~ 'verdict text := app\.developer_check\(p_key\);'),
  array['dev_record_payment(text,text,integer,text,text)']);

-- ===========================================================================
-- B2. الدوال المفتوحة
-- ===========================================================================

-- الطلبات التالية من هذا العنوان (ترويسة البوابة).
create or replace function test.from_address(p_addr text) returns void
language sql as $$
  select set_config('request.headers',
    case when p_addr is null then '' else jsonb_build_object('cf-connecting-ip', p_addr)::text end, true)
$$;

create or replace function test.open_trial(p_device text, p_signals jsonb default '[]'::jsonb) returns jsonb
language sql as $$
  select public.claim_trial_v2(p_device, p_signals, 'windows', p_device, '1.9.0', null, null, true)
$$;

create or replace function test.names(p_device text) returns text
language sql as $$
  select coalesce(string_agg(r -> 'd' ->> 'name', ',' order by r ->> 'k'), '')
    from jsonb_array_elements(public.trial_sync_pull(p_device, 0, 500) -> 'rows') r
$$;

delete from app.lookup_attempts;
delete from app.developer_addresses;
select public.register_school('zone', 'مدرسة أولى', 'https://zoneaaaaaaaaaaaaaaaa.supabase.co',
  'sb_publishable_' || repeat('z', 30), true, repeat('1', 40), '0770900001');
select public.register_school('ztwo', 'مدرسة ثانية', 'https://ztwobbbbbbbbbbbbbbbb.supabase.co',
  'sb_publishable_' || repeat('y', 30), false, repeat('2', 40), '0770900002');
select app.set_developer_password('z-developer-password');

-- 1) عنوان الطالب: مجزّأ، وشبكة IPv6 واحدة عنوان واحد، والشبكتان عنوانان.
do $$
declare
  a text; b text; c text; v4 text; mapped text; odd text;
begin
  perform test.from_address('2001:db8:1:2::5'); a := app.client_key();
  perform test.from_address('2001:0db8:0001:0002:ffff::9'); b := app.client_key();
  perform test.from_address('2001:db8:1:3::5'); c := app.client_key();
  perform test.from_address('203.0.113.5'); v4 := app.client_key();
  perform test.from_address('::ffff:203.0.113.6'); mapped := app.client_key();
  perform test.from_address('not an address'); odd := app.client_key();
  perform test.from_address(null);
  perform test.expect(a = b, 'شبكة واحدة عنوان واحد');
  perform test.expect(a <> c, 'شبكتان عنوانان');
  perform test.expect(v4 <> mapped and v4 <> odd and odd is not null, 'لكل عنوان بصمته');
  -- 64 رقماً ست عشرياً لا غير، وليست بصمة العنوان وحده (تُحزر بتجربة العناوين كلها).
  perform test.expect(v4 ~ '^ip:[0-9a-f]{64}$', 'العنوان لا يُحفظ');
  perform test.expect(v4 <> 'ip:' || encode(sha256(convert_to('203.0.113.5', 'UTF8')), 'hex')
    and v4 <> 'ip:' || encode(sha256(convert_to('203.0.113.5/32', 'UTF8')), 'hex'), 'البصمة بسرّ الدليل');
  perform test.expect(app.client_key() is null, 'دون ترويسة: بلا عنوان');
end $$;

-- 2) كلمة سر المطوّر: 10 محاولات لكل عنوان، والجواب واحد بعدها ولو صحّت الكلمة؛ ومن عنوان يعرفه الدليل يُقال له أن ينتظر.
do $$
declare
  answers text[] := '{}';
  blocked jsonb; elsewhere jsonb; long_key jsonb; own jsonb; later jsonb;
begin
  perform test.from_address('198.51.100.1');
  set local role anon;
  for i in 1..10 loop
    answers := answers || (public.dev_overview('guess-number-' || i) ->> 'error');
  end loop;
  blocked := public.dev_overview('z-developer-password');
  reset role;
  perform test.expect(answers = array_fill('denied'::text, array[10]), 'عشر محاولات خاطئة: ' || answers::text);
  perform test.expect(blocked = '{"error": "denied"}'::jsonb, 'بعدها الجواب نفسه: ' || blocked::text);
  perform test.expect((select count(*) from app.developer_addresses) = 0, 'لا يُعرف عنوان لم يدخل منه المطوّر');

  perform test.from_address('198.51.100.2');
  set local role anon;
  elsewhere := public.dev_overview('z-developer-password');
  long_key := public.dev_overview(repeat('x', 5000));
  for i in 1..10 loop
    own := public.dev_overview('typo-' || i);
  end loop;
  later := public.dev_overview('z-developer-password');
  reset role;
  perform test.expect(elsewhere ? 'schools', 'المطوّر من عنوانه يدخل');
  perform test.expect(long_key ->> 'error' = 'denied', 'كلمة أطول من الحد');
  perform test.expect(later ->> 'error' = 'rate_limited', 'عنوان يعرفه الدليل: ' || later::text);
end $$;

-- 3) الحدّ للمجموع: 100 محاولة خاطئة من عناوين كثيرة توقف كل عنوان جديد، والمطوّر يبقى يدخل من عنوانه المعروف.
do $$
declare
  fresh jsonb; known jsonb;
begin
  delete from app.lookup_attempts;
  for i in 1..100 loop
    perform test.from_address('192.0.2.' || i);
    set local role anon;
    perform public.dev_overview('guess-' || i);
    reset role;
  end loop;
  perform test.from_address('192.0.2.200');
  set local role anon;
  fresh := public.dev_overview('z-developer-password');
  reset role;
  perform test.from_address('198.51.100.2');
  set local role anon;
  known := public.dev_overview('z-developer-password');
  reset role;
  perform test.expect(fresh ->> 'error' = 'denied', 'عنوان جديد بعد 100 محاولة: ' || left(fresh::text, 80));
  perform test.expect(known ? 'schools', 'عنوان المطوّر المعروف: ' || left(known::text, 80));
  delete from app.lookup_attempts;
end $$;

-- 4) كل دوال المطوّر تُرفض بكلمة خاطئة ولا تغيّر شيئاً.
do $$
declare
  school uuid := (select id from public.schools where slug = 'zone');
  calls text[] := array[
    $q$public.dev_overview('no')$q$,
    $q$public.dev_record_payment('no', 'zone', 100, 'remainder', null)$q$,
    $q$public.dev_record_payment('no', 'zone', 100, 'remainder', null, true)$q$,
    $q$public.dev_delete_payment('no', gen_random_uuid())$q$,
    $q$public.dev_set_license('no', 'zone', 'perpetual', null)$q$,
    $q$public.dev_resolve_recovery('no', gen_random_uuid(), 'done')$q$,
    $q$public.dev_trial_recoveries('no')$q$,
    $q$public.dev_resolve_trial_recovery('no', gen_random_uuid(), true)$q$,
    $q$public.dev_register_device('no', repeat('z', 20))$q$,
    $q$public.dev_follow_trial('no', repeat('a', 64), true)$q$,
    $q$public.dev_set_trial_days('no', repeat('a', 64), 365)$q$,
    $q$public.dev_merge_trials('no', gen_random_uuid(), gen_random_uuid())$q$,
    $q$public.dev_trial_conversion('no', gen_random_uuid(), '{}')$q$,
    $q$public.dev_convert_trial('no', gen_random_uuid(), 'zone')$q$,
    $q$public.dev_set_feature('no', 'zone', 'meta_assistant', true)$q$];
  q text;
  answer jsonb;
  before text := (select s::text from public.schools s where s.id = school);
begin
  foreach q in array calls loop
    delete from app.lookup_attempts;
    set local role anon;
    execute 'select ' || q into answer;
    reset role;
    perform test.expect(answer = '{"error": "denied"}'::jsonb, q || ' ← ' || answer::text);
  end loop;
  perform test.expect(before = (select s::text from public.schools s where s.id = school), 'المدرسة كما كانت');
  perform test.expect(not exists (select 1 from public.developer_devices where installation_id = repeat('z', 20)),
    'لا جهاز سُجّل');
  delete from app.lookup_attempts;
end $$;

-- 5) أرقام الطاقم: كل مدرسة بمفتاحها ورقمها هي، والمفتاح القديم يبطل بعد التدوير.
do $$
declare
  other_key boolean; other_remove boolean; own_remove boolean; still int; old_key boolean; new_key boolean;
begin
  perform test.from_address('203.0.113.20');
  set local role anon;
  other_key := public.school_register_phone('zone', repeat('2', 40), '0770900003');
  other_remove := public.school_unregister_phone('zone', repeat('2', 40), '0770900001');
  -- مدرسة تزيل رقماً ليس عندها: لا يمسّ رقمه في مدرسته.
  own_remove := public.school_unregister_phone('ztwo', repeat('2', 40), '0770900001');
  select count(*) into still from public.resolve_school('0770900001');
  reset role;
  perform test.expect(not other_key and not other_remove, 'مفتاح مدرسة لا يعمل لغيرها');
  perform test.expect(own_remove and still = 1, 'رقم مدرسة أخرى لا يُزال: ' || still);

  perform public.register_school('zone', 'مدرسة أولى', 'https://zoneaaaaaaaaaaaaaaaa.supabase.co',
    'sb_publishable_' || repeat('z', 30), true, repeat('3', 40), '0770900001');
  set local role anon;
  old_key := public.school_register_phone('zone', repeat('1', 40), '0770900003');
  new_key := public.school_register_phone('zone', repeat('3', 40), '0770900003');
  reset role;
  perform test.expect(not old_key and new_key, 'المفتاح القديم يبطل بعد التدوير');
end $$;

-- 6) ما يعرفه زائر: القائمة للمعلنة وحدها، والحقول هذه لا غير، ورقم مجهول كرقم غير صالح، و60 سؤالاً للشبكة الواحدة.
select test.same_list('حقول المدرسة للزائر',
  array(select p.proname || ':' || array_to_string(p.proargnames[p.pronargs + 1:], ',') from pg_proc p
         where p.oid in ('public.list_schools()'::regprocedure, 'public.resolve_school(text)'::regprocedure)),
  array['list_schools:id,name,url,publishable_key', 'resolve_school:id,name,url,publishable_key']);
do $$
declare
  listed int; license jsonb; none jsonb; asked int := 0; refused boolean := false;
begin
  perform test.from_address('203.0.113.21');
  set local role anon;
  select count(*) into listed from public.list_schools() where name = 'مدرسة ثانية';
  license := public.school_license('https://ztwobbbbbbbbbbbbbbbb.supabase.co', 'admin');
  none := public.school_license('https://ztwobbbbbbbbbbbbbbbb.supabase.co.example.com', 'admin');
  reset role;
  perform test.expect(listed = 0, 'غير المعلنة لا تظهر في القائمة');
  perform test.same_list('حقول الترخيص', array(select jsonb_object_keys(license)), array['state', 'until', 'now', 'features']);
  perform test.expect(none is null, 'عنوان غير مسجَّل');
  begin
    for i in 1..61 loop
      perform test.from_address('2001:db8:9:9::' || to_hex(i));
      set local role anon;
      perform * from public.resolve_school('0770' || lpad(i::text, 6, '0'));
      reset role;
      asked := asked + 1;
    end loop;
  exception when raise_exception then
    refused := sqlerrm = 'rate_limited';
  end;
  reset role;
  perform test.expect(asked = 60 and refused, 'ستون سؤالاً للشبكة الواحدة: ' || asked);
end $$;

-- 7) حسابات التجربة: الرقم نفسه لا يجمع حسابين، ولكل حساب صفوفه، والتجربة تبقى مرة واحدة للشخص.
do $$
declare
  mine text := test.h('z-mine');
  typed text := test.h('z-typed');
  started timestamptz := now() - interval '2 days';
  state jsonb; pushed jsonb; seen text; suspects jsonb;
begin
  perform test.from_address('203.0.113.22');
  perform test.open_trial(mine);
  update public.trial_accounts a set started_at = started, trial_days = 7 where a.id = test.account_of(mine);
  set local role anon;
  perform public.trial_contact(mine, 'صاحب التجربة', '0660900001');
  perform public.trial_sync_push(mine, jsonb_build_array(test.change('students', 'z1', 10, 'تلميذ')));
  perform public.trial_contact(typed, 'شخص آخر', '0660900001');
  reset role;
  perform test.expect(test.account_of(mine) <> test.account_of(typed), 'حسابان');
  set local role anon;
  pushed := public.trial_sync_push(typed, jsonb_build_array(test.change('students', 'z1', 99, 'تغيير')));
  seen := (select string_agg(r -> 'd' ->> 'name', ',')
             from jsonb_array_elements(public.trial_sync_pull(typed, 0, 500) -> 'rows') r);
  state := public.claim_trial_v2(typed, '[]'::jsonb, null, null, null, null, null, false);
  reset role;
  perform test.expect(seen = 'تغيير', 'لا يرى إلا صفوفه: ' || coalesce(seen, '∅'));
  perform test.expect(test.names(mine) = 'تلميذ', 'صفوف صاحب التجربة كما كتبها: ' || test.names(mine));
  perform test.expect((state ->> 'started_at')::timestamptz = started and (state ->> 'days')::int = 7
    and (state ->> 'devices')::int = 1, 'وقت أول بدء بهذا الرقم ومدته: ' || state::text);
  suspects := app.developer_trial(test.account_of(mine)) -> 'suspects';
  perform test.expect(suspects ? test.account_of(typed)::text, 'يراه المطوّر احتمال تكرار: ' || suspects::text);
end $$;

-- 8) بصمة العتاد تُحسب بنوعها، وقيمة واحدة بوزن 1 لا تكفي.
do $$
declare
  board jsonb := test.sig('smbios_uuid', 'z-common-board');
begin
  perform test.from_address('203.0.113.23');
  perform test.open_trial(test.h('z-first'), jsonb_build_array(board || '{"kind":"widevine"}'));
  perform test.open_trial(test.h('z-second'), jsonb_build_array(board));
  perform test.open_trial(test.h('z-third'), jsonb_build_array(board || '{"kind":"win_machine"}'));
  perform test.expect(test.account_of(test.h('z-first')) <> test.account_of(test.h('z-second')), 'نوع آخر: حساب آخر');
  perform test.expect(test.account_of(test.h('z-second')) <> test.account_of(test.h('z-third')), 'وفي الاتجاه الآخر');
end $$;

-- 9) رمز الربط: 100 محاولة خاطئة لكل العناوين ثم يُنتظر، والرمز الصحيح لا يُختبر بعدها. وبعد النافذة يعمل مرة واحدة.
do $$
declare
  owner_device text := test.h('z-mine');
  guest text := test.h('z-guest');
  made jsonb; again jsonb; blocked jsonb; linked jsonb; reused jsonb; bad text;
begin
  delete from app.lookup_attempts;
  perform test.from_address('203.0.113.24');
  set local role anon;
  made := public.trial_link_create(owner_device);
  reset role;
  perform test.expect(made ->> 'code' ~ '^[0-9]{6}$', 'ستة أرقام: ' || made::text);
  bad := lpad((((made ->> 'code')::int + 1) % 1000000)::text, 6, '0');
  for i in 1..100 loop
    perform test.from_address('192.0.2.' || i);
    set local role anon;
    perform public.trial_link_redeem(guest, bad, '[]'::jsonb, null, null, null);
    reset role;
  end loop;
  perform test.from_address('192.0.2.201');
  set local role anon;
  blocked := public.trial_link_redeem(guest, made ->> 'code', '[]'::jsonb, null, null, null);
  reset role;
  perform test.expect(blocked = '{"error": "rate_limited"}'::jsonb, 'بعد 100 محاولة خاطئة: ' || blocked::text);
  perform test.expect(test.account_of(guest) is null, 'لم يُربط');
  delete from app.lookup_attempts;
  set local role anon;
  linked := public.trial_link_redeem(guest, made ->> 'code', '[]'::jsonb, 'web', 'متصفح', '1.9.0');
  reused := public.trial_link_redeem(test.h('z-late'), made ->> 'code', '[]'::jsonb, null, null, null);
  again := public.trial_link_create(owner_device);
  made := public.trial_link_create(owner_device);
  reset role;
  perform test.expect((linked ->> 'linked')::boolean and test.names(guest) = 'تلميذ', 'الرمز يربط ويرى البيانات');
  perform test.expect(reused ->> 'error' = 'invalid', 'لمرة واحدة');
  perform test.expect((select count(*) from public.trial_link_codes c
    where c.account_id = test.account_of(owner_device) and c.used_at is null) = 1, 'رمز جديد يُبطل ما قبله');
  delete from app.lookup_attempts;
end $$;

-- 10) بعد الدمج والتحويل: لكل جهاز صفوف حسابه الباقي وحده، ولا يبقى في الحساب المدموج صف، وبصمة جهاز مجهولة لا تفتح شيئاً.
do $$
declare
  loser text := test.h('z-loser');
  loser_account uuid;
  made jsonb; stranger jsonb; push_stranger jsonb;
begin
  perform test.from_address('203.0.113.25');
  perform test.open_trial(loser);
  loser_account := test.account_of(loser);
  perform public.trial_sync_push(loser, jsonb_build_array(test.change('students', 'z2', 10, 'ثانٍ')));
  made := public.trial_link_create(test.h('z-mine'));
  perform public.trial_link_redeem(loser, made ->> 'code', '[]'::jsonb, null, null, null);
  perform test.expect(not exists (select 1 from public.trial_rows r where r.account_id = loser_account),
    'لا صف في الحساب المدموج');
  perform test.expect(test.names(loser) = 'تلميذ,ثانٍ', 'صفوف الحساب الباقي: ' || test.names(loser));
  perform app.set_developer_password('z-developer-password');
  perform public.dev_convert_trial('z-developer-password', test.account_of(loser), 'zone');
  set local role anon;
  stranger := public.trial_sync_pull(test.h('z-typed'), 0, 500);
  push_stranger := public.trial_sync_push(test.h('z-nobody'), jsonb_build_array(test.change('students', 'z1', 1000, 'غريب')));
  reset role;
  perform test.expect(jsonb_array_length(stranger -> 'rows') = 1, 'بعد التحويل: حساب آخر لا يرى صفوفه');
  perform test.expect(push_stranger ->> 'error' = 'no_trial', 'جهاز مجهول لا يكتب');
  perform test.expect(test.names(loser) = 'تلميذ,ثانٍ', 'أجهزة الحساب المحوَّل تبقى ترى صفوفها (تنتقل إلى مدرستها)');
end $$;

-- 11) حجم التجارب محدود: للحساب، ولكل الحسابات. وبعد الحدّ تُرفض الدفعة ولا يضيع المحفوظ.
do $$
declare
  device text := test.h('z-typed');
  heavy jsonb; own_full jsonb; all_full jsonb; fine jsonb;
begin
  perform test.from_address('203.0.113.26');
  select jsonb_agg(jsonb_build_object('t', 'students', 'k', 'h' || g, 'u', 1,
      'd', jsonb_build_object('id', 'h' || g, 'v', (select string_agg(md5(g || '-' || n), '') from generate_series(1, 100) n))))
    into heavy from generate_series(1, 20) g;
  create or replace function app.trial_sync_limits(out per_account bigint, out everyone bigint)
    language sql immutable set search_path = '' as 'select 30000::bigint, 268435456::bigint';
  own_full := public.trial_sync_push(device, heavy);
  create or replace function app.trial_sync_limits(out per_account bigint, out everyone bigint)
    language sql immutable set search_path = '' as 'select 67108864::bigint, 100000::bigint';
  update public.trial_accounts a set sync_bytes = 90000 where a.id = test.account_of(test.h('z-first'));
  all_full := public.trial_sync_push(device, heavy);
  update public.trial_accounts a set sync_bytes = 0 where a.id = test.account_of(test.h('z-first'));
  fine := public.trial_sync_push(device, heavy);
  perform test.expect(own_full = '{"error": "full"}'::jsonb, 'حدّ الحساب: ' || own_full::text);
  perform test.expect(all_full = '{"error": "full"}'::jsonb, 'حدّ كل التجارب: ' || all_full::text);
  perform test.expect((fine ->> 'accepted')::int = 20, 'دون الحد: ' || fine::text);
  perform test.expect((select a.sync_bytes from public.trial_accounts a where a.id = test.account_of(device)) > 60000,
    'الحجم يُحفظ');
end $$;

-- 12) طلبات الاستعادة: عنوان المدرسة يُبحث عنه بين المسجَّلة ولا يُحفظ ما أُرسل، ولكل عنوان حدّه.
do $$
declare
  school uuid := (select id from public.schools where slug = 'zone');
  school_url text := 'https://zoneaaaaaaaaaaaaaaaa.supabase.co';
  foreign_url boolean; look_alike boolean; accepted int := 0; genuine boolean; after_week boolean; shown jsonb;
begin
  perform test.from_address('198.51.100.60');
  set local role anon;
  foreign_url := public.submit_recovery('https://example.com', gen_random_uuid(), repeat('t', 64), 'اسم', 'owner', '0770900001');
  look_alike := public.submit_recovery(school_url || '/@example.com', gen_random_uuid(), repeat('t', 64), 'اسم', 'owner', '0770900001');
  reset role;
  perform test.expect(not foreign_url and not look_alike, 'عنوان غير مسجَّل يُرفض');
  for i in 1..60 loop
    delete from app.lookup_attempts;
    if public.submit_recovery(school_url, gen_random_uuid(), repeat('t', 64), 'اسم', 'owner', '0770900009') then
      accepted := accepted + 1;
    end if;
  end loop;
  perform test.from_address('198.51.100.61');
  genuine := public.submit_recovery(upper(school_url) || '/', gen_random_uuid(), repeat('g', 64), 'المالك', 'owner', '0770900001');
  perform test.expect(accepted = 40, 'أربعون من عنوان واحد: ' || accepted);
  perform test.expect(genuine, 'خادم المدرسة يبقى يصل');
  perform test.from_address('198.51.100.2');
  shown := public.dev_overview('z-developer-password') -> 'recoveries';
  perform test.expect(not exists (
    select 1 from jsonb_array_elements(shown) r
     where r ->> 'school_name' = 'مدرسة أولى' and r ->> 'school_url' <> school_url
  ), 'المطوّر يرى عنوان المدرسة من الدليل');
  update public.recovery_requests r set created_at = now() - interval '8 days'
   where r.school_id = school and r.phone = '0770900009';
  delete from app.lookup_attempts;
  perform test.from_address('198.51.100.60');
  after_week := public.submit_recovery(school_url, gen_random_uuid(), repeat('t', 64), 'اسم', 'owner', '0770900009');
  perform test.expect(after_week and (select count(*) from public.recovery_requests r
    where r.school_id = school and r.status = 'pending') = 2, 'طلب مضى عليه أسبوع يُطوى');
  perform test.from_address(null);
end $$;

rollback;
