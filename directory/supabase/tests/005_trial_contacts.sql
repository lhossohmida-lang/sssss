-- اسم صاحب التجربة ورقمه (0006): يُحفظان لجهاز جرّب من قبل (بوقت بدئه الأول) ولجهاز جديد، ويُرفض غير الصالح، ويراهما
-- المطوّر وحده ويعلّم من تابعه. كلمة سر المطوّر ضُبطت في 004.
do $$
declare
  old_start timestamptz;
  saved boolean;
  fresh boolean;
  bad_phone boolean;
  bad_name boolean;
  bad_device boolean;
  overview jsonb;
  denied jsonb;
  lead jsonb;
  followed jsonb;
  missing jsonb;
  closed boolean := false;
begin
  -- تجربة من إصدار سابق: بصمة بلا اسم بدأت قبل أسبوع.
  insert into public.trial_devices (device_hash, started_at)
  values (repeat('c', 64), now() - interval '7 days');
  select started_at into old_start from public.trial_devices where device_hash = repeat('c', 64);

  set local role anon;
  saved := public.trial_contact(repeat('c', 64), '  كريم بن علي ', '0550123456');
  fresh := public.trial_contact(repeat('d', 64), 'سعاد', '0661234567');
  bad_phone := public.trial_contact(repeat('e', 64), 'أحمد', '12345');
  bad_name := public.trial_contact(repeat('e', 64), 'أ', '0550123456');
  bad_device := public.trial_contact('ليست بصمة', 'أحمد', '0550123456');
  denied := public.dev_overview('wrong-password');
  overview := public.dev_overview('dev-password-123');
  begin
    perform contact_phone from public.trial_devices;
  exception when insufficient_privilege then
    closed := true;
  end;
  reset role;

  perform test.expect(saved and fresh, 'يُحفظ الاسم والرقم لجهاز قديم وجديد');
  perform test.expect(not bad_phone and not bad_name and not bad_device, 'يُرفض الرقم والاسم والبصمة غير الصالحة');
  perform test.expect(not exists (select 1 from public.trial_devices where device_hash = repeat('e', 64)),
    'المرفوض لا يُسجَّل');
  perform test.expect(closed, 'الجدول مغلق بالمفتاح العام');
  perform test.expect(denied ->> 'error' = 'denied', 'كلمة سر خاطئة لا ترى التجارب');
  perform test.expect(jsonb_array_length(overview -> 'trials') = 2, 'تجربتان باسم: ' || (overview -> 'trials')::text);
  perform test.expect((overview ->> 'anonymous_trials')::int = 2, 'تجربتا 003 بلا اسم');

  select t.value into lead from jsonb_array_elements(overview -> 'trials') t
   where t.value ->> 'device' = repeat('c', 64);
  perform test.expect(lead ->> 'name' = 'كريم بن علي', 'الاسم دون مسافات: ' || (lead ->> 'name'));
  perform test.expect(lead ->> 'phone' = '0550123456', 'الرقم');
  perform test.expect((lead ->> 'started_at')::timestamptz = old_start, 'يبقى وقت أول بدء الحقيقي');
  perform test.expect(lead ->> 'contact_at' is not null and not (lead ->> 'followed')::boolean, 'لم يُتابَع بعد');
  perform test.expect((overview -> 'trials' -> 0 ->> 'device') = repeat('d', 64), 'الأحدث بدءاً أولاً');

  -- إعادة الإرسال تحدّث الاسم والرقم ولا تغيّر وقت البدء.
  set local role anon;
  saved := public.trial_contact(repeat('c', 64), 'كريم', '0770000000');
  followed := public.dev_follow_trial('dev-password-123', repeat('c', 64), true);
  missing := public.dev_follow_trial('dev-password-123', repeat('f', 64), true);
  overview := public.dev_overview('dev-password-123');
  reset role;
  select t.value into lead from jsonb_array_elements(overview -> 'trials') t
   where t.value ->> 'device' = repeat('c', 64);
  perform test.expect(lead ->> 'phone' = '0770000000' and lead ->> 'name' = 'كريم', 'تحديث الاسم والرقم');
  perform test.expect((lead ->> 'started_at')::timestamptz = old_start, 'وقت البدء لا يتغيّر بالتحديث');
  perform test.expect((followed ->> 'ok')::boolean and (lead ->> 'followed')::boolean, 'تمّت المتابعة');
  perform test.expect(missing ->> 'error' = 'not_found', 'جهاز غير معروف');
end $$;
