-- كلمات السر المؤقتة في رسائل الدخول (0028)، والحساب المعطَّل في خدمة الدخول.
begin;
insert into workers (id, created_at, updated_at, name, phone, email, qr_code, expected_start_minutes,
                     expected_end_minutes, full_day_wage, half_day_wage, weekly_schedule, permissions)
select v.id, 1, 1, v.id, v.phone, v.id || '@school.local', 'W-' || v.id, 0, 0, 0, 0, '{}', v.perms
  from (values ('c-w1', '0550910001', '{"sms":["view","use"],"workers":["view","add"]}'),
               ('c-w2', '0550910002', '{"sms":["view","use","edit"]}'),
               ('c-w3', '0550910003', '{"sms":["view"]}')) v(id, phone, perms);
insert into user_accounts (id, created_at, updated_at, email, role, entity_id, display_name, must_change_password)
values ('c-o', 1, 1, 'c-o@school.local', 'owner', null, 'صاحب ج', false),
       ('c-1', 1, 1, 'c-1@school.local', 'worker', 'c-w1', 'كاتبة', false),
       ('c-2', 1, 1, 'c-2@school.local', 'worker', 'c-w2', 'هاتف الإرسال', false),
       ('c-3', 1, 1, 'c-3@school.local', 'worker', 'c-w3', 'للعرض', false);
delete from app.sms_sender;

create or replace function test.login_text(p_id text) returns text language sql as
$$ select (public.login_sms_text(p_id) ->> 'status') || ':' || coalesce(public.login_sms_text(p_id) ->> 'text', '') $$;
create or replace function test.is(p_got text, p_want text, p_what text) returns void language plpgsql as $$
begin
  if p_got is distinct from p_want then
    raise exception '%: % بدل %', p_what, p_got, p_want;
  end if;
end $$;

grant execute on all functions in schema test to authenticated, anon;

-- 1. النص لا يُكتب في الطابور، ولو كان الجهاز بنسخة قديمة.
select test.login('c-1');
select test.allowed(
  $$insert into sms_queue (id, created_at, updated_at, phone, message, status, kind, attempts, created_by)
    values ('c-m1', 1, 1, '+213550920001', 'كلمة السر: 4821', 'pending', 'account_created', 0, 'c-1'),
           ('c-m2', 1, 1, '+213550920002', 'كلمة السر: 7777', 'pending', 'password_reset', 0, 'c-1'),
           ('c-m3', 1, 1, '+213550920003', 'وصل دفع', 'pending', 'payment_receipt', 0, 'c-1')$$, 'وضع الرسائل');
select test.sees($$select 1 from sms_queue where id in ('c-m1', 'c-m2') and message = ''$$, 2, 'نص الدخول ليس في الطابور');
select test.sees($$select 1 from sms_queue where id = 'c-m3' and message = 'وصل دفع'$$, 1, 'بقية الرسائل كما هي');
select test.is(test.login_text('c-m1'), 'ok:كلمة السر: 4821', 'من كتبها يرسلها');
select test.denied($$select 1 from app.login_texts$$, 'الخزنة مغلقة');
select test.denied($$insert into app.sms_sender (account_id) values ('c-1')$$, 'حساب الإرسال لا يُكتب مباشرة');
select test.logout();

-- 2. قبل تعيين هاتف: من له إرسال الرسائل. وبعده: حسابه وصاحب المدرسة ومن كتبها وحدهم.
select test.login('c-2');
select test.is(test.login_text('c-m1'), 'ok:كلمة السر: 4821', 'لا هاتف معيَّن بعد');
select test.logout();
select test.login('c-3');
select test.is(test.login_text('c-m1'), 'denied:', 'العرض وحده لا يقرأ كلمة السر');
select test.logout();
select test.login('c-o');
select test.allowed(
  $$insert into settings (key, value, updated_at) values ('sms_sender_device', 'dev-owner', 2)
    on conflict (key) do update set value = excluded.value, updated_at = excluded.updated_at$$, 'تعيين الهاتف');
select test.is(test.login_text('c-m1'), 'ok:كلمة السر: 4821', 'صاحب المدرسة وهاتفه');
select test.logout();
select test.login('c-2');
select test.is(test.login_text('c-m1'), 'denied:', 'عامل ليس حساب الإرسال');
select test.logout();
select test.login('c-1');
select test.is(test.login_text('c-m1'), 'ok:كلمة السر: 4821', 'من كتبها يبقى له');
select test.logout();
do $$
begin
  if (select account_id from app.sms_sender) is distinct from 'c-o' then raise exception 'حساب الإرسال لم يُسجَّل'; end if;
  if not exists (select 1 from app.security_events where kind = 'login_text_denied' and account_id = 'c-2')
     or not exists (select 1 from app.security_events where kind = 'login_text_read' and account_id = 'c-o') then
    raise exception 'قراءة كلمة السر لم تُسجَّل';
  end if;
  if exists (select 1 from app.security_events where detail::text like '%4821%') then
    raise exception 'كلمة سر في سجل الأحداث';
  end if;
end $$;

-- 3. رقم الرسالة ونوعها لا يتغيران، فلا تصل كلمة السر إلى غير صاحبها.
select test.login('c-2');
select test.allowed(
  $$update sms_queue set phone = '+213550999999', kind = 'custom', updated_at = 5 where id = 'c-m1'$$, 'محاولة تحويل الرسالة');
select test.sees($$select 1 from sms_queue where id = 'c-m1' and phone = '+213550920001' and kind = 'account_created'$$, 1,
  'الرقم والنوع بقيا');

-- 4. بعد الإرسال: يُمحى النص، ولا يعيده جهاز متأخر.
select test.allowed($$update sms_queue set status = 'sent', sent_at = 6, updated_at = 6 where id = 'c-m1'$$, 'أُرسلت');
select test.logout();
select test.login('c-1');
select test.is(test.login_text('c-m1'), 'gone:', 'بعد الإرسال');
insert into sms_queue (id, created_at, updated_at, phone, message, status, kind, attempts, created_by)
    values ('c-m1', 1, 1, '+213550920001', 'كلمة السر: 4821', 'pending', 'account_created', 0, 'c-1')
    on conflict (id) do update set message = excluded.message, updated_at = excluded.updated_at;
select test.sees($$select 1 from sms_queue where id = 'c-m1' and message = ''$$, 1, 'لم يعد النص');
select test.logout();
do $$ begin
  if exists (select 1 from app.login_texts where sms_id = 'c-m1') then raise exception 'النص بقي بعد الإرسال'; end if;
end $$;

-- 5. الفاشلة تُعاد خلال المدة، وتنتهي بعدها.
select test.login('c-o');
select test.allowed($$update sms_queue set status = 'failed', updated_at = 7 where id = 'c-m2'$$, 'فشلت');
select test.is(test.login_text('c-m2'), 'ok:كلمة السر: 7777', 'إعادة المحاولة');
select test.logout();
update app.login_texts set expires_at = now() - interval '1 minute' where sms_id = 'c-m2';
select test.login('c-o');
select test.is(test.login_text('c-m2'), 'gone:', 'انتهت المدة');
select test.logout();
update sms_queue set updated_at = 8 where id = 'c-m2';
do $$ begin
  if exists (select 1 from app.login_texts where sms_id = 'c-m2') then raise exception 'المنتهي لم يُحذف'; end if;
end $$;

-- 6. الزائر لا يستدعيها.
set local role anon;
select test.denied($$select public.login_sms_text('c-m2')$$, 'زائر');
reset role;

-- 7. تعطيل الحساب يغلق جلساته ويمنع دخوله، وإعادته تفتحه.
create table auth.users (id text primary key, email text, banned_until timestamptz);
create table auth.sessions (id text primary key, user_id text);
insert into auth.users (id) values ('c-1'), ('c-2');
insert into auth.sessions values ('cs1', 'c-1'), ('cs2', 'c-2');
update user_accounts set deleted_at = 9, updated_at = 9 where id = 'c-1';
do $$ begin
  if (select count(*) from auth.sessions) <> 1 or (select banned_until from auth.users where id = 'c-1') < now() + interval '100 years'
     or (select banned_until from auth.users where id = 'c-1') is null then
    raise exception 'الحساب المعطَّل بقي مفتوحاً';
  end if;
  if (select banned_until from auth.users where id = 'c-2') is not null then raise exception 'أُغلق حساب آخر'; end if;
end $$;
update user_accounts set display_name = 'اسم آخر', updated_at = 10 where id = 'c-2';
update user_accounts set deleted_at = null, updated_at = 11 where id = 'c-1';
do $$ begin
  if exists (select 1 from auth.users where banned_until is not null) then raise exception 'الحساب المُعاد بقي مغلقاً'; end if;
end $$;
drop table auth.users;
-- تعذّر الإغلاق لا يوقف التعطيل.
create table auth.users (id text primary key);
update user_accounts set deleted_at = 12, updated_at = 12 where id = 'c-1';
do $$ begin
  if not exists (select 1 from app.security_events where kind = 'login_close_failed' and account_id = 'c-1') then
    raise exception 'فشل الإغلاق لم يُسجَّل';
  end if;
end $$;
rollback;
