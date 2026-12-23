// Change own password: old password required, new must differ and pass the
// policy. Revokes all other sessions and clears must_change_password.
import { z } from '../_shared/deps.ts';
import { handler, readBody } from '../_shared/http.ts';
import { AppError, invalidCredentials, unauthorized } from '../_shared/errors.ts';
import { password } from '../_shared/schemas.ts';
import { requireUser } from '../_shared/auth.ts';
import { bucket } from '../_shared/identity.ts';
import { ensureNotLocked, failure, reset } from '../_shared/ratelimit.ts';
import { accountInfo, enforcePassword } from '../_shared/accounts.ts';
import { adminClient, rpc } from '../_shared/supabase.ts';
import { passwordSignIn } from '../_shared/session.ts';
import { audit } from '../_shared/audit.ts';

const Body = z.object({ old_password: password, new_password: password });

Deno.serve(handler(async ({ req, ip }) => {
  const caller = await requireUser(req);
  const body = await readBody(req, Body);
  const info = await accountInfo(caller.userId);
  if (!info || info.disabled) throw unauthorized();

  const b = await bucket('pwchange', caller.userId);
  await ensureNotLocked(b);

  const { data, error } = await adminClient().auth.admin.getUserById(caller.userId);
  if (error || !data.user?.email) throw unauthorized();
  try {
    await passwordSignIn(data.user.email, body.old_password, ip);
  } catch (e) {
    if (e instanceof AppError && e.code === 'invalid_credentials') {
      await failure(b, 5, 900, 900);
      throw invalidCredentials();
    }
    throw e;
  }
  await reset(b);

  if (body.new_password === body.old_password) throw new AppError('weak_password', 422, { reason: 'same_as_old' });
  enforcePassword(body.new_password, [info.username, info.student_number, info.phone]);

  await rpc('svc_permit_password_change', { p_user_id: caller.userId });
  const upd = await adminClient().auth.admin.updateUserById(caller.userId, { password: body.new_password });
  if (upd.error) throw new AppError('internal', 500);
  // Keep only the session making this request; every other device is signed out.
  await rpc('svc_revoke_sessions', { p_user_id: caller.userId, p_keep_session: caller.sessionId ?? null });
  await rpc('svc_set_must_change_password', { p_user_id: caller.userId, p_value: false });
  await audit(info.center_id, 'account.password_change', 'account', caller.userId, {}, caller.userId);
  // The app refreshes its session to receive updated claims.
  return { body: { ok: true } };
}));
