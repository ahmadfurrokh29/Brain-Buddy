package com.brainbean.app.core

import android.annotation.SuppressLint
import android.content.Context
import android.os.Build
import android.provider.Settings
import android.util.Log
import com.brainbean.app.service.ReelCounterService
import com.brainbean.app.widget.BrainWidgetProvider
import com.google.firebase.auth.FirebaseAuth
import com.google.firebase.firestore.DocumentSnapshot
import com.google.firebase.firestore.FieldValue
import com.google.firebase.firestore.FirebaseFirestore
import com.google.firebase.firestore.ListenerRegistration
import java.util.UUID

/**
 * One phone at a time. sessions/{uid} names the phone that holds the account. When another phone takes it
 * over, this phone saves its latest data, tells the new phone it's done ("handedOff"), then signs out and
 * clears itself, like Sign out. Runs from the counter, so it works even when Brain Bean is closed; a phone
 * that was off or offline does it as soon as it's back online.
 */
object SessionGuard {
    private var listening: ListenerRegistration? = null
    private var listeningUid: String? = null
    private var authListener: FirebaseAuth.AuthStateListener? = null
    @Volatile private var handingOver = false

    // Kept apart from the settings, which signing out clears.
    private fun prefs(c: Context) = c.applicationContext.getSharedPreferences("bb_device", Context.MODE_PRIVATE)

    /**
     * This phone's id. Android's id for the phone stays the same when Brain Bean is reinstalled, so a reinstalled
     * phone is still the phone that holds the account (no "Use Brain Bean on this phone?"). An id saved by an
     * older version is kept, so phones already signed in don't look new.
     */
    fun deviceId(c: Context): String {
        val p = prefs(c)
        p.getString("deviceId", null)?.let { return it }
        @SuppressLint("HardwareIds")
        val android = try {
            Settings.Secure.getString(c.contentResolver, Settings.Secure.ANDROID_ID)
        } catch (_: Exception) {
            null
        }
        val id = android?.takeIf { it.isNotBlank() }?.let { "android-$it" } ?: UUID.randomUUID().toString()
        p.edit().putString("deviceId", id).apply()
        return id
    }

    fun deviceName(): String {
        val maker = Build.MANUFACTURER.replaceFirstChar { it.uppercase() }
        return if (Build.MODEL.startsWith(Build.MANUFACTURER, ignoreCase = true)) Build.MODEL else "$maker ${Build.MODEL}"
    }

    /** This phone holds the signed-in account (it signed in, or took the account over). */
    fun held(c: Context) = prefs(c).getBoolean("held", false)

    fun setHeld(c: Context, v: Boolean) = prefs(c).edit().putBoolean("held", v).apply()

    /** The phone that took the account, once, after this phone was signed out because of it. */
    fun takeSignedOutBy(c: Context): String? {
        val p = prefs(c)
        val name = p.getString("signedOutBy", null) ?: return null
        p.edit().remove("signedOutBy").apply()
        return name
    }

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
        if (uid == null) return
        listening = FirebaseFirestore.getInstance().collection("sessions").document(uid)
            .addSnapshotListener { snap, error ->
                if (error != null) { Log.w("BrainBuddy", "Session: ${error.message}"); return@addSnapshotListener }
                if (snap != null) onSession(context, uid, snap)
            }
    }

    private fun onSession(context: Context, uid: String, snap: DocumentSnapshot) {
        // Only the server's word counts: not our own pending write, not an offline cache.
        if (snap.metadata.hasPendingWrites() || snap.metadata.isFromCache) return
        val mine = deviceId(context)
        if (!snap.exists()) {
            // Signed in before phones were tracked: this phone holds the account now. Only a phone that holds it:
            // signing out frees the account (not held any more, then the record is deleted), and taking it back
            // here, a moment before the sign-out finishes, would make the next phone ask to move it from this one.
            // (A phone from before tracking claims it when Brain Bean is opened: SessionRepo.checkOnStart.)
            if (held(context)) claim(uid, mine)
            return
        }
        val holder = snap.getString("deviceId")
        if (holder == mine) {
            if (!held(context)) setHeld(context, true)
            return
        }
        // Another phone holds the account. If it took it from us, hand over. A phone that only just signed in
        // (never held it) is still deciding, in the app, whether to take it over.
        if (held(context)) handOver(context, uid, snap.getString("deviceName") ?: "another phone")
    }

    private fun claim(uid: String, mine: String) {
        FirebaseFirestore.getInstance().collection("sessions").document(uid)
            .set(mapOf("deviceId" to mine, "deviceName" to deviceName(), "since" to FieldValue.serverTimestamp(), "handedOff" to false))
            .addOnFailureListener { Log.w("BrainBuddy", "Session claim failed: ${it.message}") }
    }

    /** Saves this phone's latest data, tells the new phone, then signs out and clears this phone. */
    fun handOver(context: Context, uid: String, newPhone: String) {
        if (handingOver) return
        handingOver = true
        Log.i("BrainBuddy", "Account moved to $newPhone: saving and signing out")
        CloudBackup.backup(context, force = true) { _ ->
            FirebaseFirestore.getInstance().collection("sessions").document(uid)
                .update(mapOf("handedOff" to true, "handedOffAt" to FieldValue.serverTimestamp()))
                .addOnCompleteListener { signOutHere(context, newPhone) }
        }
    }

    /** Signs this phone out of an account it never held (see NativeBridge "handOverNow"). */
    fun leaveWithoutSaving(context: Context, newPhone: String) = signOutHere(context, newPhone)

    private fun signOutHere(context: Context, newPhone: String) {
        prefs(context).edit().putBoolean("held", false).putString("signedOutBy", newPhone).apply()
        Db.get(context).clearAll()
        Config(context).clear()
        try { FirebaseAuth.getInstance().signOut() } catch (_: Exception) {}
        ReelCounterService.instance?.reload()
        BrainWidgetProvider.refresh(context)
        CountBus.emit()
        handingOver = false
    }
}
