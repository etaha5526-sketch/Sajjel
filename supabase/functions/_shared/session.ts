import { secretKey, supabaseUrl } from './env.ts';
import { AppError, invalidCredentials, rateLimited } from './errors.ts';

export type SessionTokens = {
  access_token: string;
  refresh_token: string;
  expires_at: number;
  token_type: string;
  user_id: string;
};

/**
 * Password sign-in on behalf of the user. Uses the secret key and forwards the
 * end-user IP (Sb-Forwarded-For) so Auth rate-limits per user IP, not per
 * function instance.
 */
export async function passwordSignIn(email: string, password: string, ip: string): Promise<SessionTokens> {
  const headers: Record<string, string> = { apikey: secretKey(), 'content-type': 'application/json' };
  if (ip !== 'unknown') headers['sb-forwarded-for'] = ip;
  const res = await fetch(`${supabaseUrl()}/auth/v1/token?grant_type=password`, {
    method: 'POST',
    headers,
    body: JSON.stringify({ email, password }),
    signal: AbortSignal.timeout(8000),
  });
  if (!res.ok) {
    // A busy or failing Auth server is not a wrong password.
    if (res.status === 429) throw rateLimited(60);
    if (res.status >= 500) throw new AppError('internal', 500);
    throw invalidCredentials();
  }
  const s = await res.json();
  return {
    access_token: s.access_token,
    refresh_token: s.refresh_token,
    expires_at: s.expires_at,
    token_type: s.token_type,
    user_id: s.user?.id,
  };
}
