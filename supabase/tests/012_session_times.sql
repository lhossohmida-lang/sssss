-- وقت الحصة الفعلي (0025): تكتبه الإدارة وحدها، ودفع الأستاذ لحصته ينجح ويبقيه كما هو.
-- بيانات خاصة بهذا الملف تُلغى في آخره.
begin;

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
    values ('st-se3', 1, 1, 'st-g', 1, 3, '2026-11-28', 840, 930, 'normal', 600, 1000)$$,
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

rollback;
