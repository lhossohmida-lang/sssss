-- أقسام المدرسة الخاصة (0021). بيانات خاصة بهذا الملف: لا يعتمد على ما أبقته الملفات السابقة.

insert into levels (id, created_at, updated_at, name, stage, sort_order)
values ('k-lv', 1, 1, 'السنة الأولى متوسط', 'middle', 1);
insert into subjects (id, created_at, updated_at, name, monthly_price)
values ('k-sub', 1, 1, 'رياضيات القسم', 0);
insert into teachers (id, created_at, updated_at, name, phone, email, rate_per_student, qr_code)
values ('k-t1', 1, 1, 'أستاذ القسم', '0770100001', 'k-t1@school.local', 0, 'T-KCLASS0001'),
       ('k-t2', 1, 1, 'أستاذ آخر', '0770100002', 'k-t2@school.local', 0, 'T-KCLASS0002');
insert into workers (id, created_at, updated_at, name, phone, email, qr_code,
                     expected_start_minutes, expected_end_minutes,
                     full_day_wage, half_day_wage, weekly_schedule, permissions)
values ('k-w1', 1, 1, 'عامل الأقسام', '0660100001', 'k-w1@school.local', 'W-KCLASS0001',
        480, 1020, 0, 0, '{}', '{"classes": ["view", "add", "edit"]}'),
       ('k-w2', 1, 1, 'عامل الأفواج', '0660100002', 'k-w2@school.local', 'W-KCLASS0002',
        480, 1020, 0, 0, '{}', '{"groups": ["view"]}');
insert into parents (id, created_at, updated_at, phone, email, name)
values ('k-p1', 1, 1, '0550100001', 'k-p1@school.local', 'وليّ القسم'),
       ('k-p2', 1, 1, '0550100002', 'k-p2@school.local', 'وليّ غريب');
insert into students (id, created_at, updated_at, first_name, last_name, parent_phone,
                      uses_transport, transport_price, qr_code, parent_account_id, single_use)
values ('k-s1', 1, 1, 'تلميذ', 'القسم', '0550100001', false, 0, 'S-KCLASS0001', 'k-p1', false),
       ('k-s2', 1, 1, 'تلميذ', 'غريب', '0550100002', false, 0, 'S-KCLASS0002', 'k-p2', false);
insert into user_accounts (id, created_at, updated_at, email, role, entity_id, display_name,
                           must_change_password)
values ('k-acc-w1', 1, 1, 'k-w1@school.local', 'worker', 'k-w1', 'عامل الأقسام', false),
       ('k-acc-w2', 1, 1, 'k-w2@school.local', 'worker', 'k-w2', 'عامل الأفواج', false),
       ('k-acc-t1', 1, 1, 'k-t1@school.local', 'teacher', 'k-t1', 'أستاذ القسم', false),
       ('k-acc-t2', 1, 1, 'k-t2@school.local', 'teacher', 'k-t2', 'أستاذ آخر', false),
       ('k-acc-p1', 1, 1, 'k-p1@school.local', 'parent', 'k-p1', 'وليّ القسم', false),
       ('k-acc-p2', 1, 1, 'k-p2@school.local', 'parent', 'k-p2', 'وليّ غريب', false);

-- عامل بصلاحية الأقسام ينشئ القسم وبرنامجه وتلاميذه.
select test.login('k-acc-w1');
select test.allowed(
  $$insert into school_classes (id, created_at, updated_at, level_id, name, room_id, sort_order,
      archived_at, monthly_fee, fee_schedule, registration_fee, academic_year)
    values ('k-c1', 1, 1, 'k-lv', '1م1', null, 0, null, 8000, 'monthly', null, '2026-2027')$$,
  'عامل الأقسام ينشئ قسماً');
-- الأحد 7، 08:00 إلى 09:00.
select test.allowed(
  $$insert into class_periods (id, created_at, updated_at, class_id, weekday, start_minutes,
      end_minutes, subject_id, teacher_id, room_id)
    values ('k-per', 1, 1, 'k-c1', 7, 480, 540, 'k-sub', 'k-t1', null)$$,
  'عامل الأقسام يضيف حصة إلى البرنامج');
select test.allowed(
  $$insert into class_students (id, created_at, updated_at, class_id, student_id, joined_at, left_at)
    values ('k-cs1', 1, 1, 'k-c1', 'k-s1', 1, null)$$,
  'عامل الأقسام يسجّل تلميذاً في القسم');
select test.allowed(
  $$insert into class_fee_periods (id, created_at, updated_at, class_id, student_id, from_date,
      to_date, amount, note, discount_type, discount_value, due_amount)
    values ('k-fee', 1, 1, 'k-c1', 'k-s1', '2026-12-01', '2026-12-31', 8000, '', 'none', 0, 8000)$$,
  'عامل الأقسام يضيف فترة رسوم');
select test.allowed(
  $$insert into class_fee_payments (id, created_at, updated_at, fee_id, student_id, amount,
      receipt_number, paid_at, paid_by, note)
    values ('k-pay', 1, 1, 'k-fee', 'k-s1', 8000, 'A-C00001', 1, 'k-acc-w1', '')$$,
  'عامل الأقسام يقبض رسوماً');
select test.denied(
  $$insert into teacher_pay_rules (id, created_at, updated_at, teacher_id, class_id, subject_id,
      model, rate, count_basis, tiers_json, percent, base_amount, absence_deduction,
      late_deduction_per_minute, min_per_session, max_per_session, weight_by_hours, valid_from,
      valid_to, note)
    values ('k-rule-x', 1, 1, 'k-t1', 'k-c1', null, 'per_session', 1500, 'present', null, null, 0,
      0, 0, null, null, true, '2026-09-01', null, '')$$,
  'عامل الأقسام بلا صلاحية الخلاص لا يضع أجر أستاذ');
select test.logout();

-- عامل الأفواج وحدها لا يرى الأقسام.
select test.login('k-acc-w2');
select test.sees('select 1 from school_classes', 0, 'عامل الأفواج لا يرى الأقسام');
select test.sees('select 1 from class_fee_payments', 0, 'عامل الأفواج لا يرى رسوم الأقسام');
select test.logout();

-- أجر الأستاذ يضعه المدير (بصلاحيات مالك القاعدة هنا).
insert into teacher_pay_rules (id, created_at, updated_at, teacher_id, class_id, subject_id,
    model, rate, count_basis, tiers_json, percent, base_amount, absence_deduction,
    late_deduction_per_minute, min_per_session, max_per_session, weight_by_hours, valid_from,
    valid_to, note)
values ('k-rule', 1, 1, 'k-t1', 'k-c1', null, 'per_session', 1500, 'present', null, null, 0, 0, 0,
        null, null, true, '2026-09-01', null, ''),
       ('k-rule2', 1, 1, 'k-t2', null, null, 'per_session', 1000, 'present', null, null, 0, 0, 0,
        null, null, true, '2026-09-01', null, '');

-- أستاذ القسم يرى قسمه، ويسجّل حصته في موعد البرنامج وحضور تلاميذه، ولا يغيّر الموعد.
select test.login('k-acc-t1');
select test.sees('select 1 from school_classes', 1, 'أستاذ القسم يرى قسمه');
select test.sees('select 1 from class_periods', 1, 'أستاذ القسم يرى البرنامج');
select test.sees('select 1 from class_students', 1, 'أستاذ القسم يرى تلاميذ القسم');
select test.sees('select 1 from class_fee_payments', 0, 'الأستاذ لا يرى رسوم التلاميذ');
select test.sees('select 1 from teacher_pay_rules', 1, 'الأستاذ يرى قاعدة أجره وحده');
select test.denied(
  $$insert into class_sessions (id, created_at, updated_at, period_id, class_id, date,
      start_minutes, end_minutes, subject_id, teacher_id, status, teacher_status,
      teacher_late_minutes, substitute_teacher_id, held_at, closed_at)
    values ('k-ses-x', 1, 1, 'k-per', 'k-c1', '2026-12-14', 480, 540, 'k-sub', 'k-t1', 'normal',
      'scheduled', 0, null, null, null)$$,
  'الأستاذ لا ينشئ حصة في غير يومها');
select test.allowed(
  $$insert into class_sessions (id, created_at, updated_at, period_id, class_id, date,
      start_minutes, end_minutes, subject_id, teacher_id, status, teacher_status,
      teacher_late_minutes, substitute_teacher_id, held_at, closed_at)
    values ('k-ses', 1, 1, 'k-per', 'k-c1', to_char((now() at time zone 'Africa/Algiers')::date - extract(isodow from now() at time zone 'Africa/Algiers')::int % 7, 'YYYY-MM-DD'), 480, 540, 'k-sub', 'k-t1', 'normal',
      'scheduled', 0, null, null, null)$$,
  'الأستاذ ينشئ حصة القسم في موعد البرنامج');
select test.allowed(
  $$update class_sessions set teacher_status = 'present', held_at = 5, updated_at = 5
     where id = 'k-ses'$$,
  'الأستاذ يسجّل انعقاد الحصة');
select test.denied(
  $$update class_sessions set start_minutes = 500, updated_at = 6 where id = 'k-ses'$$,
  'الأستاذ لا يغيّر موعد الحصة');
select test.allowed(
  $$insert into class_attendance (id, created_at, updated_at, session_id, student_id, status,
      method, marked_by, late_minutes)
    values ('k-att', 1, 1, 'k-ses', 'k-s1', 'present', 'manual', 'k-acc-t1', 0)$$,
  'الأستاذ يسجّل حضور تلميذ القسم');
select test.allowed(
  $$insert into student_notes (id, created_at, updated_at, student_id, teacher_id, group_id,
      class_id, kind, body, read_at, hidden_at)
    values ('k-note', (extract(epoch from now()) * 1000)::bigint, (extract(epoch from now()) * 1000)::bigint, 'k-s1', 'k-t1', null, 'k-c1', 'praise',
      'مشاركة ممتازة', null, null)$$,
  'الأستاذ يكتب ملاحظة عن تلميذ قسمه');
select test.denied(
  $$insert into student_notes (id, created_at, updated_at, student_id, teacher_id, group_id,
      class_id, kind, body, read_at, hidden_at)
    values ('k-note-old', 1, 1, 'k-s1', 'k-t1', null, 'k-c1', 'other', 'تاريخ قديم', null, null)$$,
  'الأستاذ لا يُرجِع تاريخ الملاحظة للتحايل على الحد');
select test.sees('select 1 from notifications', 0, 'الأستاذ لا يرى إشعار الوليّ');
select test.denied(
  $$update student_notes set hidden_at = null, read_at = 3, updated_at = (extract(epoch from now()) * 1000)::bigint
     where id = 'k-note'$$,
  'الأستاذ لا يعلّم ملاحظته مقروءة');
select test.denied(
  $$insert into student_notes (id, created_at, updated_at, student_id, teacher_id, group_id,
      class_id, kind, body, read_at, hidden_at)
    values ('k-note-x', 1, 1, 'k-s2', 'k-t1', null, null, 'other', 'ليس تلميذي', null, null)$$,
  'الأستاذ لا يكتب عن تلميذ لا يدرّسه');
select test.logout();

-- أستاذ آخر لا يرى القسم ولا يسجّل فيه.
select test.login('k-acc-t2');
select test.sees('select 1 from school_classes', 0, 'أستاذ آخر لا يرى القسم');
select test.sees('select 1 from class_attendance', 0, 'أستاذ آخر لا يرى الحضور');
select test.sees('select 1 from teacher_pay_rules', 1, 'أستاذ آخر يرى قاعدته وحدها');
select test.sees('select 1 from student_notes', 0, 'أستاذ آخر لا يرى ملاحظات غيره');
select test.denied(
  $$insert into class_attendance (id, created_at, updated_at, session_id, student_id, status,
      method, marked_by, late_minutes)
    values ('k-att-x', 1, 1, 'k-ses', 'k-s1', 'absent', 'manual', 'k-acc-t2', 0)$$,
  'أستاذ آخر لا يسجّل حضور القسم');
select test.logout();

-- وليّ تلميذ القسم يرى القسم وبرنامجه وأستاذه ورسوم ابنه وحضوره وملاحظته، ويعلّمها مقروءة فقط.
select test.login('k-acc-p1');
select test.sees('select 1 from school_classes', 1, 'الوليّ يرى قسم ابنه');
select test.sees('select 1 from class_periods', 1, 'الوليّ يرى برنامج القسم');
select test.sees('select 1 from class_sessions', 1, 'الوليّ يرى حصص القسم');
select test.sees('select 1 from class_attendance', 1, 'الوليّ يرى حضور ابنه');
select test.sees('select 1 from class_fee_periods', 1, 'الوليّ يرى رسوم ابنه');
select test.sees('select 1 from class_fee_payments', 1, 'الوليّ يرى إيصال ابنه');
select test.sees($$select 1 from teacher_cards where id = 'k-t1'$$, 1, 'الوليّ يرى بطاقة أستاذ القسم');
select test.sees('select 1 from teacher_pay_rules', 0, 'الوليّ لا يرى أجور الأساتذة');
select test.sees('select 1 from student_notes', 1, 'الوليّ يرى ملاحظة ابنه');
select test.sees(
  $$select 1 from notifications where kind = 'teacher_note' and entity_id = 'k-note'$$, 1,
  'الملاحظة تصل الوليّ إشعاراً');
select test.allowed(
  $$update student_notes set read_at = 9, updated_at = (extract(epoch from now()) * 1000)::bigint + 1000 where id = 'k-note'$$,
  'الوليّ يعلّم الملاحظة مقروءة');
select test.denied(
  $$update student_notes set body = 'تغيير', updated_at = (extract(epoch from now()) * 1000)::bigint + 2000 where id = 'k-note'$$,
  'الوليّ لا يغيّر نص الملاحظة');
select test.denied(
  $$update class_attendance set status = 'present', updated_at = 10 where id = 'k-att'$$,
  'الوليّ لا يغيّر الحضور');
select test.logout();

-- وليّ غريب لا يرى شيئاً من القسم.
select test.login('k-acc-p2');
select test.sees('select 1 from school_classes', 0, 'الوليّ الغريب لا يرى القسم');
select test.sees('select 1 from class_attendance', 0, 'الوليّ الغريب لا يرى الحضور');
select test.sees('select 1 from student_notes', 0, 'الوليّ الغريب لا يرى الملاحظات');
select test.sees('select 1 from notifications', 0, 'الوليّ الغريب لا يصله إشعار الملاحظة');
select test.sees($$select 1 from teacher_cards where id = 'k-t1'$$, 0, 'الوليّ الغريب لا يرى الأستاذ');
select test.logout();

-- الإدارة تُخفي الملاحظة فتختفي عن الوليّ.
update student_notes set hidden_at = 20, updated_at = (extract(epoch from now()) * 1000)::bigint + 3000 where id = 'k-note';
select test.login('k-acc-p1');
select test.sees('select 1 from student_notes', 0, 'الملاحظة المخفية لا تصل الوليّ');
select test.logout();

-- الحد اليومي: 25 ملاحظة للأستاذ في اليوم.
select test.login('k-acc-t1');
do $$
begin
  for i in 2..25 loop
    insert into student_notes (id, created_at, updated_at, student_id, teacher_id, group_id,
        class_id, kind, body, read_at, hidden_at)
    values ('k-note-' || i, (extract(epoch from now()) * 1000)::bigint, (extract(epoch from now()) * 1000)::bigint, 'k-s1', 'k-t1', null, 'k-c1', 'study',
        'ملاحظة ' || i, null, null);
  end loop;
end
$$;
select test.denied(
  $$insert into student_notes (id, created_at, updated_at, student_id, teacher_id, group_id,
      class_id, kind, body, read_at, hidden_at)
    values ('k-note-26', (extract(epoch from now()) * 1000)::bigint, (extract(epoch from now()) * 1000)::bigint, 'k-s1', 'k-t1', null, 'k-c1', 'study',
      'الملاحظة 26', null, null)$$,
  'الملاحظة 26 في اليوم تُرفض');
select test.logout();

-- الإيصال فريد.
do $$
begin
  begin
    insert into class_fee_payments (id, created_at, updated_at, fee_id, student_id, amount,
        receipt_number, paid_at, paid_by, note)
    values ('k-pay2', 1, 1, 'k-fee', 'k-s1', 100, 'A-C00001', 1, 'x', '');
    raise exception 'قُبل إيصال مكرر';
  exception when unique_violation then null;
  end;
end
$$;
