package com.brainbean.app

import android.content.Intent
import android.os.Bundle
import android.os.SystemClock
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        createdAt = SystemClock.elapsedRealtime()
        takeRoute(intent)
        super.onCreate(savedInstanceState)
    }

    override fun onResume() {
        super.onResume()
        inFront = true
    }

    override fun onPause() {
        inFront = false
        super.onPause()
    }

    /** A lock screen's "Play Scroll Stopper instead" while Brain Bean was already open. */
    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        takeRoute(intent)
    }

    private fun takeRoute(intent: Intent?) {
        intent?.getStringExtra(EXTRA_ROUTE)?.let { pendingRoute = it }
        intent?.removeExtra(EXTRA_ROUTE)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        NativeBridge(this, flutterEngine.dartExecutor.binaryMessenger)
        com.brainbean.app.service.Notifier.ensureNudgeChannel(this)
    }

    companion object {
        /** When the screen was opened; the splash counts its 1.2 s from here. */
        @Volatile var createdAt = 0L

        /** A screen to open, asked for from outside the app (Flutter collects it with "takeRoute"). */
        @Volatile var pendingRoute: String? = null

        /** Whether Brain Bean's screen is the one in front right now. */
        @Volatile var inFront = false

        const val EXTRA_ROUTE = "route"
    }
}
