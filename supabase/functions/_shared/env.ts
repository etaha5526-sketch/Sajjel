/** Environment access. Secrets are read here and never logged. */

export type AppEnv = 'local' | 'dev' | 'staging' | 'prod';

export function appEnv(): AppEnv {
  const v = Deno.env.get('APP_ENV') ?? 'local';
  return (['local', 'dev', 'staging', 'prod'] as const).includes(v as AppEnv) ? (v as AppEnv) : 'local';
}

function required(name: string): string {
  const v = Deno.env.get(name);
  if (!v) throw new Error(`missing env ${name}`);
  return v;
}

function namedKey(jsonVar: string, singleVars: string[]): string {
  const json = Deno.env.get(jsonVar);
  if (json) {
    const parsed = JSON.parse(json) as Record<string, string>;
    if (parsed.default) return parsed.default;
  }
  for (const name of singleVars) {
    const v = Deno.env.get(name);
    if (v) return v;
  }
  throw new Error(`missing ${jsonVar}`);
}

export const supabaseUrl = () => required('SUPABASE_URL');

/** Secret key (bypasses RLS). Edge Functions only. */
export const secretKey = () =>
  namedKey('SUPABASE_SECRET_KEYS', [
    'SUPABASE_SECRET_KEY',
    'SUPABASE_INTERNAL_SECRET_KEY',
    'SUPABASE_SERVICE_ROLE_KEY',
  ]);

/**
 * Pepper for synthetic login emails and rate-limit bucket keys (ADR-0014).
 * Required outside local development; rotating it requires re-keying emails.
 */
export function identityPepper(): string {
  const v = Deno.env.get('IDENTITY_PEPPER');
  if (v && v.length >= 32) return v;
  if (appEnv() === 'local') return 'local-development-pepper-not-secret-000000';
  throw new Error('IDENTITY_PEPPER must be set (>= 32 chars)');
}

/** Domain for synthetic auth emails. `.invalid` can never receive mail (RFC 2606). */
export const accountsEmailDomain = () => Deno.env.get('ACCOUNTS_EMAIL_DOMAIN') ?? 'accounts.invalid';

export type CaptchaConfig = { provider: 'turnstile'; secret: string } | { provider: 'none' };

/** CAPTCHA is mandatory outside local development (fails closed). */
export function captchaConfig(): CaptchaConfig {
  const secret = Deno.env.get('TURNSTILE_SECRET_KEY');
  if (secret) return { provider: 'turnstile', secret };
  if (appEnv() === 'local') return { provider: 'none' };
  throw new Error('TURNSTILE_SECRET_KEY must be set outside local');
}

/** Browser origins allowed to call the functions. Mobile apps send no Origin. */
export const allowedOrigins = () =>
  (Deno.env.get('ALLOWED_ORIGINS') ?? '').split(',').map((s) => s.trim()).filter(Boolean);
