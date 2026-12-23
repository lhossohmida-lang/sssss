-- حسابات التجربة (0009): ترحيل الأجهزة القديمة، والبصمات بأوزانها (فورمات Windows وضبط مصنع Android)، والرقم نفسه، ورموز
-- الربط، وآخر الظهور، ومعالج التحويل، والدفع دون تمديد. كلمة سر المطوّر ضُبطت في 004، والمدارس في 001.
create or replace function test.h(p text) returns text
language sql immutable as $$
  select encode(sha256(convert_to(p, 'UTF8')), 'hex')
$$;

-- بصمة كما يرسلها التطبيق: {"kind", "hash"}.
create or replace function test.sig(p_kind text, p_value text) returns jsonb
language sql immutable as $$
  select jsonb_build_object('kind', p_kind, 'hash', test.h('school-trial|' || p_kind || '|' || p_value))
$$;

-- الدالتان تُستدعيان أيضاً بدور anon داخل الاختبارات.
grant usage on schema test to anon;

create or replace function test.account_of(p_device text) returns uuid
language sql stable as $$
  select app.trial_root(d.account_id) from public.trial_devices d where d.device_hash = p_device
$$;

-- 1) الترحيل: جهاز قديم بلا حساب يصير حساباً بوقته ومدته واسمه ورقمه، و claim_trial القديم يعطي النتيجة نفسها.
do $$
declare
  old_start timestamptz := now() - interval '20 days';
  account record;
  legacy jsonb;
  overview jsonb;
  lead jsonb;
  accounts_for_old int;
begin
  insert into public.trial_devices (device_hash, started_at, contact_name, contact_phone, contact_at, trial_days)
  values (test.h('legacy-1'), old_start, 'قديم', '0551112233', old_start, 9);
  perform app.adopt_legacy_trial_device(test.h('legacy-1'));
  select a.* into account from public.trial_accounts a where a.id = test.account_of(test.h('legacy-1'));
  perform test.expect(account.started_at = old_start and account.trial_days = 9, 'الحساب بوقت الجهاز ومدته');
  perform test.expect(account.contact_phone = '0551112233' and account.contact_name = 'قديم', 'الاسم والرقم انتقلا');
  perform test.expect(exists (
    select 1 from public.trial_signals s
     where s.account_id = account.id and s.kind = 'legacy' and s.weight = 2 and s.signal_hash = test.h('legacy-1')
  ), 'بصمة legacy بوزن 2');
  perform test.expect(not exists (select 1 from public.trial_devices d where d.account_id is null),
    'كل الأجهزة القديمة صار لها حساب');
  select count(distinct d.account_id) into accounts_for_old from public.trial_devices d
   where d.device_hash in (repeat('a', 64), repeat('b', 64), repeat('c', 64), repeat('d', 64));
  perform test.expect(accounts_for_old = 4, 'حساب لكل جهاز قديم: ' || accounts_for_old);

  set local role anon;
  legacy := public.claim_trial(test.h('legacy-1'));
  overview := public.dev_overview('dev-password-123');
  reset role;
  perform test.expect((legacy ->> 'started_at')::timestamptz = old_start and (legacy ->> 'days')::int = 9,
    'claim_trial القديم: ' || legacy::text);
  perform test.expect(not legacy ? 'state', 'الشكل القديم بلا مفاتيح جديدة');
  select t.value into lead from jsonb_array_elements(overview -> 'trials') t
   where t.value ->> 'device' = test.h('legacy-1');
  perform test.expect(lead ->> 'name' = 'قديم' and (lead ->> 'trial_days')::int = 9, 'trials القديم: صف للحساب');
end $$;

-- 2) البصمات: فورمات Windows (اللوحة الأم نفسها)، وبصمة عتاد واحدة مشتركة لا تكفي، وضبط مصنع Android (Widevine نفسه)،
-- و p_start = false لا ينشئ شيئاً.
do $$
declare
  first_pc jsonb;
  formatted jsonb;
  stranger_peek jsonb;
  stranger jsonb;
  phone jsonb;
  phone_reset jsonb;
  fresh_peek jsonb;
  bad jsonb;
  accounts_before int;
  accounts_after int;
begin
  select count(*) into accounts_before from public.trial_accounts;
  set local role anon;
  first_pc := public.claim_trial_v2(test.h('pc-1'), jsonb_build_array(
      test.sig('win_machine', 'm1'), test.sig('smbios_uuid', 'u1'),
      test.sig('board_serial', 'b1'), test.sig('bios_serial', 's1'), test.sig('mystery', 'x')),
    'windows', 'PC-1 · Dell Optiplex', '1.9.0', 'مدرسة الأمل', '{"students":12,"teachers":2,"groups":3,"x":"y"}', true);
  formatted := public.claim_trial_v2(test.h('pc-1-formatted'), jsonb_build_array(
      test.sig('win_machine', 'm2'), test.sig('smbios_uuid', 'u1'), test.sig('board_serial', 'b1')),
    'windows', 'PC-1 · Dell Optiplex', '1.9.0', null, null, true);
  stranger_peek := public.claim_trial_v2(test.h('pc-2'), jsonb_build_array(
      test.sig('win_machine', 'm3'), test.sig('bios_serial', 's1')),
    'windows', 'PC-2', '1.9.0', null, null, false);
  stranger := public.claim_trial_v2(test.h('pc-2'), jsonb_build_array(
      test.sig('win_machine', 'm3'), test.sig('bios_serial', 's1')),
    'windows', 'PC-2', '1.9.0', null, null, true);
  phone := public.claim_trial_v2(test.h('phone-1'), jsonb_build_array(
      test.sig('android_id', 'a1'), test.sig('widevine', 'w1')),
    'android', 'Samsung A15', '1.9.0', null, null, true);
  phone_reset := public.claim_trial_v2(test.h('phone-1-reset'), jsonb_build_array(
      test.sig('android_id', 'a2'), test.sig('widevine', 'w1')),
    'android', 'Samsung A15', '1.9.0', null, null, false);
  fresh_peek := public.claim_trial_v2(test.h('never-tried'), '[]'::jsonb, 'android', 'X', '1.9.0', null, null, false);
  bad := public.claim_trial_v2(test.h('bad'), jsonb_build_array(jsonb_build_object('kind', 'widevine', 'hash', 'zz')),
    null, null, null, null, null, true);
  reset role;
  select count(*) into accounts_after from public.trial_accounts;

  perform test.expect(first_pc ->> 'state' = 'trial' and (first_pc ->> 'days')::int = 3, 'بدأت تجربة: ' || first_pc::text);
  perform test.expect(not (first_pc ->> 'contact_known')::boolean and first_pc -> 'converted' = 'null'::jsonb,
    'بلا اسم ولا تحويل');
  perform test.expect(test.account_of(test.h('pc-1-formatted')) = test.account_of(test.h('pc-1')),
    'بعد الفورمات: الحساب نفسه (smbios + اللوحة)');
  perform test.expect((formatted ->> 'devices')::int = 2, 'جهازان في الحساب');
  perform test.expect(stranger_peek ->> 'state' = 'none', 'بصمة عتاد واحدة بوزن 1 لا تكفي، و p_start=false لا ينشئ');
  perform test.expect(test.account_of(test.h('pc-2')) <> test.account_of(test.h('pc-1')), 'حاسوب آخر = حساب آخر');
  perform test.expect(stranger ->> 'state' = 'trial', 'بدأت تجربة الحاسوب الآخر');
  perform test.expect(phone_reset ->> 'state' = 'trial'
    and test.account_of(test.h('phone-1-reset')) = test.account_of(test.h('phone-1')),
    'ضبط مصنع Android: Widevine نفسه ⇒ الحساب نفسه، ولو p_start=false');
  perform test.expect(fresh_peek ->> 'state' = 'none' and fresh_peek ? 'now', 'جهاز لم يجرّب: none');
  perform test.expect(not exists (select 1 from public.trial_devices d where d.device_hash = test.h('never-tried')),
    'السؤال وحده لا يسجّل الجهاز');
  perform test.expect(bad is null, 'بصمة تالفة: null');
  perform test.expect(accounts_after = accounts_before + 3, 'ثلاثة حسابات جديدة فقط: ' || (accounts_after - accounts_before));
  perform test.expect(not exists (select 1 from public.trial_signals s where s.kind = 'mystery'), 'النوع المجهول لا يُخزَّن');
  perform test.expect((select d.stats from public.trial_devices d where d.device_hash = test.h('pc-1'))
    = '{"students":12,"teachers":2,"groups":3}'::jsonb, 'الإحصاءات أعداد فقط');
  perform test.expect((select a.school_name from public.trial_accounts a where a.id = test.account_of(test.h('pc-1')))
    = 'مدرسة الأمل', 'اسم المدرسة التجريبية');
end $$;

-- 3) الرقم نفسه ⇒ وقت أول بدء واحد وحسابان منفصلان (0012)؛ ورمز الربط يجمعهما فيبقى الأقدم.
do $$
declare
  older uuid := test.account_of(test.h('phone-1'));
  newer uuid := test.account_of(test.h('pc-2'));
  older_start timestamptz := now() - interval '2 days';
  saved boolean;
  apart jsonb;
  made jsonb;
  after jsonb;
begin
  update public.trial_accounts a set started_at = older_start where a.id = older;
  set local role anon;
  saved := public.trial_contact(test.h('phone-1'), 'سليم', '0662223344');
  saved := saved and public.trial_contact(test.h('pc-2'), 'سليم ب', '0662223344');
  apart := public.claim_trial_v2(test.h('pc-2'), '[]'::jsonb, null, null, null, null, null, false);
  reset role;
  perform test.expect(saved, 'حُفظ الاسم والرقم');
  perform test.expect(test.account_of(test.h('pc-2')) = newer, 'الرقم نفسه لا يجمع حسابين');
  perform test.expect((apart ->> 'started_at')::timestamptz = older_start, 'يعود الوقت الأول: ' || apart::text);
  perform test.expect((apart ->> 'contact_known')::boolean and (apart ->> 'devices')::int = 1, 'الرقم معروف وجهاز واحد');

  set local role anon;
  made := public.trial_link_create(test.h('phone-1'));
  after := public.trial_link_redeem(test.h('pc-2'), made ->> 'code', '[]'::jsonb, null, null, null);
  reset role;
  perform test.expect((select a.merged_into from public.trial_accounts a where a.id = newer) = older, 'الأحدث دُمج في الأقدم');
  perform test.expect(test.account_of(test.h('pc-2')) = older, 'جهاز الأحدث صار في الأقدم');
  perform test.expect((after ->> 'started_at')::timestamptz = older_start, 'الوقت الأول: ' || after::text);
  perform test.expect((after ->> 'contact_known')::boolean and (after ->> 'devices')::int = 3, 'الرقم معروف وثلاثة أجهزة');
end $$;

-- 4) رموز الربط: الإنشاء، والاستعمال مرة، والانتهاء، وربط جهاز جديد دون تجربة جديدة، والدمج عند الربط، والحالة.
do $$
declare
  pc uuid := test.account_of(test.h('pc-1'));
  phone uuid := test.account_of(test.h('phone-1'));
  made jsonb;
  linked jsonb;
  reused jsonb;
  expired_code jsonb;
  expired jsonb;
  no_trial jsonb;
  merged jsonb;
  status jsonb;
  accounts_before int;
  accounts_after int;
begin
  delete from app.lookup_attempts a where a.who = 'link:local';
  update public.trial_accounts a set started_at = now() - interval '10 days', trial_days = 3 where a.id = phone;
  select count(*) into accounts_before from public.trial_accounts;
  set local role anon;
  no_trial := public.trial_link_create(test.h('never-tried'));
  made := public.trial_link_create(test.h('pc-1'));
  linked := public.trial_link_redeem(test.h('laptop'), ' ' || left(made ->> 'code', 3) || ' ' || right(made ->> 'code', 3),
    jsonb_build_array(test.sig('win_machine', 'laptop')), 'windows', 'Laptop · HP', '1.9.0');
  reused := public.trial_link_redeem(test.h('laptop-2'), made ->> 'code', '[]'::jsonb, 'windows', 'Laptop 2', '1.9.0');
  status := public.trial_link_status(test.h('pc-1'));
  expired_code := public.trial_link_create(test.h('pc-1'));
  reset role;
  update public.trial_link_codes c set expires_at = now() - interval '1 second'
   where c.created_by_device = test.h('pc-1') and c.used_at is null;
  set local role anon;
  expired := public.trial_link_redeem(test.h('laptop-2'), expired_code ->> 'code', '[]'::jsonb, null, null, null);
  -- الحاسوب يربط الهاتف (تجربته أقدم ومنتهية): يبقى حساب الهاتف، وينتقل إليه كل شيء.
  made := public.trial_link_create(test.h('pc-1'));
  merged := public.trial_link_redeem(test.h('phone-1'), made ->> 'code', '[]'::jsonb, 'android', 'Samsung A15', '1.9.0');
  reset role;
  select count(*) into accounts_after from public.trial_accounts;

  perform test.expect(no_trial ->> 'error' = 'no_trial', 'جهاز بلا تجربة لا ينشئ رمزاً');
  perform test.expect(made ->> 'code' ~ '^[0-9]{6}$' and (made ->> 'expires_at')::timestamptz > now(), 'رمز من 6 أرقام');
  perform test.expect(not exists (select 1 from public.trial_link_codes c where c.code_hash = made ->> 'code'),
    'الرمز الخام لا يُخزَّن');
  perform test.expect((linked ->> 'linked')::boolean and linked ->> 'state' = 'trial', 'رُبط: ' || linked::text);
  perform test.expect((linked ->> 'devices')::int = 3, 'صار للحساب ثلاثة أجهزة (المسافات في الرمز تُحذف)');
  perform test.expect(reused ->> 'error' = 'invalid', 'الرمز لمرة واحدة');
  perform test.expect(expired ->> 'error' = 'invalid', 'رمز منتهٍ');
  perform test.expect((status ->> 'code_used')::boolean and status ->> 'used_label' = 'Laptop · HP',
    'الحالة: استُعمل الرمز ومن استعمله: ' || status::text);
  perform test.expect(jsonb_array_length(status -> 'devices') = 3, 'أجهزة الحساب في الحالة');
  perform test.expect(test.account_of(test.h('laptop')) = phone and test.account_of(test.h('pc-1')) = phone,
    'بعد الدمج: كل الأجهزة في الحساب الأقدم');
  perform test.expect((select a.merged_into from public.trial_accounts a where a.id = pc) = phone, 'حساب الحاسوب دُمج');
  perform test.expect(not exists (select 1 from public.trial_signals s where s.account_id = pc), 'البصمات انتقلت');
  perform test.expect((merged ->> 'started_at')::timestamptz = now() - interval '10 days', 'الوقت الأقدم يفوز');
  perform test.expect((merged ->> 'days')::int = 3, 'تجربة منتهية تبقى منتهية (الربط لا يطيلها)');
  perform test.expect((merged ->> 'devices')::int = 6, 'ستة أجهزة في حساب واحد: ' || merged::text);
  perform test.expect(accounts_after = accounts_before, 'ربط جهاز جديد أو دمج لا ينشئ تجربة');
end $$;

-- 5) آخر الظهور: لكل تطبيق، بدقة 5 دقائق، والطلب القديم بـ p_url وحده يعمل.
do $$
declare
  school_url text := 'https://aaaaaaaaaaaaaaaaaaaa.supabase.co';
  old_style jsonb;
  admin_seen timestamptz;
  overview jsonb;
  school jsonb;
begin
  set local role anon;
  old_style := public.school_license(school_url);
  perform public.school_license(school_url, 'admin');
  reset role;
  perform test.expect(old_style ->> 'state' is not null and old_style ? 'features', 'الشكل كما في 0008');
  select s.last_seen_admin_at into admin_seen from public.schools s where s.url = school_url;
  perform test.expect(admin_seen = now(), 'آخر ظهور للإدارة');
  -- قبل دقيقة: لا كتابة جديدة. قبل 10 دقائق: تُحدَّث.
  update public.schools s set last_seen_teacher_at = now() - interval '1 minute',
                              last_seen_at = now() - interval '1 minute',
                              last_seen_student_at = now() - interval '10 minutes'
   where s.url = school_url;
  set local role anon;
  perform public.school_license(school_url, 'teacher');
  perform public.school_license(school_url, 'student');
  perform public.school_license(school_url, 'hacker');
  overview := public.dev_overview('dev-password-123');
  reset role;
  perform test.expect((select s.last_seen_teacher_at from public.schools s where s.url = school_url) = now() - interval '1 minute',
    'الأستاذ قبل دقيقة: لا كتابة');
  perform test.expect((select s.last_seen_student_at from public.schools s where s.url = school_url) = now(), 'الوليّ بعد 10 دقائق');
  select t.value into school from jsonb_array_elements(overview -> 'schools') t where t.value ->> 'url' = school_url;
  perform test.expect(school ->> 'last_seen_at' is not null and school -> 'last_seen' ? 'admin', 'المطوّر يرى آخر الظهور');
  perform test.expect((school -> 'last_seen' ->> 'admin')::timestamptz = now(), 'آخر ظهور الإدارة في الواجهة');
end $$;

select public.register_school(
  'trialconv', 'مدرسة التحويل', 'https://eeeeeeeeeeeeeeeeeeee.supabase.co',
  'sb_publishable_' || repeat('e', 30), false, repeat('t', 40), '0662223344');

-- 6) واجهة المطوّر: الحسابات بأجهزتها، واحتمال التكرار، والدمج اليدوي، ومعالج التحويل، والتحويل، والدفع دون تمديد.
do $$
declare
  phone uuid := test.account_of(test.h('phone-1'));
  twin uuid;
  overview jsonb;
  entry jsonb;
  twin_entry jsonb;
  bad_key jsonb;
  bad_secret jsonb;
  bad_token jsonb;
  bad_jwt jsonb;
  bad_publishable jsonb;
  saved jsonb;
  saved2 jsonb;
  denied jsonb;
  merge_result jsonb;
  missing jsonb;
  converted jsonb;
  after jsonb;
  until_before timestamptz;
  no_extend jsonb;
  extend jsonb;
begin
  -- حساب آخر يشترك مع حساب الهاتف في قيمة عتاد بوزن 1 (رقم لوحة مكرّر).
  set local role anon;
  perform public.claim_trial_v2(test.h('twin-pc'), jsonb_build_array(
      test.sig('win_machine', 'twin'), test.sig('board_serial', 'b1')),
    'windows', 'Twin', '1.9.0', null, null, true);
  perform public.trial_contact(test.h('twin-pc'), 'سليم', '0779998877');
  overview := public.dev_overview('dev-password-123');
  reset role;
  twin := test.account_of(test.h('twin-pc'));
  select t.value into entry from jsonb_array_elements(overview -> 'trial_accounts') t where (t.value ->> 'id')::uuid = phone;
  select t.value into twin_entry from jsonb_array_elements(overview -> 'trial_accounts') t where (t.value ->> 'id')::uuid = twin;
  perform test.expect(entry ->> 'name' = 'سليم' and entry ->> 'school_name' = 'مدرسة الأمل', 'بطاقة الحساب: ' || entry::text);
  perform test.expect(jsonb_array_length(entry -> 'devices') = 6, 'أجهزته الستة');
  perform test.expect(not exists (
    select 1 from jsonb_array_elements(entry -> 'devices') d where char_length(d ->> 'device') <> 8
  ), 'أول 8 خانات فقط من بصمة الجهاز');
  perform test.expect(entry -> 'suspects' ? twin::text, 'احتمال تكرار: ' || (entry -> 'suspects')::text);
  perform test.expect(twin_entry -> 'suspects' ? phone::text, 'في الاتجاهين');

  set local role anon;
  denied := public.dev_merge_trials('wrong-password', phone, twin);
  merge_result := public.dev_merge_trials('dev-password-123', twin, phone);
  missing := public.dev_merge_trials('dev-password-123', phone, gen_random_uuid());
  bad_key := public.dev_trial_conversion('dev-password-123', phone, '{"password":"x"}');
  bad_secret := public.dev_trial_conversion('dev-password-123', phone, '{"publishable_key":"sb_secret_abc"}');
  bad_token := public.dev_trial_conversion('dev-password-123', phone, '{"project_ref":"sbp_0123456789"}');
  bad_jwt := public.dev_trial_conversion('dev-password-123', phone, '{"school_name":"eyJhbGciOi"}');
  bad_publishable := public.dev_trial_conversion('dev-password-123', phone, '{"publishable_key":"abc"}');
  saved := public.dev_trial_conversion('dev-password-123', phone,
    '{"slug":"alamal","school_name":"مدرسة الأمل","owner_phone":"0662223344","listed":true,"steps":{"0":true,"1":true}}');
  saved2 := public.dev_trial_conversion('dev-password-123', phone,
    '{"project_ref":"cccccccccccccccccccc","publishable_key":"sb_publishable_abc_DEF-1","steps":{"3":true}}');
  missing := public.dev_convert_trial('dev-password-123', phone, 'no-such-school');
  converted := public.dev_convert_trial('dev-password-123', phone, 'trialconv');
  after := public.claim_trial_v2(test.h('laptop'), '[]'::jsonb, null, null, null, null, null, false);
  reset role;
  perform test.expect(denied ->> 'error' = 'denied', 'الدمج للمطوّر وحده');
  perform test.expect((merge_result -> 'account' ->> 'id')::uuid = phone, 'يبقى الأقدم');
  perform test.expect(test.account_of(test.h('twin-pc')) = phone, 'جهاز التوأم انتقل');
  perform test.expect(bad_key ->> 'error' = 'invalid' and bad_secret ->> 'error' = 'invalid'
    and bad_token ->> 'error' = 'invalid' and bad_jwt ->> 'error' = 'invalid' and bad_publishable ->> 'error' = 'invalid',
    'لا مفاتيح غير مسموحة ولا أسرار');
  perform test.expect((saved2 ->> 'ok')::boolean, 'حُفظ التقدم');
  perform test.expect(saved2 -> 'conversion' ->> 'slug' = 'alamal'
    and saved2 -> 'conversion' -> 'steps' = '{"0":true,"1":true,"3":true}'::jsonb
    and saved2 -> 'conversion' ->> 'publishable_key' = 'sb_publishable_abc_DEF-1',
    'التقدم يُدمج: ' || (saved2 -> 'conversion')::text);
  perform test.expect(missing ->> 'error' = 'not_found', 'مدرسة غير موجودة');
  perform test.expect(converted -> 'account' -> 'converted' ->> 'slug' = 'trialconv', 'حُوِّلت');
  perform test.expect(after -> 'converted' ->> 'school' = 'مدرسة التحويل'
    and after -> 'converted' ->> 'phone_hint' = '06•••••344', 'الأجهزة ترى مدرستها: ' || after::text);

  -- الدفع: العربون دون تمديد لا يغيّر الموعد، والنسخة الخماسية تمدّد كما كانت.
  select s.license_until into until_before from public.schools s where s.slug = 'trialconv';
  set local role anon;
  no_extend := public.dev_record_payment('dev-password-123', 'trialconv', 5000, 'deposit', 'عربون', false);
  reset role;
  perform test.expect((no_extend ->> 'ok')::boolean, 'سُجّل العربون');
  perform test.expect((select s.license_until from public.schools s where s.slug = 'trialconv') is not distinct from until_before,
    'دون تمديد: الموعد كما هو');
  set local role anon;
  extend := public.dev_record_payment('dev-password-123', 'trialconv', 5000, 'deposit', 'عربون ثانٍ');
  reset role;
  perform test.expect((extend ->> 'ok')::boolean
    and (select s.license_until from public.schools s where s.slug = 'trialconv') > coalesce(until_before, now()),
    'الخماسية تمدّد');
end $$;

-- 7) الجداول مغلقة، و11 محاولة ربط خاطئة ⇒ rate_limited.
do $$
declare
  result jsonb;
  attempts int := 0;
begin
  perform test.expect(test.anon_denied('select count(*) from public.trial_accounts'), 'trial_accounts مغلق');
  perform test.expect(test.anon_denied('select count(*) from public.trial_signals'), 'trial_signals مغلق');
  perform test.expect(test.anon_denied('select count(*) from public.trial_link_codes'), 'trial_link_codes مغلق');
  perform test.expect(test.anon_denied('select app.merge_trial_accounts(gen_random_uuid(), gen_random_uuid())'),
    'الدمج الداخلي مغلق');
  delete from app.lookup_attempts a where a.who = 'link:local';
  set local role anon;
  loop
    result := public.trial_link_redeem(test.h('guesser'), '000000', '[]'::jsonb, null, null, null);
    exit when result ->> 'error' <> 'invalid' or attempts > 20;
    attempts := attempts + 1;
  end loop;
  reset role;
  perform test.expect(attempts = 10 and result ->> 'error' = 'rate_limited', 'بعد 10 خاطئة: ' || attempts);
end $$;
