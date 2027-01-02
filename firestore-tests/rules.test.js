// Firestore rules tests. Run: cd firestore-tests && npm test (starts the Firestore emulator; needs Java).
import { readFileSync } from 'node:fs';
import { after, before, beforeEach, describe, test } from 'node:test';
import { assertFails, assertSucceeds, initializeTestEnvironment } from '@firebase/rules-unit-testing';
import {
  arrayRemove, arrayUnion, deleteDoc, doc, getDoc, increment, serverTimestamp, setDoc, updateDoc, writeBatch,
} from 'firebase/firestore';

let env;
const google = { firebase: { sign_in_provider: 'google.com' } };
const db = (uid) => env.authenticatedContext(uid, google).firestore();
const seed = (fn) => env.withSecurityRulesDisabled((ctx) => fn(ctx.firestore()));

before(async () => {
  env = await initializeTestEnvironment({
    projectId: 'demo-brain-bean',
    firestore: { rules: readFileSync(new URL('../firestore.rules', import.meta.url), 'utf8') },
  });
});
after(() => env.cleanup());
beforeEach(() => env.clearFirestore());

describe('profiles', () => {
  test('own nickname and avatar', () => assertSucceeds(setDoc(doc(db('a'), 'users/a'), { name: 'Ahmad', avatar: '🧑🏽‍💻' })));
  test('not someone else\'s', () => assertFails(setDoc(doc(db('b'), 'users/a'), { name: 'x', avatar: '🙂' })));
  test('nickname too long', () => assertFails(setDoc(doc(db('a'), 'users/a'), { name: 'x'.repeat(25), avatar: '🙂' })));
  test('avatar too long', () => assertFails(setDoc(doc(db('a'), 'users/a'), { name: 'A', avatar: 'x'.repeat(33) })));
  test('no extra fields', () => assertFails(setDoc(doc(db('a'), 'users/a'), { name: 'A', avatar: '🙂', isPro: true })));
});

describe('cloud backup', () => {
  test('own Google account', () => assertSucceeds(setDoc(doc(db('a'), 'users/a/days/2026-12-31'), { watched: 3 })));
  test('not someone else\'s', () => assertFails(getDoc(doc(db('b'), 'users/a/days/2026-12-31'))));
  test('not a guest account', () =>
    assertFails(setDoc(doc(env.authenticatedContext('a', { firebase: { sign_in_provider: 'anonymous' } }).firestore(), 'users/a/days/x'), { watched: 1 })));
});

async function makeSquad(owner = 'a', members = ['a']) {
  await seed((f) => Promise.all([
    setDoc(doc(f, 'squads/s1'), { name: 'Crew', code: 'ABC123', ownerUid: owner, memberUids: members }),
    setDoc(doc(f, 'codes/ABC123'), { squadId: 's1' }),
  ]));
}

describe('squads', () => {
  test('creating a squad with its code and first member', () => {
    const f = db('a');
    const b = writeBatch(f);
    b.set(doc(f, 'squads/s1'), { name: 'Crew', code: 'ABC123', ownerUid: 'a', memberUids: ['a'], createdAt: serverTimestamp() });
    b.set(doc(f, 'codes/ABC123'), { squadId: 's1' });
    b.set(doc(f, 'squads/s1/members/a'), { name: 'A', avatar: '🙂' });
    return assertSucceeds(b.commit());
  });
  test('no extra fields on a new squad', () =>
    assertFails(setDoc(doc(db('a'), 'squads/s1'), { name: 'Crew', code: 'C', ownerUid: 'a', memberUids: ['a'], createdAt: serverTimestamp(), pro: true })));
  test('name too long', () =>
    assertFails(setDoc(doc(db('a'), 'squads/s1'), { name: 'x'.repeat(31), code: 'C', ownerUid: 'a', memberUids: ['a'], createdAt: serverTimestamp() })));
  test('joining adds only yourself', async () => {
    await makeSquad();
    await assertSucceeds(updateDoc(doc(db('b'), 'squads/s1'), { memberUids: arrayUnion('b') }));
    await assertFails(updateDoc(doc(db('c'), 'squads/s1'), { memberUids: arrayUnion('d') }));
  });
  test('a member can leave', async () => {
    await makeSquad('a', ['a', 'b']);
    await assertSucceeds(updateDoc(doc(db('b'), 'squads/s1'), { memberUids: arrayRemove('b') }));
  });
  test('the owner can rename, remove someone and hand over', async () => {
    await makeSquad('a', ['a', 'b', 'c']);
    await assertSucceeds(updateDoc(doc(db('a'), 'squads/s1'), { name: 'New name' }));
    await assertSucceeds(updateDoc(doc(db('a'), 'squads/s1'), { memberUids: arrayRemove('c') }));
    await assertSucceeds(updateDoc(doc(db('a'), 'squads/s1'), { memberUids: ['b'], ownerUid: 'b' }));
  });
  test('the owner can\'t add other people', async () => {
    await makeSquad();
    await assertFails(updateDoc(doc(db('a'), 'squads/s1'), { memberUids: arrayUnion('x') }));
  });
  test('the owner can\'t rename to a too-long name or add fields', async () => {
    await makeSquad();
    await assertFails(updateDoc(doc(db('a'), 'squads/s1'), { name: 'x'.repeat(31) }));
    await assertFails(updateDoc(doc(db('a'), 'squads/s1'), { pro: true }));
  });
  test('a squad can start with a mascot, and only a real mascot id', async () => {
    await assertSucceeds(setDoc(doc(db('a'), 'squads/s2'), { name: 'Crew', code: 'C', ownerUid: 'a', memberUids: ['a'], createdAt: serverTimestamp(), icon: 'champ' }));
    await assertFails(setDoc(doc(db('a'), 'squads/s3'), { name: 'Crew', code: 'C', ownerUid: 'a', memberUids: ['a'], createdAt: serverTimestamp(), icon: '<script>' }));
  });
  test('only the owner changes the mascot', async () => {
    await makeSquad('a', ['a', 'b']);
    await assertSucceeds(updateDoc(doc(db('a'), 'squads/s1'), { icon: 'cool' }));
    await assertFails(updateDoc(doc(db('b'), 'squads/s1'), { icon: 'party' }));
    await assertFails(updateDoc(doc(db('a'), 'squads/s1'), { icon: 'x'.repeat(40) }));
  });
  test('the squad can\'t be handed to someone outside it', async () => {
    await makeSquad('a', ['a', 'b']);
    await assertFails(updateDoc(doc(db('a'), 'squads/s1'), { ownerUid: 'x' }));
  });
  test('the plant is the server\'s: no app can plant, grow or read its counts', async () => {
    await assertFails(setDoc(doc(db('a'), 'squads/s2'), { name: 'Crew', code: 'C', ownerUid: 'a', memberUids: ['a'], createdAt: serverTimestamp(), plant: { stage: 4 } }));
    await makeSquad('a', ['a', 'b']);
    await seed((f) => setDoc(doc(f, 'squads/s1'), { plant: { stage: 1, trees: [] } }, { merge: true }));
    await seed((f) => setDoc(doc(f, 'squads/s1/private/plant'), { counts: { a: 10 } }));
    await assertFails(updateDoc(doc(db('a'), 'squads/s1'), { 'plant.stage': 4 }));
    await assertFails(updateDoc(doc(db('b'), 'squads/s1'), { plant: { stage: 4, trees: ['x'] } }));
    await assertSucceeds(getDoc(doc(db('b'), 'squads/s1'))); // members see it
    await assertFails(getDoc(doc(db('a'), 'squads/s1/private/plant')));
    await assertFails(setDoc(doc(db('a'), 'squads/s1/private/plant'), { counts: {} }));
    // Joining still works with a plant on the squad.
    await assertSucceeds(updateDoc(doc(db('c'), 'squads/s1'), { memberUids: arrayUnion('c') }));
    await assertFails(deleteDoc(doc(db('b'), 'squads/s1/private/plant')));
    await assertSucceeds(deleteDoc(doc(db('a'), 'squads/s1/private/plant')));
  });
  test('only the owner deletes the squad', async () => {
    await makeSquad('a', ['a', 'b']);
    await assertFails(deleteDoc(doc(db('b'), 'squads/s1')));
    await assertSucceeds(deleteDoc(doc(db('a'), 'squads/s1')));
  });
});

describe('squad members\' numbers', () => {
  const counts = { name: 'A', avatar: '🙂', weekKey: '2026-12-28', weekWatched: 40, todayWatched: 5, prevWeekKey: '2026-12-21', prevWeekWatched: 90, updatedAt: serverTimestamp() };
  test('a member writes their own numbers, other members read them', async () => {
    await makeSquad('a', ['a', 'b']);
    await assertSucceeds(setDoc(doc(db('a'), 'squads/s1/members/a'), counts));
    await assertSucceeds(getDoc(doc(db('b'), 'squads/s1/members/a')));
    await assertFails(getDoc(doc(db('x'), 'squads/s1/members/a')));
  });
  test('not someone else\'s numbers', async () => {
    await makeSquad('a', ['a', 'b']);
    await assertFails(setDoc(doc(db('b'), 'squads/s1/members/a'), counts));
  });
  test('the week\'s count never goes down', async () => {
    await makeSquad();
    await seed((f) => setDoc(doc(f, 'squads/s1/members/a'), { ...counts, updatedAt: new Date() }));
    await assertFails(updateDoc(doc(db('a'), 'squads/s1/members/a'), { weekWatched: 10 }));
  });
  test('out-of-range numbers and long names are refused', async () => {
    await makeSquad();
    await assertFails(setDoc(doc(db('a'), 'squads/s1/members/a'), { ...counts, todayWatched: 99999 }));
    await assertFails(setDoc(doc(db('a'), 'squads/s1/members/a'), { ...counts, name: 'x'.repeat(25) }));
    await assertFails(setDoc(doc(db('a'), 'squads/s1/members/a'), { ...counts, weekKey: 'x'.repeat(40) }));
  });
});

describe('sessions', () => {
  const s = { deviceId: 'android-1', deviceName: 'Galaxy S8', since: serverTimestamp(), handedOff: false };
  test('own session', () => assertSucceeds(setDoc(doc(db('a'), 'sessions/a'), s)));
  test('not someone else\'s', () => assertFails(setDoc(doc(db('b'), 'sessions/a'), s)));
  test('handedOff must be true or false', () => assertFails(setDoc(doc(db('a'), 'sessions/a'), { ...s, handedOff: 'yes' })));
  test('handing over', async () => {
    await seed((f) => setDoc(doc(f, 'sessions/a'), { ...s, since: new Date() }));
    await assertSucceeds(updateDoc(doc(db('a'), 'sessions/a'), { handedOff: true, handedOffAt: serverTimestamp() }));
  });
});

describe('parent control', () => {
  async function linked() {
    await seed((f) => Promise.all([
      setDoc(doc(f, 'pairCodes/123456'), { childUid: 'kid', childName: 'Kid', createdAt: new Date(), parentUid: 'mom', parentName: 'Mom' }),
      setDoc(doc(f, 'links/kid'), { childUid: 'kid', parentUid: 'mom', parentName: 'Mom', childName: 'Kid', deviceName: 'S8', config: { budget: 20 }, code: '123456', createdAt: new Date() }),
    ]));
  }

  test('pairing: child makes a code, parent claims it, child approves and links', async () => {
    await assertSucceeds(setDoc(doc(db('kid'), 'pairCodes/123456'), { childUid: 'kid', childName: 'Kid', createdAt: serverTimestamp() }));
    await assertSucceeds(updateDoc(doc(db('mom'), 'pairCodes/123456'), { parentUid: 'mom', parentName: 'Mom' }));
    await assertFails(updateDoc(doc(db('dad'), 'pairCodes/123456'), { parentUid: 'dad', parentName: 'Dad' }));
    await assertSucceeds(updateDoc(doc(db('kid'), 'pairCodes/123456'), { status: 'approved' }));
    await assertSucceeds(setDoc(doc(db('kid'), 'links/kid'), {
      childUid: 'kid', parentUid: 'mom', parentName: 'Mom', childName: 'Kid', deviceName: 'S8', config: {}, code: '123456', createdAt: serverTimestamp(),
    }));
  });
  test('a code can\'t name another child', () =>
    assertFails(setDoc(doc(db('kid'), 'pairCodes/123456'), { childUid: 'other', childName: 'Kid', createdAt: serverTimestamp() })));
  test('a link can\'t be made with a code the parent didn\'t claim', async () => {
    await seed((f) => setDoc(doc(f, 'pairCodes/123456'), { childUid: 'kid', childName: 'Kid', createdAt: new Date() }));
    await assertFails(setDoc(doc(db('kid'), 'links/kid'), {
      childUid: 'kid', parentUid: 'mom', parentName: 'Mom', childName: 'Kid', deviceName: 'S8', config: {}, code: '123456', createdAt: serverTimestamp(),
    }));
  });
  test('only the two of them read the link', async () => {
    await linked();
    await assertSucceeds(getDoc(doc(db('mom'), 'links/kid')));
    await assertSucceeds(getDoc(doc(db('kid'), 'links/kid')));
    await assertFails(getDoc(doc(db('x'), 'links/kid')));
  });
  test('the parent changes the limits; the child can\'t', async () => {
    await linked();
    await assertSucceeds(updateDoc(doc(db('mom'), 'links/kid'), { config: { budget: 10 }, configAt: serverTimestamp() }));
    await assertFails(updateDoc(doc(db('kid'), 'links/kid'), { config: { budget: 500 } }));
  });
  test('the child reports today\'s count, which must be a whole number', async () => {
    await linked();
    await assertSucceeds(updateDoc(doc(db('kid'), 'links/kid'), { today: 7, todayDay: '2026-12-31', seenAt: serverTimestamp() }));
    await assertFails(updateDoc(doc(db('kid'), 'links/kid'), { today: -1 }));
    await assertFails(updateDoc(doc(db('kid'), 'links/kid'), { todayDay: 'x'.repeat(20) }));
  });
  test('a move request has only the expected fields', async () => {
    await linked();
    await assertSucceeds(updateDoc(doc(db('kid'), 'links/kid'), { switchRequest: { deviceId: 'android-2', deviceName: 'Pixel', at: serverTimestamp() } }));
    await assertFails(updateDoc(doc(db('kid'), 'links/kid'), { switchRequest: { deviceId: 'android-2', deviceName: 'Pixel', evil: true } }));
  });
  test('the alert counter only goes up', async () => {
    await linked();
    await assertSucceeds(updateDoc(doc(db('kid'), 'links/kid'), { alertCount: increment(1), lastAlertAt: serverTimestamp() }));
    await assertFails(updateDoc(doc(db('kid'), 'links/kid'), { alertCount: 0 }));
  });
  test('only the parent unlinks', async () => {
    await linked();
    await assertFails(deleteDoc(doc(db('kid'), 'links/kid')));
    await assertSucceeds(deleteDoc(doc(db('mom'), 'links/kid')));
  });
  test('alerts: the child writes them, only the parent reads them', async () => {
    await linked();
    const alert = { type: 'clock', atMs: 1767000000000, byMs: 3600000, zone: false, createdAt: serverTimestamp(), expireAt: new Date(Date.now() + 5e9) };
    await assertSucceeds(setDoc(doc(db('kid'), 'links/kid/alerts/a1'), alert));
    await assertSucceeds(getDoc(doc(db('mom'), 'links/kid/alerts/a1')));
    await assertFails(getDoc(doc(db('kid'), 'links/kid/alerts/a1')));
    await assertFails(getDoc(doc(db('x'), 'links/kid/alerts/a1')));
  });
  test('alerts with wrong types or unknown kinds are refused', async () => {
    await linked();
    await assertFails(setDoc(doc(db('kid'), 'links/kid/alerts/a2'), { type: 'clock', atMs: 1, byMs: 'lots' }));
    await assertFails(setDoc(doc(db('kid'), 'links/kid/alerts/a3'), { type: 'party', atMs: 1 }));
    await assertFails(setDoc(doc(db('kid'), 'links/kid/alerts/a7'), { type: 'clock', atMs: 1, expireAt: 'never' }));
    await assertFails(setDoc(doc(db('x'), 'links/kid/alerts/a4'), { type: 'clock', atMs: 1 }));
  });
  test('settings and counting-off alerts', async () => {
    await linked();
    await assertSucceeds(setDoc(doc(db('kid'), 'links/kid/alerts/a5'), { type: 'settings', page: 'appInfo', atMs: 1, createdAt: serverTimestamp() }));
    await assertSucceeds(setDoc(doc(db('kid'), 'links/kid/alerts/a6'), { type: 'countingOff', reason: 'missedRestart', atMs: 2, fromMs: 1, toMs: 2 }));
  });
});

describe('server-only data', () => {
  test('push addresses can\'t be read by apps', async () => {
    await assertSucceeds(setDoc(doc(db('a'), 'fcmTokens/a'), { token: 't', updatedAt: serverTimestamp() }));
    await assertFails(getDoc(doc(db('a'), 'fcmTokens/a')));
  });
  test('nudge rate limits are off limits', () => assertFails(setDoc(doc(db('a'), 'nudges/a_b'), { times: [] })));
});
