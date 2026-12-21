// Center owner creates a staff login with permissions. Password (typed or
// generated) returned ONCE; the staff member must change it at first login.
import { z } from '../_shared/deps.ts';
import { handler, readBody } from '../_shared/http.ts';
import { personName, staffPermission, username } from '../_shared/schemas.ts';
import { requireUser } from '../_shared/auth.ts';
import { usernameEmail } from '../_shared/identity.ts';
import { createAuthUser, deleteAuthUser, enforcePassword } from '../_shared/accounts.ts';
import { randomPassword } from '../_shared/crypto.ts';
import { rpc } from '../_shared/supabase.ts';

const Body = z.object({
  username,
  display_name: personName,
  permissions: z.array(staffPermission).max(15).default([]),
  password: z.string().min(1).max(200).optional(),
});

Deno.serve(handler(async ({ req }) => {
  const caller = await requireUser(req);
  const body = await readBody(req, Body);
  const password = body.password ?? randomPassword(12);
  if (body.password) enforcePassword(password, [body.username]);

  const userId = await createAuthUser(await usernameEmail(body.username), password);
  try {
    const centerId = await rpc<string>('svc_create_staff', {
      p_actor: caller.userId,
      p_user_id: userId,
      p_username: body.username,
      p_display_name: body.display_name,
      p_permissions: [...new Set(body.permissions)],
    });
    return { status: 201, body: { user_id: userId, center_id: centerId, username: body.username, password } };
  } catch (e) {
    await deleteAuthUser(userId);
    throw e;
  }
}));
