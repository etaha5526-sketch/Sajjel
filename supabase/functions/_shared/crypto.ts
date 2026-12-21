const encoder = new TextEncoder();

/** Hex HMAC-SHA256. Used for synthetic emails and rate-limit buckets. */
export async function hmacHex(key: string, message: string): Promise<string> {
  const cryptoKey = await crypto.subtle.importKey(
    'raw',
    encoder.encode(key),
    { name: 'HMAC', hash: 'SHA-256' },
    false,
    ['sign'],
  );
  const sig = await crypto.subtle.sign('HMAC', cryptoKey, encoder.encode(message));
  return Array.from(new Uint8Array(sig), (b) => b.toString(16).padStart(2, '0')).join('');
}

// No 0/O, 1/l/I to avoid confusion when the password is read aloud or typed.
const TEMP_ALPHABET = 'abcdefghjkmnpqrstuvwxyzABCDEFGHJKMNPQRSTUVWXYZ23456789';

/** Random temporary password, shown once; uniform via rejection sampling. */
export function randomPassword(length = 12): string {
  const out: string[] = [];
  const max = 256 - (256 % TEMP_ALPHABET.length);
  while (out.length < length) {
    const buf = crypto.getRandomValues(new Uint8Array(length * 2));
    for (const b of buf) {
      if (b < max && out.length < length) out.push(TEMP_ALPHABET[b % TEMP_ALPHABET.length]);
    }
  }
  return out.join('');
}

/** Constant-time-ish string comparison for equal-length secrets. */
export function safeEqual(a: string, b: string): boolean {
  if (a.length !== b.length) return false;
  let diff = 0;
  for (let i = 0; i < a.length; i++) diff |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return diff === 0;
}
