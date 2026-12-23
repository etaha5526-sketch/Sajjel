// WhatsApp Business Cloud API: the only place that knows Meta's formats.
import { safeEqual } from './crypto.ts';
import { z } from './deps.ts';

export type WhatsAppConfig = { token: string; phoneNumberId: string; baseUrl: string };

/** Null until the owner has added the provider's secrets: then nothing is sent. */
export function whatsAppConfig(env: (name: string) => string | undefined = Deno.env.get): WhatsAppConfig | null {
  const token = env('WHATSAPP_TOKEN');
  const phoneNumberId = env('WHATSAPP_PHONE_NUMBER_ID');
  if (!token || !phoneNumberId || !/^[0-9]+$/.test(phoneNumberId)) return null;
  // The base address changes only in tests against a local stack.
  const baseUrl = env('WHATSAPP_API_URL') ?? `https://graph.facebook.com/${env('WHATSAPP_API_VERSION') ?? 'v24.0'}`;
  return { token, phoneNumberId, baseUrl };
}

export type Outgoing = { id: string; to: string; template: string; language: string; variables: string[] };
export type SendResult = { id: string; provider_id: string } | { id: string; code: string; retry: boolean };

/** Our id travels with the message and comes back in every delivery notice. */
export function templateMessage(m: Outgoing) {
  return {
    messaging_product: 'whatsapp',
    recipient_type: 'individual',
    to: m.to,
    type: 'template',
    template: {
      name: m.template,
      language: { code: m.language },
      components: [{ type: 'body', parameters: m.variables.map((text) => ({ type: 'text', text })) }],
    },
    biz_opaque_callback_data: m.id,
  };
}

/**
 * Codes that a later try can cure: Meta's own trouble, rate limits, and an
 * expired token (the owner renews it). Anything else fails for good.
 */
const RETRY = new Set([
  '1',
  '2',
  '4',
  '190',
  '80007',
  '130429',
  '131000',
  '131016',
  '131048',
  '131056',
  '131057',
  '133004',
]);

export const isRetryable = (httpStatus: number, code: string) =>
  httpStatus >= 500 || httpStatus === 429 || RETRY.has(code);

/**
 * Sends one message. Null when no clear answer came: it may have arrived, so it is
 * neither reported nor sent again (ADR-0036).
 */
export async function sendTemplate(
  config: WhatsAppConfig,
  m: Outgoing,
  fetcher: typeof fetch = fetch,
): Promise<SendResult | null> {
  let status = 0;
  // deno-lint-ignore no-explicit-any
  let body: any;
  try {
    const r = await fetcher(`${config.baseUrl}/${config.phoneNumberId}/messages`, {
      method: 'POST',
      headers: { authorization: `Bearer ${config.token}`, 'content-type': 'application/json' },
      body: JSON.stringify(templateMessage(m)),
      signal: AbortSignal.timeout(15_000),
    });
    status = r.status;
    body = await r.json().catch(() => null);
  } catch {
    return null;
  }
  const providerId = body?.messages?.[0]?.id;
  if (status >= 200 && status < 300) {
    return typeof providerId === 'string' ? { id: m.id, provider_id: providerId } : null;
  }
  // A gateway that gave up says nothing about the message itself.
  if (status >= 500 && !body?.error?.code) return null;
  const code = String(body?.error?.code ?? `http_${status}`).slice(0, 100);
  return { id: m.id, code, retry: isRetryable(status, code) };
}

// ---------------------------------------------------------------------------
// Webhook
// ---------------------------------------------------------------------------
const hex = (b: ArrayBuffer) => [...new Uint8Array(b)].map((x) => x.toString(16).padStart(2, '0')).join('');

/** Checks `X-Hub-Signature-256` over the raw body, in constant time. */
export async function validSignature(
  secret: string,
  header: string | null,
  raw: Uint8Array<ArrayBuffer>,
): Promise<boolean> {
  if (!secret || !header || !/^sha256=[0-9a-f]{64}$/.test(header)) return false;
  const key = await crypto.subtle.importKey(
    'raw',
    new TextEncoder().encode(secret),
    { name: 'HMAC', hash: 'SHA-256' },
    false,
    ['sign'],
  );
  const want = `sha256=${hex(await crypto.subtle.sign('HMAC', key, raw))}`;
  return safeEqual(want, header);
}

const status = z.object({
  id: z.string().max(200),
  status: z.string(),
  biz_opaque_callback_data: z.uuid(),
  errors: z.array(z.object({ code: z.number() })).optional(),
});
const message = z.object({
  from: z.string().regex(/^[0-9]{8,15}$/),
  text: z.object({ body: z.string() }).optional(),
  button: z.object({ text: z.string() }).optional(),
});
const envelope = z.object({
  entry: z.array(z.object({
    changes: z.array(z.object({
      value: z.object({
        metadata: z.object({ phone_number_id: z.string() }).optional(),
        statuses: z.array(z.unknown()).optional(),
        messages: z.array(z.unknown()).optional(),
      }),
    })),
  })),
});

const STOP = new Set(['ايقاف', 'وقف', 'اوقف', 'الغاء', 'الغاء الاشتراك', 'stop', 'unsubscribe']);

/** One spelling for the many ways people write the word. */
export function isStop(text: string): boolean {
  const t = text.trim().toLowerCase().replace(/[\u064B-\u0652\u0640]/g, '').replace(/[أإآ]/g, 'ا')
    .replace(/^["'«\s]+|["'».!\s]+$/g, '').replace(/\s+/g, ' ');
  return STOP.has(t);
}

export type StatusEvent = { id: string; provider_id: string; status: string; code?: string };

/** What matters in a notice. The text of other messages is never kept. */
export function readWebhook(data: unknown, phoneNumberId?: string): { statuses: StatusEvent[]; stops: string[] } {
  const statuses: StatusEvent[] = [];
  const stops = new Set<string>();
  const parsed = envelope.safeParse(data);
  if (!parsed.success) return { statuses, stops: [] };
  for (const { value } of parsed.data.entry.flatMap((e) => e.changes)) {
    if (phoneNumberId && value.metadata?.phone_number_id !== phoneNumberId) continue;
    for (const raw of value.statuses ?? []) {
      const s = status.safeParse(raw);
      if (!s.success) continue;
      const code = s.data.errors?.[0]?.code;
      statuses.push({
        id: s.data.biz_opaque_callback_data,
        provider_id: s.data.id,
        status: s.data.status,
        ...(code === undefined ? {} : { code: String(code) }),
      });
    }
    for (const raw of value.messages ?? []) {
      const m = message.safeParse(raw);
      if (m.success && isStop(m.data.text?.body ?? m.data.button?.text ?? '')) stops.add(m.data.from);
    }
  }
  return { statuses, stops: [...stops] };
}
