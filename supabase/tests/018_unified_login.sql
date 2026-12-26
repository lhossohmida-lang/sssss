-- بصمات أسماء الدخول إلى دليل المدارس (0029): ما يُبعث ومتى، ومن يضع مفتاحه.
begin;
create schema net;
create table net.sent (n serial, body jsonb);
create function net.http_post(url text, headers jsonb, body jsonb, timeout_milliseconds int) returns bigint
language sql as $$ insert into net.sent (body) values (body); select 1::bigint $$;
create or replace function test.is(p_got text, p_want text, p_what text) returns void language plpgsql as $$
begin
  if p_got is distinct from p_want then raise exception '%: % بدل %', p_what, p_got, p_want; end if;
end $$;
create function test.print(p text) returns text language sql as $$ select encode(sha256(convert_to(p, 'UTF8')), 'hex') $$;
-- آخر ما بُعث: "مضاف|مزال".
create function test.last_sent() returns text language sql as $$
  select coalesce((select string_agg(x, ',' order by x) from jsonb_array_elements_text(body -> 'p_add') x), '') || '|'
      || coalesce((select string_agg(x, ',' order by x) from jsonb_array_elements_text(body -> 'p_remove') x), '')
    from net.sent order by n desc limit 1
$$;

-- قبل وضع المفتاح: لا يُبعث شيء.
insert into user_accounts (id, created_at, updated_at, email, role, entity_id, display_name, must_change_password)
values ('u-0', 1, 1, 'u-0@school.local', 'owner', null, 'صاحب', false);
select test.is((select count(*)::text from net.sent), '0', 'بلا مفتاح');

do $$
declare refused boolean := false;
begin
  set local role authenticated;
  begin
    perform public.set_directory_login('demo', repeat('k', 40));
  exception when insufficient_privilege then refused := true;
  end;
  reset role;
  if not refused then raise exception 'المفتاح يضعه المفتاح السرّي وحده'; end if;
end $$;
select test.is(public.set_directory_login('demo', repeat('k', 40))::text,
  (select count(*)::text from user_accounts where deleted_at is null and email !~ '@disabled'), 'عدد الجرد');
select test.is((select (body ->> 'p_slug') || (body ->> 'p_parts') || (body ->> 'p_run' is not null)::text from net.sent), 'demo1true',
  'الجرد الأول');
select test.is((select (body -> 'p_add' ? test.print('u-0@school.local'))::text from net.sent), 'true', 'فيه كل حساب');
select test.is((select (body::text ~ 'school\.local|صاحب')::text from net.sent), 'false', 'لا اسم ولا هاتف ولا بريد');

-- حساب جديد، ثم اسم دخول جديد، ثم تعطيله، ثم إعادته.
insert into user_accounts (id, created_at, updated_at, email, role, entity_id, display_name, must_change_password)
values ('u-1', 1, 1, 'n-aaa@name.school.local', 'teacher', null, 'أستاذ', false),
       ('u-2', 1, 1, 'n-bbb@name.school.local', 'parent', null, 'ولي', false);
select test.is((select count(*)::text from net.sent), '2', 'طلب واحد لحسابين');
update user_accounts set display_name = 'أستاذ آخر', updated_at = 2 where id = 'u-1';
select test.is((select count(*)::text from net.sent), '2', 'تغيير لا يمس اسم الدخول');
update user_accounts set email = 'n-ccc@name.school.local', updated_at = 3 where id = 'u-1';
select test.is(test.last_sent(), test.print('n-ccc@name.school.local') || '|' || test.print('n-aaa@name.school.local'), 'اسم جديد');
update user_accounts set deleted_at = 4, updated_at = 4 where id = 'u-1';
select test.is(test.last_sent(), '|' || test.print('n-ccc@name.school.local'), 'تعطيل');
update user_accounts set deleted_at = null, updated_at = 5 where id = 'u-1';
select test.is(test.last_sent(), test.print('n-ccc@name.school.local') || '|', 'إعادة');
-- حساب حُذف وأخذ اسمه غيره في الطلب نفسه: الاسم يبقى.
update user_accounts set email = case id when 'u-1' then 'n-bbb@name.school.local' else 'x-u-2@disabled.school.local' end,
  updated_at = 6 where id in ('u-1', 'u-2');
select test.is(test.last_sent(), test.print('n-bbb@name.school.local') || '|' || test.print('n-ccc@name.school.local'), 'اسم انتقل');

-- جرد مدرسة كبيرة: أقسام من ألف.
insert into user_accounts (id, created_at, updated_at, email, role, entity_id, display_name, must_change_password)
select 'big-' || i, 1, 1, 'n-big' || i || '@name.school.local', 'parent', null, 'و', false from generate_series(1, 2100) i;
select test.is((select count(distinct body ->> 'p_run')::text || ':' || max((body ->> 'p_parts')::int)::text
                  from net.sent where n > (select max(n) - 3 from net.sent)), '1:3', 'ثلاثة أقسام بجرد واحد');

-- تعذّر الإرسال لا يوقف حفظ حساب.
create or replace function net.http_post(url text, headers jsonb, body jsonb, timeout_milliseconds int) returns bigint
language plpgsql as $$ begin raise exception 'down'; end $$;
insert into user_accounts (id, created_at, updated_at, email, role, entity_id, display_name, must_change_password)
values ('u-9', 1, 1, 'n-zzz@name.school.local', 'teacher', null, 'أستاذ', false);
select test.is((select count(*)::text from user_accounts where id = 'u-9'), '1', 'الحساب محفوظ');
rollback;
