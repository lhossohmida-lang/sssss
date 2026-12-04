-- واجهة الأولياء والزوار: حساب وليّ يرى أبناءه، ونشاطات يكتبها المدير، وطلبات تسجيل من الأولياء والزوار.
--
-- المخطط نفسه مولَّد في 0001_schema.sql للخوادم الجديدة؛ هذا الملف للخوادم المنشورة قبله، وكله آمن عند
-- التكرار. إضافات فقط: لا يتغيّر أي سجل قائم. انشر الخادم به **قبل** وصول التطبيقات التي ترسل هذه
-- الأعمدة.

alter table public."parents" add column if not exists "is_guardian" boolean;

create table if not exists public."guardian_students" (
  "id" text not null,
  "created_at" bigint not null,
  "updated_at" bigint not null,
  "deleted_at" bigint,
  "guardian_id" text not null,
  "student_id" text not null,
  "synced_at" bigint not null default 0,
  primary key ("id")
);
create index if not exists "idx_guardian_students_guardian" on public."guardian_students" (guardian_id);
create index if not exists "idx_guardian_students_student" on public."guardian_students" (student_id);
create index if not exists "idx_guardian_students_updated" on public."guardian_students" (updated_at);
create index if not exists "idx_guardian_students_synced" on public."guardian_students" (synced_at);
drop trigger if exists trg_sync_stamp on public."guardian_students";
create trigger trg_sync_stamp before insert or update on public."guardian_students"
  for each row execute function public.sync_stamp();

create table if not exists public."activities" (
  "id" text not null,
  "created_at" bigint not null,
  "updated_at" bigint not null,
  "deleted_at" bigint,
  "title" text not null,
  "body" text not null,
  "event_date" text,
  "image" text,
  "synced_at" bigint not null default 0,
  primary key ("id")
);
create index if not exists "idx_activities_updated" on public."activities" (updated_at);
create index if not exists "idx_activities_synced" on public."activities" (synced_at);
drop trigger if exists trg_sync_stamp on public."activities";
create trigger trg_sync_stamp before insert or update on public."activities"
  for each row execute function public.sync_stamp();

create table if not exists public."join_requests" (
  "id" text not null,
  "created_at" bigint not null,
  "updated_at" bigint not null,
  "deleted_at" bigint,
  "source" text not null,
  "subject_id" text not null,
  "student_id" text,
  "parent_id" text,
  "contact_name" text not null,
  "phone" text not null,
  "note" text not null,
  "status" text not null,
  "group_id" text,
  "handled_by" text,
  "handled_at" bigint,
  "synced_at" bigint not null default 0,
  primary key ("id")
);
create index if not exists "idx_join_requests_parent" on public."join_requests" (parent_id);
create index if not exists "idx_join_requests_status" on public."join_requests" (status, created_at);
create index if not exists "idx_join_requests_updated" on public."join_requests" (updated_at);
create index if not exists "idx_join_requests_synced" on public."join_requests" (synced_at);
drop trigger if exists trg_sync_stamp on public."join_requests";
create trigger trg_sync_stamp before insert or update on public."join_requests"
  for each row execute function public.sync_stamp();

do $$
declare t text;
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    foreach t in array array['activities', 'guardian_students', 'join_requests'] loop
      if not exists (
        select 1 from pg_publication_tables
         where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = t) then
        execute format('alter publication supabase_realtime add table public.%I', t);
      end if;
    end loop;
  end if;
end $$;

-- ---------------------------------------------------------------------------
-- «أبناء الحساب»: تلميذه هو (حسابه الخاص) أو ابن ربطه المدير به.
-- ---------------------------------------------------------------------------

create or replace function app.account_has_student(
  owner_id text, sid text, own_id text
) returns boolean
language sql stable security definer set search_path = public as $$
  select owner_id is not null and (
    owner_id is not distinct from own_id
    or exists (
      select 1 from guardian_students l
       where l.guardian_id = owner_id and l.student_id = sid
         and l.deleted_at is null))
$$;

create or replace function app.parent_of(sid text) returns boolean
language sql stable security definer set search_path = public as $$
  select app.role() = 'parent' and exists (
    select 1 from students s
     where s.id = sid
       and app.account_has_student(app.entity_id(), s.id, s.parent_account_id))
$$;

create or replace function app.parent_in_group(gid text) returns boolean
language sql stable security definer set search_path = public as $$
  select app.role() = 'parent' and exists (
    select 1 from group_students gs join students s on s.id = gs.student_id
     where gs.group_id = gid and gs.deleted_at is null
       and app.account_has_student(app.entity_id(), s.id, s.parent_account_id))
$$;

create or replace function app.active_chat_group(gid text) returns boolean
language sql stable security definer set search_path = public as $$
  select case app.role()
    when 'teacher' then exists (
      select 1 from groups g
       where g.id = gid and g.teacher_id = app.entity_id()
         and g.deleted_at is null and g.archived_at is null)
    when 'parent' then exists (
      select 1 from groups g
      join group_students gs on gs.group_id = g.id and gs.deleted_at is null
      join students s on s.id = gs.student_id and s.deleted_at is null
       where g.id = gid and g.deleted_at is null and g.archived_at is null
         and gs.left_at is null
         and app.account_has_student(app.entity_id(), s.id, s.parent_account_id))
    else true
  end
$$;

create or replace function app.group_chat_participant(
  gid text, target_uid text, target_role text
) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from groups g join user_accounts target
      on target.id = target_uid and target.role = target_role
      and target.deleted_at is null
    where g.id = gid and g.deleted_at is null and g.archived_at is null
      and ((target.role = 'teacher' and target.entity_id = g.teacher_id)
        or (target.role = 'parent' and exists (
          select 1 from group_students gs
          join students s on s.id = gs.student_id and s.deleted_at is null
          where gs.group_id = g.id and gs.deleted_at is null
            and gs.left_at is null
            and app.account_has_student(target.entity_id, s.id, s.parent_account_id))))
  )
$$;

create or replace function app.can_message_account(target_uid text) returns boolean
language sql stable security definer set search_path = public as $$
  select case
    when app.can('chat', 'add') or app.can('chat', 'edit') then true
    when app.role() not in ('teacher', 'parent') then false
    else exists (
      select 1 from user_accounts target
      join groups g on g.deleted_at is null and g.archived_at is null
      join group_students gs on gs.group_id = g.id
        and gs.deleted_at is null and gs.left_at is null
      join students s on s.id = gs.student_id and s.deleted_at is null
      where target.id = target_uid and target.deleted_at is null
        and ((app.role() = 'teacher' and target.role = 'parent'
              and g.teacher_id = app.entity_id()
              and app.account_has_student(target.entity_id, s.id, s.parent_account_id))
          or (app.role() = 'parent' and target.role = 'teacher'
              and g.teacher_id = target.entity_id
              and app.account_has_student(app.entity_id(), s.id, s.parent_account_id)))
    )
  end
$$;

grant execute on all functions in schema app to authenticated;

select app.staff_rules('transport_lines', 'transport',
  $$app.role() = 'parent' and exists (
      select 1 from students s
       where s.transport_line_id = transport_lines.id
         and app.parent_of(s.id))$$);

-- ---------------------------------------------------------------------------
-- صلاحيات الجداول الجديدة
-- ---------------------------------------------------------------------------

-- الربط: يديره من له «إضافة» أو «تعديل» التلاميذ (وفكّه تعديل)، والوليّ يقرأ ربطه ولو كان ملغى.
select app.set_rules('guardian_students',
  $$app.can('students', 'view')
    or (app.role() = 'parent' and guardian_id = app.entity_id())$$,
  $$app.can('students', 'add') or app.can('students', 'edit')$$,
  $$app.can('students', 'edit')$$);

select app.staff_rules('activities', 'groups');

-- الطلبات: الوليّ يرسل لأحد أبنائه طلباً معلّقاً ولا يعدّله، ويراجعه من له صلاحية الطلبات. طلبات
-- الزوار تُدرج بالدالة أدناه وحدها.
select app.set_rules('join_requests',
  $$app.can('requests', 'view')
    or (app.role() = 'parent' and parent_id = app.entity_id())$$,
  $$app.role() = 'parent' and source = 'parent' and parent_id = app.entity_id()
    and status = 'pending' and group_id is null and handled_by is null
    and app.parent_of(student_id)$$,
  $$app.can('requests', 'edit')$$);

revoke all on public."guardian_students", public."activities", public."join_requests" from anon;
grant select, insert, update
  on public."guardian_students", public."activities", public."join_requests" to authenticated;

-- كل طلب جديد يصل إشعاراً لصاحب المدرسة (دون اسم أو هاتف: الإشعار يمرّ بخدمة الدفع).
create or replace function app.notify_join_request() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  v_now bigint := (extract(epoch from clock_timestamp()) * 1000)::bigint;
  v_subject text;
begin
  if new.status <> 'pending' or new.deleted_at is not null then
    return null;
  end if;
  select s.name || coalesce(' — ' || l.name, '') into v_subject
    from subjects s left join levels l on l.id = s.level_id
   where s.id = new.subject_id;
  insert into notifications (id, created_at, updated_at, user_id, sender_id,
                             title, body, kind, entity, entity_id)
  select gen_random_uuid()::text, v_now, v_now, a.id, null, 'طلب تسجيل جديد',
         case when new.source = 'visitor' then 'زائر يطلب التسجيل في '
              else 'وليّ يطلب تسجيل ابنه في ' end || coalesce(v_subject, 'مادة'),
         'join_request', 'join_requests', new.id
    from user_accounts a
   where a.role = 'owner' and a.deleted_at is null;
  return null;
end
$$;
revoke all on function app.notify_join_request() from public;
drop trigger if exists trg_notify_join_request on public."join_requests";
create trigger trg_notify_join_request after insert on public."join_requests"
  for each row execute function app.notify_join_request();

-- ---------------------------------------------------------------------------
-- ما يراه الزائر بلا دخول (والوليّ): المواد بأسعارها، والأفواج الجارية بمواعيدها، ونشاطات المدير.
-- لا أسماء تلاميذ ولا أساتذة ولا أي بيانات أشخاص.
-- ---------------------------------------------------------------------------

create or replace function public.public_catalog() returns jsonb
language sql stable security definer set search_path = public as $$
  with open_groups as (
    select g.id, g.number, g.subject_id, g.monthly_price
      from groups g
     where g.deleted_at is null and g.archived_at is null
       and not (g.waiting_target is not null and not exists (
             select 1 from sessions se
              where se.group_id = g.id and se.deleted_at is null))
  )
  select jsonb_build_object(
    'school', coalesce((select value from settings
                         where key = 'school_name' and deleted_at is null), ''),
    'subjects', coalesce((
      select jsonb_agg(jsonb_build_object(
               'id', s.id,
               'name', s.name,
               'level', coalesce(l.name, ''),
               'price_min', coalesce(p.low, nullif(s.monthly_price, 0), 0),
               'price_max', coalesce(p.high, nullif(s.monthly_price, 0), 0))
             order by l.sort_order nulls last, s.name, s.id)
        from subjects s
        left join levels l on l.id = s.level_id
        left join (select subject_id, min(monthly_price) as low, max(monthly_price) as high
                     from open_groups where monthly_price > 0 group by subject_id) p
          on p.subject_id = s.id
       where s.deleted_at is null), '[]'::jsonb),
    'groups', coalesce((
      select jsonb_agg(jsonb_build_object(
               'subject_id', g.subject_id,
               'number', g.number,
               'slots', slots.items)
             order by g.subject_id, g.number, g.id)
        from open_groups g
        join lateral (
          select jsonb_agg(jsonb_build_object(
                   'weekday', t.weekday, 'start', t.start_minutes, 'end', t.end_minutes)
                 order by t.weekday, t.start_minutes) as items
            from group_slots t
           where t.group_id = g.id and t.deleted_at is null) slots
          on slots.items is not null), '[]'::jsonb),
    'activities', coalesce((
      select jsonb_agg(jsonb_build_object(
               'id', a.id, 'title', a.title, 'body', a.body,
               'date', a.event_date, 'image', a.image)
             order by a.created_at desc, a.id)
        from (select * from activities where deleted_at is null
               order by created_at desc, id limit 20) a), '[]'::jsonb))
$$;
revoke all on function public.public_catalog() from public;
grant execute on function public.public_catalog() to anon, authenticated;

-- طلب زائر. يعيد: ok، أو subject / phone (بيانات غير مقبولة)، أو busy (طلبات كثيرة).
create or replace function public.submit_visit_request(
  p_subject_id text, p_name text, p_phone text, p_note text
) returns text
language plpgsql security definer set search_path = public as $$
declare
  v_now bigint := (extract(epoch from clock_timestamp()) * 1000)::bigint;
  v_phone text;
begin
  if not exists (select 1 from subjects where id = p_subject_id and deleted_at is null) then
    return 'subject';
  end if;
  v_phone := regexp_replace(
    translate(coalesce(p_phone, ''), '٠١٢٣٤٥٦٧٨٩۰۱۲۳۴۵۶۷۸۹', '01234567890123456789'),
    '[^0-9+]', '', 'g');
  v_phone := regexp_replace(v_phone, '^(\+213|00213)', '0');
  if v_phone !~ '^0[567][0-9]{8}$' then
    return 'phone';
  end if;

  -- طلبات الزوار تُدرج واحداً واحداً فلا يتجاوز المتزامنُ منها الحدّ.
  perform pg_advisory_xact_lock(hashtext('submit_visit_request'));
  if exists (select 1 from join_requests
              where source = 'visitor' and phone = v_phone and subject_id = p_subject_id
                and status = 'pending' and deleted_at is null) then
    return 'ok';
  end if;
  if (select count(*) from join_requests
       where source = 'visitor' and phone = v_phone
         and status = 'pending' and deleted_at is null) >= 3
     or (select count(*) from join_requests
          where source = 'visitor' and created_at > v_now - 3600000) >= 30
     or (select count(*) from join_requests
          where source = 'visitor' and status = 'pending' and deleted_at is null) >= 300 then
    return 'busy';
  end if;

  insert into join_requests (id, created_at, updated_at, source, subject_id, contact_name,
                             phone, note, status)
  values (gen_random_uuid()::text, v_now, v_now, 'visitor', p_subject_id,
          left(btrim(coalesce(p_name, '')), 80), v_phone,
          left(btrim(coalesce(p_note, '')), 300), 'pending');
  return 'ok';
end
$$;
revoke all on function public.submit_visit_request(text, text, text, text) from public;
grant execute on function public.submit_visit_request(text, text, text, text) to anon, authenticated;
