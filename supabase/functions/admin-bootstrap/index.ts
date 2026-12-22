// Creates the first platform admin of a hosted project from two temporary
// secrets the owner types in the dashboard (docs/RUNBOOK.md). It takes no
// input, answers no detail, and does nothing once an admin exists, so it is
// harmless without a login. The admin must change that password at first login.
import { handler } from '../_shared/http.ts';
import { AppError } from '../_shared/errors.ts';
import { checkPassword } from '../_shared/password.ts';
import { username } from '../_shared/schemas.ts';
import { usernameEmail } from '../_shared/identity.ts';
import { createAuthUser, deleteAuthUser } from '../_shared/accounts.ts';
import { rpc } from '../_shared/supabase.ts';

Deno.serve(handler(async () => {
  const name = username.safeParse(Deno.env.get('BOOTSTRAP_ADMIN_USERNAME') ?? '');
  const password = Deno.env.get('BOOTSTRAP_ADMIN_PASSWORD') ?? '';
  if (!name.success || password.length < 12 || checkPassword(password, [name.data])) {
    throw new AppError('not_found', 404);
  }
  const userId = await createAuthUser(await usernameEmail(name.data), password);
  try {
    await rpc('svc_bootstrap_admin', { p_user_id: userId, p_username: name.data, p_display_name: 'Admin' });
    await rpc('svc_set_must_change_password', { p_user_id: userId, p_value: true });
  } catch (e) {
    await deleteAuthUser(userId);
    throw e;
  }
  return { status: 201, body: { created: true } };
}));
