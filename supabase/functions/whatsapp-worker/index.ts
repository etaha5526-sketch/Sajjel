// Sends what is due. Woken by the database every minute; the key in the header
// is checked by the database itself, which also decides what may leave.
import { AppError } from '../_shared/errors.ts';
import { json } from '../_shared/http.ts';
import { rpc } from '../_shared/supabase.ts';
import { type Outgoing, type SendResult, sendTemplate, whatsAppConfig } from '../_shared/whatsapp.ts';

const BATCH = 50;
// Shorter than the minute between two calls.
const RUN_MS = 45_000;

Deno.serve(async (req) => {
  const requestId = crypto.randomUUID();
  const key = req.headers.get('x-worker-key');
  if (req.method !== 'POST' || !key) return json(req, requestId, 403, { error: { code: 'forbidden' } });
  const started = Date.now();
  let sent = 0, failed = 0, unanswered = 0;
  try {
    const config = whatsAppConfig();
    // Nothing is claimed without a provider: the messages wait.
    if (!config) {
      await rpc('svc_outbox_claim', { p_worker_key: key, p_limit: 0 });
      return json(req, requestId, 200, { configured: false });
    }
    while (Date.now() - started < RUN_MS) {
      const batch = await rpc<Outgoing[]>('svc_outbox_claim', { p_worker_key: key, p_limit: BATCH });
      if (batch.length === 0) break;
      const results = (await Promise.all(batch.map((m) => sendTemplate(config, m)))).filter((r): r is SendResult =>
        r !== null
      );
      unanswered += batch.length - results.length;
      sent += results.filter((r) => 'provider_id' in r).length;
      failed += results.filter((r) => 'code' in r).length;
      if (results.length > 0) {
        const report = () => rpc('svc_outbox_report', { p_worker_key: key, p_results: results });
        await report().catch(report); // repeating it is harmless
      }
      // Bad token or a provider that is down: do not burn through the queue.
      if (results.every((r) => 'code' in r && r.retry)) break;
    }
  } catch (e) {
    const status = e instanceof AppError ? e.status : 500;
    if (status !== 403) {
      console.error(JSON.stringify({ level: 'error', request_id: requestId, error: (e as Error)?.name, sent, failed }));
    }
    return json(req, requestId, status, { error: { code: e instanceof AppError ? e.code : 'internal' } });
  }
  if (sent + failed + unanswered > 0) {
    console.log(
      JSON.stringify({
        level: failed + unanswered > sent ? 'warn' : 'info',
        request_id: requestId,
        sent,
        failed,
        unanswered,
      }),
    );
  }
  return json(req, requestId, 200, { configured: true, sent, failed, unanswered });
});
