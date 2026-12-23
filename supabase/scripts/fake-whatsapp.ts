// A stand-in for Meta's API, for tests against the LOCAL stack only. It answers
// like the real one, sometimes badly, and counts how often each message came.
//   POST /<phone id>/messages   as Meta      GET /stats   what arrived
const seen = new Map<string, number>();
const tries = new Map<string, number>();
let refused = 0, dropped = 0, overlong = 0;

Deno.serve({ port: Number(Deno.args[0] ?? 8787), hostname: '0.0.0.0', onListen: () => {} }, async (req) => {
  if (new URL(req.url).pathname === '/stats') {
    const repeated = [...seen.values()].filter((n) => n > 1).length;
    return Response.json({ messages: seen.size, repeated, refused, dropped, overlong });
  }
  const m = await req.json();
  const id: string = m.biz_opaque_callback_data;
  const n = (tries.get(id) ?? 0) + 1;
  tries.set(id, n);
  await new Promise((r) => setTimeout(r, 40));
  // By the id, so every run is the same: 1 in 32 is asked to come back once.
  const dice = parseInt(id.slice(0, 2), 16);
  if (dice < 8 && n === 1) {
    refused++;
    return Response.json({ error: { code: 130429 } }, { status: 400 });
  }
  seen.set(id, (seen.get(id) ?? 0) + 1);
  const values: string[] = m.template.components[0].parameters.map((p: { text: string }) => p.text);
  if (values.some((v) => !v || /\n|\t| {4}/.test(v)) || values.join('').length > 900) overlong++;
  // 1 in 256: it arrived, but the answer is lost on the way.
  if (dice === 255) {
    dropped++;
    throw new Error('answer lost');
  }
  return Response.json({ messages: [{ id: `wamid.${id}` }] });
});
