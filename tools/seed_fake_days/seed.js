// Writes made-up day summaries into one user's cloud backup (users/{uid}/days/{day}), so the app has
// history to show. Sign out and back in on the phone and the app restores them like a real backup.
//
//   node seed.js <uid> [--days 45] [--key service-account.json] [--dry-run]
//   node seed.js <uid> --delete [--days 45] [--key ...]      deletes EVERY cloud day in that range,
//                                                            real ones too (the app re-uploads restored days)
//
// Days that already exist in the cloud (real backups) are never overwritten. On the phone, days it
// counted itself keep their real numbers. To clear fake days from the phone: Settings → Delete all data.

const fs = require('fs');
const path = require('path');

const args = process.argv.slice(2);
const uid = args.find((a) => !a.startsWith('--') && !/^\d+$/.test(a) && !a.endsWith('.json'));
const opt = (name, fallback) => {
  const i = args.indexOf(`--${name}`);
  return i >= 0 ? args[i + 1] : fallback;
};
const days = parseInt(opt('days', '45'), 10);
const keyPath = opt('key', path.join(__dirname, 'service-account.json'));
const dryRun = args.includes('--dry-run');
const del = args.includes('--delete');

if (!uid) {
  console.error('Usage: node seed.js <uid> [--days 45] [--key service-account.json] [--dry-run | --delete]');
  process.exit(1);
}

// ---------------------------------------------------------------- fake data

const APPS = [
  { pkg: 'com.instagram.android', name: 'Instagram', share: 0.45 },
  { pkg: 'com.google.android.youtube', name: 'YouTube', share: 0.3 },
  { pkg: 'com.zhiliaoapp.musically', name: 'TikTok', share: 0.17 },
  { pkg: 'com.facebook.katana', name: 'Facebook', share: 0.08 },
];
const REASONS = ["I'm bored", 'I want to relax', 'Looking for something', 'Closed'];
// How reels spread over the day: quiet at night, a lunch bump, the big peak in the evening.
const HOUR_WEIGHT = [2, 1, 0.5, 0.2, 0, 0, 0.3, 1.5, 2, 1.5, 1.5, 2, 3, 2.5, 1.5, 1.5, 2, 3, 3.5, 4, 5, 6, 5.5, 4];

let seed = [...uid].reduce((h, c) => (h * 31 + c.charCodeAt(0)) >>> 0, 7);
const rand = () => ((seed = (seed * 1664525 + 1013904223) >>> 0) / 2 ** 32);
const around = (n, spread = 0.25) => Math.max(0, Math.round(n * (1 + (rand() * 2 - 1) * spread)));

function dayKey(d) {
  const p = (n) => String(n).padStart(2, '0');
  return `${d.getFullYear()}-${p(d.getMonth() + 1)}-${p(d.getDate())}`;
}

/** One day's summary, in exactly the shape the app's Db.daySummary uploads. */
function fakeDay(date, progress) {
  // Starts around 260 reels a day and falls towards ~90: the user is "getting better".
  const weekend = date.getDay() === 0 || date.getDay() === 6;
  const watched = around((260 - 170 * progress) * (weekend ? 1.3 : 1));
  const skimmed = around(watched * 0.35);
  const ads = around(watched * 0.06, 0.5);

  const hours = new Array(24).fill(0);
  const total = HOUR_WEIGHT.reduce((a, b) => a + b, 0);
  for (let i = 0; i < watched; i++) {
    let r = rand() * total;
    let h = 0;
    while ((r -= HOUR_WEIGHT[h]) > 0) h++;
    hours[h]++;
  }

  let leftW = watched;
  let leftS = skimmed;
  let ms = 0;
  const apps = APPS.map((a, i) => {
    const last = i === APPS.length - 1;
    const w = last ? leftW : Math.min(leftW, around(watched * a.share, 0.3));
    const s = last ? leftS : Math.min(leftS, around(skimmed * a.share, 0.3));
    leftW -= w;
    leftS -= s;
    const appMs = (w * around(14, 0.3) + s * around(3, 0.3)) * 1000; // ~14 s per watched reel, ~3 s skimmed
    ms += appMs;
    return { pkg: a.pkg, name: a.name, watched: w, skimmed: s, ms: appMs };
  }).filter((a) => a.watched + a.skimmed > 0);

  const intents = {};
  for (let i = around(4, 0.8); i > 0; i--) {
    const r = REASONS[Math.floor(rand() * REASONS.length)];
    intents[r] = (intents[r] || 0) + 1;
  }

  return { day: dayKey(date), watched, skimmed, ads, ms, unlocks: around(watched > 150 ? 2 : 0.6, 1), apps, hours, intents };
}

// Yesterday back to `days` days ago. Today is left to the phone's own counting.
const range = [];
for (let i = days; i >= 1; i--) {
  const d = new Date();
  d.setHours(12, 0, 0, 0);
  d.setDate(d.getDate() - i);
  range.push({ date: d, progress: (days - i) / Math.max(1, days - 1) });
}

// ---------------------------------------------------------------- write

async function main() {
  if (dryRun) {
    const out = path.join(__dirname, 'fake_days.json');
    fs.writeFileSync(out, JSON.stringify(range.map((r) => fakeDay(r.date, r.progress)), null, 2));
    console.log(`Dry run: wrote ${range.length} days to ${out}. Nothing sent to Firebase.`);
    return;
  }
  if (!fs.existsSync(keyPath)) {
    console.error(`No service account key at ${keyPath}.\nFirebase console → Project settings → Service accounts → Generate new private key, save it there.`);
    process.exit(1);
  }
  const admin = require('firebase-admin');
  admin.initializeApp({ credential: admin.credential.cert(JSON.parse(fs.readFileSync(keyPath, 'utf8'))) });
  const col = admin.firestore().collection('users').doc(uid).collection('days');

  let written = 0;
  let skipped = 0;
  const batch = admin.firestore().batch();
  for (const r of range) {
    const ref = col.doc(dayKey(r.date));
    const snap = await ref.get();
    if (del) {
      if (snap.exists) { batch.delete(ref); written++; } else skipped++;
      continue;
    }
    if (snap.exists) { skipped++; continue; } // a real backup: leave it alone
    batch.set(ref, { ...fakeDay(r.date, r.progress), updatedAt: admin.firestore.FieldValue.serverTimestamp() });
    written++;
  }
  await batch.commit();
  console.log(del
    ? `Deleted ${written} cloud days in the range (${skipped} had none).`
    : `Wrote ${written} fake days to users/${uid}/days (${skipped} days already had real backups, left alone).`);
}

main().catch((e) => { console.error(e.message); process.exit(1); });
