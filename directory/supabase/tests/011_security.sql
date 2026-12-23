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
        'app.notify_config', 'developer_devices', 'recovery_requests', 'school_payments', 'schools',
        'staff_phones', 'trial_accounts', 'trial_devices', 'trial_link_codes', 'trial_rows', 'trial_signals']);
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
--   school_license: ترخيص المدرسة وميزاتها لكل تطبيق مربوط بها.
--   school_register_phone وschool_unregister_phone: بمفتاح تسجيل المدرسة. submit_recovery: من خادم المدرسة.
--   claim_trial وclaim_trial_v2 وtrial_*: ببصمة الجهاز نفسه. dev_*: بكلمة سر المطوّر.
select test.same_list('دوال المفتاح العام',
  array(select p.oid::regprocedure::text from pg_proc p
         where p.pronamespace = 'public'::regnamespace and has_function_privilege('anon', p.oid, 'execute')),
  array['claim_trial(text)',
        'claim_trial_v2(text,jsonb,text,text,text,text,jsonb,boolean)',
        'dev_convert_trial(text,uuid,text)',
        'dev_delete_payment(text,uuid)',
        'dev_follow_trial(text,text,boolean)',
        'dev_merge_trials(text,uuid,uuid)',
        'dev_overview(text)',
        'dev_record_payment(text,text,integer,text,text)',
        'dev_record_payment(text,text,integer,text,text,boolean)',
        'dev_register_device(text,text)',
        'dev_resolve_recovery(text,uuid,text)',
        'dev_set_feature(text,text,text,boolean)',
        'dev_set_license(text,text,text,timestamp with time zone)',
        'dev_set_trial_days(text,text,integer)',
        'dev_trial_conversion(text,uuid,jsonb)',
        'list_schools()',
        'resolve_school(text)',
        'school_license(text,text)',
        'school_register_phone(text,text,text)',
        'school_unregister_phone(text,text,text)',
        'submit_recovery(text,uuid,text,text,text,text)',
        'trial_contact(text,text,text)',
        'trial_link_create(text)',
        'trial_link_redeem(text,text,jsonb,text,text,text)',
        'trial_link_status(text)',
        'trial_sync_pull(text,bigint,integer)',
        'trial_sync_push(text,jsonb)']);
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
        'admin_sync_staff_phones(text,text[])',
        'register_school(text,text,text,text,boolean,text,text)',
        'set_school_license(text,text,timestamp with time zone)']);

-- كل دالة للمطوّر تتحقق من كلمة سره قبل أي عمل (النسخة الخماسية من dev_record_payment تستدعي السداسية).
select test.same_list('دوال المطوّر دون تحقق في أولها',
  array(select p.oid::regprocedure::text from pg_proc p
         where p.pronamespace = 'public'::regnamespace and p.proname ~ '^dev_'
           and p.prosrc !~ 'verdict text := app\.developer_check\(p_key\);'),
  array['dev_record_payment(text,text,integer,text,text)']);

rollback;
