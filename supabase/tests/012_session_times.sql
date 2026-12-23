-- وقت الحصة الفعلي (0025): تكتبه الإدارة وحدها، ودفع الأستاذ لحصته ينجح ويبقيه كما هو.
-- بيانات خاصة بهذا الملف تُلغى في آخره.
begin;

-- يوم المدرسة (الجزائر)، وآخر يوم [p_weekday] حلّ فيه أو قبله، قبله بـ[p_weeks] أسابيع.
create function test.st_today() returns date
language sql stable as $$ select (now() at time zone 'Africa/Algiers')::date $$;
create function test.st_day(p_weekday int, p_weeks int default 0) returns text
language sql stable as $$
  select (test.st_today() - (extract(isodow from test.st_today())::int - p_weekday + 7) % 7 - 7 * p_weeks)::text
$$;
grant execute on all functions in schema test to authenticated, anon;

insert into subjects (id, created_at, updated_at, name, monthly_price)
values ('st-sub', 1, 1, 'مادة الدورة', 0);
insert into teachers (id, created_at, updated_at, name, phone, email, rate_per_student, qr_code)
values ('st-t', 1, 1, 'أستاذ الدورة', '0770300001', 'st-t@school.local', 0, 'T-HOURS00001');
insert into groups (id, created_at, updated_at, number, subject_id, teacher_id, sessions_per_cycle,
                    current_cycle_number, monthly_price, is_review, pay_model, hourly_rate)
values ('st-g', 1, 1, 1, 'st-sub', 'st-t', 8, 1, 9000, false, 'perHour', 800);
-- السبت 14:00–15:30؛ 2026-11-14 يوم سبت.
insert into group_slots (id, created_at, updated_at, group_id, weekday, start_minutes, end_minutes)
values ('st-sl', 1, 1, 'st-g', 6, 840, 930);
insert into sessions (id, created_at, updated_at, group_id, cycle_number, session_number, date,
                      start_minutes, end_minutes, status)
values ('st-se1', 1, 1, 'st-g', 1, 1, '2026-11-14', 840, 930, 'normal'),
       ('st-se2', 1, 1, 'st-g', 1, 2, '2026-11-21', 840, 930, 'normal');
insert into user_accounts (id, created_at, updated_at, email, role, entity_id, display_name,
                           must_change_password)
values ('st-acc-owner', 1, 1, 'st-owner@school.local', 'owner', null, 'المدير', false),
       ('st-acc-t', 1, 1, 'st-t@school.local', 'teacher', 'st-t', 'أستاذ الدورة', false);

-- المالك يسجّل وقت الحصة ويصحّحه.
select test.login('st-acc-owner');
select test.allowed(
  $$update sessions set actual_start_minutes = 850, actual_end_minutes = 970, updated_at = 10
    where id = 'st-se1'$$, 'المالك يسجّل وقت الحصة');
select test.sees(
  $$select 1 from sessions where id = 'st-se1' and actual_start_minutes = 850 and actual_end_minutes = 970$$,
  1, 'وقت الحصة محفوظ');
select test.logout();

-- الأستاذ: الوقت المسجَّل يبقى، والعملية نفسها لا تُرفض.
select test.login('st-acc-t');
select test.allowed(
  $$update sessions set actual_start_minutes = 600, actual_end_minutes = 1000, updated_at = 20
    where id = 'st-se1'$$, 'دفع الأستاذ لا يُرفض');
select test.sees(
  $$select 1 from sessions where id = 'st-se1' and actual_start_minutes = 850 and actual_end_minutes = 970
      and updated_at = 20$$,
  1, 'وقت الحصة تكتبه الإدارة وحدها');
select test.allowed(
  $$update sessions set actual_start_minutes = 600, actual_end_minutes = 1000, updated_at = 20
    where id = 'st-se2'$$, 'دفع الأستاذ لحصة بلا وقت لا يُرفض');
select test.sees(
  $$select 1 from sessions where id = 'st-se2' and actual_start_minutes is null and actual_end_minutes is null$$,
  1, 'حصة بلا وقت مسجَّل تبقى كما بُرمجت');

-- يغلق حصته كما يرسلها جهازه: الصف كاملاً «إضافة أو تحديث»، ونسخته أقدم من تسجيل الوقت.
select test.allowed(
  $$insert into sessions (id, created_at, updated_at, deleted_at, group_id, cycle_number, session_number, date,
      start_minutes, end_minutes, room_id, status, closed_at, actual_start_minutes, actual_end_minutes)
    values ('st-se1', 1, 30, null, 'st-g', 1, 1, '2026-11-14', 840, 930, null, 'normal', 30, null, null)
    on conflict (id) do update set
      updated_at = excluded.updated_at, deleted_at = excluded.deleted_at,
      group_id = excluded.group_id, cycle_number = excluded.cycle_number,
      session_number = excluded.session_number, date = excluded.date,
      start_minutes = excluded.start_minutes, end_minutes = excluded.end_minutes,
      room_id = excluded.room_id, status = excluded.status, closed_at = excluded.closed_at,
      actual_start_minutes = excluded.actual_start_minutes, actual_end_minutes = excluded.actual_end_minutes$$,
  'الأستاذ يغلق حصته');
select test.sees(
  $$select 1 from sessions where id = 'st-se1' and closed_at = 30
      and actual_start_minutes = 850 and actual_end_minutes = 970$$,
  1, 'الإغلاق يصل ووقت الحصة باقٍ');

-- تطبيق أقدم لا يعرف العمودين.
select test.allowed(
  $$insert into sessions (id, created_at, updated_at, deleted_at, group_id, cycle_number, session_number, date,
      start_minutes, end_minutes, room_id, status, closed_at)
    values ('st-se1', 1, 40, null, 'st-g', 1, 1, '2026-11-14', 840, 930, null, 'normal', 30)
    on conflict (id) do update set updated_at = excluded.updated_at, closed_at = excluded.closed_at$$,
  'تطبيق الأستاذ الأقدم يرسل حصته');
select test.sees(
  $$select 1 from sessions where id = 'st-se1' and updated_at = 40
      and actual_start_minutes = 850 and actual_end_minutes = 970$$,
  1, 'دفع التطبيق الأقدم يبقي وقت الحصة');

-- حصة ينشئها من جدوله تُحفظ بلا وقت مسجَّل.
select test.allowed(
  $$insert into sessions (id, created_at, updated_at, group_id, cycle_number, session_number, date,
      start_minutes, end_minutes, status, actual_start_minutes, actual_end_minutes)
    values ('st-se3', 1, 1, 'st-g', 1, 3, test.st_day(6), 840, 930, 'normal', 600, 1000)$$,
  'الأستاذ ينشئ حصة من جدوله');
select test.sees(
  $$select 1 from sessions where id = 'st-se3' and actual_start_minutes is null and actual_end_minutes is null$$,
  1, 'حصة الأستاذ الجديدة بلا وقت مسجَّل');
-- وحارس المواعيد كما كان.
select test.denied(
  $$update sessions set end_minutes = 1000, updated_at = 50 where id = 'st-se1'$$,
  'الأستاذ لا يغيّر موعد الحصة');
select test.logout();

-- المالك يعيدها إلى ما بُرمج.
select test.login('st-acc-owner');
select test.allowed(
  $$update sessions set actual_start_minutes = null, actual_end_minutes = null, updated_at = 60
    where id = 'st-se1'$$, 'المالك يعيد الحصة إلى وقتها المبرمج');
select test.sees(
  $$select 1 from sessions where id = 'st-se1' and actual_start_minutes is null and actual_end_minutes is null$$,
  1, 'رجعت كما بُرمجت');
select test.logout();

-- ---------------------------------------------------------------------------
-- حصة ينشئها الأستاذ: خانة فوجه بمدتها، في الأسبوعين الأخيرين إلى اليوم، مفتوحة
-- ---------------------------------------------------------------------------

-- فوج آخر للأستاذ نفسه له خانة كل يوم؛ وثالث أُرشف.
insert into groups (id, created_at, updated_at, number, subject_id, teacher_id, sessions_per_cycle,
                    current_cycle_number, monthly_price, is_review, pay_model, hourly_rate, archived_at)
values ('st-g2', 1, 1, 2, 'st-sub', 'st-t', 8, 1, 9000, false, 'perHour', 800, null),
       ('st-g3', 1, 1, 3, 'st-sub', 'st-t', 8, 1, 9000, false, 'perHour', 800, 5);
insert into group_slots (id, created_at, updated_at, group_id, weekday, start_minutes, end_minutes)
select g || '-sl' || d, 1, 1, g, d, 600, 690 from unnest(array['st-g2', 'st-g3']) g, generate_series(1, 7) d;
-- وخانة أُضيفت إلى جدوله اليوم.
insert into group_slots (id, created_at, updated_at, group_id, weekday, start_minutes, end_minutes)
select 'st-g2-new' || d, (extract(epoch from now()) * 1000)::bigint, 1, 'st-g2', d, 700, 760
  from generate_series(1, 7) d;

-- صف حصة كما يرسله جهاز: كاملاً، «إضافة أو تحديث».
create function test.st_push(p_id text, p_group text, p_day text, p_start int, p_end int, p_closed bigint,
                             p_from int default null, p_to int default null) returns text
language sql stable as $$
  select format(
    'insert into sessions (id, created_at, updated_at, deleted_at, group_id, cycle_number, session_number, date, '
    'start_minutes, end_minutes, room_id, status, closed_at, actual_start_minutes, actual_end_minutes) '
    'values (%L, 1, (extract(epoch from clock_timestamp()) * 1000)::bigint, null, %L, 1, 1, %L, %s, %s, null, '
    '''normal'', %L, %L, %L) '
    'on conflict (id) do update set updated_at = excluded.updated_at, deleted_at = excluded.deleted_at, '
    'group_id = excluded.group_id, cycle_number = excluded.cycle_number, session_number = excluded.session_number, '
    'date = excluded.date, start_minutes = excluded.start_minutes, end_minutes = excluded.end_minutes, '
    'room_id = excluded.room_id, status = excluded.status, closed_at = excluded.closed_at, '
    'actual_start_minutes = excluded.actual_start_minutes, actual_end_minutes = excluded.actual_end_minutes',
    p_id, p_group, p_day, p_start, p_end, p_closed, p_from, p_to)
$$;
grant execute on all functions in schema test to authenticated, anon;

select test.login('st-acc-t');
select test.denied(test.st_push('st-n1', 'st-g2', (test.st_today() - 1)::text, 600, 700, null),
  'مدة الحصة من خانتها');
select test.allowed(test.st_push('st-n2', 'st-g2', (test.st_today() - 14)::text, 600, 690, 50),
  'حصة قبل أسبوعين');
select test.sees($$select 1 from sessions where id = 'st-n2' and closed_at is null$$, 1, 'الحصة الجديدة مفتوحة');
select test.denied(test.st_push('st-n3', 'st-g2', (test.st_today() - 15)::text, 600, 690, null),
  'حصة أقدم من أسبوعين تضيفها الإدارة');
select test.denied(test.st_push('st-n4', 'st-g2', (test.st_today() + 1)::text, 600, 690, null),
  'حصة لم يحن يومها تضيفها الإدارة');
select test.denied(test.st_push('st-n5', 'st-g2', to_char(test.st_today() - 14, 'YYYYMMDD'), 600, 690, null),
  'تاريخ الحصة بصيغة التطبيق');
select test.denied(test.st_push('st-n6', 'st-g3', (test.st_today() - 1)::text, 600, 690, null),
  'لا حصة جديدة في فوج أُرشف');
select test.denied(test.st_push('st-n7', 'st-g2', (test.st_today() - 1)::text, 700, 760, null),
  'لا حصة قبل أن توجد خانتها');
select test.allowed(test.st_push('st-n8', 'st-g2', test.st_today()::text, 700, 760, null),
  'حصة اليوم من خانة أُضيفت اليوم');
-- وحصته المحفوظة يُعاد إرسالها ولو تغيّر الجدول بعدها أو مضى عليها أكثر من أسبوعين.
select test.logout();
update group_slots set deleted_at = 5 where id = 'st-sl';
select test.login('st-acc-t');
select test.allowed(test.st_push('st-se2', 'st-g', '2026-11-21', 840, 930, 60), 'يغلق حصة قديمة من جدوله السابق');
select test.logout();

-- يوم المدرسة لا يوم الخادم: مهما كانت ساعته، حصة اليوم تُغلق وحصة الغد لا.
insert into sessions (id, created_at, updated_at, group_id, cycle_number, session_number, date,
                      start_minutes, end_minutes, status)
values ('st-day0', 1, 1, 'st-g2', 1, 1, test.st_today()::text, 600, 690, 'normal'),
       ('st-day1', 1, 1, 'st-g2', 1, 2, (test.st_today() + 1)::text, 600, 690, 'normal');
do $$
declare
  zone text;
begin
  foreach zone in array array['Pacific/Kiritimati', 'Etc/GMT+12', 'UTC'] loop
    perform set_config('timezone', zone, true);
    update sessions set closed_at = null where id in ('st-day0', 'st-day1');
    delete from sessions where id in ('st-day2', 'st-n8');
    perform test.login('st-acc-t');
    perform test.allowed($q$update sessions set closed_at = 70, updated_at = 70 where id = 'st-day0'$q$,
      'الأستاذ يغلق حصة اليوم، ' || zone);
    perform test.allowed($q$update sessions set closed_at = 70, updated_at = 70 where id = 'st-day1'$q$,
      'دفع الأستاذ لحصة الغد لا يُرفض، ' || zone);
    perform test.sees($q$select 1 from sessions where id = 'st-day0' and closed_at = 70$q$, 1,
      'حصة اليوم أُغلقت، ' || zone);
    perform test.sees($q$select 1 from sessions where id = 'st-day1' and closed_at is null$q$, 1,
      'حصة الغد مفتوحة، ' || zone);
    perform test.denied(test.st_push('st-day2', 'st-g2', (test.st_today() + 1)::text, 700, 760, null),
      'لا حصة ليوم غد، ' || zone);
    perform test.allowed(test.st_push('st-day2', 'st-g2', (test.st_today())::text, 700, 760, null),
      'حصة اليوم، ' || zone);
    perform test.logout();
  end loop;
  perform set_config('timezone', 'UTC', true);
end
$$;

-- ---------------------------------------------------------------------------
-- الوقت الفعلي لمن له تعديل الأفواج
-- ---------------------------------------------------------------------------

insert into workers (id, created_at, updated_at, name, phone, email, qr_code, expected_start_minutes,
                     expected_end_minutes, full_day_wage, half_day_wage, weekly_schedule, permissions)
values ('st-w', 1, 1, 'عامل الحضور', '0660300001', 'st-w@school.local', 'W-HOURS00001', 0, 0, 0, 0, '{}',
        '{"attendance":["view","add","edit"],"scanner":["use"]}'),
       ('st-w2', 1, 1, 'عامل الأفواج', '0660300002', 'st-w2@school.local', 'W-HOURS00002', 0, 0, 0, 0, '{}',
        '{"groups":["view","add","edit"]}');
insert into user_accounts (id, created_at, updated_at, email, role, entity_id, display_name,
                           must_change_password)
values ('st-acc-w', 1, 1, 'st-w@school.local', 'worker', 'st-w', 'عامل الحضور', false),
       ('st-acc-w2', 1, 1, 'st-w2@school.local', 'worker', 'st-w2', 'عامل الأفواج', false);
insert into sessions (id, created_at, updated_at, group_id, cycle_number, session_number, date, start_minutes,
                      end_minutes, status, actual_start_minutes, actual_end_minutes)
values ('st-a1', 1, 1, 'st-g', 1, 1, '2026-11-07', 840, 930, 'normal', 850, 970);
select test.login('st-acc-w');
select test.allowed(
  $$update sessions set actual_start_minutes = 0, actual_end_minutes = 1400, updated_at = 5 where id = 'st-a1'$$,
  'دفع عامل الحضور لا يُرفض');
select test.sees($$select 1 from sessions where id = 'st-a1' and actual_start_minutes = 850
    and actual_end_minutes = 970 and updated_at = 5$$, 1, 'وقت الحصة لمن يعدّل الأفواج');
select test.allowed(test.st_push('st-a1', 'st-g', '2026-11-07', 840, 930, 80), 'عامل الحضور يغلق الحصة');
select test.sees($$select 1 from sessions where id = 'st-a1' and closed_at = 80 and actual_start_minutes = 850
    and actual_end_minutes = 970$$, 1, 'إغلاقها من جهازه يبقي وقتها');
select test.allowed(test.st_push('st-a2', 'st-g', '2026-11-28', 840, 930, null, 0, 1400), 'عامل الحضور يضيف حصة');
select test.sees($$select 1 from sessions where id = 'st-a2' and actual_start_minutes is null
    and actual_end_minutes is null$$, 1, 'وحصته بلا وقت مسجَّل');
select test.logout();
select test.login('st-acc-w2');
select test.allowed(test.st_push('st-a2', 'st-g', '2026-11-28', 840, 930, null, 845, 935), 'عامل الأفواج يسجّل الوقت');
select test.sees($$select 1 from sessions where id = 'st-a2' and actual_start_minutes = 845
    and actual_end_minutes = 935$$, 1, 'وقته محفوظ');
select test.allowed(test.st_push('st-a3', 'st-g', '2026-12-05', 840, 930, 90, 850, 940), 'حصة نُقلت بوقتها');
select test.sees($$select 1 from sessions where id = 'st-a3' and actual_start_minutes = 850$$, 1,
  'والحصة المنقولة تحتفظ به');
select test.logout();
-- حصة حُذفت ثم عادت في برنامج جديد من جهاز لا يعدّل الأفواج: بلا وقت حياتها السابقة.
update sessions set deleted_at = 95 where id = 'st-a3';
select test.login('st-acc-w');
select test.allowed(test.st_push('st-a3', 'st-g', '2026-12-05', 840, 930, null), 'الحصة تعود إلى البرنامج');
select test.sees($$select 1 from sessions where id = 'st-a3' and deleted_at is null and closed_at is null
    and actual_start_minutes is null and actual_end_minutes is null$$, 1, 'حصة عادت بلا وقت');
select test.logout();

-- ---------------------------------------------------------------------------
-- جهاز إدارة كان دون اتصال يغلق حصة سُجّل وقتها على جهاز آخر
-- ---------------------------------------------------------------------------

-- يعيد الحصة إلى حالها: سُجّل وقتها وأُغلقت عند [p_closed].
create function test.st_reset(p_closed bigint, p_deleted bigint default null) returns void
language sql security definer as $$
  update sessions set closed_at = p_closed, deleted_at = p_deleted, actual_start_minutes = 850,
         actual_end_minutes = 970 where id = 'st-a1'
$$;
create function test.st_times(p_from int, p_to int, p_closed bigint, label text) returns void
language sql as $$
  select test.sees(format('select 1 from sessions where id = ''st-a1'' and actual_start_minutes is not distinct from %L '
    'and actual_end_minutes is not distinct from %L and closed_at is not distinct from %L and deleted_at is null',
    p_from, p_to, p_closed), 1, label)
$$;
grant execute on all functions in schema test to authenticated, anon;

select test.login('st-acc-owner');
select test.st_reset(100);
select test.allowed(test.st_push('st-a1', 'st-g', '2026-11-07', 840, 930, 200), 'جهاز آخر يغلق الحصة من جديد');
select test.st_times(850, 970, 200, 'إغلاق ثانٍ لا يمحو وقت الحصة');
select test.st_reset(null);
select test.allowed(test.st_push('st-a1', 'st-g', '2026-11-07', 840, 930, 200), 'جهاز آخر يغلق حصة مفتوحة');
select test.st_times(850, 970, 200, 'الإغلاق لا يمحو وقتاً سُجّل قبله');
select test.st_reset(100);
select test.allowed(test.st_push('st-a1', 'st-g', '2026-11-07', 840, 930, 200, 845, 935), 'إغلاق بوقت آخر');
select test.st_times(845, 935, 200, 'وقت يرسله من يعدّل الأفواج يُحفظ');
select test.st_reset(100);
select test.allowed(test.st_push('st-a1', 'st-g', '2026-11-07', 840, 930, 100), 'المالك يعيد الحصة إلى ما بُرمج');
select test.st_times(null, null, 100, 'المحو المقصود يعمل');
select test.st_reset(100);
select test.allowed(test.st_push('st-a1', 'st-g', '2026-11-07', 840, 930, null), 'حصة تعود مفتوحة');
select test.st_times(null, null, null, 'حصة عادت مفتوحة بلا وقت');
select test.st_reset(100, 110);
select test.allowed(test.st_push('st-a1', 'st-g', '2026-11-07', 840, 930, 200), 'حصة محذوفة تعود بموعدها الجديد');
select test.st_times(null, null, 200, 'حصة عادت بعد حذفها تأخذ ما أُرسل');
select test.logout();

rollback;
