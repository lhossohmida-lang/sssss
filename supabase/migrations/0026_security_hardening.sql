-- قواعد أدق لصلاحيات الخادم: ما يكتبه كل دور وما يقرؤه، وملفات التخزين، ودوال الزائر.
--
-- إضافات فقط: دوال ومشغّلات وقواعد وجدولان داخليان في مخطط `app`. لا يُحذف جدول ولا عمود ولا سجل. كله آمن عند
-- التكرار، ويعمل بعد 0025 أو دونه (لا يعيد تعريف حارس جدول sessions).
--
-- مبدأ الحراس هنا: ما لا يحق للحساب تغييره يبقى على قيمته القديمة بصمت بدل أن تُرفض العملية، فلا يتعطل صف صحيح
-- أرسله جهاز بنسخة قديمة منه. الرفض (42501) لما لا ترسله التطبيقات أبداً.

-- ---------------------------------------------------------------------------
-- 1. الامتيازات: العروض للقراءة وحدها، ولا شيء للزائر غير دواله
-- ---------------------------------------------------------------------------

do $$
declare
  t text;
begin
  foreach t in array array['teacher_cards', 'group_cards', 'chat_user_accounts'] loop
    execute format('revoke all on public.%I from public, anon, authenticated', t);
    execute format('grant select on public.%I to authenticated', t);
    execute format('alter view public.%I set (security_barrier = true)', t);
  end loop;

  -- الأجهزة تضيف وتحدّث، والحذف ناعم: لا حذف فعلياً ولا تفريغ لأحد (تسجيل جهاز الإشعارات يُلغى بحذفه).
  for t in select tablename from pg_tables where schemaname = 'public' and tableowner = current_user loop
    execute format('revoke all on public.%I from public, anon', t);
    execute format('revoke delete, truncate, references, trigger on public.%I from authenticated', t);
  end loop;
  grant delete on public.push_installations to authenticated;
end
$$;

revoke all on sequence public.sync_seq from public, anon, authenticated;
grant usage, select on sequence public.sync_seq to authenticated;

revoke all on function public.sync_stamp() from public, anon, authenticated;
revoke all on function public.school_epoch() from public, anon;
revoke all on function public.login_by_name_ready() from public, anon;
revoke all on function public.register_event_hold(text, text, text) from public, anon;
revoke all on function public.cancel_event_hold(text, text) from public, anon;
revoke all on function public.event_seats_left(text[]) from public, anon;

-- ما يُنشأ بعد هذا الملف مغلق حتى يُمنح صراحةً في ترحيله (كما تفعل كل الترحيلات هنا).
alter default privileges in schema public revoke all on tables from anon, authenticated;
alter default privileges in schema public revoke all on sequences from anon, authenticated;
alter default privileges in schema public revoke all on functions from anon, authenticated;

-- ---------------------------------------------------------------------------
-- 2. حساب نشط شرط لكل جدول
-- ---------------------------------------------------------------------------

-- قاعدة مقيِّدة تُجمع مع قواعد كل جدول: من لا حساب نشطاً له لا يقرأ ولا يكتب. يُستثنى جدول الحسابات (يقرأ صاحب
-- الحساب المعطَّل صفّه فيعرف جهازه أنه عُطّل ويخرج)، وإلغاء تسجيل جهاز الإشعارات.
do $$
declare
  t text;
begin
  for t in
    select c.relname from pg_class c
     where c.relnamespace = 'public'::regnamespace and c.relkind = 'r'
       and exists (select 1 from pg_policy p where p.polrelid = c.oid)
       and c.relname not in ('user_accounts', 'push_installations')
  loop
    execute format('drop policy if exists p_active on public.%I', t);
    execute format(
      'create policy p_active on public.%I as restrictive for all to authenticated '
      'using ((select app.role()) is not null) with check ((select app.role()) is not null)', t);
  end loop;
end
$$;
drop policy if exists p_active_insert on public.push_installations;
create policy p_active_insert on public.push_installations as restrictive
  for insert to authenticated with check ((select app.role()) is not null);
drop policy if exists p_active_update on public.push_installations;
create policy p_active_update on public.push_installations as restrictive
  for update to authenticated using ((select app.role()) is not null);

-- ---------------------------------------------------------------------------
-- 3. ختم المزامنة: وقت التعديل لا يسبق وقت الخادم
-- ---------------------------------------------------------------------------

-- «آخر تعديل يفوز» كما كان. وقت تعديل يسبق ساعة الخادم بأكثر من يوم (ساعة جهاز خاطئة) يُحفظ بوقت الخادم، وصف
-- محفوظ بوقت كهذا يقبل أي تعديل بعده. وما يرسله الأستاذ والوليّ لا يسبق وقت الخادم أبداً، فتعديل الإدارة بعده ينفذ.
create or replace function public.sync_stamp()
returns trigger language plpgsql as $$
declare
  v_now bigint;
begin
  if current_user = 'authenticated' then
    v_now := (extract(epoch from clock_timestamp()) * 1000)::bigint;
    if tg_op = 'UPDATE' and new.updated_at < old.updated_at
       and old.updated_at <= v_now + 86400000 then
      return null;
    end if;
    if new.updated_at > v_now
       and (new.updated_at > v_now + 86400000 or app.role() in ('teacher', 'parent')) then
      new.updated_at := v_now;
    end if;
  elsif tg_op = 'UPDATE' and new.updated_at < old.updated_at then
    return null;
  end if;
  new.synced_at := nextval('public.sync_seq');
  return new;
end
$$;

-- معرّف السجل ثابت: روابط بقية الجداول عليه.
create or replace function app.keep_id() returns trigger
language plpgsql as $$
begin
  if current_user = 'authenticated' then
    new.id := old.id;
  end if;
  return new;
end
$$;

do $$
declare
  t text;
begin
  for t in
    select c.relname from pg_class c join pg_attribute a
        on a.attrelid = c.oid and a.attname = 'id' and not a.attisdropped
     where c.relnamespace = 'public'::regnamespace and c.relkind = 'r'
       and exists (select 1 from pg_trigger g where g.tgrelid = c.oid and g.tgname = 'trg_sync_stamp')
  loop
    execute format('drop trigger if exists trg_keep_id on public.%I', t);
    execute format(
      'create trigger trg_keep_id before update on public.%I for each row '
      'when (new.id is distinct from old.id) execute function app.keep_id()', t);
  end loop;
end
$$;

-- ---------------------------------------------------------------------------
-- 4. الحسابات وسجل العمليات والإشعارات
-- ---------------------------------------------------------------------------

-- بريد مستخدم الدخول نفسه في خدمة الدخول (null دونها، كما في الاختبارات).
create or replace function app.auth_email(p_uid text) returns text
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare
  v_email text;
begin
  if to_regclass('auth.users') is null then
    return null;
  end if;
  execute 'select email from auth.users where id::text = $1' into v_email using p_uid;
  return v_email;
end
$$;

create or replace function app.account_role(p_uid text) returns text
language sql stable security definer set search_path = public, pg_temp as $$
  select a.role from user_accounts a where a.id = p_uid and a.deleted_at is null
$$;

-- دور الحساب يحدده صاحب المدرسة. وصاحب الحساب يسجّل على صفّه أنه غيّر كلمة سره، وبريد دخوله إن غيّرته خدمة
-- الدخول؛ أما اسمه وبقية صفّه فمن الإدارة.
create or replace function app.guard_account_row() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if app.uid() is null or app.is_owner() then
    return new;
  end if;
  if new.role is distinct from old.role then
    raise exception 'لا يتغير دور الحساب' using errcode = '42501';
  end if;
  new.created_at := old.created_at;
  if old.id = app.uid() then
    new.display_name := old.display_name;
    new.deleted_at := old.deleted_at;
    if new.email is distinct from old.email
       and new.email is distinct from app.auth_email(old.id) then
      new.email := old.email;
    end if;
  end if;
  return new;
end
$$;
drop trigger if exists trg_guard_account_row on public.user_accounts;
create trigger trg_guard_account_row before update on public.user_accounts
  for each row execute function app.guard_account_row();

-- اسم المنفّذ في سجل العمليات هو اسم حسابه المسجَّل.
create or replace function app.stamp_audit_actor() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  v_name text;
begin
  if app.uid() is null or new.user_id is distinct from app.uid() then
    return new;
  end if;
  select nullif(btrim(a.display_name), '') into v_name
    from user_accounts a where a.id = new.user_id;
  new.user_name := coalesce(v_name, new.user_name);
  return new;
end
$$;
drop trigger if exists trg_stamp_audit_actor on public.audit_log;
create trigger trg_stamp_audit_actor before insert on public.audit_log
  for each row execute function app.stamp_audit_actor();

-- سطور دفتر الديون في السجل لصاحب المدرسة وحده، كالدفتر نفسه (0008).
select app.set_rules('audit_log',
  $$((select app.can('audit', 'view'))
      and (entity <> 'staff_debts' or (select app.is_owner())))
    or user_id = app.uid()$$,
  $$app.role() is not null and user_id = app.uid()$$,
  null);

-- الإشعار: الأستاذ والعامل يخبران صاحب المدرسة، ومن يراجع الطلبات يخبر أصحابها.
select app.set_rules('notifications',
  'user_id = app.uid() or sender_id = app.uid()',
  $$app.role() is not null and sender_id = app.uid()
    and (app.can('requests', 'edit') or app.account_role(user_id) = 'owner')$$,
  'user_id = app.uid()');

-- صاحب الإشعار يعلّمه مقروءاً أو يحذفه، ولا يتغير نصه.
create or replace function app.keep_notification() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  kept notifications%rowtype;
begin
  if app.uid() is null then
    return new;
  end if;
  kept := old;
  kept.read_at := new.read_at;
  kept.deleted_at := new.deleted_at;
  kept.updated_at := new.updated_at;
  return kept;
end
$$;
drop trigger if exists trg_keep_notification on public.notifications;
create trigger trg_keep_notification before update on public.notifications
  for each row execute function app.keep_notification();

-- رسائل بيانات الدخول في الطابور لمن يرسل الرسائل أو يعيدها، ومن وضعها؛ وبقية الرسائل لمن له العرض.
select app.set_rules('sms_queue',
  $$((select app.can('sms', 'view'))
      and (kind not in ('account_created', 'password_reset')
        or (select app.can('sms', 'use')) or (select app.can('sms', 'edit'))))
    or created_by = app.uid()$$,
  'app.is_staff() and created_by = app.uid()',
  $$app.can('sms', 'use') or app.can('sms', 'edit')$$);

-- ---------------------------------------------------------------------------
-- 5. المحادثات والملاحظات
-- ---------------------------------------------------------------------------

-- منشئ الغرفة يرى أعضاءها، فيضيف نفسه ومن يراسله: «إضافة أو تحديث» تشترط أن يرى الحساب الصف الذي يضيفه.
alter policy p_select on public.chat_members
  using (app.can('chat', 'view') or app.can('chat', 'edit')
    or app.is_room_member(room_id) or app.created_room(room_id));

-- الرسالة لمرسلها وغرفتها: لا ينتقل أيّهما، ونصّها ومرفقها لمرسلها وحده، والمحذوفة لا يعيدها إلا المشرف.
create or replace function app.keep_chat_message() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if app.uid() is null then
    return new;
  end if;
  new.room_id := old.room_id;
  new.sender_id := old.sender_id;
  new.sender_role := old.sender_role;
  new.created_at := old.created_at;
  if old.sender_id is distinct from app.uid() then
    new.content := old.content;
    new.attachment_url := old.attachment_url;
    new.attachment_name := old.attachment_name;
    new.attachment_type := old.attachment_type;
    new.attachment_local_path := old.attachment_local_path;
  end if;
  if old.deleted_at is not null
     and not (app.can('chat', 'edit') or app.can('chat', 'delete')) then
    new.deleted_at := old.deleted_at;
  end if;
  return new;
end
$$;
drop trigger if exists trg_keep_chat_message on public.chat_messages;
create trigger trg_keep_chat_message before update on public.chat_messages
  for each row execute function app.keep_chat_message();

-- حارس الملاحظات كما في 0021، وقواعد الإضافة فيه لملاحظة جديدة فعلاً: الجهاز يرسل «إضافة أو تحديث»، فالملاحظة
-- المحفوظة (يعلّمها الوليّ مقروءة) يفحصها فرع التعديل وحده.
create or replace function app.guard_student_note() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  v_now bigint := (extract(epoch from clock_timestamp()) * 1000)::bigint;
  v_day bigint;
  today_count int;
begin
  if tg_op = 'INSERT' and exists (select 1 from student_notes n where n.id = new.id) then
    return new;
  end if;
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

-- الملاحظة تبقى كما كُتبت: ما يتغير بعد إرسالها هو القراءة والإخفاء والحذف (الحارس أعلاه يحدد لمن).
create or replace function app.keep_student_note() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if app.uid() is null then
    return new;
  end if;
  if tg_op = 'INSERT' then
    if app.role() = 'teacher' then
      -- من الأستاذ: فارغان في ملاحظة جديدة، وكما حُفظا في ملاحظة يرسلها من جديد.
      select n.read_at, n.hidden_at into new.read_at, new.hidden_at
        from student_notes n where n.id = new.id;
    end if;
    return new;
  end if;
  new.created_at := old.created_at;
  new.kind := old.kind;
  new.body := old.body;
  new.group_id := old.group_id;
  new.class_id := old.class_id;
  return new;
end
$$;
-- الاسم بعد trg_guard_student_note أبجدياً: يعمل الحارس أولاً.
drop trigger if exists trg_keep_student_note on public.student_notes;
create trigger trg_keep_student_note before insert or update on public.student_notes
  for each row execute function app.keep_student_note();

-- ---------------------------------------------------------------------------
-- 6. الحذف النهائي وإعادة ما حُذف
-- ---------------------------------------------------------------------------

-- خلاصة كل سجل مُحي، ليعود التراجع به كما كان. داخلي لا يبلغه أي حساب.
do $$
begin
  if to_regclass('app.purged_records') is null then
    create table app.purged_records (
      entity text not null,
      target_id text not null,
      snapshot jsonb,
      purged_at timestamptz not null default now(),
      primary key (entity, target_id)
    );
    -- ما حُذف قبل هذا الملف لا خلاصة له (من يعيده: app.may_restore).
    insert into app.purged_records (entity, target_id)
      select distinct d.entity, d.target_id from public.deleted_records d;
  end if;
end
$$;
alter table app.purged_records enable row level security;
revoke all on app.purged_records from public, anon, authenticated;

-- إعادة تعيين المدرسة (0009) تفرّغ جداول public كلها: تُفرَّغ الخلاصات معها.
create or replace function app.clear_purged_records() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  delete from app.purged_records;
  return null;
end
$$;
drop trigger if exists trg_clear_purged_records on public.deleted_records;
create trigger trg_clear_purged_records after truncate on public.deleted_records
  for each statement execute function app.clear_purged_records();

-- السجل كله عدا أوقات المزامنة: ما تغيّره المزامنة نفسها بين الحذف والتراجع.
create or replace function app.purge_snapshot(tbl text, rec jsonb) returns jsonb
language sql immutable as $$
  select case when tbl in ('attendance', 'payments', 'teacher_payments')
    then rec - 'updated_at' - 'synced_at' - 'deleted_at' end
$$;

-- كما في 0016، والأستاذ لا يمحو غياباً رخّصته الإدارة ولا يمسّ أثر حضور فوج غيره.
create or replace function app.may_purge(tbl text, rid text) returns boolean
language sql stable security definer set search_path = public, pg_temp as $$
  select case tbl
    when 'attendance' then
      app.can('attendance', 'edit') or app.can('attendance', 'delete')
      or app.can('scanner', 'use')
      or (app.role() = 'teacher'
          and not exists (
            select 1 from attendance a
             where a.id = rid
               and (a.status = 'excused'
                 or not app.teaches_group(app.session_group(a.session_id))))
          and not exists (
            select 1 from app.purged_records p
             where p.entity = 'attendance' and p.target_id = rid
               and p.snapshot is not null
               and not coalesce(app.teaches_group(
                     app.session_group(p.snapshot ->> 'session_id')), false)))
    when 'payments' then app.can('payments', 'delete')
    when 'teacher_payments' then app.can('payouts', 'delete')
    else false
  end
$$;

create or replace function app.apply_deleted_record() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if auth.uid() is not null and not app.may_purge(new.entity, new.target_id) then
    raise exception 'لا صلاحية لحذف هذا السجل نهائياً' using errcode = '42501';
  end if;
  if new.entity not in ('attendance', 'payments', 'teacher_payments') then
    raise exception 'لا يُحذف من هذا الجدول نهائياً' using errcode = '42501';
  end if;
  if new.deleted_at is null then
    execute format(
      'insert into app.purged_records (entity, target_id, snapshot) '
      'select $2, t.id, app.purge_snapshot($2, to_jsonb(t)) from public.%I t where t.id = $1 '
      'on conflict (entity, target_id) do update '
      'set snapshot = excluded.snapshot, purged_at = now()', new.entity)
      using new.target_id, new.entity;
    execute format('delete from public.%I where id = $1', new.entity)
      using new.target_id;
  end if;
  return null;
end
$$;

-- الأثر باسم من حذف. وأثر يرسله أستاذ لحضور لم يصل الخادم قط (سُجّل ومُسح دون اتصال) يُحفظ ملغى: لا شيء يُمحى به.
create or replace function app.guard_deleted_record() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if app.uid() is null then
    return new;
  end if;
  if new.deleted_at is null then
    new.deleted_by := app.uid();
    if app.role() = 'teacher' and new.entity = 'attendance'
       and not exists (select 1 from attendance a where a.id = new.target_id)
       and not exists (select 1 from app.purged_records p
                        where p.entity = new.entity and p.target_id = new.target_id) then
      new.deleted_at := new.updated_at;
    end if;
  end if;
  return new;
end
$$;
drop trigger if exists trg_guard_deleted_record on public.deleted_records;
create trigger trg_guard_deleted_record before insert or update on public.deleted_records
  for each row execute function app.guard_deleted_record();

-- التراجع عن حذف نهائي: السجل نفسه الذي مُحي هنا، ومن له تعديل الجدول يعيده بتعديله. وما لا خلاصة له من المال
-- يعيده من له التعديل، ومن الحضور تعيده الإدارة (الأستاذ يسجّل حضور فوجه من جديد بقاعدته).
create or replace function app.may_restore(tbl text, rid text, rec jsonb) returns boolean
language sql stable security definer set search_path = public, pg_temp as $$
  select app.may_purge(tbl, rid)
    and exists (
      select 1 from deleted_records d
       where d.entity = tbl and d.target_id = rid and d.deleted_at is not null)
    and exists (
      select 1 from app.purged_records p
       where p.entity = tbl and p.target_id = rid
         and ((p.snapshot is null and tbl = 'attendance' and app.is_staff())
           or p.snapshot = app.purge_snapshot(tbl, rec)
           or app.can(case tbl when 'teacher_payments' then 'payouts' else tbl end, 'edit')))
$$;

-- ---------------------------------------------------------------------------
-- 7. حضور الأفواج والنتائج والطلبات
-- ---------------------------------------------------------------------------

-- يوم المدرسة: تاريخ اليوم في الجزائر كما تكتبه التطبيقات (الخادم على توقيت UTC، فيومه يتأخر ساعة).
create or replace function app.school_day() returns date
language sql stable set search_path = '' as $$
  select (now() at time zone 'Africa/Algiers')::date
$$;

-- حان يوم الحصة: الأستاذ لا يسجّل حضوراً قبله.
create or replace function app.session_day_came(sid text) returns boolean
language sql stable security definer set search_path = public, pg_temp as $$
  select exists (select 1 from sessions s where s.id = sid and s.date::date <= app.school_day())
$$;

-- التلميذ من فوج الحصة (ولو غادره) أو ضيفها.
create or replace function app.student_in_session(sid text, stu text) returns boolean
language sql stable security definer set search_path = public, pg_temp as $$
  select exists (
      select 1 from sessions s join group_students gs on gs.group_id = s.group_id
       where s.id = sid and gs.student_id = stu)
    or exists (
      select 1 from session_guests g where g.session_id = sid and g.student_id = stu)
$$;

create or replace function app.student_in_group(gid text, stu text) returns boolean
language sql stable security definer set search_path = public, pg_temp as $$
  select exists (
    select 1 from group_students gs where gs.group_id = gid and gs.student_id = stu)
$$;

-- غياب رخّصته الإدارة محفوظ على الخادم.
create or replace function app.is_excused(rid text) returns boolean
language sql stable security definer set search_path = public, pg_temp as $$
  select exists (
    select 1 from attendance a
     where a.id = rid and a.status = 'excused' and a.deleted_at is null)
$$;

select app.set_rules('attendance',
  $$app.can('attendance', 'view')
    or app.teaches_group(app.session_group(session_id))
    or app.parent_of(student_id)$$,
  $$app.can('attendance', 'add') or app.can('scanner', 'use')
    or (app.teaches_group(app.session_group(session_id))
        and status <> 'excused'
        and app.session_day_came(session_id)
        and app.student_in_session(session_id, student_id))
    or app.may_restore('attendance', id, to_jsonb(attendance))$$,
  $$app.can('attendance', 'edit') or app.can('scanner', 'use')
    or app.teaches_group(app.session_group(session_id))$$,
  $$app.can('attendance', 'edit') or app.can('scanner', 'use')
    or (app.teaches_group(app.session_group(session_id))
        and (status <> 'excused' or app.is_excused(id)))$$);

-- الأستاذ يغيّر حالة الحضور لا صاحبه ولا حصته، والغياب الذي رخّصته الإدارة يبقى مرخَّصاً (قرار 44).
create or replace function app.guard_teacher_attendance_row() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if app.role() is distinct from 'teacher' then
    return new;
  end if;
  new.session_id := old.session_id;
  new.student_id := old.student_id;
  if old.status = 'excused' and old.deleted_at is null then
    if new.status = 'excused' then
      return null;
    end if;
    new.status := old.status;
    new.scanned_at := old.scanned_at;
    new.method := old.method;
    new.attended_group_id := old.attended_group_id;
    new.deleted_at := old.deleted_at;
  end if;
  return new;
end
$$;
drop trigger if exists trg_guard_teacher_attendance_row on public.attendance;
create trigger trg_guard_teacher_attendance_row before update on public.attendance
  for each row execute function app.guard_teacher_attendance_row();

-- المدفوعات ودفعات الأساتذة: القواعد نفسها كما في 0016، والإعادة بعد الحذف النهائي بالقاعدة أعلاه.
select app.set_rules('payments',
  $$app.can('payments', 'view') or app.parent_of(student_id)$$,
  $$(app.can('receive_money', 'use') and received_by = app.uid())
    or app.may_restore('payments', id, to_jsonb(payments))$$,
  $$app.can('payments', 'edit') or app.can('payments', 'delete')$$,
  $$(deleted_at is null and app.can('payments', 'edit'))
    or (deleted_at is not null and app.can('payments', 'delete'))$$);

select app.staff_rules('teacher_payments', 'payouts',
  $$app.role() = 'teacher' and teacher_id = app.entity_id()$$,
  $$app.may_restore('teacher_payments', id, to_jsonb(teacher_payments))$$);

-- النتيجة لتلميذ من الفوج.
select app.set_rules('grades',
  $$app.can('students', 'view') or app.teaches_group(group_id)
    or app.parent_of(student_id)$$,
  $$app.is_owner()
    or (app.teaches_group(group_id) and app.student_in_group(group_id, student_id))$$,
  $$app.teaches_group(group_id) or app.is_owner()$$,
  $$app.is_owner()
    or (app.teaches_group(group_id) and app.student_in_group(group_id, student_id))$$);

-- طلب الأستاذ عن حصة من فوجه نفسه.
select app.set_rules('session_requests',
  $$app.can('requests', 'view')
    or (app.role() = 'teacher' and teacher_id = app.entity_id())$$,
  $$app.role() = 'teacher' and teacher_id = app.entity_id()
    and app.teaches_group(group_id)
    and status = 'pending' and reviewed_by is null
    and (session_id is null
      or coalesce(app.session_group(session_id), group_id) = group_id)$$,
  $$app.can('requests', 'edit')$$);

-- الأستاذ لا يغيّر رقم الحصة في دورتها ولا يعيد فتح حصة أُغلقت (بجانب حارس المواعيد في 0025).
create or replace function app.keep_teacher_session() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if app.role() is distinct from 'teacher' then
    return new;
  end if;
  new.session_number := old.session_number;
  new.created_at := old.created_at;
  new.closed_at := coalesce(old.closed_at, new.closed_at);
  return new;
end
$$;
drop trigger if exists trg_keep_teacher_session on public.sessions;
create trigger trg_keep_teacher_session before update on public.sessions
  for each row execute function app.keep_teacher_session();

-- طلبات تسجيل الوليّ: بطول معقول، ولا أكثر من 30 طلباً ينتظر للحساب الواحد.
create or replace function app.guard_join_request() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if app.role() is distinct from 'parent' then
    return new;
  end if;
  new.contact_name := left(new.contact_name, 80);
  new.phone := left(new.phone, 20);
  new.note := left(new.note, 300);
  if (select count(*) from join_requests r
       where r.parent_id = new.parent_id and r.id <> new.id
         and r.status = 'pending' and r.deleted_at is null) >= 30 then
    raise exception 'طلبات كثيرة تنتظر المراجعة' using errcode = '42501';
  end if;
  return new;
end
$$;
drop trigger if exists trg_guard_join_request on public.join_requests;
create trigger trg_guard_join_request before insert on public.join_requests
  for each row execute function app.guard_join_request();

-- ---------------------------------------------------------------------------
-- 8. أقسام المدرسة الخاصة: كل أستاذ في حصصه
-- ---------------------------------------------------------------------------

-- حصة القسم للأستاذ: أستاذها، أو بديله فيها، أو صاحب خانتها في البرنامج الآن.
create or replace function app.own_class_session(sid text) returns boolean
language sql stable security definer set search_path = public, pg_temp as $$
  select app.role() = 'teacher' and exists (
    select 1 from class_sessions s
     where s.id = sid
       and (s.teacher_id = app.entity_id()
         or s.substitute_teacher_id = app.entity_id()
         or exists (
           select 1 from class_periods p
            where p.id = s.period_id and p.deleted_at is null
              and p.teacher_id = app.entity_id())))
$$;

create or replace function app.class_session_day_came(sid text) returns boolean
language sql stable security definer set search_path = public, pg_temp as $$
  select exists (select 1 from class_sessions s where s.id = sid and s.date::date <= app.school_day())
$$;

create or replace function app.student_in_class(cid text, stu text) returns boolean
language sql stable security definer set search_path = public, pg_temp as $$
  select exists (
    select 1 from class_students cs where cs.class_id = cid and cs.student_id = stu)
$$;

select app.staff_rules('class_sessions', 'classes',
  'app.teaches_class(class_id) or app.parent_in_class(class_id)',
  $$app.teaches_class(class_id) and teacher_id = app.entity_id()$$,
  'app.teaches_class(class_id) and app.own_class_session(id)');

select app.staff_rules('class_attendance', 'classes',
  'app.teaches_class(app.class_of_session(session_id)) or app.parent_of(student_id)',
  $$app.teaches_class(app.class_of_session(session_id))
    and app.own_class_session(session_id)
    and app.class_session_day_came(session_id)
    and app.student_in_class(app.class_of_session(session_id), student_id)$$,
  $$app.teaches_class(app.class_of_session(session_id))
    and app.own_class_session(session_id)$$);

-- مادة خانة القسم إن كانت للأستاذ يوم [day]: خانته الآن، أو كانت له ثم تغيّرت قبل أن يصل ما سجّله دون اتصال. سطر
-- الإدارة في السجل يحفظ ما كانت عليه؛ فإن وصل التغيير ولم يصل سطره بعد (انقطع الإرسال بينهما) كفى أن الحصة سبقته.
create or replace function app.own_slot_subject(pid text, day date) returns text
language sql stable security definer set search_path = public, pg_temp as $$
  with lines as materialized (
    select l.created_at, l."before"::jsonb as was
      from audit_log l join user_accounts a on a.id = l.user_id
     where l.entity = 'class_periods' and l.entity_id = pid and a.role in ('owner', 'worker'))
  select coalesce(
    (select p.subject_id from class_periods p
      where p.id = pid and p.deleted_at is null and p.teacher_id = app.entity_id()),
    (select x.was ->> 'subject_id' from lines x
      where x.was ->> 'teacher_id' = app.entity_id()
        and (to_timestamp(x.created_at / 1000.0) at time zone 'Africa/Algiers')::date >= day
      order by x.created_at limit 1),
    (select p.subject_id from class_periods p
      where p.id = pid and p.deleted_at is null
        and (to_timestamp(p.updated_at / 1000.0) at time zone 'Africa/Algiers')::date >= day
        and not exists (select 1 from lines x where x.created_at >= p.updated_at)))
$$;

-- الأستاذ ينشئ حصة خانته هو، ويسجّل انعقادها وحضوره ما دامت الإدارة لم تسجّلهما، ولا يعيّن بديلاً. وحصة لم يحن يومها
-- لا تنعقد. الجهاز يرسل «إضافة أو تحديث»، فتمرّ حصة محفوظة بفرع INSERT أيضاً: لا يُرفض إرسالها بعد أن تغيّر البرنامج.
create or replace function app.keep_teacher_class_session() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  v_kept class_sessions%rowtype;
  v_since date;
  v_subject text;
begin
  if app.role() is distinct from 'teacher' then
    return new;
  end if;
  if tg_op = 'INSERT' then
    select * into v_kept from class_sessions s where s.id = new.id;
    if found then
      -- موعدها ومادتها وأستاذها كما حُفظت؛ وما يسجّله الأستاذ يفحصه فرع UPDATE.
      v_kept.updated_at := new.updated_at;
      v_kept.held_at := new.held_at;
      v_kept.closed_at := new.closed_at;
      v_kept.teacher_status := new.teacher_status;
      v_kept.teacher_late_minutes := new.teacher_late_minutes;
      return v_kept;
    end if;
    -- التاريخ بصيغة التطبيق وحدها: عليها يقوم «حصة واحدة للخانة في اليوم».
    if new.date <> to_char(new.date::date, 'YYYY-MM-DD') then
      raise exception 'تاريخ حصة القسم غير صالح' using errcode = '42501';
    end if;
    -- كم يرجع الأستاذ ليسجّل: أسبوعان، وشهر متى كانت الخانة في البرنامج يومها (أجور الأقسام شهرية). والأقدم تُهمل ولا
    -- تُرفض: شاشته تنشئ الحصة بمجرد فتح ورقتها، ولو للاطلاع.
    select (to_timestamp(p.created_at / 1000.0) at time zone 'Africa/Algiers')::date into v_since
      from class_periods p where p.id = new.period_id;
    if new.date::date < greatest(app.school_day() - 31, least(app.school_day() - 14, v_since)) then
      return null;
    end if;
    v_subject := app.own_slot_subject(new.period_id, new.date::date);
    if v_subject is null then
      raise exception 'الأستاذ لا ينشئ حصة قسم خارج برنامجه' using errcode = '42501';
    end if;
    new.subject_id := v_subject;
    new.substitute_teacher_id := null;
    new.closed_at := null;
    if new.date::date > app.school_day() then
      new.held_at := null;
      new.teacher_status := 'scheduled';
      new.teacher_late_minutes := 0;
    end if;
    return new;
  end if;
  new.created_at := old.created_at;
  new.substitute_teacher_id := old.substitute_teacher_id;
  new.held_at := coalesce(old.held_at, new.held_at);
  new.closed_at := coalesce(old.closed_at, new.closed_at);
  if old.teacher_status <> 'scheduled' then
    new.teacher_status := old.teacher_status;
    new.teacher_late_minutes := old.teacher_late_minutes;
  end if;
  if old.date::date > app.school_day() then
    new.held_at := old.held_at;
    new.closed_at := old.closed_at;
    new.teacher_status := old.teacher_status;
    new.teacher_late_minutes := old.teacher_late_minutes;
  end if;
  return new;
end
$$;
-- بعد trg_guard_teacher_class_session أبجدياً.
drop trigger if exists trg_keep_teacher_class_session on public.class_sessions;
create trigger trg_keep_teacher_class_session before insert or update on public.class_sessions
  for each row execute function app.keep_teacher_class_session();

-- ما يسجّله الأستاذ من حضور القسم باسمه، ولا ينتقل السجل إلى تلميذ آخر ولا إلى حصة أخرى.
create or replace function app.guard_teacher_class_attendance() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if app.role() is distinct from 'teacher' then
    return new;
  end if;
  new.marked_by := app.uid();
  if tg_op = 'UPDATE' then
    new.session_id := old.session_id;
    new.student_id := old.student_id;
  end if;
  return new;
end
$$;
drop trigger if exists trg_guard_teacher_class_attendance on public.class_attendance;
create trigger trg_guard_teacher_class_attendance before insert or update on public.class_attendance
  for each row execute function app.guard_teacher_class_attendance();

-- ---------------------------------------------------------------------------
-- 9. الحذف دون صلاحية التعديل: يضع علامة الحذف وحدها
-- ---------------------------------------------------------------------------

-- معاملات المشغّل: وحدات الصلاحيات التي يكفي «تعديل» إحداها.
create or replace function app.keep_on_delete() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  m text;
  deletes boolean := false;
begin
  if app.uid() is null then
    return new;
  end if;
  foreach m in array tg_argv loop
    if app.can(m, 'edit') then
      return new;
    end if;
    deletes := deletes or app.can(m, 'delete');
  end loop;
  if deletes then
    new := jsonb_populate_record(old, jsonb_build_object(
      'deleted_at', new.deleted_at, 'updated_at', new.updated_at));
  end if;
  return new;
end
$$;

do $$
declare
  r record;
begin
  for r in
    select * from (values
      ('settings', 'settings', null), ('levels', 'settings', null),
      ('subjects', 'subjects', null), ('rooms', 'rooms', null),
      ('teacher_subjects', 'teachers', null), ('teachers', 'teachers', null),
      ('transport_lines', 'transport', null),
      ('students', 'students', null), ('parents', 'students', null),
      ('contacts', 'students', null), ('student_notes', 'students', null),
      ('groups', 'groups', null), ('group_slots', 'groups', null),
      ('group_students', 'groups', null),
      ('waiting_lists', 'waiting', null), ('waiting_entries', 'waiting', null),
      ('payments', 'payments', null),
      ('teacher_payouts', 'payouts', null), ('teacher_payments', 'payouts', null),
      ('teacher_pay_rules', 'payouts', null), ('class_teacher_payments', 'payouts', null),
      ('expense_categories', 'expenses', null), ('expenses', 'expenses', null),
      ('school_classes', 'classes', null), ('class_periods', 'classes', null),
      ('class_students', 'classes', null), ('class_sessions', 'classes', null),
      ('class_attendance', 'classes', null), ('class_fee_periods', 'classes', null),
      ('class_fee_payments', 'classes', null),
      ('school_events', 'events', null), ('event_participants', 'events', null),
      ('event_payments', 'events', null), ('event_expenses', 'events', null),
      ('activities', 'events', 'groups')
    ) as x(tbl, module, other)
  loop
    execute format('drop trigger if exists trg_keep_on_delete on public.%I', r.tbl);
    execute format(
      'create trigger trg_keep_on_delete before update on public.%I for each row '
      'when (new.deleted_at is not null) execute function app.keep_on_delete(%s)',
      r.tbl, concat_ws(', ', quote_literal(r.module), quote_literal(r.other)));
  end loop;
end
$$;

-- ---------------------------------------------------------------------------
-- 10. التخزين
-- ---------------------------------------------------------------------------

-- مسارات التطبيقات (photo_service وlogo_service وgroup_file_service والمحادثة):
--   photos: students/<معرّف>-<وقت>.jpg، teachers/<معرّف>-<وقت>.jpg، expenses/<معرّف>-<وقت>.jpg، school/logo-<وقت>.jpg
--   files:  groups/<الفوج>/<الملف>، chat/<الغرفة>/<الرسالة>
create or replace function app.photo_owner(object_name text) returns text
language sql immutable as $$
  select regexp_replace(split_part(object_name, '/', 2), '-[0-9]+[.][A-Za-z0-9]+$', '')
$$;

create or replace function app.can_read_object(bucket text, object_name text) returns boolean
language sql stable security definer set search_path = public, pg_temp as $$
  select case
    when app.role() is null then false
    when app.is_owner() then true
    when bucket = 'photos' then case split_part(object_name, '/', 1)
      when 'school' then true
      when 'students' then app.can('students', 'view') or app.can('attendance', 'view')
        or app.can('scanner', 'use')
        or app.teaches_student(app.photo_owner(object_name))
        or app.teaches_class_student(app.photo_owner(object_name))
        or app.parent_of(app.photo_owner(object_name))
      when 'teachers' then app.can('teachers', 'view') or app.can('scanner', 'use')
        or (app.role() = 'teacher' and app.photo_owner(object_name) = app.entity_id())
        or (app.role() = 'parent' and exists (
          select 1 from teacher_cards c where c.id = app.photo_owner(object_name)))
      when 'expenses' then app.can('expenses', 'view')
      else false
    end
    when bucket = 'files' then case split_part(object_name, '/', 1)
      when 'groups' then app.can('groups', 'view')
        or app.teaches_group(split_part(object_name, '/', 2))
        or app.parent_in_group(split_part(object_name, '/', 2))
      when 'chat' then app.can('chat', 'view') or app.can('chat', 'edit')
        or app.is_room_member(split_part(object_name, '/', 2))
      -- غيرهما لا يكتبه إلا صاحب المدرسة: ملف للجميع.
      else true
    end
    else false
  end
$$;

create or replace function app.can_write_object(bucket text, object_name text) returns boolean
language sql stable security definer set search_path = public, pg_temp as $$
  select case
    when app.role() is null then false
    when app.is_owner() then true
    when bucket = 'photos' then case split_part(object_name, '/', 1)
      when 'school' then app.can('settings', 'edit')
      when 'students' then app.can('students', 'add') or app.can('students', 'edit')
      when 'teachers' then app.can('teachers', 'add') or app.can('teachers', 'edit')
      when 'expenses' then app.can('expenses', 'add') or app.can('expenses', 'edit')
      else false
    end
    when bucket = 'files' then case split_part(object_name, '/', 1)
      when 'groups' then app.teaches_group(split_part(object_name, '/', 2))
      when 'chat' then app.can('chat', 'edit')
        or app.is_room_member(split_part(object_name, '/', 2))
      else false
    end
    else false
  end
$$;

-- قواعد المخزنين. مخطط `storage` في Supabase وحده؛ الاختبار ينشئ بديلاً له ثم يستدعيها.
create or replace function app.apply_storage_rules() returns void
language plpgsql as $$
begin
  if to_regclass('storage.objects') is null or to_regclass('storage.buckets') is null then
    return;
  end if;

  -- أنواع ما ترفعه التطبيقات. لا صفحات ولا نصوص برمجية.
  update storage.buckets
     set allowed_mime_types = array['image/jpeg', 'image/png', 'image/webp',
                                    'application/octet-stream']
   where id = 'photos';
  update storage.buckets
     set allowed_mime_types = array['application/pdf', 'image/jpeg', 'image/png', 'image/webp',
                                    'text/plain', 'application/octet-stream']
   where id = 'files';

  -- صاحب الملف يقرأ ما رفعه (تشترطه خدمة التخزين عند الرفع).
  drop policy if exists school_read on storage.objects;
  create policy school_read on storage.objects for select to authenticated
    using (bucket_id in ('photos', 'files')
      and (app.can_read_object(bucket_id, name)
        or (owner = auth.uid() and (select app.role()) is not null)));

  drop policy if exists school_photos_write on storage.objects;
  create policy school_photos_write on storage.objects for insert to authenticated
    with check (bucket_id = 'photos' and app.can_write_object(bucket_id, name));

  drop policy if exists school_photos_update on storage.objects;
  create policy school_photos_update on storage.objects for update to authenticated
    using (bucket_id = 'photos' and app.can_write_object(bucket_id, name))
    with check (bucket_id = 'photos' and app.can_write_object(bucket_id, name));

  drop policy if exists school_files_write on storage.objects;
  create policy school_files_write on storage.objects for insert to authenticated
    with check (bucket_id = 'files' and owner = auth.uid()
      and app.can_write_object(bucket_id, name));
end
$$;
revoke all on function app.apply_storage_rules() from public;
select app.apply_storage_rules();

-- ---------------------------------------------------------------------------
-- 11. استعادة كلمة السر: عدد محدود من المحاولات، وطلب واحد يصلح لكل حساب
-- ---------------------------------------------------------------------------

create table if not exists app.recovery_attempts (
  who text not null,
  bucket bigint not null,
  attempts int not null,
  primary key (who, bucket)
);
alter table app.recovery_attempts enable row level security;
revoke all on app.recovery_attempts from public, anon, authenticated;

-- عنوان الطالب كما تمرّره بوابة الخادم، مجزّأً (null دونها، كما في الاختبارات).
create or replace function app.client_key() returns text
language plpgsql stable set search_path = '' as $$
declare
  headers jsonb;
  addr text;
begin
  begin
    headers := nullif(current_setting('request.headers', true), '')::jsonb;
  exception when others then
    headers := null;
  end;
  addr := nullif(btrim(coalesce(
    headers ->> 'cf-connecting-ip',
    split_part(coalesce(headers ->> 'x-forwarded-for', ''), ',', 1))), '');
  return case when addr is null then null
    else 'ip:' || encode(sha256(convert_to(addr, 'UTF8')), 'hex') end;
end
$$;

-- يحسب محاولة لـ[p_who] في نافذة 10 دقائق ويعيد عددها فيها.
create or replace function app.count_recovery_attempt(p_who text) returns int
language plpgsql security definer set search_path = '' as $$
declare
  slot bigint := floor(extract(epoch from now()) / 600);
  used int;
begin
  delete from app.recovery_attempts t where t.bucket < slot - 1;
  insert into app.recovery_attempts as a (who, bucket, attempts)
  values (p_who, slot, 1)
  on conflict (who, bucket) do update set attempts = a.attempts + 1
  returning a.attempts into used;
  return used;
end
$$;

-- كما في 0020 (النتائج نفسها)، وفوقها: 20 محاولة لكل عنوان و100 محاولة لا تطابق حساباً للمدرسة كلها في 10 دقائق ثم
-- 'busy'، وعنوان المدرسة المرسَل إلى الدليل هو عنوان هذا الخادم متى عُرف.
create or replace function public.request_password_recovery(
  p_name text,
  p_phone text,
  p_school_url text
) returns text
language plpgsql security definer set search_path = '' as $$
declare
  wanted_name text := app.recovery_name(p_name);
  wanted_phone text := app.recovery_phone(p_phone);
  school_url text := rtrim(lower(btrim(coalesce(p_school_url, ''))), '/');
  own_url text;
  client text := app.client_key();
  account record;
  link record;
  token text;
  request uuid;
  recent int;
  missed int;
begin
  if wanted_name is null or wanted_phone is null or school_url !~ '^https://[a-z0-9]{20}\.supabase\.co$' then
    return 'no_match';
  end if;
  if client is not null and app.count_recovery_attempt(client) > 20 then
    return 'busy';
  end if;
  select coalesce(sum(t.attempts), 0) into missed from app.recovery_attempts t
   where t.who = 'missed' and t.bucket = floor(extract(epoch from now()) / 600);
  if missed >= 100 then
    return 'busy';
  end if;
  select substring(c.value from '^https://[a-z0-9]{20}\.supabase\.co') into own_url
    from app.push_config c where c.key = 'url';
  school_url := coalesce(own_url, school_url);
  select count(*) into recent from app.password_recovery r where r.created_at > now() - interval '10 minutes';
  if recent >= 20 then
    return 'busy';
  end if;
  select u.id, u.display_name, u.role into account
  from public.user_accounts u
  left join public.teachers t on u.role = 'teacher' and t.id = u.entity_id
  left join public.workers w on u.role = 'worker' and w.id = u.entity_id
  left join public.parents pa on u.role = 'parent' and pa.id = u.entity_id
  where u.deleted_at is null
    and u.email !~ '@disabled\.school\.local$'
    and app.recovery_name(u.display_name) = wanted_name
    and wanted_phone = case u.role
      when 'owner' then app.recovery_phone(split_part(u.email, '@', 1))
      when 'teacher' then app.recovery_phone(t.phone)
      when 'worker' then app.recovery_phone(w.phone)
      when 'parent' then app.recovery_phone(pa.phone)
    end
  order by case u.role when 'owner' then 0 when 'worker' then 1 when 'teacher' then 2 else 3 end
  limit 1;
  if not found then
    perform app.count_recovery_attempt('missed');
    return 'no_match';
  end if;
  if exists (
    select 1 from app.password_recovery r
    where r.account_id = account.id and r.used_at is null and r.created_at > now() - interval '10 minutes'
  ) then
    return 'already';
  end if;
  select l.url, l.anon_key into link from app.directory_link l where l.id;
  if not found or not exists (
    select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'net' and p.proname = 'http_post'
  ) then
    return 'unavailable';
  end if;
  token := replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', '');
  insert into app.password_recovery (account_id, token_hash)
  values (account.id, encode(sha256(convert_to(token, 'UTF8')), 'hex'))
  returning id into request;
  perform net.http_post(
    url := link.url || '/rest/v1/rpc/submit_recovery',
    headers := jsonb_build_object(
      'Content-Type', 'application/json',
      'apikey', link.anon_key
    ),
    body := jsonb_build_object(
      'p_school_url', school_url,
      'p_request_id', request,
      'p_token', token,
      'p_name', account.display_name,
      'p_role', account.role,
      'p_phone', wanted_phone
    ),
    timeout_milliseconds := 5000
  );
  return 'sent';
end $$;

-- كما في 0020، وفوقها: نجاح طلب يُبطل بقية طلبات الحساب نفسه، وتُغلق جلساته المفتوحة بكلمة السر القديمة.
create or replace function public.complete_password_recovery(
  p_request uuid,
  p_token text,
  p_password text
) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  pending record;
  account record;
  phone text;
  hashed text;
begin
  if char_length(coalesce(p_password, '')) < 8 then
    return jsonb_build_object('error', 'weak');
  end if;
  select r.id, r.account_id, r.token_hash, r.created_at, r.used_at into pending
  from app.password_recovery r where r.id = p_request for update;
  if not found
     or pending.used_at is not null
     or pending.created_at < now() - interval '7 days'
     or pending.token_hash <> encode(sha256(convert_to(coalesce(p_token, ''), 'UTF8')), 'hex') then
    return jsonb_build_object('error', 'invalid');
  end if;
  select u.id, u.email, u.role, u.display_name, u.entity_id into account
  from public.user_accounts u where u.id = pending.account_id and u.deleted_at is null;
  if not found then
    return jsonb_build_object('error', 'invalid');
  end if;
  if to_regclass('auth.users') is not null then
    if exists (
      select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
      where n.nspname = 'extensions' and p.proname = 'crypt'
    ) then
      execute 'select extensions.crypt($1, extensions.gen_salt(''bf''))' into hashed using p_password;
    elsif exists (
      select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
      where n.nspname = 'public' and p.proname = 'crypt'
    ) then
      execute 'select public.crypt($1, public.gen_salt(''bf''))' into hashed using p_password;
    else
      return jsonb_build_object('error', 'unavailable');
    end if;
    execute 'update auth.users set encrypted_password = $1 where id::text = $2'
      using hashed, account.id;
  end if;
  if to_regclass('auth.sessions') is not null then
    begin
      execute 'delete from auth.sessions where user_id::text = $1' using account.id;
    exception when others then
      null; -- تعذّر إغلاق الجلسات لا يُفشل الاستعادة
    end;
  end if;
  update public.user_accounts u
     set must_change_password = true,
         updated_at = greatest(u.updated_at + 1, (extract(epoch from clock_timestamp()) * 1000)::bigint)
   where u.id = account.id;
  update app.password_recovery r set used_at = now()
   where r.account_id = account.id and r.used_at is null;
  phone := case account.role
    when 'owner' then app.recovery_phone(split_part(account.email, '@', 1))
    when 'teacher' then (select app.recovery_phone(t.phone) from public.teachers t where t.id = account.entity_id)
    when 'worker' then (select app.recovery_phone(w.phone) from public.workers w where w.id = account.entity_id)
    when 'parent' then (select app.recovery_phone(pa.phone) from public.parents pa where pa.id = account.entity_id)
  end;
  return jsonb_build_object(
    'ok', true,
    'name', account.display_name,
    'email', account.email,
    'role', account.role,
    'phone', phone
  );
end $$;
revoke all on function public.request_password_recovery(text, text, text) from public, anon, authenticated;
revoke all on function public.complete_password_recovery(uuid, text, text) from public, anon, authenticated;
grant execute on function public.request_password_recovery(text, text, text) to anon, authenticated;
grant execute on function public.complete_password_recovery(uuid, text, text) to anon, authenticated;

-- ---------------------------------------------------------------------------
-- 12. الدوال الداخلية
-- ---------------------------------------------------------------------------

-- الدوال التي تعمل بصلاحية مالكها تبحث عن جداولها في public أولاً، والمخطط المؤقت آخراً.
do $$
declare
  f regprocedure;
begin
  for f in
    select p.oid::regprocedure from pg_proc p
     where p.prosecdef
       and p.pronamespace in ('public'::regnamespace, 'app'::regnamespace)
       and p.proowner = (select oid from pg_roles where rolname = current_user)
       and p.proconfig @> array['search_path=public']
  loop
    execute format('alter function %s set search_path = public, pg_temp', f);
  end loop;
end
$$;

-- مخطط app غير معروض في واجهة REST؛ القواعد والعروض تستدعي دواله باسم الحساب.
grant execute on all functions in schema app to authenticated;
revoke all on function app.apply_storage_rules() from authenticated;
revoke all on function app.count_recovery_attempt(text) from public, authenticated;
revoke all on function app.client_key() from public, authenticated;
revoke all on function app.recovery_name(text) from public, authenticated;
revoke all on function app.recovery_phone(text) from public, authenticated;
revoke all on function app.set_rules(text, text, text, text, text) from public, authenticated;
revoke all on function app.staff_rules(text, text, text, text, text) from public, authenticated;
