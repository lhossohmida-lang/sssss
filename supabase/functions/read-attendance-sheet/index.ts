// قراءة صورة ورقة حضور فوج ورقية (اسم التلميذ، هاتفه، حقوق التسجيل والنقل، الحصص المدفوعة، والحضور في كل
// تاريخ) لإدخالها في فوج فارغ من تطبيق الإدارة. تُنشر في مشروع دليل المدارس وحده (مسار directory-deploy) فتخدم كل
// المدارس بمفتاح واحد للمطوّر.
//
// النموذج: Gemini من Google AI Studio (GEMINI_API_KEY، مفتاح لقراءة الأوراق وحدها، والنموذج GEMINI_MODEL وافتراضه
// gemini-2.5-flash) بإخراج JSON مقيّد بمخطط الورقة (10.70). دون هذا المفتاح تبقى القراءة القديمة عبر OpenRouter
// (LLM_API_KEY). المساعد الذكي لا يمسّه شيء من هذا.
//
// يستدعيها تطبيق الإدارة برمز جلسة مستخدم المدرسة (لا رمز الدليل، فهي منشورة دون فحص JWT في البوابة):
// تتحقق الدالة بنفسها أن عنوان المدرسة مسجَّل في الدليل، ثم من الجلسة لدى خادم المدرسة نفسه (مالك أو عامل).
// لا تُحفظ الصورة ولا تُسجَّل الأسماء ولا الأرقام ولا ردّ النموذج.
import { getCaller, isRecord, json, rejection, adminHeaders, corsHeaders, secretKey } from "../_shared/accounts.ts";
import { canTryNext, modelChain, ProviderError } from "../assistant/index.ts";

const DEFAULT_BASE_URL = "https://openrouter.ai/api/v1";
export const GEMINI_BASE_URL = "https://generativelanguage.googleapis.com/v1beta";
export const DEFAULT_GEMINI_MODEL = "gemini-2.5-flash";
/** تفكير قصير: يكفي لمطابقة الصفوف والأعمدة في خط اليد دون أن يطيل الانتظار. */
export const GEMINI_THINKING_BUDGET = 1024;
const GEMINI_RETRY_MS = 1500;
/** مهلة كل محاولة: محاولتان مع الانتظار بينهما أقل من مهلة التطبيق (150 ثانية). */
const GEMINI_TIMEOUT_MS = 60_000;
const MODEL_TIMEOUT_MS = 90_000;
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
  paid_sessions: number;
  attendance: Mark[];
};

export type Sheet = {
  header: { teacher: string; subject: string; price: number | null; time: string; group: string };
  dates: string[];
  students: SheetStudent[];
};

export const PROMPT = `أنت تقرأ صورة ورقة حضور فوج مكتوبة باليد في مدرسة دعم جزائرية.
أعلى الورقة: الأستاذ، المادة، السعر، التوقيت، الفوج.
الجدول: صف لكل تلميذ، وأعمدته من اليمين: الاسم واللقب، رقم الهاتف، ح الشهر، ح التسجيل، ح النقل، تاريخ الدفع، ثم عمود لكل حصة عنوانه تاريخها (يوم/شهر/سنة).
- خانة حصة فيها ✓ = حضر (present). فيها غ أو أي رمز آخر = غاب (absent). فارغة أو مشطوبة بخط أحمر (لم يكن منتسباً بعد) = none.
- الخانات المظللة بالأزرق حصص مدفوعة: عُدّها في paid_sessions لكل تلميذ.
- خانة «ح التسجيل» ملونة بالأخضر = دفع حقوق التسجيل (registration_paid=true).
- «ح النقل»: إن كان فيها شيء فالتلميذ يستعمل النقل (transport=true)، وإن كان فيها مبلغ ضعه في transport_amount.
- رقم الهاتف أرقام فقط كما كُتب (10 أرقام تبدأ بـ05 أو 06 أو 07 عادة)، وفارغ إن لم يُكتب.
- اكتب الأسماء بالعربية كما في الورقة حرفاً بحرف، وبترتيب الصفوف من الأعلى إلى الأسفل.
- تتبّع كل صف أفقياً بعناية حتى لا تنتقل خانة من صف إلى صف آخر.
- لا تخترع تلاميذ ولا تواريخ: اقرأ ما في الورقة فقط، وتجاهل الصفوف الفارغة.
أجب بكائن JSON وحده دون أي نص آخر، بهذا الشكل تماماً:
{"header":{"teacher":"","subject":"","price":null,"time":"","group":""},
 "dates":["dd/mm/yyyy"],
 "students":[{"name":"","phone":"","registration_paid":false,"transport":false,"transport_amount":null,"paid_sessions":0,"attendance":["present"]}]}
attendance لكل تلميذ قائمة بطول dates وبترتيبها، كل عنصر present أو absent أو none.`;

const text = (value: unknown, max: number): string =>
  typeof value === "string" ? value.replace(/\s+/g, " ").trim().slice(0, max) : "";

const whole = (value: unknown): number | null => {
  const n = typeof value === "number" ? value : typeof value === "string" ? Number(value.replace(/[^\d]/g, "")) : NaN;
  return Number.isFinite(n) && n > 0 ? Math.round(n) : null;
};

const pad = (n: number) => String(n).padStart(2, "0");

/** تاريخ عمود الحصة بصيغة `YYYY-MM-DD`، من `dd/mm/yyyy` أو `dd/mm` (أقرب سنة لا تتجاوز [today]) أو ISO. */
export function normalizeDate(raw: unknown, today: string): string | null {
  const value = text(raw, 20).replace(/[.\-]/g, "/");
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

function mark(value: unknown): Mark {
  const v = text(value, 12).toLowerCase();
  if (v === "present" || v === "✓" || v === "p") return "present";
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
    const paid = whole(row.paid_sessions) ?? 0;
    students.push({
      name,
      phone: (typeof row.phone === "string" ? row.phone : String(row.phone ?? "")).replace(/\D/g, "").slice(0, 10),
      registration_paid: row.registration_paid === true,
      transport: row.transport === true || transportAmount !== null,
      transport_amount: transportAmount,
      paid_sessions: Math.min(paid, MAX_DATES),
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

export type VisionConfig = { baseUrl: string; apiKey: string; models: string[] };

async function askOnce(config: VisionConfig, model: string, dataUrl: string): Promise<string> {
  let response: Response;
  try {
    response = await fetch(`${config.baseUrl}/chat/completions`, {
      method: "POST",
      headers: {
        Authorization: `Bearer ${config.apiKey}`,
        "Content-Type": "application/json",
        "X-Title": "School attendance sheet",
      },
      body: JSON.stringify({
        model,
        temperature: 0,
        max_tokens: 6000,
        messages: [
          {
            role: "user",
            content: [
              { type: "text", text: PROMPT },
              { type: "image_url", image_url: { url: dataUrl } },
            ],
          },
        ],
      }),
      signal: AbortSignal.timeout(MODEL_TIMEOUT_MS),
    });
  } catch (error) {
    if (error instanceof DOMException && error.name === "TimeoutError") throw new ProviderError(504, "model_timeout");
    throw new ProviderError(502, "model_unreachable");
  }
  if (!response.ok) {
    await response.body?.cancel();
    if (response.status === 429) throw new ProviderError(429, "model_rate_limited", 429);
    throw new ProviderError(502, "model_rejected", response.status);
  }
  const payload: unknown = await response.json().catch(() => null);
  const choices = isRecord(payload) && Array.isArray(payload.choices) ? payload.choices : [];
  const message = isRecord(choices[0]) && isRecord(choices[0].message) ? choices[0].message : null;
  const content = message?.content;
  if (typeof content !== "string" || content.trim().length === 0) throw new ProviderError(502, "model_bad_response");
  return content;
}

/** يجرّب النماذج بالترتيب: التالي عند الزحام أو تعذّر الوصول أو ردّ لا يُقرأ. */
export async function readSheet(config: VisionConfig, dataUrl: string, today: string): Promise<Sheet> {
  let last: ProviderError | null = null;
  for (const model of config.models) {
    try {
      return normalizeSheet(extractJson(await askOnce(config, model, dataUrl)), today);
    } catch (error) {
      if (error instanceof SyntaxError) {
        last = new ProviderError(502, "model_bad_response");
        continue;
      }
      if (!(error instanceof ProviderError)) throw error;
      last = error;
      if (!canTryNext(error)) break;
    }
  }
  throw last ?? new ProviderError(502, "model_unreachable");
}

export type GeminiConfig = { apiKey: string; model: string };

/** مخطط الإخراج الذي يقيّد به Gemini ردّه (صيغة OpenAPI التي يقبلها generateContent). */
export const SHEET_SCHEMA = {
  type: "OBJECT",
  properties: {
    header: {
      type: "OBJECT",
      properties: {
        teacher: { type: "STRING" },
        subject: { type: "STRING" },
        price: { type: "INTEGER", nullable: true },
        time: { type: "STRING" },
        group: { type: "STRING" },
      },
      required: ["teacher", "subject", "price", "time", "group"],
      propertyOrdering: ["teacher", "subject", "price", "time", "group"],
    },
    dates: { type: "ARRAY", items: { type: "STRING" } },
    students: {
      type: "ARRAY",
      items: {
        type: "OBJECT",
        properties: {
          name: { type: "STRING" },
          phone: { type: "STRING" },
          registration_paid: { type: "BOOLEAN" },
          transport: { type: "BOOLEAN" },
          transport_amount: { type: "INTEGER", nullable: true },
          paid_sessions: { type: "INTEGER" },
          attendance: { type: "ARRAY", items: { type: "STRING", enum: ["present", "absent", "none"] } },
        },
        required: [
          "name",
          "phone",
          "registration_paid",
          "transport",
          "transport_amount",
          "paid_sessions",
          "attendance",
        ],
        propertyOrdering: [
          "name",
          "phone",
          "registration_paid",
          "transport",
          "transport_amount",
          "paid_sessions",
          "attendance",
        ],
      },
    },
  },
  required: ["header", "dates", "students"],
  propertyOrdering: ["header", "dates", "students"],
};

/** النموذج المضبوط إن كان اسماً سليماً لنموذج Gemini، وإلا الافتراضي. */
export function geminiModel(raw: string | undefined): string {
  const value = (raw ?? "").trim();
  return /^gemini-[a-z0-9.\-]{1,60}$/.test(value) ? value : DEFAULT_GEMINI_MODEL;
}

/** طلب generateContent: الصورة قبل التعليمات (كما توصي Google لصورة واحدة)، وإخراج JSON بالمخطط، ودرجة حرارة صفر. */
export function geminiRequest(mime: string, image: string): Record<string, unknown> {
  return {
    contents: [{ role: "user", parts: [{ inline_data: { mime_type: mime, data: image } }, { text: PROMPT }] }],
    generationConfig: {
      temperature: 0,
      maxOutputTokens: 16384,
      responseMimeType: "application/json",
      responseSchema: SHEET_SCHEMA,
      thinkingConfig: { thinkingBudget: GEMINI_THINKING_BUDGET },
    },
  };
}

async function askGemini(config: GeminiConfig, mime: string, image: string): Promise<string> {
  let response: Response;
  try {
    response = await fetch(`${GEMINI_BASE_URL}/models/${config.model}:generateContent`, {
      method: "POST",
      headers: { "x-goog-api-key": config.apiKey, "Content-Type": "application/json" },
      body: JSON.stringify(geminiRequest(mime, image)),
      signal: AbortSignal.timeout(GEMINI_TIMEOUT_MS),
    });
  } catch (error) {
    if (error instanceof DOMException && error.name === "TimeoutError") throw new ProviderError(504, "model_timeout");
    throw new ProviderError(502, "model_unreachable");
  }
  if (!response.ok) {
    await response.body?.cancel();
    if (response.status === 429) throw new ProviderError(429, "model_rate_limited", 429);
    throw new ProviderError(502, "model_rejected", response.status);
  }
  const payload: unknown = await response.json().catch(() => null);
  const candidates = isRecord(payload) && Array.isArray(payload.candidates) ? payload.candidates : [];
  const content = isRecord(candidates[0]) && isRecord(candidates[0].content) ? candidates[0].content : null;
  const parts = content && Array.isArray(content.parts) ? content.parts : [];
  // أجزاء التفكير لا تُقرأ؛ الجواب في أجزاء النص الأخرى.
  const reply = parts
    .filter((part) => isRecord(part) && part.thought !== true && typeof part.text === "string")
    .map((part) => (part as { text: string }).text)
    .join("");
  if (reply.trim().length === 0) throw new ProviderError(502, "model_bad_response");
  return reply;
}

/** يقرأ الورقة بـGemini، ويعيد المحاولة مرة عند زحام عابر (429 أو 5xx) أو ردّ لا يُقرأ. */
export async function readSheetGemini(
  config: GeminiConfig,
  mime: string,
  image: string,
  today: string,
  wait: (ms: number) => Promise<void> = (ms) => new Promise((resolve) => setTimeout(resolve, ms)),
): Promise<Sheet> {
  let last: ProviderError | null = null;
  for (let attempt = 0; attempt < 2; attempt++) {
    if (attempt > 0) await wait(GEMINI_RETRY_MS);
    try {
      return normalizeSheet(extractJson(await askGemini(config, mime, image)), today);
    } catch (error) {
      if (error instanceof SyntaxError) {
        last = new ProviderError(502, "model_bad_response");
        continue;
      }
      if (!(error instanceof ProviderError)) throw error;
      last = error;
      const upstream = error.upstream ?? 0;
      const transient = error.code === "model_rate_limited" || error.code === "model_unreachable" ||
        upstream >= 500;
      if (!transient) break;
    }
  }
  throw last ?? new ProviderError(502, "model_unreachable");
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

export async function handle(req: Request): Promise<Response> {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (req.method !== "POST") return json(405, { error: "method_not_allowed" });
  const authorization = req.headers.get("authorization") ?? "";
  if (!/^Bearer\s+\S+$/i.test(authorization)) return json(401, { error: "unauthorized" });

  const directoryUrl = Deno.env.get("SUPABASE_URL")?.replace(/\/$/, "");
  const key = secretKey();
  const geminiKey = Deno.env.get("GEMINI_API_KEY")?.trim();
  const llmKey = Deno.env.get("LLM_API_KEY");
  const baseUrl = (Deno.env.get("LLM_BASE_URL") || DEFAULT_BASE_URL).replace(/\/$/, "");
  const openRouterReady = !!llmKey && baseUrl.startsWith("https://");
  if (!directoryUrl || !key || (!geminiKey && !openRouterReady)) {
    return json(503, { error: "reader_not_configured" });
  }

  let body: unknown;
  try {
    const raw = await req.text();
    if (raw.length > MAX_BODY_BYTES) return json(413, { error: "image_too_large" });
    body = JSON.parse(raw);
  } catch {
    return json(400, { error: "invalid_json" });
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

    const sheet = geminiKey
      ? await readSheetGemini(
        { apiKey: geminiKey, model: geminiModel(Deno.env.get("GEMINI_MODEL")) },
        mime,
        image,
        today,
      )
      : await readSheet(
        {
          baseUrl,
          apiKey: llmKey!,
          models: modelChain(Deno.env.get("LLM_VISION_MODEL") || Deno.env.get("LLM_MODEL"), baseUrl),
        },
        `data:${mime};base64,${image}`,
        today,
      );
    return json(200, sheet);
  } catch (error) {
    if (error instanceof Response) return rejection(error);
    if (error instanceof ProviderError) {
      console.error("Sheet model call failed", error.code);
      return json(error.status, { error: error.code });
    }
    console.error("Sheet reading failed");
    return json(502, { error: "reader_unavailable" });
  }
}

if (import.meta.main) Deno.serve(handle);
