-- نصوص حقن SQL في كل دالة من الدليل يصلها زائر (كما في اختبار المدرسة 016): لا يصير النص أمراً أبداً. معاملة تُلغى في آخرها.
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

do $$
declare
  v_schools int := (select count(*) from public.schools);
  v_calls int := test.inject(array['public', 'app'], 'anon', null);
begin
  if v_calls < 40 then
    raise exception 'لم تُستدعَ الدوال: %', v_calls;
  end if;
  if to_regclass('public.injected') is null then
    raise exception 'حُذف جدول بنص حقن';
  end if;
  if (select count(*) from public.schools) <> v_schools then
    raise exception 'تغيّر عدد المدارس';
  end if;
  raise notice 'injection: % calls', v_calls;
end $$;
rollback;
