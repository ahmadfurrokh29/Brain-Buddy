// Brain Bean nudge sender (Cloudflare Worker).
//
// POST /nudge  { squadId, toUid }   with header  Authorization: Bearer <Firebase ID token>
//
// 1. Verifies the caller's Firebase sign-in (so nobody can send nudges without an account).
// 2. Checks caller and friend are in the same squad.
// 3. Allows 3 nudges per person pair per hour.
// 4. Sends the push through Firebase Cloud Messaging. It has a notification part, so Android shows it
//    even when Brain Bean is closed; when the app is open, the app shows it itself.
//
// Once a day (cron, see wrangler.toml) it also tidies squads: members whose app hasn't checked in for
// 30 days are removed, the owner role moves on if the owner was one of them, and empty squads are deleted.
// The app checks in daily even on days without reels, so people who simply stopped watching stay in.
//
// POST /delete-account (same Authorization header) deletes the caller's whole online account: squads
// (handing a squad over or deleting it if they were the last one), nickname, cloud backup, push address,
// nudge notes and finally the login. It runs here with admin rights because Firebase only lets an app
// delete a login that signed in minutes ago; this way one tap in the app is enough.
//
// POST /alert { alertId } (same Authorization header, from a child's phone) tells the parent who manages
// that phone about an alert the phone saved at links/{uid}/alerts/{alertId}: the clock was changed,
// counting was turned off, Brain Bean's settings were blocked, or someone tried to sign in on another phone. Each alert is pushed once, and a
// phone can trigger at most 6 pushes an hour.
//
// The Firebase service-account key lives only here, as the secret FIREBASE_SERVICE_ACCOUNT.

const INACTIVE_MS = 30 * 24 * 60 * 60 * 1000;
// The free plan allows 50 outgoing requests per run; stop a little before that.
const CLEANUP_REQUEST_BUDGET = 45;
const NUDGES_PER_WINDOW = 3;
// Parent alert pushes per child's phone per hour. Each kind of alert already repeats at most every 30 minutes,
// so this only stops a phone that has gone wrong; the alerts list still shows everything.
const ALERTS_PER_WINDOW = 20;
const WINDOW_MS = 60 * 60 * 1000;
const JWKS_URL = 'https://www.googleapis.com/service_accounts/v1/jwk/securetoken@system.gserviceaccount.com';
const APP_CHECK_JWKS_URL = 'https://firebaseappcheck.googleapis.com/v1/jwks';
// Firebase user ids and Firestore document ids: letters and digits only, so they can't reach another path.
const ID = /^[A-Za-z0-9]{1,128}$/;
// The app's requests are a few short fields; anything bigger isn't from the app.
const MAX_BODY_BYTES = 10_000;
// Every call to Google gives up after 10 seconds, so a slow answer can't leave a request hanging.
const CALL_TIMEOUT_MS = 10_000;

function timed(url, opts = {}) {
  return fetch(url, { ...opts, signal: opts.signal ?? AbortSignal.timeout(CALL_TIMEOUT_MS) });
}

export default {
  async scheduled(event, env, ctx) {
    ctx.waitUntil(cleanUpSquads(env, timed).then((r) => console.log('squad clean-up', JSON.stringify(r))));
  },

  async fetch(request, env, ctx) {
    const path = new URL(request.url).pathname;
    if (Number(request.headers.get('content-length') ?? 0) > MAX_BODY_BYTES) return json({ error: 'too large' }, 413);
    // App Check: proves the request comes from the real Brain Bean app (Play Integrity), not a script using
    // a copied sign-in. APP_CHECK in wrangler.toml: "monitor" only logs a missing or bad token, "enforce" refuses it.
    if (request.method === 'POST' && !(await verifyAppCheck(request.headers.get('X-Firebase-AppCheck'), env))) {
      if (env.APP_CHECK === 'enforce') return json({ error: 'app check failed' }, 401);
      console.log('app check: missing or invalid token on', path);
    }
    if (request.method === 'POST' && path === '/delete-account') return deleteAccount(request, env);
    if (request.method === 'POST' && path === '/alert') return parentAlert(request, env, ctx);
    if (request.method !== 'POST' || path !== '/nudge') {
      return json({ error: 'not found' }, 404);
    }
    try {
      const projectId = env.FIREBASE_PROJECT_ID;
      const sa = JSON.parse(env.FIREBASE_SERVICE_ACCOUNT);
      // Checking the sign-in and getting Google's access token don't depend on each other: do both at once.
      const [fromUid, token, body] = await Promise.all([
        verifyIdToken(request.headers.get('Authorization'), projectId),
        accessToken(sa),
        request.json().catch(() => ({})),
      ]);
      if (!fromUid) return json({ error: 'not signed in' }, 401);

      const { squadId, toUid } = body;
      if (typeof squadId !== 'string' || typeof toUid !== 'string' || !ID.test(squadId) || !ID.test(toUid) || toUid === fromUid) {
        return json({ error: 'bad request' }, 400);
      }

      const fs = (path) => `https://firestore.googleapis.com/v1/projects/${projectId}/databases/(default)/documents/${path}`;
      const auth = { Authorization: `Bearer ${token}` };
      const pairPath = `nudges/${fromUid}_${toUid}`;

      // All four reads at once (they used to run one after another, which made nudges slow).
      const [squad, pair, tokenDoc, sender] = await Promise.all([
        getDoc(fs(`squads/${encodeURIComponent(squadId)}`), auth),
        getDoc(fs(pairPath), auth),
        getDoc(fs(`fcmTokens/${toUid}`), auth),
        getDoc(fs(`squads/${encodeURIComponent(squadId)}/members/${fromUid}`), auth),
      ]);

      // Same squad?
      const members = (squad?.fields?.memberUids?.arrayValue?.values ?? []).map((v) => v.stringValue);
      if (!members.includes(fromUid) || !members.includes(toUid)) return json({ error: 'not in this squad' }, 403);

      // Rate limit per pair: at most 3 in any hour.
      const now = Date.now();
      const recent = (pair?.fields?.times?.arrayValue?.values ?? [])
        .map((v) => Number(v.integerValue ?? 0))
        .filter((t) => now - t < WINDOW_MS)
        .sort((a, b) => a - b);
      if (recent.length >= NUDGES_PER_WINDOW) {
        const retryMs = recent[recent.length - NUDGES_PER_WINDOW] + WINDOW_MS - now;
        return json({ error: 'too soon', retryInMinutes: Math.max(1, Math.ceil(retryMs / 60000)) }, 429);
      }

      const pushToken = tokenDoc?.fields?.token?.stringValue;
      if (!pushToken) return json({ error: 'friend has no notifications' }, 404);

      const name = sender?.fields?.name?.stringValue ?? 'A friend';

      const send = await timed(`https://fcm.googleapis.com/v1/projects/${projectId}/messages:send`, {
        method: 'POST',
        headers: { ...auth, 'Content-Type': 'application/json' },
        body: JSON.stringify({
          message: {
            token: pushToken,
            notification: { title: nudgeTitle(sender?.fields?.avatar?.stringValue, name), body: 'Time to put the reels down? Your squad believes in you!' },
            data: { type: 'nudge', squadId, fromName: name },
            android: { priority: 'high', notification: { channel_id: 'nudges' } },
          },
        }),
      });
      if (!send.ok) {
        const err = await send.text();
        // The friend uninstalled or the token expired: forget it.
        if (send.status === 404 || err.includes('UNREGISTERED')) {
          ctx.waitUntil(timed(fs(`fcmTokens/${toUid}`), { method: 'DELETE', headers: auth }));
          return json({ error: 'friend has no notifications' }, 404);
        }
        return json({ error: 'push failed' }, 502);
      }

      // Remember this nudge for the rate limit after answering, so the sender doesn't wait for it.
      const times = [...recent, now].map((t) => ({ integerValue: String(t) }));
      ctx.waitUntil(timed(fs(pairPath), {
        method: 'PATCH',
        headers: { ...auth, 'Content-Type': 'application/json' },
        body: JSON.stringify({ fields: { times: { arrayValue: { values: times } } } }),
      }));
      return json({ ok: true, left: NUDGES_PER_WINDOW - times.length });
    } catch (e) {
      return json({ error: 'server error' }, 500);
    }
  },
};

// ------------------------------------------------------------------ parent control alerts

async function parentAlert(request, env, ctx) {
  try {
    const projectId = env.FIREBASE_PROJECT_ID;
    const [uid, token, body] = await Promise.all([
      verifyIdToken(request.headers.get('Authorization'), projectId),
      accessToken(JSON.parse(env.FIREBASE_SERVICE_ACCOUNT)),
      request.json().catch(() => ({})),
    ]);
    if (!uid) return json({ error: 'not signed in' }, 401);
    const { alertId } = body;
    if (typeof alertId !== 'string' || !/^[A-Za-z0-9_-]{1,80}$/.test(alertId)) return json({ error: 'bad request' }, 400);

    const fs = (path) => `https://firestore.googleapis.com/v1/projects/${projectId}/databases/(default)/documents/${path}`;
    const auth = { Authorization: `Bearer ${token}` };
    const alertPath = `links/${uid}/alerts/${alertId}`;
    const ratePath = `alertPushes/${uid}`;
    const [link, alert, rate] = await Promise.all([
      getDoc(fs(`links/${uid}`), auth),
      getDoc(fs(alertPath), auth),
      getDoc(fs(ratePath), auth),
    ]);
    const parentUid = link?.fields?.parentUid?.stringValue;
    if (!parentUid || !alert) {
      console.log('alert: no link or alert', uid, alertId, Boolean(parentUid), Boolean(alert));
      return json({ error: 'not found' }, 404);
    }
    if (alert.fields?.pushedAt) return json({ ok: true, already: true });

    const now = Date.now();
    const recent = (rate?.fields?.times?.arrayValue?.values ?? [])
      .map((v) => Number(v.integerValue ?? 0))
      .filter((t) => now - t < WINDOW_MS);
    if (recent.length >= ALERTS_PER_WINDOW) {
      console.log('alert: hourly limit reached', uid);
      return json({ error: 'too many' }, 429);
    }

    const tokenDoc = await getDoc(fs(`fcmTokens/${parentUid}`), auth);
    const pushToken = tokenDoc?.fields?.token?.stringValue;
    if (!pushToken) {
      console.log('alert: parent has no push address', parentUid);
      return json({ error: 'parent has no notifications' }, 404);
    }

    const phone = link.fields?.deviceName?.stringValue || 'Your child\'s phone';
    // One notification per child's phone: a newer alert replaces it, with how many are waiting. The app takes
    // it away when the parent opens that phone's alerts (tag "alert-<uid>").
    const unread = Math.max(1, num(link.fields?.alertCount) - num(link.fields?.alertsSeen));
    const parts = alertParts(alert.fields ?? {});
    const text = unread > 1 ? `${phone} · ${unread} new alerts\n${parts.detail}` : `${phone} · ${parts.detail}`;
    const send = await timed(`https://fcm.googleapis.com/v1/projects/${projectId}/messages:send`, {
      method: 'POST',
      headers: { ...auth, 'Content-Type': 'application/json' },
      body: JSON.stringify({
        message: {
          token: pushToken,
          notification: { title: parts.title, body: text },
          data: {
            type: 'parentAlert',
            childUid: uid,
            route: `/parent/device/${uid}`,
            alertType: alert.fields?.type?.stringValue ?? '',
            page: alert.fields?.page?.stringValue ?? '',
          },
          android: { priority: 'high', notification: { channel_id: 'parent_alerts', tag: `alert-${uid}` } },
        },
      }),
    });
    if (!send.ok) {
      const err = await send.text();
      console.log('alert: push failed', send.status, err.slice(0, 300));
      if (send.status === 404 || err.includes('UNREGISTERED')) {
        ctx.waitUntil(timed(fs(`fcmTokens/${parentUid}`), { method: 'DELETE', headers: auth }));
        return json({ error: 'parent has no notifications' }, 404);
      }
      return json({ error: 'push failed' }, 502);
    }

    // Remember it was pushed (so it isn't pushed twice) and count it for the hourly limit.
    const patch = (path, mask, fields) => timed(`${fs(path)}?${mask.map((m) => `updateMask.fieldPaths=${m}`).join('&')}`, {
      method: 'PATCH',
      headers: { ...auth, 'Content-Type': 'application/json' },
      body: JSON.stringify({ fields }),
    });
    ctx.waitUntil(Promise.all([
      patch(alertPath, ['pushedAt'], { pushedAt: { integerValue: String(now) } }),
      patch(ratePath, ['times'], { times: { arrayValue: { values: [...recent, now].map((t) => ({ integerValue: String(t) })) } } }),
    ]));
    return json({ ok: true });
  } catch (e) {
    console.log('alert failed', String(e));
    return json({ error: 'server error' }, 500);
  }
}

/**
 * An alert's notification: a short title for what happened and one line of detail (Firestore REST fields).
 * The app words its alert list the same way (lib/core/parent_control.dart, ParentAlert).
 */
/**
 * A nudge's title. Profile pictures are Brain Bean mascots now, saved by id ("classic", "ninja"): those show
 * as a brain. Older apps still save an emoji, which is shown as it is.
 */
export function nudgeTitle(avatar, name) {
  const face = !avatar ? '👋' : /^[a-z]{1,16}$/.test(avatar) ? '🧠' : avatar;
  return `${face} Nudge from ${name}`;
}

export function alertParts(f) {
  switch (f.type?.stringValue) {
    case 'clock': {
      const by = num(f.byMs);
      const zone = f.zone?.booleanValue;
      return {
        title: zone ? 'Time zone changed' : 'Clock changed',
        detail: `Moved ${duration(Math.abs(by))} ${by >= 0 ? 'forward' : 'back'}. Limits still follow the real time.`,
      };
    }
    case 'countingOff':
      switch (f.reason?.stringValue) {
        case 'switchedOff': return { title: 'Counting turned off', detail: "Brain Bean's accessibility switch was turned off." };
        case 'missedRestart': return { title: 'Counting was off', detail: "Brain Bean wasn't running for a while (maybe safe mode)." };
        default: return { title: 'Counting stopped', detail: 'Reel counting has stopped running.' };
      }
    case 'settings':
      switch (f.page?.stringValue) {
        case 'appInfo': return { title: 'App info blocked', detail: "Tried to open Brain Bean's App info." };
        case 'accessibility': return { title: 'Accessibility switch blocked', detail: 'Tried to turn reel counting off.' };
        case 'permissions': return { title: 'Permissions blocked', detail: "Tried to change Brain Bean's permissions." };
        case 'uninstall': return { title: 'Uninstall blocked', detail: 'Tried to uninstall Brain Bean.' };
        case 'store': return { title: 'Uninstall blocked', detail: 'Tried to uninstall Brain Bean from the Play Store.' };
        default: return { title: 'Settings blocked', detail: "Tried to open Brain Bean's settings." };
      }
    case 'switch': {
      const phone = f.phone?.stringValue;
      return { title: 'Sign-in on another phone', detail: `Tried to sign in on ${phone || 'another phone'}.` };
    }
    default:
      return { title: 'New alert', detail: 'Open Brain Bean to see it.' };
  }
}

/** "1 day", "3 hours", "25 minutes". */
export function duration(ms) {
  const minutes = Math.round(ms / 60000);
  if (minutes >= 24 * 60 && minutes % (24 * 60) < 60) return plural(Math.round(minutes / (24 * 60)), 'day');
  if (minutes >= 60) return plural(Math.round(minutes / 60), 'hour');
  return plural(minutes, 'minute');
}

function plural(n, word) {
  return `${n} ${word}${n === 1 ? '' : 's'}`;
}

// ------------------------------------------------------------------ deleting an account

async function deleteAccount(request, env) {
  try {
    const projectId = env.FIREBASE_PROJECT_ID;
    const uid = await verifyIdToken(request.headers.get('Authorization'), projectId);
    if (!uid) return json({ error: 'not signed in' }, 401);
    const token = await accessToken(JSON.parse(env.FIREBASE_SERVICE_ACCOUNT));
    const auth = { Authorization: `Bearer ${token}` };
    const dbPath = `projects/${projectId}/databases/(default)`;
    const docs = `https://firestore.googleapis.com/v1/${dbPath}/documents`;
    const writes = [];

    // Squads: leave each one. The last one out deletes it; an owner leaving hands it to the next member.
    const q = await timed(`${docs}:runQuery`, {
      method: 'POST',
      headers: { ...auth, 'Content-Type': 'application/json' },
      body: JSON.stringify({
        structuredQuery: {
          from: [{ collectionId: 'squads' }],
          where: { fieldFilter: { field: { fieldPath: 'memberUids' }, op: 'ARRAY_CONTAINS', value: { stringValue: uid } } },
        },
      }),
    });
    if (!q.ok) throw new Error(`squad query ${q.status}`);
    for (const row of await q.json()) {
      const squad = row.document;
      if (!squad) continue;
      const f = squad.fields ?? {};
      const others = (f.memberUids?.arrayValue?.values ?? []).map((v) => v.stringValue).filter((m) => m !== uid);
      if (others.length === 0) {
        for (const name of await listNames(`https://firestore.googleapis.com/v1/${squad.name}/members`, auth)) writes.push({ delete: name });
        if (f.code?.stringValue) writes.push({ delete: `${dbPath}/documents/codes/${f.code.stringValue}` });
        writes.push({ delete: squad.name });
      } else {
        const fields = { memberUids: { arrayValue: { values: others.map((m) => ({ stringValue: m })) } } };
        const mask = ['memberUids'];
        if (f.ownerUid?.stringValue === uid) {
          fields.ownerUid = { stringValue: others[0] };
          mask.push('ownerUid');
        }
        writes.push({ update: { name: squad.name, fields }, updateMask: { fieldPaths: mask } });
        writes.push({ delete: `${squad.name}/members/${uid}` });
      }
    }

    // Cloud backup, nickname, push address.
    for (const name of await listNames(`${docs}/users/${uid}/days`, auth)) writes.push({ delete: name });
    writes.push({ delete: `${dbPath}/documents/users/${uid}/backup/settings` });
    writes.push({ delete: `${dbPath}/documents/users/${uid}` });
    writes.push({ delete: `${dbPath}/documents/fcmTokens/${uid}` });

    // Parent control alerts from this person's phone, and their push count.
    for (const name of await listNames(`${docs}/links/${uid}/alerts`, auth)) writes.push({ delete: name });
    writes.push({ delete: `${dbPath}/documents/alertPushes/${uid}` });

    // Nudge rate-limit notes this person sent or received ("from_to").
    for (const name of await listNames(`${docs}/nudges`, auth)) {
      const id = name.split('/').pop();
      if (id.startsWith(`${uid}_`) || id.endsWith(`_${uid}`)) writes.push({ delete: name });
    }

    // Firestore takes up to 500 writes per commit.
    for (let i = 0; i < writes.length; i += 450) {
      const c = await timed(`https://firestore.googleapis.com/v1/${dbPath}/documents:commit`, {
        method: 'POST',
        headers: { ...auth, 'Content-Type': 'application/json' },
        body: JSON.stringify({ writes: writes.slice(i, i + 450) }),
      });
      if (!c.ok) throw new Error(`commit ${c.status}: ${await c.text()}`);
    }

    // Finally the login itself.
    const d = await timed(`https://identitytoolkit.googleapis.com/v1/projects/${projectId}/accounts:delete`, {
      method: 'POST',
      headers: { ...auth, 'Content-Type': 'application/json' },
      body: JSON.stringify({ localId: uid }),
    });
    if (!d.ok) throw new Error(`delete login ${d.status}: ${await d.text()}`);
    return json({ ok: true });
  } catch (e) {
    console.log('delete-account failed', String(e));
    return json({ error: 'server error' }, 500);
  }
}

/** Full names of all documents in a collection (just the names, no fields). */
async function listNames(collectionUrl, auth) {
  const names = [];
  let pageToken = '';
  do {
    const r = await timed(`${collectionUrl}?pageSize=300&mask.fieldPaths=__name__${pageToken ? `&pageToken=${pageToken}` : ''}`, { headers: auth });
    if (!r.ok) {
      if (r.status === 404) return names;
      throw new Error(`list ${r.status}`);
    }
    const page = await r.json();
    for (const doc of page.documents ?? []) names.push(doc.name);
    pageToken = page.nextPageToken ?? '';
  } while (pageToken);
  return names;
}

// ------------------------------------------------------------------ daily squad clean-up

/**
 * The nightly job: removes inactive members from every squad, and once a week judges each squad's plant.
 * Everything is read and written in bulk (all squads, all members, all plant counts, then a few commits),
 * so one run stays within the free plan's request limit even with thousands of squads.
 * [http] is fetch (swappable in tests).
 */
export async function cleanUpSquads(env, http, now = Date.now()) {
  const result = { squads: 0, membersRemoved: 0, squadsDeleted: 0, plants: 0, requests: 0, stoppedEarly: false };
  const call = async (url, init) => {
    if (result.requests + 1 > CLEANUP_REQUEST_BUDGET) throw new BudgetSpent();
    result.requests++;
    return http(url, init);
  };
  const token = await accessToken(JSON.parse(env.FIREBASE_SERVICE_ACCOUNT));
  result.requests++; // the token request
  const auth = { Authorization: `Bearer ${token}` };
  const jsonHeaders = { ...auth, 'Content-Type': 'application/json' };
  const base = `https://firestore.googleapis.com/v1/projects/${env.FIREBASE_PROJECT_ID}/databases/(default)/documents`;

  try {
    // 1. Every squad.
    const squads = [];
    let pageToken = '';
    do {
      const r = await call(`${base}/squads?pageSize=300${pageToken ? `&pageToken=${pageToken}` : ''}`, { headers: auth });
      if (!r.ok) throw new Error(`listing squads failed: ${r.status}`);
      const page = await r.json();
      squads.push(...(page.documents ?? []));
      pageToken = page.nextPageToken ?? '';
    } while (pageToken);
    if (squads.length === 0) return result;

    // 2. Every squad's members, in one query across all squads (pages of 1000).
    const membersOf = await allMembers(base, jsonHeaders, call, squads, auth);

    // 3. Who's inactive, and which squads' plants are due this week.
    const week = previousWeekKey(now);
    const plans = squads.map((squad) => {
      const f = squad.fields ?? {};
      const memberUids = (f.memberUids?.arrayValue?.values ?? []).map((v) => v.stringValue);
      const members = membersOf.get(squad.name) ?? [];
      const lastSeen = new Map(members.map((m) => [m.name.split('/').pop(), Date.parse(m.updateTime)]));
      const created = Date.parse(squad.createTime);
      const inactive = memberUids.filter((uid) => now - (lastSeen.get(uid) ?? created) > INACTIVE_MS);
      const keep = memberUids.filter((uid) => !inactive.includes(uid));
      const plant = readPlant(f.plant);
      const plantDue = keep.length > 0 && plant?.week !== week;
      return { squad, f, memberUids, members, inactive, keep, plant, plantDue };
    });

    // 4. Last week's saved plant counts for the squads that are due (batches of 100).
    const saved = await batchGetCounts(base, jsonHeaders, call, plans.filter((p) => p.plantDue).map((p) => `${p.squad.name}/private/plant`));

    // 5. All the changes.
    const writes = [];
    const dbDocs = base.replace('https://firestore.googleapis.com/v1/', '');
    for (const p of plans) {
      result.squads++;
      const { squad, f, members, inactive, keep } = p;
      const squadWrite = { update: { name: squad.name, fields: {} }, updateMask: { fieldPaths: [] } };
      if (inactive.length > 0 && keep.length === 0) {
        // Nobody left: delete the squad, its invite code, its plant's counts and everyone's numbers.
        for (const m of members) writes.push({ delete: m.name });
        const code = f.code?.stringValue;
        if (code) writes.push({ delete: `${dbDocs}/codes/${code}` });
        writes.push({ delete: `${squad.name}/private/plant` });
        writes.push({ delete: squad.name });
        result.squadsDeleted++;
        result.membersRemoved += inactive.length;
        continue;
      }
      if (inactive.length > 0) {
        squadWrite.update.fields.memberUids = { arrayValue: { values: keep.map((uid) => ({ stringValue: uid })) } };
        squadWrite.updateMask.fieldPaths.push('memberUids');
        if (inactive.includes(f.ownerUid?.stringValue)) {
          // The owner left for good: the longest-standing remaining member takes over.
          squadWrite.update.fields.ownerUid = { stringValue: keep[0] };
          squadWrite.updateMask.fieldPaths.push('ownerUid');
        }
        const hasNumbers = new Set(members.map((m) => m.name.split('/').pop()));
        for (const uid of inactive) if (hasNumbers.has(uid)) writes.push({ delete: `${squad.name}/members/${uid}` });
        result.membersRemoved += inactive.length;
      }
      if (p.plantDue) {
        const active = members.filter((m) => keep.includes(m.name.split('/').pop()));
        const lastCounts = saved.get(`${squad.name}/private/plant`) ?? {};
        const next = Date.parse(squad.createTime) >= weekEndMs(week)
          ? { plant: { ...newPlant(), week }, counts: {} } // made after that week ended: starts as a seed
          : judgePlant(p.plant ?? newPlant(), active.map((m) => memberWeek(m, week, lastCounts)), week);
        squadWrite.update.fields.plant = plantValue(next.plant);
        squadWrite.updateMask.fieldPaths.push('plant');
        writes.push({ update: { name: `${squad.name}/private/plant`, fields: { counts: countsValue(next.counts), week: { stringValue: week } } } });
        result.plants++;
      }
      // Only the fields in the mask change, and only if the squad still exists (it could be deleted meanwhile).
      if (squadWrite.updateMask.fieldPaths.length > 0) writes.push({ ...squadWrite, currentDocument: { exists: true } });
    }

    // 6. Save, up to 400 changes per request. Each change stands alone: one that can't be made (a squad
    // deleted in the meantime) doesn't stop the others. A squad's changes stay in the same request.
    for (const chunk of chunkWrites(writes, 400)) {
      const r = await call(`${base}:batchWrite`, { method: 'POST', headers: jsonHeaders, body: JSON.stringify({ writes: chunk }) });
      if (!r.ok) {
        console.log('squad clean-up save failed', r.status, await r.text());
        continue;
      }
      const failed = ((await r.json()).status ?? []).filter((st) => st.code && st.code !== 0).length;
      if (failed > 0) console.log('squad clean-up: changes not made', failed);
    }
  } catch (e) {
    if (!(e instanceof BudgetSpent)) throw e;
    result.stoppedEarly = true;
  }
  return result;
}

class BudgetSpent extends Error {}

/**
 * Every squad's members (their numbers docs), keyed by the squad's resource name. One collection-group
 * query in pages of 1000; if that query isn't available, one list per squad instead.
 */
async function allMembers(base, json, call, squads, auth) {
  const out = new Map();
  const add = (doc) => {
    const squadName = doc.name.slice(0, doc.name.lastIndexOf('/members/'));
    if (!out.has(squadName)) out.set(squadName, []);
    out.get(squadName).push(doc);
  };
  let after = null;
  for (;;) {
    const query = {
      structuredQuery: {
        from: [{ collectionId: 'members', allDescendants: true }],
        orderBy: [{ field: { fieldPath: '__name__' }, direction: 'ASCENDING' }],
        limit: 1000,
        ...(after ? { startAt: { values: [{ referenceValue: after }], before: false } } : {}),
      },
    };
    const r = await call(`${base}:runQuery`, { method: 'POST', headers: json, body: JSON.stringify(query) });
    if (!r.ok) {
      console.log('members query failed, listing each squad instead', r.status);
      out.clear();
      for (const squad of squads) {
        const l = await call(`https://firestore.googleapis.com/v1/${squad.name}/members?pageSize=50`, { headers: auth });
        if (l.ok) for (const doc of (await l.json()).documents ?? []) add(doc);
      }
      return out;
    }
    const docs = (await r.json()).map((x) => x.document).filter(Boolean);
    for (const doc of docs) if (doc.name.includes('/squads/')) add(doc);
    if (docs.length < 1000) return out;
    after = docs[docs.length - 1].name;
  }
}

/** The saved counts of these plant docs (batches of 100). Missing docs are simply left out. */
async function batchGetCounts(base, json, call, names) {
  const out = new Map();
  for (let i = 0; i < names.length; i += 100) {
    const documents = names.slice(i, i + 100);
    const r = await call(`${base}:batchGet`, { method: 'POST', headers: json, body: JSON.stringify({ documents }) });
    if (!r.ok) continue; // no saved counts: the plant is judged on this week's numbers alone
    for (const x of await r.json()) if (x.found) out.set(x.found.name, readCounts(x.found.fields?.counts));
  }
  return out;
}

/** Splits writes into commits of at most [max], keeping each squad's writes together. */
function chunkWrites(writes, max) {
  const squadOf = (w) => {
    const name = w.delete ?? w.update?.name ?? '';
    const m = name.match(/^(.*\/squads\/[^/]+)/);
    return m ? m[1] : null; // an invite code: goes with the squad before it
  };
  let cur = [];
  let curSquad = null;
  const chunks = [];
  for (const w of writes) {
    const sq = squadOf(w) ?? curSquad;
    if (cur.length >= max && sq !== curSquad) {
      chunks.push(cur);
      cur = [];
    }
    cur.push(w);
    curSquad = sq;
  }
  if (cur.length) chunks.push(cur);
  return chunks;
}

// ------------------------------------------------------------------ squad plant

/** Under this many reels in a week (about 20 a day) always counts as a good week. */
export const PLANT_LOW_WEEK = 140;
const PLANT_TREES_MAX = 100;
const DAY_MS = 24 * 60 * 60 * 1000;

/** The Monday (yyyy-MM-dd) of the week [ms] is in, as the app writes week keys. */
export function mondayKey(ms) {
  const d = new Date(ms);
  const back = (d.getUTCDay() + 6) % 7;
  return new Date(Date.UTC(d.getUTCFullYear(), d.getUTCMonth(), d.getUTCDate() - back)).toISOString().slice(0, 10);
}

/** The week that ended most recently (the one the plant is judged on). */
export function previousWeekKey(ms) {
  return mondayKey(ms - 7 * DAY_MS);
}

function weekEndMs(week) {
  return Date.parse(`${week}T00:00:00Z`) + 7 * DAY_MS;
}

export function newPlant() {
  return { stage: 0, droopy: false, week: '', from: 0, change: 'none', good: 0, counted: 0, trees: [] };
}

/**
 * One member's reels in [week], and the week before if known (saved by last week's check, or still on
 * their numbers). count is null when their app didn't report that week: they don't count either way.
 */
export function memberWeek(doc, week, lastCounts) {
  const f = doc.fields ?? {};
  const uid = doc.name.split('/').pop();
  let count = null;
  let before = lastCounts[uid] ?? null;
  if (f.weekKey?.stringValue === week) {
    count = num(f.weekWatched);
    if (before === null && f.prevWeekKey?.stringValue === previousWeekKey(Date.parse(`${week}T12:00:00Z`))) before = num(f.prevWeekWatched);
  } else if (f.prevWeekKey?.stringValue === week) {
    count = num(f.prevWeekWatched);
  }
  return { uid, count, before };
}

/**
 * The weekly rule. A member's week is good with fewer reels than the week before, or under PLANT_LOW_WEEK.
 * If at least half of those who reported had a good week the plant grows a stage; otherwise it drops one
 * and droops. Reaching stage 4 (blooming tree) saves a tree to the forest; the week after, a new seed
 * starts (and that week's result applies to it). Nobody reported: nothing changes.
 */
export function judgePlant(plant, members, week) {
  const counted = members.filter((m) => m.count !== null);
  const good = counted.filter((m) => m.count < PLANT_LOW_WEEK || (m.before !== null && m.count < m.before)).length;
  const from = plant.stage;
  let stage = from === 4 ? 0 : from; // a bloomed tree is in the forest already: new seed
  let droopy = false;
  let change;
  const trees = [...plant.trees];
  if (counted.length === 0) {
    change = from === 4 ? 'newSeed' : 'none';
    droopy = plant.droopy && from !== 4;
  } else if (good * 2 >= counted.length) {
    stage = Math.min(4, stage + 1);
    change = stage === 4 ? 'bloomed' : 'grew';
    if (stage === 4) trees.push(week);
  } else {
    stage = Math.max(0, stage - 1);
    droopy = true;
    change = 'drooped';
  }
  const counts = {};
  for (const m of counted) counts[m.uid] = m.count;
  return {
    plant: { stage, droopy, week, from, change, good, counted: counted.length, trees: trees.slice(-PLANT_TREES_MAX) },
    counts,
  };
}

function readPlant(v) {
  const f = v?.mapValue?.fields;
  if (!f) return null;
  return {
    stage: num(f.stage),
    droopy: f.droopy?.booleanValue === true,
    week: f.week?.stringValue ?? '',
    from: num(f.from),
    change: f.change?.stringValue ?? 'none',
    good: num(f.good),
    counted: num(f.counted),
    trees: (f.trees?.arrayValue?.values ?? []).map((t) => t.stringValue),
  };
}

function plantValue(p) {
  return {
    mapValue: {
      fields: {
        stage: { integerValue: String(p.stage) },
        droopy: { booleanValue: p.droopy },
        week: { stringValue: p.week },
        from: { integerValue: String(p.from) },
        change: { stringValue: p.change },
        good: { integerValue: String(p.good) },
        counted: { integerValue: String(p.counted) },
        trees: { arrayValue: { values: p.trees.map((t) => ({ stringValue: t })) } },
      },
    },
  };
}

function readCounts(v) {
  const out = {};
  for (const [uid, c] of Object.entries(v?.mapValue?.fields ?? {})) out[uid] = num(c);
  return out;
}

function countsValue(counts) {
  return { mapValue: { fields: Object.fromEntries(Object.entries(counts).map(([uid, c]) => [uid, { integerValue: String(c) }])) } };
}

function num(v) {
  return Number(v?.integerValue ?? v?.doubleValue ?? 0);
}

function json(body, status = 200) {
  return new Response(JSON.stringify(body), { status, headers: { 'Content-Type': 'application/json' } });
}

async function getDoc(url, headers) {
  const r = await timed(url, { headers });
  return r.ok ? r.json() : null;
}

// ------------------------------------------------------------------ Firebase ID token check

let jwksCache = { keys: null, until: 0 };

async function verifyIdToken(header, projectId) {
  // Any malformed token is simply "not signed in".
  try {
    return await checkIdToken(header, projectId);
  } catch {
    return null;
  }
}

async function checkIdToken(header, projectId) {
  const token = header?.startsWith('Bearer ') ? header.slice(7) : null;
  if (!token) return null;
  const [h, p, s] = token.split('.');
  if (!h || !p || !s) return null;
  const head = JSON.parse(b64urlText(h));
  const claims = JSON.parse(b64urlText(p));
  const now = Math.floor(Date.now() / 1000);
  if (head.alg !== 'RS256') return null;
  if (claims.aud !== projectId || claims.iss !== `https://securetoken.google.com/${projectId}`) return null;
  if (claims.exp < now || claims.iat > now + 300 || !claims.sub) return null;

  if (!jwksCache.keys || Date.now() > jwksCache.until) {
    const r = await timed(JWKS_URL);
    jwksCache = { keys: (await r.json()).keys, until: Date.now() + 60 * 60 * 1000 };
  }
  const jwk = jwksCache.keys.find((k) => k.kid === head.kid);
  if (!jwk) return null;
  const key = await crypto.subtle.importKey('jwk', jwk, { name: 'RSASSA-PKCS1-v1_5', hash: 'SHA-256' }, false, ['verify']);
  const ok = await crypto.subtle.verify('RSASSA-PKCS1-v1_5', key, b64urlBytes(s), new TextEncoder().encode(`${h}.${p}`));
  return ok ? claims.sub : null;
}

// ------------------------------------------------------------------ App Check token check

let appCheckKeys = { keys: null, until: 0 };

export async function verifyAppCheck(token, env) {
  try {
    if (!token) return false;
    const number = env.FIREBASE_PROJECT_NUMBER;
    const [h, p, s] = token.split('.');
    if (!h || !p || !s) return false;
    const head = JSON.parse(b64urlText(h));
    const claims = JSON.parse(b64urlText(p));
    if (head.alg !== 'RS256' || head.typ !== 'JWT') return false;
    if (claims.iss !== `https://firebaseappcheck.googleapis.com/${number}`) return false;
    const aud = Array.isArray(claims.aud) ? claims.aud : [claims.aud];
    if (!aud.includes(`projects/${number}`)) return false;
    if (!(claims.exp > Math.floor(Date.now() / 1000))) return false;

    if (!appCheckKeys.keys || Date.now() > appCheckKeys.until) {
      const r = await timed(APP_CHECK_JWKS_URL, { signal: AbortSignal.timeout(10_000) });
      // Google asks for these keys to be cached no longer than 6 hours.
      appCheckKeys = { keys: (await r.json()).keys, until: Date.now() + 6 * 60 * 60 * 1000 };
    }
    const jwk = appCheckKeys.keys.find((k) => k.kid === head.kid);
    if (!jwk) return false;
    const key = await crypto.subtle.importKey('jwk', jwk, { name: 'RSASSA-PKCS1-v1_5', hash: 'SHA-256' }, false, ['verify']);
    return await crypto.subtle.verify('RSASSA-PKCS1-v1_5', key, b64urlBytes(s), new TextEncoder().encode(`${h}.${p}`));
  } catch {
    return false;
  }
}

// ------------------------------------------------------------------ Google access token from the service account

let tokenCache = { token: null, until: 0 };

async function accessToken(sa) {
  if (tokenCache.token && Date.now() < tokenCache.until) return tokenCache.token;
  const now = Math.floor(Date.now() / 1000);
  const header = b64url(JSON.stringify({ alg: 'RS256', typ: 'JWT' }));
  const claims = b64url(JSON.stringify({
    iss: sa.client_email,
    // datastore: Firestore. firebase.messaging: pushes. identitytoolkit: deleting a login.
    scope: 'https://www.googleapis.com/auth/datastore https://www.googleapis.com/auth/firebase.messaging '
      + 'https://www.googleapis.com/auth/identitytoolkit',
    aud: 'https://oauth2.googleapis.com/token',
    iat: now,
    exp: now + 3600,
  }));
  const pem = sa.private_key.replace(/-----[^-]+-----/g, '').replace(/\s/g, '');
  const der = Uint8Array.from(atob(pem), (c) => c.charCodeAt(0));
  const key = await crypto.subtle.importKey('pkcs8', der, { name: 'RSASSA-PKCS1-v1_5', hash: 'SHA-256' }, false, ['sign']);
  const sig = await crypto.subtle.sign('RSASSA-PKCS1-v1_5', key, new TextEncoder().encode(`${header}.${claims}`));
  const r = await timed('https://oauth2.googleapis.com/token', {
    method: 'POST',
    headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
    body: `grant_type=urn%3Aietf%3Aparams%3Aoauth%3Agrant-type%3Ajwt-bearer&assertion=${header}.${claims}.${b64urlFromBytes(new Uint8Array(sig))}`,
  });
  const body = await r.json();
  tokenCache = { token: body.access_token, until: Date.now() + 50 * 60 * 1000 };
  return body.access_token;
}

// ------------------------------------------------------------------ base64url helpers

function b64url(text) {
  return b64urlFromBytes(new TextEncoder().encode(text));
}

function b64urlFromBytes(bytes) {
  let s = '';
  for (const b of bytes) s += String.fromCharCode(b);
  return btoa(s).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
}

function b64urlBytes(s) {
  const pad = s.replace(/-/g, '+').replace(/_/g, '/') + '==='.slice((s.length + 3) % 4);
  return Uint8Array.from(atob(pad), (c) => c.charCodeAt(0));
}

function b64urlText(s) {
  return new TextDecoder().decode(b64urlBytes(s));
}
