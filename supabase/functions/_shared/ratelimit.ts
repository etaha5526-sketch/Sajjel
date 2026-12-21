import { rpc } from './supabase.ts';
import { rateLimited } from './errors.ts';

type Hit = { allowed: boolean; retry_after_seconds: number }[];

/** Counts a hit; throws rate_limited when the bucket is (or becomes) locked. */
export async function hit(bucket: string, max: number, windowSeconds: number, lockSeconds: number): Promise<void> {
  const rows = await rpc<Hit>('svc_rate_limit_hit', {
    p_bucket: bucket,
    p_max: max,
    p_window_seconds: windowSeconds,
    p_lock_seconds: lockSeconds,
  });
  const r = rows[0];
  if (!r?.allowed) throw rateLimited(r?.retry_after_seconds ?? lockSeconds);
}

/** Throws if the bucket is currently locked, without counting a hit. */
export async function ensureNotLocked(bucket: string): Promise<void> {
  const seconds = await rpc<number>('svc_rate_limit_locked', { p_bucket: bucket });
  if (seconds > 0) throw rateLimited(seconds);
}

/** Records a failure; the `max`-th failure within the window locks the bucket. Returns true if it locked. */
export async function failure(
  bucket: string,
  max: number,
  windowSeconds: number,
  lockSeconds: number,
): Promise<boolean> {
  // rate_limit_hit allows `p_max` hits and locks on the next one.
  const rows = await rpc<Hit>('svc_rate_limit_hit', {
    p_bucket: bucket,
    p_max: max - 1,
    p_window_seconds: windowSeconds,
    p_lock_seconds: lockSeconds,
  });
  return !rows[0]?.allowed;
}

export async function reset(bucket: string): Promise<void> {
  await rpc('svc_rate_limit_reset', { p_bucket: bucket });
}
