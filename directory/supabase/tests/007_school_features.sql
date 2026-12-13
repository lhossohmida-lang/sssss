-- مفاتيح الميزات لكل مدرسة (0008): المطوّر وحده يغيّرها، وschool_license يعيدها، وnull يعيد الافتراضي.
select public.register_school(
  'featuretest', 'مدرسة المفاتيح', 'https://hhhhhhhhhhhhhhhhhhhh.supabase.co',
  'sb_publishable_' || repeat('h', 30), false, repeat('i', 40), null);

do $$
declare
  before_call jsonb;
  denied jsonb;
  bad jsonb;
  missing jsonb;
  off_call jsonb;
  on_call jsonb;
  after_call jsonb;
  reset_call jsonb;
  reset_license jsonb;
  overview jsonb;
  school jsonb;
begin
  set local role anon;
  before_call := public.school_license('https://hhhhhhhhhhhhhhhhhhhh.supabase.co');
  denied := public.dev_set_feature('wrong-password', 'featuretest', 'assistant', false);
  bad := public.dev_set_feature('dev-password-123', 'featuretest', 'Bad-Name', false);
  missing := public.dev_set_feature('dev-password-123', 'no-such-school', 'assistant', false);
  off_call := public.dev_set_feature('dev-password-123', 'featuretest', 'assistant', false);
  on_call := public.dev_set_feature('dev-password-123', 'featuretest', 'sheet_import', true);
  after_call := public.school_license('https://hhhhhhhhhhhhhhhhhhhh.supabase.co');
  overview := public.dev_overview('dev-password-123');
  reset role;

  perform test.expect(before_call -> 'features' = '{}'::jsonb, 'مدرسة جديدة بلا استثناءات: ' || before_call::text);
  perform test.expect(denied ->> 'error' = 'denied', 'كلمة سر خاطئة لا تغيّر شيئاً');
  perform test.expect(bad ->> 'error' = 'invalid', 'اسم ميزة غير صالح يُرفض');
  perform test.expect(missing ->> 'error' = 'not_found', 'مدرسة غير معروفة');
  perform test.expect((off_call ->> 'ok')::boolean
    and off_call -> 'school' -> 'features' = '{"assistant": false}'::jsonb, 'أُوقف المساعد: ' || off_call::text);
  perform test.expect(on_call -> 'school' -> 'features' = '{"assistant": false, "sheet_import": true}'::jsonb,
    'الاستثناءان معاً: ' || on_call::text);
  perform test.expect(after_call -> 'features' = '{"assistant": false, "sheet_import": true}'::jsonb,
    'school_license يعيد المفاتيح: ' || after_call::text);
  perform test.expect(after_call ? 'state' and after_call ? 'now', 'الترخيص نفسه لم يتغيّر');
  select s.value into school from jsonb_array_elements(overview -> 'schools') s
   where s.value ->> 'slug' = 'featuretest';
  perform test.expect(school -> 'features' ->> 'assistant' = 'false', 'الواجهة تعرض المفاتيح');

  -- null يحذف الاستثناء، ولا يمسّ الترخيص ولا بقية المفاتيح.
  set local role anon;
  reset_call := public.dev_set_feature('dev-password-123', 'featuretest', 'assistant', null);
  reset_license := public.school_license('https://hhhhhhhhhhhhhhhhhhhh.supabase.co');
  reset role;
  perform test.expect(reset_call -> 'school' -> 'features' = '{"sheet_import": true}'::jsonb,
    'null يعيد المساعد إلى الافتراضي: ' || reset_call::text);
  perform test.expect(reset_license ->> 'state' = after_call ->> 'state', 'حالة الترخيص كما هي');
end $$;
