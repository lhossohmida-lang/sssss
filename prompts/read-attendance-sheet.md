# برومت: قراءة صورة ورقة الحضور بمفتاح Gemini

انسخ كل ما في الكتلة التالية وأعطه لـ Claude Code في مستودع التطبيق (فرع `main`).

````text
المهمة: اجعل «إدخال من صورة ورقة الحضور» يقرأ أوراق الحضور الورقية بسرعة ودقة، بمفتاح Gemini خاص بقراءة الأوراق وحدها (Google AI Studio، النموذج gemini-2.5-flash). المساعد الذكي يبقى على OpenRouter كما هو، لا تغيّر فيه شيئاً.

السياق
- الدالة: supabase/functions/read-attendance-sheet/index.ts (PROMPT وaskOnce وreadSheet وnormalizeSheet وmark وhandle)، وتستورد modelChain وcanTryNext وProviderError من supabase/functions/assistant/index.ts.
- النشر والأسرار: .github/workflows/directory-deploy.yml وtool/directory_developer.py (configure) وtool/preflight.py.
- التطبيق: packages/core/lib/src/app/sheet_reader.dart وpackages/core/lib/src/domain/sheet_import_service.dart وapps/admin/lib/screens/sheet_import_screen.dart.
- العَرَض: تظهر دائماً «لم تُقرأ الورقة. صوّرها مستقيمة…»، أي أن النموذج ردّ بما لا يُقرأ JSON (model_bad_response) أو بقائمة تلاميذ فارغة. السبب الأرجح: النموذج الحالي openrouter/free (نموذج مجاني عشوائي ضعيف في الخط اليدوي)، والبرومت الحالي عام لا يشرح ألوان الورقة ورموزها.

1) مفتاح Gemini لقراءة الأوراق وحدها
- سرّ جديد GEMINI_API_KEY، ومتغير اختياري GEMINI_MODEL: الافتراضي gemini-2.5-flash، ويقبل قائمة مفصولة بفواصل (مثل gemini-2.5-flash,gemini-2.5-flash-lite) فيُجرَّب التالي عند نفاد حصة الأول.
- directory-deploy.yml: مرّرهما إلى خطوة configure (GEMINI_API_KEY من secrets، وGEMINI_MODEL من vars أو secrets)، وأخفِ GEMINI_API_KEY من السجلات كما تُخفى الأسرار الأخرى.
- tool/directory_developer.py (configure): إن وُجد GEMINI_API_KEY فضعه مع GEMINI_MODEL في أسرار دالة read-attendance-sheet، واكتب ملاحظة «ضُبطت قراءة الأوراق بـ Gemini (اسم النموذج)». إن غاب فاحذفهما من أسرار الدالة فتعود القراءة إلى OpenRouter. يكفي GEMINI_API_KEY وحده لتهيئة القراءة ولو غاب LLM_API_KEY. لا تطبع أي سرّ.
- index.ts (handle): إن وُجد GEMINI_API_KEY فالعنوان https://generativelanguage.googleapis.com/v1beta/openai والمفتاح GEMINI_API_KEY والنماذج من GEMINI_MODEL. انتبه: modelChain تعيد openrouter/free إن أخذت قيمة فارغة، فمرّر gemini-2.5-flash عند غياب GEMINI_MODEL. وإلا فالمسار الحالي (LLM_API_KEY وLLM_BASE_URL وLLM_VISION_MODEL) دون تغيير.
- tool/preflight.py: بند اختياري GEMINI_API_KEY، وتحذير إن لم يبدأ بـ AIza.

2) الاستدعاء (askOnce)
- ضع البرومت الجديد (بين ===بداية البرومت=== و===نهاية البرومت=== أسفل هذا النص) في رسالة system كما هو، والصورة في رسالة user مع سطر واحد: «اقرأ هذه الورقة».
- في مسار Gemini: temperature 0 وmax_tokens 8000 وresponse_format {"type":"json_object"} وreasoning_effort "low"، ولا تُرسل حقولاً خاصة بـ OpenRouter (reasoning والترويسة X-Title). إن ردّ Google بـ 400 بسبب response_format أو reasoning_effort فأعد الطلب مرة واحدة دونهما.
- مهلة النموذج الواحد 45 ثانية بدل 90: مهلة التطبيق 150 ثانية، ولزمن الدالة حدّ في Supabase.
- ردّ 429 من Google: اقرأ نص الرد بدل إلغائه (body.cancel)، فإن ذكر حداً يومياً (PerDay أو per day) فارمِ ProviderError(429, "model_daily_quota", 429)، وإلا model_rate_limited كما الآن. كلاهما يسمح بتجربة النموذج التالي.
- سجّل في console.error سبب الفشل (empty_content أو bad_json أو no_students، أو رمز الخطأ وحالة Google مثل INVALID_ARGUMENT أو PERMISSION_DENIED) واسم النموذج، دون أي محتوى من الورقة أو الصورة.
- إن ظهر في الرد رقمان أو أكثر من أرقام المثال (0600000001 إلى 0600000005)، أو ثلاثة أسماء أو أكثر من أسمائه، فهو نسخ للمثال: اعتبره model_bad_response. (اسم واحد لا يكفي: قد يحمله تلميذ حقيقي.)

3) التطبيع (normalizeSheet وmark)
- حوّل الأرقام العربية ٠-٩ والفارسية ۰-۹ إلى 0-9 قبل قراءة التواريخ والهاتف والمبالغ. الآن \D يحذفها، فيضيع الهاتف ويسقط عمود التاريخ.
- mark: اقبل "✓" و"✔" و"√" و"v" و"present" حضوراً.
- حقلان جديدان لكل تلميذ: free_sessions (عدد صحيح من 0 إلى MAX_DATES) وpayment_date (نص "dd/mm" أو فارغ).

4) التطبيق
- sheet_reader.dart: الحقلان freeSessions وpaymentDate في SheetStudent (fromJson وcopyWith)، وفشل جديد dailyLimit لرمز model_daily_quota برسالة: «بلغت قراءة الأوراق حدّها لهذا اليوم. أعد المحاولة غداً أو أدخل التلاميذ يدوياً.»
- شاشة المراجعة: اعرض «حصص مجانية: N» و«تاريخ الدفع»، وخيار «مجاني» يُفعَّل تلقائياً إذا كان free_sessions أكبر من 0 وpaid_sessions يساوي 0. إن اجتمع أزرق وبرتقالي في سطر واحد فنبّه المراجِع.
- SheetImportService.apply: التلميذ «المجاني» يُضاف بـ discountType: DiscountType.exempt وbearer: DiscountBearer.school ودون دفع حصص.

5) الاختبارات والوثائق
- index_test.ts: اختيار مسار Gemini عند وجود GEMINI_API_KEY (العنوان والمفتاح والنموذج الافتراضي وغياب حقول OpenRouter)، وإعادة الطلب دون الحقول الاختيارية بعد 400، وmodel_daily_quota، والأرقام العربية، و"✔"، والحقلان الجديدان، ورفض نسخ المثال، وترتيب الرسائل (system ثم user).
- directory_developer_test.py واختبارات preflight: ضبط GEMINI_API_KEY وحذفه.
- اختبارات Dart: dailyLimit والتلميذ المجاني (sheet_import_service_test وsheet_import_screen_test).
- لا تُضف صورة ورقة حقيقية إلى المستودع: المستودع عام، والورقة فيها أسماء تلاميذ قاصرين وأرقام أوليائهم.
- OPERATIONS.md: إنشاء المفتاح (aistudio.google.com ثم Get API key)، ووضعه سرَّ مستودع (Repository secret) باسم GEMINI_API_KEY، وGEMINI_MODEL متغيرَ مستودع، ثم تشغيل directory-deploy. لا يوضعان في Environment مدرسة: دالة القراءة واحدة لكل المدارس في مشروع الدليل، وdirectory-deploy يعمل ببيئة المدرسة المختارة، فلو كان المفتاح في demo وحدها لحذفه تشغيلٌ لمدرسة أخرى. واذكر أن الحصة المجانية محدودة (نحو 20 قراءة يومياً لـ gemini-2.5-flash لكل المدارس معاً حسب قراءات 2026، والرقم الدقيق في AI Studio)، وأن Google تستعمل بيانات الحصة المجانية لتحسين منتجاتها، وأن تفعيل الفوترة على مشروع Google نفسه يرفع الحد ويمنع ذلك دون تغيير المفتاح. وسجّل القرار في DECISIONS.md.
- بعد الدمج: شغّل directory-deploy لنشر الدالة، وأصدر نسخة جديدة للتطبيق لأن كود Dart تغيّر.

6) القبول
- بعد وضع GEMINI_API_KEY وتشغيل directory-deploy: صورة الورقة الحقيقية (يصوّرها المالك على مدرسة demo) تُقرأ في أقل من 30 ثانية، وتطابق «الجدول المتوقع» في آخر هذا النص.
- اختياري إن بقيت الدقة ضعيفة: ورقة تجريبية بأسماء وأرقام وهمية تُصوَّر وتُرسل مع جوابها مثالاً مصوَّراً (user صورة ثم assistant JSON) قبل صورة الطلب. يزيد الوقت قليلاً.

===بداية البرومت===
أنت قارئ دقيق لصور أوراق حضور أفواج الدروس الخصوصية في الجزائر: جدول مطبوع تُملأ خاناته باليد وبأقلام التلوين. حوّل الورقة إلى كائن JSON واحد فقط.

شكل الورقة
- الرأس: الأستاذ، المادة، السعر، التوقيت، الفوج. تجاهل «ملاحظات».
- أعمدة الجدول من اليمين إلى اليسار عادةً: رقم السطر (مطبوع، تجاهله)، «الاسم واللقب»، «رقم الهاتف» (هاتف الوليّ)، «ح* الشهر» (تجاهله)، «ح* التسجيل»، «ح* النقل»، «تاريخ الدفع»، ثم عمود لكل حصة. قد يتغير الترتيب أو يغيب عمود أو تكون العناوين بالفرنسية (Nom et prénom، Téléphone، Inscription، Transport، Date de paiement): تعرّف على كل عمود من عنوانه لا من موضعه.
- رأس كل عمود حصة فيه تاريخها، مكتوباً غالباً بشكل عمودي أو مائل، بأرقام عربية (١٢٣) أو لاتينية (123) أو خليط. أقدم حصة في أقصى اليمين. قد تبقى في اليسار أعمدة بلا تاريخ: حصص قادمة.
- ألوان مطبوعة لا معنى لها: خلفية رأس الجدول (أزرق فاتح أو رمادي) وخلفية عمود الأسماء (وردي أو بنفسجي فاتح).

خانة الحصة: اقرأ فيها أمرين مستقلين، اللون والرمز.
اللون (تلوين بقلم فلوماستر فوق الخانة):
- أزرق أو سماوي = حصة مدفوعة. paid_sessions = عدد الخانات الزرقاء في السطر كله، بما فيها الأعمدة بلا تاريخ.
- برتقالي أو أصفر = حصة مجانية لا يُدفع أجرها. free_sessions = عددها.
- بلا تلوين = غير مدفوعة.
الرمز داخل الخانة (attendance):
- ✓ وأشكاله باليد (√ أو V أو علامة تشبه L أو ل أو C أو 2) = "present".
- غ (قد تُكتب بلا نقطة فتشبه ع أو ٤ أو ε) أو أي حرف أو رمز آخر = "absent".
- خط مائل يقسم الخانة (/ أو \، غالباً بالأحمر) = لم يكن التلميذ مسجلاً بعد = "none".
- خانة فارغة، ملوّنة أو لا = "none". النقطة الصغيرة أو أثر القلم العابر ليس رمزاً.

بقية الأعمدة
- registration_paid: true إذا كانت خانة «ح* التسجيل» ملوّنة (غالباً أخضر فوسفوري)، ولو كُتب فيها تاريخ. وإلا false.
- transport: true إذا كانت خانة «ح* النقل» ملوّنة. transport_amount: المبلغ إن كُتب رقم، وإلا null. علامة صغيرة دون تلوين لا تعني نقلاً.
- payment_date: تاريخ دفع حقوق الشهر من «تاريخ الدفع» بصيغة "dd/mm" («16 نوفمبر» = "16/11")، و"" إن لم يُكتب. إن كُتب تاريخان فخذ الأحدث.
- phone: أرقام لاتينية فقط (٠١٢٣٤٥٦٧٨٩ = 0123456789) بلا نقاط ولا فواصل ولا مسافات. غالباً 10 أرقام تبدأ بـ05 أو 06 أو 07. فارغ أو ممسوح = "".
- name: الاسم واللقب كما كُتبا بالعربية، دون ترجمة ولا حروف لاتينية. إن غمض حرف فاكتب أقرب قراءة.
- header: teacher وsubject وgroup كما كُتبت، وprice رقم فقط (مثل 2100)، وtime كما كُتب.

قواعد صارمة
- عنصر واحد في students لكل سطر فيه اسم، بترتيب أرقام الأسطر. تجاهل الأسطر الفارغة. لا تخترع اسماً ولا تاريخاً.
- dates: تاريخ كل عمود حصة له تاريخ، بصيغة "dd/mm/yyyy" وأرقام لاتينية، من أقصى اليمين إلى اليسار. لا تضع الأعمدة بلا تاريخ في dates.
- attendance: بطول dates تماماً وبترتيبها، وكل عنصر "present" أو "absent" أو "none" فقط.
- قد تكون الصورة مائلة أو مقلوبة: اقرأها كأنها مستقيمة.
- أجب بكائن JSON واحد مضغوط، دون أي نص أو شرح أو علامات ```.

الشكل
{"header":{"teacher":"","subject":"","price":null,"time":"","group":""},"dates":["dd/mm/yyyy"],"students":[{"name":"","phone":"","registration_paid":false,"transport":false,"transport_amount":null,"paid_sessions":0,"free_sessions":0,"payment_date":"","attendance":["present"]}]}

مثال محلول: ورقة أخرى بأسماء وأرقام وهمية. لا تنقل منه أي اسم أو رقم إلى جوابك.
الرأس: الأستاذ كريم سعدي | المادة إنجليزية | السعر 2100 | التوقيت الاثنين 17:30، الخميس 17:30 | الفوج 1
أعمدة الحصص من اليمين: 16/11/2026، 19/11/2026، 23/11/2026، 26/11/2026، 30/11/2026، 03/12/2026، 07/12/2026، ثم عمود بلا تاريخ.
خانات الحصص لكل سطر بالترتيب نفسه (8 خانات):
1. سارة منصوري | 0600000001 | التسجيل أخضر | تاريخ الدفع 16 نوفمبر | الخانات كلها زرقاء: ✓ ✓ ✓ ✓ غ ✓ ✓ فارغة
2. ياسين بلعيد | 0600000002 | التسجيل أبيض | لا تاريخ دفع | الخانات كلها بيضاء: ✓ ع ✓ غ غ غ فارغة فارغة
3. إيناس قادري | لا هاتف | التسجيل أبيض | 23 نوفمبر | الأولى بيضاء مشطوبة بالأحمر والسبع الباقية زرقاء: / ✓ ✓ غ ✓ غ ✓ فارغة
4. رياض حمدي | 0600000003 | التسجيل أخضر، والنقل ملوّن فيه 1500 | لا تاريخ دفع | الخانات كلها بيضاء: / / ✓ ✓ ✓ غ فارغة فارغة
5. منى زروقي | 0600000004 | التسجيل أخضر | 07 ديسمبر | الست الأولى بيضاء مشطوبة والأخيرتان زرقاوان: / / / / / / ✓ فارغة
6. عمر بوزيد | 0600000005 | التسجيل أبيض | لا تاريخ دفع | الخانات كلها برتقالية: ✓ ✓ ✓ ✓ ✓ ✓ ✓ فارغة
الجواب الصحيح:
{"header":{"teacher":"كريم سعدي","subject":"إنجليزية","price":2100,"time":"الاثنين 17:30، الخميس 17:30","group":"1"},
"dates":["16/11/2026","19/11/2026","23/11/2026","26/11/2026","30/11/2026","03/12/2026","07/12/2026"],
"students":[
{"name":"سارة منصوري","phone":"0600000001","registration_paid":true,"transport":false,"transport_amount":null,"paid_sessions":8,"free_sessions":0,"payment_date":"16/11","attendance":["present","present","present","present","absent","present","present"]},
{"name":"ياسين بلعيد","phone":"0600000002","registration_paid":false,"transport":false,"transport_amount":null,"paid_sessions":0,"free_sessions":0,"payment_date":"","attendance":["present","absent","present","absent","absent","absent","none"]},
{"name":"إيناس قادري","phone":"","registration_paid":false,"transport":false,"transport_amount":null,"paid_sessions":7,"free_sessions":0,"payment_date":"23/11","attendance":["none","present","present","absent","present","absent","present"]},
{"name":"رياض حمدي","phone":"0600000003","registration_paid":true,"transport":true,"transport_amount":1500,"paid_sessions":0,"free_sessions":0,"payment_date":"","attendance":["none","none","present","present","present","absent","none"]},
{"name":"منى زروقي","phone":"0600000004","registration_paid":true,"transport":false,"transport_amount":null,"paid_sessions":2,"free_sessions":0,"payment_date":"07/12","attendance":["none","none","none","none","none","none","present"]},
{"name":"عمر بوزيد","phone":"0600000005","registration_paid":false,"transport":false,"transport_amount":null,"paid_sessions":0,"free_sessions":8,"payment_date":"","attendance":["present","present","present","present","present","present","present"]}]}
===نهاية البرومت===

الجدول المتوقع للورقة الحقيقية (للقبول، بلا أسماء ولا أرقام)
الرأس: المادة إنجليزية، السعر 2100، التوقيت الخميس 17:30 والاثنين 17:30. سبعة تواريخ: 16/11/2026، 19/11/2026، 23/11/2026، 26/11/2026، 30/11/2026، 03/12/2026، 07/12/2026، ثم عمود بلا تاريخ.
النقل false والحصص المجانية 0 للجميع. P حضر، A غاب، - لا شيء، بترتيب التواريخ:
السطر | هاتف مكتوب | تسجيل | مدفوعة | الحضور
1 | نعم | لا | 0 | P A P A A A -
2 | نعم | نعم | 8 | P P P P P P P
3 | نعم | نعم | 8 | P P P P A P P
4 | نعم | لا | 8 | P P P P P P -
5 | نعم | نعم | 8 | P P P P P P P
6 | نعم | نعم | 8 | P P P P P P -
7 | لا | لا | 7 | - P P A P A P
8 | نعم | نعم | 7 | - P P P P P -
9 | لا | لا | 0 | - P - - - - -
10 | نعم | نعم | 7 | - P P P P P P
11 | لا (ممسوح) | لا | 7 | - P P P A P -
12 | لا | لا | 7 | - P P P P P P
13 | نعم | نعم | 0 | - - P P P A -
14 | نعم | نعم | 0 | - - P P P A -
15 | نعم | نعم | 2 | - - - - - - P
````
