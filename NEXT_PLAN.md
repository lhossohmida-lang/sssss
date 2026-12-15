# خطة التنفيذ التالية (للتنفيذ دون اجتهاد) — preview-40: «النشاطات والفعاليات» + ربط التجارب بين الأجهزة + التجربة مرة واحدة للأبد + آخر ظهور + معالج تحويل التجربة إلى مدرسة

> **التنفيذ (2026-12-14):** نُفّذت المراحل أ–ح على الفرع `ccr-cc2e6f3f-wnhe44` (طلب دمج إلى `main`)، والانحرافات في §9. لم يُطبَّق
> أي ترحيل ولم يُنشر إصدار.
>
> **الحالة عند كتابة الخطة (2026-12-14):** الخطة السابقة (preview-36: تحديث Windows الذي يمسح النسخة السابقة، حذف الماسح من
> الرئيسية، تأكيد دفع الأستاذ من الفوج، PDF أوراق الحضور إلى Drive، أقسام المدرسة الخاصة بملحقاتها) **منجزة بنجاح** بتأكيد صاحب
> المشروع، ونصها كاملاً في تاريخ git: `git show d8a9c00:NEXT_PLAN.md`. هذه الخطة تحل محلها.
> `main` على `a58e793` (دمج طلب الدمج رقم 6: الفرنسية، مفاتيح الميزات لكل مدرسة، فتح واجهة المطوّر قبل ربط المدرسة). آخر إصدار
> منشور **`preview-39`** من الفرع `claude/project-thread-g56fvy` (`b35afa9`)، و`RELEASE_VERSION` على `main` يبقى `preview-36` عمداً
> حتى لا يعيد الدمج بناء إصدار (انظر `0845770`). الإصدار القادم بعد هذه الخطة **`preview-40`** وبإذن صاحب المشروع فقط، على طريقة
> `preview-38` (`2f18a52` ثم `0845770`). كل ما في §0.1 مقروء من الكود على `a58e793`.

> **لمن ينفّذ (Claude Code أو Codex) — انسخ هذا الملف كله كبرومبت:**
> أنت تواصل مشروعاً قائماً (monorepo Flutter: `apps/admin` و`apps/teacher` و`apps/student`، والحزم `packages/core` و`packages/ui`
> و`packages/sms` و`packages/chat` و`packages/assistant`، وخادم كل مدرسة في `supabase/`، و«دليل المدارس» المشترك للمطوّر في
> `directory/supabase/`). **اقرأ `HANDOFF.md` ثم هذا الملف كاملاً قبل أي سطر كود**، ونفّذ المراحل بترتيب §0.4، وكل مرحلة commit
> مستقل، ولا تنتقل إلى التالية والتحليل أو الاختبارات غير نظيفة. لا تغيّر قراراً مكتوباً هنا (§0.3 قرارات افتراضية يجوز لصاحب
> المشروع وحده تغييرها). إن وجدت تعارضاً مع الكود الفعلي فاكتبه في §9 «انحرافات» وتابع بأقرب حل. كل النصوص الظاهرة للمستخدم
> والتعليقات بالعربية (وتُضاف ترجمتها في `packages/core/lib/src/i18n/fr_strings.dart`)، وأسماء الرموز بالإنجليزية، واتبع نمط الكود
> القائم حرفياً (خدمات `(db, writer)`، `SyncWriter`، `runUndoGroup`، `ClayCard`/`ClayButton`، `tr()`...).
>
> **أوامر التحقق بعد كل مرحلة:** `dart format .` ثم `flutter analyze --fatal-infos --fatal-warnings` ثم اختبارات الحزم المتأثرة
> (`dart run melos exec --concurrency=1 --dir-exists=test -- "flutter test"` عند البطء)، و`tool/pg_test.sh` إن مسّت المرحلة SQL
> المدرسة، واختبارات الدليل (`directory/supabase/tests`) إن مسّت الدليل. بعد تعديل جداول Drift: `dart run build_runner build
> --delete-conflicting-outputs` داخل `packages/core` ثم `UPDATE_SCHEMA=1 flutter test test/data/supabase_schema_test.dart` لتوليد
> `supabase/migrations/0001_schema.sql` (لا يُعدَّل يدوياً).
>
> **ممنوع دون إذن صريح من صاحب المشروع:** تطبيق أي ترحيل على خادم حقيقي (`supabase-migrate-db`، `directory-deploy`)، أو رفع
> `RELEASE_VERSION`، أو الدفع إلى `main`. ادفع إلى فرع العمل المذكور في تعليمات الجلسة فقط.

---

## 0. الطلب الأصلي (نص صاحب المشروع، لا يُختصر)

> **النشاطات:** بدّل اسم الخانة إلى «النشاطات والفعاليات»، وقسّم الخانة لجزأين: «النشاطات المدرسية» وهي النشاطات الحالية،
> و«الفعاليات» وهي فعاليات للتلاميذ مثل الرحلات وما شابهها. ويمكن إنشاء مجموعة للفعالية تضيف إليها تلاميذ وتكتب إن دفعوا حق
> الفعالية، حيث لكل فعالية حقوقها، ويمكن حساب مصاريف تلك الفعالية وملاحظة لكل مصروف، وفي الأعلى تجد الفائدة في تلك المجموعة
> للفعالية. ويمكن تسجيل مؤقت لتلميذ في مجموعة الفعالية من تطبيق التلميذ مع مدة معينة لحذف اسمه من المجموعة تلقائياً إن لم يدفع
> حقوقه، وتلك المدة يسجّلها المدير عند إنشاء مجموعة الفعالية.
>
> يمكن في الوضع التجريبي ربط وضعين تجريبيين أو أكثر، فمثلاً شخص يجرّب التطبيق على الحاسوب والهاتف، وذلك بربط التجربة على
> الحاسوب بالتجربة على الهاتف، ويمكن ربط حاسوبين أو أكثر أيضاً تحت نفس حساب التجربة لكل الأجهزة، ويكون ذلك الحساب حساب التجربة
> الأول الذي أُنشئ أي الأقدم. وذلك يكون عبر بطاقة تظهر عندما تكون في وضع التجربة وتدخل إلى التطبيق، فتظهر رسالة إنشاء رمز من 6
> أرقام لربط التجربة بجهاز الكمبيوتر أو جهاز آخر؛ إن وافق يظهر رمز الربط. وفي الجهاز الآخر في الواجهة تظهر خانة «ربط تجربة
> الجهاز»، عند الضغط عليها يظهر زرّان: واحد لإنشاء رمز والآخر لإدخال رمز. عند ربط التجارب يتغير حسابها فيصبح واحداً وهو الحساب
> الأقدم بينهم.
>
> لا يمكن إعادة التجربة على نفس الجهاز مهما حاول الشخص، حتى ولو تم عمل فورمات للجهاز.
>
> يمكن من لوحة الإدارة رؤية آخر مرة دخل فيها الحساب، سواء حساب مسجّل أو تجربة.
>
> في لوحة الإدارة الخاصة بالمطوّر ضع نظاماً لتحويل حسابات التجربة إلى حسابات نشطة، حيث تريني ماذا أفعل كمطوّر كي أنشئ له حساباً،
> عبر أزرار اختصارات تأخذني إلى وجهتي، وتريني بالتفصيل كيف أحوّل حساب التجربة لحساب نشط.

البنود المرقّمة في هذا الملف:

| # | البند | أين |
|---|-------|-----|
| ب1 | «النشاطات والفعاليات»: تبويبان، ومجموعات الفعاليات بحقوقها ودفعاتها ومصاريفها وفائدتها، والتسجيل المؤقت من تطبيق التلميذ | §2 |
| ب2 | ربط تجارب عدة أجهزة بحساب تجربة واحد (الأقدم) برمز من 6 أرقام | §4 |
| ب3 | التجربة مرة واحدة لكل جهاز ولو بعد الفورمات | §3 |
| ب4 | آخر ظهور: للمدارس المسجّلة ولحسابات التجربة وأجهزتها في واجهة المطوّر | §5 |
| ب5 | معالج «تحويل التجربة إلى مدرسة نشطة» في واجهة المطوّر بأزرار اختصار وشرح مفصّل | §6 |

---

## 0.1 ما وُجد في الكود اليوم (مقروء، لا مفترض)

**النشاطات:**
- الجدول المحلي `Activities` في `packages/core/lib/src/data/local/tables/people_tables.dart:260` (title, body, eventDate, image Base64)،
  وخدمته `packages/core/lib/src/domain/activity_service.dart` (`watch`/`save`/`remove`/`encodeImage`)، وشاشته
  `apps/admin/lib/screens/activities_screen.dart` (`ActivitiesScreen` + `_ActivityDialog`)، وبطاقته المشتركة `ActivityCard` في
  `packages/ui/lib/src/shell/catalog_screens.dart`.
- الوصول: `MoreEntry(label: 'النشاطات', path: '/activities', section: team, requires: groups, features: {supportGroups})` في
  `apps/admin/lib/screens/more_page.dart:204`، و`AppPage('/activities', requires: groups, feature: supportGroups)` في
  `apps/admin/lib/admin_tabs.dart:133`. **ملاحظة:** مدرسة «أقسام خاصة فقط» لا ترى النشاطات أصلاً (مربوطة بـ`supportGroups`).
- الخادم: الجدول `activities` في `supabase/migrations/0018_guardians_join_requests.sql` بقاعدة `app.staff_rules('activities', 'groups')`،
  والزائر والوليّ يرونها عبر الدالة العامة `public_catalog()` (آخر 20 نشاطاً).
- تطبيق التلميذ: صفحة `/explore` («المواد والنشاطات») في `apps/student/lib/screens/explore_screen.dart` تعرض `CatalogView`.
- آخر نسخة Drift: `schemaVersion => 14` (`packages/core/lib/src/data/local/app_database.dart:83`). آخر ترحيل مدرسة: `0021`.
- أنماط جاهزة للاقتداء: رسوم الأقسام ودفعاتها بوصل (`class_fee_service.dart`، رقم الوصل `'${prefix}-C'+n` من
  `nextReceiptNumber`)، المعرّفات المحسومة (`packages/core/lib/src/domain/stable_id.dart`، UUID v5)، طلبات الوليّ
  (`join_request_service.dart` + RLS في 0018)، دالة عامة على الخادم بقيود وأقفال (`submit_visit_request` في 0018)، إشعار بمشغّل
  (`app.notify_join_request`، `app.notify_student_note` في 0021)، ترتيب المزامنة وما يدفعه كل دور (`sync_profile.dart`)، التقرير
  الشهري (`monthly_finance_report.dart` يضيف رسوم الأقسام كبند مستقل).

**التجربة والدليل:**
- التجربة محلية بالكامل (قاعدة على الجهاز، بلا خادم)، تطبيق الإدارة وحده. منطقها في `packages/core/lib/src/app/school_license.dart`
  (`TrialStore` بملف JSON خارج القاعدة، `TrialClaimService`/`HttpTrialClaimService` → دالة الدليل `claim_trial`، `TrialContactStore`
  /`HttpTrialContactService` → `trial_contact`)، وتدفقها في `packages/ui/lib/src/shell/school_bootstrap.dart` (`_boot`، `_startTrial`،
  `_reclaimTrial`، `_claimDevice`، `_submitTrialContact`، `_showTrialEnded`)، وواجهتها في `packages/ui/lib/src/shell/license_gate.dart`
  (`TrialEntry`، `TrialContactScreen`، `TrialEndedScreen`، `LicenseBanner`).
- بصمة الجهاز: `apps/admin/lib/trial_device.dart` → `trialDeviceHash(platform, deviceId)` = SHA-256 لـ`ANDROID_ID` (Android) أو
  `windowsInfo.deviceId` (Windows، من السجل) أو `identifierForVendor` (iOS)، و`null` في الويب (فيُستعمل معرّف عشوائي محلي
  `TrialContactStore.localId`). **كل هذه المعرّفات تتغير بإعادة ضبط المصنع/إعادة تثبيت Windows**، والويب يتجدد بمسح المتصفح،
  وبدء التجربة دون إنترنت مسموح (الفشل مفتوح) — لذلك ب3 غير محقَّق اليوم (موثَّق في `OPERATIONS.md` §15 «حدود»).
- الدليل: `directory/supabase/migrations/0001…0008`. الجدول `trial_devices(device_hash pk, started_at, contact_name, contact_phone,
  contact_at, followed, trial_days)`، والدوال `claim_trial(p_device)` (آخر نسخة في 0007)، `trial_contact(p_device,p_name,p_phone)`
  (0006)، `dev_overview(p_key)` (آخر نسخة في 0007، مفتاحها `trials` صف لكل جهاز)، `dev_follow_trial`، `dev_set_trial_days`،
  `school_license(p_url)` (آخر نسخة في 0008 تعيد `features`)، `app.throttle(n)`، `app.developer_check(p_key)`.
- واجهة المطوّر: `apps/admin/lib/developer/developer_screen.dart` (تبويبات: المدارس، كلمات السر، التجارب) وعميلها
  `packages/core/lib/src/app/developer_console.dart` (`DeveloperOverview`، `TrialLead`، `DeveloperSchool`...). **لا يوجد أي «آخر
  ظهور»** في الكود ولا في الدليل ولا في جدول `user_accounts`.
- نقل بيانات التجربة إلى المدرسة الحقيقية: `trial_transfer_native.dart` (`TrialTransfer.run` ينقل كل جداول `SyncProfile.tableNames`
  عدا المستثناة، ولا ينقل إلى مدرسة فيها بيانات) + `TrialTransferWatcher`.
- خطوات إنشاء مدرسة اليوم يدوية بالكامل: `OPERATIONS.md` §2 و§14 و§15 (حساب Supabase، مشروع، رمز وصول، Environment في GitHub
  بمتغيراته وأسراره، `preflight`، `supabase-deploy` الذي يسجّل المدرسة في الدليل بشهر عربون).
- **ملاحظة (يبدو غير مقصود، يُعالَج في §6.3):** `register_school` يعطي المدرسة الجديدة شهراً، ثم `dev_record_payment(kind='deposit')`
  يضيف شهراً آخر (`greatest(until, now) + 1 month`)، فمدرسة جديدة سُجّل عربونها من واجهة المطوّر يوم إنشائها تأخذ شهرين.

---

## 0.2 المصطلحات (مُلزِمة في الكود والواجهة)

| بالعربية في الواجهة | في الكود | المعنى |
|---|---|---|
| النشاطات والفعاليات | — | اسم الخانة الجديد في «المزيد» وعنوان الصفحة |
| النشاطات المدرسية | `Activities` (قائم) | المنشورات الحالية كما هي |
| الفعالية / مجموعة الفعالية | `SchoolEvents` (`school_events`) | رحلة أو خرجة أو حفل… **الفعالية هي المجموعة نفسها** (قائمة مشارِكين واحدة لكل فعالية) |
| المشارك | `EventParticipants` (`event_participants`) | تلميذ في مجموعة الفعالية |
| حقوق الفعالية | `school_events.fee` و`event_participants.fee_due` | المبلغ على كل مشارك (يُنسخ من الفعالية ويقبل التخفيض لمشارك) |
| تسجيل مؤقت / مهلة الدفع | `status = 'pending'` + `expires_at` | يُحجز المكان مدة `hold_hours` التي يحددها المدير، ثم يُحذف الاسم تلقائياً إن لم يُدفع |
| مصروف الفعالية | `EventExpenses` (`event_expenses`) | مبلغ + تاريخ + **ملاحظة إلزامية** |
| الفائدة | محسوبة | المحصَّل − المصاريف (والمتوقعة: المستحق − المصاريف) |
| حساب التجربة | `trial_accounts` (دليل) | شخص واحد يجرّب على جهاز أو أكثر؛ له وقت بدء ومدة واسم ورقم |
| جهاز التجربة | `trial_devices` (قائم، يُوسَّع) | جهاز ينتمي إلى حساب تجربة |
| بصمات الجهاز | `trial_signals` (دليل) | تجزئات SHA-256 لمعرّفات عتاد الجهاز (لا المعرّفات نفسها) |
| رمز الربط | `trial_link_codes` (دليل) | 6 أرقام صالحة 10 دقائق ولمرة واحدة |
| آخر ظهور | `last_seen_at` | آخر وقت فتح فيه تطبيقٌ المدرسةَ أو التجربةَ (لا «آخر إدخال كلمة سر») |

---

## 0.3 قرارات افتراضية (تُنفَّذ كما هي ما لم يغيّرها صاحب المشروع)

| رقم | القرار | لماذا | البديل إن رفضه صاحب المشروع |
|---|---|---|---|
| ق1 | **غيّره صاحب المشروع 2026-12-15:** التجارب المربوطة **تتزامن بياناتها** كالحسابات الحقيقية (الدليل، الترحيل `0010_trial_sync.sql`). النص الأصلي: ربط التجارب **يوحّد الحساب** (وقت البدء الأقدم، المدة، الاسم والرقم، المتابعة، التحويل) **ولا يزامن البيانات** بين الأجهزة: كل جهاز يبقى بقاعدة تجربته المحلية | التجربة بلا خادم أصلاً؛ مزامنة بيانات التجارب تحتاج خادماً مشتركاً للتجارب وكلفة وأماناً منفصلين | «تجربة سحابية»: مشروع Supabase مشترك للتجارب بعزل لكل حساب — مشروع كبير مستقل، يُخطَّط له وحده |
| ق2 | **بدء تجربة جديدة يتطلب إنترنت** مرة واحدة (يجب أن ينجح `claim_trial_v2`) في البناء المضمَّن فيه الدليل؛ متابعة تجربة جارية دون إنترنت تبقى مسموحة. **الويب لا يبدأ تجربة جديدة**، ويستطيع الانضمام إلى تجربة قائمة برمز الربط فقط | بلا هذا يكفي قطع الإنترنت لتجربة جديدة بعد الفورمات؛ والمتصفح بلا معرّف ثابت | إبقاء الفشل المفتوح (يضعف ب3) |
| ق3 | **أي دفعة** (كاملة أو جزئية) تُسجَّل للمشارك المؤقت تجعله «مؤكداً» وتلغي المهلة، والباقي يظهر ديناً عليه؛ وللمدير «تأكيد دون دفع» و«تمديد المهلة» | الإدارة قبلت مالاً فلا يُحذف الاسم | التأكيد بالدفع الكامل فقط |
| ق4 | مال الفعاليات **دفتر مستقل** (لا يُكتب في `expenses` ولا `payments`)، ويظهر في التقرير الشهري **بنداً مستقلاً** دون تغيير مجاميع البنود القائمة، مع سطر جديد «الصافي مع الفعاليات» | لا تختلط فائدة الرحلات بمال الدروس، ولا تنكسر تقارير/اختبارات قائمة | دمجها في المصاريف العامة |
| ق5 | «آخر ظهور» في **واجهة المطوّر** (للمدرسة بحسب التطبيق: الإدارة/الأستاذ/الوليّ، ولكل حساب تجربة ولكل جهاز فيه). «آخر ظهور» لكل حساب داخل المدرسة (يراه المالك) **اختياري** §5.4 لا يُنفَّذ إلا بطلب | عبارة «حساب مسجّل أو تجربة» تخص المطوّر (المالك لا يرى التجارب) | تنفيذ §5.4 أيضاً |
| ق6 | التسجيل المؤقت من تطبيق التلميذ **يتطلب إنترنت** (دالة خادم `register_event_hold`)، ولا يُكتب في طابور الإرسال | الأماكن محدودة والمهلة زمنية: يلزم جواب فوري (ممتلئة/مغلقة/مسجَّل) | كتابة محلية ومزامنة (رفض متأخر غامض للوليّ) |
| ق7 | الوليّ يعيد التسجيل المؤقت لنفس الابن في نفس الفعالية **مرتين على الأكثر** (`hold_count ≤ 2`)، ولا يستطيع تمديد المهلة | منع حجز المكان بلا نهاية | رقم آخر |
| ق8 | الحذف التلقائي **ناعم**: الحالة تصير `expired` (يبقى السجل للتاريخ ويظهر للمدير مطويّاً «حُذفوا تلقائياً لعدم الدفع»)، ولا يُحذف أي سجل نهائياً | السجلّ والتراجع وتطابق الأجهزة | — |
| ق9 | **غيّره صاحب المشروع 2026-12-15:** «يجب أن تنتقل كل المعلومات للحساب الحقيقي عند إنشائه»: بيانات الحساب متزامنة فتنتقل كلها من أول جهاز، ومعها الأولياء وحسابات الأساتذة والأولياء والعمّال (تُنشأ على الخادم بكلمات سر جديدة). النص الأصلي: مع أجهزة تجربة مربوطة، **تنتقل إلى المدرسة الحقيقية بيانات أول جهاز يدخل إليها** (السلوك القائم: لا نقل إلى مدرسة فيها بيانات)؛ يعرض المعالج §6 عدد تلاميذ كل جهاز ليُطلب من الزبون الدخول أولاً من الجهاز الأغنى | دمج قواعد تجارب منفصلة يكرّر التلاميذ | دمج آلي (غير مقترح) |

---

## 0.4 ترتيب العمل (كل مرحلة commit، والتحليل والاختبارات نظيفة قبل التالية)

| المرحلة | العمل | الأثر على القواعد | المراجع |
|---|---|---|---|
| أ | الفعاليات: الجداول والخدمات والصلاحيات (core) | **Drift v15** + ترحيل مدرسة **`0022_school_events.sql`** + `0001` المولَّد | §2.1–§2.5 |
| ب | الفعاليات: واجهة الإدارة (التبويبان، الفعالية، المشاركون، الدفع والوصل، المصاريف، الفائدة، الكانس) | — | §2.6–§2.8 |
| ج | الفعاليات: تطبيق التلميذ + دالة التسجيل المؤقت + الإشعارات + التقرير الشهري | (ضمن 0022) | §2.9–§2.12 |
| د | الدليل: حسابات التجربة والبصمات والربط وآخر الظهور (SQL + عملاء core) | ترحيل دليل **`0009_trial_accounts.sql`** | §3.2، §4.2، §5.1 |
| هـ | بصمات العتاد على الأجهزة (Kotlin لـAndroid، PowerShell/CIM لـWindows، Keychain لـiOS) وفرض ق2 | — | §3.1، §3.3 |
| و | واجهة الربط: بطاقة داخل التجربة، وخانة «ربط تجربة الجهاز» في شاشة الدخول، و«مدرستك جاهزة» | — | §4.3–§4.5 |
| ز | واجهة المطوّر: حسابات التجربة بأجهزتها، آخر الظهور، الدمج، **معالج التحويل** | (ضمن 0009) | §5.2–§5.3، §6 |
| ح | الوثائق والمساعد والدروس والترجمة الفرنسية والتحقق النهائي | — | §7، §8 |

ترتيب النشر لاحقاً (بإذن صاحب المشروع، **بعد** الدمج وقبل توزيع التطبيقات): `directory-deploy` (يطبّق 0009) ثم
`supabase-migrate-db` لكل مدرسة (يطبّق 0022) ثم البناء والإصدار. التطبيقات الجديدة يجب أن تتحمل دليلاً/خادماً لم يُحدَّث بعد
(§8.3).

---

## 1. قواعد عامة لكل المراحل

- كل حذف ناعم عبر `SyncWriter.softDelete`، وكل عملية متعددة الصفوف داخل `writer.runUndoGroup('<وصف عربي>', ...)` لتظهر في التراجع.
- المبالغ أعداد صحيحة بالدينار (`Money.format` للعرض). التواريخ `YYYY-MM-DD` (`DateKey`)، والأوقات ميلي ثانية UTC.
- الجداول الجديدة تُضاف إلى: `@DriftDatabase(tables:)`، خطوة `onUpgrade`، `SyncProfile._order` (آخر القائمة مع تعليق «الترحيل 0022»)،
  `school_data_workbook.dart` (تسميات عربية)، `packages/assistant/lib/src/schema_catalog.dart`، `tool/db_apply_migrations.py`
  (`VERIFY_SQL` و`EXPECTED_VERIFY` واختباره)، `supabase/tests/001_schema.sql`، `packages/core/test/data/purge_test.dart`.
- الاختبارات التي تبحث عن نص عربي (`find.text('النشاطات')`...) تُحدَّث مع تغيير النص.
- لا أسرار في المستودع ولا في التطبيقات ولا في الدليل (المعالج §6 لا يحفظ كلمات سر ولا رموز وصول أبداً).

---

## 2. ب1 — «النشاطات والفعاليات»

### 2.1 Drift (`packages/core/lib/src/data/local/tables/event_tables.dart` — ملف جديد)

كل الجداول `with SyncColumns`، وفهارسها بـ`@TableIndex` كما في `class_tables.dart`:

1. **`SchoolEvents`** — `@DataClassName('SchoolEventRow')`، فهارس `idx_school_events_date(startDate)`, `idx_school_events_updated(updatedAt)`:
   `title` text · `description` text default '' · `image` text nullable (Base64 بنفس `ActivityService.encodeImage`) ·
   `startDate` text · `endDate` text nullable · `startMinutes` int nullable (ساعة الانطلاق) · `location` text default '' ·
   `fee` int (≥ 0) · `capacity` int nullable (فارغ = بلا حد) · `holdHours` int default 48 (1–720) · `registrationDeadline` text
   nullable (آخر يوم يقبل التسجيل من التطبيق) · `levelIds` text nullable (JSON لمصفوفة معرّفات مستويات؛ فارغ = الكل) ·
   `published` bool default false (تظهر للأولياء ويُسمح بالتسجيل المؤقت) · `status` text default 'open'
   (`open`/`closed`/`finished`/`cancelled`) · `createdBy` text.
2. **`EventParticipants`** — `EventParticipantRow`، **فريد** `idx_event_participants_pair(eventId, studentId)`، و`(studentId)`، و`(eventId, status)`،
   و`(updatedAt)`: `eventId` → SchoolEvents · `studentId` → Students · `status` text (`pending`/`confirmed`/`cancelled`/`expired`) ·
   `source` text (`admin`/`parent`) · `requestedBy` text nullable (معرّف الوليّ) · `expiresAt` int nullable · `feeDue` int ·
   `holdCount` int default 0 · `note` text default '' · `confirmedAt` int nullable · `endedAt` int nullable (وقت الإلغاء/الانتهاء).
   **المعرّف محسوم:** أضف إلى `stable_id.dart`: `static String eventParticipant(String eventId, String studentId) =>
   _of('event_participant', [eventId, studentId]);` — فيلتقي سجل المدير وسجل الوليّ على صف واحد.
3. **`EventPayments`** — `EventPaymentRow`، فهارس `(eventId)`, `(participantId)`, `(studentId)`, **فريد** `(receiptNumber)`, `(updatedAt)`:
   `eventId` · `participantId` · `studentId` · `amount` int (> 0) · `receiptNumber` text · `paidAt` int · `paidBy` text · `note` text default ''.
4. **`EventExpenses`** — `EventExpenseRow`، فهارس `(eventId, date)`, `(updatedAt)`:
   `eventId` · `amount` int (> 0) · `date` text · `note` text (**إلزامية**، 2–300 حرف) · `createdBy` text.

الربط في `app_database.dart`: أضف الأربعة إلى قائمة الجداول بعد `StudentNotes`، و`schemaVersion => 15`، وخطوة:
`if (from < 15 && to >= 15) { createTable ×4; ثم كل فهرس بفحص وجوده في sqlite_master كما في خطوة 14 }` بتعليق «15: الفعاليات
(الترحيل 0022 على الخادم). جداول جديدة فقط». اختبار ترقية v14→v15 على نمط `packages/core/test/data/class_migration_test.dart`.

### 2.2 ترحيل الخادم `supabase/migrations/0022_school_events.sql`

على نمط `0021` بالحرف (رأس عربي يشرح، «إضافات فقط، آمن عند التكرار، انشر الخادم قبل التطبيقات»):
1. `create table if not exists` للأربعة بأعمدتها + `synced_at bigint not null default 0`، والفهارس (و`unique` لـ`(event_id, student_id)`
   و`receipt_number`)، ومشغّل `trg_sync_stamp`، وإضافتها إلى `supabase_realtime`.
2. **الصلاحيات:**
   - `select app.staff_rules('school_events', 'events', $$app.role() = 'parent' and published and deleted_at is null$$);`
   - `select app.staff_rules('event_participants', 'events', 'app.parent_of(student_id)');` — **لا إدراج ولا تعديل للوليّ** (الدالة §2.9 وحدها).
   - `select app.staff_rules('event_payments', 'events', 'app.parent_of(student_id)');`
   - `select app.staff_rules('event_expenses', 'events');`
   - **النشاطات تقبل الوحدتين** (إضافة لا سحب): أعد `app.staff_rules('activities', 'events', extra_select => $$app.can('groups','view')$$,
     extra_insert => $$app.can('groups','add')$$, extra_update => $$app.can('groups','edit') or app.can('groups','delete')$$)`
     فيبقى من له صلاحية «أفواج الدعم» على النشاطات كما كان.
   - `revoke all … from anon; grant select, insert, update … to authenticated;` للأربعة.
3. مشغّل حماية `app.guard_event_participant()` (before insert/update، على نمط `app.guard_student_note`): يرفض `fee_due < 0`،
   وحالة خارج الأربع، ويمنع أي دور غير الموظفين من الكتابة المباشرة.
4. الإشعارات (على نمط `app.notify_join_request`، دون أسماء في نص الدفع):
   - بعد إدراج/تحديث مشارك إلى `pending` من `source='parent'`: إشعار للمالك «تسجيل مؤقت في فعالية {عنوان}».
   - عند تغيّر الحالة إلى `confirmed` أو `expired` أو `cancelled`: إشعار لحساب الوليّ (أو حسابات أولياء الابن عبر
     `app.account_has_student`) «تأكّد تسجيل ابنك في {عنوان}» / «انتهت مهلة الدفع فحُذف ابنك من {عنوان}» / «أُلغي تسجيل…».
5. الدالتان العامتان §2.9 (`register_event_hold`، `cancel_event_hold`).
6. `supabase/tests/011_events.sql`: المدير يقرأ ويكتب؛ عامل بلا `events.view` يقرأ صفراً؛ عامل بـ`groups` فقط يدير النشاطات ولا يرى
   الفعاليات؛ الأستاذ لا يرى شيئاً؛ الوليّ يرى الفعاليات المنشورة فقط ومشاركات أبنائه ودفعاتهم، ولا يرى المصاريف، ولا يُدرج مباشرة؛
   كل نتائج الدالة (§2.9)؛ `expires_at` يُحسب بوقت الخادم؛ مشغّلات الإشعار.

### 2.3 الصلاحيات (`packages/core/lib/src/auth/permissions.dart`)

- أضف `events('events', 'النشاطات والفعاليات')` بعد `classes` (أفعال افتراضية view/add/edit/delete). المالك يملك كل شيء تلقائياً.
- حدّث كل `switch`/قائمة شاملة على `PermissionModule` (`grep -rn "PermissionModule\." packages apps --include=*.dart`)، وشاشة صلاحيات
  العامل، و`apps/admin/test/permissions_matrix_test.dart` و`packages/core/test/auth/permissions_test.dart`.
- تسجيل دفعة فعالية يشترط `events.edit` **و**`receive_money.use` (كبقية استلام المال)، ومصاريف الفعالية `events.edit`.

### 2.4 الخدمات (`packages/core/lib/src/domain/`)

**`event_service.dart` — `EventService(db, writer)`**
- ثوابت حقول التحقق: `fieldTitle`, `fieldDate`, `fieldFee`, `fieldCapacity`, `fieldHold`, `fieldDeadline`.
- `Stream<List<EventListItem>> watchAll({bool includeFinished = true})` — لكل فعالية: العدادات والمحصَّل والمصاريف والفائدة (استعلام SQL
  واحد بـ`customSelect` و`readsFrom` الجداول الأربعة؛ لا N+1).
- `Future<String> save({String? id, required title, description, startDate, endDate, startMinutes, location, required int fee,
  int? capacity, required int holdHours, registrationDeadline, List<String>? levelIds, bool published, String? image})` — تحقق:
  عنوان غير فارغ ≤ 120؛ `startDate` صالح؛ `endDate ≥ startDate`؛ `fee ≥ 0`؛ `capacity` فارغ أو ≥ 1 و**لا يقل عن عدد المؤكدين + المؤقتين
  الساريين**؛ `holdHours` 1–720؛ `registrationDeadline ≤ startDate`. تعديل الحقوق لا يغيّر `fee_due` للمشاركين الحاليين (يُعرض
  تنبيه في الواجهة: «الحقوق الجديدة للمشاركين الجدد فقط»).
- `setStatus(id, status)`؛ `remove(id)`: يُرفض إن كان للفعالية دفعات أو مصاريف («ألغِ الفعالية بدل حذفها»).
- `Stream<EventSummary> watchSummary(eventId)` — `EventSummary`: `fee`، `confirmed`، `pendingActive`، `expired`، `cancelled`،
  `seatsLeft?`، `expectedTotal` (Σ fee_due للمؤكدين والمؤقتين الساريين)، `collected` (Σ الدفعات)، `outstanding`
  (Σ max(0, fee_due − مدفوع) للمؤكدين)، `expenses` (Σ المصاريف)، `profitNow = collected − expenses`،
  `profitExpected = expectedTotal − expenses`، `paidFully`، `paidPartly`، `unpaid`.

**`event_participant_service.dart` — `EventParticipantService(db, writer, PaymentService device)`**
- **الحالة الفعلية** (دالة خالصة مختبَرة، تُستعمل في كل استعلام وواجهة):
  `EventParticipantState effective({status, expiresAt, paid, nowMs})`: `paid > 0` ⇒ `confirmed` دائماً (ولو كانت المخزَّنة `expired`)؛
  `pending` و`expiresAt <= now` ⇒ `expired`؛ وإلا المخزَّنة.
- `addStudents(eventId, studentIds)` — للمدير: `status='confirmed'`, `source='admin'`, `feeDue = event.fee`, المعرّف
  `StableId.eventParticipant`. يُرفض تجاوز السعة. تلميذ له صف `cancelled`/`expired` يُعاد إلى `confirmed` (الصف نفسه).
- `recordPayment(participantId, amount, {note})` → رقم وصل `'${await device.receiptPrefix()}-E'+n` (نسخ `nextReceiptNumber` من
  `class_fee_service.dart:687` على جدول `event_payments`)، ثم تأكيد المشارك وإلغاء مهلته (ق3)، داخل `runUndoGroup('دفع حقوق الفعالية $receipt')`.
  يُرفض `amount ≤ 0`؛ ويُسمح بأكثر من الباقي؟ **لا**: الحد = الباقي (رسالة «المبلغ أكبر من الباقي {n} دج»).
- `deletePayment(paymentId)` (تراجع)، `confirmWithoutPayment(id)`، `extendHold(id, hours)` (للمدير وحده، يحسب من الآن)،
  `setFeeDue(id, amount)` (تخفيض/إعفاء، ≥ المدفوع)، `cancel(id)` (`status='cancelled'`, `endedAt`)،
  `watchParticipants(eventId)` → `EventParticipantItem` (الاسم، المستوى، هاتف الوليّ، المدفوع، الحالة الفعلية، الوقت المتبقي).

**`event_expense_service.dart` — `EventExpenseService(db, writer)`**: `add/update/remove` (الملاحظة إلزامية)، `watch(eventId)`.

**`event_expiry_service.dart` — `EventExpiryService(db, writer)`**
- `Future<int> sweep(int nowMs)`: (1) كل `pending` منتهٍ **بلا أي دفعة** ⇒ `status='expired'`, `endedAt=now`؛ (2) **إصلاح السباق:** كل
  `expired` له دفعة ⇒ `confirmed` (دفعة سُجّلت دون إنترنت قبل الموعد ووصلت بعده). داخل `runUndoGroup('انتهاء مهل الفعاليات')`، ويعيد العدد.
- يُشغَّل من تطبيق الإدارة فقط (§2.8). الخادم لا يكتب `expired` أبداً؛ يحسب الحالة الفعلية في دالته وحسب.

صدّر الكل من `packages/core/lib/school_core.dart`. ومزوّدات Riverpod في ملف الشاشة كما في `activities_screen.dart`.

### 2.5 ما يُحدَّث أيضاً في core
- `SyncProfile`: الجداول الأربعة آخر `_order`، وفي `forRole`: للوليّ والأستاذ `SyncTable(name, push: false)` للأربعة (الوليّ يكتب
  بالدالة فقط).
- `TrialTransfer`: لا تغيير (الجداول تُنقل تلقائياً لأنها في `SyncProfile.tableNames`) — أضف حالة إلى `trial_transfer_test.dart` تثبت ذلك.
- `MonthlyFinanceReports` (ق4): `eventIncomeAmount/Count` (من `event_payments` بـ`paid_at` في الشهر) و`eventExpenseAmount/Count`
  (من `event_expenses` بـ`date` في الشهر) و`netWithEvents`؛ وفي PDF التقرير قسم «الفعاليات». **لا يتغير أي مجموع قائم.**
- `school_data_workbook.dart`: `'school_events': 'الفعاليات'`, `'event_participants': 'المشاركون في الفعاليات'`,
  `'event_payments': 'دفعات الفعاليات'`, `'event_expenses': 'مصاريف الفعاليات'`.

### 2.6 واجهة الإدارة — التسمية والتبويبان

- `more_page.dart`: المدخل يصير `label: tr('النشاطات والفعاليات')`، `icon: Icons.celebration_outlined`، **بلا** `features`،
  وبدل `requires: groups`: `anyPermissions: {PermissionModule.events: view, PermissionModule.groups: view}`.
- `admin_tabs.dart`: `AppPage('/activities')` بلا `feature`، و`anyPermissions` نفسها؛ تبني `ActivitiesAndEventsScreen(initialTab:
  state.uri.queryParameters['tab'] == 'events' ? 1 : 0)`. وصفحات جديدة: `/events/new` (events/add)، `/events/:id` (events/view)،
  `/events/:id/edit` (events/edit) — **`/events/new` قبل `/events/:id`** كما في بقية المسارات.
- مجلد جديد `apps/admin/lib/screens/events/`:
  - `activities_and_events_screen.dart`: `ClayAppBar(title: 'النشاطات والفعاليات')` + `TabBar`: «النشاطات المدرسية» (محتوى
    `ActivitiesScreen` الحالي بعد نقله إلى ودجت `ActivitiesTab` دون تغيير سلوكه؛ صلاحياتها `events` **أو** `groups`) و«الفعاليات»
    (يظهر لمن له `events.view` فقط؛ غيره يرى تبويباً واحداً).
  - `events_tab.dart`: زر «فعالية جديدة» (events.add)، ورقائق تصفية «جارية / منتهية / ملغاة»، وبطاقة لكل فعالية: الصورة المصغرة،
    العنوان، التاريخ والمكان، «الحقوق {fee} دج»، «مؤكد {n} · مؤقت {m}{ / السعة c}»، «المحصَّل {x} من {y}»، شارة الفائدة (خضراء
    موجبة، حمراء سالبة)، شارة الحالة، وشارة «منشورة للأولياء».
  - `event_form_screen.dart`: الحقول §2.1 بالترتيب: العنوان، الوصف، التاريخ (ومن-إلى اختياري)، ساعة الانطلاق، المكان، **حقوق
    الفعالية**، السعة (اختياري)، **مهلة التسجيل المؤقت** (أزرار جاهزة: 12 ساعة، 24 ساعة، 48 ساعة، 3 أيام، 7 أيام، أو رقم بالساعات)
    مع شرح «من يسجّل ابنه من تطبيق التلميذ يُحجز مكانه هذه المدة؛ إن لم تُدفع الحقوق خلالها يُحذف اسمه تلقائياً»، آخر يوم
    للتسجيل (اختياري)، المستويات المعنية (اختياري، اختيار متعدد من `levels`)، مفتاح «تظهر للأولياء ويمكنهم التسجيل المؤقت»، والصورة.

### 2.7 واجهة الإدارة — صفحة الفعالية (`event_details_screen.dart`)

- **أعلى الصفحة (الفائدة):** `ClayCard` بأربع خانات على نمط `_KpiCard` في `apps/admin/lib/screens/dashboard_screen.dart:439` وبطاقة
  مال الفوج `GroupMoneyCard` في `group_details_screen.dart:670` (لا يوجد ودجت `ClayStat`؛ إن احتجت ودجتاً مشتركاً فانقل `_KpiCard`
  إلى `packages/ui` باسم `ClayKpiTile` دون تغيير شكله): «المحصَّل»، «المصاريف»،
  **«الفائدة الآن»** (المحصَّل − المصاريف، ملوّنة)، «الفائدة المتوقعة» (المستحق − المصاريف)؛ وتحتها سطر: «مؤكد {n} · مؤقت {m} · الأماكن
  الباقية {k} · الباقي على المشاركين {o} دج». وزرّا «تعديل» و«تغيير الحالة» (مفتوحة/مغلقة/انتهت/ملغاة).
- تبويبان:
  1. **«المشاركون»**: زر «إضافة تلاميذ» (`pickExistingStudents` من `apps/admin/lib/screens/student_picker.dart`، اختيار متعدد)، رقائق
     تصفية (الكل، مؤكد، مؤقت، لم يدفع، دفع جزءاً، دفع كاملاً)، وصف لكل مشارك: الاسم والمستوى، شارة الحالة («مؤقت — يُحذف بعد 5 س
     12 د» بعدّ تنازلي يتحدث كل دقيقة، «مؤكد»)، «دفع {p} من {fee_due}»، وأفعال: **«تسجيل دفع»** (حوار بمبلغ مقترح = الباقي، ثم
     طباعة/مشاركة الوصل بنفس `receipt_action.dart`/`payment_receipt.dart` المستعمل لرسوم الأقسام)، «تأكيد دون دفع»، «تمديد المهلة»،
     «تعديل الحقوق»، «إلغاء التسجيل»، «اتصال بالوليّ». وفي الأسفل قسم مطويّ **«حُذفوا تلقائياً لعدم الدفع ({n})»** و«ملغاة ({n})»
     بزر «إعادة» (يعيد التلميذ مؤكداً).
  2. **«المصاريف»**: زر «إضافة مصروف» (حوار: المبلغ، التاريخ، **الملاحظة** إلزامية بتلميح «مثال: كراء الحافلة، تذاكر الدخول، وجبات»)،
     وقائمة المصاريف بملاحظاتها وتعديل/حذف، ومجموعها.
- (اختياري ضمن المرحلة إن بقي وقت) زر «طباعة قائمة المشاركين» PDF بنمط `group_sheet_pdf.dart`.

### 2.8 الكانس التلقائي (تطبيق الإدارة)

`apps/admin/lib/screens/events/event_expiry_lifecycle.dart` — `EventExpirySweeperLifecycle` (على نمط `SmsAutoSenderLifecycle`
و`DriveBackupLifecycle`) يُلفّ به التطبيق في `apps/admin/lib/main.dart` (`wrapApp`): يشغّل `EventExpiryService.sweep(now)` عند بدء
الجلسة، وعند العودة للتطبيق (`AppLifecycleState.resumed`)، وكل 15 دقيقة، **فقط** لمستخدم له `events.edit` (أو المالك). الواجهة لا
تنتظر الكانس: كل ما يُعرض يمرّ بـ`effective()`، فيختفي الاسم في وقته حتى دون كانس أو إنترنت.

### 2.9 تطبيق التلميذ/الوليّ

- الخادم (`0022`): `public.register_event_hold(p_event_id text, p_student_id text, p_participant_id text) returns text` (security
  definer، `search_path = public`)، يعيد إحدى: `ok`، `confirmed` (فعالية مجانية: يُسجَّل مؤكداً مباشرة)، `exists` (مسجَّل مؤقتاً سارياً
  أو مؤكد)، `full`، `closed` (غير منشورة/غير مفتوحة/فات آخر يوم/بدأت)، `level` (مستوى الابن خارج المستويات)، `limit` (ق7)، `denied`
  (ليس ابنه). الخطوات: `app.role() = 'parent' and app.parent_of(p_student_id)`؛ قفل `pg_advisory_xact_lock(hashtext('event:'||p_event_id))`؛
  السعة = المؤكدون + المؤقتون الساريون (`expires_at > now_ms`) + من لهم دفعة؛ صف قائم للزوج ⇒ يُحدَّث هو (ويُزاد `hold_count`)، وإلا
  يُدرج بالمعرّف `p_participant_id` (يحسبه التطبيق بـ`StableId.eventParticipant`؛ يُرفض إن لم يكن UUID)؛ `fee_due = fee`؛
  `expires_at = now_ms + hold_hours*3600000` **بوقت الخادم**؛ `source='parent'`, `requested_by = app.entity_id()`.
  و`public.cancel_event_hold(p_event_id, p_student_id) returns text` (`ok`/`not_found`/`paid`): الوليّ يلغي تسجيلاً **مؤقتاً بلا دفعة** فقط.
  `grant execute … to authenticated` فقط (لا anon).
- core: `EventHoldService` (عميل HTTP للدالتين بجلسة المستخدم، على نمط `public_catalog.dart`/`password_recovery.dart`) يعيد
  `EventHoldResult` (تعداد بالقيم أعلاه + `offline` + `unavailable` لخادم بلا 0022 أي 404)، ثم يطلب مزامنة فورية (`runtime.sync`) ليظهر الصف.
- `apps/student/lib/screens/events_screen.dart` + `AppPage('/events')` في `student_tabs.dart`، وزر «الفعاليات» بجوار «المواد
  والنشاطات» في الرئيسية (`_ExploreButton` → صف من زرّين) مع شارة بعدد الفعاليات المفتوحة. الصفحة: لكل فعالية منشورة بطاقة (الصورة،
  العنوان، التاريخ والمكان، **الحقوق**، الأماكن الباقية إن حُدّدت سعة، آخر يوم للتسجيل، الوصف)، ولكل ابن سطر حالته: «غير مسجّل» بزر
  **«تسجيل مؤقت»**، أو «مسجّل مؤقتاً — ادفع {fee} دج في المدرسة قبل {الموعد}» مع عدّ تنازلي وزر «إلغاء»، أو «مؤكد — دُفع {p} من {fee}»،
  أو «انتهت المهلة فحُذف التسجيل».
- حوار التأكيد قبل التسجيل (نص مُلزِم): «سيُحجز مكان {الابن} في «{الفعالية}» لمدة {المهلة}. ادفع حقوق الفعالية ({fee} دج) في المدرسة
  خلال هذه المدة، وإلا يُحذف اسمه من المجموعة تلقائياً.» زرّان: «تسجيل مؤقت» و«إلغاء». رسائل النتائج: `full` «اكتملت الأماكن»،
  `closed` «التسجيل مغلق في هذه الفعالية»، `limit` «لا يمكن حجز مكان جديد لهذا الابن في هذه الفعالية؛ تواصل مع المدرسة»، `offline`
  «يلزم اتصال بالإنترنت للتسجيل»، `unavailable` «هذه الميزة غير متاحة بعد في مدرستك».
- `apps/student/lib/screens/payments_screen.dart`: قسم «حقوق الفعاليات» (دفعات الابن ووصولاتها، قراءة فقط).
- (اختياري، مرحلة لاحقة بطلب) رسائل SMS: أنواع `event_hold`/`event_confirmed`/`event_expired` في `sms_templates.dart` و`SmsKindPolicy`،
  مطفأة افتراضياً.

### 2.10 الحالات الحدّية التي يجب أن تغطيها الاختبارات

- وليّان (أب وأم مربوطان بالابن نفسه) يسجّلانه في اللحظة نفسها ⇒ صف واحد (`exists` للثاني).
- آخر مكان: وليّان مختلفان في اللحظة نفسها ⇒ واحد `ok` وواحد `full` (القفل).
- المدير يضيف دون إنترنت تلميذاً سجّله وليّه مؤقتاً ⇒ المعرّف نفسه ⇒ يندمجان (آخر تعديل يفوز) ولا رفض من الخادم.
- دفعة سُجّلت دون إنترنت قبل الموعد ووصلت بعد أن كنس جهاز آخر الصف ⇒ `effective` = مؤكد، والكانس التالي يصلح المخزَّن.
- فعالية مجانية ⇒ تأكيد مباشر بلا مهلة. تعديل الحقوق بعد التسجيل ⇒ لا يمسّ `fee_due` القائم.
- تقليل السعة تحت عدد الحاليين ⇒ رفض. حذف فعالية لها دفعات ⇒ رفض.
- مدرسة «أقسام خاصة فقط» ترى «النشاطات والفعاليات».
- نقل بيانات تجربة فيها فعاليات ⇒ تنتقل.

### 2.11 الاختبارات (أسماء الملفات)

core: `test/domain/event_service_test.dart` (التحقق، الملخص والفائدة بأرقام محسوبة يدوياً)، `event_participant_service_test.dart`
(الإضافة، الدفع وأرقام `-E`، `effective`، التمديد، التخفيض، الإلغاء والإعادة، السعة)، `event_expiry_service_test.dart` (الكنس وإصلاح
السباق)، `event_expense_service_test.dart`، `test/data/event_migration_test.dart` (v14→v15)، تحديث `purge_test.dart`
و`watch_dependencies_test.dart` (المفتاح «النشاطات») و`monthly_finance_report_test.dart` و`trial_transfer_test.dart`
و`supabase_schema_test.dart`. admin: `events_screens_test.dart` (التبويبان، الصلاحيات، إنشاء فعالية، الدفع والوصل، المصاريف، أرقام الفائدة،
القسم المطويّ)، تحديث `permissions_matrix_test.dart` واختبارات «المزيد». student: `events_test.dart` (كل نتائج الدالة بمصدر وهمي،
العدّ التنازلي، الإلغاء). SQL: `supabase/tests/011_events.sql`.

### 2.12 معايير القبول (ب1)

1. «المزيد» يعرض «النشاطات والفعاليات» لكل مدرسة، بتبويبين، والنشاطات القديمة كما هي.
2. المدير ينشئ فعالية بحقوق ومهلة، يضيف تلاميذ، يسجّل دفعاتهم بوصل، ويضيف مصاريف بملاحظاتها، ويرى الفائدة أعلى الصفحة صحيحة.
3. الوليّ يرى الفعالية المنشورة ويسجّل ابنه مؤقتاً؛ يصل المالكَ إشعار؛ إن لم يُدفع خلال المهلة يختفي الاسم من المجموعة في وقته
   (ويصل الوليَّ إشعار)، وإن دُفع يصير مؤكداً.

---

## 3. ب3 — التجربة مرة واحدة لكل جهاز ولو بعد الفورمات

### 3.1 بصمات متعددة بأوزان (العميل)

استبدل البصمة الواحدة بقائمة بصمات؛ كل بصمة = `sha256('school-trial|<kind>|<value>')` (المعرّف الخام لا يغادر الجهاز). ملف
`apps/admin/lib/trial_device.dart` يصير يعيد `TrialDeviceIdentity { String primary; List<TrialSignal> signals; String platform; String label; }`
حيث `primary` = البصمة القديمة نفسها (`trialDeviceHash(platform, deviceId)`) **للتوافق** مع الدليل والأجهزة القديمة.

| المنصة | النوع `kind` | المصدر | الوزن | يبقى بعد الفورمات؟ |
|---|---|---|---|---|
| Android | `android_id` | `AndroidId().getId()` (قائم) | 2 | لا (يتغير بضبط المصنع) |
| Android | `widevine` | `MediaDrm(WIDEVINE_UUID).getPropertyByteArray(PROPERTY_DEVICE_UNIQUE_ID)` عبر MethodChannel جديد `dz.school.admin/trial_signals` في `MainActivity.kt` (UUID Widevine `edef8ba9-79d6-4ace-a3c8-27dcd51d21ed`، `close()`/`release()` في finally، أي استثناء ⇒ لا بصمة) | 2 | **نعم** في أغلب الأجهزة (يُتحقق على جهاز حقيقي ويُسجَّل في §9) |
| Windows | `win_machine` | `windowsInfo.deviceId` (قائم، من السجل) | 2 | لا |
| Windows | `smbios_uuid` | `Win32_ComputerSystemProduct.UUID` | 1 | **نعم** (اللوحة الأم) |
| Windows | `board_serial` | `Win32_BaseBoard.SerialNumber` | 1 | نعم |
| Windows | `bios_serial` | `Win32_BIOS.SerialNumber` | 1 | نعم |
| Windows | `disk_serial` | الرقم التسلسلي لقرص `C:` (`(Get-Partition -DriveLetter C \| Get-Disk).SerialNumber`) | 1 | نعم ما لم يُبدَّل القرص |
| iOS | `ios_vendor` | `identifierForVendor` (قائم) | 2 | لا |
| iOS | `keychain` | UUID عشوائي يُحفظ مرة في Keychain عبر `flutter_secure_storage` (`KeychainAccessibility.first_unlock`) | 2 | يبقى بعد إعادة التثبيت (لا بعد مسح الجهاز) |
| الويب | `web_local` | `TrialContactStore.localId` (قائم) | 0 | لا — ولا يبدأ تجربة جديدة (ق2) |

- قراءة Windows: **PowerShell CIM** (لا `wmic` فقد أُزيل من Windows 11 الحديث): `Process.run('powershell', ['-NoProfile',
  '-NonInteractive', '-Command', '<سكربت يطبع JSON بالحقول الأربعة>'])` بمهلة 8 ثوانٍ، ونافذة مخفية؛ وتُخزَّن النتيجة في `JsonBox`
  (`trial_signals_admin`) فلا يُشغَّل PowerShell في كل فتح. أي فشل ⇒ البصمات المتاحة فقط.
- **مرشِّح القيم الوهمية** (دالة خالصة `TrialSignals.clean(kind, raw)` في core، مختبَرة): يرفض الفارغ، وما كله `0` أو `F`،
  و`03000200-0400-0500-0006-000700080009`، و`00000000-0000-0000-0000-000000000000`، و`FFFFFFFF-FFFF-FFFF-FFFF-FFFFFFFFFFFF`، و(بلا
  حساسية لحالة الأحرف) `Default string`، `To be filled by O.E.M.`، `To Be Filled By O.E.M.`، `None`، `Not Applicable`، `System Serial
  Number`، `Base Board Serial Number`، `0`، `123456789`، `Chassis Serial Number`، وأي قيمة أقصر من 4 رموز.
- `label` للعرض في واجهة المطوّر: Android `"${Build.MANUFACTURER} ${Build.MODEL}"`، Windows `"<اسم الحاسوب> · <الصانع> <الطراز>"`،
  iOS اسم الطراز. **لا يُرسل أي معرّف خام.**

### 3.2 المطابقة في الدليل (`directory/supabase/migrations/0009_trial_accounts.sql`)

(الترحيل نفسه يحمل §4.2 و§5.1؛ كله آمن عند التكرار، و**إضافات فقط** مع ترحيل بيانات `trial_devices` القائمة.)

1. جداول جديدة (مغلقة بالمفتاح العام، `enable row level security` و`revoke all` من public/anon/authenticated):
   - `public.trial_accounts(id uuid pk default gen_random_uuid(), started_at timestamptz not null, trial_days int check 1..365 null,
     contact_name text, contact_phone text, contact_at timestamptz, followed bool not null default false, school_name text check ≤ 80,
     last_seen_at timestamptz, converted_school_id uuid null references schools(id) on delete set null, converted_at timestamptz,
     conversion jsonb not null default '{}', merged_into uuid null references trial_accounts(id), created_at timestamptz not null default now())`
     + فهرس `(contact_phone) where merged_into is null`.
   - أعمدة جديدة في `public.trial_devices`: `account_id uuid references trial_accounts(id)`, `platform text`, `label text check ≤ 120`,
     `first_seen_at timestamptz default now()`, `last_seen_at timestamptz`, `app_version text check ≤ 40`, `stats jsonb` (أعداد فقط:
     `{"students":n,"teachers":n,"groups":n}`).
   - `public.trial_signals(signal_hash text pk check ~ '^[0-9a-f]{64}$', kind text not null, weight int not null, account_id uuid not null,
     device_hash text not null, first_seen_at timestamptz default now())`.
2. **ترحيل البيانات القائمة:** لكل صف `trial_devices` بلا `account_id`: أنشئ `trial_accounts` بنسخ `started_at`، `trial_days`،
   `contact_*`، `followed`؛ واربط الجهاز به؛ وأدرج بصمة `kind='legacy'`, `weight=2` بـ`device_hash` نفسه. (اختبار يثبت أن عدد الحسابات =
   عدد الأجهزة القديمة وأن `dev_overview` القديم يعطي النتيجة نفسها.)
3. `app.weight_of(kind text) returns int`: `legacy/android_id/widevine/win_machine/ios_vendor/keychain` = 2؛
   `smbios_uuid/board_serial/bios_serial/disk_serial` = 1؛ غير ذلك 0 (لا يُخزَّن).
4. `app.find_trial_account(p_device text, p_signals jsonb) returns uuid`: الحساب الحيّ (`merged_into is null`، يُتبع `merged_into`
   إلى الجذر) لجهاز بنفس `device_hash`، وإلا الحساب الذي **مجموع أوزان** بصماته المطابقة ≥ 2 (أعلى مجموع، ثم الأقدم). بصمة واحدة
   بوزن 1 لا تكفي وحدها (حماية من قيمة عتاد مكرّرة لم يمسكها المرشّح).
5. `public.claim_trial_v2(p_device text, p_signals jsonb, p_platform text, p_label text, p_app_version text, p_school_name text,
   p_stats jsonb, p_start boolean) returns jsonb` — `app.throttle(60)`؛ يتحقق من الصيغ (بصمات hex64، `kind` معروف، ≤ 12 بصمة)؛
   يجد الحساب (4)؛ **إن لم يوجد و`p_start` = false يعيد `{"state":"none"}` دون إنشاء شيء** (فتح التطبيق لا يستهلك تجربة)، وإن
   `p_start` = true ينشئ حساباً بوقت `now()`؛ يربط الجهاز ويضيف البصمات الجديدة إلى الحساب (`on conflict do nothing`)؛ يحدّث
   `last_seen_at` للجهاز والحساب، و`label/platform/app_version/stats/school_name` إن أُرسلت؛ ويعيد:
   `{"state":"trial","started_at","now","days":coalesce(trial_days,3),"devices":<عدد>,"contact_known":<bool>,
     "converted":null | {"school":<اسم المدرسة>,"phone_hint":"05•••••368"}}`.
6. `claim_trial(p_device)` القديم يبقى (لإصدارات منشورة): يصير غلافاً لـ`claim_trial_v2(p_device, '[]', null, null, null, null, null,
   true)` ويعيد الشكل القديم `{started_at, now, days}`.
7. `trial_contact(p_device, p_name, p_phone)` (التوقيع نفسه، يعيد boolean كما هو): بعد الحفظ في الحساب، **إن وُجد حساب حيّ آخر بنفس
   الرقم يُدمج الحسابان** (`app.merge_trial_accounts`، §4.2) فيبقى الأقدم. (التطبيق الجديد يعيد `claim_trial_v2` بعد إرسال الاسم والرقم
   فيتبنّى الوقت الأقدم فوراً.)
8. اختبارات `directory/supabase/tests/008_trial_accounts.sql`: الترحيل القديم؛ جهاز بعد «فورمات Windows» (يتغير `win_machine` وتبقى
   `smbios_uuid`+`board_serial`) ⇒ الحساب نفسه؛ بصمة عتاد واحدة مشتركة بين جهازين مختلفين ⇒ حسابان؛ Android بعد ضبط المصنع (`widevine`
   نفسه، `android_id` جديد) ⇒ الحساب نفسه؛ `p_start=false` لا ينشئ؛ الرقم نفسه ⇒ دمج والأقدم يبقى؛ `claim_trial` القديم ما زال يعمل.

### 3.3 العميل وفرض ق2

- core `school_license.dart`: `TrialClaimService.claim(TrialDeviceIdentity id, {required bool start, String? schoolName,
  Map<String,int>? stats})` → `TrialClaim` يضيف `devices`، `contactKnown`، `converted (TrialConversion? {school, phoneHint})`،
  و`TrialClaimState {none, trial}`. `HttpTrialClaimService` ينادي `claim_trial_v2`، و**عند 404** يرجع إلى `claim_trial` القديم (دليل لم
  يُحدَّث) فيبقى السلوك القديم.
- `school_bootstrap.dart`:
  - `deviceHash` يبقى (توافق الاختبارات) ويُضاف `deviceIdentity: Future<TrialDeviceIdentity?> Function()?`؛ `apps/admin/lib/main.dart`
    يمرّر الاثنين.
  - `_startTrial`: إن كان الدليل مضبوطاً (`_claims != null`): **يلزم نجاح** `claim(start: true)`؛ عند فشل الاتصال تظهر رسالة «يلزم
    اتصال بالإنترنت لبدء التجربة أول مرة. أعد المحاولة بعد الاتصال.» ولا تبدأ التجربة. في الويب (`kIsWeb`) زر «تجريب البرنامج» لا يبدأ
    تجربة جديدة: يعرض «التجربة الجديدة متاحة في تطبيق Android أو Windows. إن كنت تجرّب على جهاز آخر فاربط هذا المتصفح بتجربتك:
    «ربط تجربة الجهاز» ← «إدخال رمز».» (التجربة الجارية القديمة في متصفح تبقى تعمل.)
  - `_boot` عند `TrialPhase.none` على جهاز بلا ملف تجربة: يسأل `claim(start: false)` بصمت؛ إن أعاد `trial` (جهاز جرّب ثم فُرمت)
    يتبنّاه (`TrialStore.adopt`) فيظهر الزر «متابعة التجربة» أو «انتهت أيام التجربة» بدل «تجريب البرنامج».
  - `_reclaimTrial` يرسل `stats` (عدّ `students`/`teachers`/`groups` من قاعدة التجربة) و`schoolName` (إعداد `school_name`) و`label`.
  - إن أعاد الدليل `contactKnown: true` لا تُعرض شاشة الاسم والرقم (`TrialContactStore.markKnownRemotely()`).
- اختبارات: `packages/core/test/app/trial_claim_v2_test.dart` (التحليل، الرجوع إلى v1 عند 404، `state none`)، و`trial_signals_test.dart`
  (المرشِّح والتجزئة)، و`packages/ui/test/shell/school_bootstrap_test.dart` (البدء دون إنترنت مرفوض مع دليل ومسموح دونه، جهاز مفرمت
  يتبنّى تجربته المنتهية، الويب لا يبدأ تجربة).

### 3.4 معايير القبول (ب3)
- حذف التطبيق وإعادة تثبيته، أو مسح بياناته، أو فورمات Windows مع اللوحة الأم نفسها، أو ضبط مصنع Android (حيث يثبت Widevine)، أو
  تجربة برقم هاتف سبق أن جرّب ⇒ لا تجربة جديدة (يعود الوقت الأول).
- **حدود معلنة تُكتب في OPERATIONS:** تبديل اللوحة الأم والقرص معاً، أو هاتف لا يعطي Widevine، مع رقم هاتف جديد، قد يُعدّ جهازاً جديداً؛
  وللمطوّر «احتمال تكرار» و«دمج» (§5.2) لهذه الحالات. المستودع علني فلا حماية مطلقة من مبرمج يعدّل التطبيق.

---

## 4. ب2 — ربط التجارب برمز من 6 أرقام

### 4.1 التدفق كما يراه الزبون (مُلزِم)

1. **في الجهاز الأول (داخل التجربة):** عند دخول التطبيق في وضع التجربة تظهر **بطاقة/حوار** «اربط تجربتك بجهاز آخر» بنص: «تجرّب
   على الحاسوب والهاتف؟ أنشئ رمزاً من 6 أرقام واكتبه في الجهاز الآخر، فتصير الأجهزة كلها حساب تجربة واحداً.» وأزرار: **«إنشاء رمز
   الربط»**، «لاحقاً»، «لا تُظهرها ثانية». تظهر مرة في اليوم على الأكثر ما دام للحساب جهاز واحد ولم يُخترْ «لا تُظهرها ثانية»
   (يُحفظ في `JsonBox('trial_link_prompt_admin')`). وزر **«ربط جهاز»** دائم في `LicenseBanner` أثناء التجربة.
2. **إن وافق:** يظهر الرمز بخط كبير `123 456` (أرقام لاتينية، اتجاه LTR) مع عدّ تنازلي «صالح 10:00»، وزر «نسخ»، وتعليمات: «في الجهاز
   الآخر افتح تطبيق الإدارة ← «ربط تجربة الجهاز» ← «إدخال رمز» ← اكتب هذا الرمز.» تسأل الشاشة الدليل كل 6 ثوانٍ؛ حين يُستعمل الرمز:
   «✓ رُبط {label}. صار حساب تجربتك واحداً على {n} أجهزة.» ثم يعيد الجهاز `claim` فيتبنّى الحساب الأقدم.
3. **في الجهاز الآخر (شاشة الدخول، تطبيق الإدارة، والدليل مضبوط):** تحت «تجريب البرنامج» خانة **«ربط تجربة الجهاز»**؛ الضغط يفتح
   ورقة بزرّين: **«إنشاء رمز»** و**«إدخال رمز»**.
   - «إدخال رمز»: حقل 6 أرقام (لوحة أرقام، يقبل الأرقام العربية والهندية ويحوّلها) ← «ربط» ← النتيجة: تجربة سارية ⇒ يدخل التجربة مباشرة
     (دون شاشة الاسم والرقم إن كانا معروفين)؛ منتهية ⇒ شاشة «انتهت أيام التجربة»؛ محوّلة ⇒ «مدرستك الحقيقية جاهزة» (§4.5)؛ خطأ ⇒ «الرمز
     غير صحيح أو انتهت صلاحيته»؛ كثرة محاولات ⇒ «محاولات كثيرة، انتظر 10 دقائق».
   - «إنشاء رمز» (الجهاز يريد أن يكون مصدر الرمز، كالجهاز الأقدم): إن لم تبدأ تجربة على هذا الجهاز يُسأل «ستبدأ التجربة على هذا الجهاز
     ثم يظهر الرمز» (تدفق البدء المعتاد بشروطه §3.3) ثم يظهر الرمز كما في (2).
4. **بعد الربط:** الحساب واحد = **الأقدم بدءاً** (عند التساوي الأقدم إنشاءً): وقت البدء الأقدم ومدته، والاسم والرقم (من الأقدم، وإلا من
   الآخر)، و«تمّت المتابعة» إن عُلّمت في أيٍّ منهما. كل جهاز يتبنّى ذلك عند فتحه التالي (أو فوراً في الجهازين المعنيين). الربط لا يطيل
   تجربة أبداً (الوقت الأقدم يفوز)، وبيانات كل جهاز تبقى عليه (ق1)، ونص `LicenseBanner` في التجربة يصير: «تجربة: بقي {n} · مرتبطة
   بـ{d} أجهزة · بيانات كل جهاز عليه» حين `devices > 1`.

### 4.2 الدليل (ضمن `0009_trial_accounts.sql`)

1. `public.trial_link_codes(code_hash text pk, account_id uuid not null, created_by_device text not null, expires_at timestamptz not null,
   used_at timestamptz, used_by_device text, created_at timestamptz default now())`، مغلق بالمفتاح العام. `code_hash =
   encode(sha256(convert_to('trial-link|'||code,'UTF8')),'hex')`.
2. `app.merge_trial_accounts(a uuid, b uuid) returns uuid`: الجذر لكلٍّ (اتباع `merged_into`)؛ إن تساويا يعيده؛ الباقي = الأقدم
   `started_at` ثم `created_at`؛ ينقل `trial_devices.account_id` و`trial_signals.account_id` و`trial_link_codes.account_id` إلى الباقي؛
   يملأ في الباقي ما كان فارغاً من `contact_*` و`school_name` و`trial_days` و`converted_*` من الآخر؛ `followed = s.followed or o.followed`؛
   `last_seen_at = greatest(...)`؛ يضع `o.merged_into = s`. (لا حذف.)
3. `public.trial_link_create(p_device text) returns jsonb` — `app.throttle(30)`؛ الجهاز يجب أن ينتمي إلى حساب حيّ (وإلا
   `{"error":"no_trial"}`)؛ يلغي رموز الحساب غير المستعملة؛ يولّد رقماً عشوائياً من 6 خانات (`lpad((floor(random()*1000000))::int::text,6,'0')`
   مع إعادة المحاولة عند التصادم مع رمز ساري)؛ صلاحية 10 دقائق؛ يعيد `{"code":"123456","expires_at":...,"now":...}`. (الرمز الخام
   يُعاد مرة ولا يُخزَّن.)
4. `public.trial_link_redeem(p_device text, p_code text, p_signals jsonb, p_platform text, p_label text, p_app_version text) returns jsonb` —
   حدّ المحاولات الخاطئة **لكل عنوان IP: 10 في 10 دقائق** بجدول `app.lookup_attempts` ومفتاح `'link:'||app.client_key()` (على نمط
   `app.developer_check`، دون رمي كي يُحفظ العدّ) ⇒ `{"error":"rate_limited"}`؛ رمز غير موجود/مستعمل/منتهٍ ⇒ `{"error":"invalid"}` ويُعدّ
   محاولة خاطئة؛ صحيح ⇒ يعلّمه مستعملاً؛ إن لم يكن للجهاز حساب ⇒ يُربط الجهاز (وبصماته) بحساب الرمز **دون إنشاء تجربة جديدة**؛ إن كان له
   حساب آخر ⇒ `merge_trial_accounts`؛ يعيد شكل `claim_trial_v2` نفسه + `"linked": true`.
5. `public.trial_link_status(p_device text) returns jsonb` — `app.throttle(200)`؛ يعيد `{"devices":[{"platform","label","last_seen_at"}],
   "code_used": <bool لآخر رمز أنشأه هذا الجهاز>}` لجهاز في حساب حيّ.
6. `grant execute` للدوال الثلاث إلى `anon, authenticated` (كـ`claim_trial`)، و`revoke` من public.
7. اختبارات في `008_trial_accounts.sql`: إنشاء/استعمال/انتهاء/إعادة استعمال؛ ربط جهاز جديد لا ينشئ تجربة؛ دمج يُبقي الأقدم وينقل الأجهزة
   والبصمات؛ ثلاثة أجهزة بربطين ⇒ حساب واحد؛ ربط بتجربة منتهية ⇒ الجهاز الجديد منتهٍ؛ 11 محاولة خاطئة ⇒ `rate_limited`.

### 4.3 core

`packages/core/lib/src/app/trial_link.dart`: `TrialLinkService` (واجهة) + `HttpTrialLinkService(DirectoryConfig)` بالدوال الثلاث
(نمط `HttpTrialContactService`: مهلة 15 ث، `DirectoryException` للانقطاع/الحد/عدم التوفر، 404 ⇒ `unavailable` فتُخفى أزرار الربط مع
رسالة «ربط الأجهزة غير متاح بعد»). نماذج: `TrialLinkCode {code, expiresAt}`، `TrialLinkOutcome {linked(TrialClaim), invalid, rateLimited,
offline, unavailable}`، `TrialLinkStatus {devices, codeUsed}`. دالة `normalizeLinkCode(String)` تحوّل الأرقام العربية/الهندية وتحذف المسافات
وتقبل 6 أرقام فقط. اختبارات `packages/core/test/app/trial_link_test.dart`.

### 4.4 ui (`packages/ui/lib/src/shell/trial_link.dart` — ملف جديد)

- `TrialLinkScope` (InheritedWidget) يوفّره `SchoolBootstrap` حين الدليل مضبوط في تطبيق الإدارة: الخدمة، و`identity()`، و`onLinked(TrialClaim)`
  (يتبنّى الوقت والمدة في `TrialStore`، ويعلّم الاسم والرقم معروفين، ويعيد تقييم المرحلة: تجربة/منتهية/محوّلة).
- `TrialLinkPrompt`: يُركَّب داخل شجرة التطبيق في التجربة (بجوار `LicenseBanner`) ويعرض حوار §4.1(1) وفق شروطه.
- `TrialLinkCodeDialog`: يعرض الرمز والعدّ والنسخ والسؤال كل 6 ثوانٍ (يتوقف عند الإغلاق أو الانتهاء أو الاستعمال).
- `TrialLinkEntry`: خانة «ربط تجربة الجهاز» في شاشتي الدخول (تحت `TrialEntry`، تطبيق الإدارة فقط) وورقتها بالزرّين و`TrialLinkCodeField`.
- `LicenseBanner`: زر ثانوي «ربط جهاز» في وضع التجربة، والنص §4.1(4).
- اختبارات `packages/ui/test/shell/trial_link_test.dart`: الحوار مرة في اليوم و«لا تُظهرها ثانية»؛ الرمز والعدّ والنسخ؛ النتيجة «رُبط»؛ الإدخال
  بنتائجه الخمس؛ الويب يرى «إدخال رمز» فقط.

### 4.5 «مدرستك الحقيقية جاهزة»

حين يعيد `claim` قيمة `converted` (المطوّر ربط الحساب بمدرسة §6): في شاشة الدخول وشاشة انتهاء التجربة و`LicenseBanner` بطاقة: «مدرستك
الحقيقية «{school}» جاهزة. ادخل برقم هاتفك ({phoneHint}) وكلمة السر التي وصلتك؛ تنتقل بيانات تجربة هذا الجهاز إليها تلقائياً إن كانت
المدرسة فارغة.» وزر «الدخول إلى مدرستي» يفتح دخول الدليل (`_Phase.directorySignIn`). بقية النقل يتولاه `TrialTransferWatcher` القائم.
وعلى جهاز مربوط ثانٍ وجد المدرسة فيها بيانات (`TrialTransferOutcome.schoolHasData`): تنبيه مرة «بيانات تجربة هذا الجهاز لم تُنقل لأن
مدرستك فيها بيانات من جهاز آخر».

---

## 5. ب4 — آخر ظهور

### 5.1 الدليل (ضمن `0009`)

- أعمدة في `public.schools`: `last_seen_at`, `last_seen_admin_at`, `last_seen_teacher_at`, `last_seen_student_at` (timestamptz).
- **`school_license` يصير `school_license(p_url text, p_app text default null)`:** `drop function if exists public.school_license(text)`
  ثم الإنشاء بالمعامل الثاني الافتراضي (فلا تلتبس PostgREST بنسختين، والتطبيقات القديمة التي ترسل `p_url` وحده تعمل)، وإعادة الصلاحيات.
  يحدّث العمود العام وعمود التطبيق (`admin`/`teacher`/`student`، وغير ذلك يُتجاهل) **فقط إن مضت 5 دقائق** على القيمة المحفوظة (تقليل
  الكتابة). باقي سلوكه وردّه كما في 0008 حرفياً.
- حسابات وأجهزة التجربة: `claim_trial_v2`/`trial_link_*` تحدّث `last_seen_at` (§3.2).
- `dev_overview(p_key)` نسخة جديدة: **يبقي كل مفاتيحه القديمة بشكلها** (`trials` صف لكل **حساب** بالحقول القديمة و`device` = أي جهاز منه،
  فتعمل واجهة مطوّر قديمة)، ويضيف:
  - في `app.developer_school`: `last_seen_at` و`last_seen` = `{admin, teacher, student}`.
  - `trial_accounts`: لكل حساب حيّ له رقم: `id`, `name`, `phone`, `school_name`, `started_at`, `days`, `followed`, `contact_at`, `last_seen_at`,
    `converted` (`{slug, name, at}` أو null)، `conversion` (المحفوظ §6)، `devices` (`[{device: أول 8 خانات فقط, platform, label, first_seen_at,
    last_seen_at, app_version, stats}]`)، `suspects` (معرّفات حسابات حيّة أخرى تشاركه بصمة بوزن 1 أو `label` نفسه مع اسم متشابه).
  - `anonymous_trials`: عدد الحسابات الحيّة بلا رقم.
- `dev_follow_trial` و`dev_set_trial_days` (بمعرّف الجهاز، كما هما) يطبّقان على **حساب** الجهاز. وجديد: `dev_merge_trials(p_key, p_a uuid,
  p_b uuid)` (يدوي، يُبقي الأقدم)، `dev_trial_conversion(p_key, p_account uuid, p_progress jsonb)` و`dev_convert_trial(p_key, p_account uuid,
  p_slug text)` (§6.3).

### 5.2 واجهة المطوّر (`developer_console.dart` + `developer_screen.dart`)

- core: `DeveloperSchool.lastSeen` (`SchoolLastSeen {any, admin, teacher, student}`)، و`TrialAccount` (يحلّ في الواجهة محل `TrialLead`؛
  `TrialLead` يبقى لقراءة `trials` من دليل قديم)، و`TrialDevice`، و`TrialConversionProgress`. التحليل يتحمّل غياب المفاتيح الجديدة
  (دليل لم يُحدَّث ⇒ الواجهة القديمة كما هي). دوال `mergeTrials`، `saveConversion`، `convertTrial`. اختبارات
  `packages/core/test/app/developer_console_test.dart` (الشكلان القديم والجديد).
- **تبويب «المدارس»:** في كل بطاقة سطر «آخر نشاط: الإدارة {منذ…} · الأساتذة {منذ…} · الأولياء {منذ…}» بدالة نسبية مشتركة
  («الآن»، «منذ 5 د»، «منذ 3 س»، «أمس»، «منذ 12 يوماً»، «لم يُرَ بعد»)، وشارة تحذير «لا نشاط منذ {n} يوماً» إن تجاوز 7 أيام. ترتيب اختياري
  «الأحدث نشاطاً».
- **تبويب «التجارب» → «حسابات التجربة»:** بطاقة لكل حساب: الاسم، الرقم، اسم المدرسة التجريبية، شارة («جارية حتى…»/«انتهت…»/«محوّلة إلى
  {المدرسة}»)، **«آخر ظهور: منذ…»**، و«الأجهزة ({n})» مع صف لكل جهاز: أيقونة المنصة، `label`، «آخر ظهور»، «تلاميذ {s}». الأزرار القائمة
  (واتساب، اتصال، مدة التجربة، تمّت المتابعة) + جديد: **«تحويل إلى مدرسة نشطة»** (أساسي؛ يصير «متابعة التحويل» إن بدأ، و«محوّلة ✓» بعده)،
  و**«دمج»** حين `suspects` غير فارغة (حوار يعرض الحسابين ويؤكد «سيبقى الأقدم»). رقائق تصفية: الكل، جارية، منتهية، لم تُتابَع، محوّلة،
  احتمال تكرار؛ وترتيب بآخر ظهور.
- اختبارات `apps/admin/test/developer_screen_test.dart` تُحدَّث وتُوسَّع (البطاقات الجديدة، الدمج، فتح المعالج، تحمّل الشكل القديم).

### 5.3 معايير القبول (ب4)
- كل مدرسة في واجهة المطوّر تُظهر آخر نشاط لكل تطبيق (يتحدث بفتح أي تطبيق مربوط بها، بدقة 5 دقائق).
- كل حساب تجربة يُظهر آخر ظهور، وكل جهاز فيه آخر ظهوره.

### 5.4 (اختياري — لا يُنفَّذ إلا بطلب صاحب المشروع) آخر ظهور كل حساب داخل المدرسة للمالك
ترحيل مدرسة صغير: `user_accounts.last_seen_at bigint` + دالة `public.touch_last_seen()` (security definer، تحدّث صف `auth.uid()` فقط إن
مضت 10 دقائق) ينادِيها كل تطبيق عند الفتح وكل ساعة؛ ويعرض المالك «آخر ظهور» في صفحات الأستاذ والعامل وحسابات الأولياء.

---

## 6. ب5 — معالج «تحويل التجربة إلى مدرسة نشطة» (واجهة المطوّر)

### 6.1 المبدأ

شاشة كاملة `TrialConversionScreen(account)` تُفتح بـ`Navigator.push` من بطاقة الحساب (واجهة المطوّر تُفتح أحياناً دون جلسة، فلا مسار
راوتر). خطوات مرقّمة (`Stepper` عمودي أو بطاقات متتالية)، لكل خطوة: **ماذا ولماذا** (فقرة قصيرة)، **أزرار اختصار** تفتح الوجهة
(`developerUrlOpenerProvider`)، **أزرار نسخ** للقيم الجاهزة، حقل إدخال حين يلزم، وخانة «تمّت ✓». التقدم يُحفظ في الدليل
(`dev_trial_conversion`) فيُستأنف من أي جهاز، **ولا تُحفظ أبداً كلمات سر ولا رموز وصول ولا مفاتيح سرّية** (تحذير ظاهر: «ما يُولَّد هنا
من كلمات سر يُنسخ الآن إلى GitHub؛ لا يُحفظ في أي مكان»). الروابط ثوابت في `apps/admin/lib/developer/developer_links.dart`
(`repo = 'lhossohmida-lang/sssss'`).

### 6.2 الخطوات (النصوص مختصرة هنا، وتُكتب كاملة بالعربية في الواجهة)

| # | الخطوة | الأزرار والقيم | تحقق آلي |
|---|---|---|---|
| 0 | **بيانات المدرسة** | حقول مملوءة مسبقاً: اسم المدرسة (`school_name` من التجربة، يُعدَّل)، **الاسم المختصر** (اقتراح لاتيني من الاسم، `^[a-z0-9-]{3,30}$`، يُفحص ألا يكون مستعملاً في `overview.schools`)، هاتف المالك (رقم التجربة، يُعدَّل ويُتحقق بـ`PhoneNumbers.isValid`)، «تظهر في قائمة المدارس» (نعم). عرض أجهزة التجربة بعدد تلاميذ كلٍّ، مع نص: «اطلب من الزبون أن يدخل أولاً من الجهاز الأغنى ({label})؛ بياناته وحده تنتقل» (ق9). | صيغ الحقول |
| 1 | **العربون** | نص: «تأكد أن العربون ({LicenseTerms.deposit} دج) وصلك قبل أن تبدأ.» زر «واتساب الزبون» برسالة جاهزة لطلب العربون. | — |
| 2 | **حساب Supabase للمدرسة** | «فتح صفحة التسجيل» → `https://supabase.com/dashboard/sign-up` ؛ نص: «سجّل ببريد خاص بالمدرسة (القسم 14)». | — |
| 3 | **مشروع المدرسة** | «فتح مشروع جديد» → `https://supabase.com/dashboard/new` ؛ نسخ الاسم المختصر؛ «توليد كلمة سر قاعدة» (24 رمزاً عشوائياً آمناً، تظهر مرة مع «نسخ»)؛ المنطقة Europe. حقل: **معرّف المشروع** (20 حرفاً `^[a-z]{20}$`) ⇒ يشتق `https://<ref>.supabase.co`. | صيغة المعرّف |
| 4 | **رمز وصول للنشر** | «فتح الرموز» → `https://supabase.com/dashboard/account/tokens` مع جدول الإعدادات (Name `school-deploy`، Never، Project ← مشروع المدرسة وحده، Full access). نص: «انسخه مباشرة إلى سرّ GitHub في الخطوة 6؛ لا تلصقه هنا». | — |
| 5 | **المفتاح العام** | «فتح مفاتيح المشروع» → `https://supabase.com/dashboard/project/<ref>/settings/api-keys` ؛ حقل للصق `sb_publishable_…` (يُرفض `sb_secret_` و`service_role` برسالة صريحة). | البادئة |
| 6 | **Environment في GitHub** | «إنشاء Environment» → `https://github.com/<repo>/settings/environments/new` (الاسم = الاسم المختصر، زر نسخ) ثم جدول بكل اسم وقيمته وزر نسخ لكلٍّ: متغيرات `SUPABASE_PROJECT_REF`، `SUPABASE_URL`، `SUPABASE_ANON_KEY`، `OWNER_PHONE`، `SCHOOL_NAME`، `SCHOOL_LISTED`؛ وأسرار `SUPABASE_ACCESS_TOKEN` (من الخطوة 4)، `SUPABASE_DB_PASSWORD` (المولَّدة في 3)، `OWNER_INITIAL_PASSWORD` (زر «توليد» 10 رموز سهلة القراءة، تظهر مرة). زر «فتح قائمة Environments» → `https://github.com/<repo>/settings/environments`. | — |
| 7 | **فحص ما قبل النشر** | «فتح preflight» → `https://github.com/<repo>/actions/workflows/preflight.yml` ؛ نص: «Run workflow ← school = {slug} (نسخ) ← أصلح كل ❌». | — |
| 8 | **النشر** | «فتح supabase-deploy» → `https://github.com/<repo>/actions/workflows/supabase-deploy.yml` ؛ school = {slug}. نص: «يطبّق الترحيلات وينشئ حساب المالك ويسجّل المدرسة في الدليل بشهر العربون». | — |
| 9 | **تحقق التسجيل** | زر «تحقق الآن» يعيد `overview` ويبحث عن `slug` | ✓ «سُجّلت المدرسة: شهر العربون حتى {date}» أو «لم تُسجَّل بعد؛ راجع تعليقات directory-register» |
| 10 | **ربط التجربة بالمدرسة** | زر «ربط حساب التجربة بهذه المدرسة» → `dev_convert_trial` | ✓ محوّلة؛ أجهزة الزبون ترى «مدرستك جاهزة» عند فتحها التالي (§4.5) |
| 11 | **تسجيل العربون** | زر يفتح `_PaymentDialog` القائم على المدرسة الجديدة بـ{deposit} و`kind=deposit` **دون تمديد** (§6.3) | ✓ مدفوع {deposit} |
| 12 | **التسليم** | «إرسال عبر واتساب» (رقم التجربة) برسالة جاهزة: رابط التحميل `https://github.com/<repo>/releases/latest`، الدخول = الهاتف، كلمة السر الأولية (إن وُلّدت في هذه الجلسة؛ وإلا «كلمة السر التي أرسلتها لك»)، «افتح التطبيق على الجهاز الذي جرّبت عليه أكثر وادخل برقمك فتنتقل بيانات التجربة، ثم غيّر كلمة السر». و«نسخ الرسالة». | — |
| 13 | **متابعة الدخول** | يعرض «آخر نشاط» للمدرسة الجديدة (§5.2) | ✓ حين يظهر نشاط للإدارة: «دخل الزبون» |

### 6.3 الدليل (ضمن `0009`)

- `dev_trial_conversion(p_key, p_account, p_progress jsonb)`: يقبل مفاتيح مسموحة فقط (`slug`, `school_name`, `owner_phone`, `listed`,
  `project_ref`, `publishable_key` إن بدأ بـ`sb_publishable_`، `steps` كائن `{رقم: true}`)، ويرفض أي مفتاح آخر أو قيمة تشبه سرّاً
  (`sb_secret_`، `sbp_`، `eyJ`) بـ`{"error":"invalid"}`.
- `dev_convert_trial(p_key, p_account, p_slug)`: المدرسة يجب أن توجد ⇒ `converted_school_id`, `converted_at`؛ وإلا `not_found`.
- **إصلاح الشهر المزدوج:** `dev_record_payment(p_key, p_slug, p_amount, p_kind, p_note, p_extend boolean)` نسخة جديدة بستة معاملات
  (تبقى الخماسية للتوافق وتنادي السداسية بـ`true`). `p_extend = false` مع `deposit` يسجّل الدفعة ولا يغيّر الموعد. المعالج يمرّر `false`
  لأن `register_school` أعطى الشهر. (تنبيه في حوار الدفع اليدوي القائم: «مدرسة سُجّلت اليوم أخذت شهرها؛ تسجيل العربون هنا يضيف شهراً آخر»
  مع مفتاح «دون تمديد».)
- اختبارات في `008_trial_accounts.sql`: المفاتيح المرفوضة، التحويل، الدفع دون تمديد.

### 6.4 اختبارات الواجهة
`apps/admin/test/trial_conversion_test.dart`: كل خطوة تفتح الرابط الصحيح (فاتح روابط وهمي يسجّل)، النسخ، التحقق من الصيغ، رفض المفتاح
السرّي، الاستئناف من تقدم محفوظ، الخطوة 9 بمدرسة موجودة/غير موجودة، الخطوة 11 تنادي `p_extend=false`، رسالة واتساب الخطوة 12.

---

## 7. الوثائق والمساعد والترجمة (المرحلة ح)

- `OPERATIONS.md`: §15 يُعاد كتابة «التجربة مرة واحدة لكل جهاز» (البصمات والأوزان، الإنترنت عند البدء، الويب، الحدود المعلنة)، وفقرة
  «ربط الأجهزة» (للزبون)، و«مدرستك جاهزة». §17: حسابات التجربة وأجهزتها، آخر الظهور، الدمج، **المعالج خطوة بخطوة** (نسخة نصية من §6.2
  يرجع إليها المطوّر دون التطبيق). قسم جديد **§20 «النشاطات والفعاليات»** (للمالك: الإنشاء، المهلة، الدفع، المصاريف، الفائدة، ما يراه
  الوليّ). وتحديث ترتيب النشر (§8.3).
- `DECISIONS.md`: القرارات ق1–ق9 بتواريخها. `PROGRESS.md`: المهام **10.73** (الفعاليات)، **10.74** (التجربة مرة للأبد)، **10.75** (ربط
  التجارب)، **10.76** (آخر الظهور)، **10.77** (معالج التحويل) بحالتها واختباراتها. `HANDOFF.md`: الحالة والأوامر.
- `packages/assistant/lib/src/assistant_knowledge.dart` و`schema_catalog.dart` (الجداول الأربعة للموظفين فقط)،
  و`packages/ui/lib/src/tutorial/tutorial_lessons.dart` (درس قصير «فعالية ورحلة» للإدارة، وسطر في درس الوليّ).
- `fr_strings.dart`: ترجمة كل نص جديد (والاختبار `app_language_test.dart` «كل ترجمة تحفظ متغيرات نصها العربي» يجب أن يبقى أخضر).

---

## 8. التحقق والتوافق والنشر

### 8.1 قبل كل commit
التنسيق، والتحليل الصارم، واختبارات الحزم المتأثرة، و`tool/pg_test.sh` (مدرسة) واختبارات الدليل إن مُسّت، و`python3 -m unittest`
لأدوات `tool/` المعدَّلة.

### 8.2 قبل الإعلان عن الانتهاء
كل الحزم الثماني خضراء، و`server-sql` و`analyze-and-test` في Actions خضراء على الفرع. **لا تدّعِ** تجربة على جهاز حقيقي لم تحدث؛ اكتب
في `HANDOFF.md` ما بقي للتحقق اليدوي: (1) ثبات Widevine بعد ضبط المصنع على هاتف حقيقي، (2) قراءة PowerShell CIM على Windows 10 و11
وبعد إعادة تثبيت Windows، (3) الربط بين هاتف وحاسوب فعلياً، (4) التسجيل المؤقت ثم الانتهاء على مدرسة demo.

### 8.3 التوافق بين الإصدارات (مُلزِم)
| الحالة | السلوك المطلوب |
|---|---|
| تطبيق إدارة قديم + دليل جديد | `claim_trial` و`trial_contact` و`school_license(p_url)` و`dev_overview` (مفتاح `trials`) تعمل كما كانت |
| تطبيق جديد + دليل لم يُطبَّق عليه 0009 | `claim_trial_v2` 404 ⇒ الرجوع إلى `claim_trial`؛ أزرار الربط مخفية برسالة «غير متاح بعد»؛ **`school_license` بـ`p_app` يعيد 404 ⇒ أعد الطلب دون `p_app` فوراً** (وإلا يُرفع الحجب عن مدرسة منتهية لأن 404 يعني «لا قيد» في `HttpLicenseService`) — اختبار إلزامي |
| تطبيق جديد + خادم مدرسة بلا 0022 | سحب جداول الفعاليات يفشل وحده (آخر الترتيب)؛ تبويب الفعاليات في الإدارة يعرض «حدّث خادم المدرسة» عند فشل الدفع؛ الوليّ يرى «غير متاح بعد» |
| واجهة مطوّر قديمة + دليل جديد | تعرض المدارس والتجارب (صف لكل حساب) كما كانت |

ترتيب النشر (بإذن صاحب المشروع): `directory-deploy` ⇒ `supabase-migrate-db` لكل مدرسة (0022) ⇒ البناء والإصدار.

---

## 9. انحرافات (يملؤها المنفّذ)

| التاريخ | البند | ما وُجد في الكود | ما فُعل |
|---|---|---|---|
| 2026-12-14 | §2.2 | قاعدة الوليّ «`published and deleted_at is null`» تمنع وصول إلغاء النشر أو الحذف إلى جهازه بالمزامنة فتبقى الفعالية عنده قديمة | الوليّ يسحب كل صفوف `school_events` (`app.role() = 'parent'`) والتطبيق يعرض المنشورة وحدها |
| 2026-12-14 | §2.9 | الوليّ لا يرى مشاركات غير أبنائه فلا يحسب الأماكن الباقية | دالة `event_seats_left(text[])` (security definer) تعيد الأماكن الباقية دون كشف المشاركين |
| 2026-12-14 | §2.4 | عامل بصلاحية «إضافة» دون «تعديل» يسجّل دفعة، والخادم يرفض تعديله صف المشارك | `recordPayment(..., confirm:)`: يكتب التأكيد حين يملك التعديل فقط؛ المشارك يُعرض مؤكداً لأن له دفعة، والكانس يكتب التأكيد لاحقاً |
| 2026-12-14 | §2.7 | المدفوعات والمصاريف في صفحة الفعالية | تبويب ثالث «الدفعات» في صفحة الفعالية بجانب المشاركين والمصاريف |
| 2026-12-14 | §2.9 | وصل الفعالية مطلوب في الإدارة وفي تطبيق الوليّ | الوصل في `packages/ui` مشترك بين التطبيقين |
| 2026-12-14 | §2.11 | التقرير الشهري يراقب التغييرات بـ`customSelect('SELECT 1', readsFrom: …).watch()`، وdrift يشارك المتدفقات بنص SQL فيبقى أول متدفق بجداوله | استعلام التقرير بنص خاص به فتصله كتابات الفعاليات. **النمط نفسه في خدمات أخرى** (`statistics_service` و`grade_service` و`payment_service` و`student_service` و`audit_log_service` و`child_attendance` و`providers.dart`): عطل كامن لم يُصلَح هنا، يُخبَر به صاحب المشروع |
| 2026-12-14 | §3.2 | `trial_signals.signal_hash` مفتاح أساسي وحده يمنع أن تشترك بصمة عتاد بوزن 1 بين حسابين (قيمة مكرّرة لم يمسكها المرشّح) | المفتاح `(signal_hash, account_id)` |
| 2026-12-14 | §3.2 | `kind` غير معروف في `p_signals` | يُتجاهل (وزنه 0) بدل رفض الطلب كله، فلا يكسر تطبيقٌ أحدث دليلاً أقدم |
| 2026-12-14 | §4.2 | «✓ رُبط {label}» يحتاج وصف الجهاز الذي استعمل الرمز | `trial_link_status` يعيد `used_label` أيضاً |
| 2026-12-14 | §5.1 | `dev_follow_trial` و`dev_set_trial_days` يأخذان بصمة الجهاز كاملة | `developer_trial` يعيد البصمة الكاملة لجهاز واحد (`device`) بجانب أول 8 خانات لكل جهاز في `devices` |
| 2026-12-14 | §3.1 | `MediaDrm.close()` من API 28 | `close()` من Android P، و`release()` قبله؛ و`label` = `MANUFACTURER MODEL` |
| 2026-12-14 | §3.3 | «تجربة بدأت دون إنترنت تُسجَّل لاحقاً» كانت تشمل البدء الأول | البدء الأول صار يلزمه الدليل (ق2)؛ والرجوع إلى `claim_trial` القديم عند 404 يبقى للبدء فقط (`p_start = true`) |
| 2026-12-14 | §4.4 | `TrialLinkEntry` في شاشتي الدخول | أُضيفت إلى `DirectorySignInScreen` و`PairingScreen` (الثانية حين يُحقن الربط دون دليل، في الاختبارات) |
| 2026-12-14 | §4.5 | تنبيه مرة «بيانات تجربة هذا الجهاز لم تُنقل لأن مدرستك فيها بيانات» على جهاز مربوط ثانٍ | **لم يُنفَّذ**: النتيجة تُحفظ في `trial_transfer_admin` (`outcome = schoolHasData`) ولا تظهر بعد؛ يُضاف عند الطلب |
| 2026-12-14 | §6.2 الخطوة 11 | «يفتح `_PaymentDialog` القائم» | المعالج يسجّل العربون بحوار تأكيد مباشر بمبلغ العربون و`extend: false`؛ وحوار الدفع اليدوي القائم صار فيه «دون تمديد» مع التنبيه |
| 2026-12-14 | §6.2 الخطوة 12 | رسالة التسليم | بالعربية دائماً (لغة الزبون) مهما كانت لغة واجهة المطوّر |
| 2026-12-14 | §0.4 المرحلة أ | خادم demo سُجّل عليه إصدار `0022` (`0022_student_notes_guard_refresh.sql` لـpreview-37 من فرع `claude/project-thread-nupsks`، غير موجود في `main`)، و`tool/db_apply_migrations.py` يتخطى كل إصدار مسجَّل برقمه، فكان ترحيل الفعاليات سيُتخطى على demo | سُمّي الترحيل `0023_school_events.sql`؛ كل ذكر لـ«0022» في هذه الخطة يعني الآن 0023 |
| 2026-12-14 | طلب جديد | طلب صاحب المشروع أثناء التنفيذ: تلميذ بلا اسم وليّ ولا هاتف | لا يُنشأ له حساب، وتُعرض بطاقته للطباعة (دخول برمز QR)، و«إضافة وليّ وحساب» لاحقاً من ملفه (`f559a17`) |
| 2026-12-14 | §0.2 / ق2 | الدفعات إلى فرع العمل | كل دفعة بـ`[skip ci]` لأن `web.yml` ينشر نسخة الويب الحية (`--branch main`) من أي فرع يغيّر كود التطبيقات؛ فحوص طلب الدمج تجري على `pull_request` |
