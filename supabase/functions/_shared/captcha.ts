import { captchaConfig } from './env.ts';
import { AppError } from './errors.ts';

/** Verifies a Cloudflare Turnstile token server-side. Fails closed. */
export async function verifyCaptcha(token: string | undefined, ip: string): Promise<void> {
  const cfg = captchaConfig();
  if (cfg.provider === 'none') return; // local development only (see env.ts)
  if (!token) throw new AppError('captcha_failed', 400);
  const form = new FormData();
  form.append('secret', cfg.secret);
  form.append('response', token);
  if (ip !== 'unknown') form.append('remoteip', ip);
  try {
    const res = await fetch('https://challenges.cloudflare.com/turnstile/v0/siteverify', {
      method: 'POST',
      body: form,
      signal: AbortSignal.timeout(5000),
    });
    const data = (await res.json()) as { success?: boolean };
    if (!data.success) throw new AppError('captcha_failed', 400);
  } catch (e) {
    if (e instanceof AppError) throw e;
    throw new AppError('captcha_failed', 400);
  }
}
