import {
  copiesExample,
  DEFAULT_GEMINI_MODEL,
  extractJson,
  GEMINI_BASE_URL,
  geminiBody,
  geminiModels,
  handle,
  latinDigits,
  mark,
  MAX_BODY_BYTES,
  normalizeDate,
  normalizeSheet,
  paymentDate,
  PROMPT,
  USER_LINE,
  userLine,
} from "./index.ts";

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
  /** طلبات Gemini الأصلية: النموذج من المسار، والرابط كاملاً، والترويستان، والجسم. */
  gemini?: {
    model: string;
    url: string;
    key: string | null;
    auth: string | null;
    body: Record<string, unknown>;
  }[];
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
      const native = /^\/v1beta\/models\/([^:/]+):generateContent$/.exec(url.pathname);
      if (url.origin === "https://generativelanguage.googleapis.com" && native) {
        const body = JSON.parse(String(init?.body));
        const headers = new Headers(init?.headers);
        const model = decodeURIComponent(native[1]);
        (world.gemini ??= []).push({
          model,
          url: url.href,
          key: headers.get("x-goog-api-key"),
          auth: headers.get("authorization"),
          body,
        });
        world.models.push(model);
        const next = world.replies.shift();
        return next ? next(model) : new Response("none", { status: 500 });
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
      const messages = world.bodies[0].messages as { role: string; content: unknown }[];
      equal(messages.map((m) => m.role), ["system", "user"], "system ثم user");
      equal(messages[0].content, PROMPT, "البرومت في system");
      const content = messages[1].content as { type: string; text?: string; image_url?: { url: string } }[];
      equal(content[0].text, USER_LINE, "سطر المستخدم");
      equal(content[1].image_url?.url, `data:image/jpeg;base64,${IMAGE}`, "image data url");
      equal(world.bodies[0].max_tokens, 6000, "OpenRouter max_tokens");
      assert(!("response_format" in world.bodies[0]), "لا حقول Gemini في OpenRouter");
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

const GEMINI_ENV = { GEMINI_API_KEY: "gemini-key" };

const FLASH = "gemini-3.5-flash-lite";
const LITE = "gemini-3.1-flash-lite";
const THIRD = "gemini-3-flash-preview";

Deno.test("geminiModels: المضبوط أولاً ثم النماذج السريعة الثلاثة دائماً، وخمسة على الأكثر", () => {
  equal(DEFAULT_GEMINI_MODEL, `${FLASH},${LITE},${THIRD}`, "default");
  equal(geminiModels(undefined), [FLASH, LITE, THIRD], "unset");
  equal(geminiModels("  "), [FLASH, LITE, THIRD], "empty");
  equal(
    geminiModels("gemini-2.5-flash, gemini-2.5-flash-lite"),
    ["gemini-2.5-flash", "gemini-2.5-flash-lite", FLASH, LITE, THIRD],
    "متغير قديم: البدائل بعده",
  );
  equal(geminiModels(`${LITE}`), [LITE, FLASH, THIRD], "دون تكرار");
  equal(geminiModels("a,b,c,d"), ["a", "b", FLASH, LITE, THIRD], "الافتراضية لا تُحذف");
  equal(GEMINI_BASE_URL, "https://generativelanguage.googleapis.com/v1beta", "base url");
});

Deno.test("geminiBody: thinkingLevel minimal لـGemini 3 وما بعده، وميزانية 1024 لـgemini-2.x", () => {
  const thinking = (model: string) =>
    (geminiBody("data:image/jpeg;base64,AAAA", true, model).generationConfig as Record<string, unknown>)
      .thinkingConfig;
  equal(thinking(FLASH), { thinkingLevel: "minimal" }, "3.5");
  equal(thinking("gemini-flash-latest"), { thinkingLevel: "minimal" }, "latest");
  equal(thinking("gemini-2.5-flash"), { thinkingBudget: 1024 }, "2.5");
  const plain = geminiBody("data:image/jpeg;base64,AAAA", false, FLASH).generationConfig as Record<string, unknown>;
  assert(!("thinkingConfig" in plain), "دون اختياري");
});

Deno.test("latinDigits وmark وpaymentDate: أرقام عربية وفارسية، و✔ وv حضور", () => {
  equal(latinDigits("٠٥٥٠١٢٣٤٥٦"), "0550123456", "arabic");
  equal(latinDigits("۰۶۶۱"), "0661", "persian");
  for (const value of ["✓", "✔", "√", "v", "V", "P", "present"]) equal(mark(value), "present", value);
  for (const value of ["غ", "A", "abs", "x"]) equal(mark(value), "absent", value);
  equal(mark(""), "none", "empty");
  equal(paymentDate("٠٦/١٢"), "06/12", "arabic pay date");
  equal(paymentDate("6-12-2026"), "06/12", "with year");
  equal(paymentDate("32/12"), "", "invalid");
  equal(paymentDate(null), "", "missing");
});

Deno.test("normalizeSheet: أرقام عربية في الهاتف والتاريخ والمبلغ، وحصص مجانية وتاريخ دفع", () => {
  const sheet = normalizeSheet(
    {
      header: { price: "١٥٠٠" },
      dates: ["٠٨/١١/٢٠٢٦"],
      students: [{
        name: "تلميذ",
        phone: "٠٦٦١ ٢٣ ٤٥ ٦٧",
        transport_amount: "٥٠٠",
        payment_date: "08/11",
        paid_sessions: "٢",
        free_sessions: 3,
        attendance: ["✔"],
      }, { name: "آخر", free_sessions: 999, attendance: [] }],
    },
    "2026-12-07",
  );
  equal(sheet.dates, ["2026-11-08"], "date");
  equal(sheet.header.price, 1500, "price");
  const [first, second] = sheet.students;
  equal(first.phone, "0661234567", "phone");
  equal(first.transport_amount, 500, "transport");
  equal(first.paid_sessions, 2, "paid");
  equal(first.free_sessions, 3, "free");
  equal(first.payment_date, "08/11", "pay date");
  equal(first.attendance, ["present"], "✔");
  equal(second.free_sessions, 40, "حدّ أعلى");
  equal(second.payment_date, "", "no pay date");
});

Deno.test("copiesExample: رقمان من أرقام المثال أو ثلاثة أسماء", () => {
  assert(copiesExample('{"phone":"0600000001"},{"phone":"0600000002"}'), "two phones");
  assert(!copiesExample('{"phone":"0600000001"}'), "one phone");
  assert(copiesExample("يوسف بن عمر، مريم حداد، أنس مزيان"), "three names");
  assert(!copiesExample("يوسف بن عمر، مريم حداد"), "two names");
});

/** ردّ generateContent: جزء تفكير يُتجاهل ثم النص، و[finishReason] للمرشّح. */
const geminiReply = (text: string, finishReason = "STOP") => () =>
  Response.json({
    candidates: [{
      content: { role: "model", parts: [{ text: '{"students":[]}', thought: true }, { text }] },
      finishReason,
    }],
  });

const AQ_KEY = "AQ.gemini-sentinel-key";

Deno.test(
  "handle: بمفتاح Gemini تُقرأ الورقة بالواجهة الأصلية والترويسة x-goog-api-key ولا يُستدعى OpenRouter",
  (() => {
    const world: World = {
      schools: { [SCHOOL]: "sb_publishable_school" },
      role: "owner",
      replies: [geminiReply(JSON.stringify(SHEET))],
      models: [],
      bodies: [],
      env: { GEMINI_API_KEY: AQ_KEY },
    };
    return withWorld(world, async () => {
      const response = await handle(request(valid));
      equal(response.status, 200, "status");
      const sheet = await response.json();
      equal(sheet.dates, ["2026-11-01", "2026-11-08"], "dates");
      equal(sheet.students[0].attendance, ["present", "absent"], "جزء التفكير لا يُقرأ");
      equal(world.bodies.length, 0, "لا OpenRouter");
      const call = world.gemini![0];
      equal(
        call.url,
        "https://generativelanguage.googleapis.com/v1beta/models/gemini-3.5-flash-lite:generateContent",
        "url بلا مفتاح",
      );
      equal(call.key, AQ_KEY, "x-goog-api-key");
      equal(call.auth, null, "لا Authorization");
      equal(call.body.systemInstruction, { parts: [{ text: PROMPT }] }, "البرومت في systemInstruction");
      equal(
        call.body.contents,
        [{ role: "user", parts: [{ text: USER_LINE }, { inlineData: { mimeType: "image/jpeg", data: IMAGE } }] }],
        "السطر ثم الصورة inlineData",
      );
      equal(
        call.body.generationConfig,
        {
          temperature: 0,
          maxOutputTokens: 8000,
          responseMimeType: "application/json",
          thinkingConfig: { thinkingLevel: "minimal" },
        },
        "generationConfig",
      );
      assert(!("model" in call.body) && !("messages" in call.body), "لا حقول OpenAI");
    });
  })(),
);

Deno.test(
  "handle: رفض Google لـresponseMimeType يُعاد مرة دون الحقلين الاختياريين",
  (() => {
    const world: World = {
      schools: { [SCHOOL]: "sb_publishable_school" },
      role: "worker",
      replies: [
        () =>
          Response.json(
            {
              error: {
                code: 400,
                message: "Invalid JSON payload received. Unknown name \"thinkingConfig\"",
                status: "INVALID_ARGUMENT",
              },
            },
            { status: 400 },
          ),
        geminiReply(JSON.stringify(SHEET)),
      ],
      models: [],
      bodies: [],
      env: GEMINI_ENV,
    };
    return withWorld(world, async () => {
      equal((await handle(request(valid))).status, 200, "status");
      const [first, second] = world.gemini!;
      const config = (call: { body: Record<string, unknown> }) => call.body.generationConfig as Record<string, unknown>;
      assert("responseMimeType" in config(first) && "thinkingConfig" in config(first), "الأول بالحقلين");
      equal(config(second), { temperature: 0, maxOutputTokens: 8000 }, "الثاني دونهما");
      equal(world.models, [FLASH, FLASH], "النموذج نفسه");
    });
  })(),
);

Deno.test(
  "handle: رفض آخر بـ400 لا يُعاد بالنموذج نفسه",
  (() => {
    const invalid = () =>
      Response.json({ error: { code: 400, message: "API key not valid", status: "INVALID_ARGUMENT" } }, {
        status: 400,
      });
    const world: World = {
      schools: { [SCHOOL]: "sb_publishable_school" },
      role: "worker",
      replies: [invalid, invalid, invalid],
      models: [],
      bodies: [],
      env: GEMINI_ENV,
    };
    return withWorld(world, async () => {
      const response = await handle(request(valid));
      equal(response.status, 502, "status");
      equal((await response.json()).error, "model_rejected", "code");
      equal(world.models, [FLASH, LITE, THIRD], "مرة لكل نموذج");
    });
  })(),
);

Deno.test(
  "handle: نفاد حصة اليوم يجرّب النموذج التالي، ثم model_daily_quota",
  (() => {
    const daily = () =>
      Response.json(
        {
          error: {
            code: 429,
            message: "Quota exceeded for metric: GenerateRequestsPerDayPerProjectPerModel-FreeTier",
            status: "RESOURCE_EXHAUSTED",
          },
        },
        { status: 429 },
      );
    const world: World = {
      schools: { [SCHOOL]: "sb_publishable_school" },
      role: "owner",
      replies: [daily, geminiReply(JSON.stringify(SHEET)), daily, daily],
      models: [],
      bodies: [],
      env: { GEMINI_API_KEY: AQ_KEY, GEMINI_MODEL: FLASH },
    };
    return withWorld(world, async () => {
      equal((await handle(request(valid))).status, 200, "التالي نجح");
      equal(world.models, [FLASH, LITE], "chain");
      world.replies.push(daily);
      const response = await handle(request(valid));
      equal(response.status, 429, "status");
      equal((await response.json()).error, "model_daily_quota", "code");
    });
  })(),
);

Deno.test(
  "handle: زحام الدقيقة model_rate_limited، والردّ المنسوخ من المثال لا يُقبل",
  (() => {
    const copied = {
      ...SHEET,
      students: [
        { name: "يوسف بن عمر", phone: "0600000001", attendance: [] },
        { name: "مريم حداد", phone: "0600000002", attendance: [] },
      ],
    };
    const world: World = {
      schools: { [SCHOOL]: "sb_publishable_school" },
      role: "owner",
      replies: [
        () => new Response("RESOURCE_EXHAUSTED per minute", { status: 429 }),
        () => new Response("RESOURCE_EXHAUSTED per minute", { status: 429 }),
        () => new Response("RESOURCE_EXHAUSTED per minute", { status: 429 }),
        geminiReply(JSON.stringify(copied)),
        geminiReply(JSON.stringify(copied)),
        geminiReply(JSON.stringify(copied)),
      ],
      models: [],
      bodies: [],
      env: GEMINI_ENV,
    };
    return withWorld(world, async () => {
      const busy = await handle(request(valid));
      equal(busy.status, 429, "busy");
      equal((await busy.json()).error, "model_rate_limited", "rate code");
      const bad = await handle(request(valid));
      equal(bad.status, 502, "copied");
      equal((await bad.json()).error, "model_bad_response", "copied code");
    });
  })(),
);

Deno.test(
  "handle: انتهاء غير STOP أو حجب أو غياب المرشّح ردّ لا يُقرأ، ويُجرَّب النموذج التالي",
  (() => {
    const world: World = {
      schools: { [SCHOOL]: "sb_publishable_school" },
      role: "owner",
      replies: [
        geminiReply(JSON.stringify(SHEET).slice(0, 80), "MAX_TOKENS"),
        () => Response.json({ promptFeedback: { blockReason: "SAFETY" } }),
        () => Response.json({ candidates: [] }),
        geminiReply(JSON.stringify(SHEET)),
      ],
      models: [],
      bodies: [],
      env: GEMINI_ENV,
    };
    return withWorld(world, async () => {
      const failed = await handle(request(valid));
      equal(failed.status, 502, "كلها فشلت");
      equal((await failed.json()).error, "model_bad_response", "code");
      equal(world.models, [FLASH, LITE, THIRD], "التالي بعد كل فشل");
      equal((await handle(request(valid))).status, 200, "ثم ردّ سليم");
    });
  })(),
);

Deno.test(
  "handle: نموذج أوقفته Google (404) أو مزدحم (503) يُتجاوز إلى التالي",
  (() => {
    const retired = () =>
      Response.json({
        error: {
          code: 404,
          message: "This model models/gemini-2.5-flash is no longer available to new users.",
          status: "NOT_FOUND",
        },
      }, { status: 404 });
    const busy = () =>
      Response.json({ error: { code: 503, message: "high demand", status: "UNAVAILABLE" } }, { status: 503 });
    const world: World = {
      schools: { [SCHOOL]: "sb_publishable_school" },
      role: "owner",
      replies: [retired, busy, geminiReply(JSON.stringify(SHEET))],
      models: [],
      bodies: [],
      env: { GEMINI_API_KEY: AQ_KEY, GEMINI_MODEL: "gemini-2.5-flash" },
    };
    return withWorld(world, async () => {
      equal((await handle(request(valid))).status, 200, "status");
      equal(world.models, ["gemini-2.5-flash", FLASH, LITE], "chain");
    });
  })(),
);

Deno.test("userLine: عدد حصص الدورة يُضاف إلى السطر، والقيم الشاذة تُهمل", () => {
  equal(userLine(), USER_LINE, "دونه");
  for (const bad of [0, -1, 2.5, 41]) equal(userLine(bad), USER_LINE, `bad ${bad}`);
  const line = userLine(8);
  assert(line.startsWith(USER_LINE) && line.includes("8") && line.includes("paid_sessions"), line);
  assert(PROMPT.includes("فقد يزيد paid_sessions على عدد dates"), "قاعدة الأعمدة بلا تاريخ");
});

Deno.test(
  "handle: sessions من التطبيق يصل إلى سطر user، وpaid_sessions قد يزيد على dates",
  (() => {
    const eight = {
      ...SHEET,
      students: SHEET.students.map((s: Record<string, unknown>) => ({ ...s, paid_sessions: 8 })),
    };
    const world: World = {
      schools: { [SCHOOL]: "sb_publishable_school" },
      role: "owner",
      replies: [geminiReply(JSON.stringify(eight))],
      models: [],
      bodies: [],
      env: { GEMINI_API_KEY: AQ_KEY },
    };
    return withWorld(world, async () => {
      const response = await handle(request({ ...valid, sessions: 8 }));
      equal(response.status, 200, "status");
      const sheet = await response.json();
      equal(sheet.dates.length, 2, "تاريخان فقط");
      equal(sheet.students[0].paid_sessions, 8, "ثمان حصص مدفوعة");
      const parts = (world.gemini![0].body.contents as { parts: { text?: string }[] }[])[0].parts;
      equal(parts[0].text, userLine(8), "السطر بعدد الحصص");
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

/** جسم كبير يُولَّد قطعة قطعة: كم سُحب منه؟ */
function heavyBody(pulled: { bytes: number }, total: number): ReadableStream<Uint8Array> {
  const chunk = new TextEncoder().encode(" ".repeat(16_384));
  return new ReadableStream<Uint8Array>({
    pull(controller) {
      if (pulled.bytes >= total) return controller.close();
      pulled.bytes += chunk.length;
      controller.enqueue(chunk);
    },
  }, { highWaterMark: 0 });
}

Deno.test(
  "handle: دون جلسة لا يُقرأ الجسم، والجسم يُقرأ إلى حدّه فقط",
  (() => {
    const world: World = {
      schools: { [SCHOOL]: "sb_publishable_school" },
      role: "owner",
      replies: [],
      models: [],
      bodies: [],
    };
    return withWorld(world, async () => {
      const send = (headers: Record<string, string>, pulled: { bytes: number }) =>
        handle(
          new Request("https://directory/functions/v1/read-attendance-sheet", {
            method: "POST",
            headers,
            body: heavyBody(pulled, 40_000_000),
          }),
        );
      const none = { bytes: 0 };
      equal((await send({}, none)).status, 401, "no session");
      equal(none.bytes, 0, "bytes read without a session");
      const large = { bytes: 0 };
      const response = await send({ Authorization: "Bearer school-jwt" }, large);
      equal(response.status, 413, "too large");
      equal((await response.json()).error, "image_too_large", "code");
      assert(large.bytes < MAX_BODY_BYTES + 100_000, `${large.bytes} bytes were read`);
      equal(world.models.length, 0, "لا استدعاء للنموذج");
    });
  })(),
);

Deno.test(
  "handle: الهوية تُفحص عند مدرسة مسجّلة وحدها، ولا يُسأل خادم آخر ولا النموذج قبلها",
  (() => {
    const world: World = {
      schools: { [SCHOOL]: "sb_publishable_school" },
      role: "owner",
      replies: [],
      models: [],
      bodies: [],
    };
    return withWorld(world, async () => {
      // خادم الاختبار يرمي عند أي عنوان غير متوقع: مدرسة غير مسجّلة لا يصلها طلب ولا رمز الجلسة.
      const other = "https://zzzzzzzzzzzzzzzzzzzz.supabase.co";
      equal((await handle(request({ ...valid, school_url: other }))).status, 403, "unknown school");
      for (
        const url of [
          "https://abcdefghijklmnopqrst.supabase.co.example.com",
          "https://abcdefghijklmnopqrst.supabase.co@example.com",
          "https://abcdefghijklmnopqrst.supabase.co/path",
          "http://abcdefghijklmnopqrst.supabase.co",
          "https://127.0.0.1",
        ]
      ) {
        equal((await handle(request({ ...valid, school_url: url }))).status, 400, url);
      }
      equal((await handle(request(valid, "stolen"))).status, 401, "bad session");
      equal(world.models.length, 0, "لا استدعاء للنموذج");
    });
  })(),
);

Deno.test("handle: رفض المزوّد يصل رمزاً لا نصاً، ولا يُسجَّل نصّه ولا المفتاح", async () => {
  const key = "AIza-sentinel-key";
  const world: World = {
    schools: { [SCHOOL]: "sb_publishable_school" },
    role: "owner",
    env: { GEMINI_API_KEY: key },
    replies: Array.from({ length: 6 }, () => () =>
      Response.json({ error: { status: "PERMISSION_DENIED", message: `raw detail ${key}` } }, { status: 403 })),
    models: [],
    bodies: [],
  };
  const logged: string[] = [];
  const original = console.error;
  console.error = (...args: unknown[]) => {
    logged.push(args.map(String).join(" "));
  };
  try {
    await withWorld(world, async () => {
      const response = await handle(request(valid));
      const text = await response.text();
      equal(response.status, 502, "status");
      equal(text, JSON.stringify({ error: "model_rejected" }), "body");
    })();
  } finally {
    console.error = original;
  }
  const log = logged.join("\n");
  assert(!log.includes(key) && !log.includes("raw detail"), "the provider's text or the key was logged");
});
