// Teacher self-registration (CLAUDE.md §6): CAPTCHA + per-IP limit, password
// policy, synthetic email, permanent Teacher ID. Returns a session.
import { z } from '../_shared/deps.ts';
import { handler, readBody } from '../_shared/http.ts';
import { captchaToken, password, personName, phone, username } from '../_shared/schemas.ts';
import { bucket, usernameEmail } from '../_shared/identity.ts';
import { hit } from '../_shared/ratelimit.ts';
import { verifyCaptcha } from '../_shared/captcha.ts';
import { createAuthUser, deleteAuthUser, enforcePassword } from '../_shared/accounts.ts';
import { rpc } from '../_shared/supabase.ts';
import { passwordSignIn } from '../_shared/session.ts';

const Body = z.object({ username, password, full_name: personName, phone, captcha_token: captchaToken });

Deno.serve(handler(async ({ req, ip }) => {
  const body = await readBody(req, Body);
  await hit(await bucket('signup-ip', ip), 20, 3600, 900);
  await verifyCaptcha(body.captcha_token, ip);
  enforcePassword(body.password, [body.username, body.phone]);

  const email = await usernameEmail(body.username);
  const userId = await createAuthUser(email, body.password);
  let teacherCode: string;
  try {
    teacherCode = await rpc<string>('svc_register_teacher', {
      p_user_id: userId,
      p_username: body.username,
      p_full_name: body.full_name,
      p_phone: body.phone,
    });
  } catch (e) {
    await deleteAuthUser(userId);
    throw e;
  }
  const session = await passwordSignIn(email, body.password, ip);
  return {
    status: 201,
    body: {
      session,
      account: { kind: 'teacher', display_name: body.full_name, must_change_password: false, center_id: null },
      teacher_code: teacherCode,
    },
  };
}));
