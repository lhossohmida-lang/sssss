# خطة التنفيذ التالية (للتنفيذ دون اجتهاد) — preview-36

> **لمن ينفّذ (Codex أو Claude):** اقرأ `HANDOFF.md` ثم هذا الملف كاملاً قبل أي سطر كود. نفّذ البنود بالترتيب
> (حسب جدول الترتيب في §0)، وكل بند بخطواته ورموز ملفاته كما هي. لا تُغيّر قراراً مكتوباً هنا؛ إن
> وجدت تعارضاً مع الكود الفعلي فاكتب ملاحظة في آخر هذا الملف (قسم «انحرافات») ثم تابع بأقرب حل.
> كل التعليقات والنصوص الظاهرة للمستخدم بالعربية، وأسماء الرموز بالإنجليزية، وتتبع نمط الكود القائم.

الطلب الأصلي من صاحب المشروع (مختصراً، بنوده الأربعة):

1. في واجهة الفوج، الدفع للأستاذ يعرض اليوم «كم يؤخذ» والحضور فقط؛ المطلوب **تأكيد الدفع للأستاذ من هناك**
   (كم دُفع له)، فينقص من **رصيد الأستاذ**، وتظهر **ورقة طباعة الوصل**.
2. النسخة المرسلة إلى Google Drive: تُرسل أيضاً **PDF لورقة الحضور لكل فوج، نسخة محدَّثة كل يوم**.
3. حذف زر «الماسح» من الرئيسية.
5. (أُضيف 2026-12-11) **عند تحديث التطبيق تُحذف كل معلومات النسخة السابقة وبياناتها**: على حاسوب ثُبّت فيه التطبيق
   يصل التحديث ويُثبَّت، لكن بعد التثبيت لا يظهر أي فرق عن النسخة السابقة. التفاصيل في **§0.1** (يُنفَّذ أولاً).
4. ميزة جديدة تُفعَّل/تُعطَّل من الإعدادات: **أقسام المدرسة الخاصة** (تشمل: خلاص الأساتذة بكل نماذجه، حقوق التسجيل ورسوم الفترات، الحضور بالماسح، رسائل SMS، تطبيقا الأستاذ والتلميذ، ملاحظات الأستاذ لوليّ الأمر) (دراسة يومية كالمدرسة العادية، عطلة الجمعة والسبت،
   عدة مواد في اليوم): السنة الدراسية ← القسم ← تبويبان: «برنامج الدراسة» و«التلاميذ»؛ وسؤال عند التجربة:
   «مدرسة خاصة أم مدرسة دروس دعم (أو كلاهما)»؛ وإعادة تسمية «الأفواج» إلى «أفواج الدعم».

---

## 0. ترتيب العمل والتسليم

| # | العمل | الأثر على القاعدة | ملاحظة |
|---|-------|------------------|--------|
| 0 | البند 5 (التحديث يمسح النسخة السابقة ويُطبَّق فعلاً) | لا | §0.1؛ مُنجَز 2026-12-11 |
| 1 | البند 3 (حذف الماسح من الرئيسية) | لا | مُنجَز 2026-12-11 |
| 2 | البند 1 (تأكيد دفع الأستاذ من الفوج) | لا | مُنجَز 2026-12-11 (انظر §8) |
| 3 | البند 2 (PDF أوراق الحضور إلى Drive) | لا | مُنجَز 2026-12-11 (انظر §8)؛ لم يُجرَّب مع Drive حقيقي |
| 4 | البند 4 (أقسام المدرسة الخاصة بكل ملحقاتها: خلاص الأساتذة، رسوم/حقوق، ماسح QR، SMS، تطبيقا الأستاذ والتلميذ، ملاحظات الأولياء) | **نعم**: Drift v14 + ترحيل Supabase `0021` + `0001` المُولَّد | الأكبر؛ مراحله 4أ…4ك في **§4.17** (§4.11–§4.16 تفاصيل ملحقاته) |
| 5 | الوثائق + الإصدار | — | `RELEASE_VERSION` ← `preview-36` |

قواعد عامة لكل المراحل:
- بعد كل مرحلة: `flutter analyze` و`flutter test` في الحزم المتأثرة (`packages/core`, `packages/ui`, `apps/admin`)؛ لا تنتقل
  والتحليل غير نظيف.
- الأسطر المحذوفة/المضافة في ملفات الاختبار التي تبحث عن نصوص بالعربية (`find.text('الأفواج')`...) تُحدَّث مع التغيير.
- لا تلمس `founder/` (غير متتبَّع ويبقى كذلك). لا تضف أسراراً. الدفع بـ `git push upstream HEAD:ccr-c8bf7c2f-275xsh`
  (لا `origin`). commit السجلّ الأخير على `main` بـ `[skip ci]` كما في ما سبق (انظر §6).
- الهوية في الـ commit: كما في `HANDOFF.md` (هوية لمرة واحدة بالأمر، لا تعدّل git config).

---

## 0.1 البند 5 — التحديث يحذف ما يخص النسخة السابقة ويُطبَّق فعلاً (مُنجَز 2026-12-11)

### 0.1.1 الشكوى
على حاسوب ثُبّت فيه تطبيق الإدارة يظهر «نسخة جديدة جاهزة للتثبيت» فيضغط «تثبيت الآن»، يُغلق التطبيق ويُفتح، لكن لا فرق
عن النسخة السابقة. والطلب: عند التحديث تُحذف كل معلومات النسخة السابقة وبياناتها.

### 0.1.2 الأسباب (مقروءة من الكود؛ لم تُعَد على الحاسوب نفسه)
1. **المثبّت يكتب في مجلد غير الذي يُفتح منه التطبيق.** `WindowsSetupInstaller` كان يشغّل
   `school-admin-setup.exe /VERYSILENT …` **دون `/DIR`**، فيثبّت Inno Setup في المجلد الافتراضي `{autopf}\School Admin`
   (أو المجلد المسجَّل لتثبيت سابق بالنمط نفسه). فإن كانت النسخة التي يفتحها المستخدم:
   - **النسخة المحمولة** (`school-admin-windows.zip` مفكوكة على سطح المكتب مثلاً)، أو
   - مثبّتة **«لكل المستخدمين»** في `Program Files` (المثبّت يتيح الاختيار: `PrivilegesRequiredOverridesAllowed=dialog`)
     بينما التحديث الصامت يجري بنمط المستخدم الواحد،
   فإن النسخة الجديدة تُثبَّت **بجانبها** في `%LOCALAPPDATA%\Programs\School Admin`، ويبقى اختصار سطح المكتب أو الملف
   المحمول يفتح النسخة القديمة. والفحص في CI (`windows-package`) لم يكتشف ذلك: كان يتحقق أن «عملية admin.exe» أُعيد
   تشغيلها، لا أنها من المجلد نفسه ولا أن ملفاتها تغيّرت. وهذا يفسّر ملاحظة 10.39 («يُرجَّح أنه يشغّل نسخة أقدم»).
2. **لا تحقّق من أن التحديث طُبِّق.** إن أُلغيت نافذة UAC (تثبيت لكل المستخدمين) أو تعذّر استبدال ملف مقفل، يعود
   المستخدم إلى النسخة القديمة دون أي رسالة (التثبيت صامت تماماً: `/VERYSILENT /SUPPRESSMSGBOXES`، ولا سجلّ).
3. **ملفات النسخة السابقة لا تُحذف**: المثبّت ينسخ فوقها فقط (`ignoreversion`)، فما حُذف أو أُعيدت تسميته في الإصدار
   الجديد يبقى في المجلد، وملفات المثبّت المنزَّلة تبقى في مجلد `updates` حتى الفحص التالي.

### 0.1.3 القرارات
- «بيانات النسخة السابقة» = **ملفات البرنامج القديمة** (`admin.exe` والمكتبات ومجلد `data\` بأصول Flutter) و**ما نُزِّل
  للتحديث** (المثبّت وسجلّاته في `updates`). تُحذف كلها.
- **بيانات المدرسة ليست من النسخة**: القاعدة المحلية والصور وربط المدرسة وجلسة الدخول تبقى (في `%APPDATA%\dz.school\…`
  خارج مجلد البرنامج). مسحها مع كل تحديث يُضيع ما لم يُزامَن بعد وكل بيانات «تجريب البرنامج» المحلية. يبقى مسحها
  بزر «مسح بيانات هذا الجهاز» القائم (`DeviceDataWiper`). **قرار صاحب المشروع (2026-12-11): لا تُمسح بيانات المدرسة
  من الحاسوب عند التحديث.**

### 0.1.4 التنفيذ
1. `packages/ui/lib/src/shell/app_updater.dart`:
   - `windowsSetupArguments({installDir, allUsers, log, visible})`: `/DIR=<مجلد admin.exe الذي يعمل>`
     (`Platform.resolvedExecutable`) فيُستبدل **ما يفتحه المستخدم نفسه** أينما كان، و`/CURRENTUSER` أو `/ALLUSERS`
     بحسب إمكان الكتابة في ذلك المجلد (Program Files ⇐ لكل المستخدمين)، و`/LOG=<updates>\install-<الوسم>.log`.
   - بعد محاولة لم تُطبَّق يُشغَّل المثبّت **ظاهراً** (`/SILENT` دون `/SUPPRESSMSGBOXES`) ليرى المستخدم أي رسالة خطأ.
   - بطاقة جديدة `UpdateNotApplied`: «لم تُثبَّت النسخة X — ما زالت النسخة Y تعمل»، وزر «تثبيت من جديد» ومسار السجلّ.
2. `packages/core/lib/src/app/release_housekeeping.dart` (`ReleaseHousekeeping`): ملف `release_state_<app>.json` بجانب
   القاعدة يحفظ آخر نسخة عملت والتحديث الذي بدأ تثبيته. عند الفتح: إن تغيّرت النسخة يُفرَّغ مجلد `updates`؛ وإن كانت
   النسخة التي تعمل أقدم من التي بدأ تثبيتها ⇐ `UpdateNotApplied` (مرة واحدة لكل محاولة). `UpdateController` يستدعيه
   في `start()` و`markInstalling` قبل كل تثبيت؛ والفحص الدوري لا يخفي الرسالة.
3. `tool/installer/admin.iss`: `[InstallDelete]` يحذف `{app}\data` و`{app}\*.dll` و`{app}\admin.exe` قبل نسخ الجديدة.
4. `.github/actions/windows-package/action.yml`: فحص التحديث يمرّر وسائط التطبيق نفسها، ويضع ملفاً «من النسخة السابقة» في
   `data\` ويفشل إن بقي، ويفشل إن أُعيد تشغيل admin.exe من مجلد آخر.
5. الاختبارات: `packages/core/test/app/release_housekeeping_test.dart`، و`windowsSetupArguments` وبطاقة
   `UpdateNotApplied` في `packages/ui/test/shell/app_updater_test.dart`.

### 0.1.5 ما بقي للتحقق على الحاسوب
- **التحديث من `preview-35` إلى `preview-36` نفسه** يجري بالشيفرة القديمة (المثبَّتة الآن)، فلا يستفيد من `/DIR`. إن
  بقيت النسخة القديمة بعده: ثبّت `school-admin-setup.exe` من صفحة الإصدار **يدوياً مرة واحدة**، واحذف النسخة المحمولة
  القديمة أو اختصارها إن وُجدت. بعدها كل تحديث يستبدل النسخة التي تُفتح.
- يتأكد صاحب المشروع من سطر «الإصدار preview-N» في الرئيسية بعد التحديث.

---

## 1. البند 3 — حذف «الماسح» من الرئيسية (الأسهل)

الملف: `apps/admin/lib/screens/dashboard_screen.dart`.

1. في قائمة `quick` (≈ السطور 99–109) احذف العنصرين:
   - `_Quick(icon: ClayIcons.scan, label: 'الماسح', path: '/scanner')` (والشرط `if (use(PermissionModule.scanner...))`).
   - عنصر «ماسح الهاتف» (`/scanner?phone=1`) وشرطه المرتبط بـ `systemBarcodeScannerProvider`.
   > قرار: الاثنان يُحذفان (كلاهما «ماسح»). الوصول للماسح يبقى من «المزيد» (`more_page.dart` المدخل `/scanner`) ومن
   > `GlobalScanHost` (قارئ الجهاز الخارجي) — **لا تحذفهما**.
2. احذف `import 'system_scanner.dart';` إن لم يعد مستعملاً في الملف (تحقّق بـ `flutter analyze`).
3. الاختبارات: `apps/admin/test/dashboard_screen_test.dart` — احذف/عدّل أي توقّع لنص «الماسح» أو «ماسح الهاتف» على الرئيسية
   (ابحث: `grep -n "الماسح\|ماسح الهاتف" apps/admin/test/dashboard_screen_test.dart`). أضف اختباراً: الرئيسية لا تعرض
   «الماسح» حتى لمن يملك صلاحية `scanner.use`.
4. إن كانت هناك لقطة golden للوحة (`apps/admin/test/goldens`) تتغير بسبب اختفاء الأزرار: أعد توليدها
   `flutter test --update-goldens test/goldens` داخل `apps/admin` وراجع الصورة.
5. مراجع نصية: `packages/assistant/lib/src/assistant_knowledge.dart` و`packages/ui/lib/src/tutorial/tutorial_lessons.dart` —
   ابحث عن «من الرئيسية» + «الماسح» وصحّح الإرشاد إلى «من المزيد ← الماسح».

---

## 2. البند 1 — تأكيد دفع الأستاذ من واجهة الفوج

### 2.1 الوضع الحالي (مقروء من الكود)
- `apps/admin/lib/screens/group_details_screen.dart:463-464`: داخل شريط الفوج يظهر (لمن `canSeePayouts`) `TeacherPayButton`
  (**«دفع الأستاذ»**) و`PrintAttendanceButton` (**«طباعة الحضور»**).
- `teacher_pay_dialog.dart` يحوي `TeacherPayDialog` الذي **فيه** حقل المبلغ وزر «دفع وطباعة الوصل» لكن **فقط** إذا
  `canPay` (صلاحية `payouts` للإضافة **و**التعديل) **و** `account.remaining > 0`. وإلا يظهر «كم يؤخذ» وورقة الحضور فقط.
- `PrintAttendanceButton` («طباعة الحضور») يفتح معاينة الورقة فقط ولا يؤكد دفعاً.
- بطاقة «مال الفوج» (`group_details_screen.dart` ≈ السطور 625–730) تعرض: دفع التلاميذ، حق الأستاذ، حق المدرسة، لكن **لا تعرض
  ما دُفع للأستاذ فعلاً ولا الباقي له، ولا زر تأكيد الدفع**.
- `PayoutService.payTeacher(groupId, amount, receiptPrefix, note)` يتحقق `0 < amount ≤ remaining`، يخزّن `dueBefore`، يحفظ
  `TeacherPaymentRow` برقم وصل `prefix-Tnnnnn`، ويستدعي `allocateTeacherPayments`. **رصيد الأستاذ** (`TeacherAccount.balance =
  earned − paid`) ينقص تلقائياً. `printTeacherReceipt(...)` يطبع الوصل.

### 2.2 التفسير المعتمد (غموض موثَّق)
المستخدم يرى «ورقة الحضور» التي تظهر عند الدفع للأستاذ وفيها المبلغ والحضور فقط، ولا يجد «تأكيد الدفع». فيصير المطلوب:
**(أ)** تأكيد الدفع متاحاً مباشرةً من **بطاقة مال الفوج** و**معاينة ورقة الحضور** (لا فقط داخل حوار مخفي)،
**(ب)** يُظهر كم دُفع للأستاذ وكم بقي له، **(ج)** بعد التأكيد يُنقَص من رصيده ويُفتح وصل الطباعة تلقائياً.
**(د)** إن لم يكن التأكيد ممكناً (لا صلاحية أو لا باقي) يُكتب السبب نصاً بدل إخفاء النموذج بصمت.

### 2.3 التغييرات
1. **`teacher_pay_dialog.dart`**
   - استخرج نموذج الدفع (المبلغ + الملاحظة + زر التأكيد + استدعاء `payTeacher` + `printTeacherReceipt`) إلى ودجت عام
     `TeacherPayForm({required GroupGrid grid, required TeacherAccount account, VoidCallback? onPaid})` داخل نفس الملف،
     ويستعمله `TeacherPayDialog` بدل الشيفرة المضمَّنة.
   - عنوان الزر: **«تأكيد الدفع للأستاذ وطباعة الوصل»** (key: `teacher-pay-confirm`). المبلغ يُملأ مسبقاً بـ `account.remaining`.
   - قبل التنفيذ: `showClayConfirm` بنص «سيُدفع للأستاذ {الاسم} مبلغ {المبلغ}، ويصير الباقي له {الباقي بعد}. تأكيد؟»
     (يمنع الضغط الخاطئ لأنه يغيّر رصيداً).
   - بعد النجاح: `ref.invalidate(teacherAccountProvider(...))` و`ref.invalidate(teacherAccountsProvider(teacherId))` و
     `ref.invalidate(groupGridProvider(...))` (تحقق من أسماء المزوّدات الفعلية في الملف) ثم `printTeacherReceipt` ثم
     `SnackBar` «سُجّل دفع {المبلغ} للأستاذ».
   - إذا `!canPay`: اعرض نصاً «لا تملك صلاحية دفع الأساتذة (خلاص الأساتذة: إضافة + تعديل)». إذا `remaining == 0`: نص
     «دُفع للأستاذ كل ما يستحقه حتى الآن».
2. **`group_details_screen.dart` — بطاقة مال الفوج** (الودجت حول `group-money-details`):
   - أضف سطرين تحت «حق الأستاذ»: **«دُفع للأستاذ»** (= `account.paid`) و**«الباقي للأستاذ»** (= `account.remaining`)،
     من `teacherAccountProvider(groupId)` (أعد استعمال المزوّد في `teacher_pay_dialog.dart` أو انقله إلى ملف مشترك صغير).
   - أضف زر **«تأكيد دفع الأستاذ»** (key: `group-money-pay-teacher`) أسفل البطاقة لمن `canSeePayouts`؛ يفتح `showClayBottomSheet`
     يحوي `TeacherPayForm`. معطّل مع شرح (نص صغير) عند `remaining == 0`.
3. **`PrintAttendanceButton` / معاينة الورقة**: بعد إغلاق معاينة PDF (`printGroupSheet(..., forTeacher: true)`) لا تفعل شيئاً جديداً؛
   لكن في `TeacherPayDialog` أبقِ زر «ورقة الفوج (طباعة)». وأضف في أسفل `TeacherPayDialog` الزر نفسه «تأكيد الدفع…» (من
   `TeacherPayForm`) ليكون التأكيد دائماً بجوار الورقة.
4. **رصيد الأستاذ**: `TeacherBalanceCard` (`teacher_balance_card.dart`) يعمل بالفعل (يعيد الحساب عند الفتح). تأكد أن
   `teacherAccountsProvider(teacherId)` يُبطَل بعد الدفع حتى يظهر النقص فور العودة لملف الأستاذ (اختبار يغطي ذلك).
5. **الصلاحيات**: لا جديد. الواجهة تتبع `ref.can(PermissionModule.payouts, add/edit)` كما هو؛ الخادم يفرضها بـ `staff_rules`.

### 2.4 الاختبارات (`apps/admin/test`)
- `group_details_screen_test.dart` (أو ملف جديد `teacher_pay_confirm_test.dart`): فوج فيه تلميذان دفعا وحضرا ← البطاقة تعرض
  «دُفع للأستاذ 0» و«الباقي للأستاذ X»؛ اضغط `group-money-pay-teacher` ← أكّد ← يظهر «دُفع للأستاذ X» ويصير الباقي 0
  ويُفتَح عارض PDF (استعمل `pdfPresenterProvider` المزيَّف الموجود في الاختبارات المشابهة).
- مستخدم بلا صلاحية `payouts.add`: النموذج غير مُتاح والنص التوضيحي ظاهر.
- اختبار تكامل في `packages/core/test/domain/payout_service_test.dart` موجود لـ `payTeacher`؛ لا تغيير فيه.

### 2.5 الوثائق
- `DECISIONS.md`: أضف «قرار: تأكيد دفع الأستاذ في بطاقة الفوج».
- `packages/assistant/lib/src/assistant_knowledge.dart` و`tutorial_lessons.dart`: أضف جملة «لدفع الأستاذ افتح الفوج ← تأكيد دفع الأستاذ».

---

## 3. البند 2 — إرسال PDF أوراق الحضور إلى Google Drive يومياً

### 3.1 الوضع الحالي
- `drive_screen.dart` (`GoogleDriveController`): مؤقّت كل ساعة `_maybeCreateDailyBackup()` ينشئ لقطة SQLite باسم
  `school_admin_YYYY-MM-DD.sqlite` ويضعها في طابور `DriveQueueService` (مجلد `النسخ الاحتياطية`)، ويرفعها جهاز المالك
  (`UploadWorker.processPending`). الرفع إلى **المسار المنطقي نفسه يستبدل الملف** (`GoogleDriveFileStore._replaceFile`).
- `DriveUploadKind` ثلاثة أنواع: `file`، `attendanceExcel`، `backup` (`drive_queue_service.dart`).
- `GroupSheetPdf.build(GroupSheetData, fontData:)` ينتج ورقة الفوج (A4 أفقي). `collectGroupSheet(WidgetRef ref, GroupGrid grid)` في
  `teacher_pay_dialog.dart` يجمع بياناتها لكنه مربوط بـ `WidgetRef` و`groupItemProvider`.

### 3.2 القرارات
- **المحتوى:** ورقة الفوج **الكاملة** (`teacherCopy()` غير مستعملة) للدورة الجارية لكل فوج **نشط غير مؤرشف** له حصص.
- **«كصور»:** تُفسَّر بأنها نسخة PDF مطابقة لورقة الحضور المطبوعة (الجدول بخلاياه الملونة كما في الورقة). **لا** تحويل نقطي
  إلزامي؛ إن وُجد `Printing.raster` في الحزمة الحالية يُترك الخيار لما بعد (ملاحظة في DECISIONS فقط).
- **المسار على Drive:** `أوراق الحضور/فوج {رقم} - {المادة}.pdf` (اسم ثابت لكل فوج → كل رفع يستبدل الملف، فيحوي Drive دائماً
  **أحدث نسخة**؛ نحو «نسخة محدَّثة كل يوم»). لا أرشيف يومي (يتضاعف عدد الملفات)؛ قرار قابل للتغيير لاحقاً.
- **متى:** على المؤقّت الساعي نفسه (بعد `_maybeCreateDailyBackup`) + عند فتح التطبيق + زر يدوي «رفع أوراق الحضور الآن».
  لتفادي الرفع الزائد: يُبنى PDF فقط إذا تغيّر «بصمة» الفوج (أقصى `updated_at` عبر: `sessions`, `attendance`, `payments`,
  `group_students`, `teacher_payments` للفوج + رقم الدورة)، وتُحفظ آخر بصمة لكل فوج في `DevicePreferences` (مفتاح
  `drive_sheet_fp_{groupId}`). وإن تغيّر PDF بايتاً فقط يُرفع (مفتاح التكرار `dedupeKey` يشمل بصمة المحتوى فعلاً).
- **حتمية PDF:** تأكد أن `GroupSheetPdf` لا يكتب وقتاً حالياً داخل الصفحة (`grep DateTime.now packages/core/lib/src/domain/group_sheet_pdf.dart`
  فارغ حالياً). أي إضافة مستقبلية لتاريخ الطباعة تكسر منع التكرار.
- **أي جهاز:** يمكن لأي جهاز إدارة إنشاء العنصر في الطابور (لا يحتاج Google)؛ المالك يرفع. الأجهزة المتعددة تنتج PDF متطابقاً
  فلا تكرار (نفس `dedupeKey`).
- **زر التبديل:** مفتاح جهاز في `DevicePreferences`: `driveSheetPdfEnabled` (افتراضي: **مفعّل**)، مفتاح في `DriveScreen`.

### 3.3 الخطوات
1. `packages/core/lib/src/domain/drive_queue_service.dart`: أضف
   `attendanceSheets('attendance_sheet', 'أوراق الحضور')` إلى `DriveUploadKind` (قيمة `code` جديدة؛ تأكد أن
   `upload_queue` لا يقيّد `kind` بقائمة — `grep -rn "drive_file\|attendance_excel" packages/core/lib supabase` ويُحدَّث أي
   قيد). أضف دالة `enqueueBytes({required Uint8List bytes, required String fileName, required DriveUploadKind kind})` تكتب
   إلى ملف مؤقت في `stagingDirectory` وتستدعي `enqueueFile` (تعيد `false` عند التكرار).
2. استخرج جمع بيانات الورقة من الواجهة: أنشئ `apps/admin/lib/screens/group_sheet_collector.dart` فيه
   `Future<GroupSheetData> collectGroupSheetData(Ref/ProviderContainer read, GroupGrid grid)` بنفس منطق `collectGroupSheet`
   الحالي ولكن يقبل **`Ref`/`ProviderContainer`** بدل `WidgetRef`، ويقرأ الفوج من `GroupService` مباشرة بدل
   `groupItemProvider` عند غياب الودجت. يصير `collectGroupSheet(WidgetRef, grid)` غلافاً رفيعاً عليه (يجب ألا يتغير سلوك
   الطباعة؛ اختبارات `group_sheet_pdf_test.dart` وطباعة الفوج تغطيه).
3. أنشئ `apps/admin/lib/screens/drive_sheets.dart`:
   `class DriveSheetsUploader { DriveSheetsUploader(this.container, this.queue, this.prefs); Future<int> run({bool force=false}); }`
   - يجلب الأفواج النشطة (`GroupService`/`groupsProvider` غير المؤرشفة) ولكل فوج: يحسب البصمة، يتخطى إن لم تتغير (إلا `force`)،
     يبني الشبكة (`groupGridProvider` لا يصلح خارج الودجت؛ استعمل خدمة الشبكة التي يقرأ منها المزوّد — `GroupGridService` أو
     ما يقابلها — اقرأ `groupGridProvider` لتعرف) ثم `collectGroupSheetData` ثم `GroupSheetPdf.build` (الخط:
     `rootBundle.load('packages/school_ui/assets/fonts/Cairo.ttf')` مرة واحدة)، ثم `queue.enqueueBytes`.
   - بين فوج وآخر `await Future<void>.delayed(Duration.zero)` لعدم تجميد الواجهة. يعيد عدد الملفات التي أُضيفت.
   - اسم الملف: نظّف عبر `_safeFileName` الداخلي (يحذف `\/:*?"<>|`). الفوج بلا مادة: `فوج {رقم}.pdf`.
4. `drive_screen.dart` (`GoogleDriveController`):
   - في `_initialize()` وفي المؤقّت الساعي: بعد `_maybeCreateDailyBackup()` استدعِ `_maybeEnqueueSheets()` (يحترم
     `driveSheetPdfEnabled`، يلتقط الأخطاء إلى `_setBackupStatus('تعذّر تجهيز أوراق الحضور: …')` ولا يوقف النسخة الاحتياطية).
   - أضف إلى الواجهة `DriveController` الدالة `Future<int> enqueueAttendanceSheets({bool force = false})`.
   - `DriveScreen`: بطاقة «أوراق الحضور PDF» فيها مفتاح التفعيل + زر «رفع أوراق الحضور الآن» + سطر الحالة (عدد المرفوع/المنتظر
     من `watchQueue` بنوع `attendance_sheet`).
   - **تنبيه:** `_uploadAndRetain` يمرّر `buckets: {DriveQueueService.bucket}` فقط، فلا حاجة لتعديل العامل؛ تحقق أن
     `cleanupUploadedBackupFiles` لا يحذف ملفات PDF (يفلتر على `kind == backup` فقط، صحيح).
5. الاحتفاظ: ملفات PDF تُستبدل بمسارها، فلا تنظيف. لكن ملفات الطابور المنتهية (`done`) في `drive_uploads` تتراكم: أضف في
   `DriveQueueService` دالة `cleanupUploadedSheetFiles()` تحذف الملف المحلي (وصف الطابور يبقى لمنع إعادة رفع النسخة نفسها
   بعد إعادة التشغيل — **مثل النسخ الاحتياطية**) واستدعها بعد `processPending`.
6. اختبارات:
   - `packages/core/test/domain/drive_queue_service_test.dart`: `enqueueBytes` يخزّن، تكراره بالبايتات نفسها يعيد `false`،
     وتغيير البايتات يعيد `true` (مسار منطقي واحد).
   - `apps/admin/test/drive_sheets_test.dart` (جديد): قاعدة بذاكرة فيها فوجان؛ `DriveSheetsUploader.run` ينتج عنصرين؛ التشغيل
     الثاني دون تغيير ينتج صفراً؛ بعد تسجيل حضور جديد ينتج واحداً؛ `force: true` يعيد البناء. استعمل `queue` حقيقي على
     مجلد مؤقت.
7. الوثائق: `OPERATIONS.md` (قسم Drive): المجلد `أوراق الحضور` وطريقة الإيقاف؛ `DECISIONS.md`: قرارا الاسم الثابت وعدم الأرشفة اليومية.

---

## 4. البند 4 — أقسام المدرسة الخاصة (الأكبر)

### 4.0 المفاهيم والقرارات (مُلزِمة)
- **السنة الدراسية** في طلب المستخدم = **المستوى الدراسي** (جدول `levels` القائم: ابتدائي 1–5، متوسط 1–4، ثانوي 1–3). **لا جدول
  جديد للسنوات**: يُعاد استعمال `Levels` (`LevelService` يديرها في الإعدادات).
- **القسم** (`school_classes`): مثل «1 متوسط – قسم أ»، ينتمي لمستوى واحد.
- **أيام الدراسة:** الأحد→الخميس (`weekday` 7،1،2،3،4 بترقيم `DateTime.weekday`: الاثنين=1 … الأحد=7). **العطلة الجمعة (5) والسبت (6)**
  ثابتتان في الكود (`ClassTimetable.offWeekdays = {5, 6}`)، ويُرفض إنشاء حصة فيهما. (لا إعداد للتعديل في هذه النسخة.)
- **الحصة في البرنامج** (`class_periods`): قسم + يوم + وقت بداية/نهاية (بالدقائق من منتصف الليل كباقي النظام) + مادة + أستاذ
  (+ قاعة اختيارية). عدة مواد في اليوم = عدة صفوف.
- **التعارض:** يُرفض الحفظ إذا (أ) الأستاذ نفسه عنده حصة قسم آخر **أو حصة فوج دعم** (`group_slots`) تتقاطع زمنياً في اليوم نفسه،
  (ب) القاعة نفسها (إن حُدِّدت) محجوزة كذلك، (ج) القسم نفسه عنده حصة أخرى تتقاطع. التقاطع = `aStart < bEnd && bStart < aEnd`
  (نهاية حصة = بداية أخرى **ليست** تعارضاً). ويُطبَّق **العكس** أيضاً: إضافة خانة فوج دعم يجب أن تفحص `class_periods`
  (تعديل `ScheduleService.slotConflicts`/`dateConflicts`).
- **الحضور:** لكل **حدوث** حصة (حصة + تاريخ) سجل لكل تلاميذ القسم: `present` / `absent` / `excused`. النقر على مربع الحصة في
  البرنامج يفتح قائمة حضور وغياب كل تلاميذ القسم لتاريخ ذلك اليوم (يُختار التاريخ؛ الافتراضي: آخر تاريخ ≤ اليوم يوافق يوم الحصة).
- **الدفع في الأقسام:** لا دورات حصص. يُسجَّل لكل تلميذ **فترة رسوم**: من تاريخ إلى تاريخ بمبلغ محدد، ثم دفعات (جزئية ممكنة)
  عليها بوصل. **المتأخر** = يوجد فترة رسوم باقيها > 0 **و** `اليوم > fromDate + مهلة` (مهلة افتراضية **7 أيام**، مفتاح
  `class_fee_grace_days`، قابل للتعديل في الإعدادات ← قسم الأقسام).
- **أستاذ الأقسام:** له خلاص بكل نماذج الأجر (بالحصة/الساعة/التلميذ/الشرائح/راتب شهري/نسبة…) — انظر **§4.11**.
- **حقوق التسجيل ورسوم القسم:** §4.12. **الحضور بالماسح:** §4.13. **SMS:** §4.14. **الأستاذ يرسل ملاحظة للولي بلا موافقة:** §4.16.
- **تطبيقا الأستاذ والتلميذ/الوليّ:** يتغيران (§4.15) مع RLS مفصّلة للأقسام والملاحظات.
- **سنة جديدة (`new_year_service`)** لا تمس الأقسام في هذه النسخة (توثَّق).
- **حذف:** كل الحذف ناعم (`deleted_at`) عبر `SyncWriter.softDelete` ويدخل في `runUndoGroup` للتراجع. لا `purge`.

### 4.1 الإعدادات والمفاتيح (core)
1. `packages/core/lib/src/domain/setting_keys.dart`: أضف
   `featureSupportGroups = 'feature_support_groups'`، `featurePrivateClasses = 'feature_private_classes'`،
   `featuresChosen = 'features_chosen'`، `classFeeGraceDays = 'class_fee_grace_days'`.
2. `school_settings.dart` (`SchoolSettings`): حقول
   `supportGroupsEnabled` (افتراضي **true**)، `privateClassesEnabled` (افتراضي **false**)، `featuresChosen` (افتراضي false)،
   `classFeeGraceDays` (افتراضي 7)؛ حدّث `copyWith`/`fromMap`/`toMap`/`==`/`validate()`:
   - يجب أن يبقى **أحد الخيارين على الأقل** مفعّلاً (خطأ تحقق نصه «فعّل أفواج الدعم أو أقسام المدرسة الخاصة على الأقل»).
   - `classFeeGraceDays` بين 0 و60.
   - غياب المفتاح = الافتراضي (مدرسة قديمة تبقى أفواج دعم فقط، **لا يتغير سلوك أي مدرسة قائمة**).
3. `FeatureFlags` صغير في core (`packages/core/lib/src/domain/feature_flags.dart`):
   `class FeatureFlags { final bool supportGroups; final bool privateClasses; static const all=...; }` + تصدير من
   `school_core.dart` + مزوّد `featureFlagsProvider` (StreamProvider من `settingsServiceProvider.watch()`، يعطي `FeatureFlags.all`
   أثناء التحميل كي لا تومض التبويبات). يوضع حيث تُعرَّف مزوّدات الإعدادات (`grep -rn "settingsServiceProvider" packages`).
4. اختبارات: `packages/core/test/domain/school_settings_test.dart` (الافتراضيات، الذهاب والإياب، رفض الإطفاء المزدوج، مدرسة
   قديمة بلا مفاتيح = أفواج دعم فقط).

### 4.2 قاعدة البيانات المحلية (Drift) — `packages/core/lib/src/data/local`

> **تحديث:** إلى جانب الجداول السبعة أدناه تُضاف: `TeacherPayRules`, `ClassTeacherPayments`, `StudentNotes` (تفاصيلها في §4.11.2 و§4.16)، وأعمدة إضافية على
> `ClassSessions` (`teacherStatus`, `teacherLateMinutes`, `substituteTeacherId`, `heldAt`, `closedAt`، و`periodId` nullable)، و`SchoolClasses`
> (`monthlyFee`, `feeSchedule`, `registrationFee`, `academicYear`)، و`ClassAttendance` (`lateMinutes`)، و`ClassFeePeriods` (`discountType`, `discountValue`, `dueAmount`).
> المجموع **10 جداول جديدة**. أضف أسماءها كلها إلى `sync_profile.dart` وإلى فحص `supabase/tests/001_schema.sql`.
ملف جديد `tables/class_tables.dart` (يستورد `sync_columns.dart` مثل `teaching_tables.dart`)، كل الجداول `with SyncColumns`
(id, createdAt, updatedAt, deletedAt, syncedAt…— اقرأ `sync_columns.dart`):

1. **`SchoolClasses`** (`@DataClassName('SchoolClassRow')`، فهارس `idx_school_classes_level(levelId)`, `_updated(updatedAt)`)
   - `levelId` text references `Levels` (not null) · `name` text · `roomId` text nullable references `Rooms` · `sortOrder` int default 0 ·
     `archivedAt` int nullable.
2. **`ClassPeriods`** (`ClassPeriodRow`، فهارس `(classId, weekday)`, `(teacherId, weekday)`, `(roomId, weekday)`, `(updatedAt)`)
   - `classId` → `SchoolClasses` · `weekday` int (1–7) · `startMinutes` int · `endMinutes` int · `subjectId` → `Subjects` ·
     `teacherId` → `Teachers` · `roomId` nullable → `Rooms`.
3. **`ClassStudents`** (`ClassStudentRow`، **فهرس فريد** `(classId, studentId)` + `(studentId)` + `(updatedAt)`)
   - `classId`, `studentId` · `joinedAt` int · `leftAt` int nullable. (التلميذ **ينتسب لقسم نشط واحد فقط** — تفرضه الخدمة.)
4. **`ClassSessions`** (`ClassSessionRow`، **فريد** `(periodId, date)` + `(classId, date)` + `(updatedAt)`)
   - `periodId`, `classId`, `date` text `YYYY-MM-DD`, `startMinutes`, `endMinutes`, `subjectId`, `teacherId` (نسخة وقت الحدوث حتى لا
     يتغير التاريخ القديم بتعديل البرنامج لاحقاً) · `status` text default `'normal'` (`normal`/`cancelled`).
   - **المعرّف حتمي**: `StableId.classSession(periodId, date)` (أضف إلى `stable_id.dart` بنفس أسلوب `defaultLevel` — UUID v5 أو
     hash ثابت) كي يلتقي جهازان على الصف نفسه ولا يتكرر عند المزامنة.
5. **`ClassAttendance`** (`ClassAttendanceRow`، **فريد** `(sessionId, studentId)` + `(studentId, status)` + `(updatedAt)`)
   - `sessionId`, `studentId`, `status` text (`present`/`absent`/`excused`), `method` text default `'manual'`, `markedBy` text.
6. **`ClassFeePeriods`** (`ClassFeePeriodRow`، فهارس `(studentId)`, `(classId)`, `(updatedAt)`)
   - `classId`, `studentId`, `fromDate` text, `toDate` text, `amount` int (دينار صحيح كباقي النظام — `Money`), `note` text default ''.
7. **`ClassFeePayments`** (`ClassFeePaymentRow`، فهارس `(feeId)`, `(studentId)`, `(updatedAt)`، **فريد** `(receiptNumber)`)
   - `feeId` → `ClassFeePeriods`, `studentId`, `amount` int, `receiptNumber` text, `paidAt` int, `paidBy` text, `note` text default ''.

الربط:
- `app_database.dart`: أضف الجداول السبعة إلى `@DriftDatabase(tables: [...])` (بعد آخر جدول مدرسي) و`part`/import، ثم
  `schemaVersion => 14` وفي `onUpgrade`: `if (from < 14) { await m.createTable(schoolClasses); … createTable لكل جدول؛ ثم createIndex لكل فهرس مُعرَّف بـ @TableIndex }`
  (اتبع أسلوب `from < 3` الموجود: `createIndex(idx…)`). ثم `dart run build_runner build --delete-conflicting-outputs` داخل
  `packages/core` لتوليد `app_database.g.dart` (يُلتزم به).
- `sync_profile.dart` (`_order`): أضف بعد `'join_requests'`:
  `'school_classes', 'class_periods', 'class_students', 'class_sessions', 'class_attendance', 'class_fee_periods', 'class_fee_payments'`
  مع تعليق «الترحيل 0021». (الأمان: خادم لم يطبَّق عليه 0021 يفشل سحبها وحدها ولا يوقف ما قبلها لأنها في آخر القائمة — كما
  هو موثَّق في التعليق الحالي فوقها.)
- لا حاجة لـ `SyncWriter.purgeable` (حذف ناعم فقط). `unaudited` لا يشملها (تُسجَّل في سجل العمليات).

### 4.3 الترحيل على Supabase (`supabase/migrations`)

> **تحديث:** الجداول الإضافية (`teacher_pay_rules`, `class_teacher_payments`, `student_notes`) والأعمدة الإضافية (§4.11.2، `class_attendance.late_minutes`،
> `class_fee_periods` التخفيض) تدخل ضمن `0021` نفسه. و**صلاحيات الجداول الأخرى للأستاذ والوليّ تُكتب كما في جدول §4.15** (بدل `staff_rules(...)` المجردة المذكورة أدناه، التي تكفي فقط للإدارة والعمال).
1. ولِّد `0001_schema.sql` من القاعدة المحلية: `UPDATE_SCHEMA=1 flutter test test/data/supabase_schema_test.dart` (داخل
   `packages/core`) — **لا تعدّله يدوياً**.
2. أنشئ `supabase/migrations/0021_private_school_classes.sql` على نمط `0014_teacher_payments.sql` بالحرف: لكل جدول من السبعة
   `create table if not exists public."…"` بأعمدته (`id,created_at,updated_at,deleted_at,…,synced_at bigint not null default 0`)،
   الفهارس `create index if not exists`، الزناد `trg_sync_stamp`، **وإضافة `unique` لفهارس الفرادة**، ثم الصلاحيات:
   ```sql
   select app.staff_rules('school_classes',     'classes');
   select app.staff_rules('class_periods',      'classes');
   select app.staff_rules('class_students',     'classes');
   select app.staff_rules('class_sessions',     'classes');
   select app.staff_rules('class_attendance',   'classes');
   select app.staff_rules('class_fee_periods',  'classes');
   select app.staff_rules('class_fee_payments', 'classes');
   revoke all on public."…" from anon;  grant select, insert, update on public."…" to authenticated;
   ```
   (كل جدول) + كتلة `do $$ … alter publication supabase_realtime add table … $$` كما في 0014 لكل جدول. **آمن عند التكرار.**
   ملاحظة: `app.can(module, action)` يقرأ `workers.permissions` JSONB فلا حاجة لتعديل دوال الصلاحيات؛ الوحدة الجديدة اسمها `classes`.
3. `supabase/tests/001_schema.sql`: أضف فحص وجود الجداول السبعة (اتبع نمط فحص `teacher_payments`). وأضف اختبار RLS
   (`supabase/tests/0NN_classes_rls.sql` — انظر أرقام الملفات الموجودة): مدير يقرأ ويكتب، عامل بلا `classes.view` يقرأ صفراً،
   أستاذ/وليّ لا يقرأ شيئاً. (تُشغَّل في CI بـ `tool/pg_test.sh`؛ لا `psql` محلياً.)
4. `tool/db_apply_migrations.py`: لا تعديل (يطبّق الملفات بالترتيب).
5. **التطبيق على الخوادم:** يتم بتشغيل workflow `supabase-deploy` بعد الدمج (يطبّق ترحيلات المدارس بما فيها المدرسة التجريبية).
   الدليل (`directory`) **لا يتغير** → لا `directory-deploy`.

### 4.4 الصلاحيات (`packages/core/lib/src/auth/permissions.dart`)
- أضف إلى `PermissionModule`: `classes('classes', 'أقسام المدرسة الخاصة')` (بعد `groups`). أفعاله الافتراضية = القائمة العامة
  (view/add/edit/delete) — لا حالة خاصة في `actions`.
- ابحث عن كل `switch`/قوائم شاملة على `PermissionModule` (`grep -rn "PermissionModule\." packages apps --include=*.dart | grep -n "switch\|values"`)
  وأضف الوحدة: شاشة صلاحيات العامل، قوالب الصلاحيات الجاهزة إن وُجدت، اختبارات `permissions_test.dart`.
- تغيير تسمية `groups`: `'الأفواج'` → `'أفواج الدعم'` (التسمية فقط، `code` يبقى `groups`). حدّث الاختبارات التي تطابق النص.

### 4.5 الخدمات (core/domain) — ملف لكل خدمة، تتبع نمط `GroupService`/`PayoutService` (مُنشئ `(db, writer)`)

**`class_service.dart` — `ClassService`**
- `Stream<List<ClassItem>> watchByLevel(String levelId)` و`watchAll()`؛ `ClassItem` = صف + `levelName` + `studentCount` + `periodCount`
  (استعلام SQL مخصّص واحد على نمط `GroupService.watchAll` كي تتحدث الواجهة فور التغيير).
- `create({levelId, name, roomId})`, `update(...)`, `archive(id)`, `delete(id)` (ناعم؛ يرفض الحذف إن كان فيه تلاميذ نشطون
  برسالة «انقل التلاميذ أو احذفهم أولاً»).
- التحقق: الاسم غير فارغ ومميز داخل المستوى (`ValidationException.field('name', …)`).

**`class_timetable_service.dart` — `ClassTimetableService`**
- `static const Set<int> offWeekdays = {5, 6};` · `static const List<int> studyWeekdays = [7, 1, 2, 3, 4];` (ترتيب العرض: الأحد أولاً).
- `Stream<List<ClassPeriodItem>> watchPeriods(String classId)` (مع اسم المادة والأستاذ والقاعة).
- `Future<List<ScheduleConflict>> conflicts({classId, weekday, startMinutes, endMinutes, teacherId, roomId, excludePeriodId})`:
  يستعلم `class_periods` (بنوعي التعارض: `teacher`, `room`) **و** `group_slots` للأفواج النشطة (يعيد استعمال `ScheduleService`
  الموجود: أضف إليه دالة `slotOccupancyForClasses`، وعدّل `ConflictKind` بإضافة `classSelf('القسم مشغول')`) ويضيف تعارض
  القسم مع نفسه. الرسالة: `الأستاذ مشغول: القسم {اسم} من 10:00 إلى 12:00` أو «… الفوج N …».
- `add/update/remove` الحصة: داخل `db.transaction` + `writer.runUndoGroup('برنامج القسم')`؛ يرفض (يرمي `ValidationException`) أيام العطلة،
  `end <= start`، تعارضاً (رسالة التعارض الأولى)، أستاذاً لا يدرّس المادة؟ **لا يُرفض** (تحذير واجهة فقط؛ `TeacherSubjects` تُستعمل لتصفية القائمة ولا
  تُلزم).
- **تعديل الربط العكسي:** `ScheduleService.slotConflicts` و`dateConflicts` (التي تفحص `group_slots`/`sessions`) تفحص الآن أيضاً
  `class_periods` للأستاذ نفسه (نفس اليوم/الوقت) فلا يُدخل مدير خانة فوج دعم فوق حصة قسم. اختبارات حالتي العكس.

**`class_attendance_service.dart` — `ClassAttendanceService`**
- `Future<ClassSessionRow> sessionFor({periodId, date})` — get-or-create بالمعرّف الحتمي؛ يتحقق أن `date` يوافق `weekday` الحصة.
- `Stream<List<ClassAttendanceItem>> watchRoster(sessionId)`: كل تلاميذ القسم الذين كانوا منتسبين وقت الحصة
  (`joinedAt <= endOfDay(date)` و`leftAt` null أو `>` بداية اليوم) مع حالتهم (قد تكون «لم تُسجَّل»).
- `mark({sessionId, studentId, status})` (upsert بالمفتاح الفريد) و`markAll(sessionId, status)` (للتلاميذ غير المسجلين فقط)،
  `clear(sessionId, studentId)` (حذف ناعم). كلها `runUndoGroup`.
- `Future<ClassAbsenceSummary> absencesOf(studentId, {from, to})`: عدد الغياب (`absent`) والغياب بعذر (`excused`) ومجموع الحصص المسجلة.
- `Stream<Map<String,int>> watchAbsenceCounts(classId)`: غيابات كل تلميذ (للتبويب «التلاميذ»).
- الحضور بالماسح (QR) للأقسام **داخل النطاق**: §4.13 (مسح التلميذ والأستاذ والإغلاق التلقائي). ما سبق في هذه الخدمة هو الحضور اليدوي وما يشترك فيه.

**`class_roster_service.dart` — `ClassRosterService`**
- `addStudent(classId, studentId)` يرفض إن كان التلميذ منتسباً لقسم **آخر** نشط (رسالة باسم القسم)، ويستأنف سطراً قديماً
  محذوفاً/خارجاً بنفس الزوج بدل إنشاء جديد (فهرس الفرادة)؛ `removeStudent` يضع `leftAt` (لا يحذف السجل كي يبقى تاريخ الحضور والدفع).
- `Stream<List<ClassStudentItem>> watchStudents(classId)` مع الاسم والهاتف.

**`class_fee_service.dart` — `ClassFeeService`**
- `addFeePeriod({classId, studentId, fromDate, toDate, amount, note})`: يتحقق `from <= to`، `amount > 0`، **وعدم تقاطع** فترة
  رسوم أخرى للتلميذ نفسه (رسالة «تتقاطع مع فترة {from}–{to}»).
- `Stream<List<ClassFeeStatus>> watchStatuses(classId)`: لكل تلميذ: أحدث/كل فترات الرسوم، `paid` (مجموع الدفعات غير المحذوفة)،
  `remaining`، `status` ∈ {`paid`,`partial`,`unpaid`,`late`} حيث `late` = `remaining > 0 && today > fromDate + graceDays`.
  `today` قابلة للحقن (`clock`) للاختبار.
- `Stream<List<LateStudent>> watchLate({String? classId})` للقائمة العامة «المتأخرون» (كل الأقسام) ولعداد الرئيسية.
- `pay({feePeriodId, amount, note, receiptPrefix})` يرفض `amount <= 0` أو `> remaining`؛ رقم الوصل: `nextReceipt(prefix)` على غرار
  `PayoutService.nextTeacherReceipt` بصيغة **`{prefix}-C00001`** (استعلام MAX على `class_fee_payments` **بما فيها المحذوفة ناعماً** فلا يُعاد
  استعمال رقم). `deletePayment(id)` حذف ناعم بصلاحية `classes.delete`.
- الوصل: `ReceiptData` العادي (الباني الأول) بـ `studentName`، و`description` = «رسوم القسم {اسم} من {from} إلى {to}»،
  `remaining` بعد الدفع، `labels` الافتراضية للتلميذ. الطباعة عبر `ReceiptPdf.build` و`pdfPresenterProvider.show` كما في
  `printTeacherReceipt`.

مزوّدات Riverpod: ملف `apps/admin/lib/screens/classes/class_providers.dart` (أو في core إن كانت تُعرَّف هناك — اتبع مكان
`groupServiceProvider`): `classServiceProvider`, `classTimetableServiceProvider`, `classAttendanceServiceProvider`,
`classRosterServiceProvider`, `classFeeServiceProvider`, ومزوّدات `StreamProvider.autoDispose.family` للقوائم.

### 4.6 الواجهة (admin) — مجلد جديد `apps/admin/lib/screens/classes/`

المسارات (تُسجَّل في `adminPages` بصلاحية `PermissionModule.classes` — أفعال: view للقراءة، add/edit للتعديل):
| المسار | الشاشة | ملاحظة |
|--------|--------|--------|
| `/classes` | `ClassesScreen` | اختيار **السنة الدراسية** ثم قائمة أقسامها |
| `/classes/:id` | `ClassDetailsScreen` | تبويبان: «برنامج الدراسة» · «التلاميذ» |
| `/classes/:id/period/:periodId` | `ClassAttendanceScreen` | `?date=YYYY-MM-DD` اختياري |
| `/classes/late` | `LateStudentsScreen` | المتأخرون في كل الأقسام |

1. **`ClassesScreen`**: شريط أفقي من رقاقات المستويات (`LevelService` — الترتيب بـ `sortOrder`) يتذكر آخر مستوى؛ تحته بطاقات
   الأقسام (`ClayCard`): الاسم، عدد التلاميذ، عدد الحصص الأسبوعية، شارة حمراء «N متأخر». زر عائم/شريط «+ قسم» (صلاحية add)
   يفتح `showClayBottomSheet` (الاسم + المستوى المختار + القاعة الافتراضية اختياري). زر «المتأخرون» في الشريط العلوي.
   حالة فارغة نصها «لا أقسام في هذه السنة بعد».
2. **`ClassDetailsScreen`**: `ClayAppBar` باسم القسم والمستوى، `TabBar` بتبويبين. قائمة الإجراءات (تعديل الاسم/أرشفة/حذف).
   - **تبويب «برنامج الدراسة»**: عرض أسبوعي: عمود لكل يوم دراسة بالترتيب الأحد→الخميس (في الشاشات العريضة: أعمدة؛ في الضيقة:
     أقسام عمودية مطوية لكل يوم). كل حصة بطاقة (`key: ValueKey('period-{id}')`) تعرض «المادة — الأستاذ» و«10:00–12:00» والقاعة.
     **ضغطة** على البطاقة ← `ClassAttendanceScreen`. **ضغطة مطوّلة/زر ⋮** ← تعديل/حذف (صلاحيتا edit/delete).
     زر «+ حصة» لكل يوم (key `add-period-{weekday}`) يفتح نموذج: اليوم (قائمة الأيام الدراسية فقط)، من/إلى (`showTimePicker`
     بمنسق 24 ساعة)، المادة (قائمة `Subjects` للمستوى أولاً ثم الباقي)، الأستاذ (قائمة مرتبة: من يدرّس المادة أولاً ثم الباقي)،
     القاعة اختياري. عند «حفظ» يستدعي `conflicts(...)`؛ إن وُجد تعارض يُعرض نصه الأحمر **داخل** النموذج ولا يُغلق.
     تحت الجدول سطر «عطلة: الجمعة والسبت».
   - **تبويب «التلاميذ»**: بحث بالاسم؛ صف لكل تلميذ: الاسم، «غيابات: N» (+ «بعذر: M»)، شارة الرسوم (مدفوع أخضر / جزئي برتقالي / غير مدفوع
     رمادي / **متأخر أحمر**) وتحتها «الباقي X دج». رقاقة تصفية «المتأخرون فقط». زر «+ إضافة تلميذ» يفتح منتقياً من التلاميذ غير المنتسبين لقسم.
     ضغطة على الصف ← `showClayBottomSheet` «حساب التلميذ»: قائمة فترات الرسوم (من–إلى، المبلغ، المدفوع، الباقي)، زر «+ فترة رسوم»
     (تاريخان بـ `showDatePicker` ومبلغ) ، زر «دفع» لكل فترة (مبلغ ≤ الباقي، ملاحظة؛ بعد الحفظ يفتح الوصل تلقائياً)،
     قائمة الدفعات مع طباعة وحذف (صلاحية)، وقائمة آخر الغيابات بتواريخها. زر «إخراج من القسم».
3. **`ClassAttendanceScreen`**: عنوان «{المادة} · {القسم}» وسطر «{اليوم} {التاريخ} · {من}–{إلى}». أسهم/منتقي تاريخ يقفز بين
   الأسابيع (نفس اليوم). قائمة كل تلاميذ القسم، لكل تلميذ ثلاثة أزرار (حاضر/غائب/بعذر) أو ضغطة تدوّر الحالة؛ ألوان كما في
   شبكة الأفواج (حاضر أزرق، غائب أحمر، بعذر برتقالي). أزرار: «الكل حاضر»، «الكل غائب». ملخص أعلى الشاشة (حاضرون/غائبون/لم يُسجَّلوا).
   تحديث لحظي: يتبع `ref.invalidate`/Stream وليس إعادة فتح (درس السابق: الخلية يجب أن تتلون فوراً). **للقراءة فقط** إن لم تتوفر `classes.edit`.
4. **`LateStudentsScreen`**: قائمة (القسم · التلميذ · الفترة · الباقي · أيام التأخر) مرتبة بأقدمية التأخر؛ ضغطة تفتح حساب التلميذ.
   زر «اتصال/رسالة» اختياري؛ **لا** إرسال SMS تلقائي في هذه النسخة.

### 4.7 التنقل والتسمية والإخفاء حسب الإعداد
1. `packages/ui/lib/src/shell/app_tab.dart` و`app_page.dart`: أضف حقلاً اختيارياً `SchoolFeature? feature` (enum في core:
   `supportGroups`, `privateClasses`) وعدّل `visibleTo(AccessPolicy policy, {FeatureFlags flags = FeatureFlags.all})` ليرفض
   عند تعطّل الميزة. `school_app.dart` (السطور ≈80، 104، 108، 191) يقرأ `featureFlagsProvider` ويمرّره (يُعاد بناء الـ router
   حيث لزم؛ اقرأ الملف قبل التعديل — التبويبات تُحسب من `session.policy` الآن).
2. `admin_tabs.dart`:
   - تبويب `'/groups'`: التسمية **«أفواج الدعم»**، `feature: supportGroups`.
   - تبويب جديد `'/classes'` بتسمية **«الأقسام»** وأيقونة `ClayIcons.students` (أو `Icons.class_outlined`)، `requires: classes`،
     `feature: privateClasses`، و**يظهر كتبويب فقط إذا كانت أفواج الدعم معطَّلة** (حدّ الشريط السفلي 5 وجهات:
     `clay_navigation.dart:69`). إن فُعِّلت الميزتان معاً: لا تبويب «الأقسام»؛ بدلاً منه مدخل «الأقسام» في
     «المزيد» (قسم التعليم، `MoreEntry(path: '/classes', requires: classes, feature: privateClasses)`) وزر سريع في الرئيسية.
     طبّق ذلك بحقل `AppTab.showOnlyWhenOff: SchoolFeature?` أو بمنطق في `school_app.dart` — المهم النتيجة:
     | الأفواج | الأقسام | شريط التنقّل |
     |---|---|---|
     | ✔ | ✘ | الرئيسية، التلاميذ، **أفواج الدعم**، المدفوعات، المزيد (كما اليوم) |
     | ✘ | ✔ | الرئيسية، التلاميذ، **الأقسام**، المدفوعات، المزيد |
     | ✔ | ✔ | الرئيسية، التلاميذ، **أفواج الدعم**، المدفوعات، المزيد + «الأقسام» في المزيد والرئيسية |
   - صفحات `/groups/*`, `/schedule`, `/activities`, `/waiting` (مرتبطة بالأفواج) تُوسَم `feature: supportGroups` وكذلك مداخلها في
     `more_page.dart` (`MoreEntry.feature`). ما ليس مرتبطاً بالأفواج (التلاميذ، المدفوعات، المستحقات…) يبقى ظاهراً.
   - مسار ممنوع (ميزة معطَّلة) ← إعادة توجيه إلى `/dashboard` (نمط `AppPage.visibleTo` القائم).
3. **إعادة التسمية «الأفواج» ← «أفواج الدعم»** في تطبيق الإدارة فقط: شغّل `grep -rn "الأفواج" apps/admin/lib packages/ui/lib packages/assistant/lib --include=*.dart`
   (≈39 موضعاً) وحدّد كل موضع ظاهر للمستخدم: عنوان `GroupsScreen`، بطاقة الرئيسية («N فوج نشط» ← «N فوج دعم نشط»)، المزيد، الإحصاءات، نصوص
   المساعد والدروس. **لا** تغيّر تطبيقي الأستاذ والتلميذ. حدّث الاختبارات والـ goldens (`--update-goldens` ثم مراجعة بصرية).
4. الرئيسية (`dashboard_screen.dart`): إذا `privateClasses` مفعّلة وللمستخدم صلاحية `classes.view`: زر سريع «الأقسام» (`/classes`)
   وبطاقة مؤشر «متأخرو الأقسام: N» (`/classes/late`). وإذا `supportGroups` معطَّلة تُخفى بطاقات «حصص اليوم/عدد الأفواج»
   المرتبطة بالأفواج (`_Kpi` الخاص بالحضور والأفواج) ويبقى التلاميذ/الأساتذة/العمال.

### 4.8 الإعدادات + سؤال التجربة
1. **`settings_screen.dart`**: بطاقة جديدة «أنواع الدراسة في المدرسة» (قبل «المستويات»): مفتاحان
   `SwitchListTile`: **«أفواج الدعم»** (مفتاح `feature-support-groups`) و**«أقسام المدرسة الخاصة»** (`feature-private-classes`) + حقل
   «مهلة التأخر عن رسوم الأقسام (أيام)» (يظهر عند تفعيل الأقسام). الحفظ عبر `SettingsService.save` (نفس زر الحفظ الحالي أو فوري —
   اتبع نمط الشاشة). منع إطفاء الاثنين (رسالة التحقق). عند **إطفاء** ميزة: `showClayConfirm` «ستختفي من التطبيق ولا تُحذف بياناتها،
   ويمكن إعادة تفعيلها هنا في أي وقت». صلاحية `settings.edit`.
2. **سؤال أول مرة** — ودجت `SchoolKindDialog` في `apps/admin/lib/screens/school_kind_dialog.dart`:
   - يُعرض مرة واحدة من `DashboardScreen` (post-frame في `initState`) عندما: `!settings.featuresChosen` **و** لا توجد أفواج دعم ولا
     أقسام في قاعدة هذا الجهاز (مدرسة جديدة/تجربة). **التجربة** تدخل هنا حتماً لأنها قاعدة فارغة.
   - إن وُجدت أفواج دعم مسبقاً (مدرسة قائمة): **يُكتب `featuresChosen=true` بصمت** مع `supportGroupsEnabled=true`،
     `privateClassesEnabled=false`، ولا يُسأل أحد (لا تغيير لسلوك المدارس الحالية).
   - الحوار غير قابل للإغلاق بالنقر خارجه: عنوان «ما نوع مدرستك؟»، مربعا اختيار (يمكن الاثنان): **«مدرسة خاصة (أقسام وبرنامج يومي)»** و
     **«مدرسة دروس دعم (أفواج)»**؛ زر «متابعة» معطّل حتى يُختار واحد على الأقل. التفعيل: الخاصة ← `privateClassesEnabled=true`؛ الدعم ←
     `supportGroupsEnabled=true`؛ **ما لم يُختر يُطفأ** (فمن اختار الخاصة فقط تُخفى عنه الأفواج، ويعيد تفعيلها من الإعدادات).
   - يحفظ `featuresChosen=true` + المفتاحين في معاملة واحدة عبر `SettingsService.save`، ثم يعيد التوجيه (التبويبات تتبدل تلقائياً
     من `featureFlagsProvider`).
   - للعامل بلا `settings.edit`: لا يُعرض الحوار (يعرضه المدير عند أول دخول له).
3. اختبارات: `settings_screen_test.dart` (مفتاحان، رفض إطفاء الاثنين، تأكيد الإطفاء، حفظ المهلة)، `school_kind_dialog_test.dart`
   (قاعدة فارغة ← يظهر؛ اختيار «دعم» فقط ← أقسام مخفية وأفواج ظاهرة؛ «خاصة» فقط ← العكس؛ «كلاهما»؛ قاعدة فيها فوج ← لا يظهر
   وتُكتب القيم الافتراضية؛ لا يظهر ثانيةً بعد `featuresChosen`).

### 4.9 الاختبارات (core) — بنية `packages/core/test/domain`
- `class_service_test.dart`، `class_timetable_service_test.dart` (تعارض أستاذ مع قسم آخر، مع فوج دعم، العكس، قاعة، القسم نفسه،
  حافة النهاية=البداية مسموحة، يوما الجمعة والسبت مرفوضان)، `class_attendance_service_test.dart` (إنشاء الحدوث حتمياً — جهازان يلتقيان على
  المعرّف نفسه، تاريخ لا يوافق اليوم مرفوض، upsert لا يكرر، roster يحترم `joinedAt/leftAt`، عدّ الغياب)، `class_roster_service_test.dart`
  (قسم واحد نشط للتلميذ)، `class_fee_service_test.dart` (تقاطع الفترات، دفع جزئي، دفع أكثر من الباقي مرفوض، `late` بالمهلة بحقن الساعة،
  رقم الوصل `-C00001` يتزايد ولا يعود بعد الحذف الناعم).
- `packages/core/test/data/supabase_schema_test.dart` يمر بعد توليد 0001؛ `sync_profile_test` (إن وُجد) يضم الجداول الجديدة؛
  اختبار ترقية القاعدة v13→v14 (على نمط اختبارات الترقية الموجودة إن وُجدت، وإلا `app_database_test`: إنشاء قاعدة v13 يدوياً ثم فتحها).
- واجهة (`apps/admin/test/classes_*_test.dart`): الشاشات الثلاث + اختبار التبويبات الثلاثة في جدول §4.7 + goldens لـ
  `ClassDetailsScreen` (نور/ظلام × سطح مكتب فقط كالنمط الحالي) إن كان نمط goldens يغطي شاشات مشابهة.

### 4.10 الوثائق والمساعد
- أضف إلى DECISIONS.md قرارات §4.11–§4.16 (نماذج الأجر، تعريف الحصة المنعقدة، أولوية القواعد، الملاحظات بلا موافقة، إعادة استعمال القوالب).
- `DECISIONS.md`: قرارات §4.0 كلها (السنة=المستوى، العطلة ثابتة، المهلة، سنة جديدة لا تمسها).
- `OPERATIONS.md`: خطوة نشر «تشغيل supabase-deploy بعد دمج 0021»، وقائمة فحص ميداني §11: (1) إنشاء قسم وحصتين متقاطعتين تُرفضان،
  (2) تسجيل غياب وظهوره في تبويب التلاميذ، (3) فترة رسوم + دفع + وصل + متأخر.
- `assistant_knowledge.dart` و`tutorial_lessons.dart`: فقرة لـ«أقسام المدرسة الخاصة» وإعدادات الأنواع.
- `HANDOFF.md`/`PROGRESS.md`: حدّثهما بعد الإصدار.

---

### 4.11 خلاص أساتذة الأقسام (كل نماذج الأجر الممكنة)

> **تصحيح من صاحب المشروع:** للأقسام حقوق تسجيل وخلاص للأساتذة، والأجر قد يكون على التلميذ أو الحصة أو الحصة حسب عدد التلاميذ.
> هذا القسم يحل محل أي عبارة سابقة تقول «لا خلاص للأقسام». الأفواج القائمة (`TeacherPayouts`/`TeacherPayments`) **لا تُمس**.

**الفكرة:** لكل أستاذ **قاعدة أجر** (أو أكثر) تُحدد كيف يُحسب ما يستحقه من حصص الأقسام. يُحسب المستحق آلياً من الحصص المنعقدة
فعلاً، ثم يُدفع للأستاذ بوصل (دفعة كاملة أو جزء) فينقص رصيده، تماماً كما في «دفع الأستاذ» للأفواج.

#### 4.11.1 نماذج الأجر (`TeacherPayModel`) — الكل مدعوم، ويُختار واحد (+ أساس ثابت اختياري) لكل قاعدة
| الرمز | الاسم في الواجهة | الصيغة لكل **حصة منعقدة** أو لكل **شهر** |
|-------|-------------------|---------------------------------------------|
| `monthlySalary` | راتب شهري ثابت | `baseAmount` لكل شهر (يُخفَّض بالغياب §4.11.3؛ شهر جزئي ← بنسبة أيام الدراسة المتبقية) |
| `perHour` | بالساعة | `rate × (نهاية − بداية)/60` لكل حصة |
| `perSession` | بالحصة | `rate` ثابت لكل حصة |
| `perStudentPerSession` | على كل تلميذ في كل حصة | `rate × عدد التلاميذ` حيث العدد = الحاضرون (`countBasis=present`) أو المنتسبون (`enrolled`) |
| `perSessionByCount` | بالحصة حسب عدد التلاميذ (شرائح) | مبلغ الشريحة التي يقع فيها العدد: `tiersJson = [{"from":1,"to":10,"amount":1500},{"from":11,"to":20,"amount":2500},{"from":21,"to":null,"amount":3500}]` (العدد حاضرون أو منتسبون كما سبق) |
| `perStudentPerMonth` | على كل تلميذ في الشهر | `rate × عدد المنتسبين للقسم في الشهر` (كأفواج الدعم: `ratePerStudent`)؛ إن شاركه أستاذ آخر في القسم يُوزَّع بنسبة ساعاته (`weightByHours=true`) |
| `percentOfFees` | نسبة من الرسوم المحصَّلة | `percent% × ما دُفع فعلاً` (من `class_fee_payments` في الشهر) لتلاميذ أقسامه، موزعاً بنسبة ساعات الأستاذ من ساعات القسم |
| (إضافة) `baseAmount` | أساس ثابت شهري | يُضاف إلى أي نموذج أعلاه (مثلاً: 20000 + 600 بالساعة) |
| (إضافة) `absenceDeduction` | خصم عن كل حصة غاب عنها | مبلغ يُخصم لكل حصة غياب بلا بديل |
| (إضافة) `lateDeductionPerMinute` | خصم عن كل دقيقة تأخر | يُحسب من `class_sessions.teacherLateMinutes` |
| (إضافة) `minimumPerSession` / `maximumPerSession` | حدّ أدنى/أعلى للحصة | اختياري |

الحالات المتفرعة المطلوب دعمها صراحةً (كل واحدة باختبار):
1. أستاذ واحد يدرّس ماداتين في قسمين بأجرين مختلفين ← قاعدتان بنطاقين (`classId`/`subjectId`).
2. نفس الأستاذ براتب ثابت لقسم وبالساعة لقسم آخر.
3. شرائح العدد بالمنتسبين (مستقرة) مقابل الحاضرين (تتغير يومياً) — الاثنان.
4. حصة غُيِّر أستاذها يوماً واحداً (بديل) ← يُحسب لـ `substituteTeacherId` بقاعدة البديل، ولا يُخصم على الأصلي إن كان الغياب بإذن
   (`teacherStatus='excused'`).
5. حصة ملغاة (`status='cancelled'`) أو عطلة ← لا تُحسب.
6. حصة تعويضية (`makeup`) تُحسب كحصة عادية.
7. تغيير القاعدة في منتصف الشهر ← تسري القاعدة التي `validFrom ≤ تاريخ الحصة` (لكل حصة قاعدتها)، وأجر الراتب الثابت يُقسَّم على جزأي الشهر بنسبة الأيام.

#### 4.11.2 الجداول (تُضاف إلى Drift v14 و`0021`)
- **`TeacherPayRules`** (`teacher_pay_rules`): `teacherId`، `classId` nullable، `subjectId` nullable، `model` text، `rate` int default 0،
  `countBasis` text default `'present'`، `tiersJson` text nullable، `percent` int nullable، `baseAmount` int default 0، `absenceDeduction` int
  default 0، `lateDeductionPerMinute` int default 0، `minPerSession` int nullable، `maxPerSession` int nullable، `weightByHours` bool default true،
  `validFrom` text (`YYYY-MM-DD`)، `validTo` text nullable، `note` text default ''. فهارس `(teacherId, validFrom)`, `(classId)`.
  **أولوية الاختيار** لحصة: القاعدة الأخص (`classId`+`subjectId`) ثم `classId` ثم `subjectId` ثم العامة، وبين المتساويتين الأحدث `validFrom ≤ التاريخ`.
- **`ClassTeacherPayments`** (`class_teacher_payments`): `teacherId`، `amount`، `receiptNumber` (`{prefix}-K00001`)، `dueBefore`، `paidAt`، `paidBy`، `note`،
  `details` (لقطة JSON كما في `TeacherPayments.details`: الأشهر المغطاة والبنود وقت الدفع)، `periodKey` text nullable (`2026-09` إن دُفع عن شهر بعينه).
  لا `groupId`. فريد على `receiptNumber`. حذف ناعم، ورقم الوصل لا يُعاد استعماله (استعلام MAX يشمل المحذوف ناعماً).
- أعمدة إضافية على **`ClassSessions`**: `teacherStatus` text default `'scheduled'` (`scheduled`/`present`/`late`/`absent`/`excused`/`substitute`)،
  `teacherLateMinutes` int default 0، `substituteTeacherId` text nullable، `heldAt` int nullable (وقت اعتماد انعقاد الحصة)،
  `closedAt` int nullable، `periodId` يصير **nullable** (حصة تعويضية/إضافية بلا خانة أسبوعية).
- أعمدة إضافية على **`SchoolClasses`**: `monthlyFee` int default 0، `feeSchedule` text default `'monthly'` (`monthly`/`trimester`/`yearly`)،
  `registrationFee` int nullable (يتجاوز إعداد المدرسة العام)، `academicYear` text default '' (مثل `2026-2027`).

#### 4.11.3 الحساب — `ClassPayoutService` (core/domain/class_payout_service.dart)
- **الحصة المنعقدة** = `status='normal'` (أو `makeup`) **و** (`heldAt` غير فارغ **أو** فيها سجل حضور واحد على الأقل). تُعتمد تلقائياً عند أول تسجيل
  حضور، أو يدوياً بزر «انعقدت الحصة» (حصة بلا تلاميذ حضروا لكن الأستاذ حضر).
- `Future<ClassPayStatement> statement(teacherId, {from, to})` يعيد بنوداً (قسم، مادة، عدد الحصص، الساعات، العدد المعتمد، النموذج، المبلغ) +
  الخصومات + المجموع. **حتمي ومخبَّأ**: لا يغيّر شيئاً، ويقبل `today` محقوناً.
- `Future<ClassTeacherAccount> account(teacherId)`: `earned` (كل الأشهر منذ أول قاعدة)، `paid` (مجموع الدفعات غير المحذوفة)، `remaining`، `balance`،
  `byMonth` (خريطة شهر ← مستحق). نفس واجهة `TeacherAccount` ليعاد استعمال الودجتات.
- `Future<ClassTeacherPaymentRow> pay({teacherId, amount, note, receiptPrefix, periodKey})`: يرفض `amount ≤ 0` أو `> remaining`
  (`ValidationException.field('amount', …)`)، ينشئ الوصل، يخزّن `dueBefore` و`details`، داخل `runUndoGroup('دفع أستاذ القسم')`.
  `deletePayment` حذف ناعم بصلاحية `payouts.delete`+`payouts.edit` (مثل `deleteTeacherPayment`).
- ديون/سلف الأستاذ: يُعرض `StaffDebts` القائم (سلفة سابقة) كسطر معلوماتي في الكشف، **ولا** يُخصم تلقائياً (قرار يتخذه المدير عند الدفع بكتابة ملاحظة)؛
  خيار «خصم سلفة» كاقتراح لاحق (§4.18).
- إدراج في التقرير المالي الشهري (`monthly_finance_report.dart`) و`statistics_service.dart`: «رسوم الأقسام المحصَّلة» في الإيرادات و«أجور أساتذة الأقسام» في المصروفات،
  ويُقسَّم عرضها «أفواج الدعم / الأقسام». عدّل اختبارات التقرير.

#### 4.11.4 الواجهة
- **ملف الأستاذ (admin)**: بطاقة «أجر الأستاذ في الأقسام» تعرض قواعده الحالية وزر «+ قاعدة أجر»؛ نموذج متغير الحقول حسب النموذج
  (مثلاً `perSessionByCount` يعرض جدول شرائح قابلاً للإضافة والحذف مع تحقق: لا فجوات ولا تداخل، الأولى تبدأ من 1)، ونطاق (كل الأقسام / قسم / مادة)،
  وتاريخ السريان. زر «محاكاة هذا الشهر» يعرض المستحق التقديري قبل الحفظ.
- **«خلاص الأساتذة» (`/payouts`)**: تبويب/قسم جديد «أقسام المدرسة»: كل أستاذ وله رصيد؛ ضغطة تفتح **كشف الأستاذ الشهري** (بنود لكل قسم/مادة) وزر
  «تأكيد الدفع للأستاذ» (تأكيد ثم وصل مطبوع، كما §2). `ReceiptData.teacher` مع وصف «أجر شهر {شهر} — أقسام المدرسة».
- **تطبيق الأستاذ، تبويب «خلاصي»**: يضيف قسماً «أقسامي» بكشف الشهر والدفعات (قراءة فقط) — انظر §4.15.

### 4.12 حقوق التسجيل ورسوم الأقسام (تفصيل)
1. **حقوق التسجيل**: تُعاد استعمال جدول `RegistrationFees` وإعدادَي `registrationFee`/`registrationFeePeriod` وشاشة `/fees` كما هي. عند **انتساب تلميذ لقسم**
   (`ClassRosterService.addStudent`) يُنشأ له سطر حقوق للفترة الحالية إن لم يكن موجوداً (الفهرس الفريد `(studentId, periodKey)` يمنع التكرار مع أفواج الدعم:
   تلميذ في فوج وقسم يدفع حقوقاً **مرة واحدة**). المبلغ = `SchoolClasses.registrationFee ?? settings.registrationFee`. صفر ← لا سطر.
2. **رسوم الدراسة** (`class_fee_periods`): يضاف إليها `discountType`/`discountValue`/`dueAmount` (بعد التخفيض). `DiscountType` القائم (`none/percent/fixed/exempt`).
   - **مولّد الفترات**: زر «توليد رسوم القسم» يأخذ: التلاميذ (الكل/المحددون)، الجدول (`monthly`/`trimester`/`yearly`)، تاريخ البداية والنهاية للسنة، المبلغ لكل فترة
     (افتراضي `SchoolClasses.monthlyFee`)، وعدد الأقساط للسنوي. ينشئ فترات متجاورة بلا تقاطع ويتخطى ما هو موجود. يعرض معاينة قبل الحفظ.
   - **تخفيض الإخوة/الأيتام/الإعفاء**: بحقل التخفيض لكل فترة (ولكل تلميذ عند التوليد). اقتراح الخصم العائلي تلقائياً: §4.18.
3. **المتأخرون**: تعريف §4.0؛ مرتَّبون بالأقدم، مع «اتصال» (يفتح تطبيق الهاتف عبر `url_launcher` إن كان الحزمة موجودة) و«تذكير SMS» (§4.14).
4. **وصل الدفع**: `ReceiptData` للتلميذ بالوصف والفترة. وصل **كشف حساب التلميذ** (طباعة PDF بكل فتراته ودفعاته وما بقي) زر في «حساب التلميذ».
5. دفع جزئي ← يبقى `partial`. دفع مقدّم لفترات لاحقة: يُسجَّل على الفترة المختارة فقط (لا توزيع تلقائي في هذه النسخة).
6. المبالغ دنانير صحيحة (`Money`).

### 4.13 الحضور بالماسح (QR) للأقسام
> **تصحيح:** الحضور بالماسح هو أفضل ما في التطبيق ويجب أن يعمل مع الأقسام كما مع الأفواج، على كل التلاميذ وكل الحصص.

1. `ScanService._scanStudent` (`packages/core/lib/src/domain/scan_service.dart` ≈ السطر 259): إضافة مسار الأقسام **قبل** الرجوع إلى «ضيف/في مكان آخر»:
   - تحميل أقسام التلميذ النشطة (`class_students` غير المحذوفة و`left_at IS NULL`، القسم غير مؤرشف).
   - البحث عن حصة قسم جارية الآن: `class_periods` ليوم اليوم بحيث `start − scanMarginMinutes ≤ الآن ≤ end` (ثم get-or-create لـ`class_sessions` بالمعرّف
     الحتمي)، أو حصة تعويضية بلا `periodId` في الوقت نفسه.
   - **تسجيل حاضر** بـ`method='qr'` و`scannedAt`، و**التأخر**: بعد `start + graceMinutes` يُعاد `lateMinutes` في النتيجة (يُخزَّن في `class_attendance.lateMinutes`
     عمود جديد int default 0، لتقارير التأخر). مسح مكرر ← «مسجّل سابقاً» دون تغيير.
   - إن تقاطع مع حصة فوج دعم جارية (تلميذ في الاثنين): تُقدَّم الأقرب بداية، والأخرى لا تُسجَّل، وتُعاد النتيجة بوسم واضح.
2. `ScanResult` يزداد حقل `className` (واسم المادة يُملأ في `subjectName`)، ويستعمله `scanner_screen.dart` وبطاقة `GlobalScanHost` لعرض «حضر في {المادة} — {القسم}».
3. مسح **أستاذ** (`_scanTeacher`): إن كانت له حصة قسم جارية يُسجَّل `class_sessions.teacherStatus='present'` أو `'late'` مع `teacherLateMinutes` بحسب مهلة السماح،
   ويعيّن `heldAt`. يؤثر مباشرة على الأجر (§4.11).
4. **الإغلاق التلقائي**: `ClassAttendanceService.closeDueSessions(DateTime now)` على غرار `AttendanceService.closeDueSessions` (≈السطر 469): للحصص التي انتهت ولم تُغلق،
   كل تلميذ في الـroster بلا سجل ← `absent` بـ`method='auto'`، ثم `closedAt`، وتُستدعى من `packages/ui/lib/src/shell/session_closer.dart` (الذي يستدعي حالياً
   إغلاق الأفواج) بجانب الأفواج، حين `privateClasses` مفعّلة. بعد الإغلاق تُوضع رسائل الغياب (§4.14).
5. تصحيح الحضور بعد الإغلاق (من الإدارة أو الأستاذ) ← إلغاء رسالة الغياب المؤجلة إن لم تُرسل (نفس منطق `cancelPendingAbsence` لمفتاح الحدث الجديد).
6. شاشة `ClassAttendanceScreen` يدوية **بالإضافة** إلى الماسح (تصحيح، أو حصة بلا بطاقة).
7. بطاقات QR وطباعتها لا تتغير (الرمز لتلميذ لا لفوج).
8. اختبارات: مسح داخل الهامش، قبله بأكثر من الهامش ← «لا حصة»، متأخر، مكرر، تلميذ بحصتي قسم متتاليتين (يُسجَّل الجارية)، تقاطع مع فوج دعم، مسح أستاذ، إغلاق تلقائي
   يغيّب غير الممسوحين ولا يمس الممسوحين.

### 4.14 رسائل SMS للأقسام
> **تصحيح:** رسائل SMS هي أفضل ما في التطبيق وتنطبق على كل التلاميذ وكل الحصص. تعمل بمنظومة `SmsEventService` + `packages/sms` القائمة (طابور محلي، جهاز مرسل واحد،
> ساعات هدوء، منع تكرار بـ`eventKey`، إيقاف الأنواع بـ`SmsKindPolicy`).

أحداث تُضاف إلى `SmsEventService` (كلها تمر عبر `_enqueueTemplate` فتحترم الإيقاف والهدوء والتكرار):
| الحدث | الدالة | `eventKey` | القالب | متى |
|-------|--------|-----------|--------|------|
| غياب تلميذ عن حصة قسم | `classAbsent(sessionId, studentIds)` | `class_absent:{sessionId}:{studentId}` | يُعاد استعمال `attendanceAbsent` (`{subject}`=المادة) | بعد نهاية الحصة + 15 دقيقة (`absenceDelay`) كالأفواج؛ يُلغى إن صُحّح |
| تأخر تلميذ (اختياري، مفتاح تفعيل) | `classLate(...)` | `class_late:{sessionId}:{studentId}` | **جديد** `classLate` : «{school}: تأخر {name} عن حصة {subject} يوم {date} بـ {minutes} دقيقة.» | عند المسح المتأخر |
| وصل دفع رسوم القسم | `classPaymentReceipt(ClassFeePaymentRow)` | `class_payment:{paymentId}` | يُعاد استعمال `paymentReceipt` | فور الدفع |
| تذكير بالتأخر في الرسوم | `classFeeReminders()` | `class_fee_reminder:{feeId}:{yyyy-MM-dd}` | يُعاد استعمال `paymentReminder` | يدوياً من «المتأخرون» (زر «تذكير الكل/المحدد») + اختياري آلي أسبوعي (مفتاح `class_fee_auto_reminder`، افتراضي مطفأ) |
| إلغاء/نقل حصة ليوم | `classScheduleChange(sessionId)` | `class_schedule:{sessionId}:{revision}` | يُعاد استعمال `scheduleChange` | عند إلغاء حصة أو تعويضها (لكل أولياء القسم) |
| غياب الأستاذ وتأجيل الحصة (اختياري) | ضمن الحدث السابق | | | |
| ملاحظة أستاذ لولي | `teacherNote(noteId)` | `teacher_note:{noteId}` | **جديد** `teacherNote` : «{school}: ملاحظة من الأستاذ {teacher} عن {name}: {note}» | §4.16 |
| رسالة جماعية لأولياء قسم | يُوسَّع `broadcast` ليستهدف «قسماً» | | | شاشة الرسائل: اختيار القسم هدفاً (مثل اختيار فوج) |

- مفاتيح قوالب جديدة في `sms_templates.dart` (`SmsTemplateKeys`): `classLate`، `teacherNote` مع الافتراضيات أعلاه، وتظهر في شاشة قوالب الرسائل وإيقاف الأنواع تلقائياً
  (تحقق أنها تُستخرج من `SmsTemplateKeys.defaults`). الأنواع التي أُعيد استعمالها يسري إيقافها على الأفواج والأقسام معاً (قرار موثَّق).
- شاشة `sms_screen.dart`: اختيار هدف رسالة جماعية «قسم» و«المتأخرون في الأقسام».
- اختبارات `sms_event_service_test.dart`: غياب قسم يُؤجَّل ويُلغى بالتصحيح؛ لا تكرار؛ إيقاف النوع يمنع؛ مفتاح تفعيل «التأخر».

### 4.15 تطبيقا الأستاذ والتلميذ/الوليّ — يتغيران
> **تصحيح:** يتغيران وفق التغييرات السابقة (تسمية «الأفواج»، الإخفاء بالإعدادات، الأقسام).

**مشترك:** يقرأ التطبيقان `featureFlagsProvider` (جدول `settings` مقروء لكل مستخدم: `staff_rules('settings','settings','true')`) فيُظهران/يُخفيان الأفواج والأقسام.
أعد تسمية «الأفواج» إلى «أفواج الدعم» في نصوص التطبيقين حيث يظهر المعنى العام (أما تبويب الأستاذ «أفواجي» فيبقى «أفواجي» إن كانت الأقسام معطّلة، ويصير «أفواج الدعم»
عند تفعيل الأقسام ليتميّز عن «أقسامي»). حدّ التبويبات 5 كالإدارة: نفس قاعدة §4.7 (إن اجتمعتا يكون «أقسامي» مدخلاً داخل «الرئيسية» لا تبويباً).

**تطبيق الأستاذ (`apps/teacher`):**
- `home_screens.dart`: «حصص اليوم» تدمج حصص الأقسام (من `class_periods`/`class_sessions`) مع حصص الأفواج مرتبة بالوقت.
- شاشات جديدة `apps/teacher/lib/screens/classes_screens.dart`: `TeacherClassesScreen` (`/classes`: أقسامه)، `TeacherClassDetailsScreen` (`/classes/:id`: جدوله الأسبوعي في القسم وتلاميذه)،
  `TeacherClassRoster` (`/classes/:id/period/:periodId?date=`: تسجيل الحضور/الغياب/بعذر لتلاميذ حصته — **صلاحياته كصلاحيات `TeacherSessionRoster` القائمة**، وانظر
  RLS أدناه) مع زر «ملاحظة لولي الأمر» لكل تلميذ.
- «خلاصي» (`payout_screens.dart`): قسم «أقسامي» بالكشف الشهري والدفعات (قراءة فقط، وفق `ClassPayoutService.statement/account` والـRLS).
- طلباته (`requests`): طلب تغيير/إلغاء حصة قسم يحتاج موافقة الإدارة — **خارج هذه النسخة** (اقتراح §4.18)؛ لكن «غياب الأستاذ مسبقاً» يُسجَّل بإبلاغ الإدارة عبر الدردشة القائمة.
- الدردشة والملفات والعلامات (`grades`) للأفواج فقط حالياً (§4.18 للأقسام).

**تطبيق التلميذ/الوليّ (`apps/student`):**
- `schedule_screen.dart`: الجدول الأسبوعي للقسم (الأحد→الخميس) بالمادة والأستاذ والوقت لمن هو في قسم؛ ويبقى جدول الأفواج لمن هو فيها (قد يجمع الاثنين).
- `attendance_screen.dart`: سجل حضور القسم (حاضر/غائب/بعذر/تأخر بالدقائق) وعدد الغيابات.
- `payments_screen.dart`: فترات رسوم القسم، المدفوع والباقي، **شارة «متأخر»** والوصولات (عرض فقط)، وحقوق التسجيل.
- `home_screen.dart`: «حصصه اليوم» تشمل القسم، وبطاقة تنبيه إن كان متأخراً في الرسوم.
- قسم جديد «ملاحظات الأساتذة» (من `student_notes`، §4.16) في الرئيسية/الحساب مع عداد غير المقروء.
- لكل ما سبق **عند وجود أكثر من ابن** يتبع الاختيار الحالي للتلميذ (`guardian_students`).

**الخادم (RLS، في `0021`) — يجب أن يُكتب بالتفصيل:**
- دوال مساعدة (security definer، نمط `app.teaches_group`/`app.parent_in_group`):
  `app.teaches_class(cid)` = الدور أستاذ وله سطر في `class_periods` غير محذوف للقسم؛
  `app.parent_in_class(cid)` = الدور وليّ ولأحد أبنائه (`app.account_has_student`) سطر نشط في `class_students` للقسم؛
  `app.class_of_session(sid)` لاستخراج القسم من حصة.
- القواعد (بدل `staff_rules('…','classes')` المجردة ننادي `staff_rules` بوسيطات extra):
  | الجدول | select للأستاذ/الوليّ | insert/update للأستاذ |
  |--------|-----------------------|------------------------|
  | `school_classes` | `teaches_class(id)` أو `parent_in_class(id)` | لا |
  | `class_periods` | `teaches_class(class_id)` أو `parent_in_class(class_id)` | لا |
  | `class_students` | `teaches_class(class_id)` أو `parent_of(student_id)` | لا |
  | `class_sessions` | `teaches_class(class_id)` أو `parent_in_class(class_id)` | insert/update إذا `teaches_class(class_id)` (مع حارس يمنع تغيير `date/start/end/periodId` كما يحرس جدول `sessions` في أسفل `0002_rls.sql`) |
  | `class_attendance` | `teaches_class(app.class_of_session(session_id))` أو `parent_of(student_id)` | insert/update إذا `teaches_class(class_of_session(session_id))` |
  | `class_fee_periods`، `class_fee_payments` | `parent_of(student_id)` فقط | لا (مال) |
  | `teacher_pay_rules` | الأستاذ يقرأ قواعده: `teacher_id = app.entity_id()` | لا |
  | `class_teacher_payments` | الأستاذ يقرأ دفعاته: `teacher_id = app.entity_id()` | لا |
  | `student_notes` | الأستاذ: ما كتبه؛ الوليّ: `parent_of(student_id)` | الأستاذ insert/update (حذف ناعم) لملاحظاته إذا يدرّس التلميذ (§4.16) |
- **الأعمدة المالية** (أجر الأستاذ، رسوم التلميذ) لا تصل إلى غير أصحابها — راجع كيف حُجب `teachers` عن الوليّ بعرض `teacher_cards` وطبّق نفس الأسلوب إن لزم عرض أسماء الأساتذة للوليّ
  (يُعاد استعمال `teacher_cards` كما هو).
- `SyncProfile.forRole`: للأستاذ والوليّ الجداول الجديدة تُسحب بأسمائها (لا عروض)، والدفع (push) مسموح فقط للأستاذ في `class_sessions`, `class_attendance`, `student_notes`
  (تعطيل `push` لبقية الجداول لهذين الدورين كما هو مفعّل لـ`teachers`/`groups` للوليّ في الشيفرة: `SyncTable(..., push: false)`).
- اختبارات SQL في `supabase/tests`: أستاذ يرى أقسامه فقط، لا يرى رسوماً، لا يكتب حضور قسم لا يدرّسه؛ وليّ يرى ابنه فقط؛ أستاذ لا يغيّر تاريخ حصة.

### 4.16 ملاحظات الأستاذ لولي الأمر (بلا موافقة الإدارة)
- جدول **`StudentNotes`** (`student_notes`): `studentId`، `teacherId`، `groupId` nullable، `classId` nullable، `kind` text (`study`/`behavior`/`praise`/`homework`/`other`)،
  `body` text (≤ 500 حرفاً)، `readAt` int nullable (قراءة الوليّ)، `hiddenAt` int nullable (إخفاء إداري). فهارس `(studentId, createdAt)`, `(teacherId)`. حذف ناعم.
- **لا موافقة**: الأستاذ يُدرج فيصل فوراً إلى الوليّ؛ الإدارة **تراقب بعد الإرسال** (شاشة `/notes` في «المزيد»: كل الملاحظات مع الأستاذ والتلميذ والتاريخ، زر «إخفاء» يضع `hiddenAt` ويُحذف أثره من
  تطبيق الوليّ، وسجل العمليات يحفظ كل إدراج). صلاحية الشاشة `students.view`، والإخفاء `students.edit`.
- القيد: الأستاذ لا يكتب إلا عن تلميذ **يدرّسه** (تلميذ في فوج له `app.teaches_group` أو قسم `app.teaches_class`) — يُفرض بـRLS لا بالواجهة وحدها.
- **وصول الوليّ**: (أ) صف في `student_notes` يظهر في تطبيق الوليّ؛ (ب) **إشعار داخل التطبيق** `notifications(kind='teacher_note')` — يُنشأ بـ**زناد على الخادم** عند الإدراج
  (دالة security definer تجد حساب الوليّ/الأولياء `user_accounts` وتدرج الإشعار)، لأن الأستاذ لا يملك إدراج إشعار لغيره؛ راجع كيف تُنشأ إشعارات الوليّ الحالية
  (`grep -rn "Notifications\|notifications" packages/core/lib/src/domain`) وطابق الصيغة؛ (ج) **SMS** عبر `SmsEventService.teacherNote(noteId)`: **مراقب على جهاز الإدارة المرسل**
  (`StudentNoteSmsWatcher` ضمن `SmsAutoSenderLifecycle` في `packages/sms`) يفحص كل دقيقة الملاحظات الجديدة (آخر 48 ساعة، غير المخفية) ويضعها في الطابور؛ يمنع التكرار `eventKey='teacher_note:{id}'`.
  نوع SMS يظهر في «إيقاف الأنواع» (افتراضي **مفعّل**). لا تأكيد من الإدارة في أي خطوة.
- **واجهة الأستاذ**: زر «ملاحظة لولي الأمر» في صف التلميذ (قائمة الفوج وقائمة القسم) ← نافذة: النوع + النص + إرسال؛ وسجل «ملاحظاتي لهذا التلميذ». تحديد معدل:
  25 ملاحظة/أستاذ/يوم (فحص في الواجهة + زناد خادم يرفض الزيادة) ضد الإساءة.
- **واجهة الوليّ**: قائمة بتاريخها واسم الأستاذ، عداد غير المقروء، تعليم «مقروء» (`readAt`) عند الفتح، وزر «مراسلة الأستاذ» يفتح الدردشة القائمة.
- اختبارات: أستاذ يدرج لتلميذه ينجح، لغير تلميذه يُرفض (SQL)، الوليّ يرى ملاحظات ابنه فقط، الإخفاء يخفيها، SMS يوضع مرة واحدة، تجاوز الحد اليومي يُرفض.

### 4.17 مراحل التنفيذ المقترحة للبند 4 (كل مرحلة commit مستقل، والتحليل والاختبارات نظيفة قبل التالية)
| المرحلة | المحتوى |
|---------|---------|
| 4أ | §4.1 الإعدادات + `FeatureFlags` + §4.4 صلاحية `classes` + إعادة التسمية §4.7(3) + إخفاء التبويبات حسب الإعدادات + شاشة الإعدادات §4.8 (بدون جداول جديدة) |
| 4ب | §4.2 الجداول والأعمدة الإضافية كلها (تشمل §4.11.2 و§4.13 `lateMinutes` و§4.16) + Drift v14 + `build_runner` + `sync_profile` + `0021` + توليد `0001` + اختبارات السكيما |
| 4ج | خدمات: `ClassService`, `ClassTimetableService` (+ تعديل `ScheduleService`), `ClassRosterService`, `ClassAttendanceService` + اختباراتها |
| 4د | واجهة الإدارة §4.6: الأقسام، البرنامج، الحضور اليدوي، التلاميذ |
| 4هـ | الرسوم §4.12 (`ClassFeeService` + مولّد الفترات + حقوق التسجيل + المتأخرون + الوصل) + واجهتها |
| 4و | الحضور بالماسح والإغلاق التلقائي §4.13 |
| 4ز | SMS §4.14 |
| 4ح | خلاص أساتذة الأقسام §4.11 (القواعد، الحساب، الدفع، الواجهة، التقرير المالي) |
| 4ط | ملاحظات الأولياء §4.16 + RLS الأستاذ والوليّ §4.15 (الخادم) |
| 4ي | تطبيقا الأستاذ والتلميذ §4.15 (الواجهات) + سؤال الأول مرة §4.8(2) |
| 4ك | وثائق §4.10 + قائمة الفحص الميداني |
ملاحظة: مرحلة 4ب تُنشر كاملة (حتى الجداول التي لا تستعملها المراحل الأولى) كي لا تحتاج الإصدارات اللاحقة إلى ترحيل جديد؛ ويُطبَّق `0021` مرة واحدة.

### 4.18 اقتراحات لخصائص إضافية (غير مُلزِمة؛ لا تُنفَّذ إلا بطلب صريح من صاحب المشروع)
> ملاحظة: بحثتُ على الويب عن ممارسات المدارس الخاصة (الأجور والرسوم) فلم أجد مصادر حديثة كافية؛ ما يلي مبني على الممارسة الشائعة في المدارس الخاصة ومنظومات إدارتها،
> وأبرز ما وجدته أن المدارس الجزائرية الخاصة تأخذ حقوق تسجيل سنوية وتسبيقاً على السنة، وتأجر الأستاذ غالباً بالساعة (مصدر صحفي قديم). تحقق من أعراف زبائنك الفعليين.

**مالية:**
1. خصم الإخوة التلقائي (نسبة على الابن الثاني فما فوق) وإعفاء الأيتام/الحالات الاجتماعية بتوصية.
2. جدولة أقساط متعددة للسنة (مثلاً 3 أقساط) مع تنبيه قبل الاستحقاق بـ3 أيام.
3. غرامة تأخير اختيارية (نسبة أو مبلغ ثابت بعد X يوم).
4. خدمات إضافية بسعر: النقل (موجود)، المطعم، الكتب والأدوات، التأمين المدرسي، الأنشطة والرحلات — «بنود رسوم» قابلة للإضافة على فترة الرسوم.
5. إيصال مجمّع سنوي وبيان حساب لكل تلميذ، وشهادة «دفع كامل» لمن أنهى سداده.
6. سلف الأساتذة وخصمها آلياً من الخلاص، وبيان رواتب شهري قابل للطباعة لكل الأساتذة معاً، وتصدير Excel للمحاسب.
7. ميزانية الأقسام: إيراد القسم ناقص أجور أساتذته = ربحية القسم (لوحة).
8. إقفال شهري مالي يمنع تعديل شهر مضى دون صلاحية.

**أكاديمية:**
9. دفتر النقاط والفروض والامتحانات للأقسام (الجدول `grades` موجود للأفواج) + كشف نقط فصلي وحساب المعدل بمعاملات المواد + طباعة الكشف PDF.
10. بيان الغياب والتأخر الفصلي، وإنذار عند تجاوز نسبة غياب (3 غيابات متتالية ← رسالة تلقائية للولي).
11. جدول الامتحانات والعطل الرسمية (إغلاق أيام تُستثنى من حساب الحضور والأجور) — **مهم**: العطل الرسمية والأعياد تلغي الحصص دفعة واحدة.
12. واجبات منزلية يضيفها الأستاذ فيراها الولي، وملفات الدروس (المعمول به للأفواج `group_files`).
13. توزيع الأقسام على قاعات وفحص السعة (`Rooms.capacity`).
14. حصة تعويضية مجدولة لغياب الأستاذ مع إشعار الأولياء.

**تواصل:**
15. نشرة/إعلانات المدرسة لكل الأولياء أو لقسم (تطبيق + SMS) مع تأكيد القراءة.
16. اجتماع أولياء: موعد وتأكيد حضور.
17. استبيان رضا الأولياء ربع سنوي.
18. ملاحظات الأستاذ (§4.16) + ردّ الوليّ المحدود.

**إدارية:**
19. استمارة التسجيل الإلكترونية للأولياء (موجودة جزئياً بـ`join_requests`) + مرفقات (شهادة ميلاد، صورة، شهادة طبية).
20. إخراج التلميذ بوقت محدد وتفويض من يستلمه (أمان) مع مسح QR للمستلم.
21. شهادات مدرسية PDF (شهادة تمدرس) بتوقيع وختم من الإعدادات.
22. سجل صحي مبسط (حساسية، أدوية) يظهر للإدارة فقط.
23. تقارير: نسبة الحضور لكل قسم/مادة/أستاذ، الأكثر غياباً، الأكثر تأخراً في الدفع، ربحية الأقسام.
24. تقويم العام الدراسي (فصول موجودة في الإعدادات) واستعمالها في توليد الرسوم والعطل.
25. ترقية سنة: نقل تلاميذ الأقسام إلى المستوى التالي بأقسام جديدة بنقرة (يتعارض مع قرار «سنة جديدة لا تمس الأقسام» ← يُنفَّذ كخطوة منفصلة).

## 5. حالات حدّية يجب أن تغطيها الاختبارات أو التحقق اليدوي

1. مدرسة قائمة تحدّث التطبيق: لا مفاتيح ← أفواج الدعم فقط، لا حوار، لا تبويب «الأقسام»، لا ظهور لزر الأقسام.
2. تعطيل «أفواج الدعم» ثم إعادة تفعيلها: البيانات سليمة (إخفاء فقط).
3. أجهزة متعددة تفتح حصة القسم نفسها في اليوم نفسه: صف `class_sessions` واحد بفضل المعرّف الحتمي؛ سجلات الحضور تُدمج بـ«آخر
   تعديل يفوز».
4. خادم لم يطبَّق عليه 0021: الدفع (push) لجداول الأقسام يفشل ويُعاد لاحقاً دون كسر بقية المزامنة (هي في آخر `_order`). تأكد من
   سلوك `SyncCoordinator` عند فشل جدول واحد (اقرأ التعليق في `sync_profile.dart` أعلى القائمة المتأخرة) وأضف اختباراً إن لزم.
5. حذف تلميذ له سجلات قسم: يبقى السجل (حذف ناعم) ويُعرض «تلميذ محذوف» بدل الانهيار في الواجهات الجديدة.
6. تغيير أستاذ/مادة حصة في البرنامج لا يغيّر `class_sessions` القديمة (نسخة وقت الحدوث).
7. المنطقة الزمنية/اللغة: التواريخ `YYYY-MM-DD` عبر `DateKey`، الأرقام الغربية كباقي التطبيق.

---

## 6. الإصدار والتسليم (آخر خطوة)

1. `flutter analyze` + `flutter test` في `packages/core`, `packages/ui`, `apps/admin` (+ `apps/teacher`, `apps/student` لأن
   `school_core` تغيّر)، و`PYTHONIOENCODING=utf-8 python -m unittest preflight_test directory_developer_test directory_setup_test`
   داخل `tool/`.
2. حدّث `RELEASE_VERSION` إلى `preview-36` (انظر الملف في الجذر)، commit، `git push upstream HEAD:ccr-c8bf7c2f-275xsh`.
3. راقب workflow `build` (إعادة الفاشل بـ `gh run rerun <id> --failed` عند فشل متقطع)، ثم:
   `GITHUB_REPOSITORY=lhossohmida-lang/sssss GITHUB_TOKEN=$(gh auth token) python -I tool/release_check.py preview-36`.
4. شغّل workflow `supabase-deploy` (يطبّق 0021 على المدارس). المفتاح/الرمز **لا يُطبع** أبداً.
5. commit تسجيل الإصدار في `HANDOFF.md`/`PROGRESS.md` بـ `[skip ci]` إلى الفرع و`main` في دفعة واحدة.
6. أبلغ المستخدم بالعربية (يقرأ عبر Remote Control فاجعل الرد الختامي كاملاً): ما تغيّر، وما لم يُتحقق منه على أجهزة حقيقية
   (المستخدم ليس لديه هواتف — الحاسوب والمحاكي فقط؛ انظر `OPERATIONS.md` §11).

---

## 7. افتراضات وغموض معلن (للمراجعة مع صاحب المشروع)

| # | الافتراض | البديل لو أراده |
|---|----------|-----------------|
| 1 | «تأكيد الدفع» = زر/حوار في بطاقة الفوج يستدعي `payTeacher` ويفتح الوصل (لا شيء جديد في الخادم) | دفع مباشر من ورقة الحضور نفسها |
| 2 | «PDF كصور» = ورقة الفوج PDF (متجهية) تستبدل نسختها اليومية على Drive | تحويل الصفحات إلى صور مدمجة؛ أو أرشيف بتاريخ كل يوم |
| 3 | حذف الماسح من الرئيسية يشمل «ماسح الهاتف» أيضاً | إبقاء ماسح الهاتف |
| 4 | «السنة الدراسية» = المستوى (Levels) | جدول سنوات (2026/2027) فوق المستويات |
| 5 | العطلة ثابتة (الجمعة/السبت) | إعداد قابل للتعديل |
| 6 | رسوم القسم: فترة (من–إلى) بمبلغ، دفع جزئي، مهلة تأخر 7 أيام | تأخر من أول يوم؛ أو دفع على أقساط مجدولة |
| 7 | (مُصحَّح) للأقسام خلاص أساتذة بكل النماذج §4.11، حقوق تسجيل §4.12، ماسح QR §4.13، SMS §4.14، تطبيقا الأستاذ والتلميذ §4.15، ملاحظات §4.16 | — |
| 10 | الحصة تُحسب «منعقدة» إذا سُجّل فيها حضور أو اعتُمدت يدوياً؛ الأستاذ الغائب بلا إذن لا يُدفع له عنها | احتساب كل الحصص المبرمجة |
| 11 | تلميذ في فوج وقسم يدفع حقوق التسجيل مرة واحدة للفترة | حقوق لكل منهما |
| 12 | إعادة استعمال قوالب SMS القائمة (غياب/وصل/تذكير/تغيير موعد) للأقسام، وإيقافها يسري على النوعين | قوالب منفصلة للأقسام |
| 13 | ملاحظة الأستاذ تصل فوراً دون موافقة، والإدارة تراقب وتُخفي بعد الإرسال؛ SMS تُنشأ من جهاز الإدارة المرسل | SMS من جهاز الأستاذ (غير ممكن: لا شريحة) |
| 14 | أجر الأفواج القائم لا يتغير؛ كشف الأقسام منفصل عنه | توحيد الاثنين |
| 8 | الحوار الأول يظهر لأي مدرسة جديدة بلا أفواج (تجربة أو مدفوعة) | للتجربة فقط |
| 9 | عند تفعيل الميزتين معاً يبقى تبويب «أفواج الدعم» وتنتقل «الأقسام» إلى المزيد (حدّ 5 تبويبات) | تبويب «الأقسام» وأفواج الدعم في المزيد |

---

## 8. انحرافات (يملؤها المنفّذ)

_(اكتب هنا كل ما خالفتَ فيه الخطة ولماذا.)_

**جلسة 2026-12-11 (الفرع `claude/project-thread-rrbvfb`، طلب دمج للمراجعة، لم يُدمج ولم يُصدَر):**
- الدفع إلى الفرع الذي عيّنته الجلسة ومن `origin`، لا `upstream HEAD:ccr-c8bf7c2f-275xsh`، وبطلب دمج إلى `main` للمراجعة.
- البند 5: انظر §0.1؛ قاعدة المدرسة المحلية **لا تُحذف** مع التحديث، بقرار صاحب المشروع (2026-12-11، §0.1.3).
- البند 1: `TeacherPayForm` يأخذ `onPaid(TeacherPaymentRow)` بدل `VoidCallback`، والمضيف (النافذة أو الورقة السفلية) يغلق ثم يعاين
  الوصل من سياق الصفحة. بطاقة مال الفوج تقرأ حساب الأستاذ مع بقية مالها عند كل شبكة جديدة (`payoutService.teacherAccount`)
  لا من `teacherAccountProvider`، لأن مراقبة المزوّد من البطاقة تبقيه حياً فتعرض نافذة «دفع الأستاذ» رصيداً قديماً بعد
  تسجيل حضور. البطاقة لا تعرض سطري الأستاذ ولا زره لمن لا يملك صلاحية الدفع (النص التوضيحي في النموذج داخل النافذة).
  لم يُكتب اختبار لمستخدم بلا صلاحية `payouts.add` (يلزمه حساب عامل بصلاحيات أفواج وتلاميذ في الاختبار).
- البند 2: الجمع في `GroupSheetCollector` (خدمات لا `Ref`) بدل `collectGroupSheetData(Ref, …)`. البصمة sha256 لمحتوى
  الورقة كله عدا تاريخ الطباعة، لا «أقصى `updated_at`»، لأن الورقة تحمل تاريخ طباعتها فلا تتطابق بايتاتها بين بناءين؛
  فجهازان قد يرفعان الورقة نفسها مرتين (بالمسار نفسه فيُستبدل الملف، بلا ضرر). `cleanupUploadedSheetFiles` يُبقي لكل مسار
  أحدث صف فقط (مرفوعاً أو منتظراً) ويحذف ملف ما رُفع، فلا تتراكم الصفوف على جهاز لا يرفع. التشغيل التلقائي لتطبيق بقاعدة على
  القرص فقط (مثل النسخة اليومية). أُضيف `crypto` إلى `apps/admin/pubspec.yaml` (موجود في القفل من `school_core`).
  اختبار `drive_sheets_test.dart` بلا واجهة لأن منطقة اختبار الواجهة الوهمية لا تُكمل الكتابة على القرص.
  وأصلح `isExpanded` قائمة «المجلد» في شاشة Drive (كانت تفيض حين تُعطَّل أثناء عملية).
- البند 4 لم يُبدأ (الأكبر؛ يلزمه ترحيل Drift v14 وSupabase `0021`).

**جلسة 2026-12-12 (الفرع `claude/project-thread-nupsks`، طلب دمج للمراجعة، لم يُدمج ولم يُصدَر، ولم يُرحَّل خادم):**
- **ما بُني من البند 4:** الجداول العشرة (Drift v14 وترحيل الخادم `0021` معاً، بما فيها جداول §4.11 و§4.16 كي لا يلزم ترحيل ثانٍ)،
  المفاتيح والإعدادات (§4.1، §4.8)، الصلاحية `classes` وتسمية «أفواج الدعم» (§4.4)، الخدمات (§4.5)، شاشات الإدارة (§4.6)،
  التنقل والإخفاء (§4.7)، سؤال نوع المدرسة في الرئيسية، فقرة المساعد (§4.10).
- **أُكمل بعدها في الفرع نفسه (طلب الدمج 4):** الرسوم وحقوق التسجيل والتخفيض والمولّد والوصل (§4.12)، الماسح والإغلاق التلقائي
  (§4.13)، رسائل SMS (§4.14)، أجر أساتذة الأقسام (§4.11)، ملاحظات الأولياء وصلاحيات الخادم (§4.16، §4.15)، تطبيقا الأستاذ والوليّ
  (§4.15)، سؤال أول مرة (§4.8(2))، والوثائق والدروس وقائمة الفحص (§4.10). قرارات كل مرحلة في `DECISIONS.md`.
- **ما لم يُبنَ:** أرشفة القسم (العمود `archived_at` موجود ويُحترم في الاستعلامات، ولا زر له؛ الحذف الناعم يكفي الآن)، واقتراحات
  §4.18 كلها (غير مطلوبة).
- **تطبيقا الأستاذ والوليّ (§4.15):** الاستعلامات في `ClassViewQueries` (core) لا في كل تطبيق. الأستاذ يسجّل حضور حصصه هو
  فقط، والبديل يرى حصة الاستخلاف في الرئيسية ولا يفتحها. «طلباتي» تُخفى بلا أفواج لأن الطلبات للأفواج وحدها. الوليّ يرى
  القسم والأفواج بشريحتين في «الحضور» و«المدفوعات» حين يكون للابن الاثنان، والملاحظات صفحة `/notes` من بطاقة في الرئيسية
  (لا تبويب، لحدّ الخمسة).
- **سؤال أول مرة (§4.8(2)):** بقي بطاقة في الرئيسية لا `SchoolKindDialog` (الحوار المانع يحجب التطبيق قبل الاختيار ويكسر
  اختبارات كثيرة تبدأ بقاعدة فارغة)، بأزرار ثلاثة بدل مربعي اختيار. المدرسة القائمة (أفواج أو أقسام) يُكتب `featuresChosen=true`
  لها بصمت دون تغيير المفتاحين.
- **الخدمات:** `ClassTimetableService` و`ClassRosterService` دُمجتا في `ClassService` (البرنامج والتلاميذ معاً) لأنهما تتقاسمان
  التحقق نفسه. التعارض يمر عبر `ScheduleService` (`classPeriodConflicts`، ونوع `classSelf`)، والعكس مطبَّق في `slotConflicts`
  و`freeRooms` و`dateOccupancy`. «الكل حاضر/غائب» صار «الباقون حاضرون» (`markRest`) لأن الكتابة فوق ما سُجِّل يدوياً تُضيّعه.
- **الواجهة:** ملف واحد `apps/admin/lib/screens/classes_screens.dart` بدل مجلد. البرنامج قائمة أيام عمودية في كل الشاشات
  (لا أعمدة في العريضة). إضافة القسم نافذة (`ClayDialog`) لا ورقة سفلية. حساب التلميذ يعرض الرسوم والدفع والإخراج؛ قائمة
  آخر الغيابات بتواريخها لم تُضف (العدد يظهر في الصف).
- **التنقل:** حقل `AppTab.onlyWhenOff` (تبويب «الأقسام» حين تُعطَّل الأفواج)، و`MoreEntry.isTab` لمدخل «أقسام المدرسة» في
  «المزيد» حين تُفعَّل الميزتان. بطاقة «متأخرو الأقسام» في الرئيسية صارت زراً في شريط شاشة الأقسام بعدد المتأخرين.
- **سؤال التجربة:** بطاقة في الرئيسية (لا حوار) لمن يملك تعديل الإعدادات حين لا جواب ولا أفواج ولا أقسام؛ المدرسة القائمة
  التي لها أفواج لا تراه أبداً.

