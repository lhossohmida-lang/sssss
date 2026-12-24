-- نصوص حقن SQL في كل دالة يصلها زائر أو حساب: لا يصير النص أمراً أبداً، ولا يتغيّر جدول. معاملة تُلغى في آخرها.
begin;

create or replace function test.inject(p_schemas text[], p_role text, p_uid text) returns int language plpgsql as $fn$
declare
  f record;
  v_text text;
  v_args text;
  v_calls int := 0;
begin
  perform set_config('request.jwt.claims',
    case when p_uid is null then '{"role":"anon"}'
         else jsonb_build_object('sub', p_uid, 'role', p_role)::text end, true);
  for f in
    select p.oid, n.nspname, p.proname, p.proargtypes::oid[] as types, p.pronargs
      from pg_proc p join pg_namespace n on n.oid = p.pronamespace
     where n.nspname = any (p_schemas) and p.prokind = 'f' and p.pronargs > 0
       and p.prorettype <> 'trigger'::regtype
       and has_schema_privilege(p_role, n.oid, 'usage') and has_function_privilege(p_role, p.oid, 'execute')
       and exists (select 1 from unnest(p.proargtypes::oid[]) a
                    where a in ('text'::regtype, 'varchar'::regtype, 'text[]'::regtype, 'jsonb'::regtype))
     order by p.oid
  loop
    foreach v_text in array array[
      ''' or 1=1 --', '''; drop table injected; --', '"; drop table injected; --', '$$; drop table injected; --',
      ''') union select 1/0 --', '\''; drop table injected; --', '%s%I%L', E'\\x27 or true'
    ] loop
      select string_agg(case
          when a = 'text[]'::regtype then format('array[%L]::text[]', v_text)
          when a = 'jsonb'::regtype then format('%L::jsonb', jsonb_build_object('id', v_text, 'name', v_text, 'phone', v_text))
          when a in ('text'::regtype, 'varchar'::regtype) then format('%L::text', v_text)
          when a = 'uuid'::regtype then format('%L::uuid', '00000000-0000-4000-8000-000000000000')
          when a = 'boolean'::regtype then 'false'
          when a in ('int4'::regtype, 'int8'::regtype, 'int2'::regtype, 'numeric'::regtype, 'float8'::regtype)
            then format('1::%s', format_type(a, null))
          else format('null::%s', format_type(a, null)) end, ', ' order by i)
        into v_args from unnest(f.types) with ordinality u(a, i);
      v_calls := v_calls + 1;
      begin
        execute format('set local role %I', p_role);
        execute format('select %I.%I(%s)', f.nspname, f.proname, v_args);
        reset role;
      exception when others then
        reset role;
        -- الرفض العادي مقبول. أمر مكسور أو قسمة على صفر أو جدول مفقود يعني أن النص دخل في الأمر.
        if sqlstate in ('42601', '42P01', '42703', '22012', '42883') then
          raise exception 'النص دخل في أمر الدالة %.%: % %', f.nspname, f.proname, sqlstate, sqlerrm;
        end if;
      end;
    end loop;
  end loop;
  return v_calls;
end $fn$;

create table public.injected (id int);
insert into user_accounts (id, created_at, updated_at, email, role, entity_id, display_name, must_change_password)
values ('i-o', 1, 1, 'i-o@school.local', 'owner', null, 'المدير', false);

create temp table before_counts as
  select (xpath('/row/c/text()', query_to_xml(format('select count(*) c from public.%I', c.relname), false, true, '')))[1]::text::int n,
         c.relname
    from pg_class c where c.relnamespace = 'public'::regnamespace and c.relkind = 'r';

do $$
declare
  v_anon int := test.inject(array['public', 'app'], 'anon', null);
  v_owner int := test.inject(array['public', 'app'], 'authenticated', 'i-o');
begin
  if v_anon = 0 or v_owner < 40 then
    raise exception 'لم تُستدعَ الدوال: زائر % وصاحب المدرسة %', v_anon, v_owner;
  end if;
  raise notice 'injection: anon % calls, owner % calls', v_anon, v_owner;
  if to_regclass('public.injected') is null then
    raise exception 'حُذف جدول بنص حقن';
  end if;
end $$;

-- لا صف أُضيف ولا حُذف في جداول المدرسة الأساسية.
do $$
declare
  t record;
  n int;
begin
  for t in select * from before_counts where relname in
      ('students', 'parents', 'teachers', 'workers', 'payments', 'groups', 'user_accounts', 'settings') loop
    execute format('select count(*) from public.%I', t.relname) into n;
    if n <> t.n then
      raise exception '% كان فيه % صفاً وصار %', t.relname, t.n, n;
    end if;
  end loop;
end $$;
rollback;
