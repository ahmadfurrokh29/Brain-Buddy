package com.brainbean.app

import android.app.Application
import com.google.firebase.FirebaseApp
import com.google.firebase.appcheck.FirebaseAppCheck

/**
 * Starts before anything else in the app, including the reel counter when the phone boots without opening
 * Brain Bean. Installs App Check first, so every Firebase call (the app's and the counter's) proves it comes
 * from the real Brain Bean app.
 */
class BrainBeanApp : Application() {
    override fun onCreate() {
        super.onCreate()
        FirebaseApp.initializeApp(this)
        FirebaseAppCheck.getInstance().installAppCheckProviderFactory(AppCheckSetup.factory())
    }
}
