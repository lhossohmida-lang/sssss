-- وقت بداية الحصة ونهايتها كما درّسها الأستاذ فعلاً: منهما أجر ساعات فوج الدورة.
-- يُطبَّق قبل نشر التطبيقات التي ترسل العمودين (تطبيق جديد على خادم بلا العمودين تُرفض حصصه ولا تُعاد وحدها).
-- تطبيق أقدم على خادم بهما يعمل: لا يرسلهما فيبقيان كما هما، وفارغان في حصة جديدة (كما بُرمجت).
alter table public."sessions" add column if not exists "actual_start_minutes" bigint;
alter table public."sessions" add column if not exists "actual_end_minutes" bigint;

-- حارس الحصص (كان في 0002)، ويعمل على ما ترسله الحسابات وحدها. الجهاز يرسل الصف كاملاً «إضافة أو تحديث»، فيمرّ صف
-- محفوظ بفرع INSERT أيضاً قبل فرع UPDATE. ما لا يحق للحساب تغييره يبقى على قيمته المخزَّنة دون رفض العملية.
--
-- 1. الوقت الفعلي لمن له تعديل الأفواج. من غيره (أستاذ، عامل حضور، ماسح) يبقى كما كان، وفارغاً في حصة جديدة أو
--    حصة محذوفة تعود إلى البرنامج.
-- 2. إغلاق جديد يصل بلا وقت لا يمحو وقتاً سُجّل: جهاز كان دون اتصال أغلق نسخته من الحصة قبل أن يعرفه. المحو المقصود
--    يصل بوقت الإغلاق المحفوظ نفسه، وحصة عادت مفتوحة أو عادت بعد حذفها تأخذ ما أُرسل.
-- 3. حصة جديدة من أستاذ: خانة من جدول فوجه القائم بمدتها، في يوم وُجدت فيه الخانة، من أسبوعين مضيا إلى اليوم، وتُحفظ
--    مفتوحة. وحصة لم يحن يومها لا يغلقها. اليوم يوم الجزائر، لا يوم الخادم.
create or replace function app.guard_teacher_session() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  v_today date := (now() at time zone 'Africa/Algiers')::date;
begin
  if app.uid() is null then
    return new;
  end if;

  if not app.can('groups', 'edit') then
    if tg_op = 'UPDATE' and (old.deleted_at is null or new.deleted_at is not null) then
      new.actual_start_minutes := old.actual_start_minutes;
      new.actual_end_minutes := old.actual_end_minutes;
    else
      new.actual_start_minutes := null;
      new.actual_end_minutes := null;
    end if;
  elsif tg_op = 'UPDATE' and old.deleted_at is null
     and new.closed_at is not null and new.closed_at is distinct from old.closed_at
     and new.actual_start_minutes is null and new.actual_end_minutes is null then
    new.actual_start_minutes := old.actual_start_minutes;
    new.actual_end_minutes := old.actual_end_minutes;
  end if;

  if app.role() is distinct from 'teacher' then
    return new;
  end if;
  if tg_op = 'INSERT' then
    if exists (select 1 from sessions s where s.id = new.id) then
      return new; -- صف محفوظ: يفحصه فرع UPDATE.
    end if;
    -- التاريخ بصيغة التطبيق وحدها: عليها يقوم «حصة واحدة في الموعد».
    if new.status <> 'normal' or new.date <> to_char(new.date::date, 'YYYY-MM-DD') or not exists (
      select 1 from group_slots gs join groups g on g.id = gs.group_id
       where gs.group_id = new.group_id and gs.deleted_at is null
         and g.deleted_at is null and g.archived_at is null
         and gs.start_minutes = new.start_minutes and gs.end_minutes = new.end_minutes
         and gs.weekday = extract(isodow from new.date::date)
         and (to_timestamp(gs.created_at / 1000.0) at time zone 'Africa/Algiers')::date <= new.date::date) then
      raise exception 'الأستاذ لا ينشئ حصة خارج الجدول الأسبوعي'
        using errcode = '42501';
    end if;
    if new.date::date not between v_today - 14 and v_today then
      raise exception 'حصة قديمة أو لم يحن يومها تضيفها الإدارة'
        using errcode = '42501';
    end if;
    new.closed_at := null;
    return new;
  end if;
  if new.date is distinct from old.date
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
  if old.date::date > v_today then
    new.closed_at := old.closed_at;
  end if;
  return new;
end
$$;
