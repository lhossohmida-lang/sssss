// إشعار المطوّر بطلب استعادة كلمة سر جديد. تُنشر في مشروع دليل المدارس وحده (مسار directory-deploy)، ويستدعيها
// مشغِّل قاعدة الدليل (pg_net) بسرّ مشترك في الترويسة x-notify-secret. تقرأ الطلب واسم مدرسته بمفتاح الدليل السرّي
// وترسل إلى أجهزة المطوّر المسجّلة (معرّفات تثبيت Firebase) دون رقم الهاتف ولا الرمز. لا يُسجَّل هنا أي نص ولا مفتاح.
import { adminHeaders, bodyRejection, isRecord, json, readJson, secretKey } from "../_shared/accounts.ts";
import {
  accessToken,
  parseServiceAccount,
  type PushMessage,
  type ServiceAccount,
  sendToInstallation,
} from "../_shared/fcm.ts";

const MAX_DEVICES = 20;
/** الطلب معرّف صف أو نوع تنبيه لا غير. */
const MAX_BODY_BYTES = 4 * 1024;

const ROLE_LABELS: Record<string, string> = {
  owner: "صاحب مدرسة",
  worker: "عامل",
  teacher: "أستاذ",
  parent: "وليّ",
};

/** مقارنة سرّين دون كشف طول المطابقة بزمن المقارنة. */
export function sameSecret(a: string, b: string): boolean {
  const x = new TextEncoder().encode(a);
  const y = new TextEncoder().encode(b);
  let diff = x.length ^ y.length;
  for (let i = 0; i < Math.max(x.length, y.length); i++) diff |= (x[i] ?? 0) ^ (y[i] ?? 0);
  return diff === 0;
}

async function rows(url: string, key: string, path: string): Promise<Record<string, unknown>[]> {
  const response = await fetch(`${url}/rest/v1/${path}`, {
    headers: adminHeaders(key),
    signal: AbortSignal.timeout(10_000),
  });
  if (!response.ok) {
    await response.body?.cancel();
    throw new Error("read_failed");
  }
  const payload: unknown = await response.json();
  return Array.isArray(payload) ? payload.filter(isRecord) : [];
}

const clip = (value: unknown, max: number): string =>
  typeof value === "string" ? value.trim().slice(0, max) : "";

/** ما يُنبَّه إليه المطوّر من أحداث الدليل (app.security_event وapp.notify_trial_recovery في قاعدته)، بنصوص ثابتة. */
const ALERTS: Record<string, PushMessage> = {
  developer_password: {
    title: "تنبيه أمان",
    body: "محاولات كثيرة بكلمة سر خاطئة لفتح واجهة المطوّر",
    data: { type: "developer_alert" },
  },
  login_name_storm: {
    title: "تنبيه أمان",
    body: "محاولات دخول كثيرة باسم واحد في وقت قصير",
    data: { type: "developer_alert" },
  },
  trial_recovery: {
    title: "نسي كلمة السر في التجربة",
    body: "زبون ينتظر موافقتك: افتح «كلمات السر» في واجهة المطوّر",
    data: { type: "developer_recovery" },
  },
};

/** يرسل [message] إلى أجهزة المطوّر، ويزيل ما لم تعد Firebase تعرفه منها. */
async function toDeveloper(account: ServiceAccount, url: string, key: string, message: PushMessage): Promise<Response> {
  const devices = (await rows(url, key, `developer_devices?select=installation_id&limit=${MAX_DEVICES}`))
    .map((r) => r.installation_id)
    .filter((v): v is string => typeof v === "string");
  if (devices.length === 0) return json(200, { sent: 0, removed: 0 });
  const token = await accessToken(account);
  let sent = 0;
  const gone: string[] = [];
  const outcomes = await Promise.all(devices.map((fid) => sendToInstallation(account, token, fid, message)));
  outcomes.forEach((outcome, index) => {
    if (outcome === "sent") sent++;
    else if (outcome === "gone") gone.push(devices[index]);
  });
  for (const fid of gone) {
    await fetch(`${url}/rest/v1/developer_devices?installation_id=eq.${encodeURIComponent(fid)}`, {
      method: "DELETE",
      headers: adminHeaders(key),
      signal: AbortSignal.timeout(10_000),
    }).then((r) => r.body?.cancel()).catch(() => {});
  }
  return json(200, { sent, removed: gone.length });
}

export async function handle(req: Request): Promise<Response> {
  if (req.method !== "POST") return json(405, { error: "method_not_allowed" });
  const expected = Deno.env.get("NOTIFY_SECRET") ?? "";
  if (expected.length < 32 || !sameSecret(req.headers.get("x-notify-secret") ?? "", expected)) {
    return json(401, { error: "unauthorized" });
  }
  const account: ServiceAccount | null = parseServiceAccount(Deno.env.get("FIREBASE_SERVICE_ACCOUNT"));
  const url = Deno.env.get("SUPABASE_URL")?.replace(/\/$/, "");
  const key = secretKey();
  if (!account || !url || !key) return json(503, { error: "push_not_configured" });

  let body: unknown;
  try {
    body = await readJson(req, MAX_BODY_BYTES);
  } catch (error) {
    return bodyRejection(error);
  }
  const alert = isRecord(body) && typeof body.alert === "string" && Object.hasOwn(ALERTS, body.alert)
    ? ALERTS[body.alert]
    : undefined;
  if (
    alert === undefined &&
    (!isRecord(body) || typeof body.id !== "string" || !/^[0-9a-f-]{36}$/.test(body.id))
  ) {
    return json(400, { error: "invalid_request" });
  }

  try {
    if (alert !== undefined) return await toDeveloper(account, url, key, alert);
    const [request] = await rows(
      url,
      key,
      `recovery_requests?id=eq.${(body as { id: string }).id}&select=account_name,role,status,school_id&limit=1`,
    );
    if (!request || request.status !== "pending" || typeof request.school_id !== "string") {
      return json(200, { sent: 0, removed: 0 });
    }
    const [school] = await rows(
      url,
      key,
      `schools?id=eq.${encodeURIComponent(request.school_id)}&select=name&limit=1`,
    );
    const role = ROLE_LABELS[String(request.role)] ?? "";
    const message = {
      title: "طلب استعادة كلمة السر",
      body: [clip(request.account_name, 60), role ? `(${role})` : "", clip(school?.name, 60)]
        .filter((part) => part.length > 0)
        .join(" · "),
      data: { type: "developer_recovery" },
    };
    return await toDeveloper(account, url, key, message);
  } catch {
    console.error("Developer notification failed");
    return json(502, { error: "push_failed" });
  }
}

if (import.meta.main) Deno.serve(handle);
