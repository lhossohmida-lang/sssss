-- استعادة كلمة السر (0020): مطابقة الاسم ورقم الهاتف، ووضع كلمة السر المؤقتة بالرمز مرة واحدة، ورفع علامة تغييرها.
create or replace function test.recovery_expect(ok boolean, msg text) returns void
language plpgsql as $$
begin
  if not coalesce(ok, false) then
    raise exception 'FAILED: %', msg;
  end if;
end $$;

insert into teachers (id, created_at, updated_at, name, phone, email, rate_per_student, qr_code)
values ('rt1', 1, 1, 'أحمد بن علي', '0661234567', 'rt1@school.local', 1000, 'T-RECOVERY01')
on conflict (id) do nothing;
insert into user_accounts (id, created_at, updated_at, email, role, entity_id, display_name, must_change_password)
values ('acc-rt1', 1, 10, 'n-rt1@name.school.local', 'teacher', 'rt1', 'أحمد  بن علي', false)
on conflict (id) do nothing;

do $$
declare
  matched text;
  wrong_phone text;
  wrong_name text;
  bad_url text;
  token text := repeat('k', 64);
  request uuid;
  weak jsonb;
  wrong_token jsonb;
  done jsonb;
  again jsonb;
  account record;
begin
  set local role anon;
  -- الاسم بهمزة مختلفة وتشكيل ومسافات، والرقم بصيغة دولية: يطابق. دون pg_net (الاختبار) لا يُرسل.
  matched := public.request_password_recovery('  احمد بنُ علي ', '+213 661 23 45 67',
                                              'https://aaaaaaaaaaaaaaaaaaaa.supabase.co');
  wrong_phone := public.request_password_recovery('أحمد بن علي', '0661234568',
                                                  'https://aaaaaaaaaaaaaaaaaaaa.supabase.co');
  wrong_name := public.request_password_recovery('أحمد', '0661234567',
                                                 'https://aaaaaaaaaaaaaaaaaaaa.supabase.co');
  bad_url := public.request_password_recovery('أحمد بن علي', '0661234567', 'https://example.com');
  reset role;
  perform test.recovery_expect(matched in ('unavailable', 'sent'), 'الاسم والرقم يطابقان: ' || matched);
  perform test.recovery_expect(wrong_phone = 'no_match', 'رقم آخر لا يطابق');
  perform test.recovery_expect(wrong_name = 'no_match', 'اسم ناقص لا يطابق');
  perform test.recovery_expect(bad_url = 'no_match', 'عنوان مدرسة غير صالح');

  -- طلب سجّله الخادم (كما يفعل مع pg_net) برمز يعرفه المطوّر وحده.
  insert into app.password_recovery (account_id, token_hash)
  values ('acc-rt1', encode(sha256(convert_to(token, 'UTF8')), 'hex'))
  returning id into request;

  set local role anon;
  weak := public.complete_password_recovery(request, token, 'short');
  wrong_token := public.complete_password_recovery(request, repeat('x', 64), 'Temp2345');
  done := public.complete_password_recovery(request, token, 'Temp2345');
  again := public.complete_password_recovery(request, token, 'Other234');
  reset role;
  perform test.recovery_expect(weak ->> 'error' = 'weak', 'كلمة سر قصيرة');
  perform test.recovery_expect(wrong_token ->> 'error' = 'invalid', 'رمز خاطئ يُرفض');
  perform test.recovery_expect((done ->> 'ok')::boolean, 'الرمز الصحيح يضع كلمة السر');
  perform test.recovery_expect(done ->> 'phone' = '0661234567', 'رقم الهاتف من قاعدة المدرسة');
  perform test.recovery_expect(done ->> 'email' = 'n-rt1@name.school.local', 'بريد الدخول');
  perform test.recovery_expect(again ->> 'error' = 'invalid', 'الرمز يعمل مرة واحدة');
  select must_change_password, updated_at into account from user_accounts where id = 'acc-rt1';
  perform test.recovery_expect(account.must_change_password, 'يُطلب تغيير كلمة السر عند الدخول');
  perform test.recovery_expect(account.updated_at > 10, 'تغيّر وقت التحديث فتصل المزامنة');
end $$;

-- الجداول والدوال الداخلية مغلقة.
select test.login('acc-owner');
select test.denied($$select * from app.password_recovery$$, 'جدول الطلبات مغلق حتى للمالك');
select test.logout();
