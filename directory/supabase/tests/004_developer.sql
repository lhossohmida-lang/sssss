-- واجهة المطوّر (0005): كلمة سر المطوّر وحدّ محاولاتها، والدفعات والترخيص، وطلبات استعادة كلمة السر.
select public.register_school(
  'devtest', 'مدرسة المطوّر', 'https://ffffffffffffffffffff.supabase.co',
  'sb_publishable_' || repeat('f', 30), true, repeat('g', 40), null);

do $$
declare
  before_config jsonb;
  denied jsonb;
  overview jsonb;
  school jsonb;
  paid jsonb;
  until_first timestamptz;
  until_second timestamptz;
  payment uuid;
  submitted boolean;
  unknown_school boolean;
  request uuid := gen_random_uuid();
  recovery jsonb;
  resolved jsonb;
  device jsonb;
  zero jsonb;
  missing jsonb;
  short_token boolean;
  closed boolean := false;
begin
  set local role anon;
  before_config := public.dev_overview('dev-password-123');
  reset role;
  perform test.expect(before_config ->> 'error' = 'not_configured', 'دون كلمة سر: غير مضبوط');

  perform app.set_developer_password('dev-password-123');
  begin
    perform app.set_developer_password('short');
    perform test.expect(false, 'كلمة سر قصيرة تُرفض');
  exception when raise_exception then
    null;
  end;

  set local role anon;
  denied := public.dev_overview('wrong-password');
  overview := public.dev_overview('dev-password-123');
  reset role;
  perform test.expect(denied ->> 'error' = 'denied', 'كلمة سر خاطئة تُرفض');
  perform test.expect(overview ? 'schools' and overview ? 'recoveries', 'الصحيحة تعيد المدارس والطلبات');
  select s.value into school from jsonb_array_elements(overview -> 'schools') s
   where s.value ->> 'slug' = 'devtest';
  perform test.expect(school is not null, 'المدرسة الجديدة في القائمة');
  perform test.expect((school ->> 'paid')::int = 0, 'لم تدفع شيئاً بعد');
  perform test.expect(school ->> 'license_state' = 'deposit', 'تبدأ بالعربون');

  -- العربون: شهر من نهاية الشهر الجاري، ثم شهر آخر يُضاف إليه.
  update public.schools set license_until = now() + interval '3 days' where slug = 'devtest';
  set local role anon;
  paid := public.dev_record_payment('dev-password-123', 'devtest', 9000, 'deposit', 'واتساب');
  reset role;
  perform test.expect((paid ->> 'ok')::boolean, 'سُجّل العربون');
  until_first := (paid -> 'school' ->> 'license_until')::timestamptz;
  perform test.expect(
    until_first between now() + interval '1 month 2 days' and now() + interval '1 month 4 days',
    'شهر يُضاف إلى ما بقي: ' || until_first);
  perform test.expect((paid -> 'school' ->> 'paid')::int = 9000, 'مجموع المدفوع 9000');

  -- انتهى الترخيص: الشهر يُحسب من اليوم.
  update public.schools set license_until = now() - interval '10 days' where slug = 'devtest';
  set local role anon;
  paid := public.dev_record_payment('dev-password-123', 'devtest', 9000, 'deposit', null);
  reset role;
  until_second := (paid -> 'school' ->> 'license_until')::timestamptz;
  perform test.expect(
    until_second between now() + interval '27 days' and now() + interval '32 days',
    'بعد الانتهاء: شهر من اليوم');

  -- الباقي: نهائي، والعربون بعده لا يُنقصه.
  set local role anon;
  paid := public.dev_record_payment('dev-password-123', 'devtest', 36000, 'remainder', null);
  reset role;
  perform test.expect(paid -> 'school' ->> 'license_state' = 'perpetual', 'الباقي يجعله نهائياً');
  perform test.expect(paid -> 'school' -> 'license_until' = 'null'::jsonb, 'بلا موعد انتهاء');
  perform test.expect((paid -> 'school' ->> 'paid')::int = 54000, 'المجموع 54000');
  set local role anon;
  paid := public.dev_record_payment('dev-password-123', 'devtest', 1000, 'deposit', null);
  reset role;
  perform test.expect(paid -> 'school' ->> 'license_state' = 'perpetual', 'العربون لا يُنقص النهائي');
  perform test.expect(jsonb_array_length(paid -> 'school' -> 'payments') = 4, 'أربع دفعات');

  -- حذف دفعة خاطئة، وضبط الترخيص يدوياً، ومدخلات غير صالحة.
  perform test.expect((paid -> 'school' -> 'payments' -> 0 ->> 'amount')::int = 1000, 'الأحدث أولاً');
  select (p.value ->> 'id')::uuid into payment from jsonb_array_elements(paid -> 'school' -> 'payments') p
   where (p.value ->> 'amount')::int = 1000;
  set local role anon;
  paid := public.dev_delete_payment('dev-password-123', payment);
  school := public.dev_set_license('dev-password-123', 'devtest', 'deposit', now() - interval '1 minute');
  zero := public.dev_record_payment('dev-password-123', 'devtest', 0, 'deposit', null);
  missing := public.dev_record_payment('dev-password-123', 'nope', 10, 'other', null);
  denied := public.dev_record_payment('wrong-password', 'devtest', 10, 'other', null);
  reset role;
  perform test.expect((paid -> 'school' ->> 'paid')::int = 54000, 'حُذفت الدفعة الأخيرة');
  perform test.expect(school -> 'school' ->> 'license_state' = 'deposit', 'ضبط يدوي');
  perform test.expect(zero ->> 'error' = 'invalid', 'مبلغ صفر يُرفض');
  perform test.expect(missing ->> 'error' = 'not_found', 'مدرسة مجهولة');
  perform test.expect(denied ->> 'error' = 'denied', 'تسجيل دفعة بكلمة خاطئة يُرفض');

  -- طلب استعادة من خادم المدرسة، ثم يراه المطوّر برمزه، ثم يُنهيه.
  set local role anon;
  submitted := public.submit_recovery(
    'https://ffffffffffffffffffff.supabase.co/', request, repeat('t', 64), 'أحمد', 'teacher', '0550123456');
  unknown_school := public.submit_recovery(
    'https://zzzzzzzzzzzzzzzzzzzz.supabase.co', gen_random_uuid(), repeat('t', 64), 'أحمد', 'teacher',
    '0550123456');
  short_token := public.submit_recovery(
    'https://ffffffffffffffffffff.supabase.co', gen_random_uuid(), 'قصير', 'أحمد', 'teacher', '0550123456');
  overview := public.dev_overview('dev-password-123');
  reset role;
  perform test.expect(not short_token, 'رمز قصير يُرفض');
  perform test.expect(submitted, 'قُبل طلب المدرسة المسجَّلة');
  perform test.expect(not unknown_school, 'مدرسة غير مسجَّلة تُرفض');
  select r.value into recovery from jsonb_array_elements(overview -> 'recoveries') r
   where (r.value ->> 'request_id')::uuid = request;
  perform test.expect(recovery ->> 'token' = repeat('t', 64), 'المطوّر يرى الرمز');
  perform test.expect(recovery ->> 'school_name' = 'مدرسة المطوّر', 'واسم المدرسة');
  perform test.expect(recovery ->> 'phone' = '0550123456', 'ورقم الهاتف');
  set local role anon;
  resolved := public.dev_resolve_recovery('dev-password-123', (recovery ->> 'id')::uuid, 'done');
  overview := public.dev_overview('dev-password-123');
  device := public.dev_register_device('dev-password-123', repeat('i', 20));
  begin
    perform count(*) from public.recovery_requests;
  exception when insufficient_privilege then
    closed := true;
  end;
  reset role;
  perform test.expect((resolved ->> 'ok')::boolean, 'أُنهي الطلب');
  perform test.expect((device ->> 'ok')::boolean, 'سُجّل الجهاز');
  perform test.expect(jsonb_array_length(overview -> 'recoveries') = 0, 'لا طلبات منتظِرة بعد الإنهاء');
  perform test.expect(closed, 'جدول الطلبات مغلق بالمفتاح العام');
end $$;

-- الدوال الخاصة مغلقة أمام المفتاح العام.
select test.expect(test.anon_denied($$select app.set_developer_password('another-password-1')$$),
  'ضبط كلمة سر المطوّر ليس للمفتاح العام');
select test.expect(test.anon_denied($$select * from public.school_payments$$), 'الدفعات مغلقة');
select test.expect(test.anon_denied($$select * from app.developer_secret$$), 'البصمة مغلقة');
