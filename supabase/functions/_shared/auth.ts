import { adminClient } from './supabase.ts';
import { unauthorized } from './errors.ts';

export type Caller = { userId: string; aal: 'aal1' | 'aal2'; sessionId?: string; accessToken: string };

/** Verifies the caller's access token (signature + expiry) and returns identity. */
export async function requireUser(req: Request): Promise<Caller> {
  const header = req.headers.get('authorization') ?? '';
  const token = header.startsWith('Bearer ') ? header.slice(7) : '';
  if (!token) throw unauthorized();
  const { data, error } = await adminClient().auth.getClaims(token);
  const claims = data?.claims as Record<string, unknown> | undefined;
  if (error || !claims?.sub || claims.role !== 'authenticated') throw unauthorized();
  return {
    userId: String(claims.sub),
    aal: claims.aal === 'aal2' ? 'aal2' : 'aal1',
    sessionId: typeof claims.session_id === 'string' ? claims.session_id : undefined,
    accessToken: token,
  };
}
