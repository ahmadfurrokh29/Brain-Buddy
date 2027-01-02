// Worker tests: cd worker && node --test
import { test } from 'node:test';
import assert from 'node:assert/strict';
import worker, { verifyAppCheck, nudgeTitle } from '../src/index.js';

const kp = await crypto.subtle.generateKey(
  { name: 'RSASSA-PKCS1-v1_5', modulusLength: 2048, publicExponent: new Uint8Array([1, 0, 1]), hash: 'SHA-256' }, true, ['sign', 'verify']);
const jwk = { ...(await crypto.subtle.exportKey('jwk', kp.publicKey)), kid: 'k1', alg: 'RS256', use: 'sig' };
const realFetch = globalThis.fetch;
globalThis.fetch = async (url, opts) => (String(url).includes('firebaseappcheck') ? { json: async () => ({ keys: [jwk] }) } : realFetch(url, opts));

const b64 = (o) => Buffer.from(JSON.stringify(o)).toString('base64url');
async function token(claims, head = { alg: 'RS256', typ: 'JWT', kid: 'k1' }) {
  const data = `${b64(head)}.${b64(claims)}`;
  const sig = await crypto.subtle.sign('RSASSA-PKCS1-v1_5', kp.privateKey, new TextEncoder().encode(data));
  return `${data}.${Buffer.from(sig).toString('base64url')}`;
}
const env = { FIREBASE_PROJECT_NUMBER: '123', APP_CHECK: 'enforce' };
const now = Math.floor(Date.now() / 1000);
const good = { iss: 'https://firebaseappcheck.googleapis.com/123', aud: ['projects/123'], exp: now + 3600, sub: 'app' };

test('App Check: a valid token from this project passes', async () => assert.equal(await verifyAppCheck(await token(good), env), true));
test('App Check: missing, garbage, other project, wrong audience, expired, unknown key and tampered tokens fail', async () => {
  const bad = [
    null, 'abc',
    await token({ ...good, iss: 'https://firebaseappcheck.googleapis.com/999' }),
    await token({ ...good, aud: ['projects/999'] }),
    await token({ ...good, exp: now - 5 }),
    await token(good, { alg: 'RS256', typ: 'JWT', kid: 'zz' }),
    (await token(good)).replace(/\.[^.]+\./, `.${b64({ ...good, sub: 'evil' })}.`),
  ];
  for (const t of bad) assert.equal(await verifyAppCheck(t, env), false);
});
test('enforce mode refuses a request without an App Check token', async () => {
  const r = await worker.fetch(new Request('https://w/nudge', { method: 'POST', body: '{}' }), env, {});
  assert.equal(r.status, 401);
});
test('an oversized request is refused', async () => {
  const r = await worker.fetch(new Request('https://w/nudge', { method: 'POST', headers: { 'content-length': '50000' }, body: 'x' }), env, {});
  assert.equal(r.status, 413);
});

test('nudge title: a mascot id shows as a brain, an old emoji as it is', () => {
  assert.equal(nudgeTitle('ninja', 'Sam'), '🧠 Nudge from Sam');
  assert.equal(nudgeTitle('🦊', 'Sam'), '🦊 Nudge from Sam');
  assert.equal(nudgeTitle(undefined, 'Sam'), '👋 Nudge from Sam');
});
