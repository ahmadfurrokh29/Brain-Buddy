package com.brainbean.app

import com.google.firebase.appcheck.AppCheckProviderFactory
import com.google.firebase.appcheck.debug.DebugAppCheckProviderFactory

/**
 * Debug builds can't pass Play Integrity. They use a debug secret instead: the first run prints it in logcat
 * ("Enter this debug secret into the allow list…"); add it in Firebase console → App Check → Manage debug tokens.
 */
object AppCheckSetup {
    fun factory(): AppCheckProviderFactory = DebugAppCheckProviderFactory.getInstance()
}
