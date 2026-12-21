/**
 * Password policy (CLAUDE.md §6): at least 8 chars, at most 72 bytes (bcrypt
 * limit), not common, not equal to the username / student number / phone,
 * not a single repeated character or a simple sequence.
 */
export type PasswordProblem = 'too_short' | 'too_long' | 'too_common' | 'matches_identity' | 'too_simple';

// Local blocklist of very common passwords (lowercase). Extend as needed.
const COMMON = new Set([
  '12345678',
  '123456789',
  '1234567890',
  '0123456789',
  '87654321',
  '11111111',
  '00000000',
  '12341234',
  '11223344',
  '123123123',
  '123321123',
  '1q2w3e4r',
  '1q2w3e4r5t',
  'qwertyui',
  'qwerty123',
  'qwerty12',
  'password',
  'password1',
  'password123',
  'passw0rd',
  'iloveyou',
  'abcd1234',
  'abc12345',
  'aa123456',
  'a1234567',
  'asdfghjk',
  'zxcvbnm1',
  'admin123',
  'administrator',
  'welcome1',
  'letmein1',
  'sunshine',
  'princess',
  'football',
  'baseball',
  'superman',
  'whatever',
  'trustno1',
  'starwars',
  'dragon12',
  'monkey12',
  'master12',
  'mohamed1',
  'mohamed123',
  'ahmed123',
  'ahmed1234',
  'mahmoud1',
  'egypt123',
  'misr1234',
  'cairo123',
  'allah123',
  'bismillah',
  'teacher1',
  'student1',
  'student123',
  'school123',
  '01000000000',
  '01111111111',
  '01222222222',
]);

const SEQUENCES = ['0123456789', 'abcdefghijklmnopqrstuvwxyz', 'qwertyuiop', 'asdfghjkl', 'zxcvbnm'];

function isSimple(p: string): boolean {
  const lower = p.toLowerCase();
  if (new Set(lower).size <= 2) return true;
  for (const seq of SEQUENCES) {
    const rev = [...seq].reverse().join('');
    if (seq.includes(lower) || rev.includes(lower)) return true;
  }
  return false;
}

export function checkPassword(
  password: string,
  identity: Array<string | number | null | undefined>,
): PasswordProblem | null {
  if (password.length < 8) return 'too_short';
  if (new TextEncoder().encode(password).length > 72) return 'too_long';
  const lower = password.toLowerCase();
  if (COMMON.has(lower)) return 'too_common';
  for (const id of identity) {
    if (id === null || id === undefined) continue;
    const s = String(id).trim().toLowerCase();
    if (s.length >= 3 && (lower === s || (lower.includes(s) && s.length >= lower.length - 2))) {
      return 'matches_identity';
    }
  }
  if (isSimple(password)) return 'too_simple';
  return null;
}
