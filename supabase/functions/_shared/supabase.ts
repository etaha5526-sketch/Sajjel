import { createClient, type SupabaseClient } from './deps.ts';
import { secretKey, supabaseUrl } from './env.ts';
import { AppError } from './errors.ts';

let admin: SupabaseClient | undefined;

/** Admin client (secret key). Never persists sessions. */
export function adminClient(): SupabaseClient {
  admin ??= createClient(supabaseUrl(), secretKey(), {
    auth: { persistSession: false, autoRefreshToken: false, detectSessionInUrl: false },
  });
  return admin;
}

/** Calls an svc_* RPC; maps PostgREST errors (PTxxx → HTTP xxx) to AppError. */
export async function rpc<T>(fn: string, args: Record<string, unknown>): Promise<T> {
  const { data, error } = await adminClient().rpc(fn, args);
  if (error) throw mapDbError(error);
  return data as T;
}

export function mapDbError(error: { code?: string; message?: string }): AppError {
  switch (error.code) {
    case 'PT403':
    case '42501':
      return new AppError('forbidden', 403);
    case 'PT404':
      return new AppError('not_found', 404);
    case 'PT409':
    case '23505':
      return new AppError('conflict', 409);
    case 'PT422':
    case '23514':
      return new AppError('validation_failed', 422);
    case 'PT429':
      return new AppError('rate_limited', 429);
    default:
      return new AppError('internal', 500);
  }
}
