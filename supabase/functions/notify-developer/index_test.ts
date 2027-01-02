import { handle, sameSecret } from "./index.ts";
import { resetTokenCache } from "../_shared/fcm.ts";

function assert(condition: boolean, message: string): void {
  if (!condition) throw new Error(message);
}

const SECRET = "notify-secret-0123456789abcdef0123456789abcdef";
const ENV_NAMES = [
  "NOTIFY_SECRET",
  "FIREBASE_SERVICE_ACCOUNT",
  "SUPABASE_URL",
  "SUPABASE_SECRET_KEYS",
  "SUPABASE_SERVICE_ROLE_KEY",
];
const REQUEST = "11111111-2222-3333-4444-555555555555";

type Row = Record<string, unknown>;

class World {
  recovery_requests: Row[] = [];
  schools: Row[] = [];
  developer_devices: Row[] = [];
  fcm: { fid: string; message: Row }[] = [];
  fcmStatus: (fid: string) => number = () => 200;
  deleted: string[] = [];
}

async function makeAccount(): Promise<string> {
  const pair = await crypto.subtle.generateKey(
    { name: "RSASSA-PKCS1-v1_5", modulusLength: 2048, publicExponent: new Uint8Array([1, 0, 1]), hash: "SHA-256" },
    true,
    ["sign", "verify"],
  );
  const der = new Uint8Array(await crypto.subtle.exportKey("pkcs8", pair.privateKey));
  let binary = "";
  for (const byte of der) binary += String.fromCharCode(byte);
  const pem = `-----BEGIN PRIVATE KEY-----\n${btoa(binary).match(/.{1,64}/g)!.join("\n")}\n-----END PRIVATE KEY-----\n`;
  return JSON.stringify({
    client_email: "push@school-test.iam.gserviceaccount.com",
    private_key: pem,
    project_id: "school-test",
  });
}

const account = await makeAccount();

function seeded(): World {
  const world = new World();
  world.recovery_requests = [
    { id: REQUEST, account_name: "أحمد بن علي", role: "teacher", status: "pending", school_id: "s1", phone: "0550123456", token: "t".repeat(64) },
  ];
  world.schools = [{ id: "s1", name: "أكاديمية أثينة" }];
  world.developer_devices = [{ installation_id: "fid-phone-1" }, { installation_id: "fid-old-phone" }];
  return world;
}

async function withWorld<T>(world: World, env: Record<string, string | undefined>, run: () => Promise<T>): Promise<T> {
  const saved = ENV_NAMES.map((name) => [name, Deno.env.get(name)] as const);
  const originalFetch = globalThis.fetch;
  for (const name of ENV_NAMES) Deno.env.delete(name);
  Deno.env.set("NOTIFY_SECRET", SECRET);
  Deno.env.set("FIREBASE_SERVICE_ACCOUNT", account);
  Deno.env.set("SUPABASE_URL", "https://dir.supabase.co");
  Deno.env.set("SUPABASE_SECRET_KEYS", JSON.stringify({ default: "sb_secret_test" }));
  for (const [name, value] of Object.entries(env)) {
    if (value === undefined) Deno.env.delete(name);
    else Deno.env.set(name, value);
  }
  resetTokenCache();
  globalThis.fetch = (async (input: string | URL | Request, init?: RequestInit) => {
    const url = new URL(input instanceof Request ? input.url : String(input));
    if (url.hostname === "oauth2.googleapis.com") {
      return Response.json({ access_token: "access-token-1", expires_in: 3600 });
    }
    if (url.hostname === "fcm.googleapis.com") {
      const message = JSON.parse(String(init?.body)).message as Row;
      const fid = String(message.fid);
      world.fcm.push({ fid, message });
      const status = world.fcmStatus(fid);
      return new Response(status === 200 ? "{}" : "{\"error\":{}}", { status });
    }
    if (url.hostname === "dir.supabase.co") {
      const table = url.pathname.replace("/rest/v1/", "");
      if (init?.method === "DELETE") {
        world.deleted.push(url.searchParams.get("installation_id")!.slice(3));
        return new Response(null, { status: 204 });
      }
      let list = [...((world as unknown as Record<string, Row[]>)[table] ?? [])];
      for (const [column, filter] of url.searchParams) {
        if (filter.startsWith("eq.")) list = list.filter((r) => String(r[column]) === filter.slice(3));
      }
      return Response.json(list);
    }
    throw new Error(`unexpected fetch ${url}`);
  }) as typeof fetch;
  try {
    return await run();
  } finally {
    globalThis.fetch = originalFetch;
    for (const [name, value] of saved) {
      if (value === undefined) Deno.env.delete(name);
      else Deno.env.set(name, value);
    }
  }
}

function call(body: unknown, secret: string | null = SECRET): Request {
  return new Request("https://functions.test/notify-developer", {
    method: "POST",
    headers: { "content-type": "application/json", ...(secret === null ? {} : { "x-notify-secret": secret }) },
    body: typeof body === "string" ? body : JSON.stringify(body),
  });
}

Deno.test("only the shared secret is served", async () => {
  const world = seeded();
  for (const [secret, env] of [[null, {}], ["wrong", {}], [SECRET, { NOTIFY_SECRET: "short" }]] as const) {
    const response = await withWorld(world, env, () => handle(call({ id: REQUEST }, secret)));
    assert(response.status === 401, `status ${response.status}`);
  }
  assert(world.fcm.length === 0, "A refused call reached Firebase");
  assert(sameSecret("a", "a") && !sameSecret("a", "b"), "sameSecret");
});

Deno.test("not configured without Firebase, and malformed requests are refused", async () => {
  const missing = await withWorld(seeded(), { FIREBASE_SERVICE_ACCOUNT: undefined }, () => handle(call({ id: REQUEST })));
  assert(missing.status === 503, `status ${missing.status}`);
  for (const body of ["{", {}, { id: "x" }]) {
    const response = await withWorld(seeded(), {}, () => handle(call(body)));
    assert(response.status === 400, `status ${response.status} for ${JSON.stringify(body)}`);
  }
});

Deno.test("a pending request reaches every developer device without the phone or token", async () => {
  const world = seeded();
  world.fcmStatus = (fid) => (fid === "fid-old-phone" ? 404 : 200);
  const response = await withWorld(world, {}, () => handle(call({ id: REQUEST })));
  const result = await response.json();
  assert(response.status === 200 && result.sent === 1 && result.removed === 1, JSON.stringify(result));
  assert(world.deleted.join() === "fid-old-phone", "A gone device was not removed");
  const message = world.fcm[0].message as { notification: { title: string; body: string }; data: Row };
  assert(message.notification.title === "طلب استعادة كلمة السر", "Title");
  assert(message.notification.body.includes("أحمد بن علي") && message.notification.body.includes("أكاديمية أثينة"), "Body");
  assert(!JSON.stringify(message).includes("0550123456") && !JSON.stringify(message).includes("tttt"), "Phone or token leaked");
  assert(message.data.type === "developer_recovery", "Data");
});

Deno.test("a resolved request or no devices sends nothing", async () => {
  const done = seeded();
  done.recovery_requests[0].status = "done";
  const first = await withWorld(done, {}, () => handle(call({ id: REQUEST })));
  assert((await first.json()).sent === 0 && done.fcm.length === 0, "Resolved request notified");
  const empty = seeded();
  empty.developer_devices = [];
  const second = await withWorld(empty, {}, () => handle(call({ id: REQUEST })));
  assert((await second.json()).sent === 0 && empty.fcm.length === 0, "Sent without devices");
});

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

Deno.test("without the secret the body is not even read, and with it the body is small", async () => {
  const world = seeded();
  const send = (secret: string, pulled: { bytes: number }) =>
    withWorld(world, {}, () =>
      handle(
        new Request("https://functions.test/notify-developer", {
          method: "POST",
          headers: { "x-notify-secret": secret },
          body: heavyBody(pulled, 10_000_000),
        }),
      ));
  const refused = { bytes: 0 };
  assert((await send("wrong", refused)).status === 401 && refused.bytes === 0, `${refused.bytes} bytes were read`);
  const large = { bytes: 0 };
  const response = await send(SECRET, large);
  assert(response.status === 413 && large.bytes < 100_000, `status ${response.status}, ${large.bytes} bytes`);
  assert(world.fcm.length === 0, "nothing was sent");
});

Deno.test("a security alert goes to the developer's devices with a fixed text only", async () => {
  const seen: string[] = [];
  const original = globalThis.fetch;
  const pair = await crypto.subtle.generateKey(
    { name: "RSASSA-PKCS1-v1_5", modulusLength: 2048, publicExponent: new Uint8Array([1, 0, 1]), hash: "SHA-256" },
    true,
    ["sign", "verify"],
  );
  const der = new Uint8Array(await crypto.subtle.exportKey("pkcs8", pair.privateKey));
  const pem = `-----BEGIN PRIVATE KEY-----\n${btoa(String.fromCharCode(...der))}\n-----END PRIVATE KEY-----\n`;
  Deno.env.set("NOTIFY_SECRET", "n".repeat(64));
  Deno.env.set("SUPABASE_URL", "https://directory.supabase.co");
  Deno.env.set("SUPABASE_SECRET_KEYS", JSON.stringify({ default: "sb_secret_test" }));
  Deno.env.set(
    "FIREBASE_SERVICE_ACCOUNT",
    JSON.stringify({ project_id: "alert-project", client_email: "alert@example.test", private_key: pem }),
  );
  globalThis.fetch = ((input: string | URL | Request, init?: RequestInit) => {
    const url = new URL(input instanceof Request ? input.url : String(input));
    seen.push(url.pathname + (typeof init?.body === "string" ? init.body : ""));
    if (url.pathname === "/rest/v1/developer_devices") return Promise.resolve(Response.json([{ installation_id: "fid-1" }]));
    if (url.hostname === "oauth2.googleapis.com") return Promise.resolve(Response.json({ access_token: "t", expires_in: 3600 }));
    return Promise.resolve(Response.json({ name: "sent" }));
  }) as typeof fetch;
  const call = (body: unknown) =>
    handle(
      new Request("https://functions.example/notify-developer", {
        method: "POST",
        headers: { "x-notify-secret": "n".repeat(64) },
        body: JSON.stringify(body),
      }),
    );
  try {
    const response = await call({ alert: "developer_password", title: "injected", body: "injected" });
    if (response.status !== 200 || (await response.json()).sent !== 1) throw new Error("the alert was not sent");
    if (!seen.some((s) => s.includes("تنبيه أمان"))) throw new Error("the text is missing");
    if (seen.some((s) => s.includes("injected") || s.includes("recovery_requests"))) throw new Error("only the fixed text");
    seen.length = 0;
    const waiting = await call({ alert: "trial_recovery", name: "injected" });
    if ((await waiting.json()).sent !== 1) throw new Error("the trial request was not sent");
    const sent = seen.find((s) => s.includes("كلمة السر في التجربة")) ?? "";
    if (!sent.includes("developer_recovery") || sent.includes("injected")) throw new Error(`trial request: ${sent}`);
    for (const alert of ["other", "toString", "__proto__", 5]) {
      const refused = await call({ alert });
      if (refused.status !== 400) throw new Error(`${alert}: ${refused.status}`);
      await refused.body?.cancel();
    }
  } finally {
    globalThis.fetch = original;
  }
});
