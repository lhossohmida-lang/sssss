-- «النشاطات والفعاليات» (NEXT_PLAN §2): فعاليات للتلاميذ (رحلات وخرجات وحفلات) بحقوقها ومشاركيها ودفعاتها
-- ومصاريفها، والتسجيل المؤقت من تطبيق التلميذ بمهلة دفع يحددها المدير.
--
-- إضافات فقط: جداول جديدة ودوال وقواعد لها، وقواعد «النشاطات» تقبل وحدة الصلاحيات الجديدة `events` إلى
-- جانب `groups` (لا يُسحب حق أحد). لا يُحذف ولا يُغيَّر أي جدول أو عمود أو سجل قائم.
--
-- المخطط نفسه مولَّد في 0001_schema.sql للخوادم الجديدة؛ هذا الملف للخوادم المنشورة قبل هذه الجداول.
-- كله آمن عند التكرار. انشر الخادم به **قبل** وصول التطبيقات التي ترسله.
--
-- رقمه 0023 لا 0022: خادم demo سُجّل عليه إصدار 0022 (`0022_student_notes_guard_refresh.sql` من فرع
-- claude/project-thread-nupsks لـpreview-37)، و`tool/db_apply_migrations.py` يتخطى كل إصدار مسجَّل برقمه.

create table if not exists public."school_events" (
  "id" text not null,
  "created_at" bigint not null,
  "updated_at" bigint not null,
  "deleted_at" bigint,
  "title" text not null,
  "description" text not null,
  "image" text,
  "start_date" text not null,
  "end_date" text,
  "start_minutes" bigint,
  "location" text not null,
  "fee" bigint not null,
  "capacity" bigint,
  "hold_hours" bigint not null,
  "registration_deadline" text,
  "level_ids" text,
  "published" boolean not null,
  "status" text not null,
  "created_by" text not null,
  "synced_at" bigint not null default 0,
  primary key ("id")
);
create index if not exists "idx_school_events_date" on public."school_events" (start_date);
create index if not exists "idx_school_events_updated" on public."school_events" (updated_at);
create index if not exists "idx_school_events_synced" on public."school_events" (synced_at);
drop trigger if exists trg_sync_stamp on public."school_events";
create trigger trg_sync_stamp before insert or update on public."school_events"
  for each row execute function public.sync_stamp();

create table if not exists public."event_participants" (
  "id" text not null,
  "created_at" bigint not null,
  "updated_at" bigint not null,
  "deleted_at" bigint,
  "event_id" text not null,
  "student_id" text not null,
  "status" text not null,
  "source" text not null,
  "requested_by" text,
  "expires_at" bigint,
  "fee_due" bigint not null,
  "hold_count" bigint not null,
  "note" text not null,
  "confirmed_at" bigint,
  "ended_at" bigint,
  "synced_at" bigint not null default 0,
  primary key ("id")
);
create unique index if not exists "idx_event_participants_pair" on public."event_participants" (event_id, student_id);
create index if not exists "idx_event_participants_status" on public."event_participants" (event_id, status);
create index if not exists "idx_event_participants_student" on public."event_participants" (student_id);
create index if not exists "idx_event_participants_updated" on public."event_participants" (updated_at);
create index if not exists "idx_event_participants_synced" on public."event_participants" (synced_at);
drop trigger if exists trg_sync_stamp on public."event_participants";
create trigger trg_sync_stamp before insert or update on public."event_participants"
  for each row execute function public.sync_stamp();

create table if not exists public."event_payments" (
  "id" text not null,
  "created_at" bigint not null,
  "updated_at" bigint not null,
  "deleted_at" bigint,
  "event_id" text not null,
  "participant_id" text not null,
  "student_id" text not null,
  "amount" bigint not null,
  "receipt_number" text not null,
  "paid_at" bigint not null,
  "paid_by" text not null,
  "note" text not null,
  "synced_at" bigint not null default 0,
  primary key ("id")
);
create index if not exists "idx_event_payments_event" on public."event_payments" (event_id);
create index if not exists "idx_event_payments_participant" on public."event_payments" (participant_id);
create unique index if not exists "idx_event_payments_receipt" on public."event_payments" (receipt_number);
create index if not exists "idx_event_payments_student" on public."event_payments" (student_id);
create index if not exists "idx_event_payments_updated" on public."event_payments" (updated_at);
create index if not exists "idx_event_payments_synced" on public."event_payments" (synced_at);
drop trigger if exists trg_sync_stamp on public."event_payments";
create trigger trg_sync_stamp before insert or update on public."event_payments"
  for each row execute function public.sync_stamp();

create table if not exists public."event_expenses" (
  "id" text not null,
  "created_at" bigint not null,
  "updated_at" bigint not null,
  "deleted_at" bigint,
  "event_id" text not null,
  "amount" bigint not null,
  "date" text not null,
  "note" text not null,
  "created_by" text not null,
  "synced_at" bigint not null default 0,
  primary key ("id")
);
create index if not exists "idx_event_expenses_event" on public."event_expenses" (event_id, date);
create index if not exists "idx_event_expenses_updated" on public."event_expenses" (updated_at);
create index if not exists "idx_event_expenses_synced" on public."event_expenses" (synced_at);
drop trigger if exists trg_sync_stamp on public."event_expenses";
create trigger trg_sync_stamp before insert or update on public."event_expenses"
  for each row execute function public.sync_stamp();

-- ---------------------------------------------------------------------------
-- القواعد. الإدارة بوحدة الصلاحيات `events`. الوليّ يقرأ الفعاليات ومشاركات أبنائه ودفعاتهم، ولا يرى
-- المصاريف، ولا يكتب في أي جدول هنا مباشرة: التسجيل المؤقت والإلغاء بالدالتين أدناه وحدهما.
-- الوليّ يسحب كل صفوف الفعاليات (والتطبيق يعرض المنشورة وحدها)، وإلا لما وصله إلغاء نشر فعالية أو
-- حذفها فبقيت عنده قديمة (انحراف موثَّق في NEXT_PLAN §9).
-- ---------------------------------------------------------------------------

select app.staff_rules('school_events', 'events', $$app.role() = 'parent'$$);
select app.staff_rules('event_participants', 'events', 'app.parent_of(student_id)');
select app.staff_rules('event_payments', 'events', 'app.parent_of(student_id)');
select app.staff_rules('event_expenses', 'events');

-- النشاطات المدرسية: من له «الفعاليات» أو «أفواج الدعم» (كما كانت) يديرها.
select app.staff_rules('activities', 'events',
  $$app.can('groups', 'view')$$,
  $$app.can('groups', 'add')$$,
  $$app.can('groups', 'edit') or app.can('groups', 'delete')$$);

-- ---------------------------------------------------------------------------
-- الحارس
-- ---------------------------------------------------------------------------

-- قيم المشارك المقبولة، ولا يكتب الوليّ أو الأستاذ صفاً مباشرة (دالة التسجيل المؤقت تضبط علامة
-- `app.event_hold` لمعاملتها وحدها).
create or replace function app.guard_event_participant() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if app.role() in ('parent', 'teacher')
     and coalesce(current_setting('app.event_hold', true), '') <> 'on' then
    raise exception 'التسجيل في الفعاليات من تطبيق التلميذ بالدالة وحدها'
      using errcode = '42501';
  end if;
  if new.status not in ('pending', 'confirmed', 'cancelled', 'expired') then
    raise exception 'حالة مشارك غير معروفة: %', new.status using errcode = '22023';
  end if;
  if new.source not in ('admin', 'parent') then
    raise exception 'مصدر مشارك غير معروف: %', new.source using errcode = '22023';
  end if;
  if new.fee_due < 0 or new.hold_count < 0 then
    raise exception 'حقوق أو عدد سالب في المشارك' using errcode = '22023';
  end if;
  return new;
end
$$;

drop trigger if exists trg_guard_event_participant on public.event_participants;
create trigger trg_guard_event_participant before insert or update
  on public.event_participants
  for each row execute function app.guard_event_participant();

-- ---------------------------------------------------------------------------
-- الإشعارات (لا أسماء أشخاص في نصها: تمرّ بخدمة الدفع)
-- ---------------------------------------------------------------------------

-- تسجيل مؤقت جديد من وليّ ⇒ لصاحب المدرسة. تغيّر حالة المشارك إلى مؤكد أو منتهٍ أو ملغى ⇒ لحسابات
-- وليّ التلميذ (وليّه الأول ومن ربطه المدير به).
create or replace function app.notify_event_participant() returns trigger
language plpgsql security definer set search_path = public as $$
declare
  v_now bigint := (extract(epoch from clock_timestamp()) * 1000)::bigint;
  v_old text := case when tg_op = 'UPDATE' then old.status end;
  v_old_holds bigint := case when tg_op = 'UPDATE' then old.hold_count end;
  v_title text;
  v_body text;
begin
  if new.deleted_at is not null then
    return null;
  end if;
  select coalesce(nullif(btrim(e.title), ''), 'فعالية') into v_title
    from school_events e where e.id = new.event_id;
  v_title := coalesce(v_title, 'فعالية');

  if new.status = 'pending' and new.source = 'parent'
     and (v_old is distinct from 'pending'
          or new.hold_count is distinct from v_old_holds) then
    insert into notifications (id, created_at, updated_at, user_id, sender_id,
                               title, body, kind, entity, entity_id)
    select gen_random_uuid()::text, v_now, v_now, a.id, null,
           'تسجيل مؤقت في فعالية',
           'وليّ سجّل ابنه مؤقتاً في «' || v_title || '» في انتظار دفع الحقوق',
           'event_hold', 'event_participants', new.id
      from user_accounts a
     where a.role = 'owner' and a.deleted_at is null;
  end if;

  if new.status in ('confirmed', 'expired', 'cancelled')
     and v_old is distinct from new.status then
    v_body := case new.status
      when 'confirmed' then 'تأكّد تسجيل ابنك في «' || v_title || '»'
      when 'expired' then 'انتهت مهلة الدفع فحُذف ابنك من «' || v_title || '»'
      else 'أُلغي تسجيل ابنك في «' || v_title || '»'
    end;
    insert into notifications (id, created_at, updated_at, user_id, sender_id,
                               title, body, kind, entity, entity_id)
    select gen_random_uuid()::text, v_now, v_now, a.id, null,
           'الفعاليات', v_body, 'event_' || new.status, 'event_participants', new.id
      from user_accounts a join students s on s.id = new.student_id
     where a.role = 'parent' and a.deleted_at is null
       and app.account_has_student(a.entity_id, s.id, s.parent_account_id);
  end if;
  return null;
end
$$;
revoke all on function app.notify_event_participant() from public;
drop trigger if exists trg_notify_event_participant on public.event_participants;
create trigger trg_notify_event_participant after insert or update
  on public.event_participants
  for each row execute function app.notify_event_participant();

-- ---------------------------------------------------------------------------
-- التسجيل المؤقت من تطبيق التلميذ (يتطلب اتصالاً: الأماكن محدودة والمهلة بوقت الخادم)
-- ---------------------------------------------------------------------------

-- يعيد: ok (حُجز المكان مؤقتاً)، confirmed (فعالية مجانية: مؤكد مباشرة)، exists (مسجَّل مؤقتاً سارياً أو مؤكد)،
-- full، closed (غير منشورة/غير مفتوحة/فات آخر يوم/بدأت)، level (مستوى الابن خارج مستويات الفعالية)،
-- limit (حجز مرتين من قبل)، denied (ليس ابنه أو معرّف غير صالح).
create or replace function public.register_event_hold(
  p_event_id text, p_student_id text, p_participant_id text
) returns text
language plpgsql security definer set search_path = public as $$
declare
  v_now bigint := (extract(epoch from clock_timestamp()) * 1000)::bigint;
  v_local timestamp := clock_timestamp() at time zone 'Africa/Algiers';
  v_today text := to_char(v_local, 'YYYY-MM-DD');
  v_minutes int := extract(hour from v_local)::int * 60 + extract(minute from v_local)::int;
  e school_events%rowtype;
  p event_participants%rowtype;
  v_has_row boolean;
  v_paid bigint := 0;
  v_taken bigint;
  v_level text;
  v_status text;
begin
  if app.role() is distinct from 'parent' or not app.parent_of(p_student_id) then
    return 'denied';
  end if;
  if coalesce(p_participant_id, '') !~*
     '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
    return 'denied';
  end if;

  -- تسجيلات الفعالية الواحدة تمرّ واحدة واحدة فلا يتجاوز المتزامنُ منها السعة.
  perform pg_advisory_xact_lock(hashtext('event:' || p_event_id));

  select * into e from school_events where id = p_event_id and deleted_at is null;
  if not found or not e.published or e.status <> 'open'
     or v_today > coalesce(e.registration_deadline, e.start_date)
     or v_today > e.start_date
     or (v_today = e.start_date and e.start_minutes is not null
         and v_minutes >= e.start_minutes) then
    return 'closed';
  end if;

  if e.level_ids is not null and jsonb_typeof(e.level_ids::jsonb) = 'array'
     and jsonb_array_length(e.level_ids::jsonb) > 0 then
    select level_id into v_level from students where id = p_student_id;
    if v_level is null or not (e.level_ids::jsonb ? v_level) then
      return 'level';
    end if;
  end if;

  select * into p from event_participants
   where event_id = p_event_id and student_id = p_student_id;
  v_has_row := found;
  if v_has_row then
    select coalesce(sum(amount), 0) into v_paid from event_payments
     where participant_id = p.id and deleted_at is null;
    if p.deleted_at is null and (
         p.status = 'confirmed' or v_paid > 0
         or (p.status = 'pending' and coalesce(p.expires_at, 0) > v_now)) then
      return 'exists';
    end if;
    if p.hold_count >= 2 then
      return 'limit';
    end if;
  end if;

  if e.capacity is not null then
    select count(*) into v_taken from event_participants x
     where x.event_id = p_event_id and x.deleted_at is null
       and x.student_id <> p_student_id
       and (x.status = 'confirmed'
            or (x.status = 'pending' and coalesce(x.expires_at, 0) > v_now)
            or exists (select 1 from event_payments y
                        where y.participant_id = x.id and y.deleted_at is null));
    if v_taken >= e.capacity then
      return 'full';
    end if;
  end if;

  v_status := case when e.fee = 0 then 'confirmed' else 'pending' end;
  perform set_config('app.event_hold', 'on', true);
  if v_has_row then
    update event_participants set
      updated_at = greatest(v_now, p.updated_at + 1),
      deleted_at = null,
      status = v_status,
      source = 'parent',
      requested_by = app.entity_id(),
      expires_at = case when v_status = 'pending' then v_now + e.hold_hours * 3600000 end,
      fee_due = e.fee,
      hold_count = p.hold_count + 1,
      confirmed_at = case when v_status = 'confirmed' then v_now end,
      ended_at = null
     where id = p.id;
  else
    insert into event_participants (id, created_at, updated_at, deleted_at, event_id,
        student_id, status, source, requested_by, expires_at, fee_due, hold_count, note,
        confirmed_at, ended_at)
    values (lower(p_participant_id), v_now, v_now, null, p_event_id, p_student_id, v_status,
        'parent', app.entity_id(),
        case when v_status = 'pending' then v_now + e.hold_hours * 3600000 end,
        e.fee, 1, '', case when v_status = 'confirmed' then v_now end, null);
  end if;
  perform set_config('app.event_hold', 'off', true);
  return case when v_status = 'confirmed' then 'confirmed' else 'ok' end;
end
$$;
revoke all on function public.register_event_hold(text, text, text) from public;
grant execute on function public.register_event_hold(text, text, text) to authenticated;

-- الوليّ يلغي تسجيلاً مؤقتاً بلا دفعة. يعيد: ok، not_found، paid (دُفع منه شيء: الإلغاء من المدرسة).
create or replace function public.cancel_event_hold(
  p_event_id text, p_student_id text
) returns text
language plpgsql security definer set search_path = public as $$
declare
  v_now bigint := (extract(epoch from clock_timestamp()) * 1000)::bigint;
  p event_participants%rowtype;
begin
  if app.role() is distinct from 'parent' or not app.parent_of(p_student_id) then
    return 'not_found';
  end if;
  perform pg_advisory_xact_lock(hashtext('event:' || p_event_id));
  select * into p from event_participants
   where event_id = p_event_id and student_id = p_student_id and deleted_at is null;
  if not found or p.status <> 'pending' then
    return 'not_found';
  end if;
  if exists (select 1 from event_payments
              where participant_id = p.id and deleted_at is null) then
    return 'paid';
  end if;
  perform set_config('app.event_hold', 'on', true);
  update event_participants set
    updated_at = greatest(v_now, p.updated_at + 1),
    status = 'cancelled',
    expires_at = null,
    ended_at = v_now
   where id = p.id;
  perform set_config('app.event_hold', 'off', true);
  return 'ok';
end
$$;
revoke all on function public.cancel_event_hold(text, text) from public;
grant execute on function public.cancel_event_hold(text, text) to authenticated;

-- الأماكن الباقية في فعاليات منشورة ذات سعة: الوليّ لا يسحب إلا صفوف أبنائه فلا يحسبها بنفسه. قراءة
-- فقط، بالحساب نفسه الذي يرفض به `register_event_hold` («full»).
create or replace function public.event_seats_left(p_event_ids text[])
returns jsonb
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(jsonb_object_agg(e.id, greatest(0, e.capacity - (
    select count(*) from event_participants x
     where x.event_id = e.id and x.deleted_at is null
       and (x.status = 'confirmed'
            or (x.status = 'pending'
                and coalesce(x.expires_at, 0)
                    > (extract(epoch from clock_timestamp()) * 1000)::bigint)
            or exists (select 1 from event_payments y
                        where y.participant_id = x.id and y.deleted_at is null))
  ))), '{}'::jsonb)
  from school_events e
  where e.id = any(coalesce(p_event_ids, array[]::text[]))
    and e.deleted_at is null and e.published and e.capacity is not null
    and app.role() is not null
$$;
revoke all on function public.event_seats_left(text[]) from public;
grant execute on function public.event_seats_left(text[]) to authenticated;

-- ---------------------------------------------------------------------------
-- الامتيازات والبث اللحظي
-- ---------------------------------------------------------------------------

do $$
declare t text;
begin
  foreach t in array array[
    'school_events', 'event_participants', 'event_payments', 'event_expenses'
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
