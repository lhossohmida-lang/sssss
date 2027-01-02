-- المساعدة من بعيد (0017). كل ما فيه داخل معاملة تُلغى في آخره.
begin;
create or replace function test.r_is(p_got text, p_want text, p_what text) returns void language plpgsql as $$
begin
  if p_got is distinct from p_want then raise exception '%: % بدل %', p_what, p_got, p_want; end if;
end $$;

-- بديل محلي لمخطط realtime، ثم يُعاد تطبيق الترحيل فوقه ليضع قاعدتي القناة الخاصة.
create schema realtime;
create table realtime.messages (id bigint generated always as identity, topic text, extension text, payload jsonb);
alter table realtime.messages enable row level security;
create function realtime.topic() returns text language sql stable as $$ select current_setting('realtime.topic', true) $$;
grant usage on schema realtime to anon, authenticated;
grant select, insert on realtime.messages to anon, authenticated;
\ir ../migrations/0017_remote_help.sql
\ir ../migrations/0017_remote_help.sql

delete from app.developer_secret;
insert into app.developer_secret (id, salt, hash) values (true, 's', encode(sha256(convert_to('s:dev-password', 'UTF8')), 'hex'));
delete from app.help_sessions;
delete from app.lookup_attempts;
delete from schools;
insert into schools (slug, name, url, publishable_key, features) values
  ('r-on', 'مدرسة أ', 'https://ronaronaronaronarona.supabase.co', 'sb_publishable_' || repeat('a', 31), '{"remote_help": true}'),
  ('r-off', 'مدرسة ب', 'https://roffroffroffroffroff.supabase.co', 'sb_publishable_' || repeat('b', 31), '{}');
select public.claim_trial_v2(test.h('r-dev'), '[]'::jsonb, 'windows', 'pc', '1.9.0', null, null, true);

create temp table r (k text primary key, v jsonb) on commit drop;
create function test.r_open(p_k text, p_school text, p_device text default null) returns text language sql as $$
  insert into r values (p_k, public.help_open(p_school, p_device, 'هاتف')) on conflict (k) do update set v = excluded.v
  returning coalesce(v ->> 'error', 'ok')
$$;
create function test.r_sync(p_k text, p_do text default null, p_bytes bigint default 0) returns jsonb language sql as $$
  select public.help_sync((v ->> 'id')::uuid, v ->> 'secret', p_do, p_bytes, 1) from r where k = p_k
$$;
create function test.r_dev(p_k text, p_do text default null) returns jsonb language sql as $$
  select public.dev_help('dev-password', (v ->> 'id')::uuid, p_do) from r where k = p_k
$$;

-- مطفأة حتى يشغّلها المطوّر من شاشته.
select test.r_is((select column_default from information_schema.columns
  where table_schema = 'app' and table_name = 'help_config' and column_name = 'enabled'), 'false', 'مطفأة أول مرة');
update app.help_config set enabled = false;
select test.r_is(test.r_open('a', 'https://ronaronaronaronarona.supabase.co'), 'off', 'الخدمة مطفأة');
select test.r_is(public.dev_help_config('dev-password', true, null) ->> 'enabled', 'true', 'شغّلها المطوّر');

-- لا تُفتح إلا لمدرسة شُغّلت لها الميزة، أو لتجربة معروفة.
select test.r_is(test.r_open('off', 'https://roffroffroffroffroff.supabase.co'), 'off', 'مدرسة لم تُشغّل لها');
select test.r_is(test.r_open('none', 'https://unknown.supabase.co'), 'off', 'مدرسة مجهولة');
select test.r_is(test.r_open('dev0', null, test.h('r-unknown')), 'off', 'جهاز تجربة مجهول');
select test.r_is(test.r_open('a', 'https://RonAronaronaronarona.supabase.co/'), 'ok', 'مدرسة مشغّلة');
select test.r_is(test.r_open('t', null, test.h('r-dev')), 'ok', 'تجربة');

-- المطوّر بكلمة سره وحدها.
select test.r_is(public.dev_help_list('wrong') ->> 'error', 'denied', 'كلمة خاطئة');
select test.r_is(public.dev_help('wrong', gen_random_uuid(), 'ask') ->> 'error', 'denied', 'كلمة خاطئة');
select test.r_is(public.dev_help_config('wrong', false, false) ->> 'error', 'denied', 'كلمة خاطئة');
select test.r_is(jsonb_array_length(public.dev_help_list('dev-password') -> 'sessions')::text, '2', 'منتظران');
select test.r_is((select count(*) from jsonb_array_elements(public.dev_help_list('dev-password') -> 'sessions') x
  where x ->> 'name' = 'مدرسة أ')::text, '1', 'باسم المدرسة');

-- قبل القبول: لا قناة، وقبول بلا طلب لا يفعل شيئاً، والسرّ الخاطئ لا يرى شيئاً.
select test.r_is(test.r_sync('a', 'accept') ->> 'stage', 'waiting', 'لا قبول قبل الطلب');
select test.r_is(test.r_dev('a', 'ask') ->> 'stage', 'asked', 'طلب');
select test.r_is((test.r_dev('a') ->> 'number' ~ '^[0-9]{4}$')::text, 'true', 'رقم من 4');
select test.r_is(test.r_sync('a') ->> 'number', test.r_dev('a') ->> 'number', 'الرقم نفسه عند الطرفين');
select test.r_is(test.r_dev('a') ->> 'topic', null, 'لا قناة قبل القبول');
select test.r_is(public.help_sync((select (v ->> 'id')::uuid from r where k = 'a'), 'x', 'accept') ->> 'stage', 'ended', 'سرّ خاطئ');
select test.r_is(test.r_sync('a') ->> 'stage', 'asked', 'ولم يغيّر شيئاً');

-- القبول يفتح القناة بالاسم نفسه للطرفين، وربع ساعة.
select test.r_is(test.r_sync('a', 'accept') ->> 'stage', 'live', 'قُبل');
select test.r_is((test.r_dev('a') ->> 'topic' ~ '^[0-9a-f]{64}$')::text, 'true', 'اسم عشوائي');
select test.r_is(test.r_sync('a') ->> 'topic', test.r_dev('a') ->> 'topic', 'الاسم نفسه');
select test.r_is(test.r_sync('a') ->> 'seconds_left', '900', 'ربع ساعة');
select test.r_is(test.r_dev('t', 'ask') ->> 'error', 'busy', 'جلسة واحدة حية');

-- قناة البث: صاحب الاسم وحده، وما دامت حية.
insert into r select 'topic', test.r_sync('a');
create function test.r_can(p_topic text) returns text language plpgsql as $$
begin
  perform set_config('realtime.topic', p_topic, true);
  set local role anon;
  begin
    insert into realtime.messages (topic, extension) values (p_topic, 'broadcast');
  exception when insufficient_privilege then
    reset role;
    return 'no';
  end;
  reset role;
  return 'yes';
end $$;
grant select on r to anon;
select test.r_is(test.r_can('help:' || (select v ->> 'topic' from r where k = 'topic')), 'yes', 'جلسة حية');
select test.r_is(test.r_can('help:' || repeat('0', 64)), 'no', 'اسم مخترع');
select test.r_is(test.r_can('help:'), 'no', 'بلا اسم');

-- التمديد حتى ساعتين، والسقف الشهري، والإنهاء يقفل القناة.
update app.help_sessions set started_at = now() - interval '119 minutes', live_until = now() + interval '30 seconds' where stage = 'live';
select test.r_is(test.r_sync('a', 'extend') ->> 'seconds_left', '60', 'لا تمديد بعد ساعتين');
select test.r_is(test.r_sync('a', null, 2147483648) ->> 'stage', 'live', 'حجم');
select test.r_is(public.dev_help_list('dev-password') ->> 'month_bytes', '1000000000', 'ما يُصدَّق من جلسة واحدة محدود');
select test.r_is(test.r_sync('a', 'end') ->> 'reason', 'customer', 'أوقفها صاحبها');
select test.r_is(test.r_can('help:' || (select v ->> 'topic' from r where k = 'topic')), 'no', 'انتهت');
select test.r_is(test.r_sync('a', 'accept') ->> 'stage', 'ended', 'لا تعود');
select test.r_is(test.r_dev('a', 'ask') ->> 'stage', 'ended', 'ولا تُطلب');
update app.help_config set month_bytes = 1000;
select test.r_is(test.r_dev('t', 'ask') ->> 'error', 'limit', 'السقف الشهري');
update app.help_config set month_bytes = 2147483648;

-- طلب بلا جواب يموت بعد دقيقتين، ومن أغلق تطبيقه يختفي، والمدة تنهي الجلسة وحدها.
select test.r_dev('t', 'ask');
update app.help_sessions set asked_at = now() - interval '3 minutes' where stage = 'asked';
select test.r_is(test.r_sync('t', 'accept') ->> 'stage', 'waiting', 'القبول المتأخر لا يُقبل');
select test.r_dev('t', 'ask');
select test.r_is(test.r_sync('t', 'accept') ->> 'stage', 'live', 'حية');
update app.help_sessions set live_until = now() - interval '1 second' where stage = 'live';
select test.r_is(test.r_sync('t', 'extend') ->> 'reason', 'time', 'انتهت مدتها');
select test.r_is(test.r_open('gone', null, test.h('r-dev')), 'ok', 'من جديد');
update app.help_sessions set seen_at = now() - interval '2 minutes' where stage = 'waiting';
select test.r_is(jsonb_array_length(public.dev_help_list('dev-password') -> 'sessions')::text, '0', 'أغلق تطبيقه');

-- الرفض، وإيقاف المطوّر، وإيقاف الميزة كلها.
select test.r_open('b', 'https://ronaronaronaronarona.supabase.co');
select test.r_dev('b', 'ask');
select test.r_is(test.r_sync('b', 'refuse') ->> 'reason', 'refused', 'رفض');
select test.r_open('c', 'https://ronaronaronaronarona.supabase.co');
select test.r_is(test.r_dev('c', 'end') ->> 'reason', 'developer', 'أوقفها المطوّر');
select test.r_is(test.r_sync('c') ->> 'stage', 'ended', 'ويعلم صاحبها');
select test.r_open('d', 'https://ronaronaronaronarona.supabase.co');
select test.r_is(public.dev_help_config('dev-password', false, null) ->> 'enabled', 'false', 'إيقاف عام');
select test.r_is(test.r_sync('d') ->> 'stage', 'ended', 'ينهي المفتوح');
select test.r_is(test.r_open('e', 'https://ronaronaronaronarona.supabase.co'), 'off', 'ولا جديد');
select test.r_is(public.dev_help_config('dev-password', true, false) ->> 'trials', 'false', 'دون التجارب');
select test.r_is(test.r_open('f', null, test.h('r-dev')), 'off', 'تجربة موقوفة');
select test.r_is(test.r_open('g', 'https://ronaronaronaronarona.supabase.co'), 'ok', 'والمدرسة تعمل');

-- لا أحد يبلغ الجدولين بالمفتاح العام.
select test.r_is(test.anon_denied('select * from app.help_sessions')::text, 'true', 'الجلسات مغلقة');
select test.r_is(test.anon_denied('select * from app.help_config')::text, 'true', 'الضبط مغلق');
rollback;
