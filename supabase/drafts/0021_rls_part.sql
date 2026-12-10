
-- ---------------------------------------------------------------------------
-- دوال مساعدة للأقسام (نمط app.teaches_group / app.parent_in_group)
-- ---------------------------------------------------------------------------
create or replace function app.teaches_class(cid text) returns boolean
language sql stable security definer set search_path = public as $$
  select app.role() = 'teacher' and exists (
    select 1 from class_periods p
     where p.class_id = cid and p.teacher_id = app.entity_id()
       and p.deleted_at is null)
$$;

create or replace function app.parent_in_class(cid text) returns boolean
language sql stable security definer set search_path = public as $$
  select app.role() = 'parent' and exists (
    select 1 from class_students cs join students s on s.id = cs.student_id
     where cs.class_id = cid and cs.deleted_at is null and cs.left_at is null
       and app.account_has_student(app.entity_id(), s.id, s.parent_account_id))
$$;

create or replace function app.class_of_session(sid text) returns text
language sql stable security definer set search_path = public as $$
  select s.class_id from class_sessions s where s.id = sid
$$;

-- الأستاذ يدرّس هذا التلميذ في قسم (لقيد ملاحظات الأولياء).
create or replace function app.teaches_class_student(sid text) returns boolean
language sql stable security definer set search_path = public as $$
  select app.role() = 'teacher' and exists (
    select 1 from class_students cs
      join class_periods p on p.class_id = cs.class_id and p.deleted_at is null
     where cs.student_id = sid and cs.deleted_at is null and cs.left_at is null
       and p.teacher_id = app.entity_id())
$$;

-- ---------------------------------------------------------------------------
-- القواعد: الإدارة بوحدة `classes`، والأستاذ والوليّ بحسب جدول الصلاحيات في الخطة (§4.15)
-- ---------------------------------------------------------------------------
select app.staff_rules('school_classes', 'classes',
  'app.teaches_class(id) or app.parent_in_class(id)');
select app.staff_rules('class_periods', 'classes',
  'app.teaches_class(class_id) or app.parent_in_class(class_id)');
select app.staff_rules('class_students', 'classes',
  'app.teaches_class(class_id) or app.parent_of(student_id)');

-- الحصص: الأستاذ يسجّل انعقاد حصصه (بلا تغيير موعد أو قسم، انظر الحارس أدناه).
select app.staff_rules('class_sessions', 'classes',
  'app.teaches_class(class_id) or app.parent_in_class(class_id)',
  'app.teaches_class(class_id)',
  'app.teaches_class(class_id)');

-- الحضور: الأستاذ يسجّل لتلاميذ أقسامه، ولكن «بعذر» للإدارة فقط.
select app.set_rules('class_attendance',
  $$app.can('classes', 'view')
    or app.teaches_class(app.class_of_session(session_id))
    or app.parent_of(student_id)$$,
  $$app.can('classes', 'add') or app.can('scanner', 'use')
    or (app.teaches_class(app.class_of_session(session_id))
        and status <> 'excused')$$,
  $$app.can('classes', 'edit') or app.can('scanner', 'use')
    or app.teaches_class(app.class_of_session(session_id))$$,
  $$app.can('classes', 'edit') or app.can('scanner', 'use')
    or (app.teaches_class(app.class_of_session(session_id))
        and status <> 'excused')$$);

-- المال: رسوم القسم ودفعاته للإدارة (وحدة `classes` مع `payments`) والوليّ يقرأ رسوم ابنه فقط.
select app.staff_rules('class_fee_periods', 'classes', 'app.parent_of(student_id)');
select app.staff_rules('class_fee_payments', 'classes', 'app.parent_of(student_id)');

-- أجر أساتذة الأقسام: من له «خلاص الأساتذة»، والأستاذ يقرأ قواعده ودفعاته وحده.
select app.staff_rules('teacher_pay_rules', 'payouts',
  $$app.role() = 'teacher' and teacher_id = app.entity_id()$$);
select app.staff_rules('class_teacher_payments', 'payouts',
  $$app.role() = 'teacher' and teacher_id = app.entity_id()$$);

-- ملاحظات الأساتذة لأولياء التلاميذ: بلا موافقة. الأستاذ يكتب لمن يدرّسه فقط.
select app.set_rules('student_notes',
  $$app.can('students', 'view')
    or (app.role() = 'teacher' and teacher_id = app.entity_id())
    or (app.parent_of(student_id) and hidden_at is null)$$,
  $$app.can('students', 'edit')
    or (app.role() = 'teacher' and teacher_id = app.entity_id()
        and (app.teaches_student(student_id)
             or app.teaches_class_student(student_id)))$$,
  $$app.can('students', 'edit')
    or (app.role() = 'teacher' and teacher_id = app.entity_id())
    or app.parent_of(student_id)$$);

-- حارس حصص الأقسام: الأستاذ لا يغيّر موعداً ولا قسماً ولا خانة.
create or replace function app.guard_teacher_class_session() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if app.role() is distinct from 'teacher' then
    return new;
  end if;
  if tg_op = 'INSERT' then
    if new.status <> 'normal' or not exists (
      select 1 from class_periods p
       where p.id = new.period_id and p.class_id = new.class_id
         and p.deleted_at is null and p.teacher_id = app.entity_id()
         and p.start_minutes = new.start_minutes
         and p.weekday = extract(isodow from new.date::date)) then
      raise exception 'الأستاذ لا ينشئ حصة قسم خارج برنامجه الأسبوعي'
        using errcode = '42501';
    end if;
  elsif new.date is distinct from old.date
     or new.start_minutes is distinct from old.start_minutes
     or new.end_minutes is distinct from old.end_minutes
     or new.period_id is distinct from old.period_id
     or new.class_id is distinct from old.class_id
     or new.subject_id is distinct from old.subject_id
     or new.teacher_id is distinct from old.teacher_id
     or new.status is distinct from old.status
     or new.deleted_at is distinct from old.deleted_at then
    raise exception 'لا يتغير موعد حصة القسم دون موافقة الإدارة'
      using errcode = '42501';
  end if;
  return new;
end
$$;

drop trigger if exists trg_guard_teacher_class_session on public.class_sessions;
create trigger trg_guard_teacher_class_session before insert or update
  on public.class_sessions
  for each row execute function app.guard_teacher_class_session();

-- حدّ يومي: 25 ملاحظة للأستاذ في اليوم (ضد الإساءة).
create or replace function app.guard_student_note() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if app.role() is distinct from 'teacher' then
    return new;
  end if;
  if length(new.body) > 500 then
    raise exception 'الملاحظة أطول من 500 حرف' using errcode = '23514';
  end if;
  if (select count(*) from student_notes n
       where n.teacher_id = new.teacher_id
         and n.created_at > new.created_at - 86400000) >= 25 then
    raise exception 'تجاوزت الحد اليومي للملاحظات (25)' using errcode = '23514';
  end if;
  return new;
end
$$;

drop trigger if exists trg_guard_student_note on public.student_notes;
create trigger trg_guard_student_note before insert
  on public.student_notes
  for each row execute function app.guard_student_note();

-- إشعار الوليّ داخل التطبيق فور إدراج الملاحظة (الأستاذ لا يملك إدراج إشعار لغيره).
create or replace function app.notify_teacher_note() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  t_name text;
begin
  if new.deleted_at is not null or new.hidden_at is not null then
    return null;
  end if;
  select name into t_name from teachers where id = new.teacher_id;
  insert into notifications (id, created_at, updated_at, user_id, sender_id,
                             title, body, kind, entity, entity_id)
  select 'tn:' || new.id || ':' || ua.id, new.created_at, new.created_at, ua.id,
         app.uid(), 'ملاحظة من الأستاذ ' || coalesce(t_name, ''),
         left(new.body, 140), 'teacher_note', 'student_notes', new.id
    from students s
    join user_accounts ua
      on ua.role = 'parent' and ua.deleted_at is null
     and (ua.entity_id = s.parent_account_id
          or exists (select 1 from guardian_students g
                      where g.guardian_id = ua.entity_id
                        and g.student_id = s.id and g.deleted_at is null))
   where s.id = new.student_id
  on conflict (id) do nothing;
  return null;
end
$$;

drop trigger if exists trg_notify_teacher_note on public.student_notes;
create trigger trg_notify_teacher_note after insert
  on public.student_notes
  for each row execute function app.notify_teacher_note();

-- ---------------------------------------------------------------------------
-- الامتيازات والبث المباشر
-- ---------------------------------------------------------------------------
grant execute on all functions in schema app to authenticated;
