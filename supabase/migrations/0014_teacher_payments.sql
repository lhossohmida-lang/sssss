-- دفعات المدرسة للأستاذ عن فوج بوصولها (R12): دفعة كاملة أو جزء مما يستحقه، والباقي يبقى مستحقاً له.
-- خلاصات الدورات (teacher_payouts) تُعلَّم مسلَّمة متى غطّتها هذه الدفعات (paid_by = 'tp:…').
--
-- المخطط نفسه مولَّد في 0001_schema.sql للخوادم الجديدة؛ هذا الملف للخوادم المنشورة قبل هذا الجدول
-- (يُطبَّق مرة واحدة هناك). كله آمن عند التكرار. انشر الخادم به **قبل** وصول التطبيقات التي ترسله.
create table if not exists public."teacher_payments" (
  "id" text not null,
  "created_at" bigint not null,
  "updated_at" bigint not null,
  "deleted_at" bigint,
  "teacher_id" text not null,
  "group_id" text not null,
  "amount" bigint not null,
  "receipt_number" text not null,
  "due_before" bigint not null,
  "paid_at" bigint not null,
  "paid_by" text not null,
  "note" text not null,
  "synced_at" bigint not null default 0,
  primary key ("id")
);
create index if not exists "idx_teacher_payments_group" on public."teacher_payments" (group_id, paid_at);
create index if not exists "idx_teacher_payments_teacher" on public."teacher_payments" (teacher_id);
create index if not exists "idx_teacher_payments_updated" on public."teacher_payments" (updated_at);
create index if not exists "idx_teacher_payments_synced" on public."teacher_payments" (synced_at);
drop trigger if exists trg_sync_stamp on public."teacher_payments";
create trigger trg_sync_stamp before insert or update on public."teacher_payments"
  for each row execute function public.sync_stamp();

-- مثل خلاص الأساتذة: من له صلاحية «خلاص الأساتذة»، والأستاذ يقرأ دفعاته وحده.
select app.staff_rules('teacher_payments', 'payouts',
  $$app.role() = 'teacher' and teacher_id = app.entity_id()$$);

revoke all on public."teacher_payments" from anon;
grant select, insert, update on public."teacher_payments" to authenticated;

do $$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime')
     and not exists (
       select 1 from pg_publication_tables
        where pubname = 'supabase_realtime' and schemaname = 'public'
          and tablename = 'teacher_payments') then
    alter publication supabase_realtime add table public."teacher_payments";
  end if;
end
$$;
