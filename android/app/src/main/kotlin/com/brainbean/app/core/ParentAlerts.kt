package com.brainbean.app.core

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.util.Log
import com.google.firebase.Timestamp
import com.google.firebase.auth.FirebaseAuth
import com.google.firebase.auth.FirebaseUser
import com.google.firebase.firestore.FieldValue
import com.google.firebase.firestore.FirebaseFirestore
import com.google.firebase.firestore.FirebaseFirestoreException
import org.json.JSONArray
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL
import java.util.Date

/**
 * Alerts for the parent, from a managed phone: the clock was changed, counting was turned off. Each one is
 * kept on the phone until it's saved at links/{uid}/alerts/{id}, then the Worker sends the parent a push.
 *
 * An alert's id says what happened (e.g. "clock-<time>"), and the rules only let an alert be created, never
 * overwritten: sending one twice (after a restart, or offline) is simply refused the second time.
 */
object ParentAlerts {
    private const val WORKER_URL = "https://brain-buddy-nudge.brainbuddy-app.workers.dev/alert"
    private const val PREFS = "bb_alerts"
    private const val MAX_WAITING = 20
    private const val RETRY_GAP_MS = 60_000L
    private const val SOON_MS = 20_000L
    /** Alerts are deleted automatically after 60 days (Firestore TTL on "expireAt"). */
    private const val KEEP_MS = 60L * 24 * 60 * 60 * 1000
    private val FINAL_ANSWERS = setOf(200, 400, 404, 429)

    private val inFlight = HashSet<String>()
    /** Notifications being asked for right now (see [unpushed]). */
    private val pushing = HashSet<String>()
    private var lastTry = 0L

    private fun prefs(context: Context) = context.applicationContext.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    private fun waiting(context: Context): JSONArray = try {
        JSONArray(prefs(context).getString("waiting", "[]"))
    } catch (_: Exception) {
        JSONArray()
    }

    /** Keeps an alert for the parent and sends it as soon as possible. */
    @Synchronized
    fun queue(context: Context, id: String, fields: Map<String, Any>) {
        val list = waiting(context)
        for (i in 0 until list.length()) if (list.getJSONObject(i).optString("id") == id) return
        list.put(JSONObject().put("id", id).put("fields", JSONObject(fields)))
        // Someone changing the clock over and over shouldn't fill the phone: the latest ones are enough.
        while (list.length() > MAX_WAITING) list.remove(0)
        prefs(context).edit().putString("waiting", list.toString()).apply()
        send(context, force = true)
    }

    /** Tries the waiting alerts again in a few seconds (after the clock jumped, connections can stall). */
    fun sendSoon(context: Context) {
        val app = context.applicationContext
        Handler(Looper.getMainLooper()).postDelayed({ send(app, force = true) }, SOON_MS)
    }

    /** Sends waiting alerts. Called once a minute by the counter; tries again a minute after a failure. */
    @Synchronized
    fun send(context: Context, force: Boolean = false) {
        val app = context.applicationContext
        val list = waiting(app)
        val pushes = unpushed(app)
        if (list.length() == 0 && pushes.isEmpty()) return
        val now = System.currentTimeMillis()
        // A negative gap: the phone's clock was set back. Don't wait for it to catch up.
        if (!force && now - lastTry in 0 until RETRY_GAP_MS) return
        lastTry = now
        val config = Config(app)
        if (!config.isManaged) {
            prefs(app).edit().remove("waiting").remove(UNPUSHED).apply()
            return
        }
        if (!SessionGuard.held(app)) return
        val user = try { FirebaseAuth.getInstance().currentUser } catch (_: Exception) { null } ?: return
        val db = FirebaseFirestore.getInstance()
        val link = db.collection("links").document(user.uid)
        for (i in 0 until list.length()) {
            val item = list.getJSONObject(i)
            val id = item.getString("id")
            if (!inFlight.add(id)) continue // offline: the first try is still waiting to reach the server
            val fields = HashMap<String, Any>()
            val f = item.getJSONObject("fields")
            for (k in f.keys()) fields[k] = f.get(k)
            fields["createdAt"] = FieldValue.serverTimestamp()
            // Deleted automatically after 60 days (Firestore TTL on "expireAt").
            fields["expireAt"] = Timestamp(Date(System.currentTimeMillis() + KEEP_MS))
            val batch = db.batch()
            batch.set(link.collection("alerts").document(id), fields)
            batch.update(link, mapOf("alertCount" to FieldValue.increment(1), "lastAlertAt" to FieldValue.serverTimestamp()))
            batch.commit()
                .addOnSuccessListener {
                    done(app, id)
                    markUnpushed(app, id, true)
                    push(app, user, id)
                }
                .addOnFailureListener { e ->
                    synchronized(this) { inFlight.remove(id) }
                    // Refused: already sent before, or the phone isn't managed any more. Either way, drop it.
                    if ((e as? FirebaseFirestoreException)?.code == FirebaseFirestoreException.Code.PERMISSION_DENIED) done(app, id)
                    else Log.w("BrainBuddy", "Parent alert not saved yet: ${e.message}")
                }
        }
        // Saved alerts whose notification didn't go out yet (offline, or the Worker had a problem).
        for (id in pushes) push(app, user, id)
    }

    /** Saved alerts still waiting for their notification to be sent. */
    private const val UNPUSHED = "unpushed"

    private fun unpushed(context: Context): Set<String> = prefs(context).getStringSet(UNPUSHED, null)?.toSet() ?: emptySet()

    @Synchronized
    private fun markUnpushed(context: Context, id: String, waiting: Boolean) {
        val set = unpushed(context).toMutableSet()
        if (waiting) set.add(id) else set.remove(id)
        // A phone offline for long shouldn't keep a pile: the alerts are in the parent's list anyway.
        while (set.size > MAX_WAITING) set.remove(set.first())
        prefs(context).edit().putStringSet(UNPUSHED, set).apply()
    }

    @Synchronized
    private fun done(context: Context, id: String) {
        inFlight.remove(id)
        val list = waiting(context)
        val keep = JSONArray()
        for (i in 0 until list.length()) if (list.getJSONObject(i).optString("id") != id) keep.put(list.get(i))
        prefs(context).edit().putString("waiting", keep.toString()).apply()
    }

    /** Asks the Worker to send the parent a notification about the saved alert. */
    private fun push(context: Context, user: FirebaseUser, id: String) {
        synchronized(this) { if (!pushing.add(id)) return }
        user.getIdToken(false).addOnFailureListener {
            synchronized(this) { pushing.remove(id) }
        }.addOnSuccessListener { result ->
            val token = result.token
            if (token == null) {
                synchronized(this) { pushing.remove(id) }
                return@addOnSuccessListener
            }
            Thread {
                try {
                    val c = URL(WORKER_URL).openConnection() as HttpURLConnection
                    c.requestMethod = "POST"
                    c.connectTimeout = 15_000
                    c.readTimeout = 15_000
                    c.doOutput = true
                    c.setRequestProperty("Authorization", "Bearer $token")
                    c.setRequestProperty("Content-Type", "application/json")
                    AppCheckToken.get()?.let { c.setRequestProperty(AppCheckToken.HEADER, it) }
                    c.outputStream.use { it.write(JSONObject().put("alertId", id).toString().toByteArray()) }
                    val code = c.responseCode
                    if (code != 200) Log.w("BrainBuddy", "Parent alert push: $code")
                    c.disconnect()
                    // Sent, or an answer that won't change by asking again (no such alert, the parent's phone
                    // has no notifications, too many this hour). A server problem is tried again next minute.
                    if (code in FINAL_ANSWERS) markUnpushed(context, id, false)
                } catch (e: Exception) {
                    // Offline: tried again next minute. The parent sees the alert in Brain Bean meanwhile.
                    Log.w("BrainBuddy", "Parent alert push failed: ${e.message}")
                } finally {
                    synchronized(this) { pushing.remove(id) }
                }
            }.start()
        }
    }
}
