import { accountsEmailDomain, identityPepper } from './env.ts';
import { hmacHex } from './crypto.ts';

export const normalizeUsername = (u: string) => u.trim().toLowerCase();
export const normalizeCenterCode = (c: string) => c.trim().toLowerCase();

/**
 * Synthetic auth email for a login (ADR-0014). The local part is a peppered
 * HMAC, so nobody can derive it and call Supabase Auth directly to bypass the
 * login wrapper's rate limits. It is never shown to users.
 */
async function syntheticEmail(loginKey: string): Promise<string> {
  const local = (await hmacHex(identityPepper(), `login:${loginKey}`)).slice(0, 40);
  return `${local}@${accountsEmailDomain()}`;
}

export const usernameEmail = (username: string) => syntheticEmail(`u:${normalizeUsername(username)}`);

/** Students are keyed by center id (stable even if the center code changes). */
export const studentEmail = (centerId: string, studentNumber: number) =>
  syntheticEmail(`s:${centerId}:${studentNumber}`);

/** Rate-limit bucket key: peppered hash, so raw usernames/IPs are not stored. */
export async function bucket(kind: string, value: string): Promise<string> {
  return `${kind}:${(await hmacHex(identityPepper(), `rl:${kind}:${value}`)).slice(0, 40)}`;
}
