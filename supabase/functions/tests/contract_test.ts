// End-to-end contract tests against the LOCAL stack (fresh `supabase db reset`).
// Run: supabase/scripts/test-functions.sh
// Covers: admin bootstrap → MFA (AAL2) → center creation → forced password
// change → staff creation → student registration/activation → logins with
// lockout → teacher signup → password reset → disabling an account.
import { assert, assertEquals, assertMatch, assertNotEquals } from 'jsr:@std/assert@1.0.19';
import { bootstrapAdmin } from '../../scripts/bootstrap-admin.ts';
import { usernameEmail } from '../_shared/identity.ts';

const API = Deno.env.get('API_URL') ?? 'http://127.0.0.1:54321';
const PUB = Deno.env.get('PUBLISHABLE_KEY') ?? '';
const SECRET = Deno.env.get('SECRET_KEY') ?? '';
const FN = `${API}/functions/v1`;

// deno-lint-ignore no-explicit-any
type Res = { status: number; body: any };

async function call(fn: string, body: unknown, token?: string, method = 'POST'): Promise<Res> {
  const headers: Record<string, string> = { apikey: PUB, 'content-type': 'application/json' };
  if (token) headers.authorization = `Bearer ${token}`;
  const r = await fetch(`${FN}/${fn}`, { method, headers, body: method === 'POST' ? JSON.stringify(body) : undefined });
  return { status: r.status, body: await r.json().catch(() => ({})) };
}

async function rest(path: string, token: string, body?: unknown): Promise<Res> {
  const r = await fetch(`${API}${path}`, {
    method: body === undefined ? 'GET' : 'POST',
    headers: { apikey: PUB, authorization: `Bearer ${token}`, 'content-type': 'application/json' },
    body: body === undefined ? undefined : JSON.stringify(body),
  });
  return { status: r.status, body: await r.json().catch(() => ({})) };
}

// deno-lint-ignore no-explicit-any
function claims(token: string): Record<string, any> {
  const part = token.split('.')[1].replace(/-/g, '+').replace(/_/g, '/');
  return JSON.parse(atob(part + '='.repeat((4 - (part.length % 4)) % 4)));
}

// RFC 6238 TOTP (SHA-1, 30 s, 6 digits) for the MFA step.
function base32Decode(s: string): Uint8Array<ArrayBuffer> {
  const alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';
  let bits = '';
  for (const c of s.replace(/=+$/, '').toUpperCase()) bits += alphabet.indexOf(c).toString(2).padStart(5, '0');
  const out = new Uint8Array(Math.floor(bits.length / 8));
  for (let i = 0; i < out.length; i++) out[i] = parseInt(bits.slice(i * 8, i * 8 + 8), 2);
  return out;
}
async function totp(secret: string): Promise<string> {
  const counter = Math.floor(Date.now() / 1000 / 30);
  const msg = new Uint8Array(8);
  new DataView(msg.buffer).setBigUint64(0, BigInt(counter));
  const key = await crypto.subtle.importKey('raw', base32Decode(secret), { name: 'HMAC', hash: 'SHA-1' }, false, [
    'sign',
  ]);
  const h = new Uint8Array(await crypto.subtle.sign('HMAC', key, msg));
  const o = h[h.length - 1] & 0xf;
  const n = ((h[o] & 0x7f) << 24) | (h[o + 1] << 16) | (h[o + 2] << 8) | h[o + 3];
  return String(n % 1_000_000).padStart(6, '0');
}

async function mfaUpgrade(token: string): Promise<string> {
  const h = { apikey: PUB, authorization: `Bearer ${token}`, 'content-type': 'application/json' };
  const f = await (await fetch(`${API}/auth/v1/factors`, {
    method: 'POST',
    headers: h,
    body: JSON.stringify({ factor_type: 'totp', friendly_name: 'contract-test' }),
  })).json();
  const c = await (await fetch(`${API}/auth/v1/factors/${f.id}/challenge`, { method: 'POST', headers: h })).json();
  const v = await (await fetch(`${API}/auth/v1/factors/${f.id}/verify`, {
    method: 'POST',
    headers: h,
    body: JSON.stringify({ challenge_id: c.id, code: await totp(f.totp.secret) }),
  })).json();
  return v.access_token;
}

// Test passwords are generated per run: none are written in the repo.
const strongPw = () => `Tp-${crypto.randomUUID()}`;

const login = (username: string, password: string) => call('auth-login', { kind: 'username', username, password });

Deno.test({
  name: 'identity flows end to end',
  ignore: !PUB || !SECRET,
  sanitizeResources: false,
  sanitizeOps: false,
  fn: async (t) => {
    const ADMIN_PW = strongPw();
    const OWNER_PW = strongPw();
    const STUDENT_PW = strongPw();
    const TEACHER_PW = strongPw();
    let adminToken = '';
    let centerCode = '';
    let ownerPw = '';
    let ownerToken = '';
    let staffToken = '';
    let staffPw = '';
    let studentNumber = 0;
    let activationCode = '';
    let studentId = '';
    let teacherId = '';
    let teacherCode = '';
    let teacherToken = '';
    let staffId = '';

    await t.step('bootstrap admin once', async () => {
      await bootstrapAdmin(API, SECRET, 'platform.admin', ADMIN_PW, 'Platform Admin');
      let refused = false;
      try {
        await bootstrapAdmin(API, SECRET, 'second.admin', strongPw(), 'Second');
      } catch {
        refused = true;
      }
      assert(refused, 'a second bootstrap must be refused');
      // Without the two temporary secrets the hosted variant does nothing.
      assertEquals((await call('admin-bootstrap', {})).status, 404);
    });

    await t.step('admin login (aal1) cannot create centers; with TOTP (aal2) can', async () => {
      const r = await login('platform.admin', ADMIN_PW);
      assertEquals(r.status, 200);
      assertEquals(r.body.account.kind, 'platform_admin');
      assertEquals(claims(r.body.session.access_token).app_role, 'platform_admin');
      const denied = await call('admin-create-center', {
        name: 'Center One',
        owner_username: 'owner.one',
        owner_display_name: 'Owner One',
      }, r.body.session.access_token);
      assertEquals(denied.status, 403);
      adminToken = await mfaUpgrade(r.body.session.access_token);
      assertEquals(claims(adminToken).aal, 'aal2');
    });

    await t.step('admin creates a center; password returned once', async () => {
      const r = await call('admin-create-center', {
        name: 'Center One',
        owner_username: 'owner.one',
        owner_display_name: 'Owner One',
      }, adminToken);
      assertEquals(r.status, 201);
      assertMatch(r.body.center_code, /^[0-9]{6}$/);
      assert(r.body.owner_password.length >= 12);
      centerCode = r.body.center_code;
      ownerPw = r.body.owner_password;
      const dup = await call('admin-create-center', {
        name: 'Center Dup',
        owner_username: 'owner.one',
        owner_display_name: 'Dup',
      }, adminToken);
      assertEquals(dup.status, 409);
      assertEquals(dup.body.error.code, 'username_taken');
    });

    await t.step('owner first login must change password', async () => {
      const r = await login('Owner.One', ownerPw);
      assertEquals(r.status, 200);
      assertEquals(r.body.account.must_change_password, true);
      const c = claims(r.body.session.access_token);
      assertEquals(c.app_role, 'center_owner');
      assertEquals(c.must_change_password, true);
      const tok = r.body.session.access_token;

      const wrongOld = await call('account-change-password', {
        old_password: 'nope-nope-1',
        new_password: OWNER_PW,
      }, tok);
      assertEquals(wrongOld.status, 401);
      const same = await call('account-change-password', { old_password: ownerPw, new_password: ownerPw }, tok);
      assertEquals(same.status, 422);
      assertEquals(same.body.error.details.reason, 'same_as_old');
      const weak = await call('account-change-password', { old_password: ownerPw, new_password: '12345678' }, tok);
      assertEquals(weak.body.error.details.reason, 'too_common');
      const ok = await call(
        'account-change-password',
        { old_password: ownerPw, new_password: OWNER_PW },
        tok,
      );
      assertEquals(ok.status, 200);

      const oldPw = await login('owner.one', ownerPw);
      assertEquals(oldPw.status, 401);
      const relog = await login('owner.one', OWNER_PW);
      assertEquals(relog.body.account.must_change_password, false);
      ownerToken = relog.body.session.access_token;
    });

    await t.step('owner creates staff with permissions', async () => {
      const r = await call('owner-create-staff', {
        username: 'staff.one',
        display_name: 'Staff One',
        permissions: ['students.read', 'students.write'],
      }, ownerToken);
      assertEquals(r.status, 201);
      staffPw = r.body.password;
      staffId = r.body.user_id;
      const notOwner = await call(
        'owner-create-staff',
        { username: 'staff.two', display_name: 'Staff Two' },
        adminToken,
      );
      assertEquals(notOwner.status, 403);
      const l = await login('staff.one', staffPw);
      assertEquals(l.body.account.must_change_password, true);
      assertEquals(claims(l.body.session.access_token).app_role, 'center_staff');
      staffToken = l.body.session.access_token;
    });

    await t.step('staff registers a student; activation code works once', async () => {
      const r = await rest('/rest/v1/rpc/register_student', staffToken, { p_full_name: 'Student One' });
      assertEquals(r.status, 200);
      studentNumber = r.body[0].student_number;
      activationCode = r.body[0].activation_code;
      studentId = r.body[0].student_id;
      const own = await rest('/rest/v1/rpc/student_by_card', staffToken, {
        p_code: `CP1.${r.body[0].qr_token}`,
      });
      assertEquals(own.body[0].student_id, studentId);

      const found = await rest('/rest/v1/rpc/search_students', staffToken, { p_search: 'student one' });
      assertEquals(found.body.map((s: { id: string }) => s.id), [studentId]);
      const details = await rest('/rest/v1/rpc/student_details', staffToken, { p_student_id: studentId });
      assertEquals(details.body.activated, false);
      // Printing the card replaces the code; the new one activates below.
      const cards = await rest('/rest/v1/rpc/student_cards', staffToken, {
        p_from: studentNumber,
        p_to: studentNumber,
      });
      assert(cards.body[0].activation_code !== activationCode);
      activationCode = cards.body[0].activation_code;
      const scan = await rest('/rest/v1/rpc/student_by_card', staffToken, {
        p_code: `CP1.${cards.body[0].qr_token}`,
      });
      assertEquals(scan.body[0].student_id, studentId);

      const wrong = await call('student-activate', {
        center_code: centerCode,
        student_number: studentNumber,
        activation_code: 'AAAA-AAAA',
        password: STUDENT_PW,
      });
      assertEquals(wrong.status, 401);
      assertEquals(wrong.body.error.code, 'invalid_credentials');
      const wrongCenter = await call('student-activate', {
        center_code: '999999',
        student_number: studentNumber,
        activation_code: activationCode,
        password: STUDENT_PW,
      });
      assertEquals(wrongCenter.body.error.code, 'invalid_credentials', 'same error for wrong center');

      const ok = await call('student-activate', {
        center_code: centerCode,
        student_number: studentNumber,
        activation_code: activationCode.toLowerCase(),
        password: STUDENT_PW,
      });
      assertEquals(ok.status, 201);
      assertEquals(claims(ok.body.session.access_token).app_role, 'student');
      const home = await rest('/rest/v1/rpc/my_student_home', ok.body.session.access_token, {});
      assertEquals(home.body.center_code, centerCode);
      const again = await call('student-activate', {
        center_code: centerCode,
        student_number: studentNumber,
        activation_code: activationCode,
        password: strongPw(),
      });
      assertEquals(again.status, 401);
    });

    await t.step('student login, identical errors, lockout', async () => {
      const ok = await call('auth-login', {
        kind: 'student',
        center_code: centerCode,
        student_number: studentNumber,
        password: STUDENT_PW,
      });
      assertEquals(ok.status, 200);
      const unknown = await login('no.such.user', 'whatever-123');
      const wrong = await login('owner.one', 'whatever-123');
      assertEquals(unknown.status, 401);
      assertEquals(unknown.body.error, wrong.body.error, 'unknown user and wrong password look the same');

      for (let i = 0; i < 5; i++) {
        const r = await call('auth-login', {
          kind: 'student',
          center_code: centerCode,
          student_number: studentNumber,
          password: `bad-pass-${i}`,
        });
        assertEquals(r.status, 401);
      }
      const locked = await call('auth-login', {
        kind: 'student',
        center_code: centerCode,
        student_number: studentNumber,
        password: STUDENT_PW,
      });
      assertEquals(locked.status, 429);
      assert(locked.body.error.details.retry_after_seconds > 0);
    });

    await t.step('a session alone cannot change the password or the login', async () => {
      const put = (body: unknown) =>
        fetch(`${API}/auth/v1/user`, {
          method: 'PUT',
          headers: { apikey: PUB, authorization: `Bearer ${ownerToken}`, 'content-type': 'application/json' },
          body: JSON.stringify(body),
        }).then(async (r) => {
          await r.body?.cancel();
          return r.status;
        });
      assert(await put({ password: strongPw() }) >= 400);
      assert(await put({ password: strongPw(), current_password: OWNER_PW }) >= 400, 'not past our policy and audit');
      assert(await put({ email: 'thief@example.com' }) >= 400);
      assertEquals((await login('owner.one', OWNER_PW)).status, 200, 'the old password still works');
    });

    await t.step('one address may fail often before it locks', async () => {
      const tries = await Promise.all(Array.from({ length: 40 }, (_, i) => login(`nobody.${i}`, 'whatever-123')));
      assertEquals(tries.filter((r) => r.status !== 401).length, 0);
      assertEquals((await login('owner.one', OWNER_PW)).status, 200);
    });

    await t.step('synthetic emails cannot be guessed to bypass the wrapper', async () => {
      const r = await fetch(`${API}/auth/v1/token?grant_type=password`, {
        method: 'POST',
        headers: { apikey: PUB, 'content-type': 'application/json' },
        body: JSON.stringify({ email: 'owner.one@accounts.invalid', password: OWNER_PW }),
      });
      assertNotEquals(r.status, 200);
      await r.body?.cancel();
      assertNotEquals(await usernameEmail('owner.one'), 'owner.one@accounts.invalid');
    });

    await t.step('teacher signup and lookup by Teacher ID', async () => {
      const r = await call('teacher-signup', {
        username: 'teacher.one',
        password: TEACHER_PW,
        full_name: 'Teacher One',
        phone: '01011112222',
      });
      assertEquals(r.status, 201);
      assertMatch(r.body.teacher_code, /^[0-9A-HJKMNP-TV-Z]{9}[0-9A-HJKMNP-TV-Z*~$=U]$/);
      teacherToken = r.body.session.access_token;
      teacherId = claims(teacherToken).sub;
      teacherCode = r.body.teacher_code;
      const dup = await call('teacher-signup', {
        username: 'teacher.one',
        password: strongPw(),
        full_name: 'Teacher Dup',
        phone: '01011113333',
      });
      assertEquals(dup.body.error.code, 'username_taken');
      const weak = await call('teacher-signup', {
        username: 'teacher.two',
        password: '01011114444',
        full_name: 'Teacher Two',
        phone: '01011114444',
      });
      assertEquals(weak.body.error.details.reason, 'matches_identity');
      const look = await rest('/rest/v1/rpc/lookup_teacher_by_code', ownerToken, { p_code: r.body.teacher_code });
      assertEquals(look.body, 'Teacher One');
    });

    await t.step('center setup: invite, accept, subject, prices, package', async () => {
      const rpc = (fn: string, token: string, body: unknown) => rest(`/rest/v1/rpc/${fn}`, token, body);
      const invited = await rpc('invite_teacher', ownerToken, {
        p_teacher_code: teacherCode,
        p_teacher_share_bp: 6000,
      });
      assertEquals(invited.body[0].outcome, 'invited');
      const mine = await rest(
        '/rest/v1/teacher_invitations?select=id,center_name,status,teacher_invitation_terms(teacher_share_bp)',
        teacherToken,
      );
      assertEquals(mine.body[0].center_name, 'Center One');
      assertEquals(mine.body[0].teacher_invitation_terms[0].teacher_share_bp, 6000);
      const answer = { p_invitation_id: mine.body[0].id, p_accept: true };
      assertEquals((await rpc('respond_teacher_invitation', ownerToken, answer)).status, 403);
      assertEquals((await rpc('respond_teacher_invitation', teacherToken, answer)).status, 204);
      assertEquals((await rpc('respond_teacher_invitation', teacherToken, answer)).status, 409);

      const subject = { p_name: 'Physics', p_teacher_user_id: teacherId };
      assertEquals((await rpc('save_subject', staffToken, subject)).status, 403);
      const id = (await rpc('save_subject', ownerToken, subject)).body;
      for (const amount of [30000, 35000]) {
        const price = { p_subject_id: id, p_model: 'monthly', p_amount_piasters: amount };
        assertEquals((await rpc('set_subject_price', ownerToken, price)).status, 200);
      }
      const group = (await rpc('save_subject_group', ownerToken, { p_subject_id: id, p_name: 'Saturday' })).body;
      const slot = { p_subject_id: id, p_weekday: 6, p_starts_at: '16:00', p_duration_minutes: 120, p_group_id: group };
      assertEquals((await rpc('add_schedule_slot', ownerToken, slot)).body[0].teacher_busy, false);
      assertEquals((await rpc('add_schedule_slot', ownerToken, slot)).status, 409);
      const pack = { p_name: 'All', p_price_piasters: 50000, p_validity_days: 30 };
      const half = await rpc('save_package', ownerToken, { ...pack, p_items: [{ subject_id: id, share_bp: 5000 }] });
      assertEquals(half.status, 422);
      const full = await rpc('save_package', ownerToken, { ...pack, p_items: [{ subject_id: id, share_bp: 10000 }] });
      assertEquals(full.status, 200);

      // The app's own query: only the current price, both for owner and teacher.
      const query = '/rest/v1/subjects?select=id,subject_prices(amount_piasters),subject_groups(name),' +
        'schedule_slots(weekday,starts_at)&subject_prices.valid_to=is.null&deleted_at=is.null';
      const seen = await rest(query, ownerToken);
      assertEquals(seen.body[0].subject_prices, [{ amount_piasters: 35000 }]);
      assertEquals(seen.body[0].schedule_slots, [{ weekday: 6, starts_at: '16:00:00' }]);
      assertEquals((await rest(query, teacherToken)).body[0].id, id);
    });

    await t.step('owner locks and unlocks a staff account', async () => {
      const lock = (p_disabled: boolean) =>
        rest('/rest/v1/rpc/set_staff_disabled', ownerToken, { p_user_id: staffId, p_disabled });
      assertEquals((await lock(true)).status, 204);
      assertEquals((await login('staff.one', staffPw)).status, 401);
      assertEquals((await rest('/rest/v1/students?select=id', staffToken)).body, []);
      assertEquals((await lock(false)).status, 204);
      const again = await login('staff.one', staffPw);
      assertEquals(again.status, 200);
      staffToken = again.body.session.access_token;
    });

    await t.step('password reset authority and forced change', async () => {
      const student = { center_code: centerCode, student_number: studentNumber };
      const studentUser =
        (await rest(`/rest/v1/students?select=user_id&id=eq.${studentId}`, ownerToken)).body[0].user_id;
      for (const token of [staffToken, ownerToken]) {
        assertEquals((await call('account-reset-password', student, token)).status, 403);
        assertEquals((await call('account-reset-password', { user_id: studentUser }, token)).status, 403);
      }
      const unknown = await call('account-reset-password', { ...student, student_number: 999999 }, adminToken);
      assertEquals(unknown.status, 404);
      const r = await call('account-reset-password', student, adminToken);
      assertEquals(r.status, 200);
      const temp = r.body.temporary_password;
      const l = await call('auth-login', {
        kind: 'student',
        center_code: centerCode,
        student_number: studentNumber,
        password: temp,
      });
      // The account bucket is still locked from the lockout step.
      assert(l.status === 429 || l.body.account?.must_change_password === true);
      const owner =
        (await rest('/rest/v1/center_members?select=user_id&role=eq.center_owner', ownerToken)).body[0].user_id;
      const staffOnOwner = await call('account-reset-password', { user_id: owner }, staffToken);
      assertEquals(staffOnOwner.status, 403);
      const ownerOnTeacher = await call('account-reset-password', { user_id: teacherId }, ownerToken);
      assertEquals(ownerOnTeacher.status, 403);
    });

    await t.step('admin disables the teacher; login stops working', async () => {
      const d = await rest('/rest/v1/rpc/admin_set_account_disabled', adminToken, {
        p_user_id: teacherId,
        p_disabled: true,
      });
      assertEquals(d.status, 204);
      const l = await login('teacher.one', TEACHER_PW);
      assertEquals(l.status, 401);
    });

    await t.step('guardian messages: only the database and Meta may call', async () => {
      const post = (name: string, headers: Record<string, string>, body = '{}') =>
        fetch(`${API}/functions/v1/${name}`, { method: 'POST', headers, body }).then(async (r) => {
          await r.body?.cancel();
          return r.status;
        });
      assertEquals(await post('whatsapp-worker', {}), 403);
      assertEquals(await post('whatsapp-worker', { 'x-worker-key': 'a'.repeat(64) }), 403);
      assertEquals(await post('whatsapp-webhook', {}), 401);
      assertEquals(await post('whatsapp-webhook', { 'x-hub-signature-256': `sha256=${'0'.repeat(64)}` }), 401);
      const confirm = await fetch(
        `${API}/functions/v1/whatsapp-webhook?hub.mode=subscribe&hub.verify_token=&hub.challenge=1`,
      );
      await confirm.body?.cancel();
      assertEquals(confirm.status, 403);
    });

    await t.step('method and payload guards', async () => {
      const get = await call('auth-login', undefined, undefined, 'GET');
      assertEquals(get.status, 405);
      const bad = await call('auth-login', { kind: 'nope' });
      assertEquals(bad.status, 422);
      const noAuth = await call('account-change-password', { old_password: 'a', new_password: 'b' });
      assertEquals(noAuth.status, 401);
    });
  },
});
