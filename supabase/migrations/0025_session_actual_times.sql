-- وقت بداية الحصة ونهايتها كما درّسها الأستاذ فعلاً: منهما أجر ساعات فوج الدورة.
-- يُطبَّق قبل نشر التطبيقات التي ترسل العمودين (تطبيق جديد على خادم بلا العمودين تُرفض حصصه ولا تُعاد وحدها).
-- تطبيق أقدم على خادم بهما يعمل: لا يرسلهما فيبقيان كما هما، وفارغان في حصة جديدة (كما بُرمجت).
alter table public."sessions" add column if not exists "actual_start_minutes" bigint;
alter table public."sessions" add column if not exists "actual_end_minutes" bigint;
