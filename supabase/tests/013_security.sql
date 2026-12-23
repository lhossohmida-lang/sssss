-- قفل صلاحيات الخادم (0026): بنية القاعدة من فهرسها نفسه، ومصفوفة الأدوار على كل جدول، ودوال الزائر، والتخزين.
--
-- قائم بنفسه: بياناته كلها بالبادئة z- (لا يعتمد إلا على test.login وtest.logout وأخواتها من 002_rls.sql)، وكل ما
-- فيه داخل معاملة تُلغى في آخره.
--
-- جدول جديد أو دالة أو عرض جديد يُفشل هذا الملف حتى يُذكر هنا بما يُتوقع منه: هذا هو المقصود.
begin;

-- ===========================================================================
-- A1. البنية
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

-- كل جدول عام خلف قواعده، ومعها شرط الحساب النشط.
select test.same_list('جداول بلا RLS',
  array(select relname::text from pg_class
         where relnamespace = 'public'::regnamespace and relkind in ('r', 'p')
           and not relrowsecurity),
  '{}');
select test.same_list('جداول بلا شرط الحساب النشط',
  array(select c.relname::text from pg_class c
         where c.relnamespace = 'public'::regnamespace and c.relkind in ('r', 'p')
           and not exists (
             select 1 from pg_policy p
              where p.polrelid = c.oid and p.polname = 'p_active'
                and not p.polpermissive and p.polcmd = '*')),
  array['push_installations', 'user_accounts']);
select test.same_list('قواعد مفتوحة لغير authenticated',
  array(select c.relname || '.' || p.polname from pg_policy p join pg_class c on c.oid = p.polrelid
         where c.relnamespace = 'public'::regnamespace
           and p.polroles <> array['authenticated'::regrole::oid]),
  '{}');

-- الزائر: لا جدول ولا عرض ولا تسلسل.
select test.same_list('ما يبلغه الزائر من الجداول والعروض',
  array(select c.relname::text from pg_class c
         where c.relnamespace in ('public'::regnamespace, 'app'::regnamespace)
           and c.relkind in ('r', 'p', 'v', 'm', 'f')
           and has_table_privilege('anon', c.oid,
             'select, insert, update, delete, truncate, references, trigger')),
  '{}');
select test.same_list('ما يبلغه الزائر من التسلسلات',
  array(select c.relname::text from pg_class c
         where c.relnamespace = 'public'::regnamespace
           and case when c.relkind = 'S'
             then has_sequence_privilege('anon', c.oid, 'usage, select, update') end),
  '{}');

-- الحساب المسجَّل: لا حذف فعلياً ولا تفريغ، والعروض للقراءة، ومخطط app مغلق بجداوله.
select test.same_list('حذف أو تفريغ ممنوح للحسابات',
  array(select c.relname::text from pg_class c
         where c.relnamespace = 'public'::regnamespace and c.relkind in ('r', 'p')
           and has_table_privilege('authenticated', c.oid,
             'delete, truncate, references, trigger')),
  array['push_installations']);
do $$
begin
  if has_table_privilege('authenticated', 'public.push_installations',
                         'truncate, references, trigger') then
    raise exception 'تسجيل الأجهزة: الحذف وحده';
  end if;
end
$$;
select test.same_list('عروض تُكتب',
  array(select c.relname::text from pg_class c
         where c.relnamespace = 'public'::regnamespace and c.relkind in ('v', 'm')
           and has_table_privilege('authenticated', c.oid,
             'insert, update, delete, truncate, references, trigger')),
  '{}');
select test.same_list('كتابة أعمدة ممنوحة على حدة',
  array(select distinct c.relname::text from pg_class c
          join pg_attribute a on a.attrelid = c.oid and a.attacl is not null
         where c.relnamespace in ('public'::regnamespace, 'app'::regnamespace)),
  '{}');
select test.same_list('جداول app المفتوحة',
  array(select c.relname::text from pg_class c
         where c.relnamespace = 'app'::regnamespace and c.relkind in ('r', 'p', 'v', 'm')
           and (not c.relrowsecurity or has_table_privilege('authenticated', c.oid,
             'select, insert, update, delete, truncate, references, trigger'))),
  '{}');
select test.same_list('تعديل التسلسلات',
  array(select c.relname::text from pg_class c
         where c.relnamespace = 'public'::regnamespace
           and case when c.relkind = 'S'
             then has_sequence_privilege('authenticated', c.oid, 'update') end),
  '{}');

-- النسخ الاحتياطية وسواها من المخططات لا يدخلها أحد، ولا يُنشئ أحد شيئاً.
select test.same_list('مخططات يدخلها حساب أو زائر',
  array(select n.nspname::text from pg_namespace n
         where n.nspname !~ '^pg_' and n.nspname <> 'information_schema'
           and (has_schema_privilege('authenticated', n.oid, 'usage')
             or has_schema_privilege('anon', n.oid, 'usage'))),
  array['app', 'auth', 'public', 'test']);
select test.same_list('مخططات يُنشأ فيها',
  array(select n.nspname::text from pg_namespace n
         where has_schema_privilege('authenticated', n.oid, 'create')
            or has_schema_privilege('anon', n.oid, 'create')),
  '{}');
do $$
begin
  if has_schema_privilege('anon', 'app', 'usage') then
    raise exception 'الزائر لا يدخل مخطط app';
  end if;
end
$$;

-- الامتيازات الافتراضية: ما يُنشأ لاحقاً في public مغلق حتى يُمنح.
select test.same_list('امتيازات افتراضية للزائر أو الحسابات',
  array(select d.defaclobjtype::text || ':' || a.grantee::regrole::text
          from pg_default_acl d, aclexplode(d.defaclacl) a
         where d.defaclnamespace = 'public'::regnamespace
           and a.grantee in ('anon'::regrole, 'authenticated'::regrole)),
  '{}');

-- كل دالة بصلاحية مالكها لها مسار بحث مثبَّت: فارغ، أو ينتهي بالمخطط المؤقت.
select test.same_list('دوال بصلاحية مالكها دون مسار بحث مثبَّت',
  array(select p.oid::regprocedure::text from pg_proc p
         where p.pronamespace in ('public'::regnamespace, 'app'::regnamespace)
           and p.prosecdef
           and not exists (
             select 1 from unnest(coalesce(p.proconfig, '{}')) c
              where c in ('search_path=""', 'search_path=public, pg_temp'))),
  '{}');

-- دوال public بأسمائها ومعاملاتها، ولماذا هي مفتوحة:
--   public_catalog: المواد وأسعارها ومواعيد الأفواج ونشاطات المدير، بلا أسماء.
--   submit_visit_request: طلب تسجيل من زائر، محدود العدد.
--   request_password_recovery: من نسي كلمة سره (لا جلسة له)، محدودة العدد.
--   complete_password_recovery: يستدعيها المطوّر من واجهته بالرمز.
select test.same_list('دوال الزائر',
  array(select p.oid::regprocedure::text from pg_proc p
         where p.pronamespace = 'public'::regnamespace
           and has_function_privilege('anon', p.oid, 'execute')),
  array['complete_password_recovery(uuid,text,text)',
        'public_catalog()',
        'request_password_recovery(text,text,text)',
        'submit_visit_request(text,text,text,text)']);
--   school_epoch: دورة المدرسة قبل كل مزامنة. login_by_name_ready: هل يدعم الخادم الدخول بالاسم.
--   register_event_hold وcancel_event_hold وevent_seats_left: التسجيل المؤقت في الفعاليات.
select test.same_list('دوال الحسابات',
  array(select p.oid::regprocedure::text from pg_proc p
         where p.pronamespace = 'public'::regnamespace
           and has_function_privilege('authenticated', p.oid, 'execute')),
  array['cancel_event_hold(text,text)',
        'complete_password_recovery(uuid,text,text)',
        'event_seats_left(text[])',
        'login_by_name_ready()',
        'public_catalog()',
        'register_event_hold(text,text,text)',
        'request_password_recovery(text,text,text)',
        'school_epoch()',
        'submit_visit_request(text,text,text,text)']);
-- وما بقي في public لا يستدعيه إلا مفتاح الخادم السرّي أو المشغّلات.
select test.same_list('دوال مغلقة',
  array(select p.oid::regprocedure::text from pg_proc p
         where p.pronamespace = 'public'::regnamespace
           and not has_function_privilege('authenticated', p.oid, 'execute')),
  array['reset_school_data(text,text)', 'set_push_config(text,text)', 'sync_stamp()']);

-- دوال app الداخلية التي لا تُمنح لأحد.
select test.same_list('دوال app المغلقة',
  array(select p.oid::regprocedure::text from pg_proc p
         where p.oid in (
             to_regprocedure('app.apply_storage_rules()'),
             to_regprocedure('app.count_recovery_attempt(text)'),
             to_regprocedure('app.client_key()'),
             to_regprocedure('app.recovery_name(text)'),
             to_regprocedure('app.recovery_phone(text)'))
           and not has_function_privilege('authenticated', p.oid, 'execute')),
  array['app.apply_storage_rules()', 'app.client_key()', 'app.count_recovery_attempt(text)',
        'app.recovery_name(text)', 'app.recovery_phone(text)']);

-- العروض: كلها بصلاحية مالكها (تحجب أعمدة)، بأعمدتها الظاهرة، ومعها حاجز التصفية.
select test.same_list('العروض وأعمدتها',
  array(select c.relname || ': ' || string_agg(a.attname, ',' order by a.attnum)
          from pg_class c join pg_attribute a on a.attrelid = c.oid and a.attnum > 0
         where c.relnamespace = 'public'::regnamespace and c.relkind in ('v', 'm')
         group by c.relname),
  array[
    'chat_user_accounts: id,created_at,updated_at,deleted_at,synced_at,email,role,entity_id,'
      'display_name,must_change_password',
    'group_cards: id,created_at,updated_at,deleted_at,number,subject_id,teacher_id,room_id,'
      'sessions_per_cycle,current_cycle_number,rate_per_student,archived_at,synced_at',
    'teacher_cards: id,created_at,updated_at,deleted_at,name,phone,email,photo_url,'
      'photo_local_path,rate_per_student,qr_code,auth_user_id,synced_at']);
select test.same_list('عروض بلا حاجز تصفية',
  array(select c.relname::text from pg_class c
         where c.relnamespace = 'public'::regnamespace and c.relkind = 'v'
           and not coalesce(c.reloptions @> array['security_barrier=true'], false)),
  '{}');

-- كل جدول مزامَن يثبّت معرّفه.
select test.same_list('جداول بلا تثبيت المعرّف',
  array(select c.relname::text from pg_class c
          join pg_attribute a on a.attrelid = c.oid and a.attname = 'id'
         where c.relnamespace = 'public'::regnamespace and c.relkind = 'r'
           and not exists (select 1 from pg_trigger g
                            where g.tgrelid = c.oid and g.tgname = 'trg_keep_id')),
  '{}');

rollback;
