-- الدخول بالاسم (R28): بريد الدخول يُبنى من الاسم ويتبعه، فحين يتغيّر بريد حساب في user_accounts
-- إلى عنوان اسم (أو عنوان معطَّل) يتغيّر بريد المستخدم في Supabase Auth معه. كلمات السر لا تُمس.
create or replace function app.sync_login_email() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.email is not distinct from old.email
     or new.email !~ '^[a-z0-9-]+@(name|disabled)\.school\.local$'
     or old.email !~ '@([a-z]+\.)?school\.local$'
     or new.role = 'owner' then
    return new;
  end if;
  if auth.uid() is not null and not (
       app.is_owner()
       or (new.role = 'teacher' and app.can('teachers', 'edit'))
       or (new.role = 'parent' and app.can('students', 'edit'))) then
    raise exception 'لا صلاحية لتغيير اسم الدخول' using errcode = '42501';
  end if;
  if to_regclass('auth.users') is not null then
    execute 'update auth.users set email = $1 where id::text = $2'
      using new.email, new.id;
  end if;
  if to_regclass('auth.identities') is not null then
    execute 'update auth.identities set identity_data = '
         || 'jsonb_set(identity_data, ''{email}'', to_jsonb($1::text)) '
         || 'where user_id::text = $2 and provider = ''email'''
      using new.email, new.id;
  end if;
  return new;
end
$$;
drop trigger if exists trg_sync_login_email on public.user_accounts;
create trigger trg_sync_login_email after update of email on public.user_accounts
  for each row execute function app.sync_login_email();

-- يسأله التطبيق قبل تحويل الحسابات القائمة.
create or replace function public.login_by_name_ready() returns boolean
language sql stable as $$ select true $$;
revoke all on function public.login_by_name_ready() from public, anon;
grant execute on function public.login_by_name_ready() to authenticated;
