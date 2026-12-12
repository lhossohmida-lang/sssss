-- أقسام المدرسة الخاصة (NEXT_PLAN §4): الأقسام وبرنامجها الأسبوعي، وتلاميذها وحضورهم، ورسومها،
-- وقواعد أجر أساتذتها ودفعاتهم، وملاحظات الأساتذة لأولياء الأمور.
--
-- إضافات فقط: جداول جديدة ودوال وقواعد لها، وعرض `teacher_cards` يُوسَّع ليرى الوليّ أساتذة أقسام
-- أبنائه. لا يُحذف ولا يُغيَّر أي جدول أو عمود أو سجل قائم.
--
-- المخطط نفسه مولَّد في 0001_schema.sql للخوادم الجديدة؛ هذا الملف للخوادم المنشورة قبل هذه الجداول.
-- كله آمن عند التكرار. انشر الخادم به **قبل** وصول التطبيقات التي ترسله.

create table if not exists public."school_classes" (
  "id" text not null,
  "created_at" bigint not null,
  "updated_at" bigint not null,
  "deleted_at" bigint,
  "level_id" text not null,
  "name" text not null,
  "room_id" text,
  "sort_order" bigint not null,
  "archived_at" bigint,
  "monthly_fee" bigint not null,
  "fee_schedule" text not null,
  "registration_fee" bigint,
  "academic_year" text not null,
  "synced_at" bigint not null default 0,
  primary key ("id")
);
create index if not exists "idx_school_classes_level" on public."school_classes" (level_id);
create index if not exists "idx_school_classes_updated" on public."school_classes" (updated_at);
create index if not exists "idx_school_classes_synced" on public."school_classes" (synced_at);
drop trigger if exists trg_sync_stamp on public."school_classes";
create trigger trg_sync_stamp before insert or update on public."school_classes"
  for each row execute function public.sync_stamp();

create table if not exists public."class_periods" (
  "id" text not null,
  "created_at" bigint not null,
  "updated_at" bigint not null,
  "deleted_at" bigint,
  "class_id" text not null,
  "weekday" bigint not null,
  "start_minutes" bigint not null,
  "end_minutes" bigint not null,
  "subject_id" text not null,
  "teacher_id" text not null,
  "room_id" text,
  "synced_at" bigint not null default 0,
  primary key ("id")
);
create index if not exists "idx_class_periods_class" on public."class_periods" (class_id, weekday);
create index if not exists "idx_class_periods_room" on public."class_periods" (room_id, weekday);
create index if not exists "idx_class_periods_teacher" on public."class_periods" (teacher_id, weekday);
create index if not exists "idx_class_periods_updated" on public."class_periods" (updated_at);
create index if not exists "idx_class_periods_synced" on public."class_periods" (synced_at);
drop trigger if exists trg_sync_stamp on public."class_periods";
create trigger trg_sync_stamp before insert or update on public."class_periods"
  for each row execute function public.sync_stamp();

create table if not exists public."class_students" (
  "id" text not null,
  "created_at" bigint not null,
  "updated_at" bigint not null,
  "deleted_at" bigint,
  "class_id" text not null,
  "student_id" text not null,
  "joined_at" bigint not null,
  "left_at" bigint,
  "synced_at" bigint not null default 0,
  primary key ("id")
);
create unique index if not exists "idx_class_students_pair" on public."class_students" (class_id, student_id);
create index if not exists "idx_class_students_student" on public."class_students" (student_id);
create index if not exists "idx_class_students_updated" on public."class_students" (updated_at);
create index if not exists "idx_class_students_synced" on public."class_students" (synced_at);
drop trigger if exists trg_sync_stamp on public."class_students";
create trigger trg_sync_stamp before insert or update on public."class_students"
  for each row execute function public.sync_stamp();

create table if not exists public."class_sessions" (
  "id" text not null,
  "created_at" bigint not null,
  "updated_at" bigint not null,
  "deleted_at" bigint,
  "period_id" text,
  "class_id" text not null,
  "date" text not null,
  "start_minutes" bigint not null,
  "end_minutes" bigint not null,
  "subject_id" text not null,
  "teacher_id" text not null,
  "status" text not null,
  "teacher_status" text not null,
  "teacher_late_minutes" bigint not null,
  "substitute_teacher_id" text,
  "held_at" bigint,
  "closed_at" bigint,
  "synced_at" bigint not null default 0,
  primary key ("id")
);
create index if not exists "idx_class_sessions_class" on public."class_sessions" (class_id, date);
create unique index if not exists "idx_class_sessions_period" on public."class_sessions" (period_id, date);
create index if not exists "idx_class_sessions_updated" on public."class_sessions" (updated_at);
create index if not exists "idx_class_sessions_synced" on public."class_sessions" (synced_at);
drop trigger if exists trg_sync_stamp on public."class_sessions";
create trigger trg_sync_stamp before insert or update on public."class_sessions"
  for each row execute function public.sync_stamp();

create table if not exists public."class_attendance" (
  "id" text not null,
  "created_at" bigint not null,
  "updated_at" bigint not null,
  "deleted_at" bigint,
  "session_id" text not null,
  "student_id" text not null,
  "status" text not null,
  "method" text not null,
  "marked_by" text not null,
  "late_minutes" bigint not null,
  "synced_at" bigint not null default 0,
  primary key ("id")
);
create unique index if not exists "idx_class_attendance_pair" on public."class_attendance" (session_id, student_id);
create index if not exists "idx_class_attendance_student" on public."class_attendance" (student_id, status);
create index if not exists "idx_class_attendance_updated" on public."class_attendance" (updated_at);
create index if not exists "idx_class_attendance_synced" on public."class_attendance" (synced_at);
drop trigger if exists trg_sync_stamp on public."class_attendance";
create trigger trg_sync_stamp before insert or update on public."class_attendance"
  for each row execute function public.sync_stamp();

create table if not exists public."class_fee_periods" (
  "id" text not null,
  "created_at" bigint not null,
  "updated_at" bigint not null,
  "deleted_at" bigint,
  "class_id" text not null,
  "student_id" text not null,
  "from_date" text not null,
  "to_date" text not null,
  "amount" bigint not null,
  "note" text not null,
  "discount_type" text not null,
  "discount_value" bigint not null,
  "due_amount" bigint not null,
  "synced_at" bigint not null default 0,
  primary key ("id")
);
create index if not exists "idx_class_fee_periods_class" on public."class_fee_periods" (class_id);
create index if not exists "idx_class_fee_periods_student" on public."class_fee_periods" (student_id);
create index if not exists "idx_class_fee_periods_updated" on public."class_fee_periods" (updated_at);
create index if not exists "idx_class_fee_periods_synced" on public."class_fee_periods" (synced_at);
drop trigger if exists trg_sync_stamp on public."class_fee_periods";
create trigger trg_sync_stamp before insert or update on public."class_fee_periods"
  for each row execute function public.sync_stamp();

create table if not exists public."class_fee_payments" (
  "id" text not null,
  "created_at" bigint not null,
  "updated_at" bigint not null,
  "deleted_at" bigint,
  "fee_id" text not null,
  "student_id" text not null,
  "amount" bigint not null,
  "receipt_number" text not null,
  "paid_at" bigint not null,
  "paid_by" text not null,
  "note" text not null,
  "synced_at" bigint not null default 0,
  primary key ("id")
);
create index if not exists "idx_class_fee_payments_fee" on public."class_fee_payments" (fee_id);
create unique index if not exists "idx_class_fee_payments_receipt" on public."class_fee_payments" (receipt_number);
create index if not exists "idx_class_fee_payments_student" on public."class_fee_payments" (student_id);
create index if not exists "idx_class_fee_payments_updated" on public."class_fee_payments" (updated_at);
create index if not exists "idx_class_fee_payments_synced" on public."class_fee_payments" (synced_at);
drop trigger if exists trg_sync_stamp on public."class_fee_payments";
create trigger trg_sync_stamp before insert or update on public."class_fee_payments"
  for each row execute function public.sync_stamp();

create table if not exists public."teacher_pay_rules" (
  "id" text not null,
  "created_at" bigint not null,
  "updated_at" bigint not null,
  "deleted_at" bigint,
  "teacher_id" text not null,
  "class_id" text,
  "subject_id" text,
  "model" text not null,
  "rate" bigint not null,
  "count_basis" text not null,
  "tiers_json" text,
  "percent" bigint,
  "base_amount" bigint not null,
  "absence_deduction" bigint not null,
  "late_deduction_per_minute" bigint not null,
  "min_per_session" bigint,
  "max_per_session" bigint,
  "weight_by_hours" boolean not null,
  "valid_from" text not null,
  "valid_to" text,
  "note" text not null,
  "synced_at" bigint not null default 0,
  primary key ("id")
);
create index if not exists "idx_teacher_pay_rules_class" on public."teacher_pay_rules" (class_id);
create index if not exists "idx_teacher_pay_rules_teacher" on public."teacher_pay_rules" (teacher_id, valid_from);
create index if not exists "idx_teacher_pay_rules_updated" on public."teacher_pay_rules" (updated_at);
create index if not exists "idx_teacher_pay_rules_synced" on public."teacher_pay_rules" (synced_at);
drop trigger if exists trg_sync_stamp on public."teacher_pay_rules";
create trigger trg_sync_stamp before insert or update on public."teacher_pay_rules"
  for each row execute function public.sync_stamp();

create table if not exists public."class_teacher_payments" (
  "id" text not null,
  "created_at" bigint not null,
  "updated_at" bigint not null,
  "deleted_at" bigint,
  "teacher_id" text not null,
  "amount" bigint not null,
  "receipt_number" text not null,
  "due_before" bigint not null,
  "paid_at" bigint not null,
  "paid_by" text not null,
  "note" text not null,
  "details" text,
  "period_key" text,
  "synced_at" bigint not null default 0,
  primary key ("id")
);
create unique index if not exists "idx_class_teacher_payments_receipt" on public."class_teacher_payments" (receipt_number);
create index if not exists "idx_class_teacher_payments_teacher" on public."class_teacher_payments" (teacher_id, paid_at);
create index if not exists "idx_class_teacher_payments_updated" on public."class_teacher_payments" (updated_at);
create index if not exists "idx_class_teacher_payments_synced" on public."class_teacher_payments" (synced_at);
drop trigger if exists trg_sync_stamp on public."class_teacher_payments";
create trigger trg_sync_stamp before insert or update on public."class_teacher_payments"
  for each row execute function public.sync_stamp();

create table if not exists public."student_notes" (
  "id" text not null,
  "created_at" bigint not null,
  "updated_at" bigint not null,
  "deleted_at" bigint,
  "student_id" text not null,
  "teacher_id" text not null,
  "group_id" text,
  "class_id" text,
  "kind" text not null,
  "body" text not null,
  "read_at" bigint,
  "hidden_at" bigint,
  "synced_at" bigint not null default 0,
  primary key ("id")
);
create index if not exists "idx_student_notes_student" on public."student_notes" (student_id, created_at);
create index if not exists "idx_student_notes_teacher" on public."student_notes" (teacher_id);
create index if not exists "idx_student_notes_updated" on public."student_notes" (updated_at);
create index if not exists "idx_student_notes_synced" on public."student_notes" (synced_at);
drop trigger if exists trg_sync_stamp on public."student_notes";
create trigger trg_sync_stamp before insert or update on public."student_notes"
  for each row execute function public.sync_stamp();

-- ---------------------------------------------------------------------------
-- دوال مساعدة
-- ---------------------------------------------------------------------------

-- الأستاذ يدرّس في القسم: له حصة في برنامجه.
create or replace function app.teaches_class(cid text) returns boolean
language sql stable security definer set search_path = public as $$
  select app.role() = 'teacher' and exists (
    select 1 from class_periods p
     where p.class_id = cid and p.deleted_at is null
       and p.teacher_id = app.entity_id())
$$;

-- الأستاذ يدرّس التلميذ في قسم ينتسب إليه الآن.
create or replace function app.teaches_class_student(sid text) returns boolean
language sql stable security definer set search_path = public as $$
  select app.role() = 'teacher' and exists (
    select 1 from class_students cs
      join class_periods p on p.class_id = cs.class_id
     where cs.student_id = sid and cs.deleted_at is null and cs.left_at is null
       and p.deleted_at is null and p.teacher_id = app.entity_id())
$$;

-- الوليّ له ابن منتسب إلى القسم الآن.
create or replace function app.parent_in_class(cid text) returns boolean
language sql stable security definer set search_path = public as $$
  select app.role() = 'parent' and exists (
    select 1 from class_students cs join students s on s.id = cs.student_id
     where cs.class_id = cid and cs.deleted_at is null and cs.left_at is null
       and app.account_has_student(app.entity_id(), s.id, s.parent_account_id))
$$;

-- قسم حدوث حصة.
create or replace function app.class_of_session(sid text) returns text
language sql stable security definer set search_path = public as $$
  select class_id from class_sessions where id = sid
$$;

-- ---------------------------------------------------------------------------
-- القواعد. الإدارة بوحدة الصلاحيات `classes` (وأجور الأساتذة بوحدة `payouts`، والملاحظات بوحدة
-- `students`). الأستاذ والوليّ بالشروط الإضافية.
-- ---------------------------------------------------------------------------

select app.staff_rules('school_classes', 'classes',
  'app.teaches_class(id) or app.parent_in_class(id)');

select app.staff_rules('class_periods', 'classes',
  'app.teaches_class(class_id) or app.parent_in_class(class_id)');

select app.staff_rules('class_students', 'classes',
  'app.teaches_class(class_id) or app.parent_of(student_id)');

-- الأستاذ يسجّل انعقاد حصص أقسامه وحضوره فيها (الحارس أدناه يمنعه من تغيير موعدها).
select app.staff_rules('class_sessions', 'classes',
  'app.teaches_class(class_id) or app.parent_in_class(class_id)',
  'app.teaches_class(class_id)',
  'app.teaches_class(class_id)');

-- الأستاذ يسجّل حضور تلاميذ حصص أقسامه.
select app.staff_rules('class_attendance', 'classes',
  'app.teaches_class(app.class_of_session(session_id)) or app.parent_of(student_id)',
  'app.teaches_class(app.class_of_session(session_id))',
  'app.teaches_class(app.class_of_session(session_id))');

-- المال: الإدارة، والوليّ يقرأ رسوم أبنائه فقط.
select app.staff_rules('class_fee_periods', 'classes', 'app.parent_of(student_id)');
select app.staff_rules('class_fee_payments', 'classes', 'app.parent_of(student_id)');

-- أجور أساتذة الأقسام مثل خلاص الأساتذة: الأستاذ يقرأ ما يخصه وحده.
select app.staff_rules('teacher_pay_rules', 'payouts',
  $$app.role() = 'teacher' and teacher_id = app.entity_id()$$);
select app.staff_rules('class_teacher_payments', 'payouts',
  $$app.role() = 'teacher' and teacher_id = app.entity_id()$$);

-- الملاحظات: الأستاذ يكتب عن تلميذ يدرّسه (فوجاً أو قسماً) فتصل فوراً، والوليّ يقرأ ملاحظات أبنائه
-- غير المخفية ويعلّمها مقروءة، والإدارة (وحدة التلاميذ) تراقب وتُخفي.
select app.staff_rules('student_notes', 'students',
  $$(app.role() = 'teacher' and teacher_id = app.entity_id())
    or (app.parent_of(student_id) and hidden_at is null)$$,
  $$app.role() = 'teacher' and teacher_id = app.entity_id()
    and (app.teaches_student(student_id) or app.teaches_class_student(student_id))$$,
  $$(app.role() = 'teacher' and teacher_id = app.entity_id())
    or (app.parent_of(student_id) and hidden_at is null)$$);

-- ---------------------------------------------------------------------------
-- الحراس
-- ---------------------------------------------------------------------------

-- الأستاذ لا يغيّر موعد حصة قسم ولا ينشئ حصة خارج البرنامج (مثل حارس جدول sessions).
create or replace function app.guard_teacher_class_session() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if app.role() is distinct from 'teacher' then
    return new;
  end if;
  if tg_op = 'INSERT' then
    if new.status <> 'normal' or new.period_id is null or not exists (
      select 1 from class_periods p
       where p.id = new.period_id and p.deleted_at is null
         and p.class_id = new.class_id
         and p.start_minutes = new.start_minutes
         and p.end_minutes = new.end_minutes
         and p.weekday = extract(isodow from new.date::date)) then
      raise exception 'الأستاذ لا ينشئ حصة قسم خارج البرنامج'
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

-- الملاحظات: الأستاذ لا ينقل ملاحظته إلى تلميذ آخر ولا يرفع إخفاءها، ولا يتجاوز 25 ملاحظة في اليوم؛
-- والوليّ لا يغيّر غير وقت القراءة.
create or replace function app.guard_student_note() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  v_now bigint := (extract(epoch from clock_timestamp()) * 1000)::bigint;
  v_day bigint;
  today_count int;
begin
  if app.role() = 'teacher' then
    if tg_op = 'INSERT' then
      -- تاريخ الملاحظة لا يُرجَع أكثر من أسبوع (كتابة دون اتصال) ولا يُقدَّم، فلا يُتحايل على الحد.
      if new.created_at < v_now - 7 * 86400000 or new.created_at > v_now + 86400000 then
        raise exception 'تاريخ الملاحظة غير صالح' using errcode = '42501';
      end if;
      v_day := (extract(epoch from date_trunc('day',
        to_timestamp(new.created_at / 1000.0))) * 1000)::bigint;
      select count(*) into today_count from student_notes
       where teacher_id = new.teacher_id
         and created_at >= v_day and created_at < v_day + 86400000;
      if today_count >= 25 then
        raise exception 'بلغت حد الملاحظات اليومي (25)' using errcode = '42501';
      end if;
      if length(new.body) > 500 then
        raise exception 'الملاحظة أطول من 500 حرف' using errcode = '42501';
      end if;
    elsif new.student_id is distinct from old.student_id
       or new.teacher_id is distinct from old.teacher_id
       or new.hidden_at is distinct from old.hidden_at
       or new.read_at is distinct from old.read_at then
      raise exception 'لا يتغير هذا في الملاحظة' using errcode = '42501';
    end if;
  elsif app.role() = 'parent' then
    if tg_op = 'INSERT'
       or new.student_id is distinct from old.student_id
       or new.teacher_id is distinct from old.teacher_id
       or new.group_id is distinct from old.group_id
       or new.class_id is distinct from old.class_id
       or new.kind is distinct from old.kind
       or new.body is distinct from old.body
       or new.hidden_at is distinct from old.hidden_at
       or new.deleted_at is distinct from old.deleted_at then
      raise exception 'الوليّ يعلّم الملاحظة مقروءة فقط' using errcode = '42501';
    end if;
  end if;
  return new;
end
$$;

drop trigger if exists trg_guard_student_note on public.student_notes;
create trigger trg_guard_student_note before insert or update
  on public.student_notes
  for each row execute function app.guard_student_note();

-- كل ملاحظة جديدة تصل إشعاراً لحسابات وليّ التلميذ (وليّه الأول ومن ربطه المدير به). الأستاذ لا يملك إدراج
-- إشعار لغيره فيُنشأ هنا. لا اسم ولا نص في الإشعار: يمرّ بخدمة الدفع، والملاحظة تُقرأ داخل التطبيق.
create or replace function app.notify_student_note() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  v_now bigint := (extract(epoch from clock_timestamp()) * 1000)::bigint;
begin
  if new.hidden_at is not null or new.deleted_at is not null then
    return null;
  end if;
  insert into notifications (id, created_at, updated_at, user_id, sender_id,
                             title, body, kind, entity, entity_id)
  select 'note-' || new.id || '-' || a.id, v_now, v_now, a.id, null,
         'ملاحظة جديدة من أستاذ', 'افتح التطبيق لقراءة الملاحظة',
         'teacher_note', 'student_notes', new.id
    from user_accounts a join students s on s.id = new.student_id
   where a.role = 'parent' and a.deleted_at is null
     and app.account_has_student(a.entity_id, s.id, s.parent_account_id)
  on conflict (id) do nothing;
  return null;
end
$$;
revoke all on function app.notify_student_note() from public;
drop trigger if exists trg_notify_student_note on public.student_notes;
create trigger trg_notify_student_note after insert on public.student_notes
  for each row execute function app.notify_student_note();

-- الوليّ يرى أيضاً بطاقة أستاذ يدرّس في قسم ابنه (الأعمدة نفسها، والحساسة محجوبة كما كانت).
create or replace view public.teacher_cards as
  select t.id, t.created_at, t.updated_at, t.deleted_at, t.name,
         ''::text as phone, ''::text as email, t.photo_url,
         null::text as photo_local_path, 0::bigint as rate_per_student,
         ('X-' || t.id)::text as qr_code, null::text as auth_user_id,
         t.synced_at
    from public.teachers t
   where app.role() = 'parent' and (
     exists (
       select 1 from public.groups g
        where g.teacher_id = t.id and app.parent_in_group(g.id))
     or exists (
       select 1 from public.class_periods p
        where p.teacher_id = t.id and p.deleted_at is null
          and app.parent_in_class(p.class_id)));

-- ---------------------------------------------------------------------------
-- الامتيازات والبث اللحظي
-- ---------------------------------------------------------------------------

do $$
declare t text;
begin
  foreach t in array array[
    'school_classes', 'class_periods', 'class_students', 'class_sessions',
    'class_attendance', 'class_fee_periods', 'class_fee_payments',
    'teacher_pay_rules', 'class_teacher_payments', 'student_notes'
  ] loop
    execute format('revoke all on public.%I from anon', t);
    execute format('grant select, insert, update on public.%I to authenticated', t);
    if exists (select 1 from pg_publication where pubname = 'supabase_realtime')
       and not exists (
         select 1 from pg_publication_tables
          where pubname = 'supabase_realtime' and schemaname = 'public'
            and tablename = t) then
      execute format('alter publication supabase_realtime add table public.%I', t);
    end if;
  end loop;
end
$$;

grant execute on all functions in schema app to authenticated;
