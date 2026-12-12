-- تكملة 0021 على خادم طُبّقت عليه نسخة مبكرة منه (مدرسة demo نُشرت آلياً من فرع العمل في 2026-12-11 قبل
-- إضافة هذين الجزأين، فسجّل `supabase db push` الترحيل 0021 مطبَّقاً ولم يُعِده). يعيد كتابة حارس ملاحظات الأساتذة
-- (الحد اليومي بتاريخ الملاحظة لا بوقت الخادم، ورفض التاريخ المُرجَع أو المقدَّم) وإشعار الوليّ بكل ملاحظة جديدة،
-- كما في النسخة النهائية من 0021. آمن عند التكرار وعلى خادم فيه 0021 النهائي: `create or replace` و`drop trigger
-- if exists` فقط، بلا جدول ولا عمود ولا حذف بيانات.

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
