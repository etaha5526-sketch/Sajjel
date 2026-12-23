// Runs one Edge Function on its own port, for tests without the edge runtime.
const port = Number(Deno.env.get('PORT'));
const serve = Deno.serve;
// deno-lint-ignore no-explicit-any
(Deno as any).serve = (handler: Deno.ServeHandler) =>
  serve({ port, hostname: '127.0.0.1', onListen: () => {} }, handler);
await import(new URL(`../functions/${Deno.args[0]}/index.ts`, import.meta.url).href);
