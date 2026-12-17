-- خلاص الأستاذ بالساعة في الأفواج: نوع الخلاص وأجر الساعة لكل فوج.
-- يُطبَّق قبل نشر التطبيقات التي ترسل العمودين (تطبيق جديد على خادم بلا العمودين تفشل مزامنة الأفواج فيه).
-- تطبيق أقدم على خادم بهما يعمل: لنوع الخلاص قيمة افتراضية، وأجر الساعة فارغ.
alter table public."groups" add column if not exists "pay_model" text not null default 'perStudent';
alter table public."groups" alter column "pay_model" set default 'perStudent';
alter table public."groups" add column if not exists "hourly_rate" bigint;
