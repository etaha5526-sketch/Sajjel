import { assert, assertEquals, assertMatch, assertNotEquals } from 'jsr:@std/assert@1.0.19';
import { checkPassword } from '../_shared/password.ts';
import { randomPassword, safeEqual } from '../_shared/crypto.ts';
import { bucket, studentEmail, usernameEmail } from '../_shared/identity.ts';
import { centerCode, username } from '../_shared/schemas.ts';

Deno.test('password policy', () => {
  assertEquals(checkPassword('short1', []), 'too_short');
  assertEquals(checkPassword('12345678', []), 'too_common');
  assertEquals(checkPassword('Password123', []), 'too_common');
  assertEquals(checkPassword('ahmed.ali', ['ahmed.ali']), 'matches_identity');
  assertEquals(checkPassword('01012345678', ['01012345678']), 'matches_identity');
  assertEquals(checkPassword('aaaaaaaaaa', []), 'too_simple');
  assertEquals(checkPassword('abcdefgh', []), 'too_simple');
  assertEquals(checkPassword('87654321x'.slice(0, 8), []), 'too_common');
  assertEquals(checkPassword('a'.repeat(73), []), 'too_long');
  assertEquals(checkPassword('نجمة-الصباح-٢٠٢٦', ['ahmed']), null);
  assertEquals(checkPassword('Green-Tea-Mug-42', ['ahmed', 1001]), null);
});

Deno.test('temporary passwords are random, long and unambiguous', () => {
  const a = randomPassword(12);
  const b = randomPassword(12);
  assertEquals(a.length, 12);
  assertNotEquals(a, b);
  assertMatch(a, /^[a-km-zA-HJ-NP-Z2-9]+$/);
  assertEquals(checkPassword(a, []), null);
});

Deno.test('safeEqual', () => {
  assert(safeEqual('abc', 'abc'));
  assert(!safeEqual('abc', 'abd'));
  assert(!safeEqual('abc', 'abcd'));
});

Deno.test('synthetic emails are stable, normalized and not derivable from the login', async () => {
  const e1 = await usernameEmail('Owner.A ');
  const e2 = await usernameEmail('owner.a');
  assertEquals(e1, e2);
  assertMatch(e1, /^[0-9a-f]{40}@accounts\.invalid$/);
  assert(!e1.includes('owner'));
  assertNotEquals(await studentEmail('c1', 1), await studentEmail('c1', 2));
  assertNotEquals(await studentEmail('c1', 1), await studentEmail('c2', 1));
});

Deno.test('rate-limit buckets hide raw values', async () => {
  const b = await bucket('login-ip', '203.0.113.9');
  assertMatch(b, /^login-ip:[0-9a-f]{40}$/);
  assert(!b.includes('203'));
});

Deno.test('schemas normalize and reject bad input', () => {
  assertEquals(username.parse(' Ahmed.Ali '), 'ahmed.ali');
  assert(!username.safeParse('ab').success);
  assert(!username.safeParse('bad name').success);
  assertEquals(centerCode.parse('ABC123'), 'abc123');
  assert(!centerCode.safeParse('a-b').success);
});
