import { allowedOrigin, withCors } from "./accounts.ts";
import { forbiddenCall, MAX_ATTEMPTS, MAX_GUESSES, tooManyGuesses, useCount, wrongGuess } from "./limits.ts";
import { handle as assistant } from "../assistant/index.ts";
import { handle as changeLogin } from "../change-login/index.ts";
import { handle as provision } from "../provision-account/index.ts";
import { handle as readSheet } from "../read-attendance-sheet/index.ts";
import { handle as resetSchool } from "../reset-school/index.ts";

function assert(condition: boolean, message: string): void {
  if (!condition) throw new Error(message);
}

const SCHOOL = "https://abcdefghijklmnopqrst.supabase.co";
const LIMITS = { url: SCHOOL, key: "sb_secret_test" };

type Event = { kind: string; account: string | null; detail: Record<string, unknown> };
type Platform = { counts: Map<string, number>; events: Event[]; passwords: number; asked: number; keys: Set<string | null> };

/** خادم المدرسة: عدّاد server_count وسجل الأحداث كما في الترحيل، وجلسة حساب بدور [role]. [missing]: لم يصله الترحيل. */
async function withPlatform(role: string, run: (p: Platform) => Promise<void>, missing = false): Promise<void> {
  const p: Platform = { counts: new Map(), events: [], passwords: 0, asked: 0, keys: new Set() };
  const original = globalThis.fetch;
  const env: Record<string, string> = {
    SUPABASE_URL: SCHOOL,
    SUPABASE_PUBLISHABLE_KEYS: JSON.stringify({ default: "sb_publishable_test" }),
    SUPABASE_SECRET_KEYS: JSON.stringify({ default: LIMITS.key }),
    LLM_API_KEY: "test-key",
    LLM_BASE_URL: "https://model.example/v1",
    LLM_MODEL: "test/model",
  };
  for (const [name, value] of Object.entries(env)) Deno.env.set(name, value);
  Deno.env.delete("GEMINI_API_KEY");
  globalThis.fetch = ((input: string | URL | Request, init?: RequestInit) => {
    const url = new URL(input instanceof Request ? input.url : String(input));
    const body = typeof init?.body === "string" ? JSON.parse(init.body) : {};
    const answer = (value: unknown, status = 200) => Promise.resolve(Response.json(value, { status }));
    if (url.pathname.startsWith("/rest/v1/rpc/server_")) {
      if (missing) return answer({ code: "PGRST202" }, 404);
      p.keys.add(new Headers(init?.headers).get("apikey"));
      if (url.pathname.endsWith("server_security_event")) {
        p.events.push({ kind: body.p_kind, account: body.p_account, detail: body.p_detail });
        return Promise.resolve(new Response(null, { status: 204 }));
      }
      const used = (p.counts.get(body.p_key) ?? 0) + body.p_add;
      p.counts.set(body.p_key, used);
      return answer(used);
    }
    if (url.pathname === "/auth/v1/user") return answer({ id: "caller-1", email: "0550123456@school.local" });
    if (url.pathname === "/rest/v1/user_accounts") return answer([{ id: "caller-1", role, entity_id: "e1" }]);
    if (url.pathname === "/rest/v1/workers") return answer([{ permissions: "{}" }]);
    if (url.pathname === "/rest/v1/schools") return answer([{ publishable_key: "sb_publishable_test" }]);
    if (url.pathname === "/auth/v1/token") {
      p.passwords++;
      return answer({ error_code: "invalid_credentials" }, 400);
    }
    if (url.hostname === "model.example") {
      p.asked++;
      return answer({ choices: [{ message: { role: "assistant", content: "{}" }, finish_reason: "stop" }] });
    }
    return answer({}, 500);
  }) as typeof fetch;
  try {
    await run(p);
  } finally {
    globalThis.fetch = original;
  }
}

const post = (body: unknown): Request =>
  new Request("https://functions.example/f", {
    method: "POST",
    headers: { Authorization: "Bearer user-jwt", "Content-Type": "application/json" },
    body: JSON.stringify(body),
  });
const errorOf = async (response: Response) => (await response.json()).error;

const guessLogin = () => changeLogin(post({ new_email: "0661234567@school.local", current_password: "Wrong-Sentinel" }));
const guessReset = () => resetSchool(post({ current_password: "Wrong-Sentinel", confirm: "RESET-SCHOOL" }));
const ask = (role: string) => assistant(post({ role, messages: [{ role: "user", content: "سؤال" }], tools: [] }));

Deno.test("only the school's web app and its previews may read a reply", () => {
  Deno.env.delete("WEB_ORIGINS");
  for (const origin of ["https://school-apps.pages.dev", "https://1a2b3c4d.school-apps.pages.dev"]) {
    assert(allowedOrigin(origin), origin);
  }
  const others = [
    null,
    "",
    "null",
    "https://evil.example",
    "http://school-apps.pages.dev",
    "https://school-apps.pages.dev.evil.example",
    "https://evilschool-apps.pages.dev",
    "https://a.b.school-apps.pages.dev",
    "https://school-apps.pages.dev:8443",
  ];
  for (const origin of others) assert(!allowedOrigin(origin), String(origin));
  Deno.env.set("WEB_ORIGINS", "https://ecole.example/, http://plain.example");
  assert(allowedOrigin("https://ecole.example"), "a site named in WEB_ORIGINS");
  assert(!allowedOrigin("http://plain.example"), "https only");
  Deno.env.delete("WEB_ORIGINS");
});

Deno.test("a browser gets the allow header for a known site only, and every function sends it through withCors", async () => {
  for (const [origin, expected] of [["https://school-apps.pages.dev", "https://school-apps.pages.dev"], ["https://evil.example", null]]) {
    for (const method of ["OPTIONS", "POST"]) {
      const response = await withCors(changeLogin)(
        new Request("https://functions.example/f", { method, headers: { origin: origin! } }),
      );
      assert(response.headers.get("Access-Control-Allow-Origin") === expected, `${method} ${origin}`);
      assert(response.headers.get("Vary") === "Origin", "caches keep the sites apart");
      assert(response.headers.get("Access-Control-Allow-Credentials") === null, "no cookies");
      await response.body?.cancel();
    }
  }
  const native = await withCors(changeLogin)(new Request("https://functions.example/f", { method: "POST" }));
  assert(native.status === 401 && !native.headers.has("Access-Control-Allow-Origin"), "phone and desktop apps");
  await native.body?.cancel();

  const folder = new URL("..", import.meta.url);
  for await (const entry of Deno.readDir(folder)) {
    if (!entry.isDirectory || entry.name === "_shared") continue;
    const source = await Deno.readTextFile(new URL(`${entry.name}/index.ts`, folder));
    assert(!source.includes('"*"'), `${entry.name}: no wildcard`);
    if (source.includes('"OPTIONS"')) assert(source.includes("Deno.serve(withCors(handle))"), entry.name);
  }
  assert(!(await Deno.readTextFile(new URL("accounts.ts", import.meta.url))).includes('Allow-Origin": "*"'), "no wildcard");
});

Deno.test("five wrong passwords close the current password check, in both functions, and are recorded once", async () => {
  await withPlatform("owner", async (p) => {
    for (let i = 0; i < 3; i++) assert(await errorOf(await guessLogin()) === "wrong_password", `guess ${i}`);
    for (let i = 0; i < 2; i++) assert(await errorOf(await guessReset()) === "wrong_password", `reset guess ${i}`);
    assert(p.passwords === MAX_GUESSES, "each was checked");
    for (const attempt of [guessLogin, guessReset, guessLogin]) {
      const response = await attempt();
      assert(response.status === 429 && await errorOf(response) === "too_many_attempts", "closed");
    }
    assert(p.passwords === MAX_GUESSES, "no password is checked after that");
    assert(p.events.length === 1 && p.events[0].kind === "password_guessing", "one event");
    assert(p.events[0].account === "caller-1", "with its account");
    assert(!JSON.stringify(p.events).includes("Sentinel"), "and never the password");
    assert([...p.keys].every((key) => key === LIMITS.key), "counted with the server key only");
  });
});

Deno.test("many wrong passwords sent at the same moment do not get past the limit", async () => {
  await withPlatform("owner", async (p) => {
    const answers = await Promise.all(Array.from({ length: 60 }, guessLogin));
    const refused = answers.filter((response) => response.status === 429).length;
    await Promise.all(answers.map((response) => response.body?.cancel()));
    assert(p.passwords <= MAX_ATTEMPTS && refused >= 60 - MAX_ATTEMPTS, `${p.passwords} were checked`);
    assert(p.events.length === 1, "one event");
  });
});

Deno.test("a server without the counters works as before", async () => {
  await withPlatform("owner", async (p) => {
    for (let i = 0; i < 8; i++) assert(await errorOf(await guessLogin()) === "wrong_password", "still answers");
    assert(p.passwords === 8, "every one checked");
    assert(await useCount(LIMITS, "k", 600, 1) === null, "unknown");
    assert(!(await tooManyGuesses(LIMITS, "a")), "open");
    await wrongGuess(LIMITS, "a", "x");
    await forbiddenCall(LIMITS, "a", "x");
  }, true);
  await withPlatform("parent", async (p) => {
    for (let i = 0; i < 25; i++) assert((await ask("parent")).status === 200, "the assistant answers");
    assert(p.asked === 25, "all asked");
  }, true);
});

Deno.test("one account cannot use up the school's daily questions", async () => {
  await withPlatform("parent", async (p) => {
    for (let i = 0; i < 20; i++) assert((await ask("parent")).status === 200, `question ${i}`);
    for (let i = 0; i < 3; i++) {
      const response = await ask("parent");
      assert(response.status === 429 && await errorOf(response) === "model_daily_limit", "today's are finished");
    }
    assert(p.asked === 20, "the model is not asked after that");
    assert(p.events.filter((e) => e.kind === "assistant_limit").length === 1, "recorded once");
  });
  await withPlatform("owner", async (p) => {
    for (let i = 0; i < 60; i++) assert((await ask("owner")).status === 200, "the owner has no limit");
    assert(p.asked === 60 && p.counts.size === 0, "nor a count");
  });
});

Deno.test("one school cannot use up every school's sheet reading", async () => {
  await withPlatform("owner", async (p) => {
    const sheet = () => readSheet(post({ school_url: SCHOOL, mime: "image/jpeg", image: "QUJD" }));
    p.counts.set("sheet:abcdefghijklmnopqrst:caller-1", 79);
    const last = await sheet();
    assert(last.status !== 429, "the eightieth");
    await last.body?.cancel();
    const asked = p.asked;
    const refused = await sheet();
    assert(refused.status === 429 && await errorOf(refused) === "model_daily_quota", "the next");
    p.counts.clear();
    p.counts.set("sheet:abcdefghijklmnopqrst", 200);
    assert(await errorOf(await sheet()) === "model_daily_quota", "the school's total");
    assert(p.asked === asked, "no image is sent after that");
  });
});

Deno.test("a request beyond the caller's permission is recorded, and ten raise an alert", async () => {
  await withPlatform("parent", async (p) => {
    const create = () => provision(post({ email: "0550999999@school.local", password: "Secret-Sentinel-1", role: "owner" }));
    for (let i = 0; i < 10; i++) assert((await create()).status === 403, "refused");
    assert(p.events.filter((e) => e.kind === "forbidden_call").length === 10, "each recorded");
    assert(p.events.filter((e) => e.kind === "forbidden_calls").length === 1, "one alert");
    assert(!/Sentinel|0550999999/.test(JSON.stringify(p.events)), "without what was sent");
  });
});
