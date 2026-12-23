import { assertEquals } from 'jsr:@std/assert@1.0.19';
import {
  isRetryable,
  isStop,
  readWebhook,
  sendTemplate,
  templateMessage,
  validSignature,
  whatsAppConfig,
} from '../_shared/whatsapp.ts';

const ID = '7d1b0c6e-52a4-4a55-9f0e-2f5f4f8b1a11';
const message = {
  id: ID,
  to: '201000000001',
  template: 'guardian_absence_alert',
  language: 'ar',
  variables: ['أ', 'ب'],
};
const config = { token: 't', phoneNumberId: '1', baseUrl: 'http://x' };
const answer = (status: number, body: unknown) => () => Promise.resolve(new Response(JSON.stringify(body), { status }));

Deno.test('without the provider secrets there is no configuration', () => {
  assertEquals(whatsAppConfig(() => undefined), null);
  assertEquals(whatsAppConfig((n) => n === 'WHATSAPP_TOKEN' ? 't' : undefined), null);
  assertEquals(whatsAppConfig((n) => n === 'WHATSAPP_PHONE_NUMBER_ID' ? '../x' : 't'), null);
});

Deno.test('a template message carries its values in order and our id', () => {
  const m = templateMessage(message);
  assertEquals(m.template.components[0].parameters, [{ type: 'text', text: 'أ' }, { type: 'text', text: 'ب' }]);
  assertEquals(m.biz_opaque_callback_data, ID);
});

Deno.test('answers of the provider', async () => {
  assertEquals(await sendTemplate(config, message, answer(200, { messages: [{ id: 'wamid' }] })), {
    id: ID,
    provider_id: 'wamid',
  });
  assertEquals(await sendTemplate(config, message, answer(400, { error: { code: 131026 } })), {
    id: ID,
    code: '131026',
    retry: false,
  });
  assertEquals(await sendTemplate(config, message, answer(400, { error: { code: 130429 } })), {
    id: ID,
    code: '130429',
    retry: true,
  });
  assertEquals(await sendTemplate(config, message, answer(503, { error: { code: 2 } })), {
    id: ID,
    code: '2',
    retry: true,
  });
  // It may have arrived: say nothing, so that it is not sent again.
  assertEquals(await sendTemplate(config, message, () => Promise.reject(new Error('reset'))), null);
  assertEquals(await sendTemplate(config, message, answer(200, {})), null);
  assertEquals(await sendTemplate(config, message, answer(502, null)), null);
  assertEquals(isRetryable(400, '132001'), false);
});

Deno.test('signature of a notice', async () => {
  const raw = new TextEncoder().encode('{"a":1}');
  const key = await crypto.subtle.importKey(
    'raw',
    new TextEncoder().encode('s'),
    { name: 'HMAC', hash: 'SHA-256' },
    false,
    ['sign'],
  );
  const good = 'sha256=' +
    [...new Uint8Array(await crypto.subtle.sign('HMAC', key, raw))].map((x) => x.toString(16).padStart(2, '0')).join(
      '',
    );
  assertEquals(await validSignature('s', good, raw), true);
  assertEquals(await validSignature('other', good, raw), false);
  assertEquals(await validSignature('', good, raw), false);
  assertEquals(await validSignature('s', null, raw), false);
  assertEquals(await validSignature('s', good.slice(0, -1), raw), false);
  assertEquals(await validSignature('s', good, new TextEncoder().encode('{"a":2}')), false);
});

Deno.test('the many ways to write stop', () => {
  for (const t of ['إيقاف', ' ايقاف ', 'إيقــاف', '"إيقاف".', 'STOP', 'إلغاء', 'وقف']) assertEquals(isStop(t), true, t);
  for (const t of ['شكرا', 'مش عايز ايقاف الرسايل', '']) assertEquals(isStop(t), false, t);
});

Deno.test('reading a notice: strangers and broken parts are left out', () => {
  const value = (v: unknown) => ({
    object: 'whatsapp_business_account',
    entry: [{ id: '1', changes: [{ field: 'messages', value: v }] }],
  });
  const metadata = { phone_number_id: '1' };
  assertEquals(
    readWebhook(
      value({
        metadata,
        statuses: [
          { id: 'w1', status: 'delivered', biz_opaque_callback_data: ID },
          { id: 'w2', status: 'failed', biz_opaque_callback_data: ID, errors: [{ code: 131026, title: 'x' }] },
          { id: 'w3', status: 'read' },
        ],
        messages: [
          { from: '201000000001', text: { body: 'إيقاف' } },
          { from: '201000000002', text: { body: 'شكرا' } },
          { from: 'x' },
        ],
      }),
      '1',
    ),
    {
      statuses: [{ id: ID, provider_id: 'w1', status: 'delivered' }, {
        id: ID,
        provider_id: 'w2',
        status: 'failed',
        code: '131026',
      }],
      stops: ['201000000001'],
    },
  );
  assertEquals(
    readWebhook(
      value({ metadata: { phone_number_id: '2' }, messages: [{ from: '201000000001', text: { body: 'stop' } }] }),
      '1',
    ),
    {
      statuses: [],
      stops: [],
    },
  );
  assertEquals(readWebhook('nonsense'), { statuses: [], stops: [] });
});
