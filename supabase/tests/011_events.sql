-- الفعاليات (0022). بيانات خاصة بهذا الملف: لا يعتمد على ما أبقته الملفات السابقة إلا حساب المالك.

create or replace function test.expect_text(actual text, expected text, label text)
returns void language plpgsql as $$
begin
  if actual is distinct from expected then
    raise exception '[%] النتيجة % والمتوقع %', label, actual, expected;
  end if;
end
$$;
grant execute on all functions in schema test to authenticated, anon;

insert into levels (id, created_at, updated_at, name, stage, sort_order)
values ('e-lv1', 1, 1, 'السنة الأولى ثانوي', 'secondary', 1),
       ('e-lv2', 1, 1, 'السنة الثانية ثانوي', 'secondary', 2);
insert into teachers (id, created_at, updated_at, name, phone, email, rate_per_student, qr_code)
values ('e-t1', 1, 1, 'أستاذ الفعاليات', '0770200001', 'e-t1@school.local', 0, 'T-EVENT00001');
insert into workers (id, created_at, updated_at, name, phone, email, qr_code,
                     expected_start_minutes, expected_end_minutes,
                     full_day_wage, half_day_wage, weekly_schedule, permissions)
values ('e-w1', 1, 1, 'عامل الفعاليات', '0660200001', 'e-w1@school.local', 'W-EVENT00001',
        480, 1020, 0, 0, '{}', '{"events": ["view", "add", "edit"]}'),
       ('e-w2', 1, 1, 'عامل الأفواج', '0660200002', 'e-w2@school.local', 'W-EVENT00002',
        480, 1020, 0, 0, '{}', '{"groups": ["view", "add", "edit"]}'),
       ('e-w3', 1, 1, 'عامل بلا صلاحيات', '0660200003', 'e-w3@school.local', 'W-EVENT00003',
        480, 1020, 0, 0, '{}', '{}');
insert into parents (id, created_at, updated_at, phone, email, name)
values ('e-p1', 1, 1, '0550200001', 'e-p1@school.local', 'وليّ أول'),
       ('e-p2', 1, 1, '0550200002', 'e-p2@school.local', 'وليّ ثانٍ'),
       ('e-p3', 1, 1, '0550200003', 'e-p3@school.local', 'أمّ التلميذ الأول');
insert into students (id, created_at, updated_at, first_name, last_name, parent_phone, level_id,
                      uses_transport, transport_price, qr_code, parent_account_id, single_use)
values ('e-s1', 1, 1, 'تلميذ', 'أول', '0550200001', 'e-lv1', false, 0, 'S-EVENT00001', 'e-p1', false),
       ('e-s2', 1, 1, 'تلميذ', 'ثانٍ', '0550200002', 'e-lv2', false, 0, 'S-EVENT00002', 'e-p2', false),
       ('e-s3', 1, 1, 'تلميذ', 'ثالث', '0550200009', 'e-lv1', false, 0, 'S-EVENT00003', null, false);
-- الأمّ مربوطة بالتلميذ الأول (وليّ ثانٍ للابن نفسه).
insert into guardian_students (id, created_at, updated_at, guardian_id, student_id)
values ('e-gs', 1, 1, 'e-p3', 'e-s1');
insert into user_accounts (id, created_at, updated_at, email, role, entity_id, display_name,
                           must_change_password)
values ('e-acc-w1', 1, 1, 'e-w1@school.local', 'worker', 'e-w1', 'عامل الفعاليات', false),
       ('e-acc-w2', 1, 1, 'e-w2@school.local', 'worker', 'e-w2', 'عامل الأفواج', false),
       ('e-acc-w3', 1, 1, 'e-w3@school.local', 'worker', 'e-w3', 'عامل بلا صلاحيات', false),
       ('e-acc-t1', 1, 1, 'e-t1@school.local', 'teacher', 'e-t1', 'أستاذ الفعاليات', false),
       ('e-acc-p1', 1, 1, 'e-p1@school.local', 'parent', 'e-p1', 'وليّ أول', false),
       ('e-acc-p2', 1, 1, 'e-p2@school.local', 'parent', 'e-p2', 'وليّ ثانٍ', false),
       ('e-acc-p3', 1, 1, 'e-p3@school.local', 'parent', 'e-p3', 'أمّ التلميذ الأول', false);

-- عامل الفعاليات ينشئ الفعاليات ويضيف مشاركاً ويقبض ويسجّل مصروفاً.
select test.login('e-acc-w1');
select test.allowed(
  $$insert into school_events (id, created_at, updated_at, title, description, image, start_date,
      end_date, start_minutes, location, fee, capacity, hold_hours, registration_deadline,
      level_ids, published, status, created_by)
    values
      ('e-ev1', 1, 1, 'رحلة إلى تيمقاد', '', null, to_char(current_date + 30, 'YYYY-MM-DD'), null,
       480, 'باتنة', 2000, 2, 24, null, null, true, 'open', 'e-acc-w1'),
      ('e-ev2', 1, 1, 'مسودة', '', null, to_char(current_date + 30, 'YYYY-MM-DD'), null,
       null, '', 1000, null, 48, null, null, false, 'open', 'e-acc-w1'),
      ('e-ev3', 1, 1, 'حفل مجاني', '', null, to_char(current_date + 10, 'YYYY-MM-DD'), null,
       null, '', 0, null, 48, null, null, true, 'open', 'e-acc-w1'),
      ('e-ev4', 1, 1, 'خرجة الثانية ثانوي', '', null, to_char(current_date + 10, 'YYYY-MM-DD'), null,
       null, '', 500, null, 48, null, '["e-lv2"]', true, 'open', 'e-acc-w1'),
      ('e-ev5', 1, 1, 'فات آخر يوم', '', null, to_char(current_date + 10, 'YYYY-MM-DD'), null,
       null, '', 500, null, 48, to_char(current_date - 1, 'YYYY-MM-DD'), null, true, 'open', 'e-acc-w1'),
      ('e-ev6', 1, 1, 'بلا سعة', '', null, to_char(current_date + 10, 'YYYY-MM-DD'), null,
       null, '', 500, null, 48, null, null, true, 'open', 'e-acc-w1')$$,
  'عامل الفعاليات ينشئ فعاليات');
select test.allowed(
  $$insert into event_participants (id, created_at, updated_at, event_id, student_id, status,
      source, requested_by, expires_at, fee_due, hold_count, note, confirmed_at, ended_at)
    values ('e-part-s3', 1, 1, 'e-ev1', 'e-s3', 'confirmed', 'admin', null, null, 2000, 0, '', 1, null)$$,
  'عامل الفعاليات يضيف تلميذاً مؤكداً');
select test.allowed(
  $$insert into event_payments (id, created_at, updated_at, event_id, participant_id, student_id,
      amount, receipt_number, paid_at, paid_by, note)
    values ('e-pay-s3', 1, 1, 'e-ev1', 'e-part-s3', 'e-s3', 2000, 'A-E00001', 1, 'e-acc-w1', '')$$,
  'عامل الفعاليات يقبض حقوق الفعالية');
select test.allowed(
  $$insert into event_expenses (id, created_at, updated_at, event_id, amount, date, note, created_by)
    values ('e-exp1', 1, 1, 'e-ev1', 1500, to_char(current_date, 'YYYY-MM-DD'), 'كراء الحافلة', 'e-acc-w1')$$,
  'عامل الفعاليات يسجّل مصروفاً');
select test.allowed(
  $$insert into activities (id, created_at, updated_at, title, body, event_date, image)
    values ('e-act1', 1, 1, 'نشاط من عامل الفعاليات', '', null, null)$$,
  'صلاحية الفعاليات تدير النشاطات المدرسية');
select test.logout();

-- الحارس يرفض حالة غير معروفة حتى من الإدارة.
do $$
begin
  begin
    insert into event_participants (id, created_at, updated_at, event_id, student_id, status,
        source, requested_by, expires_at, fee_due, hold_count, note, confirmed_at, ended_at)
    values ('e-part-bad', 1, 1, 'e-ev6', 'e-s3', 'maybe', 'admin', null, null, 0, 0, '', null, null);
    raise exception 'قُبلت حالة مشارك غير معروفة';
  exception when invalid_parameter_value then null;
  end;
end
$$;

-- عامل الأفواج وحدها يدير النشاطات كما كان، ولا يرى الفعاليات.
select test.login('e-acc-w2');
select test.sees('select 1 from school_events', 0, 'عامل الأفواج لا يرى الفعاليات');
select test.sees('select 1 from event_payments', 0, 'عامل الأفواج لا يرى دفعات الفعاليات');
select test.allowed(
  $$insert into activities (id, created_at, updated_at, title, body, event_date, image)
    values ('e-act2', 1, 1, 'نشاط من عامل الأفواج', '', null, null)$$,
  'صلاحية الأفواج ما زالت تدير النشاطات');
select test.logout();

select test.login('e-acc-w3');
select test.sees('select 1 from school_events', 0, 'عامل بلا صلاحيات لا يرى الفعاليات');
select test.sees($$select 1 from activities where id like 'e-act%'$$, 0, 'عامل بلا صلاحيات لا يرى النشاطات');
select test.denied(
  $$insert into school_events (id, created_at, updated_at, title, description, image, start_date,
      end_date, start_minutes, location, fee, capacity, hold_hours, registration_deadline,
      level_ids, published, status, created_by)
    values ('e-ev-x', 1, 1, 'x', '', null, '2030-01-01', null, null, '', 0, null, 48, null, null,
      false, 'open', 'x')$$,
  'عامل بلا صلاحيات لا ينشئ فعالية');
select test.logout();

select test.login('e-acc-t1');
select test.sees('select 1 from school_events', 0, 'الأستاذ لا يرى الفعاليات');
select test.sees('select 1 from event_participants', 0, 'الأستاذ لا يرى المشاركين');
select test.logout();

-- الوليّ: يقرأ الفعاليات ومشاركات أبنائه فقط، ولا يكتب مباشرة.
select test.login('e-acc-p1');
select test.sees($$select 1 from school_events where id like 'e-ev%'$$, 6, 'الوليّ يسحب صفوف الفعاليات');
select test.sees('select 1 from event_participants', 0, 'الوليّ لا يرى مشاركين ليسوا أبناءه');
select test.sees('select 1 from event_payments', 0, 'الوليّ لا يرى دفعات غيره');
select test.sees('select 1 from event_expenses', 0, 'الوليّ لا يرى المصاريف');
select test.denied(
  $$insert into event_participants (id, created_at, updated_at, event_id, student_id, status,
      source, requested_by, expires_at, fee_due, hold_count, note, confirmed_at, ended_at)
    values ('e-part-direct', 1, 1, 'e-ev1', 'e-s1', 'confirmed', 'parent', null, null, 0, 0, '', 1, null)$$,
  'الوليّ لا يُدرج مشاركاً مباشرة');

-- الدالة: كل نتائجها.
select test.expect_text(
  public.register_event_hold('e-ev1', 'e-s2', '00000000-0000-4000-8000-0000000000a1'),
  'denied', 'الوليّ لا يسجّل ابن غيره');
select test.expect_text(
  public.register_event_hold('e-ev1', 'e-s1', 'ليس-معرّفاً'), 'denied', 'المعرّف يجب أن يكون UUID');
select test.expect_text(
  public.register_event_hold('e-ev2', 'e-s1', '00000000-0000-4000-8000-0000000000a2'),
  'closed', 'فعالية غير منشورة مغلقة');
select test.expect_text(
  public.register_event_hold('e-ev5', 'e-s1', '00000000-0000-4000-8000-0000000000a3'),
  'closed', 'فات آخر يوم للتسجيل');
select test.expect_text(
  public.register_event_hold('e-ev4', 'e-s1', '00000000-0000-4000-8000-0000000000a4'),
  'level', 'مستوى الابن خارج الفعالية');
select test.expect_text(
  public.register_event_hold('e-ev3', 'e-s1', '00000000-0000-4000-8000-0000000000a5'),
  'confirmed', 'الفعالية المجانية تؤكد مباشرة');
select test.expect_text(
  public.register_event_hold('e-ev1', 'e-s1', '00000000-0000-4000-8000-0000000000a6'),
  'ok', 'تسجيل مؤقت');
select test.expect_text(
  public.register_event_hold('e-ev1', 'e-s1', '00000000-0000-4000-8000-0000000000a6'),
  'exists', 'التسجيل مرة ثانية');
select test.sees(
  $$select 1 from event_participants where id = '00000000-0000-4000-8000-0000000000a6'
      and status = 'pending' and source = 'parent' and requested_by = 'e-p1'
      and fee_due = 2000 and hold_count = 1
      and expires_at between (extract(epoch from now()) * 1000)::bigint + 24 * 3600000 - 120000
                         and (extract(epoch from now()) * 1000)::bigint + 24 * 3600000 + 120000$$,
  1, 'المهلة بوقت الخادم والحقوق من الفعالية');
select test.logout();

-- الأمّ (وليّ ثانٍ للابن نفسه) تجد التسجيل قائماً.
select test.login('e-acc-p3');
select test.expect_text(
  public.register_event_hold('e-ev1', 'e-s1', '00000000-0000-4000-8000-0000000000a7'),
  'exists', 'الوليّ الثاني لا يكرر التسجيل');
select test.sees('select 1 from event_participants', 2, 'الوليّ الثاني يرى مشاركات الابن');
select test.logout();

-- المالك يصله إشعار التسجيل المؤقت.
select test.login('acc-owner');
select test.sees(
  $$select 1 from notifications where kind = 'event_hold'
      and entity_id = '00000000-0000-4000-8000-0000000000a6'$$, 1,
  'التسجيل المؤقت يصل المالك إشعاراً');
select test.logout();

-- السعة 2: مؤكد + مؤقت سارٍ ⇒ الثالث ممتلئ.
select test.login('e-acc-p2');
select test.expect_text(
  public.register_event_hold('e-ev1', 'e-s2', '00000000-0000-4000-8000-0000000000b1'),
  'full', 'اكتملت الأماكن');
select test.expect_text(
  public.event_seats_left(array['e-ev1', 'e-ev2']) ->> 'e-ev1', '0', 'الأماكن الباقية صفر');
select test.expect_text(
  coalesce(public.event_seats_left(array['e-ev2']) ->> 'e-ev2', 'لا شيء'), 'لا شيء',
  'غير المنشورة لا تُعرض أماكنها');
select test.logout();

-- الوليّ يلغي تسجيله المؤقت فيتحرر المكان.
select test.login('e-acc-p1');
select test.expect_text(public.cancel_event_hold('e-ev1', 'e-s2'), 'not_found', 'لا يلغي لابن غيره');
select test.expect_text(public.cancel_event_hold('e-ev1', 'e-s1'), 'ok', 'إلغاء التسجيل المؤقت');
select test.expect_text(
  public.event_seats_left(array['e-ev1']) ->> 'e-ev1', '1', 'الإلغاء يحرر المكان');
select test.expect_text(public.cancel_event_hold('e-ev1', 'e-s1'), 'not_found', 'لا شيء يُلغى ثانية');
select test.logout();

select test.login('e-acc-p2');
select test.expect_text(
  public.register_event_hold('e-ev1', 'e-s2', '00000000-0000-4000-8000-0000000000b1'),
  'ok', 'المكان المحرَّر يُحجز');
select test.logout();

-- دفعة على التسجيل المؤقت تمنع الوليّ من إلغائه، وتأكيده يصل الوليّ إشعاراً.
select test.login('e-acc-w1');
select test.allowed(
  $$insert into event_payments (id, created_at, updated_at, event_id, participant_id, student_id,
      amount, receipt_number, paid_at, paid_by, note)
    values ('e-pay-s2', 1, 1, 'e-ev1', '00000000-0000-4000-8000-0000000000b1', 'e-s2', 500,
      'A-E00002', 1, 'e-acc-w1', '')$$,
  'دفعة جزئية على التسجيل المؤقت');
select test.logout();
select test.login('e-acc-p2');
select test.expect_text(public.cancel_event_hold('e-ev1', 'e-s2'), 'paid', 'لا يُلغى تسجيل فيه دفعة');
select test.sees('select 1 from event_payments', 1, 'الوليّ يرى دفعة ابنه');
select test.logout();
select test.login('e-acc-w1');
select test.allowed(
  $$update event_participants set status = 'confirmed', expires_at = null, confirmed_at = 5,
      updated_at = (extract(epoch from now()) * 1000)::bigint + 60000
    where id = '00000000-0000-4000-8000-0000000000b1'$$,
  'الإدارة تؤكد المشارك بعد الدفعة');
select test.logout();
select test.login('e-acc-p2');
select test.sees(
  $$select 1 from notifications where kind = 'event_confirmed'
      and entity_id = '00000000-0000-4000-8000-0000000000b1'$$, 1,
  'التأكيد يصل الوليّ إشعاراً');
select test.logout();

-- حد التسجيل المؤقت: مرتان للابن نفسه في الفعالية نفسها.
select test.login('e-acc-p1');
select test.expect_text(
  public.register_event_hold('e-ev6', 'e-s1', '00000000-0000-4000-8000-0000000000c1'),
  'ok', 'الحجز الأول');
select test.expect_text(public.cancel_event_hold('e-ev6', 'e-s1'), 'ok', 'إلغاء الأول');
select test.expect_text(
  public.register_event_hold('e-ev6', 'e-s1', '00000000-0000-4000-8000-0000000000c1'),
  'ok', 'الحجز الثاني');
select test.expect_text(public.cancel_event_hold('e-ev6', 'e-s1'), 'ok', 'إلغاء الثاني');
select test.expect_text(
  public.register_event_hold('e-ev6', 'e-s1', '00000000-0000-4000-8000-0000000000c1'),
  'limit', 'لا حجز ثالث');
select test.logout();

-- الانتهاء يكتبه جهاز الإدارة، ويصل الوليّ إشعاراً.
select test.login('e-acc-w1');
select test.allowed(
  $$update event_participants set status = 'expired', ended_at = 7,
      updated_at = (extract(epoch from now()) * 1000)::bigint + 120000
    where id = '00000000-0000-4000-8000-0000000000c1'$$,
  'الإدارة تكتب انتهاء المهلة');
select test.logout();
select test.login('e-acc-p1');
select test.sees(
  $$select 1 from notifications where kind = 'event_expired'
      and entity_id = '00000000-0000-4000-8000-0000000000c1'$$, 1,
  'انتهاء المهلة يصل الوليّ إشعاراً');
select test.logout();

-- الزائر بلا دخول لا يصل إلى شيء.
select test.login('');
set role anon;
select test.denied('select 1 from school_events', 'الزائر لا يقرأ الفعاليات');
reset role;
select test.logout();

-- الإيصال فريد.
do $$
begin
  begin
    insert into event_payments (id, created_at, updated_at, event_id, participant_id, student_id,
        amount, receipt_number, paid_at, paid_by, note)
    values ('e-pay-dup', 1, 1, 'e-ev1', 'e-part-s3', 'e-s3', 100, 'A-E00001', 1, 'x', '');
    raise exception 'قُبل إيصال مكرر';
  exception when unique_violation then null;
  end;
end
$$;
