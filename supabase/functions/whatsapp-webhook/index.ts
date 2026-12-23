// Meta calls this: once to confirm the address, then with delivery notices and
// guardians' replies. Every notice must carry Meta's signature over its body.
import { safeEqual } from '../_shared/crypto.ts';
import { rpc } from '../_shared/supabase.ts';
import { readWebhook, validSignature } from '../_shared/whatsapp.ts';

const MAX_BYTES = 1024 * 1024;

const answer = (status: number, body = '') =>
  new Response(body, { status, headers: { 'content-type': 'text/plain; charset=utf-8', 'cache-control': 'no-store' } });

Deno.serve(async (req) => {
  if (req.method === 'GET') {
    const q = new URL(req.url).searchParams;
    const token = Deno.env.get('WHATSAPP_VERIFY_TOKEN');
    const challenge = q.get('hub.challenge') ?? '';
    const ok = token && q.get('hub.mode') === 'subscribe' && safeEqual(q.get('hub.verify_token') ?? '', token) &&
      /^[0-9A-Za-z_-]{1,200}$/.test(challenge);
    return ok ? answer(200, challenge) : answer(403);
  }
  if (req.method !== 'POST') return answer(405);
  if (Number(req.headers.get('content-length') ?? '0') > MAX_BYTES) return answer(413);
  const raw = new Uint8Array(await req.arrayBuffer());
  if (raw.length > MAX_BYTES) return answer(413);
  if (!await validSignature(Deno.env.get('WHATSAPP_APP_SECRET') ?? '', req.headers.get('x-hub-signature-256'), raw)) {
    return answer(401);
  }
  try {
    const { statuses, stops } = readWebhook(
      JSON.parse(new TextDecoder().decode(raw)),
      Deno.env.get('WHATSAPP_PHONE_NUMBER_ID'),
    );
    // Stops first: they matter most.
    if (stops.length > 0) await rpc('svc_whatsapp_opt_out', { p_phones: stops });
    if (statuses.length > 0) await rpc('svc_whatsapp_status', { p_events: statuses });
    return answer(200);
  } catch (e) {
    if (e instanceof SyntaxError) return answer(400);
    // Meta sends it again later.
    console.error(JSON.stringify({ level: 'error', error: (e as Error)?.name ?? 'Error' }));
    return answer(500);
  }
});
