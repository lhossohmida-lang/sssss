-- الحذف النهائي (الترحيل 0016). يعتمد على بيانات 002_rls.sql: حصة se1 من فوج الأستاذ acc-t1،
-- وتلميذ s1.

select test.login('acc-owner');
select test.allowed(
  $$insert into attendance (id, created_at, updated_at, session_id, student_id,
      status, scanned_at, method, attended_group_id)
    values ('att-purge', 1, 1, 'se1', 's2', 'present', 1, 'qr', null)$$,
  'المالك يسجّل حضوراً');
select test.logout();
-- دفعة استلمها حساب آخر.
insert into payments (id, created_at, updated_at, student_id, type, amount,
    received_by, receipt_number, note, start_date)
  values ('pay-purge', 1, 1, 's1', 'transport', 100, 'acc-other',
          'AAA-900001', '', '2026-01-03');

-- الوليّ لا يحذف.
select test.login('acc-p1');
select test.denied(
  $$insert into deleted_records (id, created_at, updated_at, entity, target_id,
      deleted_by)
    values ('del-p1', 2, 2, 'payments', 'pay-purge', 'acc-p1')$$,
  'الوليّ لا يحذف دفعة');
select test.logout();

-- الأستاذ لا يحذف دفعة.
select test.login('acc-t1');
select test.denied(
  $$insert into deleted_records (id, created_at, updated_at, entity, target_id,
      deleted_by)
    values ('del-t1', 2, 2, 'payments', 'pay-purge', 'acc-t1')$$,
  'الأستاذ لا يحذف دفعة');
select test.logout();

select test.login('acc-owner');
select test.sees($$select 1 from payments where id = 'pay-purge'$$, 1,
  'الدفعة ما زالت');
select test.allowed(
  $$insert into deleted_records (id, created_at, updated_at, entity, target_id,
      receipt_number, deleted_by)
    values ('del-pay', 3, 3, 'payments', 'pay-purge', 'AAA-900001', 'acc-owner')
    on conflict (id) do update set
      deleted_at = excluded.deleted_at, updated_at = excluded.updated_at$$,
  'المالك يحذف الدفعة نهائياً');
select test.sees($$select 1 from payments where id = 'pay-purge'$$, 0,
  'مُحيت الدفعة');
-- جهاز متأخر يعيد إرسالها: تُتجاهل.
insert into payments (id, created_at, updated_at, student_id, type, amount,
    received_by, receipt_number, note)
  values ('pay-purge', 1, 4, 's1', 'transport', 100, 'acc-owner',
          'AAA-900001', '')
  on conflict (id) do update set amount = excluded.amount,
    updated_at = excluded.updated_at;
select test.sees($$select 1 from payments where id = 'pay-purge'$$, 0,
  'لا تعود بإرسال متأخر');
-- التراجع: يُلغى الأثر ثم تُعاد الدفعة وإن كان مستلمها غير من تراجع.
select test.allowed(
  $$insert into deleted_records (id, created_at, updated_at, deleted_at, entity,
      target_id, receipt_number, deleted_by)
    values ('del-pay', 3, 5, 5, 'payments', 'pay-purge', 'AAA-900001',
            'acc-owner')
    on conflict (id) do update set
      deleted_at = excluded.deleted_at, updated_at = excluded.updated_at$$,
  'إلغاء أثر الحذف');
select test.allowed(
  $$insert into payments (id, created_at, updated_at, student_id, type, amount,
      received_by, receipt_number, note, start_date)
    values ('pay-purge', 1, 6, 's1', 'transport', 100, 'acc-other',
            'AAA-900001', '', '2026-01-03')
    on conflict (id) do update set amount = excluded.amount,
      updated_at = excluded.updated_at$$,
  'التراجع يعيد الدفعة');
select test.sees(
  $$select 1 from payments where id = 'pay-purge' and start_date = '2026-01-03'$$,
  1, 'عادت كما كانت');
select test.logout();

-- الأستاذ يمحو حضور حصة من فوجه.
select test.login('acc-t1');
select test.allowed(
  $$insert into deleted_records (id, created_at, updated_at, entity, target_id,
      deleted_by)
    values ('del-att', 7, 7, 'attendance', 'att-purge', 'acc-t1')$$,
  'الأستاذ يمحو حضوراً من فوجه');
select test.logout();
select test.sees($$select 1 from attendance where id = 'att-purge'$$, 0,
  'مُحي الحضور');

-- هاتف مشترك بين وليّين.
do $$
begin
  if exists (
    select 1 from pg_indexes
     where schemaname = 'public' and indexname = 'idx_parents_phone'
       and indexdef ilike 'create unique%') then
    raise exception 'رقم الهاتف ما زال فريداً';
  end if;
  if to_regclass('backup_0016.payments') is null then
    raise exception 'النسخة الاحتياطية غير موجودة';
  end if;
end
$$;
