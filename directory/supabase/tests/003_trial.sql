-- التجربة مرة واحدة لكل جهاز (0004): أول طلب يسجّل الوقت، والثاني يعيد الوقت الأول نفسه، وبصمة غير صالحة لا ترمي.
do $$
declare
  first_call jsonb;
  second_call jsonb;
  other jsonb;
  bad jsonb;
  rows_before int;
  denied boolean := false;
begin
  set local role anon;
  first_call := public.claim_trial(repeat('a', 64));
  second_call := public.claim_trial(repeat('a', 64));
  other := public.claim_trial(repeat('b', 64));
  bad := public.claim_trial('ليست بصمة');
  begin
    perform count(*) from public.trial_devices;
  exception when insufficient_privilege then
    denied := true;
  end;
  reset role;
  perform test.expect(first_call ->> 'started_at' is not null, 'أول طلب يسجّل وقتاً');
  perform test.expect(first_call ->> 'started_at' = second_call ->> 'started_at', 'الثاني يعيد وقت الأول');
  perform test.expect(other ->> 'started_at' is not null, 'جهاز آخر يُسجَّل');
  perform test.expect(bad is null, 'بصمة غير صالحة تعيد null');
  perform test.expect(public.claim_trial(null) is null, 'null لا يرمي');
  perform test.expect(denied, 'الجدول مغلق بالمفتاح العام');
  select count(*) into rows_before from public.trial_devices;
  perform test.expect(rows_before = 2, 'صفان فقط: ' || rows_before);
end $$;
