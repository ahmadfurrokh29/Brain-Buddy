# Brain Bean runbook

How to deploy, protect, back up and roll back Brain Bean. Project: `brain-buddy-ed84a` (project number `278232562794`).

## 1. Deploy order (always this order)

1. **Firestore rules**: `firebase deploy --only firestore:rules --project brain-buddy-ed84a`
2. **Worker**: `cd worker` then `npx wrangler@4.176.2 deploy`
3. **App**: install or publish the new build.

Rules go first because a new app may write a field the old rules refuse. For example, alerts now carry
`expireAt`: an app with that field and the old rules means the parent gets no alerts.

Before deploying, run the tests:

| What | Command |
|---|---|
| App | `flutter analyze` and `flutter test` |
| Firestore rules (needs Java) | `cd firestore-tests` then `npm test` |
| Worker | `cd worker` then `npm test` |
| Rules compile check | `firebase deploy --only firestore:rules --project brain-buddy-ed84a --dry-run` |

## 2. App Check (only the real app can use Firebase and the Worker)

The app already sends App Check tokens. Nothing is refused yet: Firebase isn't enforcing, and the Worker
is in `"monitor"` mode, which only logs.

**Set it up (once):**
1. Firebase console → **App Check** → Apps → the Android app → **Play Integrity** → Register.
   It asks for the SHA-256 fingerprint of the app signing key. After the first upload to Play, copy it
   from Play Console → *Test and release → App integrity → App signing*.
2. Play Console → *App integrity* → link the Google Cloud project `brain-buddy-ed84a` for the Play Integrity API.
3. **Debug builds:** run a debug build, then look in logcat for
   `Enter this debug secret into the allow list in the Firebase Console`. Copy the secret into
   Firebase console → App Check → the app → ⋮ → **Manage debug tokens**. Do this once per phone or install.

**Switch it on (only after every phone has a version with App Check):**
1. Firebase console → App Check → **APIs** → Cloud Firestore. Check the request metrics: almost all
   requests should be "verified". Then press **Enforce**.
2. Worker: in `worker/wrangler.toml` set `APP_CHECK = "enforce"`, then deploy the Worker.
   Before that, `npx wrangler@4.176.2 tail` shows `app check: missing or invalid token` for any request
   that would be refused.

Builds installed outside Google Play (a sideloaded release APK) fail Play Integrity once App Check is
enforced. Test release builds through a Play testing track.

## 3. Old alerts deleted automatically (Firestore TTL)

Alerts carry `expireAt` (60 days after the alert). Turn on deletion once:
Firebase console → Firestore → **Time-to-live (TTL)** → Create policy → collection group `alerts`,
timestamp field `expireAt`.
Or: `gcloud firestore fields ttls update expireAt --collection-group=alerts --enable-ttl --project=brain-buddy-ed84a`

## 4. Nightly backups, and testing a restore (needs the Blaze plan)

**Turn on daily backups, kept for 7 days:**

```
gcloud firestore backups schedules create --database="(default)" --recurrence=daily --retention=7d --project=brain-buddy-ed84a
```

You can also do this in the Firebase console → Firestore → *Disaster recovery* → Backups.

**Test a restore** (do it once after setting up, then every few months). A restore always goes into a
**new** database, so the live data is never touched:

```
gcloud firestore backups list --project=brain-buddy-ed84a
gcloud firestore databases restore --source-backup=<backup name from the list> --destination-database=restore-test --project=brain-buddy-ed84a
```

Open `restore-test` in the console and check that a few `users/…/days` documents are there. Then delete
it so it doesn't cost money: `gcloud firestore databases delete --database=restore-test --project=brain-buddy-ed84a`

## 5. Rolling back

| What broke | One step back |
|---|---|
| Worker | `cd worker` then `npx wrangler@4.176.2 rollback` (back to the previous deployment; `npx wrangler@4.176.2 deployments list` shows them) |
| Firestore rules | `git checkout <last good commit> -- firestore.rules`, then deploy the rules |
| App on Google Play | Play can't undo an update. Release to a small share of users first (staged rollout), and press **Halt rollout** if crashes jump. Then publish a fixed build with a higher version number. |

## 6. Alerts when errors jump (Crashlytics)

Firebase console → **Crashlytics** → ⚙ / *Alerts* (or Project settings → Integrations → Crashlytics alerts):
turn on **New fatal issue**, **New non-fatal issue**, **Regressed issue** and **Trending stability
issues (velocity alerts)**, sent by email. You get an email when a crash affects many users quickly.

## 7. Release build

```
flutter build appbundle --release --obfuscate --split-debug-info=build/symbols
firebase crashlytics:symbols:upload --app=1:278232562794:android:74045669fef4d264a01e13 build/symbols
```

The second command lets Crashlytics turn obfuscated crash reports back into readable code. Keep
`build/symbols` for every released version.

Release builds shrink and obfuscate the code, drop debug and info logs, and refuse unencrypted (http)
connections.
