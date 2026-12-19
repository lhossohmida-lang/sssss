-- مزامنة أرقام الطاقم بالمفتاح السرّي (0011): لا تمسّ مفتاح تسجيل المدرسة، وتجعل الأرقام هي القائمة بالضبط،
-- ومغلقة أمام مفتاح التطبيق العام.
select public.register_school(
  'sync-school', 'مدرسة المزامنة', 'https://sssssssssssssssssssy.supabase.co',
  'sb_publishable_' || repeat('c', 30), false, repeat('s', 40), '0550000011');

do $$
declare
  key_before text;
  key_after text;
  result jsonb;
  phones int;
begin
  select register_key_hash into key_before from public.schools where slug = 'sync-school';

  -- المالك غيّر رقمه (0550000011 → 0660000022) وعامل جديد؛ الرقم القديم يزول.
  result := public.admin_sync_staff_phones('sync-school', array['0660000022', '+213 770 00 00 33', 'bad']);
  perform test.expect(result ->> 'phones' = '2', 'رقمان صالحان: ' || result::text);
  perform test.expect(result ->> 'added' = '2', 'أُضيف الرقمان');
  perform test.expect(result ->> 'removed' = '1', 'زال رقم المالك القديم');

  select register_key_hash into key_after from public.schools where slug = 'sync-school';
  perform test.expect(key_before = key_after, 'مفتاح تسجيل المدرسة لم يتغيّر');
  perform test.expect(public.school_register_phone('sync-school', repeat('s', 40), '0550000044'),
    'دوال المدرسة ما زالت تسجّل بمفتاحها');

  perform test.expect(
    (select count(*) from public.resolve_school('0550000011')) = 0, 'الرقم القديم لا يعرّف المدرسة');
  perform test.expect(
    (select count(*) from public.resolve_school('0660000022')) = 1, 'الرقم الجديد يعرّف المدرسة');

  -- التكرار آمن: لا إضافة، ويزول ما سُجّل خارج القائمة.
  result := public.admin_sync_staff_phones('sync-school', array['0660000022', '0770000033']);
  perform test.expect(result ->> 'added' = '0' and result ->> 'removed' = '1', 'تكرار: ' || result::text);

  -- قائمة فارغة لا تمسح شيئاً، ومدرسة مجهولة تُرفض.
  result := public.admin_sync_staff_phones('sync-school', array[]::text[]);
  perform test.expect(result ->> 'error' = 'no_phones', 'قائمة فارغة مرفوضة');
  select count(*) into phones from public.staff_phones p join public.schools s on s.id = p.school_id
   where s.slug = 'sync-school';
  perform test.expect(phones = 2, 'بقيت الأرقام');
  result := public.admin_sync_staff_phones('no-such-school', array['0660000022']);
  perform test.expect(result ->> 'error' = 'no_school', 'مدرسة مجهولة');

  -- أرقام المدارس الأخرى لا تُمس.
  perform test.expect(
    (select count(*) from public.resolve_school('0550123456')) >= 1, 'رقم مدرسة أخرى باقٍ');

  perform test.expect(
    test.anon_denied($q$select public.admin_sync_staff_phones('sync-school', array['0550000099'])$q$),
    'المزامنة مغلقة أمام المفتاح العام');
end $$;
