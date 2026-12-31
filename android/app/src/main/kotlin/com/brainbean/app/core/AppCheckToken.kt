package com.brainbean.app.core

import android.util.Log
import com.google.android.gms.tasks.Tasks
import com.google.firebase.appcheck.FirebaseAppCheck
import java.util.concurrent.TimeUnit

/** The App Check token sent to the Worker with every request (header X-Firebase-AppCheck). */
object AppCheckToken {
    const val HEADER = "X-Firebase-AppCheck"

    /** Blocking: call off the main thread. Null when there's no token (the Worker decides what to do then). */
    fun get(): String? = try {
        Tasks.await(FirebaseAppCheck.getInstance().getAppCheckToken(false), 10, TimeUnit.SECONDS).token
    } catch (e: Exception) {
        Log.w("BrainBuddy", "App Check token: ${e.message}")
        null
    }

    /** For the Flutter side: answers with the token or null. */
    fun get(done: (String?) -> Unit) {
        FirebaseAppCheck.getInstance().getAppCheckToken(false)
            .addOnSuccessListener { done(it.token) }
            .addOnFailureListener {
                Log.w("BrainBuddy", "App Check token: ${it.message}")
                done(null)
            }
    }
}
