package com.brainbean.app.core

import android.content.Context
import android.util.Log
import com.google.firebase.auth.FirebaseAuth
import com.google.firebase.firestore.DocumentSnapshot
import com.google.firebase.firestore.FieldValue
import com.google.firebase.firestore.FirebaseFirestore
import com.google.firebase.firestore.ListenerRegistration
import com.brainbean.app.service.CountingCheck
import com.brainbean.app.service.ReelCounterService

/**
 * Parent control on the child's phone. Listens to links/{uid}: while it exists, a parent's phone manages this
 * phone's limits, and its settings are applied here within seconds, even when Brain Bean is closed (the
 * counter keeps this running). Also reports today's reel total to the parent: only the number.
 */
object ManagedSync {
    /** The child's count goes to the parent at most every 30 minutes (and at once on a new day). */
    private const val MIN_REPORT_GAP_MS = 30 * 60_000L

    /** A reel was counted since the last report. */
    @Volatile var pending = true

    private var listening: ListenerRegistration? = null
    private var listeningUid: String? = null
    private var authListener: FirebaseAuth.AuthStateListener? = null
    private var lastReport = 0L
    private var lastReportedDay = ""

    /** Starts (once) following the signed-in user's link. Safe to call many times. */
    fun start(context: Context) {
        val app = context.applicationContext
        if (authListener != null) return
        val auth = try { FirebaseAuth.getInstance() } catch (_: Exception) { return }
        val l = FirebaseAuth.AuthStateListener { follow(app, it.currentUser?.uid) }
        authListener = l
        auth.addAuthStateListener(l)
    }

    private fun follow(context: Context, uid: String?) {
        if (uid == listeningUid) return
        listening?.remove()
        listening = null
        listeningUid = uid
        // Signed out: the phone was cleared, so there's nothing managed left to undo.
        if (uid == null) return
        listening = FirebaseFirestore.getInstance().collection("links").document(uid)
            .addSnapshotListener { snap, error ->
                if (error != null) { Log.w("BrainBuddy", "Parent link: ${error.message}"); return@addSnapshotListener }
                if (snap != null) onLink(context, snap)
            }
    }

    private fun onLink(context: Context, snap: DocumentSnapshot) {
        // Our own report (today's count) comes back here as a change: nothing to apply, and reporting again
        // would loop forever.
        if (snap.metadata.hasPendingWrites()) return
        val config = Config(context)
        val parentUid = snap.getString("parentUid")
        if (!snap.exists() || parentUid.isNullOrEmpty()) {
            // Only the server can say the link is gone: an empty offline cache must not free the phone.
            if (snap.metadata.isFromCache) return
            if (config.isManaged) {
                config.clearManaged()
                ReelCounterService.instance?.parentRulesChanged()
                CountBus.emit()
            }
            return
        }
        val wasManaged = config.isManaged
        apply(
            context, parentUid, snap.getString("parentName") ?: "Parent", snap.get("config") as? Map<*, *>,
            pausedUntil = (snap.get("pausedUntil") as? Number)?.toLong() ?: 0L,
        )
        // Report once when the link starts; after that every 30 minutes if reels were counted.
        if (!wasManaged) report(context, force = true)
    }

    /** Applies a parent's link and settings (from the listener above, or from the app when it sees them first). */
    fun apply(context: Context, parentUid: String, parentName: String, settings: Map<*, *>?, pausedUntil: Long? = null) {
        val config = Config(context)
        val before = Triple(config.isManaged, config.parentPausedUntil, config.parentMap())
        config.setManaged(parentUid, parentName)
        if (settings != null) config.applyFromParent(settings)
        if (pausedUntil != null) config.parentPausedUntil = pausedUntil
        // The hourly "is counting on?" check, which tells the parent if it was turned off.
        CountingCheck.schedule(context)
        // Parent control starting, a pause starting or ending, or the parent changing the limits changes what the
        // counter blocks right now. This phone's own writes to the link (reports, alerts) change none of these,
        // so they don't touch a lock that's showing.
        if (Triple(config.isManaged, config.parentPausedUntil, config.parentMap()) != before) {
            ReelCounterService.instance?.parentRulesChanged()
        }
        CountBus.emit()
    }

    /** Sends today's reel total to the parent's phone: every 30 minutes if reels were counted, at once if [force]. */
    fun report(context: Context, force: Boolean = false) {
        val config = Config(context)
        if (!config.isManaged || !SessionGuard.held(context)) return
        val uid = try { FirebaseAuth.getInstance().currentUser?.uid } catch (_: Exception) { null } ?: return
        val now = System.currentTimeMillis()
        val day = config.today()
        if (!force && day == lastReportedDay && (!pending || now - lastReport in 0 until MIN_REPORT_GAP_MS)) return
        lastReport = now
        pending = false
        lastReportedDay = day
        val data = mapOf(
            "today" to Db.get(context).watchedCount(day),
            "todayDay" to day,
            "seenAt" to FieldValue.serverTimestamp(),
        )
        FirebaseFirestore.getInstance().collection("links").document(uid).update(data)
            .addOnFailureListener { Log.w("BrainBuddy", "Parent report failed: ${it.message}") }
    }
}
