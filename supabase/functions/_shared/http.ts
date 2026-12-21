import { AppError } from './errors.ts';
import { allowedOrigins } from './env.ts';
import { z } from './deps.ts';

const MAX_BODY_BYTES = 16 * 1024;
const TIMEOUT_MS = 10_000;

export type Ctx = { req: Request; requestId: string; ip: string };

function corsHeaders(req: Request): Record<string, string> {
  const origin = req.headers.get('origin');
  // No wildcard CORS: only explicitly allowed browser origins (mobile sends none).
  if (!origin || !allowedOrigins().includes(origin)) return {};
  return {
    'access-control-allow-origin': origin,
    'access-control-allow-headers': 'authorization, apikey, content-type, x-request-id, idempotency-key',
    'access-control-allow-methods': 'POST, OPTIONS',
    vary: 'Origin',
  };
}

export function json(req: Request, requestId: string, status: number, body: unknown): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: {
      'content-type': 'application/json; charset=utf-8',
      'cache-control': 'no-store',
      'x-request-id': requestId,
      ...corsHeaders(req),
    },
  });
}

/** First hop of X-Forwarded-For set by the platform gateway. */
export function clientIp(req: Request): string {
  const xff = req.headers.get('x-forwarded-for') ?? '';
  return xff.split(',')[0]?.trim() || 'unknown';
}

/** Parses and validates a JSON body with a size cap. */
export async function readBody<T extends z.ZodType>(req: Request, schema: T): Promise<z.infer<T>> {
  const len = Number(req.headers.get('content-length') ?? '0');
  if (len > MAX_BODY_BYTES) throw new AppError('payload_too_large', 413);
  const text = await req.text();
  if (new TextEncoder().encode(text).length > MAX_BODY_BYTES) throw new AppError('payload_too_large', 413);
  let data: unknown;
  try {
    data = JSON.parse(text);
  } catch {
    throw new AppError('bad_request', 400);
  }
  const parsed = schema.safeParse(data);
  if (!parsed.success) {
    throw new AppError('validation_failed', 422, {
      fields: parsed.error.issues.map((i) => i.path.join('.')).filter(Boolean),
    });
  }
  return parsed.data;
}

/**
 * Wraps a handler: POST only, request id, timeout, consistent error envelope
 * `{ error: { code, details? }, request_id }`. Never leaks internals.
 */
export function handler(fn: (ctx: Ctx) => Promise<{ status?: number; body: unknown }>) {
  return async (req: Request): Promise<Response> => {
    const requestId = req.headers.get('x-request-id')?.slice(0, 64) || crypto.randomUUID();
    if (req.method === 'OPTIONS') return new Response(null, { status: 204, headers: corsHeaders(req) });
    if (req.method !== 'POST') {
      return json(req, requestId, 405, { error: { code: 'method_not_allowed' }, request_id: requestId });
    }
    let timer: ReturnType<typeof setTimeout> | undefined;
    try {
      const timeout = new Promise<never>((_, reject) => {
        timer = setTimeout(() => reject(new Error('timeout')), TIMEOUT_MS);
      });
      const result = await Promise.race([fn({ req, requestId, ip: clientIp(req) }), timeout]);
      return json(req, requestId, result.status ?? 200, { ...(result.body as object), request_id: requestId });
    } catch (e) {
      if (e instanceof AppError) {
        const headers: Record<string, string> = {};
        const res = json(req, requestId, e.status, {
          error: { code: e.code, ...(e.details ? { details: e.details } : {}) },
          request_id: requestId,
        });
        if (e.code === 'rate_limited' && e.details?.retry_after_seconds) {
          headers['retry-after'] = String(e.details.retry_after_seconds);
          res.headers.set('retry-after', headers['retry-after']);
        }
        return res;
      }
      // Log only the error class and request id: no bodies, no secrets, no PII.
      console.error(JSON.stringify({ level: 'error', request_id: requestId, error: (e as Error)?.name ?? 'Error' }));
      return json(req, requestId, 500, { error: { code: 'internal' }, request_id: requestId });
    } finally {
      clearTimeout(timer);
    }
  };
}
