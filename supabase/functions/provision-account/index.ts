// ينشئ مستخدم دخول (بريد وكلمة سر مؤكَّد البريد) ويعيد معرّفه. تحتاج إنشاء مستخدمين في
// Supabase Auth إلى المفتاح السرّي الذي لا يخرج من الخادم، فيستدعيها تطبيق الإدارة بجلسة
// المستخدم. الصلاحية على الأدوار مطابقة لسياسات RLS (انظر canManage). صفّ
// `user_accounts` يكتبه التطبيق بعدها عبر المزامنة العادية بالمعرّف المُعاد.
import {
  adminHeaders,
  bodyRejection,
  canManage,
  corsHeaders,
  getCaller,
  isRecord,
  json,
  MAX_ACCOUNT_BODY_BYTES,
  publishableKey,
  readJson,
  rejection,
  roles,
  secretKey,
  validEmail,
  validPassword,
  withCors,
} from "../_shared/accounts.ts";
import {
  directoryConfig,
  needsDirectoryEntry,
  phoneOfLoginEmail,
  registerStaffPhone,
} from "../_shared/directory.ts";
import { forbiddenCall } from "../_shared/limits.ts";

/** دور الحساب المحفوظ بهذا المعرّف (ولو محذوفاً)، أو null إن لم يوجد. */
async function savedRole(supabaseUrl: string, secret: string, id: string): Promise<string | null> {
  const url = new URL(`${supabaseUrl}/rest/v1/user_accounts`);
  url.search = new URLSearchParams({ select: "id,role", id: `eq.${id}` }).toString();
  const response = await fetch(url, { headers: adminHeaders(secret), signal: AbortSignal.timeout(15_000) });
  if (!response.ok) throw new Error("account_unavailable");
  const rows: unknown = await response.json();
  const row = Array.isArray(rows) && isRecord(rows[0]) ? rows[0] : null;
  return row !== null && row.id === id ? String(row.role) : null;
}

export async function handle(req: Request): Promise<Response> {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (req.method !== "POST") return json(405, { error: "method_not_allowed" });
  const authorization = req.headers.get("authorization") ?? "";
  if (!/^Bearer\s+\S+$/i.test(authorization)) return json(401, { error: "unauthorized" });

  const supabaseUrl = Deno.env.get("SUPABASE_URL")?.replace(/\/$/, "");
  const publishable = publishableKey();
  const secret = secretKey();
  if (!supabaseUrl || !publishable || !secret) return json(503, { error: "not_configured" });

  try {
    let body: unknown;
    try {
      body = await readJson(req, MAX_ACCOUNT_BODY_BYTES);
    } catch (error) {
      return bodyRejection(error);
    }
    if (
      !isRecord(body) || !validEmail(body.email) || !validPassword(body.password) ||
      typeof body.role !== "string" || !roles.has(body.role)
    ) {
      return json(400, { error: "invalid_request" });
    }
    // Optional client-chosen id: an account created offline already uses it on the device.
    const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
    if (body.id !== undefined && (typeof body.id !== "string" || !UUID.test(body.id))) {
      return json(400, { error: "invalid_request" });
    }
    const requestedId = typeof body.id === "string" ? body.id : undefined;

    const caller = await getCaller(authorization, supabaseUrl, publishable);
    const refuse = async () => {
      await forbiddenCall({ url: supabaseUrl, key: secret }, caller.id, "provision-account");
      return json(403, { error: "forbidden" });
    };
    if (!canManage(caller, body.role, "add")) return await refuse();

    // معرّف له حساب محفوظ: يبقى على دوره، ويلزم من ينشئ له دخولاً صلاحية تعديله.
    if (requestedId !== undefined) {
      const saved = await savedRole(supabaseUrl, secret, requestedId);
      if (saved !== null && (saved !== body.role || !canManage(caller, saved, "edit"))) return await refuse();
    }

    const created = await fetch(`${supabaseUrl}/auth/v1/admin/users`, {
      method: "POST",
      headers: { ...adminHeaders(secret), "Content-Type": "application/json" },
      body: JSON.stringify({
        ...(requestedId ? { id: requestedId } : {}),
        email: body.email,
        password: body.password,
        email_confirm: true,
      }),
    });
    let userId: string | null = null;
    if (created.status === 409 || created.status === 422) {
      // A retry of the same offline request (the first reply was lost): the user already exists.
      if (requestedId) {
        const same = await fetch(`${supabaseUrl}/auth/v1/admin/users/${requestedId}`, {
          headers: adminHeaders(secret),
        });
        if (same.ok) {
          const existing: unknown = await same.json();
          if (isRecord(existing) && existing.email === body.email) userId = requestedId;
        }
      }
      if (userId === null) return json(409, { error: "email_exists" });
    } else if (!created.ok) {
      console.error("provision-account: auth rejected the request", created.status);
      return json(502, { error: "auth_unavailable" });
    }
    const isNew = userId === null;
    if (userId === null) {
      const user: unknown = await created.json();
      if (!isRecord(user) || typeof user.id !== "string") {
        return json(502, { error: "auth_unavailable" });
      }
      userId = user.id;
    }

    // مالك أو عامل يدخل من تطبيق الإدارة: يُسجَّل هاتفه في دليل المدارس (إن وُجد دليل) ليعرف التطبيق
    // مدرسته من رقمه. فإن تعذّر التسجيل يُحذف المستخدم الذي أُنشئ للتو ليُعاد إنشاؤه كاملاً.
    const directory = directoryConfig();
    const phone = phoneOfLoginEmail(body.email);
    if (directory !== null && phone !== null && needsDirectoryEntry(body.role)) {
      if (!(await registerStaffPhone(directory, phone))) {
        if (isNew) {
          await fetch(`${supabaseUrl}/auth/v1/admin/users/${userId}`, {
            method: "DELETE",
            headers: adminHeaders(secret),
          }).catch(() => undefined);
        }
        return json(502, { error: "directory_unavailable" });
      }
    }
    return json(200, { id: userId });
  } catch (error) {
    if (error instanceof Response) return rejection(error);
    // لا تُسجَّل كلمات السر ولا الرموز ولا ردود الخادم.
    console.error("provision-account failed");
    return json(502, { error: "unavailable" });
  }
}

if (import.meta.main) Deno.serve(withCors(handle));
