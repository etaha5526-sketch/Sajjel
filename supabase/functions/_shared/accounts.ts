import { adminClient, rpc } from './supabase.ts';
import { AppError } from './errors.ts';
import { checkPassword } from './password.ts';

export type AccountInfo = {
  kind: string;
  username: string | null;
  display_name: string;
  must_change_password: boolean;
  disabled: boolean;
  center_id: string | null;
  student_number: number | null;
  phone: string | null;
};

export async function accountInfo(userId: string): Promise<AccountInfo | null> {
  const rows = await rpc<AccountInfo[]>('svc_account_info', { p_user_id: userId });
  return rows[0] ?? null;
}

/** Throws weak_password (422) with a reason code the app localizes. */
export function enforcePassword(password: string, identity: Array<string | number | null | undefined>): void {
  const problem = checkPassword(password, identity);
  if (problem) throw new AppError('weak_password', 422, { reason: problem });
}

/** Creates a confirmed auth user with a synthetic email; maps "already exists". */
export async function createAuthUser(email: string, password: string): Promise<string> {
  const { data, error } = await adminClient().auth.admin.createUser({ email, password, email_confirm: true });
  if (error || !data.user) {
    if (error && (error.status === 422 || /already/i.test(error.message))) {
      throw new AppError('username_taken', 409);
    }
    throw new AppError('internal', 500);
  }
  return data.user.id;
}

/** Compensation when a later step fails: never leave an auth user without an account row. */
export async function deleteAuthUser(userId: string): Promise<void> {
  await adminClient().auth.admin.deleteUser(userId);
}

export function minDelay(startedAt: number, ms: number): Promise<void> {
  const wait = ms - (Date.now() - startedAt);
  return wait > 0 ? new Promise((r) => setTimeout(r, wait)) : Promise.resolve();
}
