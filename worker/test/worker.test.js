// Worker tests: cd worker && node --test
import { test } from 'node:test';
import assert from 'node:assert/strict';
import worker, { verifyAppCheck, nudgeTitle, judgePlant, memberWeek, newPlant, previousWeekKey, mondayKey, cleanUpSquads } from '../src/index.js';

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

// ------------------------------------------------------------------ squad plant

const m = (uid, count, before = null) => ({ uid, count, before });

test('week keys: Mondays, like the app writes them', () => {
  const wed = Date.parse('2027-02-10T12:00:00Z'); // a Wednesday
  assert.equal(mondayKey(wed), '2027-02-08');
  assert.equal(previousWeekKey(wed), '2027-02-01');
  assert.equal(mondayKey(Date.parse('2027-02-14T23:00:00Z')), '2027-02-08'); // Sunday
  assert.equal(mondayKey(Date.parse('2027-02-15T03:00:00Z')), '2027-02-15'); // Monday night run
});

test('plant: the example squad, week by week', () => {
  let p = newPlant();
  const week = (members) => (p = judgePlant(p, members, 'w').plant);
  // 1: only Bilal is low (first week, nothing to compare) -> stays a seed (can't drop), droopy
  week([m('a', 300), m('s', 250), m('b', 90), m('z', 400)]);
  assert.equal(p.stage, 0);
  assert.equal(p.good, 1);
  // 2: 3 of 4 good -> sprout
  week([m('a', 260, 300), m('s', 270, 250), m('b', 80, 90), m('z', 380, 400)]);
  assert.deepEqual([p.stage, p.change, p.droopy], [1, 'grew', false]);
  // 3: exactly half good -> grows
  week([m('a', 200, 260), m('s', 240, 270), m('b', 150, 80), m('z', 390, 380)]);
  assert.equal(p.stage, 2);
  // 4: nobody good -> drops a stage and droops
  week([m('a', 230, 200), m('s', 260, 240), m('b', 150, 150), m('z', 420, 390)]);
  assert.deepEqual([p.stage, p.change, p.droopy], [1, 'drooped', true]);
  week([m('a', 180, 230), m('s', 200, 260), m('b', 100, 150), m('z', 350, 420)]);
  week([m('a', 150, 180), m('s', 190, 200), m('b', 95, 100), m('z', 360, 350)]);
  assert.equal(p.stage, 3);
  // 7: bloom -> a tree is saved
  week([m('a', 120, 150), m('s', 170, 190), m('b', 90, 95), m('z', 330, 360)]);
  assert.deepEqual([p.stage, p.change, p.trees.length], [4, 'bloomed', 1]);
  // 8: a new seed; a good week makes it a sprout, the tree stays in the forest
  week([m('a', 110, 120), m('s', 160, 170)]);
  assert.deepEqual([p.stage, p.from, p.change, p.trees.length], [1, 4, 'grew', 1]);
});

test('plant: members who did not report are left out; nobody reporting changes nothing', () => {
  const p = { ...newPlant(), stage: 2 };
  const r = judgePlant(p, [m('a', 100), m('b', null), m('c', null)], 'w');
  assert.deepEqual([r.plant.stage, r.plant.counted, r.plant.good], [3, 1, 1]);
  assert.deepEqual(r.counts, { a: 100 });
  const none = judgePlant(p, [m('a', null)], 'w');
  assert.deepEqual([none.plant.stage, none.plant.change], [2, 'none']);
  const bloomed = judgePlant({ ...p, stage: 4 }, [m('a', null)], 'w');
  assert.deepEqual([bloomed.plant.stage, bloomed.plant.change], [0, 'newSeed']);
  // A seed can't drop lower.
  assert.equal(judgePlant(newPlant(), [m('a', 900, 100)], 'w').plant.stage, 0);
});

test('plant: a member\'s week comes from whichever slot holds it', () => {
  const doc = (fields) => ({ name: 'x/members/u1', fields });
  const int = (n) => ({ integerValue: String(n) });
  const str = (v) => ({ stringValue: v });
  // Still in that week on their phone: this week's number, and the week before from prev.
  assert.deepEqual(memberWeek(doc({ weekKey: str('2027-02-08'), weekWatched: int(50), prevWeekKey: str('2027-02-01'), prevWeekWatched: int(70) }), '2027-02-08', {}),
    { uid: 'u1', count: 50, before: 70 });
  // Already in the next week: the previous slot; the week before comes from last check's saved counts.
  assert.deepEqual(memberWeek(doc({ weekKey: str('2027-02-15'), weekWatched: int(5), prevWeekKey: str('2027-02-08'), prevWeekWatched: int(60) }), '2027-02-08', { u1: 80 }),
    { uid: 'u1', count: 60, before: 80 });
  // Didn't report that week.
  assert.equal(memberWeek(doc({ weekKey: str('2027-01-25'), weekWatched: int(5) }), '2027-02-08', {}).count, null);
});

// A fake Firestore for the nightly job: squads, their members, saved plant counts; records what's saved.
async function nightly({ squads, members, counts = {}, queryFails = false, now }) {
  const keys = await crypto.subtle.generateKey(
    { name: 'RSASSA-PKCS1-v1_5', modulusLength: 2048, publicExponent: new Uint8Array([1, 0, 1]), hash: 'SHA-256' }, true, ['sign']);
  const pkcs8 = Buffer.from(await crypto.subtle.exportKey('pkcs8', keys.privateKey)).toString('base64');
  const env = {
    FIREBASE_PROJECT_ID: 'p',
    FIREBASE_SERVICE_ACCOUNT: JSON.stringify({ client_email: 'sa@p', private_key: `-----BEGIN PRIVATE KEY-----\n${pkcs8}\n-----END PRIVATE KEY-----` }),
  };
  const before = globalThis.fetch;
  globalThis.fetch = async (url, opts) => (String(url).includes('oauth2') ? { ok: true, json: async () => ({ access_token: 't', expires_in: 3600 }) } : before(url, opts));
  const saved = [];
  const http = async (url, init) => {
    url = String(url);
    const body = init?.body ? JSON.parse(init.body) : null;
    if (url.includes('/squads?')) return { ok: true, json: async () => ({ documents: squads }) };
    if (url.endsWith(':runQuery')) {
      if (queryFails) return { ok: false, status: 400, json: async () => ({}) };
      const all = members.filter((m) => !body.structuredQuery.startAt || m.name > body.structuredQuery.startAt.values[0].referenceValue);
      return { ok: true, json: async () => all.slice(0, 1000).map((document) => ({ document })) };
    }
    if (url.includes('/members?pageSize=50')) {
      const sq = url.replace('https://firestore.googleapis.com/v1/', '').replace('/members?pageSize=50', '');
      return { ok: true, json: async () => ({ documents: members.filter((m) => m.name.startsWith(`${sq}/members/`)) }) };
    }
    if (url.endsWith(':batchGet')) {
      return { ok: true, json: async () => body.documents.map((n) => (counts[n] ? { found: { name: n, fields: { counts: counts[n] } } } : { missing: n })) };
    }
    if (url.endsWith(':batchWrite')) {
      saved.push(...body.writes);
      return { ok: true, json: async () => ({ status: body.writes.map(() => ({})) }) };
    }
    throw new Error(`unexpected ${url}`);
  };
  try {
    const result = await cleanUpSquads(env, http, now);
    return { result, saved };
  } finally {
    globalThis.fetch = before;
  }
}

const SQ = (id) => `projects/p/databases/(default)/documents/squads/${id}`;
const squadDoc = (id, uids, extra = {}) => ({
  name: SQ(id), createTime: '2027-01-01T00:00:00Z',
  fields: { memberUids: { arrayValue: { values: uids.map((u) => ({ stringValue: u })) } }, ownerUid: { stringValue: uids[0] }, code: { stringValue: `C${id}` }, ...extra },
});
const memberDoc = (id, uid, week, prev, updated = '2027-02-14T10:00:00Z') => ({
  name: `${SQ(id)}/members/${uid}`, updateTime: updated,
  fields: { weekKey: { stringValue: '2027-02-08' }, weekWatched: { integerValue: String(week) },
    prevWeekKey: { stringValue: '2027-02-01' }, prevWeekWatched: { integerValue: String(prev) } },
});
const MONDAY_NIGHT = Date.parse('2027-02-15T03:00:00Z'); // judges the week of 2027-02-08

test('nightly run: judges each squad once a week and saves the plant and its counts', async () => {
  const { result, saved } = await nightly({
    squads: [squadDoc('s1', ['a', 'b'])],
    members: [memberDoc('s1', 'a', 100, 150), memberDoc('s1', 'b', 300, 200)],
    now: MONDAY_NIGHT,
  });
  assert.equal(result.plants, 1);
  const plantWrite = saved.find((w) => w.update?.name === SQ('s1'));
  const f = plantWrite.update.fields.plant.mapValue.fields;
  assert.deepEqual(plantWrite.updateMask.fieldPaths, ['plant']);
  assert.equal(f.week.stringValue, '2027-02-08');
  assert.equal(f.stage.integerValue, '1'); // a: 100 < 140 and fewer; b: more. 1 of 2 = half: grows
  const countsWrite = saved.find((w) => w.update?.name === `${SQ('s1')}/private/plant`);
  assert.equal(countsWrite.update.fields.counts.mapValue.fields.b.integerValue, '300');
});

test('nightly run: a plant judged this week is left alone', async () => {
  const plant = { mapValue: { fields: { stage: { integerValue: '2' }, week: { stringValue: '2027-02-08' } } } };
  const { result, saved } = await nightly({
    squads: [squadDoc('s1', ['a'], { plant })],
    members: [memberDoc('s1', 'a', 10, 20)],
    now: MONDAY_NIGHT + 24 * 60 * 60 * 1000,
  });
  assert.equal(result.plants, 0);
  assert.equal(saved.length, 0);
});

test('nightly run: inactive members leave, an empty squad is deleted with its code and counts', async () => {
  const old = '2026-12-01T00:00:00Z';
  const { result, saved } = await nightly({
    squads: [squadDoc('s1', ['a', 'b']), squadDoc('s2', ['c'])],
    members: [memberDoc('s1', 'a', 100, 150, old), memberDoc('s1', 'b', 50, 60), memberDoc('s2', 'c', 1, 1, old)],
    now: MONDAY_NIGHT,
  });
  assert.equal(result.membersRemoved, 2);
  assert.equal(result.squadsDeleted, 1);
  const s1 = saved.find((w) => w.update?.name === SQ('s1'));
  assert.deepEqual(s1.updateMask.fieldPaths, ['memberUids', 'ownerUid', 'plant']); // a was the owner: b takes over
  assert.equal(s1.update.fields.ownerUid.stringValue, 'b');
  assert.ok(saved.some((w) => w.delete === `${SQ('s1')}/members/a`));
  for (const gone of [SQ('s2'), `${SQ('s2')}/members/c`, `${SQ('s2')}/private/plant`, 'projects/p/databases/(default)/documents/codes/Cs2']) {
    assert.ok(saved.some((w) => w.delete === gone), gone);
  }
});

test('nightly run: 600 squads stay far inside the free plan\'s request limit', async () => {
  const squads = [], members = [];
  for (let i = 0; i < 600; i++) {
    const id = `s${String(i).padStart(4, '0')}`;
    squads.push(squadDoc(id, ['a', 'b', 'c']));
    for (const u of ['a', 'b', 'c']) members.push(memberDoc(id, u, 100, 120));
  }
  const { result, saved } = await nightly({ squads, members, now: MONDAY_NIGHT });
  assert.equal(result.stoppedEarly, false);
  assert.equal(result.plants, 600);
  assert.ok(result.requests < 20, `used ${result.requests} requests`);
  assert.equal(saved.filter((w) => w.update?.fields?.plant).length, 600);
});

test('nightly run: without the members query it still works, squad by squad', async () => {
  const { result } = await nightly({
    squads: [squadDoc('s1', ['a'])],
    members: [memberDoc('s1', 'a', 10, 20)],
    queryFails: true,
    now: MONDAY_NIGHT,
  });
  assert.equal(result.plants, 1);
});
