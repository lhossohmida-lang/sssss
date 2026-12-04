-- الدخول بالاسم (0017): تغيير بريد الحساب إلى عنوان اسم يتبعه مستخدم الدخول. يعتمد على بيانات
-- 002_rls.sql.
create table if not exists auth.users (id text primary key, email text unique);
insert into auth.users (id, email) values ('acc-t1', 'old-t1@school.local')
  on conflict (id) do update set email = excluded.email;
update public.user_accounts set email = '0550000001@school.local' where id = 'acc-t1';

select test.login('acc-owner');
select test.allowed(
  $$update user_accounts set email = 'n-abc123@name.school.local' where id = 'acc-t1'$$,
  'المالك يحوّل دخول أستاذ إلى الاسم');
select test.logout();
do $$
begin
  if (select email from auth.users where id = 'acc-t1') <> 'n-abc123@name.school.local' then
    raise exception 'لم يتبع مستخدمُ الدخول بريدَ الحساب';
  end if;
end
$$;
drop table auth.users;
