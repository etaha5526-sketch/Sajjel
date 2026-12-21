/** Stable error codes returned to the app. Messages are localized client-side. */
export type ErrorCode =
  | 'bad_request'
  | 'validation_failed'
  | 'invalid_credentials'
  | 'unauthorized'
  | 'forbidden'
  | 'not_found'
  | 'conflict'
  | 'username_taken'
  | 'weak_password'
  | 'captcha_failed'
  | 'rate_limited'
  | 'method_not_allowed'
  | 'payload_too_large'
  | 'internal';

export class AppError extends Error {
  constructor(
    readonly code: ErrorCode,
    readonly status: number,
    readonly details?: Record<string, unknown>,
  ) {
    super(code);
  }
}

export const invalidCredentials = () => new AppError('invalid_credentials', 401);
export const forbidden = () => new AppError('forbidden', 403);
export const unauthorized = () => new AppError('unauthorized', 401);
export const rateLimited = (retryAfterSeconds: number) =>
  new AppError('rate_limited', 429, { retry_after_seconds: retryAfterSeconds });
