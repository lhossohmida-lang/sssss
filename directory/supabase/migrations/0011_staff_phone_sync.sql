-- مزامنة أرقام طاقم مدرسة بالمفتاح السرّي للدليل، دون المساس بمفتاح تسجيل المدرسة.
--
-- كانت أداة directory-staff-sync (كل ساعة) تعيد تسجيل المدرسة بـ register_school لتحصل على مفتاح تسجيل، فيتبدّل
-- مفتاح المدرسة في الدليل كل مرة بينما تحمل دوال المدرسة المفتاح القديم: فترفض الدليل كل تسجيل منها، فيفشل تغيير
-- رقم المالك من «حسابي» (change-login يعيد الرقم القديم) ولا تُسجَّل أرقام العمال الجدد.
--
-- هذه الدالة تجعل أرقام المدرسة في الدليل هي القائمة المعطاة بالضبط: تضيف الناقص وتزيل ما لم يعد لأحد من الطاقم
-- (رقم مالك غيّر رقمه، أو عامل حُذف). للمفتاح السرّي وحده. قائمة فارغة لا تُمسح بها الأرقام.
create or replace function public.admin_sync_staff_phones(p_slug text, p_phones text[])
returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  school uuid;
  hashes text[];
  added integer;
  removed integer;
begin
  select s.id into school from public.schools s where s.slug = p_slug;
  if school is null then
    return jsonb_build_object('error', 'no_school');
  end if;
  select coalesce(array_agg(distinct x.h), '{}') into hashes
    from (select app.phone_key(p) as h from unnest(coalesce(p_phones, '{}'::text[])) p) x
   where x.h is not null;
  if cardinality(hashes) = 0 then
    return jsonb_build_object('error', 'no_phones');
  end if;
  insert into public.staff_phones (phone_hash, school_id)
  select h, school from unnest(hashes) h
  on conflict do nothing;
  get diagnostics added = row_count;
  delete from public.staff_phones p
   where p.school_id = school and not (p.phone_hash = any (hashes));
  get diagnostics removed = row_count;
  return jsonb_build_object('phones', cardinality(hashes), 'added', added, 'removed', removed);
end $$;

revoke all on function public.admin_sync_staff_phones(text, text[]) from public, anon, authenticated;
do $$
begin
  if exists (select 1 from pg_roles where rolname = 'service_role') then
    grant execute on function public.admin_sync_staff_phones(text, text[]) to service_role;
  end if;
end
$$;
