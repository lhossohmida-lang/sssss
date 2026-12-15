-- مزامنة التجارب المربوطة (0010): الدفع والسحب بـ«آخر تعديل يفوز»، والعناصر غير الصالحة، والدمج ينقل الصفوف، والحدود.
create or replace function test.sync_device(p_name text, p_started timestamptz) returns text
language plpgsql as $$
declare
  device text := test.h('sync-' || p_name);
  account uuid;
begin
  insert into public.trial_accounts (started_at, created_at) values (p_started, p_started) returning id into account;
  insert into public.trial_devices (device_hash, started_at, account_id) values (device, p_started, account);
  return device;
end $$;

create or replace function test.change(p_table text, p_key text, p_updated bigint, p_name text) returns jsonb
language sql immutable as $$
  select jsonb_build_object('t', p_table, 'k', p_key, 'u', p_updated,
    'd', jsonb_build_object('id', p_key, 'name', p_name, 'updated_at', p_updated))
$$;

do $$
declare
  older text := test.sync_device('older', now() - interval '2 days');
  newer text := test.sync_device('newer', now() - interval '1 day');
  pushed jsonb;
  pulled jsonb;
  last_seq bigint;
  names text;
  big jsonb;
  kept uuid;
begin
  set local role anon;

  -- 1) جهاز بلا تجربة.
  pushed := public.trial_sync_push(test.h('nobody'), '[]'::jsonb);
  perform test.expect(pushed ->> 'error' = 'no_trial', 'جهاز بلا تجربة: ' || pushed::text);
  pulled := public.trial_sync_pull('not-a-hash', 0, 10);
  perform test.expect(pulled ->> 'error' = 'no_trial', 'بصمة غير صالحة: ' || pulled::text);

  -- 2) الدفع والسحب، وعنصر غير صالح يُتجاهل، والمفتاح المكرر في الدفعة يأخذ الأحدث.
  pushed := public.trial_sync_push(older, jsonb_build_array(
    test.change('students', 's1', 100, 'أحمد'),
    test.change('students', 's2', 100, 'سارة'),
    test.change('students', 's2', 150, 'سارة ب'),
    jsonb_build_object('t', 'Bad Table', 'k', 'x', 'u', 1, 'd', '{}'::jsonb),
    jsonb_build_object('t', 'students', 'k', 'x', 'u', 'later', 'd', '{}'::jsonb)
  ));
  perform test.expect((pushed ->> 'accepted')::int = 2 and (pushed ->> 'skipped')::int = 2, 'الدفع: ' || pushed::text);
  pulled := public.trial_sync_pull(older, 0, 500);
  perform test.expect(jsonb_array_length(pulled -> 'rows') = 2 and not (pulled ->> 'more')::boolean, 'السحب: ' || pulled::text);
  select string_agg(r -> 'd' ->> 'name', ',' order by r ->> 'k') into names from jsonb_array_elements(pulled -> 'rows') r;
  perform test.expect(names = 'أحمد,سارة ب', 'الأحدث في الدفعة: ' || names);
  select max((r ->> 's')::bigint) into last_seq from jsonb_array_elements(pulled -> 'rows') r;

  -- 3) «آخر تعديل يفوز»: الأقدم لا يغيّر شيئاً، والأحدث يظهر وحده بعد المؤشر.
  pushed := public.trial_sync_push(older, jsonb_build_array(test.change('students', 's1', 50, 'قديم')));
  perform test.expect((pushed ->> 'accepted')::int = 0, 'تعديل أقدم مرفوض: ' || pushed::text);
  pushed := public.trial_sync_push(older, jsonb_build_array(test.change('students', 's1', 200, 'أحمد ب')));
  pulled := public.trial_sync_pull(older, last_seq, 500);
  perform test.expect(jsonb_array_length(pulled -> 'rows') = 1
    and pulled -> 'rows' -> 0 -> 'd' ->> 'name' = 'أحمد ب', 'بعد المؤشر الأحدث وحده: ' || pulled::text);
  pulled := public.trial_sync_pull(older, 0, 1);
  perform test.expect(jsonb_array_length(pulled -> 'rows') = 1 and (pulled ->> 'more')::boolean, 'more مع الحد');

  -- 4) حساب آخر لا يرى صفوف هذا.
  pushed := public.trial_sync_push(newer, jsonb_build_array(
    test.change('students', 's1', 300, 'أحمد من الهاتف'),
    test.change('students', 's3', 100, 'ليلى')
  ));
  pulled := public.trial_sync_pull(newer, 0, 500);
  perform test.expect(jsonb_array_length(pulled -> 'rows') = 2, 'عزل الحسابات: ' || pulled::text);

  -- 5) أكثر من 500 عنصر.
  select jsonb_agg(test.change('students', 'n' || g, 1, 'x')) into big from generate_series(1, 501) g;
  pushed := public.trial_sync_push(older, big);
  perform test.expect(pushed ->> 'error' = 'invalid', 'أكثر من 500: ' || pushed::text);
  reset role;

  -- 6) الربط يدمج الحسابين في الأقدم وتنتقل الصفوف («آخر تعديل يفوز» في المفتاح المشترك).
  perform app.merge_trial_accounts(test.account_of(older), test.account_of(newer));
  perform test.expect(test.account_of(older) = test.account_of(newer), 'حساب واحد');
  kept := test.account_of(older);
  set local role anon;
  pulled := public.trial_sync_pull(newer, 0, 500);
  perform test.expect((pulled ->> 'account')::uuid = kept, 'السحب يعلن الحساب الباقي');
  select string_agg(r -> 'd' ->> 'name', ',' order by r ->> 'k') into names from jsonb_array_elements(pulled -> 'rows') r;
  perform test.expect(names = 'أحمد من الهاتف,سارة ب,ليلى', 'الجهازان يريان الصفوف نفسها: ' || names);
  pulled := public.trial_sync_pull(older, last_seq, 500);
  perform test.expect(jsonb_array_length(pulled -> 'rows') = 2, 'الجهاز الأقدم يسحب ما وصل بالدمج: ' || pulled::text);
  reset role;
  perform test.expect(not exists (
    select 1 from public.trial_rows r join public.trial_accounts a on a.id = r.account_id where a.merged_into is not null
  ), 'لا صفوف في حساب مدموج');

  -- 7) حد الطلبات لكل عنوان (900 في 10 دقائق).
  perform set_config('request.headers', '{"cf-connecting-ip": "203.0.113.9"}', true);
  set local role anon;
  for i in 1..900 loop
    pulled := public.trial_sync_pull(older, 0, 1);
  end loop;
  perform test.expect(pulled ? 'rows', 'الطلب 900 مقبول');
  pulled := public.trial_sync_pull(older, 0, 1);
  perform test.expect(pulled ->> 'error' = 'rate_limited', 'الطلب 901: ' || pulled::text);
  reset role;
  perform set_config('request.headers', '', true);
end $$;

-- 8) anon لا يقرأ الجدول مباشرة.
do $$
begin
  set local role anon;
  begin
    perform 1 from public.trial_rows limit 1;
    raise exception 'anon قرأ trial_rows';
  exception when insufficient_privilege then
    null;
  end;
  reset role;
end $$;
