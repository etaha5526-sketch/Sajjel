// Reset another user's password (CLAUDE.md §6): owner → own staff, admin (AAL2)
// → any non-admin. Students: admin only, found by center code + number.
// Generates a temporary password shown ONCE; the target must change it at next
// login. All of the target's sessions are revoked.
import { z } from '../_shared/deps.ts';
import { handler, readBody } from '../_shared/http.ts';
import { AppError, forbidden } from '../_shared/errors.ts';
import { requireUser } from '../_shared/auth.ts';
import { adminClient, rpc } from '../_shared/supabase.ts';
import { randomPassword } from '../_shared/crypto.ts';
import { centerCode, studentNumber } from '../_shared/schemas.ts';
import { accountInfo } from '../_shared/accounts.ts';
import { audit } from '../_shared/audit.ts';
import { bucket } from '../_shared/identity.ts';
import { hit } from '../_shared/ratelimit.ts';

const Body = z.union([
  z.object({ user_id: z.uuid() }),
  z.object({ center_code: centerCode, student_number: studentNumber }),
]);

Deno.serve(handler(async ({ req }) => {
  const caller = await requireUser(req);
  const body = await readBody(req, Body);
  await hit(await bucket('pwreset', caller.userId), 30, 3600, 3600);

  let target: string | null = 'user_id' in body ? body.user_id : null;
  if ('center_code' in body) {
    // Before the lookup, so nobody else learns whether a student exists.
    const actor = await accountInfo(caller.userId);
    if (actor?.kind !== 'platform_admin' || actor.disabled || caller.aal !== 'aal2') throw forbidden();
    const found = await rpc<{ user_id: string | null }[]>('svc_resolve_student', {
      p_center_code: body.center_code,
      p_student_number: body.student_number,
    });
    target = found[0]?.user_id ?? null;
    // Not activated yet: the center issues a new activation code instead.
    if (!target) throw new AppError('not_found', 404, { hint: found[0] ? 'not_activated' : 'unknown_student' });
  }

  const rows = await rpc<{ allowed: boolean; center_id: string | null }[]>('svc_can_reset_password', {
    p_actor: caller.userId,
    p_actor_aal2: caller.aal === 'aal2',
    p_target: target,
  });
  if (!rows[0]?.allowed) throw forbidden();

  const temporary = randomPassword(12);
  await rpc('svc_permit_password_change', { p_user_id: target });
  const upd = await adminClient().auth.admin.updateUserById(target!, { password: temporary });
  if (upd.error) throw new AppError('internal', 500);
  await rpc('svc_revoke_sessions', { p_user_id: target, p_keep_session: null });
  await rpc('svc_set_must_change_password', { p_user_id: target, p_value: true });
  await audit(rows[0].center_id, 'account.password_reset', 'account', target, {}, caller.userId);
  return { body: { temporary_password: temporary } };
}));
