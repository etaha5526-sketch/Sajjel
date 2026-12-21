// Reset another user's password (CLAUDE.md §6): owner → own staff/students,
// staff with students.reset_password → own students, admin (AAL2) → any
// non-admin. Generates a temporary password shown ONCE; the target must change
// it at next login. All of the target's sessions are revoked.
import { z } from '../_shared/deps.ts';
import { handler, readBody } from '../_shared/http.ts';
import { AppError, forbidden } from '../_shared/errors.ts';
import { requireUser } from '../_shared/auth.ts';
import { adminClient, rpc } from '../_shared/supabase.ts';
import { randomPassword } from '../_shared/crypto.ts';
import { audit } from '../_shared/audit.ts';
import { bucket } from '../_shared/identity.ts';
import { hit } from '../_shared/ratelimit.ts';

const Body = z.union([
  z.object({ user_id: z.uuid() }),
  z.object({ student_id: z.uuid() }),
]);

Deno.serve(handler(async ({ req }) => {
  const caller = await requireUser(req);
  const body = await readBody(req, Body);
  await hit(await bucket('pwreset', caller.userId), 30, 3600, 3600);

  let target: string | null = 'user_id' in body ? body.user_id : null;
  if ('student_id' in body) {
    const { data } = await adminClient().from('students').select('user_id').eq('id', body.student_id).maybeSingle();
    target = data?.user_id ?? null;
    // Not activated yet: the center issues a new activation code instead.
    if (!target) throw new AppError('not_found', 404, { hint: 'not_activated' });
  }

  const rows = await rpc<{ allowed: boolean; center_id: string | null }[]>('svc_can_reset_password', {
    p_actor: caller.userId,
    p_actor_aal2: caller.aal === 'aal2',
    p_target: target,
  });
  if (!rows[0]?.allowed) throw forbidden();

  const temporary = randomPassword(12);
  const upd = await adminClient().auth.admin.updateUserById(target!, { password: temporary });
  if (upd.error) throw new AppError('internal', 500);
  await rpc('svc_revoke_sessions', { p_user_id: target, p_keep_session: null });
  await rpc('svc_set_must_change_password', { p_user_id: target, p_value: true });
  await audit(rows[0].center_id, 'account.password_reset', 'account', target, {}, caller.userId);
  return { body: { temporary_password: temporary } };
}));
