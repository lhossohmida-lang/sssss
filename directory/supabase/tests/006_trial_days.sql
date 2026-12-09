-- مدة تجربة كل شخص (0007): ثلاثة أيام افتراضياً، ويغيّرها المطوّر وحده لجهاز بعينه، فيعيدها claim_trial ويعرضها dev_overview.
do $$
declare
  before_call jsonb;
  after_call jsonb;
  reset_call jsonb;
  denied jsonb;
  bad jsonb;
  missing jsonb;
  set_ok jsonb;
  overview jsonb;
  lead jsonb;
begin
  set local role anon;
  before_call := public.claim_trial(repeat('c', 64));
  denied := public.dev_set_trial_days('wrong-password', repeat('c', 64), 14);
  bad := public.dev_set_trial_days('dev-password-123', repeat('c', 64), 0);
  missing := public.dev_set_trial_days('dev-password-123', repeat('9', 64), 7);
  set_ok := public.dev_set_trial_days('dev-password-123', repeat('c', 64), 14);
  after_call := public.claim_trial(repeat('c', 64));
  overview := public.dev_overview('dev-password-123');
  reset role;

  perform test.expect((before_call ->> 'days')::int = 3, 'المدة الافتراضية ثلاثة أيام: ' || before_call::text);
  perform test.expect(denied ->> 'error' = 'denied', 'كلمة سر خاطئة لا تغيّر المدة');
  perform test.expect(bad ->> 'error' = 'invalid_days', 'مدة غير صالحة تُرفض');
  perform test.expect(missing ->> 'error' = 'not_found', 'جهاز غير معروف');
  perform test.expect((set_ok ->> 'ok')::boolean and (set_ok ->> 'days')::int = 14, 'ضُبطت أربعة عشر يوماً');
  perform test.expect((after_call ->> 'days')::int = 14, 'claim_trial يعيد المدة الجديدة: ' || after_call::text);
  perform test.expect(after_call ->> 'started_at' = before_call ->> 'started_at', 'وقت أول بدء لا يتغيّر');
  select t.value into lead from jsonb_array_elements(overview -> 'trials') t
   where t.value ->> 'device' = repeat('c', 64);
  perform test.expect((lead ->> 'trial_days')::int = 14, 'الواجهة تعرض المدة');

  -- null يعيدها إلى الافتراضية.
  set local role anon;
  reset_call := public.dev_set_trial_days('dev-password-123', repeat('c', 64), null);
  after_call := public.claim_trial(repeat('c', 64));
  reset role;
  perform test.expect((reset_call ->> 'days')::int = 3 and (after_call ->> 'days')::int = 3, 'null يعيد الثلاثة');
end $$;
