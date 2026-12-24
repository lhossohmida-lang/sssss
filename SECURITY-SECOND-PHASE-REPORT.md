# تقرير المرحلة الثانية: 12 طلباً

- **التاريخ:** 2026-12-24. يكمل `SECURITY_AUDIT_REPORT.md`.
- **ملخص عام:** الثغرات بوصفها والمخاطر الباقية في نسخة خاصة عند صاحب المشروع، لأن المستودع عام.
- **الحالة:** مطبّق على كل الخوادم بعد نسخة احتياطية، والموقع والإصدار preview-46 منشوران.

| # | الطلب | الحالة قبل | ما تغيّر |
| --- | --- | --- | --- |
| 1 | الجلسات | جزئي | مصدر واحد للجلسة: شاشة الدخول |
| 2 | HTTPS | جزئي | HSTS عاماً كاملاً |
| 3 | استعلامات القاعدة | صحيح إلا واحداً | القيم وسائط دائماً (`tool/sql_text_test.py`) |
| 4 | كوكيز الجلسة | لا ينطبق | لا كوكيز في المشروع |
| 5 | CSRF | لا ينطبق | الرمز في رأس الطلب لا يرسله المتصفح وحده؛ وقائمة مواقع للدوال |
| 6 | استعادة كلمة السر | جزئي | 24 ساعة، وبصمة أقوى |
| 7 | رفع الملفات | جزئي | فحص بصمة المحتوى (`file_signature.dart`)، وحد يومي |
| 8 | الأسعار والدفع | جزئي | لا دفع إلكتروني؛ مجال المبالغ في الخادم |
| 9 | السجل والتنبيه | غائب | `app.security_events` وتنبيه بالإشعارات القائمة |
| 10 | إعدادات الإنتاج | صحيح | `.env.example` |
| 11 | تدوير المفاتيح | لا حاجة | لا مفتاح مكشوف؛ لم يُبدَّل شيء |
| 12 | تجارب الأمان | صحيح | `015` و`016` للمدرسة، و`012` و`013` للدليل، و`limits_test.ts` |

## الملفات

72 ملف. الجديد معلّم بـ (جديد)، والباقي تبدّل فيه جزء.

**التطبيق (كود)**

- `packages/core/lib/school_core.dart`
- `packages/core/lib/src/app/app_runtime.dart`
- `packages/core/lib/src/app/school_reset.dart`
- `packages/core/lib/src/auth/password_hasher.dart`
- `packages/core/lib/src/auth/pbkdf2_sha256.dart` (جديد)
- `packages/core/lib/src/auth/supabase_auth_gateway.dart`
- `packages/core/lib/src/domain/file_signature.dart` (جديد)
- `packages/core/lib/src/domain/group_file_service.dart`
- `packages/core/lib/src/i18n/fr_strings.dart`
- `packages/ui/lib/src/shell/chat_screens.dart`

**التطبيق (اختبارات)**

- `apps/teacher/test/files_test.dart`
- `packages/core/test/app/link_session_test.dart` (جديد)
- `packages/core/test/app/school_reset_test.dart`
- `packages/core/test/auth/pbkdf2_sha256_test.dart` (جديد)
- `packages/core/test/auth/supabase_auth_gateway_mapping_test.dart`
- `packages/core/test/domain/file_signature_test.dart` (جديد)
- `packages/core/test/domain/group_file_service_test.dart`

**الموقع**

- `web_site/_headers`

**خادم المدرسة: القاعدة**

- `supabase/migrations/0027_security_limits.sql` (جديد)
- `supabase/tests/013_security.sql`
- `supabase/tests/015_security_limits.sql` (جديد)
- `supabase/tests/016_injection.sql` (جديد)

**خادم المدرسة: الدوال**

- `supabase/functions/_shared/accounts.ts`
- `supabase/functions/_shared/limits.ts` (جديد)
- `supabase/functions/_shared/limits_test.ts` (جديد)
- `supabase/functions/assistant/index.ts`
- `supabase/functions/change-login/index.ts`
- `supabase/functions/notify-developer/index.ts`
- `supabase/functions/notify-developer/index_test.ts`
- `supabase/functions/provision-account/index.ts`
- `supabase/functions/read-attendance-sheet/index.ts`
- `supabase/functions/reset-account-password/index.ts`
- `supabase/functions/reset-school/index.ts`
- `supabase/FUNCTIONS`

**الدليل**

- `directory/supabase/migrations/0013_security_limits.sql` (جديد)
- `directory/supabase/tests/011_security.sql`
- `directory/supabase/tests/012_security_limits.sql` (جديد)
- `directory/supabase/tests/013_injection.sql` (جديد)

**مسارات النشر**

- `.github/workflows/build.yml`
- `.github/workflows/check.yml`
- `.github/workflows/directory-deploy.yml`
- `.github/workflows/directory-staff-sync.yml`
- `.github/workflows/functions-deploy.yml` (جديد)
- `.github/workflows/ios.yml`
- `.github/workflows/keepalive.yml`
- `.github/workflows/perf.yml`
- `.github/workflows/preflight.yml`
- `.github/workflows/release-smoke.yml`
- `.github/workflows/school-license.yml`
- `.github/workflows/server-test.yml`
- `.github/workflows/sheet-logs.yml`
- `.github/workflows/supabase-deploy.yml`
- `.github/workflows/supabase-diagnose.yml`
- `.github/workflows/supabase-migrate-db.yml`
- `.github/workflows/web.yml`
- `.github/workflows/windows-installer.yml`

**أدوات الفحص**

- `tool/apk_signer_check.py` (جديد)
- `tool/apk_signer_check_test.py` (جديد)
- `tool/env_example_test.py` (جديد)
- `tool/server_check.py`
- `tool/server_check_test.py`
- `tool/sql_text_test.py` (جديد)
- `tool/web_headers_test.py`
- `tool/web_smoke.py`
- `tool/web_sqlite.py` (جديد)
- `tool/web_sqlite_test.py` (جديد)
- `tool/workflow_rules_test.py`

**وثائق وإعدادات**

- `.env.example` (جديد)
- `OPERATIONS.md`
- `RELEASE_VERSION`
- `SECURITY_AUDIT_REPORT.md` (جديد)
- `SECURITY-SECOND-PHASE-REPORT.md` (جديد)

## الاختبارات

| المجموعة | قبل التعديل | بعد التعديل |
| --- | --- | --- |
| تطبيق الإدارة | 640 ناجح | 640 ناجح |
| تطبيق الأستاذ | 63 ناجح | 63 ناجح |
| تطبيق وليّ التلميذ | 54 ناجح | 54 ناجح |
| قلب التطبيق (الحسابات والمزامنة) | 1776 ناجح | 1786 ناجح |
| الشاشات المشتركة | 532 ناجح | 532 ناجح |
| المساعد، المحادثة، الرسائل | 149 ناجح | 149 ناجح |
| دوال الخادم | 148 ناجح | 157 ناجح |
| أدوات البناء والنشر | 362 ناجح | 385 ناجح |
| قاعدة المدرسة والدليل | ناجح كامل (27 ملف) | ناجح كامل (31 ملف) |
| فحص الكود وتنسيقو | بلا ملاحظة | بلا ملاحظة |
| فتح الموقع المبني في متصفح: الإدارة، الأستاذ، الوليّ | يفتحو | يفتحو، بالإنترنت وبلاه |

ما كاين حتى اختبار قديم فشل. 11 اختبار ما يمشيوش هنا، من قبل التعديل ومن بعد: يلزمهم خادم حقيقي ولا Windows ولا قياس سرعة طويل.

**على الخوادم الحية:** فحص العقد كله نجح على demo بحساب مؤقت، ورؤوس الموقع قُرئت من الموقع الحي.
**لم يُجرَّب:** وصول التنبيه إلى هاتف، والطباعة والكاميرا على جهاز.
التشغيل والتراجع في `OPERATIONS.md` §22.
