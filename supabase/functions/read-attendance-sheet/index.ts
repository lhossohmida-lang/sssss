// قراءة صورة ورقة حضور فوج ورقية (اسم التلميذ، هاتفه، حقوق التسجيل والنقل، تاريخ الدفع، الحصص المدفوعة والمجانية،
// والحضور في كل تاريخ) لإدخالها في فوج فارغ من تطبيق الإدارة. تُنشر في مشروع دليل المدارس وحده (مسار directory-deploy)
// فتخدم كل المدارس بمفتاح واحد للمطوّر.
//
// النموذج (10.70): إن وُجد GEMINI_API_KEY (مفتاح Google AI Studio لقراءة الأوراق وحدها، يبدأ بـAQ. أو AIza) فعبر واجهة
// Gemini الأصلية (generateContent بالترويسة x-goog-api-key: مفاتيح AQ. تُرفض أحياناً بـBearer على الواجهة المتوافقة مع
// OpenAI)، والنماذج من GEMINI_MODEL (قائمة بفواصل) تليها دائماً gemini-3.5-flash-lite ثم gemini-3.1-flash-lite ثم
// gemini-3-flash-preview (نماذج سريعة: السرعة مقدَّمة على الدقة بطلب صاحب المشروع)، ويُجرَّب
// التالي عند نفاد حصة السابق أو زحامه أو إيقافه (Google أوقفت gemini-2.5-* للمفاتيح الجديدة: 404 NOT_FOUND). وإلا
// فعبر OpenRouter بمفتاح المساعد (LLM_API_KEY وLLM_BASE_URL وLLM_VISION_MODEL). المساعد الذكي لا يمسّه شيء من هذا.
//
// يستدعيها تطبيق الإدارة برمز جلسة مستخدم المدرسة (لا رمز الدليل، فهي منشورة دون فحص JWT في البوابة):
// تتحقق الدالة بنفسها أن عنوان المدرسة مسجَّل في الدليل، ثم من الجلسة لدى خادم المدرسة نفسه (مالك أو عامل).
// لا تُحفظ الصورة ولا تُسجَّل الأسماء ولا الأرقام ولا ردّ النموذج: السجل فيه سبب الفشل واسم النموذج فقط.
import {
  adminHeaders,
  BodyError,
  bodyRejection,
  corsHeaders,
  getCaller,
  isRecord,
  json,
  readJson,
  rejection,
  secretKey,
  withCors,
} from "../_shared/accounts.ts";
import { useCount } from "../_shared/limits.ts";
import { canTryNext, modelChain, ProviderError } from "../assistant/index.ts";

const DEFAULT_BASE_URL = "https://openrouter.ai/api/v1";
export const GEMINI_BASE_URL = "https://generativelanguage.googleapis.com/v1beta";
/** النماذج الافتراضية بالترتيب؛ تُلحق دائماً بعد GEMINI_MODEL كي لا يوقف نموذجٌ أوقفته Google القراءةَ. */
export const DEFAULT_GEMINI_MODEL = "gemini-3.5-flash-lite,gemini-3.1-flash-lite,gemini-3-flash-preview";
/** أقصى عدد نماذج Gemini في السلسلة. */
const MAX_GEMINI_MODELS = 5;
/** مهلة النموذج الأخير: مهلة التطبيق 150 ثانية، ولزمن الدالة حدّ في Supabase. */
const MODEL_TIMEOUT_MS = 40_000;
/** مهلة نموذج يليه غيره: قصيرة كي يصل الدور إلى البديل سريعاً (نماذج Gemini تعلق أحياناً عند الزحام). */
const EARLY_MODEL_TIMEOUT_MS = 20_000;
/** أكبر طلب مقبول: صورة JPEG مضغوطة (أطول ضلع 2000 بكسل) بترميز base64 مع هامش. */
export const MAX_BODY_BYTES = 6 * 1024 * 1024;
export const MAX_STUDENTS = 80;
export const MAX_DATES = 40;
const MIMES = new Set(["image/jpeg", "image/png", "image/webp"]);
const SCHOOL_URL = /^https:\/\/[a-z0-9]{20}\.supabase\.co$/;

export type Mark = "present" | "absent" | "none";

export type SheetStudent = {
  name: string;
  phone: string;
  registration_paid: boolean;
  transport: boolean;
  transport_amount: number | null;
  payment_date: string;
  paid_sessions: number;
  free_sessions: number;
  attendance: Mark[];
};

export type Sheet = {
  header: { teacher: string; subject: string; price: number | null; time: string; group: string };
  dates: string[];
  students: SheetStudent[];
};

/** أرقام هواتف المثال في البرومت: ظهور اثنين منها أو أكثر في الردّ يعني أن النموذج نسخ المثال. */
export const EXAMPLE_PHONES = ["0600000001", "0600000002", "0600000003", "0600000004", "0600000005"];
/** أسماء المثال: ثلاثة منها أو أكثر في الردّ نسخ للمثال (اسم واحد قد يحمله تلميذ حقيقي). */
export const EXAMPLE_NAMES = ["يوسف بن عمر", "مريم حداد", "إلياس قاسمي", "سلمى بوزيد", "أنس مزيان"];

export const USER_LINE = "اقرأ هذه الورقة";

/** سطر user: ومعه عدد حصص الدورة في الفوج إن عُرف (آخر أعمدة الحصص قد يكون بلا تاريخ لأنه لم يحن). */
export function userLine(sessions = 0): string {
  if (!Number.isInteger(sessions) || sessions < 1 || sessions > MAX_DATES) return USER_LINE;
  return `${USER_LINE}. عدد حصص الدورة في هذا الفوج ${sessions}: في الورقة ${sessions} عموداً للحصص، وقد يكون آخرها ` +
    "بلا تاريخ ولا علامة لأنه لم يحن بعد، فعُدّ تظليله الأزرق في paid_sessions.";
}

export const PROMPT = `أنت قارئ دقيق لصور أوراق حضور أفواج الدروس الخصوصية في الجزائر: جدول مطبوع تُملأ خاناته باليد وبأقلام التلوين. حوّل الورقة إلى كائن JSON واحد فقط، دون أي نص قبله أو بعده.

شكل الورقة
- الرأس: الأستاذ، المادة، السعر، التوقيت، الفوج. تجاهل «ملاحظات».
- أعمدة الجدول من اليمين إلى اليسار عادةً: رقم السطر (مطبوع، تجاهله)، «الاسم واللقب»، «رقم الهاتف» (هاتف الوليّ)، «ح الشهر» (تجاهله)، «ح التسجيل»، «ح النقل»، «تاريخ الدفع»، ثم عمود لكل حصة عنوانه تاريخها. قد يتغير الترتيب أو يغيب عمود أو تكون العناوين بالفرنسية (Nom et prénom، Téléphone، Inscription، Transport، Date de paiement): تعرّف على كل عمود من عنوانه لا من موضعه.

قراءة الخانات
- خانة حصة فيها ✓ أو ✔ أو √ أو V أو P = حضر (present).
- فيها غ أو A أو abs أو أي رمز آخر = غاب (absent).
- فارغة، أو مشطوبة بخط أو بعلامة X بالأحمر (لم يكن التلميذ منتسباً بعد) = none.
- الخانات المظللة بالأزرق حصص مدفوعة: paid_sessions = عدد كل الخانات المظللة بالأزرق في صف التلميذ، في كل أعمدة الحصص.
- قد تكون آخر أعمدة الحصص بلا تاريخ في عنوانها ولا علامة في خاناتها لأنها لم تحن بعد، لكنها مظللة بالأزرق لأن التلميذ دفعها مسبقاً: عُدّ تظليلها في paid_sessions (فقد يزيد paid_sessions على عدد dates)، ولا تضع لها شيئاً في dates ولا في attendance.
- الخانات المظللة بالبرتقالي حصص مجانية (لم يدفعها ولا تُطلب منه): عُدّها في free_sessions.
- التظليل يُعدّ وحده بصرف النظر عن الرمز الذي فوقه (✓ أو غ).
- خانة «ح التسجيل» ملوّنة بالأخضر أو فيها علامة = دفع حقوق التسجيل (registration_paid=true).
- «ح النقل»: فيها مبلغ أو ✓ أو تظليل = يستعمل النقل (transport=true)، والمبلغ رقماً في transport_amount. فارغة أو مشطوبة أو فيها X أو خط بالأحمر = لا يستعمله (transport=false).
- «تاريخ الدفع»: اكتبه كما هو بصيغة "dd/mm"، أو "" إن كان فارغاً.

قواعد
- اقرأ كل صف أفقياً من الاسم حتى آخر عمود دون أن تنتقل إلى صف آخر، وبترتيب الصفوف من الأعلى إلى الأسفل.
- اكتب الاسم واللقب كما كُتبا حرفاً بحرف، ولا تترجمهما ولا تصحّحهما.
- الهاتف أرقام لاتينية فقط كما كُتب (10 أرقام تبدأ بـ05 أو 06 أو 07 عادة)، و"" إن لم يُكتب. حوّل الأرقام العربية (٠١٢...) إلى لاتينية.
- التواريخ في dates بصيغة "dd/mm/yyyy"، أو "dd/mm" إن لم تُكتب السنة، بترتيب الأعمدة كما في الورقة.
- attendance لكل تلميذ قائمة بطول dates وبترتيبها، كل عنصر "present" أو "absent" أو "none".
- لا تخترع تلاميذ ولا تواريخ: اقرأ ما في الورقة فقط، وتجاهل الصفوف الفارغة.
- المثال أدناه يبيّن الشكل فقط: لا تنسخ منه اسماً ولا رقماً.

مثال على الشكل (لورقة أخرى بأسماء وأرقام وهمية)
{"header":{"teacher":"الأستاذ","subject":"المادة","price":1500,"time":"السبت 14:00","group":"1"},
 "dates":["06/12/2026","13/12/2026"],
 "students":[
  {"name":"يوسف بن عمر","phone":"0600000001","registration_paid":true,"transport":false,"transport_amount":null,"payment_date":"06/12","paid_sessions":2,"free_sessions":0,"attendance":["present","absent"]},
  {"name":"مريم حداد","phone":"0600000002","registration_paid":false,"transport":true,"transport_amount":500,"payment_date":"","paid_sessions":0,"free_sessions":1,"attendance":["none","present"]}
 ]}

أجب بكائن JSON وحده بهذه المفاتيح تماماً: header{teacher,subject,price,time,group} وdates وstudents[{name,phone,registration_paid,transport,transport_amount,payment_date,paid_sessions,free_sessions,attendance}].`;

/** الأرقام العربية (٠-٩) والفارسية (۰-۹) إلى لاتينية. */
export function latinDigits(value: string): string {
  return value.replace(/[٠-٩۰-۹]/g, (d) => {
    const code = d.charCodeAt(0);
    return String(code - (code >= 0x06f0 ? 0x06f0 : 0x0660));
  });
}

const text = (value: unknown, max: number): string =>
  typeof value === "string" ? value.replace(/\s+/g, " ").trim().slice(0, max) : "";

const digits = (value: unknown): string =>
  latinDigits(typeof value === "number" ? String(value) : typeof value === "string" ? value : "");

const whole = (value: unknown): number | null => {
  const n = typeof value === "number"
    ? value
    : typeof value === "string"
    ? Number(digits(value).replace(/[^\d]/g, "") || NaN)
    : NaN;
  return Number.isFinite(n) && n > 0 ? Math.round(n) : null;
};

const pad = (n: number) => String(n).padStart(2, "0");

/** تاريخ عمود الحصة بصيغة `YYYY-MM-DD`، من `dd/mm/yyyy` أو `dd/mm` (أقرب سنة لا تتجاوز [today]) أو ISO. */
export function normalizeDate(raw: unknown, today: string): string | null {
  const value = latinDigits(text(raw, 20)).replace(/[.\-]/g, "/");
  const iso = /^(\d{4})\/(\d{1,2})\/(\d{1,2})$/.exec(value);
  let year: number, month: number, day: number;
  if (iso) {
    [year, month, day] = [Number(iso[1]), Number(iso[2]), Number(iso[3])];
  } else {
    const dmy = /^(\d{1,2})\/(\d{1,2})(?:\/(\d{2,4}))?$/.exec(value);
    if (!dmy) return null;
    day = Number(dmy[1]);
    month = Number(dmy[2]);
    const currentYear = Number(today.slice(0, 4));
    if (dmy[3]) {
      year = Number(dmy[3]);
      if (year < 100) year += 2000;
    } else {
      year = currentYear;
      if (`${year}-${pad(month)}-${pad(day)}` > today) year -= 1;
    }
  }
  const date = new Date(Date.UTC(year, month - 1, day));
  if (date.getUTCFullYear() !== year || date.getUTCMonth() !== month - 1 || date.getUTCDate() !== day) return null;
  return `${year}-${pad(month)}-${pad(day)}`;
}

/** «تاريخ الدفع» بصيغة `dd/mm`، أو "" إن لم يُقرأ. */
export function paymentDate(raw: unknown): string {
  const value = latinDigits(text(raw, 20)).replace(/[.\-]/g, "/");
  const match = /^(\d{1,2})\/(\d{1,2})/.exec(value);
  if (!match) return "";
  const [day, month] = [Number(match[1]), Number(match[2])];
  return day >= 1 && day <= 31 && month >= 1 && month <= 12 ? `${pad(day)}/${pad(month)}` : "";
}

const PRESENT = new Set(["present", "✓", "✔", "√", "v", "p"]);

export function mark(value: unknown): Mark {
  const v = text(value, 12).toLowerCase();
  if (PRESENT.has(v)) return "present";
  if (v === "none" || v === "" || v === "-") return "none";
  return "absent";
}

/** أول كائن JSON في ردّ النموذج (قد يحيطه بنص أو بعلامات ```). */
export function extractJson(reply: string): unknown {
  const start = reply.indexOf("{");
  const end = reply.lastIndexOf("}");
  if (start < 0 || end <= start) throw new SyntaxError("no_json");
  return JSON.parse(reply.slice(start, end + 1));
}

/** هل نسخ النموذج المثال بدل قراءة الورقة؟ رقمان من أرقامه أو أكثر، أو ثلاثة من أسمائه أو أكثر. */
export function copiesExample(reply: string): boolean {
  const plain = latinDigits(reply);
  const phones = EXAMPLE_PHONES.filter((p) => plain.includes(p)).length;
  const names = EXAMPLE_NAMES.filter((n) => reply.includes(n)).length;
  return phones >= 2 || names >= 3;
}

const count = (value: unknown): number => Math.min(whole(value) ?? 0, MAX_DATES);

/**
 * ينظّف ما قرأه النموذج: تواريخ صالحة مرتبة بلا تكرار (تُحذف أعمدة التواريخ غير المقروءة مع خاناتها)، وأسماء غير
 * فارغة، وأرقام هاتف من الأرقام فقط، وحضور بطول التواريخ. يرمي [SyntaxError] إن لم يكن الشكل كائناً.
 */
export function normalizeSheet(raw: unknown, today: string): Sheet {
  if (!isRecord(raw)) throw new SyntaxError("not_object");
  const header = isRecord(raw.header) ? raw.header : {};
  const rawDates = Array.isArray(raw.dates) ? raw.dates.slice(0, MAX_DATES) : [];
  // فهرس كل عمود مقروء في الورقة ← تاريخه، ثم الترتيب الزمني.
  const columns: { index: number; date: string }[] = [];
  const seen = new Set<string>();
  rawDates.forEach((value, index) => {
    const date = normalizeDate(value, today);
    if (date && !seen.has(date)) {
      seen.add(date);
      columns.push({ index, date });
    }
  });
  columns.sort((a, b) => a.date.localeCompare(b.date));

  const students: SheetStudent[] = [];
  for (const row of Array.isArray(raw.students) ? raw.students : []) {
    if (!isRecord(row) || students.length >= MAX_STUDENTS) continue;
    const name = text(row.name, 80);
    if (name.length < 2) continue;
    const marks = Array.isArray(row.attendance) ? row.attendance : [];
    const transportAmount = whole(row.transport_amount);
    students.push({
      name,
      phone: digits(row.phone ?? "").replace(/\D/g, "").slice(0, 10),
      registration_paid: row.registration_paid === true,
      transport: row.transport === true || transportAmount !== null,
      transport_amount: transportAmount,
      payment_date: paymentDate(row.payment_date),
      paid_sessions: count(row.paid_sessions),
      free_sessions: count(row.free_sessions),
      attendance: columns.map((c) => mark(marks[c.index])),
    });
  }
  return {
    header: {
      teacher: text(header.teacher, 80),
      subject: text(header.subject, 80),
      price: whole(header.price),
      time: text(header.time, 40),
      group: text(header.group, 40),
    },
    dates: columns.map((c) => c.date),
    students,
  };
}

/** [gemini]: واجهة Gemini الأصلية (generateContent بالترويسة x-goog-api-key)؛ وإلا واجهة OpenAI (OpenRouter). */
export type VisionConfig = { baseUrl: string; apiKey: string; models: string[]; gemini?: boolean };

/** جسم طلب OpenRouter: البرومت في رسالة system، والصورة مع سطر واحد في رسالة user. */
export function requestBody(model: string, dataUrl: string, line = USER_LINE): Record<string, unknown> {
  return {
    model,
    temperature: 0,
    max_tokens: 6000,
    messages: [
      { role: "system", content: PROMPT },
      {
        role: "user",
        content: [
          { type: "text", text: line },
          { type: "image_url", image_url: { url: dataUrl } },
        ],
      },
    ],
  };
}

/**
 * جسم طلب Gemini الأصلي: البرومت في systemInstruction، والسطر ثم الصورة (inlineData) في رسالة user. [optional]:
 * إخراج JSON وأقل تفكير (thinkingLevel "minimal" لـGemini 3 وما بعده للسرعة، وميزانية 1024 لـgemini-2.x)؛ يُعاد الطلب دونهما
 * إن رفضهما النموذج.
 */
export function geminiBody(dataUrl: string, optional = true, model = "", line = USER_LINE): Record<string, unknown> {
  const match = /^data:([^;,]+);base64,(.*)$/s.exec(dataUrl);
  const generationConfig: Record<string, unknown> = { temperature: 0, maxOutputTokens: 8000 };
  if (optional) {
    generationConfig.responseMimeType = "application/json";
    generationConfig.thinkingConfig = /^gemini-2(\.|-)/.test(model)
      ? { thinkingBudget: 1024 }
      : { thinkingLevel: "minimal" };
  }
  return {
    systemInstruction: { parts: [{ text: PROMPT }] },
    contents: [{
      role: "user",
      parts: [
        { text: line },
        { inlineData: { mimeType: match?.[1] ?? "image/jpeg", data: match?.[2] ?? "" } },
      ],
    }],
    generationConfig,
  };
}

/** حالة Google في نص الخطأ (INVALID_ARGUMENT وPERMISSION_DENIED ونحوهما)، أو "". */
function googleStatus(detail: string): string {
  try {
    const parsed: unknown = JSON.parse(detail);
    const first = Array.isArray(parsed) ? parsed[0] : parsed;
    const error = isRecord(first) && isRecord(first.error) ? first.error : null;
    return typeof error?.status === "string" ? error.status.slice(0, 40) : "";
  } catch {
    return /"status"\s*:\s*"([A-Z_]{3,40})"/.exec(detail)?.[1] ?? "";
  }
}

const badResponse = (model: string, reason: string): ProviderError => {
  console.error("Sheet model failed", model, reason);
  return new ProviderError(502, "model_bad_response");
};

/** نص ردّ OpenRouter (choices[0].message.content). */
function openAiText(payload: unknown, model: string): string {
  const choices = isRecord(payload) && Array.isArray(payload.choices) ? payload.choices : [];
  const message = isRecord(choices[0]) && isRecord(choices[0].message) ? choices[0].message : null;
  const content = message?.content;
  if (typeof content !== "string" || content.trim().length === 0) throw badResponse(model, "empty_content");
  return content;
}

/** نص ردّ Gemini: أجزاء المرشّح الأول دون أجزاء التفكير؛ الحجب أو غياب المرشّح أو انتهاء غير STOP ردّ لا يُقرأ. */
function geminiText(payload: unknown, model: string): string {
  const feedback = isRecord(payload) && isRecord(payload.promptFeedback) ? payload.promptFeedback : null;
  if (typeof feedback?.blockReason === "string") {
    throw badResponse(model, `blocked_${feedback.blockReason.slice(0, 40)}`);
  }
  const candidates = isRecord(payload) && Array.isArray(payload.candidates) ? payload.candidates : [];
  const candidate = isRecord(candidates[0]) ? candidates[0] : null;
  if (!candidate) throw badResponse(model, "no_candidate");
  if (candidate.finishReason !== "STOP") {
    throw badResponse(model, `finish_${String(candidate.finishReason ?? "missing").slice(0, 40)}`);
  }
  const content = isRecord(candidate.content) ? candidate.content : null;
  const parts = Array.isArray(content?.parts) ? content.parts : [];
  const text = parts
    .filter((p) => isRecord(p) && p.thought !== true && typeof p.text === "string")
    .map((p) => (p as { text: string }).text)
    .join("");
  if (text.trim().length === 0) throw badResponse(model, "empty_content");
  return text;
}

/** الحقلان الاختياريان في رسالة رفض Google (بأي من الصيغتين). */
const OPTIONAL_FIELDS =
  /responseMimeType|response_mime_type|thinkingConfig|thinking_config|thinkingBudget|thinking_budget|thinkingLevel|thinking_level/;

async function askOnce(
  config: VisionConfig,
  model: string,
  dataUrl: string,
  timeoutMs = MODEL_TIMEOUT_MS,
  line = USER_LINE,
): Promise<string> {
  let optional = true;
  for (;;) {
    // مفتاح Gemini في الترويسة لا في الرابط، فلا يظهر في أي سجل.
    const request: { url: string; headers: Record<string, string>; body: Record<string, unknown> } = config.gemini
      ? {
        url: `${config.baseUrl}/models/${encodeURIComponent(model)}:generateContent`,
        headers: { "x-goog-api-key": config.apiKey, "Content-Type": "application/json" },
        body: geminiBody(dataUrl, optional, model, line),
      }
      : {
        url: `${config.baseUrl}/chat/completions`,
        headers: {
          Authorization: `Bearer ${config.apiKey}`,
          "Content-Type": "application/json",
          "X-Title": "School attendance sheet",
        },
        body: requestBody(model, dataUrl, line),
      };
    let response: Response;
    try {
      response = await fetch(request.url, {
        method: "POST",
        headers: request.headers,
        body: JSON.stringify(request.body),
        signal: AbortSignal.timeout(timeoutMs),
      });
    } catch (error) {
      if (error instanceof DOMException && error.name === "TimeoutError") {
        console.error("Sheet model failed", model, "model_timeout");
        throw new ProviderError(504, "model_timeout");
      }
      console.error("Sheet model failed", model, "model_unreachable");
      throw new ProviderError(502, "model_unreachable");
    }
    if (!response.ok) {
      const detail = (await response.text().catch(() => "")).slice(0, 4000);
      const status = googleStatus(detail);
      // Google قد يرفض حقلاً اختيارياً (إخراج JSON أو التفكير لنموذج لا يدعمه): يُعاد الطلب مرة دونهما.
      if (config.gemini && optional && response.status === 400 && OPTIONAL_FIELDS.test(detail)) {
        console.error("Sheet model failed", model, "optional_fields_rejected", status);
        optional = false;
        continue;
      }
      if (response.status === 429) {
        const daily = /per\s*day|perday/i.test(detail);
        const code = daily ? "model_daily_quota" : "model_rate_limited";
        console.error("Sheet model failed", model, code, status);
        throw new ProviderError(429, code, 429);
      }
      console.error("Sheet model failed", model, "model_rejected", response.status, status);
      throw new ProviderError(502, "model_rejected", response.status);
    }
    const payload: unknown = await response.json().catch(() => null);
    return config.gemini ? geminiText(payload, model) : openAiText(payload, model);
  }
}

/** يجرّب النماذج بالترتيب: التالي عند الزحام أو نفاد الحصة أو تعذّر الوصول أو ردّ لا يُقرأ. */
export async function readSheet(config: VisionConfig, dataUrl: string, today: string, sessions = 0): Promise<Sheet> {
  const line = userLine(sessions);
  let last: ProviderError | null = null;
  for (const [index, model] of config.models.entries()) {
    const isLast = index === config.models.length - 1;
    try {
      const reply = await askOnce(config, model, dataUrl, isLast ? MODEL_TIMEOUT_MS : EARLY_MODEL_TIMEOUT_MS, line);
      if (copiesExample(reply)) {
        console.error("Sheet model failed", model, "copied_example");
        last = new ProviderError(502, "model_bad_response");
        continue;
      }
      let sheet: Sheet;
      try {
        sheet = normalizeSheet(extractJson(reply), today);
      } catch {
        console.error("Sheet model failed", model, "bad_json");
        last = new ProviderError(502, "model_bad_response");
        continue;
      }
      if (sheet.students.length === 0) {
        console.error("Sheet model failed", model, "no_students");
        last = new ProviderError(502, "model_bad_response");
        continue;
      }
      return sheet;
    } catch (error) {
      if (!(error instanceof ProviderError)) throw error;
      last = error;
      if (!canTryNext(error)) break;
    }
  }
  throw last ?? new ProviderError(502, "model_unreachable");
}

/** نماذج Gemini: ما في GEMINI_MODEL (قائمة بفواصل) ثم الافتراضية، دون تكرار، وأربعة على الأكثر. */
export function geminiModels(configured: string | undefined): string[] {
  const split = (value: string) =>
    value.split(",").map((m) => m.trim()).filter((m) => m.length > 0 && m.length <= 120);
  const defaults = split(DEFAULT_GEMINI_MODEL);
  const chain = [...new Set([...split(configured ?? ""), ...defaults])];
  // عند الزيادة يُحذف آخر نموذج مضبوط لا الافتراضيان، كي يبقى بديل يعمل.
  while (chain.length > MAX_GEMINI_MODELS) {
    chain.splice(chain.findLastIndex((m) => !defaults.includes(m)), 1);
  }
  return chain;
}

/** المفتاح العام للمدرسة إن كان عنوانها مسجَّلاً في الدليل، وإلا `null`. */
async function schoolKey(directoryUrl: string, key: string, schoolUrl: string): Promise<string | null> {
  const url = new URL(`${directoryUrl}/rest/v1/schools`);
  url.search = new URLSearchParams({ select: "publishable_key", url: `eq.${schoolUrl}`, limit: "1" }).toString();
  const response = await fetch(url, { headers: adminHeaders(key), signal: AbortSignal.timeout(10_000) });
  if (!response.ok) {
    await response.body?.cancel();
    throw new Error("directory_unavailable");
  }
  const rows: unknown = await response.json();
  const row = Array.isArray(rows) && isRecord(rows[0]) ? rows[0] : null;
  return typeof row?.publishable_key === "string" ? row.publishable_key : null;
}

/** إعداد النموذج من الأسرار: Gemini إن وُجد مفتاحه، وإلا OpenRouter، أو `null` إن لم يُهيّأ شيء. */
export function visionConfig(): VisionConfig | null {
  const geminiKey = Deno.env.get("GEMINI_API_KEY")?.trim();
  if (geminiKey) {
    return {
      baseUrl: GEMINI_BASE_URL,
      apiKey: geminiKey,
      models: geminiModels(Deno.env.get("GEMINI_MODEL")),
      gemini: true,
    };
  }
  const llmKey = Deno.env.get("LLM_API_KEY");
  const baseUrl = (Deno.env.get("LLM_BASE_URL") || DEFAULT_BASE_URL).replace(/\/$/, "");
  if (!llmKey || !baseUrl.startsWith("https://")) return null;
  return {
    baseUrl,
    apiKey: llmKey,
    models: modelChain(Deno.env.get("LLM_VISION_MODEL") || Deno.env.get("LLM_MODEL"), baseUrl),
  };
}

/** أقصى صور في اليوم لكل حساب ولكل مدرسة: المفتاح واحد لكل المدارس، فلا تستنفده مدرسة. */
const DAILY_SHEETS_PER_ACCOUNT = 80;
const DAILY_SHEETS_PER_SCHOOL = 200;

export async function handle(req: Request): Promise<Response> {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (req.method !== "POST") return json(405, { error: "method_not_allowed" });
  const authorization = req.headers.get("authorization") ?? "";
  if (!/^Bearer\s+\S+$/i.test(authorization)) return json(401, { error: "unauthorized" });

  const directoryUrl = Deno.env.get("SUPABASE_URL")?.replace(/\/$/, "");
  const key = secretKey();
  const config = visionConfig();
  if (!directoryUrl || !key || !config) {
    return json(503, { error: "reader_not_configured" });
  }

  let body: unknown;
  try {
    body = await readJson(req, MAX_BODY_BYTES);
  } catch (error) {
    if (error instanceof BodyError && error.status === 413) return json(413, { error: "image_too_large" });
    return bodyRejection(error);
  }
  if (!isRecord(body)) return json(400, { error: "invalid_request" });
  const schoolUrl = typeof body.school_url === "string" ? body.school_url.replace(/\/$/, "") : "";
  const mime = typeof body.mime === "string" ? body.mime : "";
  const image = typeof body.image === "string" ? body.image : "";
  const today = typeof body.today === "string" && /^\d{4}-\d{2}-\d{2}$/.test(body.today)
    ? body.today
    : new Date().toISOString().slice(0, 10);
  if (!SCHOOL_URL.test(schoolUrl) || !MIMES.has(mime) || !/^[A-Za-z0-9+/]+={0,2}$/.test(image)) {
    return json(400, { error: "invalid_request" });
  }

  try {
    const publishable = await schoolKey(directoryUrl, key, schoolUrl);
    if (publishable === null) return json(403, { error: "unknown_school" });
    const caller = await getCaller(authorization, schoolUrl, publishable);
    if (caller.role !== "owner" && caller.role !== "worker") return json(403, { error: "forbidden" });

    const limits = { url: directoryUrl, key };
    const school = new URL(schoolUrl).hostname.split(".")[0];
    const [byAccount, bySchool] = await Promise.all([
      useCount(limits, `sheet:${school}:${caller.id}`, 86_400, 1),
      useCount(limits, `sheet:${school}`, 86_400, 1),
    ]);
    if ((byAccount ?? 0) > DAILY_SHEETS_PER_ACCOUNT || (bySchool ?? 0) > DAILY_SHEETS_PER_SCHOOL) {
      return json(429, { error: "model_daily_quota" });
    }

    // عدد حصص الدورة في الفوج (اختياري، من تطبيق الإدارة).
    const sessions = typeof body.sessions === "number" ? body.sessions : 0;
    const sheet = await readSheet(config, `data:${mime};base64,${image}`, today, sessions);
    return json(200, sheet);
  } catch (error) {
    if (error instanceof Response) return rejection(error);
    if (error instanceof ProviderError) {
      return json(error.status, { error: error.code });
    }
    console.error("Sheet reading failed");
    return json(502, { error: "reader_unavailable" });
  }
}

if (import.meta.main) Deno.serve(withCors(handle));
