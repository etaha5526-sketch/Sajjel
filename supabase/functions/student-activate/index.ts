// Student first-time activation (CLAUDE.md §6): center code + student number
// (+ one-time activation code when the center requires it) → the student sets
// a password. Identical error for any wrong part (no enumeration).
import { z } from '../_shared/deps.ts';
import { handler, readBody } from '../_shared/http.ts';
import { AppError, invalidCredentials } from '../_shared/errors.ts';
import { activationCode, captchaToken, centerCode, password, studentNumber } from '../_shared/schemas.ts';
import { bucket, studentEmail } from '../_shared/identity.ts';
import { ensureNotLocked, failure } from '../_shared/ratelimit.ts';
import { verifyCaptcha } from '../_shared/captcha.ts';
import { createAuthUser, deleteAuthUser, enforcePassword, minDelay } from '../_shared/accounts.ts';
import { rpc } from '../_shared/supabase.ts';
import { passwordSignIn } from '../_shared/session.ts';
import { audit } from '../_shared/audit.ts';

const Body = z.object({
  center_code: centerCode,
  student_number: studentNumber,
  activation_code: activationCode,
  password,
  captcha_token: captchaToken,
});

Deno.serve(handler(async ({ req, ip }) => {
  const started = Date.now();
  const body = await readBody(req, Body);
  // Only failures count: a whole class may activate on the center's Wi-Fi (A14).
  const ipBucket = await bucket('activate-ip', ip);
  await ensureNotLocked(ipBucket);
  const accountBucket = await bucket('activate-acct', `${body.center_code}:${body.student_number}`);
  await ensureNotLocked(accountBucket);
  await verifyCaptcha(body.captcha_token, ip);

  const fail = async (): Promise<never> => {
    const locked = await failure(accountBucket, 5, 3600, 3600);
    await failure(ipBucket, 100, 3600, 900);
    if (locked) await audit(null, 'auth.activation_lockout', 'student', null, {}, null);
    await minDelay(started, 400);
    throw invalidCredentials();
  };

  const studentId = await rpc<string | null>('svc_check_activation', {
    p_center_code: body.center_code,
    p_student_number: body.student_number,
    p_code: body.activation_code ?? null,
  });
  if (!studentId) return await fail();

  // Policy is checked only after the identity is proven, so it reveals nothing.
  enforcePassword(body.password, [body.student_number, body.center_code]);

  const rows = await rpc<{ center_id: string }[]>('svc_resolve_student', {
    p_center_code: body.center_code,
    p_student_number: body.student_number,
  });
  const email = await studentEmail(rows[0].center_id, body.student_number);
  let userId: string;
  try {
    userId = await createAuthUser(email, body.password);
  } catch (e) {
    if (e instanceof AppError && e.code === 'username_taken') return await fail();
    throw e;
  }
  const ok = await rpc<boolean>('svc_complete_activation', {
    p_student_id: studentId,
    p_user_id: userId,
    p_code: body.activation_code ?? null,
  }).catch(async (e) => {
    await deleteAuthUser(userId);
    throw e;
  });
  if (!ok) {
    await deleteAuthUser(userId);
    return await fail();
  }
  const session = await passwordSignIn(email, body.password, ip);
  return {
    status: 201,
    body: {
      session,
      account: { kind: 'student', must_change_password: false, center_id: rows[0].center_id },
    },
  };
}));
