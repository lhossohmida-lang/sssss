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
--   set_directory_login (0029): للمفتاح السرّي وحده (018_unified_login.sql).
--   login_sms_text (0028): نص رسالة دخول لحساب هاتف الإرسال وحده (017_login_credentials.sql).
--   register_event_hold وcancel_event_hold وevent_seats_left: التسجيل المؤقت في الفعاليات.
select test.same_list('دوال الحسابات',
  array(select p.oid::regprocedure::text from pg_proc p
         where p.pronamespace = 'public'::regnamespace
           and has_function_privilege('authenticated', p.oid, 'execute')),
  array['cancel_event_hold(text,text)',
        'complete_password_recovery(uuid,text,text)',
        'event_seats_left(text[])',
        'login_by_name_ready()',
        'login_sms_text(text)',
        'public_catalog()',
        'register_event_hold(text,text,text)',
        'request_password_recovery(text,text,text)',
        'school_epoch()',
        'submit_visit_request(text,text,text,text)']);
-- وما بقي في public لا يستدعيه إلا مفتاح الخادم السرّي أو المشغّلات (server_*: عدّادات دوال الخادم وسجل الأمان).
select test.same_list('دوال مغلقة',
  array(select p.oid::regprocedure::text from pg_proc p
         where p.pronamespace = 'public'::regnamespace
           and not has_function_privilege('authenticated', p.oid, 'execute')),
  array['reset_school_data(text,text)', 'server_count(text,integer,integer)',
        'server_security_event(text,text,jsonb)', 'set_directory_login(text,text)', 'set_push_config(text,text)',
        'sync_stamp()']);

-- دوال app الداخلية التي لا تُمنح لأحد.
select test.same_list('دوال app المغلقة',
  array(select p.oid::regprocedure::text from pg_proc p
         where p.oid in (
             to_regprocedure('app.apply_storage_rules()'),
             to_regprocedure('app.count_recovery_attempt(text)'),
             to_regprocedure('app.client_key()'),
             to_regprocedure('app.recovery_name(text)'),
             to_regprocedure('app.recovery_phone(text)'),
             to_regprocedure('app.security_alert_text(text,text)'),
             to_regprocedure('app.security_event(text,text,jsonb)'),
             to_regprocedure('app.spend_write_budget()'),
             to_regprocedure('app.apply_upload_limit()'))
           and not has_function_privilege('authenticated', p.oid, 'execute')),
  array['app.apply_storage_rules()', 'app.client_key()', 'app.count_recovery_attempt(text)',
        'app.recovery_name(text)', 'app.recovery_phone(text)', 'app.security_alert_text(text,text)',
        'app.security_event(text,text,jsonb)', 'app.spend_write_budget()', 'app.apply_upload_limit()']);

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

-- كل جدول مزامَن له حدّ كتابة على الوليّ والأستاذ، إضافةً وتعديلاً.
select test.same_list('جداول بلا حدّ كتابة',
  array(select c.relname::text from pg_class c
         where c.relnamespace = 'public'::regnamespace and c.relkind = 'r'
           and (select count(*) from pg_trigger g
                 where g.tgrelid = c.oid and g.tgname in ('trg_budget_insert', 'trg_budget_update')) <> 2),
  array['push_installations']);

-- ===========================================================================
-- A2. مصفوفة الأدوار
-- ===========================================================================
--
-- لكل جدول صفّان محفوظان وصفّان جديدان: own (يخص الأستاذ z-t1 والوليّ z-p1 أو الحساب نفسه) وother (يخص z-t2 وz-p2
-- أو حساباً آخر). في الأجسام: @me معرّف الحساب، @ent صاحبه، @role دوره، @peer وَ@peerrole من يراسله، و@sat و@sun آخر
-- سبت وآخر أحد (حصة جديدة من أستاذ لا تكون قديمة).

create table test.fx (
  tbl text, who text, kind text, body jsonb,
  primary key (tbl, who, kind)
);

-- يكمل الأعمدة الإلزامية التي لم تُذكر بقيمة محايدة.
create function test.fill(p_tbl text, p_body jsonb) returns jsonb
language sql stable as $$
  select coalesce(jsonb_object_agg(a.attname, case
           when a.atttypid = 'boolean'::regtype then 'false'::jsonb
           when a.atttypid in ('bigint'::regtype, 'double precision'::regtype) then '1'::jsonb
           else '"x"'::jsonb end), '{}'::jsonb) || p_body
    from pg_attribute a
   where a.attrelid = format('public.%I', p_tbl)::regclass and a.attnum > 0
     and not a.attisdropped and a.attnotnull and not a.atthasdef
$$;

-- ما يرسله التطبيق في كل كتابة: الصف كاملاً «إضافة أو تحديث»، ولو كان الصف محفوظاً.
create function test.push(p_tbl text, p_row jsonb) returns text
language sql stable as $$
  select format('insert into public.%1$I (%2$s) select %2$s from jsonb_populate_record(null::public.%1$I, %3$L::jsonb) '
                'on conflict (%4$s) do update set %5$s',
                p_tbl, string_agg(quote_ident(k), ', '), test.fill(p_tbl, p_row),
                (select string_agg(quote_ident(a.attname), ', ') from pg_index i
                   join pg_attribute a on a.attrelid = i.indrelid and a.attnum = any(i.indkey)
                  where i.indrelid = format('public.%I', p_tbl)::regclass and i.indisprimary),
                string_agg(format('%1$I = excluded.%1$I', k), ', '))
    from jsonb_object_keys(test.fill(p_tbl, p_row)) k
$$;

create function test.fx_add(p_tbl text, p_own jsonb, p_other jsonb, n_own jsonb, n_other jsonb)
returns void language sql as $$
  insert into test.fx values
    (p_tbl, 'own', 'row', test.fill(p_tbl, p_own)),
    (p_tbl, 'other', 'row', test.fill(p_tbl, p_other)),
    (p_tbl, 'own', 'new', test.fill(p_tbl, n_own)),
    (p_tbl, 'other', 'new', test.fill(p_tbl, n_other))
$$;

-- أشخاص الاختبار وسياقه (ليست من صفوف المصفوفة).
insert into subjects (id, created_at, updated_at, name, monthly_price)
values ('z-sub', 1, 1, 'مادة', 1000), ('z-sub2', 1, 1, 'مادة أخرى', 1000);
insert into teachers (id, created_at, updated_at, name, phone, email, rate_per_student, qr_code)
values ('z-t1', 1, 1, 'أستاذ أول', '0770900001', 'z-t1@school.local', 1000, 'T-Z1'),
       ('z-t2', 1, 1, 'أستاذ ثان', '0770900002', 'z-t2@school.local', 1000, 'T-Z2');
insert into parents (id, created_at, updated_at, phone, email, name)
values ('z-p1', 1, 1, '0550900001', 'z-p1@school.local', 'وليّ أول'),
       ('z-p2', 1, 1, '0550900002', 'z-p2@school.local', 'وليّ ثان');
insert into workers (id, created_at, updated_at, name, phone, email, qr_code,
                     expected_start_minutes, expected_end_minutes, full_day_wage, half_day_wage,
                     weekly_schedule, permissions)
values ('z-w1', 1, 1, 'عامل', '0660900001', 'z-w1@school.local', 'W-Z1', 0, 0, 0, 0, '{}', '{}'),
       ('z-w2', 1, 1, 'عامل آخر', '0660900002', 'z-w2@school.local', 'W-Z2', 0, 0, 0, 0, '{}', '{}'),
       ('z-w3', 1, 1, 'عامل كامل الصلاحيات', '0660900003', 'z-w3@school.local', 'W-Z3', 0, 0, 0, 0, '{}',
        '{"students":["view","add","edit","delete"],"payments":["view","add","edit","delete"]}');
insert into transport_lines (id, created_at, updated_at, name, driver_name, driver_phone, bus_number)
values ('z-tl1', 1, 1, 'خط 1', '', '', ''), ('z-tl2', 1, 1, 'خط 2', '', '', '');
insert into students (id, created_at, updated_at, first_name, last_name, parent_phone,
                      uses_transport, transport_price, transport_line_id, qr_code, parent_account_id)
values ('z-s1', 1, 1, 'ابن', 'أول', '0550900001', true, 0, 'z-tl1', 'S-Z1', 'z-p1'),
       ('z-s2', 1, 1, 'ابن', 'ثان', '0550900002', true, 0, 'z-tl2', 'S-Z2', 'z-p2'),
       ('z-s1n', 1, 1, 'أخ', 'أول', '0550900001', false, 0, null, 'S-Z1N', 'z-p1'),
       ('z-s2n', 1, 1, 'أخ', 'ثان', '0550900002', false, 0, null, 'S-Z2N', 'z-p2');
insert into groups (id, created_at, updated_at, number, subject_id, teacher_id, sessions_per_cycle,
                    current_cycle_number)
values ('z-g1', 1, 1, 901, 'z-sub', 'z-t1', 8, 1), ('z-g2', 1, 1, 902, 'z-sub', 'z-t2', 8, 1);
insert into group_slots (id, created_at, updated_at, group_id, weekday, start_minutes, end_minutes)
values ('z-sl1', 1, 1, 'z-g1', 6, 600, 690), ('z-sl2', 1, 1, 'z-g2', 6, 600, 690);
insert into group_students (id, created_at, updated_at, group_id, student_id, joined_at,
                            joined_at_cycle_number, joined_at_session_number, monthly_price,
                            discount_type, discount_value)
values ('z-gs1', 1, 1, 'z-g1', 'z-s1', 1, 1, 1, 1000, 'none', 0),
       ('z-gs2', 1, 1, 'z-g2', 'z-s2', 1, 1, 1, 1000, 'none', 0),
       ('z-gs1n', 1, 1, 'z-g1', 'z-s1n', 1, 1, 1, 1000, 'none', 0),
       ('z-gs2n', 1, 1, 'z-g2', 'z-s2n', 1, 1, 1, 1000, 'none', 0);
insert into school_classes (id, created_at, updated_at, level_id, name, sort_order, monthly_fee,
                            fee_schedule, academic_year)
values ('z-c1', 1, 1, 'z-lv', 'قسم 1', 0, 0, 'monthly', '2026-2027'),
       ('z-c2', 1, 1, 'z-lv', 'قسم 2', 0, 0, 'monthly', '2026-2027');
insert into class_periods (id, created_at, updated_at, class_id, weekday, start_minutes, end_minutes,
                           subject_id, teacher_id)
values ('z-pe1', 1, 1, 'z-c1', 7, 480, 540, 'z-sub', 'z-t1'),
       ('z-pe2', 1, 1, 'z-c2', 7, 480, 540, 'z-sub', 'z-t2');
insert into class_students (id, created_at, updated_at, class_id, student_id, joined_at)
values ('z-ck1', 1, 1, 'z-c1', 'z-s1', 1), ('z-ck2', 1, 1, 'z-c2', 'z-s2', 1),
       ('z-ck1n', 1, 1, 'z-c1', 'z-s1n', 1), ('z-ck2n', 1, 1, 'z-c2', 'z-s2n', 1);
insert into user_accounts (id, created_at, updated_at, deleted_at, email, role, entity_id,
                           display_name, must_change_password)
values ('z-acc-owner', 1, 1, null, 'z-owner@school.local', 'owner', null, 'المدير', false),
       ('z-acc-w1', 1, 1, null, 'z-w1@school.local', 'worker', 'z-w1', 'عامل', false),
       ('z-acc-off', 1, 1, 5, 'z-w3@school.local', 'worker', 'z-w3', 'عامل معطَّل', false),
       ('z-acc-t1', 1, 1, null, 'z-t1@school.local', 'teacher', 'z-t1', 'أستاذ أول', false),
       ('z-acc-t2', 1, 1, null, 'z-t2@school.local', 'teacher', 'z-t2', 'أستاذ ثان', false),
       ('z-acc-p1', 1, 1, null, 'z-p1@school.local', 'parent', 'z-p1', 'وليّ أول', false),
       ('z-acc-p2', 1, 1, null, 'z-p2@school.local', 'parent', 'z-p2', 'وليّ ثان', false),
       ('z-acc-x', 1, 1, null, 'z-x@school.local', 'parent', 'z-px', 'حساب آخر', false);

-- الصفوف التي أُدرجت أعلاه تدخل المصفوفة كما هي؛ وبقية الصفوف تُدرج من test.fx.
select test.fx_add('settings', '{"key":"z-own"}', '{"key":"z-other"}', '{"key":"z-new1"}', '{"key":"z-new2"}');
select test.fx_add('sms_templates', '{"key":"z-own"}', '{"key":"z-other"}', '{"key":"z-new1"}', '{"key":"z-new2"}');
select test.fx_add(t, '{"id":"z-own"}', '{"id":"z-other"}', '{"id":"z-new1"}', '{"id":"z-new2"}')
  from unnest(array['levels', 'rooms', 'waiting_lists', 'expense_categories', 'expenses', 'contacts',
                    'activities', 'staff_debts', 'event_expenses']) t;
select test.fx_add('subjects', '{"id":"z-sub"}', '{"id":"z-sub2"}', '{"id":"z-new1"}', '{"id":"z-new2"}');
select test.fx_add('school_events',
  '{"id":"z-own","published":true}', '{"id":"z-other","published":true}', '{"id":"z-new1"}', '{"id":"z-new2"}');
select test.fx_add('transport_lines', '{"id":"z-tl1"}', '{"id":"z-tl2"}', '{"id":"z-new1"}', '{"id":"z-new2"}');
select test.fx_add('teacher_subjects',
  '{"teacher_id":"z-t1","subject_id":"z-sub"}', '{"teacher_id":"z-t2","subject_id":"z-sub"}',
  '{"teacher_id":"z-t1","subject_id":"z-sub2"}', '{"teacher_id":"z-t2","subject_id":"z-sub2"}');
select test.fx_add('students', '{"id":"z-s1"}', '{"id":"z-s2"}',
  '{"id":"z-new1","qr_code":"S-ZN1","parent_account_id":"z-p1"}', '{"id":"z-new2","qr_code":"S-ZN2"}');
select test.fx_add('parents', '{"id":"z-p1"}', '{"id":"z-p2"}', '{"id":"z-new1"}', '{"id":"z-new2"}');
select test.fx_add('teachers', '{"id":"z-t1"}', '{"id":"z-t2"}',
  '{"id":"z-new1","qr_code":"T-ZN1"}', '{"id":"z-new2","qr_code":"T-ZN2"}');
select test.fx_add('workers', '{"id":"z-w1"}', '{"id":"z-w2"}',
  '{"id":"z-new1","qr_code":"W-ZN1","permissions":"{}"}', '{"id":"z-new2","qr_code":"W-ZN2","permissions":"{}"}');
select test.fx_add('user_accounts', '{"id":"@me"}', '{"id":"z-acc-x"}',
  '{"id":"z-new1","email":"z-n1@school.local","role":"parent","entity_id":"z-p1"}',
  '{"id":"z-new2","email":"z-n2@school.local","role":"teacher","entity_id":"z-t1"}');
select test.fx_add('groups', '{"id":"z-g1"}', '{"id":"z-g2"}',
  '{"id":"z-new1","teacher_id":"z-t1"}', '{"id":"z-new2","teacher_id":"z-t2"}');
select test.fx_add('group_slots', '{"id":"z-sl1"}', '{"id":"z-sl2"}',
  '{"id":"z-new1","group_id":"z-g1"}', '{"id":"z-new2","group_id":"z-g2"}');
select test.fx_add('group_students', '{"id":"z-gs1"}', '{"id":"z-gs2"}',
  '{"id":"z-new1","group_id":"z-g1","student_id":"z-s2"}', '{"id":"z-new2","group_id":"z-g2","student_id":"z-s1"}');
select test.fx_add('waiting_entries',
  '{"id":"z-own","waiting_list_id":"z-own","student_id":"z-s1"}',
  '{"id":"z-other","waiting_list_id":"z-own","student_id":"z-s2"}',
  '{"id":"z-new1","waiting_list_id":"z-other","student_id":"z-s1"}',
  '{"id":"z-new2","waiting_list_id":"z-other","student_id":"z-s2"}');
-- 2026-11-14 يوم سبت.
select test.fx_add('sessions',
  '{"id":"z-se1","group_id":"z-g1","date":"2026-11-14","start_minutes":600,"end_minutes":690,"status":"normal"}',
  '{"id":"z-se2","group_id":"z-g2","date":"2026-11-14","start_minutes":600,"end_minutes":690,"status":"normal"}',
  '{"id":"z-new1","group_id":"z-g1","date":"@sat","start_minutes":600,"end_minutes":690,"status":"normal"}',
  '{"id":"z-new2","group_id":"z-g2","date":"@sat","start_minutes":600,"end_minutes":690,"status":"normal"}');
select test.fx_add('attendance',
  '{"id":"z-at1","session_id":"z-se1","student_id":"z-s1","status":"present"}',
  '{"id":"z-at2","session_id":"z-se2","student_id":"z-s2","status":"present"}',
  '{"id":"z-new1","session_id":"z-se1","student_id":"z-s1n","status":"absent"}',
  '{"id":"z-new2","session_id":"z-se2","student_id":"z-s2n","status":"absent"}');
select test.fx_add('teacher_attendance',
  '{"id":"z-own","teacher_id":"z-t1"}', '{"id":"z-other","teacher_id":"z-t2"}',
  '{"id":"z-new1","teacher_id":"z-t1"}', '{"id":"z-new2","teacher_id":"z-t2"}');
select test.fx_add('worker_attendance',
  '{"id":"z-own","worker_id":"z-w1","date":"2026-11-14"}', '{"id":"z-other","worker_id":"z-w2","date":"2026-11-14"}',
  '{"id":"z-new1","worker_id":"z-w1","date":"2026-11-15"}', '{"id":"z-new2","worker_id":"z-w2","date":"2026-11-15"}');
select test.fx_add('session_requests',
  '{"id":"z-own","teacher_id":"z-t1","group_id":"z-g1","session_id":"z-se1","status":"pending"}',
  '{"id":"z-other","teacher_id":"z-t2","group_id":"z-g2","session_id":"z-se2","status":"pending"}',
  '{"id":"z-new1","teacher_id":"z-t1","group_id":"z-g1","session_id":"z-se1","status":"pending"}',
  '{"id":"z-new2","teacher_id":"z-t1","group_id":"z-g1","session_id":"z-se2","status":"pending"}');
select test.fx_add('payments',
  '{"id":"z-own","student_id":"z-s1","receipt_number":"Z-1"}', '{"id":"z-other","student_id":"z-s2","receipt_number":"Z-2"}',
  '{"id":"z-new1","student_id":"z-s1","received_by":"@me","receipt_number":"Z-3"}',
  '{"id":"z-new2","student_id":"z-s1","received_by":"z-acc-x","receipt_number":"Z-4"}');
select test.fx_add('student_credits',
  '{"id":"z-own","student_id":"z-s1"}', '{"id":"z-other","student_id":"z-s2"}',
  '{"id":"z-new1","student_id":"z-s1"}', '{"id":"z-new2","student_id":"z-s2"}');
select test.fx_add('registration_fees',
  '{"id":"z-own","student_id":"z-s1"}', '{"id":"z-other","student_id":"z-s2"}',
  '{"id":"z-new1","student_id":"z-s1n"}', '{"id":"z-new2","student_id":"z-s2n"}');
select test.fx_add(t,
  '{"id":"z-own","teacher_id":"z-t1","group_id":"z-g1"}', '{"id":"z-other","teacher_id":"z-t2","group_id":"z-g2"}',
  '{"id":"z-new1","teacher_id":"z-t1","group_id":"z-g1"}', '{"id":"z-new2","teacher_id":"z-t2","group_id":"z-g2"}')
  from unnest(array['teacher_payouts', 'teacher_payments']) t;
select test.fx_add('sms_queue',
  '{"id":"z-own","created_by":"@me","kind":"broadcast"}', '{"id":"z-other","created_by":"z-acc-x","kind":"broadcast"}',
  '{"id":"z-new1","created_by":"@me","kind":"broadcast"}', '{"id":"z-new2","created_by":"z-acc-x","kind":"broadcast"}');
select test.fx_add('chat_rooms',
  '{"id":"z-own","type":"private","created_by":"@me"}', '{"id":"z-other","type":"private","created_by":"z-acc-x"}',
  '{"id":"z-new1","type":"private","created_by":"@me"}', '{"id":"z-new2","type":"private","created_by":"z-acc-x"}');
select test.fx_add('chat_members',
  '{"id":"z-own","room_id":"z-own","user_id":"@me","user_role":"@role"}',
  '{"id":"z-other","room_id":"z-other","user_id":"z-acc-x","user_role":"parent"}',
  '{"id":"z-new1","room_id":"z-own","user_id":"@peer","user_role":"@peerrole"}',
  '{"id":"z-new2","room_id":"z-other","user_id":"@me","user_role":"@role"}');
select test.fx_add('chat_messages',
  '{"id":"z-own","room_id":"z-own","sender_id":"@me","sender_role":"@role"}',
  '{"id":"z-other","room_id":"z-other","sender_id":"z-acc-x","sender_role":"parent"}',
  '{"id":"z-new1","room_id":"z-own","sender_id":"@me","sender_role":"@role"}',
  '{"id":"z-new2","room_id":"z-other","sender_id":"@me","sender_role":"@role"}');
select test.fx_add('grades',
  '{"id":"z-own","group_id":"z-g1","student_id":"z-s1","max_score":20}', '{"id":"z-other","group_id":"z-g2","student_id":"z-s2","max_score":20}',
  '{"id":"z-new1","group_id":"z-g1","student_id":"z-s1","max_score":20}', '{"id":"z-new2","group_id":"z-g2","student_id":"z-s2","max_score":20}');
select test.fx_add('group_files',
  '{"id":"z-own","group_id":"z-g1"}', '{"id":"z-other","group_id":"z-g2"}',
  '{"id":"z-new1","group_id":"z-g1"}', '{"id":"z-new2","group_id":"z-g2"}');
-- new: إلى صاحب المدرسة، ثم إلى حساب آخر.
select test.fx_add('notifications',
  '{"id":"z-own","user_id":"@me","sender_id":"z-acc-x"}', '{"id":"z-other","user_id":"z-acc-x","sender_id":"z-acc-p2"}',
  '{"id":"z-new1","user_id":"z-acc-owner","sender_id":"@me"}', '{"id":"z-new2","user_id":"z-acc-x","sender_id":"@me"}');
select test.fx_add('audit_log',
  '{"id":"z-own","user_id":"@me"}', '{"id":"z-other","user_id":"z-acc-x"}',
  '{"id":"z-new1","user_id":"@me"}', '{"id":"z-new2","user_id":"z-acc-x"}');
select test.fx_add('push_installations',
  '{"installation_id":"z-install-own","user_id":"@me","platform":"android"}',
  '{"installation_id":"z-install-other","user_id":"z-acc-x","platform":"android"}',
  '{"installation_id":"z-install-new1","user_id":"@me","platform":"android"}',
  '{"installation_id":"z-install-new2","user_id":"z-acc-x","platform":"android"}');
select test.fx_add('session_guests',
  '{"id":"z-own","session_id":"z-se1","student_id":"z-s1"}', '{"id":"z-other","session_id":"z-se2","student_id":"z-s2"}',
  '{"id":"z-new1","session_id":"z-se1","student_id":"z-s2n"}', '{"id":"z-new2","session_id":"z-se2","student_id":"z-s1n"}');
select test.fx_add('deleted_records',
  '{"id":"z-own","entity":"attendance","target_id":"z-gone1"}', '{"id":"z-other","entity":"attendance","target_id":"z-gone2"}',
  '{"id":"z-new1","entity":"attendance","target_id":"z-at1"}', '{"id":"z-new2","entity":"attendance","target_id":"z-at2"}');
select test.fx_add('guardian_students',
  '{"id":"z-own","guardian_id":"z-p1","student_id":"z-s1"}', '{"id":"z-other","guardian_id":"z-p2","student_id":"z-s2"}',
  '{"id":"z-new1","guardian_id":"z-p1","student_id":"z-s2"}', '{"id":"z-new2","guardian_id":"z-p2","student_id":"z-s1"}');
select test.fx_add('join_requests',
  '{"id":"z-own","source":"parent","parent_id":"z-p1","student_id":"z-s1","subject_id":"z-sub","status":"pending"}',
  '{"id":"z-other","source":"parent","parent_id":"z-p2","student_id":"z-s2","subject_id":"z-sub","status":"pending"}',
  '{"id":"z-new1","source":"parent","parent_id":"z-p1","student_id":"z-s1","subject_id":"z-sub2","status":"pending"}',
  '{"id":"z-new2","source":"parent","parent_id":"z-p1","student_id":"z-s2","subject_id":"z-sub2","status":"pending"}');
select test.fx_add('school_classes', '{"id":"z-c1"}', '{"id":"z-c2"}', '{"id":"z-new1"}', '{"id":"z-new2"}');
select test.fx_add('class_periods', '{"id":"z-pe1"}', '{"id":"z-pe2"}',
  '{"id":"z-new1","class_id":"z-c1","teacher_id":"z-t1"}', '{"id":"z-new2","class_id":"z-c2","teacher_id":"z-t2"}');
select test.fx_add('class_students', '{"id":"z-ck1"}', '{"id":"z-ck2"}',
  '{"id":"z-new1","class_id":"z-c1","student_id":"z-s2"}', '{"id":"z-new2","class_id":"z-c2","student_id":"z-s1"}');
-- 2026-11-15 يوم أحد.
select test.fx_add('class_sessions',
  '{"id":"z-cs1","period_id":"z-pe1","class_id":"z-c1","date":"2026-11-15","start_minutes":480,"end_minutes":540,"subject_id":"z-sub","teacher_id":"z-t1","status":"normal","teacher_status":"scheduled"}',
  '{"id":"z-cs2","period_id":"z-pe2","class_id":"z-c2","date":"2026-11-15","start_minutes":480,"end_minutes":540,"subject_id":"z-sub","teacher_id":"z-t2","status":"normal","teacher_status":"scheduled"}',
  '{"id":"z-new1","period_id":"z-pe1","class_id":"z-c1","date":"@sun","start_minutes":480,"end_minutes":540,"subject_id":"z-sub","teacher_id":"z-t1","status":"normal","teacher_status":"scheduled"}',
  '{"id":"z-new2","period_id":"z-pe2","class_id":"z-c2","date":"@sun","start_minutes":480,"end_minutes":540,"subject_id":"z-sub","teacher_id":"z-t2","status":"normal","teacher_status":"scheduled"}');
select test.fx_add('class_attendance',
  '{"id":"z-own","session_id":"z-cs1","student_id":"z-s1","status":"present"}',
  '{"id":"z-other","session_id":"z-cs2","student_id":"z-s2","status":"present"}',
  '{"id":"z-new1","session_id":"z-cs1","student_id":"z-s1n","status":"present"}',
  '{"id":"z-new2","session_id":"z-cs2","student_id":"z-s2n","status":"present"}');
select test.fx_add('class_fee_periods',
  '{"id":"z-own","class_id":"z-c1","student_id":"z-s1"}', '{"id":"z-other","class_id":"z-c2","student_id":"z-s2"}',
  '{"id":"z-new1","class_id":"z-c1","student_id":"z-s1"}', '{"id":"z-new2","class_id":"z-c2","student_id":"z-s2"}');
select test.fx_add('class_fee_payments',
  '{"id":"z-own","student_id":"z-s1","receipt_number":"Z-C1"}', '{"id":"z-other","student_id":"z-s2","receipt_number":"Z-C2"}',
  '{"id":"z-new1","student_id":"z-s1","receipt_number":"Z-C3"}', '{"id":"z-new2","student_id":"z-s2","receipt_number":"Z-C4"}');
select test.fx_add('teacher_pay_rules',
  '{"id":"z-own","teacher_id":"z-t1"}', '{"id":"z-other","teacher_id":"z-t2"}',
  '{"id":"z-new1","teacher_id":"z-t1"}', '{"id":"z-new2","teacher_id":"z-t2"}');
select test.fx_add('class_teacher_payments',
  '{"id":"z-own","teacher_id":"z-t1","receipt_number":"Z-P1"}', '{"id":"z-other","teacher_id":"z-t2","receipt_number":"Z-P2"}',
  '{"id":"z-new1","teacher_id":"z-t1","receipt_number":"Z-P3"}', '{"id":"z-new2","teacher_id":"z-t2","receipt_number":"Z-P4"}');
select test.fx_add('student_notes',
  '{"id":"z-own","student_id":"z-s1","teacher_id":"z-t1","kind":"praise","created_at":"@now"}',
  '{"id":"z-other","student_id":"z-s2","teacher_id":"z-t2","kind":"praise","created_at":"@now"}',
  '{"id":"z-new1","student_id":"z-s1","teacher_id":"z-t1","kind":"praise","created_at":"@now"}',
  '{"id":"z-new2","student_id":"z-s2","teacher_id":"z-t1","kind":"praise","created_at":"@now"}');
select test.fx_add('event_participants',
  '{"id":"z-own","event_id":"z-own","student_id":"z-s1","status":"pending","source":"admin"}',
  '{"id":"z-other","event_id":"z-own","student_id":"z-s2","status":"pending","source":"admin"}',
  '{"id":"z-new1","event_id":"z-other","student_id":"z-s1","status":"pending","source":"parent"}',
  '{"id":"z-new2","event_id":"z-other","student_id":"z-s2","status":"pending","source":"parent"}');
select test.fx_add('event_payments',
  '{"id":"z-own","student_id":"z-s1","receipt_number":"Z-E1"}', '{"id":"z-other","student_id":"z-s2","receipt_number":"Z-E2"}',
  '{"id":"z-new1","student_id":"z-s1","receipt_number":"Z-E3"}', '{"id":"z-new2","student_id":"z-s2","receipt_number":"Z-E4"}');

-- كل جدول عام له صفوف هنا.
select test.same_list('جداول بلا صفوف في المصفوفة',
  array(select tablename::text from pg_tables where schemaname = 'public'),
  array(select distinct tbl from test.fx));

-- شرط المفتاح الأساسي لصف.
create function test.pk_where(p_tbl text, p_body jsonb) returns text
language sql stable as $$
  select string_agg(format('%I = %L', a.attname, p_body ->> a.attname), ' and ')
    from pg_index i join pg_attribute a on a.attrelid = i.indrelid and a.attnum = any(i.indkey)
   where i.indrelid = format('public.%I', p_tbl)::regclass and i.indisprimary
$$;

-- محاولة واحدة باسم الدور الحالي، يُلغى أثرها. النتيجة: هل حدث ما طُلب فعلاً؟
-- وإضافة يقدر عليها أستاذ أو وليّ أو صاحب المدرسة يجب أن تنجح بالصيغة التي يرسلها التطبيق أيضاً.
create function test.attempt(p_op text, p_tbl text, p_where text, p_body jsonb) returns boolean
language plpgsql as $$
declare
  n int := 0;
  done boolean := false;
  cols text;
begin
  begin
    if p_op = 'sel' then
      execute format('select count(*) from public.%I where %s', p_tbl, p_where) into n;
      done := n > 0;
    elsif p_op = 'ins' then
      select string_agg(quote_ident(k), ', ') into cols from jsonb_object_keys(p_body) k;
      execute format('insert into public.%I (%s) select %s from jsonb_populate_record(null::public.%I, %L::jsonb)',
                     p_tbl, cols, cols, p_tbl, p_body);
      get diagnostics n = row_count;
      done := n > 0;
    elsif p_op = 'upd' then
      execute format('update public.%I set updated_at = 777 where %s', p_tbl, p_where);
      perform set_config('role', 'none', true);
      execute format('select count(*) from public.%I where updated_at = 777 and %s', p_tbl, p_where) into n;
      done := n > 0;
    elsif p_op = 'soft' then
      execute format('update public.%I set deleted_at = 888, updated_at = 777 where %s', p_tbl, p_where);
      perform set_config('role', 'none', true);
      execute format('select count(*) from public.%I where deleted_at = 888 and %s', p_tbl, p_where) into n;
      done := n > 0;
    else
      execute format('delete from public.%I where %s', p_tbl, p_where);
      get diagnostics n = row_count;
      done := n > 0;
    end if;
    raise exception using errcode = 'ZZ001';
  exception
    when sqlstate 'ZZ001' then null;
    when insufficient_privilege then done := false;
    when others then
      raise exception 'خطأ غير متوقع في % على %: % (%)', p_op, p_tbl, sqlerrm, sqlstate;
  end;
  if done and p_op = 'ins' then
    begin
      if app.role() <> 'worker' then
        execute test.push(p_tbl, p_body);
      end if;
      raise exception using errcode = 'ZZ001';
    exception
      when sqlstate 'ZZ001' then null;
      when insufficient_privilege then
        raise exception 'إضافة إلى % مرفوضة بصيغة التطبيق وحدها: %', p_tbl, sqlerrm;
    end;
  end if;
  return done;
end
$$;

-- يوم المدرسة (الجزائر)، وآخر يوم [p_weekday] حلّ فيه أو قبله.
create function test.today() returns date
language sql stable as $$ select (now() at time zone 'Africa/Algiers')::date $$;
create function test.last_day(p_weekday int) returns text
language sql stable as $$
  select (test.today() - (extract(isodow from test.today())::int - p_weekday + 7) % 7)::text
$$;

-- صفوف الحساب [p_acc] بعد تعويض ما يخصه.
create function test.fx_for(p_acc text) returns table (tbl text, who text, kind text, body jsonb)
language sql stable as $$
  select f.tbl, f.who, f.kind,
         replace(replace(replace(replace(replace(replace(replace(replace(f.body::text,
           '@sat', test.last_day(6)), '@sun', test.last_day(7)),
           '"@now"', (extract(epoch from now()) * 1000)::bigint::text),
           '@me', p_acc), '@role', coalesce(a.role, 'parent')),
           '@peerrole', case when a.role = 'parent' then 'teacher' else 'parent' end),
           '@peer', case when a.role = 'parent' then 'z-acc-t1' else 'z-acc-p1' end),
           '@ent', coalesce(a.entity_id, ''))::jsonb
    from test.fx f left join user_accounts a on a.id = p_acc
$$;

-- الصفوف التي لا تخص حساباً بعينه تُدرج مرة واحدة.
do $$
declare
  r record;
  cols text;
begin
  for r in select * from test.fx_for('z-acc-owner') x
            where x.kind = 'row'
              and not exists (select 1 from test.fx f
                               where f.tbl = x.tbl and f.who = x.who and f.kind = 'row'
                                 and f.body::text like '%@me%') loop
    select string_agg(quote_ident(k), ', ') into cols from jsonb_object_keys(r.body) k;
    execute format('insert into public.%I (%s) select %s from jsonb_populate_record(null::public.%I, %L::jsonb) '
                   'on conflict do nothing', r.tbl, cols, cols, r.tbl, r.body);
    execute format('select 1 from public.%I where %s', r.tbl, test.pk_where(r.tbl, r.body)) into strict cols;
  end loop;
end
$$;
-- ما مُحي من حضور فوجين مختلفين.
insert into app.purged_records (entity, target_id, snapshot)
values ('attendance', 'z-gone1', '{"session_id":"z-se1","student_id":"z-s1","status":"present"}'),
       ('attendance', 'z-gone2', '{"session_id":"z-se2","student_id":"z-s2","status":"present"}');

grant select on test.fx to authenticated, anon;
grant execute on all functions in schema test to authenticated, anon;

-- ما يقدر عليه حساب من كل محاولات المصفوفة: «جدول.عملية.صف».
-- [p_brief] لجولات العامل بصلاحية واحدة: صفوف غيره، وصف جديد يخصه (وصف لغيره حيث تختلف القاعدة بينهما).
create function test.powers(
  p_acc text, p_role text default 'authenticated', p_perms jsonb default null, p_brief boolean default false
) returns text[] language plpgsql as $$
declare
  r record;
  item jsonb;
  items jsonb[] := '{}';
  cols text;
  op text;
  result text[] := '{}';
  uid text := p_acc;
begin
  begin
    -- صلاحيات العامل لهذه الجولة وحدها.
    if p_perms is not null then
      update workers set permissions = p_perms::text where id = 'z-w1';
    end if;
    for r in select x.* from test.fx_for(p_acc) x order by x.tbl, x.who, x.kind desc loop
      if r.kind = 'row' and exists (select 1 from test.fx f where f.tbl = r.tbl and f.who = r.who
                                     and f.kind = 'row' and f.body::text like '%@me%')
         and r.tbl <> 'user_accounts'
         and (r.tbl <> 'push_installations' or exists (select 1 from user_accounts where id = p_acc)) then
        select string_agg(quote_ident(k), ', ') into cols from jsonb_object_keys(r.body) k;
        execute format('insert into public.%I (%s) select %s from jsonb_populate_record(null::public.%I, %L::jsonb)',
                       r.tbl, cols, cols, r.tbl, r.body);
      end if;
      continue when p_brief and case r.kind
        when 'row' then r.who = 'own'
        else r.who = 'other' and r.tbl not in ('payments', 'user_accounts', 'notifications', 'sms_queue', 'audit_log',
                                               'chat_rooms', 'chat_members', 'chat_messages', 'push_installations') end;
      items := items || jsonb_build_object('tbl', r.tbl, 'who', r.who, 'kind', r.kind, 'body', r.body,
        'pk', test.pk_where(r.tbl, r.body),
        'soft', exists (select 1 from pg_attribute a where a.attrelid = format('public.%I', r.tbl)::regclass
                                                       and a.attname = 'deleted_at'));
    end loop;
    perform set_config('request.jwt.claim.sub', case when p_role = 'anon' then '' else uid end, true);
    perform set_config('role', p_role, true);
    foreach item in array items loop
      foreach op in array case when item ->> 'kind' = 'new' then array['ins']
                               when p_brief then case when (item ->> 'soft')::boolean
                                 then array['sel', 'upd', 'soft'] else array['sel', 'upd'] end
                               when (item ->> 'soft')::boolean then array['sel', 'upd', 'soft', 'hard']
                               else array['sel', 'upd', 'hard'] end loop
        if test.attempt(op, item ->> 'tbl', item ->> 'pk', item -> 'body') then
          result := result || ((item ->> 'tbl') || '.' || op || '.' || (item ->> 'who'));
        elsif p_brief and op = 'sel' then
          exit; -- صف لا يراه لا يبلغه تعديل بشرط
        end if;
      end loop;
    end loop;
    raise exception using errcode = 'ZZ002';
  exception when sqlstate 'ZZ002' then null;
  end;
  return result;
end
$$;

-- «جدول: عملية عملية» ← «جدول.عملية.صف» لكل صف في p_who.
create function test.spell(p_who text, p_lines text[]) returns text[]
language sql immutable as $$
  select coalesce(array_agg(split_part(l, ': ', 1) || '.' || op || '.' || p_who), '{}')
    from unnest(p_lines) l, unnest(string_to_array(split_part(l, ': ', 2), ' ')) op
$$;

-- ---------------------------------------------------------------------------
-- الزائر، ومن له جلسة بلا حساب، والحساب المعطَّل
-- ---------------------------------------------------------------------------
select test.same_list('الزائر', test.powers('z-anon', 'anon'), '{}');
select test.same_list('جلسة بلا حساب', test.powers('z-nobody'), '{}');
-- صاحب الحساب المعطَّل (وعامله كامل الصلاحيات) يقرأ صفّه فيعرف جهازه أنه عُطّل، ويلغي تسجيل جهازه.
select test.same_list('حساب معطَّل', test.powers('z-acc-off'),
  test.spell('own', array['user_accounts: sel', 'push_installations: sel hard']));

-- ---------------------------------------------------------------------------
-- الأستاذ: أفواجه وأقسامه وتلاميذه، وما يخصه
-- ---------------------------------------------------------------------------
select test.same_list('الأستاذ', test.powers('z-acc-t1'),
  test.spell('own', array[
    'settings: sel', 'levels: sel', 'subjects: sel', 'rooms: sel', 'teacher_subjects: sel', 'deleted_records: sel ins upd soft',
    'students: sel', 'parents: sel', 'teachers: sel', 'groups: sel', 'group_slots: sel', 'group_students: sel',
    'sessions: sel ins upd', 'attendance: sel ins upd soft', 'teacher_attendance: sel',
    'session_requests: sel ins', 'teacher_payouts: sel', 'teacher_payments: sel',
    'grades: sel ins upd soft', 'group_files: sel ins upd soft', 'session_guests: sel',
    'school_classes: sel', 'class_periods: sel', 'class_students: sel', 'class_sessions: sel ins upd',
    'class_attendance: sel ins upd soft', 'teacher_pay_rules: sel', 'class_teacher_payments: sel',
    'student_notes: sel ins upd soft',
    'user_accounts: sel upd', 'notifications: sel ins upd soft', 'audit_log: sel ins', 'sms_queue: sel',
    'push_installations: sel ins upd hard',
    'chat_rooms: sel ins upd', 'chat_members: sel ins upd', 'chat_messages: sel ins upd soft'])
  || test.spell('other', array[
    'settings: sel', 'levels: sel', 'subjects: sel', 'rooms: sel', 'teacher_subjects: sel', 'deleted_records: sel']));

-- ---------------------------------------------------------------------------
-- الوليّ: أبناؤه، ولا يكتب إلا طلب تسجيل ومحادثة وعلامة القراءة
-- ---------------------------------------------------------------------------
select test.same_list('الوليّ', test.powers('z-acc-p1'),
  test.spell('own', array[
    'settings: sel', 'levels: sel', 'subjects: sel', 'rooms: sel', 'teacher_subjects: sel', 'deleted_records: sel',
    'transport_lines: sel', 'students: sel', 'parents: sel', 'group_slots: sel', 'group_students: sel',
    'waiting_entries: sel', 'sessions: sel', 'attendance: sel', 'payments: sel', 'student_credits: sel',
    'registration_fees: sel', 'grades: sel', 'group_files: sel', 'session_guests: sel', 'guardian_students: sel',
    'join_requests: sel ins', 'school_classes: sel', 'class_periods: sel', 'class_students: sel',
    'class_sessions: sel', 'class_attendance: sel', 'class_fee_periods: sel', 'class_fee_payments: sel',
    'student_notes: sel upd', 'school_events: sel', 'event_participants: sel', 'event_payments: sel',
    'user_accounts: sel upd', 'notifications: sel ins upd soft', 'audit_log: sel ins', 'sms_queue: sel',
    'push_installations: sel ins upd hard',
    'chat_rooms: sel ins upd', 'chat_members: sel ins upd', 'chat_messages: sel ins upd soft'])
  || test.spell('other', array[
    'settings: sel', 'levels: sel', 'subjects: sel', 'rooms: sel', 'teacher_subjects: sel', 'deleted_records: sel',
    'school_events: sel']));

-- ---------------------------------------------------------------------------
-- العمال: بلا صلاحية، وبكل صلاحية وحدها؛ ثم صاحب المدرسة
-- ---------------------------------------------------------------------------

-- الصلاحيات (كما في permissions.dart) التي تسمح بكل عملية على كل جدول. «*» كل عامل، و«owner» صاحب المدرسة وحده.
create table test.grants (tbl text, op text, who text, perms text[]);
create function test.grant_staff(p_tbls text[], p_module text) returns void language sql as $$
  insert into test.grants
    select t, x.op, null, array[p_module || '.' || x.act]
      from unnest(p_tbls) t,
           (values ('sel', 'view'), ('ins', 'add'), ('upd', 'edit'), ('soft', 'delete')) x(op, act)
$$;
select test.grant_staff(array['settings', 'levels'], 'settings');
select test.grant_staff(array['subjects'], 'subjects');
select test.grant_staff(array['rooms'], 'rooms');
select test.grant_staff(array['teachers', 'teacher_subjects'], 'teachers');
select test.grant_staff(array['transport_lines'], 'transport');
select test.grant_staff(array['students', 'parents', 'contacts', 'student_notes'], 'students');
select test.grant_staff(array['groups', 'group_slots', 'group_students'], 'groups');
select test.grant_staff(array['waiting_lists', 'waiting_entries'], 'waiting');
select test.grant_staff(array['teacher_payouts', 'teacher_payments', 'teacher_pay_rules', 'class_teacher_payments'], 'payouts');
select test.grant_staff(array['expense_categories', 'expenses'], 'expenses');
select test.grant_staff(array['sms_templates'], 'sms');
delete from test.grants where tbl = 'sms_templates' and op = 'soft'; -- لا عمود حذف فيه
select test.grant_staff(array['school_classes', 'class_periods', 'class_students', 'class_sessions', 'class_attendance',
                              'class_fee_periods', 'class_fee_payments'], 'classes');
select test.grant_staff(array['school_events', 'event_participants', 'event_payments', 'event_expenses', 'activities'], 'events');
insert into test.grants values
  ('settings', 'sel', null, '{*}'), ('levels', 'sel', null, '{*}'), ('subjects', 'sel', null, '{*}'),
  ('rooms', 'sel', null, '{*}'), ('teacher_subjects', 'sel', null, '{*}'), ('sms_templates', 'sel', null, '{*}'),
  ('activities', 'sel', null, '{groups.view}'), ('activities', 'ins', null, '{groups.add}'),
  ('activities', 'upd', null, '{groups.edit,groups.delete}'), ('activities', 'soft', null, '{groups.edit,groups.delete}'),
  ('workers', 'sel', null, '{workers.view}'), ('workers', 'sel', 'own', '{*}'),
  ('workers', 'ins', null, '{owner}'), ('workers', 'upd', null, '{owner}'), ('workers', 'soft', null, '{owner}'),
  ('user_accounts', 'sel', null, '{*}'), ('user_accounts', 'upd', 'own', '{*}'), ('user_accounts', 'soft', 'own', '{owner}'),
  ('user_accounts', 'ins', 'own', '{students.add}'), ('user_accounts', 'ins', 'other', '{teachers.add}'),
  ('user_accounts', 'upd', 'other', '{students.edit}'), ('user_accounts', 'soft', 'other', '{students.edit}'),
  ('sessions', 'sel', null, '{groups.view,attendance.view}'), ('sessions', 'ins', null, '{groups.add,attendance.add,scanner.use}'),
  ('sessions', 'upd', null, '{groups.edit,attendance.edit,scanner.use}'), ('sessions', 'soft', null, '{groups.edit,attendance.edit,scanner.use}'),
  ('attendance', 'sel', null, '{attendance.view}'), ('attendance', 'ins', null, '{attendance.add,scanner.use}'),
  ('attendance', 'upd', null, '{attendance.edit,scanner.use}'), ('attendance', 'soft', null, '{attendance.edit,scanner.use}'),
  ('teacher_attendance', 'sel', null, '{teachers.view}'), ('teacher_attendance', 'ins', null, '{attendance.add,scanner.use}'),
  ('teacher_attendance', 'upd', null, '{attendance.edit,scanner.use}'), ('teacher_attendance', 'soft', null, '{attendance.edit,scanner.use}'),
  ('worker_attendance', 'sel', null, '{workers.view}'), ('worker_attendance', 'sel', 'own', '{*}'),
  ('worker_attendance', 'ins', null, '{workers.edit,scanner.use}'),
  ('worker_attendance', 'upd', null, '{workers.edit,scanner.use}'), ('worker_attendance', 'soft', null, '{workers.edit,scanner.use}'),
  ('session_requests', 'sel', null, '{requests.view}'),
  ('session_requests', 'upd', null, '{requests.edit}'), ('session_requests', 'soft', null, '{requests.edit}'),
  ('payments', 'sel', null, '{payments.view}'), ('payments', 'ins', 'own', '{receive_money.use}'),
  ('payments', 'upd', null, '{payments.edit}'), ('payments', 'soft', null, '{payments.delete}'),
  ('student_credits', 'sel', null, '{payments.view}'), ('student_credits', 'ins', null, '{attendance.edit,students.add,payments.add,scanner.use}'),
  ('student_credits', 'upd', null, '{attendance.edit,payments.edit,scanner.use}'), ('student_credits', 'soft', null, '{attendance.edit,payments.edit,scanner.use}'),
  ('registration_fees', 'sel', null, '{payments.view}'), ('registration_fees', 'ins', null, '{students.add,receive_money.use}'),
  ('registration_fees', 'upd', null, '{students.edit,receive_money.use}'), ('registration_fees', 'soft', null, '{students.edit,receive_money.use}'),
  ('staff_debts', 'sel', null, '{owner}'), ('staff_debts', 'ins', null, '{owner}'),
  ('staff_debts', 'upd', null, '{owner}'), ('staff_debts', 'soft', null, '{owner}'),
  ('sms_queue', 'sel', null, '{sms.view}'), ('sms_queue', 'sel', 'own', '{*}'), ('sms_queue', 'ins', 'own', '{*}'),
  ('sms_queue', 'upd', null, '{sms.use,sms.edit}'), ('sms_queue', 'soft', null, '{sms.use,sms.edit}'),
  ('chat_rooms', 'sel', null, '{chat.view,chat.edit}'), ('chat_rooms', 'sel', 'own', '{*}'), ('chat_rooms', 'ins', 'own', '{chat.add,chat.edit}'),
  ('chat_rooms', 'upd', null, '{chat.edit}'), ('chat_rooms', 'upd', 'own', '{*}'), ('chat_rooms', 'soft', null, '{chat.edit}'),
  ('chat_members', 'sel', null, '{chat.view,chat.edit}'), ('chat_members', 'sel', 'own', '{*}'), ('chat_members', 'ins', null, '{chat.add,chat.edit}'),
  ('chat_members', 'upd', null, '{chat.edit}'), ('chat_members', 'upd', 'own', '{*}'), ('chat_members', 'soft', null, '{chat.edit}'),
  ('chat_messages', 'sel', null, '{chat.view,chat.edit}'), ('chat_messages', 'sel', 'own', '{*}'),
  ('chat_messages', 'ins', 'own', '{*}'), ('chat_messages', 'ins', 'other', '{chat.edit}'),
  ('chat_messages', 'upd', null, '{chat.edit,chat.delete}'), ('chat_messages', 'upd', 'own', '{*}'),
  ('chat_messages', 'soft', null, '{chat.edit,chat.delete}'), ('chat_messages', 'soft', 'own', '{*}'),
  ('grades', 'sel', null, '{students.view}'), ('grades', 'ins', null, '{owner}'), ('grades', 'upd', null, '{owner}'), ('grades', 'soft', null, '{owner}'),
  ('group_files', 'sel', null, '{groups.view}'), ('group_files', 'ins', null, '{owner}'), ('group_files', 'upd', null, '{owner}'), ('group_files', 'soft', null, '{owner}'),
  ('notifications', 'sel', 'own', '{*}'), ('notifications', 'ins', 'own', '{*}'), ('notifications', 'ins', 'other', '{requests.edit}'),
  ('notifications', 'upd', 'own', '{*}'), ('notifications', 'soft', 'own', '{*}'),
  ('audit_log', 'sel', null, '{audit.view}'), ('audit_log', 'sel', 'own', '{*}'), ('audit_log', 'ins', 'own', '{*}'),
  ('deleted_records', 'sel', null, '{*}'), ('deleted_records', 'ins', null, '{attendance.edit,attendance.delete,scanner.use}'),
  ('deleted_records', 'upd', null, '{attendance.edit,attendance.delete,scanner.use}'), ('deleted_records', 'soft', null, '{attendance.edit,attendance.delete,scanner.use}'),
  ('session_guests', 'sel', null, '{attendance.view,groups.view}'), ('session_guests', 'ins', null, '{attendance.add,scanner.use}'),
  ('session_guests', 'upd', null, '{attendance.edit,scanner.use}'), ('session_guests', 'soft', null, '{attendance.edit,scanner.use}'),
  ('guardian_students', 'sel', null, '{students.view}'), ('guardian_students', 'ins', null, '{students.add,students.edit}'),
  ('guardian_students', 'upd', null, '{students.edit}'), ('guardian_students', 'soft', null, '{students.edit}'),
  ('join_requests', 'sel', null, '{requests.view}'), ('join_requests', 'upd', null, '{requests.edit}'), ('join_requests', 'soft', null, '{requests.edit}'),
  ('push_installations', 'sel', 'own', '{*}'), ('push_installations', 'ins', 'own', '{*}'),
  ('push_installations', 'upd', 'own', '{*}'), ('push_installations', 'hard', 'own', '{*}');

-- المتوقع لعامل يملك [p_perms]. التعديل والحذف يلزمهما أن يرى الصف.
create function test.staff_expected(p_perms text[], p_brief boolean default false) returns text[]
language sql stable as $$
  with given as (
    select distinct g.tbl, g.op, w.who
      from test.grants g cross join (values ('own'), ('other')) w(who)
     where (g.who is null or g.who = w.who)
       and (g.perms && (p_perms || '{*}'::text[]) or 'owner' = any(p_perms)))
  select coalesce(array_agg(g.tbl || '.' || g.op || '.' || g.who), '{}') from given g
   where (g.op in ('sel', 'ins', 'hard')
          or exists (select 1 from given s where s.tbl = g.tbl and s.op = 'sel' and s.who = g.who))
     and (not p_brief or case g.op
       when 'ins' then g.who = 'own' or g.tbl in ('payments', 'user_accounts', 'notifications', 'sms_queue', 'audit_log',
                                                  'chat_rooms', 'chat_members', 'chat_messages', 'push_installations')
       when 'hard' then false
       else g.who = 'other' end)
$$;

select test.same_list('عامل بلا صلاحية', test.powers('z-acc-w1', 'authenticated', '{}'), test.staff_expected('{}'));

do $$
declare
  m text;
  a text;
  acts text[];
begin
  foreach m in array array['students', 'teachers', 'subjects', 'rooms', 'groups', 'classes', 'events', 'attendance',
                           'waiting', 'payments', 'payouts', 'expenses', 'workers', 'requests', 'sms', 'chat',
                           'transport', 'audit', 'settings', 'scanner', 'receive_money'] loop
    foreach a in array case
        when m in ('scanner', 'receive_money') then array['use']
        when m = 'audit' then array['view']
        when m = 'settings' then array['view', 'edit']
        when m = 'sms' then array['view', 'add', 'edit', 'delete', 'use']
        else array['view', 'add', 'edit', 'delete'] end loop
      acts := case when a = 'view' or m in ('scanner', 'receive_money') then array[a] else array['view', a] end;
      perform test.same_list('عامل بصلاحية ' || m || '.' || a,
        test.powers('z-acc-w1', 'authenticated', jsonb_build_object(m, to_jsonb(acts)), true),
        test.staff_expected(array(select m || '.' || x from unnest(acts) x), true));
    end loop;
  end loop;
end
$$;

-- صاحب المدرسة: كل ما سبق، ولا حذف فعلياً ولا تعديل لسجل العمليات ولا توقيع باسم غيره.
select test.same_list('صاحب المدرسة', test.powers('z-acc-owner'), test.staff_expected('{owner}'));

-- ===========================================================================
-- A2. ما لا يتغير وإن سُمح بالتعديل
-- ===========================================================================

create function test.expect(ok boolean, label text) returns void
language plpgsql as $$
begin
  if ok is not true then
    raise exception 'FAILED: %', label;
  end if;
end
$$;
create function test.now_ms() returns bigint
language sql as $$ select (extract(epoch from clock_timestamp()) * 1000)::bigint $$;

-- نسخة الجهاز من صف محفوظ، ومعها ما غيّره.
create function test.copy(p_tbl text, p_id text) returns jsonb
language plpgsql stable security definer as $$
declare
  kept jsonb;
begin
  execute format('select to_jsonb(t) - ''synced_at'' from public.%I t where t.id = $1', p_tbl) into strict kept using p_id;
  return kept;
end
$$;
create function test.resend(p_tbl text, p_id text, p_change jsonb) returns text
language sql as $$
  select test.push(p_tbl, c || jsonb_build_object('updated_at', greatest(test.now_ms(), (c ->> 'updated_at')::bigint + 1))
                            || p_change)
    from test.copy(p_tbl, p_id) c
$$;
-- صف يُهمل دون أن تُرفض العملية (رفضها يركن العملية في جهاز سليم).
create function test.ignored(statement text, label text) returns void
language plpgsql as $$
declare
  n int;
begin
  execute statement;
  get diagnostics n = row_count;
  if n > 0 then
    raise exception 'FAILED: %', label;
  end if;
end
$$;
grant execute on all functions in schema test to authenticated, anon;

-- ---- العروض للقراءة
select test.login('z-acc-p1');
select test.sees($$select 1 from group_cards where id = 'z-g1'$$, 1, 'الوليّ يقرأ بطاقة فوج ابنه');
select test.denied($$update group_cards set archived_at = 5, updated_at = 5 where id = 'z-g1'$$,
  'بطاقة الفوج لا تُعدَّل');
select test.denied($$update teacher_cards set name = 'x', updated_at = 5 where id = 'z-t1'$$,
  'بطاقة الأستاذ لا تُعدَّل');
select test.denied($$update chat_user_accounts set role = 'owner', updated_at = 5 where id = 'z-acc-p1'$$,
  'عرض حسابات المراسلة لا يُعدَّل');
select test.logout();

-- ---- وقت التعديل والمعرّف
select test.login('z-acc-t1');
select test.allowed($$update sessions set updated_at = 9000000000000000000 where id = 'z-se1'$$,
  'تعديل بساعة جهاز متقدمة يُقبل');
select test.expect((select updated_at <= test.now_ms() from sessions where id = 'z-se1'),
  'وقت التعديل المحفوظ لا يسبق وقت الخادم');
select test.allowed($$update sessions set id = 'z-moved', updated_at = test.now_ms() where id = 'z-se1'$$,
  'تعديل الحصة');
select test.sees($$select 1 from sessions where id = 'z-se1'$$, 1, 'معرّف الحصة ثابت');
select test.logout();
select test.login('z-acc-owner');
select test.allowed($$update sessions set room_id = 'z-own', updated_at = test.now_ms() + 5 where id = 'z-se1'$$,
  'تعديل الإدارة بعده يُطبَّق');
-- في حدود يوم «آخر تعديل يفوز» كما كان.
select test.allowed($$update rooms set name = 'ب', updated_at = test.now_ms() + 3600000 where id = 'z-own'$$,
  'ساعة متقدمة ساعةً تُقبل كما هي');
select test.denied($$update rooms set name = 'ج', updated_at = test.now_ms() where id = 'z-own'$$,
  'تعديل أقدم يُتجاهل');
select test.logout();
-- صف محفوظ من قبلُ بوقت بعيد يقبل التعديل الصحيح.
update rooms set updated_at = 9000000000000000000 where id = 'z-other';
select test.login('z-acc-owner');
select test.allowed($$update rooms set name = 'د', updated_at = test.now_ms() where id = 'z-other'$$,
  'صف بوقت بعيد يقبل تعديلاً بعده');
select test.logout();

-- ---- الحسابات
select test.login('z-acc-t1');
select test.allowed(
  $$update user_accounts set display_name = 'المدير', email = '0550999999@school.local', created_at = 99,
      must_change_password = false, updated_at = 10 where id = 'z-acc-t1'$$, 'الأستاذ يحدّث صفّه');
select test.sees(
  $$select 1 from user_accounts where id = 'z-acc-t1' and display_name = 'أستاذ أول'
      and email = 'z-t1@school.local' and created_at = 1$$, 1, 'اسمه وبريده من الإدارة وخدمة الدخول');
select test.logout();
update workers set permissions = '{"teachers":["view","edit"],"students":["view","edit"]}', updated_at = 20 where id = 'z-w1';
select test.login('z-acc-w1');
select test.denied(
  $$update user_accounts set role = 'teacher', entity_id = 'z-t1', updated_at = 20 where id = 'z-acc-w1'$$,
  'العامل لا يغيّر دور حسابه');
select test.denied(
  $$update user_accounts set role = 'teacher', entity_id = 'z-t1', updated_at = 20 where id = 'z-acc-p2'$$,
  'العامل لا يغيّر دور حساب وليّ');
select test.allowed(
  $$update user_accounts set display_name = 'أستاذ ثان معدَّل', updated_at = 20 where id = 'z-acc-t2'$$,
  'من يعدّل الأساتذة يغيّر اسم حساب أستاذ');
select test.sees($$select 1 from user_accounts where id = 'z-acc-t2' and display_name = 'أستاذ ثان معدَّل'$$, 1,
  'الاسم الجديد حُفظ');
select test.logout();
-- عامل غيّر رقم دخوله بخدمة الدخول يكتب بريده الجديد في صفّه.
create table if not exists auth.users (id text primary key, email text unique);
insert into auth.users (id, email) values ('z-acc-w1', '0660999999@school.local');
select test.login('z-acc-w1');
select test.allowed(
  $$update user_accounts set email = '0660999999@school.local', updated_at = 21 where id = 'z-acc-w1'$$,
  'بريد الدخول بعد تغييره في خدمة الدخول');
select test.sees($$select 1 from user_accounts where id = 'z-acc-w1' and email = '0660999999@school.local'$$, 1,
  'بريد الدخول الجديد حُفظ');
select test.logout();
drop table auth.users;

-- ---- سجل العمليات والإشعارات والرسائل
select test.login('z-acc-t1');
select test.allowed(
  $$insert into audit_log (id, user_id, user_name, action, entity, entity_id, created_at, updated_at)
    values ('z-au1', 'z-acc-t1', 'المدير', 'update', 'grades', 'z-own', 1, 1)$$, 'سطر في السجل');
select test.sees($$select 1 from audit_log where id = 'z-au1' and user_name = 'أستاذ أول'$$, 1,
  'اسم المنفّذ في السجل اسم حسابه');
select test.logout();
insert into audit_log (id, user_id, user_name, action, entity, entity_id, "after", created_at, updated_at)
values ('z-au2', 'z-acc-owner', 'المدير', 'create', 'staff_debts', 'z-own', '{"amount":5000}', 1, 1),
       ('z-au3', 'z-acc-owner', 'المدير', 'create', 'students', 'z-s1', '{}', 1, 1);
insert into notifications (id, created_at, updated_at, user_id, sender_id, title, body, kind)
values ('z-n1', 1, 1, 'z-acc-w1', 'z-acc-owner', 'عنوان', 'نص', 'info');
insert into sms_queue (id, created_at, updated_at, phone, message, status, kind, attempts, created_by)
values ('z-sm1', 1, 1, '+213550900001', 'بيانات الدخول', 'sent', 'account_created', 1, 'z-acc-owner'),
       ('z-sm2', 1, 1, '+213550900001', 'بيانات الدخول', 'sent', 'password_reset', 1, 'z-acc-owner'),
       ('z-sm3', 1, 1, '+213550900001', 'وصل دفع', 'sent', 'payment_receipt', 1, 'z-acc-owner');
update workers set permissions = '{"audit":["view"],"sms":["view"]}', updated_at = 21 where id = 'z-w1';
select test.login('z-acc-w1');
select test.sees($$select 1 from audit_log where id in ('z-au2', 'z-au3')$$, 1,
  'سطور دفتر الديون في السجل لصاحب المدرسة وحده');
select test.sees($$select 1 from sms_queue where id like 'z-sm%'$$, 1,
  'رسائل بيانات الدخول لمن يرسل الرسائل');
select test.allowed(
  $$update notifications set title = 'آخر', sender_id = 'z-acc-t1', read_at = 7, updated_at = 7 where id = 'z-n1'$$,
  'صاحب الإشعار يعلّمه مقروءاً');
select test.sees(
  $$select 1 from notifications where id = 'z-n1' and title = 'عنوان' and sender_id = 'z-acc-owner' and read_at = 7$$, 1,
  'نص الإشعار ومرسله لا يتغيران');
select test.logout();
select test.login('z-acc-owner');
select test.sees($$select 1 from audit_log where id in ('z-au2', 'z-au3')$$, 2, 'صاحب المدرسة يقرأ السجل كله');
select test.sees($$select 1 from sms_queue where id like 'z-sm%'$$, 3, 'صاحب المدرسة يقرأ الرسائل كلها');
select test.logout();
update workers set permissions = '{"sms":["view","use"]}', updated_at = 22 where id = 'z-w1';
select test.login('z-acc-w1');
select test.sees($$select 1 from sms_queue where id like 'z-sm%'$$, 3, 'هاتف الإرسال يقرأ ما يرسله');
select test.logout();

-- ---- المحادثات
insert into chat_rooms (id, created_at, updated_at, type, title, created_by, is_closed)
values ('z-room', 1, 1, 'private', '', 'z-acc-p1', false);
insert into chat_members (id, created_at, updated_at, room_id, user_id, user_role, last_read_at, muted)
values ('z-m1', 1, 1, 'z-room', 'z-acc-p1', 'parent', 0, false),
       ('z-m2', 1, 1, 'z-room', 'z-acc-t1', 'teacher', 0, false);
insert into chat_messages (id, created_at, updated_at, room_id, sender_id, sender_role, content)
values ('z-msg', 1, 1, 'z-room', 'z-acc-p1', 'parent', 'السلام عليكم');
select test.login('z-acc-p1');
select test.allowed(
  $$update chat_messages set sender_role = 'owner', created_at = 9, attachment_url = 'files/chat/z-room/z-msg.pdf',
      updated_at = 5 where id = 'z-msg'$$, 'المرسل يكتب مسار مرفقه بعد رفعه');
select test.sees(
  $$select 1 from chat_messages where id = 'z-msg' and sender_role = 'parent' and created_at = 1
      and attachment_url = 'files/chat/z-room/z-msg.pdf'$$, 1, 'دور المرسل ووقت الرسالة ثابتان');
select test.logout();
select test.login('z-acc-owner');
select test.allowed(
  $$update chat_messages set content = 'غيره', deleted_at = 6, updated_at = 6 where id = 'z-msg'$$, 'المشرف يحذف رسالة');
select test.sees($$select 1 from chat_messages where id = 'z-msg' and content = 'السلام عليكم' and deleted_at = 6$$, 1,
  'نص الرسالة لمرسلها وحده');
select test.logout();
select test.login('z-acc-p1');
select test.allowed($$update chat_messages set deleted_at = null, updated_at = 7 where id = 'z-msg'$$, 'المرسل يحدّث رسالته');
select test.sees($$select 1 from chat_messages where id = 'z-msg' and deleted_at = 6$$, 1,
  'رسالة حذفها المشرف تبقى محذوفة');
select test.logout();

-- ---- الملاحظات
select test.login('z-acc-t1');
select test.allowed(
  $$update student_notes set body = repeat('ط', 5000), kind = 'other', created_at = 5, updated_at = test.now_ms() + 1
     where id = 'z-own'$$, 'الأستاذ يحدّث ملاحظته');
select test.sees(
  $$select 1 from student_notes where id = 'z-own' and body = 'x' and kind = 'praise' and created_at > 5$$, 1,
  'الملاحظة تبقى كما كُتبت');
select test.logout();

-- ---- الحضور المرخَّص، والحذف النهائي والتراجع عنه
insert into attendance (id, created_at, updated_at, session_id, student_id, status, method)
values ('z-exc', 1, 1, 'z-se1', 'z-s1n', 'excused', 'manual');
select test.login('z-acc-t1');
select test.allowed(
  $$insert into attendance (id, created_at, updated_at, session_id, student_id, status, method)
    values ('z-exc', 1, 9, 'z-se1', 'z-s1n', 'absent', 'manual')
    on conflict (id) do update set status = excluded.status, updated_at = excluded.updated_at$$,
  'نسخة قديمة من جهاز الأستاذ لا تُرفض');
select test.sees($$select 1 from attendance where id = 'z-exc' and status = 'excused' and updated_at = 9$$, 1,
  'غياب رخّصته الإدارة يبقى مرخَّصاً');
select test.denied(
  $$insert into deleted_records (id, created_at, updated_at, entity, target_id, deleted_by)
    values ('z-d1', 9, 9, 'attendance', 'z-exc', 'z-acc-t1')$$, 'الأستاذ لا يمحو غياباً رخّصته الإدارة');
select test.allowed(
  $$update attendance set session_id = 'z-se2', student_id = 'z-s2', status = 'absent', updated_at = 9 where id = 'z-at1'$$,
  'الأستاذ يغيّر حالة حضور');
select test.sees(
  $$select 1 from attendance where id = 'z-at1' and session_id = 'z-se1' and student_id = 'z-s1' and status = 'absent'$$, 1,
  'الحضور لصاحبه وحصته');
-- أثر ملغى لسجل لم يُمحَ لا يفتح إضافته.
select test.allowed(
  $$insert into deleted_records (id, created_at, updated_at, deleted_at, entity, target_id, deleted_by)
    values ('z-d2', 9, 9, 9, 'attendance', 'z-never', 'z-acc-t1')$$, 'أثر حذف ملغى');
select test.denied(
  $$insert into attendance (id, created_at, updated_at, session_id, student_id, status, method)
    values ('z-never', 9, 9, 'z-se1', 'z-s2', 'excused', 'manual')$$, 'الرخصة من الإدارة وحدها');
-- سجّل ومسح دون اتصال: الحضور لم يصل الخادم، فالأثر يُحفظ ملغى ولا يمنع تسجيله لاحقاً.
select test.allowed(
  $$insert into deleted_records (id, created_at, updated_at, entity, target_id, deleted_by)
    values ('z-d3', 9, 9, 'attendance', 'z-later', 'z-acc-owner')$$, 'مسح حضور لم يصل الخادم');
select test.sees($$select 1 from deleted_records where id = 'z-d3' and deleted_at = 9$$, 1, 'أثره محفوظ ملغى');
-- مسح حضور من فوجه ثم التراجع عنه.
select test.allowed(
  $$insert into deleted_records (id, created_at, updated_at, entity, target_id, deleted_by)
    values ('z-d4', 9, 9, 'attendance', 'z-at1', 'z-acc-owner')$$, 'الأستاذ يمسح حضوراً من فوجه');
select test.sees($$select 1 from attendance where id = 'z-at1'$$, 0, 'مُسح الحضور');
select test.sees($$select 1 from deleted_records where id = 'z-d4' and deleted_by = 'z-acc-t1' and deleted_at is null$$, 1,
  'الأثر باسم من حذف');
select test.allowed($$update deleted_records set deleted_at = 10, updated_at = 10 where id = 'z-d4'$$, 'تراجع عن المسح');
select test.allowed(
  $$insert into attendance (id, created_at, updated_at, session_id, student_id, status, method)
    values ('z-at1', 1, 10, 'z-se1', 'z-s1', 'absent', 'manual')$$, 'عاد الحضور');
select test.logout();
-- وأستاذ آخر لا يمسّ أثر حضور فوج غيره.
select test.login('z-acc-t2');
select test.denied($$update deleted_records set updated_at = 11, deleted_at = 11 where id = 'z-own'$$,
  'أثر حضور فوج آخر لأستاذه');
select test.logout();

-- من له حذف المدفوعات وحده: يتراجع عن حذفه بالدفعة نفسها، ولا يضيف دفعة.
update workers set permissions = '{"payments":["view","delete"],"payouts":["view","delete"]}', updated_at = 23 where id = 'z-w1';
insert into payments (id, created_at, updated_at, student_id, type, group_id, cycle_number, amount, received_by,
                      receipt_number, note)
values ('z-pay', 1, 1, 'z-s1', 'month', 'z-g1', 1, 2000, 'z-acc-owner', 'Z-90', '');
select test.login('z-acc-w1');
select test.allowed(
  $$insert into deleted_records (id, created_at, updated_at, deleted_at, entity, target_id, deleted_by)
    values ('z-d5', 9, 9, 9, 'payments', 'z-forged', 'z-acc-w1')$$, 'أثر حذف ملغى لدفعة');
select test.denied(
  $$insert into payments (id, created_at, updated_at, student_id, type, group_id, cycle_number, amount, received_by,
                          receipt_number, note)
    values ('z-forged', 9, 9, 'z-s1', 'month', 'z-g1', 1, 9000, 'z-acc-owner', 'Z-91', '')$$,
  'صلاحية الحذف لا تضيف دفعة');
select test.allowed(
  $$insert into deleted_records (id, created_at, updated_at, entity, target_id, receipt_number, deleted_by)
    values ('z-d6', 9, 9, 'payments', 'z-pay', 'Z-90', 'z-acc-w1')$$, 'يحذف دفعة نهائياً');
select test.allowed($$update deleted_records set deleted_at = 10, updated_at = 10 where id = 'z-d6'$$, 'يتراجع');
select test.denied(
  $$insert into payments (id, created_at, updated_at, student_id, type, group_id, cycle_number, amount, received_by,
                          receipt_number, note)
    values ('z-pay', 1, 10, 'z-s1', 'month', 'z-g1', 1, 500, 'z-acc-owner', 'Z-90', '')$$,
  'التراجع لا يعيد الدفعة بمبلغ آخر');
select test.denied(
  $$insert into payments (id, created_at, updated_at, student_id, type, group_id, cycle_number, amount, received_by,
                          receipt_number, note)
    values ('z-pay', 777, 10, 'z-s1', 'month', 'z-g1', 1, 2000, 'z-acc-owner', 'Z-90', '')$$,
  'التراجع لا يعيد الدفعة بتاريخ آخر');
select test.denied(
  $$insert into payments (id, created_at, updated_at, student_id, type, group_id, cycle_number, amount, received_by,
                          receipt_number, note)
    values ('z-pay', 1, 10, 'z-s1', 'month', 'z-g1', 1, 2000, 'z-acc-owner', 'Z-90', 'ملاحظة أخرى')$$,
  'التراجع لا يعيد الدفعة بملاحظة أخرى');
select test.allowed(
  $$insert into payments (id, created_at, updated_at, student_id, type, group_id, cycle_number, amount, received_by,
                          receipt_number, note)
    values ('z-pay', 1, 10, 'z-s1', 'month', 'z-g1', 1, 2000, 'z-acc-owner', 'Z-90', '')$$,
  'التراجع يعيد الدفعة كما كانت');
-- والحذف الناعم يضع علامته وحدها.
select test.allowed(
  $$update payments set amount = 1, received_by = 'z-acc-x', deleted_at = 12, updated_at = 12 where id = 'z-pay'$$,
  'حذف ناعم');
select test.sees(
  $$select 1 from payments where id = 'z-pay' and amount = 2000 and received_by = 'z-acc-owner' and deleted_at = 12$$, 1,
  'الحذف لا يغيّر المبلغ ولا المستلم');
-- ودفعات الأساتذة بالقاعدة نفسها.
select test.allowed(
  $$insert into deleted_records (id, created_at, updated_at, deleted_at, entity, target_id, deleted_by)
    values ('z-d7', 9, 9, 9, 'teacher_payments', 'z-forged', 'z-acc-w1')$$, 'أثر ملغى لدفعة أستاذ');
select test.denied(
  $$insert into teacher_payments (id, created_at, updated_at, teacher_id, group_id, amount, receipt_number, due_before,
                                  paid_at, paid_by, note)
    values ('z-forged', 9, 9, 'z-t1', 'z-g1', 9000, 'Z-92', 0, 9, 'z-acc-owner', '')$$,
  'صلاحية الحذف لا تضيف دفعة أستاذ');
select test.logout();
insert into teacher_payments (id, created_at, updated_at, teacher_id, group_id, amount, receipt_number, due_before,
                              paid_at, paid_by, note, details)
values ('z-tpay', 1, 1, 'z-t1', 'z-g1', 3000, 'Z-93', 100, 7, 'z-acc-owner', '', '{"lines":1}');
create temp table sent as select test.copy('teacher_payments', 'z-tpay') as body;
grant select on sent to authenticated;
select test.login('z-acc-w1');
select test.allowed(
  $$insert into deleted_records (id, created_at, updated_at, entity, target_id, deleted_by)
    values ('z-d8', 9, 9, 'teacher_payments', 'z-tpay', 'z-acc-w1')$$, 'يحذف دفعة أستاذ نهائياً');
select test.allowed($$update deleted_records set deleted_at = 10, updated_at = 10 where id = 'z-d8'$$, 'يتراجع عن حذفها');
select test.denied(test.push('teacher_payments', body || '{"due_before":999999}'), 'دفعة الأستاذ لا تعود بمستحق آخر') from sent;
select test.denied(test.push('teacher_payments', body || '{"paid_at":1}'), 'دفعة الأستاذ لا تعود بتاريخ آخر') from sent;
select test.denied(test.push('teacher_payments', body || '{"details":"x"}'), 'دفعة الأستاذ لا تعود بتفاصيل أخرى') from sent;
select test.allowed(test.push('teacher_payments', body || '{"updated_at":11}'), 'دفعة الأستاذ تعود كما كانت') from sent;
select test.logout();
drop table sent;

-- ما حُذف قبل هذا الترحيل لا خلاصة له: الحضور يعود كما كان يعود، والمال يعيده من له تعديله.
insert into deleted_records (id, created_at, updated_at, entity, target_id, deleted_by)
values ('z-d9', 1, 1, 'payments', 'z-pay0', 'z-acc-owner'), ('z-d10', 1, 1, 'teacher_payments', 'z-tpay0', 'z-acc-owner'),
       ('z-d11', 1, 1, 'attendance', 'z-at0', 'z-acc-owner');
insert into app.purged_records (entity, target_id)
values ('payments', 'z-pay0'), ('teacher_payments', 'z-tpay0'), ('attendance', 'z-at0');
insert into sessions (id, created_at, updated_at, group_id, cycle_number, session_number, date, start_minutes,
                      end_minutes, status)
values ('z-se3', 1, 1, 'z-g1', 1, 2, '2026-11-07', 600, 690, 'normal'),
       ('z-se4', 1, 1, 'z-g2', 1, 2, '2026-11-07', 600, 690, 'normal');
update workers set permissions = '{"payments":["view","delete"],"payouts":["view","delete"],"attendance":["view","delete"]}',
       updated_at = 24 where id = 'z-w1';
select test.login('z-acc-w1');
select test.allowed($$update deleted_records set deleted_at = 12, updated_at = 12 where id in ('z-d9', 'z-d10', 'z-d11')$$,
  'تراجع عن حذف قديم');
select test.denied(test.push('payments',
  '{"id":"z-pay0","student_id":"z-s1","type":"month","group_id":"z-g1","amount":9000,"received_by":"z-acc-owner","receipt_number":"Z-94"}'),
  'دفعة حُذفت من قبل لا يعيدها من له الحذف وحده');
select test.denied(test.push('teacher_payments',
  '{"id":"z-tpay0","teacher_id":"z-t1","group_id":"z-g1","amount":9000,"paid_by":"z-acc-owner","receipt_number":"Z-95"}'),
  'ولا دفعة أستاذ');
select test.logout();
select test.login('z-acc-t1');
select test.denied(
  $$insert into attendance (id, created_at, updated_at, session_id, student_id, status, method)
    values ('z-at0', 1, 13, 'z-se4', 'z-s2', 'present', 'manual')$$, 'حضور حُذف من قبل لا يعيده الأستاذ في فوج غيره');
select test.denied(
  $$insert into attendance (id, created_at, updated_at, session_id, student_id, status, method)
    values ('z-at0', 1, 13, 'z-se3', 'z-s1', 'excused', 'manual')$$, 'ولا يعيده مرخَّصاً');
select test.logout();
select test.login('z-acc-w1');
select test.allowed(test.push('attendance', '{"id":"z-at0","session_id":"z-se3","student_id":"z-s1","status":"present"}'),
  'حضور حُذف من قبل يعيده من له الحذف');
select test.logout();
update workers set permissions = '{"payments":["view","edit","delete"]}', updated_at = 25 where id = 'z-w1';
select test.login('z-acc-w1');
select test.allowed(test.push('payments',
  '{"id":"z-pay0","student_id":"z-s1","type":"month","group_id":"z-g1","amount":2000,"received_by":"z-acc-owner","receipt_number":"Z-94"}'),
  'دفعة حُذفت من قبل يعيدها من له التعديل');
select test.logout();
-- إعادة تعيين المدرسة تفرّغ خلاصات ما حُذف.
savepoint before_reset;
truncate table public.deleted_records;
select test.expect((select count(*) from app.purged_records) = 0, 'خلاصات المحذوف تُفرَّغ مع أثره');
rollback to savepoint before_reset;

-- ---- الأفواج: تلميذ الفوج أو ضيف الحصة
select test.login('z-acc-t1');
select test.denied(
  $$insert into attendance (id, created_at, updated_at, session_id, student_id, status, method)
    values ('z-out', 1, 1, 'z-se1', 'z-s2n', 'present', 'manual')$$, 'لا حضور لمن ليس من الفوج ولا ضيفاً');
select test.denied(
  $$insert into grades (id, created_at, updated_at, student_id, group_id, title, score, max_score, note, date)
    values ('z-gr-out', 1, 1, 'z-s2', 'z-g1', 'فرض', 1, 20, '', '2026-11-14')$$, 'لا نتيجة لمن ليس من الفوج');
select test.denied(
  $$update grades set student_id = 'z-s2', updated_at = 5 where id = 'z-own'$$, 'لا تنتقل النتيجة إلى تلميذ فوج آخر');
select test.logout();
insert into session_guests (id, created_at, updated_at, session_id, student_id, price, teacher_amount)
values ('z-guest', 1, 1, 'z-se1', 'z-s2n', 500, 300);
select test.login('z-acc-t1');
select test.allowed(
  $$insert into attendance (id, created_at, updated_at, session_id, student_id, status, method)
    values ('z-out', 1, 1, 'z-se1', 'z-s2n', 'present', 'manual')$$, 'ضيف الحصة يُسجَّل حضوره');
select test.logout();
-- الحصة المغلقة تبقى مغلقة ورقمها ثابت.
update sessions set closed_at = 50, session_number = 3, updated_at = test.now_ms() + 10 where id = 'z-se1';
select test.login('z-acc-t1');
select test.allowed(
  $$update sessions set closed_at = null, session_number = 1, updated_at = test.now_ms() + 20 where id = 'z-se1'$$,
  'نسخة قديمة من الحصة لا تُرفض');
select test.sees($$select 1 from sessions where id = 'z-se1' and closed_at = 50 and session_number = 3$$, 1,
  'الحصة المغلقة تبقى مغلقة برقمها');
select test.logout();

-- ---- الأقسام: أستاذان في قسم واحد، كلٌّ في حصصه
insert into class_periods (id, created_at, updated_at, class_id, weekday, start_minutes, end_minutes, subject_id, teacher_id)
values ('z-pe3', 1, 1, 'z-c1', 7, 540, 600, 'z-sub2', 'z-t2');
insert into class_sessions (id, created_at, updated_at, period_id, class_id, date, start_minutes, end_minutes, subject_id,
                            teacher_id, status, teacher_status, teacher_late_minutes)
values ('z-cs3', 1, 1, 'z-pe3', 'z-c1', '2026-11-15', 540, 600, 'z-sub2', 'z-t2', 'normal', 'scheduled', 0);
select test.login('z-acc-t1');
select test.sees($$select 1 from class_sessions where id = 'z-cs3'$$, 1, 'أستاذ القسم يرى حصص القسم كلها');
select test.denied(
  $$update class_sessions set teacher_status = 'absent', updated_at = 5 where id = 'z-cs3'$$,
  'الأستاذ لا يسجّل حضور أستاذ آخر');
select test.denied(
  $$update class_sessions set substitute_teacher_id = 'z-t1', updated_at = 5 where id = 'z-cs3'$$,
  'الأستاذ لا يجعل نفسه بديلاً');
select test.denied(
  $$insert into class_attendance (id, created_at, updated_at, session_id, student_id, status, method, marked_by, late_minutes)
    values ('z-ca3', 1, 1, 'z-cs3', 'z-s1', 'present', 'manual', 'z-acc-t1', 0)$$,
  'حضور حصة لأستاذها');
select test.denied(
  $$insert into class_attendance (id, created_at, updated_at, session_id, student_id, status, method, marked_by, late_minutes)
    values ('z-ca4', 1, 1, 'z-cs1', 'z-s2', 'present', 'manual', 'z-acc-t1', 0)$$,
  'لا حضور لمن ليس من القسم');
select test.denied(
  $$insert into class_sessions (id, created_at, updated_at, period_id, class_id, date, start_minutes, end_minutes,
                                subject_id, teacher_id, status, teacher_status, teacher_late_minutes)
    values ('z-cs4', 1, 1, 'z-pe3', 'z-c1', test.last_day(7), 540, 600, 'z-sub2', 'z-t1', 'normal', 'present', 0)$$,
  'الأستاذ لا ينشئ حصة خانة أستاذ آخر باسمه');
select test.allowed(
  $$insert into class_attendance (id, created_at, updated_at, session_id, student_id, status, method, marked_by, late_minutes)
    values ('z-ca5', 1, 1, 'z-cs1', 'z-s1n', 'excused', 'manual', 'z-acc-owner', 0)$$,
  'الأستاذ يسجّل حضور حصته');
select test.sees($$select 1 from class_attendance where id = 'z-ca5' and marked_by = 'z-acc-t1'$$, 1,
  'الحضور باسم من سجّله');
select test.allowed(
  $$update class_sessions set teacher_status = 'present', held_at = 5, updated_at = 5 where id = 'z-cs1'$$,
  'الأستاذ يسجّل انعقاد حصته');
select test.logout();
-- ما سجّلته الإدارة يبقى.
update class_sessions set teacher_status = 'absent', held_at = null, updated_at = 6 where id = 'z-cs1';
select test.login('z-acc-t1');
select test.allowed(
  $$update class_sessions set teacher_status = 'present', substitute_teacher_id = 'z-t2', updated_at = 7 where id = 'z-cs1'$$,
  'نسخة الأستاذ من حصته لا تُرفض');
select test.sees(
  $$select 1 from class_sessions where id = 'z-cs1' and teacher_status = 'absent' and substitute_teacher_id is null$$, 1,
  'ما سجّلته الإدارة من حضور الأستاذ يبقى');
select test.logout();

-- حصة قسم في كل يوم للأستاذ الأول، وأخرى للثاني.
insert into class_periods (id, created_at, updated_at, class_id, weekday, start_minutes, end_minutes, subject_id, teacher_id)
select 'z-pa' || d, 1, 1, 'z-c1', d, 700, 760, 'z-sub', 'z-t1' from generate_series(1, 7) d
union all
select 'z-pb' || d, 1, 1, 'z-c1', d, 800, 860, 'z-sub2', 'z-t2' from generate_series(1, 7) d;
-- وخانات للأول أُضيفت إلى البرنامج اليوم.
insert into class_periods (id, created_at, updated_at, class_id, weekday, start_minutes, end_minutes, subject_id, teacher_id)
select 'z-pn' || d, test.now_ms(), 1, 'z-c1', d, 900, 960, 'z-sub', 'z-t1' from generate_series(1, 7) d;
-- صف حصة كما ينشئه تطبيق الأستاذ لخانة من [p_slot] قبل [p_ago] أيام.
create function test.lesson(p_id text, p_slot text, p_ago int, p_more jsonb default '{}') returns text
language sql stable as $$
  select test.push('class_sessions', jsonb_build_object(
    'id', p_id, 'period_id', p_slot || extract(isodow from test.today() - p_ago), 'class_id', 'z-c1',
    'date', (test.today() - p_ago)::text,
    'start_minutes', case p_slot when 'z-pa' then 700 when 'z-pb' then 800 else 900 end,
    'end_minutes', case p_slot when 'z-pa' then 760 when 'z-pb' then 860 else 960 end, 'subject_id', 'z-sub', 'teacher_id', 'z-t1',
    'status', 'normal', 'teacher_status', 'scheduled', 'teacher_late_minutes', 0,
    'created_at', test.now_ms(), 'updated_at', test.now_ms()) || p_more)
$$;
grant execute on all functions in schema test to authenticated, anon;

select test.login('z-acc-t1');
select test.allowed(test.lesson('z-l1', 'z-pa', 2, '{"held_at":5,"teacher_status":"present"}'), 'الأستاذ يسجّل حصة أول أمس');
select test.sees($$select 1 from class_sessions where id = 'z-l1' and held_at = 5 and teacher_status = 'present'$$, 1,
  'انعقادها محفوظ');
select test.allowed(test.lesson('z-l2', 'z-pa', 14), 'حصة قبل أسبوعين');
-- شاشة الأستاذ تفتح ورقة أي أسبوع مضى: القديمة لا تُحفظ ولا يُسجَّل فيها حضور، وفتحها لا يُرفض.
select test.allowed(test.lesson('z-l15', 'z-pa', 31), 'حصة قبل شهر من خانة كانت في البرنامج');
select test.allowed(test.lesson('z-l16', 'z-pn', 14), 'خانة أُضيفت اليوم: حصة قبل أسبوعين');
select test.ignored(test.lesson('z-l17', 'z-pn', 15), 'وأقدم من أسبوعين لا تُحفظ');
select test.ignored(test.lesson('z-l3', 'z-pa', 32, '{"held_at":5}'), 'حصة أقدم من شهر لا تُحفظ');
select test.sees($$select 1 from class_sessions where id = 'z-l3'$$, 0, 'الحصة القديمة ليست على الخادم');
select test.denied(test.push('class_attendance', '{"id":"z-la3","session_id":"z-l3","student_id":"z-s1","status":"present"}'),
  'لا حضور في حصة قديمة لم تُسجَّل يومها');
select test.denied(test.lesson('z-l4', 'z-pa', 3, jsonb_build_object('date', to_char(test.today() - 3, 'YYYYMMDD'))),
  'تاريخ حصة القسم بصيغة التطبيق');
select test.denied(test.lesson('z-l4', 'z-pb', 3), 'خانة لم تكن له');
select test.logout();

-- حصة لم يحن يومها: لا تنعقد ولا يُسجَّل فيها حضور، بإضافة ولا بتعديل، من أستاذها أو بديله.
select test.login('z-acc-t1');
select test.allowed(test.lesson('z-l5', 'z-pa', -1, '{"held_at":5,"teacher_status":"late","teacher_late_minutes":9}'),
  'حصة الغد لا تُرفض');
select test.sees($$select 1 from class_sessions where id = 'z-l5' and held_at is null and teacher_status = 'scheduled'
    and teacher_late_minutes = 0$$, 1, 'حصة الغد لم تنعقد');
select test.allowed(
  $$update class_sessions set held_at = 5, closed_at = 5, teacher_status = 'present', teacher_late_minutes = 3,
      updated_at = test.now_ms() where id = 'z-l5'$$, 'تعديل حصة الغد لا يُرفض');
select test.allowed(test.resend('class_sessions', 'z-l5', '{"held_at":5,"teacher_status":"present"}'),
  'إعادة إرسالها لا تُرفض');
select test.sees($$select 1 from class_sessions where id = 'z-l5' and held_at is null and closed_at is null
    and teacher_status = 'scheduled' and teacher_late_minutes = 0$$, 1, 'حصة الغد ما زالت لم تنعقد');
select test.denied(test.push('class_attendance', '{"id":"z-la5","session_id":"z-l5","student_id":"z-s1","status":"present"}'),
  'لا حضور في حصة الغد');
select test.logout();
insert into class_sessions (id, created_at, updated_at, period_id, class_id, date, start_minutes, end_minutes, subject_id,
                            teacher_id, status, teacher_status, teacher_late_minutes, substitute_teacher_id)
values ('z-l6', 1, 1, null, 'z-c1', (test.today() + 2)::text, 900, 960, 'z-sub2', 'z-t2', 'makeup', 'scheduled', 0, 'z-t1');
select test.login('z-acc-t1');
select test.allowed($$update class_sessions set held_at = 5, teacher_status = 'present', updated_at = 5 where id = 'z-l6'$$,
  'البديل يحدّث حصة قادمة');
select test.sees($$select 1 from class_sessions where id = 'z-l6' and held_at is null and teacher_status = 'scheduled'$$, 1,
  'والحصة القادمة لم تنعقد');
select test.logout();
-- يوم المدرسة لا يوم الخادم.
do $$
declare
  zone text;
begin
  foreach zone in array array['Pacific/Kiritimati', 'Etc/GMT+12', 'UTC'] loop
    perform set_config('timezone', zone, true);
    delete from class_sessions where id in ('z-l7', 'z-l8', 'z-l9');
    perform test.login('z-acc-t1');
    perform test.allowed(test.lesson('z-l7', 'z-pa', 0, '{"held_at":5}'), 'حصة اليوم، ' || zone);
    perform test.sees($q$select 1 from class_sessions where id = 'z-l7' and held_at = 5$q$, 1, 'انعقدت اليوم، ' || zone);
    update class_sessions set held_at = 5, updated_at = test.now_ms() where id = 'z-l5';
    perform test.sees($q$select 1 from class_sessions where id = 'z-l5' and held_at is null$q$, 1, 'الغد لم يحن، ' || zone);
    perform test.allowed(test.push('class_attendance',
      '{"id":"z-la7","session_id":"z-l7","student_id":"z-s1","status":"present"}'), 'حضور اليوم، ' || zone);
    perform test.denied(test.push('class_attendance',
      '{"id":"z-la8","session_id":"z-l5","student_id":"z-s1","status":"present"}'), 'حضور الغد، ' || zone);
    perform test.logout();
    delete from class_attendance where id = 'z-la7';
  end loop;
  perform set_config('timezone', 'UTC', true);
end
$$;
-- وحضور الأفواج كذلك.
insert into sessions (id, created_at, updated_at, group_id, cycle_number, session_number, date, start_minutes,
                      end_minutes, status)
values ('z-se5', 1, 1, 'z-g1', 1, 3, test.today()::text, 600, 690, 'normal'),
       ('z-se6', 1, 1, 'z-g1', 1, 4, (test.today() + 1)::text, 600, 690, 'normal');
select test.login('z-acc-t1');
select test.allowed(test.push('attendance', '{"id":"z-at5","session_id":"z-se5","student_id":"z-s1","status":"present"}'),
  'حضور حصة اليوم');
select test.denied(test.push('attendance', '{"id":"z-at6","session_id":"z-se6","student_id":"z-s1","status":"present"}'),
  'لا حضور في حصة لم يحن يومها');
select test.logout();
-- ومن غيّرته الإدارة مسبقاً (غياب معلوم) لا يُرفض ما يرسله الأستاذ عنه.
insert into attendance (id, created_at, updated_at, session_id, student_id, status, method)
values ('z-at6', 1, 1, 'z-se6', 'z-s1', 'excused', 'manual');
select test.login('z-acc-t1');
select test.allowed(test.resend('attendance', 'z-at6', '{"status":"absent"}'), 'صف محفوظ لا يُرفض');
select test.sees($$select 1 from attendance where id = 'z-at6' and status = 'excused'$$, 1, 'والرخصة باقية');
select test.logout();

-- تغيّر البرنامج بعد الحصة: ما سجّله الأستاذ فيها يصل، والمحفوظ من موعدها ومادتها يبقى.
update class_periods set subject_id = 'z-sub2', updated_at = test.now_ms() - 11 * 86400000 where id like 'z-pa%';
select test.login('z-acc-t1');
select test.allowed(test.resend('class_sessions', 'z-l2', '{"held_at":6}'), 'حصة تُرسل بعد أن تغيّرت مادة خانتها');
select test.sees($$select 1 from class_sessions where id = 'z-l2' and held_at = 6 and subject_id = 'z-sub'$$, 1,
  'الحصة بمادتها يومها');
select test.allowed(test.lesson('z-l2', 'z-pa', 14, '{"held_at":6,"subject_id":"z-sub2"}'), 'نسخة الجهاز بالمادة الجديدة');
select test.sees($$select 1 from class_sessions where id = 'z-l2' and subject_id = 'z-sub'$$, 1, 'المادة المحفوظة تبقى');
select test.logout();
-- الخانات الآن للأستاذ الثاني: قبل 10 أيام خانات أول أمس، واليوم بقيتها. ومع كل تغيير سطر في السجل بوقته نفسه.
insert into audit_log (id, user_id, user_name, action, entity, entity_id, "before", "after", created_at, updated_at)
select 'z-log' || p.id, 'z-acc-owner', 'المدير', 'update', 'class_periods', p.id,
       (to_jsonb(p) || '{"subject_id":"z-sub"}')::text, (to_jsonb(p) || '{"teacher_id":"z-t2"}')::text, x.at, x.at
  from class_periods p, lateral (select test.now_ms()
    - case when p.weekday = extract(isodow from test.today() - 2) then 10 * 86400000 else 0 end as at) x
 where p.id like 'z-pa%';
update class_periods p set teacher_id = 'z-t2', updated_at = l.created_at from audit_log l where l.id = 'z-log' || p.id;
select test.login('z-acc-t1');
select test.allowed(test.resend('class_sessions', 'z-l2', '{"closed_at":7}'), 'حصته تُرسل بعد أن صارت الخانة لغيره');
select test.sees($$select 1 from class_sessions where id = 'z-l2' and closed_at = 7 and teacher_id = 'z-t1'$$, 1,
  'وهي باقية باسمه');
select test.allowed(test.lesson('z-l10', 'z-pa', 6, '{"held_at":8,"subject_id":"z-sub2"}'), 'حصة درّسها دون اتصال قبل التغيير');
select test.sees($$select 1 from class_sessions where id = 'z-l10' and held_at = 8 and subject_id = 'z-sub'$$, 1,
  'بمادة الخانة يومها');
select test.allowed(test.push('class_attendance', '{"id":"z-la10","session_id":"z-l10","student_id":"z-s1","status":"present"}'),
  'ومعها حضورها');
select test.denied(test.lesson('z-l11', 'z-pa', 9), 'حصة بعد أن انتقلت الخانة');
select test.allowed(test.push('audit_log', jsonb_build_object('id', 'z-log-t', 'user_id', 'z-acc-t1', 'entity', 'class_periods',
    'entity_id', 'z-pb' || extract(isodow from test.today() - 4), 'before', '{"teacher_id":"z-t1","subject_id":"z-sub"}',
    'created_at', test.now_ms())), 'سطر من الأستاذ في السجل');
select test.denied(test.lesson('z-l12', 'z-pb', 4), 'ما كانت عليه الخانة من سجل الإدارة وحده');
select test.logout();
-- وصل التغيير وانقطع الإرسال قبل سطره في السجل؛ ثم وصل السطر، ولم تكن الخانة له.
update class_periods set updated_at = test.now_ms() where id = 'z-pb' || extract(isodow from test.today() - 5);
select test.login('z-acc-t1');
select test.allowed(test.lesson('z-l13', 'z-pb', 12), 'حصة سبقت تغييراً لم يصل سطره بعد');
select test.logout();
insert into audit_log (id, user_id, user_name, action, entity, entity_id, "before", created_at, updated_at)
select 'z-log-b', 'z-acc-owner', 'المدير', 'update', 'class_periods', p.id, to_jsonb(p)::text, p.updated_at, p.updated_at
  from class_periods p where p.id = 'z-pb' || extract(isodow from test.today() - 5);
select test.login('z-acc-t1');
select test.denied(test.lesson('z-l14', 'z-pb', 5), 'والسطر يقول إنها لغيره');
select test.logout();

-- ---- محادثة جديدة كما يرسلها تطبيقا الأستاذ والوليّ: الغرفة ثم عضواها ثم الرسالة
do $$
declare
  me text;
  other text;
begin
  foreach me in array array['z-acc-t1', 'z-acc-p1'] loop
    other := case me when 'z-acc-t1' then 'z-acc-p1' else 'z-acc-t1' end;
    perform test.login(me);
    perform test.allowed(test.push('chat_rooms', jsonb_build_object('id', me || '-r', 'type', 'private', 'created_by', me)), me || ': غرفة');
    perform test.allowed(test.push('chat_members', jsonb_build_object('id', me || '-m1', 'room_id', me || '-r', 'user_id', me,
      'user_role', app.role())), me || ': منشئ الغرفة عضو فيها');
    perform test.allowed(test.push('chat_members', jsonb_build_object('id', me || '-m2', 'room_id', me || '-r', 'user_id', other,
      'user_role', case app.role() when 'teacher' then 'parent' else 'teacher' end)), me || ': من يراسله');
    perform test.allowed(test.push('chat_messages', jsonb_build_object('id', me || '-msg', 'room_id', me || '-r', 'sender_id', me,
      'sender_role', app.role(), 'content', 'السلام عليكم')), me || ': رسالة');
    perform test.logout();
    perform test.login(other);
    perform test.sees(format('select 1 from chat_messages where id = %L', me || '-msg'), 1, me || ': الرسالة وصلت');
    perform test.logout();
    perform test.login('z-acc-t2');
    perform test.sees(format('select 1 from chat_members where room_id = %L', me || '-r'), 0, 'أعضاء الغرفة لأهلها');
    perform test.denied(test.push('chat_members', jsonb_build_object('id', me || '-m3', 'room_id', me || '-r', 'user_id', 'z-acc-t2',
      'user_role', 'teacher')), 'لا يدخل غرفة لم ينشئها');
    perform test.logout();
  end loop;
end
$$;

-- ---- الملاحظة بين الأستاذ والوليّ
insert into student_notes (id, created_at, updated_at, student_id, teacher_id, kind, body)
values ('z-nt', test.now_ms() - 10 * 86400000, 1, 'z-s1', 'z-t1', 'praise', 'أحسن');
select test.login('z-acc-p1');
select test.allowed(test.resend('student_notes', 'z-nt', '{"read_at":7}'), 'الوليّ يعلّم الملاحظة مقروءة');
select test.sees($$select 1 from student_notes where id = 'z-nt' and read_at = 7$$, 1, 'القراءة محفوظة');
select test.denied(test.resend('student_notes', 'z-nt', '{"body":"غيره"}'), 'الوليّ لا يغيّر الملاحظة');
select test.denied(test.push('student_notes', jsonb_build_object('id', 'z-nt2', 'student_id', 'z-s1', 'teacher_id', 'z-t1',
  'kind', 'praise', 'created_at', test.now_ms())), 'الوليّ لا يكتب ملاحظة');
select test.logout();
update student_notes set hidden_at = 8 where id = 'z-nt';
select test.login('z-acc-t1');
select test.allowed(test.resend('student_notes', 'z-nt', '{"read_at":null,"hidden_at":null}'),
  'نسخة الأستاذ من ملاحظته لا تُرفض');
select test.sees($$select 1 from student_notes where id = 'z-nt' and read_at = 7 and hidden_at = 8$$, 1,
  'القراءة والإخفاء باقيان');
select test.logout();

-- ---- وقت جهاز الأستاذ والوليّ لا يسبق وقت الخادم: تعديل الإدارة بعده ينفذ
select test.login('z-acc-t1');
select test.allowed($$update attendance set status = 'absent', updated_at = test.now_ms() + 300000 where id = 'z-at5'$$,
  'حضور من جهاز ساعته متقدمة');
select test.logout();
select test.login('z-acc-owner');
select test.allowed($$update attendance set status = 'present', updated_at = test.now_ms() where id = 'z-at5'$$,
  'تصحيح الإدارة بعده يُطبَّق');
select test.logout();
select test.login('z-acc-p1');
select test.allowed(test.resend('chat_members', 'z-m1', jsonb_build_object('last_read_at', 9, 'updated_at', test.now_ms() + 80000000)),
  'قراءة من هاتف ساعته متقدمة');
select test.expect((select updated_at <= test.now_ms() from chat_members where id = 'z-m1'), 'وقتها وقت الخادم');
select test.logout();

-- ---- بقية ما يكتبه تطبيقا الأستاذ والوليّ على صف محفوظ، بالصيغة التي يرسلانها
insert into notifications (id, created_at, updated_at, user_id, sender_id, title, body, kind)
values ('z-n2', 1, 1, 'z-acc-t1', 'z-acc-owner', 'عنوان', 'نص', 'info'), ('z-n3', 1, 1, 'z-acc-p1', 'z-acc-owner', 'عنوان', 'نص', 'info');
insert into group_files (id, created_at, updated_at, group_id, title, file_name, size_bytes, uploaded_by)
values ('z-gf', 1, 1, 'z-g1', 'درس', 'a.pdf', 1, 'z-t1');
do $$
declare
  w record;
begin
  for w in select * from (values
      ('z-acc-t1', 'attendance', 'z-at5', '{"status":"absent"}'),
      ('z-acc-t1', 'class_sessions', 'z-l10', '{"teacher_status":"present"}'),
      ('z-acc-t1', 'class_attendance', 'z-la10', '{"status":"absent"}'),
      ('z-acc-t1', 'class_attendance', 'z-la10', '{"deleted_at":5}'),
      ('z-acc-t1', 'grades', 'z-own', '{"score":12}'),
      ('z-acc-t1', 'group_files', 'z-gf', '{"file_url":"groups/z-g1/a.pdf"}'),
      ('z-acc-t1', 'notifications', 'z-n2', '{"read_at":5}'),
      ('z-acc-t1', 'user_accounts', 'z-acc-t1', '{"must_change_password":false}'),
      ('z-acc-t1', 'chat_rooms', 'z-acc-t1-r', '{"last_message_at":5}'),
      ('z-acc-t1', 'chat_members', 'z-m2', '{"last_read_at":5}'),
      ('z-acc-t1', 'chat_messages', 'z-acc-t1-msg', '{"attachment_url":"chat/z/a.pdf"}'),
      ('z-acc-p1', 'notifications', 'z-n3', '{"read_at":5}'),
      ('z-acc-p1', 'user_accounts', 'z-acc-p1', '{"must_change_password":false}'),
      ('z-acc-p1', 'chat_rooms', 'z-acc-p1-r', '{"last_message_at":5}'),
      ('z-acc-p1', 'chat_messages', 'z-acc-p1-msg', '{"attachment_url":"chat/z/a.pdf"}'),
      ('z-acc-p1', 'chat_messages', 'z-acc-p1-msg', '{"deleted_at":5}')) x(acc, tbl, id, change) loop
    perform test.login(w.acc);
    perform test.allowed(test.resend(w.tbl, w.id, w.change::jsonb), w.acc || ' ' || w.tbl || ' ' || w.change);
    perform test.logout();
    perform test.expect(test.copy(w.tbl, w.id) @> w.change::jsonb, w.acc || ' ' || w.tbl || ' محفوظ ' || w.change);
  end loop;
end
$$;

-- ---- طلبات التسجيل: عدد معقول للحساب
insert into join_requests (id, created_at, updated_at, source, subject_id, student_id, parent_id, contact_name, phone,
                           note, status)
select 'z-j' || i, 1, 1, 'parent', 'z-sub', 'z-s1', 'z-p1', '', '', '', 'pending' from generate_series(1, 28) i;
select test.login('z-acc-p1');
select test.allowed(
  $$insert into join_requests (id, created_at, updated_at, source, subject_id, student_id, parent_id, contact_name, phone,
                               note, status)
    values ('z-j30', 1, 1, 'parent', 'z-sub', 'z-s1', 'z-p1', '', '', repeat('م', 900), 'pending')$$, 'الطلب الثلاثون');
select test.sees($$select 1 from join_requests where id = 'z-j30' and length(note) = 300$$, 1, 'ملاحظة الطلب 300 حرف');
select test.denied(
  $$insert into join_requests (id, created_at, updated_at, source, subject_id, student_id, parent_id, contact_name, phone,
                               note, status)
    values ('z-j31', 1, 1, 'parent', 'z-sub', 'z-s1', 'z-p1', '', '', '', 'pending')$$, 'لا أكثر من 30 طلباً منتظراً');
select test.logout();

-- ===========================================================================
-- A3. دوال الزائر
-- ===========================================================================

-- المحتوى العام: بلا هاتف ولا بريد ولا اسم شخص ولا معرّف فوج.
select set_config('role', 'anon', false);
do $$
declare
  c jsonb := public.public_catalog();
begin
  perform test.expect((select array_agg(k order by k) from jsonb_object_keys(c) k)
    = array['activities', 'groups', 'school', 'subjects'], 'حقول المحتوى العام');
  perform test.expect(not exists (
    select 1 from jsonb_array_elements(c -> 'groups') g, jsonb_object_keys(g) k
     where k not in ('subject_id', 'number', 'slots')), 'حقول الأفواج العامة');
  perform test.expect(not exists (
    select 1 from jsonb_array_elements(c -> 'subjects') g, jsonb_object_keys(g) k
     where k not in ('id', 'name', 'level', 'price_min', 'price_max')), 'حقول المواد العامة');
  perform test.expect(not exists (
    select 1 from jsonb_array_elements(c -> 'activities') g, jsonb_object_keys(g) k
     where k not in ('id', 'title', 'body', 'date', 'image')), 'حقول النشاطات العامة');
  perform test.expect(c::text !~ '(0770900|0550900|0660900|school[.]local|أستاذ أول|وليّ أول)',
    'لا بيانات أشخاص في المحتوى العام');
end
$$;
-- طلبات الزوار: حدّ لكل رقم وحدّ للمدرسة، مهما تغيّرت البيانات.
do $$
declare
  answers text[] := '{}';
  i int;
begin
  for i in 1..40 loop
    answers := answers || public.submit_visit_request('z-sub', 'اسم ' || i, '05509' || lpad(i::text, 5, '0'), 'نص ' || i);
  end loop;
  perform test.expect((select count(*) from unnest(answers) a where a = 'ok') <= 30, 'حدّ طلبات الزوار في الساعة');
  perform test.expect(answers[40] = 'busy', 'بعد الحدّ: أعد المحاولة لاحقاً');
end
$$;
-- الفعاليات لا يبلغها الزائر.
select test.denied($$select public.register_event_hold('z-own', 'z-s1', gen_random_uuid()::text)$$, 'الزائر لا يسجّل في فعالية');
select test.denied($$select public.cancel_event_hold('z-own', 'z-s1')$$, 'الزائر لا يلغي تسجيلاً');
select test.denied($$select public.event_seats_left(array['z-own'])$$, 'الزائر لا يسأل عن الأماكن');
select test.logout();
-- وللوليّ في أبنائه وحدهم.
select test.login('z-acc-p1');
do $$
begin
  perform test.expect(public.register_event_hold('z-own', 'z-s2', gen_random_uuid()::text) = 'denied', 'ليس ابنه');
  perform test.expect(public.cancel_event_hold('z-own', 'z-s2') = 'not_found', 'تسجيل ابن غيره لا يُلغى ولا يُكشف');
end
$$;
select test.logout();

-- استعادة كلمة السر: عدد المحاولات محدود لكل عنوان، وللمدرسة كلها وإن تغيّر العنوان والاسم والرقم.
-- بديل pg_net: دونه يتوقف الطلب قبل البحث عن الحساب.
create schema net;
create function net.http_post(url text, headers jsonb, body jsonb, timeout_milliseconds int) returns bigint
language sql as 'select 1::bigint';
delete from app.recovery_attempts;
select set_config('role', 'anon', false);
do $$
declare
  answer text;
  i int;
  url text := 'https://aaaaaaaaaaaaaaaaaaaa.supabase.co';
begin
  perform set_config('request.headers', '{"cf-connecting-ip":"10.0.0.1"}', true);
  for i in 1..20 loop
    answer := public.request_password_recovery('اسم ' || i, '0550900001', url);
    perform test.expect(answer = 'sent', 'محاولة ' || i || ': ' || answer);
  end loop;
  perform test.expect(public.request_password_recovery('أستاذ أول', '0770900001', url) = 'busy', 'بعد 20 محاولة من عنوان واحد');
  perform set_config('request.headers', '{"x-forwarded-for":"10.0.0.2, 10.9.9.9"}', true);
  perform test.expect(public.request_password_recovery('أستاذ أول', '0770900001', url) <> 'busy', 'عنوان آخر لا يتأثر');
  for i in 1..80 loop
    perform set_config('request.headers', format('{"cf-connecting-ip":"10.1.0.%s"}', i), true);
    perform public.request_password_recovery('اسم', '05509' || lpad(i::text, 5, '0'), url);
  end loop;
  perform set_config('request.headers', '{"cf-connecting-ip":"10.2.0.1"}', true);
  perform test.expect(public.request_password_recovery('اسم', '0550900001', url) = 'busy', 'حدّ المدرسة كلها');
  perform set_config('request.headers', '', true);
end
$$;
select test.logout();
select test.expect(not exists (select 1 from app.recovery_attempts where who like '%10.%'), 'العناوين محفوظة مجزّأة');
-- نافذة جديدة: يعود الطلب ممكناً.
update app.recovery_attempts set bucket = bucket - 1;
select set_config('role', 'anon', false);
select test.expect(
  public.request_password_recovery('أستاذ أول', '0770900001', 'https://aaaaaaaaaaaaaaaaaaaa.supabase.co') = 'sent',
  'الطلب الصحيح بعد انتهاء النافذة');
select test.logout();
drop schema net cascade;

-- الرمز: يعمل مرة واحدة، وفي مدته، ونجاح طلب يُبطل بقية طلبات الحساب ويغلق جلساته.
create table auth.sessions (id text primary key, user_id text);
insert into auth.sessions values ('z-ses1', 'z-acc-t1'), ('z-ses2', 'z-acc-t1'), ('z-ses3', 'z-acc-t2');
do $$
declare
  t1 text := repeat('a', 64);
  t2 text := repeat('b', 64);
  t3 text := repeat('c', 64);
  r1 uuid; r2 uuid; r3 uuid;
  bad jsonb; old jsonb; done jsonb; second jsonb;
begin
  insert into app.password_recovery (account_id, token_hash) values ('z-acc-t1', encode(sha256(convert_to(t1, 'UTF8')), 'hex')) returning id into r1;
  insert into app.password_recovery (account_id, token_hash) values ('z-acc-t1', encode(sha256(convert_to(t2, 'UTF8')), 'hex')) returning id into r2;
  insert into app.password_recovery (account_id, token_hash, created_at)
  values ('z-acc-t2', encode(sha256(convert_to(t3, 'UTF8')), 'hex'), now() - interval '8 days') returning id into r3;
  set local role anon;
  bad := public.complete_password_recovery(r1, t2, 'Temp2345');
  old := public.complete_password_recovery(r3, t3, 'Temp2345');
  done := public.complete_password_recovery(r1, t1, 'Temp2345');
  second := public.complete_password_recovery(r2, t2, 'Temp2345');
  reset role;
  perform test.expect(bad = '{"error":"invalid"}', 'رمز طلب آخر لا يصلح');
  perform test.expect(old = '{"error":"invalid"}', 'رمز انتهت مدته');
  perform test.expect((done ->> 'ok')::boolean, 'الرمز الصحيح');
  perform test.expect(second = '{"error":"invalid"}', 'طلب آخر للحساب نفسه بطل');
  perform test.expect((select array_agg(id) from auth.sessions) = array['z-ses3'], 'جلسات صاحب الحساب وحده أُغلقت');
end
$$;
drop table auth.sessions;

-- ===========================================================================
-- A4. التخزين: بديل محلي لمخطط storage بأعمدته التي تقرؤها القواعد
-- ===========================================================================

create schema storage;
create table storage.buckets (id text primary key, name text, public boolean default false,
                              file_size_limit bigint, allowed_mime_types text[]);
create table storage.objects (bucket_id text, name text, owner text, metadata jsonb, primary key (bucket_id, name));
alter table storage.objects enable row level security;
grant usage on schema storage to authenticated, anon;
grant select, insert, update, delete on storage.objects to authenticated, anon;
insert into storage.buckets (id, name) values ('photos', 'photos'), ('files', 'files');
select app.apply_storage_rules();
select app.apply_storage_rules();

select test.same_list('قواعد التخزين',
  array(select polname::text from pg_policy where polrelid = 'storage.objects'::regclass),
  array['school_read', 'school_photos_write', 'school_photos_update', 'school_files_write']);
select test.expect((select bool_and(not public and allowed_mime_types is not null
    and not allowed_mime_types && array['text/html', 'image/svg+xml', 'application/javascript', '*/*'])
  from storage.buckets), 'المخزنان خاصان وأنواع ملفاتهما محددة');

insert into storage.objects (bucket_id, name, owner)
select split_part(p, ':', 1), split_part(p, ':', 2), 'z-acc-owner' from unnest(array[
  'photos:school/logo-1.jpg', 'photos:students/z-s1-17000.jpg', 'photos:students/z-s2-17000.jpg',
  'photos:teachers/z-t1-17000.jpg', 'photos:teachers/z-t2-17000.jpg', 'photos:expenses/z-own-17000.jpg',
  'files:groups/z-g1/f.pdf', 'files:groups/z-g2/f.pdf', 'files:chat/z-room/z-msg.pdf', 'files:chat/z-other/m.pdf',
  'files:notice/a.txt']) p;
insert into storage.objects (bucket_id, name, owner) values ('files', 'groups/z-g2/old.pdf', 'z-acc-t1');

-- ما يقرؤه حساب، وما يقدر على رفعه أو الكتابة فوقه من المسارات نفسها.
create function test.reads(p_acc text) returns text[] language plpgsql as $$
declare
  seen text[];
begin
  perform test.login(p_acc);
  select coalesce(array_agg(name), '{}') into seen from storage.objects;
  perform test.logout();
  return seen;
end
$$;
create function test.writes(p_acc text) returns text[] language plpgsql as $$
declare
  p text;
  n int;
  done text[] := '{}';
begin
  perform test.login(p_acc);
  foreach p in array array['photos:school/n-1.jpg', 'photos:students/z-s1-2.jpg', 'photos:teachers/z-t1-2.jpg',
                           'photos:expenses/e-2.jpg', 'photos:other/x.jpg', 'files:groups/z-g1/n.pdf',
                           'files:groups/z-g2/n.pdf', 'files:chat/z-room/n.pdf', 'files:chat/z-other/n.pdf',
                           'files:other/x.txt'] loop
    begin
      insert into storage.objects (bucket_id, name, owner) values (split_part(p, ':', 1), split_part(p, ':', 2), p_acc);
      done := done || ('+' || split_part(p, ':', 2));
    exception when insufficient_privilege then null;
    end;
  end loop;
  foreach p in array array['photos:school/logo-1.jpg', 'photos:students/z-s1-17000.jpg', 'photos:expenses/z-own-17000.jpg',
                           'files:groups/z-g1/f.pdf', 'files:chat/z-room/z-msg.pdf'] loop
    begin
      update storage.objects set metadata = '{}' where bucket_id = split_part(p, ':', 1) and name = split_part(p, ':', 2);
      get diagnostics n = row_count;
      if n > 0 then done := done || ('=' || split_part(p, ':', 2)); end if;
    exception when insufficient_privilege then null;
    end;
  end loop;
  delete from storage.objects;
  get diagnostics n = row_count;
  if n > 0 then done := done || 'حذف'::text; end if;
  perform test.logout();
  delete from storage.objects where name ~ '(/n[-.]|-2[.]jpg|^other/)';
  return done;
end
$$;

-- z-t2 يدرّس الآن في قسم ابنه (z-pe3)، فبطاقته وصورته ظاهرتان له.
select test.same_list('الوليّ يقرأ الملفات', test.reads('z-acc-p1'),
  array['school/logo-1.jpg', 'students/z-s1-17000.jpg', 'teachers/z-t1-17000.jpg', 'teachers/z-t2-17000.jpg',
        'groups/z-g1/f.pdf', 'chat/z-room/z-msg.pdf', 'notice/a.txt']);
select test.same_list('وليّ آخر يقرأ الملفات', test.reads('z-acc-p2'),
  array['school/logo-1.jpg', 'students/z-s2-17000.jpg', 'teachers/z-t2-17000.jpg', 'groups/z-g2/f.pdf',
        'groups/z-g2/old.pdf', 'notice/a.txt']);
select test.same_list('الأستاذ يقرأ الملفات', test.reads('z-acc-t1'),
  array['school/logo-1.jpg', 'students/z-s1-17000.jpg', 'teachers/z-t1-17000.jpg', 'groups/z-g1/f.pdf',
        'chat/z-room/z-msg.pdf', 'notice/a.txt', 'groups/z-g2/old.pdf']);
select test.same_list('الحساب المعطَّل يقرأ الملفات', test.reads('z-acc-off'), '{}');
select test.same_list('جلسة بلا حساب تقرأ الملفات', test.reads('z-nobody'), '{}');
update workers set permissions = '{}', updated_at = 30 where id = 'z-w1';
select test.same_list('عامل بلا صلاحية يقرأ الملفات', test.reads('z-acc-w1'), array['school/logo-1.jpg', 'notice/a.txt']);
select test.same_list('عامل بلا صلاحية يكتب', test.writes('z-acc-w1'), '{}');
update workers set permissions = '{"students":["view","add"],"expenses":["view","edit"]}', updated_at = 31 where id = 'z-w1';
select test.same_list('عامل التلاميذ والمصاريف يقرأ', test.reads('z-acc-w1'),
  array['school/logo-1.jpg', 'students/z-s1-17000.jpg', 'students/z-s2-17000.jpg', 'expenses/z-own-17000.jpg', 'notice/a.txt']);
select test.same_list('عامل التلاميذ والمصاريف يكتب', test.writes('z-acc-w1'),
  array['+students/z-s1-2.jpg', '+expenses/e-2.jpg', '=students/z-s1-17000.jpg', '=expenses/z-own-17000.jpg']);
select test.same_list('الوليّ يكتب', test.writes('z-acc-p1'), array['+chat/z-room/n.pdf']);
select test.same_list('الأستاذ يكتب', test.writes('z-acc-t1'), array['+groups/z-g1/n.pdf', '+chat/z-room/n.pdf']);
select test.same_list('الحساب المعطَّل يكتب', test.writes('z-acc-off'), '{}');
select test.expect(cardinality(test.reads('z-acc-owner')) = 12, 'صاحب المدرسة يقرأ الملفات كلها');
select test.expect(cardinality(test.writes('z-acc-owner')) = 13, 'صاحب المدرسة يكتب في المخزنين، ولا حذف ولا كتابة فوق ملف');
select set_config('role', 'anon', false);
select test.sees('select 1 from storage.objects', 0, 'الزائر لا يقرأ ملفاً');
select test.denied($$insert into storage.objects (bucket_id, name, owner) values ('files', 'other/z', null)$$, 'الزائر لا يرفع ملفاً');
select test.logout();

rollback;
