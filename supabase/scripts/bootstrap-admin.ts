// One-time creation of the first platform admin (CLAUDE.md §6).
//
// Run from a trusted machine with the environment's secret key:
//   SUPABASE_URL=... SUPABASE_SECRET_KEY=... IDENTITY_PEPPER=... APP_ENV=prod \
//   deno run --allow-env --allow-net supabase/scripts/bootstrap-admin.ts <username> "<display name>"
// The password is read from the ADMIN_PASSWORD env var or prompted. Never put
// it in shell history or files. After the first login the admin MUST enroll
// TOTP in the admin app; admin functions require AAL2.
import { createClient } from '../functions/_shared/deps.ts';
import { usernameEmail } from '../functions/_shared/identity.ts';
import { checkPassword } from '../functions/_shared/password.ts';

export async function bootstrapAdmin(
  url: string,
  secretKey: string,
  username: string,
  password: string,
  displayName: string,
): Promise<string> {
  const problem = checkPassword(password, [username]);
  if (problem || password.length < 12) {
    throw new Error(`weak admin password (${problem ?? 'min 12 chars'})`);
  }
  const admin = createClient(url, secretKey, {
    auth: { persistSession: false, autoRefreshToken: false },
  });
  const { data, error } = await admin.auth.admin.createUser({
    email: await usernameEmail(username),
    password,
    email_confirm: true,
  });
  if (error || !data.user) {
    throw new Error(`could not create auth user: ${error?.message}`);
  }
  const { error: rpcError } = await admin.rpc('svc_bootstrap_admin', {
    p_user_id: data.user.id,
    p_username: username,
    p_display_name: displayName,
  });
  if (rpcError) {
    await admin.auth.admin.deleteUser(data.user.id);
    throw new Error(`bootstrap refused: ${rpcError.message}`);
  }
  return data.user.id;
}

if (import.meta.main) {
  const [username, displayName] = Deno.args;
  if (!username || !displayName) {
    console.error('usage: bootstrap-admin.ts <username> "<display name>"');
    Deno.exit(2);
  }
  const url = Deno.env.get('SUPABASE_URL');
  const key = Deno.env.get('SUPABASE_SECRET_KEY');
  if (!url || !key) {
    console.error('SUPABASE_URL and SUPABASE_SECRET_KEY are required');
    Deno.exit(2);
  }
  const password = Deno.env.get('ADMIN_PASSWORD') ??
    prompt('Admin password (min 12 chars):') ?? '';
  const id = await bootstrapAdmin(url, key, username, password, displayName);
  console.log(
    `Admin created (${id}). Sign in to the admin app and enroll TOTP now.`,
  );
}
