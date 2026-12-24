// حدود دوال الخادم وسجل أحداث الأمان: عدّاد في قاعدة المشروع (server_count وserver_security_event، بمفتاح الخادم
// السرّي وحده). خادم لم يصله ترحيلها بعد، أو تعذّر الوصول إليه: تعمل الدالة كما كانت بلا حد، فلا يوقف العدّاد خدمة.
import { adminHeaders } from "./accounts.ts";

const TIMEOUT_MS = 5_000;

export type Limits = { url: string; key: string };

async function call(limits: Limits, name: string, body: Record<string, unknown>): Promise<unknown> {
  const response = await fetch(`${limits.url}/rest/v1/rpc/${name}`, {
    method: "POST",
    headers: { ...adminHeaders(limits.key), "Content-Type": "application/json" },
    body: JSON.stringify(body),
    signal: AbortSignal.timeout(TIMEOUT_MS),
  });
  if (!response.ok) {
    await response.body?.cancel();
    return null;
  }
  const text = await response.text();
  return text.length === 0 ? null : JSON.parse(text);
}

/** يضيف [add] إلى عدّاد [key] في نافذة [seconds] ويعيد مجموعه (صفر يقرأ فقط)، أو `null` إن لم يُعرف. */
export async function useCount(limits: Limits, key: string, seconds: number, add: number): Promise<number | null> {
  try {
    const used = await call(limits, "server_count", { p_key: key, p_seconds: seconds, p_add: add });
    return typeof used === "number" ? used : null;
  } catch {
    return null;
  }
}

/** يسجّل حدث أمان (نوعه وصاحبه وأعداد، بلا كلمة سر ولا رمز ولا نص). تعذّره لا يُفشل شيئاً. */
export async function securityEvent(
  limits: Limits,
  kind: string,
  account: string | null,
  detail: Record<string, unknown> = {},
): Promise<void> {
  await call(limits, "server_security_event", { p_kind: kind, p_account: account, p_detail: detail })
    .catch(() => undefined);
}

const GUESS_WINDOW = 600;
/** محاولات خاطئة لكلمة السر الحالية في 10 دقائق. */
export const MAX_GUESSES = 5;
/** محاولات كلها، صحيحة وخاطئة، في 10 دقائق: تُعدّ قبل فحص كلمة السر، فلا تتجاوز الحد طلبات أُرسلت معاً في لحظة واحدة. */
export const MAX_ATTEMPTS = 15;

const guesses = (account: string) => `password:${account}`;

/** يعدّ محاولة جديدة، ويجيب: هل بلغ الحساب الحد؟ يُستدعى مرة قبل كل فحص لكلمة السر. */
export async function tooManyGuesses(limits: Limits, account: string): Promise<boolean> {
  const [wrong, attempts] = await Promise.all([
    useCount(limits, guesses(account), GUESS_WINDOW, 0),
    useCount(limits, `attempt:${account}`, GUESS_WINDOW, 1),
  ]);
  return (wrong ?? 0) >= MAX_GUESSES || (attempts ?? 0) > MAX_ATTEMPTS;
}

/** يعدّ كلمة سر حالية خاطئة في [what]، ويسجّل الحدث عند بلوغ الحد. */
export async function wrongGuess(limits: Limits, account: string, what: string): Promise<void> {
  const used = await useCount(limits, guesses(account), GUESS_WINDOW, 1);
  if (used === MAX_GUESSES) await securityEvent(limits, "password_guessing", account, { function: what, misses: used });
}

/** يسجّل طلباً ليس من صلاحية صاحبه، وعشرة منها في 10 دقائق حدث يُنبَّه إليه. */
export async function forbiddenCall(limits: Limits, account: string, what: string): Promise<void> {
  await securityEvent(limits, "forbidden_call", account, { function: what });
  if (await useCount(limits, `forbidden:${account}`, GUESS_WINDOW, 1) === 10) {
    await securityEvent(limits, "forbidden_calls", account, { function: what, calls: 10 });
  }
}
