-- حساب الوليّ وطلبات التسجيل (0018). بيانات خاصة بهذا الملف: لا يعتمد على ما أبقته الملفات السابقة.

insert into subjects (id, created_at, updated_at, name, monthly_price)
values ('g-sub', 1, 1, 'لغة', 1500);
insert into teachers (id, created_at, updated_at, name, phone, email, rate_per_student, qr_code)
values ('g-t', 1, 1, 'أستاذ', '0770000009', 'gt@school.local', 0, 'T-GUARDIAN01');
insert into groups (id, created_at, updated_at, number, subject_id, teacher_id,
                    sessions_per_cycle, current_cycle_number, monthly_price, is_review)
values ('g-g', 1, 1, 1, 'g-sub', 'g-t', 4, 1, 2200, false),
       ('g-wait', 1, 1, 2, 'g-sub', 'g-t', 4, 1, 9000, false);
update groups set waiting_target = 5, updated_at = 2 where id = 'g-wait';
insert into group_slots (id, created_at, updated_at, group_id, weekday, start_minutes, end_minutes)
values ('g-sl', 1, 1, 'g-g', 6, 600, 690),
       ('g-sl2', 1, 1, 'g-wait', 7, 600, 690);
insert into parents (id, created_at, updated_at, phone, email, name, is_guardian)
values ('g-own1', 1, 1, '0551000001', 'o1@x.y', 'ابن 1', null),
       ('g-own2', 1, 1, '0551000001', 'o2@x.y', 'ابن 2', null),
       ('g-own3', 1, 1, '0551000003', 'o3@x.y', 'غريب', null),
       ('g-dad', 1, 1, '0551000001', 'dad@x.y', 'الأب', true);
insert into students (id, created_at, updated_at, first_name, last_name, parent_phone,
                      uses_transport, transport_price, qr_code, parent_account_id, single_use)
values ('g-s1', 1, 1, 'ابن', 'أول', '0551000001', false, 0, 'S-GUARDIAN01', 'g-own1', false),
       ('g-s2', 1, 1, 'ابن', 'ثان', '0551000001', false, 0, 'S-GUARDIAN02', 'g-own2', false),
       ('g-s3', 1, 1, 'تلميذ', 'غريب', '0551000003', false, 0, 'S-GUARDIAN03', 'g-own3', false);
insert into user_accounts (id, created_at, updated_at, email, role, entity_id, display_name,
                           must_change_password)
values ('g-acc-dad', 1, 1, 'dad@x.y', 'parent', 'g-dad', 'الأب', false),
       ('g-acc-s1', 1, 1, 'o1@x.y', 'parent', 'g-own1', 'ابن 1', false);
insert into guardian_students (id, created_at, updated_at, guardian_id, student_id)
values ('g-l1', 1, 1, 'g-dad', 'g-s1'), ('g-l2', 1, 1, 'g-dad', 'g-s2');

-- الوليّ يرى أبناءه المربوطين فقط.
select test.login('g-acc-dad');
select test.sees($$select 1 from students where id like 'g-s%'$$, 2, 'الوليّ يرى ابنيه فقط');
select test.sees('select 1 from guardian_students', 2, 'الوليّ يرى ربطه');
select test.allowed(
  $$insert into join_requests (id, created_at, updated_at, source, subject_id, student_id,
      parent_id, contact_name, phone, note, status)
    values ('g-r1', 1, 1, 'parent', 'g-sub', 'g-s1', 'g-dad', '', '', '', 'pending')$$,
  'الوليّ يطلب تسجيل ابنه');
select test.denied(
  $$insert into join_requests (id, created_at, updated_at, source, subject_id, student_id,
      parent_id, contact_name, phone, note, status)
    values ('g-r2', 1, 1, 'parent', 'g-sub', 'g-s3', 'g-dad', '', '', '', 'pending')$$,
  'الوليّ يطلب لتلميذ ليس ابنه');
select test.denied(
  $$insert into join_requests (id, created_at, updated_at, source, subject_id, student_id,
      parent_id, contact_name, phone, note, status)
    values ('g-r3', 1, 1, 'parent', 'g-sub', 'g-s1', 'g-dad', '', '', '', 'accepted')$$,
  'الوليّ يقبل طلبه بنفسه');
select test.denied(
  $$update join_requests set status = 'accepted', updated_at = 9 where id = 'g-r1'$$,
  'الوليّ يعدّل طلبه');
select test.denied(
  $$insert into guardian_students (id, created_at, updated_at, guardian_id, student_id)
    values ('g-l3', 1, 1, 'g-dad', 'g-s3')$$,
  'الوليّ يربط بنفسه تلميذاً');
select test.sees('select 1 from activities', 0, 'الوليّ لا يقرأ جدول النشاطات');
select test.logout();

-- حساب التلميذ لا يرى أخاه ولا طلبات الوليّ.
select test.login('g-acc-s1');
select test.sees($$select 1 from students where id like 'g-s%'$$, 1, 'التلميذ يرى نفسه فقط');
select test.sees('select 1 from join_requests', 0, 'التلميذ لا يرى طلبات الوليّ');
select test.logout();

do $$
begin
  if not exists (select 1 from notifications n join user_accounts a on a.id = n.user_id
                  where n.entity_id = 'g-r1' and a.role = 'owner') then
    raise exception 'لم يصل المدير إشعار بالطلب';
  end if;
end
$$;

-- فكّ الربط يحجب بيانات الابن.
update guardian_students set deleted_at = 5, updated_at = 5 where id = 'g-l2';
select test.login('g-acc-dad');
select test.sees($$select 1 from students where id like 'g-s%'$$, 1, 'بعد الفكّ ابن واحد');
select test.sees('select 1 from guardian_students', 2, 'الوليّ يرى الربط الملغى ليحذفه محلياً');
select test.logout();

-- الزائر: لا جداول، والدالتان فقط.
select set_config('role', 'anon', false);
select test.denied('select 1 from join_requests', 'anon يقرأ الطلبات');
select test.denied('select 1 from activities', 'anon يقرأ النشاطات مباشرة');
do $$
declare c jsonb; s jsonb;
begin
  c := public.public_catalog();
  select x into s from jsonb_array_elements(c -> 'subjects') x where x ->> 'id' = 'g-sub';
  if s is null or (s ->> 'price_min')::int <> 2200 or (s ->> 'price_max')::int <> 2200 then
    raise exception 'سعر المادة من فوجها الجاري: %', s;
  end if;
  if (select count(*) from jsonb_array_elements(c -> 'groups') x
       where x ->> 'subject_id' = 'g-sub') <> 1 then
    raise exception 'الأفواج الجارية وحدها (دون المنتظر): %', c -> 'groups';
  end if;
  if c::text ~ 'أستاذ|غريب|0551' then
    raise exception 'كشف المحتوى العام بيانات أشخاص';
  end if;
  if public.submit_visit_request('لا توجد', '', '0550123456', '') <> 'subject' then
    raise exception 'مادة غير موجودة';
  end if;
  if public.submit_visit_request('g-sub', '', '123', '') <> 'phone' then
    raise exception 'هاتف غير صالح';
  end if;
  if public.submit_visit_request('g-sub', ' زائر ', '+213 550 12 34 56', 'مساءً') <> 'ok'
     or public.submit_visit_request('g-sub', 'زائر', '0550123456', '') <> 'ok' then
    raise exception 'طلب الزائر';
  end if;
end
$$;
select test.logout();

do $$
begin
  if (select count(*) from join_requests
       where source = 'visitor' and phone = '0550123456' and contact_name = 'زائر') <> 1 then
    raise exception 'طلب الزائر يُحفظ مرة واحدة برقم موحَّد';
  end if;
end
$$;
