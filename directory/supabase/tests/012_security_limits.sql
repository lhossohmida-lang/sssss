-- كلمة سر المطوّر بـbcrypt، وسجل أحداث الدليل وعدّاده (0013). كل ما فيه داخل معاملة تُلغى في آخره.
begin;

create or replace function test.q_expect(ok boolean, msg text) returns void language plpgsql as $$
begin
  if not coalesce(ok, false) then
    raise exception 'FAILED: %', msg;
  end if;
end $$;
create function test.q_from(p_addr text) returns void language sql as $$
  select set_config('request.headers', json_build_object('cf-connecting-ip', p_addr)::text, true)
$$;

delete from app.lookup_attempts;
delete from app.developer_addresses;
delete from app.security_events;
select test.q_from('10.9.0.1');

-- خادم فيه البصمة القديمة: أول دخول صحيح يحوّلها.
insert into app.developer_secret (id, salt, hash, strong)
values (true, 'q-salt', encode(sha256(convert_to('q-salt:Old-Developer-Pass', 'UTF8')), 'hex'), null)
on conflict (id) do update set salt = excluded.salt, hash = excluded.hash, strong = null;
select test.q_expect(app.developer_check('Wrong-Developer-Pass') = 'denied', 'كلمة خاطئة على البصمة القديمة');
select test.q_expect((select strong is null from app.developer_secret), 'والخاطئة لا تحوّل شيئاً');
select test.q_expect(app.developer_check('Old-Developer-Pass') = 'ok', 'الكلمة نفسها تبقى صالحة');
select test.q_expect((select strong ~ '^\$2a\$10\$' from app.developer_secret), 'وصارت bcrypt بكلفة 10');
select test.q_expect(app.developer_check('Old-Developer-Pass') = 'ok', 'وتعمل بعد التحويل');
select test.q_expect(app.developer_check('Old-Developer-Pasz') = 'denied', 'وما يشبهها لا');
-- البصمة السريعة لم تعد تكشف الكلمة.
select test.q_expect((select encode(sha256(convert_to(salt || ':Old-Developer-Pass', 'UTF8')), 'hex') <> hash
                        from app.developer_secret), 'لا تبقى بصمة SHA-256 للكلمة');

-- كلمة طويلة تختلف بعد أول 72 بايت: ليست هي.
select app.set_developer_password(repeat('a', 80) || '1');
select test.q_expect(app.developer_check(repeat('a', 80) || '1') = 'ok', 'كلمة طويلة');
select test.q_expect(app.developer_check(repeat('a', 80) || '2') = 'denied', 'آخرها محسوب');
select test.q_expect(app.developer_check(null) = 'denied' and app.developer_check(repeat('x', 5000)) = 'denied',
  'فارغة أو ضخمة');

-- التخمين من عناوين كثيرة: يُسجَّل عند العشرين مرة واحدة.
delete from app.lookup_attempts;
do $$
begin
  for i in 1..30 loop
    perform test.q_from('10.9.1.' || i);
    perform app.developer_check('Guess-' || i);
  end loop;
end $$;
select test.q_expect((select count(*) from app.security_events where kind = 'developer_password' and alerted) = 1,
  'تنبيه واحد للمطوّر');
select test.q_expect((select detail ? 'missed' and detail::text !~ 'Guess' from app.security_events limit 1),
  'بلا ما جُرّب من كلمات');

-- رمز الاستعادة يُمحى متى انتهى طلبه.
insert into schools (slug, name, url, publishable_key)
values ('q-school', 'مدرسة', 'https://qqqqqqqqqqqqqqqqqqqq.supabase.co', 'sb_publishable_' || repeat('q', 31));
insert into recovery_requests (school_id, request_id, token, account_name, role, phone)
select id, gen_random_uuid(), repeat('k', 64), 'أستاذ', 'teacher', '0550999999' from schools where slug = 'q-school';
update recovery_requests set account_name = 'أستاذ آخر' where phone = '0550999999';
select test.q_expect((select token = repeat('k', 64) from recovery_requests where phone = '0550999999'), 'يبقى ما دام منتظراً');
update recovery_requests set status = 'done' where phone = '0550999999';
select test.q_expect((select token = repeat('0', 32) from recovery_requests where phone = '0550999999'), 'ويُمحى بعده');

-- عدّاد دوال الخادم.
select test.q_expect(server_count('sheet:q', 86400, 1) = 1 and server_count('sheet:q', 86400, 1) = 2, 'يعدّ');
select test.q_expect(not has_function_privilege('anon', 'public.server_count(text,int,int)', 'execute'), 'ولا يبلغه المفتاح العام');

rollback;
