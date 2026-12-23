-- وقت بداية الحصة ونهايتها كما درّسها الأستاذ فعلاً: منهما أجر ساعات فوج الدورة.
-- يُطبَّق قبل نشر التطبيقات التي ترسل العمودين (تطبيق جديد على خادم بلا العمودين تُرفض حصصه ولا تُعاد وحدها).
-- تطبيق أقدم على خادم بهما يعمل: لا يرسلهما فيبقيان كما هما، وفارغان في حصة جديدة (كما بُرمجت).
alter table public."sessions" add column if not exists "actual_start_minutes" bigint;
alter table public."sessions" add column if not exists "actual_end_minutes" bigint;

-- حارس الحصص: نسخة 0002 نفسها ومعها قاعدة واحدة: الوقت الفعلي تسجّله الإدارة، فما يرسله جهاز الأستاذ فيه يعود
-- إلى قيمته المخزَّنة (وفارغاً في حصة ينشئها) دون رفض العملية، لأن جهازه يرسل صف الحصة كاملاً حين يغلقها.
create or replace function app.guard_teacher_session() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if app.role() is distinct from 'teacher' then
    return new;
  end if;
  if tg_op = 'INSERT' then
    if new.status <> 'normal' or not exists (
      select 1 from group_slots gs
       where gs.group_id = new.group_id and gs.deleted_at is null
         and gs.start_minutes = new.start_minutes
         and gs.weekday = extract(isodow from new.date::date)) then
      raise exception 'الأستاذ لا ينشئ حصة خارج الجدول الأسبوعي'
        using errcode = '42501';
    end if;
    new.actual_start_minutes := null;
    new.actual_end_minutes := null;
    return new;
  elsif new.date is distinct from old.date
     or new.start_minutes is distinct from old.start_minutes
     or new.end_minutes is distinct from old.end_minutes
     or new.room_id is distinct from old.room_id
     or new.status is distinct from old.status
     or new.group_id is distinct from old.group_id
     or new.cycle_number is distinct from old.cycle_number
     or new.deleted_at is distinct from old.deleted_at then
    raise exception 'لا يتغير موعد الحصة دون موافقة الإدارة'
      using errcode = '42501';
  end if;
  new.actual_start_minutes := old.actual_start_minutes;
  new.actual_end_minutes := old.actual_end_minutes;
  return new;
end
$$;
