-- مدة تجربة كل شخص (0007): سبعة أيام لكل تجربة جديدة (0015)، وثلاثة لما بدأ قبلها، ويغيّرها المطوّر وحده لجهاز بعينه، فيعيدها claim_trial ويعرضها dev_overview.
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

  perform test.expect((before_call ->> 'days')::int = 3, 'جهاز بدأ قبل 0015 يبقى على ثلاثة أيام: ' || before_call::text);
  perform test.expect(denied ->> 'error' = 'denied', 'كلمة سر خاطئة لا تغيّر المدة');
  perform test.expect(bad ->> 'error' = 'invalid_days', 'مدة غير صالحة تُرفض');
  perform test.expect(missing ->> 'error' = 'not_found', 'جهاز غير معروف');
  perform test.expect((set_ok ->> 'ok')::boolean and (set_ok ->> 'days')::int = 14, 'ضُبطت أربعة عشر يوماً');
  perform test.expect((after_call ->> 'days')::int = 14, 'claim_trial يعيد المدة الجديدة: ' || after_call::text);
  perform test.expect(after_call ->> 'started_at' = before_call ->> 'started_at', 'وقت أول بدء لا يتغيّر');
  select t.value into lead from jsonb_array_elements(overview -> 'trials') t
   where t.value ->> 'device' = repeat('c', 64);
  perform test.expect((lead ->> 'trial_days')::int = 14, 'الواجهة تعرض المدة');

  -- null هي مدة ما بدأ قبل 0015: ثلاثة أيام، فلا يعيد الأسبوع تجربة قديمة انتهت.
  set local role anon;
  reset_call := public.dev_set_trial_days('dev-password-123', repeat('c', 64), null);
  after_call := public.claim_trial(repeat('c', 64));
  reset role;
  perform test.expect((reset_call ->> 'days')::int = 3 and (after_call ->> 'days')::int = 3, 'null تبقى ثلاثة أيام (تجربة قديمة)');
end $$;

-- 0015 (أسبوع): حساب بدأ قبله (null) وانتهى قبل أيام يبقى منتهياً، وإعادة تطبيق الترحيل لا تغيّره؛ ومن ترك رقمه أولاً يأخذ الأسبوع.
do $$
declare
  old_account uuid;
  old_state jsonb;
  by_contact jsonb;
  fresh jsonb;
begin
  insert into public.trial_accounts (started_at, trial_days) values (now() - interval '5 days', null)
  returning id into old_account;
  old_state := app.trial_state(old_account);
  perform test.expect((old_state ->> 'days')::int = 3, 'تجربة قديمة: ثلاثة أيام: ' || old_state::text);
  delete from public.trial_accounts a where a.id = old_account;

  set local role anon;
  perform public.trial_contact(repeat('7', 64), 'أمين', '0550777777');
  by_contact := public.claim_trial(repeat('7', 64));
  fresh := public.claim_trial(repeat('8', 64));
  reset role;
  perform test.expect((fresh ->> 'days')::int = 7, 'تجربة جديدة من نسخة قديمة: سبعة أيام: ' || fresh::text);
  perform test.expect((by_contact ->> 'days')::int = 7, 'بدأت من الاسم والرقم: سبعة أيام: ' || by_contact::text);
end $$;
