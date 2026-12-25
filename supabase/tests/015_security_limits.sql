-- حدود الاستعمال وسجل أحداث الأمان (0027). بياناته بالبادئة q- وداخل معاملة تُلغى في آخره.
begin;

create or replace function test.q_expect(ok boolean, msg text) returns void language plpgsql as $$
begin
  if not coalesce(ok, false) then
    raise exception 'FAILED: %', msg;
  end if;
end $$;

-- تُرفض بالرمز [code] تحديداً.
create or replace function test.q_refused(statement text, code text, label text) returns void
language plpgsql as $$
begin
  begin
    execute statement;
  exception when others then
    if sqlstate <> code then
      raise exception '[%] رُفضت بالرمز % (%) والمتوقع %', label, sqlstate, sqlerrm, code;
    end if;
    return;
  end;
  raise exception '[%] نجحت عملية ممنوعة', label;
end $$;
grant execute on all functions in schema test to authenticated, anon;

insert into subjects (id, created_at, updated_at, name, monthly_price) values ('q-sub', 1, 1, 'مادة', 1000);
insert into teachers (id, created_at, updated_at, name, phone, email, rate_per_student, qr_code)
values ('q-t', 1, 1, 'أستاذ', '0770500001', 'q-t@school.local', 1000, 'T-Q00000001');
insert into parents (id, created_at, updated_at, phone, email, name)
values ('q-p', 1, 1, '0550500001', 'q-p@school.local', 'وليّ');
insert into workers (id, created_at, updated_at, name, phone, email, qr_code, expected_start_minutes,
                     expected_end_minutes, full_day_wage, half_day_wage, weekly_schedule, permissions)
values ('q-w', 1, 1, 'عامل', '0660500001', 'q-w@school.local', 'W-Q00000001', 0, 0, 0, 0, '{}',
        '{"receive_money":["use"],"payments":["view","add","edit"],"students":["view"],"expenses":["view","add"]}');
insert into students (id, created_at, updated_at, first_name, last_name, parent_phone, uses_transport,
                      transport_price, qr_code, parent_account_id)
values ('q-s', 1, 1, 'ابن', 'أول', '0550500001', false, 0, 'S-Q00000001', 'q-p');
insert into groups (id, created_at, updated_at, number, subject_id, teacher_id, sessions_per_cycle,
                    current_cycle_number)
values ('q-g', 1, 1, 950, 'q-sub', 'q-t', 8, 1);
insert into group_students (id, created_at, updated_at, group_id, student_id, joined_at, joined_at_cycle_number,
                            joined_at_session_number, monthly_price, discount_type, discount_value)
values ('q-gs', 1, 1, 'q-g', 'q-s', 1, 1, 1, 1000, 'none', 0);
insert into user_accounts (id, created_at, updated_at, email, role, entity_id, display_name, must_change_password)
values ('q-acc-o', 1, 1, 'q-o@school.local', 'owner', null, 'المدير', false),
       ('q-acc-w', 1, 1, 'q-w@school.local', 'worker', 'q-w', 'عامل', false),
       ('q-acc-t', 1, 1, 'q-t@school.local', 'teacher', 'q-t', 'أستاذ', false),
       ('q-acc-p', 1, 1, 'q-p@school.local', 'parent', 'q-p', 'وليّ', false);

-- ---------------------------------------------------------------------------
-- المبالغ والنقاط
-- ---------------------------------------------------------------------------

create function test.q_pay(p_id text, p_amount bigint) returns text language sql as $$
  select format('insert into payments select * from jsonb_populate_record(null::payments, %L::jsonb)',
    (select jsonb_object_agg(a.attname, case when a.atttypid = 'bigint'::regtype then '1'::jsonb
                                             when a.atttypid = 'boolean'::regtype then 'false'::jsonb
                                             else '"x"'::jsonb end)
       from pg_attribute a where a.attrelid = 'payments'::regclass and a.attnum > 0 and a.attnotnull)
    || jsonb_build_object('id', p_id, 'amount', p_amount, 'student_id', 'q-s', 'received_by', 'q-acc-w'))
$$;
grant execute on function test.q_pay(text, bigint) to authenticated;

select test.login('q-acc-w');
select test.allowed(test.q_pay('q-pay', 2500), 'دفعة عادية');
select test.q_refused(test.q_pay('q-neg', -2500), '23514', 'دفعة سالبة');
select test.q_refused(test.q_pay('q-huge', 9000000000000), '23514', 'دفعة ضخمة');
select test.q_refused($$update payments set amount = -1, updated_at = 5 where id = 'q-pay'$$, '23514', 'تحويل دفعة إلى سالبة');
select test.allowed($$update payments set amount = 2000, updated_at = 6 where id = 'q-pay'$$, 'تصحيح دفعة');
select test.logout();
-- وصاحب المدرسة كذلك: لا معنى لمبلغ سالب من أحد.
select test.login('q-acc-o');
select test.q_refused(test.q_pay('q-neg2', -1), '23514', 'دفعة سالبة من المالك');
select test.logout();
-- صف قديم بمبلغ غير صالح يبقى قابلاً لتعديل غيره.
update payments set amount = -7 where id = 'q-pay';
select test.login('q-acc-w');
select test.allowed($$update payments set note = 'ملاحظة', updated_at = 9 where id = 'q-pay'$$, 'تعديل ملاحظة صف قديم');
select test.logout();
-- الوليّ لا يكتب دفعة بأي مبلغ، ولا يعلّم دفعة.
select test.login('q-acc-p');
select test.denied(test.q_pay('q-parent', 2500), 'الوليّ لا يسجّل دفعة');
select test.denied($$update payments set amount = 1, updated_at = 99 where id = 'q-pay'$$, 'الوليّ لا يغيّر دفعة');
select test.logout();
select test.q_expect((
  select count(*) from unnest(array['payments', 'registration_fees', 'expenses', 'event_payments', 'event_expenses',
                                    'class_fee_payments', 'class_teacher_payments', 'teacher_payments',
                                    'staff_debts']) t
   where exists (select 1 from pg_trigger g
                  where g.tgrelid = format('public.%I', t)::regclass and g.tgname = 'trg_check_amount')) = 9,
  'كل جدول نقود له فحص المبلغ');

create function test.q_grade(p_id text, p_score text, p_max text) returns text language sql as $$
  select format('insert into grades select * from jsonb_populate_record(null::grades, %L::jsonb)',
    (select jsonb_object_agg(a.attname, case when a.atttypid = 'bigint'::regtype then '1'::jsonb
                                             when a.atttypid = 'boolean'::regtype then 'false'::jsonb
                                             else '"x"'::jsonb end)
       from pg_attribute a where a.attrelid = 'grades'::regclass and a.attnum > 0 and a.attnotnull)
    || jsonb_build_object('id', p_id, 'score', p_score, 'max_score', p_max, 'student_id', 'q-s', 'group_id', 'q-g',
                          'teacher_id', 'q-t', 'created_by', 'q-acc-t'))
$$;
grant execute on function test.q_grade(text, text, text) to authenticated;
select test.login('q-acc-t');
select test.allowed(test.q_grade('q-gr', '14.5', '20'), 'نقطة عادية');
select test.allowed(test.q_grade('q-gr0', '0', '20'), 'صفر');
select test.q_refused(test.q_grade('q-gr1', '-900', '20'), '23514', 'نقطة سالبة');
select test.q_refused(test.q_grade('q-gr2', '900', '20'), '23514', 'نقطة فوق السلّم');
select test.q_refused(test.q_grade('q-gr3', 'NaN', '20'), '23514', 'نقطة ليست عدداً');
select test.q_refused(test.q_grade('q-gr4', '1', '0'), '23514', 'سلّم صفر');
select test.q_refused($$update grades set score = 21, updated_at = 9 where id = 'q-gr'$$, '23514', 'تعديل فوق السلّم');
select test.logout();

-- ---------------------------------------------------------------------------
-- حدّ الكتابة
-- ---------------------------------------------------------------------------

create function test.q_logs(p_acc text, p_tag text, p_n int, p_size int) returns text language sql as $$
  select format('insert into audit_log (id, user_id, user_name, action, entity, entity_id, "after", created_at, updated_at) '
                'select %L || i, %L, ''x'', ''update'', ''grades'', ''e'', repeat(''a'', %s), 1, 1 from generate_series(1, %s) i',
                p_tag, p_acc, p_size, p_n)
$$;
grant execute on function test.q_logs(text, text, int, int) to authenticated;

delete from app.write_budget;
delete from app.security_events;
delete from notifications where kind = 'security_alert';
select test.login('q-acc-p');
select test.allowed(test.q_logs('q-acc-p', 'a', 100, 50), 'دفعة عادية من الوليّ');
select test.allowed(test.q_logs('q-acc-p', 'b', 300, 50), 'وأخرى');
select test.logout();
select test.q_expect(not exists (select 1 from app.security_events), 'العمل العادي لا يُنبَّه إليه');
select test.login('q-acc-p');
select test.allowed(test.q_logs('q-acc-p', 'c', 100, 50), 'اقتراب من الحد');
select test.q_refused(test.q_logs('q-acc-p', 'd', 5000, 50), 'PT429', 'إغراق بالأسطر');
select test.q_refused(test.q_logs('q-acc-p', 'e', 1, 5000000), 'PT429', 'سطر بخمسة ميغابايت');
select test.logout();
select test.q_expect((select count(*) from audit_log where user_id = 'q-acc-p') = 500, 'المرفوض لم يُحفظ منه شيء');
select test.q_expect((select count(*) from app.security_events where kind = 'write_flood' and account_id = 'q-acc-p'
                        and role = 'parent' and alerted) = 1, 'الاقتراب من الحد مسجَّل مرة');
select test.q_expect((select count(*) from notifications where kind = 'security_alert' and user_id = 'q-acc-o') = 1,
  'وصاحب المدرسة يصله تنبيه');
-- وبالتعديل: صفوف قليلة بنصوص كبيرة.
delete from app.write_budget;
insert into notifications (id, created_at, updated_at, user_id, title, body, kind)
values ('q-n', 1, 1, 'q-acc-p', 'ع', 'ن', 'info');
select test.login('q-acc-p');
select test.q_refused(
  $$update chat_members set user_role = repeat('a', 5000000) where false;
    update notifications set read_at = 1, updated_at = updated_at + 1 where id = 'q-n';
    insert into notifications (id, created_at, updated_at, user_id, sender_id, title, body, kind)
    select 'q-f' || i, 1, 1, 'q-acc-o', 'q-acc-p', 'x', repeat('x', 20000), 'info' from generate_series(1, 300) i$$,
  'PT429', 'إغراق صاحب المدرسة بالإشعارات');
select test.allowed($$update notifications set read_at = 1, updated_at = 5 where id = 'q-n'$$, 'والقراءة العادية تبقى');
select test.logout();
-- الأستاذ له مجال أوسع بكثير (دخول فوج كامل لسنة)، وله حد.
delete from app.write_budget;
select test.login('q-acc-t');
select test.allowed(test.q_logs('q-acc-t', 't', 6000, 200), 'إدخال سنة كاملة من هاتف الأستاذ');
select test.q_refused(test.q_logs('q-acc-t', 'u', 20000, 200), 'PT429', 'ولا يملأ القاعدة');
select test.logout();
-- والموظفون بلا حد.
select test.login('q-acc-w');
select test.allowed(test.q_logs('q-acc-w', 'w', 20000, 50), 'أول مزامنة كبيرة من جهاز الإدارة');
select test.logout();
select test.q_expect(not exists (select 1 from app.write_budget where account_id = 'q-acc-w'), 'الموظف لا يُعدّ');

-- ---------------------------------------------------------------------------
-- عدّادات دوال الخادم
-- ---------------------------------------------------------------------------

select test.q_expect(server_count('assistant:a', 600, 1) = 1 and server_count('assistant:a', 600, 1) = 2
                 and server_count('assistant:a', 600, 0) = 2, 'العدّاد يزيد ويُقرأ');
select test.q_expect(server_count('assistant:b', 600, 0) = 0 and server_count('assistant:a', 86400, 0) = 0,
  'لكل مفتاح ونافذة عدّادها');
insert into app.use_counts values ('old', now() - interval '1 second', 9);
select test.q_expect(server_count('assistant:a', 600, 1) = 3, 'والعدّاد يكمل');
select test.q_expect(not exists (select 1 from app.use_counts where key = 'old'), 'النوافذ المنتهية تُزال');
select test.q_refused('select server_count(''x'', 5, 1)', '22023', 'نافذة غير صالحة');
select test.login('q-acc-o');
select test.denied('select server_count(''x'', 600, 1)', 'العدّاد لمفتاح الخادم وحده');
select test.denied('select server_security_event(''write_flood'', ''q-acc-o'', ''{}'')', 'والسجل كذلك');
select test.denied('select * from app.security_events', 'ولا يُقرأ من التطبيق');
select test.denied('select * from app.use_counts', 'ولا العدّادات');
select test.logout();

-- ---------------------------------------------------------------------------
-- سجل الأحداث والتنبيه
-- ---------------------------------------------------------------------------

delete from app.security_events;
delete from notifications where kind = 'security_alert';
select server_security_event('password_guessing', 'q-acc-t', '{"misses": 5}');
select server_security_event('password_guessing', 'q-acc-t', '{"misses": 6}');
select server_security_event('forbidden_call', 'q-acc-w', '{"function": "provision-account"}');
select test.q_expect((select count(*) from app.security_events) = 3, 'كل حدث مسجَّل');
select test.q_expect((select count(*) from notifications where kind = 'security_alert' and body like '%«أستاذ»%') =
  (select count(*) from user_accounts where role = 'owner' and deleted_at is null), 'تنبيه واحد في الساعة لكل مالك');
update app.security_events set at = now() - interval '2 hours';
select server_security_event('password_guessing', 'q-acc-t', '{}');
select test.q_expect((select count(*) from app.security_events where alerted) = 2, 'وبعد ساعة تنبيه جديد');
update app.security_events set at = now() - interval '91 days';
select server_security_event('forbidden_call', null, null);
select test.q_expect((select count(*) from app.security_events) = 1, 'السجل يبقى 90 يوماً');
-- ما لا يُقبل لا يوقف من سجّله.
select server_security_event('Not A Kind', null, '{}');
select server_security_event('forbidden_call', null, jsonb_build_object('x', repeat('y', 5000)));
select test.q_expect((select count(*) from app.security_events) = 1, 'حدث غير صالح يُهمل بلا خطأ');

-- ---------------------------------------------------------------------------
-- استعادة كلمة السر
-- ---------------------------------------------------------------------------

create extension if not exists pgcrypto;
-- خدمة الدخول مخططها في Supabase وحده: بديل بأعمدته التي تكتبها الدالة.
create table auth.users (id text primary key, email text, encrypted_password text);
create table auth.sessions (id text primary key, user_id text);
insert into auth.users values ('q-acc-t', 'q-t@school.local', 'old');
insert into auth.sessions values ('s1', 'q-acc-t'), ('s2', 'q-acc-o');
do $$
declare
  token text := repeat('k', 64);
  stale uuid;
  fresh uuid;
  second uuid;
  answer jsonb;
  stored text;
begin
  insert into app.password_recovery (account_id, token_hash, created_at)
  values ('q-acc-t', encode(sha256(convert_to(token, 'UTF8')), 'hex'), now() - interval '25 hours') returning id into stale;
  insert into app.password_recovery (account_id, token_hash, created_at)
  values ('q-acc-t', encode(sha256(convert_to(token, 'UTF8')), 'hex'), now() - interval '23 hours') returning id into fresh;
  insert into app.password_recovery (account_id, token_hash)
  values ('q-acc-t', encode(sha256(convert_to(token, 'UTF8')), 'hex')) returning id into second;
  set local role anon;
  answer := public.complete_password_recovery(stale, token, 'Temp2345');
  reset role;
  perform test.q_expect(answer ->> 'error' = 'invalid', 'طلب مضى عليه أكثر من 24 ساعة');
  set local role anon;
  answer := public.complete_password_recovery(fresh, token, 'Temp2345');
  reset role;
  perform test.q_expect((answer ->> 'ok')::boolean, 'طلب في يومه');
  select encrypted_password into stored from auth.users where id = 'q-acc-t';
  perform test.q_expect(stored ~ '^\$2a\$10\$' and stored = crypt('Temp2345', stored), 'bcrypt بكلفة 10');
  perform test.q_expect(not exists (select 1 from auth.sessions where user_id = 'q-acc-t')
                        and exists (select 1 from auth.sessions where user_id = 'q-acc-o'), 'جلسات الحساب وحدها تُغلق');
  set local role anon;
  answer := public.complete_password_recovery(fresh, token, 'Temp9999');
  reset role;
  perform test.q_expect(answer ->> 'error' = 'invalid', 'الرمز مرة واحدة');
  set local role anon;
  answer := public.complete_password_recovery(second, token, 'Temp9999');
  reset role;
  perform test.q_expect(answer ->> 'error' = 'invalid', 'وبقية طلبات الحساب بطلت');
  perform test.q_expect((select count(*) from app.security_events where kind = 'recovery_bad_token') = 3,
    'كل رمز مرفوض مسجَّل');
end $$;
drop table auth.sessions;
drop table auth.users;

-- محاولات كثيرة لا تطابق حساباً: تُسجَّل ويصل تنبيه، ثم «مشغول».
-- (بديل pg_net: دونه يتوقف الطلب قبل البحث عن الحساب.)
create schema net;
create function net.http_post(url text, headers jsonb, body jsonb, timeout_milliseconds int) returns bigint
language sql as 'select 1::bigint';
delete from app.security_events;
delete from app.recovery_attempts;
delete from notifications where kind = 'security_alert';
do $$
declare
  answer text;
begin
  set local role anon;
  for i in 1..101 loop
    answer := public.request_password_recovery('لا أحد ' || i, '0550999999', 'https://aaaaaaaaaaaaaaaaaaaa.supabase.co');
  end loop;
  reset role;
  perform test.q_expect(answer = 'busy', 'بعد 100 محاولة: مشغول');
  perform test.q_expect((select count(*) from app.security_events where kind = 'recovery_flood') = 1, 'إغراق الاستعادة مسجَّل');
end $$;
drop schema net cascade;

-- ---------------------------------------------------------------------------
-- حدّ الرفع
-- ---------------------------------------------------------------------------

create schema storage;
create table storage.objects (bucket_id text, name text, owner text, metadata jsonb, created_at timestamptz default now(),
                              primary key (bucket_id, name));
alter table storage.objects enable row level security;
grant usage on schema storage to authenticated, anon;
grant select, insert on storage.objects to authenticated;
create policy open_insert on storage.objects for insert to authenticated with check (true);
create policy open_read on storage.objects for select to authenticated using (true);
select app.apply_upload_limit();
select app.apply_upload_limit();
create function test.q_file(p_acc text, p_n int) returns text language sql as $$
  select format('insert into storage.objects (bucket_id, name, owner) values (''files'', ''chat/%s'', %L)', p_n, p_acc)
$$;
grant execute on function test.q_file(text, int) to authenticated;
insert into storage.objects (bucket_id, name, owner, metadata)
select 'files', 'p' || i, 'q-acc-p', '{"size": 1000}' from generate_series(1, 29) i;
select test.login('q-acc-p');
select test.allowed(test.q_file('q-acc-p', 1), 'الملف الثلاثون');
select test.denied(test.q_file('q-acc-p', 2), 'والذي بعده في اليوم نفسه');
select test.logout();
update storage.objects set created_at = now() - interval '25 hours' where owner = 'q-acc-p';
insert into storage.objects (bucket_id, name, owner, metadata) values ('files', 'big', 'q-acc-t', '{"size": 300000000}');
select test.login('q-acc-p');
select test.allowed(test.q_file('q-acc-p', 3), 'وفي اليوم التالي يعود');
select test.logout();
select test.login('q-acc-t');
select test.denied(test.q_file('q-acc-t', 4), 'حجم ما رفعه الأستاذ في اليوم');
select test.logout();
select test.login('q-acc-o');
select test.allowed(test.q_file('q-acc-o', 5), 'الإدارة بلا حد');
select test.logout();
drop schema storage cascade;

rollback;
