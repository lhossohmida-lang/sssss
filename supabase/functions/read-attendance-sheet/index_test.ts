import { DEFAULT_GEMINI_MODEL, extractJson, geminiModel, handle, normalizeDate, normalizeSheet } from "./index.ts";

function assert(condition: boolean, message: string): void {
  if (!condition) throw new Error(message);
}

function equal(actual: unknown, expected: unknown, message: string): void {
  const a = JSON.stringify(actual);
  const e = JSON.stringify(expected);
  if (a !== e) throw new Error(`${message}: ${a} != ${e}`);
}

const ENV: Record<string, string> = {
  SUPABASE_URL: "https://directoryrefxxxxxxxxx.supabase.co",
  SUPABASE_SERVICE_ROLE_KEY: "directory-secret",
  LLM_API_KEY: "llm-key",
  LLM_VISION_MODEL: "vision/a:free",
};
const SCHOOL = "https://abcdefghijklmnopqrst.supabase.co";
const IMAGE = btoa("fake-jpeg-bytes");

type World = {
  schools: Record<string, string>;
  role: string;
  replies: ((model: string) => Response)[];
  models: string[];
  bodies: Record<string, unknown>[];
  /** متغيرات بيئة إضافية لهذا الاختبار (مثل GEMINI_API_KEY). */
  env?: Record<string, string>;
  /** طلبات Gemini: النموذج من العنوان، والمفتاح من الترويسة، والجسم. */
  gemini?: { model: string; key: string | null; body: Record<string, unknown> }[];
};

function withWorld(world: World, run: () => Promise<void>): () => Promise<void> {
  return async () => {
    const names = [...Object.keys(ENV), "GEMINI_API_KEY", "GEMINI_MODEL"];
    const saved = Object.fromEntries(names.map((k) => [k, Deno.env.get(k)]));
    for (const [k, v] of Object.entries(ENV)) Deno.env.set(k, v);
    Deno.env.delete("LLM_MODEL");
    Deno.env.delete("LLM_BASE_URL");
    Deno.env.delete("SUPABASE_SECRET_KEYS");
    Deno.env.delete("GEMINI_API_KEY");
    Deno.env.delete("GEMINI_MODEL");
    for (const [k, v] of Object.entries(world.env ?? {})) Deno.env.set(k, v);
    const realFetch = globalThis.fetch;
    globalThis.fetch = (async (input: string | URL | Request, init?: RequestInit) => {
      const url = new URL(input instanceof Request ? input.url : String(input));
      if (url.origin === ENV.SUPABASE_URL && url.pathname === "/rest/v1/schools") {
        const wanted = (url.searchParams.get("url") ?? "").replace(/^eq\./, "");
        const key = world.schools[wanted];
        return Response.json(key ? [{ publishable_key: key }] : []);
      }
      if (url.origin === SCHOOL && url.pathname === "/auth/v1/user") {
        const auth = new Headers(init?.headers).get("authorization");
        return auth === "Bearer school-jwt"
          ? Response.json({ id: "user-1" })
          : new Response("no", { status: 401 });
      }
      if (url.origin === SCHOOL && url.pathname === "/rest/v1/user_accounts") {
        return Response.json([{ id: "user-1", role: world.role, entity_id: null }]);
      }
      if (url.href === "https://openrouter.ai/api/v1/chat/completions") {
        const body = JSON.parse(String(init?.body));
        world.bodies.push(body);
        world.models.push(body.model);
        const next = world.replies.shift();
        return next ? next(body.model) : new Response("none", { status: 500 });
      }
      const gemini = /^\/v1beta\/models\/([^:]+):generateContent$/.exec(url.pathname);
      if (url.origin === "https://generativelanguage.googleapis.com" && gemini) {
        const body = JSON.parse(String(init?.body));
        (world.gemini ??= []).push({
          model: gemini[1],
          key: new Headers(init?.headers).get("x-goog-api-key"),
          body,
        });
        world.models.push(gemini[1]);
        const next = world.replies.shift();
        return next ? next(gemini[1]) : new Response("none", { status: 500 });
      }
      throw new Error(`unexpected fetch ${url.href}`);
    }) as typeof fetch;
    try {
      await run();
    } finally {
      globalThis.fetch = realFetch;
      for (const [k, v] of Object.entries(saved)) {
        if (v === undefined) Deno.env.delete(k);
        else Deno.env.set(k, v);
      }
    }
  };
}

const SHEET = {
  header: { teacher: "بن علي", subject: "علوم", price: "1500 دج", time: "السبت 14:00", group: "1" },
  dates: ["08/11/2026", "??", "01/11/2026"],
  students: [
    {
      name: "أحمد بلقاسم",
      phone: "0550 12 34 56",
      registration_paid: true,
      transport: false,
      transport_amount: "500",
      paid_sessions: 2,
      attendance: ["غ", "present", "✓"],
    },
    { name: " ", phone: "", attendance: [] },
    { name: "سارة مراد", phone: "", attendance: ["none", "none"] },
  ],
};

const reply = (content: string) => () => Response.json({ choices: [{ message: { content } }] });

function request(body: Record<string, unknown>, token = "school-jwt"): Request {
  return new Request("https://directory/functions/v1/read-attendance-sheet", {
    method: "POST",
    headers: { Authorization: `Bearer ${token}`, "Content-Type": "application/json" },
    body: JSON.stringify(body),
  });
}

const valid = { school_url: SCHOOL, mime: "image/jpeg", image: IMAGE, today: "2026-12-07" };

Deno.test("normalizeDate: dd/mm/yyyy وdd/mm وISO وغير الصالح", () => {
  equal(normalizeDate("08/11/2026", "2026-12-07"), "2026-11-08", "dd/mm/yyyy");
  equal(normalizeDate("8-11-26", "2026-12-07"), "2026-11-08", "سنة بخانتين");
  equal(normalizeDate("08/11", "2026-12-07"), "2026-11-08", "بلا سنة");
  equal(normalizeDate("20/12", "2026-12-07"), "2025-12-20", "بلا سنة بعد اليوم ← السنة السابقة");
  equal(normalizeDate("2026-11-08", "2026-12-07"), "2026-11-08", "ISO");
  equal(normalizeDate("31/02/2026", "2026-12-07"), null, "يوم غير موجود");
  equal(normalizeDate("غ", "2026-12-07"), null, "نص");
});

Deno.test("normalizeSheet: تواريخ مرتبة دون عمود غير مقروء، وهاتف بالأرقام، ونقل من مبلغه", () => {
  const sheet = normalizeSheet(SHEET, "2026-12-07");
  equal(sheet.dates, ["2026-11-01", "2026-11-08"], "dates");
  equal(sheet.students.length, 2, "الصف بلا اسم يُتجاهل");
  const [ahmed, sara] = sheet.students;
  equal(ahmed.phone, "0550123456", "phone");
  equal(ahmed.attendance, ["present", "absent"], "حضور العمودين المقروءين بترتيب التاريخ");
  assert(ahmed.registration_paid && ahmed.transport, "registration and transport");
  equal(ahmed.transport_amount, 500, "transport amount");
  equal(ahmed.paid_sessions, 2, "paid sessions");
  equal(sara.attendance, ["none", "none"], "خانة ناقصة = none");
  equal(sheet.header.price, 1500, "price");
});

Deno.test("extractJson: كائن داخل نص أو علامات ```", () => {
  equal(extractJson('هذه النتيجة:\n```json\n{"a":1}\n```'), { a: 1 }, "fenced");
  let failed = false;
  try {
    extractJson("لا شيء");
  } catch (error) {
    failed = error instanceof SyntaxError;
  }
  assert(failed, "no json → SyntaxError");
});

Deno.test(
  "handle: عامل مدرسة مسجَّلة يقرأ الورقة، والنموذج يرى الصورة",
  (() => {
    const world: World = {
      schools: { [SCHOOL]: "sb_publishable_school" },
      role: "worker",
      replies: [reply("```json\n" + JSON.stringify(SHEET) + "\n```")],
      models: [],
      bodies: [],
    };
    return withWorld(world, async () => {
      const response = await handle(request(valid));
      equal(response.status, 200, "status");
      const sheet = await response.json();
      equal(sheet.dates, ["2026-11-01", "2026-11-08"], "dates");
      equal(world.models, ["vision/a:free"], "النموذج المضبوط أولاً");
      const content = (world.bodies[0].messages as { content: { type: string; image_url?: { url: string } }[] }[])[0]
        .content;
      equal(content[1].image_url?.url, `data:image/jpeg;base64,${IMAGE}`, "image data url");
    });
  })(),
);

Deno.test(
  "handle: زحام النموذج الأول يجرّب openrouter/free",
  (() => {
    const world: World = {
      schools: { [SCHOOL]: "sb_publishable_school" },
      role: "owner",
      replies: [() => new Response("busy", { status: 429 }), reply(JSON.stringify(SHEET))],
      models: [],
      bodies: [],
    };
    return withWorld(world, async () => {
      const response = await handle(request(valid));
      equal(response.status, 200, "status");
      equal(world.models, ["vision/a:free", "openrouter/free"], "chain");
    });
  })(),
);

Deno.test(
  "handle: يرفض مدرسة غير مسجّلة وأستاذاً وجلسة غير صالحة وطلباً ناقصاً",
  (() => {
    const world: World = {
      schools: { [SCHOOL]: "sb_publishable_school" },
      role: "teacher",
      replies: [],
      models: [],
      bodies: [],
    };
    return withWorld(world, async () => {
      const other = { ...valid, school_url: "https://zzzzzzzzzzzzzzzzzzzz.supabase.co" };
      equal((await handle(request(other))).status, 403, "unknown school");
      equal((await handle(request(valid))).status, 403, "teacher");
      equal((await handle(request(valid, "stolen"))).status, 401, "bad token");
      equal((await handle(request({ ...valid, mime: "application/pdf" }))).status, 400, "mime");
      equal((await handle(request({ ...valid, school_url: "http://evil" }))).status, 400, "url");
      equal(world.models.length, 0, "لا استدعاء للنموذج");
    });
  })(),
);

const geminiReply = (text: string) => () =>
  Response.json({
    candidates: [{ content: { role: "model", parts: [{ text: "أفكّر…", thought: true }, { text }] } }],
  });

Deno.test("geminiModel: الافتراضي gemini-2.5-flash، ويُقبل اسم Gemini سليم فقط", () => {
  equal(DEFAULT_GEMINI_MODEL, "gemini-2.5-flash", "default");
  equal(geminiModel(undefined), "gemini-2.5-flash", "unset");
  equal(geminiModel(" gemini-2.5-pro "), "gemini-2.5-pro", "pro");
  equal(geminiModel("openrouter/free"), "gemini-2.5-flash", "not gemini");
  equal(geminiModel("gemini-x/../../evil"), "gemini-2.5-flash", "path");
});

Deno.test(
  "handle: بمفتاح Gemini تُقرأ الورقة بـgemini-2.5-flash وحده بإخراج JSON مقيّد ولا يُستدعى OpenRouter",
  (() => {
    const world: World = {
      schools: { [SCHOOL]: "sb_publishable_school" },
      role: "owner",
      replies: [geminiReply(JSON.stringify(SHEET))],
      models: [],
      bodies: [],
      env: { GEMINI_API_KEY: "gemini-key" },
    };
    return withWorld(world, async () => {
      const response = await handle(request(valid));
      equal(response.status, 200, "status");
      const sheet = await response.json();
      equal(sheet.dates, ["2026-11-01", "2026-11-08"], "dates");
      equal(sheet.students[0].attendance, ["present", "absent"], "جزء التفكير لا يُقرأ");
      equal(world.bodies.length, 0, "لا OpenRouter");
      const call = world.gemini![0];
      equal(call.model, "gemini-2.5-flash", "model");
      equal(call.key, "gemini-key", "key header");
      const parts = (call.body.contents as { parts: Record<string, unknown>[] }[])[0].parts;
      equal(parts[0], { inline_data: { mime_type: "image/jpeg", data: IMAGE } }, "الصورة أولاً");
      assert(typeof parts[1].text === "string", "ثم التعليمات");
      const config = call.body.generationConfig as Record<string, unknown>;
      equal(config.responseMimeType, "application/json", "json");
      equal(config.temperature, 0, "temperature");
      assert(typeof config.responseSchema === "object", "schema");
    });
  })(),
);

Deno.test(
  "handle: زحام Gemini العابر يُعاد مرة، والرفض لا يُعاد",
  (() => {
    const world: World = {
      schools: { [SCHOOL]: "sb_publishable_school" },
      role: "worker",
      replies: [
        () => new Response("overloaded", { status: 503 }),
        geminiReply(JSON.stringify(SHEET)),
        () => new Response("bad key", { status: 400 }),
      ],
      models: [],
      bodies: [],
      env: { GEMINI_API_KEY: "gemini-key", GEMINI_MODEL: "gemini-2.5-flash" },
    };
    return withWorld(world, async () => {
      equal((await handle(request(valid))).status, 200, "retry after 503");
      equal(world.models, ["gemini-2.5-flash", "gemini-2.5-flash"], "مرتان");
      const rejected = await handle(request(valid));
      equal(rejected.status, 502, "rejected");
      equal((await rejected.json()).error, "model_rejected", "code");
      equal(world.models.length, 3, "لا إعادة بعد الرفض");
    });
  })(),
);

Deno.test(
  "handle: دون أي مفتاح نموذج: القراءة غير مهيّأة",
  (() => {
    const world: World = { schools: {}, role: "owner", replies: [], models: [], bodies: [] };
    return withWorld(world, async () => {
      Deno.env.delete("LLM_API_KEY");
      const response = await handle(request(valid));
      equal(response.status, 503, "status");
      equal((await response.json()).error, "reader_not_configured", "code");
    });
  })(),
);
