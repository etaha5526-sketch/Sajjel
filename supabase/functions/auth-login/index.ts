// Login wrapper for every role (CLAUDE.md §6): resolves the login to the
// internal identity, rate-limits per IP and per account with exponential
// lockout, audits, and returns a session. All failures look identical.
import { z } from '../_shared/deps.ts';
import { handler, readBody } from '../_shared/http.ts';
import { AppError, invalidCredentials } from '../_shared/errors.ts';
import { bucket, normalizeCenterCode, normalizeUsername, studentEmail, usernameEmail } from '../_shared/identity.ts';
import { ensureNotLocked, failure, reset } from '../_shared/ratelimit.ts';
import { rpc } from '../_shared/supabase.ts';
import { passwordSignIn } from '../_shared/session.ts';
import { accountInfo, minDelay } from '../_shared/accounts.ts';
import { audit } from '../_shared/audit.ts';

const Body = z.discriminatedUnion('kind', [
  z.object({ kind: z.literal('username'), username: z.string().max(64), password: z.string().min(1).max(200) }),
  z.object({
    kind: z.literal('student'),
    center_code: z.string().max(32),
    student_number: z.coerce.number().int().min(1).max(999_999_999),
    password: z.string().min(1).max(200),
  }),
]);

Deno.serve(handler(async ({ req, ip }) => {
  const started = Date.now();
  const body = await readBody(req, Body);

  // Only failures count: many honest people share one address (A14).
  const ipBucket = await bucket('login-ip', ip);
  await ensureNotLocked(ipBucket);
  const key = body.kind === 'username'
    ? `u:${normalizeUsername(body.username)}`
    : `s:${normalizeCenterCode(body.center_code)}:${body.student_number}`;
  const accountBucket = await bucket('login-acct', key);
  await ensureNotLocked(accountBucket);

  let email: string | null = null;
  let centerId: string | null = null;
  if (body.kind === 'username') {
    const rows = await rpc<{ active: boolean }[]>('svc_resolve_username', { p_username: body.username });
    if (rows[0]?.active) email = await usernameEmail(body.username);
  } else {
    const rows = await rpc<{ center_id: string; user_id: string | null; active: boolean }[]>('svc_resolve_student', {
      p_center_code: body.center_code,
      p_student_number: body.student_number,
    });
    const r = rows[0];
    centerId = r?.center_id ?? null;
    if (r?.active && r.user_id) email = await studentEmail(r.center_id, body.student_number);
  }

  try {
    if (!email) throw invalidCredentials();
    const session = await passwordSignIn(email, body.password, ip);
    await reset(accountBucket);
    const info = await accountInfo(session.user_id);
    await audit(
      info?.center_id ?? null,
      'auth.login',
      'account',
      session.user_id,
      { kind: info?.kind },
      session.user_id,
    );
    return {
      body: {
        session,
        account: {
          kind: info?.kind,
          display_name: info?.display_name,
          must_change_password: info?.must_change_password ?? false,
          center_id: info?.center_id ?? null,
        },
      },
    };
  } catch (e) {
    if (!(e instanceof AppError) || e.code !== 'invalid_credentials') throw e;
    // 5 failures in 15 min → lock 5 min, doubling on each further lock (max 24 h).
    const locked = await failure(accountBucket, 5, 900, 300);
    await failure(ipBucket, 100, 600, 300);
    if (locked) await audit(centerId, 'auth.lockout', 'login', null, { kind: body.kind }, null);
    await minDelay(started, 400);
    throw invalidCredentials();
  }
}));
