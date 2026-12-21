// Platform admin (TOTP, AAL2) creates a center and its owner login. The
// password (typed or generated) is returned ONCE and never stored retrievably.
import { z } from '../_shared/deps.ts';
import { handler, readBody } from '../_shared/http.ts';
import { forbidden } from '../_shared/errors.ts';
import { centerCode, personName, username } from '../_shared/schemas.ts';
import { requireUser } from '../_shared/auth.ts';
import { usernameEmail } from '../_shared/identity.ts';
import { createAuthUser, deleteAuthUser, enforcePassword } from '../_shared/accounts.ts';
import { randomPassword } from '../_shared/crypto.ts';
import { rpc } from '../_shared/supabase.ts';

const Body = z.object({
  name: z.string().trim().min(2).max(120),
  center_code: centerCode.optional(),
  owner_username: username,
  owner_display_name: personName,
  owner_password: z.string().min(1).max(200).optional(),
});

Deno.serve(handler(async ({ req }) => {
  const caller = await requireUser(req);
  if (caller.aal !== 'aal2') throw forbidden();
  const body = await readBody(req, Body);

  const password = body.owner_password ?? randomPassword(12);
  if (body.owner_password) enforcePassword(password, [body.owner_username]);

  const userId = await createAuthUser(await usernameEmail(body.owner_username), password);
  try {
    const rows = await rpc<{ center_id: string; center_code: string }[]>('svc_create_center', {
      p_actor: caller.userId,
      p_code: body.center_code ?? null,
      p_name: body.name,
      p_owner_user_id: userId,
      p_owner_username: body.owner_username,
      p_owner_display_name: body.owner_display_name,
    });
    return {
      status: 201,
      body: {
        center_id: rows[0].center_id,
        center_code: rows[0].center_code,
        owner_username: body.owner_username,
        owner_password: password,
      },
    };
  } catch (e) {
    await deleteAuthUser(userId);
    throw e;
  }
}));
