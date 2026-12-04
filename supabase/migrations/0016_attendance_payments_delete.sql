-- دفعة الطلبات R22–R33 على الخادم: الحضور في فوج آخر (R25)، وتاريخ بدء الدفعة (R24)، وتفاصيل وصل
-- الأستاذ (R22)، والحذف النهائي للمدفوعات والحضور (R27)، ورقم الهاتف لم يعد فريداً (R29).
--
-- المخطط نفسه مولَّد في 0001_schema.sql للخوادم الجديدة؛ هذا الملف للخوادم المنشورة قبله (يُطبَّق مرة
-- واحدة هناك). كله آمن عند التكرار. انشر الخادم به **قبل** وصول التطبيقات التي ترسل هذه الأعمدة.

-- نسخة احتياطية داخل القاعدة نفسها (لا تخرج منها) لكل جدول يمسّه هذا الترحيل، تُؤخذ مرة واحدة قبل أي
-- تغيير. لا يصل إليها أي حساب من التطبيقات.
create schema if not exists backup_0016;
revoke all on schema backup_0016 from public;
create table if not exists backup_0016.attendance as table public.attendance;
create table if not exists backup_0016.payments as table public.payments;
create table if not exists backup_0016.teacher_payments as table public.teacher_payments;
create table if not exists backup_0016.parents as table public.parents;

-- إضافات فقط: كل الأعمدة تقبل الفراغ، فلا يتغيّر أي سجل قائم.
alter table public."attendance" add column if not exists "attended_group_id" text;
alter table public."payments" add column if not exists "start_date" text;
alter table public."teacher_payments" add column if not exists "details" text;

-- رقم الهاتف للتواصل فقط: قد يشترك فيه إخوة.
drop index if exists public."idx_parents_phone";
create index if not exists "idx_parents_phone" on public."parents" (phone);

create table if not exists public."deleted_records" (
  "id" text not null,
  "created_at" bigint not null,
  "updated_at" bigint not null,
  "deleted_at" bigint,
  "entity" text not null,
  "target_id" text not null,
  "receipt_number" text,
  "deleted_by" text not null,
  "synced_at" bigint not null default 0,
  primary key ("id")
);
create index if not exists "idx_deleted_records_target" on public."deleted_records" (entity, target_id);
create index if not exists "idx_deleted_records_updated" on public."deleted_records" (updated_at);
create index if not exists "idx_deleted_records_synced" on public."deleted_records" (synced_at);
drop trigger if exists trg_sync_stamp on public."deleted_records";
create trigger trg_sync_stamp before insert or update on public."deleted_records"
  for each row execute function public.sync_stamp();

-- من يحق له حذف سجل من هذا الجدول نهائياً: من كان يحق له حذفه قبل (الحضور: من يعدّله).
create or replace function app.may_purge(tbl text, rid text) returns boolean
language sql stable security definer set search_path = public as $$
  select case tbl
    when 'attendance' then
      app.can('attendance', 'edit') or app.can('attendance', 'delete')
      or app.can('scanner', 'use')
      or (app.role() = 'teacher' and not exists (
            select 1 from attendance a
             where a.id = rid
               and not app.teaches_group(app.session_group(a.session_id))))
    when 'payments' then app.can('payments', 'delete')
    when 'teacher_payments' then app.can('payouts', 'delete')
    else false
  end
$$;

-- أثر حذف ملغى (تراجع) يسمح لصاحب صلاحية الحذف بإعادة السجل كما كان.
create or replace function app.restorable(tbl text, rid text) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from deleted_records d
     where d.entity = tbl and d.target_id = rid and d.deleted_at is not null)
    and app.may_purge(tbl, rid)
$$;

-- يمحو السجل حين يصل أثر حذفه. يرفض من لا صلاحية له.
create or replace function app.apply_deleted_record() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is not null and not app.may_purge(new.entity, new.target_id) then
    raise exception 'لا صلاحية لحذف هذا السجل نهائياً' using errcode = '42501';
  end if;
  if new.entity not in ('attendance', 'payments', 'teacher_payments') then
    raise exception 'لا يُحذف من هذا الجدول نهائياً' using errcode = '42501';
  end if;
  if new.deleted_at is null then
    execute format('delete from public.%I where id = $1', new.entity)
      using new.target_id;
  end if;
  return null;
end
$$;
drop trigger if exists trg_apply_deleted_record on public."deleted_records";
create trigger trg_apply_deleted_record after insert or update on public."deleted_records"
  for each row execute function app.apply_deleted_record();

-- جهاز متأخر يرسل سجلاً حُذف نهائياً: يُتجاهل فلا يعود.
create or replace function app.skip_purged() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if exists (
    select 1 from deleted_records d
     where d.entity = tg_table_name and d.target_id = new.id
       and d.deleted_at is null) then
    return null;
  end if;
  return new;
end
$$;
drop trigger if exists trg_skip_purged on public."attendance";
create trigger trg_skip_purged before insert on public."attendance"
  for each row execute function app.skip_purged();
drop trigger if exists trg_skip_purged on public."payments";
create trigger trg_skip_purged before insert on public."payments"
  for each row execute function app.skip_purged();
drop trigger if exists trg_skip_purged on public."teacher_payments";
create trigger trg_skip_purged before insert on public."teacher_payments"
  for each row execute function app.skip_purged();

-- الأثر لا يحوي بيانات السجل (معرّف ورقم وصل)، فيقرؤه كل حساب ليحذف نسخته المحلية. من يكتبه يفحصه
-- المشغّل أعلاه.
select app.set_rules('deleted_records',
  'true',
  $$app.role() <> 'parent'$$,
  $$app.role() <> 'parent'$$);
revoke all on public."deleted_records" from anon;
grant select, insert, update on public."deleted_records" to authenticated;

-- قواعد الإضافة تقبل أيضاً إعادة سجل أُلغي حذفه (القواعد نفسها كما في 0002 بهذه الزيادة).
select app.set_rules('attendance',
  $$app.can('attendance', 'view')
    or app.teaches_group(app.session_group(session_id))
    or app.parent_of(student_id)$$,
  $$app.can('attendance', 'add') or app.can('scanner', 'use')
    or (app.teaches_group(app.session_group(session_id))
        and status <> 'excused')
    or app.restorable('attendance', id)$$,
  $$app.can('attendance', 'edit') or app.can('scanner', 'use')
    or app.teaches_group(app.session_group(session_id))$$,
  $$app.can('attendance', 'edit') or app.can('scanner', 'use')
    or (app.teaches_group(app.session_group(session_id))
        and status <> 'excused')$$);

select app.set_rules('payments',
  $$app.can('payments', 'view') or app.parent_of(student_id)$$,
  $$(app.can('receive_money', 'use') and received_by = app.uid())
    or app.restorable('payments', id)$$,
  $$app.can('payments', 'edit') or app.can('payments', 'delete')$$,
  $$(deleted_at is null and app.can('payments', 'edit'))
    or (deleted_at is not null and app.can('payments', 'delete'))$$);

select app.staff_rules('teacher_payments', 'payouts',
  $$app.role() = 'teacher' and teacher_id = app.entity_id()$$,
  $$app.restorable('teacher_payments', id)$$);

do $$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime')
     and not exists (
       select 1 from pg_publication_tables
        where pubname = 'supabase_realtime' and schemaname = 'public'
          and tablename = 'deleted_records') then
    alter publication supabase_realtime add table public."deleted_records";
  end if;
end
$$;
