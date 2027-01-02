-- «نسيت كلمة السر؟» في التجربة (0016): من يطلب، ومن يوافق، ولمن تصلح الموافقة ومتى. كل ما فيه داخل معاملة تُلغى في آخره.
begin;
delete from app.lookup_attempts;
delete from app.developer_addresses;
select app.set_developer_password('r-developer-password');

do $$
declare
  pc text := test.h('r-pc'); phone text := test.h('r-phone'); stranger text := test.h('r-stranger');
  mine text := repeat('a1', 32); second text := repeat('b2', 32); guess text := repeat('c3', 32);
  started timestamptz; days_before integer;
  asked jsonb; again jsonb; unknown jsonb; bad jsonb; waiting jsonb; early jsonb; other_state jsonb;
  list jsonb; request uuid; done jsonb; used jsonb; repeated jsonb; late jsonb; twice jsonb;
begin
  -- تجربة على حاسوب وهاتف مربوطين، باسم صاحبها ورقمه، ولها صفوف على الخادم.
  perform public.claim_trial_v2(pc, '[]', 'windows', 'PC-AMAR', '1.9.0', 'مدرسة النور', null, true);
  perform public.trial_contact(pc, 'عمر', '0550123456');
  perform public.trial_link_redeem(phone, public.trial_link_create(pc) ->> 'code', '[]', 'android', 'Samsung A51', '1.9.0');
  perform public.trial_sync_push(pc, jsonb_build_array(
    jsonb_build_object('t', 'students', 'k', 's1', 'u', 10, 'd', jsonb_build_object('id', 's1'))));
  select a.started_at, a.trial_days into started, days_before from public.trial_accounts a where a.id = test.account_of(pc);

  set local role anon;
  unknown := public.trial_recovery_request(stranger, mine);
  bad := public.trial_recovery_request(pc, 'قصير');
  asked := public.trial_recovery_request(pc, mine);
  again := public.trial_recovery_request(pc, mine);
  waiting := public.trial_recovery_status(pc, mine);
  early := public.trial_recovery_use(pc, mine);
  list := public.dev_trial_recoveries('r-developer-password');
  reset role;

  perform test.expect(unknown = '{"error": "no_trial"}', 'جهاز بلا تجربة: ' || unknown::text);
  perform test.expect(bad = '{"error": "invalid"}', 'رمز غير صالح: ' || bad::text);
  perform test.expect(asked ->> 'status' = 'pending' and asked ->> 'code' ~ '^[0-9]{4}$', 'طلب ينتظر: ' || asked::text);
  perform test.expect(asked ->> 'phone_hint' = '05•••••456', 'تلميح الرقم وحده: ' || asked::text);
  perform test.expect(again = asked and waiting = asked, 'إعادة الطلب بالرمز نفسه لا تكرّره');
  perform test.expect(early = '{"ok": false}', 'لا كلمة جديدة قبل الموافقة');
  perform test.expect(jsonb_array_length(list -> 'requests') = 1, 'طلب واحد عند المطوّر: ' || list::text);
  perform test.expect(list -> 'requests' -> 0 @> jsonb_build_object('code', asked ->> 'code', 'name', 'عمر', 'phone', '0550123456',
    'school_name', 'مدرسة النور', 'platform', 'windows', 'label', 'PC-AMAR'), 'ما يتأكد به المطوّر: ' || list::text);
  perform test.expect(not exists (select 1 from public.trial_recoveries r where r.token_hash = mine), 'الرمز نفسه لا يُحفظ');
  perform test.expect(list::text !~ mine and list::text !~ pc, 'ولا يراه المطوّر');

  -- الموافقة لا تنفع إلا الجهاز صاحب الطلب برمزه: لا من يعرف الجهاز وحده، ولا جهاز آخر في الحساب نفسه.
  request := (list -> 'requests' -> 0 ->> 'id')::uuid;
  set local role anon;
  done := public.dev_resolve_trial_recovery('r-developer-password', request, true);
  twice := public.dev_resolve_trial_recovery('r-developer-password', request, false);
  other_state := jsonb_build_array(public.trial_recovery_use(pc, guess), public.trial_recovery_use(phone, mine),
    public.trial_recovery_use(stranger, mine), public.trial_recovery_use(pc, null), public.trial_recovery_status(pc, guess));
  waiting := public.trial_recovery_status(pc, mine);
  used := public.trial_recovery_use(pc, mine);
  repeated := public.trial_recovery_use(pc, mine);
  list := public.dev_trial_recoveries('r-developer-password');
  reset role;
  perform test.expect(done = '{"ok": true}' and twice = '{"error": "not_found"}', 'يُبتّ في الطلب مرة: ' || twice::text);
  perform test.expect(other_state = '[{"ok": false}, {"ok": false}, {"ok": false}, {"ok": false}, {"status": "none"}]',
    'الموافقة لصاحب الطلب وحده: ' || other_state::text);
  perform test.expect(waiting ->> 'status' = 'approved', 'يرى الجهاز الموافقة');
  perform test.expect(used = '{"ok": true}' and repeated = '{"ok": true}', 'جواب ضاع يُعاد');
  perform test.expect(list = '{"requests": []}', 'لا شيء ينتظر');

  -- بعد 10 دقائق من استعمالها لا تُستعمل ثانية.
  update public.trial_recoveries set used_at = now() - interval '11 minutes' where id = request;
  set local role anon;
  late := public.trial_recovery_use(pc, mine);
  reset role;
  perform test.expect(late = '{"ok": false}', 'مرة واحدة');
  perform test.expect(public.trial_recovery_status(pc, mine) ->> 'status' = 'used', 'وتبقى مستعملة');

  -- موافقة مضى عليها يوم، وطلب انتظر أكثر من 3 أيام.
  perform public.trial_recovery_request(phone, second);
  update public.trial_recoveries set status = 'approved', resolved_at = now() - interval '25 hours' where device_hash = phone;
  perform test.expect(public.trial_recovery_status(phone, second) ->> 'status' = 'expired'
    and public.trial_recovery_use(phone, second) = '{"ok": false}', 'موافقة قديمة');
  update public.trial_recoveries set status = 'pending', resolved_at = null, created_at = now() - interval '73 hours'
   where device_hash = phone;
  select r.id into request from public.trial_recoveries r where r.device_hash = phone;
  perform test.expect(public.trial_recovery_status(phone, second) ->> 'status' = 'expired'
    and public.dev_trial_recoveries('r-developer-password') = '{"requests": []}'
    and public.dev_resolve_trial_recovery('r-developer-password', request, true) = '{"error": "not_found"}', 'طلب قديم');

  -- طلب جديد من الجهاز نفسه يحلّ محل المنتظر، والمتجاهَل يراه صاحبه.
  perform public.trial_recovery_request(phone, guess);
  perform test.expect((select count(*) from public.trial_recoveries r where r.device_hash = phone) = 1, 'طلب واحد منتظر للجهاز');
  select r.id into request from public.trial_recoveries r where r.device_hash = phone;
  perform public.dev_resolve_trial_recovery('r-developer-password', request, false);
  perform test.expect(public.trial_recovery_status(phone, guess) ->> 'status' = 'dismissed'
    and public.trial_recovery_use(phone, guess) = '{"ok": false}', 'طلب تجاهله المطوّر');

  -- التجربة كما كانت: بياناتها ومدتها وأجهزتها.
  perform test.expect((select (a.started_at, a.trial_days) is not distinct from (started, days_before)
      from public.trial_accounts a where a.id = test.account_of(pc))
    and (select count(*) from public.trial_rows r where r.account_id = test.account_of(pc)) = 1
    and test.account_of(pc) = test.account_of(phone), 'لا يمسّ التجربة');
end $$;

-- عشرة طلبات لكل عنوان في 10 دقائق، ومن عنوان آخر يُقبل. الانتظار له حدّه وحده، فلا يوقف بقية دوال التجربة.
do $$
declare
  pc text := test.h('r-pc'); blocked jsonb; elsewhere jsonb; claim jsonb; waits jsonb[]; waited jsonb;
begin
  delete from app.lookup_attempts;
  perform set_config('request.headers', '{"cf-connecting-ip": "10.16.0.1"}', true);
  for i in 1..10 loop
    perform public.trial_recovery_request(pc, lpad(i::text, 64, '0'));
  end loop;
  blocked := public.trial_recovery_request(pc, repeat('d', 64));
  for i in 1..601 loop
    waited := public.trial_recovery_status(pc, repeat('d', 64));
    if i >= 600 then waits := waits || waited; end if;
  end loop;
  claim := public.claim_trial_v2(pc, '[]', null, null, null, null, null, false);
  perform set_config('request.headers', '{"cf-connecting-ip": "10.16.0.2"}', true);
  elsewhere := public.trial_recovery_request(pc, repeat('d', 64));
  perform test.expect(blocked = '{"error": "rate_limited"}', 'الحد: ' || blocked::text);
  perform test.expect(waits = array['{"status": "none"}', '{"error": "rate_limited"}']::jsonb[], 'حد الانتظار: ' || waits::text);
  perform test.expect(elsewhere ->> 'status' = 'pending', 'عنوان آخر');
  perform test.expect(claim ->> 'state' = 'trial', 'بقية الدوال تعمل: ' || claim::text);
end $$;

-- الإشعار: نوع التنبيه وحده، بلا اسم ولا رقم ولا رمز.
create schema if not exists net;
create table net.sent (body jsonb);
create function net.http_post(url text, body jsonb default '{}', params jsonb default '{}', headers jsonb default '{}',
  timeout_milliseconds integer default 5000) returns bigint language sql as $$
  insert into net.sent values (body) returning 1::bigint
$$;
select app.set_notify_config('https://directory.example/functions/v1/notify-developer', repeat('n', 40));
select public.trial_recovery_request(test.h('r-phone'), repeat('e', 64));
select test.expect((select array_agg(body) from net.sent) = array['{"alert": "trial_recovery"}'::jsonb],
  'إشعار المطوّر: ' || (select coalesce(string_agg(body::text, ','), 'لا شيء') from net.sent));
rollback;
