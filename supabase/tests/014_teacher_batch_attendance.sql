-- دخول التلاميذ دفعة واحدة من هاتف الأستاذ: ما يرسله جهازه (120 سجلاً في طلب واحد) يقبله الخادم كله.
-- بيانات خاصة بهذا الملف تُلغى في آخره.
begin;

create function test.tb_now() returns bigint
language sql volatile as $$ select (extract(epoch from clock_timestamp()) * 1000)::bigint $$;
grant execute on all functions in schema test to authenticated, anon;

insert into subjects (id, created_at, updated_at, name, monthly_price)
values ('tb-sub', 1, 1, 'مادة الدفعة', 2000);
insert into teachers (id, created_at, updated_at, name, phone, email, rate_per_student, qr_code)
values ('tb-t', 1, 1, 'أستاذ الدفعة', '0770400001', 'tb-t@school.local', 1000, 'T-BATCH00001');
insert into groups (id, created_at, updated_at, number, subject_id, teacher_id, sessions_per_cycle,
                    current_cycle_number, monthly_price, rate_per_student)
values ('tb-g', 1, 1, 1, 'tb-sub', 'tb-t', 8, 1, 2000, 1000);
-- حصة اليوم (يوم المدرسة في الجزائر) وحصة الغد.
insert into sessions (id, created_at, updated_at, group_id, cycle_number, session_number, date,
                      start_minutes, end_minutes, status)
values ('tb-today', 1, 1, 'tb-g', 1, 1, (now() at time zone 'Africa/Algiers')::date::text, 600, 690, 'normal'),
       ('tb-next', 1, 1, 'tb-g', 1, 2, ((now() at time zone 'Africa/Algiers')::date + 1)::text, 600, 690, 'normal');
insert into students (id, created_at, updated_at, first_name, last_name, parent_phone, uses_transport,
                      transport_price, qr_code)
select 'tb-s' || i, 1, 1, 'تلميذ', i::text, '0550400000', false, 0, 'S-BATCH' || lpad(i::text, 5, '0')
  from generate_series(1, 121) i;
insert into group_students (id, created_at, updated_at, group_id, student_id, joined_at, joined_at_cycle_number,
                            joined_at_session_number, monthly_price, discount_type, discount_value)
select 'tb-gs' || i, 1, 1, 'tb-g', 'tb-s' || i, 1, 1, 1, 2000, 'none', 0 from generate_series(1, 119) i;
-- 120 ضيف على حصة اليوم، و121 ليس من الفوج ولا ضيفاً.
insert into session_guests (id, created_at, updated_at, session_id, student_id, price, teacher_amount)
values ('tb-guest', 1, 1, 'tb-today', 'tb-s120', 500, 300);
insert into user_accounts (id, created_at, updated_at, email, role, entity_id, display_name, must_change_password)
values ('tb-acc-t', 1, 1, 'tb-t@school.local', 'teacher', 'tb-t', 'أستاذ الدفعة', false);
-- سُجّل من قبل: عشرة غائبون، وواحد برخصة من الإدارة.
insert into attendance (id, created_at, updated_at, session_id, student_id, status, method)
select 'tb-a' || i, 1, 1, 'tb-today', 'tb-s' || i, 'absent', 'manual' from generate_series(1, 10) i;
insert into attendance (id, created_at, updated_at, session_id, student_id, status, method)
values ('tb-a11', 1, 1, 'tb-today', 'tb-s11', 'excused', 'manual');

-- دفعة كما يرسلها الجهاز: الصفوف كاملة، «إضافة أو تحديث». [p_skip] من لا يرسله الجهاز (برخصة من الإدارة).
create function test.tb_push(p_session text, p_from int, p_to int, p_status text, p_method text, p_scanned bigint,
                             p_deleted bigint default null, p_skip int default null) returns text
language sql volatile as $$
  select format(
    'insert into attendance (id, created_at, updated_at, deleted_at, session_id, student_id, status, scanned_at, '
    'method, attended_group_id) '
    'select %L || i, 1, test.tb_now(), %L::bigint, %L, ''tb-s'' || i, %L, %L::bigint, %L, null '
    'from generate_series(%s, %s) i where i is distinct from %L::int '
    'on conflict (id) do update set created_at = excluded.created_at, updated_at = excluded.updated_at, '
    'deleted_at = excluded.deleted_at, session_id = excluded.session_id, student_id = excluded.student_id, '
    'status = excluded.status, scanned_at = excluded.scanned_at, method = excluded.method, '
    'attended_group_id = excluded.attended_group_id',
    case p_session when 'tb-today' then 'tb-a' else 'tb-b' end, p_deleted, p_session, p_status, p_scanned,
    p_method, p_from, p_to, p_skip)
$$;
grant execute on all functions in schema test to authenticated, anon;

select test.login('tb-acc-t');
-- 1 إلى 120 عدا من رُخّص له: 119 سجلاً، فيها عشرة كانوا غائبين وضيف.
select test.allowed(test.tb_push('tb-today', 1, 120, 'present', 'manual', 1794650820000, null, 11),
  'الأستاذ يسجّل دخول الفوج دفعة واحدة');
select test.sees(
  $$select 1 from attendance where session_id = 'tb-today' and status = 'present' and scanned_at = 1794650820000$$,
  119, 'كلهم حاضرون بوقت دخولهم');
select test.sees(
  $$select 1 from attendance where id = 'tb-a11' and status = 'excused' and scanned_at is null$$,
  1, 'من رخّصت له الإدارة يبقى مرخَّصاً');
-- سطور السجل التي ترافقها.
select test.allowed(
  $$insert into audit_log (id, user_id, user_name, action, entity, entity_id, "before", "after", created_at, updated_at)
    select 'tb-l' || i, 'tb-acc-t', 'أستاذ الدفعة', 'create', 'attendance', 'tb-a' || i, null, '{}',
           test.tb_now(), test.tb_now()
      from generate_series(1, 120) i
    on conflict (id) do nothing$$, 'سجل العمليات للدفعة');

-- تصحيح دفعة: غائبون، ثم بطاقاتهم بالمسح.
select test.allowed(test.tb_push('tb-today', 20, 90, 'absent', 'manual', null), 'الأستاذ يسجّل دفعة غائبين');
select test.sees(
  $$select 1 from attendance where session_id = 'tb-today' and status = 'absent' and scanned_at is null$$,
  71, 'الغائبون بلا وقت دخول');
select test.allowed(test.tb_push('tb-today', 20, 90, 'present', 'qr', 1794650880000), 'ثم يمسح بطاقاتهم');
select test.sees(
  $$select 1 from attendance where session_id = 'tb-today' and method = 'qr' and scanned_at = 1794650880000$$,
  71, 'المسح من هاتف الأستاذ يُحفظ');

-- التراجع عن الدفعة يُرسل حذفاً ناعماً، ثم تُسجَّل من جديد.
select test.allowed(test.tb_push('tb-today', 20, 120, 'present', 'manual', 1794650820000, 1794650900000),
  'التراجع عن الدفعة يصل');
select test.sees(
  $$select 1 from attendance where session_id = 'tb-today' and deleted_at is null$$, 19, 'عادت بلا تسجيل');
select test.allowed(test.tb_push('tb-today', 20, 120, 'present', 'manual', null), 'ثم تُسجَّل من جديد بلا وقت');
select test.sees(
  $$select 1 from attendance where session_id = 'tb-today' and deleted_at is null$$, 120, 'رجعت كلها');

-- ما لا يرسله التطبيق يبقى مرفوضاً في دفعة كما في سجل واحد.
select test.denied(test.tb_push('tb-today', 1, 121, 'present', 'manual', null, null, 11),
  'تلميذ ليس من الحصة في الدفعة');
select test.denied(test.tb_push('tb-next', 1, 60, 'present', 'manual', null), 'دفعة قبل يوم الحصة');
select test.denied(test.tb_push('tb-next', 1, 60, 'excused', 'manual', null), 'دفعة برخصة من الأستاذ');
select test.logout();

rollback;
